import CoreLocation
import MapKit
import SwiftUI

// 팀 이름을 짓고 약속을 올리는 화면들 (2026-12-25 새 기획): 언제, 뭐 하고, 어디서, 어떤 팀. 한 화면에 질문 하나씩이다.
// 다 적은 약속을 한눈에 보고 고치는 화면(PlanReviewView)도 여기 있다.

// MARK: - 팀 이름

/// 팀 이름을 짓고, 원하면 팀 사진도 넣는다(2026-12-22 사용자: "팀 생성과정에서 프로필 추가할 수 있게"). 둘 다 나중에 TeamEditSheet에서 고친다.
struct TeamNameView: View {
    @Binding var team: TeamProfile
    let me: User
    let mate: User?
    let warning: String?
    let isBusy: Bool
    let onNext: () -> Void
    @FocusState private var isFocused: Bool
    @State private var hint: String?
    private var isReady: Bool { !team.name.trimmingCharacters(in: .whitespaces).isEmpty }

    /// 두 사람 이름으로 만든 예시. 누르면 그대로 들어간다. "와/과"는 이름의 받침에 따라 달라져서 쓰지 않는다.
    private var ideas: [String] {
        guard let mate, !me.name.isEmpty, !mate.name.isEmpty else { return [] }
        // "하늘지우"는 붙여 쓰지만, 로마자 이름은 띄어야 읽힌다("하늘 Kate").
        let gap = (me.name + mate.name).contains { $0.isASCII } ? " " : ""
        return [me.name + gap + mate.name, tr("\(me.name) & \(mate.name)"), mate.name + gap + me.name]
            // 길어서 다 들어가지 않는 예시는 빼고 보여 준다. 잘린 이름을 권하지 않는다.
            .filter { $0.count <= TeamProfile.nameLimit }
            .reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
    }

    var body: some View {
        TeamPage(title: tr("팀 이름을 지어 주세요"), subtitle: hint ?? tr("상대 팀에게 보여요. 나중에도 바꿀 수 있어요."), warning: warning) {
            VStack(spacing: 14) {
                BigInput(text: $team.name, placeholder: tr("팀 이름").replacingOccurrences(of: " ", with: ""), label: tr("팀 이름"), limit: TeamProfile.nameLimit, isFocused: $isFocused)
                    .frame(minHeight: 116, maxHeight: .infinity)
                    .onChange(of: team.name) { hint = nil }
                if !ideas.isEmpty, team.name.isEmpty {
                    ChipFlowLayout(spacing: 8) {
                        ForEach(ideas, id: \.self) { idea in
                            Button {
                                Haptic.select()
                                team.name = idea
                            } label: {
                                Text(idea).font(.subheadline.weight(.semibold))
                                    .padding(.horizontal, 16)
                                    .frame(minHeight: 44)
                                    .contentShape(Capsule())
                                    .onboardingGlass(in: Capsule())
                            }
                            .buttonStyle(TapStyle(bounce: 0))
                        }
                    }
                    .rise(0.8)
                    .transition(.opacity)
                }
                TeamPhotoField(photo: $team.photo, faces: [me.photo, mate?.photo], size: 34).rise(0.9)
            }
            .animation(.smooth(duration: 0.4), value: team.name.isEmpty)
            .disabled(isBusy)
        } footer: {
            OnboardingPrimaryButton(title: tr("다음"), isBusy: isBusy, isReady: isReady, onNotReady: { hint = tr("팀 이름을 적어 주세요.") }, action: onNext)
        }
        .onboardingFocus($isFocused)
    }
}

// MARK: - 언제

/// 친구와 잡은 약속에서 다른 팀과 같이 놀 시간을 고른다. 하루만 고르고, 시작과 끝은 바퀴로 맞춘다.
/// 날을 고르기 전에는 바퀴가 놓일 자리에 안내 글이 있다. 그래서 날을 눌러도 달력이 손가락 밑에서 움직이지 않는다.
struct PlanDayView: View {
    @Binding var plan: TeamPlan
    let mateName: String
    /// 아래 단추의 글. 처음 올릴 때는 "다음", 올린 약속을 고칠 때는 "완료"다.
    let action: String
    let onNext: () -> Void
    @Environment(\.vibe) private var vibe
    @State private var hint: String?

