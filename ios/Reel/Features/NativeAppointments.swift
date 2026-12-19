import CoreLocation
import SwiftUI

struct NativeAppointment: Decodable {
    let status: String
    let startsAt: String
    let venue: String?
    let address: String?
    let version: Int
    let amount: Int
    let funded: Int
    let creditMode: Bool?
    let mock: Bool?
    let canCancel: Bool
    let canWithdraw: Bool
    let canDeposit: Bool
    let canCheckIn: Bool
    let canDispute: Bool
    let deposit: String?
    let attendance: String?
    let pointsEarned: Int?
}

struct NativeWallet: Decodable {
    struct Entry: Decodable, Identifiable { let id: UUID; let delta: Int; let reason: String; let at: String }
    let balance: Int
    let entries: [Entry]
}

private struct AppointmentPlan: Decodable {
    struct Option: Decodable, Identifiable {
        let activity: String
        let label: String
        let venue: String
        let place: String
        let startsAt: String
        let minutes: Int
        let finalPrice: Int
        var id: String { activity + ":" + venue + ":" + startsAt }
    }
    let options: [Option]
    let appointment: UUID?
    let version: Int?
    let canChoose: Bool
    let canAddAvailability: Bool
    let availabilityCount: Int
    let directEnabled: Bool?
    let directBudget: Int?
}

private struct RoomRequest: Encodable { let room: UUID }
private struct PlanRequest: Encodable { let match: UUID; let activity: String? }
private struct PlanChoice: Encodable {
    struct Terms: Encodable { let title: String; let minutes: Int; let estimate: Int }
    let match: UUID
    let version: Int?
    let activity: String
    let venue: String
    let startsAt: String
    let direct: Terms?
}
private struct FollowupWindows: Encodable { let match: UUID; let windows: [MatchWindows]; let preferredActivity: String? }
private struct AppointmentAgreement: Decodable { let count: Int; let required: Int; let version: Int; let canAgree: Bool; let agreed: Bool }
private struct AppointmentWrite: Encodable {
    let id: UUID
    let version: Int
    var agreed: Bool? = nil
    var agree: Bool? = nil
    var amount: Int? = nil
    var reason: String? = nil
}
private struct CheckinChallenge: Decodable { let nonce: UUID?; let status: String? }
private struct CheckinResult: Decodable { let status: String; let message: String? }
private struct CheckinWrite: Encodable {
    let id: UUID
    let version: Int
    let nonce: UUID
    let lat: Double
    let lon: Double
    let accuracy: Double
    let measuredAt: String
    let mocked: Bool
}

struct NativeAppointmentsView: View {
    let room: UUID
    var match: UUID? = nil
    let backend: ReelBackend
    @Environment(\.scenePhase) private var scenePhase
    @State private var activities: [NativeGroupActivity] = []
    @State private var plan: AppointmentPlan?
    @State private var error: String?
    @State private var busy = false
    @State private var filter = ""
    @State private var direct: AppointmentPlan.Option?
    @State private var availability = false

