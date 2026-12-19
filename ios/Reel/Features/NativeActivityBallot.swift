import SwiftUI

struct NativeGroupActivity: Decodable, Identifiable {
    struct Attendee: Decodable, Identifiable {
        let id: UUID
        let name: String
        let selected: Bool
    }

    let id: UUID
    let title: String
    let venue: String
    let minutes: Int
    let budget: Int
    let costNote: String
    let minimum: Int
    let state: String
    let mine: Bool
    let depositRequired: Bool
    let experienceFlow: Bool
    let system: Bool
    let commitmentStarted: Bool
    let confirmed: Bool
    let confirmedCount: Int
    let chosen: Int?
    let options: [String]
    let votes: [Int]
    let choices: [Int]
    let attendance: String
    let attended: Bool
    let attendancePeers: [Attendee]

    var start: Date? { chosen.flatMap { date(at: $0) } }

    func date(at option: Int) -> Date? {
        guard option > 0, options.indices.contains(option - 1) else { return nil }
        return activityDate(options[option - 1])
    }
}

private struct GroupActivityClock: Decodable {
    let now: String

    static func read(_ backend: ReelBackend) async throws -> Date {
        let clock: Self = try await backend.action("app_query", "self", EmptyBody())
        guard let now = activityDate(clock.now) else { throw ReelBackendError.invalidResponse }
        return now
    }
}

struct NativePairActivityProposal: View {
    let room: UUID
    let peer: UUID
    let backend: ReelBackend
    @Environment(\.dismiss) private var dismiss
    @State private var id = UUID()
    @State private var title = ""
    @State private var venue = ""
    @State private var minutes = "60"
    @State private var budget = "0"
    @State private var costNote = ""
    @State private var dates: [Date] = []
    @State private var dateCount = 1
    @State private var now: Date?
    @State private var problem: String?
    @State private var busy = false

    private struct Proposal: Encodable {
        let id: UUID
        let room: UUID
        let peer: UUID
        let title: String
        let venue: String
        let minutes: Int
        let budget: Int
        let costNote: String
        let minimum = 2
        let options: [String]
    }

    private var proposal: Proposal? {
        let name = ProfileText.normalized(title)
        let place = ProfileText.normalized(venue)
        let note = ProfileText.normalized(costNote)
        guard let now, ProfileText.valid(name, range: 2...80), ProfileText.valid(place, range: 2...120),
              note.count <= 120, let duration = Int(minutes), (15...480).contains(duration),
              let cost = Int(budget), (0...1_000_000).contains(cost), !dates.isEmpty,
              dates.prefix(dateCount).allSatisfy({ $0 > now && $0 <= now.addingTimeInterval(60 * 86_400) }) else { return nil }
        let format = ISO8601DateFormatter()
        let options = dates.prefix(dateCount).map { format.string(from: $0) }
        guard Set(options).count == options.count else { return nil }
        return Proposal(id: id, room: room, peer: peer, title: name, venue: place, minutes: duration,
                        budget: cost, costNote: note, options: options)
    }

    var body: some View {
        Form {
            if let now {
                Section {
                    Text("제안은 무료예요. 두 사람이 가능한 시간을 고르면 시간과 장소를 정할 수 있어요.").foregroundStyle(.secondary)
                    TextField("활동 이름", text: $title)
                    TextField("만나는 장소", text: $venue)
                    TextField("예상 소요 시간 (분)", text: $minutes).keyboardType(.numberPad)
                    TextField("1인 예상 비용 (원)", text: $budget).keyboardType(.numberPad)
                    TextField("별도 비용 안내 (선택)", text: $costNote)
                }
                Section("일정 후보") {
                    ForEach(0..<dateCount, id: \.self) { index in
                        DatePicker("일정 \(index + 1)", selection: $dates[index],
                                   in: now.addingTimeInterval(60)...now.addingTimeInterval(60 * 86_400))
                    }
                    if dateCount < dates.count { Button("일정 후보 추가") { dateCount += 1 } }
                    if dateCount > 1 { Button("마지막 후보 삭제") { dateCount -= 1 } }
                }
                Button("활동 투표 열기") {
                    guard let proposal else { return }
                    Task { await submit(proposal) }
                }.disabled(proposal == nil)
            } else if problem == nil { ProgressView() }
            if let problem {
                Text(problem).foregroundStyle(.secondary)
                if now == nil { Button("다시 확인") { Task { await load() } } }
            }
        }
        .navigationTitle("2인 일정 제안")
        .disabled(busy)
        .task { await load() }
    }

