import SwiftUI

// 온보딩이 바깥에서 빌려 쓰는 것들. 앱 본체를 붙일 때 이 파일과 ReelApp.swift만 바꾸면 된다.

/// 온보딩이 읽고 쓰는 앱 상태. 결과는 OnboardingModel.finish(into:)에서 한 번에 들어온다.
@MainActor
@Observable
final class AppStore {
    enum Phase { case welcome, signup, main }

    var phase: Phase = .welcome
    /// 가입을 막 마쳤다. 메인에 들어가기 전에 사용법 안내(GuideView)를 한 번 보여 준다.
    var showsGuide = false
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
    /// 열린 방의 진행 상태
    var match: MatchProgress {
        get { slots[index].match }
        set { slots[index].match = newValue }
    }
    /// 이 자리가 끝났으면 그 까닭(초대 마감·취소·만료, 팀 해체). 끝난 자리는 끝맺음 화면을 보여 준다.
    var ending: TeamEnding? {
        get { slots[index].ending }
        set { slots[index].ending = newValue }
    }
    /// 이 팀이 약속 없이 쉬고 있으면 그 까닭
    var idle: TeamIdle? {
        get { slots[index].idle }
        set { slots[index].idle = newValue }
    }

    /// 실제로 생긴 팀 수. 팀 네 개 상한은 이것만 센다: 초대·수락·선택 대기와 끝난 자리는 세지 않는다(민준님 R2, 2026-12-21).
    /// 같은 팀이 약속을 여러 개 잡았으면 자리는 여럿이어도 한 팀이다.
    var formedTeams: Int { Set(slots.filter { $0.inviter != nil && $0.ending == nil }.map(\.crew)).count }
    var canAddTeam: Bool { formedTeams < Self.teamLimit }

    /// 새 팀 자리를 만들고 그 팀으로 옮긴다. 이미 네 팀이면 만들지 않는다.
    @discardableResult
    func addTeam() -> Bool {
        guard canAddTeam else { return false }
        cameFrom = activeID
        slots.append(TeamSlot())
        active = slots.count - 1
        return true
    }

    // MARK: 같은 팀의 다른 약속 (2027-01-01 사용자: "다른 팀한테도 약속 이미 걸려있는 상황에서 저 시간대가 아니면 가능하고")

    /// 한 팀이 함께 둘 수 있는 약속의 수(노션 2026-12-25: 동시에 세 개까지)
    static let planLimit = 3

    /// 이 자리와 같은 팀의 다른 자리들
    func siblings(of id: UUID) -> [TeamSlot] {
        guard let crew = slot(id)?.crew else { return [] }
        return slots.filter { $0.crew == crew && $0.id != id }
    }

    /// 이 팀이 약속을 하나 더 잡을 수 있는지
    func canAddPlan(beside id: UUID) -> Bool {
        guard let one = slot(id), one.inviter != nil, one.team != nil, one.ending == nil else { return false }
        return siblings(of: id).count + 1 < Self.planLimit
    }

    /// 같은 팀으로 약속을 하나 더 잡는다. 앞 약속은 그대로 두고 새 자리에서 날짜부터 고른다. 할 것과 동네는 앞의 답에서 시작한다.
    func addPlan(beside id: UUID) {
        guard canAddPlan(beside: id), let old = slot(id) else { return }
        var fresh = TeamSlot()
        fresh.crew = old.crew
        (fresh.inviter, fresh.isHost, fresh.team, fresh.sawTeamMade) = (old.inviter, old.isHost, old.team, true)
        fresh.idle = .met
        if var draft = old.plan {
            (draft.day, draft.openDays) = (nil, [])
            fresh.planDraft = draft
        }
        slots.append(fresh)
        startPost(team: fresh.id)
    }

    /// 이 자리에서 약속을 잡을 때 피해야 하는 시간들: 내가 만나기로 한 모든 약속과, 같은 팀이 이미 올려 둔 약속.
    func taken(besides id: UUID) -> [DateInterval] {
        let crew = slot(id)?.crew
        return slots.compactMap { one in
            guard one.id != id else { return nil }
            if let room = one.match.room {
                guard room.closed == nil, !room.isMeetingDone else { return nil }
                // 끝나는 때는 우리가 올린 약속에서 안다. 모르면 두 시간으로 본다.
                let start = room.plan.date
                let end = one.plan?.endsAt.flatMap { $0 > start && $0 < start + 43_200 ? $0 : nil } ?? start + 7_200
                return DateInterval(start: start, end: end)
            }
            guard one.crew == crew, let start = one.plan?.startsAt, let end = one.plan?.endsAt, start < end else { return nil }
            return DateInterval(start: start, end: end)
        }
    }

    /// 새 자리를 만들기 전에 보던 팀. 초대를 보내지 않고 나와서 새 자리가 지워지면 이 팀으로 돌아간다.
    @ObservationIgnored private var cameFrom: UUID?

