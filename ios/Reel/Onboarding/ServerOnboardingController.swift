import SwiftUI

enum ServerOnboardingStage: Hashable {
    case loading, login, consent, step(OnboardingStep), demographics, review, ready, restricted, withdrawal

    static func from(_ intent: RegistrationIntent) -> Self {
        let missing = Set(intent.missingItems)
        if missing.contains("CONSENT_REQUIRED") { return .consent }
        if missing.contains("REGION_REQUIRED") { return .step(.region) }
        if missing.contains("NICKNAME_REQUIRED") { return .step(.nickname) }
        if missing.contains("INTRO_REQUIRED") { return .step(.bio) }
        if missing.contains("INTERESTS_REQUIRED") { return .step(.interests) }
        if missing.contains("PHOTO_REQUIRED") { return .step(.face) }
        if !missing.isEmpty { return .loading } // unknown contract: fail closed
        return intent.capability.registrationComplete ? .ready : .review
    }
}

@MainActor
@Observable
final class ServerOnboardingController {
    // This is the same model used by the existing nickname, introduction and
    // interests screens, but its Demo service is intentionally not installed.
    let form = OnboardingModel(service: UnconnectedOnboardingService(), serverDriven: true)
    #if DEBUG
    private let auth: LocalAuthService?
    #endif
    private let session: SessionFoundation?
    var authenticationAvailable: Bool { session != nil }
    private let api: FoundationOnboardingAPI
    private let environment: FoundationAPIEnvironment
    private let transport: FoundationAPIClient.Transport?
    private let defaults: UserDefaults
    /// Server-backed Home store. Normal access exists only while
    /// the server capability says registration is complete and
    /// Formation is allowed; OD-S4-06 restricted-existing access
    /// exists for a registration-complete restricted account and
    /// reaches existing-appointment/inbox/finance surfaces only.
    private(set) var homeStore: FormationHomeStore?
    /// Q6 safety store for a registration-complete restricted/
    /// underage account (block/report/lists/leave). It coexists
    /// with a restricted-existing home store; a normal account
    /// never keeps the restricted surface, and underage or
    /// deletion-pending accounts get no home store at all.
    private(set) var safetyStore: RestrictedSafetyStore?
    /// Deep-link invite token held in memory only until Home is
    /// ready; consumed once, cleared on logout/account switch, and
    /// never persisted or logged (contract §5).
    private(set) var pendingInviteToken: String?

    func queueInviteToken(from url: URL) {
        guard let token = InviteToken.extract(from: url) else { return }
        pendingInviteToken = token
    }

    func consumePendingInviteToken() { pendingInviteToken = nil }

    private(set) var stage: ServerOnboardingStage = .loading
    private(set) var intent: RegistrationIntent?
    private(set) var status: AccountStatus?
    private(set) var busy = false
    private(set) var photoBytes: Data?
    private(set) var message: String?
    private var account: UUID?
    private(set) var generation = UUID()
    private var operation: Task<Void, Never>?
    private var pendingBytes: Data?
    private var pendingID: UUID?
    var hasUnconfirmedPhoto: Bool { pendingBytes != nil || pendingID != nil }
    private var pendingHomeSessionFailure: FormationFailure?
    private var withdrawalChallenge: UUID?
    private var withdrawalKey: UUID?
    private var photoCacheID: UUID?

    init(environment: FoundationAPIEnvironment, transport: FoundationAPIClient.Transport? = nil,
         store: (any SessionStore)? = nil, defaults: UserDefaults = .standard) throws {
        #if DEBUG
        if environment.baseURL.scheme == "http" {
            let local = try LocalAuthService(environment: environment, transport: transport ?? FoundationAPIClient.defaultTransport)
            auth = local
            session = SessionFoundation(auth: local, store: store ?? KeychainSessionStore(service: "app.reel.foundation.local.55321"), clearAccountCache: {})
        } else {
            auth = nil
            session = nil
        }
        #else
        guard environment.baseURL.scheme == "https" else { throw SessionFailure.configuration }
        session = nil
        #endif
        self.api = FoundationOnboardingAPI(client: FoundationAPIClient(environment: environment, transport: transport))
        self.environment = environment
        self.transport = transport
        self.defaults = defaults
        form.serverAdvance = { [weak self] step in self?.saveStep(step) }
    }

    private func check(_ epoch: UUID) throws {
        try Task.checkCancellation()
        guard epoch == generation else { throw SessionFailure.sessionChanged }
    }

