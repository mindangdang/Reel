import Foundation

// R2-E-1a Formation API client + DTOs.
//
// Contract: docs/migration/r2-client-contract.md as superseded by migration
// .015 (safety_team_targets, relation-gated block, restricted-account safety
// capability) and .016 (invite_my_waiting accepter waiting recovery).
// DTOs decode the server's camelCase projections directly; no
// translation layer. Nullable RPC parameters are sent as explicit JSON null
// (PostgREST cannot match a function when a no-default parameter is absent).
// formation_photo_access is deliberately not exposed: photo bytes only ever
// arrive through the profile-photo Edge function, which re-authorizes.

// MARK: - Tolerant state enums

/// Server state strings decode tolerantly: an unrecognized future value
/// becomes `.unknown` instead of failing the whole list decode.
protocol FormationStateEnum: Codable, Equatable, Hashable, Sendable {
    init(rawValue: String)
    var rawValue: String { get }
}

extension FormationStateEnum {
    init(from decoder: Decoder) throws {
        self.init(rawValue: try decoder.singleValueContainer().decode(String.self))
    }
    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

enum InvitationKind: FormationStateEnum, Equatable, Hashable {
    case link, phone, unknown(String)
    init(rawValue: String) {
        switch rawValue {
        case "link": self = .link
        case "phone": self = .phone
        default: self = .unknown(rawValue)
        }
    }
    var rawValue: String {
        switch self { case .link: "link"; case .phone: "phone"; case .unknown(let value): value }
    }
}

enum InvitationState: FormationStateEnum, Equatable, Hashable {
    case open, accepted, declined, cancelled, expired, withdrawn, notSelected, selected, unknown(String)
    init(rawValue: String) {
        switch rawValue {
        case "open": self = .open
        case "accepted": self = .accepted
        case "declined": self = .declined
        case "cancelled": self = .cancelled
        case "expired": self = .expired
        case "withdrawn": self = .withdrawn
        case "not_selected": self = .notSelected
        case "selected": self = .selected
        default: self = .unknown(rawValue)
        }
    }
    var rawValue: String {
        switch self {
        case .open: "open"; case .accepted: "accepted"; case .declined: "declined"
        case .cancelled: "cancelled"; case .expired: "expired"; case .withdrawn: "withdrawn"
        case .notSelected: "not_selected"; case .selected: "selected"
        case .unknown(let value): value
        }
    }
    var isTerminal: Bool {
        switch self {
        case .declined, .cancelled, .expired, .withdrawn, .notSelected, .selected: true
        case .open, .accepted, .unknown: false
        }
    }
}

enum DispatchState: FormationStateEnum, Equatable, Hashable {
    case queued, sent, failed, unknown(String)
    init(rawValue: String) {
        switch rawValue {
        case "queued": self = .queued
        case "sent": self = .sent
        case "failed": self = .failed
        default: self = .unknown(rawValue)
        }
    }
    var rawValue: String {
        switch self { case .queued: "queued"; case .sent: "sent"; case .failed: "failed"; case .unknown(let v): v }
    }
}

enum BatchState: FormationStateEnum, Equatable, Hashable {
    case open, closed, cancelled, expired, unknown(String)
    init(rawValue: String) {
        switch rawValue {
        case "open": self = .open
        case "closed": self = .closed
        case "cancelled": self = .cancelled
        case "expired": self = .expired
        default: self = .unknown(rawValue)
        }
    }
    var rawValue: String {
        switch self {
        case .open: "open"; case .closed: "closed"; case .cancelled: "cancelled"
        case .expired: "expired"; case .unknown(let v): v
        }
    }
}

enum AcceptanceState: FormationStateEnum, Equatable, Hashable {
    case waiting, declined, withdrawn, expired, notSelected, selected, unknown(String)
    init(rawValue: String) {
        switch rawValue {
        case "waiting": self = .waiting
        case "declined": self = .declined
        case "withdrawn": self = .withdrawn
        case "expired": self = .expired
        case "not_selected": self = .notSelected
        case "selected": self = .selected
        default: self = .unknown(rawValue)
        }
    }
    var rawValue: String {
        switch self {
        case .waiting: "waiting"; case .declined: "declined"; case .withdrawn: "withdrawn"
        case .expired: "expired"; case .notSelected: "not_selected"; case .selected: "selected"
        case .unknown(let v): v
        }
    }
}

enum TeamState: FormationStateEnum, Equatable, Hashable {
    case active, disbanded, unknown(String)
    init(rawValue: String) {
        switch rawValue {
        case "active": self = .active
        case "disbanded": self = .disbanded
        default: self = .unknown(rawValue)
        }
    }
    var rawValue: String {
        switch self { case .active: "active"; case .disbanded: "disbanded"; case .unknown(let v): v }
    }
}

enum ConditionState: FormationStateEnum, Equatable, Hashable {
    case awaitingPeer, approved, rejected, unknown(String)
    init(rawValue: String) {
        switch rawValue {
        case "awaiting_peer": self = .awaitingPeer
        case "approved": self = .approved
        case "rejected": self = .rejected
        default: self = .unknown(rawValue)
        }
    }
    var rawValue: String {
        switch self {
        case .awaitingPeer: "awaiting_peer"; case .approved: "approved"
        case .rejected: "rejected"; case .unknown(let v): v
        }
    }
}

enum ConditionDecision: FormationStateEnum, Equatable, Hashable {
    case approved, rejected, unknown(String)
    init(rawValue: String) {
        switch rawValue {
        case "approved": self = .approved
        case "rejected": self = .rejected
        default: self = .unknown(rawValue)
        }
    }
    var rawValue: String {
        switch self { case .approved: "approved"; case .rejected: "rejected"; case .unknown(let v): v }
    }
}

enum BlockState: FormationStateEnum, Equatable, Hashable {
    case blocked, unblocked, unknown(String)
    init(rawValue: String) {
        switch rawValue {
        case "blocked": self = .blocked
        case "unblocked": self = .unblocked
        default: self = .unknown(rawValue)
        }
    }
    var rawValue: String {
        switch self { case .blocked: "blocked"; case .unblocked: "unblocked"; case .unknown(let v): v }
    }
}

enum ReportState: FormationStateEnum, Equatable, Hashable {
    case submitted, underReview, resolved, rejected, unknown(String)
    init(rawValue: String) {
        switch rawValue {
        case "submitted": self = .submitted
        case "under_review": self = .underReview
        case "resolved": self = .resolved
        case "rejected": self = .rejected
        default: self = .unknown(rawValue)
        }
    }
    var rawValue: String {
        switch self {
        case .submitted: "submitted"; case .underReview: "under_review"
        case .resolved: "resolved"; case .rejected: "rejected"; case .unknown(let v): v
        }
    }
}

enum PreviewState: FormationStateEnum, Equatable, Hashable {
    case valid, expired, unknown(String)
    init(rawValue: String) {
        switch rawValue {
        case "valid": self = .valid
        case "expired": self = .expired
        default: self = .unknown(rawValue)
        }
    }
    var rawValue: String {
        switch self { case .valid: "valid"; case .expired: "expired"; case .unknown(let v): v }
    }
}

enum InboxDestinationKind: FormationStateEnum, Equatable, Hashable {
    case invitation, invitationBatch, team
    /// Sprint 1 aggregates (handoff 13 §1): destinationId is the
    /// Plan or Application identity; consent/reservation/meeting
    /// events also land on the Application screen.
    case plan, application, consent, reservation, meeting
    /// Sprint 3 aggregates (.029): question/venue/interest/
    /// after/payment/settlement destinationId is the
    /// Application identity; group is the Group identity and
    /// reunion the proposal identity.
    case question, venue, interest, after
    case payment, settlement, group, reunion
    /// S4-B3 reporter result notice; opens the safety surface.
    case report
    case unknown(String)
    init(rawValue: String) {
        switch rawValue {
        case "invitation": self = .invitation
        case "invitation_batch": self = .invitationBatch
        case "team": self = .team
        case "plan": self = .plan
        case "application": self = .application
        case "consent": self = .consent
        case "reservation": self = .reservation
        case "meeting": self = .meeting
        case "question": self = .question
        case "venue": self = .venue
        case "interest": self = .interest
        case "after": self = .after
        case "payment": self = .payment
        case "settlement": self = .settlement
        case "group": self = .group
        case "reunion": self = .reunion
        case "report": self = .report
        default: self = .unknown(rawValue)
        }
    }
    var rawValue: String {
        switch self {
        case .invitation: "invitation"; case .invitationBatch: "invitation_batch"
        case .team: "team"; case .plan: "plan"; case .application: "application"
        case .consent: "consent"; case .reservation: "reservation"
        case .meeting: "meeting"
        case .question: "question"; case .venue: "venue"
        case .interest: "interest"; case .after: "after"
        case .payment: "payment"; case .settlement: "settlement"
        case .group: "group"; case .reunion: "reunion"
        case .report: "report"
        case .unknown(let v): v
        }
    }
    var isApplicationDestination: Bool {
        switch self {
        case .application, .consent, .reservation, .meeting,
             .question, .venue, .payment, .settlement: true
        default: false
        }
    }
}

/// W2 Q11 report taxonomy. The server also requires a statement for "other".
enum FormationReportReason: String, CaseIterable, Codable, Equatable, Hashable, Sendable {
    case rude, fake, unsafe, spam, other
    var label: String {
        switch self {
        case .rude: "욕설 및 불쾌한 언행"
        case .fake: "허위 프로필 및 사칭"
        case .unsafe: "위협 및 안전 문제"
        case .spam: "광고 및 스팸"
        case .other: "기타"
        }
    }
}

enum InviteRespondAction: String, Codable, Equatable, Sendable {
    case accept, decline, withdraw
}

enum InviteManageAction: String, Codable, Equatable, Sendable {
    case cancelInvitation = "cancel_invitation"
    case cancelBatch = "cancel_batch"
    case closeUnselected = "close_unselected"
    case resend, reissue
    /// resend/reissue need the server secret and must go through Edge.
    var requiresEdge: Bool { self == .resend || self == .reissue }
}

// MARK: - DTOs

/// Stage-scoped profile disclosure. `age`/`gender` keys are absent (not
/// null) unless PASS-verified; self-reported values never appear here.
/// Team-stage summaries additionally carry intro/region/interestIds.
struct FormationProfileSummary: Codable, Equatable, Sendable {
    let nickname: String?
    let photoRef: UUID?
    let age: Int?
    let gender: String?
    let intro: String?
    let region: String?
    let interestIds: [String]?
}

struct FormationLimitWarning: Codable, Equatable, Sendable {
    let limit: Int
    let activeTeamCount: Int
}

struct FormationInvitation: Codable, Equatable, Sendable, Identifiable {
    let inviteBatchId: UUID
    let invitationId: UUID
    let kind: InvitationKind
    let revision: Int
    let state: InvitationState
    let targetRef: UUID?
    let expiresAt: Date
    let dispatchState: DispatchState
    let dispatchAttempt: Int
    let resendAvailableAt: Date?
    let acceptanceId: UUID?
    let createdAt: Date
    let respondedAt: Date?
    var id: UUID { invitationId }
}

/// create_link response: the invitation projection plus link fields.
/// On same-key replay `linkUrl` is null and `reissueRequired` is true;
/// the token is never re-exposed.
struct FormationCreatedLink: Decodable, Equatable, Sendable {
    let invitation: FormationInvitation
    let linkUrl: String?
    let linkAvailable: Bool
    let reissueRequired: Bool
    let limitWarning: FormationLimitWarning?

