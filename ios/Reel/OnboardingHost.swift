import SwiftUI

// 온보딩이 바깥에서 빌려 쓰는 것들. 앱 본체를 붙일 때 이 파일과 ReelApp.swift만 바꾸면 된다.

/// 온보딩이 읽고 쓰는 앱 상태. 결과는 OnboardingModel.finish(into:)에서 한 번에 들어온다.
@MainActor
@Observable
final class AppStore {
    enum Phase { case welcome, signup, main }

    var phase: Phase = .welcome
    var me = User(id: "me", name: "", age: 0, gender: .other, colorIndex: 0)
    var phone = ""
    var tagline = ""

    // MARK: 팀

    /// 내가 속한 팀들. 한 사람은 팀을 네 개까지 가질 수 있다(민준님 명세 D-03). 늘 하나 이상 있다.
    var slots: [TeamSlot] = [TeamSlot()]
    /// 지금 보고 있는 팀의 자리. 아래의 inviter·invited·team·plan·match는 모두 이 팀의 것이다.
    var active = 0
    static let teamLimit = 4

    private var index: Int { min(max(active, 0), slots.count - 1) }
    /// 지금 보고 있는 팀의 자리와 그 id. 팀을 바꾸면 id로 화면을 새로 그린다.
    var activeSlot: TeamSlot { slots[index] }
    var activeID: UUID { slots[index].id }

    /// 한 팀이 된 친구(내 팀원). 아직 팀이 아니면 nil이다.
    var inviter: User? {
        get { slots[index].inviter }
        set { slots[index].inviter = newValue }
    }
    /// 내가 이 팀의 호스트인지: 초대를 보낸 쪽이 호스트다. 초대를 받아 들어온 팀이면 거짓.
    var isHost: Bool {
        get { slots[index].isHost }
        set { slots[index].isHost = newValue }
    }
    /// 내가 초대를 보낸 친구들. 아직 아무도 수락하지 않았으면 답장을 기다리는 화면에 보인다.
    var invited: [InvitedFriend] {
        get { slots[index].invited }
        set { slots[index].invited = newValue }
    }
    /// 앱 알림으로 받은, 아직 답하지 않은 초대. 서버가 붙으면 알림을 눌렀을 때 여기에 넣는다.
    var pendingInvite: OnboardingInviter? {
        get { slots[index].pendingInvite }
        set { slots[index].pendingInvite = newValue }
    }
    /// 내가 수락한 초대. 초대한 친구가 수락한 사람 중에서 팀원을 고를 때까지 기다린다.
    var acceptedInvite: OnboardingInviter? {
        get { slots[index].acceptedInvite }
        set { slots[index].acceptedInvite = newValue }
    }
    /// 만든 팀 프로필과 올린 약속
    var team: TeamProfile? {
        get { slots[index].team }
        set { slots[index].team = newValue }
    }
    /// 아직 저장하지 않은 팀 이름과 사진(팀 이름을 짓는 화면에서 적던 것)
    var teamDraft: TeamProfile? {
        get { slots[index].teamDraft }
        set { slots[index].teamDraft = newValue }
    }
    var plan: TeamPlan? {
        get { slots[index].plan }
        set { slots[index].plan = newValue }
    }
    /// 후보·투표·방의 진행 상태
    var match: MatchProgress {
        get { slots[index].match }
        set { slots[index].match = newValue }
    }
    /// 이 팀이 매칭을 시작하며 맡겨 둔 크레딧(holdCredits·releaseCredits로만 바꾼다)
    var heldCredits: Int { slots[index].heldCredits }
    /// 이 자리가 끝났으면 그 까닭(초대 마감·취소·만료, 팀 해체). 끝난 자리는 끝맺음 화면을 보여 준다.
    var ending: TeamEnding? {
        get { slots[index].ending }
        set { slots[index].ending = newValue }
    }

