import SwiftUI

// 약속을 올리는 일과 그 뒤의 일: 올리기 → 팀원 확인 → 공개 → 둘러보기 → 신청 → 네 명 동의 → 1만 원 맡기기 → 네 명 방 → 만나서 체크인.
// 2026-12-25 새 기획(노션)과 민준님 저장소의 서버 규칙(docs/migration/product-policy-delta/p0-b/13-sprint1-api-handoff.md)에 맞춘 것이다.
// 앱이 상대 팀을 골라 주던 일(후보 받기와 투표)과 신청하며 크레딧을 맡기던 일은 그때 없어졌다.
// 화면은 이 약속(MeetService)만 부르고, 실제 처리는 서버를 붙일 때 새 서비스가 맡는다.
//
//   개발·시연 빌드(DEBUG 또는 REEL_DEMO): DemoMeetService. 잠깐 기다린 뒤 가짜로 진행한다.
//   출시 빌드(Release): UnconnectedMeetService. 모든 요청을 "아직 연결되지 않음"으로 막는다.
//
// 실패는 OnboardingFailure를 그대로 쓴다(notConnected, failed).

/// 상대 팀의 한 사람
struct MatchPerson: Identifiable, Equatable {
    let id: String
    var name: String
    var age: Int
    var bio: String
    /// 관심사
    var tags: [String]
    var photo: UIImage?
    /// AI로 만든 사진이면 카드에 그렇다고 적는다(서버의 photoKind가 AI_GENERATED).
    var isAIPhoto = false
    /// 보이는 사진은 실제 사진인데, 다른 사진 가운데 AI로 만든 것이 있다. 카드에 "AI 포함"이라고 적는다.
    var hasOtherAIPhoto = false
    var colorIndex: Int
}

/// 상대 팀
struct CandidateTeam: Identifiable, Equatable {
    let id: String
    var name: String
    var intro: String
    var members: [MatchPerson]
    /// 그 팀이 올린 약속. 둘러보기와 신청에서만 온다.
    var plan: TeamPlan?
    /// 되는 날 (기기 시간대의 그날 0시)
    var days: [Date]
    /// 상대 팀이 하고 싶다고 적은 것
    var activities: [String]
    /// 대략적인 동네
    var area: String
    /// 서버가 적어 준 "왜 잘 맞는지" 한 줄. 없으면 그 줄을 숨긴다.
    var reason: String?
    /// 그 팀이 넣은 팀 사진. 없으면(nil) 채팅방에서 두 사람의 얼굴이 겹쳐 보인다. 얼굴이 담겨 있을 수 있으니 멤버 사진과 같은 때에 준다.
    var photo: UIImage?
}

/// 최근에 많이 고른 할 것 하나
struct PopularActivity: Equatable, Identifiable {
    let activity: MeetActivity
    /// 최근에 이것을 고른 팀의 수
    let teams: Int
    var id: String { activity.id }
}

/// 둘러보기에서 한 번에 받는 팀들
struct MatchPage: Equatable {
    var teams: [CandidateTeam]
    /// 더 있으면 다음 묶음을 부를 때 넘길 값. 마지막 묶음이면 nil이다.
    var next: String?
}

/// 팀원이 자기 휴대폰에서 한 일. 팀은 두 사람이 함께 움직이므로, 한 사람이 한 일이 다른 사람의 화면에도 나타나야 한다.
enum TeamChange: Equatable {
    /// 새 약속을 올렸거나 올린 약속을 고쳤다. 내가 확인하면 공개된다.
    case planned(TeamPlan)
    /// 내가 올린 약속을 확인해서 공개됐다. 확인한 약속이 함께 온다(날짜를 맡겼으면 팀원이 고른 날이 담겨 있다): 그 사이 내가 또 고쳤으면 앞의 약속에 한 확인이라 앱이 받지 않는다.
    case approved(TeamPlan)
    /// 약속을 내렸다.
    case planClosed
    /// 네 명이 모두 1만 원을 맡겨 약속이 확정됐고, 방이 열렸다.
    case opened(MeetRoom)
    /// 팀을 나갔다. 이미 열린 방은 그대로 남는다(민준님 R2 Q3).
    case left
}

