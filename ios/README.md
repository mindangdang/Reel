# Reel iOS (SwiftUI)

Reel의 정식 iOS 앱을 SwiftUI로 만드는 출발점입니다. 지금은 가입(온보딩)부터 팀 만들기, 약속 올리기, 탐색과 신청, 네 명의 동의, 매칭, 두 팀의 방까지 화면이 있고, **시연 화면은 아직 서버에 연결되지 않았습니다**(서버와 이어진 화면은 아래 `Server…` 절). 모든 값은 기기 안에서만 움직이며, 서버(Supabase)와 기존 React Native 앱은 바꾸지 않았습니다.

- 지원 OS: iOS 17 이상. iOS 26에서는 리퀴드 글래스를 쓰고, 그 아래 버전에서는 시스템 재질(material)로 대신합니다.
- 개발 도구: Xcode 26 (아래 결과는 Xcode 26.0.1, iOS 26.0 시뮬레이터에서 확인)
- 외부 라이브러리 없음

## 2027-01-01 새 느낌 (가장 최근 상태)

시연 화면과 서버와 이어진 화면의 모양을 모두 새로 그렸습니다. 아래 날짜별 기록에서 모양이나 옛 정책(후보 팀 고르기, 되는 날, 크레딧, 오늘의 일상, 앱이 셈하던 환불)을 말하는 부분은 이 절이 우선합니다.

**두 가지 상태를 나누어 봐 주세요.** ① 시연 화면(`-foundation-demo`, 기본)은 만든 자료로 움직이는 디자인 시안입니다. ② 서버와 이어진 화면(`-foundation-local`, `Server…` 절)은 기존 Store·Service·RPC·MutationJournal을 그대로 두고 화면 구성과 상태 표현만 새로 그린 것입니다. 시연용 `AppStore`와 가짜 서비스는 서버 화면의 자료로 쓰지 않습니다.

- **모양**: 한 화면에 색 하나(`Vibe/Tone.swift`), 칸을 꽉 채우게 늘어나는 큰 글자(`Vibe/Letters.swift`), 큰 사진 칸. 시연 화면의 틀은 `VibeStage`·`VibePage`, 서버 화면의 틀은 `FormationScreen`·`ServerHead`·`ServerAction`(`Vibe/ServerVibe.swift`)입니다. 색과 글자는 `\.vibe` 환경값이 있을 때만 새 모양으로 나옵니다.
- **큰 글자의 말**: 읽어야 뜻이 통하는 말(동네, 할 것, 친구, 만날 팀)은 늘 화면의 말로 쓰고(`bigLabel`), 바로 옆에 같은 뜻의 글이 있는 낱말만 우리말 화면에서도 영어로 씁니다(`poster`). 낱말은 `Poster.xcstrings`에 따로 있습니다.
- **메인**(`Home/MainView.swift`): 홈 목록과 아래 탭을 없애고, 지금 팀의 진행 화면이 곧 메인입니다. 둘러보기는 공개한 약속의 "맞는 팀 둘러보기"로 들어갑니다. 팀이 둘 이상이면 왼쪽 위 얼굴이 팀을 바꾸는 메뉴가 되고, 하나면 바로 내 정보가 열립니다. `+`는 친구 고르기로 갑니다. 가입을 마치면 사용법 일곱 장(`Home/GuideView.swift`)이 한 번 나옵니다.
- **약속과 매칭**(2026-12-25 기획): 친구와 이미 잡은 약속에서 같이 놀 시간만 올리고(날짜 → 할 것 1~5개 → 장소 → 상대 구성) 팀원이 확인하면 공개됩니다. 초대한 사람이 날짜를 정하지 않고 "의견 물어보기"를 누르면 우리 팀원이 날짜를 고릅니다(`TeamPlan.openDays`). 맞는 팀을 둘러보며 신청하고, 네 명이 모두 동의하고 10,000원씩 맡겨야 매칭됩니다. 그 전에는 "확정"이라고 말하지 않습니다.
- **할 것**: 시연 화면에서는 282가지(`Team/PlayCatalog.swift`)에서 찾거나 직접 적습니다. 서버 화면은 지금 서버가 받는 열두 가지 코드만 씁니다. 늘린 항목과 직접 적은 것, 날짜 맡기기, "요즘 인기"의 숫자는 서버에 자리가 없습니다.
- **없앤 옛 정책**: 크레딧(잔액·기록·보상), 독립적인 "오늘의 일상", 앱이 남은 시간으로 셈하던 환불. 앱은 얼마를 돌려받는지 약속하지 않습니다. 참석하면 환불 절차가 진행되고, 취소하면 때와 까닭에 따라 정해진다고만 적습니다. 동의 완료, 임시 예약(결제 대기), 미팅 확정은 제목부터 다르게 적습니다. 서버 화면은 서버가 준 지급·환불·정산 상태를 그대로 보여 줍니다.
- **다른 나라 말**: 동네 이름은 화면에서만 로마자로 보이고(`Team/Districts.swift`, "Mapo-gu"), 저장하고 보내는 값과 지도 검색은 늘 한국어("마포구")입니다. 시연 이름과 대화는 `Onboarding/DemoText.swift`에서 영어로 바꿉니다.
- **사람 사진은 저장소에 없습니다.** 사진 자리에는 그림 얼굴이 나옵니다.

### 서버 없이 서버 화면 보기

Debug 빌드에서 `-servercheck <이름>`으로 켜면, 만든 자료로 답하는 가짜 서버(`Plan/ServerScreenCheck.swift`)를 끼우고 그 화면을 엽니다. 실제 서버나 결제와는 통하지 않습니다. 모양과 상태를 보는 도구일 뿐, 서버와의 연결을 확인한 것이 아닙니다.

- 이름: `home` `restricted` `team` `create` `respond` `waiting` `batch` `condition` `safety` `blocked` `plans` `plan` `editor` `discovery` `applications` `inbox` `pay` `meeting` `done` `cancelled` `questions` `chat` `attendance` `verdict` `report` `interest` `friends` `groups` `vote` `group` `reunions` `propose` `reunion`. `menu`는 목록입니다.
- 함께 쓰는 것: `-serverempty YES`(비어 있는 계정), `-serverapps none|mine|agreed|pay|released`(신청 없음, 나만 동의함, 네 명 동의, 임시 예약·결제 대기, 예약 풀림), `-serverfail offline|denied|empty|notready|gone|changed|unsure|short|slow|nophoto|nomore`(그 실패), `-canvas 375x667`(작은 화면).

영어로 보려면 실행 인자에 `-AppleLanguages "(en)" -AppleLocale en_US`를 넣습니다.

화면 그림은 `docs/screenshots/10-new-look.jpg`(한국어), `11-new-look-english.jpg`(영어), `12-server-screens.jpg`(서버와 이어진 화면, 가짜 서버)입니다. 그보다 앞 번호의 그림은 예전 모양입니다.

## 실행

Xcode 26에서 `ios/Reel.xcodeproj`를 열고 `Reel` 스킴을 iPhone 시뮬레이터로 실행합니다.

원하는 화면부터 열려면 실행 인자를 넣습니다(개발·시연 빌드에서만 동작).

```
-onboarding -step region -AppleLanguages "(en)"
```

`step`은 `identity` `phone` `code` `birth` `face` `region` `nickname` `gender` `bio` `interests` `extras` `done` `friend` 가운데 하나입니다(`phone` `code` `birth` `gender`는 전화번호로 가입하는 길입니다). `-invite 지우`는 초대받아 들어온 상태로, `-extras YES`는 선택 정보를 채운 상태로, `-photo <파일 경로>`는 프로필 사진을 넣은 상태로 엽니다. `-fast YES`는 시연 서비스의 기다리는 시간을 줄입니다(화면 시험용).

아래 확인용 인자는 개발(Debug) 빌드에서만 동작합니다(Demo·Release에는 없습니다).

