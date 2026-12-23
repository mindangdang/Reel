import Foundation
import Security

// These are Auth credentials, not a trusted user/account authorization claim.
// Never log, expose in UI, or copy into UserDefaults.
struct AuthSession: Codable, Equatable, Sendable {
    let accessToken: String
    let refreshToken: String
    let authUserID: UUID
    let expiresAt: Date
}

struct IdentityCapability: Codable, Equatable, Sendable {
    let accountId: UUID
    let authTier: String
    let registrationComplete: Bool
    let passStatus: String
    let faceStatus: String
    let accountState: String
    let profileAllowed: Bool
    let formationAllowed: Bool
    let matchingEligible: Bool
    let missingItems: [String]
}

struct AccountStatus: Codable, Equatable, Sendable {
    let accountState: String
    let deletionRequestId: UUID?
    let deletionRequested: Bool
}

enum AuthenticatedContext: Equatable, Sendable {
    case normal(IdentityCapability)
    /// Restricted/underage/deletion-pending. The capability is the
    /// server `identity_context` projection when it is still
    /// readable: it carries the domain `accountId` (never the Auth
    /// user UUID) that the Q6 safety surface binds its journal
    /// namespace to. It is nil when the guard is revoked
    /// (deletion-pending), where safety access is denied anyway.
    /// Carrying the capability never restores general Formation:
    /// `formationAllowed` stays false and `capability()` still
    /// throws for this case.
    case restricted(AccountStatus, IdentityCapability?)

    func capability() throws -> IdentityCapability {
        guard case let .normal(value) = self else { throw SessionFailure.authentication }
        return value
    }
}

enum SessionFailure: Error, Equatable {
    case authentication, network, invalidResponse, storage, storageAndRevocation, sessionChanged, configuration
}

// Production providers are deliberately absent. Each adapter must obtain real
// Auth credentials and validate the server's capability; no local JWT decoding
// is used to authorize. R1-C wires this into the UI; R8 supplies real sign-in.
protocol AuthService: Sendable {
    func refresh(_ session: AuthSession) async throws -> AuthSession
    func capability(_ session: AuthSession, createIfNeeded: Bool) async throws -> IdentityCapability
    func logout(_ session: AuthSession) async throws
    func context(_ session: AuthSession, createIfNeeded: Bool) async throws -> AuthenticatedContext
}

extension AuthService {
    func context(_ session: AuthSession, createIfNeeded: Bool) async throws -> AuthenticatedContext {
        .normal(try await capability(session, createIfNeeded: createIfNeeded))
    }
}

protocol SessionStore: Sendable {
    func load() throws -> AuthSession?
    func save(_ session: AuthSession) throws
    func clear() throws
}

struct KeychainSessionStore: SessionStore {
    // Namespace is fixed by the composition root per environment; never use
    // an Expo service name or share the local and production namespaces.
    let service: String
    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: service, kSecAttrAccount as String: "auth-session"]
    }

    // Keep the public error contract and redact all credentials. A Debug-only
    // status code identifies the Security.framework boundary in simulator CI.
    private func storageFailure(_ operation: StaticString, status: OSStatus) -> SessionFailure {
        #if DEBUG
        NSLog("Session Keychain %@ failed (OSStatus %d)", String(describing: operation), status)
        #endif
        return .storage
    }

    func load() throws -> AuthSession? {
        var request = query
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne
        var value: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &value)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw storageFailure("read", status: status) }
        guard let data = value as? Data else { throw SessionFailure.storage }
        do { return try JSONDecoder().decode(AuthSession.self, from: data) }
        catch { throw SessionFailure.storage }
    }

    func save(_ session: AuthSession) throws {
        let data: Data
        do { data = try JSONEncoder().encode(session) } catch { throw SessionFailure.storage }
        let attrs: [String: Any] = [kSecValueData as String: data,
                                     kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]
        let status = SecItemUpdate(query as CFDictionary, attrs as CFDictionary)
        if status == errSecItemNotFound {
            let added = SecItemAdd(query.merging(attrs) { _, new in new } as CFDictionary, nil)
            guard added == errSecSuccess else { throw storageFailure("add", status: added) }
        } else if status != errSecSuccess { throw storageFailure("update", status: status) }
    }

    func clear() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw storageFailure("delete", status: status)
        }
    }
}

