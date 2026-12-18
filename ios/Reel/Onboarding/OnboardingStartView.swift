import SwiftUI

// A01 시작 화면 + A02 로그인 + A03 가입 수단. 둘러보기(A04)는 뺐다 (2026-12-18 사용자 결정).
// 한 글자씩 써지는 문구는 ReelLogoHero.swift에 있다.

struct OnboardingStartView: View {
    @Environment(AppStore.self) private var store
    @Environment(OnboardingModel.self) private var model
    @AppStorage("reel.showDemoButtons") private var showDemoButtons = true

    private enum SheetKind: Identifiable {
        case signup, noAccount(AuthProvider)
        var id: String {
            switch self { case .signup: "signup"; case .noAccount(let provider): provider.rawValue }
        }
    }

    @State private var sheet: SheetKind?
    @State private var busy: AuthProvider?
    @State private var signingUp: AuthProvider?
    @State private var problem: String?

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            if model.live?.incomingState == "valid" {
                OnboardingTitle(text: "친구가 초대했어요").padding()
            } else if let inviter = model.inviter {
                InviteHero(inviter: inviter).transition(.opacity)
            } else {
                ReelLogoHero(showsLogo: false, isQuiet: sheet != nil || busy != nil)
            }
            Spacer(minLength: 0)

            VStack(spacing: 10) {
                ForEach(AuthProvider.allCases) { provider in
                    ProviderButton(provider: provider, title: provider.loginTitle, isBusy: busy == provider) {
                        login(provider)
                    }
                }
                .disabled(busy != nil)

                Button { sheet = .signup } label: {
                    // 글자는 로그인 버튼에 붙이고, 누르는 자리는 아래로 44pt를 지킨다.
                    (Text(tr("처음이라면") + " ").foregroundStyle(.secondary) + Text(tr("회원가입")).bold())
                        .padding(.top, 10)
                        .frame(minHeight: 44, alignment: .top)
                        .contentShape(Rectangle())
                }
                .buttonStyle(TapStyle())
                .font(.subheadline)
                .padding(.top, -10)
                #if DEBUG || REEL_DEMO
                .contextMenu {
                    if showDemoButtons && model.live == nil {
                        Button("시연: 가입 건너뛰기") { store.demoQuickStart() }
                        Button(model.inviter == nil ? "시연: 초대 링크로 들어오기" : "시연: 초대 링크 지우기") {
                            withAnimation(.rState) { model.inviter = model.inviter == nil ? OnboardingInviter(token: "demo", name: "지우") : nil }
                        }
                    }
                }
                #endif

                LegalNotice()
            }
            .frame(maxWidth: 480)
            .padding(.horizontal, 20)
            .padding(.bottom, LegalNotice.bottomPadding)
            // 시트가 떠 있을 때 흰 버튼이 유리 시트에 비치지 않게 잠깐 숨긴다.
            .opacity(sheet == nil ? 1 : 0)
            .animation(.rState, value: sheet == nil)
        }
        .background(ReelBrand.background.ignoresSafeArea())
        #if DEBUG || REEL_DEMO
        .onAppear { model.jumpForTesting() }
        #endif
        .alert(problem ?? "", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button(tr("확인")) {}
        }
        // 시트가 다 닫힌 뒤에 넘어간다. 닫히는 중에 바꾸면 다음 화면 위쪽 막대의 유리가 그려지지 않는다 (iOS 26.0).
        .sheet(item: $sheet, onDismiss: {
            guard let provider = signingUp else { return }
            signingUp = nil
            model.begin(with: provider)
            store.phase = .signup
            if let state = model.live?.progress { model.applyServerState(state, into: store) }
        }) { kind in
            switch kind {
            case .signup:
                SignupSheet(onPick: startSignup, onFail: { failure in
                    sheet = nil
                    problem = failure.message
                })
            case .noAccount(let provider):
                NoAccountSheet(provider: provider, onSignup: { startSignup(provider) })
            }
        }
    }

    private func login(_ provider: AuthProvider) {
        Task {
            busy = provider
            defer { busy = nil }
            do {
                if try await model.service.signIn(with: provider) {
                    Haptic.success()
                    if let state = model.live?.progress {
                        if !state.consented { store.phase = .signup }
                        model.applyServerState(state, into: store)
                    } else { store.demoQuickStart() }
                } else {
                    sheet = .noAccount(provider)
                }
            } catch {
                Haptic.warning()
                problem = error.onboardingFailure.message
            }
        }
    }

    private func startSignup(_ provider: AuthProvider) {
        do { try model.live?.rememberRegistration() }
        catch { problem = error.localizedDescription; sheet = nil; return }
        signingUp = provider
        sheet = nil
    }
}

// MARK: - 시트 (A03, A02의 "계정 없음")

private struct SignupSheet: View {
    @Environment(OnboardingModel.self) private var model
    let onPick: (AuthProvider) -> Void
    let onFail: (OnboardingFailure) -> Void
    @State private var busy: AuthProvider?

    var body: some View {
        OnboardingSheet(title: tr("반가워요! 가입부터 해요"), message: tr("만 19세부터 함께할 수 있어요."), hugsBottom: true) {
            ForEach(AuthProvider.allCases) { provider in
                ProviderButton(provider: provider, title: provider.signupTitle, isBusy: busy == provider) {
                    Task {
                        busy = provider
                        do {
                            _ = try await model.service.signIn(with: provider)
                            onPick(provider)
                        } catch {
                            busy = nil
                            Haptic.warning()
                            onFail(error.onboardingFailure)
                        }
                    }
                }
            }
            .disabled(busy != nil)
            LegalNotice().padding(.top, 14)
        }
    }
}

