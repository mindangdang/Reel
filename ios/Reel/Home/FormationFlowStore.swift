import CryptoKit
import Foundation
import Observation

/// Invitation / team-formation flow state (R2-E-1b, E1-5 + the team
/// half of E1-6). Condition and safety screens are E1c and are not
/// implemented here; no block/report entry point is created in this
/// slice (block entry stays limited to server-authorized relation
/// userRefs when E1c adds it).
///
/// Every mutation goes through `FormationHomeStore.performMutation`
/// with slot `"<rpc>:<entityId>"` (`self` for account-scoped creates)
/// and the canonical payload of exactly what the API sends, so the
/// PR #102 journal contract holds: only a fresh intent's confirmed
/// rejection finishes the journal; a pre-existing unknown-outcome
/// intent ends only on a successful same-key/same-payload receipt
/// replay or the explicit RPC reconciliation below. A retry rejection
/// is never shown as a confirmed failure and never unlocks payload
/// editing — the views keep the unknown-outcome notice and offer the
/// explicit same-payload retry after state recovery.
///
/// Per-RPC reconciliation (defined from the server contract before
/// implementation; contract §3 / handoff §7):
/// - create_link / send_phones: projection cannot prove which batch a
///   lost response created, so no projection finish. Same-key retry
///   only; a replayed create_link returns `linkUrl=nil,
///   reissueRequired=true` and the UI offers explicit reissue.
/// - invite_respond (token/member) / invite_withdraw: same-action
///   repeats re-project success server-side, so same-key retry is the
///   confirmation path. No projection finish (the batch is unknown
///   before an accept confirms, and a decline must not end an
///   existing waiting — Q3).
/// - invite_manage / team_choose_teammate / team_leave: replay
///   re-projects current state (leave of a disbanded team and choose
///   after disband/block return success projections), so same-key
///   retry only. Terminal projections are not used to finish, because
///   they cannot distinguish "applied then ended" from "never
///   applied" for every action.
/// - team_profile_save: expected-revision CAS. If a reload shows a
///   profile revision past the intent's expected revision, the
///   original dispatch can no longer apply (its CAS is stale), so
///   `reconcileTeamProfile` may finish the journal. While the
///   revision still equals the expected revision, a late commit
///   could still land, so only the same-payload retry confirms.
///
/// Accepter waiting restore: `invite_wait_status` needs a batchId,
/// `invite_batches` is inviter-only, `my_teams` exposes only
/// `waitingSelectionCount`, and no inbox event reaches the accepter
/// while waiting (accepted → inviter; selected/not_selected arrive
/// only at the end). A waiting acceptance therefore cannot be
/// rediscovered from server projections alone on a new device —
/// BACKEND_FIX_REQUIRED (see contract §4.1). Interim: the batchId of
/// a confirmed accept is kept in an account-namespaced local cache
/// (IDs only, never the invite token), so relaunch / re-login on the
/// same device restores the waiting screen via `invite_wait_status`
/// re-query. When the server count exceeds the locally known waiting
/// acceptances, `hasUnrestorableWaiting` surfaces that gap instead
/// of inventing state.
/// Local refusal, never dispatched: the entered payload does not
/// match the unconfirmed intent's journal digest (relaunch re-entry
/// of a different value). The fields stay editable so the identical
/// payload can be re-entered; nothing was sent.
enum FormationFlowError: Error, Equatable {
    case payloadMismatch
}

@MainActor
@Observable
final class FormationFlowStore {
    @ObservationIgnored private weak var home: FormationHomeStore?

    /// Accepter-side acceptances rediscovered from the local batch
    /// cache, re-queried from the server on every refresh.
    private(set) var waitingAcceptances: [FormationAcceptance] = []
    private(set) var waitingFailure: FormationFailure?
    private(set) var isLoadingWaiting = false
    /// Inviter-side acceptances per batch (selection screen).
    private(set) var acceptancesByBatch: [UUID: [FormationAcceptance]] = [:]
    private(set) var acceptancesFailure: [UUID: FormationFailure] = [:]
    /// Relation photo bytes by photoRef for waiting/selection/team
    /// screens; purged with the session and when a relation ends.
    private(set) var photoData: [UUID: Data] = [:]

