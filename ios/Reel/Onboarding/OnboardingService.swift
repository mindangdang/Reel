import SwiftUI

// 온보딩에서 서버(또는 외부 서비스)와 닿는 일을 한곳에 모은 약속.
// 화면은 이 약속만 부르고, 누가 실제로 처리하는지는 모른다. 그래서 서버를 붙일 때 화면을 다시 쓰지 않아도 된다.
//
//   개발·시연 빌드(DEBUG 또는 REEL_DEMO): DemoOnboardingService. 잠깐 기다린 뒤 가짜로 성공한다.
//   출시 빌드(Release): UnconnectedOnboardingService. 모든 요청을 "아직 연결되지 않음"으로 막는다.
//
// 서버를 붙일 때는 이 약속을 지키는 새 서비스를 만들어 OnboardingBuild.makeService()에서 돌려주면 된다.

enum OnboardingFailure: Error, Equatable {
    /// 아직 서버에 연결되지 않은 빌드
    case notConnected
    /// 연결 문제 등으로 실패. 다시 시도할 수 있다.
    case failed
    /// 인증번호가 다름
    case wrongCode
    /// 만 19세 미만
    case underage
    /// 얼굴 확인을 통과하지 못함
    case rejected
    /// 팀을 하려던 친구가 그 사이 다른 사람과 팀이 됨
    case taken
    /// 초대가 끝남(마감·취소·7일 지남). 받은 초대는 waitForInviterChoice가, 내가 보낸 초대는 nextAcceptance가 던진다.
    case inviteEnded(InviteEnd)
}

/// 초대가 끝난 까닭 (2026-12-21 민준님 R2 Q1-A). 초대는 7일 동안 열려 있고, 끝날 때 남은 사람에게 한 번 알린다.
/// 첫 팀이 생긴 것만으로는 끝나지 않는다: 초대한 사람은 같은 초대에서 팀을 더 만들 수 있다.
enum InviteEnd: String, Equatable {
    /// 초대한 사람이 팀원 고르기를 마쳤다
    case closed
    /// 초대한 사람이 초대를 취소했다
    case cancelled
    /// 7일 동안 팀이 정해지지 않았다
    case expired
}

/// AI 프로필 사진 결과. kept는 본인 확인 사진과 같은 사람으로 판정된 것, dropped는 얼굴이 달라져서 버린 장수.
struct AIPhotoResult {
    var kept: [UIImage]
    var dropped: Int
}

/// PASS 본인인증이 알려 주는 값. 이름도 받지만 앱에서는 쓰지 않는다(상대에게는 닉네임만 보인다).
struct PassIdentity: Equatable {
    var age: Int
    var gender: Gender?
    /// 숫자만
    var phone: String?
}

