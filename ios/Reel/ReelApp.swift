import SwiftUI

@main
struct ReelApp: App {
    @UIApplicationDelegateAdaptor(ReelAppDelegate.self) private var appDelegate
    @State private var store: AppStore = {
        let store = AppStore()
        if OnboardingBuild.isDemo && ProcessInfo.processInfo.arguments.contains("-onboarding") { store.phase = .signup }
        return store
    }()
    @State private var onboarding = OnboardingModel()

    var body: some Scene {
        WindowGroup {
            ZStack {
                switch store.phase {
                case .welcome: OnboardingStartView().transition(.opacity)
                case .signup: OnboardingFlowView().transition(.opacity)
                case .main:
                    if let live = onboarding.live { NativeHomeView(service: live).transition(.opacity) }
                    else { FinishedView().transition(.opacity) }
                }
            }
            .animation(.easeInOut(duration: 0.34), value: store.phase)
            // 친구가 보낸 초대 링크로 앱이 열렸을 때 (가입 전일 때만)
            .onOpenURL { onboarding.openInvite($0) }
            .task {
                guard let live = onboarding.live else { return }
                if let push = live.push {
                    appDelegate.tokenHandler = { [weak push] in push?.receivedToken($0) }
                    appDelegate.tapHandler = { [weak push] in push?.receive($0) }
                    if let token = appDelegate.token { push.receivedToken(token) }
                    if let pending = appDelegate.pending { push.receive(pending); appDelegate.clearPending() }
                }
                do {
                    if let state = try await live.restore(), !Task.isCancelled,
                       live.backend?.identity?.account == state.accountId {
                        store.phase = .signup
                        onboarding.applyServerState(state, into: store)
                    }
                } catch {
                    if !Task.isCancelled {
                        #if DEBUG
                        if case .superseded? = error as? ReelBackendError,
                           ProcessInfo.processInfo.arguments.contains("-native-backend-test"),
                           let context = live.backend?.testSupersededContext {
                            store.problem = error.localizedDescription + " [" + context + "]"
                        } else { store.problem = error.localizedDescription }
                        #else
                        store.problem = error.localizedDescription
                        #endif
                    }
                }
            }
            .task {
                guard let live = onboarding.live, let backend = live.backend else { return }
                for await (event, _) in backend.supabase.auth.authStateChanges {
                    if event == .signedOut && backend.identity != nil && backend.supabase.auth.currentSession == nil {
                        do { try await live.signOut() } catch { store.problem = error.localizedDescription }
                        onboarding.begin(with: .apple)
                        onboarding.inviter = nil
                        store.clearSession()
                    }
                }
            }
            .alert(store.problem ?? onboarding.inviteProblem ?? "", isPresented: Binding(
                get: { store.problem != nil || onboarding.inviteProblem != nil },
                set: { if !$0 { store.problem = nil; onboarding.inviteProblem = nil } }
            )) { Button("확인") {} }
            .environment(onboarding)
            .environment(store)
            .tint(.primary)
        }
    }
}

/// 홈 화면이 붙을 자리. 온보딩이 넘겨준 값을 개발 중에 확인한다.
private struct FinishedView: View {
    @Environment(AppStore.self) private var store
    @Environment(OnboardingModel.self) private var onboarding

    var body: some View {
        NavigationStack {
            List {
                LabeledContent("닉네임", value: store.me.name)
                LabeledContent("나이", value: "\(store.me.age)")
                LabeledContent("성별", value: store.me.gender.label)
                LabeledContent("전화번호", value: store.phone)
                LabeledContent("자기소개", value: store.me.bio)
                LabeledContent("관심사", value: store.me.interests.joined(separator: ", "))
                LabeledContent("같은 팀 친구", value: store.inviter?.name ?? "없음")
                LabeledContent("키", value: store.me.height.map { "\($0)cm" } ?? "안 적음")
                LabeledContent("MBTI", value: store.me.mbti ?? "안 적음")
                LabeledContent("술", value: store.me.drinking ?? "안 적음")
                LabeledContent("담배", value: store.me.smoking ?? "안 적음")
                Button("처음으로") {
                    store.inviter = nil
                    store.phase = .welcome
                }
                Button("계정 삭제", role: .destructive) {
                    onboarding.deleteAccount()
                    store.inviter = nil
                    store.phase = .welcome
                }
            }
            .navigationTitle("온보딩 결과")
        }
    }
}
