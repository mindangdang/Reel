#if DEBUG
import SwiftUI

// 확인용(개발용 빌드에만 들어간다): 서버 없이 서버용 화면을 모두 눌러 본다. 화면과 저장 도구는 실제 것을 그대로 쓰고, 통신만 앱 안의 가짜 서버가 대신 답한다.
// 관계(호감·친구)와 그룹(그룹·다시 만나기)은 이미 있는 시험용 서비스(DemoRelationshipService·DemoGroupService)를 끼운다.
//   -servercheck 이름                            어느 화면부터 볼지. menu면 목록이 나온다. 이름은 아래 Place에 있다.
//   -serverapps none                            신청이 하나도 없는 팀. mine(나만 동의함), agreed(네 명 동의), pay(임시 예약·결제 대기), released(예약 풀림)면 그 신청 하나만 있다.
//   -serverempty YES                            팀도 초대도 알림도 없는 계정
//   -serverfail 이름                            무엇이 잘못되는지: offline(처음 두 번은 연결 실패), denied(약속이 사라짐), empty(맞는 팀 없음), notready(자격 부족),
//                                               gone(다시 읽으면 둘째 팀이 사라짐), changed(신청·동의하면 약속이 바뀌어 있음), unsure(보냈는데 답이 끊김), short(겹치는 시간이 짧음),
//                                               slow(느림), nophoto(사진을 거둠), nomore(다음 묶음이 실패)
struct ServerScreenCheck: View {
    enum Place: String, Hashable, CaseIterable {
        case home, restricted, team, create, respond, waiting, batch, condition, safety, blocked
        case plans, plan, editor, discovery, applications, inbox
        case pay, meeting, done, cancelled, questions, chat, attendance, verdict, report
        case interest, friends, groups, vote, group, reunions, propose, reunion

        /// 제 안에 이동 막대를 가진 화면은 목록 위로 넘어가지 않고 통째로 띄운다.
        var isWhole: Bool { self == .home || self == .restricted }
    }

    private struct Kit {
        let store: FormationHomeStore, safety: RestrictedSafetyStore, plan: PlanSummary
        var group: MeetingGroup?, proposal: UUID?
    }
    @State private var kit: Kit?
    @State private var path: [Place] = []
    @State private var trouble = ""
    private static var asked: Place? { Place(rawValue: UserDefaults.standard.string(forKey: "servercheck") ?? "") }

    var body: some View {
        Group {
            if let kit { if let whole = Self.asked, whole.isWhole { page(whole, kit) } else { list(kit) } } else if trouble.isEmpty { ProgressView() } else { Text(trouble).padding() }
        }
        .task { if kit == nil { await prepare() } }
    }

    private func prepare() async {
        let name = "reel.servercheck", defaults = UserDefaults(suiteName: name) ?? .standard
        defaults.removePersistentDomain(forName: name)
        let server = FakeServer()
        guard let environment = try? FoundationAPIEnvironment(baseURL: URL(string: "http://127.0.0.1:55321")!, publicKey: "check") else { return }
        let api = FormationAPI(client: FoundationAPIClient(environment: environment, transport: { try await server.answer($0) }), tokenProvider: { "synthetic-token" })
        let group = DemoGroupService(), friends = DemoRelationshipService()
        let isRestricted = Self.asked == .restricted || Self.asked == .blocked
        let store = FormationHomeStore(api: api, accountId: FakeServer.me, defaults: defaults, access: isRestricted ? .restrictedExisting : .normal, relationship: friends, group: group)
        // 약속은 먼저 읽어 둔다: 약속에서 여는 화면(둘러보기·고치기)에 넘긴다.
        await store.planFlow.refreshPlans(teamId: FakeServer.team)
        guard let plan = store.planFlow.planList(teamId: FakeServer.team).value?.plans.first else {
            trouble = "가짜 서버의 약속을 읽지 못했어요: \(String(describing: store.planFlow.planList(teamId: FakeServer.team).failure))"
            return
        }
        var made = Kit(store: store, safety: RestrictedSafetyStore(api: api, accountId: FakeServer.me, defaults: defaults), plan: plan)
        await server.start()
        // 호감은 서로 보낸 사이까지, 그룹은 유지하기로 한 뒤 다시 만나기를 제안한 데까지 미리 진행해 둔다(투표 화면만 처음 상태 그대로).
        if Self.asked == .friends || Self.asked == .interest {
            _ = try? await friends.sendInterest(applicationId: FakeServer.doneApplication, recipientSlot: "a", idempotencyKey: UUID())
            if Self.asked == .friends {
                _ = try? await friends.requestAfter(applicationId: FakeServer.doneApplication, recipientSlot: "a", idempotencyKey: UUID())
            }
        }
        if let first = try? await group.groups().first {
            made.group = first
            if [.group, .groups, .reunions, .propose, .reunion].contains(Self.asked) {
                made.group = try? await group.voteRetention(groupId: first.id, meetingId: first.originMeetingId ?? DemoGroupService.meetingId, decision: .retain, idempotencyKey: UUID())
                let evening = Calendar.current.startOfDay(for: .now + 9 * 86400) + 18 * 3600
                made.proposal = try? await group.proposeReunion(groupId: first.id, input: ReunionInput(startsAt: evening, endsAt: evening + 3 * 3600, regionCode: "성동구", anywhere: false, activityCodes: ["meal", "coffee"], waiverRequested: true), idempotencyKey: UUID()).id
            }
        }
        kit = made
        if let place = Self.asked, !place.isWhole { path = [place] }
    }

