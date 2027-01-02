import SwiftUI
import UserNotifications

// 약속을 올리는 애니메이션(2026-12-19 사용자 요청)과, 올린 뒤에 머무는 내 팀의 메인 화면.

// MARK: - 약속 올리기

/// "약속 올리기"를 누르면 만나는 때가 한 글자씩 올라와 화면을 가득 채운다. 저장을 기다리는 동안 글자들이 번갈아 천천히 넓어지고,
/// 저장이 끝나면 그 글자가 그대로 줄어들어 다음 화면(PostedPlanView)의 제자리에 놓인다. 이어서 날짜, 동네, 할 것도 한 줄씩 똑같이 한다:
/// 남은 자리에 혼자 크게 나왔다가 제자리로 올라간다. 화면을 누르면 지금 줄이 바로 올라가고 다음 줄이 나온다
/// (2027-01-01 사용자: "월요일 6시만 단독으로 등장하는 그 애니메이션 있잖아 그걸 다른 요소들에도 넣어달라니까",
/// "월요일 6시 딱 올라가고 그 다음에 날짜 언제 딱 올라가고 이렇게 가야지 그리고 그때 화면 손가락으로 클릭해서 빨리빨리 넘어가게").
/// 진동: 글자가 들어올 때와 줄이 올라갈 때마다 톡, 저장이 끝나면 성공 진동(TeamFlowView.savePlan).
struct PlanLaunchView: View {
    /// 모이기, 한 줄씩 제자리로 올라가기, 다 올라가서 제목과 단추가 나타나기
    enum Phase { case gathering, lifting, landing }
    /// 만나는 때의 글자가 다 들어와 자리를 잡을 때까지 걸리는 시간과, 한 줄이 제자리로 올라가는 시간
    private static let gatherTime = 1.9
    private static let liftTime = 0.75
    /// 앞 줄이 올라가기 시작하고 다음 줄이 나오기까지. 올라가는 글자와 겹치지 않을 만큼 기다린다.
    private static let gap = 0.3
    /// 둘째 줄부터 글자가 한 자씩 들어오는 사이(Rise.at)
    private static let pace = 0.22

    let phase: Phase
    /// 만나는 때("토요일6시")
    let word: String
    /// 다음 화면에서 이 글자가 놓일 자리(화면 전체 좌표). 아직 모르면 위쪽 가운데로 간다.
    var spot: CGRect?
    /// 이어서 나올 줄들과, 낱말마다 다음 화면에서 놓일 자리
    var lines: [[PlanWords.Item]] = []
    var spots: [String: CGRect] = [:]
    /// 마지막 줄까지 다 올라갔다.
    let onLanded: () -> Void
    @Environment(\.accessibilityVoiceOverEnabled) private var isReading
    /// 기다리는 동안 번갈아 넓어지는 글자들. 1이면 홀수째, -1이면 짝수째가 넓다.
    @State private var sway: CGFloat = 0
    /// 제자리로 올라간 줄의 수
    @State private var step = 0
    @State private var began = Date.now
    /// 화면을 눌러 재촉했다.
    @State private var isHurried = false

