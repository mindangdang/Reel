# R2-E-1 SwiftUI 구현 handoff

> 기준선: main `261a681` (PR #96 병합). 계약 정본은
> [r2-client-contract.md](r2-client-contract.md)다. 이 문서는 실제 repository
> 파일 경로 기반 구현 순서와 R2-F 인수 시나리오를 정의한다. 공식 B4/B6 완료,
> Gate 2/3 GO, R2 전체 완료 선언이 아니다. `ios/` 디자인 정본(OD-17)을
> 유지하고, Release fake 성공 경로를 만들지 않는다.

## 1. 기존 SwiftUI 분석 요약

- Swift 61파일(앱 54 + 단위 테스트 6 + UI 테스트 1), 외부 라이브러리 없음,
  iOS 17+. 화면은 `OnboardingService`(가입+초대+팀+조건)와
  `MeetService`(후보~방~알림함~차단) 두 프로토콜만 본다.
- R2 관련 화면 28개가 있으나 전부 Demo/local이며 R2 backend RPC 호출이
  없다. 실제 네트워크는 `ios/Reel/Networking/`의 R1 foundation뿐이고 DEBUG
  로컬 온보딩 루트와 표준 루트가 분리돼 있다. `.ready` 이후 홈 전이가 없다.
- 따라서 R2-E-1 본체는 화면 신규 제작이 아니라 composition root 통합,
  Formation API/DTO/오류/멱등 계층, 로컬 slot 모델의 서버 ID·상태 모델
  교체, 빠진 상태 화면(조건 승인, 초대 링크, 미리보기, Formation 차단·신고
  진입점, 내 신고 상태) 보강이다.

## 2. REUSE / EXTEND / NEW 판정

합계: REUSE 1, EXTEND 10, NEW 1.

| 항목 | 판정 | 근거 파일 | 필요한 작업 |
|---|---|---|---|
| API client | EXTEND | `ios/Reel/Networking/FoundationAPIClient.swift` | Edge invitation 호출 primitive 일반화, anon preview 호출, FormationAPI 추가 |
| Auth/session | EXTEND | `ios/Reel/Networking/SessionFoundation.swift`, `LocalAuthService.swift`(DEBUG) | 표준 루트 연결, `.ready`→Home 전이. 프로덕션 Auth 어댑터는 R8 |
| DTO decoding | EXTEND | `ios/Reel/Networking/FoundationOnboardingAPI.swift` | R2 DTO 전량 신규, 날짜 전략 고정, nullable·조건부 키 디코딩 |
| Error mapping | EXTEND | `FoundationAPIError`, `OnboardingFailure` | R2 오류 코드 allowlist 추가, VERSION_CONFLICT/RATE_LIMITED/RESOURCE_NOT_FOUND 분기 |
| Idempotency | EXTEND | `LocalMutationJournal`(`Onboarding/LocalOnboardingController.swift`) | DEBUG 파일에서 승격, slot을 `rpc:entityId`로 분리, 발급 응답 유실 처리 |
| Navigation | EXTEND | `AppStore.phase`, `TeamFlowView.Stage`, `NavigationStack` | 서버 ID 기반 선택, inbox·딥링크 진입 route |
| Home | EXTEND | `ios/Reel/Home/HomeView.swift` | my_teams+batches+inbox hydration, 재실행 복원 |
| ViewModel/state | EXTEND | `AppStore`, `OnboardingModel`, `LocalOnboardingController` | TeamSlot을 서버 투영 모델로 교체, god object 분리 |
| Profile photo | EXTEND | `FoundationAPIClient.profilePhoto` | photoRef 기반 다중 로더, 관계 종료·차단 시 캐시 무효화 |
| Deep link routing | NEW | 현재 path+query 토큰 파싱 | fragment 추출, preview 조회, 가입 전후 분기, 토큰 보관 규율 |
| Local/mock isolation | REUSE | Demo 격리, Release `Unconnected*Service`, CI 문자열 검사 | 경계 유지한 채 실제 서비스 주입 |
| Test infrastructure | EXTEND | `ios/ReelTests/` 6파일 87개, `ios/ReelUITests/` 8개 | DTO 계약·오류 매핑·상태 전이 테스트 추가 |

## 3. R2-E-1 구현 순서

각 작업은 독립 PR 단위로 나눌 수 있으나 migration·backend·workflow 수정은
범위 밖이다. §7 Owner 결정(계약 문서)에 걸린 화면은 결정 전 현행 동작
소비 또는 비활성으로 두고, 결정 후 활성화한다.

| Task | Files | Dependencies | Expected behavior | Tests | Acceptance criteria |
|---|---|---|---|---|---|
| E1-1 Composition root 통합 | `ios/Reel/ReelApp.swift`, `OnboardingHost.swift`, `Onboarding/LocalOnboardingRoot.swift` | 없음 | 표준 루트에 SessionFoundation+FormationAPI 연결, `.ready`→Home 전이, Demo 격리 유지 | 기존 단위/UI 테스트, Release Demo 문자열 부재 | 로컬 스택에서 가입 완료 후 Home 진입, Release fail-closed 유지 |
| E1-2 FormationAPI + DTO | `ios/Reel/Networking/` 신규 FormationAPI·DTO 파일 | E1-1 | 계약 §1.1·§1.2 API 25개(Formation/Inbox 13 + Team/Condition 8 + Safety 4, Edge invitation 포함) 타입 호출, Edge invitation·anon preview 포함, 날짜·nullable 디코딩 | DTO 디코딩 계약 테스트(고정 JSON fixture로 필드·타입·nullability pin) | 계약 표 전 API 호출 가능, 미구현 API 호출 없음 |
| E1-3 오류·멱등 계층 | `Networking/FoundationAPIClient.swift`, journal 승격 파일 | E1-2 | 계약 §3 오류 매핑 전수, unknown outcome 같은 키 유지, slot 분리, RATE_LIMITED 자동 retry 금지 | 오류 코드 매핑 테스트, journal slot·계정 분리 테스트 | 계약 §3 표의 코드가 generic으로 뭉개지지 않음(도달 불가 5종은 allowlist 포함 확인), 재탭 중복 효과 없음 |
| E1-4 Home hydration | `ios/Reel/Home/HomeView.swift`, `NoticesView.swift`, 상태 모델 | E1-2, E1-3 | my_teams+batches+inbox 합성, 상한·대기 카운트 서버 정본, 회수 알림 제거, 단건 읽음 | hydration·inbox 합병 테스트 | 재실행 후 상태 복원, 끝난 행 generic 표시 |
| E1-5 초대 흐름 | `ios/Reel/Team/TeamWaitingViews.swift`, `Onboarding/FriendStepView.swift`, 딥링크 신규 | E1-2~E1-4 | 링크 발급·공유·재발급 안내, 전화 초대(회원 조회 UI 제거), preview, 수락·거절·철회, 선택 대기, 팀원 선택 | fragment 파싱, 발급 응답 유실, 상태 전이 UI 테스트 | 계약 §4.2 전 상태 도달 가능, 토큰 query·로그 노출 없음 |
| E1-6 팀·조건 흐름 | `ios/Reel/Team/TeamPlanViews.swift`, `TeamPhotoViews.swift`, 승인 화면 신규 | E1-4 | 팀 프로필 CAS 편집, 조건 작성·승인·반려·새 버전, stale 재조회, 탈퇴, unavailable 종료. 팀 사진 UI 비활성 | 조건 상태 전이, VERSION_CONFLICT 복원 테스트 | 계약 §4.3 전 상태, 승인≠매칭 시작 표시 없음 |
| E1-7 Safety 흐름 | `ios/Reel/Home/MeView.swift`, Formation 진입점 신규, 신고 시트 | E1-4, 계약 §7 결정 | 차단 확인·완료 후 화면 종료, 해제 비복원 안내, 신고 제출, 본인 목록 | 차단 후 캐시 정리, unavailable 처리 테스트 | 계약 §4.4, 차단 비노출 문구 검수 |
| E1-8 사진 로더·privacy | 사진 로더 신규, 도메인 모델 `UIImage?` 교체 | E1-2 | photoRef 기반 로딩, 단계별 표시 범위, 종료·차단·계정 전환 시 purge | 캐시 무효화, 계정 전환 늦은 응답 폐기 테스트 | 계약 §5 전 항목 |
| E1-9 계약·회귀 테스트 정리 | `ios/ReelTests/`, `ios/ReelUITests/` | E1-5~E1-8 | Demo 동작 테스트를 실제 계약 기준으로 갱신, R1 이관 UI 검증 준비 | 전체 XCTest/XCUITest | CI ios-app green, NOT_RUN 명시 |

변경 범위: `ios/` 내부만. backend·migration·workflow·Expo 수정 금지.
단 계약 §7 권고안 중 SAFE-R2D-09(a) 관계 게이트, SAFE-R2D-04(a) 안전 기능
예외, TEAM-R2B-02(c) 탈퇴 예외는 backend 수정을 요구한다. Owner가 이를
택하면 별도 backend 작업 단위(전진 migration+테스트, 소유자는 해당 Slice
구현자)를 먼저 완료한 뒤 E1-6/E1-7 해당 화면을 활성화하며, 그 전까지 해당
화면·진입점은 현행 동작 소비 또는 비활성으로 둔다.
실제 provider 연결·원격 배포 금지. 로컬 스택(격리 Supabase) 연동까지가
범위이며 실 SMS/APNs/PASS는 R8이다.

## 4. R2-F 인수 시나리오

로컬 실제 스택(Auth/PostgREST/Edge)에서 아래를 실행 증거로 남긴다.
mock·CI 결과만으로 provider·staging·device 검증을 주장하지 않는다.

| ID | 시나리오 | 기대 |
|---|---|---|
| F-01 | 링크 발급→preview(닉네임만)→가입→명시 수락→선택 대기→선택→팀 생성 | 열람·가입만으로 수락 상태 없음, 단계별 공개 범위 준수 |
| F-02 | 전화 초대 5건, 회원/비회원 응답 균일, 3분 내 resend 거부 | 회원 여부 추론 불가, `INVITE_RESEND_TOO_SOON` 처리 |
| F-03 | 동일 batch 수락자 3명 중 2명 순차 선택 | 팀 2개, batch 유지, 미선택 통지 없음. 마감 시 1회 통지 |
| F-04 | 활성 팀 4개에서 5번째 선택, 상대 상한 선택 | 본인 `TEAM_LIMIT_REACHED`, 상대는 generic `INVALID_STATE` |
| F-05 | PASS·얼굴 미완료 양쪽 초대·수락·팀·조건 승인 | 성공, `matchingEligible=false` 유지 |
| F-06 | 조건 v1 작성→상대 승인→수정 v2→반려→v3 | 승인 무효화, 반려 버전 종단, 라운드·예치 없음 |
| F-07 | 팀 탈퇴→해체→같은 구성원 재구성 | 상한 해제, 상세 404 unavailable, 재구성 가능 |
| F-08 | waiting 중 차단, 승인 조건 있는 팀 차단 | 대기 종료 generic, 팀 해체, 사진·상세 접근 종료, 차단 비노출 |
| F-09 | unblock 후 기존 초대·팀 확인 | 복원 없음, 새 초대만 가능. 단 미가입 번호 초대 예외(SAFE-R2D-08)는 현행 동작으로 기록하고 PASS로 주장하지 않음 |
| F-10 | 신고 제출→본인 목록 조회 | 대상 통지·제재 없음, statement 비노출 |
| F-11 | 발급 응답 유실 시뮬레이션(전송 중단) | 같은 키 재시도→재발급 안내, 중복 batch 없음 |
| F-12 | mutation 응답 유실·네트워크 끊김·앱 재실행 | 같은 키 복원, 중복 효과 없음 (R1 이관) |
| F-13 | revision 충돌(동시 편집), JWT 만료 | 재조회 후 재입력, 재인증 후 stale 폐기 (R1 이관) |
| F-14 | 사진 reserve/upload 중 앱 종료·재실행 | pending 복원 또는 안전한 재시도 (R1 이관) |
| F-15 | 계정 전환·로그아웃 | 이전 계정 팀·초대·사진·journal 잔존 없음, 늦은 응답 폐기 |
| F-16 | 딥링크 fragment 진입(가입 전/후) | 큐 보관 후 한 번만 소비, 서버 재조회 후 수락 화면, 토큰 로그 없음 |
| F-17 | inbox 수신→목적지 이동→읽음, 관계 소멸 후 inbox | destination 재조회 합성, 회수 알림 제거 |
| F-18 | 제한 계정 진입 | 상태 안내+탈퇴 경로, Formation 거부, 안전 기능은 §7 결정대로 |
| F-19 | 동시 선택 경합(상한·동일 쌍·차단) | 정확히 1건 성공, 패자는 generic 오류, 차단 선행 시 팀 0건 |
| F-20 | reissue 후 구 토큰 respond, withdraw, cancel_invitation vs close_unselected 구분, 해체↔재구성 경합 | 구 토큰 `INVITE_INVALID`, waiting 종료는 batch 마감·취소·만료로만, 경합 시 활성 팀 최대 1개 |
| F-21 | Release 빌드 점검 | Demo/fake 성공 경로 없음, 미연동 시 fail-closed |

직접 upgrade CI 미실행 항목(INV-R2A-16, TEAM-R2B-03, COND-R2C-07,
SAFE-R2D-01)은 R2-F에서 CI 실행 증거를 확인하거나 NOT_RUN으로 명시한다.
워크플로 수정이 필요하면 소유자가 로컬에서 적용한다.

## 5. Gate 2 / R8 blocker disposition

- SAFE-R2D-08(P1): 실 SMS 활성화·Gate 2 주장 차단, 해결 전 provider 연결
  금지. canonical phone identity(Gate 2/R8) 없이는 닫을 수 없다. 상세는
  [r2-client-contract.md](r2-client-contract.md) §0.1.
- Suppressed dispatch 5초 masking은 완전한 timing side-channel 제거가
  아니다. Gate 2/R8 검증 항목으로 유지한다(계약 §0.2).
- INV-R2A-01/02(P1), INV-R2A-05/11/14, B3/B4/B9 미동결, DEP-G1-01/02는
  계약 §8.1대로 Gate 2 판정 입력이다.
- R2-E-1/R2-F 완료는 R2 `LOCAL_COMPLETE` 주장의 필요조건일 뿐이며, 공식
  Phase 4·B6·Gate 2/3 완료가 아니다. 실제 SMS/APNs·실기기·공식 인수는
  R8/R9다.
