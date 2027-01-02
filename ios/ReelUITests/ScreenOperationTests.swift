import XCTest

/// S4-A screen-operation E2E.
///
/// Demo tests are CI-deterministic (Debug demo services, existing
/// launch arguments) and exercise the new `foundation-*`
/// accessibility identifiers on Home/Inbox/Room surfaces, back
/// navigation, empty/error states, duplicate-send safety,
/// relaunch recovery and the notification-permission denial path.
///
/// The live test is the furthest deterministic segment of the
/// protagonist journey that a single simulator + synthetic local
/// stack can prove today: login -> consent/profile -> home ->
/// inbox (empty) -> invite-link creation -> relaunch -> sent
/// invite re-entry -> sign out. Discovery/apply/consent/payment/
/// meeting/question/chat/attendance/group/reunion screen steps
/// need a harness-seeded multi-user fixture (B/C/D, fake provider,
/// clock shifts) and are NOT_RUN here; their identifiers are in
/// place and the per-step matrix lives in the PR body. A live
/// skip is a failure when REEL_LOCAL_LIVE_REQUIRED=1.
final class ScreenOperationTests: XCTestCase {
    private var app: XCUIApplication!
    private var ui: UITestDriver { UITestDriver(app: app) }

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-foundation-demo", "-fast", "YES",
                               "-clearUnderage", "YES",
                               "-AppleLanguages", "(ko)",
                               "-AppleLocale", "ko_KR"]
        app.launchEnvironment = [:]
    }

    // MARK: - Demo (CI)

    func testDemoEmptyHomeAsksForAFriendAndHidesTheEmptyInbox() {
        app.launchArguments += ["-home", "YES"]
        app.launch()
        // The empty home is the friend picker itself: one button
        // opens the system contacts (not tapped here).
        ui.see("같이 나갈 친구를 골라요")
        let pick = ui.waitExists(id: "foundation-home-new-team")
        XCTAssertEqual(pick.label, "주소록 열기")
        // No news yet, so there is no bell leading to an empty list.
        XCTAssertFalse(ui.element(id: "foundation-home-inbox").exists,
                       "소식이 없으면 알림 단추가 없어야 한다")
        ui.shot("20-demo-home-empty", in: self)
    }

    func testDemoInboxErrorAndRetryStaysOnError() {
        // `-noticefail YES`: demo notices load fails (MeetDemoService).
        app.launchArguments += ["-home", "YES", "-noticefail", "YES"]
        app.launch()
        ui.tap(id: "foundation-home-inbox")
        ui.see("알림을 불러오지 못했어요")
        ui.waitExists(id: "foundation-inbox-retry")
        ui.shot("22-demo-inbox-error", in: self)
        // Retry while the failure persists must stay on the error
        // state, never flash an empty list as if it succeeded.
        ui.tap(id: "foundation-inbox-retry")
        ui.see("알림을 불러오지 못했어요")
        XCTAssertFalse(ui.element(id: "foundation-inbox-empty").exists,
                       "실패를 빈 목록으로 보여 주면 안 된다")
        ui.tap(label: "완료")
        ui.waitExists(id: "foundation-home-new-team")
    }

    func testDemoTeamsInboxRowsBrowseAndRelaunchRecovery() {
        app.launchArguments += ["-home", "YES", "-teams", "4",
                                "-endings", "YES"]
        app.launch()
        // The chat opens 6 hours before the meeting, so the matched
        // team opens on its meeting screen, not inside the room.
        ui.see("채팅방은 만나기 6시간 전")
        XCTAssertFalse(app.buttons["채팅방 열기"].exists,
                       "만나기 6시간 전까지는 채팅방을 열 수 없다")
        // With two or more teams the avatar is a menu that
        // switches teams and leads to my profile.
        ui.tap(label: "팀 바꾸기와 내 정보")
        // UIKit exposes these SwiftUI menu toggles as buttons with their
        // team name and status, without the row accessibility identifier.
        let teams = app.buttons
        let runners = teams.matching(NSPredicate(format: "label CONTAINS %@", "주말 러닝")).firstMatch
        let listed = runners.waitForExistence(timeout: UITestDriver.patience)
        ui.shot("23-demo-home-teams", in: self)
        XCTAssertTrue(listed, "팀이 메뉴에 보여야 한다")
        ui.tap(runners, "주말 러닝")

        ui.tap(id: "foundation-home-inbox")
        ui.waitExists(id: "foundation-inbox-row")
        ui.shot("24-demo-inbox-rows", in: self)
        ui.tap(label: "완료")

        // The app has no tab bar: my profile opens from the same
        // menu as the teams.
        XCTAssertFalse(app.tabBars.firstMatch.exists)
        ui.tap(label: "팀 바꾸기와 내 정보")
        ui.tap(label: "내 정보")
        let myCard = app.buttons.matching(NSPredicate(
            format: "label CONTAINS %@", "하늘, 내 프로필")).firstMatch
        XCTAssertTrue(myCard.waitForExistence(timeout: UITestDriver.patience),
                      "내 정보에 내 이름과 카드가 보여야 한다")
        ui.tap(label: "완료")

        // Browsing opens from the team whose plan is public, and
        // back leads to that team.
        ui.tap(label: "팀 바꾸기와 내 정보")
        ui.tap(teams.matching(NSPredicate(format: "label CONTAINS %@", "하늘지우")).firstMatch, "하늘지우")
        ui.see("약속이 공개 중이에요")
        ui.tap(label: "맞는 팀 둘러보기")
        XCTAssertTrue(app.buttons["신청하기"].waitForExistence(
            timeout: UITestDriver.patience), "둘러보기에 팀이 나와야 한다")
        ui.shot("24-demo-browse", in: self)
        ui.tap(label: "뒤로")
        ui.see("약속이 공개 중이에요")
        ui.waitExists(id: "foundation-home-inbox")

        // Relaunch with the same demo seed recovers the same team.
        app.terminate()
        app.launch()
        ui.see("채팅방은 만나기 6시간 전")
        ui.waitExists(id: "foundation-home-inbox")
    }

    func testDemoRoomSendOnceAndSendButtonDisappears() {
        app.launchArguments += ["-teamstage", "room",
                                "-plainedges", "YES"]
        app.launch()
        ui.see("여름 님과 도토리 님")
        ui.type("반가워요", intoLabel: "메시지")
        ui.tap(label: "보내기")
        // Subscripting a query yields one element; counting matches
        // needs the query itself (XCUIElement has no count). The
        // sent line is one combined accessibility element, not a
        // static text, so query any element type by label (the
        // same lookup OnboardingSmokeTests uses for this line).
        let sent = app.descendants(matching: .any).matching(
            NSPredicate(format: "label == %@", "나: 반가워요"))
        XCTAssertTrue(sent.firstMatch
            .waitForExistence(timeout: UITestDriver.patience),
            "보낸 말이 대화에 있어야 한다")
        // Exactly one settled copy (the sending copy carries a
        // "보내는 중" suffix, so it never matches this label).
        let exactlyOne = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "count == 1"), object: sent)
        XCTAssertEqual(XCTWaiter().wait(for: [exactlyOne],
                                       timeout: UITestDriver.patience),
                       .completed, "같은 말이 두 번 보내지면 안 된다")
        // Draft cleared -> send affordance is gone, so a duplicate
        // tap cannot resend the same message. The button leaves
        // with a 0.2s transition, so wait for it to disappear
        // instead of asserting in the same instant as the send.
        let sendGone = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"),
            object: app.buttons["보내기"])
        XCTAssertEqual(XCTWaiter().wait(for: [sendGone],
                                       timeout: UITestDriver.patience),
                       .completed,
                       "보낸 뒤에는 보내기 단추가 사라져야 한다")
        ui.shot("25-demo-room-sent", in: self)
    }

    func testDemoNotificationPermissionDenialShowsSettingsPath() throws {
        // XCUIProtectedResource has no notifications case, so the
        // status cannot be reset from XCUITest. Branch on the
        // actual state instead: notDetermined (fresh CI install)
        // prompts and is denied here; already-denied must offer
        // Settings without re-prompting (tapping would open the
        // Settings app, so do not tap in that state).
        app.terminate()
        // The published-plan screen says it will notify me, so it
        // offers the switch right there while alerts are off.
        // Without `-applicants none` a demo application arrives after
        // a few seconds and its news replaces the switch.
        app.launchArguments += ["-teamstage", "ready",
                                "-applicants", "none"]
        app.launch()
        ui.see("약속이 공개 중이에요")
        let enable = ui.element(id: "foundation-home-alerts-enable")
        guard enable.waitForExistence(timeout: UITestDriver.patience) else {
            throw XCTSkip("Notifications already authorized; denial path unreachable without a reset API")
        }
        if !enable.label.contains("설정 열기") {
            ui.tap(id: "foundation-home-alerts-enable")
            ui.denySystemPrompt()
        }
        // Denied state offers Settings instead of re-prompting.
        // The button re-reads the status asynchronously, so wait
        // for the button itself to switch to the Settings path.
        let settingsPath = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label CONTAINS %@",
                                   "설정 열기"),
            object: enable)
        XCTAssertEqual(XCTWaiter().wait(for: [settingsPath],
                                       timeout: UITestDriver.patience),
                       .completed,
                       "거절 뒤에는 설정 열기 경로가 보여야 한다")
        ui.shot("26-demo-alerts-denied", in: self)
    }

    // MARK: - Live (local stack, harness-seeded)

    func testLiveScreenJourneyToInviteLinkAndRelaunchWhenConfigured() throws {
        let env = ProcessInfo.processInfo.environment
        guard let key = env["REEL_LOCAL_PUBLIC_KEY"],
              let email = env["REEL_LOCAL_UI_EMAIL"],
              let password = env["REEL_LOCAL_UI_PASSWORD"] else {
            if env["REEL_LOCAL_LIVE_REQUIRED"] == "1" {
                XCTFail("Missing live screen fixture")
                return
            }
            throw XCTSkip("Requires isolated local Supabase, fresh simulator and a synthetic account (run-screen-e2e.sh)")
        }
        app.launchArguments = ["-foundation-local",
                               "-AppleLanguages", "(ko)",
                               "-AppleLocale", "ko_KR"]
        app.launchEnvironment = ["REEL_LOCAL_PUBLIC_KEY": key]
        app.launch()

        // Login -> consent -> profile (proven onboarding segment,
        // now driven through the same identifiers as the harness).
        let emailInput = app.textFields["foundation-email"]
        XCTAssertTrue(emailInput
            .waitForExistence(timeout: UITestDriver.patience))
        if emailInput.value as? String != email {
            emailInput.tap(); emailInput.typeText(email)
        }
        let passwordInput = app.secureTextFields["foundation-password"]
        passwordInput.tap(); passwordInput.typeText(password)
        ui.tap(label: "로그인 / 가입")
        ui.see("먼저 동의를 확인해요")
        for policy in ["terms", "privacy", "location", "disclosure"] {
            let row = app.switches["foundation-consent-" + policy]
            XCTAssertTrue(row.waitForExistence(timeout: 10))
            if row.value as? String == "0" { row.tap() }
        }
        ui.tap(label: "다음")
        ui.see("주로 지내는 동네를 알려 주세요")
        ui.type("마포구", intoId: "foundation-region")
        ui.tap(label: "다음")
        ui.see("어떤 이름으로 불러 드릴까요?")
        ui.type("Synthetic Screen", intoLabel: "닉네임")
        ui.tap(label: "다음")
        ui.see("나를 한 줄로 소개해요")
        ui.type("Synthetic screen profile", intoLabel: "자기소개")
        ui.tap(label: "다음")
        ui.see("좋아하는 걸 골라요")
        for id in ["coffee", "food", "dessert"] {
            ui.tap(id: "foundation-interest-" + id)
        }
        ui.tap(label: "다음")
        ui.see("프로필 사진을 등록해요")
        ui.tap(id: "foundation-photo-picker")
        let thumbnail = app.images
            .matching(identifier: "PXGGridLayout-Info").firstMatch
        let cell = app.collectionViews.cells.firstMatch
        let loaded = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            thumbnail.exists || cell.exists
        }, object: nil)
        XCTAssertEqual(XCTWaiter().wait(for: [loaded], timeout: 20),
                       .completed, "Synthetic PhotosPicker asset not visible")
        (thumbnail.exists ? thumbnail : cell).tap()
        ui.see("프로필을 확인해 주세요", timeout: 45)
        ui.tap(id: "foundation-complete")

        // Home: empty state + new-team entry by identifier.
        XCTAssertTrue(app.navigationBars["내 팀"]
            .waitForExistence(timeout: UITestDriver.patience))
        ui.see("아직 팀이 없어요")
        ui.waitExists(id: "foundation-home-empty")
        ui.shot("30-live-home-empty", in: self)

        // Inbox routing: empty inbox, then back.
        ui.tap(id: "foundation-home-inbox")
        ui.see("아직 알림이 없어요")
        ui.shot("31-live-inbox-empty", in: self)
        ui.back()
        ui.waitExists(id: "foundation-home-new-team")

        // Invite creation by screen operation.
        ui.tap(id: "foundation-home-new-team")
        ui.see("초대 링크")
        ui.tap(id: "foundation-invite-create-link")
        ui.see("링크 공유하기")
        ui.shot("32-live-invite-link", in: self)
        ui.waitCheckpoint("invite-link-created")
        ui.back()

        // Relaunch: persistent local config + Keychain session must
        // restore home, and the sent invite must be re-enterable.
        app.terminate()
        app.launchArguments = ["-AppleLanguages", "(ko)",
                               "-AppleLocale", "ko_KR"]
        app.launchEnvironment = [:]
        app.launch()
        XCTAssertTrue(app.navigationBars["내 팀"]
            .waitForExistence(timeout: UITestDriver.patience))
        ui.tap(id: "foundation-home-batch-row")
        XCTAssertTrue(app.navigationBars["보낸 초대"]
            .waitForExistence(timeout: UITestDriver.patience))
        ui.shot("33-live-batch-reentry", in: self)
        ui.back()

        // Sign out from the Me tab.
        app.tabBars.buttons["나"].tap()
        ui.see("Synthetic Screen")
        let logout = ui.element(id: "foundation-me-logout")
        for _ in 0..<4 where !logout.isHittable { app.swipeUp() }
        ui.tap(id: "foundation-me-logout")
        ui.tap(app.sheets.buttons["로그아웃"], "로그아웃 확인")
        ui.see("Reel 로컬 로그인")
    }
}