/// 방에 올라온 말. sender는 사람의 id이고 내 것은 MeetRoom.me다.
struct RoomMessage: Identifiable, Equatable {
    let id: String
    var sender: String
    /// 글로 된 말. 사진이나 음성이면 비어 있다.
    var text: String
    var date: Date
    var attachment: RoomAttachment?
}

/// 글 대신 보내는 것 하나: 사진 한 장 또는 음성 (2026-12-22, 입력칸의 카메라·사진·마이크)
enum RoomAttachment: Equatable {
    case photo(UIImage)
    case voice(RoomVoice)
}

/// 음성 메시지 하나. file은 이 기기에 있는 소리 파일이다(받은 것은 먼저 내려받아 둔다).
struct RoomVoice: Equatable {
    var file: URL
    var seconds: Double
    /// 소리의 크기를 고르게 나눠 잰 값(0…1, 12~30개). 말풍선의 물결을 그린다.
    var levels: [Double]
}

/// 방에 올린 "오늘의 일상" 사진 한 장. 하루에 한 사람이 한 장 올린다.
struct RoomMoment: Identifiable, Equatable {
    var id: String { person }
    var person: String
    var photo: UIImage?
    var caption: String
}

/// 두 팀의 약속. 날짜·시간·동네는 매칭될 때 서버가 두 팀이 올린 조건으로 잡아 준다. 방에서는 뭐 할지만 고른다.
struct MeetPlan: Equatable {
    /// 기기 시간대의 그날 0시
    var day: Date
    /// 만나는 시각(0…23시)과 분
    var hour = 19
    var minute = 0
    /// 만나는 동네
    var place: String
    /// 뭐 할지 보기: 두 팀이 하고 싶다고 올린 것들. 방에서 누가 새로 적으면 여기에 더해진다.
    var options: [String]
    /// 사람 id → 고른 것들. 한 사람이 여러 개를 골라도 된다.
    var picks: [String: Set<String>] = [:]
    /// 뭐 할지 정해진 것. 서버가 정한다: 네 명이 다 고르면 가장 많이 고른 것으로, 만나기 하루 전까지 다 고르지 않으면 그때까지 가장 많이 고른 것으로.
    var activity: String?
    /// 만나서 체크인한 사람
    var checkedIn: Set<String> = []
    /// 한 사람이 맡기던 크레딧. 새 기획에서는 크레딧 대신 현금 1만 원을 맡겨서, 새로 여는 방에서는 더 쓰지 않는다.
    static let deposit = 20
    /// 체크인하면 받는 크레딧
    static let reward = 30
    /// 뭐 할지 보기의 수
    static let optionLimit = 8

    /// 만나는 때
    var date: Date { Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: day) ?? day }
    /// 오늘부터 만나는 날까지 남은 날 수 (오늘이면 0)
    var daysLeft: Int { Calendar.current.dateComponents([.day], from: Calendar.current.startOfDay(for: .now), to: day).day ?? 0 }

    /// 지금 방에서 나가면(또는 지난 약속을 정리하면) 돌려받는 크레딧: 이틀 전까지 모두, 하루 전까지 절반, 그 뒤에는 없다(2026-12-20 합의).
    /// 내가 이미 도착해서 체크인했으면 언제든 모두 돌려받는다. 정본은 서버다.
    func refund(at now: Date = .now) -> Int {
        if checkedIn.contains(MeetRoom.me) { return Self.deposit }
        let hours = date.timeIntervalSince(now) / 3_600
        return hours >= 48 ? Self.deposit : hours >= 24 ? Self.deposit / 2 : 0
    }
}

