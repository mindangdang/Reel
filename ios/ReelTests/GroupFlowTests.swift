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

    private func makeStore(service: any GroupService, defaults persisted: UserDefaults? = nil) -> GroupFlowStore {
        let fixed = UUID()
        let defaults = persisted ?? UserDefaults(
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

    func testWaivedProposalFlag() {
        let proposal = ReunionProposal(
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
                status: .waived, amountKrw: 0,
                paymentDeadline: nil),
            revision: 2, createdAt: Date())
        XCTAssertTrue(proposal.isWaived)
        XCTAssertEqual(ProposalStatus(rawValue: "cancelled"),
                       .cancelled)
        XCTAssertTrue(ProposalStatus.cancelled.isEnded)
    }

    /// State -> UI mapping branches for the .034 payment
    /// card: every server state the card renders from.
    func testReunionPaymentPresentationBranches() {
        let now = Date()
        func payment(
            _ status: ProposalStatus,
            obligation: ObligationStatus? = .due,
            intent: PaymentIntentStatus? = nil,
            amount: Int = 10_000, paid: Int = 1, total: Int = 4,
            startsAt: Date? = nil
        ) -> ReunionPaymentStatus {
            ReunionPaymentStatus(
                proposalId: UUID(), status: status,
                reservationState: .tentative,
                amountKrw: amount, currency: "KRW",
                paidCount: paid, totalCount: total,
                paymentDeadline: now.addingTimeInterval(3600),
                confirmedAt: nil, graceUntil: nil,
                fullRefundUntil: nil,
                meetingStartsAt: startsAt
                    ?? now.addingTimeInterval(24 * 3600),
                meetingEndsAt: now.addingTimeInterval(27 * 3600),
                myObligation: obligation.map {
                    MyObligation(obligationId: UUID(), status: $0,
                                 paidAt: nil, refundedAt: nil)
                },
                myIntent: intent.map {
                    ReunionPaymentIntent(intentId: UUID(),
                                         status: $0)
                })
        }

        // Due with no intent: pay offered, progress shown.
        var state = payment(.paymentPending)
        XCTAssertTrue(state.canPay)
        XCTAssertTrue(state.showsPaidProgress)
        XCTAssertFalse(state.paymentFailed)
        XCTAssertTrue(state.canCancel(now: now))

        // Failed intent: retry offered, generic copy only.
        state = payment(.paymentPending, intent: .failed)
        XCTAssertTrue(state.canPay)
        XCTAssertTrue(state.paymentFailed)

        // Created/processing: in progress, no new attempt.
        for intent in [PaymentIntentStatus.created, .processing] {
            state = payment(.paymentPending, intent: intent)
            XCTAssertFalse(state.canPay)
            XCTAssertTrue(state.intentInProgress)
            XCTAssertFalse(state.paymentUnknown)
        }

        // Unknown intent blocks a new attempt (refresh only).
        for intent in [PaymentIntentStatus.unknownOutcome, .unknown("future_status")] {
            state = payment(.paymentPending, intent: intent)
            XCTAssertFalse(state.canPay)
            XCTAssertTrue(state.paymentUnknown)
        }

        // I paid, still pending: waiting on the others.
        state = payment(.paymentPending, obligation: .paid,
                        intent: .succeeded, paid: 2)
        XCTAssertFalse(state.canPay)
        XCTAssertTrue(state.isWaitingForOthers)

        // Confirmed: no pay, pre-start cancel only.
        state = payment(.confirmed, obligation: .paid,
                        intent: .succeeded, paid: 4)
        XCTAssertFalse(state.canPay)
        XCTAssertTrue(state.canCancel(now: now))
        state = payment(.confirmed, obligation: .paid,
                        intent: .succeeded, paid: 4,
                        startsAt: now.addingTimeInterval(-60))
        XCTAssertFalse(state.canCancel(now: now))

        // Waived confirmed: no payment UI, no paid count
        // (server paidCount is 0/4), cancel still allowed.
        state = payment(.confirmed, obligation: .waived,
                        amount: 0, paid: 0)
        XCTAssertTrue(state.isWaived)
        XCTAssertFalse(state.canPay)
        XCTAssertFalse(state.showsPaidProgress)
        XCTAssertTrue(state.canCancel(now: now))

        // Terminal states offer neither pay nor cancel; the
        // refund state rides on my obligation.
        for status in [ProposalStatus.paymentFailed, .expired,
                       .withdrawn, .invalidated, .declined,
                       .cancelled] {
            state = payment(status, obligation: .refundPending)
            XCTAssertFalse(state.canPay, "\(status)")
            XCTAssertFalse(state.canCancel(now: now), "\(status)")
            XCTAssertFalse(state.showsPaidProgress, "\(status)")
            XCTAssertTrue(status.isEnded, "\(status)")
        }

        // Held is display-only settlement checking.
        state = payment(.cancelled, obligation: .held)
        XCTAssertEqual(state.myObligation?.status, .held)
        XCTAssertFalse(state.canPay)
    }
    func testPayReunionRefetchesStatusAfterMutation() async throws {
        let service = ReunionPaymentStubService()
        let store = makeStore(service: service)
        let proposalId = ReunionPaymentStubService.proposalId
        await store.refreshPayment(proposalId: proposalId)
        XCTAssertTrue(
            try XCTUnwrap(store.payment(proposalId: proposalId).value)
                .canPay)
        let callsBefore = await service.statusCalls
        let intent = try await store.payReunion(
            proposalId: proposalId)
        XCTAssertEqual(intent.status, .created)
        XCTAssertEqual(intent.provider, "fake")
        // Replay returns a snapshot: status is always re-read.
        let callsAfter = await service.statusCalls
        XCTAssertGreaterThan(callsAfter, callsBefore)
        let payment = try XCTUnwrap(
            store.payment(proposalId: proposalId).value)
        XCTAssertEqual(payment.myIntent?.status, .created)
        XCTAssertFalse(payment.canPay)
        XCTAssertTrue(payment.intentInProgress)
    }

    func testPayUnknownOutcomeLocksCancelAndRetryReusesKey() async throws {
        let service = ReunionPaymentStubService()
        await service.failNextPay(with: .unknownOutcome)
        let store = makeStore(service: service)
        let proposalId = ReunionPaymentStubService.proposalId
        do {
            _ = try await store.payReunion(proposalId: proposalId)
            XCTFail("unknown outcome must throw")
        } catch let failure as FormationFailure {
            XCTAssertEqual(failure, .unknownOutcome)
        }
        XCTAssertTrue(store.hasUnknownOutcome(
            GroupFlowStore.Slot.payReunion(proposalId)))
        // The opposite action stays locked while the pay
        // outcome is unknown; nothing is dispatched.
        do {
            _ = try await store.cancelReunion(
                proposalId: proposalId)
            XCTFail("cancel must stay locked")
        } catch let failure as FormationFailure {
            XCTAssertEqual(failure, .invalidState)
        }
        let cancelKeys = await service.cancelKeys
        XCTAssertTrue(cancelKeys.isEmpty)
        // Explicit same-intent retry reuses the original key.
        _ = try await store.payReunion(proposalId: proposalId)
        let payKeys = await service.payKeys
        XCTAssertEqual(payKeys.count, 2)
        XCTAssertEqual(payKeys[0], payKeys[1])
        XCTAssertFalse(store.hasUnknownOutcome(
            GroupFlowStore.Slot.payReunion(proposalId)))
    }

    func testCancelUnknownOutcomeLocksPayAndRetryReusesKey() async throws {
        let service = ReunionPaymentStubService()
        await service.failNextCancel(with: .unknownOutcome)
        let store = makeStore(service: service)
        let proposalId = ReunionPaymentStubService.proposalId
        do {
            _ = try await store.cancelReunion(
                proposalId: proposalId)
            XCTFail("unknown outcome must throw")
        } catch let failure as FormationFailure {
            XCTAssertEqual(failure, .unknownOutcome)
        }
        XCTAssertTrue(store.hasUnknownOutcome(
            GroupFlowStore.Slot.cancelReunion(proposalId)))
        do {
            _ = try await store.payReunion(proposalId: proposalId)
            XCTFail("pay must stay locked")
        } catch let failure as FormationFailure {
            XCTAssertEqual(failure, .invalidState)
        }
        let payKeys = await service.payKeys
        XCTAssertTrue(payKeys.isEmpty)
        let result = try await store.cancelReunion(
            proposalId: proposalId)
        XCTAssertEqual(result.outcome, .cancelledHeldForReview)
        XCTAssertEqual(result.status, .cancelled)
        let cancelKeys = await service.cancelKeys
        XCTAssertEqual(cancelKeys.count, 2)
        XCTAssertEqual(cancelKeys[0], cancelKeys[1])
        XCTAssertEqual(
            store.payment(proposalId: proposalId).value?.status,
            .cancelled)
        XCTAssertEqual(
            store.proposal(id: proposalId).value?.status,
            .cancelled)
    }

    func testDissolvedGroupCanOpenHistoryWithoutNewProposal() async throws {
        let service = ReunionPaymentStubService()
        let proposal = try await service.proposal(id: ReunionPaymentStubService.proposalId)
        var group = try await DemoGroupService().group(id: proposal.groupId)
        group.status = .dissolved
        XCTAssertFalse(group.canProposeReunion)
        XCTAssertFalse(group.showsReunions([]))
        XCTAssertTrue(group.showsReunions([proposal]))
        var waived = proposal
        waived.myObligation = nil
        waived.status = .confirmed
        waived.meetingId = UUID()
        XCTAssertTrue(group.showsReunions([waived]))
    }

    func testRelaunchRetainsPaymentLockUntilExactReplaySucceeds() async throws {
        let service = ReunionPaymentStubService()
        let defaults = UserDefaults(suiteName: "reel.tests.group.\(UUID())")!
        let id = ReunionPaymentStubService.proposalId
        let slot = GroupFlowStore.Slot.payReunion(id)
        await service.failNextPay(with: .unknownOutcome)
        let original = makeStore(service: service, defaults: defaults)
        _ = try? await original.payReunion(proposalId: id)
        let reopened = makeStore(service: service, defaults: defaults)
        XCTAssertTrue(reopened.hasUnknownOutcome(slot))
        await service.failNextPay(with: .invalidState)
        do {
            _ = try await reopened.payReunion(proposalId: id)
            XCTFail("A rejection cannot prove the original outcome")
        } catch {
            XCTAssertEqual(FormationFailure(error), .invalidState)
        }
        XCTAssertTrue(reopened.hasUnknownOutcome(slot))
        do {
            _ = try await reopened.cancelReunion(proposalId: id)
            XCTFail("The opposite action must remain locked")
        } catch {
            XCTAssertEqual(FormationFailure(error), .invalidState)
        }
        _ = try await reopened.payReunion(proposalId: id)
        XCTAssertFalse(reopened.hasUnknownOutcome(slot))
        let keys = await service.payKeys
        XCTAssertEqual(keys.count, 3)
        XCTAssertEqual(Set(keys).count, 1)
        _ = try await reopened.cancelReunion(proposalId: id)
        let cancels = await service.cancelKeys
        XCTAssertEqual(cancels.count, 1)
    }

    func testPaymentSessionFailurePromotesAndPreservesPendingIntent() async {
        let service = ReunionPaymentStubService()
        let store = makeStore(service: service)
        let id = ReunionPaymentStubService.proposalId
        await service.failNextPay(with: .unknownOutcome)
        _ = try? await store.payReunion(proposalId: id)
        await store.refreshPayment(proposalId: id)
        var promoted: FormationFailure?
        store.onSessionFailure = { promoted = $0 }
        await service.failStatus(with: .accountRestricted)
        await store.refreshPayment(proposalId: id)
        XCTAssertEqual(promoted, .accountRestricted)
        XCTAssertNil(store.payment(proposalId: id).value)
        XCTAssertTrue(store.hasUnknownOutcome(GroupFlowStore.Slot.payReunion(id)))
    }

    func testGroupAndProposalDenialsDiscardLatePaymentResponses() async {
        for denyGroup in [true, false] {
            let service = ReunionPaymentStubService()
            let store = makeStore(service: service)
            let id = ReunionPaymentStubService.proposalId
            await store.refreshProposal(id: id)
            await store.refreshPayment(proposalId: id)
            let gate = GroupGate()
            await service.pauseStatus(gate)
            let pending = Task { await store.refreshPayment(proposalId: id) }
            await gate.waitUntilEntered()
            if denyGroup {
                await store.refreshGroup(id: DemoGroupService.groupId)
            } else {
                await service.denyProposal()
                await store.refreshProposal(id: id)
            }
            XCTAssertNil(store.payment(proposalId: id).value)
            await gate.release()
            await pending.value
            XCTAssertNil(store.payment(proposalId: id).value)
            XCTAssertFalse(store.payment(proposalId: id).isLoading)
            XCTAssertTrue(store.paymentDenied(id))
            await store.refreshPayment(proposalId: id)
            XCTAssertNil(store.payment(proposalId: id).value)
            do {
                _ = try await store.payReunion(proposalId: id)
                XCTFail("The denied payment cannot be retried")
            } catch {
                XCTAssertEqual(FormationFailure(error), .unavailable)
            }
            let keys = await service.payKeys
            XCTAssertTrue(keys.isEmpty)
        }
    }

    func testPaymentDefinitiveDenialClearsProjection() async throws {
        let service = ReunionPaymentStubService()
        let store = makeStore(service: service)
        let proposalId = ReunionPaymentStubService.proposalId
        await store.refreshPayment(proposalId: proposalId)
        XCTAssertNotNil(store.payment(proposalId: proposalId).value)

        // Transient failure keeps the last good projection.
        await service.failStatus(with: .unknownOutcome)
        await store.refreshPayment(proposalId: proposalId)
        XCTAssertNotNil(store.payment(proposalId: proposalId).value)
        XCTAssertEqual(
            store.payment(proposalId: proposalId).failure,
            .unknownOutcome)

        // Definitive denial clears it and closes actions.
        await service.failStatus(with: .unavailable)
        await store.refreshPayment(proposalId: proposalId)
        XCTAssertNil(store.payment(proposalId: proposalId).value)
        XCTAssertEqual(
            store.payment(proposalId: proposalId).failure,
            .unavailable)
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
    func reunionPaymentStatus(proposalId: UUID) async throws -> ReunionPaymentStatus { try fail() }
    func createReunionPaymentIntent(proposalId: UUID, idempotencyKey: UUID) async throws -> ReunionPaymentIntentResult { try fail() }
    func cancelReunionPayment(proposalId: UUID, idempotencyKey: UUID) async throws -> ReunionPaymentCancelResult { try fail() }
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
    func reunionPaymentStatus(proposalId: UUID) async throws -> ReunionPaymentStatus {
        throw FormationFailure.invalidState
    }
    func createReunionPaymentIntent(proposalId: UUID, idempotencyKey: UUID) async throws -> ReunionPaymentIntentResult {
        throw FormationFailure.invalidState
    }
    func cancelReunionPayment(proposalId: UUID, idempotencyKey: UUID) async throws -> ReunionPaymentCancelResult {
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
    func reunionPaymentStatus(proposalId: UUID) async throws -> ReunionPaymentStatus { try fail() }
    func createReunionPaymentIntent(proposalId: UUID, idempotencyKey: UUID) async throws -> ReunionPaymentIntentResult { try fail() }
    func cancelReunionPayment(proposalId: UUID, idempotencyKey: UUID) async throws -> ReunionPaymentCancelResult { try fail() }
}

/// Scripted .034 reunion payment service: one pending
/// proposal whose payment projection the tests mutate.
private actor ReunionPaymentStubService: GroupService {
    static let proposalId = UUID(
        uuidString: "66666666-6666-4666-8666-666666666666")!
    private(set) var payKeys: [UUID] = []
    private(set) var cancelKeys: [UUID] = []
    private(set) var statusCalls = 0
    private var nextPayError: FormationFailure?
    private var nextCancelError: FormationFailure?
    private var statusError: FormationFailure?
    private var statusGate: GroupGate?
    private var proposalDenied = false

    func pauseStatus(_ gate: GroupGate) { statusGate = gate }
    func denyProposal() { proposalDenied = true }
    private var payment: ReunionPaymentStatus

    init() {
        let now = Date()
        payment = ReunionPaymentStatus(
            proposalId: Self.proposalId, status: .paymentPending,
            reservationState: .tentative, amountKrw: 10_000,
            currency: "KRW", paidCount: 1, totalCount: 4,
            paymentDeadline: now.addingTimeInterval(3600),
            confirmedAt: nil, graceUntil: nil,
            fullRefundUntil: nil,
            meetingStartsAt: now.addingTimeInterval(24 * 3600),
            meetingEndsAt: now.addingTimeInterval(27 * 3600),
            myObligation: MyObligation(
                obligationId: UUID(), status: .due,
                paidAt: nil, refundedAt: nil),
            myIntent: nil)
    }

    func failNextPay(with failure: FormationFailure) {
        nextPayError = failure
    }
    func failNextCancel(with failure: FormationFailure) {
        nextCancelError = failure
    }
    func failStatus(with failure: FormationFailure?) {
        statusError = failure
    }

    private func proposalFixture() -> ReunionProposal {
        ReunionProposal(
            id: Self.proposalId, groupId: DemoGroupService.groupId,
            status: payment.status, proposedByMe: false,
            proposerRef: .opponentA,
            startsAt: payment.meetingStartsAt ?? Date(),
            endsAt: payment.meetingEndsAt ?? Date(),
            regionCode: nil, anywhere: true,
            activityCodes: ["meal"], waiverRequested: false,
            consentDeadline: Date(), termsDigest: "digest",
            myDecision: .consent, myConsentWaiver: false,
            consentedCount: 4, waiverConsentedCount: 0,
            meetingId: nil,
            myObligation: payment.myObligation.map {
                ReunionObligation(status: $0.status,
                                  amountKrw: payment.amountKrw,
                                  paymentDeadline:
                                    payment.paymentDeadline)
            },
            revision: 2, createdAt: Date())
    }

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
        [proposalFixture()]
    }
    func proposal(id: UUID) async throws -> ReunionProposal {
        if proposalDenied { throw FormationFailure.unavailable }
        return proposalFixture()
    }
    func decideConsent(proposalId: UUID, decision: ReunionConsentDecision, consentWaiver: Bool, termsDigest: String, idempotencyKey: UUID) async throws -> ReunionProposal {
        throw FormationFailure.invalidState
    }
    func withdrawProposal(proposalId: UUID, idempotencyKey: UUID) async throws -> ReunionProposal {
        throw FormationFailure.invalidState
    }
    func reunionPaymentStatus(proposalId: UUID) async throws -> ReunionPaymentStatus {
        if let statusGate { await statusGate.enterAndWait() }
        statusCalls += 1
        if let statusError { throw statusError }
        return payment
    }
    func createReunionPaymentIntent(proposalId: UUID, idempotencyKey: UUID) async throws -> ReunionPaymentIntentResult {
        payKeys.append(idempotencyKey)
        if let nextPayError {
            self.nextPayError = nil
            throw nextPayError
        }
        let intent = ReunionPaymentIntent(
            intentId: UUID(), status: .created)
        payment.myIntent = intent
        return ReunionPaymentIntentResult(
            proposalId: proposalId, intentId: intent.intentId,
            obligationId: payment.myObligation?.obligationId
                ?? UUID(),
            provider: "fake", status: .created,
            amountKrw: payment.amountKrw, currency: "KRW",
            paymentDeadline: payment.paymentDeadline)
    }
    func cancelReunionPayment(proposalId: UUID, idempotencyKey: UUID) async throws -> ReunionPaymentCancelResult {
        cancelKeys.append(idempotencyKey)
        if let nextCancelError {
            self.nextCancelError = nil
            throw nextCancelError
        }
        payment.status = .cancelled
        payment.myObligation?.status = .held
        return ReunionPaymentCancelResult(
            proposalId: proposalId, status: .cancelled,
            outcome: .cancelledHeldForReview, payment: payment)
    }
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
        XCTAssertEqual(proposed.status, .paymentPending)
        XCTAssertEqual(proposed.myObligation?.status, .due)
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

    // MARK: .034 reunion payment wire contract (handoff 19)

    private var reunionPaymentJSON: String {
        """
        {"data":{"proposalId":"\(proposalId)",
        "status":"payment_pending","reservationState":"tentative",
        "amountKrw":10000,"currency":"KRW",
        "paidCount":2,"totalCount":4,
        "paymentDeadline":"2026-12-27T19:00:00+09:00",
        "confirmedAt":null,"graceUntil":null,
        "fullRefundUntil":"2026-12-29T12:00:00+09:00",
        "meetingStartsAt":"2026-12-30T18:00:00+09:00",
        "meetingEndsAt":"2026-12-30T21:00:00+09:00",
        "myObligation":{"obligationId":"dddddddd-dddd-4ddd-8ddd-dddddddddddd",
        "status":"due","paidAt":null,"refundedAt":null},
        "myIntent":{"intentId":"eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee",
        "status":"failed","failureCode":"provider_declined",
        "failureGuidance":"결제 수단을 확인해 주세요."}}}
        """
    }

    func testReunionPaymentStatusAndIntentWireShapes() async throws {
        let recorder = GroupRecordingTransport()
        let payment = reunionPaymentJSON
        let proposalId = self.proposalId
        recorder.handler = { path, _ in
            if path.hasSuffix("reunion_payment_intent_create") {
                return (200, """
                {"data":{"proposalId":"\(proposalId)",
                "intentId":"ffffffff-ffff-4fff-8fff-ffffffffffff",
                "obligationId":"dddddddd-dddd-4ddd-8ddd-dddddddddddd",
                "provider":"fake","status":"created",
                "amountKrw":10000,"currency":"KRW",
                "paymentDeadline":"2026-12-27T19:00:00+09:00"}}
                """)
            }
            return (200, payment)
        }
        let service = try makeService(recorder)
        let id = try XCTUnwrap(UUID(uuidString: proposalId))
        let status = try await service.reunionPaymentStatus(
            proposalId: id)
        // Failed intent (.048): retry offered, server
        // guidance decoded for display instead of generic
        // copy.
        XCTAssertTrue(status.canPay)
        XCTAssertTrue(status.paymentFailed)
        XCTAssertEqual(status.myIntent?.failureCode,
                       "provider_declined")
        XCTAssertEqual(status.paymentFailureGuidance,
                       "결제 수단을 확인해 주세요.")
        XCTAssertTrue(status.showsPaidProgress)
        XCTAssertEqual(status.paidCount, 2)
        XCTAssertEqual(status.reservationState, .tentative)

        let key = UUID()
        let intent = try await service.createReunionPaymentIntent(
            proposalId: id, idempotencyKey: key)
        XCTAssertEqual(intent.status, .created)
        XCTAssertEqual(intent.proposalId, id)
        XCTAssertEqual(recorder.requests.map(\.path),
                       ["/rest/v1/rpc/reunion_payment_status",
                        "/rest/v1/rpc/reunion_payment_intent_create"])
        let body = try XCTUnwrap(recorder.requests.last?.body)
        XCTAssertEqual(body["p_proposal_id"] as? String, proposalId)
        XCTAssertEqual(body["p_idempotency_key"] as? String,
                       key.uuidString.lowercased())
        // Amount/currency are server-derived, never sent.
        XCTAssertNil(body["amountKrw"])
        XCTAssertNil(body["p_amount_krw"])
        XCTAssertNil(body["p_currency"])
    }

    func testReunionPaymentWaivedProjectionHidesPaidCount() async throws {
        let recorder = GroupRecordingTransport()
        let proposalId = self.proposalId
        recorder.handler = { _, _ in
            (200, """
            {"data":{"proposalId":"\(proposalId)",
            "status":"confirmed","reservationState":"confirmed",
            "amountKrw":0,"currency":"KRW",
            "paidCount":0,"totalCount":4,
            "paymentDeadline":null,
            "confirmedAt":"2026-12-27T18:10:00+09:00",
            "graceUntil":"2026-12-27T18:40:00+09:00",
            "fullRefundUntil":null,
            "meetingStartsAt":"2026-12-30T18:00:00+09:00",
            "meetingEndsAt":"2026-12-30T21:00:00+09:00",
            "myObligation":{"obligationId":"dddddddd-dddd-4ddd-8ddd-dddddddddddd",
            "status":"waived","paidAt":null,"refundedAt":null},
            "myIntent":null}}
            """)
        }
        let service = try makeService(recorder)
        let status = try await service.reunionPaymentStatus(
            proposalId: XCTUnwrap(UUID(uuidString: proposalId)))
        XCTAssertTrue(status.isWaived)
        XCTAssertFalse(status.canPay)
        // paidCount does not count waived obligations: the
        // 0/4 must never be shown as payment progress.
        XCTAssertFalse(status.showsPaidProgress)
        XCTAssertNil(status.myIntent)
    }

    func testReunionPaymentCancelWireShape() async throws {
        let recorder = GroupRecordingTransport()
        let proposalId = self.proposalId
        recorder.handler = { _, _ in
            (200, """
            {"data":{"proposalId":"\(proposalId)",
            "status":"cancelled",
            "outcome":"cancelled_held_for_review",
            "payment":{"proposalId":"\(proposalId)",
            "status":"cancelled","reservationState":"released",
            "amountKrw":10000,"currency":"KRW",
            "paidCount":3,"totalCount":4,
            "paymentDeadline":"2026-12-27T19:00:00+09:00",
            "confirmedAt":"2026-12-27T18:10:00+09:00",
            "graceUntil":null,"fullRefundUntil":null,
            "meetingStartsAt":"2026-12-30T18:00:00+09:00",
            "meetingEndsAt":"2026-12-30T21:00:00+09:00",
            "myObligation":{"obligationId":"dddddddd-dddd-4ddd-8ddd-dddddddddddd",
            "status":"held","paidAt":"2026-12-27T18:05:00+09:00",
            "refundedAt":null},
            "myIntent":{"intentId":"eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee",
            "status":"succeeded"}}}}
            """)
        }
        let service = try makeService(recorder)
        let key = UUID()
        let result = try await service.cancelReunionPayment(
            proposalId: XCTUnwrap(UUID(uuidString: proposalId)),
            idempotencyKey: key)
        XCTAssertEqual(result.status, .cancelled)
        XCTAssertEqual(result.outcome, .cancelledHeldForReview)
        XCTAssertEqual(result.payment.myObligation?.status, .held)
        XCTAssertEqual(recorder.requests.last?.path,
                       "/rest/v1/rpc/reunion_payment_cancel")
        let body = try XCTUnwrap(recorder.requests.last?.body)
        XCTAssertEqual(body["p_proposal_id"] as? String, proposalId)
        XCTAssertEqual(body["p_idempotency_key"] as? String,
                       key.uuidString.lowercased())
    }

    func testReunionPaymentErrorMapping() async throws {
        // SQL is canonical: the idempotency key conflict is
        // PT422, not PT409.
        let cases: [(Int, String, FormationFailure)] = [
            (422, "IDEMPOTENCY_KEY_CONFLICT", .idempotencyConflict),
            (422, "VALIDATION_FAILED", .validation),
            (409, "INVALID_STATE", .invalidState),
            (409, "PAYMENT_ALREADY_PAID", .paymentAlreadyPaid),
            (409, "PAYMENT_INTENT_ACTIVE", .paymentIntentActive),
            (409, "PAYMENT_DEADLINE_PASSED", .paymentDeadlinePassed),
            (403, "ACCOUNT_RESTRICTED", .accountRestricted),
            (404, "RESOURCE_NOT_FOUND", .unavailable),
            (401, "UNAUTHENTICATED", .unauthenticated),
        ]
        for (status, code, expected) in cases {
            let recorder = GroupRecordingTransport()
            recorder.handler = { _, _ in
                (status,
                 "{\"code\":\"PT\(status)\",\"message\":\"\(code)\"}")
            }
            let service = try makeService(recorder)
            do {
                _ = try await service.createReunionPaymentIntent(
                    proposalId: XCTUnwrap(
                        UUID(uuidString: proposalId)),
                    idempotencyKey: UUID())
                XCTFail("\(code) must be rejected")
            } catch {
                XCTAssertEqual(FormationFailure(error), expected,
                               code)
            }
        }
    }
}