@MainActor
protocol OnboardingService: AnyObject {
    /// 로그인(또는 가입 시작). 이미 가입한 계정이면 참.
    func signIn(with provider: AuthProvider) async throws -> Bool
    /// 인증번호 문자를 보낸다. phone은 국가 번호를 붙인 번호.
    func sendCode(to phone: String) async throws
    /// 인증번호를 확인한다. 다르면 wrongCode.
    func checkCode(_ code: String, for phone: String) async throws
    /// PASS 본인인증. 만 나이를 돌려준다. 19세 미만이면 underage.
    func verifyIdentity() async throws -> PassIdentity
    /// 얼굴 사진으로 본인 확인. 통과하지 못하면 rejected.
    func checkFace(_ photo: UIImage) async throws
    /// 주소록에서 고른 번호가 이미 가입한 회원이면 그 프로필. 연락처 검색을 허용한 회원만 돌려줘야 한다.
    func member(forPhoneKey key: String) -> ReelMember?
    /// 친구들에게 초대를 보낸다. 번호마다 서버가 보내는 길이 다르다 (2026-12-18 사용자 요청):
    ///   · 아직 가입하지 않은 번호 → 문자. 예: "○○ 님이 Reel 팀원으로 초대했어요. 아래 링크를 눌러 함께해요. https://…(초대 링크)"
    ///   · 이미 가입한 번호 → 앱 푸시 알림. 누르면 앱이 열리고 "○○ 님이 팀원으로 초대했어요" 화면(AppStore.pendingInvite)이 뜬다.
    /// 이미 보낸 번호로 다시 부르면 초대를 다시 보낸다("초대 다시 보내기", 2026-12-19 사용자 요청). 앱은 정해진 간격
    /// (TeamFlowView.resendGap, 3분)이 지나야 다시 누를 수 있게 하지만, 서버도 번호마다 같은 간격을 지켜야 한다.
    func sendInvites(to phones: [String]) async throws
    /// 초대 링크의 토큰으로 초대한 친구를 찾는다.
    func inviter(token: String, nameHint: String?) -> OnboardingInviter?
    /// 얼굴은 그대로 두고 배경·조명·구도·옷차림 분위기만 바꾼 사진을 만들고, 본인 확인 사진과 비교해 달라진 결과는 버린다.
    func makeAIPhotos(from original: UIImage) async throws -> AIPhotoResult
    /// 관심사를 고른 사람 수. 모르면 nil이고 화면은 숫자를 숨긴다.
    func interestPeople(for id: String) -> Int?
    /// 적은 프로필을 서버에 저장하고 프로필 카드를 준비한다. 완성 카드 바로 앞의 "만들고 있어요" 화면이 이 일을 기다린다.
    func saveProfile(_ model: OnboardingModel) async throws
    /// 가입을 저장한다. 이미 한 팀이 된 친구가 있으면 돌려준다. 같은 계정이 다시 불러도 계정이 또 생기지 않아야 한다.
    /// 초대 링크로 가입한 사람은 가입이 곧 수락이다. 초대한 친구가 아직 팀원을 고르지 않았으면 nil을 돌려주고,
    /// 앱은 "○○ 님이 팀을 정하면 알려 드릴게요" 화면에서 waitForInviterChoice를 기다린다.
    func register(_ model: OnboardingModel) async throws -> OnboardingTeammate?
    /// 내가 보낸 초대에 새로 수락한 친구가 생길 때까지 기다렸다가 그 친구의 번호(sendInvites에 넘긴 그대로)를 돌려준다.
    /// 번호는 국제 표준 형식(E.164, 예: +821012345678)이다.
    /// known은 앱이 이미 알고 있어서 다시 받을 필요가 없는 번호들이다(이미 수락한 친구, 다른 팀이 되어 목록에서 빠진 친구).
    /// 다른 팀이 된 친구와 초대를 거절한 친구는 돌려주지 않는다. 수락해도 바로 팀이 되지 않는다 (2026-12-19 사용자 결정):
    /// 수락한 친구들이 화면에서 켜지고, 초대한 사람이 그중 한 명을 고른다(chooseTeammate).
    /// 오래 기다리는 호출이다. 화면을 떠나면 앱이 작업을 취소하니, 취소되면 바로 멈춰야 한다(waitForInviterChoice도 같다).
    /// 이 초대로 팀이 되지 않은 채 7일이 지나면 inviteEnded(.expired)를 던진다. 앱은 "초대 기간이 끝났어요" 화면을 보여 준다.
    /// 친구가 모두 답한 뒤에도 앱은 이 호출로 기다린다(새 수락은 없으니 끝날 때 던지기만 하면 된다). 남은 번호가 없다고 바로 돌아오면 안 된다.
    func nextAcceptance(excluding known: Set<String>) async throws -> String
    /// 내 초대를 거절한 친구가 새로 생길 때까지 기다렸다가 그 친구의 번호를 돌려준다 (2026-12-20). known은 앱이 이미 거절로 아는 번호들이다.
    /// 수락했다가 수락을 취소한 친구(withdrawAcceptance, R2 Q2-B)도 여기로 알려 준다: 다시 함께하려면 새 초대가 필요하니 앱은 거절과 똑같이 보여 준다.
    /// 그래서 known에는 수락한 친구가 들어 있지 않다. 오래 기다리는 호출이고, 취소되면 바로 멈춰야 한다.
    /// 거절을 알리지 않는 서버라면 끝없이 기다리면 된다(기본 동작).
    func nextDecline(excluding known: Set<String>) async throws -> String
    /// 수락한 친구 가운데 한 명을 골라 팀을 만든다. 그 사이 그 친구가 다른 팀이 됐으면 taken.
    /// 고르지 않은 친구들에게는 바로 알리지 않는다(2026-12-21 민준님 R2 Q1-A): 그 친구들은 계속 기다리고,
    /// 초대가 끝날 때(고르기 마감·취소·7일 지남) 한 번 알린다(waitForInviterChoice가 inviteEnded를 던진다).
    func chooseTeammate(phone: String) async throws -> OnboardingTeammate
    /// 앱 알림으로 받은 초대에 답한다. 수락하면 초대한 친구의 화면에서 내가 켜진다.
    /// 거절하면 초대한 친구의 화면에 "어렵대요"로 보이고, 다시 함께하려면 새 초대가 필요하다(R2 Q2-B).
    func answerInvite(token: String, accept: Bool) async throws
    /// 내가 수락한 초대의 결과를 기다린다. 초대한 친구가 나를 고르면 그 친구를 돌려준다.
    /// 초대한 친구가 다른 사람을 골라도 초대가 열려 있는 동안은 계속 기다린다. 초대가 끝나면 inviteEnded(까닭)를 던진다.
    /// (예전 서버처럼 taken을 던지면 앱은 마감(closed)으로 본다.)
    func waitForInviterChoice(token: String) async throws -> OnboardingTeammate
    /// 팀이 되기 전에 수락을 취소한다(R2 Q2-B). 초대한 친구의 화면에서 내가 빠진다. 다시 함께하려면 새 초대가 필요하다.
    func withdrawAcceptance(token: String) async throws
    /// 내가 보낸 초대를 모두 취소한다. phones는 sendInvites에 넘긴 번호들이다.
    /// 아직 답하지 않은 친구의 초대 링크는 더 열리지 않고, 이미 수락한 친구에게는 "초대를 취소했어요"라고 한 번 알린다.
    func cancelInvites(phones: [String]) async throws
    /// 팀 프로필(이름·소개·팀 사진)을 저장한다. 사진은 넣지 않아도 된다(nil). 나중에 고치는 것은 MeetService.updateTeam이다.
    func saveTeam(_ team: TeamProfile) async throws
    /// 팀원이 이미 골라 둔 되는 날. 아직 고르지 않았으면 비어 있다.
    /// 날짜는 이 기기의 시간대에서 그날 0시(Calendar.current.startOfDay)로 맞춰서 준다. 화면이 그 값과 같은지로 견준다.
    /// 서버에는 시각 없이 날짜만(yyyy-MM-dd) 두고, 여기서 기기 시간대의 0시로 바꾸면 된다.
    func teammateDays() async throws -> Set<Date>
    /// "넷이서 뭐 하고 놀까요?" 화면의 추천 목록. 두 사람의 관심사·성향을 AI가 분석해서 우리 팀에 맞는 활동을 골라 준다
    /// (2026-12-19 사용자 요청, 서버에서 구현). 비어 있거나 실패하면 앱은 기본 보기(TeamPlan.basicIdeas)를 보여 준다.
    /// 첫 번째 추천은 입력칸의 예시("예: ○○")로도 쓰이니, 가장 잘 맞는 것을 맨 앞에 둔다.
    func activityIdeas() async throws -> [TeamActivity]
    /// 초대받아 들어온 팀원이 자기 되는 날만 먼저 올린다. 첫 약속은 호스트(초대한 사람)가 정하므로, 팀원은 이것만 보낸다.
    func saveMyDays(_ days: Set<Date>) async throws
    /// 호스트가 첫 약속을 올릴 때까지 기다렸다가, 올린 팀 이름과 약속을 돌려준다. 이때부터 팀원도 "수정하기"로 고칠 수 있다.
    func waitForHostPlan() async throws -> HostPlan
    /// 약속(되는 날·하고 싶은 것·대략적인 장소)을 올린다. 이때부터 상대 팀 찾기가 시작되고, 찾으면 서버가 푸시 알림을 보낸다.
    /// plan.days도 기기 시간대의 그날 0시다. 보낼 때는 날짜만(yyyy-MM-dd) 보내는 것이 안전하다.
    /// 이미 올린 팀이 다시 부르면("수정하기") 올린 약속을 새 것으로 바꾸고, 그 약속으로 다시 찾는다.
    func savePlan(_ plan: TeamPlan) async throws
    /// 상대 팀을 찾을 때까지 걸릴 것으로 보이는 시간(초). "팀을 찾고 있어요" 화면에 "예상 대기 시간 약 2일"처럼 보여 준다
    /// (2026-12-19 사용자 요청: 가능하면). 서버가 어림할 수 없으면 nil을 주고, 그러면 화면은 이 줄을 숨긴다.
    func expectedMatchWait() async throws -> TimeInterval?
    /// 내 팀원의 프로필 카드. "팀을 찾고 있어요" 화면에서 팀원 얼굴을 누르면 보여 준다.
    /// name이 비어 있거나 photo가 없으면 앱이 이미 알고 있는 이름과 사진을 쓴다.
    func teammateProfile() async throws -> ProfileCardInfo
    /// 계정을 지운다.
    func deleteAccount()
}

