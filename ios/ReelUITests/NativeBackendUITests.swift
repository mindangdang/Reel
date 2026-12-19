import XCTest

final class NativeBackendUITests: XCTestCase {
    private struct Configuration: Decodable {
        struct User: Decodable { let id: String; let email: String; let password: String }
        let url: URL
        let key: String
        let room: String?
        let candidate: String?
        let users: [User]
        let appointment: String?
        let interest: String?
        let privateMessage: String?
        let moment: String?
        let momentJPEG: String?
        let invitation: URL?

        func inRoom(_ room: String) -> Self {
            Self(url: url, key: key, room: room, candidate: candidate, users: users,
                 appointment: appointment, interest: interest, privateMessage: privateMessage, moment: moment,
                 momentJPEG: momentJPEG, invitation: invitation)
        }
    }

    @MainActor
    func testAcceptTeamInviteAndStartMatching() throws {
        continueAfterFailure = false
        let raw = try XCTUnwrap(ProcessInfo.processInfo.environment["REEL_TEST_CONFIGURATION"])
        let config = try JSONDecoder().decode(Configuration.self, from: Data(raw.utf8))
        let invite = try XCTUnwrap(config.invitation)
        XCTAssertTrue(["127.0.0.1", "localhost", "::1"].contains(config.url.host ?? ""))
        XCTAssertEqual(invite.scheme, "reel")
        XCTAssertEqual(invite.host, "friend-team-invite")

        let app = XCUIApplication()
        app.launchArguments = ["-native-backend-test", "-AppleLanguages", "(ko)", "-AppleLocale", "ko_KR"]
        app.launchEnvironment = [
            "REEL_SUPABASE_URL": config.url.absoluteString,
            "REEL_SUPABASE_PUBLISHABLE_KEY": config.key,
            "REEL_NATIVE_TEST_EMAIL": config.users[0].email,
            "REEL_NATIVE_TEST_PASSWORD": config.users[0].password,
        ]
        app.launch()
        let matching = app.tabBars.buttons["소셜링"]
        XCTAssertTrue(matching.waitForExistence(timeout: 18))
        app.open(invite)
        let accept = app.buttons["친구 초대 수락"]
        XCTAssertTrue(accept.waitForExistence(timeout: 12), "The live invitation must open the Friends tab")
        accept.tap()
        XCTAssertTrue(app.staticTexts["함께할 친구와 연결됐어요."].waitForExistence(timeout: 12))
        shot(app, "native-backend-invitation")

        matching.tap()
        let people = app.descendants(matching: .any)["native-match-peer"].firstMatch
        XCTAssertTrue(people.waitForExistence(timeout: 12))
        people.tap()
        app.buttons["네이티브 참여자 2"].firstMatch.tap()
        let districts = app.descendants(matching: .any)["native-match-district"].firstMatch
        XCTAssertTrue(districts.waitForExistence(timeout: 12))
        districts.tap()
        app.buttons["마포구"].firstMatch.tap()
        app.buttons["신청 시작"].tap()
        let conditions = app.buttons["신청 조건 보기"]
        XCTAssertTrue(conditions.waitForExistence(timeout: 12))
        shot(app, "native-backend-matching-started")
        conditions.tap()
        selectCondition(app.switches["카페"], in: app)
        selectCondition(app.switches["새로운 활동도 좋아요"], in: app)
        let addTime = app.buttons["시간 추가"]
        reveal(addTime, in: app)
        XCTAssertTrue(addTime.isEnabled)
        addTime.tap()
        selectCondition(app.switches["여성"], in: app)
        selectCondition(app.switches["남성"], in: app)
        selectCondition(app.switches["팀 신청에 동의해요"], in: app)
        let submit = app.buttons["내 조건 제출"]
        reveal(submit, in: app)
        XCTAssertTrue(submit.isEnabled)
        submit.tap()
        let confirmations = app.descendants(matching: .any)["native-match-confirmations"].firstMatch
        let confirmed = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == true AND value == %@", "나 완료 · 친구 대기"), object: confirmations)
        XCTAssertEqual(XCTWaiter.wait(for: [confirmed], timeout: 12), .completed)
        shot(app, "native-backend-primary-conditions")
    }

