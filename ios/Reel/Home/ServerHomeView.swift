import SwiftUI

// Server-backed Home (R2-E-1a, invitation/team wiring R2-E-1b).
// Visual structure mirrors the existing SwiftUI Home
// (HomeView/NoticesView/MeView): same tabs, card radius, spacing,
// FacePair avatars, notice grouping and typography. Data comes only
// from FormationHomeStore server projections; Demo state is isolated
// in AppStore and never reaches this view. Condition entry is in
// the team detail; the Me tab carries the own block/report lists.

struct ServerHomeView: View {
    @Bindable var store: FormationHomeStore
    let profile: FoundationProfile?
    let capability: IdentityCapability?
    let myPhoto: UIImage?
    let onEditProfile: () -> Void
    let onToggleDisclosure: (Bool) -> Void
    var hasUnconfirmedDisclosure = false
    var onConfirmDisclosure: () -> Void = {}
    let onSignOut: () -> Void
    let onWithdraw: () -> Void
    /// Deep-link invite token queued before Home was ready; consumed
    /// once by the respond sheet, never persisted.
    var pendingInviteToken: String?
    var onConsumePendingInvite: () -> Void = {}
    /// OD-S4-06: present only with a restricted-existing store;
    /// the single safety-mutation surface (block/report/leave).
    var safetyStore: RestrictedSafetyStore?
    @State private var tab = 0
    @State private var respondToken: InviteTokenRoute?

    var body: some View {
        TabView(selection: $tab) {
            if store.isRestrictedExisting {
                ServerRestrictedTab(store: store, safetyStore: safetyStore,
                                    onSignOut: onSignOut,
                                    onWithdraw: onWithdraw)
                    .tint(.primary)
                    .tabItem { Label(tr("약속"), systemImage: "calendar") }
                    .tag(0)
            } else {
                ServerTeamsTab(store: store, myPhoto: myPhoto)
                    .tint(.primary)
                    .tabItem { Label(tr("팀"), systemImage: "person.2.fill") }
                    .tag(0)
            }
            ServerMeTab(store: store, profile: profile, capability: capability,
                        myPhoto: myPhoto, onEditProfile: onEditProfile,
                        onToggleDisclosure: onToggleDisclosure,
                        hasUnconfirmedDisclosure: hasUnconfirmedDisclosure,
                        onConfirmDisclosure: onConfirmDisclosure,
                        onSignOut: onSignOut, onWithdraw: onWithdraw,
                        safetyStore: safetyStore)
                .tint(.primary)
                .tabItem { Label(tr("나"), systemImage: "person.crop.circle.fill") }
                .tag(1)
        }
        .modifier(ReadableTabs())
        .task {
            await store.refresh()
            // OD-S4-06: waiting/invite formation stays closed while
            // restricted; never call those RPCs from this surface.
            if !store.isRestrictedExisting {
                await store.flow.refreshWaiting()
            }
            if let pendingInviteToken, !store.isRestrictedExisting {
                respondToken = InviteTokenRoute(token: pendingInviteToken)
                onConsumePendingInvite()
            }
        }
        .onChange(of: pendingInviteToken) { _, token in
            if let token, !store.isRestrictedExisting {
                respondToken = InviteTokenRoute(token: token)
                onConsumePendingInvite()
            }
        }
        .sheet(item: $respondToken) { route in
            NavigationStack {
                ServerInviteRespondView(store: store, token: route.token)
            }
        }
    }
}



/// 아래 막대의 유리는 뒤로 지나가는 칸이 밝으면 밝아지고 어두우면 어두워진다. 고른 탭도 막대의 밝기를 따라 까맣거나 희게 한다.
private struct ReadableTabs: ViewModifier {
    init() {
        let look = UITabBarAppearance()
        look.configureWithDefaultBackground()
        for layout in [look.stackedLayoutAppearance, look.inlineLayoutAppearance, look.compactInlineLayoutAppearance] {
            layout.selected.iconColor = .label
            layout.selected.titleTextAttributes = [.foregroundColor: UIColor.label]
        }
        UITabBar.appearance().standardAppearance = look
        UITabBar.appearance().scrollEdgeAppearance = look
    }

