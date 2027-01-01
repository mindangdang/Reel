import CoreLocation
import SwiftUI

// 온보딩의 상태와 검증. 화면은 이 값을 읽고 고치기만 하고, 서버와 닿는 일은 service(OnboardingService)에 맡긴다.
// 순서: 동의 → 전화번호 → 인증번호 → 본인인증 → 얼굴 → 지역 → 닉네임·성별·소개 → 관심사 → 친구 → 선택 정보 → 완성 카드.
// 단계와 값은 민준님 저장소의 OnboardingScreen.tsx·ProfileForms.tsx에 맞췄다.

/// 카카오는 뺐다 (2026-12-18 사용자 결정). 민준님 서버에는 카카오도 남아 있다.
enum AuthProvider: String, CaseIterable, Identifiable {
    case apple, google
    var id: String { rawValue }
    var label: String {
        switch self { case .apple: "Apple"; case .google: "Google" }
    }
    var loginTitle: String {
        switch self { case .apple: tr("Apple로 로그인"); case .google: tr("Google로 로그인") }
    }
    var signupTitle: String { tr("\(label)로 가입") }
}

/// 동의가 첫 화면이라 여기에 없다 (2026-12-18 결정: 전화번호·얼굴·위치·주소록을 받기 전에 먼저 알리고 동의받는다).
/// 나머지는 밀어 넣는 순서 그대로다.
enum OnboardingStep: Int, CaseIterable, Hashable {
    /// extras(키·MBTI 등)는 건너뛸 수 있고, done은 완성된 프로필 카드를 보여 준다.
    /// 친구 초대는 완성 카드를 본 뒤 가장 마지막에 한다 (2026-12-18 사용자 요청).
    /// birth(생일)는 전화번호 인증으로 가입하는 길에서만 묻는다.
    case phone, code, birth, identity, face, region, nickname, gender, bio, interests, extras, done, friend

    /// PASS 본인인증이 전화번호·성별·생년월일·이름을 알려 주므로, 그 값을 따로 묻는 단계(전화번호·인증번호·성별)는 끈다.
    /// 화면 코드는 남겨 두고 이 스위치로만 끈다 (2026-12-18 사용자 결정). 다시 켜려면 true로 바꾼다.
    static let asksPassInfoSeparately = false
    static let passInfoSteps: Set<OnboardingStep> = [.phone, .code, .gender]

    /// 실제로 거치는 단계 순서 (PASS로 가입하는 기본 길)
    static let flow: [OnboardingStep] = allCases.filter { $0 != .birth && (asksPassInfoSeparately || !passInfoSteps.contains($0)) }
    /// 전화번호 인증으로 가입하는 길 (2026-12-18 사용자 요청). PASS는 성별을 여성·남성으로만 알려 줘서,
    /// 다른 성별로 가입하려는 사람은 PASS 대신 전화번호·인증번호·생일을 적고 성별을 직접 고른다.
    static let phoneFlow: [OnboardingStep] = allCases.filter { $0 != .identity }
    /// 진행 막대 칸 수 (동의 1칸 포함)
    static let count = flow.count + 1
    /// 첫 화면(동의)의 진행 정도
    static let consentProgress = 1 / CGFloat(count)
    var progress: CGFloat { CGFloat((Self.flow.firstIndex(of: self) ?? 0) + 2) / CGFloat(Self.count) }
}

@MainActor
@Observable
final class OnboardingModel {
    /// 서버와 닿는 일(문자, 본인인증, 얼굴 확인, 초대, 가입 저장)을 맡는다.
    /// 개발·시연 빌드에서는 가짜로 성공하는 시연 서비스가, 출시 빌드에서는 "아직 연결되지 않음"으로 막는 서비스가 들어간다.
    let service: OnboardingService
    // The local vertical slice owns navigation and persistence; it uses the
    // existing profile screens, never the demo draft or completion flags.
    let serverDriven: Bool
    @ObservationIgnored var serverAdvance: ((OnboardingStep?) -> Void)?

    init(service: OnboardingService? = nil, defaults: UserDefaults = .standard, serverDriven: Bool = false) {
        self.service = service ?? OnboardingBuild.makeService()
        self.defaults = defaults
        self.serverDriven = serverDriven
        isUnderageByPass = !serverDriven && defaults.bool(forKey: Self.underageKey)
    }

    // MARK: PASS 미성년 기록

