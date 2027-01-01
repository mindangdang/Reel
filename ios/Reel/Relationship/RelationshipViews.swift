import SwiftUI

// S3-B Interest/After and Friendship list screens (.025
// Interest/After contract, .027 Friendship query).
//
// Visual language is the existing server canon
// (FormationScreen + formationCard, PlanStatusPill,
// OnboardingCaption, WaitAction); no new design tokens.
// Server projections decide every state: received interest
// shows the sender immediately, mutual interest is never
// presented as an accepted After, and only an explicit
// accept creates a Friendship. The client clock never
// decides the interest window -- a rejected send renders
// the window copy and refreshes.

/// One opponent member as the Interest surface may address
/// them: opaque slot + nickname, never accountId.
struct RelationshipOpponent: Identifiable, Equatable, Sendable {
    var slot: String
    var nickname: String
    var id: String { slot }

    /// Opponents for Interest/After (review P2): live
    /// Application opponent members first; when that
    /// projection is ended/empty (it drops opponent members
    /// exactly while the interest window may still be
    /// open), fall back to the Meeting participants
    /// projection like the report path, then to slots the
    /// interest/after projections themselves carry. A
    /// terminal empty state requires all sources empty.
    static func resolve(
        live: [RelationshipOpponent],
        participants: [MeetingParticipant],
        interests: [MeetingInterest],
        afterRequests: [AfterRequest]
    ) -> [RelationshipOpponent] {
        if !live.isEmpty { return live }
        var resolved: [RelationshipOpponent] = []
        func add(slot: String?, nickname: String) {
            guard let slot,
                  !resolved.contains(where: { $0.slot == slot })
            else { return }
            resolved.append(RelationshipOpponent(
                slot: slot, nickname: nickname))
        }
        for participant in participants {
            add(slot: participant.slot,
                nickname: participant.nickname ?? tr("상대 팀원"))
        }
        if !resolved.isEmpty { return resolved }
        for interest in interests {
            add(slot: interest.counterpartSlot,
                nickname: interest.counterpartNickname)
        }
        for after in afterRequests {
            add(slot: after.counterpartSlot,
                nickname: after.counterpartNickname)
        }
        return resolved
    }
}

// MARK: - Entry wrappers (integrator hooks)
//
// S3-F: entries share the home store's `relationshipFlow`
// child store (like meetingFlow, plus a purge line), so
// state is shared between entries.

struct RelationshipInterestEntryView: View {
    let home: FormationHomeStore
    let applicationId: UUID

    private var flow: RelationshipFlowStore { home.relationshipFlow }

    private var opponents: [RelationshipOpponent] {
        let live = (home.planFlow.applicationDetails[applicationId]?
            .opponentMembers ?? [])
            .compactMap { member in
                member.slot.map {
                    RelationshipOpponent(
                        slot: $0, nickname: member.nickname)
                }
            }
        return RelationshipOpponent.resolve(
            live: live,
            participants: home.meetingFlow
                .detail(applicationId: applicationId)
                .value?.participants ?? [],
            interests: flow.interests(
                applicationId: applicationId).value ?? [],
            afterRequests: flow.afterRequests(
                applicationId: applicationId).value ?? [])
    }

    var body: some View {
        RelationshipInterestView(
            flow: flow, applicationId: applicationId,
            opponents: opponents,
            applicationLoaded: home.planFlow
                .applicationDetails[applicationId] != nil,
            applicationFailure: home.planFlow
                .applicationDetailFailures[applicationId],
            applicationEnded: home.planFlow
                .applicationDetails[applicationId]?
                .summary.status.isEnded ?? false,
            refreshApplication: { [home] in
                await home.planFlow.refreshApplication(
                    id: applicationId)
                await home.meetingFlow.refreshMeetingDetail(
                    applicationId: applicationId)
            })
            .task {
                await home.planFlow.refreshApplication(
                    id: applicationId)
                await home.meetingFlow.refreshMeetingDetail(
                    applicationId: applicationId)
            }
    }
}

struct FriendshipListEntryView: View {
    let home: FormationHomeStore

    private var flow: RelationshipFlowStore { home.relationshipFlow }

    var body: some View {
        FriendshipListView(flow: flow)
    }
}

// MARK: - Interest / After

