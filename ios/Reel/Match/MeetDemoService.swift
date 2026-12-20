#if DEBUG || REEL_DEMO
import SwiftUI

// 시연용 가짜 동작. 개발 빌드(DEBUG)와 시연 빌드(REEL_DEMO)에만 들어가고, 출시 빌드에는 이 파일의 코드가 없다.
// 후보 세 팀이 잠시 뒤 도착하고, 팀원과 상대 팀이 차례로 답하며, 방에서는 정해 둔 말이 하나씩 올라온다.

@MainActor
final class DemoMeetService: MeetService {
    /// 다음 요청 한 번을 이 실패로 끝낸다.
    var forced: OnboardingFailure?
    /// 기다리는 시간의 배수. 시험에서는 0에 가깝게 둔다.
    var pace = 1.0
    private var myPicks: Set<String> = []
    private var round: CandidateRound?
    private var plan: MeetPlan?
    private var question = DailyQuestion(text: "")
    private var sent = 0
    /// 방에 있는 상대 두 사람의 id
    private var others = ["c1", "c2"]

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
    private static func flag(_ name: String) -> Bool {
        #if DEBUG
        return UserDefaults.standard.bool(forKey: name)
        #else
        return false
        #endif
    }

    // MARK: 후보와 투표

    /// 시연: 4.5초 뒤 후보 세 팀이 온다. `-nocandidates YES`로 실행하면 맞는 팀이 없는 경우를 본다.
    /// `-holdround YES`면 후보가 오지 않고 찾는 화면에 머문다. 찾는 화면을 다루는 화면 시험용이다:
    /// 느린 CI에서는 4.5초 안에 "수정하기"까지 누르지 못해, 그사이 후보 화면으로 넘어가 시험이 멈췄다(2026-12-21).
    func nextRound(team: String) async throws -> CandidateRound {
        if Self.flag("holdround") { return try await never() }
        try await wait(4.5)
        let made = Self.flag("nocandidates") ? CandidateRound(teams: [], deadline: .now) : Self.sampleRound()
        round = made
        return made
    }

    func submitVote(_ picks: Set<String>, team: String) async throws {
        try await wait(0.8)
        myPicks = picks
    }

    /// 시연: 팀원은 내가 고른 첫 팀과 마지막 후보를 고른다. `-matediffers YES`면 내가 고르지 않은 팀만 고른다.
    func teammateVote(team: String) async throws -> Set<String> {
        try await wait(3.2)
        let teams = (round ?? Self.sampleRound()).teams.map(\.id)
        if Self.flag("matediffers") { return Set(teams.filter { !myPicks.contains($0) }.prefix(1)) }
        return Set([teams.first { myPicks.contains($0) }, teams.last].compactMap { $0 })
    }

    /// 시연: 우리 둘이 함께 고른 팀이 있으면 그 팀과 이어진다. `-nomatch YES`면 이어지지 않는다.
    func roundResult(team: String) async throws -> MatchOutcome {
        try await wait(3.4)
        let teams = (round ?? Self.sampleRound()).teams
        guard !Self.flag("nomatch"), !Self.flag("matediffers"), let team = teams.first(where: { myPicks.contains($0.id) }) else { return .missed }
        others = team.members.map(\.id)
        return .matched(Self.room(with: team))
    }

    // MARK: 방

    func send(_ text: String, room: String) async throws -> RoomMessage {
        try await wait(0.25)
        sent += 1
        return RoomMessage(id: "mine-\(sent)", sender: MeetRoom.me, text: text, date: .now)
    }

    /// 시연: 정해 둔 말이 몇 초마다 하나씩 올라온다. 다 올라오면 더 오지 않는다.
    func nextMessage(room: String, known: Set<String>) async throws -> RoomMessage {
        guard let next = Self.script.first(where: { !known.contains($0.id) }) else { return try await never() }
        try await wait(next.id == Self.script.first?.id ? 2.4 : 5.5)
        try Task.checkCancellation()
        return RoomMessage(id: next.id, sender: person(next.sender), text: next.text, date: .now)
    }

    func answer(_ text: String, room: String) async throws -> DailyQuestion {
        try await wait(0.7)
        question = Self.sampleQuestion()
        question.answers[MeetRoom.me] = text
        question.answers[MeetRoom.mate] = "한강에서 치킨 먹으면서 수다 떨기요"
        question.answers[person(0)] = "새로 생긴 카페 찾아가기!"
        question.answers[person(1)] = "늦잠 자고 동네 산책이요"
        return question
    }

