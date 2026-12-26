import Foundation
import XCTest
@testable import Reel

// Sprint 3 S3-B store/service tests. Demo/stub services pin
// client transitions (received interest shows the sender,
// mutual interest is not an accepted After, explicit accept
// creates the Friendship), stale guards and journal
// discipline; adapter tests pin the .025 Interest/After/
// Friendship wire shapes and the .027 friendship_list/
// detail/block shapes against a transport stub. None of
// this is backend, HTTP or Simulator E2E proof.

@MainActor
final class RelationshipFlowTests: XCTestCase {
    private let applicationId = UUID(
        uuidString: "11111111-1111-4111-8111-111111111111")!
    private let accountId = UUID(
        uuidString: "22222222-2222-4222-8222-222222222222")!

    private func makeStore(
        service: any RelationshipService
    ) -> RelationshipFlowStore {
        let fixed = UUID()
        let defaults = UserDefaults(
            suiteName: "reel.tests.relationship.\(UUID())")!
        return RelationshipFlowStore(
            runner: FormationMutationRunner(
                accountId: accountId, defaults: defaults),
            defaults: defaults, service: service,
            generation: { fixed })
    }

    func testReceivedInterestShowsSenderAndMutualIsDistinct()
        async throws {
        let store = makeStore(service: DemoRelationshipService())
        await store.refreshRelationship(applicationId: applicationId)
        let received = try XCTUnwrap(
            store.interests(applicationId: applicationId).value)
        XCTAssertEqual(received.count, 1)
        XCTAssertEqual(received.first?.direction, .received)
        XCTAssertEqual(received.first?.counterpartNickname, "지민")
        XCTAssertEqual(received.first?.mutual, false)
        // No After exists from a one-way interest.
        XCTAssertEqual(
            store.afterRequests(applicationId: applicationId)
                .value?.count, 0)

        let sent = try await store.sendInterest(
            applicationId: applicationId, recipientSlot: "a")
        XCTAssertTrue(sent.mutual)
        // Mutual interest alone still creates no After and
        // no Friendship.
        XCTAssertEqual(
            store.afterRequests(applicationId: applicationId)
                .value?.count, 0)
        await store.refreshFriendships()
        XCTAssertEqual(store.friendshipList.value?.count, 0)
    }

    func testAfterAcceptCreatesFriendshipChatConsentEnd()
        async throws {
        let store = makeStore(service: DemoRelationshipService())
        _ = try await store.sendInterest(
            applicationId: applicationId, recipientSlot: "a")
        let request = try await store.requestAfter(
            applicationId: applicationId, recipientSlot: "a")
        XCTAssertEqual(request.status, .requested)
        // Requested is not accepted: still no Friendship.
        await store.refreshFriendships()
        XCTAssertEqual(store.friendshipList.value?.count, 0)

        // Demo fixture decision path (the server only lets
        // the recipient accept; .025 DB tests pin that).
        let decided = try await store.decideAfter(
            applicationId: applicationId,
            afterRequestId: request.afterRequestId,
            decision: .accept)
        XCTAssertEqual(decided.status, .accepted)
        let friendshipId = try XCTUnwrap(decided.friendshipId)
        XCTAssertEqual(store.friendshipList.value?.count, 1)
        XCTAssertEqual(
            store.friendshipList.value?.first?.displayName, "지민")

        await store.refreshFriendship(id: friendshipId)
        XCTAssertEqual(
            store.friendshipDetail(id: friendshipId).value?
                .counterpartSlot, "a")
        _ = try await store.sendDirectChat(
            friendshipId: friendshipId, body: "오늘 즐거웠어요")
        XCTAssertEqual(
            store.directChat(id: friendshipId).value?
                .messages.count, 1)

        let consent = try await store.consentContactExchange(
            friendshipId: friendshipId)
        XCTAssertTrue(consent.myConsent)
        XCTAssertTrue(consent.mutualConsent)

        let ended = try await store.endFriendship(
            friendshipId: friendshipId)
        XCTAssertEqual(ended, .ended)
        XCTAssertEqual(
            store.friendshipDetail(id: friendshipId).value?
                .contactExchange.myConsent, false)
        XCTAssertEqual(
            store.directChat(id: friendshipId).value?.canSend,
            false)
    }

