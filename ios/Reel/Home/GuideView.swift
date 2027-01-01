import SwiftUI

/// 가입을 마친 사람에게 Reel을 세 장으로 알려 주는 안내. 둘이 한 팀 → 약속을 올리면 다른 팀이 옴 → 10,000원은 안 나올까 봐 맡기는 돈.
/// 장마다 주인공이 다르다: 첫 장은 여럿에게 물어 한 칸으로 붙는 나와 친구, 둘째 장은 다른 팀이 들어와 성사되는 약속, 셋째 장은 돈.
/// 사람은 사진 대신 색 칸과 큰 글자로 나타낸다 (2027-01-01 사용자: "튜토리얼이나 이런거 할떄는 웬만하면 사진 안들어가고 하면 좋겠는데").
/// 칸의 경계가 고무처럼 늘었다 줄며 다음 이야기가 된다 (2027-01-01 사용자: "애니메이션은 좋은데").
/// (같은 날 사용자: 일곱 장짜리에 "절차도 너무 많아", 큰 숫자만 있는 판에 "너무 간단한데", 따로 찍은 얼굴 둘을 쌓은 첫 장에 "뭔가 별로야",
///  사람 사진 넷이 선 셋째 장에 "전 화면이랑 너무 비슷해", 방지금을 한 줄로만 적은 것에 "좀 더 명확하게 해", 아래를 채운 긴 단추에 "이 버튼도 싫어")
/// (같은 날 저녁 사용자: 둘이 그냥 붙던 첫 장에 "좋은데 뭔가 아쉽냐", 주황·분홍·파랑이 섞인 둘째 장에 "색 조합도 별로", "다른팀이 들어오고 약속 성사되는 그런거까지 가면 좋을 거 같은데")
/// 날짜 맡기기, 24시간 안에 답하기 같은 자세한 규칙은 그 일이 생기는 화면에서 알려 준다.
/// 내 정보의 "사용법 다시 보기"로 다시 연다.
struct GuideView: View {
    /// 내 정보에서 다시 연 것인지. 그때는 왼쪽 위에서 언제든 닫을 수 있고 마지막 단추가 "닫기"다.
    var isReplay = false
    let onDone: () -> Void
    @State private var step: Step
    /// 이 장에서 지금까지 저절로 일어난 일의 수. 앞 것이 자리를 잡은 다음 하나씩 일어난다.
    @State private var beat = 0
    /// 다 일어난 뒤에는 칸의 경계만 천천히 오르내린다.
    @State private var isHigh: Bool?
    @Environment(\.accessibilityReduceMotion) private var calm

    enum Step: Int, CaseIterable {
        case team, plan, meet

        /// 앞은 가입의 마지막 화면(빨강), 뒤는 답장을 기다리는 화면(빨강)이라 그 둘레의 색만 쓴다.
        var tone: Tone {
            switch self {
            case .team: .red
            case .plan: .blue
            case .meet: .pink
            }
        }

        /// 저절로 일어나는 일마다, 그 앞에 쉬는 시간
        /// team: 한 친구가 수락, 한 칸으로 붙음 / plan: 시각, 할 것, 동네, 다른 팀의 신청, 약속 성사 / meet: 돌려받는 때와 못 받는 때가 한 줄씩
        var waits: [Double] {
            switch self {
            case .team: [1.5, 1.35]
            case .plan: [1.1, 0.8, 0.8, 1.3, 1.9]
            case .meet: [1.3, 0.95, 0.95]
            }
        }
    }

    /// 칸이 늘어나고 바탕이 물드는 시간
    private static let turn = 1.1

    init(isReplay: Bool = false, first: Step = .team, onDone: @escaping () -> Void) {
        self.isReplay = isReplay
        self.onDone = onDone
        _step = State(initialValue: first)
    }

