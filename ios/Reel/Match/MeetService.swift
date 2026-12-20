import SwiftUI

// 약속을 올린 뒤의 일: 후보 팀 받기 → 각자 투표 → 서로 고르면 네 명 방 → 약속 정하기 → 크레딧 예치 → 만나서 체크인.
// 민준님 명세(docs/migration/01_PRODUCT_SPEC.md 2.3 Team Matching)의 순서를 화면으로 옮긴 것이다 (2026-12-20).
// 화면은 이 약속(MeetService)만 부르고, 실제 처리는 서버를 붙일 때 새 서비스가 맡는다.
//
//   개발·시연 빌드(DEBUG 또는 REEL_DEMO): DemoMeetService. 잠깐 기다린 뒤 가짜로 진행한다.
//   출시 빌드(Release): UnconnectedMeetService. 모든 요청을 "아직 연결되지 않음"으로 막는다.
//
// 실패는 OnboardingFailure를 그대로 쓴다(notConnected, failed).

/// 상대 팀의 한 사람. 사진은 두 팀이 서로 고르기 전까지 서버가 주지 않는다(nil).
struct MatchPerson: Identifiable, Equatable {
    let id: String
    var name: String
    var age: Int
    var bio: String
    /// 관심사
    var tags: [String]
    var photo: UIImage?
    var colorIndex: Int
}

/// 후보로 온 상대 팀
struct CandidateTeam: Identifiable, Equatable {
    let id: String
    var name: String
    var intro: String
    var members: [MatchPerson]
    /// 두 팀이 모두 되는 날 (기기 시간대의 그날 0시)
    var days: [Date]
    /// 상대 팀이 하고 싶다고 적은 것
    var activities: [String]
    /// 대략적인 동네
    var area: String
    /// 서버가 적어 준 "왜 잘 맞는지" 한 줄. 없으면 그 줄을 숨긴다.
    var reason: String?
}

/// 한 번에 받는 후보 묶음. 후보는 세 팀까지이고(서버 정책값), 마감까지 고르지 않으면 이번 묶음은 닫힌다.
/// teams가 비어 있으면 이번에는 맞는 팀이 없었다는 뜻이다.
struct CandidateRound: Equatable {
    var teams: [CandidateTeam]
    var deadline: Date
    static let limit = 3
}

/// 투표가 끝난 뒤의 결과
enum MatchOutcome: Equatable {
    /// 두 팀 네 명이 모두 서로를 골라서 방이 열렸다.
    case matched(MeetRoom)
    /// 이번에는 이어지지 않았다. 크레딧은 줄지 않고, 다음 후보를 기다린다.
    case missed
}

/// 방에 올라온 말. sender는 사람의 id이고 내 것은 MeetRoom.me다.
struct RoomMessage: Identifiable, Equatable {
    let id: String
    var sender: String
    var text: String
    var date: Date
}

/// 방의 "오늘의 질문". 네 명이 모두 답하면 서로의 답이 보인다(먼저 답한 사람의 답을 보고 따라 쓰지 않게).
/// 만나기 전에 온라인에서 먼저 친해지는 장치다 (민준님 저장소 이슈 49).
struct DailyQuestion: Equatable {
    var text: String
    /// 사람 id → 답
    var answers: [String: String] = [:]
}

/// 방에 올린 "오늘의 일상" 사진 한 장. 하루에 한 사람이 한 장 올린다.
struct RoomMoment: Identifiable, Equatable {
    var id: String { person }
    var person: String
    var photo: UIImage?
    var caption: String
}

/// 네 명이 함께 정하는 약속. 누가 고치면 version이 올라가고 동의를 처음부터 다시 받는다.
struct MeetPlan: Equatable {
    /// 기기 시간대의 그날 0시
    var day: Date
    /// 만나는 시각(0…23시)과 분
    var hour = 19
    var minute = 0
    var place: String
    var activity: String
    var version = 1
    /// 제안한 사람
    var proposer: String
    /// 동의한 사람, 크레딧을 맡긴 사람, 만나서 체크인한 사람
    var agreed: Set<String> = []
    var deposited: Set<String> = []
    var checkedIn: Set<String> = []
    /// 한 사람이 맡기는 크레딧. 체크인하면 돌려받는다. 실제 돈은 쓰지 않는다(민준님 명세 D-08).
    static let deposit = 20
    /// 체크인하면 받는 크레딧
    static let reward = 30
    static let placeLimit = 30

