import XCTest

/// S4-A follow-up: 4-person full journey by screen operation.
///
/// Four simulators run this one test with REEL_JOURNEY_ROLE=A/B/C/D
/// against the local Foundation stack, synchronized by the harness
/// checkpoint server (screen-journey-server.mjs). Every stage ends
/// in `sync(...)`: the stage opens only after all four devices
/// arrived and the harness asserted the real server state over
/// HTTP/SQL. Screen text alone never proves a mutation.
///
/// Fixture-only steps (matrix in the PR body): invite-link creation
/// (URL is share-sheet-only), PASS/face verification state,
/// fake-provider payment approval, meeting clock shifts, lifecycle
/// worker, mutual-interest seeding. Registration, invite accept/
/// choose, plan create/publish-approve, discovery apply, consent,
/// payment intent taps, venue, question/answer, chat, check-in,
/// counterpart confirm, after request/accept, retention vote,
/// waiver + paid reunion consent/payment, financial inbox taps,
/// group leave and post-dissolution re-entry are screen operations.
///
/// Without the harness env this skips in CI; with
/// REEL_LOCAL_LIVE_REQUIRED=1 a skip is a failure. Live execution
/// is Owner-Mac only (run-screen-journey.sh) and stays NOT_RUN
/// until actually executed there.
final class ScreenJourneyTests: XCTestCase {
    private var app: XCUIApplication!
    private var ui: UITestDriver { UITestDriver(app: app) }
    private var role = "A"
    private var isInviter: Bool { role == "A" || role == "C" }
    private var nickname: String { "Synthetic " + role }

    override func setUp() {
        continueAfterFailure = false
        app = XCUIApplication()
    }

    /// Dynamic Type: largest accessibility size must keep the home
    /// entry points reachable in the deterministic Demo surface.
    func testDemoDynamicTypeKeepsHomeEntriesReachable() {
        app.launchArguments = ["-foundation-demo", "-fast", "YES",
                               "-clearUnderage", "YES", "-home", "YES",
                               // 팀이 넷이면 가득 차서 새 팀 단추가 나오지 않는다.
                               "-teams", "3", "-endings", "YES",
                               "-UIPreferredContentSizeCategoryName",
                               "UICTContentSizeCategoryAccessibilityXXXL",
                               "-AppleLanguages", "(ko)",
                               "-AppleLocale", "ko_KR"]
        app.launch()
        // 매칭된 팀이 있으면 메인이 그 팀의 방부터 연다. 방에서 나와야 위쪽 단추들이 보인다.
        let back = app.buttons["뒤로"]
        if back.waitForExistence(timeout: 10) { back.tap() }
        ui.tap(id: "foundation-home-inbox")
        ui.see("알림")
        ui.tap(label: "완료")
        ui.waitExists(id: "foundation-home-new-team")
        ui.shot("40-demo-dynamic-type", in: self)
    }

    func testLiveFourPersonScreenJourneyWhenConfigured() throws {
        let env = ProcessInfo.processInfo.environment
        guard let key = env["REEL_LOCAL_PUBLIC_KEY"],
              let email = env["REEL_LOCAL_UI_EMAIL"],
              let password = env["REEL_LOCAL_UI_PASSWORD"],
              let journeyRole = env["REEL_JOURNEY_ROLE"],
              env["REEL_LOCAL_CHECKPOINT_BASE"] != nil else {
            if env["REEL_LOCAL_LIVE_REQUIRED"] == "1" {
                XCTFail("Missing 4-person journey fixture")
                return
            }
            throw XCTSkip("Requires run-screen-journey.sh (4 simulators + local stack)")
        }
        role = journeyRole
        app.launchArguments = ["-foundation-local",
                               "-AppleLanguages", "(ko)",
                               "-AppleLocale", "ko_KR"]
        app.launchEnvironment = ["REEL_LOCAL_PUBLIC_KEY": key]
        app.launch()

        register(email: email, password: password)
        sync("registered")
        formTeam()
        sync("invite-links")
        acceptOrChoose()
        sync("team-formed")
        publishPlan()
        sync("plan-published")
        applyOrWait()
        sync("applied")
        consentIfNeeded()
        sync("consented")
        openMeetingFromFinancialInbox()
        pay()
        sync("pay-intents")
        refreshMeeting(expect: "미팅이 확정됐어요")
        sync("meeting-confirmed")
        setVenueIfProposer()
        sync("venue-set")
        sendQuestion()
        sync("question-sent")
        answerQuestion()
        sync("question-answered")
        sync("chat-open")
        sendChat()
        sync("chat-sent")
        sync("attendance-window")
        checkIn()
        sync("checked-in")
        confirmAttendance()
        sync("attended")
        sync("interest-seeded")
        requestAfter()
        sync("after-requested")
        acceptAfter()
        sync("after-accepted")
        sync("retention-open")
        voteRetain()
        sync("group-retained")
        waiverReunion()
        sync("waiver-confirmed")
        paidReunionConsent()
        sync("paid-consented")
        openReunionFromFinancialInbox()
        payReunion()
        sync("reunion-pay-intents")
        refreshReunion(expect: "다시 만나기가 확정됐어요")
        sync("reunion-confirmed")
        leaveGroupIfA()
        sync("group-left")
        reenterAfterDissolution()
        sync("reentered")
        ui.shot("49-journey-\(role)-reentered", in: self)
    }