    /// 큰 글자로 쓸 수 없는 긴 낱말이 낀 줄은 다음 화면에서 바로 나타난다.
    private var rows: [[PlanWords.Item]] { lines.filter { line in line.allSatisfy { spots[$0.id] != nil } } }

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size, top = proxy.safeAreaInsets.top, whole = size.height + top + proxy.safeAreaInsets.bottom
            let floor = whole - max(24, proxy.safeAreaInsets.bottom), rows = rows
            // 글자를 화면 끝까지 늘이면 읽기 어렵다. 읽히는 높이까지만 키우고 화면 가운데에 둔다.
            let room = floor - top - 74, tall = min(room, 360), width = size.width - VibePageMetrics.edge * 2
            let big = CGRect(x: VibePageMetrics.edge, y: top + 74 + (room - tall) * 0.42, width: width, height: tall)
            let head = spot ?? CGRect(x: big.minX, y: top + 130, width: width, height: 122)
            ZStack(alignment: .topLeading) {
                Group {
                    Text(tr("약속을 올리고 있어요")).font(.title3.weight(.bold)).opacity(phase == .gathering ? 1 : 0)
                    Text(tr("화면을 누르면 빨리 넘어가요")).font(.subheadline.weight(.medium)).opacity(phase == .lifting && !isHurried && step <= rows.count ? 1 : 0)
                }
                .frame(maxWidth: .infinity)
                .offset(y: top + 18)
                .animation(.easeInOut(duration: 0.45), value: phase)
                .animation(.easeInOut(duration: 0.3), value: isHurried || step > rows.count)

                // 다음 화면의 글자와 색이 같아서, 덮개를 걷을 때 색이 튀지 않는다.
                Carried(word: word, gap: 7, from: 0.2, pace: 0.3, frame: step > 0 ? head : big, sway: sway)
                ForEach(rows.indices, id: \.self) { index in
                    if step > index {
                        let row = rows[index], ceiling = (index == 0 ? head : spots[rows[index - 1][0].id] ?? head).maxY + 20
                        // 남은 자리에 혼자 크게 선다. 글자가 많은 줄은 실처럼 가늘어지지 않게 높이를 줄인다.
                        let count = row.reduce(0) { $0 + $1.word.count }, tall = min(floor - ceiling, 360, width / CGFloat(max(count, 1)) * 4.9)
                        let y = ceiling + (floor - ceiling - tall) * 0.4
                        ForEach(Array(row.enumerated()), id: \.element.id) { place, item in
                            let home = spots[item.id] ?? .zero, before = row[..<place].reduce(0) { $0 + $1.word.count }
                            Carried(word: item.word, gap: 5, from: Self.gap / 0.26 + Self.pace * Double(before), pace: Self.pace,
                                    frame: step > index + 1 ? home : CGRect(x: home.minX, y: y, width: home.width, height: tall))
                                .transition(.identity)
                        }
                    }
                }
            }
            .frame(width: size.width, height: whole, alignment: .topLeading)
            .ignoresSafeArea()
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: hurry)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tr("약속을 올리고 있어요"))
        .accessibilityAddTraits(.isModal)
        .task {
            // 저장이 실패해 이 화면이 걷히면(작업 취소) 남은 진동을 몰아서 내지 않고 바로 멈춘다.
            for index in word.indices.enumerated().map(\.offset) {
                guard (try? await Task.sleep(for: .milliseconds(index == 0 ? 220 : 90))) != nil else { return }
                UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: min(1, 0.45 + 0.09 * CGFloat(index)))
            }
        }
        // 저장을 기다리는 동안 숨 쉰다.
        .task(id: phase) {
            guard phase == .gathering else { return }
            while (try? await Task.sleep(for: .seconds(sway == 0 ? 1.4 : 1.7))) != nil {
                withAnimation(.timingCurve(0.45, 0, 0.35, 1, duration: 1.7)) { sway = sway == 1 ? -1 : 1 }
            }
        }
        // 한 줄이 다 나와 읽을 만하면 올려 보낸다. 눌러서 먼저 올라가면 기다리던 것은 그만둔다.
        .task(id: phase == .lifting ? step : -1) {
            guard phase == .lifting else { return }
            let wait = step > rows.count ? Self.liftTime * 0.8 : isReading ? 0 : step == 0 ? isHurried ? 0 : Self.gatherTime - Date.now.timeIntervalSince(began) : stay(rows[step - 1])
            if wait > 0 { guard (try? await Task.sleep(for: .seconds(wait))) != nil else { return } }
            if step > rows.count { onLanded() } else { lift() }
        }
    }

    /// 크게 서 있다가 제자리로 옮겨 가는 낱말. 자리와 크기를 매 순간 한 값으로 계산해서, 아직 들어오는 중인 글자와 이미 선 글자가
    /// 따로 움직이지 않고 한 덩어리로 올라간다.
    private struct Carried: View, Animatable {
        let word: String
        let gap: CGFloat
        let from: Double
        let pace: Double
        var frame: CGRect
        var sway: CGFloat = 0

        var animatableData: AnimatablePair<CGRect.AnimatableData, CGFloat> {
            get { .init(frame.animatableData, sway) }
            set { frame.animatableData = newValue.first; sway = newValue.second }
        }

        var body: some View {
            Letters(word: word, axis: .horizontal, weights: word.indices.enumerated().map { 1 + 0.3 * max(0, $0.offset % 2 == 0 ? sway : -sway) }, gap: gap, from: from, step: pace)
                .frame(width: frame.width, height: frame.height)
                .offset(x: frame.minX, y: frame.minY)
                .transaction { $0.animation = nil }
        }
    }

    /// 한 줄이 나오기 시작해 마지막 글자가 자리를 잡고, 잠깐 읽을 때까지
    private func stay(_ row: [PlanWords.Item]) -> Double { Self.gap + 0.8 + 0.26 * Self.pace * Double(row.reduce(0) { $0 + $1.word.count }) }

    /// 크게 서 있는 줄이 제자리로 올라가고, 그 아래에 다음 줄이 나온다.
    private func lift() {
        if step > 0 { UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: 0.9) }
        withAnimation(.timingCurve(0.5, 0, 0.2, 1, duration: Self.liftTime)) {
            step += 1
            sway = 0
        }
    }

    private func hurry() {
        guard phase != .landing else { return }
        isHurried = true
        if phase == .lifting, step <= rows.count { lift() }
    }
}

