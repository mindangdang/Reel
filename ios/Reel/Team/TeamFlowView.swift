import SwiftUI

// 가입을 마친 뒤의 첫 흐름 (2026-12-18 밤 사용자 요청: "메인 화면이 아니라 이 흐름부터").
//   시작 애니메이션 → 친구 답장 기다리기 → "우리 팀이 생겼어요" → 팀 이름 → 되는 날 → 하고 싶은 것 → 약속 올림
// 이미 가입한 사람이 앱 알림으로 초대를 받았을 때의 "수락할까요?" 화면도 여기에 있다.
// 화면만 만들어 둔 것이다. 서버 일은 OnboardingService의 waitForTeammate·answerInvite·saveTeam·teammateDays·savePlan이 맡는다.

/// 팀 프로필. 상대 팀에게 보인다.
struct TeamProfile: Equatable {
    var name = ""
    var intro = ""
    static let nameLimit = 12
    static let introLimit = 30
}

/// 약속: 둘이 되는 날과 하고 싶은 것. 이걸 올리면 상대 팀 찾기가 시작된다.
struct TeamPlan: Equatable {
    var days: Set<Date> = []
    /// 고른 활동의 id (activityChoices의 id). 화면 언어와 상관없이 같은 값이 서버로 간다.
    var activities: [String] = []
    /// 고를 수 있는 날 수 (오늘부터)
    static let dayCount = 14
    static let activityChoices: [(id: String, name: String.LocalizationValue)] = [
        ("meal", "밥"), ("cafe", "카페"), ("drinks", "술 한잔"), ("activity", "액티비티"), ("culture", "전시·영화"), ("walk", "산책")
    ]
    static func activityName(_ id: String) -> String { activityChoices.first { $0.id == id }.map { tr($0.name) } ?? id }
}

/// 내가 초대를 보낸 친구. isMember면 앱 알림으로, 아니면 문자로 초대가 갔다.
struct InvitedFriend: Identifiable, Equatable {
    let id = UUID()
    var name: String
    var photo: UIImage?
    var isMember: Bool
}

struct TeamFlowView: View {
    enum Stage: String { case waiting, asked, created, profile, days, activity, ready }

    @Environment(AppStore.self) private var store
    @Environment(OnboardingModel.self) private var onboarding
    @State private var stage: Stage = .waiting
    @State private var isStarting = true
    @State private var didSetUp = false
    @State private var warning: String?
    @State private var isBusy = false
    @State private var team = TeamProfile()
    @State private var plan = TeamPlan()
    @State private var mateDays: Set<Date> = []

    private var mateName: String { store.inviter?.name ?? "" }

    var body: some View {
        ZStack {
            ReelBrand.background.ignoresSafeArea()
            if didSetUp {
                page
                    .id(stage)
                    .transition(.asymmetric(insertion: .opacity.combined(with: .scale(scale: 0.96)), removal: .opacity))
            }
            if isStarting {
                StartCurtain { isStarting = false }
                    .zIndex(2)
            }
        }
        .animation(.smooth(duration: 0.45), value: stage)
        .task { setUp() }
        // 답장을 기다리는 동안에만 서버에 묻는다. 가장 먼저 수락한 친구와 한 팀이 된다.
        .task(id: stage.rawValue + (didSetUp ? "" : "-") + (isStarting ? "*" : "")) {
            guard didSetUp else { return }
            // 친구가 먼저 골라 둔 날이 있으면 달력에 표시한다. 못 불러와도 고르는 데는 지장이 없다.
            if stage == .days, mateDays.isEmpty, let days = try? await onboarding.service.teammateDays() {
                withAnimation(.rState) { mateDays = days }
            }
            // 시작 애니메이션이 끝난 뒤에 묻는다. 그 전에 답이 오면 애니메이션 도중에 화면이 바뀐다.
            guard stage == .waiting, !isStarting, !store.invited.isEmpty else { return }
            // 연결이 끊기면 안내를 띄우고 잠시 뒤 다시 묻는다. 서버가 아직 없을 때(notConnected)만 그만둔다.
            while !Task.isCancelled, stage == .waiting {
                do {
                    let mate = try await onboarding.service.waitForTeammate()
                    guard !Task.isCancelled, stage == .waiting else { return }
                    store.inviter = User(id: "friend", name: mate.name, age: store.me.age, gender: store.me.gender, colorIndex: mate.colorIndex, photo: mate.photo)
                    warning = nil
                    Haptic.success()
                    stage = .created
                    return
                } catch {
                    guard !Task.isCancelled else { return }
                    if error.onboardingFailure == .notConnected {
                        warning = error.onboardingFailure.message
                        return
                    }
                    warning = tr("연결이 끊겼어요. 다시 확인하고 있어요.")
                    try? await Task.sleep(for: .seconds(5))
                }
            }
        }
    }

