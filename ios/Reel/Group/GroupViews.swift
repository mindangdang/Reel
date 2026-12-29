import SwiftUI

// S3-D Group screens: list, detail, retention vote, leave.
// Reunion proposal/consent screens live in ReunionViews.
//
// Visual language is the existing server canon
// (FormationScreen + formationCard, PlanStatusPill,
// OnboardingCaption, WaitAction); no new design tokens.
// Server projections decide every state: dissolution is
// result-only (no reason, no decliner, no block fact), the
// client clock never decides the retention deadline, and
// other members' votes are never shown.
//
// Navigation: these views take the GroupFlowStore directly.
// The composition root (FormationHomeStore) owns it next to
// planFlow/meetingFlow and links ServerGroupListView from
// Home; that hook is deliberately not edited in this package.

extension GroupStatus {
    var label: String {
        switch self {
        case .formed: tr("그룹이 생겼어요")
        case .retentionVoting: tr("그룹 유지 투표 중")
        case .retained: tr("그룹 유지 중")
        case .dissolved: tr("그룹이 종료됐어요")
        case .unknown: tr("상태 확인 중")
        }
    }
}

extension GroupMemberRef {
    var roleLabel: String {
        switch self {
        case .me: tr("나")
        case .teammate: tr("내 친구")
        case .opponentA, .opponentB: tr("상대 팀")
        case .unknown: tr("멤버")
        }
    }
}

extension GroupMember {
    var displayName: String {
        if let nickname, !nickname.isEmpty { return nickname }
        return ref.roleLabel
    }
}

// MARK: - Group 목록

struct ServerGroupListView: View {
    @Bindable var flow: GroupFlowStore
    /// Home store for the confirmed-reunion Meeting entry;
    /// nil in contexts without a server session (the entry
    /// then fails closed instead of linking nowhere).
    var home: FormationHomeStore? = nil
    @State private var notice: String?
    @Environment(\.scenePhase) private var scenePhase

    private var section: GroupFlowStore.Section<[MeetingGroup]> {
        flow.groupList
    }

    var body: some View {
        FormationScreen {
            if let notice { OnboardingCaption(text: notice, isWarning: true) }
            if let groups = section.value {
                if section.failure != nil {
                    failureRow { Task { await flow.refreshGroups() } }
                }
                if groups.isEmpty {
                    formationCard {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(tr("아직 그룹이 없어요")).font(.headline)
                            Text(tr("미팅이 끝나면 네 명의 그룹을 유지할지 함께 정할 수 있어요."))
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                }
                ForEach(groups) { group in
                    NavigationLink {
                        ServerGroupDetailView(flow: flow, groupId: group.id, home: home)
                    } label: {
                        GroupRow(group: group)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("foundation-group-row")
                }
            } else if section.failure != nil {
                ContentUnavailableView {
                    Label(tr("그룹을 불러오지 못했어요"),
                          systemImage: "wifi.exclamationmark")
                } description: {
                    Text(tr("연결을 확인하고 다시 시도해 주세요."))
                } actions: {
                    Button(tr("다시 시도")) {
                        Task { await flow.refreshGroups() }
                    }
                    .buttonStyle(.bordered)
                }
            } else {
                ProgressView().frame(maxWidth: .infinity).padding(.vertical, 40)
                OnboardingCaption(text: tr("그룹을 불러오고 있어요"))
            }
        }
        .navigationTitle(tr("우리 그룹"))
        .task { await flow.refreshGroups() }
        .refreshable { await flow.refreshGroups() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task { await flow.refreshGroups() }
            }
        }
        .announcesWarning(notice)
    }
}

private struct GroupRow: View {
    let group: MeetingGroup
    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(group.members.map(\.displayName)
                    .joined(separator: " · "))
                    .font(.headline).lineLimit(1)
                Text(detail).font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            PlanStatusPill(
                text: group.status.label,
                emphasized: group.status == .retentionVoting
                    || group.status == .retained)
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
        }
        .padding(16)
        .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .foregroundStyle(.primary)
        .background(Color.primary.opacity(0.05),
                    in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    private var detail: String {
        switch group.status {
        case .retentionVoting:
            if group.myVote != nil {
                return tr("내 투표를 마쳤어요. 결과를 기다리고 있어요.")
            }
            if let deadline = group.retentionDeadline {
                return tr("\(PlanFormat.deadline(deadline))까지 유지 여부를 정해 주세요.")
            }
            return tr("그룹을 유지할지 정해 주세요.")
        case .retained:
            return tr("다시 만날 약속을 제안할 수 있어요.")
        case .dissolved:
            return tr("이 그룹은 종료됐어요.")
        case .formed:
            return tr("미팅이 끝나면 유지 여부를 정해요.")
        case .unknown:
            return tr("상태를 확인하고 있어요.")
        }
    }
}

// MARK: - Group 상세

struct ServerGroupDetailView: View {
    @Bindable var flow: GroupFlowStore
    let groupId: UUID
    var home: FormationHomeStore? = nil
    @State private var notice: String?
    @State private var asksDecline = false
    @State private var asksLeave = false
    @Environment(\.scenePhase) private var scenePhase

