import SwiftUI

// A01의 로고 애니메이션. Reel 로고는 처음부터 끝까지 이어진 한 줄이다.
// 1) 그 줄이 그려지며 로고가 된다.  2) 문구의 첫 마디: 왼쪽 끝에서 빛 둘이 들어온다.
// 3) 둘째 마디: 오른쪽 끝에서 다른 빛 둘이 들어와 가운데서 만나고, 줄 전체로 번진다.
// 문구는 한 문장씩 스르륵 떠올랐다가 스르륵 사라진다. 타자 치듯 한 글자씩 쓰지 않는다 (2026-12-18 사용자 요청).

/// 로고 그림(1983×1054)의 튜브 한가운데를 따라가는 선. 로고 그림이 바뀌면 점도 다시 따야 한다.
struct ReelLogoLine: Shape {
    static let canvas = CGSize(width: 1983, height: 1054)
    /// 튜브 굵기 (canvas 기준, 그림의 윤곽에 맞춘 값)
    static let tube: CGFloat = 147

    /// 손으로 딴 점을 로고 그림의 윤곽에 맞게 다듬은 값이다 (그림의 윤곽과 평균 0.4 차이).
    /// 다른 획 밑에 가려진 자리는 맞출 윤곽이 없으므로, 이웃 점과 매끄럽게 이어지도록 맞췄다 (그리는 동안에는 그 자리도 보인다).
    private static let points: [CGPoint] = [
        (114.7, 940.0), (132.3, 873.7), (153.0, 798.7), (170.1, 738.7), (188.0, 678.0), (209.1, 609.0), (232.0, 536.5), (253.8, 473.4),
        (281.0, 407.3), (317.9, 341.6), (368.9, 291.5), (429.8, 266.3), (499.2, 257.5), (572.8, 268.6), (621.0, 292.0), (656.2, 331.9),
        (672.0, 378.7), (667.1, 427.5), (643.5, 478.3), (612.3, 515.1), (566.6, 550.0), (498.3, 581.6), (410.6, 602.9), (333.2, 616.1),
        (287.0, 638.4), (266.1, 665.5), (262.0, 687.6), (270.6, 729.7), (287.0, 764.1), (322.1, 815.8), (372.3, 870.0), (423.6, 905.8),
        (478.1, 923.0), (539.9, 915.4), (594.1, 890.0), (646.6, 851.6), (696.6, 813.7), (746.7, 777.6), (798.9, 740.5), (861.1, 698.8),
        (930.2, 650.0), (991.7, 585.3), (1009.5, 523.4), (981.0, 462.7), (919.0, 436.5), (837.6, 454.3), (766.1, 511.6), (722.1, 588.2),
        (700.0, 672.9), (695.8, 758.3), (714.2, 836.1), (759.9, 899.9), (816.9, 927.4), (898.1, 919.4), (968.9, 888.0), (1041.7, 840.6),
        (1091.5, 808.8), (1135.3, 782.2), (1187.3, 750.0), (1256.1, 705.6), (1333.5, 650.0), (1393.0, 587.3), (1411.9, 525.1), (1383.4, 462.0),
        (1316.7, 436.0), (1232.0, 458.9), (1163.9, 518.3), (1122.4, 595.1), (1102.0, 681.9), (1099.6, 765.7), (1123.1, 846.9), (1167.0, 903.3),
        (1223.1, 927.8), (1308.1, 917.2), (1382.0, 886.0), (1435.7, 848.4), (1473.4, 811.6), (1496.3, 782.6), (1524.1, 742.9), (1572.1, 675.8),
        (1639.0, 589.1), (1721.7, 472.8), (1794.0, 356.6), (1830.8, 270.3), (1832.8, 183.2), (1802.3, 135.3), (1736.4, 114.1), (1681.7, 136.4),
        (1633.5, 189.0), (1601.9, 248.3), (1580.0, 322.0), (1558.4, 425.2), (1539.0, 525.7), (1523.4, 620.3), (1514.0, 710.5), (1515.9, 799.6),
        (1536.5, 870.0), (1577.0, 911.3), (1641.0, 930.2), (1709.4, 919.3), (1776.2, 890.0), (1829.0, 854.4), (1869.2, 824.6)
    ].map { CGPoint(x: $0.0, y: $0.1) }