    /// 지금 자리를 새 빈 자리로 바꾼다. 끝난 자리에서 "친구 초대하기"로 초대를 마치면 같은 줄에서 새로 시작한다.
    func resetActiveTeam() {
        slots[index] = TeamSlot()
    }

    /// 지금 보고 있는 팀을 지운다. 하나뿐이면 빈 자리로 되돌린다.
    func removeActiveTeam() {
        removeTeam(id: activeID)
    }

    /// 이 id의 자리를 지운다. 하나뿐이면 빈 자리로 되돌린다.
    /// 서버 답을 기다린 뒤에 지울 때는 꼭 이것을 쓴다: 그 사이 다른 팀을 열었어도 보고 있는 자리는 그대로 가리킨다.
    func removeTeam(id: UUID) {
        guard let gone = slots.firstIndex(where: { $0.id == id }) else { return }
        guard slots.count > 1 else {
            slots = [TeamSlot()]
            active = 0
            return
        }
        let current = activeID
        // 같은 팀의 다른 약속이 있으면 그리로, 초대를 보내지 않고 나온 빈 자리면 보던 팀으로 돌아간다.
        let back = siblings(of: id).first?.id ?? (slots[gone].isBlank ? cameFrom : nil)
        slots.remove(at: gone)
        if let kept = slots.firstIndex(where: { $0.id == current }) ?? slots.firstIndex(where: { $0.id == back }) { active = kept } else { openFirstTeam() }
    }

    /// 앱을 켰을 때와 보던 팀이 없어졌을 때 먼저 보여 줄 팀을 고른다: 만나기로 한 팀(가까운 날부터)이 있으면 그 채팅방,
    /// 없으면 내가 할 일이 있는 팀, 그것도 없으면 첫 팀 (2026-12-22 사용자: "매칭되었으면 앱 들어오자마자 채팅이랑 저런거 나왔으면").
    func openFirstTeam() {
        let meets = slots.filter { $0.match.room?.closed == nil && ($0.match.room?.plan.daysLeft ?? -1) >= 0 }
        let first = meets.min { ($0.match.room?.plan.date ?? .distantFuture) < ($1.match.room?.plan.date ?? .distantFuture) }
            ?? slots.first { $0.headline.needsMe && !$0.isBlank } ?? slots.inOrder.first
        active = slots.firstIndex { $0.id == first?.id } ?? 0
    }

    /// 이 id의 팀 화면을 연다. 왼쪽 위 얼굴의 메뉴와 알림함에서 팀을 골랐을 때다.
    func open(team id: UUID) {
        guard let found = slots.firstIndex(where: { $0.id == id }) else { return }
        active = found
        isExploring = false
    }

    /// 탐색에서 "약속 올리기"나 "약속 수정하기"를 눌렀다. 그 팀의 화면을 열되, 쉬는 화면을 거치지 않고 바로 첫 질문이나 고치는 화면부터 보여 준다(TeamFlowView.beginIfAsked).
    func startPost(team id: UUID) {
        posting = id
        open(team: id)
    }

    /// 이 id의 자리
    func slot(_ id: UUID) -> TeamSlot? { slots.first { $0.id == id } }

    /// 이 id의 자리를 고친다. 서버 답은 늘 이것으로 적는다: 기다리는 사이 다른 팀을 열었을 수 있어서, "지금 자리"에 적으면 엉뚱한 팀이 바뀐다.
    /// 고치는 묶음 안에서 slots를 다시 읽지 않는다(같은 값을 동시에 건드려 앱이 멈춘다).
    func edit(slot id: UUID, _ change: (inout TeamSlot) -> Void) {
        guard let found = slots.firstIndex(where: { $0.id == id }) else { return }
        change(&slots[found])
    }

    /// 초대나 팀이 끝났다. 이 자리를 끝난 자리로 바꾼다.
    func end(slot id: UUID, with ending: TeamEnding) {
        edit(slot: id) { slot in
            slot.acceptedInvite = nil
            slot.ending = ending
        }
        // 팀이 끝나면 같은 팀의 다른 약속도 함께 끝난다. 이미 만나기로 한 약속은 남는다.
        for other in siblings(of: id) where other.ending == nil {
            if other.match.room == nil { removeTeam(id: other.id) } else { edit(slot: other.id) { $0.ending = ending } }
        }
    }

    /// 내가 팀을 그만뒀다. 이미 열린 방이 있으면 방과 약속은 남으니(민준님 R2 Q3) 방이 닫힐 때까지 자리를 남기고, 없으면 지운다.
    func leftTeam(id: UUID) {
        guard let left = slot(id) else { return }
        let ending = TeamEnding(reason: .selfLeft, name: left.inviter?.name ?? "", photo: left.inviter?.photo)
        for one in [left] + siblings(of: id) {
            if one.match.room == nil { removeTeam(id: one.id) } else { edit(slot: one.id) { $0.ending = ending } }
        }
    }

