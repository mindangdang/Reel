import SwiftUI

@main
struct ReelApp: App {
    @State private var store: AppStore = {
        let store = AppStore()
        if ProcessInfo.processInfo.arguments.contains("-onboarding") { store.phase = .signup }
        return store
    }()
    @State private var onboarding = OnboardingModel()

    var body: some Scene {
        WindowGroup {
            ZStack {
                switch store.phase {
                case .welcome: OnboardingStartView().transition(.opacity)
                case .signup: OnboardingFlowView().transition(.opacity)
                case .main: FinishedView().transition(.opacity)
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
