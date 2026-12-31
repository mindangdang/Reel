import SwiftUI
import UserNotifications

// "나" 화면 (2026-12-20, 12-22부터 왼쪽 위 내 얼굴(FaceButton)로 여는 시트): 내 프로필, 내 팀, 크레딧, 다녀온 모임, 알림, 차단한 사람, 약관,
// 로그아웃, 계정 삭제.
// 앱 안에서 계정을 지울 수 있어야 하고(앱 심사 기준), 신고·차단한 결과를 스스로 관리할 수 있어야 한다.

struct MeView: View {
    /// 이 화면을 닫은 뒤에 할 일. 시트가 떠 있는 채로 앱이 시작 화면으로 바뀌지 않게, 연 쪽이 시트를 내린 다음에 한다.
    enum Exit { case signOut, deleteAccount }
    let onExit: (Exit) -> Void
    @Environment(\.vibe) private var vibe
    @Environment(\.dismiss) private var dismiss
    @Environment(AppStore.self) private var store
    @Environment(OnboardingModel.self) private var onboarding
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @State private var showsCard = false
    @State private var showsGuide = false
    @State private var reading: LegalDocument?
    @State private var asksSignOut = false
    @State private var alerts = AlertsPermission.known

    /// 가입할 때 적은 내용이 이 기기에 남아 있으면 그것으로, 아니면 앱이 아는 값으로 카드를 만든다.
    private var card: ProfileCardInfo {
        if !onboarding.nickname.trimmingCharacters(in: .whitespaces).isEmpty { return onboarding.cardInfo() }
        return ProfileCardInfo(photo: store.me.photo, name: store.me.name, detail: tr("만 \(store.me.age)세"), bio: store.me.bio,
                               tags: store.me.interests, facts: [], photoIsAI: store.me.photoIsAI)
    }

    var body: some View {
        @Bindable var store = store
        NavigationStack {
            List {
            Group {
                Section {
                    Button { showsCard = true } label: {
                        HStack(spacing: VibePageMetrics.gap) {
                            if store.me.photo != nil { VibePhoto(image: store.me.photo).frame(width: 118) }
                            VibeTile {
                                VStack(alignment: .leading, spacing: 9) {
                                    FitWord(word: (store.me.name.isEmpty ? tr("나 (사람)") : store.me.name).posterName, limit: 6)
                                    HStack(spacing: 5) {
                                        Text(tr("내 프로필 카드 보기")).lineLimit(1).minimumScaleFactor(0.7)
                                        Image(systemName: "chevron.right").font(.caption.weight(.bold)).accessibilityHidden(true)
                                    }
                                    .font(.subheadline.weight(.semibold))
                                }
                                .padding(18)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                        .frame(height: 152)
                    }
                    .buttonStyle(TapStyle(scale: 0.98, bounce: 0))
                    .accessibilityLabel(store.me.name + ", " + tr("내 프로필 카드 보기"))
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                }

                // 팀 이름과 사진을 고치거나 팀을 그만두는 곳. 아직 아무 일도 없는 빈 자리는 적지 않는다.
                let teams = store.slots.inOrder.filter { !$0.isBlank }
                if !teams.isEmpty {
                    Section(tr("내 팀")) {
                        ForEach(teams) { slot in
                            NavigationLink { TeamManageView(id: slot.id) } label: { TeamRow(slot: slot) }
                        }
                    }
                }

                Section {
                    NavigationLink {
                        CreditsView()
                    } label: {
                        LabeledContent(tr("크레딧")) { Text(verbatim: "\(store.credits)").monospacedDigit() }
                    }
                    if !store.archive.isEmpty {
                        NavigationLink {
                            ArchiveView()
                        } label: {
                            LabeledContent(tr("다녀온 모임")) { Text(verbatim: "\(store.archive.count)").monospacedDigit() }
                        }
                    }
                }

                Section {
                    Button(action: openAlerts) {
                        LabeledContent {
                            Text(alerts == .authorized || alerts == .provisional || alerts == .ephemeral ? tr("켜짐") : tr("꺼짐"))
                        } label: {
                            Text(tr("앱 알림")).foregroundStyle(.primary)
                        }
                    }
                    Toggle(tr("근처 친구 알림"), isOn: $store.nearbyAlerts).tint(vibe?.deep ?? ReelBrand.accent)
                } header: {
                    Text(tr("알림"))
                } footer: {
                    Text(tr("근처 친구 알림을 켜면, 함께 팀을 한 친구가 가까이 있을 때 알려 드려요. 정확한 위치는 서로에게 보이지 않아요."))
                }

                Section { Button(tr("사용법 다시 보기")) { showsGuide = true }.foregroundStyle(.primary) }

                Section(tr("안전")) {
                    NavigationLink {
                        BlockedView()
                    } label: {
                        LabeledContent(tr("차단한 사람")) { Text(verbatim: "\(store.blocked.count)").monospacedDigit() }
                    }
                }

                Section(tr("약관")) {
                    ForEach([LegalDocument.terms, .privacy, .location]) { document in
                        Button { reading = document } label: { Text(document.title).foregroundStyle(.primary) }
                    }
                }

                Section {
                    Button(tr("로그아웃")) { asksSignOut = true }.foregroundStyle(.primary)
                        .confirmationDialog(tr("로그아웃할까요?"), isPresented: $asksSignOut, titleVisibility: .visible) {
                            Button(tr("로그아웃"), role: .destructive) { onExit(.signOut) }
                            Button(tr("취소"), role: .cancel) {}
                        } message: {
                            Text(tr("다시 로그인하면 팀과 대화를 그대로 볼 수 있어요."))
                        }
                    NavigationLink(tr("계정 삭제")) { DeleteAccountView { onExit(.deleteAccount) } }
                }
            }
            .listRowBackground(vibe?.row)
            .listRowSeparatorTint(.white.opacity(0.16))
        }
            .navigationTitle(tr("내 정보"))
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { VibeBarButton(tr("완료")) { dismiss() } }
            }
            .modifier(VibeList())
            .sheet(isPresented: $showsCard) { MyCardSheet(info: card) }
            .fullScreenCover(isPresented: $showsGuide) { GuideView(isReplay: true) { showsGuide = false } }
            .sheet(item: $reading) { LegalSheet(document: $0) }
            .task { alerts = await AlertsPermission.read() }
            .onChange(of: scenePhase) { if scenePhase == .active { Task { alerts = await AlertsPermission.read() } } }
        }
        .tint(.white)
    }

    private func openAlerts() {
        Task { alerts = await AlertsPermission.change(from: alerts, openURL: openURL) }
    }
}

// MARK: - 내 팀

private struct TeamRow: View {
    let slot: TeamSlot
    @Environment(AppStore.self) private var store

