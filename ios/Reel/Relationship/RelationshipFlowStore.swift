import Foundation
import Observation

// S3-B store: Interest/After projections per Meeting
// (applicationId), Friendship list/detail and direct chat.
//
// Same discipline as MeetingFlowStore/PlanFlowStore:
// - server projection is authoritative; no optimistic
//   interest/after/friendship/chat/consent success, and
//   mutual interest is never presented as an accepted
//   After or a Friendship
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
//   a definitive denial (.unavailable/.forbidden/
//   .accountRestricted/.unauthenticated) instead clears the
//   section and closes its actions, and session failures
//   promote to the home store for routing

@MainActor
@Observable
final class RelationshipFlowStore {
    struct Section<Value: Sendable>: Sendable {
        var value: Value?
        var failure: FormationFailure?
        var isLoading = false
    }

    enum Slot {
        static func sendInterest(_ applicationId: UUID,
                                 slot: String) -> String {
            "interest_send:\(applicationId.uuidString):\(slot)"
        }
        static func withdrawInterest(_ applicationId: UUID,
                                     slot: String) -> String {
            "interest_withdraw:\(applicationId.uuidString):\(slot)"
        }
        static func requestAfter(_ applicationId: UUID,
                                 slot: String) -> String {
            "after_request:\(applicationId.uuidString):\(slot)"
        }
        static func decideAfter(_ afterRequestId: UUID) -> String {
            "after_decide:\(afterRequestId.uuidString)"
        }
        static func sendDirectChat(_ friendshipId: UUID) -> String {
            "friendship_chat_send:\(friendshipId.uuidString)"
        }
        static func consentContact(_ friendshipId: UUID) -> String {
            "friendship_contact_consent:\(friendshipId.uuidString)"
        }
        static func endFriendship(_ friendshipId: UUID) -> String {
            "friendship_end:\(friendshipId.uuidString)"
        }
        static func blockFriendship(_ friendshipId: UUID) -> String {
            "friendship_block:\(friendshipId.uuidString)"
        }
        static func blockCounterpart(_ applicationId: UUID,
                                     slot: String) -> String {
            "meeting_block:\(applicationId.uuidString):\(slot)"
        }
        static func reportCounterpart(_ applicationId: UUID,
                                      slot: String) -> String {
            "meeting_report:\(applicationId.uuidString):\(slot)"
        }
    }

    private let runner: FormationMutationRunner
    private let defaults: UserDefaults
    private let service: any RelationshipService
    private let generation: @MainActor () -> UUID
    /// S3-F: fired after a confirmed block so the home
    /// store can revoke cached answer-media bytes for the
    /// pair (server revocation is immediate; the local
    /// memory cache must not outlive it).
    var onBlockConfirmed: (@MainActor () -> Void)?
    var onRelationshipRefreshed: (@MainActor (UUID) -> Void)?
    /// Session-level read failure promotion (Sprint 3.5):
    /// the home store routes to login/restricted/onboarding
    /// instead of leaving this screen on a dead projection.
    var onSessionFailure: (@MainActor (FormationFailure) -> Void)?

    private(set) var interestLists: [UUID: Section<[MeetingInterest]>] = [:]
    private(set) var afterLists: [UUID: Section<[AfterRequest]>] = [:]
    private(set) var friendshipList = Section<[FriendshipSummary]>()
    private(set) var friendshipDetails: [UUID: Section<FriendshipSummary>] = [:]
    private(set) var directChats: [UUID: Section<FriendshipChat>] = [:]

    private var busySlots: [String: Int] = [:]
    private var unknownSlots: Set<String> = []
    private var sequences: [String: Int] = [:]

    init(runner: FormationMutationRunner, defaults: UserDefaults,
         service: any RelationshipService,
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
        interestLists = [:]
        afterLists = [:]
        friendshipList = Section()
        friendshipDetails = [:]
        directChats = [:]
        sequences = sequences.mapValues { $0 + 1 }
        syncUnknownSlots()
    }

    private func syncUnknownSlots() {
        unknownSlots = runner.mutations.unknownOutcomeSlots
    }

    /// Applies a read failure to a section: definitive denial
    /// clears the projection (actions close with it);
    /// transient failure keeps the last good projection next
    /// to the failure marker. Session failures promote.
    private func applyFailure<Value: Sendable>(
        _ failure: FormationFailure,
        to section: inout Section<Value>
    ) {
        if failure.isDefinitiveDenial { section.value = nil }
        section.failure = failure
        section.isLoading = false
        if failure.isSessionFailure { onSessionFailure?(failure) }
    }

