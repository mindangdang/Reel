import SwiftUI

// 동의 → 전화번호 → 인증번호 → A06 본인인증 → A07 얼굴 → A08 활동지역 → 프로필(이름·성별·소개·관심사) → 친구 → 선택 정보 → 완성 카드.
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
                    case .phone: PhoneStepView()
                    case .code: CodeStepView()
                    case .birth: BirthStepView()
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
    /// 화면이 나타났다. 그때부터 약속 세 가지가 차례로 떠오른다.
    @State private var factsShown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        OnboardingPage(title: title, subtitle: subtitle, progress: model.progress(.identity)) {
            // 유리로 된 방패 하나를 크게 둔다. 뒤에 깔던 둥근 유리판은 없앴다 (2026-12-20 사용자 요청: 원을 없애고 방패만 유리로).
            // 상태가 바뀌면 방패 안의 그림만 바뀐다 (확인 → 체크, 실패 → 느낌표, 미성년 → 손바닥). 인증을 마치면 방패가 강조색으로 찬다.
            // 처음 화면에서는 그 아래에 약속 세 가지를 나란히 놓는다. 글을 줄줄이 쌓지 않고 한눈에 보이게 (2026-12-18 사용자 요청).
            VStack(spacing: 34) {
                IdentityBadge(symbol: symbol, isVerified: phase == .verified,
                              color: phase == .verified ? .white : showsFacts ? ReelBrand.accent : .primary)

                if showsFacts {
                    // 방패가 자리 잡은 뒤, 약속 세 가지가 왼쪽부터 하나씩 떠오른다.
                    HStack(alignment: .top, spacing: 10) {
                        promise("19.circle.fill", tr("만 19세 이상만"), tr("PASS에 등록된 생년월일로 확인해요."), order: 0)
                        promise("person.crop.circle.badge.checkmark", tr("한 사람 한 계정"), tr("가짜 계정 없이 진짜 사람만 만나요."), order: 1)
                        promise("lock.fill", tr("개인정보 비공개"), tr("이름과 전화번호는 다른 사람에게 보이지 않아요."), order: 2)
                    }
                    .transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity)
        } footer: {
            // PASS는 성별을 여성·남성으로만 알려 준다. 다른 성별로 가입하려는 사람은 전화번호 인증으로 간다.
            // 버튼 바로 위에 둔다: 고르는 자리가 PASS 버튼과 붙어 있어야 "다른 길"로 읽힌다.
            // 인증하는 동안에는 자리는 그대로 두고 흐리게만 한다 (없애면 화면이 출렁인다).
            if showsFacts {
                Button {
                    Haptic.light()
                    model.startPhoneSignup()
                } label: {
                    (Text(tr("여성·남성이 아닌 성별이라면")).foregroundStyle(.secondary)
                        + Text(" ")
                        + Text(tr("전화번호로 인증하기")).bold().underline().foregroundStyle(.primary))
                        .font(.footnote)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 24)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .opacity(phase == .checking ? 0 : 1)
                .disabled(phase == .checking)
                .accessibilityHidden(phase == .checking)
                .accessibilityLabel(tr("전화번호로 인증하기"))
                .accessibilityHint(tr("여성·남성이 아닌 성별로 가입한다면"))
            }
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
            factsShown = true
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
        case .ready, .checking: tr("먼저 본인인증을 할게요")
        case .failed: tr("인증을 마치지 못했어요")
        case .underage: tr("아직 가입할 수 없어요")
        case .verified: tr("본인인증을 마쳤어요")
        }
    }

    private var subtitle: String {
        switch phase {
        case .ready, .checking: tr("PASS 앱에서 한 번만 확인하면 끝나요.")
        case .failed: failure == .notConnected ? OnboardingFailure.notConnected.message : tr("PASS 앱에서 인증을 끝낸 뒤 다시 시도해 주세요.")
        case .underage: tr("Reel은 만 19세부터 쓸 수 있어요.\n만 19세가 되면 다시 만나요.")
        case .verified: tr("만 \(model.verifiedAge ?? 0)세로 확인했어요.")
        }
    }

    private var symbol: String {
        switch phase {
        case .ready, .checking, .verified: "checkmark"
        case .failed: "exclamationmark"
        case .underage: "hand.raised.fill"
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
    /// 약속 하나: 작은 그림 위에 짧은 두 줄. 자세한 설명은 화면 읽기(VoiceOver)로만 읽어 준다.
    private func promise(_ symbol: String, _ title: String, _ detail: String, order: Int) -> some View {
        VStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 26, weight: .semibold))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(ReelBrand.accent)
                .frame(height: 30)
            Text(title)
                .font(.subheadline.weight(.semibold))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .opacity(factsShown ? 1 : 0)
        .offset(y: factsShown || reduceMotion ? 0 : 12)
        .animation(reduceMotion ? nil : .smooth(duration: 0.5).delay(0.4 + 0.09 * Double(order)), value: factsShown)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title + ", " + detail)
    }

}