    func postMoment(_ photo: UIImage, room: String) async throws -> [RoomMoment] {
        try await wait(0.9)
        return [RoomMoment(person: MeetRoom.me, photo: photo, caption: ""),
                RoomMoment(person: MeetRoom.mate, photo: nil, caption: "퇴근길 노을"),
                RoomMoment(person: person(0), photo: nil, caption: "오늘 점심은 마라탕"),
                RoomMoment(person: person(1), photo: nil, caption: "러닝 5km 완료")]
    }

    // MARK: 약속

    func propose(_ plan: MeetPlan, room: String) async throws -> MeetPlan {
        try await wait(0.8)
        var made = plan
        made.version = (self.plan?.version ?? 0) + 1
        made.agreed = [MeetRoom.me]
        made.deposited = []
        made.checkedIn = []
        self.plan = made
        return made
    }

    func agree(room: String) async throws -> MeetPlan {
        try await wait(0.6)
        guard var plan else { throw OnboardingFailure.failed }
        plan.agreed.insert(MeetRoom.me)
        self.plan = plan
        return plan
    }

    func deposit(room: String) async throws -> MeetPlan {
        try await wait(0.9)
        guard var plan else { throw OnboardingFailure.failed }
        plan.deposited.insert(MeetRoom.me)
        self.plan = plan
        return plan
    }

    func checkIn(room: String, latitude: Double?, longitude: Double?) async throws -> MeetPlan {
        try await wait(1.1)
        guard var plan else { throw OnboardingFailure.failed }
        plan.checkedIn.insert(MeetRoom.me)
        self.plan = plan
        return plan
    }

    /// 시연: 다른 세 사람이 2초쯤 간격으로 한 명씩 따라온다. 동의는 바로, 예치와 체크인은 내가 한 뒤에 따라온다.
    func nextPlanChange(room: String) async throws -> MeetPlan {
        guard var plan else { return try await never() }
        let others = [MeetRoom.mate] + self.others
        if let next = others.first(where: { !plan.agreed.contains($0) }) {
            try await wait(2.0)
            plan.agreed.insert(next)
        } else if plan.deposited.contains(MeetRoom.me), let next = others.first(where: { !plan.deposited.contains($0) }) {
            try await wait(1.8)
            plan.deposited.insert(next)
        } else if plan.checkedIn.contains(MeetRoom.me), let next = others.first(where: { !plan.checkedIn.contains($0) }) {
            try await wait(1.8)
            plan.checkedIn.insert(next)
        } else {
            // 내가 다음 일을 할 때까지는 바뀔 것이 없다. 잠깐 쉬고 다시 묻게 한다.
            try await Task.sleep(for: .seconds(1.2))
            throw CancellationError()
        }
        try Task.checkCancellation()
        // 그 사이 내가 한 일(예치·체크인)이 지워지지 않게 합친다.
        if let now = self.plan, now.version == plan.version {
            plan.agreed.formUnion(now.agreed)
            plan.deposited.formUnion(now.deposited)
            plan.checkedIn.formUnion(now.checkedIn)
        } else if let now = self.plan {
            return now
        }
        self.plan = plan
        return plan
    }

    /// 확인용: 방을 바로 열어 볼 때 서비스의 방과 약속도 같은 것으로 맞춘다.
    func adopt(_ room: MeetRoom) {
        others = room.other.members.map(\.id)
        plan = room.plan
    }

    /// 정해 둔 말의 n번째 상대(0, 1)나 팀원을 지금 방의 사람 id로 바꾼다.
    private func person(_ index: Int) -> String { index < 0 ? MeetRoom.mate : others.indices.contains(index) ? others[index] : MeetRoom.mate }

    // MARK: 안전과 나가기

    func report(person: String, reason: ReportReason, detail: String) async throws { try await wait(0.9) }
    func block(person: String) async throws { try await wait(0.6) }
    func unblock(person: String) async throws { try await wait(0.4) }
    func leaveRoom(_ room: String) async throws { try await wait(0.8) }
    func leaveTeam(_ team: String) async throws { try await wait(0.8) }
    func setWantsAgain(_ wants: Bool, room: String) async throws { try await wait(0.4) }

    /// 시연: 답을 이어 붙여 한 줄로 만든다. 실제로는 서버의 AI가 자연스러운 문장으로 다듬는다.
    func draftBio(answers: [String]) async throws -> String {
        try await wait(1.6)
        let parts = answers.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard let first = parts.first else { throw OnboardingFailure.failed }
        let rest = parts.dropFirst().first.map { ", \($0) 좋아해요" } ?? ""
        return String("요즘 \(first)에 빠져 있고\(rest)".prefix(100))
    }