    func path(in rect: CGRect) -> Path {
        let scale = rect.width / Self.canvas.width
        func point(_ index: Int) -> CGPoint {
            let raw = Self.points[min(max(index, 0), Self.points.count - 1)]
            return CGPoint(x: rect.minX + raw.x * scale, y: rect.minY + raw.y * scale)
        }
        var path = Path()
        path.move(to: point(0))
        for index in 0..<(Self.points.count - 1) {
            let (a, b, c, d) = (point(index - 1), point(index), point(index + 1), point(index + 2))
            path.addCurve(to: c,
                          control1: CGPoint(x: b.x + (c.x - a.x) / 6, y: b.y + (c.y - a.y) / 6),
                          control2: CGPoint(x: c.x - (d.x - b.x) / 6, y: c.y - (d.y - b.y) / 6))
        }
        return path
    }
}

/// 한 가지 색 로고. 밝은 화면에서는 검은 로고, 어두운 화면에서는 흰 로고 그림을 쓴다 (2026-12-19 사용자가 준 두 그림).
/// 두 그림 모두 ReelLogoLine과 같은 1983×1054 자리에 그려져 있다.
struct ReelMonoLogo: View {
    var width: CGFloat
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Image(scheme == .dark ? "ReelLogoWhite" : "ReelLogoBlack")
            .resizable()
            .scaledToFit()
            .frame(width: width, height: width * ReelLogoLine.canvas.height / ReelLogoLine.canvas.width)
            .accessibilityHidden(true)
    }
}

/// 펜으로 쓰듯 한 줄로 그려지는 로고. `drawn`(0…1)만큼 그려진 모습을 보여 준다.
///
/// 로고는 획이 서로 겹친다(R의 기둥과 다리, e와 e, e와 l). 로고 그림에는 **나중 획이 먼저 획을 덮은 모습**(가장자리 선과
/// 그림자)이 이미 찍혀 있어서, 그림을 조금씩 드러내는 방식으로는 아직 긋지 않은 획의 자국이 먼저 획 위에 미리 보인다
/// (2026-12-19 사용자 지적, 실제 기기 화면을 프레임 단위로 확인). 그래서 그리는 동안에는 그림을 쓰지 않고 **줄을 직접 그린다**:
///   1. 줄을 짧은 토막으로 나눠 쓰는 순서대로 그린다. 나중 토막이 먼저 토막 위에 놓이므로, 아직 긋지 않은 획은 어디에도 없다.
///   2. 토막마다 그림에서 잰 명암(가운데가 밝고 가장자리가 조금 어두운 튜브)으로 칠하고, 이미 그려진 줄 위에만 옅은 그림자를 놓는다.
///   3. 로고 그림 모양으로 오리지 않는다. 오리면 나중 획이 올 자리에서만 줄이 덜 깎여 가장자리에 작은 턱이 생긴다.
///      대신 줄의 자리와 굵기를 그림의 윤곽에 맞춰 두었다 (`ReelLogoLine`).
/// 다 그린 뒤에는 쓰는 쪽에서 로고 그림(`ReelMonoLogo`)을 위에 스르륵 겹쳐 진짜 질감으로 바꾼다.
struct ReelLogoStroke: View, Animatable {
    var width: CGFloat
    var drawn: CGFloat
    /// 있으면 흰 로고의 그늘을 회색 대신 이 바탕색으로 물들인다(첫 화면의 큰 로고).
    var tone: Tone?
    @Environment(\.colorScheme) private var scheme

    var animatableData: CGFloat {
        get { drawn }
        set { drawn = newValue }
    }