    @ViewBuilder private var page: some View {
        switch stage {
        case .waiting:
            // 가입하면서 초대를 건너뛴 사람은 친구 고르기로 돌아갈 수 있다. (홈 화면이 붙으면 거기서 초대한다.)
            TeamWaitingView(me: store.me.photo, friends: store.invited, warning: warning,
                            onInvite: onboarding.path.last == .friend ? { store.phase = .signup } : nil)
        case .asked:
            InviteAskView(inviter: store.pendingInvite, warning: warning, isBusy: isBusy, onAnswer: answer)
        case .created:
            TeamCreatedView(me: store.me.photo, mate: store.inviter) { go(.profile) }
        case .profile:
            TeamNameView(team: $team, me: store.me, mate: store.inviter, warning: warning, isBusy: isBusy) { saveTeam() }
        case .days:
            TeamDaysView(days: $plan.days, mateDays: mateDays, mateName: mateName) { go(.activity) }
        case .activity:
            TeamActivityView(picked: $plan.activities, warning: warning, isBusy: isBusy) { savePlan() }
        case .ready:
            TeamReadyView(team: store.team ?? team, plan: store.plan ?? plan, me: store.me.photo, mate: store.inviter)
        }
    }

    private func go(_ next: Stage) {
        warning = nil
        stage = next
    }

    /// 어느 화면에서 시작할지 정한다: 받은 초대가 있으면 그 답부터, 이미 한 팀이면 축하부터, 아니면 답장 기다리기.
    private func setUp() {
        guard !didSetUp else { return }
        #if DEBUG
        // 확인용: `-teamstage waiting|asked|created|profile|days|activity|ready`로 실행하면 그 화면부터 보인다.
        if let name = UserDefaults.standard.string(forKey: "teamstage"), let wanted = Stage(rawValue: name) {
            if store.me.name.isEmpty { store.me.name = "하늘"; store.me.age = 24 }
            if store.me.photo == nil { store.me.photo = UserDefaults.standard.string(forKey: "photo").flatMap(UIImage.init(contentsOfFile:)) }
            if store.invited.isEmpty { store.invited = [InvitedFriend(name: "지우", isMember: false), InvitedFriend(name: "민서", isMember: true)] }
            if wanted == .asked { store.pendingInvite = OnboardingInviter(token: "demo", name: "지우") }
            if ![.waiting, .asked].contains(wanted), store.inviter == nil {
                store.inviter = User(id: "friend", name: "지우", age: 24, gender: store.me.gender, colorIndex: 6)
            }
            if wanted == .ready {
                team.name = "하늘지우"
                plan.days = Set(TeamDaysView.choices().prefix(2))
                plan.activities = ["meal", "cafe"]
            }
            stage = wanted
            isStarting = UserDefaults.standard.bool(forKey: "teamcurtain")
            didSetUp = true
            return
        }
        #endif
        stage = store.pendingInvite != nil ? .asked : store.inviter != nil ? .created : .waiting
        didSetUp = true
    }

    private func answer(_ accepts: Bool) {
        guard let inviter = store.pendingInvite, !isBusy else { return }
        isBusy = true
        Task {
            warning = nil
            do {
                try await onboarding.service.answerInvite(token: inviter.token, accept: accepts)
                isBusy = false
                store.pendingInvite = nil
                if accepts {
                    store.inviter = User(id: "friend", name: inviter.name, age: store.me.age, gender: store.me.gender, colorIndex: inviter.colorIndex, photo: inviter.photo)
                    Haptic.success()
                    stage = .created
                } else {
                    stage = .waiting
                }
            } catch {
                isBusy = false
                Haptic.warning()
                warning = error.onboardingFailure == .notConnected ? error.onboardingFailure.message : tr("답을 보내지 못했어요. 다시 눌러 주세요.")
            }
        }
    }

    private func saveTeam() {
        guard !isBusy else { return }
        team.name = team.name.trimmingCharacters(in: .whitespaces)
        team.intro = team.intro.trimmingCharacters(in: .whitespaces)
        isBusy = true
        Task {
            warning = nil
            do {
                try await onboarding.service.saveTeam(team)
                store.team = team
                isBusy = false
                Haptic.light()
                stage = .days
            } catch {
                isBusy = false
                Haptic.warning()
                warning = error.onboardingFailure == .notConnected ? error.onboardingFailure.message : tr("저장하지 못했어요. 연결을 확인하고 다시 눌러 주세요.")
            }
        }
    }