    private enum Keys: String, CodingKey {
        case linkUrl, linkAvailable, reissueRequired, limitWarning
    }
    init(from decoder: Decoder) throws {
        invitation = try FormationInvitation(from: decoder)
        let container = try decoder.container(keyedBy: Keys.self)
        linkUrl = try container.decodeIfPresent(String.self, forKey: .linkUrl)
        linkAvailable = try container.decode(Bool.self, forKey: .linkAvailable)
        reissueRequired = try container.decode(Bool.self, forKey: .reissueRequired)
        limitWarning = try container.decodeIfPresent(FormationLimitWarning.self, forKey: .limitWarning)
    }
}

struct FormationSendPhonesResult: Decodable, Equatable, Sendable {
    let inviteBatchId: UUID
    let results: [FormationInvitation]
    let limitWarning: FormationLimitWarning?
}

struct FormationInvitePreview: Decodable, Equatable, Sendable {
    let inviterNickname: String
    let state: PreviewState
    let isTeamFormationInvite: Bool
    let expiresAt: Date
}

struct FormationAcceptance: Decodable, Equatable, Sendable, Identifiable {
    let acceptanceId: UUID
    let inviteBatchId: UUID
    let invitationId: UUID
    let state: AcceptanceState
    let revision: Int
    let respondedAt: Date
    let waitExpiresAt: Date?
    let terminalAt: Date?
    let teamId: UUID?
    let inviterProfileSummary: FormationProfileSummary
    let accepterProfileSummary: FormationProfileSummary
    let counterpartyProfileSummary: FormationProfileSummary
    let duplicateWaiting: Bool?
    let limitWarning: FormationLimitWarning?
    var id: UUID { acceptanceId }
}

struct FormationInviteBatch: Decodable, Equatable, Sendable, Identifiable {
    let inviteBatchId: UUID
    let kind: InvitationKind
    let state: BatchState
    let revision: Int
    let invitations: [FormationInvitation]
    let acceptancesCount: Int
    let waitingAcceptancesCount: Int
    let expiresAt: Date?
    let createdAt: Date
    let closedAt: Date?
    var id: UUID { inviteBatchId }
}

struct FormationBatchesResult: Decodable, Equatable, Sendable {
    let batches: [FormationInviteBatch]
}

struct FormationAcceptancesResult: Decodable, Equatable, Sendable {
    let acceptances: [FormationAcceptance]
}

/// Minimal accepter-side waiting projection (.016 invite_my_waiting):
/// only what restoring the waiting screen and its withdraw action
/// needs. The counterparty summary is the invite_wait_status
/// waiting-stage disclosure; there is no invitationId, revision,
/// terminal field or account id to decode.
struct FormationWaitingAcceptance: Decodable, Equatable, Sendable, Identifiable {
    let acceptanceId: UUID
    let inviteBatchId: UUID
    let state: AcceptanceState
    let respondedAt: Date
    let waitExpiresAt: Date?
    let counterpartyProfileSummary: FormationProfileSummary
    var id: UUID { acceptanceId }
}

extension FormationWaitingAcceptance {
    /// A server-confirmed accept result, narrowed to the waiting
    /// projection so the row is correct even before the next
    /// authoritative list refresh lands.
    init(_ acceptance: FormationAcceptance) {
        self.init(acceptanceId: acceptance.acceptanceId,
                  inviteBatchId: acceptance.inviteBatchId,
                  state: acceptance.state,
                  respondedAt: acceptance.respondedAt,
                  waitExpiresAt: acceptance.waitExpiresAt,
                  counterpartyProfileSummary: acceptance.counterpartyProfileSummary)
    }
}

struct FormationMyWaitingResult: Decodable, Equatable, Sendable {
    let acceptances: [FormationWaitingAcceptance]
}

struct FormationManageResult: Decodable, Equatable, Sendable {
    let batches: [FormationInviteBatch]
    let invitation: FormationInvitation?
    let linkUrl: String?
    let linkAvailable: Bool
}

struct FormationTeamMember: Decodable, Equatable, Sendable {
    let userRef: UUID
    let isMe: Bool
    let role: String
    let profileSummary: FormationProfileSummary
}

struct FormationTeamProfile: Decodable, Equatable, Sendable {
    let name: String
    let intro: String?
    /// Team-profile CAS revision; distinct from team lifecycle revision.
    let revision: Int
    let updatedBy: UUID
    let updatedAt: Date
}

struct FormationConditionSummary: Decodable, Equatable, Sendable {
    let state: ConditionState
    let version: Int
    let conditionVersionId: UUID
    let authorRef: UUID
    let myDecision: ConditionDecision?
    let peerDecision: ConditionDecision?
}

/// Full active-team projection and the two minimal projections
/// (disbanded, or active-but-no-longer-authorized replay) share one DTO;
/// minimal forms simply omit the member/profile fields.
struct FormationTeam: Decodable, Equatable, Sendable, Identifiable {
    let teamId: UUID
    let state: TeamState
    let revision: Int?
    let createdAt: Date?
    let sourceBatchId: UUID?
    let sourceAcceptanceId: UUID?
    let members: [FormationTeamMember]?
    let partnerProfileSummary: FormationProfileSummary?
    let teamProfile: FormationTeamProfile?
    let teamCondition: FormationConditionSummary?
    let disbandedAt: Date?
    var id: UUID { teamId }
    var isMinimal: Bool { members == nil }
}

struct FormationChooseResult: Decodable, Equatable, Sendable {
    let team: FormationTeam
    let myActiveTeamCount: Int
}

struct FormationMyTeam: Decodable, Equatable, Sendable, Identifiable {
    let teamId: UUID
    let state: TeamState
    let stage: String
    let revision: Int
    let createdAt: Date
    let partnerUserRef: UUID
    let partnerSummary: FormationProfileSummary
    let conditionState: ConditionState?
    let conditionVersion: Int?
    var id: UUID { teamId }
}

struct FormationMyTeamsResult: Decodable, Equatable, Sendable {
    let teams: [FormationMyTeam]
    let activeCount: Int
    let limit: Int
    let waitingChoiceCount: Int
    let waitingSelectionCount: Int
}

struct FormationTeamDetailResult: Decodable, Equatable, Sendable {
    let team: FormationTeam
}

struct FormationLeaveResult: Decodable, Equatable, Sendable {
    struct Preserved: Decodable, Equatable, Sendable {
        let groupIds: [UUID]
        let appointmentIds: [UUID]
    }
    let team: FormationTeam
    let myActiveTeamCount: Int
    let preserved: Preserved
}

struct FormationConditionSchedule: Codable, Equatable, Sendable {
    struct Day: Codable, Equatable, Sendable {
        let date: String
        let hourSlots: [Int]
    }
    let timezone: String
    let days: [Day]
}

struct FormationConditionDraft: Decodable, Equatable, Sendable {
    let state: ConditionState
    let version: Int
    let conditionVersionId: UUID
    let authorRef: UUID
    let myDecision: ConditionDecision?
    let peerDecision: ConditionDecision?
    let schedule: FormationConditionSchedule
    let activities: [String]
    let regionCode: String?
    let anywhere: Bool
    let createdAt: Date
}

/// `applied` is always null until R4; decoded as an opaque optional so a
/// future applied object does not break this client.
struct FormationAppliedCondition: Decodable, Equatable, Sendable {}

struct FormationConditionResult: Decodable, Equatable, Sendable {
    let team: FormationTeam
    let condition: FormationConditionDraft
    let applied: FormationAppliedCondition?
}

struct FormationConditionGetResult: Decodable, Equatable, Sendable {
    let teamId: UUID
    let draft: FormationConditionDraft?
    let applied: FormationAppliedCondition?
}

struct FormationBlock: Decodable, Equatable, Sendable {
    let targetUserRef: UUID
    let state: BlockState
    let blockedAt: Date?
}

struct FormationBlockResult: Decodable, Equatable, Sendable {
    let block: FormationBlock
}

struct FormationReport: Decodable, Equatable, Sendable, Identifiable {
    let reportId: UUID
    let state: ReportState
    let createdAt: Date
    var id: UUID { reportId }
}

struct FormationReportResult: Decodable, Equatable, Sendable {
    let report: FormationReport
}

struct FormationBlockedUser: Decodable, Equatable, Sendable, Identifiable {
    let targetUserRef: UUID
    /// Own-block-list nickname only (R2-E Q4); no photo or other profile.
    let nickname: String?
    let blockedAt: Date
    var id: UUID { targetUserRef }
}

struct FormationSafetyLists: Decodable, Equatable, Sendable {
    let blocks: [FormationBlockedUser]
    let reports: [FormationReport]
}

/// Exact 3-field minimal projection for restricted accounts (Q6).
struct FormationSafetyTeamTarget: Decodable, Equatable, Sendable, Identifiable {
    let teamId: UUID
    let partnerUserRef: UUID
    let partnerNickname: String?
    var id: UUID { teamId }
}

struct FormationSafetyTeamTargetsResult: Decodable, Equatable, Sendable {
    let teams: [FormationSafetyTeamTarget]
}

struct FormationInboxEvent: Decodable, Equatable, Hashable, Sendable, Identifiable {
    let eventId: UUID
    let eventType: String
    let destinationKind: InboxDestinationKind
    let destinationId: UUID
    let createdAt: Date
    let readAt: Date?
    var id: UUID { eventId }
    var isRead: Bool { readAt != nil }
}

struct FormationInboxResult: Decodable, Equatable, Sendable {
    let events: [FormationInboxEvent]
}

struct FormationMarkReadResult: Decodable, Equatable, Sendable {
    let read: Bool
}

// MARK: - Client-side validation errors

enum FormationClientError: Error, Equatable {
    case validation
}

/// R2-E Q2 condition input minimums (client constraint; the server also
/// accepts an empty draft). Asia/Seoul future-slot check uses the
/// schedule's own timezone.
enum FormationConditionValidation {
    static func isSubmittable(schedule: FormationConditionSchedule,
                              activities: [String],
                              regionCode: String?,
                              anywhere: Bool,
                              now: Date = Date()) -> Bool {
        guard schedule.timezone == "Asia/Seoul",
              !schedule.days.isEmpty, schedule.days.count <= 31,
              activities.count <= 5,
              activities.allSatisfy({ !$0.isEmpty && $0.count <= 20 }),
              Set(activities).count == activities.count,
              anywhere == (regionCode == nil) else { return false }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Seoul") ?? .current
        let today = calendar.startOfDay(for: now)
        let currentHour = calendar.component(.hour, from: now)
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        var hasFutureSlot = false
        var totalSlots = 0
        guard Set(schedule.days.map(\.date)).count == schedule.days.count
        else { return false }
        for day in schedule.days {
            guard let date = formatter.date(from: day.date),
                  !day.hourSlots.isEmpty, day.hourSlots.count <= 24,
                  day.hourSlots.allSatisfy({ (0...23).contains($0) }),
                  Set(day.hourSlots).count == day.hourSlots.count else { return false }
            totalSlots += day.hourSlots.count
            let dayStart = calendar.startOfDay(for: date)
            if dayStart > today { hasFutureSlot = true }
            if calendar.isDate(dayStart, inSameDayAs: today),
               day.hourSlots.contains(where: { $0 > currentHour }) { hasFutureSlot = true }
            if dayStart < today { return false }
        }
        return hasFutureSlot && totalSlots <= 744
    }
}

extension FormationConditionValidation {
    /// Mirrors the server region rule (.011, same as the profile
    /// region rule): a district-level 구/시/군 name, never a
    /// metropolis-wide code. `anywhere` is the explicit alternative.
    static func isValidRegionCode(_ raw: String) -> Bool {
        let region = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard region.range(of: "^[가-힣]{1,12}[구시군]$",
                           options: .regularExpression) != nil,
              !region.hasSuffix("특별시"), !region.hasSuffix("광역시"),
              !["서울시", "부산시", "대구시", "인천시", "대전시", "울산시"]
                .contains(region)
        else { return false }
        return true
    }

