import CoreLocation
import XCTest
@testable import Reel

/// 온보딩 상태(OnboardingModel)의 단계 이동, 뒤로가기, 입력 검증, 지역·GPS 분리 시험.
@MainActor
final class OnboardingModelTests: XCTestCase {
    private func makeModel() -> OnboardingModel { OnboardingModel(service: UnconnectedOnboardingService()) }
    private let hongdae = CLLocationCoordinate2D(latitude: 37.5563, longitude: 126.9236)
    private let gangnam = CLLocationCoordinate2D(latitude: 37.4979, longitude: 127.0276)

    // MARK: 단계 이동

    func testDoesNotMoveBeforeConsent() {
        let model = makeModel()
        model.advance(from: nil)
        XCTAssertEqual(model.path, [], "동의하기 전에는 PASS 단계로 가지 않는다")
        model.hasConsented = true
        model.advance(from: nil)
        XCTAssertEqual(model.path, [.identity], "동의 다음은 PASS 본인인증")
    }

    func testStepsFollowTheOrder() {
        let model = makeModel()
        model.hasConsented = true
        model.advance(from: nil)
        for step in OnboardingStep.flow.dropLast() { model.advance(from: step) }
        XCTAssertEqual(model.path, [.identity, .face, .region, .nickname, .bio, .interests, .extras, .done, .friend])
        model.advance(from: .friend)
        XCTAssertEqual(model.path.count, OnboardingStep.flow.count, "마지막 단계 뒤로는 더 가지 않는다")
    }

    func testPassInfoStepsAreSwitchedOffButKept() {
        XCTAssertFalse(OnboardingStep.asksPassInfoSeparately)
        for step in OnboardingStep.passInfoSteps {
            XCTAssertTrue(OnboardingStep.allCases.contains(step), "화면 코드는 남겨 둔다")
            XCTAssertFalse(OnboardingStep.flow.contains(step), "PASS가 알려 주는 값은 따로 묻지 않는다")
        }
    }

    func testPassFillsAgeGenderAndPhone() {
        let model = makeModel()
        model.applyPass(PassIdentity(age: 27, gender: .female, phone: "010-1234-5678"))
        XCTAssertEqual(model.verifiedAge, 27)
        XCTAssertEqual(model.gender, .female)
        XCTAssertEqual(model.phone, "01012345678")
    }

    func testDoubleTapMovesOnlyOnce() {
        let model = makeModel()
        model.hasConsented = true
        model.advance(from: nil)
        model.advance(from: .identity)
        model.advance(from: .identity)
        XCTAssertEqual(model.path, [.identity, .face])
    }

    func testLateResultFromAnEarlierStepIsIgnored() {
        let model = makeModel()
        model.hasConsented = true
        model.path = [.identity, .face, .region]
        model.advance(from: .face)
        XCTAssertEqual(model.path.last, .region)
    }

    func testBackThenForward() {
        let model = makeModel()
        model.hasConsented = true
        model.path = [.identity, .face, .region]
        model.path.removeLast()
        model.advance(from: .region)
        XCTAssertEqual(model.path.last, .face, "뒤로 간 뒤에 늦게 끝난 일은 화면을 밀지 않는다")
        model.advance(from: .face)
        XCTAssertEqual(model.path, [.identity, .face, .region])
    }

    func testFriendInviteComesLastAfterTheCard() {
        let model = makeModel()
        model.hasConsented = true
        model.path = OnboardingStep.flow.filter { $0.rawValue <= OnboardingStep.done.rawValue }
        XCTAssertTrue(model.invitesAfterCard)
        model.advance(from: .done)
        XCTAssertEqual(model.path.last, .friend)
    }

    func testInvitedPersonFinishesAtTheCard() {
        let model = makeModel()
        model.hasConsented = true
        model.inviter = OnboardingInviter(token: "t", name: "지우")
        model.path = OnboardingStep.flow.filter { $0.rawValue <= OnboardingStep.done.rawValue }
        XCTAssertFalse(model.invitesAfterCard)
        model.advance(from: .done)
        XCTAssertEqual(model.path.last, .done, "이미 팀이 있어서 친구 초대로 가지 않는다")
    }

    func testProgressGrowsAndEndsAtOne() {
        var last = OnboardingStep.consentProgress
        for step in OnboardingStep.flow {
            XCTAssertGreaterThan(step.progress, last)
            last = step.progress
        }
        XCTAssertEqual(last, 1, accuracy: 0.0001)
    }

