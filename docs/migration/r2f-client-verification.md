# R2-F SwiftUI 실스택 검증

## 판정

검증 진행 중. `R2 LOCAL_COMPLETE` 보류.

검증 기준은 [R2 Client Handoff §4](r2-client-implementation-handoff.md#4-r2-f-인수-시나리오)다. [PR #108](https://github.com/mindangdang/Reel/pull/108)에서 병합된 `main` `160c181`을 기준으로 작업했다. 서버 실스택 검증과 migration upgrade 6종은 [기존 증거](r2-client-implementation-handoff.md#11-r2-f-로컬-실스택-검증-2026-12-23)를 재사용했다.

macOS 27.0 (26A428) arm64, Xcode 27.3 (27C47), iOS 27.3 iPhone 17 Simulator, Docker Engine 29.10.2, Supabase CLI 3.5.0에서 실행했다. 별도 체크아웃과 Docker/Supabase 프로젝트로 환경을 격리했다. 실제 로컬 Auth, PostgREST, Edge, Storage와 invitation worker를 사용했다. fixture와 XCTest 원본 결과는 합성 계정과 초대 URL을 포함할 수 있어 비공개 실행 디렉터리에 보관했다.

## F01~F23

| ID | PR #108 서버 증거 | 이번 SwiftUI Simulator 증거 |
| --- | --- | --- |
| F01 | PASS | 링크 생성, 시스템 공유 시트의 복사, 실제 딥링크 preview·수락, 팀원 선택을 실행했다. 복사와 OS 진입은 각각 검증했고 딥링크에 별도 fixture 링크를 사용했다. |
| F02 | PASS | NOT_RUN. 다섯 번호 입력과 resend 제한의 화면 검증이 남았다. |
| F03 | PASS | 선택 1건 확인. 동일 batch에서 복수 선택 UI는 NOT_RUN. |
| F04 | PASS | 활성 팀 4개에서 새 팀 만들기와 초대 링크 발급을 실행했다. 수락자 상세에서 5번째 선택 버튼이 비활성임을 확인했다. 상대 상한은 서버 증거를 사용한다. |
| F05 | PASS | PASS·얼굴 확인을 하지 않은 합성 계정으로 초대·수락·팀 선택. R1에서 매칭 자격 미충족 표시 확인. 조건 승인은 별도 검증 대상. |
| F06 | PASS | 검증 중. |
| F07 | PASS | 검증 중. |
| F08 | PASS | 차단 접수 후 refresh 실패와 과거 응답 지연의 실스택 UI 검증이 남았다. |
| F09 | PASS, SAFE-R2D-08 제외 | NOT_RUN. 차단 해제 후 기존 관계가 없음을 보여 주는 화면 검증이 남았다. |
| F10 | PASS | 검증 중. |
| F11 | PASS | 검증 중. |
| F12 | PASS | 검증 중. |
| F13 | PASS | NOT_RUN. revision 충돌과 세션 만료 UI 검증이 남았다. |
| F14 | PASS | R1의 실제 사진 업로드/Storage 검증까지 완료. reserve/upload 중 앱 종료와 pending 복원은 NOT_RUN. |
| F15 | 서버 경계 | 두 계정의 로그인, 로그아웃, 재로그인과 이전 계정 대기 행 격리 확인. journal 동일 키 복구와 지연 응답은 별도 검증 대상. |
| F16 | 서버 경계 | 로그인 화면에서 실제 OS URL을 열고 로그인 후 소비했다. 백그라운드에서 정상 세션에 다시 전달했다. 신규 가입 중 링크 전달은 NOT_RUN. |
| F17 | PASS | 팀 홈의 알림 버튼, 수락 알림에서 보낸 초대 상세로 이동 및 선택을 확인했다. 관계 종료 후 회수의 화면 검증이 남았다. |
| F18 | PASS | 제한 계정 안전 화면 검증 중. R1 미성년자 안내와 탈퇴 흐름 통과. |
| F19 | PASS | 동시 경합은 PR #108 서버 증거 사용. 경합의 오류 UI는 NOT_RUN. |
| F20 | PASS | 만료·재발급·철회·취소 분기 UI는 NOT_RUN. |
| F21 | 소스 격리 증거 | 실제 Release 빌드와 local/demo/test 인자로 실행했다. 시작 화면만 진입했고 빌드 산출물 격리 검사도 통과했다. 공급자 버튼 응답 확인 중. |
| F22 | PASS | 다른 초대를 거절한 다음 원래 대기 행이 유지됐다. DB에서 다른 초대 거절 1건과 원래 수락 선택 1건을 확인했다. |
| F23 | PASS | 인가된 관계 차단 UI 검증 중. 비관계 UUID 및 replay 판정은 서버 증거를 사용한다. |

초대 계정의 배치 3건, 원래 수락 선택 1건, 별도 거절 1건, 해당 활성 팀 1건을 집계했다. 표의 서버 PASS는 기존 서버 테스트의 범위를 가리킨다.

## 결함 및 회귀

P1. 온보딩 NavigationStack이 팀 탭의 NavigationStack을 감싸 실제 기기 런타임에서 팀 제목과 Inbox 진입 버튼이 누락됐다. 서버 홈에 진입하면 탭이 자체 내비게이션을 소유하도록 수정했다. 기존 R1 실스택 XCTest를 갱신해 가입 및 재실행 후 `내 팀`, 도달 가능한 `알림`, 나 탭의 매칭 자격 안내를 검증한다. 공식 R1 러너에서 XCTest 3종과 독립 HTTP·Storage 확인이 통과했다. 초대 플로우에서 Inbox 버튼부터 상세 이동과 팀 선택도 재실행했다.

## 화면

- [팀 홈 및 알림 버튼](r2f-client-evidence/formation-home.png)
- [딥링크 초대 preview](r2f-client-evidence/invite-preview.png)
- [프로세스 재실행 후 대기 복원](r2f-client-evidence/waiting-relaunch.png)
- [Inbox 알림에서 이동한 상세](r2f-client-evidence/inbox-destination.png)
- [Release Dark Mode 및 큰 글자](r2f-client-evidence/release-dark-dynamic.png)

Light에서 팀 홈·초대·대기·Inbox 상세의 카드, 상단 여백, 탭 위치와 주요 버튼을 확인했다. Release Dark Mode에서 접근성 글자 크기로 회원가입 문구가 줄바꿈되고 공급자 버튼은 화면에 남았다. Reduce Motion과 전체 오류·로딩 상태의 시각 검수는 별도 검증 대상이다.

## CI 및 이관

`160c181`의 App checks와 iOS app은 성공했다. 이 PR의 최신 테스트 병합 커밋은 별도로 확인한다.

SAFE-R2D-08, INV-R2A-01/02, R-36/B4, RTD-02와 [기존 P2 이관](r2-client-implementation-handoff.md#11-r2-f-로컬-실스택-검증-2026-12-23)을 유지한다. 원격 배포 및 병합은 수행하지 않았다.
