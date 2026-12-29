import SwiftUI
import UserNotifications

// 가입 뒤의 본체 (2026-12-20).
//   MainView: 지금 팀의 진행 화면(TeamFlowView)과 홈(HomeView)을 오간다. 가입 직후에는 팀 흐름부터 보여 준다.
//   HomeView: "팀" 탭(내 팀 목록, 새 팀 만들기, 다녀온 모임)과 "나" 탭(MeView.swift).
// 한 사람은 팀을 네 개까지 가질 수 있다(민준님 명세 D-03). 팀마다 어디까지 왔는지 한 줄로 보여 주고, 누르면 그 팀의 화면으로 들어간다.

struct MainView: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        ZStack {
            if store.showsHome {
                HomeView().transition(.opacity)
            } else {
                TeamFlowView(showsCurtain: !store.didSeeCurtain)
                    .id(store.activeID)
                    .transition(.opacity)
            }
        }
        .animation(.smooth(duration: 0.3), value: store.showsHome)
    }
}

struct HomeView: View {
    @State private var tab = 0

    var body: some View {
        TabView(selection: $tab) {
            TeamsTab()
                .tint(.primary)
                .tabItem { Label(tr("팀"), systemImage: "person.2.fill") }
                .tag(0)
            MeView()
                .tint(.primary)
                .tabItem { Label(tr("나"), systemImage: "person.crop.circle.fill") }
                .tag(1)
        }
        // 강조색은 고른 탭에만 쓴다. 탭 안의 글자와 단추는 앱의 기본 색(글자색)을 그대로 쓴다.
        .tint(ReelBrand.accent)
    }
}

// MARK: - 팀 탭

private struct TeamsTab: View {
    @Environment(AppStore.self) private var store
    @Environment(OnboardingModel.self) private var onboarding
    @Environment(\.scenePhase) private var scenePhase
    /// 메뉴에서 고른 일. 확인 창을 띄운다.
    @State private var asking: RowAsk?
    /// 팀 사진과 이름을 고치는 중인 팀
    @State private var editing: TeamSlot?
    @State private var warning: String?
    /// 알림 권한. 안내 띠 안에서 읽었더니, 보일 것이 없는 동안에는 .task가 돌지 않아 다른 화면에 다녀오면 띠가 사라졌다.
    @State private var alerts: UNAuthorizationStatus?

    private struct RowAsk: Identifiable {
        let action: TeamRowAction
        let slot: TeamSlot
        var id: UUID { slot.id }
    }