    /// 토막의 경계 (전체 줄에 대한 비율). 줄 굵기와 비슷한 길이로 나누되, **심하게 굽는 자리에서는 자르지 않는다**.
    /// 굽은 자리에서 자르면 뒤 토막의 잘린 면이 앞 토막의 안쪽을 가로질러 실금이 보인다 (R의 기둥과 다리가 만나는 자리 등).
    private static let breaks: [CGFloat] = [
        0, 0.0179, 0.0357, 0.0536, 0.0714, 0.0893, 0.1071, 0.1250, 0.1429, 0.1607, 0.1786, 0.1964, 0.2321, 0.2500, 0.2679,
        0.2857, 0.3036, 0.3214, 0.3393, 0.3929, 0.4107, 0.4286, 0.4464, 0.4821, 0.5000, 0.5179, 0.5357, 0.5536, 0.5893,
        0.6071, 0.6250, 0.6429, 0.6607, 0.6964, 0.7143, 0.7321, 0.7500, 0.7679, 0.7857, 0.8036, 0.8571, 0.8750, 0.8929,
        0.9107, 0.9286, 0.9464, 0.9643, 0.9821, 1
    ]
    /// 토막끼리 살짝 겹치는 길이(전체 줄에 대한 비율). 이음매에 실금이 생기지 않게 한다.
    private static let overlap: CGFloat = 0.002
    /// 줄 전체의 길이 (canvas 기준, 점 사이 거리의 합)
    private static let length: CGFloat = 7355
    /// 빛 쪽으로 민 겹(`push`만큼, canvas 기준)이 앞 토막과 겹치는 길이. 민 만큼 더 뒤에서 시작한다.
    /// 그러지 않으면 덜 민 굵은 겹의 잘린 면이 더 민 가는 겹보다 앞에 놓여서, 이음매마다 어두운 실금이 보인다.
    private static func overlap(push: CGFloat) -> CGFloat { overlap + push / length * 1.2 }

    /// 튜브의 명암: (굵기, 밝기). 로고 그림을 가로질러 잰 값이다. 굵은 것부터 칠한다.
    private var shades: [(CGFloat, Double)] {
        scheme == .dark
            ? [(147, 0.875), (139, 0.9), (129, 0.92), (117, 0.935), (103, 0.947)]
            : [(147, 0.02), (137, 0.031), (125, 0.047), (113, 0.064), (101, 0.08), (89, 0.097), (75, 0.115), (61, 0.131), (47, 0.145)]
    }
    /// 검은 로고(무광, 2026-12-20 교체)는 왼쪽 위에서 빛을 받는다: 빛 쪽 가장자리까지 밝고 반대쪽 가장자리가 가장 어둡다.
    /// 그래서 가는 겹일수록 빛 쪽으로 밀어서, 모든 겹이 빛 쪽 가장자리에서 맞닿게 칠한다. 방향과 밝기는 그림에서 잰 값이다
    /// (15곳을 가로질러 재서 맞춤, 밝기 차이 평균 3.5/255). 이 값이 그림과 다르면 다 그린 뒤 그림으로 바뀔 때 로고가 달라져 보인다.
    /// 흰 로고는 가운데가 밝은 대칭이라 밀지 않는다.
    private var light: CGSize { scheme == .dark ? .zero : CGSize(width: -0.643, height: -0.766) }
    /// 위에 놓이는 줄이 아래 줄에 드리우는 옅은 그림자: (굵기, 진하기)
    private static let shadows: [(CGFloat, Double)] = [(181, 0.02), (169, 0.03), (157, 0.045)]

    /// 한 크기에서 쓰는 줄과, 끝까지 그은 토막들. 그리는 동안 매 프레임 다시 자르면 계산이 많아서 한 번만 만들어 둔다.
    private struct Pieces {
        let line: Path
        /// 그림자용 (겹치지 않는 토막)
        let shade: [Path]
        /// 몸통용 (앞 토막과 조금 겹치는 토막). 겹마다 한 벌이다.
        let body: [[Path]]
    }
    private static var cache: [String: Pieces] = [:]

