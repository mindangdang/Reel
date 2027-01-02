import Foundation

// Sprint 1 S1-C/E client boundary: Plan, Discovery, Application,
// Consent and temporary Reservation.
//
// The physical API contract is fixed by handoff 13 (B-2~D-2
// confirmed DTO/state/error). This file defines client-side
// projections and a service protocol; wire DTOs live in
// ServerPlanService. Screens and the store depend only on this
// protocol: the server adapter is the production path, and the
// explicit mock fixture (Debug/Demo builds only) drives tests.
//
// Sprint 1 Owner Decisions (2026-12-25) reflected here: publication
// needs both teammates' explicit approval and a condition change
// hides exposure until re-approval (1); applying counts as the
// applicant's consent only for the clearly shown terms matching the
// final digest (2); the gender condition is an allowed-composition
// set, unset means no restriction, both sides must match (3);
// activities are catalog codes only and the Plan/Meeting
// intersection is at least 60 minutes (5); consent deadline and
// payment deadline are server-issued dates (4, 6). Approval and
// consent states remain server projections (`publishApproval`,
// `myPublishApproval`, `myConsentState`), never client decisions.
// The client never substitutes its own authorization or eligibility
// checks for the server's; it only renders the projection and
// disables actions the projection already rules out.

// MARK: - Plan projection

enum PlanStatus: FormationStateEnum, Equatable, Hashable {
    case draft, published, paused, expired, closed, unknown(String)
    init(rawValue: String) {
        switch rawValue {
        case "draft": self = .draft
        case "published": self = .published
        case "paused": self = .paused
        case "expired": self = .expired
        case "closed": self = .closed
        default: self = .unknown(rawValue)
        }
    }
    var rawValue: String {
        switch self {
        case .draft: "draft"
        case .published: "published"
        case .paused: "paused"
        case .expired: "expired"
        case .closed: "closed"
        case .unknown(let value): value
        }
    }
    var isEnded: Bool { self == .expired || self == .closed }
    var isKnown: Bool { if case .unknown = self { false } else { true } }
}

/// Server projection of the publication-approval state. Whether both
/// members must approve publication is an undecided policy
/// (P0D-03); the client renders whichever state the server reports.
enum PlanPublishApproval: FormationStateEnum, Equatable, Hashable {
    case notRequired, awaitingPartner, approved, unknown(String)
    init(rawValue: String) {
        switch rawValue {
        case "not_required": self = .notRequired
        case "awaiting_partner": self = .awaitingPartner
        case "approved": self = .approved
        default: self = .unknown(rawValue)
        }
    }
    var rawValue: String {
        switch self {
        case .notRequired: "not_required"
        case .awaitingPartner: "awaiting_partner"
        case .approved: "approved"
        case .unknown(let value): value
        }
    }
}

/// One allowed opponent gender composition: a sorted multiset of
/// PASS-verified genders (contract `allowedCompositions`). The
/// condition is a set of these; empty means no restriction.
struct GenderCompositionOption: Identifiable, Equatable, Sendable {
    let composition: [String]
    let label: String
    var id: String { composition.joined(separator: "+") }
}

/// One catalog activity. Plans carry codes only (Owner Decision 5);
/// free-text activities do not exist.
struct ActivityOption: Identifiable, Equatable, Sendable {
    let id: String
    let label: String
}

struct PlanSummary: Identifiable, Equatable, Sendable {
    let id: UUID
    let teamId: UUID
    var status: PlanStatus
    var activityCodes: [String]
    var activityTitles: [String]
    var startsAt: Date
    var endsAt: Date
    var regionLabel: String
    /// Server-rendered label of the opponent gender condition.
    var genderConditionLabel: String
    /// Allowed opponent compositions; empty means no restriction.
    var genderCompositions: [[String]]
    /// Plan revision for CAS updates (contract `revision`).
    var version: Int
    /// Whether a teammate recorded publish intent
    /// (`publishRequestedBy`); approval alone does not publish.
    var publishRequested: Bool
    var publishApproval: PlanPublishApproval
    /// My own publication-approval state (both teammates must
    /// approve; the server projection says where I stand).
    var myPublishApproval: MyConsentState
    var updatedAt: Date
    /// Current version identity for publish/approve (contract
    /// `version.versionId`). Publish/approve bind to the version
    /// the user actually saw; a nil identity fails closed in the
    /// store instead of approving whatever is current server-side.
    var versionId: UUID? = nil
    /// Region is anywhere (contract `anywhere`, regionCode null).
    var anywhere: Bool = false
}

