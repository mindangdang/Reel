import Foundation
import Observation

struct AccountRestrictionNotice: Decodable, Sendable {
    struct Restriction: Decodable, Sendable {
        let restrictionId: UUID
        let state: String
        let reasonCode: String
        let restrictedAt: Date
        let expiresAt: Date?
        let appealDeadlineAt: Date
    }

    struct Appeal: Decodable, Sendable {
        let restrictionId: UUID
        let state: String
        let decision: String?
    }

    let accountState: String
    let restrictions: [Restriction]
    let appeals: [Appeal]
    let appealMethod: String

    var active: Restriction? {
        restrictions.first { $0.state == "active" }
    }
}

/// Restricted/underage account safety surface (R2-E-1c, Q6).
///
/// A registration-complete restricted account is denied general
/// Formation server-side (`formationAllowed` stays false and no
/// `FormationHomeStore` is created for it), but `.015` admits exactly
/// this surface: the minimal `safety_team_targets` projection
/// (`{teamId, partnerUserRef, partnerNickname}` only), block,
/// unblock, report, the own block/report lists, and leaving an
/// existing Team. No team detail, profile photo, intro, region,
/// interests, condition, invitation, or matching data is read here.
///
/// Identity: `accountId` is the domain account ID from the server
/// `identity_context` capability, never the Auth user UUID. The
/// mutation journal namespace, session-generation token binding, and
/// slot/payload conventions are identical to the general flow, so an
/// intent started while normal confirms under the same key while
/// restricted and vice versa.
@MainActor
@Observable
final class RestrictedSafetyStore {
    let accountId: UUID
    let sessionGeneration: UUID?
    let api: FormationAPI
    let defaults: UserDefaults
    let runner: FormationMutationRunner

    private(set) var targets: [FormationSafetyTeamTarget] = []
    private(set) var lists: FormationSafetyLists?
    private(set) var restrictionNotice: Result<AccountRestrictionNotice, FormationFailure>?
    private var noticeRequest = UUID()
    private(set) var failure: FormationFailure?
    private(set) var isLoading = false
    private(set) var hasLoadedOnce = false
    /// Session-level failure for the composition root to route on
    /// (logout / restriction change / registration state).
    private(set) var sessionFailure: FormationFailure?

    private var generation = UUID()
    private var refreshSequence = 0
    private var busySlots: [String: Int] = [:]
    private var unknownSlots: Set<String> = []

    init(api: FormationAPI, accountId: UUID, defaults: UserDefaults = .standard,
         sessionGeneration: UUID? = nil) {
        self.api = api
        self.accountId = accountId
        self.defaults = defaults
        self.sessionGeneration = sessionGeneration
        self.runner = FormationMutationRunner(accountId: accountId, defaults: defaults)
        syncUnknownSlots()
    }

    func isBusy(_ slot: String) -> Bool { (busySlots[slot] ?? 0) > 0 }
    func hasUnknownOutcome(_ slot: String) -> Bool { unknownSlots.contains(slot) }

    private func syncUnknownSlots() {
        unknownSlots = runner.mutations.unknownOutcomeSlots
    }

    /// Replace both projections with the server's. Success is
    /// authoritative (a dissolved/blocked team simply disappears);
    /// failure keeps the last projection next to `failure`. A
    /// response from a previous session generation never applies.
    func refresh() async {
        refreshSequence += 1
        let sequence = refreshSequence
        let epoch = generation
        isLoading = true
        defer {
            if generation == epoch, refreshSequence == sequence {
                isLoading = false
            }
        }
        let api = self.api
        async let targetsResult = Self.capture { try await api.safetyTeamTargets() }
        async let listsResult = Self.capture { try await api.safetyBlocksReports() }
        let (targetsOutcome, listsOutcome) = await (targetsResult, listsResult)
        guard generation == epoch, refreshSequence == sequence,
              !Task.isCancelled else { return }
        var firstFailure: FormationFailure?
        switch targetsOutcome {
        case .success(let result): targets = result.teams
        case .failure(let error): firstFailure = error
        }
        switch listsOutcome {
        case .success(let result): lists = result
        case .failure(let error): firstFailure = firstFailure ?? error
        }
        failure = firstFailure
        hasLoadedOnce = true
        let failures: [FormationFailure] = [
            { if case .failure(let error) = targetsOutcome { return error }
              return nil }(),
            { if case .failure(let error) = listsOutcome { return error }
              return nil }(),
        ].compactMap { $0 }
        sessionFailure = failures.first {
            $0 == .unauthenticated || $0 == .registrationIncomplete
                || $0 == .accountRestricted
        }
    }

    /// The notice is independent of block/report access. A failed read
    /// must not hide the safety controls or leave old sanctions visible.
    func refreshRestrictionNotice() async {
        let request = UUID()
        noticeRequest = request
        restrictionNotice = nil
        let result = await Self.capture { [api] in try await api.accountRestrictionNotice() }
        guard noticeRequest == request, !Task.isCancelled else { return }
        restrictionNotice = result
    }

