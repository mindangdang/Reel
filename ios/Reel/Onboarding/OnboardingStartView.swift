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
    /// 첫 화면이 지금 물들어 있는 색
    @State private var tone = Tone.blue.pale

    var body: some View {
        VStack(spacing: 14) {
            if let inviter = model.inviter {
                InviteHero(inviter: inviter).padding(.horizontal, VibePageMetrics.edge).padding(.top, 16).transition(.opacity)
            } else {
                StartPoster(tone: $tone, isQuiet: sheet != nil || busy != nil).transition(.opacity)
            }

            VStack(spacing: 10) {
                // 유리 버튼 둘은 한 묶음에서 그린다. 서로 녹아 붙지 않을 만큼만 묶는다.
                GlassGroup(spacing: 2) {
                    VStack(spacing: 10) {
                        ForEach(AuthProvider.allCases) { provider in
                            ProviderButton(provider: provider, title: provider.loginTitle, isBusy: busy == provider) {
                                login(provider)
                            }
                        }
                    }
                }
                .disabled(busy != nil)

                Button { sheet = .signup } label: {
                    // 글자는 로그인 버튼에 붙이고, 누르는 자리는 아래로 44pt를 지킨다.
                    (Text(tr("처음이라면") + " ") + Text(tr("회원가입")).bold().underline())
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                        .padding(.top, 10)
                        .frame(minHeight: 44, alignment: .top)
                        .contentShape(Rectangle())
                }
                .buttonStyle(TapStyle())
                .font(.subheadline)
                .padding(.top, -10)
                #if DEBUG || REEL_DEMO
                .contextMenu {
                    if showDemoButtons {
                        Button("시연: 가입 건너뛰기") { store.demoQuickStart() }
                        Button(model.inviter == nil ? "시연: 초대 링크로 들어오기" : "시연: 초대 링크 지우기") {
                            withAnimation(.rState) { model.inviter = model.inviter == nil ? OnboardingInviter(token: "demo", name: "지우") : nil }
                        }
                    }
                }
                #endif

                // 약관 문구는 버튼 묶음에서 살짝 떨어뜨려 아래에 둔다 (2026-12-20 밤 사용자 요청).
                LegalNotice().padding(.top, 8)
            }
            .frame(maxWidth: 480)
            .padding(.horizontal, VibePageMetrics.edge)
            .padding(.bottom, LegalNotice.bottomPadding)
            .rise(1, distance: 60)
        }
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
        .background { Ground(tone: shown, seconds: 1.4).ignoresSafeArea() }
        .foregroundStyle(.white)
        .tint(shown.ink)
        .environment(\.vibe, shown)
        .animation(.smooth(duration: 1.4), value: shown)
        .preferredColorScheme(.dark)
    }

    private var shown: Tone { model.inviter == nil ? tone : .red }

    private func login(_ provider: AuthProvider) {
        Task {
            busy = provider
            defer { busy = nil }
            do {
                if try await model.service.signIn(with: provider) {
                    Haptic.success()
                    #if DEBUG || REEL_DEMO
                    store.demoQuickStart()  // 저장된 프로필을 불러오는 자리. 서버가 붙으면 바꾼다.
                    #endif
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
        OnboardingSheet(word: poster("반가워요"), title: tr("반가워요! 가입부터 해요"), message: tr("만 19세부터 함께할 수 있어요."), hugsBottom: true) {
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
            LegalNotice().padding(.top, 22)
        }
    }
}

private struct NoAccountSheet: View {
    @Environment(\.dismiss) private var dismiss
    let provider: AuthProvider
    let onSignup: () -> Void

    var body: some View {
        OnboardingSheet(word: poster("처음이죠"), title: tr("아직 계정이 없네요"), message: tr("\(provider.label)로 바로 만들거나,\n다른 방법으로 로그인해 주세요."), hugsBottom: true) {
            OnboardingPrimaryButton(title: provider.signupTitle, isWide: true, action: onSignup)
            Button { dismiss() } label: { OnboardingSecondaryLabel(title: tr("다른 방법으로 로그인"), isWide: true) }
                .onboardingSecondaryButton()
            LegalNotice().padding(.top, 22)
        }
    }
}

/// 내용 높이에 맞춰 뜨는 시트. 바탕을 칠하지 않아서 iOS 26에서는 시스템이 유리로 그린다.
struct OnboardingSheet<Actions: View>: View {
    /// 새 느낌의 화면에서만 보이는 큰 글자 한 줄
    var word = ""
    let title: String
    let message: String
    /// 맨 아래가 약관 안내일 때 바닥에 붙인다.
    var hugsBottom = false
    @ViewBuilder var actions: Actions
    @State private var height: CGFloat = 340
    @Environment(\.vibe) private var vibe

    var body: some View {
        VStack(spacing: 24) {
            if vibe != nil, !word.isEmpty { Letters(word: word, axis: .horizontal).frame(height: 118) }
            VStack(spacing: 8) {
                OnboardingTitle(text: title)
                Text(message).font(.callout).foregroundStyle(vibe == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.white))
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
        .modifier(VibeSheet())
    }
}

// MARK: - 약관 (시작 화면의 작은 안내 + 마지막 동의 화면, 2026-12-18 사용자 결정)

/// 요약은 시연용이다. 출시 전에 전문을 연결한다.
enum LegalDocument: String, Identifiable {
    case terms, privacy, location, marketing
    /// 채팅방의 맨 위에서 연다. 읽기만 하고 동의는 받지 않는다.
    case guidelines
    /// 가입할 때 동의를 받는 것
    static let consents: [LegalDocument] = [.terms, .privacy, .location, .marketing]
    static let required: Set<LegalDocument> = [.terms, .privacy, .location]
    var id: String { rawValue }
    var isRequired: Bool { Self.required.contains(self) }
    var title: String {
        switch self {
        case .terms: tr("이용약관")
        case .privacy: tr("개인정보 수집·이용")
        case .location: tr("위치 정보 이용")
        case .marketing: tr("새 소식과 혜택 알림")
        case .guidelines: tr("커뮤니티 가이드라인")
        }
    }
    var summary: String {
        switch self {
        case .terms: tr("만 19세부터 이용할 수 있어요. 본인인증과 얼굴 확인을 마쳐야 매칭을 시작할 수 있어요.")
        case .privacy: tr("생년월일은 나이 확인에, 전화번호는 중복 가입을 막는 데, 얼굴 사진과 소개는 본인 확인과 프로필에 써요. 주소록에서 고른 친구의 번호는 초대를 보내는 데만 써요. 전화번호는 다른 사람에게 보이지 않아요.")
        case .location: tr("가까운 팀을 찾고 약속 장소에 도착했는지 확인할 때 써요. 상대에게는 구 이름만 보여요.")
        case .marketing: tr("새 기능과 이벤트를 알려 드려요. 설정에서 언제든 끌 수 있어요.")
        // 신고하는 까닭(ReportReason)과 같은 내용이다. 한쪽을 바꾸면 함께 바꾼다.
        case .guidelines: tr("서로 존중하며 대화해 주세요.\n불쾌한 말, 거짓 프로필, 위험한 행동, 광고는 안 돼요.\n불편하면 방 정보에서 신고하거나 차단해 주세요.")
        }
    }
}

struct LegalSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.vibe) private var vibe
    let document: LegalDocument
    var body: some View {
        OnboardingSheet(title: document.title, message: document.summary) {
            Text(tr("전체 내용은 출시 전에 여기에 연결돼요."))
                .font(.footnote)
                .foregroundStyle(vibe == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.white))
                .multilineTextAlignment(.center)
                .padding(.bottom, 4)
            OnboardingPrimaryButton(title: tr("확인"), isWide: true) { dismiss() }
        }
    }
}

