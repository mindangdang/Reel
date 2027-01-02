import Foundation

// S3-F integration: InboxService over the existing
// formation_inbox_list / formation_inbox_mark_read RPCs.
// Payloads stay opaque refs only; destination kinds map
// 1:1 from the .029 kind list (unknown preserved).
struct ServerInboxService: InboxService {
    let api: FormationAPI

    func list(limit: Int?) async throws -> [InboxEvent] {
        let result = try await api.formationInbox(limit: limit)
        return result.events.map {
            InboxEvent(eventId: $0.eventId, eventType: $0.eventType,
                       destinationKind: InboxKind(
                           rawValue: $0.destinationKind.rawValue),
                       destinationId: $0.destinationId,
                       createdAt: $0.createdAt, readAt: $0.readAt)
        }
    }

    func markRead(eventId: UUID) async throws {
        let result = try await api.markInboxRead(eventId: eventId)
        guard result.read else { throw FoundationAPIError.invalidResponse }
    }
}