    private func savePlan() {
        guard !isBusy else { return }
        isBusy = true
        Task {
            warning = nil
            do {
                try await onboarding.service.savePlan(plan)
                store.plan = plan
                isBusy = false
                Haptic.success()
                stage = .ready
            } catch {
                isBusy = false
                Haptic.warning()
                warning = error.onboardingFailure == .notConnected ? error.onboardingFailure.message : tr("저장하지 못했어요. 연결을 확인하고 다시 눌러 주세요.")
            }
        }
    }
}

// MARK: - 화면 틀과 얼굴

/// 질문 하나짜리 화면. 온보딩 화면과 같은 모양이고 진행 막대만 없다.
private struct TeamPage<Content: View, Footer: View>: View {
    let title: String
    let subtitle: String
    var warning: String?
    @ViewBuilder var content: Content
    @ViewBuilder var footer: Footer

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(spacing: 28) {
                    OnboardingTitle(text: title)
                    content
                    if !(warning ?? subtitle).isEmpty { OnboardingCaption(text: warning ?? subtitle, isWarning: warning != nil) }
                }
                .frame(maxWidth: 480)
                .padding(.horizontal, 24)
                .padding(.vertical, 16)
                .frame(maxWidth: .infinity, minHeight: proxy.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.interactively)
            .scrollIndicators(.hidden)
        }
        .onboardingBottomBar { footer }
    }
}

/// 동그란 얼굴. 사진이 없으면 앱 기본 프로필 그림이다.
private struct TeamFace: View {
    let photo: UIImage?
    let size: CGFloat

