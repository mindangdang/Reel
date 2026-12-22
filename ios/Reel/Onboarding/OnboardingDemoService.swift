#if DEBUG || REEL_DEMO
import SwiftUI

// 시연용 가짜 동작. 개발 빌드(DEBUG)와 시연 빌드(REEL_DEMO)에만 들어가고, 출시 빌드에는 이 파일의 코드가 없다.
// 문자·PASS·얼굴 확인·초대·가입 저장은 잠깐 기다린 뒤 성공으로 처리하고, 가입한 방법은 이 기기에만 기억한다.

@MainActor
final class DemoOnboardingService: OnboardingService {
    /// 다음 요청 한 번을 이 실패로 끝낸다 (버튼을 길게 눌러 고르는 "시연: 실패").
    var forced: OnboardingFailure?
    /// 기다리는 시간의 배수. 시험에서는 0으로 둔다.
    var pace = 1.0
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// 서버 대신 이 기기에 "가입한 방법"을 기억한다 (민준님 mock-accounts.ts와 같은 역할).
    private static let registryKey = "reel.mock.providers"
    private var providers: [String] { defaults.stringArray(forKey: Self.registryKey) ?? [] }

    private func wait(_ seconds: Double) async throws {
        try? await Task.sleep(for: .seconds(seconds * pace))
        if let forced {
            self.forced = nil
            throw forced
        }
    }

    func signIn(with provider: AuthProvider) async throws -> Bool {
        try await wait(0.9)
        return providers.contains(provider.rawValue)
    }

    func sendCode(to phone: String) async throws {
        try await wait(0.9)
    }

    /// 여섯 자리면 통과하고 000000만 틀린 번호로 다룬다.
    func checkCode(_ code: String, for phone: String) async throws {
        try await wait(0.9)
        if code == "000000" { throw OnboardingFailure.wrongCode }
    }

    func verifyIdentity() async throws -> PassIdentity {
        try await wait(1.4)
        return PassIdentity(age: 24, gender: .male, phone: "01012345678")
    }

    func checkFace(_ photo: UIImage) async throws {
        try await wait(1.9)
    }

    /// 번호 숫자를 더한 값이 3의 배수면 가입한 친구로 본다.
    func member(forPhoneKey key: String) -> ReelMember? {
        let sum = key.compactMap(\.wholeNumberValue).reduce(0, +)
        guard sum > 0, sum.isMultiple(of: 3) else { return nil }
        return Self.members[sum / 3 % Self.members.count]
    }

    private static let members = [
        ReelMember(nickname: "도토리", age: 25, region: "마포구", bio: "맛집 지도 채우는 게 취미예요", interests: ["food", "coffee", "walk"], colorIndex: 3),
        ReelMember(nickname: "여름", age: 24, region: "성동구", bio: "주말엔 한강에서 러닝해요", interests: ["run", "music", "photo"], colorIndex: 1),
        ReelMember(nickname: "보리", age: 26, region: "송파구", bio: "영화 보고 수다 떠는 걸 좋아해요", interests: ["movie", "book", "show"], colorIndex: 7),
        ReelMember(nickname: "하루", age: 23, region: "강남구", bio: "게임은 져도 재밌게 해요", interests: ["game", "music", "food"], colorIndex: 4)
    ]

    func sendInvites(to phones: [String]) async throws {
        try await wait(0.6)
        for phone in phones where !invitedPhones.contains(phone) { invitedPhones.append(phone) }
    }

    /// 초대를 보낸 번호들 (보낸 순서). 시연에서는 이 순서대로 한 명씩 수락한다.
    var invitedPhones: [String] = []

    /// 이름은 링크의 name 값이나 예시 이름을 쓴다.
    func inviter(token: String, nameHint: String?) -> OnboardingInviter? {
        OnboardingInviter(token: token, name: nameHint?.isEmpty == false ? nameHint! : "지우")
    }

