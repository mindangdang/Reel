import SwiftUI

// S3-D reunion screens: proposal list, propose form, detail
// with explicit consent (meeting consent and waiver consent
// are separate), withdraw, and obligation status.
//
// Contract notes (.028, handoff 16):
// - consent binds to the exact termsDigest shown; on
//   TERMS_CHANGED the store refreshes and the user decides
//   again against the new terms — never an automatic retry
//   with the new digest.
// - a waiver-requested proposal needs a separate explicit
//   waiver consent from all four; meeting consent without
//   waiver consent ends the proposal (no silent conversion
//   to a paid reunion), and the UI says so before deciding.
// - a waived reunion shows no payment/refund language and
//   no paid count: no payment happened, and the server
//   paidCount (paid obligations only) would read 0/4.
// - the deposit path is the .034 reunion payment contract:
//   pay/retry, in-progress and unknown-intent states, and
//   cancel (withdrawn while pending, cancelled after
//   confirmation) all render from the re-fetched
//   reunion_payment_status projection. A created intent is
//   never shown as paid, the client clock never decides
//   deadline expiry, and an unfinished journal intent shows
//   a banner with an explicit same-request retry while the
//   opposite action stays locked.
// - a confirmed reunion enters the Meeting surfaces through
//   the proposalId anchor (meeting_* RPCs take it in the
//   p_application_id slot, .034).

extension ProposalStatus {
    var label: String {
        switch self {
        case .proposed, .consenting: tr("동의 진행 중")
        case .consentComplete: tr("동의 완료 · 자리 확인 중")
        case .paymentPending: tr("임시 예약 · 결제 대기")
        case .confirmed: tr("다시 만나기 확정")
        case .cancelled: tr("취소됐어요")
        case .declined, .expired, .withdrawn, .invalidated,
             .paymentFailed: tr("마무리됐어요")
        case .unknown: tr("상태 확인 중")
        }
    }
}

extension ReunionProposal {
    var activityTitles: [String] {
        activityCodes.map(PlanCatalog.title(for:))
    }
    var regionLabel: String {
        anywhere ? tr("어디서나") : (regionCode ?? tr("지역 미정"))
    }
}

// MARK: - 제안 목록

struct ServerReunionListView: View {
    @Bindable var flow: GroupFlowStore
    let group: MeetingGroup
    var home: FormationHomeStore? = nil
    @State private var notice: String?
    @Environment(\.scenePhase) private var scenePhase

    private var section: GroupFlowStore.Section<[ReunionProposal]> {
        flow.proposalList(groupId: group.id)
    }
    private var canPropose: Bool {
        let current = flow.group(id: group.id)
        return !current.isLoading && current.failure == nil
            && current.value?.canProposeReunion == true
    }

    var body: some View {
        FormationScreen {
            if let notice { OnboardingCaption(text: notice, isWarning: true) }
            if let proposals = section.value {
                if section.failure != nil {
                    failureRow { Task { await refresh() } }
                }
                if proposals.isEmpty && canPropose {
                    formationCard {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(tr("아직 제안이 없어요")).font(.headline)
                            Text(tr("다시 만날 시간과 활동을 제안해 보세요. 네 명 모두 동의하면 확정돼요."))
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                }
                ForEach(proposals) { proposal in
                    NavigationLink {
                        ServerReunionDetailView(
                            flow: flow, proposalId: proposal.id,
                            home: home)
                    } label: {
                        ReunionRow(proposal: proposal)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("foundation-reunion-row")
                }
                if canPropose {
                    NavigationLink {
                        ServerReunionProposeView(
                            flow: flow, groupId: group.id)
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "plus")
                                .font(.body.weight(.bold))
                                .frame(width: 44, height: 44)
                                .background(Color.primary.opacity(0.07),
                                            in: Circle())
                            VStack(alignment: .leading, spacing: 2) {
                                Text(tr("다시 만나기 제안하기"))
                                    .font(.headline)
                                Text(tr("시간·지역·활동을 정해 네 명에게 제안해요."))
                                    .font(.footnote)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(16)
                        .contentShape(RoundedRectangle(
                            cornerRadius: 24, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 24,
                                             style: .continuous)
                                .strokeBorder(
                                    Color.primary.opacity(0.12),
                                    style: StrokeStyle(lineWidth: 1,
                                                       dash: [5, 5]))
                        }
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.primary)
                    .accessibilityIdentifier("foundation-reunion-propose")
                }
            } else if let failure = section.failure, failure.isDefinitiveDenial {
                OnboardingCaption(text: failure.userMessage, isWarning: true)
            } else if section.failure != nil {
                ContentUnavailableView {
                    Label(tr("제안을 불러오지 못했어요"),
                          systemImage: "wifi.exclamationmark")
                } description: {
                    Text(tr("연결을 확인하고 다시 시도해 주세요."))
                } actions: {
                    Button(tr("다시 시도")) { Task { await refresh() } }
                        .buttonStyle(.bordered)
                }
            } else {
                ProgressView().frame(maxWidth: .infinity).padding(.vertical, 40)
                OnboardingCaption(text: tr("제안을 불러오고 있어요"))
            }
        }
        .navigationTitle(tr("다시 만나기"))
        .task { await refresh() }
        .refreshable { await refresh() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await refresh() } }
        }
        .announcesWarning(notice)
    }

    private func refresh() async {
        await flow.refreshGroup(id: group.id)
        await flow.refreshProposals(groupId: group.id)
    }
}

private struct ReunionRow: View {
    let proposal: ReunionProposal
    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(proposal.activityTitles.joined(separator: " · "))
                    .font(.headline).lineLimit(1)
                Text(verbatim: PlanFormat.range(
                    proposal.startsAt, proposal.endsAt))
                    .font(.subheadline).foregroundStyle(.secondary)
                Text(proposal.regionLabel)
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            PlanStatusPill(
                text: proposal.status.label,
                emphasized: proposal.status.isConsenting
                    || proposal.status == .confirmed
                    || proposal.status == .paymentPending)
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
}

// MARK: - 제안하기