    /// 이 id의 팀 사진과 이름을 바꾼다. 서버 답을 기다리는 사이 다른 팀을 열 수 있어서 id로 찾는다.
    func updateTeam(id: UUID, _ edit: TeamEdit) {
        guard let crew = slot(id)?.crew else { return }
        for index in slots.indices where slots[index].crew == crew {
            if let team = slots[index].team { slots[index].team = edit.applied(to: team) }
        }
    }

    /// 서버 답을 기다리는 자리들. 그동안 "나" 화면에서 그 팀을 다시 그만두지 못하게 막는다. 닫았다 열어도 이어지도록 여기에 둔다.
    var busyTeams: Set<UUID> = []
    /// 체크인의 서버 답을 기다리는 방들. 약속 시트에 두면 시트를 닫았다 열 때 단추가 되살아나 같은 요청을 두 번 보낸다(2026-12-22 독립 리뷰).
    var busyRooms: Set<String> = []

    // MARK: 가입 뒤 화면

    /// 둘러보는 중인지. 지금 팀의 진행 화면이 곧 메인이고, 둘러보기는 공개한 약속에서 "맞는 팀 둘러보기"를 눌러 그 위로 들어간다.
    /// 아래 탭은 없다 (2026-12-31 사용자: "솔직히 저 아래 탐색 탭이 왜 있는지 모르겠음").
    var isExploring = false
    /// 열리자마자 약속 올리기를 시작할 팀(startPost)
    var posting: UUID?
    /// 내 정보("나")와 알림함 시트가 떠 있는지
    var showsMe = false
    var showsNotices = false
    /// 팀 화면의 시작 로고 애니메이션을 이미 봤는지. 다른 팀을 열 때는 다시 틀지 않는다.
    var didSeeCurtain = false
    /// 둘러보기·신청·방·약속을 맡는 서비스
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
    /// 마지막으로 불러올 때 실패했는지
    var missedNotices = false
    var unreadNotices: Int { notices.filter { !$0.isRead }.count }

