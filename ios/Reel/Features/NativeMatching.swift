import SwiftUI

struct ReelFriend: Decodable, Identifiable {
    let id: UUID
    let name: String
}

struct NativeGroup: Decodable {
    let state: String
    let room: UUID?
    let introRequired: Bool?
    let profileReady: Bool?
    struct Intro: Decodable, Identifiable {
        let id: UUID
        let photo: String?
        let age: Int?
        let gender: String?
        let region: String?
        let occupation: String?
        let seen: Bool

        var summary: String {
            let fields = [age.map { "\($0)세" }, gender, region, occupation.flatMap {
                ["student": "대학생", "graduate": "대학원생", "employee": "직장인",
                 "jobseeker": "취업 준비", "freelance": "프리랜서", "other": "기타"][$0]
            }].compactMap { $0 }
            return fields.isEmpty ? "공개된 소개 항목이 없어요." : fields.joined(separator: " · ")
        }
    }
    struct Privacy: Codable { let shareBasics: Bool; let sharePhoto: Bool; let receive: Bool }
    let intro: [Intro]
    let prefs: Privacy?
    struct Member: Decodable, Identifiable {
        let id: UUID
        let name: String
        let connected: Bool?
        let receive: Bool?
        let relationshipAllowed: Bool?

        var canPropose: Bool { connected == true && receive == true && relationshipAllowed == true }
    }
    let members: [Member]
    struct Socialing: Decodable { let match: UUID? }
    let socialing: Socialing?
}

struct MatchWindows: Codable, Hashable {
    let start: String
    let end: String
}

private struct SavedTerms: Codable {
    let activities: [String]
    let openToNew: Bool
    let windows: [MatchWindows]
    let formats: [String]
    let genders: [String]
    let budget: Int
    let consent: Bool
    let relationshipIntent: Int?
}

private struct NativeApplication: Decodable {
    let id: UUID
    let state: String
    let version: Int
    let activity: String
    let district: String
    let purpose: String
    let confirmed: Bool
    let peerConfirmed: Bool
    let teamCanMatch: Bool?
    let myConditions: SavedTerms?
    var open: Bool { ["PENDING","ACCEPTED","WAITING"].contains(state) }
    var label: String {
        switch state {
        case "ACCEPTED": "조건 제출 중"
        case "WAITING": "후보를 기다리고 있어요"
        case "MATCHED": "그룹이 배정됐어요"
        case "PENDING": "파트너 응답을 기다리고 있어요"
        case "CANCELLED": "이번 신청을 종료했어요"
        case "EXPIRED": "신청이 만료됐어요"
        default: "신청 상태를 확인해 주세요"
        }
    }
}

private struct RoundReview: Decodable {
    struct Candidate: Decodable, Identifiable {
        struct Person: Decodable { let name: String; let age: Int; let region: String }
        let id: UUID
        let profiles: [Person]
        let commonActivities: [String]
        let district: String
        let budget: Int
        let windows: [MatchWindows]
    }
    struct Rematch: Decodable {
        let available: Bool
        let cost: Int
        let waitHours: Int
    }
    struct Assignment: Decodable { let match: UUID }
    let round: UUID?
    let outcome: String?
    let assignment: Assignment?
    let candidates: [Candidate]
    let selected: [UUID]
    let partnerSelected: [UUID]
    let submitted: Bool
    let partnerSubmitted: Bool
    let myRematch: Bool
    let partnerRematch: Bool
    let rematch: Rematch
}

private struct MatchStart: Encodable {
    let peer: UUID
    let activity: String
    let district: String
    let purpose: String
}

private struct MatchPreferences: Encodable {
    let id: UUID
    let version: Int
    let activities: [String]
    let openToNew: Bool
    let windows: [MatchWindows]
    let formats: [String]
    let genders: [String]
    let budget: Int
    let consent: Bool
    let relationshipIntent: Int
}

private struct CandidateChoice: Encodable { let id: UUID; let round: UUID; let choices: [UUID] }
private struct RematchChoice: Encodable { let id: UUID; let round: UUID; let agree: Bool; let cost: Int; let waitHours: Int }

@MainActor
@Observable
final class NativeMatchingModel {
    let backend: ReelBackend
    fileprivate var application: NativeApplication?
    fileprivate var round: RoundReview?
    var currentGroup: NativeGroup?
    var peers: [ReelFriend] = []
    var districts: [String] = []
    var busy = false
    var loaded = false
    var problem: String?

    init(backend: ReelBackend) { self.backend = backend }