| 인자 | 하는 일 |
| --- | --- |
| `-teamstage waiting\|asked\|pending\|created\|profile\|days\|hosted\|activity\|place\|people\|edit\|picks\|review\|ready\|agreed\|matched\|meeting\|room\|open\|ended` | 가입 뒤 팀 흐름의 그 화면부터 엽니다. 예시 친구와 이름(하늘)을 채워 둡니다. `picks`는 팀원이 날짜를 고르는 화면, `ready`는 약속을 올린 뒤, `agreed`는 네 명이 동의한 뒤, `open`은 올린 약속이 없는 팀입니다. `ended`는 끝난 초대·팀의 화면입니다(까닭은 `-teamend inviteClosed\|inviteCancelled\|inviteExpired\|sentExpired\|teamLeft`). |
| `-approval mate` `-applicants <수>\|none` `-asksday YES` | `-teamstage ready`와 함께 쓰면 팀원의 확인을 기다리는 모습을, 받은 신청이 그만큼 있는(또는 끝까지 오지 않는) 모습을, 팀원에게 날짜를 맡긴 모습을 봅니다. |
| `-tutorial YES` `-tutorialpage <0…6>` | 가입 뒤의 사용법을 그 장부터 엽니다. |
| `-applyanswer wait\|no` | 신청한 뒤 상대가 답하지 않거나 거절합니다. |
| `-teamguest YES` | `-teamstage`와 함께 쓰면 초대받은 쪽(호스트가 아닌 팀원)의 화면을 봅니다. |
| `-home YES` `-teams <수>` | 메인부터 엽니다. 팀을 그 수만큼 채워 둡니다. `-explore YES`는 둘러보기를, `-me YES`는 내 정보를 엽니다. `-endings YES`를 더하면 끝난 초대·팀과 기다리는 자리, 그 알림도 채웁니다. |
| `-roomplan choosing\|chosen\|missed\|done\|closed` `-roomday <수>` | `-teamstage room`과 함께 쓰면 약속이 그 단계인 방을 엽니다. `-roomday`는 만나는 날이 며칠 뒤인지입니다(0은 오늘). |
| `-roomchat YES` 또는 `media` | 방에 어제와 오늘의 대화를 채웁니다. `media`는 받은 사진과 음성도 더합니다. |
| `-teamphoto mine\|other\|both` | 우리 팀·상대 팀에 팀 사진이 있는 방을 엽니다. 없으면 두 사람의 얼굴이 겹쳐 보입니다. |
| `-chattheme reel\|dusk\|ocean\|forest\|berry\|mono` | 방의 대화 테마를 정합니다. |
| `-fakemic YES` | 음성 메시지에 마이크 대신 만든 소리를 씁니다. 시뮬레이터의 마이크는 맥의 마이크입니다. |
| `-failsend YES` `-noticefail YES` | 보내기·고르기·팀 프로필 고치기·나가기가 처음 한 번씩, 알림 불러오기가 매번 실패합니다. |
| `-slow YES` | 방의 시연 서비스를 열 배 느리게 합니다(보내는 중인 모습을 볼 때). |
| `-sentend YES` `-inviteend closed\|cancelled\|expired` `-nochoice YES` | 보낸 초대가 만료됨(`-teamstage waiting`), 수락한 초대가 끝남·초대한 친구가 고르지 않음(`-teamstage pending`). |
| `-snapshot <초>` | 그만큼 뒤의 화면을 앱의 `Documents/screen.png`로 저장합니다(실기기 화면을 가져와 볼 때). |
| `-progressiveblur YES` | Debug에서만 비공개 가장자리 흐림 효과를 명시적으로 켭니다(시각 비교용). |
| `-plainedges YES` | 실험 옵션보다 우선하여 공개 API 기반 가장자리 흐림을 사용합니다. 방에서는 흐림 없이 바탕색만 깝니다: 흐림의 세기를 정하느라 멈춰 둔 애니메이션을 시험 도구가 움직이는 중으로 보고 누를 때마다 1분씩 기다려서, 화면 시험이 이것을 켭니다. |
| `-teamfriends 0…5` | `-teamstage`와 함께 쓰면 초대한 친구 수를 바꿉니다(기본 2명). |
| `-teamcurtain YES` | `-teamstage`와 함께 쓰면 시작 애니메이션(로고가 그려지고 그 속으로 들어감)부터 보여 줍니다. 없으면 건너뜁니다. |
| `-noaccept YES` | 시연 서비스에서 아무도 초대를 수락하지 않습니다(답장 기다리는 화면을 오래 볼 때). |
| `-resendgap <초>` | "초대 다시 보내기"를 다시 누를 수 있는 간격을 바꿉니다(개발·시연 빌드 기본 20초, 출시 빌드는 3분 고정). |
| `-logodrawn <0…1>` | 시작 화면의 로고를 그만큼만 그려진 채로 세워 둡니다(예: `0.3`). 획이 겹치는 자리를 확인할 때 씁니다. |
| `-cardturn <라디안>` | 완성 카드를 그 각도만큼 돌린 채로 세워 둡니다(예: `0.5`). `-cardback YES`는 뒷면부터 보여 줍니다. |
| `-cutout <사람 png> -cutoutbg <배경 png>` | 미리 나눠 둔 사람·배경 그림으로 카드의 사람 오려 내기를 흉내 냅니다(시뮬레이터에서는 오려 내기가 동작하지 않기 때문). |

## 실기기(아이폰)에서 실행

서버가 없어도 Debug·Demo 빌드는 시연 자료로 처음부터 끝까지 눌러 볼 수 있습니다. 아이폰을 맥에 연결하고 다음을 실행합니다.

```
cd ios
./run-on-device.sh <애플 개발자 팀 ID>
```

- 팀 ID는 Xcode > Settings > Accounts에서 로그인한 계정의 팀 ID(영문·숫자 10자)입니다. 무료 계정(Personal Team)도 됩니다. 팀 ID와 번들 ID는 명령줄로만 넘기고 프로젝트 파일에는 적지 않습니다.
- 서명에서 "번들 ID를 쓸 수 없다"는 오류가 나면 그 ID가 다른 팀에 이미 등록된 것입니다. 두 번째 인자로 나만 쓰는 값을 넣습니다: `./run-on-device.sh <팀 ID> app.reel.onboarding.<내이름>`
- 세 번째 인자는 `Debug`(기본) 또는 `Demo`, 네 번째 인자는 기기 ID(여러 대가 연결돼 있을 때)입니다.
- 처음이면 아이폰에서 "이 컴퓨터를 신뢰"를 누르고 설정 > 개인정보 보호 및 보안 > 개발자 모드를 켭니다. 무료 계정으로 처음 깔았다면 설정 > 일반 > VPN 및 기기 관리에서 개발자를 신뢰해야 앱이 열립니다.
- Xcode에서 직접 하려면 `Reel.xcodeproj`를 열고 Reel 타깃의 Signing & Capabilities에서 Team을 고른 뒤 아이폰을 골라 실행합니다(그 변경은 커밋하지 않습니다).

Release 빌드는 서버가 없으면 로그인에서 막히므로 실기기 확인에는 Debug나 Demo를 씁니다.

## 빌드 종류: Debug, Demo, Release

서버가 아직 없어서, 서버와 닿는 일은 모두 `OnboardingService`라는 약속을 거칩니다. 빌드 종류에 따라 그 자리에 들어가는 것이 다릅니다.

| 빌드 | 들어가는 서비스 | 동작 |
| --- | --- | --- |
| Debug (개발) | `DemoOnboardingService` | 문자·PASS·얼굴 확인·초대·가입 저장이 잠깐 기다린 뒤 가짜로 성공합니다. 파란 버튼을 길게 누르면 실패 상황을 고를 수 있습니다. (꺼 둔 문자 인증 화면을 켜면 인증번호는 여섯 자리면 통과하고 `000000`만 틀린 번호로 다룹니다.) |
| Demo (시연용) | `DemoOnboardingService` | Release와 같은 최적화에 `REEL_DEMO` 조건만 더한 빌드입니다. 다른 사람에게 흐름을 보여 줄 때 씁니다. 앱 이름이 "Reel Demo"로 보입니다. |
| Release (출시) | `UnconnectedOnboardingService` | 가짜로 성공하는 일이 없습니다. 로그인·가입을 누르면 "아직 서버에 연결되지 않은 빌드예요."로 막히고 그 뒤로 갈 수 없습니다. |

시연용 코드(`OnboardingDemoService.swift`, 실패 고르기 메뉴, `-step` 건너뛰기, 팀 흐름 끝의 "처음으로" 버튼)는 `#if DEBUG || REEL_DEMO` 안에, 확인용 인자(위 표의 `-teamstage` 등)는 `#if DEBUG` 안에 있어서 Release 빌드에는 아예 들어가지 않습니다. CI가 Release 결과물에 `DemoOnboardingService`라는 이름이 없는지 확인합니다.

## 서버 Home (R2-E-1a)

DEBUG 로컬 경로(`-foundation-local`)에서 가입이 완료되고 서버 capability의
`formationAllowed`가 참이면 `.ready`에서 기존 SwiftUI Home 디자인의 서버
Home(`Home/ServerHomeView.swift`)으로 들어갑니다. PASS·얼굴 미완료는
Formation 진입을 막지 않습니다(매칭 게이트). 미성년 계정은 일반
Formation Home에 들어가지 못하고 최소 안전 기능만 열립니다. 제한
계정은 OD-S4-06에 따라 신규 매칭 형성 표면(팀·초대·탐색·신청·
재만남 제안) 없이 기존 약속 inbox·확정 Meeting·결제/환불·안전
표면만 여는 restricted-existing Home으로 들어갑니다.

- `Networking/FormationAPI.swift`: 초대·팀·조건·안전·인박스·관계 사진
  API 27행(전송 연산 28개)의 typed client와 DTO, 오류 매핑
  (`FormationFailure`), 초대 토큰 fragment 처리. `formation_photo_access`는
  직접 호출하지 않고 사진 바이트는 profile-photo Edge로만 받습니다.
- `Networking/MutationJournal.swift`: 사용자 의도당 idempotency key 하나를
  계정 namespace로 보관합니다. 응답 유실(unknown outcome)에서는 같은 키를
  유지하고, 확정 결과에서만 intent를 끝냅니다. Owner Decision B로
  journal 수명은 인증 세션과 분리돼 로그아웃·계정 전환에도 보존되며
  (타 계정 접근 불가, 자동 재실행 없음), 미확정 slot의 payload 변경은
  dispatch 없이 차단됩니다.
- `Home/FormationHomeStore.swift`: `my_teams`+`invite_batches`+
  `formation_inbox_list` hydration. 부분 실패를 빈 데이터로 위장하지 않고,
  로그아웃·계정 전환 시 세대(generation) 검사로 늦은 응답을 버리며
  사진 캐시를 비웁니다(journal은 보존, 위 참조). 인박스 읽음은 이벤트 단위로 서버 확인 후에만
  표시합니다.
- 초대·팀 형성 화면(E1b)은 연결됐습니다: 링크 발급·공유·재발급 안내,
  전화 초대(최대 5명), fragment 딥링크·붙여넣은 링크 미리보기와
  수락·거절, 회원 초대 응답, 선택 대기·철회, 보낸 초대 배치 관리
  (재전송·재발급·개별/배치 취소·선택 마감), 수락자 목록·팀원 선택,
  팀 상세·팀 프로필 CAS 편집·탈퇴가 서버 투영으로 동작합니다.
  모든 mutation은 `FormationHomeStore.performMutation`의 journal
  계약(신규 의도의 확정 거절만 종료, 미확정 의도는 동일 key·동일
  payload 재시도 또는 RPC별 조정으로만 종료)을 따르고, 미확정
  상태에서는 입력이 잠긴 채 명시적 재확인만 제공합니다.