    private var guide: String {
        mateName.isEmpty ? tr("친구와 잡은 약속에서\n같이 놀 시간만 골라 주세요.") : tr("\(mateName) 님과 잡은 약속에서\n같이 놀 시간만 골라 주세요.")
    }

    var body: some View {
        // 오늘이 며칠인지 글로 적어 둔다 (2026-12-20 밤 사용자 요청). 달력의 첫 칸이 오늘이다.
        TeamPage(title: tr("언제 만날까요?"), subtitle: tr("오늘은 \(Date.now.formatted(.dateTime.month().day().weekday(.wide)))")) {
            VStack(spacing: VibePageMetrics.gap) {
                // 고르는 대로 만나는 때가 화면 너비를 채운다. 올린 뒤의 화면(PostedPlanView)에 보이는 글자와 같다.
                Letters(word: plan.day == nil ? poster("언제") : plan.bigWhen, axis: .horizontal, isClear: plan.day == nil ? Array(repeating: false, count: 20) : [], isLive: true)
                    .frame(minHeight: 84, maxHeight: 210)
                    .padding(.bottom, 5)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: 7), spacing: 5) {
                    ForEach(Array(TeamPlan.choices().enumerated()), id: \.element) { index, day in cell(day).rise(index < 7 ? 0.4 : 0.55) }
                }
                // 칸 크기가 정해져 있어서, 글자를 아주 크게 쓰는 설정에서는 숫자가 잘리지 않을 만큼만 커진다.
                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                VibeTile {
                    ZStack {
                        if plan.day == nil {
                            Text(hint ?? guide)
                                .font(.headline)
                                .minimumScaleFactor(0.6)
                                .multilineTextAlignment(.center)
                                .padding(16)
                                .transition(.opacity)
                        } else {
                            TimeRangeWheel(plan: $plan)
                                .frame(height: 148)
                                .background {
                                    // 가운데 줄의 자리. 시스템의 회색 막은 글자 위에 덮여 흰 글자를 탁하게 만들어서 글자 뒤에 따로 깐다.
                                    Capsule().fill((vibe ?? .violet).ground).frame(maxWidth: 320).frame(height: 36).accessibilityHidden(true)
                                }
                                .overlay { Text(verbatim: "~").font(.title3).allowsHitTesting(false).accessibilityHidden(true) }
                                .transition(.opacity)
                        }
                    }
                }
                // 글자를 아주 크게 쓰면 안내 글이 바퀴보다 길어진다. 그때는 자리가 늘어난다.
                .frame(minHeight: 156, maxHeight: 176)
                .fixedSize(horizontal: false, vertical: true)
                .rise(0.75)
            }
            .animation(.smooth(duration: 0.5), value: plan.day)
        } footer: {
            OnboardingPrimaryButton(title: action, showsArrow: action == tr("다음"), isReady: plan.day != nil, onNotReady: { hint = tr("만나는 날을 골라 주세요.") }) {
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
        .onAppear {
            // 지난 약속을 고치러 왔으면 날부터 다시 고른다.
            if let day = plan.day, !TeamPlan.choices().contains(day) { plan.day = nil }
            plan.settle()
        }
    }

    private func cell(_ day: Date) -> some View {
        let isOn = plan.day == day
        // 오늘 밤 늦게는 시작할 수 있는 시각이 남지 않는다.
        let isOpen = !TeamPlan.starts(on: day).isEmpty
        return Button {
            Haptic.select()
            hint = nil
            plan.day = day
            plan.settle()
        } label: {
            let tone = vibe ?? .blue, shape = RoundedRectangle(cornerRadius: 17, style: .continuous)
            VStack(spacing: 4) {
                Text(day.formatted(.dateTime.weekday(.narrow)))
                    .font(.caption.weight(.semibold))
                Text(verbatim: "\(Calendar.current.component(.day, from: day))")
                    .font(.title3.weight(.bold))
                    .monospacedDigit()
                    .minimumScaleFactor(0.7)
                    .lineLimit(1)
            }
            .foregroundStyle(isOn ? tone.deep : .white)
            .frame(maxWidth: .infinity, minHeight: 66)
            .background(isOn ? tone.ink : tone.well, in: shape)
            .contentShape(shape)
        }
        .buttonStyle(TapStyle(scale: 0.94, bounce: 0))
        .disabled(!isOpen)
        .opacity(isOpen ? 1 : 0.35)
        .accessibilityLabel(day.formatted(.dateTime.month().day().weekday(.wide)))
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// 시작과 끝을 한 줄에서 맞추는 시스템 바퀴. SwiftUI의 바퀴 둘을 나란히 놓으면 누르는 자리가 서로 겹쳐서, 두 칸짜리 바퀴 하나를 쓴다.
/// 시작을 옮기면 노는 길이는 그대로 두고 끝이 따라온다. 자정을 넘기면 끝에 "다음 날"이라고 적는다.
private struct TimeRangeWheel: UIViewRepresentable {
    @Binding var plan: TeamPlan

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
        context.coordinator.show(plan, in: picker)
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

        func show(_ plan: TeamPlan, in picker: UIPickerView) {
            guard let day = plan.day, day != self.day || plan.start != start || plan.length != length else { return }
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
            let time = date.formatted(date: .omitted, time: .shortened)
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

/// 넷이서 할 것을 고른다. 서버에 정해 둔 12가지에서 5개까지다. 칩은 가입할 때의 관심사 칩과 같은 것이다.
struct PlanActivityView: View {
    @Binding var picked: [MeetActivity]
    let action: String
    let onNext: () -> Void
    @State private var hint: String?

    /// 열두 칸이 모두 큰 글자로 들어갈 때만 큰 글자로 쓴다. 긴 말이 섞인 나라 말에서는 모두 굵은 보통 글자로 맞춘다.
    private var limit: Int { MeetActivity.allCases.allSatisfy { FitWord.fits($0.poster) } ? 5 : 0 }

    var body: some View {
        TeamPage(title: tr("넷이서 뭐 하고 놀까요?"), subtitle: hint ?? tr("5개까지 고를 수 있어요.")) {
            // 두 칸씩 여섯 줄. 고른 칸은 같은 줄에서 조금 넓어진다.
            VStack(spacing: VibePageMetrics.gap) {
                ForEach(Array(stride(from: 0, to: MeetActivity.allCases.count, by: 2)), id: \.self) { row in
                    GeometryReader { proxy in
                        let pair = Array(MeetActivity.allCases[row..<row + 2])
                        let frames = Letters.frames(count: 2, weights: pair.map { picked.contains($0) ? 1.28 : 1 }, axis: .horizontal, size: proxy.size, gap: VibePageMetrics.gap)
                        ZStack(alignment: .topLeading) {
                            ForEach(Array(pair.enumerated()), id: \.element) { index, item in
                                WordChoice(word: item.poster, label: item.title, isOn: picked.contains(item), inset: 14, limit: limit, at: 0.15 + Double(row) * 0.07) { toggle(item) }
                                    .frame(width: frames[index].width, height: frames[index].height)
                                    .offset(x: frames[index].minX)
                            }
                        }
                    }
                    .frame(minHeight: 60)
                }
            }
            .frame(maxHeight: 640)
        } footer: {
            OnboardingPrimaryButton(title: action, showsArrow: action == tr("다음"), isReady: !picked.isEmpty, onNotReady: { hint = tr("하나 이상 골라 주세요.") }, action: onNext)
        }
    }

    private func toggle(_ item: MeetActivity) {
        if let index = picked.firstIndex(of: item) {
            Haptic.light()
            hint = nil
            withAnimation(.smooth(duration: 0.6)) { _ = picked.remove(at: index) }
        } else if picked.count < TeamPlan.activityLimit {
            UIImpactFeedbackGenerator(style: .rigid).impactOccurred(intensity: 0.85)
            hint = nil
            withAnimation(.smooth(duration: 0.6)) { picked.append(item) }
        } else {
            Haptic.warning()
            hint = tr("5개를 다 골랐어요. 하나를 빼면 바꿀 수 있어요.")
        }
    }
}

// MARK: - 어디서

/// 만날 곳을 구·시·군 하나로 고른다 (2026-12-19 사용자 요청: "대략적인 약속 위치", "주거지 주변에서 만나기 옵션").
/// 사는 곳 근처 · 다른 동네 · 어디든, 셋 중 하나다. 서버는 구 이름만 받아서, 동네나 역 이름을 적으면 그곳의 구를 찾아 준다.
/// 지도는 고른 곳을 대략 보여 주기만 하고 움직일 수 없다.
struct PlanPlaceView: View {
    @Binding var place: MeetingPlace?
    /// 가입할 때 적은 내 동네(구 이름)와 그 자리. 없을 수도 있다.
    let home: String
    let homeCoordinate: CLLocationCoordinate2D?
    let action: String
    let onNext: () -> Void

    private enum Choice { case home, area, anywhere }
    @State private var choice: Choice?
    /// 입력칸에 적은 글자
    @State private var text = ""
    @State private var areaSpot: CLLocationCoordinate2D?
    /// 내 동네의 자리. 가입할 때 지도에서 찾아 둔 것이 없으면 이 화면에서 이름으로 찾는다.
    @State private var homeSpot: CLLocationCoordinate2D?
    @State private var camera: MapCameraPosition = .region(PlanPlaceView.seoul)
    @State private var hint: String?
    @State private var finder = AreaFinder()
    /// 고른 추천이 어느 구인지 지도에 묻는 중
    @State private var isAsking = false
    /// 고른 추천의 자리를 찾는 일. 다른 보기를 고르거나 다시 적거나 화면을 떠나면 그만둔다.
    @State private var asking: Task<Void, Never>?
    /// 지도의 추천에서 고른 이름. 새로 생긴 구라서 목록(Districts)에 없어도 그대로 받는다.
    @State private var suggested = ""
    @FocusState private var isFocused: Bool
    @Environment(\.vibe) private var vibe
    private var tone: Tone { vibe ?? .teal }

    private static let seoul = MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 37.5535, longitude: 126.9810),
        span: MKCoordinateSpan(latitudeDelta: 0.3, longitudeDelta: 0.3)
    )
    private static let textLimit = 20
    /// "다른 동네에서" 줄의 이름. 자판이 올라오면 이 줄부터 보이게 굴린다.
    private static let areaRow = "area"

    init(place: Binding<MeetingPlace?>, home: String, homeCoordinate: CLLocationCoordinate2D?, action: String, onNext: @escaping () -> Void) {
        _place = place
        self.home = Districts.all.contains(home) ? home : ""
        self.homeCoordinate = homeCoordinate
        self.action = action
        self.onNext = onNext
        // 돌아왔을 때 골라 둔 것을 다시 보여 준다. 처음이면 사는 곳을 골라 둔다.
        switch place.wrappedValue {
        case .area(let name, let latitude, let longitude) where name != self.home:
            _choice = State(initialValue: .area)
            _text = State(initialValue: Districts.shown(name))
            _suggested = State(initialValue: name)
            if let latitude, let longitude { _areaSpot = State(initialValue: CLLocationCoordinate2D(latitude: latitude, longitude: longitude)) }
        case .anywhere: _choice = State(initialValue: .anywhere)
        default: _choice = State(initialValue: self.home.isEmpty ? nil : .home)
        }
    }

    /// 적은 이름. 로마자로 적은 구 이름("mapo-gu")은 한국어 이름으로 바꿔 둔다.
    private var typed: String { Districts.stored(text.trimmingCharacters(in: .whitespaces)) }
    /// 적은 글자가 구·시·군 이름인지. 아니면 그곳이 어느 구인지 찾아서 추천한다.
    private var isNamed: Bool { isDistrict(typed) }
    private func isDistrict(_ name: String) -> Bool { !name.isEmpty && (Districts.all.contains(name) || name == suggested) }
    /// 지도에 동그라미로 표시할 자리
    private var spot: CLLocationCoordinate2D? {
        switch choice {
        case .home: homeSpot
        case .area: areaSpot
        case .anywhere, nil: nil
        }
    }

    private static var guide: String { tr("상대 팀에게는 구 이름만 보여요.\n정확한 장소는 만남이 정해진 뒤에 골라요.") }

    var body: some View {
        // 동네를 적는 중이면 까닭을 입력칸 바로 아래에 적는다. 화면 아래의 안내 글은 자판과 단추 뒤에 있다.
        TeamPage(title: tr("어디서 만날까요?"), subtitle: choice == .area ? Self.guide : hint ?? Self.guide, keeps: Self.areaRow) {
            VStack(spacing: VibePageMetrics.gap) {
                // 지도가 화면 끝까지 보이는 자리
                Color.clear.frame(minHeight: isFocused ? 0 : 150, maxHeight: .infinity).allowsHitTesting(false)
                if !home.isEmpty { row(.home, title: tr("사는 곳 근처에서"), detail: Districts.shown(home)) }
                row(.area, title: tr("다른 동네에서"), detail: tr("동네나 역 이름으로 찾아요.")).id(Self.areaRow)
                if choice == .area {
                    field.transition(.opacity)
                    if let hint {
                        Text(hint)
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(tone.deep)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 18)
                            .padding(.vertical, 10)
                            .background(.white, in: Capsule())
                            .transition(.opacity)
                    }
                    if !guesses.isEmpty { chips.transition(.opacity) }
                }
                row(.anywhere, title: tr("어디든 좋아요"), detail: tr("지역을 가리지 않아요."))
            }
            .animation(.smooth(duration: 0.45), value: choice)
            .animation(.smooth(duration: 0.35), value: hint)
        } footer: {
            OnboardingPrimaryButton(title: action, showsArrow: action == tr("다음"), isBusy: isAsking, isReady: place != nil, onNotReady: explain) {
                isFocused = false
                onNext()
            }
        }
        // 지도는 화면 끝까지 채운다 (2026-12-31 사용자: "지도 전체화면 꽉채워야지 전처럼").
        .background { map.overlay(alignment: .top) { MapWash() }.ignoresSafeArea() }
        .onAppear { if place == nil, choice == .home { save() } }
        .task {
            homeSpot = homeCoordinate
            moveMap(animated: false)
            // 찾는 사이에 다음 화면으로 넘어갔으면, 늦게 온 결과로 새로 고른 값을 덮지 않는다.
            guard homeSpot == nil, !home.isEmpty, let found = await Self.locate(home, near: nil), !Task.isCancelled else { return }
            homeSpot = found
            if choice == .home { save() }
            if choice != .area { moveMap() }
        }
        // 다른 보기를 골랐다가 돌아와도 다시 찾도록, 적은 이름과 고른 보기를 함께 본다.
        .task(id: "\(choice == .area)|\(typed)") { await findArea() }
        .onDisappear(perform: stopAsking)
    }

    private var map: some View {
        Map(position: $camera, interactionModes: []) {
            if let spot {
                MapCircle(center: spot, radius: 2_600)
                    .foregroundStyle(tone.ground.opacity(0.16))
                    .stroke(tone.ground, lineWidth: 3)
                if let name = place?.title {
                    Annotation("", coordinate: spot) {
                        Text(name)
                            .font(.title3.weight(.heavy))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 20)
                            .padding(.vertical, 12)
                            .background(tone.ground, in: Capsule())
                    }
                    .annotationTitles(.hidden)
                }
            }
        }
        .mapStyle(.standard(pointsOfInterest: .excludingAll))
        .mapControlVisibility(.hidden)
        .environment(\.colorScheme, .light)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func row(_ target: Choice, title: String, detail: String) -> some View {
        let isOn = choice == target
        return Button {
            Haptic.select()
            select(target)
        } label: {
            TextTile(title: title, detail: detail, symbol: isOn ? "checkmark" : "", isLit: isOn)
        }
        .buttonStyle(TapStyle(scale: 0.98, bounce: 0))
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .rise(target == .home ? 0.5 : target == .area ? 0.65 : 0.8)
    }

    private var field: some View {
        TextField("", text: $text, prompt: Text(tr("동네나 역 이름, 예: 성수")).foregroundStyle(tone.deep.opacity(0.7)))
            .accessibilityLabel(tr("동네나 역 이름, 예: 성수"))
            .autocorrectionDisabled()
            .submitLabel(.done)
            .focused($isFocused)
            .onSubmit { if place == nil { explain() } }
            .font(.headline)
            .foregroundStyle(tone.deep)
            .tint(tone.deep)
            .padding(.horizontal, 20)
            .frame(minHeight: 56)
            .background(.white, in: Capsule())
            .onChange(of: text) { _, new in
                if new.count > Self.textLimit { text = String(new.prefix(Self.textLimit)) }
                hint = nil
                let name = Districts.stored(String(new.prefix(Self.textLimit)).trimmingCharacters(in: .whitespaces))
                // 추천을 눌러 들어온 이름이면 찾아 둔 자리를 그대로 둔다.
                if case .area(let saved, _, _) = place, saved == name { return }
                stopAsking()
                finder.look(for: isDistrict(name) ? "" : name, near: homeSpot ?? Self.seoul.center)
                areaSpot = nil
                if choice == .area { save() }
            }
    }

    /// 적는 동안 뜨는 추천. 구 이름을 다 적었으면 나오지 않는다. 서울의 구는 지도에 묻지 않고 바로 보여 준다.
    private var guesses: [AreaFinder.Guess] {
        guard choice == .area, !typed.isEmpty, !isNamed else { return [] }
        let known = Districts.seoul(startingWith: typed).map { AreaFinder.Guess(district: $0) }
        return Array((known + finder.guesses.filter { guess in !known.contains { $0.name == guess.name } }).prefix(AreaFinder.limit))
    }

    private var chips: some View {
        ChipFlowLayout(spacing: 8) {
            ForEach(guesses) { guess in
                Button { pick(guess) } label: {
                    VStack(spacing: 1) {
                        Text(guess.name).font(.subheadline.weight(.bold))
                        if !guess.detail.isEmpty {
                            Text(guess.detail).font(.caption2.weight(.medium)).lineLimit(1).frame(maxWidth: 220)
                        }
                    }
                    .foregroundStyle(tone.deep)
                    .fixedSize()
                    .padding(.horizontal, 16)
                    .frame(minHeight: 46)
                    .contentShape(Capsule())
                    .background(tone.ink, in: Capsule())
                }
                .buttonStyle(TapStyle(hasHaptic: false))
                .accessibilityLabel(guess.detail.isEmpty ? guess.name : guess.name + ", " + guess.detail)
            }
        }
        .frame(maxWidth: .infinity)
        .disabled(isAsking)
        .animation(.rState, value: guesses)
    }

    // MARK: 동작

    private func select(_ target: Choice) {
        stopAsking()
        hint = nil
        choice = target
        isFocused = target == .area && typed.isEmpty
        save()
        moveMap()
    }

    /// 고른 보기와 적은 이름을 약속에 적는다. 아직 구 이름이 아니면 비워 둬서 다음으로 넘어가지 못한다.
    private func save() {
        switch choice {
        case .home: place = .area(name: home, latitude: homeSpot?.latitude, longitude: homeSpot?.longitude)
        case .area: place = isNamed ? .area(name: typed, latitude: areaSpot?.latitude, longitude: areaSpot?.longitude) : nil
        case .anywhere: place = .anywhere
        case nil: place = nil
        }
    }

    private func pick(_ guess: AreaFinder.Guess) {
        Haptic.select()
        hint = nil
        isFocused = false
        if let district = guess.district { write(district, at: nil) }
        isAsking = guess.district == nil
        let before = text
        asking = Task {
            defer { if !Task.isCancelled { isAsking = false } }
            // 고른 곳의 자리를 찾는다. 지도가 구 이름을 한글로 주지 않았으면(휴대폰 언어가 다를 때) 그 자리로 구 이름을 묻는다.
            let found = await finder.locate(guess)
            var district = guess.district
            if district == nil, let found { district = try? await RegionLocator.district(at: CLLocation(latitude: found.latitude, longitude: found.longitude)) }
            // 찾는 사이에 다시 적었거나 다른 보기를 골랐으면 버린다.
            guard !Task.isCancelled, choice == .area, text == before else { return }
            guard let district else { Haptic.warning(); hint = Self.format; return }
            write(district, at: found)
        }
    }

    private func stopAsking() {
        asking?.cancel()
        isAsking = false
    }

    private func write(_ district: String, at found: CLLocationCoordinate2D?) {
        suggested = district
        areaSpot = found
        place = .area(name: district, latitude: found?.latitude, longitude: found?.longitude)
        text = Districts.shown(district)
        if found != nil { moveMap() }
    }

    private static var format: String { tr("구·시·군까지 한 단어로 적어 주세요. 예: 마포구") }

    /// 아직 넘어갈 수 없는 까닭
    private func explain() {
        guard choice == .area else { hint = tr("만날 곳을 골라 주세요."); return }
        hint = typed.isEmpty ? tr("동네 이름을 적어 주세요.")
            : OnboardingModel.isBroadRegion(typed) ? tr("조금 넓어요! 구 이름으로 적어 주세요. 예: 마포구")
            : guesses.isEmpty ? Self.format : tr("입력칸 아래에서 골라 주세요.")
        if guesses.isEmpty { isFocused = true }
    }

    private func moveMap(animated: Bool = true) {
        let region: MKCoordinateRegion
        if let spot {
            // 아래의 칸들에 가리지 않게 동그라미를 화면 가운데보다 조금 위에 둔다. 이름을 적는 칸이 더 있으면 그만큼 더 올린다.
            let lift = (choice == .area ? 3_000.0 : 1_400.0) / 111_000
            region = MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: spot.latitude - lift, longitude: spot.longitude), latitudinalMeters: 11_000, longitudinalMeters: 11_000)
        } else if choice == .anywhere, let homeSpot {
            region = MKCoordinateRegion(center: homeSpot, latitudinalMeters: 42_000, longitudinalMeters: 42_000)
        } else {
            region = homeSpot.map { MKCoordinateRegion(center: $0, latitudinalMeters: 30_000, longitudinalMeters: 30_000) } ?? Self.seoul
        }
        if animated {
            withAnimation(.smooth(duration: 0.9)) { camera = .region(region) }
        } else {
            camera = .region(region)
        }
    }

    /// 적은 구를 지도에서 찾는다. 못 찾아도 이름만으로 올릴 수 있다.
    private func findArea() async {
        let name = typed
        guard choice == .area, isNamed, areaSpot == nil else { return }
        try? await Task.sleep(for: .milliseconds(500))
        guard !Task.isCancelled, let found = await Self.locate(name, near: homeSpot) else { return }
        // 찾는 사이에 이름이 바뀌었거나 다른 보기를 골랐으면 늦게 온 결과는 버린다.
        guard !Task.isCancelled, typed == name, choice == .area, areaSpot == nil else { return }
        areaSpot = found
        save()
        moveMap()
    }

    /// 구 이름으로 지도에서 자리를 찾는다. 다른 도시에도 있는 이름(중구, 강서구)은 서울부터 찾는다.
    private static func locate(_ name: String, near: CLLocationCoordinate2D?) async -> CLLocationCoordinate2D? {
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = RegionStepView.seoulDistricts.contains(name) ? "서울특별시 " + name : name
        request.region = MKCoordinateRegion(center: near ?? seoul.center, latitudinalMeters: 80_000, longitudinalMeters: 80_000)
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
        TeamPage(title: tr("어떤 팀을 만날까요?"), subtitle: tr("서로의 조건이 맞는 팀끼리만 보여요."), warning: warning) {
            GeometryReader { proxy in
                let choices: [TeamMix?] = [nil] + TeamMix.allCases
                let frames = Letters.frames(count: choices.count, weights: choices.map { isOn($0) ? 1.4 : 1 }, axis: .vertical, size: proxy.size, gap: VibePageMetrics.gap)
                ZStack(alignment: .topLeading) {
                    ForEach(Array(choices.enumerated()), id: \.offset) { index, mix in
                        WordChoice(word: mix.poster, label: mix?.title ?? tr("상관없어요"), isOn: isOn(mix), inset: 20, limit: 8, at: Double(index) * 0.25) { pick(mix) }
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
        case nil: Reel.poster("누구나")
        case .women: Reel.poster("여자둘")
        case .mixed: Reel.poster("남녀둘")
        case .men: Reel.poster("남자둘")
        }
    }
}

extension MeetActivity {
    /// 칸을 채우는 큰 낱말. 우리말 이름은 짧아서 그대로 쓴다.
    var poster: String {
        self == .exercise && Locale.current.language.languageCode?.identifier == "ko" ? title : title.replacingOccurrences(of: " ", with: title.count < 6 ? "" : " ")
    }
}

// MARK: - 약속 살펴보기

/// 약속을 이루는 네 가지 질문
enum PlanQuestion: CaseIterable, Identifiable {
    case day, activity, place, people
    var id: Self { self }
}

/// 올린 약속을 한눈에 보는 화면. 줄을 누르면 그 질문으로 가서 고친다. 두 곳에서 쓴다:
/// 팀원이 올린 약속을 내가 확인할 때("공개하기")와, 우리 약속을 고칠 때("다시 올리기", "약속 내리기").
struct PlanReviewView: View {
    let plan: TeamPlan
    let title: String
    let guide: String
    /// 약속을 올린 팀원. 내가 확인할 차례일 때만 얼굴을 보여 준다.
    var mate: User?
    let action: String
    /// 고친 것이 있는지. 고치지 않았으면 다시 올릴 것이 없다.
    var isReady = true
    let warning: String?
    let isBusy: Bool
    let onPick: (PlanQuestion) -> Void
    /// 약속을 내린다. 없으면 그 단추를 보이지 않는다.
    var onClose: (() -> Void)?
    let onDone: () -> Void
    @State private var hint: String?
    @State private var asksClose = false
    /// 약속을 내리는 중. 기다리는 표시는 누른 단추 자리에서 돈다.
    @State private var isClosing = false
    var body: some View {
        TeamPage(title: title, subtitle: hint ?? guide, warning: warning) {
            // 네 가지 답이 화면을 채운다. 칸을 누르면 그 질문으로 가서 고친다.
            GeometryReader { proxy in
                let questions = PlanQuestion.allCases
                let frames = Letters.frames(count: questions.count, weights: [1.35, 1, 1, 1], axis: .vertical, size: proxy.size, gap: VibePageMetrics.gap)
                ZStack(alignment: .topLeading) {
                    ForEach(Array(questions.enumerated()), id: \.element) { index, question in
                        Button {
                            Haptic.select()
                            onPick(question)
                        } label: { tile(question) }
                            .buttonStyle(TapStyle(scale: 0.98, hasHaptic: false, bounce: 0))
                            .accessibilityLabel([name(question), text(question), question == .day ? plan.timeText : nil].compactMap(\.self).joined(separator: ", "))
                            .accessibilityHint(tr("눌러서 바꿔요"))
                            .frame(width: frames[index].width, height: frames[index].height)
                            .rise(Double(index) * 0.27, distance: 84)
                            .offset(y: frames[index].minY)
                    }
                }
            }
            .frame(minHeight: 410, maxHeight: 640)
            .disabled(isBusy)
        } footer: {
            OnboardingPrimaryButton(title: action, showsArrow: false, isBusy: isBusy && !isClosing, isReady: isReady, onNotReady: { hint = tr("바꾸고 싶은 칸을 눌러 주세요.") }, action: onDone)
                .disabled(isClosing)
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

    /// 답 하나의 칸. 작은 글이 정확한 답이고, 그 아래 큰 낱말이 한눈에 읽힌다.
    private func tile(_ question: PlanQuestion) -> some View {
        VibeTile {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 9) {
                    Text(question == .day ? plan.whenText ?? text(question) : text(question))
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    FitWord(word: word(question), limit: question == .day ? 8 : question == .place && !Districts.usesKorean ? 10 : 5, widest: 104)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                TileMark(symbol: "chevron.right")
            }
            .padding(.leading, 20)
            .padding(.trailing, 14)
            .padding(.vertical, 15)
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    private func word(_ question: PlanQuestion) -> String {
        switch question {
        case .day: plan.day == nil ? poster("언제") : plan.bigWhen
        case .activity: plan.activities.first?.poster ?? ""
        case .place: if case .area(let name, _, _) = plan.place { Districts.short(name) } else { poster("어디든") }
        case .people: plan.mixes.count > 1 ? plan.mixText : plan.mixes.first.poster
        }
    }

    /// 읽어 주기에서 먼저 들리는 칸의 이름
    private func name(_ question: PlanQuestion) -> String {
        switch question {
        case .day: tr("언제")
        case .activity: tr("할 것")
        case .place: tr("어디서")
        case .people: tr("만날 팀")
        }
    }

    private func text(_ question: PlanQuestion) -> String {
        switch question {
        case .day: plan.dayText ?? tr("날을 골라 주세요")
        case .activity: plan.activities.map(\.title).dotted()
        case .place: plan.place?.title ?? tr("어디든 좋아요")
        case .people: plan.mixText
        }
    }
}
