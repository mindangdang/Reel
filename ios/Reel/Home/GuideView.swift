import SwiftUI

/// 가입을 마친 사람에게 Reel의 기능과 규칙을 한 번 훑어 주는 안내 (2026-12-31 사용자: "전체적으로 한번 싹 기능이나 룰 설명해주는 튜토리얼 만들어줘 가입 마무리하고 나면").
/// 한 장에 한 가지만 말한다: 팀 → 약속 → 날짜 맡기기 → 신청 → 네 명의 동의 → 10,000원 → 만남. 실제 화면에 나오는 큰 글자와 칸이 그 일을 눈앞에서 해 보인다.
/// 언제든 건너뛸 수 있고, "내 정보"의 "사용법 다시 보기"로 다시 연다. 규칙이 바뀌면 여기 글도 함께 고칠 것.
struct GuideView: View {
    /// 내 정보에서 다시 연 것인지. 그때는 첫 장에서 닫을 수 있고 마지막 단추가 "닫기"다.
    var isReplay = false
    let onDone: () -> Void
    @State private var step: Step

    enum Step: Int, CaseIterable {
        case team, plan, ask, apply, agree, deposit, meet

        /// 이웃한 장끼리 가까운 색이다. 앞은 가입의 마지막 화면(빨강), 뒤는 메인이다.
        var tone: Tone {
            switch self {
            case .team: .red
            case .plan: .orange
            case .ask: .cocoa
            case .apply: .forest
            case .agree: .green
            case .deposit: .teal
            case .meet: .blue
            }
        }
    }

    init(isReplay: Bool = false, first: Step = .team, onDone: @escaping () -> Void) {
        self.isReplay = isReplay
        self.onDone = onDone
        _step = State(initialValue: first)
    }

    var body: some View {
        VibeStage(id: "guide-\(step)", tone: step.tone, depth: step.rawValue, onBack: { move(-1) }) {
            switch step {
            case .team:
                page(tr("친구랑 둘이 한 팀이에요"), tr("초대한 친구가 수락하면 한 팀이 돼요.\n팀은 네 개까지 만들 수 있어요.")) { TeamScene() }
            case .plan:
                page(tr("같이 놀 시간만 올려요"), tr("친구와 이미 잡은 약속이면 돼요.\n둘 다 확인하면 다른 팀에게 보여요.")) { PlanScene() }
            case .ask:
                page(tr("날짜를 맡길 수도 있어요"), tr("날짜는 초대한 사람이 정해요.\n의견 물어보기를 누르면 친구가 골라요.")) { AskScene() }
            case .apply:
                page(tr("마음에 드는 팀에 신청해요"), tr("시간과 동네가 맞는 팀만 보여요.\n한 번에 \(TeamApplication.limit)팀까지 신청할 수 있어요.")) { ApplyScene() }
            case .agree:
                AgreePage(progress: progress, skip: skip) { move(1) }
            case .deposit:
                page(tr("한 사람에 10,000원씩 맡겨요"), tr("네 명이 모두 맡기면 약속이 확정돼요.\n취소하면 때와 까닭에 따라 환불이 정해져요.")) { DepositScene() }
            case .meet:
                page(tr("채팅하고, 만나고, 또 만나요"), tr("뭐 할지는 채팅에서 정해요. 도착하면 알리고,\n마음이 맞으면 또 만나요.")) { MeetScene() }
            }
        }
        // 넘기는 단추 말고 옆으로 밀어도 넘어간다.
        .simultaneousGesture(DragGesture(minimumDistance: 24).onEnded { value in
            guard abs(value.translation.width) > 60, abs(value.translation.width) > abs(value.translation.height) * 1.6, value.startLocation.x > 24 else { return }
            move(value.translation.width < 0 ? 1 : -1)
        })
    }

    private var progress: CGFloat { CGFloat(step.rawValue + 1) / CGFloat(Step.allCases.count) }
    private var skip: VibeButton? { step == .meet ? nil : VibeButton(title: tr("건너뛰기"), action: onDone) }

    private func page<Scene: View>(_ title: String, _ caption: String, @ViewBuilder scene: () -> Scene) -> some View {
        VibePage(title: title, caption: caption,
                 primary: step == .meet ? VibeButton(title: isReplay ? tr("닫기") : tr("시작하기"), action: onDone) : VibeButton(title: tr("다음")) { move(1) },
                 secondary: skip, progress: progress,
                 back: step == .team ? isReplay ? VibeBack(symbol: "xmark", label: tr("닫기"), action: onDone) : VibeBack(isHidden: true) : VibeBack()) {
            scene().frame(minHeight: 330, maxHeight: .infinity)
        }
    }

    private func move(_ by: Int) {
        guard let next = Step(rawValue: step.rawValue + by) else { return }
        Haptic.light()
        step = next
    }
}

// MARK: - 장면들

