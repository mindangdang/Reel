import SwiftUI

struct NativeConversationPrompts: View {
    private struct Prompt: Decodable {
        enum Kind: String, Decodable { case icebreaker = "ICEBREAKER", experience = "EXPERIENCE", followup = "FOLLOWUP", activity = "ACTIVITY", planning = "PLANNING" }
        enum Theme: String, Decodable { case exercise, boxing, cafe, study, food, general }
        let id: UUID
        let kind: Kind
        let theme: Theme
        let variant: Int

        var question: String? {
            let questions: [String] = switch (kind, theme) {
            case (.icebreaker, .exercise):
                ["요즘 가장 재미있게 하고 있는 운동은 무엇인가요?", "가볍게 함께 해보고 싶은 운동이 있나요?", "운동을 하기 좋은 시간은 언제인가요?"]
            case (.icebreaker, .boxing):
                ["복싱을 배워 본 적이 있나요? 해보고 싶은 이유도 궁금해요.", "복싱에서 어떤 동작을 배워보고 싶나요?", "함께라면 어떤 운동을 시작해 보고 싶나요?"]
            case (.icebreaker, .cafe):
                ["함께 이야기하기 좋은 카페의 분위기는 어떤가요?", "카페에서 자주 고르는 메뉴가 있나요?", "집중이 잘 되는 카페나 공부 방법이 있나요?"]
            case (.icebreaker, .study):
                ["집중이 잘 되는 공부 방법이 있나요?", "요즘 새로 배우고 싶은 것이 있나요?", "같이 공부할 때 어떤 분위기를 좋아하나요?"]
            case (.icebreaker, .food):
                ["최근 먹은 음식 중 가장 맛있었던 건 무엇인가요?", "함께 맛보고 싶은 메뉴가 있나요?", "평소 자주 찾아가는 음식점은 어떤 곳인가요?"]
            case (.icebreaker, .general):
                ["이번 주에 가볍게 함께 해보고 싶은 일이 있나요?", "요즘 즐겨하는 소소한 취미가 있나요?", "쉬는 날에는 무엇을 하며 시간을 보내나요?"]
            case (.experience, _):
                ["최근에 해보고 또 해보고 싶었던 일이 있나요?", "요즘 가장 즐거웠던 가벼운 외출은 무엇이었나요?", "동네에서 재미있게 보내는 방법을 하나 추천해 주세요."]
            case (.followup, _):
                ["다른 사람의 이야기 중 어떤 점이 더 궁금한가요?", "함께 해보고 싶은 취미가 있다면 어떤 점이 기대되나요?", "그룹원에게 추천하고 싶은 초보자용 팁이 있나요?"]
            case (.activity, _):
                ["가까운 곳에서 1시간쯤 같이 해볼 활동이 있을까요?", "처음 가볍게 시도한다면 어떤 활동이 좋을까요?", "함께 해보고 싶은 무료 활동이 있나요?"]
            case (.planning, _):
                ["마음에 드는 활동의 가능한 날짜와 장소를 이야기해 볼까요?", "어느 시간대에 부담 없이 만날 수 있나요?", "만나는 장소를 고를 때 무엇을 먼저 고려하나요?"]
            }
            return questions.indices.contains(variant) ? questions[variant] : nil
        }
    }

    private struct Response: Decodable { let prompt: Prompt? }
    private struct Request: Encodable { let room: UUID; let prompt: UUID? }
    private enum Action: String { case status, rotate, dismiss }

    let model: ConversationModel
    let focus: () -> Void
    @State private var prompt: Prompt?
    @State private var loaded = false
    @State private var ticket: UUID?
    @State private var error: String?
    @Environment(\.scenePhase) private var phase

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let prompt, let question = prompt.question {
                Button(question) {
                    model.reply = nil
                    model.promptID = prompt.id
                    focus()
                }.buttonStyle(.borderless)
                Menu("질문 옵션") {
                    if prompt.variant < 2 {
                        Button("다른 질문 보기") { Task { await load(.rotate, id: prompt.id) } }
                    }
                    Button("건너뛰기") { Task { await load(.dismiss, id: prompt.id) } }
                }.disabled(ticket != nil)
            } else if loaded && model.messages.allSatisfy({ $0.text == nil && $0.moment == nil }) && model.draft.isEmpty {
                Button("주말 일정 묻기") { starter("이번 주말에 시간 괜찮은 분 있나요?") }
                Button("가볍게 인사하기") { starter("안녕하세요! 요즘 즐겨 하는 취미가 있으세요?") }
            }
            if !loaded && error == nil { ProgressView().accessibilityLabel("추천 질문 불러오는 중") }
            if let error {
                Text(error).font(.caption)
                Button("추천 질문 다시 확인") { Task { await load(.status) } }
                    .disabled(ticket != nil)
            }
        }
        .task(id: phase) {
            if phase == .active { await load(.status) }
            else { ticket = nil; prompt = nil; loaded = false; error = nil }
        }
        .onChange(of: model.messages.last?.id) { _, _ in Task { await load(.status) } }
        .onDisappear { ticket = nil }
    }

    private func starter(_ text: String) {
        guard model.draft.isEmpty else { return }
        model.draft = text
        focus()
    }

    private func load(_ action: Action, id: UUID? = nil) async {
        guard model.ready, phase == .active, ticket == nil else { return }
        let request = UUID()
        ticket = request
        defer { if ticket == request { ticket = nil } }
        do {
            let result: Response = try await model.backend.action("friend_group_conversation", action.rawValue,
                Request(room: model.conversation.id, prompt: id))
            guard ticket == request, model.ready, phase == .active else { return }
            if model.promptID != result.prompt?.id { model.promptID = nil }
            prompt = result.prompt
            loaded = true
            error = nil
        } catch {
            guard ticket == request, model.ready, !Task.isCancelled else { return }
            self.error = error.localizedDescription
        }
    }
}
