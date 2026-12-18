import Foundation
import Security
import Supabase
import SwiftUI

struct NativeProfile: Codable {
    let nickname: String
    let gender: String
    let bio: String
    let interests: [String]
}

struct NativeExtras: Codable {
    var height: Int? = nil
    var mbti: String? = nil
    var drinking: String? = nil
    var smoking: String? = nil
    var exercise: String? = nil
    var school: String? = nil
    var major: String? = nil
    var job: String? = nil
    var friendsSay: String? = nil
    var traits: [String]? = nil
}

struct NativeOnboardingState: Decodable {
    let accountId: UUID
    let status: String
    let active: Bool
    let policyVersion: String?
    let termsUrl: URL?
    let privacyUrl: URL?
    let consented: Bool
    let phoneVerified: Bool
    let identityVerified: Bool
    let faceVerified: Bool
    let faceState: String?
    let region: String?
    let hasCurrentLocation: Bool
    let verifiedAge: Int?
    let profile: NativeProfile?
    let extras: NativeExtras?
}

struct NativeTeamStatus: Decodable {
    struct Partner: Decodable { let id: UUID; let partnerId: UUID }
    struct Invite: Decodable, Identifiable { let id: UUID; let state: String; let expiresAt: String }
    let team: Partner?
    let invites: [Invite]
    let issuedInviteId: UUID?
    let acceptedInviteId: UUID?
}

struct InvitePreview: Decodable { let state: String }
struct NativeTeamToken: Encodable { let token: String }
struct NativeID: Codable { let id: UUID }
struct NativeEnabled: Codable { let enabled: Bool }

@MainActor
@Observable
final class LiveOnboardingService: OnboardingService {
    let backend: ReelBackend?
    let push: NativePush?
    private let browser = BrowserSession()
    private let keychain = KeychainLocalStorage(service: "app.reel.invitation")
    private var authenticating = false
    private(set) var progress: NativeOnboardingState?
    private(set) var incomingToken: String?
    private(set) var incomingState: String?
    private(set) var shares: [UUID: URL] = [:]
    private var popularity: [String: Int] = [:]

    init(backend: ReelBackend?) {
        self.backend = backend
        push = backend.map(NativePush.init(backend:))
    }

    func requiredBackend() throws -> ReelBackend {
        guard let backend else { throw OnboardingFailure.notConnected }
        return backend
    }

    func signIn(with provider: AuthProvider) async throws -> Bool {
        let backend = try requiredBackend()
        guard !authenticating else { throw ReelBackendError.unavailable }
        authenticating = true
        defer { authenticating = false; browser.reset() }
        if backend.identity != nil { try await signOut() }
        let attempt = try backend.beginAuthentication()
        let callback = ReelConfiguration.callback
        let target = try backend.supabase.auth.getOAuthSignInURL(
            provider: provider == .apple ? .apple : .google, redirectTo: callback)
        let result = try await browser.open(target, callback: callback, expectedQuery: "code")
        try Task.checkCancellation()
        let session = try await backend.supabase.auth.session(from: result)
        try backend.establish(session, attempt: attempt)
        return try await refresh().active
    }

    func restore() async throws -> NativeOnboardingState? {
        guard let backend else { return nil }
        #if DEBUG
        if try await backend.openIsolatedTestSession() { return try await refresh() }
        #endif
        try await backend.restore()
        guard backend.identity != nil else { return nil }
        return try await refresh()
    }

    @discardableResult
    func refresh() async throws -> NativeOnboardingState {
        let result: NativeOnboardingState = try await requiredBackend().action("native_onboarding_v1", "status", EmptyBody())
        progress = result
        return result
    }

    func saveConsent() async throws {
        struct Consent: Encodable { let version: String; let agreed = true }
        let state = try await refresh()
        if state.consented { return }
        guard let policy = state.policyVersion, state.termsUrl?.scheme == "https", state.privacyUrl?.scheme == "https" else {
            throw ReelBackendError.configuration
        }
        progress = try await requiredBackend().action("native_onboarding_v1", "consent", Consent(version: policy))
    }

