import Supabase
import SwiftUI

struct MessageCursor: Codable {
    let beforeAt: String
    let beforeId: UUID
}

struct NativeMessage: Identifiable {
    let id: UUID
    let clientId: UUID?
    let text: String?
    let name: String?
    let createdAt: String
    let mine: Bool
    let replyText: String?
    let moment: MomentReference?
    let local: PendingMessage?

    struct MomentReference: Decodable { let id: UUID; let caption: String? }

    var replyPreview: String { moment?.caption ?? text ?? "공유한 사진" }
    var canReply: Bool { local == nil && (text != nil || moment != nil) }

    static func pending(_ item: PendingMessage) -> Self {
        Self(id: item.acknowledgement?.id ?? item.id, clientId: item.id, text: item.text, name: nil,
             createdAt: item.acknowledgement?.createdAt ?? ISO8601DateFormatter().string(from: item.created),
             mine: true, replyText: nil, moment: nil, local: item)
    }
}

private struct GroupMessage: Decodable {
    let id: UUID
    let author: UUID?
    let clientId: UUID?
    let text: String?
    let name: String?
    let createdAt: String
    let replyText: String?
    let replyMomentId: UUID?
    let moment: NativeMessage.MomentReference?

    func display(owner: UUID) -> NativeMessage {
        NativeMessage(id: id, clientId: clientId, text: text, name: name, createdAt: createdAt,
                      mine: author == owner, replyText: replyMomentId == nil ? replyText : "공유한 사진",
                      moment: moment, local: nil)
    }
}

private struct DirectMessage: Decodable {
    let id: UUID
    let clientId: UUID?
    let text: String
    let nickname: String
    let createdAt: String
    let mine: Bool

    var display: NativeMessage {
        NativeMessage(id: id, clientId: clientId, text: text, name: nickname, createdAt: createdAt,
                      mine: mine, replyText: nil, moment: nil, local: nil)
    }
}

private struct GroupPage: Decodable { let items: [GroupMessage]; let nextCursor: MessageCursor? }
private struct DirectPage: Decodable { let posts: [DirectMessage]; let nextCursor: MessageCursor? }
private struct ScopeRequest: Encodable {
    let scope = "private"
    let context: UUID
    var beforeAt: String? = nil
    var beforeId: UUID? = nil
    var text: String? = nil
    var clientId: UUID? = nil
}
private struct GroupPageRequest: Encodable {
    struct Window: Encodable { let id: UUID; let beforeAt: String?; let beforeId: UUID? }
    let body: Window
}
private struct GroupWrite: Encodable {
    let groupId: UUID
    let text: String
    let clientId: UUID
    let replyId: UUID?
    let promptId: UUID?
}
struct IgnoredResponse: Decodable { init(from decoder: Decoder) throws {} }

@MainActor
@Observable
final class ConversationModel {
    let conversation: ConversationID
    let backend: ReelBackend
    var draft = ""
    var reply: NativeMessage?
    var promptID: UUID?
    private(set) var enqueuing = false
    var problem: String?
    var loadingOlder = false
    var revoked = false
    private(set) var ready = false
    private(set) var cursor: MessageCursor?
    private(set) var pending: [PendingMessage] = []
    private var history: [UUID: NativeMessage] = [:]
    private var lease: SessionIdentity?
    private var refreshTask: Task<Void,Never>?
    private var flushing = false
    private var polling = false
    private var viewEpoch = UUID()

    init(conversation: ConversationID, backend: ReelBackend) {
        self.conversation = conversation
        self.backend = backend
    }

    var messages: [NativeMessage] {
        var rows = history
        let observed = Set(history.values.compactMap(\.clientId))
        for item in pending where !observed.contains(item.id) {
            let placeholder = NativeMessage.pending(item)
            rows[placeholder.id] = placeholder
        }
        return rows.values.sorted {
            let lhs = ($0.createdAt, $0.id.uuidString)
            let rhs = ($1.createdAt, $1.id.uuidString)
            return lhs < rhs
        }
    }

    func operate() async {
        guard let identity = backend.identity else { return }
        let view = viewEpoch
        do {
            try await backend.outbox.open(identity)
            try backend.verify(identity)
            guard view == viewEpoch, !Task.isCancelled else { return }
            lease = identity
            revoked = false
            await load(cursor: nil)
            guard ready, !revoked else { return }
            await withTaskGroup(of: Void.self) { tasks in
                tasks.addTask { await self.realtime(identity) }
                tasks.addTask { await self.maintenance(identity) }
                await tasks.waitForAll()
            }
        } catch { if view == viewEpoch { report(error) } }
    }

    func suspend() {
        lease = nil
        clear()
    }