/// 잠깐 기다렸다가 다음 모습으로 바꾼다. 동작 줄이기를 켠 사람에게는 기다리지 않고 끝 모습을 보여 준다.
@MainActor
private func after(_ seconds: Double, calm: Bool, _ change: () -> Void) async {
    guard !calm else { return change() }
    guard (try? await Task.sleep(for: .seconds(seconds))) != nil else { return }
    withAnimation(.smooth(duration: 0.8), change)
}

/// "너랑나"가 "우리팀"이 된다.
private struct TeamScene: View {
    @Environment(\.accessibilityReduceMotion) private var calm
    @State private var isTeam = false

    var body: some View {
        VStack(spacing: VibePageMetrics.gap) {
            Letters(word: poster("너랑나"), axis: .horizontal, isClear: isTeam ? Array(repeating: false, count: 20) : [])
            Letters(word: poster("우리팀"), axis: .horizontal, isClear: isTeam ? [] : Array(repeating: false, count: 20), from: 0.8)
                .frame(maxHeight: isTeam ? .infinity : 150)
        }
        .frame(maxHeight: 520)
        .accessibilityHidden(true)
        .task { await after(1.6, calm: calm) { isTeam = true } }
    }
}

/// 날을 하나 누르면 만나는 때가 큰 글자로 선다. 직접 눌러 볼 수 있다.
private struct PlanScene: View {
    @Environment(\.accessibilityReduceMotion) private var calm
    @State private var day: Date?

    var body: some View {
        let plan = TeamPlan(day: day)
        VStack(spacing: 14) {
            Letters(word: day == nil ? poster("언제") : plan.bigWhen, axis: .horizontal, isClear: day == nil ? Array(repeating: false, count: 20) : [], isLive: true)
                .frame(minHeight: 110, maxHeight: 240)
            DayGrid(open: Set(TeamPlan.choices().dropFirst()), picked: Set([day].compactMap(\.self))) { picked in
                Haptic.select()
                withAnimation(.smooth(duration: 0.5)) { day = picked }
            }
        }
        .task { await after(1.5, calm: calm) { if day == nil { day = TeamPlan.choices().dropFirst().first(where: Calendar.current.isDateInWeekend) } } }
    }
}

/// 하루만 켜져 있던 달력이 모두 켜진다: 날은 친구가 고른다.
private struct AskScene: View {
    @Environment(\.accessibilityReduceMotion) private var calm
    @State private var days: Set<Date> = Set(TeamPlan.choices().dropFirst().first(where: Calendar.current.isDateInWeekend).map { [$0] } ?? [])

    var body: some View {
        let all = Set(TeamPlan.choices().dropFirst()), isAsking = days.count > 1
        VStack(spacing: 14) {
            Letters(word: isAsking ? poster("골라줘요") : TeamPlan(day: days.first).bigWhen, axis: .horizontal, isLive: true)
                .frame(minHeight: 110, maxHeight: 240)
            DayGrid(open: all, picked: days) { _ in turn(all) }
            VibePill(button: VibeButton(title: isAsking ? tr("내가 정하기") : tr("의견 물어보기")) { turn(all) }, isStrong: false)
                .fixedSize()
                .padding(.top, 4)
                .rise(0.8)
        }
        .task { await after(1.9, calm: calm) { if days.count == 1 { days = all } } }
    }

    private func turn(_ all: Set<Date>) {
        Haptic.select()
        withAnimation(.smooth(duration: 0.6)) {
            days = days.count > 1 ? Set(all.sorted().first(where: Calendar.current.isDateInWeekend).map { [$0] } ?? []) : all
        }
    }
}

/// 다른 팀들이 위로 넘어가다가, 마음에 드는 팀에서 멈춰 신청한다.
private struct ApplyScene: View {
    @Environment(\.accessibilityReduceMotion) private var calm
    @Environment(\.vibe) private var vibe
    @State private var place = 0
    @State private var isSent = false
    private let plays: [MeetActivity] = [.running, .exhibition, .boardgame]

    var body: some View {
        GeometryReader { proxy in
            let tone = vibe ?? .forest, height = proxy.size.height * 0.72, gap = VibePageMetrics.gap
            VStack(spacing: gap) {
                ForEach(Array(plays.enumerated()), id: \.element) { index, play in
                    let isOn = isSent && index == plays.count - 1
                    VibeTile(fill: isOn ? tone.ink : nil) {
                        VStack(spacing: 18) {
                            FitWord(word: play.bigWord, limit: 10, widest: 150).environment(\.vibe, isOn ? tone.flipped : tone).frame(maxHeight: 170)
                            Text(isOn ? tr("신청했어요") : tr("신청하기"))
                                .font(.headline)
                                .contentTransition(.opacity)
                                .foregroundStyle(isOn ? tone.ink : .white)
                                .padding(.horizontal, 24)
                                .frame(minHeight: 46)
                                .background(isOn ? tone.deep : tone.plate, in: Capsule())
                        }
                        .padding(24)
                    }
                    .frame(height: height)
                    .opacity(index == place ? 1 : 0.5)
                }
            }
            .offset(y: (proxy.size.height - height) / 2 - CGFloat(place) * (height + gap))
        }
        .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.09), .init(color: .black, location: 0.91), .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
        .rise(0.3, distance: 92)
        .accessibilityHidden(true)
        .task {
            guard !calm else { (place, isSent) = (plays.count - 1, true); return }
            for next in 1..<plays.count {
                guard (try? await Task.sleep(for: .seconds(next == 1 ? 1.5 : 1.2))) != nil else { return }
                withAnimation(.smooth(duration: 0.9)) { place = next }
            }
            await after(1.3, calm: false) { isSent = true }
        }
    }
}

