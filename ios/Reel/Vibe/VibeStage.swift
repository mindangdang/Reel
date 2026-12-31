import SwiftUI

// 새 느낌의 화면 틀. 바탕색, 뒤로 단추, 아래 단추, 진행 막대는 단계가 바뀌어도 제자리에 있고, 가운데 내용만 한 줄기로 바뀐다.
// 쓰는 법: 단계 화면은 VibePage로 만들고, 그 바깥을 VibeStage가 감싼다.

/// 아래 단추 하나. 덜 채웠으면(isReady가 거짓) 투명한 유리이고, 다 채우면 밝은 색이 차오른다.
struct VibeButton {
    var title: String
    var isReady = true
    var isBusy = false
    var isDisabled = false
    var onNotReady: () -> Void = {}
    /// 개발·시연 빌드에서 길게 누르면 보이는 실패 상태들
    var demo: [(String, () -> Void)] = []
    let action: () -> Void
}

/// 왼쪽 위의 단추
struct VibeBack {
    var symbol = "chevron.left"
    var label: String?
    /// 비우면 한 단계 뒤로 간다.
    var action: (() -> Void)?
    var isHidden = false
    /// 왼쪽 끝을 밀어서 뒤로 갈 수 있는지
    var swipes = true
}

/// 단계 화면이 바깥 틀에 알려 주는 것
struct VibeReport: Equatable {
    var id: String
    /// 비우면 아래 단추 자리를 비워 둔다(만드는 중 등).
    var primary: VibeButton?
    var secondary: VibeButton?
    var progress: CGFloat?
    var tone: Tone?
    var back = VibeBack()

    static func == (a: Self, b: Self) -> Bool {
        func same(_ x: VibeButton?, _ y: VibeButton?) -> Bool {
            x?.title == y?.title && x?.isReady == y?.isReady && x?.isBusy == y?.isBusy && x?.isDisabled == y?.isDisabled && x?.demo.count == y?.demo.count
        }
        return a.id == b.id && same(a.primary, b.primary) && same(a.secondary, b.secondary) && a.progress == b.progress && a.tone == b.tone
            && a.back.symbol == b.back.symbol && a.back.label == b.back.label && a.back.isHidden == b.back.isHidden && a.back.swipes == b.back.swipes
    }
}

private struct VibeReportKey: PreferenceKey {
    static let defaultValue: [VibeReport] = []
    static func reduce(value: inout [VibeReport], nextValue: () -> [VibeReport]) { value += nextValue() }
}

private struct VibePageKey: EnvironmentKey { static let defaultValue = "" }
extension EnvironmentValues {
    /// 지금 그리는 단계의 이름. 물러나는 화면과 들어오는 화면을 가린다.
    var vibePage: String {
        get { self[VibePageKey.self] }
        set { self[VibePageKey.self] = newValue }
    }
}

// MARK: - 틀

struct VibeStage<Page: View>: View {
    /// 단계의 이름. 바뀌면 화면이 바뀐다.
    let id: String
    let tone: Tone
    /// 몇 번째 화면인지. 늘면 앞으로, 줄면 뒤로 간 것이다.
    var depth = 0
    /// 뒤로 갈 곳. 없으면 뒤로 단추와 밀기를 두지 않는다.
    var onBack: (() -> Void)?
    @ViewBuilder var page: Page
    @Environment(\.accessibilityReduceMotion) private var calm
    @State private var reports: [VibeReport] = []
    /// 새 화면이 제 단추를 알려 줄 때까지 앞 화면의 것을 그대로 둔다.
    @State private var kept: VibeReport?
    @State private var way: CGFloat = 1
    /// 왼쪽 끝에서 민 거리. 전화가 오는 등 손짓이 끊겨도 저절로 0으로 돌아온다.
    @GestureState(reset: { pull, transaction in
        // 화면이 넘어갈 만큼 밀었으면 바로, 덜 밀었으면 부드럽게 돌아온다.
        if pull <= 90 { transaction.animation = .smooth(duration: 0.35) }
    }) private var pull: CGFloat = 0

    private var report: VibeReport? { reports.last { $0.id == id } ?? kept }
    private var shown: Tone { reports.last { $0.id == id }?.tone ?? tone }