    private func clear() {
        viewEpoch = UUID()
        refreshTask?.cancel()
        refreshTask = nil
        history.removeAll()
        pending.removeAll()
        cursor = nil
        ready = false
        draft = ""
        reply = nil
        promptID = nil
    }

    func loadOlder() async {
        guard ready, !loadingOlder, let cursor else { return }
        loadingOlder = true
        defer { loadingOlder = false }
        await load(cursor: cursor)
    }

    func queue() async {
        guard let lease, ready, !revoked, !enqueuing else { return }
        enqueuing = true
        let savedDraft = draft
        let savedReply = reply
        let selectedPrompt = promptID
        let view = viewEpoch
        do {
            try backend.verify(lease)
            try await backend.outbox.enqueue(lease, in: conversation, text: savedDraft,
                                             reply: savedReply?.id, prompt: selectedPrompt)
            if view == viewEpoch {
                if draft == savedDraft { draft = "" }
                if reply?.id == savedReply?.id { reply = nil }
                if promptID == selectedPrompt { promptID = nil }
            }
            let queued = try await backend.outbox.entries(lease, in: conversation)
            try backend.verify(lease)
            if view == viewEpoch { pending = queued }
        } catch {
            enqueuing = false
            if view == viewEpoch { report(error) }
            return
        }
        enqueuing = false
        if view == viewEpoch { await flush(lease) }
    }

    func resolve(_ operation: PendingMessage, discard: Bool) async {
        guard ready, !revoked, let lease else { return }
        let view = viewEpoch
        do {
            try backend.verify(lease)
            if discard { try await backend.outbox.discard(lease, id: operation.id) }
            else { try await backend.outbox.retry(lease, id: operation.id) }
            let queued = try await backend.outbox.entries(lease, in: conversation)
            try backend.verify(lease)
            guard view == viewEpoch else { return }
            pending = queued
            if !discard { await flush(lease) }
        } catch { if view == viewEpoch { report(error) } }
    }

    func load(cursor before: MessageCursor?) async {
        guard let lease else { return }
        let view = viewEpoch
        do {
            let next: MessageCursor?
            let rows: [NativeMessage]
            switch conversation.scope {
            case .group:
                let page: GroupPage = try await backend.rpc("group_messages_page",
                    GroupPageRequest(body: .init(id: conversation.id, beforeAt: before?.beforeAt, beforeId: before?.beforeId)))
                next = page.nextCursor; rows = page.items.map { $0.display(owner: lease.account) }
            case .direct:
                let page: DirectPage = try await backend.action("activity_connections", "conversation",
                    ScopeRequest(context: conversation.id, beforeAt: before?.beforeAt, beforeId: before?.beforeId))
                next = page.nextCursor; rows = page.posts.map(\.display)
            }
            try backend.verify(lease)
            guard view == viewEpoch else { return }
            if !ready || before != nil { self.cursor = next }
            for row in rows { history[row.id] = row }
            if history.count > 240 {
                let ids = messages.filter { $0.local == nil }.map(\.id)
                let trimmed = before == nil ? ids.dropLast(240) : ids.dropFirst(240)
                for id in trimmed { history.removeValue(forKey: id) }
            }
            try await backend.outbox.reconcile(lease, in: conversation, observed: Set(rows.compactMap(\.clientId)))
            let queued = try await backend.outbox.entries(lease, in: conversation)
            try backend.verify(lease)
            guard view == viewEpoch else { return }
            pending = queued
            ready = true
            problem = nil
        } catch {
            if view == viewEpoch { await handle(error, lease: lease) }
        }
    }

    private func flush(_ lease: SessionIdentity) async {
        guard !flushing, ready, !revoked else { return }
        flushing = true
        defer { flushing = false }
        let view = viewEpoch
        do {
            while !Task.isCancelled, view == viewEpoch {
                try backend.verify(lease)
                guard let item = try await backend.outbox.claim(lease, in: conversation) else { break }
                do {
                    let ack: MessageAcknowledgement
                    switch conversation.scope {
                    case .group:
                        ack = try await backend.action("app_command", "send_message",
                            GroupWrite(groupId: conversation.id, text: item.text, clientId: item.id,
                                       replyId: item.replyID, promptId: item.promptID))
                    case .direct:
                        ack = try await backend.action("activity_connections", "post",
                            ScopeRequest(context: conversation.id, text: item.text, clientId: item.id))
                    }
                    try backend.verify(lease)
                    try await backend.outbox.ack(lease, id: item.id, result: ack)
                } catch {
                    let terminal: Bool
                    if let failure = error as? ReelBackendError, case let .rejected(status,_,_) = failure {
                        terminal = (400..<500).contains(status) && status != 429
                    } else { terminal = false }
                    try await backend.outbox.failure(lease, id: item.id, permanent: terminal)
                    if view == viewEpoch { await handle(error, lease: lease) }
                    if revoked || Task.isCancelled { break }
                }
                let queued = try await backend.outbox.entries(lease, in: conversation)
                try backend.verify(lease)
                if view == viewEpoch { pending = queued }
            }
        } catch { if view == viewEpoch { await handle(error, lease: lease) } }
    }