    func interestPeople(for id: String) -> Int? {
        let seed = id.utf8.reduce(UInt64(14_695_981_039_346_656_037)) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }
        return Self.popular.contains(id) ? 42_000 + Int(seed % 46_000) : 1_200 + Int(seed % 36_000)
    }

    private static let popular: Set<String> = [
        "coffee", "food", "dessert", "run", "gym", "hiking", "travel", "walk", "hangang", "show", "photo", "movie", "kdrama", "binge",
        "music", "concert", "kpop", "game", "escape", "book", "language", "fashion", "perfume", "dog", "cat", "mbti", "deeptalk", "memes"
    ]

    /// 서버가 프로필을 저장하고 카드를 만드는 데 걸리는 시간을 흉내 낸다.
    func saveProfile(_ model: OnboardingModel) async throws {
        try await wait(2.6)
    }

    /// 가입만으로는 팀이 되지 않는다. 내가 초대를 보냈으면 "답장을 기다려요" 화면에서 친구들이 한 명씩 수락하고 내가 고른다.
    /// 초대 링크로 들어왔으면 가입이 곧 수락이고, 초대한 친구가 나를 고를 때까지 기다린다. 실제 팀 형성은 서버가 한다.
    func register(_ model: OnboardingModel) async throws -> OnboardingTeammate? {
        try await wait(1.0)
        var saved = providers
        if !saved.contains(model.provider.rawValue) { saved.append(model.provider.rawValue) }
        defaults.set(saved, forKey: Self.registryKey)
        return nil
    }

    /// 초대한 친구들이 보낸 순서대로 한 명씩 수락한다: 첫 친구는 3.5초 뒤, 그 뒤로는 3초마다. 다 수락하면 더 올 답이 없다.
    func nextAcceptance(excluding known: Set<String>) async throws -> String {
        guard let next = invitedPhones.first(where: { !known.contains($0) }) else {
            try await Task.sleep(for: .seconds(3_600))
            throw OnboardingFailure.failed
        }
        #if DEBUG
        // 확인용: `-sentend YES`로 실행하면 4초 뒤 내가 보낸 초대가 7일이 지나 끝난 것으로 본다("초대 기간이 끝났어요" 화면).
        if UserDefaults.standard.bool(forKey: "sentend") {
            try await Task.sleep(for: .seconds(4))
            throw OnboardingFailure.inviteEnded(.expired)
        }
        // 확인용: `-noaccept YES`로 실행하면 아무도 수락하지 않아서 기다리는 화면을 오래 볼 수 있다.
        if UserDefaults.standard.bool(forKey: "noaccept") { try await Task.sleep(for: .seconds(3_600)) }
        #endif
        try await wait(known.isEmpty ? 3.5 : 3.0)
        try Task.checkCancellation()
        return next
    }

    /// 확인용: `-decline YES`로 실행하면 초대한 친구들이 4초마다 한 명씩 거절한다(`-noaccept YES`와 함께 쓴다).
    func nextDecline(excluding known: Set<String>) async throws -> String {
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "decline"), let next = invitedPhones.first(where: { !known.contains($0) }) {
            try await Task.sleep(for: .seconds(4 * pace))
            return next
        }
        #endif
        try await Task.sleep(for: .seconds(86_400))
        throw OnboardingFailure.failed
    }

    func chooseTeammate(phone: String) async throws -> OnboardingTeammate {
        try await wait(0.9)
        return OnboardingTeammate(name: "")
    }

    func answerInvite(token: String, accept: Bool) async throws {
        try await wait(0.8)
    }

    /// 초대한 친구가 잠시 뒤 나를 고른 것으로 본다.
    /// 확인용: `-inviteend closed|cancelled|expired`로 실행하면 대신 그 까닭으로 초대가 끝난다("○○ 님의 초대가 끝났어요" 화면).
    /// `-nochoice YES`로 실행하면 초대한 친구가 고르지 않아서, 수락하고 기다리는 화면(수락 취소하기)을 오래 볼 수 있다.
    func waitForInviterChoice(token: String) async throws -> OnboardingTeammate {
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "nochoice") { try await Task.sleep(for: .seconds(3_600)) }
        #endif
        try await wait(3.5)
        try Task.checkCancellation()
        #if DEBUG
        if let end = UserDefaults.standard.string(forKey: "inviteend").flatMap(InviteEnd.init(rawValue:)) {
            throw OnboardingFailure.inviteEnded(end)
        }
        #endif
        return OnboardingTeammate(name: "")
    }

    func withdrawAcceptance(token: String) async throws {
        try await wait(0.7)
    }

    func cancelInvites(phones: [String]) async throws {
        try await wait(0.7)
        invitedPhones.removeAll { phones.contains($0) }
    }

    func saveTeam(_ team: TeamProfile) async throws {
        try await wait(0.8)
    }

    /// 친구가 내일·모레와 다음 주말을 골라 둔 것으로 본다.
    func teammateDays() async throws -> Set<Date> {
        try await wait(0.3)
        // 확인용: `-matenodays YES`로 실행하면 친구가 아직 고르지 않은 것으로 본다.
        #if DEBUG
        if UserDefaults.standard.bool(forKey: "matenodays") { return [] }
        #endif
        let today = Calendar.current.startOfDay(for: .now)
        return Set([1, 2, 5, 8, 9].compactMap { Calendar.current.date(byAdding: .day, value: $0, to: today) })
    }

    /// 서버의 AI 추천을 흉내 낸 예시. 실제로는 두 사람의 관심사·성향을 보고 서버가 골라 준다.
    func activityIdeas() async throws -> [TeamActivity] {
        try await wait(0.6)
        return [("demo-cafe", "성수 카페 투어"), ("demo-board", "보드게임 카페"), ("demo-han", "한강 치맥"),
                ("demo-show", "전시 보고 저녁"), ("demo-escape", "방탈출"), ("demo-wine", "와인 한잔")]
            .map { TeamActivity(ideaID: $0.0, title: $0.1) }
    }

    func savePlan(_ plan: TeamPlan) async throws {
        try await wait(1.0)
    }

    func saveMyDays(_ days: Set<Date>) async throws {
        try await wait(0.6)
        myDays = days
    }

    /// 시연: 호스트가 몇 초 뒤에 약속을 올린 것으로 본다. 되는 날은 내가 고른 날을 그대로 쓴다.
    func waitForHostPlan() async throws -> HostPlan {
        try await wait(5)
        try Task.checkCancellation()
        return HostPlan(team: TeamProfile(name: "지우네", intro: "맛있는 거 먹으러 가요"),
                        plan: TeamPlan(days: myDays, activities: [TeamActivity(ideaID: "demo-cafe", title: "성수 카페 투어")], place: .nearHome))
    }
    private var myDays: Set<Date> = []

    /// 시연: 이틀쯤 걸린다고 본다.
    func expectedMatchWait() async throws -> TimeInterval? {
        try await wait(0.5)
        return 2 * 24 * 3_600
    }

    /// 시연: 이름과 사진은 비워 두어 앱이 아는 것을 쓰게 한다.
    func teammateProfile() async throws -> ProfileCardInfo {
        try await wait(0.6)
        return ProfileCardInfo(photo: nil, name: "", detail: tr("만 \(24)세") + " · 성동구", bio: "맛집 지도 채우는 게 취미예요",
                               tags: ["맛집", "전시", "산책"], facts: ["168cm", "ISFJ"], about: ["잘 들어줘요"])
    }

    func deleteAccount() {
        defaults.removeObject(forKey: Self.registryKey)
    }

    // MARK: AI 프로필 사진

    /// 한 번에 만드는 장수
    static let photoCount = 4

    /// 색과 구도만 바꾼 사진을 4장 만들고, 그중 1장은 "얼굴이 달라져서 뺀" 경우를 보여 주려고 버린다.
    func makeAIPhotos(from original: UIImage) async throws -> AIPhotoResult {
        async let made = Self.styledCopies(of: original)
        try await wait(2.8)
        return AIPhotoResult(kept: await made, dropped: 1)
    }

    private nonisolated static func styledCopies(of image: UIImage) async -> [UIImage] {
        await Task.detached(priority: .userInitiated) {
            let side = min(1200, max(image.size.width, image.size.height))
            let scale = side / max(image.size.width, image.size.height)
            let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let flat = UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
            guard let base = flat.cgImage.map({ CIImage(cgImage: $0) }) else { return [] }
            let context = CIContext()
            return (0..<(photoCount - 1)).compactMap { style -> UIImage? in
                let output = styled(base, style)
                return context.createCGImage(output, from: output.extent).map { UIImage(cgImage: $0) }
            }
        }.value
    }

    private nonisolated static func styled(_ input: CIImage, _ style: Int) -> CIImage {
        let box = input.extent
        switch style {
        case 0:
            // 해 질 녘 빛
            return input
                .applyingFilter("CITemperatureAndTint", parameters: ["inputNeutral": CIVector(x: 6500, y: 0), "inputTargetNeutral": CIVector(x: 4700, y: 0)])
                .applyingFilter("CIVignette", parameters: [kCIInputIntensityKey: 0.9, kCIInputRadiusKey: 1.7])
        case 1:
            // 밝은 스튜디오 조명, 조금 당긴 구도
            return input
                .applyingFilter("CITemperatureAndTint", parameters: ["inputNeutral": CIVector(x: 6500, y: 0), "inputTargetNeutral": CIVector(x: 7600, y: 0)])
                .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1.08, kCIInputBrightnessKey: 0.04, kCIInputContrastKey: 1.06])
                .cropped(to: box.insetBy(dx: box.width * 0.08, dy: box.height * 0.08))
        default:
            // 필름 느낌
            return input
                .applyingFilter("CIPhotoEffectChrome")
                .cropped(to: box.insetBy(dx: box.width * 0.04, dy: box.height * 0.04))
        }
    }
}

