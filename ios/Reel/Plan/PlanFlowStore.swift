import Foundation
import Observation

// S1-C/E store: Plan list/editor state, Discovery pagination, and
// Application/Consent/Reservation projections.
//
// Same discipline as FormationFlowStore:
// - server projection is authoritative; no optimistic updates
// - every mutation goes through the shared journal runner with a
//   canonical payload, so unknown outcomes keep the original
//   idempotency key and only an explicit same-payload retry (or a
//   confirmed outcome) ends the intent
// - reads are guarded by the home session generation plus a
//   per-resource sequence, so a stale response (logout, account
//   switch, filter change, superseded refresh) never applies
// - partial failure keeps the last good projection visible with a
//   failure marker instead of fabricating empty data
// Relaunch recovery is a fresh server projection read; the journal
// re-seeds unknown-outcome marks in the runner.

@MainActor
@Observable
final class PlanFlowStore {
    struct Section<Value: Sendable>: Sendable {
        var value: Value?
        var failure: FormationFailure?
        var isLoading = false
        var hasLoaded: Bool { value != nil }
    }

    struct DiscoveryState: Sendable {
        var basisPlanId: UUID?
        var filter = DiscoveryFilter.none
        var cards: [DiscoveryCard] = []
        var nextCursor: String?
        var failure: FormationFailure?
        var isLoading = false
        var hasLoaded = false
        var eligibility: DiscoveryEligibility?
        var hasMore: Bool { nextCursor != nil }
    }

    /// Journal slots use the contract action names (handoff 13 §1)
    /// plus the target identity the intent is bound to.
    enum Slot {
        static func createPlan(_ teamId: UUID) -> String { "plan_create:\(teamId.uuidString)" }
        static func updatePlan(_ plan: PlanSummary) -> String {
            "plan_update:\(plan.id.uuidString):\(plan.version)"
        }
        /// Publish/approve bind to the displayed version identity
        /// (consent-digest pattern): approving a newer version is
        /// a new intent, and an unfinished old-version intent can
        /// never be silently re-bound to the current version.
        static func publishPlan(_ plan: PlanSummary) -> String {
            "plan_publish:\(plan.id.uuidString):\(plan.versionId?.uuidString ?? "none")"
        }
        static func approvePlan(_ plan: PlanSummary) -> String {
            "plan_approve:\(plan.id.uuidString):\(plan.versionId?.uuidString ?? "none")"
        }
        static func pausePlan(_ planId: UUID) -> String { "plan_pause:\(planId.uuidString)" }
        static func closePlan(_ planId: UUID) -> String { "plan_close:\(planId.uuidString)" }
        static func apply(basisPlanId: UUID, targetPlanId: UUID) -> String {
            "application_create:\(basisPlanId.uuidString):\(targetPlanId.uuidString)"
        }
        /// Consent binds to the terms digest; a changed digest is a
        /// new intent, so an unfinished old-digest consent can never
        /// block consenting to the new terms.
        static func consent(_ detail: ApplicationDetail) -> String {
            "application_consent_decide:\(detail.id.uuidString):\(detail.summary.snapshot?.digest ?? "none")"
        }
        static func decline(_ applicationId: UUID) -> String {
            "application_consent_decide:\(applicationId.uuidString):decline"
        }
        static func blockOpponent(_ id: UUID, _ slot: ApplicationOpponentSlot) -> String {
            "application_safety_block:\(id.uuidString):\(slot.rawValue)"
        }
        static func reportOpponent(_ id: UUID, _ slot: ApplicationOpponentSlot) -> String {
            "application_safety_report:\(id.uuidString):\(slot.rawValue)"
        }
        static func withdraw(_ applicationId: UUID) -> String {
            "application_withdraw:\(applicationId.uuidString)"
        }
    }

    private let runner: FormationMutationRunner
    private let defaults: UserDefaults
    private let service: any PlanService
    private let generation: @MainActor () -> UUID
    /// Session-level read failure promotion (Sprint 3.5).
    var onSessionFailure: (@MainActor (FormationFailure) -> Void)?
    var onApplicationBlock: (@MainActor () -> Void)?

    private(set) var planLists: [UUID: Section<TeamPlanList>] = [:]
    private(set) var applicationLists: [UUID: Section<[ApplicationSummary]>] = [:]
    /// OD-S4-06 restricted-existing fallback list (no team scope).
    private(set) var myApplications = Section<[ApplicationSummary]>()
    private(set) var applicationDetails: [UUID: ApplicationDetail] = [:]
    private(set) var applicationDetailFailures: [UUID: FormationFailure] = [:]
    private(set) var discovery = DiscoveryState()

    /// The relation a photo authorization was issued for
    /// (AUD2-01): discovery (basis + opponent Plan) or one
    /// Application. Bytes authorized under one relation are
    /// never reused for another, even for the same photoId;
    /// each relation re-authorizes through the Edge.
    enum PhotoScope: Hashable, Sendable {
        case discovery(basisPlanId: UUID, opponentPlanId: UUID)
        case application(UUID)
    }

    struct PhotoCacheKey: Hashable, Sendable {
        let scope: PhotoScope
        let photoId: UUID
    }

    /// Photo bytes by (relation scope, photoId), issued through
    /// the re-authorizing Edge; purged with the session, never
    /// persisted. Read through `cachedPhoto(...)` so a view can
    /// only render bytes its own relation authorized.
    private(set) var photoData: [PhotoCacheKey: Data] = [:]

