#if DEBUG
import Foundation

// Only a Debug app can instantiate password auth, and only against the
// isolated loopback CLI. Release/Demo never compile this type or auth route.
struct LocalAuthService: AuthService {
    private let environment: FoundationAPIEnvironment
    private let transport: FoundationAPIClient.Transport
    private let rpc: FoundationAPIClient

    init(environment: FoundationAPIEnvironment,
         transport: @escaping FoundationAPIClient.Transport = FoundationAPIClient.defaultTransport) throws {
        guard environment.baseURL.scheme == "http", environment.baseURL.host == "127.0.0.1",
              environment.baseURL.port == 55321, Self.isPublicKey(environment.publicKey) else {
            throw SessionFailure.configuration
        }
        self.environment = environment
        self.transport = transport
        rpc = FoundationAPIClient(environment: environment, transport: transport)
    }

    private static func isPublicKey(_ key: String) -> Bool {
        if key.hasPrefix("sb_publishable_") { return true }
        let parts = key.split(separator: ".")
        guard parts.count == 3 else { return false }
        var payload = String(parts[1]).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while payload.count % 4 != 0 { payload += "=" }
        guard let data = Data(base64Encoded: payload),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
        // Configuration safeguard, not a JWT verifier.
        return object["role"] as? String == "anon"
    }

    func signIn(email: String, password: String) async throws -> AuthSession {
        try await token(grant: "password", body: ["email": email, "password": password])
    }

    func refresh(_ session: AuthSession) async throws -> AuthSession {
        try await token(grant: "refresh_token", body: ["refresh_token": session.refreshToken])
    }

    private struct Empty: Encodable {}
    private struct Revocation: Decodable { let revoked: Bool }
    private struct TokenResponse: Decodable {
        struct User: Decodable { let id: UUID }
        let access_token: String
        let refresh_token: String
        let expires_at: Double
        let user: User
    }

    private func token(grant: String, body: [String: String]) async throws -> AuthSession {
        let data = try await request(path: "auth/v1/token", query: URLQueryItem(name: "grant_type", value: grant), body: body)
        guard let response = try? JSONDecoder().decode(TokenResponse.self, from: data),
              !response.access_token.isEmpty, !response.refresh_token.isEmpty, response.expires_at.isFinite else {
            throw SessionFailure.invalidResponse
        }
        return AuthSession(accessToken: response.access_token, refreshToken: response.refresh_token,
                           authUserID: response.user.id, expiresAt: Date(timeIntervalSince1970: response.expires_at))
    }

    func capability(_ session: AuthSession, createIfNeeded: Bool) async throws -> IdentityCapability {
        do {
            return try await rpc.rpc(createIfNeeded ? "identity_ensure_account" : "identity_context",
                                     body: Empty(), bearer: session.accessToken, response: IdentityCapability.self)
        } catch { throw Self.mapRPC(error) }
    }

    func context(_ session: AuthSession, createIfNeeded: Bool) async throws -> AuthenticatedContext {
        do {
            let status = try await rpc.rpc("account_status_get", body: Empty(),
                                           bearer: session.accessToken, response: AccountStatus.self)
            if status.accountState != "normal" {
                // Bind the domain accountId for the Q6 safety surface
                // from identity_context (readable while restricted;
                // a revoked guard — deletion-pending — refuses, and
                // safety is denied there regardless). The Auth user
                // UUID is never substituted for the domain ID.
                let capability = try? await capability(
                    session, createIfNeeded: false)
                return .restricted(status, capability)
            }
        } catch let error as FoundationAPIError {
            guard createIfNeeded, error == .server(code: "RESOURCE_NOT_FOUND", status: 404) else {
                throw Self.mapRPC(error)
            }
        } catch { throw Self.mapRPC(error) }
        return .normal(try await capability(session, createIfNeeded: createIfNeeded))
    }

    func logout(_ session: AuthSession) async throws {
        // Even an expired stored session can be revoked after rotating its
        // refresh token. Failure is surfaced; no silent server logout claim.
        let active: AuthSession
        if session.expiresAt > Date() { active = session }
        else { active = try await refresh(session) }
        do {
            let result = try await rpc.rpc("identity_end_session", body: Empty(), bearer: active.accessToken,
                                           response: Revocation.self)
            guard result.revoked else { throw SessionFailure.invalidResponse }
        } catch { throw Self.mapRPC(error) }
        _ = try await request(path: "auth/v1/logout", query: URLQueryItem(name: "scope", value: "local"),
                              body: [:], bearer: active.accessToken)
    }

    private func request(path: String, query: URLQueryItem, body: [String: String], bearer: String? = nil) async throws -> Data {
        guard var components = URLComponents(url: environment.baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false)
        else { throw SessionFailure.configuration }
        components.queryItems = [query]
        guard let url = components.url else { throw SessionFailure.configuration }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue(environment.publicKey, forHTTPHeaderField: "apikey")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let bearer {
            guard bearer.range(of: "^[A-Za-z0-9._-]+$", options: .regularExpression) != nil else {
                throw SessionFailure.authentication
            }
            request.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization")
        }
        request.httpBody = try JSONEncoder().encode(body)
        let data: Data
        let response: URLResponse
        do {
            try Task.checkCancellation()
            (data, response) = try await transport(request)
            try Task.checkCancellation()
        } catch is CancellationError { throw CancellationError() }
        catch let error as URLError where error.code == .cancelled { throw CancellationError() }
        catch { throw SessionFailure.network }
        guard let http = response as? HTTPURLResponse else { throw SessionFailure.invalidResponse }
        if [400,401,403,422].contains(http.statusCode) { throw SessionFailure.authentication }
        if http.statusCode == 429 || http.statusCode >= 500 { throw SessionFailure.network }
        guard (200..<300).contains(http.statusCode) else { throw SessionFailure.invalidResponse }
        return data
    }

    private static func mapRPC(_ error: Error) -> Error {
        if let failure = error as? SessionFailure { return failure }
        if error is CancellationError { return error }
        guard let rpc = error as? FoundationAPIError else { return SessionFailure.invalidResponse }
        switch rpc {
        case .authentication: return SessionFailure.authentication
        case .server(_, let status) where [401,403,404].contains(status): return SessionFailure.authentication
        case .server(_, let status) where status == 429 || status >= 500: return SessionFailure.network
        case .transport, .transientTransport, .retryAfter: return SessionFailure.network
        case .configuration: return SessionFailure.configuration
        default: return SessionFailure.invalidResponse
        }
    }
}
#endif