    var body: some View {
        Group {
            if let photo {
                Image(uiImage: photo).resizable().scaledToFill()
            } else {
                Image("DefaultProfile").resizable().scaledToFill()
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }
}

/// 나와 팀원의 얼굴이 살짝 겹쳐 선 것. 유리끼리 닿아서 물방울처럼 이어진다.
private struct TeamPair: View {
    let me: UIImage?
    let mate: UIImage?
    var size: CGFloat = 68

    var body: some View {
        GlassGroup(spacing: size * 0.2) {
            HStack(spacing: -size * 0.14) {
                TeamFace(photo: me, size: size).padding(size * 0.06).onboardingGlass(in: Circle())
                TeamFace(photo: mate, size: size).padding(size * 0.06).onboardingGlass(in: Circle())
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - 시작 애니메이션

/// "시작하기"를 누르면 Reel 로고가 한 붓으로 그려지고, 그 로고 속으로 들어가듯 화면이 열린다 (2026-12-18 밤 사용자 요청).
/// 진동: 그려지는 동안 점점 세지는 세 번, 다 그려지면 성공 진동.
private struct StartCurtain: View {
    let onDone: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drawn: CGFloat = 0
    @State private var isOpening = false

    private let width: CGFloat = 176

    var body: some View {
        ZStack {
            ReelBrand.background.ignoresSafeArea()
            ReelLogoLine()
                .trim(from: 0, to: drawn)
                .stroke(.primary, style: StrokeStyle(lineWidth: ReelLogoLine.tube * width / ReelLogoLine.canvas.width, lineCap: .round, lineJoin: .round))
                .frame(width: width, height: width * ReelLogoLine.canvas.height / ReelLogoLine.canvas.width)
                .scaleEffect(isOpening ? 7 : 1)
        }
        .opacity(isOpening ? 0 : 1)
        .accessibilityHidden(true)
        .task {
            if reduceMotion {
                drawn = 1
                try? await Task.sleep(for: .milliseconds(500))
                withAnimation(.easeOut(duration: 0.25)) { isOpening = true }
                try? await Task.sleep(for: .milliseconds(250))
                onDone()
                return
            }
            try? await Task.sleep(for: .milliseconds(120))
            withAnimation(.easeInOut(duration: 1.0)) { drawn = 1 }
            for beat in 0..<3 {
                UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: 0.5 + 0.2 * CGFloat(beat))
                try? await Task.sleep(for: .milliseconds(300))
            }
            try? await Task.sleep(for: .milliseconds(180))
            Haptic.success()
            try? await Task.sleep(for: .milliseconds(220))
            withAnimation(.easeIn(duration: 0.5)) { isOpening = true }
            try? await Task.sleep(for: .milliseconds(500))
            onDone()
        }
        // 그려지는 동안 화면 읽기 기능이 뒤의 화면을 읽지 않게 한다.
        .accessibilityAddTraits(.isModal)
    }
}

// MARK: - 답장 기다리기

/// 초대를 보내고 친구의 답을 기다리는 화면. 친구 얼굴은 천천히 숨 쉬듯 밝아졌다 어두워지고, 친구마다 초대가 어떻게 갔는지 적는다.
private struct TeamWaitingView: View {
    let me: UIImage?
    let friends: [InvitedFriend]
    let warning: String?
    /// 친구 고르기로 돌아가는 길. 없으면 버튼을 보이지 않는다.
    var onInvite: (() -> Void)?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var title: String {
        guard let first = friends.first else { return tr("아직 팀원이 없어요") }
        return friends.count > 1 ? tr("누가 제일 먼저 올까요?") : tr("\(first.name) 님 답장을 기다려요!")
    }

    private var subtitle: String {
        guard !friends.isEmpty else { return tr("친구를 초대하면 팀이 만들어져요.") }
        return tr("친구가 수락하면 알림으로 알려 드릴게요.")
    }

    var body: some View {
        TeamPage(title: title, subtitle: subtitle, warning: warning) {
            VStack(spacing: 22) {
                TimelineView(.animation(paused: reduceMotion || friends.isEmpty)) { context in
                    let breath = reduceMotion ? 1 : 0.5 + 0.5 * sin(context.date.timeIntervalSinceReferenceDate * 2.2)
                    GlassGroup(spacing: 22) {
                        HStack(spacing: -12) {
                            TeamFace(photo: me, size: 104).padding(7).onboardingGlass(in: Circle()).zIndex(1)
                            ForEach(friends.prefix(3)) { friend in
                                TeamFace(photo: friend.photo, size: 78).opacity(0.5 + 0.5 * breath).padding(6).onboardingGlass(in: Circle())
                            }
                        }
                    }
                }
                if !friends.isEmpty {
                    VStack(spacing: 6) {
                        ForEach(friends) { friend in
                            (Text(friend.name).fontWeight(.semibold).foregroundStyle(.primary)
                                + Text("  " + (friend.isMember ? tr("Reel 알림으로 보냄") : tr("문자로 보냄"))).foregroundStyle(.secondary))
                                .font(.subheadline)
                        }
                    }
                }
            }
        } footer: {
            if friends.isEmpty, let onInvite {
                OnboardingPrimaryButton(title: tr("친구 초대하기"), action: onInvite)
            }
        }
    }
}

// MARK: - 받은 초대

/// 이미 가입한 사람이 앱 알림으로 초대를 받았을 때 (2026-12-18 밤 사용자 요청: "이미 앱이 있는 사람이면 푸시 알림으로 물어봐주고").
private struct InviteAskView: View {
    let inviter: OnboardingInviter?
    let warning: String?
    let isBusy: Bool
    let onAnswer: (Bool) -> Void

    var body: some View {
        TeamPage(title: tr("\(inviter?.name ?? "") 님이 팀원으로 초대했어요"), subtitle: tr("수락하면 바로 한 팀이에요!"), warning: warning) {
            TeamFace(photo: inviter?.photo, size: 132).padding(8).onboardingGlass(in: Circle())
        } footer: {
            OnboardingButtonPair {
                Button { onAnswer(false) } label: { OnboardingSecondaryLabel(title: tr("다음에")) }
                    .onboardingSecondaryButton()
                    .disabled(isBusy)
                OnboardingPrimaryButton(title: tr("수락하기"), showsArrow: false, isBusy: isBusy) { onAnswer(true) }
            }
        }
    }
}

// MARK: - 우리 팀이 생겼어요

/// 떨어져 있던 두 얼굴이 다가와 하나로 붙는다. 붙는 순간 통 하고 진동이 온다.
private struct TeamCreatedView: View {
    let me: UIImage?
    let mate: User?
    let onNext: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isTogether = false
    @State private var pop = 0

    var body: some View {
        TeamPage(title: tr("우리 팀이 생겼어요!"), subtitle: tr("\(mate?.name ?? "") 님과 한 팀이 됐어요.")) {
            GlassGroup(spacing: 30) {
                HStack(spacing: isTogether ? -20 : 96) {
                    TeamFace(photo: me, size: 118).padding(8).onboardingGlass(in: Circle())
                    TeamFace(photo: mate?.photo, size: 118).padding(8).onboardingGlass(in: Circle())
                }
            }
            .opacity(isTogether ? 1 : 0.4)
            .keyframeAnimator(initialValue: CGFloat(1), trigger: pop) { content, scale in
                content.scaleEffect(scale)
            } keyframes: { _ in
                SpringKeyframe(1.1, duration: 0.16, spring: .snappy)
                SpringKeyframe(1, duration: 0.4, spring: .bouncy)
            }
            .frame(height: 150)
            .accessibilityHidden(true)
        } footer: {
            OnboardingPrimaryButton(title: tr("팀 프로필 만들기"), action: onNext)
        }
        .task {
            guard !isTogether else { return }
            if reduceMotion { isTogether = true; return }
            try? await Task.sleep(for: .milliseconds(450))
            withAnimation(.spring(duration: 0.7, bounce: 0.28)) { isTogether = true }
            try? await Task.sleep(for: .milliseconds(430))
            UIImpactFeedbackGenerator(style: .rigid).impactOccurred(intensity: 0.9)
            pop += 1
        }
    }
}

// MARK: - 팀 이름

private struct TeamNameView: View {
    @Binding var team: TeamProfile
    let me: User
    let mate: User?
    let warning: String?
    let isBusy: Bool
    let onNext: () -> Void
    @FocusState private var isFocused: Bool
    @State private var hint: String?

    private var isReady: Bool { !team.name.trimmingCharacters(in: .whitespaces).isEmpty }

    /// 두 사람 이름으로 만든 예시. 누르면 그대로 들어간다.
    private var ideas: [String] {
        guard let mate, !me.name.isEmpty, !mate.name.isEmpty else { return [] }
        return [me.name + mate.name, tr("\(me.name)와 \(mate.name)"), mate.name + me.name]
            .map { String($0.prefix(TeamProfile.nameLimit)) }
            .reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
    }

    var body: some View {
        TeamPage(title: tr("팀 이름을 지어 주세요"), subtitle: hint ?? tr("상대 팀이 가장 먼저 보는 이름이에요.\n나중에 바꿀 수 있어요."), warning: warning) {
            VStack(spacing: 22) {
                TeamPair(me: me.photo, mate: mate?.photo)
                OnboardingInput(placeholder: tr("팀 이름"), text: $team.name, isFocused: $isFocused)
                    .onChange(of: team.name) { _, new in
                        if new.count > TeamProfile.nameLimit { team.name = String(new.prefix(TeamProfile.nameLimit)) }
                        hint = nil
                    }
                    .submitLabel(.done)
                if !ideas.isEmpty, team.name.isEmpty {
                    ChipFlowLayout(spacing: 8) {
                        ForEach(ideas, id: \.self) { idea in
                            Button {
                                Haptic.select()
                                team.name = idea
                            } label: {
                                Text(idea).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                                    .padding(.horizontal, 16)
                                    .frame(minHeight: 44)
                                    .contentShape(Capsule())
                                    .onboardingGlass(in: Capsule())
                            }
                            .buttonStyle(TapStyle())
                        }
                    }
                    .transition(.opacity)
                }
            }
            .animation(.rState, value: team.name.isEmpty)
        } footer: {
            OnboardingPrimaryButton(title: tr("다음"), isBusy: isBusy, isReady: isReady, onNotReady: { hint = tr("팀 이름을 적어 주세요.") }, action: onNext)
        }
        .onboardingFocus($isFocused)
    }
}

// MARK: - 되는 날

/// 오늘부터 2주 가운데 되는 날을 모두 고른다. 친구가 고른 날에는 점이 찍혀 있어서 둘 다 되는 날이 바로 보인다.
private struct TeamDaysView: View {
    @Binding var days: Set<Date>
    let mateDays: Set<Date>
    let mateName: String
    let onNext: () -> Void
    @State private var hint: String?

    static func choices() -> [Date] {
        let today = Calendar.current.startOfDay(for: .now)
        return (0..<TeamPlan.dayCount).compactMap { Calendar.current.date(byAdding: .day, value: $0, to: today) }
    }

    private var subtitle: String {
        if let hint { return hint }
        let both = days.intersection(mateDays)
        if !both.isEmpty { return tr("둘 다 되는 날을 \(both.count)개 찾았어요!") }
        return mateDays.isEmpty ? tr("되는 날을 모두 골라 주세요.") : tr("되는 날을 모두 골라 주세요.\n점이 찍힌 날은 \(mateName) 님도 되는 날이에요.")
    }

    var body: some View {
        TeamPage(title: tr("언제 만날까요?"), subtitle: subtitle) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 7), spacing: 14) {
                ForEach(Self.choices(), id: \.self) { day in
                    let isOn = days.contains(day), mateCan = mateDays.contains(day)
                    Button {
                        Haptic.select()
                        hint = nil
                        if isOn { days.remove(day) } else { days.insert(day) }
                    } label: {
                        VStack(spacing: 5) {
                            Text(day.formatted(.dateTime.weekday(.narrow)))
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Text(verbatim: "\(Calendar.current.component(.day, from: day))")
                                .font(.body.weight(.semibold))
                                .monospacedDigit()
                                .foregroundStyle(isOn ? .white : .primary)
                                .frame(width: 42, height: 42)
                                .contentShape(Circle())
                                .onboardingGlass(in: Circle(), selected: isOn)
                            Circle().fill(mateCan ? ReelBrand.accent : .clear).frame(width: 5, height: 5)
                        }
                    }
                    .buttonStyle(TapStyle(scale: 0.9))
                    .accessibilityLabel(day.formatted(.dateTime.month().day().weekday(.wide)) + (mateCan ? ", " + tr("\(mateName) 님도 되는 날") : ""))
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                }
            }
            .frame(maxWidth: 360)
            // 칸 크기가 정해져 있어서, 글자를 아주 크게 쓰는 설정에서는 숫자가 잘리지 않을 만큼만 커진다.
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        } footer: {
            OnboardingPrimaryButton(title: tr("다음"), isReady: !days.isEmpty, onNotReady: { hint = tr("하루 이상 골라 주세요.") }, action: onNext)
        }
    }
}

// MARK: - 하고 싶은 것

private struct TeamActivityView: View {
    @Binding var picked: [String]
    let warning: String?
    let isBusy: Bool
    let onNext: () -> Void
    @State private var hint: String?

    var body: some View {
        TeamPage(title: tr("만나서 뭐 할까요?"), subtitle: hint ?? tr("여러 개 골라도 돼요."), warning: warning) {
            ChipFlowLayout(spacing: 10) {
                ForEach(TeamPlan.activityChoices, id: \.id) { choice in
                    let isOn = picked.contains(choice.id)
                    Button {
                        Haptic.select()
                        hint = nil
                        if isOn { picked.removeAll { $0 == choice.id } } else { picked.append(choice.id) }
                    } label: {
                        Text(tr(choice.name)).font(.headline).foregroundStyle(isOn ? .white : .primary)
                            .padding(.horizontal, 20)
                            .frame(minHeight: 48)
                            .contentShape(Capsule())
                            .onboardingGlass(in: Capsule(), selected: isOn)
                    }
                    .buttonStyle(TapStyle())
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                }
            }
        } footer: {
            OnboardingPrimaryButton(title: tr("약속 올리기"), showsArrow: false, isBusy: isBusy, isReady: !picked.isEmpty, onNotReady: { hint = tr("하나 이상 골라 주세요.") }, action: onNext)
        }
    }
}

// MARK: - 약속을 올렸어요

private struct TeamReadyView: View {
    let team: TeamProfile
    let plan: TeamPlan
    let me: UIImage?
    let mate: User?
    @Environment(AppStore.self) private var store

    private var summary: String {
        let days = plan.days.sorted().prefix(4).map { $0.formatted(.dateTime.month().day().weekday(.abbreviated)) }
        return (days + plan.activities.map(TeamPlan.activityName)).joined(separator: " · ")
    }

    var body: some View {
        TeamPage(title: tr("약속을 올렸어요!"), subtitle: tr("날짜가 맞는 팀을 찾으면 알려 드릴게요.")) {
            VStack(spacing: 18) {
                TeamPair(me: me, mate: mate?.photo, size: 96)
                VStack(spacing: 6) {
                    Text(team.name).font(.title.weight(.heavy)).multilineTextAlignment(.center)
                    Text(summary).font(.subheadline.weight(.medium)).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
            }
        } footer: {
            #if DEBUG || REEL_DEMO
            // 홈 화면이 붙기 전이라, 시연 빌드에서는 여기서 처음으로 돌아갈 수 있게 둔다.
            Button {
                store.inviter = nil
                store.invited = []
                store.team = nil
                store.plan = nil
                store.phase = .welcome
            } label: { OnboardingSecondaryLabel(title: tr("처음으로")) }
                .onboardingSecondaryButton()
            #endif
        }
    }
}
