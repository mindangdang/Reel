import SwiftUI

@main
struct ReelApp: App {
    @State private var store: AppStore
    @State private var onboarding: OnboardingModel
    #if DEBUG
    private let localRequested: Bool
    @State private var localController: LocalOnboardingController?
    #endif

    init() {
        let store = AppStore()
        #if DEBUG
        localRequested = ProcessInfo.processInfo.arguments.contains("-foundation-local")
        if localRequested {
            // App receives only the loopback public key, never admin credentials.
            let key = ProcessInfo.processInfo.environment["REEL_LOCAL_PUBLIC_KEY"] ?? ""
            let environment = try? FoundationAPIEnvironment(baseURL: URL(string: "http://127.0.0.1:55321")!, publicKey: key)
            _localController = State(initialValue: environment.flatMap { try? LocalOnboardingController(environment: $0) })
            _store = State(initialValue: store)
            _onboarding = State(initialValue: OnboardingModel(service: UnconnectedOnboardingService()))
            return
        }
        _localController = State(initialValue: nil)
        #endif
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
            #if DEBUG
            if localRequested {
                if let localController { LocalOnboardingRoot(controller: localController).tint(.primary) }
                else { ContentUnavailableView("로컬 설정을 확인해 주세요", systemImage: "lock", description: Text("REEL_LOCAL_PUBLIC_KEY가 필요해요.")) }
            } else { standardRoot }
            #else
            standardRoot
            #endif
        }
    }

    private var standardRoot: some View {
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
