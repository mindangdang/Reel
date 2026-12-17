import Intents
import ImageIO
import Foundation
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
        let root = (userInfo["data"] as? [AnyHashable: Any]) ?? userInfo
        guard (root["v"] as? NSNumber)?.intValue == 1,
              let account = root["accountId"] as? String, isUUID(account),
              let eventId = root["eventId"] as? String, isUUID(eventId),
              let comm = root["reelComm"] as? [String: Any],
              (comm["v"] as? NSNumber)?.intValue == 1,
              comm["eventId"] as? String == eventId,
              let kind = comm["kind"] as? String,
              root["kind"] as? String == kind,
              ["direct_message", "group_message", "moment_reply"].contains(kind),
              let messageId = comm["messageId"] as? String, isUUID(messageId),
              let sender = comm["sender"] as? [String: Any],
              let senderId = sender["id"] as? String, isUUID(senderId),
              let senderName = sender["name"] as? String,
              !senderName.isEmpty, senderName.count <= 40,
              let conversation = comm["conversation"] as? [String: Any],
              let conversationId = conversation["id"] as? String, isUUID(conversationId),
              let conversationType = conversation["type"] as? String,
              let path = comm["path"] as? String, root["path"] as? String == path,
              root["conversationId"] as? String == conversationId
        else { return nil }

        if kind == "direct_message" {
            guard conversationType == "direct", path == "/activity-conversation/\(conversationId)?scope=private" else { return nil }
        } else {
            guard conversationType == "group", path == "/group/\(conversationId)" else { return nil }
        }

        let avatarURL = NotificationAvatar.avatarReference(sender: sender, now: Date())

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
            let session = URLSession(configuration: config)
            defer { session.invalidateAndCancel() }
            let (bytes, response) = try await session.bytes(for: request)
            let limit = 512 * 1024
            guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                  http.url?.scheme == "https", http.url?.host == url.host,
                  http.expectedContentLength <= Int64(limit),
                  ["image/jpeg", "image/png"].contains(http.mimeType ?? "")
            else { return nil }
            var data = Data()
            for try await byte in bytes {
                guard data.count < limit else { return nil }
                data.append(byte)
            }
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let metadata = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let width = metadata[kCGImagePropertyPixelWidth] as? Int,
                  let height = metadata[kCGImagePropertyPixelHeight] as? Int,
                  (1...1024).contains(width), (1...1024).contains(height)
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
        let interaction = INInteraction(intent: intent, response: nil)
        interaction.direction = .incoming
        do {
            try await interaction.donate()
            let display = (content.mutableCopy() as? UNMutableNotificationContent)
            if let preview = payload.preview, !preview.isEmpty { display?.body = preview }
            let notification: UNNotificationContent = display ?? content
            return try notification.updating(from: intent)
        } catch {
            return nil
        }
    }
}
