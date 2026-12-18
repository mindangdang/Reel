import SwiftUI

// A01의 로고 애니메이션. Reel 로고는 처음부터 끝까지 이어진 한 줄이다.
// 1) 그 줄이 그려지며 로고가 된다.  2) 문구의 첫 마디: 왼쪽 끝에서 빛 둘이 들어온다.
// 3) 둘째 마디: 오른쪽 끝에서 다른 빛 둘이 들어와 가운데서 만나고, 줄 전체로 번진다.
// 한 글자씩 쓰고 지우는 문구와 속도는 Seazon LoginView(OnboardingIdentityLoop) 그대로다.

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
    @State private var text = ""
    @State private var showsCursor = false

    /// 짧고 당당한 한마디 (2026-12-18 사용자 선택: 이야기 투는 "너무 별로", 짧은 선언형으로).
    /// 두 마디가 한 벌이다. 한 벌씩 차례로 돌아간다. 새 문구는 여기에 더하고 Onboarding.xcstrings에 번역을 넣는다.
    static var phrases: [[String]] {
        [
            [tr("소개팅 말고"), tr("자만추")],
            [tr("둘이 나가서"), tr("넷이 놀아요")],
            [tr("자만추,"), tr("이제 만들어서 해요")],
            [tr("친구 한 명이면"), tr("준비 끝")],
            [tr("이번 주말,"), tr("2 대 2 어때요?")],
            [tr("어색한 건"), tr("친구가 맡아요")],
            [tr("상대 팀은"), tr("Reel이 찾아요")],
            [tr("혼자 말고"), tr("둘이 와요")]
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

            HStack(spacing: 3) {
                Text(text.isEmpty ? " " : text)
                    .font(.system(size: fittedSize, weight: .bold))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: !reduceMotion, vertical: true)
                Capsule()
                    .fill(ReelBrand.accent)
                    .frame(width: 3, height: fittedSize)
                    .opacity(showsCursor ? 1 : 0)
            }
        }
        .frame(maxWidth: .infinity)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { available = $0 - 44 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Reel. " + Self.phrases[0].joined(separator: ". "))
        .task { await run() }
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
            text = Self.phrases[0].joined(separator: "\n")
            return
        }
        if showsLogo, !isComplete {
            guard await pause(0.25) else { return }
            withAnimation(.easeInOut(duration: 2.3)) { drawn = 1 }
            withAnimation(.easeInOut(duration: 1.6).delay(0.9)) { halo = 0.6 }
            guard await pause(2.35) else { return }
            isComplete = true
        }
        let phrases = Self.phrases
        var turn = 0
        while !Task.isCancelled {
            let pair = phrases[turn % phrases.count]
            turn += 1
            reset()
            guard await pause(0.6) else { return }

            withAnimation(.easeOut(duration: 0.3)) { leftGlow = 1 }
            withAnimation(.easeInOut(duration: 2.6)) { left = 0.40 }
            guard await write(pair[0], hold: 1.2) else { return }

            withAnimation(.easeOut(duration: 0.3)) { rightGlow = 1 }
            withAnimation(.easeInOut(duration: 1.6)) { right = 0.5 }
            withAnimation(.easeIn(duration: 0.5).delay(1.1)) { left = 0.5 }
            withAnimation(.easeOut(duration: 0.35).delay(1.6)) { leftGlow = 0; rightGlow = 0 }
            withAnimation(.easeOut(duration: 0.15).delay(1.6)) { spreadGlow = 1 }
            withAnimation(.easeOut(duration: 1.1).delay(1.6)) { spread = 0.5; halo = 1 }
            withAnimation(.easeInOut(duration: 1.2).delay(2.15)) { spreadGlow = 0 }
            withAnimation(.easeInOut(duration: 1.8).delay(2.8)) { halo = 0.6 }
            guard await write(pair[1], hold: 2.0) else { return }
        }
    }

    private func reset() {
        left = 0
        right = 1
        spread = 0
        leftGlow = 0
        rightGlow = 0
        spreadGlow = 0
        text = ""
        showsCursor = false
    }

    private func write(_ phrase: String, hold: Double = 1.0) async -> Bool {
        let size = min(textSize, 44)
        let width = (phrase as NSString).size(withAttributes: [.font: UIFont.systemFont(ofSize: size, weight: .bold)]).width
        fittedSize = width > available ? size * available / width : size
        showsCursor = true
        for character in phrase {
            text.append(character)
            guard await pause(0.105) else { return false }
        }
        guard await pause(hold) else { return false }
        while !text.isEmpty {
            text.removeLast()
            guard await pause(0.062) else { return false }
        }
        showsCursor = false
        return await pause(0.2)
    }

    private func pause(_ seconds: Double) async -> Bool {
        do { try await Task.sleep(for: .seconds(seconds)); return true } catch { return false }
    }
}
