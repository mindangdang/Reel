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
    /// 이 화면에서 방금 인증을 마쳤다. 이미 마친 채로 다시 들어온 경우에는 축하 동작을 하지 않는다.
    @State private var celebrates = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        OnboardingPage(title: title, subtitle: subtitle, progress: model.progress(.identity)) {
            // 유리로 된 방패 하나를 크게 둔다. 뒤에 깔던 둥근 유리판은 없앴다 (2026-12-20 사용자 요청: 원을 없애고 방패만 유리로).
            // 상태가 바뀌면 방패 안의 그림만 바뀐다 (확인 → 체크, 실패 → 느낌표, 미성년 → 손바닥). 인증을 마치면 방패가 강조색으로 찬다.
            // 처음 화면에서는 그 아래에 약속 세 가지를 나란히 놓는다. 글을 줄줄이 쌓지 않고 한눈에 보이게 (2026-12-18 사용자 요청).
            VStack(spacing: 34) {
                IdentityBadge(symbol: symbol, isVerified: phase == .verified, celebrates: celebrates,
                              color: phase == .underage ? .primary : ReelBrand.accent)

                if showsFacts {
                    // 방패가 자리 잡은 뒤, 약속 세 가지가 왼쪽부터 하나씩 떠오른다.
                    // 인증을 마치면 이 줄은 그대로 두고 그림만 왼쪽부터 체크로 바뀐다: 세 가지가 다 확인됐다는 뜻이고, 화면이 출렁이지 않는다.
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
                // 인증하는 동안과 마친 뒤에는 자리는 그대로 두고 감춘다(없애면 아래 단추 묶음 높이가 바뀌어 화면이 출렁인다).
                .opacity(phase == .checking || phase == .verified ? 0 : 1)
                .animation(.smooth(duration: 0.3), value: phase)
                .disabled(phase == .checking || phase == .verified)
                .accessibilityHidden(phase == .checking || phase == .verified)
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
            // 이미 정해진 상태는 움직임 없이 바로 보인다(안내 링크가 잠깐 보였다 사라지거나 방패가 다시 축하하지 않게).
            var still = Transaction()
            still.disablesAnimations = true
            withTransaction(still) {
                if model.isUnderageByPass {
                    phase = .underage
                } else if model.verifiedAge != nil, !model.ageIsSelfReported {
                    phase = .verified
                }
            }
        }
    }

    private var showsFacts: Bool { phase != .underage }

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
                celebrates = true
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
        let isDone = phase == .verified
        return VStack(spacing: 10) {
            Image(systemName: isDone ? "checkmark.circle.fill" : symbol)
                .font(.system(size: 26, weight: .semibold))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(ReelBrand.accent)
                .contentTransition(.symbolEffect(.replace))
                // 방패에 체크가 그어지는 동안 왼쪽부터 하나씩 바뀐다.
                .animation(reduceMotion ? nil : .smooth(duration: 0.35).delay(isDone ? 0.3 + 0.12 * Double(order) : 0), value: isDone)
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

/// 본인인증 화면의 유리 방패 (2026-12-20 밤 사용자: 회전·파동 모션이 "진짜 너무 구림" → 다시 만듦).
/// 원칙: 화면 배치는 꿈쩍하지 않고, 움직임은 짧고 조용하게, 튀지 않게(되돌아오는 출렁임 없는 스프링).
///   - 나올 때: 방패가 살짝 비스듬히 선 채 조금 작게 있다가, 이쪽으로 돌아서며 제 크기로 선다(0.6초). 이어서 체크가 펜으로 긋듯 그려진다.
///     크게 한 바퀴 도는 회전은 쓰지 않는다: 평평한 유리를 크게 돌리면 종이를 돌리는 것처럼 얇고 어둡게 보였다.
///   - 인증을 마쳤을 때: 유리에 강조색이 스며들며 방패가 한 번 숨을 들이쉬듯 살짝 커졌다 가라앉고, 그 사이 흰 체크가 파란 체크 위를 다시 긋는다.
///     파란 체크는 지우지 않고 흰 체크 아래로 스르륵 사라진다(체크가 툭 꺼졌다 켜지지 않게).
/// 바깥으로 퍼지는 윤곽(파동)은 쓰지 않는다.
private struct IdentityBadge: View {
    /// 방패 안의 그림. "checkmark"면 직접 그리는 체크, 아니면 그 이름의 시스템 그림.
    let symbol: String
    let isVerified: Bool
    /// 인증을 방금 마쳤을 때만 축하 동작을 한다.
    let celebrates: Bool
    /// 시스템 그림(느낌표·손바닥)의 색
    let color: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false
    /// 파란 체크가 그려진 정도 (0…1)
    @State private var drawn: CGFloat = 0
    /// 인증을 마친 뒤 흰 체크가 그려진 정도 (0…1)
    @State private var inked: CGFloat = 0
    @State private var lifts = false

    private let size = CGSize(width: 122, height: 142)
    private static let pen = Animation.timingCurve(0.6, 0, 0.3, 1, duration: 0.5)

    var body: some View {
        ZStack {
            if symbol == "checkmark" {
                ZStack {
                    CheckShape()
                        .trim(from: 0, to: drawn)
                        .stroke(ReelBrand.accent, style: StrokeStyle(lineWidth: 8.5, lineCap: .round, lineJoin: .round))
                        .opacity(isVerified ? 0 : 1)
                    CheckShape()
                        .trim(from: 0, to: inked)
                        .stroke(.white, style: StrokeStyle(lineWidth: 8.5, lineCap: .round, lineJoin: .round))
                }
                .frame(width: 46, height: 40)
                .transition(.opacity)
            } else {
                Image(systemName: symbol)
                    .font(.system(size: 50, weight: .bold))
                    .foregroundStyle(color)
                    .transition(.opacity.combined(with: .scale(scale: 0.85)))
            }
        }
        .offset(y: -5)
        .frame(width: size.width, height: size.height)
        .modifier(BadgeGlass(tint: isVerified ? ReelBrand.accent : nil))
        .scaleEffect(shown ? (lifts ? 1.05 : 1) : 0.88)
        .rotation3DEffect(.degrees(shown ? 0 : -24), axis: (x: 0.1, y: 1, z: 0), perspective: 0.5)
        .opacity(shown ? 1 : 0)
        .accessibilityHidden(true)
        .onAppear {
            guard !shown else { return }
            if reduceMotion || isVerified {
                shown = true
                drawn = 1
                inked = isVerified ? 1 : 0
                return
            }
            withAnimation(.spring(duration: 0.6, bounce: 0)) { shown = true }
            withAnimation(Self.pen.delay(0.32)) { drawn = 1 }
        }
        .onChange(of: isVerified) { _, done in
            guard done else {
                inked = 0
                return
            }
            if reduceMotion || !celebrates {
                inked = 1
                return
            }
            drawn = 1
            withAnimation(.spring(duration: 0.28, bounce: 0)) { lifts = true }
            withAnimation(Self.pen.delay(0.1)) { inked = 1 }
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(0.28))
                withAnimation(.spring(duration: 0.7, bounce: 0)) { lifts = false }
            }
        }
        .onChange(of: symbol) { _, new in
            // 실패했다가 다시 인증하면 체크가 다시 그려져 있어야 한다.
            if new == "checkmark", !isVerified { drawn = 1 }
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

struct NicknameStepView: View {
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

struct BioStepView: View {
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
            if !model.serverDriven, model.bio.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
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
