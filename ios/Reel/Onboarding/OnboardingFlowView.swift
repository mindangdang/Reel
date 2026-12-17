import SwiftUI

// 전화번호 → 인증번호 → A06 본인인증 → A07 얼굴 → A08 활동지역 → 프로필(이름·성별·소개·관심사) → 친구 → 동의.
// 시스템 NavigationStack이라 왼쪽 끝을 밀면 뒤로 간다.

struct OnboardingFlowView: View {
    @Environment(AppStore.self) private var store
    @Environment(OnboardingModel.self) private var model

    var body: some View {
        @Bindable var model = model
        NavigationStack(path: $model.path) {
            PhoneStepView()
                .navigationDestination(for: OnboardingStep.self) { step in
                    switch step {
                    case .code: CodeStepView()
                    case .identity: IdentityStepView()
                    case .face: FaceStepView()
                    case .region: RegionStepView()
                    case .nickname: NicknameStepView()
                    case .gender: GenderStepView()
                    case .interests: InterestsStepView()
                    case .bio: BioStepView()
                    case .friend: FriendStepView()
                    case .consent: ConsentStepView()
                    }
                }
        }
        .tint(.primary)
        #if DEBUG
        .onAppear { model.jumpForTesting() }
        #endif
    }
}

#if DEBUG
extension OnboardingModel {
    private static var hasJumped = false
    /// 확인용: `-onboarding -step interests`로 실행하면 그 단계까지 채워서 연다. 출시 빌드에는 들어가지 않는다.
    /// 켠 직후 한 번만 건너뛴다. 그 뒤에 새로 가입하면 처음(전화번호)부터 시작한다.
    func jumpForTesting() {
        guard !Self.hasJumped else { return }
        Self.hasJumped = true
        guard path.isEmpty, let name = UserDefaults.standard.string(forKey: "step"),
              let target = OnboardingStep.allCases.first(where: { "\($0)" == name }) else { return }
        phone = "01012345678"
        if target.rawValue > OnboardingStep.identity.rawValue { verifiedAge = 24 }
        if target.rawValue > OnboardingStep.region.rawValue { region = "마포구"; nickname = "하늘" }
        if target.rawValue > OnboardingStep.bio.rawValue { gender = .male; bio = "주말엔 새로 생긴 카페를 찾아다녀요" }
        if target.rawValue > OnboardingStep.interests.rawValue { interests = ["coffee", "run", "show"] }
        path = OnboardingStep.allCases.filter { $0.rawValue <= target.rawValue }
    }
}
#endif

// MARK: - A06 본인인증

private struct IdentityStepView: View {
    @Environment(AppStore.self) private var store
    @Environment(OnboardingModel.self) private var model
    private enum Phase { case ready, checking, failed, underage, verified }
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var phase: Phase = .ready