    private var busySlots: [String: Int] = [:]
    private var unknownSlots: Set<String> = []
    private var planSequences: [UUID: Int] = [:]
    private var applicationSequences: [UUID: Int] = [:]
    private var detailSequences: [UUID: Int] = [:]
    private var discoverySequence = 0
    private var myApplicationsSequence = 0
    /// Owning team per Application, learned from list reads and
    /// `apply`, so a list refresh can tell "this team's
    /// Application disappeared" from another team's detail.
    private var applicationTeamIds: [UUID: UUID] = [:]
    /// Last reconciled photo references per scope; a change
    /// bumps that scope's generation so a photo load dispatched
    /// before a withdrawal (or before a re-disclosure) can
    /// never re-cache bytes afterwards (AUD2-01).
    private var referencedPhotosByScope: [PhotoScope: Set<UUID>] = [:]
    private var photoScopeGenerations: [PhotoScope: Int] = [:]
    /// 받아 둔 사진을 한꺼번에 버린 횟수(차단, 로그아웃, 계정 전환). 화면이 붙잡고 있던 상대 정보도 이때 놓는다.
    private(set) var photoCacheEpoch = 0

    init(runner: FormationMutationRunner, defaults: UserDefaults,
         service: any PlanService,
         generation: @escaping @MainActor () -> UUID) {
        self.runner = runner
        self.defaults = defaults
        self.service = service
        self.generation = generation
        syncUnknownSlots()
    }

    func isBusy(_ slot: String) -> Bool { (busySlots[slot] ?? 0) > 0 }
    func hasUnknownOutcome(_ slot: String) -> Bool { unknownSlots.contains(slot) }

    func purge() {
        planLists = [:]
        applicationLists = [:]
        myApplications = Section()
        myApplicationsSequence += 1
        applicationDetails = [:]
        applicationDetailFailures = [:]
        discovery = DiscoveryState()
        photoData = [:]
        applicationTeamIds = [:]
        referencedPhotosByScope = [:]
        photoScopeGenerations = [:]
        photoCacheEpoch += 1
        discoverySequence += 1
        // In-flight reads dispatched before the purge (logout /
        // account switch) must not repopulate purged sections,
        // mirroring MeetingFlowStore.purge; the home generation
        // bump is the other half of the guard.
        planSequences = planSequences.mapValues { $0 + 1 }
        applicationSequences = applicationSequences.mapValues { $0 + 1 }
        detailSequences = detailSequences.mapValues { $0 + 1 }
        syncUnknownSlots()
    }

    /// Bytes this relation authorized, if still cached. There
    /// is deliberately no photoId-only lookup (AUD2-01).
    func cachedPhoto(photoId: UUID, applicationId: UUID) -> Data? {
        photoData[PhotoCacheKey(scope: .application(applicationId),
                                photoId: photoId)]
    }

    func cachedPhoto(photoId: UUID, basisPlanId: UUID,
                     opponentPlanId: UUID) -> Data? {
        photoData[PhotoCacheKey(
            scope: .discovery(basisPlanId: basisPlanId,
                              opponentPlanId: opponentPlanId),
            photoId: photoId)]
    }

    private func syncUnknownSlots() {
        unknownSlots = runner.mutations.unknownOutcomeSlots
    }

    private func noteFailure(_ failure: FormationFailure) {
        if failure.isSessionFailure { onSessionFailure?(failure) }
    }

    // MARK: Canonical mutation payloads

    private struct PlanPayload: Encodable {
        let teamId: String?
        let planId: String?
        let activities: [String]
        let startsAt: Int
        let endsAt: Int
        let region: String
        /// Omit false to preserve pending district-only journal payloads.
        let anywhere: Bool?
        let genderCompositions: [[String]]
        let expectedVersion: Int?
        /// `input` must already be normalized: the payload is the
        /// canonical form of exactly what the service receives.
        init(teamId: UUID?, planId: UUID?, input: PlanInput, expectedVersion: Int?) {
            self.teamId = teamId?.uuidString
            self.planId = planId?.uuidString
            activities = input.activityCodes
            startsAt = Int(input.startsAt.timeIntervalSince1970)
            endsAt = Int(input.endsAt.timeIntervalSince1970)
            region = input.regionLabel
            anywhere = input.anywhere ? true : nil
            genderCompositions = input.genderCompositions
            self.expectedVersion = expectedVersion
        }
    }

    private struct IdPayload: Encodable {
        let id: String
        let basisPlanId: String?
        let digest: String?
        /// Displayed Plan version for publish/approve; nil (and
        /// therefore absent from the canonical payload) elsewhere.
        var versionId: String? = nil
    }

    private func run<Value: Sendable>(
        slot: String,
        payload: some Encodable,
        operation: @escaping @Sendable (any PlanService, UUID) async throws -> Value
    ) async throws -> Value {
        // Identify a payload mismatch locally before dispatch so the
        // UI can keep fields editable for identical re-entry instead
        // of treating it as a dispatched unknown outcome.
        let journal = MutationJournal(defaults: defaults, account: runner.accountId)
        if journal.pendingSlots().contains(slot),
           (try? journal.matches(slot, payload)) != true {
            throw FormationFlowError.payloadMismatch
        }
        busySlots[slot, default: 0] += 1
        defer {
            busySlots[slot, default: 1] -= 1
            if busySlots[slot] == 0 { busySlots[slot] = nil }
            syncUnknownSlots()
        }
        let epoch = generation()
        let service = self.service
        do {
            return try await runner.performMutation(
                slot: slot, payload: payload,
                isEpochCurrent: { [generation = self.generation] in
                    generation() == epoch }
            ) { key in
                try await operation(service, key)
            }
        } catch {
            // Session failure on a mutation routes home like
            // one on a read (current epoch only).
            let failure = FormationFailure(error)
            if generation() == epoch, failure.isSessionFailure {
                onSessionFailure?(failure)
            }
            throw error
        }
    }

    // MARK: Plan reads

    func planList(teamId: UUID) -> Section<TeamPlanList> {
        planLists[teamId] ?? Section()
    }

