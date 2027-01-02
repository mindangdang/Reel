import SwiftUI
import simd

// 새 느낌의 색. 2026-12-31 밤 사용자: "기본이 보라색인 것도 맘에 안들고", "색도 좀 더 다양하게 추가해봐".
// 그 전에는 모든 바탕의 밝기가 같고 색상각만 달랐다. 지금은 색마다 밝기와 진하기를 따로 정해서 남색·와인·숲처럼 깊은 색도 쓴다.
// 기본은 보라 기운이 없는 파랑이다. 보라는 채팅방 테마에서 고를 때만 나온다.

/// 바탕과 글자, 두 색 한 벌. 사람 눈에 고른 색 공간(OKLab)에서 고른다.
struct Tone: Equatable {
    /// 바탕: 밝기, 진하기, 색상각
    var base: SIMD3<Double>
    /// 글자
    var i: SIMD3<Double>

    init(_ light: Double, _ chroma: Double, _ hue: Double, _ ink: Ink) {
        base = .init(light, chroma, hue)
        i = ink.lab
    }

    /// 바탕에 얹는 글자색
    enum Ink {
        case butter, lemon, lime, mint, sky, pink, peach, cream, white
        var lab: SIMD3<Double> {
            let (light, chroma, hue): (Double, Double, Double) = switch self {
            case .butter: (0.955, 0.065, 100)
            case .lemon: (0.945, 0.12, 105)
            case .lime: (0.93, 0.155, 120)
            case .mint: (0.93, 0.09, 160)
            case .sky: (0.90, 0.065, 230)
            case .pink: (0.89, 0.075, 355)
            case .peach: (0.90, 0.075, 65)
            case .cream: (0.965, 0.03, 90)
            case .white: (0.97, 0, 0)
            }
            return .init(light, chroma * cos(hue * .pi / 180), chroma * sin(hue * .pi / 180))
        }
    }

    // 흰 작은 글씨가 어느 바탕에서나 읽히도록 바탕의 밝기는 0.61을 넘기지 않는다.
    /// 기본색
    static let blue = Tone(0.56, 0.21, 259, .butter)
    static let sky = Tone(0.575, 0.13, 240, .cream)
    static let navy = Tone(0.33, 0.13, 264, .sky)
    static let teal = Tone(0.54, 0.095, 205, .peach)
    static let green = Tone(0.53, 0.135, 152, .pink)
    static let forest = Tone(0.40, 0.085, 158, .lime)
    static let orange = Tone(0.605, 0.19, 40, .cream)
    static let red = Tone(0.56, 0.21, 27, .pink)
    static let pink = Tone(0.60, 0.21, 2, .lemon)
    static let wine = Tone(0.38, 0.13, 14, .peach)
    static let cocoa = Tone(0.42, 0.075, 48, .sky)
    /// 채팅방의 베리 테마에서만 쓴다.
    static let violet = Tone(0.50, 0.17, 310, .lime)
    /// 끝났거나 쉬는 화면. 색을 거의 덜어 내 조용하다.
    static let calm = Tone(0.36, 0.03, 250, .sky)
    /// 색 없이 밝기만 있는 한 벌(채팅방의 흑백 테마)
    static let gray = Tone(0.50, 0.004, 260, .white)

    private func shaded(_ light: Double, _ most: Double) -> SIMD3<Double> {
        let a = base.z * .pi / 180, c = min(base.y, most)
        return .init(light, c * cos(a), c * sin(a))
    }
    private func shade(_ light: Double, _ most: Double) -> Color { Tone.color(shaded(light, most)) }

    /// 화면 바탕
    var ground: Color { shade(base.x, 1) }
    /// 큰 글자와 단추
    var ink: Color { Tone.color(i) }
    /// 밝은 단추 위에 올리는 짙은 글자색. 바탕과 같은 색상이다.
    var deep: Color { shade(min(0.36, base.x), 0.11) }
    /// 바탕보다 한 단계 짙은 칸
    var well: Color { shade(base.x - 0.07, base.y * 0.85) }

    /// 아직 비어 있거나 기다리는 자리의 옅은 큰 글자. 밝은 글자를 투명하게 겹치면 색이 탁해져서, 바탕과 같은 색을 한 단계 밝게 쓴다.
    var mist: Color { shade(base.x + 0.14, 0.13) }

    /// 흰 로고의 그늘. 회색 대신 바탕색이 비친 것처럼 물든다.
    var glow: Color { shade(max(base.x + 0.06, 0.58), 0.16) }
    /// 로고가 바탕에 드리우는 그림자. 검정 대신 바탕색을 깊게 한 색이다.
    var cast: Color { shade(base.x * 0.6, base.y * 0.8) }