    @MainActor
    private func reveal(_ element: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<6 {
            if element.isHittable { return }
            app.swipeUp(velocity: .slow)
        }
        XCTAssertTrue(element.isHittable, "Could not bring \(element) into view")
    }

    @MainActor
    private func selectCondition(_ condition: XCUIElement, in app: XCUIApplication) {
        reveal(condition, in: app)
        condition.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        XCTAssertEqual(condition.value as? String, "1")
    }

    @MainActor
    func testGroupMessageFromNativeUIReachesAuthorizedPeerOnly() async throws {
        continueAfterFailure = false
        let raw = try XCTUnwrap(ProcessInfo.processInfo.environment["REEL_TEST_CONFIGURATION"],
                                "The isolated backend fixture was not passed by the native suite runner")
        let start = try JSONDecoder().decode(Configuration.self,from: Data(raw.utf8))
        XCTAssertTrue(["127.0.0.1","localhost","::1"].contains(start.url.host ?? ""))
        XCTAssertEqual(start.users.count,5)
        let app = XCUIApplication()
        app.launchArguments = ["-native-backend-test","-native-drop-first-ack","-AppleLanguages","(ko)","-AppleLocale","ko_KR"]
        app.launchEnvironment = [
            "REEL_SUPABASE_URL": start.url.absoluteString,
            "REEL_SUPABASE_PUBLISHABLE_KEY": start.key,
            "REEL_NATIVE_TEST_EMAIL": start.users[0].email,
            "REEL_NATIVE_TEST_PASSWORD": start.users[0].password,
        ]
        let launchStart = Date()
        app.launch()

        let conversations = app.tabBars.buttons["대화"]
        XCTAssertTrue(conversations.waitForExistence(timeout:18),
                      "The real authenticated app must open its home. UI: \(app.debugDescription)")
        print("Native test cold launch to authenticated tabs (ms):", Int(Date().timeIntervalSince(launchStart) * 1000))
        shot(app,"native-backend-home")
        let config = try await submitCandidate(app, start: start)
        conversations.tap()
        let room = app.buttons["native-room-" + (try XCTUnwrap(config.room))].firstMatch
        try XCTUnwrap(room.waitForExistence(timeout: 15) ? room : nil,
                      "The authenticated account's group must be listed").tap()
        let roomOpened = Date()
        for member in config.users[1...3].map(\.id).sorted() {
            let review = app.buttons["native-intro-" + member]
            let photoReady = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND enabled == true"), object: review)
            await fulfillment(of: [photoReady], timeout: 12)
            guard review.exists, review.isEnabled else {
                XCTFail("Each authorized introduction photo must load before review")
                return
            }
            review.tap()
        }
        let composer = app.descendants(matching:.any).matching(identifier:"native-chat-composer").firstMatch
        _ = try XCTUnwrap(composer.waitForExistence(timeout: 15) ? composer : nil,
                          "The native app must authorize group history before composing")
        print("Native test group tap to authorized composer including introductions (ms):", Int(Date().timeIntervalSince(roomOpened) * 1000))
        let message = "Native acceptance " + UUID().uuidString
        composer.tap()
        composer.typeText(message)
        let sentAt = Date()
        app.buttons["보내기"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts[message].firstMatch.waitForExistence(timeout:12))
        print("Native test send tap to visible message (ms):", Int(Date().timeIntervalSince(sentAt) * 1000))
        shot(app,"native-backend-group-message")

        let peer = try await token(config, user:config.users[1])
        var peerMessage: UUID?
        for _ in 0..<12 {
            let (data,status) = try await page(config,token:peer)
            XCTAssertEqual(status,200)
            let parsed = try JSONDecoder().decode(Page.self,from:data)
            let found = parsed.items.filter { $0.text == message }
            XCTAssertLessThanOrEqual(found.count,1)
            if let found = found.first {
                XCTAssertNil(found.clientId,"Only the sender receives its client operation UUID")
                peerMessage = found.id
                break
            }
            try await Task.sleep(for:.milliseconds(500))
        }
        XCTAssertNotNil(peerMessage,"A separate authenticated peer must observe the authoritative persisted message")
        print("Native test send tap to independent peer visibility (ms):", Int(Date().timeIntervalSince(sentAt) * 1000))
        app.terminate()
        let initialEnvironment = app.launchEnvironment
        app.launchEnvironment.removeValue(forKey: "REEL_NATIVE_TEST_EMAIL")
        app.launchEnvironment.removeValue(forKey: "REEL_NATIVE_TEST_PASSWORD")
        app.launch()
        XCTAssertTrue(conversations.waitForExistence(timeout:15),
                      "A cold launch must restore the persisted session without fixture sign-in")
        conversations.tap()
        XCTAssertTrue(room.waitForExistence(timeout:12))
        let reopenStarted = Date()
        room.tap()
        XCTAssertTrue(app.staticTexts[message].firstMatch.waitForExistence(timeout:12),
                      "Restart must recover the acknowledged server message after response loss")
        print("Native test group tap to restored message history (ms):", Int(Date().timeIntervalSince(reopenStarted) * 1000))
        XCTAssertEqual(app.staticTexts.matching(identifier:message).count,1)
        let (stored,verifiedStatus)=try await page(config,token:peer)
        XCTAssertEqual(verifiedStatus,200)
        XCTAssertEqual(try JSONDecoder().decode(Page.self,from:stored).items.filter { $0.text == message }.count,1)
        shot(app,"native-backend-message-recovered")

        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.state == .runningBackgroundSuspended || app.wait(for: .runningBackground, timeout: 12),
                      "The authenticated app must enter the background")
        app.activate()
        XCTAssertTrue(app.staticTexts[message].firstMatch.waitForExistence(timeout:12),
                      "Returning to the foreground must preserve the authorized conversation")
        for user in config.users[2...3] {
            let member = try await token(config, user:user)
            let (data,status) = try await page(config,token:member)
            XCTAssertEqual(status,200,"Every group member must be authorized")
            let found = try JSONDecoder().decode(Page.self,from:data).items.filter { $0.text == message }
            XCTAssertEqual(found.count,1,"Every group member must see exactly one persisted message")
            XCTAssertNil(found.first?.clientId,"Only the sender receives its client operation UUID")
        }
        let outsider = try await token(config,user:config.users[4])
        let (_,denied) = try await page(config,token:outsider)
        XCTAssertEqual(denied,403,"An independently authenticated outsider must reach the authorization gate")