    /// 진행 중인 자리와 끝난 자리. 끝난 자리는 목록 아래쪽에 따로 모은다. 팀이 끝났어도 방이 남은 자리는 진행 중이다.
    private func rows(ended: Bool) -> [(offset: Int, element: TeamSlot)] {
        Array(store.slots.enumerated()).filter { $0.element.isFinished == ended }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    AlertsNudge(status: $alerts)
                    if let warning { OnboardingCaption(text: warning, isWarning: true) }
                    ForEach(rows(ended: false), id: \.element.id) { index, slot in row(index, slot) }
                    if store.canAddTeam {
                        Button(action: addTeam) {
                            HStack(spacing: 12) {
                                Image(systemName: "plus")
                                    .font(.body.weight(.bold))
                                    .frame(width: 44, height: 44)
                                    .background(Color.primary.opacity(0.07), in: Circle())
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(tr("새 팀 만들기")).font(.headline)
                                    Text(tr("다른 친구와도 팀을 할 수 있어요. 팀은 \(AppStore.teamLimit)개까지예요."))
                                        .font(.footnote)
                                        .foregroundStyle(.secondary)
                                        .multilineTextAlignment(.leading)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(16)
                            .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                            .overlay { RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Color.primary.opacity(0.12), style: StrokeStyle(lineWidth: 1, dash: [5, 5])) }
                        }
                        .buttonStyle(TapStyle(scale: 0.98))
                        .foregroundStyle(.primary)
                        .accessibilityIdentifier("foundation-home-new-team")
                    }
                    let ended = rows(ended: true)
                    if !ended.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            header(tr("끝난 초대와 팀"))
                            ForEach(ended, id: \.element.id) { index, slot in row(index, slot) }
                        }
                    }
                    if !store.archive.isEmpty { archive }
                }
                .frame(maxWidth: 520)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity)
            }
            .background(ReelBrand.background.ignoresSafeArea())
            .navigationTitle(tr("내 팀"))
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { NoticeBell() }
            }
            .alert(asking.map(question) ?? "", isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } }), presenting: asking) { ask in
                Button(ask.action.confirmTitle, role: .destructive) { run(ask.action, on: ask.slot.id) }
                Button(tr("그대로 두기"), role: .cancel) {}
            } message: { ask in
                Text(message(for: ask))
            }
            .sheet(item: $editing) { TeamEditSheet(slot: $0) }
        }
        // 종 단추의 점이 알림함을 열지 않아도 맞도록, 홈이 뜰 때와 앱으로 돌아올 때 알림을 새로 받는다.
        .announcesWarning(warning)
        .task { await refresh() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await refresh() } }
        }
    }

    private func refresh() async {
        alerts = await AlertsNudge.read()
        await store.refreshNotices()
    }

    private func row(_ index: Int, _ slot: TeamSlot) -> some View {
        // 하나뿐인 빈 자리는 지워도 그대로라 메뉴를 두지 않는다.
        let action: TeamRowAction? = slot.rowAction == .remove && slot.ending == nil && store.slots.count == 1 ? nil : slot.rowAction
        let isBusy = store.busyTeams.contains(slot.id)
        return TeamRow(slot: slot, me: store.me.photo, action: action) {
            store.active = index
            store.showsHome = false
        } onAction: { chosen in
            // 끝난 자리를 지우는 것은 되돌릴 것이 없어 바로 한다. 나머지는 한 번 묻는다.
            if chosen == .remove { run(chosen, on: slot.id) } else { asking = RowAsk(action: chosen, slot: slot) }
        } onEdit: {
            editing = slot
        }
        .opacity(isBusy ? 0.45 : 1)
        .disabled(isBusy)
        .animation(.rState, value: isBusy)
    }

    private func header(_ text: String) -> some View {
        Text(text)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.top, 14)
            .padding(.leading, 6)
            .accessibilityAddTraits(.isHeader)
    }

    private func question(_ ask: RowAsk) -> String {
        switch ask.action {
        case .leave: tr("이 팀을 그만둘까요?")
        case .cancelInvites: tr("보낸 초대를 취소할까요?")
        case .withdraw: tr("수락을 취소할까요?")
        case .decline: tr("\(ask.slot.pendingInvite?.name ?? "") 님의 초대를 거절할까요?")
        case .remove: tr("목록에서 지우기")
        }
    }

    /// 무엇이 바뀌는지 미리 알려 준다 (민준님 R2 Q2-B·Q3: 팀이 끝나도 이미 열린 방과 정한 약속은 그대로다).
    private func message(for ask: RowAsk) -> String {
        switch ask.action {
        case .leave: tr("팀원에게도 알려요. 되돌릴 수 없지만, 이미 열린 방과 정한 약속은 그대로 남아요.")
        case .cancelInvites: tr("아직 답하지 않은 친구는 초대를 열 수 없게 되고, 수락한 친구에게도 초대가 끝났다고 알려요.")
        case .withdraw: tr("\(ask.slot.acceptedInvite?.name ?? "") 님의 팀원 후보에서 빠져요. 다시 함께하려면 새 초대를 받아야 해요.")
        case .decline: tr("\(ask.slot.pendingInvite?.name ?? "") 님에게 이번엔 어렵다고 전해요. 다시 함께하려면 새 초대를 받아야 해요.")
        case .remove: ""
        }
    }

    private var archive: some View {
        VStack(alignment: .leading, spacing: 10) {
            header(tr("다녀온 모임"))
            ForEach(store.archive) { record in
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(record.teamName).font(.headline)
                        Text(verbatim: record.date.formatted(.dateTime.month().day().weekday(.abbreviated)) + " · " + [record.place, record.activity].filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    if record.wantsAgain {
                        Text(tr("또 만나요")).font(.caption.weight(.bold)).foregroundStyle(ReelBrand.accent)
                    }
                }
                .padding(16)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                .accessibilityElement(children: .combine)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// 새 팀 자리를 만들고 친구 고르기로 간다. 초대를 보내면 그 팀의 "답장을 기다려요" 화면으로 이어진다.
    private func addTeam() {
        guard store.addTeam() else { return }
        onboarding.friends = []
        onboarding.invited = []
        onboarding.invitesFromMain = true
        if onboarding.path.last != .friend { onboarding.path.append(.friend) }
        store.showsHome = false
        store.phase = .signup
    }

    /// 메뉴에서 고른 일을 서버에 알리고, 되면 그 자리를 목록에서 뺀다.
    /// 답을 기다리는 사이 다른 팀을 열 수 있으니, 끝나면 "지금 보는 자리"가 아니라 이 id의 자리만 다룬다.
    private func run(_ action: TeamRowAction, on id: UUID) {
        guard let slot = store.slots.first(where: { $0.id == id }), !store.busyTeams.contains(id) else { return }
        asking = nil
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
                withAnimation(.rState) {
                    // 팀을 그만둬도 이미 열린 방과 정한 약속은 남는다(R2 Q3): 방이 있으면 방이 닫힐 때까지 자리를 남긴다.
                    if action == .leave { store.leftTeam(id: id) } else { store.removeTeam(id: id) }
                }
            } catch {
                Haptic.warning()
                warning = error.meetMessage(action.failure)
            }
        }
    }
}