    var body: some View {
        let isLast = step == .meet
        GeometryReader { proxy in
            let inset = proxy.safeAreaInsets.bottom, lift = max(inset, 14) + 8
            VStack(spacing: 14) {
                VibeHeader(title: title, caption: caption, side: isReplay ? 62 : 12)
                    .padding(.top, 4)
                    .fixedSize(horizontal: false, vertical: true)
                    .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                GuideScene(step: step, beat: beat, isHigh: isHigh, dock: lift + GuideButton.height + 4)
                    .padding(.horizontal, 10)
                    .padding(.bottom, 10)
                    // 둥근 화면의 모서리를 따라 포스터의 아래 모서리도 둥글다.
                    .clipShape(.rect(cornerRadii: inset > 0 ? .init(bottomLeading: 62, bottomTrailing: 62) : .init(), style: .continuous))
                    .ignoresSafeArea(edges: .bottom)
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .overlay(alignment: .bottom) {
                GuideButton(title: isLast ? isReplay ? tr("닫기") : tr("시작하기") : tr("다음"), isLast: isLast) { if isLast { onDone() } else { move(1) } }
                    .padding(.bottom, lift - inset)
            }
        }
        .overlay(alignment: .topLeading) { if isReplay { VibeBackButton(back: VibeBack(symbol: "xmark", label: tr("닫기")), action: onDone) } }
        .background { Ground(tone: step.tone, seconds: Self.turn).ignoresSafeArea() }
        .environment(\.vibe, step.tone)
        .tint(step.tone.ink)
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
        // 단추 말고 옆으로 밀어도 넘어간다.
        .simultaneousGesture(DragGesture(minimumDistance: 24).onEnded { value in
            guard abs(value.translation.width) > 60, abs(value.translation.width) > abs(value.translation.height) * 1.6 else { return }
            move(value.translation.width < 0 ? 1 : -1)
        })
        .accessibilityAction(.escape) { if step != .team { move(-1) } else if isReplay { onDone() } }
        .task(id: step) { await play() }
    }

    private func move(_ by: Int) {
        guard let next = Step(rawValue: step.rawValue + by) else { return }
        Haptic.light()
        withAnimation(calm ? .easeInOut(duration: 0.3) : .timingCurve(0.45, 0, 0.15, 1, duration: Self.turn)) {
            // 앞으로 가면 처음부터 하나씩, 뒤로 가면 다 끝난 모습으로 돌아간다.
            (step, beat, isHigh) = (next, by > 0 && !calm ? 0 : next.waits.count, nil)
        }
        AccessibilityNotification.ScreenChanged().post()
    }

    /// 앞 것이 자리를 잡은 다음에 하나씩. 한꺼번에 움직이면 어수선하다.
    private func play() async {
        let step = step
        if calm { beat = step.waits.count; return }
        while beat < step.waits.count {
            guard (try? await Task.sleep(for: .seconds(step.waits[beat]))) != nil else { return }
            // 한 팀이 될 때와 약속이 성사될 때 울리고, 다른 팀이 들어올 때는 가볍게만 울린다.
            if step != .meet, beat == step.waits.count - 1 { Haptic.success() } else if step == .plan, beat == 3 { Haptic.light() }
            withAnimation(.timingCurve(0.45, 0, 0.15, 1, duration: 1)) { beat += 1 }
        }
        while (try? await Task.sleep(for: .seconds(isHigh == nil ? 1.5 : 2.9))) != nil {
            withAnimation(.timingCurve(0.45, 0, 0.35, 1, duration: 2.8)) { isHigh = !(isHigh ?? false) }
        }
    }

    private var title: String {
        switch step {
        case .team: tr("친구랑 둘이 한 팀이에요")
        case .plan: tr("약속을 올리고 다른 팀을 만나요")
        case .meet: tr("약속을 지키려고 맡기는 돈이에요")
        }
    }

    private var caption: String {
        switch step {
        case .team: tr("친구가 초대를 수락하면 시작돼요.")
        // 벌어지는 일을 한 줄로 따라 읽어 준다. 칸 안에는 작은 글을 두지 않는다.
        case .plan: beat < 4 ? tr("친구와 잡은 약속을 올려요.") : beat == 4 ? tr("마음에 든 팀이 신청해요.") : tr("네 명이 다 좋다고 하면 약속이 성사돼요.")
        case .meet: tr("네 명이 다 좋다고 하고 10,000원씩 맡기면 확정돼요.")
        }
    }
}

/// 포스터 위에 떠 있는 유리 단추. 글자만큼만 넓고, 뒤의 칸이 비친다. 마지막 장에서만 밝게 찬다.
private struct GuideButton: View {
    static let height: CGFloat = 56
    let title: String
    let isLast: Bool
    let action: () -> Void
    @Environment(\.vibe) private var vibe