    /// Returns true only when a fresh projection was applied.
    /// Journal reconciliation may use the projection as proof
    /// only then; a failed refresh leaves a stale projection
    /// that proves nothing (independent review P1-2).
    @discardableResult
    func refreshPlans(teamId: UUID) async -> Bool {
        let epoch = generation()
        let sequence = (planSequences[teamId] ?? 0) + 1
        planSequences[teamId] = sequence
        var section = planLists[teamId] ?? Section()
        section.isLoading = true
        planLists[teamId] = section
        do {
            let list = try await service.teamPlans(teamId: teamId)
            guard generation() == epoch, planSequences[teamId] == sequence else { return false }
            planLists[teamId] = Section(value: list, failure: nil, isLoading: false)
            return true
        } catch {
            guard generation() == epoch, planSequences[teamId] == sequence else { return false }
            let failure = FormationFailure(error)
            var failed = planLists[teamId] ?? Section()
            if failure.isDefinitiveDenial { failed.value = nil }
            failed.failure = failure
            failed.isLoading = false
            planLists[teamId] = failed
            noteFailure(failure)
            return false
        }
    }

    // MARK: Plan mutations

    @discardableResult
    func createPlan(teamId: UUID, input: PlanInput) async throws -> PlanSummary {
        let input = input.normalized()
        let created = try await run(
            slot: Slot.createPlan(teamId),
            payload: PlanPayload(teamId: teamId, planId: nil, input: input,
                                 expectedVersion: nil)
        ) { service, key in
            try await service.createPlan(teamId: teamId, input: input, idempotencyKey: key)
        }
        await refreshPlans(teamId: teamId)
        return created
    }

    @discardableResult
    func updatePlan(_ plan: PlanSummary, input: PlanInput) async throws -> PlanSummary {
        let input = input.normalized()
        let updated = try await run(
            slot: Slot.updatePlan(plan),
            payload: PlanPayload(teamId: nil, planId: plan.id, input: input,
                                 expectedVersion: plan.version)
        ) { service, key in
            try await service.updatePlan(planId: plan.id, input: input,
                                         expectedVersion: plan.version,
                                         idempotencyKey: key)
        }
        await refreshPlans(teamId: plan.teamId)
        await refreshApplications(teamId: plan.teamId)
        return updated
    }

    @discardableResult
    func publishPlan(_ plan: PlanSummary) async throws -> PlanSummary {
        try await publishOrApprove(plan, isApprove: false)
    }

    @discardableResult
    func approvePlan(_ plan: PlanSummary) async throws -> PlanSummary {
        try await publishOrApprove(plan, isApprove: true)
    }

    /// Publish/approve with old-version deadlock
    /// reconciliation (Sprint 3.5, review P1-1/P1-2).
    /// Server contract (.018 plan_publish/plan_approve):
    /// receipt lookup precedes the version check, and a
    /// stale displayed version is rejected INVALID_STATE
    /// (not VERSION_CONFLICT). An unfinished intent for a
    /// superseded version (or a legacy version-less intent)
    /// must not block approving the version now displayed
    /// forever, and must never be silently re-bound:
    /// - same-version retry rejected INVALID_STATE /
    ///   VERSION_CONFLICT: only a successful fresh refresh
    ///   proving the current version moved past the intent
    ///   version finishes the journal (the rejection after
    ///   receipt lookup proves the original did not commit
    ///   for that version); the user then re-checks the
    ///   shown new conditions and taps explicitly. Any
    ///   other INVALID_STATE (same version: already
    ///   published, ended, expired window) retains the
    ///   unfinished intent fail-closed;
    /// - a fresh tap on the displayed version while another
    ///   version's intent is unfinished: refresh first and
    ///   require success; intents whose version the fresh
    ///   projection proves superseded (or legacy unbound
    ///   intents, which cannot be replayed) finish, then
    ///   only the displayed version dispatches. If the
    ///   projection moved past what the user saw, surface
    ///   VERSION_CONFLICT — never approve unseen terms;
    /// - a failed refresh proves nothing: the stale
    ///   projection is never reconciliation evidence and
    ///   every unfinished intent is preserved.
    private func publishOrApprove(
        _ plan: PlanSummary, isApprove: Bool
    ) async throws -> PlanSummary {
        let slot = isApprove ? Slot.approvePlan(plan)
            : Slot.publishPlan(plan)
        let pending = unknownPublishIntent(planId: plan.id)
        if let pending, pending.slot != slot {
            guard await refreshPlans(teamId: plan.teamId),
                  let current = planList(teamId: plan.teamId).value?
                    .plans.first(where: { $0.id == plan.id })
            else { throw FormationFlowError.payloadMismatch }
            // Finish every unfinished intent the fresh
            // projection proves superseded/inapplicable, in
            // deterministic slot order (multiple pending
            // intents must not reconcile nondeterministically).
            for intent in unknownPublishIntents(planId: plan.id)
            where intent.slot != slot
                && (intent.versionId == nil
                    || intent.versionId != current.versionId) {
                runner.reconcileIntent(slot: intent.slot)
            }
            syncUnknownSlots()
            // A remaining other-action intent for the current
            // version still blocks a new-key dispatch.
            if let remaining = unknownPublishIntent(planId: plan.id),
               remaining.slot != slot {
                throw FormationFlowError.payloadMismatch
            }
            guard current.versionId == plan.versionId,
                  plan.versionId != nil else {
                throw FormationFailure.versionConflict
            }
        } else if let pending, pending.versionId == nil {
            // Legacy intent replayed through its own slot: no
            // version to dispatch. Only a successful fresh
            // refresh confirming the Plan finishes it; then
            // the user re-checks the current version and the
            // next explicit tap is a fresh intent.
            guard await refreshPlans(teamId: plan.teamId),
                  planList(teamId: plan.teamId).value?
                    .plans.contains(where: { $0.id == plan.id })
                    == true
            else { throw FormationFlowError.payloadMismatch }
            for intent in unknownPublishIntents(planId: plan.id)
            where intent.versionId == nil {
                runner.reconcileIntent(slot: intent.slot)
            }
            syncUnknownSlots()
            throw FormationFailure.versionConflict
        }
        let versionId = try displayedVersionId(plan, slot: slot)
        let wasUnfinished = pending?.slot == slot
        do {
            return try await planTransition(
                plan, slot: slot,
                payload: IdPayload(
                    id: plan.id.uuidString, basisPlanId: nil,
                    digest: nil, versionId: versionId.uuidString)
            ) { service, key in
                if isApprove {
                    return try await service.approvePlan(
                        planId: plan.id, versionId: versionId,
                        idempotencyKey: key)
                }
                return try await service.publishPlan(
                    planId: plan.id, versionId: versionId,
                    idempotencyKey: key)
            }
        } catch let failure as FormationFailure
            where failure == .versionConflict
                || failure == .invalidState {
            // Stale-version proof requires a successful fresh
            // projection whose version differs from the
            // dispatched one. Without it, an unfinished
            // intent is retained and the original failure
            // surfaces unchanged.
            guard await refreshPlans(teamId: plan.teamId),
                  let current = planList(teamId: plan.teamId)
                    .value?.plans.first(where: { $0.id == plan.id }),
                  current.versionId != versionId
            else { throw failure }
            if wasUnfinished {
                runner.reconcileIntent(slot: slot)
                syncUnknownSlots()
            }
            // Conditions changed after display: ask the user
            // to re-check the shown new version explicitly.
            throw FormationFailure.versionConflict
        }
    }

