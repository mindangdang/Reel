import Foundation
import SwiftUI
import UIKit
import XCTest
@testable import Reel

// R2-E-1b invitation/team flow tests (mock transport). These pin the
// journal consumption contract (PR #102), waiting restore, and Q3;
// they are not HTTP, simulator E2E, or provider evidence.

private final class FlowRequestBox: @unchecked Sendable {
    private let lock = NSLock()
    private var requests: [URLRequest] = []
    func append(_ request: URLRequest) { lock.withLock { requests.append(request) } }
    var all: [URLRequest] { lock.withLock { requests } }
    func paths() -> [String] { all.compactMap { $0.url?.path } }
    func body(of request: URLRequest) -> [String: Any] {
        guard let data = request.httpBody,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return [:] }
        return object
    }
    func keys(forPath path: String) -> [String] {
        all.filter { $0.url?.path == path }.compactMap {
            let body = body(of: $0)
            return (body["p_idempotency_key"] as? String)
                ?? (body["idempotencyKey"] as? String)
        }
    }
}

private final class FlowScript: @unchecked Sendable {
    private let lock = NSLock()
    private var counts: [String: Int] = [:]
    /// Returns the 1-based attempt number for a path.
    func attempt(_ path: String) -> Int {
        lock.withLock {
            counts[path, default: 0] += 1
            return counts[path]!
        }
    }
}

private func flowHTTP(_ request: URLRequest, _ status: Int = 200,
                      _ json: String) throws -> (Data, URLResponse) {
    (Data(json.utf8),
     try XCTUnwrap(HTTPURLResponse(url: XCTUnwrap(request.url), statusCode: status,
                                   httpVersion: nil, headerFields: nil)))
}

