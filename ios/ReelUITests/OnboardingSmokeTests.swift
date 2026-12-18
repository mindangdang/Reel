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

    /// 시작 → 가입 → 동의(첫 화면) → 전화번호 → 틀린 인증번호에서 다시 → 본인인증 → 얼굴 확인 → 지역.
    func testSignupFromStartToRegionWithWrongCodeRecovery() {
        app.launch()
        tap("처음이라면 회원가입")
        tap("Apple로 가입")

        // 개인정보를 받기 전에 동의가 먼저 나온다.
        see("먼저 약관을 확인해요")
        shot("01-consent")
        XCTAssertFalse(app.textFields["전화번호"].exists, "동의 전에는 전화번호를 묻지 않는다")
        tap("모두 동의해요")
        tap("다음")

        let phone = app.textFields["전화번호"]
        XCTAssertTrue(phone.waitForExistence(timeout: 10))
        phone.tap()
        type("01012345678", into: phone)
        XCTAssertEqual(phone.value as? String, "010-1234-5678")
        shot("02-phone")
        tap("다음")

        let code = app.textFields["인증번호 네 자리"]
        XCTAssertTrue(code.waitForExistence(timeout: 10))
        code.tap()
        type("0000", into: code)  // 시연 서비스가 틀린 번호로 다루는 값
        see("숫자가 달라요")
        shot("03-wrong-code")
        type("1234", into: code)

        tap("PASS로 인증하기")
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

    /// 선택 정보를 건너뛰고 → 완성 카드 → 시작하기 → 가입 결과.
    func testSkipExtrasAndFinish() {
        app.launchArguments += ["-onboarding", "-step", "extras"]
        app.launch()
        see("조금 더 알려 주세요")
        shot("07-extras")
        tap("건너뛰기")
        see("프로필이 완성됐어요!")
        shot("08-done")
        tap("시작하기")
        XCTAssertTrue(app.navigationBars["온보딩 결과"].waitForExistence(timeout: 10), "가입이 끝나면 결과 화면으로 간다")
        see("하늘")
    }
}
