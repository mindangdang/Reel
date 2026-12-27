import Foundation
import XCTest
@testable import Reel

// Sprint 3 S3-D store/service tests. Demo/stub services pin
// client transitions, stale guards and journal discipline;
// adapter tests pin the .028 group/reunion wire shapes
// against a transport stub. None of this is backend, HTTP or
// Simulator E2E proof.

@MainActor
final class GroupFlowTests: XCTestCase {
    private let accountId = UUID(
        uuidString: "22222222-2222-4222-8222-222222222222")!

    private func makeStore(service: any GroupService) -> GroupFlowStore {
        let fixed = UUID()
        let defaults = UserDefaults(
            suiteName: "reel.tests.group.\(UUID())")!
        return GroupFlowStore(
            runner: FormationMutationRunner(
                accountId: accountId, defaults: defaults),
            defaults: defaults, service: service,
            generation: { fixed })
    }

    private func futureInput(waiver: Bool = true) -> ReunionInput {
        let start = Date().addingTimeInterval(3 * 24 * 3600)
        return ReunionInput(
            startsAt: start,
            endsAt: start.addingTimeInterval(3 * 3600),
            regionCode: "마포구", anywhere: false,
            activityCodes: ["meal", "coffee"],
            waiverRequested: waiver)
    }

    func testRetentionVoteRetainThenProposeWaiverReunion() async throws {
        let store = makeStore(service: DemoGroupService())
        await store.refreshGroups()
        let group = try XCTUnwrap(store.groupList.value?.first)
        XCTAssertEqual(group.status, .retentionVoting)
        XCTAssertTrue(group.canVote)
        XCTAssertEqual(group.members.count, 4)

        let retained = try await store.voteRetention(
            group: group, decision: .retain)
        XCTAssertEqual(retained.status, .retained)
        XCTAssertEqual(retained.myVote, .retain)
        XCTAssertTrue(retained.canProposeReunion)

        let proposal = try await store.proposeReunion(
            groupId: group.id, input: futureInput())
        XCTAssertTrue(proposal.waiverRequested)
        XCTAssertEqual(proposal.myDecision, .consent)
        XCTAssertTrue(proposal.myConsentWaiver)
        XCTAssertEqual(proposal.consentedCount, 1)
        XCTAssertEqual(proposal.waiverConsentedCount, 1)
        XCTAssertTrue(proposal.canWithdraw)
        await store.refreshProposals(groupId: group.id)
        XCTAssertEqual(
            store.proposalList(groupId: group.id).value?.count, 1)

        let withdrawn = try await store.withdrawProposal(
            proposalId: proposal.id)
        XCTAssertEqual(withdrawn.status, .withdrawn)
        XCTAssertFalse(withdrawn.canWithdraw)
    }

    func testRetentionDeclineDissolvesResultOnly() async throws {
        let store = makeStore(service: DemoGroupService())
        await store.refreshGroups()
        let group = try XCTUnwrap(store.groupList.value?.first)
        let dissolved = try await store.voteRetention(
            group: group, decision: .decline)
        XCTAssertEqual(dissolved.status, .dissolved)
        XCTAssertFalse(dissolved.canVote)
        XCTAssertFalse(dissolved.canLeave)
        XCTAssertFalse(dissolved.canProposeReunion)
    }

    func testLeaveDissolvesGroup() async throws {
        let store = makeStore(service: DemoGroupService())
        await store.refreshGroups()
        let group = try XCTUnwrap(store.groupList.value?.first)
        let left = try await store.leaveGroup(groupId: group.id)
        XCTAssertEqual(left.status, .dissolved)
        XCTAssertTrue(left.iLeft)
    }

    func testUnknownOutcomeKeepsVoteSlot() async throws {
        let store = makeStore(service: FailingGroupService())
        let group = MeetingGroup(
            id: DemoGroupService.groupId, status: .retentionVoting,
            originMeetingId: DemoGroupService.meetingId,
            retentionMeetingId: DemoGroupService.meetingId,
            retentionDeadline: Date().addingTimeInterval(3600),
            myVote: nil, members: [], revision: 1)
        do {
            _ = try await store.voteRetention(
                group: group, decision: .retain)
            XCTFail("unknown outcome must throw")
        } catch let failure as FormationFailure {
            XCTAssertEqual(failure, .unknownOutcome)
        }
        XCTAssertTrue(store.hasUnknownOutcome(
            GroupFlowStore.Slot.vote(
                group.id, meetingId: DemoGroupService.meetingId)))
    }