    func testWithdrawInterestBreaksMutualAndBlocksAfter()
        async throws {
        let store = makeStore(service: DemoRelationshipService())
        _ = try await store.sendInterest(
            applicationId: applicationId, recipientSlot: "a")
        _ = try await store.withdrawInterest(
            applicationId: applicationId, recipientSlot: "a")
        let rows = try XCTUnwrap(
            store.interests(applicationId: applicationId).value)
        XCTAssertTrue(rows.allSatisfy { !$0.mutual })
        do {
            _ = try await store.requestAfter(
                applicationId: applicationId, recipientSlot: "a")
            XCTFail("after requires mutual interest")
        } catch let failure as FormationFailure {
            XCTAssertEqual(failure, .invalidState)
        }
    }

    func testBlockDropsLocalFriendshipProjection() async throws {
        let store = makeStore(service: DemoRelationshipService())
        _ = try await store.sendInterest(
            applicationId: applicationId, recipientSlot: "a")
        let request = try await store.requestAfter(
            applicationId: applicationId, recipientSlot: "a")
        let decided = try await store.decideAfter(
            applicationId: applicationId,
            afterRequestId: request.afterRequestId,
            decision: .accept)
        let friendshipId = try XCTUnwrap(decided.friendshipId)
        await store.refreshFriendship(id: friendshipId)
        XCTAssertNotNil(
            store.friendshipDetail(id: friendshipId).value)

        let blocked = try await store.blockFriendship(
            friendshipId: friendshipId)
        XCTAssertTrue(blocked.blocked)
        XCTAssertEqual(blocked.friendshipStatus, .ended)
        XCTAssertNil(
            store.friendshipDetail(id: friendshipId).value)
        XCTAssertEqual(store.friendshipList.value?.count, 0)
    }

    func testUnknownOutcomeKeepsInterestSlot() async throws {
        let store = makeStore(
            service: FailingRelationshipService())
        do {
            _ = try await store.sendInterest(
                applicationId: applicationId, recipientSlot: "a")
            XCTFail("unknown outcome must throw")
        } catch let failure as FormationFailure {
            XCTAssertEqual(failure, .unknownOutcome)
        }
        XCTAssertTrue(store.hasUnknownOutcome(
            RelationshipFlowStore.Slot.sendInterest(
                applicationId, slot: "a")))
    }

    func testStaleFriendshipResponseDroppedAfterPurge() async {
        let gate = RelationshipGate()
        let store = makeStore(
            service: GatedRelationshipService(gate: gate))
        let refresh = Task { await store.refreshFriendships() }
        await gate.waitUntilEntered()
        store.purge()
        await gate.release()
        await refresh.value
        XCTAssertNil(store.friendshipList.value)
    }

    func testUnconnectedServiceFailsClosed() async {
        let service = UnconnectedRelationshipService()
        do {
            _ = try await service.friendships()
            XCTFail("unconnected service must not fabricate friends")
        } catch {
            XCTAssertEqual(error as? FormationFailure, .generic)
        }
        do {
            _ = try await service.interests(
                applicationId: applicationId)
            XCTFail("unconnected service must not fabricate interest")
        } catch {
            XCTAssertEqual(error as? FormationFailure, .generic)
        }
    }

    func testUnknownEnumValuesFailClosed() {
        XCTAssertEqual(InterestStatus(rawValue: "future"),
                       .unknown("future"))
        XCTAssertEqual(AfterStatus(rawValue: "future"),
                       .unknown("future"))
        XCTAssertFalse(AfterStatus.unknown("future").isPending)
        XCTAssertEqual(FriendshipStatus(rawValue: "active"),
                       .active)
        XCTAssertFalse(FriendshipStatus.unknown("future")
            == .active)
    }
}

// MARK: - Stubs