/// Editor input. Only the shared slice of the plan is stored
/// (activity, time band, region); the original full schedule is
/// never part of a Plan.
struct PlanInput: Equatable, Sendable {
    var activityCodes: [String]
    var startsAt: Date
    var endsAt: Date
    var regionLabel: String
    /// Allowed opponent compositions; empty means no restriction.
    var genderCompositions: [[String]]

    var anywhere = false

    /// Validate the actual whole-minute interval sent to the RPC.
    static let minimumDuration: TimeInterval = 60 * 60

    var isSubmittable: Bool {
        let value = normalized()
        return !value.activityCodes.isEmpty && value.activityCodes.count <= 5
            && value.activityCodes.allSatisfy { code in
                PlanCatalog.activities.contains { $0.id == code }
            }
            && (value.anywhere || Self.isValidRegionCode(value.regionLabel))
            && value.endsAt.timeIntervalSince(value.startsAt) >= Self.minimumDuration
            && value.startsAt > Date()
    }

    /// Region code shape (contract): Hangul district ending in
    /// 구/시/군, never a metropolitan-wide (광역) name such as
    /// 서울시/서울특별시/부산광역시; the code itself is the display
    /// label. Delegates to the Formation rule so the client
    /// mirrors the server exactly (AUD-S1-06). `anywhere` is
    /// mutually exclusive with a district.
    static func isValidRegionCode(_ value: String) -> Bool {
        FormationConditionValidation.isValidRegionCode(value)
    }

    /// The exact value sent to the service and digested into the
    /// journal payload: trimmed, de-duplicated, sorted, dates
    /// truncated to whole minutes so re-entry reproduces it.
    func normalized() -> PlanInput {
        func canonical(_ values: [String]) -> [String] {
            var seen = Set<String>()
            return values
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty && seen.insert($0).inserted }
                .sorted()
        }
        func minute(_ date: Date) -> Date {
            Date(timeIntervalSince1970: (date.timeIntervalSince1970 / 60).rounded(.down) * 60)
        }
        var seenCompositions = Set<String>()
        let compositions = genderCompositions
            .map { $0.sorted() }
            .filter { !$0.isEmpty && seenCompositions.insert($0.joined(separator: "+")).inserted }
            .sorted { $0.joined(separator: "+") < $1.joined(separator: "+") }
        return PlanInput(activityCodes: canonical(activityCodes),
                         startsAt: minute(startsAt), endsAt: minute(endsAt),
                         regionLabel: anywhere ? "" : regionLabel.trimmingCharacters(in: .whitespaces),
                         genderCompositions: compositions, anywhere: anywhere)
    }
}

struct TeamPlanList: Equatable, Sendable {
    var plans: [PlanSummary]
    /// Server-counted published Plans against the per-team cap.
    var publishedCount: Int
    var publishedLimit: Int
    var genderOptions: [GenderCompositionOption]
    var activitySuggestions: [ActivityOption]
}

// MARK: - Discovery projection

enum DiscoveryPhotoKind: FormationStateEnum, Equatable, Hashable {
    case real, aiGenerated, unknown(String)
    init(rawValue: String) {
        switch rawValue {
        case "real": self = .real
        case "ai_generated": self = .aiGenerated
        default: self = .unknown(rawValue)
        }
    }
    var rawValue: String {
        switch self {
        case .real: "real"
        case .aiGenerated: "ai_generated"
        case .unknown(let value): value
        }
    }
    /// AI-generated photos must always carry a visible label
    /// (PP-OD-14-S2); the metadata comes from the server and the
    /// client cannot hide it.
    var requiresAILabel: Bool { self == .aiGenerated }
}

struct DiscoveryPhoto: Identifiable, Equatable, Sendable {
    let id: UUID
    var kind: DiscoveryPhotoKind
    /// Opaque server photo reference; bytes are issued only through
    /// the re-authorizing photo path, never a storage URL.
    var photoRef: UUID?
}

