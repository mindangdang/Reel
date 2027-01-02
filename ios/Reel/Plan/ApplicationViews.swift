import SwiftUI

// S1-E Application / Consent / Reservation screens.
// 보내고 받은 신청을 카드로 넘겨 보며 답한다. 모양은 우리 앱의 신청 현황(Explore/ApplyViews)과 같고, 자료와 요청은 PlanFlowStore가 맡는다.
//
// Privacy projection rules rendered here (PP-OD-07-S1): my team's
// individual consent rows are visible inside my team; the opponent
// team is only an aggregate progress state. Decline/withdraw shows
// the other side a result only, so there is no reason field.
// A tentative reservation is never presented as a confirmed
// Meeting; payment itself lives in ServerMeetingView, this surface
// only shows the payment-pending state and its server-issued deadline.

/// 이 팀이 보내고 받은 신청들. 진행 중인 것은 카드로 넘겨 보고, 끝난 것은 "지난 신청"에 모은다.
struct ServerApplicationListView: View {
    @Bindable var store: FormationHomeStore
    let teamId: UUID

    var body: some View { ApplicationCards(store: store, teamId: teamId) }
}

/// 신청 하나
struct ServerApplicationDetailView: View {
    @Bindable var store: FormationHomeStore
    /// Owning team when known; nil when resolved from the
    /// inbox after team dissolution. Only team-list refreshes
    /// are skipped then.
    let teamId: UUID?
    let applicationId: UUID

    var body: some View { ApplicationCards(store: store, teamId: teamId, only: applicationId) }
}

// MARK: - 신청 카드

private struct ApplicationCards: View {
    @Bindable var store: FormationHomeStore
    let teamId: UUID?
    /// 있으면 이 신청 하나만 본다. 없으면 팀의 신청을 모두 넘겨 본다.
    var only: UUID?

    /// 카드 한 장: 목록에서 온 요약과, 따로 읽은 자세한 내용
    private struct Page: Identifiable {
        let key: UUID
        var summary: ApplicationSummary?
        var detail: ApplicationDetail?
        var failure: FormationFailure?
        var id: String { key.uuidString }
        /// 지금 아는 가장 자세한 상태
        var one: ApplicationSummary? { detail?.summary ?? summary }
        var needsMe: Bool { one?.needsMe == true }
    }
    private struct MeetingRoute: Hashable { let id: UUID }
    /// 하고 있는 일. 누른 단추에만 도는 표시를 보여 준다.
    private enum Work { case agree, decline, withdraw }

    /// 옆으로 넘겨 지금 보고 있는 신청과, 넘긴 정도
    @State private var current: String?
    @State private var page: CGFloat = 0
    /// 지금 보는 신청을 아래로 내리는 중인지. 그동안 아래 단추가 작아진다.
    @State private var isLow = false
    /// 화면을 열었을 때의 차례. 답할 때마다 카드가 자리를 바꾸지 않게 하고, 새로 온 신청은 뒤에 붙인다.
    @State private var order: [UUID] = []
    /// 내가 끝냈거나, 끝난 것을 확인한 신청. 카드에서 뺀다.
    @State private var dropped: Set<UUID> = []
    /// 이번에 들어와서 다시 읽은 신청. 다시 읽기 전에는 지난번에 받아 둔 카드를 보여 주지 않는다.
    @State private var checked: Set<UUID> = []
    @State private var isChecking = false
    @State private var photos = PhotoBook()
    @State private var warning: String?
    @State private var busy: Work?
    /// 거절하거나 취소하는 동안의 카드. 끝난 신청은 상대 팀의 정보가 바로 비므로, 카드가 빠질 때까지 보던 모습 그대로 둔다.
    @State private var frozen: (detail: ApplicationDetail, team: CandidateTeam)?
    /// 확인 창에서 묻고 있는 신청. 창이 떠 있는 사이 내용이 바뀌어도, 물어본 그 신청의 그 조건에만 답한다.
    @State private var asked: ApplicationDetail?
    @State private var asksAgree = false
    @State private var asksDecline = false
    @State private var asksWithdraw = false
    @State private var meeting: MeetingRoute?
    @State private var showsPast = false
    @State private var safetyApplicationId: UUID?
    @Environment(\.scenePhase) private var scenePhase

    private var flow: PlanFlowStore { store.planFlow }
    private var section: PlanFlowStore.Section<[ApplicationSummary]> { teamId.map { flow.applicationList(teamId: $0) } ?? .init() }
    private var listed: [ApplicationSummary] { section.value ?? [] }
    private var past: [ApplicationSummary] { listed.filter(\.isPast).sorted { $0.updatedAt > $1.updatedAt } }
    private var pages: [Page] {
        func page(_ id: UUID, _ summary: ApplicationSummary?) -> Page { Page(key: id, summary: summary, detail: frozen?.detail.id == id ? frozen?.detail : flow.applicationDetails[id], failure: flow.applicationDetailFailures[id]) }
        if let only { return [page(only, nil)] }
        let kept = order.compactMap { id in listed.first { $0.id == id } }, new = Self.sorted(listed.filter { !$0.isPast && !order.contains($0.id) })
        return (kept + new).filter { !dropped.contains($0.id) }.map { page($0.id, $0) }
    }
    /// 지금 눈에 보이는 신청. 아래 단추는 모두 여기에 답한다.
    private var shown: Page? { CardPager<Page, EmptyView>.shown(in: pages, page: page, current: current) }
    private var gone: [String] { let all = pages; return only != nil ? [] : order.filter { id in !all.contains { $0.key == id } }.map(\.uuidString) }
    private var photoIds: Set<UUID> { Set(pages.compactMap(\.detail).flatMap(\.opponentMembers).flatMap(\.photos).map(\.id)) }
    private var mateName: String { store.mateName(of: teamId) }