- 수락자 waiting 복원(.016): `invite_my_waiting`이 본인의 살아 있는
  선택 대기만 최소 DTO로 반환하므로 재실행·재로그인·새 기기 모두
  로컬 캐시 없이 서버 투영으로 복원합니다(계약 §4.1). 성공한 빈
  목록이 권위 있는 빈 상태이고, 조회 실패 시에는 마지막 서버
  투영과 실패·재시도를 표시합니다. 구버전 로컬 캐시 항목은 읽지
  않습니다.
- 조건·안전 화면(E1c)이 연결됐습니다: 팀 상세에서 조건
  작성·승인·반려(신규 제출만 Q2 최소값 강제, 미확정 재시도는 시간
  경과로 막지 않음), 팀 상대 차단·신고(Q1 사유 5종, 차단과 독립),
  나 탭 차단 목록·해제·내 신고, 제한 계정 안전 화면
  (`RestrictedSafetyStore`, domain accountId는 `identity_context`
  바인딩)입니다. 제한 계정은 여기에 OD-S4-06 restricted-existing
  Home(`FormationHomeStore(access: .restrictedExisting)`, inbox만
  hydration, `ACCOUNT_RESTRICTED`를 라우팅 신호로 승격하지 않음)이
  함께 열리고, 미성년·탈퇴 대기·가입 미완료는 Home 없이 안전
  화면/안내만 유지합니다. 모든 mutation은
  공유 journal 엔진(`FormationMutationRunner`)의 동일 계약을
  따릅니다.
  Demo 상태(`AppStore`)는 서버 Home에 들어가지 않으며 Release
  fail-closed 경계는 그대로입니다.

## Sprint 1 Plan·Discovery·신청·동의 (S1-C/E, 서버 어댑터)

서버 Home의 팀 상세 "약속과 미팅" 카드에서 들어갑니다. Sprint 1
Owner Decision(양쪽 공개 승인, 신청=표시 조건 동의, 성별 허용 구성
집합·미설정 제한 없음, 카탈로그 활동 코드, 교집합 60분)을
반영했습니다. 확정 계약(handoff 13, B-2~D-2) 기준
`Plan/ServerPlanService.swift`가 실제 RPC(`plan_*`,
`discovery_list`, `application_*`)와 사진 Edge
(`profile-photo?photoId=&basisPlanId=&opponentPlanId=` /
`?photoId=&applicationId=`, `x-photo-kind`)에 연결됩니다. mock
fixture(`Plan/PlanDemoService.swift`)는 Debug·Demo 테스트 전용이며
Release에 노출되지 않습니다(release-isolation 검사).

- `Plan/PlanViews.swift`: Plan 목록(공개 n/3 상한 표시)·생성·수정·공개·
  멈춤·종료. 활동·날짜·시간·지역·상대 팀 성별 구성 입력. 성별 구성
  선택지와 공개 승인 상태는 서버 투영을 따르며 UI가 정책을 정하지 않습니다.
- `Plan/DiscoveryViews.swift`: 기준 Plan으로 상대 팀 스크롤 탐색,
  활동·지역 필터, cursor pagination(중복 제거·stale 응답 폐기),
  팀·개인 프로필, AI 사진 표시, 미팅 신청.
- `Plan/ApplicationViews.swift`: 받은·보낸 신청, 조건 snapshot,
  우리 팀 개인별 동의 현황과 상대 팀 집계 진행 상태(상대 개인 동의는
  비공개), 동의·재동의·거절·철회, 임시 예약·결제 대기 표시.
  임시 예약은 미팅 확정으로 표시하지 않으며 실제 결제는 Sprint 2입니다.
- `Plan/PlanFlowStore.swift`: 기존 journal(`FormationMutationRunner`)을
  재사용해 모든 mutation에 idempotency key를 붙이고, unknown outcome은
  같은 내용 재확인으로만 풀립니다. 재실행 복구는 서버 투영 재조회입니다.
- 시험: `ReelTests/PlanFlowTests.swift` (상태 전이·상한·pagination·
  stale 응답·journal 키 유지 + 어댑터 wire 계약 transport stub).
  mock·stub 시험은 실서버·Simulator 증거가 아닙니다.

## 화면 순서와 넘기는 값

| 순서 | 화면 | 파일 | 값 |
| --- | --- | --- | --- |
| 1 | 시작, 로그인·가입 시트 | `OnboardingStartView` `ReelLogoHero` | `provider` |
| 2 | 동의 | `ConsentStepView` | `hasConsented` `acceptsMarketing` |
| 3 | PASS 본인인증("먼저 본인인증을 할게요", 큰 방패 하나와 약속 세 가지: 만 19세 이상만·한 사람 한 계정·개인정보 비공개) | `OnboardingFlowView`의 `IdentityStepView` | `verifiedAge` `gender` `phone` (PASS 결과) |
| 4 | 얼굴 확인, AI로 꾸미기 | `FaceStepView` `AIPhotoView` | `photo` `verifiedPhoto` `photoIsAI` `isFaceVerified` |
| 5 | 활동 지역(위치 권한이 꺼져 있거나 위치를 못 찾으면 다시 묻는 창이 뜸) | `RegionStepView` | `region` `regionCoordinate` `gpsCoordinate` |
| 6 | 닉네임, 자기소개 | `OnboardingFlowView` | `nickname` `bio` |
| 7 | 관심사 | `InterestsStepView` `InterestCatalog` `InterestSearch` | `interests` |
| 8 | 선택 정보(건너뛰기 가능) | `FinishStepViews`의 `ExtrasStepView` | `height` `mbti` `school` `major` `job` `traits` `friendsSay` `socials` `drinking` `smoking` `exercise` |
| 9 | 카드 만드는 중(Reel 로고가 그려짐) → 로고가 카드 뒷면의 로고가 되고 카드가 한 번 돌아서며 완성 카드 | `FinishStepViews`의 `DoneStepView`, `ProfileCard.swift` | 프로필 저장(`saveProfile`) |
| 10 | 친구 초대(마지막) | `FriendStepView` | `invited`, 가입 저장 |
| 11 | 가입 뒤 팀 흐름(화면만) | `Team/` | `AppStore`의 `invited` `pendingInvite` `acceptedInvite` `inviter` `team` `plan` |

**PASS 하나로 본인 확인을 합니다.** PASS가 전화번호·성별·생년월일·이름을 알려 주므로, 그 값을 따로 묻는 단계(전화번호, 문자 인증번호, 성별)는 꺼 두었습니다. 화면 코드(`PhoneStepView`, `CodeStepView`, `GenderStepView`)는 지우지 않았고, `OnboardingStep.asksPassInfoSeparately`를 `true`로 바꾸면 다시 켜집니다. PASS 결과는 `PassIdentity`로 받아 `OnboardingModel.applyPass`가 나이·성별·전화번호를 채웁니다. 이름은 앱에서 쓰지 않습니다(상대에게는 닉네임만 보입니다).

**동의가 먼저입니다.** PASS(전화번호·성별·나이)·얼굴 사진·위치·연락처를 받는 화면은 필수 항목에 동의한 뒤에만 열립니다(`OnboardingModel.advance`가 동의 전에는 움직이지 않습니다). iOS의 위치 권한 창은 서비스 동의와 별개로, 지역 화면에 왔을 때 묻습니다. 주소록은 시스템 선택 창을 써서 권한을 묻지 않고, 고른 사람의 정보만 앱에 옵니다. 동의 기록을 서버에 남기는 일과 약관 전문은 아직 없습니다.

**친구 초대는 완성 카드를 본 뒤 가장 마지막에 합니다.** 초대를 보낸 직후에 알림 허용을 묻고, 마지막 버튼("시작하기")에서 가입을 저장하고 앱으로 들어갑니다. **친구 초대는 건너뛸 수 없습니다**(2026-12-20: "나중에" 버튼을 없앴습니다). 초대 링크로 들어온 사람은 이미 팀이 있어서 친구 초대가 없고, 완성 카드의 "시작하기"에서 가입이 끝납니다. 그래서 완성 카드의 "○○ 님과 한 팀"은 초대 링크로 들어온 사람에게만 보입니다.

**초대는 받는 사람에 따라 다른 길로 갑니다**(`sendInvites`). 아직 Reel에 없는 번호에는 서버가 문자를 보냅니다. 예: "○○ 님이 Reel 팀원으로 초대했어요. 아래 링크를 눌러 함께해요. <초대 링크>". 이미 가입한 번호에는 앱 푸시 알림을 보내고, 알림을 누르면 앱이 `AppStore.pendingInvite`에 그 초대를 넣어 "○○ 님이 팀원으로 초대했어요" 화면(수락하기·다음에)을 엽니다. 친구 초대 화면의 안내 문구도 어느 길로 보냈는지(문자, Reel 알림, 둘 다) 알려 줍니다. 친구 얼굴 사진이 없으면 색 동그라미에 첫 글자 대신 앱 기본 프로필 그림(`DefaultProfile`)을 씁니다.

### 완성 카드

