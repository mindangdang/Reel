import CoreText
import SwiftUI

// 화면의 뼈대가 되는 아주 큰 글자. 칸이 길어지면 가로획의 굵기는 지키고 곧은 세로획만 늘어난다 (확정 화면 6안에서 옮김).

/// 큰 글자 한 자의 모양
struct Glyph {
    private enum Part { case move(CGPoint), line(CGPoint), quad(CGPoint, CGPoint), curve(CGPoint, CGPoint, CGPoint), close }
    /// 1x1 칸에 맞춘 모양
    private var parts: [Part] = []
    /// 위에서부터 쌓은 "늘어나도 되는 정도"
    private var give = [0.0]
    /// 홀쭉한 글자 양옆에 비워 둔 자리(칸 너비의 몇 배인지)
    private var side: CGFloat = 0
    /// 가로로 나란히 설 때 차지하는 너비. 한글·한자는 모두 `square`, 숫자는 모두 1이고, 영문자처럼 너비가 제각각인 글자는 제 너비대로다.
    private(set) var wide: CGFloat = 1
    /// 네모난 글자(한글·한자)의 너비
    static let square: CGFloat = 1.35
    /// 모양을 다듬은 칸. 이 높이에서는 늘어난 곳이 없다.
    static let shape = CGSize(width: 78, height: 104)

    /// 한 번 만든 글자는 다시 쓴다. 그림이 없는 글자(이모지 등)는 nil.
    @MainActor private static var made: [String: Glyph?] = [:]
    /// 가로로 나란히 설 때의 너비. 띄어쓰기는 좁게 벌린다.
    @MainActor static func width(_ text: String) -> CGFloat { text == " " ? 0.3 : of(text)?.wide ?? 1 }
    @MainActor static func of(_ text: String) -> Glyph? {
        if let known = made[text] { return known }
        let glyph = Glyph(text)
        made[text] = .some(glyph)
        return glyph
    }
    /// 곧 보여 줄 말의 글자를 뒤에서 미리 만들어 둔다. 넘기는 도중에 만들면 화면이 멈칫한다.
    @MainActor static func prepare(_ words: [String]) async {
        for letter in Set(words.joined().map(String.init)) where letter != " " && made[letter] == nil {
            let glyph = await Task.detached(priority: .userInitiated) { Glyph(letter) }.value
            if Task.isCancelled { return }
            made[letter] = .some(glyph)
        }
    }

