import Foundation

struct FoundationAPIEnvironment: Sendable {
    let baseURL: URL
    let publicKey: String

    init(baseURL: URL, publicKey: String) throws {
        guard let parts = URLComponents(url: baseURL, resolvingAgainstBaseURL: false),
              let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              parts.path.isEmpty || parts.path == "/",
              parts.scheme == "https" || (parts.scheme == "http" && host == "127.0.0.1"),
              !publicKey.isEmpty else { throw FoundationAPIError.configuration }
        self.baseURL = baseURL
        self.publicKey = publicKey
    }
}

enum FoundationAPIError: Error, Equatable {
    case configuration, authentication, invalidResponse, transport, transientTransport
    case server(code: String, status: Int)
    /// Returned-envelope rejection carrying the server's retry delay
    /// (RATE_LIMITED / INVITE_RESEND_TOO_SOON). Never auto-retried.
    case retryAfter(code: String, status: Int, seconds: Int)

    var serverCode: String? {
        switch self {
        case .server(let code, _), .retryAfter(let code, _, _): code
        default: nil
        }
    }
    var serverStatus: Int? {
        switch self {
        case .server(_, let status), .retryAfter(_, let status, _): status
        default: nil
        }
    }
    /// The outcome is unknown: the request may or may not have committed.
    /// Callers must keep the original idempotency key and must not present
    /// a fabricated success or a confirmed failure.
    var isUnknownOutcome: Bool {
        switch self {
        case .transport, .transientTransport, .invalidResponse: true
        case .server(let code, let status): status >= 500 || code == "PROVIDER_UNAVAILABLE"
        case .retryAfter: false
        case .configuration, .authentication: false
        }
    }

    // Advisory only: caller must keep the original key for an unknown write result.
    func mayRetrySameRequest(isRead: Bool, idempotencyKey: UUID?) -> Bool {
        guard isRead || idempotencyKey != nil else { return false }
        return retryable
    }

    private var retryable: Bool {
        switch self {
        case .transientTransport: true
        case .server(let code, let status):
            status == 503 || (status == 200 && code == "PROVIDER_UNAVAILABLE")
        default: false
        }
    }
}

private struct FoundationEnvelopeError: Decodable {
    let error: Body
    struct Body: Decodable { let code: String; let retryAfterSeconds: Int? }
}

/// PostgREST timestamptz arrives as ISO8601 with or without fractional
/// seconds; JSONDecoder's built-in strategy rejects the fractional form.
enum FoundationJSON {
    static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { container in
            let text = try container.singleValueContainer().decode(String.self)
            if let date = parse(text) { return date }
            throw DecodingError.dataCorrupted(.init(codingPath: container.codingPath,
                                                   debugDescription: "date"))
        }
        return decoder
    }
    private static func parse(_ text: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: text) { return date }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: text)
    }
}
private struct FoundationRPCError: Decodable {
    let code: String
    let message: String
}
private struct FoundationData<T: Decodable>: Decodable { let data: T }

private final class NoRedirectDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

struct FoundationAPIClient: Sendable {
    typealias Transport = @Sendable (URLRequest) async throws -> (Data, URLResponse)
    private let environment: FoundationAPIEnvironment
    // P8 provider approval is pending. Only the isolated local stack can
    // create test intents. Status, cancellation and refunds stay available.
    var allowsPaymentIntent: Bool {
        #if DEBUG
        return environment.baseURL.host == "127.0.0.1" && environment.baseURL.port == 55321
        #else
        return false
        #endif
    }
    private let transport: Transport

    init(environment: FoundationAPIEnvironment, transport: Transport? = nil) {
        self.environment = environment
        self.transport = transport ?? Self.defaultTransport
    }

