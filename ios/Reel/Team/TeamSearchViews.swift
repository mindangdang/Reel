import SwiftUI
import UserNotifications

// 약속을 올리는 애니메이션(2026-12-19 사용자 요청)과, 올린 뒤에 머무는 내 팀의 메인 화면.

// MARK: - 약속 올리기

/// "약속 올리기"를 누르면 만나는 때가 한 글자씩 올라와 화면을 가득 채운다. 저장을 기다리는 동안 글자들이 번갈아 천천히 넓어지고,
/// 저장이 끝나면 그 글자가 그대로 줄어들어 다음 화면(PostedPlanView)의 제자리에 놓인다. 같은 글자가 끊기지 않고 이어진다.
/// 진동: 글자가 들어올 때마다 톡, 제자리로 갈 때 성공 진동(TeamFlowView.savePlan).
struct PlanLaunchView: View {
    enum Phase { case gathering, lifting }
    /// 글자가 다 들어와 자리를 잡을 때까지 걸리는 시간과 제자리로 줄어드는 시간
    static let gatherTime = 1.9
    static let liftTime = 1.0

    let phase: Phase
    /// 만나는 때("토요일6시")
    let word: String
    /// 다음 화면에서 이 글자가 놓일 자리(화면 전체 좌표). 아직 모르면 위쪽 가운데로 간다.
    var spot: CGRect?
    @Environment(\.accessibilityReduceMotion) private var calm
    @State private var front: Int?

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size, top = proxy.safeAreaInsets.top, whole = size.height + top + proxy.safeAreaInsets.bottom
            let isLifting = phase == .lifting
            // 글자를 화면 끝까지 늘이면 읽기 어렵다. 읽히는 높이까지만 키우고 화면 가운데에 둔다.
            let room = whole - top - 74 - max(24, proxy.safeAreaInsets.bottom), tall = min(room, 360)
            let big = CGRect(x: VibePageMetrics.edge, y: top + 74 + (room - tall) * 0.42, width: size.width - VibePageMetrics.edge * 2, height: tall)
            let frame = isLifting ? spot ?? CGRect(x: big.minX, y: top + 130, width: big.width, height: 122) : big
            ZStack(alignment: .topLeading) {
                Text(tr("약속을 올리고 있어요"))
                    .font(.title3.weight(.bold))
                    .frame(maxWidth: .infinity)
                    .offset(y: top + 18)
                    .opacity(isLifting ? 0 : 1)
                Letters(word: word, axis: .horizontal, weights: Array(word).indices.map { front != nil && $0 % 2 == front ? 1.3 : 1 },
                        // 다음 화면의 글자와 색이 같아서, 덮개를 걷을 때 색이 튀지 않는다.
                        isClear: [])
                    .frame(width: frame.width, height: frame.height)
                    .offset(x: frame.minX, y: frame.minY)
            }
            .frame(width: size.width, height: whole, alignment: .topLeading)
            .ignoresSafeArea()
        }
        .animation(calm ? .easeOut(duration: 0.3) : .timingCurve(0.5, 0, 0.2, 1, duration: Self.liftTime), value: phase)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tr("약속을 올리고 있어요"))
        .accessibilityAddTraits(.isModal)
        .onChange(of: phase) { withAnimation(.smooth(duration: 0.8)) { front = nil } }
        .task {
            // 저장이 실패해 이 화면이 걷히면(작업 취소) 남은 진동을 몰아서 내지 않고 바로 멈춘다.
            for index in word.indices.enumerated().map(\.offset) {
                guard (try? await Task.sleep(for: .milliseconds(index == 0 ? 220 : 90))) != nil else { return }
                UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: min(1, 0.45 + 0.09 * CGFloat(index)))
            }
            guard !calm else { return }
            while (try? await Task.sleep(for: .seconds(front == nil ? 0.9 : 1.7))) != nil, phase == .gathering {
                withAnimation(.timingCurve(0.45, 0, 0.35, 1, duration: 1.7)) { front = front == 0 ? 1 : 0 }
            }
        }
    }
}

