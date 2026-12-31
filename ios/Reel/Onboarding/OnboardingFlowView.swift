import SwiftUI

// 동의 → 전화번호 → 인증번호 → A06 본인인증 → A07 얼굴 → A08 활동지역 → 프로필(이름·성별·소개·관심사) → 친구 → 선택 정보 → 완성 카드.
// 새 느낌에서는 한 장의 이어진 바탕(VibeStage) 위에서 바뀐다. 왼쪽 끝을 밀면 뒤로 간다.

struct OnboardingFlowView: View {
    @Environment(AppStore.self) private var store
    @Environment(OnboardingModel.self) private var model

    var body: some View {
        let step = model.path.last
        // 화면을 밀어 넣지 않고, 이어진 바탕 위에서 큰 글자와 칸만 바꾼다. 색은 단계마다 색상각 줄을 따라 흐른다.
        VibeStage(id: step.map { "\($0)" } ?? "consent", tone: step?.tone ?? .navy, depth: model.path.count, onBack: { if !model.path.isEmpty { model.path.removeLast() } }) {
            switch step {
            case nil: ConsentStepView()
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
        #if DEBUG || REEL_DEMO
        .onAppear { model.jumpForTesting() }
        #endif
    }
}

extension OnboardingStep {
    /// 단계마다의 바탕색과 글자색. 첫 화면(동의)은 남색이다. 푸른 쪽에서 시작해 붉은 쪽으로 흐르고, 건너가는 곳은 색이 옅은 숲과 갈색 사이 하나뿐이다.
    /// 일이 끝났다고 색을 바꾸지 않는다. 끝난 것은 그림과 글로 알린다.
    var tone: Tone {
        switch self {
        case .phone: .sky
        case .code: .blue
        case .birth, .identity: .blue
        case .face: .sky
        case .region: .teal.pale
        case .nickname: .green
        case .gender: .forest
        case .bio: .cocoa
        case .interests: .orange
        case .extras: .wine
        case .done: .pink
        case .friend: .red
        }
    }
}

// MARK: - A06 본인인증

private struct IdentityStepView: View {
    @Environment(AppStore.self) private var store
    @Environment(OnboardingModel.self) private var model
    @Environment(\.vibe) private var vibe
    private enum Phase { case ready, checking, failed, underage, verified }
    @State private var phase: Phase = .ready
    @State private var failure: OnboardingFailure?
    /// 이 화면에서 방금 인증을 마쳤다. 이미 마친 채로 다시 들어온 경우에는 축하 동작을 하지 않는다.
    @State private var celebrates = false
    /// 약속 칸이 위에서부터 몇 개 찼는지
    @State private var filled = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // 큰 낱말 아래에 유리 방패가 든 넓은 칸, 그 아래 약속 세 칸. 상태가 바뀌면 방패 안의 그림만 바뀌고, 인증을 마치면 약속 칸이 왼쪽부터 밝게 찬다.
        VibePage(
            title: title,
            caption: subtitle,
            primary: VibeButton(
                title: buttonTitle,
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
            },
            progress: model.progress(.identity),
            back: VibeBack(isHidden: phase == .checking)
        ) {
            VStack(spacing: VibePageMetrics.gap) {
                WordBanner(word: phase == .verified ? poster("확인완료") : poster("본인인증"), height: 118, isWaiting: phase == .checking)
                    .id(phase == .verified)
                    .transition(.opacity)
                VibeTile {
                    IdentityBadge(symbol: symbol, isVerified: phase == .verified, celebrates: celebrates, color: vibe?.ink ?? .white)
                }
                .frame(minHeight: 190)
                .rise(0.3, distance: 84)
                if showsFacts {
                    HStack(spacing: VibePageMetrics.gap) {
                        promise("19.circle.fill", tr("만 19세 이상만"), tr("PASS에 등록된 생년월일로 확인해요."), order: 0)
                        promise("person.crop.circle.badge.checkmark", tr("한 사람 한 계정"), tr("가짜 계정 없이 진짜 사람만 만나요."), order: 1)
                        promise("lock.fill", tr("개인정보 비공개"), tr("이름과 전화번호는 다른 사람에게 보이지 않아요."), order: 2)
                    }
                    .frame(height: 118)
                    .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                }
                if showsFacts { otherWay }
            }
        }
        .onAppear {
            // PASS에서 미성년으로 나온 기록이 있으면 처음으로 돌아갔다 와도 그대로 막는다.
            // 이미 정해진 상태는 움직임 없이 바로 보인다(안내 링크가 잠깐 보였다 사라지거나 방패가 다시 축하하지 않게).
            var still = Transaction()
            still.disablesAnimations = true
            withTransaction(still) {
                if model.isUnderageByPass {
                    phase = .underage
                } else if model.verifiedAge != nil, !model.ageIsSelfReported {
                    phase = .verified
                    filled = 3
                }
            }
        }
    }

    /// PASS는 성별을 여성·남성으로만 알려 준다. 다른 성별로 가입하려는 사람은 전화번호 인증으로 간다.
    /// 인증하는 동안에는 자리는 그대로 두고 감춘다 (없애면 화면이 출렁인다).
    private var otherWay: some View {
        let isHidden = phase == .checking || phase == .verified
        return Button {
            Haptic.light()
            model.startPhoneSignup()
        } label: {
            (Text(tr("여성·남성이 아닌 성별이라면")) + Text(" ") + Text(tr("전화번호로 인증하기")).bold().underline())
                .font(.footnote)
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(isHidden ? 0 : 1)
        .animation(.smooth(duration: 0.3), value: phase)
        .disabled(isHidden)
        .accessibilityHidden(isHidden)
        .accessibilityLabel(tr("전화번호로 인증하기"))
        .accessibilityHint(tr("여성·남성이 아닌 성별로 가입한다면"))
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .rise(1, distance: 36)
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
            withAnimation(.smooth(duration: 0.6)) { phase = result }
            guard result == .verified else { return }
            for count in 1...3 {
                try? await Task.sleep(for: .seconds(count == 1 ? 0.3 : 0.12))
                withAnimation(.smooth(duration: 0.5)) { filled = count }
            }
        }
    }

    /// 약속 한 칸: 작은 그림과 짧은 한 줄. 자세한 설명은 화면 읽기(VoiceOver)로만 읽어 준다.
    private func promise(_ symbol: String, _ title: String, _ detail: String, order: Int) -> some View {
        let isDone = filled > order, tone = vibe ?? .blue
        return VibeTile(fill: isDone ? tone.ink : tone.well) {
            VStack(spacing: 8) {
                SwapSymbol(name: isDone ? "checkmark" : symbol)
                    .font(.system(size: 24, weight: .bold))
                    .foregroundStyle(isDone ? tone.deep : tone.ink)
                    .frame(height: 28)
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.8)
                    .foregroundStyle(isDone ? tone.deep : .white)
            }
            .padding(8)
        }
        .frame(minHeight: 78)
        .rise(0.4 + 0.25 * Double(order), distance: 92)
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
    @Environment(\.vibe) private var vibe
    @State private var shown = false
    /// 밝은 체크가 그려진 정도 (0…1)
    @State private var drawn: CGFloat = 0
    /// 인증을 마친 뒤 흰 체크가 그려진 정도 (0…1)
    @State private var inked: CGFloat = 0
    @State private var lifts = false

    private let size = CGSize(width: 158, height: 184)
    private static let pen = Animation.timingCurve(0.6, 0, 0.3, 1, duration: 0.5)

    var body: some View {
        ZStack {
            if symbol == "checkmark" {
                ZStack {
                    CheckShape()
                        .trim(from: 0, to: drawn)
                        .stroke(color, style: StrokeStyle(lineWidth: 13, lineCap: .round, lineJoin: .round))
                        .opacity(isVerified ? 0 : 1)
                    CheckShape()
                        .trim(from: 0, to: inked)
                        .stroke(vibe?.deep ?? .white, style: StrokeStyle(lineWidth: 13, lineCap: .round, lineJoin: .round))
                }
                .frame(width: 60, height: 52)
                .transition(.opacity)
            } else {
                Image(systemName: symbol)
                    .font(.system(size: 64, weight: .bold))
                    .foregroundStyle(color)
                    .transition(.opacity.combined(with: .scale(scale: 0.85)))
            }
        }
        .offset(y: -5)
        .frame(width: size.width, height: size.height)
        .modifier(BadgeGlass(tint: isVerified ? vibe?.ink ?? ReelBrand.accent : nil))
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

/// 적는 이름이 그대로 화면을 채우는 큰 글자가 된다. 진짜 입력칸은 그 뒤에 숨어 있다.
struct NicknameStepView: View {
    @Environment(OnboardingModel.self) private var model
    @FocusState private var isFocused: Bool
    private let limit = 24

    private var isValid: Bool { model.nickname.hasVisibleText }

    var body: some View {
        @Bindable var model = model
        VibePage(
            title: tr("어떤 이름으로 불러 드릴까요?"),
            // 끝에 가까워졌을 때만 글자 수를 보여 준다.
            caption: tr("상대 팀에게 보이는 이름이에요.") + "\n" + (model.nickname.count >= 18 ? "\(model.nickname.count)/\(limit)" : tr("별명도 좋으니 편하게 적어 주세요.")),
            primary: VibeButton(title: tr("다음"), isReady: isValid, action: next),
            progress: model.progress(.nickname)
        ) {
            // 적은 이름만 둔다. 가입 화면에 내 얼굴을 배경처럼 깔지 않는다 (2026-12-31 사용자 지적).
            BigInput(text: $model.nickname, placeholder: tr("닉네임"), limit: limit, isFocused: $isFocused)
                .textContentType(.nickname)
                .autocorrectionDisabled()
                .submitLabel(.next)
                .onSubmit(next)
                .accessibilityLabel(tr("닉네임"))
            .frame(minHeight: 200, maxHeight: .infinity)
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

/// 세 칸이 화면을 나눠 갖는다. 고른 칸이 부풀며 밝게 찬다.
private struct GenderStepView: View {
    @Environment(OnboardingModel.self) private var model
    @Environment(\.vibe) private var vibe
    private let options: [Gender] = [.female, .male, .other]

    var body: some View {
        VibePage(
            title: tr("성별을 골라 주시겠어요?"),
            caption: tr("한번 정하면 나중에 바꿀 수 없어요."),
            primary: VibeButton(title: tr("다음"), isReady: model.gender != nil) { model.advance(from: .gender) },
            progress: model.progress(.gender)
        ) {
            GeometryReader { proxy in
                let frames = Letters.frames(count: options.count, weights: options.map { model.gender == $0 ? 1.6 : 1 }, axis: .vertical, size: proxy.size, gap: VibePageMetrics.gap)
                ZStack(alignment: .topLeading) {
                    ForEach(Array(options.enumerated()), id: \.element) { index, option in
                        choice(option)
                            .frame(width: frames[index].width, height: frames[index].height)
                            .rise(Double(index) * 0.4, distance: 92)
                            .offset(y: frames[index].minY)
                    }
                }
            }
            .frame(minHeight: 330, maxHeight: .infinity)
        }
    }

    private func choice(_ option: Gender) -> some View {
        let isSelected = model.gender == option, tone = vibe ?? .green
        let label = tr(String.LocalizationValue(option.label))
        return Button {
            Haptic.select()
            withAnimation(.smooth(duration: 0.7)) { model.gender = option }
        } label: {
            VibeTile(fill: isSelected ? tone.ink : tone.well) {
                Letters(word: label, axis: .horizontal)
                    .environment(\.vibe, isSelected ? tone.flipped : tone)
                    .padding(22)
            }
        }
        .buttonStyle(TapStyle(scale: 0.98, bounce: 0))
        .accessibilityLabel(label)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - 프로필: 자기소개

/// 적는 글이 화면의 주인공이다. 넓은 칸에 큰 글자로 적히고, 길어질수록 글자가 부드럽게 작아진다. 내 사진은 두지 않는다(2026-12-31 사용자).
struct BioStepView: View {
    @Environment(OnboardingModel.self) private var model
    @FocusState private var isFocused: Bool
    @Environment(\.vibe) private var vibe
    @State private var showsWarning = false
    /// 질문에 답하면 소개를 지어 주는 창 (민준님 저장소 이슈 29의 화면 시안)
    @State private var showsChat = false
    private let minimum = 5
    private let limit = 100

    private var example: String { tr("주말엔 새로 생긴 카페를 찾아다녀요") }
    private var isEmpty: Bool { model.bio.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var isReady: Bool { model.bio.trimmingCharacters(in: .whitespacesAndNewlines).count >= minimum && model.bio.hasVisibleText }

    var body: some View {
        VibePage(
            title: tr("나를 한 줄로 소개해요"),
            caption: showsWarning ? tr("다섯 글자 이상 적어 주세요.") : tr("요즘 빠진 것이나 주말 모습을 적으면 좋아요.") + (model.bio.isEmpty ? "" : "\n\(model.bio.count)/\(limit)"),
            isWarning: showsWarning,
            primary: VibeButton(title: tr("다음"), isReady: isReady, onNotReady: { showsWarning = true }, action: next),
            progress: model.progress(.bio)
        ) {
            VStack(spacing: VibePageMetrics.gap) {
                writing.frame(minHeight: 170, maxHeight: .infinity).rise(0.3, distance: 92)
                // 뭐라고 쓸지 막막한 사람을 위한 길. 이미 적은 사람에게는 보이지 않는다.
                if !model.serverDriven, isEmpty {
                    Button {
                        isFocused = false
                        showsChat = true
                    } label: {
                        Text(tr("질문에 답하면서 만들기"))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 20)
                            .frame(minHeight: 46)
                            .contentShape(Capsule())
                            .modifier(ClearGlass(shape: Capsule()))
                    }
                    .buttonStyle(TapStyle(bounce: 0))
                    .padding(.top, 6)
                    .rise(0.8, distance: 36)
                    .transition(.opacity)
                }
            }
        }
        .animation(.smooth(duration: 0.4), value: isEmpty)
        .sheet(isPresented: $showsChat) {
            BioChatSheet(limit: limit) { model.bio = $0 }
        }
        .onboardingFocus($isFocused)
    }

    /// 글이 길수록 작아지는 글자 크기. 100자까지 한 칸에 다 보인다.
    private var size: CGFloat {
        switch model.bio.isEmpty ? example.count : model.bio.count {
        case ..<13: 46
        case ..<26: 39
        case ..<46: 32
        case ..<72: 27
        default: 23
        }
    }

    private var writing: some View {
        @Bindable var model = model
        let tone = vibe ?? .blue
        return VStack(alignment: .leading, spacing: 0) {
            TextField("", text: $model.bio, axis: .vertical)
                .font(.system(size: size, weight: .bold))
                .lineSpacing(size * 0.1)
                .tint(tone.ink)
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
            Spacer(minLength: 0)
        }
        // 시스템의 예시 글은 한 줄에서 잘려서, 적은 글과 같은 모양으로 직접 그린다.
        .background(alignment: .topLeading) {
            if model.bio.isEmpty {
                Text(example)
                    .font(.system(size: size, weight: .bold))
                    .lineSpacing(size * 0.1)
                    .foregroundStyle(tone.mist)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityHidden(true)
                    .transition(.opacity)
            }
        }
        .foregroundStyle(tone.ink)
        .padding(.horizontal, 24)
        .padding(.vertical, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .clipped()
        .background((vibe ?? .blue).well, in: RoundedRectangle(cornerRadius: VibePageMetrics.corner, style: .continuous))
        .contentShape(Rectangle())
        .onTapGesture { isFocused = true }
        .animation(.smooth(duration: 0.45), value: size)
    }

    private func next() {
        guard isReady else { showsWarning = true; return }
        isFocused = false
        model.advance(from: .bio)
    }
}