struct DiscoveryMember: Identifiable, Equatable, Sendable {
    /// Opaque relation-scoped reference, not an account identifier.
    let id: UUID
    var nickname: String
    /// PASS-verified age/gender only; self-reported values are never
    /// projected into discovery.
    var age: Int?
    var genderLabel: String?
    var intro: String?
    var interestLabels: [String]
    var photos: [DiscoveryPhoto]
    /// Opaque opponent slot ("a"/"b") on Application
    /// projections, for slot-addressed Sprint 2 actions
    /// (question recipient, attendance confirmation). Nil on
    /// Discovery cards, which have no such relation yet.
    var slot: String? = nil
}

struct DiscoveryCard: Identifiable, Equatable, Sendable {
    let planId: UUID
    var teamName: String
    var teamIntro: String?
    var members: [DiscoveryMember]
    var activityCodes: [String]
    var activityTitles: [String]
    var startsAt: Date
    var endsAt: Date
    var regionLabel: String
    /// Derived terms shown before applying; the digest is submitted
    /// with the application as the applicant's explicit consent.
    var termsPreview: TermsSnapshot
    var anywhere: Bool = false
    var id: UUID { planId }
}

/// Own-side discovery eligibility projection (handoff 13 §3):
/// ineligibility is guidance, not an error. Teammate detail
/// reasons are never projected.
struct DiscoveryEligibility: Equatable, Sendable {
    var eligible: Bool
    var myReasons: [String]
    var teammateEligible: Bool
    var basisReasons: [String]
}

/// Client-chosen discovery narrowing. Hard filters (eligibility,
/// photo disclosure, block, shared member, mutual gender condition,
/// schedule conflict) are always server-enforced and are not part
/// of this filter.
/// Discovery narrowing sent as the server `p_filter
/// {activityCodes[], regionCodes[]}` (hard narrowing, cursor bound
/// to the filter hash, epoch restart on change). The mock fixture
/// narrows loaded cards locally instead.
struct DiscoveryFilter: Equatable, Sendable {
    var activityCode: String?
    var regionLabel: String?
    static let none = DiscoveryFilter()
}

struct DiscoveryPage: Equatable, Sendable {
    var cards: [DiscoveryCard]
    /// Opaque server cursor; nil means no further page. Pages may
    /// overlap, so the store dedupes by planId.
    var nextCursor: String?
    var eligibility: DiscoveryEligibility? = nil
    /// The server rejected the supplied cursor (PT422) and this
    /// page is a restarted epoch (first page), not a continuation:
    /// the store must replace loaded cards, never append.
    var restartedEpoch: Bool = false
}

// MARK: - Application / Consent / Reservation projection

enum ApplicationStatus: FormationStateEnum, Equatable, Hashable {
    case applied, consenting, consentComplete, paymentPending, confirmed, cancelled
    /// Meeting window ended (.025 worker-materialized). Neither
    /// active nor ended/result-only: it projects like `confirmed`
    /// (terms + participants stay visible) so the completed
    /// Meeting detail and refund state remain reachable.
    case completed
    case reconsentRequired
    case declined, withdrawn, expired, invalidated, paymentFailed, ended
    case unknown(String)
    init(rawValue: String) {
        switch rawValue {
        case "applied": self = .applied
        case "consenting": self = .consenting
        case "consent_complete": self = .consentComplete
        case "payment_pending": self = .paymentPending
        case "confirmed": self = .confirmed
        case "cancelled": self = .cancelled
        case "completed": self = .completed
        case "reconsent_required": self = .reconsentRequired
        case "declined": self = .declined
        case "withdrawn": self = .withdrawn
        case "expired": self = .expired
        case "invalidated": self = .invalidated
        case "payment_failed": self = .paymentFailed
        case "ended": self = .ended
        default: self = .unknown(rawValue)
        }
    }
    var rawValue: String {
        switch self {
        case .applied: "applied"
        case .consenting: "consenting"
        case .consentComplete: "consent_complete"
        case .paymentPending: "payment_pending"
        case .confirmed: "confirmed"
        case .cancelled: "cancelled"
        case .completed: "completed"
        case .reconsentRequired: "reconsent_required"
        case .declined: "declined"
        case .withdrawn: "withdrawn"
        case .expired: "expired"
        case .invalidated: "invalidated"
        case .paymentFailed: "payment_failed"
        case .ended: "ended"
        case .unknown(let value): value
        }
    }
    var isEnded: Bool {
        switch self {
        case .declined, .withdrawn, .expired, .invalidated, .paymentFailed, .ended, .cancelled: true
        default: false
        }
    }
    /// Whether the Application detail offers entry to the
    /// Meeting detail (payment / confirmed / cancelled /
    /// completed refund state). paymentFailed/expired/ended
    /// may still carry payment history (a paid obligation
    /// awaiting refund), so the meeting/refund card stays
    /// reachable; the server projection gates what shows.
    /// Unknown states fail closed.
    var opensMeetingDetail: Bool {
        switch self {
        case .paymentPending, .confirmed, .cancelled, .completed,
             .paymentFailed, .expired, .ended: true
        default: false
        }
    }
    /// Unknown future states fail closed: no action is offered.
    var isActive: Bool {
        switch self {
        case .applied, .consenting, .consentComplete, .paymentPending,
             .reconsentRequired: true
        default: false
        }
    }
}

