import CryptoKit
import Foundation
import Observation

/// Invitation / team-formation flow state (R2-E-1b, E1-5 + the team
/// half of E1-6) plus condition and safety state (R2-E-1c, E1-6
/// condition half + E1-7). Block entry stays limited to
/// server-authorized relation userRefs (active Team partner, own
/// block list, restricted safety targets); there is no arbitrary
/// UUID, phone-number, or user-search block path.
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
/// - team_condition_save: expected-base-version CAS, same rule as
///   team_profile_save. A fresh submission must pass the Q2 client
///   minimum (`FormationConditionValidation.isSubmittable`, region
///   code, server date range); a same-payload retry of an
///   unconfirmed intent is never blocked by the clock, because the
///   server deliberately replays it after its slot has passed.
/// - team_condition_decide: bound to the exact conditionVersionId +
///   version. Same terminal decision repeats are idempotent success
///   server-side (Q7); the journal still ends only on the same-key
///   receipt replay, never on a projection read.
/// - safety_block / safety_unblock: replay returns the current
///   directional projection without re-executing or restoring a
///   relation, so same-key retry only. A block success evicts every
///   relation projection (team, waiting, inbox, condition, photos)
///   and re-reads them from the server.
/// - safety_report_submit: independent of block (no auto-block, no
///   notice, no sanction). The statement enters only the HMAC
///   journal digest and the request body — never UserDefaults, logs,
///   or analytics in raw form. Same-key retry only; the own-report
///   list projection (no target/reason/statement) cannot prove
///   which report a lost response created.
///
/// Accepter waiting restore (.016): `invite_my_waiting` returns
/// the caller's own live selection waits, so relaunch, re-login and
/// a new device all restore the waiting screen and its withdraw
/// action from the server projection alone. No local waiting cache
/// exists or is consulted; a legacy cache entry from an older build
/// is ignored and never read. The list is authoritative: terminal,
/// blocked and closed-batch waits are absent server-side, and a
/// successful empty list means no wait is live. A transient failure
/// keeps the last server projection next to `waitingFailure`
/// instead of fabricating an empty or gap state.
/// Local refusal, never dispatched: the entered payload does not
/// match the unconfirmed intent's journal digest (relaunch re-entry
/// of a different value). The fields stay editable so the identical
/// payload can be re-entered; nothing was sent.
enum FormationFlowError: Error, Equatable {
    case payloadMismatch
}

/// One unconfirmed safety intent whose retry entry point must stay
/// reachable even after its relation projection disappears.
struct PendingSafetyAction: Identifiable, Equatable {
    enum Kind: Equatable { case block, unblock, report, leave }
    let kind: Kind
    let targetUserRef: UUID
    let teamId: UUID?
    let slot: String
    var id: String { slot }
}

@MainActor
@Observable
final class FormationFlowStore {
    @ObservationIgnored private weak var home: FormationHomeStore?

    /// Accepter-side live waits from the server projection
    /// (`invite_my_waiting`), replaced wholesale on every successful
    /// refresh. Only `waiting` rows ever appear here.
    private(set) var waitingAcceptances: [FormationWaitingAcceptance] = []
    private(set) var waitingFailure: FormationFailure?
    private(set) var isLoadingWaiting = false
    /// A successful server projection has landed in this session;
    /// distinguishes "no live wait" from "not loaded yet" so an
    /// ended relation is never shown from a stale row.
    private(set) var hasLoadedWaiting = false
    /// Inviter-side acceptances per batch (selection screen).
    private(set) var acceptancesByBatch: [UUID: [FormationAcceptance]] = [:]
    private(set) var acceptancesFailure: [UUID: FormationFailure] = [:]
    /// Relation photo bytes by photoRef for waiting/selection/team
    /// screens; purged with the session and when a relation ends.
    private(set) var photoData: [UUID: Data] = [:]
    /// Latest server condition draft per team (E1c). Absence from
    /// `conditionLoadedTeams` means not loaded yet; a loaded team
    /// with no draft entry is the unwritten state (`draft == nil`).
    private(set) var conditionByTeam: [UUID: FormationConditionDraft] = [:]
    private(set) var conditionLoadedTeams: Set<UUID> = []
    private(set) var conditionFailure: [UUID: FormationFailure] = [:]
    /// Own block/report lists (SAFETY-03 projection: nickname only
    /// for blocks, no photo; reports carry no target/reason/statement).
    private(set) var safetyLists: FormationSafetyLists?
    private(set) var safetyFailure: FormationFailure?
    private(set) var isLoadingSafety = false

