import Foundation

// Sprint 3 S3-B client boundary: individual relationship
// formation after a Meeting -- Interest (호감), After
// request/accept, Friendship list/detail, personal (direct)
// chat, contact-exchange mutual consent, Friendship
// termination, and block/report linkage.
//
// Contract status (main af3a2505, .025 PR #131 + .027):
// - meeting_interest_send/withdraw/list,
//   meeting_after_request/decide/list,
//   friendship_chat_send/list, friendship_contact_consent,
//   friendship_end and meeting_report are the landed .025
//   contract. Interest opens at
//   max(sender_attended_at, recipient_attended_at) + 30m and
//   closes at meeting end + 7d (OD-B5); the recipient sees
//   the sender immediately (PP-OD-11-S2). Mutual interest
//   and explicit After acceptance are distinct states
//   (PP-OD-11-S3/20-S1): neither auto-creates the next.
// - friendship_list/friendship_detail/friendship_block/
//   meeting_block_counterpart are .027 (this package): .025
//   had no Friendship query surface and no block path that
//   avoids exposing the counterpart accountId.
// - Contact exchange is consent state only. Real contact
//   values are never stored or projected and stay
//   fail-closed until the contact-value policy is approved;
//   mutual consent therefore reveals nothing in this UI yet.
// - People are addressed only by opaque opponent slot
//   ("a"/"b") / ref (opponent_a/opponent_b/me/friend) plus
//   nickname. accountId never reaches this layer.
// - Unknown enum values fail closed (.unknown), matching
//   the Meeting/Formation tolerant-enum discipline.

enum InterestDirection: FormationStateEnum {
    case sent, received, unknown(String)
    init(rawValue: String) {
        switch rawValue {
        case "sent": self = .sent
        case "received": self = .received
        default: self = .unknown(rawValue)
        }
    }
    var rawValue: String {
        switch self {
        case .sent: "sent"
        case .received: "received"
        case .unknown(let value): value
        }
    }
}

enum InterestStatus: FormationStateEnum {
    case sent, withdrawn, invalidated, unknown(String)
    init(rawValue: String) {
        switch rawValue {
        case "sent": self = .sent
        case "withdrawn": self = .withdrawn
        case "invalidated": self = .invalidated
        default: self = .unknown(rawValue)
        }
    }
    var rawValue: String {
        switch self {
        case .sent: "sent"
        case .withdrawn: "withdrawn"
        case .invalidated: "invalidated"
        case .unknown(let value): value
        }
    }
}

/// One pair-private Interest row as I may see it: mine sent,
/// or received with the sender shown immediately. Teammates
/// never receive these rows from the server.
struct MeetingInterest: Identifiable, Equatable, Sendable {
    let id: UUID
    var direction: InterestDirection
    /// Opaque counterpart ref (opponent_a/opponent_b).
    var counterpartRef: String
    var counterpartSlot: String?
    var counterpartNickname: String
    var status: InterestStatus
    /// Derived pair judgement: both directions currently
    /// `sent`. Mutual interest alone creates nothing.
    var mutual: Bool
    var createdAt: Date
    var isActive: Bool { status == .sent }
}

struct InterestResult: Equatable, Sendable {
    var interestId: UUID?
    var recipientRef: String
    var status: InterestStatus
    var mutual: Bool
}

enum AfterStatus: FormationStateEnum {
    case requested, accepted, declined, withdrawn, expired
    case unknown(String)
    init(rawValue: String) {
        switch rawValue {
        case "requested": self = .requested
        case "accepted": self = .accepted
        case "declined": self = .declined
        case "withdrawn": self = .withdrawn
        case "expired": self = .expired
        default: self = .unknown(rawValue)
        }
    }
    var rawValue: String {
        switch self {
        case .requested: "requested"
        case .accepted: "accepted"
        case .declined: "declined"
        case .withdrawn: "withdrawn"
        case .expired: "expired"
        case .unknown(let value): value
        }
    }
    var isPending: Bool { self == .requested }
}

enum AfterDecision: String, Equatable, Sendable {
    case accept, decline, withdraw
}

struct AfterRequest: Identifiable, Equatable, Sendable {
    let id: UUID
    var direction: InterestDirection
    var counterpartRef: String
    var counterpartSlot: String?
    var counterpartNickname: String
    var status: AfterStatus
    var expiresAt: Date
    var createdAt: Date
    /// Only the recipient may accept/decline; only the
    /// requester may withdraw. The server re-judges both.
    var canDecide: Bool { direction == .received && status.isPending }
    var canWithdraw: Bool { direction == .sent && status.isPending }
}

struct AfterRequestResult: Equatable, Sendable {
    let afterRequestId: UUID
    var recipientRef: String
    var status: AfterStatus
    var expiresAt: Date
}

