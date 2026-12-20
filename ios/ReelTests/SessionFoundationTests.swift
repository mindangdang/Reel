import Foundation
import XCTest
@testable import Reel

// Fakes live only in the XCTest target, not Debug or Release app sources.
private final class MemorySessionStore: SessionStore, @unchecked Sendable {
    private let lock = NSLock()
    private var value: AuthSession?
    private var failClear = false
    init(_ initial: AuthSession? = nil) { value = initial }
    func load() throws -> AuthSession? { lock.withLock { value } }
    func save(_ session: AuthSession) throws { lock.withLock { value = session } }
    func simulateClearFailure() { lock.withLock { failClear = true } }
    func clear() throws { try lock.withLock {
        if failClear { throw SessionFailure.storage }
        value = nil
    } }
}
private final class CacheCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0
    func reset() { lock.withLock { count += 1 } }
    var value: Int { lock.withLock { count } }
}
private actor TestAuth: AuthService {
    let account: UUID
    var refreshes = 0
    var logouts = 0
    var failure: SessionFailure?
    var pause = false
    var waiting: CheckedContinuation<Void, Never>?
    init(account: UUID = UUID()) { self.account = account }
    func setFailure(_ value: SessionFailure?) { failure = value }
    func suspendRefresh() { pause = true }
    func resumeRefresh() { waiting?.resume(); waiting = nil; pause = false }
    func waitingForRefresh() -> Bool { waiting != nil }
    func refresh(_ session: AuthSession) async throws -> AuthSession {
        refreshes += 1
        if pause { await withCheckedContinuation { waiting = $0 } }
        if let failure { throw failure }
        return AuthSession(accessToken: "rotated", refreshToken: "rotated-refresh",
                           authUserID: session.authUserID, expiresAt: Date().addingTimeInterval(3600))
    }
    func capability(_ session: AuthSession, createIfNeeded: Bool) async throws -> IdentityCapability {
        if let failure { throw failure }
        return IdentityCapability(accountId: account, authTier: "authenticated", registrationComplete: false,
                                  passStatus: "not_started", faceStatus: "not_started", accountState: "normal",
                                  profileAllowed: true, formationAllowed: false, matchingEligible: false,
                                  missingItems: ["REGISTRATION_INCOMPLETE", "PASS_REQUIRED", "FACE_VERIFICATION_REQUIRED"])
    }
    func logout(_ session: AuthSession) async throws {
        logouts += 1
        if let failure { throw failure }
    }
}

@MainActor
final class SessionFoundationTests: XCTestCase {
    private func sample(expired: Bool = false) -> AuthSession {
        AuthSession(accessToken: "initial", refreshToken: "refresh", authUserID: UUID(),
                    expiresAt: Date().addingTimeInterval(expired ? -60 : 3600))
    }

    func testKeychainStorageRestoreAndLogout() async throws {
        let store = KeychainSessionStore(service: "reel.tests.session.\(UUID())")
        defer { try? store.clear() }
        let auth = TestAuth()
        let cache = CacheCounter()
        let session = sample()
        let first = SessionFoundation(auth: auth, store: store, clearAccountCache: { cache.reset() })
        let cap = try await first.start { session }
        XCTAssertEqual(try store.load(), session)
        XCTAssertEqual(cap.authTier, "authenticated")
        let restarted = SessionFoundation(auth: auth, store: store, clearAccountCache: { cache.reset() })
        let restored = try await restarted.restore()
        XCTAssertEqual(restored, cap)
        let token = try await restarted.accessToken()
        XCTAssertEqual(token, "initial")
        try await restarted.logout()
        XCTAssertNil(try store.load())
        let loggedOut = try await restarted.restore()
        XCTAssertNil(loggedOut)
        let logoutCount = await auth.logouts
        XCTAssertEqual(logoutCount, 1)
        XCTAssertGreaterThanOrEqual(cache.value, 3)
        do { _ = try await restarted.accessToken(); XCTFail("logged-out token") }
        catch let error as SessionFailure { XCTAssertEqual(error, .authentication) }
    }

