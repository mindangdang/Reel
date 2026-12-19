import SwiftUI

struct NativeRecallFilters: Encodable, Equatable {
    let terms: [String]
    let nickname: String?
    let minAge: Int?
    let maxAge: Int?
    let samePod: Bool

    init?(keywords: String, nickname: String, minimum: String, maximum: String, samePod: Bool) {
        let terms = keywords.split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        let name = nickname.trimmingCharacters(in: .whitespacesAndNewlines)
        let minimum = minimum.trimmingCharacters(in: .whitespacesAndNewlines)
        let maximum = maximum.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = Int(minimum)
        let upper = Int(maximum)
        guard terms.count <= 6, terms.allSatisfy({ $0.unicodeScalars.count <= 24 }),
              name.unicodeScalars.count <= 24,
              minimum.isEmpty || lower.map((19...120).contains) == true,
              maximum.isEmpty || upper.map((19...120).contains) == true,
              (lower ?? 19) <= (upper ?? 120) else { return nil }
        self.terms = terms
        self.nickname = name.isEmpty ? nil : name
        self.minAge = lower
        self.maxAge = upper
        self.samePod = samePod
    }
}

struct NativeActivityRecall: View {
    private struct Status: Decodable {
        let ended: Bool
        let searchable: Bool
    }

    private struct Participant: Decodable, Identifiable {
        let id: UUID
        let nickname: String
        let bio: String
        let age: Int?
        let interests: [String]
        let photo: String?
        let matches: [String]
        let selected: Bool
        let mutual: Bool
    }

    private struct Session: Encodable { let session: UUID }
    private struct Search: Encodable { let session: UUID; let filters: NativeRecallFilters }
    private struct Change: Encodable { let session: UUID; let peer: UUID?; let enabled: Bool }

    let session: UUID
    let backend: ReelBackend
    @Environment(\.scenePhase) private var scenePhase
    @State private var keywords = ""
    @State private var nickname = ""
    @State private var minimum = ""
    @State private var maximum = ""
    @State private var samePod = false
    @State private var status: Status?
    @State private var results: [Participant]?
    @State private var filters: NativeRecallFilters?
    @State private var request = UUID()
    @State private var busy = false
    @State private var issue: String?
    @State private var writing = false
    @State private var confirmingWithdrawal = false

    private var input: NativeRecallFilters? {
        .init(keywords: keywords, nickname: nickname, minimum: minimum, maximum: maximum, samePod: samePod)
    }

    var body: some View {
        List {
            if scenePhase == .active, let status {
                consent(status)
                search
                if let results {
                    if results.isEmpty {
                        Text("일치하는 공동 참석자가 없어요.").foregroundStyle(.secondary)
                    }
                    ForEach(results) { participant in
                        participantRow(participant, status: status)
                    }
                }
            }
            if busy && results == nil { ProgressView() }
            if let issue {
                Text(issue).foregroundStyle(.secondary)
                Button("다시 확인") { restartSearch() }
            }
        }
        .navigationTitle(status?.ended == true ? "그때 만났던 사람 찾기" : "공동 참석자 찾기")
        .task(id: request) {
            guard scenePhase == .active, !writing else { return }
            let operation = request
            let activeFilters = filters
            while !Task.isCancelled {
                guard await refresh(operation: operation, filters: activeFilters), activeFilters != nil else { break }
                do { try await Task.sleep(for: .seconds(8)) }
                catch { break }
            }
        }
        .onChange(of: scenePhase) {
            results = nil
            status = nil
            restartSearch()
        }
        .onDisappear {
            results = nil
            status = nil
        }
        .confirmationDialog("이 회차 검색 공개를 끌까요?", isPresented: $confirmingWithdrawal) {
            Button("검색 공개 끄기", role: .destructive) { update("consent", enabled: false) }
        }
    }