선택 정보 다음에 "프로필 카드를 만들고 있어요" 화면이 나오고, 서버가 프로필을 저장하는 동안(`saveProfile`) 기다립니다. 기다리는 동안 화면 가운데에 **Reel 로고가 한 줄로 그려집니다**(`ReelLogoWriting`). 저장이 끝나면(로고를 다 그리기 전에 끝나도 다 그릴 때까지는 기다립니다) 로고가 물러나고, 그 자리에서 카드가 **톡 튀어나오며**(조금 넘쳤다가 제 크기로, 진동 한 번) 엎어 둔 면(로고만 있는 까만 뒷면, `CardCover`)에서 한 번 돌아서며 사진과 글자가 인쇄된 앞면이 한꺼번에 드러나고(`ProfileCard(startsFaceDown:isHeld:onLand:)`), 앞면으로 서는 순간 "프로필이 완성됐어요!"가, 조금 뒤 버튼이 나옵니다. 사진만 먼저 보였다가 글자가 얹히는 방식은 쓰지 않습니다. 실패하면 "카드를 만들지 못했어요"와 "다시 시도" 버튼이 나옵니다. 만드는 동안에는 아래 버튼과 뒤로 버튼을 숨깁니다. 움직임 줄이기를 켠 기기에서는 로고를 그리지 않고 세워 두며, 카드는 돌아서지 않고, 돌아가는 표시가 보이다가 완성 카드가 바로 나옵니다. 3D 카드(SceneKit)는 준비가 무거워서, 로고를 다 그린 뒤에 화면에 올립니다(`showsCard`). 처음부터 올려 두면 로고가 그려지다 뚝 끊깁니다.

카드(`ProfileCard`, 값은 `ProfileCardInfo`)는 새로 그렸습니다. 얇고 까만 유광 3D 카드에 사진이 가장자리까지 가득 인쇄되어 있고, 아래쪽에 이름이 크게 놓입니다. 사진·사람·글자가 층층이 떠 있어서 카드를 돌리면 층마다 다르게 움직입니다. 손가락으로 돌리거나 눌러 뒤집으면 뒷면을 볼 수 있습니다.

사진 속 사람을 오려 내 배경보다 앞에 띄우는 기능(`CardCutout`)은 Apple Vision의 사람 구분 기능(`VNGeneratePersonSegmentationRequest`)을 씁니다. **이 기능은 시뮬레이터에서 동작하지 않고, 실제 iPhone에서도 아직 확인하지 않았습니다.** 오려 내지 못하면(사람이 없거나, 사진 대부분이 사람이거나, 실패하면) 사진을 한 장의 층으로 보여 줍니다. 시뮬레이터에서는 `-cutout` 인자로 모양만 확인할 수 있습니다.

### 가입 뒤 팀 흐름 (화면만)

가입이 끝나면(`AppStore.phase == .main`) `TeamFlowView`가 열립니다. **화면만 만든 것이고 서버 일은 아직 없습니다**(시연 서비스가 흉내 냅니다).

1. 시작 애니메이션(`StartCurtain`): Reel 로고가 한 붓으로 그려진 뒤, 화면이 로고 쪽으로 다가가 그 속으로 들어가듯 열립니다. 로고와 다음 화면이 같은 진행값으로 함께 움직입니다.
2. 답장 기다리기(`TeamWaitingView`): 초대한 친구들이 작은 얼굴로 늘어서 있고, **수락한 친구는 켜집니다**(`nextAcceptance`). 가장 먼저 수락한 친구와 자동으로 팀이 되지 않고, 수락한 친구 가운데 한 명을 골라 "○○ 님이랑 팀 하기"를 눌러야 팀이 됩니다(`chooseTeammate`). 그 사이 친구가 다른 팀이 됐으면(`taken`) 목록에서 빠집니다. 아무도 수락하지 않은 동안에는 "수락하면 알림으로 알려 드릴게요. 앱을 나가도 괜찮아요."와 **"초대 다시 보내기"** 버튼이 보이고, 그 아래에 기다리는 동안 할 수 있는 것이 놓입니다: **"내 프로필 카드 보기"**(상대 팀에게 보이는 카드를 시트로 다시 보고 뒤집어 볼 수 있음, `MyCardSheet`), **"친구 더 초대하기"**(친구 고르기 화면으로). 누가 수락하면 이 묶음은 물러나고 팀원 고르기에 집중합니다. 다시 보내기는 간격(출시 3분)이 지나야 누를 수 있고 남은 시간을 보여 줍니다. 초대를 보내지 않았으면 "아직 팀원이 없어요"와 "친구 초대하기" 버튼이 보입니다. 연결이 끊기면 안내를 띄우고 5초 뒤 다시 묻습니다.
3. "우리 팀이 생겼어요!" → 팀 이름(`saveTeam`) → 날짜와 시간(오늘부터 14일) → 할 것(다섯 개까지, 직접 적을 수도 있음) → 장소(사는 곳 근처·다른 동네·어디든; 동네는 "양재"처럼 대충 적어도 추천이 뜸, `AreaFinder`) → 상대 팀 구성 → 약속 올리기(`MeetService.postPlan`).
4. 올리는 애니메이션(`PlanLaunchView`) 뒤에 `PostedPlanView`가 메인이 됩니다. 팀원이 확인하면(`approvePlan`) 공개되고, "맞는 팀 둘러보기"로 탐색에 갑니다. 약속 칸을 누르면 고치거나 내릴 수 있습니다(`PlanReviewView`). 고친 약속은 팀원이 다시 확인해야 공개됩니다.
5. 푸시로 초대를 받은 기존 회원에게는 `pendingInvite`가 있으면 "팀원으로 초대했어요" 화면부터 열리고, 답은 `answerInvite(token:accept:)`로 보냅니다. 수락한 뒤에는(초대 링크로 가입한 사람도 같음) "○○ 님이 팀을 정하면 알림으로 알려 드릴게요" 화면(`TeamPendingView`)에서 `waitForInviterChoice`를 기다립니다.

시연 서비스의 `register`는 늘 팀원 없이(nil) 가입을 끝냅니다. 답장 기다리기 화면에서는 약 3.5초 뒤부터 초대한 친구가 한 명씩 수락한 것으로 보고, 초대 링크로 들어온 사람은 약 3.5초 뒤 초대한 친구가 골라 준 것으로 봅니다.

### 2026-12-20에 더해진 화면 (지난 기록)

후보 팀 고르기와 답 기다리기는 2026-12-25 기획에서 탐색과 신청(`Explore/`)으로, 홈은 `Home/MainView.swift`로 바뀌었습니다.

서버와 닿는 일은 `MeetService`(`Match/MeetService.swift`)라는 약속을 거치고, Debug·Demo에서는 `DemoMeetService`가 가짜로 답합니다. Release에는 연결된 구현이 없습니다.

| 화면 | 파일 | 메모 |
| --- | --- | --- |
| 호스트 규칙 | `Team/TeamFlowView.swift` `Team/TeamWaitingViews.swift` | 초대를 보낸 사람이 호스트이고 첫 약속(팀 이름·하고 싶은 것·장소)을 정합니다. 되는 날은 각자 고릅니다. 팀원은 `saveMyDays`로 되는 날만 올리고 `waitForHostPlan`으로 호스트의 약속을 기다립니다. 첫 약속이 올라온 뒤에는 팀원도 고칠 수 있습니다(나중에 저장한 값이 남음). |
| 후보 팀 고르기 | `Match/CandidateViews.swift`의 `CandidatesView` | 팀마다 카드 한 장. 앞면에는 **두 사람의 프로필 사진**이 가득 깔리고 그 위에 팀 이름, 뒷면에는 겹치는 날·하고 싶은 것·동네·두 사람 소개. 꾹 눌러 고릅니다. |
| 답 기다리기 | `VoteStatusView` | 후보 카드를 부채꼴로 펼쳐, 누가 어떤 팀을 골랐는지 보여 줍니다. |
| 매칭됨 | `MatchedView` `MeetMembersView` | 엎어진 카드 두 장이 만나 뒤집힙니다. 버튼은 "○○ 팀 알아보기"이고, **상대 팀 두 사람의 프로필 카드를 한 명씩 다 봐야** "채팅 시작하기"로 방에 들어갑니다. |
| 방 | `Room/` | 대화, 뭐 할지 고르기, 만나는 날 체크인. 2026-12-22에 새로 짰습니다(아래). |
| 홈 | `Home/HomeView.swift` `Home/MeView.swift` | 내 팀 목록, 새 팀 만들기, 다녀온 모임, 나. |

서버를 붙일 때 필요한 것:

- 후보 팀과 매칭 결과에는 팀원마다 이름·나이·한 줄 소개·관심사·**프로필 사진**이 함께 와야 합니다(`MatchPerson`). 후보 카드와 매칭 뒤 팀원 카드가 사진을 바탕으로 씁니다. 시연 자료에는 사진이 없어서 그림으로 그린 얼굴(`DemoFace`)을 넣었습니다.
- "상대 팀원 카드를 다 봤다"는 지금 화면 안에서만 기억합니다. 앱을 다시 켰을 때 또 보여 줄지(서버에 기록할지)는 정하지 않았습니다.
- 호스트 규칙에서 두 사람이 동시에 약속을 고칠 때 어느 쪽을 남길지(지금 화면은 나중 저장이 남는다고 가정)는 서버에서 정해야 합니다.

**가장자리 흐림:** 비공개 필터(`ProgressiveBlur.swift`, `variableBlur`)는 Debug에서만 시각 비교용으로 컴파일합니다. Debug·Demo·Release는 기본적으로 공개 API 기반 `EdgeFade` 재질 흐림을 사용합니다. Debug에서 `-progressiveblur YES`로 비공개 필터를 실험할 수 있고, `-plainedges YES`가 우선합니다.

이 화면들은 2026-12-20에 시뮬레이터(어두운 화면)에서 눌러 확인했습니다. 화면 시험(`ReelUITests`)에는 방만 들어 있고(2026-12-22), 후보·홈은 아직 없습니다.

### 2026-12-21에 다듬은 것 (화면만)

