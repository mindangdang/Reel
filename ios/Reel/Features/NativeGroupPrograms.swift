import SwiftUI

private struct GroupProgramSelection: Encodable {
    let room: UUID
    let id: UUID
}

struct NativeGroupPrograms: View {
    private struct Room: Encodable { let room: UUID }
    private struct Shared: Decodable, Identifiable {
        let id: UUID
        let title: String
        let price: Int
    }
    private struct Recommendation: Decodable, Identifiable {
        let id: UUID
        let title: String
        let price: Int
        let venue: String
        let starts: String
        let minutes: Int
        let seats: Int
        let reason: String
    }

    let room: UUID
    let region: String
    let backend: ReelBackend
    @State private var shared: [Shared]?
    @State private var recommendations: [Recommendation] = []
    @State private var problem: String?
    @State private var busy = false

    var body: some View {
        List {
            if let shared {
                if !shared.isEmpty {
                    Section("그룹에 공유한 프로그램") {
                        ForEach(shared) { item in
                            NavigationLink {
                                NativeActivityDetails(id: item.id, backend: backend)
                            } label: {
                                LabeledContent(item.title, value: fee(item.price))
                            }
                        }
                    }
                }
                let offered = recommendations.filter { item in !shared.contains { $0.id == item.id } }
                Section("그룹에 추천하는 프로그램") {
                    if offered.isEmpty { Text("현재 추천할 프로그램이 없어요.").foregroundStyle(.secondary) }
                    ForEach(offered) { program in
                        VStack(alignment: .leading, spacing: 6) {
                            NavigationLink(program.title) {
                                NativeActivityDetails(id: program.id, backend: backend)
                            }
                            Text(program.venue + " · " + displayDate(program.starts))
                            Text("\(program.minutes)분 · 1인 \(fee(program.price)) · 신청 가능 \(program.seats)명")
                            Text(program.reason).foregroundStyle(.secondary)
                            Button("그룹에 프로그램 공유") { share(program.id) }
                                .buttonStyle(.borderless)
                        }
                    }
                }
                NavigationLink("그룹이 하고 싶은 활동 알려주기") {
                    NativeActivityWish(backend: backend, region: region, group: room)
                }
            } else if busy { ProgressView() }
            if let problem {
                Text(problem).foregroundStyle(.secondary)
                Button("다시 확인") { Task { await load() } }
            }
        }
        .navigationTitle("그룹 활동 프로그램")
        .disabled(busy)
        .task { await load() }
        .refreshable { await load() }
    }

    private func fee(_ price: Int) -> String { price == 0 ? "무료" : "\(price.formatted())원" }

    private func load() async {
        guard !busy, let identity = backend.identity else { return }
        busy = true
        defer { busy = false }
        do { try await refresh(identity) }
        catch {
            guard !Task.isCancelled, backend.identity == identity else { return }
            shared = nil
            recommendations = []
            problem = error.localizedDescription
        }
    }

    private func refresh(_ identity: SessionIdentity) async throws {
        let scope = Room(room: room)
        async let saved: [Shared] = backend.action("friend_program", "list", scope)
        async let suggested: [Recommendation] = backend.action("friend_program", "recommend", scope)
        let data = try await (saved, suggested)
        try Task.checkCancellation()
        try backend.verify(identity)
        (shared, recommendations) = data
        problem = nil
    }

    private func share(_ program: UUID) {
        guard !busy, let identity = backend.identity else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                let saved: Bool = try await backend.action("friend_program", "share", GroupProgramSelection(room: room, id: program))
                guard saved else { throw ReelBackendError.invalidResponse }
                try await refresh(identity)
            } catch {
                guard !Task.isCancelled, backend.identity == identity else { return }
                shared = nil
                recommendations = []
                problem = error.localizedDescription
            }
        }
    }
}

struct NativeGroupParticipation: View {
    private struct Provenance: Decodable {
        let room: UUID
        let selected: Bool
        let confirmed: Int
    }

    let program: UUID
    let available: Bool
    let canSelect: Bool
    let backend: ReelBackend
    @State private var room: UUID?
    @State private var participation: Provenance?
    @State private var busy = false
    @State private var problem: String?

    var body: some View {
        Group {
            if let room, participation != nil || available {
                Section("친구 그룹과 함께하기") {
                    Text("참가 신청, 동의, 수납과 환불은 개인별로 진행돼요.")
                        .foregroundStyle(.secondary)
                    if let participation {
                        LabeledContent("내 그룹에서 참가 확정", value: "\(participation.confirmed)명")
                        if participation.selected {
                            Label("내 그룹에서 함께 참여 선택", systemImage: "checkmark.circle")
                        }
                        if canSelect {
                            Button(participation.selected ? "그룹 참여 표시 취소" : "그룹에서 함께 참여 선택") {
                                write(participation.selected ? "unselect" : "select", room: room)
                            }
                        }
                    } else {
                        Button("내 그룹에 프로그램 공유") { write("share", room: room) }
                    }
                }.disabled(busy)
            }
            if let problem {
                Text(problem).foregroundStyle(.secondary)
                Button("그룹 참가 상태 다시 확인") { Task { await load() } }
            }
        }
        .task(id: canSelect) { await load() }
    }

    private func load() async {
        guard !busy, let identity = backend.identity else { return }
        busy = true
        defer { busy = false }
        do { try await refresh(identity) }
        catch {
            guard !Task.isCancelled, backend.identity == identity else { return }
            room = nil
            participation = nil
            problem = error.localizedDescription
        }
    }

    private func refresh(_ identity: SessionIdentity) async throws {
        let group: NativeGroup = try await backend.action("friend_group", "status", EmptyBody())
        try Task.checkCancellation()
        try backend.verify(identity)
        if let room = group.room, group.introRequired == false {
            let rows: [Provenance] = try await backend.action("friend_program", "rooms", NativeID(id: program))
            try Task.checkCancellation()
            try backend.verify(identity)
            self.room = room
            participation = rows.first { $0.room == room }
        } else {
            self.room = nil
            participation = nil
        }
        problem = nil
    }

    private func write(_ action: String, room: UUID) {
        guard !busy, let identity = backend.identity else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                let ok: Bool = try await backend.action("friend_program", action, GroupProgramSelection(room: room, id: program))
                guard ok else { throw ReelBackendError.invalidResponse }
                try await refresh(identity)
            } catch {
                guard !Task.isCancelled, backend.identity == identity else { return }
                self.room = nil
                participation = nil
                problem = error.localizedDescription
            }
        }
    }
}
