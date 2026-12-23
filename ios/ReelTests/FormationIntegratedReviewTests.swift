import Foundation
import SwiftUI
import XCTest
@testable import Reel

// R2-E integrated review (PR #98/#99/#101/#102/#104/#105/#106)
// regression tests. Mock transport only: not HTTP, simulator E2E, or
// provider evidence.

private final class ReviewScript: @unchecked Sendable {
    private let lock = NSLock()
    private var counts: [String: Int] = [:]
    func attempt(_ path: String) -> Int {
        lock.withLock {
            counts[path, default: 0] += 1
            return counts[path]!
        }
    }
    func count(_ path: String) -> Int {
        lock.withLock { counts[path] ?? 0 }
    }
}

private actor ReviewGate {
    private var waiter: CheckedContinuation<Void, Never>?
    var isWaiting: Bool { waiter != nil }
    func hold() async { await withCheckedContinuation { waiter = $0 } }
    func release() { waiter?.resume(); waiter = nil }
}

private func reviewHTTP(_ request: URLRequest, _ status: Int = 200,
                        _ json: String) throws -> (Data, URLResponse) {
    (Data(json.utf8),
     try XCTUnwrap(HTTPURLResponse(url: XCTUnwrap(request.url), statusCode: status,
                                   httpVersion: nil, headerFields: nil)))
}