    func testSingleFlightRefreshAndRotationPersistence() async throws {
        let expired = sample(expired: true)
        let store = MemorySessionStore(expired)
        let auth = TestAuth()
        let manager = SessionFoundation(auth: auth, store: store, clearAccountCache: {})
        await auth.suspendRefresh()
        let restoreTask = Task { try await manager.restore() }
        for _ in 0..<200 {
            if await auth.waitingForRefresh() { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        let isWaiting = await auth.waitingForRefresh()
        XCTAssertTrue(isWaiting)
        let callers = (0..<10).map { _ in Task { try await manager.accessToken() } }
        let secondRestore = Task { try await manager.restore() }
        // Give all caller tasks a chance to join the blocked refresh.
        try await Task.sleep(for: .milliseconds(50))
        await auth.resumeRefresh()
        let first = try await restoreTask.value
        let second = try await secondRestore.value
        XCTAssertEqual(first, second)
        for caller in callers {
            let token = try await caller.value
            XCTAssertEqual(token, "rotated")
        }
        let refreshCount = await auth.refreshes
        XCTAssertEqual(refreshCount, 1)
        XCTAssertEqual(try store.load()?.refreshToken, "rotated-refresh")
    }

    func testSwitchAndLateRefreshCannotRestoreOldSession() async throws {
        let store = MemorySessionStore(sample(expired: true))
        let auth = TestAuth()
        let cache = CacheCounter()
        let manager = SessionFoundation(auth: auth, store: store, clearAccountCache: { cache.reset() })
        await auth.suspendRefresh()
        let task = Task { try await manager.restore() }
        for _ in 0..<200 {
            if await auth.waitingForRefresh() { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        let isWaiting = await auth.waitingForRefresh()
        XCTAssertTrue(isWaiting)
        let next = sample()
        _ = try await manager.start { next }
        await auth.resumeRefresh()
        do { _ = try await task.value; XCTFail("late credential accepted") }
        catch let failure as SessionFailure { XCTAssertEqual(failure, .sessionChanged) }
        XCTAssertEqual(try store.load(), next)
        XCTAssertGreaterThanOrEqual(cache.value, 2)
        let logoutCount = await auth.logouts
        XCTAssertEqual(logoutCount, 1)
    }

    func testAuthenticationAndNetworkFailureDiffer() async throws {
        let original = sample()
        let store = MemorySessionStore(original)
        let auth = TestAuth()
        let manager = SessionFoundation(auth: auth, store: store, clearAccountCache: {})
        await auth.setFailure(.network)
        do { _ = try await manager.restore(); XCTFail("network error swallowed") }
        catch let failure as SessionFailure { XCTAssertEqual(failure, .network) }
        XCTAssertEqual(try store.load(), original)
        await auth.setFailure(.authentication)
        do { _ = try await manager.restore(); XCTFail("invalid Auth accepted") }
        catch let failure as SessionFailure { XCTAssertEqual(failure, .authentication) }
        XCTAssertNil(try store.load())
    }

    func testLogoutTransportFailureStillClearsLocalSession() async throws {
        let store = MemorySessionStore(sample())
        let auth = TestAuth()
        let manager = SessionFoundation(auth: auth, store: store, clearAccountCache: {})
        _ = try await manager.restore()
        await auth.setFailure(.network)
        do { try await manager.logout(); XCTFail("remote revoke error swallowed") }
        catch let failure as SessionFailure { XCTAssertEqual(failure, .network) }
        XCTAssertNil(try store.load())
        do { _ = try await manager.accessToken(); XCTFail("local access after logout") }
        catch let failure as SessionFailure { XCTAssertEqual(failure, .authentication) }
    }

    func testKeychainClearFailureStillRevokesAndBlocksRestore() async throws {
        let store = MemorySessionStore(sample())
        let auth = TestAuth()
        let manager = SessionFoundation(auth: auth, store: store, clearAccountCache: {})
        _ = try await manager.restore()
        store.simulateClearFailure()
        do { try await manager.logout(); XCTFail("storage error swallowed") }
        catch let failure as SessionFailure { XCTAssertEqual(failure, .storage) }
        let logoutCount = await auth.logouts
        XCTAssertEqual(logoutCount, 1)
        do { _ = try await manager.restore(); XCTFail("stale Keychain restored") }
        catch let failure as SessionFailure { XCTAssertEqual(failure, .storage) }
    }

    #if DEBUG
    func testLocalAdapterRejectsRemoteAndPrivilegedKey() throws {
        let remote = try FoundationAPIEnvironment(baseURL: XCTUnwrap(URL(string: "https://example.invalid")), publicKey: "sb_publishable_synthetic")
        XCTAssertThrowsError(try LocalAuthService(environment: remote))
        let secret = try FoundationAPIEnvironment(baseURL: XCTUnwrap(URL(string: "http://127.0.0.1:55321")), publicKey: "sb_secret_synthetic")
        XCTAssertThrowsError(try LocalAuthService(environment: secret))
    }

    func testDebugAdapterCallsActualAuthProtocol() async throws {
        let session = sample()
        let environment = try FoundationAPIEnvironment(baseURL: XCTUnwrap(URL(string: "http://127.0.0.1:55321")), publicKey: "sb_publishable_synthetic")
        let service = try LocalAuthService(environment: environment) { request in
            XCTAssertEqual(request.url?.path, "/auth/v1/token")
            XCTAssertEqual(request.url?.query, "grant_type=password")
            XCTAssertEqual(request.value(forHTTPHeaderField: "apikey"), "sb_publishable_synthetic")
            let response = ["access_token":"actual-token","refresh_token":"actual-refresh",
                            "expires_at":session.expiresAt.timeIntervalSince1970,
                            "user":["id": session.authUserID.uuidString]] as [String: Any]
            return (try JSONSerialization.data(withJSONObject: response),
                    try XCTUnwrap(HTTPURLResponse(url: XCTUnwrap(request.url), statusCode: 200, httpVersion: nil, headerFields: nil)))
        }
        let result = try await service.signIn(email: "synthetic@example.invalid", password: "synthetic")
        XCTAssertEqual(result.authUserID, session.authUserID)
        XCTAssertEqual(result.accessToken, "actual-token")
    }
    #endif
}