    func testBeginClearsEverything() {
        let model = makeModel()
        model.hasConsented = true
        model.phone = "01012345678"
        model.setRegionName("마포구")
        model.setGPS(hongdae)
        model.height = 170
        model.path = [.phone]
        model.begin(with: .google)
        XCTAssertEqual(model.provider, .google)
        XCTAssertFalse(model.hasConsented)
        XCTAssertEqual(model.path, [])
        XCTAssertEqual(model.phone, "")
        XCTAssertEqual(model.region, "")
        XCTAssertNil(model.gpsCoordinate)
        XCTAssertNil(model.height)
    }

    // MARK: 입력 검증

    func testPlainDigits() {
        XCTAssertEqual("010-1234 5678".plainDigits, "01012345678")
        XCTAssertEqual("０１０".plainDigits, "010", "전각 숫자는 0~9로 바꾼다")
        XCTAssertEqual("1²①½".plainDigits, "1", "숫자 모양 글자는 버린다")
    }

    func testVisibleText() {
        XCTAssertTrue("하늘".hasVisibleText)
        XCTAssertFalse("   ".hasVisibleText)
        XCTAssertFalse("\u{200B}\u{200D}".hasVisibleText, "폭 없는 글자만 있으면 빈 것으로 본다")
    }

    func testPhoneNumbers() {
        let korea = PhoneCountry.all[0]
        XCTAssertTrue(korea.isValid("01012345678"))
        XCTAssertFalse(korea.isValid("0101234"))
        XCTAssertEqual(korea.key("+82 10-1234-5678"), korea.key("010-1234-5678"), "표기만 다른 같은 번호는 같게 본다")
    }

    func testRegionNames() {
        XCTAssertTrue(OnboardingModel.isValidRegion("마포구"))
        XCTAssertTrue(OnboardingModel.isValidRegion("성남시"))
        XCTAssertTrue(OnboardingModel.isValidRegion("양평군"))
        XCTAssertFalse(OnboardingModel.isValidRegion("서울특별시"), "구까지 적어야 한다")
        XCTAssertFalse(OnboardingModel.isValidRegion("서울시"))
        XCTAssertFalse(OnboardingModel.isValidRegion("마포"))
        XCTAssertFalse(OnboardingModel.isValidRegion("Mapo-gu"))
        XCTAssertFalse(OnboardingModel.isValidRegion("서울 마포구"), "한 단어여야 한다")
    }

    func testSocialIdCleaning() {
        XCTAssertEqual(SocialKind.clean("@haneul.day"), "haneul.day")
        XCTAssertEqual(SocialKind.clean("https://instagram.com/haneul_day/"), "haneul_day")
        XCTAssertEqual(SocialKind.clean(" 한글 id! "), "id")
        XCTAssertEqual(SocialKind.clean("https://www.instagram.com/haneul.day?igsh=MTc4bmFu"), "haneul.day", "주소 뒤의 ?… 는 아이디가 아니다")
        XCTAssertEqual(SocialKind.clean("https://www.tiktok.com/@sb.run?_t=8abc#top"), "sb.run")
        XCTAssertEqual(SocialKind.clean(String(repeating: "a", count: 40)).count, 30)
    }

    func testMBTINeedsAllFourLetters() {
        let model = makeModel()
        model.mbti = ["E", "N", nil, "P"]
        XCTAssertNil(model.mbtiText)
        model.mbti = ["E", "N", "F", "P"]
        XCTAssertEqual(model.mbtiText, "ENFP")
        model.pets = .often
        model.weekend = .sometimes
        model.clearExtras()
        XCTAssertNil(model.mbtiText)
        XCTAssertNil(model.pets, "건너뛰면 새 습관 항목도 비운다")
        XCTAssertNil(model.weekend)
    }

    // MARK: 지역 이름, 지도 자리, 실제 GPS

