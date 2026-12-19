import SwiftUI

struct NativeJointPeer: Decodable, Identifiable {
    let id: UUID
    let introductionId: UUID
    let nickname: String
    let jointAllowed: Bool
}

private enum JointMode: String, Codable, CaseIterable, Identifiable {
    case preferred = "PREFERRED"
    case required = "REQUIRED"

    var id: String { rawValue }
    var label: String {
        switch self {
        case .preferred: "각자 참가 가능"
        case .required: "둘이 함께할 때만 참가"
        }
    }
    var terms: String {
        switch self {
        case .preferred: "승인과 결제는 각자 진행해요."
        case .required: "두 사람의 참가 조건이 모두 충족돼야 함께 확정돼요."
        }
    }
}

private struct JointRecommendation: Decodable, Identifiable {
    struct Program: Decodable {
        let id: UUID
        let title: String
        let price: Int
        let startsAt: String?
    }
    let program: Program
    let venue: String
    let version: Int
    let reason: String
    let recipientRegistered: Bool?

    var id: UUID { program.id }
}

private struct JointRequest: Decodable, Identifiable {
    let id: UUID
    let cohort: UUID
    let title: String
    let price: Int
    let peer: String
    let incoming: Bool
    let startsAt: String?
    let venue: String?
    let mode: JointMode
    let state: String

    var stateLabel: String {
        switch state {
        case "PENDING": incoming ? "내 응답 대기" : "상대 응답 대기"
        case "ACCEPTED": "개별 참가 조건 확인 중"
        case "CONFIRMED": "두 사람 참가 확정"
        case "DECLINED": "거절됨"
        case "WITHDRAWN": "철회됨"
        case "UNAVAILABLE": "공동 참여 불가"
        default: "참가 상태 확인 필요"
        }
    }
}

private struct JointAgenda: View {
    let title: String
    let startsAt: String?
    let venue: String?
    let price: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.headline)
            if let startsAt { Text(displayDate(startsAt)) }
            if let venue { Text(venue) }
            Text(price == 0 ? "무료" : "1인 \(price)원").foregroundStyle(.secondary)
        }
    }
}

struct NativeJointPeerPicker: View {
    let backend: ReelBackend
    var cohort: UUID? = nil
    @State private var peers: [NativeJointPeer]?
    @State private var issue: String?

    var body: some View {
        List {
            if let peers {
                ForEach(peers) { peer in
                    NavigationLink(peer.nickname) { NativeJointComposer(peer: peer, backend: backend, cohort: cohort) }
                }
                if peers.isEmpty { Text("공동 참여를 제안할 수 있는 친구가 없어요.").foregroundStyle(.secondary) }
            } else if issue == nil {
                ProgressView()
            }
            if let issue {
                Text(issue)
                Button("다시 확인") { Task { await load() } }
            }
        }
        .navigationTitle("함께할 친구 고르기")
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        do {
            let matches: [NativeJointPeer] = try await backend.action("activity_connections", "matched_friends", EmptyBody())
            peers = matches.filter(\.jointAllowed)
            issue = nil
        } catch where !Task.isCancelled {
            peers = nil
            issue = error.localizedDescription
        } catch {}
    }
}

struct NativeJointComposer: View {
    private enum Scope: String, Encodable {
        case matched
        case recall
    }

    private struct Target {
        let id: UUID
        let nickname: String
        let scope: Scope
        let scopeID: UUID
    }

    private struct Criteria: Encodable {
        let peer: UUID
        let scope: Scope
        let scopeId: UUID
        let cohort: UUID?
    }
    private struct Proposal: Encodable {
        let peer: UUID
        let scope: Scope
        let scopeId: UUID
        let cohort: UUID
        let version: Int
        let mode: JointMode
        let source: String
        let entry: String
    }

    private let target: Target
    let backend: ReelBackend
    let cohort: UUID?
    @State private var recommendations: [JointRecommendation]?
    @State private var issue: String?

    init(peer: NativeJointPeer, backend: ReelBackend, cohort: UUID? = nil) {
        target = .init(id: peer.id, nickname: peer.nickname, scope: .matched, scopeID: peer.introductionId)
        self.backend = backend
        self.cohort = cohort
    }

    init(recallPeer: UUID, nickname: String, session: UUID, backend: ReelBackend) {
        target = .init(id: recallPeer, nickname: nickname, scope: .recall, scopeID: session)
        self.backend = backend
        cohort = nil
    }

    var body: some View {
        List {
            if let recommendations {
                Section("\(target.nickname)님과 함께할 활동") {
                    ForEach(recommendations) { choice in
                        NavigationLink {
                            NativeJointProposal(target: target, backend: backend, choice: choice, fromActivity: cohort != nil)
                        } label: {
                            JointAgenda(title: choice.program.title, startsAt: choice.program.startsAt,
                                        venue: choice.venue, price: choice.program.price)
                        }
                    }
                    if recommendations.isEmpty { Text("두 사람이 신청할 수 있는 모집이 없어요.").foregroundStyle(.secondary) }
                }
            } else if issue == nil {
                ProgressView()
            }
            if let issue {
                Text(issue)
                Button("다시 확인") { Task { await load() } }
            }
            NavigationLink("보내고 받은 공동 참여") { NativeJointRequests(backend: backend) }
        }
        .navigationTitle("함께할 활동 고르기")
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        do {
            recommendations = try await backend.action("joint_experience", "recommend",
                Criteria(peer: target.id, scope: target.scope, scopeId: target.scopeID, cohort: cohort))
            issue = nil
        } catch where !Task.isCancelled {
            recommendations = nil
            issue = error.localizedDescription
        } catch {}
    }

