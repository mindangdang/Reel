import SwiftUI

private struct ActivityCard: Decodable, Identifiable {
    let id: UUID
    let title: String
    let region: String
    let activity: String
    let price: Int
    let startsAt: String?
}
private struct ActivityDetails: Decodable {
    struct Membership: Decodable { let state: String; let payment: String }
    struct Slot: Decodable, Identifiable {
        let id: UUID
        let startsAt: String
        let endsAt: String
        let checkInOpen: Bool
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
    let backend: ReelBackend
    @State private var catalog: [ActivityCard] = []
    @State private var mine: [ActivityCard] = []
    @State private var query = ""
    @State private var free = false
    @State private var mineOnly = false
    @State private var busy = false
    @State private var problem: String?

    private var displayed: [ActivityCard] {
        (mineOnly ? mine : catalog).filter { item in
            (!free || item.price == 0) && (query.isEmpty ||
                [item.title,item.region,item.activity].contains { $0.localizedCaseInsensitiveContains(query) })
        }
    }

    var body: some View {
        List {
            Picker("표시 범위", selection: $mineOnly) {
                Text("공개 활동").tag(false)
                Text("내 신청").tag(true)
            }.pickerStyle(.segmented)
            Toggle("무료만 보기",isOn:$free)
            NavigationLink("공동 참여 요청") { NativeJointRequests(backend: backend) }
            if busy { ProgressView() }
            ForEach(displayed) { item in
                NavigationLink {
                    NativeActivityDetails(id:item.id,backend:backend)
                } label: {
                    VStack(alignment:.leading,spacing:5) {
                        Text(item.title).font(.headline)
                        Text(item.region + " · " + (item.price == 0 ? "무료" : "\(item.price)원")).foregroundStyle(.secondary)
                        if let date=item.startsAt { Text(displayDate(date)).font(.caption) }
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
            (catalog,mine) = try await (publicRows,ownRows)
            problem = nil
        } catch { if !Task.isCancelled { problem = error.localizedDescription } }
    }
}

struct NativeActivityDetails: View {
    let id: UUID
    let backend: ReelBackend
    @State private var item: ActivityDetails?
    @State private var problem: String?
    @State private var pendingAction: String?
    @State private var busy = false
    private struct Apply: Encodable { let id: UUID; let version: Int }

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
        .task { await load() }
        .refreshable { await load() }
        .confirmationDialog("현재 참가 조건을 확인해 주세요.",isPresented:Binding(get:{pendingAction != nil},set:{ if !$0 { pendingAction = nil } })) {
            if let action = pendingAction,let item {
                Button(action == "cancel" ? "신청 취소" : "조건에 동의",role:action == "cancel" ? .destructive : nil) {
                    perform(action,body:Apply(id:id,version:item.version))
                }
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