    func refresh() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            async let application: NativeApplication? = backend.action("socialing", "status", EmptyBody())
            async let group: NativeGroup = backend.action("friend_group", "status", EmptyBody())
            async let peers: [ReelFriend] = backend.action("socialing", "peers", EmptyBody())
            async let districts: [String] = backend.action("socialing", "districts", EmptyBody())
            (self.application,currentGroup,self.peers,self.districts) = try await (application,group,peers,districts)
            if self.application != nil {
                round = try await backend.action("socialing", "round_status", EmptyBody())
            } else { round = nil }
            loaded = true
            problem = nil
        } catch { if !Task.isCancelled { problem = error.localizedDescription } }
    }

    fileprivate func write<Body: Encodable>(_ action: String, _ body: Body) async {
        guard !busy else { return }
        busy = true
        do {
            application = try await backend.action("socialing", action, body)
            busy = false
            await refresh()
        } catch { busy = false; problem = error.localizedDescription }
    }

    fileprivate func review<Body: Encodable>(_ action: String, _ body: Body) async {
        guard !busy else { return }
        busy = true
        do {
            round = try await backend.action("socialing", action, body)
            busy = false
            await refresh()
        } catch { busy = false; problem = error.localizedDescription }
    }
}

struct NativeMatchingView: View {
    @State var model: NativeMatchingModel
    let isSelected: Bool
    @Environment(\.scenePhase) private var scenePhase
    @Environment(OnboardingModel.self) private var onboarding
    @State private var peer: UUID?
    @State private var district = ""
    @State private var activity = "boardgame"
    @State private var purpose = "friend"
    @State private var selected: Set<UUID> = []
    @State private var confirmsRematch = false
    @State private var confirmsWithdraw = false

    static let activities = [("boardgame","보드게임"),("doubles","배드민턴·테니스 복식"),("bowling","볼링"),("escape","방탈출"),
        ("food","맛집 탐방"),("running","러닝"),("hiking","등산"),("exhibit","전시 관람"),("cafe","카페"),
        ("study","독서·스터디"),("career","직무 교류"),("social","가벼운 친목")]
    private var activities: [(String,String)] { Self.activities }
    private let purposes = [("friend","친목"),("hobby","취미"),("exercise","운동"),("study","공부"),("dating","연애")]

    var body: some View {
        Form {
            if !model.loaded, model.busy { ProgressView() }
            if onboarding.live?.progress?.hasCurrentLocation == false || model.application?.teamCanMatch == false {
                Section("매칭 위치") {
                    Text("팀원 두 사람 모두 현재 위치를 등록해야 새 매칭을 진행할 수 있어요.").foregroundStyle(.secondary)
                    NavigationLink("활동 지역 및 현재 위치 설정") { RegionStepView(isEditing: true) }
                }
            }
            if let unit = model.application {
                Section("현재 신청") {
                    Text(unit.label)
                    LabeledContent("활동 지역", value: unit.district)
                    LabeledContent("두 사람의 확인", value: "\(unit.confirmed ? "나 완료" : "나 대기") · \(unit.peerConfirmed ? "친구 완료" : "친구 대기")")
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("두 사람의 확인")
                        .accessibilityValue("\(unit.confirmed ? "나 완료" : "나 대기") · \(unit.peerConfirmed ? "친구 완료" : "친구 대기")")
                        .accessibilityIdentifier("native-match-confirmations")
                    if unit.open {
                        NavigationLink("신청 조건 보기") {
                            MatchTermsView(unit: unit, model: model, activities: activities)
                        }
                        Button("이번 참여 종료", role: .destructive) { confirmsWithdraw = true }
                    }
                }
                if let round = model.round { roundSection(unit: unit, round: round) }
            }
            if model.loaded && model.application?.open != true { startSection }
            if let group = model.currentGroup, let room = group.room {
                Section("내 그룹") {
                    NavigationLink("그룹 대화") { NativeGroupEntry(group: group, room: room, backend: model.backend, refreshGroup: model.refresh) }
                    NavigationLink("그룹 약속") { NativeAppointmentsView(room: room, match: group.socialing?.match, backend: model.backend) }
                    if group.introRequired == false {
                        NavigationLink("그룹 활동 프로그램") {
                            NativeGroupPrograms(room: room, region: onboarding.live?.progress?.region ?? "", backend: model.backend)
                        }
                    }
                    NavigationLink("그룹 공개 설정과 안전") {
                        NativeGroupSettings(group: group, room: room, backend: model.backend, refreshGroup: model.refresh)
                    }
                }
            }
            if let problem = model.problem { Text(problem).foregroundStyle(.secondary); Button("다시 확인") { Task { await model.refresh() } } }
        }
        .navigationTitle("소셜링")
        .refreshable { await model.refresh() }
        .task(id: isSelected && scenePhase == .active) {
            guard isSelected && scenePhase == .active else { return }
            await model.refresh()
            while !Task.isCancelled && model.application?.open == true {
                do { try await Task.sleep(for: .seconds(15)) } catch { break }
                await model.refresh()
            }
        }
        .onChange(of: model.round?.round) { _, _ in selected = Set(model.round?.selected ?? []) }
        .confirmationDialog("이번 참여를 종료할까요?", isPresented: $confirmsWithdraw) {
            Button("참여 종료", role: .destructive) {
                if let id = model.application?.id { Task { await model.write("cancel", NativeID(id: id)) } }
            }
        }
        .confirmationDialog("새 추천에 동의할까요?", isPresented: $confirmsRematch) {
            Button("크레딧 조건에 동의") { rematch() }
        }
    }