// MARK: - 올린 약속

/// 약속을 올린 뒤의 화면이자 내 팀의 메인. 만나는 때와 어디서·뭐 하고·누구와가 모두 큰 글자로 서서 약속 전체가 포스터 한 장이 된다(PlanWords).
/// 낱말을 누르면 바로 그 질문으로 가서 고친다 (2026-12-31 사용자: "정보가 더 밀도 있고 괜찮게 들어가면 좋겠음 그리고 저거 수정하는것도 더 직관적이게").
/// 두 사람이 모두 확인해야 다른 팀에게 보인다. 팀원의 확인을 기다리는 동안과 공개된 뒤는 제목과 바탕색으로 가른다.
/// 공개된 뒤에 할 일은 하나다: 맞는 팀을 둘러보고 신청하기. 신청이 오갔으면 그 소식이 밝은 칸으로 뜨고, 내가 답할 것이 있으면 그 칸이 먼저다.
/// 팀원의 이름을 누르면 팀원 프로필이 열린다.
struct PostedPlanView: View {
    let team: TeamProfile
    let plan: TeamPlan
    let me: User
    let mate: User?
    let approval: PlanApproval
    /// 고칠 칸을 바로 눌렀다.
    let onPick: (PlanQuestion) -> Void
    /// 한눈에 보며 고치는 화면으로 간다. 약속을 내리는 단추도 거기에 있다.
    let onEdit: () -> Void
    let onMate: () -> Void
    let onExplore: () -> Void
    /// 약속 올리는 화면이 아직 앞을 덮고 있다. 걷히면 그때 들어온다.
    var isArriving = false
    /// 만나는 때의 큰 글자가 놓이는 자리(화면 전체 좌표)
    var onSpot: (CGRect) -> Void = { _ in }
    /// 보내고 받은 신청들의 소식 한마디(TeamSlot.applicationNews)
    var news: (team: CandidateTeam, text: String, needsMe: Bool)?
    var onNews: () -> Void = {}
    @Environment(\.accessibilityReduceMotion) private var calm
    @Environment(\.openURL) private var openURL
    @Environment(\.dynamicTypeSize) private var typeSize
    /// 요일과 시각이 천천히 번갈아 넓어진다.
    @State private var front: Int?
    /// 약속을 올리는 화면에서 이어받은 큰 글자. 이미 제자리에 와 있어서 다시 들어오지 않는다. 팀원이 날을 골라 글자가 바뀌면 그때는 새로 들어온다.
    @State private var launched: String?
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
                    if !isArriving, let news { newsTile(news) }
                    // 올리는 화면의 큰 글자가 이 자리로 줄어들어 온다. 다 오면 같은 글자가 여기서 이어받는다.
                    Color.clear
                        .frame(height: min(122, max(72, proxy.size.height * 0.18)))
                        .contentShape(Rectangle())
                        .onTapGesture { if !isArriving { pick(.day) } }
                        .overlay {
                            if !isArriving {
                                Letters(word: when, axis: .horizontal, weights: whenWeights, isStill: launched == when)
                            }
                        }
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { onSpot($0) }
                    if isArriving {
                        Color.clear.frame(maxHeight: .infinity).onAppear { launched = when }
                    } else {
                        // 큰 글자들은 위의 때와 한 덩어리로 이어진다. 정확한 날짜 같은 작은 글은 그 아래에 모은다.
                        PlanWords(items: words, wave: front).frame(minHeight: typeSize.isAccessibilitySize ? nil : 236, maxHeight: .infinity).padding(.top, 4)
                        countdown.rise(0.9)
                    }
                }
                .padding(.horizontal, VibePageMetrics.edge)
                .padding(.bottom, 12)
                .frame(maxWidth: 480, minHeight: proxy.size.height)
                .frame(maxWidth: .infinity)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(.hidden)
            .modifier(SoftEnds(top: 4, bottom: 12))
        }
        // 할 일은 늘 화면 아래에 보인다.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !isArriving {
                action.dynamicTypeSize(...DynamicTypeSize.accessibility2)
                    .padding(.horizontal, VibePageMetrics.edge)
                    .padding(.bottom, 12)
                    .frame(maxWidth: 480)
                    .rise(0.95)
            }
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
            VibeHeader(title: title, caption: news != nil || asksAlerts ? "" : subtitle, minHeight: 28, side: 0)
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
        .padding(.top, 6)
        .padding(.bottom, 7)
    }

    private var title: String {
        // 날짜를 맡겼으면 무엇을 기다리는지 그대로 말한다.
        if !isPublished, plan.asksDay { return tr("\(mate?.name ?? tr("팀원")) 님이 날짜를 고르고 있어요") }
        return isPublished ? tr("약속이 공개 중이에요") : tr("\(mate?.name ?? tr("팀원")) 님의 확인을\n기다리고 있어요").replacingOccurrences(of: "\n", with: " ")
    }

    private var subtitle: String {
        let isOff = AlertsPermission.isOff
        if !isPublished, plan.asksDay { return isOff ? tr("고르면 바로 다른 팀에게 보여요.") : tr("고르면 바로 다른 팀에게 보여요.\n그때 알림으로 알려 드릴게요.") }
        if !isPublished { return isOff ? tr("확인하면 바로 다른 팀에게 보여요.") : tr("확인하면 바로 다른 팀에게 보여요.\n그때 알림으로 알려 드릴게요.") }
        return isOff ? tr("알림을 켜면 신청이 올 때 알려 드려요.") : tr("신청이 오면 알림으로 알려 드릴게요.")
    }

    // MARK: 올린 약속의 내용

    private func pick(_ question: PlanQuestion) {
        Haptic.select()
        onPick(question)
    }

    /// 정확한 날짜와 동네, 며칠 남았는지, 고치기. 큰 글자는 요일과 시각만, 그것도 영어로 말해서 정확한 날짜는 여기 적는다.
    private var countdown: some View {
        HStack(alignment: .center, spacing: 10) {
            Button { pick(.day) } label: {
                VStack(alignment: .leading, spacing: 1) {
                    Text((plan.asksDay ? plan.timeText : plan.whenText) ?? "").font(.subheadline.weight(.bold))
                    // 날짜를 맡겼으면 정해 둔 시간대와, 며칠 남았는지 대신 열어 둔 날의 수를 적는다.
                    let more = plan.asksDay ? tr("\(plan.daysLeft.count)일 중에 고를 수 있어요") : left ?? ""
                    if !more.isEmpty { Text(more).font(.footnote.weight(.semibold)).opacity(0.85) }
                }
                .lineLimit(2)
                .minimumScaleFactor(0.8)
                .multilineTextAlignment(.leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(TapStyle(hasHaptic: false, bounce: 0))
            .accessibilityHint(tr("눌러서 바꿔요"))
            Spacer(minLength: 0)
            Button(action: onEdit) {
                Text(tr("약속 수정하기"))
                    .font(.footnote.weight(.bold))
                    .padding(.horizontal, 14)
                    .frame(minHeight: 34)
                    .modifier(ClearGlass(shape: Capsule()))
                    .contentShape(Rectangle().inset(by: -6))
            }
            .buttonStyle(TapStyle(bounce: 0))
            .fixedSize()
        }
        .padding(.top, 9)
        .padding(.bottom, 2)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    private var left: String? {
        guard let day = plan.day else { return nil }
        let calendar = Calendar.current
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: .now), to: calendar.startOfDay(for: day)).day ?? 0
        return days < 0 ? nil : days == 0 ? tr("오늘이에요") : days == 1 ? tr("내일이에요") : tr("\(days)일 남았어요")
    }

    /// 약속의 답들을 한 문장처럼 읽히는 차례로: 어디서, 할 것, 같이 가는 팀원("지우랑"), 만날 팀
    private var words: [PlanWords.Item] {
        let change = tr("눌러서 바꿔요"), mateName = mate?.name ?? tr("팀원")
        var all = [PlanWords.Item(id: "place", label: tr("어디서"), word: plan.place == .anywhere ? bigLabel("어디든") : Districts.short(placeName),
                                  says: tr("어디서") + ", " + (plan.place?.title ?? ""), hint: change) { pick(.place) }]
        for (index, item) in plan.activities.enumerated() {
            all.append(PlanWords.Item(id: "activity-" + item.id, label: index == 0 ? tr("할 것") : "", word: item.bigWord, says: tr("할 것") + ", " + item.title, hint: change) { pick(.activity) })
        }
        all.append(PlanWords.Item(id: "mate", label: team.name.isEmpty ? tr("우리 팀") : team.name, word: mateName.withFriend, says: tr("\(mateName) 님 프로필 보기"), action: onMate))
        let mixes = plan.mixes.isEmpty ? [TeamMix?.none] : TeamMix.allCases.filter(plan.mixes.contains).map(Optional.init)
        for (index, mix) in mixes.enumerated() {
            all.append(PlanWords.Item(id: "mix-\(index)", label: index == 0 ? tr("만날 팀") : "", word: mix.poster, says: tr("만날 팀") + ", " + plan.mixText, hint: change) { pick(.people) })
        }
        return all
    }

    private var placeName: String { if case .area(let name, _, _) = plan.place { name } else { "" } }

    private func newsTile(_ news: (team: CandidateTeam, text: String, needsMe: Bool)) -> some View {
        Button(action: onNews) {
            TextTile(title: news.text, isLit: true)
        }
        .buttonStyle(TapStyle(scale: 0.98, bounce: 0))
        .accessibilityHint(tr("신청 현황을 봐요"))
        .transition(.opacity)
    }

    @ViewBuilder private var action: some View {
        if isPublished {
            // 둘러보기로 가는 길은 여기 하나다. 답할 신청이 있으면 그 칸이 먼저라 한발 물러난 색이 된다.
            VibePill(button: VibeButton(title: tr("맞는 팀 둘러보기"), action: onExplore), isStrong: news?.needsMe != true)
                .frame(maxWidth: .infinity)
                .transition(.opacity)
        } else if !isPublished, alerts == .notDetermined {
            VibePill(button: VibeButton(title: tr("알림 받기")) {
                Task { _ = await AlertsPermission.change(from: alerts, openURL: openURL) }
            }).transition(.opacity)
        }
    }
}