/// 홈 한 줄의 메뉴에서 할 수 있는 일. 자리 상태마다 하나다 (2026-12-22, 민준님 R2 Q2-B·Q3).
enum TeamRowAction {
    /// 팀 그만두기(팀이 끝난다)
    case leave
    /// 내가 보낸 초대를 모두 취소하기(아직 팀이 되기 전)
    case cancelInvites
    /// 받은 초대에 한 수락을 취소하기(팀이 되기 전)
    case withdraw
    /// 받은 초대를 거절하기
    case decline
    /// 끝난 자리나 빈 자리를 목록에서 지우기
    case remove

    var menuTitle: String {
        switch self {
        case .leave: tr("팀 그만두기")
        case .cancelInvites: tr("초대 취소하기")
        case .withdraw: tr("수락 취소하기")
        case .decline: tr("초대 거절하기")
        case .remove: tr("목록에서 지우기")
        }
    }

    /// 확인 창의 빨간 단추
    var confirmTitle: String {
        switch self {
        case .leave: tr("그만두기")
        case .decline: tr("거절하기")
        default: menuTitle
        }
    }

    var symbol: String {
        switch self {
        case .leave: "rectangle.portrait.and.arrow.right"
        case .cancelInvites: "xmark.circle"
        case .withdraw: "arrow.uturn.backward"
        case .decline: "hand.raised"
        case .remove: "trash"
        }
    }

    var failure: String {
        switch self {
        case .leave: tr("그만두지 못했어요. 다시 눌러 주세요.")
        case .cancelInvites: tr("초대를 취소하지 못했어요. 다시 눌러 주세요.")
        case .withdraw: tr("수락을 취소하지 못했어요. 다시 눌러 주세요.")
        case .decline, .remove: tr("답을 보내지 못했어요. 다시 눌러 주세요.")
        }
    }
}

