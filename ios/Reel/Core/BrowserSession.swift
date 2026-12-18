import AuthenticationServices
import UIKit

@MainActor
final class BrowserSession: NSObject, ASWebAuthenticationPresentationContextProviding {
    private var webSession: ASWebAuthenticationSession?

    func open(_ url: URL, callback: URL, expectedQuery: String) async throws -> URL {
        guard webSession == nil, let scheme = callback.scheme else { throw ReelBackendError.unavailable }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (result: CheckedContinuation<URL, Error>) in
                let session = ASWebAuthenticationSession(url: url, callbackURLScheme: scheme) { reply, error in
                    if let error { result.resume(throwing: error); return }
                    guard let reply, Self.valid(reply, callback: callback, required: expectedQuery) else {
                        result.resume(throwing: ReelBackendError.invalidResponse); return
                    }
                    result.resume(returning: reply)
                }
                session.presentationContextProvider = self
                session.prefersEphemeralWebBrowserSession = true
                webSession = session
                if !session.start() { result.resume(throwing: ReelBackendError.unavailable) }
            }
        } onCancel: {
            Task { @MainActor in self.cancel() }
        }
    }

    func cancel() { webSession?.cancel() }
    func reset() { webSession = nil }

    nonisolated static func valid(_ url: URL, callback: URL, required: String) -> Bool {
        guard url.scheme == callback.scheme, url.host == callback.host, url.path == callback.path,
              url.port == nil, url.user == nil, url.password == nil, url.fragment == nil,
              let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else { return false }
        let value = items.filter { $0.name == required }
        return value.count == 1 && !(value.first?.value?.isEmpty ?? true)
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first ?? ASPresentationAnchor()
    }
}
