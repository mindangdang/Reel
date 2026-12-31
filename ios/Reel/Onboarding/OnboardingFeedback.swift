import SwiftUI

/// 온보딩 글은 한국어 원문을 열쇠로 Onboarding.xcstrings에서 찾는다. 새 문구를 쓰면 그 파일에도 10개 언어를 넣는다.
func tr(_ key: String.LocalizationValue) -> String { String(localized: key, table: "Onboarding", bundle: AppLanguage.shared.bundle, locale: AppLanguage.shared.locale) }

/// 사진 위에 얹는 확인 표시. 파란 원이 조용히 떠오르고, 그 위에 체크가 한 획으로 그려진다.
/// 유리 효과는 커지는 동안 모양이 튀어서 쓰지 않는다 (2026-12-18 사용자 요청: 등장이 자연스럽게).
struct GlassCheck: View {
    var size: CGFloat = 56
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.vibe) private var vibe
    @State private var isShown = false
    @State private var drawn: CGFloat = 0

    var body: some View {
        CheckStroke()
            .trim(from: 0, to: drawn)
            .stroke(vibe?.deep ?? .white, style: StrokeStyle(lineWidth: size * 0.08, lineCap: .round, lineJoin: .round))
            .frame(width: size * 0.38, height: size * 0.28)
            .frame(width: size, height: size)
            .background(vibe?.ink ?? ReelBrand.accent, in: Circle())
            .overlay { Circle().strokeBorder(.white.opacity(0.25), lineWidth: 1) }
            .shadow(color: .black.opacity(0.28), radius: 10, y: 4)
            .scaleEffect(isShown ? 1 : 0.8)
            .opacity(isShown ? 1 : 0)
            .onAppear {
                guard !reduceMotion else { isShown = true; drawn = 1; return }
                withAnimation(.smooth(duration: 0.4)) { isShown = true }
                withAnimation(.easeOut(duration: 0.34).delay(0.22)) { drawn = 1 }
            }
            .accessibilityHidden(true)
    }
}

private struct CheckStroke: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY + rect.height * 0.55))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.36, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        return path
    }
}
