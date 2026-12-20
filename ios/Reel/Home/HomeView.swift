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
    @State private var leaving: UUID?
    @State private var warning: String?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    AlertsNudge()
                    if let warning { OnboardingCaption(text: warning, isWarning: true) }
                    ForEach(Array(store.slots.enumerated()), id: \.element.id) { index, slot in
                        TeamRow(slot: slot, me: store.me.photo) {
                            store.active = index
                            store.showsHome = false
                        } onLeave: {
                            leaving = slot.id
                        }
                    }
                    if store.slots.count < AppStore.teamLimit {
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
            .alert(tr("이 팀을 그만둘까요?"), isPresented: Binding(get: { leaving != nil }, set: { if !$0 { leaving = nil } })) {
                Button(tr("그만두기"), role: .destructive) { leave() }
                Button(tr("취소"), role: .cancel) {}
            } message: {
                Text(tr("팀원에게도 알려요. 열려 있는 방과 올린 약속이 사라지고 되돌릴 수 없어요."))
            }
        }
    }

    private var archive: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(tr("다녀온 모임"))
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.top, 14)
                .padding(.leading, 6)
                .accessibilityAddTraits(.isHeader)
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
        if onboarding.path.last != .friend { onboarding.path.append(.friend) }
        store.showsHome = false
        store.phase = .signup
    }

    private func leave() {
        guard let id = leaving, let index = store.slots.firstIndex(where: { $0.id == id }) else { return }
        leaving = nil
        warning = nil
        // 아직 팀이 되지 않은 자리(초대만 보낸 상태)는 서버에 알릴 팀이 없다.
        let hasTeam = store.slots[index].inviter != nil
        Task {
            do {
                if hasTeam { try await store.meet.leaveTeam(id.uuidString) }
                guard let now = store.slots.firstIndex(where: { $0.id == id }) else { return }
                withAnimation(.rState) {
                    store.active = now
                    store.removeActiveTeam()
                }
            } catch {
                Haptic.warning()
                warning = error.meetMessage(tr("그만두지 못했어요. 다시 눌러 주세요."))
            }
        }
    }
}

/// 팀 한 줄: 두 사람의 얼굴, 팀 이름, 지금 어디까지 왔는지. 내가 할 일이 있으면 그 말이 강조색이다.
private struct TeamRow: View {
    let slot: TeamSlot
    let me: UIImage?
    let onOpen: () -> Void
    let onLeave: () -> Void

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

            Menu {
                Button(tr("팀 그만두기"), systemImage: "rectangle.portrait.and.arrow.right", role: .destructive, action: onLeave)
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
        .background(Color.primary.opacity(0.05), in: shape)
        .contentShape(shape)
    }

    @ViewBuilder private var faces: some View {
        if let mate = slot.inviter {
            HStack(spacing: -12) {
                TeamFace(photo: me, size: 44).overlay { Circle().strokeBorder(ReelBrand.background, lineWidth: 2) }.zIndex(1)
                TeamFace(photo: mate.photo, size: 44).overlay { Circle().strokeBorder(ReelBrand.background, lineWidth: 2) }
            }
        } else {
            HStack(spacing: -12) {
                TeamFace(photo: me, size: 44).overlay { Circle().strokeBorder(ReelBrand.background, lineWidth: 2) }.zIndex(1)
                Image(systemName: "questionmark")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.tertiary)
                    .frame(width: 44, height: 44)
                    .background(Color.primary.opacity(0.08), in: Circle())
                    .accessibilityHidden(true)
            }
        }
    }
}

extension TeamSlot {
    /// 목록에 보이는 이름: 팀 이름, 없으면 팀원 이름, 그것도 없으면 "새 팀".
    var title: String {
        if let name = team?.name, !name.isEmpty { return name }
        if let mate = inviter, !mate.name.isEmpty { return tr("\(mate.name) 님과의 팀") }
        return tr("새 팀")
    }

    /// 이 팀이 지금 어디까지 왔는지 한 줄. needsMe가 참이면 내가 할 일이 있다.
    var status: (text: String, needsMe: Bool) {
        if let invite = pendingInvite { return (tr("\(invite.name) 님이 팀원으로 초대했어요"), true) }
        guard inviter != nil else {
            if let invite = acceptedInvite { return (tr("\(invite.name) 님이 팀을 정하면 알려 드려요"), false) }
            if invited.isEmpty { return (tr("친구를 초대해 보세요"), true) }
            if invited.contains(where: \.hasAccepted) { return (tr("수락한 친구가 있어요. 팀원을 골라 주세요"), true) }
            if invited.allSatisfy(\.hasDeclined) { return (tr("다른 친구를 초대해 보세요"), true) }
            return (tr("친구 답장을 기다리고 있어요"), false)
        }
        if let room = match.room {
            if room.closed != nil { return (tr("방이 닫혔어요"), false) }
            guard let plan = room.plan else { return (tr("방이 열렸어요. 약속을 정해요"), true) }
            if room.isMeetingDone { return (tr("만남을 마쳤어요"), true) }
            let mine = MeetRoom.me
            if !plan.agreed.contains(mine) { return (tr("약속 제안이 왔어요"), true) }
            if plan.agreed.count < room.everyone.count { return (tr("약속 동의를 기다리고 있어요"), false) }
            if !plan.deposited.contains(mine) { return (tr("크레딧을 맡기면 약속이 확정돼요"), true) }
            if plan.deposited.count < room.everyone.count { return (tr("약속 확정을 기다리고 있어요"), false) }
            return (tr("\(plan.date.formatted(.dateTime.month().day().weekday(.abbreviated))) 약속이 확정됐어요"), Calendar.current.isDateInToday(plan.day))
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
/// 가입 때 한 번 묻고 끝나면, 그때 거절한 사람은 후보 도착이나 약속 확정을 놓친다.
struct AlertsNudge: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @State private var status: UNAuthorizationStatus?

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
                }
                .padding(.leading, 6)
                .padding(.trailing, 12)
                .padding(.vertical, 10)
                .background(ReelBrand.accent.opacity(0.1), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                .transition(.opacity)
            }
        }
        .animation(.rState, value: status)
        .task { await read() }
        .onChange(of: scenePhase) { if scenePhase == .active { Task { await read() } } }
    }

    private func turnOn() {
        if status == .denied {
            if let settings = URL(string: UIApplication.openSettingsURLString) { openURL(settings) }
            return
        }
        Task {
            _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge])
            await read()
        }
    }

    private func read() async {
        status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }
}