    /// 목록을 내리면 막대가 작아지고, 올리면 돌아온다.
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) { content.tabBarMinimizeBehavior(.onScrollDown) } else { content }
    }
}

// MARK: - 제한 계정 기존 약속 탭 (OD-S4-06)

/// Inbox-first surface for a restricted account: existing
/// appointment/finance notices route to their screens, new
/// matching formation entry points do not exist here, and the
/// safety surface stays reachable for block/report/leave.
private struct ServerRestrictedTab: View {
    @Bindable var store: FormationHomeStore
    let safetyStore: RestrictedSafetyStore?
    let onSignOut: () -> Void
    let onWithdraw: () -> Void
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        NavigationStack {
            VStack(spacing: VibePageMetrics.gap) {
                OnboardingCaption(
                    text: tr("계정 이용이 제한돼 새 미팅은 만들 수 없어요. 기존 약속과 환불·정산은 그대로 이용할 수 있어요."),
                    isWarning: true)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .accessibilityIdentifier("foundation-restricted-banner")
                if let safetyStore {
                    NavigationLink {
                        RestrictedSafetyView(
                            store: safetyStore,
                            accountState: "restricted",
                            onWithdraw: onWithdraw,
                            onSignOut: onSignOut)
                    } label: {
                        TextTile(title: tr("계정 제한 안내 · 차단·신고"))
                    }
                    .buttonStyle(TapStyle(scale: 0.98, bounce: 0))
                    .padding(.horizontal, VibePageMetrics.edge)
                    .accessibilityIdentifier("foundation-restricted-safety")
                }
                NavigationLink {
                    ServerRestrictedPlansView(store: store,
                                              safetyStore: safetyStore)
                } label: {
                    TextTile(title: tr("내 계획"))
                }
                .buttonStyle(TapStyle(scale: 0.98, bounce: 0))
                .padding(.horizontal, VibePageMetrics.edge)
                .accessibilityIdentifier("foundation-restricted-plans")
                NavigationLink {
                    ServerRestrictedApplicationsView(store: store)
                } label: {
                    TextTile(title: tr("내 약속 목록"))
                }
                .buttonStyle(TapStyle(scale: 0.98, bounce: 0))
                .padding(.horizontal, VibePageMetrics.edge)
                .accessibilityIdentifier("foundation-restricted-applications")
                ServerInboxView(store: store, safetyStore: safetyStore,
                                onWithdraw: onWithdraw,
                                onSignOut: onSignOut)
            }
            .modifier(ServerGround(tone: .calm))
            .navigationTitle(tr("기존 약속"))
            .refreshable { await store.refresh() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task { await store.refresh() }
            }
        }
    }
}

/// OD-S4-06 fallback entry: confirmed obligations stay
/// reachable even when their inbox notice was read, revoked,
/// relation-filtered, or pushed past the inbox page cap.
private struct ServerRestrictedApplicationsView: View {
    @Bindable var store: FormationHomeStore
    @Environment(\.scenePhase) private var scenePhase

    private var section: PlanFlowStore.Section<[ApplicationSummary]> {
        store.planFlow.myApplications
    }