    func verifyIdentity() async throws -> PassIdentity {
        struct Start: Decodable { let storeId: String; let channelKey: String; let identityVerificationId: String }
        struct Request: Encodable { let attempt: String }
        struct Result: Decodable { let status: String }
        let backend = try requiredBackend()
        let state = try await refresh()
        if state.identityVerified, let age = state.verifiedAge { return PassIdentity(age: age, gender: nil, phone: nil) }
        guard let lease = backend.identity, let bridge = backend.configuration.passBridge,
              var url = URLComponents(url: bridge, resolvingAgainstBaseURL: false) else { throw ReelBackendError.configuration }
        let start: Start = try await backend.edge("pilot-verification", action: "identity-start", EmptyBody())
        guard start.identityVerificationId.hasPrefix("pass-"),
              let attempt = UUID(uuidString: String(start.identityVerificationId.dropFirst(5))) else {
            throw ReelBackendError.invalidResponse
        }
        url.queryItems = [
            .init(name: "storeId", value: start.storeId), .init(name: "channelKey", value: start.channelKey),
            .init(name: "identityVerificationId", value: start.identityVerificationId)
        ]
        guard let target = url.url else { throw ReelBackendError.configuration }
        defer { browser.reset() }
        let callback = try await browser.open(target, callback: ReelConfiguration.passCallback, expectedQuery: "attempt")
        guard URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems?
            .first(where: { $0.name == "attempt" })?.value.flatMap(UUID.init(uuidString:)) == attempt else {
            throw ReelBackendError.invalidResponse
        }
        try backend.verify(lease)
        let result: Result = try await backend.edge("pilot-verification", action: "identity-verify", Request(attempt: attempt.uuidString.lowercased()))
        guard result.status != "pending" else { throw ReelBackendError.providerPending }
        guard result.status == "verified" else { throw OnboardingFailure.rejected }
        let verified = try await refresh()
        guard verified.identityVerified, let age = verified.verifiedAge else { throw ReelBackendError.invalidResponse }
        return PassIdentity(age: age, gender: nil, phone: nil)
    }

    func checkFace(_ photo: UIImage) async throws {
        struct Upload: Decodable { let ok: Bool }
        let backend = try requiredBackend()
        let current = try await refresh()
        if current.faceVerified { return }
        if current.faceState == "PENDING" { throw ReelBackendError.providerPending }
        guard let jpeg = photo.jpegData(compressionQuality: 0.78), jpeg.count <= 950_000 else { throw ReelBackendError.invalidResponse }
        let data = try await backend.request(path: "functions/v1/pilot-verification",
            query: [.init(name: "action", value: "photo-upload"), .init(name: "consent", value: "1")],
            body: jpeg, contentType: "image/jpeg")
        guard try JSONDecoder().decode(Upload.self, from: data).ok else { throw ReelBackendError.invalidResponse }
        guard try await refresh().faceVerified else { throw ReelBackendError.providerPending }
    }

    func saveRegion(_ model: OnboardingModel) async throws {
        struct Region: Encodable { let region: String }
        let backend = try requiredBackend()
        let state: NativeOnboardingState = try await backend.action("native_onboarding_v1", "region", Region(region: model.region))
        progress = state
        if let observation = model.gpsObservation, observation.isFresh {
            progress = try await backend.action("native_onboarding_v1", "position", observation)
        }
    }

    func register(_ model: OnboardingModel) async throws -> OnboardingTeammate? {
        let backend = try requiredBackend()
        let state = try await refresh()
        if !state.active {
            if state.region != model.region { try await saveRegion(model) }
            guard let gender = model.gender else { throw ReelBackendError.invalidResponse }
            progress = try await backend.action("native_onboarding_v1", "finish",
                NativeProfile(nickname: model.nickname, gender: gender.rawValue, bio: model.bio, interests: model.interests.sorted()))
        }
        if model.hasEnteredExtras {
            progress = try await backend.action("native_onboarding_v1", "extras", model.wireExtras)
        }
        guard progress?.active == true else { throw ReelBackendError.invalidResponse }
        return nil
    }

    func loadInterests() async throws {
        struct Counts: Decodable { struct Item: Decodable { let id: String; let count: Int? }; let items: [Item] }
        struct Catalog: Decodable { struct Category: Decodable { let items: [String] }; let version: Int; let categories: [Category] }
        let backend = try requiredBackend()
        let catalog: Catalog = try await backend.rpc("interest_catalog_v1", EmptyBody())
        guard catalog.version == 1, Set(catalog.categories.flatMap(\.items)).count == 178 else {
            throw ReelBackendError.invalidResponse
        }
        let counts: Counts = try await backend.rpc("interest_popularity_v1", EmptyBody())
        popularity = Dictionary(uniqueKeysWithValues: counts.items.compactMap { item in item.count.map { (item.id,$0) } })
    }

    func interestPeople(for id: String) -> Int? { popularity[id] }
    func member(forPhoneKey key: String) -> ReelMember? { nil }
    func inviter(token: String, nameHint: String?) -> OnboardingInviter? { nil }

