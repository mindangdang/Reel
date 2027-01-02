import Foundation

// Sprint 3 S3-D client boundary: 4-person Group retention
// vote, leave, and reunion proposal/consent, aligned to the
// landed S3-C backend contract (.028, PR #135; handoff
// docs/migration/product-policy-delta/p0-b/
// 16-sprint3-group-reunion-handoff.md).
//
// Policy carried into the client (PP-OD-26, OD-B6):
// - retention vote opens at meeting end, deadline ends_at+24h;
//   only all-four explicit `retain` keeps the Group. Decline,
//   non-response and leave dissolve it, and the projection is
//   result-only: no decliner, no block fact, no dissolved
//   reason ever reaches this layer.
// - a reunion proposal is time/region/activity/waiver only.
//   Every member consents explicitly against the exact
//   termsDigest; deposit waiver needs a separate explicit
//   waiver consent from all four, and a waived reunion never
//   pretends a payment or refund happened.
// - the deposit path is the .034 reunion payment contract
//   (handoff 19): reunion_payment_status /
//   reunion_payment_intent_create / reunion_payment_cancel.
//   Amount/currency are server-derived and never sent; a
//   created intent is not a paid obligation, and the status
//   projection is re-fetched after every mutation because a
//   replay returns a snapshot.
// - people are addressed by opaque ref only
//   (me/teammate/opponent_a/opponent_b); accountId and contact
//   values never reach this layer. Unknown enum values fail
//   closed.

enum GroupStatus: FormationStateEnum {
    case formed, retentionVoting, retained, dissolved
    case unknown(String)
    init(rawValue: String) {
        switch rawValue {
        case "formed": self = .formed
        case "retention_voting": self = .retentionVoting
        case "retained": self = .retained
        case "dissolved": self = .dissolved
        default: self = .unknown(rawValue)
        }
    }
    var rawValue: String {
        switch self {
        case .formed: "formed"
        case .retentionVoting: "retention_voting"
        case .retained: "retained"
        case .dissolved: "dissolved"
        case .unknown(let value): value
        }
    }
}

enum RetentionDecision: FormationStateEnum {
    case retain, decline, unknown(String)
    init(rawValue: String) {
        switch rawValue {
        case "retain": self = .retain
        case "decline": self = .decline
        default: self = .unknown(rawValue)
        }
    }
    var rawValue: String {
        switch self {
        case .retain: "retain"
        case .decline: "decline"
        case .unknown(let value): value
        }
    }
}

/// Opaque member address inside a Group. The server never
/// projects account ids here.
enum GroupMemberRef: FormationStateEnum {
    case me, teammate, opponentA, opponentB, unknown(String)
    init(rawValue: String) {
        switch rawValue {
        case "me": self = .me
        case "teammate": self = .teammate
        case "opponent_a": self = .opponentA
        case "opponent_b": self = .opponentB
        default: self = .unknown(rawValue)
        }
    }
    var rawValue: String {
        switch self {
        case .me: "me"
        case .teammate: "teammate"
        case .opponentA: "opponent_a"
        case .opponentB: "opponent_b"
        case .unknown(let value): value
        }
    }
}

struct GroupMember: Identifiable, Equatable, Sendable {
    var ref: GroupMemberRef
    /// Nil when the profile projection has no nickname; the
    /// UI falls back to a role label, never a guessed name.
    var nickname: String?
    var left: Bool
    var id: String { ref.rawValue }
}

/// group_* projection (.028 GroupDTO).
struct MeetingGroup: Identifiable, Equatable, Sendable {
    let id: UUID
    var status: GroupStatus
    var originMeetingId: UUID
    /// The meeting whose end opened the current retention
    /// round; the vote binds to it.
    var retentionMeetingId: UUID?
    var retentionDeadline: Date?
    /// My recorded vote in the current round, if any. Other
    /// members' votes are never projected.
    var myVote: RetentionDecision?
    var members: [GroupMember]
    var revision: Int

    var me: GroupMember? { members.first { $0.ref == .me } }
    var iLeft: Bool { me?.left ?? false }
    /// UI gating only: the server re-judges the deadline and
    /// round under lock (GROUP_RETENTION_CLOSED); the client
    /// clock never decides expiry. First vote is final.
    var canVote: Bool {
        status == .retentionVoting && myVote == nil
            && retentionMeetingId != nil && !iLeft
    }
    var canProposeReunion: Bool { status == .retained && !iLeft }

