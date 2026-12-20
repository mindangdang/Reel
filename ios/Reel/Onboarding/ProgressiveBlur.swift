import SwiftUI
import UIKit

// 비공개 필터는 개발 시각 실험 전용. 배포 구성에는 타입 자체를 컴파일하지 않는다.
#if DEBUG

/// 점점 흐려지는 뒤 배경 흐림. 안쪽 끝에서는 전혀 흐리지 않고, 화면 끝으로 갈수록 조금씩 더 흐려진다.
/// 그래서 "흐린 곳"과 "또렷한 곳" 사이에 경계가 없다 (2026-12-20 밤 사용자 지적: 흐림이 있는 부분과 없는 부분의 경계가 너무 뚜렷하다.
/// 그 전에는 같은 세기의 흐림을 옅게 겹쳤기 때문에, 또렷한 그림 위에 뭉개진 그림이 겹쳐 보이는 띠가 생겼다).
///
/// 주의: 흐림 세기를 자리마다 다르게 하는 기능은 공개된 것이 없어서, 시스템 안쪽의 필터(`variableBlur`)를 이름으로 불러 쓴다.
/// 애플이 자기 앱에서 쓰는 것과 같은 필터이고 여러 앱이 이렇게 쓰지만, 공개 기능이 아니므로 심사에서 문제 삼을 수 있다.
/// `isEnabled`를 false로 바꾸면 이 필터를 쓰지 않고 예전 방식(`EdgeFade`의 재질 흐림)으로 돌아간다. 필터를 찾지 못해도 그렇게 된다.
struct ProgressiveBlur: UIViewRepresentable {
    /// 끄면 공개 기능만 쓰는 예전 방식으로 돌아간다.
    static let isEnabled = true
    static let isAvailable: Bool = {
        #if DEBUG
        // 확인용: `-plainedges YES`로 실행하면 예전 방식으로 보여 준다 (둘을 견줄 때).
        if UserDefaults.standard.bool(forKey: "plainedges") { return false }
        #endif
        return isEnabled && ProgressiveBlurView.makeFilter() != nil
    }()

    let edge: VerticalEdge
    /// 흐려지기 시작하는 자리: 안쪽 끝에서 얼마나 들어와서 시작하는지 (전체 높이에 대한 비율)
    var start: CGFloat = 0
    /// 다 흐려질 때까지의 길이 (전체 높이에 대한 비율)
    var ramp: CGFloat = 1
    /// 가장 흐린 곳의 세기
    var radius: CGFloat = 18

    func makeUIView(context: Context) -> ProgressiveBlurView { ProgressiveBlurView() }

    func updateUIView(_ view: ProgressiveBlurView, context: Context) {
        view.set(edge: edge, start: start, ramp: ramp, radius: radius)
    }
}

final class ProgressiveBlurView: UIVisualEffectView {
    private var key = ""
    private var filter: NSObject?

    init() {
        super.init(effect: UIBlurEffect(style: .regular))
        isUserInteractionEnabled = false
        hideTint()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// 자리마다 세기가 다른 흐림 필터. 찾지 못하면 nil.
    static func makeFilter() -> NSObject? {
        let name = ["CA", "Filter"].joined()
        let maker = NSSelectorFromString(["filter", "With", "Type:"].joined())
        guard let type = NSClassFromString(name) as? NSObject.Type, type.responds(to: maker) else { return nil }
        return type.perform(maker, with: "variableBlur")?.takeUnretainedValue() as? NSObject
    }

    /// 흐림 말고 시스템이 덧칠하는 색(밝게 띄우는 막)은 쓰지 않는다. 색을 바꾸지 않고 흐리게만 한다.
    private func hideTint() {
        for view in subviews.dropFirst() { view.alpha = 0 }
    }

    func set(edge: VerticalEdge, start: CGFloat, ramp: CGFloat, radius: CGFloat) {
        // 스크롤하는 동안 값이 조금씩 바뀌어도 그림을 매번 다시 만들지 않게 몇 단계로만 나눈다.
        let start = (min(max(start, 0), 1) * 40).rounded() / 40, ramp = max((min(ramp, 1) * 40).rounded() / 40, 0.025)
        let new = "\(edge == .top)|\(start)|\(ramp)|\(radius)"
        guard new != key else { return }
        key = new
        guard let filter = Self.makeFilter(), let mask = Self.mask(edge: edge, start: start, ramp: ramp) else { return }
        filter.setValue(radius, forKey: "inputRadius")
        filter.setValue(mask, forKey: "inputMaskImage")
        filter.setValue(true, forKey: "inputNormalizeEdges")
        self.filter = filter
        apply()
    }

    private func apply() {
        guard let filter, let backdrop = subviews.first?.layer else { return }
        backdrop.filters = [filter]
        if let scale = window?.screen.scale { backdrop.setValue(scale, forKey: "scale") }
        hideTint()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        apply()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // 밝은 화면·어두운 화면이 바뀌면 시스템이 안쪽 구성을 다시 만들 수 있다. 그때 필터가 빠져 있으면 다시 넣는다.
        if let backdrop = subviews.first?.layer, (backdrop.filters?.count ?? 0) != 1 || backdrop.filters?.first as? NSObject !== filter { apply() }
        hideTint()
    }

    /// 흐림 세기를 정하는 그림: 불투명할수록 흐리다. 세로로만 바뀌므로 폭은 좁게 만든다 (늘려서 쓴다).
    private static func mask(edge: VerticalEdge, start: CGFloat, ramp: CGFloat) -> CGImage? {
        let height = 256
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let image = UIGraphicsImageRenderer(size: CGSize(width: 4, height: height), format: format).image { context in
            for row in 0..<height {
                // 안쪽 끝에서 잰 거리 (0…1)
                let y = (CGFloat(row) + 0.5) / CGFloat(height)
                let inward = edge == .top ? 1 - y : y
                let part = min(max((inward - start) / ramp, 0), 1)
                // 처음과 끝이 모두 완만한 곡선. 처음에는 아주 천천히 흐려지기 시작한다.
                let eased = part * part * part * (part * (part * 6 - 15) + 10)
                UIColor.black.withAlphaComponent(eased).setFill()
                context.fill(CGRect(x: 0, y: row, width: 4, height: 1))
            }
        }
        return image.cgImage
    }
}

#endif
