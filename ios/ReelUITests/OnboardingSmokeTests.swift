import XCTest

/// 온보딩이 처음부터 끝까지 이어지는지 보는 간단한 화면 시험. 개발(Debug) 빌드의 시연 서비스로 돈다.
/// `-fast YES`는 시연 서비스의 기다리는 시간을 줄인다.
final class OnboardingSmokeTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-fast", "YES", "-AppleLanguages", "(ko)", "-AppleLocale", "ko_KR"]
    }

    private func tap(_ label: String, file: StaticString = #filePath, line: UInt = #line) {
        let button = app.buttons[label].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 10), "버튼이 없다: \(label)", file: file, line: line)
        button.tap()
    }

    private func see(_ text: String, file: StaticString = #filePath, line: UInt = #line) {
        let found = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
        XCTAssertTrue(found.waitForExistence(timeout: 10), "글이 보이지 않는다: \(text)", file: file, line: line)
    }

    /// 입력칸이 글자마다 모양을 다듬기 때문에(010-1234-5678) 한 글자씩 넣는다. 한꺼번에 넣으면 글자가 빠질 수 있다.
    private func type(_ text: String, into field: XCUIElement) {
        for character in text { field.typeText(String(character)) }
    }

    private func shot(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// 시작 → 가입 → 동의(첫 화면) → PASS 실패에서 다시 → 얼굴 확인 → 지역.
    /// 전화번호와 성별은 PASS가 알려 주므로 따로 묻지 않는다.
    func testSignupFromStartToRegionWithPassFailureRecovery() {
        app.launch()
        tap("처음이라면 회원가입")
        tap("Apple로 가입")

        // 개인정보를 받기 전에 동의가 먼저 나온다.
        see("먼저 약관을 확인해요")
        shot("01-consent")
        tap("모두 동의해요")
        tap("다음")

        // 시연 메뉴(길게 누르기)로 PASS 실패를 한 번 일으킨 뒤 다시 인증한다.
        let pass = app.buttons["PASS로 인증하기"].firstMatch
        XCTAssertTrue(pass.waitForExistence(timeout: 10))
        XCTAssertFalse(app.textFields["전화번호"].exists, "전화번호는 따로 묻지 않는다")
        shot("02-pass")
        pass.press(forDuration: 1.2)
        tap("시연: 인증 실패")
        see("인증을 마치지 못했어요")
        shot("03-pass-failed")
        tap("다시 인증하기")
        see("본인인증을 마쳤어요")
        shot("04-identity")
        tap("계속")

        tap("사진 찍기")  // 시뮬레이터에서는 예시 사진을 쓴다
        tap("이 사진 쓰기")
        see("사진 정말 잘 나왔어요!")
        shot("05-face")
        tap("계속")

        // 제목은 위치 권한에 따라 달라진다(허용이면 "마포구, 맞나요?"처럼 바뀐다). 그래서 늘 있는 버튼으로 확인한다.
        XCTAssertTrue(app.buttons["이 동네로 할게요"].waitForExistence(timeout: 10), "지역 화면까지 와야 한다")
        shot("06-region")
    }

    /// 선택 정보를 건너뛰고 → 카드를 만드는 동안 기다림 → 완성 카드 → 친구 초대는 나중에 → 가입 뒤 팀 흐름(팀원 없음).
    func testSkipExtrasAndFinish() {
        app.launchArguments += ["-onboarding", "-step", "extras"]
        app.launch()
        see("조금 더 알려 주세요")
        shot("07-extras")
        tap("건너뛰기")
        see("프로필이 완성됐어요!")
        shot("08-done")
        // 친구 초대는 완성 카드 다음, 가입의 마지막 단계다.
        tap("다음")
        see("같이 나갈 친구를 골라요")
        shot("09-friend")
        tap("나중에")
        // 가입이 끝나면 팀 흐름으로 간다. 초대를 보내지 않았으니 기다릴 친구가 없다.
        see("아직 팀원이 없어요")
        see("친구를 초대하면 팀이 만들어져요.")
        shot("10-team-empty")
        // 초대를 건너뛴 사람은 친구 고르기로 돌아갈 수 있다.
        tap("친구 초대하기")
        see("같이 나갈 친구를 골라요")
    }

    /// 가입 뒤 팀 흐름: 우리 팀이 생겼어요 → 팀 이름 → 되는 날 → 하고 싶은 것 → 약속 올림.
    /// `-teamstage created`는 친구가 이미 수락한 상태에서 시작한다.
    func testTeamFlowFromCreatedToReady() {
        app.launchArguments += ["-teamstage", "created"]
        app.launch()
        see("우리 팀이 생겼어요!")
        shot("11-team-created")
        tap("팀 프로필 만들기")
        see("팀 이름을 지어 주세요")
        tap("하늘지우")  // 두 사람 이름으로 만든 예시
        tap("다음")
        see("언제 만날까요?")
        let day = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "요일")).firstMatch
        XCTAssertTrue(day.waitForExistence(timeout: 10), "고를 날이 보여야 한다")
        day.tap()
        tap("다음")
        see("만나서 뭐 할까요?")
        tap("밥")
        tap("약속 올리기")
        see("약속을 올렸어요!")
        see("하늘지우")
        shot("12-team-ready")
    }
}