enum ApplicationDirection: String, Equatable, Sendable {
    case received, sent
}

/// My own consent state as projected by the server. Whether the
/// act of applying already recorded my consent is undecided policy
/// (P0D-03); the UI offers the consent action exactly when the
/// projection says `.pending`.
enum MyConsentState: FormationStateEnum, Equatable, Hashable {
    case pending, consented, declined, unknown(String)
    init(rawValue: String) {
        switch rawValue {
        case "pending": self = .pending
        case "consented": self = .consented
        case "declined": self = .declined
        default: self = .unknown(rawValue)
        }
    }
    var rawValue: String {
        switch self {
        case .pending: "pending"
        case .consented: "consented"
        case .declined: "declined"
        case .unknown(let value): value
        }
    }
}

/// One of MY team's consent rows. Opponent members' individual
/// consent/decline is never projected (PP-OD-07-S1); the opponent
/// side is only the aggregate below, so the type system keeps the
/// private rows unrepresentable.
struct TeamConsentMember: Identifiable, Equatable, Sendable {
    let id: UUID
    var nickname: String
    var isMe: Bool
    var state: MyConsentState
}

enum OpponentConsentProgress: FormationStateEnum, Equatable, Hashable {
    /// applied/consenting/consent-complete-waiting are deliberately
    /// indistinguishable to the other team.
    case inProgress, complete, ended, unknown(String)
    init(rawValue: String) {
        switch rawValue {
        case "in_progress": self = .inProgress
        case "complete": self = .complete
        case "ended": self = .ended
        default: self = .unknown(rawValue)
        }
    }
    var rawValue: String {
        switch self {
        case .inProgress: "in_progress"
        case .complete: "complete"
        case .ended: "ended"
        case .unknown(let value): value
        }
    }
}

/// The derived Meeting terms both teams consent to. Consent binds
/// to `digest`; a changed digest requires fresh consent from all.
struct TermsSnapshot: Equatable, Sendable {
    var startsAt: Date
    var endsAt: Date
    var regionLabel: String
    var activityTitles: [String]
    var depositAmountKRW: Int
    var digest: String
}

enum ReservationState: FormationStateEnum, Equatable, Hashable {
    case tentative, confirmed, released, unknown(String)
    init(rawValue: String) {
        switch rawValue {
        case "tentative": self = .tentative
        case "confirmed": self = .confirmed
        case "released": self = .released
        default: self = .unknown(rawValue)
        }
    }
    var rawValue: String {
        switch self {
        case .tentative: "tentative"
        case .confirmed: "confirmed"
        case .released: "released"
        case .unknown(let value): value
        }
    }
}

struct ReservationProjection: Equatable, Sendable {
    var state: ReservationState
    /// Server-issued expiry of the tentative hold (= payment
    /// deadline). Display only; the client clock never decides.
    var expiresAt: Date?
}

struct ApplicationSummary: Identifiable, Equatable, Sendable {
    let id: UUID
    var direction: ApplicationDirection
    var status: ApplicationStatus
    var opponentTeamName: String
    /// Nil only for the result-only ended projection (.022 P2-2):
    /// terminal/blocked applications carry `terms: null`, so no
    /// terms may be fabricated for display or consent.
    var snapshot: TermsSnapshot?
    var myConsentState: MyConsentState
    var consentDeadline: Date?
    var paymentDeadline: Date?
    var updatedAt: Date
}