    private func load() async {
        do {
            let date = try await GroupActivityClock.read(backend)
            if dates.isEmpty { dates = (1...3).map { date.addingTimeInterval(Double($0) * 86_400) } }
            now = date
            problem = nil
        } catch { if !Task.isCancelled { problem = error.localizedDescription } }
    }

    private func submit(_ proposal: Proposal) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            let saved: Bool = try await backend.action("friend_activity", "propose", proposal)
            guard saved else { throw ReelBackendError.invalidResponse }
            dismiss()
        } catch { if !Task.isCancelled { problem = error.localizedDescription } }
    }
}

struct NativeActivityBallot: View {
    private struct Write: Encodable {
        let room: UUID
        let id: UUID
        var choices: [Int]?
        var option: Int?
        var present: Bool?
        var peers: [UUID]?
        var venueId: String?
        var twoPerson: Bool?
        var activityFee: Int?
    }
    private struct Scope: Encodable { let room: UUID }
    private struct Venue: Decodable, Identifiable {
        let id: String
        let label: String
        let area: String
        let address: String
    }
    private struct Planning: Decodable {
        struct Socialing: Decodable {
            struct Review: Decodable { let match: UUID }
            let review: Review?
            let budget: Int?
        }
        let room: UUID?
        let socialing: Socialing?
    }

    let room: UUID
    let id: UUID
    let backend: ReelBackend
    @Environment(\.scenePhase) private var scenePhase
    @State private var activity: NativeGroupActivity?
    @State private var options: Set<Int> = []
    @State private var attendees: Set<UUID> = []
    @State private var now = Date()
    @State private var pending: String?
    @State private var planning: Planning?
    @State private var venues: [Venue]?
    @State private var venueOption: Int?
    @State private var venueId = ""
    @State private var fee = "0"
    @State private var problem: String?
    @State private var busy = false

    var body: some View {
        Form {
            if let activity {
                Section(activity.title) {
                    Text("\(activity.venue) · \(activity.minutes)분")
                    Text(activity.budget == 0 ? "무료" : "1인 예상 \(activity.budget.formatted())원")
                    if !activity.costNote.isEmpty { Text(activity.costNote) }
                }
                if activity.commitmentStarted {
                    NavigationLink("약속 상세 및 참가 확정") { NativeAppointmentView(id: id, backend: backend) }
                } else {
                    if activity.state == "VOTING" { voteSection(activity) }
                    if activity.state == "CONFIRMED", let start = activity.start {
                        confirmedSection(activity, start: start)
                    }
                }
                if activity.state == "CANCELLED" { Text("활동이 취소됐어요.") }
                if activity.mine, !activity.commitmentStarted,
                   activity.state == "VOTING" || (activity.state == "CONFIRMED" && activity.start.map({ $0 > now }) == true) {
                    Button("활동 취소", role: .destructive) { pending = "cancel" }
                }
            } else if problem == nil { ProgressView() }
            if let problem {
                Text(problem).foregroundStyle(.secondary)
                Button("다시 확인") { Task { await load() } }
            }
        }
        .disabled(busy)
        .navigationTitle("활동 일정")
        .task(id: scenePhase) {
            if scenePhase == .active { await load() }
            else {
                activity = nil
                planning = nil
                venues = nil
            }
        }
        .refreshable { await load() }
        .confirmationDialog(pending == "cancel" ? "활동을 취소할까요?" : "내 참여를 철회할까요?",
                            isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
                            presenting: pending) { action in
            Button(action == "cancel" ? "활동 취소" : "참여 철회", role: .destructive) {
                send(action, Write(room: room, id: id))
            }
        }
    }