    private var startSection: some View {
        Section("친구와 신청") {
            if model.peers.isEmpty { Text("친구를 연결한 뒤 함께 신청할 수 있어요.").foregroundStyle(.secondary) }
            else {
                Picker("친구", selection: $peer) {
                    Text("친구 선택").tag(UUID?.none)
                    ForEach(model.peers) { friend in Text(friend.name).tag(Optional(friend.id)) }
                }
                .accessibilityIdentifier("native-match-peer")
                Picker("활동", selection: $activity) { ForEach(activities, id: \.0) { Text($0.1).tag($0.0) } }
                Picker("만날 지역", selection: $district) {
                    Text("지역 선택").tag("")
                    ForEach(model.districts, id: \.self) { Text($0).tag($0) }
                }
                .accessibilityIdentifier("native-match-district")
                Picker("목적", selection: $purpose) { ForEach(purposes, id: \.0) { Text($0.1).tag($0.0) } }
                Button("신청 시작") {
                    guard let peer else { return }
                    Task { await model.write("start_team", MatchStart(peer: peer, activity: activity, district: district, purpose: purpose)) }
                }.disabled(model.busy || peer == nil || district.isEmpty || onboarding.live?.progress?.hasCurrentLocation == false)
            }
        }
    }

    @ViewBuilder private func roundSection(unit: NativeApplication, round: RoundReview) -> some View {
        if !round.candidates.isEmpty, round.round != nil, round.outcome == nil {
            Section("후보 팀") {
                ForEach(round.candidates) { candidate in
                    let isSelected = selected.contains(candidate.id)
                    Button {
                        if isSelected { selected.remove(candidate.id) }
                        else if selected.count < 3 { selected.insert(candidate.id) }
                    } label: {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(candidate.profiles.map(\.name).joined(separator: " · "))
                                Text(candidate.commonActivities.joined(separator: ", ") + " · " + candidate.district)
                                    .font(.caption).foregroundStyle(.secondary)
                                if round.partnerSelected.contains(candidate.id) { Text("친구도 선택했어요").font(.caption) }
                            }
                            Spacer(minLength: 0)
                            Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                .font(.title3)
                                .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                                .accessibilityHidden(true)
                        }
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!isSelected && selected.count >= 3)
                    .accessibilityValue(isSelected ? "선택됨" : "선택 안 됨")
                    .accessibilityIdentifier("native-matching-candidate-" + candidate.id.uuidString.lowercased())
                }
                Button(selected.isEmpty ? "이번 후보 모두 거절" : "내 선택 제출") {
                    guard let id = round.round else { return }
                    Task { await model.review("round_choices", CandidateChoice(id: unit.id, round: id, choices: selected.sorted { $0.uuidString < $1.uuidString })) }
                }.disabled(model.busy || unit.teamCanMatch == false)
            }
        }
        if round.rematch.available, round.outcome == "REVIEW_REQUIRED" {
            Section("새 추천") {
                Text("두 사람이 동의하면 각자 \(round.rematch.cost)C를 사용하고 \(round.rematch.waitHours)시간 뒤 다시 참여해요.")
                Button(round.myRematch ? "내 동의 철회" : "새 추천에 동의") {
                    if round.myRematch { rematch() } else { confirmsRematch = true }
                }.disabled(model.busy)
            }
        }
    }

    private func rematch() {
        guard let application = model.application, let round = model.round, let id = round.round, round.rematch.available else { return }
        Task { await model.review("round_rematch", RematchChoice(id: application.id, round: id, agree: !round.myRematch,
            cost: round.rematch.cost, waitHours: round.rematch.waitHours)) }
    }
}

private struct MatchTermsView: View {
    let unit: NativeApplication
    let model: NativeMatchingModel
    let activities: [(String,String)]
    @Environment(\.dismiss) private var dismiss
    @State private var draftWindows: [DateInterval] = []
    @State private var start = Date()
    @State private var end = Date()
    @State private var serverNow: Date?
    @State private var clockProblem: String?
    @State private var picks: Set<String> = []
    @State private var genders: Set<String> = []
    @State private var budget = 20_000
    @State private var relationship = 1
    @State private var consent = false
    @State private var openToNew = false