    /// PASS에서 만 19세 미만으로 나온 기록. 처음으로 돌아가거나 앱을 껐다 켜도 남는다 (2026-12-18 사용자 결정).
    /// 이 기록이 있으면 PASS 화면은 바로 "아직 가입할 수 없어요"를 보여 주고, 전화번호 인증 길도 열리지 않는다.
    /// 그래서 PASS에서 걸린 사람이 생일을 직접 적는 길로 돌아 들어올 수 없다.
    /// 기기에만 남는 기록이라 앱을 지우면 사라진다. 서버가 PASS 결과로 같은 사람을 막아야 완전하다.
    static let underageKey = "reel.onboarding.passUnderage"
    let defaults: UserDefaults
    private(set) var isUnderageByPass = false

    func recordUnderage() {
        isUnderageByPass = true
        defaults.set(true, forKey: Self.underageKey)
        // 가입할 수 없으니 이어하기용으로 남겨 둔 전화번호·사진도 지운다.
        clearDraft()
    }

    /// 시연과 시험에서만 쓴다.
    func clearUnderageRecord() {
        isUnderageByPass = false
        defaults.removeObject(forKey: Self.underageKey)
    }

    /// 지나온 단계. 바뀔 때마다 적던 내용을 이 기기에 남겨서, 앱을 껐다 켜도 이어서 할 수 있게 한다(OnboardingDraft.swift).
    var path: [OnboardingStep] = [] {
        didSet { if path != oldValue { saveDraft() } }
    }
    var provider: AuthProvider = .apple
    /// 필수 약관에 동의했는지. 동의하기 전에는 어떤 개인정보 단계로도 넘어가지 않는다.
    var hasConsented = false

    var country = PhoneCountry.all[0]
    /// 숫자만
    var phone = ""
    var codeSentAt = Date()
    /// 확인을 마친 번호와 그 인증번호. 뒤로 갔다 와도 같은 번호면 다시 확인하지 않는다.
    var checkedCode: (phone: String, code: String)?
    /// 완성 카드까지 만들었다. 친구 초대에서 뒤로 오면 다시 저장하지 않고 카드를 바로 보여 준다. 앞 단계를 지나 다시 오면 새로 만든다.
    var isCardMade = false
    var verifiedAge: Int?
    var photo: UIImage?
    var isFaceVerified = false
    /// 화면에 보이는 지역 이름. 직접 적었거나 GPS 위치에서 얻은 이름이다.
    private(set) var region = ""
    /// 실제 GPS 좌표. 지역 이름을 고쳐도 지우지 않는다. 위치를 다시 찾았을 때만 바뀐다.
    private(set) var gpsCoordinate: CLLocationCoordinate2D?
    /// 지도에 지역 이름을 표시할 자리. 이름을 GPS에서 얻었으면 GPS 좌표, 직접 적었으면 지도 검색 결과다. 실제 위치로 쓰지 않는다.
    private(set) var regionCoordinate: CLLocationCoordinate2D?
    /// 지금 이름이 GPS 위치에서 온 것인지 (직접 고치면 거짓)
    private(set) var regionIsFromGPS = false
    /// 지역 이름이 바뀔 때마다 1씩 는다. 늦게 끝난 검색·위치 요청은 시작할 때의 번호와 달라졌으면 버린다.
    private(set) var regionRevision = 0
    var nickname = ""
    var gender: Gender?
    var bio = ""
    var interests: Set<String> = []
    /// 골라 뒀지만 아직 초대를 안 보낸 친구들. 한 번에 다섯 명까지 (2026-12-18 사용자 결정).
    var friends: [OnboardingFriend] = []
    /// 메인에서 주소록으로 막 고른 친구들. 친구 고르기 화면이 뜨면서 담는다.
    @ObservationIgnored var picked: [OnboardingFriend] = []
    static let inviteLimit = 5
    /// 초대를 보낸 친구들. 한 팀은 둘이라 가장 먼저 수락한 친구와 팀이 된다.
    var invited: [OnboardingFriend] = []
    /// 고른 친구에게 모두 보냈는지
    var hasInvited: Bool { friends.isEmpty && !invited.isEmpty }
    func isSame(_ phone: String, _ other: String) -> Bool { country.key(phone) == country.key(other) }
    var acceptsMarketing = false
    /// 프로필 사진을 AI로 만든 것으로 골랐는지. 본인 확인에 쓴 원본은 verifiedPhoto에 남긴다.
    var photoIsAI = false
    var verifiedPhoto: UIImage?
    /// 선택 정보. 건너뛰면 비어 있다.
    var height: Int?
    /// 키 고르기 목록의 범위. PASS나 성별 고르기에서 받은 성별에 맞춰 좁힌다 (2026-12-18 사용자 요청).
    /// 여성 140~185, 남성 150~200, 그 밖에는 140~200. 이미 고른 키가 범위 밖이면 그 값까지 넓혀서 지워지지 않게 한다.
    var heightRange: ClosedRange<Int> {
        let base: ClosedRange<Int> = switch gender {
        case .female: 140...185
        case .male: 150...200
        default: 140...200
        }
        guard let height else { return base }
        return min(base.lowerBound, height)...max(base.upperBound, height)
    }
    var mbti: [Character?] = [nil, nil, nil, nil]
    var drinking: Habit?
    var smoking: Habit?
    var exercise: Habit?
    /// 반려동물(none 없음 · sometimes 좋아함 · often 키움), 연락(필요할 때만 · 적당히 · 자주), 주말(집 · 반반 · 밖).
    /// 술·담배·운동과 같은 세 칸 값을 쓴다 (2026-12-18 사용자 요청).
    var pets: Habit?
    var texting: Habit?
    var weekend: Habit?
    var school = ""
    var major = ""
    var job = ""
    /// PersonTrait의 id. 고른 순서대로, 3개까지.
    var traits: [String] = []
    var friendsSay = ""
    /// 연결한 소셜 미디어. 키는 SocialKind의 rawValue, 값은 @ 없는 아이디.
    var socials: [String: String] = [:]
    /// 초대 링크로 들어왔으면 초대한 친구. 친구 고르기를 건너뛰고 바로 한 팀이 된다.
    var inviter: OnboardingInviter?
    /// 가입 저장(register)이 이미 끝났는지. 끝난 뒤에는 친구 초대 화면으로 돌아와도 다시 저장하지 않는다.
    var isRegistered = false
    /// 가입을 마친 뒤 친구 고르기에 다시 들어왔는지(새 팀 만들기·친구 더 초대하기·다시 초대하기).
    /// 이때 뒤로 가면 가입 화면(완성 카드·약관)이 아니라 들어오기 전 화면으로 돌아간다 (2026-12-22).
    var invitesFromMain = false
    /// 알림을 받을지 이미 물어봤는지
    var didAskNotification = false

