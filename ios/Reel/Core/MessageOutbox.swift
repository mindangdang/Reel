import Foundation

struct ConversationID: Codable, Hashable, Sendable {
    enum Scope: String, Codable, Sendable { case group, direct }
    let scope: Scope
    let id: UUID
}

struct MessageAcknowledgement: Codable, Sendable {
    let id: UUID
    let clientId: UUID
    let createdAt: String
    let duplicate: Bool
}

struct PendingMessage: Codable, Identifiable, Sendable {
    enum State: String, Codable, Sendable { case queued, sending, failed, rejected, acknowledged }
    let id: UUID
    let owner: UUID
    let conversation: ConversationID
    let text: String
    let replyID: UUID?
    let promptID: UUID?
    let created: Date
    var state: State
    var attempts: Int
    var nextRetry: Date
    var acknowledgement: MessageAcknowledgement?
    var manualRetry: Bool? = nil
}

enum OutboxError: LocalizedError {
    case limit, invalid, storage, expired
    var errorDescription: String? {
        switch self {
        case .limit: "전송 대기 메시지가 50개예요. 기존 메시지를 확인해 주세요."
        case .invalid: "메시지 내용을 확인해 주세요."
        case .storage: "메시지를 기기에 저장하지 못했어요."
        case .expired: "자동 재시도 시간이 지났어요."
        }
    }
}