    var body: some View {
        List {
            if let plan {
                Section("추천 약속") {
                    Picker("다른 활동과 시간 보기", selection: $filter) {
                        Text("추천순").tag("")
                        ForEach(NativeMatchingView.activities,id:\.0) { Text($0.1).tag($0.0) }
                    }.disabled(busy)
                    if plan.options.isEmpty {
                        Text("현재 조건에 맞는 시간과 장소가 없어요.").foregroundStyle(.secondary)
                        NavigationLink("그룹 대화에서 일정 이야기하기") {
                            NativeConversationView(model: ConversationModel(conversation:.init(scope:.group,id:room),backend:backend),title:"그룹 대화")
                        }
                    }
                    ForEach(plan.options) { item in
                        VStack(alignment: .leading) {
                            Text(item.label + " · " + item.place)
                            Text(displayDate(item.startsAt) + " · \(item.finalPrice)원").font(.caption)
                            if plan.canChoose {
                                Button("이 시간과 장소 제안") { choose(item) }.buttonStyle(.borderless).disabled(busy)
                                if plan.directEnabled == true && (plan.directBudget ?? 0) >= item.finalPrice {
                                    Button("이 장소에서 직접 제안") { direct = item }.buttonStyle(.borderless).disabled(busy)
                                }
                            }
                        }
                    }
                }
                if plan.canAddAvailability {
                    Section("다음에 가능한 일정") {
                        Text("\(plan.availabilityCount)/4명 일정 등록")
                        Button("가능한 일정 추가") { availability = true }.disabled(busy)
                    }
                }
            }
            NavigationLink("그룹에서 하고 싶은 활동 알려주기") {
                NativeActivityWish(backend: backend, region: "", group: room)
            }
            NavigationLink("장소 혜택") { NativeVenueBenefits(room: room, backend: backend) }
            Section("현재 및 지난 약속") {
                ForEach(activities) { item in
                    NavigationLink(item.title) {
                        if item.experienceFlow || item.commitmentStarted || item.id == plan?.appointment {
                            NativeAppointmentView(id: item.id, backend: backend)
                        }
                        else { NativeActivityBallot(room: room, id: item.id, backend: backend) }
                    }
                    .accessibilityIdentifier("native-appointment-" + item.id.uuidString.lowercased())
                }
                if let id = plan?.appointment, !activities.contains(where: { $0.id == id }) {
                    NavigationLink("현재 약속") { NativeAppointmentView(id: id, backend: backend) }
                        .accessibilityIdentifier("native-appointment-" + id.uuidString.lowercased())
                }
                if activities.isEmpty && plan?.appointment == nil && !busy { Text("표시할 약속이 없어요.").foregroundStyle(.secondary) }
            }
            if let error { Text(error); Button("다시 확인") { Task { await refresh() } } }
        }
        .navigationTitle("약속")
        .task(id: scenePhase) {
            if scenePhase == .active { await refresh() }
            else { clear() }
        }
        .refreshable { await refresh() }
        .onChange(of: filter) { Task { await refresh() } }
        .onAppear {
            if scenePhase == .active && !activities.isEmpty { Task { await refresh() } }
        }
        .sheet(item:$direct) { option in
            DirectPlanForm(option:option,budget:plan?.directBudget ?? option.finalPrice) { terms in choose(option,terms:terms) }
        }
        .sheet(isPresented:$availability) {
            FollowupAvailabilityForm { windows, activity in registerAvailability(windows, activity:activity) }
        }
    }

    private func choose(_ item: AppointmentPlan.Option, terms: PlanChoice.Terms? = nil) {
        guard let match, plan?.canChoose == true, !busy else { return }
        busy = true
        Task {
            do {
                let _: UUID = try await backend.action("socialing_plan", "choose", PlanChoice(match: match,
                    version: plan?.version, activity: item.activity, venue: item.venue, startsAt: item.startsAt, direct:terms))
                busy = false
                await refresh()
            } catch { busy = false; self.error = error.localizedDescription }
        }
    }

    private func registerAvailability(_ windows: [MatchWindows], activity: String?) {
        guard let match, !busy else { return }
        busy = true
        Task {
            do {
                let saved: Bool = try await backend.action("socialing_plan","availability",FollowupWindows(match:match,windows:windows,preferredActivity:activity))
                guard saved else { throw ReelBackendError.unavailable }
                busy = false
                await refresh()
            } catch { busy = false; self.error = error.localizedDescription }
        }
    }

    private func refresh() async {
        guard !busy, let identity = backend.identity else { return }
        busy = true
        defer { busy = false }
        do {
            let history: [NativeGroupActivity] = try await backend.action("friend_activity", "list", RoomRequest(room: room))
            guard !Task.isCancelled, scenePhase == .active else { return }
            try backend.verify(identity)
            activities = history
        } catch {
            guard !Task.isCancelled, backend.identity == identity, scenePhase == .active else { return }
            clear()
            self.error = error.localizedDescription
            return
        }
        do {
            if let match {
                let value: AppointmentPlan = try await backend.action("socialing_plan", "list",
                    PlanRequest(match: match, activity: filter.isEmpty ? nil : filter))
                guard !Task.isCancelled, scenePhase == .active else { return }
                try backend.verify(identity)
                plan = value
            }
            error = nil
        } catch {
            guard !Task.isCancelled, backend.identity == identity, scenePhase == .active else { return }
            plan = nil
            self.error = error.localizedDescription
        }
    }

    private func clear() {
        activities = []
        plan = nil
        error = nil
    }
}

private struct DirectPlanForm: View {
    let option: AppointmentPlan.Option
    let budget: Int
    let submit: (PlanChoice.Terms) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var duration = ""
    @State private var estimate = ""