    private func token(_ epoch: UUID) async throws -> String {
        try check(epoch)
        guard let session else { throw SessionFailure.configuration }
        let token = try await session.accessToken()
        try check(epoch)
        return token
    }

    private func read<T: Decodable>(_ rpc: String, _ type: T.Type, _ epoch: UUID) async throws -> T {
        let value = try await api.read(rpc, token: token(epoch), as: type)
        try check(epoch)
        return value
    }

    private func write<B: Encodable,T: Decodable>(_ rpc: String, _ body: B, _ type: T.Type, _ epoch: UUID,
                                                  slot: String? = nil) async throws -> T {
        try check(epoch)
        guard let account else { throw SessionFailure.authentication }
        let journal = MutationJournal(defaults: defaults, account: account)
        let slot = slot ?? rpc
        // Same account+slot dispatch exclusion as the Formation
        // runner: a cancelled-but-still-running write from a dead
        // session must not dispatch concurrently with its retry
        // after re-login (journal finish + lost response would
        // otherwise allow a new-key duplicate).
        let dispatchOwner = UUID()
        guard MutationDispatchRegistry.acquire(
            account: account, slot: slot, owner: dispatchOwner)
        else { throw FormationFailure.invalidState }
        defer {
            MutationDispatchRegistry.release(
                account: account, slot: slot, owner: dispatchOwner)
        }
        // A changed payload under an unfinished slot throws here and
        // nothing is dispatched (Owner Decision B).
        let intent = try journal.intent(slot, body)
        let key = intent.key
        do {
            let response = try await api.mutate(rpc, body: body, token: token(epoch), key: key, as: type)
            // Confirmed success finishes exactly this intent even if
            // the session ended mid-request; the result is still
            // discarded by the epoch check below.
            journal.finish(slot, ifKey: key)
            try check(epoch)
            return response
        } catch {
            // Only a confirmed rejection of a FRESH intent finishes
            // it, so a corrected payload may proceed under a new key;
            // conditional removal protects a newer intent journaled
            // after re-login. A retry of an unfinished intent that
            // fails — capability, state, version, validation, or
            // reauthentication checks can precede the server receipt
            // lookup — proves nothing about the original dispatch and
            // keeps the preserved key, as do auth/configuration/
            // rate-limit failures and unknown outcomes (transport
            // loss, 5xx, provider unavailable, cancellation). The
            // intent then ends on a successful same-payload replay or
            // the RPC-specific reconciliation in
            // `reconcileOnboardingJournal`.
            if FormationFailure(error).finishesJournalIntent(
                isRetryOfUnfinishedIntent: intent.isRetryOfUnfinishedIntent) {
                journal.finish(slot, ifKey: key)
            }
            throw error
        }
    }

    private func route(_ value: ServerOnboardingStage) {
        stage = value
        if case .step(let step) = value { form.path = [step] } else { form.path = [] }
    }

    /// Clears screen state, projections, and photo caches for logout,
    /// account switch, revocation, or restriction. The account's
    /// mutation journal is preserved (Owner Decision B) and stays
    /// invisible to any other account; it is erased only when the
    /// account itself is deleted.
    private func clearScreen(eraseJournalForAccountDeletion: Bool = false,
                             preserveInviteToken: Bool = false) {
        // A deep-link token queued before login must survive that
        // login (contract §4.2: explicit accept after signup/login);
        // logout, restriction, and account switch still drop it.
        if !preserveInviteToken { pendingInviteToken = nil }
        pendingHomeSessionFailure = nil
        homeStore?.purge()
        homeStore = nil
        // A restricted entry that bound the domain accountId lets a
        // confirmed deletion erase that account's journal even when
        // the general account binding was already cleared.
        let journalAccount = account ?? safetyStore?.accountId
        safetyStore?.purge()
        safetyStore = nil
        if eraseJournalForAccountDeletion, let account = journalAccount {
            MutationJournal(defaults: defaults, account: account).eraseForAccountDeletion()
            // Legacy pre-.016 waiting batch cache: never read any
            // more (server projection restores), erased with the
            // account so no stale IDs outlive it.
            defaults.removeObject(
                forKey: "reel.foundation.waiting." + account.uuidString)
        }
        account = nil
        intent = nil
        status = nil
        photoBytes = nil
        photoCacheID = nil
        pendingBytes = nil
        pendingID = nil
        withdrawalChallenge = nil
        withdrawalKey = nil
        form.nickname = ""
        form.bio = ""
        form.setRegionName("")
        form.interests = []
        form.photo = nil
        form.verifiedPhoto = nil
        form.gender = nil
        form.verifiedAge = nil
        form.isRegistered = false
        form.hasConsented = false
        form.path = []
    }

