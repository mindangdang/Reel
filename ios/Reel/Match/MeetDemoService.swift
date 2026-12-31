#if DEBUG || REEL_DEMO
import AVFoundation
import SwiftUI

// 시연용 가짜 동작. 개발 빌드(DEBUG)와 시연 빌드(REEL_DEMO)에만 들어가고, 출시 빌드에는 이 파일의 코드가 없다.
// 약속을 올리면 잠시 뒤 팀원이 확인하고, 신청하면 팀원과 상대 팀이 차례로 동의하며, 방에서는 정해 둔 말이 하나씩 올라온다.

@MainActor
final class DemoMeetService: MeetService {
    /// 다음 요청 한 번을 이 실패로 끝낸다.
    var forced: OnboardingFailure?
    /// 기다리는 시간의 배수. 시험에서는 0에 가깝게 둔다.
    var pace = 1.0
    /// 열려 있는 방들. 팀이 여럿이면 방도 여럿이라, 약속과 사람을 방마다 따로 기억한다.
    private var rooms: [String: MeetRoom] = [:]
    private var sent = 0
    /// 우리 팀 id → 올려 둔 약속. 둘러보는 팀들의 약속은 이것과 겹치게 만든다.
    static var posted: [String: TeamPlan] = [:]
    /// 시연에서 한 번 실패시킨 일들(failOnce)
    private var didFail: Set<String> = []
    /// 방을 연 횟수
    private var opened = 0
    /// 우리 팀 id → 보내고 받은 신청들과, 그 신청들에 앞으로 일어날 일
    private var applications: [String: [TeamApplication]] = [:]
    private var steps: [String: [Step]] = [:]
    /// 신청이 들어오기로 정해 둔 팀
    private var expected: Set<String> = []
    /// 이미 이어지지 않은 팀들. 둘러보기에 다시 나오지 않는다.
    private var gone: Set<String> = []

    /// 신청에 앞으로 일어날 일 하나
    private struct Step {
        enum What { case arrive(TeamApplication), mate, theirs, refuse }
        let application: String
        let date: Date
        let what: What
    }
    /// `-matechange`로 팀원이 한 일을 이미 알린 팀
    private var changed: Set<String> = []
    /// 우리 팀 id → 팀원이 확인할 약속과 확인하는 때
    private var confirms: [String: (plan: TeamPlan, date: Date)] = [:]

    private func wait(_ seconds: Double) async throws {
        try await Task.sleep(for: .seconds(seconds * pace))
        if let forced {
            self.forced = nil
            throw forced
        }
    }

    /// 끝없이 기다린다(더 올 것이 없을 때). 화면을 떠나면 취소된다.
    private func never<T>() async throws -> T {
        try await Task.sleep(for: .seconds(86_400))
        throw OnboardingFailure.failed
    }

    /// 확인용 실행 인자. 시연 빌드(REEL_DEMO)에서는 읽지 않는다.
    /// 확인용 실행 인자의 값. 화면을 살펴보는 개발 빌드에서만 읽는다.
    static func word(_ name: String) -> String? {
        #if DEBUG
        return UserDefaults.standard.string(forKey: name)
        #else
        return nil
        #endif
    }
    private static func flag(_ name: String) -> Bool {
        #if DEBUG
        return UserDefaults.standard.bool(forKey: name)
        #else
        return false
        #endif
    }

    // MARK: 약속 올리기

    /// 시연: 올리고 6초 뒤에 팀원이 확인한다(nextTeamChange가 알린다). 날짜를 맡겼으면 8초 뒤에 첫 주말을 골라 확인한다. `-holdapproval YES`면 확인하지 않아서, 기다리는 화면을 오래 볼 수 있다.
    func postPlan(_ plan: TeamPlan, team: String) async throws {
        try await wait(1)
        try failOnce("plan")
        Self.posted[team] = plan
        guard plan.asksDay else {
            revise(team, to: plan)
            confirms[team] = Self.flag("holdapproval") ? nil : (plan, .now + 6 * pace)
            return
        }
        // 진행 중이던 신청은 날이 정해진 뒤에 다시 견준다.
        let days = plan.daysLeft.filter { !Calendar.current.isDateInToday($0) }
        let picked = days.first(where: Calendar.current.isDateInWeekend) ?? plan.daysLeft.first
        confirms[team] = Self.flag("holdapproval") ? nil : picked.map { (plan.on($0), .now + 8 * pace) }
    }

    func approvePlan(_ plan: TeamPlan, team: String) async throws {
        try await wait(0.8)
        try failOnce("approve")
        Self.posted[team] = plan
    }

    func closePlan(team: String) async throws {
        try await wait(0.7)
        try failOnce("close")
        confirms[team] = nil
        Self.posted[team] = nil
        applications[team] = nil
        steps[team] = nil
        expected.remove(team)
    }

    // MARK: 둘러보기와 신청

    /// 시연: 우리 약속과 겹치는 여섯 팀을 네 팀, 두 팀으로 나눠 준다. `-noexplore YES`면 하나도 없고, `-explorefail YES`면 처음 한 번 실패한다.
    func matchingTeams(team: String, activities: Set<MeetActivity>, next: String?) async throws -> MatchPage {
        try await wait(0.7)
        if Self.flag("explorefail"), didFail.insert("explore").inserted { throw OnboardingFailure.failed }
        guard !Self.flag("noexplore"), let mine = Self.posted[team] else { return MatchPage(teams: []) }
        let all = Self.openTeams(matching: mine).filter { other in
            guard !gone.contains(other.id), let plan = other.plan, mine.overlap(with: plan) != nil else { return false }
            return activities.isEmpty || !activities.isDisjoint(with: plan.activities.compactMap(\.broad))
        }
        let from = next.flatMap { Int($0) } ?? 0, to = min(from + 4, all.count)
        return MatchPage(teams: Array(all[min(from, to)..<to]), next: to < all.count ? String(to) : nil)
    }