    private func sync(_ stage: String) { ui.sync(stage, role: role) }

    // MARK: - Registration (screen)

    private func register(email: String, password: String) {
        let emailInput = app.textFields["foundation-email"]
        XCTAssertTrue(emailInput.waitForExistence(
            timeout: UITestDriver.patience))
        if emailInput.value as? String != email {
            emailInput.tap(); emailInput.typeText(email)
        }
        let passwordInput = app.secureTextFields["foundation-password"]
        passwordInput.tap(); passwordInput.typeText(password)
        ui.tap(label: "로그인 / 가입")
        ui.see("먼저 동의를 확인해요")
        for policy in ["terms", "privacy", "location", "disclosure"] {
            ui.enableConsent(policy)
        }
        ui.tap(label: "다음")
        ui.see("주로 지내는 동네를 알려 주세요")
        ui.type("마포구", intoId: "foundation-region")
        ui.tap(label: "다음")
        ui.see("어떤 이름으로 불러 드릴까요?")
        ui.type(nickname, intoLabel: "닉네임")
        ui.tap(label: "다음")
        ui.see("나를 한 줄로 소개해요")
        ui.type("Synthetic journey profile", intoLabel: "자기소개")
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
        XCTAssertTrue(app.navigationBars["내 팀"].waitForExistence(
            timeout: UITestDriver.patience))
        ui.see("아직 팀이 없어요")
        // Empty inbox + back navigation before any event exists.
        ui.tap(id: "foundation-home-inbox")
        ui.see("아직 알림이 없어요")
        ui.back()
        ui.waitExists(id: "foundation-home-new-team")
    }

    // MARK: - Team formation

    private func formTeam() {
        // Inviters wait for the fixture link; accepters fetch it after
        // the invite-links barrier. Nothing to tap yet.
    }

    private func acceptOrChoose() {
        if isInviter {
            // Teammate accepts on their device after this barrier;
            // choosing happens once the acceptance is visible. Poll
            // by re-entering the sent-invite screen (state-based).
            let deadline = Date().addingTimeInterval(180)
            while Date() < deadline {
                if ui.element(id: "foundation-home-batch-row").waitForExistence(timeout: 3) {
                    ui.tap(id: "foundation-home-batch-row")
                    if ui.element(id: "foundation-invite-choose-teammate")
                        .waitForExistence(timeout: 10) {
                        ui.tap(id: "foundation-invite-choose-teammate")
                        XCTAssertTrue(ui.element(id: "foundation-invite-choose-teammate").waitForNonExistence(timeout: 30))
                        ui.back()
                        return
                    }
                    ui.back()
                }
                ui.tap(id: "foundation-home-refresh")
            }
            XCTFail("수락한 팀원을 선택할 수 없다")
        } else {
            let link = ui.fetchValue(role == "B" ? "invite-ab" : "invite-cd")
            ui.tap(id: "foundation-home-new-team")
            ui.type(link, intoId: "foundation-invite-link-input")
            ui.tap(id: "foundation-invite-check-link")
            ui.tap(id: "foundation-invite-accept")
            ui.see("수락했어요")
            ui.tap(label: "홈으로")
            XCTAssertTrue(app.navigationBars["내 팀"].waitForExistence(timeout: 30))
        }
    }

    // MARK: - Plan publish

    private func openTeam() {
        if !ui.element(id: "foundation-home-team-row").exists {
            ui.tap(id: "foundation-home-refresh")
        }
        ui.tap(id: "foundation-home-team-row")
    }

