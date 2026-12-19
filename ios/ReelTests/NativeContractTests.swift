import XCTest
@testable import Reel

@MainActor
final class NativeContractTests: XCTestCase {
    func testRecallFiltersUseTheSessionContract() throws {
        let filters = try XCTUnwrap(NativeRecallFilters(keywords: " 보드게임, 산책 ", nickname: " 바다 ",
                                                       minimum: "24", maximum: "29", samePod: true))
        let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(filters)) as? [String: Any])
        XCTAssertEqual(payload["terms"] as? [String], ["보드게임", "산책"])
        XCTAssertEqual(payload["nickname"] as? String, "바다")
        XCTAssertEqual(payload["minAge"] as? Int, 24)
        XCTAssertEqual(payload["maxAge"] as? Int, 29)
        XCTAssertEqual(payload["samePod"] as? Bool, true)
        XCTAssertNil(NativeRecallFilters(keywords: "a,b,c,d,e,f,g", nickname: "", minimum: "", maximum: "", samePod: false))
        XCTAssertNil(NativeRecallFilters(keywords: "", nickname: "", minimum: "18", maximum: "", samePod: false))
        XCTAssertNil(NativeRecallFilters(keywords: "", nickname: "", minimum: "30", maximum: "27", samePod: false))
    }

    func testRecallSentenceUsesOnlySupportedPublicConditions() throws {
        let filters = try XCTUnwrap(NativeRecallFilters.fromSentence("같은 소그룹에서 보드게임을 좋아하던 20대 초반 사람"))
        XCTAssertEqual(filters.terms, ["보드게임"])
        XCTAssertTrue(filters.samePod)
        XCTAssertEqual(filters.minAge, 20)
        XCTAssertEqual(filters.maxAge, 22)
        XCTAssertEqual(NativeRecallFilters.fromSentence("닉네임이 바다, 25세")?.nickname, "바다")
        XCTAssertNil(NativeRecallFilters.fromSentence("전화번호를 찾아줘"))
        XCTAssertNil(NativeRecallFilters.fromSentence(String(repeating: "가", count: 161)))
    }

    func testProfileScalarNormalization() {
        XCTAssertEqual(ProfileText.normalized("  한글 \t Cafe\u{0301} 👩‍💻  "), "한글 Café 👩‍💻")
        XCTAssertTrue(ProfileText.valid(String(repeating: "가", count: 100), range: 5...100))
        XCTAssertFalse(ProfileText.valid(String(repeating: "가", count: 101), range: 5...100))
        XCTAssertFalse(ProfileText.valid(String(repeating: "\u{200B}",count: 5), range: 5...100))
        XCTAssertTrue(ProfileText.valid("👩‍💻é가", range: 5...100))
    }

    func testUnreviewedGroupStatusUsesAnonymousIntroCards() throws {
        let wire = """
        {
          "state": "ACTIVE",
          "room": "10000000-0000-4000-8000-000000000001",
          "introRequired": true,
          "intro": [{
            "id": "10000000-0000-4000-8000-000000000002",
            "photo": null,
            "age": 27,
            "gender": null,
            "region": "마포구",
            "occupation": "employee",
            "seen": false
          }],
          "members": []
        }
        """
        let group = try JSONDecoder().decode(NativeGroup.self, from: Data(wire.utf8))
        let intro = try XCTUnwrap(group.intro.first)
        XCTAssertEqual(group.introRequired, true)
        XCTAssertTrue(group.members.isEmpty)
        XCTAssertFalse(intro.seen)
        XCTAssertEqual(intro.summary, "27세 · 마포구 · 직장인")
    }

    func testActivitySearchUsesKoreanTimeAndAuthoritativeDistance() throws {
        let now = try Date.ISO8601FormatStyle().parse("2026-12-18T00:00:00Z")
        let saturday = try Date.ISO8601FormatStyle().parse("2026-12-18T23:00:00Z")
        let card = NativeActivitySearch.Card(title: "아침 공원 모임", activity: "walk", region: "서울 마포구",
                                             price: 8000, start: saturday, available: true, beginner: true)
        var filters = NativeActivitySearch()
        filters.region = "마포구"
        filters.distance = "3"
        filters.start = saturday
        filters.end = saturday
        let query = "주말 오전 산책 1만원 이하"
        XCTAssertTrue(filters.matches(card, query: query, aliases: ["산책"], distanceKM: 2.8, now: now))
        XCTAssertFalse(filters.matches(card, query: query, aliases: ["산책"], distanceKM: nil, now: now))
        XCTAssertFalse(filters.matches(card, query: query, aliases: ["산책"], distanceKM: 3.1, now: now))
        XCTAssertFalse(filters.matches(card, query: "주말 오후 산책", aliases: ["산책"], distanceKM: 2.8, now: now))
        filters.maximum = "7000"
        XCTAssertFalse(filters.matches(card, query: query, aliases: ["산책"], distanceKM: 2.8, now: now))
        filters.end = now
        XCTAssertFalse(filters.valid)
    }

    func testPublicActivityShareUsesConfiguredWebOrigin() throws {
        let id = try XCTUnwrap(UUID(uuidString: "10000000-0000-4000-8000-000000000001"))
        var configuration = ReelConfiguration(url: try XCTUnwrap(URL(string: "https://api.example.test")),
                                              key: "fixture", invitationOrigin: nil, passBridge: nil)
        XCTAssertNil(configuration.publicActivityLink(id))
        configuration.experienceOrigin = URL(string: "https://activity.example.test")
        XCTAssertEqual(configuration.publicActivityLink(id)?.absoluteString,
                       "https://activity.example.test/experiences/10000000-0000-4000-8000-000000000001?source=share")
    }

    func testStrictCallbacksAndBearerLinks() throws {
        let good = try XCTUnwrap(URL(string: "reel://auth-callback?code=one"))
        XCTAssertTrue(BrowserSession.valid(good, callback: ReelConfiguration.callback, required: "code"))
        for invalid in ["reel://friend-team-invite?code=one","reel://auth-callback?code=one&code=two",
                        "reel://auth-callback/other?code=one","reel://auth-callback?code=one#token"] {
            XCTAssertFalse(BrowserSession.valid(try XCTUnwrap(URL(string: invalid)),
                                                callback: ReelConfiguration.callback, required: "code"))
        }
        let token = String(repeating: "a",count: 64)
        let origin = URL(string: "https://reel.example")
        XCTAssertEqual(LiveOnboardingService.inviteToken(try XCTUnwrap(URL(string: "https://reel.example/friend-team-invite/"+token)), origin: origin), token)
        XCTAssertNil(LiveOnboardingService.inviteToken(try XCTUnwrap(URL(string: "https://wrong.example/friend-team-invite/"+token)), origin: origin))
    }

    func testOutboxCrashRecoveryAndAcknowledgementHandoff() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let account = UUID()
        let room = ConversationID(scope: .group,id: UUID())
        let first = SessionIdentity(account: account,generation: UUID(),sequence: 1)
        let initial = MessageOutbox(directory: folder)
        try await initial.open(first)
        try await initial.enqueue(first,in: room,text: "테스트",reply: nil)
        let sending = try await initial.claim(first,in: room)
        let original = try XCTUnwrap(sending)
        XCTAssertEqual(original.state,.sending)
        let reopened = MessageOutbox(directory: folder)
        let second = SessionIdentity(account: account,generation: UUID(),sequence: 2)
        try await reopened.open(second)
        let reclaimed = try await reopened.claim(second,in: room)
        XCTAssertEqual(reclaimed?.id,original.id)
        XCTAssertEqual(reclaimed?.attempts,2)
        let server = UUID()
        let result = MessageAcknowledgement(id: server,clientId: original.id,createdAt: "2026-12-18T09:00:00+00:00",duplicate: true)
        try await reopened.ack(second,id: original.id,result: result)
        let afterAck = try await reopened.entries(second,in: room)
        XCTAssertEqual(afterAck.first?.acknowledgement?.id,server)
        try await reopened.reconcile(second,in: room,observed: [original.id])
        let afterRead = try await reopened.entries(second,in: room)
        XCTAssertTrue(afterRead.isEmpty)
        do {
            _ = try await reopened.claim(first,in: room)
            XCTFail("A prior session generation accessed the queue")
        } catch ReelBackendError.superseded {}
        try await reopened.clear(second)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appending(path: account.uuidString+".json").path))
        do {
            try await reopened.open(first)
            XCTFail("A delayed task could reopen the signed-out account")
        } catch ReelBackendError.superseded {}
        let newSession = SessionIdentity(account: account,generation: UUID(),sequence: 3)
        try await reopened.open(newSession)
        let relogged = try await reopened.entries(newSession,in: room)
        XCTAssertTrue(relogged.isEmpty)
    }

    func testLocalStorageScopesIncludePort() throws {
        func settings(_ raw: String) throws -> ReelConfiguration {
            ReelConfiguration(url:try XCTUnwrap(URL(string:raw)),key:"fixture",invitationOrigin:nil,passBridge:nil)
        }
        XCTAssertEqual(try settings("https://example.test:444").storageScope,
                       try settings("https://example.test:444/").storageScope)
        XCTAssertNotEqual(try settings("https://example.test:443").storageScope,
                          try settings("https://example.test:444").storageScope)
    }

    func testDecodeRealServerOnboardingFixture() throws {
        let url = try XCTUnwrap(Bundle(for:Self.self).url(forResource:"native-onboarding",withExtension:"json"))
        let state = try JSONDecoder().decode(NativeOnboardingState.self,from: Data(contentsOf: url))
        XCTAssertEqual(state.status,"PENDING")
        XCTAssertNil(state.extras)
        XCTAssertFalse(state.active)
        XCTAssertFalse(state.hasCurrentLocation)
    }
}