    /// 실제로 생긴 팀 수. 팀 네 개 상한은 이것만 센다: 초대·수락·선택 대기와 끝난 자리는 세지 않는다(민준님 R2, 2026-12-21).
    var formedTeams: Int { slots.filter { $0.inviter != nil && $0.ending == nil }.count }
    var canAddTeam: Bool { formedTeams < Self.teamLimit }

    /// 새 팀 자리를 만들고 그 팀으로 옮긴다. 이미 네 팀이면 만들지 않는다.
    @discardableResult
    func addTeam() -> Bool {
        guard canAddTeam else { return false }
        slots.append(TeamSlot())
        active = slots.count - 1
        return true
    }

    /// 지금 자리를 새 빈 자리로 바꾼다. 끝난 자리에서 "친구 초대하기"로 초대를 마치면 같은 줄에서 새로 시작한다.
    func resetActiveTeam() {
        releaseCredits(of: activeID)
        slots[index] = TeamSlot()
    }

    /// 지금 보고 있는 팀을 지운다. 하나뿐이면 빈 자리로 되돌린다.
    func removeActiveTeam() {
        removeTeam(id: activeID)
    }

    /// 이 id의 자리를 지운다. 하나뿐이면 빈 자리로 되돌린다.
    /// 서버 답을 기다린 뒤에 지울 때는 꼭 이것을 쓴다: 그 사이 다른 팀을 열었어도 보고 있는 자리는 그대로 가리킨다.
    /// 매칭되기 전에 그만둔 팀이면 맡긴 크레딧을 돌려받는다.
    func removeTeam(id: UUID) {
        releaseCredits(of: id)
        guard let gone = slots.firstIndex(where: { $0.id == id }) else { return }
        guard slots.count > 1 else {
            slots = [TeamSlot()]
            active = 0
            return
        }
        let current = activeID
        slots.remove(at: gone)
        active = slots.firstIndex(where: { $0.id == current }) ?? min(gone, slots.count - 1)
    }

    /// 내가 팀을 그만뒀다. 이미 열린 방이 있으면 방과 약속은 남으니(민준님 R2 Q3) 방이 닫힐 때까지 자리를 남기고, 없으면 지운다.
    func leftTeam(id: UUID) {
        guard let found = slots.firstIndex(where: { $0.id == id }) else { return }
        guard slots[found].match.room != nil else { return removeTeam(id: id) }
        let mate = slots[found].inviter
        slots[found].ending = TeamEnding(reason: .selfLeft, name: mate?.name ?? "", photo: mate?.photo)
    }

    /// 이 id의 팀 사진과 이름을 바꾼다. 서버 답을 기다리는 사이 다른 팀을 열 수 있어서 id로 찾는다.
    func updateTeam(id: UUID, _ edit: TeamEdit) {
        guard let found = slots.firstIndex(where: { $0.id == id }), let team = slots[found].team else { return }
        slots[found].team = edit.applied(to: team)
    }

    /// 서버 답을 기다리는 자리들. 홈의 그 줄을 흐리게 하고 막는다. 홈을 나갔다 와도 이어지도록 여기에 둔다.
    var busyTeams: Set<UUID> = []
    /// 체크인의 서버 답을 기다리는 방들. 약속 시트에 두면 시트를 닫았다 열 때 단추가 되살아나 같은 요청을 두 번 보낸다(2026-12-22 독립 리뷰).
    var busyRooms: Set<String> = []
    /// 오늘의 일상을 올리는 중인 방. 시트를 닫았다 열어도 같은 사진을 또 올리지 않게 앱 상태에 둔다.
    var postingRooms: Set<String> = []

    // MARK: 가입 뒤 화면

