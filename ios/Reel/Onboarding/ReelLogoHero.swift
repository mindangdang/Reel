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
/// 로고는 획이 서로 겹친다(R의 기둥과 다리, e와 e, e와 l). 그림을 굵은 선 모양으로만 가리면, 지금 긋는 획 옆에 붙어 있는
/// 다음 획이 조각나서 미리 보인다 (2026-12-19 사용자 지적: "R에서 글자 겹쳐있는 부분이 어색"). 그래서 이렇게 그린다:
///   1. 로고 그림은 지금까지 그은 줄 둘레만 보여 주되, **아직 긋지 않은 줄의 자리는 비운다**. 나중 획은 제 차례에만 나타난다.
///   2. 비운 자리(나중 획이 위로 덮을 곳)는 로고와 같은 색 한 가지로 메운다. 먼저 그은 획이 끊겨 보이지 않는다.
///   3. 펜 끝은 줄 굵기의 둥근 점으로 보여 준다.
struct ReelLogoStroke: View {
    var width: CGFloat
    var drawn: CGFloat
    @Environment(\.colorScheme) private var scheme

    /// 로고 그림의 바탕색 (그림에서 잰 값)
    private var ink: Color { scheme == .dark ? Color(white: 0.933) : Color(white: 0.07) }
    /// 메우는 줄의 굵기. 줄보다 조금 굵게 긋고 로고 그림 모양으로 오려 낸다.
    private static let fill: CGFloat = 152
    /// 그림을 드러내는 굵기. 줄을 손으로 딴 것이라 넉넉해야 가장자리가 잘리지 않는다 (178이면 그림을 다 덮는다).
    private static let reveal: CGFloat = 178

    var body: some View {
        let scale = width / ReelLogoLine.canvas.width
        func style(_ line: CGFloat, cap: CGLineCap = .round) -> StrokeStyle {
            StrokeStyle(lineWidth: line * scale, lineCap: cap, lineJoin: .round)
        }
        return ZStack {
            // 메우는 줄은 로고 그림 모양으로 오려서, 줄 가장자리까지 꽉 차되 그림 밖으로는 나가지 않게 한다.
            ReelLogoLine().trim(from: 0, to: drawn).stroke(ink, style: style(Self.fill))
                .mask { ReelMonoLogo(width: width) }
            ReelMonoLogo(width: width)
                .mask {
                    ZStack {
                        // 끝은 잘라 둔다. 둥글게 두면 펜 끝 앞쪽의 아직 긋지 않은 줄 가장자리가 삐죽 보인다.
                        ReelLogoLine().trim(from: 0, to: drawn).stroke(style: style(Self.reveal, cap: .butt))
                        ReelLogoLine().trim(from: drawn, to: 1).stroke(style: style(ReelLogoLine.tube + 8, cap: .butt))
                            .blendMode(.destinationOut)
                        // 펜 끝
                        ReelLogoLine().trim(from: max(drawn - 0.0004, 0), to: drawn).stroke(style: style(ReelLogoLine.tube))
                            .opacity(drawn > 0 ? 1 : 0)
                    }
                    .compositingGroup()
                }
        }
        .frame(width: width, height: width * ReelLogoLine.canvas.height / ReelLogoLine.canvas.width)
        .accessibilityHidden(true)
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
                // 그려지는 동안만 선 모양으로 가린다. 다 그려지면 원본 그대로 보여 준다.
                if isComplete {
                    logo
                } else {
                    ReelLogoStroke(width: width, drawn: drawn)
                }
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
        // 다 그려진 뒤에는 가리지 않은 원본 그림으로 바꾼다.
        isComplete = true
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
