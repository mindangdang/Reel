import Foundation
import Observation

// S3-D store: Group list/detail, retention vote, leave, and
// reunion proposal/consent projections.
//
// Same discipline as MeetingFlowStore/PlanFlowStore:
// - server projection is authoritative; no optimistic vote,
//   leave, proposal or consent success, and a dissolved Group
//   is shown result-only (the projection carries no reason)
// - every mutation goes through the shared journal runner
//   (account-namespaced, survives logout, never auto
//   re-executed) with a canonical payload, so an unknown
//   outcome keeps the original idempotency key and only an
//   explicit same-payload retry ends the intent
// - reads are guarded by the home session generation plus a
//   per-resource sequence, so a stale response (logout,
//   account switch, superseded refresh) never applies
// - partial failure keeps the last good projection visible
//   with a failure marker instead of fabricating empty data;
//   a definitive denial clears the section and closes its
//   actions, and session failures promote to the home store
// - TERMS_CHANGED on consent refreshes the proposal so the
//   user re-consents against the terms actually shown, never
//   silently against the new digest; an unfinished consent
//   intent whose terms moved is reconciled (see
//   decideConsent) instead of deadlocking the fresh decision

@MainActor
@Observable
final class GroupFlowStore {
    struct Section<Value: Sendable>: Sendable {
        var value: Value?
        var failure: FormationFailure?
        var isLoading = false
    }

    enum Slot {
        static func vote(_ groupId: UUID, meetingId: UUID) -> String {
            "group_retention_vote:\(groupId.uuidString):\(meetingId.uuidString)"
        }
        static func leave(_ groupId: UUID) -> String {
            "group_leave:\(groupId.uuidString)"
        }
        static func propose(_ groupId: UUID) -> String {
            "reunion_propose:\(groupId.uuidString)"
        }
        static func decide(_ proposalId: UUID) -> String {
            "reunion_consent_decide:\(proposalId.uuidString)"
        }
        static func withdraw(_ proposalId: UUID) -> String {
            "reunion_withdraw:\(proposalId.uuidString)"
        }
        static func payReunion(_ proposalId: UUID) -> String {
            "reunion_payment_intent_create:\(proposalId.uuidString)"
        }
        static func cancelReunion(_ proposalId: UUID) -> String {
            "reunion_payment_cancel:\(proposalId.uuidString)"
        }
    }

    private let runner: FormationMutationRunner
    private let defaults: UserDefaults
    private let service: any GroupService
    private let generation: @MainActor () -> UUID
    /// Session-level read failure promotion (Sprint 3.5).
    var onSessionFailure: (@MainActor (FormationFailure) -> Void)?

    private(set) var groupList = Section<[MeetingGroup]>()
    private(set) var groups: [UUID: Section<MeetingGroup>] = [:]
    private(set) var proposalLists: [UUID: Section<[ReunionProposal]>] = [:]
    private(set) var proposals: [UUID: Section<ReunionProposal>] = [:]
    private(set) var payments: [UUID: Section<ReunionPaymentStatus>] = [:]

    private var busySlots: [String: Int] = [:]
    private var unknownSlots: Set<String> = []
    private var sequences: [String: Int] = [:]
    /// Owning group per proposal, learned from list/detail
    /// reads, so a denial can evict exactly that group's
    /// proposal caches (including in-flight detail reads).
    private var proposalGroupIds: [UUID: UUID] = [:]

    init(runner: FormationMutationRunner, defaults: UserDefaults,
         service: any GroupService,
         generation: @escaping @MainActor () -> UUID) {
        self.runner = runner
        self.defaults = defaults
        self.service = service
        self.generation = generation
        syncUnknownSlots()
    }

    func isBusy(_ slot: String) -> Bool { (busySlots[slot] ?? 0) > 0 }
    func hasUnknownOutcome(_ slot: String) -> Bool {
        unknownSlots.contains(slot)
    }

    func purge() {
        groupList = Section()
        groups = [:]
        proposalLists = [:]
        proposals = [:]
        payments = [:]
        proposalGroupIds = [:]
        sequences = sequences.mapValues { $0 + 1 }
        syncUnknownSlots()
    }

    /// Definitive denial must also invalidate in-flight
    /// reads of every cleared cache (review P1-3): a late
    /// success dispatched before the denial must not
    /// resurrect a revoked projection. Sections whose read
    /// is invalidated but whose value is kept get their
    /// loading flag reset so they do not spin forever.
    private func invalidateSequences(
        _ matches: (String) -> Bool
    ) {
        for key in Array(sequences.keys) where matches(key) {
            sequences[key, default: 0] += 1
        }
    }