    /// Server date bound for a FRESH write (today...+366 days,
    /// Asia/Seoul). Kept out of `isSubmittable` (the Q2 minimum) so
    /// the two client checks stay distinguishable; neither may block
    /// a same-key/same-payload retry of an unconfirmed intent.
    static func isWithinServerDateRange(
        schedule: FormationConditionSchedule, now: Date = Date()
    ) -> Bool {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Seoul") ?? .current
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        let today = calendar.startOfDay(for: now)
        guard let limit = calendar.date(byAdding: .day, value: 366, to: today)
        else { return false }
        return schedule.days.allSatisfy { day in
            guard let date = formatter.date(from: day.date) else { return false }
            let start = calendar.startOfDay(for: date)
            return start >= today && start <= limit
        }
    }
}

/// W2 Q11 report input contract. One reason is
/// required, `other` requires a non-blank statement, and the
/// statement is capped at 2,000 characters after trimming.
enum FormationReportValidation {
    static func isSubmittable(reason: FormationReportReason?,
                              statement: String) -> Bool {
        guard let reason else { return false }
        let trimmed = statement.trimmingCharacters(in: .whitespacesAndNewlines)
        if reason == .other, trimmed.isEmpty { return false }
        return trimmed.count <= 2000
    }
}

// MARK: - Invite token fragment handling

/// Invite tokens travel only in the URL fragment (`#invite_token=<64hex>`)
/// and are submitted in request bodies. Query/path tokens are rejected.
enum InviteToken {
    static func isValid(_ token: String) -> Bool {
        token.range(of: "^[0-9a-f]{64}$", options: .regularExpression) != nil
    }

