import SwiftUI

@main
struct ReelApp: App {
    #if DEBUG
    private let localRequested: Bool
    @State private var localController: LocalOnboardingController?

    init() {
        let args = ProcessInfo.processInfo.arguments
        let defaults = UserDefaults.standard
        let modeKey = "reel.foundation.local.enabled"
        let configurationKey = "reel.foundation.local.publicKey"
        // Debug-only explicit mode selection. Keep it over process death so
        // tapping the app icon cannot accidentally fall back to Demo.
        // Sign out of the local account before explicitly returning to Demo.
        if args.contains("-foundation-demo"), !args.contains("-foundation-local") {
            defaults.removeObject(forKey: modeKey)
            defaults.removeObject(forKey: configurationKey)
        }
        if args.contains("-foundation-local") { defaults.set(true, forKey: modeKey) }
        localRequested = defaults.bool(forKey: modeKey)
        let key = ProcessInfo.processInfo.environment["REEL_LOCAL_PUBLIC_KEY"] ??
            defaults.string(forKey: configurationKey) ?? ""
        let environment = try? FoundationAPIEnvironment(baseURL: URL(string: "http://127.0.0.1:55321")!, publicKey: key)
        let controller = localRequested ? environment.flatMap { try? LocalOnboardingController(environment: $0) } : nil
        // Store only a validated public/anon key, never credentials or JWT.
        if controller != nil { defaults.set(key, forKey: configurationKey) }
        _localController = State(initialValue: controller)
    }
    #endif

    var body: some Scene {
        WindowGroup {
            #if DEBUG
            if localRequested {
                if let localController { LocalOnboardingRoot(controller: localController).tint(.primary) }
                else { ContentUnavailableView("로컬 설정을 확인해 주세요", systemImage: "lock", description: Text("REEL_LOCAL_PUBLIC_KEY가 필요해요.")) }
            } else { StandardReelRoot() }
            #else
            StandardReelRoot()
            #endif
        }
    }
}

// Only the original Demo/Release path constructs an AppStore and reads a
// legacy onboarding draft. The real foundation route never creates this view.
private struct StandardReelRoot: View {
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
        // Demo draft can contain synthetic verification results. Release
        // must not project those flags, even over an existing Debug install.
        #if DEBUG || REEL_DEMO
        if store.phase == .welcome, onboarding.restoreDraft() { store.phase = .signup }
        #endif
        _store = State(initialValue: store)
        _onboarding = State(initialValue: onboarding)
    }

    var body: some View {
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