    var body: some View {
        FormationScreen(tone: .calm) {
            if let applications = section.value {
                if section.failure != nil {
                    failureRow {
                        Task { await store.planFlow.refreshMyApplications() }
                    }
                }
                if applications.isEmpty {
                    ServerNotice {
                        Label(tr("기존 약속이 없어요"), systemImage: "tray")
                    }
                }
                ForEach(applications) { application in
                    NavigationLink {
                        ServerApplicationInboxView(
                            store: store, applicationId: application.id)
                    } label: {
                        ServerCard(word: application.snapshot?.startsAt.bigWhen ?? (application.status.isEnded || application.status == .completed ? poster("끝났어요") : poster("약속")),
                                   title: application.opponentTeamName,
                                   detail: application.snapshot.map {
                                       [PlanFormat.range($0.startsAt, $0.endsAt),
                                        TermsSnapshot.titles($0.activityTitles).dotted()]
                                           .joined(separator: "\n")
                                   } ?? "",
                                   pill: application.status.label)
                    }
                    .buttonStyle(TapStyle(scale: 0.98, bounce: 0))
                    .accessibilityIdentifier(
                        "foundation-restricted-application-row")
                }
            } else if section.failure != nil {
                ServerNotice {
                    Label(tr("약속을 불러오지 못했어요"),
                          systemImage: "wifi.exclamationmark")
                } description: {
                    Text(tr("연결을 확인하고 다시 시도해 주세요."))
                } actions: {
                    Button(tr("다시 시도")) {
                        Task { await store.planFlow.refreshMyApplications() }
                    }
                    .buttonStyle(ServerPill())
                }
            } else {
                ProgressView().tint(.white).frame(maxWidth: .infinity)
                    .padding(.vertical, 40)
            }
        }
        .navigationTitle(tr("내 약속 목록"))
        .task { await store.planFlow.refreshMyApplications() }
        .refreshable { await store.planFlow.refreshMyApplications() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task { await store.planFlow.refreshMyApplications() }
            }
        }
    }
}


/// Q10 exit surface: a restricted account may pause/close its
/// own existing Plans. Team ids come from the safety projection
/// (my_teams stays formation-gated); plan reads use the
/// existing-appointment gate and mutations reuse the normal
/// journal slots. Create/update/publish/approve entry points do
/// not exist here.
private struct ServerRestrictedPlansView: View {
    @Bindable var store: FormationHomeStore
    let safetyStore: RestrictedSafetyStore?
    @State private var notice: String?
    @State private var closing: PlanSummary?

    private var teamIds: [UUID] {
        (safetyStore?.targets ?? []).map(\.teamId)
    }

    var body: some View {
        FormationScreen(tone: .calm) {
            if let notice {
                OnboardingCaption(text: notice, isWarning: true)
            }
            Text(tr("공개 중인 내 계획을 멈추거나 종료할 수 있어요. 새 계획은 만들 수 없어요."))
                .font(.footnote).foregroundStyle(.vibeSoft)
            ForEach(teamIds, id: \.self) { teamId in
                planSection(teamId: teamId)
            }
            if teamIds.isEmpty {
                ServerNotice {
                    Label(tr("내 계획이 없어요"),
                          systemImage: "calendar.badge.minus")
                }
            }
        }
        .navigationTitle(tr("내 계획"))
        .task { await refresh() }
        .refreshable { await refresh() }
        .confirmationDialog(
            tr("계획을 종료할까요?"),
            isPresented: Binding(
                get: { closing != nil },
                set: { if !$0 { closing = nil } }),
            titleVisibility: .visible
        ) {
            Button(tr("계획 종료하기"), role: .destructive) {
                if let plan = closing {
                    Task { await close(plan) }
                }
                closing = nil
            }
            Button(tr("취소"), role: .cancel) { closing = nil }
        } message: {
            Text(tr("종료하면 진행 중인 신청도 함께 종료돼요. 이미 낸 방지금은 환불돼요."))
        }
    }