    /// 내가 답할 것부터, 그다음은 1만 원을 맡길 것, 나머지는 새 것부터
    private static func sorted(_ all: [ApplicationSummary]) -> [ApplicationSummary] {
        func rank(_ one: ApplicationSummary) -> Int { one.needsMe ? 0 : one.status == .paymentPending ? 1 : 2 }
        return all.sorted { rank($0) == rank($1) ? $0.updatedAt > $1.updatedAt : rank($0) < rank($1) }
    }

    var body: some View {
        ZStack {
            if only == nil, section.failure?.isDefinitiveDenial == true {
                BrowseNotice(title: tr("더 이상 이용할 수 없어요"), detail: tr("이 팀의 신청을 볼 수 없어요."), word: poster("다음에")) { EmptyView() }
            } else if only == nil, section.failure != nil {
                BrowseNotice(title: tr("신청을 불러오지 못했어요"), detail: tr("연결을 확인하고 다시 시도해 주세요."), word: poster("다시한번")) { retry }
            } else if !pages.isEmpty {
                cards.transition(.opacity)
            } else if section.value != nil {
                nothing.transition(.opacity)
            } else {
                ProgressView().tint(.white).accessibilityLabel(tr("신청을 불러오고 있어요")).transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.smooth(duration: 0.35), value: pages.isEmpty)
        .animation(.smooth(duration: 0.35), value: section.value == nil)
        .navigationTitle(tr("신청 현황"))
        .modifier(ServerGround(tone: shown?.one?.status.tone ?? .forest))
        // 차단했거나 계정이 바뀌어 받아 둔 것을 모두 버렸다. 붙잡고 있던 상대 팀의 모습과 묻고 있던 창도 바로 놓는다.
        .onChange(of: flow.photoCacheEpoch) {
            (frozen, asked) = (nil, nil)
            (asksAgree, asksDecline, asksWithdraw) = (false, false, false)
            photos.keep([])
            checked = []
        }
        .toolbar {
            if let shown, flow.hasSafetyActions(applicationId: shown.key),
               checked.contains(shown.key) || flow.hasPendingSafetyAction(applicationId: shown.key),
               only != nil || section.failure == nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(tr("신고·차단"), systemImage: "shield") { safetyApplicationId = shown.key }
                        .disabled(busy != nil)
                        .accessibilityIdentifier("foundation-application-safety")
                }
            }
            if only == nil, !past.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(tr("지난 신청"), systemImage: "clock.arrow.circlepath") { showsPast = true }
                }
            }
        }
        .sheet(isPresented: Binding(
            get: { safetyApplicationId != nil },
            set: { if !$0 { safetyApplicationId = nil } }
        )) {
            if let safetyApplicationId {
                ApplicationSafetySheet(store: store, applicationId: safetyApplicationId, reload: load)
            }
        }
        .navigationDestination(isPresented: $showsPast) { if let teamId { PastApplicationsView(store: store, teamId: teamId) } }
        .navigationDestination(item: $meeting) { ServerMeetingView(store: store, teamId: teamId, applicationId: $0.id) }
        .task { await load() }
        // Relaunch / foreground recovery: the server projection is re-read; nothing is restored from a local cache.
        .onChange(of: scenePhase) { _, phase in if phase == .active { Task { await load() } } }
        .onChange(of: listed, initial: true) { _, listed in
            order += Self.sorted(listed.filter { !$0.isPast && !order.contains($0.id) }).map(\.id)
            // 목록이 알려 준 상태가 받아 둔 내용과 다르면 그 신청을 다시 읽는다.
            for one in listed {
                if let detail = flow.applicationDetails[one.id]?.summary, detail.status != one.status || detail.myConsentState != one.myConsentState || detail.snapshot?.digest != one.snapshot?.digest || detail.updatedAt < one.updatedAt { checked.remove(one.id) }
            }
            check()
        }
        .onChange(of: photoIds) { _, ids in photos.keep(ids) }
        // 다른 팀으로 넘기면 앞 팀에서 실패한 말은 지운다.
        .onChange(of: shown?.id) { warning = nil }
        .onChange(of: gone) { page = CGFloat(pages.firstIndex { $0.id == current } ?? 0) }
        .announcesWarning(warning)
    }

    // MARK: 화면

    private var cards: some View {
        CardPager(items: pages, gone: Binding { gone } set: { _ in }, current: $current, page: $page, isLocked: busy != nil) { one in
            if one.one == nil, let failure = one.failure {
                // 확정된 거절은 연결 문제가 아니다: 다시 시도하라고 하지 않는다.
                if failure.isDefinitiveDenial {
                    BrowseNotice(title: tr("더 이상 이용할 수 없어요"), detail: failure.text, word: poster("다음에")) { EmptyView() }
                } else {
                    BrowseNotice(title: tr("신청을 불러오지 못했어요"), detail: tr("연결을 확인하고 다시 시도해 주세요."), word: poster("다시한번")) { retry }
                }
            } else if let now = one.one {
                TeamCardContent(title: title(of: now), team: team(of: one), caption: caption(of: now), status: status(of: now), warning: one.id == shown?.id ? warning ?? problem(with: one) : nil,
                                isOver: now.status.isEnded, consent: consent(of: one.detail), asking: checked.contains(one.key) ? asking(one) : nil, facts: one.detail?.summary.snapshot.map { CollageFacts(meeting: TeamPlan($0)) }, allowsTurning: pages.count == 1,
                                bake: { CandidateArt.info(for: $0, isKept: false) }, isLoading: !checked.contains(one.key), onRefresh: { await load() },
                                isLow: one.id == shown?.id ? $isLow : .constant(false))
            } else {
                ProgressView().tint(.white).accessibilityLabel(tr("신청 상태를 불러오고 있어요")).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onboardingTopFade()
        .onboardingBottomBar { if let shown { footer(for: shown).animation(.smooth(duration: 0.3), value: shown.needsMe).environment(\.isSlim, isLow) } }
        .onChange(of: shown?.id) { isLow = false }
    }

    private var nothing: some View {
        let published = teamId.flatMap { flow.planList(teamId: $0).value?.plans.filter { $0.status == .published } } ?? []
        let detail = store.isRestrictedExisting ? tr("이용이 제한되어 새로 신청할 수 없어요.") : tr("상대 팀을 둘러보고 신청해 보세요.")
        return BrowseNotice(title: tr("진행 중인 신청이 없어요"), detail: detail, word: poster("같이놀자"), onRefresh: { await load() }) {
            if !store.isRestrictedExisting, let teamId {
                if published.count == 1, let plan = published.first {
                    NavigationLink { ServerDiscoveryView(store: store, basisPlan: plan) } label: { OnboardingSecondaryLabel(title: tr("맞는 팀 둘러보기")) }.onboardingSecondaryButton()
                } else {
                    NavigationLink { ServerPlanListView(store: store, teamId: teamId) } label: { OnboardingSecondaryLabel(title: tr("우리 팀 약속")) }.onboardingSecondaryButton()
                }
            }
        }
    }

    private var retry: some View {
        Button { Task { await load() } } label: { OnboardingSecondaryLabel(title: tr("다시 시도")) }.onboardingSecondaryButton()
    }

    private func team(of one: Page) -> CandidateTeam {
        if let frozen, frozen.detail.id == one.key { return frozen.team }
        return one.detail.map { detail in CandidateTeam(detail) { photos.image($0, from: flow.cachedPhoto(photoId: $0, applicationId: detail.id)) } }
            ?? CandidateTeam(id: one.id, name: one.one?.opponentTeamName ?? "", intro: "", members: [], days: [], activities: [], area: "")
    }

    private func consent(of detail: ApplicationDetail?) -> ConsentLine? {
        guard let detail, [.applied, .consenting, .reconsentRequired].contains(detail.summary.status), !detail.myTeamConsents.isEmpty else { return nil }
        return ConsentLine(mateName: mateName, mine: detail.summary.myConsentState == .consented, mate: detail.mateAgreed, theirs: detail.opponentProgress == .complete)
    }

    /// 진행 중인 신청: 두 사람의 사진 아래에 만나는 때를 큰 글자로 세운다. 답하는 기한은 단추 바로 위에 있다.
    private func asking(_ page: Page) -> TeamCardContent.Asking? {
        guard let one = page.detail, let terms = one.summary.snapshot, one.summary.status.isActive || one.summary.status == .confirmed else { return nil }
        let line = consent(of: one), needsMe = one.summary.needsMe
        // 누가 남았는지: 내 차례이면 늘, 기다리는 중이면 제목이 말하지 않는 때(우리 팀원도 상대 팀도 아직)에만 적는다.
        let left = line.flatMap { needsMe || $0.mine && !$0.mate && !$0.theirs ? $0.sentence : nil }
        return .init(terms: TeamPlan(terms), guide: [left, needsMe ? nil : status(of: one.summary)].compactMap { $0 }.joined(separator: "\n"))
    }

    // MARK: 말

    private func title(of one: ApplicationSummary) -> String {
        let name = one.opponentTeamName
        switch one.status {
        // 동의가 끝난 것, 시간을 임시로 잡은 것, 미팅이 확정된 것은 서로 다른 단계다.
        case .consentComplete: return tr("네 명이 모두\n동의했어요!")
        case .paymentPending: return isReleased(one.id) ? tr("임시 예약이 해제됐어요") : tr("임시 예약이 잡혔어요")
        case .confirmed: return tr("미팅이\n확정됐어요!")
        case .completed: return tr("미팅이\n끝났어요")
        case .cancelled: return tr("미팅이\n취소됐어요")
        case .declined, .withdrawn, .expired, .invalidated, .paymentFailed, .ended: return tr("이 신청은\n마무리됐어요")
        case .unknown: return tr("상태를 확인하고 있어요.")
        case .reconsentRequired where one.needsMe: return tr("약속이 바뀌었어요\n다시 확인해 주세요")
        case .applied, .consenting, .reconsentRequired:
            guard !name.isEmpty else { return tr("신청 상태") }
            if one.needsMe { return one.direction == .received ? tr("\(name) 팀이\n같이 놀자고 했어요") : tr("\(mateName) 님이\n\(name) 팀에 신청했어요") }
            return flow.applicationDetails[one.id]?.waitsForMate == true ? tr("\(mateName) 님의 동의를\n기다리고 있어요") : tr("\(name) 팀의\n답을 기다리고 있어요")
        }
    }

    /// 만남 조건 두 줄
    private func caption(of one: ApplicationSummary) -> String {
        (one.snapshot.map { [$0.whenText, $0.whereAndWhat] } ?? []).joined(separator: "\n")
    }

    /// 조건 아래 한 줄: 언제까지 무엇을 하는지
    private func status(of one: ApplicationSummary) -> String? {
        switch one.status {
        case .paymentPending where isReleased(one.id): tr("상태를 확인하고 있어요.")
        case .paymentPending:
            if let until = one.paymentDeadline, let won = one.snapshot?.depositAmountKRW {
                tr("\(until.nearText)까지 네 명이 \(won.formatted())원씩 맡기면 확정돼요. 기한이 지나면 예약이 풀려요.")
            } else { tr("네 명이 모두 맡기면 확정돼요. 아직 확정된 건 아니에요.") }
        case .consentComplete: tr("겹치는 일정이 없는지 확인하고 있어요. 아직 확정된 건 아니에요.")
        case .reconsentRequired where isPlanClosed(one.id): tr("약속이 다시 공개된 뒤에 동의할 수 있어요.")
        case .applied, .consenting, .reconsentRequired: one.consentDeadline.map { one.needsMe ? tr("\($0.nearText)까지 답해 주세요") : tr("\($0.nearText)까지 기다려요") }
        case .cancelled, .completed: tr("환불 상태는 결제 내역에서 볼 수 있어요.")
        case .declined, .withdrawn, .expired, .invalidated, .paymentFailed, .ended: tr("친구와의 약속은 그대로예요.")
        case .confirmed, .unknown: nil
        }
    }

    /// 임시로 잡아 둔 시간이 풀렸다(기한이 지났거나 겹쳤다). 신청의 상태가 바뀌어 오기 전에도 잡혀 있다고 하지 않는다.
    private func isReleased(_ id: UUID) -> Bool { flow.applicationDetails[id]?.reservation?.state == .released }

    /// 고치느라 닫아 둔 우리 약속이 아직 다시 공개되지 않았다. 상대 팀의 약속이 닫혀 있는지는 답해 보아야 안다.
    private func isPlanClosed(_ id: UUID) -> Bool {
        guard let teamId, let mine = flow.applicationDetails[id]?.myPlanId, let plan = flow.planList(teamId: teamId).value?.plans.first(where: { $0.id == mine }) else { return false }
        return plan.status != .published
    }

    /// 카드 아래에 알려야 할 문제: 답이 갔는지 모르거나, 다시 읽지 못했다.
    private func problem(with one: Page) -> String? {
        if let detail = one.detail, unsure(detail) != nil { return tr("답이 갔는지 확인하지 못했어요. 한 번 더 눌러 확인해 주세요.") }
        return one.failure != nil && checked.contains(one.key) ? tr("일부 정보를 불러오지 못했어요.") : nil
    }

    // MARK: 단추

    /// 보냈는데 결과를 모르는 답. 같은 요청으로만 다시 확인한다.
    private func unsure(_ one: ApplicationDetail) -> Work? {
        // 맡기는 단계로 넘어갔으면 앞의 답은 더 확인할 것이 없다. 맡기러 가는 길을 막지 않는다.
        guard !store.isRestrictedExisting, one.summary.status.isActive, one.summary.status != .paymentPending else { return nil }
        if flow.hasUnknownOutcome(PlanFlowStore.Slot.decline(one.id)) { return .decline }
        if flow.hasUnknownOutcome(PlanFlowStore.Slot.withdraw(one.id)) { return .withdraw }
        return one.summary.needsMe && flow.hasUnknownOutcome(PlanFlowStore.Slot.consent(one)) ? .agree : nil
    }

    @ViewBuilder
    private func footer(for page: Page) -> some View {
        if pages.count > 1 { PageDots(ids: pages.map(\.id), shown: page.id, marked: Set(pages.filter(\.needsMe).map(\.id))).padding(.bottom, 6) }
        if page.one != nil, page.failure != nil, checked.contains(page.key) { ServerAction(title: tr("다시 시도")) { Task { await load() } } }
        // 다시 읽기 전에는 지난번에 받아 둔 조건에 답하지 못하게 단추를 내놓지 않는다.
        if let one = page.detail, checked.contains(page.key), page.failure == nil, (only != nil || section.failure == nil) {
            let status = one.summary.status
            if let work = unsure(one) {
                OnboardingPrimaryButton(title: tr("다시 확인하기"), showsArrow: false, isBusy: busy != nil) { run(work, one) }
            } else if status.isEnded || status == .completed {
                if only == nil { OnboardingPrimaryButton(title: tr("확인"), showsArrow: false) { leave(one.id) } }
                if status.opensMeetingDetail { QuietButton(title: tr("결제 내역 보기")) { meeting = MeetingRoute(id: one.id) }.accessibilityIdentifier("foundation-application-meeting") }
            } else if status == .paymentPending || status == .confirmed {
                OnboardingPrimaryButton(title: status == .confirmed ? tr("미팅 보기") : tr("이어서 하기")) { meeting = MeetingRoute(id: one.id) }
                    .accessibilityIdentifier("foundation-application-meeting")
            } else if store.isRestrictedExisting {
                OnboardingCaption(text: tr("이용이 제한되어 신청에 답할 수 없어요."), isWarning: true)
            } else if one.summary.needsMe {
                if one.summary.snapshot == nil {
                    OnboardingCaption(text: tr("약속 조건을 확인할 수 없어요. 다시 불러와 주세요."), isWarning: true)
                    retry
                }
                if let status = self.status(of: one.summary) {
                    Text(status).font(.footnote.weight(.semibold)).multilineTextAlignment(.center).dynamicTypeSize(...DynamicTypeSize.accessibility1)
                }
                OnboardingButtonPair {
                    if one.summary.direction == .received { decline(one) } else { withdraw(one) }
                    OnboardingPrimaryButton(title: tr("동의하기"), showsArrow: false, isBusy: busy == .agree) { asked = one; asksAgree = true }
                        .disabled(busy != nil || one.summary.snapshot == nil || (status == .reconsentRequired && isPlanClosed(one.id)))
                        .accessibilityIdentifier("foundation-application-consent")
                        .confirmationDialog(tr("\((asked ?? one).summary.opponentTeamName) 팀과의 약속에 동의할까요?"), isPresented: $asksAgree, titleVisibility: .visible, presenting: asked) { asked in
                            Button(tr("동의하기")) { run(.agree, asked) }
                            Button(tr("취소"), role: .cancel) {}
                        } message: { asked in
                            // 화면의 큰 글자에는 끝나는 시각이 없다. 동의하기 바로 앞에서 정확한 때를 한 번 보여 준다.
                            Text([asked.summary.snapshot?.whenText, asked.summary.snapshot?.whereAndWhat,
                                  asked.summary.snapshot.map { tr("네 명이 모두 동의하면 한 사람에 \($0.depositAmountKRW.formatted())원을 맡겨요. 참석하면 만난 뒤에 환불 절차가 진행돼요.") },
                                  tr("정확한 장소는 확정된 뒤 정해요. 조건이 바뀌면 다시 동의가 필요해요.")].compactMap { $0 }.joined(separator: "\n"))
                        }
                }
            } else if status.isActive {
                if one.summary.direction == .received { decline(one, isQuiet: true) } else { withdraw(one, isQuiet: true) }
            }
        }
    }

    /// 받은 신청을 거절한다. 이미 동의했으면 그 동의를 거둔다.
    private func decline(_ one: ApplicationDetail, isQuiet: Bool = false) -> some View {
        answer(isQuiet ? tr("동의 취소하기") : tr("거절하기"), .decline, one, isQuiet: isQuiet) { asksDecline = true }
            .accessibilityIdentifier("foundation-application-decline")
            .confirmationDialog(isQuiet ? tr("동의를 취소할까요?") : tr("\((asked ?? one).summary.opponentTeamName) 팀과의 약속을 거절할까요?"), isPresented: $asksDecline, titleVisibility: .visible, presenting: asked) { asked in
                Button(isQuiet ? tr("동의 취소하기") : tr("거절하기"), role: .destructive) { run(.decline, asked) }
                Button(tr("그대로 두기"), role: .cancel) {}
            } message: { _ in
                Text(tr("상대 팀에게는 결과만 알려지고, 누가 거절했는지는 공개되지 않아요."))
            }
    }

    /// 우리가 보낸 신청을 취소한다.
    private func withdraw(_ one: ApplicationDetail, isQuiet: Bool = false) -> some View {
        answer(tr("신청 취소하기"), .withdraw, one, isQuiet: isQuiet) { asksWithdraw = true }
            .accessibilityIdentifier("foundation-application-withdraw")
            .confirmationDialog(tr("신청을 취소할까요?"), isPresented: $asksWithdraw, titleVisibility: .visible, presenting: asked) { asked in
                Button(tr("신청 취소하기"), role: .destructive) { run(.withdraw, asked) }
                Button(tr("그대로 두기"), role: .cancel) {}
            } message: { _ in
                Text(tr("상대 팀에게는 결과만 알려지고, 이유는 공개되지 않아요."))
            }
    }

    @ViewBuilder
    private func answer(_ title: String, _ work: Work, _ one: ApplicationDetail, isQuiet: Bool, ask: @escaping () -> Void) -> some View {
        if isQuiet {
            QuietButton(title: title) { asked = one; ask() }
                .opacity(busy == nil ? 1 : 0)
                .overlay { if busy != nil { ProgressView().tint(.white) } }
                .disabled(busy != nil)
        } else {
            Button { asked = one; ask() } label: { OnboardingSecondaryLabel(title: title, isBusy: busy == work) }
                .onboardingSecondaryButton()
                .disabled(busy != nil)
        }
    }

    // MARK: 하는 일

    /// 목록과 카드들을 다시 읽는다. 들어올 때마다, 앱에 돌아왔을 때, 끌어 내렸을 때.
    private func load() async {
        if let teamId {
            await flow.refreshApplications(teamId: teamId)
            if !store.isRestrictedExisting, (listed.isEmpty || listed.contains(where: { $0.status == .reconsentRequired })) {
                await flow.refreshPlans(teamId: teamId)
            }
        }
        checked = []
        check()
        while isChecking, let shown, !checked.contains(shown.key), !Task.isCancelled { try? await Task.sleep(for: .seconds(0.1)) }
    }

    /// 아직 다시 읽지 않은 신청을 보고 있는 것부터 하나씩 읽는다. 사진도 다시 허락받는다.
    private func check() {
        guard !isChecking else { return }
        isChecking = true
        Task {
            defer { isChecking = false }
            while let next = ([shown].compactMap { $0 } + pages).first(where: { !checked.contains($0.key) })?.key {
                await flow.refreshApplication(id: next)
                // 사진이 오래 걸리면 기다리지 않고 카드부터 보여 준다.
                let limit = Task { if (try? await Task.sleep(for: .seconds(2.5))) != nil { checked.insert(next) } }
                await flow.revalidatePhotos(applicationId: next)
                limit.cancel()
                checked.insert(next)
            }
        }
    }

    private func run(_ work: Work, _ one: ApplicationDetail) {
        // 답이 가는 동안 다시 누른 것과, 묻는 사이 끝난 신청에 한 답은 받지 않는다.
        guard busy == nil, !store.isRestrictedExisting, (only != nil || section.failure == nil),
              flow.applicationDetailFailures[one.id] == nil,
              flow.applicationDetails[one.id]?.summary.status.isActive == true else { return }
        busy = work
        warning = nil
        if work != .agree, only == nil, let page = pages.first(where: { $0.key == one.id }) { frozen = (one, team(of: page)) }
        Task {
            defer {
                busy = nil
                if dropped.contains(one.id) {
                    // 카드가 다 빠진 뒤에 놓는다.
                    Task { try? await Task.sleep(for: .seconds(0.4)); if frozen?.detail.id == one.id { frozen = nil } }
                } else { frozen = nil }
            }
            do {
                switch work {
                case .agree: try await flow.consent(one); Haptic.success()
                case .decline: try await flow.decline(one)
                case .withdraw: try await flow.withdraw(one)
                }
                if work != .agree, only == nil { leave(one.id) }
                if let teamId { await flow.refreshApplications(teamId: teamId) }
            } catch FormationFlowError.payloadMismatch {
                await flow.refreshApplication(id: one.id)
                fail(tr("그 사이 약속이 바뀌었어요. 바뀐 내용을 보고 다시 답해 주세요."))
            } catch let failure as FormationFailure {
                if failure.requiresRefresh { checked.remove(one.id); check() }
                // 결과를 모르는 답은 단추가 "다시 확인하기"로 바뀌고, 까닭도 그 자리에 나온다.
                if let now = flow.applicationDetails[one.id], unsure(now) != nil { return Haptic.warning() }
                if work == .agree, failure == .invalidState, one.summary.status == .reconsentRequired { return fail(tr("약속이 다시 공개된 뒤에 동의할 수 있어요.")) }
                fail(failure == .versionConflict ? tr("그 사이 약속이 바뀌었어요. 바뀐 내용을 보고 다시 답해 주세요.") : failure.text)
            } catch { fail(tr("답을 보내지 못했어요. 다시 눌러 주세요.")) }
        }
    }

    private func fail(_ message: String) {
        Haptic.warning()
        warning = message
    }

    /// 끝난 신청을 카드에서 빼고 옆 신청을 보여 준다.
    private func leave(_ id: UUID) {
        let all = pages, place = all.firstIndex { $0.key == id } ?? 0, rest = all.filter { $0.key != id }
        withAnimation(.smooth(duration: 0.35)) {
            _ = dropped.insert(id)
            if !rest.isEmpty { current = rest[min(place, rest.count - 1)].id }
        }
    }
}

extension ApplicationSummary {
    /// 내가 답할 차례다. 1만 원을 맡기는 단계에서는 더 답할 것이 없다.
    fileprivate var needsMe: Bool { status.isActive && status != .paymentPending && myConsentState == .pending }
    fileprivate var isPast: Bool { status.isEnded || status == .completed }
}

extension ApplicationDetail {
    fileprivate var mateAgreed: Bool { myTeamConsents.first { !$0.isMe }?.state == .consented }
    /// 상대 팀은 다 동의했고, 우리 팀원만 남았다.
    fileprivate var waitsForMate: Bool { opponentProgress == .complete && !mateAgreed }
}

// MARK: - 지난 신청

/// 끝난 신청들. 서버는 끝난 신청의 상대 이름과 조건, 끝난 까닭을 주지 않으므로 언제 오간 신청인지와 결과만 보인다.
private struct PastApplicationsView: View {
    @Bindable var store: FormationHomeStore
    let teamId: UUID

    private var past: [ApplicationSummary] {
        (store.planFlow.applicationList(teamId: teamId).value ?? []).filter(\.isPast).sorted { $0.updatedAt > $1.updatedAt }
    }

    var body: some View {
        List(past) { one in
            NavigationLink { ServerApplicationDetailView(store: store, teamId: teamId, applicationId: one.id) } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(one.opponentTeamName.isEmpty ? (one.direction == .sent ? tr("보낸 신청") : tr("받은 신청")) : one.opponentTeamName).font(.headline)
                    Text([one.updatedAt.formatted(.inApp.month().day()), one.status.label].dotted()).font(.subheadline).foregroundStyle(.vibeSoft)
                }
                .padding(.vertical, 6)
                .accessibilityElement(children: .combine)
            }
            .accessibilityIdentifier("foundation-application-row")
            .listRowBackground(Color.clear)
            .listRowSeparatorTint(.white.opacity(0.16))
        }
        .listStyle(.plain)
        .navigationTitle(tr("지난 신청"))
        .modifier(ServerGround(tone: .calm))
    }
}