    /// 시연: 신청하면 4초 뒤 팀원이, 9초 뒤 상대 팀이 동의한다. `-applyanswer no`면 상대 팀이 거절하고, `-applyanswer wait`면 아무도 답하지 않는다.
    /// `-failsend YES`면 첫 신청이 한 번 실패하고, `-termschanged YES`면 첫 신청 때 그 팀이 약속을 바꾼 것으로 본다.
    func apply(to other: String, team: String, terms: TeamPlan) async throws -> TeamApplication {
        try await wait(0.9)
        try failOnce("apply")
        if Self.flag("termschanged"), didFail.insert("terms").inserted {
            Self.shifted.insert(other)
            throw OnboardingFailure.changed
        }
        guard let mine = Self.posted[team], let match = Self.openTeams(matching: mine).first(where: { $0.id == other }) else { throw OnboardingFailure.taken }
        var list = applications[team] ?? []
        // 신청하는 사이 그 팀이 먼저 신청해 왔으면 하나로 합쳐진다. 신청한 나는 동의한 것이다.
        if let found = list.firstIndex(where: { $0.other.id == other && $0.state != .ended }) {
            return try await answer(list[found].id, team: team, agrees: true, terms: list[found].terms)
        }
        guard list.filter({ $0.direction == .sent && $0.state != .ended }).count < TeamApplication.limit else { throw OnboardingFailure.full }
        var made = Self.application(.sent, to: match, terms: terms, id: "sent-\(other)-\(sent)")
        sent += 1
        made.mine = true
        list.append(made)
        applications[team] = list
        switch Self.word("applyanswer") {
        case "wait": break
        case "no": plan([(4, .mate), (9, .refuse)], for: made.id, of: team)
        default: plan([(4, .mate), (9, .theirs)], for: made.id, of: team)
        }
        return made
    }

    func answer(_ application: String, team: String, agrees: Bool, terms: TeamPlan) async throws -> TeamApplication {
        try await wait(0.8)
        try failOnce("answer")
        guard let found = applications[team]?.firstIndex(where: { $0.id == application }), var one = applications[team]?[found] else { throw OnboardingFailure.failed }
        guard one.terms == terms else { throw OnboardingFailure.changed }
        if agrees {
            one.mine = true
            // 내가 동의한 뒤에 아직 답하지 않은 사람들이 차례로 동의한다.
            if Self.word("applyanswer") != "wait" {
                plan((one.mate ? [] : [(3, .mate)]) + (one.theirs ? [] : [(6, .theirs)]), for: one.id, of: team)
            }
        } else {
            one.state = .ended
            gone.insert(one.other.id)
            steps[team]?.removeAll { $0.application == one.id }
        }
        applications[team]?[found] = Self.settled(one)
        return applications[team]?[found] ?? one
    }

    /// 시연: 만든 숫자다. `-nopopular YES`면 아직 모르는 것으로 본다.
    func popularActivities() async throws -> [PopularActivity] {
        if Self.flag("nopopular") { throw OnboardingFailure.failed }
        return [("hangang", 3_240), ("photobooth", 2_910), ("chimaek", 2_670), ("escape", 2_180), ("boardgame", 1_950), ("mala", 1_720),
                ("karaoke", 1_490), ("bowling", 1_260), ("nightview", 980), ("exhibition", 870)].compactMap { id, teams in
            MeetActivity(play: id).map { PopularActivity(activity: $0, teams: teams) }
        }
    }

    func withdraw(_ application: String, team: String) async throws {
        try await wait(0.6)
        try failOnce("withdraw")
        applications[team]?.removeAll { $0.id == application }
        steps[team]?.removeAll { $0.application == application }
    }

    /// 시연: 약속이 공개되고 6초 뒤에 한 팀이 신청한다. `-applicants N`이면 N팀이 이어서 신청하고, `-applicants none`이면 아무도 신청하지 않는다.
    /// `-matechange applied`면 팀원이 먼저 신청한 것으로 본다(내 동의가 필요하다).
    func nextApplications(team: String, known: [TeamApplication]) async throws -> [TeamApplication] {
        expect(team)
        while true {
            advance(team)
            if let now = applications[team], now != known { return now }
            try await Task.sleep(for: .seconds(0.3))
        }
    }

    /// 시연: 내가 맡기면 나머지 세 사람도 맡긴 것으로 보고 방을 연다. 실제로 돈이 오가지는 않는다.
    func payDeposit(_ application: String, team: String) async throws -> MeetRoom {
        try await wait(1.4)
        try failOnce("pay")
        guard let one = applications[team]?.first(where: { $0.id == application }), one.state == .paying else { throw OnboardingFailure.taken }
        opened += 1
        let made = Self.room(for: one, ours: Self.posted[team], id: "room-\(one.other.id)-\(team.prefix(8))-\(opened)")
        adopt(made)
        applications[team] = nil
        steps[team] = nil
        expected.remove(team)
        return made
    }

    /// 확인용으로 만든 신청을 이 서비스도 알게 한다.
    func adopt(_ one: TeamApplication, of team: String) {
        applications[team, default: []].append(one)
        expected.insert(team)
    }

    private static func application(_ direction: TeamApplication.Direction, to other: CandidateTeam, terms: TeamPlan, id: String) -> TeamApplication {
        TeamApplication(id: id, direction: direction, other: other, terms: terms, deadline: min(.now + 86_400, terms.startsAt ?? .now))
    }

