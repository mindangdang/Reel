import SwiftUI

// Onboarding uses the live server by default. An explicit demo build or launch injects fixtures.

enum OnboardingFailure: Error, Equatable {
    /// 아직 서버에 연결되지 않은 빌드
    case notConnected
    /// 연결 문제 등으로 실패. 다시 시도할 수 있다.
    case failed
    /// 만 19세 미만
    case underage
    /// 얼굴 확인을 통과하지 못함
    case rejected
    case pending
    case wrongCode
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

enum OnboardingBuild {
    static var isDemo: Bool {
        #if REEL_DEMO
        true
        #elseif DEBUG
        ProcessInfo.processInfo.arguments.contains("-reel-demo")
        #else
        false
        #endif
    }

    @MainActor
    static func makeService() -> OnboardingService {
        #if DEBUG || REEL_DEMO
        if isDemo { return DemoOnboardingService() }
        #endif
        let backend = (try? ReelConfiguration.configured()).map(ReelBackend.init(configuration:))
        return LiveOnboardingService(backend: backend)
    }
}

extension OnboardingFailure {
    /// 화면에 보여 줄 말. 단계마다 다른 말이 필요하면 화면에서 먼저 고르고, 나머지는 이것을 쓴다.
    var message: String {
        switch self {
        case .notConnected: tr("아직 서버에 연결되지 않은 빌드예요.")
        case .pending: "확인이 진행 중이에요. 잠시 뒤 다시 확인해 주세요."
        default: tr("연결이 불안정해요. 다시 눌러 주세요.")
        }
    }
}

extension Error {
    /// 서비스가 던진 실패. 모르는 오류는 다시 시도할 수 있는 실패로 본다.
    var onboardingFailure: OnboardingFailure {
        if let failure = self as? OnboardingFailure { return failure }
        if let backendError = self as? ReelBackendError, case .providerPending = backendError { return .pending }
        return .failed
    }
}

extension OnboardingModel {
    /// 시연 빌드에서 버튼을 길게 누르면 고를 수 있는 실패 상황. 고르면 다음 요청 한 번이 그 실패로 끝난다.
    /// 출시 빌드에서는 늘 비어 있다.
    /// 시연 빌드에서 "아직 가입할 수 없어요" 화면의 버튼을 길게 누르면 미성년 기록을 지울 수 있다. 출시 빌드에서는 비어 있다.
    func demoClearUnderage(run: @escaping () -> Void) -> [(String, () -> Void)] {
        #if DEBUG || REEL_DEMO
        guard demoPhoneService != nil else { return [] }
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
