import Foundation

// Sprint 2 S2-E client boundary, extended by Sprint 3 S3-A:
// payment waiting, confirmed Meeting detail (venue set /
// venue change with all-party consent), questions/answers
// (answer kinds, question/answer deletion), temporary group
// chat (message deletion), attendance, settlement status /
// dispute, and meeting-context report.
//
// Contract status (handoff 16, aligned 2026-12-26):
// - payment_status / payment_intent_create / payment_cancel
//   are the .024 contract (PR #129); .025 (PR #131) replaced
//   payment_cancel semantics (one person's cancel cancels the
//   whole Meeting; outside the refund window only the
//   canceller is held, outcome cancelled_fault_held).
//   Amounts are server-derived, never sent.
// - meeting_question_*/meeting_answer_send/meeting_chat_*/
//   meeting_attendance_*/meeting_checkin/meeting_status are
//   the landed .025 contract. Owner approvals of 2026-12-26:
//   delayed approval judged by provider approvedAt against
//   the deadline, attendance check-in window startsAt-30m..
//   +30m within 200m, question deletion does not restore
//   quota and answers cannot be edited, chat stays readable
//   for 7 days after it closes. Unknown enum values fail
//   closed; nothing here invents a server decision the
//   projection did not report.
//
// Identity: .024 has no separate meeting row, so a Meeting is
// keyed by its applicationId. Opponent people are addressed
// only by the opaque slot ("a"/"b") the Application DTO
// already projects; accountId never reaches this layer.

enum ObligationStatus: FormationStateEnum {
    case due, paid, refundPending, refunded, held, expired, waived
    case unknown(String)
    init(rawValue: String) {
        switch rawValue {
        case "due": self = .due
        case "paid": self = .paid
        case "refund_pending": self = .refundPending
        case "refunded": self = .refunded
        case "held": self = .held
        case "expired": self = .expired
        case "waived": self = .waived
        default: self = .unknown(rawValue)
        }
    }
    var rawValue: String {
        switch self {
        case .due: "due"
        case .paid: "paid"
        case .refundPending: "refund_pending"
        case .refunded: "refunded"
        case .held: "held"
        case .expired: "expired"
        case .waived: "waived"
        case .unknown(let value): value
        }
    }
}

enum PaymentIntentStatus: FormationStateEnum {
    case created, processing, succeeded, failed, expired, unknownOutcome
    case unknown(String)
    init(rawValue: String) {
        switch rawValue {
        case "created": self = .created
        case "processing": self = .processing
        case "succeeded": self = .succeeded
        case "failed": self = .failed
        case "expired": self = .expired
        case "unknown": self = .unknownOutcome
        default: self = .unknown(rawValue)
        }
    }
    var rawValue: String {
        switch self {
        case .created: "created"
        case .processing: "processing"
        case .succeeded: "succeeded"
        case .failed: "failed"
        case .expired: "expired"
        case .unknownOutcome: "unknown"
        case .unknown(let value): value
        }
    }
    var needsStatusRefresh: Bool {
        switch self {
        case .unknownOutcome, .unknown: true
        default: false
        }
    }

    /// An active intent blocks a new one server-side
    /// (PAYMENT_INTENT_ACTIVE); unknown must resolve by
    /// provider lookup, never by starting a second charge.
    var isActive: Bool {
        self == .created || self == .processing || needsStatusRefresh
    }
}

struct MyObligation: Equatable, Sendable {
    let obligationId: UUID
    var status: ObligationStatus
    var paidAt: Date?
    var refundedAt: Date?
}

/// My latest intent as projected by payment_status (.048):
/// failure/retry is distinguishable from "not started".
/// failureCode is the server-normalized Q26/OD-A11 code and
/// failureGuidance its fixed Korean copy; both are set only
/// on a confirmed failure and null otherwise (the unknown
/// outcome carries neither and never prompts a re-payment).
struct MyPaymentIntent: Equatable, Sendable {
    var status: PaymentIntentStatus
    var failureCode: String?
    var failureGuidance: String? = nil
}