    /// 네 명이 모두 동의했으면 1만 원을 맡기는 단계로 넘긴다. 기한은 한 시간 뒤나 만나는 시각 가운데 이른 쪽이다.
    private static func settled(_ one: TeamApplication) -> TeamApplication {
        guard one.state == .consenting, one.mine, one.mate, one.theirs else { return one }
        var one = one
        one.state = .paying
        one.deadline = min(.now + 3_600, one.terms.startsAt ?? .now)
        return one
    }

    private func plan(_ what: [(Double, Step.What)], for application: String, of team: String) {
        steps[team, default: []] += what.map { Step(application: application, date: .now + $0.0 * pace, what: $0.1) }
    }

    /// 때가 된 일들을 신청에 적는다.
    private func advance(_ team: String) {
        // 답하거나 맡길 기한이 지난 신청은 끝난다.
        if applications[team]?.contains(where: { $0.state != .ended && $0.deadline <= .now }) == true {
            applications[team] = applications[team]?.map { old in
                var one = old
                if one.deadline <= .now { one.state = .ended }
                return one
            }
        }
        guard let all = steps[team], all.contains(where: { $0.date <= .now }) else { return }
        steps[team] = all.filter { $0.date > .now }
        for step in all.sorted(by: { $0.date < $1.date }) where step.date <= .now {
            if case .arrive(let one) = step.what {
                // 이미 우리가 신청한 팀이면 신청은 하나로 합쳐진다. 새로 만들지 않는다.
                if applications[team]?.contains(where: { $0.other.id == one.other.id && $0.state != .ended }) != true { applications[team, default: []].append(one) }
                continue
            }
            guard let found = applications[team]?.firstIndex(where: { $0.id == step.application }), var one = applications[team]?[found], one.state == .consenting else { continue }
            switch step.what {
            case .mate: one.mate = true
            case .theirs: one.theirs = true
            case .refuse:
                one.state = .ended
                gone.insert(one.other.id)
            case .arrive: break
            }
            applications[team]?[found] = Self.settled(one)
        }
    }

    /// 공개된 약속에 들어올 신청을 한 번 정해 둔다.
    private func expect(_ team: String) {
        guard let mine = Self.posted[team], expected.insert(team).inserted else { return }
        applications[team] = applications[team] ?? []
        let others = Self.openTeams(matching: mine)
        var count = 1
        #if DEBUG
        if let wanted = UserDefaults.standard.string(forKey: "applicants") { count = Int(wanted) ?? 0 }
        if UserDefaults.standard.string(forKey: "matechange") == "applied", let plan = others[1].plan, let terms = mine.overlap(with: plan) {
            var one = Self.application(.sent, to: others[1], terms: terms, id: "mate-\(others[1].id)")
            one.mate = true
            self.plan([(5, .arrive(one))], for: one.id, of: team)
        }
        #endif
        let coming = others.reversed().filter { !gone.contains($0.id) }.prefix(count)
        for (index, other) in coming.enumerated() {
            guard let terms = other.plan?.overlap(with: mine) else { continue }
            var one = Self.application(.received, to: other, terms: terms, id: "received-\(other.id)")
            one.theirs = true
            self.plan([(6 + Double(index) * 3, .arrive(one))], for: one.id, of: team)
        }
    }

    /// 약속이 바뀌었다. 진행 중인 신청은 바뀐 조건으로 네 명이 다시 동의해야 하고, 더는 겹치지 않으면 끝난다.
    private func revise(_ team: String, to mine: TeamPlan) {
        steps[team]?.removeAll { step in if case .arrive = step.what { false } else { true } }
        applications[team] = applications[team]?.compactMap { old in
            guard old.state != .ended, let theirs = old.other.plan else { return nil }
            var one = old
            guard let terms = old.direction == .sent ? mine.overlap(with: theirs) : theirs.overlap(with: mine) else {
                one.state = .ended
                return one
            }
            // 시간은 바꾸지 않고 다른 것만 고쳐서 조건이 그대로여도, 서버는 다시 동의를 받는다.
            (one.terms, one.state, one.needsAgain) = (terms, .consenting, true)
            (one.mine, one.mate, one.theirs) = (false, false, false)
            one.deadline = min(.now + 86_400, terms.startsAt ?? .now)
            return one
        }
    }

    /// 시연: 팀원은 내가 올린 약속을 확인하기만 한다. 확인용으로 `-matechange planned|closed|opened|left`를 주면 5초 뒤 팀원이 그렇게 한 것으로 본다.
    func nextTeamChange(team: String) async throws -> TeamChange {
        #if DEBUG
        if let wanted = UserDefaults.standard.string(forKey: "matechange"), wanted != "applied", !changed.contains(team) {
            // `-matewait 초`: 소식이 오는 때를 늦춘다. 고르던 중에 소식이 오는 모습을 볼 때 쓴다.
            let delay = UserDefaults.standard.double(forKey: "matewait")
            try await wait(delay > 0 ? delay : 5)
            changed.insert(team)
            switch wanted {
            case "planned":
                let plan = TeamPlan(day: Self.days([4])[0], start: 14 * 60, length: 4 * 60, activities: [.exhibition, .coffee, .walk], place: .area(name: "종로구", latitude: nil, longitude: nil), mixes: [.mixed])
                Self.posted[team] = plan
                revise(team, to: plan)
                return .planned(plan)
            case "closed": return .planClosed
            case "left": return .left
            default:
                guard let mine = Self.posted[team] else { return try await never() }
                let other = Self.openTeams(matching: mine)[1]
                guard let terms = other.plan.flatMap({ mine.overlap(with: $0) }) else { return try await never() }
                opened += 1
                let made = Self.room(for: Self.application(.sent, to: other, terms: terms, id: "opened"), ours: mine, id: "room-\(other.id)-\(team.prefix(8))-\(opened)")
                adopt(made)
                return .opened(made)
            }
        }
        #endif
        while true {
            try await Task.sleep(for: .seconds(0.4))
            if let next = confirms[team], next.date <= .now {
                confirms[team] = nil
                if Self.posted[team]?.asksDay == true { revise(team, to: next.plan) }
                Self.posted[team] = next.plan
                return .approved(next.plan)
            }
        }
    }