| 화면 | 파일 | 바뀐 것 |
| --- | --- | --- |
| 첫 화면·가입 시트 | `Onboarding/OnboardingKit.swift`의 `ProviderButton`, `Onboarding/OnboardingStartView.swift` | Apple·Google 로그인 버튼을 리퀴드 글래스 캡슐로 바꿨습니다(애플 로고는 글자색, 구글 G는 원래 색). 약관 안내는 버튼 묶음에서 조금 아래로 내리고, "이용약관"·"개인정보 처리방침" 링크만 iOS 파란색·굵게. |
| 관심사 | `Onboarding/InterestsStepView.swift` | 칩을 리퀴드 글래스 캡슐로. 고르면 유리에 강조색이 스며들고, `+`가 옅어진 뒤 체크가 그어집니다(2026-12-31: 시스템 기호 전환은 별처럼 오그라들어 쓰지 않습니다). 직접 만든 번짐·빛·부풀기 효과는 뺐습니다. |
| 본인인증 | `Onboarding/OnboardingFlowView.swift`의 `IdentityBadge` | 방패는 짧게 돌아서며 나타나고 체크가 그어집니다. 인증을 마치면 유리가 강조색으로 차고 흰 체크가 다시 그어지며, 약속 세 개의 그림이 체크로 바뀝니다. 인증 뒤에도 배치가 움직이지 않고, 이미 인증한 채로 돌아오면 축하 동작은 없습니다. |
| 기다리기 | `Team/TeamWaitingViews.swift` | "이렇게 진행돼요" 목록을 작은 번호(글자 크기 따라 커짐)와 가는 선으로. 두 얼굴은 겹치지 않습니다(`TeamPair`도 같음, 묶음 너비 = 얼굴 2.26배). |
| 왼쪽 위 내 얼굴 단추 | `Team/TeamFlowView.swift`의 `HomeButton` 자리 | 툭 생기지 않고 서서히 나타나고 사라집니다. |
| 후보 팀 고르기 | `Match/CandidateViews.swift`, `Onboarding/ProfileCard.swift` | 카드를 꾹 누르면 카드 가장자리에 붙은 파란 테두리가 위 가운데부터 시계 방향으로 둘러지고, 한 바퀴 다 돌면(0.5초) 골라집니다. 고른 카드는 테두리가 남고, 다시 꾹 누르면 거꾸로 풀리며 취소됩니다. 카드 아래 글은 "꾹 누르면 고르기 · 톡 누르면 뒷면"과 마감 시각. |
| 매칭 뒤 팀원 카드 | `MeetMembersView` | 옆으로 밀어 두 사람을 자유롭게 오갑니다. 둘 다 본 뒤에만 "채팅 시작하기", 그 전에는 "다음 사람 보기". |

로그인 버튼 모양은 애플(Sign in with Apple)과 구글의 버튼 규칙(정해진 색·테두리)과 다릅니다. 앱 심사나 구글 로그인 연동 전에 그대로 써도 되는지 확인이 필요합니다.

### 2026-12-22에 바뀐 것 (화면만, 시연 자료로 동작)

| 화면 | 파일 | 바뀐 것 |
| --- | --- | --- |
| 방 | `Room/RoomView.swift` `ChatIntro` `ChatComposer` `ChatGlass` `ChatEdge` `ChatIcons` | 인스타그램 DM과 같은 구성으로 새로 짰습니다. 위에는 뒤로·상대 팀(누르면 방 정보)·약속, 아래에는 메시지 앱과 같은 입력창(더하기·글칸·음성). 대화 맨 위에는 상대 팀 사진과 이름, "프로필 보기"·"약속 보기", 커뮤니티 가이드라인 한마디. |
| 보내기 | `Room/ChatOutbox.swift` `Room/ChatMedia.swift` | 글·사진·음성(1분까지)을 보냅니다. 못 보낸 말은 그 자리에 남아 다시 보내거나 지울 수 있고, 보내는 사이 홈에 다녀와도 사라지지 않습니다. |
| 약속 | `Room/RoomPlanViews.swift` | **날짜·시간·동네는 매칭될 때 이미 잡혀 있고, 방에서는 뭐 할지만 고릅니다.** 약속 제안 → 네 명 동의 단계와 오늘의 질문은 없앴습니다. |
| 테마 | `Room/ChatTheme.swift` | 말풍선 색과 바탕 여섯 가지. 지금은 기기에만 저장합니다. |
| 방 정보 | `Room/RoomInfoSheet.swift` | 멤버, 우리 팀 프로필, 테마, 신고·차단·방 나가기. |
| 팀 사진 | `Team/TeamPhotoViews.swift` | 팀 이름을 지을 때 팀 사진도 넣고, 나중에 홈의 팀 메뉴나 방 정보에서 고칩니다. 사진이 없으면 두 사람의 얼굴이 대각선으로 겹쳐 보입니다. |
| 초대·팀의 끝맺음 | `Team/TeamEndings.swift` | 초대가 마감·취소·만료되거나 팀원이 나갔을 때의 화면(R2). 수락 취소, 초대 취소, 거절 확인도 더했습니다. |
| 알림함 | `Home/NoticesView.swift` | 홈의 종 단추. 오늘 / 최근 7일 / 이전으로 나눠 보여 줍니다. |

서버를 붙일 때 필요한 것(자세한 설명은 `MeetService`와 `OnboardingService`의 주석에 있습니다):

- 매칭 결과의 방(`MeetRoom.plan`)에 날짜·시각·동네와 뭐 할지 보기(두 팀이 올린 것)를 담아 주세요. `proposePlan`·`agree`·`deposit`은 규격에서 빠지고 `pickActivities(_:room:)`이 들어왔습니다. 네 명이 다 고르면 서버가 가장 많이 고른 것으로 정합니다.
- `send(_:id:room:)`: 말마다 앱이 번호를 붙이고, 다시 보낼 때도 같은 번호를 씁니다. 같은 번호가 또 오면 새로 저장하지 않고 처음 저장한 말을 돌려주세요. 답만 끊긴 뒤 다시 보낼 때 상대에게 두 번 가지 않게 하려는 것입니다.
- 사진(긴 쪽 1600픽셀까지)과 음성(m4a, 1분까지, 길이와 소리 크기 막대 `levels`를 함께 보냄)을 저장할 곳. 사진은 다시 그려서 보내므로 찍은 곳 정보가 담기지 않습니다. 받은 음성은 먼저 내려받아 `RoomVoice.file`에 넣어 줘야 재생됩니다.
- `updateTeam(_:team:)`: 팀 사진(640픽셀 정사각형)과 이름을 고칩니다. 두 사람 누구나 고칠 수 있어서 **고친 것만** 보냅니다(`TeamEdit`: 이름이 nil이면 그대로, 사진은 그대로·지움·새 사진). 보내지 않은 것은 그대로 두어야 팀원이 바꾼 것이 지워지지 않습니다. `saveTeam`의 `TeamProfile`에도 `photo`가 생겼습니다. 상대 팀의 사진은 `CandidateTeam.photo`로 받는데, 얼굴이 담겨 있을 수 있으니 멤버 사진과 같은 때에 줘야 합니다. 서버에서는 R2-B의 `team_detail`이 돌려주는 `teamProfile`(R2-C에서 채울 자리, 지금은 null)이 이 값의 자리이고, 이름과 함께 팀 사진도 담을 곳이 필요합니다.
- `notices()`·`markNoticesRead(_:)`: R2-A 서버의 `formation_inbox_list`·`formation_inbox_mark_read` 자리입니다. 알림을 누르면 그 팀이 열리도록, 알림마다 어느 팀이나 초대의 일인지(`target`)도 필요합니다. 팀원이 나가서 팀이 끝났다는 알림(R2-B의 `formation.team.disbanded`, `team` 자리)을 받으면 앱은 "팀이 끝났어요" 화면(`TeamEnding.teamLeft`)을 엽니다.
- `withdrawAcceptance(token:)`·`cancelInvites(phones:)`와 실패 `inviteEnded`(마감·취소·만료): R2-A 서버의 `invite_withdraw`·`invite_manage`·`invite_wait_status` 자리입니다. 앱은 아직 초대 토큰과 전화번호로 가리키므로, 붙일 때 서버의 묶음 번호와 수락 번호(`inviteBatchId`·`acceptanceId`)를 받아 넘기도록 바꿔야 합니다. 팀 네 개 상한은 앱도 실제 팀만 셉니다.
- 팀 고르기·내 팀 목록·팀 나가기는 R2-B 서버의 `team_choose_teammate`·`my_teams`·`team_leave` 자리입니다(`OnboardingService.chooseTeammate`, 홈 목록, `MeetService.leaveTeam`). 지금 앱의 팀 번호는 기기에서 만든 것이라, 붙일 때 서버의 `teamId`로 바꿔야 합니다.

아직 정하지 않은 것: 테마를 네 명이 함께 볼지.

카메라 권한 문구에 팀 사진과 대화 사진을 더했고, 음성 메시지 때문에 **마이크 권한 문구를 새로 넣었습니다**(`InfoPlist.xcstrings` 10개 언어, 프로젝트 설정 세 벌).

### 전화번호 인증으로 가입하는 길

PASS는 성별을 여성·남성으로만 알려 줍니다. 다른 성별로 가입하려는 사람을 위해 PASS 화면에 "전화번호로 인증하기" 링크가 있습니다. 누르면 PASS 대신 전화번호 → 문자 숫자 6개 → 생일을 묻고, 닉네임 다음에 성별(여성·남성·기타)을 직접 고릅니다(`OnboardingStep.phoneFlow`, `OnboardingModel.startPhoneSignup`).

이 길에서는 **나이가 본인이 적은 생일로 정해집니다**(`ageIsSelfReported == true`). 본인인증으로 확인한 나이가 아니므로, 만 19세 확인을 어떻게 할지(다른 인증 수단, 사람이 확인 등)는 서버·운영에서 정해야 합니다. 화면은 만 19세 미만의 생일을 막기만 합니다.

PASS에서 만 19세 미만으로 나온 사람은 기록이 기기에 남습니다(`OnboardingModel.isUnderageByPass`, UserDefaults). 처음으로 돌아가거나 앱을 껐다 켜도 PASS 화면은 "아직 가입할 수 없어요"로 열리고 전화번호 인증 길도 열리지 않습니다. 앱을 지우면 사라지는 기록이므로, 서버도 PASS 결과로 같은 사람을 막아야 합니다. 시연 빌드에서는 그 화면의 버튼을 길게 눌러 기록을 지울 수 있습니다.

