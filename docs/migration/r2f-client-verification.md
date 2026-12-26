# R2-F SwiftUI 실스택 검증

## 판정

`R2 LOCAL_COMPLETE` 보류. 미실행 분기와 실행 실패는 아래에 명시했다.

검증 기준은 [R2 Client Handoff §4](r2-client-implementation-handoff.md#4-r2-f-인수-시나리오)다. [PR #108](https://github.com/mindangdang/Reel/pull/108)의 `160c181`에서 확보한 [HTTP·DB 및 migration upgrade 6종 증거](r2-client-implementation-handoff.md#11-r2-f-로컬-실스택-검증-2026-12-23)를 재사용했다. `main` `8864a40`을 통합한 `48aa699`에서 로컬 스택에 추가 migration만 적용해 검증을 이어갔다. 이전 실행의 화면은 해당 시나리오의 실행 시점 기준이다.

macOS 27.0 (26A428) arm64, Xcode 27.3 (27C47), iOS 27.3 iPhone 17 Simulator, Docker Engine 29.10.2, Supabase CLI 3.5.0에서 실행했다. 별도 체크아웃과 Docker/Supabase 프로젝트로 환경을 격리했다. 실제 로컬 Auth, PostgREST, Edge, Storage와 invitation worker를 사용했다. fixture와 XCTest 원본 결과는 합성 계정과 초대 URL을 포함할 수 있어 비공개 실행 디렉터리에 보관했다.

## F01~F23

실제 앱은 `-foundation-local`로 실행했다. 응답 유실·지연은 로컬 프록시에서 실제 요청을 서버까지 전달하고 반환 시점만 조절했다. F08은 차단 이후의 재조회에 503을 반환했다. 각 행은 서버 판정과 실제 화면에서 확인한 범위를 기록한다.

| ID | PR #108 서버 증거 | 이번 SwiftUI Simulator 증거 |
| --- | --- | --- |
| F01 | PASS | 링크 생성, 시스템 공유 시트의 복사, 실제 딥링크 preview·수락, 팀원 선택을 실행했다. 복사와 OS 진입은 각각 검증했고 딥링크에 별도 fixture 링크를 사용했다. |
| F02 | PASS | 전화번호 5건(회원 3, 비회원 2)의 동일한 초대 행을 확인했다. 3분 이내 재전송 거부 시 남은 초를 표시하고 취소와 재발급을 계속 사용할 수 있었다. DB 초대 5건, 열린 배치 1건. |
| F03 | PASS | 수락자 3명 중 2명을 차례로 선택했다. 선택 가능 수 3→2→1, 배치 유지 후 명시적 마감. DB 활성 팀 2개, 선택 2명, 대기 0명, 미선택 알림 1건. |
| F04 | PASS | 활성 팀 4개에서 새 팀 만들기와 초대 링크 발급을 실행했다. 수락자 상세에서 5번째 선택 버튼이 비활성임을 확인했다. 상대 상한은 서버 증거를 사용한다. |
| F05 | PASS | PASS·얼굴 미확인 계정의 초대·수락·팀 선택, 같은 자격 상태에서 조건 승인을 실행했다. R1에서 매칭 자격 미충족 안내를 확인했다. |
| F06 | PASS | 빈 조건 제출 차단, 작성·저장 확인. v1 상세를 열고 다른 클라이언트가 v2로 변경한 뒤 이전 승인 시 충돌 안내와 최신 내용이 표시됐다. v2 승인, v3 작성 및 반려를 확인했다. DB 최종 v3 rejected. 과거 슬롯만 제출과 동일 결정 재탭은 서버 증거를 사용한다. |
| F07 | PASS | 팀 이름 변경 후 다시 열어 저장값을 확인했다. 탈퇴 후 내 팀에서 해당 카드가 사라졌다. 동일 구성원 재구성은 서버 증거를 사용한다. |
| F08 | PASS | 승인된 조건이 있는 팀에서 차단 전 조회 200을 보류하고 차단 200 이후 전달했다. 다음 조회는 503으로 중단했다. 오류 안내 중 상대 이름과 팀이 사라졌고 재조회 성공 후 빈 목록을 확인했다. DB 차단 1건, 활성 팀 0건. 대기 중 차단은 서버 증거를 사용한다. |
| F09 | PASS, SAFE-R2D-08 제외 | 차단 해제 뒤 팀과 대기 행이 복원되지 않았다. DB 차단·활성 팀·대기 각 0건. 미가입 번호 예외는 이관 항목이다. |
| F10 | PASS | 사유 미선택과 기타 상세 공란에서 제출을 차단했다. 욕설 신고 후 본인 목록과 DB 신고 1건을 확인했다. 전체 사유별 제출은 서버 증거를 사용한다. |
| F11 | PASS | 실제 링크 발급 200 응답을 프록시에서 끊었다. 같은 키 재시도에서 재발급 안내가 나오고 DB의 배치는 1건이었다. |
| F12 | PASS | 응답 유실 후 앱을 종료하고 플래그 없이 다시 실행했다. 동일 요청 버튼으로 같은 키를 보내고 DB의 배치가 1건임을 확인했다. |
| F13 | PASS | 다른 클라이언트가 지역을 저장한 뒤 이전 revision으로 제출했다. 최신 프로필 안내 후 닉네임을 다시 입력해 DB revision 2와 변경된 지역·닉네임을 확인했다. 60초 JWT 만료 후 앱을 다시 열어 내 팀과 Inbox에 진입했다. DB refresh token 회전 1건. 강제 재인증 분기는 NOT_RUN. |
| F14 | PASS | 예약 200 보류 중 앱을 종료했다. DB pending 1건, Storage 0건에서 재실행 후 중단된 사진을 취소하고 새 사진을 등록했다. 최종 DB retired 1건, 활성 미디어와 비공개 Storage 객체 각 1건. 별도 업로드 200 보류 시험에서는 재실행 후 `업로드 다시 완료`로 기존 사진을 복구했다. |
| F15 | 서버 경계 | 타 계정에 미확정 요청 버튼이 없고 원래 계정 재로그인 후 같은 키로 복구했다. 이전 계정의 팀 조회 200을 보류하고 로그아웃·다른 계정 로그인 후 전달했다. 이전 팀과 이름이 새 계정에 표시되지 않았다. |
| F16 | 서버 경계 | 로그인 전과 백그라운드에서 실제 OS 링크를 전달했다. 신규 가입 중 전달한 링크는 프로필 등록 후 한 번만 미리보기로 열렸다. 수락 후 재실행 시 DB 대기 1건을 복원했다. |
| F17 | PASS | 수락 알림에서 보낸 초대 상세로 이동하고 팀원을 선택했다. worker 알림 읽음 1건. 상대 차단 후 Inbox에서 회수된 항목이 사라졌다. |
| F18 | PASS | 제한 계정은 상태 안내 및 탈퇴 경로로 진입했다. 일반 팀 기능이 차단되고 관계 상대 차단은 성공했다. R1 미성년자 안내와 탈퇴 통과. 제한 계정 신고·팀 탈퇴·철회 세션은 서버 증거를 사용한다. |
| F19 | PASS | 같은 수락 건을 다른 클라이언트가 먼저 선택한 뒤 기존 화면의 선택 버튼을 눌렀다. 중복 진행 안내와 DB 활성 팀 1건을 확인했다. 동시 경합과 차단 선행 분기는 PR #108 서버 증거를 사용한다. |
| F20 | PASS | 수락 철회 후 대기 행 0건. 링크 재발급 후 기존 링크를 OS에서 열면 유효하지 않은 초대 안내가 표시됐다. 구 토큰 수락 시 HTTP 404 `INVITE_INVALID`, DB 대기 0건. 개별 취소·만료·경합은 서버 증거를 사용한다. |
| F21 | 소스 격리 증거 | 실제 Release에 local/demo/test 인수를 전달해 시작 화면을 확인했다. Apple·Google을 눌러도 인증이나 팀 진입이 발생하지 않았다. 연결 오류 안내가 표시되지 않았고 회원가입 시트 확인도 실패했다. Release 36개 파일에서 금지 마커 13종 부재 및 Debug 양성 대조를 확인했다. |
| F22 | PASS | 다른 초대를 거절한 다음 원래 대기 행이 유지됐다. DB에서 다른 초대 거절 1건과 원래 수락 선택 1건을 확인했다. |
| F23 | PASS | 활성 팀 상대와 제한 계정에서 인가된 대상 차단 성공. 비관계 UUID·없는 UUID 및 replay는 서버 증거를 사용한다. |

F08 첫 실행은 다른 발급 초대 2건이 남아 있어 전체 빈 화면 단언이 실패했다. 승인 조건이 있는 단독 팀으로 다시 실행해 오류 안내와 복구 후 빈 화면까지 확인했다. 표의 서버 판정은 PR #108의 검증 범위를 가리킨다.

## 미실행 범위

Simulator에서 상대 팀 상한 선택, 과거 일정만 제출, 동일 결정 재탭, 동일 구성원 재구성, 대기 상태 차단, 신고 사유 5종 각각 제출, 강제 재인증, 제한 계정 신고·팀 탈퇴·철회 세션, 동시 선택 경합, 개별 초대 취소·만료, 비관계 대상 차단 및 replay를 별도로 실행하지 않았다. 해당 서버 경계는 PR #108 증거를 사용했다. F21은 인증 차단을 확인했지만 연결 오류 안내와 가입 시트 진입을 확인하지 못했다.

## 결함 및 회귀

P1. 온보딩 NavigationStack이 팀 탭의 NavigationStack을 감싸 Simulator에서 팀 제목과 Inbox 진입 버튼이 누락됐다. 서버 홈에 진입하면 탭이 자체 내비게이션을 소유하도록 수정했다. 기존 R1 실스택 XCTest를 갱신해 가입 및 재실행 후 `내 팀`, 도달 가능한 `알림`, 나 탭의 매칭 자격 안내를 검증한다. 공식 R1 러너에서 XCTest 3종과 독립 HTTP·Storage 확인이 통과했다. 초대 플로우에서 Inbox 버튼부터 상세 이동과 팀 선택도 재실행했다.

P1. 첫 재전송의 `INVITE_RESEND_TOO_SOON`(429)을 결과 미확정으로 처리해 취소·재발급이 잠겼다. 전송 전 거부가 확정된 신규 요청만 종료하고 남은 대기 시간을 표시하도록 수정했다. 미확정 요청의 재시도는 동일 키를 유지한다. `testResendCooldownReleasesOnlyFreshInvitationAction`과 실제 5번호 재전송을 다시 실행했다.

Xcode 27.3에서 Formation 3개 테스트 스위트의 43건이 통과했다. `FormationConditionSafetyTests.testE1CScreensRender`와 `FormationFlowTests.testE1BScreensRender`는 SwiftUI ImageRenderer 실행 중 종료됐다. 수정 전 `48aa699`의 별도 빌드에서도 같은 2건이 종료됐다. R1 공식 실스택 러너는 최신 main 통합 뒤에도 3건과 HTTP·Storage 확인을 통과했다.

## 화면

- [팀 홈 및 알림 버튼](r2f-client-evidence/formation-home.png)
- [딥링크 초대 preview](r2f-client-evidence/invite-preview.png)
- [프로세스 재실행 후 대기 복원](r2f-client-evidence/waiting-relaunch.png)
- [Inbox 알림에서 이동한 상세](r2f-client-evidence/inbox-destination.png)
- [팀 4개에서 초대 발급 경로](r2f-client-evidence/formation-limit-invite.png)
- [다섯 번째 팀원 선택 제한](r2f-client-evidence/formation-limit-selection.png)
- [빈 팀 목록](r2f-client-evidence/formation-empty.png)
- [발급 응답 유실 안내](r2f-client-evidence/formation-link-unknown.png)
- [동일 키 복구 후 재발급 안내](r2f-client-evidence/formation-link-recovered.png)
- [차단 후 팀 조회 503](r2f-client-evidence/formation-block-refresh-failure.png)
- [앱 재실행 뒤 사진 업로드 복원](r2f-client-evidence/formation-photo-restored.png)
- [업로드 복구 후 프로필 확인](r2f-client-evidence/formation-photo-recovered.png)
- [Release Dark Mode 및 큰 글자](r2f-client-evidence/release-dark-dynamic.png)

- [두 명 선택](r2f-client-evidence/selected-two.png) · [마감](r2f-client-evidence/batch-closed.png) · [중복 선택](r2f-client-evidence/selection-conflict.png) · [계정 전환 후](r2f-client-evidence/account-isolation.png)
- [프로필 충돌](r2f-client-evidence/profile-conflict.png) · [철회 후](r2f-client-evidence/withdrawn.png) · [이전 링크](r2f-client-evidence/invalidated-link.png)
- [재전송 제한](r2f-client-evidence/formation-resend-limited.png) · [팀 프로필](r2f-client-evidence/formation-team-profile.png) · [탈퇴 후 목록](r2f-client-evidence/formation-left-team.png)
- [조건 저장](r2f-client-evidence/formation-condition-saved.png) · [충돌](r2f-client-evidence/condition-conflict.png) · [승인](r2f-client-evidence/condition-approved.png) · [반려](r2f-client-evidence/condition-rejected.png)
- [차단 후 복구](r2f-client-evidence/formation-block-recovered.png) · [신고 목록](r2f-client-evidence/formation-report-list.png) · [제한 계정](r2f-client-evidence/formation-restricted.png)
- [가입 중 받은 링크](r2f-client-evidence/signup-preview.png) · [Dark Mode 홈](r2f-client-evidence/formation-dark-home.png) · [초대](r2f-client-evidence/formation-dark-invite.png) · [동작 줄이기 설정](r2f-client-evidence/reduce-motion.png)
- [Release local 플래그](r2f-client-evidence/release-local-flags.png) · [공급자 버튼 탭 이후](r2f-client-evidence/release-provider-result.png)

Light와 Dark에서 팀 카드, 상단 여백, 탭, Inbox, 초대 진입, 빈 목록과 오류 안내를 확인했다. 동작 줄이기를 켠 상태에서 홈과 새 팀 만들기로 이동했다. 전화 초대 행은 일반 크기에서 일부 버튼 이름이 줄임표로 끝나고 Release 최대 접근성 글자 크기에서는 회원가입 문구가 잘린다. 공급자 버튼은 화면 안에 있다. 전체 로딩 상태 및 모든 화면의 접근성 글자 크기는 미검증이다.

## CI 및 이관

`160c181`과 [PR #110의 이전 테스트 병합 커밋](https://github.com/mindangdang/Reel/pull/110/checks)에서 App checks와 iOS app이 성공했다. 이번 갱신의 CI 결과는 별도 확인 대상이다.

SAFE-R2D-08, INV-R2A-01/02, R-36/B4, RTD-02와 [기존 P2 이관](r2-client-implementation-handoff.md#11-r2-f-로컬-실스택-검증-2026-12-23)을 유지한다. 원격 배포 및 병합은 수행하지 않았다.