    private func realtime(_ lease: SessionIdentity) async {
        let sdk = backend.supabase.realtimeV2
        let channel = sdk.channel("reel-chat:" + UUID().uuidString)
        let table = conversation.scope == .direct ? "private_chat_revisions" : "messages"
        let column = conversation.scope == .direct ? "viewer" : "group_id"
        let value = (conversation.scope == .direct ? lease.account : conversation.id).uuidString.lowercased()
        let events = channel.postgresChange(AnyAction.self, table: table, filter: .eq(column, value: value))
        let privacy = channel.postgresChange(AnyAction.self, table: "chat_policy_revisions",
            filter: .eq("viewer", value: lease.account.uuidString.lowercased()))
        do {
            try await channel.subscribeWithError()
            scheduleLoad()
            await withTaskGroup(of: Void.self) { group in
                group.addTask { for await _ in events { await self.scheduleLoad() } }
                group.addTask { for await _ in privacy { await self.privacyChanged() } }
                group.addTask {
                    for await status in channel.statusChange {
                        await self.updateSubscription(status == .subscribed)
                    }
                }
                await group.waitForAll()
            }
        } catch {
            if !Task.isCancelled { polling = true }
        }
        await sdk.removeChannel(channel)
    }

    private func updateSubscription(_ healthy: Bool) {
        polling = !healthy
        if healthy { scheduleLoad() }
    }

    private func scheduleLoad() {
        guard lease != nil, !revoked, refreshTask == nil, !Task.isCancelled else { return }
        let view = viewEpoch
        refreshTask = Task {
            defer { if view == viewEpoch { refreshTask = nil } }
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            await load(cursor: nil)
        }
    }

    private func privacyChanged() async {
        guard let lease, !Task.isCancelled else { return }
        clear()
        let view = viewEpoch
        await backend.images.invalidate(lease.account)
        guard view == viewEpoch, !Task.isCancelled else { return }
        await load(cursor: nil)
    }

    private func maintenance(_ lease: SessionIdentity) async {
        var tick = 0
        while !Task.isCancelled, !revoked {
            do {
                try await Task.sleep(for: .seconds(4))
                try backend.verify(lease)
                tick += 1
                if polling && tick.isMultiple(of: 4) { await load(cursor: nil) }
                if ready { await flush(lease) }
            } catch { return }
        }
    }

    private func handle(_ error: Error, lease: SessionIdentity) async {
        let denied = (error as? ReelBackendError)?.accessLost == true
        let missingRelationship: Bool
        if let failure = error as? ReelBackendError, case let .rejected(_, _, details) = failure {
            missingRelationship = details == "relationship_unavailable"
        } else { missingRelationship = false }
        if denied || missingRelationship {
            clear()
            revoked = true
            do { try await backend.outbox.revoke(lease, conversation: conversation) }
            catch { report(error) }
        }
        report(error)
    }

    private func report(_ error: Error) {
        if !Task.isCancelled && !(error is CancellationError) { problem = error.localizedDescription }
    }
}

struct NativeConversationView: View {
    @State var model: ConversationModel
    let title: String
    var showsPrompts = false
    @FocusState private var composerFocused: Bool
    @Environment(\.scenePhase) private var scenePhase
    @State private var showsMoment = false
    @State private var reporting: NativeMessage?