// Single owner per environment. Epoch prevents late refresh/sign-in results
// from restoring a logged-out or switched session. All credentials and cache
// invalidation are actor serialized, and refreshes are single-flight.
//
// Owner Decision B: this type owns auth tokens only. `clearAccountCache`
// is for screen/projection/photo caches; it must never erase the
// account-namespaced mutation journal or its HMAC key, whose lifetime is
// separate from the session (preserved across logout/account switch,
// erased only on confirmed account deletion by the composition root).
actor SessionFoundation {
    private let auth: any AuthService
    private let store: any SessionStore
    private let clearAccountCache: @Sendable () -> Void
    private let now: @Sendable () -> Date
    private var session: AuthSession?
    private var currentContext: AuthenticatedContext?
    private var boundAccountID: UUID?
    private var generation = UUID()
    private var pending: Task<AuthenticatedContext, Error>?
    private var restoreBlocked = false

    init(auth: any AuthService, store: any SessionStore,
         clearAccountCache: @escaping @Sendable () -> Void,
         now: @escaping @Sendable () -> Date = { Date() }) {
        self.auth = auth
        self.store = store
        self.clearAccountCache = clearAccountCache
        self.now = now
    }

    // The caller receives tokens from a real provider adapter, never from
    // launch flags or a demo service. Revoke old account before switching.
    func start(signIn: @Sendable () async throws -> AuthSession) async throws -> IdentityCapability {
        try await startContext(signIn: signIn).capability()
    }

    func startContext(signIn: @Sendable () async throws -> AuthSession) async throws -> AuthenticatedContext {
        let previous = clearLocal()
        let epoch = generation
        try await revoke(previous)
        try check(epoch)
        let fresh = try await signIn()
        do {
            try check(epoch)
            let c = try await auth.context(fresh, createIfNeeded: true)
            try check(epoch)
            try store.save(fresh)
            session = fresh
            if case let .normal(value) = c { boundAccountID = value.accountId }
            if case let .restricted(_, value?) = c { boundAccountID = value.accountId }
            currentContext = c
            return c
        } catch {
            // Avoid leaving a late or unpersistable session active.
            try? await auth.logout(fresh)
            throw error
        }
    }

    func restore() async throws -> IdentityCapability? {
        try await restoreContext()?.capability()
    }

    func restoreContext() async throws -> AuthenticatedContext? {
        guard !restoreBlocked else { throw SessionFailure.storage }
        // Concurrent callers share the same active validation/refresh task.
        if session != nil { return try await validatedContext() }
        invalidateMemory()
        guard let saved = try store.load() else { return nil }
        session = saved
        return try await validatedContext()
    }

    func capability() async throws -> IdentityCapability {
        // Explicit requery: capabilities can change without a token refresh.
        try await context().capability()
    }

    func context() async throws -> AuthenticatedContext {
        currentContext = nil
        return try await validatedContext()
    }

    // A newly authenticated session is needed for withdrawal proof. The
    // subject must match before the new token can replace the stored one.
    func reauthenticate(signIn: @Sendable () async throws -> AuthSession) async throws {
        let epoch = generation
        guard let old = session else { throw SessionFailure.authentication }
        let fresh = try await signIn()
        do {
            try check(epoch)
            guard fresh.authUserID == old.authUserID else { throw SessionFailure.authentication }
            let freshContext = try await auth.context(fresh, createIfNeeded: false)
            try check(epoch)
            try store.save(fresh)
            pending?.cancel()
            pending = nil
            generation = UUID()
            session = fresh
            currentContext = freshContext
            // Old session is no longer used; the server verifies the NEW session.
            try? await auth.logout(old)
        } catch {
            try? await auth.logout(fresh)
            throw error
        }
    }

    // Used after the server has revoked all sessions as part of withdrawal.
    // The caller erases the deleted account's mutation journal; token
    // clearing here never touches it.
    func clearAfterWithdrawal() throws {
        if clearLocal().failed { throw SessionFailure.storage }
    }

    func currentGeneration() -> UUID { generation }

    /// Token bound to a session generation: after logout or account
    /// switch the generation changes and a late caller can no longer
    /// obtain the new account's token for the old account's work.
    func accessToken(generation expected: UUID) async throws -> String {
        try check(expected)
        let token = try await accessToken()
        try check(expected)
        return token
    }

    func accessToken() async throws -> String {
        let epoch = generation
        _ = try await validatedContext()
        try check(epoch)
        guard let session else { throw SessionFailure.authentication }
        return session.accessToken
    }

    func logout() async throws {
        // Local token clear always precedes networking. Failure is surfaced:
        // no claim that the remote session was revoked when transport is
        // unavailable. The mutation journal is preserved (Owner Decision B).
        try await revoke(clearLocal())
    }

    private func invalidateMemory() {
        generation = UUID()
        pending?.cancel()
        pending = nil
        session = nil
        currentContext = nil
        boundAccountID = nil
        clearAccountCache()
    }

    private struct LocalClear {
        let previous: AuthSession?
        let failed: Bool
    }

    private func clearLocal() -> LocalClear {
        var previous = session
        invalidateMemory()
        var failed = false
        if previous == nil {
            do { previous = try store.load() } catch { failed = true }
        }
        do {
            try store.clear()
            restoreBlocked = false
        } catch {
            failed = true
            // A stale Keychain record cannot be restored in this process.
            // Still attempt server revocation with the known credential.
            restoreBlocked = true
        }
        return LocalClear(previous: previous, failed: failed)
    }

    private func revoke(_ cleared: LocalClear) async throws {
        if let previous = cleared.previous {
            do { try await auth.logout(previous) }
            catch {
                if cleared.failed { throw SessionFailure.storageAndRevocation }
                throw error
            }
        }
        if cleared.failed { throw SessionFailure.storage }
    }

    private func check(_ epoch: UUID) throws {
        guard generation == epoch else { throw SessionFailure.sessionChanged }
    }

    private func validatedContext() async throws -> AuthenticatedContext {
        let epoch = generation
        if let pending {
            let result = try await pending.value
            try check(epoch)
            return result
        }
        guard let session else { throw SessionFailure.authentication }
        if let currentContext, session.expiresAt.timeIntervalSince(now()) > 15 {
            return currentContext
        }
        let task = Task { try await self.validate(session, epoch: epoch) }
        pending = task
        let result = try await task.value
        try check(epoch)
        return result
    }

    private func validate(_ original: AuthSession, epoch: UUID) async throws -> AuthenticatedContext {
        defer { if generation == epoch { pending = nil } }
        do {
            try check(epoch)
            var candidate = original
            if original.expiresAt.timeIntervalSince(now()) <= 15 {
                candidate = try await auth.refresh(original)
                try check(epoch)
                guard candidate.authUserID == original.authUserID else { throw SessionFailure.authentication }
                // Persist rotation before capability revalidation so a temporary
                // network outage does not lose the refreshed token. No access
                // token is returned until the server validates the context.
                try store.save(candidate)
                session = candidate
                currentContext = nil
            }
            let c = try await auth.context(candidate, createIfNeeded: false)
            try check(epoch)
            if case let .normal(value) = c {
                if let prior = boundAccountID, prior != value.accountId { throw SessionFailure.authentication }
                boundAccountID = value.accountId
            }
            if case let .restricted(_, value?) = c {
                if let prior = boundAccountID, prior != value.accountId { throw SessionFailure.authentication }
                boundAccountID = value.accountId
            }
            currentContext = c
            return c
        } catch {
            if generation == epoch {
                currentContext = nil
                if let failure = error as? SessionFailure,
                   failure == .authentication || failure == .storage {
                    let cleared = clearLocal()
                    if cleared.failed { try await revoke(cleared) }
                }
            }
            throw error
        }
    }
}