/// 팀 한 줄: 두 사람의 얼굴, 팀 이름, 지금 어디까지 왔는지. 내가 할 일이 있으면 그 말이 강조색이다.
private struct TeamRow: View {
    let slot: TeamSlot
    let me: UIImage?
    /// 메뉴에서 할 수 있는 일. 없으면 메뉴를 두지 않는다.
    let action: TeamRowAction?
    let onOpen: () -> Void
    let onAction: (TeamRowAction) -> Void
    let onEdit: () -> Void

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 24, style: .continuous) }

    var body: some View {
        let status = slot.status
        HStack(spacing: 4) {
            Button(action: onOpen) {
                HStack(spacing: 14) {
                    faces
                    VStack(alignment: .leading, spacing: 3) {
                        Text(slot.title).font(.headline).lineLimit(1)
                        Text(status.text)
                            .font(.subheadline.weight(status.needsMe ? .semibold : .regular))
                            .foregroundStyle(status.needsMe ? AnyShapeStyle(ReelBrand.accent) : AnyShapeStyle(.secondary))
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.leading, 16)
                .padding(.vertical, 16)
                .contentShape(Rectangle())
            }
            .buttonStyle(TapStyle(scale: 0.98))
            .foregroundStyle(.primary)
            .accessibilityHint(tr("이 팀의 화면을 열어요"))
            .accessibilityIdentifier("foundation-home-team-row")

            if let action {
                Menu {
                    if slot.editableTeam != nil {
                        Button(tr("팀 프로필 수정"), systemImage: "person.2", action: onEdit)
                    }
                    Button(action.menuTitle, systemImage: action.symbol, role: .destructive) { onAction(action) }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(tr("\(slot.title) 메뉴"))
                .padding(.trailing, 6)
            }
        }
        .padding(.trailing, action == nil ? 16 : 0)
        .background(Color.primary.opacity(0.05), in: shape)
        .contentShape(shape)
    }

    /// 팀 사진. 없으면 나와 상대의 얼굴을 채팅방과 같은 모양으로 겹친다(FacePair).
    /// 끝난 자리는 상대 얼굴의 색이 빠지고, 아직 상대가 없으면 물음표다. 팀이 끝났어도 방이 남은 자리는 그 약속에 함께 가니 그대로 보여 준다.
    @ViewBuilder private var faces: some View {
        if !slot.isFinished, let photo = slot.team?.photo {
            TeamFace(photo: photo, size: 56)
        } else {
            FacePair(size: 56) { TeamFace(photo: me, size: $0) } front: { size in
                if slot.isFinished, let ending = slot.ending, ending.reason != .sentExpired {
                    TeamFace(photo: ending.photo, size: size).saturation(0).opacity(0.55)
                } else if !slot.isFinished, let photo = slot.inviter.map({ $0.photo }) ?? (slot.pendingInvite ?? slot.acceptedInvite).map({ $0.photo }) {
                    TeamFace(photo: photo, size: size)
                } else {
                    Image(systemName: "questionmark")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.tertiary)
                        .frame(width: size, height: size)
                        .background(Color.primary.opacity(0.08), in: Circle())
                        .accessibilityHidden(true)
                }
            }
        }
    }
}

extension TeamSlot {
    /// 목록에 보이는 이름: 팀 이름, 없으면 팀원 이름, 받은 초대면 초대한 친구 이름, 그것도 없으면 "새 팀".
    var title: String {
        if let ending {
            switch ending.reason {
            case .inviteClosed, .inviteCancelled, .inviteExpired: return tr("\(ending.name) 님의 초대")
            case .sentExpired: return tr("보낸 초대")
            case .teamLeft, .selfLeft: break
            }
        }
        if let name = team?.name, !name.isEmpty { return name }
        if let mate = inviter, !mate.name.isEmpty { return tr("\(mate.name) 님과의 팀") }
        if let invite = pendingInvite ?? acceptedInvite { return tr("\(invite.name) 님의 초대") }
        return tr("새 팀")
    }

    /// 메뉴에서 할 수 있는 일. 팀이 끝났어도 방이 남은 자리는 없다: 팀은 이미 끝났고, 방에서 나가는 일은 방 안에서 한다.
    var rowAction: TeamRowAction? {
        if ending != nil { return isFinished ? .remove : nil }
        if pendingInvite != nil { return .decline }
        if inviter != nil { return .leave }
        if acceptedInvite != nil { return .withdraw }
        if !invited.isEmpty { return .cancelInvites }
        return .remove
    }