    /// 다음 단계로 한 칸 간다. 지금 보고 있는 단계가 아니면 무시해서, 빠르게 두 번 누르거나 뒤로 간 뒤에 늦게 끝난 일이 화면을 또 밀지 않는다.
    /// step이 nil이면 첫 화면(동의)에서 넘어가는 것이고, 동의하지 않았으면 가지 않는다.
    func advance(from step: OnboardingStep?) {
        if serverDriven { serverAdvance?(step); return }
        let flow = flow
        let index = step.map { flow.firstIndex(of: $0).map { $0 + 1 } ?? flow.count } ?? 0
        guard hasConsented, path.last == step, index < flow.count else { return }
        let next = flow[index]
        // 초대받아 들어온 사람은 이미 팀이 있어서 친구를 고르지 않는다. 완성 카드에서 가입이 끝난다.
        if next == .friend, !invitesAfterCard { return }
        if next == .done { isCardMade = false }
        path.append(next)
    }

    /// 전화번호 인증으로 가입하는 중인지. 따로 켜고 끄지 않고 지나온 화면(path)으로 정한다:
    /// 전화번호 화면을 지나왔으면 그 길이고, PASS 화면이나 동의 화면으로 돌아오면 저절로 PASS 길이다.
    /// (화면이 나타날 때 끄는 방식은, 밀어서 뒤로 가다 취소하면 값만 바뀌어 "다음"이 멈추는 문제가 있었다.)
    var usesPhoneSignup: Bool { path.contains(.phone) }
    /// 지금 거치는 단계 순서
    var flow: [OnboardingStep] { serverDriven ? [.region, .nickname, .bio, .interests, .face, .done] : (usesPhoneSignup ? OnboardingStep.phoneFlow : OnboardingStep.flow) }
    /// 진행 막대에서 이 단계가 차지하는 정도 (동의가 첫 칸)
    func progress(_ step: OnboardingStep) -> CGFloat {
        // 전화번호 길은 PASS 화면을 지나서 들어오므로 그 한 칸을 더 센다. 그래야 막대가 뒤로 줄지 않는다.
        let extra = usesPhoneSignup ? 1 : 0
        return CGFloat((flow.firstIndex(of: step) ?? 0) + 2 + extra) / CGFloat(stepCount)
    }
    /// 진행 막대 칸 수 (동의 1칸 포함)
    var stepCount: Int { flow.count + 1 + (usesPhoneSignup ? 1 : 0) }