// MARK: - 신청 상대 신고·차단

private struct ApplicationSafetySheet: View {
    let store: FormationHomeStore
    let applicationId: UUID
    let reload: @MainActor () async -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var blocking: ApplicationOpponentSlot?
    @State private var notice: String?
    @State private var busy = false

    private var flow: PlanFlowStore { store.planFlow }

    var body: some View {
        NavigationStack {
            FormationScreen(tone: .wine) {
                ServerHead(word: poster("안전"))
                if let notice { OnboardingCaption(text: notice, isWarning: true) }
                if busy { ProgressView().accessibilityLabel(tr("차단 상태를 확인하고 있어요")) }
                if flow.hasSafetyActions(applicationId: applicationId) {
                    ForEach(ApplicationOpponentSlot.allCases, id: \.self) { slot in
                        opponent(slot)
                    }
                } else {
                    OnboardingCaption(text: tr("현재 신고하거나 차단할 수 있는 상대가 없어요."))
                }
            }
            .navigationTitle(tr("신고·차단"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(tr("닫기")) { dismiss() }.disabled(busy)
                }
            }
            .confirmationDialog(tr("이 상대를 차단할까요?"), isPresented: Binding(
                get: { blocking != nil }, set: { if !$0 { blocking = nil } }
            ), titleVisibility: .visible, presenting: blocking) { slot in
                Button(tr("차단하기"), role: .destructive) { Task { await block(slot) } }
                Button(tr("취소"), role: .cancel) {}
            } message: { slot in
                if let name = flow.applicationDetails[applicationId]?.safetyOpponents[slot] {
                    Text(tr("\(name) 님을 차단하면 함께 진행 중인 신청이나 약속이 종료될 수 있어요."))
                }
            }
        }
        .interactiveDismissDisabled(busy)
    }