/// Settlement projection for the refund/settlement screen.
/// payment_status does not carry it in .024/.025; the .025
/// projection lives on meeting_attendance_status.settlement
/// and is consumed through AttendanceStatus (S3-A). The
/// payment_status copy stays decodable if a later migration
/// adds it there. Settlement money movement itself is
/// server/operator territory: meeting_settlement_review is
/// service-role only in .025 and is never called here.
struct SettlementProjection: Equatable, Sendable {
    /// open / held / held_external_review / closed (.024
    /// check constraint); unknown values stay visible as
    /// "확인 중" and never enable an action.
    var status: String
    var reasonCode: String?
    var disputeDeadlineAt: Date? = nil
    var reviewDeadlineAt: Date? = nil
    /// Pre-decided distribution policy string
    /// (equal_split_victim_team) or nil. Display only; the
    /// payout itself stays held_external_review pending
    /// legal/PG review (Owner decision 7).
    var victimDistribution: String? = nil
    /// Fault candidate as a ref (me/teammate/opponent_a/
    /// opponent_b), never an accountId.
    var faultRef: String? = nil
    var myObligationStatus: ObligationStatus? = nil

    var isHeldForReview: Bool { status == "held_external_review" }
    var isClosed: Bool { status == "closed" }
    /// UI gating only, mirroring meeting_dispute_file: case
    /// held for review, my obligation held, inside the 48h
    /// dispute window. The server re-judges under lock and
    /// answers DISPUTE_WINDOW_CLOSED; the client clock never
    /// decides the verdict.
    func canFileDispute(now: Date) -> Bool {
        isHeldForReview
            && myObligationStatus == .held
            && disputeDeadlineAt.map { now <= $0 } == true
    }
}

/// payment_status projection (.024 confirmed). Participant
/// progress is the aggregate paidCount/totalCount only; other
/// people's obligation rows are never projected.
struct PaymentStatus: Equatable, Sendable {
    let applicationId: UUID
    var applicationStatus: ApplicationStatus
    var reservationState: ReservationState?
    var amountKRW: Int
    var currency: String
    var myObligation: MyObligation?
    var paidCount: Int
    var totalCount: Int
    var paymentDeadline: Date?
    var confirmedAt: Date?
    var graceUntil: Date?
    var fullRefundUntil: Date?
    var meetingStartsAt: Date?
    var meetingEndsAt: Date?
    var myIntent: MyPaymentIntent? = nil
    var settlement: SettlementProjection? = nil

    var isConfirmed: Bool { applicationStatus == .confirmed }
    var isCompleted: Bool { applicationStatus == .completed }
    var isCancelled: Bool { applicationStatus == .cancelled }
    var isPaymentPending: Bool { applicationStatus == .paymentPending }
    /// Interaction entry points (questions/chat/attendance/
    /// interest-after/group/report) stay reachable after the
    /// Meeting completes; each sub-screen's server gates
    /// (canSend/canRead/window projections) decide what is
    /// still writable. Venue shows read-only once completed
    /// (canProposeVenue/canDecideVenue require .confirmed).
    var showsInteractionCard: Bool { isConfirmed || isCompleted }
    /// A cancelled Meeting keeps at least the report entry;
    /// the report RPC re-judges the relation server-side.
    var showsReportCard: Bool { isCancelled }
    /// Pay action is offered only while the server projection
    /// says my obligation is due inside a pending Meeting.
    /// The deadline itself is judged server-side; the client
    /// clock never decides expiry.
    var canPay: Bool {
        isPaymentPending && myObligation?.status == .due
            && !(myIntent?.status.isActive ?? false)
    }
    var paymentFailed: Bool { myIntent?.status == .failed }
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
}

struct PaymentIntentResult: Equatable, Sendable {
    let intentId: UUID
    let obligationId: UUID
    let applicationId: UUID
    var provider: String
    var status: PaymentIntentStatus
    var amountKRW: Int
    var currency: String
    var paymentDeadline: Date?
}

enum PaymentCancelOutcome: FormationStateEnum {
    /// .025: whole Meeting cancelled, canceller held as the
    /// fault candidate, everyone else refunded in full.
    case cancelledFullRefund, cancelledFaultHeld, unknown(String)
    init(rawValue: String) {
        switch rawValue {
        case "cancelled_full_refund": self = .cancelledFullRefund
        case "cancelled_fault_held": self = .cancelledFaultHeld
        // .024 outcome, superseded by .025 decision 2; kept
        // decodable for receipts replayed across the upgrade.
        case "held_external_review": self = .cancelledFaultHeld
        default: self = .unknown(rawValue)
        }
    }
    var rawValue: String {
        switch self {
        case .cancelledFullRefund: "cancelled_full_refund"
        case .cancelledFaultHeld: "cancelled_fault_held"
        case .unknown(let value): value
        }
    }
}

struct PaymentCancelResult: Equatable, Sendable {
    let applicationId: UUID
    var applicationStatus: ApplicationStatus
    var outcome: PaymentCancelOutcome
    var payment: PaymentStatus
}

