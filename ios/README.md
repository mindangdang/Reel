# Reel iOS (SwiftUI)

Reel의 iOS 앱은 SwiftUI와 Supabase Swift SDK를 사용합니다. iOS 17 이상이 대상이며, iOS 26에서는 Liquid Glass를 쓰고 이전 버전에서는 시스템 재질로 표시합니다.

## 실행

1. 루트의 [개발 안내](../README.md)에 따라 로컬 Supabase를 시작합니다.
2. Xcode 26에서 `Reel.xcodeproj`와 `Reel` 스킴을 엽니다.
3. Debug 스킴에 `REEL_SUPABASE_URL`과 `REEL_SUPABASE_PUBLISHABLE_KEY`를 설정합니다. 초대 링크는 `REEL_INVITATION_ORIGIN`, PASS 웹 연동은 `REEL_PASS_BRIDGE_URL`을 사용합니다. 출시 설정은 Xcode 빌드 설정에서 주입합니다. 앱에는 publishable 키만 넣습니다.
4. iPhone 시뮬레이터를 선택해 실행합니다. 설정이 빠지면 실제 서비스는 오류를 표시합니다.

Debug와 Release의 기본값은 실제 서비스입니다. Debug에서 `-reel-demo -onboarding -step region`으로 실행하거나 Demo 구성으로 빌드하면 온보딩 시연을 열 수 있습니다. 시연 데이터와 테스트 인증 경로는 Release에 포함되지 않습니다. 대체 전화번호 입력은 명시적 시연 모드에서만 체험할 수 있습니다.

## 온보딩과 기능

필수 동의 → PASS → 얼굴 사진 승인 → 활동 지역 → 프로필 → 선택 정보 → 완성 카드 → 친구 초대 순서입니다. PASS로 확인된 전화번호와 나이는 서버가 관리합니다. 현재 제공자 응답에 성별이 없으면 등록 중 한 번 지정합니다. 승인된 얼굴 사진은 신원 확인용 원본을 사용합니다. 연락처 검색 및 AI 사진 제작은 출시 기능에서 사용할 수 없습니다.

활동 지역과 기기 GPS는 독립적으로 저장됩니다. 지역 직접 선택이나 주소 변환 실패 후에도 유효한 GPS는 유지됩니다. 가입과 친구 연결에는 GPS가 필요하지 않습니다. 현재 매칭의 거리 정책은 서버가 적용합니다.

`Core/`는 요청, 세션, 보호된 초안과 발신함, 비공개 이미지 및 알림 처리를 담당합니다. `Features/`는 실제 서버의 홈, 친구, 매칭, 대화, 모먼트, 약속, 크레딧, 프로필과 설정을 사용합니다. `ReelNotificationService/`에는 Xcode 확장의 설정이 있으며, 기존 알림 Swift 소스는 Xcode 참조로 함께 사용합니다. 기존 화면과 교체 검증 현황은 [기능 이전 표](../docs/V17.4_NATIVE_FEATURE_PARITY.md)에서 확인합니다.

## 시험

```sh
xcodebuild test -project Reel.xcodeproj -scheme Reel -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:ReelTests CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=-
```

시뮬레이터 테스트는 임시 서명으로 앱 전용 Keychain을 사용합니다.

루트에서 `npm run test:native:integration`을 실행하면 선택한 시뮬레이터를 격리된 테스트 Supabase에 연결합니다. 실행 조건과 지원 API는 [루트 개발 안내](../README.md)와 [API 계약](../docs/NATIVE_API_CONTRACT.md)을 참고합니다. [iOS CI](../.github/workflows/ios-app.yml)는 Debug/Release, 알림 확장 포함 여부, 출시 목 격리, 단위 및 UI 시험을 검사합니다.

실제 백엔드 UI 시험은 기존 합성 그룹에서 메시지를 보내고, 별도 인증 계정의 수신과 외부인 차단을 서버에 확인합니다. 앱 종료 후 세션 복원, 로그아웃 상태 유지 및 같은 계정 재로그인도 검사합니다. 전체 4인 여정의 현재 상태는 [출시 인수 기준](../docs/V17.4_FINAL_RELEASE_ACCEPTANCE.md)에서 확인할 수 있습니다.