    var body: some View {
        ZStack {
            page
                .environment(\.vibePage, id)
                .id(id)
                .transition(.asymmetric(insertion: .identity, removal: .opacity.animation(.easeOut(duration: 0.18))))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .offset(x: calm ? 0 : pull * 0.4)
        .opacity(1 - Double(min(pull, 160)) / 260)
        .safeAreaInset(edge: .bottom, spacing: 0) { VibeFooter(report: report) }
        .overlay(alignment: .topLeading) { backButton }
        .overlay(alignment: .leading) { edge }
        .background { Ground(tone: shown).ignoresSafeArea() }
        .environment(\.riseWay, way)
        .environment(\.vibe, shown)
        .tint(shown.ink)
        .foregroundStyle(.white)
        .animation(.smooth(duration: 0.95), value: shown)
        .animation(.smooth(duration: 0.4), value: id)
        .onChange(of: depth) { old, new in way = new >= old ? 1 : -1 }
        .onPreferenceChange(VibeReportKey.self) { new in
            MainActor.assumeIsolated {
                reports = new
                if let mine = new.last(where: { $0.id == id }) { kept = mine }
            }
        }
        .preferredColorScheme(.dark)
        .accessibilityAction(.escape) { goBack() }
    }

    private var canGoBack: Bool { report.map { !$0.back.isHidden && ($0.back.action != nil || onBack != nil) } ?? false }

    private func goBack() {
        guard canGoBack else { return }
        if let action = report?.back.action { action() } else { onBack?() }
    }

    @ViewBuilder private var backButton: some View {
        if canGoBack, let back = report?.back {
            Button {
                Haptic.light()
                goBack()
            } label: {
                Image(systemName: back.symbol)
                    .font(.system(size: 17, weight: .semibold))
                    .contentTransition(.symbolEffect(.replace))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
                    .modifier(ClearGlass(shape: Circle()))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(back.label ?? tr("뒤로"))
            .padding(.leading, VibePageMetrics.edge)
            .padding(.top, 4)
            .transition(.opacity)
        }
    }

    /// 왼쪽 끝을 밀면 뒤로 간다. 시스템과 같은 손짓이다.
    @ViewBuilder private var edge: some View {
        if canGoBack, report?.back.swipes == true, report?.back.action == nil {
            Color.clear
                .frame(width: 20)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 8)
                        .updating($pull) { value, pull, _ in pull = max(0, value.translation.width) }
                        .onEnded { value in
                            guard value.translation.width > 90 || value.predictedEndTranslation.width > 220 else { return }
                            Haptic.light()
                            goBack()
                        }
                )
                .padding(.top, 60)
                .accessibilityHidden(true)
        }
    }
}

enum VibePageMetrics {
    /// 좌우 여백, 칸 사이, 큰 글자 단의 너비, 사진 칸의 모서리
    static let edge: CGFloat = 16
    static let gap: CGFloat = 7
    static let side: CGFloat = 72
    static let corner: CGFloat = 28
}

// MARK: - 단계 화면

/// 위에 가운데 글 두세 줄, 그 아래는 화면을 꽉 채우는 내용.
struct VibePage<Content: View>: View {
    let title: String
    var caption = ""
    var isWarning = false
    /// 내용이 스스로 스크롤하는지 (관심사처럼 긴 목록)
    var scrolls = false
    var primary: VibeButton?
    var secondary: VibeButton?
    var progress: CGFloat?
    var tone: Tone?
    var back = VibeBack()
    @ViewBuilder var content: Content
    @Environment(\.vibePage) private var id

    var body: some View {
        GeometryReader { proxy in
            if scrolls {
                VStack(spacing: 14) {
                    header
                    content.frame(maxHeight: .infinity)
                }
            } else {
                ScrollView {
                    VStack(spacing: 14) {
                        header
                        content
                            .frame(maxHeight: .infinity)
                            .padding(.horizontal, VibePageMetrics.edge)
                    }
                    .padding(.bottom, 14)
                    .frame(maxWidth: .infinity, minHeight: proxy.size.height)
                }
                .scrollBounceBehavior(.basedOnSize)
                .scrollDismissesKeyboard(.interactively)
                .scrollIndicators(.hidden)
            }
        }
        .preference(key: VibeReportKey.self, value: [VibeReport(id: id, primary: primary, secondary: secondary, progress: progress, tone: tone, back: back)])
    }

    private var header: some View {
        VibeHeader(title: title, caption: caption, isWarning: isWarning)
            .padding(.top, 4)
    }
}