    /// 만나는 때
    var date: Date { Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: day) ?? day }
}

/// 두 팀 네 명의 방. 열린 뒤 48시간 동안 대화하며 약속을 정한다.
struct MeetRoom: Identifiable, Equatable {
    let id: String
    /// 상대 팀. 방이 열렸으므로 사진이 들어 있다.
    var other: CandidateTeam
    var openedAt: Date
    var closesAt: Date
    var messages: [RoomMessage] = []
    var question: DailyQuestion?
    var moments: [RoomMoment] = []
    var plan: MeetPlan?
    /// 방이 닫힌 까닭. 닫히지 않았으면 nil.
    var closed: Closed?
    /// 만남을 마친 뒤 "또 만나요"를 눌렀는지
    var wantsAgain = false
    /// 만남을 마치고 크레딧을 이미 돌려받았는지 (화면에서 두 번 더하지 않게)
    var isSettled = false

    enum Closed: Equatable {
        /// 시간이 다 됐다.
        case expired
        /// 상대 팀이 나갔다.
        case otherLeft
    }

    /// 방에서 나와 내 팀원을 가리키는 id
    static let me = "me"
    static let mate = "mate"
    /// 방이 열려 있는 시간
    static let hours = 48

    /// 방의 네 사람 id (나, 팀원, 상대 두 명)
    var everyone: [String] { [Self.me, Self.mate] + other.members.map(\.id) }
    var isMeetingDone: Bool { plan.map { Set(everyone).isSubset(of: $0.checkedIn) } ?? false }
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

// 한 사람이 팀을 네 개까지 가질 수 있어서(D-03), 팀에 딸린 일(후보·투표·팀 그만두기)은 어느 팀의 일인지 `team`으로 넘긴다.
// 지금 앱은 서버의 팀 번호가 없어서 앱이 만든 자리 번호(TeamSlot.id)를 넘긴다. 서버가 붙으면 서버의 팀 번호로 바꾼다.
// 아직 규격에 없는 것(서버를 붙일 때 정할 것): 방이 닫히거나(상대가 나감·시간 만료) 약속한 날이 지났을 때의 소식을 받는 호출,
// 크레딧 잔액과 기록을 서버에서 받아 오는 호출. 지금 화면은 잔액을 앱 안에서만 셈한다.
@MainActor
protocol MeetService: AnyObject {
    /// 다음 후보 묶음이 올 때까지 기다린다. 오래 걸리는 호출이고, 화면을 떠나 취소되면 바로 멈춰야 한다.
    /// 준비되면 서버가 푸시 알림도 보낸다. teams가 비어 있으면 "이번에는 맞는 팀이 없었다"는 뜻이다.
    func nextRound(team: String) async throws -> CandidateRound
    /// 내 투표를 낸다. picks는 만나고 싶은 팀의 id이고 비어 있어도 된다("이번엔 넘어가기").
    /// 한 번 내면 이번 묶음에서는 바꿀 수 없다.
    func submitVote(_ picks: Set<String>, team: String) async throws
    /// 팀원이 투표를 낼 때까지 기다렸다가 팀원이 고른 팀들을 돌려준다. 이미 냈으면 바로 돌려준다.
    func teammateVote(team: String) async throws -> Set<String>
    /// 이번 묶음의 결과를 기다린다. 우리 둘이 같은 팀을 골랐고 그 팀 둘도 우리를 골랐으면 방이 열린다.
    func roundResult(team: String) async throws -> MatchOutcome

    /// 방에 말을 올린다. 서버가 저장한 말을 돌려준다.
    func send(_ text: String, room: String) async throws -> RoomMessage
    /// 다른 사람이 새로 올린 말을 기다린다. known은 앱이 이미 가진 말의 id들이다.
    func nextMessage(room: String, known: Set<String>) async throws -> RoomMessage
    /// 오늘의 질문에 답한다. 답이 반영된 질문을 돌려준다(네 명이 다 답했으면 서로의 답이 들어 있다).
    func answer(_ text: String, room: String) async throws -> DailyQuestion
    /// 오늘의 일상 사진을 올린다. 올리고 나면 다른 사람이 올린 것도 함께 돌려준다.
    func postMoment(_ photo: UIImage, room: String) async throws -> [RoomMoment]