    init?(_ s: String) {
        let isDigit = s.allSatisfy(\.isNumber)
        let isDense = Glyph.isDense(s)
        let ui: UIFont = s == "1" ? .monospacedSystemFont(ofSize: 200, weight: .bold) : .systemFont(ofSize: 200, weight: isDense ? .semibold : .bold)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [.font: ui]))
        var p = Path()
        for run in CTLineGetGlyphRuns(line) as! [CTRun] {
            let font = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName] as! CTFont
            for i in 0..<CTRunGetGlyphCount(run) {
                var g = CGGlyph(), at = CGPoint.zero
                CTRunGetGlyphs(run, CFRange(location: i, length: 1), &g)
                CTRunGetPositions(run, CFRange(location: i, length: 1), &at)
                if let c = CTFontCreatePathForGlyph(font, g, nil) { p.addPath(Path(c), transform: .init(translationX: at.x, y: at.y)) }
            }
        }
        guard !p.isEmpty, p.boundingRect.width > 1, p.boundingRect.height > 1 else { return nil }
        let cell = Glyph.shape, fat: CGFloat = isDigit ? 5.2 : isDense ? 1.6 : 3.6, b = p.boundingRect
        var q = CGRect(x: fat / 2, y: fat / 2, width: cell.width - fat, height: cell.height - fat)
        // 1·l·느낌표처럼 홀쭉한 글자는 칸을 다 채우면 뚱뚱한 막대가 된다. 가운데에 적당한 너비로 둔다.
        let slim = b.width / b.height
        if slim < 0.34, s != "1" {
            side = (0.5 - max(slim, 0.16) * 0.95) * q.width / cell.width
            q = q.insetBy(dx: side * cell.width, dy: 0)
        }
        // 쌍점과 느낌표도 제 너비대로다. 숫자는 자리가 흔들리지 않게 모두 같은 너비로 둔다.
        if let first = s.unicodeScalars.first, !isDigit { wide = first.value < 0x1100 ? min(1.5, max(0.36, b.width / 112)) : Glyph.square }
        let fit = p.applying(CGAffineTransform(translationX: -b.minX, y: -b.maxY)
            .concatenating(.init(scaleX: q.width / b.width, y: -q.height / b.height))
            .concatenating(.init(translationX: q.minX, y: q.minY)))
        let whole = Glyph.soft(fit.cgPath, fat: fat)
        whole.applying(.init(scaleX: 1 / cell.width, y: 1 / cell.height)).forEach { e in
            switch e {
            case .move(let a): parts.append(.move(a))
            case .line(let a): parts.append(.line(a))
            case .quadCurve(let a, let c): parts.append(.quad(a, c))
            case .curve(let a, let c, let d): parts.append(.curve(a, c, d))
            case .closeSubpath: parts.append(.close)
            }
        }
        // 가로줄마다 재서, 가득 찬 줄(가로획)과 모양이 빨리 변하는 줄(둥근 끝)은 그대로 두고 곧은 세로획만 늘어나게 한다.
        let n = 104, w = 78
        let ink = Glyph.ink(whole)
        let full = (0..<n).map { r in Double(ink[(r * w)..<((r + 1) * w)].reduce(0) { $0 + Int($1) }) / 255 / Double(w) }
        let turn = (0..<n).map { r -> Double in
            let a = max(0, r - 2) * w, b = min(n - 1, r + 2) * w
            return (0..<w).reduce(0.0) { $0 + abs(Double(ink[a + $1]) - Double(ink[b + $1])) } / 255 / Double(w)
        }
        let raw = (0..<n).map { max(0.05, (1 - ease((full[$0] - 0.42) / 0.3)) * (1 - ease((turn[$0] - 0.035) / 0.1))) }
        let soft = (0..<n).map { r in let a = max(0, r - 3), b = min(n - 1, r + 3); return raw[a...b].reduce(0, +) / Double(b - a + 1) }
        for r in soft { give.append(give.last! + r / Double(n)) }
    }

    /// 짝·뽑·떡처럼 첫소리가 겹자음인 한글. 획이 많아서 굵게 하면 서로 붙어 뭉친다.
    private static func isDense(_ s: String) -> Bool {
        guard let code = s.unicodeScalars.first?.value, (0xAC00...0xD7A3).contains(code) else { return false }
        return [1, 4, 8, 10, 13].contains((code - 0xAC00) / 588)
    }

    /// 획을 `fat`만큼 굵게 하고 바깥 모서리만 둥글린다. 안쪽으로 깎았다가 같은 만큼 되돌리면 굵기와 틈은 그대로이고 뾰족한 데만 부드러워진다
    /// (2026-12-31 사용자: "최대한 감각적이고 자연스러운 부드러운 느낌"). 획이 가늘어 깎이면 사라지는 글자는 덜 둥글린다.
    /// 시스템의 도형 더하기·빼기(`union`, `subtracting`)는 쓰지 않는다: 글자에 따라 금이 가고, "び"에서는 끝나지 않아 앱이 멈춘다 (2026-12-31 확인).
    /// 그래서 작은 그림으로 그린 다음 그 테두리를 따라 그린다.
    private static func soft(_ path: CGPath, fat: CGFloat) -> Path {
        let bold = outline(of: draw { c in paint(path, 1, fat, c) }), before = area(bold)
        for round in [4.6, 3.2, 1.8] {
            let core = outline(of: draw { c in paint(bold, 1, 0, c); paint(bold, 0, round * 2, c) })
            guard !core.isEmpty else { continue }
            let out = outline(of: draw { c in paint(core, 1, round * 2, c) })
            if area(out) > before * 0.955 { return Path(out) }
        }
        return Path(bold)
    }

    /// 늘이지 않는 보통 크기의 글자(`SoftLine`)를 같은 방법으로 둥글린다. 모양은 `shape` 칸 안에 놓아서 준다.
    /// 굵기는 SF Pro Rounded의 Heavy에 맞춰 조금만 더한다. 한글 글꼴은 Bold가 가장 굵다.
    static func softened(_ path: CGPath) -> Path { soft(path, fat: 1.2) }

    /// 그림 한 점이 글자 칸의 1/4이다. 둘레에 빈 점을 둬서 테두리가 늘 이어진다.
    private static let fine = 4, pad = 2
    private static let sheet = (w: Int(shape.width) * fine + pad * 2, h: Int(shape.height) * fine + pad * 2)

    private static func draw(_ work: (CGContext) -> Void) -> [UInt8] {
        var dots = [UInt8](repeating: 0, count: sheet.w * sheet.h)
        dots.withUnsafeMutableBytes { m in
            guard let c = CGContext(data: m.baseAddress, width: sheet.w, height: sheet.h, bitsPerComponent: 8, bytesPerRow: sheet.w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0) else { return }
            c.translateBy(x: CGFloat(pad), y: CGFloat(sheet.h - pad))
            c.scaleBy(x: CGFloat(fine), y: -CGFloat(fine))
            c.setLineCap(.round)
            c.setLineJoin(.round)
            work(c)
        }
        return dots
    }

    /// 1이면 채우고 0이면 지운다. `line`이 있으면 테두리도 그 굵기로 칠한다.
    private static func paint(_ path: CGPath, _ gray: CGFloat, _ line: CGFloat, _ c: CGContext) {
        c.setFillColor(gray: gray, alpha: 1)
        c.setStrokeColor(gray: gray, alpha: 1)
        if gray > 0 { c.addPath(path); c.fillPath() }
        if line > 0 { c.addPath(path); c.setLineWidth(line); c.strokePath() }
    }

    /// 그림의 테두리를 한 바퀴씩 따라간다. 반쯤 찬 점의 진하기로 점과 점 사이의 자리까지 맞춰서 계단이 지지 않는다.
    private static func outline(of dots: [UInt8]) -> CGPath {
        let w = sheet.w, h = sheet.h
        // 점 사이의 변마다, 테두리가 그다음에 건너는 변
        var next = [Int32](repeating: -1, count: w * h * 2), starts: [Int] = []
        dots.withUnsafeBufferPointer { d in
            next.withUnsafeMutableBufferPointer { next in
                for y in 0..<(h - 1) {
                    for x in 0..<(w - 1) {
                        let i = y * w + x
                        let kind = (d[i] > 127 ? 1 : 0) | (d[i + 1] > 127 ? 2 : 0) | (d[i + w + 1] > 127 ? 4 : 0) | (d[i + w] > 127 ? 8 : 0)
                        if kind == 0 || kind == 15 { continue }
                        let top = i * 2, left = i * 2 + 1, bottom = (i + w) * 2, right = (i + 1) * 2 + 1
                        func go(_ a: Int, _ b: Int) { next[a] = Int32(b); starts.append(a) }
                        // 찬 쪽이 늘 왼편에 오게 간다. 그래야 글자 속의 빈 구멍이 구멍으로 남는다.
                        switch kind {
                        case 1: go(left, top)
                        case 2: go(top, right)
                        case 3: go(left, right)
                        case 4: go(right, bottom)
                        case 5: go(left, top); go(right, bottom)
                        case 6: go(top, bottom)
                        case 7: go(left, bottom)
                        case 8: go(bottom, left)
                        case 9: go(bottom, top)
                        case 10: go(top, right); go(bottom, left)
                        case 11: go(bottom, right)
                        case 12: go(right, left)
                        case 13: go(right, top)
                        default: go(top, left)
                        }
                    }
                }
            }
        }
        func point(_ edge: Int) -> CGPoint {
            let i = edge / 2, other = edge % 2 == 0 ? i + 1 : i + w, a = CGFloat(dots[i]), b = CGFloat(dots[other])
            let t = (127.5 - a) / (b - a), x = CGFloat(i % w), y = CGFloat(i / w)
            return CGPoint(x: (x + (edge % 2 == 0 ? t : 0) + 0.5 - CGFloat(pad)) / CGFloat(fine), y: (y + (edge % 2 == 0 ? 0 : t) + 0.5 - CGFloat(pad)) / CGFloat(fine))
        }
        let out = CGMutablePath()
        for start in starts where next[start] >= 0 {
            var ring: [CGPoint] = [], at = start
            while next[at] >= 0 {
                ring.append(point(at))
                let to = Int(next[at])
                next[at] = -1
                at = to
            }
            let few = thinned(ring)
            guard few.count > 2 else { continue }
            // 조금씩 꺾이는 점은 곡선으로 잇고, 크게 꺾이는 구석은 그대로 둔다.
            for k in few.indices {
                let a = few[(k + few.count - 1) % few.count], b = few[k], c = few[(k + 1) % few.count]
                let u = CGPoint(x: b.x - a.x, y: b.y - a.y), v = CGPoint(x: c.x - b.x, y: c.y - b.y), p = hypot(u.x, u.y), q = hypot(v.x, v.y)
                let isBend = (u.x * v.x + u.y * v.y) / max(p * q, 0.0001) > 0.8, reach = min(p, q) / 2
                let from = isBend ? CGPoint(x: b.x - u.x / p * reach, y: b.y - u.y / p * reach) : b
                if k == 0 { out.move(to: from) } else { out.addLine(to: from) }
                if isBend { out.addQuadCurve(to: CGPoint(x: b.x + v.x / q * reach, y: b.y + v.y / q * reach), control: b) }
            }
            out.closeSubpath()
        }
        return out
    }

    /// 눈에 띄지 않을 만큼(글자 칸의 1/4000)만 벗어나는 점들을 솎아 낸다.
    private static func thinned(_ ring: [CGPoint]) -> [CGPoint] {
        guard ring.count > 8 else { return [] }
        var keep = [Bool](repeating: false, count: ring.count + 1), spans = [(0, ring.count / 2), (ring.count / 2, ring.count)]
        func at(_ i: Int) -> CGPoint { ring[i % ring.count] }
        keep[0] = true
        keep[ring.count / 2] = true
        while let (a, b) = spans.popLast() {
            guard b - a > 1 else { continue }
            let p = at(a), q = at(b), dx = q.x - p.x, dy = q.y - p.y, long = max(hypot(dx, dy), 0.0001)
            var far = 0, most: CGFloat = 0.02
            for i in (a + 1)..<b {
                let r = at(i), away = abs((r.x - p.x) * dy - (r.y - p.y) * dx) / long
                if away > most { most = away; far = i }
            }
            if far > 0 { keep[far] = true; spans.append((a, far)); spans.append((far, b)) }
        }
        return ring.indices.filter { keep[$0] }.map { ring[$0] }
    }

    /// 테두리 안의 넓이(구멍은 뺀다)
    private static func area(_ path: CGPath) -> CGFloat {
        var sum: CGFloat = 0, first = CGPoint.zero, last = CGPoint.zero
        path.applyWithBlock { e in
            switch e.pointee.type {
            case .moveToPoint: first = e.pointee.points[0]; last = first
            case .addLineToPoint: let p = e.pointee.points[0]; sum += last.x * p.y - p.x * last.y; last = p
            case .addQuadCurveToPoint:
                for p in [e.pointee.points[0], e.pointee.points[1]] { sum += last.x * p.y - p.x * last.y; last = p }
            case .closeSubpath: sum += last.x * first.y - first.x * last.y; last = first
            default: break
            }
        }
        return abs(sum) / 2
    }

    /// 78x104 칸에 그려 본 글자
    private static func ink(_ path: Path) -> [UInt8] {
        let n = Int(shape.height), w = Int(shape.width)
        var ink = [UInt8](repeating: 0, count: n * w)
        ink.withUnsafeMutableBytes { m in
            guard let c = CGContext(data: m.baseAddress, width: w, height: n, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0) else { return }
            c.translateBy(x: 0, y: CGFloat(n))
            c.scaleBy(x: 1, y: -1)
            c.setFillColor(gray: 1, alpha: 1)
            c.addPath(path.cgPath)
            c.fillPath()
        }
        return ink
    }

    /// `fills`면 홀쭉한 글자도 칸을 다 채운다. 칸을 이미 제 너비로 받았을 때 쓴다.
    func path(in r: CGRect, fills: Bool = false) -> Path {
        guard r.width > 1, r.height > 1 else { return Path() }
        let rest = r.width * Glyph.shape.height / Glyph.shape.width, total = give.last!
        // 넓적한 칸에서 세로획만 줄이면 동그라미의 옆이 뾰족해져 눈처럼 보인다. 조금만 그렇게 줄이고 나머지는 글자 전체를 고르게 눌러 둥글게 남긴다.
        let pull = max(-0.3, (r.height / rest - 1) / total), even = r.height / (rest * (1 + pull * total))
        func at(_ p: CGPoint) -> CGPoint {
            let y = min(1, max(0, Double(p.y))) * Double(give.count - 1), k = min(give.count - 2, Int(y))
            let g = give[k] + (give[k + 1] - give[k]) * (y - Double(k))
            let x = fills && side > 0 ? (p.x - side) / (1 - 2 * side) : p.x
            return CGPoint(x: r.minX + x * r.width, y: r.minY + rest * (Double(p.y) + pull * g) * even)
        }
        var out = Path()
        for part in parts {
            switch part {
            case .move(let a): out.move(to: at(a))
            case .line(let a): out.addLine(to: at(a))
            case .quad(let a, let c): out.addQuadCurve(to: at(a), control: at(c))
            case .curve(let a, let c, let d): out.addCurve(to: at(a), control1: at(c), control2: at(d))
            case .close: out.closeSubpath()
            }
        }
        return out
    }
}

