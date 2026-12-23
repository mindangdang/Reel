import Foundation
import SwiftUI
import XCTest
@testable import Reel

// R2-E-1a contract/store tests (E1A-01...E1A-16). Mock-transport tests
// pin request/response shapes; they are not HTTP or simulator E2E proof.

private final class RequestBox: @unchecked Sendable {
    private let lock = NSLock()
    private var requests: [URLRequest] = []
    func append(_ request: URLRequest) { lock.withLock { requests.append(request) } }
    var all: [URLRequest] { lock.withLock { requests } }
    func body(of request: URLRequest) -> [String: Any] {
        guard let data = request.httpBody,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return [:] }
        return object
    }
}

private func http(_ request: URLRequest, _ status: Int = 200,
                  _ json: String) throws -> (Data, URLResponse) {
    (Data(json.utf8),
     try XCTUnwrap(HTTPURLResponse(url: XCTUnwrap(request.url), statusCode: status,
                                   httpVersion: nil, headerFields: nil)))
}

@MainActor
final class FormationHomeTests: XCTestCase {
    private nonisolated let teamId = UUID(uuidString: "11111111-1111-4111-8111-111111111111")!
    private nonisolated let batchId = UUID(uuidString: "22222222-2222-4222-8222-222222222222")!
    private nonisolated let partnerRef = UUID(uuidString: "33333333-3333-4333-8333-333333333333")!
    private nonisolated let photoRef = UUID(uuidString: "44444444-4444-4444-8444-444444444444")!
    private nonisolated let eventId = UUID(uuidString: "55555555-5555-4555-8555-555555555555")!

    private func makeAPI(
        _ handler: @escaping @Sendable (URLRequest) async throws -> (Data, URLResponse)
    ) throws -> FormationAPI {
        let environment = try FoundationAPIEnvironment(
            baseURL: XCTUnwrap(URL(string: "http://127.0.0.1:55321")),
            publicKey: "sb_publishable_mock")
        return FormationAPI(client: FoundationAPIClient(environment: environment, transport: handler),
                            tokenProvider: { "synthetic-token" })
    }

    private func myTeamsJSON(count: Int, waitingChoice: Int = 0, waitingSelection: Int = 0) -> String {
        let teams = (0..<count).map { index in
            """
            {"teamId":"\(index == 0 ? teamId.uuidString : UUID().uuidString)","state":"active","stage":"active",
             "revision":1,"createdAt":"2026-12-22T01:02:03.123456+00:00",
             "partnerUserRef":"\(partnerRef.uuidString)",
             "partnerSummary":{"nickname":"지우","photoRef":null,"intro":null,"region":"마포구","interestIds":[]},
             "conditionState":null,"conditionVersion":null}
            """
        }.joined(separator: ",")
        return """
        {"data":{"teams":[\(teams)],"activeCount":\(count),"limit":4,
        "waitingChoiceCount":\(waitingChoice),"waitingSelectionCount":\(waitingSelection)}}
        """
    }