/// 두 팀 네 명의 방. 매칭되면 약속이 잡힌 채로 열리고, 만날 때까지 닫히지 않는다.
struct MeetRoom: Identifiable, Equatable {
    let id: String
    /// 상대 팀. 방이 열렸으므로 사진이 들어 있다.
    var other: CandidateTeam
    var openedAt: Date
    var plan: MeetPlan
    var messages: [RoomMessage] = []
    var moments: [RoomMoment] = []
    /// 방이 닫힌 까닭. 닫히지 않았으면 nil.
    var closed: Closed?
    /// 만남을 마친 뒤 "또 만나요"를 눌렀는지
    var wantsAgain = false

    enum Closed: Equatable {
        /// 상대 팀이 나가서 약속이 취소됐다.
        case otherLeft
    }

    /// 방에서 나와 내 팀원을 가리키는 id
    static let me = "me"
    static let mate = "mate"

    /// 방의 네 사람 id (나, 팀원, 상대 두 명)
    var everyone: [String] { [Self.me, Self.mate] + other.members.map(\.id) }
    var isMeetingDone: Bool { Set(everyone).isSubset(of: plan.checkedIn) }
}

/// 크레딧이 오간 기록 한 줄
struct CreditEntry: Identifiable, Equatable {
    let id = UUID()
    var title: String
    var amount: Int
    var date = Date.now
}

/// 다녀온 모임 한 번
struct MeetRecord: Identifiable, Equatable {
    let id: String
    var teamName: String
    var names: [String]
    var date: Date
    var place: String
    var activity: String
    var wantsAgain: Bool
}

/// 신고하는 까닭. 서버에는 rawValue가 간다.
enum ReportReason: String, CaseIterable, Identifiable {
    case rude, fake, unsafe, spam, other
    var id: String { rawValue }
    var title: String {
        switch self {
        case .rude: tr("불쾌한 말이나 행동")
        case .fake: tr("프로필이 사실과 달라요")
        case .unsafe: tr("위험하거나 불법적인 행동")
        case .spam: tr("광고·홍보")
        case .other: tr("그 밖의 문제")
        }
    }
}

// 한 사람이 팀을 네 개까지 가질 수 있어서(D-03), 팀에 딸린 일(약속·신청·팀 그만두기)은 어느 팀의 일인지 `team`으로 넘긴다.
// 지금 앱은 서버의 팀 번호가 없어서 앱이 만든 자리 번호(TeamSlot.id)를 넘긴다. 서버가 붙으면 서버의 팀 번호로 바꾼다.
// 아직 규격에 없는 것(서버를 붙일 때 정할 것): 방이 닫히거나(상대가 나감) 약속한 날이 지났을 때의 소식을 받는 호출,
// 크레딧 잔액과 기록을 서버에서 받아 오는 호출(지금 화면은 잔액을 앱 안에서만 셈한다),
// 이미 열린 방에서 상대 팀이 팀 사진이나 이름을 바꿨을 때와 팀원이 우리 팀 것을 바꿨을 때의 소식.
@MainActor
protocol MeetService: AnyObject {
    // 약속 (2026-12-25 새 기획). 서버의 plan_create·plan_update와 plan_publish, plan_approve, plan_close에 맞춘 것이다.

    /// 약속을 올린다. 올려 둔 약속이 있으면 그것을 고친다. 올린 나는 확인한 것이고, 팀원까지 확인하면 공개된다(TeamChange.approved).
    /// 공개된 약속을 고치면 팀원이 다시 확인할 때까지 보이지 않고, 진행 중인 신청은 네 명이 바뀐 약속을 다시 확인해야 한다.
    /// 시각은 기기 시간대로 고른 것이라, 보낼 때 시간대를 붙인 시각(plan.startsAt·endsAt)으로 보낸다.
    /// 방장이 날짜를 팀원에게 맡겼으면(plan.asksDay) 날 대신 고를 수 있는 날들(plan.openDays)을 보낸다. 팀원이 하루를 골라 확인할 때까지 공개되지 않는다.
    func postPlan(_ plan: TeamPlan, team: String) async throws
    /// 팀원이 올렸거나 고친 약속을 확인한다. 두 사람이 모두 확인한 것이라 바로 공개된다. plan은 내가 보고 확인한 내용이다: 그 사이 팀원이 또 고쳤으면 서버가 거절한다.
    /// 날짜를 맡은 약속이면 plan.day가 내가 고른 날이다. 맡긴 날들에 없는 날이면 서버가 거절한다.
    func approvePlan(_ plan: TeamPlan, team: String) async throws
    /// 약속을 내린다. 다른 팀에게 더 보이지 않고, 팀원에게는 서버가 알린다.
    func closePlan(team: String) async throws