    @ViewBuilder
    private func opponent(_ slot: ApplicationOpponentSlot) -> some View {
        let nickname = flow.applicationDetails[applicationId]?.safetyOpponents[slot]
        let blockKey = PlanFlowStore.Slot.blockOpponent(applicationId, slot)
        let reportKey = PlanFlowStore.Slot.reportOpponent(applicationId, slot)
        let retryBlock = flow.hasUnknownOutcome(blockKey)
        let retryReport = flow.hasUnknownOutcome(reportKey)
        if nickname != nil || retryBlock || retryReport {
            formationCard {
                VStack(alignment: .leading, spacing: 12) {
                    let label = tr("상대 팀원 \(slot.rawValue.uppercased())")
                    Text(nickname.map { "\($0) · \(label)" } ?? label).font(.headline)
                    if nickname != nil || retryReport {
                        NavigationLink {
                            ApplicationReportView(store: store, applicationId: applicationId, slot: slot)
                        } label: {
                            Label(retryReport ? tr("신고 다시 확인") : tr("신고하기"), systemImage: "flag")
                        }
                        .disabled(busy)
                    }
                    if retryBlock {
                        SafetyUnknownNotice(isBusy: busy, hasUnknownOutcome: true,
                                            retryTitle: tr("차단 다시 확인")) { Task { await block(slot) } }
                    } else if nickname != nil {
                        ServerAction(title: tr("차단하기")) { blocking = slot }.disabled(busy)
                    }
                }
            }
            .disabled(busy)
        }
    }

