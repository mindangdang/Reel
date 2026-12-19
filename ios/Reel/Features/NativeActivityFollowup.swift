import SwiftUI

private enum RepeatMode: String, Codable, CaseIterable {
    case independent = "INDEPENDENT", preferred = "PREFERRED", required = "REQUIRED"

    var label: String {
        switch self {
        case .independent: "독립 참여"
        case .preferred: "같이 참여 선호"
        case .required: "함께할 때만 참여"
        }
    }
}

private enum FollowupStyle: String, Codable, CaseIterable {
    case activity = "ACTIVITY", casual = "CASUAL", continueTogether = "CONTINUE"

    var label: String {
        switch self {
        case .activity: "활동 중심"
        case .casual: "가벼운 교류"
        case .continueTogether: "꾸준히 교류"
        }
    }
}

private struct ProgramAfterSession: Decodable {
    struct Person: Decodable, Identifiable {
        let id: UUID
        let nickname: String
        let selected: Bool
        let mutual: Bool
    }

    struct Preference: Decodable {
        let activity: String
        let available_from: String
        let available_to: String
        let budget: Int
        let style: FollowupStyle
        let mode: RepeatMode
        let partner: UUID?
    }

    struct Feedback: Decodable {
        let activity: Int
        let group_score: Int
        let would_return_alone: Bool
    }

    let people: [Person]
    let preference: Preference?
    let feedback: Feedback?
}

struct NativeActivityFollowup: View {
    private struct Catalog: Decodable {
        struct Activity: Decodable, Identifiable { let id: String; let label: String }
        let activities: [Activity]
    }

    private struct Choice: Encodable { let id: UUID; let peer: UUID; let enabled: Bool }
    private struct ChoiceResult: Decodable { let mutual: Bool }
    private struct Preference: Encodable {
        let id: UUID
        let activity: String
        let from: String
        let to: String
        let budget: Int
        let style: FollowupStyle
        let mode: RepeatMode
        let peer: UUID?
    }
    private struct Feedback: Encodable {
        let id: UUID
        let activityScore: Int
        let groupScore: Int
        let wouldReturnAlone: Bool
    }

    let session: UUID
    let backend: ReelBackend
    @State private var state: ProgramAfterSession?
    @State private var activities: [Catalog.Activity] = []
    @State private var problem: String?
    @State private var notice: String?
    @State private var busy = false
    @State private var activity = ""
    @State private var start = Date().addingTimeInterval(86_400)
    @State private var end = Date().addingTimeInterval(90_000)
    @State private var budget = ""
    @State private var style = FollowupStyle.activity
    @State private var mode = RepeatMode.independent
    @State private var peer: UUID?
    @State private var activityScore = 0
    @State private var groupScore = 0
    @State private var returnAlone: Bool?

    private var eligible: [ProgramAfterSession.Person] { state?.people.filter(\.selected) ?? [] }
    private var preference: Preference? {
        guard activities.contains(where: { $0.id == activity }), start < end,
              let amount = Int(budget), (0...2_000_000).contains(amount),
              mode == .independent || eligible.contains(where: { $0.id == peer }) else { return nil }
        let iso = ISO8601DateFormatter()
        return Preference(id: session, activity: activity, from: iso.string(from: start), to: iso.string(from: end),
                          budget: amount, style: style, mode: mode, peer: mode == .independent ? nil : peer)
    }