// MARK: - 올린 약속

/// 약속을 올린 뒤의 화면이자 내 팀의 메인. 만나는 때와 어디서·뭐 하고·누구와가 모두 큰 글자로 서서 약속 전체가 포스터 한 장이 된다(PlanWords).
/// 낱말을 누르면 바로 그 질문으로 가서 고친다 (2026-12-31 사용자: "정보가 더 밀도 있고 괜찮게 들어가면 좋겠음 그리고 저거 수정하는것도 더 직관적이게").
/// 두 사람이 모두 확인해야 다른 팀에게 보인다. 팀원의 확인을 기다리는 동안과 공개된 뒤는 제목과 바탕색으로 가른다.
/// 공개된 뒤에 할 일은 하나다: 맞는 팀을 둘러보고 신청하기. 신청이 오갔으면 그 소식이 밝은 칸으로 뜨고, 내가 답할 것이 있으면 그 칸이 먼저다.
/// 팀원의 이름은 적지 않는다. 팀원 프로필은 내 정보의 팀 관리에서 본다.
struct PostedPlanView: View {
    let plan: TeamPlan
    let mate: User?
    let approval: PlanApproval
    /// 고칠 칸을 바로 눌렀다.
    let onPick: (PlanQuestion) -> Void
    /// 한눈에 보며 고치는 화면으로 간다. 약속을 내리는 단추도 거기에 있다.
    let onEdit: () -> Void
    let onExplore: () -> Void
    /// 약속 올리는 화면이 아직 앞을 덮고 있다. 걷히면 그때 들어온다.
    var isArriving = false
    /// 큰 글자들이 아직 그 화면에 있다. 여기서는 자리만 잡아 두고, 그 화면이 걷힐 때 같은 글자를 같은 자리에서 이어받는다.
    var isCarried = false
    /// 만나는 때의 큰 글자가 놓이는 자리(화면 전체 좌표)
    var onSpot: (CGRect) -> Void = { _ in }
    /// 그 아래 낱말마다의 자리
    var onLineSpot: (String, CGRect) -> Void = { _, _ in }
    /// 보내고 받은 신청들의 소식 한마디(TeamSlot.applicationNews)
    var news: (team: CandidateTeam, text: String, needsMe: Bool)?
    var onNews: () -> Void = {}
    @Environment(\.accessibilityReduceMotion) private var calm
    @Environment(\.openURL) private var openURL
    @Environment(\.topSide) private var topSide
    /// 요일과 시각이 천천히 번갈아 넓어진다.
    @State private var front: Int?
    /// 약속을 올리는 화면에서 이어받은 큰 글자. 이미 제자리에 와 있어서 다시 들어오지 않는다. 팀원이 날을 골라 글자가 바뀌면 그때는 새로 들어온다.
    @State private var launched: String?
    /// 글씨가 커서 넘치는 화면을 아래로 내리는 중인지
    @State private var isLow = false
    private var alerts: UNAuthorizationStatus? { AlertsPermission.known }
    private var isPublished: Bool { approval == .published }
    /// 꺼져 있는 알림을 글 옆에서 켤 수 있게 할지. 확인을 기다리는 동안 아직 묻지 않았으면 아래 큰 단추가 그 일을 한다.
    private var asksAlerts: Bool { AlertsPermission.isOff && (isPublished || alerts == .denied) }
    private var when: String { plan.bigWhen }
    private var whenWeights: [CGFloat] {
        let letters = Array(when), day = letters.firstIndex(where: \.isNumber) ?? letters.count
        return letters.indices.map { front != nil && ($0 < day) == (front == 0) ? 1.24 : 1 }
    }

