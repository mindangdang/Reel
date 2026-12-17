import CoreLocation
import SwiftUI

// 온보딩(A01~A09) 공통 부품. 단계와 값은 민준님 저장소의 OnboardingScreen.tsx·ProfileForms.tsx에 맞췄고,
// 한 화면에 질문 하나, 아래에 버튼 하나와 얇은 진행 막대.
// 이동·버튼·시트는 APPLE_DESIGN.md에 따라 시스템 부품을 쓴다. 서버 연결 전이라 결과는 모두 시연용이다.

// MARK: 상태

/// 카카오는 뺐다 (2026-12-18 사용자 결정). 민준님 서버에는 카카오도 남아 있다.
enum AuthProvider: String, CaseIterable, Identifiable {
    case apple, google
    var id: String { rawValue }
    var label: String {
        switch self { case .apple: "Apple"; case .google: "Google" }
    }
    var loginTitle: String {
        switch self { case .apple: tr("Apple로 로그인"); case .google: tr("Google로 로그인") }
    }
    var signupTitle: String { tr("\(label)로 가입") }
}

/// 전화번호는 첫 화면이라 여기에 없다. 나머지는 밀어 넣는 순서 그대로다.
enum OnboardingStep: Int, CaseIterable, Hashable {
    case code, identity, face, region, nickname, gender, bio, interests, friend, consent
    /// 진행 막대 칸 수 (전화번호 1칸 포함)
    static let count = allCases.count + 1
    var progress: CGFloat { CGFloat(rawValue + 2) / CGFloat(Self.count) }
}

@MainActor
@Observable
final class OnboardingModel {
    var path: [OnboardingStep] = []
    var provider: AuthProvider = .apple

    var country = PhoneCountry.all[0]
    /// 숫자만
    var phone = ""
    var codeSentAt = Date()
    var verifiedAge: Int?
    var photo: UIImage?
    var isFaceVerified = false
    var region = ""
    var coordinate: CLLocationCoordinate2D?
    var nickname = ""
    var gender: Gender?
    var bio = ""
    var interests: Set<String> = []
    /// 화면에 올려 둔 친구. 아직 초대를 안 보냈을 수도 있다.
    var friend: OnboardingFriend?
    /// 초대를 보낸 친구들. 한 팀은 둘이라 가장 먼저 수락한 친구와 팀이 된다.
    var invited: [OnboardingFriend] = []
    var hasInvited: Bool { friend.map(isInvited) ?? false }
    func isInvited(_ friend: OnboardingFriend) -> Bool { invited.contains { country.key($0.phone) == country.key(friend.phone) } }
    func isMe(_ friend: OnboardingFriend) -> Bool { country.key(friend.phone) == country.key(phone) }
    var acceptsMarketing = false

    /// 서버 대신 이 기기에 "가입한 방법"을 기억한다 (민준님 mock-accounts.ts와 같은 역할).
    private static let registryKey = "reel.mock.providers"
    static func hasAccount(_ provider: AuthProvider) -> Bool {
        (UserDefaults.standard.stringArray(forKey: registryKey) ?? []).contains(provider.rawValue)
    }

    /// 다음 단계로 한 칸 간다. 지금 보고 있는 단계가 아니면 무시해서, 빠르게 두 번 누르거나 뒤로 간 뒤에 늦게 끝난 일이 화면을 또 밀지 않는다.
    func advance(from step: OnboardingStep?) {
        guard path.last == step, let next = OnboardingStep(rawValue: (step?.rawValue ?? -1) + 1) else { return }
        path.append(next)
    }

    func begin(with provider: AuthProvider) {
        self.provider = provider
        path = []
        country = PhoneCountry.all[0]
        phone = ""
        verifiedAge = nil
        photo = nil
        isFaceVerified = false
        region = ""
        coordinate = nil
        nickname = ""
        gender = nil
        bio = ""
        interests = []
        friend = nil
        invited = []
        acceptsMarketing = false
    }

    /// 계정 삭제: 이 기기에 남은 가입 기록과 적던 내용을 모두 지운다. 다시 로그인하면 "아직 계정이 없네요"가 뜨고 가입은 처음부터 한다.
    func deleteAccount() {
        UserDefaults.standard.removeObject(forKey: Self.registryKey)
        begin(with: .apple)
    }

