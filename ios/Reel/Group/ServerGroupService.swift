import Foundation

// Server adapter for Sprint 3 S3-D, aligned to the landed
// S3-C contract (.028, PR #135; handoff 16):
//
// - group_list/group_get/group_for_application/
//   group_retention_vote/group_leave and reunion_propose/
//   reunion_list/reunion_get/reunion_consent_decide/
//   reunion_withdraw are authenticated, member-only and
//   existence-hidden (PT404); the journal key is forwarded
//   unchanged as p_idempotency_key.
// - GroupDTO/ProposalDTO decode directly; members and the
//   proposer are opaque refs, and no dissolution reason,
//   decliner or block fact is projected (result only).
// - reunion_payment_status/reunion_payment_intent_create/
//   reunion_payment_cancel are the .034 contract (handoff
//   19). Amount/currency are never parameters; the journal
//   key is forwarded unchanged as p_idempotency_key. Error
//   codes reuse FormationFailure mapping (PT404 unavailable,
//   PT403 ACCOUNT_RESTRICTED, PT422 VALIDATION_FAILED /
//   IDEMPOTENCY_KEY_CONFLICT, PT409 INVALID_STATE /
//   PAYMENT_ALREADY_PAID / PAYMENT_INTENT_ACTIVE /
//   PAYMENT_DEADLINE_PASSED, PT401 unauthenticated).

struct ServerGroupService: GroupService {
    let api: FormationAPI

    // MARK: Wire DTOs

    private struct MemberDTO: Decodable {
        let ref: String
        let nickname: String?
        let left: Bool
    }
    private struct GroupDTO: Decodable {
        let groupId: UUID
        let status: String
        let originMeetingId: UUID
        let retentionMeetingId: UUID?
        let retentionDeadline: Date?
        let myVote: String?
        let members: [MemberDTO]
        let revision: Int
    }
    private struct GroupListDTO: Decodable {
        let groups: [GroupDTO]
    }
    private struct ObligationDTO: Decodable {
        let status: String
        let amountKrw: Int
        let paymentDeadline: Date?
    }
    private struct ProposalDTO: Decodable {
        let proposalId: UUID
        let groupId: UUID
        let status: String
        let proposedByMe: Bool
        let proposerRef: String
        let startsAt: Date
        let endsAt: Date
        let regionCode: String?
        let anywhere: Bool
        let activityCodes: [String]
        let waiverRequested: Bool
        let consentDeadline: Date
        let termsDigest: String
        let myDecision: String?
        let myConsentWaiver: Bool
        let consentedCount: Int
        let waiverConsentedCount: Int
        let meetingId: UUID?
        let myObligation: ObligationDTO?
        let revision: Int
        let createdAt: Date
    }
    private struct ProposalListDTO: Decodable {
        let proposals: [ProposalDTO]
    }
    private struct PaymentObligationDTO: Decodable {
        let obligationId: UUID
        let status: String
        let paidAt: Date?
        let refundedAt: Date?
    }
    /// .048 projects the normalized failureCode and fixed
    /// failureGuidance for reunion intents too; both null
    /// unless the intent is a confirmed failure.
    private struct PaymentIntentSummaryDTO: Decodable {
        let intentId: UUID
        let status: String
        let failureCode: String?
        let failureGuidance: String?
    }
    private struct PaymentStatusDTO: Decodable {
        let proposalId: UUID
        let status: String
        let reservationState: String?
        let amountKrw: Int
        let currency: String
        let paidCount: Int
        let totalCount: Int
        let paymentDeadline: Date?
        let confirmedAt: Date?
        let graceUntil: Date?
        let fullRefundUntil: Date?
        let meetingStartsAt: Date?
        let meetingEndsAt: Date?
        let myObligation: PaymentObligationDTO?
        let myIntent: PaymentIntentSummaryDTO?
    }
    private struct PaymentIntentDTO: Decodable {
        let proposalId: UUID
        let intentId: UUID
        let obligationId: UUID
        let provider: String
        let status: String
        let amountKrw: Int
        let currency: String
        let paymentDeadline: Date?
    }
    private struct PaymentCancelDTO: Decodable {
        let proposalId: UUID
        let status: String
        let outcome: String
        let payment: PaymentStatusDTO
    }

    // MARK: Request bodies