    var body: some View {
        GeometryReader { proxy in
            // 보통은 한 화면에 다 들어온다. 글씨를 아주 크게 쓰는 사람에게만 아래로 넘어간다.
            ScrollView {
                VStack(spacing: VibePageMetrics.gap) {
                    header.opacity(isArriving ? 0 : 1).animation(.easeInOut(duration: 0.5), value: isArriving)
                    // 새 소식은 무엇보다 먼저 보이게 맨 위에 둔다 (2026-12-31 사용자: "이건 최상단으로").
                    if !isArriving, let news { newsTile(news).padding(.bottom, 5) }
                    // 올리는 화면의 큰 글자가 이 자리로 줄어들어 온다. 다 오면 같은 글자가 여기서 이어받는다.
                    Color.clear
                        .frame(height: min(122, max(72, proxy.size.height * 0.18)))
                        .contentShape(Rectangle())
                        .onTapGesture { if !isArriving { pick(.day) } }
                        .overlay {
                            if !isArriving, !isCarried {
                                Letters(word: when, axis: .horizontal, weights: whenWeights, isStill: launched == when, step: PlanWords.step)
                            }
                        }
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { onSpot($0) }
                    // 날짜와 끝나는 때까지 모두 위의 때와 같은 큰 글자다. 아래 단추까지 한 덩어리로 채운다
                    // (2027-01-01 사용자: 작은 날짜 줄을 두고 "이 부분 우리 ui와 통일성이 안맞고 뭔가 구림 그리고 공간도 이상하고").
                    PlanWords(items: words, wave: front, from: wordsFrom, isStill: launched == when, isCarried: isCarried, onSpot: onLineSpot)
                        .modifier(PlanWords.Fit(items: words))
                        .padding(.top, 4)
                        .allowsHitTesting(!isArriving)
                        .onAppear { if isArriving { launched = when } }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, VibePageMetrics.edge)
                .padding(.bottom, 12)
                .frame(maxWidth: 480, minHeight: proxy.size.height)
                .frame(maxWidth: .infinity)
                .modifier(SlimsBars(isSlim: $isLow))
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(.hidden)
            .modifier(SoftEnds(top: 4, bottom: 12))
        }
        // 할 일은 늘 화면 아래에 보인다.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            action.dynamicTypeSize(...DynamicTypeSize.accessibility2)
                .environment(\.isSlim, isLow)
                .padding(.horizontal, VibePageMetrics.edge)
                .padding(.bottom, 12)
                .frame(maxWidth: 480)
                .rise(0.95)
                // 방금 올렸으면 단추는 글자가 다 올라간 뒤에 온다. 그동안에도 자리는 차지해서 글자들이 놓일 자리가 바뀌지 않는다.
                .opacity(isArriving ? 0 : 1)
                .offset(y: isArriving ? 26 : 0)
                .animation(.smooth(duration: 0.7), value: isArriving)
                .allowsHitTesting(!isArriving)
                .accessibilityHidden(isArriving)
        }
        .foregroundStyle(.white)
        .task { _ = await AlertsPermission.read() }
        .task(id: isArriving) {
            guard !isArriving, !calm else { return }
            // 숨 쉬듯 천천히. 끝에서 멈칫하지 않게 처음과 끝이 모두 완만한 곡선이다.
            while (try? await Task.sleep(for: .seconds(front == nil ? 2 : 4.8))) != nil {
                withAnimation(.timingCurve(0.45, 0, 0.35, 1, duration: 2.8)) { front = front == 0 ? 1 : 0 }
            }
        }
        .animation(.smooth(duration: 1.0), value: approval)
        .animation(.smooth(duration: 1.0), value: news?.text)
        .animation(.rState, value: alerts)
    }