    var body: some View {
        ScrollViewReader { proxy in
            List {
                if showsPrompts && model.ready {
                    NativeConversationPrompts(model: model) { composerFocused = true }
                }
                if model.cursor != nil {
                    Button("이전 메시지") {
                        let first = model.messages.first?.id
                        Task { await model.loadOlder(); if let first { proxy.scrollTo(first, anchor: .top) } }
                    }.disabled(model.loadingOlder)
                }
                ForEach(model.messages) { message in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(message.mine ? "나" : message.name ?? "Reel").font(.caption).foregroundStyle(.secondary)
                        if let reply = message.replyText { Text(reply).font(.caption).foregroundStyle(.secondary) }
                        if let moment = message.moment {
                            NavigationLink(moment.caption ?? "모먼트 사진") {
                                NativeMomentDetail(reference: moment, room: model.conversation.id, message: message.id,
                                                   mine: message.mine, backend: model.backend, onReply: { selectReply(message) },
                                                   onDelete: { Task { await model.load(cursor: nil) } })
                            }
                            .accessibilityIdentifier("native-moment-" + moment.id.uuidString.lowercased())
                        }
                        if let text = message.text { Text(text).textSelection(.enabled) }
                        if let item = message.local { pendingActions(item) }
                    }.id(message.id)
                    .swipeActions(allowsFullSwipe: false) {
                        if model.conversation.scope == .group && message.canReply {
                            Button("답장") { selectReply(message) }
                        }
                        if !message.mine && message.local == nil {
                            Button(role: .destructive) { reporting = message } label: { Label("신고", systemImage: "flag") }
                        }
                    }
                }
                if let problem = model.problem {
                    Text(problem).foregroundStyle(.secondary)
                    if !model.revoked { Button("다시 확인") { Task { await model.load(cursor: nil) } } }
                }
            }
            .onChange(of: model.messages.last?.id) { _, last in
                guard !model.loadingOlder, let last else { return }
                proxy.scrollTo(last, anchor: .bottom)
            }
        }
        .navigationTitle(title)
        .toolbar {
            if model.ready && model.conversation.scope == .group {
                Button("모먼트 올리기", systemImage: "photo.badge.plus") { showsMoment = true }
            }
        }
        .sheet(isPresented: $showsMoment) {
            NativeMomentComposer(room: model.conversation.id, backend: model.backend) { Task { await model.load(cursor: nil) } }
        }
        .sheet(item: $reporting) { message in
            NativeMessageReport(message: message.id, conversation: model.conversation, backend: model.backend)
        }
        .safeAreaInset(edge: .bottom) {
            if model.ready && !model.revoked {
                VStack(spacing: 5) {
                    if let reply = model.reply {
                        HStack { Text(reply.replyPreview).lineLimit(1); Spacer(); Button("답장 취소") { model.reply = nil } }
                    }
                    if model.promptID != nil {
                        HStack { Text("추천 질문에 답하는 중"); Spacer(); Button("취소") { model.promptID = nil } }
                    }
                    HStack {
                        @Bindable var model = model
                        TextField("메시지", text: $model.draft, axis: .vertical).lineLimit(1...4).focused($composerFocused).accessibilityIdentifier("native-chat-composer")
                        Button("보내기") { Task { await model.queue() } }.disabled(model.enqueuing || model.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }.padding().background(.regularMaterial)
            }
        }
        .task(id: scenePhase) { if scenePhase == .active { await model.operate() } }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { model.suspend() }
        }
        .onDisappear { model.suspend() }
    }

    private func selectReply(_ message: NativeMessage) {
        model.promptID = nil
        model.reply = message
        composerFocused = true
    }

    @ViewBuilder private func pendingActions(_ item: PendingMessage) -> some View {
        switch item.state {
        case .sending, .queued: Text("전송 대기").font(.caption)
        case .acknowledged: Text("전송됨").font(.caption)
        case .failed, .rejected:
            HStack {
                Text(item.state == .rejected ? "전송이 거부됐어요" : "전송하지 못했어요").font(.caption)
                if item.state == .failed { Button("재시도") { Task { await model.resolve(item, discard: false) } } }
                Button("버리기", role: .destructive) { Task { await model.resolve(item, discard: true) } }
            }.buttonStyle(.borderless)
        }
    }
}

private struct NativeMessageReport: View {
    private struct GroupReport: Encodable { let messageId: UUID; let reason: String }
    private struct PrivateReport: Encodable { let scope = "private"; let context: UUID; let id: UUID; let text: String }
    let message: UUID
    let conversation: ConversationID
    let backend: ReelBackend
    @Environment(\.dismiss) private var dismiss
    @State private var reason = ""
    @State private var sent = false
    @State private var busy = false
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            Form {
                if sent {
                    Text("신고를 접수했어요. 운영자가 검토합니다.")
                    Button("닫기") { dismiss() }
                } else {
                    TextField("신고 사유", text: $reason, axis: .vertical)
                    Button("신고 제출") { Task { await send() } }
                        .disabled(reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || reason.count > 400 || busy)
                    if let problem { Text(problem) }
                }
            }.navigationTitle("메시지 신고")
        }.interactiveDismissDisabled(busy)
    }

    private func send() async {
        guard !busy, let lease = backend.identity else { return }
        busy = true
        problem = nil
        defer { busy = false }
        do {
            let text = reason.trimmingCharacters(in: .whitespacesAndNewlines)
            switch conversation.scope {
            case .group:
                let _: IgnoredResponse = try await backend.action("app_command", "report", GroupReport(messageId: message, reason: text))
            case .direct:
                let _: Bool = try await backend.action("activity_connections", "report_post",
                    PrivateReport(context: conversation.id, id: message, text: text))
            }
            try backend.verify(lease)
            await backend.images.invalidate(lease.account)
            try backend.verify(lease)
            sent = true
        } catch { if backend.identity == lease && !Task.isCancelled { problem = error.localizedDescription } }
    }
}