    /// pushes: 겹마다 빛 쪽으로 미는 거리 (canvas 기준, 밀지 않으면 0)
    private static func pieces(width: CGFloat, pushes: [CGFloat]) -> Pieces {
        let key = "\(width)|\(pushes)"
        if let made = cache[key] { return made }
        let size = CGSize(width: width, height: width * ReelLogoLine.canvas.height / ReelLogoLine.canvas.width)
        let line = ReelLogoLine().path(in: CGRect(origin: .zero, size: size))
        var shade: [Path] = []
        for index in 0..<(breaks.count - 1) {
            shade.append(line.trimmedPath(from: breaks[index], to: breaks[index + 1]))
        }
        let body = pushes.map { push in
            (0..<(breaks.count - 1)).map { line.trimmedPath(from: max(breaks[$0] - overlap(push: push), 0), to: breaks[$0 + 1]) }
        }
        if cache.count > 8 { cache.removeAll() }
        let made = Pieces(line: line, shade: shade, body: body)
        cache[key] = made
        return made
    }

    var body: some View {
        let shades = shades
        let light = light
        let drawn = min(max(drawn, 0), 1)
        // 겹마다 빛 쪽으로 미는 거리: 가장 굵은 겹과 빛 쪽 가장자리에서 맞닿는 만큼. 빛이 없으면(흰 로고) 밀지 않는다.
        let pushes = shades.map { light == .zero ? 0 : (ReelLogoLine.tube - $0.0) / 2 }
        let made = Self.pieces(width: width, pushes: pushes)
        return Canvas { context, size in
            guard drawn > 0 else { return }
            let scale = size.width / ReelLogoLine.canvas.width
            let line = made.line
            /// 줄 위의 한 점 (전체 줄에 대한 비율)
            func point(at part: CGFloat) -> CGPoint? {
                line.trimmedPath(from: 0, to: max(part, 0.0002)).currentPoint
            }
            /// 줄 끝의 둥근 머리가 놓일 자리: `point`에서 `toward` 쪽 절반. 나머지 절반은 줄이 있는 자리라, 그리면 줄 위에 둥근 자국이 남는다.
            /// 줄과 맞닿는 쪽으로는 조금 넉넉히 넘겨서 틈이 없게 한다 (넘긴 자리는 줄의 몸통과 명암이 같다).
            /// `exact`는 넘기지 않은 딱 절반이다 (그림자용: 그림자는 겹치면 그 자리만 진해진다).
            func head(at point: CGPoint, toward next: CGPoint) -> (center: CGPoint, half: Path, exact: Path) {
                let turn = CGAffineTransform(translationX: point.x, y: point.y).rotated(by: atan2(next.y - point.y, next.x - point.x))
                let reach = ReelLogoLine.tube * scale
                return (
                    point,
                    Path(CGRect(x: -3, y: -reach, width: reach + 3, height: reach * 2)).applying(turn),
                    Path(CGRect(x: 0, y: -reach, width: reach, height: reach * 2)).applying(turn)
                )
            }
            for index in 0..<(Self.breaks.count - 1) {
                let from = Self.breaks[index]
                guard from < drawn else { break }
                let to = min(Self.breaks[index + 1], drawn)
                // 이 토막에 붙는 둥근 머리: 줄의 첫머리, 그리고 지금 긋고 있는 펜 끝
                var heads: [(center: CGPoint, half: Path, exact: Path)] = []
                var tipHead: (center: CGPoint, half: Path, exact: Path)?
                if index == 0, let start = point(at: 0), let after = point(at: 0.002) {
                    heads.append(head(at: start, toward: CGPoint(x: start.x * 2 - after.x, y: start.y * 2 - after.y)))
                }
                if to >= drawn, let tip = point(at: drawn) {
                    if drawn < 0.002, let after = point(at: 0.004) {
                        tipHead = head(at: tip, toward: after)
                    } else if let before = point(at: drawn - 0.0008) {
                        tipHead = head(at: tip, toward: CGPoint(x: tip.x * 2 - before.x, y: tip.y * 2 - before.y))
                    }
                    if let tipHead { heads.append(tipHead) }
                }
                // 그림자는 이미 그려진 줄 위에만 놓는다 (빈 바탕에는 놓지 않는다). 토막끼리 겹치면 그 자리만 진해지므로 겹치지 않게 긋는다.
                // 펜 끝에서는 그림자도 둥글게 끝낸다. 반듯하게 자르면 아래 줄 위에 그림자가 뚝 끊긴 턱이 보인다.
                let isWhole = to >= Self.breaks[index + 1]
                let shade = isWhole ? made.shade[index] : line.trimmedPath(from: from, to: to)
                context.blendMode = .sourceAtop
                for (thick, alpha) in Self.shadows {
                    let color = GraphicsContext.Shading.color(tone?.glow.opacity(alpha * 5) ?? .black.opacity(alpha))
                    context.stroke(shade, with: color, style: StrokeStyle(lineWidth: thick * scale, lineCap: .butt, lineJoin: .round))
                    if let tipHead {
                        let radius = thick * scale / 2
                        var layer = context
                        layer.clip(to: tipHead.exact)
                        layer.fill(Path(ellipseIn: CGRect(x: tipHead.center.x - radius, y: tipHead.center.y - radius, width: radius * 2, height: radius * 2)), with: color)
                    }
                }
                context.blendMode = .normal
                // 명암을 굵은 것부터 한 겹씩, **몸통과 머리를 같은 겹에서 함께** 칠한다.
                // 따로 칠하면 심하게 굽은 자리에서 한쪽의 어두운 가장자리가 다른 쪽의 밝은 가운데를 가로질러 실금이 보인다.
                for (layer, (thick, white)) in shades.enumerated() {
                    // 물들일 때는 로고 그림의 그늘(`ReelLogoShade`)과 같은 곡선을 쓴다.
                    let color = GraphicsContext.Shading.color(tone?.lit(StartPoster.shade * pow(min(1, max(0, (247 - white * 255) / 40)), 1.7)) ?? Color(white: white))
                    // 가는 겹은 빛 쪽으로 민다.
                    let push = pushes[layer]
                    let piece = isWhole ? made.body[layer][index] : line.trimmedPath(from: max(from - Self.overlap(push: push), 0), to: to)
                    var context = context
                    context.translateBy(x: light.width * push * scale, y: light.height * push * scale)
                    context.stroke(piece, with: color, style: StrokeStyle(lineWidth: thick * scale, lineCap: .butt, lineJoin: .round))
                    let radius = thick * scale / 2
                    for head in heads {
                        var layer = context
                        layer.clip(to: head.half)
                        layer.fill(Path(ellipseIn: CGRect(x: head.center.x - radius, y: head.center.y - radius, width: radius * 2, height: radius * 2)), with: color)
                    }
                }
            }
        }
        .frame(width: width, height: width * ReelLogoLine.canvas.height / ReelLogoLine.canvas.width)
        .accessibilityHidden(true)
    }
}

