import XCTest

final class NativeBackendUITests: XCTestCase {
    private struct Configuration: Decodable {
        struct User: Decodable { let id: String; let email: String; let password: String }
        let url: URL
        let key: String
        let room: String
        let users: [User]
    }

    @MainActor
    func testGroupMessageFromNativeUIReachesAuthorizedPeerOnly() async throws {
        continueAfterFailure = false
        let raw = try XCTUnwrap(ProcessInfo.processInfo.environment["REEL_TEST_CONFIGURATION"],
                                "The isolated backend fixture was not passed by the native suite runner")
        let config = try JSONDecoder().decode(Configuration.self,from: Data(raw.utf8))
        XCTAssertTrue(["127.0.0.1","localhost","::1"].contains(config.url.host ?? ""))
        XCTAssertEqual(config.users.count,5)
        let app = XCUIApplication()
        app.launchArguments = ["-native-backend-test","-native-drop-first-ack","-AppleLanguages","(ko)","-AppleLocale","ko_KR"]
        app.launchEnvironment = [
            "REEL_SUPABASE_URL": config.url.absoluteString,
            "REEL_SUPABASE_PUBLISHABLE_KEY": config.key,
            "REEL_NATIVE_TEST_EMAIL": config.users[0].email,
            "REEL_NATIVE_TEST_PASSWORD": config.users[0].password,
        ]
        let launchStart = Date()
        app.launch()

        let conversations = app.tabBars.buttons["대화"]
        XCTAssertTrue(conversations.waitForExistence(timeout:18),
                      "The real authenticated app must open its home. UI: \(app.debugDescription)")
        print("Native test cold launch to authenticated tabs (ms):", Int(Date().timeIntervalSince(launchStart) * 1000))
        shot(app,"native-backend-home")
        conversations.tap()
        let room = app.buttons["native-room-" + config.room].firstMatch
        XCTAssertTrue(room.waitForExistence(timeout:15),"The authenticated account's group must be listed")
        room.tap()
        let composer = app.descendants(matching:.any).matching(identifier:"native-chat-composer").firstMatch
        XCTAssertTrue(composer.waitForExistence(timeout:15),"The native app must authorize group history before composing")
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
        app.terminate()
        let initialEnvironment = app.launchEnvironment
        app.launchEnvironment.removeValue(forKey: "REEL_NATIVE_TEST_EMAIL")
        app.launchEnvironment.removeValue(forKey: "REEL_NATIVE_TEST_PASSWORD")
        app.launch()
        XCTAssertTrue(conversations.waitForExistence(timeout:15),
                      "A cold launch must restore the persisted session without fixture sign-in")
        conversations.tap()
        XCTAssertTrue(room.waitForExistence(timeout:12))
        room.tap()
        XCTAssertTrue(app.staticTexts[message].firstMatch.waitForExistence(timeout:12),
                      "Restart must recover the acknowledged server message after response loss")
        XCTAssertEqual(app.staticTexts.matching(identifier:message).count,1)
        let (stored,verifiedStatus)=try await page(config,token:peer)
        XCTAssertEqual(verifiedStatus,200)
        XCTAssertEqual(try JSONDecoder().decode(Page.self,from:stored).items.filter { $0.text == message }.count,1)
        shot(app,"native-backend-message-recovered")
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

    private struct Page: Decodable {
        struct Message: Decodable { let id: UUID; let text: String?; let clientId: UUID? }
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

    private func page(_ config:Configuration,token:String) async throws -> (Data,Int) {
        try await post(config.url.appending(path:"rest/v1/rpc/group_messages_page"),key:config.key,
                       token:token,body:["body":["id":config.room]])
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