키 고르기 목록은 성별에 맞춰 범위가 달라집니다(`OnboardingModel.heightRange`): 여성 140~185cm, 남성 150~200cm, 그 밖이나 모를 때 140~200cm. 이미 고른 키는 범위 밖이어도 목록에 남습니다. 시연 빌드에서는 `-gender female`처럼 실행 인자로 성별을 바꿔 볼 수 있습니다.

## 코드 구조

| 파일 | 맡은 일 |
| --- | --- |
| `OnboardingModel.swift` | 상태와 검증. 단계 이동, 입력 검사, 지역·GPS 값. 화면은 이 값을 읽고 고치기만 합니다. |
| `OnboardingService.swift` | 서버와 닿는 일의 약속(`OnboardingService`), 실패 종류, 출시 빌드용 `UnconnectedOnboardingService`, 빌드 종류에 따른 선택. |
| `OnboardingDemoService.swift` | 시연용 가짜 동작. Debug·Demo 빌드에만 들어갑니다. |
| `OnboardingKit.swift` `OnboardingFeedback.swift` | 공통 UI(색, 화면 틀, 버튼, 칩 배치, 확인 표시). 화면 위·아래 가장자리는 시스템 흐림 대신 내용이 바탕색으로 잦아드는 `EdgeFade`를 씁니다(`onboardingTopFade` `onboardingBottomBar`). 위쪽은 내용을 올렸을 때만 보입니다(iOS 18 이상; iOS 17에서는 짧게 늘 보임). |
| `ProfileCard.swift` | 완성 카드(`ProfileCard` `ProfileCardInfo`), 엎어 둔 동안의 표지(`CardCover`), 사람 오려 내기(`CardCutout`). |
| `ReelLogoHero.swift` | 로고의 한 줄(`ReelLogoLine`), 그 줄을 글씨 쓰는 순서대로 직접 그리는 `ReelLogoStroke`(로고 그림을 가렸다 드러내지 않으므로 아직 긋지 않은 획이 미리 비치지 않고, 다 그리면 로고 그림으로 바뀜), 한 번 그리고 멈추는 `ReelLogoWriting`, 시작 화면에서 큰 로고와 문구가 번갈아 나오는 `ReelLogoHero`. |
| `Team/TeamFlowView.swift` | 가입 뒤 팀 흐름의 단계 이동, 시작 애니메이션, `TeamProfile` `TeamPlan` `TeamActivity` `MeetingPlace` `InvitedFriend`. |
| `Team/TeamWaitingViews.swift` | 답장 기다리기, 받은 초대, 초대한 친구의 선택 기다리기, "우리 팀이 생겼어요". |
| `Team/TeamPlanViews.swift` `TeamPlan.swift` `Districts.swift` | 팀 이름, 날짜와 시간, 활동, 장소(`AreaFinder`), 상대 구성, 고치기 / 약속의 값 / 동네 이름의 한국어·로마자. |
| `Team/TeamPhotoViews.swift` | 팀 동그라미(`TeamAvatar`), 팀 사진 고르고 맞추기, 나중에 고치는 시트. |
| `Team/TeamEndings.swift` | 끝난 초대와 팀의 화면. |
| `Team/TeamSearchViews.swift` | 약속 올리는 애니메이션, 올린 약속(`PostedPlanView`), 팀원 프로필 시트, 큰 글자로 줄인 날짜(`bigWhen` `bigDay`). |
| `Match/MeetService.swift` `MeetDemoService.swift` | 매칭 뒤 서버와 닿는 일의 약속(`MeetService`)과 시연용 가짜 동작. |
| `Room/` | 방. 보내는 일은 `ChatOutbox`(방마다 하나씩 `AppStore`가 들고 있음), 약속은 `RoomPlanViews`. |
| `Home/` | 메인(지금 팀의 화면과 위쪽 단추), 내 정보, 알림함, 사용법. |
| `Explore/` | 탐색: 팀 카드 넘겨 보기, 신청하기, 신청 현황. |
| `Vibe/` | 새 느낌의 부품: 색, 큰 글자, 화면 틀, 포스터, 창과 목록. |
| `Onboarding/DemoText.swift` | 시연 이름과 대화의 영어 표. Debug·Demo에만 들어갑니다. |
| `…StepView.swift` | 화면. 서버가 필요한 일은 `model.service`만 부릅니다. |
| `OnboardingHost.swift` `ReelApp.swift` | 이 폴더만으로 실행하기 위한 받침(앱 상태 `AppStore`, 가입 뒤 `TeamFlowView`로 넘기기). |

서버를 붙일 때는 `OnboardingService`를 지키는 새 서비스(예: Supabase용)를 만들어 `OnboardingBuild.makeService()`에서 돌려주면 됩니다. 화면은 다시 쓰지 않아도 됩니다. 가입 단계 말고도 다음을 구현해야 합니다.

| 함수 | 하는 일 |
| --- | --- |
| `saveProfile(_:)` | 적은 프로필을 저장하고 카드를 준비합니다. "카드를 만들고 있어요" 화면이 기다립니다. |
| `sendInvites(to:)` | 초대를 보냅니다. 이미 보낸 번호로 다시 부르면 **다시 보냅니다**("초대 다시 보내기"). 앱은 3분 간격을 지키지만 서버도 번호마다 같은 간격을 지켜야 합니다. |
| `register(_:)` | 가입을 저장합니다. 같은 계정이 다시 불러도 계정이 또 생기면 안 됩니다. 초대 링크로 가입한 사람은 가입이 곧 수락이고, 초대한 친구가 아직 고르지 않았으면 nil을 돌려줍니다. |
| `nextAcceptance(excluding:)` | 내 초대를 새로 수락한 친구의 번호(E.164, `sendInvites`에 넘긴 그대로)를 돌려줍니다. 수락할 때까지 끝나지 않고, 취소되면 바로 멈춰야 합니다. |
| `chooseTeammate(phone:)` | 수락한 친구 가운데 한 명을 골라 팀을 만듭니다. 그 친구가 그 사이 다른 팀이 됐으면 `taken`. 고르지 않은 친구에게는 바로 알리지 않고, 초대가 끝날 때(마감·취소·7일 지남) 한 번 알립니다. |
| `answerInvite(token:accept:)` | 푸시로 받은 초대에 수락·거절을 보냅니다. |
| `waitForInviterChoice(token:)` | 내가 수락한 초대의 결과를 기다립니다. 나를 골랐으면 그 친구를 돌려주고, 초대가 끝났으면 `inviteEnded`(마감·취소·만료)를 던집니다. 다른 사람을 골라도 초대가 열려 있으면 계속 기다립니다. |
| `saveTeam(_:)` | 팀 이름(12자)·소개(30자)·팀 사진(없으면 nil)을 저장합니다. |
| `waitForHostPlan()` | 초대받은 팀원이 호스트의 첫 약속을 기다립니다. |
| `teammateProfile()` | 내 팀원의 프로필 카드 내용. |

출시 빌드의 `UnconnectedOnboardingService`는 이 함수들도 모두 `.notConnected`로 막습니다.

약속을 올린 뒤의 일은 `MeetService`에 있습니다. 출시 빌드의 `UnconnectedMeetService`가 모두 막습니다.

| 함수 | 하는 일 |
| --- | --- |
| `postPlan` `approvePlan` `closePlan` | 약속을 올리거나 고치고, 팀원이 확인하고, 내립니다. 고치면 확인을 처음부터 다시 받습니다. |
| `matchingTeams(team:activities:next:)` | 우리 약속과 시간·동네·구성이 맞는 팀을 한 쪽씩 받습니다. |
| `apply` `answer` `withdraw` `nextApplications` | 신청, 동의·거절, 거두기, 신청의 새 상태 기다리기. 화면에서 본 조건(`terms`)을 함께 보내, 그 사이 바뀌었으면 서버가 막아야 합니다. |
| `payDeposit(_:team:)` | 네 명이 동의한 뒤 10,000원을 맡깁니다. 네 명이 다 맡기면 방을 돌려줍니다. 시연에서는 실제로 결제하지 않습니다. |
| `nextTeamChange(team:)` | 팀원이 약속을 올리거나 고치거나 내린 일, 받은 신청을 기다립니다. |

### 지역 값 세 가지

| 값 | 뜻 | 바뀌는 때 |
| --- | --- | --- |
| `region` | 화면에 보이는 지역 이름 | 직접 적거나, 추천에서 고르거나, GPS 위치의 이름을 받았을 때 |
| `regionCoordinate` | 그 이름을 지도에 표시할 자리(지도 검색 결과 또는 GPS에서 이름을 얻었을 때의 좌표). 실제 위치로 쓰지 않습니다. | 이름이 바뀌면 비워지고, 검색이 끝나면 채워짐 |
| `gpsCoordinate` | 실제 GPS 좌표 | 위치를 찾았을 때만. 이름을 고치거나 지워도, 주소 변환이 실패해도 그대로 남습니다. |

이름이 바뀔 때마다 `regionRevision`이 1씩 늘고, 늦게 끝난 검색·위치 요청은 시작할 때의 번호와 다르면 버립니다. 그래서 늦은 응답이 최신 선택을 덮어쓰지 않습니다. 위치 권한을 거절해도 이름을 직접 적어 넘어갈 수 있습니다.

## 시험

```
cd ios
xcodebuild test -project Reel.xcodeproj -scheme Reel -destination 'platform=iOS Simulator,name=iPhone 17' CODE_SIGNING_ALLOWED=NO
```