// MARK: - Questions (.025, PP-C-13~15)

enum QuestionState: FormationStateEnum {
    case sent, answered, deleted, expired, unknown(String)
    init(rawValue: String) {
        switch rawValue {
        case "sent": self = .sent
        case "answered": self = .answered
        case "deleted": self = .deleted
        case "expired": self = .expired
        default: self = .unknown(rawValue)
        }
    }
    var rawValue: String {
        switch self {
        case .sent: "sent"
        case .answered: "answered"
        case .deleted: "deleted"
        case .expired: "expired"
        case .unknown(let value): value
        }
    }
}

/// .025 answer kinds. daily_share carries a media_ref
/// instead of (or besides) text; no .025 RPC issues that
/// media_ref, so composing a daily_share answer stays
/// fail-closed until the media slice lands, while received
/// daily_share answers render from this projection.
enum AnswerKind: FormationStateEnum {
    case text, dailyShare, unknown(String)
    init(rawValue: String) {
        switch rawValue {
        case "text": self = .text
        case "daily_share": self = .dailyShare
        default: self = .unknown(rawValue)
        }
    }
    var rawValue: String {
        switch self {
        case .text: "text"
        case .dailyShare: "daily_share"
        case .unknown(let value): value
        }
    }
}

struct MeetingAnswer: Equatable, Sendable {
    let answerId: UUID
    var kind: AnswerKind = .text
    /// Nil when tombstoned. Answers are immutable once sent
    /// (Owner approval); there is no edit action.
    var body: String?
    /// Opaque media reference for daily_share answers; nil
    /// for text and after deletion. No fetch contract exists
    /// in .025, so the UI shows a placeholder, never a
    /// fabricated image.
    var mediaRef: String? = nil
    var createdAt: Date
    var deleted: Bool = false
}

/// Party-only projection: a question is visible only to its
/// asker and recipient. Counterpart identity is nickname +
/// opaque slot, never accountId.
struct MeetingQuestion: Identifiable, Equatable, Sendable {
    let id: UUID
    var isMine: Bool
    var counterpartNickname: String
    var counterpartSlot: String?
    /// Nil when tombstoned (deleted); quota is not restored.
    var body: String?
    var state: QuestionState
    var answer: MeetingAnswer?
    var createdAt: Date
    var canAnswer: Bool { !isMine && answer == nil && body != nil }
    var canDelete: Bool { isMine && body != nil }
    /// The answer is mine exactly when the question was sent
    /// to me; only the answerer may tombstone it
    /// (meeting_answer_delete, existence-hiding 404 else).
    var canDeleteAnswer: Bool {
        guard !isMine, let answer, !answer.deleted else { return false }
        return answer.body != nil || answer.mediaRef != nil
    }
}

struct QuestionList: Equatable, Sendable {
    var questions: [MeetingQuestion]
    /// Server-counted quota: 3 per person per Meeting.
    var quotaUsed: Int
    var quotaLimit: Int
    var canSend: Bool
    var quotaRemaining: Int { max(quotaLimit - quotaUsed, 0) }
}

// MARK: - Temporary group chat (.025, PP-C-16)

struct ChatMessage: Identifiable, Equatable, Sendable {
    let id: UUID
    var isMine: Bool
    var senderNickname: String
    /// Opponent slot ("a"/"b") when the sender is an
    /// opponent; nil for me/teammate. Report targeting uses
    /// this slot only, never an accountId.
    var senderSlot: String? = nil
    var body: String?
    var createdAt: Date
    var deleted: Bool = false
    /// Only the sender may tombstone a message
    /// (meeting_chat_delete); purged/deleted rows have no
    /// body left to delete.
    var canDelete: Bool { isMine && !deleted && body != nil }
}

struct ChatList: Equatable, Sendable {
    var messages: [ChatMessage]
    var opensAt: Date?
    var closesAt: Date?
    /// Owner approval: readable until closesAt + 7 days;
    /// sending still ends at closesAt (server time).
    var readUntil: Date?
    var canSend: Bool
    var canRead: Bool
    var nextCursor: String? = nil
}

// MARK: - Attendance (.025, PP-C-17/18)