    static func extract(from url: URL) -> String? {
        guard let fragment = url.fragment, !fragment.isEmpty else { return nil }
        for pair in fragment.split(separator: "&") {
            let parts = pair.split(separator: "=", maxSplits: 1)
            guard parts.count == 2, parts[0] == "invite_token" else { continue }
            let token = String(parts[1])
            return isValid(token) ? token : nil
        }
        return nil
    }
}

// MARK: - Failure mapping

/// Normalized Formation failure for UI state. Server text is never
/// forwarded; messages are the contract §3 user-visible strings.
enum FormationFailure: Error, Equatable, Sendable {
    case unauthenticated
    case accountRestricted
    case registrationIncomplete
    case unavailable
    case versionConflict
    case idempotencyConflict
    case rateLimited(retryAfterSeconds: Int?)
    case resendTooSoon(retryAfterSeconds: Int?)
    case inviteInvalid
    case inviteExpired
    case alreadyResponded
    case teamLimitReached
    case planLimitReached
    case duplicate
    case invalidState
    case validation
    case forbidden
    case reauthenticationRequired
    case providerUnavailable
    case paymentDeadlinePassed
    case paymentAlreadyPaid
    case paymentIntentActive
    /// Transport/timeout/5xx: the mutation may have committed. Keep the
    /// same idempotency key; never fabricate success or confirmed failure.
    case unknownOutcome
    case generic

