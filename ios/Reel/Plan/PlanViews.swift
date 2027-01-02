import SwiftUI

// S1-C Plan screens. Visual language follows the server Home canon:
// FormationScreen + formationCard (radius 24), FacePair/TeamFace,
// OnboardingCaption, WaitAction, ReelBrand semantic colors only, so
// Dark Mode and Dynamic Type follow the system. Data is only the
// PlanFlowStore server projection (mock fixture in Debug/Demo).

enum PlanFormat {
    static func range(_ startsAt: Date, _ endsAt: Date) -> String {
        let day = startsAt.formatted(date: .abbreviated, time: .omitted)
        let start = startsAt.formatted(date: .omitted, time: .shortened)
        let end = endsAt.formatted(
            date: Calendar.current.isDate(startsAt, inSameDayAs: endsAt) ? .omitted : .abbreviated,
            time: .shortened)
        return "\(day) \(start)–\(end)"
    }
    static func deadline(_ date: Date) -> String {
        date.formatted(date: .abbreviated, time: .shortened)
    }
}

extension PlanStatus {
    var label: String {
        switch self {
        case .draft: tr("작성 중")
        case .published: tr("공개 중")
        case .paused: tr("공개 멈춤")
        case .expired: tr("기간 지남")
        case .closed: tr("종료됨")
        case .unknown: tr("상태 확인 중")
        }
    }
}

extension ApplicationStatus {
    /// 화면의 색. 결제를 기다리는 자리(청록)와 확정된 미팅(파랑)이 색부터 다르다.
    var tone: Tone {
        switch self {
        case .applied, .consenting, .consentComplete, .reconsentRequired, .unknown: .forest
        case .paymentPending: .teal
        case .confirmed: .blue
        default: .calm
        }
    }

    /// 미팅 화면 맨 위의 큰 낱말. 돈과 약속이 걸린 상태라서 늘 화면의 말로 쓴다.
    var bigWord: String {
        switch self {
        case .paymentPending: bigLabel("결제대기")
        case .confirmed: bigLabel("확정")
        case .cancelled: bigLabel("취소됨")
        case .completed, .declined, .withdrawn, .expired, .invalidated, .paymentFailed, .ended: bigLabel("끝났어요")
        case .applied, .consenting, .consentComplete, .reconsentRequired, .unknown: bigLabel("약속")
        }
    }

    var label: String {
        switch self {
        case .applied, .consenting: tr("동의 진행 중")
        case .consentComplete: tr("동의 완료 · 자리 확인 중")
        case .paymentPending: tr("임시 예약 · 결제 대기")
        case .confirmed: tr("미팅 확정")
        case .cancelled: tr("미팅 취소됨")
        case .completed: tr("미팅 완료")
        case .reconsentRequired: tr("조건이 바뀌어 다시 동의가 필요해요")
        case .declined, .withdrawn, .expired, .invalidated, .paymentFailed, .ended:
            tr("마무리됐어요")
        case .unknown: tr("상태 확인 중")
        }
    }
}

/// Small status pill used across Plan/Application rows.
struct PlanStatusPill: View {
    let text: String
    var emphasized = false
    var body: some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .foregroundStyle(emphasized ? AnyShapeStyle(.vibeDeep)
                             : AnyShapeStyle(.primary))
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(emphasized ? AnyShapeStyle(.vibeInk)
                        : AnyShapeStyle(.vibeFaint),
                        in: Capsule())
    }
}

// MARK: - Plan 목록

struct ServerPlanListView: View {
    @Bindable var store: FormationHomeStore
    let teamId: UUID
    @State private var notice: String?
    @Environment(\.scenePhase) private var scenePhase

    private var flow: PlanFlowStore { store.planFlow }
    private var section: PlanFlowStore.Section<TeamPlanList> { flow.planList(teamId: teamId) }