enum AttendanceState: FormationStateEnum {
    case pending, attended, absentExcused, absentFault, disputed
    case unknown(String)
    init(rawValue: String) {
        switch rawValue {
        case "pending": self = .pending
        case "attended": self = .attended
        case "absent_excused": self = .absentExcused
        case "absent_fault": self = .absentFault
        case "disputed": self = .disputed
        default: self = .unknown(rawValue)
        }
    }
    var rawValue: String {
        switch self {
        case .pending: "pending"
        case .attended: "attended"
        case .absentExcused: "absent_excused"
        case .absentFault: "absent_fault"
        case .disputed: "disputed"
        case .unknown(let value): value
        }
    }
}

enum CheckInResult: FormationStateEnum {
    case accepted, inconclusive, outsideWindow, tooFar, unknown(String)
    init(rawValue: String) {
        switch rawValue {
        case "accepted": self = .accepted
        case "inconclusive": self = .inconclusive
        case "outside_window": self = .outsideWindow
        case "too_far": self = .tooFar
        default: self = .unknown(rawValue)
        }
    }
    var rawValue: String {
        switch self {
        case .accepted: "accepted"
        case .inconclusive: "inconclusive"
        case .outsideWindow: "outside_window"
        case .tooFar: "too_far"
        case .unknown(let value): value
        }
    }
}

/// One opponent member's attendance as I may confirm it.
/// Slot-addressed; the adjudication itself stays server-side.
struct CounterpartAttendance: Identifiable, Equatable, Sendable {
    var slot: String
    var nickname: String
    var state: AttendanceState
    /// My recorded confirmation, if any (true = attended).
    var myConfirmation: Bool?
    var id: String { slot }
}

struct AttendanceStatus: Equatable, Sendable {
    var myState: AttendanceState
    var myCheckedInAt: Date?
    var checkInOpensAt: Date?
    var checkInClosesAt: Date?
    var canCheckIn: Bool
    var counterparts: [CounterpartAttendance]
    /// .025 settlement projection (nil until a settlement
    /// case opens). Consumed read-only plus dispute filing;
    /// review/payout stay operator-side.
    var settlement: SettlementProjection? = nil
}

// MARK: - Meeting detail / venue (.025 meeting_status)

enum MeetingState: FormationStateEnum {
    case confirmed, completed, cancelled, unknown(String)
    init(rawValue: String) {
        switch rawValue {
        case "confirmed": self = .confirmed
        case "completed": self = .completed
        case "cancelled": self = .cancelled
        default: self = .unknown(rawValue)
        }
    }
    var rawValue: String {
        switch self {
        case .confirmed: "confirmed"
        case .completed: "completed"
        case .cancelled: "cancelled"
        case .unknown(let value): value
        }
    }
}

enum ChatState: FormationStateEnum {
    case scheduled, open, readOnly, closed, cancelled, unknown(String)
    init(rawValue: String) {
        switch rawValue {
        case "scheduled": self = .scheduled
        case "open": self = .open
        case "read_only": self = .readOnly
        case "closed": self = .closed
        case "cancelled": self = .cancelled
        default: self = .unknown(rawValue)
        }
    }
    var rawValue: String {
        switch self {
        case .scheduled: "scheduled"
        case .open: "open"
        case .readOnly: "read_only"
        case .closed: "closed"
        case .cancelled: "cancelled"
        case .unknown(let value): value
        }
    }
}

/// Participant-only venue. Coordinates are the check-in
/// reference point only, never a matching input, and the
/// worker clears them after settlement closes.
struct MeetingVenue: Identifiable, Equatable, Sendable {
    let venueId: UUID
    var version: Int
    var label: String
    var latitude: Double
    var longitude: Double
    var id: UUID { venueId }
}

enum VenueDecision: FormationStateEnum {
    case consent, reject, unknown(String)
    init(rawValue: String) {
        switch rawValue {
        case "consent": self = .consent
        case "reject": self = .reject
        default: self = .unknown(rawValue)
        }
    }
    var rawValue: String {
        switch self {
        case .consent: "consent"
        case .reject: "reject"
        case .unknown(let value): value
        }
    }
}

/// A proposed venue change. It activates only on unanimous
/// explicit consent of all four participants (the proposer
/// included; there is no auto-consent), and any rejection
/// leaves the active venue untouched.
struct PendingMeetingVenue: Equatable, Sendable {
    var venue: MeetingVenue
    var proposedByMe: Bool
    var myDecision: VenueDecision?
    var consentCount: Int
    /// Four participants; the server activates at >= 4.
    var consentTotal: Int = 4
}

struct MeetingParticipant: Identifiable, Equatable, Sendable {
    var ref: String
    var nickname: String?
    var attendedAt: Date?
    var id: String { ref }
    var slot: String? {
        switch ref {
        case "opponent_a": "a"
        case "opponent_b": "b"
        default: nil
        }
    }
}