    /// 참이면 홈(내 팀 목록과 내 정보), 거짓이면 지금 팀의 진행 화면을 보여 준다.
    /// 가입 직후에는 홈이 아니라 팀 흐름부터 보여 준다 (2026-12-18 사용자 결정).
    var showsHome = false
    /// 팀 화면의 시작 로고 애니메이션을 이미 봤는지. 홈에서 팀으로 들어갈 때는 다시 틀지 않는다.
    var didSeeCurtain = false
    /// 후보·방·약속을 맡는 서비스
    let meet: MeetService = MeetBuild.makeService()

    // MARK: 방

    /// 이 id의 방. 지금 보고 있는 팀의 방이 아니어도 찾는다.
    func room(_ id: String) -> MeetRoom? { slots.first { $0.match.room?.id == id }?.match.room }

    /// 이 id의 방을 고친다. 서버 답은 늘 이것으로 적는다: 기다리는 사이 다른 팀을 열었을 수 있어서, 지금 보고 있는 팀의 방에 적으면 답이 사라진다.
    func updateRoom(_ id: String, _ edit: (inout MeetRoom) -> Void) {
        guard let index = slots.firstIndex(where: { $0.match.room?.id == id }), var room = slots[index].match.room else { return }
        edit(&room)
        slots[index].match.room = room
    }

    /// 방마다 하나씩 있는 보내기함(적던 글, 보내는 중이거나 보내지 못한 말)
    @ObservationIgnored private var outboxes: [String: ChatOutbox] = [:]

    func outbox(for room: String) -> ChatOutbox {
        if let made = outboxes[room] { return made }
        // 없어진 방의 것은 이때 치운다.
        outboxes = outboxes.filter { self.room($0.key) != nil }
        let fresh = ChatOutbox(room: room, store: self)
        outboxes[room] = fresh
        return fresh
    }

    /// 방이 닫혔거나 로그아웃한다: 보내던 것을 멈추고 보내기함을 버린다.
    func closeOutbox(of room: String) { outboxes.removeValue(forKey: room)?.stop() }

    // MARK: 알림함

    /// 받은 알림, 새것부터 (2026-12-22). 서버가 정본이고 여기 값은 화면용이다.
    var notices: [ReelNotice] = []
    var unreadNotices: Int { notices.filter { !$0.isRead }.count }

    /// 서버에서 받은 알림을 합친다. 이미 읽은 알림은 읽은 채로 둔다.
    /// 서버가 어느 자리의 일인지(target) 알려 주면 그 자리와 잇고, 서버 값에 없는 것(이어 둔 자리, 얼굴)은 그대로 둔다.
    func mergeNotices(_ fresh: [ReelNotice]) {
        var merged = notices
        for var notice in fresh {
            if notice.slot == nil { notice.slot = slotID(for: notice.target) }
            if let old = merged.firstIndex(where: { $0.id == notice.id }) {
                if notice.slot == nil { notice.slot = merged[old].slot }
                if notice.photo == nil { notice.photo = merged[old].photo }
                if merged[old].isRead { notice.isRead = true }
                merged[old] = notice
            } else {
                merged.append(notice)
            }
        }
        notices = merged.sorted { $0.date > $1.date }
    }

    /// 서버가 알려 준 팀 id(자리 id와 같다)나 초대 토큰으로 자리를 찾는다.
    private func slotID(for target: String?) -> UUID? {
        guard let target, !target.isEmpty else { return nil }
        return slots.first { $0.id.uuidString == target || $0.pendingInvite?.token == target || $0.acceptedInvite?.token == target }?.id
    }

    /// 서버에 읽음을 아직 알리지 못한 알림. 다음에 읽음 표시를 보낼 때 함께 보낸다.
    private var unsentReads: Set<String> = []

    /// 알림함을 보고 나오면 모두 읽음으로 바꾼다. 서버에 알리는 것은 실패해도 화면은 읽음으로 두고, 다음에 다시 보낸다.
    func markNoticesRead() {
        let ids = unsentReads.union(notices.filter { !$0.isRead }.map(\.id))
        guard !ids.isEmpty else { return }
        for index in notices.indices { notices[index].isRead = true }
        unsentReads = ids
        Task {
            guard (try? await meet.markNoticesRead(Array(ids))) != nil else { return }
            unsentReads.subtract(ids)
        }
    }

