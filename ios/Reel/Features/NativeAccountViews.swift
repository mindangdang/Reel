import SwiftUI

struct NativeAccountPreferences: Decodable {
    let notificationsEnabled: Bool
    let acceptingInvites: Bool
}

struct NativeSettingsView: View {
    let service: LiveOnboardingService
    let backend: ReelBackend
    private struct InvitationConsent: Encodable { let acceptingInvites: Bool }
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
                if let preferences {
                    Toggle("새 친구의 활동 초대 받기", isOn: Binding(get: { preferences.acceptingInvites }, set: { value in
                        write("app_command", "invitation_consent", InvitationConsent(acceptingInvites: value))
                    }))
                }
                if let contact {
                    Toggle("참석한 활동에서 관계 요청 받기", isOn: Binding(get: { contact }, set: { value in
                        write("activity_connections","set_settings", NativeEnabled(enabled: value))
                    }))
                }
                NavigationLink("활동 지역과 위치") { NativeLocationSettings(service: service) }
                NavigationLink("차단한 사용자") { NativeBlockedAccounts(backend: backend) }
                if let policy = service.progress?.privacyUrl, policy.scheme == "https" {
                    Link("개인정보 처리방침",destination: policy)
                }
            }
            NavigationLink("내 크레딧") { NativeWalletView(backend: backend) }
            NavigationLink("보증금·환불 내역") { NativeDepositHistory(backend: backend) }
            NavigationLink("개인 관계 요청") { NativeRelationshipInbox(backend: backend) }
            NavigationLink("고객지원") { NativeSupportView(backend: backend) }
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

private struct NativeSupportView: View {
    let backend: ReelBackend

    var body: some View {
        List {
            Section("보증금과 체크인") {
                NavigationLink("보증금·환불 내역 열기") { NativeDepositHistory(backend: backend) }
                Text("심사 중인 보증금은 보증금 내역에서 이의제기를 제출할 수 있어요.")
            }
            Section("안전 및 신고") {
                Text("사용자는 프로필이나 그룹 설정에서, 메시지는 대화에서 신고할 수 있어요.")
                if let url = backend.configuration.supportURL {
                    Link("가입·신고·개인정보 문의", destination: url)
                }
            }
        }.navigationTitle("고객지원")
    }
}

private struct NativeBlockedAccounts: View {
    private struct Account: Decodable, Identifiable { let id: UUID; let name: String }
    private struct Target: Encodable { let userId: UUID }
    let backend: ReelBackend
    @State private var accounts: [Account]?
    @State private var selected: Account?
    @State private var busy = false
    @State private var issue: String?

    var body: some View {
        List {
            if let accounts {
                ForEach(accounts) { account in
                    LabeledContent {
                        Button("차단 해제") { selected = account }.buttonStyle(.borderless)
                            .accessibilityLabel(account.name + " 차단 해제")
                    } label: { Text(account.name) }
                }
                if accounts.isEmpty { Text("차단한 사용자가 없어요.").foregroundStyle(.secondary) }
            }
            if busy { ProgressView() }
            if let issue { Text(issue); Button("다시 확인") { Task { await load() } } }
        }
        .navigationTitle("차단한 사용자")
        .disabled(busy)
        .task { await load() }
        .refreshable { await load() }
        .confirmationDialog("차단을 해제할까요?", isPresented: Binding(
            get: { selected != nil }, set: { if !$0 { selected = nil } }
        ), titleVisibility: .visible, presenting: selected) { account in
            Button("차단 해제") { Task { await load(unblocking: account.id) } }
        } message: { account in Text(account.name) }
    }

    private func load(unblocking id: UUID? = nil) async {
        guard !busy, let lease = backend.identity else { return }
        busy = true
        defer { busy = false }
        do {
            if let id {
                let _: IgnoredResponse = try await backend.action("app_command", "unblock", Target(userId: id))
                try backend.verify(lease)
                await backend.images.invalidate(lease.account)
            }
            let latest: [Account] = try await backend.action("app_query", "blocks", EmptyBody())
            try backend.verify(lease)
            accounts = latest
            issue = nil
        } catch { if backend.identity == lease && !Task.isCancelled { issue = error.localizedDescription } }
    }
}

private struct NativeDepositHistory: View {
    private struct Deposit: Decodable, Identifiable {
        let id: UUID
        let meetingId: UUID
        let title: String
        let amount: Int
        let version: Int
        let status: String
        let dispute: String?

        var label: String {
            switch status {
            case "UNPAID": "미납"
            case "PAYMENT_PENDING": "결제 처리 중"
            case "HELD": "예치 완료"
            case "REFUND_PENDING": "환불 처리 중"
            case "REFUNDED": "환불 완료"
            case "UNDER_REVIEW": "심사 중"
            case "FORFEITED": "몰수"
            case "FAILED": "결제 실패"
            default: "상태 확인 필요"
            }
        }

        var disputeLabel: String? {
            switch dispute {
            case "OPEN": "이의제기 검토 중"
            case "RESOLVED": "이의제기 처리 완료"
            case "REJECTED": "이의제기 기각"
            default: nil
            }
        }
    }

    private struct Dispute: Encodable { let meetingId: UUID; let version: Int; let reason: String }
    let backend: ReelBackend
    @State private var deposits: [Deposit]?
    @State private var selected: Deposit?
    @State private var reason = ""
    @State private var busy = false
    @State private var issue: String?

    var body: some View {
        List {
            if let deposits {
                ForEach(deposits) { deposit in
                    VStack(alignment: .leading, spacing: 8) {
                        Text(deposit.title).font(.headline)
                        LabeledContent(deposit.label, value: deposit.amount.formatted() + "원")
                        if let dispute = deposit.disputeLabel { Text(dispute) }
                        if deposit.status == "UNDER_REVIEW", deposit.dispute == nil {
                            Button("이의제기") { reason = ""; selected = deposit }.buttonStyle(.borderless)
                        }
                    }
                }
                if deposits.isEmpty { Text("아직 보증금 내역이 없어요.").foregroundStyle(.secondary) }
            }
            if busy { ProgressView() }
            if selected == nil, let issue { Text(issue); Button("다시 확인") { Task { await load() } } }
        }
        .navigationTitle("보증금·환불 내역")
        .task { await load() }
        .refreshable { await load() }
        .sheet(item: $selected) { deposit in
            NavigationStack {
                Form {
                    TextField("GPS 오류, 서버 장애 또는 불참 사유", text: $reason, axis: .vertical)
                    Button("검토 요청") { Task { await load(disputing: deposit) } }
                        .disabled(reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || reason.count > 500 || busy)
                    if let issue { Text(issue) }
                }.navigationTitle("보증금 이의제기")
            }.interactiveDismissDisabled(busy)
        }
    }

    private func load(disputing deposit: Deposit? = nil) async {
        guard !busy, let lease = backend.identity else { return }
        busy = true
        defer { busy = false }
        do {
            if let deposit {
                let _: IgnoredResponse = try await backend.action("app_command", "dispute",
                    Dispute(meetingId: deposit.meetingId, version: deposit.version, reason: reason))
                try backend.verify(lease)
                selected = nil
            }
            let latest: [Deposit] = try await backend.action("app_query", "deposits", EmptyBody())
            try backend.verify(lease)
            deposits = latest
            issue = nil
        } catch { if backend.identity == lease && !Task.isCancelled { issue = error.localizedDescription } }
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