    /// 서버에서 받은 알림을 합친다. 이미 읽은 알림은 읽은 채로 둔다.
    /// 서버가 어느 자리의 일인지(target) 알려 주면 그 자리와 잇고, 서버 값에 없는 것(이어 둔 자리, 얼굴)은 그대로 둔다.
    func mergeNotices(_ fresh: [ReelNotice]) {
        missedNotices = false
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

    /// 메인이 뜰 때와 앱으로 돌아올 때 알림을 새로 받는다. 종 단추의 점이 알림함을 열지 않아도 맞게 된다. 실패하면 그대로 둔다.
    func refreshNotices() async {
        guard let fresh = try? await meet.notices() else {
            if !Task.isCancelled { missedNotices = true }
            return
        }
        mergeNotices(fresh)
    }

    // MARK: 모임·차단

    /// 다녀온 모임
    var archive: [MeetRecord] = []
    /// 차단한 사람
    var blocked: [MatchPerson] = []
    /// 탐색 탭에서 보고 있는 팀들
    var explore = ExploreState()
    /// 함께 팀을 한 친구가 근처에 있을 때 알림을 받을지 (민준님 저장소 이슈 33, 화면 시안)
    var nearbyAlerts = false

    // MARK: 약속 (2026-12-25 새 기획)

    /// 내가 이 팀의 약속을 올렸다(고쳐서 다시 올릴 때도 같다). 올린 나는 확인한 것이고, 팀원까지 확인하면 공개된다.
    func post(_ plan: TeamPlan, of id: UUID) { place(plan, in: id, approval: .waitsForMate) }

    /// 올린 약속을 자리에 적는다. 누가 올렸는지에 따라 다음에 확인할 사람(approval)이 다르다.
    func place(_ plan: TeamPlan, in id: UUID, approval: PlanApproval) {
        edit(slot: id) { slot in
            guard slot.ending == nil, slot.match.room == nil else { return }
            slot.isRevised = slot.plan != nil
            slot.hadApplications = slot.plan != nil && (slot.hadApplications || slot.applications.contains { $0.state != .ended })
            slot.plan = plan
            slot.approval = approval
            slot.planDraft = nil
            slot.idle = nil
            // 진행 중이던 신청은 앞의 약속에 한 것이다. 바뀐 약속이 공개되면, 네 명이 다시 동의할 신청들을 서버에서 새로 받아 온다.
            slot.applications = []
        }
    }

    /// 두 사람이 모두 확인해서 공개됐다. seen은 확인한 약속이다: 그 사이 고쳤으면 앞의 약속에 한 확인이라 받지 않는다.
    /// 날짜를 맡긴 약속이었으면 seen에 팀원이 고른 날이 담겨 온다.
    func publish(_ seen: TeamPlan, of id: UUID) {
        edit(slot: id) { slot in
            guard slot.plan?.matches(seen) == true else { return }
            slot.plan = seen
            slot.plan?.openDays = []
            slot.approval = .published
            slot.hadApplications = false
        }
    }

    /// 이 팀의 약속이 끝났다(내렸거나 시간이 지났다). 답은 남겨 두어, 다시 올릴 때 처음부터 고르지 않게 한다.
    func endPlan(of id: UUID, because reason: TeamIdle) {
        // 같은 팀의 다른 약속이 있으면 이 자리는 더 필요 없다.
        if let one = slot(id), one.plan != nil, one.match.room == nil, !siblings(of: id).isEmpty { return removeTeam(id: id) }
        edit(slot: id) { slot in
            guard var draft = slot.plan, slot.match.room == nil else { return }
            if draft.hasStarted { (draft.day, draft.openDays) = (nil, []) }
            // 날짜를 맡기는 것은 방장의 일이라, 팀원이 새로 올릴 때는 날부터 고른다.
            if !slot.isHost || draft.day != nil { draft.openDays = [] }
            slot.plan = nil
            slot.planDraft = draft
            slot.idle = reason
            slot.applications = []
        }
    }

    /// 올려 둔 약속 가운데 가장 먼저 시간이 다 되는 때
    var nextPlanEnd: Date? { slots.compactMap(\.planEnd).min() }

    /// 시간이 다 된 약속을 접는다. 서버도 그때부터 보여 주지 않는다.
    func expirePlans(at now: Date = .now) {
        for slot in slots {
            if let end = slot.planEnd, end <= now { endPlan(of: slot.id, because: .expired) }
        }
    }

    // MARK: 신청과 동의 (2026-12-25 새 기획)

    /// 이 id의 팀 이름으로 신청한다. 신청한 나는 동의한 것이고, 나머지 세 사람에게는 서버가 묻는다. 실패하면 까닭을 던진다.
    func apply(to other: CandidateTeam, terms: TeamPlan, from id: UUID) async throws {
        note(try await meet.apply(to: other.id, team: id.uuidString, terms: terms), of: id)
    }

    /// 신청에 동의한다. 거절과 취소는 카드가 넘어가는 움직임과 함께 적어야 해서 신청 현황 창(ApplicationsView)이 서버에 알린 뒤 drop·forget을 부른다.
    func agree(to application: TeamApplication, of id: UUID) async throws {
        note(try await meet.answer(application.id, team: id.uuidString, agrees: true, terms: application.terms), of: id)
    }

    /// 우리가 거둔 신청을 목록에서 지운다. 그 팀은 둘러보기에 남아서 다시 신청할 수 있다.
    func forget(_ application: TeamApplication, of id: UUID) {
        edit(slot: id) { $0.applications.removeAll { $0.id == application.id } }
    }

    /// 이 신청은 더 보여 주지 않는다: 내가 거절했거나, 이어지지 않았다는 말을 봤다.
    func drop(_ application: TeamApplication, of id: UUID) {
        edit(slot: id) { slot in
            slot.seenEnds.insert(application.id)
            // 서버의 다음 목록을 기다리지 않고 바로 끝난 것으로 적는다. 그 사이 거절한 카드가 남아 있지 않게.
            if let found = slot.applications.firstIndex(where: { $0.id == application.id }) { slot.applications[found].state = .ended }
        }
        // 다른 팀의 약속으로 둘러보는 중이면 그 목록은 그대로 둔다.
        if explore.query?.team == id { explore.remove(team: application.other.id) }
    }

    /// 서버가 돌려준 신청 하나를 자리에 적는다. 기다리는 사이 약속이 내려갔거나 방이 열렸으면 적지 않는다.
    private func note(_ application: TeamApplication, of id: UUID) {
        edit(slot: id) { slot in
            guard slot.isPublic else { return }
            if let found = slot.applications.firstIndex(where: { $0.id == application.id }) { slot.applications[found] = application } else { slot.applications.append(application) }
        }
    }

    /// 이 id의 팀의 약속이 확정돼 방이 열렸다. 넣어 둔 신청과 들어온 신청은 여기서 끝나고, 만나기로 한 팀은 탐색에서 뺀다.
    func openRoom(_ room: MeetRoom, of id: UUID) {
        edit(slot: id) { slot in
            slot.applications = []
            slot.idle = nil
            slot.match = MatchProgress(room: room, isNew: true)
        }
        explore.remove(team: room.other.id)
    }

    /// 사람을 차단했다: 그 사람이 있는 팀을 둘러보기에서 빼고, 진행 중이던 신청도 더 보여 주지 않는다(서버도 그 신청을 끝낸다).
    func block(_ person: MatchPerson) {
        if !blocked.contains(where: { $0.id == person.id }) { blocked.append(person) }
        explore.remove(person: person.id)
        for old in slots {
            edit(slot: old.id) { slot in
                let gone = slot.applications.filter { $0.other.members.contains { $0.id == person.id } }.map(\.id)
                slot.seenEnds.formUnion(gone)
                slot.applications.removeAll { gone.contains($0.id) }
            }
        }
    }

    func createTeam(tagline: String) { self.tagline = tagline }

    #if DEBUG
    /// 시연 팀이 올린 약속: 사흘 뒤 저녁, 성동구. `-plandays 5`면 닷새 뒤로, `-planstart 1110`이면 시작을 그날 0시부터 1110분 뒤(오후 6:30)로 바꿔 본다.
    static var demoPlan: TeamPlan {
        func number(_ name: String) -> Int? { UserDefaults.standard.string(forKey: name).flatMap { Int($0) } }
        var plan = TeamPlan(day: Calendar.current.date(byAdding: .day, value: number("plandays") ?? 3, to: Calendar.current.startOfDay(for: .now)),
                            activities: [.meal, .coffee], place: .area(name: "성동구", latitude: 37.5446, longitude: 127.0559))
        if let start = number("planstart") { plan.start = start }
        return plan
    }

    /// 확인용: 여러 상태의 팀으로 채운다.
    func loadDemoTeams(count: Int) {
        guard count > 0 else { return }
        let others = DemoMeetService.sampleTeams()
        func mate(_ name: String, _ color: Int) -> User { User(id: "friend", name: name, age: 24, gender: .other, colorIndex: color, photo: DemoFace.image(color)) }
        if me.photo == nil { me.photo = DemoFace.image(4) }
        var made: [TeamSlot] = []
        made.append(TeamSlot(inviter: mate(demo("지우"), 6), team: TeamProfile(name: demo("하늘지우")), plan: Self.demoPlan, approval: .published))
        // 팀 사진이 있는 팀. 나머지는 두 사람의 사진이 보인다.
        var second = TeamSlot(inviter: mate(demo("민서"), 11), team: TeamProfile(name: demo("주말 러닝"), photo: DemoFace.day), plan: Self.demoPlan, approval: .published)
        var room = DemoMeetService.room(with: others[1])
        let choice = room.plan.options[0]
        for id in room.everyone { room.plan.picks[id] = [choice] }
        room.plan.activity = choice
        (meet as? DemoMeetService)?.adopt(room)
        second.match = MatchProgress(room: room)
        made.append(second)
        made.append(TeamSlot(invited: [InvitedFriend(id: "demo-9", name: demo("서연"), photo: DemoFace.image(2), isMember: true)]))
        made.append(TeamSlot(inviter: mate(demo("도윤"), 10), team: TeamProfile(name: demo("맛집 탐험대")), plan: Self.demoPlan, approval: .published))
        slots = Array(made.prefix(min(count, Self.teamLimit)))
        active = 0
        for slot in slots { DemoMeetService.posted[slot.id.uuidString] = slot.plan }
        archive = [MeetRecord(id: "old", teamName: demo("한강 치맥단"), names: [demo("보리"), demo("하루")], date: .now.addingTimeInterval(-9 * 86_400),
                              place: demo("여의나루역"), activity: demo("한강 치맥"), wantsAgain: true)]
        blocked = [others[2].members[0]]
        // 알림함 예시: 위 팀들에서 있었던 일
        let hour = 3_600.0
        func at(_ index: Int) -> UUID? { slots.indices.contains(index) ? slots[index].id : nil }
        notices = [
            ReelNotice(id: "n-public", kind: .planPublished, date: .now.addingTimeInterval(-0.4 * hour), slot: at(0)),
            ReelNotice(id: "n-plan", kind: .activityChosen, date: .now.addingTimeInterval(-3 * hour), slot: at(1)),
            ReelNotice(id: "n-match", kind: .matched, date: .now.addingTimeInterval(-30 * hour), isRead: true, slot: at(1)),
            ReelNotice(id: "n-team", kind: .teamMade, name: demo("도윤"), date: .now.addingTimeInterval(-50 * hour), isRead: true, slot: at(3),
                       photo: mate(demo("도윤"), 10).photo),
            ReelNotice(id: "n-accept", kind: .accepted, name: demo("지우"), date: .now.addingTimeInterval(-12 * 24 * hour), isRead: true, slot: at(0),
                       photo: mate(demo("지우"), 6).photo)
        ].filter { $0.slot != nil }
    }

    /// 확인용(`-endings YES`): 끝난 자리와 기다리는 자리를 더한다. 받은 초대가 끝남, 내가 보낸 초대가 끝남, 팀이 끝남,
    /// 그리고 수락하고 기다리는 자리와 아직 답하지 않은 받은 초대. 알림함에도 그 일들을 넣는다.
    func loadDemoEndings() {
        let hour = 3_600.0
        let asked = TeamSlot(pendingInvite: OnboardingInviter(token: "demo-ask", name: demo("준호"), colorIndex: 1, photo: DemoFace.image(1)))
        let waiting = TeamSlot(acceptedInvite: OnboardingInviter(token: "demo-wait", name: demo("다은"), colorIndex: 2, photo: DemoFace.image(2)))
        var closed = TeamSlot()
        closed.ending = TeamEnding(reason: .inviteClosed, name: demo("유나"), photo: DemoFace.image(5), date: .now.addingTimeInterval(-2 * hour))
        var sent = TeamSlot(invited: [InvitedFriend(id: "demo-21", name: demo("하준"), isMember: true), InvitedFriend(id: "demo-22", name: demo("수아"), isMember: false)])
        sent.ending = TeamEnding(reason: .sentExpired, date: .now.addingTimeInterval(-26 * hour))
        var left = TeamSlot(inviter: User(id: "friend", name: demo("태오"), age: 25, gender: .other, colorIndex: 3, photo: DemoFace.image(3)),
                            team: TeamProfile(name: demo("보드게임 모임")))
        left.ending = TeamEnding(reason: .teamLeft, name: demo("태오"), photo: DemoFace.image(3), date: .now.addingTimeInterval(-3 * 24 * hour))
        // 팀을 채우지 않고 열었으면 처음의 빈 자리는 빼고 보여 준다.
        if slots.count == 1, slots[0].isBlank { slots = [] }
        slots += [asked, waiting, closed, sent, left]
        active = 0
        mergeNotices([
            ReelNotice(id: "n-ask", kind: .invited, name: demo("준호"), date: .now.addingTimeInterval(-0.1 * hour), slot: asked.id, photo: DemoFace.image(1)),
            ReelNotice(id: "n-closed", kind: .inviteEnded, name: demo("유나"), date: closed.ending!.date, slot: closed.id, photo: DemoFace.image(5)),
            ReelNotice(id: "n-sent", kind: .sentExpired, date: sent.ending!.date, slot: sent.id),
            ReelNotice(id: "n-left", kind: .teamEnded, name: demo("태오"), date: left.ending!.date, isRead: true, slot: left.id, photo: DemoFace.image(3))
        ])
    }

    /// 확인용(`-homestates YES`): 팀 자리가 가질 수 있는 상태를 하나씩 모두 늘어놓는다. `-homepage N`으로 그 자리부터 본다.
    func loadDemoStates() {
        if me.photo == nil { me.photo = DemoFace.image(4) }
        let others = DemoMeetService.sampleTeams(), open = DemoMeetService.openTeams(matching: Self.demoPlan)
        /// 그 팀과 주고받는 신청 하나
        func application(_ index: Int, _ direction: TeamApplication.Direction, _ edit: (inout TeamApplication) -> Void = { _ in }) -> TeamApplication {
            let other = open[index]
            var one = TeamApplication(id: "demo-\(index)", direction: direction, other: other, terms: other.plan.flatMap { Self.demoPlan.overlap(with: $0) } ?? Self.demoPlan,
                                      sentAt: .now.addingTimeInterval(-600 * Double(index)), deadline: .now + 80_000)
            if direction == .sent { one.mine = true } else { one.theirs = true }
            edit(&one)
            return one
        }
        func friend(_ name: String, _ face: Int, accepted: Bool = false, declined: Bool = false) -> InvitedFriend {
            InvitedFriend(id: "demo-\(name)", name: name, photo: DemoFace.image(face), isMember: true, hasAccepted: accepted, hasDeclined: declined)
        }
        func team(_ name: String?, _ edit: (inout TeamSlot) -> Void = { _ in }) -> TeamSlot {
            var slot = TeamSlot(inviter: User(id: "friend", name: demo("지우"), age: 24, gender: .other, colorIndex: 6, photo: DemoFace.image(6)), team: name.map { TeamProfile(name: $0) })
            edit(&slot)
            return slot
        }
        func room(_ days: Int, _ edit: (inout MeetRoom) -> Void = { _ in }) -> TeamSlot {
            team(demo("하늘지우")) { slot in
                var room = DemoMeetService.room(with: others[0])
                room.plan.day = Calendar.current.date(byAdding: .day, value: days, to: TeamPlan.choices()[0]) ?? room.plan.day
                edit(&room)
                slot.plan = Self.demoPlan
                slot.approval = .published
                slot.match = MatchProgress(room: room)
            }
        }
        /// 두 사람이 모두 확인해서 공개된 약속이 있는 팀
        func posted(_ edit: (inout TeamSlot) -> Void = { _ in }) -> TeamSlot {
            team(demo("하늘지우")) { slot in
                slot.plan = Self.demoPlan
                slot.approval = .published
                edit(&slot)
            }
        }
        func decide(_ room: inout MeetRoom) {
            for id in room.everyone { room.plan.picks[id] = [room.plan.options[0]] }
            room.plan.activity = room.plan.options[0]
        }
        slots = [
            TeamSlot(),
            TeamSlot(invited: [friend(demo("서연"), 2)]),
            TeamSlot(invited: [friend(demo("서연"), 2), friend(demo("민서"), 11)]),
            TeamSlot(invited: [friend(demo("서연"), 2, accepted: true), friend(demo("민서"), 11)]),
            TeamSlot(invited: [friend(demo("서연"), 2, accepted: true), friend(demo("민서"), 11, accepted: true)]),
            TeamSlot(invited: [friend(demo("서연"), 2, declined: true)]),
            TeamSlot(invited: [InvitedFriend(id: "demo-kate", name: "Kate Bell", photo: nil, isMember: false)]),
            TeamSlot(invited: [InvitedFriend(id: "demo-mom", name: demo("동네친구"), photo: nil, isMember: false, hasAccepted: true)]),
            TeamSlot(pendingInvite: OnboardingInviter(token: "demo-ask", name: demo("준호"), colorIndex: 1, photo: DemoFace.image(1))),
            TeamSlot(acceptedInvite: OnboardingInviter(token: "demo-wait", name: demo("다은"), colorIndex: 2, photo: DemoFace.image(2))),
            team(nil),
            team(nil) { $0.isHost = false },
            team(nil) { $0.isHost = false; $0.sawTeamMade = true },
            team(demo("하늘지우")),
            // 14부터: 공개됨, 팀원의 확인을 기다림, 이어지지 않은 신청, 답할 신청이 섞여 있음(새로 들어옴·팀원이 보냄·다시 동의), 답을 기다리는 신청 셋
            posted(),
            posted { $0.approval = .waitsForMate },
            posted { $0.applications = [application(0, .sent) { $0.state = .ended }] },
            posted { $0.applications = [application(0, .received), application(1, .sent) { $0.mine = false; $0.mate = true },
                                        application(2, .sent) { $0.mine = false; $0.needsAgain = true }] },
            posted { $0.applications = [application(0, .sent), application(1, .sent) { $0.mate = true }, application(2, .received) { $0.mine = true }] },
            room(3),
            room(1, decide),
            room(0, decide),
            room(-1, decide),
            room(0) { decide(&$0); $0.plan.checkedIn = Set($0.everyone) },
            room(2) { $0.closed = .otherLeft },
            posted { $0.team?.photo = DemoFace.day },
            { var slot = room(2, decide); slot.team?.photo = DemoFace.day; slot.match.room?.other.photo = DemoFace.dusk; return slot }(),
            { var slot = team(demo("하늘지우")); slot.ending = TeamEnding(reason: .teamLeft, name: demo("지우"), photo: DemoFace.image(6)); return slot }(),
            // 28부터: 답을 기다리는 신청 하나(팀원도 동의함), 들어온 신청 하나, 네 명이 모두 동의함, 들어온 신청 셋, 만남을 마친 팀, 팀원이 보낸 신청
            posted { $0.applications = [application(0, .sent) { $0.mate = true }] },
            posted { $0.applications = [application(4, .received)] },
            posted { $0.applications = [application(0, .sent) { $0.mate = true; $0.theirs = true; $0.state = .paying; $0.deadline = .now + 3_600 }] },
            posted { $0.applications = [3, 4, 5].map { application($0, .received) } },
            team(demo("하늘지우")) { $0.idle = .met },
            posted { $0.applications = [application(1, .sent) { $0.mine = false; $0.mate = true }] },
            // 34부터: 팀원이 올린 약속을 내가 확인할 차례, 내린 약속, 시간이 지난 약속
            posted { $0.approval = .needsMe },
            team(demo("하늘지우")) { $0.idle = .closed(by: nil); $0.planDraft = Self.demoPlan },
            team(demo("하늘지우")) { $0.idle = .expired }
        ]
        active = 0
    }
    #endif

    /// 로그아웃하거나 계정을 지운 뒤: 이 기기에 남은 내 정보를 비우고 시작 화면으로 간다.
    func signOut() {
        me = User(id: "me", name: "", age: 0, gender: .other, colorIndex: 0)
        phone = ""
        tagline = ""
        slots = [TeamSlot()]
        active = 0
        isExploring = false
        showsMe = false
        showsNotices = false
        didSeeCurtain = false
        archive = []
        blocked = []
        explore = ExploreState()
        notices = []
        missedNotices = false
        unsentReads = []
        busyTeams = []
        busyRooms = []
        for room in outboxes.keys { closeOutbox(of: room) }
        nearbyAlerts = false
        phase = .welcome
    }

    #if DEBUG || REEL_DEMO
    /// 시연: 이미 가입한 사람이 로그인했을 때. 서버가 붙으면 저장된 프로필을 불러온다.
    /// Release에는 이 진입점이 없다: 실제 로그인 연결 전까지 fail-closed다.
    func demoQuickStart() {
        me.name = demo("하늘")
        me.age = 24
        openFirstTeam()
        phase = .main
    }
    #endif
}

/// 내가 속한 팀 하나의 상태
struct TeamSlot: Identifiable {
    let id = UUID()
    /// 어느 팀인지. 같은 팀이 겹치지 않는 시간에 약속을 더 잡으면 자리가 늘고, 그 자리들은 이 값이 같다.
    var crew = UUID()
    var inviter: User?
    /// 초대를 보낸 쪽이 호스트다(2026-12-20 사용자 결정). 첫 약속(팀 이름·할 것·장소)은 호스트가 정한다.
    var isHost = true
    var invited: [InvitedFriend] = []
    var pendingInvite: OnboardingInviter?
    var acceptedInvite: OnboardingInviter?
    var team: TeamProfile?
    var teamDraft: TeamProfile?
    var plan: TeamPlan?
    /// 올린 약속을 두 사람이 다 확인했는지. 약속(plan)이 있을 때만 뜻이 있다.
    var approval = PlanApproval.waitsForMate
    /// 올라가 있던 약속을 고친 것인지. 내가 확인할 차례일 때 "올렸어요"와 "고쳤어요"를 가른다.
    var isRevised = false
    /// 고치기 전의 약속에 진행 중인 신청이 있었는지. 팀원이 확인하기 전에 또 고칠 때도 "네 명이 다시 동의해야 해요"를 알려 준다.
    var hadApplications = false
    var match = MatchProgress()
    /// 끝났으면 그 까닭. 끝난 자리는 진행 중인 팀 뒤에 놓인다.
    var ending: TeamEnding?
    /// 내가 초대받은 팀원일 때, "우리 팀이 생겼어요"를 봤는지. 다른 팀에 다녀와도 "약속을 정하고 있어요" 화면으로 돌아오게 적어 둔다.
    var sawTeamMade = false

