import SwiftUI

struct NativePeerProfile: View {
    private struct Profile: Decodable {
        let id: UUID
        let nickname: String
        let age: Int
        let region: String
        let bio: String
        let verified: Bool
        let minutes: Int?
        let interests: [String]
        let commonInterests: [String]
    }

    let person: UUID
    let backend: ReelBackend
    var proposalRoom: UUID? = nil
    @State private var profile: Profile?
    @State private var loaded = false
    @State private var request: UUID?
    @State private var issue: String?
    @Environment(\.scenePhase) private var phase

    var body: some View {
        List {
            if let profile {
                Section {
                    NativeProfilePicture(person: person, backend: backend)
                    Text("\(profile.age)세 · \(profile.region)")
                    if let minutes = profile.minutes { Text("대중교통 \(minutes)분 이내") }
                    Label("본인·얼굴 인증 완료", systemImage: "checkmark.seal")
                    Text(profile.bio.isEmpty ? "등록된 자기소개가 없어요." : profile.bio)
                }
                if !profile.interests.isEmpty {
                    Section("관심사") {
                        ForEach(profile.interests, id: \.self) { interest in
                            if profile.commonInterests.contains(interest) {
                                Label(interest, systemImage: "person.2")
                                    .accessibilityLabel("공통 관심사, " + interest)
                            } else { Text(interest) }
                        }
                    }
                }
                if let proposalRoom {
                    NavigationLink("2인 일정 제안 작성") {
                        NativePairActivityProposal(room: proposalRoom, peer: person, backend: backend)
                    }
                }
                NavigationLink("안전 및 신고") { NativePeerSafety(person: person, backend: backend) }
            } else if let issue {
                Text(issue)
                Button("다시 확인") { Task { await load() } }
            } else if loaded {
                Text("열 수 없는 프로필이에요.")
            } else {
                ProgressView()
            }
        }
        .navigationTitle(profile?.nickname ?? "프로필")
        .task(id: phase) {
            clear()
            if phase == .active { await load() }
        }
        .refreshable { await load() }
        .onDisappear { request = nil }
    }

    private func load() async {
        clear()
        let ticket = UUID()
        request = ticket
        do {
            let result: Profile? = try await backend.action("app_query", "profile", NativeID(id: person))
            if let result, result.id != person || !result.verified || result.age < 19 {
                throw ReelBackendError.invalidResponse
            }
            guard request == ticket, phase == .active else { return }
            profile = result
            loaded = true
        } catch {
            if request == ticket, !Task.isCancelled { issue = error.localizedDescription }
        }
    }

    private func clear() {
        request = nil
        loaded = false
        issue = nil
        profile = nil
    }
}