    /// Definitive denial invalidates in-flight reads of
    /// every cleared cache (review P1-3) so a late success
    /// cannot resurrect a revoked projection; kept sections
    /// get loading flags reset.
    private func invalidateSequences(
        _ matches: (String) -> Bool
    ) {
        for key in Array(sequences.keys) where matches(key) {
            sequences[key, default: 0] += 1
        }
    }

    private func removeFriendshipRow(
        _ id: UUID, failure: FormationFailure
    ) {
        friendshipDetails[id] = Section(failure: failure)
        directChats[id] = Section(failure: failure)
        invalidateSequences {
            $0 == "friendships" || $0 == "friendship:\(id)"
                || $0 == "directChat:\(id)"
        }
        friendshipList.isLoading = false
        if var list = friendshipList.value {
            list.removeAll { $0.id == id }
            friendshipList = Section(
                value: list, failure: friendshipList.failure)
        }
    }

    // MARK: Canonical mutation payloads

    private struct IdPayload: Encodable {
        var applicationId: String? = nil
        var friendshipId: String? = nil
        var afterRequestId: String? = nil
        var slot: String? = nil
        var decision: String? = nil
        var body: String? = nil
        var reason: String? = nil
        var statement: String? = nil
    }

    private func run<Value: Sendable>(
        slot: String,
        payload: IdPayload,
        operation: @escaping @Sendable (any RelationshipService, UUID) async throws -> Value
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

    func interests(
        applicationId: UUID
    ) -> Section<[MeetingInterest]> {
        interestLists[applicationId] ?? Section()
    }
    func refreshInterests(applicationId: UUID) async {
        let key = "interests:\(applicationId)"
        let epoch = generation()
        let sequence = nextSequence(key)
        var section = interestLists[applicationId] ?? Section()
        section.isLoading = true
        interestLists[applicationId] = section
        do {
            let value = try await service.interests(
                applicationId: applicationId)
            guard isCurrent(key, sequence, epoch) else { return }
            interestLists[applicationId] = Section(value: value)
        } catch {
            guard isCurrent(key, sequence, epoch) else { return }
            let failure = FormationFailure(error)
            var failed = interestLists[applicationId] ?? Section()
            applyFailure(failure, to: &failed)
            interestLists[applicationId] = failed
            if failure.isDefinitiveDenial {
                // Interest/After are one relation: the other
                // half clears and its in-flight read dies too.
                afterLists[applicationId] = Section(failure: failure)
                invalidateSequences {
                    $0 == "after:\(applicationId)"
                }
            }
        }
    }

    func afterRequests(
        applicationId: UUID
    ) -> Section<[AfterRequest]> {
        afterLists[applicationId] ?? Section()
    }
    func refreshAfterRequests(applicationId: UUID) async {
        let key = "after:\(applicationId)"
        let epoch = generation()
        let sequence = nextSequence(key)
        var section = afterLists[applicationId] ?? Section()
        section.isLoading = true
        afterLists[applicationId] = section
        do {
            let value = try await service.afterRequests(
                applicationId: applicationId)
            guard isCurrent(key, sequence, epoch) else { return }
            afterLists[applicationId] = Section(value: value)
        } catch {
            guard isCurrent(key, sequence, epoch) else { return }
            let failure = FormationFailure(error)
            var failed = afterLists[applicationId] ?? Section()
            applyFailure(failure, to: &failed)
            afterLists[applicationId] = failed
            if failure.isDefinitiveDenial {
                interestLists[applicationId] =
                    Section(failure: failure)
                invalidateSequences {
                    $0 == "interests:\(applicationId)"
                }
            }
        }
    }

    /// Interest + After are one screen; refresh both so a
    /// mutual-interest projection and its After state can
    /// never be shown from different server instants without
    /// a failure marker on the stale half.
    func refreshRelationship(applicationId: UUID) async {
        let epoch = generation()
        await refreshInterests(applicationId: applicationId)
        guard generation() == epoch else { return }
        await refreshAfterRequests(applicationId: applicationId)
        guard generation() == epoch else { return }
        onRelationshipRefreshed?(applicationId)
    }

    func refreshFriendships() async {
        let key = "friendships"
        let epoch = generation()
        let sequence = nextSequence(key)
        var section = friendshipList
        section.isLoading = true
        friendshipList = section
        do {
            let value = try await service.friendships()
            guard isCurrent(key, sequence, epoch) else { return }
            friendshipList = Section(value: value)
            // A friendship the list no longer carries (blocked,
            // ended server-side, existence-hidden) must not keep
            // its detail/chat projections alive in cache.
            let listed = Set(value.map(\.id))
            for id in Set(friendshipDetails.keys)
                .union(directChats.keys) where !listed.contains(id) {
                sequences["friendship:\(id)", default: 0] += 1
                sequences["directChat:\(id)", default: 0] += 1
                friendshipDetails[id] = nil
                directChats[id] = nil
            }
        } catch {
            guard isCurrent(key, sequence, epoch) else { return }
            let failure = FormationFailure(error)
            var failed = friendshipList
            applyFailure(failure, to: &failed)
            friendshipList = failed
            if failure.isDefinitiveDenial {
                friendshipDetails = [:]
                directChats = [:]
                invalidateSequences {
                    $0.hasPrefix("friendship:")
                        || $0.hasPrefix("directChat:")
                }
            }
        }
    }

    func friendshipDetail(
        id: UUID
    ) -> Section<FriendshipSummary> {
        friendshipDetails[id] ?? Section()
    }
    func refreshFriendship(id: UUID) async {
        let key = "friendship:\(id)"
        let epoch = generation()
        let sequence = nextSequence(key)
        var section = friendshipDetails[id] ?? Section()
        section.isLoading = true
        friendshipDetails[id] = section
        do {
            let value = try await service.friendship(id: id)
            guard isCurrent(key, sequence, epoch) else { return }
            friendshipDetails[id] = Section(value: value)
        } catch {
            guard isCurrent(key, sequence, epoch) else { return }
            let failure = FormationFailure(error)
            var failed = friendshipDetails[id] ?? Section()
            applyFailure(failure, to: &failed)
            friendshipDetails[id] = failed
            if failure.isDefinitiveDenial {
                // The list row must not resurrect the relation
                // as a detail fallback after a definitive
                // denial, and in-flight chat/list reads die.
                removeFriendshipRow(id, failure: failure)
                friendshipDetails[id] = failed
            }
        }
    }

    func directChat(id: UUID) -> Section<FriendshipChat> {
        directChats[id] ?? Section()
    }
    func refreshDirectChat(id: UUID) async {
        let key = "directChat:\(id)"
        let epoch = generation()
        let sequence = nextSequence(key)
        var section = directChats[id] ?? Section()
        section.isLoading = true
        directChats[id] = section
        do {
            let value = try await service.directChat(
                friendshipId: id)
            guard isCurrent(key, sequence, epoch) else { return }
            var sorted = value
            sorted.messages.sort { $0.createdAt < $1.createdAt }
            directChats[id] = Section(value: sorted)
        } catch {
            guard isCurrent(key, sequence, epoch) else { return }
            let failure = FormationFailure(error)
            var failed = directChats[id] ?? Section()
            applyFailure(failure, to: &failed)
            directChats[id] = failed
            if failure.isDefinitiveDenial {
                // A denied direct chat closes the friendship
                // row/detail too: the list must not keep the
                // counterpart name/preview reachable.
                removeFriendshipRow(id, failure: failure)
                directChats[id] = failed
            }
        }
    }

    // MARK: Interest / After mutations

    @discardableResult
    func sendInterest(applicationId: UUID,
                      recipientSlot: String) async throws -> InterestResult {
        let result = try await run(
            slot: Slot.sendInterest(applicationId, slot: recipientSlot),
            payload: IdPayload(
                applicationId: applicationId.uuidString,
                slot: recipientSlot)
        ) { service, key in
            try await service.sendInterest(
                applicationId: applicationId,
                recipientSlot: recipientSlot, idempotencyKey: key)
        }
        await refreshRelationship(applicationId: applicationId)
        return result
    }

    /// Withdrawal excludes the row from mutual judgement; it
    /// cannot un-show the recipient, who saw the sender
    /// immediately (P0-B 06 §3.3).
    @discardableResult
    func withdrawInterest(applicationId: UUID,
                          recipientSlot: String) async throws -> InterestResult {
        let result = try await run(
            slot: Slot.withdrawInterest(applicationId,
                                        slot: recipientSlot),
            payload: IdPayload(
                applicationId: applicationId.uuidString,
                slot: recipientSlot)
        ) { service, key in
            try await service.withdrawInterest(
                applicationId: applicationId,
                recipientSlot: recipientSlot, idempotencyKey: key)
        }
        await refreshRelationship(applicationId: applicationId)
        return result
    }

    @discardableResult
    func requestAfter(applicationId: UUID,
                      recipientSlot: String) async throws -> AfterRequestResult {
        let result = try await run(
            slot: Slot.requestAfter(applicationId, slot: recipientSlot),
            payload: IdPayload(
                applicationId: applicationId.uuidString,
                slot: recipientSlot)
        ) { service, key in
            try await service.requestAfter(
                applicationId: applicationId,
                recipientSlot: recipientSlot, idempotencyKey: key)
        }
        await refreshRelationship(applicationId: applicationId)
        return result
    }

    /// Explicit accept is the only path to Friendship +
    /// direct chat; decline shows the requester the result
    /// only, with no reason collected.
    @discardableResult
    func decideAfter(applicationId: UUID, afterRequestId: UUID,
                     decision: AfterDecision) async throws -> AfterDecideResult {
        let result = try await run(
            slot: Slot.decideAfter(afterRequestId),
            payload: IdPayload(
                applicationId: applicationId.uuidString,
                afterRequestId: afterRequestId.uuidString,
                decision: decision.rawValue)
        ) { service, key in
            try await service.decideAfter(
                applicationId: applicationId,
                afterRequestId: afterRequestId,
                decision: decision, idempotencyKey: key)
        }
        await refreshRelationship(applicationId: applicationId)
        if result.friendshipId != nil {
            await refreshFriendships()
        }
        return result
    }

    // MARK: Friendship mutations

    @discardableResult
    func sendDirectChat(friendshipId: UUID,
                        body: String) async throws -> DirectChatMessage {
        let body = body.trimmingCharacters(
            in: .whitespacesAndNewlines)
        let message = try await run(
            slot: Slot.sendDirectChat(friendshipId),
            payload: IdPayload(
                friendshipId: friendshipId.uuidString, body: body)
        ) { service, key in
            try await service.sendDirectChat(
                friendshipId: friendshipId, body: body,
                idempotencyKey: key)
        }
        await refreshDirectChat(id: friendshipId)
        return message
    }

    /// Consent state only: even mutual consent reveals no
    /// contact value until that policy is approved.
    @discardableResult
    func consentContactExchange(
        friendshipId: UUID
    ) async throws -> ContactExchangeState {
        let result = try await run(
            slot: Slot.consentContact(friendshipId),
            payload: IdPayload(
                friendshipId: friendshipId.uuidString)
        ) { service, key in
            try await service.consentContactExchange(
                friendshipId: friendshipId, idempotencyKey: key)
        }
        await refreshFriendship(id: friendshipId)
        await refreshDirectChat(id: friendshipId)
        return result
    }

    @discardableResult
    func endFriendship(
        friendshipId: UUID
    ) async throws -> FriendshipStatus {
        let result = try await run(
            slot: Slot.endFriendship(friendshipId),
            payload: IdPayload(
                friendshipId: friendshipId.uuidString)
        ) { service, key in
            try await service.endFriendship(
                friendshipId: friendshipId, idempotencyKey: key)
        }
        await refreshFriendship(id: friendshipId)
        await refreshDirectChat(id: friendshipId)
        await refreshFriendships()
        return result
    }

    // MARK: Block / report linkage

    @discardableResult
    func blockFriendship(
        friendshipId: UUID
    ) async throws -> RelationshipBlockResult {
        let result = try await run(
            slot: Slot.blockFriendship(friendshipId),
            payload: IdPayload(
                friendshipId: friendshipId.uuidString)
        ) { service, key in
            try await service.blockFriendship(
                friendshipId: friendshipId, idempotencyKey: key)
        }
        // Blocked pairs are existence-hidden server-side;
        // drop local projections instead of refreshing into
        // a PT404 failure state.
        friendshipDetails[friendshipId] = nil
        directChats[friendshipId] = nil
        invalidateSequences {
            $0 == "friendship:\(friendshipId)"
                || $0 == "directChat:\(friendshipId)"
        }
        onBlockConfirmed?()
        await refreshFriendships()
        return result
    }

    @discardableResult
    func blockMeetingCounterpart(
        applicationId: UUID, targetSlot: String
    ) async throws -> RelationshipBlockResult {
        let result = try await run(
            slot: Slot.blockCounterpart(applicationId,
                                        slot: targetSlot),
            payload: IdPayload(
                applicationId: applicationId.uuidString,
                slot: targetSlot)
        ) { service, key in
            try await service.blockMeetingCounterpart(
                applicationId: applicationId,
                targetSlot: targetSlot, idempotencyKey: key)
        }
        onBlockConfirmed?()
        await refreshRelationship(applicationId: applicationId)
        await refreshFriendships()
        return result
    }

    @discardableResult
    func reportMeetingCounterpart(
        applicationId: UUID, targetSlot: String,
        reason: FormationReportReason,
        statement: String?
    ) async throws -> FormationReport {
        let trimmed = statement?.trimmingCharacters(
            in: .whitespacesAndNewlines)
        return try await run(
            slot: Slot.reportCounterpart(applicationId,
                                         slot: targetSlot),
            payload: IdPayload(
                applicationId: applicationId.uuidString,
                slot: targetSlot, reason: reason.rawValue,
                statement: trimmed?.isEmpty == true
                    ? nil : trimmed)
        ) { service, key in
            try await service.reportMeetingCounterpart(
                applicationId: applicationId,
                targetSlot: targetSlot, reason: reason,
                statement: trimmed, idempotencyKey: key)
        }
    }
}
