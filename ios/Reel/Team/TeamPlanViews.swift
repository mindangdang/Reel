import CoreLocation
import MapKit
import SwiftUI

// 팀 이름을 짓고 약속을 올리는 화면들 (2026-12-25 새 기획): 언제, 뭐 하고, 어디서, 어떤 팀. 한 화면에 질문 하나씩이다.
// 다 적은 약속을 한눈에 보고 고치는 화면(PlanReviewView)도 여기 있다.

// MARK: - 팀 이름

/// 팀 이름을 짓고, 원하면 팀 사진도 넣는다(2026-12-22 사용자: "팀 생성과정에서 프로필 추가할 수 있게"). 둘 다 나중에 TeamEditSheet에서 고친다.
/// 팀이 막 생겼으면 두 이름이 만나는 장면(TeamBirth)으로 시작하고, 그 글자들이 모여 미리 넣어 둔 팀 이름이 된다.
struct TeamNameView: View {
    @Binding var team: TeamProfile
    let me: User
    let mate: User?
    let warning: String?
    let isBusy: Bool
    /// 방금 팀이 생겼는지. 장면이 팀 이름으로 넘어갈 때 onBorn을 부른다.
    var isBorn = false
    var onBorn: () -> Void = {}
    let onNext: () -> Void
    @FocusState private var isFocused: Bool
    @State private var hint: String?
    /// 두 이름이 하나가 되어 "우리 팀이 생겼어요!"가 나왔는지, 그 글자들이 팀 이름 자리로 가고 있는지, 다 와서 입력 칸에 자리를 넘겼는지
    @State private var isTogether = false
    @State private var isNaming = false
    @State private var didLand = false
    private var isIntro: Bool { (isBorn || isNaming) && !didLand }
    private var isReady: Bool { !team.name.trimmingCharacters(in: .whitespaces).isEmpty }

    /// 두 사람 이름을 붙인 이름. 미리 넣어 두어서, 마음에 들면 "다음"만 누르면 된다.
    private var idea: String? {
        guard let mate, !me.name.isEmpty, !mate.name.isEmpty else { return nil }
        // "하늘지우"는 붙여 쓰지만, 로마자 이름은 띄어야 읽힌다("하늘 Kate"). 성까지 있는 이름은 이름만 쓴다.
        let words = (Self.short(me.name), Self.short(mate.name))
        let both = words.0 + ((words.0 + words.1).contains { $0.isASCII } ? " " : "") + words.1
        return both.count <= TeamProfile.nameLimit ? both : nil
    }
    private static func short(_ name: String) -> String { name.contains(" ") ? name.posterName : name }

    private var title: String {
        if isIntro, !isNaming { return tr("우리 팀이 생겼어요!") }
        return isReady && !isFocused ? tr("팀 이름, 이대로 갈까요?") : tr("팀 이름을 지어 주세요")
    }
    private var caption: String {
        if isIntro, !isNaming { return tr("첫 약속은 초대한 내가 정해요.") }
        return hint ?? (isReady && !isFocused ? tr("누르면 바꿀 수 있어요.") : tr("나중에도 바꿀 수 있어요."))
    }

    /// 두 이름의 글자들이 모일 자리. 한 줄이거나 이름마다 한 줄씩일 때만 모인다. 이름 중간에서 줄이 나뉘면 글자끼리 지나치며 덮이므로, 물러나고 새로 나온다.
    private func landing(in size: CGSize) -> [CGRect] {
        guard let idea, let mate, team.name == idea else { return [] }
        let spots = BigInput.frames(of: idea, in: size), mine = Self.short(me.name).count
        guard spots.count == mine + Self.short(mate.name).count else { return [] }
        let rows = (Set(spots[..<mine].map(\.minY)), Set(spots[mine...].map(\.minY)))
        return rows.0.count == 1 && rows.1.count == 1 ? spots : []
    }

    private var birth: some View {
        // 미리 넣은 팀 이름이 있으면 그 글자들로 만난다. 너무 길어서 넣지 못했으면 이름만 만나고 물러난다.
        let isIdea = idea != nil && team.name == idea
        return TeamBirth(mine: isIdea ? Self.short(me.name) : me.name.isEmpty ? bigLabel("나") : me.name.posterName,
                         mate: isIdea ? Self.short(mate?.name ?? "") : (mate?.name ?? "").posterName, photo: mate?.photo, spare: 148,
                         target: landing,
                         onTogether: { isTogether = true },
                         onLeave: {
                             withAnimation(.smooth(duration: 0.6)) { isNaming = true }
                             onBorn()
                         },
                         onLand: {
                             // 같은 자리의 같은 글자라서 바꿔치기가 보이지 않는다. 모이지 못했으면 이름이 천천히 나온다.
                             withAnimation(landing(in: CGSize(width: 340, height: 420)).isEmpty ? .easeInOut(duration: 0.5) : nil) { didLand = true }
                             if team.name.isEmpty { isFocused = true }
                         })
    }

    var body: some View {
        TeamPage(title: title, subtitle: caption, warning: warning, showsText: !isIntro || isTogether) {
            VStack(spacing: 14) {
                BigInput(text: $team.name, placeholder: tr("팀 이름").replacingOccurrences(of: " ", with: ""), label: tr("팀 이름"), limit: TeamProfile.nameLimit, isFocused: $isFocused)
                    .frame(minHeight: 116, maxHeight: .infinity)
                    .onChange(of: team.name) { hint = nil }
                    .opacity(isIntro ? 0 : 1)
                    .overlay { if isIntro { birth } }
                TeamPhotoField(photo: $team.photo, faces: [me.photo, mate?.photo], size: 34).rise(0.9)
                    .opacity(isIntro ? 0 : 1)
                    .animation(.easeInOut(duration: 0.5), value: isIntro)
            }
            .disabled(isBusy || isIntro && isNaming)
            .accessibilityHidden(isIntro)
        } footer: {
            OnboardingPrimaryButton(title: tr("다음"), isBusy: isBusy, isReady: isReady, onNotReady: { hint = tr("팀 이름을 적어 주세요.") }, action: onNext)
                .opacity(isIntro ? 0 : 1)
                .allowsHitTesting(!isIntro)
                .accessibilityHidden(isIntro)
                .animation(.easeInOut(duration: 0.5), value: isIntro)
        }
        .onAppear { if team.name.isEmpty, let idea { team.name = idea } }
        .task {
            // 미리 넣을 이름이 없을 때만 자판을 바로 올린다.
            guard !isBorn, team.name.isEmpty, (try? await Task.sleep(for: .milliseconds(450))) != nil else { return }
            isFocused = true
        }
    }
}

// MARK: - 언제