    private func voteSection(_ item: NativeGroupActivity) -> some View {
        let open = item.options.indices.map { $0 + 1 }.filter { item.date(at: $0).map { $0 > now } == true }
        return Section("가능한 시간 · 최소 \(item.minimum)명") {
            if open.isEmpty { Text("가능 시간을 고르는 기간이 지났어요.") }
            ForEach(open, id: \.self) { index in
                let count = item.votes.indices.contains(index - 1) ? item.votes[index - 1] : 0
                Button {
                    if !options.insert(index).inserted { options.remove(index) }
                } label: {
                    Label("\(displayDate(item.options[index - 1])) · \(count)명",
                          systemImage: options.contains(index) ? "checkmark.circle.fill" : "circle")
                }
                .accessibilityValue(options.contains(index) ? "선택됨" : "선택 안 됨")
                if !item.depositRequired, item.mine, item.choices.contains(index), count >= item.minimum {
                    Button(displayDate(item.options[index - 1]) + "로 확정") {
                        send("confirm", Write(room: room, id: id, option: index))
                    }
                }
            }
            if !open.isEmpty {
                Button("가능 시간 저장") { send("vote", Write(room: room, id: id, choices: open.filter(options.contains))) }
            }
            if item.depositRequired, let planning { venueSelection(item, planning: planning) }
        }
    }

    @ViewBuilder
    private func venueSelection(_ item: NativeGroupActivity, planning: Planning) -> some View {
        let choices = item.choices.sorted().filter { option in
            guard let date = item.date(at: option), date.timeIntervalSince(now) >= 900,
                  item.votes.indices.contains(option - 1), item.system || item.mine else { return false }
            return item.votes[option - 1] >= item.minimum || allowsTwoPeople(item, option: option, planning: planning)
        }
        if !choices.isEmpty {
            Picker("최종 시간과 장소 선택", selection: $venueOption) {
                Text("일정을 선택해 주세요").tag(nil as Int?)
                ForEach(choices, id: \.self) { option in
                    Text(displayDate(item.options[option - 1]) +
                         (allowsTwoPeople(item, option: option, planning: planning) ? " · 2인으로 진행" : ""))
                        .tag(Optional(option))
                }
            }
            if let option = venueOption, choices.contains(option) {
                if let venues {
                    if venues.isEmpty { Text("지금 선택할 수 있는 공개 장소가 없어요.") }
                    else {
                        Picker("체크인할 수 있는 공개 장소", selection: $venueId) {
                            Text("장소를 선택해 주세요").tag("")
                            ForEach(venues) { Text($0.label + " · " + $0.area).tag($0.id) }
                        }
                        let place = venues.first { $0.id == venueId }
                        if let place { Text(place.address).foregroundStyle(.secondary) }
                        let budget = planning.socialing?.review?.match == item.id ? planning.socialing?.budget : nil
                        let amount = budget.flatMap { limit in
                            Int(fee).flatMap { $0 >= 0 && $0 <= limit ? $0 : nil }
                        }
                        if let budget {
                            TextField("1인 활동비 (원)", text: $fee).keyboardType(.numberPad)
                            Text("공통 예산은 1인 \(budget.formatted())원까지예요. 보증금은 별도예요.").foregroundStyle(.secondary)
                        }
                        Button("이 시간과 장소로 참가 모집") {
                            guard let place else { return }
                            send("confirm", Write(room: room, id: id, option: option, venueId: place.id,
                                twoPerson: allowsTwoPeople(item, option: option, planning: planning), activityFee: amount))
                        }.disabled(place == nil || (budget != nil && amount == nil))
                    }
                } else {
                    Button("공개 장소 다시 확인") { Task { await load() } }
                }
            }
        }
    }