        app.tabBars.buttons["소셜링"].tap()
        let appointments = app.buttons["그룹 약속"].firstMatch
        XCTAssertTrue(appointments.waitForExistence(timeout:15))
        appointments.tap()
        let propose = app.buttons["이 시간과 장소 제안"].firstMatch
        XCTAssertTrue(propose.waitForExistence(timeout:12), "The matched group's approved venue option must be actionable")
        propose.tap()
        let appointment = app.buttons.matching(NSPredicate(format:"identifier BEGINSWITH %@", "native-appointment-")).firstMatch
        if !appointment.waitForExistence(timeout: 5) { app.swipeUp() }
        XCTAssertTrue(appointment.waitForExistence(timeout:12), "The native proposal must appear after server acknowledgment")
        let appointmentPrefix = "native-appointment-"
        let appointmentID = String(appointment.identifier.dropFirst(appointmentPrefix.count))
        XCTAssertNotNil(UUID(uuidString: appointmentID))
        appointment.tap()
        let agree = app.buttons["이 약속에 동의"].firstMatch
        XCTAssertTrue(agree.waitForExistence(timeout:12))
        agree.tap()
        XCTAssertTrue(app.buttons["동의 철회"].firstMatch.waitForExistence(timeout:12))
        shot(app,"native-backend-appointment")
        let actor = try await token(config, user: config.users[0])
        let balanceBefore = try await creditBalance(config, token: actor)
        struct Agreement: Decodable { let version: Int; let agreed: Bool }
        let (agreementData, agreementStatus) = try await post(config.url.appending(path: "rest/v1/rpc/friend_group"),
            key: config.key, token: actor, body: ["action": "activity_agreement", "body": ["id": appointmentID]])
        XCTAssertEqual(agreementStatus, 200)
        let current = try JSONDecoder().decode(Agreement.self, from: agreementData)
        XCTAssertTrue(current.agreed)
        for person in config.users[1...3] {
            let member = try await token(config, user: person)
            let (_, status) = try await post(config.url.appending(path: "rest/v1/rpc/friend_group"), key: config.key,
                token: member, body: ["action": "agree_activity", "body": ["id": appointmentID, "version": current.version, "agree": true]])
            XCTAssertEqual(status, 200)
        }
        app.navigationBars["약속 상세"].buttons.firstMatch.tap()
        XCTAssertTrue(appointment.waitForExistence(timeout: 12))
        appointment.tap()
        let commitment = app.buttons["20C 보증금 제출"].firstMatch
        XCTAssertTrue(commitment.waitForExistence(timeout: 12))
        commitment.tap()
        app.buttons["20C 제출"].firstMatch.tap()
        let deposit = app.descendants(matching: .any)["native-appointment-deposit-state"].firstMatch
        let held = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND value == %@", "보유 중"), object: deposit)
        await fulfillment(of: [held], timeout: 12)
        let balanceAfter = try await creditBalance(config, token: actor)
        XCTAssertEqual(balanceAfter, balanceBefore - 20)
        shot(app,"native-backend-appointment-deposit")