/// 친구와 잡은 약속에서 다른 팀과 같이 놀 시간을 고른다. 하루만 고르고, 시작과 끝은 바퀴로 맞춘다. 바퀴는 처음부터 있어서 날을 눌러도 화면이 움직이지 않는다.
/// (2027-01-01 사용자: 바퀴를 접고 아래를 비운 판을 보고 "여기 기존처럼 그냥 변경할것")
/// "의견 물어보기"를 누르면 날짜 고르는 일이 팀원에게 넘어간다: 두 주가 모두 켜지고, 방장은 안 되는 날만 눌러서 뺀다. 만나는 시간대는 그대로 방장이 정한다.
/// 팀원은 받은 약속을 확인하기 전에 그 날들 가운데 하루를 고른다(MateDayView).
struct PlanDayView: View {
    @Binding var plan: TeamPlan
    let mateName: String
    /// 시간은 방장(초대를 보낸 사람)이 정한다. 의견을 물어보는 것도 방장의 일이다.
    var isHost = true
    /// 이미 약속이 있는 시간들. 겹치면 넘어갈 수 없다.
    var taken: [DateInterval] = []
    /// 아래 단추의 글. 처음 올릴 때는 "다음", 올린 약속을 고칠 때는 "완료"다.
    let action: String
    let onNext: () -> Void
    @Environment(\.vibe) private var vibe
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var hint: String?
    /// 날짜를 맡기기 전에 골라 둔 날. "내가 정하기"로 돌아오면 다시 켜진다.
    @State private var kept: Date?
    /// 안 된다고 뺀 날들. 시각을 바꿔 오늘이 빠졌다 돌아와도 뺀 날은 그대로 빠져 있다.
    @State private var off: Set<Date> = []

    private var title: String {
        plan.asksDay ? tr("날짜는 \(mateName.isEmpty ? tr("팀원") : mateName) 님이 골라요") : tr("언제 만날까요?")
    }

    /// 다른 약속과 겹친다.
    private var isTaken: Bool { plan.clashes(with: taken) }
    /// 팀원에게 맡길 수 있는 날들. 이미 약속이 있는 날은 뺀다.
    private var openable: Set<Date> { plan.openable.filter { !plan.on($0).clashes(with: taken) } }
    private var clash: String { tr("이 시간에는 이미 약속이 있어요.") }

    private var guide: String {
        plan.asksDay ? tr("안 되는 날만 눌러서 빼 주세요.") : tr("같이 놀 시간만 골라 주세요.")
    }

    var body: some View {
        TeamPage(title: title, subtitle: guide, warning: hint ?? (isTaken ? clash : nil)) {
            VStack(spacing: VibePageMetrics.gap) {
                // 고르는 대로 만나는 때가 화면 너비를 채운다. 올린 뒤의 화면(PostedPlanView)에 보이는 글자와 같다.
                Letters(word: plan.hasWhen ? plan.bigWhen : poster("언제"), axis: .horizontal, isClear: plan.hasWhen ? [] : Array(repeating: false, count: 20), isLive: true)
                    .frame(minHeight: 84, maxHeight: 210)
                    .padding(.bottom, 5)
                DayGrid(open: plan.asksDay ? openable : Set(TeamPlan.choices().filter { !TeamPlan.starts(on: $0).isEmpty }),
                        picked: plan.asksDay ? plan.openDays : Set([plan.day].compactMap(\.self)), onPick: pick)
                VibeTile {
                    TimeRangeWheel(plan: $plan, day: plan.day ?? TeamPlan.choices()[1])
                        .frame(height: 148)
                        .background {
                            // 가운데 줄의 자리. 시스템의 회색 막은 글자 위에 덮여 흰 글자를 탁하게 만들어서 글자 뒤에 따로 깐다.
                            Capsule().fill((vibe ?? .orange).ground).frame(maxWidth: 320).frame(height: 36).accessibilityHidden(true)
                        }
                        .overlay { Text(verbatim: "~").font(.title3).allowsHitTesting(false).accessibilityHidden(true) }
                }
                .frame(minHeight: 156, maxHeight: 176)
                .fixedSize(horizontal: false, vertical: true)
                .rise(0.75)
            }
            .animation(.smooth(duration: 0.5), value: plan)
        } footer: {
            // 유리 묶음(GlassGroup)으로 감싸지 않는다: 아래 막대 안에서는 묶인 단추가 눌리지 않는다(iOS 26.0).
            OnboardingButtonPair {
                if isHost {
                    VibePill(button: VibeButton(title: plan.asksDay ? tr("내가 정하기") : tr("의견 물어보기"), action: turn), isStrong: false)
                        .fixedSize(horizontal: !typeSize.isAccessibilitySize, vertical: false)
                }
                OnboardingPrimaryButton(title: action, showsArrow: action == tr("다음"), isReady: plan.hasWhen && !isTaken, onNotReady: { if !isTaken { hint = tr("만나는 날을 골라 주세요.") } }) {
                    // 이 화면을 켜 둔 사이에 시작 시각이 지났으면 넘어가지 않고, 바퀴를 고를 수 있는 시각으로 옮겨 보여 준다.
                    guard plan.hasStarted else { return onNext() }
                    Haptic.warning()
                    plan.settle()
                    // 밤이 늦어 오늘은 고를 시각이 남지 않았으면 날부터 다시 고른다.
                    if plan.hasStarted {
                        plan.day = nil
                        hint = tr("만나는 날을 골라 주세요.")
                    }
                }
            }
        }
        .animation(.smooth(duration: 0.4), value: hint)
        .onChange(of: plan.start) {
            if plan.asksDay { plan.openDays = openable.subtracting(off) } else { plan.settle() }
        }
        .onChange(of: plan.length) { if plan.asksDay { plan.openDays = openable.subtracting(off) } }
        .onAppear {
            // 지난 약속을 고치러 왔으면 날부터 다시 고른다.
            if let day = plan.day, !TeamPlan.choices().contains(day) { plan.day = nil }
            plan.settle()
            if plan.asksDay { off = openable.subtracting(plan.openDays) }
        }
    }

    /// 날짜를 맡기거나 다시 가져온다.
    private func turn() {
        Haptic.select()
        hint = nil
        if plan.asksDay {
            (plan.day, plan.openDays) = (kept, [])
            plan.settle()
        } else {
            kept = plan.day
            off = []
            (plan.day, plan.openDays) = (nil, openable)
            AccessibilityNotification.Announcement(title + ", " + guide).post()
        }
    }

    private func pick(_ day: Date) {
        hint = nil
        if plan.asksDay {
            // 하루만 남으면 고를 것이 없다. 그럴 때는 "내가 정하기"로 그날을 고르면 된다.
            guard !plan.openDays.contains(day) || plan.openDays.count > 2 else {
                Haptic.warning()
                hint = tr("두 날은 남겨 주세요.")
                return
            }
            off.formSymmetricDifference([day])
            plan.openDays.formSymmetricDifference([day])
        } else {
            plan.day = day
            plan.settle()
        }
        Haptic.select()
    }
}

/// 방장이 날짜를 맡긴 약속을 받은 팀원이 만날 날을 고른다. 방장이 빼 둔 날은 흐리고, 시간대와 장소는 이미 정해져 있어서 그대로 보여 주기만 한다.
/// 고르고 나면 약속 전체를 확인하는 화면(PlanReviewView)으로 이어진다.
struct MateDayView: View {
    let plan: TeamPlan
    let mateName: String
    /// 이미 약속이 있는 시간들. 그날은 고를 수 없다.
    let taken: [DateInterval]
    /// 고치는 중이면 "완료", 처음이면 "다음"이다.
    let action: String
    let onDone: (Date) -> Void
    @State private var picked: Date?
    @State private var hint: String?

    private var days: [Date] { plan.daysLeft.filter { !plan.on($0).clashes(with: taken) } }