    /// 홈이 뜰 때와 앱으로 돌아올 때 알림을 새로 받는다. 종 단추의 점이 알림함을 열지 않아도 맞게 된다. 실패하면 그대로 둔다.
    func refreshNotices() async {
        guard let fresh = try? await meet.notices() else { return }
        mergeNotices(fresh)
    }

    // MARK: 크레딧·모임·차단

    /// 크레딧. 실제 돈으로 사지 않는다(민준님 명세 D-08). 잔액과 기록은 서버가 정본이고 여기 값은 화면용이다.
    /// 가입 환영 크레딧(D-08). 서버가 붙기 전의 출시 빌드에서는 가짜 잔액을 보여 주지 않는다. 서버가 붙으면 잔액과 기록은 서버 값을 쓴다.
    #if DEBUG || REEL_DEMO
    static let welcomeCredits = 100
    #else
    static let welcomeCredits = 0
    #endif
    private static var welcomeLog: [CreditEntry] { welcomeCredits > 0 ? [CreditEntry(title: tr("가입 환영"), amount: welcomeCredits)] : [] }
    var credits = AppStore.welcomeCredits
    var creditLog: [CreditEntry] = AppStore.welcomeLog
    /// 다녀온 모임
    var archive: [MeetRecord] = []
    /// 차단한 사람
    var blocked: [MatchPerson] = []
    /// 함께 팀을 한 친구가 근처에 있을 때 알림을 받을지 (민준님 저장소 이슈 33, 화면 시안)
    var nearbyAlerts = false

    func addCredits(_ amount: Int, title: String) {
        credits += amount
        creditLog.insert(CreditEntry(title: title, amount: amount), at: 0)
    }

    /// 매칭을 시작할 때(약속을 처음 올릴 때) 크레딧을 맡긴다. 이 팀이 이미 맡겼으면 그대로 두고 참, 잔액이 모자라면 거짓이다.
    @discardableResult
    func holdCredits() -> Bool {
        guard slots[index].heldCredits == 0 else { return true }
        guard credits >= MeetPlan.deposit else { return false }
        slots[index].heldCredits = MeetPlan.deposit
        addCredits(-MeetPlan.deposit, title: tr("약속 크레딧 맡김"))
        return true
    }

    /// 이 팀이 맡긴 크레딧을 정리한다: amount만큼(말하지 않으면 모두) 돌려받고, 나머지는 돌아오지 않는다.
    /// 맡긴 것이 없으면 아무 일도 하지 않으니, 같은 약속을 두 번 정리해도 한 번만 돌아온다. 돌려받은 것이 있으면 참.
    @discardableResult
    func releaseCredits(_ amount: Int = MeetPlan.deposit, of id: UUID) -> Bool {
        guard let found = slots.firstIndex(where: { $0.id == id }), slots[found].heldCredits > 0 else { return false }
        let back = min(amount, slots[found].heldCredits)
        slots[found].heldCredits = 0
        guard back > 0 else { return false }
        addCredits(back, title: tr("맡긴 크레딧 돌려받음"))
        return true
    }

    func createTeam(tagline: String) { self.tagline = tagline }