    func finish(into store: AppStore) {
        var saved = UserDefaults.standard.stringArray(forKey: Self.registryKey) ?? []
        if !saved.contains(provider.rawValue) { saved.append(provider.rawValue) }
        UserDefaults.standard.set(saved, forKey: Self.registryKey)

        var user = store.me
        user.name = nickname.trimmingCharacters(in: .whitespaces)
        user.age = verifiedAge ?? user.age
        user.gender = gender ?? user.gender
        user.bio = bio.trimmingCharacters(in: .whitespacesAndNewlines)
        user.interests = InterestCategory.all.flatMap(\.items).filter { interests.contains($0) }.map(InterestCategory.label(for:))
        user.photo = photo
        store.me = user
        store.phone = country.format(phone)
        // 시연: 처음 초대한 친구가 바로 수락한 것으로 본다. 고르지 않았으면 예시 친구가 들어간다.
        if let friend = invited.first {
            store.inviter = User(id: "friend", name: friend.name, age: user.age, gender: user.gender, colorIndex: 6, photo: friend.photo)
        }
        store.createTeam(tagline: user.bio)
        store.phase = .main
    }
}

// MARK: 글자 검사

extension String {
    /// 0~9만. 전각·태국어·아랍어 숫자는 0~9로 바꾸고, ²·①·½ 같은 모양 글자는 버린다.
    var plainDigits: String {
        String(unicodeScalars.compactMap { scalar -> Character? in
            guard scalar.properties.generalCategory == .decimalNumber, let value = scalar.properties.numericValue else { return nil }
            return Character(String(Int(value)))
        })
    }
    /// 공백이나 폭 없는 글자만 있으면 거짓
    var hasVisibleText: Bool {
        unicodeScalars.contains {
            !$0.properties.isWhitespace && !$0.properties.isDefaultIgnorableCodePoint && $0.value != 0x2800
                && ![.control, .format].contains($0.properties.generalCategory)
        }
    }
}

// MARK: 색

enum ReelBrand {
    /// 로고 그림에서 뽑은 네 색. 얼굴 확인 고리에 쓴다.
    static let colors = [
        Color(red: 0.20, green: 0.31, blue: 0.96),
        Color(red: 0.94, green: 0.52, blue: 0.96),
        Color(red: 0.96, green: 0.14, blue: 0.35),
        Color(red: 0.96, green: 0.35, blue: 0.12)
    ]
    /// 온보딩 바탕. 단색 하나다 (2026-12-18 사용자 결정).
    static let background = dynamic(light: UIColor.white, dark: UIColor(white: 0.067, alpha: 1))
    /// 주 버튼·선택·커서의 색 (2026-12-18 사용자 결정: 분홍으로 바꿨다가 파랑으로 되돌림).
    static let accent = Color.blue
    /// 안내 글의 경고색. 강조색과 헷갈리지 않게 주황을 쓰고 느낌표를 함께 붙인다.
    static let warning = dynamic(light: UIColor(red: 0.74, green: 0.33, blue: 0.0, alpha: 1), dark: UIColor(red: 1.0, green: 0.66, blue: 0.25, alpha: 1))
    private static func dynamic(light: UIColor, dark: UIColor) -> Color {
        Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? dark : light })
    }
    static var ring: AngularGradient {
        AngularGradient(colors: colors + [colors[0]], center: .center, angle: .degrees(-90))
    }
}

// MARK: 화면 틀

/// 질문 하나짜리 화면. 가운데: 제목·내용·설명, 아래: 알약 버튼과 진행 막대(자판이 뜨면 자판 바로 위).
struct OnboardingPage<Content: View, Footer: View>: View {
    let title: String
    let subtitle: String
    var isWarning = false
    let progress: CGFloat
    @ViewBuilder var content: Content
    @ViewBuilder var footer: Footer

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(spacing: 28) {
                    OnboardingTitle(text: title)
                    content
                    OnboardingCaption(text: subtitle, isWarning: isWarning)
                }
                .frame(maxWidth: 480)
                .padding(.horizontal, 24)
                .padding(.vertical, 16)
                .frame(maxWidth: .infinity, minHeight: proxy.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.interactively)
            .scrollIndicators(.hidden)
        }
        .background(ReelBrand.background.ignoresSafeArea())
        .onboardingBottomBar {
            footer
            OnboardingProgressBar(progress: progress)
        }
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct OnboardingTitle: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(.title2, design: .rounded, weight: .bold))  // 둥근 글꼴 허용: 제목 (2026-12-18 사용자 결정)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .contentTransition(.opacity)
            .accessibilityAddTraits(.isHeader)
    }
}