    @ViewBuilder
    private func planSection(teamId: UUID) -> some View {
        let section = store.planFlow.planLists[teamId]
        if let plans = section?.value?.plans {
            ForEach(plans.filter { $0.status != .closed }) { plan in
                formationCard {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(plan.activityTitles
                                .joined(separator: " · "))
                                .font(.headline)
                            Spacer()
                            PlanStatusPill(
                                text: plan.status.label,
                                emphasized: plan.status == .published)
                        }
                        Text(verbatim: PlanFormat.range(
                            plan.startsAt, plan.endsAt))
                            .font(.subheadline)
                            .foregroundStyle(.vibeSoft)
                        HStack(spacing: 16) {
                            if plan.status == .published
                                || plan.publishRequested {
                                ServerAction(title: tr("공개 멈추기"), kind: .small) {
                                    Task { await pause(plan) }
                                }
                                .disabled(store.planFlow.isBusy(
                                    PlanFlowStore.Slot
                                        .pausePlan(plan.id)))
                                .accessibilityIdentifier(
                                    "foundation-restricted-plan-pause")
                            }
                            ServerAction(title: tr("계획 종료하기"), kind: .small) {
                                closing = plan
                            }
                            .disabled(store.planFlow.isBusy(
                                PlanFlowStore.Slot.closePlan(plan.id)))
                            .accessibilityIdentifier(
                                "foundation-restricted-plan-close")
                        }
                    }
                }
            }
        } else if section?.failure != nil {
            failureRow { Task { await refresh() } }
        } else {
            ProgressView().tint(.white).frame(maxWidth: .infinity)
                .padding(.vertical, 24)
        }
    }

    private func refresh() async {
        await safetyStore?.refresh()
        for teamId in teamIds {
            await store.planFlow.refreshPlans(teamId: teamId)
        }
    }

    private func pause(_ plan: PlanSummary) async {
        notice = nil
        do {
            _ = try await store.planFlow.pausePlan(plan)
            await refresh()
        } catch let failure as FormationFailure {
            notice = failure.userMessage
        } catch { notice = FormationFailure.generic.userMessage }
    }

    private func close(_ plan: PlanSummary) async {
        notice = nil
        do {
            _ = try await store.planFlow.closePlan(plan)
            await refresh()
        } catch let failure as FormationFailure {
            notice = failure.userMessage
        } catch { notice = FormationFailure.generic.userMessage }
    }
}

// MARK: - 팀 탭

private struct ServerTeamsTab: View {
    @Bindable var store: FormationHomeStore
    let myPhoto: UIImage?
    @Environment(\.scenePhase) private var scenePhase
    @State private var notice: String?