    var body: some View {
        let tone = vibe ?? .blue
        Button(action: action) {
            Text(title)
                .font(.headline)
                .foregroundStyle(isLast ? tone.deep : .white)
                .lineLimit(1)
                .id(title)
                .transition(.blurReplace)
                .padding(.horizontal, 30)
                .frame(minWidth: isLast ? 178 : 148, minHeight: Self.height)
                .contentShape(Capsule())
                .modifier(Pane(fill: isLast ? tone.ink : .black.opacity(0.32)))
        }
        .buttonStyle(TapStyle(hasHaptic: false, bounce: 0))
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }

    private struct Pane: ViewModifier {
        let fill: Color
        func body(content: Content) -> some View {
            if #available(iOS 26.0, *) {
                content.glassEffect(.clear.tint(fill).interactive(), in: .capsule)
            } else {
                content.background(fill, in: Capsule())
            }
        }
    }
}

/// 안내의 포스터. 모든 줄이 늘 여기 있고, 장마다 어느 줄이 얼마나 열려 있는지만 다르다. 접힌 줄은 높이 없이 경계에 놓인다.
private struct GuideScene: View {
    let step: GuideView.Step
    let beat: Int
    let isHigh: Bool?
    /// 떠 있는 단추가 덮는 높이. 맨 아래에 온 색 칸만 그 밑까지 이어진다.
    let dock: CGFloat
    /// 셋째 장에서 돌려받는 때를 적은 줄들의 높이. 글자 크기에 따라 달라서 재서 쓴다.
    @State private var lineHeights: [CGFloat] = [56, 56, 56]

    private static let gap: CGFloat = 8

    /// 위에서부터 놓인 줄들. 팀의 칸은 첫 장부터 끝까지 맨 아래에 있고, 약속은 그 위에서, 돈 이야기는 약속의 한가운데에서 벌어지며 열린다.
    private enum Row: Int, CaseIterable { case steps, deal, day, hour, won, name, rules, place, ours }

    private struct Look {
        /// 줄의 높이 비율. 없는 줄은 접혀 있다.
        var rows: [Row: CGFloat]
        /// 우리 칸에서 내가 차지하는 너비
        var mine: CGFloat = 0.5
        /// 나와 친구가 한 칸으로 붙었는지
        var isTeam = true
        /// 친구 셋의 자리가 나눠 갖는 높이
        var friends: [CGFloat] = [0, 1, 0]
        /// 팀의 줄에서 우리 칸이 차지하는 너비. 1이면 다른 팀은 아직 없다.
        var pair: CGFloat = 1
        /// 두 팀이 한 칸으로 붙었는지
        var isDeal = false
        /// "6시"가 줄에서 차지하는 너비. 1이면 혼자 다 쓴다.
        var hour: CGFloat = 1
        /// 돌려받는 때를 몇 줄까지 적었는지
        var rules = 0
    }

    private var look: Look {
        let sway: CGFloat = isHigh.map { $0 ? 1 : -1 } ?? 0
        switch step {
        case .team:
            switch beat {
            case 0: return Look(rows: [.steps: 0.28, .ours: 0.72], mine: 0.52, isTeam: false, friends: [1, 1, 1])
            case 1: return Look(rows: [.steps: 0.28, .ours: 0.72], mine: 0.4, isTeam: false, friends: [0.62, 1.76, 0.62])
            default: return Look(rows: [.steps: 0.32 + 0.04 * sway, .ours: 0.68 - 0.04 * sway], mine: 0.5 + 0.04 * sway)
            }
        case .plan:
            switch beat {
            case 0: return Look(rows: [.day: 0.64, .ours: 0.36])
            case 1: return Look(rows: [.day: 0.36, .hour: 0.36, .ours: 0.28])
            case 2: return Look(rows: [.day: 0.36, .hour: 0.36, .ours: 0.28], hour: 0.5)
            case 3: return Look(rows: [.day: 0.26, .hour: 0.26, .place: 0.24, .ours: 0.24], hour: 0.5)
            case 4: return Look(rows: [.day: 0.24, .hour: 0.24, .place: 0.2, .ours: 0.32], pair: 0.5, hour: 0.5)
            default: return Look(rows: [.deal: 0.24 + 0.02 * sway, .day: 0.17, .hour: 0.17, .place: 0.15, .ours: 0.27 - 0.02 * sway], pair: 0.5 + 0.03 * sway, isDeal: true, hour: 0.5)
            }
        case .meet:
            return beat == 0 ? Look(rows: [.won: 0.54, .name: 0.46]) : Look(rows: [.won: 0.52 + 0.05 * sway, .name: 0.48 - 0.05 * sway, .rules: 1], rules: min(beat, 3))
        }
    }