    init(plan: TeamPlan, mateName: String, taken: [DateInterval], action: String, onDone: @escaping (Date) -> Void) {
        (self.plan, self.mateName, self.taken, self.action, self.onDone) = (plan, mateName, taken, action, onDone)
        _picked = State(initialValue: plan.day)
    }

    var body: some View {
        TeamPage(title: tr("\(mateName) 님이 날짜를 맡겼어요"), subtitle: tr("만나고 싶은 날만 골라 주세요."), warning: hint) {
            VStack(spacing: VibePageMetrics.gap) {
                Letters(word: picked.map { plan.on($0).bigWhen } ?? poster("언제"), axis: .horizontal, isClear: picked != nil ? [] : Array(repeating: false, count: 20), isLive: true)
                    .frame(minHeight: 84, maxHeight: 240)
                    .padding(.bottom, 5)
                DayGrid(open: Set(days), picked: Set([picked].compactMap(\.self))) { day in
                    Haptic.select()
                    hint = nil
                    picked = day
                }
                TextTile(title: plan.timeText ?? "", detail: plan.whereAndWhat, symbol: "").rise(0.75)
            }
            .animation(.smooth(duration: 0.5), value: picked)
        } footer: {
            OnboardingPrimaryButton(title: action, showsArrow: action == tr("다음"), isReady: picked != nil, onNotReady: ask) {
                // 이 화면을 켜 둔 사이에 그날의 시작 시각이 지났으면 다시 고른다.
                guard let picked, days.contains(picked) else { return ask() }
                onDone(picked)
            }
        }
        .animation(.smooth(duration: 0.4), value: hint)
        // 고르는 사이에 방장이 약속을 고쳐서 그날이 빠졌으면 다시 고른다.
        .onChange(of: plan) { if let day = picked, !days.contains(day) { picked = nil } }
    }

    private func ask() {
        picked = nil
        hint = tr("만나는 날을 골라 주세요.")
    }
}

/// 시작과 끝을 한 줄에서 맞추는 시스템 바퀴. SwiftUI의 바퀴 둘을 나란히 놓으면 누르는 자리가 서로 겹쳐서, 두 칸짜리 바퀴 하나를 쓴다.
/// 시작을 옮기면 노는 길이는 그대로 두고 끝이 따라온다. 자정을 넘기면 끝에 "다음 날"이라고 적는다.
private struct TimeRangeWheel: UIViewRepresentable {
    @Binding var plan: TeamPlan
    /// 바퀴의 시각들이 놓이는 날. 아직 날을 고르지 않았으면 내일로 본다: 오늘의 지난 시각을 흐리게 할 일이 없다.
    let day: Date

    func makeCoordinator() -> Wheel { Wheel() }

    func makeUIView(context: Context) -> UIPickerView {
        let picker = BarePicker()
        picker.dataSource = context.coordinator
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIView(_ picker: UIPickerView, context: Context) {
        context.coordinator.onChange = { start, length in
            plan.start = start
            plan.length = length
        }
        context.coordinator.show(plan, on: day, in: picker)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UIPickerView, context: Context) -> CGSize? {
        CGSize(width: min(proposal.width ?? 340, 340), height: proposal.height ?? 148)
    }

    /// 가운데 줄 위에 덮이는 시스템의 회색 막을 투명하게 한 바퀴
    final class BarePicker: UIPickerView {
        override func layoutSubviews() {
            super.layoutSubviews()
            subviews.dropFirst().forEach { $0.backgroundColor = .clear }
        }
    }

    @MainActor
    final class Wheel: NSObject, UIPickerViewDataSource, UIPickerViewDelegate, UIPickerViewAccessibilityDelegate {
        var onChange: (Int, Int) -> Void = { _, _ in }
        private var day = Date.now
        /// 바퀴가 지금 가리키는 값. 약속의 값이 이것과 다를 때만 바퀴를 옮긴다: 다른 칸을 굴리는 중에 되돌아가지 않게.
        private var start = 0
        private var length = 0
        /// 두 칸에 지금 놓여 있는 글들. 날이나 시작이 바뀌면 이 글만 고친다.
        /// 바퀴를 새로 그리면(reload) 가운데 줄이 두 겹으로 보이고, 함께 굴리던 칸이 멈춘다 (2026-12-25 iOS 26에서 확인).
        private let labels = NSHashTable<UILabel>.weakObjects()
        private static let font = UIFontMetrics(forTextStyle: .body).scaledFont(for: .systemFont(ofSize: 20), maximumPointSize: 26)
        private static let smallFont = UIFontMetrics(forTextStyle: .body).scaledFont(for: .systemFont(ofSize: 13), maximumPointSize: 16)

        func show(_ plan: TeamPlan, on day: Date, in picker: UIPickerView) {
            guard day != self.day || plan.start != start || plan.length != length else { return }
            // 처음에는 고른 시각에 바로 놓고, 그 뒤에는 굴러가서 멈춘다.
            let isFirst = length == 0, before = (start: start, length: length)
            self.day = day
            start = plan.start
            length = plan.length
            if isFirst { picker.reloadAllComponents() }
            labels.allObjects.forEach(write)
            if isFirst || before.start != start { picker.selectRow(start / TeamPlan.step, inComponent: 0, animated: !isFirst) }
            if before.length != length { picker.selectRow(TeamPlan.lengths.firstIndex(of: length) ?? 0, inComponent: 1, animated: !isFirst) }
        }

        func numberOfComponents(in picker: UIPickerView) -> Int { 2 }
        func pickerView(_ picker: UIPickerView, numberOfRowsInComponent part: Int) -> Int { part == 0 ? TeamPlan.times.count : TeamPlan.lengths.count }
        func pickerView(_ picker: UIPickerView, rowHeightForComponent part: Int) -> CGFloat { max(34, Self.font.lineHeight + 10) }

        func pickerView(_ picker: UIPickerView, viewForRow row: Int, forComponent part: Int, reusing view: UIView?) -> UIView {
            let label = view as? TimeLabel ?? TimeLabel()
            // 어느 칸의 몇째 줄인지 적어 둔다. 나중에 글을 고칠 때 쓴다.
            label.tag = part * 1_000 + row
            label.textAlignment = .center
            label.adjustsFontSizeToFitWidth = true
            label.minimumScaleFactor = 0.6
            labels.add(label)
            write(label)
            return label
        }

        private func write(_ label: UILabel) {
            let part = label.tag / 1_000, row = label.tag % 1_000
            let minute = part == 0 ? TeamPlan.times[row] : start + TeamPlan.lengths[row]
            let date = TeamPlan.date(minute, after: day)
            let time = date.clockText
            // "다음 날"은 작게 적는다. 같은 크기면 칸이 좁아서 가운데의 "~"와 겹친다.
            let text = NSMutableAttributedString(string: minute >= 1_440 ? tr("다음 날 \(time)") : time, attributes: [.font: Self.smallFont])
            text.addAttribute(.font, value: Self.font, range: (text.string as NSString).range(of: time))
            label.attributedText = text
            // 오늘의 지난 시각은 흐리다.
            label.textColor = part == 0 && date <= .now ? UIColor.white.withAlphaComponent(0.35) : .white
        }

        func pickerView(_ picker: UIPickerView, didSelectRow row: Int, inComponent part: Int) {
            if part == 0 {
                // 지난 시각에 멈췄으면 고를 수 있는 가장 이른 시각으로 굴러간다(시스템의 날짜 바퀴와 같다).
                let picked = TeamPlan.times[row]
                start = TeamPlan.starts(on: day).first { $0 >= picked } ?? picked
                if start != picked { picker.selectRow(start / TeamPlan.step, inComponent: 0, animated: true) }
                // 노는 길이는 그대로 두니 끝 시각의 글이 모두 달라진다.
                labels.allObjects.forEach(write)
            } else {
                length = TeamPlan.lengths[row]
            }
            onChange(start, length)
        }

        func pickerView(_ picker: UIPickerView, accessibilityLabelForComponent part: Int) -> String? {
            part == 0 ? tr("시작하는 시각") : tr("끝나는 시각")
        }
    }

    /// 바퀴의 글 한 줄. 두 칸이 만나는 가운데("~"가 놓이는 자리)는 비워 두고, 그래서 자리가 모자라면 글자를 줄인다.
    private final class TimeLabel: UILabel {
        override func drawText(in rect: CGRect) {
            let isEnd = tag >= 1_000
            super.drawText(in: rect.inset(by: UIEdgeInsets(top: 0, left: isEnd ? 12 : 0, bottom: 0, right: isEnd ? 0 : 12)))
        }
    }
}

// MARK: - 뭐 하고

/// 넷이서 할 것을 고른다. 맨 위 한 칸에서 직접 적거나 찾고, 그 아래에 분야별로 놀거리가 늘어서 있다(PlayCatalog). 5개까지다.
/// (2027-01-01 사용자: 분야를 한 줄로 줄이고 하나씩만 보이던 판을 보고 "기존으로 되돌리기")
/// (2026-12-31 사용자: "기본적으로 직접 적을 수 있어야하고 이런 항목은 진짜 많이 만들어서 최대한 다양하게 나오게 그리고 검색도 할 수 있게")
struct PlanActivityView: View {
    @Binding var picked: [MeetActivity]
    let action: String
    let onNext: () -> Void
    @State private var text = ""
    @State private var hint: String?
    /// 다 펼친 분야. 처음에는 분야마다 조금씩만 보여서 열 분야를 금방 훑어볼 수 있다.
    @State private var opened: Set<String> = []
    private static let glance = 11
    /// 최근에 많이 고른 것들. 아직 모르면 그 묶음을 보이지 않는다.
    @State private var popular = Self.known
    private static var known: [PopularActivity] = []
    /// 목록을 아래로 내리는 중인지
    @State private var isSlim = false
    @FocusState private var isTyping: Bool
    @Environment(\.vibe) private var vibe
    @Environment(AppStore.self) private var store