    func testRenamingKeepsGPS() {
        let model = makeModel()
        model.setGPS(hongdae)
        XCTAssertTrue(model.applyGPSRegion("마포구", at: hongdae, revision: model.regionRevision))
        XCTAssertTrue(model.regionIsFromGPS)

        model.setRegionName("강남구")
        XCTAssertEqual(model.region, "강남구")
        XCTAssertEqual(model.gpsCoordinate?.latitude, hongdae.latitude, "지역 이름을 고쳐도 실제 GPS는 그대로다")
        XCTAssertNil(model.regionCoordinate, "예전 이름의 지도 자리는 비운다")
        XCTAssertFalse(model.regionIsFromGPS)

        model.setRegionName("")
        XCTAssertEqual(model.gpsCoordinate?.longitude, hongdae.longitude, "이름을 지워도 실제 GPS는 그대로다")
    }

    func testGPSStaysWhenAddressLookupFails() {
        let model = makeModel()
        model.setGPS(hongdae)  // 주소를 찾지 못해 applyGPSRegion을 부르지 못한 경우
        XCTAssertEqual(model.gpsCoordinate?.latitude, hongdae.latitude)
        XCTAssertEqual(model.region, "")
        XCTAssertNil(model.regionCoordinate)
    }

    func testLateGPSNameDoesNotOverwriteANewerChoice() {
        let model = makeModel()
        let started = model.regionRevision  // 위치 찾기를 시작한 때
        model.setRegionName("강남구")         // 찾는 사이에 사용자가 직접 고름
        model.setGPS(hongdae)
        XCTAssertFalse(model.applyGPSRegion("마포구", at: hongdae, revision: started))
        XCTAssertEqual(model.region, "강남구")
        XCTAssertNil(model.regionCoordinate)
        XCTAssertEqual(model.gpsCoordinate?.latitude, hongdae.latitude, "그래도 실제 좌표는 남는다")
    }

    func testLateSearchDoesNotOverwriteANewerChoice() {
        let model = makeModel()
        model.setRegionName("마포구")
        let first = model.regionRevision
        model.setRegionName("강남구")
        let second = model.regionRevision
        XCTAssertFalse(model.applySearch(hongdae, revision: first), "먼저 시작한 검색이 늦게 끝나면 버린다")
        XCTAssertNil(model.regionCoordinate)
        XCTAssertTrue(model.applySearch(gangnam, revision: second))
        XCTAssertEqual(model.regionCoordinate?.latitude, gangnam.latitude)
    }

    func testSearchNeverTouchesGPS() {
        let model = makeModel()
        model.setGPS(hongdae)
        model.setRegionName("강남구")
        XCTAssertTrue(model.applySearch(gangnam, revision: model.regionRevision))
        XCTAssertEqual(model.gpsCoordinate?.latitude, hongdae.latitude)
        XCTAssertEqual(model.regionCoordinate?.latitude, gangnam.latitude)
    }

    func testTypingWithoutLocationPermission() {
        let model = makeModel()  // 위치를 거절한 경우: GPS 없이 이름만 적는다
        model.setRegionName("마포구")
        XCTAssertNil(model.gpsCoordinate)
        XCTAssertTrue(OnboardingModel.isValidRegion(model.region))
    }

    // MARK: 끝내기

    func testFinishHandsValuesToTheApp() {
        let model = makeModel()
        let store = AppStore()
        model.nickname = " 하늘 "
        model.verifiedAge = 24
        model.gender = .female
        model.bio = "주말엔 새로 생긴 카페를 찾아다녀요\n"
        model.interests = ["coffee", "run"]
        model.phone = "01012345678"
        model.height = 165
        model.mbti = ["I", "N", "F", "J"]
        model.socials = ["instagram": "haneul.day"]
        model.pets = .often
        model.texting = .sometimes
        model.weekend = Habit.none
        model.inviter = OnboardingInviter(token: "t", name: "지우")
        model.finish(into: store, teammate: OnboardingTeammate(name: "지우"))
        XCTAssertEqual(store.me.name, "하늘")
        XCTAssertEqual(store.me.age, 24)
        XCTAssertEqual(store.me.gender, .female)
        XCTAssertEqual(store.me.bio, "주말엔 새로 생긴 카페를 찾아다녀요")
        XCTAssertEqual(store.me.interests.count, 2)
        XCTAssertEqual(store.me.height, 165)
        XCTAssertEqual(store.me.mbti, "INFJ")
        XCTAssertEqual(store.me.socials["instagram"], "haneul.day")
        XCTAssertEqual(store.me.pets, "often")
        XCTAssertEqual(store.me.texting, "sometimes")
        XCTAssertEqual(store.me.weekend, "none")
        XCTAssertEqual(store.inviter?.name, "지우")
        XCTAssertEqual(store.phase, .main)
        XCTAssertNil(model.inviter, "초대 링크는 한 번 쓰면 지운다")
    }

