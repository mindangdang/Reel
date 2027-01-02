import SwiftUI

/// 첫 화면. 아주 크게 키운 Reel 로고가 이름 그대로 릴처럼 돌아간다.
/// 처음에는 R부터 한 줄로 그려진다. 그다음에는 글자 앞에서 잠깐 머물렀다가 다음 글자로 미끄러지고, 그때 문구도 바뀐다.
/// 손으로 밀면 릴이 따라 돌고, 놓으면 그 빠르기에서 천천히 제 박자로 돌아온다.
/// 바탕색은 로고가 미끄러지는 만큼만 천천히 물든다. 문구와 단추는 바탕과 같은 계열의 아주 옅은 색이다.
/// (2026-12-31 사용자: 글자마다 바탕·글자·단추 색이 한꺼번에 바뀌던 판은 "너무 어색하기도 하고 별로야", 파랑 하나로 멈춘 판에는 "색도 바뀌면 좋을 거 같긴한데..",
/// 글자만 버터색으로 멈춰 있던 판에는 "배경 색이 계속 바뀌어도 글자는 계속 누래서 뭔가 보기가 싫은 느낌", 크기는 "아주 살짝만" 줄여 달라고 했다)
/// 크게 잘린 흰 로고는 사용자가 만든 앱 아이콘 시안에서 가져왔다.
struct StartPoster: View {
    /// 지금 앞에 온 색. 위에 뜨는 창과 단추 글자의 색을 여기에 맞춘다.
    @Binding var tone: Tone
    /// 위에 다른 창이 떠 있으면 잠시 멈춘다.
    var isQuiet = false
    @Environment(\.accessibilityReduceMotion) private var calm
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .largeTitle) private var headline: CGFloat = 37
    @State private var width: CGFloat = 402
    @State private var drawn: CGFloat = 0
    @State private var isDrawn = false
    /// 그린 줄 위로 로고 그림이 겹쳐 올라왔는지. 매트한 질감과 그림자는 그림에만 있다.
    @State private var isSettled = false
    @State private var spin = Spin()
    /// 손을 댄 순간의 자리. 손을 떼면 없다.
    @State private var grabbed: Double?
    /// 지금 앞에 온 글자가 몇 번째인지
    @State private var step = 0
    /// 화면에 적힌 문구. 빨리 돌리는 동안에는 바꾸지 않는다.
    @State private var phrase = 0
    /// 둥글게 다듬은 문구
    @State private var made: [String: SoftLine] = [:]

    /// 릴의 자리. 로고 그림의 눈금으로 센다(로고 하나가 1983).
    /// 글자 앞에서 잠깐 머물렀다가 다음 글자로 미끄러진다. 손을 놓은 순간에는 손의 빠르기를 그대로 받고, 차츰 이 박자로 돌아온다.
    private struct Spin {
        var place: Double = 0
        var since = Date.now
        var speed: Double = 0
        var isRunning = false
        static let cruise: Double = 104
        static let settle: Double = 0.9
        /// 멈춰 보이는 자리: R, e, e, l이 차례로 한가운데에 오고, 마지막은 l의 꼬리와 다음 R이 함께 보인다.
        static let stops: [Double] = [0, 445, 845, 1290, 1640]
        static let turn = Double(ReelLogoLine.canvas.width)

        func at(_ now: Date) -> Double {
            guard isRunning else { return place }
            let t = max(0, now.timeIntervalSince(since))
            let even = place + Self.cruise * t + (speed - Self.cruise) * Self.settle * (1 - exp(-t / Self.settle))
            return even + (Self.paced(even) - even) * (1 - exp(-t / 1.4))
        }
        mutating func run(from place: Double, speed: Double) { self = Spin(place: place, since: .now, speed: speed, isRunning: true) }
        mutating func stop() { self = Spin(place: at(.now), since: .now, speed: 0, isRunning: false) }

        /// 지금 자리의 앞뒤 글자
        static func span(_ place: Double) -> (index: Int, from: Double, to: Double) {
            let lap = (place / turn).rounded(.down), rest = place - lap * turn
            let i = stops.lastIndex { $0 <= rest } ?? 0
            return (Int(lap) * stops.count + i, lap * turn + stops[i], lap * turn + (i + 1 < stops.count ? stops[i + 1] : turn))
        }
        /// 앞에 온 글자가 몇 번째인지
        static func step(at place: Double) -> Int {
            let s = span(place)
            return s.index + (place > (s.from + s.to) / 2 ? 1 : 0)
        }
        /// 고르게 가는 자리를 머무름과 미끄러짐으로 바꾼다. 머무는 동안에도 아주 조금씩은 흐른다.
        private static func paced(_ place: Double) -> Double {
            let s = span(place), part = (place - s.from) / (s.to - s.from)
            let t = min(1, max(0, (part - 0.3) / 0.7)), slide = t * t * t * (t * (t * 6 - 15) + 10)
            return s.from + (s.to - s.from) * (0.1 * part + 0.9 * slide)
        }
    }

    /// 바탕색의 차례. 이웃한 두 색 사이의 색도 고와야 한다: 푸른 쪽과 붉은 쪽은 짙은 초록과 와인에서만 건넌다.
    /// 파랑에서 분홍으로 바로 가면 보라가, 초록에서 주황으로 바로 가면 누런 색이 끼어 보인다(둘 다 사용자가 싫어한다).
    static let tones: [Tone] = [Tone.blue, .teal, .green, .forest, .wine, .pink, .orange, .wine, .forest, .teal].map(\.pale)
    private static func tone(_ step: Int) -> Tone { tones[((step % tones.count) + tones.count) % tones.count] }
    /// 릴의 자리에 따른 색. 시간이 아니라 자리를 따르므로, 손으로 돌리면 손을 따라 물들고 되돌리면 되돌아온다.
    private static func tone(at place: Double) -> Tone {
        let span = Spin.span(place), old = tone(span.index), new = tone(span.index + 1)
        let part = ease(((place - span.from) / (span.to - span.from) - 0.06) / 0.88)
        var now = old.mixed(with: new, part)
        // 짙은 초록과 와인 사이는 불을 조금 낮추듯 어둡고 색 없이 지난다. 그러지 않으면 카키색이 스친다.
        if cos((old.base.z - new.base.z) * .pi / 180) < -0.5 {
            now.base.x -= 0.07 * sin(.pi * part)
            now.base.y *= 1 - 0.75 * sin(.pi * part)
        }
        return now
    }

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { proxy in reel(in: proxy.size) }
            words
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Reel. " + ReelLogoHero.phrases[0].joined(separator: " "))
        .task { await open() }
        .task(id: ReelLogoHero.phrases) {
            // 처음 보일 문구부터 만든다.
            for line in ReelLogoHero.phrases.joined() where made[line] == nil {
                let soft = await Task.detached(priority: .userInitiated) { SoftLine(line) }.value
                if Task.isCancelled { return }
                made[line] = soft
            }
        }
        .onChange(of: isQuiet) { _, quiet in
            guard isDrawn, !calm else { return }
            if quiet { spin.stop() } else { spin.run(from: spin.place, speed: 0) }
        }
        .task(id: step) {
            guard step != phrase, (try? await Task.sleep(for: .seconds(0.15))) != nil else { return }
            withAnimation { phrase = step }
        }
    }

    // MARK: 릴

    private func reel(in size: CGSize) -> some View {
        let canvas = ReelLogoLine.canvas
        // 글자 위아래(로고 그림에서 36…1000)가 이 자리에 꼭 맞는 크기
        let unit: CGFloat = max(size.height, 1) / 964
        let width: CGFloat = canvas.width * unit
        let lead = VibePageMetrics.edge / unit - 41
        return TimelineView(.animation(paused: !spin.isRunning)) { line in
            let place = spin.at(line.date), now = Self.tone(at: place)
            let first = Int(((CGFloat(place) - lead) / canvas.width).rounded(.down))
            ZStack(alignment: .topLeading) {
                // 화면 끝까지 덮는 바탕. 아래의 문구와 단추는 나중에 그려져 이 위에 놓인다.
                Rectangle().fill(now.ground).frame(width: size.width, height: 2400).offset(y: -400).allowsHitTesting(false)
                ForEach(first...(first + 1), id: \.self) { index in
                    ZStack {
                        // 그림자는 줄보다 아래에 깐다. 흰 그림이 옅게 올라오는 동안 그림자가 비치면 로고가 잠깐 회색이 된다.
                        Image("ReelLogoCast").resizable().foregroundStyle(now.cast).opacity(isSettled ? 0.55 : 0).offset(y: 9)
                        if index == 0, !isDrawn { ReelLogoStroke(width: width, drawn: drawn, tone: now) }
                        logo(now).opacity(isSettled ? 1 : 0)
                    }
                    .frame(width: width, height: canvas.height * unit)
                    .environment(\.colorScheme, .dark)
                    .offset(x: (lead + CGFloat(index) * canvas.width - CGFloat(place)) * unit, y: -36 * unit)
                }
            }
            .frame(width: size.width, height: size.height, alignment: .topLeading)
            .onChange(of: Spin.step(at: place)) { _, new in
                if grabbed != nil { Haptic.select() }
                step = new
                tone = Self.tone(new)
            }
        }
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 6)
                .onChanged { value in
                    guard isDrawn else { return }
                    let moved = Double(value.translation.width / unit)
                    if grabbed == nil { spin.stop(); grabbed = spin.place + moved }
                    spin.place = (grabbed ?? 0) - moved
                }
                .onEnded { value in
                    guard grabbed != nil else { return }
                    grabbed = nil
                    if calm { return }
                    spin.run(from: spin.place, speed: min(max(Double(-value.velocity.width / unit), -5200), 5200))
                }
        )
    }

    /// 사용자가 준 흰 로고. 모양은 그대로 두고, 그늘만 바탕색으로 물들인다.
    private func logo(_ tone: Tone) -> some View {
        ZStack {
            Image("ReelLogoGrand").resizable().interpolation(.high).renderingMode(.template).foregroundStyle(.white)
            Image("ReelLogoShade").resizable().interpolation(.high).foregroundStyle(tone.glow).opacity(Self.shade)
        }
    }
    static let shade = 0.8

    private func open() async {
        guard !isDrawn else { return }
        if calm {
            drawn = 1
            isDrawn = true
            isSettled = true
            return
        }
        guard (try? await Task.sleep(for: .seconds(0.25))) != nil else { return }
        withAnimation(.timingCurve(0.4, 0, 0.3, 1, duration: 2.6)) { drawn = 1 }
        guard (try? await Task.sleep(for: .seconds(1.8))) != nil else { return }
        // 이때 줄은 화면 밖에서 l을 그리고 있다. 보이는 글자부터 그림의 질감으로 바꾼다.
        withAnimation(.easeInOut(duration: 0.6)) { isSettled = true }
        guard (try? await Task.sleep(for: .seconds(0.95))) != nil else { return }
        isDrawn = true
        if !isQuiet { spin.run(from: 0, speed: 0) }
    }

    // MARK: 문구

    private var words: some View {
        let all = ReelLogoHero.phrases
        // 앞 문구가 다 옅어진 다음에 새 문구가 올라온다. 가운데로 맞춘 글은 겹치면 뭉개져 보인다.
        return ZStack {
            SoftWords(lines: all[((phrase % all.count) + all.count) % all.count].map { made[$0] }, size: letter)
                .foregroundStyle(tone.ink)
                .id(phrase)
                .transition(AsymmetricTransition(
                    insertion: BlurReplaceTransition(configuration: .downUp).animation(.smooth(duration: 0.7).delay(0.32)),
                    removal: BlurReplaceTransition(configuration: .downUp).animation(.smooth(duration: 0.38))
                ))
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 26)
        .padding(.bottom, 14)
        .rise(1, distance: 50)
    }

    /// 가장 긴 줄도 한 줄에 들어가는 글자 크기. 어느 말, 어느 화면에서나 문구는 두 줄이고 문구끼리 크기가 같다.
    private var letter: CGFloat {
        let widest = ReelLogoHero.phrases.joined().map(SoftLine.width).max() ?? 1
        // 아주 큰 글씨에서는 아래 안내가 자리를 많이 쓴다. 문구까지 커지면 로고가 설 자리가 없다.
        return min(typeSize.isAccessibilitySize ? 30 : headline, (width - 2 * (VibePageMetrics.edge + 4)) / widest * 100)
    }
}
