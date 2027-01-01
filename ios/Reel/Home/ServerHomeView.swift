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
        .tint(ReelBrand.accent)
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
            VStack(spacing: 0) {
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
                        HStack {
                            Image(systemName: "shield")
                            Text(tr("안전 · 차단·신고")).foregroundStyle(.primary)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .foregroundStyle(.secondary)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("foundation-restricted-safety")
                }
                NavigationLink {
                    ServerRestrictedPlansView(store: store,
                                              safetyStore: safetyStore)
                } label: {
                    HStack {
                        Image(systemName: "calendar.badge.minus")
                        Text(tr("내 계획")).foregroundStyle(.primary)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("foundation-restricted-plans")
                NavigationLink {
                    ServerRestrictedApplicationsView(store: store)
                } label: {
                    HStack {
                        Image(systemName: "calendar.badge.clock")
                        Text(tr("내 약속 목록")).foregroundStyle(.primary)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("foundation-restricted-applications")
                ServerInboxView(store: store, safetyStore: safetyStore,
                                onWithdraw: onWithdraw,
                                onSignOut: onSignOut)
            }
            .background(ReelBrand.background.ignoresSafeArea())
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
        FormationScreen {
            if let applications = section.value {
                if section.failure != nil {
                    failureRow {
                        Task { await store.planFlow.refreshMyApplications() }
                    }
                }
                if applications.isEmpty {
                    ContentUnavailableView {
                        Label(tr("기존 약속이 없어요"), systemImage: "tray")
                    }
                }
                ForEach(applications) { application in
                    NavigationLink {
                        ServerApplicationInboxView(
                            store: store, applicationId: application.id)
                    } label: {
                        HStack(spacing: 14) {
                            VStack(alignment: .leading, spacing: 3) {
                                if !application.opponentTeamName.isEmpty {
                                    Text(application.opponentTeamName)
                                        .font(.headline).lineLimit(1)
                                }
                                if let snapshot = application.snapshot {
                                    Text(verbatim: snapshot.activityTitles
                                        .joined(separator: " · ") + " · "
                                        + PlanFormat.range(snapshot.startsAt,
                                                           snapshot.endsAt))
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                            Spacer(minLength: 0)
                            PlanStatusPill(
                                text: application.status.label,
                                emphasized: application.status == .confirmed
                                    || application.status == .paymentPending)
                        }
                        .padding(16)
                        .contentShape(RoundedRectangle(
                            cornerRadius: 24, style: .continuous))
                        .foregroundStyle(.primary)
                        .background(Color.primary.opacity(0.05),
                                    in: RoundedRectangle(
                                        cornerRadius: 24,
                                        style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier(
                        "foundation-restricted-application-row")
                }
            } else if section.failure != nil {
                ContentUnavailableView {
                    Label(tr("약속을 불러오지 못했어요"),
                          systemImage: "wifi.exclamationmark")
                } description: {
                    Text(tr("연결을 확인하고 다시 시도해 주세요."))
                } actions: {
                    Button(tr("다시 시도")) {
                        Task { await store.planFlow.refreshMyApplications() }
                    }
                    .buttonStyle(.bordered)
                }
            } else {
                ProgressView().frame(maxWidth: .infinity)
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
        FormationScreen {
            if let notice {
                OnboardingCaption(text: notice, isWarning: true)
            }
            Text(tr("공개 중인 내 계획을 멈추거나 종료할 수 있어요. 새 계획은 만들 수 없어요."))
                .font(.footnote).foregroundStyle(.secondary)
            ForEach(teamIds, id: \.self) { teamId in
                planSection(teamId: teamId)
            }
            if teamIds.isEmpty {
                ContentUnavailableView {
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
                            .foregroundStyle(.secondary)
                        HStack(spacing: 16) {
                            if plan.status == .published
                                || plan.publishRequested {
                                WaitAction(
                                    symbol: "",
                                    title: tr("공개 멈추기")) {
                                    Task { await pause(plan) }
                                }
                                .disabled(store.planFlow.isBusy(
                                    PlanFlowStore.Slot
                                        .pausePlan(plan.id)))
                                .accessibilityIdentifier(
                                    "foundation-restricted-plan-pause")
                            }
                            WaitAction(
                                symbol: "",
                                title: tr("계획 종료하기")) {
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
            ProgressView().frame(maxWidth: .infinity)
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
            ScrollView {
                VStack(spacing: 14) {
                    if let notice { OnboardingCaption(text: notice, isWarning: true) }
                    if store.hasPartialFailure, store.hasLoadedOnce {
                        failureBanner
                    }
                    if store.isInitialLoading {
                        ProgressView()
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 40)
                            .accessibilityIdentifier("foundation-home-loading")
                        OnboardingCaption(text: tr("내 팀을 불러오고 있어요"))
                    } else if !store.hasLoadedOnce, store.hasPartialFailure {
                        ContentUnavailableView {
                            Label(tr("불러오지 못했어요"), systemImage: "wifi.exclamationmark")
                        } description: {
                            Text(tr("연결을 확인하고 다시 시도해 주세요."))
                        } actions: {
                            Button(tr("다시 시도")) { Task { await store.refresh() } }
                                .buttonStyle(.bordered)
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
                                ServerTeamRow(team: team, me: myPhoto,
                                              partnerPhoto: store.photo(for: team.partnerSummary)
                                                  .flatMap(UIImage.init(data:)))
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("foundation-home-team-row")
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
                                WaitAction(symbol: "", title: tr("다시 시도")) {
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
                .frame(maxWidth: 520)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity)
            }
            .background(ReelBrand.background.ignoresSafeArea())
            .navigationTitle(tr("내 팀"))
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    NavigationLink {
                        ServerInboxView(store: store, myPhoto: myPhoto)
                    } label: {
                        Image(systemName: "bell")
                            .overlay(alignment: .topTrailing) {
                                if store.unreadCount > 0 {
                                    Circle()
                                        .fill(ReelBrand.accent)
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
            .refreshable {
                await store.refresh()
                await store.flow.refreshWaiting()
            }
        }
        .announcesWarning(notice)
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task {
                    await store.refresh()
                    await store.flow.refreshWaiting()
                }
            }
        }
    }

    private var failureBanner: some View {
        HStack(spacing: 8) {
            OnboardingCaption(text: tr("일부 정보를 불러오지 못했어요."), isWarning: true)
            WaitAction(symbol: "", title: tr("다시 시도")) {
                Task { await store.refresh() }
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 10) {
            FacePair(size: 56) { TeamFace(photo: myPhoto, size: $0) } front: { size in
                Image(systemName: "questionmark")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.tertiary)
                    .frame(width: size, height: size)
                    .background(Color.primary.opacity(0.08), in: Circle())
                    .accessibilityHidden(true)
            }
            Text(tr("아직 팀이 없어요")).font(.headline)
            Text(tr("친구를 초대하면 여기에 팀이 보여요."))
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("foundation-home-empty")
    }

    private var addTeamCard: some View {
        NavigationLink {
            ServerInviteCreateView(store: store)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "plus")
                    .font(.body.weight(.bold))
                    .frame(width: 44, height: 44)
                    .background(Color.primary.opacity(0.07), in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text(tr("새 팀 만들기")).font(.headline)
                    Text(tr("다른 친구와도 팀을 할 수 있어요. 팀은 \(store.teamLimit)개까지예요."))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
            }
            .padding(16)
            .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.12),
                                  style: StrokeStyle(lineWidth: 1, dash: [5, 5]))
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(.primary)
        .accessibilityIdentifier("foundation-home-new-team")
    }
}

extension ServerTeamsTab {
    /// Sprint 3 entries: Friendship list (S3-B) and Group
    /// list (S3-D). Interest/After entry lives on the
    /// Meeting screen; the inbox bell routes every kind.
    private var relationshipCard: some View {
        VStack(spacing: 0) {
            NavigationLink {
                FriendshipListEntryView(home: store)
            } label: {
                entryRow(symbol: "person.2",
                         title: tr("친구"),
                         subtitle: tr("애프터로 이어진 친구와 대화해요."))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("foundation-home-friendship")
            Divider()
            NavigationLink {
                ServerGroupListView(flow: store.groupFlow, home: store)
            } label: {
                entryRow(symbol: "person.3",
                         title: tr("우리 그룹"),
                         subtitle: tr("미팅 뒤 네 명의 그룹 유지와 다시 만나기를 정해요."))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("foundation-home-group")
        }
        .padding(.horizontal, 16)
        .background(Color.primary.opacity(0.05),
                    in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }

    private func entryRow(symbol: String, title: String,
                          subtitle: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .frame(width: 44, height: 44)
                .background(Color.primary.opacity(0.07), in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(subtitle)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 12)
        .contentShape(Rectangle())
        .foregroundStyle(.primary)
    }
}

private struct ServerTeamRow: View {
    let team: FormationMyTeam
    let me: UIImage?
    let partnerPhoto: UIImage?

    private var title: String {
        if let nickname = team.partnerSummary.nickname, !nickname.isEmpty {
            return tr("\(nickname) 님과의 팀")
        }
        return tr("내 팀")
    }

    private var status: (text: String, needsMe: Bool) {
        switch team.conditionState {
        case .none: (tr("약속 조건을 정해 주세요"), true)
        case .awaitingPeer: (tr("조건 승인을 기다리고 있어요"), false)
        case .approved: (tr("약속 조건이 정해졌어요"), false)
        case .rejected: (tr("약속 조건을 다시 정해 주세요"), true)
        case .unknown: (tr("팀이 이어졌어요"), false)
        }
    }

    var body: some View {
            HStack(spacing: 14) {
                FacePair(size: 56) { TeamFace(photo: me, size: $0) } front: { size in
                    TeamFace(photo: partnerPhoto, size: size)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.headline).lineLimit(1)
                    Text(status.text)
                        .font(.subheadline.weight(status.needsMe ? .semibold : .regular))
                        .foregroundStyle(status.needsMe ? AnyShapeStyle(ReelBrand.accent)
                                         : AnyShapeStyle(.secondary))
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(16)
            .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .foregroundStyle(.primary)
        .background(Color.primary.opacity(0.05),
                    in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

private struct ServerWaitingRow: View {
    @Bindable var store: FormationHomeStore
    let acceptance: FormationWaitingAcceptance

    var body: some View {
        HStack(spacing: 14) {
            TeamFace(photo: store.flow.photo(for: acceptance.counterpartyProfileSummary)
                .flatMap(UIImage.init(data:)), size: 56)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline).lineLimit(1)
                Text(status).font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .foregroundStyle(.primary)
        .background(Color.primary.opacity(0.05),
                    in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private var title: String {
        if let nickname = acceptance.counterpartyProfileSummary.nickname,
           !nickname.isEmpty {
            return tr("\(nickname) 님의 초대")
        }
        return tr("받은 초대")
    }

    // The server projection contains live waits only.
    private var status: String { tr("선택을 기다리고 있어요") }
}

private struct ServerBatchRow: View {
    let batch: FormationInviteBatch

    private var status: String {
        if batch.waitingAcceptancesCount > 0 {
            return tr("수락한 친구가 있어요. 팀원을 골라 주세요")
        }
        return tr("친구 답장을 기다리고 있어요")
    }

    var body: some View {
            HStack(spacing: 14) {
                FacePair(size: 56) { TeamFace(photo: nil, size: $0) } front: { size in
                    Image(systemName: "questionmark")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.tertiary)
                        .frame(width: size, height: size)
                        .background(Color.primary.opacity(0.08), in: Circle())
                        .accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(tr("보낸 초대")).font(.headline).lineLimit(1)
                    Text(status)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(16)
            .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .foregroundStyle(.primary)
        .background(Color.primary.opacity(0.05),
                    in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .accessibilityElement(children: .combine)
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
    @State private var destination: InboxEvent?
    @State private var notice: String?

    init(store: FormationHomeStore, myPhoto: UIImage?) {
        self.store = store
        self.myPhoto = myPhoto
        restrictedSafety = nil
    }

    init(store: FormationHomeStore, safetyStore: RestrictedSafetyStore?,
         onWithdraw: @escaping () -> Void, onSignOut: @escaping () -> Void) {
        self.store = store
        myPhoto = nil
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
            InboxView(service: store.inboxService, onSelect: { event in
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
                ContentUnavailableView(tr("더 이상 이용할 수 없어요"),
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
                Section {
                    HStack(spacing: 14) {
                        TeamFace(photo: myPhoto, size: 60)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(profile?.nickname ?? tr("나"))
                                .font(.title3.weight(.bold))
                                .foregroundStyle(.primary)
                            if let region = profile?.region {
                                Text(region).font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 4)
                    .accessibilityElement(children: .combine)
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
                        .tint(ReelBrand.accent)
                        .accessibilityIdentifier("foundation-me-disclosure")
                    if hasUnconfirmedDisclosure {
                        Text(tr("이전 공개 설정의 결과를 확인하지 못했어요. 먼저 확인해 주세요."))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        Button(tr("이전 공개 설정 확인")) { onConfirmDisclosure() }
                    }
                    if profile?.candidatePhotoDisclosure == false {
                        Text(tr("꺼져 있으면 상대 팀 탐색과 미팅 신청을 할 수 없어요. 팀원과 초대 관계에서는 그대로 보여요."))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    Text(capability?.matchingEligible == true
                         ? tr("서버 매칭 자격을 갖췄어요")
                         : tr("본인인증과 얼굴 확인을 마치면 매칭할 수 있어요"))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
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
                    Button(tr("탈퇴 요청"), role: .destructive) { asksWithdraw = true }
                }
            }
            .navigationTitle(tr("나"))
            .scrollContentBackground(.hidden)
            .background(ReelBrand.background.ignoresSafeArea())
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
