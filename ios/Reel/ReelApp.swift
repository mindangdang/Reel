import SwiftUI

@main
struct ReelApp: App {
    @State private var store: AppStore
    @State private var onboarding: OnboardingModel

    init() {
        let store = AppStore()
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-onboarding") { store.phase = .signup }
        // 확인용: `-teamstage 이름`으로 실행하면 가입 뒤 흐름의 그 화면부터 보인다.
        if UserDefaults.standard.string(forKey: "teamstage") != nil { store.phase = .main }
        // 확인용: `-home YES`를 함께 주면 홈(내 팀 목록)부터 보인다. `-teams 3`이면 팀을 그만큼 채워 둔다.
        if UserDefaults.standard.bool(forKey: "home") {
            store.phase = .main
            store.showsHome = true
            store.didSeeCurtain = true
            if store.me.name.isEmpty { store.me.name = "하늘"; store.me.age = 24 }
            store.loadDemoTeams(count: UserDefaults.standard.integer(forKey: "teams"))
        }
        #endif
        let onboarding = OnboardingModel()
        // 가입하다 만 것이 남아 있으면 시작 화면 대신 하던 단계부터 이어서 보여 준다.
        if store.phase == .welcome, onboarding.restoreDraft() { store.phase = .signup }
        _store = State(initialValue: store)
        _onboarding = State(initialValue: onboarding)
    }

    var body: some Scene {
        WindowGroup {
            ZStack {
                switch store.phase {
                case .welcome: OnboardingStartView().transition(.opacity)
                case .signup: OnboardingFlowView().transition(.opacity)
                case .main: MainView().transition(.opacity)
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