    // 둘러보기와 신청 (2026-12-25 새 기획). 서버의 discovery_list, application_create·consent_decide·withdraw·list_mine에 맞춘 것이다.

    /// 이 팀이 공개한 약속에 맞는 팀들. 지역이 같고 1시간 넘게 겹치며, 서로 원하는 구성이 맞는 팀만 서버가 골라 준다
    /// (내가 있는 팀, 차단한 사람이 있는 팀, 그 시간에 이미 확정된 약속이 있는 팀은 뺀다). activities가 비어 있지 않으면 그 가운데 하나라도 하는 팀만 온다.
    /// next는 앞 묶음이 준 값이다. 거르는 조건을 바꾸면 버리고 처음부터 다시 부른다.
    func matchingTeams(team: String, activities: Set<MeetActivity>, next: String?) async throws -> MatchPage
    /// 우리 팀(team) 이름으로 상대 팀(other)에 신청한다. terms는 내가 보고 신청한 만남 조건이다: 그 사이 그 팀이 약속을 바꿨으면 서버가 changed로 거절한다.
    /// 신청한 나는 동의한 것이고, 팀원과 상대 팀 두 사람에게는 서버가 알린다. 이미 10곳에 보내 두었으면 full, 그 팀이 더는 받지 않으면 taken이다.
    func apply(to other: String, team: String, terms: TeamPlan) async throws -> TeamApplication
    /// 최근에 팀들이 가장 많이 고른 할 것과 고른 팀의 수. 많은 것부터 온다. 서버에 아직 없는 기능이다(2026-12-31 사용자: "최근 사용자들이 가장 많이 해둔 그런거").
    func popularActivities() async throws -> [PopularActivity]
    /// 신청에 동의하거나 거절한다. 네 명이 모두 동의하면 paying이 되고, 한 사람이라도 거절하면 끝난다. terms가 그 사이 바뀌었으면 changed로 거절한다.
    func answer(_ application: String, team: String, agrees: Bool, terms: TeamPlan) async throws -> TeamApplication
    /// 보낸 신청을 거둔다. 신청한 팀이면 누구나, 네 명이 모두 동의하기 전까지 할 수 있다.
    func withdraw(_ application: String, team: String) async throws
    /// 이 팀의 신청 목록(보낸 것과 받은 것)이 known과 달라지기를 기다렸다가 목록 전체를 돌려준다. 오래 걸리는 호출이고, 바뀌면 서버가 푸시 알림도 보낸다.
    func nextApplications(team: String, known: [TeamApplication]) async throws -> [TeamApplication]
    /// 네 명이 모두 동의한 약속에 내 몫 1만 원을 맡긴다. 네 명이 다 맡기면 약속이 확정되고 방이 열린다. 돈을 다루는 화면은 다음 단계(결제)에서 붙인다.
    func payDeposit(_ application: String, team: String) async throws -> MeetRoom
    /// 팀원이 자기 휴대폰에서 이 팀의 일을 바꾸기를 기다린다. 오래 걸리는 호출이고, 바뀌면 서버가 푸시 알림도 보낸다.
    func nextTeamChange(team: String) async throws -> TeamChange