    /// The version the user saw, or fail closed: a projection
    /// without a version identity, or a different unfinished
    /// publish/approve intent for this Plan that reconciliation
    /// could not prove superseded, must never dispatch an
    /// approval of whatever version is current now.
    private func displayedVersionId(_ plan: PlanSummary, slot: String) throws -> UUID {
        // An unfinished intent for another slot — including a
        // legacy version-less slot (AUD2-05) — refuses dispatch
        // before anything else, so it is never re-bound to the
        // displayed version under a new key.
        if let pending = unknownPublishIntent(planId: plan.id),
           pending.slot != slot {
            throw FormationFlowError.payloadMismatch
        }
        guard let versionId = plan.versionId else {
            throw FormationFailure.versionConflict
        }
        return versionId
    }

    /// An unfinished publish/approve intent for this Plan, fixed
    /// by its journal slot (action + displayed version), not by
    /// the current projection: `publishRequested` or the version
    /// may have moved since dispatch (or since relaunch).
    /// `versionId` is nil for a legacy intent journaled before
    /// slots carried the version identity (AUD2-05): such an
    /// intent is still unfinished, so it blocks any new-key
    /// publish/approve for this Plan (`displayedVersionId`)
    /// instead of being silently discarded and re-executed. It
    /// can only end by receipt replay/reconciliation of the
    /// original intent, never by re-binding it to the version
    /// displayed now, which the user may never have approved.
    /// All unfinished publish/approve intents for this Plan
    /// in deterministic slot order; Set iteration order must
    /// never decide which intent the UI binds to.
    func unknownPublishIntents(planId: UUID)
        -> [(slot: String, isApprove: Bool, versionId: UUID?)] {
        unknownSlots.sorted().compactMap { slot in
            Self.parsePublishIntentSlot(slot, planId: planId).map {
                (slot: slot, isApprove: $0.isApprove,
                 versionId: $0.versionId)
            }
        }
    }

    func unknownPublishIntent(planId: UUID)
        -> (slot: String, isApprove: Bool, versionId: UUID?)? {
        unknownPublishIntents(planId: planId).first
    }

    /// Parses a publish/approve journal slot for `planId`:
    /// current `plan_publish:<planId>:<versionId>`, plus the
    /// legacy `plan_publish:<planId>` and unbound
    /// `plan_publish:<planId>:none` forms (AUD2-05). A slot for
    /// another Plan or action, or with a malformed version, is
    /// not this Plan's intent.
    static func parsePublishIntentSlot(_ slot: String, planId: UUID)
        -> (isApprove: Bool, versionId: UUID?)? {
        for (prefix, isApprove) in [("plan_publish:", false),
                                    ("plan_approve:", true)] {
            guard slot.hasPrefix(prefix) else { continue }
            let parts = slot.dropFirst(prefix.count)
                .split(separator: ":", maxSplits: 1)
            guard let first = parts.first,
                  UUID(uuidString: String(first)) == planId
            else { return nil }
            guard parts.count == 2, parts[1] != "none" else {
                return (isApprove, nil)
            }
            guard let versionId = UUID(uuidString: String(parts[1]))
            else { return nil }
            return (isApprove, versionId)
        }
        return nil
    }

    @discardableResult
    func pausePlan(_ plan: PlanSummary) async throws -> PlanSummary {
        try await planTransition(plan, slot: Slot.pausePlan(plan.id)) { service, key in
            try await service.pausePlan(planId: plan.id, idempotencyKey: key)
        }
    }

    @discardableResult
    func closePlan(_ plan: PlanSummary) async throws -> PlanSummary {
        try await planTransition(plan, slot: Slot.closePlan(plan.id)) { service, key in
            try await service.closePlan(planId: plan.id, idempotencyKey: key)
        }
    }

    private func planTransition(
        _ plan: PlanSummary, slot: String,
        payload: IdPayload? = nil,
        operation: @escaping @Sendable (any PlanService, UUID) async throws -> PlanSummary
    ) async throws -> PlanSummary {
        let result = try await run(
            slot: slot,
            payload: payload ?? IdPayload(id: plan.id.uuidString,
                                          basisPlanId: nil, digest: nil),
            operation: operation)
        await refreshPlans(teamId: plan.teamId)
        return result
    }

    // MARK: Discovery

