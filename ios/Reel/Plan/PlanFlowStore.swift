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
        static func withdraw(_ applicationId: UUID) -> String {
            "application_withdraw:\(applicationId.uuidString)"
        }
    }

    private let runner: FormationMutationRunner
    private let defaults: UserDefaults
    private let service: any PlanService
    private let generation: @MainActor () -> UUID

    private(set) var planLists: [UUID: Section<TeamPlanList>] = [:]
    private(set) var applicationLists: [UUID: Section<[ApplicationSummary]>] = [:]
    private(set) var applicationDetails: [UUID: ApplicationDetail] = [:]
    private(set) var applicationDetailFailures: [UUID: FormationFailure] = [:]
    private(set) var discovery = DiscoveryState()
    /// Photo bytes by photoId, issued through the re-authorizing
    /// Edge; purged with the session, never persisted.
    private(set) var photoData: [UUID: Data] = [:]

    private var busySlots: [String: Int] = [:]
    private var unknownSlots: Set<String> = []
    private var planSequences: [UUID: Int] = [:]
    private var applicationSequences: [UUID: Int] = [:]
    private var detailSequences: [UUID: Int] = [:]
    private var discoverySequence = 0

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
        applicationDetails = [:]
        applicationDetailFailures = [:]
        discovery = DiscoveryState()
        photoData = [:]
        discoverySequence += 1
        syncUnknownSlots()
    }

    private func syncUnknownSlots() {
        unknownSlots = runner.mutations.unknownOutcomeSlots
    }

    // MARK: Canonical mutation payloads

    private struct PlanPayload: Encodable {
        let teamId: String?
        let planId: String?
        let activities: [String]
        let startsAt: Int
        let endsAt: Int
        let region: String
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
        return try await runner.performMutation(
            slot: slot, payload: payload,
            isEpochCurrent: { [generation = self.generation] in generation() == epoch }
        ) { key in
            try await operation(service, key)
        }
    }

    // MARK: Plan reads

    func planList(teamId: UUID) -> Section<TeamPlanList> {
        planLists[teamId] ?? Section()
    }

    func refreshPlans(teamId: UUID) async {
        let epoch = generation()
        let sequence = (planSequences[teamId] ?? 0) + 1
        planSequences[teamId] = sequence
        var section = planLists[teamId] ?? Section()
        section.isLoading = true
        planLists[teamId] = section
        do {
            let list = try await service.teamPlans(teamId: teamId)
            guard generation() == epoch, planSequences[teamId] == sequence else { return }
            planLists[teamId] = Section(value: list, failure: nil, isLoading: false)
        } catch {
            guard generation() == epoch, planSequences[teamId] == sequence else { return }
            var failed = planLists[teamId] ?? Section()
            failed.failure = FormationFailure(error)
            failed.isLoading = false
            planLists[teamId] = failed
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
        // The editor writes district regions only; updating an
        // anywhere Plan would silently convert it (AUD-S1-06).
        guard plan.canEditInClient else { throw FormationFailure.validation }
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
        let versionId = try displayedVersionId(plan, slot: Slot.publishPlan(plan))
        return try await planTransition(
            plan, slot: Slot.publishPlan(plan),
            payload: IdPayload(id: plan.id.uuidString, basisPlanId: nil,
                               digest: nil, versionId: versionId.uuidString)
        ) { service, key in
            try await service.publishPlan(planId: plan.id, versionId: versionId,
                                          idempotencyKey: key)
        }
    }

    @discardableResult
    func approvePlan(_ plan: PlanSummary) async throws -> PlanSummary {
        let versionId = try displayedVersionId(plan, slot: Slot.approvePlan(plan))
        return try await planTransition(
            plan, slot: Slot.approvePlan(plan),
            payload: IdPayload(id: plan.id.uuidString, basisPlanId: nil,
                               digest: nil, versionId: versionId.uuidString)
        ) { service, key in
            try await service.approvePlan(planId: plan.id, versionId: versionId,
                                          idempotencyKey: key)
        }
    }

    /// The version the user saw, or fail closed: a projection
    /// without a version identity, or a different unfinished
    /// publish/approve intent for this Plan, must never dispatch
    /// an approval of whatever version is current now.
    private func displayedVersionId(_ plan: PlanSummary, slot: String) throws -> UUID {
        guard let versionId = plan.versionId else {
            throw FormationFailure.versionConflict
        }
        if let pending = unknownPublishIntent(planId: plan.id),
           pending.slot != slot {
            throw FormationFlowError.payloadMismatch
        }
        return versionId
    }

    /// An unfinished publish/approve intent for this Plan, fixed
    /// by its journal slot (action + displayed version), not by
    /// the current projection: `publishRequested` or the version
    /// may have moved since dispatch (or since relaunch).
    func unknownPublishIntent(planId: UUID)
        -> (slot: String, isApprove: Bool, versionId: UUID)? {
        for slot in unknownSlots {
            for (prefix, isApprove) in [("plan_publish:", false),
                                        ("plan_approve:", true)] {
                guard slot.hasPrefix(prefix) else { continue }
                let parts = slot.dropFirst(prefix.count)
                    .split(separator: ":", maxSplits: 1)
                guard parts.count == 2,
                      UUID(uuidString: String(parts[0])) == planId,
                      let versionId = UUID(uuidString: String(parts[1]))
                else { continue }
                return (slot, isApprove, versionId)
            }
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
            discovery.cards = page.cards
            discovery.nextCursor = page.nextCursor
            discovery.eligibility = page.eligibility
            discovery.isLoading = false
            discovery.hasLoaded = true
            evictUnreferencedPhotos()
        } catch {
            guard generation() == epoch, discoverySequence == sequence else { return }
            discovery.failure = FormationFailure(error)
            discovery.isLoading = false
            discovery.hasLoaded = true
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
            if page.restartedEpoch {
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
            evictUnreferencedPhotos()
        } catch {
            guard generation() == epoch, discoverySequence == sequence else { return }
            // Keep already-loaded cards; the footer offers a retry.
            discovery.failure = FormationFailure(error)
            discovery.isLoading = false
        }
    }

    /// Loads photo bytes through the re-authorizing Edge path.
    /// Failure leaves the placeholder; a withdrawn photo simply
    /// stops issuing (Decision 9) and is evicted from cache.
    func loadPhoto(photoId: UUID, basisPlanId: UUID? = nil,
                   opponentPlanId: UUID? = nil,
                   applicationId: UUID? = nil) async {
        guard photoData[photoId] == nil else { return }
        let epoch = generation()
        do {
            let data = try await service.photoData(
                photoId: photoId, basisPlanId: basisPlanId,
                opponentPlanId: opponentPlanId,
                applicationId: applicationId)
            // Cache only while a current projection still
            // references the photo: a refresh that dropped the
            // relation (block, disclosure OFF, epoch restart) must
            // not be undone by a late-arriving load.
            guard generation() == epoch,
                  referencedPhotoIds.contains(photoId) else { return }
            photoData[photoId] = data
        } catch {
            guard generation() == epoch else { return }
            photoData[photoId] = nil
        }
    }

    /// Photo identities referenced by current projections
    /// (discovery cards + application opponent members).
    private var referencedPhotoIds: Set<UUID> {
        var ids = Set<UUID>()
        for card in discovery.cards {
            for member in card.members {
                ids.formUnion(member.photos.map(\.id))
            }
        }
        for detail in applicationDetails.values {
            for member in detail.opponentMembers {
                ids.formUnion(member.photos.map(\.id))
            }
        }
        return ids
    }

    /// Drops cached bytes for photos no current projection
    /// references, so a withdrawn/blocked/restarted relation's
    /// photos do not linger in memory after a refresh
    /// (Decision 9). Called after every projection replacement.
    private func evictUnreferencedPhotos() {
        let referenced = referencedPhotoIds
        photoData = photoData.filter { referenced.contains($0.key) }
    }

    /// Inbox destination resolution: Plan identity -> owning team.
    func resolvePlan(id: UUID) async throws -> PlanSummary {
        try await service.plan(id: id)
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
        } catch {
            guard generation() == epoch,
                  applicationSequences[teamId] == sequence else { return }
            var failed = applicationLists[teamId] ?? Section()
            failed.failure = FormationFailure(error)
            failed.isLoading = false
            applicationLists[teamId] = failed
        }
    }

    func refreshApplication(id: UUID) async {
        let epoch = generation()
        let sequence = (detailSequences[id] ?? 0) + 1
        detailSequences[id] = sequence
        do {
            let detail = try await service.application(id: id)
            guard generation() == epoch, detailSequences[id] == sequence else { return }
            applicationDetails[id] = detail
            applicationDetailFailures[id] = nil
            evictUnreferencedPhotos()
        } catch {
            guard generation() == epoch, detailSequences[id] == sequence else { return }
            applicationDetailFailures[id] = FormationFailure(error)
        }
    }

    // MARK: Application mutations

    @discardableResult
    func apply(basisPlan: PlanSummary, target: DiscoveryCard) async throws -> ApplicationDetail {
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
        detailSequences[detail.id, default: 0] += 1
        applicationDetails[detail.id] = detail
        evictUnreferencedPhotos()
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
        let result = try await run(slot: slot, payload: payload, operation: operation)
        // Invalidate any read that started before this mutation so
        // its late response cannot overwrite the confirmed result.
        detailSequences[result.id, default: 0] += 1
        applicationDetails[result.id] = result
        applicationDetailFailures[result.id] = nil
        evictUnreferencedPhotos()
        return result
    }
}