    /// 약속을 제안하거나 고친다. 제안한 사람은 동의한 것으로 친다.
    func propose(_ plan: MeetPlan, room: String) async throws -> MeetPlan
    /// 지금 약속에 동의한다.
    func agree(room: String) async throws -> MeetPlan
    /// 네 명이 모두 동의한 약속에 크레딧을 맡긴다(MeetPlan.deposit). 크레딧이 모자라면 failed.
    func deposit(room: String) async throws -> MeetPlan
    /// 만나는 날, 약속 장소 근처에서 부른다. 서버가 위치와 날짜를 확인한다. 위치를 못 얻었으면 nil을 보낸다.
    func checkIn(room: String, latitude: Double?, longitude: Double?) async throws -> MeetPlan
    /// 다른 사람이 약속을 바꾸거나 동의·예치·체크인했을 때를 기다린다. 오래 걸리는 호출이다.
    func nextPlanChange(room: String) async throws -> MeetPlan

    /// 사람을 신고한다. 신고해도 상대에게 알리지 않는다.
    func report(person: String, reason: ReportReason, detail: String) async throws
    /// 사람을 차단한다. 서로 다시 후보로 만나지 않는다.
    func block(person: String) async throws
    func unblock(person: String) async throws
    /// 방에서 나간다. 팀 단위로 나가고(둘 다 나간다) 방은 닫힌다. 맡긴 크레딧의 처리는 서버 규칙을 따른다.
    func leaveRoom(_ room: String) async throws
    /// 팀을 그만둔다. 팀원에게는 서버가 알린다.
    func leaveTeam(_ team: String) async throws
    /// 만남을 마친 뒤 "또 만나요"를 켜거나 끈다. 네 명이 모두 켜면 서버가 방을 다시 연다.
    func setWantsAgain(_ wants: Bool, room: String) async throws

    /// 질문 몇 개에 답한 것을 보고 자기소개 한 줄을 지어 준다 (민준님 저장소 이슈 29 "대화하며 프로필 생성").
    func draftBio(answers: [String]) async throws -> String
}

/// 서버 연결 전의 출시 빌드용. 가짜로 진행되는 일이 없도록 전부 막는다.
@MainActor
final class UnconnectedMeetService: MeetService {
    private var no: OnboardingFailure { .notConnected }
    func nextRound(team: String) async throws -> CandidateRound { throw no }
    func submitVote(_ picks: Set<String>, team: String) async throws { throw no }
    func teammateVote(team: String) async throws -> Set<String> { throw no }
    func roundResult(team: String) async throws -> MatchOutcome { throw no }
    func send(_ text: String, room: String) async throws -> RoomMessage { throw no }
    func nextMessage(room: String, known: Set<String>) async throws -> RoomMessage { throw no }
    func answer(_ text: String, room: String) async throws -> DailyQuestion { throw no }
    func postMoment(_ photo: UIImage, room: String) async throws -> [RoomMoment] { throw no }
    func propose(_ plan: MeetPlan, room: String) async throws -> MeetPlan { throw no }
    func agree(room: String) async throws -> MeetPlan { throw no }
    func deposit(room: String) async throws -> MeetPlan { throw no }
    func checkIn(room: String, latitude: Double?, longitude: Double?) async throws -> MeetPlan { throw no }
    func nextPlanChange(room: String) async throws -> MeetPlan { throw no }
    func report(person: String, reason: ReportReason, detail: String) async throws { throw no }
    func block(person: String) async throws { throw no }
    func unblock(person: String) async throws { throw no }
    func leaveRoom(_ room: String) async throws { throw no }
    func leaveTeam(_ team: String) async throws { throw no }
    func setWantsAgain(_ wants: Bool, room: String) async throws { throw no }
    func draftBio(answers: [String]) async throws -> String { throw no }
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