    /// PASS 화면에서 전화번호 인증으로 갈아탄다.
    func startPhoneSignup() {
        guard path.last == .identity, !isUnderageByPass else { return }
        verifiedAge = nil
        path.append(.phone)
    }

    /// 전화번호 길에서 적은 생일. 본인인증으로 확인한 값이 아니라 본인이 적은 값이다.
    var birthDate: Date?
    /// 나이를 본인이 적었는지 (PASS로 확인하면 false)
    var ageIsSelfReported = false

    /// 생일로 만 나이를 정한다. 만 19세가 안 되면 false를 돌려주고 아무것도 바꾸지 않는다.
    func setBirth(_ date: Date, today: Date = .now) -> Bool {
        let age = Calendar(identifier: .gregorian).dateComponents([.year], from: date, to: today).year ?? 0
        guard age >= 19 else { return false }
        birthDate = date
        verifiedAge = age
        ageIsSelfReported = true
        return true
    }

    /// 완성 카드 다음에 친구 초대가 있는지. 초대 링크로 들어온 사람은 없다.
    var invitesAfterCard: Bool { inviter == nil }

    /// PASS 결과로 나이와, 따로 묻지 않는 값(성별·전화번호)을 채운다.
    func applyPass(_ identity: PassIdentity) {
        verifiedAge = identity.age
        ageIsSelfReported = false
        birthDate = nil
        if let gender = identity.gender { self.gender = gender }
        // PASS가 알려 준 번호가 확인된 번호다. 전화번호 길에서 적다 만 번호가 있어도 덮어쓴다.
        if let phone = identity.phone { self.phone = phone.plainDigits }
    }

    /// 가입을 저장하고(서비스), 성공하면 적은 값을 앱에 넘긴다. 가입의 마지막 버튼이 부른다.
    func complete(into store: AppStore) async throws {
        // 가입을 마친 뒤 팀 화면이나 탐색에서 친구를 초대하러 온 사람: 가입도 프로필도 건드리지 않고 초대만 이 팀에 합친다.
        if invitesFromMain {
            finishInvites(into: store)
            return
        }
        // 가입을 마친 뒤 "친구 초대하기"로 돌아온 사람은 다시 가입시키지 않는다.
        if isRegistered {
            finish(into: store, teammate: nil)
            return
        }
        let teammate = try await service.register(self)
        isRegistered = true
        finish(into: store, teammate: teammate)
    }

    func begin(with provider: AuthProvider) {
        self.provider = provider
        isRegistered = false
        invitesFromMain = false
        path = []
        hasConsented = false
        country = PhoneCountry.all[0]
        phone = ""
        verifiedAge = nil
        birthDate = nil
        ageIsSelfReported = false
        photo = nil
        verifiedPhoto = nil
        photoIsAI = false
        isFaceVerified = false
        region = ""
        gpsCoordinate = nil
        regionCoordinate = nil
        regionIsFromGPS = false
        regionRevision += 1
        nickname = ""
        gender = nil
        bio = ""
        interests = []
        friends = []
        invited = []
        acceptsMarketing = false
        clearExtras()
        didAskNotification = false
        // 처음부터 다시 시작하면 이어하기용으로 남겨 둔 것도 지운다.
        clearDraft()
    }

    /// 선택 정보의 묶음마다 하나라도 채웠는지. 화면에 놓인 차례다.
    var extrasFilled: [Bool] {
        func has(_ text: String) -> Bool { !text.trimmingCharacters(in: .whitespaces).isEmpty }
        return [height != nil, !mbti.contains(nil), has(school) || has(major) || has(job), !traits.isEmpty, has(friendsSay), !socials.isEmpty,
                drinking != nil, smoking != nil, exercise != nil, pets != nil, texting != nil, weekend != nil]
    }