struct ApplicationDetail: Identifiable, Equatable, Sendable {
    var summary: ApplicationSummary
    var myTeamConsents: [TeamConsentMember]
    var opponentProgress: OpponentConsentProgress
    var reservation: ReservationProjection?
    /// Opponent members by opaque slot (never accountId); photos
    /// vanish immediately when photo disclosure turns OFF.
    var opponentMembers: [DiscoveryMember] = []
    var myPlanId: UUID? = nil
    var opponentPlanId: UUID? = nil
    var id: UUID { summary.id }
}

/// Only slots from the current application projection can identify an opponent.
enum ApplicationOpponentSlot: String, CaseIterable, Sendable {
    case a, b
}

extension ApplicationDetail {
    var safetyOpponents: [ApplicationOpponentSlot: String] {
        let status = summary.status
        guard summary.snapshot != nil,
              status.isActive || status == .confirmed || status == .completed else { return [:] }
        var result: [ApplicationOpponentSlot: String] = [:]
        for member in opponentMembers {
            guard let raw = member.slot, let slot = ApplicationOpponentSlot(rawValue: raw) else { continue }
            guard result[slot] == nil else { return [:] }
            result[slot] = member.nickname
        }
        return result
    }
}

// MARK: - Service boundary

/// Every mutation takes the journal idempotency key from the store;
/// implementations must forward it unchanged so an unknown-outcome
/// retry replays the same intent.
protocol PlanService: Sendable {
    func teamPlans(teamId: UUID) async throws -> TeamPlanList
    /// Own-team Plan by identity (inbox destination resolution).
    func plan(id: UUID) async throws -> PlanSummary
    func createPlan(teamId: UUID, input: PlanInput,
                    idempotencyKey: UUID) async throws -> PlanSummary
    func updatePlan(planId: UUID, input: PlanInput, expectedVersion: Int,
                    idempotencyKey: UUID) async throws -> PlanSummary
    /// Records publish intent + my approval (`plan_publish`),
    /// bound to the exact version shown to the user. A stale
    /// `versionId` is a PT409 version conflict, never silently
    /// re-bound to the server's current version (AUD-S1-01/02).
    func publishPlan(planId: UUID, versionId: UUID,
                     idempotencyKey: UUID) async throws -> PlanSummary
    /// Records my approval of a teammate's publish request
    /// (`plan_approve`) for the exact version shown; publishes
    /// when both approved + intent.
    func approvePlan(planId: UUID, versionId: UUID,
                     idempotencyKey: UUID) async throws -> PlanSummary
    func pausePlan(planId: UUID, idempotencyKey: UUID) async throws -> PlanSummary
    func closePlan(planId: UUID, idempotencyKey: UUID) async throws -> PlanSummary

    func discovery(basisPlanId: UUID, filter: DiscoveryFilter,
                   cursor: String?) async throws -> DiscoveryPage

    func applications(teamId: UUID) async throws -> [ApplicationSummary]
    /// OD-S4-06: every application of mine, both directions,
    /// without a team scope (restricted-existing entry point).
    func myApplications() async throws -> [ApplicationSummary]
    func application(id: UUID) async throws -> ApplicationDetail
    func apply(basisPlanId: UUID, targetPlanId: UUID, termsDigest: String,
               idempotencyKey: UUID) async throws -> ApplicationDetail
    func consent(applicationId: UUID, digest: String,
                 idempotencyKey: UUID) async throws -> ApplicationDetail
    func decline(applicationId: UUID, idempotencyKey: UUID) async throws -> ApplicationDetail
    func withdraw(applicationId: UUID, idempotencyKey: UUID) async throws -> ApplicationDetail

    func blockOpponent(applicationId: UUID, slot: ApplicationOpponentSlot,
                       idempotencyKey: UUID) async throws -> BlockState
    func reportOpponent(applicationId: UUID, slot: ApplicationOpponentSlot,
                        reason: FormationReportReason, statement: String?,
                        idempotencyKey: UUID) async throws

    /// Photo bytes through the re-authorizing Edge path only.
    /// Exactly one relation: discovery (basis+opponent Plan) or
    /// application. Never a storage URL.
    func photoData(photoId: UUID, basisPlanId: UUID?,
                   opponentPlanId: UUID?,
                   applicationId: UUID?) async throws -> Data
}

extension PlanService {
    func blockOpponent(applicationId: UUID, slot: ApplicationOpponentSlot,
                       idempotencyKey: UUID) async throws -> BlockState {
        throw FormationFailure.unavailable
    }

