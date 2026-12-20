import XCTest
@testable import Reel

/// 시연용 가짜 동작이 출시 빌드로 새지 않는지, 시연 서비스가 약속대로 움직이는지 시험한다.
@MainActor
final class OnboardingServiceTests: XCTestCase {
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
        let service = UnconnectedOnboardingService()
        let model = OnboardingModel(service: service)
        await assertNotConnected({ _ = try await service.signIn(with: .apple) }, "로그인")
        await assertNotConnected({ try await service.sendCode(to: "+82 10-1234-5678") }, "문자 보내기")
        await assertNotConnected({ try await service.checkCode("1234", for: "+82 10-1234-5678") }, "인증번호 확인")
        await assertNotConnected({ _ = try await service.verifyIdentity() }, "본인인증")
        await assertNotConnected({ try await service.checkFace(photo) }, "얼굴 확인")
        await assertNotConnected({ try await service.sendInvites(to: ["+82 10-1234-5678"]) }, "초대")
        await assertNotConnected({ _ = try await service.makeAIPhotos(from: photo) }, "AI 사진")
        await assertNotConnected({ _ = try await service.register(model) }, "가입 저장")
        await assertNotConnected({ try await service.saveProfile(model) }, "프로필 저장")
        await assertNotConnected({ _ = try await service.nextAcceptance(excluding: []) }, "수락한 친구 기다리기")
        await assertNotConnected({ _ = try await service.chooseTeammate(phone: "+821012345678") }, "팀원 고르기")
        await assertNotConnected({ try await service.answerInvite(token: "abc", accept: true) }, "받은 초대에 답하기")
        await assertNotConnected({ _ = try await service.waitForInviterChoice(token: "abc") }, "초대한 친구의 선택 기다리기")
        await assertNotConnected({ try await service.saveTeam(TeamProfile(name: "하늘지우")) }, "팀 저장")
        await assertNotConnected({ _ = try await service.teammateDays() }, "팀원이 고른 날")
        await assertNotConnected({ _ = try await service.activityIdeas() }, "활동 추천")
        await assertNotConnected({ try await service.savePlan(TeamPlan(days: [.now], activities: [TeamActivity(ideaID: "meal", title: "밥")])) }, "약속 올리기")
        await assertNotConnected({ _ = try await service.expectedMatchWait() }, "예상 대기 시간")
        await assertNotConnected({ _ = try await service.teammateProfile() }, "팀원 프로필")
        XCTAssertNil(service.member(forPhoneKey: "821012345678"))
        XCTAssertNil(service.inviter(token: "abc", nameHint: "지우"))
        XCTAssertNil(service.interestPeople(for: "coffee"))
    }

    func testUnconnectedModelHasNoDemoShortcuts() {
        let model = OnboardingModel(service: UnconnectedOnboardingService())
        var ran = false
        XCTAssertTrue(model.demoChoices([("실패", .failed)]) { ran = true }.isEmpty, "실패 고르기 메뉴가 없다")
        XCTAssertFalse(ran)
        model.openInvite(URL(string: "reel://friend-team-invite/abc?name=%EC%A7%80%EC%9A%B0")!)
        XCTAssertNil(model.inviter, "서버 없이 초대한 사람을 지어내지 않는다")
    }

    /// 이 시험은 개발(Debug) 빌드에서 돈다. 출시(Release) 빌드에 시연 코드가 없는지는 CI가 빌드 결과물에서 따로 확인한다.
    func testDebugBuildUsesDemoService() {
        XCTAssertTrue(OnboardingBuild.isDemo)
        XCTAssertTrue(OnboardingBuild.makeService() is DemoOnboardingService)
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

    func testDemoCode() async throws {
        let demo = makeDemo()
        try await demo.sendCode(to: "+82 10-1234-5678")
        try await demo.checkCode("123456", for: "+82 10-1234-5678")
        do {
            try await demo.checkCode("000000", for: "+82 10-1234-5678")
            XCTFail("000000은 틀린 번호로 다룬다")
        } catch {
            XCTAssertEqual(error as? OnboardingFailure, .wrongCode)
        }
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
        // 초대 링크로 가입해도 바로 팀이 되지 않는다. 초대한 친구가 수락한 사람 중에서 고를 때까지 기다린다.
        let teammate = try await demo.register(model)
        XCTAssertNil(teammate)
        let after = try await demo.signIn(with: .google)
        XCTAssertTrue(after)
        let other = try await demo.signIn(with: .apple)
        XCTAssertFalse(other)
        model.deleteAccount()
        let deleted = try await demo.signIn(with: .google)
        XCTAssertFalse(deleted, "계정을 지우면 가입 기록도 없어진다")
        XCTAssertNil(model.inviter)
    }

    /// 초대를 보낸 사람은 가입 직후 팀원이 없다. 수락한 친구가 한 명씩 알려지고, 그중 한 명을 골라야 팀이 된다.
    func testAcceptancesArriveOneByOneAndTheInviterChooses() async throws {
        let demo = makeDemo()
        let model = OnboardingModel(service: demo)
        model.begin(with: .apple)
        let teammate = try await demo.register(model)
        XCTAssertNil(teammate, "초대를 보낸 사람은 가입 직후에 아직 팀원이 없다")
        let phones = ["+821011112222", "+821033334444"]
        try await demo.sendInvites(to: phones)
        let first = try await demo.nextAcceptance(excluding: [])
        XCTAssertEqual(first, phones[0], "수락한 친구는 초대를 보낸 번호 그대로 알려 준다")
        let second = try await demo.nextAcceptance(excluding: [first])
        XCTAssertEqual(second, phones[1], "이미 알고 있는 친구는 다시 알려 주지 않는다")
        let chosen = try await demo.chooseTeammate(phone: second)
        XCTAssertTrue(chosen.name.isEmpty, "이름이 비어 있으면 앱이 알고 있는 이름을 쓴다")
    }

    /// "초대 다시 보내기"는 같은 번호로 sendInvites를 다시 부른다. 같은 친구가 두 번 생기지 않는다.
    func testResendingInvitesDoesNotDuplicateFriends() async throws {
        let demo = makeDemo()
        let phones = ["+821011112222", "+821033334444"]
        try await demo.sendInvites(to: phones)
        try await demo.sendInvites(to: phones)
        XCTAssertEqual(demo.invitedPhones, phones)
    }

    /// 다시 보내기 간격은 0보다 커야 한다(친구에게 연달아 가지 않게).
    func testResendGapIsPositive() {
        XCTAssertGreaterThan(TeamFlowView.resendGap, 0)
    }

    /// 초대 링크로 가입한 사람은 초대한 친구의 선택을 기다린다.
    func testInvitedPersonWaitsForTheInvitersChoice() async throws {
        let mate = try await makeDemo().waitForInviterChoice(token: "abc123")
        XCTAssertTrue(mate.name.isEmpty, "이름이 비어 있으면 앱이 알고 있는 초대한 친구의 이름을 쓴다")
    }

    func testActivityIdeasAreDistinct() async throws {
        let ideas = try await makeDemo().activityIdeas()
        XCTAssertFalse(ideas.isEmpty, "첫 번째 추천이 입력칸의 예시로 쓰인다")
        XCTAssertEqual(Set(ideas.map(\.id)).count, ideas.count, "추천끼리 id가 겹치지 않는다")
        XCTAssertTrue(ideas.allSatisfy { $0.ideaID != nil && !$0.title.isEmpty })
        XCTAssertEqual(TeamActivity(ideaID: nil, title: "성수에서 저녁").id, "typed:성수에서 저녁", "직접 적은 활동은 글자로 구분한다")
    }

    func testExpectedWaitAndTeammateProfile() async throws {
        let demo = makeDemo()
        let wait = try await demo.expectedMatchWait()
        XCTAssertGreaterThan(wait ?? 0, 0)
        let profile = try await demo.teammateProfile()
        XCTAssertFalse(profile.detail.isEmpty)
    }

    func testTeammateDaysStayInsideTheNextTwoWeeks() async throws {
        let days = try await makeDemo().teammateDays()
        XCTAssertFalse(days.isEmpty)
        let today = Calendar.current.startOfDay(for: .now)
        let last = Calendar.current.date(byAdding: .day, value: TeamPlan.dayCount - 1, to: today)!
        for day in days {
            XCTAssertEqual(day, Calendar.current.startOfDay(for: day), "날은 하루의 시작으로 맞춘다")
            XCTAssertTrue((today...last).contains(day), "고를 수 있는 \(TeamPlan.dayCount)일 안의 날이어야 한다: \(day)")
        }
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
