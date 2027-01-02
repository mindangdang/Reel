import SwiftUI

/// 채팅방의 유리: 머리줄의 단추와 이름 알약, 약속 막대, 아래 입력창이 함께 쓴다.
/// 사용자가 보낸 화면(인스타그램 DM의 위쪽, 메시지 앱의 입력창)처럼 안쪽은 희고, 가는 테두리가 양옆에서 뚜렷하고 위아래로 갈수록 옅다.
/// 흰 판을 유리 위에 얹는다: 유리에 흰색을 섞기만 하면 색 있는 말풍선이 뒤로 지나갈 때 안쪽과 테두리가 그 색으로 물들고,
/// 보통 유리(.regular)는 그림자가 그 화면의 두 배로 짙다(2026-12-22 시뮬레이터에서 재서 확인). 그래서 맑은 유리(.clear)를 쓴다.
struct ChatGlass<S: InsettableShape>: ViewModifier {
    let shape: S
    /// 누르면 유리가 반응한다. 글을 적는 칸처럼 단추가 아닌 것은 끈다.
    var isInteractive = true
    /// 대화 위에 떠 있는지. 대화와 함께 움직이는 것(ChatIntro의 단추)은 끈다: 그것까지 유리면 머리줄 뒤로 지나갈 때 유리 위에 유리가 된다.
    var isFloating = true
    /// 위아래 테두리의 진하기. 입력창은 위아래까지 옅은 선이 이어지고(0.09), 머리줄은 위아래에서 사라진다(두 화면에서 잰 값).
    var endLine: Double = 0
    @Environment(\.colorScheme) private var scheme
    @Environment(\.chatTheme) private var theme
    private var fill: Color { theme.tone.plate }

    func body(content: Content) -> some View {
        let plate = content.background(fill.opacity(0.94), in: shape)
        if !isFloating {
            plate.overlay { rim(shape, end: endLine, side: 0.26, middle: 0.26) }
        } else if #available(iOS 27.0, *) {
            // iOS 27은 양옆의 선을 스스로 그린다(모양 바깥 0.5pt, 위아래로 갈수록 사라진다). 우리 선까지 다 그으면 두 줄이 되니,
            // 밝은 화면의 위아래에 모자란 만큼만 같은 자리에 더한다(2026-12-22 실제 아이폰과 메시지 앱 화면을 재서 맞춤). 어두운 화면은 위아래도 시스템이 그린다.
            plate.glassEffect(isInteractive ? .clear.interactive() : .clear, in: shape)
                .overlay { if endLine > 0, scheme == .light { rim(shape.inset(by: -0.5), end: endLine, side: endLine, middle: 0) } }
        } else if #available(iOS 26.0, *) {
            plate.glassEffect(isInteractive ? .clear.interactive() : .clear, in: shape).overlay { rim(shape, end: endLine, side: 0.26, middle: 0.26) }
        } else {
            plate.background(.regularMaterial, in: shape).overlay { rim(shape, end: endLine, side: 0.26, middle: 0.26) }
        }
    }

    /// 가는 테두리 한 줄. 진하기는 위아래 끝(end) → 모서리가 끝나는 곳(side) → 옆 한가운데(middle)로 이어진다.
    private func rim(_ shape: some InsettableShape, end: Double, side: Double, middle: Double) -> some View {
        let stops = zip([end, side, middle, side, end], [0, 0.3, 0.5, 0.7, 1]).map { Gradient.Stop(color: .chatInk.opacity($0), location: $1) }
        return shape.strokeBorder(LinearGradient(stops: stops, startPoint: .top, endPoint: .bottom), lineWidth: 0.5).allowsHitTesting(false)
    }
}