    /// Starts (or restarts) discovery for a basis Plan. A filter or
    /// basis change resets pagination; the sequence guard drops any
    /// page that lands after a newer query started.
    func loadDiscovery(basisPlanId: UUID, filter: DiscoveryFilter) async {
        let epoch = generation()
        discoverySequence += 1
        let sequence = discoverySequence
        discovery = DiscoveryState(basisPlanId: basisPlanId, filter: filter,
                                   cards: [], nextCursor: nil, failure: nil,
                                   isLoading: true, hasLoaded: false)
        do {
            let page = try await service.discovery(basisPlanId: basisPlanId,
                                                   filter: filter, cursor: nil)
            guard generation() == epoch, discoverySequence == sequence else { return }
            discovery.cards = page.eligibility?.eligible == false ? [] : page.cards
            discovery.nextCursor = page.eligibility?.eligible == false ? nil : page.nextCursor
            discovery.eligibility = page.eligibility
            discovery.isLoading = false
            discovery.hasLoaded = true
            reconcilePhotoCache()
        } catch {
            guard generation() == epoch, discoverySequence == sequence else { return }
            discovery.failure = FormationFailure(error)
            discovery.isLoading = false
            discovery.hasLoaded = true
            noteFailure(FormationFailure(error))
            // The reset already dropped the cards, so their
            // photos lose their authorizing relation here too;
            // keeping the bytes would let a later card revive
            // them without re-authorization (AUD2-01).
            reconcilePhotoCache()
        }
    }

    func loadMoreDiscovery() async {
        guard let basisPlanId = discovery.basisPlanId,
              let cursor = discovery.nextCursor, !discovery.isLoading else { return }
        let epoch = generation()
        let sequence = discoverySequence
        let filter = discovery.filter
        discovery.isLoading = true
        do {
            let page = try await service.discovery(basisPlanId: basisPlanId,
                                                   filter: filter, cursor: cursor)
            // Append only onto the exact query that asked for it.
            guard generation() == epoch, discoverySequence == sequence,
                  discovery.nextCursor == cursor else { return }
            if page.eligibility?.eligible == false {
                discovery.cards = []
                discovery.nextCursor = nil
            } else if page.restartedEpoch {
                // The cursor was rejected (PT422) and this is a
                // fresh first page: replace the stale epoch, never
                // append onto it. If the restarted epoch hands back
                // the very cursor that just failed, pagination
                // would loop restart->same cursor forever, so it
                // stops here instead.
                discovery.cards = page.cards
                discovery.nextCursor = page.nextCursor == cursor
                    ? nil : page.nextCursor
            } else {
                let known = Set(discovery.cards.map(\.planId))
                discovery.cards += page.cards.filter { !known.contains($0.planId) }
                discovery.nextCursor = page.nextCursor
            }
            discovery.eligibility = page.eligibility ?? discovery.eligibility
            discovery.failure = nil
            discovery.isLoading = false
            reconcilePhotoCache()
        } catch {
            guard generation() == epoch, discoverySequence == sequence else { return }
            let failure = FormationFailure(error)
            if failure.isDefinitiveDenial {
                discovery.cards = []
                discovery.nextCursor = nil
                discovery.eligibility = nil
                reconcilePhotoCache()
            }
            // Transient failure keeps already-loaded cards;
            // the footer offers a retry.
            discovery.failure = failure
            discovery.isLoading = false
            noteFailure(failure)
        }
    }

    /// Foreground/entry re-read of the first discovery page
    /// without dropping the visible cards first (unlike
    /// `loadDiscovery`, which resets for a filter/basis
    /// change): transient failure keeps the last projection
    /// with a failure marker; definitive denial clears it.
    /// Coalesced while a discovery load is already running so
    /// list + profile sheet foreground triggers cannot storm.
    func refreshDiscovery() async {
        guard let basisPlanId = discovery.basisPlanId,
              !discovery.isLoading else { return }
        let epoch = generation()
        discoverySequence += 1
        let sequence = discoverySequence
        let filter = discovery.filter
        discovery.isLoading = true
        do {
            let page = try await service.discovery(
                basisPlanId: basisPlanId, filter: filter, cursor: nil)
            guard generation() == epoch,
                  discoverySequence == sequence else { return }
            // Merge the refreshed first page with cards
            // accumulated from later pages (review P1-6):
            // replacing with page 1 alone made an open
            // page-2 profile falsely "gone" and blocked its
            // application. The pagination cursor of the
            // accumulated epoch is kept while extras remain;
            // loadMore's restarted-epoch handling covers a
            // cursor the server no longer accepts.
            let refreshedIds = Set(page.cards.map(\.planId))
            let extras = discovery.cards.filter {
                page.eligibility?.eligible != false && !refreshedIds.contains($0.planId)
            }
            discovery.cards = page.eligibility?.eligible == false ? [] : page.cards + extras
            discovery.nextCursor = page.eligibility?.eligible == false ? nil
                : (extras.isEmpty ? page.nextCursor : discovery.nextCursor)
            discovery.eligibility = page.eligibility
            discovery.failure = nil
            discovery.isLoading = false
            discovery.hasLoaded = true
            reconcilePhotoCache()
        } catch {
            guard generation() == epoch,
                  discoverySequence == sequence else { return }
            let failure = FormationFailure(error)
            if failure.isDefinitiveDenial {
                discovery.cards = []
                discovery.nextCursor = nil
                discovery.eligibility = nil
                reconcilePhotoCache()
            }
            discovery.failure = failure
            discovery.isLoading = false
            discovery.hasLoaded = true
            noteFailure(failure)
        }
    }