    private struct Entry: Identifiable {
        let activity: MeetActivity
        let label: String
        var id: String { activity.id }
    }
    private struct Shelf: Identifiable {
        let section: PlayCatalog.Section
        let label: String
        let items: [Entry]
        var id: String { section.id }
    }

    /// 이름을 찾는 일이 많아서 쓰는 말마다 한 번만 만든다.
    private static var made: [String: [Shelf]] = [:]
    private var shelves: [Shelf] {
        let language = AppLanguage.shared.locale.identifier
        if let known = Self.made[language] { return known }
        let new = PlayCatalog.all.map { section in
            Shelf(section: section, label: section.label, items: section.items.compactMap(MeetActivity.init(play:)).map { Entry(activity: $0, label: $0.title) })
        }
        Self.made[language] = new
        return new
    }

    /// 적은 글. 띄어쓰기는 하나로 줄인다.
    private var word: String { text.split(whereSeparator: \.isWhitespace).joined(separator: " ") }

    /// 적은 글에 맞는 놀거리. 이름이 맞는 것이 먼저이고, 이름은 다르지만 가까운 것은 따로 모은다.
    private func matches() -> (found: [Entry], related: [Entry]) {
        var ranked: [(entry: Entry, rank: InterestSearch.Rank)] = []
        for shelf in shelves {
            let isWhole = InterestSearch.matchesCategory(shelf.label, query: word)
            for entry in shelf.items {
                if let rank = InterestSearch.rank(id: entry.id, label: entry.label, query: word) ?? (isWhole ? .related : nil) { ranked.append((entry, rank)) }
            }
        }
        // 순서가 같으면 목록의 차례를 지킨다.
        let sorted = ranked.enumerated().sorted { ($0.element.rank, $0.offset) < ($1.element.rank, $1.offset) }.map(\.element)
        return (sorted.filter { $0.rank < .related }.map(\.entry), sorted.filter { $0.rank == .related }.map(\.entry))
    }

    /// 적은 글과 이름이 똑같은 놀거리. 있으면 직접 적은 것 대신 이것을 넣는다.
    private var same: MeetActivity? {
        func plain(_ text: String) -> String { text.lowercased().filter { !$0.isWhitespace } }
        return shelves.lazy.flatMap(\.items).first { plain($0.label) == plain(word) }?.activity
    }

    private var guide: String {
        picked.isEmpty ? tr("5개까지 고를 수 있어요.") : tr("\(picked.count)개 골랐어요")
    }

    var body: some View {
        TeamPage(title: tr("넷이서 뭐 하고 놀까요?"), subtitle: hint ?? guide, scrolls: true, isSlim: isSlim) {
            list
                .modifier(FloatingBar(edge: .top) {
                    VStack(spacing: 10) {
                        SearchPill(prompt: tr("직접 적거나 찾아보세요"), text: Binding { text } set: { text = String($0.prefix(MeetActivity.typedLimit)); hint = nil },
                                   isFocused: $isTyping, isSlim: isSlim, submit: .done) { if !word.isEmpty { add(same ?? MeetActivity(typed: word)) } }
                        if !picked.isEmpty { basket.transition(.opacity) }
                    }
                    .rise(0.15, distance: 36)
                })
                .animation(.smooth(duration: 0.35), value: picked.isEmpty)
        } footer: {
            OnboardingPrimaryButton(title: action, showsArrow: action == tr("다음"), isReady: !picked.isEmpty, onNotReady: { hint = tr("하나 이상 골라 주세요.") }) {
                isTyping = false
                onNext()
            }
        }
    }

