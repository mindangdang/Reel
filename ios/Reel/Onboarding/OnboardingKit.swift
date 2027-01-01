import CoreLocation
import SwiftUI

// 온보딩 공통 부품(색, 화면 틀, 버튼, 칩 배치). 한 화면에 질문 하나, 아래에 버튼 하나와 얇은 진행 막대.
// 이동·버튼·시트는 APPLE_DESIGN.md에 따라 시스템 부품을 쓴다.
// 상태와 검증은 OnboardingModel.swift, 서버와 닿는 일은 OnboardingService.swift, 시연용 가짜 동작은 OnboardingDemoService.swift에 있다.

// MARK: 색

enum ReelBrand {
    /// 온보딩 바탕. 단색 하나다 (2026-12-18 사용자 결정).
    static let background = dynamic(light: UIColor.white, dark: UIColor(white: 0.067, alpha: 1))
    /// 주 버튼·선택·커서의 색 (2026-12-18 사용자 결정: 분홍으로 바꿨다가 파랑으로 되돌림).
    static let accent = Color.blue
    /// 안내 글의 경고색. 강조색과 헷갈리지 않게 주황을 쓰고 느낌표를 함께 붙인다.
    static let warning = dynamic(light: UIColor(red: 0.74, green: 0.33, blue: 0.0, alpha: 1), dark: UIColor(red: 1.0, green: 0.66, blue: 0.25, alpha: 1))
    private static func dynamic(light: UIColor, dark: UIColor) -> Color {
        Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? dark : light })
    }
    /// 화면 뒤에 번지는 빛. 색 없이 밝기만 쓴다 (2026-12-20 사용자 요청: 파란 불빛을 전부 무채색으로).
    /// 어두운 화면에서는 흰빛, 밝은 화면에서는 옅은 회색 그늘이다.
    static let glow = dynamic(light: UIColor(white: 0.5, alpha: 1), dark: UIColor.white)
}

// MARK: 화면 틀

