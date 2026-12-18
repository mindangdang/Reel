# Reel iOS (SwiftUI)

Reel의 정식 iOS 앱을 SwiftUI로 만드는 출발점입니다. 지금은 가입(온보딩) 화면과 가입 직후의 팀 만들기 흐름까지만 있고, **아직 서버에 연결되지 않았습니다.** 모든 값은 기기 안에서만 움직이며, 서버(Supabase)와 기존 React Native 앱은 바꾸지 않았습니다.

- 지원 OS: iOS 17 이상. iOS 26에서는 리퀴드 글래스를 쓰고, 그 아래 버전에서는 시스템 재질(material)로 대신합니다.
- 개발 도구: Xcode 26 (아래 결과는 Xcode 26.0.1, iOS 26.0 시뮬레이터에서 확인)
- 외부 라이브러리 없음

## 실행

Xcode 26에서 `ios/Reel.xcodeproj`를 열고 `Reel` 스킴을 iPhone 시뮬레이터로 실행합니다.

원하는 화면부터 열려면 실행 인자를 넣습니다(개발·시연 빌드에서만 동작).

```
-onboarding -step region -AppleLanguages "(en)"
```

`step`은 `identity` `face` `region` `nickname` `bio` `interests` `extras` `done` `friend` 가운데 하나입니다(꺼 둔 `phone` `code` `gender`로는 건너뛰지 않습니다). `-invite 지우`는 초대받아 들어온 상태로, `-extras YES`는 선택 정보를 채운 상태로, `-photo <파일 경로>`는 프로필 사진을 넣은 상태로 엽니다. `-fast YES`는 시연 서비스의 기다리는 시간을 줄입니다(화면 시험용).

아래 확인용 인자는 개발(Debug) 빌드에서만 동작합니다(Demo·Release에는 없습니다).

| 인자 | 하는 일 |
| --- | --- |
| `-teamstage waiting\|asked\|created\|profile\|days\|activity\|ready` | 가입 뒤 팀 흐름의 그 화면부터 엽니다. 예시 친구(지우·민서)와 이름(하늘)을 채워 둡니다. |
| `-teamcurtain YES` | `-teamstage`와 함께 쓰면 시작 애니메이션(로고가 그려지고 열림)부터 보여 줍니다. 없으면 건너뜁니다. |
| `-cardturn <라디안>` | 완성 카드를 그 각도만큼 돌린 채로 세워 둡니다(예: `0.5`). `-cardback YES`는 뒷면부터 보여 줍니다. |
| `-cutout <사람 png> -cutoutbg <배경 png>` | 미리 나눠 둔 사람·배경 그림으로 카드의 사람 오려 내기를 흉내 냅니다(시뮬레이터에서는 오려 내기가 동작하지 않기 때문). |

## 빌드 종류: Debug, Demo, Release

서버가 아직 없어서, 서버와 닿는 일은 모두 `OnboardingService`라는 약속을 거칩니다. 빌드 종류에 따라 그 자리에 들어가는 것이 다릅니다.

| 빌드 | 들어가는 서비스 | 동작 |
| --- | --- | --- |
| Debug (개발) | `DemoOnboardingService` | 문자·PASS·얼굴 확인·초대·가입 저장이 잠깐 기다린 뒤 가짜로 성공합니다. 파란 버튼을 길게 누르면 실패 상황을 고를 수 있습니다. (꺼 둔 문자 인증 화면을 켜면 인증번호는 네 자리면 통과하고 `0000`만 틀린 번호로 다룹니다.) |
| Demo (시연용) | `DemoOnboardingService` | Release와 같은 최적화에 `REEL_DEMO` 조건만 더한 빌드입니다. 다른 사람에게 흐름을 보여 줄 때 씁니다. 앱 이름이 "Reel Demo"로 보입니다. |
| Release (출시) | `UnconnectedOnboardingService` | 가짜로 성공하는 일이 없습니다. 로그인·가입을 누르면 "아직 서버에 연결되지 않은 빌드예요."로 막히고 그 뒤로 갈 수 없습니다. |