    var body: some View {
        GeometryReader { proxy in
            let look = look, lines = lines(look, in: proxy.size)
            let hours = split(lines[.hour]!, look.hour < 1 && when.count > 1 ? share(when[1], doing) + look.hour - 0.5 : look.hour, gap: 22)
            ZStack(alignment: .topLeading) {
                Group {
                    ours(in: lines[.ours]!, look: look)
                    // 앞 낱말이 왼쪽으로 눌려 나가고 다음 낱말이 오른쪽에서 늘어나며 들어온다.
                    ForEach(Array(steps.enumerated()), id: \.offset) { index, text in
                        word(text, in: turned(lines[.steps]!, by: index - beat), isOn: step == .team && index == beat, leaves: step == .team ? 0.6 : 0.22)
                    }
                    word(bigLabel("약속성사"), in: lines[.deal]!, isOn: step == .plan && beat > 4)
                    word(when[0], in: lines[.day]!, isOn: step == .plan)
                    if when.count > 1 { word(when[1], in: hours.0, isOn: step == .plan && beat > 0) }
                    word(doing, in: when.count > 1 ? hours.1 : lines[.hour]!, isOn: step == .plan && beat > (when.count > 1 ? 1 : 0))
                    word(place, in: lines[.place]!, isOn: step == .plan && beat > 2)
                    Amount(text: bigLabel("10,000원")).modifier(Word(spot: lines[.won]!, isOn: step == .meet))
                    word(bigLabel("노쇼방지금"), in: lines[.name]!, isOn: step == .meet)
                }
                .accessibilityHidden(true)
                rules(in: lines[.rules]!, shown: look.rules)
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .topLeading)
        }
        .rise(0.1, distance: 60)
        .task { await Glyph.prepare(steps + when + [doing, place, bigLabel("10,000원"), bigLabel("노쇼방지금"), bigLabel("나"), bigLabel("친구 한 명"), bigLabel("부른 친구"), bigLabel("좋아!"), bigLabel("다른팀"), bigLabel("약속성사")]) }
    }

    // MARK: 자리

    /// 줄마다의 자리. 돌려받는 때를 적은 칸은 글만큼 쓰고, 나머지가 남은 높이를 비율대로 나눈다.
    private func lines(_ look: Look, in size: CGSize) -> [Row: CGRect] {
        let shown = Row.allCases.filter { look.rows[$0] != nil }, last = shown.last
        let panel = look.rules > 0 ? lineHeights.prefix(look.rules).reduce(Self.inset * 2, +) : 0
        let sum = shown.reduce(0) { $0 + ($1 == .rules ? 0 : look.rows[$1]!) }
        let room = max(0, size.height - dock - Self.gap * CGFloat(shown.count - 1) - panel)
        var y: CGFloat = 0, spots: [Row: CGRect] = [:]
        for row in Row.allCases {
            guard let part = look.rows[row] else {
                spots[row] = CGRect(x: 0, y: min(size.height, max(0, y - Self.gap / 2)), width: size.width, height: 0)
                continue
            }
            let height = row == .rules ? panel : room * part / sum + (row == last && row == .ours ? dock : 0)
            spots[row] = CGRect(x: 0, y: y, width: size.width, height: height)
            y += height + Self.gap
        }
        return spots
    }

    /// 한 줄에서 앞 낱말이 차지하는 너비. 한쪽이 너무 눌리지 않게 한다.
    private func share(_ first: String, _ second: String) -> CGFloat {
        func wide(_ word: String) -> CGFloat { word.reduce(0) { $0 + Glyph.width(String($1)) } }
        return min(0.66, max(0.34, wide(first) / max(0.1, wide(first) + wide(second))))
    }

