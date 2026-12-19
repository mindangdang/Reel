import PhotosUI
import Supabase
import SwiftUI

private struct MomentStatus: Decodable {
    let state: String
    let messageId: UUID?
}
private struct MomentConfig: Decodable { let enabled: Bool }
private struct MomentRequest: Encodable {
    let room: UUID
    var id: UUID? = nil
}
private struct MomentReactions: Decodable {
    struct Reaction: Decodable, Identifiable {
        let userId: UUID
        let emoji: String
        var id: UUID { userId }
    }
    let reactions: [Reaction]
}
private struct MomentReactionWrite: Encodable {
    let room: UUID
    let id: UUID
    var emoji: String?
    enum CodingKeys: String, CodingKey { case room,id,emoji }
    func encode(to encoder: Encoder) throws {
        var fields = encoder.container(keyedBy: CodingKeys.self)
        try fields.encode(room, forKey: .room)
        try fields.encode(id, forKey: .id)
        try fields.encode(emoji, forKey: .emoji)
    }
}

extension ReelBackend {
    fileprivate func moment(_ operation: String, room: UUID, id: UUID, data: Data? = nil, caption: String? = nil) async throws -> Data {
        var query: [URLQueryItem] = [.init(name: "action",value: operation), .init(name: "room",value: room.uuidString.lowercased()),
                                     .init(name: "id",value: id.uuidString.lowercased())]
        if operation == "upload" { query.append(.init(name: "consent", value: "true")) }
        var headers: [String: String] = [:]
        if let caption {
            let safe = CharacterSet.alphanumerics.union(.init(charactersIn: "-._~"))
            headers["X-Moment-Caption"] = caption.addingPercentEncoding(withAllowedCharacters: safe)
        }
        return try await request(path: "functions/v1/group-moments", query: query, body: data,
                                 contentType: data == nil ? "application/json" : "image/jpeg", headers: headers)
    }
}

struct NativeMomentComposer: View {
    let room: UUID
    let backend: ReelBackend
    let onPublish: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var picker: PhotosPickerItem?
    @State private var photo: ImportedPhoto?
    @State private var draft: MomentDraft?
    @State private var caption = ""
    @State private var consent = false
    @State private var allowed = false
    @State private var busy = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                if let draft {
                    Text("저장된 모먼트를 다시 확인할 수 있어요.")
                    Text(draft.caption)
                } else if allowed {
                    PhotosPicker(selection: $picker, matching: .images) { Label(photo == nil ? "사진 선택" : "선택한 사진 바꾸기", systemImage: "photo") }
                    TextField("설명", text: $caption).submitLabel(.done)
                    Toggle("그룹 멤버에게 사진을 보여주는 데 동의해요", isOn: $consent)
                } else if busy { ProgressView() }
                else { Text("현재 이 그룹에서 사진을 올릴 수 없어요.").foregroundStyle(.secondary) }
                if allowed || draft != nil {
                    Button(draft == nil ? "모먼트 게시" : "게시 상태 확인 및 재시도") { submit() }
                        .disabled(busy || (draft == nil && (photo == nil || !consent)))
                }
                if draft != nil { Button("저장한 초안 버리기", role: .destructive) { discard() }.disabled(busy) }
                if let error { Text(error).foregroundStyle(.secondary); Button("상태 다시 확인") { Task { await restore() } } }
            }
            .navigationTitle("모먼트")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("닫기") { dismiss() }.disabled(busy) } }
            .interactiveDismissDisabled(busy)
            .task { await restore() }
            .task(id: picker) {
                guard let picker else { return }
                do { photo = try await picker.loadTransferable(type: ImportedPhoto.self) }
                catch { if !Task.isCancelled { self.error = error.localizedDescription } }
            }
        }
    }

    private func restore() async {
        guard !busy, let lease = backend.identity else { return }
        busy = true
        defer { busy = false }
        do {
            try await backend.drafts.open(lease)
            draft = try await backend.drafts.find(lease, room: room)
            let config: MomentConfig = try await backend.action("group_moments", "config", MomentRequest(room: room))
            allowed = config.enabled
            #if DEBUG
            if allowed, draft == nil, photo == nil, backend.hasLocalTestFixture,
               let fixture = ProcessInfo.processInfo.environment["REEL_NATIVE_TEST_MOMENT_JPEG"],
               let bytes = Data(base64Encoded: fixture), bytes.count <= ImportedPhoto.maxSourceBytes {
                photo = ImportedPhoto(bytes: bytes)
            }
            #endif
            error = nil
        } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
    }

    private func submit() {
        guard !busy, let lease = backend.identity else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                let work: MomentDraft
                if let draft { work = draft }
                else {
                    guard let photo, consent, allowed else { return }
                    work = try await backend.drafts.create(lease, room: room, photo: photo.bytes, caption: caption)
                    draft = work
                }
                try backend.verify(lease)
                let current: MomentStatus = try await backend.action("group_moments","status",MomentRequest(room: room,id: work.id))
                switch current.state {
                case "PUBLISHED": break
                case "PENDING", "MISSING":
                    let bytes = try await backend.drafts.prepared(lease, draft: work)
                    try backend.verify(lease)
                    let data = try await backend.moment("upload", room: room, id: work.id, data: bytes, caption: work.caption)
                    let result = try JSONDecoder().decode(MomentStatus.self, from: data)
                    guard result.state == "PUBLISHED", result.messageId != nil else { throw ReelBackendError.invalidResponse }
                default: throw ReelBackendError.unavailable
                }
                try await backend.drafts.remove(lease, draft: work)
                try backend.verify(lease)
                onPublish()
                dismiss()
            } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
        }
    }

    private func discard() {
        guard !busy, let draft, let lease = backend.identity else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                let remote: MomentStatus = try await backend.action("group_moments","status",MomentRequest(room: room,id: draft.id))
                if remote.state == "PENDING" { _ = try await backend.moment("discard", room: room, id: draft.id) }
                try await backend.drafts.remove(lease, draft: draft)
                try backend.verify(lease)
                self.draft = nil
                photo = nil
                picker = nil
                error = nil
            } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
        }
    }
}

