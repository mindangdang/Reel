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
                NavigationLink("내 그룹") { NativeGroupEntry(group: group, room: room, backend: backend, refreshGroup: load) }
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
                    .accessibilityIdentifier("native-private-" + dialog.id.uuidString.lowercased())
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
    @Environment(\.dismiss) private var dismiss
    let room: UUID
    let backend: ReelBackend
    @State private var error: String?
    var refreshGroup: () async -> Void = {}
    @State private var submitting = false
    @State private var readyPhoto: Photo?
    private struct Photo: Equatable, Hashable { let person: UUID; let revision: String }
    private struct Review: Encodable { let id: UUID; let peer: UUID }

    var body: some View {
        if group.introRequired == true {
            List {
                Section("그룹 멤버") {
                    if let person = group.intro.first(where: { !$0.seen }) {
                        let photo = person.photo.map { Photo(person: person.id, revision: $0) }
                        if let photo {
                            NativeProfilePicture(person: person.id, backend: backend) { ready in
                                if ready { readyPhoto = photo }
                                else if readyPhoto == photo { readyPhoto = nil }
                            }.id(photo)
                        } else {
                            Text("프로필 사진을 사용할 수 없어요.").foregroundStyle(.secondary)
                            Button("그룹 소개 다시 확인") { Task { await reload() } }.disabled(submitting)
                        }
                        Text(person.summary)
                        Button("이 소개 확인") { review(person.id) }
                            .accessibilityIdentifier("native-intro-" + person.id.uuidString.lowercased())
                            .disabled(submitting || photo == nil || readyPhoto != photo)
                    } else {
                        Text(group.profileReady == false ? "인증된 사진과 기본 정보를 확인해 주세요." : "그룹원 소개를 불러올 수 없어요.")
                            .foregroundStyle(.secondary)
                        Button("그룹 소개 다시 확인") { Task { await reload() } }.disabled(submitting)
                    }
                }
                NavigationLink("그룹 공개 설정과 안전") {
                    NativeGroupSettings(group: group, room: room, backend: backend) {
                        await refreshGroup()
                        dismiss()
                    }
                }
                if let error { Text(error) }
            }.navigationTitle("그룹 소개")
        } else {
            NativeConversationView(model: ConversationModel(conversation: .init(scope: .group, id: room),
                                                            backend: backend), title: "그룹 대화", showsPrompts: true)
        }
    }

    private func reload() async {
        guard !submitting else { return }
        submitting = true
        defer { submitting = false }
        do {
            group = try await backend.action("friend_group", "status", EmptyBody())
            error = nil
        } catch {
            if !Task.isCancelled { self.error = error.localizedDescription }
        }
    }

    private func review(_ id: UUID) {
        guard !submitting, readyPhoto?.person == id else { return }
        submitting = true
        Task {
            defer { submitting = false }
            do { group = try await backend.action("friend_group", "review", Review(id: room, peer: id)); error = nil }
            catch { self.error = error.localizedDescription }
        }
    }
}

struct NativeGroupSettings: View {
    private enum Exit: String, Identifiable {
        case leave, revoke
        var id: Self { self }
        var confirmation: String {
            switch self {
            case .leave: "그룹 소개와 채팅은 닫혀요. 이미 수락한 관계와 내 결제 및 반환 기록은 보존돼요."
            case .revoke: "공개 동의를 철회하면 그룹에서 나가고 새 매칭을 신청할 수 없어요. 이미 확정한 약속과 관계는 보존돼요."
            }
        }
    }

    private struct LeaveRequest: Encodable { let groupId: UUID }

    @State var group: NativeGroup
    let room: UUID
    let backend: ReelBackend
    let refreshGroup: () async -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var pendingExit: Exit?
    @State private var busy = false
    @State private var problem: String?
    @State private var accessEnded = false

    var body: some View {
        Form {
            if accessEnded {
                Text("이 그룹의 공개 설정과 대화가 닫혔어요.").foregroundStyle(.secondary)
            } else {
                if let prefs = group.prefs {
                    Section("개인 요청") {
                        Toggle("그룹원의 개인 요청 받기", isOn: Binding(get: { prefs.receive }, set: { receive in
                            save(.init(shareBasics: prefs.shareBasics, sharePhoto: prefs.sharePhoto, receive: receive))
                        }))
                    }
                }
                Section("그룹원") {
                    if group.introRequired == true {
                        ForEach(group.intro) { person in
                            NavigationLink("안전 및 신고") { NativePeerSafety(person: person.id, backend: backend) }
                            Text(person.summary).foregroundStyle(.secondary)
                        }
                    } else {
                        ForEach(group.members) { person in
                            NavigationLink(person.name) {
                                NativePeerProfile(person: person.id, backend: backend, proposalRoom: person.canPropose ? room : nil)
                            }
                            NavigationLink(person.name + " 안전 및 신고") { NativePeerSafety(person: person.id, backend: backend) }
                        }
                    }
                    if group.intro.isEmpty && group.members.isEmpty {
                        Text("표시할 그룹원이 없어요.").foregroundStyle(.secondary)
                    }
                }
                Section("공개 설정") {
                    if group.prefs != nil {
                        Button("공개 동의 철회", role: .destructive) { pendingExit = .revoke }
                    }
                    Button("친구 그룹 나가기", role: .destructive) { pendingExit = .leave }
                }
            }
            if busy { ProgressView() }
            if let problem { Text(problem).foregroundStyle(.secondary) }
        }
        .disabled(busy)
        .navigationTitle("그룹 공개 설정과 안전")
        .confirmationDialog("그룹 이용을 종료할까요?", isPresented: Binding(
            get: { pendingExit != nil }, set: { if !$0 { pendingExit = nil } }
        ), titleVisibility: .visible, presenting: pendingExit) { exit in
            Button(exit == .revoke ? "공개 철회 및 나가기" : "친구 그룹 나가기", role: .destructive) {
                if exit == .revoke {
                    save(.init(shareBasics: false, sharePhoto: false, receive: group.prefs?.receive ?? false))
                } else {
                    update {
                        let _: IgnoredResponse = try await backend.action("app_command", "leave_group", LeaveRequest(groupId: room))
                        return nil
                    }
                }
            }
        } message: { exit in
            Text(exit.confirmation)
        }
    }

    private func save(_ privacy: NativeGroup.Privacy) {
        update { try await backend.action("friend_group", "privacy", privacy) }
    }

    private func update(_ operation: @escaping () async throws -> NativeGroup?) {
        guard !busy, let lease = backend.identity else { return }
        busy = true
        problem = nil
        Task {
            defer { busy = false }
            do {
                let updated = try await operation()
                try backend.verify(lease)
                if let updated, updated.room == room {
                    group = updated
                } else {
                    accessEnded = true
                    await backend.images.invalidate(lease.account)
                    try backend.verify(lease)
                    await refreshGroup()
                    dismiss()
                }
            } catch { if backend.identity == lease { problem = error.localizedDescription } }
        }
    }
}