    private var busySlots: [String: Int] = [:]
    private var unknownSlots: Set<String> = []
    private var waitingSequence = 0

    init(home: FormationHomeStore) {
        self.home = home
        syncUnknownSlots()
    }

    // MARK: Slots (single source for views + journal)

    enum Slot {
        static let createLink = "invite_link_create:self"
        static let sendPhones = "invite_send_phones:self"
        /// The raw token must never persist (contract §5): the slot
        /// carries only its SHA-256 digest. The journal payload digest
        /// is HMAC-keyed, so neither store reveals the token.
        static func respond(token: String) -> String {
            let digest = SHA256.hash(data: Data(token.utf8))
                .map { String(format: "%02x", $0) }.joined()
            return "invite_respond:" + digest
        }
        static func respondMember(_ invitationId: UUID) -> String {
            "invite_respond_member:" + invitationId.uuidString.lowercased()
        }
        static func withdraw(_ acceptanceId: UUID) -> String {
            "invite_withdraw:" + acceptanceId.uuidString.lowercased()
        }
        static func manage(invitationId: UUID?, batchId: UUID) -> String {
            "invite_manage:" + (invitationId ?? batchId).uuidString.lowercased()
        }
        static func choose(_ acceptanceId: UUID) -> String {
            "team_choose_teammate:" + acceptanceId.uuidString.lowercased()
        }
        static func teamProfile(_ teamId: UUID) -> String {
            "team_profile_save:" + teamId.uuidString.lowercased()
        }
        static func leaveTeam(_ teamId: UUID) -> String {
            "team_leave:" + teamId.uuidString.lowercased()
        }
    }

    func isBusy(_ slot: String) -> Bool { (busySlots[slot] ?? 0) > 0 }
    func hasUnknownOutcome(_ slot: String) -> Bool { unknownSlots.contains(slot) }

    private func syncUnknownSlots() {
        guard let home else { return }
        unknownSlots = home.mutations.unknownOutcomeSlots
    }

    // MARK: Waiting restore (accepter)

    private var waitingCacheKey: String? {
        home.map { "reel.foundation.waiting." + $0.accountId.uuidString }
    }

    private func cachedWaitingBatchIds() -> [UUID] {
        guard let home, let key = waitingCacheKey else { return [] }
        let raw = home.defaults.stringArray(forKey: key) ?? []
        return raw.compactMap(UUID.init(uuidString:))
    }

    private func cacheWaitingBatch(_ batchId: UUID) {
        guard let home, let key = waitingCacheKey else { return }
        var ids = cachedWaitingBatchIds()
        if !ids.contains(batchId) { ids.append(batchId) }
        home.defaults.set(ids.map(\.uuidString), forKey: key)
    }

    private func uncacheWaitingBatch(_ batchId: UUID) {
        guard let home, let key = waitingCacheKey else { return }
        let ids = cachedWaitingBatchIds().filter { $0 != batchId }
        if ids.isEmpty { home.defaults.removeObject(forKey: key) }
        else { home.defaults.set(ids.map(\.uuidString), forKey: key) }
    }

    var knownWaitingCount: Int {
        waitingAcceptances.filter { $0.state == .waiting }.count
    }

    /// Server says more selections are waiting than this device can
    /// identify (new device / cache loss). BACKEND_FIX_REQUIRED:
    /// there is no accepter-side waiting list projection to recover
    /// the batchId from; the UI shows the generic waiting notice
    /// without a withdraw action it cannot address.
    var hasUnrestorableWaiting: Bool {
        guard let home, home.teams.hasLoaded, !isLoadingWaiting else { return false }
        return home.waitingSelectionCount > knownWaitingCount
    }

