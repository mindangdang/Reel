import SwiftUI

/// 채팅방의 선 그림.
enum ChatGlyph: CaseIterable {
    /// 뒤로(홈)
    case back
    /// 약속
    case calendar
    /// 오늘의 일상
    case moments
    /// 음성 메시지
    case voice
}

/// 굵기가 같은 둥근 선으로 그린 그림 하나. 글자 크기 설정을 따라 커진다.
/// 애플 기본 그림(SF Symbols)은 달력·사진의 일부가 까맣게 채워져 있어 나란히 놓으면 무거워 보인다. 사용자가 보낸 인스타그램 DM 화면처럼
/// 가볍게 보이도록 같은 굵기(2pt)로 직접 그렸다(2026-12-22 사용자: "제발 그냥 똑같이 만들라고"). 인스타그램의 그림을 옮긴 것은 아니다.
struct ChatIcon: View {
    let glyph: ChatGlyph
    @ScaledMetric(relativeTo: .title3) private var side: CGFloat = 24

    init(_ glyph: ChatGlyph) { self.glyph = glyph }

    var body: some View { ChatGlyphShape(glyph: glyph).frame(width: side, height: side) }
}

/// 24×24 칸에 그린 모양. 색은 부르는 쪽의 `foregroundStyle`을 따른다.
struct ChatGlyphShape: Shape {
    let glyph: ChatGlyph

    func path(in rect: CGRect) -> Path {
        let unit = min(rect.width, rect.height) / 24
        return drawing.applying(CGAffineTransform(translationX: rect.minX, y: rect.minY).scaledBy(x: unit, y: unit))
    }

    private var drawing: Path {
        switch glyph {
        case .back:
            let lines = Path { path in path.addLines([CGPoint(x: 16.35, y: 3.1), CGPoint(x: 7.65, y: 12), CGPoint(x: 16.35, y: 20.9)]) }
            return Self.line(lines)
        case .calendar:
            let lines = Path { path in
                path.addPath(Self.box(x: 2, y: 3.4, width: 20, height: 18.6, radius: 5.4))
                path.move(to: CGPoint(x: 2, y: 9.4)); path.addLine(to: CGPoint(x: 22, y: 9.4))
                path.move(to: CGPoint(x: 7.4, y: 1.4)); path.addLine(to: CGPoint(x: 7.4, y: 5.2))
                path.move(to: CGPoint(x: 16.6, y: 1.4)); path.addLine(to: CGPoint(x: 16.6, y: 5.2))
            }
            return Self.line(lines).union(Self.dot(16.4, 16, radius: 1.8))
        case .moments:
            // 앞 장이 뒤 장을 가린다. 두 장 사이는 선 굵기만큼 비운다.
            let front = Self.box(x: 7, y: 7, width: 15, height: 15, radius: 4.4)
            let gap = Self.box(x: 4, y: 4, width: 22, height: 22, radius: 6.6)
            let back = Self.line(Self.box(x: 2, y: 2, width: 14.6, height: 14.6, radius: 4.4)).subtracting(gap)
            let hill = Self.ridge([CGPoint(x: 7.4, y: 19.3), CGPoint(x: 10.9, y: 15.9), CGPoint(x: 13.5, y: 18.4), CGPoint(x: 17.7, y: 14.1), CGPoint(x: 21.6, y: 17.7)], radius: 0.9)
            return Self.line(front).union(back).union(Self.line(hill)).union(Self.dot(12, 11.6, radius: 1.35))
        case .voice:
            // 가운데가 가장 긴 다섯 막대
            let bars: [(x: CGFloat, height: CGFloat)] = [(4.2, 4), (8.1, 8), (12, 16), (15.9, 8), (19.8, 4)]
            return Path { path in
                for bar in bars { path.addPath(Self.box(x: bar.x - 1, y: 12 - bar.height / 2, width: 2, height: bar.height, radius: 1)) }
            }
        }
    }

    private static func box(x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat, radius: CGFloat) -> Path {
        RoundedRectangle(cornerRadius: radius, style: .continuous).path(in: CGRect(x: x, y: y, width: width, height: height))
    }

    /// 꺾이는 곳을 둥글린 산등성이 선
    private static func ridge(_ points: [CGPoint], radius: CGFloat) -> Path {
        Path { path in
            path.move(to: points[0])
            for index in 1..<points.count - 1 { path.addArc(tangent1End: points[index], tangent2End: points[index + 1], radius: radius) }
            path.addLine(to: points[points.count - 1])
        }
    }

    private static func dot(_ x: CGFloat, _ y: CGFloat, radius: CGFloat) -> Path {
        Path(ellipseIn: CGRect(x: x - radius, y: y - radius, width: 2 * radius, height: 2 * radius))
    }

    private static func line(_ path: Path) -> Path {
        path.strokedPath(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
    }
}
