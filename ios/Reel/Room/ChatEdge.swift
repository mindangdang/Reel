import SwiftUI
import UIKit

// 채팅방 위아래 막대 뒤의 흐림 (2026-12-22).
// 사용자: "상단부 요소들 뒤도 저렇게 가려져있는게 싫음", "디엠창 뒤가 저렇게 가려져있는 것도 싫음", "실제 디엠처럼 그대로 따라가".
// 대화가 유리 단추와 입력칸 뒤로 그대로 지나가고, 화면 끝으로 갈수록 점점 흐려지면서 바탕색으로 옅어진다.
// 위쪽의 흐림 세기와 옅어지는 정도는 사용자가 보낸 인스타그램 DM 화면(상태 표시줄 62, 막대 101)을 높이마다 재서 맞췄다.
// 눈대중으로 바꾸지 말고, 바꾸면 다시 잰다.
//
// 다른 방법을 쓰지 않는 까닭
//   iOS 26의 시스템 효과(`safeAreaBar` + `scrollEdgeEffectStyle(.soft)`): 긴 색 말풍선이 막대 뒤를 채우면 밝은 화면인데도
//     위쪽 전체와 유리 단추가 어두운 모양으로 뒤집혔다(시뮬레이터에서 확인).
//   `ProgressiveBlur`: 비공개 필터라 배포에 쓸 수 없다. 여기서는 공개 기능만 쓴다.

/// 대화가 막대 뒤로 지나가며 흐려지는 자리. 막대의 뒤에 깐다.
struct ChatEdge: View {
    let edge: VerticalEdge
    /// 방 테마의 바탕색
    let color: Color
    /// 막대의 높이. 화면 끝의 빈 자리(상태 표시줄, 홈 막대)는 뺀 값이다.
    let bar: CGFloat
    /// 위쪽은 막대보다 이만큼 더 내려와야 한다(부르는 쪽이 아래로 늘린다).
    static let topOverhang: CGFloat = 5
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    /// 화면 시험은 흐림을 끄고 돈다(`-plainedges YES`). 세기를 정하느라 멈춰 둔 애니메이션을 시험 도구가 "아직 움직이는 중"으로 보고, 누를 때마다 1분씩 기다린다.
    private static var isPlain: Bool {
        #if DEBUG
        UserDefaults.standard.bool(forKey: "plainedges")
        #else
        false
        #endif
    }

