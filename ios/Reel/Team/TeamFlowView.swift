import SwiftUI

// 가입을 마친 뒤의 첫 흐름 (2026-12-18 밤 사용자 요청: "메인 화면이 아니라 이 흐름부터", 12-19 새벽에 다시 짬).
//   시작 애니메이션 → 친구 답장 기다리기(수락한 친구 중에서 한 명 고르기) → "우리 팀이 생겼어요"
//   → 팀 이름 → 되는 날 → 하고 싶은 것(직접 적기) → 대략적인 장소 → 약속 올리는 애니메이션 → 맞는 팀 찾는 중
//   → 후보 팀 도착 → 각자 투표 → 매칭되면 네 명 방 (2026-12-20 추가. 화면은 Match/와 Room/에 있고 서버 일은 MeetService가 맡는다.)
// 초대를 받은 사람은 "수락할까요?" → "○○ 님이 팀을 정하면 알려 드릴게요" → "우리 팀이 생겼어요"로 간다.
// 화면만 만들어 둔 것이다. 서버 일은 OnboardingService의 nextAcceptance·chooseTeammate·answerInvite·waitForInviterChoice·
// saveTeam·teammateDays·activityIdeas·savePlan이 맡는다.
// 화면들은 TeamWaitingViews.swift(기다리기·수락·팀 생김), TeamPlanViews.swift(이름·날짜·활동·장소), TeamSearchViews.swift(올리기·찾는 중)에 있다.

/// 팀 프로필. 상대 팀에게 보인다.
struct TeamProfile: Equatable {
    var name = ""
    var intro = ""
    /// 팀 사진(640픽셀 정사각형). 없으면 두 사람의 얼굴이 겹쳐 보인다(TeamAvatar).
    var photo: UIImage?
    static let nameLimit = 12
    static let introLimit = 30
}

/// 팀 프로필에서 고친 것. 두 사람이 함께 고칠 수 있어서, 고치지 않은 것까지 보내면 그 사이 팀원이 바꾼 것을 옛 값으로 덮어쓴다.
struct TeamEdit: Equatable {
    enum Photo: Equatable { case same, removed, new(UIImage) }
    /// 새 이름. 그대로면 nil이다.
    var name: String?
    var photo = Photo.same

    init(from old: TeamProfile, to new: TeamProfile) {
        if new.name != old.name { name = new.name }
        if new.photo != old.photo { photo = new.photo.map(Photo.new) ?? .removed }
    }

    func applied(to team: TeamProfile) -> TeamProfile {
        var team = team
        if let name { team.name = name }
        switch photo {
        case .same: break
        case .removed: team.photo = nil
        case .new(let image): team.photo = image
        }
        return team
    }
}

/// 호스트가 올린 첫 약속: 팀 이름과 약속 내용. 초대받은 팀원이 기다렸다가 받는다.
struct HostPlan: Equatable {
    var team: TeamProfile
    var plan: TeamPlan
}

/// 약속에 적은 "하고 싶은 것" 하나. 직접 적은 것과 추천에서 고른 것이 섞여 있다.
struct TeamActivity: Identifiable, Equatable {
    /// 추천에서 골랐으면 그 추천의 id, 직접 적었으면 nil. 서버는 id가 있으면 글자 대신 id로 알아본다.
    var ideaID: String?
    var title: String
    var id: String { ideaID ?? "typed:" + title }
}

/// 대략적인 약속 장소. 정확한 가게는 매칭된 뒤에 두 팀이 같이 정한다.
enum MeetingPlace: Equatable {
    /// 사는 곳 근처. 어느 동네인지는 서버가 두 사람의 활동 지역으로 정한다.
    case nearHome
    /// 직접 고른 동네. 지도에서 찾았으면 좌표도 있다.
    case area(name: String, latitude: Double?, longitude: Double?)
    /// 어디든 좋다. 상대 팀과 가까운 곳으로 잡는다.
    case anywhere
}

/// 약속: 둘이 되는 날, 하고 싶은 것, 대략적인 장소. 이걸 올리면 상대 팀 찾기가 시작된다.
struct TeamPlan: Equatable {
    var days: Set<Date> = []
    var activities: [TeamActivity] = []
    var place: MeetingPlace = .nearHome
    /// 고를 수 있는 날 수 (오늘부터)
    static let dayCount = 14
    /// 적을 수 있는 활동 수와 한 개의 글자 수
    static let activityLimit = 5
    static let activityLength = 20
    /// 팀 맞춤 추천을 받지 못했을 때 보여 주는 기본 보기. 화면 언어와 상관없이 같은 id가 서버로 간다.
    static let basicIdeas: [(id: String, name: String.LocalizationValue)] = [
        ("meal", "밥"), ("cafe", "카페"), ("drinks", "술 한잔"), ("activity", "액티비티"), ("culture", "전시·영화"), ("walk", "산책")
    ]
    static var basicActivities: [TeamActivity] { basicIdeas.map { TeamActivity(ideaID: $0.id, title: tr($0.name)) } }
}

/// 내가 초대를 보낸 친구. isMember면 앱 알림으로, 아니면 문자로 초대가 갔다.
struct InvitedFriend: Identifiable, Equatable {
    /// 초대를 보낸 번호(국제 표준 형식, 예: +821012345678). 서버가 "이 친구가 수락했다"고 알려 줄 때도 이 번호로 가리킨다.
    let id: String
    var name: String
    var photo: UIImage?
    var isMember: Bool
    /// 수락했으면 참. 수락한 친구만 팀원으로 고를 수 있다.
    var hasAccepted = false
    /// 이번에는 함께하기 어렵다고 답했다(거절). 더 기다리지 않는다.
    var hasDeclined = false
}

struct TeamFlowView: View {
    /// hosted: 초대받은 팀원이 자기 되는 날을 고른 뒤, 호스트가 첫 약속을 올리기를 기다리는 화면.
    /// ended: 초대나 팀이 끝난 자리(TeamEnding). 새 친구 초대로 이어 준다.
    enum Stage: String { case waiting, asked, pending, created, profile, days, hosted, activity, place, ready, candidates, voted, matched, missed, empty, room, ended }

    /// 참이면 들어올 때 시작 로고 애니메이션을 튼다. 홈에서 팀으로 돌아올 때는 틀지 않는다.
    let showsCurtain: Bool

    init(showsCurtain: Bool = true) {
        self.showsCurtain = showsCurtain
        _isStarting = State(initialValue: showsCurtain)
        _isRevealed = State(initialValue: !showsCurtain)
    }

    #if DEBUG
    /// 확인용 실행 인자(`-teamstage`)는 앱을 켠 뒤 한 번만 적용한다. 홈에 다녀와도 화면을 처음 값으로 되돌리지 않는다.
    private static var didJump = false
    #endif

    @Environment(AppStore.self) private var store
    @Environment(OnboardingModel.self) private var onboarding
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var stage: Stage = .waiting
    @State private var isStarting: Bool
    /// 시작 로고가 열리기 시작하면 true. 그때부터 뒤의 화면이 나타난다.
    @State private var isRevealed: Bool
    /// 다른 팀이 되어 목록에서 뺀 친구의 번호. 서버가 다시 알려 주지 않도록 nextAcceptance에 함께 넘긴다.
    @State private var dropped: Set<String> = []
    @State private var didSetUp = false
    @State private var warning: String?
    @State private var isBusy = false
    @State private var team = TeamProfile()
    @State private var plan = TeamPlan()
    @State private var mateDays: Set<Date> = []
    /// 팀원이 고른 날을 받아 왔는지 (받아 왔는데 비어 있으면 아직 고르지 않은 것)
    @State private var mateDaysKnown = false
    /// 팀원으로 고른 친구(InvitedFriend.id)와, 방금 수락한 친구의 이름
    @State private var chosen: String?
    @State private var news: String?
    /// 하고 싶은 것 추천. nil이면 아직 불러오는 중이고, ideasAreForTeam이 참이면 서버가 우리 팀에 맞춰 골라 준 것이다.
    @State private var ideas: [TeamActivity]?
    @State private var ideasAreForTeam = false
    /// 약속을 올리는 애니메이션. nil이면 보이지 않는다.
    @State private var launch: PlanLaunchView.Phase?
    /// 찾는 화면에서 우리 팀이 놓이는 자리. 약속을 올린 팀이 이 자리로 옮겨 간다.
    @State private var pairSpot: CGRect?
    /// 상대 팀을 찾을 때까지 걸릴 것으로 보이는 시간(초). 서버가 알려 주지 않으면 nil.
    @State private var wait: TimeInterval?
    @State private var showsMate = false
    @State private var showsMyCard = false
    /// 초대를 마지막으로 보낸 때. 이 화면은 초대를 보낸 직후에 열리므로 처음에는 지금이다.
    @State private var sentAt = Date.now
    @State private var isResending = false
    @State private var didResend = false
    /// 올린 약속을 고치는 중인지. 고치는 동안에는 "취소"로 찾는 화면에 돌아갈 수 있다.
    @State private var isEditing = false

