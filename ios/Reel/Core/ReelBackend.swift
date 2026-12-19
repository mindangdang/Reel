import CryptoKit
import Foundation
import Supabase

struct ReelConfiguration {
    let url: URL
    let key: String
    let invitationOrigin: URL?
    let passBridge: URL?
    var supportURL: URL? = nil
    var experienceOrigin: URL? = nil

    var storageScope: String {
        let origin = url.absoluteString.hasSuffix("/") ? String(url.absoluteString.dropLast()) : url.absoluteString
        return SHA256.hash(data: Data(origin.utf8)).map { String(format: "%02x",$0) }.joined()
    }

    static let callback = URL(string: "reel://auth-callback")!
    static let passCallback = URL(string: "reel://pass-callback")!

    static func configured() throws -> Self {
        func setting(_ key: String) -> String? {
            #if DEBUG
            if let value = ProcessInfo.processInfo.environment[key], !value.isEmpty { return value }
            #endif
            guard let value = Bundle.main.object(forInfoDictionaryKey: key) as? String,
                  !value.isEmpty, !value.contains("$(") else { return nil }
            return value
        }
        guard let rawURL = setting("REEL_SUPABASE_URL"), let url = endpoint(rawURL),
              let key = setting("REEL_SUPABASE_PUBLISHABLE_KEY"),
              key.hasPrefix("sb_publishable_"), key.utf8.count <= 256 else {
            throw ReelBackendError.configuration
        }
        return Self(url: url, key: key,
                    invitationOrigin: setting("REEL_INVITATION_ORIGIN").flatMap { endpoint($0) },
                    passBridge: setting("REEL_PASS_BRIDGE_URL").flatMap { endpoint($0, allowPath: true) },
                    supportURL: setting("REEL_SUPPORT_URL").flatMap { endpoint($0, allowPath: true) },
                    experienceOrigin: setting("REEL_EXPERIENCE_WEB_ORIGIN").flatMap { endpoint($0) })
    }

    func publicActivityLink(_ id: UUID) -> URL? {
        guard let base = experienceOrigin?.appending(path: "experiences").appending(path: id.uuidString.lowercased()),
              var link = URLComponents(url: base, resolvingAgainstBaseURL: false) else { return nil }
        link.queryItems = [URLQueryItem(name: "source", value: "share")]
        return link.url
    }

    private static func endpoint(_ raw: String, allowPath: Bool = false) -> URL? {
        guard let parts = URLComponents(string: raw), let host = parts.host,
              !host.isEmpty, parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              allowPath || parts.path.isEmpty || parts.path == "/" else { return nil }
        if parts.scheme == "https" { return parts.url }
        #if DEBUG
        if parts.scheme == "http", ["localhost", "127.0.0.1", "::1"].contains(host) { return parts.url }
        #endif
        return nil
    }
}

enum ReelBackendError: LocalizedError {
    case configuration, signedOut, superseded, sessionStorage, invalidResponse, providerPending, unavailable
    case connection
    case rejected(status: Int, code: String?, details: String?)

    var errorDescription: String? {
        switch self {
        case .configuration: "이 환경에서 필요한 서비스 설정을 확인해 주세요."
        case .signedOut: "다시 로그인해 주세요."
        case .sessionStorage: "로그인 정보를 기기에 저장하지 못했어요. 다시 시도해 주세요."
        case .superseded: "계정이 바뀌었어요. 다시 시도해 주세요."
        case .providerPending: "확인이 진행 중이에요. 완료된 뒤 다시 확인해 주세요."
        case .unavailable: "현재 이용할 수 없어요."
        case .invalidResponse: "서버 응답을 확인하지 못했어요."
        case .connection: "연결이 원활하지 않아요. 잠시 뒤 다시 확인해 주세요."
        case .rejected(_, "provider_unconfigured", _): "인증 제공자 설정을 기다리고 있어요."
        case .rejected(_, _, "gender_immutable"): "가입 후에는 성별을 바꿀 수 없어요."
        case .rejected(410, _, _): "이 초대장은 더 이상 사용할 수 없어요."
        case .rejected(429, _, _): "너무 빠르게 요청했어요. 잠시 뒤 다시 시도해 주세요."
        case .rejected: "요청을 완료하지 못했어요. 상태를 확인한 다음 다시 시도해 주세요."
        }
    }

    var accessLost: Bool {
        switch self {
        case .signedOut, .superseded, .rejected(401, _, _), .rejected(403, _, _): true
        default: false
        }
    }
}