    private func publishPlan() {
        openTeam()
        if isInviter {
            ui.tap(id: "foundation-team-plans")
            ui.tap(id: "foundation-plan-create")
            ui.tap(label: "카페")
            ui.type("마포구", intoId: "foundation-plan-region-input")
            ui.tap(id: "foundation-plan-save")
            ui.tap(id: "foundation-plan-row")
            ui.tap(id: "foundation-plan-publish")
            let publishedOrWaiting = app.descendants(matching: .any).matching(
                NSPredicate(format: "label CONTAINS %@ OR label CONTAINS %@",
                            "팀원 확인을 기다리고 있어요", "공개 중")).firstMatch
            XCTAssertTrue(publishedOrWaiting.waitForExistence(timeout: UITestDriver.patience))
            ui.back(); ui.back()
        } else {
            // Teammate publish-approval: poll the plan list until the
            // draft awaiting approval appears (state-based wait).
            ui.tap(id: "foundation-team-plans")
            let deadline = Date().addingTimeInterval(180)
            while Date() < deadline {
                if ui.element(id: "foundation-plan-row")
                    .waitForExistence(timeout: 10) {
                    ui.tap(id: "foundation-plan-row")
                    if app.buttons["공개 승인하기"].firstMatch.waitForExistence(timeout: 10) {
                        ui.tap(id: "foundation-plan-publish")
                        ui.see("공개 중")
                        ui.back(); ui.back(); ui.back()
                        return
                    }
                    ui.back()
                }
                ui.pullToRefresh()
            }
            XCTFail("공개 승인할 약속이 나타나지 않는다")
        }
        ui.back()
    }

    // MARK: - Discovery / application / consent

    private func applyOrWait() {
        guard role == "A" else { return }
        openTeam()
        ui.tap(id: "foundation-team-plans")
        ui.tap(id: "foundation-plan-row")
        ui.tap(id: "foundation-plan-discovery")
        ui.tap(id: "foundation-discovery-card")
        ui.tap(id: "foundation-discovery-apply")
        // The sheet closes by itself; the same team's button then
        // leads to the application instead of applying again.
        ui.waitExists(id: "foundation-discovery-status")
        ui.shot("41-journey-applied", in: self)
        ui.back(); ui.back(); ui.back(); ui.back()
    }

