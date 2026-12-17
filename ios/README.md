# Reel iOS 온보딩 (SwiftUI)

가입부터 홈 직전까지의 화면입니다. 아직 서버에 연결하지 않았고, 모든 값은 기기 안에서만 움직입니다.

## 실행

Xcode 26에서 `ios/Reel.xcodeproj`를 열고 iPhone 시뮬레이터로 실행합니다. 최소 버전은 iOS 17이고, iOS 26에서는 리퀴드 글래스를 씁니다.

원하는 화면부터 열려면 실행 인자를 넣습니다(개발 빌드에서만 동작).

```
-onboarding -step region -AppleLanguages "(en)"
```

`step`은 `code` `identity` `face` `region` `nickname` `gender` `bio` `interests` `friend` `consent` 가운데 하나입니다. 실패 상황은 아래쪽 파란 버튼을 길게 누르면 고를 수 있습니다. 시연용 인증번호는 여섯 자리면 통과하고 `000000`만 틀린 번호로 처리합니다.

## 화면 순서와 넘기는 값

| 순서 | 화면 | 파일 | 값 |
| --- | --- | --- | --- |
| 1 | 시작, 로그인·가입 시트 | `OnboardingStartView` `ReelLogoHero` | `provider` |
| 2 | 전화번호, 인증번호 | `PhoneStepView` | `country` `phone` |
| 3 | PASS 본인인증 | `OnboardingFlowView` | `verifiedAge` |
| 4 | 얼굴 확인 | `FaceStepView` | `photo` `isFaceVerified` |
| 5 | 활동 지역 | `RegionStepView` | `region` `coordinate` |
| 6 | 닉네임, 성별, 자기소개 | `OnboardingFlowView` | `nickname` `gender` `bio` |
| 7 | 관심사 | `InterestsStepView` `InterestCatalog` | `interests` |
| 8 | 친구 초대 | `FriendStepView` | `invited` |
| 9 | 동의 | `ConsentStepView` | `acceptsMarketing` |

값은 모두 `OnboardingModel`(`OnboardingKit.swift`)에 모이고, 마지막에 `finish(into:)`가 한 번에 넘깁니다. 서버는 이 함수와 각 화면의 전송 함수(`send`, `verify`, `submit`)에 붙이면 됩니다.

`OnboardingHost.swift`와 `ReelApp.swift`는 이 폴더만으로 실행하기 위한 받침입니다.

## 시연으로만 동작하는 것

문자 발송, PASS, 얼굴 확인, 친구 초대 문자, 저장은 잠깐 기다린 뒤 성공으로 처리합니다. 관심사 옆의 사람 수도 만든 숫자입니다. 위치, 주소록 선택, 사진 선택은 실제 iOS 기능입니다.

## 서버와 맞춰야 할 것

현재 `main`과 다른 점입니다.

- 관심사: 서버는 10개인데 이 화면은 12개 분류 178개이고, 3개 이상 고릅니다. 기존 10개 id(`coffee` `walk` `photo` `book` `run` `show` `food` `movie` `music` `game`)는 그대로 씁니다. 고를 수 있는 최대 개수는 아직 두지 않았습니다.
- 자기소개: 5자 이상 60자 이하입니다.
- 관심사별 사람 수를 주는 조회가 필요합니다.
- 친구 초대: 여러 명에게 보낼 수 있고, 가장 먼저 수락한 친구와 한 팀이 됩니다.
- 로그인: Apple과 Google만 있습니다. 카카오는 뺐습니다.
- 지역: 서버 규칙(`^[가-힣]{1,12}[구시군]$`)을 그대로 따릅니다. 다른 언어에서도 지역 이름은 한글로 저장합니다. 앱에서는 "서울특별시"처럼 구까지 적어야 하는 이름을 한 번 더 막습니다. 서버에는 이 검사가 없습니다.
- 얼굴 사진: 긴 쪽을 1600픽셀로 줄여서 넘깁니다.
- 같은 번호 확인: "+82 10-…"과 "010-…"을 같은 번호로 봅니다(`PhoneCountry.key`). 서버에서도 같은 기준이 필요합니다.
- 약관 본문은 자리만 있습니다. 동의를 개인정보를 모두 받은 뒤에 묻는 순서가 괜찮은지 출시 전에 법률 확인이 필요합니다.

## 문구

한국어 원문을 열쇠로 `tr("…")`를 쓰고, 번역은 `Onboarding.xcstrings`와 `Interests.xcstrings`에 있습니다. 한국어, 영어, 일본어, 중국어(간체·번체), 스페인어, 프랑스어, 독일어, 베트남어, 태국어를 지원합니다. 번역은 원어민 검수를 받지 않았습니다.
