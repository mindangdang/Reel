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

    // Advisory only: caller must keep the original key for an unknown write result.
    func mayRetrySameRequest(isRead: Bool, idempotencyKey: UUID?) -> Bool {
        guard isRead || idempotencyKey != nil else { return false }
        return retryable
    }

    private var retryable: Bool {
        switch self {
        case .transientTransport: true
        case .server(let code, let status):
            status == 503 || status == 429 || (status == 200 && (code == "PROVIDER_UNAVAILABLE" || code == "RATE_LIMITED"))
        default: false
        }
    }
}

private struct FoundationEnvelopeError: Decodable {
    let error: Body
    struct Body: Decodable { let code: String }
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
        guard name.range(of: "^[a-z][a-z0-9_]*$", options: .regularExpression) != nil else {
            throw FoundationAPIError.configuration
        }
        guard bearer.range(of: "^[A-Za-z0-9._-]+$", options: .regularExpression) != nil else {
            throw FoundationAPIError.authentication
        }
        var request = URLRequest(url: environment.baseURL.appendingPathComponent("rest/v1/rpc/\(name)"))
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization")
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
        let decoder = JSONDecoder()
        if let envelope = try? decoder.decode(FoundationEnvelopeError.self, from: data) {
            let code = Self.safeCode(envelope.error.code)
            throw FoundationAPIError.server(code: code, status: Self.logicalStatus(code, fallback: http.statusCode))
        }
        if !(200..<300).contains(http.statusCode) {
            let rpc = try? decoder.decode(FoundationRPCError.self, from: data)
            let code = rpc?.code == "PT\(http.statusCode)" ? rpc?.message : nil
            let fallback = [401: "UNAUTHENTICATED", 404: "RESOURCE_NOT_FOUND", 429: "RATE_LIMITED", 503: "PROVIDER_UNAVAILABLE"][http.statusCode] ?? "INTERNAL"
            throw FoundationAPIError.server(code: Self.safeCode(code ?? fallback), status: http.statusCode)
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
        if let error = try? JSONDecoder().decode(FoundationEnvelopeError.self, from: data) {
            let code = Self.safeCode(error.error.code)
            throw FoundationAPIError.server(code: code, status: Self.logicalStatus(code, fallback: http.statusCode))
        }
        guard (200..<300).contains(http.statusCode) else {
            throw FoundationAPIError.server(code: http.statusCode == 401 ? "UNAUTHENTICATED" : "INTERNAL", status: http.statusCode)
        }
        if png != nil {
            struct Upload: Decodable { let uploaded: Bool }
            guard let result = try? JSONDecoder().decode(FoundationData<Upload>.self, from: data), result.data.uploaded
            else { throw FoundationAPIError.invalidResponse }
        } else {
            guard http.value(forHTTPHeaderField: "Content-Type") == "image/png",
                  data.count <= 5 * 1024 * 1024, data.starts(with: [137,80,78,71,13,10,26,10])
            else { throw FoundationAPIError.invalidResponse }
        }
        return data
    }

    private static func logicalStatus(_ code: String, fallback: Int) -> Int {
        switch code {
        case "UNAUTHENTICATED", "SESSION_EXPIRED": 401
        case "RESOURCE_NOT_FOUND": 404
        case "FORBIDDEN", "REGISTRATION_INCOMPLETE", "ACCOUNT_RESTRICTED", "PASS_REQUIRED", "FACE_VERIFICATION_REQUIRED", "PHOTO_REAUTH_REQUIRED", "REAUTHENTICATION_REQUIRED", "PHOTO_REQUIRED", "CONSENT_REQUIRED", "CANDIDATE_PHOTO_DISCLOSURE_REQUIRED": 403
        case "VALIDATION_FAILED", "IDEMPOTENCY_KEY_CONFLICT": 422
        case "INVALID_STATE", "VERSION_CONFLICT", "CONSENT_VERSION_STALE", "DEMOGRAPHICS_CHANGE_PENDING": 409
        case "RATE_LIMITED": 429
        case "PROVIDER_UNAVAILABLE": 503
        default: fallback == 200 ? 500 : fallback
        }
    }

    private static func safeCode(_ code: String) -> String {
        // Never forward server text (which may include a secret or PII).
        let known = ["UNAUTHENTICATED", "RESOURCE_NOT_FOUND", "VALIDATION_FAILED",
                     "IDEMPOTENCY_KEY_CONFLICT", "INVALID_STATE", "PROVIDER_UNAVAILABLE",
                     "RATE_LIMITED", "SESSION_EXPIRED", "VERSION_CONFLICT", "INTERNAL",
                     "FORBIDDEN", "REGISTRATION_INCOMPLETE", "ACCOUNT_RESTRICTED", "PASS_REQUIRED", "FACE_VERIFICATION_REQUIRED", "PHOTO_REAUTH_REQUIRED",
                     "REAUTHENTICATION_REQUIRED", "PHOTO_REQUIRED", "CONSENT_REQUIRED",
                     "CANDIDATE_PHOTO_DISCLOSURE_REQUIRED", "CONSENT_VERSION_STALE", "DEMOGRAPHICS_CHANGE_PENDING"]
        return known.contains(code) ? code : "INTERNAL"
    }
}