    func testFinishWithoutTeammateLeavesNoTeam() {
        let model = makeModel()
        let store = AppStore()
        model.nickname = "하늘"
        model.finish(into: store, teammate: nil)
        XCTAssertNil(store.inviter, "수락한 친구가 없으면 팀을 만들지 않는다")
        XCTAssertTrue(store.invited.isEmpty)
    }

    /// 초대를 보낸 친구들은 가입 뒤 "답장을 기다려요" 화면으로 넘어간다. 가입한 친구는 앱 알림, 아닌 친구는 문자로 초대가 갔다.
    func testFinishHandsInvitedFriendsToTheApp() {
        let model = makeModel()
        let store = AppStore()
        model.nickname = "하늘"
        let member = ReelMember(nickname: "민서", age: 25, region: "마포구", bio: "", interests: [], colorIndex: 2)
        model.invited = [
            OnboardingFriend(name: "김민서", phone: "01011112222", phones: ["01011112222"], member: member),
            OnboardingFriend(name: "지우", phone: "01033334444", phones: ["01033334444"])
        ]
        model.finish(into: store, teammate: nil)
        XCTAssertEqual(store.invited.map(\.name), ["민서", "지우"])
        XCTAssertEqual(store.invited.map(\.isMember), [true, false])
        XCTAssertEqual(store.invited.map(\.id), ["+821011112222", "+821033334444"], "초대한 번호는 국제 표준 형식으로 넘긴다")
        XCTAssertTrue(store.invited.allSatisfy { !$0.hasAccepted }, "처음에는 아무도 수락하지 않았다")
        XCTAssertNil(store.inviter, "수락하기 전에는 팀원이 없다")
        XCTAssertEqual(store.phase, .main)
    }

    /// 초대 링크로 가입했지만 초대한 친구가 아직 팀원을 고르지 않았으면, 수락한 초대로 남겨 두고 그 결정을 기다린다.
    func testInvitedPersonWithoutTeamKeepsTheAcceptedInvite() {
        let model = makeModel()
        let store = AppStore()
        model.nickname = "하늘"
        model.inviter = OnboardingInviter(token: "t", name: "지우")
        model.finish(into: store, teammate: nil)
        XCTAssertNil(store.inviter, "아직 팀이 아니다")
        XCTAssertEqual(store.acceptedInvite?.name, "지우")
        XCTAssertEqual(store.acceptedInvite?.token, "t")
    }

    /// 가입을 마친 뒤 "친구 초대하기"로 돌아와 다시 끝내도, 가입 저장을 또 부르지 않는다.
    func testCompletingTwiceRegistersOnce() async throws {
        let model = makeModel()
        model.isRegistered = true
        let store = AppStore()
        model.nickname = "하늘"
        // 연결 전 서비스의 register는 늘 실패하므로, 다시 불렀다면 여기서 오류가 난다.
        try await model.complete(into: store)
        XCTAssertEqual(store.phase, .main)
        model.begin(with: .apple)
        XCTAssertFalse(model.isRegistered, "새로 가입을 시작하면 기록을 지운다")
    }

    // MARK: 전화번호 인증으로 가입하는 길

    func testPhoneSignupFlowAsksPhoneBirthAndGenderInsteadOfPass() {
        XCTAssertEqual(OnboardingStep.phoneFlow, [.phone, .code, .birth, .face, .region, .nickname, .gender, .bio, .interests, .extras, .done, .friend])
        XCTAssertFalse(OnboardingStep.flow.contains(.birth), "PASS 길에서는 생일을 따로 묻지 않는다")
    }

    func testStartPhoneSignupFromThePassScreen() {
        let model = makeModel()
        model.hasConsented = true
        model.advance(from: nil)
        XCTAssertEqual(model.path, [.identity])
        model.startPhoneSignup()
        XCTAssertTrue(model.usesPhoneSignup)
        XCTAssertEqual(model.path, [.identity, .phone])
        model.advance(from: .phone)
        model.advance(from: .code)
        XCTAssertEqual(model.path.last, .birth)
        model.advance(from: .birth)
        XCTAssertEqual(model.path.last, .face, "생일 다음은 얼굴 사진이다 (PASS는 거치지 않는다)")
        XCTAssertGreaterThan(model.progress(.face), model.progress(.birth))
    }