/// 로고가 한 번 그려지고, 다 그려지면 로고 그림으로 스르륵 바뀐다. 잠깐 기다리는 화면에 쓴다 (프로필 카드를 만드는 동안 등).
struct ReelLogoWriting: View {
    var width: CGFloat
    /// 그리는 데 걸리는 시간(초)
    var duration = 1.5
    /// 다 그렸을 때 한 번 불린다. 무거운 준비(3D 카드 등)는 이 뒤에 시작해야 그리는 동안 끊기지 않는다.
    var onDrawn: (() -> Void)?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drawn: CGFloat = 0
    @State private var isDrawn = false
    /// 그림으로 다 바뀌었다. 그때까지는 그린 줄을 그대로 밑에 둔다 (둘을 맞바꾸면 중간에 로고가 잠깐 어두워진다).
    @State private var isSettled = false

    /// 나타나서 그림으로 바뀌기까지 걸리는 시간(초). 이만큼은 기다려야 그리다 만 로고가 보이지 않는다.
    static func settleTime(duration: Double = 1.5) -> Double { 0.15 + duration + 0.2 + 0.4 }

    var body: some View {
        ZStack {
            if !isSettled { ReelLogoStroke(width: width, drawn: drawn) }
            ReelMonoLogo(width: width).opacity(isDrawn ? 1 : 0)
        }
        .accessibilityHidden(true)
        .task {
            if reduceMotion {
                drawn = 1
                isDrawn = true
                isSettled = true
                onDrawn?()
                return
            }
            try? await Task.sleep(for: .milliseconds(150))
            withAnimation(.timingCurve(0.45, 0, 0.25, 1, duration: duration)) { drawn = 1 }
            try? await Task.sleep(for: .seconds(duration))
            guard !Task.isCancelled else { return }
            onDrawn?()
            try? await Task.sleep(for: .seconds(0.2))
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.4)) { isDrawn = true }
            try? await Task.sleep(for: .seconds(0.45))
            guard !Task.isCancelled else { return }
            isSettled = true
        }
    }
}

