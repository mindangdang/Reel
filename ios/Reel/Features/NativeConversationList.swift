import SwiftUI

struct NativeConversationList: View {
    struct Direct: Decodable, Identifiable { let id: UUID; let nickname: String; let lastMessage: String? }
    struct LegacyRoom: Decodable, Identifiable { let id: UUID; let name: String; let status: String? }
    let backend: ReelBackend
    @State private var history: [LegacyRoom] = []
    @State private var direct: [Direct] = []
    @State private var group: NativeGroup?
    @State private var error: String?
    @State private var busy = false
    @State private var loaded = false

    var body: some View {
        List {
            if let group, let room = group.room {
                NavigationLink("내 그룹") { NativeGroupEntry(group: group, room: room, backend: backend) }
                    .accessibilityIdentifier("native-room-" + room.uuidString.lowercased())
            }
            Section("참여한 그룹") {
                ForEach(history.filter { $0.id != group?.room }) { item in
                    NavigationLink(item.name) {
                        NativeConversationView(model: ConversationModel(conversation: .init(scope:.group,id:item.id),backend:backend),
                                               title:item.name)
                    }.accessibilityIdentifier("native-room-" + item.id.uuidString.lowercased())
                }
            }
            Section("개인 대화") {
                ForEach(direct) { dialog in
                    NavigationLink {
                        NativeConversationView(model: ConversationModel(conversation: .init(scope: .direct, id: dialog.id),
                                                                        backend: backend), title: dialog.nickname)
                    } label: {
                        VStack(alignment: .leading) {
                            Text(dialog.nickname)
                            if let body = dialog.lastMessage { Text(body).lineLimit(1).foregroundStyle(.secondary) }
                        }
                    }
                }
                if loaded && direct.isEmpty && !busy && error == nil { Text("아직 개인 대화가 없어요.").foregroundStyle(.secondary) }
            }
            if let error { Text(error); Button("다시 확인") { Task { await load() } } }
            if busy { ProgressView() }
        }.navigationTitle("대화")
            .task { await load() }
            .refreshable { await load() }
    }

    private func load() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            async let dialogs: [Direct] = backend.action("activity_connections", "private_chats", EmptyBody())
            async let current: NativeGroup = backend.action("friend_group", "status", EmptyBody())
            async let rooms: [LegacyRoom] = backend.action("app_query","groups",EmptyBody())
            (direct,group,history) = try await (dialogs,current,rooms)
            loaded = true
            error = nil
        } catch {
            loaded = false
            direct = []
            group = nil
            history = []
            if !Task.isCancelled { self.error = error.localizedDescription }
        }
    }
}

struct NativeGroupEntry: View {
    @State var group: NativeGroup
    let room: UUID
    let backend: ReelBackend
    @State private var error: String?
    @State private var submitting = false
    private struct Review: Encodable { let id: UUID; let peer: UUID }

    var body: some View {
        if group.introRequired == true {
            List {
                Section("그룹 멤버") {
                    ForEach(group.intro) { person in
                        Button(person.name + " 소개 확인") { review(person.id) }.disabled(submitting)
                    }
                }
                if let error { Text(error) }
            }.navigationTitle("그룹 소개")
        } else {
            NativeConversationView(model: ConversationModel(conversation: .init(scope: .group, id: room),
                                                            backend: backend), title: "그룹 대화", showsPrompts: true)
        }
    }

    private func review(_ id: UUID) {
        guard !submitting else { return }
        submitting = true
        Task {
            defer { submitting = false }
            do { group = try await backend.action("friend_group", "review", Review(id: room, peer: id)); error = nil }
            catch { self.error = error.localizedDescription }
        }
    }
}
