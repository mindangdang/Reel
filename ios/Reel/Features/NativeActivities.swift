import SwiftUI

private struct ActivityCard: Decodable, Identifiable {
    let id: UUID
    let title: String
    let region: String
    let activity: String
    let price: Int
    let startsAt: String?
    let nextStartsAt: String?
    let available: Bool
    let beginner: Bool?
    let notify: Bool?

    var searchCard: NativeActivitySearch.Card {
        let starts = (nextStartsAt ?? startsAt).flatMap {
            (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse($0))
                ?? (try? Date.ISO8601FormatStyle().parse($0))
        }
        return .init(title: title, activity: activity, region: region, price: price, start: starts,
                     available: available, beginner: beginner == true)
    }
}

private struct ActivityTaxonomy: Decodable {
    struct Topic: Decodable {
        let id: String
        let label: String
        let aliases: [String]
    }
    let activities: [Topic]
}

private struct ActivityDistanceRequest: Encodable {
    let programIDs: [UUID]
    let groupIDs: [UUID] = []

    enum CodingKeys: String, CodingKey {
        case programIDs = "program_ids"
        case groupIDs = "group_ids"
    }
}

private struct ActivityDistance: Decodable {
    let id: UUID
    let km: Double?
    let mock: Bool
}
private struct ActivityDetails: Decodable {
    struct Membership: Decodable { let state: String; let payment: String }
    struct Slot: Decodable, Identifiable {
        let id: UUID
        let startsAt: String
        let endsAt: String
        let checkInOpen: Bool
        let started: Bool?
        let ended: Bool
        let attendance: String?
    }
    let title: String
    let description: String
    let region: String
    let venue: String
    let price: Int
    let version: Int
    let source: UUID?
    let admission: String
    let status: String
    let available: Bool
    let requirements: String
    let policy: String
    let safety: String
    let paymentNotice: String?
    let membership: Membership?
    let sessions: [Slot]
}

struct NativeActivities: View {
    private enum Scope: String, CaseIterable {
        case catalog = "공개 활동"
        case saved = "저장한 활동"
        case applications = "내 신청"
    }

    let backend: ReelBackend
    let region: String
    @State private var catalog: [ActivityCard] = []
    @State private var mine: [ActivityCard] = []
    @State private var saved: [ActivityCard] = []
    @State private var query = ""
    @State private var filters = NativeActivitySearch()
    @State private var scope: Scope = .catalog
    @State private var topics: [String: [String]] = [:]
    @State private var distances: [UUID: ActivityDistance] = [:]
    @State private var searchProblem: String?
    @State private var busy = false
    @State private var problem: String?

    private var displayed: [ActivityCard] {
        let rows: [ActivityCard] = switch scope {
        case .catalog: catalog
        case .saved: saved
        case .applications: mine
        }
        let now = Date()
        let results = rows.map { ($0, $0.searchCard) }.filter { item, card in
            filters.matches(card, query: query, aliases: topics[item.activity] ?? [],
                            distanceKM: distances[item.id]?.km, now: now)
        }
        let ordered = switch filters.order {
        case .recommended: results
        case .price: results.sorted { $0.1.price < $1.1.price }
        case .date: results.sorted { ($0.1.start ?? .distantFuture) < ($1.1.start ?? .distantFuture) }
        }
        return ordered.map { $0.0 }
    }