struct SessionIdentity: Hashable, Sendable {
    let account: UUID
    let generation: UUID
    let sequence: UInt64
}

struct EmptyBody: Codable {}
struct WireOK: Decodable { let ok: Bool }
private struct WireRejection: Decodable { let code: String?; let details: String? }
private struct ActionBody<Body: Encodable>: Encodable { let action: String; let body: Body }
#if DEBUG
private struct FixtureCommand: Decodable { let action: String }
#endif

@MainActor
final class ReelBackend {
    let configuration: ReelConfiguration
    let supabase: SupabaseClient
    let outbox: MessageOutbox
    let drafts: MomentDraftStore
    let images = PrivateMediaCache()
    private let http: URLSession
    private(set) var identity: SessionIdentity?
    private var epoch = UUID()
    private var sequence: UInt64 = 0
    private var authenticationAttempt: UUID?
    private var signingOut = false
    #if DEBUG
    private var droppedTestMessageAcknowledgement = false
    private var droppedTestMomentAcknowledgement = false

    var hasLocalTestFixture: Bool {
        ProcessInfo.processInfo.arguments.contains("-native-backend-test")
            && ["127.0.0.1", "localhost", "::1"].contains(configuration.url.host ?? "")
    }
    private(set) var testSupersededContext: String?
    #endif

