#if DEBUG
import SwiftUI

// 확인용(개발용 빌드에만 들어간다): 서버 없이 서버용 둘러보기·신청 화면을 눌러 본다. 화면과 저장 도구는 실제 것을 그대로 쓰고, 통신만 앱 안의 가짜 서버가 대신 답한다.
//   -servercheck discovery|applications|inbox   어느 화면부터 볼지
//   -serverapps none                            신청이 하나도 없는 팀
//   -serverfail 이름                            무엇이 잘못되는지: offline(처음 두 번은 연결 실패), denied(약속이 사라짐), empty(맞는 팀 없음), notready(자격 부족),
//                                               gone(다시 읽으면 둘째 팀이 사라짐), changed(신청·동의하면 약속이 바뀌어 있음), unsure(보냈는데 답이 끊김), short(겹치는 시간이 짧음),
//                                               slow(느림), nophoto(사진을 거둠), nomore(다음 묶음이 실패)
struct ServerScreenCheck: View {
    private enum Place: String, Hashable { case discovery, applications, inbox }
    @State private var store: FormationHomeStore?
    @State private var plan: PlanSummary?
    @State private var path: [Place] = []
    @State private var trouble = ""

    var body: some View {
        Group {
            if let store, let plan { screens(store, plan) } else if trouble.isEmpty { ProgressView() } else { Text(trouble).padding() }
        }
        .task {
            guard store == nil else { return }
            let name = "reel.servercheck", defaults = UserDefaults(suiteName: name) ?? .standard
            defaults.removePersistentDomain(forName: name)
            let server = FakeServer()
            guard let environment = try? FoundationAPIEnvironment(baseURL: URL(string: "http://127.0.0.1:55321")!, publicKey: "check") else { return }
            let made = FormationHomeStore(api: FormationAPI(client: FoundationAPIClient(environment: environment, transport: { try await server.answer($0) }), tokenProvider: { "synthetic-token" }),
                                          accountId: FakeServer.me, defaults: defaults)
            await made.refresh()
            await made.planFlow.refreshPlans(teamId: FakeServer.team)
            plan = made.planFlow.planList(teamId: FakeServer.team).value?.plans.first
            if plan == nil { trouble = "가짜 서버의 약속을 읽지 못했어요: \(String(describing: made.planFlow.planList(teamId: FakeServer.team).failure)) \(String(describing: made.teams.failure))" }
            await server.start()
            store = made
            if let place = Place(rawValue: UserDefaults.standard.string(forKey: "servercheck") ?? "") { path = [place] }
        }
    }

    private func screens(_ store: FormationHomeStore, _ plan: PlanSummary) -> some View {
        NavigationStack(path: $path) {
            List {
                NavigationLink("둘러보기", value: Place.discovery)
                NavigationLink("신청 현황", value: Place.applications)
                NavigationLink("알림에서 신청으로", value: Place.inbox)
            }
            .navigationTitle("서버용 화면 확인")
            .navigationDestination(for: Place.self) { place in
                switch place {
                case .discovery: ServerDiscoveryView(store: store, basisPlan: plan)
                case .applications: ServerApplicationListView(store: store, teamId: plan.teamId)
                case .inbox: ServerApplicationInboxView(store: store, applicationId: FakeServer.firstApplication)
                }
            }
        }
    }
}

private actor FakeServer {
    static let me = id(1), team = id(2), plan = id(3), firstApplication = id(100)
    private static func id(_ n: Int) -> UUID { UUID(uuidString: "10000000-0000-4000-8000-" + String(format: "%012d", n))! }

    private struct Person { let name: String; let age: Int; let gender: String; let likes: [String]; let face: Int; var isAI = false; var extra = 0; var extraIsAI = false }
    private struct Team { let id: Int; let people: [Person]; let does: [String]; let place: String?; var start = 0.0; var length = 2.0; let intro: String?; var edits = 0 }
    private struct Request { let id: Int; let team: Int; let isMine: Bool; var status: String; var me = false; var mate = false; var theirs = false; var made = Date.now }

    private let fail = UserDefaults.standard.string(forKey: "serverfail") ?? ""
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
        guard UserDefaults.standard.string(forKey: "serverapps") != "none" else { return }
        let now = Date.now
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
            let data = await MainActor.run { DemoFace.image(ref % 10).pngData() ?? Data() }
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
            return (["teams": [["teamId": Self.team.uuidString, "state": "active", "stage": "ready", "revision": 1, "createdAt": Self.text(.now - 86400), "partnerUserRef": Self.id(4).uuidString,
                                "partnerSummary": ["nickname": "재민", "age": 25, "gender": "male"]]], "activeCount": 1, "limit": 4, "waitingChoiceCount": 0, "waitingSelectionCount": 0], false)
        case "invite_batches": return (["batches": []], false)
        case "formation_inbox_list": return (["events": []], false)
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
            } else if requests[index].status == "consent_complete" { requests[index].status = "payment_pending" }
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
            made["reservation"] = ["state": one.status == "confirmed" ? "confirmed" : "tentative", "acquiredAt": Self.text(.now), "paymentDeadline": Self.text(.now + 2400)]
        }
        return made
    }
}
#endif