    private struct EmptyBody: Encodable {}
    private struct GroupIdBody: Encodable {
        let p_group_id: String
    }
    private struct ApplicationIdBody: Encodable {
        let p_application_id: String
    }
    private struct VoteBody: Encodable {
        let p_group_id: String
        let p_meeting_id: String
        let p_decision: String
    }
    private struct ProposeBody: Encodable {
        let p_group_id: String
        let p_starts_at: String
        let p_ends_at: String
        /// Explicit null when anywhere (PostgREST cannot match
        /// a no-default parameter that is absent).
        let p_region_code: FormationNullable<String>
        let p_anywhere: Bool
        let p_activity_codes: [String]
        let p_waiver_requested: Bool
    }
    private struct ProposalIdBody: Encodable {
        let p_proposal_id: String
    }
    private struct DecideBody: Encodable {
        let p_proposal_id: String
        let p_decision: String
        let p_consent_waiver: Bool
        let p_terms_digest: String
    }

    // MARK: Mapping

    private static func iso(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = TimeZone(identifier: "Asia/Seoul")
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }

    private func id(_ value: UUID) -> String {
        value.uuidString.lowercased()
    }

    private func group(_ dto: GroupDTO) -> MeetingGroup {
        MeetingGroup(
            id: dto.groupId,
            status: GroupStatus(rawValue: dto.status),
            originMeetingId: dto.originMeetingId,
            retentionMeetingId: dto.retentionMeetingId,
            retentionDeadline: dto.retentionDeadline,
            myVote: dto.myVote.map(RetentionDecision.init(rawValue:)),
            members: dto.members.map {
                GroupMember(ref: GroupMemberRef(rawValue: $0.ref),
                            nickname: $0.nickname, left: $0.left)
            },
            revision: dto.revision)
    }

    private func proposal(_ dto: ProposalDTO) -> ReunionProposal {
        ReunionProposal(
            id: dto.proposalId,
            groupId: dto.groupId,
            status: ProposalStatus(rawValue: dto.status),
            proposedByMe: dto.proposedByMe,
            proposerRef: GroupMemberRef(rawValue: dto.proposerRef),
            startsAt: dto.startsAt,
            endsAt: dto.endsAt,
            regionCode: dto.regionCode,
            anywhere: dto.anywhere,
            activityCodes: dto.activityCodes,
            waiverRequested: dto.waiverRequested,
            consentDeadline: dto.consentDeadline,
            termsDigest: dto.termsDigest,
            myDecision: dto.myDecision.map(
                ReunionConsentDecision.init(rawValue:)),
            myConsentWaiver: dto.myConsentWaiver,
            consentedCount: dto.consentedCount,
            waiverConsentedCount: dto.waiverConsentedCount,
            meetingId: dto.meetingId,
            myObligation: dto.myObligation.map {
                ReunionObligation(
                    status: ObligationStatus(rawValue: $0.status),
                    amountKrw: $0.amountKrw,
                    paymentDeadline: $0.paymentDeadline)
            },
            revision: dto.revision,
            createdAt: dto.createdAt)
    }

    private func payment(_ dto: PaymentStatusDTO) -> ReunionPaymentStatus {
        ReunionPaymentStatus(
            proposalId: dto.proposalId,
            status: ProposalStatus(rawValue: dto.status),
            reservationState: dto.reservationState.map(
                ReservationState.init(rawValue:)),
            amountKrw: dto.amountKrw,
            currency: dto.currency,
            paidCount: dto.paidCount,
            totalCount: dto.totalCount,
            paymentDeadline: dto.paymentDeadline,
            confirmedAt: dto.confirmedAt,
            graceUntil: dto.graceUntil,
            fullRefundUntil: dto.fullRefundUntil,
            meetingStartsAt: dto.meetingStartsAt,
            meetingEndsAt: dto.meetingEndsAt,
            myObligation: dto.myObligation.map {
                MyObligation(
                    obligationId: $0.obligationId,
                    status: ObligationStatus(rawValue: $0.status),
                    paidAt: $0.paidAt, refundedAt: $0.refundedAt)
            },
            myIntent: dto.myIntent.map {
                ReunionPaymentIntent(
                    intentId: $0.intentId,
                    status: PaymentIntentStatus(rawValue: $0.status),
                    failureCode: $0.failureCode,
                    failureGuidance: $0.failureGuidance)
            })
    }

    // MARK: Group

    func groups() async throws -> [MeetingGroup] {
        let dto = try await api.groupRead(
            "group_list", EmptyBody(), GroupListDTO.self)
        return dto.groups.map(group)
    }

    func group(id: UUID) async throws -> MeetingGroup {
        let dto = try await api.groupRead(
            "group_get", GroupIdBody(p_group_id: self.id(id)),
            GroupDTO.self)
        return group(dto)
    }

    func groupForApplication(applicationId: UUID) async throws -> MeetingGroup {
        let dto = try await api.groupRead(
            "group_for_application",
            ApplicationIdBody(p_application_id: id(applicationId)),
            GroupDTO.self)
        return group(dto)
    }