    // All work is serialized per account. An epoch check precedes *every*
    // response application, including after an uncooperative transport.
    private func run(reconcile: Bool = true, _ action: @escaping @MainActor (UUID) async throws -> Void) {
        guard !busy else { return }
        busy = true
        message = nil
        let epoch = generation
        operation = Task {
            defer {
                if generation == epoch {
                    busy = false; operation = nil
                    processPendingHomeSessionFailure()
                }
            }
            do { try await action(epoch) }
            catch {
                guard generation == epoch, !Task.isCancelled else { return }
                let detail = Self.safeMessage(error)
                let beforeStage = stage
                var preserveDraft = error is MutationJournalError
                switch error as? FoundationAPIError {
                case .transientTransport, .transport, .server("VALIDATION_FAILED", 422),
                     .server("PROVIDER_UNAVAILABLE", 503), .server("RATE_LIMITED", 429),
                     .retryAfter(_, _, _):
                    preserveDraft = true
                default: break
                }
                let beforeRevision = intent?.profile.revision
                let draftName = form.nickname, draftBio = form.bio, draftRegion = form.region, draftInterests = form.interests
                if reconcile {
                    do {
                        try await reload(epoch)
                        // If an unconfirmed profile save did not change server
                        // revision, keep its draft so an explicit retry uses
                        // the same payload and UUID. Conflicts show server data.
                        if case .step(let step) = beforeStage,
                           [.nickname, .bio, .region, .interests].contains(step),
                           preserveDraft,
                           intent?.profile.revision == beforeRevision, intent != nil {
                            route(beforeStage)
                            form.nickname = draftName
                            form.bio = draftBio
                            form.setRegionName(draftRegion)
                            form.interests = draftInterests
                        }
                    }
                    catch {
                        guard generation == epoch else { return }
                        // No previously displayed capability or cached image
                        // is trusted after a failed authoritative refresh.
                        intent = nil
                        photoBytes = nil
                        photoCacheID = nil
                        form.photo = nil
                        route(.loading)
                        if (error as? SessionFailure) == .authentication {
                            clearScreen()
                            route(.login)
                        }
                    }
                }
                guard generation == epoch else { return }
                message = detail
            }
        }
    }

    func restore() {
        guard let session else { route(.login); return }
        run(reconcile: false) { epoch in
            do {
                guard let context = try await session.restoreContext() else {
                    try self.check(epoch); self.route(.login); return
                }
                try self.check(epoch)
                try await self.reload(epoch, context: context)
            } catch {
                try self.check(epoch)
                if (error as? SessionFailure) == .authentication { self.clearScreen(); self.route(.login) }
                throw error
            }
        }
    }

    #if DEBUG
    func signIn(email: String, password: String) {
        guard let auth, let session, !busy, email.lowercased().hasSuffix("@example.invalid") else { return }
        generation = UUID()
        clearScreen(preserveInviteToken: true)
        route(.loading)
        run(reconcile: false) { epoch in
            do {
                let context = try await session.startContext { try await auth.signIn(email: email, password: password) }
                try self.check(epoch)
                try await self.reload(epoch, context: context)
            } catch {
                try self.check(epoch)
                self.route(.login)
                throw error
            }
        }
    }

    #endif

    func signOut() {
        operation?.cancel()
        generation = UUID()
        busy = false
        clearScreen()
        route(.loading)
        run(reconcile: false) { epoch in
            defer { if self.generation == epoch { self.route(.login) } }
            try await self.session?.logout()
            try self.check(epoch)
        }
    }

    func refresh() { run { epoch in try await self.reload(epoch) } }