    /// 고른 것들. 목록을 내려도 늘 보이고, 누르면 빠진다.
    private var basket: some View {
        ScrollViewReader { reader in
            ScrollView(.horizontal) {
                HStack(spacing: 7) {
                    ForEach(picked) { item in
                        Button { drop(item) } label: {
                            HStack(spacing: 7) {
                                Text(item.title).font(.subheadline.weight(.bold)).lineLimit(1)
                                Image(systemName: "xmark").font(.caption2.weight(.heavy)).opacity(0.7)
                            }
                            .foregroundStyle((vibe ?? .red).deep)
                            .padding(.horizontal, 15)
                            .frame(minHeight: 40)
                            .background((vibe ?? .red).ink, in: Capsule())
                            .contentShape(Rectangle().inset(by: -3))
                        }
                        .buttonStyle(TapStyle(hasHaptic: false, bounce: 0))
                        .accessibilityLabel(tr("\(item.title) 빼기"))
                        .id(item.id)
                        .transition(.opacity)
                    }
                }
                .padding(.horizontal, VibePageMetrics.edge)
            }
            .scrollIndicators(.hidden)
            .padding(.horizontal, -VibePageMetrics.edge)
            .onChange(of: picked) { old, new in
                guard new.count > old.count, let last = new.last else { return }
                withAnimation(.smooth(duration: 0.4)) { reader.scrollTo(last.id, anchor: .trailing) }
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
    }

    private var list: some View {
        let result: (found: [Entry], related: [Entry]) = word.isEmpty ? ([], []) : matches()
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 30) {
                if word.isEmpty {
                    if !popular.isEmpty { trending }
                    ForEach(shelves) { shelf in
                        VibeSection(word: shelf.section.word, label: shelf.label) { chips(opened.contains(shelf.id) ? shelf.items : Array(shelf.items.prefix(Self.glance)), of: shelf) }
                    }
                } else {
                    if same == nil { typedRow }
                    if !result.found.isEmpty { group(tr("찾는 게 이건가요?"), result.found) }
                    if !result.related.isEmpty { group(tr("이런 것도 좋아할 것 같아요"), result.related) }
                }
            }
            .padding(.horizontal, VibePageMetrics.edge)
            .padding(.top, 18)
            .padding(.bottom, 26)
            .modifier(SlimsBars(isSlim: $isSlim))
            .rise(0.4)
        }
        .scrollDismissesKeyboard(.immediately)
        .modifier(LongScroll())
        .padding(.horizontal, -VibePageMetrics.edge)
        // 글을 지우면 목록의 맨 위부터 다시 보인다.
        .id(word.isEmpty)
        .task {
            guard let new = try? await store.meet.popularActivities(), new != popular else { return }
            Self.known = new
            withAnimation(.smooth(duration: 0.4)) { popular = new }
        }
    }

    /// 최근에 팀들이 많이 고른 것. 칩의 숫자는 고른 팀의 수다. (2026-12-31 사용자: "여기 상단에 최근 인기 있는거 뭐 이런식으로 적어둘것")
    private var trending: some View {
        VibeSection(word: bigLabel("요즘인기"), label: tr("요즘 인기"), hint: tr("최근 가장 많이 골랐어요")) {
            GlassGroup(spacing: 2) {
                ChipFlowLayout(spacing: 8, alignment: .leading) {
                    ForEach(popular) { one in
                        let isOn = picked.contains(one.activity)
                        Button { if isOn { drop(one.activity) } else { add(one.activity) } } label: {
                            InterestChipLabel(label: one.activity.title, people: one.teams, isSelected: isOn)
                        }
                        .buttonStyle(ChipPressStyle())
                        .accessibilityLabel(tr("\(one.activity.title), \(one.teams)팀이 골랐어요"))
                        .accessibilityAddTraits(isOn ? .isSelected : [])
                    }
                }
            }
        }
    }

    /// 적은 글을 그대로 넣는 줄
    private var typedRow: some View {
        Button { add(MeetActivity(typed: word)) } label: {
            TextTile(title: tr("‘\(word)’ 넣기"), symbol: "plus", isLit: true, minHeight: 60)
        }
        .buttonStyle(TapStyle(scale: 0.98, hasHaptic: false, bounce: 0))
    }

    private func group(_ title: String, _ items: [Entry]) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
            chips(items)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // 유리 칩은 한 묶음 안에서 그린다(시스템이 함께 처리해 가볍다).
    private func chips(_ items: [Entry], of shelf: Shelf? = nil) -> some View {
        GlassGroup(spacing: 2) {
            ChipFlowLayout(spacing: 8, alignment: .leading) {
                ForEach(items) { entry in
                    let isOn = picked.contains(entry.activity)
                    Button { if isOn { drop(entry.activity) } else { add(entry.activity) } } label: {
                        InterestChipLabel(label: entry.label, people: nil, isSelected: isOn)
                    }
                    .buttonStyle(ChipPressStyle())
                    .accessibilityLabel(entry.label)
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                }
                if let shelf, items.count < shelf.items.count {
                    Button {
                        Haptic.light()
                        withAnimation(.smooth(duration: 0.4)) { _ = opened.insert(shelf.id) }
                    } label: {
                        HStack(spacing: 5) {
                            Text(tr("\(shelf.items.count - items.count)개 더 보기"))
                            Image(systemName: "chevron.down").font(.caption.weight(.heavy))
                        }
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle((vibe ?? .red).ink)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(TapStyle(hasHaptic: false, bounce: 0))
                }
            }
        }
    }

    // MARK: 동작

    private func add(_ item: MeetActivity) {
        guard !picked.contains(item) else { text = ""; return }
        guard picked.count < TeamPlan.activityLimit else {
            Haptic.warning()
            hint = tr("5개를 다 골랐어요. 하나를 빼면 바꿀 수 있어요.")
            return
        }
        UIImpactFeedbackGenerator(style: .rigid).impactOccurred(intensity: 0.85)
        hint = nil
        withAnimation(.smooth(duration: 0.32)) { picked.append(item) }
        // 적어서 넣었으면 다음 것을 바로 적을 수 있게 칸을 비운다.
        if !word.isEmpty { text = "" }
    }

    private func drop(_ item: MeetActivity) {
        Haptic.light()
        hint = nil
        withAnimation(.smooth(duration: 0.32)) { picked.removeAll { $0 == item } }
    }
}

// MARK: - 어디서

/// 만날 곳을 구·시·군 하나로 고른다 (2026-12-19 사용자 요청: "대략적인 약속 위치", "주거지 주변에서 만나기 옵션").
/// 지도에 적힌 동네를 바로 누르거나, 동네나 역 이름을 적어 찾는다. 서버는 구 이름만 받아서, 적은 곳의 구를 찾아 준다.
struct PlanPlaceView: View {
    @Binding var place: MeetingPlace?
    /// 가입할 때 적은 내 동네(구 이름)와 그 자리. 없을 수도 있다.
    let home: String
    let homeCoordinate: CLLocationCoordinate2D?
    let action: String
    let onNext: () -> Void

    /// 찾는 칸에 적은 글자. 고르고 나면 비운다. 고른 동네는 지도 위의 큰 이름이 말한다.
    @State private var text = ""
    /// 내 동네의 자리. 가입할 때 지도에서 찾아 둔 것이 없으면 이 화면에서 이름으로 찾는다.
    @State private var homeSpot: CLLocationCoordinate2D?
    @State private var window = CGRect.zero
    @State private var hint: String?
    @State private var finder = AreaFinder()
    /// 고른 추천이 어느 구인지 지도에 묻는 중
    @State private var isAsking = false
    /// 고른 추천의 자리를 찾는 일. 다른 곳을 고르거나 다시 적거나 화면을 떠나면 그만둔다.
    @State private var asking: Task<Void, Never>?
    @FocusState private var isFocused: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    private static let textLimit = 20
    private static let anywhere = "anywhere"

    init(place: Binding<MeetingPlace?>, home: String, homeCoordinate: CLLocationCoordinate2D?, action: String, onNext: @escaping () -> Void) {
        _place = place
        self.home = Districts.all.contains(home) ? home : ""
        self.homeCoordinate = homeCoordinate
        self.action = action
        self.onNext = onNext
        _homeSpot = State(initialValue: homeCoordinate ?? (self.home.isEmpty ? nil : Districts.spot(self.home)))
    }