    func openInvite(_ url: URL) async throws {
        let backend = try requiredBackend()
        guard let token = Self.inviteToken(url, origin: backend.configuration.invitationOrigin) else { return }
        struct PreviewRequest: Encodable { let invite: String }
        let result: InvitePreview = try await backend.rpc("v15_team_invite_preview", PreviewRequest(invite: token), anonymous: true)
        incomingToken = token
        incomingState = result.state
    }

    nonisolated static func inviteToken(_ url: URL, origin: URL?) -> String? {
        guard url.user == nil, url.password == nil else { return nil }
        let parts = url.pathComponents.filter { $0 != "/" }
        let token: String?
        if url.scheme == "reel", url.host == "friend-team-invite", url.port == nil, parts.count == 1 { token = parts.first }
        else if let origin, url.scheme == origin.scheme, url.host == origin.host, url.port == origin.port,
                parts.count == 2, parts.first == "friend-team-invite" { token = parts.last }
        else { return nil }
        guard let token, token.utf8.count == 64, token.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else { return nil }
        return token
    }

    func team() async throws -> NativeTeamStatus {
        try await requiredBackend().action("native_team_v1", "status", EmptyBody())
    }

    func issue() async throws -> NativeTeamStatus {
        let backend = try requiredBackend()
        guard let origin = backend.configuration.invitationOrigin, let identity = backend.identity else {
            throw ReelBackendError.configuration
        }
        let key = "pending." + identity.account.uuidString
        let token: String
        if let saved = try keychain.retrieve(key: key), let restored = String(data: saved, encoding: .utf8) { token = restored }
        else {
            token = try Self.secureToken()
            try keychain.store(key: key, value: Data(token.utf8))
        }
        let result: NativeTeamStatus = try await backend.action("native_team_v1", "issue", NativeTeamToken(token: token))
        guard let id = result.issuedInviteId else { throw ReelBackendError.invalidResponse }
        if result.invites.contains(where: { $0.id == id && $0.state == "PENDING" }) {
            shares[id] = origin.appending(path: "friend-team-invite").appending(path: token)
        }
        try keychain.remove(key: key)
        return result
    }

    func accept() async throws -> NativeTeamStatus {
        guard let incomingToken else { throw ReelBackendError.unavailable }
        let result: NativeTeamStatus = try await requiredBackend().action("native_team_v1", "accept", NativeTeamToken(token: incomingToken))
        self.incomingToken = nil
        incomingState = nil
        return result
    }

    func cancelInvite(_ id: UUID) async throws -> NativeTeamStatus {
        let next: NativeTeamStatus = try await requiredBackend().action("native_team_v1", "cancel", NativeID(id: id))
        shares.removeValue(forKey: id)
        return next
    }

    func withdrawTeam() async throws -> NativeTeamStatus {
        try await requiredBackend().action("native_team_v1", "withdraw", EmptyBody())
    }

    func signOut() async throws {
        browser.cancel()
        let backend = try requiredBackend()
        let previous = backend.identity
        progress = nil
        popularity.removeAll()
        shares.removeAll()
        incomingState = nil
        incomingToken = nil
        var failure: Error?
        do { try push?.prepareSignOut() } catch { failure = error }
        do { try await backend.signOut() } catch { failure = error }
        if let previous {
            do { try keychain.remove(key: "pending." + previous.account.uuidString) }
            catch { failure = error }
        }
        Task { await push?.reconcile() }
        if let failure { throw failure }
    }

    func requestDeletion() async throws {
        let _: WireOK = try await requiredBackend().action("app_command", "delete_request", EmptyBody())
        try await signOut()
    }

    static func secureToken() throws -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        let status = bytes.withUnsafeMutableBytes { buffer in
            SecRandomCopyBytes(kSecRandomDefault, buffer.count, buffer.baseAddress!)
        }
        guard status == errSecSuccess else { throw ReelBackendError.unavailable }
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    func sendCode(to phone: String) async throws { throw OnboardingFailure.notConnected }
    func checkCode(_ code: String, for phone: String) async throws { throw OnboardingFailure.notConnected }
    func sendInvites(to phones: [String]) async throws { throw OnboardingFailure.notConnected }
    func makeAIPhotos(from original: UIImage) async throws -> AIPhotoResult { throw OnboardingFailure.notConnected }
    func deleteAccount() { }
}

struct NativeGPS: Encodable {
    let source = "device_gps"
    let lat: Double
    let lon: Double
    let accuracyMeters: Double
    let measuredAt: String
    var isFresh: Bool {
        guard let time = ISO8601DateFormatter().date(from: measuredAt) else { return false }
        return (-30...300).contains(Date().timeIntervalSince(time))
    }
}