@MainActor
final class FormationIntegratedReviewTests: XCTestCase {
    private nonisolated let accountId = UUID(uuidString: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa")!
    private nonisolated let partnerRef = UUID(uuidString: "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb")!
    private nonisolated let teamId = UUID(uuidString: "11111111-1111-4111-8111-111111111111")!
    private nonisolated let acceptanceId = UUID(uuidString: "66666666-6666-4666-8666-666666666666")!
    private nonisolated let batchId = UUID(uuidString: "22222222-2222-4222-8222-222222222222")!

    private func freshDefaults() -> UserDefaults {
        UserDefaults(suiteName: "reel.tests.review.\(UUID())")!
    }

    private func makeStore(
        defaults: UserDefaults,
        handler: @escaping @Sendable (URLRequest) async throws -> (Data, URLResponse)
    ) throws -> FormationHomeStore {
        let environment = try FoundationAPIEnvironment(
            baseURL: XCTUnwrap(URL(string: "http://127.0.0.1:55321")),
            publicKey: "sb_publishable_mock")
        let api = FormationAPI(
            client: FoundationAPIClient(environment: environment, transport: handler),
            tokenProvider: { "synthetic-token" })
        return FormationHomeStore(api: api, accountId: accountId, defaults: defaults)
    }

    private nonisolated func myTeamsJSON(withTeam: Bool) -> String {
        let teams = withTeam ? """
        [{"teamId":"\(teamId.uuidString)","state":"active","stage":"active",
        "revision":1,"createdAt":"2026-12-23T00:00:00+00:00",
        "partnerUserRef":"\(partnerRef.uuidString)",
        "partnerSummary":{"nickname":"지우","photoRef":null},
        "conditionState":null,"conditionVersion":null}]
        """ : "[]"
        return """
        {"data":{"teams":\(teams),"activeCount":\(withTeam ? 1 : 0),"limit":4,
        "waitingChoiceCount":0,"waitingSelectionCount":0}}
        """
    }

    private nonisolated func waitingJSON(withRow: Bool) -> String {
        let rows = withRow ? """
        [{"acceptanceId":"\(acceptanceId.uuidString)",
        "inviteBatchId":"\(batchId.uuidString)",
        "state":"waiting",
        "respondedAt":"2026-12-23T00:00:00+00:00",
        "waitExpiresAt":"2026-12-30T00:00:00+00:00",
        "counterpartyProfileSummary":{"nickname":"지우","photoRef":null}}]
        """ : "[]"
        return "{\"data\":{\"acceptances\":\(rows)}}"
    }

    private nonisolated func hydration(
        _ request: URLRequest
    ) throws -> (Data, URLResponse)? {
        switch request.url?.path {
        case "/rest/v1/rpc/invite_batches":
            return try reviewHTTP(request, 200, #"{"data":{"batches":[]}}"#)
        case "/rest/v1/rpc/formation_inbox_list":
            return try reviewHTTP(request, 200, #"{"data":{"events":[]}}"#)
        case "/rest/v1/rpc/safety_blocks_reports":
            return try reviewHTTP(request, 200, """
            {"data":{"blocks":[{"targetUserRef":"\(partnerRef.uuidString)",
            "nickname":"지우","blockedAt":"2026-12-23T00:00:00+00:00"}],
            "reports":[]}}
            """)
        default:
            return nil
        }
    }

    private nonisolated var blockJSON: String {
        """
        {"data":{"block":{"targetUserRef":"\(partnerRef.uuidString)",
        "state":"blocked","blockedAt":"2026-12-23T00:00:00+00:00"}}}
        """
    }

    // P1 (journal): logout/re-login (or normal<->restricted switch)
    // creates a new runner for the same account while the previous
    // dispatch is still in flight. A second dispatch of the same
    // slot must be refused without dispatching: if both ran, the
    // first success would finish the journal entry and the second
    // attempt's lost response would leave a stale mark whose next
    // tap mints a new key and duplicates the effect (report /
    // invite batch / phone SMS).
    func testCrossRunnerSameSlotDispatchRefusedWhileFirstInFlight() async throws {
        struct Payload: Encodable { let value: Int }
        let defaults = freshDefaults()
        let first = FormationMutationRunner(accountId: accountId, defaults: defaults)
        let second = FormationMutationRunner(accountId: accountId, defaults: defaults)
        let gate = ReviewGate()
        let script = ReviewScript()
        let slot = "safety_report_submit:\(partnerRef.uuidString.lowercased()):self"

        let firstTask = Task { @MainActor in
            try await first.performMutation(
                slot: slot, payload: Payload(value: 1),
                isEpochCurrent: { true }) { _ in
                _ = script.attempt("dispatch")
                await gate.hold()
                return 1
            }
        }
        for _ in 0..<1000 where !(await gate.isWaiting) { await Task.yield() }
        let gateReached = await gate.isWaiting
        XCTAssertTrue(gateReached)

        do {
            _ = try await second.performMutation(
                slot: slot, payload: Payload(value: 1),
                isEpochCurrent: { true }) { _ in
                _ = script.attempt("dispatch")
                return 2
            }
            XCTFail("concurrent same-slot dispatch must be refused")
        } catch let failure as FormationFailure {
            XCTAssertEqual(failure, .invalidState)
        }
        XCTAssertEqual(script.count("dispatch"), 1,
                       "the refused attempt must not dispatch")

        await gate.release()
        let firstValue = try await firstTask.value
        XCTAssertEqual(firstValue, 1)

        // After the first dispatch confirms, the slot is free again.
        let third = try await second.performMutation(
            slot: slot, payload: Payload(value: 1),
            isEpochCurrent: { true }) { _ in 3 }
        XCTAssertEqual(third, 3)
    }

    // P1 (privacy): the pending-action block retry carries no
    // teamId (journal slot reconstruction). Its success must still
    // evict the dissolved team and every waiting row locally, so a
    // transient refresh failure cannot leave the blocked relation
    // on screen (waiting DTOs carry no userRef to filter by).
    func testPendingBlockRetryEvictsTeamAndWaitingWhenRefreshFails() async throws {
        let script = ReviewScript()
        let store = try makeStore(defaults: freshDefaults()) { request in
            switch request.url?.path {
            case "/rest/v1/rpc/safety_block":
                return try reviewHTTP(request, 200, self.blockJSON)
            case "/rest/v1/rpc/my_teams":
                if script.attempt("teams") == 1 {
                    return try reviewHTTP(request, 200,
                                          self.myTeamsJSON(withTeam: true))
                }
                throw FoundationAPIError.transientTransport
            case "/rest/v1/rpc/invite_my_waiting":
                if script.attempt("waiting") == 1 {
                    return try reviewHTTP(request, 200,
                                          self.waitingJSON(withRow: true))
                }
                throw FoundationAPIError.transientTransport
            default:
                if let response = try self.hydration(request) { return response }
                return try reviewHTTP(request, 404,
                    #"{"code":"PT404","message":"RESOURCE_NOT_FOUND"}"#)
            }
        }
        await store.refresh()
        await store.flow.refreshWaiting()
        XCTAssertEqual(store.activeTeams.count, 1)
        XCTAssertEqual(store.flow.waitingAcceptances.count, 1)

        // Pending-action retry shape: teamId is nil.
        _ = try await store.flow.blockUser(targetUserRef: partnerRef,
                                           teamId: nil)
        XCTAssertTrue(store.activeTeams.isEmpty,
                      "dissolved team must not survive a failed refresh")
        XCTAssertTrue(store.flow.waitingAcceptances.isEmpty,
                      "waiting rows must not survive a failed refresh")
        XCTAssertNotNil(store.flow.waitingFailure)
    }

    // P1 (privacy): a Home refresh that started before the block
    // carries a pre-block snapshot. Its late apply must not
    // resurrect the evicted team when the queued follow-up refresh
    // then fails transiently.
    func testLateHomeRefreshDoesNotResurrectBlockedTeam() async throws {
        let script = ReviewScript()
        let gate = ReviewGate()
        let store = try makeStore(defaults: freshDefaults()) { request in
            switch request.url?.path {
            case "/rest/v1/rpc/safety_block":
                return try reviewHTTP(request, 200, self.blockJSON)
            case "/rest/v1/rpc/my_teams":
                switch script.attempt("teams") {
                case 1:
                    return try reviewHTTP(request, 200,
                                          self.myTeamsJSON(withTeam: true))
                case 2:
                    await gate.hold()
                    return try reviewHTTP(request, 200,
                                          self.myTeamsJSON(withTeam: true))
                default:
                    throw FoundationAPIError.transientTransport
                }
            case "/rest/v1/rpc/invite_my_waiting":
                return try reviewHTTP(request, 200,
                                      self.waitingJSON(withRow: false))
            default:
                if let response = try self.hydration(request) { return response }
                return try reviewHTTP(request, 404,
                    #"{"code":"PT404","message":"RESOURCE_NOT_FOUND"}"#)
            }
        }
        await store.refresh()
        XCTAssertEqual(store.activeTeams.count, 1)

        let refreshTask = Task { @MainActor in await store.refresh() }
        for _ in 0..<1000 where !(await gate.isWaiting) { await Task.yield() }
        let gateReached = await gate.isWaiting
        XCTAssertTrue(gateReached)

        let blockTask = Task { @MainActor in
            try await store.flow.blockUser(targetUserRef: partnerRef,
                                           teamId: teamId)
        }
        // Wait until the confirmed block evicted the team locally;
        // its follow-up refresh is queued behind the gated one.
        for _ in 0..<1000 where !store.activeTeams.isEmpty {
            await Task.yield()
        }
        XCTAssertTrue(store.activeTeams.isEmpty)

        await gate.release()
        _ = try await blockTask.value
        await refreshTask.value
        XCTAssertTrue(store.activeTeams.isEmpty,
                      "pre-block snapshot must not resurrect the team")
    }

    // P1 (privacy, re-review): pending-action block retry during
    // the initial Home refresh, before any team row is loaded, so
    // no teamId can be resolved locally. The partner tombstone
    // must still stop the pre-block snapshot from resurrecting
    // the dissolved team when the follow-up refresh fails.
    func testPendingBlockDuringInitialRefreshDoesNotResurrectTeam() async throws {
        let script = ReviewScript()
        let gate = ReviewGate()
        let store = try makeStore(defaults: freshDefaults()) { request in
            switch request.url?.path {
            case "/rest/v1/rpc/safety_block":
                _ = script.attempt("block")
                return try reviewHTTP(request, 200, self.blockJSON)
            case "/rest/v1/rpc/my_teams":
                switch script.attempt("teams") {
                case 1:
                    await gate.hold()
                    return try reviewHTTP(request, 200,
                                          self.myTeamsJSON(withTeam: true))
                default:
                    throw FoundationAPIError.transientTransport
                }
            case "/rest/v1/rpc/invite_my_waiting":
                return try reviewHTTP(request, 200,
                                      self.waitingJSON(withRow: false))
            default:
                if let response = try self.hydration(request) { return response }
                return try reviewHTTP(request, 404,
                    #"{"code":"PT404","message":"RESOURCE_NOT_FOUND"}"#)
            }
        }
        let refreshTask = Task { @MainActor in await store.refresh() }
        for _ in 0..<1000 where !(await gate.isWaiting) { await Task.yield() }
        let gateReached = await gate.isWaiting
        XCTAssertTrue(gateReached)
        XCTAssertTrue(store.activeTeams.isEmpty, "team not loaded yet")

        let blockTask = Task { @MainActor in
            try await store.flow.blockUser(targetUserRef: partnerRef,
                                           teamId: nil)
        }
        // Wait until the confirmed block's local eviction ran
        // (hasLoadedWaiting flips there); its follow-up refresh
        // queues behind the gated initial refresh.
        for _ in 0..<10000 where !store.flow.hasLoadedWaiting {
            await Task.yield()
        }
        XCTAssertTrue(store.flow.hasLoadedWaiting)
        await gate.release()
        _ = try await blockTask.value
        await refreshTask.value
        XCTAssertTrue(store.activeTeams.isEmpty,
                      "pre-block snapshot must not resurrect the team")
    }

    // P1 (privacy): a confirmed general team leave evicts the team
    // locally like a block does; a transient refresh failure must
    // not leave the dissolved team (and partner photo) on screen.
    func testLeaveEvictsTeamWhenRefreshFails() async throws {
        let script = ReviewScript()
        let store = try makeStore(defaults: freshDefaults()) { request in
            switch request.url?.path {
            case "/rest/v1/rpc/team_leave":
                return try reviewHTTP(request, 200, """
                {"data":{"team":{"teamId":"\(self.teamId.uuidString)",
                "state":"disbanded","disbandedAt":"2026-12-23T02:00:00+00:00"},
                "myActiveTeamCount":0,
                "preserved":{"groupIds":[],"appointmentIds":[]}}}
                """)
            case "/rest/v1/rpc/my_teams":
                if script.attempt("teams") == 1 {
                    return try reviewHTTP(request, 200,
                                          self.myTeamsJSON(withTeam: true))
                }
                throw FoundationAPIError.transientTransport
            case "/rest/v1/rpc/invite_my_waiting":
                return try reviewHTTP(request, 200,
                                      self.waitingJSON(withRow: false))
            default:
                if let response = try self.hydration(request) { return response }
                return try reviewHTTP(request, 404,
                    #"{"code":"PT404","message":"RESOURCE_NOT_FOUND"}"#)
            }
        }
        await store.refresh()
        XCTAssertEqual(store.activeTeams.count, 1)
        _ = try await store.flow.leaveTeam(teamId: teamId)
        XCTAssertTrue(store.activeTeams.isEmpty,
                      "left team must not survive a failed refresh")
    }

    // P1 (journal): an unconfirmed condition save whose slots have
    // passed must stay identically re-enterable. The fresh picker
    // horizon is the next 31 days; with an unknown outcome the
    // choices extend past/future and always include draft days.
    func testConditionDayChoicesCoverUnknownOutcomeReentry() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Seoul")!
        let today = calendar.date(
            from: DateComponents(year: 2026, month: 12, day: 23, hour: 12))!
        let fresh = ServerConditionView.dayChoices(
            today: today, includeOutOfHorizon: false, extraDays: [])
        XCTAssertEqual(fresh.first, "2026-12-23")
        XCTAssertEqual(fresh.count, 31)
        XCTAssertFalse(fresh.contains("2026-12-22"))

        let retry = ServerConditionView.dayChoices(
            today: today, includeOutOfHorizon: true,
            extraDays: ["2027-06-01"])
        XCTAssertTrue(retry.contains("2026-12-22"),
                      "past original date must be re-enterable")
        XCTAssertTrue(retry.contains("2027-06-01"))
        XCTAssertEqual(retry, retry.sorted())
        XCTAssertEqual(Set(retry).count, retry.count)
    }

    // P1 (integration): at the 4-team limit the invite-create
    // surface stays reachable (limitWarning path + unknown-outcome
    // retry entry). Render smoke at the limit; the card is no
    // longer gated on canAddTeam.
    func testHomeRendersAtTeamLimit() async throws {
        let teams = (0..<4).map { index in
            """
            {"teamId":"11111111-1111-4111-8111-11111111111\(index)",
            "state":"active","stage":"active","revision":1,
            "createdAt":"2026-12-23T00:00:00+00:00",
            "partnerUserRef":"bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbb\(index)",
            "partnerSummary":{"nickname":"지우\(index)","photoRef":null},
            "conditionState":null,"conditionVersion":null}
            """
        }.joined(separator: ",")
        let store = try makeStore(defaults: freshDefaults()) { request in
            switch request.url?.path {
            case "/rest/v1/rpc/my_teams":
                return try reviewHTTP(request, 200, """
                {"data":{"teams":[\(teams)],"activeCount":4,"limit":4,
                "waitingChoiceCount":0,"waitingSelectionCount":0}}
                """)
            case "/rest/v1/rpc/invite_my_waiting":
                return try reviewHTTP(request, 200,
                                      self.waitingJSON(withRow: false))
            default:
                if let response = try self.hydration(request) { return response }
                return try reviewHTTP(request, 404,
                    #"{"code":"PT404","message":"RESOURCE_NOT_FOUND"}"#)
            }
        }
        await store.refresh()
        XCTAssertEqual(store.activeCount, 4)
        XCTAssertFalse(store.canAddTeam)
        let view = ServerHomeView(
            store: store, profile: nil, capability: nil, myPhoto: nil,
            onEditProfile: {}, onToggleDisclosure: { _ in },
            onSignOut: {}, onWithdraw: {})
        let renderer = ImageRenderer(
            content: view.frame(width: 390, height: 844))
        renderer.scale = 1
        XCTAssertNotNil(renderer.cgImage)
    }
}