    var body: some View {
        NavigationStack {
            FormationScreen(tone: .blue) {
                Group {
                    if let notice { OnboardingCaption(text: notice, isWarning: true) }
                    if store.hasPartialFailure, store.hasLoadedOnce {
                        failureBanner
                    }
                    if store.isInitialLoading {
                        ProgressView().tint(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 40)
                            .accessibilityIdentifier("foundation-home-loading")
                        OnboardingCaption(text: tr("내 팀을 불러오고 있어요"))
                    } else if !store.hasLoadedOnce, store.hasPartialFailure {
                        ServerNotice {
                            Label(tr("불러오지 못했어요"), systemImage: "wifi.exclamationmark")
                        } description: {
                            Text(tr("연결을 확인하고 다시 시도해 주세요."))
                        } actions: {
                            Button(tr("다시 시도")) { Task { await store.refresh() } }
                                .buttonStyle(ServerPill())
                                .accessibilityIdentifier("foundation-home-retry")
                        }
                    } else {
                        if store.isEmpty {
                            emptyState
                        }
                        ForEach(store.activeTeams) { team in
                            NavigationLink {
                                ServerTeamDetailView(store: store, teamId: team.teamId,
                                                     myPhoto: myPhoto)
                            } label: {
                                ServerTeamRow(team: team, plans: store.planFlow.planList(teamId: team.teamId),
                                              partnerPhoto: store.photo(for: team.partnerSummary)
                                                  .flatMap(UIImage.init(data:)))
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("foundation-home-team-row")
                            .task(id: team.teamId) {
                                await store.planFlow.refreshPlans(teamId: team.teamId)
                            }
                        }
                        ForEach(store.flow.waitingAcceptances) { acceptance in
                            NavigationLink {
                                ServerWaitingView(store: store, acceptance: acceptance)
                            } label: {
                                ServerWaitingRow(store: store, acceptance: acceptance)
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("foundation-home-waiting-row")
                        }
                        if store.flow.waitingFailure != nil {
                            // Transient failure: the last server
                            // projection stays visible above; never
                            // an empty or gap state in its place.
                            HStack(spacing: 8) {
                                OnboardingCaption(
                                    text: tr("선택 대기 상태를 불러오지 못했어요."),
                                    isWarning: true)
                                ServerAction(title: tr("다시 시도")) {
                                    Task { await store.flow.refreshWaiting() }
                                }
                            }
                        }
                        ForEach(store.openBatches) { batch in
                            NavigationLink {
                                ServerBatchView(store: store, batchId: batch.inviteBatchId)
                            } label: {
                                ServerBatchRow(batch: batch)
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("foundation-home-batch-row")
                        }
                        // The invite surface stays reachable at the
                        // team limit: issuing invites and responding
                        // to a received link are contract-permitted
                        // there (the server returns limitWarning),
                        // and an unconfirmed create/send intent
                        // needs its same-key retry entry. Only
                        // choosing a teammate is gated by the limit.
                        addTeamCard
                        relationshipCard
                        if !store.canAddTeam, store.teams.hasLoaded {
                            OnboardingCaption(text: tr("팀은 \(store.teamLimit)개까지 만들 수 있어요."))
                        }
                    }
                }
            }
            .navigationTitle(tr("내 팀"))
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { Task { await refresh() } } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .accessibilityLabel(tr("내 팀 새로고침"))
                    .accessibilityIdentifier("foundation-home-refresh")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink {
                        ServerInboxView(store: store, myPhoto: myPhoto)
                    } label: {
                        Image(systemName: "bell")
                            .overlay(alignment: .topTrailing) {
                                if store.unreadCount > 0 {
                                    Circle()
                                        .fill(.vibeInk)
                                        .frame(width: 9, height: 9)
                                        .offset(x: 3, y: -1)
                                        .transition(.scale.combined(with: .opacity))
                                }
                            }
                            .animation(.rState, value: store.unreadCount > 0)
                    }
                    .accessibilityLabel(tr("알림"))
                    .accessibilityValue(store.unreadCount > 0 ? tr("새 알림 \(store.unreadCount)개") : "")
                    .accessibilityIdentifier("foundation-home-inbox")
                }
            }
            .refreshable { await refresh() }
        }
        .announcesWarning(notice)
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task { await refresh() }
            }
        }
    }

    private func refresh() async {
        await store.refresh()
        await store.flow.refreshWaiting()
    }

    private var failureBanner: some View {
        failureRow { Task { await store.refresh() } }
    }

    private var emptyState: some View {
        ServerHead(word: poster("친구초대"), title: tr("아직 팀이 없어요"), detail: tr("친구를 초대하면 여기에 팀이 보여요."), height: 150)
            .padding(.vertical, 20)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("foundation-home-empty")
    }

    private var addTeamCard: some View {
        NavigationLink {
            ServerInviteCreateView(store: store)
        } label: {
            TextTile(title: tr("새 팀 만들기"), detail: tr("다른 친구와도 팀을 할 수 있어요. 팀은 \(store.teamLimit)개까지예요."), symbol: "plus")
        }
        .buttonStyle(TapStyle(scale: 0.98, bounce: 0))
        .accessibilityIdentifier("foundation-home-new-team")
    }
}