/// 화면 위쪽 가운데 글. 큰 글자가 뼈대를 맡으므로 여기는 조용히 읽히게 한다.
struct VibeHeader: View {
    let title: String
    var caption = ""
    var isWarning = false
    /// 뒤로 단추와 나란히 서는 화면에서는 단추 높이만큼 자리를 지킨다.
    var minHeight: CGFloat = 58
    /// 양옆에 비워 두는 자리. 단추가 옆에 없으면 줄인다.
    var side: CGFloat = 62
    @Environment(\.vibe) private var vibe

    /// 두 문장이면 문장마다 줄을 나눈다. 한 줄로 길게 늘어서면 뒤로 단추에 닿는다.
    private var lines: String {
        guard caption.count > 20, !caption.contains("\n"), let end = caption.range(of: ". ") else { return caption }
        return caption.replacingCharacters(in: end, with: ".\n")
    }

    var body: some View {
        VStack(spacing: 3) {
            Text(title)
                .font(.title3.weight(.bold))
                .accessibilityAddTraits(.isHeader)
                .id(title)
                .transition(.blurReplace)
            if !caption.isEmpty {
                (isWarning ? Text(Image(systemName: "exclamationmark.circle.fill")) + Text(" ") + Text(lines) : Text(lines))
                    .font(.subheadline.weight(isWarning ? .bold : .medium))
                    .foregroundStyle(isWarning ? vibe?.ink ?? .white : .white)
                    .accessibilityLabel(caption)
                    .id(caption)
                    .transition(.blurReplace)
            }
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .animation(.smooth(duration: 0.35), value: title)
        .animation(.smooth(duration: 0.35), value: caption)
        .rise(0, distance: 36)
        .padding(.horizontal, side)
        .frame(maxWidth: .infinity, minHeight: minHeight)
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .announcesWarning(isWarning ? caption : nil)
    }
}

// MARK: - 아래 단추

private struct VibeFooter: View {
    let report: VibeReport?
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
        VStack(spacing: 14) {
            GlassGroup(spacing: 0) {
                layout {
                    if let second = report?.secondary {
                        VibePill(button: second, isStrong: false)
                            .fixedSize(horizontal: !typeSize.isAccessibilitySize, vertical: false)
                            .transition(.opacity)
                    }
                    if let first = report?.primary {
                        VibePill(button: first, isStrong: true).transition(.opacity)
                    } else {
                        Color.clear.frame(height: 56)
                    }
                }
            }
            if let progress = report?.progress { VibeProgress(progress: progress) }
        }
        .frame(maxWidth: 480)
        .padding(.horizontal, VibePageMetrics.edge)
        .padding(.top, 4)
        .padding(.bottom, 8)
        .animation(.smooth(duration: 0.35), value: report)
        .dynamicTypeSize(...DynamicTypeSize.accessibility3)
    }
}

/// 얇은 진행 막대. 단계가 바뀌면 한 칸 자란다.
private struct VibeProgress: View {
    let progress: CGFloat
    @Environment(\.vibe) private var vibe

    var body: some View {
        Capsule()
            .fill(.white.opacity(0.22))
            .overlay {
                GeometryReader { proxy in
                    Capsule().fill(vibe?.ink ?? .white).frame(width: proxy.size.width * progress)
                }
            }
            .frame(height: 4)
            .padding(.horizontal, 4)
            .animation(.smooth(duration: 0.8), value: progress)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(tr("가입 진행 \(Int(progress * 100))퍼센트"))
    }
}

/// 알약 단추. 강한 것은 밝은 색이, 곁 단추와 아직 못 누르는 단추는 화면보다 조금 밝은 색이 스민 유리다. 지도 위에서도 글자가 읽힌다.
struct VibePill: View {
    let button: VibeButton
    var isStrong = true
    @Environment(\.vibe) private var vibe
    @AppStorage("reel.showDemoButtons") private var showDemoButtons = true
    @State private var shake: CGFloat = 0

