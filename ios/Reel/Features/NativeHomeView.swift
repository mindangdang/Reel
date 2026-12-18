import SwiftUI

struct NativeHomeView: View {
    let service: LiveOnboardingService
    @Environment(OnboardingModel.self) private var onboarding
    @Environment(AppStore.self) private var store
    @State private var error: String?
    @State private var working = false
    @State private var deleting = false

    var body: some View {
        TabView {
            if let backend = service.backend {
                NavigationStack { NativeMatchingView(model: NativeMatchingModel(backend: backend)) }
                    .tabItem { Label("소셜링", systemImage: "person.2.wave.2") }
                NavigationStack { NativeConversationList(backend: backend) }
                    .tabItem { Label("대화", systemImage: "bubble.left.and.bubble.right") }
            }
            NavigationStack { NativeFriendsView(service: service) }
                .tabItem { Label("친구", systemImage: "person.2") }
            NavigationStack {
                List {
                    if let profile = service.progress?.profile {
                        LabeledContent("닉네임", value: profile.nickname)
                        Text(profile.bio)
                    }
                    Button("로그아웃") { endSession(delete: false) }.disabled(working)
                    Button("계정 삭제 요청", role: .destructive) { deleting = true }.disabled(working)
                }
                .navigationTitle("내 프로필")
                .confirmationDialog("계정 삭제를 요청할까요?", isPresented: $deleting, titleVisibility: .visible) {
                    Button("계정 삭제 요청", role: .destructive) { endSession(delete: true) }
                }
            }.tabItem { Label("프로필", systemImage: "person.crop.circle") }
        }
        .alert(error ?? "", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button("확인") {}
        }
    }

    private func endSession(delete: Bool) {
        guard !working else { return }
        working = true
        Task {
            defer { working = false }
            do {
                if delete { try await service.requestDeletion() }
                else { try await service.signOut() }
            } catch { store.problem = error.localizedDescription }
            if service.backend?.identity == nil {
                onboarding.begin(with: .apple)
                store.me = User(id: "me", name: "", age: 0, gender: .other, colorIndex: 0)
                store.inviter = nil
                store.phase = .welcome
            }
        }
    }
}

struct NativeFriendsView: View {
    let service: LiveOnboardingService
    @State private var status: NativeTeamStatus?
    @State private var error: String?
    @State private var busy = false

    var body: some View {
        List {
            if let state = service.incomingState {
                Section("받은 초대") {
                    if state == "valid" { Button("친구 초대 수락") { run { try await service.accept() } } }
                    else { Text("이 초대장은 사용할 수 없어요.").foregroundStyle(.secondary) }
                }
            }
            if let status {
                if status.team != nil {
                    Section {
                        Text("함께할 친구와 연결됐어요.")
                        Button("팀 연결 그만두기", role: .destructive) { run { try await service.withdrawTeam() } }
                    }
                } else {
                    Button("친구 초대 링크 만들기") { run { try await service.issue() } }
                }
                Section("보낸 초대") {
                    ForEach(status.invites) { invite in
                        if invite.state == "PENDING" {
                            if let url = service.shares[invite.id] { ShareLink(item: url) { Label("초대 링크 공유", systemImage: "square.and.arrow.up") } }
                            Button("초대 취소", role: .destructive) { run { try await service.cancelInvite(invite.id) } }
                        } else { Text(invite.state == "ACCEPTED" ? "수락됨" : "종료됨").foregroundStyle(.secondary) }
                    }
                }
            } else if busy { ProgressView() }
            if let error { Text(error).foregroundStyle(.secondary); Button("다시 시도") { run { try await service.team() } } }
        }
        .disabled(busy)
        .navigationTitle("친구와 함께")
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do { status = try await service.team(); error = nil }
        catch { if !Task.isCancelled { self.error = error.localizedDescription } }
    }

    private func run(_ operation: @escaping @MainActor () async throws -> NativeTeamStatus) {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do { status = try await operation(); error = nil }
            catch { self.error = error.localizedDescription }
        }
    }
}