extension ServerTeamsTab {
    /// Sprint 3 entries: Friendship list (S3-B) and Group
    /// list (S3-D). Interest/After entry lives on the
    /// Meeting screen; the inbox bell routes every kind.
    private var relationshipCard: some View {
        HStack(alignment: .top, spacing: VibePageMetrics.gap) {
            NavigationLink {
                FriendshipListEntryView(home: store)
            } label: {
                entryTile(bigLabel("친구"), title: tr("친구"),
                          subtitle: tr("애프터로 이어진 친구와 대화해요."))
            }
            .buttonStyle(TapStyle(scale: 0.98, bounce: 0))
            .accessibilityIdentifier("foundation-home-friendship")
            NavigationLink {
                ServerGroupListView(flow: store.groupFlow, home: store)
            } label: {
                entryTile(bigLabel("그룹"), title: tr("우리 그룹"),
                          subtitle: tr("미팅 뒤 네 명의 그룹 유지와 다시 만나기를 정해요."))
            }
            .buttonStyle(TapStyle(scale: 0.98, bounce: 0))
            .accessibilityIdentifier("foundation-home-group")
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func entryTile(_ word: String, title: String,
                           subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            FitWord(word: word, limit: 7).frame(height: 62)
            Text(subtitle)
                .font(.footnote.weight(.medium))
                .foregroundStyle(.vibeSoft)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .serverTile()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title + ", " + subtitle)
    }
}

private struct ServerTeamRow: View {
    let team: FormationMyTeam
    let plans: PlanFlowStore.Section<TeamPlanList>
    let partnerPhoto: UIImage?

    private var nickname: String { team.partnerSummary.nickname ?? "" }
    private var title: String { nickname.isEmpty ? tr("내 팀") : tr("\(nickname) 님과의 팀") }


    private var status: (text: String, needsMe: Bool) {
        if plans.failure != nil { return (tr("약속을 불러오지 못했어요. 팀에서 다시 확인해 주세요."), false) }
        guard let list = plans.value else { return (tr("약속을 확인하고 있어요."), false) }
        let current = list.plans.filter { $0.status != .closed }
        let published = current.filter { $0.status == .published }.count
        if current.isEmpty { return (tr("새 약속을 만들어 보세요."), true) }
        return (tr("약속 \(current.count)개 · 공개 중 \(published)개"), false)
    }

    var body: some View {
        ServerCard(word: nickname.isEmpty ? poster("우리팀") : nickname.withFriend, title: title, detail: status.text, isLit: status.needsMe) {
            TeamFace(photo: partnerPhoto, size: 52)
        }
    }
}

private struct ServerWaitingRow: View {
    @Bindable var store: FormationHomeStore
    let acceptance: FormationWaitingAcceptance

    var body: some View {
        ServerCard(word: poster("초대"), title: title, detail: tr("선택을 기다리고 있어요"), isWaiting: true) {
            TeamFace(photo: store.flow.photo(for: acceptance.counterpartyProfileSummary)
                .flatMap(UIImage.init(data:)), size: 52)
        }
    }

    // The server projection contains live waits only.
    private var title: String {
        if let nickname = acceptance.counterpartyProfileSummary.nickname,
           !nickname.isEmpty {
            return tr("\(nickname) 님의 초대")
        }
        return tr("받은 초대")
    }
}

private struct ServerBatchRow: View {
    let batch: FormationInviteBatch

    var body: some View {
        let hasAnswer = batch.waitingAcceptancesCount > 0
        ServerCard(word: hasAnswer ? poster("골라줘요") : poster("아직은"), title: tr("보낸 초대"),
                   detail: hasAnswer ? tr("수락한 친구가 있어요. 팀원을 골라 주세요") : tr("친구 답장을 기다리고 있어요"),
                   isLit: hasAnswer, isWaiting: !hasAnswer)
    }
}

// MARK: - 알림함

/// S3-F: bell entry. S3-E InboxView with the server
/// inbox service injected; onSelect routes by kind.
/// Destination screens re-query and fail closed when the
/// relation ended; unknown kinds never navigate.
struct ServerInboxView: View {
    @Bindable var store: FormationHomeStore
    let myPhoto: UIImage?
    let restrictedSafety: RestrictedSafetyView?
    /// 제한 계정의 첫 탭 안에 놓였는지
    private let isTab: Bool
    @State private var destination: InboxEvent?
    @State private var notice: String?

    init(store: FormationHomeStore, myPhoto: UIImage?) {
        self.store = store
        self.myPhoto = myPhoto
        restrictedSafety = nil
        isTab = false
    }