    /// 방에 말을 올린다. 서버가 저장한 말을 돌려준다.
    /// id는 앱이 말마다 붙이는 번호이고, 다시 보낼 때도 같다. 저장은 됐는데 답만 끊긴 뒤 다시 보내면 상대에게 두 번 가므로,
    /// 서버는 같은 id가 또 오면 새로 저장하지 않고 처음 저장한 말을 돌려준다.
    func send(_ text: String, id: String, room: String) async throws -> RoomMessage
    /// 사진이나 음성을 올린다. 서버가 저장한 말을 돌려준다. 사진은 긴 쪽 1600픽셀까지, 음성은 1분까지다.
    func send(_ attachment: RoomAttachment, id: String, room: String) async throws -> RoomMessage
    /// 다른 사람이 새로 올린 말을 기다린다. known은 앱이 이미 가진 말의 id들이다.
    func nextMessage(room: String, known: Set<String>) async throws -> RoomMessage
    /// 오늘의 일상 사진을 올린다. 올리고 나면 다른 사람이 올린 것도 함께 돌려준다.
    func postMoment(_ photo: UIImage, room: String) async throws -> [RoomMoment]

    /// 뭐 할지 고른 것을 낸다. picks는 지금 내가 고른 것 전부다(바꿀 때도 전부 다시 낸다). 보기에 없는 것이 들어 있으면 보기에 더한다.
    /// 네 명이 다 골랐으면 서버가 가장 많이 고른 것으로 정해(MeetPlan.activity) 돌려주고, 만나는 날 전에 누가 바꾸면 다시 셈한다.
    func pickActivities(_ picks: Set<String>, room: String) async throws -> MeetPlan
    /// 만나는 날, 약속한 동네에서 부른다. 서버가 위치와 날짜를 확인한다. 위치를 못 얻었으면 nil을 보낸다.
    func checkIn(room: String, latitude: Double?, longitude: Double?) async throws -> MeetPlan
    /// 다른 사람이 뭐 할지 고르거나 체크인했을 때를 기다린다. 오래 걸리는 호출이다.
    func nextPlanChange(room: String) async throws -> MeetPlan

    /// 사람을 신고한다. 신고해도 상대에게 알리지 않는다.
    func report(person: String, reason: ReportReason, detail: String) async throws
    /// 사람을 차단한다. 서로 둘러보기에 나오지 않고, 그 사람이 있는 팀과 진행 중이던 신청은 서버가 끝낸다.
    func block(person: String) async throws
    func unblock(person: String) async throws
    /// 방에서 나간다. 팀 단위로 나가고(둘 다 나간다) 약속은 취소되고 방은 닫힌다. 맡긴 크레딧은 남은 시간에 따라 돌려준다(MeetPlan.refund).
    func leaveRoom(_ room: String) async throws
    /// 팀 사진과 이름을 고친다(2026-12-22). 두 사람 누구나 부를 수 있어서 고친 것만 보낸다. 서버는 edit에 없는 것을 그대로 둔다:
    /// name이 nil이면 이름은 그대로, photo는 그대로(same)·지움(removed)·새 사진(new, 1280픽셀 정사각형) 가운데 하나다.
    /// 처음 만들 때는 OnboardingService.saveTeam이 팀 프로필 전부를 저장한다.
    func updateTeam(_ edit: TeamEdit, team: String) async throws
    /// 팀을 그만둔다. 팀원에게는 서버가 알린다. 팀은 끝나지만, 이미 열린 방과 정한 약속·맡긴 크레딧은 그대로다(민준님 R2 Q3):
    /// 앱은 방이 닫힐 때까지 그 자리를 남겨 방에 들어갈 수 있게 한다.
    func leaveTeam(_ team: String) async throws
    /// 만남을 마친 뒤 "또 만나요"를 켜거나 끈다. 네 명이 모두 켜면 서버가 방을 다시 연다.
    func setWantsAgain(_ wants: Bool, room: String) async throws

    /// 질문 몇 개에 답한 것을 보고 자기소개 한 줄을 지어 준다 (민준님 저장소 이슈 29 "대화하며 프로필 생성").
    func draftBio(answers: [String]) async throws -> String