    private func reload(_ epoch: UUID, context supplied: AuthenticatedContext? = nil) async throws {
        guard let session else { throw SessionFailure.configuration }
        let context: AuthenticatedContext
        if let supplied { context = supplied } else { context = try await session.context() }
        try check(epoch)
        switch context {
        case .restricted(let minimal, let capability):
            // Restriction alone preserves the journal (restricted
            // accounts keep safety/leave retries, Q6); a confirmed
            // deletion request is terminal and erases it when the
            // account is known in this controller.
            clearScreen(eraseJournalForAccountDeletion:
                minimal.deletionRequested || minimal.accountState == "deletion_pending")
            status = minimal
            await syncSafetyStore(status: minimal, capability: capability,
                                  epoch: epoch)
            await syncRestrictedHomeStore(status: minimal,
                                          capability: capability,
                                          epoch: epoch)
            try check(epoch)
            route(.restricted)
        case .normal(let capability):
            guard capability.accountState == "normal", capability.profileAllowed else { throw SessionFailure.authentication }
            safetyStore?.purge()
            safetyStore = nil
            if account != nil, account != capability.accountId { clearScreen() }
            account = capability.accountId
            let catalog = try await read("interest_catalog", [String].self, epoch)
            guard catalog.count == 178, Set(catalog) == Set(InterestCategory.all.flatMap(\.items)) else {
                throw FoundationAPIError.invalidResponse
            }
            // The intent is an atomic server projection and wins over earlier
            // reads. Explicit consent/profile endpoint reads also validate DTOs.
            _ = try await read("policy_consent_get", [OnboardingPolicy].self, epoch)
            _ = try await read("profile_get", FoundationProfile.self, epoch)
            let value = try await read("registration_intent_get", RegistrationIntent.self, epoch)
            guard value.capability.accountId == capability.accountId, value.capability.profileAllowed,
                  value.capability.accountState == "normal" else { throw SessionFailure.authentication }
            let p = value.profile
            intent = value
            reconcileOnboardingJournal(consents: value.consents)
            form.nickname = p.nickname ?? ""
            form.bio = p.intro ?? ""
            form.setRegionName(p.region ?? "")
            form.interests = Set(p.interestIds)
            if pendingID != nil, pendingID != p.pendingPhotoId { pendingBytes = nil }
            pendingID = p.pendingPhotoId
            if p.photoId != photoCacheID {
                photoBytes = nil
                form.photo = nil
                photoCacheID = nil
            }
            if let id = p.photoId, photoCacheID != id {
                let bytes = try await api.client.profilePhoto(id, bearer: token(epoch))
                try check(epoch)
                guard let image = UIImage(data: bytes) else { throw FoundationAPIError.invalidResponse }
                photoBytes = bytes
                form.photo = image
                photoCacheID = id
            }
            await syncHomeStore(capability: value.capability, epoch: epoch)
            try check(epoch)
            route(ServerOnboardingStage.from(value))
        }
    }

    /// Server-projection reconciliation for onboarding slots, only
    /// where the server contract proves a late original commit cannot
    /// duplicate or overwrite a newer intent. Reload is serialized
    /// with writes by `busy`, but that only ends the client-side
    /// attempt: an unknown-outcome request may still commit after
    /// the projection read, so the projection alone is not proof.
    /// - `profile_save` carries an expected-revision CAS, so a
    ///   superseding save can never duplicate the original effect
    ///   (whichever commits first moves the revision; the other
    ///   conflicts). The fresh projection is the current revision.
    /// - A consent intent whose payload matches neither granted
    ///   value at the policy's CURRENT version was recorded against
    ///   a superseded version: the server rejects stale versions
    ///   before receipt lookup and effect, and current consent state
    ///   is version-scoped, so that intent can neither apply now nor
    ///   change current state. Finishing it prevents a permanent
    ///   payload-mismatch deadlock after a version bump.
    /// - Current-version consent and candidate-photo disclosure are
    ///   state sets without CAS: a late original commit could
    ///   overwrite a newer opposite set, so they are NOT finished
    ///   here. They end on the user's explicit same-payload retry
    ///   (receipt replay), which `saveConsents`/`setDisclosure`
    ///   dispatch even when the value already matches the projection.
    /// Photo reserve/commit/delete payloads are reconstructible from
    /// the projection and keep their same-key retry instead.
    private func reconcileOnboardingJournal(consents: [OnboardingPolicy]) {
        guard let account else { return }
        let journal = MutationJournal(defaults: defaults, account: account)
        journal.finish("profile_save")
        let pending = journal.pendingSlots()
        for policy in consents where pending.contains("consent:" + policy.id) {
            let candidates = [true, false].map {
                FoundationOnboardingAPI.Consent(
                    p_policy_id: policy.id, p_version: policy.version, p_granted: $0)
            }
            // Fail closed: a journal that cannot be checked (corrupt
            // or HMAC key missing) keeps the intent untouched.
            var confirmable = false
            var checkFailed = false
            for candidate in candidates {
                do {
                    if try journal.matches("consent:" + policy.id, candidate) {
                        confirmable = true
                    }
                } catch { checkFailed = true }
            }
            if !confirmable, !checkFailed {
                journal.finish("consent:" + policy.id)
            }
        }
    }