struct LegalNotice: View {
    @State private var reading: LegalDocument?
    @Environment(\.vibe) private var vibe

    /// 홈 표시줄 바로 위까지 내린다. 홈 버튼이 있는 아이폰은 아래 여백이 없으므로 조금 띄운다.
    @MainActor static var bottomPadding: CGFloat {
        let inset = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first?.safeAreaInsets.bottom ?? 0
        return inset > 0 ? -20 : 6
    }

    private var sentences: some View {
        VStack(spacing: 3) {
            Text(Self.bold(AttributedString(localized: "회원가입 또는 로그인을 진행하면 Reel [이용약관](reel-legal://terms)에 동의하게 됩니다.", table: "Onboarding", bundle: AppLanguage.shared.bundle, locale: AppLanguage.shared.locale)))
            Text(Self.bold(AttributedString(localized: "회원 정보 처리 방식은 [개인정보 처리방침](reel-legal://privacy)을 확인해 주세요.", table: "Onboarding", bundle: AppLanguage.shared.bundle, locale: AppLanguage.shared.locale)))
        }
    }

    /// 링크(이용약관, 개인정보 처리방침)만 굵게. 색은 아래 `tint`의 iOS 파란색이다 (2026-12-20 밤 사용자 요청).
    private static func bold(_ text: AttributedString) -> AttributedString {
        var text = text
        for run in text.runs where run.link != nil {
            text[run.range].font = .caption2.weight(.bold)
        }
        return text
    }

    var body: some View {
        // 문장 하나가 한 줄이다. 화면보다 길 때(긴 언어, 큰 글자)만 줄을 바꾼다.
        ViewThatFits(in: .horizontal) {
            sentences.fixedSize()
            sentences.fixedSize(horizontal: false, vertical: true)
        }
        .font(.caption2)
        .foregroundStyle(vibe == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.white))
        .tint(vibe?.ink ?? ReelBrand.accent)
        .multilineTextAlignment(.center)
        .environment(\.openURL, OpenURLAction { url in
            reading = url.host().flatMap(LegalDocument.init(rawValue:))
            return .handled
        })
        .sheet(item: $reading) { LegalSheet(document: $0) }
    }
}