    // MARK: 방

    func send(_ text: String, id: String, room: String) async throws -> RoomMessage {
        try await wait(0.25)
        try failOnce("text")
        sent += 1
        return RoomMessage(id: "mine-\(sent)", sender: MeetRoom.me, text: text, date: .now)
    }

    /// 시연: 이 기기 안에서만 돌려준다.
    func send(_ attachment: RoomAttachment, id: String, room: String) async throws -> RoomMessage {
        try await wait(1.1)
        try failOnce("attachment")
        sent += 1
        return RoomMessage(id: "mine-\(sent)", sender: MeetRoom.me, text: "", date: .now, attachment: attachment)
    }

    /// 시연: 정해 둔 말이 몇 초마다 하나씩 올라온다. 다 올라오면 더 오지 않는다.
    func nextMessage(room: String, known: Set<String>) async throws -> RoomMessage {
        guard let next = Self.script.first(where: { !known.contains($0.id) }) else { return try await never() }
        try await wait(next.id == Self.script.first?.id ? 2.4 : 5.5)
        try Task.checkCancellation()
        return RoomMessage(id: next.id, sender: person(next.sender, in: room), text: next.text, date: .now)
    }

    func postMoment(_ photo: UIImage, room: String) async throws -> [RoomMoment] {
        try await wait(0.9)
        return [RoomMoment(person: MeetRoom.me, photo: photo, caption: ""),
                RoomMoment(person: MeetRoom.mate, photo: nil, caption: demo("퇴근길 노을")),
                RoomMoment(person: person(0, in: room), photo: nil, caption: demo("오늘 점심은 마라탕")),
                RoomMoment(person: person(1, in: room), photo: nil, caption: demo("러닝 5km 완료"))]
    }

    /// `-failsend YES`면 첫 글, 첫 사진·음성, 뭐 할지의 첫 고르기, 첫 팀 프로필 고치기, 첫 약속 올리기·공개하기·내리기, 첫 나가기가 한 번씩 실패한다(되돌리기와 다시 하기를 볼 때).
    private func failOnce(_ what: String) throws {
        guard Self.flag("failsend"), didFail.insert(what).inserted else { return }
        throw OnboardingFailure.failed
    }

    // MARK: 약속

    func pickActivities(_ picks: Set<String>, room: String) async throws -> MeetPlan {
        try await wait(0.4)
        try failOnce("pick")
        return try change(room) { plan in
            plan.options += picks.subtracting(plan.options).sorted()
            plan.picks[MeetRoom.me] = picks.isEmpty ? nil : picks
        }
    }

    func checkIn(room: String, latitude: Double?, longitude: Double?) async throws -> MeetPlan {
        try await wait(1.1)
        return try change(room) { $0.checkedIn.insert(MeetRoom.me) }
    }

    /// 시연: 상대 한 명과 팀원이 몇 초 간격으로 고르고, 마지막 한 사람은 내가 고른 뒤에 같은 것을 고른다(정해지는 순간을 볼 수 있게).
    /// 체크인도 내가 한 뒤에 한 명씩 따라온다.
    func nextPlanChange(room: String) async throws -> MeetPlan {
        guard let now = rooms[room] else { return try await never() }
        let plan = now.plan, first = person(0, in: room), second = person(1, in: room)
        if plan.picks[first] == nil {
            try await wait(3.5)
            return try change(room) { $0.picks[first] = Set($0.options.prefix(1)) }
        }
        if plan.picks[MeetRoom.mate] == nil {
            try await wait(3)
            return try change(room) { $0.picks[MeetRoom.mate] = Set($0.options.suffix(1)) }
        }
        if plan.picks[second] == nil, plan.picks[MeetRoom.me] != nil {
            try await wait(2)
            // 그사이 내가 고른 것을 모두 껐으면 다시 기다린다.
            return try change(room) { $0.picks[second] = $0.picks[MeetRoom.me] }
        }
        if plan.checkedIn.contains(MeetRoom.me), let next = now.everyone.first(where: { !plan.checkedIn.contains($0) }) {
            try await wait(1.8)
            return try change(room) { $0.checkedIn.insert(next) }
        }
        // 내가 다음 일을 할 때까지는 바뀔 것이 없다. 잠깐 쉬고 다시 묻게 한다.
        try await Task.sleep(for: .seconds(1.2))
        throw CancellationError()
    }

    /// 그 방의 약속을 고쳐 저장한다. 기다리는 사이에 내가 한 일이 지워지지 않게 늘 가장 나중 값을 고친다.
    private func change(_ room: String, _ edit: (inout MeetPlan) -> Void) throws -> MeetPlan {
        try Task.checkCancellation()
        guard var now = rooms[room] else { throw OnboardingFailure.failed }
        edit(&now.plan)
        now.plan.activity = Self.decided(now)
        rooms[room] = now
        return now.plan
    }

    /// 네 명이 다 골랐으면 가장 많이 고른 것(같으면 보기에서 먼저 나온 것)
    private static func decided(_ room: MeetRoom) -> String? {
        let plan = room.plan
        guard room.pickers == room.everyone.count else { return nil }
        func votes(_ option: String) -> Int { plan.picks.values.filter { $0.contains(option) }.count }
        let most = plan.options.map(votes).max()
        return plan.options.first { votes($0) == most }
    }

