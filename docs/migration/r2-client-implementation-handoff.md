# R2-E-1 SwiftUI 구현 handoff

> 기준선: main `261a681` (PR #96 병합). 계약 정본은
> [r2-client-contract.md](r2-client-contract.md)다. 이 문서는 실제 repository
> 파일 경로 기반 구현 순서와 R2-F 인수 시나리오를 정의한다. 공식 B4/B6 완료,
> Gate 2/3 GO, R2 전체 완료 선언이 아니다. `ios/` 디자인 정본(OD-17)을
> 유지하고, Release fake 성공 경로를 만들지 않는다.
>
> R2-E Owner Decision Q1~Q7은 2026-12-22 확정됐다(계약 §7). backend
> 수정이 필요한 Q5(관계 기반 차단 인가)·Q6(제한 계정 안전 기능 예외)는
> **R2-E-0b** 선행 Slice로 분리하며 §6이 그 구현 계약이다. R2-E-0b
> 완료가 관련 SwiftUI 기능 연결의 선행 조건이다.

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
범위 밖이다. R2-E Q1~Q7은 확정됐으므로 해당 화면은 확정 정책대로
구현한다. 단 Q5·Q6 backend 동작은 R2-E-0b(§6) 완료 전까지 현행
인가·현행 거부를 유지하므로, 관련 연결(E1-6 제한 계정 탈퇴, E1-7
차단·신고)은 0b 완료를 선행 조건으로 활성화한다. 그 외 Task는 0b와
병행 가능하다.

| Task | Files | Dependencies | Expected behavior | Tests | Acceptance criteria |
|---|---|---|---|---|---|
| E1-1 Composition root 통합 | `ios/Reel/ReelApp.swift`, `OnboardingHost.swift`, `Onboarding/LocalOnboardingRoot.swift` | 없음 | 표준 루트에 SessionFoundation+FormationAPI 연결, `.ready`→Home 전이, Demo 격리 유지 | 기존 단위/UI 테스트, Release Demo 문자열 부재 | 로컬 스택에서 가입 완료 후 Home 진입, Release fail-closed 유지 |
| E1-2 FormationAPI + DTO | `ios/Reel/Networking/` 신규 FormationAPI·DTO 파일 | E1-1 | 계약 §1.1·§1.2 API 25개(Formation/Inbox 13 + Team/Condition 8 + Safety 4, Edge invitation 포함) 타입 호출, Edge invitation·anon preview 포함, 날짜·nullable 디코딩. Q1 신고 reason enum 5종, Q2 지역 목록/anywhere, Q4 차단 목록 닉네임 projection 포함 | DTO 디코딩 계약 테스트(고정 JSON fixture로 필드·타입·nullability pin) | 계약 표 전 API 호출 가능, 미구현 API 호출 없음 |
| E1-3 오류·멱등 계층 | `Networking/FoundationAPIClient.swift`, journal 승격 파일 | E1-2 | 계약 §3 오류 매핑 전수, unknown outcome 같은 키 유지, slot 분리, RATE_LIMITED 자동 retry 금지. Q7 동일 terminal decision 반복은 오류가 아닌 멱등 성공 경로로 처리, Q5 비관계 차단 균일 PT404는 unavailable로 처리 | 오류 코드 매핑 테스트, journal slot·계정 분리 테스트, 동일 결정 재탭 테스트 | 계약 §3 표의 코드가 generic으로 뭉개지지 않음(도달 불가 5종은 allowlist 포함 확인), 재탭 중복 효과 없음 |
| E1-4 Home hydration | `ios/Reel/Home/HomeView.swift`, `NoticesView.swift`, 상태 모델 | E1-2, E1-3 | my_teams+batches+inbox 합성, 상한·대기 카운트 서버 정본, 회수 알림 제거, 단건 읽음 | hydration·inbox 합병 테스트 | 재실행 후 상태 복원, 끝난 행 generic 표시 |
| E1-5 초대 흐름 | `ios/Reel/Team/TeamWaitingViews.swift`, `Onboarding/FriendStepView.swift`, 딥링크 신규 | E1-2~E1-4 | 링크 발급·공유·재발급 안내, 전화 초대(회원 조회 UI 제거), preview, 수락·거절·철회, 선택 대기, 팀원 선택. Q3: waiting 보유 중 다른 초대 거절 시 기존 waiting 화면·만료·선택 권한 유지 | fragment 파싱, 발급 응답 유실, 상태 전이 UI 테스트, waiting 중 거절 시나리오 | 계약 §4.2 전 상태 도달 가능, 토큰 query·로그 노출 없음 |
| E1-6 팀·조건 흐름 | `ios/Reel/Team/TeamPlanViews.swift`, `TeamPhotoViews.swift`, 승인 화면 신규 | E1-4 (제한 계정 탈퇴 연결은 R2-E-0b 선행) | 팀 프로필 CAS 편집, 조건 작성·승인·반려·새 버전, stale 재조회, 탈퇴, unavailable 종료. 팀 사진 UI 비활성. Q2 조건 입력 검증(최소 1일·미래 슬롯 1개 Asia/Seoul, 활동 0~5개·각 20자, 프로필 지역 목록+anywhere), Q7 승인·반려 재탭 멱등 성공 | 조건 상태 전이, VERSION_CONFLICT 복원, 조건 최소값 검증 테스트 | 계약 §4.3 전 상태, 승인≠매칭 시작 표시 없음, 빈 일정 제출 불가 |
| E1-7 Safety 흐름 | `ios/Reel/Home/MeView.swift`, Formation 진입점 신규, 신고 시트 | E1-4. Q1 신고 시트·Q4 목록은 0b 없이 진행 가능, 차단 인가·제한 계정 예외 연결만 R2-E-0b 선행 | 차단 확인·완료 후 화면 종료, 해제 비복원 안내, 신고 제출, 본인 목록. Q1 신고 시트(사유 5종 1개 필수, 상세 선택·other 필수, 차단과 독립), Q4 차단 목록 닉네임 표시, Q5 차단 진입점은 관계 화면(활성 팀·차단 목록)에서만, Q6 제한 계정 block/report 접근 경로(0b 후) | 차단 후 캐시 정리, unavailable 처리, 신고 입력 검증 테스트 | 계약 §4.4, 차단 비노출 문구 검수, 임의 UUID 차단 UI 없음 |
| E1-8 사진 로더·privacy | 사진 로더 신규, 도메인 모델 `UIImage?` 교체 | E1-2 | photoRef 기반 로딩, 단계별 표시 범위, 종료·차단·계정 전환 시 purge | 캐시 무효화, 계정 전환 늦은 응답 폐기 테스트 | 계약 §5 전 항목 |
| E1-9 계약·회귀 테스트 정리 | `ios/ReelTests/`, `ios/ReelUITests/` | E1-5~E1-8 | Demo 동작 테스트를 실제 계약 기준으로 갱신, R1 이관 UI 검증 준비 | 전체 XCTest/XCUITest | CI ios-app green, NOT_RUN 명시 |

변경 범위: `ios/` 내부만. backend·migration·workflow·Expo 수정 금지.
R2-E Q5 관계 게이트(SAFE-R2D-09)와 Q6 안전 기능 예외(SAFE-R2D-04,
TEAM-R2B-02)의 backend 수정은 R2-E-0b(§6)로 분리된 별도 PR에서
수행한다. **R2-E-0b 완료가 E1-6 제한 계정 탈퇴와 E1-7 차단·신고
연결의 선행 조건**이며, 그 전까지 해당 진입점은 현행 동작 소비 또는
비활성으로 둔다. 기존 Demo/local 화면을 실제 backend와 연결하는 원칙과
mock isolation(Demo 격리, Release fail-closed)은 유지한다.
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
| F-06 | 조건 v1 작성→상대 승인→수정 v2→반려→v3. 빈 일정·과거 슬롯만으로 제출 시도, 동일 결정 재탭 | 승인 무효화, 반려 버전 종단, 라운드·예치 없음. UI 최소값(Q2) 미달 제출 차단, 동일 결정 반복 멱등 성공(Q7) |
| F-07 | 팀 탈퇴→해체→같은 구성원 재구성 | 상한 해제, 상세 404 unavailable, 재구성 가능 |
| F-08 | waiting 중 차단, 승인 조건 있는 팀 차단 | 대기 종료 generic, 팀 해체, 사진·상세 접근 종료, 차단 비노출 |
| F-09 | unblock 후 기존 초대·팀 확인 | 복원 없음, 새 초대만 가능. 단 미가입 번호 초대 예외(SAFE-R2D-08)는 현행 동작으로 기록하고 PASS로 주장하지 않음 |
| F-10 | 신고 제출(사유 5종, other 상세 필수 검증)→본인 목록 조회 | 대상 통지·제재 없음, statement 비노출, 사유 미선택·other 상세 누락 제출 차단(Q1) |
| F-11 | 발급 응답 유실 시뮬레이션(전송 중단) | 같은 키 재시도→재발급 안내, 중복 batch 없음 |
| F-12 | mutation 응답 유실·네트워크 끊김·앱 재실행 | 같은 키 복원, 중복 효과 없음 (R1 이관) |
| F-13 | revision 충돌(동시 편집), JWT 만료 | 재조회 후 재입력, 재인증 후 stale 폐기 (R1 이관) |
| F-14 | 사진 reserve/upload 중 앱 종료·재실행 | pending 복원 또는 안전한 재시도 (R1 이관) |
| F-15 | 계정 전환·로그아웃 | 이전 계정 팀·초대·사진·화면 잔존 없음, 늦은 응답 폐기. journal은 Owner Decision B(§7)로 계정별 보존 — 타 계정 조회·재사용 불가, 동일 계정 재로그인 시 동일 key 복구, 자동 재실행 없음 |
| F-16 | 딥링크 fragment 진입(가입 전/후) | 큐 보관 후 한 번만 소비, 서버 재조회 후 수락 화면, 토큰 로그 없음 |
| F-17 | inbox 수신→목적지 이동→읽음, 관계 소멸 후 inbox | destination 재조회 합성, 회수 알림 제거 |
| F-18 | 제한 계정 진입 | 상태 안내+탈퇴 경로, 일반 Formation 거부. R2-E-0b 후 최소 projection으로 대상을 식별해 block/report/team leave만 성공(R2-E Q6), 철회 세션은 거부 유지 |
| F-19 | 동시 선택 경합(상한·동일 쌍·차단) | 정확히 1건 성공, 패자는 generic 오류, 차단 선행 시 팀 0건 |
| F-20 | reissue 후 구 토큰 respond, withdraw, cancel_invitation vs close_unselected 구분, 해체↔재구성 경합 | 구 토큰 `INVITE_INVALID`, waiting 종료는 batch 마감·취소·만료로만, 경합 시 활성 팀 최대 1개 |
| F-21 | Release 빌드 점검 | Demo/fake 성공 경로 없음, 미연동 시 fail-closed |
| F-22 | waiting 보유 중 다른 초대 거절 | 별도 declined 기록+초대자 통지, 기존 waiting·만료·선택 권한 불변(R2-E Q3) |
| F-23 | 관계 없는 UUID·없는 UUID로 차단 시도, 활성 팀 상대 차단, 중복 차단·unblock replay | 비관계·부재 대상 균일 PT404로 존재·닉네임 조회 불가, 인가 관계 차단 성공, 중복·replay 멱등(R2-E Q5, R2-E-0b 후) |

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

## 6. R2-E-0b Backend Hardening handoff (R2-E-1 선행 Slice)

R2-E Q5·Q6 확정 정책의 backend 구현 계약이다. 정책은 확정됐고 구현은
아직 없다(`DECISION_RESOLVED_IMPLEMENTATION_PENDING`). 별도 PR에서
Muse가 구현하고 Codex 독립 검토를 거친다. 신규 migration은 `.015`
또는 실제 최신 순번 다음을 사용하며 `.001`~`.014`는 보존한다.
공식 B4/B6 완료, R2 전체 완료, Gate 2/3 GO 승격이 아니다.

### 6.1 Required scope

1. SAFE-R2D-09: 관계 기반 block target authorization.
2. SAFE-R2D-04: 제한 계정의 block/report capability 예외(기존 차단
   조회·해제 포함, 계약 §7.1).
3. TEAM-R2B-02: 제한 계정의 Team leave capability 예외.
   2·3의 실행에 필요한 제한 계정용 최소 읽기 projection(본인 활성 팀
   teamId·partnerUserRef·partnerNickname만)을 함께 제공한다. 일반
   Formation 조회(my_teams·team_detail)는 계속 거부한다.
4. COND-R2C-03: 현행 구현이 Q7 확정 정책과 일치함을 확인했으므로
   수정 범위에서 제외한다(계약 §7 단서 포함). 단 0b 회귀 테스트에
   동일 결정 반복·반대 결정·stale·같은 키 다른 payload 케이스를
   포함해 일치를 고정한다.

### 6.2 Architecture analysis (현행 근거)

- Capability/lifecycle: `account_state`는
  `normal|restricted|underage|deletion_pending` 상태 플래그이며
  `formationAllowed`는 가입 완료+normal+not revoked다. 제한·미성년
  전이 writer는 migration에 없고(운영/R8 UNKNOWN), 삭제 요청 경로는
  access 철회+전 세션 폐기를 동반한다. 예외는 `formationAllowed`를
  풀지 않고 safety/leave 전용 actor predicate로 좁힌다.
- 대상 함수: `safety_block`·`safety_unblock`(`.014` 최종본),
  `safety_report_submit`·`safety_blocks_reports`(`.013`),
  `team_leave`(`.009`), `formation_team_dissolve_internal` 재사용.
- userRef 노출 경로는 활성 팀 상대(`partnerUserRef`, `members[].userRef`,
  `authorRef`, `updatedBy`)와 본인 차단 목록(`targetUserRef`)뿐이다.
  waiting·초대·inbox·신고 목록은 userRef를 제공하지 않는다.
- Operation/receipt/replay: scope=(actor, action, target, key).
  block 같은 key replay는 cascade heal+현재 projection, unblock 후
  replay는 재차단 없이 현재 상태 반환. 새 key 중복 block은 멱등
  성공+원래 blockedAt 유지+rate 미소모. 제한 상태에서는 현재 replay도
  게이트에서 거부되므로 예외 predicate가 replay 경로를 포함해야 한다.
- Lock order(현행 정본 유지): live actor session → 양쪽 inviter
  advisory(정렬) → 양쪽 account guard UPDATE(정렬) → capability/관계
  재검증 → domain 행(batch→invitation→acceptance→token→team, id 정렬)
  → receipt/operation/outbox/inbox. 관계 predicate는 양쪽 advisory
  보유 후 domain lock 전에 평가한다.
- 보안 경계: 공개 RPC는 `security definer set search_path=''`,
  `reel_private` revoke 후 authenticated grant만, 전 private 테이블
  RLS enable+정책 없음. 0b 신규 함수·predicate도 같은 경계를 따른다.

### 6.3 항목별 구현 계약

| Issue | Current behavior | Required behavior | Affected functions | Reusable primitives | Required changes | Regression tests |
|---|---|---|---|---|---|---|
| SAFE-R2D-09 (Q5) | 존재하는 임의 UUID 차단 가능. 없는 대상 PT404 vs 있는 대상 성공, 차단 후 목록에서 현재 닉네임 조회 가능. 제한 actor는 guard lock 순서 때문에 없는 대상 404/있는 대상 403으로 갈리고, rate 소진 시 429/404로 갈림 | 활성 Team 상대와 활성 본인 차단 상대만 차단 허용. 같은 key replay는 현재 projection만 반환(block·unblock 공통). 없는 계정·관계 없는 계정·역방향 차단만 있는 상대는 균일 PT404. unblock은 활성 본인 차단이 있을 때만 성공, 그 외 균일 PT404(새 key 중복 unblock 포함). unblock 후 재차단은 새 인가 관계가 있을 때만 허용. rate는 게이트 통과+신규 차단일 때만 소모 | `safety_block`, `safety_unblock`, guard lock 변형, 신규 relation predicate | `formation_pair_blocked`, `formation_same_active_team`, `formation_active_team_pair`, receipt/replay, cascade heal | relation predicate 신설(활성 팀 쌍 또는 기존 본인 차단), 존재 검사를 predicate에 흡수, 대상 guard 부재 시 던지지 않는 lock 변형으로 actor capability→predicate 순서 고정, unblock 자격 검사, rate 소모 시점 이동. waiting·종료 관계 진입점과 신고 관계 게이트는 범위 밖(계약 §7.2 잔여 결정) | §6.4 1~5, 10~12 |
| SAFE-R2D-04 (Q6) | 제한·미성년·삭제대기 계정은 block/report/unblock/목록 전부 `ACCOUNT_RESTRICTED`(삭제 실제 경로는 세션 폐기로 PT401/PT404). replay도 거부. `my_teams`·`team_detail`도 거부라 대상 ID 획득 경로 없음 | live session+not revoked+가입 완료인 `restricted`/`underage` 계정은 block/report/기존 차단 조회·해제 허용. 본인 활성 팀 최소 projection(teamId·partnerUserRef·partnerNickname만) 조회 허용. 일반 Formation은 계속 거부. 철회 세션·타인 actor 거부 유지. 관계 인가(Q5 predicate)와 rate 유지 | `safety_block`, `safety_unblock`, `safety_report_submit`, `safety_blocks_reports`, 신규 safety actor predicate, 신규 최소 projection RPC | `formation_actor_account`/`live_subject`, guard lock, receipt/replay, `formation_active_team_pair` | `formation_require_formation`과 분리된 safety 전용 predicate 신설(상태 검사만 완화, session·revoked·가입 완료 검사는 유지), 4개 RPC 게이트 교체, replay 경로 포함, 최소 projection RPC 신설(프로필·사진·조건·초대 정보 제외). `formationAllowed` 자체는 변경 금지 | §6.4 6~12 |
| TEAM-R2B-02 (Q6) | 제한 구성원은 본인 `team_leave` 불가, 상대 탈퇴로만 해체 | 위와 같은 제한 계정은 기존 Team 탈퇴 허용. 해체·registry 삭제 원자성, 상대 generic 통지, 비복원 유지. 새 팀 생성·조건 수정 등 일반 기능은 계속 거부 | `team_leave`, `formation_team_dissolve_internal` | safety actor predicate(공유), active-pair registry, receipt/replay | `team_leave` 게이트를 safety/leave predicate로 교체. 멤버 확인·활성·비차단 재검증과 lock order 유지 | §6.4 6~12 |
| COND-R2C-03 (Q7) | 동일 결정 반복 멱등 성공, approval/outbox 중복 없음, 반대 결정 `INVALID_STATE`, stale `VERSION_CONFLICT`, 같은 키 다른 payload conflict | 현행 유지(수정 없음). 새 키 중복 시 receipt/operation 감사 행 생성은 approval evidence가 아님을 테스트로 고정 | `team_condition_decide`(무수정) | 기존 receipt·approval PK·outbox unique backstop | 없음. 회귀 케이스만 추가 | §6.4 11 |

기존 임의 차단 행은 출시 전 로컬 데이터뿐이므로 grandfathering 정책을
새로 만들지 않는다. 0b migration은 기존 차단 행을 삭제하지 않으며,
목록 닉네임은 본인 차단 기록 범위(Q4)로 유지한다.

### 6.4 Acceptance tests

1. 인가된 관계(활성 Team 상대) 차단 성공과 기존 cascade(대기 종료,
   초대 취소, 팀 해체, inbox 회수) 불변.
2. 관계 없는 UUID와 존재하지 않는 UUID의 차단 응답이 동일
   PT404이며, 어느 쪽으로도 계정 존재·닉네임을 조회할 수 없음.
   제한 actor와 rate 소진 상태에서도 응답이 갈리지 않음.
3. 역방향 차단만 있는 상대, 본인 신고 이력만 있는 상대는 차단 자격이
   되지 않음(균일 PT404).
4. 차단 후 기존 block 조회(SAFETY-03)와 unblock 성공. 비차단 대상
   unblock은 균일 PT404. unblock 후 기존 팀·대기·조건 비복원.
5. 같은 key replay(block·unblock 모두 현재 상태 반환, 재차단·재실행
   없음), 새 key 중복 block 멱등 성공+blockedAt 유지+rate 미소모,
   새 key 중복 unblock 균일 PT404, unblock 후 관계 없는 재차단
   균일 PT404.
6. 제한 계정(`restricted`/`underage`, live session)의 block, report,
   기존 차단 조회·해제, Team leave 성공. 최소 projection으로 본인
   활성 팀 teamId·partnerUserRef를 얻어 실행할 수 있고, 그 외 프로필·
   사진·조건 정보는 반환되지 않음.
7. 제한 계정의 일반 Formation(초대 생성·수락·선택·팀 프로필·조건
   저장/결정·사진 접근)은 계속 `ACCOUNT_RESTRICTED` 거부.
8. 철회된 session, 삭제 요청 후 세션, 타인 actor 위조 요청 거부.
   가입 미완료 계정은 `REGISTRATION_INCOMPLETE` 유지.
9. 제한 계정 Team leave와 active-pair registry 삭제의 원자성,
   상대 슬롯 해제, 해체 통지 generic 유지.
10. Block/leave/revoke/choose 경합과 상호 차단·toggle 경합에서 기존
    cascade·비노출·단일 성공 불변조건 보존. deadlock 없음.
11. 기존 R1/R2-A/B/C/D DB·HTTP 회귀 전체, Q7 decide 반복 케이스
    포함: 동일 결정 멱등 성공, 반대 결정 `INVALID_STATE`, stale
    `VERSION_CONFLICT`, 같은 키 다른 payload conflict, 해체·차단 후
    같은 키 replay는 현재 관계 재인가로 PT404, 제한 후 replay는
    PT403(안전 기능 예외 대상 아님).
12. Clean migration(`.001`~신규) 설치와 직접 upgrade(직전 버전→신규)
    검증. upgrade 직접 실행 증거가 CI에서 NOT_RUN이면 그 사실을
    명시하고 PASS로 기록하지 않음.

### 6.5 완료 경계

R2-E-0b 완료는 Q5·Q6 backend 동작의 로컬 구현 완료일 뿐이다.
SAFE-R2D-08 P1, INV-R2A-01/02, suppressed dispatch masking 잔여,
직접 upgrade CI NOT_RUN, 실제 provider/staging/device 미검증은
그대로 유지되며 Gate blocker를 해제하지 않는다(§5).

## 7. E1b/E1c journal 소비 계약 (Owner Decision B, 2026-12-23)

E1A-P2-04(로그아웃 시 journal 삭제로 인한 미확정 key 유실)를 E1b 착수
차단 P1으로 격상해 확정한 결정이다. 공통 계층
(`MutationJournal`·`FormationHomeStore.performMutation`)이 아래를
보장하고, E1b/E1c 화면은 이를 전제로 소비한다.

- 인증 세션과 mutation 의도의 수명을 분리한다. 로그아웃·계정 전환·
  세션 폐기·제한 계정 진입은 토큰·화면·사진 캐시만 비우고, 계정별
  journal 항목(key+HMAC digest, 원문 payload 없음)과 HMAC 키를
  보존한다. 삭제는 확정 결과 후 항목 제거와 계정 삭제 확정 시 전체
  erasure뿐이다.
- 동일 계정 재로그인·앱 재실행 시 새 Home store가 미확정 slot을
  unknown-outcome 마크로 복구한다. 로그인·foreground·refresh가
  mutation을 자동 재실행해서는 안 되며, 사용자의 명시적 재시도만
  기존 key와 동일 canonical payload로 dispatch한다.
- 다른 계정의 store는 자기 namespace만 본다. 타 계정 journal의
  조회·재사용·재실행·삭제 경로는 만들지 않는다.
- `performMutation(slot:payload:operation:)`의 payload는 operation이
  실제로 보내는 값의 canonical form이어야 한다(정규화된 전화번호,
  정렬된 집합형 배열, expected revision 포함). 미확정 slot에서
  payload가 바뀌면 공통 계층이 dispatch 없이 `unknownOutcome`으로
  거부한다. 화면은 unknown 마크가 있는 slot의 payload 편집을 잠그고
  원래 의도 재시도를 먼저 제시해야 한다.
- 미확정 의도의 해소는 동일 payload 재시도의 receipt replay 또는
  RPC별 서버 계약으로 적용/미적용/대체가 증명될 때의 명시적
  `finish(slot)` 조정만 허용한다. 확정 도메인 거절
  (`FormationFailure.isConfirmedRejection`)은 **신규 의도**의
  dispatch가 적용되지 않았음을 확정해 그 의도를 종료할 뿐이다.
  기존 미확정 의도의 재시도가 거절돼도 journal을 삭제하지 않는다:
  capability(`ACCOUNT_RESTRICTED`/`REGISTRATION_INCOMPLETE`/
  `FORBIDDEN`)·상태·버전·검증·재인증 검사는 서버
  `receipt_lookup`보다 먼저 실행될 수 있고(예: `.007
  invite_link_create`), client-side validation은 dispatch 전에
  끝나므로, 재시도 거절은 원래 dispatch의 미적용을 증명하지
  못한다. 인증·토큰 발급 실패, rate limit, generic, idempotency
  conflict, provider unavailable도 마찬가지다. 화면은 거절을
  받은 재시도를 확정 실패로 표시해 payload 편집을 풀어서는 안
  되며, 제한 해제·상태 복구 후 동일 key·동일 payload의 명시적
  재시도를 제시해야 한다.
- 조정 규칙은 RPC별로 착수 전에 정한다. expected-revision
  CAS(조건 저장, 온보딩 `profile_save`)는 늦은 원래 commit이
  새 의도를 중복·덮어쓰지 못하므로 reload 조정으로 해소할 수
  있다. superseded policy version에 대한 consent 의도도 서버가
  receipt·효과 전에 stale version을 거절하고 현재 동의 상태가
  version-scoped이므로 reload에서 종료할 수 있다. 그러나 CAS
  없는 상태 설정(current-version consent, 사진 공개 설정 등)은
  projection이 현재값을 보여줘도 원래 요청이 아직 commit될 수
  있어 projection만으로 finish하지 않는다. 명시적 동일 값
  재제출(receipt replay)로 해소하고, 반대 값 변경은 그 확인
  전까지 거부된다. 그 외 mutation은 projection이 적용/미적용을
  증명할 때만 finish한다. unknown 마크만 있고 journal 항목이
  없으면(이미 확정된 의도) 새 key dispatch를 한 번 거부하고
  refresh를 요구한다.
- journal 손상·HMAC 키 유실·payload 불일치는 fail-closed
  (`unknownOutcome`, dispatch 없음)다. 새 key로 우회하지 않는다.
- 보존 기간은 서버 receipt 정책(RTD-02)과 연계한다. TTL 확정 전
  클라이언트 임의 만료·새 key 재실행을 금지한다. 환경(local/prod)
  namespace 분리는 프로덕션 배선(R8) 전 마이그레이션과 함께
  확정해야 하는 P2 잔여다. 계정 삭제가 기기 밖에서 확정돼 제한
  상태로만 진입하고 계정 ID를 알 수 없는 경우, 보존 항목은 타
  계정에 노출·실행되지 않는 상태로 남는 것도 같은 잔여로 기록한다.

## 8. Waiting 서버 복원 (.016, 2026-12-23)

E1b의 BACKEND_FIX_REQUIRED(수락자 waiting 재발견 경로 부재, 계약
§4.1)를 migration `.016` `invite_my_waiting()`으로 해소한다. E1c
선행 구현이 아니며 조건 편집·승인, block/report 진입점은 포함하지
않는다.

- 서버: 본인의 살아 있는 waiting만 최소 DTO
  `{acceptanceId,inviteBatchId,state,respondedAt,waitExpiresAt,
  counterpartyProfileSummary}`로 반환한다. counterparty 요약은
  `invite_wait_status` waiting 단계와 동일하고, terminal·차단 쌍·
  닫힌 batch는 제외하며 빈 목록은 성공이다. 게이트는
  `invite_wait_status`/`invite_withdraw`와 같은 formation 게이트로,
  Q6 안전 예외는 확장하지 않는다. 만료 waiting은 조회 시 지연
  전이+통지 1회. `my_teams.waitingSelectionCount`는 목록과 같은
  술어로 정렬했다.
- 클라이언트: `FormationAPI.myWaiting()` +
  `FormationFlowStore.refreshWaiting()`가 서버 목록을 권위 있는
  출처로 교체한다. 로컬 waiting 캐시는 쓰지도 읽지도 않으며
  (구버전 항목 무시, 계정 삭제 시 정리만), 일시 실패는 마지막
  투영+실패·재시도로 표시하고 빈/간격 상태를 만들지 않는다.
  로그아웃·계정 전환 purge와 세대 검사가 행 누출을 막는다.
  mutation journal 계약(§7)은 불변이다.
- 검증: `tests/invitation-db.mjs` waiting recovery check(복수·
  타 계정·종료·만료 경계·차단·닫힌 batch·게이트·grants·동시성),
  `local.sh upgrade-waiting-recovery`(.015 seeded waiting),
  Swift mock-transport E1B-03/04·WR-01~04(새 기기·재로그인·복수·
  종료 제거·실패 유지·계정 전환). mock/CI는 실제 HTTP·provider·
  staging·device 검증이 아니며, SAFE-R2D-08·INV-R2A-01/02 이관과
  R2/B4/B6/Gate 경계는 그대로다.

## 9. R2-E-1c 조건·안전 연결 (2026-12-23)

기준선 main `9102821`(PR #105 병합). E1-6 조건 절반과 E1-7을
구현한다. backend·migration·Expo·workflow 변경 없음,
BACKEND_FIX_REQUIRED 신규 없음(제한 계정 domain accountId는 기존
`identity_context` capability로 바인딩; 삭제 대기·revoked는 반환이
거부되고 안전 기능도 거부 대상이라 Store를 만들지 않는다).

- 공통: `performMutation` journal 엔진을
  `Networking/FormationMutationRunner.swift`로 추출해 일반 Home과
  제한 안전 Store가 동일 계약(PR #101/#102)을 공유한다. slot·payload
  규약은 계약 §4.5 표가 정본이다.
- 조건: `FormationFlowStore.saveCondition/decideCondition/
  loadCondition/retryDecideCondition` + `ServerConditionView`.
  신규 제출만 Q2 최소값·지역 코드·서버 날짜 범위를 강제하고,
  미확정 동일 payload 재시도는 시간 경과로 막지 않는다. base
  version CAS 조정은 team_profile_save와 같은 규칙이다.
  `applied`는 R4까지 null이며 승인≠매칭 시작을 화면에 명시한다.
- 안전: 차단 성공 시 팀·waiting·inbox·조건·사진 투영을 무효화하고
  재조회한다(.016 waiting 서버 복원 유지, stale 재노출 없음).
  신고는 Q1 taxonomy 클라이언트 강제, 차단과 독립, 원문 비영속.
  진입점은 서버 인가 관계뿐이다.
- 제한 계정: `RestrictedSafetyStore`(targets·block·unblock·
  report·목록·leave)와 `RestrictedSafetyView`. 가입 완료
  restricted/underage만 개방하고 일반 Formation·Home Store는
  만들지 않는다. 로그아웃·계정 전환·늦은 응답 격리와 journal
  보존(Owner Decision B)은 일반 흐름과 동일하다.
- 검증: `FormationConditionSafetyTests`(mock transport) +
  제한 라우팅 테스트. 실제 HTTP·simulator E2E·시각 회귀·provider·
  staging·device는 R2-F/R8 범위로 NOT_RUN을 유지한다. F-05/06/08/
  10/12/15/17/18/21/23의 실제 스택 판정은 R2-F에서 수행하며
  mock PASS로 대체하지 않는다.
- 이관 유지: SAFE-R2D-08, INV-R2A-01/02, 신고 서버 taxonomy
  강제(R-36/B4), waiting·종료 관계 차단·신고 관계 게이트(계약
  §7.2), decide 미확정 중 version 교체 시 slot fail-closed(P2).
  R2 `LOCAL_COMPLETE`, B4/B6 완료, Gate GO 선언이 아니다.

## 10. R2-E 통합 검토 (2026-12-23)

기준선 main `281b1e8`(PR #106 병합). PR #98/#99/#101/#102/
#104/#105/#106과 관련 backend 계약을 4개 트랙(journal,
인가·프라이버시, 계약 대조, 상태머신·통합)으로 독립 검토해
P0 0건, 현재 범위 P1 5건을 최소 수정했다. 상세는 계약 §4.6.

- 계정+slot 프로세스 dispatch registry로 세션 전환 경합의
  동일 의도 동시 dispatch(새 key 중복 효과 경로)를 거부한다.
- 차단·탈퇴 eviction을 pending-action 차단, waiting 전체,
  일반 leave, 늦은 Home snapshot(tombstone)까지 완전하게
  했다. 관계 세대 가드로 acceptances·조건·사진 늦은 부활도
  막는다.
- 미확정 조건 저장은 과거·지평선 밖 날짜 재입력으로 동일
  payload 재시도가 가능하고, 팀 상한에서도 초대 표면과
  미확정 재시도 진입점이 유지되며, 일반 leave pending
  재시도가 안전 목록에서 도달 가능하다.
- 검증: `FormationIntegratedReviewTests`(mock transport)
  회귀 테스트를 수정 전 실패로 확인한 뒤 수정 후 CI로
  확인한다. 실제 HTTP·simulator E2E·provider·staging·device는
  R2-F/R8 NOT_RUN 유지, F-01~F-23 실제 스택 판정은 R2-F다.
- 잔여 P2: 적용 후 응답 유실 orphan slot 일부(withdraw·token
  respond·batch manage·superseded decide), payload 망각 시
  slot 차단(원문 비영속의 대가), 본문 없는 HTTP 404 확정
  거절 간주, 텍스트 길이 단위 차이(COND-R2C-06), member
  초대 인박스 목적지 상태 미조회, navigation 세부 계약.
  기존 이관 SAFE-R2D-08, INV-R2A-01/02, R-36/B4, RTD-02는
  그대로다. R2 `LOCAL_COMPLETE`/Gate GO 선언이 아니다.

## 11. R2-F 로컬 실스택 검증 (2026-12-23)

기준선 main `80ee9a3b`(PR #107 병합). Linux VM에서 Supabase CLI
3.5.0 네이티브 런타임으로 격리 foundation 스택(PostgreSQL 17.12,
Auth, PostgREST, Storage, Edge Functions, invitation worker)을
기동해 migration `.001`~`.016` clean install 후 전체 스위트를
실행했다. Docker·Xcode·Simulator는 이 환경에 없다.

- 전체 스위트 PASS: foundation/identity SQL, shared 단위 46건,
  http-smoke(R1), profile-http(R1), invitation/team/condition/
  safety HTTP+DB, 신규 `formation-e2e-http`(F-03 동일 batch
  순차 2명 선택·마감 시 미선택 통지 1회, F-04 4팀 상한
  `TEAM_LIMIT_REACHED`, F-11/F-12 동일 key·동일 payload replay
  시 DB 효과 1회, F-19 동시 선택 race 2종, F-22 waiting 중
  거절, 새 로그인 waiting 복원). PASS 마커 120건.
- 직접 upgrade 실행 PASS: `upgrade-r2a`(INV-R2A-16),
  `upgrade-r2b`(TEAM-R2B-03), `upgrade-r2c`(COND-R2C-07),
  `upgrade-r2d`(SAFE-R2D-01), `upgrade-r2e0b`,
  `upgrade-waiting-recovery`(.015→.016). 단, waiting-recovery
  cleanup이 `invitation` check constraint(state='accepted'이면
  acceptance_id 필수) 위반으로 실패하던 결함을 발견해
  `state='open'` 동시 갱신으로 최소 수정 후 재실행 PASS.
  이 6종은 현재 CI(`backend-foundation.yml`)가 실행하지 않는다
  (CI는 upgrade/r1a/r1b/r2-foundation까지만). workflow 수정은
  소유자 로컬 적용 대상이라 PR 본문에 적용 지침을 분리했다.
- F-01~F-23 서버 판정: F-01/02/05/06/07/08/10/13/14/17/18/20/23
  기존 HTTP·DB 스위트 PASS, F-03/04/11/12/19/22 신규 e2e PASS,
  F-09 unblock 비복원 PASS이나 미가입 번호 예외
  SAFE-R2D-08은 현행 동작 기록일 뿐 PASS 주장이 아니다.
  F-15/16 서버 경계 PASS, 클라이언트 잔존·딥링크 큐는 mock
  증거만 있다. F-21은 소스 가드 검사 PASS, Release 바이너리
  검사는 macOS 부재로 NOT_RUN(CI ios_release 조건부).
- NOT_RUN: SwiftUI Simulator 실행·시각 검수(Dark Mode, Dynamic
  Type, Safe Area 포함), 클라이언트 실스택 UI 여정, 앱
  재실행·종료 복원, Release 실행. 따라서 R2
  `LOCAL_COMPLETE` 선언은 보류한다. 서버 실스택·upgrade·
  회귀는 통과했고 현재 범위 P0/P1 미해결은 0건이다.
- 이관 유지: SAFE-R2D-08, INV-R2A-01/02, R-36/B4, RTD-02.
  B4/B6 완료·Gate GO 선언이 아니다.
