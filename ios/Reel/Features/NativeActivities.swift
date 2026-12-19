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
}
private struct ActivityDetails: Decodable {
    struct Membership: Decodable { let state: String; let payment: String }
    struct Slot: Decodable, Identifiable {
        let id: UUID
        let startsAt: String
        let endsAt: String
        let checkInOpen: Bool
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
    @State private var free = false
    @State private var scope: Scope = .catalog
    @State private var bookable = false
    @State private var beginner = false
    @State private var busy = false
    @State private var problem: String?

    private var displayed: [ActivityCard] {
        let rows: [ActivityCard] = switch scope {
        case .catalog: catalog
        case .saved: saved
        case .applications: mine
        }
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return rows.filter { item in
            (!free || item.price == 0)
                && (!bookable || item.available)
                && (!beginner || item.beginner == true)
                && (term.isEmpty || [item.title, item.region, item.activity].contains {
                    $0.localizedCaseInsensitiveContains(term)
                })
        }
    }

    var body: some View {
        List {
            Picker("표시 범위", selection: $scope) {
                ForEach(Scope.allCases, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented)
            DisclosureGroup("활동 검색 필터") {
                Toggle("무료만 보기", isOn: $free)
                Toggle("신청 가능", isOn: $bookable)
                Toggle("초보자 참여 가능", isOn: $beginner)
            }
            NavigationLink("공동 참여 요청") { NativeJointRequests(backend: backend) }
            NavigationLink("하고 싶은 활동 알려주기") { NativeActivityWish(backend: backend, region: region) }
            if busy { ProgressView() }
            ForEach(displayed) { item in
                NavigationLink {
                    NativeActivityDetails(id: item.id, backend: backend) {
                        if let latest = try? await fetchSaved() { saved = latest }
                    }
                } label: {
                    VStack(alignment:.leading,spacing:5) {
                        Text(item.title).font(.headline)
                        Text(item.region + " · " + (item.price == 0 ? "무료" : "\(item.price)원")).foregroundStyle(.secondary)
                        if let date = item.nextStartsAt ?? item.startsAt { Text(displayDate(date)).font(.caption) }
                    }
                }
            }
            if !busy && displayed.isEmpty && problem == nil { Text("조건에 맞는 활동이 없어요.").foregroundStyle(.secondary) }
            if let problem { Text(problem); Button("다시 확인") { Task { await load() } } }
        }
        .navigationTitle("활동")
        .searchable(text:$query,prompt:"활동이나 지역 검색")
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            async let publicRows:[ActivityCard] = backend.action("experience_query","catalog",EmptyBody())
            async let ownRows:[ActivityCard] = backend.action("experience_query","mine",EmptyBody())
            async let savedRows = fetchSaved()
            (catalog, mine, saved) = try await (publicRows, ownRows, savedRows)
            problem = nil
        } catch { if !Task.isCancelled { problem = error.localizedDescription } }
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
    @State private var problem: String?
    @State private var pendingAction: String?
    @State private var busy = false
    private struct Apply: Encodable { let id: UUID; let version: Int }
    private struct Follow: Encodable { let id: UUID; let notify: Bool }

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
                Section("참가") {
                    if let member = item.membership { Text(memberLabel(member.state)) }
                    if let notice = item.paymentNotice { Text(notice) }
                    if canApply(item) {
                        Button("조건에 동의하고 신청") { pendingAction = "apply" }
                        NavigationLink("함께 신청하기") { NativeJointPeerPicker(backend: backend, cohort: id) }
                    }
                    if ["AFTER_TRIAL","INVITE"].contains(item.admission),item.membership?.state == "OFFERED" {
                        Button("조건에 동의하고 수락") { pendingAction = "accept" }
                    }
                    if let member = item.membership,["PAYMENT_PENDING","CONFIRMED","APPROVAL_PENDING","WAITING_TERMS","OFFERED"].contains(member.state) {
                        Button("신청 취소",role:.destructive) { pendingAction = "cancel" }
                    }
                }
                Section("일정") {
                    ForEach(item.sessions) { session in
                        LabeledContent(displayDate(session.startsAt),value:session.attendance == nil ? "" : "참석 기록")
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
            if let item, item.source == nil, item.admission != "INVITE" { await loadSaved() }
        }
        .refreshable {
            await load()
            if let item, item.source == nil, item.admission != "INVITE" { await loadSaved() }
        }
        .confirmationDialog("현재 참가 조건을 확인해 주세요.",isPresented:Binding(get:{pendingAction != nil},set:{ if !$0 { pendingAction = nil } })) {
            if let action = pendingAction,let item {
                Button(action == "cancel" ? "신청 취소" : "조건에 동의",role:action == "cancel" ? .destructive : nil) {
                    perform(action,body:Apply(id:id,version:item.version))
                }
            }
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