    private var terms: PlanChoice.Terms? {
        let name = ProfileText.normalized(title)
        guard ProfileText.valid(name,range:2...60), let minutes = Int(duration), let cost = Int(estimate),
              minutes >= 30, minutes <= option.minutes, minutes.isMultiple(of:15), cost >= option.finalPrice, cost <= budget else { return nil }
        return .init(title:name,minutes:minutes,estimate:cost)
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("활동 이름",text:$title)
                TextField("활동 시간 (분)",text:$duration).keyboardType(.numberPad)
                TextField("1인 예상 비용 (원)",text:$estimate).keyboardType(.numberPad)
                Text("최대 \(option.minutes)분 · 예상 비용 \(option.finalPrice)~\(budget)원")
                Button("이 조건으로 약속 제안") { if let terms { submit(terms); dismiss() } }.disabled(terms == nil)
            }.navigationTitle("직접 약속 제안")
            .task { if title.isEmpty { title = option.label; duration = String(option.minutes); estimate = String(option.finalPrice) } }
        }
    }
}

private struct FollowupAvailabilityForm: View {
    let submit: ([MatchWindows], String?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var start = Date().addingTimeInterval(86_400)
    @State private var end = Date().addingTimeInterval(90_000)
    @State private var windows: [MatchWindows] = []
    @State private var activity = ""

    private var canAdd: Bool { windows.count < 8 && (3_600...28_800).contains(end.timeIntervalSince(start)) }

    var body: some View {
        NavigationStack {
            Form {
                DatePicker("시작",selection:$start,in:Date().addingTimeInterval(43_260)...Date().addingTimeInterval(2_592_000))
                DatePicker("끝",selection:$end,in:start.addingTimeInterval(3_600)...start.addingTimeInterval(28_800))
                Button("이 시간대 추가") { addWindow() }.disabled(!canAdd)
                ForEach(windows,id:\.self) { item in
                    LabeledContent(displayDate(item.start),value:displayDate(item.end))
                }.onDelete { windows.remove(atOffsets:$0) }
                Picker("다음에 하고 싶은 활동",selection:$activity) {
                    Text("선택 안 함").tag("")
                    ForEach(NativeMatchingView.activities,id:\.0) { Text($0.1).tag($0.0) }
                }
                Button("다음 일정 저장") { submit(windows,activity.isEmpty ? nil : activity); dismiss() }.disabled(windows.isEmpty)
            }.navigationTitle("다음에 가능한 일정")
            .onChange(of:start) { if !(3_600...28_800).contains(end.timeIntervalSince(start)) { end = start.addingTimeInterval(3_600) } }
        }
    }

    private func addWindow() {
        let iso = ISO8601DateFormatter()
        let selection = MatchWindows(start:iso.string(from:start),end:iso.string(from:end))
        if !windows.contains(selection) { windows.append(selection) }
    }
}

struct NativeAppointmentView: View {
    let id: UUID
    let backend: ReelBackend
    @State private var status: NativeAppointment?
    @State private var agreement: AppointmentAgreement?
    @State private var error: String?
    @State private var busy = false
    @State private var deposit = false
    @State private var cancellation = false
    @State private var dispute = false
    @State private var reason = ""
    @State private var locator = RegionLocator()

    var body: some View {
        Form {
            if let status {
                Section("약속 상태") {
                    Text(displayDate(status.startsAt))
                    if let venue = status.venue { Text(venue) }
                    if let address = status.address { Text(address).textSelection(.enabled) }
                    LabeledContent("현재 상태", value: appointmentLabel(status.status))
                    if let attendance = status.attendance { LabeledContent("참석 확인", value: attendance == "GPS" ? "위치 확인 완료" : "운영 확인 완료") }
                    if status.attendance != nil {
                        NavigationLink("함께 만난 그룹원") { NativeAttendedPeers(appointment:id,backend:backend) }
                    }
                    if let points = status.pointsEarned { LabeledContent("참석 보상", value: "+\(points)C") }
                }
                if let agreement {
                    Section("현재 약속 동의") {
                        Text("\(agreement.count)/\(agreement.required)명 동의")
                        if agreement.canAgree { Button(agreement.agreed ? "동의 철회" : "이 약속에 동의") { agree(agreement) } }
                    }
                }
                Section("보증금과 체크인") {
                    if status.creditMode == true || status.mock == true || status.deposit != nil {
                        LabeledContent("내 보증금", value: amountLabel(status))
                        if let state = status.deposit {
                            LabeledContent("보증금 상태", value: depositLabel(state))
                                .accessibilityElement(children: .ignore)
                                .accessibilityLabel("보증금 상태")
                                .accessibilityValue(depositLabel(state))
                                .accessibilityIdentifier("native-appointment-deposit-state")
                        }
                        if status.canDeposit, status.creditMode == true || status.mock == true {
                            Button(amountLabel(status) + " 보증금 제출") { deposit = true }
                        }
                    }
                    if status.canCheckIn { Button("현재 위치로 체크인") { checkIn(status) } }
                    if status.canWithdraw { Button("참여 철회", role: .destructive) { command("withdraw", AppointmentWrite(id: id, version: status.version)) } }
                    if status.canCancel { Button("약속 취소 동의", role: .destructive) { cancellation = true } }
                    if status.canDispute {
                        TextField("참석 심사 요청 사유", text: $reason)
                        Button("참석 심사 요청") { dispute = true }.disabled(reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }
            } else if busy { ProgressView() }
            else { Text("열 수 있는 약속 정보가 없어요.").foregroundStyle(.secondary) }
            if let error { Text(error); Button("다시 확인") { Task { await refresh() } } }
        }
        .navigationTitle("약속 상세")
        .disabled(busy)
        .task { await refresh() }
        .refreshable { await refresh() }
        .confirmationDialog(status?.creditMode == true ? "내 크레딧으로 보증금을 제출할까요?" : "모의 보증금을 제출할까요?", isPresented: $deposit) {
            if let current = status { Button(amountLabel(current) + " 제출") { command("deposit", AppointmentWrite(id: id, version: current.version, agreed: true, amount: current.amount)) } }
        }
        .confirmationDialog("약속 취소에 동의할까요?", isPresented: $cancellation) {
            if let current = status { Button("취소에 동의", role: .destructive) { command("cancel", AppointmentWrite(id: id, version: current.version, agreed: true)) } }
        }
        .confirmationDialog("운영자에게 참석 심사를 요청할까요?", isPresented: $dispute) {
            if let current = status { Button("심사 요청") { command("dispute", AppointmentWrite(id: id, version: current.version, reason: reason)) } }
        }
    }

    private func refresh() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            async let next: NativeAppointment? = backend.action("friend_commitment", "status", NativeID(id: id))
            async let nextAgreement: AppointmentAgreement? = backend.action("friend_group", "activity_agreement", NativeID(id: id))
            (status,agreement) = try await (next,nextAgreement)
            error = nil
        } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
    }