    private var section: GroupFlowStore.Section<MeetingGroup> {
        flow.group(id: groupId)
    }

    var body: some View {
        FormationScreen {
            if let notice { OnboardingCaption(text: notice, isWarning: true) }
            if let group = section.value {
                if section.failure != nil {
                    failureRow { Task { await refresh() } }
                }
                statusCard(group)
                membersCard(group)
                if group.showsReunions(flow.proposalList(groupId: groupId).value ?? [])
                    || flow.proposalList(groupId: groupId).failure?.isDefinitiveDenial == false {
                    reunionCard(group)
                }
                if group.canLeave {
                    leaveCard(group)
                }
            } else if let failure = section.failure {
                ContentUnavailableView {
                    Label(failure.isDefinitiveDenial
                          ? tr("더 이상 이용할 수 없어요")
                          : tr("그룹을 불러오지 못했어요"),
                          systemImage: "wifi.exclamationmark")
                } description: {
                    Text(failure.isDefinitiveDenial
                         ? failure.userMessage
                         : tr("연결을 확인하고 다시 시도해 주세요."))
                } actions: {
                    Button(tr("다시 시도")) { Task { await refresh() } }
                        .buttonStyle(.bordered)
                }
            } else {
                ProgressView().frame(maxWidth: .infinity).padding(.vertical, 40)
                OnboardingCaption(text: tr("그룹을 불러오고 있어요"))
            }
        }
        .navigationTitle(tr("그룹"))
        .task { await refresh() }
        .refreshable { await refresh() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await refresh() } }
        }
        .confirmationDialog(tr("그룹을 유지하지 않을까요?"),
                            isPresented: $asksDecline,
                            titleVisibility: .visible) {
            Button(tr("유지하지 않기"), role: .destructive) {
                Task { await vote(.decline) }
            }
            Button(tr("돌아가기"), role: .cancel) {}
        } message: {
            Text(tr("유지하지 않기로 정하면 그룹이 종료돼요. 투표는 바꿀 수 없고, 누가 어떻게 투표했는지는 공개되지 않아요."))
        }
        .confirmationDialog(tr("그룹에서 나갈까요?"),
                            isPresented: $asksLeave,
                            titleVisibility: .visible) {
            Button(tr("그룹 나가기"), role: .destructive) {
                Task { await leave() }
            }
            Button(tr("돌아가기"), role: .cancel) {}
        } message: {
            Text(tr("한 명이 나가면 그룹 전체가 종료돼요. 지난 미팅과 정산 기록은 그대로 남아요."))
        }
        .announcesWarning(notice)
    }

    private func refresh() async {
        await flow.refreshGroup(id: groupId)
        await flow.refreshProposals(groupId: groupId)
    }

    // MARK: Status / retention vote

    private func statusCard(_ group: MeetingGroup) -> some View {
        formationCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(title(group)).font(.headline)
                    Spacer(minLength: 0)
                    PlanStatusPill(
                        text: group.status.label,
                        emphasized: group.status == .retentionVoting
                            || group.status == .retained)
                }
                Text(detail(group))
                    .font(.subheadline).foregroundStyle(.secondary)
                if group.status == .retentionVoting {
                    if let deadline = group.retentionDeadline {
                        Label(tr("\(PlanFormat.deadline(deadline))까지 투표해 주세요"),
                              systemImage: "clock")
                            .font(.footnote.weight(.semibold))
                    }
                    Text(tr("네 명 모두 유지에 동의해야 그룹이 남아요. 기한 안에 정하지 않으면 그룹이 종료돼요."))
                        .font(.footnote).foregroundStyle(.secondary)
                    voteAction(group)
                }
            }
        }
    }

    private func title(_ group: MeetingGroup) -> String {
        switch group.status {
        case .formed: tr("네 명의 그룹이 생겼어요")
        case .retentionVoting: tr("그룹을 유지할까요?")
        case .retained: tr("그룹이 유지되고 있어요")
        case .dissolved: tr("그룹이 종료됐어요")
        case .unknown: tr("그룹 상태")
        }
    }

    private func detail(_ group: MeetingGroup) -> String {
        switch group.status {
        case .formed:
            tr("미팅이 끝나면 네 명이 그룹을 유지할지 함께 정해요.")
        case .retentionVoting:
            group.myVote == nil
                ? tr("미팅이 끝났어요. 이 그룹으로 다시 만날 수 있게 유지할지 정해 주세요.")
                : tr("내 투표를 마쳤어요. 네 명 모두의 결정이 모이면 결과가 표시돼요.")
        case .retained:
            tr("네 명 모두 유지에 동의했어요. 다시 만날 약속을 제안할 수 있어요.")
        case .dissolved:
            // Result only: who declined, left or blocked is
            // never projected and never speculated here.
            tr("이 그룹은 종료됐어요. 지난 미팅과 정산 기록은 그대로 남아요.")
        case .unknown:
            tr("상태를 확인하고 있어요.")
        }
    }

    @ViewBuilder private func voteAction(_ group: MeetingGroup) -> some View {
        if let meetingId = group.retentionMeetingId {
            let slot = GroupFlowStore.Slot.vote(group.id, meetingId: meetingId)
            if group.myVote != nil {
                Label(group.myVote == .retain
                      ? tr("유지에 투표했어요")
                      : tr("유지하지 않기로 투표했어요"),
                      systemImage: "checkmark.circle.fill")
                    .font(.subheadline.weight(.semibold))
            } else if group.canVote {
                if flow.hasUnknownOutcome(slot) {
                    OnboardingCaption(
                        text: tr("이전 요청의 결과를 확인하지 못했어요. 같은 선택으로 다시 확인해 주세요."),
                        isWarning: true)
                }
                OnboardingPrimaryButton(
                    title: tr("그룹 유지하기"),
                    isWide: true, showsArrow: false,
                    isBusy: flow.isBusy(slot)
                ) {
                    Task { await vote(.retain) }
                }
                .disabled(flow.isBusy(slot))
                .accessibilityIdentifier("foundation-group-keep")
                WaitAction(symbol: "", title: tr("유지하지 않기")) {
                    if flow.hasUnknownOutcome(slot) {
                        Task { await vote(.decline) }
                    } else {
                        asksDecline = true
                    }
                }
                .disabled(flow.isBusy(slot))
                .accessibilityIdentifier("foundation-group-decline-keep")
                Text(tr("투표는 한 번만 할 수 있고 바꿀 수 없어요. 다른 멤버의 투표는 공개되지 않아요."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private func vote(_ decision: RetentionDecision) async {
        guard let group = section.value else { return }
        notice = nil
        do {
            _ = try await flow.voteRetention(group: group, decision: decision)
            Haptic.success()
        } catch let failure as FormationFailure {
            let slot = group.retentionMeetingId.map {
                GroupFlowStore.Slot.vote(group.id, meetingId: $0)
            }
            notice = slot.map(flow.hasUnknownOutcome) == true
                ? nil : failure.userMessage
            if failure.requiresRefresh { await refresh() }
        } catch { notice = FormationFailure.generic.userMessage }
    }

    // MARK: Members / reunion entry / leave

    private func membersCard(_ group: MeetingGroup) -> some View {
        formationCard {
            VStack(alignment: .leading, spacing: 10) {
                Text(tr("멤버")).font(.headline)
                ForEach(group.members) { member in
                    HStack(spacing: 12) {
                        Image(systemName: "person.crop.circle")
                            .font(.title3)
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(member.displayName).font(.subheadline)
                            Text(member.ref.roleLabel)
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        if member.left {
                            Text(tr("나갔어요"))
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    private func reunionCard(_ group: MeetingGroup) -> some View {
        formationCard {
            VStack(alignment: .leading, spacing: 10) {
                Text(tr("다시 만나기")).font(.headline)
                Text(group.canProposeReunion
                     ? tr("네 명이 동의하고 결제를 마치면 확정돼요. 전원이 면제에 동의하면 결제 없이 확정돼요.")
                     : tr("확정된 만남과 내 방지금 기록을 확인할 수 있어요."))
                    .font(.subheadline).foregroundStyle(.secondary)
                NavigationLink {
                    ServerReunionListView(flow: flow, group: group, home: home)
                } label: {
                    HStack(spacing: 8) {
                        Text(tr("다시 만나기 제안 보기"))
                            .font(.subheadline.weight(.semibold))
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.primary)
                .accessibilityIdentifier("foundation-group-reunion")
            }
        }
    }

    private func leaveCard(_ group: MeetingGroup) -> some View {
        formationCard {
            VStack(alignment: .leading, spacing: 8) {
                if flow.hasUnknownOutcome(
                    GroupFlowStore.Slot.leave(group.id)) {
                    OnboardingCaption(
                        text: tr("이전 요청의 결과를 확인하지 못했어요. 같은 요청으로 다시 확인해 주세요."),
                        isWarning: true)
                    WaitAction(symbol: "",
                               title: tr("같은 요청으로 다시 확인")) {
                        Task { await leave() }
                    }
                    .disabled(flow.isBusy(
                        GroupFlowStore.Slot.leave(group.id)))
                } else {
                    WaitAction(symbol: "", title: tr("그룹 나가기")) {
                        asksLeave = true
                    }
                    .disabled(flow.isBusy(
                        GroupFlowStore.Slot.leave(group.id)))
                    .accessibilityIdentifier("foundation-group-leave")
                }
                Text(tr("한 명이 나가면 그룹 전체가 종료돼요."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private func leave() async {
        notice = nil
        do {
            _ = try await flow.leaveGroup(groupId: groupId)
            Haptic.success()
            await flow.refreshGroups()
            await flow.refreshProposals(groupId: groupId)
        } catch let failure as FormationFailure {
            notice = flow.hasUnknownOutcome(
                GroupFlowStore.Slot.leave(groupId))
                ? nil : failure.userMessage
            if failure.requiresRefresh { await refresh() }
        } catch { notice = FormationFailure.generic.userMessage }
    }
}

/// Inbox destination for kind=group: opens the Group detail.
/// An ended or revoked relation fails closed inside the
/// detail's unavailable state (existence-hidden PT404).
struct ServerGroupInboxView: View {
    @Bindable var flow: GroupFlowStore
    let groupId: UUID
    var home: FormationHomeStore? = nil
    var body: some View {
        ServerGroupDetailView(flow: flow, groupId: groupId,
                              home: home)
    }
}

/// S3-F Meeting-screen entry: resolve the Group for an
/// application (server lazily creates it after the meeting
/// ends) and open its detail. Only a not-yet/ended answer
/// reads as "아직 그룹이 없어요"; transient failure reads as
/// a load failure with retry, definitive denial as
/// unavailable.
struct ServerGroupResolveView: View {
    @Bindable var store: FormationHomeStore
    let applicationId: UUID
    @State private var groupId: UUID?
    @State private var failure: FormationFailure?
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Group {
            if let groupId {
                ServerGroupDetailView(flow: store.groupFlow,
                                      groupId: groupId, home: store)
            } else if let failure {
                if failure == .unavailable
                    || failure == .invalidState {
                    ContentUnavailableView {
                        Label(tr("아직 그룹이 없어요"),
                              systemImage: "person.3")
                    } description: {
                        Text(tr("미팅이 끝나면 네 명의 그룹을 유지할지 함께 정할 수 있어요."))
                    } actions: {
                        Button(tr("다시 시도")) {
                            Task { await resolve() }
                        }
                        .buttonStyle(.bordered)
                    }
                } else if failure.isDefinitiveDenial {
                    ContentUnavailableView {
                        Label(tr("더 이상 이용할 수 없어요"),
                              systemImage: "person.3.slash")
                    } description: {
                        Text(failure.userMessage)
                    }
                } else {
                    ContentUnavailableView {
                        Label(tr("그룹을 불러오지 못했어요"),
                              systemImage: "wifi.exclamationmark")
                    } description: {
                        Text(tr("연결을 확인하고 다시 시도해 주세요."))
                    } actions: {
                        Button(tr("다시 시도")) {
                            Task { await resolve() }
                        }
                        .buttonStyle(.bordered)
                    }
                }
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task { await resolve() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active, groupId == nil {
                Task { await resolve() }
            }
        }
    }

    private func resolve() async {
        failure = nil
        do {
            groupId = try await store.groupFlow
                .resolveGroup(applicationId: applicationId).id
        } catch let error as FormationFailure {
            failure = error
        } catch {
            failure = .generic
        }
    }
}