/// 질문 하나짜리 화면. 가운데: 제목·내용·설명, 아래: 알약 버튼과 진행 막대(자판이 뜨면 자판 바로 위).
struct OnboardingPage<Content: View, Footer: View>: View {
    let title: String
    /// 제목 바로 아래에 붙는 한 줄. 이 화면을 채우면 좋은 점처럼, 먼저 읽혀야 하는 말에 쓴다.
    var lead = ""
    let subtitle: String
    var isWarning = false
    /// 가입이 어디까지 왔는지. 가입을 마친 뒤에 쓰는 화면이면 nil이고 막대를 그리지 않는다.
    let progress: CGFloat?
    @ViewBuilder var content: Content
    @ViewBuilder var footer: Footer

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(spacing: 28) {
                    VStack(spacing: 10) {
                        OnboardingTitle(text: title)
                        if !lead.isEmpty { OnboardingCaption(text: lead) }
                    }
                    content
                    if !subtitle.isEmpty { OnboardingCaption(text: subtitle, isWarning: isWarning) }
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
        .onboardingTopFade()
        .background(ReelBrand.background.ignoresSafeArea())
        .onboardingBottomBar {
            footer
            if let progress { OnboardingProgressBar(progress: progress) }
        }
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct OnboardingTitle: View {
    let text: String
    @Environment(\.vibe) private var vibe
    var body: some View {
        Text(text)
            // 새 느낌에서는 큰 글자가 뼈대를 맡으므로 제목은 조용하게 쓴다.
            .font(vibe == nil ? .system(.title2, design: .rounded, weight: .bold) : .title3.weight(.bold))  // 둥근 글꼴 허용: 제목 (2026-12-18 사용자 결정)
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
    @Environment(\.vibe) private var vibe
    private var style: AnyShapeStyle {
        if let vibe { return isWarning ? AnyShapeStyle(vibe.ink) : AnyShapeStyle(.white) }
        return isWarning ? AnyShapeStyle(ReelBrand.warning) : isOnMap ? AnyShapeStyle(.primary.opacity(0.72)) : AnyShapeStyle(.secondary)
    }
    var body: some View {
        (isWarning ? Text(Image(systemName: "exclamationmark.circle.fill")) + Text(" ") + Text(text) : Text(text))
            .font(.subheadline)
            .foregroundStyle(style)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .contentTransition(.opacity)
            .animation(.rState, value: text)
            // 느낌표 그림의 영어 이름은 읽지 않는다.
            .accessibilityLabel(text)
    }
}

extension View {
    /// 실패한 까닭이 화면에 나타나면 화면 읽어 주기(VoiceOver)로도 들려준다.
    func announcesWarning(_ warning: String?) -> some View {
        onChange(of: warning) { _, new in if let new { AccessibilityNotification.Announcement(new).post() } }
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
    @Environment(OnboardingModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown: CGFloat?

    var body: some View {
        // 파란 막대 하나 (2026-12-18 사용자 결정). 새 단계에 오면 한 칸 자란다.
        Capsule()
            .fill(.primary.opacity(0.14))
            .overlay {
                GeometryReader { proxy in
                    Capsule().fill(ReelBrand.accent)
                        .frame(width: proxy.size.width * (shown ?? progress - 1 / CGFloat(model.stepCount)))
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

    /// 화면을 밀어서 뒤로 가는 몸짓을 이 화면에서만 끈다. 뒤로 버튼은 그대로 둔다.
    /// iOS 26부터는 화면 가운데를 밀어도 뒤로 가서, 카드를 돌리다가 화면이 넘어가곤 했다 (2026-12-18 사용자 요청).
    func onboardingSwipeBackDisabled() -> some View {
        background(SwipeBackBlocker().frame(width: 0, height: 0).accessibilityHidden(true))
    }

    /// 상단 막대를 숨긴 화면에서도 밀어서 뒤로 갈 수 있게 한다. 막대를 숨기면 시스템이 이 몸짓까지 끈다.
    func keepsSwipeBack() -> some View {
        background(SwipeBackKeeper().frame(width: 0, height: 0).accessibilityHidden(true))
    }

    /// 처리 중에 뒤로 가기를 숨긴다. 상단 막대까지 사라지면 화면이 밀리므로 빈 자리를 남긴다.
    func onboardingBackHidden(_ isHidden: Bool) -> some View {
        navigationBarBackButtonHidden(isHidden)
            .toolbar {
                ToolbarItem(placement: .principal) { Color.clear.frame(width: 1, height: 44).accessibilityHidden(true) }
            }
    }

    /// 아래 버튼 자리. 버튼 뒤로 지나가는 내용은 `EdgeFade`로 잦아든다.
    /// 시스템 막대(safeAreaBar)의 흐림은 쓰지 않는다: 어두운 화면에서 뭉개진 내용이 버튼 뒤에 그대로 보인다 (2026-12-19 사용자 지적).
    @ViewBuilder
    func onboardingBottomBar<Bar: View>(fade: CGFloat = 72, @ViewBuilder _ bar: () -> Bar) -> some View {
        let content = VStack(spacing: 10) { bar() }
            .frame(maxWidth: 480)
            .modifier(BarEdges())
            .padding(.top, 10)
            .padding(.bottom, 16)
            .frame(maxWidth: .infinity)
            // 버튼 위 72pt(fade)부터 서서히 녹아들기 시작한다.
            .background { UnlessVibe { EdgeFade(edge: .bottom).padding(.top, -fade).ignoresSafeArea(.container, edges: .bottom) } }
            .modifier(LargeTextBacking())
        if #available(iOS 26.0, *) {
            safeAreaInset(edge: .bottom, spacing: 0) { content }.scrollEdgeEffectHidden(true, for: .bottom)
        } else {
            safeAreaInset(edge: .bottom, spacing: 0) { content }
        }
    }

    /// 화면 위쪽(뒤로 가기 단추가 있는 자리) 뒤로 지나가는 내용이 `EdgeFade`로 잦아든다. 스크롤되는 화면에 붙인다.
    func onboardingTopFade() -> some View { modifier(TopFade()) }

    func onboardingGlass<S: Shape>(in shape: S, selected: Bool = false, isFaded: Bool = false, tint: Color = ReelBrand.accent, isInteractive: Bool = true) -> some View {
        modifier(OnboardingGlass(shape: shape, selected: selected, isFaded: isFaded, tint: tint, isInteractive: isInteractive))
    }
}

/// 유리 조각. 새 느낌의 화면에서는 고른 것이 그 화면의 밝은 색으로 찬다. 그 위의 글자는 짙은 색(`Tone.deep`)으로 쓴다.
private struct OnboardingGlass<S: Shape>: ViewModifier {
    let shape: S
    let selected: Bool
    let isFaded: Bool
    let tint: Color
    let isInteractive: Bool
    @Environment(\.vibe) private var vibe

    func body(content: Content) -> some View {
        let accent = (vibe?.ink ?? tint).opacity(isFaded ? 0.42 : 1)
        if #available(iOS 26.0, *) {
            // 투명 유리는 반 높이 창 안에서 검게 보인다. 어디서나 같은 색으로 보이게 화면 색을 스며들게 한다.
            content.glassEffect((selected ? Glass.regular.tint(accent) : vibe.map { Glass.regular.tint($0.plate) } ?? .regular).interactive(isInteractive), in: shape)
        } else {
            content.background(selected ? AnyShapeStyle(accent) : vibe.map { AnyShapeStyle($0.plate) } ?? AnyShapeStyle(.ultraThinMaterial), in: shape)
        }
    }
}

/// 화면 위·아래 가장자리. 그 뒤로 지나가는 내용이 뒤 배경 흐림으로 부드럽게 흐려지며 사라지고 나타난다.
/// 두 겹이다: (1) 흐림 — 화면 끝으로 갈수록 점점 더 흐려진다(`ProgressiveBlur`). 흐린 곳과 또렷한 곳 사이에 경계가 없다.
/// (2) 바탕색 — 화면 맨 끝에서만 옅게 깔려 내용이 끝에서 잦아든다.
/// 그래서 제목·버튼이 있는 자리에서도 지나가는 내용이 흐릿하게 그대로 비친다
/// (2026-12-20 밤 사용자 지적: "아직도 답답하다, 더 투명하게, 백그라운드 블러로 부드럽게". 그 전에는 흐림 위에 바탕색을 34%+곱하기로 덮어
/// 내용이 거의 보이지 않았다).
struct EdgeFade: View {
    let edge: VerticalEdge
    /// 옅어지는 구간의 높이
    var feather: CGFloat = 96
    /// 옅어지는 구간의 진하기 (0이면 그 구간은 아무것도 덮지 않는다)
    var strength: CGFloat = 1
    @Environment(\.colorScheme) private var scheme
    /// 어두운 화면에서 재질이 바탕을 띄우는 만큼(0…1). 재서 맞춘 값이라, 바탕색이나 재질을 바꾸면 다시 재야 한다.
    private static let lift = 21.0 / 255

    var body: some View {
        GeometryReader { proxy in
            let height = max(proxy.size.height, 1)
            // 옅어지는 구간이 전체에서 차지하는 비율
            let part = min(feather / height, 1)
            // 맨 위에 있을 때(strength 0)는 옅어지는 구간을 건드리지 않는다: 그 자리에 있는 제목이 흐려지거나 옅어지지 않게.
            let start = part * (1 - strength)
            ZStack {
                #if DEBUG
                if ProgressiveBlur.isAvailable {
                    // 개발 빌드에서만 점진 흐림을 비교한다.
                    ProgressiveBlur(edge: edge, start: start, ramp: 1 - start, radius: 6)
                } else {
                    plain
                }
                #else
                plain
                #endif
                // 내용은 흐려지는 것과 함께 바탕색 속으로 천천히 녹아든다. 처음과 끝이 모두 완만한 곡선이라 시작하는 자리가 보이지 않는다.
                LinearGradient(
                    stops: (0...12).map { step in
                        // 안쪽 끝에서 잰 거리 (0…1)
                        let inward = CGFloat(step) / 12
                        // 구간의 3분의 2 지점에서 이미 다 녹는다: 흐려진 덩어리가 보이기 전에 바탕색이 먼저 덮는다.
                        let part = min(max((inward - start) / max(1 - start, 0.01) * 1.5, 0), 1)
                        let eased = part * part * (3 - 2 * part)
                        return .init(color: ReelBrand.background.opacity(0.9 * eased), location: inward)
                    },
                    startPoint: edge == .top ? .bottom : .top, endPoint: edge == .top ? .top : .bottom
                )
                .opacity(strength)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// 예전 방식: 같은 세기의 재질 흐림을 옅게 겹친다. 점점 흐려지는 흐림(`ProgressiveBlur`)을 쓸 수 없을 때만 쓴다.
    private var plain: some View {
        ZStack {
            Rectangle().fill(.ultraThinMaterial)
            if scheme == .dark {
                // 재질은 어두운 바탕을 밝게 띄워서(밝기 17 → 38) 그 자리가 띠처럼 보인다. 띄운 만큼만 빼서 바탕 밝기로 되돌린다.
                Color(white: 1 - Self.lift).blendMode(.plusDarker)
            } else {
                // 밝은 바탕에서는 반대로 재질이 살짝 어둡게 한다(255 → 245). 그만큼 더해서 되돌린다.
                Color(white: 10.0 / 255).blendMode(.plusLighter)
            }
        }
        .compositingGroup()
        .mask {
            VStack(spacing: 0) {
                // 맨 위에 있을 때(strength 0)는 통째로 걷는다. 이 자리만 남겨 두면 바로 아래 제목의 어두운 기운이 흐림에 번져 들어와,
                // 막이 끝나는 자리에 옅은 가로선이 생긴다 (2026-12-22 밤 화면에서 잼).
                if edge == .top { Color.black.opacity(strength) }
                LinearGradient(
                    stops: [.init(color: .black, location: 0), .init(color: .black.opacity(0.94), location: 0.12), .init(color: .black.opacity(0.8), location: 0.26),
                            .init(color: .black.opacity(0.58), location: 0.42), .init(color: .black.opacity(0.36), location: 0.58), .init(color: .black.opacity(0.17), location: 0.74),
                            .init(color: .black.opacity(0.05), location: 0.88), .init(color: .clear, location: 1)],
                    startPoint: edge == .top ? .top : .bottom, endPoint: edge == .top ? .bottom : .top
                )
                .frame(height: feather)
                .opacity(strength)
                if edge == .bottom { Color.black }
            }
        }
    }
}

/// 새 느낌의 화면에서는 보이지 않는 것(단추 뒤의 어두운 막 등)
private struct UnlessVibe<Content: View>: View {
    @ViewBuilder let content: Content
    @Environment(\.vibe) private var vibe
    var body: some View { if vibe == nil { content } }
}

/// 새 느낌에서는 아래 단추가 위의 칸들과 같은 너비로 선다.
private struct BarEdges: ViewModifier {
    @Environment(\.vibe) private var vibe
    func body(content: Content) -> some View { content.padding(.horizontal, vibe == nil ? 20 : VibePageMetrics.edge) }
}

private struct TopFade: ViewModifier {
    /// 내용을 얼마나 올렸는지 (0: 맨 위, 1: 18pt 넘게 올림).
    /// 맨 위에 있을 때는 가릴 것이 없으므로 옅어지는 띠를 치운다. 그대로 두면 제목 윗부분이 흐려진다 (2026-12-19 리뷰).
    @State private var scrolled: CGFloat = 0
    @Environment(\.vibe) private var vibe

    func body(content: Content) -> some View {
        if vibe != nil {
            content.toolbarBackground(.hidden, for: .navigationBar)
        } else if #available(iOS 18.0, *) {
            fade(content, strength: scrolled)
                .onScrollGeometryChange(for: CGFloat.self) { geometry in
                    min(1, max(0, (geometry.contentOffset.y + geometry.contentInsets.top) / 18))
                } action: { _, value in
                    scrolled = value
                }
        } else {
            // 올린 정도를 알 수 없는 iOS 17에서는 위쪽 여백(16pt) 안에서만 옅어지게 해서 제목을 덮지 않는다.
            fade(content, strength: 1, feather: 14)
        }
    }

    @ViewBuilder
    private func fade(_ content: Content, strength: CGFloat, feather: CGFloat = 72) -> some View {
        let faded = content
            .overlay(alignment: .top) {
                GeometryReader { proxy in
                    // 상태 표시줄과 뒤로 가기 단추(검색칸)가 있는 자리는 덮고, 그 아래로 옅어진다.
                    EdgeFade(edge: .top, feather: feather, strength: strength)
                        .frame(height: proxy.safeAreaInsets.top + feather)
                        .offset(y: -proxy.safeAreaInsets.top)
                }
                .allowsHitTesting(false)
            }
            // 시스템이 위쪽 막대에 까는 바탕은 끈다 (겹치면 띠가 생긴다).
            .toolbarBackground(.hidden, for: .navigationBar)
        if #available(iOS 26.0, *) {
            faded.scrollEdgeEffectHidden(true, for: .top)
        } else {
            faded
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
/// 묶음 안의 유리에 크기 효과(scaleEffect)를 걸면 크기는 그대로이고 위치만 밀린다(2026-12-22 녹화로 잼).
/// 그래서 묶음 안에서는 `TapStyle`이 크기를 줄이지 않는다(`isInGlassGroup`). 유리가 스스로 손가락에 반응한다(interactive).
struct GlassGroup<Content: View>: View {
    var spacing: CGFloat = 8
    @ViewBuilder var content: Content
    var body: some View {
        if #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) { content.environment(\.isInGlassGroup, true) }
        } else {
            content
        }
    }
}

private struct InGlassGroupKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    /// 유리 묶음(`GlassGroup`, iOS 26) 안인지. 안에서는 누름 효과가 크기를 줄이지 않는다.
    var isInGlassGroup: Bool {
        get { self[InGlassGroupKey.self] }
        set { self[InGlassGroupKey.self] = newValue }
    }
}

// MARK: 버튼

/// 온보딩의 모든 버튼이 쓰는 눌림 반응. 누르는 순간 살짝 들어가며 톡 울리고, 떼면 튕겨 돌아온다.
/// 유리 묶음(`GlassGroup`) 안에서는 들어가지 않는다: 묶음 안의 유리는 크기 효과를 받으면 줄지 않고 오른쪽 아래로 밀린다
/// (2026-12-22 녹화로 잼: 친구 고르기 얼굴 오른쪽 3.7pt·아래 3.3pt, 로그인 단추 오른쪽 3pt). 그 안의 유리는 스스로 손가락에 반응하므로
/// 흐려짐과 진동만 남긴다(관심사 칩의 `ChipPressStyle`과 같은 원칙).
struct TapStyle: ButtonStyle {
    var scale: CGFloat = 0.95
    /// 스크롤 안의 작은 칩은 끄고, 고른 순간에만 울린다.
    var hasHaptic = true
    /// 손을 뗐을 때 튕기는 정도
    var bounce: Double = 0.5

    func makeBody(configuration: Configuration) -> some View { Pressed(configuration: configuration, style: self) }

    private struct Pressed: View {
        let configuration: Configuration
        let style: TapStyle
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.isInGlassGroup) private var isInGlassGroup

        var body: some View {
            let isPressed = configuration.isPressed
            configuration.label
                .scaleEffect(isPressed && !reduceMotion && !isInGlassGroup ? style.scale : 1)
                .opacity(isPressed ? 0.82 : 1)
                .animation(isPressed ? .easeOut(duration: 0.10) : .spring(duration: 0.38, bounce: style.bounce), value: isPressed)
                .onChange(of: isPressed) { _, pressed in
                    if pressed, style.hasHaptic { UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: 0.8) }
                }
        }
    }
}

/// 화면마다 하나뿐인 강조색 유리 버튼. 아직 넘어갈 수 없으면 옅고, 누르면 Seazon처럼 흔들린다.
/// 다 채운 순간 한 번 튀어 올라 누를 때가 됐다고 알린다. 개발·시연 빌드에서는 길게 누르면 실패 상태를 볼 수 있다(demo).
struct OnboardingPrimaryButton: View {
    let title: String
    var isWide = false
    var showsArrow = true
    /// 글자 앞에 놓는 그림. 있으면 화살표를 그리지 않는다.
    var symbol: String?
    var isBusy = false
    var isReady = true
    var onNotReady: () -> Void = {}
    var demo: [(String, () -> Void)] = []
    let action: () -> Void
    @AppStorage("reel.showDemoButtons") private var showDemoButtons = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.vibe) private var vibe
    @State private var shake: CGFloat = 0
    @State private var isPopping = false

    var body: some View {
        if vibe == nil { plain } else {
            VibePill(button: VibeButton(title: title, isReady: isReady, isBusy: isBusy, onNotReady: onNotReady, demo: demo, action: action))
        }
    }

    private var plain: some View {
        Button {
            if isReady { action(); return }
            Haptic.warning()
            withAnimation(.linear(duration: 0.42)) { shake += 1 }
            onNotReady()
        } label: {
            ZStack {
                HStack(spacing: symbol == nil ? 10 : 8) {
                    if let symbol { Image(systemName: symbol).font(.subheadline.weight(.semibold)) }
                    Text(title).lineLimit(1).minimumScaleFactor(0.6)
                    if showsArrow, !isWide, symbol == nil { Image(systemName: "arrow.right") }
                }
                .opacity(isBusy ? 0 : 1)
                if isBusy { ProgressView().controlSize(.regular).tint(.white) }
            }
            .font(.headline)
            .foregroundStyle(.white)
            .padding(.horizontal, 24)
            .padding(.vertical, 10)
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
        #if DEBUG || REEL_DEMO
        .modifier(DemoMenu(items: showDemoButtons ? demo : []))
        #endif
        .accessibilityLabel(isBusy ? tr("\(title), 진행 중") : title)
        .accessibilityHint(isReady ? "" : tr("먼저 화면의 내용을 채워 주세요"))
    }

    #if DEBUG || REEL_DEMO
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
    #endif
}

struct OnboardingSecondaryLabel: View {
    let title: String
    var isWide = false
    var isBusy = false
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.vibe) private var vibe
    @Environment(\.isSlim) private var slims
    var body: some View {
        // 나란히 선 큰 단추(VibePill)와 함께 작아졌다 커진다.
        let isSlim = slims && !isBusy && !typeSize.isAccessibilitySize
        Text(title)
            .font(isSlim ? .subheadline.weight(.semibold) : .headline)
            .lineLimit(1)
            // 글자를 아주 크게 쓰는 사람에게는 조금 줄여서라도 끝까지 보여 준다("0:15 뒤에 다시 보낼 수…"로 잘렸다).
            .minimumScaleFactor(typeSize.isAccessibilitySize ? 0.5 : 0.8)
            .foregroundStyle(.primary)
            .opacity(isBusy ? 0 : 1)
            .overlay { if isBusy { ProgressView() } }
            .padding(.horizontal, isSlim ? 18 : 22)
            .padding(.vertical, isSlim ? 6 : 10)
            .frame(maxWidth: isWide && !isSlim ? .infinity : nil, minHeight: isSlim ? 40 : vibe == nil ? 50 : 56)
            .contentShape(Capsule())
            .onboardingGlass(in: Capsule())
            .frame(minHeight: isSlim ? 56 : nil, alignment: .bottom)
            .accessibilityLabel(isBusy ? tr("\(title), 진행 중") : title)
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

/// 로그인 버튼. 리퀴드 글래스 캡슐에 회사 마크와 글자를 얹는다 (2026-12-20 밤 사용자: "애플 구글 로그인 리퀴드로 한번 해볼랴").
/// 전에는 회사 규칙대로 흰색·검은색 버튼이었다. 마크는 그대로 둔다: 애플 로고는 글자색, 구글 G는 원래 네 가지 색.
/// 두 버튼의 크기는 같다.
struct ProviderButton: View {
    let provider: AuthProvider
    let title: String
    var isBusy = false
    let action: () -> Void
    @Environment(\.vibe) private var vibe

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if isBusy {
                    ProgressView().tint(vibe?.deep)
                } else {
                    mark.frame(width: 20, height: 20)
                }
                Text(title).lineLimit(1).minimumScaleFactor(0.6)
            }
            .font(.headline)
            .foregroundStyle(vibe?.deep ?? .primary)
            .padding(.horizontal, 20)
            .frame(maxWidth: .infinity, minHeight: 54)
            .contentShape(Capsule())
            .onboardingGlass(in: Capsule(), selected: vibe != nil)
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

/// 자기가 든 화면이 보이는 동안 내비게이션의 밀어서 뒤로 가기를 끄고, 떠나면 다시 켠다.
private struct SwipeBackBlocker: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Controller { Controller() }
    /// 화면이 다시 그려질 때도 다시 끈다. 뒤로 버튼이 숨었다 보이면 시스템이 몸짓을 도로 켤 수 있다.
    func updateUIViewController(_ controller: Controller, context: Context) {
        if controller.viewIfLoaded?.window != nil { controller.setEnabled(false) }
    }

    final class Controller: UIViewController {
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            setEnabled(false)
        }

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            setEnabled(true)
        }

        func setEnabled(_ isEnabled: Bool) {
            guard let navigation = navigationController else { return }
            navigation.interactivePopGestureRecognizer?.isEnabled = isEnabled
            if #available(iOS 26.0, *) { navigation.interactiveContentPopGestureRecognizer?.isEnabled = isEnabled }
        }
    }
}

extension Sequence where Element == String {
    /// 가운뎃점으로 이어 적는다. 줄이 바뀔 때 점이 다음 줄 맨 앞으로 넘어가지 않게 앞 말에 붙여 둔다.
    func dotted() -> String { joined(separator: "\u{00A0}· ") }
}

private struct SwipeBackKeeper: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> Keeper { Keeper() }
    func updateUIViewController(_ controller: Keeper, context: Context) {}

    final class Keeper: UIViewController, UIGestureRecognizerDelegate {
        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            guard let edge = navigationController?.interactivePopGestureRecognizer else { return }
            edge.delegate = self
            edge.isEnabled = true
        }

        func gestureRecognizerShouldBegin(_ gesture: UIGestureRecognizer) -> Bool {
            guard let navigationController else { return false }
            return navigationController.viewControllers.count > 1 && navigationController.transitionCoordinator == nil
        }

        /// 위아래로 넘기는 줄보다 끝을 미는 몸짓이 먼저다.
        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool { true }
    }
}
