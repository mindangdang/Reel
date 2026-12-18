import SwiftUI

struct NativeVenueBenefits: View {
    private struct Room: Encodable { let room: UUID }
    private struct Claim: Encodable { let room: UUID; let id: UUID; let proposal: UUID }
    private struct Code: Decodable { let code: String; let used: Bool }
    private struct Benefit: Decodable {
        let id: UUID
        let title: String
        let terms: String
        let provider: String
        let venue: String
        let normalPrice: Int
        let finalPrice: Int
        let startsAt: String
        let endsAt: String
        let expiresAt: String
        let minimum: Int
        let maximum: Int
        let fixture: Bool
        let proposal: UUID?
        let claimed: Bool?
        let used: Bool?
    }

    let room: UUID
    let backend: ReelBackend
    @State private var benefits: [Benefit]?
    @State private var codes: [UUID: Code] = [:]
    @State private var issue: String?
    @State private var request: UUID?
    @Environment(\.scenePhase) private var phase

    var body: some View {
        List {
            if let benefits {
                ForEach(benefits, id: \.id) { benefit in
                    Section(benefit.title) { details(benefit) }
                }
                if benefits.isEmpty { Text("이 약속에 적용되는 장소 혜택이 없어요.") }
            }
            if request != nil { ProgressView() }
            if let issue {
                Text(issue)
                Button("다시 확인") { Task { await load() } }.disabled(request != nil)
            }
        }
        .navigationTitle("장소 혜택")
        .task(id: phase) { if phase == .active { await load() } else { clear() } }
        .refreshable { await load() }
        .onDisappear { clear() }
    }

    @ViewBuilder private func details(_ benefit: Benefit) -> some View {
        Text(benefit.provider + " · " + benefit.venue)
        if benefit.fixture { Text("체험용 예시 혜택").font(.caption) }
        Text("정상가 \(benefit.normalPrice.formatted())원 · 혜택 적용가 \(benefit.finalPrice.formatted())원")
        Text(benefit.terms)
        Text("\(benefit.minimum)~\(benefit.maximum)명 · \(displayDate(benefit.startsAt)) ~ \(displayDate(benefit.endsAt))")
            .font(.caption)
        Text("사용 기한 \(displayDate(benefit.expiresAt))").font(.caption)
        if benefit.used == true || codes[benefit.id]?.used == true {
            Text("이미 사용한 혜택이에요.")
        } else if let code = codes[benefit.id] {
            Text(code.code).font(.body.monospaced()).textSelection(.enabled)
            Text("방문 확인 후 매장 담당자에게 그룹 코드를 보여 주세요.").font(.caption)
        } else if let proposal = benefit.proposal {
            Button(benefit.claimed == true ? "그룹 코드 보기" : "그룹 코드 발급") {
                Task { await claim(benefit.id, proposal: proposal) }
            }.disabled(request != nil)
        } else {
            Text("해당 장소와 시간으로 약속을 확정하면 그룹 코드를 발급받을 수 있어요.").font(.caption)
        }
    }

    private func load() async {
        guard request == nil, phase == .active else { return }
        clear()
        let ticket = UUID()
        request = ticket
        defer { if request == ticket { request = nil } }
        do {
            let result: [Benefit] = try await backend.action("socialing_benefits", "list", Room(room: room))
            guard request == ticket, phase == .active else { return }
            benefits = result
        } catch {
            if request == ticket, !Task.isCancelled { issue = error.localizedDescription }
        }
    }

    private func claim(_ id: UUID, proposal: UUID) async {
        guard request == nil, phase == .active else { return }
        let ticket = UUID()
        request = ticket
        defer { if request == ticket { request = nil } }
        do {
            let result: Code = try await backend.action("socialing_benefits", "claim", Claim(room: room, id: id, proposal: proposal))
            guard request == ticket, phase == .active else { return }
            codes[id] = result
            issue = nil
        } catch {
            if request == ticket, !Task.isCancelled {
                clear()
                issue = error.localizedDescription
            }
        }
    }

    private func clear() {
        request = nil
        issue = nil
        benefits = nil
        codes.removeAll()
    }
}
