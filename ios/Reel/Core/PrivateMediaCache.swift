import Foundation
import ImageIO

struct PrivateImage: @unchecked Sendable {
    let image: CGImage
    var bytes: Int { image.bytesPerRow * image.height }
}

actor PrivateMediaCache {
    struct Key: Hashable, Sendable {
        let identity: SessionIdentity
        let resource: UUID
        let revision: String
        let variant: Variant
        enum Variant: Hashable, Sendable { case profileThumbnail, profileOriginal, moment }
    }

    private struct Flight {
        let id: UUID
        let task: Task<PrivateImage, Error>
        var consumers: Set<UUID>
    }

    private let budget = 24 * 1024 * 1024
    private var loaded: [(Key,PrivateImage)] = []
    private var flights: [Key: Flight] = [:]

    func image(_ key: Key, load: @escaping @Sendable () async throws -> Data) async throws -> PrivateImage {
        try Task.checkCancellation()
        if let index = loaded.firstIndex(where: { $0.0 == key }) {
            let hit = loaded.remove(at: index)
            loaded.append(hit)
            return hit.1
        }
        let consumer = UUID()
        let flight: Flight
        if var existing = flights[key] {
            existing.consumers.insert(consumer)
            flight = existing
        } else {
            guard flights.count < 8 else { throw ReelBackendError.unavailable }
            flight = Flight(id: UUID(), task: Task {
                let data = try await load()
                try Task.checkCancellation()
                guard data.count <= 950_000,
                      let source = CGImageSourceCreateWithData(data as CFData, nil),
                      let decoded = CGImageSourceCreateThumbnailAtIndex(source,0,[
                        kCGImageSourceThumbnailMaxPixelSize: key.variant == .profileThumbnail ? 256 : 1_200,
                        kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceCreateThumbnailWithTransform: true
                      ] as CFDictionary) else { throw ReelBackendError.invalidResponse }
                return PrivateImage(image: decoded)
            }, consumers: [consumer])
        }
        flights[key] = flight
        return try await withTaskCancellationHandler {
            defer { release(key, flight: flight.id, consumer: consumer) }
            let result = try await flight.task.value
            try Task.checkCancellation()
            guard flights[key]?.id == flight.id else { throw ReelBackendError.superseded }
            if !loaded.contains(where: { $0.0 == key }) {
                loaded.append((key,result))
                while loaded.count > 48 || loaded.reduce(0,{ $0 + $1.1.bytes }) > budget { loaded.removeFirst() }
            }
            return result
        } onCancel: {
            Task { await self.release(key, flight: flight.id, consumer: consumer) }
        }
    }

    func invalidate(_ account: UUID, resource: UUID? = nil) {
        func matches(_ key: Key) -> Bool {
            key.identity.account == account && (resource == nil || key.resource == resource)
        }
        loaded.removeAll { matches($0.0) }
        for key in flights.keys.filter(matches) { flights.removeValue(forKey: key)?.task.cancel() }
    }

    private func release(_ key: Key, flight id: UUID, consumer: UUID) {
        guard var current = flights[key], current.id == id else { return }
        current.consumers.remove(consumer)
        if current.consumers.isEmpty { flights.removeValue(forKey: key)?.task.cancel() }
        else { flights[key] = current }
    }
}