private struct NoAccountSheet: View {
    @Environment(\.dismiss) private var dismiss
    let provider: AuthProvider
    let onSignup: () -> Void

    var body: some View {
        OnboardingSheet(title: tr("아직 계정이 없네요"), message: tr("\(provider.label)로 바로 만들거나,\n다른 방법으로 로그인해 주세요."), hugsBottom: true) {
            OnboardingPrimaryButton(title: provider.signupTitle, isWide: true, action: onSignup)
            Button { dismiss() } label: { OnboardingSecondaryLabel(title: tr("다른 방법으로 로그인"), isWide: true) }
                .onboardingSecondaryButton()
            LegalNotice().padding(.top, 14)
        }
    }
}

/// 내용 높이에 맞춰 뜨는 시트. 바탕을 칠하지 않아서 iOS 26에서는 시스템이 유리로 그린다.
struct OnboardingSheet<Actions: View>: View {
    let title: String
    let message: String
    /// 맨 아래가 약관 안내일 때 바닥에 붙인다.
    var hugsBottom = false
    @ViewBuilder var actions: Actions
    @State private var height: CGFloat = 340

    var body: some View {
        VStack(spacing: 24) {
            VStack(spacing: 8) {
                OnboardingTitle(text: title)
                Text(message).font(.callout).foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.center)
            VStack(spacing: 10) { actions }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 24)
        .padding(.top, 38)
        .padding(.bottom, hugsBottom ? LegalNotice.bottomPadding : 12)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        .presentationDetents([.height(height)])
        .presentationDragIndicator(.visible)
    }
}

// MARK: - 약관 (시작 화면의 작은 안내 + 마지막 동의 화면, 2026-12-18 사용자 결정)

/// 요약은 시연용이다. 출시 전에 전문을 연결한다.
enum LegalDocument: String, CaseIterable, Identifiable {
    case terms, privacy, location, marketing
    static let required: Set<LegalDocument> = [.terms, .privacy, .location]
    var id: String { rawValue }
    var isRequired: Bool { Self.required.contains(self) }
    var title: String {
        switch self {
        case .terms: tr("이용약관")
        case .privacy: tr("개인정보 수집·이용")
        case .location: tr("위치 정보 이용")
        case .marketing: tr("새 소식과 혜택 알림")
        }
    }
    var summary: String {
        switch self {
        case .terms: tr("만 19세부터 이용할 수 있어요. 본인인증과 얼굴 확인을 마쳐야 매칭을 시작할 수 있어요.")
        case .privacy: tr("생년월일은 나이 확인에, 전화번호는 중복 가입을 막는 데, 얼굴 사진과 소개는 본인 확인과 프로필에 써요. 주소록에서 고른 친구의 번호는 초대를 보내는 데만 써요. 전화번호는 다른 사람에게 보이지 않아요.")
        case .location: tr("가까운 팀을 찾고 약속 장소에 도착했는지 확인할 때 써요. 상대에게는 구 이름만 보여요.")
        case .marketing: tr("새 기능과 이벤트를 알려 드려요. 설정에서 언제든 끌 수 있어요.")
        }
    }
}

struct LegalSheet: View {
    @Environment(\.dismiss) private var dismiss
    let document: LegalDocument
    @Environment(OnboardingModel.self) private var model
    private var link: URL? {
        let state = model.live?.progress
        let url = document == .terms ? state?.termsUrl : state?.privacyUrl
        return url?.scheme == "https" ? url : nil
    }
    var body: some View {
        OnboardingSheet(title: document.title, message: document.summary) {
            if let link { Link("전문 보기", destination: link) }
            else { Text("현재 약관의 전문을 불러올 수 없어요.").foregroundStyle(.secondary) }
            OnboardingPrimaryButton(title: tr("확인"), isWide: true) { dismiss() }
        }
    }
}

struct LegalNotice: View {
    @State private var reading: LegalDocument?

    /// 홈 표시줄 바로 위까지 내린다. 홈 버튼이 있는 아이폰은 아래 여백이 없으므로 조금 띄운다.
    @MainActor static var bottomPadding: CGFloat {
        let inset = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first?.safeAreaInsets.bottom ?? 0
        return inset > 0 ? -12 : 14
    }

    private var sentences: some View {
        VStack(spacing: 3) {
            Text(AttributedString(localized: "회원가입 또는 로그인을 진행하면 Reel [이용약관](reel-legal://terms)에 동의하게 됩니다.", table: "Onboarding"))
            Text(AttributedString(localized: "회원 정보 처리 방식은 [개인정보 처리방침](reel-legal://privacy)을 확인해 주세요.", table: "Onboarding"))
        }
    }

    var body: some View {
        // 문장 하나가 한 줄이다. 화면보다 길 때(긴 언어, 큰 글자)만 줄을 바꾼다.
        ViewThatFits(in: .horizontal) {
            sentences.fixedSize()
            sentences.fixedSize(horizontal: false, vertical: true)
        }
        .font(.caption2)
        .foregroundStyle(.secondary)
        .tint(.primary)
        .multilineTextAlignment(.center)
        .environment(\.openURL, OpenURLAction { url in
            reading = url.host().flatMap(LegalDocument.init(rawValue:))
            return .handled
        })
        .sheet(item: $reading) { LegalSheet(document: $0) }
    }
}