    /// 방 하나를 기억한다. 확인용으로 방을 바로 열어 볼 때도 부른다.
    func adopt(_ room: MeetRoom) { rooms[room.id] = room }

    /// 정해 둔 말의 n번째 상대(0, 1)나 팀원(-1)을 그 방의 사람 id로 바꾼다.
    private func person(_ index: Int, in room: String) -> String {
        let others = rooms[room]?.other.members ?? []
        return others.indices.contains(index) ? others[index].id : MeetRoom.mate
    }

    // MARK: 안전과 나가기

    func report(person: String, reason: ReportReason, detail: String) async throws { try await wait(0.9) }
    func block(person: String) async throws {
        try await wait(0.6)
        for team in applications.keys {
            applications[team]?.removeAll { $0.other.members.contains { $0.id == person } }
        }
    }
    func unblock(person: String) async throws { try await wait(0.4) }
    func leaveRoom(_ room: String) async throws {
        try await wait(0.8)
        try failOnce("leave")
    }
    func updateTeam(_ edit: TeamEdit, team: String) async throws {
        try await wait(0.9)
        try failOnce("team")
    }
    func leaveTeam(_ team: String) async throws { try await wait(0.8) }
    func setWantsAgain(_ wants: Bool, room: String) async throws { try await wait(0.4) }

    /// 시연: 답을 이어 붙여 한 줄로 만든다. 실제로는 서버의 AI가 자연스러운 문장으로 다듬는다.
    func draftBio(answers: [String]) async throws -> String {
        try await wait(1.6)
        let parts = answers.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard let first = parts.first else { throw OnboardingFailure.failed }
        guard Districts.usesKorean else { return String(("Lately into \(first)" + (parts.dropFirst().first.map { ", and I like \($0)" } ?? "")).prefix(100)) }
        let rest = parts.dropFirst().first.map { ", \($0) 좋아해요" } ?? ""
        return String("요즘 \(first)에 빠져 있고\(rest)".prefix(100))
    }

    // MARK: 알림함

    /// 시연: 새로 온 알림은 없다. 보여 줄 예시 알림은 `-home YES -teams 4 -endings YES`가 앱 상태에 미리 넣는다
    /// (알림이 가리키는 팀 자리가 앱 안에서 만들어지기 때문이다). `-noticefail YES`면 불러오기에 실패한다.
    func notices() async throws -> [ReelNotice] {
        try await wait(0.6)
        if Self.flag("noticefail") { throw OnboardingFailure.failed }
        return []
    }

    func markNoticesRead(_ ids: [String]) async throws { try await wait(0.2) }

    // MARK: 예시 자료

    private static func days(_ offsets: [Int]) -> [Date] {
        let today = Calendar.current.startOfDay(for: .now)
        return offsets.compactMap { Calendar.current.date(byAdding: .day, value: $0, to: today) }
    }

    /// 확인용 방을 열어 볼 때 쓰는 상대 팀 셋
    static func sampleTeams() -> [CandidateTeam] {
        let first = days([0, 2, 5])
        let plain = [
            CandidateTeam(id: "team-a", name: demo("성수동 단짝"), intro: demo("맛집이면 어디든 가요"),
                          members: [MatchPerson(id: "c1", name: demo("여름"), age: 24, bio: demo("주말엔 한강에서 러닝해요"), tags: [demo("러닝"), demo("음악"), demo("사진")], colorIndex: 1),
                                    MatchPerson(id: "c2", name: demo("도토리"), age: 25, bio: demo("맛집 지도 채우는 게 취미예요"), tags: [demo("맛집"), demo("커피"), demo("산책")], colorIndex: 3)],
                          days: first, activities: [demo("성수 카페 투어"), demo("한강 치맥")], area: Districts.shown("성동구"),
                          reason: Districts.usesKorean ? "되는 날이 \(first.count)일 겹치고, 둘 다 카페를 좋아해요" : "\(first.count) days in common, and you both love cafés"),
            CandidateTeam(id: "team-b", name: demo("보드게임 원정대"), intro: demo("져도 웃는 팀"),
                          members: [MatchPerson(id: "c3", name: demo("보리"), age: 26, bio: demo("영화 보고 수다 떠는 걸 좋아해요"), tags: [demo("영화"), demo("책"), demo("전시")], colorIndex: 7),
                                    MatchPerson(id: "c4", name: demo("하루"), age: 23, bio: demo("게임은 져도 재밌게 해요"), tags: [demo("게임"), demo("음악"), demo("맛집")], colorIndex: 4)],
                          days: days([2, 8]), activities: [demo("보드게임 카페"), demo("방탈출")], area: Districts.shown("마포구"),
                          reason: demo("하고 싶은 것이 비슷해요")),
            CandidateTeam(id: "team-c", name: demo("주말 산책"), intro: demo("천천히 걷고 오래 얘기해요"),
                          members: [MatchPerson(id: "c5", name: demo("단비"), age: 25, bio: demo("필름 카메라 들고 다녀요"), tags: [demo("사진"), demo("산책"), demo("전시")], colorIndex: 5),
                                    MatchPerson(id: "c6", name: demo("새벽"), age: 24, bio: demo("빵집 도장 깨기 중"), tags: [demo("디저트"), demo("커피"), demo("여행")], colorIndex: 2)],
                          days: days([5, 9]), activities: [demo("전시 보고 저녁"), demo("산책")], area: Districts.shown("용산구"), reason: nil, photo: DemoFace.dusk)
        ]
        return plain.map(withFaces)
    }

