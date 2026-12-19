import Foundation
import Security
import Supabase
import UIKit
import UserNotifications

struct NotificationDestination: Decodable {
    let kind: String
    let resource: String?
    let id: UUID?
    var routeID: String { kind + (id?.uuidString ?? "") }
}

struct PushTap: Sendable {
    let event: UUID
    let account: UUID

    init?(_ payload: [AnyHashable: Any]) {
        let fields = payload["data"] as? [AnyHashable: Any] ?? payload
        guard (fields["v"] as? NSNumber)?.intValue == 1,
              let e = fields["eventId"] as? String, let event = UUID(uuidString: e),
              let a = fields["accountId"] as? String, let account = UUID(uuidString: a) else { return nil }
        self.account = account
        self.event = event
    }
}

@MainActor
final class ReelAppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    var tokenHandler: ((Data) -> Void)?
    var tapHandler: ((PushTap) -> Void)?
    private(set) var token: Data?
    private(set) var pending: PushTap?

    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        token = deviceToken
        tokenHandler?(deviceToken)
    }

    func receive(_ tap: PushTap) {
        if let tapHandler { tapHandler(tap) }
        else { pending = tap }
    }

    func clearPending() { pending = nil }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse, withCompletionHandler completionHandler: @escaping () -> Void) {
        if let tap = PushTap(response.notification.request.content.userInfo) {
            Task { @MainActor in self.receive(tap) }
        }
        completionHandler()
    }
}

@MainActor
@Observable
final class NativePush {
    private struct Installation: Codable {
        let secret: String
        var revision: Int
        var pendingRevocation: Bool
    }
    private struct BindingRequest: Encodable {
        let secret: String
        let revision: Int
        var account: UUID? = nil
        var device_token: String? = nil
        var environment: String? = nil
        var version: String? = nil
    }
    private struct Binding: Decodable { let registered: Bool }
    private struct Event: Encodable { let event: UUID }

    let backend: ReelBackend
    private let keychain: ReelKeychainStorage
    private var token: Data?
    private var consent = false
    private var pending: PushTap?
    var destination: NotificationDestination?
    var registrationProblem: String?

    init(backend: ReelBackend) {
        self.backend = backend
        keychain = ReelKeychainStorage(service: "app.reel.apns." + backend.configuration.storageScope)
    }

    func receivedToken(_ token: Data) {
        self.token = token
        Task { await reconcile() }
    }

    func receive(_ tap: PushTap) {
        if let session = backend.identity {
            guard tap.account == session.account else { return }
            Task { await destinationFor(tap.event, lease: session) }
        } else { pending = tap }
    }

    func onSession(_ allow: Bool) async {
        consent = allow
        if let lease = backend.identity, let pending {
            self.pending = nil
            if pending.account == lease.account { await destinationFor(pending.event, lease: lease) }
        }
        await reconcile()
    }

    func destinationFor(_ event: UUID, lease: SessionIdentity? = nil) async {
        guard let current = lease ?? backend.identity else { return }
        do {
            try backend.verify(current)
            let resolved: NotificationDestination = try await backend.rpc("native_push_destination", Event(event: event))
            try backend.verify(current)
            destination = resolved
        } catch {
            if backend.identity == current {
                destination = NotificationDestination(kind: "inbox", resource: nil, id: nil)
            }
        }
    }

    func requestPermission() async throws -> Bool {
        try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert,.sound,.badge])
    }

    func prepareSignOut() throws {
        consent = false
        destination = nil
        pending = nil
        token = nil
        UIApplication.shared.unregisterForRemoteNotifications()
        let center = UNUserNotificationCenter.current()
        center.removeAllDeliveredNotifications()
        center.removeAllPendingNotificationRequests()
        Task { try? await center.setBadgeCount(0) }
        if var installation = try read() {
            installation.pendingRevocation = true
            try save(installation)
        }
    }

    func reconcile() async {
        let lease = backend.identity
        let permission = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        guard lease == backend.identity else { return }
        let permitted = permission == .authorized || permission == .provisional || permission == .ephemeral
        do {
            var installation = try read()
            if let previous = installation, previous.pendingRevocation || !consent || !permitted || lease == nil {
                let updated = try advance(previous, pending: true)
                let request = BindingRequest(secret: updated.secret, revision: updated.revision)
                let _: Binding = try await backend.rpc("reconcile_apns_installation", request, access: .optionalSession)
                // Keep the latest revision if another lifecycle event raced this request.
                if try read()?.revision == updated.revision {
                    installation = updated
                    installation?.pendingRevocation = false
                    if let installation { try save(installation) }
                }
            }
            guard consent, permitted, let lease, backend.identity == lease else { return }
            guard let environment = Bundle.main.object(forInfoDictionaryKey: "REEL_APNS_ENVIRONMENT") as? String,
                  ["sandbox","production"].contains(environment) else { throw ReelBackendError.configuration }
            guard let token else { UIApplication.shared.registerForRemoteNotifications(); return }
            let start = try installation ?? Installation(secret: LiveOnboardingService.secureToken(), revision: 0, pendingRevocation: false)
            let revision = try advance(start, pending: false)
            let request = BindingRequest(secret: revision.secret, revision: revision.revision, account: lease.account,
                device_token: token.map { String(format: "%02x",$0) }.joined(), environment: environment,
                version: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
            let result: Binding = try await backend.rpc("reconcile_apns_installation", request)
            guard backend.identity == lease, try read()?.revision == revision.revision else { return }
            if !result.registered { throw ReelBackendError.unavailable }
            registrationProblem = nil
        } catch {
            if backend.identity == lease { registrationProblem = error.localizedDescription }
        }
    }

    private func advance(_ installation: Installation, pending: Bool) throws -> Installation {
        let stored = try read()
        var updated = installation
        updated.revision = max(installation.revision, stored?.revision ?? 0) + 1
        updated.pendingRevocation = pending
        try save(updated)
        return updated
    }

    private func save(_ value: Installation) throws {
        try keychain.store(key: "installation", value: JSONEncoder().encode(value))
    }

    private func read() throws -> Installation? {
        guard let data = try keychain.retrieve(key: "installation") else { return nil }
        return try JSONDecoder().decode(Installation.self, from: data)
    }
}