    func testTermsChangedRefreshesAndRethrows() async throws {
        let service = TermsChangedGroupService()
        let store = makeStore(service: service)
        let proposal = TermsChangedGroupService.fixture
        do {
            _ = try await store.decideConsent(
                proposal: proposal, decision: .consent,
                consentWaiver: true)
            XCTFail("TERMS_CHANGED must throw")
        } catch let failure as FormationFailure {
            XCTAssertEqual(failure, .versionConflict)
        }
        // The refreshed projection carries the new digest; no
        // automatic re-consent was dispatched against it.
        let refreshed = try XCTUnwrap(
            store.proposal(id: proposal.id).value)
        XCTAssertEqual(refreshed.termsDigest, "new-digest")
        XCTAssertNil(refreshed.myDecision)
        let decideCalls = await service.decideCalls
        XCTAssertEqual(decideCalls, 1)
    }

    func testStaleGroupResponseIsDroppedAfterPurge() async {
        let gate = GroupGate()
        let store = makeStore(service: GatedGroupService(gate: gate))
        let refresh = Task { await store.refreshGroups() }
        await gate.waitUntilEntered()
        store.purge()
        await gate.release()
        await refresh.value
        XCTAssertNil(store.groupList.value)
    }

    func testUnconnectedServiceFailsClosed() async {
        let service = UnconnectedGroupService()
        do {
            _ = try await service.groups()
            XCTFail("unconnected service must not fabricate groups")
        } catch {
            XCTAssertEqual(error as? FormationFailure, .generic)
        }
    }

    func testUnknownEnumValuesFailClosed() {
        XCTAssertEqual(GroupStatus(rawValue: "future"),
                       .unknown("future"))
        XCTAssertEqual(ProposalStatus(rawValue: "future"),
                       .unknown("future"))
        XCTAssertFalse(ProposalStatus.unknown("future").isConsenting)
        XCTAssertEqual(GroupMemberRef(rawValue: "opponent_a"),
                       .opponentA)
    }

    func testReunionInputNormalizationAndValidation() {
        let start = Date(timeIntervalSince1970: 1_800_000_100)
        let input = ReunionInput(
            startsAt: start,
            endsAt: start.addingTimeInterval(2 * 3600),
            regionCode: " 마포구 ", anywhere: false,
            activityCodes: ["meal", "coffee", "meal"],
            waiverRequested: false)
        let normalized = input.normalized()
        XCTAssertEqual(normalized.regionCode, "마포구")
        XCTAssertEqual(normalized.activityCodes, ["coffee", "meal"])
        XCTAssertEqual(
            normalized.startsAt.timeIntervalSince1970
                .truncatingRemainder(dividingBy: 60), 0)

        var short = futureInput()
        short.endsAt = short.startsAt.addingTimeInterval(30 * 60)
        XCTAssertFalse(short.normalized().isSubmittable)
        var anywhere = futureInput()
        anywhere.anywhere = true
        anywhere.regionCode = ""
        XCTAssertTrue(anywhere.normalized().isSubmittable)
        XCTAssertEqual(anywhere.normalized().regionCode, "")
    }

    func testWaivedAndPaymentPendingProjectionFlags() {
        var proposal = ReunionProposal(
            id: UUID(), groupId: UUID(), status: .confirmed,
            proposedByMe: false, proposerRef: .opponentA,
            startsAt: Date(), endsAt: Date(),
            regionCode: nil, anywhere: true,
            activityCodes: ["meal"], waiverRequested: true,
            consentDeadline: Date(), termsDigest: "digest",
            myDecision: .consent, myConsentWaiver: true,
            consentedCount: 4, waiverConsentedCount: 4,
            meetingId: UUID(),
            myObligation: ReunionObligation(
                status: .waived, amountKrw: 10_000,
                paymentDeadline: nil),
            revision: 2, createdAt: Date())
        XCTAssertTrue(proposal.isWaived)
        XCTAssertFalse(proposal.isPaymentPendingWithoutIntent)

        proposal.status = .paymentPending
        proposal.myObligation = ReunionObligation(
            status: .due, amountKrw: 10_000,
            paymentDeadline: Date().addingTimeInterval(3600))
        XCTAssertFalse(proposal.isWaived)
        XCTAssertTrue(proposal.isPaymentPendingWithoutIntent)
    }
}

// MARK: - Stubs