    private var mateName: String { store.inviter?.name ?? "" }

    var body: some View {
        ZStack {
            ReelBrand.background.ignoresSafeArea()
            Group {
                if didSetUp {
                    page
                        .id(stage)
                        .transition(reduceMotion ? AnyTransition.opacity : .asymmetric(insertion: .opacity.combined(with: .scale(scale: 0.96)), removal: .opacity))
                }
            }
            // 시작 로고를 지나쳐 들어가는 동안, 화면은 멀리서 다가와 제자리에 선다(로고와 같은 움직임).
            .modifier(ZoomArrive(progress: isRevealed ? 1 : 0, isPlain: reduceMotion))
            // 저장하는 동안에는 취소할 수 없다. 저장이 끝난 뒤의 값과 화면이 어긋난다.
            if isEditing, launch == nil, !isBusy, [.days, .activity, .place].contains(stage) {
                Button(action: cancelEdit) {
                    Text(tr("취소"))
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 16)
                        .frame(minHeight: 44)
                        .contentShape(Capsule())
                        .onboardingGlass(in: Capsule())
                }
                .buttonStyle(TapStyle())
                .accessibilityHint(tr("고치지 않고 돌아가요"))
                .padding(.leading, 16)
                .padding(.top, 8)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .transition(.opacity)
            }
            // 왼쪽 위 내 얼굴 단추는 툭 생기지 않고 서서히 나타나고 사라진다 (2026-12-20 밤 사용자 지적).
            // 이 묶음 안에서만 움직임을 걸어서, 다른 화면 바뀜에는 영향을 주지 않는다.
            ZStack(alignment: .topLeading) {
                if showsHomeButton {
                    HomeButton(photo: store.me.photo) { store.showsHome = true }
                        .transition(.opacity)
                }
            }
            .animation(.smooth(duration: 0.5), value: showsHomeButton)
            .padding(.leading, 16)
            .padding(.top, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            if let launch {
                PlanLaunchView(phase: launch, items: planSummary, me: store.me.photo, mate: store.inviter?.photo, spot: pairSpot)
                    .transition(.opacity)
                    .zIndex(1)
            }
            if isStarting {
                StartCurtain(onOpen: {
                    withAnimation(reduceMotion ? .easeOut(duration: 0.25) : StartCurtain.zoom) { isRevealed = true }
                }, onDone: {
                    isStarting = false
                    store.didSeeCurtain = true
                })
                    .zIndex(2)
            }
        }
        .animation(.smooth(duration: 0.45), value: stage)
        .animation(.smooth(duration: 0.3), value: launch == nil)
        .task { setUp() }
        .announcesWarning(warning)
        // 적다가 홈에 다녀와도 이름과 사진이 남아 있게 자리에 적어 둔다.
        .onChange(of: team) { if stage == .profile { store.teamDraft = team } }
        .sheet(isPresented: $showsMate) { TeammateProfileSheet(mate: store.inviter, service: onboarding.service) }
        .sheet(isPresented: $showsMyCard) { MyCardSheet(info: onboarding.cardInfo()) }
        // 답장을 기다리는 동안에는 거절한 친구도 함께 지켜본다.
        .task(id: stage == .waiting && didSetUp && !isStarting) {
            if stage == .waiting, didSetUp, !isStarting { await watchDeclines() }
        }
        // 화면마다 서버에 묻는 일. 화면이 바뀌면 앞의 일은 그만둔다.
        .task(id: stage.rawValue + (didSetUp ? "" : "-") + (isStarting ? "*" : "")) {
            guard didSetUp else { return }
            switch stage {
            case .days:
                // 친구가 먼저 골라 둔 날이 있으면 달력에 표시한다. 못 불러와도 고르는 데는 지장이 없다.
                if mateDays.isEmpty, let days = try? await onboarding.service.teammateDays() {
                    withAnimation(.rState) { mateDays = days; mateDaysKnown = true }
                }
            case .activity:
                // 우리 팀에 맞는 추천을 받는다. 못 받으면 기본 보기를 보여 준다. 직접 적는 데는 지장이 없다.
                guard ideas == nil else { return }
                let found = (try? await onboarding.service.activityIdeas()) ?? []
                guard !Task.isCancelled else { return }
                withAnimation(.rState) {
                    ideasAreForTeam = !found.isEmpty
                    ideas = found.isEmpty ? TeamPlan.basicActivities : found
                }
            // 시작 애니메이션이 끝난 뒤에 묻는다. 그 전에 답이 오면 애니메이션 도중에 화면이 바뀐다.
            case .ready:
                // 예상 대기 시간. 못 받아도 화면은 그대로이고 그 줄만 보이지 않는다.
                let seconds = try? await onboarding.service.expectedMatchWait()
                guard !Task.isCancelled else { return }
                wait = seconds ?? nil
                // 후보 팀이 오면 고르는 화면으로 넘어간다.
                await watchRound()
            case .missed, .empty:
                await watchRound()
            case .candidates:
                await watchDeadline()
            case .voted:
                await watchVotes()
            case .waiting:
                if !isStarting { await watchAnswers() }
            case .pending:
                if !isStarting { await watchChoice() }
            case .hosted:
                if !isStarting { await watchHostPlan() }
            default:
                break
            }
        }
    }

