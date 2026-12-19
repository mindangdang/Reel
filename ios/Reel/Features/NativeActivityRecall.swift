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

    static func fromSentence(_ sentence: String) -> Self? {
        let text = sentence.precomposedStringWithCompatibilityMapping.trimmingCharacters(in: .whitespacesAndNewlines)
        let prohibited = #/얼굴|생김새|외모|키가|몸무게|체중|전화번호|연락처|카톡|주소|실시간\s*위치|주민등록|비공개|채팅\s*(내용|기록)|메시지\s*(내용|기록)|직장|학교|집이|[0-9]{3}[- ]?[0-9]{4}[- ]?[0-9]{4}|@/#
        guard text.count <= 160, !text.contains(prohibited) else { return nil }
        let ageBand = #/(20|30|40|50|60|70|80|90|100|110)\s*대(?:\s*(초반|중반|후반))?/#
        let exactAge = #/\b(19|[2-9][0-9]|1[01][0-9]|120)\s*(?:살|세)/#
        let pod = #/(?:같은\s*(?:소그룹|조|팀)|우리\s*(?:소그룹|조))(?:에서)?/#
        let handle = #/(?:닉네임|이름)(?:이|은|는)?\s*[:：]?\s*["“]?([\p{L}\p{N}_]{1,24})/#
        let band = text.firstMatch(of: ageBand)
        let age = text.firstMatch(of: exactAge).flatMap { Int($0.1) }
        let offset = switch band?.2 { case "중반": (3, 6); case "후반": (7, 9); case "초반": (0, 2); default: (0, 9) }
        let base = band.flatMap { Int($0.1) }
        let lower = base.map { $0 + offset.0 } ?? age
        let upper = base.map { $0 + offset.1 } ?? age
        let name = text.firstMatch(of: handle).map { String($0.1) } ?? ""
        let samePod = text.contains(pod)
        let publicTerms = text.replacing(ageBand, with: " ").replacing(exactAge, with: " ")
            .replacing(pod, with: " ").replacing(handle, with: " ")
            .replacing(#/같이\s*참석|함께\s*참석|좋아하[는던]|관심\s*있[는던]|즐기[는던]|같이\s*있[었던는]+|소개에|참가자|사람|찾아\s*줘|찾기|누구|했던/#, with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let simple = text.wholeMatch(of: #/[\p{L}\p{N}_]{1,24}/#)
        let tokens = simple != nil ? [publicTerms] : publicTerms.matches(of: #/[\p{L}\p{N}_]{2,24}/#)
            .map { String($0.output).replacing(#/(?:에서|처럼|하고|이라|이랑|에게|[을를은는이가도])$/#, with: "") }
            .filter { $0.count >= 2 }
        var seen: Set<String> = []
        let terms = tokens.filter { seen.insert($0).inserted }.prefix(6)
        guard text.isEmpty || !terms.isEmpty || !name.isEmpty || samePod || lower != nil else { return nil }
        return Self(keywords: terms.joined(separator: ","), nickname: name, minimum: lower.map(String.init) ?? "",
                    maximum: upper.map(String.init) ?? "", samePod: samePod)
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

    private struct Wallet: Decodable {
        struct Cost: Decodable { let recall: Int }
        let balance: Int
        let cost: Cost
    }

    private struct CrossGroupQuote {
        let peers: Set<UUID>
        let wallet: Wallet
    }

    private struct CrossGroupInterest: Encodable {
        let scope = "recall"
        let id: UUID
        let peer: UUID
    }

    let session: UUID
    let backend: ReelBackend
    @Environment(\.scenePhase) private var scenePhase
    @State private var sentence = ""
    @State private var explicitFilters = false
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
    @State private var crossGroupQuote: CrossGroupQuote?
    @State private var crossGroupProblem: String?
    @State private var crossGroupRecipient: Participant?
    @State private var sent: Set<UUID> = []

    private var input: NativeRecallFilters? {
        if explicitFilters {
            .init(keywords: keywords, nickname: nickname, minimum: minimum, maximum: maximum, samePod: samePod)
        } else { .fromSentence(sentence) }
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
                    if let crossGroupProblem {
                        Text(crossGroupProblem).foregroundStyle(.secondary)
                        Button("관심 요청 조건 다시 확인") { restartSearch() }.disabled(writing)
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
            crossGroupQuote = nil
            crossGroupRecipient = nil
        }
        .confirmationDialog("다른 그룹 친구에게 관심을 보낼까요?", isPresented: Binding(
            get: { crossGroupRecipient != nil }, set: { if !$0 { crossGroupRecipient = nil } }
        ), presenting: crossGroupRecipient) { participant in
            if let crossGroupQuote {
                Button(crossGroupQuote.wallet.cost.recall > 0 ? "\(crossGroupQuote.wallet.cost.recall)C로 보내기" : "관심 보내기") {
                    sendCrossGroupInterest(participant.id)
                }
            }
        } message: { participant in
            Text("\(participant.nickname) 님이 수락하면 개인 대화가 열려요.")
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
            Toggle("검색 조건 직접 입력", isOn: $explicitFilters)
            if explicitFilters {
                TextField("공개 닉네임", text: $nickname)
                TextField("공개 관심사 또는 소개 검색어", text: $keywords)
                Text("검색어는 쉼표로 구분해 최대 여섯 개 입력할 수 있어요.")
                    .font(.footnote).foregroundStyle(.secondary)
                TextField("최소 공개 나이", text: $minimum).keyboardType(.numberPad)
                TextField("최대 공개 나이", text: $maximum).keyboardType(.numberPad)
                Toggle("같은 소그룹만", isOn: $samePod)
            } else {
                TextField("예: 같은 소그룹에서 보드게임을 좋아하던 사람", text: $sentence, axis: .vertical)
                    .accessibilityLabel("기억나는 공개 정보").lineLimit(2...3)
            }
            if input == nil {
                Text(explicitFilters
                     ? "닉네임과 검색어는 24자까지 입력할 수 있어요. 나이는 19세에서 120세 사이로 입력해 주세요."
                     : "공개 닉네임, 공개 나이, 관심사 또는 같은 소그룹 여부를 160자 안으로 입력해 주세요.")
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
                if let quote = crossGroupQuote, quote.peers.contains(participant.id) {
                    if sent.contains(participant.id) { Text("관심을 보냈어요.").foregroundStyle(.secondary) }
                    else {
                        Button(quote.wallet.cost.recall > 0 ? "다른 그룹 친구에게 관심 · \(quote.wallet.cost.recall)C" : "다른 그룹 친구에게 관심") {
                            crossGroupRecipient = participant
                        }
                            .disabled(writing || quote.wallet.balance < quote.wallet.cost.recall)
                        if quote.wallet.balance < quote.wallet.cost.recall {
                            Text("사용할 수 있는 크레딧이 부족해요.").font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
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
        crossGroupQuote = nil
        crossGroupProblem = nil
        crossGroupRecipient = nil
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
            if latest.ended, let rows, !rows.isEmpty {
                await refreshCrossGroupQuote(operation: operation, identity: identity, resultIDs: Set(rows.map(\.id)))
            } else {
                crossGroupQuote = nil
                crossGroupProblem = nil
            }
            return true
        } catch {
            guard !Task.isCancelled, operation == request, scenePhase == .active, backend.identity == identity else { return false }
            status = nil
            results = nil
            crossGroupQuote = nil
            issue = error.localizedDescription
            return false
        }
    }

    private func refreshCrossGroupQuote(operation: UUID, identity: SessionIdentity, resultIDs: Set<UUID>) async {
        do {
            let eligible: [UUID] = try await backend.action("friend_program", "recall_peers", NativeID(id: session))
            let peers = resultIDs.intersection(eligible)
            let quote: CrossGroupQuote?
            if peers.isEmpty { quote = nil }
            else {
                let wallet: Wallet = try await backend.action("friend_points", "wallet", EmptyBody())
                quote = CrossGroupQuote(peers: peers, wallet: wallet)
            }
            guard !Task.isCancelled, operation == request, scenePhase == .active, backend.identity == identity else { return }
            crossGroupQuote = quote
            crossGroupProblem = nil
        } catch {
            guard !Task.isCancelled, operation == request, scenePhase == .active, backend.identity == identity else { return }
            crossGroupQuote = nil
            crossGroupProblem = "관심 요청 조건을 불러오지 못했어요."
        }
    }

    private func sendCrossGroupInterest(_ peer: UUID) {
        guard !writing, let identity = backend.identity, let quote = crossGroupQuote, quote.peers.contains(peer),
              quote.wallet.balance >= quote.wallet.cost.recall, !sent.contains(peer) else { return }
        writing = true
        crossGroupProblem = nil
        request = UUID()
        Task {
            defer { writing = false }
            do {
                let acknowledged: Bool = try await backend.action("friend_points", "interest", CrossGroupInterest(id: session, peer: peer))
                guard backend.identity == identity, scenePhase == .active else { return }
                if acknowledged {
                    sent.insert(peer)
                    restartSearch()
                } else { crossGroupProblem = "관심을 보내지 못했어요. 다시 확인해 주세요." }
            } catch {
                guard backend.identity == identity, scenePhase == .active else { return }
                crossGroupProblem = error.localizedDescription
            }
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
            crossGroupQuote = nil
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