    /// Re-query every cached waiting batch. Terminal acceptances and
    /// revoked relations leave the cache; transient failures keep it.
    func refreshWaiting() async {
        guard let home else { return }
        waitingSequence += 1
        let sequence = waitingSequence
        let epoch = home.flowGeneration
        isLoadingWaiting = true
        defer { if waitingSequence == sequence { isLoadingWaiting = false } }
        var restored: [FormationAcceptance] = []
        var failure: FormationFailure?
        for batchId in cachedWaitingBatchIds() {
            do {
                let acceptance = try await home.api.inviteWaitStatus(batchId: batchId)
                guard home.flowGeneration == epoch, waitingSequence == sequence else { return }
                if acceptance.state == .waiting {
                    restored.append(acceptance)
                } else {
                    // Terminal (selected/declined/withdrawn/expired/
                    // not_selected): the relation ended; drop the
                    // cache entry and its photo with it.
                    uncacheWaitingBatch(batchId)
                    if let ref = acceptance.counterpartyProfileSummary.photoRef {
                        photoData[ref] = nil
                    }
                    if acceptance.state != .selected {
                        restored.append(acceptance)
                    }
                }
            } catch is CancellationError {
                return
            } catch {
                guard home.flowGeneration == epoch, waitingSequence == sequence else { return }
                let mapped = FormationFailure(error)
                if mapped == .unavailable {
                    // Relation revoked/ended server-side: generic end,
                    // no stale waiting screen is resurrected.
                    uncacheWaitingBatch(batchId)
                } else {
                    failure = mapped
                    // Keep the last server projection visible next to
                    // the failure instead of dropping the row.
                    if let previous = waitingAcceptances.first(
                        where: { $0.inviteBatchId == batchId }) {
                        restored.append(previous)
                    }
                }
            }
        }
        guard home.flowGeneration == epoch, waitingSequence == sequence else { return }
        waitingAcceptances = restored.sorted { $0.respondedAt > $1.respondedAt }
        waitingFailure = failure
        await loadPhotos(for: restored.map(\.counterpartyProfileSummary))
    }

    // MARK: Inviter acceptances (selection)

    func refreshAcceptances(batchId: UUID) async {
        guard let home else { return }
        let epoch = home.flowGeneration
        do {
            let result = try await home.api.inviteAcceptances(batchId: batchId)
            guard home.flowGeneration == epoch else { return }
            acceptancesByBatch[batchId] = result.acceptances
            acceptancesFailure[batchId] = nil
            await loadPhotos(for: result.acceptances.map(\.counterpartyProfileSummary))
        } catch is CancellationError {
            return
        } catch {
            guard home.flowGeneration == epoch else { return }
            acceptancesFailure[batchId] = FormationFailure(error)
        }
    }

    func acceptances(batchId: UUID) -> [FormationAcceptance] {
        acceptancesByBatch[batchId] ?? []
    }

    // MARK: Photos

    func photo(for summary: FormationProfileSummary) -> Data? {
        summary.photoRef.flatMap { photoData[$0] ?? home?.photo(for: summary) }
    }

    func loadPhotos(for summaries: [FormationProfileSummary]) async {
        guard let home else { return }
        let epoch = home.flowGeneration
        for ref in Set(summaries.compactMap(\.photoRef)) where photoData[ref] == nil {
            do {
                let data = try await home.api.profilePhotoData(photoRef: ref)
                guard home.flowGeneration == epoch else { return }
                photoData[ref] = data
            } catch is CancellationError {
                return
            } catch {
                guard home.flowGeneration == epoch else { return }
                // A revoked relation photo stays uncached (placeholder);
                // session failures surface through Home hydration.
                continue
            }
        }
    }

    func purgePhotos() { photoData = [:] }

    /// Session purge: drop every flow projection and photo. The
    /// account-namespaced waiting batch cache and mutation journal
    /// are preserved for same-account restore (IDs/digests only,
    /// invisible to other accounts); account deletion erases them.
    func purge() {
        waitingAcceptances = []
        waitingFailure = nil
        acceptancesByBatch = [:]
        acceptancesFailure = [:]
        photoData = [:]
        unknownSlots = []
        waitingSequence += 1
    }

    // MARK: Mutation plumbing

    private struct EmptyPayload: Encodable {}
    private struct PhonesPayload: Encodable { let phones: [String] }
    private struct RespondPayload: Encodable { let token: String; let action: String }
    private struct RespondMemberPayload: Encodable { let invitationId: UUID; let action: String }
    private struct WithdrawPayload: Encodable { let acceptanceId: UUID }
    private struct ManagePayload: Encodable {
        let action: String; let batchId: UUID
        let invitationId: UUID?; let expectedRevision: Int?
    }
    private struct ChoosePayload: Encodable { let batchId: UUID; let acceptanceId: UUID }
    struct TeamProfilePayload: Encodable {
        let teamId: UUID; let name: String; let intro: String?
        let expectedRevision: Int
    }
    private struct LeavePayload: Encodable { let teamId: UUID }