struct NativeMomentDetail: View {
    let reference: NativeMessage.MomentReference
    let room: UUID
    let message: UUID
    let mine: Bool
    let backend: ReelBackend
    let onReply: () -> Void
    let onDelete: () -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var photo: PrivateImage?
    @State private var reactions: [MomentReactions.Reaction] = []
    @State private var problem: String?
    @State private var loading = false
    @State private var confirmsDelete = false
    @State private var revision = UUID()

    private struct ReadScope: Equatable {
        let phase: ScenePhase
        let revision: UUID
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading,spacing: 16) {
                if let photo { Image(decorative: photo.image, scale: 1).resizable().scaledToFit().accessibilityLabel("모먼트 사진") }
                else if loading { ProgressView() }
                if let caption = reference.caption, photo != nil { Text(caption) }
                if photo != nil {
                    HStack {
                        ForEach(["❤️","👍","😊","🙌"], id: \.self) { icon in
                            Button {
                                let own = reactions.first { $0.userId == backend.identity?.account }
                                updateReaction(own?.emoji == icon ? nil : icon)
                            } label: { Text(icon + " \(reactions.filter { $0.emoji == icon }.count)") }
                                .buttonStyle(.bordered)
                        }
                    }
                    Button("사진에 답장") { onReply(); dismiss() }
                    if mine { Button("모먼트 삭제", role: .destructive) { confirmsDelete = true } }
                }
                if let problem { Text(problem); Button("다시 확인") { Task { await load() } } }
            }.padding()
        }
        .navigationTitle("모먼트")
        .task(id: ReadScope(phase: scenePhase, revision: revision)) {
            if scenePhase == .active { await load() }
            else { photo = nil; reactions = [] }
        }
        .task(id: scenePhase) { if scenePhase == .active { await watchAccess() } }
        .onDisappear { photo = nil }
        .confirmationDialog("사진을 삭제할까요?", isPresented: $confirmsDelete) {
            Button("삭제", role: .destructive) { delete() }
        }
    }

    private func load() async {
        guard let lease = backend.identity else { return }
        let expected = revision
        loading = true
        photo = nil
        defer { if expected == revision { loading = false } }
        do {
            let allowed: MomentReactions = try await backend.action("group_moments","reactions",MomentRequest(room: room,id: reference.id))
            let key = PrivateMediaCache.Key(identity: lease, resource: reference.id, revision: reference.id.uuidString, variant: .moment)
            let loaded = try await backend.images.image(key) {
                try await backend.moment("read", room: room, id: reference.id)
            }
            try backend.verify(lease)
            guard expected == revision, scenePhase == .active else { return }
            reactions = allowed.reactions
            photo = loaded
            problem = nil
        } catch {
            guard expected == revision, !Task.isCancelled else { return }
            await backend.images.invalidate(lease.account, resource: reference.id)
            if expected == revision, !Task.isCancelled {
                reactions = []
                problem = error.localizedDescription
            }
        }
    }

    private func watchAccess() async {
        guard let lease = backend.identity else { return }
        let realtime = backend.supabase.realtimeV2
        let channel = realtime.channel("reel-moment:" + UUID().uuidString)
        let privacy = channel.postgresChange(AnyAction.self, table: "chat_policy_revisions",
            filter: .eq("viewer", value: lease.account.uuidString.lowercased()))
        let updated = channel.postgresChange(AnyAction.self, table: "messages",
            filter: .eq("id", value: message.uuidString.lowercased()))
        do {
            try await channel.subscribeWithError()
            invalidateView()
            await withTaskGroup(of: Void.self) { group in
                group.addTask { for await _ in privacy { await invalidateView() } }
                group.addTask { for await _ in updated { await invalidateView() } }
                group.addTask {
                    for await status in channel.statusChange where status != .subscribed {
                        await invalidateView()
                    }
                }
                await group.waitForAll()
            }
        } catch {
            if !Task.isCancelled { invalidateView() }
        }
        await realtime.removeChannel(channel)
    }

    private func invalidateView() {
        guard !Task.isCancelled else { return }
        photo = nil
        reactions = []
        revision = UUID()
    }

    private func updateReaction(_ emoji: String?) {
        Task {
            do {
                let result: MomentReactions = try await backend.action("group_moments", "react",
                    MomentReactionWrite(room: room,id: reference.id,emoji: emoji))
                reactions = result.reactions
            } catch { await load() }
        }
    }

    private func delete() {
        guard let lease = backend.identity else { return }
        Task {
            do {
                _ = try await backend.moment("delete",room: room,id: reference.id)
                await backend.images.invalidate(lease.account, resource: reference.id)
                photo = nil
                onDelete()
                dismiss()
            } catch { problem = error.localizedDescription }
        }
    }
}