    var body: some View {
        OnboardingPage(title: title, subtitle: subtitle, progress: OnboardingStep.identity.progress) {
            VStack(spacing: 32) {
                Image(systemName: symbol)
                    .font(.system(size: 92, weight: .medium))
                    .offset(x: showsFacts && phase != .failed ? -10 : 0, y: showsFacts ? 3 : 0)  // 방패가 오른쪽에 붙은 그림이라 눈으로 본 가운데에 맞춘다
                    .foregroundStyle(phase == .verified ? .white : .primary)
                    .contentTransition(.symbolEffect(.replace))
                    .symbolEffect(.pulse, isActive: phase == .checking)
                    .scaleEffect(showsFacts ? 1 : 0.6)  // 글꼴 크기를 바꾸면 그림이 한 번 깜빡여서 배율로 줄인다
                    .frame(width: 132, height: 132)
                    .modifier(BadgeGlass(tint: phase == .verified ? ReelBrand.accent : nil))
                    .accessibilityHidden(true)

                if showsFacts {
                    // 세 칸으로 나란히. 글자를 아주 크게 쓰는 사람에게는 세로로 쌓는다.
                    let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 20)) : AnyLayout(HStackLayout(alignment: .top, spacing: 8))
                    layout {
                        fact("calendar", tr("만 19세 이상"))
                        fact("person.fill", tr("한 사람 한 계정"))
                        fact("eye.fill", tr("나이만 공개"))
                    }
                    .frame(maxWidth: 360)
                    .transition(.opacity)
                }
            }
        } footer: {
            OnboardingPrimaryButton(
                title: buttonTitle,
                showsArrow: phase == .verified,
                isBusy: phase == .checking,
                demo: [("인증 실패", { verify(.failed) }), ("만 19세 미만", { verify(.underage) })]
            ) {
                switch phase {
                case .verified: model.advance(from: .identity)
                case .underage: store.phase = .welcome
                default: verify(.verified)
                }
            }
        }
        .onboardingBackHidden(phase == .checking)
        .onAppear { if model.verifiedAge != nil { phase = .verified } }
    }

    private var showsFacts: Bool { phase != .verified && phase != .underage }

    private var title: String {
        switch phase {
        case .ready, .checking: tr("PASS로 후딱 인증해요!")
        case .failed: tr("인증을 마치지 못했어요")
        case .underage: tr("아직 가입할 수 없어요")
        case .verified: tr("본인인증을 마쳤어요")
        }
    }

    private var subtitle: String {
        switch phase {
        case .ready, .checking: tr("PASS 앱에서 확인한 정보만 받아요.") + "\n" + tr("이름과 전화번호는 보여 주지 않아요.")
        case .failed: tr("PASS 앱에서 인증을 끝낸 뒤 다시 시도해 주세요.")
        case .underage: tr("Reel은 만 19세부터 쓸 수 있어요.\n입력한 정보는 저장하지 않았어요.")
        case .verified: tr("만 \(model.verifiedAge ?? 0)세로 확인했어요.")
        }
    }

    private var symbol: String {
        switch phase {
        case .ready, .checking: "person.badge.shield.checkmark.fill"
        case .failed: "exclamationmark.triangle.fill"
        case .underage: "hand.raised.fill"
        case .verified: "checkmark"
        }
    }

    private var buttonTitle: String {
        switch phase {
        case .ready, .checking: tr("PASS로 인증하기")
        case .failed: tr("다시 인증하기")
        case .underage: tr("처음으로")
        case .verified: tr("계속")
        }
    }

    private func verify(_ result: Phase) {
        guard phase != .checking else { return }
        Task {
            withAnimation(.rState) { phase = .checking }
            try? await Task.sleep(for: .seconds(1.4))
            if result == .verified { model.verifiedAge = 24; Haptic.success() } else { Haptic.warning() }
            withAnimation(.smooth(duration: 0.4)) { phase = result }
        }
    }

    private func fact(_ symbol: String, _ title: String) -> some View {
        VStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.title3.weight(.semibold))
                .foregroundStyle(ReelBrand.accent)
                .frame(width: 52, height: 52)
                .background(ReelBrand.accent.opacity(0.12), in: Circle())
                .accessibilityHidden(true)
            Text(title)
                .font(.subheadline.weight(.semibold))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }

    private struct BadgeGlass: ViewModifier {
        let tint: Color?
        func body(content: Content) -> some View {
            if #available(iOS 26.0, *) {
                content.glassEffect(tint.map { Glass.regular.tint($0) } ?? .regular, in: .circle)
            } else {
                content.background(tint.map(AnyShapeStyle.init) ?? AnyShapeStyle(.ultraThinMaterial), in: Circle())
            }
        }
    }
}

// MARK: - A09 프로필: 이름

private struct NicknameStepView: View {
    @Environment(OnboardingModel.self) private var model
    @FocusState private var isFocused: Bool
    private let limit = 24

    private var isValid: Bool { model.nickname.hasVisibleText }

    var body: some View {
        @Bindable var model = model
        OnboardingPage(
            title: tr("뭐라고 불러 줄까요?"),
            // 끝에 가까워졌을 때만 글자 수를 보여 준다.
            subtitle: tr("상대 팀에게 보이는 이름이에요.") + "\n" + (model.nickname.count >= 18 ? "\(model.nickname.count)/\(limit)" : tr("본명이 아니어도 돼요.")),
            progress: OnboardingStep.nickname.progress
        ) {
            VStack(spacing: 18) {
                OnboardingPhoto(size: 84)
                OnboardingInput(placeholder: tr("닉네임"), text: $model.nickname, isFocused: $isFocused)
                    .textContentType(.nickname)
                    .accessibilityLabel(tr("닉네임"))
                    .autocorrectionDisabled()
                    .submitLabel(.next)
                    .onSubmit(next)
                    .onChange(of: model.nickname) { _, new in
                        if new.count > limit { model.nickname = String(new.prefix(limit)) }
                    }
            }
        } footer: {
            OnboardingPrimaryButton(title: tr("다음"), isReady: isValid, action: next)
        }
        .onboardingFocus($isFocused)
    }