    private func consentIfNeeded() {
        guard role != "A" else { return }
        openTeam()
        ui.tap(id: "foundation-team-applications")
        // Sent and received applications share one card deck, and the
        // one that needs my answer comes first, so the consent button
        // is on this screen without opening a row.
        ui.tap(id: "foundation-application-consent")
        // Consent is explicit: a dialog repeats the exact time and
        // deposit, and only its own button records the consent.
        let confirm = app.buttons.matching(NSPredicate(
            format: "label == %@ AND identifier != %@", "동의하기",
            "foundation-application-consent")).firstMatch
        ui.tap(confirm, "확인 창의 동의하기")
        let recorded = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false"),
            object: ui.element(id: "foundation-application-consent"))
        XCTAssertEqual(XCTWaiter().wait(for: [recorded],
                                       timeout: UITestDriver.patience),
                       .completed, "동의가 기록되면 동의 단추가 사라져야 한다")
        ui.shot("42-journey-consented-\(role)", in: self)
        ui.back(); ui.back()
    }

    // MARK: - Payment / meeting

    /// Financial inbox regression: payment row must land on the
    /// application, whose meeting card opens the payment screen.
    private func openMeetingFromFinancialInbox() {
        ui.tap(id: "foundation-home-inbox")
        ui.tap(id: "foundation-inbox-row-payment")
        ui.tap(id: "foundation-application-meeting")
        ui.see("결제 대기 중")
        ui.shot("43-journey-payment-\(role)", in: self)
    }

    private func pay() {
        // Duplicate-tap guard: a second tap must not create a second
        // intent; the harness asserts one intent per member.
        let button = ui.waitExists(id: "foundation-meeting-pay")
        button.tap()
        if button.exists && button.isHittable { button.tap() }
        ui.see("결제가 진행 중이에요")
    }

    private func refreshMeeting(expect text: String) {
        if ui.element(id: "foundation-meeting-refresh").exists {
            ui.tap(id: "foundation-meeting-refresh")
        }
        ui.see(text)
    }

    private func setVenueIfProposer() {
        if role == "A" {
            ui.type("홍대입구역 9번 출구 앞",
                    intoId: "foundation-meeting-venue-input")
            ui.tap(id: "foundation-meeting-venue-map")
            ui.tap(id: "foundation-meeting-venue-pin")
            ui.tap(id: "foundation-meeting-venue-select")
            ui.tap(id: "foundation-meeting-venue-propose")
        }
        if role == "A" { ui.see("홍대입구역 9번 출구 앞") }
    }

    private func sendQuestion() {
        if role == "A" {
            ui.tap(id: "foundation-meeting-question")
            ui.type("어떤 커피 좋아해요?", intoId: "foundation-question-input")
            ui.tap(id: "foundation-question-send")
            ui.see("어떤 커피 좋아해요?")
            ui.back()
        }
    }

    private func answerQuestion() {
        guard role == "C" || role == "D" else { return }
        ui.tap(id: "foundation-meeting-question")
        ui.see("어떤 커피 좋아해요?")
        if ui.element(id: "foundation-question-answer-input").waitForExistence(timeout: 10) {
            ui.type("라떼 좋아해요", intoId: "foundation-question-answer-input")
            ui.tap(id: "foundation-question-answer-send")
            ui.see("답변 완료")
        }
        ui.back()
    }

    private func sendChat() {
        ui.tap(id: "foundation-meeting-chat")
        ui.see("채팅이 열려 있어요")
        ui.type("\(nickname) 도착하면 알려 주세요",
                intoId: "foundation-chat-input")
        ui.tap(id: "foundation-chat-send")
        ui.see("\(nickname) 도착하면 알려 주세요")
        ui.back()
    }

    private func checkIn() {
        ui.tap(id: "foundation-meeting-attendance")
        ui.tap(id: "foundation-attendance-checkin")
        // Location permission prompt on first use: allow it.
        let alert = ui.systemAlert
        if alert.waitForExistence(timeout: 5) {
            let allow = alert.buttons.matching(NSPredicate(
                format: "label IN %@",
                ["Allow Once", "Allow While Using App",
                 "한 번 허용", "앱을 사용하는 동안 허용"])).firstMatch
            if allow.exists { allow.tap() }
        }
        ui.see("체크인했어요")
    }

    private func confirmAttendance() {
        ui.pullToRefresh()
        // Confirm both opponents attended (one button per opponent).
        let confirms = app.descendants(matching: .any).matching(
            identifier: "foundation-attendance-confirm-attended")
        for index in 0..<2 {
            let button = confirms.element(boundBy: index)
            if !button.isHittable { app.swipeUp() }
            ui.tap(button, "상대 팀 출석 확인")
            XCTAssertTrue(button.waitForExistence(timeout: 10))
            XCTAssertTrue(XCTWaiter().wait(for: [XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "label CONTAINS %@", "✓"), object: button)], timeout: 20) == .completed)
        }
        ui.shot("44-journey-attendance-\(role)", in: self)
        ui.back()
    }

    // MARK: - Relationship / group

    private func requestAfter() {
        if role == "A" {
            ui.tap(id: "foundation-meeting-interest")
            ui.tap(id: "foundation-after-request")
            ui.see("수락을 기다리고 있어요")
            ui.back()
        }
    }

    private func acceptAfter() {
        if role == "D" {
            ui.tap(id: "foundation-meeting-interest")
            ui.tap(id: "foundation-after-accept")
            ui.see("애프터가 성립됐어요")
            ui.back()
        }
    }

    private func openGroup() {
        // Back to home, then the group entry.
        for _ in 0..<6 where !ui.element(id: "foundation-home-group").exists {
            ui.back()
        }
        ui.tap(id: "foundation-home-group")
        ui.tap(id: "foundation-group-row")
    }

    private func voteRetain() {
        openGroup()
        ui.see("그룹을 유지할까요?")
        ui.tap(id: "foundation-group-keep")
        XCTAssertTrue(ui.element(id: "foundation-group-keep").waitForNonExistence(timeout: 30))
    }

    // MARK: - Reunion

    private func openReunionList() {
        ui.tap(id: "foundation-group-reunion")
    }

    private func waiverReunion() {
        ui.pullToRefresh()
        openReunionList()
        if role == "A" {
            ui.tap(id: "foundation-reunion-propose")
            ui.tap(label: "카페")
            ui.type("마포구", intoId: "foundation-reunion-region-input")
            let toggle = ui.waitExists(id: "foundation-reunion-waiver-toggle")
            toggle.tap()
            ui.tap(id: "foundation-reunion-propose-send")
            XCTAssertTrue(app.navigationBars["다시 만나기"].waitForExistence(timeout: 30))
        } else {
            pollReunionRow()
            let waiver = ui.waitExists(id: "foundation-reunion-waiver-consent")
            waiver.tap()
            ui.tap(id: "foundation-reunion-consent")
            XCTAssertTrue(ui.element(id: "foundation-reunion-consent").waitForNonExistence(timeout: 30))
        }
        ui.shot("45-journey-waiver-\(role)", in: self)
    }

    private func paidReunionConsent() {
        // A is already on the reunion list after proposing; consenters
        // return from the waiver proposal detail to the list.
        if role != "A" { ui.back() }
        ui.pullToRefresh()
        if role == "A" {
            ui.tap(id: "foundation-reunion-propose")
            ui.tap(label: "카페")
            ui.type("마포구", intoId: "foundation-reunion-region-input")
            ui.tap(id: "foundation-reunion-propose-send")
            XCTAssertTrue(app.navigationBars["다시 만나기"].waitForExistence(timeout: 30))
        } else {
            pollReunionRow()
            ui.tap(id: "foundation-reunion-consent")
            XCTAssertTrue(ui.element(id: "foundation-reunion-consent").waitForNonExistence(timeout: 30))
        }
    }

    /// Poll the reunion list until the newest proposal row appears.
    private func pollReunionRow() {
        let deadline = Date().addingTimeInterval(180)
        while Date() < deadline {
            let rows = app.descendants(matching: .any).matching(
                identifier: "foundation-reunion-row")
            if rows.count > 0 {
                rows.element(boundBy: 0).tap()
                if ui.element(id: "foundation-reunion-consent")
                    .waitForExistence(timeout: 10) { return }
                ui.back()
            }
            ui.pullToRefresh()
        }
        XCTFail("재만남 제안이 나타나지 않는다")
    }

    /// Financial inbox regression for reunion: row must land on the
    /// proposal detail with the payment card, not the application.
    private func openReunionFromFinancialInbox() {
        for _ in 0..<6 where !ui.element(id: "foundation-home-inbox").exists {
            ui.back()
        }
        ui.tap(id: "foundation-home-inbox")
        ui.tap(id: "foundation-inbox-row-reunion")
        ui.see("결제 대기 중")
        ui.shot("46-journey-reunion-payment-\(role)", in: self)
    }

    private func payReunion() {
        ui.tap(id: "foundation-reunion-pay")
        ui.see("결제가 진행 중이에요")
        if role == "A" {
            // Response-loss recovery surface: terminate + relaunch
            // while the intent is in flight; the same payment state
            // must be restored, never a fresh payable card.
            app.terminate()
            app.launch()
            XCTAssertTrue(app.navigationBars["내 팀"].waitForExistence(
                timeout: UITestDriver.patience))
            ui.tap(id: "foundation-home-inbox")
            ui.tap(id: "foundation-inbox-row-reunion")
            XCTAssertFalse(ui.element(id: "foundation-reunion-pay").exists,
                           "재실행 뒤 새 결제를 시작할 수 있으면 안 된다")
        }
    }

    private func refreshReunion(expect text: String) {
        if ui.element(id: "foundation-reunion-refresh").exists {
            ui.tap(id: "foundation-reunion-refresh")
        }
        ui.see(text)
    }

    // MARK: - Leave / re-entry (#149 regression)

    private func leaveGroupIfA() {
        guard role == "A" else { return }
        for _ in 0..<6 where !ui.element(id: "foundation-home-group").exists {
            ui.back()
        }
        ui.tap(id: "foundation-home-group")
        ui.tap(id: "foundation-group-row")
        ui.tap(id: "foundation-group-leave")
        ui.tap(app.sheets.buttons["그룹 나가기"], "그룹 나가기 확인")
        ui.see("그룹이 종료됐어요")
    }

    private func reenterAfterDissolution() {
        if role != "A" {
            while !ui.element(id: "foundation-home-group").exists {
                ui.back()
            }
            ui.tap(id: "foundation-home-group")
            ui.tap(id: "foundation-group-row")
            ui.see("그룹이 종료됐어요")
        }
        openReunionList()
        // Confirmed paid proposal stays reachable with its financial
        // record and meeting entry after dissolution.
        let rows = app.descendants(matching: .any).matching(
            identifier: "foundation-reunion-row")
        XCTAssertTrue(rows.firstMatch.waitForExistence(
            timeout: UITestDriver.patience))
        rows.element(boundBy: rows.count - 1).tap()
        ui.see("다시 만나기가 확정됐어요")
        ui.see("결제 완료")
        ui.tap(id: "foundation-reunion-meeting")
        ui.see("다시 만나기")
        ui.shot("48-journey-reentry-\(role)", in: self)
    }
}