    /// 가입 완료 + formationAllowed일 때만 서버 Home을 연다. PASS·얼굴
    /// 미완료는 Formation을 막지 않는다(매칭 게이트). 제한·미완료·철회
    /// 상태에서는 Home 스토어를 만들지 않고 기존 경로를 유지한다.
    private func syncHomeStore(capability: IdentityCapability, epoch: UUID) async {
        guard capability.registrationComplete, capability.formationAllowed,
              capability.accountState == "normal", let account else {
            homeStore?.purge()
            homeStore = nil
            return
        }
        guard let session else { return }
        let sessionEpoch = await session.currentGeneration()
        guard epoch == generation else { return }
        // Reauthentication rotates the session generation; a store
        // bound to the old one would fail every call as unauthenticated
        // and force a logout of a valid session. Recreate it (the
        // account-scoped journal is preserved).
        if homeStore?.accountId == account,
           homeStore?.sessionGeneration == sessionEpoch,
           homeStore?.access == .normal { return }
        homeStore?.purge()
        let api = FormationAPI(
            client: FoundationAPIClient(environment: environment, transport: transport),
            tokenProvider: { try await session.accessToken(generation: sessionEpoch) })
        homeStore = FormationHomeStore(api: api, accountId: account, defaults: defaults,
                                       sessionGeneration: sessionEpoch)
    }

    /// OD-S4-06 gate: a registration-complete restricted account
    /// (never underage/deletion-pending/registration-incomplete)
    /// gets a restricted-existing home store bound to the domain
    /// accountId from `identity_context`, alongside the safety
    /// store. The server remains the policy authority; this store
    /// only hydrates the inbox and existing-obligation screens.
    private func syncRestrictedHomeStore(status: AccountStatus,
                                         capability: IdentityCapability?,
                                         epoch: UUID) async {
        guard let capability,
              capability.registrationComplete,
              capability.accountState == "restricted",
              status.accountState == "restricted",
              !status.deletionRequested else {
            homeStore?.purge()
            homeStore = nil
            return
        }
        guard let session else { return }
        let sessionEpoch = await session.currentGeneration()
        guard epoch == generation else { return }
        if homeStore?.accountId == capability.accountId,
           homeStore?.sessionGeneration == sessionEpoch,
           homeStore?.access == .restrictedExisting { return }
        homeStore?.purge()
        let api = FormationAPI(
            client: FoundationAPIClient(environment: environment, transport: transport),
            tokenProvider: { try await session.accessToken(generation: sessionEpoch) })
        homeStore = FormationHomeStore(
            api: api, accountId: capability.accountId, defaults: defaults,
            sessionGeneration: sessionEpoch, access: .restrictedExisting)
    }

    /// Q6 gate, mirroring the server `formation_require_safety`
    /// predicate: live session, registration complete, account
    /// state restricted/underage, domain accountId bound from
    /// `identity_context`. Deletion-pending, registration-
    /// incomplete, revoked, and state-mismatched contexts get no
    /// safety store and keep the existing restricted guidance,
    /// logout, and withdrawal paths.
    private func syncSafetyStore(status: AccountStatus,
                                 capability: IdentityCapability?,
                                 epoch: UUID) async {
        guard let capability,
              capability.registrationComplete,
              capability.accountState == status.accountState,
              ["restricted", "underage"].contains(status.accountState),
              !status.deletionRequested else {
            safetyStore?.purge()
            safetyStore = nil
            return
        }
        guard let session else { return }
        let sessionEpoch = await session.currentGeneration()
        guard epoch == generation else { return }
        if safetyStore?.accountId == capability.accountId,
           safetyStore?.sessionGeneration == sessionEpoch { return }
        safetyStore?.purge()
        let api = FormationAPI(
            client: FoundationAPIClient(environment: environment, transport: transport),
            tokenProvider: { try await session.accessToken(generation: sessionEpoch) })
        safetyStore = RestrictedSafetyStore(
            api: api, accountId: capability.accountId, defaults: defaults,
            sessionGeneration: sessionEpoch)
    }

    func handleSafetySessionFailure(_ failure: FormationFailure) {
        switch failure {
        case .unauthenticated: signOut()
        case .registrationIncomplete, .accountRestricted: refresh()
        default: break
        }
    }