    init(store: FormationHomeStore, safetyStore: RestrictedSafetyStore?,
         onWithdraw: @escaping () -> Void, onSignOut: @escaping () -> Void) {
        self.store = store
        myPhoto = nil
        isTab = true
        restrictedSafety = safetyStore.map {
            RestrictedSafetyView(store: $0, accountState: "restricted",
                                 onWithdraw: onWithdraw, onSignOut: onSignOut)
        }
    }

    func canNavigate(to kind: InboxKind) -> Bool {
        if case .unknown = kind { return false }
        guard store.isRestrictedExisting else { return true }
        // OD-S4-06: only existing appointments, finance and safety.
        switch kind {
        case .application, .consent, .reservation, .meeting,
             .question, .venue, .payment, .settlement, .reunion, .report:
            return true
        default:
            return false
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            if let notice {
                OnboardingCaption(text: notice, isWarning: true)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
            }
            InboxView(service: store.inboxService, title: isTab ? tr("기존 약속") : tr("알림"), note: isTab ? tr("기존 약속의 결제, 환불, 신고 소식이 여기에 모여요.") : nil, onSelect: { event in
                if canNavigate(to: event.destinationKind) {
                    notice = nil
                    destination = event
                } else {
                    notice = store.isRestrictedExisting
                        ? tr("제한 중에는 이용할 수 없는 알림이에요.")
                        : tr("더 이상 이용할 수 없는 알림이에요.")
                }
            }, onMarkRead: { event in
                store.noteInboxRead(eventId: event.eventId)
            })
        }
        .modifier(ServerGround(tone: store.isRestrictedExisting ? .calm : .navy))
        .navigationDestination(item: $destination) { event in
            switch event.destinationKind {
            case .team:
                ServerTeamDetailView(store: store, teamId: event.destinationId,
                                     myPhoto: myPhoto)
            case .invitationBatch:
                ServerBatchView(store: store, batchId: event.destinationId)
            case .invitation:
                ServerInviteRespondView(store: store,
                                        invitationId: event.destinationId)
            case .plan:
                ServerPlanInboxView(store: store, planId: event.destinationId)
            case .application, .consent, .reservation, .meeting,
                 .question, .venue, .payment, .settlement:
                ServerApplicationInboxView(store: store,
                                           applicationId: event.destinationId)
            case .interest, .after:
                RelationshipInterestEntryView(
                    home: store, applicationId: event.destinationId)
            case .group:
                ServerGroupInboxView(flow: store.groupFlow,
                                     groupId: event.destinationId,
                                     home: store)
            // The server projects authorized reunion finance and interaction
            // events here, including previously stored payment/settlement rows.
            case .reunion:
                ServerReunionInboxView(flow: store.groupFlow,
                                       proposalId: event.destinationId,
                                       home: store)
            case .report:
                if let restrictedSafety {
                    restrictedSafety
                } else {
                    ServerSafetyListsView(store: store)
                }
            case .unknown:
                ServerNotice(tr("더 이상 이용할 수 없어요"),
                                       systemImage: "bell.slash")
            }
        }
        .task { await store.refresh() }
    }
}


// MARK: - 나 탭

private struct ServerMeTab: View {
    @Bindable var store: FormationHomeStore
    let profile: FoundationProfile?
    let capability: IdentityCapability?
    let myPhoto: UIImage?
    let onEditProfile: () -> Void
    let onToggleDisclosure: (Bool) -> Void
    var hasUnconfirmedDisclosure = false
    var onConfirmDisclosure: () -> Void = {}
    let onSignOut: () -> Void
    let onWithdraw: () -> Void
    var safetyStore: RestrictedSafetyStore?
    @State private var asksSignOut = false
    @State private var asksWithdraw = false

