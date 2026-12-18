import XCTest
@testable import Reel

/// 시연용 가짜 동작이 출시 빌드로 새지 않는지, 시연 서비스가 약속대로 움직이는지 시험한다.
@MainActor
final class OnboardingServiceTests: XCTestCase {
    func testSessionResetClearsAccountState() {
        let store = AppStore()
        store.me = User(id: "me", name: "이전 사용자", age: 27, gender: .female, colorIndex: 0)
        store.phone = "01012345678"
        store.inviter = User(id: "friend", name: "친구", age: 27, gender: .female, colorIndex: 0)
        store.tagline = "이전 소개"
        store.phase = .main

        store.clearSession()

        XCTAssertEqual(store.me.name, "")
        XCTAssertEqual(store.me.age, 0)
        XCTAssertEqual(store.phone, "")
        XCTAssertNil(store.inviter)
        XCTAssertEqual(store.tagline, "")
        XCTAssertEqual(store.phase, .welcome)
    }

    func testKeychainStorageUpdatesAndDeletesAnIsolatedSession() throws {
        let storage = ReelKeychainStorage(service: "app.reel.test." + UUID().uuidString)
        let key = "session"
        defer { try? storage.remove(key: key) }
        XCTAssertNil(try storage.retrieve(key: key))
        try storage.remove(key: key)
        try storage.store(key: key, value: Data([1]))
        XCTAssertEqual(try storage.retrieve(key: key), Data([1]))
        try storage.store(key: key, value: Data([2]))
        XCTAssertEqual(try storage.retrieve(key: key), Data([2]))
        try storage.remove(key: key)
        XCTAssertNil(try storage.retrieve(key: key))
    }

    private let photo = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { context in
        UIColor.gray.setFill()
        context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
    }

    private func assertNotConnected(_ work: () async throws -> Void, _ name: String, line: UInt = #line) async {
        do {
            try await work()
            XCTFail("\(name): 연결 전에는 성공하면 안 된다", line: line)
        } catch {
            XCTAssertEqual(error as? OnboardingFailure, .notConnected, name, line: line)
        }
    }

    // MARK: 출시 빌드용 서비스는 전부 막는다

    func testUnconnectedServiceFailsClosed() async {
        let service = LiveOnboardingService(backend: nil)
        let model = OnboardingModel(service: service)
        await assertNotConnected({ _ = try await service.signIn(with: .apple) }, "로그인")
        await assertNotConnected({ _ = try await service.verifyIdentity() }, "본인인증")
        await assertNotConnected({ try await service.checkFace(photo) }, "얼굴 확인")
        await assertNotConnected({ try await service.sendInvites(to: ["+82 10-1234-5678"]) }, "초대")
        await assertNotConnected({ _ = try await service.makeAIPhotos(from: photo) }, "AI 사진")
        await assertNotConnected({ _ = try await service.register(model) }, "가입 저장")
        XCTAssertNil(service.member(forPhoneKey: "821012345678"))
        XCTAssertNil(service.inviter(token: "abc", nameHint: "지우"))
        XCTAssertNil(service.interestPeople(for: "coffee"))
    }

    func testUnconnectedModelHasNoDemoShortcuts() {
        let model = OnboardingModel(service: LiveOnboardingService(backend: nil))
        var ran = false
        XCTAssertTrue(model.demoChoices([("실패", .failed)]) { ran = true }.isEmpty, "실패 고르기 메뉴가 없다")
        XCTAssertFalse(ran)
        model.hasConsented = true
        model.advance(from: nil)
        model.startPhoneSignup()
        XCTAssertEqual(model.path, [.identity])
        model.openInvite(URL(string: "reel://friend-team-invite/abc?name=%EC%A7%80%EC%9A%B0")!)
        XCTAssertNil(model.inviter, "서버 없이 초대한 사람을 지어내지 않는다")
    }

    /// 이 시험은 개발(Debug) 빌드에서 돈다. 출시(Release) 빌드에 시연 코드가 없는지는 CI가 빌드 결과물에서 따로 확인한다.
    func testDebugBuildDefaultsToRealService() {
        XCTAssertFalse(OnboardingBuild.isDemo)
        XCTAssertTrue(OnboardingBuild.makeService() is LiveOnboardingService)
    }

    // MARK: 시연 서비스

    private func makeDemo() -> DemoOnboardingService {
        let name = "reel.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        addTeardownBlock { defaults.removePersistentDomain(forName: name) }
        let demo = DemoOnboardingService(defaults: defaults)
        demo.pace = 0
        return demo
    }

    func testPhoneFormattingForDemoContactDisplay() {
        let region = PhoneCountry.all[0]
        let international = "+82 10-1234-5678"
        XCTAssertEqual(region.digits(from: international), "01012345678")
        XCTAssertEqual(region.key(international), region.key("010-1234-5678"))
    }

    func testForcedFailureHappensOnce() async throws {
        let demo = makeDemo()
        let model = OnboardingModel(service: demo)
        var runs = 0
        let choices = model.demoChoices([("인증 실패", .failed), ("만 19세 미만", .underage)]) { runs += 1 }
        XCTAssertEqual(choices.map(\.0), ["인증 실패", "만 19세 미만"])
        choices[1].1()
        XCTAssertEqual(runs, 1)
        do {
            _ = try await demo.verifyIdentity()
            XCTFail("고른 실패가 나와야 한다")
        } catch {
            XCTAssertEqual(error as? OnboardingFailure, .underage)
        }
        let identity = try await demo.verifyIdentity()
        XCTAssertGreaterThanOrEqual(identity.age, 19, "실패는 한 번만 적용된다")
        XCTAssertNotNil(identity.gender, "PASS가 성별을 알려 준다")
        XCTAssertNotNil(identity.phone, "PASS가 전화번호를 알려 준다")
    }

    func testRegisterRemembersTheAccountAndTeammate() async throws {
        let demo = makeDemo()
        let model = OnboardingModel(service: demo)
        model.begin(with: .google)
        let before = try await demo.signIn(with: .google)
        XCTAssertFalse(before)
        model.openInvite(URL(string: "https://example.com/friend-team-invite/abc123?name=%EB%AF%BC%EC%A7%80")!)
        XCTAssertEqual(model.inviter?.token, "abc123")
        XCTAssertEqual(model.inviter?.name, "민지")
        let teammate = try await demo.register(model)
        XCTAssertEqual(teammate?.name, "민지")
        let after = try await demo.signIn(with: .google)
        XCTAssertTrue(after)
        let other = try await demo.signIn(with: .apple)
        XCTAssertFalse(other)
        model.deleteAccount()
        let deleted = try await demo.signIn(with: .google)
        XCTAssertFalse(deleted, "계정을 지우면 가입 기록도 없어진다")
        XCTAssertNil(model.inviter)
    }

    func testInviteLinks() {
        let model = OnboardingModel(service: makeDemo())
        model.openInvite(URL(string: "reel://friend-team-invite/tok1")!)
        XCTAssertEqual(model.inviter?.token, "tok1")
        model.inviter = nil
        model.openInvite(URL(string: "https://example.com/other/tok1")!)
        XCTAssertNil(model.inviter, "다른 주소는 무시한다")
        model.openInvite(URL(string: "reel://friend-team-invite/")!)
        XCTAssertNil(model.inviter, "토큰이 없으면 무시한다")
    }

    func testDemoAIPhotosReportDroppedOnes() async throws {
        let result = try await makeDemo().makeAIPhotos(from: photo)
        XCTAssertEqual(result.kept.count, 3)
        XCTAssertEqual(result.dropped, 1)
    }
}