private struct FailingRelationshipService: RelationshipService {
    private func fail<T>() throws -> T {
        throw FormationFailure.unknownOutcome
    }
    func interests(applicationId: UUID) async throws -> [MeetingInterest] { try fail() }
    func sendInterest(applicationId: UUID, recipientSlot: String, idempotencyKey: UUID) async throws -> InterestResult { try fail() }
    func withdrawInterest(applicationId: UUID, recipientSlot: String, idempotencyKey: UUID) async throws -> InterestResult { try fail() }
    func afterRequests(applicationId: UUID) async throws -> [AfterRequest] { try fail() }
    func requestAfter(applicationId: UUID, recipientSlot: String, idempotencyKey: UUID) async throws -> AfterRequestResult { try fail() }
    func decideAfter(applicationId: UUID, afterRequestId: UUID, decision: AfterDecision, idempotencyKey: UUID) async throws -> AfterDecideResult { try fail() }
    func friendships() async throws -> [FriendshipSummary] { try fail() }
    func friendship(id: UUID) async throws -> FriendshipSummary { try fail() }
    func directChat(friendshipId: UUID) async throws -> FriendshipChat { try fail() }
    func sendDirectChat(friendshipId: UUID, body: String, idempotencyKey: UUID) async throws -> DirectChatMessage { try fail() }
    func consentContactExchange(friendshipId: UUID, idempotencyKey: UUID) async throws -> ContactExchangeState { try fail() }
    func endFriendship(friendshipId: UUID, idempotencyKey: UUID) async throws -> FriendshipStatus { try fail() }
    func blockFriendship(friendshipId: UUID, idempotencyKey: UUID) async throws -> RelationshipBlockResult { try fail() }
    func blockMeetingCounterpart(applicationId: UUID, targetSlot: String, idempotencyKey: UUID) async throws -> RelationshipBlockResult { try fail() }
    func reportMeetingCounterpart(applicationId: UUID, targetSlot: String, reason: FormationReportReason, statement: String?, idempotencyKey: UUID) async throws -> FormationReport { try fail() }
}

private actor RelationshipGate {
    private var entered = false
    private var released = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    func enter() async {
        entered = true
        if released { return }
        await withCheckedContinuation { waiters.append($0) }
    }
    func waitUntilEntered() async {
        while !entered { await Task.yield() }
    }
    func release() {
        released = true
        waiters.forEach { $0.resume() }
        waiters = []
    }
}

private struct GatedRelationshipService: RelationshipService {
    let gate: RelationshipGate
    func friendships() async throws -> [FriendshipSummary] {
        await gate.enter()
        return []
    }
    private func fail<T>() throws -> T {
        throw FormationFailure.generic
    }
    func interests(applicationId: UUID) async throws -> [MeetingInterest] { try fail() }
    func sendInterest(applicationId: UUID, recipientSlot: String, idempotencyKey: UUID) async throws -> InterestResult { try fail() }
    func withdrawInterest(applicationId: UUID, recipientSlot: String, idempotencyKey: UUID) async throws -> InterestResult { try fail() }
    func afterRequests(applicationId: UUID) async throws -> [AfterRequest] { try fail() }
    func requestAfter(applicationId: UUID, recipientSlot: String, idempotencyKey: UUID) async throws -> AfterRequestResult { try fail() }
    func decideAfter(applicationId: UUID, afterRequestId: UUID, decision: AfterDecision, idempotencyKey: UUID) async throws -> AfterDecideResult { try fail() }
    func friendship(id: UUID) async throws -> FriendshipSummary { try fail() }
    func directChat(friendshipId: UUID) async throws -> FriendshipChat { try fail() }
    func sendDirectChat(friendshipId: UUID, body: String, idempotencyKey: UUID) async throws -> DirectChatMessage { try fail() }
    func consentContactExchange(friendshipId: UUID, idempotencyKey: UUID) async throws -> ContactExchangeState { try fail() }
    func endFriendship(friendshipId: UUID, idempotencyKey: UUID) async throws -> FriendshipStatus { try fail() }
    func blockFriendship(friendshipId: UUID, idempotencyKey: UUID) async throws -> RelationshipBlockResult { try fail() }
    func blockMeetingCounterpart(applicationId: UUID, targetSlot: String, idempotencyKey: UUID) async throws -> RelationshipBlockResult { try fail() }
    func reportMeetingCounterpart(applicationId: UUID, targetSlot: String, reason: FormationReportReason, statement: String?, idempotencyKey: UUID) async throws -> FormationReport { try fail() }
}