    /// 선택 정보를 모두 비운다 (건너뛰기).
    func clearExtras() {
        height = nil
        mbti = [nil, nil, nil, nil]
        drinking = nil
        smoking = nil
        exercise = nil
        pets = nil
        texting = nil
        weekend = nil
        school = ""
        major = ""
        job = ""
        traits = []
        friendsSay = ""
        socials = [:]
    }

    /// 네 글자를 다 골랐을 때만 MBTI로 본다.
    var mbtiText: String? {
        let letters = mbti.compactMap { $0 }
        return letters.count == 4 ? String(letters) : nil
    }

    // MARK: 지역

    /// 지역 이름을 직접 적거나 추천에서 골랐을 때. 실제 GPS 좌표는 그대로 두고, 이름에 맞던 지도 자리만 비운다.
    func setRegionName(_ name: String) {
        guard name != region else { return }
        region = name
        regionCoordinate = nil
        regionIsFromGPS = false
        regionRevision += 1
    }

    /// 실제 GPS 위치를 얻었을 때. 주소(지역 이름)를 찾지 못해도 좌표는 남긴다.
    func setGPS(_ coordinate: CLLocationCoordinate2D) {
        gpsCoordinate = coordinate
    }

    /// GPS 위치의 지역 이름을 찾았을 때. 요청을 시작한 뒤에 사용자가 이름을 바꿨으면(번호가 다르면) 버린다.
    @discardableResult
    func applyGPSRegion(_ name: String, at coordinate: CLLocationCoordinate2D, revision: Int) -> Bool {
        guard revision == regionRevision else { return false }
        region = name
        regionCoordinate = coordinate
        regionIsFromGPS = true
        regionRevision += 1
        return true
    }

    /// 적은 이름을 지도에서 찾았을 때. 그 사이에 이름이 바뀌었으면 버린다. GPS 좌표는 건드리지 않는다.
    @discardableResult
    func applySearch(_ coordinate: CLLocationCoordinate2D, revision: Int) -> Bool {
        guard revision == regionRevision else { return false }
        regionCoordinate = coordinate
        return true
    }

    /// 구·시·군 한 단어인지 (민준님 서버 규칙과 같다). 서울시·부산광역시처럼 구까지 적어야 하는 이름은 막는다.
    static func isBroadRegion(_ name: String) -> Bool {
        name.hasSuffix("특별시") || name.hasSuffix("광역시") || ["서울시", "부산시", "대구시", "인천시", "대전시", "울산시"].contains(name)
    }
    static func isValidRegion(_ name: String) -> Bool {
        name.wholeMatch(of: /[가-힣]{1,12}[구시군]/) != nil && !isBroadRegion(name)
    }

    // MARK: 초대 링크