    func testBirthSetsSelfReportedAgeAndBlocksUnder19() {
        let model = makeModel()
        let calendar = Calendar(identifier: .gregorian)
        let today = calendar.date(from: DateComponents(year: 2026, month: 12, day: 18))!
        XCTAssertFalse(model.setBirth(calendar.date(from: DateComponents(year: 2007, month: 12, day: 19))!, today: today), "만 19세 하루 전")
        XCTAssertNil(model.verifiedAge)
        XCTAssertTrue(model.setBirth(calendar.date(from: DateComponents(year: 2007, month: 12, day: 18))!, today: today))
        XCTAssertEqual(model.verifiedAge, 19)
        XCTAssertTrue(model.ageIsSelfReported, "생일로 정한 나이는 확인된 값이 아니다")
        model.applyPass(PassIdentity(age: 24, gender: .male, phone: nil))
        XCTAssertFalse(model.ageIsSelfReported)
        XCTAssertEqual(model.verifiedAge, 24)
    }

    func testGoingBackToPassScreenReturnsToPassFlow() {
        let model = makeModel()
        model.hasConsented = true
        model.advance(from: nil)
        model.startPhoneSignup()
        model.phone = "01099998888"
        model.advance(from: .phone)
        XCTAssertTrue(model.usesPhoneSignup)

        // 뒤로 두 번: PASS 화면으로 돌아온다
        model.path = [.identity]
        XCTAssertFalse(model.usesPhoneSignup, "PASS 화면으로 돌아오면 저절로 PASS 길이다")
        model.applyPass(PassIdentity(age: 24, gender: .female, phone: "010-1234-5678"))
        XCTAssertEqual(model.phone, "01012345678", "적다 만 번호가 아니라 PASS가 확인한 번호를 쓴다")
        model.advance(from: .identity)
        XCTAssertEqual(model.path, [.identity, .face])

        // 동의 화면까지 돌아가도 다시 PASS 화면부터다
        model.path = []
        model.advance(from: nil)
        XCTAssertEqual(model.path, [.identity])
    }

    func testPhonePathProgressNeverGoesBackward() {
        let model = makeModel()
        model.hasConsented = true
        model.advance(from: nil)
        let atPass = model.progress(.identity)
        model.startPhoneSignup()
        XCTAssertGreaterThan(model.progress(.phone), atPass)
        XCTAssertEqual(model.progress(.friend), 1, accuracy: 0.0001)
    }

    // MARK: PASS 미성년 기록

    func testUnderageRecordSurvivesRestartAndBlocksPhonePath() {
        let name = "underage-test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }

        let first = OnboardingModel(service: UnconnectedOnboardingService(), defaults: defaults)
        XCTAssertFalse(first.isUnderageByPass)
        first.recordUnderage()

        // 처음으로 돌아가서 다시 시작해도, 앱을 껐다 켜도 남는다
        first.begin(with: .apple)
        XCTAssertTrue(first.isUnderageByPass)
        let second = OnboardingModel(service: UnconnectedOnboardingService(), defaults: defaults)
        XCTAssertTrue(second.isUnderageByPass)

        // 전화번호 인증 길로 돌아 들어갈 수 없다
        second.hasConsented = true
        second.advance(from: nil)
        second.startPhoneSignup()
        XCTAssertEqual(second.path, [.identity])

        second.clearUnderageRecord()
        XCTAssertFalse(OnboardingModel(service: UnconnectedOnboardingService(), defaults: defaults).isUnderageByPass)
    }

    // MARK: 키 범위

    func testHeightRangeFollowsGender() {
        let model = makeModel()
        XCTAssertEqual(model.heightRange, 140...200, "성별을 모르면 넓게")
        model.gender = .female
        XCTAssertEqual(model.heightRange, 140...185)
        model.gender = .male
        XCTAssertEqual(model.heightRange, 150...200)
        model.gender = .other
        XCTAssertEqual(model.heightRange, 140...200)
    }

    func testHeightRangeKeepsAnAlreadyPickedHeight() {
        let model = makeModel()
        model.gender = .female
        model.height = 190
        XCTAssertEqual(model.heightRange, 140...190, "이미 고른 키가 목록에서 사라지면 안 된다")
    }
}