/// meeting_status projection. This is the only source of
/// venue/pendingVenue and participant nicknames.
/// `applicationId` is the RPC anchor: the application id for
/// an initial Meeting, or the reunion proposal id for a
/// reunion Meeting (.034 passes proposalId in the
/// p_application_id slot and projects applicationId as null
/// with reunionProposalId populated).
struct MeetingDetail: Equatable, Sendable {
    let applicationId: UUID
    var reunionProposalId: UUID? = nil
    var status: MeetingState
    var startsAt: Date
    var endsAt: Date
    var chatOpensAt: Date
    var chatClosesAt: Date
    var chatState: ChatState
    var venue: MeetingVenue?
    var pendingVenue: PendingMeetingVenue?
    var participants: [MeetingParticipant]
    var revision: Int

    var reunionQuestionRecipients: [MeetingParticipant] {
        guard reunionProposalId == applicationId, status == .confirmed else { return [] }
        return participants.filter { $0.slot != nil }
    }

    /// Venue set/change is judged server-side (confirmed
    /// and before starts_at, no pair blocked); this only
    /// gates the form. A pending change blocks a new
    /// proposal (VENUE_CHANGE_CONSENT_REQUIRED).
    func canProposeVenue(now: Date) -> Bool {
        status == .confirmed && now < startsAt && pendingVenue == nil
    }
    func canDecideVenue(now: Date) -> Bool {
        status == .confirmed && now < startsAt && pendingVenue != nil
    }
}

// MARK: - Meeting-context report (.025 meeting_report)

/// Evidence linkage kinds the server validates against this
/// Meeting and the report target.
enum MeetingReportContext: String, Equatable, Sendable {
    case question, answer, chatMessage = "chat_message", meeting
}

struct MeetingReportResult: Equatable, Sendable {
    let reportId: UUID
    /// submitted / under_review / resolved / rejected as
    /// projected; unknown values render as 접수됨 only when
    /// the RPC itself succeeded.
    var state: String
    var createdAt: Date
}

struct VenueCoordinate: Equatable, Sendable {
    let latitude: Double
    let longitude: Double
}

extension MeetingDetail {
    var chatSummary: String {
        switch chatState {
        case .scheduled: tr("\(PlanFormat.deadline(chatOpensAt))부터 채팅할 수 있어요.")
        case .open: tr("지금 대화할 수 있어요.")
        case .readOnly: tr("지난 대화만 볼 수 있어요.")
        case .closed, .cancelled: tr("채팅이 종료됐어요.")
        case .unknown: tr("채팅 상태를 다시 확인해 주세요.")
        }
    }
}

/// Transient coordinates for one check-in tap. Sent once,
/// never persisted client-side; the server stores only the
/// verdict/accuracy/distance bucket (P0-B 06 §2.2).
struct CheckInCoordinate: Equatable, Sendable {
    var latitude: Double
    var longitude: Double
    var accuracyMeters: Double
}

// MARK: - Service boundary

/// Every mutation takes the journal idempotency key from the
/// store and forwards it unchanged.
protocol MeetingService: Sendable {
    func meetingDetail(applicationId: UUID) async throws -> MeetingDetail
    func setVenue(applicationId: UUID, label: String,
                  latitude: Double, longitude: Double,
                  idempotencyKey: UUID) async throws -> MeetingDetail
    func decideVenue(applicationId: UUID, venueId: UUID,
                     decision: VenueDecision,
                     idempotencyKey: UUID) async throws -> MeetingDetail

    func paymentStatus(applicationId: UUID) async throws -> PaymentStatus
    func createPaymentIntent(applicationId: UUID,
                             idempotencyKey: UUID) async throws -> PaymentIntentResult
    func cancelMeeting(applicationId: UUID,
                       idempotencyKey: UUID) async throws -> PaymentCancelResult

    func questions(applicationId: UUID) async throws -> QuestionList
    func sendQuestion(applicationId: UUID, recipientSlot: String, body: String,
                      idempotencyKey: UUID) async throws -> MeetingQuestion
    func answerQuestion(applicationId: UUID, questionId: UUID,
                        kind: AnswerKind, body: String?, mediaRef: String?,
                        idempotencyKey: UUID) async throws -> MeetingQuestion
    func deleteQuestion(applicationId: UUID, questionId: UUID,
                        idempotencyKey: UUID) async throws -> MeetingQuestion
    func deleteAnswer(applicationId: UUID, answerId: UUID,
                      idempotencyKey: UUID) async throws -> UUID

