import SwiftUI

private enum ActivityWishSlot: String, Codable, CaseIterable {
    case anytime = "ANY", weekend = "WEEKEND", weekendMorning = "WEEKEND_AM", weekendAfternoon = "WEEKEND_PM"
    case weekdayMorning = "WEEKDAY_AM", weekdayLunch = "WEEKDAY_LUNCH"
    case weekdayAfternoon = "WEEKDAY_AFTERNOON", weekdayEvening = "WEEKDAY_PM"

    var label: String {
        switch self {
        case .anytime: "시간 상관없음"
        case .weekend: "주말"
        case .weekendMorning: "주말 오전"
        case .weekendAfternoon: "주말 오후"
        case .weekdayMorning: "평일 오전"
        case .weekdayLunch: "평일 점심"
        case .weekdayAfternoon: "평일 오후"
        case .weekdayEvening: "평일 저녁"
        }
    }
}

private enum ActivityWishFrequency: String, Codable, CaseIterable {
    case any = "ANY", once = "ONCE", recurring = "RECURRING"

    var label: String {
        switch self {
        case .any: "횟수 상관없음"
        case .once: "한 번"
        case .recurring: "여러 회차"
        }
    }
}

struct NativeActivityWish: View {
    private struct Scope: Encodable { let groupRoom: UUID? }
    private struct Key: Encodable { let activity: String; let region: String; let groupRoom: UUID? }
    private struct Wish: Decodable, Identifiable {
        var id: String { activity + ":" + region }
        let activity: String
        let label: String
        let region: String
        let slot: ActivityWishSlot
        let budget: Int
        let frequency: ActivityWishFrequency
        let beginner: Bool
        let nearby: Bool
    }

    private struct Save: Encodable {
        let activity: String
        let region: String
        let groupRoom: UUID?
        let slot: ActivityWishSlot
        let budget: Int
        let frequency: ActivityWishFrequency
        let beginner: Bool
        let nearby: Bool
    }

    private struct Catalog: Decodable {
        struct Activity: Decodable, Identifiable { let id: String; let label: String }
        let activities: [Activity]
    }

    let backend: ReelBackend
    let group: UUID?
    @State private var area: String
    @State private var activities: [Catalog.Activity]?
    @State private var wishes: [Wish] = []
    @State private var activity = ""
    @State private var budget = ""
    @State private var slot = ActivityWishSlot.anytime
    @State private var frequency = ActivityWishFrequency.any
    @State private var beginner = false
    @State private var nearby = false
    @State private var busy = false
    @State private var notice: String?
    @State private var problem: String?

    init(backend: ReelBackend, region: String, group: UUID? = nil) {
        self.backend = backend
        self.group = group
        _area = State(initialValue: region)
    }

    private var entry: Save? {
        let region = area.trimmingCharacters(in: .whitespacesAndNewlines)
        guard activities?.contains(where: { $0.id == activity }) == true,
              (2...60).contains(region.count), let amount = Int(budget), (0...2_000_000).contains(amount) else {
            return nil
        }
        return Save(activity: activity, region: region, groupRoom: group, slot: slot, budget: amount,
                    frequency: frequency, beginner: beginner, nearby: nearby)
    }

    var body: some View {
        Form {
            if let activities {
                Section {
                    Picker("희망 활동", selection: $activity) {
                        Text("활동 선택").tag("")
                        ForEach(activities) { Text($0.label).tag($0.id) }
                    }
                    TextField("희망 생활권", text: $area)
                    TextField("신청 1건당 최대 참가비 (원)", text: $budget).keyboardType(.numberPad)
                    Picker("가능한 시간대", selection: $slot) {
                        ForEach(ActivityWishSlot.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    Picker("참여 횟수", selection: $frequency) {
                        ForEach(ActivityWishFrequency.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    Toggle("입문 활동 원해요", isOn: $beginner)
                    Toggle("같은 광역 지역까지 가능", isOn: $nearby)
                    Button("희망 활동 저장") {
                        if let entry { write("save", entry, status: "희망 활동을 저장했어요.") }
                    }.disabled(entry == nil || busy)
                } footer: {
                    Text("희망 조건을 60일간 익명 집계해요. 실제 모집이 열리면 알림을 받을 수 있어요.")
                }
                Section("저장한 희망 활동") {
                    if wishes.isEmpty { Text("저장한 희망 활동이 없어요.").foregroundStyle(.secondary) }
                    ForEach(wishes) { wish in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(wish.label + " · " + wish.region)
                            Text(wish.slot.label + " · " + String(wish.budget) + "원까지").foregroundStyle(.secondary)
                            Button(wish.label + " 조건 수정") { use(wish) }.buttonStyle(.borderless)
                            Button(wish.label + " 희망 철회", role: .destructive) {
                                write("withdraw", Key(activity: wish.activity, region: wish.region, groupRoom: group),
                                      status: "희망 활동을 철회했어요.")
                            }.buttonStyle(.borderless).disabled(busy)
                        }
                    }
                }
            }
            if busy { ProgressView() }
            if let notice { Text(notice) }
            if let problem {
                Text(problem).foregroundStyle(.secondary)
                Button("다시 확인") { Task { await load() } }.disabled(busy)
            }
        }
        .navigationTitle("희망 활동")
        .task { await load() }
        .refreshable { await load() }
    }

    private func use(_ wish: Wish) {
        activity = wish.activity
        area = wish.region
        slot = wish.slot
        budget = String(wish.budget)
        frequency = wish.frequency
        beginner = wish.beginner
        nearby = wish.nearby
    }

    private func readWishes() async throws -> [Wish] {
        try await backend.action("activity_demand", "mine", Scope(groupRoom: group))
    }

    private func load() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            async let current = readWishes()
            let catalog: Catalog = try await backend.action("intent_catalog", "list", EmptyBody())
            wishes = try await current
            activities = catalog.activities
            problem = nil
        } catch {
            if !Task.isCancelled { problem = error.localizedDescription }
        }
    }

    private func write<Body: Encodable>(_ action: String, _ body: Body, status: String) {
        guard !busy else { return }
        busy = true
        notice = nil
        Task {
            defer { busy = false }
            do {
                let success: Bool = try await backend.action("activity_demand", action, body)
                guard success else { return }
                wishes = try await readWishes()
                notice = status
                problem = nil
            } catch {
                if !Task.isCancelled { problem = error.localizedDescription }
            }
        }
    }
}