    private func list(_ kit: Kit) -> some View {
        NavigationStack(path: $path) {
            List(Place.allCases, id: \.self) { place in NavigationLink(place.rawValue, value: place) }
                .navigationTitle("서버용 화면 확인")
                .navigationDestination(for: Place.self) { page($0, kit) }
        }
    }

    @ViewBuilder
    private func page(_ place: Place, _ kit: Kit) -> some View {
        let store = kit.store, team = kit.plan.teamId
        switch place {
        case .home, .restricted:
            ServerHomeView(store: store, profile: FakeServer.profile, capability: nil, myPhoto: nil, onEditProfile: {}, onToggleDisclosure: { _ in }, onSignOut: {}, onWithdraw: {},
                           safetyStore: place == .restricted ? kit.safety : nil)
        case .team: ServerTeamDetailView(store: store, teamId: team, myPhoto: nil)
        case .create: ServerInviteCreateView(store: store)
        case .respond: ServerInviteRespondView(store: store, token: String(repeating: "a", count: 64))
        case .waiting: Waiting(store: store)
        case .batch: ServerBatchView(store: store, batchId: FakeServer.batch).task { await store.refresh() }
        case .condition: ServerConditionView(store: store, teamId: team, partnerNickname: "재민")
        case .safety: ServerSafetyListsView(store: store)
        case .blocked: RestrictedSafetyView(store: kit.safety, accountState: "restricted", onWithdraw: {}, onSignOut: {})
        case .plans: ServerPlanListView(store: store, teamId: team)
        case .plan: ServerPlanDetailView(store: store, teamId: team, planId: kit.plan.id)
        case .editor: ServerPlanEditorView(store: store, teamId: team, plan: kit.plan, genderOptions: store.planFlow.planList(teamId: team).value?.genderOptions ?? [], suggestions: store.planFlow.planList(teamId: team).value?.activitySuggestions ?? [])
        case .discovery: ServerDiscoveryView(store: store, basisPlan: kit.plan)
        case .applications: ServerApplicationListView(store: store, teamId: team)
        case .inbox: ServerApplicationInboxView(store: store, applicationId: FakeServer.firstApplication)
        case .pay: ServerMeetingView(store: store, teamId: team, applicationId: FakeServer.payApplication)
        case .meeting: ServerMeetingView(store: store, teamId: team, applicationId: FakeServer.setApplication)
        case .done: ServerMeetingView(store: store, teamId: team, applicationId: FakeServer.doneApplication)
        case .cancelled: ServerMeetingView(store: store, teamId: team, applicationId: FakeServer.offApplication)
        case .questions: ServerQuestionListView(store: store, applicationId: FakeServer.setApplication)
        case .chat: ServerChatView(store: store, applicationId: FakeServer.setApplication)
        case .attendance: ServerAttendanceView(store: store, applicationId: FakeServer.setApplication)
        case .verdict: ServerAttendanceView(store: store, applicationId: FakeServer.doneApplication)
        case .report: MeetingReportView(store: store, applicationId: FakeServer.setApplication, context: .meeting, contextRefId: nil)
        case .interest: RelationshipInterestEntryView(home: store, applicationId: FakeServer.doneApplication)
        case .friends: FriendshipListEntryView(home: store)
        case .groups: ServerGroupListView(flow: store.groupFlow, home: store)
        case .vote, .group: if let group = kit.group { ServerGroupDetailView(flow: store.groupFlow, groupId: group.id, home: store) }
        case .reunions: if let group = kit.group { ServerReunionListView(flow: store.groupFlow, group: group, home: store) }
        case .propose: if let group = kit.group { ServerReunionProposeView(flow: store.groupFlow, groupId: group.id) }
        case .reunion: if let proposal = kit.proposal { ServerReunionDetailView(flow: store.groupFlow, proposalId: proposal, home: store) }
        }
    }