    /// 시연에서는 카드에 사진이 깔린 모습을 볼 수 있게, 그림으로 그린 얼굴을 사진 자리에 넣는다. 진짜 사진은 서버가 준다.
    /// 둘러보기에 나오는 팀마다의 견본 사진 두 장. 넷뿐이라 이웃한 팀끼리 겹치지 않게 돌려 쓴다.
    private static let samplePairs = [[3, 1], [2, 0], [1, 3], [0, 2], [3, 0], [1, 2]]
    /// 견본 사진(저장소와 출시본에는 없다). 없으면 그린 얼굴을 쓴다.
    private static let samples = ["haneul", "hangyeol", "jiwoo", "sodam"].map { UIImage(named: "sample-\($0).jpg") }

    private static func withFaces(_ team: CandidateTeam, pair: [Int]) -> CandidateTeam {
        var team = withFaces(team)
        guard word("faces") == nil else { return team }
        for index in team.members.indices where index < pair.count { if let photo = samples[pair[index]] { team.members[index].photo = photo } }
        return team
    }

    private static func withFaces(_ team: CandidateTeam) -> CandidateTeam {
        var team = team
        team.members = team.members.map { person in
            var person = person
            person.photo = DemoFace.image(person.colorIndex)
            return person
        }
        return team
    }

    /// 확인용(`-termschanged YES`): 신청하는 사이 약속을 바꾼 팀들. 시작을 30분 늦춘 것으로 본다.
    private static var shifted: Set<String> = []

    /// 우리 약속(mine)과 겹치는 약속을 공개한 팀들. 시작과 끝을 조금씩 달리해서, 겹치는 시간이 팀마다 다르게 나온다.
    static func openTeams(matching mine: TeamPlan) -> [CandidateTeam] {
        // 우리 약속이 1시간뿐이면 어긋나게 할 자리가 없다.
        let gap = min(60, max(0, mine.length - 60) / 30 * 30)
        let day = mine.day
        /// late: 시작을 늦추는 만큼(음수면 앞당긴다), longer: 끝을 늦추는 만큼(분)
        func plan(_ late: Int, _ longer: Int, _ activities: [MeetActivity], _ area: String?) -> TeamPlan {
            let start = max(0, mine.start + late), end = mine.start + mine.length + longer
            var plan = TeamPlan(day: day, start: start, length: end - start, activities: activities, place: mine.place)
            if let area { if mine.place == .anywhere { plan.place = .area(name: area, latitude: nil, longitude: nil) } } else { plan.place = .anywhere }
            return plan
        }
        func team(_ id: String, _ name: String, _ intro: String, _ members: [MatchPerson], _ plan: TeamPlan) -> CandidateTeam {
            var plan = plan
            if shifted.contains(id) {
                // 겹치는 시간이 실제로 달라지게, 우리 약속이 시작한 뒤로 늦춘다.
                let start = max(plan.start, mine.start) + 30
                (plan.start, plan.length) = (start, max(60, plan.start + plan.length - start))
            }
            return CandidateTeam(id: id, name: name, intro: intro, members: members, plan: plan, days: [day].compactMap { $0 },
                                 activities: plan.activities.map(\.title), area: plan.place?.title ?? "")
        }
        return [
            team("open-a", demo("퇴근 후 한잔"), demo("가볍게 마시고 일찍 헤어져요"),
                 [MatchPerson(id: "o1", name: demo("모카"), age: 27, bio: demo("노포 찾아다니는 게 취미예요"), tags: [demo("맛집"), demo("음악"), demo("산책")], colorIndex: 1),
                  MatchPerson(id: "o2", name: demo("우주"), age: 26, bio: demo("조용한 술집을 많이 알아요"), tags: [demo("커피"), demo("영화"), demo("여행")], colorIndex: 2)],
                 plan(-gap, gap, [.drinks, .meal], "중구")),
            team("open-b", demo("놀이공원 오픈런"), demo("문 열기 전에 줄 서 있는 팀"),
                 [MatchPerson(id: "o3", name: demo("레몬"), age: 23, bio: demo("무서운 건 다 타요"), tags: [demo("여행"), demo("사진"), demo("디저트")], colorIndex: 3),
                  MatchPerson(id: "o4", name: demo("파도"), age: 24, bio: demo("간식 담당이에요"), tags: [demo("맛집"), demo("게임"), demo("음악")], colorIndex: 5)],
                 plan(gap, 0, [.culture, .photo, .meal], nil)),
            team("open-c", demo("책갈피"), demo("책 얘기하다 해 지는 팀"),
                 [MatchPerson(id: "o5", name: demo("소담"), age: 28, bio: demo("한 달에 네 권쯤 읽어요"), tags: [demo("책"), demo("커피"), demo("전시")], colorIndex: 6),
                  MatchPerson(id: "o6", name: demo("단풍"), age: 27, bio: demo("독립서점 도장 모으는 중"), tags: [demo("책"), demo("산책"), demo("사진")], colorIndex: 7)],
                 plan(0, 0, [.coffee, .exhibition], "종로구")),
            team("open-d", demo("볼링 초보단"), demo("둘 다 진짜 못 쳐요"),
                 [MatchPerson(id: "o7", name: demo("마루"), age: 25, bio: demo("점수는 두 자리가 목표예요"), tags: [demo("게임"), demo("맛집"), demo("러닝")], colorIndex: 2),
                  MatchPerson(id: "o8", name: demo("자두"), age: 25, bio: demo("떡볶이는 매운맛만 먹어요"), tags: [demo("맛집"), demo("음악"), demo("영화")], colorIndex: 1)],
                 plan(gap, gap, [.exercise, .meal], "관악구")),
            team("open-e", demo("필름 두 롤"), demo("사진 찍어 주는 거 좋아해요"),
                 [MatchPerson(id: "o9", name: demo("봄"), age: 24, bio: demo("필름 카메라 세 대 있어요"), tags: [demo("사진"), demo("전시"), demo("산책")], isAIPhoto: true, colorIndex: 5),
                  MatchPerson(id: "o10", name: demo("구름"), age: 26, bio: demo("하늘 사진만 천 장"), tags: [demo("사진"), demo("여행"), demo("커피")], colorIndex: 3)],
                 plan(-gap, 0, [.photo, .walk, .coffee], "성동구")),
            team("open-f", demo("러닝 말고 치킨"), demo("뛰다가 결국 치킨 먹어요"),
                 [MatchPerson(id: "o11", name: demo("라온"), age: 26, bio: demo("한강에서 3km만 뛰어요"), tags: [demo("러닝"), demo("맛집"), demo("음악")], colorIndex: 7),
                  MatchPerson(id: "o12", name: demo("밤톨"), age: 23, bio: demo("치킨은 무조건 반반"), tags: [demo("맛집"), demo("게임"), demo("영화")], colorIndex: 6)],
                 plan(0, gap, [.running, .meal, .drinks], "영등포구"))
        ].enumerated().map { withFaces($1, pair: samplePairs[$0]) }
    }

