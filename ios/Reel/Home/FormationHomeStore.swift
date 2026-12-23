import Foundation
import Observation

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

    let accountId: UUID
    /// Session generation the token provider is bound to. Reauthenti-
    /// cation rotates it; a store bound to a stale generation must be
    /// recreated or every call fails as unauthenticated.
    let sessionGeneration: UUID?
    let api: FormationAPI
    let defaults: UserDefaults
    let mutations = MutationIntentTracker()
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
    private(set) var sessionFailure: FormationFailure?

    private var generation = UUID()
    private var refreshSequence = 0
    private var refreshTask: Task<Void, Never>?
    private var refreshQueued = false
    private var locallyRemovedEventIds: Set<UUID> = []

    init(api: FormationAPI, accountId: UUID, defaults: UserDefaults = .standard,
         sessionGeneration: UUID? = nil) {
        self.api = api
        self.accountId = accountId
        self.defaults = defaults
        self.sessionGeneration = sessionGeneration
        // Restore unknown-outcome marks for intents left unfinished by
        // process death or a previous session of this account (logout /
        // relaunch); their journal keys are reused only on the user's
        // explicit retry. Seeding marks executes nothing.
        mutations.seedUnknownOutcomes(
            MutationJournal(defaults: defaults, account: accountId).pendingSlots())
        flowStorage = FormationFlowStore(home: self)
    }

    // MARK: Derived server state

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
        hasLoadedOnce && activeTeams.isEmpty && openBatches.isEmpty
            && waitingChoiceCount == 0 && waitingSelectionCount == 0
            && teams.failure == nil && batches.failure == nil
    }
    var hasPartialFailure: Bool {
        teams.failure != nil || batches.failure != nil || inbox.failure != nil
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
        async let teamsResult = capture { try await api.myTeams() }
        async let batchesResult = capture { try await api.inviteBatches() }
        async let inboxResult = capture { try await api.formationInbox() }
        let (teamsOutcome, batchesOutcome, inboxOutcome) =
            await (teamsResult, batchesResult, inboxResult)

        guard generation == epoch, refreshSequence == sequence, !Task.isCancelled else { return }
        apply(teamsOutcome, to: \.teams) { $0 }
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
            self[keyPath: keyPath].failure = failure
        }
    }

    private func updateSessionFailure() {
        let failures = [teams.failure, batches.failure, inbox.failure].compactMap { $0 }
        sessionFailure = failures.first {
            $0 == .unauthenticated || $0 == .accountRestricted || $0 == .registrationIncomplete
        }
    }

    private func loadPartnerPhotos(epoch: UUID, sequence: Int) async {
        let refs = Set(activeTeams.compactMap { $0.partnerSummary.photoRef })
        // Relations that disappeared lose their cached photo immediately.
        photoData = photoData.filter { refs.contains($0.key) }
        for ref in refs where photoData[ref] == nil {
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

    // MARK: Mutations (shared by E1b/E1c)

    /// Runs one user-intent mutation with journal-backed idempotency:
    /// duplicate taps are dropped, an unknown outcome keeps the key for
    /// the user's explicit retry, and a confirmed outcome finishes the
    /// intent. Confirmation means success (fresh apply or receipt
    /// replay), a confirmed rejection of a FRESH intent, or an explicit
    /// RPC-specific reconciliation — a retry of an unfinished intent
    /// that fails, even with a domain rejection, confirms nothing
    /// about the original dispatch (capability/state/version/
    /// validation checks can precede the server receipt lookup), so
    /// its journal entry and unknown-outcome mark are retained.
    /// `payload` must be the canonical form of exactly what `operation`
    /// sends. While an intent is unfinished, a changed payload for the
    /// same slot is refused as `unknownOutcome` without dispatching —
    /// the original intent must be confirmed first (Owner Decision B).
    func performMutation<Payload: Encodable, Value: Sendable>(
        slot: String,
        payload: Payload,
        operation: @escaping @Sendable (UUID) async throws -> Value
    ) async throws -> Value {
        let epoch = generation
        // Guard first: a rejected duplicate must never overwrite the
        // in-flight intent's journal key.
        guard mutations.begin(slot) else { throw FormationFailure.invalidState }
        let journal = MutationJournal(defaults: defaults, account: accountId)
        // Unknown-outcome mark without a journal entry means the
        // intent was already confirmed elsewhere (late response from
        // a dead session, or reconciliation). Dispatching now would
        // mint a new key and could duplicate the confirmed effect:
        // refuse once, clear the stale mark, and require a refresh
        // before any new intent for this slot.
        if mutations.hasUnknownOutcome(slot), !journal.pendingSlots().contains(slot) {
            mutations.end(slot, failure: .invalidState)
            throw FormationFailure.unknownOutcome
        }
        let intent: MutationJournal.Intent
        do {
            intent = try journal.intent(slot, payload)
        } catch is MutationJournalError {
            // Pending payload mismatch / corrupted journal / missing
            // HMAC key: fail closed as an unknown outcome so the UI
            // asks for confirmation of the previous intent instead of
            // dispatching a possibly duplicate mutation under a new key.
            mutations.end(slot, failure: .unknownOutcome)
            throw FormationFailure.unknownOutcome
        } catch {
            mutations.end(slot, failure: .generic)
            throw FormationFailure.generic
        }
        let key = intent.key
        do {
            let value = try await operation(key)
            mutations.end(slot, failure: nil)
            // Confirmed success finishes exactly this intent, even if
            // logout/account switch happened mid-mutation: conditional
            // removal cannot delete a newer intent journaled after a
            // same-account re-login, and the result itself is never
            // handed to a caller of the new session.
            journal.finish(slot, ifKey: key)
            guard generation == epoch else { throw FormationFailure.unauthenticated }
            return value
        } catch let failure as FormationFailure where failure == .unauthenticated
            && generation != epoch {
            mutations.end(slot, failure: failure,
                          retainsUnknownOutcome: intent.isRetryOfUnfinishedIntent)
            throw failure
        } catch {
            // Cancellation mid-mutation is also an unknown outcome: the
            // request may have committed, so the key is retained.
            let failure = error is CancellationError
                ? FormationFailure.unknownOutcome : FormationFailure(error)
            // After purge the store belongs to a dead session; do not
            // leave an unknown-outcome mark behind for a later reuse
            // (the preserved journal re-seeds it on the next
            // same-account store). Only a confirmed rejection of a
            // fresh intent finishes exactly this intent (conditional
            // on its key): a retry rejection — capability, state,
            // version, validation, reauthentication, or client-side
            // validation before dispatch — can precede the server
            // receipt lookup and proves nothing about the original
            // dispatch, and auth/rate-limit/generic/idempotency-
            // conflict/provider/unknown outcomes likewise keep the
            // preserved entry.
            mutations.end(slot, failure: generation == epoch ? failure : nil,
                          retainsUnknownOutcome: intent.isRetryOfUnfinishedIntent)
            if failure.finishesJournalIntent(
                isRetryOfUnfinishedIntent: intent.isRetryOfUnfinishedIntent) {
                journal.finish(slot, ifKey: key)
            }
            throw failure
        }
    }

    /// Explicit RPC-specific reconciliation exit (handoff §7): the
    /// caller has server-contract proof the original intent was
    /// applied or can no longer apply, so its journal entry and
    /// unknown-outcome mark finish without a dispatch. Never call
    /// this on refresh or projection alone for a CAS-less intent.
    func reconcileIntent(slot: String) {
        MutationJournal(defaults: defaults, account: accountId).finish(slot)
        mutations.clearUnknownOutcome(slot)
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
        refreshQueued = false
        locallyRemovedEventIds = []
        // In-flight slots stay guarded until their operation ends;
        // only the unknown-outcome marks are session-scoped.
        mutations.clearUnknownOutcomes()
        flow.purgePhotos()
    }
}