        let profile = app.tabBars.buttons["프로필"]
        profile.tap()
        app.buttons["로그아웃"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Apple로 로그인"].firstMatch.waitForExistence(timeout:12))
        XCTAssertFalse(app.staticTexts[message].exists)
        shot(app,"native-backend-signed-out")

        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["Apple로 로그인"].firstMatch.waitForExistence(timeout:12))
        XCTAssertFalse(conversations.exists, "Logout must survive a cold launch")
        app.terminate()
        app.launchEnvironment = initialEnvironment
        app.launch()
        XCTAssertTrue(conversations.waitForExistence(timeout:15), "The same account must be able to sign in again")
        conversations.tap()
        XCTAssertTrue(room.waitForExistence(timeout:12))
        room.tap()
        XCTAssertTrue(app.staticTexts[message].firstMatch.waitForExistence(timeout:12))

        app.terminate()
        app.launchEnvironment["REEL_NATIVE_TEST_EMAIL"] = config.users[4].email
        app.launchEnvironment["REEL_NATIVE_TEST_PASSWORD"] = config.users[4].password
        app.launch()
        XCTAssertTrue(conversations.waitForExistence(timeout:15))
        conversations.tap()
        XCTAssertTrue(app.staticTexts["아직 개인 대화가 없어요."].waitForExistence(timeout:12),
                      "The outsider's conversation request must complete before inspecting the room list")
        XCTAssertFalse(room.exists, "The outsider must not inherit the previous account's room")
        XCTAssertFalse(app.staticTexts[message].exists)
    }

    @MainActor
    private func submitCandidate(_ app: XCUIApplication, start: Configuration) async throws -> Configuration {
        let id = try XCTUnwrap(start.candidate)
        let candidate = app.buttons["native-matching-candidate-" + id].firstMatch
        _ = try XCTUnwrap(candidate.waitForExistence(timeout: 15) ? candidate : nil,
                          "The assigned recommendation must be actionable")
        XCTAssertEqual(candidate.value as? String, "선택 안 됨")
        candidate.tap()
        let submit = app.buttons["내 선택 제출"].firstMatch
        _ = try XCTUnwrap(submit.waitForExistence(timeout: 12) ? submit : nil,
                          "The whole candidate row must change the selection")
        XCTAssertEqual(candidate.value as? String, "선택됨")
        shot(app, "native-backend-candidate")
        submit.tap()
        let groupEntry = app.buttons["그룹 대화"].firstMatch
        if !groupEntry.waitForExistence(timeout: 5) { app.swipeUp() }
        XCTAssertTrue(groupEntry.waitForExistence(timeout: 12),
                      "The fourth participant's native choice must expose the assigned group")
        struct Group: Decodable {
            struct Intro: Decodable { let id: UUID; let seen: Bool }
            let room: String
            let intro: [Intro]
        }
        let endpoint = start.url.appending(path: "rest/v1/rpc/friend_group")
        let statusBody: [String: Any] = ["action": "status", "body": [:] as [String: String]]
        let owner = try await token(start, user: start.users[0])
        let (data, status) = try await post(endpoint, key: start.key, token: owner, body: statusBody)
        XCTAssertEqual(status, 200)
        let group = try JSONDecoder().decode(Group.self, from: data)
        for person in start.users[1...3] {
            let peer = try await token(start, user: person)
            let (currentData, currentStatus) = try await post(endpoint, key: start.key, token: peer, body: statusBody)
            XCTAssertEqual(currentStatus, 200)
            let current = try JSONDecoder().decode(Group.self, from: currentData)
            XCTAssertEqual(current.room, group.room)
            for intro in current.intro where !intro.seen {
                let (_, reviewStatus) = try await post(endpoint, key: start.key, token: peer,
                    body: ["action": "review", "body": ["id": group.room, "peer": intro.id.uuidString.lowercased()]])
                XCTAssertEqual(reviewStatus, 200)
            }
        }
        return start.inRoom(group.room)
    }

    @MainActor
    func testAcceptedPrivateConversationAndDisclosureWithdrawal() async throws {
        continueAfterFailure = false
        let raw = try XCTUnwrap(ProcessInfo.processInfo.environment["REEL_TEST_CONFIGURATION"])
        let config = try JSONDecoder().decode(Configuration.self, from: Data(raw.utf8))
        let message = try XCTUnwrap(config.privateMessage)
        let momentID = try XCTUnwrap(config.moment)
        let momentJPEG = try XCTUnwrap(config.momentJPEG)
        let app = XCUIApplication()
        app.launchArguments = ["-native-backend-test", "-native-drop-first-moment-ack", "-AppleLanguages", "(ko)", "-AppleLocale", "ko_KR"]
        app.launchEnvironment = [
            "REEL_SUPABASE_URL": config.url.absoluteString,
            "REEL_SUPABASE_PUBLISHABLE_KEY": config.key,
            "REEL_NATIVE_TEST_EMAIL": config.users[0].email,
            "REEL_NATIVE_TEST_PASSWORD": config.users[0].password,
            "REEL_NATIVE_TEST_MOMENT_JPEG": momentJPEG,
        ]
        app.launch()
        let conversations = app.tabBars.buttons["대화"]
        XCTAssertTrue(conversations.waitForExistence(timeout:18))
        conversations.tap()
        let room = app.buttons["native-room-" + (try XCTUnwrap(config.room))].firstMatch
        XCTAssertTrue(room.waitForExistence(timeout:12))
        room.tap()
        let moment = app.buttons["native-moment-" + momentID].firstMatch
        XCTAssertTrue(moment.waitForExistence(timeout:12))
        let openTime = Date()
        moment.tap()
        let heart = app.buttons["❤️ 0"].firstMatch
        XCTAssertTrue(heart.waitForExistence(timeout:12), "Authorized media must render before reaction buttons appear")
        print("Native test Moment tap to authorized photo rendering (ms):", Int(Date().timeIntervalSince(openTime) * 1000))
        heart.tap()
        XCTAssertTrue(app.buttons["❤️ 1"].firstMatch.waitForExistence(timeout:12))
        shot(app,"native-backend-moment")
        app.navigationBars["모먼트"].buttons.firstMatch.tap()
        measureMomentNavigation(app, moment: moment)
        moment.tap()
        app.buttons["사진에 답장"].tap()
        let groupComposer = app.descendants(matching: .any).matching(identifier: "native-chat-composer").firstMatch
        XCTAssertTrue(groupComposer.waitForExistence(timeout: 12))
        groupComposer.tap()
        groupComposer.typeText("Native Moment reply")
        app.buttons["보내기"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Native Moment reply"].firstMatch.waitForExistence(timeout: 12))
        let peer = try await token(config, user: config.users[2])
        var replyFound = false
        for _ in 0..<12 {
            let (body, status) = try await page(config, token: peer)
            XCTAssertEqual(status, 200)
            let rows = try JSONDecoder().decode(Page.self, from: body).items
            let replies = rows.filter { $0.text == "Native Moment reply" && $0.replyMomentId?.uuidString.lowercased() == momentID }
            XCTAssertLessThanOrEqual(replies.count, 1)
            if !replies.isEmpty { replyFound = true; break }
            try await Task.sleep(for: .milliseconds(500))
        }
        XCTAssertTrue(replyFound, "An independent member must see one reply referencing the authorized Moment")
        try await verifyMomentUploadRecovery(app, configuration: config, room: room, peer: peer)
        app.navigationBars["그룹 대화"].buttons.firstMatch.tap()
        let chat = try await sendAttendedInterest(app, configuration: config, peer: peer, firstMessage: message)
        conversations.tap()

        let direct = app.buttons["native-private-" + chat].firstMatch
        if !direct.waitForExistence(timeout: 4) { app.swipeDown() }
        XCTAssertTrue(direct.waitForExistence(timeout:12), "The accepted relationship must open a private chat")
        direct.tap()
        let composer = app.descendants(matching:.any).matching(identifier:"native-chat-composer").firstMatch
        XCTAssertTrue(composer.waitForExistence(timeout:12))
        XCTAssertTrue(app.staticTexts[message].firstMatch.waitForExistence(timeout:12))
        composer.tap()
        composer.typeText("Native private reply")
        app.buttons["보내기"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Native private reply"].firstMatch.waitForExistence(timeout:12))
        var received = false
        for _ in 0..<12 {
            struct PrivatePage: Decodable {
                struct Post: Decodable { let text: String }
                let posts: [Post]
            }
            let (body, status) = try await post(config.url.appending(path: "rest/v1/rpc/activity_connections"), key: config.key,
                token: peer, body: ["action": "conversation", "body": ["scope": "private", "context": chat]])
            XCTAssertEqual(status, 200)
            let history = try JSONDecoder().decode(PrivatePage.self, from: body)
            let replies = history.posts.filter { $0.text == "Native private reply" }
            XCTAssertLessThanOrEqual(replies.count, 1)
            if !replies.isEmpty { received = true; break }
            try await Task.sleep(for: .milliseconds(500))
        }
        XCTAssertTrue(received, "The recipient must see the native private reply before withdrawal and logout")
        shot(app,"native-backend-private")

        app.navigationBars.firstMatch.buttons.firstMatch.tap()
        app.tabBars.buttons["소셜링"].tap()
        let privacy = app.buttons["그룹 공개 설정과 안전"].firstMatch
        XCTAssertTrue(privacy.waitForExistence(timeout:12))
        privacy.tap()
        app.buttons["공개 동의 철회"].firstMatch.tap()
        let confirm = app.buttons["공개 철회 및 나가기"]
        XCTAssertTrue(confirm.waitForExistence(timeout:8))
        confirm.tap()
        XCTAssertTrue(app.navigationBars["소셜링"].waitForExistence(timeout:12))
        for _ in 0..<12 where privacy.exists {
            try await Task.sleep(for: .milliseconds(500))
        }
        XCTAssertFalse(privacy.exists)
        app.tabBars.buttons["프로필"].tap()
        app.buttons["로그아웃"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Apple로 로그인"].firstMatch.waitForExistence(timeout:12))
        shot(app,"native-backend-privacy-sign-out")
    }

    @MainActor
    private func sendAttendedInterest(_ app: XCUIApplication, configuration config: Configuration,
                                      peer: String, firstMessage: String) async throws -> String {
        let appointment = try XCTUnwrap(config.appointment)
        let interest = try XCTUnwrap(config.interest)
        app.tabBars.buttons["소셜링"].tap()
        let appointments = app.buttons["그룹 약속"].firstMatch
        XCTAssertTrue(appointments.waitForExistence(timeout: 15))
        appointments.tap()
        let record = app.buttons["native-appointment-" + appointment].firstMatch
        if !record.waitForExistence(timeout: 5) { app.swipeUp() }
        XCTAssertTrue(record.waitForExistence(timeout: 12))
        record.tap()
        let attendees = app.buttons["함께 만난 그룹원"].firstMatch
        XCTAssertTrue(attendees.waitForExistence(timeout: 12))
        attendees.tap()
        let request = app.buttons["native-relationship-interest-" + config.users[2].id].firstMatch
        XCTAssertTrue(request.waitForExistence(timeout: 12))
        request.tap()
        let alert = app.alerts["호감 메시지"]
        let field = alert.textFields["메시지"]
        XCTAssertTrue(field.waitForExistence(timeout: 8))
        field.tap()
        field.typeText(interest)
        let send = alert.buttons.matching(NSPredicate(format: "label ENDSWITH %@", "보내기")).firstMatch
        XCTAssertTrue(send.waitForExistence(timeout: 8))
        send.tap()
        XCTAssertTrue(app.staticTexts["보냈어요."].firstMatch.waitForExistence(timeout: 12))
        shot(app, "native-backend-relationship-interest")

        struct Request: Decodable { let id: String; let state: String; let body: String?; let incoming: Bool }
        let endpoint = config.url.appending(path: "rest/v1/rpc/activity_connections")
        let (data, status) = try await post(endpoint, key: config.key, token: peer,
            body: ["action": "inbox", "body": [:] as [String: String]])
        XCTAssertEqual(status, 200)
        let inbox = try JSONDecoder().decode([Request].self, from: data)
        let matching = inbox.filter { $0.state == "PENDING" && $0.body == interest && $0.incoming }
        XCTAssertEqual(matching.count, 1)
        let chat = try XCTUnwrap(matching.first?.id)
        let (_, acceptStatus) = try await post(endpoint, key: config.key, token: peer,
            body: ["action": "accept", "body": ["id": chat]])
        XCTAssertEqual(acceptStatus, 200)
        let actor = try await token(config, user: config.users[0])
        let postBody = ["scope": "private", "context": chat, "clientId": UUID().uuidString.lowercased(), "text": firstMessage]
        for _ in 0..<2 {
            let (_, postStatus) = try await post(endpoint, key: config.key, token: actor,
                body: ["action": "post", "body": postBody])
            XCTAssertEqual(postStatus, 200)
        }
        for title in ["함께 만난 그룹원", "약속 상세", "약속"] {
            app.navigationBars[title].buttons.firstMatch.tap()
        }
        return chat
    }

    @MainActor
    private func measureMomentNavigation(_ app: XCUIApplication, moment: XCUIElement) {
        let options = XCTMeasureOptions()
        options.iterationCount = 3
        measure(metrics: [XCTMemoryMetric(application: app)], options: options) {
            for _ in 0..<2 {
                XCTAssertTrue(moment.waitForExistence(timeout: 12))
                moment.tap()
                XCTAssertTrue(app.buttons["사진에 답장"].waitForExistence(timeout: 12))
                app.navigationBars["모먼트"].buttons.firstMatch.tap()
            }
        }
    }

    @MainActor
    private func verifyMomentUploadRecovery(_ app: XCUIApplication, configuration: Configuration,
                                            room: XCUIElement, peer: String) async throws {
        let caption = "Native upload " + UUID().uuidString
        let upload = app.buttons["모먼트 올리기"].firstMatch
        XCTAssertTrue(upload.waitForExistence(timeout: 12))
        upload.tap()
        let consent = app.switches["그룹 멤버에게 사진을 보여주는 데 동의해요"].firstMatch
        XCTAssertTrue(consent.waitForExistence(timeout: 12))
        consent.tap()
        let notes = app.textFields["설명"].firstMatch
        notes.tap()
        notes.typeText(caption + "\n")
        let publish = app.buttons["모먼트 게시"].firstMatch
        XCTAssertTrue(publish.isEnabled)
        publish.tap()
        XCTAssertTrue(app.staticTexts["연결이 원활하지 않아요. 잠시 뒤 다시 확인해 주세요."].waitForExistence(timeout: 12))
        shot(app, "native-backend-moment-acknowledgement-lost")
        let (before, beforeStatus) = try await page(configuration, token: peer)
        XCTAssertEqual(beforeStatus, 200)
        let committed = try JSONDecoder().decode(Page.self, from: before).items.filter { $0.moment?.caption == caption }
        XCTAssertEqual(committed.count, 1, "The independent peer must see the committed upload before retry")
        let original = try XCTUnwrap(committed.first?.moment?.id)

        app.terminate()
        app.launchEnvironment.removeValue(forKey: "REEL_NATIVE_TEST_EMAIL")
        app.launchEnvironment.removeValue(forKey: "REEL_NATIVE_TEST_PASSWORD")
        app.launchEnvironment.removeValue(forKey: "REEL_NATIVE_TEST_MOMENT_JPEG")
        app.launch()
        let conversations = app.tabBars.buttons["대화"]
        XCTAssertTrue(conversations.waitForExistence(timeout: 18))
        conversations.tap()
        XCTAssertTrue(room.waitForExistence(timeout: 12))
        room.tap()
        XCTAssertTrue(upload.waitForExistence(timeout: 12))
        upload.tap()
        XCTAssertTrue(app.staticTexts[caption].waitForExistence(timeout: 12), "The same local draft must survive termination")
        app.buttons["게시 상태 확인 및 재시도"].firstMatch.tap()
        let published = app.buttons["native-moment-" + original.uuidString.lowercased()].firstMatch
        XCTAssertTrue(published.waitForExistence(timeout: 12))
        let (after, afterStatus) = try await page(configuration, token: peer)
        XCTAssertEqual(afterStatus, 200)
        let recovered = try JSONDecoder().decode(Page.self, from: after).items.filter { $0.moment?.caption == caption }
        XCTAssertEqual(recovered.compactMap { $0.moment?.id }, [original], "Recovery must reuse the first publication")
        shot(app, "native-backend-moment-upload-recovered")
    }

    private struct Page: Decodable {
        struct Message: Decodable {
            let id: UUID
            let text: String?
            let clientId: UUID?
            let replyMomentId: UUID?
            struct Moment: Decodable { let id: UUID; let caption: String? }
            let moment: Moment?
        }
        let items: [Message]
    }

    private func token(_ config:Configuration,user:Configuration.User) async throws -> String {
        struct Token:Decodable { let access_token:String; struct Actor:Decodable { let id:String }; let user:Actor }
        var url = URLComponents(url:config.url.appending(path:"auth/v1/token"),resolvingAgainstBaseURL:false)
        url?.queryItems = [.init(name:"grant_type",value:"password")]
        let (body,status) = try await post(try XCTUnwrap(url?.url),key:config.key,
                                           body:["email":user.email,"password":user.password])
        XCTAssertEqual(status,200)
        let token = try JSONDecoder().decode(Token.self,from:body)
        XCTAssertEqual(token.user.id,user.id)
        return token.access_token
    }

    private func creditBalance(_ config: Configuration, token: String) async throws -> Int {
        struct Wallet: Decodable { let balance: Int }
        let (body, status) = try await post(config.url.appending(path: "rest/v1/rpc/friend_points"),
            key: config.key, token: token, body: ["action": "wallet", "body": [:] as [String: String]])
        XCTAssertEqual(status, 200)
        return try JSONDecoder().decode(Wallet.self, from: body).balance
    }

    private func page(_ config:Configuration,token:String) async throws -> (Data,Int) {
        try await post(config.url.appending(path:"rest/v1/rpc/group_messages_page"),key:config.key,
                       token:token,body:["body":["id":try XCTUnwrap(config.room)]])
    }

    private func post(_ url:URL,key:String,token:String?=nil,body:[String:Any]) async throws -> (Data,Int) {
        var request = URLRequest(url:url)
        request.httpMethod = "POST"
        request.setValue(key,forHTTPHeaderField:"apikey")
        request.setValue("application/json",forHTTPHeaderField:"Content-Type")
        if let token { request.setValue("Bearer "+token,forHTTPHeaderField:"Authorization") }
        request.httpBody = try JSONSerialization.data(withJSONObject:body)
        let (data,response) = try await URLSession.shared.data(for:request)
        return (data,try XCTUnwrap((response as? HTTPURLResponse)?.statusCode))
    }

    @MainActor private func shot(_ app:XCUIApplication,_ name:String) {
        let attachment = XCTAttachment(screenshot:app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}