    var body: some View {
        FormationScreen(tone: .navy) {
            if let notice { OnboardingCaption(text: notice, isWarning: true) }
            if let list = section.value {
                if section.failure != nil {
                    failureRow { Task { await flow.refreshPlans(teamId: teamId) } }
                }
                if list.plans.isEmpty {
                    ServerHead(word: poster("새약속"), title: tr("아직 올린 약속이 없어요"), detail: tr("활동·날짜·시간·지역을 골라 약속을 올려 보세요."), height: 150)
                        .padding(.vertical, 12)
                }
                ForEach(list.plans) { plan in
                    NavigationLink {
                        ServerPlanDetailView(store: store, teamId: teamId, planId: plan.id)
                    } label: {
                        PlanRow(plan: plan)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("foundation-plan-row")
                }
                if !store.isRestrictedExisting {
                    NavigationLink {
                        ServerPlanEditorView(store: store, teamId: teamId, plan: nil,
                                             genderOptions: list.genderOptions,
                                             suggestions: list.activitySuggestions)
                    } label: {
                        TextTile(title: tr("새 약속 올리기"), detail: tr("친구와의 약속을 넓혀 상대 팀을 만나요."), symbol: "plus")
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("foundation-plan-create")
                } else {
                    OnboardingCaption(text: tr("이용이 제한되어 새 약속을 올릴 수 없어요."), isWarning: true)
                }
                headerCard(list)
            } else if section.failure?.isDefinitiveDenial == true {
                ServerNotice {
                    Label(tr("더 이상 이용할 수 없어요"), systemImage: "calendar.badge.exclamationmark")
                } description: {
                    Text(tr("이 팀의 약속을 볼 수 없어요."))
                }
            } else if section.failure != nil {
                ServerNotice {
                    Label(tr("약속을 불러오지 못했어요"), systemImage: "wifi.exclamationmark")
                } description: {
                    Text(tr("연결을 확인하고 다시 시도해 주세요."))
                } actions: {
                    Button(tr("다시 시도")) { Task { await flow.refreshPlans(teamId: teamId) } }
                        .buttonStyle(ServerPill())
                }
            } else {
                ProgressView().tint(.white).frame(maxWidth: .infinity).padding(.vertical, 40)
                OnboardingCaption(text: tr("약속을 불러오고 있어요"))
            }
        }
        .navigationTitle(tr("우리 팀 약속"))
        .task { await flow.refreshPlans(teamId: teamId) }
        .refreshable { await flow.refreshPlans(teamId: teamId) }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task { await flow.refreshPlans(teamId: teamId) }
            }
        }
        .announcesWarning(notice)
    }

    private func headerCard(_ list: TeamPlanList) -> some View {
        formationCard {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(tr("공개 중인 약속")).font(.headline)
                    Spacer(minLength: 0)
                    PlanStatusPill(
                        text: tr("\(list.publishedCount)/\(list.publishedLimit)"),
                        emphasized: list.publishedCount >= list.publishedLimit)
                }
                Text(list.publishedCount >= list.publishedLimit
                     ? tr("공개 상한에 닿았어요. 다른 약속을 멈추면 새로 공개할 수 있어요.")
                     : tr("약속을 공개하면 조건이 맞는 상대 팀에게 보여요. 전체 일정이 아니라 고른 시간만 공유해요."))
                    .font(.subheadline).foregroundStyle(.vibeSoft)
            }
        }
    }
}

func failureRow(retry: @escaping () -> Void) -> some View {
    HStack(spacing: 8) {
        OnboardingCaption(text: tr("일부 정보를 불러오지 못했어요."), isWarning: true)
        ServerAction(title: tr("다시 시도"), kind: .small) { retry() }
    }
}

private struct PlanRow: View {
    let plan: PlanSummary
    var body: some View {
        ServerCard(word: plan.startsAt.bigWhen,
                   title: (TermsSnapshot.titles(plan.activityTitles) + [TermsSnapshot.place(plan.regionLabel)]).dotted(),
                   detail: PlanFormat.range(plan.startsAt, plan.endsAt),
                   pill: plan.status.label, isLit: plan.status == .published)
    }
}

// MARK: - Plan 상세

struct ServerPlanDetailView: View {
    @Bindable var store: FormationHomeStore
    let teamId: UUID
    let planId: UUID
    @State private var notice: String?
    @State private var asksClose = false
    /// The publish/approve intent this screen dispatched, fixed
    /// at tap time (action + displayed version). Unknown-outcome
    /// notice/retry bind to it, never to the current projection,
    /// whose `publishRequested`/version may have moved since.
    @State private var publishIntent: PublishIntent?
    /// Inbox-resolved Plan seeding the detail while the team
    /// list loads; never shown after a definitive denial.
    var seedPlan: PlanSummary?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase

    private struct PublishIntent {
        let slot: String
        let plan: PlanSummary
        let isApprove: Bool
    }

    private var flow: PlanFlowStore { store.planFlow }
    private var list: TeamPlanList? { flow.planList(teamId: teamId).value }
    private var plan: PlanSummary? {
        if let listed = list?.plans.first(where: { $0.id == planId }) {
            return listed
        }
        if list == nil,
           flow.planList(teamId: teamId).failure?
               .isDefinitiveDenial != true {
            return seedPlan
        }
        return nil
    }

    private var tone: Tone { plan?.status == .published ? .blue : plan?.status.isEnded == true ? .calm : .navy }

    var body: some View {
        FormationScreen(tone: tone) {
            if let notice { OnboardingCaption(text: notice, isWarning: true) }
            if let plan {
                ServerPoster(when: plan.startsAt, words: ServerPoster.words(activities: plan.activityTitles, region: plan.regionLabel))
                summaryCard(plan)
                if flow.planList(teamId: teamId).failure != nil {
                    failureRow { Task { await flow.refreshPlans(teamId: teamId) } }
                }
                if plan.publishRequested, plan.publishApproval == .awaitingPartner,
                   plan.myPublishApproval == .consented, !plan.status.isEnded, plan.status != .published {
                    formationCard {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(tr("팀원 확인을 기다리고 있어요")).font(.headline)
                            Text(tr("공개 전에 팀원이 약속 내용을 확인해요."))
                                .font(.subheadline).foregroundStyle(.vibeSoft)
                        }
                    }
                }
                if flow.planList(teamId: teamId).failure == nil {
                    actionCard(plan)
                }
            } else if flow.planList(teamId: teamId).hasLoaded || flow.planList(teamId: teamId).failure?.isDefinitiveDenial == true {
                ServerNotice {
                    Label(tr("더 이상 이용할 수 없어요"), systemImage: "calendar.badge.exclamationmark")
                } description: {
                    Text(tr("약속이 종료됐거나 볼 수 없는 상태예요."))
                }
            } else if flow.planList(teamId: teamId).failure != nil {
                ServerNotice {
                    Label(tr("약속을 불러오지 못했어요"), systemImage: "wifi.exclamationmark")
                } description: {
                    Text(tr("연결을 확인하고 다시 시도해 주세요."))
                } actions: {
                    Button(tr("다시 시도")) { Task { await flow.refreshPlans(teamId: teamId) } }
                        .buttonStyle(ServerPill())
                }
            } else {
                ProgressView().tint(.white).frame(maxWidth: .infinity).padding(.vertical, 40)
            }
        }
        .navigationTitle(tr("약속"))
        .task { await flow.refreshPlans(teamId: teamId) }
        .refreshable { await flow.refreshPlans(teamId: teamId) }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task { await flow.refreshPlans(teamId: teamId) }
            }
        }
        .confirmationDialog(tr("이 약속을 종료할까요?"), isPresented: $asksClose,
                            titleVisibility: .visible) {
            Button(tr("약속 종료"), role: .destructive) {
                if let plan { Task { await close(plan) } }
            }
            Button(tr("취소"), role: .cancel) {}
        } message: {
            Text(tr("진행 중인 신청은 마무리되고, 원래 친구와의 약속은 그대로예요."))
        }
        .announcesWarning(notice)
    }

    private func summaryCard(_ plan: PlanSummary) -> some View {
        formationCard {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(plan.activityTitles.joined(separator: " · ")).font(.headline)
                    Spacer(minLength: 0)
                    PlanStatusPill(text: plan.status.label,
                                   emphasized: plan.status == .published)
                }
                Label(PlanFormat.range(plan.startsAt, plan.endsAt),
                      systemImage: "calendar")
                    .font(.subheadline)
                Label(TermsSnapshot.place(plan.regionLabel), systemImage: "mappin.and.ellipse")
                    .font(.subheadline)
                Label(plan.genderConditionLabel, systemImage: "person.2")
                    .font(.subheadline)
                Text(tr("공유되는 건 이 활동·시간·지역뿐이에요. 나머지 일정은 보이지 않아요."))
                    .font(.footnote).foregroundStyle(.vibeSoft)
            }
        }
    }

    @ViewBuilder private func actionCard(_ plan: PlanSummary) -> some View {
        formationCard {
            VStack(alignment: .leading, spacing: 4) {
                if !store.isRestrictedExisting, plan.status == .published {
                    NavigationLink {
                        ServerDiscoveryView(store: store, basisPlan: plan)
                    } label: {
                        actionLabel(tr("상대 팀 둘러보기"), symbol: "person.2.fill")
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("foundation-plan-discovery")
                }
                if !store.isRestrictedExisting {
                    NavigationLink {
                        ServerApplicationListView(store: store, teamId: teamId)
                    } label: {
                        actionLabel(tr("받은·보낸 신청"), symbol: "tray.full")
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("foundation-plan-applications")
                }
                if !store.isRestrictedExisting, !plan.status.isEnded, plan.status.isKnown, let list {
                    NavigationLink {
                        ServerPlanEditorView(
                            store: store, teamId: teamId, plan: plan,
                            genderOptions: list.genderOptions,
                            suggestions: list.activitySuggestions)
                    } label: {
                        actionLabel(tr("약속 고치기"), symbol: "slider.horizontal.3")
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("foundation-plan-edit")
                }
                if !store.isRestrictedExisting, (plan.status == .draft || plan.status == .paused) {
                    unknownNotice(slot: publishSlot(plan)) {
                        Task { await publish(plan, replayPending: true) }
                    }
                    if hasSupersededPublishIntent(plan) {
                        Text(tr("이전 버전 요청의 결과를 확인하지 못했어요. 지금 보이는 최신 내용을 확인하고 승인하면 이전 요청은 정리돼요."))
                            .font(.footnote).foregroundStyle(.vibeSoft)
                    }
                    ServerAction(title: plan.publishRequested
                               ? tr("공개 승인하기") : tr("공개 요청하고 승인하기"), kind: .main) {
                        Task { await publish(plan, replayPending: false) }
                    }
                    .disabled(publishBlocked(plan)
                              || plan.myPublishApproval == .consented
                              || (list.map { $0.publishedCount >= $0.publishedLimit } ?? false))
                    .accessibilityIdentifier("foundation-plan-publish")
                    if plan.myPublishApproval == .consented {
                        Text(tr("내 승인은 끝났어요. 팀원이 승인하면 공개돼요."))
                            .font(.footnote).foregroundStyle(.vibeSoft)
                    } else {
                        Text(tr("두 팀원 모두 승인해야 공개돼요."))
                            .font(.footnote).foregroundStyle(.vibeSoft)
                    }
                    if let list, list.publishedCount >= list.publishedLimit {
                        Text(tr("공개 중인 약속이 \(list.publishedLimit)개라 더 공개할 수 없어요."))
                            .font(.footnote).foregroundStyle(.vibeSoft)
                    }
                }
                if plan.status == .published || (plan.publishRequested && !plan.status.isEnded && plan.status.isKnown) {
                    unknownNotice(slot: PlanFlowStore.Slot.pausePlan(plan.id)) {
                        Task { await pause(plan) }
                    }
                    ServerAction(title: plan.status == .published ? tr("공개 멈추기") : tr("공개 요청 취소하기")) {
                        Task { await pause(plan) }
                    }
                    .disabled(flow.isBusy(PlanFlowStore.Slot.pausePlan(plan.id))
                              || flow.hasUnknownOutcome(PlanFlowStore.Slot.pausePlan(plan.id)))
                    .accessibilityIdentifier("foundation-plan-pause")
                }
                if !plan.status.isEnded, plan.status.isKnown {
                    unknownNotice(slot: PlanFlowStore.Slot.closePlan(plan.id)) {
                        Task { await close(plan) }
                    }
                    ServerAction(title: tr("약속 종료하기")) { asksClose = true }
                        .disabled(flow.isBusy(PlanFlowStore.Slot.closePlan(plan.id))
                                  || flow.hasUnknownOutcome(PlanFlowStore.Slot.closePlan(plan.id)))
                    .accessibilityIdentifier("foundation-plan-close")
                }
            }
        }
    }

    private func actionLabel(_ title: String, symbol: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .foregroundStyle(.vibeInk)
                .frame(width: 28)
                .accessibilityHidden(true)
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(.vibeSoft)
                .accessibilityHidden(true)
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }

    @ViewBuilder private func unknownNotice(slot: String,
                                            retry: @escaping () -> Void) -> some View {
        if flow.hasUnknownOutcome(slot) {
            VStack(spacing: 6) {
                OnboardingCaption(
                    text: tr("이전 요청의 결과를 확인하지 못했어요. 같은 내용으로 다시 확인해 주세요."),
                    isWarning: true)
                ServerAction(title: tr("같은 요청으로 다시 확인")) { retry() }
                    .disabled(flow.isBusy(slot))
            }
        }
    }

    /// Effective publish/approve slot: the dispatched intent if
    /// this screen sent one, else any unfinished journal intent
    /// for the Plan (e.g. after relaunch), else the projection's
    /// next action. The projection alone never redefines an
    /// unfinished intent.
    private func publishSlot(_ plan: PlanSummary) -> String {
        if let publishIntent, publishIntent.plan.id == plan.id,
           flow.hasUnknownOutcome(publishIntent.slot) {
            return publishIntent.slot
        }
        if let pending = flow.unknownPublishIntent(planId: plan.id) {
            return pending.slot
        }
        return plan.publishRequested
            ? PlanFlowStore.Slot.approvePlan(plan)
            : PlanFlowStore.Slot.publishPlan(plan)
    }

    /// An unfinished intent for a superseded (or legacy
    /// unbound) version: the main button stays enabled so
    /// the user can explicitly approve the conditions now
    /// shown; the store reconciles the old intent only
    /// after a successful fresh refresh proves it
    /// superseded (review P1-1). A same-version unfinished
    /// intent blocks the main button — only the identical
    /// retry in the unknown-outcome notice may dispatch.
    private func hasSupersededPublishIntent(
        _ plan: PlanSummary
    ) -> Bool {
        guard let pending = flow.unknownPublishIntent(
            planId: plan.id) else { return false }
        return pending.versionId != plan.versionId
    }

    private func publishBlocked(_ plan: PlanSummary) -> Bool {
        if flow.isBusy(publishSlot(plan)) { return true }
        guard let pending = flow.unknownPublishIntent(
            planId: plan.id) else {
            return flow.hasUnknownOutcome(publishSlot(plan))
        }
        return pending.versionId != nil
            && pending.versionId == plan.versionId
    }

    private func publish(_ plan: PlanSummary,
                         replayPending: Bool) async {
        notice = nil
        // Resolve the intent to dispatch: an unfinished intent
        // replays exactly (same action, same displayed version,
        // same journal key); only a fresh tap binds to the
        // currently displayed version.
        let intentPlan: PlanSummary
        let isApprove: Bool
        // A legacy unfinished intent (AUD2-05) has no version to
        // replay: keep its own slot so the unknown-outcome
        // notice stays bound to it, and let the store refuse
        // the dispatch instead of minting a new key.
        var pendingSlot: String?
        if !replayPending {
            // Explicit tap on the displayed conditions: bind
            // to the shown version/action, never replay a
            // superseded intent in its place.
            intentPlan = plan
            isApprove = plan.publishRequested
        } else if let publishIntent, publishIntent.plan.id == plan.id,
           flow.hasUnknownOutcome(publishIntent.slot) {
            intentPlan = publishIntent.plan
            isApprove = publishIntent.isApprove
            pendingSlot = publishIntent.slot
        } else if let pending = flow.unknownPublishIntent(planId: plan.id) {
            var replay = plan
            replay.versionId = pending.versionId
            intentPlan = replay
            isApprove = pending.isApprove
            pendingSlot = pending.slot
        } else {
            intentPlan = plan
            isApprove = plan.publishRequested
        }
        let intent = PublishIntent(
            slot: pendingSlot ?? (isApprove
                ? PlanFlowStore.Slot.approvePlan(intentPlan)
                : PlanFlowStore.Slot.publishPlan(intentPlan)),
            plan: intentPlan, isApprove: isApprove)
        publishIntent = intent
        do {
            if isApprove {
                _ = try await flow.approvePlan(intentPlan)
            } else {
                _ = try await flow.publishPlan(intentPlan)
            }
            publishIntent = nil
            Haptic.success()
        } catch FormationFlowError.payloadMismatch {
            publishIntent = nil
            notice = tr("이전 요청과 같은 내용으로 확인해 주세요.")
            await flow.refreshPlans(teamId: teamId)
        } catch let failure as FormationFailure {
            if flow.hasUnknownOutcome(intent.slot) {
                notice = nil
            } else if failure == .versionConflict {
                // PT409: the Plan changed after it was displayed.
                // Refresh and ask the user to re-check the latest
                // contents; never auto-approve the new version.
                publishIntent = nil
                await flow.refreshPlans(teamId: teamId)
                notice = tr("약속 내용이 바뀌었어요. 최신 내용을 확인하고 다시 승인해 주세요.")
            } else {
                publishIntent = nil
                notice = failure.userMessage
                if failure.requiresRefresh {
                    await flow.refreshPlans(teamId: teamId)
                }
            }
        } catch { notice = FormationFailure.generic.userMessage }
    }

    private func pause(_ plan: PlanSummary) async {
        notice = nil
        do {
            _ = try await flow.pausePlan(plan)
        } catch let failure as FormationFailure {
            notice = flow.hasUnknownOutcome(PlanFlowStore.Slot.pausePlan(plan.id))
                ? nil : failure.userMessage
            if failure.requiresRefresh { await flow.refreshPlans(teamId: teamId) }
        } catch { notice = FormationFailure.generic.userMessage }
    }

    private func close(_ plan: PlanSummary) async {
        notice = nil
        do {
            _ = try await flow.closePlan(plan)
            dismiss()
        } catch let failure as FormationFailure {
            notice = flow.hasUnknownOutcome(PlanFlowStore.Slot.closePlan(plan.id))
                ? nil : failure.userMessage
            if failure.requiresRefresh { await flow.refreshPlans(teamId: teamId) }
        } catch { notice = FormationFailure.generic.userMessage }
    }
}

// MARK: - Plan 편집

struct ServerPlanEditorView: View {
    @Bindable var store: FormationHomeStore
    let teamId: UUID
    let plan: PlanSummary?
    let genderOptions: [GenderCompositionOption]
    let suggestions: [ActivityOption]

    @State private var activityCodes: [String] = []
    @State private var startsAt = ServerPlanEditorView.defaultStart
    @State private var endsAt = ServerPlanEditorView.defaultStart.addingTimeInterval(3 * 3600)
    @State private var region = ""
    @State private var anywhere = false
    @State private var genderCompositions: [[String]] = []
    /// True only when this screen instance dispatched the mutation:
    /// then the fields are the journaled payload and stay locked.
    /// After relaunch the payload is unknown locally, so the fields
    /// stay editable for identical re-entry (existing pattern).
    @State private var payloadKnown = false

    static var defaultStart: Date {
        let tomorrow = Date().addingTimeInterval(24 * 3600)
        return Date(timeIntervalSince1970:
            (tomorrow.timeIntervalSince1970 / 3600).rounded(.down) * 3600)
    }
    @State private var notice: String?
    @State private var loaded = false
    @Environment(\.dismiss) private var dismiss

    private var flow: PlanFlowStore { store.planFlow }
    private var slot: String {
        plan.map { PlanFlowStore.Slot.updatePlan($0) }
            ?? PlanFlowStore.Slot.createPlan(teamId)
    }
    private var input: PlanInput {
        PlanInput(activityCodes: activityCodes, startsAt: startsAt, endsAt: endsAt,
                  regionLabel: region, genderCompositions: genderCompositions, anywhere: anywhere)
    }
    private var locked: Bool { flow.isBusy(slot) || (payloadKnown && flow.hasUnknownOutcome(slot)) }

    var body: some View {
        FormationScreen(tone: .forest) {
            if let notice { OnboardingCaption(text: notice, isWarning: true) }
            if flow.hasUnknownOutcome(slot) {
                OnboardingCaption(
                    text: locked
                        ? tr("이전 요청의 결과를 확인하지 못했어요. 같은 내용으로 다시 확인해 주세요.")
                        : tr("이전 요청의 결과를 확인하지 못했어요. 그때 입력한 내용과 똑같이 입력해 다시 확인해 주세요."),
                    isWarning: true)
            }
            activityCard
            timeCard
            regionCard
            genderCard
            OnboardingPrimaryButton(
                title: flow.hasUnknownOutcome(slot) ? tr("다시 확인하기") : plan == nil ? tr("약속 올리기") : tr("고친 내용 저장"),
                isWide: true, showsArrow: false,
                isBusy: flow.isBusy(slot),
                isReady: input.isSubmittable || flow.hasUnknownOutcome(slot)
            ) {
                Task { await save() }
            }
            .disabled(flow.isBusy(slot) || store.isRestrictedExisting)
            .accessibilityIdentifier("foundation-plan-save")
            if plan?.status == .published {
                OnboardingCaption(
                    text: tr("공개 중인 약속을 고치면 두 팀원이 다시 승인할 때까지 상대 팀에게 보이지 않고, 진행 중인 신청은 새 조건으로 다시 동의가 필요해요."))
            }
        }
        .navigationTitle(plan == nil ? tr("새 약속") : tr("약속 고치기"))
        .onAppear {
            guard !loaded else { return }
            loaded = true
            if let plan {
                activityCodes = plan.activityCodes
                startsAt = plan.startsAt
                endsAt = plan.endsAt
                anywhere = plan.anywhere
                region = plan.anywhere ? "" : plan.regionLabel
                genderCompositions = plan.genderCompositions
            }
        }
        .onChange(of: startsAt) { _, start in
            guard !locked else { return }
            endsAt = max(endsAt, start.addingTimeInterval(PlanInput.minimumDuration))
        }
        .announcesWarning(notice)
    }

    private var activityCard: some View {
        formationCard {
            VStack(alignment: .leading, spacing: 10) {
                Text(tr("뭐 하고 놀까요?")).font(.headline)
                Text(tr("최대 5개까지 고를 수 있어요."))
                    .font(.footnote).foregroundStyle(.vibeSoft)
                ChipFlowLayout(spacing: 8, alignment: .leading) {
                    ForEach(suggestions) { option in
                        chip(MeetActivity(rawValue: option.id)?.title ?? option.label,
                             selected: activityCodes.contains(option.id)) {
                            if activityCodes.contains(option.id) {
                                activityCodes.removeAll { $0 == option.id }
                            } else {
                                activityCodes.append(option.id)
                            }
                        }
                        .disabled(activityCodes.count >= 5 && !activityCodes.contains(option.id))
                    }
                }
            }
        }
    }

    private func chip(_ title: String, selected: Bool,
                      action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(selected ? AnyShapeStyle(.vibeDeep)
                                 : AnyShapeStyle(.primary))
                .padding(.horizontal, 14)
                .frame(minHeight: 44)
                .background(selected ? AnyShapeStyle(.vibeInk)
                            : AnyShapeStyle(.vibeFaint),
                            in: Capsule())
        }
        .buttonStyle(TapStyle())
        .disabled(locked)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var timeCard: some View {
        formationCard {
            VStack(alignment: .leading, spacing: 10) {
                Text(tr("언제 만날까요?")).font(.headline)
                ServerWhen(title: tr("시작"), date: $startsAt, range: Date()...).disabled(locked)
                ServerWhen(title: tr("끝"), date: $endsAt,
                           range: startsAt.addingTimeInterval(PlanInput.minimumDuration)...)
                    .disabled(locked)
                Text(tr("시작부터 끝까지 1시간 이상 골라 주세요. 이 시간만 상대 팀에게 공유돼요."))
                    .font(.footnote).foregroundStyle(.vibeSoft)
            }
        }
    }

    private var regionCard: some View {
        formationCard {
            VStack(alignment: .leading, spacing: 10) {
                Text(tr("어디서 만날까요?")).font(.headline)
                Toggle(MeetingPlace.anywhere.title, isOn: $anywhere)
                    .serverTint()
                    .disabled(locked)
                    .accessibilityIdentifier("foundation-plan-anywhere")
                if !anywhere {
                    ServerInput(tr("지역 (예: 마포구)"), text: $region)
                        .accessibilityIdentifier("foundation-plan-region-input")
                        .disabled(locked)
                        .serverField()
                    if !region.isEmpty, !PlanInput.isValidRegionCode(region) {
                        Text(tr("마포구처럼 구·시·군 단위로 적어 주세요."))
                            .font(.footnote).foregroundStyle(.vibeInk)
                    }
                }
                Text(tr("정확한 장소는 미팅이 확정된 뒤 정해요."))
                    .font(.footnote).foregroundStyle(.vibeSoft)
            }
        }
    }

    private var genderCard: some View {
        formationCard {
            VStack(alignment: .leading, spacing: 10) {
                Text(tr("어떤 팀을 만날까요?")).font(.headline)
                ChipFlowLayout(spacing: 8, alignment: .leading) {
                    ForEach(genderOptions) { option in
                        chip(option.label,
                             selected: genderCompositions.contains(option.composition)) {
                            if genderCompositions.contains(option.composition) {
                                genderCompositions.removeAll { $0 == option.composition }
                            } else {
                                genderCompositions.append(option.composition)
                            }
                        }
                    }
                }
                Text(genderCompositions.isEmpty
                     ? tr("고르지 않으면 상대 팀 구성에 제한이 없어요.")
                     : tr("고른 구성 중 하나와 양쪽 모두 맞는 팀에게만 서로 보여요."))
                    .font(.footnote).foregroundStyle(.vibeSoft)
            }
        }
    }

    private func save() async {
        guard !store.isRestrictedExisting, !flow.isBusy(slot),
              input.isSubmittable || flow.hasUnknownOutcome(slot) else { return }
        notice = nil
        payloadKnown = true
        do {
            if let plan {
                _ = try await flow.updatePlan(plan, input: input)
            } else {
                _ = try await flow.createPlan(teamId: teamId, input: input)
            }
            Haptic.success()
            dismiss()
        } catch FormationFlowError.payloadMismatch {
            payloadKnown = false
            notice = tr("이전 요청과 같은 내용으로 입력해 주세요.")
        } catch let failure as FormationFailure {
            notice = flow.hasUnknownOutcome(slot) ? nil : failure.userMessage
            if failure.requiresRefresh { await flow.refreshPlans(teamId: teamId) }
        } catch { notice = FormationFailure.generic.userMessage }
    }
}

/// Inbox destination for kind=plan: resolves the owning team from
/// the server projection, then opens the Plan detail. Transient
/// resolution failure offers retry; definitive denial is
/// terminal-unavailable.
struct ServerPlanInboxView: View {
    @Bindable var store: FormationHomeStore
    let planId: UUID
    @State private var plan: PlanSummary?
    @State private var failure: FormationFailure?
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Group {
            if let plan {
                ServerPlanDetailView(store: store, teamId: plan.teamId,
                                     planId: plan.id, seedPlan: plan)
            } else if let failure {
                ServerNotice {
                    Label(failure.isDefinitiveDenial
                          ? tr("더 이상 이용할 수 없어요")
                          : tr("약속을 불러오지 못했어요"),
                          systemImage: "calendar.badge.exclamationmark")
                } description: {
                    Text(failure.isDefinitiveDenial
                         ? failure.userMessage
                         : tr("연결을 확인하고 다시 시도해 주세요."))
                } actions: {
                    Button(tr("다시 시도")) { Task { await resolve() } }
                        .buttonStyle(ServerPill())
                }
            } else {
                ProgressView().tint(.white).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task { await resolve() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active, plan == nil {
                Task { await resolve() }
            }
        }
    }

    private func resolve() async {
        failure = nil
        do {
            plan = try await store.planFlow.resolvePlan(id: planId)
        } catch {
            failure = FormationFailure(error)
        }
    }
}