    /// Loads photo bytes through the re-authorizing Edge path,
    /// for exactly one relation (AUD2-01). The relation's
    /// current projection must reference the photo, at dispatch
    /// and again when the response lands, under the same scope
    /// generation: a refresh that dropped the relation (block,
    /// disclosure OFF, termination, epoch restart) must not be
    /// undone by a late-arriving load, and a withdrawal followed
    /// by re-disclosure still requires a fresh authorization
    /// instead of reviving the pre-withdrawal response. Failure
    /// leaves the placeholder and evicts only this relation's
    /// bytes; another relation's independent authorization for
    /// the same photoId is unaffected.
    /// `revalidate` evicts cached bytes first (placeholder
    /// until the Edge re-authorizes, answer-media precedent)
    /// instead of serving a cache hit whose relation may
    /// have been revoked since it was cached. Entry and
    /// foreground surfaces pass true; list rows keep the
    /// cache-hit path.
    func loadPhoto(photoId: UUID, basisPlanId: UUID? = nil,
                   opponentPlanId: UUID? = nil,
                   applicationId: UUID? = nil,
                   revalidate: Bool = false) async {
        let scope: PhotoScope
        if let applicationId, basisPlanId == nil, opponentPlanId == nil {
            scope = .application(applicationId)
        } else if applicationId == nil, let basisPlanId, let opponentPlanId {
            scope = .discovery(basisPlanId: basisPlanId,
                               opponentPlanId: opponentPlanId)
        } else {
            return
        }
        let key = PhotoCacheKey(scope: scope, photoId: photoId)
        guard revalidate || photoData[key] == nil,
              currentReferencedPhotosByScope[scope]?.contains(photoId) == true
        else { return }
        if revalidate { photoData[key] = nil }
        let epoch = generation()
        let cacheEpoch = photoCacheEpoch
        let scopeGeneration = photoScopeGenerations[scope] ?? 0
        func isCurrent() -> Bool {
            generation() == epoch && photoCacheEpoch == cacheEpoch
                && (photoScopeGenerations[scope] ?? 0) == scopeGeneration
                && currentReferencedPhotosByScope[scope]?
                    .contains(photoId) == true
        }
        do {
            let data = try await service.photoData(
                photoId: photoId, basisPlanId: basisPlanId,
                opponentPlanId: opponentPlanId,
                applicationId: applicationId)
            guard isCurrent() else { return }
            photoData[key] = data
        } catch {
            guard isCurrent() else { return }
            photoData[key] = nil
        }
    }

    /// Photo identities referenced by current projections, per
    /// authorizing relation (discovery cards + application
    /// opponent members). An ended or result-only Application
    /// references nothing, whatever a stale cached detail still
    /// carries; unknown future statuses fail closed.
    private var currentReferencedPhotosByScope: [PhotoScope: Set<UUID>] {
        var referenced: [PhotoScope: Set<UUID>] = [:]
        if let basisPlanId = discovery.basisPlanId {
            for card in discovery.cards {
                let scope = PhotoScope.discovery(
                    basisPlanId: basisPlanId, opponentPlanId: card.planId)
                for member in card.members {
                    referenced[scope, default: []]
                        .formUnion(member.photos.map(\.id))
                }
            }
        }
        for detail in applicationDetails.values
        where !detail.summary.status.isEnded
            && detail.summary.snapshot != nil {
            if case .unknown = detail.summary.status { continue }
            let scope = PhotoScope.application(detail.id)
            for member in detail.opponentMembers {
                referenced[scope, default: []]
                    .formUnion(member.photos.map(\.id))
            }
        }
        return referenced
    }

    /// Drops cached bytes no current projection references
    /// under their own relation, so a withdrawn/blocked/ended
    /// relation's photos do not linger after a refresh
    /// (Decision 9), and bumps the generation of every scope
    /// whose reference set changed so in-flight loads from
    /// before the change cannot re-cache. Called after every
    /// projection replacement or invalidation.
    private func reconcilePhotoCache() {
        let current = currentReferencedPhotosByScope
        for scope in Set(current.keys).union(referencedPhotosByScope.keys)
        where current[scope] != referencedPhotosByScope[scope] {
            photoScopeGenerations[scope, default: 0] += 1
        }
        referencedPhotosByScope = current
        photoData = photoData.filter {
            current[$0.key.scope]?.contains($0.key.photoId) == true
        }
    }

    /// Block confirmed (Sprint 3.5): every cached relation
    /// photo byte is revoked locally at once, and in-flight
    /// loads from before the block cannot re-cache. Views
    /// re-authorize on next entry/foreground refresh.
    func evictAllPhotos() {
        photoData = [:]
        photoCacheEpoch += 1
        for scope in Array(photoScopeGenerations.keys) {
            photoScopeGenerations[scope, default: 0] += 1
        }
    }

    /// Re-authorizes every photo the current Application
    /// projection references (entry/foreground).
    func revalidatePhotos(applicationId: UUID) async {
        let scope = PhotoScope.application(applicationId)
        for photoId in currentReferencedPhotosByScope[scope] ?? [] {
            await loadPhoto(photoId: photoId,
                            applicationId: applicationId,
                            revalidate: true)
        }
    }

    /// Re-authorizes every photo the current discovery
    /// projection references (entry/foreground).
    func revalidateDiscoveryPhotos() async {
        guard let basisPlanId = discovery.basisPlanId else { return }
        for card in discovery.cards {
            for member in card.members {
                for photo in member.photos {
                    await loadPhoto(photoId: photo.id,
                                    basisPlanId: basisPlanId,
                                    opponentPlanId: card.planId,
                                    revalidate: true)
                }
            }
        }
    }

    /// An ended/result-only detail carries no opponent members
    /// (server .022 projection), whatever the source returned:
    /// the store never keeps rendering a terminated relation's
    /// opponent profile from cache (AUD2-01).
    private func normalizedDetail(_ detail: ApplicationDetail)
        -> ApplicationDetail {
        guard detail.summary.status.isEnded
                || detail.summary.snapshot == nil else { return detail }
        var normalized = detail
        normalized.opponentMembers = []
        return normalized
    }

    /// Inbox destination resolution: Plan identity -> owning team.
    func resolvePlan(id: UUID) async throws -> PlanSummary {
        let epoch = generation()
        do {
            return try await service.plan(id: id)
        } catch {
            let failure = FormationFailure(error)
            if generation() == epoch, failure.isSessionFailure {
                onSessionFailure?(failure)
            }
            throw failure
        }
    }