struct ReelLogoHero: View {
    /// 로고를 보여 줄지. 첫 화면에서는 큰 로고와 문구가 같은 자리에서 번갈아 나온다 (2026-12-19 사용자 요청):
    /// 로고가 한 줄로 그려짐 → 사라짐 → 문구 → 사라짐 → 다시 로고 → 다음 문구 …
    var showsLogo = true
    /// 로고 너비
    var logoWidth: CGFloat = 320
    /// 로고를 따라 달리는 빛과 뒤의 번짐. 한 가지 색 로고에는 어울리지 않아서 기본은 끈다.
    var showsLights = false
    /// 위에 다른 창(로그인, 약관)이 떠 있으면 true. 그동안은 진동을 내지 않는다.
    var isQuiet = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var drawn: CGFloat = 0
    @State private var isComplete = false
    @State private var left: CGFloat = 0
    @State private var leftGlow = 0.0
    @State private var right: CGFloat = 1
    @State private var rightGlow = 0.0
    @State private var spread: CGFloat = 0
    @State private var spreadGlow = 0.0
    @State private var halo = 0.0
    /// 지금 보이는 문장의 두 줄과, 줄마다 떠오른 정도
    @State private var lines = ["", ""]
    @State private var firstShown = false
    @State private var secondShown = false
    @State private var didGreet = false

    /// 문장마다 Reel이 들어간다 (2026-12-18 사용자 요청). 두 줄이 한 문장이다.
    /// 한 문장씩 차례로 돌아간다. 새 문구는 여기에 더하고 Onboarding.xcstrings에 번역을 넣는다.
    static var phrases: [[String]] {
        [
            [tr("소개팅 말고"), tr("Reel에서 자만추")],
            [tr("친구랑 둘이 오면"), tr("Reel에서 넷이 놀아요")],
            [tr("이번 주말 2 대 2"), tr("Reel이 찾아 줄게요")],
            [tr("어색한 건 친구가"), tr("상대 팀은 Reel이")],
            [tr("친구 한 명이면"), tr("Reel 준비 끝")],
            [tr("혼자 말고 둘이"), tr("Reel에서 만나요")]
        ]
    }
    @ScaledMetric(relativeTo: .largeTitle) private var textSize: CGFloat = 34
    /// 지금 쓰는 문장이 한 줄에 들어가는 크기. 쓰는 도중에 글자 크기가 바뀌지 않게 미리 잰다.
    @State private var fittedSize: CGFloat = 34
    @State private var available: CGFloat = 340
    private var width: CGFloat { logoWidth }
    private var scale: CGFloat { width / ReelLogoLine.canvas.width }
    /// 로고가 그려지는 동안 살짝 크게 있다가 제자리로 가라앉는다.
    @State private var settled = false
    /// 번갈아 나올 때, 지금이 로고 차례인지
    @State private var logoShown = false
    /// 로고가 문구 위에 따로 놓이는 예전 배치. 빛이 달리는 로고와, 움직임을 줄인 화면에서 쓴다.
    private var isStacked: Bool { showsLights || reduceMotion }