    private func block(_ slot: ApplicationOpponentSlot) async {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        notice = nil
        do {
            let state = try await flow.blockOpponent(applicationId: applicationId, slot: slot)
            if state == .blocked {
                notice = tr("차단했어요.")
                Haptic.success()
            } else {
                notice = tr("현재 차단 상태가 아니에요.")
            }
        } catch {
            if !flow.hasUnknownOutcome(PlanFlowStore.Slot.blockOpponent(applicationId, slot)) {
                let failure = FormationFailure(error)
                notice = failure.userMessage
                if failure.isDefinitiveDenial { await reload() }
                return
            }
        }
        await reload()
        await flow.refreshMyApplications()
        await flow.refreshDiscovery()
        await store.refresh()
        await store.flow.refreshSafetyLists()
    }
}

private struct ApplicationReportView: View {
    let store: FormationHomeStore
    let applicationId: UUID
    let slot: ApplicationOpponentSlot
    @State private var reason: FormationReportReason?
    @State private var statement = ""
    @State private var payloadKnown = false
    @State private var notice: String?
    @Environment(\.dismiss) private var dismiss

    private var flow: PlanFlowStore { store.planFlow }
    private var key: String { PlanFlowStore.Slot.reportOpponent(applicationId, slot) }

    var body: some View {
        FormationReportForm(
            nickname: flow.applicationDetails[applicationId]?.safetyOpponents[slot],
            reason: $reason, statement: $statement,
            isBusy: flow.isBusy(key), hasUnknownOutcome: flow.hasUnknownOutcome(key),
            isLocked: flow.hasUnknownOutcome(key) && payloadKnown, notice: notice,
            onSubmit: { Task { await submit() } })
            .navigationTitle(tr("신고"))
            .navigationBarTitleDisplayMode(.inline)
    }