    @ViewBuilder private var page: some View {
        switch stage {
        case .waiting:
            // 팀원이 없는 사람은 친구 고르기로 갈 수 있다. 초대를 건너뛴 사람도, 초대한 친구가 다른 팀이 된 사람도 마찬가지다.
            // (홈 화면이 붙으면 거기서 초대한다.)
            TeamWaitingView(me: store.me.photo, friends: store.invited, chosen: chosen, news: news, warning: warning, isBusy: isBusy,
                            onChoose: choose, onConfirm: confirmTeammate, onInvite: inviteFriends,
                            resendAt: sentAt.addingTimeInterval(Self.resendGap), isResending: isResending, didResend: didResend, onResend: resend,
                            // 가입할 때 적은 내용이 이 기기에 남아 있을 때만 카드를 보여 줄 수 있다.
                            onCard: onboarding.nickname.trimmingCharacters(in: .whitespaces).isEmpty ? nil : { showsMyCard = true })
        case .asked:
            InviteAskView(inviter: store.pendingInvite, warning: warning, isBusy: isBusy, onAnswer: answer)
        case .pending:
            TeamPendingView(me: store.me.photo, inviter: store.acceptedInvite, warning: warning, isBusy: isBusy, onWithdraw: withdrawAcceptance)
        case .ended:
            if let ending = store.ending {
                TeamEndedView(ending: ending, me: store.me.photo, onClose: closeEnded, onInvite: inviteAfterEnding)
            }
        case .created:
            // 첫 약속은 호스트(초대한 사람)가 정한다. 초대받은 팀원은 되는 날만 고른다.
            TeamCreatedView(me: store.me.photo, mate: store.inviter, isHost: store.isHost) { go(store.isHost ? .profile : .days) }
        case .profile:
            TeamNameView(team: $team, me: store.me, mate: store.inviter, warning: warning, isBusy: isBusy) { saveTeam() }
        case .days:
            TeamDaysView(days: $plan.days, mateDays: mateDays, mateDaysKnown: mateDaysKnown, mateName: mateName) {
                // 약속이 이미 올라간 뒤(고치는 중)에는 팀원도 끝까지 고칠 수 있다.
                if store.isHost || store.plan != nil { go(.activity) } else { saveGuestDays() }
            }
        case .hosted:
            HostPlanningView(me: store.me.photo, mate: store.inviter, days: plan.days.count, warning: warning)
        case .activity:
            TeamActivityView(picked: $plan.activities, ideas: ideas, ideasAreForTeam: ideasAreForTeam) { go(.place) }
        case .place:
            TeamPlaceView(place: $plan.place, home: onboarding.region, homeCoordinate: onboarding.regionCoordinate,
                          deposits: store.heldCredits == 0, warning: warning, isBusy: isBusy) { savePlan() }
        case .ready:
            TeamSearchView(team: store.team ?? team, summary: planSummary, me: store.me.photo, mate: store.inviter, wait: wait,
                           onEdit: { editPlan() }, onMate: { showsMate = true }, isArriving: launch != nil, onPairFrame: { pairSpot = $0 })
        case .candidates:
            CandidatesView(round: store.match.round ?? CandidateRound(teams: [], deadline: .now), mateName: mateName,
                           warning: warning, isBusy: isBusy, onSubmit: submitVote)
        case .voted:
            VoteStatusView(round: store.match.round ?? CandidateRound(teams: [], deadline: .now), myPicks: store.match.myPicks ?? [],
                           matePicks: store.match.matePicks, me: store.me.photo, mate: store.inviter, warning: warning)
        case .matched:
            if let room = store.match.room {
                MatchedView(me: store.me.photo, mate: store.inviter?.photo, myTeam: (store.team ?? team).name, other: room.other) { enterRoom() }
            }
        case .missed, .empty:
            // 막다른 화면을 따로 두지 않는다. 찾는 화면에 머문 채 말만 바뀌고, 그동안에도 다음 후보를 기다린다.
            TeamSearchView(team: store.team ?? team, pause: stage == .missed ? .missed : .empty, onEditPlace: { editPlan(from: .place) },
                           summary: planSummary, me: store.me.photo, mate: store.inviter, wait: nil,
                           onEdit: { editPlan() }, onMate: { showsMate = true })
        case .room:
            RoomView(onClosed: closeRoom)
        }
    }

    /// 홈으로 가는 단추를 보일지. 시작 애니메이션·약속 올리기·고치는 중에는 숨기고, 방은 자기 머리줄에 따로 둔다.
    private var showsHomeButton: Bool {
        didSetUp && !isStarting && launch == nil && !isEditing && !isBusy
            && [.waiting, .asked, .pending, .profile, .days, .hosted, .activity, .place, .ready, .candidates, .voted, .missed, .empty, .ended].contains(stage)
    }

    /// 올린 약속을 세 마디로 줄인 것: 날짜, 하고 싶은 것, 장소.
    private var planSummary: [String] {
        let plan = store.plan ?? plan
        var items: [String] = []
        let days = plan.days.sorted()
        if let first = days.first {
            let text = first.formatted(.dateTime.month().day().weekday(.abbreviated))
            items.append(days.count > 1 ? tr("\(text) 외 \(days.count - 1)일") : text)
        }
        if let first = plan.activities.first {
            items.append(plan.activities.count > 1 ? tr("\(first.title) 외 \(plan.activities.count - 1)개") : first.title)
        }
        switch plan.place {
        case .nearHome: items.append(onboarding.region.isEmpty ? tr("사는 곳 근처") : tr("\(onboarding.region) 근처"))
        case .area(let name, _, _): items.append(name)
        case .anywhere: items.append(tr("어디든"))
        }
        return items
    }

    /// 올린 약속을 고친다. 되는 날부터 다시 지나가고, 마지막에 "약속 올리기"를 누르면 새 약속으로 바뀐다.
    private func editPlan(from first: Stage = .days) {
        if let posted = store.plan { plan = posted }
        isEditing = true
        go(first)
    }

    /// 고치던 것을 버리고 올려 둔 약속 그대로 찾는 화면에 돌아간다.
    private func cancelEdit() {
        if let posted = store.plan { plan = posted }
        isEditing = false
        go(.ready)
    }

    /// 초대를 다시 보낼 수 있는 간격(초). 친구에게 연달아 가지 않게 한다. 서버도 번호마다 같은 간격을 지켜야 한다.
    /// 시연 빌드에서는 눌러 보기 쉽게 20초이고 `-resendgap 초`로 바꿀 수 있다.
    static var resendGap: TimeInterval {
        #if DEBUG
        let wanted = UserDefaults.standard.double(forKey: "resendgap")
        if wanted > 0 { return wanted }
        #endif
        #if DEBUG || REEL_DEMO
        return 20
        #else
        return 180
        #endif
    }

    /// 아직 수락하지 않은 친구들에게 초대를 다시 보낸다.
    private func resend() {
        guard !isResending else { return }
        let phones = store.invited.filter { !$0.hasAccepted && !$0.hasDeclined }.map(\.id)
        guard !phones.isEmpty else { return }
        isResending = true
        warning = nil
        Task {
            do {
                try await onboarding.service.sendInvites(to: phones)
                sentAt = .now
                Haptic.success()
                withAnimation(.rState) { didResend = true }
                isResending = false
                try? await Task.sleep(for: .seconds(4))
                withAnimation(.rState) { didResend = false }
            } catch {
                isResending = false
                Haptic.warning()
                warning = error.onboardingFailure == .notConnected ? error.onboardingFailure.message : tr("보내지 못했어요. 연결을 확인하고 다시 눌러 주세요.")
            }
        }
    }

    private func go(_ next: Stage) {
        warning = nil
        stage = next
    }

    /// 채팅방에 들어갈 때도 시작 로고 애니메이션을 튼다 (2026-12-22 사용자 요청).
    /// 로고 장면이 지금 화면 위로 스르륵 덮이고, 그 뒤에서 방으로 바꿔 둔다. 로고를 지나쳐 들어가면 방이 멀리서 다가온다.
    private func enterRoom() {
        guard !isStarting else { return }
        withAnimation(.easeInOut(duration: 0.3)) { isStarting = true }
        Task {
            // 로고 장면이 다 덮은 뒤에 바꾼다. 덮이기 전에 바꾸면 방이 먼저 비쳐 보인다.
            // 로고가 열리는 때(onOpen)는 가장 이른 "동작 줄이기"에서도 0.5초 뒤라서 그 전에 끝난다.
            try? await Task.sleep(for: .milliseconds(320))
            var quiet = Transaction()
            quiet.disablesAnimations = true
            withTransaction(quiet) {
                isRevealed = false
                go(.room)
            }
        }
    }