    private func allowsTwoPeople(_ item: NativeGroupActivity, option: Int, planning: Planning) -> Bool {
        planning.socialing == nil && item.system && item.votes.indices.contains(option - 1) && item.votes[option - 1] == 2
    }

    private func confirmedSection(_ item: NativeGroupActivity, start: Date) -> some View {
        let end = start.addingTimeInterval(Double(item.minutes) * 60)
        return Section("일정 확정") {
            Text(start.formatted(date: .abbreviated, time: .shortened) + " · \(item.confirmedCount)명")
            if item.confirmed && now < start { Button("내 참여 철회") { pending = "withdraw" } }
            if item.confirmed && (end...end.addingTimeInterval(7 * 86_400)).contains(now) {
                if !item.attended { Button("내 참석 기록하기") { send("attend", Write(room: room, id: id, present: true)) } }
                if item.attendance != "ABSENT" {
                    Button("참석하지 않았어요") { send("attend", Write(room: room, id: id, present: false)) }
                }
                if item.attended && !item.attendancePeers.isEmpty {
                    ForEach(item.attendancePeers) { person in
                        Button {
                            if !attendees.insert(person.id).inserted { attendees.remove(person.id) }
                        } label: {
                            Label(person.name, systemImage: attendees.contains(person.id) ? "checkmark.circle.fill" : "circle")
                        }.accessibilityValue(attendees.contains(person.id) ? "선택됨" : "선택 안 됨")
                    }
                    Button("함께한 사람 저장") {
                        send("attest", Write(room: room, id: id, peers: item.attendancePeers.map(\.id).filter(attendees.contains)))
                    }
                }
            }
            if item.attendance == "PEER" { Text("상호 참석 확인") }
            else if item.attendance == "DISPUTED" { Text("참석 기록이 서로 달라요.") }
            else if item.attendance == "ABSENT" { Text("미참석 기록") }
            else if item.attended { Text("내 참석 기록") }
        }
    }

    private func load() async {
        guard !busy, let identity = backend.identity else { return }
        busy = true
        defer { busy = false }
        do { try await refresh(identity) }
        catch {
            guard !Task.isCancelled, backend.identity == identity else { return }
            activity = nil
            problem = error.localizedDescription
        }
    }

    private func refresh(_ identity: SessionIdentity) async throws {
        async let history: [NativeGroupActivity] = backend.action("friend_activity", "list", Scope(room: room))
        async let time = GroupActivityClock.read(backend)
        let (available, date) = try await (history, time)
        try Task.checkCancellation()
        try backend.verify(identity)
        guard scenePhase == .active else { return }
        guard let found = available.first(where: { $0.id == id }) else {
            throw ReelBackendError.unavailable
        }
        activity = found
        now = date
        options = Set(found.choices)
        attendees = Set(found.attendancePeers.filter(\.selected).map(\.id))
        problem = nil
        planning = nil
        venues = nil
        guard found.depositRequired, found.state == "VOTING", !found.commitmentStarted else { return }
        do {
            async let status: Planning = backend.action("friend_group", "status", EmptyBody())
            async let places: [Venue] = backend.action("friend_commitment", "venues", Scope(room: room))
            let (latest, catalog) = try await (status, places)
            try Task.checkCancellation()
            try backend.verify(identity)
            guard scenePhase == .active else { return }
            guard latest.room == room else {
                activity = nil
                throw ReelBackendError.unavailable
            }
            planning = latest
            venues = catalog
        } catch {
            try Task.checkCancellation()
            try backend.verify(identity)
            guard scenePhase == .active else { return }
            problem = error.localizedDescription
        }
    }

    private func send(_ action: String, _ payload: Write) {
        guard !busy, let identity = backend.identity else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                let saved: Bool = try await backend.action("friend_activity", action, payload)
                guard saved else { throw ReelBackendError.invalidResponse }
                try await refresh(identity)
            } catch {
                guard !Task.isCancelled, backend.identity == identity, scenePhase == .active else { return }
                let failure = error.localizedDescription
                do { try await refresh(identity) } catch { activity = nil }
                problem = failure
            }
        }
    }
}
