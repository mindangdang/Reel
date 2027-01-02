import SwiftUI

@main
struct ReelApp: App {
    @State private var controller: ServerOnboardingController?
    #if DEBUG
    private let localRequested: Bool
    #endif

    init() {
        #if DEBUG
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
        let controller = localRequested ? environment.flatMap { try? ServerOnboardingController(environment: $0) } : nil
        // Store only a validated public/anon key, never credentials or JWT.
        if controller != nil { defaults.set(key, forKey: configurationKey) }
        _controller = State(initialValue: controller)
        #elseif !REEL_DEMO
        let info = Bundle.main.infoDictionary ?? [:]
        let url = URL(string: info["REEL_API_URL"] as? String ?? "")
        let key = info["REEL_PUBLIC_KEY"] as? String ?? ""
        let environment = url.flatMap { url -> FoundationAPIEnvironment? in
            guard url.scheme == "https", url.host != "127.0.0.1", url.host != "localhost",
                  !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            return try? FoundationAPIEnvironment(baseURL: url, publicKey: key)
        }
        _controller = State(initialValue: environment.flatMap { try? ServerOnboardingController(environment: $0) })
        #endif
    }

    var body: some Scene {
        WindowGroup {
            #if DEBUG
            if UserDefaults.standard.string(forKey: "servercheck") != nil {
                ServerScreenCheck().tint(.primary).onAppear { SmallScreen.applyIfAsked() }
            } else if localRequested {
                if let controller { ServerOnboardingRoot(controller: controller).tint(.primary) }
                else { ContentUnavailableView("로컬 설정을 확인해 주세요", systemImage: "lock", description: Text("REEL_LOCAL_PUBLIC_KEY가 필요해요.")) }
            } else { StandardReelRoot() }
            #elseif REEL_DEMO
            StandardReelRoot()
            #else
            if let controller {
                ServerOnboardingRoot(controller: controller).tint(.primary)
            } else {
                ContentUnavailableView("서비스 연결을 준비하고 있어요", systemImage: "lock",
                                       description: Text("서버 설정이 필요해요."))
            }
            #endif
        }
    }
}

#if DEBUG || REEL_DEMO
private struct StandardReelRoot: View {
    @State private var store: AppStore
    @State private var onboarding: OnboardingModel

    init() {
        let store = AppStore()
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-onboarding") { store.phase = .signup }
        // 확인용: `-teamstage 이름`으로 실행하면 가입 뒤 흐름의 그 화면부터 보인다.
        if UserDefaults.standard.string(forKey: "teamstage") != nil { store.phase = .main }
        // 확인용: `-home YES`는 가입을 마친 사람의 메인부터 보인다. `-teams 3`이면 팀을 그만큼 채워 둔다.
        if UserDefaults.standard.bool(forKey: "home") {
            store.phase = .main
            // `-teamcurtain YES`를 함께 쓰면 시작 로고부터 나온다.
            store.didSeeCurtain = !UserDefaults.standard.bool(forKey: "teamcurtain")
            if store.me.name.isEmpty { store.me.name = UserDefaults.standard.string(forKey: "nickname") ?? demo("하늘"); store.me.age = 24 }
            store.loadDemoTeams(count: UserDefaults.standard.integer(forKey: "teams"))
            // `-endings YES`: 끝난 초대·팀과 기다리는 자리, 그 알림들을 더한다.
            if UserDefaults.standard.bool(forKey: "endings") { store.loadDemoEndings() }
            // `-homestates YES`: 팀 자리가 가질 수 있는 상태를 모두 늘어놓는다. `-homepage N`: N번째 자리(0부터)를 보던 것으로 연다.
            if UserDefaults.standard.bool(forKey: "homestates") { store.loadDemoStates() }
            if UserDefaults.standard.object(forKey: "homepage") == nil { store.openFirstTeam() } else { store.active = UserDefaults.standard.integer(forKey: "homepage") }
            // `-me YES`: 내 정보를 연 채로, `-explore YES`: 둘러보기를 연 채로 시작한다.
            store.showsMe = UserDefaults.standard.bool(forKey: "me")
            if UserDefaults.standard.bool(forKey: "explore") { store.isExploring = true }
        }
        // 확인용: `-tutorial YES`는 가입 뒤의 사용법 안내부터 보인다. `-tutorialpage 2`면 마지막 장부터다.
        if UserDefaults.standard.bool(forKey: "tutorial") { (store.phase, store.showsGuide) = (.main, true) }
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

    private var firstGuide: GuideView.Step {
        #if DEBUG
        return GuideView.Step(rawValue: UserDefaults.standard.integer(forKey: "tutorialpage")) ?? .team
        #else
        return .team
        #endif
    }

    var body: some View {
        ZStack {
            switch store.phase {
            case .welcome: OnboardingStartView().transition(.opacity)
            case .signup: OnboardingFlowView().transition(.opacity)
            case .main:
                if store.showsGuide {
                    GuideView(first: firstGuide) { store.showsGuide = false }.transition(.opacity)
                } else {
                    MainView(showsCurtain: !store.didSeeCurtain).transition(.opacity)
                }
            }
        }
        .animation(.easeInOut(duration: 0.34), value: store.phase)
        .animation(.easeInOut(duration: 0.34), value: store.showsGuide)
        // 친구가 보낸 초대 링크로 앱이 열렸을 때 (가입 전일 때만)
        .onOpenURL { if store.phase == .welcome { onboarding.openInvite($0) } }
        .environment(onboarding)
        .environment(store)
        .environment(\.locale, AppLanguage.shared.locale)
        .tint(.primary)
        #if DEBUG
        .task { await ScreenSnapshot.saveIfAsked() }
        .onAppear { SmallScreen.applyIfAsked() }
        #endif
    }
}

#endif

#if DEBUG
/// 확인용: `-canvas 375x667`로 실행하면 앱 창을 그 크기로 줄인다. 작은 아이폰(SE)에서의 모습을 큰 시뮬레이터 하나로 볼 때 쓴다.
/// 안전 영역도 SE에 맞춘다: 위는 상태 막대 20pt, 아래는 없음.
@MainActor
private enum SmallScreen {
    static func applyIfAsked() {
        let size = (UserDefaults.standard.string(forKey: "canvas") ?? "").split(separator: "x").compactMap { Double($0) }
        guard size.count == 2 else { return }
        Task {
            try? await Task.sleep(for: .milliseconds(50))
            guard let window = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.windows.first }).first else { return }
            let insets = window.safeAreaInsets
            window.frame = CGRect(x: (window.screen.bounds.width - size[0]) / 2, y: insets.top, width: size[0], height: size[1])
            window.rootViewController?.additionalSafeAreaInsets = UIEdgeInsets(top: 20 - insets.top, left: 0, bottom: -insets.bottom, right: 0)
        }
    }
}

/// 확인용: `-snapshot 8`로 실행하면 8초 뒤의 화면을 앱의 Documents/screen.png에 저장한다.
/// 시뮬레이터에 없는 iOS가 깔린 실제 아이폰에서 유리가 어떻게 그려지는지 볼 때 쓴다(자판은 다른 창이라 찍히지 않는다).
@MainActor
private enum ScreenSnapshot {
    static func saveIfAsked() async {
        let delay = UserDefaults.standard.double(forKey: "snapshot")
        guard delay > 0 else { return }
        try? await Task.sleep(for: .seconds(delay))
        guard let window = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first else { return }
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in window.drawHierarchy(in: window.bounds, afterScreenUpdates: false) }
        try? image.pngData()?.write(to: URL.documentsDirectory.appending(path: "screen.png"))
    }
}
#endif