    #if DEBUG
    /// 확인용: 홈 화면을 여러 상태의 팀으로 채운다.
    func loadDemoTeams(count: Int) {
        guard count > 0 else { return }
        let round = DemoMeetService.sampleRound()
        func mate(_ name: String, _ color: Int) -> User { User(id: "friend", name: name, age: 24, gender: .other, colorIndex: color) }
        var made: [TeamSlot] = []
        var first = TeamSlot(inviter: mate("지우", 6), team: TeamProfile(name: "하늘지우"), plan: TeamPlan())
        first.match = MatchProgress(round: round)
        made.append(first)
        // 팀 사진이 있는 팀. 나머지는 두 얼굴이 겹쳐 보인다.
        var second = TeamSlot(inviter: mate("민서", 2), team: TeamProfile(name: "주말 러닝", photo: DemoFace.day), plan: TeamPlan())
        var room = DemoMeetService.room(with: round.teams[1])
        let choice = room.plan.options[0]
        for id in room.everyone { room.plan.picks[id] = [choice] }
        room.plan.activity = choice
        (meet as? DemoMeetService)?.adopt(room)
        second.match = MatchProgress(room: room)
        made.append(second)
        made.append(TeamSlot(invited: [InvitedFriend(id: "demo-9", name: "서연", isMember: true)]))
        made.append(TeamSlot(inviter: mate("도윤", 4), team: TeamProfile(name: "맛집 탐험대"), plan: TeamPlan()))
        slots = Array(made.prefix(min(count, Self.teamLimit)))
        // 약속을 올린 팀은 크레딧을 맡긴 상태다.
        for index in slots.indices where slots[index].plan != nil {
            active = index
            holdCredits()
        }
        active = 0
        archive = [MeetRecord(id: "old", teamName: "한강 치맥단", names: ["보리", "하루"], date: .now.addingTimeInterval(-9 * 86_400),
                              place: "여의나루역", activity: "한강 치맥", wantsAgain: true)]
        blocked = [round.teams[2].members[0]]
        creditLog.insert(CreditEntry(title: "만남 참석", amount: MeetPlan.reward), at: 0)
        credits += MeetPlan.reward
        // 알림함 예시: 위 팀들에서 있었던 일
        let hour = 3_600.0
        func at(_ index: Int) -> UUID? { slots.indices.contains(index) ? slots[index].id : nil }
        notices = [
            ReelNotice(id: "n-round", kind: .candidates, date: .now.addingTimeInterval(-0.4 * hour), slot: at(0)),
            ReelNotice(id: "n-plan", kind: .activityChosen, date: .now.addingTimeInterval(-3 * hour), slot: at(1)),
            ReelNotice(id: "n-match", kind: .matched, date: .now.addingTimeInterval(-30 * hour), isRead: true, slot: at(1)),
            ReelNotice(id: "n-team", kind: .teamMade, name: "도윤", date: .now.addingTimeInterval(-50 * hour), isRead: true, slot: at(3),
                       photo: mate("도윤", 4).photo),
            ReelNotice(id: "n-accept", kind: .accepted, name: "지우", date: .now.addingTimeInterval(-12 * 24 * hour), isRead: true, slot: at(0))
        ].filter { $0.slot != nil }
    }