extension OnboardingService {
    /// 거절을 따로 알리지 않는 서비스의 기본 동작: 답이 오지 않는다.
    func nextDecline(excluding known: Set<String>) async throws -> String {
        try await Task.sleep(for: .seconds(86_400))
        throw OnboardingFailure.failed
    }
    /// 아직 서버에 없는 일의 기본 동작: 연결 전 실패.
    func withdrawAcceptance(token: String) async throws { throw OnboardingFailure.notConnected }
    func cancelInvites(phones: [String]) async throws { throw OnboardingFailure.notConnected }
}

/// 서버 연결 전의 출시 빌드용. 가짜로 성공하는 일이 없도록 전부 막는다.
@MainActor
final class UnconnectedOnboardingService: OnboardingService {
    func signIn(with provider: AuthProvider) async throws -> Bool { throw OnboardingFailure.notConnected }
    func sendCode(to phone: String) async throws { throw OnboardingFailure.notConnected }
    func checkCode(_ code: String, for phone: String) async throws { throw OnboardingFailure.notConnected }
    func verifyIdentity() async throws -> PassIdentity { throw OnboardingFailure.notConnected }
    func checkFace(_ photo: UIImage) async throws { throw OnboardingFailure.notConnected }
    func member(forPhoneKey key: String) -> ReelMember? { nil }
    func sendInvites(to phones: [String]) async throws { throw OnboardingFailure.notConnected }
    func inviter(token: String, nameHint: String?) -> OnboardingInviter? { nil }
    func makeAIPhotos(from original: UIImage) async throws -> AIPhotoResult { throw OnboardingFailure.notConnected }
    func interestPeople(for id: String) -> Int? { nil }
    func saveProfile(_ model: OnboardingModel) async throws { throw OnboardingFailure.notConnected }
    func register(_ model: OnboardingModel) async throws -> OnboardingTeammate? { throw OnboardingFailure.notConnected }
    func nextAcceptance(excluding known: Set<String>) async throws -> String { throw OnboardingFailure.notConnected }
    func nextDecline(excluding known: Set<String>) async throws -> String { throw OnboardingFailure.notConnected }
    func chooseTeammate(phone: String) async throws -> OnboardingTeammate { throw OnboardingFailure.notConnected }
    func answerInvite(token: String, accept: Bool) async throws { throw OnboardingFailure.notConnected }
    func waitForInviterChoice(token: String) async throws -> OnboardingTeammate { throw OnboardingFailure.notConnected }
    func saveTeam(_ team: TeamProfile) async throws { throw OnboardingFailure.notConnected }
    func teammateDays() async throws -> Set<Date> { throw OnboardingFailure.notConnected }
    func activityIdeas() async throws -> [TeamActivity] { throw OnboardingFailure.notConnected }
    func saveMyDays(_ days: Set<Date>) async throws { throw OnboardingFailure.notConnected }
    func waitForHostPlan() async throws -> HostPlan { throw OnboardingFailure.notConnected }
    func savePlan(_ plan: TeamPlan) async throws { throw OnboardingFailure.notConnected }
    func expectedMatchWait() async throws -> TimeInterval? { throw OnboardingFailure.notConnected }
    func teammateProfile() async throws -> ProfileCardInfo { throw OnboardingFailure.notConnected }
    func deleteAccount() {}
}

