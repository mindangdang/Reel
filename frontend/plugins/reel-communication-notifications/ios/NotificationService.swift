import Intents
import UserNotifications

/// Reel Communication Notifications (V17.3 Workstream C).
///
/// Genuine iOS communication notification: builds an `INSendMessageIntent`
/// from the validated `reelComm` payload (contract v1, see
/// `frontend/src/lib/push-contract.ts`), donates an incoming `INInteraction`,
/// and returns `content.updating(from:)` so iOS renders the sender avatar
/// and name/group name natively. This is not an image attachment.
///
/// Failure policy: any validation, download, donation, or update failure
/// delivers the original ordinary notification unchanged. A valid message
/// notification is never suppressed by this extension.
final class NotificationService: UNNotificationServiceExtension {
    private var contentHandler: ((UNNotificationContent) -> Void)?
    private var originalContent: UNNotificationContent?
    private let lock = NSLock()
    private var delivered = false

    override func didReceive(
        _ request: UNNotificationRequest,
        withContentHandler contentHandler: @escaping (UNNotificationContent) -> Void
    ) {
        self.contentHandler = contentHandler
        originalContent = request.content
        Task {
            let updated = await Self.communicationContent(from: request.content)
            deliver(updated ?? request.content)
        }
    }

    override func serviceExtensionTimeWillExpire() {
        // Best attempt: the ordinary notification, never nothing.
        if let originalContent { deliver(originalContent) }
    }

    private func deliver(_ content: UNNotificationContent) {
        lock.lock()
        defer { lock.unlock() }
        guard !delivered else { return }
        delivered = true
        contentHandler?(content)
    }

    // MARK: - Payload validation (mirrors push-contract.ts v1)

    private struct Payload {
        let kind: String
        let messageId: String
        let senderId: String
        let senderName: String
        let avatarURL: URL?
        let conversationId: String
        let conversationType: String
        let groupName: String?
        let others: [(id: String, name: String)]
        let preview: String?
    }

    private static func isUUID(_ value: String) -> Bool { UUID(uuidString: value) != nil }

    private static func parse(_ content: UNNotificationContent) -> Payload? {
        let userInfo = content.userInfo
        // Expo Push places `data` fields at the APNs payload root; accept a
        // nested `data` dictionary too so a provider change degrades safely.
        let root = (userInfo["data"] as? [String: Any]) ?? userInfo
        guard let comm = root["reelComm"] as? [String: Any],
              (comm["v"] as? NSNumber)?.intValue == 1,
              let kind = comm["kind"] as? String,
              ["direct_message", "group_message", "moment_reply"].contains(kind),
              let messageId = comm["messageId"] as? String, isUUID(messageId),
              let sender = comm["sender"] as? [String: Any],
              let senderId = sender["id"] as? String, isUUID(senderId),
              let senderName = sender["name"] as? String,
              !senderName.isEmpty, senderName.count <= 40,
              let conversation = comm["conversation"] as? [String: Any],
              let conversationId = conversation["id"] as? String, isUUID(conversationId),
              let conversationType = conversation["type"] as? String,
              let path = comm["path"] as? String, path.hasPrefix("/"), path.count <= 200
        else { return nil }

        if kind == "direct_message", conversationType != "direct" { return nil }
        if kind != "direct_message", conversationType != "group" { return nil }

        var avatarURL: URL?
        if let rawAvatar = sender["avatarUrl"] as? String {
            guard let url = URL(string: rawAvatar), url.scheme == "https",
                  let expiryRaw = sender["avatarExpiresAt"] as? String,
                  let expiry = ISO8601DateFormatter().date(from: expiryRaw),
                  expiry > Date()
            else { return nil } // expired/malformed avatar reference: ordinary notification
            avatarURL = url
        }

        var others: [(id: String, name: String)] = []
        if let rawOthers = conversation["others"] as? [[String: Any]] {
            guard rawOthers.count <= 8 else { return nil }
            for other in rawOthers {
                guard let id = other["id"] as? String, isUUID(id), id != senderId,
                      let name = other["name"] as? String, !name.isEmpty, name.count <= 40
                else { return nil }
                others.append((id, name))
            }
        }

        let groupName = conversation["groupName"] as? String
        if let groupName, groupName.isEmpty || groupName.count > 60 { return nil }
        let preview = comm["preview"] as? String
        if let preview, preview.count > 160 { return nil }

        return Payload(
            kind: kind, messageId: messageId, senderId: senderId, senderName: senderName,
            avatarURL: avatarURL, conversationId: conversationId,
            conversationType: conversationType, groupName: groupName,
            others: others, preview: preview
        )
    }

    // MARK: - Avatar download (short-lived signed URL, narrowly scoped)

    private static func downloadAvatar(_ url: URL) async -> INImage? {
        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        request.cachePolicy = .reloadIgnoringLocalCacheData // no persistent avatar cache
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 8
        config.timeoutIntervalForResource = 10
        do {
            let (data, response) = try await URLSession(configuration: config).data(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                  data.count <= 512 * 1024,
                  (http.value(forHTTPHeaderField: "Content-Type") ?? "").hasPrefix("image/")
            else { return nil }
            return INImage(imageData: data)
        } catch {
            return nil // avatar failure still yields a communication notification without a photo
        }
    }

    // MARK: - Intent construction

    private static func person(id: String, name: String, image: INImage?) -> INPerson {
        INPerson(
            personHandle: INPersonHandle(value: id, type: .unknown),
            nameComponents: nil,
            displayName: name,
            image: image,
            contactIdentifier: nil,
            customIdentifier: id
        )
    }

    private static func communicationContent(from content: UNNotificationContent) async -> UNNotificationContent? {
        guard #available(iOS 15.0, *), let payload = parse(content) else { return nil }

        let avatar = payload.avatarURL != nil ? await downloadAvatar(payload.avatarURL!) : nil
        let sender = person(id: payload.senderId, name: payload.senderName, image: avatar)
        // Recipients: other group participants only. The current user is the
        // implied recipient and must not be included (Apple guidance).
        let recipients: [INPerson]? = payload.conversationType == "group" && !payload.others.isEmpty
            ? payload.others.map { person(id: $0.id, name: $0.name, image: nil) }
            : nil
        let speakableGroupName = payload.conversationType == "group"
            ? payload.groupName.map { INSpeakableString(spokenPhrase: $0) }
            : nil

        let intent = INSendMessageIntent(
            recipients: recipients,
            outgoingMessageType: .outgoingMessageText,
            content: payload.preview ?? content.body,
            speakableGroupName: speakableGroupName,
            conversationIdentifier: payload.conversationId,
            serviceName: nil,
            sender: sender,
            attachments: nil
        )
        if let avatar, speakableGroupName != nil {
            intent.setImage(avatar, forParameterNamed: \INSendMessageIntent.speakableGroupName)
        }

        let interaction = INInteraction(intent: intent, response: nil)
        interaction.direction = .incoming
        do {
            try await interaction.donate()
            return try content.updating(from: intent)
        } catch {
            return nil
        }
    }
}