@MainActor
final class FormationFlowTests: XCTestCase {
    private nonisolated let accountId = UUID(uuidString: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa")!
    private nonisolated let teamId = UUID(uuidString: "11111111-1111-4111-8111-111111111111")!
    private nonisolated let batchId = UUID(uuidString: "22222222-2222-4222-8222-222222222222")!
    private nonisolated let batch2Id = UUID(uuidString: "22222222-2222-4222-8222-222222222223")!
    private nonisolated let acceptanceId = UUID(uuidString: "66666666-6666-4666-8666-666666666666")!
    private nonisolated let invitationId = UUID(uuidString: "77777777-7777-4777-8777-777777777777")!
    private nonisolated let tokenA = String(repeating: "a", count: 64)
    private nonisolated let tokenB = String(repeating: "b", count: 64)

    private func makeStore(
        defaults: UserDefaults,
        account: UUID? = nil,
        handler: @escaping @Sendable (URLRequest) async throws -> (Data, URLResponse)
    ) throws -> FormationHomeStore {
        let environment = try FoundationAPIEnvironment(
            baseURL: XCTUnwrap(URL(string: "http://127.0.0.1:55321")),
            publicKey: "sb_publishable_mock")
        let api = FormationAPI(
            client: FoundationAPIClient(environment: environment, transport: handler),
            tokenProvider: { "synthetic-token" })
        return FormationHomeStore(api: api, accountId: account ?? accountId,
                                  defaults: defaults)
    }

    private func freshDefaults() -> UserDefaults {
        UserDefaults(suiteName: "reel.tests.flow.\(UUID())")!
    }

    private nonisolated func acceptanceJSON(state: String = "waiting",
                                batch: UUID? = nil) -> String {
        """
        {"data":{"acceptanceId":"\(acceptanceId.uuidString)",
        "inviteBatchId":"\((batch ?? batchId).uuidString)",
        "invitationId":"\(invitationId.uuidString)","state":"\(state)","revision":1,
        "respondedAt":"2026-12-23T00:00:00+00:00",
        "waitExpiresAt":"2026-12-30T00:00:00+00:00","terminalAt":null,"teamId":null,
        "inviterProfileSummary":{"nickname":"지우","photoRef":null},
        "accepterProfileSummary":{"nickname":"나","photoRef":null},
        "counterpartyProfileSummary":{"nickname":"지우","photoRef":null}}}
        """
    }

    /// Minimal .016 waiting projection row (no invitation/revision/
    /// terminal/account-id fields, exactly as the server sends).
    private nonisolated func waitingRowJSON(
        acceptance: UUID? = nil, batch: UUID? = nil,
        state: String = "waiting", nickname: String = "지우"
    ) -> String {
        """
        {"acceptanceId":"\((acceptance ?? acceptanceId).uuidString)",
        "inviteBatchId":"\((batch ?? batchId).uuidString)","state":"\(state)",
        "respondedAt":"2026-12-23T00:00:00+00:00",
        "waitExpiresAt":"2026-12-30T00:00:00+00:00",
        "counterpartyProfileSummary":{"nickname":"\(nickname)","photoRef":null}}
        """
    }

    private nonisolated func myWaitingJSON(rows: [String] = []) -> String {
        "{\"data\":{\"acceptances\":[\(rows.joined(separator: ","))]}}"
    }

    private nonisolated func myTeamsJSON(waitingSelection: Int = 0) -> String {
        """
        {"data":{"teams":[],"activeCount":0,"limit":4,
        "waitingChoiceCount":0,"waitingSelectionCount":\(waitingSelection)}}
        """
    }

    /// Home hydration endpoints that every flow action refreshes.
    private nonisolated func hydration(_ request: URLRequest,
                           waitingSelection: Int = 0) throws -> (Data, URLResponse)? {
        switch request.url?.path {
        case "/rest/v1/rpc/my_teams":
            return try flowHTTP(request, 200, myTeamsJSON(waitingSelection: waitingSelection))
        case "/rest/v1/rpc/invite_batches":
            return try flowHTTP(request, 200, #"{"data":{"batches":[]}}"#)
        case "/rest/v1/rpc/formation_inbox_list":
            return try flowHTTP(request, 200, #"{"data":{"events":[]}}"#)
        default:
            return nil
        }
    }

    // E1B-01: create_link unknown outcome keeps the key; the replay
    // returns reissueRequired instead of a second batch/link.
    func testCreateLinkUnknownOutcomeRetrySameKeyReissue() async throws {
        let box = FlowRequestBox()
        let script = FlowScript()
        let defaults = freshDefaults()
        let store = try makeStore(defaults: defaults) { request in
            box.append(request)
            if let response = try self.hydration(request) { return response }
            let attempt = script.attempt(request.url?.path ?? "")
            if attempt == 1 { throw FoundationAPIError.transientTransport }
            return try flowHTTP(request, 200, """
            {"data":{"inviteBatchId":"\(self.batchId.uuidString)",
            "invitationId":"\(self.invitationId.uuidString)","kind":"link","revision":1,
            "state":"open","targetRef":null,"expiresAt":"2026-12-30T00:00:00+00:00",
            "dispatchState":"queued","dispatchAttempt":0,"resendAvailableAt":null,
            "acceptanceId":null,"createdAt":"2026-12-23T00:00:00+00:00",
            "respondedAt":null,"linkUrl":null,"linkAvailable":false,
            "reissueRequired":true}}
            """)
        }
        do {
            _ = try await store.flow.createInviteLink()
            XCTFail("expected unknown outcome")
        } catch let failure as FormationFailure {
            XCTAssertEqual(failure, .unknownOutcome)
        }
        XCTAssertTrue(store.flow.hasUnknownOutcome(FormationFlowStore.Slot.createLink))
        XCTAssertTrue(MutationJournal(defaults: defaults, account: accountId)
            .pendingSlots().contains(FormationFlowStore.Slot.createLink))

        let replay = try await store.flow.createInviteLink()
        XCTAssertTrue(replay.reissueRequired)
        XCTAssertNil(replay.linkUrl)
        let keys = box.keys(forPath: "/functions/v1/invitation")
        XCTAssertEqual(keys.count, 2)
        XCTAssertEqual(keys[0], keys[1])
        XCTAssertFalse(store.flow.hasUnknownOutcome(FormationFlowStore.Slot.createLink))
        XCTAssertTrue(MutationJournal(defaults: defaults, account: accountId)
            .pendingSlots().isEmpty)
    }

    // E1B-02: phone payload is canonical (sorted, normalized); a
    // changed payload while unknown is refused without dispatch.
    func testSendPhonesCanonicalPayloadAndLockedEdit() async throws {
        let box = FlowRequestBox()
        let script = FlowScript()
        let store = try makeStore(defaults: freshDefaults()) { request in
            box.append(request)
            if let response = try self.hydration(request) { return response }
            let attempt = script.attempt(request.url?.path ?? "")
            if attempt == 1 { throw FoundationAPIError.transientTransport }
            return try flowHTTP(request, 200, """
            {"data":{"inviteBatchId":"\(self.batchId.uuidString)","results":[]}}
            """)
        }
        do {
            _ = try await store.flow.sendPhoneInvites(
                phones: ["010-2222-3333", "+82 10-1111-2222"])
            XCTFail("expected unknown outcome")
        } catch let failure as FormationFailure {
            XCTAssertEqual(failure, .unknownOutcome)
        }
        let dispatched = box.paths().filter { $0 == "/functions/v1/invitation" }.count
        do {
            _ = try await store.flow.sendPhoneInvites(phones: ["010-9999-8888"])
            XCTFail("changed payload must be refused")
        } catch FormationFlowError.payloadMismatch {
            // Local refusal before dispatch: the journal digest does
            // not match, so nothing is sent and the fields stay
            // editable for identical re-entry (run() pre-check).
        }
        XCTAssertEqual(box.paths().filter { $0 == "/functions/v1/invitation" }.count,
                       dispatched, "payload change must not dispatch")

        // Same intent in another order/format reuses the key.
        _ = try await store.flow.sendPhoneInvites(
            phones: ["01011112222", "01022223333"])
        let keys = box.keys(forPath: "/functions/v1/invitation")
        XCTAssertEqual(keys.count, 2)
        XCTAssertEqual(keys[0], keys[1])
        let targets = box.body(of: box.all.last { $0.url?.path == "/functions/v1/invitation" }!)
        let phones = (targets["targets"] as? [[String: Any]])?
            .compactMap { $0["phone_e164"] as? String }
        XCTAssertEqual(phones, ["+821011112222", "+821022223333"])
    }

    // E1B-03 (.016): accept restores from the server projection
    // alone — relaunch/re-login on the same defaults and a brand
    // new device with empty defaults both rediscover the wait, no
    // local waiting cache is written or read, the token never
    // persists, and withdraw removes the row.
    func testWaitingRestoreAcrossStoresAndTokenNotPersisted() async throws {
        let defaults = freshDefaults()
        let script = FlowScript()
        let handler: @Sendable (URLRequest) async throws -> (Data, URLResponse) = { request in
            if let response = try self.hydration(request, waitingSelection: 1) {
                return response
            }
            switch request.url?.path {
            case "/rest/v1/rpc/invite_respond":
                return try flowHTTP(request, 200, self.acceptanceJSON())
            case "/rest/v1/rpc/invite_my_waiting":
                // The withdraw refresh is the fourth list read.
                let attempt = script.attempt(request.url!.path)
                return try flowHTTP(request, 200, self.myWaitingJSON(
                    rows: attempt >= 4 ? [] : [self.waitingRowJSON()]))
            case "/rest/v1/rpc/invite_withdraw":
                return try flowHTTP(request, 200, self.acceptanceJSON(state: "withdrawn"))
            default:
                return try flowHTTP(request, 404,
                                    #"{"code":"PT404","message":"RESOURCE_NOT_FOUND"}"#)
            }
        }
        let store = try makeStore(defaults: defaults, handler: handler)
        let accepted = try await store.flow.respond(token: tokenA, action: .accept)
        XCTAssertEqual(accepted.state, .waiting)
        XCTAssertEqual(store.flow.knownWaitingCount, 1)
        XCTAssertTrue(store.flow.hasLoadedWaiting)
        XCTAssertNil(store.flow.waitingFailure)

        // Journal must not contain the raw token, and no waiting
        // cache key is written any more.
        let slot = FormationFlowStore.Slot.respond(token: tokenA)
        XCTAssertFalse(slot.contains(tokenA))
        for key in defaults.dictionaryRepresentation().keys {
            let value = String(describing: defaults.object(forKey: key) ?? "")
            XCTAssertFalse(value.contains(tokenA), "token leaked into defaults key \(key)")
            XCTAssertFalse(key.hasPrefix("reel.foundation.waiting."),
                           "waiting cache must not be written: \(key)")
        }

        // Relaunch / re-login: new store, same account + defaults.
        let relaunched = try makeStore(defaults: defaults, handler: handler)
        await relaunched.refresh()
        await relaunched.flow.refreshWaiting()
        XCTAssertEqual(relaunched.flow.knownWaitingCount, 1)
        XCTAssertEqual(relaunched.flow.waitingAcceptances.first?.inviteBatchId, batchId)
        XCTAssertNil(relaunched.flow.waitingFailure)

        // New device: empty defaults, same account. The server
        // projection alone restores the wait and its withdraw.
        let newDevice = try makeStore(defaults: freshDefaults(), handler: handler)
        await newDevice.refresh()
        await newDevice.flow.refreshWaiting()
        XCTAssertEqual(newDevice.flow.knownWaitingCount, 1)
        XCTAssertEqual(newDevice.flow.waitingAcceptances.first?.acceptanceId, acceptanceId)

        let waiting = try XCTUnwrap(newDevice.flow.waitingAcceptances.first)
        _ = try await newDevice.flow.withdraw(waiting)
        XCTAssertEqual(newDevice.flow.knownWaitingCount, 0)
        XCTAssertTrue(newDevice.flow.hasLoadedWaiting)
    }

    // E1B-04 (.016): a legacy local waiting cache is ignored (the
    // batch it names is never queried), and a transient list
    // failure surfaces failure + retry state instead of a gap or
    // fabricated empty set; the retry then restores from server.
    func testWaitingFailureSurfacedAndLegacyCacheIgnored() async throws {
        let box = FlowRequestBox()
        let script = FlowScript()
        let defaults = freshDefaults()
        defaults.set([batch2Id.uuidString],
                     forKey: "reel.foundation.waiting." + accountId.uuidString)
        let store = try makeStore(defaults: defaults) { request in
            box.append(request)
            if let response = try self.hydration(request, waitingSelection: 1) {
                return response
            }
            switch request.url?.path {
            case "/rest/v1/rpc/invite_my_waiting":
                if script.attempt(request.url!.path) == 1 {
                    throw FoundationAPIError.transientTransport
                }
                return try flowHTTP(request, 200,
                                    self.myWaitingJSON(rows: [self.waitingRowJSON()]))
            default:
                return try flowHTTP(request, 404,
                                    #"{"code":"PT404","message":"RESOURCE_NOT_FOUND"}"#)
            }
        }
        await store.refresh()
        await store.flow.refreshWaiting()
        XCTAssertEqual(store.waitingSelectionCount, 1)
        XCTAssertEqual(store.flow.knownWaitingCount, 0)
        XCTAssertNotNil(store.flow.waitingFailure,
                        "transient failure must be visible, not an empty set")
        XCTAssertFalse(store.flow.hasLoadedWaiting)
        XCTAssertFalse(box.paths().contains("/rest/v1/rpc/invite_wait_status"),
                       "legacy cache batch must never be queried")

        await store.flow.refreshWaiting()
        XCTAssertEqual(store.flow.knownWaitingCount, 1)
        XCTAssertEqual(store.flow.waitingAcceptances.first?.inviteBatchId, batchId)
        XCTAssertNil(store.flow.waitingFailure)
        XCTAssertTrue(store.flow.hasLoadedWaiting)
    }

    // E1B-05 (Q3): declining another invitation keeps the existing
    // waiting acceptance and selection rights.
    func testDeclineWhileWaitingKeepsWaiting() async throws {
        let defaults = freshDefaults()
        let store = try makeStore(defaults: defaults) { request in
            if let response = try self.hydration(request, waitingSelection: 1) {
                return response
            }
            switch request.url?.path {
            case "/rest/v1/rpc/invite_respond":
                let body = FlowRequestBox().body(of: request)
                if (body["p_action"] as? String) == "decline" {
                    return try flowHTTP(request, 200,
                                        self.acceptanceJSON(state: "declined",
                                                            batch: self.batch2Id))
                }
                return try flowHTTP(request, 200, self.acceptanceJSON())
            case "/rest/v1/rpc/invite_my_waiting":
                return try flowHTTP(request, 200,
                                    self.myWaitingJSON(rows: [self.waitingRowJSON()]))
            default:
                return try flowHTTP(request, 404,
                                    #"{"code":"PT404","message":"RESOURCE_NOT_FOUND"}"#)
            }
        }
        _ = try await store.flow.respond(token: tokenA, action: .accept)
        XCTAssertEqual(store.flow.knownWaitingCount, 1)
        let declined = try await store.flow.respond(token: tokenB, action: .decline)
        XCTAssertEqual(declined.state, .declined)
        XCTAssertEqual(store.flow.knownWaitingCount, 1,
                       "decline must not end the existing waiting (Q3)")
        XCTAssertEqual(store.flow.waitingAcceptances.first?.inviteBatchId, batchId)
    }

    // E1B-06: choose retry rejection (capability before receipt)
    // retains the journal; only the successful replay finishes it.
    func testChooseRetryRejectionRetainsJournalUntilReplay() async throws {
        let box = FlowRequestBox()
        let script = FlowScript()
        let defaults = freshDefaults()
        let store = try makeStore(defaults: defaults) { request in
            box.append(request)
            if let response = try self.hydration(request) { return response }
            switch request.url?.path {
            case "/rest/v1/rpc/team_choose_teammate":
                switch script.attempt(request.url!.path) {
                case 1: throw FoundationAPIError.transientTransport
                case 2:
                    return try flowHTTP(request, 403,
                                        #"{"code":"PT403","message":"ACCOUNT_RESTRICTED"}"#)
                default:
                    return try flowHTTP(request, 200, """
                    {"data":{"team":{"teamId":"\(self.teamId.uuidString)",
                    "state":"active","revision":1,
                    "createdAt":"2026-12-23T00:00:00+00:00",
                    "sourceBatchId":"\(self.batchId.uuidString)",
                    "sourceAcceptanceId":"\(self.acceptanceId.uuidString)",
                    "members":[],"partnerProfileSummary":{"nickname":"지우","photoRef":null},
                    "teamProfile":null,"teamCondition":null,"disbandedAt":null},
                    "myActiveTeamCount":1}}
                    """)
                }
            case "/rest/v1/rpc/invite_acceptances":
                return try flowHTTP(request, 200, #"{"data":{"acceptances":[]}}"#)
            default:
                return try flowHTTP(request, 404,
                                    #"{"code":"PT404","message":"RESOURCE_NOT_FOUND"}"#)
            }
        }
        let slot = FormationFlowStore.Slot.choose(acceptanceId)
        do {
            _ = try await store.flow.choose(batchId: batchId, acceptanceId: acceptanceId)
            XCTFail("expected unknown outcome")
        } catch let failure as FormationFailure {
            XCTAssertEqual(failure, .unknownOutcome)
        }
        do {
            _ = try await store.flow.choose(batchId: batchId, acceptanceId: acceptanceId)
            XCTFail("expected restricted rejection")
        } catch let failure as FormationFailure {
            XCTAssertEqual(failure, .accountRestricted)
        }
        XCTAssertTrue(store.flow.hasUnknownOutcome(slot),
                      "retry rejection must not confirm the original intent")
        XCTAssertTrue(MutationJournal(defaults: defaults, account: accountId)
            .pendingSlots().contains(slot))

        let chosen = try await store.flow.choose(batchId: batchId,
                                                 acceptanceId: acceptanceId)
        XCTAssertEqual(chosen.team.teamId, teamId)
        let keys = box.keys(forPath: "/rest/v1/rpc/team_choose_teammate")
        XCTAssertEqual(keys.count, 3)
        XCTAssertEqual(Set(keys).count, 1, "every retry reuses the original key")
        XCTAssertTrue(MutationJournal(defaults: defaults, account: accountId)
            .pendingSlots().isEmpty)
    }

    // E1B-07: team profile CAS reconciliation finishes the journal
    // only when the reload revision proves the original dispatch can
    // no longer apply; an unchanged revision keeps it locked.
    func testTeamProfileCASReconciliation() async throws {
        let script = FlowScript()
        let defaults = freshDefaults()
        let store = try makeStore(defaults: defaults) { request in
            if let response = try self.hydration(request) { return response }
            switch request.url?.path {
            case "/rest/v1/rpc/team_profile_save":
                throw FoundationAPIError.transientTransport
            case "/rest/v1/rpc/team_detail":
                // First reload: revision unchanged (0). Second: moved.
                let revision = script.attempt(request.url!.path) == 1 ? 0 : 2
                let profile = revision == 0 ? "null" : """
                {"name":"상대 팀","intro":null,"revision":2,
                "updatedBy":"\(self.invitationId.uuidString)",
                "updatedAt":"2026-12-23T01:00:00+00:00"}
                """
                return try flowHTTP(request, 200, """
                {"data":{"team":{"teamId":"\(self.teamId.uuidString)","state":"active",
                "revision":1,"createdAt":"2026-12-23T00:00:00+00:00",
                "sourceBatchId":null,"sourceAcceptanceId":null,"members":[],
                "partnerProfileSummary":{"nickname":"지우","photoRef":null},
                "teamProfile":\(profile),"teamCondition":null,"disbandedAt":null}}}
                """)
            default:
                return try flowHTTP(request, 404,
                                    #"{"code":"PT404","message":"RESOURCE_NOT_FOUND"}"#)
            }
        }
        let slot = FormationFlowStore.Slot.teamProfile(teamId)
        do {
            _ = try await store.flow.saveTeamProfile(
                teamId: teamId, name: "우리 팀", intro: nil, expectedRevision: 0)
            XCTFail("expected unknown outcome")
        } catch let failure as FormationFailure {
            XCTAssertEqual(failure, .unknownOutcome)
        }
        _ = try await store.flow.reconcileTeamProfile(
            teamId: teamId, name: "우리 팀", intro: nil, expectedRevision: 0)
        XCTAssertTrue(MutationJournal(defaults: defaults, account: accountId)
            .pendingSlots().contains(slot),
                      "unchanged revision: late commit could still land")
        _ = try await store.flow.reconcileTeamProfile(
            teamId: teamId, name: "우리 팀", intro: nil, expectedRevision: 0)
        XCTAssertTrue(MutationJournal(defaults: defaults, account: accountId)
            .pendingSlots().isEmpty,
                      "revision moved past CAS: original can no longer apply")
        XCTAssertFalse(store.flow.hasUnknownOutcome(slot))
    }

    // E1B-08: a locked manage slot refuses a different action without
    // dispatch; the original action replays with the same key.
    func testManageUnknownOutcomeProbeDoesNotDispatchWrongAction() async throws {
        let box = FlowRequestBox()
        let script = FlowScript()
        let store = try makeStore(defaults: freshDefaults()) { request in
            box.append(request)
            if let response = try self.hydration(request) { return response }
            let attempt = script.attempt(request.url?.path ?? "")
            if attempt == 1 { throw FoundationAPIError.transientTransport }
            return try flowHTTP(request, 200,
                                #"{"data":{"batches":[],"invitation":null,"linkUrl":null,"linkAvailable":false}}"#)
        }
        do {
            _ = try await store.flow.manage(action: .cancelInvitation, batchId: batchId,
                                            invitationId: invitationId,
                                            expectedRevision: nil)
            XCTFail("expected unknown outcome")
        } catch let failure as FormationFailure {
            XCTAssertEqual(failure, .unknownOutcome)
        }
        let dispatched = box.paths().filter { $0 == "/rest/v1/rpc/invite_manage" }.count
        do {
            _ = try await store.flow.manage(action: .resend, batchId: batchId,
                                            invitationId: invitationId,
                                            expectedRevision: nil)
            XCTFail("different action must be refused")
        } catch FormationFlowError.payloadMismatch {
            // Local refusal before dispatch: a different action under
            // an unconfirmed slot never reaches the server.
        }
        XCTAssertEqual(box.paths().filter { $0 == "/rest/v1/rpc/invite_manage" }.count,
                       dispatched)
        _ = try await store.flow.manage(action: .cancelInvitation, batchId: batchId,
                                        invitationId: invitationId,
                                        expectedRevision: nil)
        let keys = box.keys(forPath: "/rest/v1/rpc/invite_manage")
        XCTAssertEqual(keys.count, 2)
        XCTAssertEqual(keys[0], keys[1])
    }

    // E1B-09: leave unknown outcome retries with the same key and
    // finishes on the disbanded reprojection.
    func testLeaveUnknownOutcomeAndFreshRejection() async throws {
        let box = FlowRequestBox()
        let script = FlowScript()
        let defaults = freshDefaults()
        let store = try makeStore(defaults: defaults) { request in
            box.append(request)
            if let response = try self.hydration(request) { return response }
            switch script.attempt(request.url?.path ?? "") {
            case 1: throw FoundationAPIError.transientTransport
            default:
                return try flowHTTP(request, 200, """
                {"data":{"team":{"teamId":"\(self.teamId.uuidString)",
                "state":"disbanded","disbandedAt":"2026-12-23T02:00:00+00:00"},
                "myActiveTeamCount":0,
                "preserved":{"groupIds":[],"appointmentIds":[]}}}
                """)
            }
        }
        do {
            _ = try await store.flow.leaveTeam(teamId: teamId)
            XCTFail("expected unknown outcome")
        } catch let failure as FormationFailure {
            XCTAssertEqual(failure, .unknownOutcome)
        }
        let left = try await store.flow.leaveTeam(teamId: teamId)
        XCTAssertEqual(left.team.state, .disbanded)
        let keys = box.keys(forPath: "/rest/v1/rpc/team_leave")
        XCTAssertEqual(keys.count, 2)
        XCTAssertEqual(keys[0], keys[1])
        XCTAssertTrue(MutationJournal(defaults: defaults, account: accountId)
            .pendingSlots().isEmpty)
    }

    // E1B-10: member invite respond + preview shapes reach the
    // right endpoints; preview is anonymous (no user bearer).
    func testMemberRespondAndAnonymousPreview() async throws {
        let box = FlowRequestBox()
        let store = try makeStore(defaults: freshDefaults()) { request in
            box.append(request)
            if let response = try self.hydration(request, waitingSelection: 1) {
                return response
            }
            switch request.url?.path {
            case "/rest/v1/rpc/invite_preview":
                return try flowHTTP(request, 200, """
                {"data":{"inviterNickname":"지우","state":"valid",
                "isTeamFormationInvite":true,
                "expiresAt":"2026-12-30T00:00:00+00:00"}}
                """)
            case "/rest/v1/rpc/invite_respond_member":
                return try flowHTTP(request, 200, self.acceptanceJSON())
            case "/rest/v1/rpc/invite_my_waiting":
                return try flowHTTP(request, 200,
                                    self.myWaitingJSON(rows: [self.waitingRowJSON()]))
            default:
                return try flowHTTP(request, 404,
                                    #"{"code":"PT404","message":"RESOURCE_NOT_FOUND"}"#)
            }
        }
        let preview = try await store.flow.previewInvite(token: tokenA)
        XCTAssertEqual(preview.inviterNickname, "지우")
        let previewRequest = try XCTUnwrap(box.all.first {
            $0.url?.path == "/rest/v1/rpc/invite_preview"
        })
        XCTAssertNotEqual(previewRequest.value(forHTTPHeaderField: "Authorization"),
                          "Bearer synthetic-token")

        let accepted = try await store.flow.respondMember(
            invitationId: invitationId, action: .accept)
        XCTAssertEqual(accepted.state, .waiting)
        XCTAssertEqual(store.flow.knownWaitingCount, 1)
    }

    // E1B-11: render smoke for the new screens (not visual proof).
    func testE1BScreensRender() async throws {
        let store = try makeStore(defaults: freshDefaults()) { request in
            if let response = try self.hydration(request) { return response }
            return try flowHTTP(request, 404,
                                #"{"code":"PT404","message":"RESOURCE_NOT_FOUND"}"#)
        }
        await store.refresh()
        let views: [AnyView] = [
            AnyView(NavigationStack { ServerInviteCreateView(store: store) }),
            AnyView(NavigationStack { ServerBatchView(store: store, batchId: batchId) }),
            AnyView(NavigationStack {
                ServerTeamDetailView(store: store, teamId: teamId, myPhoto: nil)
            }),
            AnyView(NavigationStack {
                ServerInviteRespondView(store: store, invitationId: invitationId)
            }),
        ]
        for view in views {
            assertFormationScreenRenders(view)
        }
    }

    // E1B-12 (review P1): a stale unknown mark with no journal entry
    // must not turn a retry tap into a different fresh action.
    // Digest identification dispatches nothing when no candidate
    // payload matches a pending intent.
    func testStaleMarkRetryDispatchesNothing() async throws {
        let box = FlowRequestBox()
        let store = try makeStore(defaults: freshDefaults()) { request in
            box.append(request)
            if let response = try self.hydration(request) { return response }
            return try flowHTTP(request, 200, self.acceptanceJSON())
        }
        store.mutations.seedUnknownOutcomes([
            FormationFlowStore.Slot.respond(token: tokenA),
            FormationFlowStore.Slot.manage(invitationId: invitationId, batchId: batchId),
        ])
        let respondResult = try await store.flow.retryRespond(token: tokenA)
        XCTAssertNil(respondResult)
        let manageResult = try await store.flow.retryManage(
            batchId: batchId, invitationId: invitationId)
        XCTAssertNil(manageResult)
        XCTAssertFalse(box.paths().contains("/rest/v1/rpc/invite_respond"))
        XCTAssertFalse(box.paths().contains("/rest/v1/rpc/invite_manage"))
        XCTAssertFalse(box.paths().contains("/functions/v1/invitation"))
        // The stale marks are cleared so the slots are not locked
        // for the rest of the session (review P1).
        XCTAssertFalse(store.mutations.hasUnknownOutcome(
            FormationFlowStore.Slot.respond(token: tokenA)))
        XCTAssertFalse(store.mutations.hasUnknownOutcome(
            FormationFlowStore.Slot.manage(invitationId: invitationId, batchId: batchId)))
        XCTAssertFalse(store.flow.hasUnknownOutcome(
            FormationFlowStore.Slot.respond(token: tokenA)))
    }

    // E1B-13 (review P1): after relaunch, an unknown profile save
    // with expectedRevision > 0 is identified by digest over
    // candidate revisions; a moved server revision reconciles it
    // without dispatch, and a different re-entry is refused locally.
    func testTeamProfileRelaunchRevisionIdentification() async throws {
        let box = FlowRequestBox()
        let defaults = freshDefaults()
        let handler: @Sendable (URLRequest) async throws -> (Data, URLResponse) = { request in
            box.append(request)
            if let response = try self.hydration(request) { return response }
            switch request.url?.path {
            case "/rest/v1/rpc/team_profile_save":
                throw FoundationAPIError.transientTransport
            case "/rest/v1/rpc/team_detail":
                return try flowHTTP(request, 200, """
                {"data":{"team":{"teamId":"\(self.teamId.uuidString)","state":"active",
                "revision":1,"createdAt":"2026-12-23T00:00:00+00:00",
                "sourceBatchId":null,"sourceAcceptanceId":null,"members":[],
                "partnerProfileSummary":{"nickname":"지우","photoRef":null},
                "teamProfile":{"name":"우리 팀","intro":null,"revision":3,
                "updatedBy":"\(self.invitationId.uuidString)",
                "updatedAt":"2026-12-23T01:00:00+00:00"},
                "teamCondition":null,"disbandedAt":null}}}
                """)
            default:
                return try flowHTTP(request, 404,
                                    #"{"code":"PT404","message":"RESOURCE_NOT_FOUND"}"#)
            }
        }
        let store = try makeStore(defaults: defaults, handler: handler)
        do {
            _ = try await store.flow.saveTeamProfile(
                teamId: teamId, name: "우리 팀", intro: nil, expectedRevision: 2)
            XCTFail("expected unknown outcome")
        } catch let failure as FormationFailure {
            XCTAssertEqual(failure, .unknownOutcome)
        }
        // Relaunch: only the digest survives; current revision is 3.
        let relaunched = try makeStore(defaults: defaults, handler: handler)
        do {
            _ = try await relaunched.flow.saveTeamProfile(
                teamId: teamId, name: "다른 팀", intro: nil, expectedRevision: 3)
            XCTFail("different re-entry must be refused locally")
        } catch FormationFlowError.payloadMismatch {
            // Expected: nothing dispatched, journal retained.
        }
        XCTAssertEqual(box.paths().filter { $0 == "/rest/v1/rpc/team_profile_save" }.count, 1)
        XCTAssertFalse(MutationJournal(defaults: defaults, account: accountId)
            .pendingSlots().isEmpty)

        let reconciled = try await relaunched.flow.saveTeamProfile(
            teamId: teamId, name: "우리 팀", intro: nil, expectedRevision: 3)
        XCTAssertEqual(reconciled.teamProfile?.revision, 3)
        XCTAssertEqual(box.paths().filter { $0 == "/rest/v1/rpc/team_profile_save" }.count, 1,
                       "CAS reconciliation must not dispatch")
        XCTAssertTrue(MutationJournal(defaults: defaults, account: accountId)
            .pendingSlots().isEmpty)
    }

    // E1B-14 (review P1): a deep-link token queued before login
    // survives signIn so the respond sheet can open at Home, and is
    // dropped on sign-out.
    func testDeepLinkTokenSurvivesSignIn() async throws {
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
                case "/auth/v1/logout":
                    data = Data("{}".utf8)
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
                case "/rest/v1/rpc/identity_end_session":
                    data = Data(#"{"data":{"revoked":true}}"#.utf8)
                default:
                    XCTFail("Unexpected path: " + path)
                    throw FoundationAPIError.invalidResponse
                }
                return (data, try XCTUnwrap(HTTPURLResponse(
                    url: XCTUnwrap(request.url), statusCode: 200,
                    httpVersion: nil, headerFields: nil)))
            },
            store: FlowMemoryStore(),
            defaults: freshDefaults())
        controller.queueInviteToken(
            from: try XCTUnwrap(URL(string: "reel://invite#invite_token=" + tokenA)))
        XCTAssertEqual(controller.pendingInviteToken, tokenA)
        controller.signIn(email: "synthetic@example.invalid", password: "synthetic")
        for _ in 0..<400 where controller.busy {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertFalse(controller.busy)
        XCTAssertEqual(controller.stage, .ready)
        XCTAssertEqual(controller.pendingInviteToken, tokenA,
                       "queued token must survive the login it preceded")
        controller.consumePendingInviteToken()
        XCTAssertNil(controller.pendingInviteToken)
    }
    // WR-01 (.016): multiple live waits restore together; a
    // non-waiting row is never shown as waiting even defensively.
    func testMultipleWaitingRestore() async throws {
        let acceptance2 = UUID(uuidString: "66666666-6666-4666-8666-666666666667")!
        let store = try makeStore(defaults: freshDefaults()) { request in
            if let response = try self.hydration(request, waitingSelection: 2) {
                return response
            }
            switch request.url?.path {
            case "/rest/v1/rpc/invite_my_waiting":
                return try flowHTTP(request, 200, self.myWaitingJSON(rows: [
                    self.waitingRowJSON(),
                    self.waitingRowJSON(acceptance: acceptance2, batch: self.batch2Id,
                                        nickname: "민수"),
                    self.waitingRowJSON(
                        acceptance: UUID(uuidString: "66666666-6666-4666-8666-666666666668")!,
                        batch: self.batch2Id, state: "selected"),
                ]))
            default:
                return try flowHTTP(request, 404,
                                    #"{"code":"PT404","message":"RESOURCE_NOT_FOUND"}"#)
            }
        }
        await store.flow.refreshWaiting()
        XCTAssertEqual(store.flow.knownWaitingCount, 2)
        XCTAssertEqual(Set(store.flow.waitingAcceptances.map(\.acceptanceId)),
                       [acceptanceId, acceptance2])
        XCTAssertNil(store.flow.waitingFailure)
    }

    // WR-02 (.016): selection, expiry and block all end the wait
    // server-side, so the next authoritative list is empty and the
    // row is removed (server exclusion itself is proven in
    // invitation-db; this pins the client removal on absence).
    func testWaitingRemovedWhenServerListEmpties() async throws {
        for _ in 0..<3 {
            let script = FlowScript()
            let store = try makeStore(defaults: freshDefaults()) { request in
                if let response = try self.hydration(request, waitingSelection: 1) {
                    return response
                }
                switch request.url?.path {
                case "/rest/v1/rpc/invite_my_waiting":
                    let attempt = script.attempt(request.url!.path)
                    return try flowHTTP(request, 200, self.myWaitingJSON(
                        rows: attempt == 1 ? [self.waitingRowJSON()] : []))
                default:
                    return try flowHTTP(request, 404,
                                        #"{"code":"PT404","message":"RESOURCE_NOT_FOUND"}"#)
                }
            }
            await store.flow.refreshWaiting()
            XCTAssertEqual(store.flow.knownWaitingCount, 1)
            await store.flow.refreshWaiting()
            XCTAssertEqual(store.flow.knownWaitingCount, 0)
            XCTAssertTrue(store.flow.hasLoadedWaiting)
            XCTAssertNil(store.flow.waitingFailure)
        }
    }

    // WR-03 (.016): a transient failure after a successful load
    // keeps the last server rows next to the failure; the retry
    // replaces them and clears it.
    func testWaitingTransientFailureKeepsRows() async throws {
        let script = FlowScript()
        let store = try makeStore(defaults: freshDefaults()) { request in
            if let response = try self.hydration(request, waitingSelection: 1) {
                return response
            }
            switch request.url?.path {
            case "/rest/v1/rpc/invite_my_waiting":
                if script.attempt(request.url!.path) == 2 {
                    throw FoundationAPIError.transientTransport
                }
                return try flowHTTP(request, 200,
                                    self.myWaitingJSON(rows: [self.waitingRowJSON()]))
            default:
                return try flowHTTP(request, 404,
                                    #"{"code":"PT404","message":"RESOURCE_NOT_FOUND"}"#)
            }
        }
        await store.flow.refreshWaiting()
        XCTAssertEqual(store.flow.knownWaitingCount, 1)
        await store.flow.refreshWaiting()
        XCTAssertEqual(store.flow.knownWaitingCount, 1,
                       "failure must not fabricate an empty set")
        XCTAssertNotNil(store.flow.waitingFailure)
        await store.flow.refreshWaiting()
        XCTAssertEqual(store.flow.knownWaitingCount, 1)
        XCTAssertNil(store.flow.waitingFailure)
    }

    // WR-04 (.016): account switch / logout never leaks the
    // previous account's waiting rows — purge clears them, a late
    // in-flight response is discarded by the generation guard, and
    // the next account sees only its own server projection.
    func testWaitingAccountSwitchIsolation() async throws {
        let otherAccount = UUID(uuidString: "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb")!
        let otherAcceptance = UUID(uuidString: "66666666-6666-4666-8666-666666666669")!
        let defaults = freshDefaults()
        let store = try makeStore(defaults: defaults) { request in
            if let response = try self.hydration(request, waitingSelection: 1) {
                return response
            }
            switch request.url?.path {
            case "/rest/v1/rpc/invite_my_waiting":
                return try flowHTTP(request, 200,
                                    self.myWaitingJSON(rows: [self.waitingRowJSON()]))
            default:
                return try flowHTTP(request, 404,
                                    #"{"code":"PT404","message":"RESOURCE_NOT_FOUND"}"#)
            }
        }
        await store.flow.refreshWaiting()
        XCTAssertEqual(store.flow.knownWaitingCount, 1)
        store.purge()
        XCTAssertEqual(store.flow.knownWaitingCount, 0)
        XCTAssertFalse(store.flow.hasLoadedWaiting)
        XCTAssertNil(store.flow.waitingFailure)

        // Late response after purge is discarded.
        let box = FlowRequestBox()
        let slow = try makeStore(defaults: defaults) { request in
            box.append(request)
            if let response = try self.hydration(request, waitingSelection: 1) {
                return response
            }
            try await Task.sleep(for: .milliseconds(100))
            return try flowHTTP(request, 200,
                                self.myWaitingJSON(rows: [self.waitingRowJSON()]))
        }
        let inFlight = Task { await slow.flow.refreshWaiting() }
        for _ in 0..<100
        where !box.paths().contains("/rest/v1/rpc/invite_my_waiting") {
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTAssertTrue(box.paths().contains("/rest/v1/rpc/invite_my_waiting"))
        slow.purge()
        await inFlight.value
        XCTAssertEqual(slow.flow.knownWaitingCount, 0,
                       "pre-purge response must not resurrect rows")
        XCTAssertFalse(slow.flow.hasLoadedWaiting)

        // Next account, same device defaults: only its own rows.
        let next = try makeStore(defaults: defaults, account: otherAccount) { request in
            if let response = try self.hydration(request, waitingSelection: 1) {
                return response
            }
            switch request.url?.path {
            case "/rest/v1/rpc/invite_my_waiting":
                return try flowHTTP(request, 200, self.myWaitingJSON(rows: [
                    self.waitingRowJSON(acceptance: otherAcceptance,
                                        batch: self.batch2Id, nickname: "다른계정"),
                ]))
            default:
                return try flowHTTP(request, 404,
                                    #"{"code":"PT404","message":"RESOURCE_NOT_FOUND"}"#)
            }
        }
        await next.flow.refreshWaiting()
        XCTAssertEqual(next.flow.waitingAcceptances.map(\.acceptanceId),
                       [otherAcceptance])
    }

    // WR-05 (.016 review): once a successful projection confirms
    // the wait ended, a later transient failure must not resurrect
    // the stale detail row (counterparty nickname/photo, withdraw
    // action). Before the first successful load the opened row
    // stays visible next to the failure.
    func testWaitingDetailRowNotResurrectedAfterEnded() async throws {
        let script = FlowScript()
        let store = try makeStore(defaults: freshDefaults()) { request in
            if let response = try self.hydration(request, waitingSelection: 1) {
                return response
            }
            switch request.url?.path {
            case "/rest/v1/rpc/invite_my_waiting":
                switch script.attempt(request.url!.path) {
                case 1:
                    return try flowHTTP(request, 200,
                                        self.myWaitingJSON(rows: [self.waitingRowJSON()]))
                case 2:
                    return try flowHTTP(request, 200, self.myWaitingJSON(rows: []))
                default:
                    throw FoundationAPIError.transientTransport
                }
            default:
                return try flowHTTP(request, 404,
                                    #"{"code":"PT404","message":"RESOURCE_NOT_FOUND"}"#)
            }
        }
        await store.flow.refreshWaiting()
        let opened = try XCTUnwrap(store.flow.waitingAcceptances.first)
        XCTAssertEqual(store.flow.waitingDetailRow(for: opened)?.acceptanceId,
                       acceptanceId)

        // Server confirms the wait ended: detail row is gone.
        await store.flow.refreshWaiting()
        XCTAssertEqual(store.flow.knownWaitingCount, 0)
        XCTAssertNil(store.flow.waitingDetailRow(for: opened))

        // A later transient failure keeps the failure visible but
        // never brings the ended row back.
        await store.flow.refreshWaiting()
        XCTAssertNotNil(store.flow.waitingFailure)
        XCTAssertNil(store.flow.waitingDetailRow(for: opened),
                     "ended wait must not resurrect on transient failure")

        // Before any successful load, the opened row is the detail.
        let fresh = try makeStore(defaults: freshDefaults()) { request in
            if let response = try self.hydration(request, waitingSelection: 1) {
                return response
            }
            throw FoundationAPIError.transientTransport
        }
        XCTAssertEqual(fresh.flow.waitingDetailRow(for: opened)?.acceptanceId,
                       acceptanceId)
        await fresh.flow.refreshWaiting()
        XCTAssertNotNil(fresh.flow.waitingFailure)
        XCTAssertFalse(fresh.flow.hasLoadedWaiting)
        XCTAssertEqual(fresh.flow.waitingDetailRow(for: opened)?.acceptanceId,
                       acceptanceId)
    }

}

private final class FlowMemoryStore: SessionStore, @unchecked Sendable {
    private let lock = NSLock()
    private var saved: AuthSession?
    func load() throws -> AuthSession? { lock.withLock { saved } }
    func save(_ session: AuthSession) throws { lock.withLock { saved = session } }
    func clear() throws { lock.withLock { saved = nil } }

}

// NavigationStack hosts UIKit controls. Render the live hierarchy so those
// controls have a SwiftUI update context during layout and drawing.
@MainActor
func assertFormationScreenRenders(_ view: AnyView, file: StaticString = #filePath, line: UInt = #line) {
    let bounds = CGRect(x: 0, y: 0, width: 390, height: 844)
    let host = UIHostingController(rootView: view.frame(width: bounds.width, height: bounds.height))
    let window = UIWindow(frame: bounds)
    window.rootViewController = host
    window.isHidden = false
    defer {
        window.isHidden = true
        window.rootViewController = nil
    }
    host.view.layoutIfNeeded()
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    let image = UIGraphicsImageRenderer(bounds: bounds, format: format).image { _ in
        XCTAssertTrue(host.view.drawHierarchy(in: bounds, afterScreenUpdates: true), file: file, line: line)
    }
    XCTAssertNotNil(image.cgImage, file: file, line: line)
}