시연용 코드(`OnboardingDemoService.swift`, 실패 고르기 메뉴, `-step` 건너뛰기, 팀 흐름 끝의 "처음으로" 버튼)는 `#if DEBUG || REEL_DEMO` 안에, 확인용 인자(`-teamstage` `-teamcurtain` `-cardturn` `-cutout`)는 `#if DEBUG` 안에 있어서 Release 빌드에는 아예 들어가지 않습니다. CI가 Release 결과물에 `DemoOnboardingService`라는 이름이 없는지 확인합니다.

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
| 9 | 카드 만드는 중 → 완성 카드 | `FinishStepViews`의 `DoneStepView`, `ProfileCard.swift` | 프로필 저장(`saveProfile`) |
| 10 | 친구 초대(마지막) | `FriendStepView` | `invited`, 가입 저장 |
| 11 | 가입 뒤 팀 흐름(화면만) | `Team/TeamFlowView.swift` | `AppStore`의 `invited` `pendingInvite` `inviter` `team` `plan` |

**PASS 하나로 본인 확인을 합니다.** PASS가 전화번호·성별·생년월일·이름을 알려 주므로, 그 값을 따로 묻는 단계(전화번호, 문자 인증번호, 성별)는 꺼 두었습니다. 화면 코드(`PhoneStepView`, `CodeStepView`, `GenderStepView`)는 지우지 않았고, `OnboardingStep.asksPassInfoSeparately`를 `true`로 바꾸면 다시 켜집니다. PASS 결과는 `PassIdentity`로 받아 `OnboardingModel.applyPass`가 나이·성별·전화번호를 채웁니다. 이름은 앱에서 쓰지 않습니다(상대에게는 닉네임만 보입니다).

**동의가 먼저입니다.** PASS(전화번호·성별·나이)·얼굴 사진·위치·연락처를 받는 화면은 필수 항목에 동의한 뒤에만 열립니다(`OnboardingModel.advance`가 동의 전에는 움직이지 않습니다). iOS의 위치 권한 창은 서비스 동의와 별개로, 지역 화면에 왔을 때 묻습니다. 주소록은 시스템 선택 창을 써서 권한을 묻지 않고, 고른 사람의 정보만 앱에 옵니다. 동의 기록을 서버에 남기는 일과 약관 전문은 아직 없습니다.

**친구 초대는 완성 카드를 본 뒤 가장 마지막에 합니다.** 초대를 보낸 직후에 알림 허용을 묻고, 마지막 버튼("시작하기" 또는 "나중에")에서 가입을 저장하고 앱으로 들어갑니다. 초대 링크로 들어온 사람은 이미 팀이 있어서 친구 초대가 없고, 완성 카드의 "시작하기"에서 가입이 끝납니다. 그래서 완성 카드의 "○○ 님과 한 팀"은 초대 링크로 들어온 사람에게만 보입니다.

**초대는 받는 사람에 따라 다른 길로 갑니다**(`sendInvites`). 아직 Reel에 없는 번호에는 서버가 문자를 보냅니다. 예: "○○ 님이 Reel 팀원으로 초대했어요. 아래 링크를 눌러 함께해요. <초대 링크>". 이미 가입한 번호에는 앱 푸시 알림을 보내고, 알림을 누르면 앱이 `AppStore.pendingInvite`에 그 초대를 넣어 "○○ 님이 팀원으로 초대했어요" 화면(수락하기·다음에)을 엽니다. 친구 초대 화면의 안내 문구도 어느 길로 보냈는지(문자, Reel 알림, 둘 다) 알려 줍니다. 친구 얼굴 사진이 없으면 색 동그라미에 첫 글자 대신 앱 기본 프로필 그림(`DefaultProfile`)을 씁니다.

### 완성 카드

선택 정보 다음에 먼저 "프로필 카드를 만들고 있어요" 화면(`ProfileCardPlaceholder`)이 나오고, 서버가 프로필을 저장하는 동안(`saveProfile`) 기다립니다. 성공하면 완성된 카드가 나타나고, 실패하면 "카드를 만들지 못했어요"와 "다시 시도" 버튼이 나옵니다. 만드는 동안에는 아래 버튼과 뒤로 버튼을 숨깁니다.

