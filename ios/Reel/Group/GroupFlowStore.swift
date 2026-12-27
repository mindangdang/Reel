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
//   with a failure marker instead of fabricating empty data
// - TERMS_CHANGED on consent is a confirmed rejection of that
//   dispatch: the store refreshes the proposal so the user
//   re-consents against the terms actually shown, never
//   silently against the new digest.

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
    }

    private let runner: FormationMutationRunner
    private let defaults: UserDefaults
    private let service: any GroupService
    private let generation: @MainActor () -> UUID

    private(set) var groupList = Section<[MeetingGroup]>()
    private(set) var groups: [UUID: Section<MeetingGroup>] = [:]
    private(set) var proposalLists: [UUID: Section<[ReunionProposal]>] = [:]
    private(set) var proposals: [UUID: Section<ReunionProposal>] = [:]

    private var busySlots: [String: Int] = [:]
    private var unknownSlots: Set<String> = []
    private var sequences: [String: Int] = [:]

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
        sequences = sequences.mapValues { $0 + 1 }
        syncUnknownSlots()
    }

    private func syncUnknownSlots() {
        unknownSlots = runner.mutations.unknownOutcomeSlots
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
        return try await runner.performMutation(
            slot: slot, payload: payload,
            isEpochCurrent: { [generation = self.generation] in
                generation() == epoch
            }
        ) { key in
            try await operation(service, key)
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
        } catch {
            guard isCurrent(key, sequence, epoch) else { return }
            groupList.failure = FormationFailure(error)
            groupList.isLoading = false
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
            var failed = groups[id] ?? Section()
            failed.failure = FormationFailure(error)
            failed.isLoading = false
            groups[id] = failed
        }
    }

    /// Entry point from a Meeting screen: resolves (and lazily
    /// creates server-side) the Group for an application.
    @discardableResult
    func resolveGroup(applicationId: UUID) async throws -> MeetingGroup {
        let value = try await service.groupForApplication(
            applicationId: applicationId)
        groups[value.id] = Section(value: value)
        return value
    }

    func proposalList(groupId: UUID) -> Section<[ReunionProposal]> {
        proposalLists[groupId] ?? Section()
    }
    func refreshProposals(groupId: UUID) async {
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
            }
        } catch {
            guard isCurrent(key, sequence, epoch) else { return }
            var failed = proposalLists[groupId] ?? Section()
            failed.failure = FormationFailure(error)
            failed.isLoading = false
            proposalLists[groupId] = failed
        }
    }

    func proposal(id: UUID) -> Section<ReunionProposal> {
        proposals[id] ?? Section()
    }
    func refreshProposal(id: UUID) async {
        let key = "proposal:\(id)"
        let epoch = generation()
        let sequence = nextSequence(key)
        var section = proposals[id] ?? Section()
        section.isLoading = true
        proposals[id] = section
        do {
            let value = try await service.proposal(id: id)
            guard isCurrent(key, sequence, epoch) else { return }
            proposals[id] = Section(value: value)
        } catch {
            guard isCurrent(key, sequence, epoch) else { return }
            var failed = proposals[id] ?? Section()
            failed.failure = FormationFailure(error)
            failed.isLoading = false
            proposals[id] = failed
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
    @discardableResult
    func decideConsent(proposal: ReunionProposal,
                       decision: ReunionConsentDecision,
                       consentWaiver: Bool) async throws -> ReunionProposal {
        do {
            let value = try await run(
                slot: Slot.decide(proposal.id),
                payload: Payload(
                    proposalId: proposal.id.uuidString,
                    decision: decision.rawValue,
                    consentWaiver: consentWaiver,
                    termsDigest: proposal.termsDigest)
            ) { service, key in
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
            // current terms before any new decision.
            await refreshProposal(id: proposal.id)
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

    private static func stamp(_ date: Date) -> String {
        String(Int(date.timeIntervalSince1970))
    }
}