- `ReelTests` (단위 시험): 단계 이동, 뒤로가기, 입력 검증, 지역 이름과 GPS의 독립성, 시연 격리(연결 전 서비스는 새 함수까지 전부 막는지, 시연 서비스가 약속대로 움직이는지), 초대를 보낸 사람의 가입(팀원 없음 → 수락한 친구가 한 명씩 알려짐 → 고르기), 다시 보내도 친구가 겹치지 않는지, 초대 링크로 들어온 사람의 기다림, 가입 뒤 앱에 넘기는 초대 친구 목록. 약속(`TeamPlanTests`): 활동 코드, 날짜 두 주, 끝나는 시각, 동네 이름의 로마자와 한국어, 열한 지역 말의 줄인 날짜. 매칭 뒤(`RoomTests`): 보내기함(차례, 실패와 다시 보내기, 다른 팀을 열어 둔 사이, 나간 뒤), 뭐 할지 정하기, 취소할 때 환불 금액을 약속하지 않는지, 팀 프로필은 고친 것만 바뀌는지, 알림 합치기와 읽음.
- `ReelUITests` (화면 시험): ① 시작 → 가입 → 동의 → PASS 실패에서 다시 인증 → 얼굴 확인 → 지역 ② 선택 정보 건너뛰기 → 로고가 그려진 뒤 카드가 튀어나오며 완성 카드 → 친구 초대("나중에"가 없는지 확인) → `-teamstage waiting -teamfriends 0`으로 팀 흐름("아직 팀원이 없어요") ③ `-teamstage created`에서 팀 이름 → 날짜 → 활동 → 장소 → 상대 구성 → 약속 올리기 → 팀원 확인 → 공개 → 고치기 → 취소, `-teamstage agreed`에서 맡기기 전 ④ `-teamstage waiting`에서 친구가 수락하면 그 친구를 골라 팀 만들기 ⑤ `-teamstage room`에서 말 보내기 → 뭐 할지 고르기 → 방 정보에서 팀 이름 고치기 → 방 나가기.

### CI

`.github/workflows/ios-app.yml`이 macOS에서 다음을 차례로 돌립니다.

```
xcodebuild -project Reel.xcodeproj -scheme Reel -configuration Debug   -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO clean build
xcodebuild -project Reel.xcodeproj -scheme Reel -configuration Release -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO clean build
grep -rqa DemoOnboardingService <Release 결과물>   # 있으면 실패
xcodebuild test … -only-testing:ReelTests
xcodebuild test … -only-testing:ReelUITests
```

Xcode는 실행 환경에 깔린 26 계열 가운데 가장 높은 것을 고르고, 버전을 기록에 남깁니다. 화면 시험 결과(스크린샷 포함)는 `ios-ui-test-result`라는 이름으로 실행 기록에 붙습니다.

내 컴퓨터에서 같은 명령을 돌린 결과(2026-12-22, Xcode 26.0.1, iOS 26.0 시뮬레이터, 다시 시도 없이)는 다음과 같습니다.

| 확인 | 결과 |
| --- | --- |
| Debug 시험용 빌드(`build-for-testing`) | 성공 |
| Release 빌드(시뮬레이터, 서명 없음) | 성공 |
| Release 결과물에 시연 코드가 없는지 | 없음(CI가 막는 글자와 `DemoMeetService` `DemoFace` `DemoVoice` `jumpForTesting` `미성년 기록 지우기` `teamfriends` `teamcurtain` `roomchat` `roomplan` `fakemic` `failsend` `teamphoto` `plainedges` 모두 0개). `teamstage`라는 글자만 남는데, 확인용 인자가 들어왔는지 보는 목록(`OnboardingDraft.swift`)이라 하는 일이 없습니다. |
| 단위 시험 `ReelTests` | 87개 가운데 86개 통과, 1개 건너뜀(로컬 서버가 있어야 하는 시험) |
| 화면 시험 `ReelUITests` | 8개 가운데 6개 통과, 2개 건너뜀(로컬 서버가 있어야 하는 시험) |

## 실제로 눌러 본 것과 못 한 것

스크린샷은 `docs/screenshots/`에 있습니다(iOS 26.0 시뮬레이터). `01`~`04`(가입 화면)는 2026-12-19에, `07`·`08`(가입 뒤 팀 흐름: 답장 기다리기 → 팀원 고르기 → 팀 생김 → 되는 날 → 하고 싶은 것 → 장소 → 상대 팀 찾는 중, 다크·라이트)은 2026-12-19 밤에 새 화면으로 다시 찍었습니다. `09`는 위치 권한이 꺼져 있을 때 다시 묻는 창입니다. `05`·`06`은 12-18 낮 것이라 새 PASS 화면과 새 카드가 반영되어 있지 않습니다.

확인한 것:

- 전 화면을 다크·라이트 모드로 열어 봄(`01`~`04`).
- 위치 권한 허용: 지역 화면에 들어오면 현재 위치의 구 이름이 자동으로 채워짐. 거절: "위치를 켜 주시겠어요?" 창이 올라와 설정을 열거나 이름을 직접 적어 넘어갈 수 있음(`09`).
- 친구 고르기 → 주소록에서 고르기 → 초대 보내기 → 시작하기 → 로고가 그려지는 시작 애니메이션 → 답장 기다리기 → 수락한 친구 고르기 → "우리 팀이 생겼어요!"를 시연 빌드에서 직접 눌러 확인. "나중에"로 들어온 사람의 "친구 초대하기" 버튼은 화면 시험이 매번 확인.
- 답장 기다리는 화면의 "초대 다시 보내기": 간격이 지나기 전에는 남은 시간("0:08 뒤에 다시 보낼 수 있어요")이 보이고, 지나면 버튼이 되며, 누르면 "초대를 다시 보냈어요."로 바뀌고 다시 세기 시작함(`-noaccept YES -resendgap 8`로 확인).
- 시작 화면: 큰 Reel 로고가 한 줄로 그려졌다가 사라지고 → 같은 자리에 문구 → 다시 로고 → 다음 문구가 반복됨. 로고는 획이 겹치는 자리(R의 기둥과 다리, e와 l)에서 아직 긋지 않은 획이 미리 보이지 않음(`-logodrawn`으로 12개 지점을 세워 놓고 밝은·어두운 화면에서 확인).
- 완성 카드: Reel 로고가 그려짐 → 로고가 물러나며 카드가 튀어나와 한 번 돌아서며 앞면 → 제목 → 버튼. 밝은·어두운 화면에서 녹화해 프레임 단위로 확인(로고가 끊기거나 깜빡이지 않음).
- 로고 그리기(2026-12-19 밤, 실제 기기에서 본 문제를 고침): 아직 긋지 않은 획의 조각이 미리 비치지 않음. 시작 화면·카드 만드는 화면·팀 시작 애니메이션에서 밝은·어두운 화면 모두 확인(`-logodrawn`으로 22개 지점).
- 지역 화면: 지도에 내 위치 점을 표시하지 않음(고른 동네의 원과 이름만).
- 관심사·선택 정보 화면: 내용을 올리면 위(제목·검색칸 아래)와 아래(버튼 뒤)에서 바탕색으로 잦아들고, 버튼 뒤로 뭉개진 내용이 비치지 않음. 맨 위에 있을 때는 제목을 가리지 않음. 선택 정보 제목 아래에 "채울수록 상대가 나를 더 잘 알 수 있어요. 잘 맞는 팀도 더 쉽게 만나요."가 보임.
- 답장 기다리는 화면: "내 프로필 카드 보기"로 카드 시트가 열리고, "친구 더 초대하기"·진행 순서가 보임(친구 1명·2명, 밝은·어두운 화면, 작은 화면).
- 움직임 줄이기를 켠 상태: 시작 화면은 로고와 문구가 함께 가만히 보이고, 카드 만드는 화면의 로고는 그려지지 않고 서 있으며, 카드는 돌아서지 않고 바로 나오며, 시작 애니메이션은 커지지 않고 사라지기만 함.
- 권한을 아직 정하지 않은 상태로 지역 화면에 들어오면 iOS 위치 권한 창이 바로 뜸. 위치를 8초 안에 못 찾으면 돌던 표시를 멈추고 "동네 이름을 직접 적어 주세요"로 바뀜.
- 시작 화면 문구: 문장마다 Reel이 들어가고, 한 문장씩 흐릿한 상태에서 스르륵 떠올랐다가 스르륵 사라짐(타자 치듯 쓰지 않음). 떠오를 때 약한 진동, 처음 한 번은 "톡-톡" 두 번. 문구 사이마다 로고가 다시 그려짐.
- 완성 카드 화면에서는 화면을 밀어서 뒤로 가는 몸짓을 끔(카드를 돌리다가 화면이 넘어가던 문제). 뒤로 버튼은 그대로.
- 친구 초대를 보내면 내 사진이 살짝 움츠렸다가, 친구 얼굴이 차례로 통통 튀며 반짝이 가루가 터지고 확인 표시가 붙음. 진동은 처음 부드럽게 한 번, 친구마다 또렷하게 한 번씩(뒤로 갈수록 조금 세게), 끝에 성공 진동.
- 큰 글씨(접근성 크기 `accessibility-large`): 내용이 스크롤되고 버튼은 아래에 고정됨(`05`).
- 작은 화면(iPhone SE 3세대, 4.7인치)과 숫자 자판이 올라온 상태(`06`). 완성 카드가 버튼을 가리던 문제를 찾아서, 낮은 화면에서는 카드를 줄이도록 고침. 2026-12-19 밤에 새 화면들(큰 로고의 시작 화면, 돌아서는 완성 카드, 답장 기다리기 5명, 팀 생김, 팀 이름, 되는 날, 하고 싶은 것, 장소, 상대 팀 찾는 화면, 초대한 친구의 선택 기다리기)도 같은 기기에서 밝은·어두운 화면으로 다시 봤고, 이때 카드가 제목을 가리는 문제와 찾는 화면의 "수정하기"가 아래 버튼에 가리는 문제를 찾아 고침(낮은 화면에서는 카드와 두 얼굴을 줄임).
- Release 빌드: 로그인을 누르면 "아직 서버에 연결되지 않은 빌드예요."로 막힘(`05`의 마지막).
- PASS 실패 뒤에 다시 인증하기, 선택 정보 건너뛰기, 친구 초대를 미루고 가입 끝내기는 화면 시험이 매번 확인.
- 채팅방(2026-12-22, 직접 눌러 봄): 글·사진 두 장·음성(만든 소리) 보내기, 못 보낸 말을 다시 보내기, 사진 크게 보기, 테마 바꾸기, 신고, 차단하고 나가기(나가기가 한 번 실패한 뒤 다시 나가기 포함), 만나는 날 "도착했어요" → 네 명 도착 → 모임 마치기.
- 팀 사진(2026-12-22): 팀 이름을 지을 때 고르고 맞춰서 넣기, 홈의 팀 메뉴와 방 정보에서 바꾸고 지우기, 저장이 한 번 실패한 뒤 다시 저장하기. 사진이 없을 때 겹쳐 보이는 두 얼굴.
- 2026-12-22에 더한 화면들의 다크·라이트 모드, 아주 큰 글씨, 10개 언어. 작은 화면(iPhone SE 3세대)에서는 방·팀 이름·매칭·홈을 띄워 보았고, 자판이 올라오면 이름 예시와 안내 글이 단추 뒤로 가려지던 것을 고침(직접 눌러 보지는 않음).

