import SwiftUI

struct NativeAccountPreferences: Decodable {
    let notificationsEnabled: Bool
    let acceptingInvites: Bool
}

struct NativeSettingsView: View {
    let service: LiveOnboardingService
    let backend: ReelBackend
    @Environment(OnboardingModel.self) private var model
    @State private var preferences: NativeAccountPreferences?
    @State private var previews: Bool?
    @State private var contact: Bool?
    @State private var issue: String?
    @State private var busy = false

    var body: some View {
        Form {
            Section("알림") {
                if let preferences {
                    Toggle("푸시 알림", isOn: Binding(get: { preferences.notificationsEnabled }, set: { value in
                        updatePush(value)
                    }))
                }
                if let previews {
                    Toggle("메시지 미리보기", isOn: Binding(get: { previews }, set: { value in
                        write("app_command","push_preview_settings", NativeEnabled(enabled: value))
                    }))
                }
                if let problem = service.push?.registrationProblem { Text(problem).foregroundStyle(.secondary) }
                NavigationLink("받은 알림") { NativeInboxView(backend: backend, push: service.push) }
            }
            Section("개인정보") {
                if let contact {
                    Toggle("참석한 활동에서 관계 요청 받기", isOn: Binding(get: { contact }, set: { value in
                        write("activity_connections","set_settings", NativeEnabled(enabled: value))
                    }))
                }
                NavigationLink("활동 지역과 위치") { NativeLocationSettings(service: service) }
                if let policy = service.progress?.privacyUrl, policy.scheme == "https" {
                    Link("개인정보 처리방침",destination: policy)
                }
            }
            NavigationLink("내 크레딧") { NativeWalletView(backend: backend) }
            NavigationLink("개인 관계 요청") { NativeRelationshipInbox(backend: backend) }
            if let issue { Text(issue); Button("다시 불러오기") { Task { await load() } } }
        }
        .disabled(busy)
        .navigationTitle("설정")
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do {
            preferences = try await backend.action("app_query","self",EmptyBody())
            previews = try await backend.rpc("push_preview_preference",EmptyBody())
            contact = try await backend.action("activity_connections","settings",EmptyBody())
            if let enabled = preferences?.notificationsEnabled { await service.push?.onSession(enabled) }
            issue = nil
        } catch { if !Task.isCancelled { issue = error.localizedDescription } }
    }

    private func updatePush(_ value: Bool) {
        guard !busy else { return }
        busy = true
        Task {
            do {
                if value {
                    guard try await service.push?.requestPermission() == true else { throw ReelBackendError.unavailable }
                }
                let _: IgnoredResponse = try await backend.action("app_command","notifications_settings",NativeEnabled(enabled:value))
                busy = false
                await load()
            } catch { busy = false; issue = error.localizedDescription }
        }
    }

    private func write<Body: Encodable>(_ rpc: String, _ action: String, _ body: Body) {
        guard !busy else { return }
        busy = true
        Task {
            do {
                let _: IgnoredResponse = try await backend.action(rpc,action,body)
                busy = false
                await load()
            } catch { busy = false; issue = error.localizedDescription }
        }
    }
}

struct NativeInboxView: View {
    struct Notice: Decodable, Identifiable {
        let id: UUID
        let title: String
        let body: String
        let created_at: String
    }
    let backend: ReelBackend
    let push: NativePush?
    @State private var notices: [Notice] = []
    @State private var issue: String?

    var body: some View {
        List {
            ForEach(notices) { notice in
                Button {
                    Task {
                        do {
                            let _: IgnoredResponse = try await backend.action("app_command","read_notification",NativeID(id: notice.id))
                            await push?.destinationFor(notice.id)
                        } catch { issue = error.localizedDescription }
                    }
                } label: {
                    VStack(alignment: .leading) {
                        Text(notice.title)
                        Text(notice.body).foregroundStyle(.secondary)
                        Text(displayDate(notice.created_at)).font(.caption)
                    }
                }
            }
            if notices.isEmpty { Text("표시할 알림이 없어요.").foregroundStyle(.secondary) }
            if let issue { Text(issue); Button("다시 확인") { Task { await load() } } }
        }.navigationTitle("받은 알림").task { await load() }.refreshable { await load() }
    }

    private func load() async {
        do { notices = try await backend.action("app_query","notifications",EmptyBody()); issue = nil }
        catch { if !Task.isCancelled { issue = error.localizedDescription } }
    }
}

struct NativeWalletView: View {
    let backend: ReelBackend
    @State private var wallet: NativeWallet?
    @State private var issue: String?

    var body: some View {
        List {
            if let wallet {
                Text("사용 가능 \(wallet.balance)C").font(.title2.bold())
                ForEach(wallet.entries) { entry in
                    LabeledContent(displayDate(entry.at), value: (entry.delta > 0 ? "+" : "") + "\(entry.delta)C")
                }
            } else { ProgressView() }
            if let issue { Text(issue); Button("다시 확인") { Task { await load() } } }
        }.navigationTitle("크레딧").task { await load() }.refreshable { await load() }
    }

    private func load() async {
        do { wallet = try await backend.action("friend_points","wallet",EmptyBody()); issue = nil }
        catch { if !Task.isCancelled { issue = error.localizedDescription } }
    }
}

struct NativeLocationSettings: View {
    let service: LiveOnboardingService
    @Environment(OnboardingModel.self) private var model
    @State private var region = ""
    @State private var issue: String?
    @State private var locator = RegionLocator()
    @State private var busy = false

    var body: some View {
        Form {
            TextField("활동 지역",text:$region)
            Button("활동 지역 저장") { save(position: false) }
                .disabled(!OnboardingModel.isValidRegion(region) || busy)
            Button("현재 위치 다시 확인") { save(position: true) }
                .disabled(!OnboardingModel.isValidRegion(region) || busy)
            if service.progress?.hasCurrentLocation == true {
                Text("실제 위치 정보가 저장돼 있어요.").foregroundStyle(.secondary)
            }
            if let issue { Text(issue).foregroundStyle(.secondary) }
        }.navigationTitle("활동 지역").task { region = service.progress?.region ?? "" }
    }

    private func save(position: Bool) {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do {
                let backend = try service.requiredBackend()
                guard let lease = backend.identity else { throw ReelBackendError.signedOut }
                model.setRegionName(region)
                model.gpsObservation = nil
                if position {
                    let point = try await locator.current()
                    try backend.verify(lease)
                    model.gpsObservation = NativeGPS(lat: point.coordinate.latitude, lon: point.coordinate.longitude,
                        accuracyMeters: point.horizontalAccuracy, measuredAt: ISO8601DateFormatter().string(from: point.timestamp))
                }
                try await service.saveRegion(model)
                issue = nil
            } catch { issue = error.localizedDescription }
        }
    }
}
