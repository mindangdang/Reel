import Foundation

enum NotificationAvatar {
    static func avatarReference(sender: [String: Any], now: Date) -> URL? {
        guard let raw = sender["avatarUrl"] as? String,
              let url = URL(string: raw), url.scheme == "https", url.host != nil,
              url.user == nil, url.password == nil,
              let expiration = sender["avatarExpiresAt"] as? String else { return nil }
        let timestamp = ISO8601DateFormatter()
        timestamp.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let expiry = timestamp.date(from: expiration) ?? ISO8601DateFormatter().date(from: expiration)
        guard let expiry, expiry > now else { return nil }
        return url
    }
}