    var body: some View {
        Form {
            if let state {
                Section("다시 함께하고 싶은 사람") {
                    Text("서로 선택한 경우에만 상대에게 의사가 보여요.").foregroundStyle(.secondary)
                    if state.people.isEmpty { Text("지금 선택할 수 있는 공동 참석자가 없어요.").foregroundStyle(.secondary) }
                    ForEach(state.people) { person in
                        Button(person.nickname + (person.selected ? " 선택 취소" : " 선택")) { choose(person) }
                        if person.mutual { Text(person.nickname + " 님과 서로 선택했어요.") }
                    }
                }
                Section("다음에 할 활동과 조건") {
                    Picker("다음 활동", selection: $activity) {
                        Text("활동 선택").tag("")
                        ForEach(activities) { Text($0.label).tag($0.id) }
                    }
                    DatePicker("참여 가능 시작", selection: $start)
                    DatePicker("참여 가능 종료", selection: $end)
                    TextField("최대 참가비 (원)", text: $budget).keyboardType(.numberPad)
                    Picker("교류 방식", selection: $style) {
                        ForEach(FollowupStyle.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    Picker("공동 참여 조건", selection: $mode) {
                        ForEach(RepeatMode.allCases, id: \.self) { Text($0.label).tag($0) }
                    }
                    if mode != .independent {
                        Picker("함께할 사람", selection: $peer) {
                            Text("선택 안 함").tag(UUID?.none)
                            ForEach(eligible) { Text($0.nickname).tag(Optional($0.id)) }
                        }
                    }
                    Button("다음 활동 선호 저장") {
                        if let preference { write("preference", preference, preferenceChanged: true, notice: "다음 활동 선호를 저장했어요.") }
                    }.disabled(preference == nil)
                    Button("선호 응답 건너뛰기") {
                        write("skip_preference", NativeID(id: session), preferenceChanged: true, notice: "선호 응답 없이 계속할 수 있어요.")
                    }
                }
                Section("오늘 활동은 어땠나요?") {
                    score("활동 만족도", value: $activityScore)
                    score("함께한 사람과 집단 만족도", value: $groupScore)
                    Picker("혼자서도 다시 참여할 의향", selection: $returnAlone) {
                        Text("선택해 주세요").tag(Bool?.none)
                        Text("다시 참여하고 싶어요").tag(Optional(true))
                        Text("지금은 없어요").tag(Optional(false))
                    }
                    Button("만족도 저장") {
                        if let returnAlone {
                            write("feedback", Feedback(id: session, activityScore: activityScore, groupScore: groupScore,
                                                       wouldReturnAlone: returnAlone), notice: "만족도를 저장했어요.")
                        }
                    }.disabled(activityScore == 0 || groupScore == 0 || returnAlone == nil)
                }
            } else if problem == nil {
                ProgressView()
            }
            if let notice { Text(notice).foregroundStyle(.secondary) }
            if let problem { Text(problem); Button("다시 확인") { Task { await load() } } }
        }
        .navigationTitle("활동 마무리")
        .disabled(busy)
        .task { await load() }
    }

    private func score(_ title: String, value: Binding<Int>) -> some View {
        Picker(title, selection: value) {
            Text("선택해 주세요").tag(0)
            ForEach(1...5, id: \.self) { Text("\($0)점").tag($0) }
        }
    }

    private func load() async {
        guard !busy, let lease = backend.identity else { return }
        busy = true
        defer { busy = false }
        do {
            async let details: ProgramAfterSession = backend.action("experience_query", "after", NativeID(id: session))
            async let catalog: Catalog = backend.action("intent_catalog", "list", EmptyBody())
            let (loaded, available) = try await (details, catalog)
            try backend.verify(lease)
            try Task.checkCancellation()
            activities = available.activities
            state = loaded
            applyPreference(loaded.preference)
            applyFeedback(loaded.feedback)
            problem = nil
        } catch where backend.identity == lease && !Task.isCancelled {
            problem = error.localizedDescription
        } catch {}
    }

    private func applyPreference(_ saved: ProgramAfterSession.Preference?) {
        activity = saved?.activity ?? ""
        budget = saved.map { String($0.budget) } ?? ""
        style = saved?.style ?? .activity
        mode = saved?.mode ?? .independent
        peer = saved?.partner
        if let saved {
            start = decodeDate(saved.available_from) ?? start
            end = decodeDate(saved.available_to) ?? end
        }
    }

    private func applyFeedback(_ saved: ProgramAfterSession.Feedback?) {
        activityScore = saved?.activity ?? 0
        groupScore = saved?.group_score ?? 0
        returnAlone = saved?.would_return_alone
    }

    private func decodeDate(_ value: String) -> Date? {
        let precise = ISO8601DateFormatter()
        precise.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return precise.date(from: value) ?? ISO8601DateFormatter().date(from: value)
    }

    private func choose(_ person: ProgramAfterSession.Person) {
        submit {
            let _: ChoiceResult = try await backend.action("experience_command", "after_choice",
                Choice(id: session, peer: person.id, enabled: !person.selected))
            return try await backend.action("experience_query", "after", NativeID(id: session))
        } onSuccess: { loaded in
            state = loaded
            if !eligible.contains(where: { $0.id == peer }) { peer = nil }
        }
    }

    private func write<Body: Encodable>(_ action: String, _ body: Body, preferenceChanged: Bool = false, notice: String) {
        submit {
            try await backend.action("experience_command", action, body)
        } onSuccess: { loaded in
            state = loaded
            if preferenceChanged { applyPreference(loaded.preference) }
            else { applyFeedback(loaded.feedback) }
            self.notice = notice
        }
    }

    private func submit(_ operation: @escaping () async throws -> ProgramAfterSession,
                        onSuccess: @escaping (ProgramAfterSession) -> Void) {
        guard !busy, let lease = backend.identity else { return }
        busy = true
        problem = nil
        notice = nil
        Task {
            defer { busy = false }
            do {
                let updated = try await operation()
                try backend.verify(lease)
                onSuccess(updated)
            } catch where backend.identity == lease && !Task.isCancelled {
                problem = error.localizedDescription
            } catch {}
        }
    }
}