    private func submit() async {
        guard !flow.isBusy(key) else { return }
        guard let reason else {
            notice = tr("이전 요청과 같은 신고 사유를 선택해 주세요.")
            return
        }
        notice = nil
        payloadKnown = true
        do {
            try await flow.reportOpponent(applicationId: applicationId, slot: slot,
                                          reason: reason, statement: statement)
            Haptic.success()
            dismiss()
            await store.flow.refreshSafetyLists()
        } catch FormationFlowError.payloadMismatch {
            payloadKnown = false
            notice = tr("이전 요청과 같은 내용으로 입력해 주세요.")
        } catch {
            let failure = FormationFailure(error)
            notice = flow.hasUnknownOutcome(key) ? nil : failure.userMessage
            if failure.isDefinitiveDenial { await flow.refreshApplication(id: applicationId) }
        }
    }
}

// MARK: - 알림에서 들어올 때

/// Inbox destination for application/consent/reservation/meeting:
/// resolves the owning team from the application projection when
/// an active team still holds my Plan, but a completed/refunded
/// Application stays reachable after team dissolution (teamId
/// nil, only the team-list refresh is skipped). Transient
/// resolution failure offers retry; definitive denial is
/// terminal-unavailable.
struct ServerApplicationInboxView: View {
    @Bindable var store: FormationHomeStore
    let applicationId: UUID
    @State private var teamId: UUID?
    @State private var resolved = false
    @State private var failure: FormationFailure?
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ZStack {
            Ground(tone: .forest).ignoresSafeArea()
            if resolved {
                ServerApplicationDetailView(store: store, teamId: teamId, applicationId: applicationId)
            } else if let failure {
                if failure.isDefinitiveDenial {
                    BrowseNotice(title: tr("더 이상 이용할 수 없어요"), detail: failure.text, word: poster("다음에")) { EmptyView() }
                } else {
                    BrowseNotice(title: tr("신청을 불러오지 못했어요"), detail: tr("연결을 확인하고 다시 시도해 주세요."), word: poster("다시한번")) {
                        Button { Task { await resolve() } } label: { OnboardingSecondaryLabel(title: tr("다시 시도")) }.onboardingSecondaryButton()
                    }
                }
            } else {
                ProgressView().tint(.white).accessibilityLabel(tr("신청 상태를 불러오고 있어요"))
            }
        }
        .foregroundStyle(.white)
        .environment(\.vibe, .forest)
        .task { if !resolved { await resolve() } }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active, !resolved {
                Task { await resolve() }
            }
        }
    }

    private func resolve() async {
        failure = nil
        await store.planFlow.refreshApplication(id: applicationId)
        guard store.planFlow.applicationDetails[applicationId] != nil
        else {
            failure = store.planFlow
                .applicationDetailFailures[applicationId] ?? .generic
            return
        }
        // Best-effort owning-team match for list refreshes; a
        // dissolved team (or a relaunch race before teams load)
        // no longer blocks the detail itself.
        if let myPlanId = store.planFlow
            .applicationDetails[applicationId]?.myPlanId {
            for team in store.activeTeams {
                await store.planFlow.refreshPlans(teamId: team.teamId)
                if store.planFlow.planList(teamId: team.teamId).value?
                    .plans.contains(where: { $0.id == myPlanId }) == true {
                    teamId = team.teamId
                    break
                }
            }
        }
        resolved = true
    }
}