    private func consent(_ status: Status) -> some View {
        Section("회차 검색 공개") {
            Text("이 회차 검색을 허용하면 같이 참석한 사람에게 공개 프로필을 보여줘요.")
            Button(status.searchable ? "이 회차 검색 공개 끄기" : "이 회차 검색 공개 켜기") {
                if status.searchable { confirmingWithdrawal = true }
                else { update("consent", enabled: true) }
            }.disabled(writing)
            if status.ended, status.searchable {
                Text("회차마다 세 명까지 관심을 표시할 수 있어요. 서로 선택했을 때만 상대에게 보여요.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private var search: some View {
        Section("기억나는 공개 정보") {
            TextField("공개 닉네임", text: $nickname)
            TextField("공개 관심사 또는 소개 검색어", text: $keywords)
            Text("검색어는 쉼표로 구분해 최대 여섯 개 입력할 수 있어요.")
                .font(.footnote).foregroundStyle(.secondary)
            TextField("최소 공개 나이", text: $minimum).keyboardType(.numberPad)
            TextField("최대 공개 나이", text: $maximum).keyboardType(.numberPad)
            Toggle("같은 소그룹만", isOn: $samePod)
            if input == nil {
                Text("닉네임과 검색어는 24자까지 입력할 수 있어요. 나이는 19세에서 120세 사이로 입력해 주세요.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Button("공동 참석자 검색") {
                filters = input
                restartSearch()
            }.disabled(input == nil || writing || busy)
            if filters != nil {
                Button("검색 결과 지우기") {
                    filters = nil
                    restartSearch()
                }.disabled(writing)
            }
        }
    }

    private func participantRow(_ participant: Participant, status: Status) -> some View {
        DisclosureGroup {
            if !participant.bio.isEmpty { Text(participant.bio) }
            if !participant.interests.isEmpty { Text(participant.interests.joined(separator: " · ")) }
            if participant.mutual {
                Label("서로 다시 만나고 싶어 해요", systemImage: "checkmark.circle")
                NavigationLink("활동 같이할래요?") {
                    NativeJointComposer(recallPeer: participant.id, nickname: participant.nickname,
                                        session: session, backend: backend)
                }
            }
            if status.ended {
                Button(participant.selected ? "내 관심 철회" : "다시 만나고 싶어요") {
                    update("interest", peer: participant.id, enabled: !participant.selected)
                }.disabled(writing || (!status.searchable && !participant.selected))
            }
        } label: {
            HStack {
                if participant.photo != nil { NativeProfilePicture(person: participant.id, backend: backend) }
                VStack(alignment: .leading, spacing: 4) {
                    Text(participant.nickname)
                    if let age = participant.age { Text("\(age)세").font(.caption) }
                    Text(participant.matches.isEmpty ? "같은 회차에 참석" : participant.matches.joined(separator: " · "))
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func restartSearch() {
        results = nil
        issue = nil
        busy = scenePhase == .active
        request = UUID()
    }

    private func refresh(operation: UUID, filters: NativeRecallFilters?) async -> Bool {
        guard let identity = backend.identity, operation == request else { return false }
        busy = results == nil
        defer { if operation == request { busy = false } }
        do {
            let latest: Status = try await backend.action("experience_connections", "status", Session(session: session))
            let rows: [Participant]?
            if let filters {
                rows = try await backend.action("experience_connections", "recall", Search(session: session, filters: filters))
            } else { rows = nil }
            try Task.checkCancellation()
            guard operation == request, scenePhase == .active, backend.identity == identity else { return false }
            status = latest
            results = rows
            issue = nil
            return true
        } catch {
            guard !Task.isCancelled, operation == request, scenePhase == .active, backend.identity == identity else { return false }
            status = nil
            results = nil
            issue = error.localizedDescription
            return false
        }
    }

    private func update(_ action: String, peer: UUID? = nil, enabled: Bool) {
        guard !writing, let identity = backend.identity else { return }
        writing = true
        busy = false
        issue = nil
        request = UUID()
        if action == "consent", !enabled {
            filters = nil
            results = nil
        }
        Task {
            defer { writing = false }
            do {
                let acknowledged: Bool = try await backend.action("experience_connections", action,
                                                                 Change(session: session, peer: peer, enabled: enabled))
                guard backend.identity == identity else { return }
                if acknowledged { restartSearch() }
                else { issue = "회차 설정을 저장하지 못했어요. 다시 확인해 주세요." }
            } catch {
                guard !Task.isCancelled, backend.identity == identity else { return }
                issue = error.localizedDescription
            }
        }
    }
}