    /// 초대 링크(…/friend-team-invite/토큰)를 열었을 때. 초대한 친구의 이름과 사진은 서비스가 토큰으로 찾아 준다.
    /// 서버 연결 전인 출시 빌드에서는 찾을 수 없어서 아무 일도 일어나지 않는다.
    func openInvite(_ url: URL) {
        // https://…/friend-team-invite/토큰 과 reel://friend-team-invite/토큰 둘 다 받는다.
        var parts = url.pathComponents.filter { $0 != "/" }
        if url.host == "friend-team-invite" { parts.insert("friend-team-invite", at: 0) }
        guard let index = parts.firstIndex(of: "friend-team-invite"), index + 1 < parts.count else { return }
        let token = parts[index + 1]
        let name = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "name" }?.value
        inviter = service.inviter(token: token, nameHint: name)
    }

    /// 계정 삭제: 가입 기록과 적던 내용을 모두 지운다. 다시 로그인하면 "아직 계정이 없네요"가 뜨고 가입은 처음부터 한다.
    func deleteAccount() {
        service.deleteAccount()
        inviter = nil
        begin(with: .apple)
    }

    /// 가입이 저장된 뒤에 적은 값을 앱에 넘긴다. teammate는 서비스가 알려 준, 이미 한 팀이 된 친구다(없을 수 있다).
    func finish(into store: AppStore, teammate: OnboardingTeammate?) {
        var user = store.me
        user.name = nickname.trimmingCharacters(in: .whitespaces)
        user.age = verifiedAge ?? user.age
        user.gender = gender ?? user.gender
        user.bio = bio.trimmingCharacters(in: .whitespacesAndNewlines)
        user.interests = InterestCategory.all.flatMap(\.items).filter { interests.contains($0) }.map(InterestCategory.label(for:))
        user.photo = photo
        user.height = height
        user.mbti = mbtiText
        user.drinking = drinking?.rawValue
        user.smoking = smoking?.rawValue
        user.exercise = exercise?.rawValue
        user.pets = pets?.rawValue
        user.texting = texting?.rawValue
        user.weekend = weekend?.rawValue
        user.school = school.trimmingCharacters(in: .whitespaces)
        user.major = major.trimmingCharacters(in: .whitespaces)
        user.job = job.trimmingCharacters(in: .whitespaces)
        user.traits = traits
        user.friendsSay = friendsSay.trimmingCharacters(in: .whitespaces)
        user.socials = socials
        user.photoIsAI = photoIsAI
        store.me = user
        store.phone = country.format(phone)
        if let teammate {
            store.inviter = User(id: "friend", name: teammate.name, age: user.age, gender: user.gender, colorIndex: teammate.colorIndex, photo: teammate.photo)
        } else if let inviter {
            // 초대 링크로 가입했지만 초대한 친구가 아직 팀원을 고르지 않았다. 가입 뒤 화면에서 그 결정을 기다린다.
            store.acceptedInvite = inviter
        }
        mergeInvited(into: store)
        store.createTeam(tagline: user.bio)
        store.showsGuide = true
        store.phase = .main
        invitesFromMain = false
        // 가입이 끝났으니 이어하기용으로 남겨 둔 것은 지운다.
        clearDraft()
        // 초대 링크는 한 번 쓰면 끝이다. 로그아웃한 뒤 시작 화면에 예전 초대가 다시 보이지 않게 지운다.
        inviter = nil
    }

    /// 가입을 마친 사람이 팀 화면에서 친구 초대에 왔다가 마쳤다. 보낸 초대만 지금 팀에 합친다.
    /// 프로필은 다시 덮지 않는다: 덮으면 "나" 화면에서 고친 내용이나, 가입 값이 이 기기에 없는 사람(다시 로그인·시연 로그인)의 이름이 지워진다.
    func finishInvites(into store: AppStore) {
        // 끝난 자리에서 "친구 초대하기"로 와서 초대를 마쳤다. 끝난 기록과 예전 초대 목록은 지우고 같은 줄에서 새로 시작한다.
        // 초대를 보내기 전에 뒤로 가면 끝난 화면이 그대로 남도록, 들어갈 때가 아니라 여기서 비운다.
        if store.ending != nil { store.resetActiveTeam() }
        mergeInvited(into: store)
        store.edit(slot: store.activeID) { $0.invitesSentAt = .now }
        // 이제 그 팀의 "답장을 기다려요" 화면으로 간다. invitesFromMain은 끄지 않는다(FriendStepView.leave와 같은 까닭).
        store.isExploring = false
        store.phase = .main
    }

    /// 가입을 마친 사람이 팀 화면에서 친구 고르기로 간다. 초대 링크로 가입해서 그 화면을 건너뛴 사람에게는 길 끝에 붙여 준다.
    /// 초대를 보내면 finishInvites로, 보내지 않고 나오면 보던 화면으로 돌아온다(FriendStepView.leave).
    /// 주소록에서 이미 골랐으면(picked) 그 친구들을 담은 채로 열린다.
    func pickFriends(for store: AppStore, picked: [OnboardingFriend] = []) {
        self.picked = picked
        // 다른 팀을 만들면서 남은 목록이 이 팀에 섞이지 않게 비우고 시작한다. 이미 초대한 친구는 끝낼 때 그대로 합쳐진다.
        friends = []
        invited = []
        invitesFromMain = true
        if path.last != .friend { path.append(.friend) }
        store.phase = .signup
    }

    /// 새 팀 만들기: 새 자리를 만들고 친구 고르기로 간다. 빈 자리가 이미 있으면 그 자리에서 고른다.
    func startNewTeam(in store: AppStore) {
        if let blank = store.slots.first(where: \.isBlank) { store.open(team: blank.id) } else if !store.addTeam() { return }
        pickFriends(for: store)
    }

    /// 이미 수락한 친구는 수락한 채로 둔다("친구 초대하기"로 돌아왔다가 다시 끝낸 경우).
    /// 이 팀에 이미 초대해 둔 친구는 수락·거절 표시까지 그대로 두고, 새로 초대한 친구만 뒤에 붙인다.
    private func mergeInvited(into store: AppStore) {
        var merged = store.invited
        for friend in invited {
            let phone = invitePhone(of: friend)
            guard !merged.contains(where: { $0.id == phone }) else { continue }
            merged.append(InvitedFriend(id: phone, name: friend.shownName, photo: friend.member?.photo ?? friend.photo, isMember: friend.member != nil))
        }
        store.invited = merged
    }
}