    /// 한 줄을 두 칸으로 나눈다. 1이면 왼쪽 칸이 다 쓰고, 오른쪽 칸은 오른쪽 끝에 너비 없이 놓인다.
    /// 글자끼리는 낱말로 읽히게 더 벌린다.
    private func split(_ row: CGRect, _ share: CGFloat, gap: CGFloat = Self.gap) -> (CGRect, CGRect) {
        guard share < 1 else { return (row, CGRect(x: row.maxX, y: row.minY, width: 0, height: row.height)) }
        let left = (row.width - gap) * share, right = row.width - gap - left
        return (CGRect(x: row.minX, y: row.minY, width: left, height: row.height), CGRect(x: row.maxX - right, y: row.minY, width: right, height: row.height))
    }

    /// 지나간 낱말은 왼쪽 끝에, 아직 오지 않은 낱말은 오른쪽 끝에 너비 없이 놓인다.
    private func turned(_ row: CGRect, by steps: Int) -> CGRect {
        steps == 0 ? row : CGRect(x: steps < 0 ? row.minX : row.maxX - 8, y: row.minY, width: 0, height: row.height)
    }

    // MARK: 칸

    private func word(_ text: String, in spot: CGRect, isOn: Bool, leaves: Double = 0.22) -> some View {
        Letters(word: text, axis: .horizontal, gap: 6, isStill: true).modifier(Word(spot: spot, isOn: isOn, leaves: leaves))
    }

    private struct Word: ViewModifier {
        let spot: CGRect
        let isOn: Bool
        /// 사라지는 데 걸리는 시간. 다음 글자가 바로 옆에서 밀고 들어올 때는 길게 해서 줄이 비어 보이지 않게 한다.
        var leaves = 0.22
        func body(content: Content) -> some View {
            content
                // 옅어지는 것만 따로 빠르게 한다. 크기까지 함께 걸면 글자가 제 칸보다 먼저 커져서 옆 글자를 덮는다.
                .animation(isOn ? .easeInOut(duration: 0.5) : .easeIn(duration: leaves)) { $0.opacity(isOn ? 1 : 0) }
                .frame(width: max(8, spot.width), height: max(8, spot.height))
                .offset(x: spot.minX, y: spot.minY)
        }
    }

    /// 칸을 채운 금액. 쉼표까지 늘이면 빗금으로 읽혀서, 쉼표만 제 크기로 아래에 둔다.
    private struct Amount: View {
        let text: String
        @Environment(\.vibe) private var vibe
        var body: some View {
            GeometryReader { proxy in
                let cells = text.map(String.init)
                let frames = Letters.frames(count: cells.count, weights: cells.map { $0 == "," ? 0.3 : Glyph.width($0) }, axis: .horizontal, size: proxy.size, gap: 6)
                ZStack(alignment: .topLeading) {
                    ForEach(cells.indices, id: \.self) { i in
                        let isComma = cells[i] == ",", tall = isComma ? min(frames[i].height * 0.3, frames[i].width * 1.9) : frames[i].height
                        BigLetter(text: cells[i], fills: true)
                            .frame(width: frames[i].width, height: tall)
                            .offset(x: frames[i].minX, y: frames[i].height - tall)
                    }
                }
            }
            .foregroundStyle(vibe?.ink ?? .primary)
        }
    }

    /// 맨 아래의 팀 칸. 첫 장: 친구 셋에게 물으면 좋다고 한 친구의 자리가 커지고, 나와의 틈이 닫히며 한 칸이 된다.
    /// 둘째 장: 그 칸이 왼쪽으로 자리를 내주면 다른 팀이 오른쪽에서 들어오고, 네 명이 좋다고 하면 두 팀의 틈이 닫힌다.
    @ViewBuilder private func ours(in row: CGRect, look: Look) -> some View {
        let isAlone = step == .team
        // 붙은 뒤에는 사이로 바탕이 새어 보이지 않게 아주 조금 겹친다.
        let (us, them) = split(row, look.pair, gap: look.isDeal ? -1 : Self.gap), joint: CGFloat = look.isDeal ? 0 : Self.corner
        let (me, side) = split(us, look.mine, gap: look.isTeam ? -1 : Self.gap), inner: CGFloat = look.isTeam ? 0 : Self.corner
        let seats = seats(in: side, parts: look.friends, covered: isAlone ? dock : 0)
        tile(bigLabel("나"), fill: Self.us.ink, ink: Self.us.flipped, isOn: isAlone, covered: isAlone ? dock : 0)
            .modifier(Spot(rect: me, left: Self.corner, right: inner))
        ForEach(seats.indices, id: \.self) { index in
            friend(index, covered: isAlone && seats[index].maxY >= row.maxY - 1 ? dock : 0)
                .modifier(Spot(rect: seats[index], left: inner, right: joint))
        }
        team(bigLabel("우리팀"), in: us, isOn: step == .plan).environment(\.vibe, Self.us.flipped)
        // 다른 팀은 신청했을 때는 아직 흐리고, 약속이 성사되면 밝아진다.
        (look.isDeal ? Self.them.ink : Self.them.well)
            .modifier(Spot(rect: them, left: joint, right: Self.corner))
        team(bigLabel("다른팀"), in: them, isOn: step == .plan && beat > 3).environment(\.vibe, look.isDeal ? Self.them.flipped : Self.them)
    }

