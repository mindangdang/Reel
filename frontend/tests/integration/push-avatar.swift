import Foundation

@main
struct AvatarRegression {
    static func main() {
        let clock = ISO8601DateFormatter().date(from: "2026-12-17T06:00:00Z")!
        let url = "https://storage.example.test/avatar.jpeg"
        for (value, expected) in [
            (CommandLine.arguments[1], true),
            ("2026-12-17T07:00:00Z", true),
            ("2026-12-17T05:59:00.000Z", false),
            ("2026-12-17T06:00:00Z", false),
            ("not-a-time", false),
        ] {
            let reference = NotificationAvatar.avatarReference(
                sender: ["avatarUrl": url, "avatarExpiresAt": value], now: clock
            )
            precondition((reference != nil) == expected, value)
        }
        precondition(NotificationAvatar.avatarReference(sender: ["avatarUrl": url], now: clock) == nil)
        print("PASS Swift avatar reference with JavaScript ISO timestamp, whole seconds, expiry, and malformed input")
    }
}