/// 본인인증 화면의 유리 방패. 가만히 놓여 있지 않고 움직인다 (2026-12-20 밤 사용자 요청).
///   - 나올 때: 방패가 옆으로 돌아선 채 있다가 이쪽으로 돌아서며 나타나고, 이어서 체크가 펜으로 긋듯 그려진다.
///   - 인증을 마쳤을 때: 방패가 제자리에서 한 바퀴 돌면서 강조색으로 차고, 다 돌아서면 체크가 흰색으로 다시 그려진다.
/// 바깥으로 퍼지는 윤곽(파동)은 쓰지 않는다 (사용자 지적: 이상한 파동 말고 방패가 회전하면서 등장해 체크되게).
private struct IdentityBadge: View {
    /// 방패 안의 그림. "checkmark"면 직접 그리는 체크, 아니면 그 이름의 시스템 그림.
    let symbol: String
    let isVerified: Bool
    let color: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false
    /// 체크가 그려진 정도 (0…1)
    @State private var drawn: CGFloat = 0
    /// 세로축으로 돈 각도. 옆으로 돌아선 데서 시작한다.
    @State private var spin = -120.0
    /// 도는 동안 조금 다가왔다가 물러난다.
    @State private var lifts = false

    private let size = CGSize(width: 122, height: 142)

    var body: some View {
        ZStack {
            if symbol == "checkmark" {
                CheckShape()
                    .trim(from: 0, to: drawn)
                    .stroke(color, style: StrokeStyle(lineWidth: 8.5, lineCap: .round, lineJoin: .round))
                    .frame(width: 46, height: 40)
                    .transition(.opacity)
            } else {
                Image(systemName: symbol)
                    .font(.system(size: 50, weight: .bold))
                    .foregroundStyle(color)
                    .transition(.opacity)
            }
        }
        .offset(y: -5)
        .frame(width: size.width, height: size.height)
        .modifier(BadgeGlass(tint: isVerified ? ReelBrand.accent : nil))
        .rotation3DEffect(.degrees(spin), axis: (x: 0, y: 1, z: 0), perspective: 0.3)
        .scaleEffect(shown ? (lifts ? 1.08 : 1) : 0.72)
        .opacity(shown ? 1 : 0)
        .accessibilityHidden(true)
        .onAppear {
            guard !shown else { return }
            if reduceMotion {
                shown = true
                spin = 0
                drawn = 1
                return
            }
            withAnimation(.easeOut(duration: 0.3)) { shown = true }
            withAnimation(.spring(response: 0.8, dampingFraction: 0.82)) { spin = 0 }
            withAnimation(.easeOut(duration: 0.42).delay(0.5)) { drawn = 1 }
        }
        .onChange(of: isVerified) { _, done in
            guard done, !reduceMotion else { return }
            celebrate()
        }
        .onChange(of: symbol) { _, new in
            // 실패했다가 다시 인증하면 체크가 다시 그려져 있어야 한다.
            if new == "checkmark", !isVerified { drawn = 1 }
        }
    }

    private func celebrate() {
        var still = Transaction()
        still.disablesAnimations = true
        withTransaction(still) { drawn = 0 }
        Task { @MainActor in
            // 한 바퀴 돈다. 돌아서 있는 동안 색이 바뀌므로, 다시 이쪽을 볼 때는 이미 파랗다.
            withAnimation(.spring(response: 0.95, dampingFraction: 0.84)) { spin += 360 }
            withAnimation(.easeOut(duration: 0.3)) { lifts = true }
            try? await Task.sleep(for: .seconds(0.34))
            withAnimation(.smooth(duration: 0.55)) { lifts = false }
            try? await Task.sleep(for: .seconds(0.16))
            withAnimation(.easeOut(duration: 0.4)) { drawn = 1 }
        }
    }

    private struct BadgeGlass: ViewModifier {
        let tint: Color?
        func body(content: Content) -> some View {
            if #available(iOS 26.0, *) {
                content.glassEffect(tint.map { Glass.regular.tint($0) } ?? .regular, in: ShieldShape())
            } else {
                content.background(tint.map(AnyShapeStyle.init) ?? AnyShapeStyle(.ultraThinMaterial), in: ShieldShape())
            }
        }
    }
}