    /// 네 명이 모두 1만 원을 맡겨 확정된 방. 동의한 조건 그대로 만나고, 뭐 할지 보기는 두 팀이 올린 것을 모은다.
    private static func room(for one: TeamApplication, ours: TeamPlan?, id: String) -> MeetRoom {
        var titles = one.terms.activities.map(\.title)
        for title in ((ours?.activities ?? []) + (one.other.plan?.activities ?? [])).map(\.title) where !titles.contains(title) { titles.append(title) }
        let plan = MeetPlan(day: one.terms.day ?? .now, hour: one.terms.start / 60, minute: one.terms.start % 60, place: one.terms.place?.title ?? "",
                            options: Array(titles.prefix(MeetPlan.optionLimit)))
        return MeetRoom(id: id, other: one.other, openedAt: .now, plan: plan)
    }

    /// 확인용으로 바로 열어 보는 방. 약속은 상대 팀이 되는 날 가운데 내일부터 가장 이른 날 저녁 7시로 잡는다.
    static func room(with team: CandidateTeam) -> MeetRoom {
        let today = Calendar.current.startOfDay(for: .now)
        let day = team.days.sorted().first { $0 > today } ?? days([3])[0]
        // 보기: 상대 팀이 올린 것과 우리 팀이 올린 것
        let plan = MeetPlan(day: day, place: team.area, options: team.activities + [demo("카페에서 수다")])
        return MeetRoom(id: "room-\(team.id)", other: team, openedAt: .now, plan: plan)
    }

    /// sender는 상대 팀의 몇 번째 사람인지(0, 1)이고 -1은 내 팀원이다.
    private static let script: [(id: String, sender: Int, text: String)] = [
        ("s1", 0, demo("안녕하세요! 반가워요")),
        ("s2", -1, demo("안녕하세요~ 저희도 반가워요")),
        ("s3", 1, demo("벌써 기대돼요 ㅎㅎ")),
        ("s4", 0, demo("우리 뭐 할지부터 골라 봐요!"))
    ]
}

/// 시연용 소리: 크기가 오르내리는 낮고 아주 작은 음(확인하다가 놀라지 않게). 마이크 없이 음성 메시지를 확인할 때 쓴다 (출시 빌드에는 없다).
enum DemoVoice {
    static func make(seconds: Double) -> RoomVoice? {
        let rate = 22_050.0
        let count = AVAudioFrameCount(max(seconds, 0.5) * rate)
        guard let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 1),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: count), let samples = buffer.floatChannelData?[0] else { return nil }
        /// 말하는 것처럼 커졌다 작아졌다 하는 크기(0…1)
        func level(_ time: Double) -> Double { 0.12 + 0.88 * abs(sin(time * 3.1) * sin(time * 1.3 + 0.6)) }
        buffer.frameLength = count
        for index in 0..<Int(count) {
            let time = Double(index) / rate
            samples[index] = Float(sin(2 * .pi * 220 * time) * level(time) * 0.03)
        }
        let url = URL.temporaryDirectory.appending(path: "demo-\(UUID().uuidString).caf")
        do { try AVAudioFile(forWriting: url, settings: format.settings).write(from: buffer) } catch { return nil }
        let bars = min(max(Int(seconds) + 11, 12), 30)
        return RoomVoice(file: url, seconds: seconds, levels: (0..<bars).map { level((Double($0) + 0.5) / Double(bars) * seconds) })
    }
}