struct OnboardingCaption: View {
    let text: String
    var isWarning = false
    /// 지도 위에서는 회색 글자가 묻혀서 더 진하게 쓴다.
    var isOnMap = false
    var body: some View {
        (isWarning ? Text(Image(systemName: "exclamationmark.circle.fill")) + Text(" ") + Text(text) : Text(text))
            .font(.subheadline)
            .foregroundStyle(isWarning ? AnyShapeStyle(ReelBrand.warning) : isOnMap ? AnyShapeStyle(.primary.opacity(0.72)) : AnyShapeStyle(.secondary))
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .contentTransition(.opacity)
            .animation(.rState, value: text)
    }
}

/// 화면 한가운데 크게 쓰는 입력칸. 비어 있으면 커서가 흐린 예시 글자 앞에 선다.
/// 글자는 화면 폭을 넘칠 때만, 그것도 여섯 글자부터 조금씩 작아진다 (2026-12-18 사용자 결정).
/// minimumScaleFactor는 쓰지 않는다. 한글을 조합하는 동안 칸의 폭이 한 박자 늦어 짧은 이름도 줄어든다.
struct OnboardingInput: View {
    let placeholder: String
    @Binding var text: String
    var tracking: CGFloat = -1.5
    var isFocused: FocusState<Bool>.Binding
    @ScaledMetric(relativeTo: .largeTitle) private var scaledSize: CGFloat = 34
    @State private var available: CGFloat = 0

    private var fontSize: CGFloat {
        let base = min(scaledSize, 44)
        guard text.count > 5, available > 0 else { return base }
        var font = UIFont.systemFont(ofSize: base, weight: .heavy)
        if let rounded = font.fontDescriptor.withDesign(.rounded) { font = UIFont(descriptor: rounded, size: base) }
        let width = (text as NSString).size(withAttributes: [.font: font, .kern: tracking]).width
        return max(min(base, base * (available - 12) / width), 13)
    }

    var body: some View {
        TextField("", text: $text, prompt: Text(placeholder).foregroundStyle(Color.primary.opacity(0.24)))
            .font(.system(size: fontSize, weight: .heavy, design: .rounded))  // 둥근 글꼴 허용: 큰 입력칸 (2026-12-18 사용자 결정)
            .tracking(tracking * fontSize / min(scaledSize, 44))
            .tint(ReelBrand.accent)
            .focused(isFocused)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: text.isEmpty, vertical: true)
            .frame(maxWidth: .infinity, minHeight: 56)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { available = $0 }
            .contentShape(Rectangle())
            .onTapGesture { isFocused.wrappedValue = true }
    }
}

struct OnboardingProgressBar: View {
    let progress: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown: CGFloat?

    var body: some View {
        // 파란 막대 하나 (2026-12-18 사용자 결정). 새 단계에 오면 한 칸 자란다.
        Capsule()
            .fill(.primary.opacity(0.14))
            .overlay {
                GeometryReader { proxy in
                    Capsule().fill(ReelBrand.accent)
                        .frame(width: proxy.size.width * (shown ?? progress - 1 / CGFloat(OnboardingStep.count)))
                }
            }
            .frame(height: 5)
            .padding(.top, 8)
            .onAppear { withAnimation(reduceMotion ? nil : .spring(duration: 0.7, bounce: 0.2).delay(0.25)) { shown = progress } }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(tr("가입 진행 \(Int(progress * 100))퍼센트"))
    }
}

extension View {
    /// 화면이 다 밀려 들어온 다음 자판을 올린다.
    func onboardingFocus(_ focus: FocusState<Bool>.Binding) -> some View {
        task {
            try? await Task.sleep(for: .milliseconds(450))
            focus.wrappedValue = true
        }
    }

    /// 처리 중에 뒤로 가기를 숨긴다. 상단 막대까지 사라지면 화면이 밀리므로 빈 자리를 남긴다.
    func onboardingBackHidden(_ isHidden: Bool) -> some View {
        navigationBarBackButtonHidden(isHidden)
            .toolbar {
                ToolbarItem(placement: .principal) { Color.clear.frame(width: 1, height: 44).accessibilityHidden(true) }
            }
    }