    private func next() {
        guard isValid else { return }
        isFocused = false
        model.advance(from: .nickname)
    }
}

struct OnboardingPhoto: View {
    @Environment(OnboardingModel.self) private var model
    let size: CGFloat

    var body: some View {
        Group {
            if let photo = model.photo {
                Image(uiImage: photo).resizable().scaledToFill()
            } else {
                Image("DefaultProfile").resizable().scaledToFill()
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }
}

// MARK: - A09 프로필: 성별

private struct GenderStepView: View {
    @Environment(OnboardingModel.self) private var model

    var body: some View {
        OnboardingPage(
            title: tr("성별도 살짝 알려 주세요!"),
            subtitle: tr("어울리는 상대 팀을 찾는 데 필요해요."),
            progress: OnboardingStep.gender.progress
        ) {
            GlassGroup {
                VStack(spacing: 12) {
                    ForEach([Gender.female, .male, .other]) { option in
                        let isSelected = model.gender == option
                        Button {
                            Haptic.select()
                            withAnimation(.rState) { model.gender = option }
                        } label: {
                            HStack {
                                Text(tr(String.LocalizationValue(option.label))).font(.headline)
                                Spacer()
                                Image(systemName: "checkmark")
                                    .font(.headline)
                                    .opacity(isSelected ? 1 : 0)
                            }
                            .foregroundStyle(isSelected ? .white : .primary)
                            .padding(.horizontal, 24)
                            .frame(minHeight: 64)
                            .contentShape(Capsule())
                            .onboardingGlass(in: Capsule(), selected: isSelected)
                        }
                        .buttonStyle(TapStyle(scale: 0.97))
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                    }
                }
            }
        } footer: {
            OnboardingPrimaryButton(title: tr("다음"), isReady: model.gender != nil) {
                model.advance(from: .gender)
            }
        }
    }
}

// MARK: - 프로필: 자기소개

private struct BioStepView: View {
    @Environment(OnboardingModel.self) private var model
    @FocusState private var isFocused: Bool
    @State private var showsWarning = false
    private let minimum = 5
    private let limit = 60

    /// 쓰는 중에는 커서와 겹치므로 예시를 아래 안내 글에 보여 준다.
    private var example: String { tr("주말엔 새로 생긴 카페를 찾아다녀요") }
    private var isReady: Bool { model.bio.trimmingCharacters(in: .whitespacesAndNewlines).count >= minimum && model.bio.hasVisibleText }

    var body: some View {
        @Bindable var model = model
        OnboardingPage(
            title: tr("어떤 사람이에요? 궁금해요!"),
            subtitle: showsWarning ? tr("다섯 글자 이상 적어 주세요.") : tr("상대 팀이 사진 다음으로 읽는 글이에요.") + "\n" + (model.bio.isEmpty ? "“\(example)”" : "\(model.bio.count)/\(limit)"),
            isWarning: showsWarning,
            progress: OnboardingStep.bio.progress
        ) {
            TextField("", text: $model.bio, prompt: isFocused ? nil : Text(example).foregroundStyle(Color.primary.opacity(0.24)), axis: .vertical)
                .font(.system(.title2, design: .rounded, weight: .bold))  // 둥근 글꼴 허용: 큰 입력칸 (2026-12-18 사용자 결정)
                .multilineTextAlignment(.center)
                .lineLimit(2...5)
                .tint(ReelBrand.accent)
                .submitLabel(.next)
                .onSubmit(next)
                .focused($isFocused)
                .accessibilityLabel(tr("자기소개"))
                .onChange(of: model.bio) { old, new in
                    showsWarning = false
                    // 세로로 늘어나는 입력칸은 "다음" 키가 줄바꿈으로 들어온다. 여러 줄을 붙여넣은 것이면 띄어쓰기로 잇고 넘어가지 않는다.
                    if new.contains(where: \.isNewline) {
                        let isNextKey = new.filter { !$0.isNewline } == old
                        model.bio = isNextKey ? old : String(new.split(whereSeparator: \.isNewline).joined(separator: " ").prefix(limit))
                        if isNextKey { next() }
                    } else if new.count > limit { model.bio = String(new.prefix(limit)) }
                }
        } footer: {
            OnboardingPrimaryButton(title: tr("다음"), isReady: isReady, onNotReady: { showsWarning = true }, action: next)
        }
        .onboardingFocus($isFocused)
    }

    private func next() {
        guard isReady else { showsWarning = true; return }
        isFocused = false
        model.advance(from: .bio)
    }
}