/// 체크 표시 한 획: 짧게 내려갔다가 길게 올라간다. 긋는 순서대로 그려지게 선으로 만든다.
struct CheckShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + rect.width * 0.04, y: rect.minY + rect.height * 0.56))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.36, y: rect.minY + rect.height * 0.94))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.96, y: rect.minY + rect.height * 0.06))
        return path
    }
}

/// 방패 모양. 위는 가운데가 살짝 솟은 어깨선이고, 아래로 갈수록 좁아져 한 점으로 모인다. 꺾이는 곳은 모두 둥글다.
struct ShieldShape: Shape {
    func path(in rect: CGRect) -> Path {
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + rect.width * x, y: rect.minY + rect.height * y) }
        var path = Path()
        path.move(to: point(0.5, 0))
        // 오른쪽 어깨
        path.addCurve(to: point(0.92, 0.135), control1: point(0.585, 0.03), control2: point(0.76, 0.115))
        path.addCurve(to: point(1, 0.225), control1: point(0.972, 0.142), control2: point(1, 0.176))
        path.addLine(to: point(1, 0.46))
        // 아래 꼭짓점
        path.addCurve(to: point(0.56, 0.975), control1: point(1, 0.71), control2: point(0.79, 0.88))
        path.addCurve(to: point(0.44, 0.975), control1: point(0.52, 0.992), control2: point(0.48, 0.992))
        path.addCurve(to: point(0, 0.46), control1: point(0.21, 0.88), control2: point(0, 0.71))
        path.addLine(to: point(0, 0.225))
        // 왼쪽 어깨
        path.addCurve(to: point(0.08, 0.135), control1: point(0, 0.176), control2: point(0.028, 0.142))
        path.addCurve(to: point(0.5, 0), control1: point(0.24, 0.115), control2: point(0.415, 0.03))
        path.closeSubpath()
        return path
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
    /// 질문에 답하면 소개를 지어 주는 창 (민준님 저장소 이슈 29의 화면 시안)
    @State private var showsChat = false
    /// 작은 화면(아이폰 SE 등). 자판이 올라오면 자리가 모자라서, 비어 있을 때의 예시 줄을 빼고 아래 단추 자리를 낸다.
    @State private var isCompact = false
    private let minimum = 5
    private let limit = 100

    /// 쓰는 중에는 커서와 겹치므로 예시를 아래 안내 글에 보여 준다.
    private var example: String { tr("주말엔 새로 생긴 카페를 찾아다녀요") }
    private var isReady: Bool { model.bio.trimmingCharacters(in: .whitespacesAndNewlines).count >= minimum && model.bio.hasVisibleText }

    var body: some View {
        @Bindable var model = model
        OnboardingPage(
            title: tr("나를 한 줄로 소개해요"),
            subtitle: showsWarning ? tr("다섯 글자 이상 적어 주세요.") : tr("요즘 빠진 것이나 주말 모습을 적으면 좋아요.") + (model.bio.isEmpty ? (isCompact ? "" : "\n“\(example)”") : "\n\(model.bio.count)/\(limit)"),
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
                    } else if new.count > limit { model.bio = String(new.prefix(limit)) }
                }
        } footer: {
            OnboardingPrimaryButton(title: tr("다음"), isReady: isReady, onNotReady: { showsWarning = true }, action: next)
            // 뭐라고 쓸지 막막한 사람을 위한 길. 이미 적은 사람에게는 보이지 않는다.
            if model.bio.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Button {
                    isFocused = false
                    showsChat = true
                } label: {
                    Text(tr("질문에 답하면서 만들기"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(TapStyle())
                .transition(.opacity)
            }
        }
        .animation(.rState, value: model.bio.isEmpty)
        // 자판 높이와 상관없이 화면 자체의 높이로 판단한다.
        .background {
            Color.clear
                .ignoresSafeArea(.keyboard)
                .onGeometryChange(for: Bool.self) { $0.size.height < 700 } action: { isCompact = $0 }
        }
        .sheet(isPresented: $showsChat) {
            BioChatSheet(limit: limit) { model.bio = $0 }
        }
        .onboardingFocus($isFocused)
    }

    private func next() {
        guard isReady else { showsWarning = true; return }
        isFocused = false
        model.advance(from: .bio)
    }
}