    // MARK: Application reads

    func applicationList(teamId: UUID) -> Section<[ApplicationSummary]> {
        applicationLists[teamId] ?? Section()
    }

    func refreshApplications(teamId: UUID) async {
        let epoch = generation()
        let sequence = (applicationSequences[teamId] ?? 0) + 1
        applicationSequences[teamId] = sequence
        var section = applicationLists[teamId] ?? Section()
        section.isLoading = true
        applicationLists[teamId] = section
        do {
            let list = try await service.applications(teamId: teamId)
            guard generation() == epoch,
                  applicationSequences[teamId] == sequence else { return }
            applicationLists[teamId] = Section(value: list, failure: nil, isLoading: false)
            invalidateDetails(fromList: list, teamId: teamId)
        } catch {
            guard generation() == epoch,
                  applicationSequences[teamId] == sequence else { return }
            let failure = FormationFailure(error)
            var failed = applicationLists[teamId] ?? Section()
            if failure.isDefinitiveDenial {
                failed.value = nil
                // This team's cached details close with the list.
                invalidateDetails(fromList: [], teamId: teamId)
            }
            failed.failure = failure
            failed.isLoading = false
            applicationLists[teamId] = failed
            noteFailure(failure)
        }
    }

    func refreshMyApplications() async {
        let epoch = generation()
        myApplicationsSequence += 1
        let sequence = myApplicationsSequence
        var section = myApplications
        section.isLoading = true
        myApplications = section
        do {
            let list = try await service.myApplications()
            guard generation() == epoch, sequence == myApplicationsSequence else { return }
            myApplications = Section(value: list, failure: nil,
                                     isLoading: false)
        } catch {
            guard generation() == epoch, sequence == myApplicationsSequence else { return }
            let failure = FormationFailure(error)
            var failed = myApplications
            if failure.isDefinitiveDenial { failed.value = nil }
            failed.failure = failure
            failed.isLoading = false
            myApplications = failed
            noteFailure(failure)
        }
    }

    /// A list refresh is also a detail invalidation signal
    /// (AUD2-01): an Application this team no longer lists, or
    /// lists as ended/result-only, must not keep its cached
    /// opponent profile and photos alive, and a detail read
    /// dispatched before the refresh must not restore them.
    /// A summary newer than the cached detail likewise drops
    /// the detail's opponent members until the detail itself
    /// is re-read, so a photo withdrawal the list cannot show
    /// directly is never rendered from the stale detail.
    private func invalidateDetails(fromList list: [ApplicationSummary],
                                   teamId: UUID) {
        let listed = Set(list.map(\.id))
        for (id, owner) in applicationTeamIds
        where owner == teamId && !listed.contains(id) {
            detailSequences[id, default: 0] += 1
            applicationDetails[id] = nil
            applicationDetailFailures[id] = .unavailable
            applicationTeamIds[id] = nil
        }
        for summary in list {
            applicationTeamIds[summary.id] = teamId
            guard var detail = applicationDetails[summary.id] else { continue }
            if summary.status.isEnded || summary.snapshot == nil {
                detailSequences[summary.id, default: 0] += 1
                detail.summary = summary
                applicationDetails[summary.id] = normalizedDetail(detail)
            } else if summary.updatedAt > detail.summary.updatedAt {
                detailSequences[summary.id, default: 0] += 1
                detail.summary = summary
                detail.opponentMembers = []
                applicationDetails[summary.id] = detail
            }
        }
        reconcilePhotoCache()
    }

    func refreshApplication(id: UUID) async {
        let epoch = generation()
        let sequence = (detailSequences[id] ?? 0) + 1
        detailSequences[id] = sequence
        do {
            let detail = try await service.application(id: id)
            guard generation() == epoch, detailSequences[id] == sequence else { return }
            applicationDetails[id] = normalizedDetail(detail)
            applicationDetailFailures[id] = nil
            reconcilePhotoCache()
        } catch {
            guard generation() == epoch, detailSequences[id] == sequence else { return }
            let failure = FormationFailure(error)
            applicationDetailFailures[id] = failure
            if failure.isDefinitiveDenial {
                // Relation definitively denied: the whole
                // detail (summary, consents, terms) closes, not
                // just the opponent profile.
                applicationDetails[id] = nil
            } else if var detail = applicationDetails[id] {
                // Fail closed on the opponent profile (AUD2-01):
                // a denied/blocked read is indistinguishable
                // here from a transient failure, and keeping the
                // last detail's members and photos would keep
                // rendering a relation the server may have just
                // revoked. The summary and failure marker stay
                // for the retry surface.
                detail.opponentMembers = []
                applicationDetails[id] = detail
            }
            reconcilePhotoCache()
            noteFailure(failure)
        }
    }

    // MARK: Application safety

    private struct SafetyPayload: Encodable {
        let applicationId: UUID
        let slot: String
        var reason: String? = nil
        var statement: String? = nil
    }

    func hasSafetyActions(applicationId: UUID) -> Bool {
        applicationDetails[applicationId]?.safetyOpponents.isEmpty == false
            || hasPendingSafetyAction(applicationId: applicationId)
    }

    func hasPendingSafetyAction(applicationId: UUID) -> Bool {
        ApplicationOpponentSlot.allCases.contains { slot in
            hasUnknownOutcome(Slot.blockOpponent(applicationId, slot))
                || hasUnknownOutcome(Slot.reportOpponent(applicationId, slot))
        }
    }

    private func canAddressOpponent(_ id: UUID, _ target: ApplicationOpponentSlot,
                                    intent: String) -> Bool {
        // An already dispatched block can end the application. Only that
        // journaled intent may be retried after its projection disappears.
        if hasUnknownOutcome(intent) { return true }
        return applicationDetailFailures[id] == nil
            && applicationDetails[id]?.safetyOpponents[target] != nil
    }