    func reportOpponent(applicationId: UUID, slot: ApplicationOpponentSlot,
                        reason: FormationReportReason, statement: String?,
                        idempotencyKey: UUID) async throws {
        throw FormationFailure.unavailable
    }

    func photoData(photoId: UUID, basisPlanId: UUID?,
                   opponentPlanId: UUID?,
                   applicationId: UUID?) async throws -> Data {
        throw FormationFailure.generic
    }
}

/// Confirmed activity catalog (handoff 13 §2, server table .018;
/// no catalog RPC, fixed client-side).
enum PlanCatalog {
    static let activities: [ActivityOption] = [
        ActivityOption(id: "meal", label: "식사"),
        ActivityOption(id: "coffee", label: "카페"),
        ActivityOption(id: "drinks", label: "술자리"),
        ActivityOption(id: "culture", label: "문화생활"),
        ActivityOption(id: "walk", label: "산책"),
        ActivityOption(id: "running", label: "러닝"),
        ActivityOption(id: "picnic", label: "피크닉"),
        ActivityOption(id: "boardgame", label: "보드게임"),
        ActivityOption(id: "photo", label: "사진"),
        ActivityOption(id: "performance", label: "공연"),
        ActivityOption(id: "exercise", label: "운동"),
        ActivityOption(id: "exhibition", label: "전시"),
    ]
    static func title(for code: String) -> String {
        activities.first { $0.id == code }?.label ?? code
    }
    static let genderOptions: [GenderCompositionOption] = [
        GenderCompositionOption(composition: ["female", "male"], label: "여·남"),
        GenderCompositionOption(composition: ["female", "female"], label: "여·여"),
        GenderCompositionOption(composition: ["male", "male"], label: "남·남"),
    ]
    static func genderLabel(for compositions: [[String]]) -> String {
        if compositions.isEmpty { return "제한 없음" }
        return compositions.map { composition in
            genderOptions.first { $0.composition == composition.sorted() }?.label
                ?? composition.joined(separator: "·")
        }.joined(separator: ", ")
    }
}

/// Fail-closed implementation for contexts without a server
/// session. Never fabricates data; Release uses ServerPlanService
/// through the server composition root.
struct UnconnectedPlanService: PlanService {
    private func fail<T>() throws -> T { throw FormationFailure.generic }
    func teamPlans(teamId: UUID) async throws -> TeamPlanList { try fail() }
    func plan(id: UUID) async throws -> PlanSummary { try fail() }
    func createPlan(teamId: UUID, input: PlanInput,
                    idempotencyKey: UUID) async throws -> PlanSummary { try fail() }
    func updatePlan(planId: UUID, input: PlanInput, expectedVersion: Int,
                    idempotencyKey: UUID) async throws -> PlanSummary { try fail() }
    func publishPlan(planId: UUID, versionId: UUID,
                     idempotencyKey: UUID) async throws -> PlanSummary { try fail() }
    func approvePlan(planId: UUID, versionId: UUID,
                     idempotencyKey: UUID) async throws -> PlanSummary { try fail() }
    func pausePlan(planId: UUID, idempotencyKey: UUID) async throws -> PlanSummary { try fail() }
    func closePlan(planId: UUID, idempotencyKey: UUID) async throws -> PlanSummary { try fail() }
    func discovery(basisPlanId: UUID, filter: DiscoveryFilter,
                   cursor: String?) async throws -> DiscoveryPage { try fail() }
    func applications(teamId: UUID) async throws -> [ApplicationSummary] { try fail() }
    func myApplications() async throws -> [ApplicationSummary] { try fail() }
    func application(id: UUID) async throws -> ApplicationDetail { try fail() }
    func apply(basisPlanId: UUID, targetPlanId: UUID, termsDigest: String,
               idempotencyKey: UUID) async throws -> ApplicationDetail { try fail() }
    func consent(applicationId: UUID, digest: String,
                 idempotencyKey: UUID) async throws -> ApplicationDetail { try fail() }
    func decline(applicationId: UUID, idempotencyKey: UUID) async throws -> ApplicationDetail { try fail() }
    func withdraw(applicationId: UUID, idempotencyKey: UUID) async throws -> ApplicationDetail { try fail() }
}

enum PlanBuild {
    static func makeService() -> any PlanService {
        #if DEBUG || REEL_DEMO
        DemoPlanService()
        #else
        UnconnectedPlanService()
        #endif
    }
}