    /// 어느 화면에서 시작할지 정한다: 받은 초대가 있으면 그 답부터, 이미 한 팀이면 축하부터,
    /// 내가 수락해 둔 초대가 있으면 친구의 결정을 기다리고, 아니면 내 초대의 답장을 기다린다.
    private func setUp() {
        guard !didSetUp else { return }
        #if DEBUG
        // 확인용: `-teamstage waiting|asked|pending|created|profile|days|activity|place|ready`로 실행하면 그 화면부터 보인다.
        if !Self.didJump, let name = UserDefaults.standard.string(forKey: "teamstage"), let wanted = Stage(rawValue: name) {
            Self.didJump = true
            // 온보딩 화면을 거치지 않고 바로 들어와도 `-fast YES`가 시연 서비스에 적용되게 한다.
            // 기다리기 화면에서는 수락 간격을 줄이지 않는다. 첫 수락이 곧바로 오면
            // "답장을 기다려요" 화면을 확인할 틈 없이 제목이 바뀐다.
            if wanted != .waiting, UserDefaults.standard.bool(forKey: "fast") {
                (onboarding.service as? DemoOnboardingService)?.pace = 0.05
            }
            if store.me.name.isEmpty { store.me.name = "하늘"; store.me.age = 24 }
            if store.me.photo == nil { store.me.photo = UserDefaults.standard.string(forKey: "photo").flatMap(UIImage.init(contentsOfFile:)) }
            // `-teamfriends 0…5`로 초대한 친구 수를 바꿔 볼 수 있다.
            if store.invited.isEmpty {
                let names = ["지우", "민서", "서연", "도윤", "하준"]
                let wantedCount = UserDefaults.standard.object(forKey: "teamfriends") == nil ? 2 : UserDefaults.standard.integer(forKey: "teamfriends")
                store.invited = names.prefix(max(0, min(wantedCount, 5))).enumerated().map {
                    InvitedFriend(id: "demo-\($0.offset)", name: $0.element, isMember: $0.offset % 2 == 1)
                }
                (onboarding.service as? DemoOnboardingService)?.invitedPhones = store.invited.map(\.id)
            }
            if onboarding.region.isEmpty { onboarding.setRegionName("마포구") }
            if wanted == .asked { store.pendingInvite = OnboardingInviter(token: "demo", name: "지우") }
            // `-teamguest YES`: 초대받아 들어온 팀원의 화면을 본다. `-teamstage hosted`도 팀원 화면이다.
            if UserDefaults.standard.bool(forKey: "teamguest") || wanted == .hosted { store.isHost = false }
            if wanted == .hosted { plan.days = Set(TeamDaysView.choices().prefix(3)) }
            // `-matephoto 파일경로`: 팀원(초대한 사람)의 사진. 팀이 된 순간의 움직임을 화면 녹화로 잴 때 쓴다.
            let matePhoto = UserDefaults.standard.string(forKey: "matephoto").flatMap(UIImage.init(contentsOfFile:))
            if wanted == .pending { store.acceptedInvite = OnboardingInviter(token: "demo", name: "지우", photo: matePhoto) }
            // `-teamstage ended -teamend inviteClosed|inviteCancelled|inviteExpired|sentExpired|teamLeft`: 끝맺음 화면을 본다.
            if wanted == .ended {
                let reason = UserDefaults.standard.string(forKey: "teamend").flatMap(TeamEnding.Reason.init(rawValue:)) ?? .inviteClosed
                store.ending = TeamEnding(reason: reason, name: reason == .sentExpired ? "" : "지우", photo: DemoFace.image(6))
            }
            if ![.waiting, .asked, .pending, .ended].contains(wanted), store.inviter == nil {
                store.inviter = User(id: "friend", name: "지우", age: 24, gender: store.me.gender, colorIndex: 6, photo: matePhoto)
            }
            // `-teamphoto mine|other|both`: 우리 팀·상대 팀에 팀 사진이 있는 모습을 본다(없으면 두 얼굴이 겹쳐 보인다).
            let teamPhoto = UserDefaults.standard.string(forKey: "teamphoto") ?? ""
            if ["mine", "both"].contains(teamPhoto) { team.photo = DemoFace.day }
            if [.place, .ready].contains(wanted) {
                team.name = "하늘지우"
                plan.days = Set(TeamDaysView.choices().prefix(3))
                plan.activities = [TeamActivity(title: "성수에서 저녁"), TeamActivity(ideaID: "cafe", title: "카페")]
            }
            // 후보·투표·방 화면은 시연 자료를 채워서 연다. `-roomplan choosing|chosen|missed|done|closed`로 약속 단계를
            // (chosen은 뭐 할지 정해짐, missed는 날짜가 지남, closed는 상대 팀이 나감), `-roomday N`으로 만나는 날을 바꾼다(0은 오늘, 1은 내일).
            if [.candidates, .voted, .matched, .missed, .empty, .room].contains(wanted) {
                team.name = "하늘지우"
                store.team = team
                store.plan = TeamPlan(days: Set(TeamDaysView.choices().prefix(3)), activities: [TeamActivity(ideaID: "cafe", title: "카페")])
                store.holdCredits()
                // `-slow YES`는 열 배 느리게: 보내는 중·올리는 중인 모습을 볼 때 쓴다.
                (store.meet as? DemoMeetService)?.pace = UserDefaults.standard.bool(forKey: "fast") ? 0.05 : UserDefaults.standard.bool(forKey: "slow") ? 10 : 1
                let round = DemoMeetService.sampleRound()
                switch wanted {
                case .candidates: store.match = MatchProgress(round: round)
                case .voted: store.match = MatchProgress(round: round, myPicks: [round.teams[0].id])
                case .missed: store.match = MatchProgress(missed: true)
                case .empty: store.match = MatchProgress(round: CandidateRound(teams: [], deadline: .now))
                default:
                    var room = DemoMeetService.room(with: round.teams[0])
                    if ["other", "both"].contains(teamPhoto) { room.other.photo = DemoFace.dusk }
                    let phase = UserDefaults.standard.string(forKey: "roomplan") ?? "choosing"
                    if let days = UserDefaults.standard.string(forKey: "roomday").flatMap(Int.init) ?? ["done": 0, "missed": -1][phase] {
                        room.plan.day = Calendar.current.date(byAdding: .day, value: days, to: TeamDaysView.choices()[0]) ?? room.plan.day
                    }
                    if ["chosen", "missed", "done"].contains(phase) {
                        for id in room.everyone { room.plan.picks[id] = [room.plan.options[0]] }
                        room.plan.activity = room.plan.options[0]
                    }
                    if phase == "done" { room.plan.checkedIn = Set(room.everyone) }
                    if phase == "closed" { room.closed = .otherLeft }
                    // `-roomchat YES`: 어제와 오늘의 대화를 채워서 연다. 말 묶음과 가운데 날짜·시각 줄을 확인할 때 쓴다.
                    // `-roomchat media`: 거기에 받은 사진과 음성을 더한다.
                    let wantsMedia = UserDefaults.standard.string(forKey: "roomchat") == "media"
                    if UserDefaults.standard.bool(forKey: "roomchat") || wantsMedia, room.other.members.count >= 2 {
                        let first = room.other.members[0].id, second = room.other.members[1].id
                        let calendar = Calendar.current
                        let yesterday = calendar.date(byAdding: .day, value: -1, to: .now) ?? .now
                        let evening = calendar.date(bySettingHour: 21, minute: 10, second: 0, of: yesterday) ?? yesterday
                        let lines: [(String, TimeInterval, String)] = [
                            (first, 0, "안녕하세요! 매칭돼서 반가워요"), (first, 20, "저희 둘 다 성수 자주 가요"),
                            (MeetRoom.me, 120, "안녕하세요!"), (MeetRoom.me, 150, "저희도 성수 좋아해요 ㅎㅎ"),
                            (MeetRoom.mate, 300, "카페 투어 어때요?")
                        ]
                        room.messages = lines.enumerated().map { index, line in
                            RoomMessage(id: "d\(index)", sender: line.0, text: line.2, date: evening.addingTimeInterval(line.1))
                        } + [
                            RoomMessage(id: "d5", sender: second, text: "좋아요 좋아요", date: .now.addingTimeInterval(-40 * 60)),
                            RoomMessage(id: "d6", sender: second, text: "한강 치맥도 좋은데 고민되네요", date: .now.addingTimeInterval(-39 * 60)),
                            RoomMessage(id: "d7", sender: MeetRoom.me, text: "저는 둘 다 골라 놓을게요!", date: .now.addingTimeInterval(-35 * 60))
                        ]
                        if wantsMedia {
                            room.messages += [
                                RoomMessage(id: "d8", sender: first, text: "", date: .now.addingTimeInterval(-34 * 60), attachment: .photo(DemoFace.image(3))),
                                RoomMessage(id: "d9", sender: first, text: "", date: .now.addingTimeInterval(-33.8 * 60), attachment: DemoVoice.make(seconds: 7).map { .voice($0) }),
                                RoomMessage(id: "d10", sender: MeetRoom.me, text: "", date: .now.addingTimeInterval(-33 * 60), attachment: DemoVoice.make(seconds: 12).map { .voice($0) }),
                                RoomMessage(id: "d11", sender: MeetRoom.me, text: "", date: .now.addingTimeInterval(-32.9 * 60), attachment: .photo(DemoFace.image(5)))
                            ]
                        }
                    }
                    (store.meet as? DemoMeetService)?.adopt(room)
                    store.match = MatchProgress(room: room)
                }
            }
            stage = wanted
            isStarting = UserDefaults.standard.bool(forKey: "teamcurtain")
            isRevealed = !isStarting
            if !isStarting { store.didSeeCurtain = true }
            didSetUp = true
            return
        }
        #endif
        stage = startStage
        didSetUp = true
    }