    func blockOpponent(applicationId: UUID, slot: ApplicationOpponentSlot) async throws -> BlockState {
        let intent = Slot.blockOpponent(applicationId, slot)
        guard canAddressOpponent(applicationId, slot, intent: intent) else {
            throw FormationFailure.unavailable
        }
        let epoch = generation()
        let state: BlockState
        do {
            state = try await run(
                slot: intent, payload: SafetyPayload(applicationId: applicationId, slot: slot.rawValue)
            ) { service, key in
                try await service.blockOpponent(applicationId: applicationId, slot: slot, idempotencyKey: key)
            }
        } catch {
            // A lost response may already have revoked the relationship.
            if generation() == epoch, hasUnknownOutcome(intent) { invalidateBlockedRelations() }
            throw error
        }
        // A replay after an unblock returns the current directional state.
        invalidateBlockedRelations()
        return state
    }

    private func invalidateBlockedRelations() {
        // Opponent slots are application-scoped. There is no safe user ID
        // with which to identify the same person in other cached relations.
        applicationDetails = [:]
        applicationDetailFailures = [:]
        applicationLists = [:]
        applicationTeamIds = [:]
        myApplications = Section()
        myApplicationsSequence += 1
        applicationSequences = applicationSequences.mapValues { $0 + 1 }
        detailSequences = detailSequences.mapValues { $0 + 1 }
        discoverySequence += 1
        discovery = DiscoveryState(basisPlanId: discovery.basisPlanId, filter: discovery.filter)
        evictAllPhotos()
        reconcilePhotoCache()
        onApplicationBlock?()
    }

    func reportOpponent(applicationId: UUID, slot: ApplicationOpponentSlot,
                        reason: FormationReportReason, statement: String) async throws {
        let intent = Slot.reportOpponent(applicationId, slot)
        guard canAddressOpponent(applicationId, slot, intent: intent) else {
            throw FormationFailure.unavailable
        }
        guard FormationReportValidation.isSubmittable(reason: reason, statement: statement) else {
            throw FormationClientError.validation
        }
        let trimmed = statement.trimmingCharacters(in: .whitespacesAndNewlines)
        let text = trimmed.isEmpty ? nil : trimmed
        let payload = SafetyPayload(applicationId: applicationId, slot: slot.rawValue,
                                    reason: reason.rawValue, statement: text)
        try await run(slot: intent, payload: payload) { service, key in
            try await service.reportOpponent(applicationId: applicationId, slot: slot,
                                             reason: reason, statement: text, idempotencyKey: key)
        }
    }

    // MARK: Application mutations

    @discardableResult
    func apply(basisPlan: PlanSummary, target: DiscoveryCard) async throws -> ApplicationDetail {
        let epoch = photoCacheEpoch
        let detail = try await run(
            slot: Slot.apply(basisPlanId: basisPlan.id, targetPlanId: target.planId),
            payload: IdPayload(id: target.planId.uuidString,
                               basisPlanId: basisPlan.id.uuidString,
                               digest: target.termsPreview.digest)
        ) { service, key in
            try await service.apply(basisPlanId: basisPlan.id,
                                    targetPlanId: target.planId,
                                    termsDigest: target.termsPreview.digest,
                                    idempotencyKey: key)
        }
        guard epoch == photoCacheEpoch else { throw FormationFailure.unavailable }
        detailSequences[detail.id, default: 0] += 1
        applicationDetails[detail.id] = normalizedDetail(detail)
        applicationTeamIds[detail.id] = basisPlan.teamId
        reconcilePhotoCache()
        await refreshApplications(teamId: basisPlan.teamId)
        return detail
    }

    @discardableResult
    func consent(_ detail: ApplicationDetail) async throws -> ApplicationDetail {
        // An ended projection carries no terms (snapshot nil);
        // consent can never bind to fabricated terms.
        guard let digest = detail.summary.snapshot?.digest else {
            throw FormationFailure.invalidState
        }
        return try await applicationTransition(
            detail, slot: Slot.consent(detail),
            payload: IdPayload(id: detail.id.uuidString, basisPlanId: nil,
                               digest: digest)
        ) { service, key in
            try await service.consent(applicationId: detail.id,
                                      digest: digest,
                                      idempotencyKey: key)
        }
    }

    @discardableResult
    func decline(_ detail: ApplicationDetail) async throws -> ApplicationDetail {
        try await applicationTransition(
            detail, slot: Slot.decline(detail.id),
            payload: IdPayload(id: detail.id.uuidString, basisPlanId: nil, digest: nil)
        ) { service, key in
            try await service.decline(applicationId: detail.id, idempotencyKey: key)
        }
    }

    @discardableResult
    func withdraw(_ detail: ApplicationDetail) async throws -> ApplicationDetail {
        try await applicationTransition(
            detail, slot: Slot.withdraw(detail.id),
            payload: IdPayload(id: detail.id.uuidString, basisPlanId: nil, digest: nil)
        ) { service, key in
            try await service.withdraw(applicationId: detail.id, idempotencyKey: key)
        }
    }

    private func applicationTransition(
        _ detail: ApplicationDetail, slot: String, payload: IdPayload,
        operation: @escaping @Sendable (any PlanService, UUID) async throws -> ApplicationDetail
    ) async throws -> ApplicationDetail {
        let epoch = photoCacheEpoch
        let result = try await run(slot: slot, payload: payload, operation: operation)
        guard epoch == photoCacheEpoch else { throw FormationFailure.unavailable }
        // Invalidate any read that started before this mutation so
        // its late response cannot overwrite the confirmed result.
        detailSequences[result.id, default: 0] += 1
        applicationDetails[result.id] = normalizedDetail(result)
        applicationDetailFailures[result.id] = nil
        reconcilePhotoCache()
        return result
    }
}
