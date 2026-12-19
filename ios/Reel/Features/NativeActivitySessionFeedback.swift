import SwiftUI

struct NativeActivitySessionReview: View {
    private enum Criterion: String, CaseIterable {
        case fun = "활동 자체의 재미"
        case welcome = "새 참가자에 대한 배려"
        case exchange = "자연스러운 교류"
        case host = "운영자의 진행"
        case repeatActivity = "다시 참여할 의향"

        var score: WritableKeyPath<Review, Int> {
            switch self {
            case .fun: \.fun
            case .welcome: \.welcome
            case .exchange: \.exchange
            case .host: \.host
            case .repeatActivity: \.repeatActivity
            }
        }
    }

    private struct Review: Codable {
        var fun = 0
        var welcome = 0
        var exchange = 0
        var host = 0
        var repeatActivity = 0
        var review = ""
        var publish = false

        enum CodingKeys: String, CodingKey {
            case fun, welcome, exchange, host, review, publish
            case repeatActivity = "repeat"
        }
    }

    private struct Status: Decodable { let ended: Bool; let review: Review? }
    private struct Session: Encodable { let session: UUID }
    private struct Save: Encodable {
        let session: UUID
        let review: Review

        func encode(to encoder: Encoder) throws {
            try review.encode(to: encoder)
            var container = encoder.container(keyedBy: Key.self)
            try container.encode(session, forKey: .session)
        }

        private enum Key: String, CodingKey { case session }
    }

    let session: UUID
    let backend: ReelBackend
    @State private var review = Review()
    @State private var ready = false
    @State private var saved = false
    @State private var busy = false
    @State private var confirmingDelete = false
    @State private var issue: String?
    @State private var receipt: String?

    private var text: String { review.review.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        Form {
            if ready {
                Section("활동 평가") {
                    ForEach(Criterion.allCases, id: \.self) { criterion in
                        Picker(criterion.rawValue, selection: Binding(
                            get: { review[keyPath: criterion.score] },
                            set: { review[keyPath: criterion.score] = $0 }
                        )) {
                            Text("선택").tag(0)
                            ForEach(1...5, id: \.self) { score in Text("\(score)점").tag(score) }
                        }
                    }
                }
                Section("후기") {
                    TextField("후기 (선택, 최대 500자)", text: $review.review, axis: .vertical)
                    if !text.isEmpty {
                        Toggle("공개 후기로 공유", isOn: $review.publish)
                    }
                    Button("활동 평가 저장") { Task { await save() } }
                        .disabled(Criterion.allCases.contains { review[keyPath: $0.score] == 0 }
                            || text.unicodeScalars.count > 500)
                    if saved {
                        Button("내 평가 삭제", role: .destructive) { confirmingDelete = true }
                    }
                }
            }
            if busy { ProgressView() }
            if let receipt { Text(receipt).accessibilityAddTraits(.updatesFrequently) }
            if let issue {
                Text(issue).foregroundStyle(.secondary)
                if !ready { Button("다시 확인") { Task { await load() } } }
            }
        }
        .disabled(busy)
        .navigationTitle("내 활동 평가")
        .task { await load() }
        .confirmationDialog("내 활동 평가를 삭제할까요?", isPresented: $confirmingDelete) {
            Button("삭제", role: .destructive) { Task { await remove() } }
        }
    }

    private func load() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            let status: Status = try await backend.action("experience_connections", "status", Session(session: session))
            guard !Task.isCancelled else { return }
            ready = status.ended
            review = status.review ?? Review()
            saved = status.review != nil
            issue = status.ended ? nil : "회차가 끝난 뒤에 평가할 수 있어요."
        } catch {
            if !Task.isCancelled { issue = error.localizedDescription }
        }
    }

    private func save() async {
        var draft = review
        draft.review = text
        draft.publish = !text.isEmpty && draft.publish
        if await update("review", body: Save(session: session, review: draft)) {
            review = draft
            saved = true
            receipt = "평가를 저장했어요."
        }
    }

    private func remove() async {
        if await update("delete_review", body: Session(session: session)) {
            review = Review()
            saved = false
            receipt = "평가를 삭제했어요."
        }
    }

    private func update<Body: Encodable>(_ action: String, body: Body) async -> Bool {
        guard !busy else { return false }
        busy = true
        issue = nil
        receipt = nil
        defer { busy = false }
        do {
            let accepted: Bool = try await backend.action("experience_connections", action, body)
            guard !Task.isCancelled else { return false }
            if !accepted { issue = "평가를 변경하지 못했어요. 다시 시도해 주세요." }
            return accepted
        } catch {
            if !Task.isCancelled { issue = error.localizedDescription }
            return false
        }
    }
}