    /// 알림함 (2026-12-22). 서버가 쌓아 둔 알림을 새것부터 준다: 초대받음, 수락함, 팀이 생김, 초대가 끝남, 팀이 끝남,
    /// 약속이 올라옴·공개됨·내려감, 신청이 들어옴·팀원이 신청함·거절됨, 네 명이 모두 동의함, 매칭, 뭐 할지 정해짐. 알림마다 어느 팀(또는 초대)의 일인지(ReelNotice.target) 알려 주면 앱이 그 자리와 잇는다.
    /// 앱을 지웠다 깔아도 남아 있어야 하니 서버가 정본이다. 초대가 끝났다는 알림은 한 번만 보낸다(R2 Q1-A).
    func notices() async throws -> [ReelNotice]
    /// 알림을 읽음으로 표시한다. 다른 기기에서도 읽은 것으로 보인다.
    func markNoticesRead(_ ids: [String]) async throws
}

/// 서버 연결 전의 출시 빌드용. 가짜로 진행되는 일이 없도록 전부 막는다.
@MainActor
final class UnconnectedMeetService: MeetService {
    private var no: OnboardingFailure { .notConnected }
    func postPlan(_ plan: TeamPlan, team: String) async throws { throw no }
    func approvePlan(_ plan: TeamPlan, team: String) async throws { throw no }
    func closePlan(team: String) async throws { throw no }
    func matchingTeams(team: String, activities: Set<MeetActivity>, next: String?) async throws -> MatchPage { throw no }
    func apply(to other: String, team: String, terms: TeamPlan) async throws -> TeamApplication { throw no }
    func popularActivities() async throws -> [PopularActivity] { throw no }
    func answer(_ application: String, team: String, agrees: Bool, terms: TeamPlan) async throws -> TeamApplication { throw no }
    func withdraw(_ application: String, team: String) async throws { throw no }
    func nextApplications(team: String, known: [TeamApplication]) async throws -> [TeamApplication] { throw no }
    func payDeposit(_ application: String, team: String) async throws -> MeetRoom { throw no }
    func nextTeamChange(team: String) async throws -> TeamChange { throw no }
    func send(_ text: String, id: String, room: String) async throws -> RoomMessage { throw no }
    func send(_ attachment: RoomAttachment, id: String, room: String) async throws -> RoomMessage { throw no }
    func nextMessage(room: String, known: Set<String>) async throws -> RoomMessage { throw no }
    func postMoment(_ photo: UIImage, room: String) async throws -> [RoomMoment] { throw no }
    func pickActivities(_ picks: Set<String>, room: String) async throws -> MeetPlan { throw no }
    func checkIn(room: String, latitude: Double?, longitude: Double?) async throws -> MeetPlan { throw no }
    func nextPlanChange(room: String) async throws -> MeetPlan { throw no }
    func report(person: String, reason: ReportReason, detail: String) async throws { throw no }
    func block(person: String) async throws { throw no }
    func unblock(person: String) async throws { throw no }
    func leaveRoom(_ room: String) async throws { throw no }
    func updateTeam(_ edit: TeamEdit, team: String) async throws { throw no }
    func leaveTeam(_ team: String) async throws { throw no }
    func setWantsAgain(_ wants: Bool, room: String) async throws { throw no }
    func draftBio(answers: [String]) async throws -> String { throw no }
    func notices() async throws -> [ReelNotice] { throw no }
    func markNoticesRead(_ ids: [String]) async throws { throw no }
}

enum MeetBuild {
    @MainActor
    static func makeService() -> MeetService {
        #if DEBUG || REEL_DEMO
        DemoMeetService()
        #else
        UnconnectedMeetService()
        #endif
    }
}

extension Error {
    /// 화면에 보여 줄 말: 서버 연결 전이면 그렇다고, 아니면 넘겨받은 말.
    func meetMessage(_ fallback: String) -> String {
        onboardingFailure == .notConnected ? OnboardingFailure.notConnected.message : fallback
    }
}
