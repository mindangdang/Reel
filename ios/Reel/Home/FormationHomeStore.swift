import Foundation
import Observation

/// Reference box for the session generation so child stores can
/// read the current generation without capturing the home store
/// during its initialization.
@MainActor
final class SessionGenerationBox {
    var generation = UUID()
}

/// Server-backed Home state (R2-E-1a). Every value is a server projection:
/// active teams from `my_teams`, invitation batches from `invite_batches`,
/// notices from `formation_inbox_list`. Demo/AppStore state never enters
/// this store, and no local slot index is used as an identity.
///
/// Session isolation: `purge()` bumps the generation and cancels in-flight
/// work; a response that arrives after logout/account switch is discarded
/// before it can touch the new account's state. Per Owner Decision B the
/// account-namespaced mutation journal is not session state: purge never
/// erases it, so an unknown-outcome intent survives logout and is
/// recovered by the next same-account store (never auto re-executed).
@MainActor
@Observable
final class FormationHomeStore {
    struct Section<Value: Sendable>: Sendable {
        var value: Value?
        var failure: FormationFailure?
        var isLoading = false
        var hasLoaded: Bool { value != nil }
    }

    /// OD-S4-06 access mode. `.restrictedExisting` is created only
    /// for a registration-complete restricted account: it hydrates
    /// the inbox alone and reaches existing-appointment, finance
    /// and safety surfaces. New matching formation stays closed
    /// server-side and its entry points are hidden client-side.
    enum Access: Equatable, Sendable {
        case normal
        case restrictedExisting
    }

    let access: Access
    var isRestrictedExisting: Bool { access == .restrictedExisting }
    let accountId: UUID
    /// Session generation the token provider is bound to. Reauthenti-
    /// cation rotates it; a store bound to a stale generation must be
    /// recreated or every call fails as unauthenticated.
    let sessionGeneration: UUID?
    let api: FormationAPI
    let defaults: UserDefaults
    /// Shared journal mutation engine; the restricted-account safety
    /// store runs the same runner without a general Home store.
    let runner: FormationMutationRunner
    var mutations: MutationIntentTracker { runner.mutations }
    /// Invitation/team flow state (E1b), bound to this store's
    /// session generation and account namespace.
    private var flowStorage: FormationFlowStore?
    var flow: FormationFlowStore {
        if let flowStorage { return flowStorage }
        let created = FormationFlowStore(home: self)
        flowStorage = created
        return created
    }
    /// Generation guard for flow reads: a response from before
    /// logout/account switch must never apply to the new session.
    var flowGeneration: UUID { generation }
    /// Plan/Discovery/Application state (Sprint 1 S1-C/E), bound to
    /// this store's journal runner and session generation.
    let planFlow: PlanFlowStore
    /// Meeting payment/question/chat/attendance state
    /// (Sprint 2 S2-E), same runner and generation.
    let meetingFlow: MeetingFlowStore
    /// Interest/After/Friendship state (Sprint 3 S3-B),
    /// same runner and generation.
    let relationshipFlow: RelationshipFlowStore
    /// Group retention/reunion state (Sprint 3 S3-D),
    /// same runner and generation.
    let groupFlow: GroupFlowStore
    /// Daily-share answer media (Sprint 3 S3-E): one
    /// relationship-scoped memory cache for the session,
    /// cleared on purge; never written to disk.
    let answerMediaCache = AnswerMediaCache()
    var answerMediaService: ServerAnswerMediaService {
        ServerAnswerMediaService(api: api)
    }
    var inboxService: ServerInboxService {
        ServerInboxService(api: api)
    }

    private(set) var teams = Section<FormationMyTeamsResult>()
    private(set) var batches = Section<[FormationInviteBatch]>()
    private(set) var inbox = Section<[FormationInboxEvent]>()
    /// Partner photo bytes by server photoRef; purged when the relation
    /// disappears from the latest projection or the session ends.
    private(set) var photoData: [UUID: Data] = [:]
    private(set) var isRefreshing = false
    private(set) var hasLoadedOnce = false
    /// Set when a section fails with a session-level failure so the
    /// composition root can route to login / restricted / onboarding.
    private(set) var sessionFailure: FormationFailure? {
        didSet {
            if sessionFailure != nil { answerMediaCache.clearAll() }
        }
    }

