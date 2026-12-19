import SwiftUI

@main
struct ReelApp: App {
    @State private var store: AppStore = {
        let store = AppStore()
        if ProcessInfo.processInfo.arguments.contains("-onboarding") { store.phase = .signup }
        #if DEBUG
        // 확인용: `-teamstage 이름`으로 실행하면 가입 뒤 흐름의 그 화면부터 보인다.
        if UserDefaults.standard.string(forKey: "teamstage") != nil { store.phase = .main }
        #endif
        return store
    }()
    @State private var onboarding = OnboardingModel()

    var body: some Scene {
        WindowGroup {
            ZStack {
                switch store.phase {
                case .welcome: OnboardingStartView().transition(.opacity)
                case .signup: OnboardingFlowView().transition(.opacity)
                case .main: TeamFlowView().transition(.opacity)
                }
            }
            .animation(.easeInOut(duration: 0.34), value: store.phase)
            // 친구가 보낸 초대 링크로 앱이 열렸을 때 (가입 전일 때만)
            .onOpenURL { if store.phase == .welcome { onboarding.openInvite($0) } }
            .environment(onboarding)
            .environment(store)
            .tint(.primary)
        }
    }
}