// MARK: - Server adapter (.025/.027 wire contract)

private final class RelationshipRecordingTransport:
    @unchecked Sendable {
    private let lock = NSLock()
    private var _requests: [(path: String, body: [String: Any])] = []
    var requests: [(path: String, body: [String: Any])] {
        lock.withLock { _requests }
    }
    var handler: @Sendable (String, [String: Any]) -> (Int, String) = { _, _ in
        (500, #"{"error":{"code":"INTERNAL"}}"#)
    }
    func transport(
        _ request: URLRequest
    ) async throws -> (Data, URLResponse) {
        let path = request.url?.path ?? ""
        let body = request.httpBody
            .flatMap { try? JSONSerialization.jsonObject(with: $0) }
            as? [String: Any] ?? [:]
        lock.withLock { _requests.append((path, body)) }
        let (status, text) = handler(path, body)
        let response = HTTPURLResponse(
            url: request.url!, statusCode: status,
            httpVersion: nil, headerFields: nil)!
        return (Data(text.utf8), response)
    }
}

@MainActor
final class ServerRelationshipServiceTests: XCTestCase {
    private let applicationId = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa"
    private let friendshipId = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb"

    private func makeService(
        _ recorder: RelationshipRecordingTransport
    ) throws -> ServerRelationshipService {
        let environment = try FoundationAPIEnvironment(
            baseURL: XCTUnwrap(
                URL(string: "http://127.0.0.1:55321")),
            publicKey: "synthetic")
        let client = FoundationAPIClient(
            environment: environment,
            transport: { request in
                try await recorder.transport(request)
            })
        return ServerRelationshipService(api: FormationAPI(
            client: client, tokenProvider: { "test-token" }))
    }

    private var meetingStatusJSON: String {
        """
        {"data":{"applicationId":"\(applicationId)",
        "meetingId":"dddddddd-dddd-4ddd-8ddd-dddddddddddd",
        "status":"completed",
        "startsAt":"2026-12-29T18:00:00+09:00",
        "endsAt":"2026-12-29T21:00:00+09:00",
        "confirmedAt":"2026-12-27T18:00:00+09:00",
        "chatOpensAt":"2026-12-29T12:00:00+09:00",
        "chatClosesAt":"2026-12-29T21:00:00+09:00",
        "chatState":"read_only","venue":null,"pendingVenue":null,
        "participants":[
          {"ref":"me","nickname":"민준","attendedAt":null},
          {"ref":"teammate","nickname":"동료","attendedAt":null},
          {"ref":"opponent_a","nickname":"지민","attendedAt":null},
          {"ref":"opponent_b","nickname":"서연","attendedAt":null}],
        "revision":1}}
        """
    }

    func testInterestAndAfterWireMapping() async throws {
        let recorder = RelationshipRecordingTransport()
        let meeting = meetingStatusJSON
        recorder.handler = { path, _ in
            if path.hasSuffix("meeting_status") {
                return (200, meeting)
            }
            if path.hasSuffix("meeting_interest_list") {
                return (200, """
                {"data":{"interests":[
                  {"interestId":"eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee",
                   "direction":"received",
                   "counterpartRef":"opponent_a","status":"sent",
                   "mutual":true,
                   "createdAt":"2026-12-29T19:00:00+09:00"}]}}
                """)
            }
            if path.hasSuffix("meeting_interest_send") {
                return (200, """
                {"data":{"interestId":"ffffffff-ffff-4fff-8fff-ffffffffffff",
                "recipientRef":"opponent_a","status":"sent",
                "mutual":true}}
                """)
            }
            if path.hasSuffix("meeting_after_list") {
                return (200, """
                {"data":{"afterRequests":[
                  {"afterRequestId":"99999999-9999-4999-8999-999999999999",
                   "direction":"received",
                   "counterpartRef":"opponent_a",
                   "status":"requested",
                   "expiresAt":"2027-01-05T21:00:00+09:00",
                   "createdAt":"2026-12-29T20:00:00+09:00"}]}}
                """)
            }
            if path.hasSuffix("meeting_after_decide") {
                return (200, """
                {"data":{"afterRequestId":"99999999-9999-4999-8999-999999999999",
                "status":"accepted",
                "friendshipId":"bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb"}}
                """)
            }
            return (500, #"{"error":{"code":"INTERNAL"}}"#)
        }
        let service = try makeService(recorder)
        let id = try XCTUnwrap(UUID(uuidString: applicationId))

        let interests = try await service.interests(
            applicationId: id)
        XCTAssertEqual(interests.first?.direction, .received)
        XCTAssertEqual(interests.first?.counterpartNickname, "지민")
        XCTAssertEqual(interests.first?.counterpartSlot, "a")
        XCTAssertEqual(interests.first?.mutual, true)

        let key = UUID()
        let sent = try await service.sendInterest(
            applicationId: id, recipientSlot: "a",
            idempotencyKey: key)
        XCTAssertTrue(sent.mutual)
        let sendBody = try XCTUnwrap(recorder.requests.first {
            $0.path.hasSuffix("meeting_interest_send")
        }?.body)
        XCTAssertEqual(sendBody["p_recipient_slot"] as? String, "a")
        XCTAssertEqual(sendBody["p_idempotency_key"] as? String,
                       key.uuidString.lowercased())
        XCTAssertNil(sendBody["p_recipient_id"])
        XCTAssertNil(sendBody["p_account_id"])

        let after = try await service.afterRequests(
            applicationId: id)
        XCTAssertEqual(after.first?.canDecide, true)
        XCTAssertEqual(after.first?.counterpartNickname, "지민")

        let decided = try await service.decideAfter(
            applicationId: id,
            afterRequestId: XCTUnwrap(after.first?.id),
            decision: .accept, idempotencyKey: UUID())
        XCTAssertEqual(decided.status, .accepted)
        XCTAssertEqual(decided.friendshipId?.uuidString.lowercased(),
                       friendshipId)
        let decideBody = try XCTUnwrap(recorder.requests.first {
            $0.path.hasSuffix("meeting_after_decide")
        }?.body)
        XCTAssertEqual(decideBody["p_decision"] as? String, "accept")
    }

    func testFriendshipQueryChatConsentBlockWireMapping()
        async throws {
        let recorder = RelationshipRecordingTransport()
        let applicationId = self.applicationId
        let friendshipId = self.friendshipId
        let friendshipJSON = """
        {"friendshipId":"\(friendshipId)",
        "counterpartNickname":"지민","counterpartSlot":"a",
        "status":"active","sourceApplicationId":"\(applicationId)",
        "createdAt":"2026-12-29T20:05:00+09:00","endedAt":null,
        "contactExchange":{"myConsent":true,
        "mutualConsent":false},
        "lastMessage":{"messageId":"12121212-1212-4212-8212-121212121212",
        "senderRef":"friend","body":"오늘 즐거웠어요",
        "status":"sent","createdAt":"2026-12-29T20:10:00+09:00"}}
        """
        recorder.handler = { path, _ in
            if path.hasSuffix("friendship_list") {
                return (200,
                        "{\"data\":{\"friendships\":[\(friendshipJSON)]}}")
            }
            if path.hasSuffix("friendship_detail") {
                return (200,
                        "{\"data\":{\"friendship\":\(friendshipJSON)}}")
            }
            if path.hasSuffix("friendship_chat_list") {
                return (200, """
                {"data":{"messages":[
                  {"messageId":"12121212-1212-4212-8212-121212121212",
                   "senderRef":"friend","body":"오늘 즐거웠어요",
                   "status":"sent",
                   "createdAt":"2026-12-29T20:10:00+09:00"}],
                "status":"active",
                "contactExchange":{"myConsent":true,
                "mutualConsent":false}}}
                """)
            }
            if path.hasSuffix("friendship_contact_consent") {
                return (200, """
                {"data":{"friendshipId":"\(friendshipId)",
                "myConsent":true,"mutualConsent":true}}
                """)
            }
            if path.hasSuffix("friendship_block") {
                return (200, """
                {"data":{"friendshipId":"\(friendshipId)",
                "status":"ended","blocked":true}}
                """)
            }
            if path.hasSuffix("meeting_block_counterpart") {
                return (200, """
                {"data":{"counterpartRef":"opponent_a",
                "blocked":true}}
                """)
            }
            if path.hasSuffix("meeting_report") {
                return (200, """
                {"data":{"report":{
                "reportId":"34343434-3434-4343-8343-343434343434",
                "state":"submitted",
                "createdAt":"2026-12-29T21:00:00+09:00"}}}
                """)
            }
            return (500, #"{"error":{"code":"INTERNAL"}}"#)
        }
        let service = try makeService(recorder)
        let appId = try XCTUnwrap(UUID(uuidString: applicationId))
        let friendId = try XCTUnwrap(UUID(uuidString: friendshipId))

        let list = try await service.friendships()
        XCTAssertEqual(list.first?.displayName, "지민")
        XCTAssertEqual(list.first?.counterpartSlot, "a")
        XCTAssertEqual(list.first?.sourceApplicationId, appId)
        XCTAssertEqual(list.first?.lastMessage?.body, "오늘 즐거웠어요")
        XCTAssertEqual(list.first?.lastMessage?.isMine, false)
        let listBody = try XCTUnwrap(recorder.requests.first {
            $0.path.hasSuffix("friendship_list")
        }?.body)
        XCTAssertEqual(listBody["p_limit"] as? Int, 100)

        let detail = try await service.friendship(id: friendId)
        XCTAssertTrue(detail.isActive)
        XCTAssertTrue(detail.contactExchange.myConsent)
        XCTAssertFalse(detail.contactExchange.mutualConsent)

        let chat = try await service.directChat(
            friendshipId: friendId)
        XCTAssertTrue(chat.canSend)
        XCTAssertEqual(chat.messages.count, 1)

        let consent = try await service.consentContactExchange(
            friendshipId: friendId, idempotencyKey: UUID())
        XCTAssertTrue(consent.mutualConsent)

        let report = try await service.reportMeetingCounterpart(
            applicationId: appId, targetSlot: "a",
            reason: .other, statement: "자세한 내용",
            idempotencyKey: UUID())
        XCTAssertEqual(report.state, .submitted)
        let reportBody = try XCTUnwrap(recorder.requests.first {
            $0.path.hasSuffix("meeting_report")
        }?.body)
        XCTAssertEqual(reportBody["p_target_slot"] as? String, "a")
        XCTAssertEqual(reportBody["p_reason_code"] as? String,
                       "other")
        XCTAssertEqual(reportBody["p_context_kind"] as? String,
                       "meeting")
        XCTAssertNil(reportBody["p_target_user_ref"])

        let blocked = try await service.blockFriendship(
            friendshipId: friendId, idempotencyKey: UUID())
        XCTAssertTrue(blocked.blocked)
        XCTAssertEqual(blocked.friendshipStatus, .ended)

        let slotBlocked = try await service
            .blockMeetingCounterpart(
                applicationId: appId, targetSlot: "a",
                idempotencyKey: UUID())
        XCTAssertTrue(slotBlocked.blocked)
        XCTAssertNil(slotBlocked.friendshipStatus)
    }

    func testBlockedDirectChatProjectionDecodes() async throws {
        // .025 blocked-pair projection: messages + status
        // only, no contactExchange key.
        let recorder = RelationshipRecordingTransport()
        recorder.handler = { _, _ in
            (200, #"{"data":{"messages":[],"status":"ended"}}"#)
        }
        let service = try makeService(recorder)
        let chat = try await service.directChat(
            friendshipId: XCTUnwrap(
                UUID(uuidString: friendshipId)))
        XCTAssertEqual(chat.messages.count, 0)
        XCTAssertFalse(chat.canSend)
        XCTAssertFalse(chat.contactExchange.myConsent)
        XCTAssertFalse(chat.contactExchange.mutualConsent)
    }
}