    var body: some View {
        let tone = vibe ?? .blue
        let isFilled = isStrong && button.isReady
        Button {
            if button.isReady { button.action(); return }
            Haptic.warning()
            withAnimation(.linear(duration: 0.42)) { shake += 1 }
            button.onNotReady()
        } label: {
            ZStack {
                Text(button.title)
                    .lineLimit(1)
                    .minimumScaleFactor(0.6)
                    .id(button.title)
                    .transition(.blurReplace)
                    .opacity(button.isBusy ? 0 : 1)
                if button.isBusy { ProgressView().tint(tone.deep) }
            }
            .font(.headline)
            .foregroundStyle(isFilled ? tone.deep : .white)
            .padding(.horizontal, 22)
            .frame(maxWidth: isStrong ? .infinity : nil, minHeight: 56)
            .contentShape(Capsule())
            .modifier(PillGlass(fill: isFilled ? tone.ink : tone.plate))
        }
        .buttonStyle(TapStyle(bounce: 0))
        .modifier(ProfileSetupNextButtonShakeEffect(animatableData: shake))
        .allowsHitTesting(!button.isBusy)
        .disabled(button.isDisabled)
        .opacity(button.isDisabled ? 0.5 : 1)
        #if DEBUG || REEL_DEMO
        .modifier(DemoChoices(items: showDemoButtons ? button.demo : []))
        #endif
        .accessibilityLabel(button.isBusy ? tr("\(button.title), 진행 중") : button.title)
        .accessibilityHint(button.isReady ? "" : tr("먼저 화면의 내용을 채워 주세요"))
        .onChange(of: button.isReady) { _, ready in if ready { Haptic.light() } }
    }

    #if DEBUG || REEL_DEMO
    private struct DemoChoices: ViewModifier {
        let items: [(String, () -> Void)]
        func body(content: Content) -> some View {
            if items.isEmpty { content } else {
                content.contextMenu { ForEach(items.indices, id: \.self) { i in Button("시연: \(items[i].0)", action: items[i].1) } }
            }
        }
    }
    #endif
}

private struct PillGlass: ViewModifier {
    let fill: Color?
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.glassEffect((fill.map { Glass.regular.tint($0) } ?? .clear).interactive(), in: .capsule)
        } else {
            content.background(fill ?? .white.opacity(0.16), in: Capsule())
        }
    }
}

/// 떠 있는 작은 단추의 투명한 유리
struct ClearGlass<S: Shape>: ViewModifier {
    let shape: S
    var isInteractive = true
    /// 사진 위에서는 흰 글자가 읽히게 어둡게 눌러 준다.
    var shade = 0.0
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.glassEffect((shade > 0 ? Glass.clear.tint(.black.opacity(shade)) : .clear).interactive(isInteractive), in: shape)
        } else {
            content.background(shade > 0 ? Color.black.opacity(shade + 0.1) : .white.opacity(0.16), in: shape)
        }
    }
}

// MARK: - 칸

/// 사진 칸과 같은 모양의 둥근 칸
struct VibeTile<Content: View>: View {
    var fill: Color?
    @ViewBuilder var content: Content
    @Environment(\.vibe) private var vibe
    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(fill ?? (vibe ?? .blue).well)
            .clipShape(RoundedRectangle(cornerRadius: VibePageMetrics.corner, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: VibePageMetrics.corner, style: .continuous))
    }
}

/// 바뀌는 기호. 앞 기호가 다 옅어진 다음에 새 기호가 나온다. 시스템의 기호 바꾸기는 오그라들고 튀어나와서 쓰지 않는다(`PickMark`와 같은 까닭).
struct SwapSymbol: View {
    let name: String

    var body: some View {
        ZStack {
            Image(systemName: name)
                .id(name)
                .transition(.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.24).delay(0.12)), removal: .opacity.animation(.easeOut(duration: 0.1))))
        }
    }
}

/// 칸 오른쪽의 동그란 표시(빼기, 고르기, 보냄, 열기). 주인공은 이름과 글이라 표시는 은은하게 둔다. 사진 위에서는 유리다.
struct TileMark: View {
    let symbol: String
    /// 밝게 찬 칸 위에 있을 때
    var isLit = false
    var isOnPhoto = false
    @Environment(\.vibe) private var vibe

    var body: some View {
        let tone = vibe ?? .blue, color = isOnPhoto ? .white : isLit ? tone.deep : tone.ink
        let mark = SwapSymbol(name: symbol)
            .font(.system(size: 14, weight: .bold))
            .foregroundStyle(color)
            .frame(width: 36, height: 36)
        Group {
            if isOnPhoto {
                mark.modifier(ClearGlass(shape: Circle(), isInteractive: false, shade: 0.3))
            } else {
                mark.background(color.opacity(isLit ? 0.13 : 0.16), in: Circle())
            }
        }
        .accessibilityHidden(true)
    }
}