    var body: some View {
        List {
            Picker("표시 범위", selection: $scope) {
                ForEach(Scope.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented)
            searchFilters
            NavigationLink("공동 참여 요청") { NativeJointRequests(backend: backend) }
            NavigationLink("하고 싶은 활동 알려주기") { NativeActivityWish(backend: backend, region: region) }
            if busy { ProgressView() }
            ForEach(displayed) { item in
                NavigationLink {
                    NativeActivityDetails(id: item.id, backend: backend) {
                        await refreshSaved()
                    }
                } label: {
                    VStack(alignment:.leading,spacing:5) {
                        Text(item.title).font(.headline)
                        Text(item.region + " · " + (item.price == 0 ? "무료" : "\(item.price)원")).foregroundStyle(.secondary)
                        if let date = item.nextStartsAt ?? item.startsAt { Text(displayDate(date)).font(.caption) }
                        if let context = distances[item.id], let km = context.km {
                            Text(distanceLabel(km, mock: context.mock)).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            if !filters.valid {
                Text("날짜 범위와 참가비 및 거리의 숫자를 확인해 주세요.").foregroundStyle(.secondary)
            } else if filters.hasDistance, !busy, searchProblem == nil, !distances.values.contains(where: { $0.km != nil }) {
                Text("거리 정보가 있는 활동을 찾지 못했어요. 거리 조건을 바꿔 보세요.").foregroundStyle(.secondary)
            } else if !busy && displayed.isEmpty && problem == nil {
                Text("조건에 맞는 활동이 없어요.").foregroundStyle(.secondary)
            }
            if let searchProblem {
                Text(searchProblem).foregroundStyle(.secondary)
                Button("검색 정보 다시 확인") { Task { await load() } }
            }
            if let problem { Text(problem); Button("다시 확인") { Task { await load() } } }
        }
        .navigationTitle("활동")
        .searchable(text: $query, prompt: "활동 검색")
        .task { await load() }
        .refreshable { await load() }
    }

    private var searchFilters: some View {
        DisclosureGroup("활동 검색 필터") {
            TextField("활동 종류", text: $filters.activity)
            TextField("지역", text: $filters.region)
            TextField("최대 참가비 (원)", text: $filters.maximum).keyboardType(.numberPad)
                .disabled(filters.free)
            TextField("최대 직선 거리 (km)", text: $filters.distance).keyboardType(.numberPad)
            Toggle("무료만 보기", isOn: $filters.free)
            Toggle("신청 가능", isOn: $filters.available)
            Toggle("초보자 참여 가능", isOn: $filters.beginner)
            Picker("시간대 (한국 시간)", selection: $filters.slot) {
                ForEach(NativeActivitySearch.Slot.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            dateFilter("시작 날짜", date: $filters.start)
            dateFilter("마지막 날짜", date: $filters.end)
            Picker("정렬", selection: $filters.order) {
                ForEach(NativeActivitySearch.Order.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }
            Button("필터 초기화") { filters = NativeActivitySearch() }
        }
    }

    @ViewBuilder
    private func dateFilter(_ label: String, date: Binding<Date?>) -> some View {
        Toggle(label, isOn: Binding(get: { date.wrappedValue != nil }, set: { isSet in
            date.wrappedValue = isSet ? .now : nil
        }))
        if let selection = Binding(date) {
            DatePicker(label, selection: selection, displayedComponents: .date)
                .environment(\.timeZone, NativeActivitySearch.timeZone)
        }
    }

    private func distanceLabel(_ km: Double, mock: Bool) -> String {
        let distance = km < 0.1 ? "100m 미만" : km.formatted(.number.precision(.fractionLength(1))) + "km"
        return (mock ? "가상 직선 " : "직선 ") + distance
    }

    private func load() async {
        guard !busy, let identity = backend.identity else { return }
        busy = true
        defer { busy = false }
        do {
            async let publicRows:[ActivityCard] = backend.action("experience_query","catalog",EmptyBody())
            async let ownRows:[ActivityCard] = backend.action("experience_query","mine",EmptyBody())
            async let savedRows = fetchSaved()
            let rows = try await (publicRows, ownRows, savedRows)
            guard backend.identity == identity, !Task.isCancelled else { return }
            (catalog, mine, saved) = rows
            problem = nil
        } catch {
            if !Task.isCancelled { problem = error.localizedDescription }
            return
        }
        do {
            async let taxonomy: ActivityTaxonomy = backend.action("intent_catalog", "list", EmptyBody())
            async let local = fetchDistances(catalog + mine + saved)
            let (tax, contexts) = try await (taxonomy, local)
            guard backend.identity == identity, !Task.isCancelled else { return }
            topics = Dictionary(tax.activities.map { ($0.id, [$0.label] + $0.aliases) }, uniquingKeysWith: { first, _ in first })
            distances = contexts
            searchProblem = nil
        } catch {
            if !Task.isCancelled { searchProblem = "활동 종류와 거리 정보를 읽지 못했어요." }
        }
    }

    private func fetchDistances(_ rows: [ActivityCard]) async throws -> [UUID: ActivityDistance] {
        let ids = Set(rows.map(\.id)).sorted { $0.uuidString < $1.uuidString }
        var result: [UUID: ActivityDistance] = [:]
        for start in stride(from: 0, to: ids.count, by: 60) {
            let body = ActivityDistanceRequest(programIDs: Array(ids[start..<min(ids.count, start + 60)]))
            let values: [ActivityDistance] = try await backend.rpc("activity_list_context", body)
            for context in values { result[context.id] = context }
        }
        return result
    }

    private func refreshSaved() async {
        guard let identity = backend.identity else { return }
        do {
            let rows = try await fetchSaved()
            guard backend.identity == identity, !Task.isCancelled else { return }
            saved = rows
            let refreshed = try await fetchDistances(rows)
            guard backend.identity == identity, !Task.isCancelled else { return }
            distances.merge(refreshed) { _, updated in updated }
        } catch {
            if !Task.isCancelled { searchProblem = "저장한 활동의 검색 정보를 갱신하지 못했어요." }
        }
    }

    private func fetchSaved() async throws -> [ActivityCard] {
        try await backend.action("experience_follow", "mine", EmptyBody())
    }
}

struct NativeActivityDetails: View {
    let id: UUID
    let backend: ReelBackend
    var onSavedChange: () async -> Void = {}
    @State private var item: ActivityDetails?
    @State private var isSaved = false
    @State private var alerts = false
    @State private var savesLoaded = false
    @State private var saveBusy = false
    @State private var saveProblem: String?
    @State private var publicLink: URL?
    @State private var isPublic = false
    @State private var shareProblem: String?
    @State private var problem: String?
    @State private var pendingAction: String?
    @State private var busy = false
    private struct Apply: Encodable { let id: UUID; let version: Int }
    private struct Follow: Encodable { let id: UUID; let notify: Bool }
    private struct PublicActivity: Decodable { let id: UUID }

    var body: some View {
        List {
            if let item {
                Section("활동 안내") {
                    Text(item.description)
                    LabeledContent("장소",value:item.venue)
                    LabeledContent("참가비",value:item.price == 0 ? "무료" : "\(item.price)원")
                    if !item.requirements.isEmpty { Text(item.requirements) }
                    if !item.safety.isEmpty { Text(item.safety) }
                    if !item.policy.isEmpty { Text(item.policy) }
                }
                if item.source == nil, item.admission != "INVITE" {
                    if let publicLink {
                        ShareLink(item: publicLink, subject: Text(item.title)) {
                            Label("활동 링크 공유", systemImage: "square.and.arrow.up")
                        }
                    }
                    if let shareProblem {
                        Text(shareProblem).foregroundStyle(.secondary)
                        Button("공개 상태 다시 확인") { Task { await loadPublicLink() } }
                    }
                    Section("저장한 활동") {
                        if savesLoaded {
                            Button(isSaved ? "저장 취소" : "활동 저장") {
                                changeSaved(remove: isSaved, notify: false)
                            }
                            if isSaved {
                                Toggle("새 기수 알림 받기", isOn: Binding(get: { alerts }, set: {
                                    changeSaved(remove: false, notify: $0)
                                }))
                            }
                        } else if saveProblem == nil {
                            ProgressView()
                        }
                        if let saveProblem {
                            Text(saveProblem).foregroundStyle(.secondary)
                            if !savesLoaded { Button("저장 상태 다시 확인") { Task { await loadSaved() } } }
                        }
                    }.disabled(saveBusy)
                }
                if isPublic {
                    NativeGroupParticipation(program: id, available: item.available, canSelect: canApply(item), backend: backend)
                }
                Section("참가") {
                    if let member = item.membership { Text(memberLabel(member.state)) }
                    if let notice = item.paymentNotice { Text(notice) }
                    if canApply(item) {
                        Button("조건에 동의하고 신청") { pendingAction = "apply" }
                        NavigationLink("함께 신청하기") { NativeJointPeerPicker(backend: backend, cohort: id) }
                    }
                    if canAccept(item) {
                        Button(item.admission == "INVITE" ? "조건에 동의하고 초대 수락" : "조건에 동의하고 후속 활동 참여") {
                            pendingAction = "accept"
                        }
                    }
                    if let member = item.membership,["PAYMENT_PENDING","CONFIRMED","APPROVAL_PENDING","WAITING_TERMS","OFFERED"].contains(member.state) {
                        Button("신청 취소",role:.destructive) { pendingAction = "cancel" }
                    }
                }
                Section("일정") {
                    ForEach(item.sessions) { session in
                        LabeledContent(displayDate(session.startsAt),value:session.attendance == nil ? "" : "참석 기록")
                        if session.attendance == "HOST", session.started == true || session.ended {
                            NavigationLink(session.ended ? "그때 만났던 사람 찾기" : "지금 함께하는 사람 찾기") {
                                NativeActivityRecall(session: session.id, backend: backend)
                            }
                            NavigationLink("활동 중 행동 신고") {
                                NativeActivitySessionSafety(session: session.id, backend: backend)
                            }
                            if session.ended {
                                NavigationLink("내 활동 평가") {
                                    NativeActivitySessionReview(session: session.id, backend: backend)
                                }
                            }
                        }
                        if session.ended, session.attendance == "HOST" {
                            NavigationLink("활동 마무리와 다음 참여") {
                                NativeActivityFollowup(session: session.id, backend: backend)
                            }
                        }
                        if item.membership?.state == "CONFIRMED", session.checkInOpen, session.attendance == nil {
                            Button("도착했어요") { perform("self_attendance",body:NativeID(id:session.id)) }
                        }
                    }
                }
            } else if busy { ProgressView() }
            if let problem { Text(problem); Button("다시 확인") { Task { await load() } } }
        }
        .navigationTitle(item?.title ?? "활동 안내")
        .disabled(busy)
        .task {
            await load()
            await loadPublicFeatures()
        }
        .refreshable {
            await load()
            await loadPublicFeatures()
        }
        .confirmationDialog("현재 참가 조건을 확인해 주세요.",isPresented:Binding(get:{pendingAction != nil},set:{ if !$0 { pendingAction = nil } })) {
            if let action = pendingAction,let item {
                Button(action == "cancel" ? "신청 취소" : "조건에 동의",role:action == "cancel" ? .destructive : nil) {
                    perform(action,body:Apply(id:id,version:item.version))
                }
            }
        }
    }

    private func loadPublicFeatures() async {
        guard let item, item.source == nil, item.admission != "INVITE" else {
            isPublic = false
            publicLink = nil
            shareProblem = nil
            return
        }
        async let save: Void = loadSaved()
        async let link: Void = loadPublicLink()
        _ = await (save, link)
    }

    private func loadPublicLink() async {
        isPublic = false
        publicLink = nil
        shareProblem = nil
        guard let identity = backend.identity else { return }
        do {
            let catalogItem: PublicActivity? = try await backend.action("experience_query", "detail", NativeID(id: id),
                                                                         access: .publicRead)
            guard !Task.isCancelled, backend.identity == identity else { return }
            isPublic = catalogItem?.id == id
            if isPublic { publicLink = backend.configuration.publicActivityLink(id) }
        } catch {
            guard !Task.isCancelled, backend.identity == identity else { return }
            shareProblem = "활동의 공개 상태를 확인하지 못했어요."
        }
    }

    private func loadSaved() async {
        do {
            let rows: [ActivityCard] = try await backend.action("experience_follow", "mine", EmptyBody())
            let saved = rows.first { $0.id == id }
            isSaved = saved != nil
            alerts = saved?.notify == true
            savesLoaded = true
            saveProblem = nil
        } catch {
            if !Task.isCancelled { saveProblem = error.localizedDescription }
        }
    }

    private func changeSaved(remove: Bool, notify: Bool) {
        guard !saveBusy else { return }
        saveBusy = true
        Task {
            defer { saveBusy = false }
            do {
                let success: Bool = try await backend.action("experience_follow", remove ? "remove" : "save",
                                                            Follow(id: id, notify: notify))
                guard success else { return }
                isSaved = !remove
                alerts = !remove && notify
                saveProblem = nil
                await onSavedChange()
            } catch {
                if !Task.isCancelled { saveProblem = error.localizedDescription }
            }
        }
    }

    private func canApply(_ item: ActivityDetails) -> Bool {
        item.available && item.source == nil && item.admission != "INVITE" &&
            (item.membership == nil || ["CANCELLED","EXPIRED","WAITING_TERMS","REJECTED"].contains(item.membership?.state ?? "")) &&
            item.membership?.payment != "REFUND_PENDING"
    }

    private func canAccept(_ item: ActivityDetails) -> Bool {
        guard let member = item.membership, member.payment != "REFUND_PENDING",
              item.status == "RECRUITING", ["AFTER_TRIAL", "INVITE"].contains(item.admission) else { return false }
        return ["OFFERED", "WAITING_TERMS"].contains(member.state)
    }

    private func memberLabel(_ state: String) -> String {
        switch state {
        case "CONFIRMED": "참가 확정"
        case "PAYMENT_PENDING": "결제 확인 대기"
        case "APPROVAL_PENDING": "운영자 승인 대기"
        case "OFFERED": "참가 제안을 받았어요"
        case "CANCELLED": "신청 취소"
        default: "참가 조건을 확인해 주세요"
        }
    }

    private func load() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            item = try await backend.action("experience_query","detail",NativeID(id:id))
            problem = item == nil ? "열 수 있는 활동이 없어요." : nil
        } catch { if !Task.isCancelled { problem = error.localizedDescription } }
    }

    private func perform<Body: Encodable>(_ action:String,body:Body) {
        guard !busy else { return }
        busy = true
        Task {
            do {
                let _: IgnoredResponse = try await backend.action("experience_command",action,body)
                busy = false
                await load()
            } catch { busy = false; problem = error.localizedDescription }
        }
    }
}