    var body: some View {
        GeometryReader { proxy in
            let total = max(proxy.size.height, 1)
            let shape = edge == .top ? ChatEdgeShape.top : .bottom
            let wash = reduceTransparency ? shape.solid(total: total) : shape.wash(bar: bar, total: total)
            ZStack {
                if !reduceTransparency, !Self.isPlain {
                    SteppedBlur(edge: edge, steps: shape.blur(bar: bar, total: total))
                }
                LinearGradient(
                    stops: wash.map { .init(color: color.opacity($0.opacity), location: $0.location) },
                    startPoint: edge == .top ? .bottom : .top, endPoint: edge == .top ? .top : .bottom
                )
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// 흐림과 바탕색이 깔리는 모양. 자리는 "안전 영역 끝(상태 표시줄 아래, 홈 막대 위)에서 대화 쪽으로 몇 pt"로 적는다. 화면 끝 쪽은 음수다.
/// 진한 구간은 화면 끝에서 늘 같은 거리에 있다. 막대가 길어지면(약속 막대, 여러 줄 입력칸) 대화 쪽의 옅은 구간만 늘어난다:
/// 비율로 늘렸더니 약속 막대가 생길 때 단추 뒤가 다시 덮였다(독립 리뷰, 2026-12-22).
private struct ChatEdgeShape {
    /// 잰 화면에서 흐려지기 시작하는 자리
    let start: CGFloat
    /// 이 안쪽(화면 끝 쪽)은 막대 높이가 달라져도 그대로다.
    let fixed: CGFloat
    /// 막대보다 대화 쪽으로 더 나가는 길이
    let overhang: CGFloat
    let steps: [(amount: CGFloat, from: CGFloat, to: CGFloat)]
    let washes: [(at: CGFloat, opacity: Double)]

    static let top = ChatEdgeShape(
        start: 106, fixed: 48, overhang: ChatEdge.topOverhang,
        steps: [(0.067, 106, 89), (0.117, 93, 69), (0.183, 72, 39), (0.25, 45, 9)],
        washes: [(106, 0), (48, 0.42), (15, 0.66), (-10, 0.86), (-32, 0.97), (-45, 1)]
    )
    static let bottom = ChatEdgeShape(
        start: 60, fixed: 13, overhang: 0,
        steps: [(0.067, 60, 41), (0.133, 46, 13)],
        washes: [(60, 0), (13, 0.35), (-34, 0.85)]
    )

    /// 잰 자리를 지금 막대에서의 자리(0 = 대화 쪽 끝, 1 = 화면 끝)로 옮긴다.
    private func location(_ at: CGFloat, bar: CGFloat, total: CGFloat) -> CGFloat {
        let inner = bar + overhang
        let stretched = at <= fixed ? at : fixed + (at - fixed) * max(inner - fixed, 0) / (start - fixed)
        return min(max((inner - stretched) / total, 0), 1)
    }

    func blur(bar: CGFloat, total: CGFloat) -> [BlurStep] {
        steps.map { BlurStep(amount: $0.amount, from: location($0.from, bar: bar, total: total), to: location($0.to, bar: bar, total: total)) }
    }

    /// 바탕색이 얼마나 진하게 깔리는지
    func wash(bar: CGFloat, total: CGFloat) -> [(location: CGFloat, opacity: Double)] {
        washes.map { (location($0.at, bar: bar, total: total), $0.opacity) }
    }

    /// "투명도 줄이기"를 켠 사람에게는 흐림 없이 바탕색으로 덮는다.
    func solid(total: CGFloat) -> [(location: CGFloat, opacity: Double)] { [(0, 0), (min(24 / total, 1), 1)] }
}

/// 흐림 한 겹: 세기(0…1, 시스템 기본 흐림이 1)와 나타나기 시작하는 자리, 다 나타나는 자리(0 = 대화 쪽 끝, 1 = 화면 끝).
private struct BlurStep: Equatable {
    let amount: CGFloat
    let from: CGFloat
    let to: CGFloat
}

/// 세기가 다른 배경 흐림을 겹쳐서, 경계 없이 점점 더 흐려지게 한다.
private struct SteppedBlur: UIViewRepresentable {
    let edge: VerticalEdge
    let steps: [BlurStep]

    func makeUIView(context: Context) -> SteppedBlurView { SteppedBlurView(edge: edge, steps: steps) }
    func updateUIView(_ view: SteppedBlurView, context: Context) { view.steps = steps }
    static func dismantleUIView(_ view: SteppedBlurView, coordinator: ()) { view.stop() }
}

private final class SteppedBlurView: UIView {
    /// 겹의 자리. 막대 높이가 달라지면 바뀐다(겹의 수와 세기는 그대로다).
    var steps: [BlurStep] { didSet { if steps != oldValue { setNeedsLayout() } } }
    private let edge: VerticalEdge
    private let panes: [(view: UIVisualEffectView, mask: FadeMask)]
    private var animators: [UIViewPropertyAnimator] = []

    init(edge: VerticalEdge, steps: [BlurStep]) {
        self.edge = edge
        self.steps = steps
        panes = steps.map { _ in (UIVisualEffectView(effect: nil), FadeMask(edge: edge)) }
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        for (index, pane) in panes.enumerated() {
            // 흐림에는 밝은 것과 어두운 것뿐이라 중간 밝기의 색 바탕이 한쪽으로 물든다. 번갈아 겹쳐서 색이 그대로 남게 한다(2026-12-31).
            pane.view.overrideUserInterfaceStyle = index % 2 == 0 ? .light : .dark
            pane.view.mask = pane.mask
            addSubview(pane.view)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(startSoon), name: UIApplication.willEnterForegroundNotification, object: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    // 정리 함수가 불리지 않고 사라지는 때를 위한 마지막 안전망(아래 `stop` 참고)
    deinit { MainActor.assumeIsolated { animators.forEach { $0.stopAnimation(true) } } }

    override func layoutSubviews() {
        super.layoutSubviews()
        for (pane, step) in zip(panes, steps) {
            // 각 겹은 자기 자리부터 화면 끝까지만 차지한다.
            let skipped = bounds.height * step.from
            pane.view.frame = CGRect(x: 0, y: edge == .top ? 0 : skipped, width: bounds.width, height: bounds.height - skipped)
            pane.mask.frame = pane.view.bounds
            pane.mask.ramp = step.from < 1 ? min(max((step.to - step.from) / (1 - step.from), 0), 1) : 1
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { stop() } else { startSoon() }
    }

    /// 화면에 붙는 그 순간에 세기를 정하면 애니메이션이 바로 끝나 버려 가장 센 흐림이 된다. 한 박자 뒤에 정한다.
    @objc private func startSoon() {
        DispatchQueue.main.async { [weak self] in self?.start() }
    }

    /// 시스템의 배경 흐림에는 세기 값이 없다. "흐림이 켜지는 애니메이션"을 원하는 만큼만 진행시키고 멈춰 둬서 세기를 정한다.
    private func start() {
        stop()
        guard window != nil else { return }
        for (pane, step) in zip(panes, steps) {
            let view = pane.view
            let animator = UIViewPropertyAnimator(duration: 1, curve: .linear) { view.effect = UIBlurEffect(style: .regular) }
            // 이것이 없으면 앱을 나갔다 왔을 때 애니메이션이 끝까지 가 버린다.
            animator.pausesOnCompletion = true
            animator.fractionComplete = step.amount
            animators.append(animator)
        }
    }

    /// 멈춰 둔 애니메이션을 그대로 놓아 버리면 앱이 꺼진다. 화면에서 빠질 때 반드시 끝낸다.
    /// 끝내면 효과가 가장 센 값으로 남으므로, 다시 붙을 때 잠깐 보이지 않게 함께 비운다.
    func stop() {
        animators.forEach { $0.stopAnimation(true) }
        animators = []
        panes.forEach { $0.view.effect = nil }
    }
}

/// 대화 쪽 끝에서는 비어 있고 `ramp`(0…1) 자리부터 다 보이는 가림막
private final class FadeMask: UIView {
    var ramp: CGFloat = 1 {
        didSet { if ramp != oldValue { (self.layer as? CAGradientLayer)?.locations = [0, ramp as NSNumber] } }
    }

    override class var layerClass: AnyClass { CAGradientLayer.self }

    init(edge: VerticalEdge) {
        super.init(frame: .zero)
        guard let gradient = self.layer as? CAGradientLayer else { return }
        gradient.colors = [UIColor.clear.cgColor, UIColor.black.cgColor]
        gradient.locations = [0, 1]
        gradient.startPoint = CGPoint(x: 0.5, y: edge == .top ? 1 : 0)
        gradient.endPoint = CGPoint(x: 0.5, y: edge == .top ? 0 : 1)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
}