    init(_ error: Error) {
        // Cancellation after dispatch is an unknown outcome, never a
        // confirmed failure: the request may have committed.
        if error is CancellationError { self = .unknownOutcome; return }
        if error is FormationClientError { self = .validation; return }
        if let failure = error as? FormationFailure { self = failure; return }
        if let session = error as? SessionFailure {
            switch session {
            case .authentication, .sessionChanged: self = .unauthenticated
            case .network, .invalidResponse: self = .unknownOutcome
            case .storage, .storageAndRevocation, .configuration: self = .generic
            }
            return
        }
        guard let api = error as? FoundationAPIError else { self = .generic; return }
        switch api {
        case .authentication: self = .unauthenticated
        case .configuration: self = .generic
        case .invalidResponse, .transport, .transientTransport: self = .unknownOutcome
        case .retryAfter(let code, _, let seconds):
            switch code {
            case "INVITE_RESEND_TOO_SOON": self = .resendTooSoon(retryAfterSeconds: seconds)
            case "RATE_LIMITED": self = .rateLimited(retryAfterSeconds: seconds)
            default: self = .generic
            }
        case .server(let code, let status):
            // A 5xx may have committed server-side; it is never a
            // confirmed failure (provider-unavailable is the exception:
            // the server definitively did not dispatch).
            if status >= 500, code != "PROVIDER_UNAVAILABLE" {
                self = .unknownOutcome
                return
            }
            switch code {
            case "UNAUTHENTICATED", "SESSION_EXPIRED": self = .unauthenticated
            case "ACCOUNT_RESTRICTED": self = .accountRestricted
            case "REGISTRATION_INCOMPLETE": self = .registrationIncomplete
            case "RESOURCE_NOT_FOUND": self = .unavailable
            case "VERSION_CONFLICT", "CONSENT_VERSION_STALE", "TERMS_CHANGED":
                self = .versionConflict
            case "IDEMPOTENCY_KEY_CONFLICT": self = .idempotencyConflict
            case "RATE_LIMITED": self = .rateLimited(retryAfterSeconds: nil)
            case "INVITE_RESEND_TOO_SOON": self = .resendTooSoon(retryAfterSeconds: nil)
            case "INVITE_INVALID": self = .inviteInvalid
            case "INVITE_EXPIRED": self = .inviteExpired
            case "INVITE_ALREADY_RESPONDED": self = .alreadyResponded
            case "TEAM_LIMIT_REACHED": self = .teamLimitReached
            case "PLAN_LIMIT_REACHED", "PLAN_LIMIT", "QUOTA_EXCEEDED":
                self = .planLimitReached
            case "DUPLICATE_TEAM", "DUPLICATE_REQUEST", "ALREADY_SELECTED": self = .duplicate
            case "INVALID_STATE", "DEMOGRAPHICS_CHANGE_PENDING": self = .invalidState
            case "VALIDATION_FAILED": self = .validation
            case "FORBIDDEN": self = .forbidden
            case "PHOTO_REAUTH_REQUIRED", "REAUTHENTICATION_REQUIRED": self = .reauthenticationRequired
            case "PROVIDER_UNAVAILABLE": self = .providerUnavailable
            case "PAYMENT_DEADLINE_PASSED": self = .paymentDeadlinePassed
            case "PAYMENT_ALREADY_PAID": self = .paymentAlreadyPaid
            case "PAYMENT_INTENT_ACTIVE": self = .paymentIntentActive
            case "QUESTION_QUOTA_EXCEEDED", "ANSWER_ALREADY_EXISTS", "CHAT_NOT_OPEN", "CHECKIN_WINDOW_CLOSED",
                 "VENUE_CHANGE_CONSENT_REQUIRED", "DISPUTE_WINDOW_CLOSED",
                 "INTEREST_NOT_OPEN", "AFTER_NOT_ELIGIBLE",
                 "GROUP_RETENTION_CLOSED", "REUNION_NOT_ELIGIBLE":
                self = .invalidState
            case "PASS_REQUIRED", "FACE_VERIFICATION_REQUIRED", "CANDIDATE_PHOTO_DISCLOSURE_REQUIRED",
                 "CONSENT_REQUIRED", "PHOTO_REQUIRED": self = .forbidden
            default: self = .generic
            }
        }
    }

    var userMessage: String {
        switch self {
        case .unauthenticated: "로그인이 만료됐어요"
        case .accountRestricted: "계정 이용이 제한됐어요"
        case .registrationIncomplete: "가입을 먼저 마쳐주세요"
        case .unavailable: "더 이상 이용할 수 없어요"
        case .versionConflict: "최신 상태로 새로고침했어요"
        case .idempotencyConflict: "다시 시도해주세요"
        case .resendTooSoon(let seconds?): "\(seconds)초 후 다시 시도해주세요"
        case .rateLimited, .resendTooSoon(nil): "잠시 후 다시 시도해주세요"
        case .inviteInvalid: "유효하지 않은 초대예요"
        case .inviteExpired: "초대가 만료됐어요"
        case .alreadyResponded: "이미 응답한 초대예요"
        case .teamLimitReached: "팀은 최대 4개까지 만들 수 있어요"
        case .planLimitReached: "공개 중인 약속이 상한에 닿았어요"
        case .duplicate: "이미 진행 중이에요"
        case .invalidState, .forbidden: "지금은 진행할 수 없어요"
        case .validation: "입력값을 확인해 주세요"
        case .reauthenticationRequired: "본인 확인이 필요해요"
        case .providerUnavailable: "일시적으로 이용할 수 없어요"
        case .paymentDeadlinePassed: "결제 기한이 지났어요"
        case .paymentAlreadyPaid: "이미 결제했어요"
        case .paymentIntentActive: "결제가 진행 중이에요"
        case .unknownOutcome: "결과를 확인 중이에요"
        case .generic: "문제가 생겼어요"
        }
    }

    /// Automatic retry is never allowed for rate limits; unknown outcomes
    /// may only be retried by the user with the original idempotency key.
    var allowsAutomaticRetry: Bool { false }
    /// A definitive rejection of THIS dispatch: it was evaluated and
    /// not applied. That finishes a FRESH journal intent (a corrected
    /// payload may then proceed under a new key), but it does not
    /// confirm a pre-existing unknown-outcome intent: capability
    /// (accountRestricted / registrationIncomplete / forbidden),
    /// state, version, validation, and reauthentication checks can
    /// all run before the server consults the idempotency receipt —
    /// `.007 invite_link_create` checks formation capability before
    /// `receipt_lookup` — and client-side validation
    /// (FormationClientError) runs before dispatch entirely. A retry
    /// rejection therefore cannot prove the original dispatch was
    /// not applied. Everything outside this set also retains the
    /// preserved key — authentication or token-provider failure may
    /// happen before dispatch, rate limiting does not confirm the
    /// original receipt, an idempotency conflict proves a receipt
    /// exists whose effect is still unconfirmed, and
    /// generic/unknown/provider outcomes may have committed.
    var isConfirmedRejection: Bool {
        switch self {
        case .accountRestricted, .registrationIncomplete, .unavailable,
             .versionConflict, .inviteInvalid, .inviteExpired, .resendTooSoon,
             .alreadyResponded, .teamLimitReached, .planLimitReached, .duplicate,
             .invalidState, .validation, .forbidden,
             .reauthenticationRequired, .paymentDeadlinePassed,
             .paymentAlreadyPaid, .paymentIntentActive:
            true
        case .unauthenticated, .idempotencyConflict, .rateLimited,
             .providerUnavailable, .unknownOutcome, .generic:
            false
        }
    }
    /// Whether this failure finishes the journal intent. Only a
    /// confirmed rejection of a fresh intent does; a retry of an
    /// unfinished intent ends solely on a successful receipt replay
    /// or an explicit RPC-specific reconciliation, never on the
    /// current attempt's failure alone.
    func finishesJournalIntent(isRetryOfUnfinishedIntent: Bool) -> Bool {
        isConfirmedRejection && !isRetryOfUnfinishedIntent
    }
    /// Definitive denial of this relation/session: the server
    /// evaluated the read and refused it (gone, forbidden,
    /// restricted, or no longer authenticated). A refresh that
    /// fails this way must clear the last projection and close
    /// its actions instead of keeping a revoked relation on
    /// screen; transient failures (.unknownOutcome/.generic/
    /// rate limits) keep the projection with a failure marker.
    var isDefinitiveDenial: Bool {
        switch self {
        case .unavailable, .forbidden, .accountRestricted,
             .unauthenticated, .registrationIncomplete:
            true
        default:
            false
        }
    }
    /// Session-level failure the composition root routes on
    /// (login / restricted / onboarding). Child stores promote
    /// these to FormationHomeStore.sessionFailure instead of
    /// leaving the user on a dead screen.
    var isSessionFailure: Bool {
        switch self {
        case .unauthenticated, .accountRestricted,
             .registrationIncomplete:
            true
        default:
            false
        }
    }
    var requiresRefresh: Bool {
        switch self {
        case .versionConflict, .unavailable, .invalidState, .duplicate,
             .teamLimitReached, .planLimitReached, .alreadyResponded, .unknownOutcome,
             .forbidden, .idempotencyConflict, .rateLimited, .resendTooSoon,
             .providerUnavailable, .paymentDeadlinePassed,
             .paymentAlreadyPaid, .paymentIntentActive: true
        default: false
        }
    }
}

// MARK: - API service

/// Encodes an optional as explicit JSON null instead of omitting the key.
struct FormationNullable<Value: Encodable>: Encodable {
    let value: Value?
    init(_ value: Value?) { self.value = value }
    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(value)
    }
}