    private let generationBox = SessionGenerationBox()
    private var generation: UUID {
        get { generationBox.generation }
        set { generationBox.generation = newValue }
    }
    /// Session failure promoted from a child store; cleared
    /// when a full home refresh succeeds (session recovered).
    private var promotedSessionFailure: FormationFailure?
    private var refreshSequence = 0
    private var refreshTask: Task<Void, Never>?
    private var refreshQueued = false
    private var locallyRemovedEventIds: Set<UUID> = []
    /// Teams dissolved by a confirmed block/leave, mapped to the
    /// refresh sequence current at eviction. A refresh that started
    /// before the eviction carries a pre-dissolution snapshot; its
    /// late apply must not resurrect the team (or its inbox
    /// destinations) when the queued follow-up refresh then fails.
    /// A tombstone is dropped once a refresh that started after the
    /// eviction has applied successfully.
    private var evictedTeams: [UUID: Int] = [:]
    /// Same tombstone keyed by partner userRef, for a confirmed
    /// block whose team row was not loaded yet (pending-action
    /// retry during the initial refresh): the teamId is unknown
    /// locally, but the pre-block snapshot must still not
    /// resurrect that partner's team.
    private var evictedPartners: [UUID: Int] = [:]

    /// `meeting`, `relationship` and `group` stay nil in the app, so
    /// every value is a server projection; only the screen check
    /// (Debug) and tests hand in a fixture.
    init(api: FormationAPI, accountId: UUID, defaults: UserDefaults = .standard,
         sessionGeneration: UUID? = nil, access: Access = .normal,
         meeting: MeetingService? = nil, relationship: RelationshipService? = nil,
         group: GroupService? = nil) {
        self.access = access
        self.api = api
        self.accountId = accountId
        self.defaults = defaults
        self.sessionGeneration = sessionGeneration
        // The runner seeds unknown-outcome marks from the preserved
        // journal; seeding executes nothing.
        self.runner = FormationMutationRunner(accountId: accountId, defaults: defaults)
        // Eager like flowStorage: lazy creation would mutate an
        // @Observable property during view body evaluation.
        let generationBox = self.generationBox
        self.planFlow = PlanFlowStore(
            runner: runner, defaults: defaults,
            service: ServerPlanService(api: api),
            generation: { generationBox.generation })
        self.meetingFlow = MeetingFlowStore(
            runner: runner, defaults: defaults,
            service: meeting ?? ServerMeetingService(api: api),
            generation: { generationBox.generation })
        self.relationshipFlow = RelationshipFlowStore(
            runner: runner, defaults: defaults,
            service: relationship ?? ServerRelationshipService(api: api),
            generation: { generationBox.generation })
        self.groupFlow = GroupFlowStore(
            runner: runner, defaults: defaults,
            service: group ?? ServerGroupService(api: api),
            generation: { generationBox.generation })
        let mediaCache = answerMediaCache
        meetingFlow.onQuestionOrAnswerDeleted = mediaCache.revoke
        meetingFlow.onQuestionsRefreshed = mediaCache.revalidate
        relationshipFlow.onRelationshipRefreshed = mediaCache.revalidate
        flowStorage = FormationFlowStore(home: self)
        // Child-store session failures promote to the home
        // routing signal (Sprint 3.5); weak captures avoid a
        // retain cycle through the child stores.
        planFlow.onSessionFailure = { [weak self] failure in
            self?.noteChildSessionFailure(failure)
        }
        meetingFlow.onSessionFailure = { [weak self] failure in
            self?.noteChildSessionFailure(failure)
        }
        relationshipFlow.onSessionFailure = { [weak self] failure in
            self?.noteChildSessionFailure(failure)
        }
        groupFlow.onSessionFailure = { [weak self] failure in
            self?.noteChildSessionFailure(failure)
        }
        // A confirmed block revokes every locally cached
        // relation photo byte at once (answer media, Plan/
        // discovery/application photos, formation relation
        // photos, partner photos); server revocation is
        // immediate and the caches must not outlive it.
        relationshipFlow.onBlockConfirmed = { [weak self] in
            guard let self else { return }
            answerMediaCache.clearAll()
            planFlow.evictAllPhotos()
            flow.purgePhotos()
            photoData = [:]
        }
        planFlow.onApplicationBlock = relationshipFlow.onBlockConfirmed
    }

    // MARK: Derived server state