struct RelationshipInterestView: View {
    @Bindable var flow: RelationshipFlowStore
    let applicationId: UUID
    var opponents: [RelationshipOpponent]
    /// Application projection state behind `opponents`, so an
    /// empty opponent list branches loading / failure(retry) /
    /// terminal instead of loading forever (Sprint 3.5).
    var applicationLoaded = false
    var applicationFailure: FormationFailure?
    var applicationEnded = false
    var refreshApplication: (@MainActor () async -> Void)?
    @State private var notice: String?
    @State private var blocking: RelationshipOpponent?
    @State private var reporting: RelationshipOpponent?
    @Environment(\.scenePhase) private var scenePhase

    private var interests: [MeetingInterest] {
        flow.interests(applicationId: applicationId).value ?? []
    }
    private var afterRequests: [AfterRequest] {
        flow.afterRequests(applicationId: applicationId).value ?? []
    }
    private var isLoaded: Bool {
        flow.interests(applicationId: applicationId).value != nil
            || flow.afterRequests(applicationId: applicationId)
                .value != nil
    }
    private var hasFailure: Bool {
        flow.interests(applicationId: applicationId).failure != nil
            || flow.afterRequests(applicationId: applicationId)
                .failure != nil
    }

    var body: some View {
        FormationScreen {
            if let notice {
                OnboardingCaption(text: notice, isWarning: true)
            }
            windowCard
            if isLoaded {
                if hasFailure {
                    failureRow { Task { await refresh() } }
                }
                if opponents.isEmpty {
                    opponentsEmptyView
                }
                ForEach(opponents) { opponent in
                    opponentCard(opponent)
                }
                NavigationLink {
                    FriendshipListView(flow: flow)
                } label: {
                    formationCard {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(tr("내 친구"))
                                    .font(.headline)
                                    .foregroundStyle(.primary)
                                Text(tr("애프터가 성립된 친구와 개인 채팅을 볼 수 있어요."))
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right")
                                .foregroundStyle(.secondary)
                                .accessibilityHidden(true)
                        }
                    }
                }
                .buttonStyle(.plain)
            } else if hasFailure {
                relationshipFailureView { Task { await refresh() } }
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 40)
                OnboardingCaption(
                    text: tr("호감 상태를 불러오고 있어요"))
            }
        }
        .navigationTitle(tr("호감과 애프터"))
        .task { await refresh() }
        .refreshable { await refresh() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await refresh() } }
        }
        .confirmationDialog(
            tr("차단할까요?"),
            isPresented: Binding(
                get: { blocking != nil },
                set: { if !$0 { blocking = nil } }),
            titleVisibility: .visible
        ) {
            Button(tr("차단하기"), role: .destructive) {
                if let blocking {
                    Task { await block(blocking) }
                }
            }
            Button(tr("취소"), role: .cancel) { blocking = nil }
        } message: {
            Text(tr("차단하면 호감과 애프터 신청이 닫히고, 친구 관계가 있다면 종료돼요. 상대에게 차단 사실은 알리지 않아요."))
        }
        .sheet(item: $reporting) { opponent in
            NavigationStack {
                RelationshipReportView(
                    flow: flow, applicationId: applicationId,
                    slot: opponent.slot,
                    nickname: opponent.nickname)
            }
        }
        .announcesWarning(notice)
    }

    @ViewBuilder private var opponentsEmptyView: some View {
        if applicationEnded
            || applicationFailure?.isDefinitiveDenial == true {
            // Terminal: the relation ended, was denied, or the
            // loaded projection carries no addressable opponent.
            ContentUnavailableView {
                Label(tr("더 이상 이용할 수 없어요"),
                      systemImage: "person.2.slash")
            } description: {
                Text(tr("이 미팅의 호감과 애프터는 마무리됐어요."))
            }
        } else if applicationFailure != nil {
            // Transient failure outranks a loaded-but-empty
            // projection: opponents may have been cleared by
            // the failed refresh, so offer retry, not terminal.
            ContentUnavailableView {
                Label(tr("상대 정보를 불러오지 못했어요"),
                      systemImage: "wifi.exclamationmark")
            } description: {
                Text(tr("연결을 확인하고 다시 시도해 주세요."))
            } actions: {
                Button(tr("다시 시도")) { Task { await refresh() } }
                    .buttonStyle(.bordered)
            }
        } else if applicationLoaded {
            ContentUnavailableView {
                Label(tr("더 이상 이용할 수 없어요"),
                      systemImage: "person.2.slash")
            } description: {
                Text(tr("이 미팅의 호감과 애프터는 마무리됐어요."))
            }
        } else {
            ProgressView()
                .frame(maxWidth: .infinity)
                .padding(.vertical, 40)
            OnboardingCaption(
                text: tr("상대 정보를 불러오고 있어요"))
        }
    }

    private func refresh() async {
        // Opponents come from the Application projection;
        // refreshing only interest/after would leave a stale
        // empty opponent list unrecoverable.
        await refreshApplication?()
        await flow.refreshRelationship(applicationId: applicationId)
        await flow.refreshFriendships()
    }

    private var windowCard: some View {
        formationCard {
            VStack(alignment: .leading, spacing: 6) {
                Text(tr("마음에 드는 상대에게 호감을 보내 보세요"))
                    .font(.headline)
                Text(tr("호감은 두 사람 모두 참석이 확인된 뒤 30분이 지나면 보낼 수 있고, 만남 종료 후 7일까지 열려 있어요. 받은 사람은 보낸 사람을 바로 확인할 수 있고, 팀원에게는 보이지 않아요."))
                    .font(.footnote).foregroundStyle(.secondary)
                Text(tr("서로 호감이 성립돼도 애프터는 자동으로 되지 않아요. 한 명이 신청하고 상대가 수락해야 친구와 개인 채팅이 열려요."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    // MARK: Per-opponent state

    private func sentInterest(
        _ opponent: RelationshipOpponent
    ) -> MeetingInterest? {
        interests.first {
            $0.direction == .sent
                && $0.counterpartSlot == opponent.slot
        }
    }
    private func receivedInterest(
        _ opponent: RelationshipOpponent
    ) -> MeetingInterest? {
        interests.first {
            $0.direction == .received
                && $0.counterpartSlot == opponent.slot
        }
    }
    private func afterRequest(
        _ opponent: RelationshipOpponent
    ) -> AfterRequest? {
        afterRequests
            .filter { $0.counterpartSlot == opponent.slot }
            .max { $0.createdAt < $1.createdAt }
    }
    private func friendship(
        _ opponent: RelationshipOpponent
    ) -> FriendshipSummary? {
        flow.friendshipList.value?.first {
            $0.sourceApplicationId == applicationId
                && $0.counterpartSlot == opponent.slot
                && $0.isActive
        }
    }

    private func opponentCard(
        _ opponent: RelationshipOpponent
    ) -> some View {
        let sent = sentInterest(opponent)
        let received = receivedInterest(opponent)
        let after = afterRequest(opponent)
        let mutual = (sent?.mutual ?? false)
            || (received?.mutual ?? false)
        return formationCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(tr("\(opponent.nickname)님"))
                        .font(.headline)
                    Spacer(minLength: 0)
                    PlanStatusPill(
                        text: stateLabel(
                            sent: sent, received: received,
                            after: after, mutual: mutual),
                        emphasized: mutual
                            || after?.status == .accepted)
                }
                if received?.isActive == true {
                    Label(
                        tr("\(opponent.nickname)님이 호감을 보냈어요"),
                        systemImage: "heart.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(ReelBrand.accent)
                }
                if mutual, after == nil {
                    Text(tr("서로 호감이 성립됐어요. 애프터를 신청하면 상대가 수락할 때 친구가 돼요."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                afterStateText(after, opponent: opponent)
                actions(opponent, sent: sent, after: after,
                        mutual: mutual)
                let blockSlot = RelationshipFlowStore.Slot
                    .blockCounterpart(applicationId, slot: opponent.slot)
                if flow.hasUnknownOutcome(blockSlot) {
                    OnboardingCaption(
                        text: tr("이전 차단 요청의 결과를 확인하지 못했어요. 같은 요청으로 다시 확인해 주세요."),
                        isWarning: true)
                }
                HStack(spacing: 16) {
                    WaitAction(symbol: "", title: tr("신고하기")) {
                        reporting = opponent
                    }
                    WaitAction(
                        symbol: "",
                        title: flow.hasUnknownOutcome(blockSlot)
                            ? tr("같은 요청으로 다시 확인")
                            : tr("차단하기")) {
                        if flow.hasUnknownOutcome(blockSlot) {
                            Task { await block(opponent) }
                        } else {
                            blocking = opponent
                        }
                    }
                    .disabled(flow.isBusy(blockSlot))
                }
            }
        }
    }

    private func stateLabel(sent: MeetingInterest?,
                            received: MeetingInterest?,
                            after: AfterRequest?,
                            mutual: Bool) -> String {
        if let after {
            switch after.status {
            case .requested:
                return after.direction == .sent
                    ? tr("애프터 신청 중") : tr("애프터 신청 받음")
            case .accepted: return tr("친구가 됐어요")
            case .declined: return tr("애프터 마무리")
            case .withdrawn: return tr("신청 철회됨")
            case .expired: return tr("신청 만료됨")
            case .unknown: return tr("상태 확인 중")
            }
        }
        if mutual { return tr("서로 호감") }
        if sent?.isActive == true { return tr("호감 보냄") }
        if received?.isActive == true { return tr("호감 받음") }
        return tr("아직 없음")
    }

    @ViewBuilder
    private func afterStateText(
        _ after: AfterRequest?,
        opponent: RelationshipOpponent
    ) -> some View {
        if let after {
            switch after.status {
            case .requested where after.direction == .sent:
                Text(tr("\(opponent.nickname)님의 수락을 기다리고 있어요. \(PlanFormat.deadline(after.expiresAt))까지 답할 수 있어요."))
                    .font(.footnote).foregroundStyle(.secondary)
            case .requested:
                Text(tr("\(opponent.nickname)님이 애프터를 신청했어요. 수락하면 친구와 개인 채팅이 열려요."))
                    .font(.footnote).foregroundStyle(.secondary)
            case .accepted:
                Text(tr("애프터가 성립됐어요. 개인 채팅에서 대화를 이어가 보세요."))
                    .font(.footnote).foregroundStyle(.secondary)
            case .declined, .withdrawn, .expired:
                Text(tr("이 만남에서의 애프터는 마무리됐어요."))
                    .font(.footnote).foregroundStyle(.secondary)
            case .unknown:
                Text(tr("상태를 확인하고 있어요."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func actions(_ opponent: RelationshipOpponent,
                         sent: MeetingInterest?,
                         after: AfterRequest?,
                         mutual: Bool) -> some View {
        if let after, after.status == .accepted {
            if let friendship = friendship(opponent) {
                NavigationLink {
                    FriendshipDetailView(
                        flow: flow, friendshipId: friendship.id)
                } label: {
                    Text(tr("개인 채팅으로 가기"))
                        .font(.subheadline.weight(.semibold))
                }
            } else {
                NavigationLink {
                    FriendshipListView(flow: flow)
                } label: {
                    Text(tr("내 친구에서 확인하기"))
                        .font(.subheadline.weight(.semibold))
                }
            }
        } else if let after, after.canDecide {
            HStack(spacing: 10) {
                let slot = RelationshipFlowStore.Slot.decideAfter(
                    after.id)
                OnboardingPrimaryButton(
                    title: flow.hasUnknownOutcome(slot)
                        ? tr("같은 요청으로 다시 확인")
                        : tr("애프터 수락하기"),
                    isWide: true, showsArrow: false,
                    isBusy: flow.isBusy(slot)
                ) {
                    Task { await decide(after, .accept) }
                }
                .disabled(flow.isBusy(slot))
                .accessibilityIdentifier("foundation-after-accept")
                WaitAction(symbol: "", title: tr("거절하기")) {
                    Task { await decide(after, .decline) }
                }
                .disabled(flow.isBusy(slot))
                .accessibilityIdentifier("foundation-after-decline")
            }
            Text(tr("거절해도 사유는 전달되지 않고, 결과만 상대에게 보여요."))
                .font(.footnote).foregroundStyle(.secondary)
        } else if let after, after.canWithdraw {
            WaitAction(symbol: "", title: tr("애프터 신청 철회하기")) {
                Task { await decide(after, .withdraw) }
            }
            .accessibilityIdentifier("foundation-after-withdraw")
        } else if after == nil {
            if mutual {
                let slot = RelationshipFlowStore.Slot.requestAfter(
                    applicationId, slot: opponent.slot)
                OnboardingPrimaryButton(
                    title: flow.hasUnknownOutcome(slot)
                        ? tr("같은 요청으로 다시 확인")
                        : tr("애프터 신청하기"),
                    isWide: true, showsArrow: false,
                    isBusy: flow.isBusy(slot)
                ) {
                    Task { await requestAfter(opponent) }
                }
                .disabled(flow.isBusy(slot))
                .accessibilityIdentifier("foundation-after-request")
            }
        }
        interestActions(opponent, sent: sent, after: after)
    }

    /// Q29: interest withdrawal/re-send stays reachable in every
    /// after state. Withdrawing ends a pending after request;
    /// an accepted Friendship is unaffected (Q30).
    @ViewBuilder
    private func interestActions(_ opponent: RelationshipOpponent,
                                 sent: MeetingInterest?,
                                 after: AfterRequest?) -> some View {
        if sent?.isActive == true {
            let withdrawSlot = RelationshipFlowStore.Slot
                .withdrawInterest(applicationId, slot: opponent.slot)
            if flow.hasUnknownOutcome(withdrawSlot) {
                OnboardingCaption(
                    text: tr("이전 철회 요청의 결과를 확인하지 못했어요. 같은 요청으로 다시 확인해 주세요."),
                    isWarning: true)
            }
            WaitAction(
                symbol: "",
                title: flow.hasUnknownOutcome(withdrawSlot)
                    ? tr("같은 요청으로 다시 확인")
                    : tr("호감 철회하기")) {
                Task { await withdrawInterest(opponent) }
            }
            .disabled(flow.isBusy(withdrawSlot))
            .accessibilityIdentifier("foundation-interest-withdraw")
            if after?.status.isPending == true {
                Text(tr("호감을 철회하면 신청 중인 애프터도 함께 종료돼요."))
                    .font(.footnote).foregroundStyle(.secondary)
            } else if after?.status == .accepted {
                Text(tr("호감을 철회해도 친구 관계는 유지돼요."))
                    .font(.footnote).foregroundStyle(.secondary)
            } else {
                Text(tr("철회해도 상대가 이미 확인한 사실은 되돌릴 수 없어요."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        } else {
            let slot = RelationshipFlowStore.Slot.sendInterest(
                applicationId, slot: opponent.slot)
            OnboardingPrimaryButton(
                title: flow.hasUnknownOutcome(slot)
                    ? tr("같은 요청으로 다시 확인")
                    : tr("호감 보내기"),
                isWide: true, showsArrow: false,
                isBusy: flow.isBusy(slot)
            ) {
                Task { await sendInterest(opponent) }
            }
            .disabled(flow.isBusy(slot)
                      || flow.hasUnknownOutcome(
                        RelationshipFlowStore.Slot
                            .withdrawInterest(
                                applicationId,
                                slot: opponent.slot)))
            .accessibilityIdentifier("foundation-interest-send")
            if let after, !after.status.isPending,
               after.status != .accepted {
                Text(tr("이 만남에서 애프터 재신청은 할 수 없어요."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    // MARK: Mutations

    private func sendInterest(
        _ opponent: RelationshipOpponent
    ) async {
        notice = nil
        do {
            _ = try await flow.sendInterest(
                applicationId: applicationId,
                recipientSlot: opponent.slot)
        } catch let failure as FormationFailure {
            // INTEREST_NOT_OPEN surfaces as .generic until
            // FormationFailure maps it; render the window
            // rule instead of a bare error.
            notice = flow.hasUnknownOutcome(
                RelationshipFlowStore.Slot.sendInterest(
                    applicationId, slot: opponent.slot))
                ? nil
                : failure == .generic
                    ? tr("지금은 호감을 보낼 수 없어요. 두 사람 모두 참석이 확인된 뒤 30분이 지나야 하고, 만남 종료 후 7일까지만 열려 있어요.")
                    : failure.userMessage
            if failure.requiresRefresh { await refresh() }
        } catch { notice = FormationFailure.generic.userMessage }
    }

    private func withdrawInterest(
        _ opponent: RelationshipOpponent
    ) async {
        notice = nil
        do {
            _ = try await flow.withdrawInterest(
                applicationId: applicationId,
                recipientSlot: opponent.slot)
        } catch let failure as FormationFailure {
            // A retry rejection does not confirm the original
            // withdrawal failed; keep the unknown banner.
            notice = flow.hasUnknownOutcome(
                RelationshipFlowStore.Slot.withdrawInterest(
                    applicationId, slot: opponent.slot))
                ? nil : failure.userMessage
            if failure.requiresRefresh { await refresh() }
        } catch { notice = FormationFailure.generic.userMessage }
    }

    private func requestAfter(
        _ opponent: RelationshipOpponent
    ) async {
        notice = nil
        do {
            _ = try await flow.requestAfter(
                applicationId: applicationId,
                recipientSlot: opponent.slot)
        } catch let failure as FormationFailure {
            notice = flow.hasUnknownOutcome(
                RelationshipFlowStore.Slot.requestAfter(
                    applicationId, slot: opponent.slot))
                ? nil
                : failure == .generic
                    ? tr("지금은 애프터를 신청할 수 없어요. 서로 호감이 성립된 뒤에만 신청할 수 있어요.")
                    : failure.userMessage
            if failure.requiresRefresh { await refresh() }
        } catch { notice = FormationFailure.generic.userMessage }
    }

    private func decide(_ after: AfterRequest,
                        _ decision: AfterDecision) async {
        notice = nil
        do {
            _ = try await flow.decideAfter(
                applicationId: applicationId,
                afterRequestId: after.id, decision: decision)
        } catch let failure as FormationFailure {
            notice = flow.hasUnknownOutcome(
                RelationshipFlowStore.Slot.decideAfter(after.id))
                ? nil : failure.userMessage
            if failure.requiresRefresh { await refresh() }
        } catch { notice = FormationFailure.generic.userMessage }
    }

    private func block(_ opponent: RelationshipOpponent) async {
        notice = nil
        blocking = nil
        do {
            _ = try await flow.blockMeetingCounterpart(
                applicationId: applicationId,
                targetSlot: opponent.slot)
            notice = tr("차단했어요.")
        } catch let failure as FormationFailure {
            notice = flow.hasUnknownOutcome(
                RelationshipFlowStore.Slot.blockCounterpart(
                    applicationId, slot: opponent.slot))
                ? nil : failure.userMessage
            if failure.requiresRefresh { await refresh() }
        } catch { notice = FormationFailure.generic.userMessage }
    }
}

// MARK: - Friendship list

struct FriendshipListView: View {
    @Bindable var flow: RelationshipFlowStore
    @Environment(\.scenePhase) private var scenePhase

    private var section: RelationshipFlowStore.Section<[FriendshipSummary]> {
        flow.friendshipList
    }
    private var active: [FriendshipSummary] {
        (section.value ?? []).filter(\.isActive)
    }
    private var ended: [FriendshipSummary] {
        (section.value ?? []).filter { !$0.isActive }
    }

    var body: some View {
        FormationScreen {
            if let friendships = section.value {
                if section.failure != nil {
                    failureRow {
                        Task { await flow.refreshFriendships() }
                    }
                }
                if friendships.isEmpty {
                    ContentUnavailableView {
                        Label(tr("아직 친구가 없어요"),
                              systemImage: "person.2")
                    } description: {
                        Text(tr("만남 뒤 서로 호감이 성립되고 애프터가 수락되면 여기에 표시돼요."))
                    }
                }
                ForEach(active) { friendship in
                    friendshipRow(friendship)
                }
                if !ended.isEmpty {
                    Text(tr("종료된 친구"))
                        .font(.headline)
                        .frame(maxWidth: .infinity,
                               alignment: .leading)
                    ForEach(ended) { friendship in
                        friendshipRow(friendship)
                    }
                }
            } else if section.failure != nil {
                relationshipFailureView {
                    Task { await flow.refreshFriendships() }
                }
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 40)
                OnboardingCaption(
                    text: tr("친구 목록을 불러오고 있어요"))
            }
        }
        .navigationTitle(tr("내 친구"))
        .task { await flow.refreshFriendships() }
        .refreshable { await flow.refreshFriendships() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task { await flow.refreshFriendships() }
            }
        }
    }

    private func friendshipRow(
        _ friendship: FriendshipSummary
    ) -> some View {
        NavigationLink {
            FriendshipDetailView(
                flow: flow, friendshipId: friendship.id)
        } label: {
            formationCard {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            Text(tr("\(friendship.displayName)님"))
                                .font(.headline)
                                .foregroundStyle(.primary)
                            PlanStatusPill(
                                text: friendship.isActive
                                    ? tr("친구") : tr("종료됨"),
                                emphasized: friendship.isActive)
                        }
                        Text(preview(friendship))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
            }
        }
        .buttonStyle(.plain)
    }

    private func preview(_ friendship: FriendshipSummary) -> String {
        if let last = friendship.lastMessage {
            if last.deleted { return tr("삭제된 메시지예요.") }
            if let body = last.body {
                return last.isMine ? tr("나: \(body)") : body
            }
        }
        return friendship.isActive
            ? tr("개인 채팅에서 대화를 시작해 보세요.")
            : tr("종료된 친구 관계예요.")
    }
}

// MARK: - Report sheet (shared)

struct RelationshipReportView: View {
    @Bindable var flow: RelationshipFlowStore
    let applicationId: UUID
    let slot: String
    let nickname: String
    @State private var reason: FormationReportReason?
    @State private var statement = ""
    @State private var notice: String?
    @State private var submitted = false
    @Environment(\.dismiss) private var dismiss

    private var mutationSlot: String {
        RelationshipFlowStore.Slot.reportCounterpart(
            applicationId, slot: slot)
    }

    var body: some View {
        FormationScreen {
            if let notice {
                OnboardingCaption(text: notice, isWarning: true)
            }
            formationCard {
                VStack(alignment: .leading, spacing: 10) {
                    Text(tr("\(nickname)님을 신고할까요?"))
                        .font(.headline)
                    Text(tr("신고 내용은 운영 검토에만 쓰이고, 상대에게 알리지 않아요. 신고만으로 차단되지는 않아요."))
                        .font(.footnote).foregroundStyle(.secondary)
                    ForEach(FormationReportReason.allCases,
                            id: \.self) { candidate in
                        Button {
                            reason = candidate
                        } label: {
                            HStack {
                                Text(candidate.label)
                                    .foregroundStyle(.primary)
                                Spacer(minLength: 0)
                                if reason == candidate {
                                    Image(systemName: "checkmark")
                                        .foregroundStyle(
                                            ReelBrand.accent)
                                        .accessibilityHidden(true)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(
                            reason == candidate
                                ? .isSelected : [])
                    }
                    TextField(
                        tr("자세한 내용을 적어 주세요 (기타는 필수)"),
                        text: $statement, axis: .vertical)
                        .textFieldStyle(.roundedBorder)
                    if submitted {
                        Label(tr("신고가 접수됐어요."),
                              systemImage: "checkmark.circle.fill")
                            .font(.subheadline.weight(.semibold))
                        WaitAction(symbol: "", title: tr("닫기")) {
                            dismiss()
                        }
                    } else {
                        OnboardingPrimaryButton(
                            title: flow.hasUnknownOutcome(
                                mutationSlot)
                                ? tr("같은 신고로 다시 확인")
                                : tr("신고하기"),
                            isWide: true, showsArrow: false,
                            isBusy: flow.isBusy(mutationSlot)
                        ) {
                            Task { await submit() }
                        }
                        .disabled(
                            flow.isBusy(mutationSlot)
                            || !FormationReportValidation
                                .isSubmittable(
                                    reason: reason,
                                    statement: statement))
                    }
                }
            }
        }
        .navigationTitle(tr("신고하기"))
        .announcesWarning(notice)
    }

    private func submit() async {
        guard let reason else { return }
        notice = nil
        do {
            _ = try await flow.reportMeetingCounterpart(
                applicationId: applicationId, targetSlot: slot,
                reason: reason, statement: statement)
            submitted = true
        } catch let failure as FormationFailure {
            notice = flow.hasUnknownOutcome(mutationSlot)
                ? nil : failure.userMessage
        } catch { notice = FormationFailure.generic.userMessage }
    }
}

// MARK: - Shared failure view

func relationshipFailureView(
    retry: @escaping () -> Void
) -> some View {
    ContentUnavailableView {
        Label(tr("불러오지 못했어요"),
              systemImage: "wifi.exclamationmark")
    } description: {
        Text(tr("연결을 확인하고 다시 시도해 주세요."))
    } actions: {
        Button(tr("다시 시도")) { retry() }
            .buttonStyle(.bordered)
    }
}
