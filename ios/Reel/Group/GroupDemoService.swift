#if DEBUG || REEL_DEMO
import Foundation

// Explicit mock fixture for S3-D screen development.
// Debug/Demo builds only; Release uses ServerGroupService
// through the server composition root
// (UnconnectedGroupService without a session), and the
// release isolation check must not find this type there.
// Fixture transitions decide no policy: they only make every
// screen state reachable (retention voting, retained,
// dissolved result-only, waiver and deposit proposals).

actor DemoGroupService: GroupService {
    static let groupId = UUID(
        uuidString: "33333333-3333-4333-8333-333333333333")!
    static let meetingId = UUID(
        uuidString: "44444444-4444-4444-8444-444444444444")!

    private var group: MeetingGroup
    private var proposalList: [ReunionProposal] = []
    private var paymentIntents: [UUID: ReunionPaymentIntent] = [:]
    private var receipts: Set<UUID> = []

    init() {
        let now = Date()
        group = MeetingGroup(
            id: Self.groupId, status: .retentionVoting,
            originMeetingId: Self.meetingId,
            retentionMeetingId: Self.meetingId,
            retentionDeadline: now.addingTimeInterval(20 * 3600),
            myVote: nil,
            members: [
                GroupMember(ref: .me, nickname: "나", left: false),
                GroupMember(ref: .teammate, nickname: "친구",
                            left: false),
                GroupMember(ref: .opponentA, nickname: "상대 A",
                            left: false),
                GroupMember(ref: .opponentB, nickname: "상대 B",
                            left: false),
            ],
            revision: 1)
    }

    func groups() async throws -> [MeetingGroup] { [group] }
    func group(id: UUID) async throws -> MeetingGroup { group }
    func groupForApplication(applicationId: UUID) async throws -> MeetingGroup {
        group
    }

    func voteRetention(groupId: UUID, meetingId: UUID,
                       decision: RetentionDecision,
                       idempotencyKey: UUID) async throws -> MeetingGroup {
        if receipts.contains(idempotencyKey) { return group }
        guard group.canVote else {
            throw FormationFailure.invalidState
        }
        receipts.insert(idempotencyKey)
        group.myVote = decision
        // Fixture only: retain completes the round so the
        // reunion screens are reachable; decline shows the
        // result-only dissolution.
        group.status = decision == .retain ? .retained : .dissolved
        group.revision += 1
        return group
    }

    func leaveGroup(groupId: UUID,
                    idempotencyKey: UUID) async throws -> MeetingGroup {
        if receipts.contains(idempotencyKey) { return group }
        receipts.insert(idempotencyKey)
        if let index = group.members.firstIndex(
            where: { $0.ref == .me }) {
            group.members[index].left = true
        }
        group.status = .dissolved
        group.revision += 1
        return group
    }

    func proposeReunion(groupId: UUID, input: ReunionInput,
                        idempotencyKey: UUID) async throws -> ReunionProposal {
        if receipts.contains(idempotencyKey),
           let existing = proposalList.last {
            return existing
        }
        guard group.canProposeReunion else {
            throw FormationFailure.invalidState
        }
        receipts.insert(idempotencyKey)
        let now = Date()
        let proposal = ReunionProposal(
            id: UUID(), groupId: groupId, status: .proposed,
            proposedByMe: true, proposerRef: .me,
            startsAt: input.startsAt, endsAt: input.endsAt,
            regionCode: input.anywhere ? nil : input.regionCode,
            anywhere: input.anywhere,
            activityCodes: input.activityCodes,
            waiverRequested: input.waiverRequested,
            consentDeadline: min(
                now.addingTimeInterval(24 * 3600),
                input.startsAt.addingTimeInterval(-15 * 60)),
            termsDigest: "demo-\(idempotencyKey.uuidString)",
            myDecision: .consent,
            myConsentWaiver: input.waiverRequested,
            consentedCount: 1,
            waiverConsentedCount: input.waiverRequested ? 1 : 0,
            meetingId: nil, myObligation: nil,
            revision: 1, createdAt: now)
        proposalList.append(proposal)
        return proposal
    }

    func proposals(groupId: UUID) async throws -> [ReunionProposal] {
        proposalList
    }

    func proposal(id: UUID) async throws -> ReunionProposal {
        guard let proposal = proposalList.first(
            where: { $0.id == id }) else {
            throw FormationFailure.unavailable
        }
        return proposal
    }

    func decideConsent(proposalId: UUID,
                       decision: ReunionConsentDecision,
                       consentWaiver: Bool, termsDigest: String,
                       idempotencyKey: UUID) async throws -> ReunionProposal {
        guard let index = proposalList.firstIndex(
            where: { $0.id == proposalId }) else {
            throw FormationFailure.unavailable
        }
        if receipts.contains(idempotencyKey) {
            return proposalList[index]
        }
        guard proposalList[index].termsDigest == termsDigest else {
            throw FormationFailure.versionConflict
        }
        guard proposalList[index].canDecide else {
            throw FormationFailure.invalidState
        }
        receipts.insert(idempotencyKey)
        proposalList[index].myDecision = decision
        proposalList[index].myConsentWaiver = consentWaiver
        if decision == .decline
            || (proposalList[index].waiverRequested
                && !consentWaiver) {
            proposalList[index].status = .declined
        } else {
            proposalList[index].consentedCount += 1
            if consentWaiver {
                proposalList[index].waiverConsentedCount += 1
            }
            proposalList[index].status = .consenting
        }
        proposalList[index].revision += 1
        return proposalList[index]
    }

    func withdrawProposal(proposalId: UUID,
                          idempotencyKey: UUID) async throws -> ReunionProposal {
        guard let index = proposalList.firstIndex(
            where: { $0.id == proposalId }) else {
            throw FormationFailure.unavailable
        }
        if receipts.contains(idempotencyKey) {
            return proposalList[index]
        }
        guard proposalList[index].canWithdraw else {
            throw FormationFailure.invalidState
        }
        receipts.insert(idempotencyKey)
        proposalList[index].status = .withdrawn
        proposalList[index].revision += 1
        return proposalList[index]
    }

    // MARK: Reunion payment fixture (.034 shapes only)

    private func paymentStatus(
        _ proposal: ReunionProposal
    ) -> ReunionPaymentStatus {
        let waived = proposal.waiverRequested
        return ReunionPaymentStatus(
            proposalId: proposal.id,
            status: proposal.status,
            reservationState: proposal.status == .confirmed
                ? .confirmed
                : proposal.status == .paymentPending
                    ? .tentative : nil,
            amountKrw: waived ? 0 : 10_000,
            currency: "KRW",
            // Fixture mirrors the server definition: waived
            // obligations are not counted as paid.
            paidCount: proposal.myObligation?.status == .paid
                ? 1 : 0,
            totalCount: proposal.myObligation == nil ? 0 : 4,
            paymentDeadline: proposal.myObligation?.paymentDeadline,
            confirmedAt: nil, graceUntil: nil,
            fullRefundUntil: nil,
            meetingStartsAt: proposal.startsAt,
            meetingEndsAt: proposal.endsAt,
            myObligation: proposal.myObligation.map {
                MyObligation(obligationId: proposal.id,
                             status: $0.status,
                             paidAt: nil, refundedAt: nil)
            },
            myIntent: waived ? nil : paymentIntents[proposal.id])
    }

    func reunionPaymentStatus(
        proposalId: UUID
    ) async throws -> ReunionPaymentStatus {
        guard let proposal = proposalList.first(
            where: { $0.id == proposalId }) else {
            throw FormationFailure.unavailable
        }
        return paymentStatus(proposal)
    }

    func createReunionPaymentIntent(
        proposalId: UUID, idempotencyKey: UUID
    ) async throws -> ReunionPaymentIntentResult {
        guard let proposal = proposalList.first(
            where: { $0.id == proposalId }) else {
            throw FormationFailure.unavailable
        }
        let status = paymentStatus(proposal)
        if receipts.contains(idempotencyKey),
           let intent = paymentIntents[proposalId] {
            return ReunionPaymentIntentResult(
                proposalId: proposalId, intentId: intent.intentId,
                obligationId: proposalId, provider: "fake",
                status: intent.status, amountKrw: status.amountKrw,
                currency: "KRW",
                paymentDeadline: status.paymentDeadline)
        }
        guard status.canPay else {
            throw FormationFailure.invalidState
        }
        receipts.insert(idempotencyKey)
        let intent = ReunionPaymentIntent(
            intentId: UUID(), status: .created)
        paymentIntents[proposalId] = intent
        return ReunionPaymentIntentResult(
            proposalId: proposalId, intentId: intent.intentId,
            obligationId: proposalId, provider: "fake",
            status: .created, amountKrw: status.amountKrw,
            currency: "KRW",
            paymentDeadline: status.paymentDeadline)
    }

    func cancelReunionPayment(
        proposalId: UUID, idempotencyKey: UUID
    ) async throws -> ReunionPaymentCancelResult {
        guard let index = proposalList.firstIndex(
            where: { $0.id == proposalId }) else {
            throw FormationFailure.unavailable
        }
        if !receipts.contains(idempotencyKey) {
            guard paymentStatus(proposalList[index])
                .canCancel(now: Date()) else {
                throw FormationFailure.invalidState
            }
            receipts.insert(idempotencyKey)
            proposalList[index].status =
                proposalList[index].status == .confirmed
                    ? .cancelled : .withdrawn
            proposalList[index].revision += 1
        }
        return ReunionPaymentCancelResult(
            proposalId: proposalId,
            status: proposalList[index].status,
            outcome: .cancelledFullRefund,
            payment: paymentStatus(proposalList[index]))
    }
}
#endif
