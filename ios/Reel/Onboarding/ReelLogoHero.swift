import SwiftUI

// A01의 로고 애니메이션. Reel 로고는 처음부터 끝까지 이어진 한 줄이다.
// 1) 그 줄이 그려지며 로고가 된다.  2) 문구의 첫 마디: 왼쪽 끝에서 빛 둘이 들어온다.
// 3) 둘째 마디: 오른쪽 끝에서 다른 빛 둘이 들어와 가운데서 만나고, 줄 전체로 번진다.
// 문구는 한 문장씩 스르륵 떠올랐다가 스르륵 사라진다. 타자 치듯 한 글자씩 쓰지 않는다 (2026-12-18 사용자 요청).

/// 로고 그림(1983×1054)의 튜브 한가운데를 따라가는 선. 로고 그림이 바뀌면 점도 다시 따야 한다.
struct ReelLogoLine: Shape {
    static let canvas = CGSize(width: 1983, height: 1054)
    /// 튜브 굵기 (canvas 기준)
    static let tube: CGFloat = 146

    private static let points: [CGPoint] = [
        (114, 940), (153, 800), (188, 690), (232, 545), (290, 405), (375, 300), (495, 258), (612, 292), (672, 385), (645, 480),
        (565, 550), (400, 606), (300, 630), (262, 690), (290, 770), (370, 870), (487, 924), (600, 888), (700, 815), (795, 750),
        (935, 650), (1010, 520), (905, 437), (770, 520), (700, 690), (725, 850), (832, 927), (970, 888), (1100, 812), (1198, 750),
        (1338, 650), (1413, 520), (1308, 437), (1173, 520), (1103, 690), (1128, 850), (1235, 929), (1370, 886), (1470, 800),
        (1532, 731), (1642, 586), (1780, 370), (1836, 215), (1738, 113), (1640, 190), (1580, 340), (1540, 540), (1514, 730),
        (1540, 865), (1645, 930), (1770, 888), (1870, 824)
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

struct ReelLogoHero: View {
    /// 로고는 일단 뺐다 (2026-12-18 사용자 결정). true로 주면 로고와 빛이 다시 나온다.
    var showsLogo = true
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
    private let width: CGFloat = 320
    private var scale: CGFloat { width / ReelLogoLine.canvas.width }

    var body: some View {
        VStack(spacing: 52) {
            if showsLogo { ZStack {
                logo.blur(radius: 44).scaleEffect(1.12).opacity(halo)
                // 그려지는 동안만 선 모양으로 가린다. 다 그려지면 원본 그대로 보여 준다.
                if isComplete {
                    logo
                } else {
                    logo.mask {
                        ReelLogoLine().trim(from: 0, to: drawn)
                            .stroke(style: StrokeStyle(lineWidth: 178 * scale, lineCap: .round, lineJoin: .round))
                    }
                }
                Group {
                    pair(head: left, forward: true).opacity(leftGlow)
                    pair(head: right, forward: false).opacity(rightGlow)
                    light(from: 0.5 - spread, to: 0.5 + spread).opacity(spreadGlow)
                }
                .blendMode(.plusLighter)
            }
            .frame(width: width, height: width * ReelLogoLine.canvas.height / ReelLogoLine.canvas.width) }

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
        Image("ReelLogo").resizable().scaledToFit().frame(width: width)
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
            halo = 0.6
            fittedSize = min(textSize, 30)
            lines = Self.phrases[0]
            firstShown = true
            secondShown = true
            return
        }
        if showsLogo, !isComplete {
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
            reset()
            guard await pause(turn == 1 ? 0.5 : 0.15) else { return }

            if showsLogo {
                withAnimation(.easeOut(duration: 0.3)) { leftGlow = 1 }
                withAnimation(.easeInOut(duration: 2.6)) { left = 0.40 }
            }
            guard await present(pair) else { return }
        }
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