    var allowsPaymentIntent: Bool { api.client.allowsPaymentIntent }
    var activeTeams: [FormationMyTeam] { teams.value?.teams ?? [] }
    var activeCount: Int { teams.value?.activeCount ?? 0 }
    var teamLimit: Int { teams.value?.limit ?? 4 }
    var waitingChoiceCount: Int { teams.value?.waitingChoiceCount ?? 0 }
    var waitingSelectionCount: Int { teams.value?.waitingSelectionCount ?? 0 }
    /// Server counts only: waiting selections never consume a team slot.
    var canAddTeam: Bool { teams.hasLoaded && activeCount < teamLimit }
    var openBatches: [FormationInviteBatch] {
        (batches.value ?? []).filter { $0.state == .open }
    }
    var unreadCount: Int { (inbox.value ?? []).filter { !$0.isRead }.count }
    var isInitialLoading: Bool { !hasLoadedOnce && isRefreshing }
    var isEmpty: Bool {
        if isRestrictedExisting {
            return hasLoadedOnce && (inbox.value?.isEmpty ?? true)
                && inbox.failure == nil
        }
        return hasLoadedOnce && activeTeams.isEmpty && openBatches.isEmpty
            && waitingChoiceCount == 0 && waitingSelectionCount == 0
            && teams.failure == nil && batches.failure == nil
    }
    var hasPartialFailure: Bool {
        if isRestrictedExisting { return inbox.failure != nil }
        return teams.failure != nil || batches.failure != nil || inbox.failure != nil
    }

    func photo(for summary: FormationProfileSummary) -> Data? {
        summary.photoRef.flatMap { photoData[$0] }
    }

    // MARK: Hydration

    /// Concurrent refresh calls share one in-flight hydration; a refresh
    /// started after an account switch can never apply the old account's
    /// response (generation + sequence guard on every section apply).
    func refresh() async {
        let epoch = generation
        while generation == epoch {
            if isRefreshing, let refreshTask {
                // Never hand back a hydration that started before the
                // caller's trigger (mutation, foreground, pull): queue
                // one follow-up pass and wait for it, whoever runs it.
                refreshQueued = true
                await refreshTask.value
                continue
            }
            refreshQueued = false
            isRefreshing = true
            let task = Task { await self.performRefresh() }
            refreshTask = task
            await task.value
            if refreshTask == task { refreshTask = nil }
            if !refreshQueued { return }
        }
    }

