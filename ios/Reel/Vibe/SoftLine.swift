import SwiftUI

/// SF Pro Rounded로 쓴 한 줄. 이 글꼴에는 한글·한자·가나가 없어서 시스템은 그 글자만 각진 글꼴로 바꿔 그린다.
/// 그래서 그런 글자는 획의 모서리를 둥글려 영문·숫자와 한 벌로 보이게 한다(`Glyph.softened`).
/// (2026-12-31 사용자, 첫 화면의 문구를 두고: "저 텍스트 중앙 정렬 해보고 폰트를 sf pro rounded로 한번 해봐 딱 저것만")
struct SoftLine {
    /// 글자 크기 100일 때의 모양. 밑줄이 y 0에 온다.
    let path: Path
    let width: CGFloat

    private static func line(_ text: String) -> CTLine {
        let base = UIFont.systemFont(ofSize: 100, weight: .heavy)
        let font = base.fontDescriptor.withDesign(.rounded).map { UIFont(descriptor: $0, size: 100) } ?? base
        let whole = NSMutableAttributedString(string: text, attributes: [.font: font, .kern: -1.4])
        // 영문 바로 뒤에 한글이 붙으면(Reel에서) 두 글자가 닿아 보인다. 그 사이만 조금 벌린다.
        let letters = Array(text.utf16)
        for i in letters.indices.dropLast() where letters[i] != 32 && letters[i + 1] != 32 {
            guard let a = Unicode.Scalar(letters[i]), let b = Unicode.Scalar(letters[i + 1]), isSharp(a) != isSharp(b) else { continue }
            whole.addAttribute(.kern, value: 4, range: NSRange(location: i, length: 1))
        }
        return CTLineCreateWithAttributedString(whole)
    }
    static func width(of text: String) -> CGFloat { CTLineGetTypographicBounds(line(text), nil, nil, nil) }

    /// 글자마다 모양을 다듬느라 시간이 조금 걸린다. 화면을 그리는 도중이 아니라 뒤에서 미리 만든다.
    init(_ text: String) {
        let line = Self.line(text), letters = text as NSString
        var whole = Path()
        for run in CTLineGetGlyphRuns(line) as! [CTRun] {
            let font = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName] as! CTFont
            let range = CTRunGetStringRange(run)
            let isSharp = letters.substring(with: NSRange(location: range.location, length: range.length)).unicodeScalars.contains(where: Self.isSharp)
            for i in 0..<CTRunGetGlyphCount(run) {
                var glyph = CGGlyph(), at = CGPoint.zero
                CTRunGetGlyphs(run, CFRange(location: i, length: 1), &glyph)
                CTRunGetPositions(run, CFRange(location: i, length: 1), &at)
                guard let shape = CTFontCreatePathForGlyph(font, glyph, nil), !shape.isEmpty else { continue }
                if isSharp {
                    let box = shape.boundingBoxOfPath, cell = Glyph.shape
                    let scale = min(0.8, (cell.width - 6) / box.width, (cell.height - 6) / box.height)
                    let into = CGAffineTransform(translationX: -box.minX, y: -box.maxY).concatenating(.init(scaleX: scale, y: -scale)).concatenating(.init(translationX: 3, y: 3))
                    let back = CGAffineTransform(translationX: -3, y: -3).concatenating(.init(scaleX: 1 / scale, y: 1 / scale)).concatenating(.init(translationX: box.minX + at.x, y: -box.maxY - at.y))
                    whole.addPath(Glyph.softened(Path(shape).applying(into).cgPath), transform: back)
                } else {
                    whole.addPath(Path(shape), transform: .init(scaleX: 1, y: -1).concatenating(.init(translationX: at.x, y: -at.y)))
                }
            }
        }
        path = whole
        width = CTLineGetTypographicBounds(line, nil, nil, nil)
    }

    /// 둥근 글꼴에 없는 한글·한자·가나
    private static func isSharp(_ letter: Unicode.Scalar) -> Bool {
        switch letter.value {
        case 0x1100...0x11FF, 0x3040...0x30FF, 0x3130...0x318F, 0x3400...0x9FFF, 0xAC00...0xD7A3: true
        default: false
        }
    }
}

/// 다듬은 줄들을 가운데로 맞춰 그린다. 아직 만드는 중인 줄은 자리만 잡는다.
struct SoftWords: View {
    let lines: [SoftLine?]
    let size: CGFloat

    var body: some View {
        VStack(spacing: size * 0.06) {
            ForEach(lines.indices, id: \.self) { index in
                let unit: CGFloat = size / 100
                (lines[index]?.path ?? Path())
                    .applying(.init(scaleX: unit, y: unit).concatenating(.init(translationX: 0, y: size * 0.94)))
                    .fill()
                    .frame(width: (lines[index]?.width ?? 0) * unit, height: size * 1.18)
            }
        }
    }
}
