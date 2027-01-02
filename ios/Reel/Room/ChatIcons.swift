import SwiftUI

/// 채팅방의 선 그림.
enum ChatGlyph: CaseIterable {
    /// 뒤로
    case back
    /// 음성 메시지
    case voice
}

/// 굵기가 같은 둥근 선으로 그린 그림 하나. 글자 크기 설정을 따라 커진다.
/// 사용자가 보낸 인스타그램 DM 화면처럼 가볍게 보이도록 같은 굵기(2pt)로 직접 그렸다(2026-12-22 사용자: "제발 그냥 똑같이 만들라고"). 인스타그램의 그림을 옮긴 것은 아니다.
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

    private static func line(_ path: Path) -> Path {
        path.strokedPath(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
    }
}

/// 만나는 날이 적힌 달력 한 장. 선으로 그린 달력과 그 옆의 점을 대신한다 (2027-01-01 사용자: "아이콘이 못생김").
/// 무슨 날인지 그림만 보고 알 수 있고, 내가 할 일이 남았으면 종이가 테마의 밝은 색으로 바뀐다.
struct DayIcon: View {
    let day: Date
    let theme: ChatTheme
    var isCalling = false
    @ScaledMetric(relativeTo: .title3) private var side: CGFloat = 26

    var body: some View {
        let round = side * 0.29, paper = isCalling ? theme.accent : Color.chatInk
        VStack(spacing: side * 0.065) {
            UnevenRoundedRectangle(topLeadingRadius: round, topTrailingRadius: round, style: .continuous)
                .fill(paper)
                .frame(height: side * 0.2)
            UnevenRoundedRectangle(bottomLeadingRadius: round, bottomTrailingRadius: round, style: .continuous)
                .fill(paper)
                .overlay {
                    Text(verbatim: "\(Calendar.current.component(.day, from: day))")
                        .font(.system(size: side * 0.6, weight: .heavy))
                        .monospacedDigit()
                        .kerning(-0.4)
                        .foregroundStyle(theme.onColor)
                        .fixedSize()
                        .offset(y: -side * 0.02)
                }
        }
        .frame(width: side, height: side)
        .animation(.smooth(duration: 0.5), value: isCalling)
    }
}
