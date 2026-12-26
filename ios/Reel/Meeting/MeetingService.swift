import Foundation

// Sprint 2 S2-E client boundary: payment waiting, confirmed
// Meeting detail, questions/answers, temporary group chat,
// attendance and refund/settlement status.
//
// Contract status (handoff 15):
// - CONFIRMED (.024, PR #129): payment_status /
//   payment_intent_create / payment_cancel DTOs and the
//   PAYMENT_* error codes. The server adapter calls exactly
//   those RPCs; amounts are server-derived, never sent.
// - PROPOSED (.025 in parallel): question/chat/attendance
//   RPC names and DTO fields below follow P0-B 05/06/08
//   (PP-C-13~18) plus the Owner approvals of 2026-12-26:
//   delayed approval judged by provider approvedAt against
//   the deadline, one person's cancellation cancels the whole
//   Meeting, attendance check-in window startsAt-30m..+30m
//   within 200m, question deletion does not restore quota and
//   answers cannot be edited, chat stays readable for 7 days
//   after it closes. Every proposed field is decoded
//   tolerantly (unknown enum values fail closed) and listed
//   as a contract query in handoff 15; nothing here invents a
//   server decision the projection did not report.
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
    /// An active intent blocks a new one server-side
    /// (PAYMENT_INTENT_ACTIVE); unknown must resolve by
    /// provider lookup, never by starting a second charge.
    var isActive: Bool {
        self == .created || self == .processing || self == .unknownOutcome
    }
}

struct MyObligation: Equatable, Sendable {
    let obligationId: UUID
    var status: ObligationStatus
    var paidAt: Date?
    var refundedAt: Date?
}

/// Proposed .025 addition to payment_status: my latest intent
/// so failure/retry is distinguishable from "not started".
/// Absent in .024; the UI then relies on obligation status
/// plus PAYMENT_INTENT_ACTIVE only.
struct MyPaymentIntent: Equatable, Sendable {
    var status: PaymentIntentStatus
    var failureCode: String?
}

/// Proposed .025 addition: settlement projection for the
/// refund/settlement screen. .024 exposes only the obligation
/// status (held/refund_pending/refunded).
struct SettlementProjection: Equatable, Sendable {
    var status: String
    var reasonCode: String?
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
    var isPaymentPending: Bool { applicationStatus == .paymentPending }
    /// Pay action is offered only while the server projection
    /// says my obligation is due inside a pending Meeting.
    /// The deadline itself is judged server-side; the client
    /// clock never decides expiry.
    var canPay: Bool {
        isPaymentPending && myObligation?.status == .due
            && !(myIntent?.status.isActive ?? false)
    }
    var paymentFailed: Bool { myIntent?.status == .failed }
    var paymentUnknown: Bool { myIntent?.status == .unknownOutcome }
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
    case cancelledFullRefund, heldExternalReview, unknown(String)
    init(rawValue: String) {
        switch rawValue {
        case "cancelled_full_refund": self = .cancelledFullRefund
        case "held_external_review": self = .heldExternalReview
        default: self = .unknown(rawValue)
        }
    }
    var rawValue: String {
        switch self {
        case .cancelledFullRefund: "cancelled_full_refund"
        case .heldExternalReview: "held_external_review"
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

// MARK: - Questions (proposed .025, PP-C-13~15)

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

struct MeetingAnswer: Equatable, Sendable {
    let answerId: UUID
    /// Nil when tombstoned. Answers are immutable once sent
    /// (Owner approval); there is no edit action.
    var body: String?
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
}

struct QuestionList: Equatable, Sendable {
    var questions: [MeetingQuestion]
    /// Server-counted quota: 3 per person per Meeting.
    var quotaUsed: Int
    var quotaLimit: Int
    var canSend: Bool
    var quotaRemaining: Int { max(quotaLimit - quotaUsed, 0) }
}

// MARK: - Temporary group chat (proposed .025, PP-C-16)

struct ChatMessage: Identifiable, Equatable, Sendable {
    let id: UUID
    var isMine: Bool
    var senderNickname: String
    var body: String?
    var createdAt: Date
    var deleted: Bool = false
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

// MARK: - Attendance (proposed .025, PP-C-17/18)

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
    func paymentStatus(applicationId: UUID) async throws -> PaymentStatus
    func createPaymentIntent(applicationId: UUID,
                             idempotencyKey: UUID) async throws -> PaymentIntentResult
    func cancelMeeting(applicationId: UUID,
                       idempotencyKey: UUID) async throws -> PaymentCancelResult

    func questions(applicationId: UUID) async throws -> QuestionList
    func sendQuestion(applicationId: UUID, recipientSlot: String, body: String,
                      idempotencyKey: UUID) async throws -> MeetingQuestion
    func answerQuestion(applicationId: UUID, questionId: UUID, body: String,
                        idempotencyKey: UUID) async throws -> MeetingQuestion
    func deleteQuestion(applicationId: UUID, questionId: UUID,
                        idempotencyKey: UUID) async throws -> MeetingQuestion

    func chat(applicationId: UUID, cursor: String?) async throws -> ChatList
    func sendChat(applicationId: UUID, body: String,
                  idempotencyKey: UUID) async throws -> ChatMessage

    func attendance(applicationId: UUID) async throws -> AttendanceStatus
    func checkIn(applicationId: UUID, coordinate: CheckInCoordinate,
                 idempotencyKey: UUID) async throws -> CheckInResult
    func confirmCounterpart(applicationId: UUID, slot: String, attended: Bool,
                            idempotencyKey: UUID) async throws -> AttendanceStatus
}

/// Fail-closed implementation for contexts without a server
/// session. Never fabricates a payment, question, message or
/// attendance result; Release uses ServerMeetingService
/// through the server composition root.
struct UnconnectedMeetingService: MeetingService {
    private func fail<T>() throws -> T { throw FormationFailure.generic }
    func paymentStatus(applicationId: UUID) async throws -> PaymentStatus { try fail() }
    func createPaymentIntent(applicationId: UUID, idempotencyKey: UUID) async throws -> PaymentIntentResult { try fail() }
    func cancelMeeting(applicationId: UUID, idempotencyKey: UUID) async throws -> PaymentCancelResult { try fail() }
    func questions(applicationId: UUID) async throws -> QuestionList { try fail() }
    func sendQuestion(applicationId: UUID, recipientSlot: String, body: String, idempotencyKey: UUID) async throws -> MeetingQuestion { try fail() }
    func answerQuestion(applicationId: UUID, questionId: UUID, body: String, idempotencyKey: UUID) async throws -> MeetingQuestion { try fail() }
    func deleteQuestion(applicationId: UUID, questionId: UUID, idempotencyKey: UUID) async throws -> MeetingQuestion { try fail() }
    func chat(applicationId: UUID, cursor: String?) async throws -> ChatList { try fail() }
    func sendChat(applicationId: UUID, body: String, idempotencyKey: UUID) async throws -> ChatMessage { try fail() }
    func attendance(applicationId: UUID) async throws -> AttendanceStatus { try fail() }
    func checkIn(applicationId: UUID, coordinate: CheckInCoordinate, idempotencyKey: UUID) async throws -> CheckInResult { try fail() }
    func confirmCounterpart(applicationId: UUID, slot: String, attended: Bool, idempotencyKey: UUID) async throws -> AttendanceStatus { try fail() }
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
