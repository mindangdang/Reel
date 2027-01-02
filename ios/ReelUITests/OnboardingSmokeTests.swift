import XCTest

/// 온보딩이 처음부터 끝까지 이어지는지 보는 간단한 화면 시험. 개발(Debug) 빌드의 시연 서비스로 돈다.
/// `-fast YES`는 시연 서비스의 기다리는 시간을 줄인다.
final class OnboardingSmokeTests: XCTestCase {
    private var app: XCUIApplication!
    /// 나타나기를 기다리는 시간. 바쁜 컴퓨터에서는 화면을 한 번 읽는 데만 10초가 걸린 적이 있어 넉넉히 둔다(나타나면 바로 넘어간다).
    private static let patience: TimeInterval = 30

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-foundation-demo", "-fast", "YES", "-clearUnderage", "YES", "-AppleLanguages", "(ko)", "-AppleLocale", "ko_KR"]
    }

    /// Missing/invalid Local configuration must not fall back to Demo even
    /// with the old Debug shortcut flags. Explicit Demo exit restores the
    /// previous test mode so smoke tests remain isolated.
    func testFoundationModeFailsClosedWithoutPublicKey() {
        app.launchArguments += ["-foundation-local", "-home", "YES"]
        app.launchEnvironment["REEL_LOCAL_PUBLIC_KEY"] = "sb_secret_not_a_public_key"
        defer {
            app.terminate()
            app.launchArguments = ["-foundation-demo"]
            app.launchEnvironment = [:]
            app.launch()
            app.terminate()
        }
        app.launch()
        see("로컬 설정을 확인해 주세요")
        app.terminate()
        app.launchArguments = ["-home", "YES"] // no local flag on relaunch
        app.launch()
        see("로컬 설정을 확인해 주세요")
    }

    private func tap(_ label: String, file: StaticString = #filePath, line: UInt = #line) {
        tap(app.buttons[label].firstMatch, label, file: file, line: line)
    }

    /// 제목과 설명이 한 단추로 읽히는 줄은 글의 일부로 찾는다.
    private func tap(containing text: String, file: StaticString = #filePath, line: UInt = #line) {
        tap(button(containing: text), text, file: file, line: line)
    }

    private func button(containing text: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    private func type(_ text: String, into label: String) {
        let field = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@ OR placeholderValue == %@", label, label)).firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: Self.patience), "글칸이 없다: \(label)")
        field.tap()
        field.typeText(text)
    }

    private func tap(_ button: XCUIElement, _ label: String, file: StaticString, line: UInt) {
        // 존재만으로는 애니메이션 중이거나 가려진 버튼을 누를 수 없다. 실제로 누를 수 있을 때까지 기다린다.
        let ready = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == true AND hittable == true"),
            object: button
        )
        XCTAssertEqual(
            XCTWaiter().wait(for: [ready], timeout: Self.patience),
            .completed,
            "누를 수 있는 버튼이 없다: \(label)",
            file: file,
            line: line
        )
        button.tap()
    }

    private func see(_ text: String, timeout: TimeInterval = OnboardingSmokeTests.patience, file: StaticString = #filePath, line: UInt = #line) {
        // 포스터와 목록 제목은 글자 대신 묶음의 접근성 레이블로 노출된다.
        let found = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
        XCTAssertTrue(found.waitForExistence(timeout: timeout), "글이 보이지 않는다: \(text)", file: file, line: line)
    }

    // iOS 권한 창은 Reel의 SwiftUI alert가 아니라 SpringBoard 소유다.
    private var systemAlert: XCUIElement {
        XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch
    }

    private func denyLocationPrompt() {
        let alert = systemAlert
        XCTAssertTrue(alert.waitForExistence(timeout: 20), "새 위치 권한 창이 나타나야 한다")
        let deny = alert.buttons.matching(
            NSPredicate(format: "label IN %@", ["Don’t Allow", "Don't Allow", "허용 안 함"])
        ).firstMatch
        XCTAssertTrue(deny.waitForExistence(timeout: 5), "위치 권한 창의 거절 버튼이 없다")
        deny.tap()
        let dismissed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: alert)
        XCTAssertEqual(XCTWaiter().wait(for: [dismissed], timeout: 10), .completed, "다음 테스트 전에 권한 창이 닫혀야 한다")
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
        // 실제 위치 권한 경로를 확인하는 테스트에서만 TCC를 초기화한다.
        app.terminate()
        app.resetAuthorizationStatus(for: .location)
        app.launch()
        tap("처음이라면 회원가입")
        tap("Apple로 가입")

        // 개인정보를 받기 전에 동의가 먼저 나온다.
        see("먼저 약관을 확인해요")
        tap("모두 동의해요")
        tap("다음")

        // 시연 메뉴(길게 누르기)로 PASS 실패를 한 번 일으킨 뒤 다시 인증한다.
        let pass = app.buttons["PASS로 인증하기"].firstMatch
        XCTAssertTrue(pass.waitForExistence(timeout: 10))
        XCTAssertFalse(app.textFields["전화번호"].exists, "전화번호는 따로 묻지 않는다")
        pass.press(forDuration: 1.2)
        tap("시연: 인증 실패")
        see("인증을 마치지 못했어요")
        tap("다시 인증하기")
        see("본인인증을 마쳤어요")
        tap("계속")

        tap("사진 찍기")  // 시뮬레이터에서는 예시 사진을 쓴다
        tap("이 사진 쓰기")
        see("사진 정말 잘 나왔어요!")
        tap("계속")

        // 제목은 위치 권한에 따라 달라진다(허용이면 "마포구, 맞나요?"처럼 바뀐다). 그래서 늘 있는 버튼으로 확인한다.
        XCTAssertTrue(app.buttons["이 동네로 할게요"].waitForExistence(timeout: 10), "지역 화면까지 와야 한다")
        denyLocationPrompt()
        XCTAssertTrue(app.buttons["이 동네로 할게요"].waitForExistence(timeout: 10), "위치를 거절해도 지역 화면에 있어야 한다")
    }

    /// 선택 정보를 건너뛰고 → 엎어 둔 카드가 돌아서며 완성 카드 → 친구 초대(건너뛸 수 없음).
    /// 그 뒤 팀 흐름의 "팀원 없음" 화면은 확인용 인자로 따로 열어 본다.
    func testSkipExtrasAndFinish() {
        app.launchArguments += ["-onboarding", "-step", "extras"]
        app.launch()
        see("조금 더 알려 주세요")
        XCTAssertFalse(systemAlert.exists, "지역 화면이 아닌 곳에서 시스템 권한 창이 뜨면 안 된다")
        tap("건너뛰기")
        // 저장 → 로고 그리기 → 카드가 돌아서기까지 이어지는 연출이라 빠른 맥에서도 7초 남짓 걸린다.
        // CI에서는 13초를 넘기기도 해서(2026-12-21 기록: 10초 제한 중 9.3초 사용, 다른 실행은 초과) 넉넉히 기다린다.
        see("프로필이 완성됐어요!", timeout: 30)
        XCTAssertFalse(systemAlert.exists, "완성 카드 위에 시스템 권한 창이 뜨면 안 된다")
        // 친구 초대는 완성 카드 다음, 가입의 마지막 단계다.
        tap("다음")
        see("같이 나갈 친구를 골라요")
        // 친구를 초대해야만 넘어갈 수 있다. "나중에"로 건너뛰는 길은 없다.
        XCTAssertFalse(app.buttons["나중에"].exists, "친구 초대는 건너뛸 수 없어야 한다")
        app.terminate()

        // 초대한 친구가 없는 상태의 팀 화면.
        app.launchArguments.removeLast(3)
        app.launchArguments += ["-teamstage", "waiting", "-teamfriends", "0"]
        app.launch()
        see("같이 나갈 친구를 골라요")
        // 무엇을 하면 되는지 바로 말해 준다.
        see("5명까지 물어보고 한 명을 고르면 돼요.")
        // 이 화면에서 바로 주소록을 연다. 주소록은 시스템 화면이라 누르지는 않는다.
        XCTAssertTrue(app.buttons["주소록 열기"].waitForExistence(timeout: Self.patience), "친구를 고르는 단추가 있어야 한다")
        shot("10-team-empty")
    }

    /// 가입 뒤 팀 흐름: 우리 팀이 생겼어요(잠시 뒤 저절로 넘어간다) → 팀 이름 → 날짜 → 활동 → 장소 → 상대 → 약속 올리기 → 친구의 확인 → 공개 → 약속 고치기.
    /// `-teamstage created`는 친구가 이미 수락한 상태에서 시작한다.
    func testTeamFlowFromCreatedToPublished() {
        app.launchArguments += ["-teamstage", "created"]
        app.launch()
        // 팀이 생겼다는 화면은 몇 초 보였다가 저절로 이름 화면으로 넘어간다. 느린 CI에서는 놓칠 수 있어 다음 화면으로 확인한다.
        // 이름 칸에는 두 사람 이름으로 만든 예시가 미리 들어 있다.
        see("팀 이름, 이대로 갈까요?")
        XCTAssertEqual(app.textFields["팀 이름"].value as? String, "하늘지우")
        shot("11-team-name")
        tap("다음")
        // 친구와 이미 잡은 약속에서 같이 놀 시간만 고른다.
        see("언제 만날까요?")
        let day = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "일요일")).firstMatch
        XCTAssertTrue(day.waitForExistence(timeout: 10), "고를 날이 보여야 한다")
        day.tap()
        tap("다음")
        see("넷이서 뭐 하고 놀까요?")
        // 맨 위 "요즘 인기" 칸의 단추는 고른 팀 수까지 함께 읽힌다("보드게임, 1,950팀이 골랐어요").
        tap(containing: "보드게임")
        shot("12-team-activity")
        tap("다음")
        see("어디서 만날까요?")
        tap("어디든 좋아요")
        shot("13-team-place")
        tap("다음")
        see("어떤 팀을 만날까요?")
        // 조건을 직접 고르고, 새 화면의 선택 상태가 반영된 뒤에 올린다.
        tap("여자 둘")
        let choice = app.buttons["여자 둘"]
        let selected = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isSelected == true"), object: choice)
        let selectionResult = XCTWaiter().wait(for: [selected], timeout: Self.patience)
        shot("13-team-condition")
        XCTAssertEqual(selectionResult, .completed)
        tap("약속 올리기")
        // 친구가 확인해야 공개된다. 시연에서는 잠시 뒤 친구가 확인하므로, 기다리는 화면이 아니라 공개된 화면을 확인한다.
        let published = app.buttons["맞는 팀 둘러보기"].waitForExistence(timeout: Self.patience)
        shot("14-team-published")
        XCTAssertTrue(published, "친구가 확인한 뒤에는 맞는 팀을 둘러볼 수 있어야 한다")
        see("약속이 공개 중이에요")
        // 올린 값이 그대로 든 화면이 열리고, 취소하면 돌아온다.
        tap("약속 수정하기")
        see("어떤 걸 바꿀까요?")
        XCTAssertTrue(button(containing: "보드게임").exists, "올린 활동이 그대로 있어야 한다")
        tap("취소")
        see("약속이 공개 중이에요")
    }

    /// 네 명이 동의했어도 10,000원을 맡기기 전에는 매칭됐다고 하지 않는다.
    func testAgreedTeamsAreNotConfirmedBeforeDeposit() {
        app.launchArguments += ["-teamstage", "agreed"]
        app.launch()
        see("네 명이 모두 동의했어요!")
        XCTAssertTrue(app.buttons["10,000원 맡기기"].waitForExistence(timeout: Self.patience), "맡기는 단추가 있어야 한다")
        XCTAssertFalse(app.staticTexts["매칭됐어요!"].exists, "맡기기 전에는 매칭됐다고 하지 않는다")
        shot("19-team-agreed")
    }

    /// 답장 기다리기: 수락한 친구가 켜지면 그중 한 명을 골라 팀을 만든다. 가장 먼저 수락한 친구와 자동으로 팀이 되지 않는다.
    func testWaitingForAcceptanceThenChoosingATeammate() {
        // 첫 수락까지의 짧은 시간에 기대면 느린 CI에서 기다리는 화면을 놓친다.
        // 먼저 수락을 멈춰 기다리는 화면을 확인하고, 다시 실행해 수락 뒤 선택을 확인한다.
        app.launchArguments += ["-teamstage", "waiting", "-teamfriends", "2", "-noaccept", "YES"]
        app.launch()
        see("친구들 답장을 기다려요!")
        // 알림을 꺼 두었으면 말이 다르다.
        let promise = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@ OR label CONTAINS %@", "앱을 나가도 답이 오면", "답이 오면 이 화면에")).firstMatch
        XCTAssertTrue(promise.waitForExistence(timeout: Self.patience), "앱을 켜 두지 않아도 된다는 것을 알려야 한다")
        shot("15-team-waiting")
        app.terminate()
        app.launchArguments.removeLast(2)
        app.launch()
        // 시연 서비스에서는 잠시 뒤 친구가 차례로 수락한다.
        tap("지우 님이랑 팀 하기")
        // 팀이 생겼다는 화면은 저절로 넘어가므로, 고른 친구의 이름이 든 다음 화면으로 확인한다.
        see("팀 이름, 이대로 갈까요?")
        XCTAssertEqual(app.textFields["팀 이름"].value as? String, "하늘지우", "고른 친구와 팀이 돼야 한다")
    }

    /// 매칭 뒤의 방: 말 보내기 → 뭐 할지 고르기 → 방 정보에서 우리 팀 이름 고치기 → 방 나가기.
    func testRoomFromFirstMessageToLeaving() {
        // 방의 흐림은 멈춰 둔 애니메이션으로 만든 것이라, 켜 두면 시험 도구가 누를 때마다 1분씩 기다린다.
        app.launchArguments += ["-teamstage", "room", "-plainedges", "YES"]
        app.launch()
        // 대화 맨 위: 상대 팀의 이름과 단추 둘
        see("여름 님과 도토리 님")
        XCTAssertTrue(app.buttons["프로필 보기"].exists && app.buttons["약속 보기"].exists)
        shot("16-room")
        type("반가워요", into: "메시지")
        tap("보내기")
        // 보낸 말은 한 줄이 통째로 읽힌다.
        XCTAssertTrue(app.descendants(matching: .any)["나: 반가워요"].firstMatch.waitForExistence(timeout: Self.patience), "보낸 말이 대화에 있어야 한다")

        // 날짜와 동네는 이미 잡혀 있고 뭐 할지만 고른다. 네 명이 다 고르면 정해진다.
        // 자판이 올라와도 입력창 옆의 메뉴에서 약속을 열 수 있다. 머리줄에도 같은 이름의 단추가 있다.
        tap("추가")
        let menuPlan = app.buttons.matching(NSPredicate(format: "label == %@ AND value != %@", "약속", "할 일이 있어요")).firstMatch
        shot("16-room-add-menu")
        tap(menuPlan, "약속", file: #filePath, line: #line)
        let opened = app.navigationBars["약속"].waitForExistence(timeout: Self.patience)
        shot("17-room-plan-open")
        XCTAssertTrue(opened, "약속 시트가 열려야 한다")
        if !app.buttons["한강 치맥"].isHittable { app.swipeUp() }
        see("만나서 뭐 할까요?")
        tap("한강 치맥")
        // 네 명이 다 고르면 약속에 그 활동이 적힌다.
        let decided = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "· 한강 치맥")).firstMatch
        XCTAssertTrue(decided.waitForExistence(timeout: Self.patience), "가장 많이 고른 것으로 정해져야 한다")
        shot("17-room-plan")
        tap("완료")

        // 가운데의 상대 팀을 누르면 방 정보. 여기서 우리 팀 프로필도 고친다.
        tap("성수동 단짝")
        tap(containing: "팀 사진과 이름 바꾸기")
        see("상대 팀에게 이렇게 보여요.")
        tap("지우기")
        type("새 이름", into: "팀 이름")
        shot("18-team-profile")
        tap("저장")
        tap("성수동 단짝")
        XCTAssertTrue(button(containing: "새 이름").waitForExistence(timeout: Self.patience), "고친 팀 이름이 보여야 한다")

        // 나가면 약속이 취소되고, 새 약속을 올리는 화면으로 간다. 방 정보는 반 높이로 열려서 위로 밀어야 끝의 "방 나가기"가 보인다.
        app.swipeUp()
        tap("방 나가기")
        tap("나가기")
        see("다음 약속을 올려 볼까요?")
        tap("약속 올리기")
        see("언제 만날까요?")
    }

    // A real simulator test. Unlike Demo smoke tests, this launches the
    // Debug local root with fresh Auth credentials and uses the system picker.
    private func enterLiveCredentials(email: String, password: String) {
        let emailInput = app.textFields["foundation-email"]
        XCTAssertTrue(emailInput.waitForExistence(timeout: 20))
        if emailInput.value as? String != email {
            emailInput.tap(); emailInput.typeText(email)
        }
        let passwordInput = app.secureTextFields["foundation-password"]
        passwordInput.tap(); passwordInput.typeText(password)
    }

    func testLiveOnboardingAndProcessRelaunchWhenConfigured() throws {
        let env = ProcessInfo.processInfo.environment
        guard let key = env["REEL_LOCAL_PUBLIC_KEY"],
              let email = env["REEL_LOCAL_UI_EMAIL"], let password = env["REEL_LOCAL_UI_PASSWORD"],
              let secondEmail = env["REEL_LOCAL_UI_SECOND_EMAIL"], let secondPassword = env["REEL_LOCAL_UI_SECOND_PASSWORD"] else {
            if env["REEL_LOCAL_LIVE_REQUIRED"] == "1" { XCTFail("Missing live UI fixture"); return }
            throw XCTSkip("Requires isolated local Supabase, fresh simulator and synthetic accounts")
        }
        XCTAssertNotEqual(email, secondEmail)
        app.launchArguments = ["-foundation-local", "-AppleLanguages", "(ko)", "-AppleLocale", "ko_KR"]
        app.launchEnvironment = ["REEL_LOCAL_PUBLIC_KEY": key]
        app.launch()
        func signIn(_ email: String, _ password: String) {
            enterLiveCredentials(email: email, password: password)
            tap("로그인 / 가입")
            see("먼저 동의를 확인해요", timeout: 30)
        }
        func restart() {
            app.terminate()
            // No launch key or local mode flag: persistent Debug config and
            // the app's actual Keychain session must restore the server route.
            app.launchArguments = ["-AppleLanguages", "(ko)", "-AppleLocale", "ko_KR"]
            app.launchEnvironment = [:]
            app.launch()
        }
        signIn(email, password)
        for policy in ["terms", "privacy", "location", "disclosure"] {
            let row = app.switches["foundation-consent-" + policy]
            XCTAssertTrue(row.waitForExistence(timeout: 10))
            if policy == "disclosure" {
                tap("다음")
                see("먼저 동의를 확인해요")
                XCTAssertFalse(app.textFields["foundation-region"].exists)
            }
            if row.value as? String == "0" { row.tap() }
        }
        tap("다음")
        see("주로 지내는 동네를 알려 주세요", timeout: 30)
        restart()
        see("주로 지내는 동네를 알려 주세요", timeout: 30)
        let region = app.textFields["foundation-region"]
        XCTAssertTrue(region.waitForExistence(timeout: 10))
        region.tap(); region.typeText("마포구")
        tap("다음")
        see("어떤 이름으로 불러 드릴까요?", timeout: 30)
        restart()
        see("어떤 이름으로 불러 드릴까요?", timeout: 30)
        let nickname = app.textFields["닉네임"]
        XCTAssertTrue(nickname.waitForExistence(timeout: 10))
        nickname.tap(); nickname.typeText("Synthetic A")
        tap("다음")
        see("나를 한 줄로 소개해요", timeout: 30)
        let bio = app.descendants(matching: .any)["자기소개"].firstMatch
        XCTAssertTrue(bio.waitForExistence(timeout: 10))
        bio.tap(); bio.typeText("Synthetic local profile")
        tap("다음")
        see("좋아하는 걸 골라요", timeout: 30)
        for id in ["coffee", "food"] { tap("foundation-interest-" + id) }
        see("2/3")
        let next = app.buttons["다음"].firstMatch
        XCTAssertTrue(next.exists)
        if next.isEnabled { next.tap() }
        see("2/3")
        XCTAssertFalse(app.buttons["foundation-photo-picker"].exists)
        tap("foundation-interest-dessert")
        tap("다음")
        see("프로필 사진을 등록해요", timeout: 30)
        tap("foundation-photo-picker")
        // The freshly imported fixture is the most recent photo. iOS 27
        // exposes the picker thumbnails as images instead of collection cells.
        let thumbnail = app.images.matching(identifier: "PXGGridLayout-Info").firstMatch
        let cell = app.collectionViews.cells.firstMatch
        let loaded = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            thumbnail.exists || cell.exists
        }, object: nil)
        XCTAssertEqual(XCTWaiter().wait(for: [loaded], timeout: 20), .completed, "Synthetic PhotosPicker asset not visible")
        let photo = thumbnail.exists ? thumbnail : cell
        photo.tap()
        see("프로필을 확인해 주세요", timeout: 45)
        restart()
        see("프로필을 확인해 주세요", timeout: 30)
        see("Synthetic A")
        see("Synthetic local profile")
        see("마포구")
        tap("foundation-complete")
        assertLiveFormationHome()
        restart()
        assertLiveFormationHome()
        signOutFromLiveFormationHome()
        see("Reel 로컬 로그인", timeout: 30)
        signIn(secondEmail, secondPassword)
        XCTAssertFalse(app.staticTexts["Synthetic A"].exists)
        restart()
        see("먼저 동의를 확인해요", timeout: 30)
        XCTAssertFalse(app.staticTexts["Synthetic A"].exists)
        XCTAssertEqual(app.switches["foundation-consent-terms"].value as? String, "1")
        XCTAssertEqual(app.switches["foundation-consent-disclosure"].value as? String, "0")
        tap("다음")
        see("먼저 동의를 확인해요")
        XCTAssertFalse(app.textFields["foundation-region"].exists)
        tap("로그아웃")
        see("Reel 로컬 로그인", timeout: 30)
    }

    private func assertLiveFormationHome() {
        XCTAssertTrue(app.navigationBars["내 팀"].waitForExistence(timeout: 30))
        XCTAssertTrue(app.buttons["알림"].isHittable)
        app.tabBars.buttons["나"].tap()
        see("Synthetic A")
        see("본인인증과 얼굴 확인을 마치면 매칭할 수 있어요")
    }

    private func signOutFromLiveFormationHome() {
        let logout = app.buttons["로그아웃"].firstMatch
        for _ in 0..<4 where !logout.isHittable { app.swipeUp() }
        tap("로그아웃")
        tap(app.sheets.buttons["로그아웃"], "로그아웃 확인", file: #filePath, line: #line)
    }

    func testLiveUnderageWithdrawalWhenConfigured() throws {
        let env = ProcessInfo.processInfo.environment
        guard let key = env["REEL_LOCAL_PUBLIC_KEY"], let email = env["REEL_LOCAL_UI_UNDERAGE_EMAIL"],
              let password = env["REEL_LOCAL_UI_UNDERAGE_PASSWORD"] else {
            if env["REEL_LOCAL_LIVE_REQUIRED"] == "1" { XCTFail("Missing live withdrawal fixture"); return }
            throw XCTSkip("Requires isolated local Supabase and an underage synthetic account")
        }
        app.launchArguments = ["-foundation-local", "-AppleLanguages", "(ko)", "-AppleLocale", "ko_KR"]
        app.launchEnvironment = ["REEL_LOCAL_PUBLIC_KEY": key]
        app.launch()
        // A failed preceding UI test can leave its real session in Keychain.
        let meTab = app.tabBars.buttons["나"]
        if meTab.waitForExistence(timeout: 3) {
            meTab.tap()
            signOutFromLiveFormationHome()
        } else if app.buttons["로그아웃"].firstMatch.exists {
            tap("로그아웃")
        }
        see("Reel 로컬 로그인", timeout: 30)
        enterLiveCredentials(email: email, password: password)
        tap("로그인 / 가입")
        see("계정 이용이 제한됐어요", timeout: 30)
        see("미성년 상태")
        tap("탈퇴 요청")
        see("탈퇴 요청을 확인해요")
        tap("재인증하고 탈퇴 요청")
        see("탈퇴 요청을 확인해요")
        enterLiveCredentials(email: email, password: password)
        tap("재인증하고 탈퇴 요청")
        see("탈퇴 요청이 접수됐어요", timeout: 30)
        see("물리적 삭제가 완료된 것은 아니에요")
        app.terminate()
        app.launchEnvironment = [:]
        app.launchArguments = ["-AppleLanguages", "(ko)", "-AppleLocale", "ko_KR"]
        app.launch()
        see("Reel 로컬 로그인", timeout: 30)
        enterLiveCredentials(email: email, password: password)
        tap("로그인 / 가입")
        see("탈퇴 요청이 접수됐어요", timeout: 30)
        tap("로그인 화면으로")
        see("Reel 로컬 로그인", timeout: 30)
    }
}