    func showsReunions(_ proposals: [ReunionProposal]) -> Bool {
        canProposeReunion || proposals.contains { $0.meetingId != nil || $0.myObligation != nil }
    }
    /// Leaving dissolves the Group (result only). Offered
    /// until the Group is already dissolved or I already left.
    var canLeave: Bool { status != .dissolved && !iLeft }
}

enum ProposalStatus: FormationStateEnum {
    case proposed, consenting, consentComplete, paymentPending
    case confirmed, declined, expired, withdrawn, invalidated
    case paymentFailed, cancelled, unknown(String)
    init(rawValue: String) {
        switch rawValue {
        case "proposed": self = .proposed
        case "consenting": self = .consenting
        case "consent_complete": self = .consentComplete
        case "payment_pending": self = .paymentPending
        case "confirmed": self = .confirmed
        case "declined": self = .declined
        case "expired": self = .expired
        case "withdrawn": self = .withdrawn
        case "invalidated": self = .invalidated
        case "payment_failed": self = .paymentFailed
        // .034: a confirmed reunion cancelled before it starts.
        // (Cancelling while payment_pending ends as withdrawn.)
        case "cancelled": self = .cancelled
        default: self = .unknown(rawValue)
        }
    }
    var rawValue: String {
        switch self {
        case .proposed: "proposed"
        case .consenting: "consenting"
        case .consentComplete: "consent_complete"
        case .paymentPending: "payment_pending"
        case .confirmed: "confirmed"
        case .declined: "declined"
        case .expired: "expired"
        case .withdrawn: "withdrawn"
        case .invalidated: "invalidated"
        case .paymentFailed: "payment_failed"
        case .cancelled: "cancelled"
        case .unknown(let value): value
        }
    }
    /// Still collecting explicit consent from the four.
    var isConsenting: Bool { self == .proposed || self == .consenting }
    var isEnded: Bool {
        switch self {
        case .declined, .expired, .withdrawn, .invalidated,
             .paymentFailed, .cancelled: true
        default: false
        }
    }
}

enum ReunionConsentDecision: FormationStateEnum {
    case consent, decline, unknown(String)
    init(rawValue: String) {
        switch rawValue {
        case "consent": self = .consent
        case "decline": self = .decline
        default: self = .unknown(rawValue)
        }
    }
    var rawValue: String {
        switch self {
        case .consent: "consent"
        case .decline: "decline"
        case .unknown(let value): value
        }
    }
}

/// My reunion deposit obligation as projected on the proposal.
/// Status reuses the Meeting obligation vocabulary; a `waived`
/// obligation means no payment/refund rows exist at all.
struct ReunionObligation: Equatable, Sendable {
    var status: ObligationStatus
    var amountKrw: Int
    var paymentDeadline: Date?
}

/// reunion_* projection (.028 ProposalDTO).
struct ReunionProposal: Identifiable, Equatable, Sendable {
    let id: UUID
    var groupId: UUID
    var status: ProposalStatus
    var proposedByMe: Bool
    var proposerRef: GroupMemberRef
    var startsAt: Date
    var endsAt: Date
    /// Nil exactly when `anywhere` is true.
    var regionCode: String?
    var anywhere: Bool
    var activityCodes: [String]
    var waiverRequested: Bool
    var consentDeadline: Date
    /// CAS binding for consent: deciding against a stale
    /// digest is TERMS_CHANGED, never a silent re-consent.
    var termsDigest: String
    var myDecision: ReunionConsentDecision?
    var myConsentWaiver: Bool
    var consentedCount: Int
    var waiverConsentedCount: Int
    var meetingId: UUID?
    var myObligation: ReunionObligation?
    var revision: Int
    var createdAt: Date

    /// First decision is final; the proposer already consented
    /// at proposal time (server-recorded).
    var canDecide: Bool { status.isConsenting && myDecision == nil }
    var canWithdraw: Bool { proposedByMe && status.isConsenting }
    var isWaived: Bool { myObligation?.status == .waived }
}

// MARK: - Reunion payment (.034, handoff 19)

/// My latest reunion payment intent as projected by
/// reunion_payment_status. Since .048 it carries the same
/// failure contract as the Meeting projection: the
/// server-normalized failureCode and its fixed Korean
/// failureGuidance, both set only on a confirmed failure
/// and null otherwise (unknown carries neither).
struct ReunionPaymentIntent: Equatable, Sendable {
    let intentId: UUID
    var status: PaymentIntentStatus
    var failureCode: String? = nil
    var failureGuidance: String? = nil
}

