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
    @State private var tab = 0
    @State private var respondToken: InviteTokenRoute?

    var body: some View {
        TabView(selection: $tab) {
            ServerTeamsTab(store: store, myPhoto: myPhoto)
                .tint(.primary)
                .tabItem { Label(tr("팀"), systemImage: "person.2.fill") }
                .tag(0)
            ServerMeTab(store: store, profile: profile, capability: capability,
                        myPhoto: myPhoto, onEditProfile: onEditProfile,
                        onToggleDisclosure: onToggleDisclosure,
                        hasUnconfirmedDisclosure: hasUnconfirmedDisclosure,
                        onConfirmDisclosure: onConfirmDisclosure,
                        onSignOut: onSignOut, onWithdraw: onWithdraw)
                .tint(.primary)
                .tabItem { Label(tr("나"), systemImage: "person.crop.circle.fill") }
                .tag(1)
        }
        .tint(ReelBrand.accent)
        .task {
            await store.refresh()
            await store.flow.refreshWaiting()
            if let pendingInviteToken {
                respondToken = InviteTokenRoute(token: pendingInviteToken)
                onConsumePendingInvite()
            }
        }
        .onChange(of: pendingInviteToken) { _, token in
            if let token {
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
                        OnboardingCaption(text: tr("내 팀을 불러오고 있어요"))
                    } else if !store.hasLoadedOnce, store.hasPartialFailure {
                        ContentUnavailableView {
                            Label(tr("불러오지 못했어요"), systemImage: "wifi.exclamationmark")
                        } description: {
                            Text(tr("연결을 확인하고 다시 시도해 주세요."))
                        } actions: {
                            Button(tr("다시 시도")) { Task { await store.refresh() } }
                                .buttonStyle(.bordered)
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
                        }
                        ForEach(store.flow.waitingAcceptances) { acceptance in
                            NavigationLink {
                                ServerWaitingView(store: store, acceptance: acceptance)
                            } label: {
                                ServerWaitingRow(store: store, acceptance: acceptance)
                            }
                            .buttonStyle(.plain)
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
            Divider()
            NavigationLink {
                ServerGroupListView(flow: store.groupFlow, home: store)
            } label: {
                entryRow(symbol: "person.3",
                         title: tr("우리 그룹"),
                         subtitle: tr("미팅 뒤 네 명의 그룹 유지와 다시 만나기를 정해요."))
            }
            .buttonStyle(.plain)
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
    var myPhoto: UIImage?
    @State private var destination: InboxEvent?

    var body: some View {
        InboxView(service: store.inboxService) { event in
            if case .unknown = event.destinationKind {
                // Unknown kinds never navigate.
            } else {
                destination = event
            }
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
            case .reunion:
                ServerReunionInboxView(flow: store.groupFlow,
                                       proposalId: event.destinationId,
                                       home: store)
            case .unknown:
                ContentUnavailableView(tr("더 이상 이용할 수 없어요"),
                                       systemImage: "bell.slash")
            }
        }
        .task { await store.refresh() }
    }
}


struct ServerNoticesView: View {
    @Bindable var store: FormationHomeStore
    var myPhoto: UIImage?
    @State private var notice: String?
    @State private var destination: FormationInboxEvent?

    var body: some View {
        content
            .navigationTitle(tr("알림"))
            .background(ReelBrand.background.ignoresSafeArea())
            .task { await store.refresh() }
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
                case .reunion:
                    ServerReunionInboxView(flow: store.groupFlow,
                                           proposalId: event.destinationId,
                                           home: store)
                case .unknown:
                    ContentUnavailableView(tr("더 이상 이용할 수 없어요"),
                                           systemImage: "bell.slash")
                }
            }
        // Leaving the screen marks nothing read; only tapping an event
        // sends the server read marking for that event ID.
    }

    @ViewBuilder private var content: some View {
        let events = store.inbox.value ?? []
        if events.isEmpty {
            if store.inbox.isLoading, !store.inbox.hasLoaded {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if store.inbox.failure != nil {
                ContentUnavailableView {
                    Label(tr("알림을 불러오지 못했어요"), systemImage: "wifi.exclamationmark")
                } description: {
                    Text(tr("연결을 확인하고 다시 시도해 주세요."))
                } actions: {
                    Button(tr("다시 시도")) { Task { await store.refresh() } }
                        .buttonStyle(.bordered)
                }
            } else {
                ContentUnavailableView {
                    Label(tr("아직 알림이 없어요"), systemImage: "bell")
                } description: {
                    Text(tr("친구가 초대에 답하면 여기에 모여요."))
                }
            }
        } else {
            List {
                if let notice {
                    Text(notice)
                        .font(.footnote)
                        .foregroundStyle(ReelBrand.warning)
                        .listRowBackground(Color.clear)
                }
                if store.inbox.failure != nil {
                    Text(tr("새 알림을 불러오지 못했어요. 아래로 당겨 다시 시도해 주세요."))
                        .font(.footnote)
                        .foregroundStyle(ReelBrand.warning)
                        .listRowBackground(Color.clear)
                }
                ForEach(sections, id: \.title) { section in
                    Section {
                        ForEach(section.events) { event in
                            ServerNoticeRow(event: event,
                                            canOpen: store.availability(of: event) == .available) {
                                open(event)
                            }
                            .listRowBackground(Color.primary.opacity(0.05))
                        }
                    } header: {
                        Text(section.title)
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .refreshable { await store.refresh() }
        }
    }

    private var sections: [(title: String, events: [FormationInboxEvent])] {
        let calendar = Calendar.current
        let weekAgo = calendar.date(byAdding: .day, value: -7,
                                    to: calendar.startOfDay(for: .now)) ?? .distantPast
        let events = store.inbox.value ?? []
        let today = events.filter { calendar.isDateInToday($0.createdAt) }
        let week = events.filter { !calendar.isDateInToday($0.createdAt) && $0.createdAt >= weekAgo }
        let older = events.filter { $0.createdAt < weekAgo }
        return [(tr("오늘"), today), (tr("최근 7일"), week), (tr("이전"), older)]
            .filter { !$0.1.isEmpty }
    }

    private func open(_ event: FormationInboxEvent) {
        Task { await store.markRead(event) }
        // Destination is re-queried by its screen; an ended relation
        // is unavailable and only the generic notice remains. A
        // member-push invitation is answerable by invitationId even
        // though it is not in the inviter-side batch projection.
        if event.destinationKind == .invitation
            || store.availability(of: event) == .available {
            notice = nil
            destination = event
        } else {
            notice = tr("더 이상 이용할 수 없어요")
        }
    }
}

private struct ServerNoticeRow: View {
    let event: FormationInboxEvent
    let canOpen: Bool
    let onOpen: () -> Void

    private var text: String {
        switch event.eventType {
        case "formation.delivery.member_push": tr("팀원으로 초대했어요")
        case "formation.invitation.accepted": tr("초대를 수락했어요")
        case "formation.invitation.declined": tr("초대에 답했어요")
        case "formation.invitation.withdrawn": tr("수락이 취소됐어요")
        case "formation.invitation.not_selected": tr("이번 초대는 마무리됐어요")
        case "formation.invitation.selected": tr("팀이 됐어요")
        case "formation.team.disbanded": tr("팀이 끝났어요")
        case "formation.team.profile_updated": tr("팀 프로필이 바뀌었어요")
        case "formation.team.condition_saved": tr("약속 조건이 올라왔어요")
        case "formation.team.condition_approved": tr("약속 조건이 정해졌어요")
        case "formation.team.condition_rejected": tr("약속 조건을 다시 정해 주세요")
        case "plan.publish_requested": tr("약속 공개 승인이 필요해요")
        case "plan.published": tr("약속이 공개됐어요")
        case "plan.approved": tr("팀원이 약속을 승인했어요")
        case "plan.updated": tr("약속 조건이 바뀌었어요")
        case "plan.paused": tr("약속 공개가 멈췄어요")
        case "plan.closed": tr("약속이 마무리됐어요")
        case "application.received": tr("미팅 신청이 왔어요")
        case "application.created": tr("미팅 신청을 보냈어요")
        case "application.decided": tr("미팅 신청 결과가 나왔어요")
        case "application.consent_complete": tr("전원 동의했어요")
        case "application.reconsent_required": tr("조건이 바뀌어 다시 동의가 필요해요")
        case "reservation.acquired": tr("임시 예약이 잡혔어요")
        case "meeting.confirmed": tr("만남이 확정됐어요")
        case "meeting.cancelled": tr("만남이 취소됐어요")
        case "question.received": tr("질문이 도착했어요")
        case "answer.received": tr("답변이 도착했어요")
        case "venue.change_requested": tr("장소 변경 동의가 필요해요")
        case "venue.changed": tr("장소가 바뀌었어요")
        case "interest.received": tr("호감이 도착했어요")
        case "after.requested": tr("애프터 신청이 도착했어요")
        case "after.decided": tr("애프터 결과가 도착했어요")
        case "group.retention_opened": tr("그룹 유지 투표가 열렸어요")
        case "group.retention_vote": tr("그룹 유지 투표가 진행 중이에요")
        case "group.retained": tr("그룹이 유지됐어요")
        case "group.dissolved": tr("그룹이 종료됐어요")
        case "reunion.proposed": tr("다시 만나기 제안이 도착했어요")
        case "reunion.consent": tr("다시 만나기 동의가 진행 중이에요")
        case "reunion.consent_complete": tr("다시 만나기 동의가 모였어요")
        case "reunion.payment_pending": tr("다시 만나기 결제가 필요해요")
        case "reunion.confirmed": tr("다시 만나기가 확정됐어요")
        case "reunion.decided": tr("다시 만나기 결과가 도착했어요")
        case "payment.needed": tr("결제가 필요해요")
        case "payment.expired": tr("결제 기한이 지났어요")
        case "payment.failed": tr("결제에 실패했어요")
        case "settlement.updated", "settlement.decided":
            tr("정산 상태가 바뀌었어요")
        case "dispute.filed": tr("이의 신청이 접수됐어요")
        case "dispute.resolved": tr("이의 신청 결과가 도착했어요")
        case "refund.completed": tr("환불이 완료됐어요")
        default: tr("새 알림이 있어요")
        }
    }

    private var symbol: String {
        switch event.eventType {
        case "formation.team.disbanded", "formation.invitation.not_selected": "clock"
        case "formation.invitation.selected": "person.2"
        default: "bell"
        }
    }

    private var isEnding: Bool {
        ["formation.team.disbanded", "formation.invitation.not_selected",
         "formation.invitation.withdrawn"].contains(event.eventType)
    }

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: 12) {
                Circle()
                    .fill(event.isRead ? Color.clear : ReelBrand.accent)
                    .frame(width: 8, height: 8)
                    .accessibilityHidden(true)
                Image(systemName: symbol)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(isEnding ? AnyShapeStyle(.secondary)
                                     : AnyShapeStyle(ReelBrand.accent))
                    .frame(width: 44, height: 44)
                    .background(isEnding ? AnyShapeStyle(Color.primary.opacity(0.07))
                                : AnyShapeStyle(ReelBrand.accent.opacity(0.12)), in: Circle())
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(text)
                        .font(.subheadline.weight(event.isRead ? .regular : .semibold))
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(verbatim: event.createdAt.formatted(.relative(presentation: .named)))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(event.isRead ? "" : tr("읽지 않음"))
        .accessibilityHint(canOpen ? "" : tr("더 이상 이용할 수 없어요"))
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
                    Button(tr("프로필 수정")) { onEditProfile() }
                        .foregroundStyle(.primary)
                }

                Section {
                    Toggle(tr("미팅 상대에게 프로필 사진 공개"),
                           isOn: Binding(get: { profile?.candidatePhotoDisclosure ?? false },
                                         set: onToggleDisclosure))
                        .tint(ReelBrand.accent)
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

                Section(tr("안전")) {
                    NavigationLink {
                        ServerSafetyListsView(store: store)
                    } label: {
                        Text(tr("차단한 사람·내 신고")).foregroundStyle(.primary)
                    }
                }

                Section {
                    Button(tr("로그아웃")) { asksSignOut = true }
                        .foregroundStyle(.primary)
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
