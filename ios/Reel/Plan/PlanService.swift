import Foundation

// Sprint 1 S1-C/E client boundary: Plan, Discovery, Application,
// Consent and temporary Reservation.
//
// The physical API contract (RPC names, DTO schema, error codes) is
// owned by the backend work (S1-B/D) and is NOT finalized yet; only
// the logical contracts PP-C-01~08/11 exist. This file therefore
// defines client-side projections and a service protocol, never wire
// DTOs. Screens and the store depend only on this protocol: the
// explicit mock fixture (Debug/Demo builds only)
// drives development today, and the server adapter replaces it once
// the backend contract is confirmed, without screen changes.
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

    /// Client-side form completeness only (required fields present,
    /// end after start, start in the future). Catalog membership
    /// and length limits are server validation.
    var isSubmittable: Bool {
        !activityCodes.isEmpty && activityCodes.count <= 5
            && Self.isValidRegionCode(regionLabel)
            && endsAt > startsAt
            && startsAt > Date()
    }

    /// Region code shape (contract): Hangul district ending in
    /// 구/시/군, no metropolitan-wide names; the code itself is the
    /// display label. `anywhere` is mutually exclusive server-side
    /// and not offered in this editor yet.
    static func isValidRegionCode(_ value: String) -> Bool {
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        return trimmed.range(
            of: "^[가-힣]{1,12}[구시군]$",
            options: .regularExpression) != nil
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
                         regionLabel: regionLabel.trimmingCharacters(in: .whitespaces),
                         genderCompositions: compositions)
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
    var id: UUID { planId }
}

/// Client-chosen discovery narrowing. Hard filters (eligibility,
/// photo disclosure, block, shared member, mutual gender condition,
/// schedule conflict) are always server-enforced and are not part
/// of this filter.
/// Discovery narrowing. The confirmed contract adds a server
/// `p_filter {activityCodes[], regionCodes[]}` (hard narrowing,
/// cursor bound to the filter hash, epoch restart on change);
/// until the adapter lands the client narrows loaded cards.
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
}

// MARK: - Application / Consent / Reservation projection

enum ApplicationStatus: FormationStateEnum, Equatable, Hashable {
    case applied, consenting, consentComplete, paymentPending, confirmed
    case reconsentRequired
    case declined, withdrawn, expired, invalidated, paymentFailed
    case unknown(String)
    init(rawValue: String) {
        switch rawValue {
        case "applied": self = .applied
        case "consenting": self = .consenting
        case "consent_complete": self = .consentComplete
        case "payment_pending": self = .paymentPending
        case "confirmed": self = .confirmed
        case "reconsent_required": self = .reconsentRequired
        case "declined": self = .declined
        case "withdrawn": self = .withdrawn
        case "expired": self = .expired
        case "invalidated": self = .invalidated
        case "payment_failed": self = .paymentFailed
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
        case .reconsentRequired: "reconsent_required"
        case .declined: "declined"
        case .withdrawn: "withdrawn"
        case .expired: "expired"
        case .invalidated: "invalidated"
        case .paymentFailed: "payment_failed"
        case .unknown(let value): value
        }
    }
    var isEnded: Bool {
        switch self {
        case .declined, .withdrawn, .expired, .invalidated, .paymentFailed: true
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
    var snapshot: TermsSnapshot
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
    var id: UUID { summary.id }
}

// MARK: - Service boundary

/// Every mutation takes the journal idempotency key from the store;
/// implementations must forward it unchanged so an unknown-outcome
/// retry replays the same intent.
protocol PlanService: Sendable {
    func teamPlans(teamId: UUID) async throws -> TeamPlanList
    func createPlan(teamId: UUID, input: PlanInput,
                    idempotencyKey: UUID) async throws -> PlanSummary
    func updatePlan(planId: UUID, input: PlanInput, expectedVersion: Int,
                    idempotencyKey: UUID) async throws -> PlanSummary
    /// Records publish intent + my approval (`plan_publish`).
    func publishPlan(planId: UUID, idempotencyKey: UUID) async throws -> PlanSummary
    /// Records my approval of a teammate's publish request
    /// (`plan_approve`); publishes when both approved + intent.
    func approvePlan(planId: UUID, idempotencyKey: UUID) async throws -> PlanSummary
    func pausePlan(planId: UUID, idempotencyKey: UUID) async throws -> PlanSummary
    func closePlan(planId: UUID, idempotencyKey: UUID) async throws -> PlanSummary

    func discovery(basisPlanId: UUID, filter: DiscoveryFilter,
                   cursor: String?) async throws -> DiscoveryPage

    func applications(teamId: UUID) async throws -> [ApplicationSummary]
    func application(id: UUID) async throws -> ApplicationDetail
    func apply(basisPlanId: UUID, targetPlanId: UUID, termsDigest: String,
               idempotencyKey: UUID) async throws -> ApplicationDetail
    func consent(applicationId: UUID, digest: String,
                 idempotencyKey: UUID) async throws -> ApplicationDetail
    func decline(applicationId: UUID, idempotencyKey: UUID) async throws -> ApplicationDetail
    func withdraw(applicationId: UUID, idempotencyKey: UUID) async throws -> ApplicationDetail
}

/// Release fail-closed implementation until the backend contract is
/// confirmed and the server adapter lands. Never fabricates data.
struct UnconnectedPlanService: PlanService {
    private func fail<T>() throws -> T { throw FormationFailure.generic }
    func teamPlans(teamId: UUID) async throws -> TeamPlanList { try fail() }
    func createPlan(teamId: UUID, input: PlanInput,
                    idempotencyKey: UUID) async throws -> PlanSummary { try fail() }
    func updatePlan(planId: UUID, input: PlanInput, expectedVersion: Int,
                    idempotencyKey: UUID) async throws -> PlanSummary { try fail() }
    func publishPlan(planId: UUID, idempotencyKey: UUID) async throws -> PlanSummary { try fail() }
    func approvePlan(planId: UUID, idempotencyKey: UUID) async throws -> PlanSummary { try fail() }
    func pausePlan(planId: UUID, idempotencyKey: UUID) async throws -> PlanSummary { try fail() }
    func closePlan(planId: UUID, idempotencyKey: UUID) async throws -> PlanSummary { try fail() }
    func discovery(basisPlanId: UUID, filter: DiscoveryFilter,
                   cursor: String?) async throws -> DiscoveryPage { try fail() }
    func applications(teamId: UUID) async throws -> [ApplicationSummary] { try fail() }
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