    func chat(applicationId: UUID, cursor: String?) async throws -> ChatList
    func sendChat(applicationId: UUID, body: String,
                  idempotencyKey: UUID) async throws -> ChatMessage
    func deleteChat(applicationId: UUID, messageId: UUID,
                    idempotencyKey: UUID) async throws -> UUID

    func attendance(applicationId: UUID) async throws -> AttendanceStatus
    func checkIn(applicationId: UUID, coordinate: CheckInCoordinate,
                 idempotencyKey: UUID) async throws -> CheckInResult
    func confirmCounterpart(applicationId: UUID, slot: String, attended: Bool,
                            idempotencyKey: UUID) async throws -> AttendanceStatus
    /// Disputes my own provisional verdict inside the 48h
    /// window; returns the refreshed attendance/settlement
    /// projection. Never moves money.
    func fileDispute(applicationId: UUID, statement: String?,
                     idempotencyKey: UUID) async throws -> AttendanceStatus

    func report(applicationId: UUID, targetSlot: String,
                reason: FormationReportReason,
                context: MeetingReportContext, contextRefId: UUID?,
                statement: String?,
                idempotencyKey: UUID) async throws -> MeetingReportResult
}

/// Fail-closed implementation for contexts without a server
/// session. Never fabricates a payment, question, message or
/// attendance result; Release uses ServerMeetingService
/// through the server composition root.
struct UnconnectedMeetingService: MeetingService {
    private func fail<T>() throws -> T { throw FormationFailure.generic }
    func meetingDetail(applicationId: UUID) async throws -> MeetingDetail { try fail() }
    func setVenue(applicationId: UUID, label: String, latitude: Double, longitude: Double, idempotencyKey: UUID) async throws -> MeetingDetail { try fail() }
    func decideVenue(applicationId: UUID, venueId: UUID, decision: VenueDecision, idempotencyKey: UUID) async throws -> MeetingDetail { try fail() }
    func paymentStatus(applicationId: UUID) async throws -> PaymentStatus { try fail() }
    func createPaymentIntent(applicationId: UUID, idempotencyKey: UUID) async throws -> PaymentIntentResult { try fail() }
    func cancelMeeting(applicationId: UUID, idempotencyKey: UUID) async throws -> PaymentCancelResult { try fail() }
    func questions(applicationId: UUID) async throws -> QuestionList { try fail() }
    func sendQuestion(applicationId: UUID, recipientSlot: String, body: String, idempotencyKey: UUID) async throws -> MeetingQuestion { try fail() }
    func answerQuestion(applicationId: UUID, questionId: UUID, kind: AnswerKind, body: String?, mediaRef: String?, idempotencyKey: UUID) async throws -> MeetingQuestion { try fail() }
    func deleteQuestion(applicationId: UUID, questionId: UUID, idempotencyKey: UUID) async throws -> MeetingQuestion { try fail() }
    func deleteAnswer(applicationId: UUID, answerId: UUID, idempotencyKey: UUID) async throws -> UUID { try fail() }
    func chat(applicationId: UUID, cursor: String?) async throws -> ChatList { try fail() }
    func sendChat(applicationId: UUID, body: String, idempotencyKey: UUID) async throws -> ChatMessage { try fail() }
    func deleteChat(applicationId: UUID, messageId: UUID, idempotencyKey: UUID) async throws -> UUID { try fail() }
    func attendance(applicationId: UUID) async throws -> AttendanceStatus { try fail() }
    func checkIn(applicationId: UUID, coordinate: CheckInCoordinate, idempotencyKey: UUID) async throws -> CheckInResult { try fail() }
    func confirmCounterpart(applicationId: UUID, slot: String, attended: Bool, idempotencyKey: UUID) async throws -> AttendanceStatus { try fail() }
    func fileDispute(applicationId: UUID, statement: String?, idempotencyKey: UUID) async throws -> AttendanceStatus { try fail() }
    func report(applicationId: UUID, targetSlot: String, reason: FormationReportReason, context: MeetingReportContext, contextRefId: UUID?, statement: String?, idempotencyKey: UUID) async throws -> MeetingReportResult { try fail() }
}

enum MeetingBuild {
    static func makeService() -> any MeetingService {
        #if DEBUG || REEL_DEMO
        DemoMeetingService()
        #else
        UnconnectedMeetingService()
        #endif
    }
}