    private func evictPayment(_ id: UUID, failure: FormationFailure) {
        sequences["reunion_payment:\(id)", default: 0] += 1
        payments[id] = Section(failure: failure)
    }

    private func evictProposals(
        groupId: UUID, failure: FormationFailure
    ) {
        for id in Set(proposals.keys).union(
            proposalGroupIds.filter { $0.value == groupId }.keys)
        where proposalGroupIds[id] == groupId
            || proposals[id]?.value?.groupId == groupId {
            proposals[id] = Section(failure: failure)
            evictPayment(id, failure: failure)
        }
        // A payment request may precede its first proposal projection.
        for id in Array(payments.keys) where proposalGroupIds[id] == nil {
            evictPayment(id, failure: failure)
        }
        // An in-flight proposal detail whose group is not
        // yet known could belong to the denied group; bump
        // every proposal sequence and unstick loading flags
        // on sections that keep their value.
        invalidateSequences { $0.hasPrefix("proposal:") }
        for id in Array(proposals.keys)
        where proposals[id]?.value != nil {
            proposals[id]?.isLoading = false
        }
    }

    private func syncUnknownSlots() {
        unknownSlots = runner.mutations.unknownOutcomeSlots
    }

    private func applyFailure<Value: Sendable>(
        _ failure: FormationFailure,
        to section: inout Section<Value>
    ) {
        if failure.isDefinitiveDenial { section.value = nil }
        section.failure = failure
        section.isLoading = false
        if failure.isSessionFailure { onSessionFailure?(failure) }
    }

    // MARK: Canonical mutation payloads

    private struct Payload: Encodable {
        var groupId: String? = nil
        var meetingId: String? = nil
        var proposalId: String? = nil
        var decision: String? = nil
        var consentWaiver: Bool? = nil
        var termsDigest: String? = nil
        var startsAt: String? = nil
        var endsAt: String? = nil
        var regionCode: String? = nil
        var anywhere: Bool? = nil
        var activityCodes: [String]? = nil
        var waiverRequested: Bool? = nil
    }