/// 시연용 얼굴 그림. 사진이 없는 시연 자료에서 사진 자리를 채운다 (출시 빌드에는 없다).
@MainActor
enum DemoFace {
    private static var made: [Int: UIImage] = [:]
    /// (바탕, 옷, 머리) 색
    private static let looks: [(UIColor, UIColor, UIColor)] = [
        (UIColor(red: 0.98, green: 0.78, blue: 0.36, alpha: 1), UIColor(red: 0.2, green: 0.36, blue: 0.9, alpha: 1), UIColor(white: 0.12, alpha: 1)),
        (UIColor(red: 0.6, green: 0.8, blue: 0.95, alpha: 1), UIColor(white: 0.96, alpha: 1), UIColor(red: 0.25, green: 0.16, blue: 0.1, alpha: 1)),
        (UIColor(red: 0.95, green: 0.66, blue: 0.6, alpha: 1), UIColor(red: 0.16, green: 0.18, blue: 0.24, alpha: 1), UIColor(red: 0.36, green: 0.22, blue: 0.12, alpha: 1)),
        (UIColor(red: 0.66, green: 0.84, blue: 0.68, alpha: 1), UIColor(red: 0.95, green: 0.9, blue: 0.8, alpha: 1), UIColor(white: 0.1, alpha: 1)),
        (UIColor(red: 0.78, green: 0.72, blue: 0.93, alpha: 1), UIColor(red: 0.2, green: 0.2, blue: 0.5, alpha: 1), UIColor(red: 0.3, green: 0.18, blue: 0.1, alpha: 1)),
        (UIColor(red: 0.93, green: 0.86, blue: 0.74, alpha: 1), UIColor(red: 0.72, green: 0.26, blue: 0.22, alpha: 1), UIColor(white: 0.14, alpha: 1)),
        (UIColor(red: 0.62, green: 0.7, blue: 0.78, alpha: 1), UIColor(red: 0.95, green: 0.8, blue: 0.4, alpha: 1), UIColor(red: 0.2, green: 0.14, blue: 0.1, alpha: 1)),
        (UIColor(red: 0.9, green: 0.74, blue: 0.5, alpha: 1), UIColor(red: 0.18, green: 0.42, blue: 0.36, alpha: 1), UIColor(white: 0.1, alpha: 1))
    ]

    /// 시연용 팀 사진: 우리 팀은 한낮의 언덕, 상대 팀은 노을 진 언덕
    static let day = scenery(sky: [UIColor(red: 0.3, green: 0.62, blue: 0.95, alpha: 1), UIColor(red: 0.68, green: 0.86, blue: 0.99, alpha: 1), .white],
                             far: UIColor(red: 0.52, green: 0.78, blue: 0.5, alpha: 1), near: UIColor(red: 0.3, green: 0.62, blue: 0.4, alpha: 1))
    static let dusk = scenery(sky: [UIColor(red: 0.36, green: 0.42, blue: 0.78, alpha: 1), UIColor(red: 0.98, green: 0.62, blue: 0.5, alpha: 1),
                                    UIColor(red: 1, green: 0.84, blue: 0.6, alpha: 1)],
                              far: UIColor(red: 0.3, green: 0.42, blue: 0.44, alpha: 1), near: UIColor(red: 0.18, green: 0.29, blue: 0.33, alpha: 1))

    private static func scenery(sky: [UIColor], far: UIColor, near: UIColor) -> UIImage {
        let size = CGSize(width: 640, height: 640)
        return UIGraphicsImageRenderer(size: size).image { context in
            let pen = context.cgContext
            if let gradient = CGGradient(colorsSpace: nil, colors: sky.map(\.cgColor) as CFArray, locations: [0, 0.6, 1]) {
                pen.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: 460), options: .drawsAfterEndLocation)
            }
            UIColor(red: 1, green: 0.95, blue: 0.82, alpha: 1).setFill()
            pen.fillEllipse(in: CGRect(x: 250, y: 250, width: 140, height: 140))
            far.setFill()
            pen.fillEllipse(in: CGRect(x: -220, y: 380, width: 760, height: 560))
            near.setFill()
            pen.fillEllipse(in: CGRect(x: 160, y: 430, width: 800, height: 600))
        }
    }

    static func image(_ index: Int) -> UIImage {
        if let done = made[index] { return done }
        // 확인용: `-faces 폴더`면 그 폴더의 1~4.jpg를 얼굴로 쓴다(실제 사진이 들어갔을 때의 느낌을 본다). 폰에서는 앱의 문서 폴더 안 이름만 적는다.
        let folder = DemoMeetService.word("faces").map { $0.hasPrefix("/") ? $0 : URL.documentsDirectory.appending(path: $0).path }
        if let folder, let photo = UIImage(contentsOfFile: "\(folder)/\(abs(index) % 4 + 1).jpg") {
            made[index] = photo
            return photo
        }
        let look = looks[abs(index) % looks.count]
        let size = CGSize(width: 480, height: 640)
        let image = UIGraphicsImageRenderer(size: size).image { context in
            let pen = context.cgContext
            look.0.setFill()
            pen.fill(CGRect(origin: .zero, size: size))
            // 팔을 뻗어 찍은 셀카쯤의 크기로 그린다. 더 크게 그리면 카드의 세로로 긴 칸에서 머리가 잘린다.
            pen.translateBy(x: 240, y: 340)
            pen.scaleBy(x: 0.78, y: 0.78)
            pen.translateBy(x: -240, y: -340)
            // 옷
            look.1.setFill()
            pen.fillEllipse(in: CGRect(x: 30, y: 455, width: 420, height: 440))
            // 얼굴
            UIColor(red: 0.99, green: 0.86, blue: 0.76, alpha: 1).setFill()
            pen.fillEllipse(in: CGRect(x: 122, y: 178, width: 236, height: 252))
            // 머리
            look.2.setFill()
            let hair = UIBezierPath(arcCenter: CGPoint(x: 240, y: 282), radius: 132, startAngle: .pi * 1.02, endAngle: .pi * 1.98, clockwise: true)
            hair.close()
            hair.fill()
            // 눈, 입
            UIColor(white: 0.12, alpha: 1).setFill()
            pen.fillEllipse(in: CGRect(x: 190, y: 312, width: 18, height: 22))
            pen.fillEllipse(in: CGRect(x: 272, y: 312, width: 18, height: 22))
            let smile = UIBezierPath(arcCenter: CGPoint(x: 240, y: 352), radius: 36, startAngle: .pi * 0.18, endAngle: .pi * 0.82, clockwise: true)
            smile.lineWidth = 8
            smile.lineCapStyle = .round
            UIColor(white: 0.12, alpha: 1).setStroke()
            smile.stroke()
        }
        made[index] = image
        return image
    }
}
#endif