    private func command(_ action: String, _ body: AppointmentWrite) {
        commit {
            let _: IgnoredResponse = try await backend.action("friend_commitment", action, body)
        }
    }

    private func agree(_ previous: AppointmentAgreement) {
        commit {
            let _: AppointmentAgreement? = try await backend.action("friend_group", "agree_activity",
                AppointmentWrite(id: id, version: previous.version, agree: !previous.agreed))
        }
    }

    private func checkIn(_ current: NativeAppointment) {
        commit {
            let request = AppointmentWrite(id: id, version: current.version)
            let check: CheckinChallenge = try await backend.action("friend_commitment", "challenge", request)
            if check.status == "CHECKED_IN" { return }
            guard let nonce = check.nonce, let lease = backend.identity else { throw ReelBackendError.invalidResponse }
            let location = try await locator.current()
            try backend.verify(lease)
            let reply: CheckinResult = try await backend.action("friend_commitment", "checkin", CheckinWrite(id: id,
                version: current.version, nonce: nonce, lat: location.coordinate.latitude, lon: location.coordinate.longitude,
                accuracy: location.horizontalAccuracy, measuredAt: ISO8601DateFormatter().string(from: location.timestamp),
                mocked: location.sourceInformation?.isSimulatedBySoftware ?? false))
            guard reply.status == "CHECKED_IN" else { throw ReelBackendError.unavailable }
        }
    }

    private func commit(_ operation: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true
        Task {
            do { try await operation(); busy = false; await refresh() }
            catch {
                busy = false
                await refresh()
                self.error = error.localizedDescription
            }
        }
    }

    private func appointmentLabel(_ value: String) -> String {
        switch value {
        case "CONSENT_PENDING": "동의 대기 중"
        case "CONFIRMED": "확정됨"
        case "COMPLETED": "완료됨"
        case "CANCELLED": "취소됨"
        case "EXPIRED", "INVALIDATED": "기한 종료"
        default: "약속 확인 중"
        }
    }

    private func amountLabel(_ current: NativeAppointment) -> String {
        current.amount.formatted() + (current.creditMode == true ? "C" : "원")
    }

    private func depositLabel(_ value: String) -> String {
        switch value {
        case "HELD": "보유 중"
        case "REFUNDED": "환급 완료"
        case "UNDER_REVIEW": "심사 중"
        default: "처리 중"
        }
    }
}

func displayDate(_ value: String) -> String {
    activityDate(value)?.formatted(date: .abbreviated, time: .shortened) ?? value
}

func activityDate(_ value: String) -> Date? {
    let precise = ISO8601DateFormatter()
    precise.formatOptions = [.withInternetDateTime,.withFractionalSeconds]
    return precise.date(from: value) ?? ISO8601DateFormatter().date(from: value)
}