/// Typed Formation service for E1a/E1b/E1c. Mutations take the caller's
/// idempotency key (one per user intent; see MutationJournal) so a lost
/// response can be retried with the identical key and payload.
struct FormationAPI: Sendable {
    let client: FoundationAPIClient
    private let tokenProvider: @Sendable () async throws -> String

    init(client: FoundationAPIClient, tokenProvider: @escaping @Sendable () async throws -> String) {
        self.client = client
        self.tokenProvider = tokenProvider
    }

    private struct Empty: Encodable {}

    private func read<Body: Encodable, Response: Decodable>(
        _ name: String, _ body: Body, _ type: Response.Type
    ) async throws -> Response {
        try await client.rpc(name, body: body, bearer: try await tokenProvider(), response: type)
    }

    private func mutate<Body: Encodable, Response: Decodable>(
        _ name: String, _ body: Body, key: UUID, _ type: Response.Type
    ) async throws -> Response {
        try await client.rpc(name, body: body, bearer: try await tokenProvider(),
                             idempotencyKey: key, idempotencyParameter: "p_idempotency_key",
                             response: type)
    }

    /// Sprint 1 Plan/Discovery/Application RPCs (handoff 13). Same
    /// envelope, journal key forwarding, and error mapping as
    /// Formation; DTOs live in ServerPlanService.
    func planRead<Body: Encodable, Response: Decodable>(
        _ name: String, _ body: Body, _ type: Response.Type
    ) async throws -> Response {
        try await read(name, body, type)
    }

    func planMutate<Body: Encodable, Response: Decodable>(
        _ name: String, _ body: Body, key: UUID, _ type: Response.Type
    ) async throws -> Response {
        try await mutate(name, body, key: key, type)
    }

    /// Re-authorizing photo Edge with relation query items
    /// (discovery basis/opponent Plan, or application). Returns
    /// bytes plus the server `x-photo-kind` header.
    func planPhoto(queryItems: [URLQueryItem]) async throws -> (Data, String?) {
        try await client.profilePhotoEdge(queryItems: queryItems,
                                          bearer: try await tokenProvider())
    }

    /// Sprint 2 Meeting RPCs (handoff 14/16): payment_* is
    /// the .024 contract; meeting_* is the landed .025
    /// contract. Same envelope, journal
    /// key forwarding, and error mapping as Formation/Plan;
    /// DTOs live in ServerMeetingService.
    func meetingRead<Body: Encodable, Response: Decodable>(
        _ name: String, _ body: Body, _ type: Response.Type
    ) async throws -> Response {
        try await read(name, body, type)
    }

    func meetingMutate<Body: Encodable, Response: Decodable>(
        _ name: String, _ body: Body, key: UUID, _ type: Response.Type
    ) async throws -> Response {
        try await mutate(name, body, key: key, type)
    }

    /// Sprint 3 Group/Reunion RPCs (.028, handoff 16): same
    /// envelope, journal key forwarding, and error mapping as
    /// Formation/Plan/Meeting; DTOs live in ServerGroupService.
    func groupRead<Body: Encodable, Response: Decodable>(
        _ name: String, _ body: Body, _ type: Response.Type
    ) async throws -> Response {
        try await read(name, body, type)
    }

    func groupMutate<Body: Encodable, Response: Decodable>(
        _ name: String, _ body: Body, key: UUID, _ type: Response.Type
    ) async throws -> Response {
        try await mutate(name, body, key: key, type)
    }

    // Invitation

    private struct CreateLinkBody: Encodable {
        let action = "create_link"
        let idempotencyKey: String
    }
    func createInviteLink(idempotencyKey: UUID) async throws -> FormationCreatedLink {
        try await client.edgeInvitation(
            body: CreateLinkBody(idempotencyKey: idempotencyKey.uuidString.lowercased()),
            bearer: try await tokenProvider(), response: FormationCreatedLink.self)
    }

    private struct SendPhonesBody: Encodable {
        struct Target: Encodable { let phone_e164: String }
        let action = "send_phones"
        let targets: [Target]
        let idempotencyKey: String
    }
    /// Mirrors the server normalization (formation_phone_normalize):
    /// separators stripped, 00 prefix, domestic 01x to +82. The journal
    /// payload must be the normalized form so the same intent typed two
    /// ways keeps one idempotency key.
    static func normalizePhone(_ raw: String) -> String? {
        guard raw.count <= 32 else { return nil }
        var phone = raw.trimmingCharacters(in: .whitespaces)
            .filter { !$0.isWhitespace && !"().-".contains($0) }
        if phone.hasPrefix("00") {
            phone = "+" + phone.dropFirst(2)
        } else if phone.range(of: "^01[016789][0-9]{7,8}$",
                              options: .regularExpression) != nil {
            phone = "+82" + phone.dropFirst()
        }
        guard phone.range(of: "^\\+[1-9][0-9]{6,14}$",
                          options: .regularExpression) != nil else { return nil }
        return phone
    }