    private func performRefresh() async {
        refreshSequence += 1
        let sequence = refreshSequence
        let epoch = generation
        isRefreshing = true
        teams.isLoading = true
        batches.isLoading = true
        inbox.isLoading = true
        defer {
            if generation == epoch, refreshSequence == sequence {
                isRefreshing = false
                teams.isLoading = false
                batches.isLoading = false
                inbox.isLoading = false
            }
        }

        let removedAtStart = locallyRemovedEventIds
        let api = self.api
        if isRestrictedExisting {
            // OD-S4-06: my_teams/invite_batches stay formation-gated
            // server-side; hydrating them would fail with
            // ACCOUNT_RESTRICTED and bounce the restricted surface.
            // The inbox is the existing-obligation entry point.
            teams.isLoading = false
            batches.isLoading = false
            let inboxOutcome = await capture { try await api.formationInbox() }
            guard generation == epoch, refreshSequence == sequence,
                  !Task.isCancelled else { return }
            let localReadAt: [UUID: Date] = Dictionary(
                uniqueKeysWithValues: (inbox.value ?? []).compactMap { event in
                    event.readAt.map { (event.eventId, $0) }
                })
            let locallyRemoved = locallyRemovedEventIds
                .subtracting(removedAtStart)
            apply(inboxOutcome, to: \.inbox) { result in
                result.events.compactMap { event in
                    if locallyRemoved.contains(event.eventId) { return nil }
                    if event.readAt == nil,
                       let readAt = localReadAt[event.eventId] {
                        return FormationInboxEvent(
                            eventId: event.eventId, eventType: event.eventType,
                            destinationKind: event.destinationKind,
                            destinationId: event.destinationId,
                            createdAt: event.createdAt, readAt: readAt)
                    }
                    return event
                }
            }
            if case .success(let result) = inboxOutcome {
                locallyRemovedEventIds.formIntersection(
                    result.events.map(\.eventId))
                promotedSessionFailure = nil
            }
            hasLoadedOnce = true
            updateSessionFailure()
            return
        }
        async let teamsResult = capture { try await api.myTeams() }
        async let batchesResult = capture { try await api.inviteBatches() }
        async let inboxResult = capture { try await api.formationInbox() }
        let (teamsOutcome, batchesOutcome, inboxOutcome) =
            await (teamsResult, batchesResult, inboxResult)

        guard generation == epoch, refreshSequence == sequence, !Task.isCancelled else { return }
        // Filter teams evicted while this refresh was in flight:
        // its snapshot predates the confirmed block/leave.
        let staleEvictions = Set(evictedTeams.compactMap {
            $0.value >= sequence ? $0.key : nil
        })
        let stalePartnerEvictions = Set(evictedPartners.compactMap {
            $0.value >= sequence ? $0.key : nil
        })
        var snapshotEvictedTeamIds: Set<UUID> = []
        apply(teamsOutcome, to: \.teams) { result in
            guard !staleEvictions.isEmpty || !stalePartnerEvictions.isEmpty
            else { return result }
            let remaining = result.teams.filter {
                !staleEvictions.contains($0.teamId)
                    && !stalePartnerEvictions.contains($0.partnerUserRef)
            }
            snapshotEvictedTeamIds = Set(result.teams.map(\.teamId))
                .subtracting(remaining.map(\.teamId))
            return FormationMyTeamsResult(
                teams: remaining,
                activeCount: max(0, result.activeCount
                    - (result.teams.count - remaining.count)),
                limit: result.limit,
                waitingChoiceCount: result.waitingChoiceCount,
                waitingSelectionCount: result.waitingSelectionCount)
        }
        if case .success = teamsOutcome {
            // This refresh started after those evictions, so its
            // snapshot is authoritative for them.
            evictedTeams = evictedTeams.filter { $0.value >= sequence }
            evictedPartners = evictedPartners.filter { $0.value >= sequence }
        }
        apply(batchesOutcome, to: \.batches) { $0.batches }
        // A markRead confirmed while this refresh was in flight must
        // not be undone by the older inbox snapshot; read state is
        // monotonic and local removal only follows a server 404.
        let localReadAt: [UUID: Date] = Dictionary(
            uniqueKeysWithValues: (inbox.value ?? []).compactMap { event in
                event.readAt.map { (event.eventId, $0) }
            })
        // Only removals confirmed during this refresh suppress the
        // snapshot; a later refresh's server list is authoritative.
        let locallyRemoved = locallyRemovedEventIds.subtracting(removedAtStart)
        apply(inboxOutcome, to: \.inbox) { result in
            result.events.compactMap { event in
                if locallyRemoved.contains(event.eventId) { return nil }
                if event.destinationKind == .team,
                   staleEvictions.contains(event.destinationId)
                    || snapshotEvictedTeamIds.contains(event.destinationId) {
                    return nil
                }
                if event.readAt == nil, let readAt = localReadAt[event.eventId] {
                    return FormationInboxEvent(
                        eventId: event.eventId, eventType: event.eventType,
                        destinationKind: event.destinationKind,
                        destinationId: event.destinationId,
                        createdAt: event.createdAt, readAt: readAt)
                }
                return event
            }
        }
        if case .success(let result) = inboxOutcome {
            locallyRemovedEventIds.formIntersection(result.events.map(\.eventId))
        }
        hasLoadedOnce = true
        if case .success = teamsOutcome,
           case .success = batchesOutcome,
           case .success = inboxOutcome {
            // The session demonstrably works again.
            promotedSessionFailure = nil
        }
        updateSessionFailure()
        await loadPartnerPhotos(epoch: epoch, sequence: sequence)
    }

    private func capture<Value: Sendable>(
        _ work: @escaping @Sendable () async throws -> Value
    ) async -> Result<Value, FormationFailure> {
        do { return .success(try await work()) }
        catch is CancellationError { return .failure(.generic) }
        catch { return .failure(FormationFailure(error)) }
    }

    private func apply<Raw: Sendable, Value: Sendable>(
        _ outcome: Result<Raw, FormationFailure>,
        to keyPath: ReferenceWritableKeyPath<FormationHomeStore, Section<Value>>,
        transform: (Raw) -> Value
    ) {
        switch outcome {
        case .success(let raw):
            self[keyPath: keyPath].value = transform(raw)
            self[keyPath: keyPath].failure = nil
        case .failure(let failure):
            // A failed section is never disguised as empty data; the last
            // good projection stays visible next to the failure.
            // A definitive denial instead clears it: a revoked
            // relation must not keep rendering from cache.
            if failure.isDefinitiveDenial {
                self[keyPath: keyPath].value = nil
            }
            self[keyPath: keyPath].failure = failure
        }
    }