    /// 고른 구. 어디든이거나 아직 안 골랐으면 nil이다.
    private var chosen: String? { if case .area(let name, _, _) = place { name } else { nil } }
    private var spot: CLLocationCoordinate2D? {
        guard case .area(let name, let latitude, let longitude) = place else { return nil }
        if let latitude, let longitude { return CLLocationCoordinate2D(latitude: latitude, longitude: longitude) }
        return name == home ? homeSpot : Districts.spot(name)
    }
    /// 적은 이름. 로마자로 적은 구 이름("mapo-gu")은 한국어 이름으로 바꿔 둔다.
    private var typed: String { Districts.stored(text.trimmingCharacters(in: .whitespaces)) }
    private var isReady: Bool { place != nil && typed.isEmpty }

    private static var guide: String { tr("동네만 골라 주세요.") }

    /// 지도에 우리가 적어 둔 이름은 서울의 구뿐이다. 내 동네나 고른 동네가 서울 밖이면 그 이름도 적는다.
    private var others: [String: CLLocationCoordinate2D] {
        var all: [String: CLLocationCoordinate2D] = [:]
        for (name, found) in [(home, homeSpot), (chosen ?? "", spot)] where !name.isEmpty && Districts.spot(name) == nil { all[name] = found }
        return all
    }
    /// 지도의 가운데. 이름을 아는 동네는 그 이름이 적힌 자리다.
    private var middle: CLLocationCoordinate2D {
        chosen.flatMap(Districts.spot) ?? spot ?? AreaMap.seoul
    }

    var body: some View {
        TeamPage(title: tr("어디서 만날까요?"), subtitle: Self.guide, warning: hint, isMap: true) {
            VStack(spacing: 0) {
                AreaGap(window: $window)
                AreaBar(chips: chips, prompt: tr("동네나 역 이름, 예: 성수"), text: $text, isFocused: $isFocused, onPick: pick, onSubmit: submit) {
                    if !typeSize.isAccessibilitySize { anywhereButton }
                }
                    .disabled(isAsking)
                    .rise(0.5)
            }
        } footer: {
            OnboardingPrimaryButton(title: action, showsArrow: action == tr("다음"), isBusy: isAsking, isReady: isReady, onNotReady: explain) {
                isFocused = false
                onNext()
            }
        }
        // 지도는 화면 끝까지 채운다 (2026-12-31 사용자: "지도 전체화면 꽉채워야지 전처럼").
        .background {
            AreaMap(
                chosen: chosen, isAll: place == .anywhere, others: others, spot: middle, meters: spot == nil ? AreaMap.far : AreaMap.near, window: window,
                onPick: { name in
                    Haptic.select()
                    stopAsking()
                    choose(name)
                },
                onTouch: { isFocused = false }
            )
        }
        .animation(.smooth(duration: 0.35), value: hint)
        .onAppear { if place == nil, !home.isEmpty { choose(home) } }
        .task {
            // 찾는 사이에 다음 화면으로 넘어갔으면, 늦게 온 결과로 새로 고른 값을 덮지 않는다.
            guard homeSpot == nil, !home.isEmpty, let found = await Self.locate(home, near: nil), !Task.isCancelled else { return }
            homeSpot = found
            if chosen == home { choose(home) }
        }
        .onChange(of: text) { _, new in
            if new.count > Self.textLimit { text = String(new.prefix(Self.textLimit)); return }
            hint = nil
            stopAsking()
            finder.look(for: Districts.all.contains(typed) ? "" : typed, near: homeSpot ?? Districts.seoulCenter)
        }
        .onDisappear(perform: stopAsking)
    }

    // MARK: 칩

    private var anywhereButton: some View {
        Button { pick(AreaChip(id: Self.anywhere, title: "")) } label: {
            Text(tr("어디든"))
                .font(.body.weight(.semibold))
                .fixedSize()
                .padding(.horizontal, 18)
                .frame(minHeight: 50)
                .contentShape(Capsule())
                .modifier(AreaGlass(isOn: place == .anywhere))
        }
        .buttonStyle(TapStyle(hasHaptic: false, bounce: 0))
        .animation(.smooth(duration: 0.3), value: place)
        .accessibilityLabel(tr("어디든 좋아요"))
        .accessibilityAddTraits(place == .anywhere ? .isSelected : [])
    }

    /// 적는 동안 찾은 곳. 글씨를 아주 크게 쓰면 "어디든 좋아요"도 찾는 칸 옆이 아니라 여기에 선다.
    private var chips: [AreaChip] {
        guard typed.isEmpty else {
            if Districts.all.contains(typed) { return [AreaChip(id: typed, title: Districts.shown(typed))] }
            return guesses.map { AreaChip(id: $0.id, title: $0.name, detail: $0.detail) }
        }
        return typeSize.isAccessibilitySize ? [AreaChip(id: Self.anywhere, title: tr("어디든 좋아요"), isOn: place == .anywhere)] : []
    }

    /// 적는 동안 뜨는 추천. 서울의 구는 지도에 묻지 않고 바로 보여 준다.
    private var guesses: [AreaFinder.Guess] {
        let known = Districts.seoul(startingWith: typed).map { AreaFinder.Guess(district: $0) }
        return Array((known + finder.guesses.filter { guess in !known.contains { $0.name == guess.name } }).prefix(AreaFinder.limit))
    }

    // MARK: 동작

    private func pick(_ chip: AreaChip) {
        Haptic.select()
        if let guess = guesses.first(where: { !typed.isEmpty && $0.id == chip.id }) { ask(guess); return }
        stopAsking()
        chip.id == Self.anywhere ? settle(.anywhere) : choose(chip.id)
    }

    /// 자판의 완료. 구 이름을 다 적었거나 찾은 곳이 하나뿐이면 그곳을 고른다.
    private func submit() {
        guard !typed.isEmpty else { return }
        if Districts.all.contains(typed) { choose(typed) } else if guesses.count == 1 { ask(guesses[0]) } else { explain() }
    }

    private func settle(_ new: MeetingPlace) {
        hint = nil
        isFocused = false
        place = new
        text = ""
    }

    private func choose(_ district: String, at found: CLLocationCoordinate2D? = nil) {
        let spot = found ?? (district == home ? homeSpot : Districts.spot(district))
        settle(.area(name: district, latitude: spot?.latitude, longitude: spot?.longitude))
        guard spot == nil, district != home else { return }
        // 서울 밖의 구는 자리를 찾아 지도를 옮긴다. 못 찾아도 이름만으로 올릴 수 있다.
        asking = Task {
            guard let found = await Self.locate(district, near: homeSpot), !Task.isCancelled, chosen == district else { return }
            place = .area(name: district, latitude: found.latitude, longitude: found.longitude)
        }
    }

    private func ask(_ guess: AreaFinder.Guess) {
        stopAsking()
        // 서울의 구는 자리를 이미 안다.
        if let district = guess.district, district != home, Districts.spot(district) != nil { choose(district); return }
        hint = nil
        isFocused = false
        isAsking = true
        let before = text
        asking = Task {
            defer { if !Task.isCancelled { isAsking = false } }
            // 고른 곳의 자리를 찾는다. 지도가 구 이름을 한글로 주지 않았으면(휴대폰 언어가 다를 때) 그 자리로 구 이름을 묻는다.
            let found = await finder.locate(guess)
            var district = guess.district
            if district == nil, let found { district = try? await RegionLocator.district(at: CLLocation(latitude: found.latitude, longitude: found.longitude)) }
            // 찾는 사이에 다시 적었거나 화면을 떠났으면 버린다.
            guard !Task.isCancelled, text == before else { return }
            guard let district else { Haptic.warning(); hint = Self.format; return }
            choose(district, at: found)
        }
    }