// MARK: 확인용 건너뛰기

extension OnboardingModel {
    private static var hasJumped = false
    /// 확인용: `-onboarding -step interests`로 실행하면 그 단계까지 채워서 연다. 출시 빌드에는 들어가지 않는다.
    /// 켠 직후 한 번만 건너뛴다. 그 뒤에 새로 가입하면 처음(동의)부터 시작한다.
    func jumpForTesting() {
        guard !Self.hasJumped else { return }
        Self.hasJumped = true
        // 화면 시험용: `-fast YES`면 기다리는 시간을 없앤다.
        if UserDefaults.standard.bool(forKey: "fast") { (service as? DemoOnboardingService)?.pace = 0.05 }
        // 확인용: `-clearUnderage YES`로 실행하면 PASS 미성년 기록을 지운다.
        if UserDefaults.standard.bool(forKey: "clearUnderage") { clearUnderageRecord() }
        // 확인용: `-photo 파일경로`로 실행하면 그 사진을 프로필 사진으로 쓴다 (시뮬레이터에는 카메라가 없다).
        if let path = UserDefaults.standard.string(forKey: "photo") { photo = UIImage(contentsOfFile: path); verifiedPhoto = photo }
        if UserDefaults.standard.bool(forKey: "aiphoto") { photoIsAI = true }
        // 확인용: `-extras YES`로 실행하면 선택 정보를 채운 모습을 본다.
        if UserDefaults.standard.bool(forKey: "extras") {
            height = 172; mbti = ["E", "N", "F", "P"]; drinking = .sometimes; exercise = .often; weekend = .often
            school = "한국대학교"; major = "시각디자인"; job = "디자이너"
            traits = ["lively", "listener", "foodie"]; friendsSay = "리액션이 큰 사람"; socials = ["instagram": "haneul.day"]
        }
        // 확인용: `-invite 지우`로 실행하면 초대 링크로 들어온 것처럼 연다.
        if let name = UserDefaults.standard.string(forKey: "invite"), inviter == nil { inviter = OnboardingInviter(token: "demo", name: name) }
        // 확인용: `-friends 4`로 실행하면 친구 초대 화면에 친구를 그만큼 담아 둔다(주소록을 열지 않고 보내기 효과를 본다).
        // `-friendphoto 파일경로`를 더하면 첫 친구의 사진으로 쓴다(움직임을 화면 녹화로 잴 때).
        if let count = Int(UserDefaults.standard.string(forKey: "friends") ?? ""), count > 0, friends.isEmpty {
            let names = ["Kate Bell", "Anna Haro", "John Appleseed", "David Taylor", "Hank Zakroff"]
            let photo = UserDefaults.standard.string(forKey: "friendphoto").flatMap(UIImage.init(contentsOfFile:))
            friends = names.prefix(min(count, Self.inviteLimit)).enumerated().map { index, name in
                let phone = "0102000000\(index + 1)"
                return OnboardingFriend(name: name, phone: phone, phones: [phone], photo: index == 0 ? photo : nil,
                                        member: service.member(forPhoneKey: country.key(phone)))
            }
        }
        guard path.isEmpty, let name = UserDefaults.standard.string(forKey: "step"),
              let target = OnboardingStep.allCases.first(where: { "\($0)" == name }) else { return }
        hasConsented = true
        // 꺼 둔 단계(전화번호·성별)로는 건너뛰지 않는다.
        // 전화번호 길에만 있는 단계로 바로 가면 그 길로 연다.
        let flow = OnboardingStep.flow.contains(target) ? OnboardingStep.flow : OnboardingStep.phoneFlow
        guard flow.contains(target) else { return }
        if target.rawValue > OnboardingStep.phone.rawValue { phone = "01012345678" }
        if target.rawValue > OnboardingStep.identity.rawValue {
            verifiedAge = 24
            // 확인용: `-gender female|male|other`로 성별을 바꿔 볼 수 있다 (키 범위 확인 등).
            gender = UserDefaults.standard.string(forKey: "gender").flatMap(Gender.init(rawValue:)) ?? .male
        }
        if target.rawValue > OnboardingStep.region.rawValue { setRegionName("마포구"); nickname = UserDefaults.standard.string(forKey: "nickname") ?? "하늘" }
        if target.rawValue > OnboardingStep.bio.rawValue { bio = "주말엔 새로 생긴 카페를 찾아다녀요" }
        if target.rawValue > OnboardingStep.interests.rawValue { interests = ["coffee", "run", "show"] }
        path = flow.filter { $0.rawValue <= target.rawValue }
    }
}
#endif