    func voteRetention(groupId: UUID, meetingId: UUID,
                       decision: RetentionDecision,
                       idempotencyKey: UUID) async throws -> MeetingGroup {
        let dto = try await api.groupMutate(
            "group_retention_vote",
            VoteBody(p_group_id: id(groupId),
                     p_meeting_id: id(meetingId),
                     p_decision: decision.rawValue),
            key: idempotencyKey, GroupDTO.self)
        return group(dto)
    }

    func leaveGroup(groupId: UUID,
                    idempotencyKey: UUID) async throws -> MeetingGroup {
        let dto = try await api.groupMutate(
            "group_leave", GroupIdBody(p_group_id: id(groupId)),
            key: idempotencyKey, GroupDTO.self)
        return group(dto)
    }

    // MARK: Reunion

    func proposeReunion(groupId: UUID, input: ReunionInput,
                        idempotencyKey: UUID) async throws -> ReunionProposal {
        let dto = try await api.groupMutate(
            "reunion_propose",
            ProposeBody(
                p_group_id: id(groupId),
                p_starts_at: Self.iso(input.startsAt),
                p_ends_at: Self.iso(input.endsAt),
                p_region_code: FormationNullable(
                    input.anywhere ? nil : input.regionCode),
                p_anywhere: input.anywhere,
                p_activity_codes: input.activityCodes,
                p_waiver_requested: input.waiverRequested),
            key: idempotencyKey, ProposalDTO.self)
        return proposal(dto)
    }

    func proposals(groupId: UUID) async throws -> [ReunionProposal] {
        let dto = try await api.groupRead(
            "reunion_list", GroupIdBody(p_group_id: id(groupId)),
            ProposalListDTO.self)
        return dto.proposals.map(proposal)
    }

    func proposal(id: UUID) async throws -> ReunionProposal {
        let dto = try await api.groupRead(
            "reunion_get",
            ProposalIdBody(p_proposal_id: self.id(id)),
            ProposalDTO.self)
        return proposal(dto)
    }

    func decideConsent(proposalId: UUID,
                       decision: ReunionConsentDecision,
                       consentWaiver: Bool, termsDigest: String,
                       idempotencyKey: UUID) async throws -> ReunionProposal {
        let dto = try await api.groupMutate(
            "reunion_consent_decide",
            DecideBody(p_proposal_id: id(proposalId),
                       p_decision: decision.rawValue,
                       p_consent_waiver: consentWaiver,
                       p_terms_digest: termsDigest),
            key: idempotencyKey, ProposalDTO.self)
        return proposal(dto)
    }

    func withdrawProposal(proposalId: UUID,
                          idempotencyKey: UUID) async throws -> ReunionProposal {
        let dto = try await api.groupMutate(
            "reunion_withdraw",
            ProposalIdBody(p_proposal_id: id(proposalId)),
            key: idempotencyKey, ProposalDTO.self)
        return proposal(dto)
    }

    // MARK: Reunion payment (.034)

    func reunionPaymentStatus(
        proposalId: UUID
    ) async throws -> ReunionPaymentStatus {
        let dto = try await api.groupRead(
            "reunion_payment_status",
            ProposalIdBody(p_proposal_id: id(proposalId)),
            PaymentStatusDTO.self)
        return payment(dto)
    }

    func createReunionPaymentIntent(
        proposalId: UUID, idempotencyKey: UUID
    ) async throws -> ReunionPaymentIntentResult {
        let dto = try await api.groupMutate(
            "reunion_payment_intent_create",
            ProposalIdBody(p_proposal_id: id(proposalId)),
            key: idempotencyKey, PaymentIntentDTO.self)
        return ReunionPaymentIntentResult(
            proposalId: dto.proposalId,
            intentId: dto.intentId,
            obligationId: dto.obligationId,
            provider: dto.provider,
            status: PaymentIntentStatus(rawValue: dto.status),
            amountKrw: dto.amountKrw,
            currency: dto.currency,
            paymentDeadline: dto.paymentDeadline)
    }

    func cancelReunionPayment(
        proposalId: UUID, idempotencyKey: UUID
    ) async throws -> ReunionPaymentCancelResult {
        let dto = try await api.groupMutate(
            "reunion_payment_cancel",
            ProposalIdBody(p_proposal_id: id(proposalId)),
            key: idempotencyKey, PaymentCancelDTO.self)
        return ReunionPaymentCancelResult(
            proposalId: dto.proposalId,
            status: ProposalStatus(rawValue: dto.status),
            outcome: ReunionPaymentCancelOutcome(
                rawValue: dto.outcome),
            payment: payment(dto.payment))
    }
}