private struct FailingGroupService: GroupService {
    private func fail<T>() throws -> T {
        throw FormationFailure.unknownOutcome
    }
    func groups() async throws -> [MeetingGroup] { try fail() }
    func group(id: UUID) async throws -> MeetingGroup { try fail() }
    func groupForApplication(applicationId: UUID) async throws -> MeetingGroup { try fail() }
    func voteRetention(groupId: UUID, meetingId: UUID, decision: RetentionDecision, idempotencyKey: UUID) async throws -> MeetingGroup { try fail() }
    func leaveGroup(groupId: UUID, idempotencyKey: UUID) async throws -> MeetingGroup { try fail() }
    func proposeReunion(groupId: UUID, input: ReunionInput, idempotencyKey: UUID) async throws -> ReunionProposal { try fail() }
    func proposals(groupId: UUID) async throws -> [ReunionProposal] { try fail() }
    func proposal(id: UUID) async throws -> ReunionProposal { try fail() }
    func decideConsent(proposalId: UUID, decision: ReunionConsentDecision, consentWaiver: Bool, termsDigest: String, idempotencyKey: UUID) async throws -> ReunionProposal { try fail() }
    func withdrawProposal(proposalId: UUID, idempotencyKey: UUID) async throws -> ReunionProposal { try fail() }
}

/// Consent dispatch hits TERMS_CHANGED; the refresh read then
/// returns the same proposal under a new digest.
private actor TermsChangedGroupService: GroupService {
    private(set) var decideCalls = 0
    static let fixture = ReunionProposal(
        id: UUID(uuidString: "55555555-5555-4555-8555-555555555555")!,
        groupId: DemoGroupService.groupId, status: .proposed,
        proposedByMe: false, proposerRef: .opponentA,
        startsAt: Date().addingTimeInterval(3 * 24 * 3600),
        endsAt: Date().addingTimeInterval(3 * 24 * 3600 + 3 * 3600),
        regionCode: "마포구", anywhere: false,
        activityCodes: ["meal"], waiverRequested: true,
        consentDeadline: Date().addingTimeInterval(24 * 3600),
        termsDigest: "old-digest", myDecision: nil,
        myConsentWaiver: false, consentedCount: 1,
        waiverConsentedCount: 1, meetingId: nil,
        myObligation: nil, revision: 1, createdAt: Date())

    func groups() async throws -> [MeetingGroup] { [] }
    func group(id: UUID) async throws -> MeetingGroup {
        throw FormationFailure.unavailable
    }
    func groupForApplication(applicationId: UUID) async throws -> MeetingGroup {
        throw FormationFailure.unavailable
    }
    func voteRetention(groupId: UUID, meetingId: UUID, decision: RetentionDecision, idempotencyKey: UUID) async throws -> MeetingGroup {
        throw FormationFailure.invalidState
    }
    func leaveGroup(groupId: UUID, idempotencyKey: UUID) async throws -> MeetingGroup {
        throw FormationFailure.invalidState
    }
    func proposeReunion(groupId: UUID, input: ReunionInput, idempotencyKey: UUID) async throws -> ReunionProposal {
        throw FormationFailure.invalidState
    }
    func proposals(groupId: UUID) async throws -> [ReunionProposal] {
        [Self.fixture]
    }
    func proposal(id: UUID) async throws -> ReunionProposal {
        var refreshed = Self.fixture
        refreshed.termsDigest = "new-digest"
        refreshed.revision += 1
        return refreshed
    }
    func decideConsent(proposalId: UUID, decision: ReunionConsentDecision, consentWaiver: Bool, termsDigest: String, idempotencyKey: UUID) async throws -> ReunionProposal {
        decideCalls += 1
        throw FormationFailure.versionConflict
    }
    func withdrawProposal(proposalId: UUID, idempotencyKey: UUID) async throws -> ReunionProposal {
        throw FormationFailure.invalidState
    }
}

private actor GroupGate {
    private var entered = false
    private var released = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func waitUntilEntered() async {
        while !entered {
            await Task.yield()
        }
    }
    func enterAndWait() async {
        entered = true
        if released { return }
        await withCheckedContinuation { waiters.append($0) }
    }
    func release() {
        released = true
        waiters.forEach { $0.resume() }
        waiters = []
    }
}