확인하지 못한 것:

- 실제 iPhone(2026-12-22에 채팅방을 iOS 27 기기에서 띄워 본 것이 전부). 완성 카드의 기울임 센서 반응, 진동, 사람 오려 내기(Vision)는 시뮬레이터에서 볼 수 없음. 오려 내기는 실제 기기에서도 아직 확인하지 않았고, 안 되면 사진 한 장으로 보임.
- iOS 17~18. 이 컴퓨터에는 iOS 26.0 시뮬레이터만 있어서, 리퀴드 글래스 대신 쓰는 화면(`if #available(iOS 26.0, *)`의 아래쪽)은 컴파일만 확인했고 실행해 보지 못함.
- 새로 만든 화면들(답장 기다리기, 하고 싶은 것, 장소, 상대 팀 찾는 화면)의 아주 큰 글자와 한국어 밖의 언어 배치. 문구는 10개 언어로 들어 있지만 화면으로 보지는 않음.
- VoiceOver로 실제로 읽어 보기. 접근성 라벨은 넣었고 화면 시험이 그 라벨로 버튼을 찾지만, 읽는 순서와 표현은 확인하지 않음.
- 한국어·영어·일본어 밖의 7개 언어 화면, 번역 원어민 검수.
- 카메라(시뮬레이터에는 카메라가 없어 예시 사진으로 대신함), 실제 문자·PASS·로그인. 채팅방과 팀 사진의 "사진 찍기"도 메뉴가 보이는 데까지만 확인함.
- 진짜 마이크로 녹음하기(만든 소리로만 확인), 네 사람의 기기가 실제로 말을 주고받기.

## 시연으로만 동작하는 것 (아직 구현되지 않은 것)

- 로그인(Apple·Google), PASS(나이 24, 남성, 예시 번호를 돌려줌), 얼굴 확인, 친구 초대 문자, 가입 저장: 시연 서비스가 잠깐 기다린 뒤 성공으로 처리합니다.
- 팀 만들기: 시연 서비스는 초대를 보낸 사람에게 약 3.5초 뒤부터 초대한 친구가 한 명씩 수락한 것으로, 초대 링크로 들어온 사람에게는 약 3.5초 뒤 초대한 친구가 골라 준 것으로 봅니다. 실제 팀 형성이 아닙니다.
- 가입 뒤 팀 흐름의 팀 이름·약속 저장, 팀원의 확인, 받은 초대에 답하기, 초대 다시 보내기: 시연 서비스가 잠깐 기다린 뒤 성공으로 처리합니다.
- 탐색에 나오는 팀, 받은 신청, 상대의 동의, 10,000원 맡기기, 팀원 프로필 내용: 만든 값입니다. 실제로 상대 팀을 찾거나 결제하지 않습니다.
- 장소의 동네 추천과 지도는 실제 Apple 지도 검색(MapKit)입니다.
- 관심사 옆의 사람 수, 주소록 친구가 이미 Reel 회원인지: 만든 값입니다.
- AI 프로필 사진: 원본에 색 보정만 한 예시 3장이고, "1장은 얼굴이 달라 보여서 뺐어요"도 만든 결과입니다.
- 초대 링크: `reel://friend-team-invite/<token>`만 앱으로 열립니다. https 링크로 열리려면 유니버설 링크 설정이 필요합니다.
- 약관 전문, 동의 기록 저장, 푸시 토큰 등록, 세션 보관(Keychain)은 없습니다.
- 위치, 주소록 선택, 사진 선택, 알림 권한 창은 실제 iOS 기능입니다.

## 서버를 붙일 때 정해야 할 것

현재 `main`의 서버와 다른 점입니다. 이 PR에서 서버 정책을 바꾸지는 않았습니다.

- 전화번호 인증: PASS가 알려 주는 번호를 쓰고, PASS를 쓸 수 없는 사람만 문자 인증(6자리)으로 갑니다. 틀릴 수 있는 횟수와 유효 시간을 서버에서 제한해야 합니다.
- 성별: PASS 결과에서 채우고 따로 묻지 않습니다. 지금 서버의 `save_profile`은 성별을 덮어쓸 수 있으니, 한 번 저장한 뒤에는 막아야 합니다.
- 관심사: 서버는 10개인데 이 화면은 12개 분류 178개이고, 3개 이상 고릅니다. 기존 10개 id(`coffee` `walk` `photo` `book` `run` `show` `food` `movie` `music` `game`)는 그대로 씁니다.
- 자기소개: 5자 이상 100자 이하입니다.
- 친구 초대: 한 번에 다섯 명까지 보내고, **수락한 친구 가운데 초대한 사람이 한 명을 골라야** 한 팀이 됩니다(가장 먼저 수락한 친구와 자동으로 되지 않음). 고르지 않은 친구에게 알리기, 고르는 사이 그 친구가 다른 팀이 된 경우(`taken`), 남은 초대 무효화는 서버가 처리해야 합니다. "초대 다시 보내기"는 번호마다 3분 간격을 서버에서도 막아야 합니다(앱만 막으면 우회할 수 있음).
- 신청 알림: 신청이 오거나 상대가 답하면 푸시 알림을 보내야 합니다(화면이 "신청이 오면 알림으로 알려 드릴게요."라고 약속함).
- 약속의 장소: `MeetingPlace`는 사는 곳 근처, 동네(이름과 좌표), 어디든 세 가지입니다. 저장할 자리가 필요합니다. 가입하지 않은 번호에는 문자(초대 링크 포함), 가입한 번호에는 앱 푸시를 보내야 하고, 푸시를 누르면 앱이 `AppStore.pendingInvite`를 채워 수락 화면을 열도록 연결해야 합니다.
- 로그인: Apple과 Google만 있습니다. 카카오는 뺐습니다.
- 지역: 서버 규칙(`^[가-힣]{1,12}[구시군]$`)을 그대로 따릅니다. 다른 언어에서도 지역 이름은 한글로 저장합니다. 앱에서는 "서울특별시"처럼 구까지 적어야 하는 이름을 한 번 더 막습니다.
- 얼굴 사진: 긴 쪽을 1600픽셀로 줄여서 넘깁니다.
- 같은 번호 확인: "+82 10-…"과 "010-…"을 같은 번호로 봅니다(`PhoneCountry.key`). 서버에서도 같은 기준이 필요합니다.
- 선택 정보: 키(140~200cm), MBTI, 학교·전공·하는 일(각 20자), 성격(14개 가운데 3개까지, id는 `PersonTrait`), 친구들이 말하는 나(30자), 소셜 아이디(Instagram·TikTok·X, 영문·숫자·`.`·`_` 30자), 술·담배·운동·반려동물·연락·주말(모두 `none` `sometimes` `often`; 반려동물은 없음·좋아함·키움, 연락은 필요할 때만·적당히·자주, 주말은 집·반반·밖). 저장할 자리가 필요합니다.
- 소셜 아이디: 지금은 적은 아이디를 그대로 믿습니다. 본인 계정인지 확인하려면 각 서비스의 로그인 연동이 필요하고, 누구에게 언제 보여 줄지도 정해야 합니다.
- AI 프로필 사진: 서버는 얼굴은 그대로 두고 배경·조명·구도·옷차림 분위기만 바꾼 사진을 만들고, 가입 때 찍은 본인 확인 사진(`verifiedPhoto`)과 비교해 너무 달라진 결과는 버리고, 고른 사진이 AI 결과인지(`photoIsAI`)를 저장해야 합니다.
- 주소록 친구의 Reel 프로필: 전화번호로 회원 여부를 알려 주는 기능은 남의 번호를 넣어 가입 여부를 캐낼 수 있으므로, 본인이 허용한 사람만 보이게 하고, 번호는 한 번 섞은 값(해시)으로 비교하고, 조회 횟수를 제한해야 합니다.
- 동의를 맨 앞에서 받는 순서와 문구는 출시 전에 법률 확인이 필요합니다.

## 문구

한국어 원문을 열쇠로 `tr("…")`를 쓰고, 번역은 `Onboarding.xcstrings`와 `Interests.xcstrings`에, 칸을 채우는 큰 낱말은 `poster("…")`로 부르고 `Poster.xcstrings`에 있습니다. 한국어, 영어, 일본어, 중국어(간체·번체), 스페인어, 프랑스어, 독일어, 베트남어, 태국어를 지원합니다. 번역은 원어민 검수를 받지 않았습니다.