    /// 바탕 위에 떠 있는 판(채팅방의 단추와 입력칸)
    var plate: Color { shade(base.x + 0.07, 0.15) }

    /// 화면 위에 뜨는 창의 색. 뒤 화면과 구별되게, 같은 색을 깊은 화면에서는 밝히고 밝은 화면에서는 깊게 한다.
    var sheet: Tone {
        var next = self
        next.base.x += base.x < 0.45 ? 0.1 : -0.12
        next.base.y = min(base.y, 0.17)
        return next
    }

    /// 두 색 사이의 색. 색상환을 돌아가지 않고 곧장 간다. 먼 색 사이에서는 색이 저절로 옅어져서 보라나 노랑 같은 엉뚱한 색이 끼지 않는다.
    func mixed(with other: Tone, _ part: Double) -> Tone {
        var next = self
        let along = along + (other.along - along) * part
        next.base = .init(base.x + (other.base.x - base.x) * part, simd_length(along), Tone.hue(along))
        next.i += (other.i - i) * part
        return next
    }

    /// 글자색을 바탕과 같은 색상의 아주 옅은 색으로 바꾼 한 벌. 바탕이 바뀌면 글자도 그 색의 빛을 따라간다.
    var pale: Tone {
        var next = self
        let a = base.z * .pi / 180
        next.i = .init(0.962, 0.034 * cos(a), 0.034 * sin(a))
        return next
    }

    /// 색이 향하는 쪽(색상환 위의 화살표)
    fileprivate var along: SIMD2<Double> { .init(cos(base.z * .pi / 180), sin(base.z * .pi / 180)) * base.y }
    fileprivate static func hue(_ along: SIMD2<Double>) -> Double { atan2(along.y, along.x) * 180 / .pi }

    /// 흰 면에 그늘(`glow`)이 이만큼 비친 색. 로고를 줄로 그리는 동안에도 다 그린 로고 그림과 같은 색으로 보이게 한다.
    func lit(_ part: Double) -> Color {
        let g = Tone.shown(shaded(max(base.x + 0.06, 0.58), 0.16))
        return Color(red: 1 + (g.x - 1) * part, green: 1 + (g.y - 1) * part, blue: 1 + (g.z - 1) * part)
    }

    /// 흑백 사진을 바탕색 한 가지로 물들일 때 쓰는 두 색: 가장 어두운 곳의 색과, 거기에 밝기만큼 더할 색
    var dye: (dark: Color, span: Color) {
        // 사진은 밝을수록 물이 빠져 보여서, 밝은 쪽은 바탕보다 진하게 쓴다(`shaded`는 바탕의 진하기를 넘지 못한다).
        func ink(_ light: Double, _ chroma: Double) -> SIMD3<Double> { Tone.shown(.init(light, along.x / base.y * chroma, along.y / base.y * chroma)) }
        let dark = ink(max(0.24, base.x - 0.14), base.y * 0.95), light = ink(min(0.9, base.x + 0.3), base.y * 1.5)
        let span = simd_max(light - dark, .zero)
        return (Color(red: dark.x, green: dark.y, blue: dark.z), Color(red: span.x, green: span.y, blue: span.z))
    }
    /// 화면에 보내는 값(감마를 입힌 빨강·초록·파랑)
    private static func shown(_ c: SIMD3<Double>) -> SIMD3<Double> {
        func curve(_ x: Double) -> Double { x <= 0.0031308 ? 12.92 * x : 1.055 * pow(x, 1 / 2.4) - 0.055 }
        let v = linear(c)
        return .init(curve(v.x), curve(v.y), curve(v.z))
    }

    static func color(_ c: SIMD3<Double>) -> Color {
        let v = linear(c)
        return Color(.sRGBLinear, red: v.x, green: v.y, blue: v.z)
    }

    private static func linear(_ c: SIMD3<Double>) -> SIMD3<Double> {
        let l = pow(c.x + 0.3963377774 * c.y + 0.2158037573 * c.z, 3)
        let m = pow(c.x - 0.1055613458 * c.y - 0.0638541728 * c.z, 3)
        let s = pow(c.x - 0.0894841775 * c.y - 1.2914855480 * c.z, 3)
        let r = 4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s
        let g = -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s
        let b = -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s
        return .init(min(1, max(0, r)), min(1, max(0, g)), min(1, max(0, b)))
    }
}

/// 0에서 1까지 처음과 끝이 완만한 곡선
func ease(_ x: Double) -> Double { let t = min(1, max(0, x)); return t * t * (3 - 2 * t) }