    private func stopAsking() {
        asking?.cancel()
        isAsking = false
    }

    private static var format: String { tr("구·시·군까지 한 단어로 적어 주세요. 예: 마포구") }

    /// 아직 넘어갈 수 없는 까닭
    private func explain() {
        guard !typed.isEmpty else { hint = tr("만날 곳을 골라 주세요."); return }
        hint = OnboardingModel.isBroadRegion(typed) ? tr("조금 넓어요! 구 이름으로 적어 주세요. 예: 마포구")
            : chips.isEmpty ? Self.format : tr("찾은 동네를 눌러 골라 주세요.")
        if chips.isEmpty { isFocused = true }
    }

    /// 구 이름으로 지도에서 자리를 찾는다. 다른 도시에도 있는 이름(중구, 강서구)은 서울부터 찾는다.
    private static func locate(_ name: String, near: CLLocationCoordinate2D?) async -> CLLocationCoordinate2D? {
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = RegionStepView.seoulDistricts.contains(name) ? "서울특별시 " + name : name
        request.region = MKCoordinateRegion(center: near ?? Districts.seoulCenter, latitudinalMeters: 80_000, longitudinalMeters: 80_000)
        request.resultTypes = .address
        guard let item = try? await MKLocalSearch(request: request).start().mapItems.first else { return nil }
        if #available(iOS 26.0, *) { return item.location.coordinate }
        return item.placemark.coordinate
    }
}

// MARK: - 동네 이름 추천

/// 적는 글자로 그곳이 어느 구인지 미리 찾아 준다 (2026-12-19 사용자 요청: "양재"라고만 적어도 "양재동"이 뜨게).
/// 애플 지도의 자동 완성을 쓴다. 약속에는 구 이름만 올라가서, 찾은 곳을 구로 묶어 하나씩만 보여 준다("성수" → 성동구).
@MainActor
@Observable
final class AreaFinder: NSObject, MKLocalSearchCompleterDelegate {
    struct Guess: Identifiable, Equatable {
        /// 구·시·군 이름. 지도가 한글 주소를 주지 않으면 비어 있고, 고른 뒤에 그 자리로 찾는다.
        let district: String?
        /// 칩에 크게 보이는 이름과, 그 아래 작게 보이는 말(찾은 동네나 역)
        let name: String
        let detail: String
        /// 지도가 준 원래 결과. 고르면 이것으로 자리를 찾는다. 앱이 이미 아는 서울의 구에는 없다.
        let completion: MKLocalSearchCompletion?
        var id: String { name + "|" + detail }
    }

    private(set) var guesses: [Guess] = []
    @ObservationIgnored private let completer = MKLocalSearchCompleter()
    /// 지금 찾고 있는 글자. 비어 있으면 늦게 온 결과는 버린다.
    @ObservationIgnored private var query = ""
    static let limit = 4

    override init() {
        super.init()
        completer.delegate = self
        // 동네만이 아니라 "홍대", "강남역"처럼 역이나 장소 이름으로도 찾는다.
        completer.resultTypes = [.address, .pointOfInterest]
    }

    func look(for text: String, near center: CLLocationCoordinate2D) {
        query = text
        guard !text.isEmpty else {
            completer.cancel()
            guesses = []
            return
        }
        completer.region = MKCoordinateRegion(center: center, latitudinalMeters: 120_000, longitudinalMeters: 120_000)
        completer.queryFragment = text
    }

    /// 고른 추천의 자리
    func locate(_ guess: Guess) async -> CLLocationCoordinate2D? {
        guard let completion = guess.completion,
              let item = try? await MKLocalSearch(request: MKLocalSearch.Request(completion: completion)).start().mapItems.first else { return nil }
        if #available(iOS 26.0, *) { return item.location.coordinate }
        return item.placemark.coordinate
    }

    // 지도는 결과를 메인 스레드에서 알려 준다.
    nonisolated func completerDidUpdateResults(_ completer: MKLocalSearchCompleter) {
        MainActor.assumeIsolated {
            guard !query.isEmpty else { return }
            let found = completer.results.compactMap(Self.guess)
            // 한글 주소를 하나라도 받았으면 구를 아는 것만 보여 준다.
            let known = found.filter { $0.district != nil }
            let usable = known.isEmpty ? found : known
            // 적은 글자로 시작하는 동네나 역이 있으면 그것만 보여 준다.
            let close = usable.filter { Self.isClose($0, to: query) }
            var seen: Set<String> = []
            guesses = Array((close.isEmpty ? usable : close).filter { seen.insert($0.name).inserted }.prefix(Self.limit))
        }
    }

    nonisolated func completer(_ completer: MKLocalSearchCompleter, didFailWithError error: Error) {
        MainActor.assumeIsolated { guesses = [] }
    }

    /// 적은 글자로 시작하는 곳인지. 글자가 가운데 들어간 가게("강남역"에 "머니박스 강남역지점")와 길 이름("분당"에 "분당내곡간도시고속화도로")은 멀다.
    private static func isClose(_ guess: Guess, to query: String) -> Bool {
        func starts(_ text: String) -> Bool { text.range(of: query, options: [.anchored, .caseInsensitive]) != nil }
        return starts(guess.name) || starts(guess.detail) && !guess.detail.hasSuffix("로") && !guess.detail.hasSuffix("길")
    }

    /// 지도의 결과를 구 이름과 찾은 곳으로 나눈다. 주소는 작은 글씨(subtitle)에 있거나, "대한민국 서울특별시 성동구 성수동1가"처럼 한 줄로 온다.
    private static func guess(_ result: MKLocalSearchCompletion) -> Guess? {
        func words(_ text: String) -> [String] {
            text.split(whereSeparator: { $0.isWhitespace || $0 == "," }).map(String.init).filter { $0 != "대한민국" }
        }
        let title = words(result.title), address = words(result.subtitle)
        // 이름은 "홍대입구"나 "친구"처럼 구로 끝날 수도 있어서, 주소부터 보고 이름은 아는 구일 때만 믿는다.
        guard let district = district(in: address) ?? district(in: title.filter(Districts.all.contains)) else {
            // "근처에서 찾기" 같은 줄에는 주소가 없다. 다른 나라 말로 온 주소는 이름만 보여 주고 고른 뒤에 구를 찾는다.
            return result.subtitle.isEmpty || result.subtitle.contains(/[가-힣]/) ? nil
                : Guess(district: nil, name: result.title, detail: result.subtitle, completion: result)
        }
        // 구를 바로 찾았으면 어느 도시인지, 동네나 역을 찾았으면 그 이름을 작게 보여 준다.
        let place = address.isEmpty ? title.last ?? "" : result.title
        let city = (address + title).first { $0 != district && ($0.hasSuffix("시") || $0.hasSuffix("도")) } ?? ""
        return Guess(district: district, name: Districts.shown(district), detail: place == district ? city : place, completion: result)
    }

