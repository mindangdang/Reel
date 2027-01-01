import SwiftUI

// 가입을 마친 뒤의 첫 흐름 (2026-12-18 밤 사용자 요청: "메인 화면이 아니라 이 흐름부터", 12-19 새벽에 다시 짬).
//   시작 애니메이션 → 친구 답장 기다리기(수락한 친구 중에서 한 명 고르기) → "우리 팀이 생겼어요"
//   → 팀 이름 → 약속 올리기: 언제 → 뭐 하고 → 어디서 → 어떤 팀 → 올리는 애니메이션
//   → 팀원의 확인을 기다리기 → 공개됨(맞는 팀 둘러보기) → 신청이 이어지면 네 명 방 (화면은 Explore/와 Room/에 있고 서버 일은 MeetService가 맡는다.)
// 초대를 받은 사람은 "수락할까요?" → "○○ 님이 팀을 정하면 알려 드릴게요" → "우리 팀이 생겼어요" → 호스트의 약속을 기다렸다가 → 확인하고 공개한다.
// 2026-12-25 새 기획: 앱이 상대 팀을 찾아 주지 않는다. 친구와 이미 잡은 약속의 일부 시간을 올리고, 두 사람이 모두 확인하면 공개되고, 팀이 직접 둘러보고 신청한다.
// 2026-12-22부터 이 화면이 곧 앱의 메인이다(MainView의 "내 팀" 탭). 기다리는 동안 머무는 화면(resting)에는 아래 탭 막대와
// 오른쪽 위 단추(알림·새 팀)가 함께 보이고, 하나씩 정해 가는 화면과 채팅방에서는 숨는다.
// 화면만 만들어 둔 것이다. 서버 일은 OnboardingService(친구 초대와 팀 만들기)와 MeetService(약속과 그 뒤)가 맡는다.
// 화면들은 TeamWaitingViews.swift(기다리기·수락·팀 생김), TeamPlanViews.swift(이름과 약속), TeamSearchViews.swift(올리기·올린 뒤)에 있다.

/// 팀 프로필. 상대 팀에게 보인다.
struct TeamProfile: Equatable {
    var name = ""
    var intro = ""
    /// 팀 사진(1280픽셀 정사각형). 없으면 두 사람의 사진을 함께 보여 준다(TeamAvatar).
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
    /// 처음 초대한 때. 초대는 이때부터 7일 동안 열려 있고, 다시 보내도 늘어나지 않는다(서버의 expires_at과 같다).
    var invitedAt = Date.now
    /// 마지막으로 보낸 때
    var sentAt = Date.now
}

struct TeamFlowView: View {
    /// hosted: 초대받은 팀원이 호스트가 첫 약속을 올리기를 기다리는 화면.
    /// days·activity·place·people: 약속을 이루는 네 가지 질문. edit: 올린 약속을 한눈에 보고 고치는 화면. review: 팀원이 올린 약속을 내가 확인하는 화면.
    /// picks: 방장이 날짜를 맡긴 약속에서 만날 날을 내가 고르는 화면. 고르면 review로 이어진다.
    /// ready: 약속을 올린 뒤의 메인(팀원의 확인을 기다리거나 공개된 상태).
    /// meeting: 채팅방에서 뒤로 나왔을 때의 화면. 만나기로 한 팀의 카드와 언제·어디서가 보인다(MeetingView).
    /// agreed·open: 네 명이 모두 동의해서 1만 원을 맡길 차례인 팀, 약속 없이 쉬는 팀(ApplyViews.swift).
    /// ended: 초대나 팀이 끝난 자리(TeamEnding). 새 친구 초대로 이어 준다.
    enum Stage: String {
        case waiting, asked, pending, created, profile, days, hosted, activity, place, people, edit, picks, review, ready, agreed, matched, meeting, room
        case open, ended
    }

    /// 기다리는 동안 머무는 화면들. 앱을 켰을 때 보이는 메인이라 탭 막대와 위쪽 단추들이 함께 있다.
    private static let resting: Set<Stage> = [.waiting, .asked, .pending, .hosted, .picks, .review, .ready, .agreed, .meeting, .open, .ended]
    /// 약속을 이루는 네 가지 질문
    private static let questions: Set<Stage> = [.days, .activity, .place, .people]
    /// 위쪽 단추 줄이 차지하는 높이. 화면의 제목이 이 줄의 가운데에 선다.
    private static let topRow: CGFloat = 56

    /// 시작 로고 장면과 위쪽 단추. 그리는 일은 메인(MainView)이 하고, 이 화면은 언제 보일지 정한다.
    let scene: MainScene

    #if DEBUG
    /// 확인용 실행 인자(`-teamstage`)는 앱을 켠 뒤 한 번만 적용한다. 다른 팀에 다녀와도 화면을 처음 값으로 되돌리지 않는다.
    private static var didJump = false
    #endif

    @Environment(AppStore.self) private var store
    @Environment(OnboardingModel.self) private var onboarding
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var stage: Stage = .waiting
    /// 다른 팀이 되어 목록에서 뺀 친구의 번호. 서버가 다시 알려 주지 않도록 nextAcceptance에 함께 넘긴다.
    @State private var dropped: Set<String> = []
    @State private var didSetUp = false
    /// 이 화면이 맡은 팀
    @State private var slot: UUID?
    @State private var warning: String?
    @State private var isBusy = false
    @State private var team = TeamProfile()
    @State private var plan = TeamPlan()
    /// 팀원으로 고른 친구(InvitedFriend.id)와, 방금 수락한 친구의 이름
    @State private var chosen: String?
    @State private var news: String?
    /// 약속을 올리는 애니메이션. nil이면 보이지 않는다.
    @State private var launch: PlanLaunchView.Phase?
    /// 다음 화면에서 만나는 때의 큰 글자가 놓이는 자리(화면 전체 좌표). 약속을 올리며 화면을 채웠던 글자가 이 자리로 줄어든다.
    @State private var whenSpot: CGRect?
    /// 그 아래 낱말(날짜, 동네, 할 것)마다의 자리
    @State private var lineSpots: [String: CGRect] = [:]
    /// 새 화면이 들어오는 쪽. 앞으로 갈 때는 아래에서(1), 뒤로 갈 때는 위에서(-1) 온다.
    @State private var way: CGFloat = 1
    @State private var showsHostOnly = false
    @State private var isResending = false
    @State private var didResend = false
    /// 올린 약속을 고치는 중인지. 고치는 동안에는 "취소"로 보던 화면에 돌아갈 수 있다.
    @State private var isEditing = false
    /// 올린 약속의 칸을 바로 눌러 고치기 시작했는지. 바꾼 것 없이 나오면 보던 화면으로 곧장 돌아간다.
    @State private var isQuick = false
    /// 고치기 시작할 때 올라가 있던 약속. 그 사이 팀원이 고치거나 내렸으면 이것과 달라진다.
    @State private var base: TeamPlan?
    /// 고칠 질문에 들어올 때의 답
    @State private var before = TeamPlan()
    /// 약속을 정하는 첫 화면. 새로 올릴 때는 날짜부터, 고칠 때는 한눈에 보는 화면(edit)부터다.
    @State private var firstStep = Stage.days
    /// 보내고 받은 신청들을 보는 창
    @State private var showsApplications = false

    private var mateName: String { store.inviter?.name ?? "" }
    private var isStarting: Bool { scene.isPlaying }
    private var isResting: Bool { Self.resting.contains(stage) }
    /// 약속을 정하는 첫 단계에서 "취소"로 돌아갈 곳이 있는지: 올린 약속을 고치는 중이거나, 쉬던 팀이 새 약속을 올리는 중이다.
    private var canCancel: Bool { (isEditing || store.idle != nil) && stage == firstStep }
    /// 약속을 하나씩 정해 가는 화면에서 바로 앞 단계. 첫 단계에는 없다. 고른 것은 돌아가도 그대로 남는다.
    private var previous: Stage? {
        guard stage != firstStep, launch == nil, !isBusy else { return nil }
        // 올린 약속을 고칠 때는 질문 하나만 들렀다가 한눈에 보는 화면으로 돌아온다.
        if isEditing { return Self.questions.contains(stage) || stage == .picks ? .edit : nil }
        switch stage {
        case .activity: return .days
        case .place: return .activity
        case .people: return .place
        // 고른 날을 바꾸러 왔으면 확인하던 화면으로 돌아간다.
        case .picks: return store.plan?.day != nil ? .review : nil
        default: return nil
        }
    }
    /// 팀원이 자기 휴대폰에서 한 일(약속을 올리고 고치고 내린 것, 팀을 나간 것)을 함께 지켜보는 중인지. 신청이 오가는 것은 TeamWatchers가 받는다.
    private var watchesMate: Bool { didSetUp && !isStarting && store.activeSlot.sharesNews }