카드(`ProfileCard`, 값은 `ProfileCardInfo`)는 새로 그렸습니다. 얇고 까만 유광 3D 카드에 사진이 가장자리까지 가득 인쇄되어 있고, 아래쪽에 이름이 크게 놓입니다. 사진·사람·글자가 층층이 떠 있어서 카드를 돌리면 층마다 다르게 움직입니다. 손가락으로 돌리거나 눌러 뒤집으면 뒷면을 볼 수 있습니다.

사진 속 사람을 오려 내 배경보다 앞에 띄우는 기능(`CardCutout`)은 Apple Vision의 사람 구분 기능(`VNGeneratePersonSegmentationRequest`)을 씁니다. **이 기능은 시뮬레이터에서 동작하지 않고, 실제 iPhone에서도 아직 확인하지 않았습니다.** 오려 내지 못하면(사람이 없거나, 사진 대부분이 사람이거나, 실패하면) 사진을 한 장의 층으로 보여 줍니다. 시뮬레이터에서는 `-cutout` 인자로 모양만 확인할 수 있습니다.

### 가입 뒤 팀 흐름 (화면만)

가입이 끝나면(`AppStore.phase == .main`) 예전의 "온보딩 결과" 목록 대신 `TeamFlowView`가 열립니다. **화면만 만든 것이고 서버 일은 아직 없습니다**(시연 서비스가 흉내 냅니다).

1. 시작 애니메이션: Reel 로고가 한 붓으로 그려지고 그 속으로 들어가듯 화면이 열립니다.
2. 답장 기다리기: 초대를 보낸 친구들과 각자 초대가 간 길(문자/Reel 알림)을 보여 주고 `waitForTeammate`를 기다립니다. 초대를 보내지 않았으면 "아직 팀원이 없어요"와 함께 친구 고르기로 돌아가는 "친구 초대하기" 버튼이 보입니다. 연결이 끊기면 안내를 띄우고 5초 뒤 다시 묻습니다.
3. "우리 팀이 생겼어요!" → 팀 이름(`saveTeam`) → 되는 날(오늘부터 14일, 친구가 고른 날은 `teammateDays`로 점 표시) → 하고 싶은 것 → 약속 올림(`savePlan`).
4. 푸시로 초대를 받은 기존 회원에게는 `pendingInvite`가 있으면 "팀원으로 초대했어요" 화면부터 열리고, 답은 `answerInvite(token:accept:)`로 보냅니다.

시연 서비스의 `register`는 초대 링크로 들어온 사람에게만 초대한 친구를 팀원으로 돌려줍니다. 초대를 보낸 사람에게는 팀원 없이(nil) 가입을 끝내고, 답장 기다리기 화면에서 약 4.5초 뒤 처음 초대한 친구가 수락한 것으로 봅니다.

### 전화번호 인증으로 가입하는 길

PASS는 성별을 여성·남성으로만 알려 줍니다. 다른 성별로 가입하려는 사람을 위해 PASS 화면에 "전화번호로 인증하기" 링크가 있습니다. 누르면 PASS 대신 전화번호 → 문자 숫자 4개 → 생일을 묻고, 닉네임 다음에 성별(여성·남성·기타)을 직접 고릅니다(`OnboardingStep.phoneFlow`, `OnboardingModel.startPhoneSignup`).

이 길에서는 **나이가 본인이 적은 생일로 정해집니다**(`ageIsSelfReported == true`). 본인인증으로 확인한 나이가 아니므로, 만 19세 확인을 어떻게 할지(다른 인증 수단, 사람이 확인 등)는 서버·운영에서 정해야 합니다. 화면은 만 19세 미만의 생일을 막기만 합니다.

PASS에서 만 19세 미만으로 나온 사람은 기록이 기기에 남습니다(`OnboardingModel.isUnderageByPass`, UserDefaults). 처음으로 돌아가거나 앱을 껐다 켜도 PASS 화면은 "아직 가입할 수 없어요"로 열리고 전화번호 인증 길도 열리지 않습니다. 앱을 지우면 사라지는 기록이므로, 서버도 PASS 결과로 같은 사람을 막아야 합니다. 시연 빌드에서는 그 화면의 버튼을 길게 눌러 기록을 지울 수 있습니다.

