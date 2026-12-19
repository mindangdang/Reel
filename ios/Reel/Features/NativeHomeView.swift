import SwiftUI

struct NativeHomeView: View {
    let service: LiveOnboardingService
    @Environment(OnboardingModel.self) private var onboarding
    @Environment(AppStore.self) private var store
    @State private var error: String?
    @State private var working = false
    @State private var deleting = false
    @State private var tab = 0
    @State private var routed: NotificationDestination?
    @State private var showsDestination = false
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        TabView(selection:$tab) {
            if let backend = service.backend {
                NavigationStack { NativeMatchingView(model: NativeMatchingModel(backend: backend), isSelected: tab == 0) }
                    .tabItem { Label("소셜링", systemImage: "person.2.wave.2") }.tag(0)
                NavigationStack { NativeActivities(backend: backend, region: service.progress?.region ?? "") }
                    .tabItem { Label("활동", systemImage: "calendar") }.tag(4)
                NavigationStack { NativeConversationList(backend: backend) }
                    .tabItem { Label("대화", systemImage: "bubble.left.and.bubble.right") }.tag(1)
            }
            NavigationStack { NativeFriendsView(service: service) }
                .tabItem { Label("친구", systemImage: "person.2") }.tag(2)
            NavigationStack {
                List {
                    if let profile = service.progress?.profile {
                        if let backend=service.backend,let account=backend.identity?.account {
                            NativeProfilePicture(person:account,backend:backend)
                        }
                        LabeledContent("닉네임", value: profile.nickname)
                        Text(profile.bio)
                    }
                    if let backend = service.backend {
                        NavigationLink("프로필 수정") { NativeProfileEditor(service:service) }
                        NavigationLink("선택 프로필 정보 수정") { ExtrasStepView(isEditing:true) }
                        NavigationLink("활동 지역 및 현재 위치 설정") { RegionStepView(isEditing: true) }
                        NavigationLink("설정") { NativeSettingsView(service:service,backend:backend) }
                        NavigationLink("받은 알림") { NativeInboxView(backend:backend,push:service.push) }
                    }
                    Button("로그아웃") { endSession(delete: false) }.disabled(working)
                    Button("계정 삭제 요청", role: .destructive) { deleting = true }.disabled(working)
                }
                .navigationTitle("내 프로필")
                .confirmationDialog("계정 삭제를 요청할까요?", isPresented: $deleting, titleVisibility: .visible) {
                    Button("계정 삭제 요청", role: .destructive) { endSession(delete: true) }
                }
            }.tabItem { Label("프로필", systemImage: "person.crop.circle") }.tag(3)
        }
        .task(id: scenePhase) {
            if scenePhase == .active, let backend = service.backend {
                do {
                    let prefs: NativeAccountPreferences = try await backend.action("app_query","self",EmptyBody())
                    await service.push?.onSession(prefs.notificationsEnabled)
                } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
            }
        }
        .onChange(of: service.incomingState, initial: true) { _, state in
            if state != nil { tab = 2 }
        }
        .onChange(of: service.push?.destination?.routeID) { _, _ in
            guard let route = service.push?.destination else { return }
            if route.kind == "matching" { tab = 0 }
            else if route.kind == "invitations" { tab = 2 }
            else { routed = route; showsDestination = true }
            service.push?.destination = nil
        }
        .sheet(isPresented:$showsDestination) {
            if let backend = service.backend {
                NavigationStack {
                    switch (routed?.kind,routed?.id) {
                    case ("group_conversation",let room?):
                        NativeConversationView(model: ConversationModel(conversation:.init(scope:.group,id:room),backend:backend),title:"그룹 대화")
                    case ("private_conversation",let id?):
                        NativeConversationView(model: ConversationModel(conversation:.init(scope:.direct,id:id),backend:backend),title:"개인 대화")
                    case ("appointment",let id?):
                        NativeAppointmentView(id:id,backend:backend)
                    case ("experience", let id?):
                        NativeActivityDetails(id: id, backend: backend)
                    default:
                        NativeInboxView(backend:backend,push:service.push)
                    }
                }
            }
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
                onboarding.inviter = nil
                store.clearSession()
            }
        }
    }
}

struct NativeFriendsView: View {
    let service: LiveOnboardingService
    @State private var status: NativeTeamStatus?
    @State private var friends: [ReelFriend] = []
    @State private var disconnecting: ReelFriend?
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
                } else if !service.hasPendingInviteIssue {
                    Button("친구 초대 링크 만들기") { run { try await service.issue() } }
                }
                let existing = friends.filter { $0.id != status.team?.partnerId }
                if !existing.isEmpty {
                    Section("연결한 친구") {
                        ForEach(existing) { friend in
                            HStack {
                                if let backend = service.backend {
                                    NavigationLink(friend.name) { NativePeerProfile(person: friend.id, backend: backend) }
                                } else { Text(friend.name) }
                                Spacer()
                                Button("연결 해제",role:.destructive) { disconnecting = friend }.buttonStyle(.borderless)
                            }
                        }
                    }
                }
                Section("보낸 초대") {
                    if service.hasPendingInviteIssue {
                        Button("완료하지 못한 초대 다시 확인") { run { try await service.resumeInviteIssue() } }
                    }
                    ForEach(status.invites) { invite in
                        if invite.state == "PENDING" {
                            if let url = service.shares[invite.id] { ShareLink(item: url) { Label("초대 링크 공유", systemImage: "square.and.arrow.up") } }
                            if !service.hasPendingInviteIssue {
                                Button("이 링크 대신 새 링크 만들기") { run { try await service.issue(replacing:invite.id) } }
                            }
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
        .confirmationDialog("친구 연결을 해제할까요?",isPresented:Binding(get:{disconnecting != nil},set:{if !$0 {disconnecting = nil}}),presenting:disconnecting) { friend in
            Button("연결 해제",role:.destructive) {
                run { try await service.disconnect(friend.id); return try await service.team() }
            }
        }
    }

    private func load() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do { status = try await service.team(); friends = try await service.friends(); error = nil }
        catch { if !Task.isCancelled { self.error = error.localizedDescription } }
    }

    private func run(_ operation: @escaping @MainActor () async throws -> NativeTeamStatus) {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do { status = try await operation(); friends = try await service.friends(); error = nil }
            catch { self.error = error.localizedDescription }
        }
    }
}