/// reunion_payment_status projection. Participant progress is
/// the aggregate paidCount/totalCount only; other people's
/// obligation rows are never projected. paidCount counts
/// `paid` obligations only, so a waived reunion reads 0/4:
/// the UI branches on `isWaived` and never shows that count.
/// A confirmed proposal stays `confirmed` after the Meeting
/// completes; the end is judged from the Meeting/obligation
/// state, not from this status.
struct ReunionPaymentStatus: Equatable, Sendable {
    let proposalId: UUID
    var status: ProposalStatus
    var reservationState: ReservationState?
    var amountKrw: Int
    var currency: String
    var paidCount: Int
    var totalCount: Int
    var paymentDeadline: Date?
    var confirmedAt: Date?
    var graceUntil: Date?
    var fullRefundUntil: Date?
    var meetingStartsAt: Date?
    var meetingEndsAt: Date?
    var myObligation: MyObligation?
    var myIntent: ReunionPaymentIntent?

    /// Waived means no payment/refund rows exist at all: the
    /// server reports amountKrw 0, a waived obligation and a
    /// null intent.
    var isWaived: Bool {
        amountKrw == 0 || myObligation?.status == .waived
    }
    /// Pay is offered only while the server projection says
    /// my obligation is due inside a pending reunion with no
    /// active intent. A failed intent allows a retry (the
    /// journal mints a new key once the failed dispatch is
    /// confirmed); created/processing/unknown block a new
    /// attempt server-side (PAYMENT_INTENT_ACTIVE). The
    /// deadline itself is judged server-side.
    var canPay: Bool {
        status == .paymentPending && !isWaived
            && myObligation?.status == .due
            && !(myIntent?.status.isActive ?? false)
    }
    var paymentFailed: Bool { myIntent?.status == .failed }
    /// Unknown intent: duplicate-payment block, refresh only.
    var paymentUnknown: Bool { myIntent?.status.needsStatusRefresh == true }
    /// Server failure guidance, shown instead of the generic
    /// failure copy. Nil (generic fallback) unless the intent
    /// is a confirmed failure carrying non-empty guidance;
    /// the unknown outcome never surfaces guidance.
    var paymentFailureGuidance: String? {
        guard paymentFailed,
              let guidance = myIntent?.failureGuidance,
              !guidance.isEmpty else { return nil }
        return guidance
    }
    var intentInProgress: Bool {
        myIntent?.status == .created || myIntent?.status == .processing
    }
    /// I paid and the reunion is still waiting on the others.
    var isWaitingForOthers: Bool {
        status == .paymentPending && myObligation?.status == .paid
    }
    /// Aggregate progress is only meaningful on the paid path.
    var showsPaidProgress: Bool {
        !isWaived && totalCount > 0
            && (status == .paymentPending || status == .confirmed)
    }
    /// Cancel is offered while payment is pending, and after
    /// confirmation only before the meeting starts (the
    /// server re-judges under lock and answers INVALID_STATE
    /// once it has started; this only gates the button, like
    /// venue proposal gating).
    func canCancel(now: Date) -> Bool {
        switch status {
        case .paymentPending:
            true
        case .confirmed:
            meetingStartsAt.map { now < $0 } ?? false
        default:
            false
        }
    }
}

struct ReunionPaymentIntentResult: Equatable, Sendable {
    let proposalId: UUID
    let intentId: UUID
    let obligationId: UUID
    var provider: String
    var status: PaymentIntentStatus
    var amountKrw: Int
    var currency: String
    var paymentDeadline: Date?
}

/// Reunion cancel outcomes (.034). The held vocabulary
/// differs from the Meeting cancel outcome
/// (cancelled_fault_held), so it is its own case. A waived
/// or otherwise no-payment cancel also reports
/// cancelled_full_refund; money copy branches on the
/// payment projection, never on the outcome alone.
enum ReunionPaymentCancelOutcome: FormationStateEnum {
    case cancelledFullRefund, cancelledHeldForReview, unknown(String)
    init(rawValue: String) {
        switch rawValue {
        case "cancelled_full_refund": self = .cancelledFullRefund
        case "cancelled_held_for_review": self = .cancelledHeldForReview
        default: self = .unknown(rawValue)
        }
    }
    var rawValue: String {
        switch self {
        case .cancelledFullRefund: "cancelled_full_refund"
        case .cancelledHeldForReview: "cancelled_held_for_review"
        case .unknown(let value): value
        }
    }
}