    private func run<Value: Sendable>(
        slot: String,
        payload: some Encodable,
        operation: @escaping @Sendable (FormationAPI, UUID) async throws -> Value
    ) async throws -> Value {
        guard let home else { throw FormationFailure.unauthenticated }
        // Identify a payload mismatch locally before dispatch so the
        // UI can keep the fields editable for identical re-entry
        // instead of treating it as a dispatched unknown outcome.
        let journal = MutationJournal(defaults: home.defaults, account: home.accountId)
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
        let api = home.api
        return try await home.performMutation(slot: slot, payload: payload) { key in
            try await operation(api, key)
        }
    }

    // MARK: Invitation creation

    func createInviteLink() async throws -> FormationCreatedLink {
        let result = try await run(slot: Slot.createLink, payload: EmptyPayload()) { api, key in
            try await api.createInviteLink(idempotencyKey: key)
        }
        await home?.refresh()
        return result
    }

    /// Canonical payload is the sorted normalized phone set, so the
    /// same intent typed in another order/format keeps one key.
    func sendPhoneInvites(phones: [String]) async throws -> FormationSendPhonesResult {
        let canonical = phones
            .map { FormationAPI.normalizePhone($0) ?? $0.trimmingCharacters(in: .whitespaces) }
            .sorted()
        let result = try await run(slot: Slot.sendPhones,
                                   payload: PhonesPayload(phones: canonical)) { api, key in
            try await api.sendPhoneInvites(phones: canonical, idempotencyKey: key)
        }
        await home?.refresh()
        return result
    }

    func previewInvite(token: String) async throws -> FormationInvitePreview {
        guard let home else { throw FormationFailure.unauthenticated }
        do { return try await home.api.previewInvite(token: token) }
        catch { throw FormationFailure(error) }
    }

    // MARK: Respond / withdraw

    @discardableResult
    func respond(token: String, action: InviteRespondAction) async throws -> FormationAcceptance {
        let result = try await run(
            slot: Slot.respond(token: token),
            payload: RespondPayload(token: token, action: action.rawValue)) { api, key in
            try await api.respondToInvite(token: token, action: action, idempotencyKey: key)
        }
        await afterRespond(result)
        return result
    }

    @discardableResult
    func respondMember(invitationId: UUID,
                       action: InviteRespondAction) async throws -> FormationAcceptance {
        let result = try await run(
            slot: Slot.respondMember(invitationId),
            payload: RespondMemberPayload(invitationId: invitationId,
                                          action: action.rawValue)) { api, key in
            try await api.respondToMemberInvite(invitationId: invitationId,
                                                action: action, idempotencyKey: key)
        }
        await afterRespond(result)
        return result
    }

    private func afterRespond(_ acceptance: FormationAcceptance) async {
        // Q3: declining another invitation never touches an existing
        // waiting cache entry; only a confirmed waiting accept adds
        // one, and only its own terminal state removes it.
        if acceptance.state == .waiting {
            cacheWaitingBatch(acceptance.inviteBatchId)
        }
        await home?.refresh()
        await refreshWaiting()
    }

    @discardableResult
    func withdraw(_ acceptance: FormationAcceptance) async throws -> FormationAcceptance {
        let result = try await run(
            slot: Slot.withdraw(acceptance.acceptanceId),
            payload: WithdrawPayload(acceptanceId: acceptance.acceptanceId)) { api, key in
            try await api.withdrawAcceptance(acceptanceId: acceptance.acceptanceId,
                                             idempotencyKey: key)
        }
        if result.state != .waiting {
            uncacheWaitingBatch(result.inviteBatchId)
        }
        await home?.refresh()
        await refreshWaiting()
        return result
    }

    // MARK: Unknown-outcome retry identification