    /// 확인용(`-endings YES`): 끝난 자리와 기다리는 자리를 더한다. 받은 초대가 끝남, 내가 보낸 초대가 끝남, 팀이 끝남,
    /// 그리고 수락하고 기다리는 자리와 아직 답하지 않은 받은 초대. 알림함에도 그 일들을 넣는다.
    func loadDemoEndings() {
        let hour = 3_600.0
        let asked = TeamSlot(pendingInvite: OnboardingInviter(token: "demo-ask", name: "준호", colorIndex: 1, photo: DemoFace.image(1)))
        let waiting = TeamSlot(acceptedInvite: OnboardingInviter(token: "demo-wait", name: "다은", colorIndex: 2, photo: DemoFace.image(2)))
        var closed = TeamSlot()
        closed.ending = TeamEnding(reason: .inviteClosed, name: "유나", photo: DemoFace.image(5), date: .now.addingTimeInterval(-2 * hour))
        var sent = TeamSlot(invited: [InvitedFriend(id: "demo-21", name: "하준", isMember: true), InvitedFriend(id: "demo-22", name: "수아", isMember: false)])
        sent.ending = TeamEnding(reason: .sentExpired, date: .now.addingTimeInterval(-26 * hour))
        var left = TeamSlot(inviter: User(id: "friend", name: "태오", age: 25, gender: .other, colorIndex: 3, photo: DemoFace.image(3)),
                            team: TeamProfile(name: "보드게임 모임"))
        left.ending = TeamEnding(reason: .teamLeft, name: "태오", photo: DemoFace.image(3), date: .now.addingTimeInterval(-3 * 24 * hour))
        // 팀을 채우지 않고 열었으면 처음의 빈 자리는 빼고 보여 준다.
        if slots.count == 1, let only = slots.first, only.inviter == nil, only.invited.isEmpty, only.pendingInvite == nil, only.acceptedInvite == nil, only.ending == nil {
            slots = []
        }
        slots += [asked, waiting, closed, sent, left]
        active = 0
        mergeNotices([
            ReelNotice(id: "n-ask", kind: .invited, name: "준호", date: .now.addingTimeInterval(-0.1 * hour), slot: asked.id, photo: DemoFace.image(1)),
            ReelNotice(id: "n-closed", kind: .inviteEnded, name: "유나", date: closed.ending!.date, slot: closed.id, photo: DemoFace.image(5)),
            ReelNotice(id: "n-sent", kind: .sentExpired, date: sent.ending!.date, slot: sent.id),
            ReelNotice(id: "n-left", kind: .teamEnded, name: "태오", date: left.ending!.date, isRead: true, slot: left.id, photo: DemoFace.image(3))
        ])
    }
    #endif

    /// 로그아웃하거나 계정을 지운 뒤: 이 기기에 남은 내 정보를 비우고 시작 화면으로 간다.
    func signOut() {
        me = User(id: "me", name: "", age: 0, gender: .other, colorIndex: 0)
        phone = ""
        tagline = ""
        slots = [TeamSlot()]
        active = 0
        showsHome = false
        didSeeCurtain = false
        credits = Self.welcomeCredits
        creditLog = Self.welcomeLog
        archive = []
        blocked = []
        notices = []
        unsentReads = []
        busyTeams = []
        busyRooms = []
        postingRooms = []
        for room in outboxes.keys { closeOutbox(of: room) }
        nearbyAlerts = false
        phase = .welcome
    }

    #if DEBUG || REEL_DEMO
    /// 시연: 이미 가입한 사람이 로그인했을 때. 서버가 붙으면 저장된 프로필을 불러온다.
    /// Release에는 이 진입점이 없다: 실제 로그인 연결 전까지 fail-closed다.
    func demoQuickStart() {
        me.name = "하늘"
        me.age = 24
        phase = .main
    }
    #endif
}

/// 내가 속한 팀 하나의 상태
struct TeamSlot: Identifiable {
    let id = UUID()
    var inviter: User?
    /// 초대를 보낸 쪽이 호스트다(2026-12-20 사용자 결정). 첫 약속(팀 이름·할 것·장소)은 호스트가 정한다.
    var isHost = true
    var invited: [InvitedFriend] = []
    var pendingInvite: OnboardingInviter?
    var acceptedInvite: OnboardingInviter?
    var team: TeamProfile?
    var teamDraft: TeamProfile?
    var plan: TeamPlan?
    var match = MatchProgress()
    /// 매칭을 시작하며 맡겨 둔 크레딧. 맡긴 만큼 잔액에서 이미 빠져 있다. 만나서 체크인하거나, 취소하거나, 매칭 전에 그만두면 정리하고 0이 된다.
    var heldCredits = 0
    /// 끝났으면 그 까닭. 끝난 자리는 홈 목록 아래쪽 "끝난 초대와 팀"에 모인다.
    var ending: TeamEnding?

    /// 다 끝난 자리. 팀이 끝났어도 이미 열린 방이 남아 있으면(민준님 R2 Q3) 방이 닫힐 때까지는 진행 중으로 본다.
    var isFinished: Bool { ending != nil && match.room == nil }
    /// 사진과 이름을 고칠 수 있는 팀 프로필. 아직 팀 이름을 짓기 전이거나 팀이 끝났으면 nil이다.
    var editableTeam: TeamProfile? { ending == nil ? team : nil }
}