/// 화면 바탕. 색이 바뀔 때는 불을 살짝 낮췄다 켜듯 지나간다: 먼 색 사이의 한가운데에서는 색을 거의 덜고 조금 어두워진다.
/// 그 전에는 색상환을 돌아가서, 분홍에서 초록으로 갈 때 노랑이, 파랑에서 주황으로 갈 때 보라가 번쩍였다
/// (2026-12-31 사용자: "화면 전환할때 배경 색이 막 이상하게 튀는 현상이 있는데 이거 잡아주고").
/// 색은 시스템이 따로 돌린다(Core Animation). 지도처럼 무거운 화면을 여느라 앱이 멈칫하는 동안에도 색은 건너뛰지 않고 끝까지 간다.
struct Ground: UIViewRepresentable {
    /// 바탕색이 바뀌는 빠르기. 단추와 글자도 이 빠르기로 물든다.
    static let turn = Animation.smooth(duration: 0.6)

    let tone: Tone
    /// 색이 바뀌는 데 걸리는 시간. 함께 물드는 글자의 `.smooth(duration:)`과 같게 둔다.
    var seconds = 0.6

    func makeUIView(context: Context) -> Dye { Dye() }
    func updateUIView(_ view: Dye, context: Context) { view.turn(to: tone, over: seconds) }

    final class Dye: UIView {
        private var from: Tone?, to: Tone?, began = 0.0, seconds = 0.6

        func turn(to next: Tone, over seconds: Double) {
            guard next.base != to?.base else { return }
            let now = CACurrentMediaTime()
            // 바뀌는 도중에 또 바뀌면 지금 보이는 색에서 이어 간다.
            let start = from.flatMap { from in to.map { Tone.passing(from, $0, Self.part(now - began, self.seconds), dip: Self.dip(self.seconds)) } } ?? to
            (from, to, began, self.seconds) = (start, next, now, seconds)
            layer.backgroundColor = UIColor(next.ground).cgColor
            layer.removeAnimation(forKey: "tone")
            guard let start, seconds > 0 else { return }
            let steps = 40, length = seconds * 1.5
            let turn = CAKeyframeAnimation(keyPath: "backgroundColor")
            turn.values = (0...steps).map { UIColor(Tone.passing(start, next, Self.part(Double($0) / Double(steps) * length, seconds), dip: Self.dip(seconds)).ground).cgColor }
            turn.duration = length
            layer.add(turn, forKey: "tone")
        }

        /// 화면이 넘어갈 때는 먼 색 사이에서 불이 잠깐 잦아들듯 어두워져서, 흙빛 같은 엉뚱한 색이 끼어 보이지 않는다. 천천히 색만 도는 첫 화면은 거의 그대로 둔다.
        private static func dip(_ seconds: Double) -> Double { seconds < 1 ? 0.14 : 0.05 }

        /// `.smooth(duration:)`이 그 시각에 와 있는 자리
        private static func part(_ time: Double, _ seconds: Double) -> Double {
            guard seconds > 0, time < seconds * 1.5 else { return 1 }
            let x = 2 * .pi / seconds * max(0, time)
            return 1 - (1 + x) * exp(-x)
        }
    }
}

extension Tone {
    /// 바탕이 한 색에서 다른 색으로 가는 길의 한 점. 두 끝의 색이 같은 쪽이면 그대로, 반대쪽이면 한가운데에서 색을 덜고 `dip`까지 어두워진다.
    fileprivate static func passing(_ a: Tone, _ b: Tone, _ part: Double, dip: Double) -> Tone {
        var now = b
        let along = a.along + (b.along - a.along) * part, chroma = simd_length(along)
        let whole = a.base.y + (b.base.y - a.base.y) * part, pure = min(1, chroma / max(whole, 0.0001))
        now.base = .init(a.base.x + (b.base.x - a.base.x) * part - dip * (1 - pure), chroma * pure, hue(along))
        return now
    }
}

private struct VibeKey: EnvironmentKey { static let defaultValue: Tone? = nil }
extension EnvironmentValues {
    /// 새 느낌으로 그리는 화면이면 그 화면의 색. 없으면(가입 뒤 화면들) 예전 모양 그대로 그린다.
    var vibe: Tone? {
        get { self[VibeKey.self] }
        set { self[VibeKey.self] = newValue }
    }
}

extension Tone {
    /// 밝게 찬 칸 위에서 쓰는 색: 큰 글자를 짙은 색으로 그린다.
    var flipped: Tone {
        let a = base.z * .pi / 180, c = min(base.y, 0.11)
        var next = self
        next.i = .init(min(0.4, base.x), c * cos(a), c * sin(a))
        return next
    }
}
