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
    /// 친구들에게 초대를 보낸다.
    func sendInvites(to phones: [String]) async throws
    /// 초대 링크의 토큰으로 초대한 친구를 찾는다.
    func inviter(token: String, nameHint: String?) -> OnboardingInviter?
    /// 얼굴은 그대로 두고 배경·조명·구도·옷차림 분위기만 바꾼 사진을 만들고, 본인 확인 사진과 비교해 달라진 결과는 버린다.
    func makeAIPhotos(from original: UIImage) async throws -> AIPhotoResult
    /// 관심사를 고른 사람 수. 모르면 nil이고 화면은 숫자를 숨긴다.
    func interestPeople(for id: String) -> Int?
    /// 가입을 저장한다. 이미 한 팀이 된 친구가 있으면 돌려준다.
    func register(_ model: OnboardingModel) async throws -> OnboardingTeammate?
    /// 계정을 지운다.
    func deleteAccount()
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
    func register(_ model: OnboardingModel) async throws -> OnboardingTeammate? { throw OnboardingFailure.notConnected }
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