    private func updateSessionFailure() {
        let failures = [teams.failure, batches.failure, inbox.failure].compactMap { $0 }
        sessionFailure = failures.first {
            $0 == .unauthenticated || $0 == .registrationIncomplete
                || ($0 == .accountRestricted && !isRestrictedExisting)
        } ?? promotedSessionFailure
    }

    /// Child-store session failure (Sprint 3.5): route the
    /// same way a home hydration failure routes, instead of
    /// leaving the child screen on a dead projection.
    func noteChildSessionFailure(_ failure: FormationFailure) {
        guard failure.isSessionFailure else { return }
        // OD-S4-06: ACCOUNT_RESTRICTED is the expected state of a
        // restricted-existing store, not a routing signal. State
        // changes are picked up by the controller refresh instead.
        if isRestrictedExisting, failure == .accountRestricted { return }
        promotedSessionFailure = failure
        sessionFailure = failure
    }

    private func loadPartnerPhotos(epoch: UUID, sequence: Int) async {
        let refs = Set(activeTeams.compactMap { $0.partnerSummary.photoRef })
        // Relations that disappeared lose their cached photo immediately.
        photoData = photoData.filter { refs.contains($0.key) }
        // Re-authorize on every refresh (entry/foreground):
        // a cache hit must not skip the Edge check, or a
        // revoked relation photo would keep rendering.
        // Placeholder until reauthorization succeeds.
        for ref in refs {
            photoData[ref] = nil
            guard generation == epoch, refreshSequence == sequence, !Task.isCancelled else { return }
            do {
                let data = try await api.profilePhotoData(photoRef: ref)
                guard generation == epoch, refreshSequence == sequence else { return }
                // Only cache if the relation is still in the projection.
                if activeTeams.contains(where: { $0.partnerSummary.photoRef == ref }) {
                    photoData[ref] = data
                }
            } catch is CancellationError {
                return
            } catch {
                guard generation == epoch, refreshSequence == sequence else { return }
                let failure = FormationFailure(error)
                if failure == .unauthenticated || failure == .accountRestricted
                    || failure == .registrationIncomplete {
                    sessionFailure = failure
                    return
                }
                // A revoked photo simply stays uncached (placeholder).
            }
        }
    }

    // MARK: Inbox

    enum DestinationAvailability: Equatable {
        case available
        /// Relation ended/revoked/blocked: show only the generic notice,
        /// never navigate into a stale destination.
        case unavailable
    }

    func availability(of event: FormationInboxEvent) -> DestinationAvailability {
        switch event.destinationKind {
        case .team:
            return activeTeams.contains { $0.teamId == event.destinationId } ? .available : .unavailable
        case .invitationBatch:
            return (batches.value ?? []).contains { $0.inviteBatchId == event.destinationId }
                ? .available : .unavailable
        case .invitation:
            let known = (batches.value ?? []).contains { batch in
                batch.invitations.contains { $0.invitationId == event.destinationId }
            }
            return known ? .available : .unavailable
        case .plan, .application, .consent, .reservation, .meeting,
             .question, .venue, .interest, .after, .payment,
             .settlement, .group, .reunion, .report:
            // Relation-checked server-side on every read; the
            // destination screen fails closed when the relation
            // ended. Terminal result notices stay openable.
            return .available
        case .unknown:
            return .unavailable
        }
    }

    /// Single-event server read marking. Local read state changes only
    /// after the server confirms; leaving the screen marks nothing.
    func markRead(_ event: FormationInboxEvent) async {
        guard !event.isRead else { return }
        let epoch = generation
        do {
            let result = try await api.markInboxRead(eventId: event.eventId)
            guard generation == epoch, result.read else { return }
            if var events = inbox.value,
               let index = events.firstIndex(where: { $0.eventId == event.eventId }) {
                let old = events[index]
                events[index] = FormationInboxEvent(
                    eventId: old.eventId, eventType: old.eventType,
                    destinationKind: old.destinationKind, destinationId: old.destinationId,
                    createdAt: old.createdAt, readAt: Date())
                inbox.value = events
            }
        } catch is CancellationError {
            return
        } catch {
            guard generation == epoch else { return }
            let failure = FormationFailure(error)
            if failure == .unavailable {
                // Relation revoked server-side: drop the event locally.
                locallyRemovedEventIds.insert(event.eventId)
                inbox.value?.removeAll { $0.eventId == event.eventId }
            } else {
                inbox.failure = failure
            }
            updateSessionFailure()
        }
    }