struct ReunionPaymentCancelResult: Equatable, Sendable {
    let proposalId: UUID
    var status: ProposalStatus
    var outcome: ReunionPaymentCancelOutcome
    var payment: ReunionPaymentStatus
}

/// Reunion proposal editor input. Region/activity rules mirror
/// the Plan catalogs read-only (PlanCatalog / PlanInput region
/// shape); catalog membership and interval limits stay server
/// validation.
struct ReunionInput: Equatable, Sendable {
    var startsAt: Date
    var endsAt: Date
    var regionCode: String
    var anywhere: Bool
    var activityCodes: [String]
    var waiverRequested: Bool

    /// Client-side form completeness only. The server also
    /// requires the consent deadline min(+24h, starts-15m) to
    /// be in the future and a >=60 minute interval.
    var isSubmittable: Bool {
        !activityCodes.isEmpty && activityCodes.count <= 5
            && (anywhere || PlanInput.isValidRegionCode(regionCode))
            && endsAt.timeIntervalSince(startsAt) >= 60 * 60
            && startsAt > Date().addingTimeInterval(15 * 60)
    }

    /// The exact value sent to the service and digested into
    /// the journal payload: trimmed region (empty when
    /// anywhere), de-duplicated sorted codes, dates truncated
    /// to whole minutes so re-entry reproduces it.
    func normalized() -> ReunionInput {
        func minute(_ date: Date) -> Date {
            Date(timeIntervalSince1970:
                (date.timeIntervalSince1970 / 60).rounded(.down) * 60)
        }
        var seen = Set<String>()
        let codes = activityCodes
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
            .sorted()
        return ReunionInput(
            startsAt: minute(startsAt), endsAt: minute(endsAt),
            regionCode: anywhere
                ? "" : regionCode.trimmingCharacters(in: .whitespaces),
            anywhere: anywhere, activityCodes: codes,
            waiverRequested: waiverRequested)
    }
}

// MARK: - Service boundary

/// Every mutation takes the journal idempotency key from the
/// store and forwards it unchanged.
protocol GroupService: Sendable {
    func groups() async throws -> [MeetingGroup]
    func group(id: UUID) async throws -> MeetingGroup
    func groupForApplication(applicationId: UUID) async throws -> MeetingGroup
    func voteRetention(groupId: UUID, meetingId: UUID,
                       decision: RetentionDecision,
                       idempotencyKey: UUID) async throws -> MeetingGroup
    func leaveGroup(groupId: UUID,
                    idempotencyKey: UUID) async throws -> MeetingGroup

    func proposeReunion(groupId: UUID, input: ReunionInput,
                        idempotencyKey: UUID) async throws -> ReunionProposal
    func proposals(groupId: UUID) async throws -> [ReunionProposal]
    func proposal(id: UUID) async throws -> ReunionProposal
    /// `consentWaiver` is the separate explicit waiver consent;
    /// it is only meaningful when the proposal requested a
    /// waiver, and meeting consent without it ends a
    /// waiver-requested proposal server-side (no silent paid
    /// conversion).
    func decideConsent(proposalId: UUID,
                       decision: ReunionConsentDecision,
                       consentWaiver: Bool, termsDigest: String,
                       idempotencyKey: UUID) async throws -> ReunionProposal
    func withdrawProposal(proposalId: UUID,
                          idempotencyKey: UUID) async throws -> ReunionProposal

    func reunionPaymentStatus(proposalId: UUID) async throws -> ReunionPaymentStatus
    /// Creates the payment intent only; amount/currency are
    /// server-derived and never sent.
    func createReunionPaymentIntent(proposalId: UUID,
                                    idempotencyKey: UUID) async throws -> ReunionPaymentIntentResult
    /// One person's cancel ends the reunion for everyone:
    /// withdrawn while payment is pending, cancelled after
    /// confirmation (before it starts).
    func cancelReunionPayment(proposalId: UUID,
                              idempotencyKey: UUID) async throws -> ReunionPaymentCancelResult
}

/// Fail-closed implementation for contexts without a server
/// session. Never fabricates a Group, vote or proposal;
/// Release uses ServerGroupService through the server
/// composition root.
struct UnconnectedGroupService: GroupService {
    private func fail<T>() throws -> T { throw FormationFailure.generic }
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

enum GroupBuild {
    static func makeService() -> any GroupService {
        #if DEBUG || REEL_DEMO
        DemoGroupService()
        #else
        UnconnectedGroupService()
        #endif
    }
}