    /// 칸 안에서 단추가 덮지 않는 쪽에 선 팀의 이름
    private func team(_ name: String, in rect: CGRect, isOn: Bool) -> some View {
        let room = max(0, rect.height - dock)
        return word(name, in: CGRect(x: rect.minX + min(18, rect.width / 2), y: rect.minY + min(20, room / 2), width: max(0, rect.width - 36), height: max(0, room - 26)), isOn: isOn)
    }

    /// 친구 셋의 자리. 맨 아래 자리만 단추 밑까지 이어진다.
    private func seats(in rect: CGRect, parts: [CGFloat], covered: CGFloat) -> [CGRect] {
        let isOne = parts.filter { $0 > 0 }.count < 2, gap = isOne ? 0 : Self.gap
        let room = max(0, rect.height - covered - gap * 2), sum = parts.reduce(0, +), last = parts.lastIndex { $0 > 0 }
        var y = rect.minY
        return parts.indices.map { index in
            let height = room * parts[index] / sum + (index == last ? covered : 0)
            defer { y += height + gap }
            return CGRect(x: rect.minX, y: min(y, rect.maxY), width: rect.width, height: height)
        }
    }

    /// 친구 한 자리. 처음에는 셋 다 흐리고, 가운데 친구가 "좋아!"라고 답하며 밝아졌다가 내 옆의 "친구"가 된다.
    private func friend(_ index: Int, covered: CGFloat) -> some View {
        let isAlone = step == .team, isIn = index == 1 && (!isAlone || beat > 0), isMate = isIn && beat > 1
        func line(_ text: String, _ ink: Tone, isDim: Bool, isOn: Bool) -> some View {
            Letters(word: text, axis: .horizontal, isClear: isDim ? Array(repeating: false, count: text.count) : [], isStill: true)
                .environment(\.vibe, ink)
                .frame(maxHeight: 130)
                .padding(20)
                .padding(.bottom, max(0, covered - 8))
                .animation(.easeInOut(duration: isOn ? 0.5 : 0.22)) { $0.opacity(isOn ? 1 : 0) }
        }
        return tile(bigLabel("친구 한 명"), fill: isIn ? Self.us.ink : Self.us.well, ink: Self.us.flipped, isOn: isAlone && isMate, covered: covered)
            .overlay {
                line(bigLabel("부른 친구"), Self.us, isDim: true, isOn: isAlone && !isIn && beat < 2)
                line(bigLabel("좋아!"), Self.us.flipped, isDim: false, isOn: isAlone && isIn && beat == 1)
            }
    }

    /// 사람이 선 칸. 네모난 글자와 세 글자까지의 로마자는 위아래로 쌓아 칸을 채우고, 나머지는 옆으로 선다.
    private func tile(_ text: String, fill: Color, ink: Tone, isOn: Bool, covered: CGFloat) -> some View {
        let isTall = BlockWord.isSquare(text) || text.count <= 3 && text.unicodeScalars.allSatisfy { $0.value < 0x250 || (0x1E00...0x1EFF).contains($0.value) }
        return Color.clear
            .overlay {
                Letters(word: text, axis: isTall ? .vertical : .horizontal, gap: isTall ? 20 : 7, isStill: true)
                    .environment(\.vibe, ink)
                    .frame(maxHeight: isTall ? .infinity : 150)
                    .padding(22)
                    .padding(.bottom, max(0, covered - 8))
                    .animation(.easeInOut(duration: isOn ? 0.5 : 0.22)) { $0.opacity(isOn ? 1 : 0) }
            }
            .background(fill)
    }