    private var header: some View {
        VStack(spacing: 3) {
            VibeHeader(title: title, caption: news == nil && asksAlerts ? "" : subtitle, minHeight: 58, side: topSide)
            // 알림이 꺼져 있으면 "알려 드릴게요"가 거짓말이 된다. 켜는 길을 그 자리에 둔다.
            if news == nil, asksAlerts {
                Button { Task { _ = await AlertsPermission.change(from: alerts, openURL: openURL) } } label: {
                    (Text(subtitle.replacingOccurrences(of: "\n", with: " ") + " ").fontWeight(.medium) + Text(AlertsPermission.actionTitle).fontWeight(.bold).underline())
                        .font(.subheadline)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        // 글은 작아도 누르는 자리는 44pt가 넘는다.
                        .contentShape(Rectangle().inset(by: -14))
                }
                .buttonStyle(TapStyle(bounce: 0))
                .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                .accessibilityIdentifier("foundation-home-alerts-enable")
                .transition(.opacity)
            }
        }
        .padding(.top, 8)
        .padding(.bottom, 7)
    }

    private var title: String {
        // 날짜를 맡겼으면 무엇을 기다리는지 그대로 말한다.
        if !isPublished, plan.asksDay { return tr("\(mate?.name ?? tr("팀원")) 님이 날짜를 고르고 있어요") }
        return isPublished ? tr("약속이 공개 중이에요") : tr("\(mate?.name ?? tr("팀원")) 님의 확인을 기다려요")
    }

    /// 며칠 남았는지(날짜를 맡겼으면 고를 수 있는 날의 수)와 다음에 일어날 일. 소식이 와 있거나 오른쪽에 단추가 둘이라 좁으면(이미 받은 알림이 있다) 앞의 것만 적는다.
    private var subtitle: String {
        [plan.asksDay ? tr("\(plan.daysLeft.count)일 중에 고를 수 있어요") : left ?? "", news == nil && topSide < 60 ? promise : ""].filter { !$0.isEmpty }.joined(separator: "\n")
    }

    private var promise: String {
        let isOff = AlertsPermission.isOff
        if !isPublished, plan.asksDay { return isOff ? tr("고르면 바로 다른 팀에게 보여요.") : tr("고르면 알림으로 알려 드릴게요.") }
        if !isPublished { return isOff ? tr("확인하면 바로 다른 팀에게 보여요.") : tr("확인하면 알림으로 알려 드릴게요.") }
        return isOff ? tr("알림을 켜면 신청이 올 때 알려 드려요.") : tr("신청이 오면 알림으로 알려 드릴게요.")
    }

    // MARK: 올린 약속의 내용

    private func pick(_ question: PlanQuestion) {
        Haptic.select()
        onPick(question)
    }