    func handleHomeSessionFailure(_ failure: FormationFailure) {
        // A failure raised while editing/withdrawal is in progress, or
        // while another operation holds `busy`, must not be dropped:
        // onChange will not refire for the same value. Queue it and
        // process it when Home is visible and idle again.
        guard (stage == .ready || stage == .restricted),
              homeStore != nil, !busy else {
            pendingHomeSessionFailure = failure
            return
        }
        pendingHomeSessionFailure = nil
        switch failure {
        case .unauthenticated: signOut()
        case .accountRestricted:
            // Expected state for a restricted-existing store;
            // only a normal store routes back through refresh.
            if homeStore?.access == .normal { refresh() }
        case .registrationIncomplete: refresh()
        default: break
        }
    }

    func processPendingHomeSessionFailure() {
        guard let failure = pendingHomeSessionFailure,
              homeStore?.sessionFailure == failure else {
            pendingHomeSessionFailure = nil
            return
        }
        handleHomeSessionFailure(failure)
    }

    var unconfirmedConsentIDs: Set<String> {
        guard let account, let policies = intent?.consents else { return [] }
        let slots = MutationJournal(defaults: defaults, account: account).pendingSlots()
        return Set(policies.filter { slots.contains("consent:" + $0.id) }.map(\.id))
    }

    func unconfirmedConsentValue(_ policy: OnboardingPolicy) -> Bool? {
        guard let account, intent?.consents.contains(policy) == true else { return nil }
        let journal = MutationJournal(defaults: defaults, account: account)
        for granted in [true, false] {
            let body = FoundationOnboardingAPI.Consent(
                p_policy_id: policy.id, p_version: policy.version, p_granted: granted)
            if (try? journal.matches("consent:" + policy.id, body)) == true { return granted }
        }
        return nil
    }

    func confirmUnconfirmedConsent(_ policy: OnboardingPolicy, granted: Bool) {
        guard unconfirmedConsentValue(policy) == granted else {
            message = "이전 동의 요청을 확인하지 못했어요. 다시 확인해 주세요."
            return
        }
        let body = FoundationOnboardingAPI.Consent(
            p_policy_id: policy.id, p_version: policy.version, p_granted: granted)
        run { epoch in
            try await self.recordConsent(body, epoch)
            try await self.reload(epoch)
        }
    }

    private func recordConsent(_ body: FoundationOnboardingAPI.Consent, _ epoch: UUID) async throws {
        let result = try await write("policy_consent_record", body, FoundationOnboardingAPI.Recorded.self,
                                     epoch, slot: "consent:" + body.p_policy_id)
        guard result.recorded else { throw FoundationAPIError.invalidResponse }
    }

    func saveConsents(_ selected: Set<String>) {
        guard let policies = intent?.consents, !policies.isEmpty, policies.filter(\.required).allSatisfy({ selected.contains($0.id) }) else { return }
        run { epoch in
            // An unfinished consent intent is confirmed by explicitly
            // re-submitting its value (receipt replay), so a pending
            // slot dispatches even when it already matches the
            // projection; without this the intent could never finish.
            let pending = self.account.map {
                MutationJournal(defaults: self.defaults, account: $0).pendingSlots()
            } ?? []
            for policy in policies {
                let granted = selected.contains(policy.id)
                if granted == policy.granted, !pending.contains("consent:" + policy.id) { continue }
                let body = FoundationOnboardingAPI.Consent(p_policy_id: policy.id, p_version: policy.version, p_granted: granted)
                try await self.recordConsent(body, epoch)
            }
            try await self.reload(epoch)
        }
    }

    func saveStep(_ step: OnboardingStep?) {
        guard let step, stage == .step(step) else { return }
        let patch: FoundationProfilePatch
        switch step {
        case .region: patch = FoundationProfilePatch(region: form.region)
        case .nickname: patch = FoundationProfilePatch(nickname: form.nickname)
        case .bio: patch = FoundationProfilePatch(intro: form.bio)
        case .interests: patch = FoundationProfilePatch(interestIds: form.interests.sorted())
        default: return
        }
        save(patch)
    }

    func save(_ patch: FoundationProfilePatch) {
        guard let revision = intent?.profile.revision else { return }
        run { epoch in
            let body = FoundationOnboardingAPI.Save(p_patch: patch, p_revision: revision)
            _ = try await self.write("profile_save", body, FoundationOnboardingAPI.Revision.self, epoch)
            try await self.reload(epoch)
        }
    }

    func edit(_ target: ServerOnboardingStage) {
        guard !busy, intent != nil else { return }
        message = nil
        route(target)
    }

    var canChangePhoto: Bool { intent?.capability.faceStatus == "not_started" }

