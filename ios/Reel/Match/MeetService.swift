import SwiftUI

// 약속을 올린 뒤의 일: 후보 팀 받기 → 각자 투표 → 서로 고르면 네 명 방(날짜·시간·동네는 이미 잡혀 있다) → 뭐 할지 고르기 → 만나서 체크인.
// 처음에는 민준님 명세(docs/migration/01_PRODUCT_SPEC.md 2.3 Team Matching)의 순서였다(방에서 약속 제안 → 네 명 동의 → 크레딧 맡기기).
// 2026-12-20 성빈·민준 합의(매칭 = 약속 확정)와 2026-12-22 사용자 결정("우리가 이미 약속 시간까지 다 잡아주고 그냥 뭐 할지만 정하는 형식")으로 그 세 단계를 없앴다.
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
    /// 그 팀이 넣은 팀 사진. 없으면(nil) 채팅방에서 두 사람의 얼굴이 겹쳐 보인다. 얼굴이 담겨 있을 수 있으니 멤버 사진과 같은 때에 준다.
    var photo: UIImage?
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
    /// 두 팀 네 명이 모두 서로를 골라서 방이 열렸다. 약속(날짜·시간·동네)이 잡혀 있다.
    case matched(MeetRoom)
    /// 이번에는 이어지지 않았다. 크레딧은 줄지 않고, 다음 후보를 기다린다.
    case missed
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
    /// 한 사람이 맡기는 크레딧. 약속을 올려 매칭을 시작할 때 맡기고, 만나서 체크인하면 돌려받는다. 실제 돈은 쓰지 않는다(민준님 명세 D-08).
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

// 한 사람이 팀을 네 개까지 가질 수 있어서(D-03), 팀에 딸린 일(후보·투표·팀 그만두기)은 어느 팀의 일인지 `team`으로 넘긴다.
// 지금 앱은 서버의 팀 번호가 없어서 앱이 만든 자리 번호(TeamSlot.id)를 넘긴다. 서버가 붙으면 서버의 팀 번호로 바꾼다.
// 아직 규격에 없는 것(서버를 붙일 때 정할 것): 방이 닫히거나(상대가 나감) 약속한 날이 지났을 때의 소식을 받는 호출,
// 크레딧 잔액과 기록을 서버에서 받아 오는 호출(지금 화면은 잔액을 앱 안에서만 셈한다),
// 이미 열린 방에서 상대 팀이 팀 사진이나 이름을 바꿨을 때와 팀원이 우리 팀 것을 바꿨을 때의 소식.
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
    /// 사람을 차단한다. 서로 다시 후보로 만나지 않는다.
    func block(person: String) async throws
    func unblock(person: String) async throws
    /// 방에서 나간다. 팀 단위로 나가고(둘 다 나간다) 약속은 취소되고 방은 닫힌다. 맡긴 크레딧은 남은 시간에 따라 돌려준다(MeetPlan.refund).
    func leaveRoom(_ room: String) async throws
    /// 팀 사진과 이름을 고친다(2026-12-22). 두 사람 누구나 부를 수 있어서 고친 것만 보낸다. 서버는 edit에 없는 것을 그대로 둔다:
    /// name이 nil이면 이름은 그대로, photo는 그대로(same)·지움(removed)·새 사진(new, 640픽셀 정사각형) 가운데 하나다.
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
    /// 후보 도착, 매칭, 뭐 할지 정해짐. 알림마다 어느 팀(또는 초대)의 일인지(ReelNotice.target) 알려 주면 앱이 그 자리와 잇는다.
    /// 앱을 지웠다 깔아도 남아 있어야 하니 서버가 정본이다. 초대가 끝났다는 알림은 한 번만 보낸다(R2 Q1-A).
    func notices() async throws -> [ReelNotice]
    /// 알림을 읽음으로 표시한다. 다른 기기에서도 읽은 것으로 보인다.
    func markNoticesRead(_ ids: [String]) async throws
}

/// 서버 연결 전의 출시 빌드용. 가짜로 진행되는 일이 없도록 전부 막는다.
@MainActor
final class UnconnectedMeetService: MeetService {
    private var no: OnboardingFailure { .notConnected }
    func nextRound(team: String) async throws -> CandidateRound { throw no }
    func submitVote(_ picks: Set<String>, team: String) async throws { throw no }
    func teammateVote(team: String) async throws -> Set<String> { throw no }
    func roundResult(team: String) async throws -> MatchOutcome { throw no }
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