/// 빌드 종류에 따라 서비스를 고른다. 시연 서비스의 코드는 출시 빌드에 아예 들어가지 않는다.
enum OnboardingBuild {
    #if DEBUG || REEL_DEMO
    static let isDemo = true
    #else
    static let isDemo = false
    #endif

    @MainActor
    static func makeService() -> OnboardingService {
        #if DEBUG || REEL_DEMO
        DemoOnboardingService()
        #else
        UnconnectedOnboardingService()
        #endif
    }
}

extension OnboardingFailure {
    /// 화면에 보여 줄 말. 단계마다 다른 말이 필요하면 화면에서 먼저 고르고, 나머지는 이것을 쓴다.
    var message: String {
        switch self {
        case .notConnected: tr("아직 서버에 연결되지 않은 빌드예요.")
        default: tr("연결이 불안정해요. 다시 눌러 주세요.")
        }
    }
}

extension Error {
    /// 서비스가 던진 실패. 모르는 오류는 다시 시도할 수 있는 실패로 본다.
    var onboardingFailure: OnboardingFailure { self as? OnboardingFailure ?? .failed }
}

extension OnboardingModel {
    /// 시연 빌드에서 버튼을 길게 누르면 고를 수 있는 실패 상황. 고르면 다음 요청 한 번이 그 실패로 끝난다.
    /// 출시 빌드에서는 늘 비어 있다.
    /// 시연 빌드에서 "아직 가입할 수 없어요" 화면의 버튼을 길게 누르면 미성년 기록을 지울 수 있다. 출시 빌드에서는 비어 있다.
    func demoClearUnderage(run: @escaping () -> Void) -> [(String, () -> Void)] {
        #if DEBUG || REEL_DEMO
        return [("미성년 기록 지우기", { self.clearUnderageRecord(); run() })]
        #else
        return []
        #endif
    }

    func demoChoices(_ items: [(String, OnboardingFailure)], run: @escaping () -> Void) -> [(String, () -> Void)] {
        #if DEBUG || REEL_DEMO
        guard let demo = service as? DemoOnboardingService else { return [] }
        return items.map { item in (item.0, { demo.forced = item.1; run() }) }
        #else
        return []
        #endif
    }
}