    var body: some View {
        HStack(spacing: 12) {
            TeamAvatar(photo: slot.shownPhoto, faces: slot.faces(me: store.me), size: 40)
                .saturation(slot.isFinished ? 0 : 1)
            VStack(alignment: .leading, spacing: 2) {
                Text(slot.title)
                Text(slot.headline.text).font(.footnote).foregroundStyle(.white.opacity(0.85))
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}

/// 팀 하나를 다루는 화면: 이름과 사진 고치기, 그리고 이 자리에서 할 수 있는 한 가지 일(그만두기·초대 취소·수락 취소·거절·지우기).
private struct TeamManageView: View {
    @Environment(\.vibe) private var vibe
    let id: UUID
    @Environment(AppStore.self) private var store
    @Environment(OnboardingModel.self) private var onboarding
    @Environment(\.dismiss) private var dismiss
    @State private var showsEdit = false
    @State private var asks = false
    @State private var warning: String?

    var body: some View {
        // 자리를 지우면 앞 화면으로 돌아가는 동안 그릴 것이 없다.
        if let slot = store.slots.first(where: { $0.id == id }) {
            List {
            Group {
                Section {
                    VStack(spacing: 10) {
                        TeamAvatar(photo: slot.shownPhoto, faces: slot.faces(me: store.me), size: 96)
                            .saturation(slot.isFinished ? 0 : 1)
                        if vibe == nil {
                            Text(slot.title).font(.title2.weight(.bold)).multilineTextAlignment(.center)
                        } else {
                            TeamNameWord(name: slot.title, height: 104).padding(.top, 8)
                        }
                        Text(slot.headline.text).font(.subheadline).foregroundStyle(.white.opacity(0.85)).multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .listRowBackground(Color.clear)
                    .accessibilityElement(children: .combine)
                }
                if slot.editableTeam != nil {
                    Section { Button(tr("팀 프로필 수정")) { showsEdit = true }.foregroundStyle(.primary) }
                }
                if let action = slot.rowAction {
                    Section {
                        Button(role: .destructive) {
                            // 끝난 자리를 지우는 것은 되돌릴 것이 없어 바로 한다. 나머지는 한 번 묻는다.
                            if action == .remove { run(action, on: slot) } else { asks = true }
                        } label: {
                            HStack {
                                Text(action.title)
                                Spacer()
                                if isBusy { ProgressView() }
                            }
                        }
                        .disabled(isBusy)
                    } footer: {
                        // 무엇이 바뀌는지는 누른 뒤 묻는 창에서 말한다. 여기에는 잘 안 됐을 때만 적는다.
                        if let warning { Text(warning).foregroundStyle(vibe?.ink ?? ReelBrand.warning) }
                    }
                    .alert(action.question(for: slot), isPresented: $asks) {
                        Button(action.confirmTitle, role: .destructive) { run(action, on: slot) }
                        Button(tr("그대로 두기"), role: .cancel) {}
                    } message: {
                        Text(action.message(for: slot))
                    }
                }
            }
            .listRowBackground(vibe?.row)
            .listRowSeparatorTint(.white.opacity(0.16))
        }
            .navigationTitle(tr("팀 관리"))
            .navigationBarTitleDisplayMode(.inline)
            .modifier(VibeList())
            .announcesWarning(warning)
            .sheet(isPresented: $showsEdit) { TeamEditSheet(slot: slot) }
        }
    }

    private var isBusy: Bool { store.busyTeams.contains(id) }

    /// 고른 일을 서버에 알리고, 되면 그 자리를 뺀다.
    /// 답을 기다리는 사이 다른 팀을 열 수 있으니, 끝나면 "지금 보는 자리"가 아니라 이 id의 자리만 다룬다.
    private func run(_ action: TeamRowAction, on slot: TeamSlot) {
        guard !isBusy else { return }
        warning = nil
        store.busyTeams.insert(id)
        Task {
            defer { store.busyTeams.remove(id) }
            do {
                switch action {
                case .leave: try await store.meet.leaveTeam(id.uuidString)
                case .cancelInvites: try await onboarding.service.cancelInvites(phones: slot.invited.map(\.id))
                case .withdraw:
                    if let invite = slot.acceptedInvite { try await onboarding.service.withdrawAcceptance(token: invite.token) }
                case .decline:
                    if let invite = slot.pendingInvite { try await onboarding.service.answerInvite(token: invite.token, accept: false) }
                case .remove: break
                }
                dismiss()
                // 팀을 그만둬도 이미 열린 방과 정한 약속은 남는다(R2 Q3): 방이 있으면 방이 닫힐 때까지 자리를 남긴다.
                if action == .leave { store.leftTeam(id: id) } else { store.removeTeam(id: id) }
            } catch {
                Haptic.warning()
                warning = error.meetMessage(action.failure)
            }
        }
    }
}

// MARK: - 다녀온 모임

/// 만남을 마친 모임들, 새것부터. 만남을 마치기 전에는 "나" 화면에 이 줄이 없다.
private struct ArchiveView: View {
    @Environment(\.vibe) private var vibe
    @Environment(AppStore.self) private var store

    var body: some View {
        List(store.archive) { record in
            Group {
            if vibe == nil {
                LabeledContent {
                    if record.wantsAgain { Text(tr("또 만나요")).foregroundStyle(ReelBrand.accent) }
                } label: {
                    Text(record.teamName)
                    Text(verbatim: detail(of: record))
                }
                .accessibilityElement(children: .combine)
            } else {
                poster(of: record)
            }
            }
            .listRowBackground(vibe?.row)
        }
        .listRowSpacing(vibe == nil ? nil : VibePageMetrics.gap)
        .navigationTitle(tr("다녀온 모임"))
        .navigationBarTitleDisplayMode(.inline)
        .modifier(VibeList())
    }

    private func detail(of record: MeetRecord) -> String {
        [record.date.formatted(.inApp.month().day().weekday(.abbreviated)), record.place, record.activity].filter { !$0.isEmpty }.dotted()
    }

    /// 만난 날이 큰 글자로 서는 칸
    private func poster(of record: MeetRecord) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(record.teamName).font(.headline)
                Spacer(minLength: 8)
                if record.wantsAgain { Text(tr("또 만나요")).font(.subheadline.weight(.semibold)).foregroundStyle(vibe?.ink ?? .white) }
            }
            Letters(word: record.date.bigDay, axis: .horizontal, isStill: true).frame(height: 96)
            // 날짜는 위에 크게 있으니 요일부터 적는다.
            Text(verbatim: [record.date.formatted(.inApp.weekday(.wide)), record.place, record.activity].filter { !$0.isEmpty }.dotted())
                .font(.subheadline.weight(.medium))
        }
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - 크레딧

/// 크레딧 잔액과 오간 기록. 새 기획(2026-12-25)에서는 크레딧 대신 한 사람에 1만 원을 맡겨서, 더 오가지 않는다. 이 화면을 없앨지는 사용자가 정한다.
private struct CreditsView: View {
    @Environment(\.vibe) private var vibe
    @Environment(AppStore.self) private var store

    var body: some View {
        List {
            Group {
            Section {
                VStack(spacing: 6) {
                    if vibe == nil {
                        Text(verbatim: "\(store.credits)")
                            .font(.system(size: 52, weight: .heavy, design: .rounded))  // 둥근 글꼴 허용: 큰 숫자 제목
                            .monospacedDigit()
                            .contentTransition(.numericText())
                        Text(tr("크레딧")).font(.subheadline).foregroundStyle(.white.opacity(0.85))
                    } else {
                        WordBanner(word: "\(store.credits)", height: 150)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .accessibilityLabel(tr("크레딧") + " \(store.credits)")
                .accessibilityElement(children: .combine)
            } footer: {
                Text(tr("이제 약속을 지키는 데 크레딧을 쓰지 않아요. 네 명이 모두 동의하면 한 사람에 10,000원을 맡기고, 만나면 전액 돌려받아요."))
            }
            Section(tr("기록")) {
                ForEach(store.creditLog) { entry in
                    LabeledContent {
                        Text(verbatim: (entry.amount > 0 ? "+" : "") + "\(entry.amount)")
                            .monospacedDigit()
                            .foregroundStyle(entry.amount > 0 ? AnyShapeStyle((vibe?.ink ?? ReelBrand.accent)) : AnyShapeStyle(.white.opacity(0.85)))
                    } label: {
                        Text(entry.title)
                        Text(entry.date.formatted(.inApp.month().day().hour().minute()))
                    }
                }
            }
            }
            .listRowBackground(vibe?.row)
            .listRowSeparatorTint(.white.opacity(0.16))
        }
        .navigationTitle(tr("크레딧"))
        .navigationBarTitleDisplayMode(.inline)
        .modifier(VibeList())
    }
}

// MARK: - 차단한 사람

private struct BlockedView: View {
    @Environment(\.vibe) private var vibe
    @Environment(AppStore.self) private var store
    @State private var busy: String?
    @State private var warning: String?

    var body: some View {
        List {
            Group {
            if store.blocked.isEmpty {
                Group {
                    if vibe == nil {
                        ContentUnavailableView(tr("차단한 사람이 없어요"), systemImage: "hand.raised",
                                               description: Text(tr("방의 메뉴에서 차단하면 서로 다시 만나지 않아요.")))
                    } else {
                        VibeEmpty(word: poster("없어요"), title: tr("차단한 사람이 없어요"), detail: tr("방의 메뉴에서 차단하면 서로 다시 만나지 않아요."))
                            .padding(.top, 120)
                            .listRowInsets(EdgeInsets())
                    }
                }
                .listRowBackground(Color.clear)
            } else {
                Section {
                    ForEach(store.blocked) { person in
                        HStack(spacing: 12) {
                            TeamFace(photo: person.photo, size: 36)
                            Text(person.name)
                            Spacer()
                            if busy == person.id { ProgressView() } else {
                                Button(tr("차단 풀기")) { unblock(person) }.buttonStyle(.borderless).tint((vibe?.ink ?? ReelBrand.accent)).disabled(busy != nil)
                            }
                        }
                    }
                } footer: {
                    Text(warning ?? tr("차단을 풀면 둘러보기에 다시 나올 수 있어요."))
                        .foregroundStyle(warning == nil ? Color.white.opacity(0.85) : vibe?.ink ?? ReelBrand.warning)
                }
            }
            }
            .listRowBackground(vibe?.row)
            .listRowSeparatorTint(.white.opacity(0.16))
        }
        .announcesWarning(warning)
        .navigationTitle(tr("차단한 사람"))
        .navigationBarTitleDisplayMode(.inline)
        .modifier(VibeList())
    }

    private func unblock(_ person: MatchPerson) {
        guard busy == nil else { return }
        busy = person.id
        warning = nil
        Task {
            do {
                try await store.meet.unblock(person: person.id)
                busy = nil
                withAnimation(.rState) { store.blocked.removeAll { $0.id == person.id } }
            } catch {
                busy = nil
                Haptic.warning()
                warning = error.meetMessage(tr("풀지 못했어요. 다시 눌러 주세요."))
            }
        }
    }
}

// MARK: - 계정 삭제

/// 계정을 지우는 화면. 무엇이 지워지는지 먼저 보여 주고, 확인을 켠 다음 한 번 더 묻는다.
private struct DeleteAccountView: View {
    @Environment(\.vibe) private var vibe
    let onDelete: () -> Void
    @Environment(AppStore.self) private var store
    @State private var didConfirm = false
    @State private var asks = false

    private var items: [(symbol: String, text: String)] {
        [("person.crop.rectangle", tr("프로필과 사진")), ("person.2", tr("내 팀과 보낸 초대")),
         ("bubble.left.and.bubble.right", tr("대화와 다녀온 모임")), ("circle.hexagongrid", tr("크레딧 \(store.credits)"))]
    }

    var body: some View {
        List {
            Group {
            Section {
                ForEach(items, id: \.text) { item in
                    Label(item.text, systemImage: item.symbol)
                }
            } header: {
                Text(tr("이런 것들이 지워져요"))
            } footer: {
                Text(tr("지운 뒤에는 되돌릴 수 없어요. 함께하던 팀원에게는 팀이 끝났다고 알려요."))
            }
            Section {
                Toggle(tr("모두 지워지는 것을 확인했어요"), isOn: $didConfirm).tint(vibe?.deep ?? ReelBrand.accent)
            }
            Section {
                Button(tr("계정 삭제"), role: .destructive) { asks = true }
                    .frame(maxWidth: .infinity)
                    .disabled(!didConfirm)
            }
            }
            .listRowBackground(vibe?.row)
            .listRowSeparatorTint(.white.opacity(0.16))
        }
        .navigationTitle(tr("계정 삭제"))
        .navigationBarTitleDisplayMode(.inline)
        .modifier(VibeList())
        .alert(tr("정말 계정을 지울까요?"), isPresented: $asks) {
            Button(tr("지우기"), role: .destructive, action: onDelete)
            Button(tr("취소"), role: .cancel) {}
        } message: {
            Text(tr("되돌릴 수 없어요."))
        }
    }
}

// MARK: - 알림 권한

/// 알림 권한을 읽고 켠다.
/// 가입 때 한 번 묻고 끝나면, 그때 거절한 사람은 새 신청이나 매칭을 놓친다.
@MainActor
enum AlertsPermission {
    @Observable
    final class Box { var status: UNAuthorizationStatus? }
    private static let box = Box()

    /// 마지막으로 읽은 권한. 화면을 다시 열 때 읽기를 기다리지 않고 바로 그리고, 바뀌면 이 값을 쓰는 화면이 스스로 다시 그려진다.
    /// 앱을 켤 때와 앱으로 돌아올 때 메인(MainView)이 읽는다.
    static var known: UNAuthorizationStatus? { box.status }

    /// 알림이 꺼져 있거나 아직 묻지 않았다. 그때는 "알림으로 알려 드릴게요"라고 하지 않고, 이 화면에 나온다고 말한다(2026-12-23 디자인 검토).
    static var isOff: Bool { known == .denied || known == .notDetermined }

    static func read() async -> UNAuthorizationStatus {
        let status = await current()
        if box.status != status { box.status = status }
        return status
    }

    private static func current() async -> UNAuthorizationStatus {
        #if DEBUG
        // 확인용: `-alerts on|off|ask`로 권한을 정해 두고 화면을 본다(시뮬레이터는 한 번 거절하면 되돌리기 어렵다).
        if let forced = UserDefaults.standard.string(forKey: "alerts") { return forced == "on" ? .authorized : forced == "ask" ? .notDetermined : .denied }
        #endif
        return await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    /// 아직 묻지 않았으면 묻고, 이미 답했으면 바꿀 수 있는 설정 화면을 연다. 그 뒤의 권한을 돌려준다.
    static func change(from status: UNAuthorizationStatus?, openURL: OpenURLAction) async -> UNAuthorizationStatus {
        if status == .notDetermined {
            _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
        } else if let settings = URL(string: UIApplication.openNotificationSettingsURLString) {
            openURL(settings)
        }
        return await read()
    }
}

/// 기다리는 화면의 글자형 단추. 알림이 꺼져 있을 때만 나온다. 아직 묻지 않았으면 묻고, 꺼 두었으면 설정을 연다.
struct AlertsButton: View {
    @Environment(\.openURL) private var openURL

    var body: some View {
        if AlertsPermission.isOff {
            WaitAction(symbol: "", title: tr("알림 켜기")) {
                Task { _ = await AlertsPermission.change(from: AlertsPermission.known, openURL: openURL) }
            }
            .accessibilityIdentifier("foundation-home-alerts-enable")
        }
    }
}
