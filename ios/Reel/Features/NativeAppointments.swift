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
        let finalPrice: Int
        var id: String { activity + ":" + venue + ":" + startsAt }
    }
    let options: [Option]
    let appointment: UUID?
    let version: Int?
    let canChoose: Bool
}

private struct RoomRequest: Encodable { let room: UUID }
private struct PlanRequest: Encodable { let match: UUID }
private struct PlanChoice: Encodable {
    let match: UUID
    let version: Int?
    let activity: String
    let venue: String
    let startsAt: String
}
private struct AppointmentActivity: Decodable, Identifiable { let id: UUID; let title: String }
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
    @State private var activities: [AppointmentActivity] = []
    @State private var plan: AppointmentPlan?
    @State private var error: String?
    @State private var busy = false

    var body: some View {
        List {
            if let plan {
                Section("추천 약속") {
                    if plan.options.isEmpty { Text("현재 조건에 맞는 시간과 장소가 없어요.").foregroundStyle(.secondary) }
                    ForEach(plan.options) { item in
                        VStack(alignment: .leading) {
                            Text(item.label + " · " + item.place)
                            Text(displayDate(item.startsAt) + " · \(item.finalPrice)원").font(.caption)
                            if plan.canChoose { Button("이 시간과 장소 제안") { choose(item) }.disabled(busy) }
                        }
                    }
                }
            }
            Section("현재 및 지난 약속") {
                ForEach(activities) { item in
                    NavigationLink(item.title) { NativeAppointmentView(id: item.id, backend: backend) }
                }
                if let id = plan?.appointment, !activities.contains(where: { $0.id == id }) {
                    NavigationLink("현재 약속") { NativeAppointmentView(id: id, backend: backend) }
                }
                if activities.isEmpty && plan?.appointment == nil && !busy { Text("표시할 약속이 없어요.").foregroundStyle(.secondary) }
            }
            if let error { Text(error); Button("다시 확인") { Task { await refresh() } } }
        }
        .navigationTitle("약속")
        .task { await refresh() }
        .refreshable { await refresh() }
    }

    private func choose(_ item: AppointmentPlan.Option) {
        guard let match, plan?.canChoose == true, !busy else { return }
        busy = true
        Task {
            do {
                let _: UUID = try await backend.action("socialing_plan", "choose", PlanChoice(match: match,
                    version: plan?.version, activity: item.activity, venue: item.venue, startsAt: item.startsAt))
                busy = false
                await refresh()
            } catch { busy = false; self.error = error.localizedDescription }
        }
    }

    private func refresh() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            activities = try await backend.action("friend_activity", "list", RoomRequest(room: room))
            if let match { plan = try await backend.action("socialing_plan", "list", PlanRequest(match: match)) }
            error = nil
        } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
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
                    if status.creditMode == true {
                        LabeledContent("내 보증금", value: "\(status.amount)C")
                        if let state = status.deposit { LabeledContent("보증금 상태", value: depositLabel(state)) }
                        if status.canDeposit { Button("\(status.amount)C 보증금 제출") { deposit = true } }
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
        .confirmationDialog("내 크레딧으로 보증금을 제출할까요?", isPresented: $deposit) {
            if let current = status { Button("\(current.amount)C 제출") { command("deposit", AppointmentWrite(id: id, version: current.version, agreed: true, amount: current.amount)) } }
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
    let precise = ISO8601DateFormatter()
    precise.formatOptions = [.withInternetDateTime,.withFractionalSeconds]
    return (precise.date(from: value) ?? ISO8601DateFormatter().date(from: value))?
        .formatted(date: .abbreviated, time: .shortened) ?? value
}