    private func superseded(_ context: String) -> ReelBackendError {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-native-backend-test") {
            testSupersededContext = context
        }
        #endif
        return .superseded
    }

    init(configuration: ReelConfiguration) {
        self.configuration = configuration
        let storage = ReelKeychainStorage(service: "app.reel.session." + configuration.storageScope)
        let directory = URL.applicationSupportDirectory.appending(path: "ReelBackend").appending(path: configuration.storageScope)
        outbox = MessageOutbox(directory: directory.appending(path: "Outbox"))
        drafts = MomentDraftStore(base: directory.appending(path: "Moments"))
        let settings = URLSessionConfiguration.ephemeral
        settings.urlCache = nil
        settings.httpCookieStorage = nil
        settings.requestCachePolicy = .reloadIgnoringLocalCacheData
        settings.timeoutIntervalForRequest = 18
        let session = URLSession(configuration: settings, delegate: NoRedirect(), delegateQueue: nil)
        http = session
        supabase = SupabaseClient(supabaseURL: configuration.url, supabaseKey: configuration.key,
            options: SupabaseClientOptions(auth: .init(storage: storage, redirectToURL: ReelConfiguration.callback,
                                                      flowType: .pkce), global:.init(session:session)))
    }

    #if DEBUG
    func openIsolatedTestSession() async throws -> Bool {
        guard ProcessInfo.processInfo.arguments.contains("-native-backend-test"),
              ["127.0.0.1","localhost","::1"].contains(configuration.url.host ?? ""),
              let email = ProcessInfo.processInfo.environment["REEL_NATIVE_TEST_EMAIL"],
              let password = ProcessInfo.processInfo.environment["REEL_NATIVE_TEST_PASSWORD"],
              email.hasSuffix("@example.invalid") else { return false }
        try await authenticate {
            try await supabase.auth.signIn(email: email, password: password)
        }
        return true
    }
    #endif

    func restore() async throws {
        guard authenticationAttempt == nil, !signingOut, identity == nil,
              supabase.auth.currentSession != nil else { return }
        try await authenticate { try await supabase.auth.session }
    }

    func authenticate(_ operation: () async throws -> Session) async throws {
        guard authenticationAttempt == nil, !signingOut, identity == nil else {
            throw ReelBackendError.unavailable
        }
        let attempt = UUID()
        epoch = attempt
        authenticationAttempt = attempt
        defer { authenticationAttempt = nil }

        let session = try await operation()
        guard epoch == attempt else { throw superseded("authentication generation changed") }
        guard let stored = supabase.auth.currentSession else { throw ReelBackendError.sessionStorage }
        guard stored.user.id == session.user.id else { throw superseded("stored authentication account changed") }
        sequence += 1
        identity = SessionIdentity(account: session.user.id, generation: attempt, sequence: sequence)
    }

    func verify(_ snapshot: SessionIdentity) throws {
        try Task.checkCancellation()
        guard snapshot == identity, supabase.auth.currentUser?.id == snapshot.account else {
            throw superseded("identity or SDK current user changed")
        }
    }

    func signOut() async throws {
        guard !signingOut else { return }
        guard authenticationAttempt == nil else { throw ReelBackendError.unavailable }
        signingOut = true
        defer { signingOut = false }
        let previous = identity
        epoch = UUID()
        identity = nil
        var failure: Error?
        do { try await supabase.auth.signOut(scope: .local) }
        catch { failure = error }
        if let previous {
            await images.invalidate(previous.account)
            do { try await outbox.clear(previous) }
            catch { failure = error }
            do { try await drafts.clear(previous) }
            catch { failure = error }
        }
        if let failure { throw failure }
    }

    func token(for expected: SessionIdentity) async throws -> String {
        try verify(expected)
        let session = try await supabase.auth.session
        try verify(expected)
        guard session.user.id == expected.account else { throw superseded("session user changed") }
        return session.accessToken
    }

    enum RequestAccess {
        case authenticated, optionalSession, publicRead
    }

    func action<Body: Encodable, Output: Decodable>(_ rpc: String, _ action: String, _ body: Body,
                                                    access: RequestAccess = .authenticated) async throws -> Output {
        try await self.rpc(rpc, ActionBody(action: action, body: body), access: access)
    }

    func rpc<Body: Encodable, Output: Decodable>(_ rpc: String, _ body: Body,
                                                 access: RequestAccess = .authenticated) async throws -> Output {
        let data = try await request(path: "rest/v1/rpc/" + rpc, body: JSONEncoder().encode(body), access: access)
        return try JSONDecoder().decode(Output.self, from: data)
    }

    func edge<Body: Encodable, Output: Decodable>(_ fn: String, action: String, _ body: Body) async throws -> Output {
        let data = try await request(path: "functions/v1/" + fn, query: [.init(name: "action", value: action)],
                                     body: JSONEncoder().encode(body))
        return try JSONDecoder().decode(Output.self, from: data)
    }

    func request(path: String, query: [URLQueryItem] = [], body: Data? = nil,
                 contentType: String = "application/json", headers: [String: String] = [:],
                 access: RequestAccess = .authenticated) async throws -> Data {
        let snapshot = identity
        let start = epoch
        var components = URLComponents(url: configuration.url.appending(path: path), resolvingAgainstBaseURL: false)
        if !query.isEmpty { components?.queryItems = query }
        guard let url = components?.url else { throw ReelBackendError.configuration }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = body
        request.setValue(configuration.key, forHTTPHeaderField: "apikey")
        request.setValue(contentType, forHTTPHeaderField: "Content-Type")
        for (name,value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        if let snapshot, access != .publicRead {
            let bearer = try await token(for: snapshot)
            request.setValue("Bearer " + bearer, forHTTPHeaderField: "Authorization")
        } else if access == .authenticated { throw ReelBackendError.signedOut }
        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await http.data(for: request)
        } catch let error as URLError where [
            .notConnectedToInternet, .networkConnectionLost, .cannotFindHost, .cannotConnectToHost, .timedOut,
        ].contains(error.code) {
            try Task.checkCancellation()
            throw ReelBackendError.connection
        }
        if let snapshot { try verify(snapshot) }
        else if epoch != start || identity != nil { throw superseded("anonymous request crossed session boundary") }
        try Task.checkCancellation()
        guard let status = (response as? HTTPURLResponse)?.statusCode else { throw ReelBackendError.invalidResponse }
        guard (200..<300).contains(status) else {
            let failure = try? JSONDecoder().decode(WireRejection.self, from: data)
            throw ReelBackendError.rejected(status: status, code: failure?.code, details: failure?.details)
        }
        #if DEBUG
        if hasLocalTestFixture {
            let flags = ProcessInfo.processInfo.arguments
            if !droppedTestMessageAcknowledgement, flags.contains("-native-drop-first-ack"),
               path == "rest/v1/rpc/app_command", let body,
               let command = try? JSONDecoder().decode(FixtureCommand.self, from: body),
               command.action == "send_message" {
                droppedTestMessageAcknowledgement = true
                throw ReelBackendError.connection
            }
            if !droppedTestMomentAcknowledgement, flags.contains("-native-drop-first-moment-ack"),
               path == "functions/v1/group-moments", query.contains(.init(name: "action", value: "upload")) {
                droppedTestMomentAcknowledgement = true
                throw ReelBackendError.connection
            }
        }
        #endif
        return data
    }
}

private final class NoRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}