    // MARK: 예시 자료

    private static func days(_ offsets: [Int]) -> [Date] {
        let today = Calendar.current.startOfDay(for: .now)
        return offsets.compactMap { Calendar.current.date(byAdding: .day, value: $0, to: today) }
    }

    static func sampleRound() -> CandidateRound {
        let plain = [
            CandidateTeam(id: "team-a", name: "성수동 단짝", intro: "맛집이면 어디든 가요",
                          members: [MatchPerson(id: "c1", name: "여름", age: 24, bio: "주말엔 한강에서 러닝해요", tags: ["러닝", "음악", "사진"], colorIndex: 1),
                                    MatchPerson(id: "c2", name: "도토리", age: 25, bio: "맛집 지도 채우는 게 취미예요", tags: ["맛집", "커피", "산책"], colorIndex: 3)],
                          days: days([0, 2, 5]), activities: ["성수 카페 투어", "한강 치맥"], area: "성동구",
                          reason: "되는 날이 3일 겹치고, 둘 다 카페를 좋아해요"),
            CandidateTeam(id: "team-b", name: "보드게임 원정대", intro: "져도 웃는 팀",
                          members: [MatchPerson(id: "c3", name: "보리", age: 26, bio: "영화 보고 수다 떠는 걸 좋아해요", tags: ["영화", "책", "전시"], colorIndex: 7),
                                    MatchPerson(id: "c4", name: "하루", age: 23, bio: "게임은 져도 재밌게 해요", tags: ["게임", "음악", "맛집"], colorIndex: 4)],
                          days: days([2, 8]), activities: ["보드게임 카페", "방탈출"], area: "마포구",
                          reason: "하고 싶은 것이 비슷해요"),
            CandidateTeam(id: "team-c", name: "주말 산책", intro: "천천히 걷고 오래 얘기해요",
                          members: [MatchPerson(id: "c5", name: "단비", age: 25, bio: "필름 카메라 들고 다녀요", tags: ["사진", "산책", "전시"], colorIndex: 5),
                                    MatchPerson(id: "c6", name: "새벽", age: 24, bio: "빵집 도장 깨기 중", tags: ["디저트", "커피", "여행"], colorIndex: 2)],
                          days: days([5, 9]), activities: ["전시 보고 저녁", "산책"], area: "용산구", reason: nil)
        ]
        // 시연에서는 후보 카드에 사진이 깔린 모습을 볼 수 있게, 그림으로 그린 얼굴을 사진 자리에 넣는다. 진짜 사진은 서버가 준다.
        let teams = plain.map { team in
            var team = team
            team.members = team.members.map { person in
                var person = person
                person.photo = DemoFace.image(person.colorIndex)
                return person
            }
            return team
        }
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: Calendar.current.startOfDay(for: .now)) ?? .now
        return CandidateRound(teams: teams, deadline: Calendar.current.date(bySettingHour: 21, minute: 0, second: 0, of: tomorrow) ?? tomorrow)
    }

    static func sampleQuestion() -> DailyQuestion { DailyQuestion(text: "쉬는 날, 제일 좋아하는 하루는?") }

    static func room(with team: CandidateTeam) -> MeetRoom {
        MeetRoom(id: "room-\(team.id)", other: team, openedAt: .now, closesAt: .now.addingTimeInterval(Double(MeetRoom.hours) * 3_600),
                 messages: [], question: sampleQuestion(), moments: [], plan: nil)
    }

    /// sender는 상대 팀의 몇 번째 사람인지(0, 1)이고 -1은 내 팀원이다.
    private static let script: [(id: String, sender: Int, text: String)] = [
        ("s1", 0, "안녕하세요! 반가워요"),
        ("s2", -1, "안녕하세요~ 저희도 반가워요"),
        ("s3", 1, "다들 성수 쪽 괜찮으세요?"),
        ("s4", 0, "위에 있는 약속 정하기로 날짜부터 맞춰 봐요")
    ]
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

    static func image(_ index: Int) -> UIImage {
        if let done = made[index] { return done }
        let look = looks[abs(index) % looks.count]
        let size = CGSize(width: 480, height: 640)
        let image = UIGraphicsImageRenderer(size: size).image { context in
            let pen = context.cgContext
            look.0.setFill()
            pen.fill(CGRect(origin: .zero, size: size))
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