extension OnboardingModel {
    /// 초대를 보낼 때 서버에 넘기는 번호. 국제 표준 형식(E.164, 예: +821012345678)이다.
    /// 주소록에 국가 번호 없이 적힌 번호는 내 나라 번호로 본다. 서버가 수락한 친구를 알려 줄 때도 이 번호로 가리킨다.
    func invitePhone(of friend: OnboardingFriend) -> String {
        "+" + country.key(friend.phone)
    }
}

/// 한 팀이 된 친구 (나를 초대한 친구이거나, 내 초대를 수락한 친구 중에서 내가 고른 친구).
/// name이 비어 있으면 앱이 이미 알고 있는 이름을 쓴다.
struct OnboardingTeammate: Equatable {
    var name: String
    var colorIndex = 6
    var photo: UIImage?
}

/// 초대 링크로 들어온 사람을 초대한 친구
struct OnboardingInviter: Equatable {
    var token: String
    var name: String
    var colorIndex = 6
    var photo: UIImage?
}

/// 술·담배·운동·반려동물·연락·주말의 세 칸 답. 저장 값은 rawValue.
enum Habit: String, CaseIterable, Identifiable {
    case none, sometimes, often
    var id: String { rawValue }
}

/// 프로필에 연결할 수 있는 소셜 미디어. 이름은 고유 명사라 번역하지 않는다.
enum SocialKind: String, CaseIterable, Identifiable {
    case instagram, tiktok, x
    var id: String { rawValue }
    var title: String {
        switch self {
        case .instagram: "Instagram"
        case .tiktok: "TikTok"
        case .x: "X"
        }
    }

    /// 앞의 @와 주소를 떼고, 아이디에 쓸 수 있는 글자(영문·숫자·마침표·밑줄)만 30자까지 남긴다.
    static func clean(_ text: String) -> String {
        // 주소 뒤에 붙는 ?igsh=… 나 #… 는 아이디가 아니라서 먼저 뗀다.
        let address = text.trimmingCharacters(in: .whitespacesAndNewlines).split(whereSeparator: { $0 == "?" || $0 == "#" }).first.map(String.init) ?? ""
        let last = address.split(separator: "/").last.map(String.init) ?? ""
        let allowed = last.unicodeScalars.filter { ($0.isASCII && CharacterSet.alphanumerics.contains($0)) || $0 == "." || $0 == "_" }
        return String(String(String.UnicodeScalarView(allowed)).prefix(30))
    }
}

/// 성격을 나타내는 말. 가입 마지막 단계와 프로필에서 3개까지 고른다.
enum PersonTrait {
    static let limit = 3
    static let all: [(id: String, name: String.LocalizationValue)] = [
        ("lively", "활발해요"), ("calm", "차분해요"), ("funny", "잘 웃겨요"), ("listener", "잘 들어줘요"),
        ("shy", "낯을 가려요"), ("warm", "다정해요"), ("honest", "솔직해요"), ("playful", "장난기 많아요"),
        ("planner", "계획적이에요"), ("spontaneous", "즉흥적이에요"), ("homebody", "집이 제일 좋아요"), ("outgoing", "밖이 좋아요"),
        ("foodie", "먹는 데 진심이에요"), ("curious", "궁금한 게 많아요")
    ]
    static func label(_ id: String) -> String { all.first { $0.id == id }.map { tr($0.name) } ?? id }
}

// MARK: 글자 검사

extension String {
    /// 0~9만. 전각·태국어·아랍어 숫자는 0~9로 바꾸고, ²·①·½ 같은 모양 글자는 버린다.
    var plainDigits: String {
        String(unicodeScalars.compactMap { scalar -> Character? in
            guard scalar.properties.generalCategory == .decimalNumber, let value = scalar.properties.numericValue else { return nil }
            return Character(String(Int(value)))
        })
    }
    /// 공백이나 폭 없는 글자만 있으면 거짓
    var hasVisibleText: Bool {
        unicodeScalars.contains {
            !$0.properties.isWhitespace && !$0.properties.isDefaultIgnorableCodePoint && $0.value != 0x2800
                && ![.control, .format].contains($0.properties.generalCategory)
        }
    }
}