    private var left: String? {
        guard let day = plan.day else { return nil }
        let calendar = Calendar.current
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: .now), to: calendar.startOfDay(for: day)).day ?? 0
        return days < 0 ? nil : days == 0 ? tr("오늘이에요") : days == 1 ? tr("내일이에요") : tr("\(days)일 남았어요")
    }

    private var words: [PlanWords.Item] { plan.whenWords(pick: pick) + plan.words(pick: pick) }
    /// 아래 줄들은 위의 "토요일6시"가 다 올라온 데서 이어진다.
    private var wordsFrom: Double { 0.2 + PlanWords.step * Double(when.count) }

    private func newsTile(_ news: (team: CandidateTeam, text: String, needsMe: Bool)) -> some View {
        Button(action: onNews) {
            TextTile(title: news.text, isLit: true)
        }
        .buttonStyle(TapStyle(scale: 0.98, bounce: 0))
        .accessibilityHint(tr("신청 현황을 봐요"))
        .transition(.opacity)
    }

    /// 고치기와 둘러보기를 나란히 둔다. 친구에게 초대를 보내는 화면의 아래쪽과 같은 짜임이다.
    private var action: some View {
        OnboardingButtonPair {
            Button(action: onEdit) { OnboardingSecondaryLabel(title: tr("약속 수정하기")) }.onboardingSecondaryButton()
            if isPublished {
                OnboardingPrimaryButton(title: tr("맞는 팀 둘러보기"), showsArrow: false, action: onExplore)
            } else if alerts == .notDetermined {
                OnboardingPrimaryButton(title: tr("알림 받기"), showsArrow: false) { Task { _ = await AlertsPermission.change(from: alerts, openURL: openURL) } }
            }
        }
        // 하나이던 단추가 둘이 되면 읽어 주기가 보는 "약속 수정하기"의 자리가 옛 너비로 남아 옆 단추와 겹친다. 묶음째 새로 만든다.
        .id(isPublished)
        .transition(.opacity)
    }
}

extension TeamPlan {
    /// 화면 너비를 채우는 만나는 때
    var bigWhen: String { startsAt?.bigWhen ?? (asksDay ? bigLabel("골라줘요") : "Reel") }
}

extension Date {
    /// "토요일6시", "SAT6PM"처럼 요일과 시각만 줄인 말. 칸이 좁아지지 않게 되도록 여덟 글자를 넘지 않는다.
    var bigWhen: String { bigWhen(in: AppLanguage.shared.locale) }

    /// "6시", "6시반", "6시15분"
    static func koreanHour(_ hour: Int, _ minute: Int) -> String {
        "\((hour + 11) % 12 + 1)시" + (minute == 0 ? "" : minute == 30 ? "반" : "\(minute)분")
    }

    func bigWhen(in locale: Locale) -> String { bigParts(in: locale).joined() }

    /// 요일과 시각을 따로: "토요일"과 "6시", "SAT"과 "6PM"
    func bigParts(in locale: Locale = AppLanguage.shared.locale) -> [String] {
        let calendar = Calendar.current, hour = calendar.component(.hour, from: self), minute = calendar.component(.minute, from: self)
        let language = locale.language.languageCode?.identifier, twelve = (hour + 11) % 12 + 1
        if language == "ko" {
            return [formatted(.dateTime.weekday(.wide).locale(locale)), Self.koreanHour(hour, minute)]
        }
        let day: String = switch language {
        // 베트남어의 줄임말은 "Thứ 3"처럼 숫자라 시각과 붙으면 헷갈리고, 태국어는 줄임말이 길다. 그 말에서 부르는 짧은 이름을 쓴다.
        case "vi": ["CN", "HAI", "BA", "TƯ", "NĂM", "SÁU", "BẢY"][calendar.component(.weekday, from: self) - 1]
        case "th": ["อา", "จ", "อ", "พ", "พฤ", "ศ", "ส"][calendar.component(.weekday, from: self) - 1]
        default: String(formatted(.dateTime.weekday(.abbreviated).locale(locale)).filter(\.isLetter).prefix(3)).uppercased()
        }
        let minutes = minute == 0 ? "" : ":" + String(format: "%02d", minute)
        // 숫자만 붙이면 "SUN18"이 18일로 읽힌다. 열두 시간으로 읽는 곳은 오전·오후를, 나머지는 그 말의 "시"를 붙인다.
        if locale.hourCycle == .oneToTwelve || locale.hourCycle == .zeroToEleven {
            if language == "zh" { return [day, (hour < 12 ? "上午" : "下午") + "\(twelve)" + (minute == 0 ? Self.hourMark(in: locale) : minutes)] }
            return [day, "\(twelve)" + minutes + (hour < 12 ? "AM" : "PM")]
        }
        return [day, "\(hour)" + (minute == 0 ? Self.hourMark(in: locale) : minutes)]
    }

