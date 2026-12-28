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
// - a waived reunion shows no payment/refund language: no
//   payment happened. The deposit path shows obligation
//   status/deadline only and fails closed as payment-pending
//   because no reunion payment-intent RPC exists yet (Codex
//   boundary gap); no payment action is invented here.

extension ProposalStatus {
    var label: String {
        switch self {
        case .proposed, .consenting: tr("동의 진행 중")
        case .consentComplete: tr("동의 완료 · 자리 확인 중")
        case .paymentPending: tr("임시 예약 · 결제 대기")
        case .confirmed: tr("다시 만나기 확정")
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
    @State private var notice: String?
    @Environment(\.scenePhase) private var scenePhase

    private var section: GroupFlowStore.Section<[ReunionProposal]> {
        flow.proposalList(groupId: group.id)
    }
    private var currentGroup: MeetingGroup {
        flow.group(id: group.id).value ?? group
    }

    var body: some View {
        FormationScreen {
            if let notice { OnboardingCaption(text: notice, isWarning: true) }
            if let proposals = section.value {
                if section.failure != nil {
                    failureRow { Task { await refresh() } }
                }
                if proposals.isEmpty {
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
                            flow: flow, proposalId: proposal.id)
                    } label: {
                        ReunionRow(proposal: proposal)
                    }
                    .buttonStyle(.plain)
                }
                if currentGroup.canProposeReunion {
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
                }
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

    private var slot: String { GroupFlowStore.Slot.propose(groupId) }
    private var input: ReunionInput {
        ReunionInput(startsAt: startsAt, endsAt: endsAt,
                     regionCode: region, anywhere: anywhere,
                     activityCodes: activityCodes,
                     waiverRequested: waiverRequested)
    }

    var body: some View {
        FormationScreen {
            if let notice { OnboardingCaption(text: notice, isWarning: true) }
            if flow.hasUnknownOutcome(slot) {
                OnboardingCaption(
                    text: tr("이전 요청의 결과를 확인하지 못했어요. 그때 입력한 내용과 똑같이 입력해 다시 확인해 주세요."),
                    isWarning: true)
            }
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
            Text(tr("제안하면 내 동의가 함께 기록돼요. 나머지 세 명 모두 동의해야 확정되고, 동의 기한은 제안 후 24시간과 시작 15분 전 중 이른 쪽이에요."))
                .font(.footnote).foregroundStyle(.secondary)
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
                    .font(.subheadline)
                if !anywhere {
                    TextField(tr("지역 (예: 마포구)"), text: $region)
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
                    .font(.subheadline)
                Text(waiverRequested
                     ? tr("네 명 모두 면제에 따로 동의해야 방지금 없이 확정돼요. 한 명이라도 동의하지 않으면 이 제안은 마무리돼요.")
                     : tr("네 명 모두 동의한 뒤 각자 방지금을 결제하면 확정돼요."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private func propose() async {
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
    @State private var notice: String?
    @State private var waiverConsent = false
    @State private var asksDecline = false
    @State private var asksWithdraw = false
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
                if proposal.myObligation != nil
                    || proposal.status == .paymentPending
                    || proposal.status == .confirmed {
                    obligationCard(proposal)
                }
                if proposal.canDecide {
                    consentCard(proposal)
                }
                if proposal.canWithdraw {
                    withdrawCard(proposal)
                }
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
        .announcesWarning(notice)
    }

    private func refresh() async {
        await flow.refreshProposal(id: proposalId)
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
        case .declined, .expired, .withdrawn, .invalidated,
             .paymentFailed:
            // Result only: who declined is never projected.
            return tr("이 제안으로는 다시 만나지 않기로 마무리됐어요. 새 제안을 보낼 수 있어요.")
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

    /// Obligation status/deadline only. Waived means no
    /// payment or refund exists; due in payment_pending fails
    /// closed because the reunion payment intent RPC does not
    /// exist yet — no pay button is invented.
    private func obligationCard(_ proposal: ReunionProposal) -> some View {
        formationCard {
            VStack(alignment: .leading, spacing: 8) {
                Text(tr("내 방지금")).font(.headline)
                if proposal.isWaived {
                    Label(tr("방지금이 면제됐어요"),
                          systemImage: "checkmark.circle.fill")
                        .font(.subheadline.weight(.semibold))
                    Text(tr("결제하거나 환불받을 금액은 없어요."))
                        .font(.footnote).foregroundStyle(.secondary)
                } else if let obligation = proposal.myObligation {
                    Text(obligationText(obligation))
                        .font(.subheadline)
                    if let deadline = obligation.paymentDeadline,
                       obligation.status == .due {
                        Label(tr("\(PlanFormat.deadline(deadline))까지 결제해 주세요"),
                              systemImage: "clock")
                            .font(.footnote.weight(.semibold))
                    }
                    if proposal.isPaymentPendingWithoutIntent {
                        OnboardingCaption(
                            text: tr("결제 연결이 준비 중이에요. 아직 결제 완료로 표시되지 않으며, 준비되면 여기에서 결제할 수 있어요."),
                            isWarning: true)
                        WaitAction(symbol: "",
                                   title: tr("결제 상태 새로고침")) {
                            Task { await refresh() }
                        }
                    }
                } else {
                    Text(tr("방지금 상태를 확인하고 있어요."))
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func obligationText(_ obligation: ReunionObligation) -> String {
        switch obligation.status {
        case .due: tr("\(obligation.amountKrw)원 결제 대기 중")
        case .paid: tr("\(obligation.amountKrw)원 결제 완료")
        case .refundPending: tr("환불 진행 중")
        case .refunded: tr("환불 완료")
        case .held: tr("정산 확인 중")
        case .expired: tr("결제 기한이 지났어요")
        case .waived: tr("방지금 면제")
        case .unknown: tr("상태 확인 중")
        }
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
                WaitAction(symbol: "", title: tr("거절하기")) {
                    if flow.hasUnknownOutcome(slot) {
                        Task { await decide(.decline) }
                    } else {
                        asksDecline = true
                    }
                }
                .disabled(flow.isBusy(slot))
                Text(tr("결정은 한 번만 할 수 있고 바꿀 수 없어요."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private func decide(_ decision: ReunionConsentDecision) async {
        guard let proposal = section.value else { return }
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
                }
            }
        }
    }

    private func withdraw() async {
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

/// Inbox destination for kind=reunion: opens the proposal
/// detail. An ended or revoked relation fails closed inside
/// the detail's unavailable state (existence-hidden PT404).
struct ServerReunionInboxView: View {
    @Bindable var flow: GroupFlowStore
    let proposalId: UUID
    var body: some View {
        ServerReunionDetailView(flow: flow, proposalId: proposalId)
    }
}