    func sendPhoneInvites(phones: [String], idempotencyKey: UUID) async throws -> FormationSendPhonesResult {
        let normalized = phones.map(Self.normalizePhone)
        guard (1...5).contains(phones.count),
              normalized.allSatisfy({ $0 != nil }),
              Set(normalized.compactMap { $0 }).count == phones.count else {
            throw FormationClientError.validation
        }
        return try await client.edgeInvitation(
            body: SendPhonesBody(targets: normalized.compactMap { $0 }
                                     .map { .init(phone_e164: $0) },
                                 idempotencyKey: idempotencyKey.uuidString.lowercased()),
            bearer: try await tokenProvider(), response: FormationSendPhonesResult.self)
    }

    private struct PreviewBody: Encodable { let p_invite_token: String }
    /// Anonymous: no user bearer is attached.
    func previewInvite(token: String) async throws -> FormationInvitePreview {
        guard InviteToken.isValid(token) else { throw FormationClientError.validation }
        return try await client.rpcAnonymous("invite_preview", body: PreviewBody(p_invite_token: token),
                                             response: FormationInvitePreview.self)
    }

    private struct RespondBody: Encodable {
        let p_invite_token: String
        let p_action: String
    }
    func respondToInvite(token: String, action: InviteRespondAction,
                         idempotencyKey: UUID) async throws -> FormationAcceptance {
        guard InviteToken.isValid(token) else { throw FormationClientError.validation }
        return try await mutate("invite_respond",
                                RespondBody(p_invite_token: token, p_action: action.rawValue),
                                key: idempotencyKey, FormationAcceptance.self)
    }

    private struct RespondMemberBody: Encodable {
        let p_invitation_id: UUID
        let p_action: String
    }
    func respondToMemberInvite(invitationId: UUID, action: InviteRespondAction,
                               idempotencyKey: UUID) async throws -> FormationAcceptance {
        guard action != .withdraw else { throw FormationClientError.validation }
        return try await mutate("invite_respond_member",
                                RespondMemberBody(p_invitation_id: invitationId, p_action: action.rawValue),
                                key: idempotencyKey, FormationAcceptance.self)
    }

    private struct WithdrawBody: Encodable { let p_acceptance_id: UUID }
    func withdrawAcceptance(acceptanceId: UUID, idempotencyKey: UUID) async throws -> FormationAcceptance {
        try await mutate("invite_withdraw", WithdrawBody(p_acceptance_id: acceptanceId),
                         key: idempotencyKey, FormationAcceptance.self)
    }

    private struct BatchesBody: Encodable {
        let p_invite_batch_id: FormationNullable<UUID>
        let p_limit: FormationNullable<Int>
    }
    func inviteBatches(batchId: UUID? = nil, limit: Int? = nil) async throws -> FormationBatchesResult {
        try await read("invite_batches",
                       BatchesBody(p_invite_batch_id: FormationNullable(batchId),
                                   p_limit: FormationNullable(limit)),
                       FormationBatchesResult.self)
    }

    private struct BatchBody: Encodable { let p_invite_batch_id: UUID }
    func inviteAcceptances(batchId: UUID) async throws -> FormationAcceptancesResult {
        try await read("invite_acceptances", BatchBody(p_invite_batch_id: batchId),
                       FormationAcceptancesResult.self)
    }

    func inviteWaitStatus(batchId: UUID) async throws -> FormationAcceptance {
        try await read("invite_wait_status", BatchBody(p_invite_batch_id: batchId),
                       FormationAcceptance.self)
    }

    /// The caller's own live selection waits, newest first (.016).
    /// This is the authoritative restore set: terminal, blocked and
    /// closed-batch waits are absent, and an empty list is success.
    func myWaiting() async throws -> FormationMyWaitingResult {
        try await read("invite_my_waiting", Empty(), FormationMyWaitingResult.self)
    }

    private struct ManageRPCBody: Encodable {
        let p_action: String
        let p_invite_batch_id: UUID
        let p_invitation_id: FormationNullable<UUID>
        let p_expected_revision: FormationNullable<Int>
    }
    private struct ManageEdgeBody: Encodable {
        let action = "manage"
        let manageAction: String
        let batchId: String
        let invitationId: String
        let expectedRevision: FormationNullable<Int>
        let idempotencyKey: String
    }
    func manageInvite(action: InviteManageAction, batchId: UUID, invitationId: UUID?,
                      expectedRevision: Int?, idempotencyKey: UUID) async throws -> FormationManageResult {
        if action == .cancelInvitation, invitationId == nil {
            throw FormationClientError.validation
        }
        if action.requiresEdge {
            guard let invitationId else { throw FormationClientError.validation }
            return try await client.edgeInvitation(
                body: ManageEdgeBody(manageAction: action.rawValue,
                                     batchId: batchId.uuidString.lowercased(),
                                     invitationId: invitationId.uuidString.lowercased(),
                                     expectedRevision: FormationNullable(expectedRevision),
                                     idempotencyKey: idempotencyKey.uuidString.lowercased()),
                bearer: try await tokenProvider(), response: FormationManageResult.self)
        }
        return try await mutate("invite_manage",
                                ManageRPCBody(p_action: action.rawValue,
                                              p_invite_batch_id: batchId,
                                              p_invitation_id: FormationNullable(invitationId),
                                              p_expected_revision: FormationNullable(expectedRevision)),
                                key: idempotencyKey, FormationManageResult.self)
    }

    // Team

    private struct ChooseBody: Encodable {
        let p_invite_batch_id: UUID
        let p_acceptance_id: UUID
    }
    func chooseTeammate(batchId: UUID, acceptanceId: UUID,
                        idempotencyKey: UUID) async throws -> FormationChooseResult {
        try await mutate("team_choose_teammate",
                         ChooseBody(p_invite_batch_id: batchId, p_acceptance_id: acceptanceId),
                         key: idempotencyKey, FormationChooseResult.self)
    }

    func myTeams() async throws -> FormationMyTeamsResult {
        try await read("my_teams", Empty(), FormationMyTeamsResult.self)
    }

    private struct TeamBody: Encodable { let p_team_id: UUID }
    func teamDetail(teamId: UUID) async throws -> FormationTeamDetailResult {
        try await read("team_detail", TeamBody(p_team_id: teamId), FormationTeamDetailResult.self)
    }

    private struct TeamProfileBody: Encodable {
        let p_team_id: UUID
        let p_name: String
        let p_intro: FormationNullable<String>
        let p_expected_revision: Int
    }
    func saveTeamProfile(teamId: UUID, name: String, intro: String?,
                         expectedRevision: Int, idempotencyKey: UUID) async throws -> FormationTeamDetailResult {
        try await mutate("team_profile_save",
                         TeamProfileBody(p_team_id: teamId, p_name: name,
                                         p_intro: FormationNullable(intro),
                                         p_expected_revision: expectedRevision),
                         key: idempotencyKey, FormationTeamDetailResult.self)
    }

    func leaveTeam(teamId: UUID, idempotencyKey: UUID) async throws -> FormationLeaveResult {
        try await mutate("team_leave", TeamBody(p_team_id: teamId),
                         key: idempotencyKey, FormationLeaveResult.self)
    }

    // Condition