actor MessageOutbox {
    private struct DiskState: Codable {
        let version: Int
        var operations: [PendingMessage]
    }

    private let directory: URL
    private var loaded: [UUID: DiskState] = [:]
    private var generations: [UUID: UUID] = [:]
    private var retiredSequence: UInt64 = 0
    private let maxOperations = 50
    private let maxAutomaticRetries = 5
    private let automaticAge: TimeInterval = 86_400

    init(directory: URL = URL.applicationSupportDirectory.appending(path: "ReelOutbox")) {
        self.directory = directory
    }

    func open(_ lease: SessionIdentity) throws {
        guard lease.sequence > retiredSequence else { throw ReelBackendError.superseded }
        if generations[lease.account] == lease.generation { return }
        let url = file(for: lease.account)
        var state = DiskState(version: 1, operations: [])
        if FileManager.default.fileExists(atPath: url.path) {
            do {
                let data = try Data(contentsOf: url)
                state = try JSONDecoder().decode(DiskState.self, from: data)
                guard data.count <= 512_000, state.version == 1,
                      state.operations.count <= maxOperations,
                      state.operations.allSatisfy({ $0.owner == lease.account }) else { throw OutboxError.storage }
            } catch { throw OutboxError.storage }
        }
        for index in state.operations.indices where state.operations[index].state == .sending {
            state.operations[index].state = .queued
        }
        try persist(state, owner: lease.account)
        generations[lease.account] = lease.generation
    }

    func entries(_ lease: SessionIdentity, in conversation: ConversationID) throws -> [PendingMessage] {
        var state = try checked(lease)
        let now = Date()
        var changed = false
        for index in state.operations.indices where state.operations[index].state == .queued {
            let item = state.operations[index]
            if item.manualRetry != true && (now.timeIntervalSince(item.created) > automaticAge || item.attempts > maxAutomaticRetries) {
                state.operations[index].state = .failed
                changed = true
            }
        }
        if changed { try persist(state, owner: lease.account) }
        return state.operations.filter { $0.conversation == conversation }
    }

    func enqueue(_ lease: SessionIdentity, in conversation: ConversationID, text: String,
                 reply: UUID?, prompt: UUID? = nil) throws {
        var state = try checked(lease)
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty, body.unicodeScalars.count <= (conversation.scope == .direct ? 400 : 1_000) else { throw OutboxError.invalid }
        guard state.operations.count < maxOperations else { throw OutboxError.limit }
        let now = Date()
        state.operations.append(PendingMessage(id: UUID(), owner: lease.account, conversation: conversation,
            text: body, replyID: reply, promptID: prompt, created: now, state: .queued, attempts: 0, nextRetry: now))
        try persist(state, owner: lease.account)
    }

    func claim(_ lease: SessionIdentity, in conversation: ConversationID) throws -> PendingMessage? {
        guard let eligible = try entries(lease, in: conversation).first(where: {
            $0.state == .queued && $0.nextRetry <= Date()
        }) else { return nil }
        return try change(lease, id: eligible.id) { item in
            item.state = .sending
            item.manualRetry = nil
            item.attempts += 1
        }
    }

    func ack(_ lease: SessionIdentity, id: UUID, result: MessageAcknowledgement) throws {
        guard id == result.clientId else { throw OutboxError.invalid }
        _ = try change(lease, id: id) { operation in
            operation.acknowledgement = result
            operation.state = .acknowledged
        }
    }

    func failure(_ lease: SessionIdentity, id: UUID, permanent: Bool) throws {
        _ = try change(lease, id: id) { item in
            if item.state != .sending { return }
            if permanent { item.state = .rejected }
            else if item.attempts > maxAutomaticRetries || Date().timeIntervalSince(item.created) > automaticAge {
                item.state = .failed
            } else {
                item.state = .queued
                item.nextRetry = Date().addingTimeInterval(min(300, pow(2, Double(item.attempts)) * 3))
            }
        }
    }

    func retry(_ lease: SessionIdentity, id: UUID) throws {
        _ = try change(lease, id: id) { item in
            guard item.state == .failed else { return }
            item.state = .queued
            item.manualRetry = true
            item.nextRetry = Date()
        }
    }

    func reconcile(_ lease: SessionIdentity, in conversation: ConversationID, observed: Set<UUID>) throws {
        var state = try checked(lease)
        let count = state.operations.count
        state.operations.removeAll { $0.conversation == conversation && observed.contains($0.id) }
        if count != state.operations.count { try persist(state, owner: lease.account) }
    }

    func discard(_ lease: SessionIdentity, id: UUID) throws {
        var state = try checked(lease)
        state.operations.removeAll { $0.id == id && $0.state != .sending }
        try persist(state, owner: lease.account)
    }

    func revoke(_ lease: SessionIdentity, conversation: ConversationID) throws {
        var state = try checked(lease)
        state.operations.removeAll { $0.conversation == conversation }
        try persist(state, owner: lease.account)
    }

    func clear(_ lease: SessionIdentity) throws {
        retiredSequence = max(retiredSequence, lease.sequence)
        guard generations[lease.account] == nil || generations[lease.account] == lease.generation else {
            throw ReelBackendError.superseded
        }
        generations.removeValue(forKey: lease.account)
        loaded.removeValue(forKey: lease.account)
        let url = file(for: lease.account)
        if FileManager.default.fileExists(atPath: url.path) { try FileManager.default.removeItem(at: url) }
    }

    private func checked(_ lease: SessionIdentity) throws -> DiskState {
        guard generations[lease.account] == lease.generation, let state = loaded[lease.account] else {
            throw ReelBackendError.superseded
        }
        return state
    }

    @discardableResult
    private func change(_ lease: SessionIdentity, id: UUID, _ change: (inout PendingMessage) -> Void) throws -> PendingMessage? {
        var state = try checked(lease)
        guard let index = state.operations.firstIndex(where: { $0.id == id }) else { return nil }
        change(&state.operations[index])
        try persist(state, owner: lease.account)
        return state.operations[index]
    }

    private func file(for owner: UUID) -> URL { directory.appending(path: owner.uuidString + ".json") }

    private func persist(_ state: DiskState, owner: UUID) throws {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
            var folder = directory
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try folder.setResourceValues(values)
            try JSONEncoder().encode(state).write(to: file(for: owner), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            loaded[owner] = state
        } catch { throw OutboxError.storage }
    }
}
