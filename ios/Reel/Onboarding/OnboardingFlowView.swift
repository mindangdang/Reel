import SwiftUI

// 동의 → PASS → 얼굴 → 지역 → 프로필 → 선택 정보 → 완성 카드 → 친구 초대.
// 시스템 NavigationStack이라 왼쪽 끝을 밀면 뒤로 간다.

struct OnboardingFlowView: View {
    @Environment(AppStore.self) private var store
    @Environment(OnboardingModel.self) private var model

    var body: some View {
        @Bindable var model = model
        NavigationStack(path: $model.path) {
            ConsentStepView()
                .navigationDestination(for: OnboardingStep.self) { step in
                    switch step {
                    #if DEBUG || REEL_DEMO
                    case .phone: PhoneStepView()
                    case .code: CodeStepView()
                    case .birth: BirthStepView()
                    #endif
                    case .identity: IdentityStepView()
                    case .face: FaceStepView()
                    case .region: RegionStepView()
                    case .nickname: NicknameStepView()
                    case .gender: GenderStepView()
                    case .interests: InterestsStepView()
                    case .bio: BioStepView()
                    case .friend: FriendStepView()
                    case .extras: ExtrasStepView()
                    case .done: DoneStepView()
                    }
                }
        }
        .tint(.primary)
        #if DEBUG || REEL_DEMO
        .onAppear { model.jumpForTesting() }
        #endif
    }
}

// MARK: - A06 본인인증

private struct IdentityStepView: View {
    @Environment(AppStore.self) private var store
    @Environment(OnboardingModel.self) private var model
    private enum Phase { case ready, checking, failed, underage, verified }
    @State private var phase: Phase = .ready
    @State private var failure: OnboardingFailure?

