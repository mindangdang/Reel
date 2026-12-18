import CoreTransferable
import Foundation
import ImageIO
import UniformTypeIdentifiers

struct ImportedPhoto: Transferable {
    let bytes: Data
    static let maxSourceBytes = 12_000_000

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { source in
            let size = try source.file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
            guard size > 0, size <= maxSourceBytes else { throw ReelBackendError.invalidResponse }
            let bytes = try Data(contentsOf: source.file)
            guard bytes.count <= maxSourceBytes else { throw ReelBackendError.invalidResponse }
            return ImportedPhoto(bytes: bytes)
        }
    }
}

enum NativeImagePreparation {
    static func jpeg(_ source: Data) throws -> Data {
        guard let image = CGImageSourceCreateWithData(source as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(image,0,nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0, width <= 9_000, height <= 9_000,
              width * height <= 60_000_000,
              let thumbnail = CGImageSourceCreateThumbnailAtIndex(image,0,[
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 1_200
              ] as CFDictionary) else { throw ReelBackendError.invalidResponse }

        for quality in [0.82,0.70,0.55,0.42] {
            let result = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(result,UTType.jpeg.identifier as CFString,1,nil) else {
                throw ReelBackendError.invalidResponse
            }
            CGImageDestinationAddImage(destination,thumbnail,[kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
            if CGImageDestinationFinalize(destination), result.length <= 950_000 { return result as Data }
        }
        throw ReelBackendError.invalidResponse
    }
}

struct MomentDraft: Codable, Identifiable, Sendable {
    let id: UUID
    let owner: UUID
    let room: UUID
    let caption: String
    let createdAt: Date
}

actor MomentDraftStore {
    private let base: URL
    private var generations: [UUID: UUID] = [:]
    private var retiredSequence: UInt64 = 0

    init(base: URL = URL.applicationSupportDirectory.appending(path: "ReelMomentDrafts")) { self.base = base }

    func open(_ lease: SessionIdentity) throws {
        guard lease.sequence > retiredSequence else { throw ReelBackendError.superseded }
        if generations[lease.account] == lease.generation { return }
        try ensureDirectory(base)
        try ensureDirectory(ownerDirectory(lease.account))
        generations[lease.account] = lease.generation
    }

    func find(_ lease: SessionIdentity, room: UUID) throws -> MomentDraft? {
        try check(lease)
        return try list(lease).first { $0.room == room }
    }

    func create(_ lease: SessionIdentity, room: UUID, photo: Data, caption: String) throws -> MomentDraft {
        try check(lease)
        let current = try list(lease)
        guard current.count < 5, !current.contains(where: { $0.room == room }),
              !photo.isEmpty, photo.count <= ImportedPhoto.maxSourceBytes,
              caption.unicodeScalars.count <= 160 else { throw OutboxError.invalid }
        let prepared = try NativeImagePreparation.jpeg(photo)
        let draft = MomentDraft(id: UUID(), owner: lease.account, room: room, caption: caption, createdAt: .now)
        let staged = ownerDirectory(lease.account).appending(path: ".stage-" + draft.id.uuidString)
        let destination = draftDirectory(draft)
        try ensureDirectory(staged)
        do {
            try store(photo, in: staged.appending(path: "source"))
            try store(prepared, in: staged.appending(path: "prepared.jpg"))
            try store(JSONEncoder().encode(draft), in: staged.appending(path: "draft.json"))
            try FileManager.default.moveItem(at: staged, to: destination)
        } catch {
            try? FileManager.default.removeItem(at: staged)
            throw error
        }
        return draft
    }

    func prepared(_ lease: SessionIdentity, draft: MomentDraft) throws -> Data {
        try check(lease)
        guard lease.account == draft.owner else { throw ReelBackendError.superseded }
        let file = draftDirectory(draft).appending(path: "prepared.jpg")
        let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard (1...950_000).contains(size) else { throw OutboxError.storage }
        return try Data(contentsOf: file)
    }

    func remove(_ lease: SessionIdentity, draft: MomentDraft) throws {
        try check(lease)
        guard lease.account == draft.owner else { throw ReelBackendError.superseded }
        let directory = draftDirectory(draft)
        if FileManager.default.fileExists(atPath: directory.path) { try FileManager.default.removeItem(at: directory) }
    }

    func clear(_ lease: SessionIdentity) throws {
        retiredSequence = max(retiredSequence, lease.sequence)
        guard generations[lease.account] == nil || generations[lease.account] == lease.generation else {
            throw ReelBackendError.superseded
        }
        generations.removeValue(forKey: lease.account)
        let directory = ownerDirectory(lease.account)
        if FileManager.default.fileExists(atPath: directory.path) { try FileManager.default.removeItem(at: directory) }
    }

    private func list(_ lease: SessionIdentity) throws -> [MomentDraft] {
        let directory = ownerDirectory(lease.account)
        return try FileManager.default.contentsOfDirectory(at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey,.isDirectoryKey]).compactMap { item in
            if item.lastPathComponent.hasPrefix(".stage-") {
                let properties = try item.resourceValues(forKeys: [.contentModificationDateKey])
                if let date = properties.contentModificationDate, Date().timeIntervalSince(date) > 86_400 {
                    try FileManager.default.removeItem(at: item)
                }
                return nil
            }
            guard (try item.resourceValues(forKeys: [.isDirectoryKey])).isDirectory == true,
                  let id = UUID(uuidString: item.lastPathComponent) else { return nil }
            let file = item.appending(path: "draft.json")
            guard (try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) <= 4_096 else { throw OutboxError.storage }
            let draft = try JSONDecoder().decode(MomentDraft.self, from: Data(contentsOf: file))
            guard draft.id == id, draft.owner == lease.account else { throw OutboxError.storage }
            return draft
        }
    }

    private func check(_ lease: SessionIdentity) throws {
        guard generations[lease.account] == lease.generation else { throw ReelBackendError.superseded }
    }

    private func ownerDirectory(_ owner: UUID) -> URL { base.appending(path: owner.uuidString) }
    private func draftDirectory(_ draft: MomentDraft) -> URL { ownerDirectory(draft.owner).appending(path: draft.id.uuidString) }

    private func ensureDirectory(_ directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
        var directory = directory
        var properties = URLResourceValues()
        properties.isExcludedFromBackup = true
        try directory.setResourceValues(properties)
    }

    private func store(_ data: Data, in url: URL) throws {
        try data.write(to: url, options: [.atomic,.completeFileProtectionUntilFirstUserAuthentication])
    }
}