    /// 보내고 받은 신청들. 서버의 목록 그대로이고, 화면에는 골라서 보여 준다(openApplications). 약속이 공개돼 있는 동안에만 있다.
    var applications: [TeamApplication] = []
    /// 내가 거절했거나, 이어지지 않았다는 말을 본 신청들. 다시 보여 주지 않는다.
    var seenEnds: Set<String> = []
    /// 올린 약속이 없으면 그 까닭. 새 약속을 올리는 화면(OpenTeamView)을 보여 준다. 아직 한 번도 올리지 않은 팀은 nil이다.
    var idle: TeamIdle?
    /// 고르다 만 약속. 다른 팀을 보고 돌아와도 처음부터 다시 고르지 않게 적어 둔다.
    var planDraft: TeamPlan?
    /// 초대를 마지막으로 보낸 때. "초대 다시 보내기"를 언제부터 누를 수 있는지 여기서 센다.
    var invitesSentAt = Date.now

    /// 올린 약속이 저절로 끝나는 때: 공개됐으면 약속이 끝나는 시각, 아직 확인을 기다리면 시작하는 시각이다(그 뒤로는 공개할 수 없다).
    var planEnd: Date? {
        guard ending == nil, match.room == nil, let plan else { return nil }
        // 날짜를 맡긴 약속은 팀원이 고를 수 있는 마지막 날까지 기다린다.
        if plan.asksDay { return plan.openDays.max().map { TeamPlan.date(plan.start, after: $0) } }
        return approval == .published ? plan.endsAt : plan.startsAt
    }
    /// 다 끝난 자리. 팀이 끝났어도 이미 열린 방이 남아 있으면(민준님 R2 Q3) 방이 닫힐 때까지는 진행 중으로 본다.
    var isFinished: Bool { ending != nil && match.room == nil }
    /// 사진과 이름을 고칠 수 있는 팀 프로필. 아직 팀 이름을 짓기 전이거나 팀이 끝났으면 nil이다.
    var editableTeam: TeamProfile? { ending == nil ? team : nil }
    /// 아직 아무 일도 없는 빈 자리
    var isBlank: Bool { inviter == nil && invited.isEmpty && pendingInvite == nil && acceptedInvite == nil && ending == nil }
}

/// 약속이 확정된 뒤의 진행 상태
struct MatchProgress: Equatable {
    /// 열린 방
    var room: MeetRoom?
    /// 방이 막 열려서 "매칭됐어요" 화면을 아직 보지 않았다.
    var isNew = false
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