    /// 이 팀이 지금 어디까지 왔는지 한 줄. needsMe가 참이면 내가 할 일이 있다.
    var status: (text: String, needsMe: Bool) {
        // 팀이 끝났어도 방이 남아 있으면 방의 진행을 보여 준다(그 약속은 그대로다, R2 Q3).
        if let ending, isFinished { return (ending.rowStatus, false) }
        if let invite = pendingInvite { return (tr("\(invite.name) 님이 팀원으로 초대했어요"), true) }
        guard inviter != nil else {
            if let invite = acceptedInvite { return (tr("\(invite.name) 님이 팀을 정하면 알려 드려요"), false) }
            if invited.isEmpty { return (tr("친구를 초대해 보세요"), true) }
            if invited.contains(where: \.hasAccepted) { return (tr("수락한 친구가 있어요. 팀원을 골라 주세요"), true) }
            if invited.allSatisfy(\.hasDeclined) { return (tr("다른 친구를 초대해 보세요"), true) }
            return (tr("친구 답장을 기다리고 있어요"), false)
        }
        if let room = match.room {
            if room.closed == nil, room.planStep == .choosing, room.awaitsMe { return (tr("방이 열렸어요. 뭐 할지 정해요"), true) }
            // 만남을 마쳤거나 약속한 날이 지났으면 방을 정리할 일이 남아 있다.
            return (room.shortStatus, room.closed == nil && (room.awaitsMe || [.done, .missedDay].contains(room.planStep)))
        }
        if match.missed { return (tr("이번엔 이어지지 않았어요. 다음 팀을 찾고 있어요"), false) }
        if let round = match.round {
            if round.teams.isEmpty { return (tr("아직 딱 맞는 팀이 없어요. 계속 찾고 있어요"), false) }
            return myPicksText
        }
        if plan != nil { return (tr("맞는 팀을 찾고 있어요"), false) }
        return (team == nil ? tr("팀 이름을 정해 주세요") : tr("약속을 올려 주세요"), true)
    }

    private var myPicksText: (text: String, needsMe: Bool) {
        match.myPicks == nil ? (tr("후보 팀이 도착했어요"), true) : (tr("투표 결과를 기다리고 있어요"), false)
    }
}

// MARK: - 알림 안내

/// 알림을 아직 켜지 않은 사람에게 다시 권한다. 켜져 있으면 아무것도 보이지 않는다.
/// 가입 때 한 번 묻고 끝나면, 그때 거절한 사람은 후보 도착이나 매칭을 놓친다.
struct AlertsNudge: View {
    @Binding var status: UNAuthorizationStatus?
    @Environment(\.openURL) private var openURL

    var body: some View {
        Group {
            if status == .notDetermined || status == .denied {
                HStack(spacing: 12) {
                    Image(systemName: "bell.badge")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(ReelBrand.accent)
                        .frame(width: 44, height: 44)
                        .accessibilityHidden(true)
                    Text(tr("알림을 켜면 후보 팀이 도착했을 때 바로 알 수 있어요."))
                        .font(.footnote.weight(.medium))
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button(action: turnOn) {
                        Text(status == .denied ? tr("설정 열기") : tr("켜기"))
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 14)
                            .frame(minHeight: 44)
                            .contentShape(Capsule())
                            .onboardingGlass(in: Capsule(), selected: true)
                    }
                    .buttonStyle(TapStyle())
                    .accessibilityIdentifier("foundation-home-alerts-enable")
                }
                .padding(.leading, 6)
                .padding(.trailing, 12)
                .padding(.vertical, 10)
                .background(ReelBrand.accent.opacity(0.1), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                .transition(.opacity)
            }
        }
        .animation(.rState, value: status)
    }

    private func turnOn() {
        if status == .denied {
            if let settings = URL(string: UIApplication.openSettingsURLString) { openURL(settings) }
            return
        }
        Task {
            _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
            status = await Self.read()
        }
    }

    static func read() async -> UNAuthorizationStatus {
        await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }
}