    /// 아래 버튼 자리. iOS 26은 내용이 유리 뒤로 흐려지며 지나가는 막대(safeAreaBar)를 쓴다.
    @ViewBuilder
    func onboardingBottomBar<Bar: View>(@ViewBuilder _ bar: () -> Bar) -> some View {
        let content = VStack(spacing: 10) { bar() }
            .frame(maxWidth: 480)
            .padding(.horizontal, 20)
            .padding(.top, 10)
            .padding(.bottom, 16)
            .modifier(LargeTextBacking())
        if #available(iOS 26.0, *) {
            safeAreaBar(edge: .bottom, spacing: 0) { content }
        } else {
            safeAreaInset(edge: .bottom, spacing: 0) { content }
        }
    }

    @ViewBuilder
    func onboardingGlass<S: Shape>(in shape: S, selected: Bool = false, isFaded: Bool = false) -> some View {
        let accent = ReelBrand.accent.opacity(isFaded ? 0.42 : 1)
        if #available(iOS 26.0, *) {
            glassEffect(selected ? .regular.tint(accent).interactive() : .regular.interactive(), in: shape)
        } else {
            background(selected ? AnyShapeStyle(accent) : AnyShapeStyle(.ultraThinMaterial), in: shape)
        }
    }
}

/// 글자를 아주 크게 쓰면 내용이 아래 버튼 뒤로 길게 지나가서 글자끼리 겹쳐 보인다. 그때만 바탕을 깐다.
private struct LargeTextBacking: ViewModifier {
    @Environment(\.dynamicTypeSize) private var typeSize
    func body(content: Content) -> some View {
        if typeSize.isAccessibilitySize {
            content.frame(maxWidth: .infinity).background(ReelBrand.background.ignoresSafeArea(edges: .bottom))
        } else {
            content
        }
    }
}

/// 유리 여러 개를 한 묶음으로 그린다 (iOS 26).
struct GlassGroup<Content: View>: View {
    var spacing: CGFloat = 8
    @ViewBuilder var content: Content
    var body: some View {
        if #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) { content }
        } else {
            content
        }
    }
}

// MARK: 버튼

/// 온보딩의 모든 버튼이 쓰는 눌림 반응. 누르는 순간 살짝 들어가며 톡 울리고, 떼면 튕겨 돌아온다.
struct TapStyle: ButtonStyle {
    var scale: CGFloat = 0.95
    /// 스크롤 안의 작은 칩은 끄고, 고른 순간에만 울린다.
    var hasHaptic = true

    func makeBody(configuration: Configuration) -> some View { Pressed(configuration: configuration, style: self) }

    private struct Pressed: View {
        let configuration: Configuration
        let style: TapStyle
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            let isPressed = configuration.isPressed
            configuration.label
                .scaleEffect(isPressed && !reduceMotion ? style.scale : 1)
                .opacity(isPressed ? 0.82 : 1)
                .animation(isPressed ? .easeOut(duration: 0.10) : .spring(duration: 0.38, bounce: 0.5), value: isPressed)
                .onChange(of: isPressed) { _, pressed in
                    if pressed, style.hasHaptic { UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: 0.8) }
                }
        }
    }
}

/// 화면마다 하나뿐인 강조색 유리 버튼. 아직 넘어갈 수 없으면 옅고, 누르면 Seazon처럼 흔들린다.
/// 다 채운 순간 한 번 튀어 올라 누를 때가 됐다고 알린다. 길게 누르면 시연용으로 실패 상태를 볼 수 있다.
struct OnboardingPrimaryButton: View {
    let title: String
    var isWide = false
    var showsArrow = true
    var isBusy = false
    var isReady = true
    var onNotReady: () -> Void = {}
    var demo: [(String, () -> Void)] = []
    let action: () -> Void
    @AppStorage("reel.showDemoButtons") private var showDemoButtons = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shake: CGFloat = 0
    @State private var isPopping = false

    var body: some View {
        Button {
            if isReady { action(); return }
            Haptic.warning()
            withAnimation(.linear(duration: 0.42)) { shake += 1 }
            onNotReady()
        } label: {
            ZStack {
                HStack(spacing: 10) {
                    Text(title).lineLimit(1).minimumScaleFactor(0.6)
                    if showsArrow, !isWide { Image(systemName: "arrow.right") }
                }
                .opacity(isBusy ? 0 : 1)
                if isBusy { ProgressView().controlSize(.regular).tint(.white) }
            }
            .font(.headline)
            .foregroundStyle(.white)
            .padding(.horizontal, 24)
            .frame(maxWidth: isWide ? .infinity : nil, minHeight: 50)
            .contentShape(Capsule())
            // 유리째 흐리게 하면 뒤의 지도 글자가 비친다. 색만 옅게 한다.
            .onboardingGlass(in: Capsule(), selected: true, isFaded: !isReady)
        }
        .buttonStyle(TapStyle())
        .scaleEffect(isPopping ? 1.06 : 1)
        .animation(.easeOut(duration: 0.2), value: isReady)
        .onChange(of: isReady) { _, ready in
            guard ready, !reduceMotion else { return }
            Haptic.light()
            withAnimation(.easeOut(duration: 0.12)) { isPopping = true } completion: {
                withAnimation(.spring(duration: 0.4, bounce: 0.5)) { isPopping = false }
            }
        }
        .modifier(ProfileSetupNextButtonShakeEffect(animatableData: shake))
        .allowsHitTesting(!isBusy)
        .modifier(DemoMenu(items: showDemoButtons ? demo : []))
        .accessibilityLabel(isBusy ? tr("\(title), 진행 중") : title)
        .accessibilityHint(isReady ? "" : tr("먼저 화면의 내용을 채워 주세요"))
    }