    private var busySlots: [String: Int] = [:]
    private var unknownSlots: Set<String> = []
    private var waitingSequence = 0
    private var safetySequence = 0
    private var conditionSequence: [UUID: Int] = [:]
    private var acceptancesSequence: [UUID: Int] = [:]
    /// Bumped when a relation ends locally (block/leave/purge) so a
    /// read that started before the eviction cannot resurrect its
    /// acceptances, condition draft, or relation photo afterwards.
    private var relationGeneration = 0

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
        static func conditionSave(_ teamId: UUID) -> String {
            "team_condition_save:" + teamId.uuidString.lowercased()
        }
        /// Per condition version, not per team: an unconfirmed
        /// decide on a superseded version must never block deciding
        /// the current version.
        static func conditionDecide(_ conditionVersionId: UUID) -> String {
            "team_condition_decide:" + conditionVersionId.uuidString.lowercased()
        }
        static func block(_ targetUserRef: UUID) -> String {
            "safety_block:" + targetUserRef.uuidString.lowercased()
        }
        static func unblock(_ targetUserRef: UUID) -> String {
            "safety_unblock:" + targetUserRef.uuidString.lowercased()
        }
        /// Target + team context: a pending report retry can be
        /// reconstructed from the slot alone after the relation row
        /// disappears (reason/statement are re-entered identically).
        static func report(_ targetUserRef: UUID, teamId: UUID? = nil) -> String {
            "safety_report_submit:" + targetUserRef.uuidString.lowercased()
                + ":" + (teamId?.uuidString.lowercased() ?? "self")
        }
    }

    func isBusy(_ slot: String) -> Bool { (busySlots[slot] ?? 0) > 0 }
    func hasUnknownOutcome(_ slot: String) -> Bool { unknownSlots.contains(slot) }

    private func syncUnknownSlots() {
        guard let home else { return }
        unknownSlots = home.mutations.unknownOutcomeSlots
    }

    /// Session-level read failure promotion (review P2):
    /// condition/safety reads route home like child-store
    /// reads instead of leaving a dead screen. Only the
    /// current session epoch may promote.
    private func noteSessionFailure(
        _ failure: FormationFailure, epoch: UUID
    ) {
        guard let home, home.flowGeneration == epoch,
              failure.isSessionFailure else { return }
        home.noteChildSessionFailure(failure)
    }

    // MARK: Waiting restore (accepter)

    var knownWaitingCount: Int { waitingAcceptances.count }

    /// Row for the waiting detail screen. The live server row wins;
    /// before the first successful projection the opened row stays
    /// visible. Once a successful projection has landed, absence
    /// is authoritative (selected/withdrawn/expired/blocked): a
    /// later transient failure must not resurrect the stale row's
    /// counterparty nickname/photo or its withdraw action.
    func waitingDetailRow(
        for opened: FormationWaitingAcceptance
    ) -> FormationWaitingAcceptance? {
        if let live = waitingAcceptances.first(
            where: { $0.acceptanceId == opened.acceptanceId }) {
            return live
        }
        return hasLoadedWaiting ? nil : opened
    }

    /// Replace the waiting set with the server projection. Success
    /// is authoritative (including empty: withdraw, selection,
    /// expiry and block all remove the row, and its photo with it);
    /// failure keeps the last projection visible next to
    /// `waitingFailure` for an explicit retry. A response from a
    /// previous session generation or a superseded refresh never
    /// applies, so rows cannot leak across account switch/logout.
    func refreshWaiting() async {
        guard let home else { return }
        waitingSequence += 1
        let sequence = waitingSequence
        let epoch = home.flowGeneration
        isLoadingWaiting = true
        defer { if waitingSequence == sequence { isLoadingWaiting = false } }
        do {
            let result = try await home.api.myWaiting()
            guard home.flowGeneration == epoch, waitingSequence == sequence else { return }
            // The server returns live waits only; filter defensively
            // so an unknown future state is never shown as waiting.
            let restored = result.acceptances
                .filter { $0.state == .waiting }
                .sorted { $0.respondedAt > $1.respondedAt }
            let liveRefs = Set(restored.compactMap(\.counterpartyProfileSummary.photoRef))
            for acceptance in waitingAcceptances
            where !restored.contains(where: { $0.acceptanceId == acceptance.acceptanceId }) {
                if let ref = acceptance.counterpartyProfileSummary.photoRef,
                   !liveRefs.contains(ref) {
                    photoData[ref] = nil
                }
            }
            waitingAcceptances = restored
            waitingFailure = nil
            hasLoadedWaiting = true
            reconcilePhotos()
            await loadPhotos(for: restored.map(\.counterpartyProfileSummary))
        } catch is CancellationError {
            return
        } catch {
            guard home.flowGeneration == epoch, waitingSequence == sequence else { return }
            let failure = FormationFailure(error)
            waitingFailure = failure
            if failure.isDefinitiveDenial {
                waitingAcceptances = []
                hasLoadedWaiting = true
                reconcilePhotos()
            }
            if failure.isSessionFailure {
                home.noteChildSessionFailure(failure)
            }
        }
    }

    // MARK: Inviter acceptances (selection)

    func refreshAcceptances(batchId: UUID) async {
        guard let home else { return }
        acceptancesSequence[batchId, default: 0] += 1
        let sequence = acceptancesSequence[batchId] ?? 0
        let epoch = home.flowGeneration
        let relation = relationGeneration
        do {
            let result = try await home.api.inviteAcceptances(batchId: batchId)
            guard home.flowGeneration == epoch,
                  acceptancesSequence[batchId] == sequence,
                  relationGeneration == relation else { return }
            acceptancesByBatch[batchId] = result.acceptances
            acceptancesFailure[batchId] = nil
            // Rows that vanished (withdrawn/expired/blocked)
            // lose their relation photos with them.
            reconcilePhotos()
            await loadPhotos(for: result.acceptances.map(\.counterpartyProfileSummary))
        } catch is CancellationError {
            return
        } catch {
            guard home.flowGeneration == epoch,
                  acceptancesSequence[batchId] == sequence,
                  relationGeneration == relation else { return }
            let failure = FormationFailure(error)
            acceptancesFailure[batchId] = failure
            if failure.isDefinitiveDenial {
                acceptancesByBatch[batchId] = []
                reconcilePhotos()
            }
            if failure.isSessionFailure {
                home.noteChildSessionFailure(failure)
            }
        }
    }

    func acceptances(batchId: UUID) -> [FormationAcceptance] {
        acceptancesByBatch[batchId] ?? []
    }

    // MARK: Photos

    func photo(for summary: FormationProfileSummary) -> Data? {
        summary.photoRef.flatMap { photoData[$0] ?? home?.photo(for: summary) }
    }

    /// A photoRef is cacheable only while some live projection
    /// still references it (waiting row, acceptance row, or active
    /// team partner). A fetch that lands after a block/leave
    /// eviction must not re-add the ended relation's photo.
    private func isPhotoRefLive(_ ref: UUID) -> Bool {
        if waitingAcceptances.contains(
            where: { $0.counterpartyProfileSummary.photoRef == ref }) {
            return true
        }
        if acceptancesByBatch.values.contains(where: { rows in
            rows.contains { $0.counterpartyProfileSummary.photoRef == ref }
        }) {
            return true
        }
        return home?.activeTeams.contains(
            where: { $0.partnerSummary.photoRef == ref }) == true
    }

    /// Evicts cached bytes no live projection references
    /// (waiting row, acceptance row, active team partner),
    /// so an ended relation's photo cannot linger under its
    /// photoRef and be revived by a later row.
    func reconcilePhotos() {
        photoData = photoData.filter { isPhotoRefLive($0.key) }
    }

    func loadPhotos(for summaries: [FormationProfileSummary]) async {
        guard let home else { return }
        let epoch = home.flowGeneration
        let relation = relationGeneration
        // Re-authorize on every load (entry/foreground): a
        // cache hit must not skip the Edge check. Placeholder
        // until reauthorization succeeds.
        for ref in Set(summaries.compactMap(\.photoRef)) {
            photoData[ref] = nil
            do {
                let data = try await home.api.profilePhotoData(photoRef: ref)
                guard home.flowGeneration == epoch,
                      relationGeneration == relation else { return }
                guard isPhotoRefLive(ref) else { continue }
                photoData[ref] = data
            } catch is CancellationError {
                return
            } catch {
                guard home.flowGeneration == epoch else { return }
                // A revoked relation photo stays uncached
                // (placeholder); session failures promote.
                let failure = FormationFailure(error)
                if failure.isSessionFailure {
                    home.noteChildSessionFailure(failure)
                }
                continue
            }
        }
    }

    func purgePhotos() { photoData = [:] }

    /// Session purge: drop every flow projection and photo. The
    /// mutation journal is preserved for same-account restore
    /// (digests only, invisible to other accounts); account
    /// deletion erases it. Waiting rows are server state and are
    /// re-fetched by the next session, never carried across.
    func purge() {
        waitingAcceptances = []
        waitingFailure = nil
        hasLoadedWaiting = false
        acceptancesByBatch = [:]
        acceptancesFailure = [:]
        photoData = [:]
        conditionByTeam = [:]
        conditionLoadedTeams = []
        conditionFailure = [:]
        safetyLists = nil
        safetyFailure = nil
        isLoadingSafety = false
        unknownSlots = []
        waitingSequence += 1
        safetySequence += 1
        relationGeneration += 1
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
    struct LeavePayload: Encodable { let teamId: UUID }
    struct ConditionSavePayload: Encodable {
        let teamId: UUID
        let expectedBaseVersion: Int
        let schedule: FormationConditionSchedule
        let activities: [String]
        let regionCode: String?
        let anywhere: Bool
    }
    struct ConditionDecidePayload: Encodable {
        let teamId: UUID
        let conditionVersionId: UUID
        let version: Int
        let decision: String
    }
    struct BlockPayload: Encodable { let targetUserRef: UUID }
    struct ReportPayload: Encodable {
        let targetUserRef: UUID
        let reason: String
        let teamId: UUID?
        let statement: String?
    }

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
        // wait. A server-confirmed waiting accept is upserted so the
        // row is correct even if the list refresh below fails
        // transiently; the refresh then replaces the whole set with
        // the authoritative server projection either way.
        if acceptance.state == .waiting {
            let row = FormationWaitingAcceptance(acceptance)
            waitingAcceptances.removeAll { $0.acceptanceId == row.acceptanceId }
            waitingAcceptances.append(row)
            waitingAcceptances.sort { $0.respondedAt > $1.respondedAt }
        }
        await home?.refresh()
        await refreshWaiting()
    }

    @discardableResult
    func withdraw(_ acceptance: FormationWaitingAcceptance) async throws -> FormationAcceptance {
        let result = try await run(
            slot: Slot.withdraw(acceptance.acceptanceId),
            payload: WithdrawPayload(acceptanceId: acceptance.acceptanceId)) { api, key in
            try await api.withdrawAcceptance(acceptanceId: acceptance.acceptanceId,
                                             idempotencyKey: key)
        }
        if result.state != .waiting {
            // Server-confirmed terminal: remove the row (and its
            // relation photo) immediately; the refresh below then
            // re-reads the authoritative set.
            waitingAcceptances.removeAll { $0.acceptanceId == result.acceptanceId }
            if let ref = acceptance.counterpartyProfileSummary.photoRef,
               !waitingAcceptances.contains(
                   where: { $0.counterpartyProfileSummary.photoRef == ref }) {
                photoData[ref] = nil
            }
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
        let relation = relationGeneration
        do {
            let result = try await home.api.teamDetail(teamId: teamId)
            guard home.flowGeneration == epoch else {
                throw FormationFailure.unauthenticated
            }
            // A block/leave confirmed while this read was in flight
            // ends the relation; the pre-dissolution detail must
            // not repopulate a surviving detail screen.
            guard relationGeneration == relation else {
                throw FormationFailure.unavailable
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
        // Local-first eviction, same as block: the dissolved team,
        // its condition draft, and its relation photo leave the
        // screen even if the refresh below fails transiently, and
        // a pre-leave refresh snapshot cannot resurrect them.
        let partnerPhotoRef = home?.activeTeams.first(
            where: { $0.teamId == teamId })?.partnerSummary.photoRef
        relationGeneration += 1
        conditionByTeam[teamId] = nil
        conditionLoadedTeams.remove(teamId)
        conditionFailure[teamId] = .unavailable
        conditionSequence[teamId, default: 0] += 1
        home?.evictTeam(teamId: teamId)
        if let partnerPhotoRef, !isPhotoRefLive(partnerPhotoRef) {
            photoData[partnerPhotoRef] = nil
        }
        await home?.refresh()
        return result
    }

    // MARK: Team condition (E1c)

    func hasLoadedCondition(teamId: UUID) -> Bool {
        conditionLoadedTeams.contains(teamId)
    }

    /// Loaded draft, or nil for the unwritten state / not loaded yet
    /// (distinguish with `hasLoadedCondition`).
    func conditionDraft(teamId: UUID) -> FormationConditionDraft? {
        conditionByTeam[teamId]
    }

    /// Server projection read. `applied` stays null until R4 and is
    /// never presented as a matching state. A failure keeps the last
    /// projection next to `conditionFailure`; `unavailable` evicts
    /// the cached draft so an ended relation never reappears stale.
    @discardableResult
    func loadCondition(teamId: UUID) async throws -> FormationConditionDraft? {
        guard let home else { throw FormationFailure.unauthenticated }
        conditionSequence[teamId, default: 0] += 1
        let sequence = conditionSequence[teamId] ?? 0
        let epoch = home.flowGeneration
        do {
            let result = try await home.api.teamCondition(teamId: teamId)
            guard home.flowGeneration == epoch,
                  conditionSequence[teamId] == sequence else {
                throw FormationFailure.unauthenticated
            }
            conditionLoadedTeams.insert(teamId)
            conditionByTeam[teamId] = result.draft
            conditionFailure[teamId] = nil
            return result.draft
        } catch let failure as FormationFailure {
            guard home.flowGeneration == epoch,
                  conditionSequence[teamId] == sequence else { throw failure }
            if failure == .unavailable {
                conditionByTeam[teamId] = nil
                conditionLoadedTeams.remove(teamId)
            }
            conditionFailure[teamId] = failure
            noteSessionFailure(failure, epoch: epoch)
            throw failure
        } catch {
            let failure = FormationFailure(error)
            if home.flowGeneration == epoch,
               conditionSequence[teamId] == sequence {
                conditionFailure[teamId] = failure
                noteSessionFailure(failure, epoch: epoch)
            }
            throw failure
        }
    }

    /// Canonical condition input: exactly what the API sends and what
    /// the journal digest covers (sorted days/hours, trimmed
    /// activities/region, anywhere clears the region code).
    static func canonicalCondition(
        schedule: FormationConditionSchedule, activities: [String],
        regionCode: String?, anywhere: Bool
    ) -> (schedule: FormationConditionSchedule, activities: [String],
          regionCode: String?) {
        let days = schedule.days
            .map { FormationConditionSchedule.Day(
                date: $0.date, hourSlots: $0.hourSlots.sorted()) }
            .sorted { $0.date < $1.date }
        let canonicalSchedule = FormationConditionSchedule(
            timezone: schedule.timezone, days: days)
        // Sorted so re-entering the same set in another order after
        // relaunch still matches the unconfirmed intent's digest.
        let canonicalActivities = activities.map {
            $0.trimmingCharacters(in: .whitespacesAndNewlines)
        }.sorted()
        let region = anywhere ? nil
            : regionCode?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (canonicalSchedule, canonicalActivities,
                region?.isEmpty == true ? nil : region)
    }

    /// Save a new immutable condition version. The author is
    /// auto-approved server-side and the state resets to
    /// `awaiting_peer`; any previous approval loses effect.
    /// `expectedBaseVersion` is the current server version (0 when
    /// unwritten). Fresh submissions must pass the Q2 client minimum
    /// plus the server region/date bounds; a same-payload retry of
    /// an unconfirmed intent bypasses every time-based check so the
    /// receipt replay is never blocked by the clock. When the
    /// pending intent's base version is identified by digest below
    /// the current version, its CAS can no longer apply and the
    /// journal reconciles against the reloaded projection instead
    /// of dispatching.
    @discardableResult
    func saveCondition(teamId: UUID, expectedBaseVersion: Int,
                       schedule: FormationConditionSchedule,
                       activities: [String], regionCode: String?,
                       anywhere: Bool) async throws -> FormationConditionDraft {
        guard let home else { throw FormationFailure.unauthenticated }
        let canonical = Self.canonicalCondition(
            schedule: schedule, activities: activities,
            regionCode: regionCode, anywhere: anywhere)
        let slot = Slot.conditionSave(teamId)
        let journal = MutationJournal(defaults: home.defaults, account: home.accountId)
        var dispatchBase = expectedBaseVersion
        if journal.pendingSlots().contains(slot) {
            var matched: Int?
            for candidate in stride(from: expectedBaseVersion, through: 0, by: -1) {
                let payload = ConditionSavePayload(
                    teamId: teamId, expectedBaseVersion: candidate,
                    schedule: canonical.schedule,
                    activities: canonical.activities,
                    regionCode: canonical.regionCode, anywhere: anywhere)
                if (try? journal.matches(slot, payload)) == true {
                    matched = candidate
                    break
                }
            }
            guard let matched else { throw FormationFlowError.payloadMismatch }
            if matched != expectedBaseVersion {
                // CAS reconciliation: reload proves whether the
                // original dispatch can still apply. A version past
                // the intent's base means it never can (a late commit
                // would conflict), so the journal finishes without a
                // dispatch and the caller shows the latest projection.
                let current = try await loadCondition(teamId: teamId)
                if (current?.version ?? 0) != matched {
                    home.reconcileIntent(slot: slot)
                    syncUnknownSlots()
                    guard let current else {
                        throw FormationFailure.versionConflict
                    }
                    return current
                }
                dispatchBase = matched
            }
        } else {
            // Fresh intent only: Q2 minimum + server bounds. A retry
            // never reaches this gate.
            guard !(anywhere && !(regionCode?
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                    .isEmpty ?? true)),
                  FormationConditionValidation.isSubmittable(
                    schedule: canonical.schedule,
                    activities: canonical.activities,
                    regionCode: canonical.regionCode, anywhere: anywhere),
                  anywhere || canonical.regionCode.map(
                    FormationConditionValidation.isValidRegionCode) == true,
                  FormationConditionValidation.isWithinServerDateRange(
                    schedule: canonical.schedule)
            else { throw FormationClientError.validation }
        }
        let payload = ConditionSavePayload(
            teamId: teamId, expectedBaseVersion: dispatchBase,
            schedule: canonical.schedule, activities: canonical.activities,
            regionCode: canonical.regionCode, anywhere: anywhere)
        do {
            let result = try await run(slot: slot, payload: payload) { api, key in
                try await api.saveTeamCondition(
                    teamId: teamId, expectedBaseVersion: dispatchBase,
                    schedule: canonical.schedule,
                    activities: canonical.activities,
                    regionCode: canonical.regionCode, anywhere: anywhere,
                    idempotencyKey: key)
            }
            conditionLoadedTeams.insert(teamId)
            conditionByTeam[teamId] = result.condition
            conditionFailure[teamId] = nil
            await home.refresh()
            return result.condition
        } catch let failure as FormationFailure where failure == .versionConflict {
            // Show the latest projection; the journal intent (fresh
            // rejection finished it, retry rejection retained it) is
            // never finished by this refresh.
            _ = try? await loadCondition(teamId: teamId)
            throw failure
        }
    }

    /// Explicit peer approve/reject bound to the exact
    /// conditionVersionId + version. Repeating the same terminal
    /// decision is idempotent success server-side (Q7); the opposite
    /// decision is `invalidState`. Approval is not matching start:
    /// `applied` remains null until R4.
    @discardableResult
    func decideCondition(teamId: UUID, draft: FormationConditionDraft,
                         approve: Bool) async throws -> FormationConditionDraft {
        guard let home else { throw FormationFailure.unauthenticated }
        let payload = ConditionDecidePayload(
            teamId: teamId, conditionVersionId: draft.conditionVersionId,
            version: draft.version, decision: approve ? "approve" : "reject")
        do {
            let result = try await run(
                slot: Slot.conditionDecide(draft.conditionVersionId), payload: payload) { api, key in
                try await api.decideTeamCondition(
                    teamId: teamId,
                    conditionVersionId: draft.conditionVersionId,
                    version: draft.version, approve: approve,
                    idempotencyKey: key)
            }
            conditionLoadedTeams.insert(teamId)
            conditionByTeam[teamId] = result.condition
            conditionFailure[teamId] = nil
            await home.refresh()
            return result.condition
        } catch let failure as FormationFailure where failure == .versionConflict {
            _ = try? await loadCondition(teamId: teamId)
            throw failure
        }
    }

    /// Unknown-outcome decide retry identified by journal digest:
    /// only the matching decision is dispatched, so a retry tap can
    /// never turn into the opposite decision. Returns nil when no
    /// pending intent matches this draft (already confirmed, or the
    /// version was superseded before the retry — the slot then stays
    /// fail-closed rather than guessing the old version identity).
    func retryDecideCondition(
        teamId: UUID, draft: FormationConditionDraft
    ) async throws -> FormationConditionDraft? {
        guard let home else { throw FormationFailure.unauthenticated }
        let slot = Slot.conditionDecide(draft.conditionVersionId)
        let journal = MutationJournal(defaults: home.defaults, account: home.accountId)
        for approve in [true, false] {
            let payload = ConditionDecidePayload(
                teamId: teamId, conditionVersionId: draft.conditionVersionId,
                version: draft.version,
                decision: approve ? "approve" : "reject")
            if (try? journal.matches(slot, payload)) == true {
                return try await decideCondition(
                    teamId: teamId, draft: draft, approve: approve)
            }
        }
        clearStaleUnknownMark(slot: slot, journal: journal)
        _ = try? await loadCondition(teamId: teamId)
        return nil
    }

    // MARK: Safety (E1c)

    /// Own block/report lists. Failure keeps the last projection
    /// next to `safetyFailure` instead of fabricating an empty list.
    func refreshSafetyLists() async {
        guard let home else { return }
        safetySequence += 1
        let sequence = safetySequence
        let epoch = home.flowGeneration
        isLoadingSafety = true
        defer {
            if home.flowGeneration == epoch, safetySequence == sequence {
                isLoadingSafety = false
            }
        }
        do {
            let result = try await home.api.safetyBlocksReports()
            guard home.flowGeneration == epoch, safetySequence == sequence
            else { return }
            safetyLists = result
            safetyFailure = nil
        } catch is CancellationError {
            return
        } catch {
            guard home.flowGeneration == epoch, safetySequence == sequence
            else { return }
            let failure = FormationFailure(error)
            safetyFailure = failure
            noteSessionFailure(failure, epoch: epoch)
        }
    }

    /// Unconfirmed safety intents reconstructed from journal slots,
    /// independent of whether the relation row still exists. After
    /// an applied-but-unconfirmed block the team/target row is gone;
    /// without this entry point the intent could never confirm and
    /// a later fresh block of the same target would dispatch under
    /// the preserved key and replay as a silent no-op.
    var pendingSafetyActions: [PendingSafetyAction] {
        guard let home else { return [] }
        return Self.pendingSafetyActions(
            journal: MutationJournal(defaults: home.defaults,
                                     account: home.accountId))
    }

    static func pendingSafetyActions(
        journal: MutationJournal
    ) -> [PendingSafetyAction] {
        journal.pendingSlots().sorted().compactMap { slot in
            let parts = slot.split(separator: ":").map(String.init)
            switch parts.first {
            case "safety_block" where parts.count == 2:
                return UUID(uuidString: parts[1]).map {
                    PendingSafetyAction(kind: .block, targetUserRef: $0,
                                        teamId: nil, slot: slot)
                }
            case "safety_unblock" where parts.count == 2:
                return UUID(uuidString: parts[1]).map {
                    PendingSafetyAction(kind: .unblock, targetUserRef: $0,
                                        teamId: nil, slot: slot)
                }
            case "safety_report_submit" where parts.count == 3:
                guard let target = UUID(uuidString: parts[1]) else { return nil }
                return PendingSafetyAction(
                    kind: .report, targetUserRef: target,
                    teamId: UUID(uuidString: parts[2]), slot: slot)
            case "team_leave" where parts.count == 2:
                guard let team = UUID(uuidString: parts[1]) else { return nil }
                return PendingSafetyAction(kind: .leave, targetUserRef: team,
                                           teamId: team, slot: slot)
            default:
                return nil
            }
        }
    }

    /// Block a server-authorized relation partner (Q5). Success
    /// dissolves the team and terminates pair invitations/waits
    /// server-side; every local relation projection is evicted and
    /// re-read so no stale team, waiting row, inbox destination,
    /// condition, or relation photo survives the block.
    @discardableResult
    func blockUser(targetUserRef: UUID,
                   teamId: UUID? = nil) async throws -> FormationBlock {
        let result = try await run(
            slot: Slot.block(targetUserRef),
            payload: BlockPayload(targetUserRef: targetUserRef)) { api, key in
            try await api.blockUser(targetUserRef: targetUserRef,
                                    idempotencyKey: key)
        }
        guard result.block.state == .blocked else {
            await refreshSafetyLists()
            await home?.refresh()
            return result.block
        }
        // The pending-action retry reconstructs no teamId from the
        // journal slot; resolve the dissolved team from the live
        // projection by partner userRef so its eviction is not
        // skipped on that path.
        let resolvedTeamId = teamId ?? home?.activeTeams.first(
            where: { $0.partnerUserRef == targetUserRef })?.teamId
        relationGeneration += 1
        waitingSequence += 1
        safetySequence += 1
        // Condition cache clears wholesale (like acceptances and
        // photos): when the dissolved teamId could not be resolved
        // locally its draft cannot be singled out either. Other
        // teams simply reload on next entry.
        conditionByTeam = [:]
        conditionLoadedTeams = []
        if let resolvedTeamId {
            conditionFailure[resolvedTeamId] = .unavailable
            conditionSequence[resolvedTeamId, default: 0] += 1
        }
        acceptancesByBatch = [:]
        acceptancesFailure = [:]
        photoData = [:]
        // Waiting rows carry no userRef, so the blocked party's row
        // cannot be singled out: clear the whole set fail-closed.
        // The refresh below restores unrelated waits from the
        // server projection; if it fails, the failure shows next
        // to no rows instead of a stale actionable row.
        waitingAcceptances = []
        waitingFailure = nil
        hasLoadedWaiting = true
        // Evict locally before refreshing: a transient refresh
        // failure must not leave the blocked relation's team, inbox
        // destination, or photo on screen. The refresh then replaces
        // every projection with the server's authoritative set.
        if let resolvedTeamId { home?.evictTeam(teamId: resolvedTeamId) }
        // Partner tombstone regardless of resolution: covers the
        // pending retry during the initial refresh, when no team
        // row is loaded yet to resolve or evict.
        home?.evictPartner(targetUserRef)
        if var lists = safetyLists,
           !lists.blocks.contains(where: { $0.targetUserRef == targetUserRef }) {
            lists = FormationSafetyLists(
                blocks: [FormationBlockedUser(
                    targetUserRef: targetUserRef, nickname: nil,
                    blockedAt: result.block.blockedAt ?? Date())] + lists.blocks,
                reports: lists.reports)
            safetyLists = lists
        }
        await home?.refresh()
        await refreshWaiting()
        await refreshSafetyLists()
        return result.block
    }

    /// Unblock restores nothing: terminated teams, invitations,
    /// waits, and approvals stay terminated, and a later block needs
    /// a new authorized relation. Projections are re-read as-is.
    @discardableResult
    func unblockUser(targetUserRef: UUID) async throws -> FormationBlock {
        let result = try await run(
            slot: Slot.unblock(targetUserRef),
            payload: BlockPayload(targetUserRef: targetUserRef)) { api, key in
            try await api.unblockUser(targetUserRef: targetUserRef,
                                      idempotencyKey: key)
        }
        if result.block.state == .unblocked, let lists = safetyLists {
            safetyLists = FormationSafetyLists(
                blocks: lists.blocks.filter { $0.targetUserRef != targetUserRef },
                reports: lists.reports)
        }
        await refreshSafetyLists()
        await home?.refresh()
        return result.block
    }

    /// Report with the Q1 taxonomy. Independent of block: no
    /// auto-block, no dissolution, no sanction, no notice to the
    /// target. The raw statement is never persisted locally; only
    /// its HMAC journal digest survives an unknown outcome, so a
    /// retry re-enters the identical text.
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
        let payload = ReportPayload(
            targetUserRef: targetUserRef, reason: reason.rawValue,
            teamId: teamId, statement: canonicalStatement)
        let result = try await run(
            slot: Slot.report(targetUserRef, teamId: teamId), payload: payload) { api, key in
            try await api.submitReport(
                targetUserRef: targetUserRef, reason: reason, teamId: teamId,
                statement: canonicalStatement, idempotencyKey: key)
        }
        await refreshSafetyLists()
        return result.report
    }
}