    /// The unconfirmed respond action is identified by journal
    /// digest, never by probing: probing a second candidate after a
    /// stale-mark refusal would dispatch it as a fresh intent.
    /// Returns nil when no pending intent matches (already
    /// confirmed elsewhere); nothing is dispatched then.
    /// A stale unknown mark (intent confirmed elsewhere, journal
    /// entry gone) must not lock the slot for the rest of the
    /// session: digest identification bypasses `performMutation`'s
    /// stale-mark refusal, so clear the mark here. A corrupted
    /// journal (`matches` throws) or a still-pending intent keeps
    /// the mark — fail closed.
    private func clearStaleUnknownMark(slot: String, journal: MutationJournal) {
        guard !journal.pendingSlots().contains(slot),
              (try? journal.matches(slot, EmptyPayload())) != nil else { return }
        home?.mutations.clearUnknownOutcome(slot)
        syncUnknownSlots()
    }

    func retryRespond(token: String) async throws -> FormationAcceptance? {
        guard let home else { throw FormationFailure.unauthenticated }
        let slot = Slot.respond(token: token)
        let journal = MutationJournal(defaults: home.defaults, account: home.accountId)
        for action in [InviteRespondAction.accept, .decline] {
            let payload = RespondPayload(token: token, action: action.rawValue)
            if (try? journal.matches(slot, payload)) == true {
                return try await respond(token: token, action: action)
            }
        }
        clearStaleUnknownMark(slot: slot, journal: journal)
        await home.refresh()
        await refreshWaiting()
        return nil
    }

    func retryRespondMember(invitationId: UUID) async throws -> FormationAcceptance? {
        guard let home else { throw FormationFailure.unauthenticated }
        let slot = Slot.respondMember(invitationId)
        let journal = MutationJournal(defaults: home.defaults, account: home.accountId)
        for action in [InviteRespondAction.accept, .decline] {
            let payload = RespondMemberPayload(invitationId: invitationId,
                                               action: action.rawValue)
            if (try? journal.matches(slot, payload)) == true {
                return try await respondMember(invitationId: invitationId, action: action)
            }
        }
        clearStaleUnknownMark(slot: slot, journal: journal)
        await home.refresh()
        await refreshWaiting()
        return nil
    }

    /// Same digest identification for manage actions: only the
    /// matching candidate is dispatched, so a stale unknown mark
    /// can never turn a retry tap into a different fresh action
    /// (e.g. reissue rotating a live link token).
    func retryManage(batchId: UUID, invitationId: UUID?) async throws -> FormationManageResult? {
        guard let home else { throw FormationFailure.unauthenticated }
        let slot = Slot.manage(invitationId: invitationId, batchId: batchId)
        let journal = MutationJournal(defaults: home.defaults, account: home.accountId)
        let candidates: [InviteManageAction] = invitationId == nil
            ? [.closeUnselected, .cancelBatch]
            : [.resend, .reissue, .cancelInvitation]
        for action in candidates {
            let payload = ManagePayload(action: action.rawValue, batchId: batchId,
                                        invitationId: invitationId,
                                        expectedRevision: nil)
            if (try? journal.matches(slot, payload)) == true {
                return try await manage(action: action, batchId: batchId,
                                        invitationId: invitationId,
                                        expectedRevision: nil)
            }
        }
        clearStaleUnknownMark(slot: slot, journal: journal)
        await home.refresh()
        return nil
    }

    // MARK: Batch management / selection

    @discardableResult
    func manage(action: InviteManageAction, batchId: UUID, invitationId: UUID?,
                expectedRevision: Int?) async throws -> FormationManageResult {
        let result = try await run(
            slot: Slot.manage(invitationId: invitationId, batchId: batchId),
            payload: ManagePayload(action: action.rawValue, batchId: batchId,
                                   invitationId: invitationId,
                                   expectedRevision: expectedRevision)) { api, key in
            try await api.manageInvite(action: action, batchId: batchId,
                                       invitationId: invitationId,
                                       expectedRevision: expectedRevision,
                                       idempotencyKey: key)
        }
        await home?.refresh()
        return result
    }

    @discardableResult
    func choose(batchId: UUID, acceptanceId: UUID) async throws -> FormationChooseResult {
        let result = try await run(
            slot: Slot.choose(acceptanceId),
            payload: ChoosePayload(batchId: batchId, acceptanceId: acceptanceId)) { api, key in
            try await api.chooseTeammate(batchId: batchId, acceptanceId: acceptanceId,
                                         idempotencyKey: key)
        }
        await home?.refresh()
        await refreshAcceptances(batchId: batchId)
        return result
    }