    /// The S3-E inbox surface marked an event read through
    /// its own service; mirror it locally so the unread
    /// badge updates without a full refresh.
    func noteInboxRead(eventId: UUID) {
        guard var events = inbox.value,
              let index = events.firstIndex(
                where: { $0.eventId == eventId }),
              events[index].readAt == nil else { return }
        let old = events[index]
        events[index] = FormationInboxEvent(
            eventId: old.eventId, eventType: old.eventType,
            destinationKind: old.destinationKind,
            destinationId: old.destinationId,
            createdAt: old.createdAt, readAt: Date())
        inbox.value = events
    }

    /// Local eviction after a confirmed block or leave, before the
    /// authoritative refresh: the dissolved team, its inbox
    /// destinations, and its relation photo leave the screen even
    /// if the refresh then fails transiently, and a refresh that
    /// started before the eviction cannot resurrect them from its
    /// pre-dissolution snapshot (see `evictedTeams`).
    func evictTeam(teamId: UUID) {
        evictedTeams[teamId] = refreshSequence
        evictTeams(knownIds: [teamId]) { $0.teamId == teamId }
    }

    /// Partner-keyed eviction for a confirmed block: records the
    /// tombstone even when the team row was never loaded locally,
    /// so a pre-block refresh snapshot cannot resurrect it.
    func evictPartner(_ partnerUserRef: UUID) {
        answerMediaCache.clearAll()
        evictedPartners[partnerUserRef] = refreshSequence
        evictTeams { $0.partnerUserRef == partnerUserRef }
    }

    private func evictTeams(knownIds: Set<UUID> = [],
                            matching isEvicted: (FormationMyTeam) -> Bool) {
        var evictedIds = knownIds
        if let result = teams.value {
            let remaining = result.teams.filter { !isEvicted($0) }
            let removed = result.teams.filter(isEvicted)
            evictedIds.formUnion(removed.map(\.teamId))
            let removedRefs = Set(removed.compactMap(\.partnerSummary.photoRef))
            teams.value = FormationMyTeamsResult(
                teams: remaining,
                activeCount: max(0, result.activeCount
                    - (result.teams.count - remaining.count)),
                limit: result.limit,
                waitingChoiceCount: result.waitingChoiceCount,
                waitingSelectionCount: result.waitingSelectionCount)
            for ref in removedRefs { photoData[ref] = nil }
        }
        if let events = inbox.value {
            inbox.value = events.filter {
                !($0.destinationKind == .team
                    && evictedIds.contains($0.destinationId))
            }
        }
    }

    // MARK: Mutations (shared by E1b/E1c)

    /// Runs one user-intent mutation through the shared journal
    /// engine (`FormationMutationRunner`), bound to this store's
    /// session generation. See the runner for the confirmation
    /// contract (PR #101/#102).
    func performMutation<Payload: Encodable, Value: Sendable>(
        slot: String,
        payload: Payload,
        operation: @escaping @Sendable (UUID) async throws -> Value
    ) async throws -> Value {
        let epoch = generation
        return try await runner.performMutation(
            slot: slot, payload: payload,
            isEpochCurrent: { [weak self] in self?.generation == epoch },
            operation: operation)
    }

    /// Explicit RPC-specific reconciliation exit; see the runner.
    func reconcileIntent(slot: String) {
        runner.reconcileIntent(slot: slot)
    }

    // MARK: Session isolation

    /// Logout / account switch / revocation: cancel work, drop every
    /// projection and photo, and invalidate late responses. The
    /// mutation journal and its HMAC key are deliberately preserved
    /// (Owner Decision B); they are account-namespaced, invisible to
    /// the next account, and erased only on account deletion. A purged
    /// store is single-session: recreate it for the next session so
    /// unknown-outcome marks re-seed from the preserved journal.
    func purge() {
        generation = UUID()
        refreshSequence += 1
        refreshTask?.cancel()
        refreshTask = nil
        teams = Section()
        batches = Section()
        inbox = Section()
        photoData = [:]
        isRefreshing = false
        hasLoadedOnce = false
        sessionFailure = nil
        promotedSessionFailure = nil
        refreshQueued = false
        locallyRemovedEventIds = []
        evictedTeams = [:]
        evictedPartners = [:]
        // In-flight slots stay guarded until their operation ends;
        // only the unknown-outcome marks are session-scoped.
        runner.purge()
        flow.purge()
        planFlow.purge()
        meetingFlow.purge()
        relationshipFlow.purge()
        groupFlow.purge()
        answerMediaCache.clearAll()
    }
}