struct NativeActivitySessionSafety: View {
    private enum Category: String, CaseIterable, Encodable {
        case contact = "CONTACT"
        case sexual = "SEXUAL"
        case harassment = "HARASSMENT"
        case disruption = "DISRUPTION"
        case sales = "SALES"
        case privacy = "PRIVACY"
        case noShow = "NO_SHOW"
        case operatorIssue = "OPERATOR"
        case other = "OTHER"

        var title: String {
            switch self {
            case .contact: "원치 않는 접근"
            case .sexual: "성적 불쾌감"
            case .harassment: "괴롭힘"
            case .disruption: "활동 방해"
            case .sales: "영업·포교"
            case .privacy: "개인정보 침해"
            case .noShow: "무단 불참"
            case .operatorIssue: "운영 문제"
            case .other: "기타"
            }
        }
    }

    private enum Target: Hashable { case host, attendee(UUID) }
    private struct Attendee: Decodable, Identifiable { let id: UUID; let nickname: String }
    private struct Session: Encodable { let session: UUID }
    private struct Report: Encodable {
        let session: UUID
        let peer: UUID?
        let category: Category
        let text: String
        let block: Bool
    }

    let session: UUID
    let backend: ReelBackend
    @State private var attendees: [Attendee]?
    @State private var target: Target?
    @State private var category: Category?
    @State private var reason = ""
    @State private var block = false
    @State private var busy = false
    @State private var sent = false
    @State private var confirming = false
    @State private var issue: String?

    private var peer: UUID? {
        if case .attendee(let id) = target { return id }
        return nil
    }

    private var text: String { reason.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        Form {
            if sent {
                Label("신고가 접수됐어요.", systemImage: "checkmark.circle").accessibilityAddTraits(.updatesFrequently)
            } else if let attendees {
                Picker("신고 대상", selection: $target) {
                    Text("선택").tag(nil as Target?)
                    Text("활동 운영자").tag(Target.host as Target?)
                    ForEach(attendees) { attendee in Text(attendee.nickname).tag(Target.attendee(attendee.id) as Target?) }
                }.onChange(of: target) { block = false }
                Picker("신고 유형", selection: $category) {
                    Text("선택").tag(nil as Category?)
                    ForEach(Category.allCases, id: \.self) { item in Text(item.title).tag(item as Category?) }
                }
                TextField("신고 사유 (최대 400자)", text: $reason, axis: .vertical)
                if peer != nil { Toggle("신고와 함께 상대 차단", isOn: $block) }
                Button("신고 접수", role: .destructive) { confirming = true }
                    .disabled(target == nil || category == nil || !(1...400).contains(text.unicodeScalars.count))
            }
            if busy { ProgressView() }
            if let issue {
                Text(issue).foregroundStyle(.secondary)
                if attendees == nil { Button("다시 확인") { Task { await load() } } }
            }
        }
        .disabled(busy)
        .navigationTitle("활동 중 행동 신고")
        .task { await load() }
        .confirmationDialog("이 회차의 행동을 신고할까요?", isPresented: $confirming) {
            Button("신고하기", role: .destructive) { Task { await send() } }
        }
    }

    private func load() async {
        guard !busy, !sent else { return }
        busy = true
        defer { busy = false }
        do {
            let rows: [Attendee] = try await backend.action("experience_connections", "report_targets", Session(session: session))
            guard !Task.isCancelled else { return }
            attendees = rows
            issue = nil
        } catch {
            if !Task.isCancelled { issue = error.localizedDescription }
        }
    }

    private func send() async {
        guard !busy, !sent, target != nil, let category, let lease = backend.identity else { return }
        busy = true
        defer { busy = false }
        do {
            let accepted: Bool = try await backend.action("experience_connections", "report_session",
                Report(session: session, peer: peer, category: category, text: text, block: peer != nil && block))
            guard backend.identity == lease, !Task.isCancelled else { return }
            if accepted {
                await backend.images.invalidate(lease.account)
                sent = true
                reason = ""
                issue = nil
            } else {
                issue = "신고를 접수하지 못했어요. 다시 시도해 주세요."
            }
        } catch {
            if !Task.isCancelled { issue = error.localizedDescription }
        }
    }
}