    /// 구가 있으면 구를, 없으면 시·군을 쓴다 (RegionLocator.district와 같은 규칙).
    private static func district(in words: [String]) -> String? {
        let names = words.filter(OnboardingModel.isValidRegion)
        return names.first { $0.hasSuffix("구") } ?? names.first
    }
}

extension AreaFinder.Guess {
    /// 지도에 묻지 않아도 아는 서울의 구
    init(district: String) { self.init(district: district, name: Districts.shown(district), detail: tr("서울"), completion: nil) }
}

// MARK: - 어떤 팀

/// 만나고 싶은 상대 팀의 성별 구성. 아무것도 고르지 않으면 상관없다는 뜻이고, 셋을 다 고른 것도 같은 뜻이라 "상관없어요"로 돌아간다.
/// 서로의 조건이 다 맞는 팀끼리만 보인다.
struct PlanMixView: View {
    @Binding var mixes: Set<TeamMix>
    let action: String
    let warning: String?
    let isBusy: Bool
    let onNext: () -> Void

    var body: some View {
        TeamPage(title: tr("어떤 팀을 만날까요?"), subtitle: tr("서로 조건이 맞는 팀만 보여요."), warning: warning) {
            GeometryReader { proxy in
                let choices: [TeamMix?] = [nil] + TeamMix.allCases
                let frames = Letters.frames(count: choices.count, weights: choices.map { isOn($0) ? 1.7 : 1 }, axis: .vertical, size: proxy.size, gap: VibePageMetrics.gap)
                ZStack(alignment: .topLeading) {
                    ForEach(Array(choices.enumerated()), id: \.offset) { index, mix in
                        let label = mix?.title ?? tr("상관없어요")
                        WordChoice(word: mix.poster, label: label, isOn: isOn(mix), inset: 20, isBare: true, limit: 8, at: Double(index) * 0.25) { pick(mix) }
                            .frame(width: frames[index].width, height: frames[index].height)
                            .offset(y: frames[index].minY)
                    }
                }
            }
            .frame(minHeight: 340, maxHeight: 640)
            .disabled(isBusy)
        } footer: {
            OnboardingPrimaryButton(title: action, showsArrow: false, isBusy: isBusy, action: onNext)
        }
    }

    private func isOn(_ mix: TeamMix?) -> Bool { mix.map(mixes.contains) ?? mixes.isEmpty }

    private func pick(_ mix: TeamMix?) {
        Haptic.select()
        withAnimation(.smooth(duration: 0.7)) {
            guard let mix else { mixes = []; return }
            mixes.formSymmetricDifference([mix])
            if mixes.count == TeamMix.allCases.count { mixes = [] }
        }
    }
}

extension Optional where Wrapped == TeamMix {
    /// 칸을 채우는 큰 낱말. nil이면 상관없다는 뜻이다.
    var poster: String {
        switch self {
        case nil: Reel.bigLabel("누구나")
        case .women: Reel.bigLabel("여자둘")
        case .mixed: Reel.bigLabel("남녀둘")
        case .men: Reel.bigLabel("남자둘")
        }
    }
}

extension MeetActivity {
    /// 포스터에 크게 세우는 낱말. 우리말은 붙여 써도 읽혀서 한 덩어리로 세운다.
    var bigWord: String {
        let joined = title.replacingOccurrences(of: " ", with: "")
        if BlockWord.isSquare(joined) && joined.count <= 9 { return joined }
        // 영어의 "Café"는 크게 세우면 e만 눌려 보여서 점 없이 적는다.
        return AppLanguage.shared.locale.identifier.hasPrefix("en") ? title.folding(options: .diacriticInsensitive, locale: nil) : title
    }
}

// MARK: - 약속 살펴보기

/// 약속을 이루는 네 가지 질문
enum PlanQuestion: CaseIterable, Identifiable {
    case day, activity, place, people
    var id: Self { self }
}

/// 올린 약속을 한눈에 보는 화면. 큰 글자만 줄지어 서고, 누르면 그 질문으로 가서 고친다. 두 곳에서 쓴다:
/// 팀원이 올린 약속을 내가 확인할 때("공개하기")와, 우리 약속을 고칠 때("다시 올리기", "약속 내리기").
struct PlanReviewView: View {
    let plan: TeamPlan
    let title: String
    let guide: String
    let action: String
    /// 고친 것이 있는지. 고치지 않았으면 다시 올릴 것이 없다.
    var isReady = true
    let warning: String?
    let isBusy: Bool
    let onPick: (PlanQuestion) -> Void
    /// 고치러 간다. 내가 확인할 차례일 때만 있다.
    var onEdit: (() -> Void)?
    /// 약속을 내린다. 없으면 그 단추를 보이지 않는다.
    var onClose: (() -> Void)?
    let onDone: () -> Void
    @State private var hint: String?
    @State private var asksClose = false
    /// 약속을 내리는 중. 기다리는 표시는 누른 단추 자리에서 돈다.
    @State private var isClosing = false
    var body: some View {
        TeamPage(title: title, subtitle: hint ?? guide, warning: warning) {
            VStack(spacing: 11) {
                Button { pick(.day) } label: { Letters(word: plan.hasWhen ? plan.bigWhen : bigLabel("언제"), axis: .horizontal) }
                    .buttonStyle(TapStyle(scale: 0.97, hasHaptic: false, bounce: 0))
                    .frame(minHeight: 72, maxHeight: 132)
                    .accessibilityLabel(tr("언제") + ", " + (plan.whenText ?? tr("날을 골라 주세요")))
                    .accessibilityHint(tr("눌러서 바꿔요"))
                let words = plan.whenWords(pick: pick) + plan.words(showsAll: true, pick: pick)
                PlanWords(items: words).modifier(PlanWords.Fit(items: words))
                Spacer(minLength: 0)
            }
            .disabled(isBusy)
        } footer: {
            OnboardingPrimaryButton(title: action, showsArrow: false, isBusy: isBusy && !isClosing, isReady: isReady, onNotReady: { hint = tr("바꾸고 싶은 글자를 눌러 주세요.") }, action: onDone)
                .disabled(isClosing)
            if let onEdit { QuietButton(title: tr("약속 수정하기"), action: onEdit).disabled(isBusy) }
            if let onClose {
                QuietButton(title: tr("약속 내리기")) { asksClose = true }
                    .opacity(isClosing ? 0 : 1)
                    .overlay { if isClosing { ProgressView() } }
                    .disabled(isBusy)
                    // 확인 창은 단추에 붙인다. iOS 26에서는 붙인 것을 가리키며 뜨는 말풍선이다.
                    .confirmationDialog(tr("약속을 내릴까요?"), isPresented: $asksClose, titleVisibility: .visible) {
                        Button(tr("약속 내리기"), role: .destructive) {
                            isClosing = true
                            onClose()
                        }
                        Button(tr("그대로 두기"), role: .cancel) {}
                    } message: {
                        Text(tr("다른 팀에게 더 보이지 않아요.\n친구와의 약속은 그대로예요."))
                    }
            }
        }
        .onChange(of: isBusy) { if !isBusy { isClosing = false } }
    }

    private func pick(_ question: PlanQuestion) {
        Haptic.select()
        onPick(question)
    }
}