    var body: some View {
        Form {
            Section("희망 활동") {
                ForEach(activities, id: \.0) { item in
                    Toggle(item.1, isOn: toggle(item.0, in: $picks))
                }
                Toggle("새로운 활동도 좋아요", isOn: $openToNew)
            }
            Section("가능한 시간") {
                ForEach(draftWindows, id: \.start) { Text($0.start.formatted(date: .abbreviated, time: .shortened) + " – " + $0.end.formatted(date: .omitted, time: .shortened)) }
                    .onDelete { draftWindows.remove(atOffsets: $0) }
                if let serverNow {
                    DatePicker("시작", selection: $start, in: earliestStart(serverNow)...serverNow.addingTimeInterval(30 * 86_400))
                    DatePicker("끝", selection: $end, in: start.addingTimeInterval(3_600)...start.addingTimeInterval(8 * 3_600))
                    Button("시간 추가") {
                        let window = DateInterval(start: start, end: end)
                        if !draftWindows.contains(where: { $0.start == start }) { draftWindows.append(window) }
                    }.disabled(!validWindow(start: start, end: end, now: serverNow) || draftWindows.count >= 5)
                    if validWindows != draftWindows {
                        Text("기간이 지난 시간을 지우고 새 시간을 추가해 주세요.").foregroundStyle(.secondary)
                    }
                    Text("12시간 뒤부터 30일 안에서 1~8시간을 골라 주세요.").foregroundStyle(.secondary)
                } else if let clockProblem {
                    Text(clockProblem).foregroundStyle(.secondary)
                    Button("시간 다시 확인") { Task { await loadClock() } }
                } else { ProgressView() }
            }
            Section("함께할 팀의 조건") {
                ForEach(["여성","남성","기타"], id: \.self) { Toggle($0, isOn: toggle($0, in: $genders)) }
                Stepper("1인 최대 \(budget)원", value: $budget, in: 0...200_000, step: 5000)
                Stepper("친목에서 연애까지 · \(relationship)/5", value: $relationship, in: 1...5)
                Toggle("팀 신청에 동의해요", isOn: $consent)
            }
            Button("내 조건 제출") {
                let format = ISO8601DateFormatter()
                let windows = validWindows.map { MatchWindows(start: format.string(from: $0.start), end: format.string(from: $0.end)) }
                let request = MatchPreferences(id: unit.id, version: model.application?.version ?? unit.version,
                    activities: picks.sorted(), openToNew: openToNew, windows: windows, formats: ["2+2"],
                    genders: genders.sorted(), budget: budget, consent: consent, relationshipIntent: relationship)
                Task { await model.write("confirm", request); if model.problem == nil { dismiss() } }
            }.disabled(model.busy || picks.isEmpty || validWindows.isEmpty || validWindows != draftWindows ||
                       genders.isEmpty || !consent || unit.teamCanMatch == false)
            if let problem = model.problem { Text(problem).foregroundStyle(.secondary) }
        }
        .navigationTitle("매칭 조건")
        .onChange(of: start) { _, next in
            if end.timeIntervalSince(next) < 3_600 || end.timeIntervalSince(next) > 8 * 3_600 {
                end = next.addingTimeInterval(2 * 3_600)
            }
        }
        .task {
            if let saved = unit.myConditions {
                draftWindows = saved.windows.compactMap {
                    guard let start = activityDate($0.start), let end = activityDate($0.end), start < end else { return nil }
                    return DateInterval(start: start,end: end)
                }
                picks = Set(saved.activities); genders = Set(saved.genders); budget = saved.budget
                consent = saved.consent; relationship = saved.relationshipIntent ?? 1; openToNew = saved.openToNew
            } else { picks = [unit.activity] }
            await loadClock()
        }
    }

    private var validWindows: [DateInterval] {
        guard let serverNow else { return [] }
        return draftWindows.filter { validWindow(start: $0.start, end: $0.end, now: serverNow) }
    }

    private func earliestStart(_ now: Date) -> Date { now.addingTimeInterval(12 * 3_600) }

    private func validWindow(start: Date, end: Date, now: Date) -> Bool {
        start >= earliestStart(now) && start <= now.addingTimeInterval(30 * 86_400) &&
            (3_600...28_800).contains(end.timeIntervalSince(start))
    }

    private func loadClock() async {
        guard serverNow == nil else { return }
        do {
            let now = try await NativeServerClock.read(model.backend)
            try Task.checkCancellation()
            start = now.addingTimeInterval(2 * 86_400)
            end = start.addingTimeInterval(3 * 3_600)
            serverNow = now
            clockProblem = nil
        } catch { if !Task.isCancelled { clockProblem = error.localizedDescription } }
    }

    private func toggle(_ value: String, in values: Binding<Set<String>>) -> Binding<Bool> {
        Binding(get: { values.wrappedValue.contains(value) }, set: { enabled in
            if enabled { values.wrappedValue.insert(value) } else { values.wrappedValue.remove(value) }
        })
    }
}