    private static func capture<Value: Sendable>(
        _ work: @escaping @Sendable () async throws -> Value
    ) async -> Result<Value, FormationFailure> {
        do { return .success(try await work()) }
        catch is CancellationError { return .failure(.generic) }
        catch { return .failure(FormationFailure(error)) }
    }

    // MARK: Mutations (same journal contract as the general flow)

    private func run<Value: Sendable>(
        slot: String,
        payload: some Encodable,
        operation: @escaping @Sendable (FormationAPI, UUID) async throws -> Value
    ) async throws -> Value {
        // Local payload-mismatch identification before dispatch, as
        // in FormationFlowStore: nothing is sent and the fields stay
        // editable for identical re-entry.
        let journal = MutationJournal(defaults: defaults, account: accountId)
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
        let epoch = generation
        let api = self.api
        return try await runner.performMutation(
            slot: slot, payload: payload,
            isEpochCurrent: { [weak self] in self?.generation == epoch }
        ) { key in
            try await operation(api, key)
        }
    }

    @discardableResult
    func blockUser(targetUserRef: UUID) async throws -> FormationBlock {
        let result = try await run(
            slot: FormationFlowStore.Slot.block(targetUserRef),
            payload: FormationFlowStore.BlockPayload(
                targetUserRef: targetUserRef)) { api, key in
            try await api.blockUser(targetUserRef: targetUserRef,
                                    idempotencyKey: key)
        }
        // Evict locally first: a transient refresh failure must not
        // leave the blocked target actionable on screen.
        if result.block.state == .blocked {
            targets.removeAll { $0.partnerUserRef == targetUserRef }
        }
        await refresh()
        return result.block
    }

    @discardableResult
    func unblockUser(targetUserRef: UUID) async throws -> FormationBlock {
        let result = try await run(
            slot: FormationFlowStore.Slot.unblock(targetUserRef),
            payload: FormationFlowStore.BlockPayload(
                targetUserRef: targetUserRef)) { api, key in
            try await api.unblockUser(targetUserRef: targetUserRef,
                                      idempotencyKey: key)
        }
        if result.block.state == .unblocked, let lists {
            self.lists = FormationSafetyLists(
                blocks: lists.blocks.filter { $0.targetUserRef != targetUserRef },
                reports: lists.reports)
        }
        await refresh()
        return result.block
    }

    @discardableResult
    func submitReport(targetUserRef: UUID, reason: FormationReportReason,
                      teamId: UUID?,
                      statement: String) async throws -> FormationReport {
        // Client validation before journaling/dispatch (Q1): a
        // retry re-enters the identical valid payload, so this
        // never blocks a receipt replay.
        guard FormationReportValidation.isSubmittable(
            reason: reason, statement: statement)
        else { throw FormationClientError.validation }
        let trimmed = statement.trimmingCharacters(in: .whitespacesAndNewlines)
        let canonicalStatement = trimmed.isEmpty ? nil : trimmed
        let payload = FormationFlowStore.ReportPayload(
            targetUserRef: targetUserRef, reason: reason.rawValue,
            teamId: teamId, statement: canonicalStatement)
        let result = try await run(
            slot: FormationFlowStore.Slot.report(targetUserRef, teamId: teamId),
            payload: payload) { api, key in
            try await api.submitReport(
                targetUserRef: targetUserRef, reason: reason, teamId: teamId,
                statement: canonicalStatement, idempotencyKey: key)
        }
        await refresh()
        return result.report
    }

    /// Leave an existing Team through the same slot/payload as the
    /// general flow, so an unconfirmed leave intent confirms under
    /// its original key in either state.
    @discardableResult
    func leaveTeam(teamId: UUID) async throws -> FormationLeaveResult {
        let result = try await run(
            slot: FormationFlowStore.Slot.leaveTeam(teamId),
            payload: FormationFlowStore.LeavePayload(teamId: teamId)) { api, key in
            try await api.leaveTeam(teamId: teamId, idempotencyKey: key)
        }
        targets.removeAll { $0.teamId == teamId }
        await refresh()
        return result
    }

    /// Unconfirmed safety intents, reachable after their target row
    /// disappears (see FormationFlowStore.pendingSafetyActions).
    var pendingSafetyActions: [PendingSafetyAction] {
        FormationFlowStore.pendingSafetyActions(
            journal: MutationJournal(defaults: defaults, account: accountId))
    }

    /// Logout / account switch / restriction change: drop every
    /// projection and invalidate late responses. The journal is
    /// preserved (Owner Decision B) and re-seeds the next
    /// same-account store; it is erased only on account deletion.
    func purge() {
        generation = UUID()
        noticeRequest = UUID()
        restrictionNotice = nil
        targets = []
        lists = nil
        failure = nil
        isLoading = false
        hasLoadedOnce = false
        sessionFailure = nil
        unknownSlots = []
        runner.purge()
    }
}