    func upload(_ image: UIImage) {
        guard !busy, canChangePhoto, stage == .step(.face) else { return }
        do {
            let png = try ProfilePNG.encode(image)
            guard pendingID == nil || pendingBytes == png else {
                message = "먼저 중단된 사진을 취소해 주세요."
                return
            }
            pendingBytes = png
            uploadPending()
        } catch { message = Self.safeMessage(error) }
    }

    func uploadPending() {
        guard canChangePhoto, hasUnconfirmedPhoto else { return }
        run { epoch in
            if self.pendingID == nil {
                let reserved = try await self.write("profile_photo_reserve", FoundationOnboardingAPI.Empty(), FoundationOnboardingAPI.Reserved.self, epoch)
                self.pendingID = reserved.photoId
            }
            guard let id = self.pendingID else { throw FoundationAPIError.invalidResponse }
            if let bytes = self.pendingBytes { _ = try await self.api.client.profilePhoto(id, bearer: self.token(epoch), png: bytes) }
            try self.check(epoch)
            // With no local bytes (restart), commit only succeeds if the
            // previous upload really reached attested Storage.
            let result = try await self.write("profile_photo_commit", FoundationOnboardingAPI.PhotoID(p_photo_id: id), FoundationOnboardingAPI.Committed.self, epoch)
            guard result.committed else { throw FoundationAPIError.invalidResponse }
            self.pendingBytes = nil
            self.pendingID = nil
            try await self.reload(epoch)
        }
    }

    func cancelUnconfirmedPhoto() {
        guard canChangePhoto, hasUnconfirmedPhoto else { return }
        run { epoch in
            // An ambiguous reserve may already exist on the server. Requery
            // first and retire it before allowing a different image.
            try await self.reload(epoch)
            guard let account = self.account else { throw SessionFailure.authentication }
            if let id = self.pendingID {
                let result = try await self.write("profile_photo_delete", FoundationOnboardingAPI.PhotoID(p_photo_id: id),
                                                  FoundationOnboardingAPI.Deleted.self, epoch)
                guard result.deleted else { throw FoundationAPIError.invalidResponse }
            }
            MutationJournal(defaults: self.defaults, account: account).finish("profile_photo_reserve")
            self.pendingID = nil
            self.pendingBytes = nil
            try await self.reload(epoch)
            if self.intent != nil { self.route(.step(.face)) }
        }
    }

    func deletePhoto(_ id: UUID) {
        guard canChangePhoto, id == intent?.profile.photoId else { return }
        run { epoch in
            let result = try await self.write("profile_photo_delete", FoundationOnboardingAPI.PhotoID(p_photo_id: id), FoundationOnboardingAPI.Deleted.self, epoch)
            guard result.deleted else { throw FoundationAPIError.invalidResponse }
            if self.pendingID == id { self.pendingID = nil; self.pendingBytes = nil }
            try await self.reload(epoch)
        }
    }

    func setDisclosure(_ enabled: Bool) {
        run { epoch in
            _ = try await self.write("candidate_photo_disclosure_set", FoundationOnboardingAPI.Setting(p_enabled: enabled), IdentityCapability.self, epoch)
            try await self.reload(epoch)
        }
    }

    /// An unfinished disclosure intent survives reload (state set
    /// without CAS), and the projection-bound toggle cannot re-submit
    /// the same value, so the UI must offer explicit confirmation of
    /// the previous setting before the toggle can change it.
    var hasUnconfirmedDisclosure: Bool {
        guard let account else { return false }
        return MutationJournal(defaults: defaults, account: account)
            .pendingSlots().contains("candidate_photo_disclosure_set")
    }

    /// Explicit same-payload retry of the pending disclosure intent:
    /// the pending value is identified by digest candidate matching
    /// (the payload itself is never stored), then re-submitted under
    /// the original key so a committed original replays its receipt
    /// instead of applying twice.
    func confirmUnconfirmedDisclosure() {
        guard let account else { return }
        let journal = MutationJournal(defaults: defaults, account: account)
        for candidate in [true, false]
        where (try? journal.matches("candidate_photo_disclosure_set",
                                    FoundationOnboardingAPI.Setting(p_enabled: candidate))) == true {
            setDisclosure(candidate)
            return
        }
    }

    func complete() {
        guard intent?.missingItems.isEmpty == true else { return }
        run { epoch in
            let capability = try await self.write("registration_complete", FoundationOnboardingAPI.Empty(), IdentityCapability.self, epoch)
            guard capability.registrationComplete else { throw FoundationAPIError.invalidResponse }
            try await self.reload(epoch)
        }
    }