키 고르기 목록은 성별에 맞춰 범위가 달라집니다(`OnboardingModel.heightRange`): 여성 140~185cm, 남성 150~200cm, 그 밖이나 모를 때 140~200cm. 이미 고른 키는 범위 밖이어도 목록에 남습니다. 시연 빌드에서는 `-gender female`처럼 실행 인자로 성별을 바꿔 볼 수 있습니다.

## 코드 구조

| 파일 | 맡은 일 |
| --- | --- |
| `OnboardingModel.swift` | 상태와 검증. 단계 이동, 입력 검사, 지역·GPS 값. 화면은 이 값을 읽고 고치기만 합니다. |
| `OnboardingService.swift` | 서버와 닿는 일의 약속(`OnboardingService`), 실패 종류, 출시 빌드용 `UnconnectedOnboardingService`, 빌드 종류에 따른 선택. |
| `OnboardingDemoService.swift` | 시연용 가짜 동작. Debug·Demo 빌드에만 들어갑니다. |
| `OnboardingKit.swift` `OnboardingFeedback.swift` | 공통 UI(색, 화면 틀, 버튼, 칩 배치, 확인 표시). |
| `ProfileCard.swift` | 완성 카드(`ProfileCard` `ProfileCardInfo` `ProfileCardPlaceholder`)와 사람 오려 내기(`CardCutout`). |
| `Team/TeamFlowView.swift` | 가입 뒤 팀 흐름 화면과 `TeamProfile` `TeamPlan` `InvitedFriend`. |
| `…StepView.swift` | 화면. 서버가 필요한 일은 `model.service`만 부릅니다. |
| `OnboardingHost.swift` `ReelApp.swift` | 이 폴더만으로 실행하기 위한 받침(앱 상태 `AppStore`, 가입 뒤 `TeamFlowView`로 넘기기). |

서버를 붙일 때는 `OnboardingService`를 지키는 새 서비스(예: Supabase용)를 만들어 `OnboardingBuild.makeService()`에서 돌려주면 됩니다. 화면은 다시 쓰지 않아도 됩니다. 가입 단계 말고도 다음을 구현해야 합니다.

| 함수 | 하는 일 |
| --- | --- |
| `saveProfile(_:)` | 적은 프로필을 저장하고 카드를 준비합니다. "카드를 만들고 있어요" 화면이 기다립니다. |
| `waitForTeammate()` | 내가 보낸 초대에 가장 먼저 수락한 친구를 돌려줍니다. 수락할 때까지 끝나지 않습니다. |
| `answerInvite(token:accept:)` | 푸시로 받은 초대에 수락·거절을 보냅니다. |
| `saveTeam(_:)` | 팀 이름(12자)·소개(30자)를 저장합니다. |
| `teammateDays()` | 팀원이 이미 골라 둔 되는 날(없으면 빈 값). |
| `savePlan(_:)` | 되는 날과 하고 싶은 것을 올립니다. 하고 싶은 것은 화면 언어와 상관없는 id(`meal` `cafe` `drinks` `activity` `culture` `walk`)로 갑니다. 이때부터 상대 팀 찾기가 시작됩니다. |

출시 빌드의 `UnconnectedOnboardingService`는 이 함수들도 모두 `.notConnected`로 막습니다.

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

- `ReelTests` (단위 시험): 단계 이동, 뒤로가기, 입력 검증, 지역 이름과 GPS의 독립성, 시연 격리(연결 전 서비스는 새 함수까지 전부 막는지, 시연 서비스가 약속대로 움직이는지), 초대를 보낸 사람의 가입(팀원 없음 → 처음 초대한 친구가 수락), 가입 뒤 앱에 넘기는 초대 친구 목록, 팀원이 고른 날이 14일 안인지.
- `ReelUITests` (화면 시험): ① 시작 → 가입 → 동의 → PASS 실패에서 다시 인증 → 얼굴 확인 → 지역 ② 선택 정보 건너뛰기 → 카드 만드는 중 → 완성 카드 → 친구 초대 "나중에" → 팀 흐름("아직 팀원이 없어요") ③ `-teamstage created`에서 팀 이름 → 되는 날 → 하고 싶은 것 → 약속 올림.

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

내 컴퓨터에서 같은 명령을 돌린 결과(2026-12-19, Xcode 26.0.1, iOS 26.0 iPhone 17 시뮬레이터, `-retry-tests-on-failure -test-iterations 2`)는 다음과 같습니다.