private struct GatedGroupService: GroupService {
    let gate: GroupGate
    func groups() async throws -> [MeetingGroup] {
        await gate.enterAndWait()
        return []
    }
    private func fail<T>() throws -> T {
        throw FormationFailure.generic
    }
    func group(id: UUID) async throws -> MeetingGroup { try fail() }
    func groupForApplication(applicationId: UUID) async throws -> MeetingGroup { try fail() }
    func voteRetention(groupId: UUID, meetingId: UUID, decision: RetentionDecision, idempotencyKey: UUID) async throws -> MeetingGroup { try fail() }
    func leaveGroup(groupId: UUID, idempotencyKey: UUID) async throws -> MeetingGroup { try fail() }
    func proposeReunion(groupId: UUID, input: ReunionInput, idempotencyKey: UUID) async throws -> ReunionProposal { try fail() }
    func proposals(groupId: UUID) async throws -> [ReunionProposal] { try fail() }
    func proposal(id: UUID) async throws -> ReunionProposal { try fail() }
    func decideConsent(proposalId: UUID, decision: ReunionConsentDecision, consentWaiver: Bool, termsDigest: String, idempotencyKey: UUID) async throws -> ReunionProposal { try fail() }
    func withdrawProposal(proposalId: UUID, idempotencyKey: UUID) async throws -> ReunionProposal { try fail() }
}

// MARK: - Server adapter (.028 wire contract)