    private struct ConditionSaveBody: Encodable {
        let p_team_id: UUID
        let p_expected_base_version: Int
        let p_schedule: FormationConditionSchedule
        let p_activities: [String]
        let p_region_code: FormationNullable<String>
        let p_anywhere: Bool
    }
    func saveTeamCondition(teamId: UUID, expectedBaseVersion: Int,
                           schedule: FormationConditionSchedule, activities: [String],
                           regionCode: String?, anywhere: Bool,
                           idempotencyKey: UUID) async throws -> FormationConditionResult {
        // No time-dependent client gate here: the Q2 minimum is a UI
        // submission constraint (FormationConditionValidation), and the
        // server deliberately replays a same-key retry after its slot
        // has passed. Gating in the API layer would block that replay
        // and block the same-key replay that confirms the intent.
        return try await mutate("team_condition_save",
                         ConditionSaveBody(p_team_id: teamId,
                                           p_expected_base_version: expectedBaseVersion,
                                           p_schedule: schedule, p_activities: activities,
                                           p_region_code: FormationNullable(regionCode),
                                           p_anywhere: anywhere),
                         key: idempotencyKey, FormationConditionResult.self)
    }

    func teamCondition(teamId: UUID) async throws -> FormationConditionGetResult {
        try await read("team_condition_get", TeamBody(p_team_id: teamId),
                       FormationConditionGetResult.self)
    }

    private struct ConditionDecideBody: Encodable {
        let p_team_id: UUID
        let p_condition_version_id: UUID
        let p_version: Int
        let p_decision: String
    }
    func decideTeamCondition(teamId: UUID, conditionVersionId: UUID, version: Int,
                             approve: Bool, idempotencyKey: UUID) async throws -> FormationConditionResult {
        try await mutate("team_condition_decide",
                         ConditionDecideBody(p_team_id: teamId,
                                             p_condition_version_id: conditionVersionId,
                                             p_version: version,
                                             p_decision: approve ? "approve" : "reject"),
                         key: idempotencyKey, FormationConditionResult.self)
    }

    // Safety

    private struct TargetBody: Encodable { let p_target_user_ref: UUID }
    /// Target must be a server-authorized relation userRef (Q5); there is
    /// deliberately no arbitrary-UUID lookup surface in the UI layer.
    func blockUser(targetUserRef: UUID, idempotencyKey: UUID) async throws -> FormationBlockResult {
        try await mutate("safety_block", TargetBody(p_target_user_ref: targetUserRef),
                         key: idempotencyKey, FormationBlockResult.self)
    }

    func unblockUser(targetUserRef: UUID, idempotencyKey: UUID) async throws -> FormationBlockResult {
        try await mutate("safety_unblock", TargetBody(p_target_user_ref: targetUserRef),
                         key: idempotencyKey, FormationBlockResult.self)
    }

    private struct ReportContext: Encodable { let team_id: UUID }
    private struct ReportBody: Encodable {
        let p_target_user_ref: UUID
        let p_reason_code: String
        let p_context: FormationNullable<ReportContext>
        let p_statement: FormationNullable<String>
    }
    func submitReport(targetUserRef: UUID, reason: FormationReportReason, teamId: UUID?,
                      statement: String?, idempotencyKey: UUID) async throws -> FormationReportResult {
        let trimmed = statement?.trimmingCharacters(in: .whitespacesAndNewlines)
        if reason == .other, trimmed?.isEmpty != false { throw FormationClientError.validation }
        if let trimmed, trimmed.count > 2000 { throw FormationClientError.validation }
        return try await mutate("safety_report_submit",
                                ReportBody(p_target_user_ref: targetUserRef,
                                           p_reason_code: reason.rawValue,
                                           p_context: FormationNullable(teamId.map { ReportContext(team_id: $0) }),
                                           p_statement: FormationNullable(trimmed?.isEmpty == true ? nil : trimmed)),
                                key: idempotencyKey, FormationReportResult.self)
    }

    func safetyBlocksReports() async throws -> FormationSafetyLists {
        try await read("safety_blocks_reports", Empty(), FormationSafetyLists.self)
    }

    func accountRestrictionNotice() async throws -> AccountRestrictionNotice {
        try await read("account_restriction_notice", Empty(), AccountRestrictionNotice.self)
    }

    func safetyTeamTargets() async throws -> FormationSafetyTeamTargetsResult {
        try await read("safety_team_targets", Empty(), FormationSafetyTeamTargetsResult.self)
    }

    // Inbox

    private struct InboxBody: Encodable { let p_limit: FormationNullable<Int> }
    func formationInbox(limit: Int? = nil) async throws -> FormationInboxResult {
        try await read("formation_inbox_list", InboxBody(p_limit: FormationNullable(limit)),
                       FormationInboxResult.self)
    }

    private struct MarkReadBody: Encodable { let p_event_id: UUID }
    func markInboxRead(eventId: UUID) async throws -> FormationMarkReadResult {
        try await read("formation_inbox_mark_read", MarkReadBody(p_event_id: eventId),
                       FormationMarkReadResult.self)
    }

    // Daily-share answer media (.029): reserve is an RPC;
    // upload/read go through the re-authorizing Edge relay.
    private struct AnswerMediaReserveBody: Encodable {
        let p_application_id: UUID
        let p_question_id: UUID
    }
    func answerMediaReserve(applicationId: UUID, questionId: UUID,
                            idempotencyKey: UUID) async throws -> AnswerMediaReservation {
        try await mutate("answer_media_reserve",
                         AnswerMediaReserveBody(p_application_id: applicationId,
                                                p_question_id: questionId),
                         key: idempotencyKey, AnswerMediaReservation.self)
    }

    func answerMediaUpload(applicationId: UUID, questionId: UUID,
                           mediaId: UUID, pngData: Data) async throws {
        _ = try await client.answerMediaEdge(
            queryItems: Self.answerMediaQuery(applicationId, questionId, mediaId),
            png: pngData, bearer: try await tokenProvider())
    }

    func answerMediaFetch(applicationId: UUID, questionId: UUID,
                          mediaId: UUID) async throws -> Data {
        try await client.answerMediaEdge(
            queryItems: Self.answerMediaQuery(applicationId, questionId, mediaId),
            png: nil, bearer: try await tokenProvider())
    }

    private static func answerMediaQuery(
        _ applicationId: UUID, _ questionId: UUID, _ mediaId: UUID
    ) -> [URLQueryItem] {
        [URLQueryItem(name: "applicationId",
                      value: applicationId.uuidString.lowercased()),
         URLQueryItem(name: "questionId",
                      value: questionId.uuidString.lowercased()),
         URLQueryItem(name: "mediaId",
                      value: mediaId.uuidString.lowercased())]
    }

    // Relation profile photo bytes (Edge re-authorizes every read).
    func profilePhotoData(photoRef: UUID) async throws -> Data {
        try await client.profilePhoto(photoRef, bearer: try await tokenProvider())
    }
}