    // MARK: Team detail / profile / leave

    func teamDetail(teamId: UUID) async throws -> FormationTeam {
        guard let home else { throw FormationFailure.unauthenticated }
        let epoch = home.flowGeneration
        do {
            let result = try await home.api.teamDetail(teamId: teamId)
            guard home.flowGeneration == epoch else {
                throw FormationFailure.unauthenticated
            }
            if let summary = result.team.partnerProfileSummary {
                await loadPhotos(for: [summary])
            }
            return result.team
        } catch let failure as FormationFailure {
            throw failure
        } catch {
            throw FormationFailure(error)
        }
    }

    /// `expectedRevision` is the current server revision. When an
    /// unconfirmed intent exists (including after relaunch, where
    /// only its digest survives), the original expected revision is
    /// identified by digest over candidate revisions: a match below
    /// the current revision proves the original dispatch can no
    /// longer apply (CAS stale) and reconciles the journal without
    /// dispatching; a match at the current revision retries the
    /// identical payload; no match is a local payload mismatch and
    /// nothing is dispatched.
    @discardableResult
    func saveTeamProfile(teamId: UUID, name: String, intro: String?,
                         expectedRevision: Int) async throws -> FormationTeam {
        guard let home else { throw FormationFailure.unauthenticated }
        let slot = Slot.teamProfile(teamId)
        let journal = MutationJournal(defaults: home.defaults, account: home.accountId)
        var dispatchRevision = expectedRevision
        if journal.pendingSlots().contains(slot) {
            var matched: Int?
            for candidate in stride(from: expectedRevision, through: 0, by: -1) {
                let payload = TeamProfilePayload(
                    teamId: teamId, name: name, intro: intro,
                    expectedRevision: candidate)
                if (try? journal.matches(slot, payload)) == true {
                    matched = candidate
                    break
                }
            }
            guard let matched else { throw FormationFlowError.payloadMismatch }
            if matched != expectedRevision {
                return try await reconcileTeamProfile(
                    teamId: teamId, name: name, intro: intro,
                    expectedRevision: matched)
            }
            dispatchRevision = matched
        }
        let payload = TeamProfilePayload(teamId: teamId, name: name, intro: intro,
                                         expectedRevision: dispatchRevision)
        let result = try await run(slot: slot, payload: payload) { api, key in
            try await api.saveTeamProfile(teamId: teamId, name: name, intro: intro,
                                          expectedRevision: dispatchRevision,
                                          idempotencyKey: key)
        }
        await home.refresh()
        return result.team
    }

    /// CAS reconciliation for an unknown-outcome profile save: finish
    /// the journal only when a reload proves the original dispatch
    /// can no longer apply (profile revision moved past the intent's
    /// expected revision) and the pending payload is exactly this
    /// intent. Returns the reloaded team either way; while the
    /// revision still equals the expected revision nothing is
    /// finished and the same-payload retry remains the only exit.
    func reconcileTeamProfile(teamId: UUID, name: String, intro: String?,
                              expectedRevision: Int) async throws -> FormationTeam {
        let team = try await teamDetail(teamId: teamId)
        guard let home else { return team }
        let slot = Slot.teamProfile(teamId)
        let payload = TeamProfilePayload(teamId: teamId, name: name, intro: intro,
                                         expectedRevision: expectedRevision)
        let journal = MutationJournal(defaults: home.defaults, account: home.accountId)
        let revision = team.teamProfile?.revision ?? 0
        if revision != expectedRevision,
           (try? journal.matches(slot, payload)) == true {
            home.reconcileIntent(slot: slot)
            syncUnknownSlots()
        }
        return team
    }

    @discardableResult
    func leaveTeam(teamId: UUID) async throws -> FormationLeaveResult {
        let result = try await run(
            slot: Slot.leaveTeam(teamId),
            payload: LeavePayload(teamId: teamId)) { api, key in
            try await api.leaveTeam(teamId: teamId, idempotencyKey: key)
        }
        await home?.refresh()
        return result
    }
}
