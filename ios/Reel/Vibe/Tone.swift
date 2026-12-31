import SwiftUI
import simd

// 새 느낌의 색 (2026-12-31 사용자: "지금 이 바이브 그대로 다른 화면들도"). 확정 화면 6안에서 그대로 옮겨 왔다.
// 바탕끼리, 글자끼리 밝기를 똑같이 맞춰서 색이 바뀔 때 번쩍이지 않고 색깔만 옮겨 간다.

/// 바탕과 글자, 두 색 한 벌. 사람 눈에 고른 색 공간(OKLab)에서 고른다.
/// 바탕은 색상각 하나로 정해진다. 초록 160, 청록 232, 파랑 272, 보라 322, 장미 370이 한 줄로 이어져 있어서
/// 어느 색에서 어느 색으로 가든 이 줄 위의 고운 색만 지나간다(흙빛이나 회색을 지나지 않는다).
struct Tone: Equatable {
    var hue: Double
    var i: SIMD3<Double>

    /// 색 없이 밝기만 있는 한 벌(채팅방의 흑백 테마)
    private var isGray = false

    init(_ hue: Double, _ inkHue: Double) {
        self.hue = hue
        i = .init(0.925, 0.06 * cos(inkHue * .pi / 180), 0.06 * sin(inkHue * .pi / 180))
    }

    // 바탕 색상각과, 거기에 얹는 글자색(분홍 355 · 버터 90 · 민트 165 · 살구 68)
    static let blue = Tone(272, 355)
    static let violet = Tone(322, 165)
    static let rose = Tone(370, 90)
    static let teal = Tone(232, 68)
    static let green = Tone(160, 355)
    /// 팀원의 확인을 기다리는 동안. 글자를 옅게 해도 탁해지지 않게 바탕과 가까운 글자색을 쓴다.
    static let waiting = Tone(322, 355)
    /// 끝났거나 쉬는 화면. 두 색이 가까워 조용하다.
    static let calm = Tone(232, 210)

    static let gray: Tone = {
        var tone = Tone(272, 355)
        tone.isGray = true
        tone.i = .init(0.94, 0, 0)
        return tone
    }()

    /// 색상각마다 정해 둔 진하기. 사이는 부드럽게 잇는다.
    private static let line: [(Double, Double)] = [(160, 0.105), (200, 0.092), (232, 0.1), (272, 0.18), (322, 0.125), (370, 0.145)]
    private var chroma: Double {
        if isGray { return 0.004 }
        for k in 1..<Tone.line.count where hue <= Tone.line[k].0 || k == Tone.line.count - 1 {
            let a = Tone.line[k - 1], b = Tone.line[k]
            return a.1 + (b.1 - a.1) * ease((hue - a.0) / (b.0 - a.0))
        }
        return 0.1
    }
    private func shade(_ light: Double, _ most: Double) -> Color {
        let a = hue * .pi / 180, c = min(chroma, most)
        return Tone.color(.init(light, c * cos(a), c * sin(a)))
    }

    /// 화면 바탕
    var ground: Color { shade(0.55, 1) }
    /// 큰 글자와 단추
    var ink: Color { Tone.color(i) }
    /// 밝은 단추 위에 올리는 짙은 글자색. 바탕과 같은 색상이다.
    var deep: Color { shade(0.36, 0.11) }
    /// 바탕보다 한 단계 짙은 칸
    var well: Color { shade(0.48, 0.15) }

    /// 아직 비어 있거나 기다리는 자리의 옅은 큰 글자. 밝은 글자를 투명하게 겹치면 색이 탁해져서, 바탕과 같은 색을 한 단계 밝게 쓴다.
    var mist: Color { shade(0.69, 0.12) }

    /// 바탕 위에 떠 있는 판(채팅방의 단추와 입력칸)
    var plate: Color { shade(0.62, 0.13) }

    /// 화면 위에 뜨는 창의 색. 뒤 화면과 구별되게 줄 위에서 한 걸음 옮긴다.
    var sheet: Tone { if isGray { return self }; var next = self; next.hue += hue <= 265 ? 48 : -48; return next }

    static func color(_ c: SIMD3<Double>) -> Color {
        let l = pow(c.x + 0.3963377774 * c.y + 0.2158037573 * c.z, 3)
        let m = pow(c.x - 0.1055613458 * c.y - 0.0638541728 * c.z, 3)
        let s = pow(c.x - 0.0894841775 * c.y - 1.2914855480 * c.z, 3)
        let r = 4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s
        let g = -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s
        let b = -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s
        return Color(.sRGBLinear, red: min(1, max(0, r)), green: min(1, max(0, g)), blue: min(1, max(0, b)))
    }
}

/// 0에서 1까지 처음과 끝이 완만한 곡선
func ease(_ x: Double) -> Double { let t = min(1, max(0, x)); return t * t * (3 - 2 * t) }

/// 화면 바탕. 색이 바뀔 때 색상각 줄을 따라 물든다.
struct Ground: View, Animatable {
    var tone: Tone
    var animatableData: Double {
        get { tone.hue }
        set { tone.hue = newValue }
    }
    var body: some View { tone.ground }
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
        let a = hue * .pi / 180
        var next = self
        next.i = isGray ? .init(0.36, 0, 0) : .init(0.4, 0.1 * cos(a), 0.1 * sin(a))
        return next
    }
}