/// 네 칸이 하나씩 "좋아"로 켜진다. 마지막 한 칸은 나라서, 내가 눌러야 다 켜진다.
private struct AgreePage: View {
    let progress: CGFloat
    let skip: VibeButton?
    let onNext: () -> Void
    @Environment(\.accessibilityReduceMotion) private var calm
    @Environment(\.vibe) private var vibe
    @State private var count = 0
    @State private var didAgree = false

    var body: some View {
        VibePage(title: tr("네 명이 다 좋다고 해야 만나요"), caption: tr("24시간 안에 네 명이 각자 답해요.\n한 명이라도 거절하면 이어지지 않아요."),
                 primary: VibeButton(title: didAgree ? tr("네 명이 모두 동의했어요") : tr("나도 좋아요"), action: agree), secondary: didAgree ? nil : skip, progress: progress) {
            VStack(spacing: VibePageMetrics.gap) {
                HStack(spacing: VibePageMetrics.gap) { seat(tr("친구 (사람)"), isOn: count > 0); seat(tr("나 (사람)"), isOn: didAgree) }
                HStack(spacing: VibePageMetrics.gap) { seat(tr("상대 팀"), isOn: count > 1); seat(tr("상대 팀"), isOn: count > 2) }
            }
            .frame(minHeight: 330, maxHeight: 520)
            .frame(maxHeight: .infinity)
            .rise(0.3, distance: 92)
            .accessibilityHidden(true)
        }
        .task {
            for _ in 0..<3 { await after(0.85, calm: calm) { count += 1 } }
        }
    }

    private func agree() {
        guard !didAgree else { return }
        Haptic.success()
        withAnimation(.smooth(duration: 0.6)) { (count, didAgree) = (3, true) }
        Task {
            guard (try? await Task.sleep(for: .seconds(1.5))) != nil else { return }
            onNext()
        }
    }

    private func seat(_ name: String, isOn: Bool) -> some View {
        let tone = vibe ?? .green
        return VibeTile(fill: isOn ? tone.ink : nil) {
            ZStack {
                Text(name).font(.title3.weight(.bold)).multilineTextAlignment(.center).minimumScaleFactor(0.6).opacity(isOn ? 0 : 1)
                if isOn {
                    Letters(word: poster("좋아"), axis: .horizontal, gap: 5, isLive: true).environment(\.vibe, tone.flipped).frame(maxHeight: 120)
                }
            }
            .padding(20)
        }
    }
}

/// 맡긴 돈이 만난 뒤 돌아온다: 밝은 칸이 "맡겨요"에서 "돌려받아요"로 옮겨 간다.
private struct DepositScene: View {
    @Environment(\.accessibilityReduceMotion) private var calm
    @Environment(\.vibe) private var vibe
    @State private var isBack = false

    var body: some View {
        VStack(spacing: VibePageMetrics.gap) {
            tile(bigLabel("맡겨요"), tr("네 명이 동의하면 10,000원"), isOn: !isBack)
            tile(bigLabel("돌려받아요"), tr("참석하면 환불 절차가 진행돼요"), isOn: isBack)
        }
        .frame(maxHeight: 520)
        .rise(0.3, distance: 92)
        .accessibilityHidden(true)
        .task { await after(1.9, calm: calm) { isBack = true } }
    }

    private func tile(_ word: String, _ text: String, isOn: Bool) -> some View {
        let tone = vibe ?? .teal
        return VibeTile(fill: isOn ? tone.ink : nil) {
            VStack(alignment: .leading, spacing: 14) {
                Text(text).font(.headline).foregroundStyle(isOn ? tone.deep : .white).lineLimit(2).minimumScaleFactor(0.7).dynamicTypeSize(...DynamicTypeSize.xLarge)
                Letters(word: word, axis: .horizontal, isClear: isOn ? [] : Array(repeating: false, count: 20), gap: 5, isStill: true)
                    .environment(\.vibe, isOn ? tone.flipped : tone)
                    .frame(maxWidth: CGFloat(word.count) * 96, maxHeight: 120)
            }
            .padding(22)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// 채팅, 만남, 또 만남이 차례로 선다.
private struct MeetScene: View {
    var body: some View {
        VStack(spacing: 14) {
            Letters(word: poster("채팅"), axis: .horizontal)
            Letters(word: poster("만남"), axis: .horizontal, from: 1.4)
            Letters(word: poster("또만나요"), axis: .horizontal, from: 2.6)
        }
        .frame(maxHeight: 520)
        .accessibilityHidden(true)
    }
}