    /// 내가 수락하고 상대의 고르기를 기다리는 화면은 서버의 목록을 먼저 읽어야 열 수 있다.
    private struct Waiting: View {
        let store: FormationHomeStore
        var body: some View {
            Group {
                if let one = store.flow.waitingAcceptances.first { ServerWaitingView(store: store, acceptance: one) } else { ProgressView() }
            }
            .task { await store.flow.refreshWaiting() }
        }
    }
}

private actor FakeServer {
    static let me = id(1), team = id(2), plan = id(3), mate = id(4), batch = id(20), firstApplication = id(100)
    /// 결제할 차례 · 확정된 만남(지금 만나는 중) · 끝난 만남 · 취소된 만남
    static let payApplication = id(104), setApplication = id(105), doneApplication = id(108), offApplication = id(107)
    static let profile = FoundationProfile(nickname: "하늘", intro: "주말마다 새로운 동네를 걸어요", region: "성동구", age: nil, gender: nil, verifiedAge: 25, verifiedGender: "female",
                                           candidatePhotoDisclosure: true, revision: 1, interestIds: ["walk", "coffee"], photoId: nil, pendingPhotoId: nil)
    private static func id(_ n: Int) -> UUID { UUID(uuidString: "10000000-0000-4000-8000-" + String(format: "%012d", n))! }

    private struct Person { let name: String; let age: Int; let gender: String; let likes: [String]; let face: Int; var isAI = false; var extra = 0; var extraIsAI = false }
    private struct Team { let id: Int; let people: [Person]; let does: [String]; let place: String?; var start = 0.0; var length = 2.0; let intro: String?; var edits = 0 }
    private struct Request { let id: Int; let team: Int; let isMine: Bool; var status: String; var me = false; var mate = false; var theirs = false; var made = Date.now }

    private let fail = UserDefaults.standard.string(forKey: "serverfail") ?? ""
    private let isEmpty = UserDefaults.standard.bool(forKey: "serverempty")
    private var isStarted = false
    private var calls = 0
    private var asks: [String: Int] = [:]
    private var teams: [Team] = [
        Team(id: 11, people: [Person(name: "지우", age: 24, gender: "female", likes: ["coffee", "walk", "popup"], face: 0, extra: 2, extraIsAI: true), Person(name: "서연", age: 25, gender: "female", likes: ["food", "hangang"], face: 1, extra: 1)], does: ["meal", "coffee"], place: "마포구", intro: "맛집 찾아다니는 두 사람이에요"),
        Team(id: 12, people: [Person(name: "하은", age: 23, gender: "female", likes: ["run", "yoga"], face: 2), Person(name: "도윤", age: 26, gender: "male", likes: ["hiking", "beer"], face: 3)], does: ["meal", "drinks"], place: "마포구", start: 0.5, length: 1.5, intro: nil),
        Team(id: 13, people: [Person(name: "유나", age: 27, gender: "female", likes: ["travel", "wine"], face: 4, isAI: true), Person(name: "수빈", age: 26, gender: "female", likes: [], face: 5)], does: ["meal"], place: "마포구", intro: "조용한 밥집을 좋아해요"),
        Team(id: 14, people: [Person(name: "가온누리별빛", age: 29, gender: "male", likes: ["bowling"], face: 6), Person(name: "크리스티나", age: 28, gender: "female", likes: ["dance", "festival"], face: 7)], does: ["coffee", "meal", "drinks"], place: "마포구", intro: "처음 만나도 금방 친해지는 편이에요. 맛있는 것 먹으면서 이야기해요"),
        Team(id: 15, people: [Person(name: "민서", age: 22, gender: "female", likes: ["camping"], face: 1), Person(name: "예린", age: 22, gender: "female", likes: ["market"], face: 2)], does: ["drinks"], place: "마포구", intro: nil),
        Team(id: 16, people: [Person(name: "시우", age: 25, gender: "male", likes: ["gym"], face: 3), Person(name: "준영", age: 25, gender: "male", likes: ["soccer"], face: 6)], does: ["meal"], place: "마포구", intro: nil)
    ]
    private var requests: [Request] = []

    func start() {
        isStarted = true
        let only = UserDefaults.standard.string(forKey: "serverapps"), now = Date.now
        guard only != "none" else { return }
        if let status = ["mine": "consenting", "agreed": "consent_complete", "pay": "payment_pending", "released": "payment_pending"][only ?? ""] {
            requests = [Request(id: 110, team: 13, isMine: false, status: status, me: true, mate: only != "mine", theirs: only != "mine", made: now - 3600)]
            return
        }
        requests = [
            Request(id: 100, team: 12, isMine: false, status: "consenting", mate: true, theirs: true, made: now - 3600),
            Request(id: 101, team: 13, isMine: false, status: "applied", theirs: true, made: now - 7200),
            Request(id: 102, team: 14, isMine: true, status: "applied", mate: true, made: now - 9000),
            Request(id: 103, team: 15, isMine: false, status: "reconsent_required", made: now - 10000),
            Request(id: 104, team: 16, isMine: true, status: "payment_pending", me: true, mate: true, theirs: true, made: now - 20000),
            Request(id: 105, team: 11, isMine: true, status: "confirmed", me: true, mate: true, theirs: true, made: now - 90000),
            Request(id: 106, team: 12, isMine: true, status: "declined", me: true, made: now - 2 * 86400),
            Request(id: 107, team: 13, isMine: false, status: "cancelled", me: true, mate: true, theirs: true, made: now - 9 * 86400),
            Request(id: 108, team: 14, isMine: true, status: "completed", me: true, mate: true, theirs: true, made: now - 20 * 86400)
        ]
    }

    // MARK: 답하기

    private struct Refusal: Error { let status: Int; let code: String }

    func answer(_ request: URLRequest) async throws -> (Data, URLResponse) {
        let url = request.url!, name = url.lastPathComponent
        let body = (request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]) ?? [:]
        func reply(_ status: Int, _ data: Data, _ fields: [String: String] = [:]) -> (Data, URLResponse) { (data, HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: fields)!) }
        try await Task.sleep(for: .seconds(fail == "slow" ? 1.5 : 0.18))
        if isStarted, fail == "offline" { calls += 1; if calls <= 2 { throw URLError(.notConnectedToInternet) } }
        if name == "profile-photo" {
            guard let ref = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "photoId" })?.value.flatMap({ Int($0.suffix(4)) }), fail != "nophoto" else { return reply(404, Data()) }
            if fail == "slow" { try await Task.sleep(for: .seconds(3)) }
            let data = await MainActor.run { DemoFace.image(ref % 14).jpegData(compressionQuality: 0.85) ?? Data() }
            return reply(200, data, ["Content-Type": "image/png", "x-photo-kind": "REAL"])
        }
        do {
            let (value, isCut) = try handle(name, body)
            if isCut { throw URLError(.networkConnectionLost) }
            return reply(200, try JSONSerialization.data(withJSONObject: ["data": value]))
        } catch let refusal as Refusal {
            return reply(refusal.status, try JSONSerialization.data(withJSONObject: ["code": "PT\(refusal.status)", "message": refusal.code]))
        }
    }

    /// 한 번만 끊긴다: 서버에서는 처리됐는데 앱은 답을 받지 못한 경우를 만든다.
    private func cutsOnce(_ name: String) -> Bool { asks[name, default: 0] += 1; return fail == "unsure" && asks[name] == 1 }

    private func handle(_ name: String, _ body: [String: Any]) throws -> (Any, Bool) {
        let gone = Refusal(status: 404, code: "RESOURCE_NOT_FOUND")
        switch name {
        case "my_teams":
            let mates: [(Int, String, Int)] = [(2, "재민", 9), (6, "소담", 4)]
            let rows = mates.map { id, name, face in
                ["teamId": Self.id(id).uuidString, "state": "active", "stage": "ready", "revision": 1, "createdAt": Self.text(.now - 86400), "partnerUserRef": Self.id(id == 2 ? 4 : 7).uuidString,
                 "partnerSummary": summary(name, face)] as [String: Any]
            }
            return (["teams": isEmpty ? [] : rows, "activeCount": isEmpty ? 0 : 2, "limit": 4, "waitingChoiceCount": isEmpty ? 0 : 1, "waitingSelectionCount": isEmpty ? 0 : 1], false)
        case "team_detail":
            return (["team": ["teamId": Self.team.uuidString, "state": "active", "revision": 1, "createdAt": Self.text(.now - 86400),
                              "members": [["userRef": Self.me.uuidString, "isMe": true, "role": "inviter", "profileSummary": summary("하늘", 1)],
                                          ["userRef": Self.mate.uuidString, "isMe": false, "role": "accepter", "profileSummary": summary("재민", 9)]],
                              "partnerProfileSummary": summary("재민", 9),
                              "teamProfile": ["name": "성수 산책단", "intro": "걷다가 맛집 들르는 팀이에요", "revision": 1, "updatedBy": Self.me.uuidString, "updatedAt": Self.text(.now - 3600)],
                              "teamCondition": ["state": "awaiting_peer", "version": 1, "conditionVersionId": Self.id(8).uuidString, "authorRef": Self.mate.uuidString, "peerDecision": "approved"]]], false)
        case "team_condition_get": return (["teamId": Self.team.uuidString, "draft": condition], false)
        case "invite_batches":
            let one: [String: Any] = ["inviteBatchId": Self.batch.uuidString, "kind": "phone", "state": "open", "revision": 1, "acceptancesCount": 1, "waitingAcceptancesCount": 1,
                                      "expiresAt": Self.text(.now + 5 * 86400), "createdAt": Self.text(.now - 86400),
                                      "invitations": [invitation(21, "accepted"), invitation(22, "open"), invitation(23, "declined")]]
            return (["batches": isEmpty ? [] : [one]], false)
        case "invite_acceptances":
            return (["acceptances": [["acceptanceId": Self.id(24).uuidString, "inviteBatchId": Self.batch.uuidString, "invitationId": Self.id(21).uuidString, "state": "waiting", "revision": 1,
                                      "respondedAt": Self.text(.now - 3600), "waitExpiresAt": Self.text(.now + 2 * 86400), "inviterProfileSummary": summary("하늘", 1),
                                      "accepterProfileSummary": summary("지우", 0), "counterpartyProfileSummary": summary("지우", 0)]]], false)
        case "invite_my_waiting", "invite_wait_status":
            return (["acceptances": isEmpty ? [] : [["acceptanceId": Self.id(25).uuidString, "inviteBatchId": Self.id(26).uuidString, "state": "waiting", "respondedAt": Self.text(.now - 7200),
                                                     "waitExpiresAt": Self.text(.now + 86400), "counterpartyProfileSummary": summary("소담", 4)]]], false)
        case "invite_preview":
            return (["inviterNickname": "지우", "state": "valid", "isTeamFormationInvite": true, "expiresAt": Self.text(.now + 5 * 86400)], false)
        case "safety_blocks_reports":
            return (["blocks": isEmpty ? [] : [["targetUserRef": Self.id(30).uuidString, "nickname": "별빛", "blockedAt": Self.text(.now - 3 * 86400)]],
                     "reports": isEmpty ? [] : [["reportId": Self.id(31).uuidString, "state": "under_review", "createdAt": Self.text(.now - 2 * 86400)]]], false)
        case "safety_team_targets":
            return (["teams": isEmpty ? [] : [["teamId": Self.team.uuidString, "partnerUserRef": Self.mate.uuidString, "partnerNickname": "재민"]]], false)
        case "formation_inbox_list": return (["events": isEmpty ? [] : events], false)
        case "formation_inbox_mark_read": return (["read": true], false)
        case "meeting_status", "payment_status", "meeting_question_list", "meeting_chat_list", "meeting_attendance_status":
            guard let index = index(body["p_application_id"]) else { throw gone }
            return (meeting(name, requests[index]), false)
        case "plan_list_mine": return (["plans": [plan]], false)
        case "plan_get": return (plan, false)
        case "discovery_list":
            asks[name, default: 0] += 1
            if fail == "denied" { throw gone }
            if fail == "notready" {
                return (["cards": [], "eligibility": ["eligible": false, "myReasons": ["PHOTO_DISCLOSURE_OFF"], "teammateEligible": false, "basisReasons": []]], false)
            }
            let filter = body["p_filter"] as? [String: Any], codes = filter?["activityCodes"] as? [String] ?? [], cursor = body["p_cursor"] as? String
            var found = fail == "empty" ? [] : teams.filter { codes.isEmpty || !Set($0.does).isDisjoint(with: codes) }
            if fail == "gone", asks[name]! > 1 { found.removeAll { $0.id == 12 } }
            if cursor != nil, fail == "nomore", asks["more", default: 0] < 2 { asks["more", default: 0] += 1; throw URLError(.timedOut) }
            let half = cursor == nil ? Array(found.prefix(4)) : Array(found.dropFirst(4))
            var page: [String: Any] = ["cards": half.map(card), "eligibility": ["eligible": true, "myReasons": [], "teammateEligible": true, "basisReasons": []]]
            if cursor == nil, found.count > 4 { page["nextCursor"] = "next" }
            return (page, false)
        case "application_list_mine":
            let isMine = body["p_direction"] as? String == "outgoing"
            return (["applications": requests.filter { $0.isMine == isMine }.map(application)], false)
        case "application_get":
            guard let index = index(body["p_application_id"]) else { throw gone }
            // 신청하고 5초가 지나면 우리 팀원이, 10초가 지나면 상대 팀이 동의한다.
            if requests[index].id >= 200, requests[index].status == "applied" {
                let age = Date.now.timeIntervalSince(requests[index].made)
                requests[index].mate = age > 5
                requests[index].theirs = age > 10
                settle(index)
            } else if requests[index].status == "consent_complete", requests[index].id != 110 { requests[index].status = "payment_pending" }
            return (application(requests[index]), false)
        case "application_create":
            guard let place = teams.firstIndex(where: { Self.id($0.id).uuidString.lowercased() == (body["p_opponent_plan_id"] as? String)?.lowercased() }) else { throw gone }
            if fail == "gone", teams[place].id == 12 { throw gone }
            if fail == "changed", teams[place].edits == 0 { teams[place].edits = 1; throw Refusal(status: 409, code: "VERSION_CONFLICT") }
            let isCut = cutsOnce(name)
            if let old = requests.first(where: { $0.team == teams[place].id && $0.isMine && $0.id >= 200 }) { return (application(old), false) }
            requests.append(Request(id: 200 + requests.count, team: teams[place].id, isMine: true, status: "applied", me: true))
            return (application(requests[requests.count - 1]), isCut)
        case "application_consent_decide", "application_withdraw":
            guard let index = index(body["p_application_id"]) else { throw gone }
            let agrees = body["p_decision"] as? String == "consent"
            if agrees, requests[index].status == "reconsent_required" { throw Refusal(status: 409, code: "INVALID_STATE") }
            if agrees, fail == "changed", let place = teams.firstIndex(where: { $0.id == requests[index].team }), teams[place].edits == 0 { teams[place].edits = 1; throw Refusal(status: 409, code: "VERSION_CONFLICT") }
            let isCut = cutsOnce(name)
            if name == "application_withdraw" { requests[index].status = "withdrawn" } else if agrees { requests[index].me = true; settle(index) } else { requests[index].status = "declined" }
            return (application(requests[index]), isCut)
        default: throw gone
        }
    }

    private func index(_ value: Any?) -> Int? { (value as? String).flatMap { text in requests.firstIndex { Self.id($0.id).uuidString.lowercased() == text.lowercased() } } }

    private func settle(_ index: Int) {
        let one = requests[index]
        requests[index].status = one.me && one.mate && one.theirs ? "consent_complete" : one.me || one.mate ? "consenting" : one.status
    }

    // MARK: 모양

    private static func text(_ date: Date) -> String { ISO8601DateFormatter().string(from: date) }
    /// 약속은 나흘 뒤 저녁 7시부터 9시 반까지
    private var evening: Date { Calendar.current.startOfDay(for: .now + 4 * 86400) + 19 * 3600 }

    private var plan: [String: Any] {
        ["planId": Self.plan.uuidString, "teamId": Self.team.uuidString, "status": "published", "publicationState": "published", "revision": 1, "publishRequestedBy": Self.me.uuidString,
         "version": ["versionId": Self.id(5).uuidString, "versionNo": 1, "activityCodes": ["meal", "coffee", "drinks"], "startsAt": Self.text(evening), "endsAt": Self.text(evening + 2.5 * 3600), "regionCode": "마포구", "anywhere": false, "digest": "mine"],
         "approvals": [["accountId": Self.me.uuidString, "approved": true, "isMe": true], ["accountId": Self.id(4).uuidString, "approved": true, "isMe": false]], "publishedAt": Self.text(.now - 3600)]
    }

    private func terms(_ team: Team) -> [String: Any] {
        let from = evening + (team.start + Double(team.edits)) * 3600
        var one: [String: Any] = ["meetingStartsAt": Self.text(from), "meetingEndsAt": Self.text(from + (fail == "short" ? 0.5 : team.length) * 3600), "activityCodes": team.does.filter(["meal", "coffee", "drinks"].contains), "termsDigest": "digest-\(team.id)-\(team.edits)"]
        one["regionCode"] = team.place
        return one
    }

    private func photos(_ person: Person, _ team: Team, _ slot: Int) -> [[String: Any]] {
        (0...person.extra).map { index in
            ["photoId": Self.id(team.id * 1000 + slot * 100 + index * 10 + (person.face + index * 3) % 8).uuidString, "photoKind": person.isAI && index == 0 || person.extraIsAI && index == person.extra ? "AI_GENERATED" : "REAL", "sortOrder": index]
        }
    }

    private func people(_ team: Team, hasLikes: Bool) -> [[String: Any]] {
        team.people.enumerated().map { slot, person in
            var one: [String: Any] = ["nickname": person.name, "verifiedAge": person.age, "verifiedGender": person.gender, "photos": photos(person, team, slot)]
            if hasLikes { one["interestIds"] = person.likes } else { one["slot"] = "slot\(slot)" }
            return one
        }
    }

    private func card(_ team: Team) -> [String: Any] {
        var one: [String: Any] = ["planId": Self.id(team.id).uuidString, "planVersionId": Self.id(team.id + 50).uuidString, "teamId": Self.id(team.id + 70).uuidString, "activityCodes": team.does,
                                  "startsAt": Self.text(evening), "endsAt": Self.text(evening + 3 * 3600), "anywhere": false, "members": people(team, hasLikes: true), "termsPreview": terms(team)]
        one["regionCode"] = team.place
        one["teamIntro"] = team.intro
        return one
    }

    private func summary(_ name: String, _ face: Int) -> [String: Any] {
        ["nickname": name, "photoRef": Self.id(90_000 + face).uuidString, "age": 25, "gender": "female", "intro": "주말마다 새로운 동네를 걸어요", "region": "성동구", "interestIds": ["walk", "coffee"]]
    }

    private func invitation(_ id: Int, _ state: String) -> [String: Any] {
        ["inviteBatchId": Self.batch.uuidString, "invitationId": Self.id(id).uuidString, "kind": "phone", "revision": 1, "state": state, "expiresAt": Self.text(.now + 5 * 86400),
         "dispatchState": "sent", "dispatchAttempt": 1, "createdAt": Self.text(.now - 86400)]
    }

    private var condition: [String: Any] {
        let days = (2...4).map { day in
            let parts = Calendar.current.dateComponents([.year, .month, .day], from: .now + Double(day) * 86400)
            return ["date": String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!), "hourSlots": [18, 19, 20]] as [String: Any]
        }
        return ["state": "awaiting_peer", "version": 1, "conditionVersionId": Self.id(8).uuidString, "authorRef": Self.mate.uuidString, "peerDecision": "approved",
                "schedule": ["timezone": "Asia/Seoul", "days": days], "activities": ["성수에서 저녁", "카페"], "regionCode": "성동구", "anywhere": false, "createdAt": Self.text(.now - 3600)]
    }

    private var events: [[String: Any]] {
        let rows: [(String, String, UUID, Double, Bool)] = [
            ("payment.needed", "payment", Self.payApplication, 600, false), ("application.received", "application", Self.firstApplication, 3600, false),
            ("question.received", "question", Self.setApplication, 7200, false), ("meeting.confirmed", "meeting", Self.setApplication, 86400, true),
            ("formation.team.condition_saved", "team", Self.team, 90000, true), ("refund.completed", "settlement", Self.offApplication, 2 * 86400, true)
        ]
        return rows.enumerated().map { index, row in
            var one: [String: Any] = ["eventId": Self.id(60 + index).uuidString, "eventType": row.0, "destinationKind": row.1, "destinationId": row.2.uuidString, "createdAt": Self.text(.now - row.3)]
            if row.4 { one["readAt"] = Self.text(.now - row.3 / 2) }
            return one
        }
    }

    /// 결제와 만남. 104는 내가 결제할 차례, 105는 확정돼 지금 만나는 중, 108은 끝난 만남, 107은 취소된 만남이다.
    private func meeting(_ name: String, _ one: Request) -> [String: Any] {
        let isDone = one.id == 108, isOff = one.id == 107, isPaying = one.id == 104
        let from = isDone ? Date.now - 86400 : isPaying || isOff ? evening : .now - 600, until = from + 3 * 3600
        let people = teams.first { $0.id == one.team }!.people.map(\.name)
        let refs = ["me", "teammate", "opponent_a", "opponent_b"], names = ["하늘", "재민", people[0], people[1]]
        let anchor = Self.id(one.id).uuidString
        switch name {
        case "payment_status":
            var made: [String: Any] = ["applicationId": anchor, "applicationStatus": one.status, "reservationState": isPaying ? "tentative" : isOff ? "released" : "confirmed", "amountKrw": 10_000, "currency": "KRW",
                                       "paidCount": isPaying ? 2 : 4, "totalCount": 4, "paymentDeadline": Self.text(.now + 2400), "meetingStartsAt": Self.text(from), "meetingEndsAt": Self.text(until)]
            made["myObligation"] = ["obligationId": Self.id(40).uuidString, "status": isPaying ? "due" : isOff ? "refund_pending" : isDone ? "refunded" : "paid"]
            if !isPaying { made["confirmedAt"] = Self.text(from - 3 * 86400); made["fullRefundUntil"] = Self.text(from - 6 * 3600) }
            return made
        case "meeting_question_list":
            return ["quotaUsed": 1, "quotaLimit": 3, "questions": [
                ["questionId": Self.id(41).uuidString, "askerRef": "opponent_a", "recipientRef": "me", "body": "쉬는 날에는 주로 뭐 하세요?", "status": "sent", "createdAt": Self.text(.now - 3600)],
                ["questionId": Self.id(42).uuidString, "askerRef": "me", "recipientRef": "opponent_b", "body": "제일 좋아하는 카페가 어디예요?", "status": "answered", "createdAt": Self.text(.now - 7200),
                 "answer": ["answerId": Self.id(43).uuidString, "answerKind": "text", "body": "연남동에 있는 작은 곳인데, 만나면 알려 드릴게요", "status": "sent", "createdAt": Self.text(.now - 5000)]]]]
        case "meeting_chat_list":
            let lines = [("opponent_a", "안녕하세요! 곧 봬요"), ("teammate", "저희 지금 가고 있어요"), ("me", "합정역 5번 출구에서 만나요"), ("opponent_b", "네 거기로 갈게요")]
            return ["chatState": isDone ? "read_only" : "open", "messages": lines.enumerated().map { index, line in
                ["messageId": Self.id(50 + index).uuidString, "senderRef": line.0, "body": line.1, "status": "sent", "createdAt": Self.text(.now - 1200 + Double(index) * 180)] as [String: Any]
            }]
        case "meeting_attendance_status":
            var made: [String: Any] = ["applicationId": anchor, "meetingStatus": isDone ? "completed" : "confirmed", "checkinOpensAt": Self.text(from - 1800), "checkinClosesAt": Self.text(from + 1800),
                                       "participants": refs.map { ref in
                                           var row: [String: Any] = ["ref": ref]
                                           if isDone { row["adjudication"] = ["status": ref == "me" ? "absent_fault" : "attended", "provisional": true, "version": 1] }
                                           if isDone, ref != "me" || !isDone { row["attendedAt"] = Self.text(from) }
                                           return row
                                       }]
            if isDone {
                made["settlement"] = ["status": "held_external_review", "reasonCode": "attendance_adjudication", "disputeDeadlineAt": Self.text(.now + 86400), "reviewDeadlineAt": Self.text(.now + 6 * 86400),
                                      "victimDistribution": "equal_split_victim_team", "faultRef": "me", "myObligationStatus": "held"]
            }
            return made
        default:
            var made: [String: Any] = ["applicationId": anchor, "status": isDone ? "completed" : isOff ? "cancelled" : "confirmed", "startsAt": Self.text(from), "endsAt": Self.text(until),
                                       "chatOpensAt": Self.text(from - 6 * 3600), "chatClosesAt": Self.text(until), "chatState": isDone ? "read_only" : isOff ? "cancelled" : "open", "revision": 1,
                                       "participants": zip(refs, names).map { ["ref": $0, "nickname": $1] }]
            if !isPaying, !isOff { made["venue"] = ["venueId": Self.id(44).uuidString, "version": 1, "label": "합정역 5번 출구", "latitude": 37.5496, "longitude": 126.9139] }
            return made
        }
    }

    /// 끝난 신청은 상대가 누구였는지, 무슨 조건이었는지 주지 않는다.
    private func application(_ one: Request) -> [String: Any] {
        let team = teams.first { $0.id == one.team }!, isOver = ["declined", "withdrawn", "cancelled"].contains(one.status)
        func decision(_ isOn: Bool) -> Any { isOn ? "consent" : NSNull() }
        var made: [String: Any] = ["applicationId": Self.id(one.id).uuidString, "direction": one.isMine ? "outgoing" : "incoming", "status": one.status,
                                   "projectionStatus": isOver ? "ended" : one.status == "payment_pending" ? "payment_pending" : "consent_in_progress", "myPlanId": Self.plan.uuidString,
                                   "myTeamConsent": isOver ? [] : [["accountId": Self.me.uuidString, "isMe": true, "decision": decision(one.me)], ["accountId": Self.id(4).uuidString, "isMe": false, "decision": decision(one.mate)]],
                                   "opponentMembers": isOver ? [] : people(team, hasLikes: false), "opponentConsent": one.theirs ? "complete" : "in_progress", "revision": 1, "createdAt": Self.text(one.made)]
        guard !isOver else { return made }
        made["opponentPlanId"] = Self.id(team.id).uuidString
        made["terms"] = terms(team)
        made["consentDeadline"] = Self.text(one.made + 86400)
        if ["payment_pending", "confirmed"].contains(one.status) {
            made["reservation"] = ["state": UserDefaults.standard.string(forKey: "serverapps") == "released" ? "released" : one.status == "confirmed" ? "confirmed" : "tentative", "acquiredAt": Self.text(.now), "paymentDeadline": Self.text(.now + 2400)]
        }
        return made
    }
}
#endif