    private static let corner: CGFloat = 30
    /// 우리 팀은 첫 장의 분홍을, 다른 팀은 둘째 장의 글자와 같은 노랑을 지닌다. 한 장에 세 가지 색을 넘기지 않는다.
    private static let us = Tone.red, them = Tone.blue

    /// 너비나 높이 없이 접히면 사라지는 둥근 칸
    private struct Spot: ViewModifier {
        let rect: CGRect
        var left = GuideScene.corner, right = GuideScene.corner
        func body(content: Content) -> some View {
            let isHere = rect.width > 1 && rect.height > 1
            content
                .frame(width: max(1, rect.width), height: max(1, rect.height))
                .clipShape(UnevenRoundedRectangle(topLeadingRadius: left, bottomLeadingRadius: left, bottomTrailingRadius: right, topTrailingRadius: right, style: .continuous))
                // 접힐 때는 다 눌린 다음에 사라진다. 먼저 사라지면 화면이 잠깐 빈다.
                .animation(.easeInOut(duration: 0.3).delay(isHere ? 0 : 0.4)) { $0.opacity(isHere ? 1 : 0) }
                .offset(x: rect.minX, y: rect.minY)
        }
    }

    // MARK: 방지금

    private static let inset: CGFloat = 8
    private static var refunds: [(when: String, what: String, isBack: Bool)] {
        [(tr("약속에 나가면"), tr("모두 돌려받아요"), true),
         (tr("6시간 전까지 취소하면"), tr("모두 돌려받아요"), true),
         (tr("늦게 취소하거나 안 나가면"), tr("못 돌려받을 수 있어요"), false)]
    }

    /// 언제 돌려받고 언제 못 돌려받는지. 한 칸이 한 줄씩 늘어난다. 한 줄이라도 나란히 못 서면 모두 위아래로 적는다.
    private func rules(in spot: CGRect, shown: Int) -> some View {
        ViewThatFits(in: .horizontal) {
            table(isWide: true, shown: shown)
            table(isWide: false, shown: shown)
        }
        .padding(.vertical, Self.inset)
        .frame(width: spot.width)
        .frame(height: max(1, spot.height), alignment: .top)
        .background(step.tone.well)
        .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
        .animation(.easeInOut(duration: 0.3)) { $0.opacity(shown > 0 ? 1 : 0) }
        .offset(y: spot.minY)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .accessibilityHidden(step != .meet)
    }
    private func table(isWide: Bool, shown: Int) -> some View {
        VStack(spacing: 0) {
            ForEach(Self.refunds.indices, id: \.self) { index in
                let rule = Self.refunds[index]
                Group {
                    if isWide {
                        HStack(spacing: 12) { situation(rule.when); Spacer(minLength: 0); outcome(rule.what, isBack: rule.isBack) }.lineLimit(1)
                    } else {
                        VStack(alignment: .leading, spacing: 2) { situation(rule.when); outcome(rule.what, isBack: rule.isBack) }
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 8)
                .frame(minHeight: 56)
                .accessibilityElement(children: .combine)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { lineHeights[index] = $0 }
                .animation(.easeInOut(duration: 0.45).delay(index < shown ? 0.35 : 0)) { $0.opacity(index < shown ? 1 : 0) }
            }
        }
    }
    private func situation(_ text: String) -> some View { Text(text).font(.callout.weight(.medium)) }
    private func outcome(_ text: String, isBack: Bool) -> some View {
        Text(text).font(.headline).foregroundStyle(isBack ? step.tone.ink : .white)
    }

    // MARK: 낱말

    private var steps: [String] { [bigLabel("초대"), bigLabel("수락"), bigLabel("우리팀")] }
    /// 다음 토요일 오후 6시
    private static let day = Calendar.current.nextDate(after: .now, matching: DateComponents(hour: 18, minute: 0, weekday: 7), matchingPolicy: .nextTime) ?? .now
    private var when: [String] {
        let word = Self.day.bigWhen, rows = CollageFacts.rows(word)
        return rows.isEmpty ? [word] : rows
    }
    private var doing: String { MeetActivity.meal.bigWord }
    /// 로마자 이름의 붙임표는 늘이면 막대로 읽혀서 앞부분만 쓴다.
    private var place: String { Districts.shown("성동구").split(separator: "-").first.map { String($0).uppercased() } ?? "" }
}
