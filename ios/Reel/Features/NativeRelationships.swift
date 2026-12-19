import SwiftUI

private struct RelationshipRequest: Decodable, Identifiable {
    let id: UUID
    let peer: UUID
    let nickname: String
    let body: String
    let incoming: Bool
    let state: String
}

struct NativeRelationshipInbox: View {
    let backend: ReelBackend
    @State private var records: [RelationshipRequest] = []
    @State private var issue: String?
    @State private var busy = false

    var body: some View {
        List {
            ForEach(records) { item in
                VStack(alignment: .leading,spacing: 8) {
                    Text(item.nickname).font(.headline)
                    Text(item.body)
                    if item.state == "PENDING" {
                        if item.incoming {
                            HStack {
                                Button("수락") { update("accept", id: item.id) }
                                Button("거절", role: .destructive) { update("decline",id: item.id) }
                            }.buttonStyle(.bordered)
                        } else { Button("요청 철회", role: .destructive) { update("withdraw",id:item.id) }.buttonStyle(.borderless) }
                    }
                    if item.state == "ACCEPTED" {
                        NavigationLink("개인 대화 열기") {
                            NativeConversationView(model: ConversationModel(conversation: .init(scope: .direct,id: item.id),backend: backend), title: item.nickname)
                        }
                    }
                    NavigationLink("프로필 보기") { NativePeerProfile(person: item.peer, backend: backend) }
                    NavigationLink("안전 및 신고") { NativePeerSafety(person: item.peer, backend: backend) }
                }
            }
            NavigationLink("보내고 받은 공동 참여") { NativeJointRequests(backend: backend) }
            if records.isEmpty && !busy { Text("표시할 개인 요청이 없어요.").foregroundStyle(.secondary) }
            if let issue { Text(issue); Button("다시 확인") { Task { await load() } } }
        }
        .disabled(busy)
        .navigationTitle("개인 요청")
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do { records = try await backend.action("activity_connections","inbox",EmptyBody()); issue = nil }
        catch { if !Task.isCancelled { issue = error.localizedDescription } }
    }

    private func update(_ action: String,id: UUID) {
        guard !busy else { return }
        busy = true
        Task {
            do {
                let _: IgnoredResponse = try await backend.action("activity_connections",action,NativeID(id: id))
                busy = false
                await load()
            } catch { busy = false; issue = error.localizedDescription }
        }
    }
}

struct NativePeerSafety: View {
    let person: UUID
    let backend: ReelBackend
    @Environment(\.dismiss) private var dismiss
    @State private var reason = ""
    @State private var issue: String?
    @State private var pending: String?
    @State private var busy = false
    private struct Safety: Encodable { let userId: UUID; var reason: String? = nil }

    var body: some View {
        Form {
            Section("차단") {
                Button("이 사람 차단",role:.destructive) { pending = "block" }
                Button("차단 해제") { pending = "unblock" }
            }
            Section("신고") {
                TextField("신고 사유",text:$reason,axis:.vertical).lineLimit(2...5)
                Button("신고하기",role:.destructive) { pending = "report" }
                    .disabled(reason.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty)
            }
            if let issue { Text(issue) }
        }
        .disabled(busy)
        .navigationTitle("안전 및 신고")
        .confirmationDialog("이 작업을 진행할까요?",isPresented:Binding(get:{pending != nil},set:{ if !$0 { pending = nil } })) {
            if let action = pending { Button("확인",role:action == "unblock" ? nil : .destructive) { send(action) } }
        }
    }

    private func send(_ action: String) {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                let _: IgnoredResponse = try await backend.action("app_command",action,
                    Safety(userId:person,reason:action == "report" ? reason : nil))
                if let lease = backend.identity { await backend.images.invalidate(lease.account) }
                dismiss()
            } catch { issue = error.localizedDescription }
        }
    }
}

struct NativeAttendedPeers: View {
    private struct Peer: Decodable, Identifiable {
        let id: UUID
        let nickname: String
        let room: UUID
        let chatId: UUID?
        let jointAllowed: Bool
        let canRequest: Bool
    }
    private struct Costs: Decodable { struct Cost: Decodable { let interest: Int }; let cost: Cost }
    private struct Interest: Encodable {
        let scope = "friend_group"
        let id: UUID
        let peer: UUID
        let message: String
        let source = "activity_completed"
    }
    let appointment: UUID
    let backend: ReelBackend
    @State private var peers: [Peer] = []
    @State private var quote: Int?
    @State private var recipient: Peer?
    @State private var text = ""
    @State private var issue: String?
    @State private var sent: Set<UUID> = []
    @State private var sending = false

    var body: some View {
        List {
            ForEach(peers) { peer in
                Section(peer.nickname) {
                    if let chat = peer.chatId {
                        NavigationLink("개인 대화 열기") {
                            NativeConversationView(model: ConversationModel(conversation: .init(scope:.direct,id:chat),backend:backend),title:peer.nickname)
                        }
                    }
                    if let chat = peer.chatId, peer.jointAllowed {
                        NavigationLink("함께할 활동 고르기") {
                            NativeJointComposer(peer: .init(id: peer.id, introductionId: chat, nickname: peer.nickname,
                                                           jointAllowed: true), backend: backend)
                        }
                    }
                    if peer.canRequest && !sent.contains(peer.id) {
                        Button("호감 메시지 쓰기") { text = ""; recipient = peer }
                            .accessibilityIdentifier("native-relationship-interest-" + peer.id.uuidString.lowercased())
                            .disabled(sending || quote == nil)
                    } else if sent.contains(peer.id) { Text("보냈어요.").foregroundStyle(.secondary) }
                    NavigationLink("안전 및 신고") { NativePeerSafety(person:peer.id,backend:backend) }
                }
            }
            if peers.isEmpty && issue == nil { Text("접근할 수 있는 참석 기록이 없어요.").foregroundStyle(.secondary) }
            if let issue { Text(issue); Button("다시 확인") { Task { await load() } } }
        }
        .navigationTitle("함께 만난 그룹원")
        .task { await load() }
        .refreshable { await load() }
        .alert("호감 메시지",isPresented:Binding(get:{recipient != nil},set:{ if !$0 { recipient = nil } }),presenting:recipient) { peer in
            TextField("메시지",text:$text)
            if let quote { Button(quote == 0 ? "보내기" : "\(quote)C로 보내기") { send(peer) } }
            Button("취소",role:.cancel) {}
        }
    }

    private func load() async {
        do {
            async let eligible: [Peer] = backend.action("activity_connections","appointment_peers",NativeID(id:appointment))
            async let costs: Costs = backend.action("friend_points","wallet",EmptyBody())
            let (updated, cost) = try await (eligible, costs)
            peers = updated
            quote = cost.cost.interest
            issue = nil
        } catch { if !Task.isCancelled { issue = error.localizedDescription } }
    }

    private func send(_ peer:Peer) {
        guard !sending else { return }
        guard !text.trimmingCharacters(in:.whitespacesAndNewlines).isEmpty else { issue = "메시지 내용을 입력해 주세요."; return }
        let details = Interest(id:peer.room,peer:peer.id,message:text)
        sending = true
        Task {
            defer { sending = false }
            do {
                let _: Bool = try await backend.action("friend_points","interest",details)
                sent.insert(peer.id)
                await load()
            } catch { issue = error.localizedDescription }
        }
    }
}