extension TeamPlan {
    /// 화면 너비를 채우는 만나는 때
    var bigWhen: String { startsAt?.bigWhen ?? (asksDay ? poster("골라줘요") : "Reel") }
}

extension Date {
    /// "SAT6PM"처럼 요일과 시각만 줄인 말. 칸이 좁아지지 않게 되도록 여덟 글자를 넘지 않는다.
    var bigWhen: String { bigWhen(in: BigWords.locale) }

    func bigWhen(in locale: Locale) -> String {
        let calendar = Calendar.current, hour = calendar.component(.hour, from: self), minute = calendar.component(.minute, from: self)
        let language = locale.language.languageCode?.identifier, twelve = (hour + 11) % 12 + 1
        if language == "ko" {
            return formatted(.dateTime.weekday(.wide).locale(locale)) + "\(twelve)시" + (minute == 0 ? "" : minute == 30 ? "반" : "\(minute)")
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
            if language == "zh" { return day + (hour < 12 ? "上午" : "下午") + "\(twelve)" + (minute == 0 ? Self.hourMark(in: locale) : minutes) }
            return day + "\(twelve)" + minutes + (hour < 12 ? "AM" : "PM")
        }
        return day + "\(hour)" + (minute == 0 ? Self.hourMark(in: locale) : minutes)
    }

    private static func hourMark(in locale: Locale) -> String {
        switch locale.language.languageCode?.identifier {
        case "ja": "時"
        case "zh": locale.language.script == .hanTraditional ? "點" : "点"
        case "de": "UHR"
        case "th": "น."
        default: "H"
        }
    }

    /// "JAN2"처럼 세로로 세우는 날짜
    var bigDay: String { bigDay(in: BigWords.locale) }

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