    private func run<Value: Sendable>(
        slot: String,
        payload: Payload,
        operation: @escaping @Sendable (any GroupService, UUID) async throws -> Value
    ) async throws -> Value {
        let journal = MutationJournal(
            defaults: defaults, account: runner.accountId)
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
                    generation() == epoch
                }
        ) { key in
                try await operation(service, key)
            }
        } catch {
            // A session failure on a mutation routes the
            // same as one on a read (current epoch only, so
            // a dead session cannot poison the new one).
            let failure = FormationFailure(error)
            if generation() == epoch, failure.isSessionFailure {
                onSessionFailure?(failure)
            }
            throw error
        }
    }

    // MARK: Reads

    private func nextSequence(_ key: String) -> Int {
        let value = (sequences[key] ?? 0) + 1
        sequences[key] = value
        return value
    }
    private func isCurrent(_ key: String, _ sequence: Int,
                           _ epoch: UUID) -> Bool {
        generation() == epoch && sequences[key] == sequence
    }

    func refreshGroups() async {
        let key = "group_list"
        let epoch = generation()
        let sequence = nextSequence(key)
        groupList.isLoading = true
        do {
            let value = try await service.groups()
            guard isCurrent(key, sequence, epoch) else { return }
            groupList = Section(value: value)
            for group in value {
                groups[group.id] = Section(value: group)
            }
            // Groups the list no longer carries lose their
            // detail/proposal caches with them.
            let listed = Set(value.map(\.id))
            for id in Array(groups.keys) where !listed.contains(id) {
                sequences["group:\(id)", default: 0] += 1
                groups[id] = Section(failure: .unavailable)
                evictProposals(groupId: id, failure: .unavailable)
            }
            for groupId in Array(proposalLists.keys)
            where !listed.contains(groupId) {
                sequences["proposals:\(groupId)", default: 0] += 1
                proposalLists[groupId] = nil
            }
            for (id, section) in Array(proposals)
            where section.value.map({ !listed.contains($0.groupId) })
                == true {
                sequences["proposal:\(id)", default: 0] += 1
                proposals[id] = Section(failure: .unavailable)
                evictPayment(id, failure: .unavailable)
                proposalGroupIds[id] = nil
            }
        } catch {
            guard isCurrent(key, sequence, epoch) else { return }
            let failure = FormationFailure(error)
            applyFailure(failure, to: &groupList)
            if failure.isDefinitiveDenial {
                groups = [:]
                proposalLists = [:]
                proposals = [:]
                proposalGroupIds = [:]
                payments = [:]
                invalidateSequences { _ in true }
            }
        }
    }

    func group(id: UUID) -> Section<MeetingGroup> {
        groups[id] ?? Section()
    }
    func refreshGroup(id: UUID) async {
        let key = "group:\(id)"
        let epoch = generation()
        let sequence = nextSequence(key)
        var section = groups[id] ?? Section()
        section.isLoading = true
        groups[id] = section
        do {
            let value = try await service.group(id: id)
            guard isCurrent(key, sequence, epoch) else { return }
            groups[id] = Section(value: value)
        } catch {
            guard isCurrent(key, sequence, epoch) else { return }
            let failure = FormationFailure(error)
            var failed = groups[id] ?? Section()
            applyFailure(failure, to: &failed)
            groups[id] = failed
            if failure.isDefinitiveDenial {
                proposalLists[id] = nil
                evictProposals(groupId: id, failure: failure)
                invalidateSequences {
                    $0 == "group_list" || $0 == "proposals:\(id)"
                }
                groupList.isLoading = false
                if var list = groupList.value {
                    list.removeAll { $0.id == id }
                    groupList = Section(
                        value: list, failure: groupList.failure)
                }
            }
        }
    }

    /// Entry point from a Meeting screen: resolves (and lazily
    /// creates server-side) the Group for an application.
    @discardableResult
    func resolveGroup(applicationId: UUID) async throws -> MeetingGroup {
        let epoch = generation()
        do {
            let value = try await service.groupForApplication(
                applicationId: applicationId)
            // A response from a dead session never populates
            // the new session's caches.
            guard generation() == epoch else {
                throw FormationFailure.unauthenticated
            }
            groups[value.id] = Section(value: value)
            return value
        } catch {
            let failure = FormationFailure(error)
            if generation() == epoch, failure.isSessionFailure {
                onSessionFailure?(failure)
            }
            throw failure
        }
    }

    func proposalList(groupId: UUID) -> Section<[ReunionProposal]> {
        proposalLists[groupId] ?? Section(failure: groups[groupId]?.failure ?? groupList.failure)
    }
    func refreshProposals(groupId: UUID) async {
        guard groupList.failure?.isDefinitiveDenial != true,
              groups[groupId]?.failure?.isDefinitiveDenial != true else { return }
        let key = "proposals:\(groupId)"
        let epoch = generation()
        let sequence = nextSequence(key)
        var section = proposalLists[groupId] ?? Section()
        section.isLoading = true
        proposalLists[groupId] = section
        do {
            let value = try await service.proposals(groupId: groupId)
            guard isCurrent(key, sequence, epoch) else { return }
            proposalLists[groupId] = Section(value: value)
            for proposal in value {
                proposals[proposal.id] = Section(value: proposal)
                proposalGroupIds[proposal.id] = groupId
            }
            let listed = Set(value.map(\.id))
            for (id, section) in Array(proposals)
            where section.value?.groupId == groupId
                && !listed.contains(id) {
                sequences["proposal:\(id)", default: 0] += 1
                proposals[id] = Section(failure: .unavailable)
                evictPayment(id, failure: .unavailable)
            }
        } catch {
            guard isCurrent(key, sequence, epoch) else { return }
            let failure = FormationFailure(error)
            var failed = proposalLists[groupId] ?? Section()
            applyFailure(failure, to: &failed)
            proposalLists[groupId] = failed
            if failure.isDefinitiveDenial {
                evictProposals(groupId: groupId, failure: failure)
            }
        }
    }

    func proposal(id: UUID) -> Section<ReunionProposal> {
        proposals[id] ?? Section(failure: groupList.failure)
    }
    /// True only when a fresh projection was applied;
    /// reconciliation proof requires it (review P1-2).
    @discardableResult
    func refreshProposal(id: UUID) async -> Bool {
        guard groupList.failure?.isDefinitiveDenial != true else { return false }
        let key = "proposal:\(id)"
        let epoch = generation()
        let sequence = nextSequence(key)
        var section = proposals[id] ?? Section()
        section.isLoading = true
        proposals[id] = section
        do {
            let value = try await service.proposal(id: id)
            guard isCurrent(key, sequence, epoch) else { return false }
            proposals[id] = Section(value: value)
            proposalGroupIds[id] = value.groupId
            return true
        } catch {
            guard isCurrent(key, sequence, epoch) else { return false }
            let failure = FormationFailure(error)
            var failed = proposals[id] ?? Section()
            applyFailure(failure, to: &failed)
            proposals[id] = failed
            if failure.isDefinitiveDenial {
                evictPayment(id, failure: failure)
                guard let groupId = proposalGroupIds[id] else {
                    invalidateSequences { $0.hasPrefix("proposals:") }
                    for key in Array(proposalLists.keys) {
                        proposalLists[key]?.isLoading = false
                    }
                    return false
                }
                // The list row must not keep the denied
                // proposal reachable, and an in-flight list
                // read must not resurrect it.
                invalidateSequences { $0 == "proposals:\(groupId)" }
                if var list = proposalLists[groupId]?.value {
                    list.removeAll { $0.id == id }
                    proposalLists[groupId] = Section(
                        value: list,
                        failure: proposalLists[groupId]?.failure)
                } else {
                    proposalLists[groupId]?.isLoading = false
                }
            }
            return false
        }
    }

    private func apply(_ group: MeetingGroup) {
        groups[group.id] = Section(value: group)
        if var list = groupList.value,
           let index = list.firstIndex(where: { $0.id == group.id }) {
            list[index] = group
            groupList = Section(value: list)
        }
    }

    private func apply(_ proposal: ReunionProposal) {
        proposals[proposal.id] = Section(value: proposal)
        proposalGroupIds[proposal.id] = proposal.groupId
        if var list = proposalLists[proposal.groupId]?.value {
            if let index = list.firstIndex(
                where: { $0.id == proposal.id }) {
                list[index] = proposal
            } else {
                list.append(proposal)
            }
            proposalLists[proposal.groupId] = Section(value: list)
        }
    }

    // MARK: Group mutations

    /// First vote is final. A decline dissolves the Group;
    /// the returned projection is result-only either way.
    @discardableResult
    func voteRetention(group: MeetingGroup,
                       decision: RetentionDecision) async throws -> MeetingGroup {
        guard let meetingId = group.retentionMeetingId else {
            throw FormationFailure.invalidState
        }
        let value = try await run(
            slot: Slot.vote(group.id, meetingId: meetingId),
            payload: Payload(groupId: group.id.uuidString,
                             meetingId: meetingId.uuidString,
                             decision: decision.rawValue)
        ) { service, key in
            try await service.voteRetention(
                groupId: group.id, meetingId: meetingId,
                decision: decision, idempotencyKey: key)
        }
        apply(value)
        return value
    }

    /// Leaving dissolves the Group for everyone (result only);
    /// meeting/settlement records are preserved server-side.
    @discardableResult
    func leaveGroup(groupId: UUID) async throws -> MeetingGroup {
        let value = try await run(
            slot: Slot.leave(groupId),
            payload: Payload(groupId: groupId.uuidString)
        ) { service, key in
            try await service.leaveGroup(
                groupId: groupId, idempotencyKey: key)
        }
        apply(value)
        return value
    }

    // MARK: Reunion mutations

    @discardableResult
    func proposeReunion(groupId: UUID,
                        input: ReunionInput) async throws -> ReunionProposal {
        let input = input.normalized()
        let value = try await run(
            slot: Slot.propose(groupId),
            payload: Payload(
                groupId: groupId.uuidString,
                startsAt: Self.stamp(input.startsAt),
                endsAt: Self.stamp(input.endsAt),
                regionCode: input.anywhere ? nil : input.regionCode,
                anywhere: input.anywhere,
                activityCodes: input.activityCodes,
                waiverRequested: input.waiverRequested)
        ) { service, key in
            try await service.proposeReunion(
                groupId: groupId, input: input, idempotencyKey: key)
        }
        apply(value)
        await refreshProposals(groupId: groupId)
        return value
    }

    /// Consent binds to the exact termsDigest the user saw.
    /// TERMS_CHANGED refreshes the projection and rethrows so
    /// the UI asks again against the new terms; it never
    /// retries with the new digest on its own. `consentWaiver`
    /// is the separate explicit waiver consent.
    ///
    /// Deadlock reconciliation (Sprint 3.5): an unfinished
    /// consent intent for superseded terms can never be
    /// re-dispatched (its payload no longer matches anything
    /// the UI may show) and must not block a fresh decision
    /// forever. Two proofs finish it without a dispatch:
    /// - a same-payload retry rejected with TERMS_CHANGED:
    ///   the server consults the idempotency receipt before
    ///   the terms check, so the rejection proves the
    ///   original dispatch did not commit (a committed
    ///   intent would replay its result instead);
    /// - a refreshed projection that still shows no recorded
    ///   decision from me (`myDecision == nil`) while the
    ///   proposal is consenting or ended: a committed
    ///   decision would be projected, so the original intent
    ///   is uncommitted or superseded by the terms change.
    /// Either way the fresh explicit decision the user makes
    /// against the shown terms is a new intent under a new
    /// key; nothing is auto-retried.
    @discardableResult
    func decideConsent(proposal: ReunionProposal,
                       decision: ReunionConsentDecision,
                       consentWaiver: Bool) async throws -> ReunionProposal {
        let slot = Slot.decide(proposal.id)
        let payload = Payload(
            proposalId: proposal.id.uuidString,
            decision: decision.rawValue,
            consentWaiver: consentWaiver,
            termsDigest: proposal.termsDigest)
        let journal = MutationJournal(
            defaults: defaults, account: runner.accountId)
        var wasUnfinished = journal.pendingSlots().contains(slot)
        // A matches() throw (HMAC key loss/corruption) is
        // "cannot verify", never a mismatch: preserve the
        // unverifiable intent fail-closed (review P1-2).
        let payloadMatches: Bool
        if wasUnfinished {
            do {
                payloadMatches = try journal.matches(slot, payload)
            } catch {
                throw FormationFlowError.payloadMismatch
            }
        } else {
            payloadMatches = true
        }
        if wasUnfinished, !payloadMatches {
            // The unfinished intent is for other terms/choice
            // than the one now shown. Reconcile it against a
            // fresh projection before deciding anything; a
            // failed refresh leaves a stale projection that
            // proves nothing, so the intent is preserved.
            guard await refreshProposal(id: proposal.id),
                  let current = proposals[proposal.id]?.value else {
                throw FormationFlowError.payloadMismatch
            }
            if current.myDecision != nil || current.status.isEnded {
                // My decision is already recorded (or the
                // proposal ended): the original intent is
                // applied or inapplicable, never re-decided.
                runner.reconcileIntent(slot: slot)
                syncUnknownSlots()
                // Returning success is truthful only when the
                // recorded decision is exactly this tap's
                // decision and waiver; a different decision
                // (or an ended proposal with none recorded)
                // must surface as failure, not a success
                // haptic for a decision never made.
                guard current.myDecision == decision,
                      current.myConsentWaiver == consentWaiver
                else { throw FormationFailure.invalidState }
                return current
            }
            guard current.status.isConsenting else {
                throw FormationFlowError.payloadMismatch
            }
            if current.termsDigest != proposal.termsDigest {
                // Terms moved again since display: show the
                // current terms, decide nothing yet. The
                // unfinished intent stays for the next tap,
                // which reconciles against these terms.
                throw FormationFailure.versionConflict
            }
            runner.reconcileIntent(slot: slot)
            syncUnknownSlots()
            wasUnfinished = false
        }
        do {
            let value = try await run(slot: slot, payload: payload) {
                service, key in
                try await service.decideConsent(
                    proposalId: proposal.id, decision: decision,
                    consentWaiver: consentWaiver,
                    termsDigest: proposal.termsDigest,
                    idempotencyKey: key)
            }
            apply(value)
            return value
        } catch let failure as FormationFailure
            where failure == .versionConflict {
            // TERMS_CHANGED (or a stale round): show the
            // current terms before any new decision. A retry
            // of an unfinished intent rejected here proves
            // non-commit (receipt lookup precedes the terms
            // check), so the intent finishes and the fresh
            // decision is unblocked.
            let refreshed = await refreshProposal(id: proposal.id)
            if wasUnfinished, refreshed,
               proposals[proposal.id]?.value?.termsDigest
                   != proposal.termsDigest {
                runner.reconcileIntent(slot: slot)
                syncUnknownSlots()
            }
            throw failure
        }
    }

    @discardableResult
    func withdrawProposal(proposalId: UUID) async throws -> ReunionProposal {
        let value = try await run(
            slot: Slot.withdraw(proposalId),
            payload: Payload(proposalId: proposalId.uuidString)
        ) { service, key in
            try await service.withdrawProposal(
                proposalId: proposalId, idempotencyKey: key)
        }
        apply(value)
        return value
    }

    // MARK: Reunion payment (.034)

    func payment(proposalId: UUID) -> Section<ReunionPaymentStatus> {
        payments[proposalId] ?? Section(failure: groupList.failure)
    }

    /// A definitive denial (gone/forbidden/restricted/no
    /// longer authenticated) clears the payment projection
    /// and closes its actions instead of keeping a revoked
    /// relation's money state on screen; transient failures
    /// keep the last good projection with a failure marker.
    func paymentDenied(_ id: UUID) -> Bool {
        groupList.failure?.isDefinitiveDenial == true
            || proposals[id]?.failure?.isDefinitiveDenial == true
            || payments[id]?.failure?.isDefinitiveDenial == true
    }

    func refreshPayment(proposalId: UUID) async {
        guard groupList.failure?.isDefinitiveDenial != true,
              proposals[proposalId]?.failure?.isDefinitiveDenial != true else { return }
        let key = "reunion_payment:\(proposalId)"
        let epoch = generation()
        let sequence = nextSequence(key)
        var section = payments[proposalId] ?? Section()
        section.isLoading = true
        payments[proposalId] = section
        do {
            let value = try await service.reunionPaymentStatus(
                proposalId: proposalId)
            guard isCurrent(key, sequence, epoch) else { return }
            payments[proposalId] = Section(value: value)
        } catch {
            guard isCurrent(key, sequence, epoch) else { return }
            let failure = FormationFailure(error)
            var failed = payments[proposalId] ?? Section()
            applyFailure(failure, to: &failed)
            payments[proposalId] = failed
        }
    }

    /// An unfinished opposite intent locks this action: while
    /// a cancel outcome is unknown no new payment intent may
    /// start, and vice versa. Retrying the unfinished slot
    /// itself (same key, identical payload) stays allowed so
    /// the intent can always be confirmed.
    private func guardOppositeIntent(
        ownSlot: String, oppositeSlot: String
    ) throws {
        if isBusy(ownSlot) || isBusy(oppositeSlot) || hasUnknownOutcome(oppositeSlot) {
            throw FormationFailure.invalidState
        }
    }

    private func performPayment<Value: Sendable>(
        proposalId: UUID, slot: String, oppositeSlot: String,
        operation: @escaping @Sendable (any GroupService, UUID) async throws -> Value
    ) async throws -> Value {
        guard !paymentDenied(proposalId) else { throw FormationFailure.unavailable }
        try guardOppositeIntent(ownSlot: slot, oppositeSlot: oppositeSlot)
        let epoch = generation()
        let result: Value
        do {
            result = try await run(
                slot: slot, payload: Payload(proposalId: proposalId.uuidString),
                operation: operation)
        } catch {
            let failure = FormationFailure(error)
            if generation() == epoch, failure.isDefinitiveDenial {
                evictPayment(proposalId, failure: failure)
            }
            throw error
        }
        // A receipt is a snapshot. Only fresh, authorized reads may
        // update the screen. An intervening denial wins over this reply.
        guard generation() == epoch, !paymentDenied(proposalId) else { return result }
        await refreshPayment(proposalId: proposalId)
        if generation() == epoch, !paymentDenied(proposalId) {
            await refreshProposal(id: proposalId)
        }
        return result
    }

    /// Creates the payment intent only. A created intent is
    /// not a paid obligation and never presented as success;
    /// the re-fetched status projection decides (a replay
    /// returns a snapshot, so the status is always re-read
    /// after the mutation).
    @discardableResult
    func payReunion(
        proposalId: UUID
    ) async throws -> ReunionPaymentIntentResult {
        try await performPayment(
            proposalId: proposalId, slot: Slot.payReunion(proposalId),
            oppositeSlot: Slot.cancelReunion(proposalId)
        ) { service, key in
            try await service.createReunionPaymentIntent(
                proposalId: proposalId, idempotencyKey: key)
        }
    }

    /// One person's cancel ends the reunion for everyone
    /// (withdrawn while payment is pending, cancelled after
    /// confirmation). The outcome projection says how the
    /// canceller's money was treated; the status is re-read
    /// after the mutation because a replay is a snapshot.
    @discardableResult
    func cancelReunion(
        proposalId: UUID
    ) async throws -> ReunionPaymentCancelResult {
        try await performPayment(
            proposalId: proposalId, slot: Slot.cancelReunion(proposalId),
            oppositeSlot: Slot.payReunion(proposalId)
        ) { service, key in
            try await service.cancelReunionPayment(
                proposalId: proposalId, idempotencyKey: key)
        }
    }

    private static func stamp(_ date: Date) -> String {
        String(Int(date.timeIntervalSince1970))
    }
}