struct ServerReunionProposeView: View {
    @Bindable var flow: GroupFlowStore
    let groupId: UUID
    @Environment(\.dismiss) private var dismiss
    @State private var notice: String?
    @State private var activityCodes: [String] = []
    @State private var startsAt = Date().addingTimeInterval(3 * 24 * 3600)
    @State private var endsAt = Date().addingTimeInterval(3 * 24 * 3600 + 3 * 3600)
    @State private var region = ""
    @State private var anywhere = false
    @State private var waiverRequested = false

    @Environment(\.scenePhase) private var scenePhase
    private var slot: String { GroupFlowStore.Slot.propose(groupId) }
    private var canPropose: Bool {
        let group = flow.group(id: groupId)
        return !group.isLoading && group.failure == nil
            && group.value?.canProposeReunion == true
    }
    private var input: ReunionInput {
        ReunionInput(startsAt: startsAt, endsAt: endsAt,
                     regionCode: region, anywhere: anywhere,
                     activityCodes: activityCodes,
                     waiverRequested: waiverRequested)
    }

    var body: some View {
        FormationScreen {
            if let notice { OnboardingCaption(text: notice, isWarning: true) }
            if !canPropose {
                OnboardingCaption(text: tr("그룹 상태를 확인해 주세요."))
            } else if flow.hasUnknownOutcome(slot) {
                OnboardingCaption(
                    text: tr("이전 요청의 결과를 확인하지 못했어요. 그때 입력한 내용과 똑같이 입력해 다시 확인해 주세요."),
                    isWarning: true)
            }
            if canPropose {
                activityCard
                timeCard
                regionCard
                waiverCard
                OnboardingPrimaryButton(
                    title: flow.hasUnknownOutcome(slot)
                        ? tr("같은 내용으로 다시 확인") : tr("제안 보내기"),
                    isWide: true, showsArrow: false,
                    isBusy: flow.isBusy(slot),
                    isReady: input.normalized().isSubmittable
                ) {
                    Task { await propose() }
                }
                .disabled(flow.isBusy(slot))
                .accessibilityIdentifier("foundation-reunion-propose-send")
                Text(tr("제안하면 내 동의가 함께 기록돼요. 나머지 세 명 모두 동의해야 확정되고, 동의 기한은 제안 후 24시간과 시작 15분 전 중 이른 쪽이에요."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .task { await flow.refreshGroup(id: groupId) }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await flow.refreshGroup(id: groupId) } }
        }
        .navigationTitle(tr("다시 만나기 제안"))
        .announcesWarning(notice)
    }

    private var activityCard: some View {
        formationCard {
            VStack(alignment: .leading, spacing: 10) {
                Text(tr("뭐 하고 놀까요?")).font(.headline)
                Text(tr("최대 5개까지 고를 수 있어요."))
                    .font(.footnote).foregroundStyle(.secondary)
                ChipFlowLayout(spacing: 8, alignment: .leading) {
                    ForEach(PlanCatalog.activities) { option in
                        chip(option.label,
                             selected: activityCodes.contains(option.id)) {
                            if activityCodes.contains(option.id) {
                                activityCodes.removeAll { $0 == option.id }
                            } else if activityCodes.count < 5 {
                                activityCodes.append(option.id)
                            }
                        }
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
                .foregroundStyle(selected ? AnyShapeStyle(.white)
                                 : AnyShapeStyle(.primary))
                .padding(.horizontal, 14)
                .frame(minHeight: 44)
                .background(selected ? AnyShapeStyle(ReelBrand.accent)
                            : AnyShapeStyle(Color.primary.opacity(0.07)),
                            in: Capsule())
        }
        .buttonStyle(TapStyle())
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var timeCard: some View {
        formationCard {
            VStack(alignment: .leading, spacing: 10) {
                Text(tr("언제 만날까요?")).font(.headline)
                DatePicker(tr("시작"), selection: $startsAt,
                           in: Date().addingTimeInterval(15 * 60)...,
                           displayedComponents: [.date, .hourAndMinute])
                DatePicker(tr("끝"), selection: $endsAt,
                           in: startsAt.addingTimeInterval(60 * 60)...,
                           displayedComponents: [.date, .hourAndMinute])
                Text(tr("최소 1시간 이상으로 정해 주세요."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private var regionCard: some View {
        formationCard {
            VStack(alignment: .leading, spacing: 10) {
                Text(tr("어디서 만날까요?")).font(.headline)
                Toggle(tr("어디서나 괜찮아요"), isOn: $anywhere)
                    .accessibilityIdentifier("foundation-reunion-anywhere")
                    .font(.subheadline)
                if !anywhere {
                    TextField(tr("지역 (예: 마포구)"), text: $region)
                        .accessibilityIdentifier("foundation-reunion-region-input")
                        .padding(12)
                        .background(Color.primary.opacity(0.05),
                                    in: RoundedRectangle(
                                        cornerRadius: 14,
                                        style: .continuous))
                    if !region.isEmpty,
                       !PlanInput.isValidRegionCode(region) {
                        Text(tr("마포구처럼 구·시·군 단위로 적어 주세요."))
                            .font(.footnote)
                            .foregroundStyle(ReelBrand.warning)
                    }
                }
                Text(tr("정확한 장소는 확정된 뒤 정해요."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private var waiverCard: some View {
        formationCard {
            VStack(alignment: .leading, spacing: 10) {
                Text(tr("방지금")).font(.headline)
                Toggle(tr("방지금 면제를 제안해요"),
                       isOn: $waiverRequested)
                    .accessibilityIdentifier("foundation-reunion-waiver-toggle")
                    .font(.subheadline)
                Text(waiverRequested
                     ? tr("네 명 모두 면제에 따로 동의해야 방지금 없이 확정돼요. 한 명이라도 동의하지 않으면 이 제안은 마무리돼요.")
                     : tr("네 명 모두 동의한 뒤 각자 방지금을 결제하면 확정돼요."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private func propose() async {
        guard canPropose else { return }
        notice = nil
        do {
            _ = try await flow.proposeReunion(groupId: groupId,
                                             input: input)
            Haptic.success()
            dismiss()
        } catch FormationFlowError.payloadMismatch {
            notice = tr("이전 요청과 같은 내용으로 입력해 주세요.")
        } catch let failure as FormationFailure {
            notice = flow.hasUnknownOutcome(slot)
                ? nil : failure.userMessage
            if failure.requiresRefresh {
                await flow.refreshProposals(groupId: groupId)
            }
        } catch { notice = FormationFailure.generic.userMessage }
    }
}

// MARK: - 제안 상세 / 동의

struct ServerReunionDetailView: View {
    @Bindable var flow: GroupFlowStore
    let proposalId: UUID
    var home: FormationHomeStore? = nil
    @State private var notice: String?
    @State private var waiverConsent = false
    @State private var asksDecline = false
    @State private var asksWithdraw = false
    @State private var asksCancelPayment = false
    @Environment(\.scenePhase) private var scenePhase

    private var section: GroupFlowStore.Section<ReunionProposal> {
        flow.proposal(id: proposalId)
    }

    var body: some View {
        FormationScreen {
            if let notice { OnboardingCaption(text: notice, isWarning: true) }
            if let proposal = section.value {
                if section.failure != nil {
                    failureRow { Task { await refresh() } }
                }
                statusCard(proposal)
                termsCard(proposal)
                if showsPaymentCard(proposal) {
                    paymentCard(proposal)
                }
                if proposal.meetingId != nil, let home {
                    meetingEntryCard(home: home)
                }
                if showsCancelCard(proposal) {
                    cancelPaymentCard(proposal)
                }
                if proposal.canDecide && canRespond(proposal) {
                    consentCard(proposal)
                }
                if proposal.canWithdraw && canRespond(proposal) {
                    withdrawCard(proposal)
                }
            } else if let failure = section.failure, failure.isDefinitiveDenial {
                OnboardingCaption(text: failure.userMessage, isWarning: true)
            } else if section.failure != nil {
                ContentUnavailableView {
                    Label(tr("제안을 불러오지 못했어요"),
                          systemImage: "wifi.exclamationmark")
                } description: {
                    Text(tr("연결을 확인하고 다시 시도해 주세요."))
                } actions: {
                    Button(tr("다시 시도")) { Task { await refresh() } }
                        .buttonStyle(.bordered)
                }
            } else {
                ProgressView().frame(maxWidth: .infinity).padding(.vertical, 40)
                OnboardingCaption(text: tr("제안을 불러오고 있어요"))
            }
        }
        .navigationTitle(tr("다시 만나기 제안"))
        .task { await refresh() }
        .refreshable { await refresh() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await refresh() } }
        }
        .confirmationDialog(tr("이 제안을 거절할까요?"),
                            isPresented: $asksDecline,
                            titleVisibility: .visible) {
            Button(tr("거절하기"), role: .destructive) {
                Task { await decide(.decline) }
            }
            Button(tr("돌아가기"), role: .cancel) {}
        } message: {
            Text(tr("거절하면 이 제안은 마무리돼요. 결정은 바꿀 수 없고, 누가 거절했는지는 공개되지 않아요."))
        }
        .confirmationDialog(tr("제안을 철회할까요?"),
                            isPresented: $asksWithdraw,
                            titleVisibility: .visible) {
            Button(tr("제안 철회하기"), role: .destructive) {
                Task { await withdraw() }
            }
            Button(tr("돌아가기"), role: .cancel) {}
        } message: {
            Text(tr("철회하면 이 제안은 마무리돼요."))
        }
        .confirmationDialog(tr("다시 만나기를 취소할까요?"),
                            isPresented: $asksCancelPayment,
                            titleVisibility: .visible) {
            Button(tr("다시 만나기 취소하기"), role: .destructive) {
                Task { await cancelPayment() }
            }
            Button(tr("돌아가기"), role: .cancel) {}
        } message: {
            Text(cancelDialogMessage)
        }
        .onChange(of: flow.paymentDenied(proposalId)) { _, denied in
            if denied {
                asksCancelPayment = false
                asksDecline = false
                asksWithdraw = false
                notice = nil
            }
        }
        .announcesWarning(notice)
    }

    /// Waived/no-payment cancels carry no money language; the
    /// outcome alone never decides the copy.
    private var cancelDialogMessage: String {
        if flow.payment(proposalId: proposalId).value?.isWaived
            == true {
            return tr("한 명이 취소하면 이 다시 만나기는 취소돼요. 결제하거나 환불받을 금액은 없어요.")
        }
        return tr("한 명이 취소하면 다시 만나기 전체가 취소돼요. 환불 가능 여부는 서버 상태로 정해져요.")
    }

    private func showsPaymentCard(
        _ proposal: ReunionProposal
    ) -> Bool {
        proposal.myObligation != nil
            || proposal.status == .paymentPending
            || proposal.status == .confirmed
            || proposal.status == .cancelled
            || proposal.status == .paymentFailed
    }

    private func canRespond(_ proposal: ReunionProposal) -> Bool {
        let group = flow.group(id: proposal.groupId)
        return !section.isLoading && section.failure == nil && !group.isLoading
            && group.failure == nil && group.value?.canProposeReunion == true
            && !flow.paymentDenied(proposalId)
    }

    private func showsCancelCard(
        _ proposal: ReunionProposal
    ) -> Bool {
        let status = flow.payment(proposalId: proposalId)
        guard !section.isLoading, section.failure == nil,
              !status.isLoading, status.failure == nil, let payment = status.value else {
            return false
        }
        if flow.hasUnknownOutcome(
            GroupFlowStore.Slot.cancelReunion(proposalId)) {
            return true
        }
        return payment.canCancel(now: Date())
    }

    private func refresh() async {
        await flow.refreshProposal(id: proposalId)
        if let proposal = section.value, proposal.canDecide || proposal.canWithdraw {
            await flow.refreshGroup(id: proposal.groupId)
        }
        // Payment status follows the proposal state: read it
        // whenever the payment card is (or was) on screen, so
        // foreground return re-authorizes the money state too.
        if let proposal = section.value,
           showsPaymentCard(proposal)
            || flow.payment(proposalId: proposalId).value != nil {
            await flow.refreshPayment(proposalId: proposalId)
        }
    }

    private func statusCard(_ proposal: ReunionProposal) -> some View {
        formationCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(title(proposal)).font(.headline)
                    Spacer(minLength: 0)
                    PlanStatusPill(
                        text: proposal.status.label,
                        emphasized: proposal.status.isConsenting
                            || proposal.status == .confirmed
                            || proposal.status == .paymentPending)
                }
                Text(detail(proposal))
                    .font(.subheadline).foregroundStyle(.secondary)
                if proposal.status.isConsenting {
                    Label(tr("\(PlanFormat.deadline(proposal.consentDeadline))까지 동의해 주세요"),
                          systemImage: "clock")
                        .font(.footnote.weight(.semibold))
                    progressRow(proposal)
                }
            }
        }
    }

    private func title(_ proposal: ReunionProposal) -> String {
        switch proposal.status {
        case .proposed, .consenting: tr("다시 만나기 제안이 왔어요")
        case .consentComplete: tr("네 명 모두 동의했어요")
        case .paymentPending: tr("결제 대기 중")
        case .confirmed: tr("다시 만나기가 확정됐어요")
        case .cancelled: tr("다시 만나기가 취소됐어요")
        case .declined, .expired, .withdrawn, .invalidated,
             .paymentFailed: tr("이 제안은 마무리됐어요")
        case .unknown: tr("제안 상태")
        }
    }

    private func detail(_ proposal: ReunionProposal) -> String {
        switch proposal.status {
        case .proposed, .consenting:
            if proposal.myDecision == .consent {
                return tr("내 동의가 기록됐어요. 나머지 멤버의 동의를 기다리고 있어요.")
            }
            return proposal.proposedByMe
                ? tr("내가 보낸 제안이에요. 나머지 멤버의 동의를 기다리고 있어요.")
                : tr("네 명 모두 동의해야 확정돼요. 조건을 확인하고 정해 주세요.")
        case .consentComplete:
            return tr("자리가 겹치지 않는지 확인하고 있어요. 아직 확정된 건 아니에요.")
        case .paymentPending:
            return tr("임시 예약이 잡혔어요. 네 명 모두 방지금을 결제하면 확정돼요.")
        case .confirmed:
            return proposal.isWaived
                ? tr("네 명 모두 방지금 면제에 동의해 확정됐어요.")
                : tr("전원 결제가 끝나 확정됐어요.")
        case .cancelled:
            return tr("취소된 다시 만나기예요.")
        case .declined, .expired, .withdrawn, .invalidated,
             .paymentFailed:
            // Result only: who declined is never projected.
            return tr("이 제안으로는 다시 만나지 않기로 마무리됐어요.")
        case .unknown:
            return tr("상태를 확인하고 있어요.")
        }
    }

    private func progressRow(_ proposal: ReunionProposal) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                ForEach(0..<4, id: \.self) { index in
                    Image(systemName: index < proposal.consentedCount
                          ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(index < proposal.consentedCount
                                         ? AnyShapeStyle(ReelBrand.accent)
                                         : AnyShapeStyle(.secondary))
                        .accessibilityHidden(true)
                }
                Spacer(minLength: 0)
                Text(tr("\(proposal.consentedCount)/4명 동의 완료"))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            if proposal.waiverRequested {
                Text(tr("방지금 면제 동의 \(proposal.waiverConsentedCount)/4명"))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Text(tr("누가 동의했는지는 공개되지 않아요."))
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    private func termsCard(_ proposal: ReunionProposal) -> some View {
        formationCard {
            VStack(alignment: .leading, spacing: 8) {
                Text(tr("제안 조건")).font(.headline)
                Label(proposal.activityTitles.joined(separator: " · "),
                      systemImage: "sparkles").font(.subheadline)
                Label(PlanFormat.range(proposal.startsAt, proposal.endsAt),
                      systemImage: "calendar").font(.subheadline)
                Label(proposal.regionLabel,
                      systemImage: "mappin.and.ellipse")
                    .font(.subheadline)
                Label(proposal.waiverRequested
                      ? tr("방지금 면제 제안")
                      : tr("방지금 1인 10,000원"),
                      systemImage: "won.circle").font(.subheadline)
                Text(proposal.proposedByMe
                     ? tr("내가 제안했어요.")
                     : tr("\(proposal.proposerRef.roleLabel)가 제안했어요."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    /// Reunion payment card (.034), rendered from the
    /// re-fetched reunion_payment_status projection. Waived
    /// shows no payment UI and no paid count; a created or
    /// processing intent is in-progress, never paid; an
    /// unknown intent blocks a new attempt; a failed intent
    /// retries showing the server failureGuidance (.048),
    /// falling back to generic copy when none is projected.
    private func paymentCard(_ proposal: ReunionProposal) -> some View {
        let section = flow.payment(proposalId: proposalId)
        return formationCard {
            VStack(alignment: .leading, spacing: 10) {
                Text(tr("내 방지금")).font(.headline)
                if let payment = section.value {
                    if section.failure != nil {
                        failureRow { Task { await refresh() } }
                    }
                    paymentBody(payment)
                        .disabled(section.isLoading || section.failure != nil
                                  || self.section.isLoading || self.section.failure != nil)
                } else if let failure = section.failure {
                    Text(failure.userMessage)
                        .font(.subheadline).foregroundStyle(.secondary)
                    if !failure.isDefinitiveDenial {
                        WaitAction(symbol: "", title: tr("다시 시도")) {
                            Task { await refresh() }
                        }
                    }
                } else {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text(tr("방지금 상태를 불러오고 있어요"))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func paymentBody(
        _ payment: ReunionPaymentStatus
    ) -> some View {
        if payment.isWaived {
            Label(tr("방지금이 면제됐어요"),
                  systemImage: "checkmark.circle.fill")
                .font(.subheadline.weight(.semibold))
            Text(tr("결제하거나 환불받을 금액은 없어요."))
                .font(.footnote).foregroundStyle(.secondary)
        } else {
            if payment.showsPaidProgress {
                paidProgressRow(payment)
            }
            if let deadline = payment.paymentDeadline,
               payment.status == .paymentPending {
                Label(tr("\(PlanFormat.deadline(deadline))까지 결제해 주세요"),
                      systemImage: "clock")
                    .font(.footnote.weight(.semibold))
                Text(tr("기한 안에 승인된 결제는 늦게 도착해도 유효해요. 기한이 지나면 임시 예약이 해제되고, 이미 결제한 분은 전액 환불돼요."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Text(obligationText(payment))
                .font(.subheadline)
            if let refundedAt = payment.myObligation?.refundedAt,
               payment.myObligation?.status == .refunded {
                Label(tr("\(PlanFormat.deadline(refundedAt))에 환불이 완료됐어요"),
                      systemImage: "checkmark.circle")
                    .font(.footnote)
            }
            if payment.status == .confirmed,
               let until = payment.fullRefundUntil {
                Label(tr("\(PlanFormat.deadline(until))까지 취소하면 전액 환불돼요"),
                      systemImage: "arrow.uturn.backward.circle")
                    .font(.footnote)
            }
            paymentAction(payment)
        }
        // An unfinished journal intent is confirmed only by an
        // explicit same-request retry; the opposite action
        // stays locked meanwhile (store-enforced too).
        if flow.hasUnknownOutcome(
            GroupFlowStore.Slot.payReunion(proposalId)) {
            OnboardingCaption(
                text: tr("이전 결제 요청의 결과를 확인하지 못했어요. 같은 요청으로 다시 확인해 주세요."),
                isWarning: true)
            WaitAction(symbol: "",
                       title: tr("같은 요청으로 다시 확인")) {
                Task { await pay() }
            }
            .disabled(flow.isBusy(
                GroupFlowStore.Slot.payReunion(proposalId)))
        }
    }

    private func paidProgressRow(
        _ payment: ReunionPaymentStatus
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                ForEach(0..<payment.totalCount, id: \.self) { index in
                    Image(systemName: index < payment.paidCount
                          ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(index < payment.paidCount
                                         ? AnyShapeStyle(ReelBrand.accent)
                                         : AnyShapeStyle(.secondary))
                        .accessibilityHidden(true)
                }
                Spacer(minLength: 0)
                Text(tr("\(payment.paidCount)/\(payment.totalCount)명 결제 완료"))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            Text(tr("다른 참가자 개인의 결제 여부는 공개되지 않아요."))
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    private func obligationText(
        _ payment: ReunionPaymentStatus
    ) -> String {
        switch payment.myObligation?.status {
        case .due:
            tr("\(payment.amountKrw)원 결제 대기 중")
        case .paid:
            payment.isWaitingForOthers
                ? tr("내 방지금 결제가 완료됐어요. 나머지 분들의 결제를 기다리고 있어요.")
                : tr("\(payment.amountKrw)원 결제 완료")
        case .refundPending: tr("환불 진행 중이에요")
        case .refunded: tr("전액 환불이 완료됐어요")
        // Display only: no reason or counterpart is projected.
        case .held: tr("정산 확인 중이에요")
        case .expired: tr("결제 기한이 지났어요")
        case .waived: tr("방지금이 면제됐어요")
        case .unknown, nil: tr("방지금 상태를 확인하고 있어요")
        }
    }

    @ViewBuilder
    private func paymentAction(
        _ payment: ReunionPaymentStatus
    ) -> some View {
        let slot = GroupFlowStore.Slot.payReunion(proposalId)
        let cancelUnknown = flow.hasUnknownOutcome(
            GroupFlowStore.Slot.cancelReunion(proposalId))
        if payment.paymentUnknown {
            OnboardingCaption(
                text: tr("결제 결과를 확인하고 있어요. 중복 결제를 막기 위해 새 결제를 시작할 수 없어요."),
                isWarning: true)
            WaitAction(symbol: "", title: tr("결제 상태 새로고침")) {
                Task { await refresh() }
            }
            .accessibilityIdentifier("foundation-reunion-refresh")
        } else if payment.intentInProgress {
            Text(tr("결제가 진행 중이에요. 상태가 바뀌면 여기에 표시돼요."))
                .font(.footnote).foregroundStyle(.secondary)
            WaitAction(symbol: "", title: tr("결제 상태 새로고침")) {
                Task { await refresh() }
            }
            .disabled(flow.isBusy(slot))
            .accessibilityIdentifier("foundation-reunion-refresh")
        } else if payment.canPay,
                  !flow.hasUnknownOutcome(slot) {
            if payment.paymentFailed {
                OnboardingCaption(
                    text: payment.paymentFailureGuidance
                        ?? tr("결제가 실패했어요. 기한 안에 다시 시도할 수 있어요."),
                    isWarning: true)
            }
            OnboardingPrimaryButton(
                title: payment.paymentFailed
                    ? tr("방지금 다시 결제하기")
                    : tr("방지금 \(payment.amountKrw)원 결제하기"),
                isWide: true, showsArrow: false,
                isBusy: flow.isBusy(slot)
            ) {
                Task { await pay() }
            }
            .disabled(flow.isBusy(slot) || cancelUnknown)
            .accessibilityIdentifier("foundation-reunion-pay")
            Text(tr("결제 수단 연결이 끝나기 전에는 결제 완료로 표시되지 않아요."))
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    private func pay() async {
        guard !flow.paymentDenied(proposalId), section.failure == nil else { return }
        notice = nil
        do {
            _ = try await flow.payReunion(proposalId: proposalId)
            Haptic.success()
        } catch let failure as FormationFailure {
            notice = flow.hasUnknownOutcome(
                GroupFlowStore.Slot.payReunion(proposalId))
                ? nil : failure.userMessage
            if failure.requiresRefresh { await refresh() }
        } catch { notice = FormationFailure.generic.userMessage }
    }

    /// Confirmed reunion: the Meeting surfaces (venue,
    /// questions, chat, attendance, report) are keyed by the
    /// proposalId anchor (.034).
    private func meetingEntryCard(
        home: FormationHomeStore
    ) -> some View {
        formationCard {
            VStack(alignment: .leading, spacing: 4) {
                NavigationLink {
                    ServerReunionMeetingView(
                        home: home, proposalId: proposalId)
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "person.3")
                            .frame(width: 36, height: 36)
                            .background(Color.primary.opacity(0.07),
                                        in: Circle())
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(tr("확정된 다시 만나기"))
                                .font(.subheadline.weight(.semibold))
                            Text(tr("장소, 질문, 채팅과 출석을 확인해요."))
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                    }
                    .padding(.vertical, 8)
                    .contentShape(Rectangle())
                    .foregroundStyle(.primary)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("foundation-reunion-meeting")
            }
        }
    }

    private func cancelPaymentCard(
        _ proposal: ReunionProposal
    ) -> some View {
        let slot = GroupFlowStore.Slot.cancelReunion(proposalId)
        let payUnknown = flow.hasUnknownOutcome(
            GroupFlowStore.Slot.payReunion(proposalId))
        return formationCard {
            VStack(alignment: .leading, spacing: 8) {
                if flow.hasUnknownOutcome(slot) {
                    OnboardingCaption(
                        text: tr("이전 취소 요청의 결과를 확인하지 못했어요. 같은 요청으로 다시 확인해 주세요."),
                        isWarning: true)
                    WaitAction(symbol: "",
                               title: tr("같은 요청으로 다시 확인")) {
                        Task { await cancelPayment() }
                    }
                    .disabled(flow.isBusy(slot))
                } else {
                    WaitAction(symbol: "",
                               title: tr("다시 만나기 취소하기")) {
                        asksCancelPayment = true
                    }
                    .disabled(flow.isBusy(slot) || payUnknown)
                    .accessibilityIdentifier("foundation-reunion-cancel")
                    Text(tr("한 명이 취소하면 다시 만나기 전체가 취소돼요."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func cancelPayment() async {
        guard let proposal = section.value, showsCancelCard(proposal) else { return }
        notice = nil
        do {
            let result = try await flow.cancelReunion(
                proposalId: proposalId)
            // Money copy branches on the projection: a waived
            // or no-payment cancel reports the same full-refund
            // outcome but must not read as a refund.
            if result.outcome == .cancelledHeldForReview {
                notice = tr("다시 만나기가 취소됐어요. 내 방지금은 확인 후 처리돼요.")
            }
            Haptic.success()
        } catch let failure as FormationFailure {
            notice = flow.hasUnknownOutcome(
                GroupFlowStore.Slot.cancelReunion(proposalId))
                ? nil : failure.userMessage
            if failure.requiresRefresh { await refresh() }
        } catch { notice = FormationFailure.generic.userMessage }
    }

    private func consentCard(_ proposal: ReunionProposal) -> some View {
        let slot = GroupFlowStore.Slot.decide(proposal.id)
        return formationCard {
            VStack(alignment: .leading, spacing: 10) {
                Text(tr("이 조건으로 다시 만날까요?")).font(.headline)
                if flow.hasUnknownOutcome(slot) {
                    OnboardingCaption(
                        text: tr("이전 요청의 결과를 확인하지 못했어요. 같은 선택으로 다시 확인해 주세요."),
                        isWarning: true)
                }
                if proposal.waiverRequested {
                    Toggle(tr("방지금 면제에도 동의해요"),
                           isOn: $waiverConsent)
                        .accessibilityIdentifier("foundation-reunion-waiver-consent")
                        .font(.subheadline)
                    Text(tr("면제 동의는 만남 동의와 따로 정해요. 면제에 동의하지 않고 만남에만 동의하면, 유료로 바뀌지 않고 이 제안은 마무리돼요."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                OnboardingPrimaryButton(
                    title: tr("이 조건에 동의하기"),
                    isWide: true, showsArrow: false,
                    isBusy: flow.isBusy(slot)
                ) {
                    Task { await decide(.consent) }
                }
                .disabled(flow.isBusy(slot))
                .accessibilityIdentifier("foundation-reunion-consent")
                WaitAction(symbol: "", title: tr("거절하기")) {
                    if flow.hasUnknownOutcome(slot) {
                        Task { await decide(.decline) }
                    } else {
                        asksDecline = true
                    }
                }
                .disabled(flow.isBusy(slot))
                .accessibilityIdentifier("foundation-reunion-decline")
                Text(tr("결정은 한 번만 할 수 있고 바꿀 수 없어요."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private func decide(_ decision: ReunionConsentDecision) async {
        guard let proposal = section.value, canRespond(proposal) else { return }
        notice = nil
        do {
            _ = try await flow.decideConsent(
                proposal: proposal, decision: decision,
                consentWaiver: decision == .consent
                    && proposal.waiverRequested && waiverConsent)
            Haptic.success()
        } catch FormationFlowError.payloadMismatch {
            await refresh()
            notice = tr("조건이 바뀌었어요. 최신 내용을 확인하고 다시 정해 주세요.")
        } catch let failure as FormationFailure {
            if failure == .versionConflict {
                // TERMS_CHANGED: the store already refreshed
                // (and reconciled any superseded unfinished
                // intent); ask again against the terms now
                // shown — a fresh decision is unblocked.
                waiverConsent = false
                notice = tr("조건이 바뀌어 최신 내용으로 새로고침했어요. 다시 확인하고 정해 주세요.")
            } else {
                notice = flow.hasUnknownOutcome(
                    GroupFlowStore.Slot.decide(proposal.id))
                    ? nil : failure.userMessage
                if failure.requiresRefresh { await refresh() }
            }
        } catch { notice = FormationFailure.generic.userMessage }
    }

    private func withdrawCard(_ proposal: ReunionProposal) -> some View {
        let slot = GroupFlowStore.Slot.withdraw(proposal.id)
        return formationCard {
            VStack(alignment: .leading, spacing: 8) {
                if flow.hasUnknownOutcome(slot) {
                    OnboardingCaption(
                        text: tr("이전 요청의 결과를 확인하지 못했어요. 같은 요청으로 다시 확인해 주세요."),
                        isWarning: true)
                    WaitAction(symbol: "",
                               title: tr("같은 요청으로 다시 확인")) {
                        Task { await withdraw() }
                    }
                    .disabled(flow.isBusy(slot))
                } else {
                    WaitAction(symbol: "", title: tr("제안 철회하기")) {
                        asksWithdraw = true
                    }
                    .disabled(flow.isBusy(slot))
                    .accessibilityIdentifier("foundation-reunion-withdraw")
                }
            }
        }
    }

    private func withdraw() async {
        guard let proposal = section.value, canRespond(proposal) else { return }
        notice = nil
        do {
            _ = try await flow.withdrawProposal(proposalId: proposalId)
            Haptic.success()
        } catch let failure as FormationFailure {
            notice = flow.hasUnknownOutcome(
                GroupFlowStore.Slot.withdraw(proposalId))
                ? nil : failure.userMessage
            if failure.requiresRefresh { await refresh() }
        } catch { notice = FormationFailure.generic.userMessage }
    }
}

// MARK: - 확정된 다시 만나기 Meeting (.034 anchor)

/// Meeting surfaces for a confirmed reunion. Every
/// meeting_* RPC takes the proposalId in the p_application_id
/// slot, so the existing question/chat/attendance/report
/// screens are keyed by proposalId here. Interest/after is
/// not part of the reunion contract and is not linked; the
/// next round is the Group retention vote.
struct ServerReunionMeetingView: View {
    @Bindable var home: FormationHomeStore
    let proposalId: UUID
    @State private var notice: String?
    @State private var venueLabel = ""
    @State private var locatingVenue = false
    @State private var asksVenueReject = false
    @Environment(\.scenePhase) private var scenePhase

    private var flow: MeetingFlowStore { home.meetingFlow }
    private var section: MeetingFlowStore.Section<MeetingDetail> {
        flow.detail(applicationId: proposalId)
    }

    var body: some View {
        FormationScreen {
            if let notice { OnboardingCaption(text: notice, isWarning: true) }
            if let detail = section.value {
                if section.failure != nil {
                    failureRow { Task { await refresh() } }
                }
                statusCard(detail)
                venueCard(detail)
                interactionCard
            } else if let failure = section.failure {
                ContentUnavailableView {
                    Label(tr("미팅 상태를 불러오지 못했어요"),
                          systemImage: "wifi.exclamationmark")
                } description: {
                    Text(failure == .unknownOutcome || failure == .generic
                         ? tr("연결을 확인하고 다시 시도해 주세요.")
                         : failure.userMessage)
                } actions: {
                    Button(tr("다시 시도")) { Task { await refresh() } }
                        .buttonStyle(.bordered)
                }
            } else {
                ProgressView().frame(maxWidth: .infinity).padding(.vertical, 40)
                OnboardingCaption(text: tr("미팅 상태를 불러오고 있어요"))
            }
        }
        .navigationTitle(tr("다시 만나기"))
        .task { await refresh() }
        .refreshable { await refresh() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await refresh() } }
        }
        .confirmationDialog(tr("장소 변경을 거절할까요?"),
                            isPresented: $asksVenueReject,
                            titleVisibility: .visible) {
            Button(tr("거절하기"), role: .destructive) {
                Task { await decideVenue(.reject) }
            }
            Button(tr("돌아가기"), role: .cancel) {}
        } message: {
            Text(tr("한 명이라도 거절하면 장소 변경이 취소되고 기존 장소가 유지돼요."))
        }
        .announcesWarning(notice)
    }

    private func refresh() async {
        await flow.refreshMeetingDetail(applicationId: proposalId)
        await flow.refreshAttendance(applicationId: proposalId)
    }

    private func statusCard(_ detail: MeetingDetail) -> some View {
        formationCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(title(detail)).font(.headline)
                    Spacer(minLength: 0)
                    PlanStatusPill(
                        text: statusLabel(detail),
                        emphasized: detail.status == .confirmed)
                }
                Label(PlanFormat.range(detail.startsAt, detail.endsAt),
                      systemImage: "calendar").font(.subheadline)
                let names = detail.participants
                    .compactMap(\.nickname)
                if !names.isEmpty {
                    Label(tr("함께하는 참가자 \(names.joined(separator: " · "))"),
                          systemImage: "person.3")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func title(_ detail: MeetingDetail) -> String {
        switch detail.status {
        case .confirmed: tr("다시 만나기가 확정됐어요")
        case .completed: tr("다시 만나기가 끝났어요")
        case .cancelled: tr("다시 만나기가 취소됐어요")
        case .unknown: tr("미팅 상태")
        }
    }

    private func statusLabel(_ detail: MeetingDetail) -> String {
        switch detail.status {
        case .confirmed: tr("확정")
        case .completed: tr("종료")
        case .cancelled: tr("취소")
        case .unknown: tr("확인 중")
        }
    }

    // MARK: Venue (meeting_venue_set/decide via proposalId)

    private func venueCard(_ detail: MeetingDetail) -> some View {
        formationCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(tr("만남 장소")).font(.headline)
                    Spacer(minLength: 0)
                    PlanStatusPill(
                        text: detail.pendingVenue != nil
                            ? tr("변경 동의 중")
                            : detail.venue != nil ? tr("확정") : tr("미정"),
                        emphasized: detail.venue != nil)
                }
                venueBody(detail)
            }
        }
    }

    @ViewBuilder private func venueBody(
        _ detail: MeetingDetail
    ) -> some View {
        if let venue = detail.venue {
            Label(venue.label, systemImage: "mappin.and.ellipse")
                .font(.subheadline.weight(.semibold))
        } else {
            Text(tr("아직 정해진 장소가 없어요. 누구든 먼저 정할 수 있어요."))
                .font(.subheadline).foregroundStyle(.secondary)
        }
        if let pending = detail.pendingVenue {
            Divider()
            Text(tr("장소 변경 제안")).font(.subheadline.weight(.semibold))
            Label(pending.venue.label, systemImage: "mappin")
                .font(.subheadline)
            Text(pending.proposedByMe
                 ? tr("내가 제안한 변경이에요. 네 명 모두 동의해야 바뀌어요.")
                 : tr("네 명 모두 동의해야 장소가 바뀌어요."))
                .font(.footnote).foregroundStyle(.secondary)
            Text(tr("동의 \(pending.consentCount)/\(pending.consentTotal)명"))
                .font(.footnote.weight(.semibold))
            if let mine = pending.myDecision {
                Text(mine == .consent
                     ? tr("동의했어요. 나머지 분들의 동의를 기다리고 있어요.")
                     : tr("내 결정이 기록됐어요."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            if detail.canDecideVenue(now: Date()) {
                let slot = MeetingFlowStore.Slot.venueDecide(
                    pending.venue.venueId)
                if flow.hasUnknownOutcome(slot) {
                    OnboardingCaption(
                        text: tr("이전 결정의 결과를 확인하지 못했어요. 같은 결정으로 다시 확인해 주세요."),
                        isWarning: true)
                }
                HStack(spacing: 10) {
                    WaitAction(symbol: "",
                               title: pending.myDecision == .consent
                                   ? tr("동의했어요 ✓") : tr("동의하기")) {
                        Task { await decideVenue(.consent) }
                    }
                    .disabled(flow.isBusy(slot))
                    WaitAction(symbol: "", title: tr("거절하기")) {
                        asksVenueReject = true
                    }
                    .disabled(flow.isBusy(slot))
                }
            } else if detail.status == .confirmed {
                Text(tr("미팅이 시작돼 장소 변경 동의를 받을 수 없어요."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        } else if detail.canProposeVenue(now: Date()) {
            Divider()
            Text(detail.venue == nil
                 ? tr("장소 정하기") : tr("장소 변경 제안하기"))
                .font(.subheadline.weight(.semibold))
            if detail.venue != nil {
                Text(tr("변경은 네 명 모두 동의해야 확정돼요."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            TextField(tr("장소 이름 (예: 홍대입구역 9번 출구 앞)"),
                      text: $venueLabel, axis: .vertical)
                .textFieldStyle(.roundedBorder)
            let slot = MeetingFlowStore.Slot.venueSet(proposalId)
            if flow.hasUnknownOutcome(slot) {
                OnboardingCaption(
                    text: tr("이전 제안의 결과를 확인하지 못했어요. 같은 제안으로 다시 확인해 주세요."),
                    isWarning: true)
            }
            OnboardingPrimaryButton(
                title: flow.hasUnknownOutcome(slot)
                    ? tr("같은 제안으로 다시 확인")
                    : tr("현재 위치로 장소 제안하기"),
                isWide: true, showsArrow: false,
                isBusy: locatingVenue || flow.isBusy(slot)
            ) {
                Task { await proposeVenue() }
            }
            .disabled(locatingVenue || flow.isBusy(slot)
                      || venueLabel.trimmingCharacters(
                          in: .whitespacesAndNewlines).isEmpty)
            Text(tr("현재 위치 좌표는 체크인 기준점으로만 쓰이고, 참가자에게만 보여요."))
                .font(.footnote).foregroundStyle(.secondary)
        } else if detail.status == .confirmed {
            Text(tr("미팅이 시작돼 장소를 바꿀 수 없어요."))
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    private func proposeVenue() async {
        notice = nil
        locatingVenue = true
        defer { locatingVenue = false }
        do {
            let fresh = try await MeetingLocationProvider
                .currentCoordinate()
            let proposal = flow.venueProposal(
                applicationId: proposalId, label: venueLabel,
                fresh: fresh)
            let detail = try await flow.setVenue(
                applicationId: proposalId, label: proposal.label,
                coordinate: proposal.coordinate)
            venueLabel = ""
            notice = detail.pendingVenue != nil
                ? tr("장소 변경을 제안했어요. 네 명 모두 동의하면 확정돼요.")
                : nil
            Haptic.success()
        } catch let failure as FormationFailure {
            notice = flow.hasUnknownOutcome(
                MeetingFlowStore.Slot.venueSet(proposalId))
                ? nil : failure.userMessage
            if failure.requiresRefresh { await refresh() }
        } catch MeetingLocationError.denied {
            notice = tr("위치 권한이 필요해요. 설정에서 위치를 허용해 주세요.")
        } catch {
            notice = tr("위치를 확인하지 못했어요. 다시 시도해 주세요.")
        }
    }

    private func decideVenue(_ decision: VenueDecision) async {
        guard let pending = section.value?.pendingVenue else {
            return
        }
        notice = nil
        do {
            let detail = try await flow.decideVenue(
                applicationId: proposalId,
                venueId: pending.venue.venueId, decision: decision)
            if decision == .reject {
                notice = tr("장소 변경을 거절했어요. 기존 장소가 유지돼요.")
            } else if detail.pendingVenue == nil {
                notice = tr("네 명 모두 동의해 장소가 바뀌었어요.")
                Haptic.success()
            }
        } catch let failure as FormationFailure {
            notice = flow.hasUnknownOutcome(
                MeetingFlowStore.Slot.venueDecide(pending.venue.venueId))
                ? nil : failure.userMessage
            if failure.requiresRefresh { await refresh() }
        } catch { notice = FormationFailure.generic.userMessage }
    }

    // MARK: Interaction entry

    private var interactionCard: some View {
        formationCard {
            VStack(alignment: .leading, spacing: 4) {
                meetingLink(title: tr("질문과 답변"),
                            subtitle: tr("상대 팀원에게 개인당 3개까지 질문할 수 있어요."),
                            symbol: "questionmark.bubble") {
                    ServerQuestionListView(store: home,
                                           applicationId: proposalId,
                                           isReunion: true)
                }
                Divider()
                meetingLink(title: tr("그룹 채팅"),
                            subtitle: tr("시작 6시간 전부터 종료까지 열리고, 이후 7일 동안 볼 수 있어요."),
                            symbol: "bubble.left.and.bubble.right") {
                    ServerChatView(store: home,
                                   applicationId: proposalId)
                }
                Divider()
                meetingLink(title: tr("출석 확인"),
                            subtitle: tr("시작 30분 전부터 30분 후까지, 장소에서 200m 안에서 체크인해요."),
                            symbol: "location") {
                    ServerAttendanceView(store: home,
                                         applicationId: proposalId)
                }
                Divider()
                meetingLink(title: tr("신고하기"),
                            subtitle: tr("상대 팀원의 언행이나 안전 문제를 운영팀에 알려요."),
                            symbol: "exclamationmark.bubble") {
                    MeetingReportView(store: home,
                                      applicationId: proposalId,
                                      context: .meeting,
                                      contextRefId: nil)
                }
            }
        }
    }

    private func meetingLink<Destination: View>(
        title: String, subtitle: String, symbol: String,
        @ViewBuilder destination: () -> Destination
    ) -> some View {
        NavigationLink {
            destination()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .frame(width: 36, height: 36)
                    .background(Color.primary.opacity(0.07), in: Circle())
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.subheadline.weight(.semibold))
                    Text(subtitle).font(.footnote).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .padding(.vertical, 8)
            .contentShape(Rectangle())
            .foregroundStyle(.primary)
        }
        .buttonStyle(.plain)
    }
}

/// Inbox destination for kind=reunion: opens the proposal
/// detail. An ended or revoked relation fails closed inside
/// the detail's unavailable state (existence-hidden PT404).
struct ServerReunionInboxView: View {
    @Bindable var flow: GroupFlowStore
    let proposalId: UUID
    var home: FormationHomeStore? = nil
    var body: some View {
        ServerReunionDetailView(flow: flow, proposalId: proposalId,
                                home: home)
    }
}