    // Shared with the Auth transport: ephemeral, no cookies/cache/redirects.
    static let defaultTransport: Transport = { request in
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 30
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        let session = URLSession(configuration: configuration, delegate: NoRedirectDelegate(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        return try await session.data(for: request)
    }

    // RPC names are server-defined constants, never user-controlled paths.
    // Mutation request types must not contain their own idempotency key.
    func rpc<Request: Encodable, Response: Decodable>(
        _ name: String, body: Request, bearer: String, idempotencyKey: UUID? = nil, idempotencyParameter: String = "idempotency_key",
        response: Response.Type
    ) async throws -> Response {
        guard bearer.range(of: "^[A-Za-z0-9._-]+$", options: .regularExpression) != nil else {
            throw FoundationAPIError.authentication
        }
        return try await rpc(name, body: body, bearer: Optional(bearer),
                             idempotencyKey: idempotencyKey,
                             idempotencyParameter: idempotencyParameter, response: response)
    }

    /// Anonymous RPC (invite preview only): apikey without a user bearer,
    /// so no account identity is attached to the request.
    func rpcAnonymous<Request: Encodable, Response: Decodable>(
        _ name: String, body: Request, response: Response.Type
    ) async throws -> Response {
        try await rpc(name, body: body, bearer: nil, idempotencyKey: nil,
                      idempotencyParameter: "p_idempotency_key", response: response)
    }

    private func rpc<Request: Encodable, Response: Decodable>(
        _ name: String, body: Request, bearer: String?, idempotencyKey: UUID?,
        idempotencyParameter: String, response: Response.Type
    ) async throws -> Response {
        guard name.range(of: "^[a-z][a-z0-9_]*$", options: .regularExpression) != nil else {
            throw FoundationAPIError.configuration
        }
        var request = URLRequest(url: environment.baseURL.appendingPathComponent("rest/v1/rpc/\(name)"))
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        if let bearer { request.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization") }
        request.setValue(environment.publicKey, forHTTPHeaderField: "apikey")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(UUID().uuidString, forHTTPHeaderField: "X-Request-Id")
        do {
            let encoded = try JSONEncoder().encode(body)
            guard var object = try JSONSerialization.jsonObject(with: encoded) as? [String: Any],
                  ["idempotency_key", "p_idempotency_key"].contains(idempotencyParameter),
                  object["idempotency_key"] == nil, object["p_idempotency_key"] == nil else { throw FoundationAPIError.configuration }
            if let idempotencyKey { object[idempotencyParameter] = idempotencyKey.uuidString.lowercased() }
            request.httpBody = try JSONSerialization.data(withJSONObject: object)
        } catch { throw FoundationAPIError.configuration }
        return try await perform(request, response: response)
    }

    /// Edge invitation function: the only route that can inject the server
    /// invitation secret (create_link / send_phones / resend / reissue).
    /// The idempotency key travels inside the body as `idempotencyKey`.
    func edgeInvitation<Request: Encodable, Response: Decodable>(
        body: Request, bearer: String, response: Response.Type
    ) async throws -> Response {
        guard bearer.range(of: "^[A-Za-z0-9._-]+$", options: .regularExpression) != nil else {
            throw FoundationAPIError.authentication
        }
        var request = URLRequest(url: environment.baseURL.appendingPathComponent("functions/v1/invitation"))
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization")
        request.setValue(environment.publicKey, forHTTPHeaderField: "apikey")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(UUID().uuidString, forHTTPHeaderField: "X-Request-Id")
        do { request.httpBody = try JSONEncoder().encode(body) }
        catch { throw FoundationAPIError.configuration }
        return try await perform(request, response: response)
    }

    private func perform<Response: Decodable>(_ request: URLRequest, response: Response.Type) async throws -> Response {
        let data: Data
        let rawResponse: URLResponse
        do {
            try Task.checkCancellation()
            (data, rawResponse) = try await transport(request)
            try Task.checkCancellation()
        } catch is CancellationError { throw CancellationError() }
        catch let error as URLError where error.code == .cancelled { throw CancellationError() }
        catch let error as URLError where [.timedOut, .networkConnectionLost, .notConnectedToInternet, .cannotConnectToHost].contains(error.code) {
            throw FoundationAPIError.transientTransport
        } catch { throw FoundationAPIError.transport }
        guard let http = rawResponse as? HTTPURLResponse else { throw FoundationAPIError.invalidResponse }
        let decoder = FoundationJSON.decoder()
        if let envelope = try? decoder.decode(FoundationEnvelopeError.self, from: data) {
            // An unrecognized code is not a confirmed failure: only a
            // known server error code confirms the outcome. Anything
            // else is malformed and must keep the idempotency key.
            guard let code = Self.knownCode(envelope.error.code) else {
                throw FoundationAPIError.invalidResponse
            }
            let status = Self.logicalStatus(code, fallback: http.statusCode)
            if let seconds = envelope.error.retryAfterSeconds {
                throw FoundationAPIError.retryAfter(code: code, status: status, seconds: max(seconds, 1))
            }
            throw FoundationAPIError.server(code: code, status: status)
        }
        if !(200..<300).contains(http.statusCode) {
            let rpc = try? decoder.decode(FoundationRPCError.self, from: data)
            let code = rpc?.code == "PT\(http.statusCode)" ? rpc?.message : nil
            if let code, let known = Self.knownCode(code) {
                throw FoundationAPIError.server(code: known, status: http.statusCode)
            }
            // Bare status mapping only where the status alone is
            // unambiguous; a malformed 4xx (proxy HTML, gateway error)
            // does not prove the mutation did not commit. 403/410
            // are definitive rejections like 404: the request was
            // refused/gone before any commit could apply.
            guard let fallback = [401: "UNAUTHENTICATED", 403: "FORBIDDEN",
                                  404: "RESOURCE_NOT_FOUND",
                                  410: "RESOURCE_NOT_FOUND",
                                  429: "RATE_LIMITED", 503: "PROVIDER_UNAVAILABLE"][http.statusCode]
            else { throw FoundationAPIError.invalidResponse }
            throw FoundationAPIError.server(code: fallback, status: http.statusCode)
        }
        guard let decoded = try? decoder.decode(FoundationData<Response>.self, from: data) else {
            throw FoundationAPIError.invalidResponse
        }
        return decoded.data
    }

    func profilePhoto(_ id: UUID, bearer: String, png: Data? = nil) async throws -> Data {
        guard bearer.range(of: "^[A-Za-z0-9._-]+$", options: .regularExpression) != nil,
              var components = URLComponents(url: environment.baseURL.appendingPathComponent("functions/v1/profile-photo"), resolvingAgainstBaseURL: false)
        else { throw FoundationAPIError.authentication }
        components.queryItems = [URLQueryItem(name: "photoId", value: id.uuidString.lowercased())]
        guard let url = components.url else { throw FoundationAPIError.configuration }
        var request = URLRequest(url: url)
        request.httpMethod = png == nil ? "GET" : "POST"
        request.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization")
        request.setValue(environment.publicKey, forHTTPHeaderField: "apikey")
        request.setValue("image/png", forHTTPHeaderField: "Content-Type")
        request.httpBody = png
        let data: Data
        let raw: URLResponse
        do {
            try Task.checkCancellation()
            (data, raw) = try await transport(request)
            try Task.checkCancellation()
        } catch is CancellationError { throw CancellationError() }
        catch let error as URLError where error.code == .cancelled { throw CancellationError() }
        catch { throw FoundationAPIError.transientTransport }
        guard let http = raw as? HTTPURLResponse else { throw FoundationAPIError.invalidResponse }
        if let error = try? FoundationJSON.decoder().decode(FoundationEnvelopeError.self, from: data) {
            let code = Self.safeCode(error.error.code)
            let status = Self.logicalStatus(code, fallback: http.statusCode)
            if let seconds = error.error.retryAfterSeconds {
                throw FoundationAPIError.retryAfter(code: code, status: status, seconds: max(seconds, 1))
            }
            throw FoundationAPIError.server(code: code, status: status)
        }
        guard (200..<300).contains(http.statusCode) else {
            // Bare denial statuses keep their meaning instead
            // of collapsing to INTERNAL/unknown: a revoked
            // photo relation is forbidden/gone, not transient.
            let code = switch http.statusCode {
            case 401: "UNAUTHENTICATED"
            case 403: "FORBIDDEN"
            case 404, 410: "RESOURCE_NOT_FOUND"
            default: "INTERNAL"
            }
            throw FoundationAPIError.server(code: code, status: http.statusCode)
        }
        if png != nil {
            struct Upload: Decodable { let uploaded: Bool }
            guard let result = try? FoundationJSON.decoder().decode(FoundationData<Upload>.self, from: data), result.data.uploaded
            else { throw FoundationAPIError.invalidResponse }
        } else {
            guard http.value(forHTTPHeaderField: "Content-Type") == "image/png",
                  data.count <= 5 * 1024 * 1024, data.starts(with: [137,80,78,71,13,10,26,10])
            else { throw FoundationAPIError.invalidResponse }
        }
        return data
    }

    /// Photo Edge GET with relation query items; the Edge
    /// re-authorizes on every request and returns bytes with an
    /// `x-photo-kind` header. Signed URLs never exist.
    func profilePhotoEdge(queryItems: [URLQueryItem],
                          bearer: String) async throws -> (Data, String?) {
        guard bearer.range(of: "^[A-Za-z0-9._-]+$", options: .regularExpression) != nil,
              var components = URLComponents(url: environment.baseURL.appendingPathComponent("functions/v1/profile-photo"), resolvingAgainstBaseURL: false)
        else { throw FoundationAPIError.authentication }
        components.queryItems = queryItems
        guard let url = components.url else { throw FoundationAPIError.configuration }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization")
        request.setValue(environment.publicKey, forHTTPHeaderField: "apikey")
        let data: Data
        let raw: URLResponse
        do {
            try Task.checkCancellation()
            (data, raw) = try await transport(request)
            try Task.checkCancellation()
        } catch is CancellationError { throw CancellationError() }
        catch let error as URLError where error.code == .cancelled { throw CancellationError() }
        catch { throw FoundationAPIError.transientTransport }
        guard let http = raw as? HTTPURLResponse else { throw FoundationAPIError.invalidResponse }
        if let error = try? FoundationJSON.decoder().decode(FoundationEnvelopeError.self, from: data) {
            let code = Self.safeCode(error.error.code)
            let status = Self.logicalStatus(code, fallback: http.statusCode)
            if let seconds = error.error.retryAfterSeconds {
                throw FoundationAPIError.retryAfter(code: code, status: status, seconds: max(seconds, 1))
            }
            throw FoundationAPIError.server(code: code, status: status)
        }
        guard (200..<300).contains(http.statusCode) else {
            throw FoundationAPIError.server(
                code: http.statusCode == 401 ? "UNAUTHENTICATED" : "RESOURCE_NOT_FOUND",
                status: http.statusCode)
        }
        let isPNG = data.starts(with: [137, 80, 78, 71, 13, 10, 26, 10])
        let isJPEG = data.starts(with: [255, 216, 255])
        guard data.count <= 5 * 1024 * 1024, isPNG || isJPEG else {
            throw FoundationAPIError.invalidResponse
        }
        return (data, http.value(forHTTPHeaderField: "x-photo-kind"))
    }

    /// Daily-share answer media Edge (.029, S3-E): POST uploads
    /// the reserved PNG, GET reads committed bytes. The Edge
    /// re-authorizes the question-party predicate before and
    /// after moving bytes; every authorization failure is the
    /// same RESOURCE_NOT_FOUND (no existence oracle).
    func answerMediaEdge(queryItems: [URLQueryItem], png: Data?,
                         bearer: String) async throws -> Data {
        guard bearer.range(of: "^[A-Za-z0-9._-]+$", options: .regularExpression) != nil,
              var components = URLComponents(url: environment.baseURL.appendingPathComponent("functions/v1/answer-media"), resolvingAgainstBaseURL: false)
        else { throw FoundationAPIError.authentication }
        components.queryItems = queryItems
        guard let url = components.url else { throw FoundationAPIError.configuration }
        var request = URLRequest(url: url)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.httpMethod = png == nil ? "GET" : "POST"
        request.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization")
        request.setValue(environment.publicKey, forHTTPHeaderField: "apikey")
        request.setValue("image/png", forHTTPHeaderField: "Content-Type")
        request.httpBody = png
        let data: Data
        let raw: URLResponse
        do {
            try Task.checkCancellation()
            (data, raw) = try await transport(request)
            try Task.checkCancellation()
        } catch is CancellationError { throw CancellationError() }
        catch let error as URLError where error.code == .cancelled { throw CancellationError() }
        catch { throw FoundationAPIError.transientTransport }
        guard let http = raw as? HTTPURLResponse else { throw FoundationAPIError.invalidResponse }
        if let error = try? FoundationJSON.decoder().decode(FoundationEnvelopeError.self, from: data) {
            let code = Self.safeCode(error.error.code)
            let status = Self.logicalStatus(code, fallback: http.statusCode)
            if let seconds = error.error.retryAfterSeconds {
                throw FoundationAPIError.retryAfter(code: code, status: status, seconds: max(seconds, 1))
            }
            throw FoundationAPIError.server(code: code, status: status)
        }
        guard (200..<300).contains(http.statusCode) else {
            throw FoundationAPIError.server(
                code: http.statusCode == 401 ? "UNAUTHENTICATED" : "RESOURCE_NOT_FOUND",
                status: http.statusCode)
        }
        if png != nil {
            struct Upload: Decodable { let uploaded: Bool }
            guard let result = try? FoundationJSON.decoder().decode(FoundationData<Upload>.self, from: data), result.data.uploaded
            else { throw FoundationAPIError.invalidResponse }
            return Data()
        }
        guard http.value(forHTTPHeaderField: "Content-Type") == "image/png",
              data.count <= 5 * 1024 * 1024, data.starts(with: [137,80,78,71,13,10,26,10])
        else { throw FoundationAPIError.invalidResponse }
        return data
    }

    private static func logicalStatus(_ code: String, fallback: Int) -> Int {
        switch code {
        case "UNAUTHENTICATED", "SESSION_EXPIRED": 401
        case "RESOURCE_NOT_FOUND": 404
        case "FORBIDDEN", "REGISTRATION_INCOMPLETE", "ACCOUNT_RESTRICTED", "PASS_REQUIRED", "FACE_VERIFICATION_REQUIRED", "PHOTO_REAUTH_REQUIRED", "REAUTHENTICATION_REQUIRED", "PHOTO_REQUIRED", "CONSENT_REQUIRED", "CANDIDATE_PHOTO_DISCLOSURE_REQUIRED": 403
        case "VALIDATION_FAILED", "IDEMPOTENCY_KEY_CONFLICT": 422
        case "INVALID_STATE", "VERSION_CONFLICT", "CONSENT_VERSION_STALE", "DEMOGRAPHICS_CHANGE_PENDING",
             "INVITE_ALREADY_RESPONDED", "TEAM_LIMIT_REACHED", "DUPLICATE_TEAM", "DUPLICATE_REQUEST", "ALREADY_SELECTED",
             "TERMS_CHANGED", "QUOTA_EXCEEDED", "RESERVATION_CONFLICT", "PLAN_LIMIT_REACHED",
             "PAYMENT_DEADLINE_PASSED", "PAYMENT_ALREADY_PAID", "PAYMENT_INTENT_ACTIVE",
             "QUESTION_QUOTA_EXCEEDED", "ANSWER_ALREADY_EXISTS", "CHAT_NOT_OPEN", "CHECKIN_WINDOW_CLOSED",
             "VENUE_CHANGE_CONSENT_REQUIRED", "DISPUTE_WINDOW_CLOSED",
             "INTEREST_NOT_OPEN", "AFTER_NOT_ELIGIBLE",
             "GROUP_RETENTION_CLOSED", "REUNION_NOT_ELIGIBLE": 409
        case "INVITE_INVALID": 404
        case "INVITE_EXPIRED": 410
        case "RATE_LIMITED", "INVITE_RESEND_TOO_SOON": 429
        case "PROVIDER_UNAVAILABLE": 503
        default: fallback == 200 ? 500 : fallback
        }
    }

    private static func safeCode(_ code: String) -> String {
        knownCode(code) ?? "INTERNAL"
    }

    private static func knownCode(_ code: String) -> String? {
        // Never forward server text (which may include a secret or PII).
        let known = ["UNAUTHENTICATED", "RESOURCE_NOT_FOUND", "VALIDATION_FAILED",
                     "IDEMPOTENCY_KEY_CONFLICT", "INVALID_STATE", "PROVIDER_UNAVAILABLE",
                     "RATE_LIMITED", "SESSION_EXPIRED", "VERSION_CONFLICT", "INTERNAL",
                     "FORBIDDEN", "REGISTRATION_INCOMPLETE", "ACCOUNT_RESTRICTED", "PASS_REQUIRED", "FACE_VERIFICATION_REQUIRED", "PHOTO_REAUTH_REQUIRED",
                     "REAUTHENTICATION_REQUIRED", "PHOTO_REQUIRED", "CONSENT_REQUIRED",
                     "CANDIDATE_PHOTO_DISCLOSURE_REQUIRED", "CONSENT_VERSION_STALE", "DEMOGRAPHICS_CHANGE_PENDING",
                     "INVITE_INVALID", "INVITE_EXPIRED", "INVITE_ALREADY_RESPONDED", "INVITE_RESEND_TOO_SOON",
                     "TEAM_LIMIT_REACHED", "DUPLICATE_TEAM", "DUPLICATE_REQUEST", "ALREADY_SELECTED",
                     "TERMS_CHANGED", "QUOTA_EXCEEDED", "RESERVATION_CONFLICT", "PLAN_LIMIT_REACHED",
                     "PAYMENT_DEADLINE_PASSED", "PAYMENT_ALREADY_PAID", "PAYMENT_INTENT_ACTIVE",
                     "QUESTION_QUOTA_EXCEEDED", "ANSWER_ALREADY_EXISTS", "CHAT_NOT_OPEN", "CHECKIN_WINDOW_CLOSED",
                     "VENUE_CHANGE_CONSENT_REQUIRED", "DISPUTE_WINDOW_CLOSED",
                     "INTEREST_NOT_OPEN", "AFTER_NOT_ELIGIBLE",
                     "GROUP_RETENTION_CLOSED", "REUNION_NOT_ELIGIBLE"]
        return known.contains(code) ? code : nil
    }
}