| 확인 | 결과 |
| --- | --- |
| Debug clean build (시뮬레이터, 서명 없음) | 성공 |
| Release clean build (시뮬레이터, 서명 없음) | 성공 |
| Release 결과물에 시연 코드가 없는지 | 없음(`DemoOnboardingService`, `jumpForTesting`, `미성년 기록 지우기`, `teamstage`, `cardturn` 모두 0개) |
| 단위 시험 `ReelTests` | 44개 통과 |
| 화면 시험 `ReelUITests` | 3개 통과(다시 시도 없이) |

## 실제로 눌러 본 것과 못 한 것

스크린샷은 `docs/screenshots/`에 있습니다(iOS 26.0 시뮬레이터). `01`~`04`(가입 화면)와 `07`·`08`(가입 뒤 팀 흐름, 다크·라이트)은 2026-12-19에 다시 찍었습니다. `09`는 위치 권한이 꺼져 있을 때 다시 묻는 창입니다. `05`·`06`은 12-18 낮 것이라 새 PASS 화면과 새 카드가 반영되어 있지 않습니다.

확인한 것:

- 전 화면을 다크·라이트 모드로 열어 봄(`01`~`04`).
- 위치 권한 허용: 지역 화면에 들어오면 현재 위치의 구 이름이 자동으로 채워짐. 거절: "위치를 켜 주시겠어요?" 창이 올라와 설정을 열거나 이름을 직접 적어 넘어갈 수 있음(`09`).
- 친구 고르기 → 주소록에서 고르기 → 초대 보내기 → 시작하기 → 로고가 그려지는 시작 애니메이션 → 답장 기다리기 → "우리 팀이 생겼어요!"를 시연 빌드에서 직접 눌러 확인. "나중에"로 들어온 사람의 "친구 초대하기" 버튼은 화면 시험이 매번 확인.
- 권한을 아직 정하지 않은 상태로 지역 화면에 들어오면 iOS 위치 권한 창이 바로 뜸. 위치를 8초 안에 못 찾으면 돌던 표시를 멈추고 "동네 이름을 직접 적어 주세요"로 바뀜.
- 시작 화면 문구: 문장마다 Reel이 들어가고, 한 문장씩 흐릿한 상태에서 스르륵 떠올랐다가 스르륵 사라짐(타자 치듯 쓰지 않음). 떠오를 때 약한 진동, 처음 한 번은 "톡-톡" 두 번.
- 완성 카드 화면에서는 화면을 밀어서 뒤로 가는 몸짓을 끔(카드를 돌리다가 화면이 넘어가던 문제). 뒤로 버튼은 그대로.
- 친구 초대를 보내면 내 사진이 살짝 움츠렸다가, 친구 얼굴이 차례로 통통 튀며 반짝이 가루가 터지고 확인 표시가 붙음. 진동은 처음 부드럽게 한 번, 친구마다 또렷하게 한 번씩(뒤로 갈수록 조금 세게), 끝에 성공 진동.
- 큰 글씨(접근성 크기 `accessibility-large`): 내용이 스크롤되고 버튼은 아래에 고정됨(`05`).
- 작은 화면(iPhone SE 3세대, 4.7인치)과 숫자 자판이 올라온 상태(`06`). 완성 카드가 버튼을 가리던 문제를 찾아서, 낮은 화면에서는 카드를 줄이도록 고침.
- Release 빌드: 로그인을 누르면 "아직 서버에 연결되지 않은 빌드예요."로 막힘(`05`의 마지막).
- PASS 실패 뒤에 다시 인증하기, 선택 정보 건너뛰기, 친구 초대를 미루고 가입 끝내기는 화면 시험이 매번 확인.

확인하지 못한 것:

- 실제 iPhone. 완성 카드의 기울임 센서 반응, 진동, 사람 오려 내기(Vision)는 시뮬레이터에서 볼 수 없음. 오려 내기는 실제 기기에서도 아직 확인하지 않았고, 안 되면 사진 한 장으로 보임.
- iOS 17~18. 이 컴퓨터에는 iOS 26.0 시뮬레이터만 있어서, 리퀴드 글래스 대신 쓰는 화면(`if #available(iOS 26.0, *)`의 아래쪽)은 컴파일만 확인했고 실행해 보지 못함.
- VoiceOver로 실제로 읽어 보기. 접근성 라벨은 넣었고 화면 시험이 그 라벨로 버튼을 찾지만, 읽는 순서와 표현은 확인하지 않음.
- 한국어·영어·일본어 밖의 7개 언어 화면, 번역 원어민 검수.
- 카메라(시뮬레이터에는 카메라가 없어 예시 사진으로 대신함), 실제 문자·PASS·로그인.

## 시연으로만 동작하는 것 (아직 구현되지 않은 것)

- 로그인(Apple·Google), PASS(나이 24, 남성, 예시 번호를 돌려줌), 얼굴 확인, 친구 초대 문자, 가입 저장: 시연 서비스가 잠깐 기다린 뒤 성공으로 처리합니다.
- 팀 만들기: 시연 서비스는 초대 링크로 들어온 사람은 초대한 친구와 바로 한 팀으로, 초대를 보낸 사람은 약 4.5초 뒤 처음 초대한 친구가 수락한 것으로 봅니다. 실제 팀 형성이 아닙니다.
- 가입 뒤 팀 흐름의 팀 이름·약속 저장, 받은 초대에 답하기, 친구가 고른 날(내일·모레·5·8·9일 뒤): 시연 서비스가 잠깐 기다린 뒤 성공으로 처리합니다. 홈 화면은 아직 없어서 약속을 올린 화면에서 끝납니다.
- 관심사 옆의 사람 수, 주소록 친구가 이미 Reel 회원인지: 만든 값입니다.
- AI 프로필 사진: 원본에 색 보정만 한 예시 3장이고, "1장은 얼굴이 달라 보여서 뺐어요"도 만든 결과입니다.
- 초대 링크: `reel://friend-team-invite/<token>`만 앱으로 열립니다. https 링크로 열리려면 유니버설 링크 설정이 필요합니다.
- 약관 전문, 동의 기록 저장, 푸시 토큰 등록, 세션 보관(Keychain)은 없습니다.
- 위치, 주소록 선택, 사진 선택, 알림 권한 창은 실제 iOS 기능입니다.

## 서버를 붙일 때 정해야 할 것

현재 `main`의 서버와 다른 점입니다. 이 PR에서 서버 정책을 바꾸지는 않았습니다.

- 전화번호 인증: 지금은 PASS가 알려 주는 번호를 쓰고 문자 인증 화면은 꺼 두었습니다. 다시 켜서 4자리로 가려면, Supabase의 문자 인증은 6자리가 최소라서(`Sms.OtpLength`가 6보다 작으면 6으로 바뀝니다) 문자 인증을 따로 만들고 틀릴 수 있는 횟수와 유효 시간을 꼭 제한해야 합니다.
- 성별: PASS 결과에서 채우고 따로 묻지 않습니다. 지금 서버의 `save_profile`은 성별을 덮어쓸 수 있으니, 한 번 저장한 뒤에는 막아야 합니다.
- 관심사: 서버는 10개인데 이 화면은 12개 분류 178개이고, 3개 이상 고릅니다. 기존 10개 id(`coffee` `walk` `photo` `book` `run` `show` `food` `movie` `music` `game`)는 그대로 씁니다.
- 자기소개: 5자 이상 100자 이하입니다.
- 친구 초대: 한 번에 다섯 명까지 보내고, 가장 먼저 수락한 친구와 한 팀이 되는 흐름입니다. 동시 수락, 남은 초대 무효화는 서버가 처리해야 합니다. 가입하지 않은 번호에는 문자(초대 링크 포함), 가입한 번호에는 앱 푸시를 보내야 하고, 푸시를 누르면 앱이 `AppStore.pendingInvite`를 채워 수락 화면을 열도록 연결해야 합니다.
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

한국어 원문을 열쇠로 `tr("…")`를 쓰고, 번역은 `Onboarding.xcstrings`와 `Interests.xcstrings`에 있습니다. 한국어, 영어, 일본어, 중국어(간체·번체), 스페인어, 프랑스어, 독일어, 베트남어, 태국어를 지원합니다. 번역은 원어민 검수를 받지 않았습니다.