    var body: some View {
        OnboardingPage(title: title, subtitle: subtitle, progress: model.progress(.identity)) {
            if showsFacts {
                // 처음 화면: 확인하면 무엇이 달라지는지 세 마디. 제목처럼 모두 가운데에 맞춘다 (2026-12-18 사용자 요청).
                VStack(spacing: 28) {
                    VStack(spacing: 22) {
                        promise("19.circle.fill", tr("만 19세 이상만 들어와요"), tr("PASS에 등록된 생년월일로 확인해요."))
                        promise("person.crop.circle.badge.checkmark", tr("한 사람에 계정 하나"), tr("가짜 계정 없이 진짜 사람만 만나요."))
                        promise("eye.slash.fill", tr("이름과 번호는 보이지 않아요"), tr("상대에게는 나이만 보여요."))
                    }
                    // PASS는 성별을 여성·남성으로만 알려 준다. 다른 성별로 가입하려는 사람은 전화번호 인증으로 간다.
                    // 인증하는 동안에는 자리는 그대로 두고 흐리게만 한다 (없애면 위 글이 출렁인다).
                    #if DEBUG || REEL_DEMO
                    if model.demoPhoneService != nil {
                        Button {
                            Haptic.light()
                            model.startPhoneSignup()
                        } label: {
                            (Text(tr("여성·남성이 아닌 성별로 가입한다면") + "\n").foregroundStyle(.secondary)
                                + Text(tr("전화번호로 인증하기")).bold().underline().foregroundStyle(.primary))
                                .font(.subheadline)
                                .multilineTextAlignment(.center)
                                .lineSpacing(3)
                                .frame(minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(tr("전화번호로 인증하기"))
                        .accessibilityHint(tr("여성·남성이 아닌 성별로 가입한다면"))
                        .opacity(phase == .checking ? 0 : 1)
                        .disabled(phase == .checking)
                        .accessibilityHidden(phase == .checking)
                    }
                    #endif
                }
                .frame(maxWidth: .infinity)
                .transition(.opacity)
            } else {
                Image(systemName: symbol)
                    .font(.system(size: 62, weight: .medium))
                    .foregroundStyle(phase == .verified ? .white : .primary)
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 132, height: 132)
                    .modifier(BadgeGlass(tint: phase == .verified ? ReelBrand.accent : nil))
                    .accessibilityHidden(true)
                    .transition(.scale(scale: 0.9).combined(with: .opacity))
            }
        } footer: {
            OnboardingPrimaryButton(
                title: buttonTitle,
                showsArrow: phase == .verified,
                isBusy: phase == .checking,
                demo: phase == .underage
                    ? model.demoClearUnderage { withAnimation(.rState) { phase = .ready } }
                    : model.demoChoices([("인증 실패", .failed), ("만 19세 미만", .underage)]) { verify() }
            ) {
                switch phase {
                case .verified: model.advance(from: .identity)
                case .underage: store.phase = .welcome
                default: verify()
                }
            }
        }
        .onboardingBackHidden(phase == .checking)
        .onAppear {
            // PASS에서 미성년으로 나온 기록이 있으면 처음으로 돌아갔다 와도 그대로 막는다.
            if model.isUnderageByPass {
                phase = .underage
            } else if model.verifiedAge != nil, !model.ageIsSelfReported {
                phase = .verified
            }
        }
    }

    private var showsFacts: Bool { phase != .verified && phase != .underage }

    private var title: String {
        switch phase {
        case .ready, .checking: tr("Reel은 확인된 사람만 만나요")
        case .failed: tr("인증을 마치지 못했어요")
        case .underage: tr("아직 가입할 수 없어요")
        case .verified: tr("본인인증을 마쳤어요")
        }
    }

    private var subtitle: String {
        switch phase {
        case .ready, .checking: ""
        case .failed: failure == .notConnected ? OnboardingFailure.notConnected.message : tr("PASS 앱에서 인증을 끝낸 뒤 다시 시도해 주세요.")
        case .underage: tr("Reel은 만 19세부터 쓸 수 있어요.\n만 19세가 되면 다시 만나요.")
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

    private func verify() {
        guard phase != .checking else { return }
        Task {
            withAnimation(.rState) { phase = .checking }
            var result = Phase.verified
            do {
                model.applyPass(try await model.service.verifyIdentity())
                Haptic.success()
            } catch {
                failure = error.onboardingFailure
                result = failure == .underage ? .underage : .failed
                if failure == .underage { model.recordUnderage() }
                Haptic.warning()
            }
            withAnimation(.smooth(duration: 0.4)) { phase = result }
        }
    }

    /// 가운데 정렬: 작은 그림과 굵은 한 줄이 나란히, 그 아래 옅은 설명 한 줄. 선이나 상자는 쓰지 않는다.
    private func promise(_ symbol: String, _ title: String, _ detail: String) -> some View {
        VStack(spacing: 4) {
            HStack(spacing: 7) {
                Image(systemName: symbol)
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(ReelBrand.accent)
                    .accessibilityHidden(true)
                Text(title)
            }
            .font(.headline)
            Text(detail).font(.subheadline).foregroundStyle(.secondary)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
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

    private var isValid: Bool { ProfileText.valid(model.nickname, range: 1...limit) }

    var body: some View {
        @Bindable var model = model
        OnboardingPage(
            title: tr("어떤 이름으로 불러 드릴까요?"),
            // 끝에 가까워졌을 때만 글자 수를 보여 준다.
            subtitle: tr("상대 팀에게 보이는 이름이에요.") + "\n" + (model.nickname.count >= 18 ? "\(model.nickname.count)/\(limit)" : tr("별명도 좋으니 편하게 적어 주세요.")),
            progress: model.progress(.nickname)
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
            title: tr("성별을 골라 주시겠어요?"),
            subtitle: tr("한번 정하면 나중에 바꿀 수 없어요."),
            progress: model.progress(.gender)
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
    private let limit = 100

    /// 쓰는 중에는 커서와 겹치므로 예시를 아래 안내 글에 보여 준다.
    private var example: String { tr("주말엔 새로 생긴 카페를 찾아다녀요") }
    private var isReady: Bool { ProfileText.valid(model.bio, range: minimum...limit) }

    var body: some View {
        @Bindable var model = model
        OnboardingPage(
            title: tr("나를 한 줄로 소개해요"),
            subtitle: showsWarning ? tr("다섯 글자 이상 적어 주세요.") : tr("요즘 빠진 것이나 주말 모습을 적으면 좋아요.") + "\n" + (model.bio.isEmpty ? "“\(example)”" : "\(ProfileText.normalized(model.bio).unicodeScalars.count)/\(limit)"),
            isWarning: showsWarning,
            progress: model.progress(.bio)
        ) {
            TextField("", text: $model.bio, prompt: isFocused ? nil : Text(example).foregroundStyle(Color.primary.opacity(0.24)), axis: .vertical)
                .font(.system(.title2, design: .rounded, weight: .bold))  // 둥근 글꼴 허용: 큰 입력칸 (2026-12-18 사용자 결정)
                .multilineTextAlignment(.center)
                .lineLimit(2...7)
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
                    } else if ProfileText.normalized(new).unicodeScalars.count > limit { model.bio = old }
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