/// 큰 글자 한 자를 칸에 꽉 채워 그린다. 그림이 없는 글자(이모지 등)는 보통 글자로 보인다.
struct BigLetter: View {
    let text: String
    var fills = false

    private struct Outline: Shape {
        let glyph: Glyph
        let fills: Bool
        func path(in rect: CGRect) -> Path { glyph.path(in: rect, fills: fills) }
    }

    var body: some View {
        if let glyph = Glyph.of(text) {
            Outline(glyph: glyph, fills: fills).fill(.foreground)
        } else {
            Text(text).font(.system(size: 64, weight: .bold)).minimumScaleFactor(0.3).lineLimit(1).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// 칸을 꽉 채우는 큰 글자 한 줄(가로) 또는 한 단(세로). 글자마다 무게(weights)를 주면 고무판처럼 그 글자가 늘어난다.
struct Letters: View {
    let word: String
    var axis = Axis.vertical
    /// 글자마다의 길이 비율. 비우면 고르게 나눈다.
    var weights: [CGFloat] = []
    /// 글자마다 또렷한지. 비우면 모두 또렷하고, 아니면 바탕에 스민 옅은 색이다.
    var isClear: [Bool] = []
    var gap: CGFloat = 7
    /// 치는 대로 바뀌는 글자(이름, 동네)인지. 그때는 바뀐 글자만 새로 나타나고 나머지는 자리를 내준다.
    var isLive = false
    /// 들어오는 움직임 없이 처음부터 제자리에 있다(앞 화면의 같은 글자를 이어받을 때).
    var isStill = false
    /// 가로로 선 글자가 들어오기 시작하는 때(Rise.at). 여러 줄이 이어서 들어올 때 뒤의 줄을 늦춘다.
    var from = 0.2
    /// 가로로 선 글자가 한 자씩 들어오는 사이(Rise.at)
    var step = 0.3
    @Environment(\.vibe) private var vibe

    var body: some View {
        GeometryReader { proxy in
            let cells = word.map(String.init)
            // 가로로 서는 영문자는 제 너비대로 나누고, 무게는 그 너비에 곱한다. 고르게 나누면 i나 l 옆이 휑하게 벌어진다.
            let isNatural = axis == .horizontal
            let frames = Self.frames(count: cells.count, weights: isNatural ? cells.indices.map { Glyph.width(cells[$0]) * ($0 < weights.count ? weights[$0] : 1) } : weights, axis: axis, size: proxy.size, gap: gap)
            ZStack(alignment: .topLeading) {
                ForEach(cells.indices, id: \.self) { i in
                    BigLetter(text: cells[i], fills: isNatural)
                        .foregroundStyle((i < isClear.count && !isClear[i] ? vibe?.mist : vibe?.ink) ?? .primary)
                        .frame(width: frames[i].width, height: frames[i].height)
                        .modifier(Rise(at: isLive ? 0 : axis == .vertical ? Double(frames[i].midY / max(proxy.size.height, 1)) : from + step * Double(i), distance: isLive ? 26 : 72, isQuick: isLive, isStill: isStill))
                        .offset(x: frames[i].minX, y: frames[i].minY)
                        .transition(.asymmetric(insertion: .identity, removal: .opacity.animation(.easeOut(duration: 0.16))))
                }
            }
            .id(isLive ? "" : word)
            .transition(.asymmetric(insertion: .identity, removal: .opacity.animation(.easeOut(duration: 0.2))))
        }
        .accessibilityHidden(true)
    }

    static func frames(count: Int, weights: [CGFloat], axis: Axis, size: CGSize, gap: CGFloat) -> [CGRect] {
        guard count > 0 else { return [] }
        let w = (0..<count).map { $0 < weights.count ? weights[$0] : 1 }
        let length = axis == .vertical ? size.height : size.width
        let room = max(0, length - gap * CGFloat(count - 1)), sum = w.reduce(0, +)
        var at: CGFloat = 0
        return w.map { one in
            let part = room * one / sum
            defer { at += part + gap }
            return axis == .vertical ? CGRect(x: 0, y: at, width: size.width, height: part) : CGRect(x: at, y: 0, width: part, height: size.height)
        }
    }
}

// MARK: 등장

private struct RiseWayKey: EnvironmentKey { static let defaultValue: CGFloat = 1 }
private struct SkipsRiseKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    /// 미끄러져 들어오는 움직임 없이 처음부터 제자리에 그린다.
    var skipsRise: Bool {
        get { self[SkipsRiseKey.self] }
        set { self[SkipsRiseKey.self] = newValue }
    }
    /// 앞으로 갈 때는 아래에서 올라오고(1), 뒤로 갈 때는 위에서 내려온다(-1).
    var riseWay: CGFloat {
        get { self[RiseWayKey.self] }
        set { self[RiseWayKey.self] = newValue }
    }
}

/// 화면의 글자와 칸이 한 줄기로 미끄러져 들어온다. 위에 있는 것이 먼저, 아래로 갈수록 조금씩 늦게 도착한다. 튕기지 않는다.
struct Rise: ViewModifier {
    /// 화면에서의 높이 (0: 맨 위, 1: 맨 아래)
    var at = 0.0
    var distance: CGFloat = 72
    var isQuick = false
    var isStill = false
    @Environment(\.accessibilityReduceMotion) private var calm
    @Environment(\.riseWay) private var way
    @Environment(\.skipsRise) private var skips
    @State private var didArrive = false

    func body(content: Content) -> some View {
        let isIn = didArrive || isStill || skips
        // 뒤로 갈 때는 아래에 있는 것이 먼저 내려온다.
        let wait = isQuick ? 0 : 0.06 + 0.26 * (way > 0 ? at : max(0, 1 - at))
        content
            .opacity(isIn ? 1 : 0)
            .animation(.easeInOut(duration: isQuick ? 0.26 : 0.7).delay(wait), value: isIn)
            .offset(y: isIn || calm ? 0 : distance * way)
            .animation(.spring(response: isQuick ? 0.6 : 1.25, dampingFraction: 1).delay(wait), value: isIn)
            .onAppear { didArrive = true }
    }
}

extension View {
    func rise(_ at: Double = 0, distance: CGFloat = 72) -> some View { modifier(Rise(at: at, distance: distance)) }
}
