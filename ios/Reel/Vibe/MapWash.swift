import SwiftUI

/// 지도 위쪽의 글이 읽히도록, 바탕색이 지도 속으로 아주 길고 옅게 스며든다. 띠처럼 끊기는 자리가 없다.
struct MapWash: View {
    var height: CGFloat = 300
    @Environment(\.vibe) private var vibe
    @Environment(\.dynamicTypeSize) private var typeSize
    var body: some View {
        LinearGradient(stops: (0...16).map { i in
            let at = Double(i) / 16
            return .init(color: (vibe ?? .teal).ground.opacity(0.96 * (1 - ease((at - 0.42) / 0.58))), location: at)
        }, startPoint: .top, endPoint: .bottom)
        .frame(height: typeSize.isAccessibilitySize ? height * 1.5 : height)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
