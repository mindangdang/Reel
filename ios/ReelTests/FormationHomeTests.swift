import Foundation
import Security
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

    func testResendCooldownReleasesOnlyFreshInvitationAction() {
        let cooldown = FormationFailure(FoundationAPIError.retryAfter(
            code: "INVITE_RESEND_TOO_SOON", status: 429, seconds: 179))
        XCTAssertEqual(cooldown.userMessage, "179초 후 다시 시도해주세요")
        XCTAssertTrue(cooldown.requiresRefresh)
        XCTAssertFalse(cooldown.allowsAutomaticRetry)
        XCTAssertTrue(cooldown.finishesJournalIntent(isRetryOfUnfinishedIntent: false))
        XCTAssertFalse(cooldown.finishesJournalIntent(isRetryOfUnfinishedIntent: true))

        let noDelay = FormationFailure(FoundationAPIError.server(
            code: "INVITE_RESEND_TOO_SOON", status: 429))
        XCTAssertEqual(noDelay.userMessage, "잠시 후 다시 시도해주세요")
        XCTAssertTrue(noDelay.finishesJournalIntent(isRetryOfUnfinishedIntent: false))
        XCTAssertFalse(noDelay.finishesJournalIntent(isRetryOfUnfinishedIntent: true))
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

    func testInboxReportRoutesAndRestrictedDestinations() throws {
        let normal = try homeStore(teams: myTeamsJSON(count: 0))
        let photo = UIImage()
        let regularInbox = ServerInboxView(store: normal, myPhoto: photo)
        XCTAssertTrue(regularInbox.myPhoto === photo)
        XCTAssertNil(regularInbox.restrictedSafety)
        XCTAssertTrue(regularInbox.canNavigate(to: .report))
        XCTAssertTrue(regularInbox.canNavigate(to: .plan))
        XCTAssertFalse(regularInbox.canNavigate(to: .unknown("future")))

        let home = FormationHomeStore(api: normal.api, accountId: normal.accountId,
                                      defaults: normal.defaults, access: .restrictedExisting)
        let safety = RestrictedSafetyStore(api: home.api, accountId: home.accountId,
                                           defaults: home.defaults)
        var actions: [String] = []
        let inbox = ServerInboxView(store: home, safetyStore: safety,
                                    onWithdraw: { actions.append("withdraw") },
                                    onSignOut: { actions.append("signOut") })
        for kind: InboxKind in [.application, .consent, .reservation, .meeting,
                                .question, .venue, .payment, .settlement, .reunion, .report] {
            XCTAssertTrue(inbox.canNavigate(to: kind), "\(kind)")
        }
        for kind: InboxKind in [.team, .invitation, .invitationBatch, .plan,
                                .interest, .after, .group, .unknown("future")] {
            XCTAssertFalse(inbox.canNavigate(to: kind), "\(kind)")
        }
        let report = try XCTUnwrap(inbox.restrictedSafety)
        XCTAssertTrue(report.store === safety)
        XCTAssertEqual(report.accountState, "restricted")
        report.onWithdraw()
        report.onSignOut()
        XCTAssertEqual(actions, ["withdraw", "signOut"])
    }

    func testRestrictedInboxAndConfirmedApplicationFallback() async throws {
        let requests = RequestBox()
        let applicationId = UUID()
        let api = try makeAPI { request in
            requests.append(request)
            switch request.url?.lastPathComponent {
            case "formation_inbox_list":
                return try http(request, 200, """
                {"data":{"events":[{"eventId":"\(self.eventId)",
                "eventType":"meeting.confirmed","destinationKind":"meeting",
                "destinationId":"\(applicationId)",
                "createdAt":"2026-12-22T00:00:00+00:00","readAt":null}]}}
                """)
            case "application_list_mine":
                guard requests.body(of: request)["p_direction"] as? String == "incoming" else {
                    return try http(request, 200, #"{"data":{"applications":[]}}"#)
                }
                return try http(request, 200, """
                {"data":{"applications":[{"applicationId":"\(applicationId)",
                "direction":"incoming","status":"confirmed","projectionStatus":"confirmed",
                "myPlanId":"\(UUID())","opponentPlanId":"\(UUID())",
                "terms":{"meetingStartsAt":"2026-12-27T18:00:00+09:00",
                "meetingEndsAt":"2026-12-27T21:00:00+09:00","regionCode":"마포구",
                "activityCodes":["coffee"],"termsDigest":"digest"},
                "myTeamConsent":[],"opponentMembers":[],"opponentConsent":"complete",
                "reservation":{"state":"confirmed"},"revision":9,
                "createdAt":"2026-12-25T18:00:00+09:00"}]}}
                """)
            default:
                XCTFail("Unexpected restricted RPC: \(request.url?.lastPathComponent ?? "")")
                return try http(request, 404, #"{"code":"PT404","message":"RESOURCE_NOT_FOUND"}"#)
            }
        }
        let home = FormationHomeStore(api: api, accountId: UUID(),
                                      defaults: UserDefaults(suiteName: "reel.tests.\(UUID())")!,
                                      access: .restrictedExisting)
        await home.refresh()
        let event = try XCTUnwrap(home.inbox.value?.first)
        XCTAssertEqual(event.destinationKind, .meeting)
        XCTAssertEqual(event.destinationId, applicationId)
        XCTAssertNil(home.teams.value)
        XCTAssertNil(home.batches.value)

        await home.planFlow.refreshMyApplications()
        let applications = try XCTUnwrap(home.planFlow.myApplications.value)
        XCTAssertEqual(applications.map(\.id), [applicationId])
        XCTAssertEqual(applications.first?.status, .confirmed)
        XCTAssertTrue(applications.first?.status.opensMeetingDetail == true)
        XCTAssertEqual(requests.all.compactMap { $0.url?.lastPathComponent },
                       ["formation_inbox_list", "application_list_mine", "application_list_mine"])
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


    // Owner Decision B: unknown outcome -> logout purge -> same-account
    // re-login recovers the intent; nothing re-executes automatically,
    // and a server commit whose response was lost is not duplicated.
    func testJournalSurvivesPurgeAndSameAccountRetry() async throws {
        let defaults = UserDefaults(suiteName: "reel.tests.formation.\(UUID())")!
        let account = UUID()
        defer { MutationJournal(defaults: defaults, account: account).eraseForAccountDeletion() }
        let api = try makeAPI { request in
            try http(request, 404, #"{"code":"PT404","message":"RESOURCE_NOT_FOUND"}"#)
        }
        struct Payload: Encodable { let value: Int }
        let receipts = ReceiptBox()
        let store = FormationHomeStore(api: api, accountId: account, defaults: defaults)
        do {
            _ = try await store.performMutation(
                slot: "team_leave:\(teamId)", payload: Payload(value: 1)) { key in
                // Server commits, then the response is lost.
                _ = receipts.apply(key)
                throw FoundationAPIError.transientTransport
            }
            XCTFail("expected unknown outcome")
        } catch let failure as FormationFailure {
            XCTAssertEqual(failure, .unknownOutcome)
        }
        XCTAssertEqual(receipts.effectCount, 1)

        // Logout: screen state is purged, the journal is preserved.
        store.purge()
        XCTAssertNil(store.teams.value)
        XCTAssertTrue(store.photoData.isEmpty)
        XCTAssertEqual(MutationJournal(defaults: defaults, account: account).pendingSlots(),
                       ["team_leave:\(teamId)"])

        // Same-account re-login / relaunch: marks recover, but the
        // mutation does not re-execute on its own.
        let relaunched = FormationHomeStore(api: api, accountId: account, defaults: defaults)
        XCTAssertTrue(relaunched.mutations.hasUnknownOutcome("team_leave:\(teamId)"))
        XCTAssertEqual(receipts.effectCount, 1)

        // Explicit retry reuses the same key; the server receipt makes
        // it a replay, not a second effect, and confirmation cleans up.
        let value: Int = try await relaunched.performMutation(
            slot: "team_leave:\(teamId)", payload: Payload(value: 1)) { key in
            _ = receipts.apply(key)
            return 7
        }
        XCTAssertEqual(value, 7)
        XCTAssertEqual(receipts.effectCount, 1)
        XCTAssertTrue(MutationJournal(defaults: defaults, account: account)
            .pendingSlots().isEmpty)
        XCTAssertFalse(relaunched.mutations.hasUnknownOutcome("team_leave:\(teamId)"))
    }

    // Owner Decision B: account A's preserved journal is invisible and
    // unusable to account B, and B's cleanup never touches A's entries.
    func testJournalAccountIsolationAfterPurge() async throws {
        let defaults = UserDefaults(suiteName: "reel.tests.formation.\(UUID())")!
        let accountA = UUID(), accountB = UUID()
        defer {
            MutationJournal(defaults: defaults, account: accountA).eraseForAccountDeletion()
            MutationJournal(defaults: defaults, account: accountB).eraseForAccountDeletion()
        }
        let api = try makeAPI { request in
            try http(request, 404, #"{"code":"PT404","message":"RESOURCE_NOT_FOUND"}"#)
        }
        struct Payload: Encodable { let value: Int }
        let slot = "safety_block:\(partnerRef)"
        let keyBox = KeyBox()
        let storeA = FormationHomeStore(api: api, accountId: accountA, defaults: defaults)
        do {
            _ = try await storeA.performMutation(slot: slot, payload: Payload(value: 1)) { key in
                keyBox.append(key)
                throw FoundationAPIError.transientTransport
            }
            XCTFail("expected unknown outcome")
        } catch let failure as FormationFailure {
            XCTAssertEqual(failure, .unknownOutcome)
        }
        storeA.purge()

        let storeB = FormationHomeStore(api: api, accountId: accountB, defaults: defaults)
        XCTAssertFalse(storeB.mutations.hasUnknownOutcome(slot))
        _ = try await storeB.performMutation(slot: slot, payload: Payload(value: 1)) { key in
            keyBox.append(key)
            return 1
        }
        XCTAssertNotEqual(keyBox.all[0], keyBox.all[1])
        // B's confirmed outcome and erasure leave A's intent intact.
        XCTAssertEqual(MutationJournal(defaults: defaults, account: accountA).pendingSlots(),
                       [slot])
        MutationJournal(defaults: defaults, account: accountB).eraseForAccountDeletion()
        XCTAssertEqual(MutationJournal(defaults: defaults, account: accountA).pendingSlots(),
                       [slot])

        // A re-login still recovers and reuses A's original key.
        let relaunchedA = FormationHomeStore(api: api, accountId: accountA, defaults: defaults)
        XCTAssertTrue(relaunchedA.mutations.hasUnknownOutcome(slot))
        _ = try await relaunchedA.performMutation(slot: slot, payload: Payload(value: 1)) { key in
            keyBox.append(key)
            return 1
        }
        XCTAssertEqual(keyBox.all[2], keyBox.all[0])
    }

    // Owner Decision B: a changed payload under an unfinished slot is
    // refused without dispatch; a definitive rejection finishes the
    // intent so a corrected payload may proceed under a new key.
    func testPayloadChangeBlockedWhilePending() async throws {
        let defaults = UserDefaults(suiteName: "reel.tests.formation.\(UUID())")!
        let account = UUID()
        defer { MutationJournal(defaults: defaults, account: account).eraseForAccountDeletion() }
        let api = try makeAPI { request in
            try http(request, 404, #"{"code":"PT404","message":"RESOURCE_NOT_FOUND"}"#)
        }
        struct Payload: Encodable { let value: Int }
        let store = FormationHomeStore(api: api, accountId: account, defaults: defaults)
        let keyBox = KeyBox()
        do {
            _ = try await store.performMutation(
                slot: "team_condition_save:\(teamId)", payload: Payload(value: 1)) { key in
                keyBox.append(key)
                throw FoundationAPIError.transientTransport
            }
            XCTFail("expected unknown outcome")
        } catch let failure as FormationFailure {
            XCTAssertEqual(failure, .unknownOutcome)
        }
        do {
            _ = try await store.performMutation(
                slot: "team_condition_save:\(teamId)", payload: Payload(value: 2)) { key in
                keyBox.append(key)
                return 2
            }
            XCTFail("changed payload must not dispatch while pending")
        } catch let failure as FormationFailure {
            XCTAssertEqual(failure, .unknownOutcome)
        }
        XCTAssertEqual(keyBox.all.count, 1)
        XCTAssertTrue(store.mutations.hasUnknownOutcome("team_condition_save:\(teamId)"))
        // Original intent confirms, then the changed payload is new.
        _ = try await store.performMutation(
            slot: "team_condition_save:\(teamId)", payload: Payload(value: 1)) { key in
            keyBox.append(key)
            return 1
        }
        _ = try await store.performMutation(
            slot: "team_condition_save:\(teamId)", payload: Payload(value: 2)) { key in
            keyBox.append(key)
            return 2
        }
        XCTAssertEqual(keyBox.all[1], keyBox.all[0])
        XCTAssertNotEqual(keyBox.all[2], keyBox.all[0])

        // Definitive rejection finishes the intent immediately.
        do {
            _ = try await store.performMutation(
                slot: "team_leave:\(teamId)", payload: Payload(value: 1)) { _ in
                throw FoundationAPIError.server(code: "INVALID_STATE", status: 409)
            }
            XCTFail("expected definitive failure")
        } catch let failure as FormationFailure {
            XCTAssertEqual(failure, .invalidState)
        }
        XCTAssertTrue(MutationJournal(defaults: defaults, account: account)
            .pendingSlots().isEmpty)
        _ = try await store.performMutation(
            slot: "team_leave:\(teamId)", payload: Payload(value: 2)) { _ in 2 }
    }


    // A retry that fails before/without confirming the original
    // dispatch (auth, rate limit, generic, idempotency conflict) must
    // retain the preserved key; only a definitive domain rejection
    // finishes the intent.
    func testUnconfirmedRetryFailuresRetainJournalKey() async throws {
        let defaults = UserDefaults(suiteName: "reel.tests.formation.\(UUID())")!
        let account = UUID()
        defer { MutationJournal(defaults: defaults, account: account).eraseForAccountDeletion() }
        let api = try makeAPI { request in
            try http(request, 404, #"{"code":"PT404","message":"RESOURCE_NOT_FOUND"}"#)
        }
        struct Payload: Encodable { let value: Int }
        let store = FormationHomeStore(api: api, accountId: account, defaults: defaults)
        let retaining: [FoundationAPIError] = [
            .authentication,
            .retryAfter(code: "RATE_LIMITED", status: 429, seconds: 30),
            .server(code: "IDEMPOTENCY_KEY_CONFLICT", status: 422),
            .configuration,
        ]
        for (index, retryError) in retaining.enumerated() {
            let slot = "team_leave:retaining-\(index)"
            let keyBox = KeyBox()
            do {
                _ = try await store.performMutation(slot: slot, payload: Payload(value: 1)) { key in
                    keyBox.append(key)
                    throw FoundationAPIError.transientTransport
                }
                XCTFail("expected unknown outcome")
            } catch let failure as FormationFailure {
                XCTAssertEqual(failure, .unknownOutcome)
            }
            do {
                _ = try await store.performMutation(slot: slot, payload: Payload(value: 1)) { key in
                    keyBox.append(key)
                    throw retryError
                }
                XCTFail("expected retry failure")
            } catch is FormationFailure {}
            XCTAssertTrue(MutationJournal(defaults: defaults, account: account)
                .pendingSlots().contains(slot))
            XCTAssertTrue(store.mutations.hasUnknownOutcome(slot))
            _ = try await store.performMutation(slot: slot, payload: Payload(value: 1)) { key in
                keyBox.append(key)
                return 1
            }
            XCTAssertEqual(keyBox.all.count, 3)
            XCTAssertEqual(keyBox.all[1], keyBox.all[0])
            XCTAssertEqual(keyBox.all[2], keyBox.all[0])
        }
        XCTAssertFalse(FormationFailure.unauthenticated.isConfirmedRejection)
        XCTAssertFalse(FormationFailure.rateLimited(retryAfterSeconds: 1).isConfirmedRejection)
        XCTAssertFalse(FormationFailure.idempotencyConflict.isConfirmedRejection)
        XCTAssertFalse(FormationFailure.generic.isConfirmedRejection)
        XCTAssertTrue(FormationFailure.invalidState.isConfirmedRejection)
        XCTAssertTrue(FormationFailure.validation.isConfirmedRejection)
    }


    // P1 regression: the server committed but the response was lost;
    // the same-key retry is rejected by the capability check that runs
    // BEFORE receipt_lookup (invite_link_create .007), so the
    // rejection says nothing about the original commit. The journal
    // intent must survive until a receipt replay confirms it, and the
    // eventual retry must not duplicate the effect.
    func testUnknownOutcomeRetryCapabilityRejectionRetainsKeyUntilReceiptReplay() async throws {
        let defaults = UserDefaults(suiteName: "reel.tests.formation.\(UUID())")!
        let account = UUID()
        defer { MutationJournal(defaults: defaults, account: account).eraseForAccountDeletion() }
        let api = try makeAPI { request in
            try http(request, 404, #"{"code":"PT404","message":"RESOURCE_NOT_FOUND"}"#)
        }
        struct Payload: Encodable { let value: Int }
        let slot = "invite_link_create:self"
        let receipts = ReceiptBox()
        let keyBox = KeyBox()
        let store = FormationHomeStore(api: api, accountId: account, defaults: defaults)
        do {
            _ = try await store.performMutation(slot: slot, payload: Payload(value: 1)) { key in
                keyBox.append(key)
                _ = receipts.apply(key) // server commits, response is lost
                throw FoundationAPIError.transientTransport
            }
            XCTFail("expected unknown outcome")
        } catch let failure as FormationFailure {
            XCTAssertEqual(failure, .unknownOutcome)
        }
        XCTAssertEqual(receipts.effectCount, 1)
        // Retry while restricted: capability rejection precedes the
        // receipt lookup, so it cannot confirm the original outcome.
        do {
            _ = try await store.performMutation(slot: slot, payload: Payload(value: 1)) { key in
                keyBox.append(key)
                throw FoundationAPIError.server(code: "ACCOUNT_RESTRICTED", status: 403)
            }
            XCTFail("expected account restricted")
        } catch let failure as FormationFailure {
            XCTAssertEqual(failure, .accountRestricted)
        }
        XCTAssertEqual(MutationJournal(defaults: defaults, account: account).pendingSlots(),
                       [slot])
        XCTAssertTrue(store.mutations.hasUnknownOutcome(slot))
        // A changed payload is still blocked while the intent is open.
        do {
            _ = try await store.performMutation(slot: slot, payload: Payload(value: 2)) { key in
                keyBox.append(key)
                return 2
            }
            XCTFail("changed payload must not dispatch while pending")
        } catch let failure as FormationFailure {
            XCTAssertEqual(failure, .unknownOutcome)
        }
        XCTAssertEqual(keyBox.all.count, 2)
        // Restriction lifted: explicit retry replays the receipt under
        // the original key, with no second effect.
        _ = try await store.performMutation(slot: slot, payload: Payload(value: 1)) { key in
            keyBox.append(key)
            _ = receipts.apply(key)
            return 1
        }
        XCTAssertEqual(receipts.effectCount, 1)
        XCTAssertEqual(keyBox.all.count, 3)
        XCTAssertTrue(keyBox.all.allSatisfy { $0 == keyBox.all[0] })
        XCTAssertTrue(MutationJournal(defaults: defaults, account: account)
            .pendingSlots().isEmpty)
        XCTAssertFalse(store.mutations.hasUnknownOutcome(slot))
    }

    // Every rejection that can occur before receipt_lookup (capability,
    // state, version, validation, reauthentication) or before dispatch
    // (client-side validation) retains a pre-existing unknown-outcome
    // intent; only a successful replay confirms it.
    func testUnknownOutcomeRetryRejectionsRetainIntent() async throws {
        let defaults = UserDefaults(suiteName: "reel.tests.formation.\(UUID())")!
        let account = UUID()
        defer { MutationJournal(defaults: defaults, account: account).eraseForAccountDeletion() }
        let api = try makeAPI { request in
            try http(request, 404, #"{"code":"PT404","message":"RESOURCE_NOT_FOUND"}"#)
        }
        struct Payload: Encodable { let value: Int }
        let store = FormationHomeStore(api: api, accountId: account, defaults: defaults)
        let codes: [(String, Int)] = [
            ("REGISTRATION_INCOMPLETE", 403), ("FORBIDDEN", 403),
            ("PASS_REQUIRED", 403), ("RESOURCE_NOT_FOUND", 404),
            ("VERSION_CONFLICT", 409), ("CONSENT_VERSION_STALE", 409),
            ("VALIDATION_FAILED", 422), ("REAUTHENTICATION_REQUIRED", 403),
            ("INVALID_STATE", 409), ("DUPLICATE_TEAM", 409),
            ("TEAM_LIMIT_REACHED", 409), ("INVITE_EXPIRED", 410),
            ("INVITE_ALREADY_RESPONDED", 409), ("INVITE_INVALID", 404),
        ]
        for (index, entry) in codes.enumerated() {
            let slot = "retry_rejection:\(index)"
            let keyBox = KeyBox()
            do {
                _ = try await store.performMutation(slot: slot, payload: Payload(value: 1)) { key in
                    keyBox.append(key)
                    throw FoundationAPIError.transientTransport
                }
                XCTFail("expected unknown outcome")
            } catch let failure as FormationFailure {
                XCTAssertEqual(failure, .unknownOutcome)
            }
            do {
                _ = try await store.performMutation(slot: slot, payload: Payload(value: 1)) { key in
                    keyBox.append(key)
                    throw FoundationAPIError.server(code: entry.0, status: entry.1)
                }
                XCTFail("expected retry rejection for \(entry.0)")
            } catch is FormationFailure {}
            XCTAssertTrue(MutationJournal(defaults: defaults, account: account)
                .pendingSlots().contains(slot), entry.0)
            XCTAssertTrue(store.mutations.hasUnknownOutcome(slot), entry.0)
            _ = try await store.performMutation(slot: slot, payload: Payload(value: 1)) { key in
                keyBox.append(key)
                return 1
            }
            XCTAssertEqual(keyBox.all.count, 3, entry.0)
            XCTAssertTrue(keyBox.all.allSatisfy { $0 == keyBox.all[0] }, entry.0)
        }
        // Client-side validation before dispatch on a retry likewise
        // proves nothing about the original dispatch.
        let slot = "retry_rejection:client_validation"
        let keyBox = KeyBox()
        do {
            _ = try await store.performMutation(slot: slot, payload: Payload(value: 1)) { key in
                keyBox.append(key)
                throw FoundationAPIError.transientTransport
            }
            XCTFail("expected unknown outcome")
        } catch let failure as FormationFailure {
            XCTAssertEqual(failure, .unknownOutcome)
        }
        do {
            _ = try await store.performMutation(slot: slot, payload: Payload(value: 1)) { key in
                keyBox.append(key)
                throw FormationClientError.validation
            }
            XCTFail("expected client validation")
        } catch let failure as FormationFailure {
            XCTAssertEqual(failure, .validation)
        }
        XCTAssertTrue(MutationJournal(defaults: defaults, account: account)
            .pendingSlots().contains(slot))
        XCTAssertTrue(store.mutations.hasUnknownOutcome(slot))
        _ = try await store.performMutation(slot: slot, payload: Payload(value: 1)) { key in
            keyBox.append(key)
            return 1
        }
        XCTAssertTrue(keyBox.all.allSatisfy { $0 == keyBox.all[0] })
        XCTAssertTrue(MutationJournal(defaults: defaults, account: account)
            .pendingSlots().isEmpty)
    }

    // The same rejection on a FRESH intent (no pre-existing unknown
    // outcome) is a confirmed failure of that dispatch: the intent
    // finishes and a corrected payload proceeds under a new key, so a
    // normal rejection never permanently blocks resubmission.
    func testFreshConfirmedRejectionFinishesIntentForCorrectedPayload() async throws {
        let defaults = UserDefaults(suiteName: "reel.tests.formation.\(UUID())")!
        let account = UUID()
        defer { MutationJournal(defaults: defaults, account: account).eraseForAccountDeletion() }
        let api = try makeAPI { request in
            try http(request, 404, #"{"code":"PT404","message":"RESOURCE_NOT_FOUND"}"#)
        }
        struct Payload: Encodable { let value: Int }
        let store = FormationHomeStore(api: api, accountId: account, defaults: defaults)
        let keyBox = KeyBox()
        do {
            _ = try await store.performMutation(
                slot: "invite_link_create:self", payload: Payload(value: 1)) { key in
                keyBox.append(key)
                throw FoundationAPIError.server(code: "ACCOUNT_RESTRICTED", status: 403)
            }
            XCTFail("expected account restricted")
        } catch let failure as FormationFailure {
            XCTAssertEqual(failure, .accountRestricted)
        }
        XCTAssertTrue(MutationJournal(defaults: defaults, account: account)
            .pendingSlots().isEmpty)
        XCTAssertFalse(store.mutations.hasUnknownOutcome("invite_link_create:self"))
        _ = try await store.performMutation(
            slot: "invite_link_create:self", payload: Payload(value: 2)) { key in
            keyBox.append(key)
            return 2
        }
        XCTAssertNotEqual(keyBox.all[1], keyBox.all[0])
        // Fresh client-side validation (never dispatched) also finishes.
        do {
            _ = try await store.performMutation(
                slot: "safety_report_submit:self", payload: Payload(value: 1)) { _ in
                throw FormationClientError.validation
            }
            XCTFail("expected client validation")
        } catch let failure as FormationFailure {
            XCTAssertEqual(failure, .validation)
        }
        XCTAssertTrue(MutationJournal(defaults: defaults, account: account)
            .pendingSlots().isEmpty)
        _ = try await store.performMutation(
            slot: "safety_report_submit:self", payload: Payload(value: 2)) { _ in 2 }
    }

    // A late capability rejection of a retry, arriving after purge
    // (logout / account switch), must not delete the preserved intent;
    // the next same-account store recovers it, another account's fresh
    // rejection never touches it.
    func testLateRetryRejectionAfterPurgeRetainsIntent() async throws {
        let defaults = UserDefaults(suiteName: "reel.tests.formation.\(UUID())")!
        let account = UUID()
        let otherAccount = UUID()
        defer {
            MutationJournal(defaults: defaults, account: account).eraseForAccountDeletion()
            MutationJournal(defaults: defaults, account: otherAccount).eraseForAccountDeletion()
        }
        let api = try makeAPI { request in
            try http(request, 404, #"{"code":"PT404","message":"RESOURCE_NOT_FOUND"}"#)
        }
        struct Payload: Encodable { let value: Int }
        let slot = "invite_link_create:self"
        let keyBox = KeyBox()
        let store = FormationHomeStore(api: api, accountId: account, defaults: defaults)
        do {
            _ = try await store.performMutation(slot: slot, payload: Payload(value: 1)) { key in
                keyBox.append(key)
                throw FoundationAPIError.transientTransport
            }
            XCTFail("expected unknown outcome")
        } catch let failure as FormationFailure {
            XCTAssertEqual(failure, .unknownOutcome)
        }
        store.purge()
        // Same-account relaunch: the retry is in flight when the
        // session ends again, and its late rejection arrives after.
        let relaunched = FormationHomeStore(api: api, accountId: account, defaults: defaults)
        XCTAssertTrue(relaunched.mutations.hasUnknownOutcome(slot))
        let gate = AsyncGate()
        let retry = Task {
            try await relaunched.performMutation(slot: slot, payload: Payload(value: 1)) { key in
                keyBox.append(key)
                await gate.hold()
                throw FoundationAPIError.server(code: "ACCOUNT_RESTRICTED", status: 403)
            }
        }
        for _ in 0..<200 {
            if await gate.isWaiting { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        relaunched.purge()
        await gate.release()
        do {
            _ = try await retry.value
            XCTFail("expected account restricted")
        } catch let failure as FormationFailure {
            XCTAssertEqual(failure, .accountRestricted)
        }
        XCTAssertEqual(MutationJournal(defaults: defaults, account: account).pendingSlots(),
                       [slot])
        // Another account's fresh intent and rejection are isolated.
        let otherStore = FormationHomeStore(api: api, accountId: otherAccount, defaults: defaults)
        XCTAssertFalse(otherStore.mutations.hasUnknownOutcome(slot))
        do {
            _ = try await otherStore.performMutation(slot: slot, payload: Payload(value: 1)) { _ in
                throw FoundationAPIError.server(code: "ACCOUNT_RESTRICTED", status: 403)
            }
            XCTFail("expected account restricted")
        } catch let failure as FormationFailure {
            XCTAssertEqual(failure, .accountRestricted)
        }
        XCTAssertTrue(MutationJournal(defaults: defaults, account: otherAccount)
            .pendingSlots().isEmpty)
        XCTAssertEqual(MutationJournal(defaults: defaults, account: account).pendingSlots(),
                       [slot])
        // Same-account re-login recovers the mark and the original key.
        let recovered = FormationHomeStore(api: api, accountId: account, defaults: defaults)
        XCTAssertTrue(recovered.mutations.hasUnknownOutcome(slot))
        _ = try await recovered.performMutation(slot: slot, payload: Payload(value: 1)) { key in
            keyBox.append(key)
            return 1
        }
        XCTAssertTrue(keyBox.all.allSatisfy { $0 == keyBox.all[0] })
        XCTAssertTrue(MutationJournal(defaults: defaults, account: account)
            .pendingSlots().isEmpty)
    }

    // A dispatch still in flight from a purged session owns its
    // slot process-wide: a same-account re-login retry is refused
    // (not dispatched) until it settles, so its late conditional
    // finish can never delete the journal entry under a concurrent
    // retry and open a new-key duplicate. After it settles, the
    // slot is free for the next intent.
    func testLateResponseAfterPurgeConditionalFinish() async throws {
        let defaults = UserDefaults(suiteName: "reel.tests.formation.\(UUID())")!
        let account = UUID()
        defer { MutationJournal(defaults: defaults, account: account).eraseForAccountDeletion() }
        let api = try makeAPI { request in
            try http(request, 404, #"{"code":"PT404","message":"RESOURCE_NOT_FOUND"}"#)
        }
        struct Payload: Encodable { let value: Int }
        let slot = "team_leave:\(teamId)"
        let gate = AsyncGate()
        let keyBox = KeyBox()
        let store = FormationHomeStore(api: api, accountId: account, defaults: defaults)
        let first = Task {
            try await store.performMutation(slot: slot, payload: Payload(value: 1)) { key in
                keyBox.append(key)
                await gate.hold()
                return 9
            }
        }
        for _ in 0..<200 {
            if await gate.isWaiting { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        store.purge()
        // Same-account re-login retry of the same intent while the
        // original dispatch is still in flight: refused without
        // dispatching, unknown mark and journal entry preserved.
        let relaunched = FormationHomeStore(api: api, accountId: account, defaults: defaults)
        XCTAssertTrue(relaunched.mutations.hasUnknownOutcome(slot))
        do {
            _ = try await relaunched.performMutation(slot: slot, payload: Payload(value: 1)) { key in
                keyBox.append(key)
                return 7
            }
            XCTFail("expected concurrent dispatch refusal")
        } catch let failure as FormationFailure {
            XCTAssertEqual(failure, .invalidState)
        }
        XCTAssertEqual(keyBox.all.count, 1)
        XCTAssertTrue(relaunched.mutations.hasUnknownOutcome(slot))
        XCTAssertEqual(MutationJournal(defaults: defaults, account: account).pendingSlots(),
                       [slot])
        // The dead session's late success is discarded for the
        // screen but still finishes only its own intent.
        await gate.release()
        do {
            _ = try await first.value
            XCTFail("late result must be discarded")
        } catch let failure as FormationFailure {
            XCTAssertEqual(failure, .unauthenticated)
        }
        XCTAssertNil(store.teams.value)
        XCTAssertTrue(MutationJournal(defaults: defaults, account: account)
            .pendingSlots().isEmpty)
        // The relaunched store's mark is now stale (intent confirmed
        // by the late response): refused once and cleared, then the
        // slot is free for a newer intent.
        do {
            _ = try await relaunched.performMutation(slot: slot, payload: Payload(value: 2)) { key in
                keyBox.append(key)
                return 2
            }
            XCTFail("expected stale-mark refusal")
        } catch let failure as FormationFailure {
            XCTAssertEqual(failure, .unknownOutcome)
        }
        XCTAssertEqual(keyBox.all.count, 1)
        do {
            _ = try await relaunched.performMutation(slot: slot, payload: Payload(value: 2)) { key in
                keyBox.append(key)
                throw FoundationAPIError.transientTransport
            }
            XCTFail("expected unknown outcome")
        } catch let failure as FormationFailure {
            XCTAssertEqual(failure, .unknownOutcome)
        }
        XCTAssertEqual(MutationJournal(defaults: defaults, account: account).pendingSlots(),
                       [slot])
        _ = try await relaunched.performMutation(slot: slot, payload: Payload(value: 2)) { key in
            keyBox.append(key)
            return 2
        }
        XCTAssertEqual(keyBox.all.count, 3)
        XCTAssertEqual(keyBox.all[2], keyBox.all[1])
        XCTAssertNotEqual(keyBox.all[1], keyBox.all[0])
    }

    // Legacy namespace merge, pre-createdAt entries, no client TTL,
    // corrupted journal, and HMAC-key loss all fail safe.
    func testJournalLegacyMergeCorruptionAndHMACLoss() throws {
        struct Payload: Encodable { let value: Int }
        let defaults = UserDefaults(suiteName: "reel.tests.formation.\(UUID())")!
        let account = UUID()
        let journal = MutationJournal(defaults: defaults, account: account)
        defer { journal.eraseForAccountDeletion() }
        let namespace = "reel.foundation.mutations." + account.uuidString
        let legacyNamespace = "reel.foundation.local.mutations." + account.uuidString

        let firstKey = try journal.key("slot_one", Payload(value: 1))
        let firstData = try XCTUnwrap(defaults.data(forKey: namespace))
        journal.finish("slot_one")
        _ = try journal.key("slot_two", Payload(value: 2))
        // A legacy-only slot merges in instead of being lost/resurrected.
        defaults.set(firstData, forKey: legacyNamespace)
        XCTAssertEqual(journal.pendingSlots(), ["slot_one", "slot_two"])
        XCTAssertNil(defaults.data(forKey: legacyNamespace))
        XCTAssertEqual(try journal.key("slot_one", Payload(value: 1)), firstKey)

        // Entries written before createdAt existed, and entries of any
        // age, keep their key: there is no client-side TTL expiry.
        var object = try XCTUnwrap(JSONSerialization.jsonObject(
            with: XCTUnwrap(defaults.data(forKey: namespace))) as? [String: Any])
        var entry = try XCTUnwrap(object["slot_one"] as? [String: Any])
        entry.removeValue(forKey: "createdAt")
        object["slot_one"] = entry
        defaults.set(try JSONSerialization.data(withJSONObject: object), forKey: namespace)
        XCTAssertEqual(try journal.key("slot_one", Payload(value: 1)), firstKey)
        entry["createdAt"] = -999_999_999
        object["slot_one"] = entry
        defaults.set(try JSONSerialization.data(withJSONObject: object), forKey: namespace)
        XCTAssertEqual(try journal.key("slot_one", Payload(value: 1)), firstKey)

        // HMAC key loss with pending entries fails closed, entry intact.
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "reel.foundation.mutations.hmac",
            kSecAttrAccount as String: account.uuidString,
        ]
        XCTAssertEqual(SecItemDelete(query as CFDictionary), errSecSuccess)
        XCTAssertThrowsError(try journal.key("slot_one", Payload(value: 1))) {
            XCTAssertEqual($0 as? MutationJournalError, .hmacKeyMissing)
        }
        XCTAssertEqual(journal.pendingSlots(), ["slot_one", "slot_two"])

        // Corrupted journal data is preserved untouched, never reset.
        let corruptedAccount = UUID()
        let corrupted = MutationJournal(defaults: defaults, account: corruptedAccount)
        defer { corrupted.eraseForAccountDeletion() }
        let corruptedNamespace = "reel.foundation.mutations." + corruptedAccount.uuidString
        defaults.set(Data("not-json".utf8), forKey: corruptedNamespace)
        XCTAssertThrowsError(try corrupted.key("slot", Payload(value: 1))) {
            XCTAssertEqual($0 as? MutationJournalError, .corrupted)
        }
        XCTAssertEqual(defaults.data(forKey: corruptedNamespace), Data("not-json".utf8))
        XCTAssertTrue(corrupted.pendingSlots().isEmpty)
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

private final class ReceiptBox: @unchecked Sendable {
    private let lock = NSLock()
    private var applied: Set<UUID> = []
    /// Returns true only the first time a key is applied, modelling a
    /// server receipt replay under the same idempotency key.
    func apply(_ key: UUID) -> Bool { lock.withLock { applied.insert(key).inserted } }
    var effectCount: Int { lock.withLock { applied.count } }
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


    // Owner Decision B at the composition root: sign-out clears the
    // screen/Home store but preserves the journal; same-account
    // sign-in recovers the unknown-outcome intent with the same key.
    func testSignOutPreservesJournalForSameAccountRelogin() async throws {
        let account = UUID()
        let defaults = UserDefaults(suiteName: "reel.tests.home.\(UUID())")!
        defer { MutationJournal(defaults: defaults, account: account).eraseForAccountDeletion() }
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
            defaults: defaults)
        struct Payload: Encodable { let value: Int }
        let slot = "team_leave:\(UUID())"
        let keyBox = KeyBox()
        controller.signIn(email: "synthetic@example.invalid", password: "synthetic")
        try await wait(controller)
        let home = try XCTUnwrap(controller.homeStore)
        do {
            _ = try await home.performMutation(slot: slot, payload: Payload(value: 1)) { key in
                keyBox.append(key)
                throw FoundationAPIError.transientTransport
            }
            XCTFail("expected unknown outcome")
        } catch let failure as FormationFailure {
            XCTAssertEqual(failure, .unknownOutcome)
        }

        controller.signOut()
        try await wait(controller)
        XCTAssertNil(controller.homeStore)
        XCTAssertEqual(controller.stage, .login)
        XCTAssertEqual(MutationJournal(defaults: defaults, account: account).pendingSlots(),
                       [slot])

        controller.signIn(email: "synthetic@example.invalid", password: "synthetic")
        try await wait(controller)
        XCTAssertEqual(controller.stage, .ready)
        let relaunchedHome = try XCTUnwrap(controller.homeStore)
        XCTAssertTrue(relaunchedHome.mutations.hasUnknownOutcome(slot))
        _ = try await relaunchedHome.performMutation(slot: slot, payload: Payload(value: 1)) { key in
            keyBox.append(key)
            return 1
        }
        XCTAssertEqual(keyBox.all.count, 2)
        XCTAssertEqual(keyBox.all[0], keyBox.all[1])
        XCTAssertTrue(MutationJournal(defaults: defaults, account: account)
            .pendingSlots().isEmpty)
    }


    // Reload reconciliation is RPC-specific: profile_save finishes
    // from the projection because its expected-revision CAS makes a
    // late original commit harmless, and a consent intent for a
    // superseded policy version finishes because the server rejects
    // stale versions before receipt/effect and current consent state
    // is version-scoped. Consent (current version) and disclosure are
    // state sets without CAS: the projection alone cannot prove an
    // in-flight/unknown original ended, so those slots survive reload
    // and finish only on an explicit same-payload retry (receipt
    // replay); an opposite change first is refused.
    func testOnboardingJournalReconciledByReload() async throws {
        let account = UUID()
        let defaults = UserDefaults(suiteName: "reel.tests.home.\(UUID())")!
        defer { MutationJournal(defaults: defaults, account: account).eraseForAccountDeletion() }
        let catalog = InterestCategory.all.flatMap(\.items)
        let revision = StatusBox(); revision.value = 2
        let consentGranted = StatusBox(); consentGranted.value = 1
        let disclosureRestricted = StatusBox(); disclosureRestricted.value = 0
        let environment = try FoundationAPIEnvironment(
            baseURL: XCTUnwrap(URL(string: "http://127.0.0.1:55321")),
            publicKey: "sb_publishable_mock")
        struct Envelope<T: Encodable>: Encodable { let data: T }
        let capability = IdentityCapability(
            accountId: account, authTier: "user", registrationComplete: true,
            passStatus: "not_started", faceStatus: "not_started", accountState: "normal",
            profileAllowed: true, formationAllowed: false, matchingEligible: false,
            missingItems: [])
        let controller = try LocalOnboardingController(
            environment: environment,
            transport: { request in
                let path = try XCTUnwrap(request.url?.path)
                let profile = FoundationProfile(
                    nickname: "합성", intro: "합성 테스트 프로필", region: "마포구",
                    age: nil, gender: nil, verifiedAge: nil, verifiedGender: nil,
                    candidatePhotoDisclosure: true, revision: revision.value,
                    interestIds: ["coffee", "book", "run"], photoId: nil, pendingPhotoId: nil)
                let consents = [OnboardingPolicy(
                    policyId: "terms", version: "1", required: false,
                    documentRef: "doc", granted: consentGranted.value == 1),
                    OnboardingPolicy(
                    policyId: "marketing", version: "2", required: false,
                    documentRef: "doc", granted: false)]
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
                    data = try JSONEncoder().encode(Envelope(data: consents))
                case "/rest/v1/rpc/profile_get":
                    data = try JSONEncoder().encode(Envelope(data: profile))
                case "/rest/v1/rpc/registration_intent_get":
                    data = try JSONEncoder().encode(Envelope(data: RegistrationIntent(
                        capability: capability, consents: consents, profile: profile,
                        missingItems: [])))
                case "/rest/v1/rpc/profile_save":
                    revision.value += 1
                    data = Data("{\"data\":{\"revision\":\(revision.value)}}".utf8)
                case "/rest/v1/rpc/candidate_photo_disclosure_set":
                    if disclosureRestricted.value == 1 {
                        data = Data(#"{"error":{"code":"ACCOUNT_RESTRICTED"}}"#.utf8)
                        return (data, try XCTUnwrap(HTTPURLResponse(
                            url: XCTUnwrap(request.url), statusCode: 403,
                            httpVersion: nil, headerFields: nil)))
                    }
                    data = try JSONEncoder().encode(Envelope(data: capability))
                case "/rest/v1/rpc/policy_consent_record":
                    let body = try XCTUnwrap(request.httpBody)
                    let object = try XCTUnwrap(
                        JSONSerialization.jsonObject(with: body) as? [String: Any])
                    consentGranted.value = (object["p_granted"] as? Bool) == true ? 1 : 0
                    data = Data(#"{"data":{"recorded":true}}"#.utf8)
                default:
                    XCTFail("Unexpected path: " + path)
                    throw FoundationAPIError.invalidResponse
                }
                return (data, try XCTUnwrap(HTTPURLResponse(
                    url: XCTUnwrap(request.url), statusCode: 200,
                    httpVersion: nil, headerFields: nil)))
            },
            store: HomeMemoryStore(),
            defaults: defaults)
        controller.signIn(email: "synthetic@example.invalid", password: "synthetic")
        try await wait(controller)
        XCTAssertEqual(controller.stage, .ready)

        // Simulate unknown-outcome intents from a previous session
        // whose payloads can no longer be reconstructed.
        let journal = MutationJournal(defaults: defaults, account: account)
        _ = try journal.key("profile_save", FoundationOnboardingAPI.Save(
            p_patch: FoundationProfilePatch(nickname: "이전"), p_revision: 1))
        _ = try journal.key("consent:terms", FoundationOnboardingAPI.Consent(
            p_policy_id: "terms", p_version: "1", p_granted: true))
        // Superseded-version consent intent: version "1" is no longer
        // the active marketing version ("2").
        _ = try journal.key("consent:marketing", FoundationOnboardingAPI.Consent(
            p_policy_id: "marketing", p_version: "1", p_granted: true))
        _ = try journal.key("candidate_photo_disclosure_set",
                            FoundationOnboardingAPI.Setting(p_enabled: true))
        XCTAssertEqual(journal.pendingSlots(),
                       ["profile_save", "consent:terms", "consent:marketing",
                        "candidate_photo_disclosure_set"])

        controller.refresh()
        try await wait(controller)
        // Only the CAS and superseded-version slots reconcile away.
        XCTAssertEqual(journal.pendingSlots(),
                       ["consent:terms", "candidate_photo_disclosure_set"])

        // Profile edits proceed under the projection revision.
        controller.save(FoundationProfilePatch(nickname: "새 이름"))
        try await wait(controller)
        XCTAssertNil(controller.message)
        XCTAssertEqual(controller.intent?.profile.revision, 3)
        // Explicit same-value consent confirmation replays the
        // original intent and finishes it; only then may it change.
        controller.saveConsents(["terms"])
        try await wait(controller)
        XCTAssertNil(controller.message)
        XCTAssertEqual(journal.pendingSlots(), ["candidate_photo_disclosure_set"])
        controller.saveConsents([])
        try await wait(controller)
        XCTAssertNil(controller.message)
        XCTAssertEqual(controller.intent?.consents.first?.granted, false)
        // Opposite disclosure change is refused while unconfirmed.
        XCTAssertTrue(controller.hasUnconfirmedDisclosure)
        controller.setDisclosure(false)
        try await wait(controller)
        XCTAssertNotNil(controller.message)
        XCTAssertEqual(journal.pendingSlots(), ["candidate_photo_disclosure_set"])
        // A capability rejection of the confirmation retry (onboarding
        // write path) likewise retains the intent.
        disclosureRestricted.value = 1
        controller.confirmUnconfirmedDisclosure()
        try await wait(controller)
        XCTAssertNotNil(controller.message)
        XCTAssertEqual(journal.pendingSlots(), ["candidate_photo_disclosure_set"])
        XCTAssertTrue(controller.hasUnconfirmedDisclosure)
        // Restriction lifted: explicit confirmation replays the
        // original intent under its key and finishes it.
        disclosureRestricted.value = 0
        controller.confirmUnconfirmedDisclosure()
        try await wait(controller)
        XCTAssertNil(controller.message)
        XCTAssertTrue(journal.pendingSlots().isEmpty)
        XCTAssertFalse(controller.hasUnconfirmedDisclosure)
    }

    func testE1A13RestrictedAccountGetsRestrictedExistingHome() async throws {
        let subject = UUID()
        let account = UUID()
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
                } else if path == "/rest/v1/rpc/account_status_get" {
                    data = Data(#"{"data":{"accountState":"restricted","deletionRequested":false}}"#.utf8)
                } else {
                    // Q6 identity binding: the domain accountId comes
                    // from identity_context, never the Auth user UUID.
                    XCTAssertEqual(path, "/rest/v1/rpc/identity_context")
                    data = Data("""
                    {"data":{"accountId":"\(account.uuidString)",
                    "authTier":"user","registrationComplete":true,
                    "passStatus":"not_started","faceStatus":"not_started",
                    "accountState":"restricted","profileAllowed":false,
                    "formationAllowed":false,"matchingEligible":false,
                    "missingItems":["ACCOUNT_RESTRICTED"]}}
                    """.utf8)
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
        // OD-S4-06: restricted-existing home (inbox/existing
        // appointments) plus the safety store; never general Home.
        XCTAssertEqual(controller.homeStore?.access, .restrictedExisting)
        XCTAssertEqual(controller.homeStore?.accountId, account)
        // E1c Q6: the safety store binds the domain accountId from
        // identity_context; the Auth subject is never substituted.
        XCTAssertEqual(controller.safetyStore?.accountId, account)
        XCTAssertNotEqual(controller.safetyStore?.accountId, subject)
    }

    // E1c Q6 gate: deletion-pending (revoked guard, identity_context
    // refuses) and registration-incomplete restricted accounts get
    // no safety store; existing guidance/logout/withdrawal remain.
    func testRestrictedSafetyGateDenials() async throws {
        for (state, deletion, capabilityJSON, capabilityStatus) in [
            ("deletion_pending", true,
             #"{"code":"PT404","message":"RESOURCE_NOT_FOUND"}"#, 404),
            ("restricted", false,
             """
             {"data":{"accountId":"\(UUID().uuidString)",
             "authTier":"authenticated","registrationComplete":false,
             "passStatus":"not_started","faceStatus":"not_started",
             "accountState":"restricted","profileAllowed":false,
             "formationAllowed":false,"matchingEligible":false,
             "missingItems":["REGISTRATION_INCOMPLETE","ACCOUNT_RESTRICTED"]}}
             """, 200),
        ] {
            let subject = UUID()
            let environment = try FoundationAPIEnvironment(
                baseURL: XCTUnwrap(URL(string: "http://127.0.0.1:55321")),
                publicKey: "sb_publishable_mock")
            let controller = try LocalOnboardingController(
                environment: environment,
                transport: { request in
                    let path = try XCTUnwrap(request.url?.path)
                    let data: Data
                    var status = 200
                    if path == "/auth/v1/token" {
                        data = try JSONSerialization.data(withJSONObject: [
                            "access_token": "synthetic",
                            "refresh_token": "refresh",
                            "expires_at": Date().addingTimeInterval(3600)
                                .timeIntervalSince1970,
                            "user": ["id": subject.uuidString]])
                    } else if path == "/rest/v1/rpc/account_status_get" {
                        data = Data("""
                        {"data":{"accountState":"\(state)",
                        "deletionRequested":\(deletion)}}
                        """.utf8)
                    } else {
                        XCTAssertEqual(path, "/rest/v1/rpc/identity_context")
                        status = capabilityStatus
                        data = Data(capabilityJSON.utf8)
                    }
                    return (data, try XCTUnwrap(HTTPURLResponse(
                        url: XCTUnwrap(request.url), statusCode: status,
                        httpVersion: nil, headerFields: nil)))
                },
                store: HomeMemoryStore(),
                defaults: UserDefaults(suiteName: "reel.tests.home.\(UUID())")!)
            controller.signIn(email: "synthetic@example.invalid",
                              password: "synthetic")
            try await wait(controller)
            XCTAssertEqual(controller.stage, .restricted)
            XCTAssertNil(controller.homeStore)
            XCTAssertNil(controller.safetyStore)
        }
    }
}
#endif