    private struct DemoMenu: ViewModifier {
        let items: [(String, () -> Void)]
        func body(content: Content) -> some View {
            if items.isEmpty { content } else {
                content.contextMenu {
                    ForEach(items.indices, id: \.self) { index in
                        Button("시연: \(items[index].0)", action: items[index].1)
                    }
                }
            }
        }
    }
}

struct OnboardingSecondaryLabel: View {
    let title: String
    var isWide = false
    var body: some View {
        Text(title)
            .font(.headline)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .foregroundStyle(.primary)
            .padding(.horizontal, 22)
            .frame(maxWidth: isWide ? .infinity : nil, minHeight: 50)
            .contentShape(Capsule())
            .onboardingGlass(in: Capsule())
    }
}

/// 버튼 두 개를 나란히. 글자를 아주 크게 쓰는 사람에게는 위아래로 쌓아 글자가 잘리지 않게 한다.
struct OnboardingButtonPair<Content: View>: View {
    @ViewBuilder var content: Content
    @Environment(\.dynamicTypeSize) private var typeSize
    var body: some View {
        (typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))) { content }
    }
}

extension View {
    func onboardingSecondaryButton() -> some View { buttonStyle(TapStyle()) }
}

/// 로그인 버튼. 색과 마크는 각 회사 규칙을 따르므로 유리로 바꾸지 않는다. 두 버튼의 크기는 같다.
/// 애플은 어두운 화면에서 흰색, 밝은 화면에서 검은색. 구글은 늘 흰색이고 밝은 화면에서는 테두리를 둔다.
struct ProviderButton: View {
    let provider: AuthProvider
    let title: String
    var isBusy = false
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme

    private var isInverted: Bool { provider == .apple && scheme == .light }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if isBusy {
                    ProgressView().tint(isInverted ? .white : .black)
                } else {
                    mark.frame(width: 20, height: 20)
                }
                Text(title).lineLimit(1).minimumScaleFactor(0.6)
            }
            .font(.headline)
            .foregroundStyle(isInverted ? .white : .black)
            .padding(.horizontal, 20)
            .frame(maxWidth: .infinity, minHeight: 54)
            .background(isInverted ? .black : .white, in: Capsule())
            .overlay { if scheme == .light, provider == .google { Capsule().strokeBorder(.black.opacity(0.16)) } }
            .contentShape(Capsule())
        }
        .buttonStyle(TapStyle(scale: 0.97))
    }

    @ViewBuilder private var mark: some View {
        switch provider {
        case .apple: Image(systemName: "applelogo").font(.system(size: 19)).offset(y: -1)
        case .google: Image("GoogleMark").resizable().scaledToFit().padding(1)
        }
    }
}

// MARK: 넘치면 다음 줄로 가는 배치 (관심사 칩)

struct ChipFlowLayout: Layout {
    var spacing: CGFloat = 10
    var alignment: HorizontalAlignment = .center

    private func rows(_ subviews: Subviews, width: CGFloat) -> [[(index: Int, size: CGSize)]] {
        var rows: [[(index: Int, size: CGSize)]] = [[]]
        var used: CGFloat = 0
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            if used > 0, used + size.width > width { rows.append([]); used = 0 }
            rows[rows.count - 1].append((index, size))
            used += size.width + spacing
        }
        return rows
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 320
        let rows = rows(subviews, width: width)
        let height = rows.reduce(0) { $0 + ($1.map(\.size.height).max() ?? 0) } + spacing * CGFloat(rows.count - 1)
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(subviews, width: bounds.width) {
            let rowWidth = row.reduce(0) { $0 + $1.size.width } + spacing * CGFloat(row.count - 1)
            let height = row.map(\.size.height).max() ?? 0
            var x = alignment == .leading ? bounds.minX : bounds.midX - rowWidth / 2
            for item in row {
                subviews[item.index].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(item.size))
                x += item.size.width + spacing
            }
            y += height + spacing
        }
    }
}