    private static func hourMark(in locale: Locale) -> String {
        switch locale.language.languageCode?.identifier {
        case "ja": "時"
        case "zh": locale.language.script == .hanTraditional ? "點" : "点"
        case "de": "UHR"
        case "th": "น"
        default: "H"
        }
    }

    /// "1월2일", "JAN2"처럼 세로로 세우는 날짜
    var bigDay: String { bigDay(in: AppLanguage.shared.locale) }

    func bigDay(in locale: Locale) -> String {
        let calendar = Calendar.current, month = calendar.component(.month, from: self), day = calendar.component(.day, from: self)
        return switch locale.language.languageCode?.identifier {
        case "ko": "\(month)월\(day)일"
        case "ja", "zh": "\(month)月\(day)日"
        case "vi": "\(day)/\(month)"
        // 네 글자까지 둔다. 세 글자로 자르면 프랑스어의 6월과 7월이 같아진다.
        default: String(formatted(.dateTime.month(.abbreviated).locale(locale)).filter(\.isLetter).prefix(4)).uppercased() + "\(day)"
        }
    }
}

// MARK: - 팀원 프로필

/// 팀원의 프로필 카드를 보여 주는 창. 카드는 가입할 때 본 것과 같은 3D 카드다(눌러서 뒤집고 끌어서 돌린다).
struct TeammateProfileSheet: View {
    let mate: User?
    let service: OnboardingService
    @Environment(\.dismiss) private var dismiss
    @State private var info: ProfileCardInfo?
    @State private var warning: String?

    var body: some View {
        VStack(spacing: 14) {
            ZStack {
                if let info {
                    ProfileCard(info: info).transition(.opacity)
                } else if let warning {
                    OnboardingCaption(text: warning, isWarning: true)
                } else {
                    ProgressView().controlSize(.large)
                }
            }
            .frame(width: 320, height: 430)
            Button { dismiss() } label: { OnboardingSecondaryLabel(title: tr("닫기"), isWide: true) }
                .onboardingSecondaryButton()
        }
        .padding(.horizontal, 24)
        .padding(.top, 30)
        .padding(.bottom, 12)
        .presentationDetents([.height(570)])
        .presentationDragIndicator(.visible)
        .modifier(VibeSheet())
        .task {
            guard info == nil else { return }
            do {
                var card = try await service.teammateProfile()
                // 서버가 비워 준 것은 앱이 이미 아는 이름과 사진으로 채운다.
                if card.name.isEmpty { card.name = mate?.name ?? "" }
                if card.photo == nil { card.photo = mate?.photo }
                // 진동은 카드가 한 바퀴 돌아 앞면에 닿을 때 카드가 낸다.
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.3)) { info = card }
            } catch {
                guard !Task.isCancelled else { return }
                Haptic.warning()
                let failure = error.onboardingFailure
                warning = failure == .notConnected ? failure.message : tr("프로필을 불러오지 못했어요.")
            }
        }
    }
}