    var body: some View {
        let layout = isStacked ? AnyLayout(VStackLayout(spacing: showsLights ? 52 : 34)) : AnyLayout(ZStackLayout())
        return layout {
            if showsLogo { ZStack {
                if showsLights { logo.blur(radius: 44).scaleEffect(1.12).opacity(halo) }
                // 그리는 동안에는 줄을 직접 그리고, 다 그려지면 그 위에 로고 그림을 스르륵 겹친다.
                if !isStacked { ReelLogoStroke(width: width, drawn: drawn) }
                logo.opacity(isComplete ? 1 : 0)
                if showsLights {
                    Group {
                        pair(head: left, forward: true).opacity(leftGlow)
                        pair(head: right, forward: false).opacity(rightGlow)
                        light(from: 0.5 - spread, to: 0.5 + spread).opacity(spreadGlow)
                    }
                    .blendMode(.plusLighter)
                }
            }
            .frame(width: width, height: width * ReelLogoLine.canvas.height / ReelLogoLine.canvas.width)
            .scaleEffect(isStacked ? 1 : (logoShown ? (settled ? 1 : 1.05) : 0.96))
            .blur(radius: isStacked || logoShown ? 0 : 10)
            .opacity(isStacked || logoShown ? 1 : 0) }

            VStack(spacing: 4) {
                line(lines[0], isShown: firstShown)
                line(lines[1], isShown: secondShown)
            }
        }
        .frame(maxWidth: .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { available = $0 - 44 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Reel. " + Self.phrases[0].joined(separator: ". "))
        .task { await run() }
    }

    /// 한 줄이 흐릿하게 아래에서 떠올라 또렷해진다
    private func line(_ text: String, isShown: Bool) -> some View {
        Text(text.isEmpty ? " " : text)
            .font(.system(size: fittedSize, weight: .bold))
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: !reduceMotion, vertical: true)
            .opacity(isShown ? 1 : 0)
            .blur(radius: isShown ? 0 : 9)
            .offset(y: isShown ? 0 : 10)
    }

    private var logo: some View {
        ReelMonoLogo(width: width)
    }

    // MARK: 빛

    /// 나란히 달리는 빛 둘. 로고는 나중에 그은 획이 위로 올라오므로, 뒤쪽 획이 덮는 자리에서는 빛도 가린다.
    private func pair(head: CGFloat, forward: Bool) -> some View {
        let length: CGFloat = 0.030, gap: CGFloat = 0.030
        let direction: CGFloat = forward ? -1 : 1
        let first = (head, head + direction * length)
        let second = (first.1 + direction * gap, first.1 + direction * (gap + length))
        let end = max(first.0, second.1)
        return ZStack {
            light(from: min(first.0, first.1), to: max(first.0, first.1))
            light(from: min(second.0, second.1), to: max(second.0, second.1))
            ReelLogoLine().trim(from: min(end + 0.045, 1), to: 1)
                .stroke(style: StrokeStyle(lineWidth: ReelLogoLine.tube * scale, lineCap: .butt, lineJoin: .round))
                .blendMode(.destinationOut)
        }
        .compositingGroup()
    }

    private func light(from start: CGFloat, to end: CGFloat) -> some View {
        let line = ReelLogoLine().trim(from: min(max(start, 0), 1), to: min(max(end, 0), 1))
        return ZStack {
            line.stroke(.white.opacity(0.55), style: StrokeStyle(lineWidth: 84 * scale, lineCap: .round, lineJoin: .round)).blur(radius: 7)
            line.stroke(.white, style: StrokeStyle(lineWidth: 34 * scale, lineCap: .round, lineJoin: .round)).blur(radius: 2.5)
        }
    }

    // MARK: 순서

    @MainActor
    private func run() async {
        if reduceMotion {
            drawn = 1
            isComplete = true
            settled = true
            halo = 0.6
            fittedSize = min(textSize, 30)
            lines = Self.phrases[0]
            firstShown = true
            secondShown = true
            return
        }
        #if DEBUG
        // 확인용: `-logodrawn 0.3`으로 실행하면 그만큼만 그려진 채로 멈춰 있다.
        let fixed = UserDefaults.standard.double(forKey: "logodrawn")
        if fixed > 0, showsLogo {
            drawn = fixed
            logoShown = true
            settled = true
            return
        }
        #endif
        if showsLogo, !isComplete, showsLights {
            guard await pause(0.25) else { return }
            withAnimation(.easeInOut(duration: 2.3)) { drawn = 1 }
            withAnimation(.easeInOut(duration: 1.6).delay(0.9)) { halo = 0.6 }
            guard await pause(2.35) else { return }
            isComplete = true
        }
        // 문구가 떠 있는 중에 화면이 가려졌다 돌아오면 처음부터 다시 떠오르게 한다.
        firstShown = false
        secondShown = false
        let phrases = Self.phrases
        var turn = 0
        while !Task.isCancelled {
            let pair = phrases[turn % phrases.count]
            turn += 1
            if showsLogo, !showsLights {
                // 로고 차례. 끝나면 같은 자리에 문구가 나온다.
                guard await showLogo(isFirst: turn == 1) else { return }
                guard await present(pair) else { return }
                continue
            }
            reset()
            guard await pause(turn == 1 ? 0.5 : 0.15) else { return }

            if showsLogo, showsLights {
                withAnimation(.easeOut(duration: 0.3)) { leftGlow = 1 }
                withAnimation(.easeInOut(duration: 2.6)) { left = 0.40 }
            }
            guard await present(pair) else { return }
        }
    }

    /// 로고 차례: 펜으로 쓰듯 한 줄이 그려지고(그리는 동안 살짝 크게 있다가 가라앉는다), 잠시 머문 뒤 흐려지며 사라진다.
    private func showLogo(isFirst: Bool) async -> Bool {
        var plain = Transaction()
        plain.disablesAnimations = true
        withTransaction(plain) {
            drawn = 0
            isComplete = false
            settled = false
            logoShown = true
        }
        guard await pause(isFirst ? 0.35 : 0.1) else { return false }
        withAnimation(.timingCurve(0.45, 0, 0.25, 1, duration: 1.8)) { drawn = 1 }
        withAnimation(.smooth(duration: 2.1)) { settled = true }
        guard await pause(1.85) else { return false }
        // 다 그려진 뒤에는 로고 그림을 위에 스르륵 겹쳐 진짜 질감으로 바꾼다.
        withAnimation(.easeInOut(duration: 0.45)) { isComplete = true }
        guard await pause(1.0) else { return false }
        withAnimation(.easeIn(duration: 0.5)) { logoShown = false }
        return await pause(0.42)
    }

    private func reset() {
        left = 0
        right = 1
        spread = 0
        leftGlow = 0
        rightGlow = 0
        spreadGlow = 0
    }

    /// 한 문장을 띄운다: 첫 줄이 스르륵, 조금 뒤 둘째 줄이 스르륵. 잠시 머문 뒤 함께 스르륵 사라진다.
    /// 떠오를 때 손에 살짝 진동이 온다. 처음 한 번은 "톡-톡" 두 번, 그 뒤로는 아주 약하게 한 번.
    private func present(_ pair: [String]) async -> Bool {
        let size = min(textSize, 40)
        let font = UIFont.systemFont(ofSize: size, weight: .bold)
        let width = pair.map { ($0 as NSString).size(withAttributes: [.font: font]).width }.max() ?? 0
        fittedSize = width > available ? size * available / width : size
        lines = pair

        withAnimation(.easeOut(duration: 1.0)) { firstShown = true }
        withAnimation(.easeOut(duration: 1.0).delay(0.28)) { secondShown = true }
        if isQuiet {
            // 다른 창을 보는 동안에는 조용히
        } else if !didGreet {
            didGreet = true
            UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: 0.85)
            guard await pause(0.12) else { return false }
            UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: 0.45)
        } else {
            UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: 0.4)
        }
        guard await pause(3.0) else { return false }

        withAnimation(.easeIn(duration: 0.7)) { firstShown = false; secondShown = false }
        return await pause(0.95)
    }

    private func pause(_ seconds: Double) async -> Bool {
        do { try await Task.sleep(for: .seconds(seconds)); return true } catch { return false }
    }
}