    /// 이 팀이 어디까지 왔는지 보고 시작할 화면을 고른다. 홈에서 팀을 눌러 들어올 때도 이것으로 정한다.
    private var startStage: Stage {
        // 팀이 끝나도 이미 열린 방과 정한 약속은 남는다(민준님 R2 Q3). 방이 있으면 방부터 보여 준다.
        if store.match.room != nil { return .room }
        if store.ending != nil { return .ended }
        if store.pendingInvite != nil { return .asked }
        guard store.inviter != nil else { return store.acceptedInvite != nil ? .pending : .waiting }
        if store.match.room != nil { return .room }
        if store.match.missed { return .missed }
        if let round = store.match.round {
            if round.teams.isEmpty { return .empty }
            return store.match.myPicks == nil ? .candidates : .voted
        }
        if store.plan != nil { return .ready }
        if let saved = store.team {
            team = saved
            return .days
        }
        if let draft = store.teamDraft {
            team = draft
            return .profile
        }
        return .created
    }

    // MARK: 후보와 투표

    /// 다음 후보 묶음을 기다린다. 오면 고르는 화면으로, 맞는 팀이 없었으면 그렇다고 알리는 화면으로 간다.
    private func watchRound() async {
        let searching: Set<Stage> = [.ready, .missed, .empty]
        while !Task.isCancelled, searching.contains(stage) {
            do {
                let round = try await store.meet.nextRound(team: store.activeID.uuidString)
                guard !Task.isCancelled, searching.contains(stage) else { return }
                warning = nil
                if round.teams.isEmpty {
                    // 이번에도 맞는 팀이 없었다. 그렇다고 알리고 계속 기다린다.
                    store.match = MatchProgress(round: round)
                    if stage != .empty { stage = .empty }
                    // 곧바로 다시 묻지 않는다(서버가 바로 답하는 경우에 쉴 새 없이 묻게 된다).
                    try? await Task.sleep(for: .seconds(4))
                    continue
                }
                store.match = MatchProgress(round: round)
                Haptic.success()
                stage = .candidates
                return
            } catch {
                // 서버 연결 전인 빌드에서는 찾는 화면에 그대로 머문다.
                guard !Task.isCancelled, error.onboardingFailure != .notConnected else { return }
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    /// 고른 팀들을 보낸다. 아무 팀도 고르지 않았으면(넘어가기) 이번 묶음을 닫고 다시 찾는다.
    private func submitVote(_ picks: Set<String>) {
        guard !isBusy else { return }
        isBusy = true
        Task {
            warning = nil
            do {
                try await store.meet.submitVote(picks, team: store.activeID.uuidString)
                isBusy = false
                if picks.isEmpty {
                    store.match = MatchProgress()
                    Haptic.light()
                    stage = .ready
                } else {
                    store.match.myPicks = picks
                    Haptic.success()
                    stage = .voted
                }
            } catch {
                isBusy = false
                Haptic.warning()
                warning = error.meetMessage(tr("보내지 못했어요. 연결을 확인하고 다시 눌러 주세요."))
            }
        }
    }

    /// 팀원의 투표와 이번 묶음의 결과를 차례로 기다린다.
    private func watchVotes() async {
        while !Task.isCancelled, stage == .voted {
            do {
                if store.match.matePicks == nil {
                    let picks = try await store.meet.teammateVote(team: store.activeID.uuidString)
                    guard !Task.isCancelled, stage == .voted else { return }
                    Haptic.light()
                    withAnimation(.rState) { store.match.matePicks = picks }
                }
                let outcome = try await store.meet.roundResult(team: store.activeID.uuidString)
                guard !Task.isCancelled, stage == .voted else { return }
                warning = nil
                switch outcome {
                case .matched(let room):
                    store.match = MatchProgress(room: room)
                    stage = .matched
                case .missed:
                    store.match = MatchProgress(missed: true)
                    Haptic.light()
                    stage = .missed
                }
                return
            } catch {
                guard !Task.isCancelled else { return }
                if error.onboardingFailure == .notConnected {
                    warning = OnboardingFailure.notConnected.message
                    return
                }
                warning = tr("연결이 끊겼어요. 다시 확인하고 있어요.")
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    /// 방이 닫혔다(만남을 마쳤거나 나갔다). 같은 팀으로 다음 약속을 올릴 수 있게 되는 날 고르기로 돌아간다.
    /// 팀이 끝난 뒤 남겨 둔 방이었으면: 내가 그만둔 팀은 자리를 지우고 홈으로, 팀원이 나간 팀은 끝맺음 화면으로 간다.
    private func closeRoom() {
        let room = store.match.room?.id
        store.match = MatchProgress()
        if let room { store.closeOutbox(of: room) }
        store.plan = nil
        plan = TeamPlan()
        mateDays = []
        mateDaysKnown = false
        isEditing = false
        if let ending = store.ending {
            if ending.reason == .selfLeft {
                store.showsHome = true
                store.removeTeam(id: store.activeID)
            } else {
                go(.ended)
            }
            return
        }
        go(.days)
    }

    // MARK: 친구 답장

    /// 내 초대에 친구가 수락할 때마다 그 친구를 켠다. 화면을 떠나면 그만둔다.
    /// 모두 답한 뒤에도 계속 묻는다: 새 수락은 오지 않지만, 7일이 지나 초대가 끝나면(inviteEnded) 알아야 한다.
    /// 연결이 끊기면 안내를 띄우고 잠시 뒤 다시 묻는다. 서버가 아직 없을 때(notConnected)만 그만둔다.
    private func watchAnswers() async {
        while !Task.isCancelled, stage == .waiting {
            let accepted = Set(store.invited.filter(\.hasAccepted).map(\.id))
            let declined = Set(store.invited.filter(\.hasDeclined).map(\.id))
            // 보낸 초대가 없으면 기다릴 것도 없다.
            guard !store.invited.isEmpty else { return }
            do {
                let phone = try await onboarding.service.nextAcceptance(excluding: accepted.union(dropped).union(declined))
                guard !Task.isCancelled, stage == .waiting else { return }
                guard let index = store.invited.firstIndex(where: { $0.id == phone }), !store.invited[index].hasAccepted else {
                    // 모르는 번호가 오면(서버와 목록이 어긋났거나 다른 팀에서 보낸 초대일 때) 다시 받지 않게 빼 두고, 잠깐 쉰 뒤 다시 묻는다.
                    dropped.insert(phone)
                    try? await Task.sleep(for: .seconds(1))
                    continue
                }
                warning = nil
                Haptic.success()
                withAnimation(reduceMotion ? .easeInOut(duration: 0.25) : .spring(duration: 0.5, bounce: 0.35)) {
                    store.invited[index].hasAccepted = true
                    news = store.invited[index].name
                    // 처음 수락한 친구를 미리 골라 둔다. 다른 친구가 수락하면 눌러서 바꿀 수 있다.
                    if chosen == nil { chosen = phone }
                }
            } catch {
                guard !Task.isCancelled else { return }
                if error.onboardingFailure == .notConnected {
                    warning = error.onboardingFailure.message
                    return
                }
                // 이 초대로 팀이 되지 않은 채 7일이 지났다(R2 Q1-A).
                if case .inviteEnded = error.onboardingFailure {
                    showEnding(TeamEnding(reason: .sentExpired))
                    return
                }
                warning = tr("연결이 끊겼어요. 다시 확인하고 있어요.")
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    /// 내 초대를 거절한 친구가 생기면 그 친구를 "어렵대요"로 바꾼다. 더 기다릴 친구가 없으면 다른 친구를 초대하도록 안내가 바뀐다.
    /// 수락했다가 취소한 친구(R2 Q2-B)도 서버가 여기로 알려 준다. 그 친구도 다시 함께하려면 새 초대가 필요하니 거절과 똑같이 보인다.
    private func watchDeclines() async {
        while !Task.isCancelled, stage == .waiting {
            // 수락한 친구도 취소할 수 있어서 계속 지켜본다. 이미 거절한 친구와 목록에서 뺀 친구만 다시 받지 않는다.
            let known = Set(store.invited.filter(\.hasDeclined).map(\.id)).union(dropped)
            guard store.invited.contains(where: { !$0.hasDeclined }) else { return }
            do {
                let phone = try await onboarding.service.nextDecline(excluding: known)
                guard !Task.isCancelled, stage == .waiting else { return }
                guard let index = store.invited.firstIndex(where: { $0.id == phone }), !store.invited[index].hasDeclined else {
                    dropped.insert(phone)
                    continue
                }
                Haptic.light()
                withAnimation(.rState) {
                    if news == store.invited[index].name { news = nil }
                    store.invited[index].hasAccepted = false
                    store.invited[index].hasDeclined = true
                    if chosen == phone { chosen = store.invited.first(where: \.hasAccepted)?.id }
                }
            } catch {
                guard !Task.isCancelled, error.onboardingFailure != .notConnected else { return }
                // 초대가 끝났으면 watchAnswers가 끝맺음 화면으로 보낸다.
                if case .inviteEnded = error.onboardingFailure { return }
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    /// 후보를 고를 수 있는 시간이 지나면 이번 후보는 접고 다시 찾는 화면으로 돌아간다.
    private func watchDeadline() async {
        guard let deadline = store.match.round?.deadline else { return }
        let left = deadline.timeIntervalSinceNow
        if left > 0 { try? await Task.sleep(for: .seconds(left)) }
        guard !Task.isCancelled, stage == .candidates, !isBusy else { return }
        store.match = MatchProgress()
        go(.ready)
    }

    private func choose(_ id: String) {
        guard !isBusy, store.invited.contains(where: { $0.id == id && $0.hasAccepted }) else { return }
        Haptic.select()
        warning = nil
        withAnimation(.spring(duration: 0.4, bounce: 0.3)) {
            chosen = id
            news = nil
        }
    }

    /// 고른 친구와 팀을 만든다. 그 사이 친구가 다른 팀이 됐으면 목록에서 빼고 알린다.
    private func confirmTeammate() {
        guard !isBusy, let friend = store.invited.first(where: { $0.id == chosen && $0.hasAccepted }) else { return }
        guard store.canAddTeam else { return warnTeamLimit() }
        let slot = store.activeID
        isBusy = true
        Task {
            warning = nil
            do {
                let mate = try await onboarding.service.chooseTeammate(phone: friend.id)
                isBusy = false
                // 기다리는 동안 이 자리가 바뀌었으면(초대가 끝났거나 다른 팀을 열었으면) 엉뚱한 자리에 쓰지 않는다.
                guard store.activeID == slot, stage == .waiting else { return }
                store.isHost = true
                store.inviter = User(id: "friend", name: mate.name.isEmpty ? friend.name : mate.name, age: store.me.age, gender: store.me.gender, colorIndex: mate.colorIndex, photo: mate.photo ?? friend.photo)
                news = nil
                stage = .created
            } catch {
                isBusy = false
                guard store.activeID == slot, stage == .waiting else { return }
                Haptic.warning()
                switch error.onboardingFailure {
                case .notConnected:
                    warning = OnboardingFailure.notConnected.message
                case .inviteEnded:
                    // 고르는 사이 7일이 지나 초대가 끝났다. 다시 눌러도 소용없으니 끝맺음 화면으로 간다.
                    showEnding(TeamEnding(reason: .sentExpired))
                case .taken:
                    dropped.insert(friend.id)
                    // 가입 값에서도 뺀다. 남겨 두면 "친구 초대하기"로 돌아갔다 올 때 이 친구가 기다리는 중으로 되살아난다.
                    onboarding.invited.removeAll { onboarding.invitePhone(of: $0) == friend.id }
                    withAnimation(.rState) {
                        store.invited.removeAll { $0.id == friend.id }
                        chosen = store.invited.first(where: \.hasAccepted)?.id
                        news = nil
                    }
                    warning = tr("\(friend.name) 님은 방금 다른 팀이 됐어요.")
                default:
                    warning = tr("팀을 만들지 못했어요. 다시 눌러 주세요.")
                }
            }
        }
    }

    // MARK: 받은 초대

    private func answer(_ accepts: Bool) {
        guard let inviter = store.pendingInvite, !isBusy else { return }
        // 팀은 네 개까지다. 수락했다가 뽑히면 다섯 번째 팀이 되니, 묻기 전에 막는다.
        if accepts, !store.canAddTeam { return warnTeamLimit() }
        let slot = store.activeID
        isBusy = true
        Task {
            warning = nil
            do {
                try await onboarding.service.answerInvite(token: inviter.token, accept: accepts)
                isBusy = false
                guard store.activeID == slot, stage == .asked else { return }
                if accepts {
                    store.pendingInvite = nil
                    // 수락해도 바로 팀이 되지 않는다. 초대한 친구가 수락한 사람 중에서 고른다.
                    store.acceptedInvite = inviter
                    Haptic.success()
                    stage = .pending
                } else {
                    // 거절한 초대는 남겨 둘 것이 없다. 홈에서 거절할 때처럼 이 자리를 지우고 홈으로 간다.
                    store.showsHome = true
                    store.removeTeam(id: slot)
                }
            } catch {
                isBusy = false
                guard store.activeID == slot, stage == .asked else { return }
                Haptic.warning()
                warning = error.onboardingFailure == .notConnected ? error.onboardingFailure.message : tr("답을 보내지 못했어요. 다시 눌러 주세요.")
            }
        }
    }

    /// 친구 고르기 화면으로 간다. 초대 링크로 가입해서 그 화면을 건너뛴 사람에게는 길 끝에 붙여 준다.
    private func inviteFriends() {
        // 다른 팀을 만들면서 남은 목록이 이 팀에 섞이지 않게 비우고 시작한다. 이미 초대한 친구는 끝낼 때 그대로 합쳐진다.
        onboarding.friends = []
        onboarding.invited = []
        onboarding.invitesFromMain = true
        if onboarding.path.last != .friend { onboarding.path.append(.friend) }
        store.phase = .signup
    }

    /// 내가 수락한 초대의 결과를 기다린다. 친구가 나를 고르면 팀이 되고, 초대가 끝나면(마감·취소·7일) 끝맺음 화면으로 간다.
    /// 친구가 다른 사람과 먼저 팀이 돼도 초대가 열려 있는 동안은 계속 기다린다(R2 Q1-A).
    private func watchChoice() async {
        guard let inviter = store.acceptedInvite else { stage = .waiting; return }
        while !Task.isCancelled, stage == .pending {
            do {
                let mate = try await onboarding.service.waitForInviterChoice(token: inviter.token)
                guard !Task.isCancelled, stage == .pending else { return }
                store.inviter = User(id: "friend", name: mate.name.isEmpty ? inviter.name : mate.name, age: store.me.age, gender: store.me.gender, colorIndex: mate.colorIndex, photo: mate.photo ?? inviter.photo)
                store.acceptedInvite = nil
                store.isHost = false
                warning = nil
                stage = .created
                return
            } catch {
                guard !Task.isCancelled else { return }
                switch error.onboardingFailure {
                case .notConnected:
                    warning = OnboardingFailure.notConnected.message
                    return
                case .inviteEnded(let reason):
                    showEnding(TeamEnding(reason: reason.receivedReason, name: inviter.name, photo: inviter.photo))
                    return
                case .taken:
                    // 예전 서버의 답(다른 친구를 골랐음). 새 규칙에서는 초대가 끝날 때만 알리니 마감으로 본다.
                    showEnding(TeamEnding(reason: .inviteClosed, name: inviter.name, photo: inviter.photo))
                    return
                default:
                    warning = tr("연결이 끊겼어요. 다시 확인하고 있어요.")
                    try? await Task.sleep(for: .seconds(5))
                }
            }
        }
    }

    // MARK: 끝남

    /// 초대나 팀이 끝났다. 이 자리를 끝난 자리로 바꾸고 끝맺음 화면으로 간다.
    private func showEnding(_ ending: TeamEnding) {
        Haptic.warning()
        store.acceptedInvite = nil
        store.ending = ending
        warning = nil
        news = nil
        stage = .ended
    }

    /// "확인": 끝난 자리를 목록에서 지우고 홈으로 간다.
    private func closeEnded() {
        store.showsHome = true
        store.removeTeam(id: store.activeID)
    }

    /// 실제로 생긴 팀이 이미 네 개다(민준님 R2: 기다리는 자리와 끝난 자리는 세지 않는다). 서버에 묻기 전에 알린다.
    private func warnTeamLimit() {
        Haptic.warning()
        warning = tr("팀은 \(AppStore.teamLimit)개까지예요. 다른 팀을 정리하면 이어서 할 수 있어요.")
    }

    /// 친구 고르기로 간다. 끝난 자리는 초대를 마칠 때 새 자리로 바뀐다(OnboardingModel.finish). 그 전에 뒤로 가면 이 화면이 그대로다.
    private func inviteAfterEnding() {
        inviteFriends()
    }

    /// 팀이 되기 전에 수락을 취소한다(R2 Q2-B). 이 자리를 지우고 홈으로 간다.
    private func withdrawAcceptance() {
        guard let invite = store.acceptedInvite, !isBusy else { return }
        let slot = store.activeID
        isBusy = true
        Task {
            warning = nil
            do {
                try await onboarding.service.withdrawAcceptance(token: invite.token)
                isBusy = false
                // 기다리는 사이 팀이 됐거나 초대가 끝났으면 그 화면을 그대로 둔다. 늦게 온 답으로 다른 자리를 지우지 않는다.
                guard store.activeID == slot, stage == .pending else { return }
                store.showsHome = true
                store.removeTeam(id: slot)
            } catch {
                isBusy = false
                guard store.activeID == slot, stage == .pending else { return }
                Haptic.warning()
                warning = error.meetMessage(tr("수락을 취소하지 못했어요. 다시 눌러 주세요."))
            }
        }
    }

    // MARK: 저장

    /// 초대받은 팀원: 내 되는 날만 올리고, 호스트가 첫 약속을 올리기를 기다린다.
    private func saveGuestDays() {
        guard !isBusy else { return }
        isBusy = true
        Task {
            warning = nil
            do {
                try await onboarding.service.saveMyDays(plan.days)
                isBusy = false
                Haptic.light()
                stage = .hosted
            } catch {
                isBusy = false
                Haptic.warning()
                warning = error.onboardingFailure == .notConnected ? error.onboardingFailure.message : tr("저장하지 못했어요. 연결을 확인하고 다시 눌러 주세요.")
            }
        }
    }

    /// 호스트가 첫 약속을 올리면 그 약속으로 찾는 화면에 간다. 이때부터 나도 고칠 수 있다.
    private func watchHostPlan() async {
        while !Task.isCancelled, stage == .hosted {
            do {
                let posted = try await onboarding.service.waitForHostPlan()
                guard !Task.isCancelled, stage == .hosted else { return }
                team = posted.team
                plan = posted.plan
                store.team = posted.team
                store.plan = posted.plan
                store.holdCredits()
                warning = nil
                Haptic.success()
                stage = .ready
                return
            } catch {
                guard !Task.isCancelled else { return }
                if error.onboardingFailure == .notConnected {
                    warning = OnboardingFailure.notConnected.message
                    return
                }
                warning = tr("연결이 끊겼어요. 다시 확인하고 있어요.")
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    private func saveTeam() {
        guard !isBusy else { return }
        team.name = team.name.trimmingCharacters(in: .whitespaces)
        team.intro = team.intro.trimmingCharacters(in: .whitespaces)
        isBusy = true
        let saved = team
        Task {
            warning = nil
            do {
                try await onboarding.service.saveTeam(saved)
                store.team = saved
                store.teamDraft = nil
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

    /// 약속을 올린다. 올리는 동안 약속 내용이 우리 팀으로 모였다가 위로 날아오르는 애니메이션이 화면을 덮는다
    /// (2026-12-19 사용자 요청). 저장에 실패하면 애니메이션을 걷고 안내한다.
    /// 처음 올릴 때 크레딧을 맡긴다(매칭되면 그대로 약속이 잡히므로, 매칭을 시작하기 전에 맡긴다. 2026-12-20 합의).
    private func savePlan() {
        guard !isBusy else { return }
        guard store.heldCredits > 0 || store.credits >= MeetPlan.deposit else {
            Haptic.warning()
            warning = tr("크레딧이 모자라요. 지금 \(store.credits) 있어요.")
            return
        }
        isBusy = true
        warning = nil
        pairSpot = nil
        if !reduceMotion { launch = .gathering }
        Task {
            let started = Date.now
            do {
                try await onboarding.service.savePlan(plan)
                store.plan = plan
                store.holdCredits()
                // 약속을 다시 올렸으니 "이번엔 이어지지 않았어요" 같은 지난 결과는 비운다(방이 열려 있을 때는 그대로 둔다).
                if store.match.room == nil { store.match = MatchProgress() }
                if !reduceMotion {
                    // 모이는 애니메이션이 끝날 때까지는 기다린다.
                    let left = PlanLaunchView.gatherTime - Date.now.timeIntervalSince(started)
                    if left > 0 { try? await Task.sleep(for: .seconds(left)) }
                    // 찾는 화면을 먼저 아래에 깔고, 팀이 그 화면의 제자리로 옮겨 간다. 다 가면 덮개를 움직임 없이 걷는다(같은 자리의 같은 팀이라 티가 나지 않는다).
                    isEditing = false
                    stage = .ready
                    try? await Task.sleep(for: .milliseconds(50))
                    launch = .lifting
                    Haptic.success()
                    try? await Task.sleep(for: .seconds(PlanLaunchView.liftTime))
                    var plain = Transaction()
                    plain.disablesAnimations = true
                    withTransaction(plain) { launch = nil }
                } else {
                    Haptic.success()
                    isEditing = false
                    stage = .ready
                }
                isBusy = false
            } catch {
                launch = nil
                isBusy = false
                Haptic.warning()
                warning = error.onboardingFailure == .notConnected ? error.onboardingFailure.message : tr("저장하지 못했어요. 연결을 확인하고 다시 눌러 주세요.")
            }
        }
    }
}

// MARK: - 화면 틀과 얼굴

/// 질문 하나짜리 화면. 온보딩 화면과 같은 모양이고 진행 막대만 없다.
struct TeamPage<Content: View, Footer: View>: View {
    let title: String
    let subtitle: String
    var warning: String?
    /// 거짓이면 제목과 안내 글을 숨긴다. 애니메이션이 끝난 뒤에 글이 나타나게 할 때 쓴다.
    var showsText = true
    @ViewBuilder var content: Content
    @ViewBuilder var footer: Footer

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                VStack(spacing: 28) {
                    OnboardingTitle(text: title)
                        .opacity(showsText ? 1 : 0)
                        .scaleEffect(showsText ? 1 : 0.8)
                        .blur(radius: showsText ? 0 : 8)
                        .accessibilityHidden(!showsText)
                    content
                    if !(warning ?? subtitle).isEmpty {
                        OnboardingCaption(text: warning ?? subtitle, isWarning: warning != nil)
                            .opacity(showsText ? 1 : 0)
                            .accessibilityHidden(!showsText)
                    }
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
        .onboardingTopFade()
        .onboardingBottomBar { footer }
    }
}

/// 동그란 얼굴. 사진이 없으면 앱 기본 프로필 그림이다.
struct TeamFace: View {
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

/// 홈(내 팀 목록과 내 정보)으로 가는 단추. 집 그림 대신 내 얼굴을 유리 테두리에 담는다
/// (2026-12-20 사용자 지적: 집 그림 단추가 볼품없다). 누르는 자리는 44pt다.
struct HomeButton: View {
    let photo: UIImage?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            TeamFace(photo: photo, size: 34)
                .padding(4)
                .contentShape(Circle())
                .onboardingGlass(in: Circle())
                .frame(width: 44, height: 44)
        }
        .buttonStyle(TapStyle())
        .accessibilityLabel(tr("홈"))
        .accessibilityHint(tr("내 팀 목록과 내 정보를 봐요"))
    }
}

/// 나와 팀원의 얼굴이 살짝 겹쳐 선 것. 유리끼리 닿아서 물방울처럼 이어진다.
struct TeamPair: View {
    let me: UIImage?
    let mate: UIImage?
    var size: CGFloat = 68

    var body: some View {
        // 두 얼굴은 겹치지 않는다: 왼쪽 사진이 오른쪽 유리 테두리를 덮던 것을 고쳤다 (2026-12-20 밤 사용자: "프로필 이미지가 살짝 겹침").
        // 유리 둘은 바짝 붙어 있어서 하나로 이어져 보인다. 묶음 너비는 얼굴 크기의 2.26배다.
        GlassGroup(spacing: size * 0.3) {
            HStack(spacing: size * 0.02) {
                TeamFace(photo: me, size: size).padding(size * 0.06).onboardingGlass(in: Circle())
                TeamFace(photo: mate, size: size).padding(size * 0.06).onboardingGlass(in: Circle())
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: - 시작 애니메이션

/// 팀 화면으로 들어갈 때의 시작 장면. Reel 로고가 한 줄로 그려진 뒤, 화면이 로고 쪽으로 다가가 로고를 지나쳐 들어간다.
/// 로고는 가까워질수록 커지며 초점이 흐려져 사라지고, 다음 화면은 멀리서 다가와 제자리에 선다.
/// (2026-12-19 사용자 요청: 커지는 전환으로 하되 완전히 자연스럽게.) 자연스럽게 보이도록 지킨 것:
///   · 로고와 다음 화면이 같은 진행값 하나로 함께 움직인다(따로 놀지 않는다).
///   · 크기는 곱으로 커진다(1 → 1.5 → 2.25 …). 더하기로 키우면 처음에 확 커졌다가 뒤에서 느려져 보인다.
///   · 로고는 화면 너비의 두 배쯤 되기 전에 다 사라져서, 큰 글자가 뒤의 화면을 덮지 않는다.
private struct StartCurtain: View {
    /// 다가가기 시작할 때. 뒤의 화면이 이때부터 나타난다.
    let onOpen: () -> Void
    /// 다 사라져서 이 화면을 치워도 될 때.
    let onDone: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drawn: CGFloat = 0
    /// 다 그려졌다. 이때부터는 가리지 않은 원본 그림을 보여 준다.
    @State private var isDrawn = false
    /// 로고를 지나쳐 들어가기 시작했는지. 이때부터는 로고 그림만 남긴다 (크게 키우는 동안 그릴 것을 줄인다).
    @State private var isZooming = false
    /// 숨을 들이쉬듯 살짝 물러난다.
    @State private var isBack = false
    /// 로고를 지나쳐 들어가는 정도 (0…1)
    @State private var through = 0.0
    @State private var isGone = false

    private let width: CGFloat = 190
    /// 지나쳐 들어가는 움직임. 천천히 떠나서 부드럽게 선다. 뒤의 화면도 같은 것을 쓴다.
    static let zoom = Animation.timingCurve(0.42, 0, 0.4, 1, duration: 1.25)

    var body: some View {
        ZStack {
            ReelBrand.background.ignoresSafeArea()
                .modifier(ZoomVeil(progress: through, isPlain: reduceMotion))
            // 그리는 동안에는 줄을 직접 그리고(겹치는 획이 미리 보이지 않게), 다 그려지면 그 위에 로고 그림을 스르륵 겹친다.
            ZStack {
                if !isZooming { ReelLogoStroke(width: width, drawn: drawn) }
                ReelMonoLogo(width: width).opacity(isDrawn ? 1 : 0)
            }
                .scaleEffect(isBack ? 0.93 : 1)
                .modifier(ZoomPast(progress: through, isPlain: reduceMotion))
                .opacity(isGone ? 0 : 1)
        }
        .accessibilityHidden(true)
        .task {
            if reduceMotion {
                drawn = 1
                isDrawn = true
                try? await Task.sleep(for: .milliseconds(500))
                onOpen()
                withAnimation(.easeOut(duration: 0.25)) { isGone = true; through = 1 }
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
            try? await Task.sleep(for: .milliseconds(260))
            withAnimation(.easeInOut(duration: 0.3)) { isDrawn = true }
            // 살짝 물러났다가,
            withAnimation(.easeInOut(duration: 0.42)) { isBack = true }
            try? await Task.sleep(for: .milliseconds(360))
            // 로고를 지나쳐 들어간다.
            isZooming = true
            Haptic.success()
            onOpen()
            withAnimation(Self.zoom) { through = 1 }
            try? await Task.sleep(for: .milliseconds(1_280))
            onDone()
        }
        // 그려지는 동안 화면 읽기 기능이 뒤의 화면을 읽지 않게 한다.
        .accessibilityAddTraits(.isModal)
    }
}

/// 로고가 화면 쪽으로 다가와 지나간다: 곱으로 커지고, 가까워질수록 초점이 흐려지며 사라진다.
private struct ZoomPast: ViewModifier, Animatable {
    var progress: Double
    /// 움직임을 줄인 화면에서는 커지지 않고 그 자리에서 사라지기만 한다.
    var isPlain = false
    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    @ViewBuilder
    func body(content: Content) -> some View {
        if isPlain {
            content.opacity(1 - progress)
        } else {
            moving(content)
        }
    }

    private func moving(_ content: Content) -> some View {
        content
            .scaleEffect(pow(8, progress))
            .blur(radius: 16 * ramp(progress, from: 0.3, to: 0.85))
            .opacity(1 - ramp(progress, from: 0.32, to: 0.72))
    }
}

/// 로고 뒤의 바탕. 로고가 다가오는 동안 걷힌다.
private struct ZoomVeil: ViewModifier, Animatable {
    var progress: Double
    var isPlain = false
    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        content.opacity(isPlain ? 1 - progress : 1 - ramp(progress, from: 0.26, to: 0.7))
    }
}

/// 다음 화면이 멀리서 다가와 제자리에 선다. 로고와 같은 진행값으로 움직인다.
struct ZoomArrive: ViewModifier, Animatable {
    var progress: Double
    var isPlain = false
    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        content
            // 0.72배에서 1배까지 곱으로 커진다.
            .scaleEffect(isPlain ? 1 : pow(0.76, 1 - progress))
            // 로고가 거의 사라진 다음에 드러난다(로고가 얼굴 위에 겹쳐 보이는 동안을 줄인다).
            .blur(radius: isPlain ? 0 : 10 * (1 - ramp(progress, from: 0.4, to: 0.88)))
            .opacity(ramp(progress, from: isPlain ? 0 : 0.42, to: isPlain ? 1 : 0.84))
    }
}

/// from에서 0, to에서 1이 되는 부드러운 경사
private func ramp(_ value: Double, from: Double, to: Double) -> Double {
    let t = min(max((value - from) / (to - from), 0), 1)
    return t * t * (3 - 2 * t)
}