    private struct NativeJointProposal: View {
        let target: Target
        let backend: ReelBackend
        let choice: JointRecommendation
        let fromActivity: Bool
        @State private var mode: JointMode = .preferred
        @State private var busy = false
        @State private var receipt: JointRequest?
        @State private var issue: String?

        var body: some View {
            Form {
                JointAgenda(title: choice.program.title, startsAt: choice.program.startsAt,
                            venue: choice.venue, price: choice.program.price)
                Text(choice.reason)
                if choice.recipientRegistered == true {
                    Text("상대는 확정된 자리를 유지해요. 내 참가 조건만 확인해 주세요.")
                } else {
                    Picker("참가 방식", selection: $mode) {
                        ForEach(JointMode.allCases) { choice in Text(choice.label).tag(choice) }
                    }.disabled(busy || receipt != nil)
                    Text(mode.terms)
                }
                if let receipt {
                    Text("\(receipt.peer)님에게 공동 참여 제안을 보냈어요.")
                    NavigationLink("보낸 제안 확인") { NativeJointRequests(backend: backend) }
                } else {
                    Button("같이하자고 제안 보내기") { Task { await send() } }.disabled(busy)
                }
                if busy { ProgressView() }
                if let issue { Text(issue) }
            }
            .navigationTitle("공동 참여 제안")
        }

        private func send() async {
            guard !busy, receipt == nil, let lease = backend.identity else { return }
            busy = true
            defer { busy = false }
            let source = target.scope == .recall ? "home" : (fromActivity ? "activity_detail" : "activity_completed")
            let proposal = Proposal(peer: target.id, scope: target.scope, scopeId: target.scopeID, cohort: choice.id,
                version: choice.version, mode: choice.recipientRegistered == true ? .preferred : mode,
                source: source, entry: fromActivity ? "activity" : "person")
            do {
                let saved: JointRequest = try await backend.action("joint_experience", "request", proposal)
                try backend.verify(lease)
                receipt = saved
                issue = nil
            } catch {
                if backend.identity == lease && !Task.isCancelled { issue = error.localizedDescription }
            }
        }
    }
}

struct NativeJointRequests: View {
    let backend: ReelBackend
    @State private var requests: [JointRequest]?
    @State private var pending: Edit?
    @State private var issue: String?
    @State private var busy = false

    private struct Edit {
        let id: UUID
        let action: String
        let label: String
        let role: ButtonRole?
    }

    var body: some View {
        List {
            if let requests {
                ForEach(requests) { request in
                    Section(request.peer + (request.incoming ? " · 받은 요청" : " · 보낸 요청")) {
                        requestContent(request)
                    }
                }
                if requests.isEmpty { Text("아직 주고받은 공동 참여 요청이 없어요.").foregroundStyle(.secondary) }
            }
            if busy { ProgressView() }
            if let issue {
                Text(issue)
                Button("다시 확인") { Task { await load() } }
            }
        }
        .navigationTitle("공동 참여 요청")
        .disabled(busy)
        .task { await load() }
        .refreshable { await load() }
        .confirmationDialog("공동 참여 요청", isPresented: Binding(
            get: { pending != nil }, set: { if !$0 { pending = nil } }
        ), titleVisibility: .visible, presenting: pending) { edit in
            Button(edit.label, role: edit.role) { Task { await load(applying: edit) } }
        }
    }

    @ViewBuilder
    private func requestContent(_ request: JointRequest) -> some View {
        Text(request.stateLabel).font(.subheadline)
        NavigationLink {
            NativeActivityDetails(id: request.cohort, backend: backend)
        } label: {
            JointAgenda(title: request.title, startsAt: request.startsAt, venue: request.venue, price: request.price)
        }
        if ["PENDING", "ACCEPTED"].contains(request.state) { Text(request.mode.terms) }
        if request.state == "PENDING", request.incoming {
            action(request, "accept", "조건에 동의하고 같이 참여하기")
            action(request, "decline", "제안 거절", role: .destructive)
        }
        if request.state == "PENDING", !request.incoming {
            action(request, "withdraw", "제안 철회", role: .destructive)
        }
        if ["ACCEPTED", "CONFIRMED"].contains(request.state) {
            action(request, "withdraw", "공동 신청 취소", role: .destructive)
        }
    }

    private func action(_ request: JointRequest, _ command: String, _ label: String, role: ButtonRole? = nil) -> some View {
        Button(label, role: role) { pending = Edit(id: request.id, action: command, label: label, role: role) }
    }

    private func load(applying edit: Edit? = nil) async {
        guard !busy, let lease = backend.identity else { return }
        busy = true
        defer { busy = false }
        do {
            if let edit {
                let updated: JointRequest = try await backend.action("joint_experience", edit.action, NativeID(id: edit.id))
                try backend.verify(lease)
                requests = requests?.map { $0.id == updated.id ? updated : $0 }
            }
            let current: [JointRequest] = try await backend.action("joint_experience", "list", EmptyBody())
            try backend.verify(lease)
            requests = current
            issue = nil
        } catch {
            if backend.identity == lease && !Task.isCancelled { issue = error.localizedDescription }
        }
    }
}