    var body: some View {
        NavigationStack {
            List {
                Group {
                Section {
                    HStack(spacing: VibePageMetrics.gap) {
                        if myPhoto != nil { VibePhoto(image: myPhoto).frame(width: 112) }
                        VibeTile {
                            VStack(alignment: .leading, spacing: 9) {
                                FitWord(word: (profile?.nickname ?? tr("나")).posterName, limit: 6)
                                if let region = profile?.region {
                                    Text(region).font(.subheadline.weight(.semibold))
                                }
                            }
                            .padding(18)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .frame(height: 140)
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel([profile?.nickname ?? tr("나"), profile?.region].compactMap { $0 }.joined(separator: ", "))
                    if !store.isRestrictedExisting {
                        Button(tr("프로필 수정")) { onEditProfile() }
                            .foregroundStyle(.primary)
                    }
                }

                if !store.isRestrictedExisting {
                Section {
                    Toggle(tr("미팅 상대에게 프로필 사진 공개"),
                           isOn: Binding(get: { profile?.candidatePhotoDisclosure ?? false },
                                         set: onToggleDisclosure))
                        .serverTint()
                        .accessibilityIdentifier("foundation-me-disclosure")
                    if hasUnconfirmedDisclosure {
                        Text(tr("이전 공개 설정의 결과를 확인하지 못했어요. 먼저 확인해 주세요."))
                            .font(.footnote)
                            .foregroundStyle(.vibeSoft)
                        Button(tr("이전 공개 설정 확인")) { onConfirmDisclosure() }
                    }
                    if profile?.candidatePhotoDisclosure == false {
                        Text(tr("꺼져 있으면 상대 팀 탐색과 미팅 신청을 할 수 없어요. 팀원과 초대 관계에서는 그대로 보여요."))
                            .font(.footnote)
                            .foregroundStyle(.vibeSoft)
                    }
                    Text(capability?.matchingGuidance ?? tr("매칭 자격을 확인해 주세요."))
                        .font(.footnote)
                        .foregroundStyle(.vibeSoft)
                }
                }

                Section(tr("알림·지원")) {
                    Text(tr("알림 미리보기 설정과 고객지원은 아직 이용할 수 없어요."))
                        .font(.footnote)
                        .foregroundStyle(.vibeSoft)
                }

                Section(tr("안전")) {
                    if let safetyStore {
                        NavigationLink {
                            RestrictedSafetyView(
                                store: safetyStore,
                                accountState: "restricted",
                                onWithdraw: onWithdraw,
                                onSignOut: onSignOut)
                        } label: {
                            Text(tr("차단한 사람·내 신고")).foregroundStyle(.primary)
                        }
                    } else {
                        NavigationLink {
                            ServerSafetyListsView(store: store)
                        } label: {
                            Text(tr("차단한 사람·내 신고")).foregroundStyle(.primary)
                        }
                    }
                }

                Section {
                    Button(tr("로그아웃")) { asksSignOut = true }
                        .foregroundStyle(.primary)
                        .accessibilityIdentifier("foundation-me-logout")
                    // 색 바탕에서는 시스템의 빨간 글자가 읽히지 않는다. 되묻는 창에서 빨갛게 나온다.
                    Button(tr("탈퇴 요청")) { asksWithdraw = true }
                        .foregroundStyle(.primary)
                }
                }
                .listRowBackground(Tone.navy.row)
                .listRowSeparatorTint(.white.opacity(0.16))
            }
            .navigationTitle(tr("나"))
            .modifier(ServerGround(tone: .navy))
            .confirmationDialog(tr("로그아웃할까요?"), isPresented: $asksSignOut,
                                titleVisibility: .visible) {
                Button(tr("로그아웃"), role: .destructive) { onSignOut() }
                Button(tr("취소"), role: .cancel) {}
            }
            .confirmationDialog(tr("탈퇴를 요청할까요?"), isPresented: $asksWithdraw,
                                titleVisibility: .visible) {
                Button(tr("재인증하기"), role: .destructive) { onWithdraw() }
                Button(tr("취소"), role: .cancel) {}
            }
        }
    }
}