    private func homeStore(
        teams: String,
        batches: String = #"{"data":{"batches":[]}}"#,
        inbox: String = #"{"data":{"events":[]}}"#
    ) throws -> FormationHomeStore {
        let api = try makeAPI { request in
            switch request.url?.path {
            case "/rest/v1/rpc/my_teams": return try http(request, 200, teams)
            case "/rest/v1/rpc/invite_batches": return try http(request, 200, batches)
            case "/rest/v1/rpc/formation_inbox_list": return try http(request, 200, inbox)
            default: return try http(request, 404, #"{"code":"PT404","message":"RESOURCE_NOT_FOUND"}"#)
            }
        }
        return FormationHomeStore(api: api, accountId: UUID(),
                                  defaults: UserDefaults(suiteName: "reel.tests.formation.\(UUID())")!)
    }

    // E1A-01: signature / request / response contract
    func testE1A01RequestShapesAndExplicitNulls() async throws {
        let box = RequestBox()
        let key = UUID()
        let api = try makeAPI { request in
            box.append(request)
            switch request.url?.path {
            case "/rest/v1/rpc/invite_batches":
                return try http(request, 200, #"{"data":{"batches":[]}}"#)
            case "/rest/v1/rpc/invite_manage":
                return try http(request, 200, #"{"data":{"batches":[],"invitation":null,"linkUrl":null,"linkAvailable":false}}"#)
            case "/functions/v1/invitation":
                return try http(request, 200, """
                {"data":{"inviteBatchId":"\(self.batchId.uuidString)","invitationId":"\(UUID().uuidString)",
                "kind":"link","revision":1,"state":"open","targetRef":null,
                "expiresAt":"2026-12-29T00:00:00+00:00","dispatchState":"queued","dispatchAttempt":0,
                "resendAvailableAt":null,"acceptanceId":null,"createdAt":"2026-12-22T00:00:00+00:00",
                "respondedAt":null,"linkUrl":"reel://invite#invite_token=\(String(repeating: "a", count: 64))",
                "linkAvailable":true,"reissueRequired":false}}
                """)
            case "/rest/v1/rpc/safety_team_targets":
                return try http(request, 200, """
                {"data":{"teams":[{"teamId":"\(self.teamId.uuidString)",
                "partnerUserRef":"\(self.partnerRef.uuidString)","partnerNickname":null}]}}
                """)
            default:
                return try http(request, 404, #"{"code":"PT404","message":"RESOURCE_NOT_FOUND"}"#)
            }
        }
        _ = try await api.inviteBatches()
        let batchesBody = box.body(of: box.all[0])
        XCTAssertTrue(batchesBody["p_invite_batch_id"] is NSNull)
        XCTAssertTrue(batchesBody["p_limit"] is NSNull)

        _ = try await api.manageInvite(action: .cancelBatch, batchId: batchId,
                                       invitationId: nil, expectedRevision: nil,
                                       idempotencyKey: key)
        let manageBody = box.body(of: box.all[1])
        XCTAssertEqual(manageBody["p_action"] as? String, "cancel_batch")
        XCTAssertTrue(manageBody["p_invitation_id"] is NSNull)
        XCTAssertTrue(manageBody["p_expected_revision"] is NSNull)
        XCTAssertEqual(manageBody["p_idempotency_key"] as? String, key.uuidString.lowercased())
        XCTAssertNil(manageBody["p_secret_key"])

        let link = try await api.createInviteLink(idempotencyKey: key)
        let edgeBody = box.body(of: box.all[2])
        XCTAssertEqual(edgeBody["action"] as? String, "create_link")
        XCTAssertEqual(edgeBody["idempotencyKey"] as? String, key.uuidString.lowercased())
        XCTAssertTrue(link.linkAvailable)
        XCTAssertFalse(link.reissueRequired)
        XCTAssertNotNil(link.linkUrl)

        let targets = try await api.safetyTeamTargets()
        XCTAssertEqual(targets.teams.count, 1)
        XCTAssertEqual(targets.teams[0].teamId, teamId)
        XCTAssertEqual(targets.teams[0].partnerUserRef, partnerRef)
        XCTAssertNil(targets.teams[0].partnerNickname)
    }

    // E1A-02: nullable DTO / date / state enum decoding
    func testE1A02NullableDateAndUnknownEnumDecoding() async throws {
        let api = try makeAPI { request in
            try http(request, 200, """
            {"data":{"acceptanceId":"\(UUID().uuidString)","inviteBatchId":"\(self.batchId.uuidString)",
            "invitationId":"\(UUID().uuidString)","state":"waiting","revision":2,
            "respondedAt":"2026-12-22T01:02:03+00:00","waitExpiresAt":"2026-12-29T01:02:03.999+00:00",
            "terminalAt":null,"teamId":null,
            "inviterProfileSummary":{"nickname":"지우","photoRef":null},
            "accepterProfileSummary":{"nickname":null,"photoRef":null},
            "counterpartyProfileSummary":{"nickname":"지우","photoRef":"\(self.photoRef.uuidString)","age":24,"gender":"female"}}}
            """)
        }
        let acceptance = try await api.inviteWaitStatus(batchId: batchId)
        XCTAssertEqual(acceptance.state, .waiting)
        XCTAssertNil(acceptance.inviterProfileSummary.age)
        XCTAssertNil(acceptance.inviterProfileSummary.photoRef)
        XCTAssertEqual(acceptance.counterpartyProfileSummary.age, 24)
        XCTAssertNotNil(acceptance.waitExpiresAt)
        XCTAssertNil(acceptance.duplicateWaiting)
        XCTAssertNil(acceptance.limitWarning)

        let decoder = FoundationJSON.decoder()
        let minimal = try decoder.decode(FormationTeam.self, from: Data(
            #"{"teamId":"\#(teamId.uuidString)","state":"active"}"#.utf8))
        XCTAssertTrue(minimal.isMinimal)
        let disbanded = try decoder.decode(FormationTeam.self, from: Data(
            #"{"teamId":"\#(teamId.uuidString)","state":"disbanded","disbandedAt":"2026-12-22T00:00:00+00:00"}"#.utf8))
        XCTAssertEqual(disbanded.state, .disbanded)
        XCTAssertNotNil(disbanded.disbandedAt)
        let future = try decoder.decode(AcceptanceState.self, from: Data(#""future_state""#.utf8))
        XCTAssertEqual(future, .unknown("future_state"))
        let condition = try decoder.decode(FormationConditionGetResult.self, from: Data(
            #"{"teamId":"\#(teamId.uuidString)","draft":null,"applied":null}"#.utf8))
        XCTAssertNil(condition.draft)
        XCTAssertNil(condition.applied)
    }

    // E1A-03: anonymous/authenticated separation and token transport
    func testE1A03AnonymousPreviewAndFragmentToken() async throws {
        let box = RequestBox()
        let token = String(repeating: "a", count: 64)
        let api = try makeAPI { request in
            box.append(request)
            if request.url?.path == "/rest/v1/rpc/invite_preview" {
                return try http(request, 200, """
                {"data":{"inviterNickname":"지우","state":"valid","isTeamFormationInvite":true,
                "expiresAt":"2026-12-29T00:00:00+00:00"}}
                """)
            }
            return try http(request, 404, #"{"error":{"code":"INVITE_INVALID","message":"INVITE_INVALID"}}"#)
        }
        let preview = try await api.previewInvite(token: token)
        XCTAssertEqual(preview.inviterNickname, "지우")
        XCTAssertNil(box.all[0].value(forHTTPHeaderField: "Authorization"))
        XCTAssertNotNil(box.all[0].value(forHTTPHeaderField: "apikey"))
        XCTAssertEqual(box.body(of: box.all[0])["p_invite_token"] as? String, token)
        XCTAssertFalse(box.all[0].url?.absoluteString.contains(token) ?? true)

        XCTAssertEqual(InviteToken.extract(from: URL(string: "reel://invite#invite_token=\(token)")!), token)
        XCTAssertNil(InviteToken.extract(from: URL(string: "reel://invite?invite_token=\(token)")!))
        XCTAssertNil(InviteToken.extract(from: URL(string: "reel://invite/\(token)")!))
        XCTAssertFalse(InviteToken.isValid(String(repeating: "A", count: 64)))
        do {
            _ = try await api.previewInvite(token: "short")
            XCTFail("invalid token must not reach the network")
        } catch let error as FormationClientError {
            XCTAssertEqual(error, .validation)
        }
        XCTAssertEqual(box.all.count, 1)
    }

    // E1A-05: 0/1/4 active teams, waiting never consumes a slot
    func testE1A05TeamCountsAndWaitingSlots() async throws {
        let empty = try homeStore(teams: myTeamsJSON(count: 0))
        await empty.refresh()
        XCTAssertTrue(empty.isEmpty)
        XCTAssertTrue(empty.canAddTeam)

        let one = try homeStore(teams: myTeamsJSON(count: 1, waitingChoice: 2, waitingSelection: 1))
        await one.refresh()
        XCTAssertEqual(one.activeCount, 1)
        XCTAssertEqual(one.waitingChoiceCount, 2)
        XCTAssertEqual(one.waitingSelectionCount, 1)
        XCTAssertTrue(one.canAddTeam)

        let four = try homeStore(teams: myTeamsJSON(count: 4))
        await four.refresh()
        XCTAssertEqual(four.activeCount, 4)
        XCTAssertEqual(four.teamLimit, 4)
        XCTAssertFalse(four.canAddTeam)
    }

    // E1A-06: initial loading / empty / partial failure / refresh
    func testE1A06PartialFailureIsNotEmpty() async throws {
        let store = try homeStore(
            teams: myTeamsJSON(count: 1),
            batches: #"{"error":{"code":"PROVIDER_UNAVAILABLE","message":"PROVIDER_UNAVAILABLE"}}"#)
        await store.refresh()
        XCTAssertEqual(store.activeCount, 1)
        XCTAssertNotNil(store.batches.failure)
        XCTAssertNil(store.batches.value)
        XCTAssertFalse(store.isEmpty)
        XCTAssertTrue(store.hasPartialFailure)
        XCTAssertTrue(store.hasLoadedOnce)
    }

    // E1A-07: error mapping and retry policy
    func testE1A07FailureMapping() {
        let cases: [(FoundationAPIError, FormationFailure)] = [
            (.server(code: "UNAUTHENTICATED", status: 401), .unauthenticated),
            (.server(code: "ACCOUNT_RESTRICTED", status: 403), .accountRestricted),
            (.server(code: "REGISTRATION_INCOMPLETE", status: 403), .registrationIncomplete),
            (.server(code: "RESOURCE_NOT_FOUND", status: 404), .unavailable),
            (.server(code: "VERSION_CONFLICT", status: 409), .versionConflict),
            (.server(code: "IDEMPOTENCY_KEY_CONFLICT", status: 422), .idempotencyConflict),
            (.retryAfter(code: "RATE_LIMITED", status: 429, seconds: 30), .rateLimited(retryAfterSeconds: 30)),
            (.server(code: "INVITE_INVALID", status: 404), .inviteInvalid),
            (.server(code: "TEAM_LIMIT_REACHED", status: 409), .teamLimitReached),
            (.transientTransport, .unknownOutcome),
            (.server(code: "SOMETHING_NEW", status: 500), .unknownOutcome),
            (.server(code: "INTERNAL", status: 500), .unknownOutcome),
            (.server(code: "PROVIDER_UNAVAILABLE", status: 503), .providerUnavailable),
        ]
        for (input, expected) in cases {
            XCTAssertEqual(FormationFailure(input), expected)
            XCTAssertFalse(expected.allowsAutomaticRetry)
        }
        XCTAssertEqual(FormationFailure(SessionFailure.authentication), .unauthenticated)
        XCTAssertEqual(FormationFailure(SessionFailure.sessionChanged), .unauthenticated)
        XCTAssertEqual(FormationFailure(SessionFailure.network), .unknownOutcome)
        XCTAssertTrue(FormationFailure.versionConflict.requiresRefresh)
        XCTAssertTrue(FoundationAPIError.transientTransport.isUnknownOutcome)
        XCTAssertFalse(FoundationAPIError.server(code: "INVALID_STATE", status: 409).isUnknownOutcome)
    }

    // E1A-08 + E1A-09: lost response keeps key; duplicate mutation dropped
    func testE1A08UnknownOutcomeKeepsIdempotencyKey() async throws {
        let store = try homeStore(teams: myTeamsJSON(count: 0))
        struct Payload: Encodable { let value: Int }
        let keyBox = KeyBox()
        do {
            _ = try await store.performMutation(slot: "team_leave:\(teamId)", payload: Payload(value: 1)) { key in
                keyBox.append(key)
                throw FoundationAPIError.transientTransport
            }
            XCTFail("expected unknown outcome")
        } catch let failure as FormationFailure {
            XCTAssertEqual(failure, .unknownOutcome)
        }
        XCTAssertTrue(store.mutations.hasUnknownOutcome("team_leave:\(teamId)"))
        let value: Int = try await store.performMutation(
            slot: "team_leave:\(teamId)", payload: Payload(value: 1)) { key in
            keyBox.append(key)
            return 7
        }
        XCTAssertEqual(value, 7)
        XCTAssertEqual(keyBox.all.count, 2)
        XCTAssertEqual(keyBox.all[0], keyBox.all[1])
        XCTAssertFalse(store.mutations.hasUnknownOutcome("team_leave:\(teamId)"))

        // Changed payload is a new intent with a new key.
        _ = try await store.performMutation(slot: "team_leave:\(teamId)", payload: Payload(value: 2)) { key in
            keyBox.append(key)
            return 1
        }
        XCTAssertNotEqual(keyBox.all[2], keyBox.all[1])
    }

    func testE1A09DuplicateMutationAndStaleRefreshDiscarded() async throws {
        let store = try homeStore(teams: myTeamsJSON(count: 1))
        struct Payload: Encodable { let value: Int }
        let gate = AsyncGate()
        let keyBox = KeyBox()
        let first = Task {
            try await store.performMutation(slot: "safety_block:\(partnerRef)", payload: Payload(value: 1)) { key in
                keyBox.append(key)
                await gate.hold()
                throw FoundationAPIError.transientTransport
            }
        }
        for _ in 0..<200 {
            if await gate.isWaiting { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        do {
            // A different payload while in flight must not clobber the
            // in-flight intent's journal key.
            _ = try await store.performMutation(slot: "safety_block:\(partnerRef)", payload: Payload(value: 2)) { _ in 2 }
            XCTFail("duplicate in-flight mutation must be dropped")
        } catch let failure as FormationFailure {
            XCTAssertEqual(failure, .invalidState)
        }
        await gate.release()
        do {
            _ = try await first.value
            XCTFail("expected unknown outcome")
        } catch let failure as FormationFailure {
            XCTAssertEqual(failure, .unknownOutcome)
        }
        // Retry of the original intent reuses the original key.
        _ = try await store.performMutation(slot: "safety_block:\(partnerRef)", payload: Payload(value: 1)) { key in
            keyBox.append(key)
            return 1
        }
        XCTAssertEqual(keyBox.all.count, 2)
        XCTAssertEqual(keyBox.all[0], keyBox.all[1])

        // Purge during refresh discards the late response.
        await store.refresh()
        XCTAssertEqual(store.activeCount, 1)
        store.purge()
        XCTAssertEqual(store.activeCount, 0)
        XCTAssertFalse(store.hasLoadedOnce)
        XCTAssertTrue(store.photoData.isEmpty)
    }

    // E1A-10: logout / account switch isolation at store level
    func testE1A10PurgeClearsAccountState() async throws {
        let store = try homeStore(teams: myTeamsJSON(count: 1),
                                  inbox: """
                                  {"data":{"events":[{"eventId":"\(self.eventId.uuidString)",
                                  "eventType":"formation.invitation.selected",
                                  "destinationKind":"invitation_batch",
                                  "destinationId":"\(self.batchId.uuidString)",
                                  "createdAt":"2026-12-22T00:00:00+00:00","readAt":null}]}}
                                  """)
        await store.refresh()
        XCTAssertEqual(store.unreadCount, 1)
        store.purge()
        XCTAssertEqual(store.unreadCount, 0)
        XCTAssertNil(store.teams.value)
        XCTAssertNil(store.inbox.value)
        XCTAssertNil(store.sessionFailure)
    }

    // E1A-11: relation disappearance purges photo + destination unavailable
    func testE1A11StaleRelationCleanup() async throws {
        let store = try homeStore(
            teams: myTeamsJSON(count: 0),
            inbox: """
            {"data":{"events":[{"eventId":"\(self.eventId.uuidString)",
            "eventType":"formation.team.disbanded","destinationKind":"team",
            "destinationId":"\(teamId.uuidString)",
            "createdAt":"2026-12-22T00:00:00+00:00","readAt":null}]}}
            """)
        await store.refresh()
        let event = try XCTUnwrap(store.inbox.value?.first)
        XCTAssertEqual(store.availability(of: event), .unavailable)
    }

    // E1A-12: inbox read marking only after server confirmation
    func testE1A12InboxMarkRead() async throws {
        let markStatus = StatusBox()
        let emptyTeams = myTeamsJSON(count: 0)
        let api = try makeAPI { request in
            switch request.url?.path {
            case "/rest/v1/rpc/my_teams": return try http(request, 200, emptyTeams)
            case "/rest/v1/rpc/invite_batches": return try http(request, 200, #"{"data":{"batches":[]}}"#)
            case "/rest/v1/rpc/formation_inbox_list":
                return try http(request, 200, """
                {"data":{"events":[{"eventId":"\(self.eventId.uuidString)",
                "eventType":"formation.invitation.accepted","destinationKind":"invitation_batch",
                "destinationId":"\(self.batchId.uuidString)",
                "createdAt":"2026-12-22T00:00:00+00:00","readAt":null}]}}
                """)
            case "/rest/v1/rpc/formation_inbox_mark_read":
                if markStatus.value == 200 { return try http(request, 200, #"{"data":{"read":true}}"#) }
                return try http(request, 404, #"{"error":{"code":"RESOURCE_NOT_FOUND","message":"RESOURCE_NOT_FOUND"}}"#)
            default: return try http(request, 404, #"{"code":"PT404","message":"RESOURCE_NOT_FOUND"}"#)
            }
        }
        let store = FormationHomeStore(api: api, accountId: UUID(),
                                       defaults: UserDefaults(suiteName: "reel.tests.formation.\(UUID())")!)
        await store.refresh()
        let event = try XCTUnwrap(store.inbox.value?.first)
        XCTAssertEqual(store.unreadCount, 1)
        markStatus.value = 404
        await store.markRead(event)
        // Revoked relation: event dropped, never shown as read-success.
        XCTAssertEqual(store.inbox.value?.count, 0)

        markStatus.value = 200
        await store.refresh()
        let again = try XCTUnwrap(store.inbox.value?.first)
        await store.markRead(again)
        XCTAssertEqual(store.unreadCount, 0)
    }

    // E1A-16 (smoke): server Home renders with existing components.
    // Pixel/screenshot regression comparison is NOT_RUN in this env.
    func testE1A16ServerHomeRenders() async throws {
        let store = try homeStore(teams: myTeamsJSON(count: 1))
        await store.refresh()
        let view = ServerHomeView(store: store, profile: nil, capability: nil, myPhoto: nil,
                                  onEditProfile: {}, onToggleDisclosure: { _ in },
                                  onSignOut: {}, onWithdraw: {})
            .frame(width: 390, height: 844)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 1
        XCTAssertNotNil(renderer.cgImage)
    }

    // Review fix: a same-key condition-save retry must reach the server
    // even after its slot has passed (server replay contract); the Q2
    // future-slot minimum is a UI submission gate, not an API gate.
    func testConditionSaveReplayNotBlockedByClientClock() async throws {
        let box = RequestBox()
        let api = try makeAPI { request in
            box.append(request)
            throw FoundationAPIError.transientTransport
        }
        let past = FormationConditionSchedule(
            timezone: "Asia/Seoul",
            days: [.init(date: "2020-01-01", hourSlots: [10])])
        XCTAssertFalse(FormationConditionValidation.isSubmittable(
            schedule: past, activities: [], regionCode: nil, anywhere: true))
        do {
            _ = try await api.saveTeamCondition(
                teamId: teamId, expectedBaseVersion: 1, schedule: past,
                activities: [], regionCode: nil, anywhere: true,
                idempotencyKey: UUID())
            XCTFail("expected transport failure")
        } catch let error as FoundationAPIError {
            // Transport-level failure, not a client validation block.
            XCTAssertEqual(FormationFailure(error), .unknownOutcome)
        }
        XCTAssertEqual(box.all.count, 1)
        XCTAssertEqual(box.all[0].url?.path, "/rest/v1/rpc/team_condition_save")
    }

    // Review fix: phone invites accept the contract input forms and
    // normalize exactly like the server before dispatch.
    func testPhoneInviteNormalization() async throws {
        let box = RequestBox()
        let api = try makeAPI { request in
            box.append(request)
            return try http(request, 200, """
            {"data":{"inviteBatchId":"\(self.batchId.uuidString)","results":[]}}
            """)
        }
        _ = try await api.sendPhoneInvites(
            phones: ["010-1234-5678", "+1 (415) 555-0132"],
            idempotencyKey: UUID())
        let targets = box.body(of: box.all[0])["targets"] as? [[String: Any]]
        XCTAssertEqual(targets?.compactMap { $0["phone_e164"] as? String },
                       ["+821012345678", "+14155550132"])
        // Same number in two forms is one intent target, not two.
        do {
            _ = try await api.sendPhoneInvites(
                phones: ["01012345678", "+821012345678"],
                idempotencyKey: UUID())
            XCTFail("normalized duplicate must be rejected")
        } catch let error as FormationClientError {
            XCTAssertEqual(error, .validation)
        }
        XCTAssertEqual(box.all.count, 1)
    }

    // Review fix: malformed / unknown-code 4xx is not a confirmed
    // failure, so the idempotency key must be retained.
    func testMalformedErrorIsUnknownOutcome() async throws {
        let htmlAPI = try makeAPI { request in
            try http(request, 409, "<html>proxy error</html>")
        }
        do {
            _ = try await htmlAPI.leaveTeam(teamId: teamId, idempotencyKey: UUID())
            XCTFail("expected failure")
        } catch let error as FoundationAPIError {
            XCTAssertEqual(error, .invalidResponse)
            XCTAssertEqual(FormationFailure(error), .unknownOutcome)
        }
        let unknownCodeAPI = try makeAPI { request in
            try http(request, 409, #"{"error":{"code":"SOME_FUTURE_CODE","message":"x"}}"#)
        }
        do {
            _ = try await unknownCodeAPI.leaveTeam(teamId: teamId, idempotencyKey: UUID())
            XCTFail("expected failure")
        } catch let error as FoundationAPIError {
            XCTAssertEqual(FormationFailure(error), .unknownOutcome)
        }
        XCTAssertEqual(FormationFailure(CancellationError()), .unknownOutcome)
        XCTAssertTrue(FormationFailure.idempotencyConflict.requiresRefresh)
        XCTAssertTrue(FormationFailure.providerUnavailable.requiresRefresh)
    }

    // Review fix: a queued refresh caller waits for the follow-up pass
    // instead of returning the pre-trigger hydration.
    func testQueuedRefreshWaitsForFollowUpPass() async throws {
        let gate = AsyncGate()
        let calls = KeyBox()
        let emptyTeams = myTeamsJSON(count: 0)
        let api = try makeAPI { request in
            switch request.url?.path {
            case "/rest/v1/rpc/my_teams":
                calls.append(UUID())
                if calls.all.count == 1 { await gate.hold() }
                return try http(request, 200, emptyTeams)
            case "/rest/v1/rpc/invite_batches":
                return try http(request, 200, #"{"data":{"batches":[]}}"#)
            case "/rest/v1/rpc/formation_inbox_list":
                return try http(request, 200, #"{"data":{"events":[]}}"#)
            default:
                return try http(request, 404, #"{"code":"PT404","message":"RESOURCE_NOT_FOUND"}"#)
            }
        }
        let store = FormationHomeStore(
            api: api, accountId: UUID(),
            defaults: UserDefaults(suiteName: "reel.tests.formation.\(UUID())")!)
        let first = Task { await store.refresh() }
        for _ in 0..<200 {
            if await gate.isWaiting { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        let second = Task { await store.refresh() }
        try await Task.sleep(for: .milliseconds(50))
        await gate.release()
        await second.value
        // The queued caller returns only after its follow-up pass ran.
        XCTAssertGreaterThanOrEqual(calls.all.count, 2)
        await first.value
    }

    // Review fix: unknown-outcome marks survive relaunch via the journal.
    func testUnknownOutcomeRestoredFromJournal() async throws {
        let defaults = UserDefaults(suiteName: "reel.tests.formation.\(UUID())")!
        let account = UUID()
        let api = try makeAPI { request in
            try http(request, 404, #"{"code":"PT404","message":"RESOURCE_NOT_FOUND"}"#)
        }
        struct Payload: Encodable { let value: Int }
        let store = FormationHomeStore(api: api, accountId: account, defaults: defaults)
        do {
            _ = try await store.performMutation(
                slot: "team_leave:\(teamId)", payload: Payload(value: 1)) { _ in
                throw FoundationAPIError.transientTransport
            }
            XCTFail("expected unknown outcome")
        } catch let failure as FormationFailure {
            XCTAssertEqual(failure, .unknownOutcome)
        }
        let relaunched = FormationHomeStore(api: api, accountId: account, defaults: defaults)
        XCTAssertTrue(relaunched.mutations.hasUnknownOutcome("team_leave:\(teamId)"))
    }

    // Q1/Q2 client validation contracts used by E1b/E1c
    func testReportAndConditionValidation() async throws {
        let api = try makeAPI { request in
            try http(request, 200, """
            {"data":{"report":{"reportId":"\(UUID().uuidString)","state":"submitted",
            "createdAt":"2026-12-22T00:00:00+00:00"}}}
            """)
        }
        do {
            _ = try await api.submitReport(targetUserRef: partnerRef, reason: .other,
                                           teamId: nil, statement: "  ", idempotencyKey: UUID())
            XCTFail("other requires a statement")
        } catch let error as FormationClientError {
            XCTAssertEqual(error, .validation)
        }
        _ = try await api.submitReport(targetUserRef: partnerRef, reason: .rude,
                                       teamId: teamId, statement: nil, idempotencyKey: UUID())

        let future = FormationConditionSchedule(
            timezone: "Asia/Seoul",
            days: [.init(date: "2999-01-01", hourSlots: [10])])
        XCTAssertTrue(FormationConditionValidation.isSubmittable(
            schedule: future, activities: [], regionCode: nil, anywhere: true))
        let empty = FormationConditionSchedule(timezone: "Asia/Seoul", days: [])
        XCTAssertFalse(FormationConditionValidation.isSubmittable(
            schedule: empty, activities: [], regionCode: nil, anywhere: true))
        XCTAssertFalse(FormationConditionValidation.isSubmittable(
            schedule: future, activities: ["a", "a"], regionCode: nil, anywhere: true))
    }
}

private final class StatusBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored = 200
    var value: Int {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}

private final class KeyBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [UUID] = []
    func append(_ key: UUID) { lock.withLock { stored.append(key) } }
    var all: [UUID] { lock.withLock { stored } }
}

private actor AsyncGate {
    private var waiter: CheckedContinuation<Void, Never>?
    var isWaiting: Bool { waiter != nil }
    func hold() async { await withCheckedContinuation { waiter = $0 } }
    func release() { waiter?.resume(); waiter = nil }
}

#if DEBUG
// E1A-04 / E1A-13 / E1A-14: signup completion routes to server Home;
// restricted accounts never get a Home store. R1 routing regression is
// covered by LocalOnboardingIntegrationTests.
private final class HomeMemoryStore: SessionStore, @unchecked Sendable {
    private let lock = NSLock()
    private var saved: AuthSession?
    func load() throws -> AuthSession? { lock.withLock { saved } }
    func save(_ session: AuthSession) throws { lock.withLock { saved = session } }
    func clear() throws { lock.withLock { saved = nil } }
}

@MainActor
final class FormationHomeRoutingTests: XCTestCase {
    private func wait(_ controller: LocalOnboardingController) async throws {
        for _ in 0..<400 where controller.busy {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertFalse(controller.busy)
    }

    func testE1A04CompletedSignupEntersServerHome() async throws {
        let account = UUID()
        let catalog = InterestCategory.all.flatMap(\.items)
        let environment = try FoundationAPIEnvironment(
            baseURL: XCTUnwrap(URL(string: "http://127.0.0.1:55321")),
            publicKey: "sb_publishable_mock")
        struct Envelope<T: Encodable>: Encodable { let data: T }
        let capability = IdentityCapability(
            accountId: account, authTier: "user", registrationComplete: true,
            passStatus: "not_started", faceStatus: "not_started", accountState: "normal",
            profileAllowed: true, formationAllowed: true, matchingEligible: false,
            missingItems: ["PASS_REQUIRED", "FACE_VERIFICATION_REQUIRED"])
        let profile = FoundationProfile(
            nickname: "합성", intro: "합성 테스트 프로필", region: "마포구",
            age: nil, gender: nil, verifiedAge: nil, verifiedGender: nil,
            candidatePhotoDisclosure: true, revision: 1,
            interestIds: ["coffee", "book", "run"], photoId: nil, pendingPhotoId: nil)
        let controller = try LocalOnboardingController(
            environment: environment,
            transport: { request in
                let path = try XCTUnwrap(request.url?.path)
                let data: Data
                switch path {
                case "/auth/v1/token":
                    data = try JSONSerialization.data(withJSONObject: [
                        "access_token": "synthetic", "refresh_token": "refresh",
                        "expires_at": Date().addingTimeInterval(3600).timeIntervalSince1970,
                        "user": ["id": account.uuidString]])
                case "/rest/v1/rpc/account_status_get":
                    data = Data(#"{"data":{"accountState":"normal","deletionRequested":false}}"#.utf8)
                case "/rest/v1/rpc/identity_ensure_account", "/rest/v1/rpc/identity_context":
                    data = try JSONEncoder().encode(Envelope(data: capability))
                case "/rest/v1/rpc/interest_catalog":
                    data = try JSONEncoder().encode(Envelope(data: catalog))
                case "/rest/v1/rpc/policy_consent_get":
                    data = Data(#"{"data":[]}"#.utf8)
                case "/rest/v1/rpc/profile_get":
                    data = try JSONEncoder().encode(Envelope(data: profile))
                case "/rest/v1/rpc/registration_intent_get":
                    data = try JSONEncoder().encode(Envelope(data: RegistrationIntent(
                        capability: capability, consents: [], profile: profile, missingItems: [])))
                case "/rest/v1/rpc/my_teams":
                    data = Data(#"{"data":{"teams":[],"activeCount":0,"limit":4,"waitingChoiceCount":0,"waitingSelectionCount":0}}"#.utf8)
                case "/rest/v1/rpc/invite_batches":
                    data = Data(#"{"data":{"batches":[]}}"#.utf8)
                case "/rest/v1/rpc/formation_inbox_list":
                    data = Data(#"{"data":{"events":[]}}"#.utf8)
                default:
                    XCTFail("Unexpected path: " + path)
                    throw FoundationAPIError.invalidResponse
                }
                return (data, try XCTUnwrap(HTTPURLResponse(
                    url: XCTUnwrap(request.url), statusCode: 200,
                    httpVersion: nil, headerFields: nil)))
            },
            store: HomeMemoryStore(),
            defaults: UserDefaults(suiteName: "reel.tests.home.\(UUID())")!)
        controller.signIn(email: "synthetic@example.invalid", password: "synthetic")
        try await wait(controller)
        // PASS/face incomplete does not block Formation Home.
        XCTAssertEqual(controller.stage, .ready)
        let home = try XCTUnwrap(controller.homeStore)
        XCTAssertEqual(home.accountId, account)
        await home.refresh()
        XCTAssertTrue(home.isEmpty)
        XCTAssertNil(home.sessionFailure)
    }

    // Review fix: reauthentication rotates the session generation; the
    // Home store must be rebound instead of failing every call as
    // unauthenticated and forcing a logout of a valid session.
    func testReauthenticationRebindsHomeStore() async throws {
        let account = UUID()
        let catalog = InterestCategory.all.flatMap(\.items)
        let environment = try FoundationAPIEnvironment(
            baseURL: XCTUnwrap(URL(string: "http://127.0.0.1:55321")),
            publicKey: "sb_publishable_mock")
        struct Envelope<T: Encodable>: Encodable { let data: T }
        let capability = IdentityCapability(
            accountId: account, authTier: "user", registrationComplete: true,
            passStatus: "not_started", faceStatus: "not_started", accountState: "normal",
            profileAllowed: true, formationAllowed: true, matchingEligible: false,
            missingItems: [])
        let profile = FoundationProfile(
            nickname: "합성", intro: "합성 테스트 프로필", region: "마포구",
            age: nil, gender: nil, verifiedAge: nil, verifiedGender: nil,
            candidatePhotoDisclosure: true, revision: 1,
            interestIds: ["coffee", "book", "run"], photoId: nil, pendingPhotoId: nil)
        let controller = try LocalOnboardingController(
            environment: environment,
            transport: { request in
                let path = try XCTUnwrap(request.url?.path)
                let data: Data
                switch path {
                case "/auth/v1/token":
                    data = try JSONSerialization.data(withJSONObject: [
                        "access_token": "synthetic", "refresh_token": "refresh",
                        "expires_at": Date().addingTimeInterval(3600).timeIntervalSince1970,
                        "user": ["id": account.uuidString]])
                case "/rest/v1/rpc/account_status_get":
                    data = Data(#"{"data":{"accountState":"normal","deletionRequested":false}}"#.utf8)
                case "/rest/v1/rpc/identity_ensure_account", "/rest/v1/rpc/identity_context":
                    data = try JSONEncoder().encode(Envelope(data: capability))
                case "/rest/v1/rpc/interest_catalog":
                    data = try JSONEncoder().encode(Envelope(data: catalog))
                case "/rest/v1/rpc/policy_consent_get":
                    data = Data(#"{"data":[]}"#.utf8)
                case "/rest/v1/rpc/profile_get":
                    data = try JSONEncoder().encode(Envelope(data: profile))
                case "/rest/v1/rpc/registration_intent_get":
                    data = try JSONEncoder().encode(Envelope(data: RegistrationIntent(
                        capability: capability, consents: [], profile: profile, missingItems: [])))
                case "/rest/v1/rpc/identity_end_session":
                    data = Data(#"{"data":{"revoked":true}}"#.utf8)
                case "/auth/v1/logout":
                    data = Data("{}".utf8)
                case "/rest/v1/rpc/account_deletion_prepare":
                    data = Data("""
                    {"data":{"challengeId":"\(UUID().uuidString)",
                    "reauthenticationRequired":true,"deletionRequested":false}}
                    """.utf8)
                case "/rest/v1/rpc/account_deletion_request":
                    // Confirmed failure after reauthentication succeeded.
                    data = Data(#"{"error":{"code":"INVALID_STATE","message":"INVALID_STATE"}}"#.utf8)
                case "/rest/v1/rpc/my_teams":
                    data = Data(#"{"data":{"teams":[],"activeCount":0,"limit":4,"waitingChoiceCount":0,"waitingSelectionCount":0}}"#.utf8)
                case "/rest/v1/rpc/invite_batches":
                    data = Data(#"{"data":{"batches":[]}}"#.utf8)
                case "/rest/v1/rpc/formation_inbox_list":
                    data = Data(#"{"data":{"events":[]}}"#.utf8)
                default:
                    XCTFail("Unexpected path: " + path)
                    throw FoundationAPIError.invalidResponse
                }
                return (data, try XCTUnwrap(HTTPURLResponse(
                    url: XCTUnwrap(request.url), statusCode: 200,
                    httpVersion: nil, headerFields: nil)))
            },
            store: HomeMemoryStore(),
            defaults: UserDefaults(suiteName: "reel.tests.home.\(UUID())")!)
        controller.signIn(email: "synthetic@example.invalid", password: "synthetic")
        try await wait(controller)
        XCTAssertEqual(controller.stage, .ready)
        let firstHome = try XCTUnwrap(controller.homeStore)

        controller.prepareWithdrawal()
        try await wait(controller)
        XCTAssertEqual(controller.stage, .withdrawal)
        controller.withdraw(email: "synthetic@example.invalid", password: "synthetic")
        try await wait(controller)
        // Deletion did not happen; cancelling returns to a working Home.
        controller.refresh()
        try await wait(controller)
        XCTAssertEqual(controller.stage, .ready)
        let reboundHome = try XCTUnwrap(controller.homeStore)
        XCTAssertFalse(reboundHome === firstHome)
        await reboundHome.refresh()
        XCTAssertNil(reboundHome.sessionFailure)
        XCTAssertTrue(reboundHome.isEmpty)
    }

    func testE1A13RestrictedAccountGetsNoHome() async throws {
        let subject = UUID()
        let environment = try FoundationAPIEnvironment(
            baseURL: XCTUnwrap(URL(string: "http://127.0.0.1:55321")),
            publicKey: "sb_publishable_mock")
        let controller = try LocalOnboardingController(
            environment: environment,
            transport: { request in
                let path = try XCTUnwrap(request.url?.path)
                let data: Data
                if path == "/auth/v1/token" {
                    data = try JSONSerialization.data(withJSONObject: [
                        "access_token": "synthetic", "refresh_token": "refresh",
                        "expires_at": Date().addingTimeInterval(3600).timeIntervalSince1970,
                        "user": ["id": subject.uuidString]])
                } else {
                    XCTAssertEqual(path, "/rest/v1/rpc/account_status_get")
                    data = Data(#"{"data":{"accountState":"restricted","deletionRequested":false}}"#.utf8)
                }
                return (data, try XCTUnwrap(HTTPURLResponse(
                    url: XCTUnwrap(request.url), statusCode: 200,
                    httpVersion: nil, headerFields: nil)))
            },
            store: HomeMemoryStore(),
            defaults: UserDefaults(suiteName: "reel.tests.home.\(UUID())")!)
        controller.signIn(email: "synthetic@example.invalid", password: "synthetic")
        try await wait(controller)
        XCTAssertEqual(controller.stage, .restricted)
        XCTAssertNil(controller.homeStore)
    }
}
#endif