struct AfterDecideResult: Equatable, Sendable {
    let afterRequestId: UUID
    var status: AfterStatus
    /// Set only on explicit accept: Friendship + direct chat
    /// were created atomically server-side.
    var friendshipId: UUID?
}

enum FriendshipStatus: FormationStateEnum {
    case active, ended, unknown(String)
    init(rawValue: String) {
        switch rawValue {
        case "active": self = .active
        case "ended": self = .ended
        default: self = .unknown(rawValue)
        }
    }
    var rawValue: String {
        switch self {
        case .active: "active"
        case .ended: "ended"
        case .unknown(let value): value
        }
    }
}

/// Consent state only; no contact value exists in any DTO.
struct ContactExchangeState: Equatable, Sendable {
    var myConsent: Bool
    var mutualConsent: Bool
}

struct DirectChatMessage: Identifiable, Equatable, Sendable {
    let id: UUID
    var isMine: Bool
    /// Nil when tombstoned.
    var body: String?
    var status: String
    var createdAt: Date
    var deleted: Bool { status == "deleted" || body == nil }
}

/// .027 friendship_list/detail projection. The source
/// application + counterpart slot exist so report linkage
/// can reuse the slot-addressed meeting_report RPC.
struct FriendshipSummary: Identifiable, Equatable, Sendable {
    let id: UUID
    var counterpartNickname: String?
    var counterpartSlot: String?
    var status: FriendshipStatus
    var sourceApplicationId: UUID?
    var createdAt: Date
    var endedAt: Date?
    var contactExchange: ContactExchangeState
    var lastMessage: DirectChatMessage?
    var displayName: String { counterpartNickname ?? "친구" }
    var isActive: Bool { status == .active }
}

struct FriendshipChat: Equatable, Sendable {
    var messages: [DirectChatMessage]
    var status: FriendshipStatus
    var contactExchange: ContactExchangeState
    var canSend: Bool { status == .active }
}

struct RelationshipBlockResult: Equatable, Sendable {
    var blocked: Bool
    /// Friendship status after a friendship_block; nil for a
    /// meeting-slot block with no Friendship.
    var friendshipStatus: FriendshipStatus?
}

// MARK: - Service boundary

/// Every mutation takes the journal idempotency key from the
/// store and forwards it unchanged.
protocol RelationshipService: Sendable {
    func interests(applicationId: UUID) async throws -> [MeetingInterest]
    func sendInterest(applicationId: UUID, recipientSlot: String,
                      idempotencyKey: UUID) async throws -> InterestResult
    func withdrawInterest(applicationId: UUID, recipientSlot: String,
                          idempotencyKey: UUID) async throws -> InterestResult

    func afterRequests(applicationId: UUID) async throws -> [AfterRequest]
    func requestAfter(applicationId: UUID, recipientSlot: String,
                      idempotencyKey: UUID) async throws -> AfterRequestResult
    func decideAfter(applicationId: UUID, afterRequestId: UUID,
                     decision: AfterDecision,
                     idempotencyKey: UUID) async throws -> AfterDecideResult

    func friendships() async throws -> [FriendshipSummary]
    func friendship(id: UUID) async throws -> FriendshipSummary
    func directChat(friendshipId: UUID) async throws -> FriendshipChat
    func sendDirectChat(friendshipId: UUID, body: String,
                        idempotencyKey: UUID) async throws -> DirectChatMessage
    func consentContactExchange(friendshipId: UUID,
                                idempotencyKey: UUID) async throws -> ContactExchangeState
    func endFriendship(friendshipId: UUID,
                       idempotencyKey: UUID) async throws -> FriendshipStatus

    func blockFriendship(friendshipId: UUID,
                         idempotencyKey: UUID) async throws -> RelationshipBlockResult
    func blockMeetingCounterpart(applicationId: UUID, targetSlot: String,
                                 idempotencyKey: UUID) async throws -> RelationshipBlockResult
    /// Slot-addressed meeting_report (.025). Reporting never
    /// auto-blocks or sanctions.
    func reportMeetingCounterpart(applicationId: UUID, targetSlot: String,
                                  reason: FormationReportReason,
                                  statement: String?,
                                  idempotencyKey: UUID) async throws -> FormationReport
}

/// Fail-closed implementation for contexts without a server
/// session. Never fabricates interest, friendship, chat or
/// consent state.
struct UnconnectedRelationshipService: RelationshipService {
    private func fail<T>() throws -> T { throw FormationFailure.generic }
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

enum RelationshipBuild {
    static func makeService() -> any RelationshipService {
        #if DEBUG || REEL_DEMO
        DemoRelationshipService()
        #else
        UnconnectedRelationshipService()
        #endif
    }
}