    func prepareWithdrawal() {
        run { epoch in
            let prepared = try await self.read("account_deletion_prepare", DeletionPreparation.self, epoch)
            if prepared.deletionRequested == true { try await self.reload(epoch); return }
            guard let id = prepared.challengeId, prepared.reauthenticationRequired == true else { throw FoundationAPIError.invalidResponse }
            self.withdrawalChallenge = id
            self.withdrawalKey = UUID()
            self.route(.withdrawal)
        }
    }

    #if DEBUG
    func withdraw(email: String, password: String) {
        guard let auth, let session, stage == .withdrawal, email.lowercased().hasSuffix("@example.invalid"), let challenge = withdrawalChallenge, let key = withdrawalKey else { return }
        run(reconcile: false) { epoch in
            try await session.reauthenticate { try await auth.signIn(email: email, password: password) }
            try self.check(epoch)
            let result: AccountStatus
            var freshStatusSession = false
            do {
                result = try await self.api.mutate("account_deletion_request", body: FoundationOnboardingAPI.Challenge(p_challenge_id: challenge),
                                                   token: self.token(epoch), key: key, as: AccountStatus.self)
            } catch {
                try self.check(epoch)
                // A lost success response also revokes the reauthenticated
                // session. A new same-subject sign-in can read minimal status.
                // Preserve challenge and UUID when the request is not confirmed.
                do {
                    try await session.reauthenticate { try await auth.signIn(email: email, password: password) }
                    try self.check(epoch)
                    let status = try await self.read("account_status_get", AccountStatus.self, epoch)
                    guard status.deletionRequested else { throw FoundationAPIError.invalidResponse }
                    result = status
                    freshStatusSession = true
                } catch { throw error }
            }
            try self.check(epoch)
            guard result.deletionRequested, result.accountState == "deletion_pending" else { throw FoundationAPIError.invalidResponse }
            self.clearScreen(eraseJournalForAccountDeletion: true)
            self.status = result
            self.route(.restricted)
            if freshStatusSession { try await session.logout() }
            else { try await session.clearAfterWithdrawal() }
        }
    }

    #endif

    static func safeMessage(_ error: Error) -> String {
        if let failure = error as? SessionFailure {
            switch failure {
            case .authentication: return "로그인 정보를 확인하고 다시 시도해 주세요."
            case .configuration: return "로그인 서비스가 연결되지 않았어요."
            case .storage, .storageAndRevocation: return "기기의 로그인 정보를 처리하지 못했어요. 다시 시도해 주세요."
            default: break
            }
        }
        if error is MutationJournalError {
            return "이전 요청의 결과를 먼저 확인해 주세요."
        }
        switch error as? FoundationAPIError {
        case .retryAfter(_, _, _), .server("RATE_LIMITED", _), .server("INVITE_RESEND_TOO_SOON", _):
            return "잠시 후 다시 시도해 주세요."
        case .server("ACCOUNT_RESTRICTED", _): return "계정 이용이 제한됐어요."
        case .server("REGISTRATION_INCOMPLETE", _): return "가입을 먼저 마쳐 주세요."
        case .server("CONSENT_VERSION_STALE", _): return "동의 문서 버전이 바뀌었어요. 다시 확인해 주세요."
        case .server("VERSION_CONFLICT", _): return "다른 변경이 있어 최신 프로필을 불러왔어요. 내용을 확인하고 다시 저장해 주세요."
        case .server("VALIDATION_FAILED", _): return "입력값 또는 사진 형식을 확인해 주세요."
        case .server("INVALID_STATE", _): return "진행 중인 요청을 확인하고 다시 시도해 주세요."
        case .server("PHOTO_REAUTH_REQUIRED", _): return "사진 변경에는 재인증이 필요해요. 아직 연결되지 않았어요."
        case .server("REAUTHENTICATION_REQUIRED", _): return "같은 계정으로 다시 로그인해 주세요."
        case .server("DEMOGRAPHICS_CHANGE_PENDING", _): return "현재 나이·성별 변경은 지원하지 않아요."
        default: return "요청을 확인하지 못했어요. 연결을 확인하고 다시 시도해 주세요."
        }
    }
}

#if DEBUG
typealias LocalOnboardingController = ServerOnboardingController
typealias LocalOnboardingStage = ServerOnboardingStage
typealias LocalMutationJournal = MutationJournal
#endif