/// 양옆의 큰 글자와 그 사이의 칸들. 확정 화면과 같은 뼈대다.
struct VibePoster<Center: View>: View {
    let left: String
    var right = ""
    var side: CGFloat = VibePageMetrics.side
    /// 기다리는 동안 켜고 끄면 양옆 글자가 번갈아 늘어난다.
    var breath: Bool?
    var minHeight: CGFloat = 200
    @ViewBuilder var center: Center

    var body: some View {
        HStack(spacing: 12) {
            if !left.isEmpty { Letters(word: left, weights: wave(left, 0, breath ?? false)).frame(width: side) }
            center.frame(maxWidth: .infinity, maxHeight: .infinity)
            if !right.isEmpty { Letters(word: right, weights: wave(right, 1, breath ?? false)).frame(width: side) }
        }
        .frame(minHeight: minHeight, maxHeight: .infinity)
    }
}

private func wave(_ word: String, _ shift: Int, _ breath: Bool) -> [CGFloat] {
    word.indices.enumerated().map { ($0.offset + shift) % 2 == 0 && breath ? 1.7 : 1 }
}

/// 기다리는 동안 큰 글자가 숨 쉬듯 번갈아 늘어난다. 동작 줄이기에서는 가만히 있는다.
struct Breathing: ViewModifier {
    let isOn: Bool
    @Binding var phase: Bool
    @Environment(\.accessibilityReduceMotion) private var calm
    func body(content: Content) -> some View {
        content.task(id: isOn) {
            guard isOn, !calm else {
                withAnimation(.smooth(duration: 0.8)) { phase = false }
                return
            }
            while !Task.isCancelled {
                withAnimation(.smooth(duration: 1.0)) { phase.toggle() }
                try? await Task.sleep(for: .seconds(0.85))
            }
        }
    }
}

/// 큰 글자처럼 굵은 획으로 그린 얼굴. 사진이 들어올 자리를 알린다. smile이 1이면 웃고, 0이면 무표정이다.
struct FaceMark: Shape {
    var smile: CGFloat = 1
    var animatableData: CGFloat {
        get { smile }
        set { smile = newValue }
    }
    func path(in rect: CGRect) -> Path {
        let w = min(rect.width, rect.height), c = CGPoint(x: rect.midX, y: rect.midY), eye = w * 0.24
        var path = Path()
        for x in [-eye, eye] {
            path.move(to: CGPoint(x: c.x + x, y: c.y - w * 0.27))
            path.addLine(to: CGPoint(x: c.x + x, y: c.y - w * 0.09))
        }
        path.move(to: CGPoint(x: c.x - w * 0.27, y: c.y + w * 0.17))
        path.addQuadCurve(to: CGPoint(x: c.x + w * 0.27, y: c.y + w * 0.17), control: CGPoint(x: c.x, y: c.y + w * (0.17 + 0.34 * smile)))
        return path
    }
}

// MARK: - 긴 목록

/// 묶음의 이름이 읽기 편한 크기의 큰 글자로 위에 있고, 그 아래를 내용이 화면 너비로 채운다.
struct VibeSection<Content: View>: View {
    let word: String
    let label: String
    var hint = ""
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .lastTextBaseline, spacing: 12) {
                Letters(word: word, axis: .horizontal, gap: 3, isStill: true)
                    .frame(maxWidth: min(CGFloat(word.count) * 46, 300))
                    .frame(height: 50)
                    .alignmentGuide(.lastTextBaseline) { $0[.bottom] - 4 }
                if !hint.isEmpty { Text(hint).font(.subheadline.weight(.semibold)).fixedSize(horizontal: false, vertical: true) }
            }
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }
}

/// 스크롤하는 내용이 위아래 끝에서 부드럽게 옅어진다. 아래 단추 뒤로는 비치지 않는다.
struct SoftEnds: ViewModifier {
    func body(content: Content) -> some View {
        content.mask {
            VStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom).frame(height: 18)
                Color.black
                LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom).frame(height: 26)
            }
        }
    }
}

/// 새 느낌의 화면 위에 뜨는 창. 색을 줄 위에서 한 걸음 옮긴 바탕이다. 가입 뒤 화면에서 열면 예전 모양 그대로다.
struct VibeSheet: ViewModifier {
    @Environment(\.vibe) private var vibe
    func body(content: Content) -> some View {
        if let tone = vibe?.sheet {
            content
                .foregroundStyle(.white)
                .tint(tone.ink)
                .environment(\.vibe, tone)
                .environment(\.riseWay, 1)
                .presentationBackground { Ground(tone: tone) }
                .preferredColorScheme(.dark)
        } else {
            content
        }
    }
}