private final class GroupRecordingTransport: @unchecked Sendable {
    private let lock = NSLock()
    private var _requests: [(path: String, body: [String: Any])] = []
    var requests: [(path: String, body: [String: Any])] {
        lock.withLock { _requests }
    }
    var handler: @Sendable (String, [String: Any]) -> (Int, String) = { _, _ in
        (500, #"{"error":{"code":"INTERNAL"}}"#)
    }
    func transport(_ request: URLRequest) async throws -> (Data, URLResponse) {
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
final class ServerGroupServiceTests: XCTestCase {
    private let groupId = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa"
    private let meetingId = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb"
    private let proposalId = "cccccccc-cccc-4ccc-8ccc-cccccccccccc"

    private func makeService(
        _ recorder: GroupRecordingTransport
    ) throws -> ServerGroupService {
        let environment = try FoundationAPIEnvironment(
            baseURL: XCTUnwrap(URL(string: "http://127.0.0.1:55321")),
            publicKey: "synthetic")
        let client = FoundationAPIClient(
            environment: environment,
            transport: { request in
                try await recorder.transport(request)
            })
        return ServerGroupService(api: FormationAPI(
            client: client, tokenProvider: { "test-token" }))
    }

    private var groupJSON: String {
        """
        {"data":{"groupId":"\(groupId)","status":"retention_voting",
        "originMeetingId":"\(meetingId)",
        "retentionMeetingId":"\(meetingId)",
        "retentionDeadline":"2026-12-28T21:00:00+09:00",
        "myVote":null,
        "members":[
          {"ref":"me","nickname":"민준","left":false},
          {"ref":"teammate","nickname":"동료","left":false},
          {"ref":"opponent_a","nickname":"상대A","left":false},
          {"ref":"opponent_b","nickname":null,"left":false}],
        "revision":3}}
        """
    }

    private var proposalJSON: String {
        """
        {"data":{"proposalId":"\(proposalId)","groupId":"\(groupId)",
        "status":"payment_pending","proposedByMe":false,
        "proposerRef":"opponent_a",
        "startsAt":"2026-12-30T18:00:00+09:00",
        "endsAt":"2026-12-30T21:00:00+09:00",
        "regionCode":null,"anywhere":true,
        "activityCodes":["meal"],"waiverRequested":false,
        "consentDeadline":"2026-12-28T18:00:00+09:00",
        "termsDigest":"digest-1","myDecision":"consent",
        "myConsentWaiver":false,"consentedCount":4,
        "waiverConsentedCount":0,"meetingId":null,
        "myObligation":{"status":"due","amountKrw":10000,
        "paymentDeadline":"2026-12-27T19:00:00+09:00"},
        "revision":5,"createdAt":"2026-12-27T18:00:00+09:00"}}
        """
    }

    func testGroupListAndVoteKeyForwarding() async throws {
        let recorder = GroupRecordingTransport()
        let group = groupJSON
        recorder.handler = { path, _ in
            if path.hasSuffix("group_list") {
                return (200, "{\"data\":{\"groups\":[\(group.dropFirst(8).dropLast(1))]}}")
            }
            return (200, group)
        }
        let service = try makeService(recorder)
        let groups = try await service.groups()
        XCTAssertEqual(groups.count, 1)
        XCTAssertTrue(groups[0].canVote)
        XCTAssertNil(groups[0].members[3].nickname)

        let key = UUID()
        _ = try await service.voteRetention(
            groupId: XCTUnwrap(UUID(uuidString: groupId)),
            meetingId: XCTUnwrap(UUID(uuidString: meetingId)),
            decision: .retain, idempotencyKey: key)
        XCTAssertEqual(recorder.requests.map(\.path),
                       ["/rest/v1/rpc/group_list",
                        "/rest/v1/rpc/group_retention_vote"])
        let body = try XCTUnwrap(recorder.requests.last?.body)
        XCTAssertEqual(body["p_group_id"] as? String, groupId)
        XCTAssertEqual(body["p_meeting_id"] as? String, meetingId)
        XCTAssertEqual(body["p_decision"] as? String, "retain")
        XCTAssertEqual(body["p_idempotency_key"] as? String,
                       key.uuidString.lowercased())
    }

    func testProposeAndConsentWireShapes() async throws {
        let recorder = GroupRecordingTransport()
        let proposal = proposalJSON
        recorder.handler = { _, _ in (200, proposal) }
        let service = try makeService(recorder)
        let start = Date().addingTimeInterval(3 * 24 * 3600)
        let input = ReunionInput(
            startsAt: start,
            endsAt: start.addingTimeInterval(3 * 3600),
            regionCode: "", anywhere: true,
            activityCodes: ["meal"], waiverRequested: true)
        let proposed = try await service.proposeReunion(
            groupId: XCTUnwrap(UUID(uuidString: groupId)),
            input: input, idempotencyKey: UUID())
        XCTAssertTrue(proposed.isPaymentPendingWithoutIntent)
        var body = try XCTUnwrap(recorder.requests.last?.body)
        XCTAssertEqual(recorder.requests.last?.path,
                       "/rest/v1/rpc/reunion_propose")
        XCTAssertTrue(body["p_region_code"] is NSNull)
        XCTAssertEqual(body["p_anywhere"] as? Bool, true)
        XCTAssertEqual(body["p_waiver_requested"] as? Bool, true)
        XCTAssertEqual(body["p_activity_codes"] as? [String], ["meal"])

        _ = try await service.decideConsent(
            proposalId: XCTUnwrap(UUID(uuidString: proposalId)),
            decision: .consent, consentWaiver: true,
            termsDigest: "digest-1", idempotencyKey: UUID())
        body = try XCTUnwrap(recorder.requests.last?.body)
        XCTAssertEqual(recorder.requests.last?.path,
                       "/rest/v1/rpc/reunion_consent_decide")
        XCTAssertEqual(body["p_decision"] as? String, "consent")
        XCTAssertEqual(body["p_consent_waiver"] as? Bool, true)
        XCTAssertEqual(body["p_terms_digest"] as? String, "digest-1")
    }

    func testGroupErrorCodesAreConfirmedRejections() async throws {
        for code in ["GROUP_RETENTION_CLOSED", "REUNION_NOT_ELIGIBLE",
                     "TERMS_CHANGED", "INVALID_STATE"] {
            let recorder = GroupRecordingTransport()
            recorder.handler = { _, _ in
                (409, "{\"code\":\"PT409\",\"message\":\"\(code)\"}")
            }
            let service = try makeService(recorder)
            do {
                _ = try await service.leaveGroup(
                    groupId: XCTUnwrap(UUID(uuidString: groupId)),
                    idempotencyKey: UUID())
                XCTFail("\(code) must be rejected")
            } catch {
                let failure = FormationFailure(error)
                XCTAssertTrue(failure.isConfirmedRejection, code)
                XCTAssertTrue(failure.finishesJournalIntent(
                    isRetryOfUnfinishedIntent: false), code)
                XCTAssertFalse(failure.finishesJournalIntent(
                    isRetryOfUnfinishedIntent: true), code)
            }
        }
    }

    func testRestrictedAndNotFoundMapping() async throws {
        let recorder = GroupRecordingTransport()
        recorder.handler = { _, _ in
            (403, #"{"code":"PT403","message":"ACCOUNT_RESTRICTED"}"#)
        }
        let service = try makeService(recorder)
        do {
            _ = try await service.groups()
            XCTFail("restricted account must be rejected")
        } catch {
            XCTAssertEqual(FormationFailure(error), .accountRestricted)
        }

        recorder.handler = { _, _ in
            (404, #"{"code":"PT404","message":"RESOURCE_NOT_FOUND"}"#)
        }
        do {
            _ = try await service.group(
                id: XCTUnwrap(UUID(uuidString: groupId)))
            XCTFail("non-member group must stay existence-hidden")
        } catch {
            XCTAssertEqual(FormationFailure(error), .unavailable)
        }
    }
}