/// 약속을 올린 뒤의 진행 상태: 받은 후보, 낸 투표, 열린 방
struct MatchProgress: Equatable {
    /// 받은 후보 묶음. 아직 오지 않았으면 nil이고, 왔는데 teams가 비어 있으면 이번에는 맞는 팀이 없었던 것이다.
    var round: CandidateRound?
    /// 내가 낸 투표. 아직 내지 않았으면 nil이다(아무도 고르지 않고 내면 빈 묶음).
    var myPicks: Set<String>?
    /// 팀원이 낸 투표. 아직이면 nil.
    var matePicks: Set<String>?
    /// 지난 묶음이 이어지지 않았다.
    var missed = false
    /// 열린 방
    var room: MeetRoom?
}

enum Gender: String, CaseIterable, Identifiable {
    // 서버의 성별 값(여성·남성·기타)에 맞춘 것이다.
    case male, female, other
    var id: String { rawValue }
    var label: String {
        switch self { case .male: "남성"; case .female: "여성"; case .other: "기타" }
    }
}

struct User: Identifiable, Hashable {
    let id: String
    var name: String
    var age: Int
    var gender: Gender
    var interests: [String] = []
    var bio = ""
    var colorIndex: Int
    var photo: UIImage?
    /// 선택 정보. 가입 마지막 단계에서 적거나 건너뛰고, 프로필 탭에서 채운다 (2026-12-18 사용자 요청).
    var height: Int? = nil
    var mbti: String? = nil
    /// none · sometimes · often
    var drinking: String? = nil
    var smoking: String? = nil
    var job: String = ""
    var school: String = ""
    /// 가입 마지막 단계나 프로필 탭에서 적는 나머지 선택 정보
    var major: String = ""
    /// PersonTrait의 id, 3개까지
    var traits: [String] = []
    /// none · sometimes · often
    var exercise: String? = nil
    /// 반려동물 none · sometimes(좋아함) · often(키움), 연락 none(필요할 때만) · sometimes · often, 주말 none(집) · sometimes(반반) · often(밖)
    var pets: String? = nil
    var texting: String? = nil
    var weekend: String? = nil
    /// "친구들이 말하는 나"에 적은 한 줄
    var friendsSay: String = ""
    /// 연결한 소셜 미디어. 키는 SocialKind의 rawValue, 값은 @ 없는 아이디.
    var socials: [String: String] = [:]
    /// 프로필 사진이 AI로 만든 것이면 "AI로 생성된 프로필" 표시를 붙인다.
    var photoIsAI: Bool = false
}

enum PersonPalette {
    private static let colors: [Color] = [.yellow, .orange, .red, .pink, .purple, .indigo, .blue, .green]
    static func color(at index: Int) -> Color { colors[((index % colors.count) + colors.count) % colors.count] }
}

extension Animation {
    static let rState = Animation.smooth(duration: 0.26)
}

@MainActor
enum Haptic {
    static func light() { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    static func medium() { UIImpactFeedbackGenerator(style: .medium).impactOccurred(intensity: 0.76) }
    static func select() { UISelectionFeedbackGenerator().selectionChanged() }
    static func success() { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    static func warning() { UINotificationFeedbackGenerator().notificationOccurred(.warning) }
}

/// 덜 채우고 "다음"을 눌렀을 때 버튼이 좌우로 흔들린다.
struct ProfileSetupNextButtonShakeEffect: GeometryEffect {
    var animatableData: CGFloat

    func effectValue(size: CGSize) -> ProjectionTransform {
        ProjectionTransform(CGAffineTransform(translationX: 7 * sin(animatableData * .pi * 6), y: 0))
    }
}