    /// 화면과, 그 위에 떠 있는 것들
    private var layers: some View {
        ZStack {
            Ground(tone: tone).ignoresSafeArea()
            Group {
                if didSetUp {
                    page
                        // 제목은 어느 화면에서나 위쪽 단추와 같은 줄에 선다. 줄을 통째로 비우면 가운데가 허전하다 (2027-01-01 사용자: "여기가 좀 비지 않나?").
                        .environment(\.topRow, Self.topRow)
                        .environment(\.topSide, isResting && store.showsInbox && store.showsNewTeam ? 90 : 58)
                        .modifier(EdgeBack(action: previous.map { step in { goBack(to: step) } }))
                        // 약속을 올리는 동안에는 큰 글자만 남는다. 앞 화면이 뒤에 비치면 글자가 겹쳐 읽을 수 없다.
                        .opacity(launch != nil && stage != .ready ? 0 : 1)
                        // 팀이 생긴 순간과 팀 이름은 한 화면이다. 두 이름의 글자가 그대로 팀 이름이 된다.
                        .id(stage == .profile ? .created : stage)
                        // 앞 화면은 짧게 물러나고, 새 화면은 칸마다 한 줄기로 들어온다(Rise).
                        .transition(.asymmetric(insertion: .identity, removal: .opacity.animation(.easeOut(duration: 0.18))))
                }
            }
            // 시작 로고를 지나쳐 들어가는 동안, 화면은 멀리서 다가와 제자리에 선다(로고와 같은 움직임).
            .modifier(ZoomArrive(progress: scene.isRevealed ? 1 : 0, isPlain: reduceMotion))
            // 저장하는 동안에는 취소할 수 없다. 저장이 끝난 뒤의 값과 화면이 어긋난다.
            if canCancel, launch == nil, !isBusy {
                Button(action: cancelEdit) {
                    // 글자로 쓰면 다른 나라 말에서 제목을 가린다. 옆 화면들의 뒤로 단추와 같은 크기의 동그라미로 둔다.
                    Image(systemName: "xmark")
                        .font(.subheadline.weight(.bold))
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                        .onboardingGlass(in: Circle())
                }
                .buttonStyle(TapStyle(bounce: 0))
                .accessibilityLabel(tr("취소"))
                .accessibilityHint(tr("고치지 않고 돌아가요"))
                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                .padding(.leading, 16)
                .padding(.top, 8)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .transition(.opacity)
            }
            if let previous {
                Button { goBack(to: previous) } label: {
                    Image(systemName: "chevron.left")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.primary)
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                        .onboardingGlass(in: Circle())
                }
                .buttonStyle(TapStyle())
                .accessibilityLabel(tr("뒤로"))
                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                .padding(.leading, 16)
                .padding(.top, 8)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .transition(.opacity)
            }
            if let launch {
                PlanLaunchView(phase: launch, word: plan.bigWhen, spot: whenSpot, lines: PlanWords.lines(of: plan.allWords), spots: lineSpots, onLanded: finishLaunch)
                    .transition(.opacity)
                    .zIndex(1)
            }
        }
        .animation(.smooth(duration: 0.45), value: stage)
        .animation(.smooth(duration: 0.3), value: launch == nil)
        .animation(Ground.turn, value: tone)
        .foregroundStyle(.white)
        .tint(tone.ink)
        .environment(\.vibe, tone)
        .environment(\.riseWay, way)
        .onChange(of: tone, initial: true) { _, new in scene.tone = new }
    }

    /// 화면마다의 두 색. 약속을 하나씩 정할 때마다 바탕이 바뀌되, 이어지는 화면끼리는 가까운 색이다. 멀리 건너뛰면 바뀌는 순간이 번쩍인다.
    private var tone: Tone {
        // 올리는 동안 이미 다음 화면의 색으로 물든다.
        if launch != nil { return .navy }
        switch stage {
        case .waiting, .asked: return .red
        case .pending, .hosted: return .wine
        case .created, .profile: return .pink
        case .days: return .orange
        case .activity: return .forest
        case .place: return .teal.pale
        case .people: return .blue
        case .edit, .picks, .review: return .navy
        case .ready: return store.activeSlot.approval == .published ? .blue : .navy
        case .agreed: return .forest
        case .matched, .meeting, .room: return .blue
        case .open: return .sky
        case .ended: return .calm
        }
    }

    /// 자리의 값에 맞춰 화면을 옮기는 일들
    private var synced: some View {
        Held(isHeld: slot != nil && slot != store.activeID, content: layers)
        // 어디까지 왔는지는 처음 그릴 때 바로, 움직임 없이 정한다. 늦게 정하면 팀이나 탭을 옮길 때 빈 화면이 먼저 보였다가 내용이 나타난다.
        // 다른 탭을 보고 돌아왔으면, 그 사이 온 소식에 맞는 화면으로 옮긴다.
        .onAppear {
            var plain = Transaction()
            plain.disablesAnimations = true
            if didSetUp { catchUp() } else { withTransaction(plain) { setUp() } }
            withTransaction(plain) { beginIfAsked() }
        }
        // 팀을 바꾸는 순간에는 새 화면이 어디까지 왔는지 정해진 다음에 알린다. 그래야 단추가 깜빡이지 않는다.
        .onChange(of: didSetUp ? [showsFace, showsFace && isResting] : [], initial: true) { _, shows in
            guard let face = shows.first, let actions = shows.last else { return }
            scene.showsFace = face
            scene.showsActions = actions
        }
        // 적다가 다른 팀에 다녀와도 이름과 사진, 고르던 약속이 남아 있게 자리에 적어 둔다.
        .onChange(of: team) { if stage == .profile { store.teamDraft = team } }
        .onChange(of: plan) { _, draft in if store.plan == nil, !isEditing, Self.questions.contains(stage) { store.edit(slot: store.activeID) { $0.planDraft = draft } } }
        // 자리의 값이 이 화면 밖에서 바뀌었으면(다른 탭을 보는 동안 온 답, 팀원이 한 일, 차단) 맞는 화면으로 옮긴다.
        .onChange(of: store.activeSlot.stage) { catchUp() }
        // 서버 답을 기다리는 동안 온 소식은, 답이 온 뒤에 한꺼번에 맞춘다.
        .onChange(of: isBusy) {
            guard !isBusy else { return }
            catchUp()
            followMate()
        }
        .onChange(of: store.plan) { followMate() }
    }

    var body: some View {
        synced
        .announcesWarning(warning)
        .alert(tr("시간은 방장인 \(mateName) 님이 정해요"), isPresented: $showsHostOnly) {
            Button(tr("확인"), role: .cancel) {}
        } message: {
            Text(tr("바꾸고 싶으면 \(mateName) 님에게 말해 주세요."))
        }
        .sheet(isPresented: $showsApplications) { ApplicationsView(slot: store.activeID) }
        .task(id: watchesMate) { if watchesMate { await store.watchMate(of: store.activeID, isShown: true) } }
        // 답장을 기다리는 동안에는 거절한 친구도 함께 지켜본다.
        .task(id: stage == .waiting && didSetUp && !isStarting) {
            if stage == .waiting, didSetUp, !isStarting { await watchDeclines() }
        }
        // 화면마다 서버에 묻는 일. 화면이 바뀌면 앞의 일은 그만둔다.
        .task(id: stage.rawValue + (didSetUp ? "" : "-") + (isStarting ? "*" : "")) {
            guard didSetUp else { return }
            switch stage {
            // 시작 애니메이션이 끝난 뒤에 묻는다. 그 전에 답이 오면 애니메이션 도중에 화면이 바뀐다.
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
            TeamWaitingView(me: store.me.photo, friends: store.invited, chosen: chosen, news: news, warning: warning, isBusy: isBusy,
                            onChoose: choose, onConfirm: confirmTeammate, onPick: { onboarding.pickFriends(for: store, picked: $0) }, onInvite: inviteFriends,
                            resendAt: store.activeSlot.invitesSentAt.addingTimeInterval(Self.resendGap), isResending: isResending, didResend: didResend, onResend: resend)
        case .asked:
            InviteAskView(inviter: store.pendingInvite, warning: warning, isBusy: isBusy, onAnswer: answer)
        case .pending:
            TeamPendingView(me: store.me.photo, inviter: store.acceptedInvite, warning: warning, isBusy: isBusy, onWithdraw: withdrawAcceptance)
        case .ended:
            if let ending = store.ending {
                TeamEndedView(ending: ending, me: store.me.photo, onClose: closeEnded, onInvite: inviteFriends)
            }
        case .created where !store.isHost:
            // 첫 약속은 호스트(초대한 사람)가 올린다. 초대받은 팀원은 기다렸다가 확인한다.
            TeamCreatedView(me: store.me, mate: store.inviter) {
                store.edit(slot: store.activeID) { $0.sawTeamMade = true }
                go(startStage)
            }
        case .created, .profile:
            TeamNameView(team: $team, me: store.me, mate: store.inviter, warning: warning, isBusy: isBusy, isBorn: stage == .created, onBorn: born) { saveTeam() }
        case .days:
            PlanDayView(plan: $plan, mateName: mateName, isHost: store.isHost, taken: store.taken(besides: store.activeID), action: nextTitle) { answered(.activity) }
        case .hosted:
            HostPlanningView(me: store.me.photo, mate: store.inviter, warning: warning)
        case .activity:
            PlanActivityView(picked: $plan.activities, action: nextTitle) { answered(.place) }
        case .place:
            PlanPlaceView(place: $plan.place, home: onboarding.region, homeCoordinate: onboarding.regionCoordinate, action: nextTitle) { answered(.people) }
        case .people:
            PlanMixView(mixes: $plan.mixes, action: isEditing ? tr("완료") : tr("약속 올리기"), warning: warning, isBusy: isBusy) {
                if isEditing { answered(.edit) } else { savePlan() }
            }
        case .edit:
            PlanReviewView(plan: plan, title: tr("어떤 걸 바꿀까요?"), guide: editGuide,
                           action: tr("다시 올리기"), isReady: plan != store.plan, warning: warning, isBusy: isBusy,
                           onPick: change, onClose: store.plan == nil ? nil : closePlan) { savePlan() }
        case .picks:
            MateDayView(plan: isEditing ? plan : store.plan ?? plan, mateName: mateName, taken: store.taken(besides: store.activeID), action: nextTitle, onDone: pickDay)
        case .review:
            PlanReviewView(plan: store.plan ?? plan, title: store.activeSlot.reviewText, guide: "",
                           action: tr("공개하기"), warning: warning, isBusy: isBusy, onPick: change, onEdit: editPlan) { approvePlan() }
        case .ready:
            PostedPlanView(plan: store.plan ?? plan, mate: store.inviter,
                           approval: store.activeSlot.approval,
                           onPick: changeNow, onEdit: editPlan, onExplore: explore, isArriving: launch == .gathering || launch == .lifting, isCarried: launch != nil, onSpot: { whenSpot = $0 }, onLineSpot: { lineSpots[$0] = $1 },
                           news: store.activeSlot.applicationNews, onNews: { showsApplications = true })
        case .agreed:
            if let agreed = store.activeSlot.agreed {
                AgreedView(application: agreed, warning: warning, isBusy: isBusy) { pay(agreed) }
            }
        case .matched:
            if let room = store.match.room {
                MatchedView(me: store.me, mate: store.inviter, other: room.other, plan: room.plan, isOpen: room.isOpen()) { enterRoom() }
            }
        case .open:
            OpenTeamView(idle: store.idle, me: store.me, mate: store.inviter, onPost: startPosting)
        case .meeting:
            if let room = store.match.room {
                MeetingView(room: room, isLast: store.ending != nil, onEnter: { go(.room) }, onClose: closeDeadRoom,
                            onMore: store.canAddPlan(beside: store.activeID) ? { store.addPlan(beside: store.activeID) } : nil,
                            onNewTeam: store.canAddTeam ? { onboarding.startNewTeam(in: store) } : nil, onSkip: skipToOpen)
            }
        case .room:
            RoomView(onBack: { go(.meeting) }, onClosed: closeRoom)
        }
    }

    /// 왼쪽 위 내 얼굴을 보일지. 시작 애니메이션·약속 올리기·고치는 중에는 숨기고, 방은 자기 머리줄에 따로 둔다.
    private var showsFace: Bool {
        !isStarting && launch == nil && !canCancel && !isBusy && previous == nil && (isResting || [.profile, .days, .activity, .place, .people].contains(stage))
    }

    /// 고치면 어떻게 되는지. 오간 신청은 앞의 약속에 동의한 것이라, 바뀐 내용으로 네 명이 다시 동의해야 한다.
    private var editGuide: String {
        let guide = tr("고치면 \(mateName) 님이 다시 확인해야 공개돼요.")
        return store.activeSlot.hadApplications || store.activeSlot.applications.contains { $0.state != .ended } ? guide + "\n" + tr("진행 중인 신청은 네 명이 다시 동의해요.") : guide
    }
    /// 질문 화면의 아래 단추. 새로 올릴 때는 다음 질문으로, 고칠 때는 한눈에 보는 화면으로 간다.
    private var nextTitle: String { isEditing ? tr("완료") : tr("다음") }

    /// 쉬던 팀이 새 약속을 올린다. 내렸거나 시간이 지난 약속이 있으면 그 답들에서 시작한다.
    private func startPosting() {
        plan = store.activeSlot.planDraft ?? TeamPlan()
        firstStep = .days
        go(.days)
    }

    /// 탐색에서 "약속 올리기"를 누르고 왔으면 바로 첫 질문을, "약속 수정하기"를 누르고 왔으면 고치는 화면을 보여 준다.
    private func beginIfAsked() {
        guard let asked = store.posting, asked == slot, asked == store.activeID else { return }
        store.posting = nil
        if stage == .open { startPosting() } else if stage == .ready { editPlan() }
    }

    /// 올린 약속을 고친다. 한눈에 보는 화면에서 바꿀 줄만 눌러 고치고, "다시 올리기"를 누르면 새 약속으로 바뀐다.
    private func editPlan() {
        startEditing()
        go(.edit)
    }

    private func startEditing() {
        if let posted = store.plan { plan = posted }
        base = store.plan
        isQuick = false
        isEditing = true
        firstStep = .edit
    }

    /// 한눈에 보는 화면에서 줄을 눌렀다. 그 질문으로 가고, 마치면 한눈에 보는 화면으로 돌아온다. 팀원이 올린 약속을 확인하다가 눌러도 고치기가 된다.
    private func change(_ question: PlanQuestion) {
        guard allows(question) else { return }
        // 확인하다가 맡은 날만 다시 고르는 것은 약속을 고치는 것이 아니다.
        if question == .day, picksDay, !isEditing { return go(.picks, isBack: true) }
        if !isEditing { startEditing() }
        before = plan
        switch question {
        case .day: go(picksDay ? .picks : .days)
        case .activity: go(.activity)
        case .place: go(.place)
        case .people: go(.people)
        }
    }

    /// 방장이 날짜를 맡겨서 내가 날을 고르는 약속인지. 이미 골랐어도 공개하기 전까지는 다시 고를 수 있다.
    private var picksDay: Bool { !store.isHost && !(isEditing ? plan : store.plan ?? plan).openDays.isEmpty }

    /// 맡은 날을 골랐다. 약속 전체를 보고 확인하러 간다.
    private func pickDay(_ day: Date) {
        if isEditing {
            plan.day = day
            return go(.edit)
        }
        store.edit(slot: store.activeID) { $0.plan?.day = day }
        go(.review)
    }

    /// 올린 약속의 시간은 방장만 바꾼다 (2026-12-31 사용자: "방장이 기본적으로 시간 정할 권한을 갖음"). 이미 지난 약속은 누구든 날부터 다시 고른다.
    private func allows(_ question: PlanQuestion) -> Bool {
        guard question == .day, !store.isHost, !picksDay, let posted = store.plan, !posted.hasStarted else { return true }
        Haptic.warning()
        showsHostOnly = true
        return false
    }

    /// 올린 약속의 칸을 바로 눌렀다.
    private func changeNow(_ question: PlanQuestion) {
        guard allows(question) else { return }
        startEditing()
        isQuick = true
        change(question)
    }

    /// 질문 하나에 답했다. 새로 올릴 때는 다음 질문으로, 고칠 때는 한눈에 보는 화면으로 간다.
    private func answered(_ next: Stage) {
        guard isEditing else { return go(next) }
        isQuick && plan == store.plan ? cancelEdit() : go(.edit)
    }

    /// 앞 화면으로 돌아간다. 고치던 질문의 답을 비운 채 나가면 들어올 때의 답으로 되돌린다: 빈 약속은 올릴 수 없다.
    private func goBack(to step: Stage) {
        if isEditing {
            if plan.day == nil, !plan.asksDay { (plan.day, plan.start, plan.length, plan.openDays) = (before.day, before.start, before.length, before.openDays) }
            if plan.activities.isEmpty { plan.activities = before.activities }
            if plan.place == nil { plan.place = before.place }
            if isQuick, plan == store.plan { return cancelEdit() }
        }
        go(step, isBack: true)
    }

    /// 고치던 것을 버리고 올려 둔 약속 그대로 보던 화면에 돌아간다. 올린 약속이 없던 팀은 쉬는 화면으로 간다.
    private func cancelEdit() {
        if let posted = store.plan { plan = posted }
        // 약속을 더 잡다가 그만두면 그 자리를 지우고 앞의 약속으로 돌아간다.
        if store.plan == nil, !store.siblings(of: store.activeID).isEmpty { return store.removeActiveTeam() }
        stopEditing()
    }

    private func stopEditing() {
        isEditing = false
        firstStep = .days
        go(startStage, isBack: true)
    }

    /// 약속을 고르거나 고치는 사이에 팀원이 먼저 올리거나 고치거나 내렸으면, 하던 것을 이어 가지 않고 지금 약속을 보여 준다.
    /// 그대로 두면 팀원의 약속을 모르고 덮어쓴다. 시간이 지나 끝난 약속이면 그대로 고쳐서 다시 올릴 수 있다.
    private func followMate() {
        guard didSetUp, !isBusy, launch == nil, slot == store.activeID else { return }
        let now = store.plan
        // 약속이 끝나 화면이 바뀌는 동안에도 마지막 내용이 보이게 적어 둔다.
        if let now, isResting { plan = now }
        let isStale = isEditing ? now != base && !(now == nil && store.idle == .expired) : now != nil && Self.questions.contains(stage)
        guard isStale else { return }
        Haptic.warning()
        stopEditing()
    }

    /// 맞는 팀을 둘러보러 간다. 이 팀의 약속이 기준이다.
    private func explore() {
        store.explore.base = store.activeID
        // 앞서 다른 팀으로 둘러보던 것은 접는다. 그 팀의 소식(네 명이 모두 동의함)이 이 팀의 둘러보기를 가리지 않게.
        if store.explore.query?.team != store.activeID { store.explore.query = nil }
        store.isExploring = true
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
        let slot = store.activeID
        isResending = true
        warning = nil
        Task {
            do {
                try await onboarding.service.sendInvites(to: phones)
                store.edit(slot: slot) { mine in
                    mine.invitesSentAt = .now
                    for index in mine.invited.indices where phones.contains(mine.invited[index].id) { mine.invited[index].sentAt = .now }
                }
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

    private func go(_ next: Stage, isBack: Bool = false) {
        warning = nil
        way = isBack ? -1 : 1
        stage = next
    }

    /// 시연 빌드에서만: 만나는 때를 다섯 시간 뒤로 당겨, 채팅방이 열린 모습을 바로 본다.
    private var skipToOpen: (() -> Void)? {
        #if DEBUG || REEL_DEMO
        guard UserDefaults.standard.object(forKey: "reel.showDemoButtons") as? Bool ?? true else { return nil }
        return {
            let calendar = Calendar.current, soon = Date.now + 5 * 3_600
            withAnimation(.smooth(duration: 0.6)) {
                store.match.room?.plan.day = calendar.startOfDay(for: soon)
                store.match.room?.plan.hour = calendar.component(.hour, from: soon)
                store.match.room?.plan.minute = 0
            }
            if let room = store.match.room { (store.meet as? DemoMeetService)?.adopt(room) }
        }
        #else
        return nil
        #endif
    }

    /// 매칭된 상대 팀을 다 만나 봤다. 채팅방이 이미 열렸으면 방으로, 아니면 언제 열리는지 보이는 약속 화면으로 간다.
    /// 채팅방에 들어갈 때도 시작 로고 애니메이션을 튼다 (2026-12-22 사용자 요청).
    /// 로고 장면이 지금 화면 위로 스르륵 덮이고, 그 뒤에서 방으로 바꿔 둔다. 로고를 지나쳐 들어가면 방이 멀리서 다가온다.
    private func enterRoom() {
        guard !isStarting, let room = store.match.room else { return }
        guard room.isOpen() else {
            go(.meeting)
            store.match.isNew = false
            return
        }
        withAnimation(.easeInOut(duration: 0.3)) { scene.isPlaying = true }
        Task {
            // 로고 장면이 다 덮은 뒤에 바꾼다. 덮이기 전에 바꾸면 방이 먼저 비쳐 보인다.
            // 로고가 열리는 때(onOpen)는 가장 이른 "동작 줄이기"에서도 0.5초 뒤라서 그 전에 끝난다.
            try? await Task.sleep(for: .milliseconds(320))
            var quiet = Transaction()
            quiet.disablesAnimations = true
            withTransaction(quiet) {
                scene.isRevealed = false
                store.match.isNew = false
                go(.room)
            }
        }
    }

    /// 어느 화면에서 시작할지 정한다: 받은 초대가 있으면 그 답부터, 이미 한 팀이면 축하부터,
    /// 내가 수락해 둔 초대가 있으면 친구의 결정을 기다리고, 아니면 내 초대의 답장을 기다린다.
    private func setUp() {
        guard !didSetUp else { return }
        slot = store.activeID
        #if DEBUG
        // 확인용: `-teamstage waiting|asked|pending|created|profile|days|activity|place|people|edit|picks|review|ready|…`(Stage의 이름)로 실행하면 그 화면부터 보인다.
        if !Self.didJump, let name = UserDefaults.standard.string(forKey: "teamstage"), let wanted = Stage(rawValue: name) {
            Self.didJump = true
            // 온보딩 화면을 거치지 않고 바로 들어와도 `-fast YES`가 시연 서비스에 적용되게 한다.
            // 기다리기 화면에서는 수락 간격을 줄이지 않는다. 첫 수락이 곧바로 오면
            // "답장을 기다려요" 화면을 확인할 틈 없이 제목이 바뀐다.
            if wanted != .waiting, UserDefaults.standard.bool(forKey: "fast") {
                (onboarding.service as? DemoOnboardingService)?.pace = 0.05
            }
            if store.me.name.isEmpty { store.me.name = UserDefaults.standard.string(forKey: "nickname") ?? demo("하늘"); store.me.age = 24 }
            // 사진 파일을 주지 않았어도 `-faces`가 있으면 그린 얼굴을 넣는다. 파일을 둘 수 없는 폰에서 눌러 볼 때 쓴다.
            let isDrawn = UserDefaults.standard.string(forKey: "faces") != nil
            if store.me.photo == nil { store.me.photo = UserDefaults.standard.string(forKey: "photo").flatMap(UIImage.init(contentsOfFile:)) ?? (isDrawn ? DemoFace.image(4) : nil) }
            // `-teamfriends 0…5`로 초대한 친구 수를 바꿔 볼 수 있다.
            if store.invited.isEmpty {
                // `-nickname 이름`, `-friendname 이름`: 짧거나 긴 이름으로 본다.
                let names = [UserDefaults.standard.string(forKey: "friendname") ?? demo("지우"), demo("민서"), demo("서연"), demo("도윤"), demo("하준")]
                let wantedCount = UserDefaults.standard.object(forKey: "teamfriends") == nil ? 2 : UserDefaults.standard.integer(forKey: "teamfriends")
                store.invited = names.prefix(max(0, min(wantedCount, 5))).enumerated().map {
                    InvitedFriend(id: "demo-\($0.offset)", name: $0.element, isMember: $0.offset % 2 == 1)
                }
                (onboarding.service as? DemoOnboardingService)?.invitedPhones = store.invited.map(\.id)
            }
            if onboarding.region.isEmpty { onboarding.setRegionName("마포구") }
            if wanted == .asked { store.pendingInvite = OnboardingInviter(token: "demo", name: demo("지우")) }
            // `-teamguest YES`: 초대받아 들어온 팀원의 화면을 본다. `-teamstage hosted`도 팀원 화면이다.
            if UserDefaults.standard.bool(forKey: "teamguest") || [.hosted, .picks].contains(wanted) { store.isHost = false }
            if wanted == .hosted { store.edit(slot: store.activeID) { $0.sawTeamMade = true } }
            // `-matephoto 파일경로`: 팀원(초대한 사람)의 사진. 팀이 된 순간의 움직임을 화면 녹화로 잴 때 쓴다.
            let matePhoto = UserDefaults.standard.string(forKey: "matephoto").flatMap(UIImage.init(contentsOfFile:)) ?? (isDrawn ? DemoFace.image(6) : nil)
            if wanted == .pending { store.acceptedInvite = OnboardingInviter(token: "demo", name: demo("지우"), photo: matePhoto) }
            // `-teamstage ended -teamend inviteClosed|inviteCancelled|inviteExpired|sentExpired|teamLeft`: 끝맺음 화면을 본다.
            if wanted == .ended {
                let reason = UserDefaults.standard.string(forKey: "teamend").flatMap(TeamEnding.Reason.init(rawValue:)) ?? .inviteClosed
                store.ending = TeamEnding(reason: reason, name: reason == .sentExpired ? "" : demo("지우"), photo: DemoFace.image(6))
            }
            if ![.waiting, .asked, .pending, .ended].contains(wanted), store.inviter == nil {
                store.inviter = User(id: "friend", name: UserDefaults.standard.string(forKey: "friendname") ?? demo("지우"), age: 24, gender: store.me.gender, colorIndex: 6, photo: matePhoto)
            }
            // `-teamphoto mine|other|both`: 우리 팀·상대 팀에 팀 사진이 있는 모습을 본다(없으면 두 얼굴이 겹쳐 보인다).
            let teamPhoto = UserDefaults.standard.string(forKey: "teamphoto") ?? ""
            if ["mine", "both"].contains(teamPhoto) { team.photo = DemoFace.day }
            if [.place, .people, .edit, .picks, .review, .ready].contains(wanted) {
                team.name = demo("하늘지우")
                store.team = team
                plan = AppStore.demoPlan
                if wanted == .place { plan.place = nil }
                // `-asksday YES`: 방장이 날짜를 맡긴 약속이다. `-teamstage picks`는 맡은 팀원의 화면이다.
                if wanted == .picks || UserDefaults.standard.bool(forKey: "asksday") {
                    (plan.day, plan.openDays) = (nil, plan.openable.filter { !(2...4).contains(Calendar.current.component(.weekday, from: $0)) })
                }
                // `-teamstage ready -approval mate`: 팀원의 확인을 기다리는 모습을 본다. 없으면 공개된 모습이다.
                let waits = UserDefaults.standard.string(forKey: "approval") == "mate"
                if [.edit, .picks, .review, .ready].contains(wanted) {
                    let posted = plan
                    DemoMeetService.posted[store.activeID.uuidString] = plan
                    store.edit(slot: store.activeID) { mine in
                        mine.plan = posted
                        mine.approval = [.picks, .review].contains(wanted) ? .needsMe : waits ? .waitsForMate : .published
                    }
                }
                if wanted == .edit { startEditing() }
            }
            // 네 명 동의·방 화면은 시연 자료를 채워서 연다. `-roomplan choosing|chosen|missed|done|closed`로 약속 단계를
            // (chosen은 뭐 할지 정해짐, missed는 날짜가 지남, closed는 상대 팀이 나감), `-roomday N`으로 만나는 날을 바꾼다(0은 오늘, 1은 내일).
            if [.agreed, .matched, .meeting, .room].contains(wanted) {
                team.name = demo("하늘지우")
                store.team = team
                store.edit(slot: store.activeID) { mine in
                    mine.plan = AppStore.demoPlan
                    mine.approval = .published
                }
                DemoMeetService.posted[store.activeID.uuidString] = AppStore.demoPlan
                // `-slow YES`는 열 배 느리게: 보내는 중·올리는 중인 모습을 볼 때 쓴다.
                (store.meet as? DemoMeetService)?.pace = UserDefaults.standard.bool(forKey: "fast") ? 0.05 : UserDefaults.standard.bool(forKey: "slow") ? 10 : 1
                if wanted == .agreed {
                    var other = DemoMeetService.openTeams(matching: AppStore.demoPlan)[0]
                    if ["other", "both"].contains(teamPhoto) { other.photo = DemoFace.dusk }
                    let one = TeamApplication(id: "agreed", direction: .sent, other: other, terms: other.plan.flatMap { AppStore.demoPlan.overlap(with: $0) } ?? AppStore.demoPlan,
                                              deadline: .now + 3_600, mine: true, mate: true, theirs: true, state: .paying)
                    (store.meet as? DemoMeetService)?.adopt(one, of: store.activeID.uuidString)
                    store.edit(slot: store.activeID) { $0.applications = [one] }
                } else {
                    var room = DemoMeetService.room(with: DemoMeetService.sampleTeams()[0])
                    if ["other", "both"].contains(teamPhoto) { room.other.photo = DemoFace.dusk }
                    let phase = UserDefaults.standard.string(forKey: "roomplan") ?? "choosing"
                    if let days = UserDefaults.standard.string(forKey: "roomday").flatMap(Int.init) ?? ["done": 0, "missed": -1][phase] {
                        room.plan.day = Calendar.current.date(byAdding: .day, value: days, to: TeamPlan.choices()[0]) ?? room.plan.day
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
                            (first, 0, demo("안녕하세요! 매칭돼서 반가워요")), (first, 20, demo("저희 둘 다 성수 자주 가요")),
                            (MeetRoom.me, 120, demo("안녕하세요!")), (MeetRoom.me, 150, demo("저희도 성수 좋아해요 ㅎㅎ")),
                            (MeetRoom.mate, 300, demo("카페 투어 어때요?"))
                        ]
                        room.messages = lines.enumerated().map { index, line in
                            RoomMessage(id: "d\(index)", sender: line.0, text: line.2, date: evening.addingTimeInterval(line.1))
                        } + [
                            RoomMessage(id: "d5", sender: second, text: demo("좋아요 좋아요"), date: .now.addingTimeInterval(-40 * 60)),
                            RoomMessage(id: "d6", sender: second, text: demo("한강 치맥도 좋은데 고민되네요"), date: .now.addingTimeInterval(-39 * 60)),
                            RoomMessage(id: "d7", sender: MeetRoom.me, text: demo("저는 둘 다 골라 놓을게요!"), date: .now.addingTimeInterval(-35 * 60))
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
                    store.match = MatchProgress(room: room, isNew: wanted == .matched)
                }
            }
            // `-teamstage open`: 올린 약속이 없는 팀. 약속을 올리다 말고 나온 자리와 달리 까닭(idle)이 적혀 있다.
            if wanted == .open {
                store.team = TeamProfile(name: demo("하늘지우"), photo: team.photo)
                store.idle = .met
            }
            stage = wanted
            scene.isPlaying = UserDefaults.standard.bool(forKey: "teamcurtain")
            scene.isRevealed = !scene.isPlaying
            if !scene.isPlaying { store.didSeeCurtain = true }
            didSetUp = true
            return
        }
        #endif
        if let known = store.plan ?? store.activeSlot.planDraft { plan = known }
        stage = startStage
        // 다른 팀이나 탭에 다녀왔으면, 이미 수락한 친구를 다시 골라 둔다. 그러지 않으면 팀을 만드는 단추가 나오지 않는다.
        if stage == .waiting { chosen = firstAccepted }
        didSetUp = true
    }

    /// 이 팀이 어디까지 왔는지에 맞는 화면(TeamSlot.stage). 그 화면이 쓸 값도 함께 불러온다.
    private var startStage: Stage {
        let next = store.activeSlot.stage
        switch next {
        case .days, .profile: team = store.team ?? store.teamDraft ?? TeamProfile()
        default: break
        }
        return next
    }

    private var firstAccepted: String? { store.invited.first(where: \.hasAccepted)?.id }

    /// 자리의 값과 화면이 어긋났으면 맞춘다. 하나씩 정해 가는 화면과 서버 답을 기다리는 동안에는 건드리지 않는다.
    /// 다만 방이 막 열렸거나 팀이 끝났으면, 하던 일이 뜻이 없어졌으니 무엇을 하던 중이든 옮긴다.
    /// 약속을 고치는 중에 네 명의 동의가 모였을 때도 옮긴다. 모르고 다시 올리면 모인 동의가 모두 풀린다.
    private func catchUp() {
        guard didSetUp, !isBusy, launch == nil, slot == store.activeID else { return }
        guard isResting && stage != .meeting || [.matched, .ended, .agreed].contains(store.activeSlot.stage) else { return }
        if stage == .waiting, chosen == nil { chosen = firstAccepted }
        let now = startStage
        guard now != stage else { return }
        isEditing = false
        firstStep = .days
        go(now)
    }

    /// 이 화면이 아직 그 팀의 그 화면을 보여 주고 있는지. 서버 답을 기다린 뒤에는 늘 확인한다.
    private func isHere(_ slot: UUID, _ stages: Set<Stage>) -> Bool { !Task.isCancelled && store.activeID == slot && stages.contains(stage) }

    /// 연결이 끊겨 다시 묻는 동안의 안내
    private static var lost: String { tr("연결이 끊겼어요. 다시 확인하고 있어요.") }

    /// 서버에 묻고 답을 기다린다. "연결이 끊겼어요"가 떠 있었으면, 다시 이어져 기다리는 것으로 보고 잠시 뒤 지운다(답이 올 때까지 몇 시간이고 떠 있지 않게).
    private func ask<Answer>(_ work: () async throws -> Answer) async throws -> Answer {
        let clear = Task { @MainActor in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled, warning == Self.lost else { return }
            withAnimation(.rState) { warning = nil }
        }
        defer { clear.cancel() }
        return try await work()
    }

    /// 기다리던 답 대신 실패가 왔다. 서버가 아직 없으면 그렇다고 알리고 그만둔다(거짓). 연결이 끊겼으면 알린 뒤 잠시 쉬고 다시 묻게 한다(참).
    private func retries(after error: Error) async -> Bool {
        guard !Task.isCancelled else { return false }
        guard error.onboardingFailure != .notConnected else {
            warning = OnboardingFailure.notConnected.message
            return false
        }
        warning = Self.lost
        try? await Task.sleep(for: .seconds(5))
        return true
    }

    // MARK: 네 명이 모두 동의한 뒤

    /// 1만 원을 맡긴다. 네 명이 다 맡기면 약속이 확정돼 축하 화면을 거쳐 방으로 간다.
    /// 결제는 다음 단계에서 붙인다(민준님 이슈 계획 2차). 지금은 시연 서비스만 넘어가고, 출시 빌드에서는 아직 연결되지 않았다고 알린다.
    private func pay(_ application: TeamApplication) {
        guard !isBusy else { return }
        let slot = store.activeID
        isBusy = true
        warning = nil
        Task {
            do {
                let room = try await store.meet.payDeposit(application.id, team: slot.uuidString)
                store.openRoom(room, of: slot)
                isBusy = false
                guard isHere(slot, [.agreed]) else { return }
                Haptic.success()
                go(startStage)
            } catch {
                isBusy = false
                guard isHere(slot, [.agreed]) else { return }
                Haptic.warning()
                warning = error.meetMessage(tr("맡기지 못했어요. 다시 눌러 주세요."))
            }
        }
    }

    /// 상대 팀이 나가서 닫힌 방을 방 밖에서 정리한다.
    private func closeDeadRoom() {
        closeRoom()
    }

    /// 방이 닫혔다(만남을 마쳤거나 나갔다). 같은 팀으로 새 약속을 올리는 화면으로 간다.
    /// 팀이 끝난 뒤 남겨 둔 방이었으면: 내가 그만둔 팀은 자리를 지우고 다른 팀으로, 팀원이 나간 팀은 끝맺음 화면으로 간다.
    private func closeRoom() {
        let room = store.match.room?.id
        store.match = MatchProgress()
        if let room { store.closeOutbox(of: room) }
        store.edit(slot: store.activeID) { mine in
            mine.applications = []
            mine.plan = nil
            mine.planDraft = nil
            mine.approval = .waitsForMate
        }
        // 같은 팀의 다른 약속이 남아 있으면 이 자리는 지우고 그리로 간다.
        if !store.siblings(of: store.activeID).isEmpty { return store.removeActiveTeam() }
        plan = TeamPlan()
        isEditing = false
        firstStep = .days
        if let ending = store.ending {
            if ending.reason == .selfLeft {
                store.removeActiveTeam()
            } else {
                go(.ended)
            }
            return
        }
        store.idle = .met
        go(.open)
    }

    // MARK: 친구 답장

    /// 내 초대에 친구가 수락할 때마다 그 친구를 켠다. 화면을 떠나면 그만둔다.
    /// 모두 답한 뒤에도 계속 묻는다: 새 수락은 오지 않지만, 7일이 지나 초대가 끝나면(inviteEnded) 알아야 한다.
    /// 연결이 끊기면 안내를 띄우고 잠시 뒤 다시 묻는다. 서버가 아직 없을 때(notConnected)만 그만둔다.
    private func watchAnswers() async {
        let slot = store.activeID
        while isHere(slot, [.waiting]) {
            let known = Set(store.invited.filter { $0.hasAccepted || $0.hasDeclined }.map(\.id)).union(dropped)
            // 보낸 초대가 없으면 기다릴 것도 없다.
            guard !store.invited.isEmpty else { return }
            do {
                let phone = try await ask { try await onboarding.service.nextAcceptance(excluding: known) }
                guard isHere(slot, [.waiting]) else { return }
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
                // 이 초대로 팀이 되지 않은 채 7일이 지났다(R2 Q1-A).
                if !Task.isCancelled, case .inviteEnded = error.onboardingFailure { return showEnding(TeamEnding(reason: .sentExpired), of: slot) }
                guard await retries(after: error) else { return }
            }
        }
    }

    /// 내 초대를 거절한 친구가 생기면 그 친구를 "어렵대요"로 바꾼다. 더 기다릴 친구가 없으면 다른 친구를 초대하도록 안내가 바뀐다.
    /// 수락했다가 취소한 친구(R2 Q2-B)도 서버가 여기로 알려 준다. 그 친구도 다시 함께하려면 새 초대가 필요하니 거절과 똑같이 보인다.
    private func watchDeclines() async {
        let slot = store.activeID
        while isHere(slot, [.waiting]) {
            // 수락한 친구도 취소할 수 있어서 계속 지켜본다. 이미 거절한 친구와 목록에서 뺀 친구만 다시 받지 않는다.
            let known = Set(store.invited.filter(\.hasDeclined).map(\.id)).union(dropped)
            guard store.invited.contains(where: { !$0.hasDeclined }) else { return }
            do {
                let phone = try await onboarding.service.nextDecline(excluding: known)
                guard isHere(slot, [.waiting]) else { return }
                guard let index = store.invited.firstIndex(where: { $0.id == phone }), !store.invited[index].hasDeclined else {
                    dropped.insert(phone)
                    continue
                }
                Haptic.light()
                withAnimation(.rState) {
                    if news == store.invited[index].name { news = nil }
                    store.invited[index].hasAccepted = false
                    store.invited[index].hasDeclined = true
                    if chosen == phone { chosen = firstAccepted }
                }
            } catch {
                guard !Task.isCancelled, error.onboardingFailure != .notConnected else { return }
                // 초대가 끝났으면 watchAnswers가 끝맺음 화면으로 보낸다.
                if case .inviteEnded = error.onboardingFailure { return }
                try? await Task.sleep(for: .seconds(5))
            }
        }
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
        warning = nil
        Task {
            do {
                let mate = try await onboarding.service.chooseTeammate(phone: friend.id)
                isBusy = false
                // 기다리는 사이 다른 팀을 열었어도 고른 팀에 적는다. 그 사이 초대가 끝났으면 적지 않는다.
                store.makeTeam(mate, with: friend, in: slot)
                guard isHere(slot, [.waiting]) else { return }
                news = nil
                stage = startStage
            } catch {
                isBusy = false
                switch error.onboardingFailure {
                case .inviteEnded:
                    // 고르는 사이 7일이 지나 초대가 끝났다. 다시 눌러도 소용없으니 끝맺음 화면으로 간다.
                    return showEnding(TeamEnding(reason: .sentExpired), of: slot)
                case .taken:
                    dropped.insert(friend.id)
                    // 가입 값에서도 뺀다. 남겨 두면 "친구 초대하기"로 돌아갔다 올 때 이 친구가 기다리는 중으로 되살아난다.
                    onboarding.invited.removeAll { onboarding.invitePhone(of: $0) == friend.id }
                    withAnimation(.rState) {
                        store.edit(slot: slot) { $0.invited.removeAll { $0.id == friend.id } }
                        if store.activeID == slot {
                            chosen = firstAccepted
                            news = nil
                        }
                    }
                default: break
                }
                guard isHere(slot, [.waiting]) else { return }
                Haptic.warning()
                switch error.onboardingFailure {
                case .notConnected: warning = OnboardingFailure.notConnected.message
                case .taken: warning = tr("\(friend.name) 님은 방금 다른 팀이 됐어요.")
                default: warning = tr("팀을 만들지 못했어요. 다시 눌러 주세요.")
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
        warning = nil
        Task {
            do {
                try await onboarding.service.answerInvite(token: inviter.token, accept: accepts)
                isBusy = false
                // 기다리는 사이 다른 팀을 열었어도 답한 초대의 자리에 적는다. 그 초대가 이미 없어졌으면 적을 것이 없다.
                guard store.slot(slot)?.pendingInvite?.token == inviter.token else { return }
                if accepts {
                    // 수락해도 바로 팀이 되지 않는다. 초대한 친구가 수락한 사람 중에서 고른다.
                    store.edit(slot: slot) { mine in
                        mine.pendingInvite = nil
                        mine.acceptedInvite = inviter
                    }
                    guard isHere(slot, [.asked]) else { return }
                    Haptic.success()
                    stage = .pending
                } else {
                    // 거절한 초대는 남겨 둘 것이 없다. 이 자리를 지우고 다른 팀(없으면 빈 자리)으로 간다.
                    store.removeTeam(id: slot)
                }
            } catch {
                isBusy = false
                guard isHere(slot, [.asked]) else { return }
                Haptic.warning()
                warning = error.onboardingFailure == .notConnected ? error.onboardingFailure.message : tr("답을 보내지 못했어요. 다시 눌러 주세요.")
            }
        }
    }

    /// 친구 고르기 화면으로 간다. 끝난 자리는 초대를 마칠 때 새 자리로 바뀐다(OnboardingModel.finishInvites). 그 전에 뒤로 가면 끝난 화면이 그대로다.
    private func inviteFriends() { onboarding.pickFriends(for: store) }

    /// 내가 수락한 초대의 결과를 기다린다. 친구가 나를 고르면 팀이 되고, 초대가 끝나면(마감·취소·7일) 끝맺음 화면으로 간다.
    /// 친구가 다른 사람과 먼저 팀이 돼도 초대가 열려 있는 동안은 계속 기다린다(R2 Q1-A).
    private func watchChoice() async {
        guard let inviter = store.acceptedInvite else { stage = startStage; return }
        let slot = store.activeID
        while isHere(slot, [.pending]) {
            do {
                let mate = try await ask { try await onboarding.service.waitForInviterChoice(token: inviter.token) }
                guard isHere(slot, [.pending]) else { return }
                store.join(mate, invitedBy: inviter, in: slot)
                go(startStage)
                return
            } catch {
                if !Task.isCancelled, let reason = error.onboardingFailure.endsInvite {
                    return showEnding(TeamEnding(reason: reason, name: inviter.name, photo: inviter.photo), of: slot)
                }
                guard await retries(after: error) else { return }
            }
        }
    }

    // MARK: 끝남

    /// 초대나 팀이 끝났다. 그 자리를 끝난 자리로 바꾸고, 보고 있으면 끝맺음 화면으로 간다.
    private func showEnding(_ ending: TeamEnding, of slot: UUID) {
        guard let mine = store.slot(slot), mine.ending == nil, mine.inviter == nil else { return }
        store.end(slot: slot, with: ending)
        guard store.activeID == slot else { return }
        Haptic.warning()
        news = nil
        go(.ended)
    }

    /// "확인": 끝난 자리를 지우고 다른 팀(없으면 빈 자리)으로 간다.
    private func closeEnded() { store.removeActiveTeam() }

    /// 실제로 생긴 팀이 이미 네 개다(민준님 R2: 기다리는 자리와 끝난 자리는 세지 않는다). 서버에 묻기 전에 알린다.
    private func warnTeamLimit() {
        Haptic.warning()
        warning = tr("팀은 \(AppStore.teamLimit)개까지예요. 다른 팀을 정리하면 이어서 할 수 있어요.")
    }

    /// 팀이 되기 전에 수락을 취소한다(R2 Q2-B). 이 자리를 지우고 다른 팀(없으면 빈 자리)으로 간다.
    private func withdrawAcceptance() {
        guard let invite = store.acceptedInvite, !isBusy else { return }
        let slot = store.activeID
        isBusy = true
        warning = nil
        Task {
            do {
                try await onboarding.service.withdrawAcceptance(token: invite.token)
                isBusy = false
                // 기다리는 사이 팀이 됐거나 초대가 끝났으면 그대로 둔다. 다른 팀을 열었어도 취소한 초대의 자리를 지운다.
                guard let mine = store.slot(slot), mine.acceptedInvite?.token == invite.token, mine.inviter == nil, mine.ending == nil else { return }
                store.removeTeam(id: slot)
            } catch {
                isBusy = false
                guard isHere(slot, [.pending]) else { return }
                Haptic.warning()
                warning = error.meetMessage(tr("수락을 취소하지 못했어요. 다시 눌러 주세요."))
            }
        }
    }

    // MARK: 저장

    /// 호스트가 첫 약속을 올리면 확인하는 화면으로 간다. 이때부터 나도 고칠 수 있다.
    private func watchHostPlan() async {
        let slot = store.activeID
        while isHere(slot, [.hosted]) {
            do {
                let posted = try await ask { try await onboarding.service.waitForHostPlan() }
                guard isHere(slot, [.hosted]) else { return }
                team = posted.team
                store.take(posted, of: slot)
                Haptic.success()
                go(startStage)
                return
            } catch {
                guard await retries(after: error) else { return }
            }
        }
    }

    /// 두 이름이 만나는 장면이 끝나 팀 이름으로 넘어간다. 앱을 껐다 켜도 장면을 다시 보지 않고 이름부터 이어 적게, 미리 넣은 이름을 적어 둔다.
    private func born() {
        guard stage == .created else { return }
        store.teamDraft = team
        go(.profile)
    }

    private func saveTeam() {
        guard !isBusy else { return }
        team.name = team.name.trimmingCharacters(in: .whitespaces)
        team.intro = team.intro.trimmingCharacters(in: .whitespaces)
        isBusy = true
        warning = nil
        let saved = team, slot = store.activeID
        Task {
            do {
                try await onboarding.service.saveTeam(saved)
                store.edit(slot: slot) { mine in
                    mine.team = saved
                    mine.teamDraft = nil
                }
                isBusy = false
                guard isHere(slot, [.profile]) else { return }
                Haptic.light()
                stage = startStage
            } catch {
                isBusy = false
                Haptic.warning()
                warning = error.onboardingFailure == .notConnected ? error.onboardingFailure.message : tr("저장하지 못했어요. 연결을 확인하고 다시 눌러 주세요.")
            }
        }
    }

    /// 큰 글자들이 모두 제자리에 놓였다. 제목과 단추가 나타나고, 덮개는 움직임 없이 걷는다.
    private func finishLaunch() {
        guard launch == .lifting else { return }
        launch = .landing
        Task {
            try? await Task.sleep(for: .seconds(0.45))
            var plain = Transaction()
            plain.disablesAnimations = true
            withTransaction(plain) { launch = nil }
            isBusy = false
        }
    }

    /// 약속을 올린다(고쳐서 다시 올릴 때도 같다). 올리는 동안 약속 내용이 우리 팀으로 모였다가 위로 날아오르는 애니메이션이 화면을 덮는다
    /// (2026-12-19 사용자 요청). 저장에 실패하면 애니메이션을 걷고 안내한다. 올린 나는 확인한 것이고, 팀원까지 확인하면 공개된다.
    private func savePlan() {
        guard !isBusy else { return }
        // 고르는 사이에 시작 시각이 지났으면 올릴 수 없다.
        guard !plan.hasStarted else {
            Haptic.warning()
            warning = tr("시작하는 시각이 지났어요. 시간을 다시 골라 주세요.")
            return
        }
        // 고르는 사이에 같은 시간의 다른 약속이 잡혔으면 날부터 다시 고른다.
        guard !plan.clashes(with: store.taken(besides: store.activeID)) else {
            Haptic.warning()
            return go(.days, isBack: true)
        }
        // 날이 정해졌으면 맡겼던 날들은 더 쓸 일이 없다.
        if plan.day != nil { plan.openDays = [] }
        isBusy = true
        warning = nil
        whenSpot = nil
        lineSpots = [:]
        if !reduceMotion { launch = .gathering }
        let slot = store.activeID, posted = plan
        // 다음 화면의 큰 글자를 미리 만들어 둔다. 그때 만들면 화면이 멈칫해서, 만나는 때 하나만 남아 있는 시간이 길어진다.
        let letters = Task { await Glyph.prepare(posted.allWords.map(\.word)) }
        Task {
            do {
                try await store.meet.postPlan(posted, team: slot.uuidString)
                store.post(posted, of: slot)
                if !reduceMotion {
                    await letters.value
                    // 다음 화면을 먼저 아래에 깔고, 큰 글자가 그 화면의 제자리로 줄어든다. 다 가면 덮개를 움직임 없이 걷는다(같은 자리의 같은 글자라 티가 나지 않는다).
                    isEditing = false
                    firstStep = .days
                    stage = .ready
                    // 글자마다의 자리를 알 때까지 잠깐 기다린다. 큰 글자를 쓰지 않는 글씨 크기에서는 알 자리가 없다.
                    for _ in 0..<12 where lineSpots.isEmpty { try? await Task.sleep(for: .milliseconds(25)) }
                    Haptic.success()
                    // 나머지는 그 화면이 이끌고, 마지막 줄까지 올라가면 finishLaunch가 끝낸다.
                    launch = .lifting
                } else {
                    Haptic.success()
                    isEditing = false
                    firstStep = .days
                    stage = .ready
                    isBusy = false
                }
            } catch {
                launch = nil
                isBusy = false
                Haptic.warning()
                warning = error.meetMessage(tr("올리지 못했어요. 연결을 확인하고 다시 눌러 주세요."))
            }
        }
    }

    /// 팀원이 올린 약속을 확인했다. 두 사람이 모두 확인한 것이라 바로 공개된다.
    private func approvePlan() {
        // 날짜를 맡은 약속이면 내가 고른 날로 정해진 약속을 보낸다.
        guard !isBusy, let posted = store.plan, let day = posted.day else { return }
        let slot = store.activeID, seen = posted.on(day)
        isBusy = true
        warning = nil
        Task {
            do {
                try await store.meet.approvePlan(seen, team: slot.uuidString)
                store.publish(seen, of: slot)
                isBusy = false
                guard isHere(slot, [.review]) else { return }
                Haptic.success()
                go(startStage)
            } catch {
                isBusy = false
                guard isHere(slot, [.review]) else { return }
                Haptic.warning()
                warning = error.meetMessage(tr("공개하지 못했어요. 연결을 확인하고 다시 눌러 주세요."))
            }
        }
    }

    /// 약속을 내린다. 다른 팀에게 더 보이지 않는다. 친구와의 약속은 앱이 건드리지 않는다.
    private func closePlan() {
        guard !isBusy else { return }
        let slot = store.activeID
        isBusy = true
        warning = nil
        Task {
            do {
                try await store.meet.closePlan(team: slot.uuidString)
                store.endPlan(of: slot, because: .closed(by: nil))
                isBusy = false
                Haptic.light()
                if isHere(slot, [.edit]) { stopEditing() }
            } catch {
                isBusy = false
                guard isHere(slot, [.edit]) else { return }
                Haptic.warning()
                warning = error.meetMessage(tr("약속을 내리지 못했어요. 다시 눌러 주세요."))
            }
        }
    }
}

extension TeamSlot {
    /// 이 팀이 어디까지 왔는지에 맞는 화면. 값만 보고 정한다. 왼쪽 위 얼굴의 메뉴에서 팀을 바꿀 때도, 다른 탭에서 돌아올 때도 이것으로 정한다.
    /// 채팅방이 열린 팀은 채팅방부터 보인다 (2026-12-22 사용자: "매칭되었으면 앱 들어오자마자 채팅이랑 저런거 나왔으면 좋겠고").
    /// 열리는 것은 만나기 6시간 전이고, 그 전에는 만남 화면이다 (2027-01-01 사용자).
    var stage: TeamFlowView.Stage {
        // 팀이 끝나도 이미 열린 방과 정한 약속은 남는다(민준님 R2 Q3). 방이 있으면 방부터, 막 열린 방이면 "매칭됐어요"부터 보여 준다.
        if let room = match.room { return match.isNew ? .matched : room.isOpen() && room.closed == nil ? .room : .meeting }
        if ending != nil { return .ended }
        if pendingInvite != nil { return .asked }
        guard inviter != nil else { return acceptedInvite != nil ? .pending : .waiting }
        if let plan, approval == .needsMe { return plan.asksDay ? .picks : .review }
        if agreed != nil { return .agreed }
        if plan != nil { return .ready }
        if idle != nil { return .open }
        if !isHost, sawTeamMade { return .hosted }
        if team != nil { return .days }
        return teamDraft != nil ? .profile : .created
    }
}

/// 화면 왼쪽 끝에서 오른쪽으로 밀면 뒤로 간다. 아이폰의 앱들이 모두 그래서 손이 먼저 간다(2026-12-23 디자인 검토).
/// 가장자리의 가는 띠에서 시작한 것만 받으므로, 안쪽의 넘기기와 굴리기를 막지 않는다.
struct EdgeBack: ViewModifier {
    /// 없으면 받지 않는다.
    let action: (() -> Void)?

    func body(content: Content) -> some View {
        content.overlay(alignment: .leading) {
            if let action {
                Color.clear
                    .frame(width: 18)
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 10).onEnded { drag in
                        guard abs(drag.translation.height) < drag.translation.width, drag.translation.width > 60 || drag.predictedEndTranslation.width > 160 else { return }
                        action()
                    })
                    .ignoresSafeArea()
                    .accessibilityHidden(true)
            }
        }
    }
}

// MARK: - 화면 틀과 얼굴

/// 가입 뒤의 화면 하나. 위에 가운데 글 두세 줄, 그 아래는 화면을 꽉 채우는 내용, 맨 아래는 단추다. 가입 화면(VibePage)과 같은 틀이다.
struct TeamPage<Content: View, Footer: View>: View {
    let title: String
    let subtitle: String
    var warning: String?
    /// 거짓이면 제목과 안내 글을 숨긴다. 애니메이션이 끝난 뒤에 글이 나타나게 할 때 쓴다.
    var showsText = true
    /// 내용이 스스로 스크롤하는지(할 것 목록처럼 긴 것). 목록은 제목과 아래 단추 뒤로 화면 끝까지 지나간다(`LongScroll`).
    var scrolls = false
    /// 뒤에 깔린 지도를 만지는 화면인지. 글과 빈자리가 손길을 막지 않는다.
    var isMap = false
    /// 긴 목록을 아래로 내리는 중인지. 그동안 아래 단추가 작아진다.
    var isSlim = false
    @ViewBuilder var content: Content
    @ViewBuilder var footer: Footer
    @Environment(\.topRow) private var topRow
    @Environment(\.topSide) private var topSide
    /// 한 화면에 다 들어오지 않는 화면을 아래로 내리는 중인지
    @State private var isLow = false

    /// 뒤로·취소 단추와 나란히 서는 화면에서는 단추만큼 양옆을 비운다.
    private var header: some View {
        VibeHeader(title: title, caption: warning ?? subtitle, isWarning: warning != nil, minHeight: topRow > 0 ? 58 : 28, side: topRow > 0 ? topSide : 0)
            .opacity(showsText ? 1 : 0)
            .accessibilityHidden(!showsText)
            .padding(.top, topRow > 0 ? 8 : 6)
    }

    var body: some View {
        GeometryReader { proxy in
            if scrolls {
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .modifier(FloatingBar(edge: .top) { header.environment(\.isSlim, isSlim).padding(.bottom, 10) })
                    .padding(.horizontal, VibePageMetrics.edge)
                    .frame(maxWidth: 480)
                    .frame(maxWidth: .infinity)
            } else if isMap {
                VStack(spacing: 14) {
                    header.allowsHitTesting(false)
                    content.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .padding(.horizontal, VibePageMetrics.edge)
                .padding(.bottom, 14)
                .frame(maxWidth: 480)
                .frame(width: proxy.size.width, height: proxy.size.height)
            } else {
                // 보통은 한 화면에 다 들어온다. 글씨를 아주 크게 쓰는 사람에게만 아래로 넘어간다.
                ScrollView {
                    VStack(spacing: 14) {
                        header
                        content.frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                    .padding(.horizontal, VibePageMetrics.edge)
                    .padding(.bottom, 14)
                    .frame(maxWidth: 480, minHeight: proxy.size.height)
                    .frame(maxWidth: .infinity)
                    .modifier(SlimsBars(isSlim: $isLow))
                }
                .scrollBounceBehavior(.basedOnSize)
                .scrollDismissesKeyboard(.interactively)
                .scrollIndicators(.hidden)
                .modifier(PlainEdges())
            }
        }
        .modifier(FloatingBar(edge: .bottom, isPlain: isMap) {
            VStack(spacing: 8) { footer }
                .environment(\.isSlim, isSlim || isLow)
                // 새 색의 단추가 바탕보다 먼저 나타나면 색이 튀어 보인다. 바탕이 물드는 동안 함께 떠오른다.
                .rise(0.15, distance: 0)
                .dynamicTypeSize(...DynamicTypeSize.accessibility3)
                .frame(maxWidth: 480)
                .padding(.horizontal, VibePageMetrics.edge)
                .padding(.bottom, 12)
                .frame(maxWidth: .infinity)
        })
    }
}

private struct TopRowKey: EnvironmentKey { static let defaultValue: CGFloat = 0 }
private struct TopSideKey: EnvironmentKey { static let defaultValue: CGFloat = 58 }

extension EnvironmentValues {
    /// 화면 왼쪽 위에 단추(내 얼굴, 뒤로, 취소)가 떠 있는 화면에서, 내용이 올라가면 안 되는 높이. 없으면 0이다.
    var topRow: CGFloat {
        get { self[TopRowKey.self] }
        set { self[TopRowKey.self] = newValue }
    }
    /// 그 줄에서 제목의 양옆으로 비우는 자리. 오른쪽 단추가 둘(알림, 새 팀)이면 넓어진다.
    var topSide: CGFloat {
        get { self[TopSideKey.self] }
        set { self[TopSideKey.self] = newValue }
    }
}

/// 동그란 얼굴. 사진이 없으면 앱 기본 프로필 그림이다.
struct TeamFace: View {
    let photo: UIImage?
    let size: CGFloat
    /// 사진이 없을 때의 바탕. 비우면 칸의 색이다. 칸 위에 놓일 때는 더 밝은 색을 준다.
    var fill: Color?
    @Environment(\.vibe) private var vibe

    var body: some View {
        Group {
            if let photo {
                Image(uiImage: photo).resizable().scaledToFill()
            } else if let vibe {
                // 사진이 없으면 화면의 색으로 채운 자리에 밝은 사람 모양을 둔다.
                (fill ?? vibe.well).overlay { Image(systemName: "person.fill").font(.system(size: size * 0.46, weight: .semibold)).foregroundStyle(vibe.ink) }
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
struct StartCurtain: View {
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

/// 다른 팀으로 옮겨 가며 걷히는 화면을 마지막으로 보여 준 모습 그대로 붙잡아 둔다.
/// 그러지 않으면 사라지는 동안 새 팀의 값으로 다시 그려져, 팀원이 먼저 없어지거나 "친구 초대하기" 같은 엉뚱한 단추가 번쩍인다.
/// (Equatable로 "같다"고 해서 막는 방법은 가끔 새 값이 그대로 그려졌다. iOS 26.0)
private struct Held<Content: View>: View {
    let isHeld: Bool
    let content: Content
    @State private var kept = Kept()

    @MainActor private final class Kept {
        private var last: Content?

        func shown(_ new: Content, isHeld: Bool) -> Content {
            if isHeld, let last { return last }
            last = new
            return new
        }
    }

    var body: some View { kept.shown(content, isHeld: isHeld) }
}

/// from에서 0, to에서 1이 되는 부드러운 경사
private func ramp(_ value: Double, from: Double, to: Double) -> Double {
    let t = min(max((value - from) / (to - from), 0), 1)
    return t * t * (3 - 2 * t)
}
