import SwiftUI

// S2-E Meeting screens: payment waiting / participant
// progress / failure-retry-expiry, confirmed Meeting detail,
// refund/settlement status. Questions, chat and attendance
// live in MeetingInteractionViews.
//
// Visual language is the existing server canon
// (FormationScreen + formationCard, PlanStatusPill,
// OnboardingCaption, WaitAction); no new design tokens.
// Server projections decide every state: a created payment
// intent is never shown as paid, the client clock never
// decides deadline expiry, and other participants are only
// the aggregate paidCount/totalCount.

struct ServerMeetingView: View {
    @Bindable var store: FormationHomeStore
    let teamId: UUID
    let applicationId: UUID
    @State private var notice: String?
    @State private var asksCancel = false
    @Environment(\.scenePhase) private var scenePhase

    private var flow: MeetingFlowStore { store.meetingFlow }
    private var section: MeetingFlowStore.Section<PaymentStatus> {
        flow.payment(applicationId: applicationId)
    }
    private var detail: ApplicationDetail? {
        store.planFlow.applicationDetails[applicationId]
    }

    var body: some View {
        FormationScreen {
            if let notice { OnboardingCaption(text: notice, isWarning: true) }
            if let payment = section.value {
                if section.failure != nil {
                    failureRow { Task { await refresh() } }
                }
                statusCard(payment)
                if let detail, let snapshot = detail.summary.snapshot {
                    termsCard(snapshot, payment: payment)
                }
                if payment.isConfirmed {
                    interactionCard
                }
                refundCard(payment)
                if payment.isPaymentPending || payment.isConfirmed {
                    cancelCard(payment)
                }
            } else if section.failure != nil {
                ContentUnavailableView {
                    Label(tr("미팅 상태를 불러오지 못했어요"),
                          systemImage: "wifi.exclamationmark")
                } description: {
                    Text(tr("연결을 확인하고 다시 시도해 주세요."))
                } actions: {
                    Button(tr("다시 시도")) { Task { await refresh() } }
                        .buttonStyle(.bordered)
                }
            } else {
                ProgressView().frame(maxWidth: .infinity).padding(.vertical, 40)
                OnboardingCaption(text: tr("미팅 상태를 불러오고 있어요"))
            }
        }
        .navigationTitle(tr("미팅"))
        .task { await refresh() }
        .refreshable { await refresh() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await refresh() } }
        }
        .confirmationDialog(tr("미팅을 취소할까요?"), isPresented: $asksCancel,
                            titleVisibility: .visible) {
            Button(tr("미팅 취소하기"), role: .destructive) {
                Task { await cancel() }
            }
            Button(tr("돌아가기"), role: .cancel) {}
        } message: {
            Text(tr("한 명이 취소하면 미팅 전체가 취소돼요. 환불 가능 여부는 서버 상태로 정해져요."))
        }
        .announcesWarning(notice)
    }

    private func refresh() async {
        await flow.refreshPayment(applicationId: applicationId)
        await store.planFlow.refreshApplication(id: applicationId)
    }

    // MARK: Status / payment

    private func statusCard(_ payment: PaymentStatus) -> some View {
        formationCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(title(payment)).font(.headline)
                    Spacer(minLength: 0)
                    PlanStatusPill(
                        text: payment.applicationStatus.label,
                        emphasized: payment.isPaymentPending || payment.isConfirmed)
                }
                Text(detail(payment))
                    .font(.subheadline).foregroundStyle(.secondary)
                if payment.totalCount > 0 {
                    progressRow(payment)
                }
                if let deadline = payment.paymentDeadline, payment.isPaymentPending {
                    Label(tr("\(PlanFormat.deadline(deadline))까지 결제해 주세요"),
                          systemImage: "clock")
                        .font(.footnote.weight(.semibold))
                    Text(tr("기한 안에 승인된 결제는 늦게 도착해도 유효해요. 기한이 지나면 임시 예약이 해제되고, 이미 결제한 분은 전액 환불돼요."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                paymentAction(payment)
            }
        }
    }

    private func title(_ payment: PaymentStatus) -> String {
        switch payment.applicationStatus {
        case .paymentPending: tr("결제 대기 중")
        case .confirmed: tr("미팅이 확정됐어요")
        case .cancelled: tr("미팅이 취소됐어요")
        default: tr("미팅 상태")
        }
    }

    private func detail(_ payment: PaymentStatus) -> String {
        switch payment.applicationStatus {
        case .paymentPending:
            tr("네 명 모두 방지금을 결제하면 미팅이 확정돼요. 아직 확정된 건 아니에요.")
        case .confirmed:
            tr("전원 결제가 끝나 미팅이 확정됐어요. 질문과 채팅을 이용할 수 있어요.")
        case .cancelled:
            tr("취소된 미팅이에요. 환불 상태는 아래에서 확인할 수 있어요.")
        case .ended, .withdrawn, .expired, .paymentFailed:
            tr("이 미팅은 마무리됐어요.")
        default:
            tr("상태를 확인하고 있어요.")
        }
    }

    private func progressRow(_ payment: PaymentStatus) -> some View {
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

    @ViewBuilder private func paymentAction(_ payment: PaymentStatus) -> some View {
        let slot = MeetingFlowStore.Slot.pay(applicationId)
        if payment.myObligation?.status == .paid {
            Label(tr("내 방지금 결제가 완료됐어요"), systemImage: "checkmark.circle.fill")
                .font(.subheadline.weight(.semibold))
        } else if payment.paymentUnknown {
            OnboardingCaption(
                text: tr("결제 결과를 확인하고 있어요. 중복 결제를 막기 위해 새 결제를 시작할 수 없어요."),
                isWarning: true)
            WaitAction(symbol: "", title: tr("결제 상태 새로고침")) {
                Task { await refresh() }
            }
        } else if payment.canPay {
            if payment.paymentFailed {
                OnboardingCaption(
                    text: tr("결제가 실패했어요. 기한 안에 다시 시도할 수 있어요."),
                    isWarning: true)
            }
            if flow.hasUnknownOutcome(slot) {
                OnboardingCaption(
                    text: tr("이전 요청의 결과를 확인하지 못했어요. 같은 요청으로 다시 확인해 주세요."),
                    isWarning: true)
            }
            OnboardingPrimaryButton(
                title: flow.hasUnknownOutcome(slot)
                    ? tr("같은 요청으로 다시 확인")
                    : payment.paymentFailed
                        ? tr("방지금 다시 결제하기")
                        : tr("방지금 \(payment.amountKRW)원 결제하기"),
                isWide: true, showsArrow: false,
                isBusy: flow.isBusy(slot)
            ) {
                Task { await pay() }
            }
            .disabled(flow.isBusy(slot))
            Text(tr("결제 수단 연결이 끝나기 전에는 결제 완료로 표시되지 않아요."))
                .font(.footnote).foregroundStyle(.secondary)
        } else if payment.isPaymentPending {
            Text(tr("결제가 진행 중이에요. 상태가 바뀌면 여기에 표시돼요."))
                .font(.footnote).foregroundStyle(.secondary)
            WaitAction(symbol: "", title: tr("결제 상태 새로고침")) {
                Task { await refresh() }
            }
        }
    }

    private func pay() async {
        notice = nil
        do {
            _ = try await flow.pay(applicationId: applicationId)
            await store.planFlow.refreshApplication(id: applicationId)
            await store.planFlow.refreshApplications(teamId: teamId)
        } catch let failure as FormationFailure {
            notice = flow.hasUnknownOutcome(MeetingFlowStore.Slot.pay(applicationId))
                ? nil : failure.userMessage
            if failure.requiresRefresh { await refresh() }
        } catch { notice = FormationFailure.generic.userMessage }
    }

    // MARK: Terms / participants

    private func termsCard(_ snapshot: TermsSnapshot,
                           payment: PaymentStatus) -> some View {
        formationCard {
            VStack(alignment: .leading, spacing: 8) {
                Text(tr("미팅 조건")).font(.headline)
                Label(snapshot.activityTitles.joined(separator: " · "),
                      systemImage: "sparkles").font(.subheadline)
                Label(PlanFormat.range(payment.meetingStartsAt ?? snapshot.startsAt,
                                       payment.meetingEndsAt ?? snapshot.endsAt),
                      systemImage: "calendar").font(.subheadline)
                Label(snapshot.regionLabel, systemImage: "mappin.and.ellipse")
                    .font(.subheadline)
                Label(tr("방지금 1인 \(payment.amountKRW)원"), systemImage: "won.circle")
                    .font(.subheadline)
                if let detail, !detail.opponentMembers.isEmpty {
                    Divider()
                    Text(tr("상대 팀")).font(.subheadline.weight(.semibold))
                    ForEach(detail.opponentMembers) { member in
                        HStack(spacing: 12) {
                            MemberFace(member: member, size: 40,
                                       photo: member.photos.first.flatMap {
                                           store.planFlow.cachedPhoto(
                                               photoId: $0.id, applicationId: applicationId)
                                               .flatMap(UIImage.init(data:))
                                       })
                            Text(member.nickname).font(.subheadline)
                            Spacer(minLength: 0)
                        }
                        .task {
                            if let photoId = member.photos.first?.id {
                                await store.planFlow.loadPhoto(
                                    photoId: photoId, applicationId: applicationId)
                            }
                        }
                    }
                }
            }
        }
    }

    private var interactionCard: some View {
        formationCard {
            VStack(alignment: .leading, spacing: 4) {
                meetingLink(title: tr("질문과 답변"),
                            subtitle: tr("상대 팀원에게 개인당 3개까지 질문할 수 있어요."),
                            symbol: "questionmark.bubble") {
                    ServerQuestionListView(store: store, applicationId: applicationId)
                }
                Divider()
                meetingLink(title: tr("그룹 채팅"),
                            subtitle: tr("시작 6시간 전부터 종료까지 열리고, 이후 7일 동안 볼 수 있어요."),
                            symbol: "bubble.left.and.bubble.right") {
                    ServerChatView(store: store, applicationId: applicationId)
                }
                Divider()
                meetingLink(title: tr("출석 확인"),
                            subtitle: tr("시작 30분 전부터 30분 후까지, 장소에서 200m 안에서 체크인해요."),
                            symbol: "location") {
                    ServerAttendanceView(store: store, applicationId: applicationId)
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

    // MARK: Refund / settlement

    private func refundCard(_ payment: PaymentStatus) -> some View {
        formationCard {
            VStack(alignment: .leading, spacing: 8) {
                Text(tr("환불 · 정산")).font(.headline)
                Text(refundDetail(payment))
                    .font(.subheadline).foregroundStyle(.secondary)
                if let until = payment.fullRefundUntil, payment.isConfirmed {
                    Label(tr("\(PlanFormat.deadline(until))까지 취소하면 전액 환불돼요"),
                          systemImage: "arrow.uturn.backward.circle")
                        .font(.footnote)
                }
                if let grace = payment.graceUntil, payment.isConfirmed {
                    Text(tr("확정 직후 취소 유예는 \(PlanFormat.deadline(grace))까지예요."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if let refundedAt = payment.myObligation?.refundedAt {
                    Label(tr("\(PlanFormat.deadline(refundedAt))에 환불이 완료됐어요"),
                          systemImage: "checkmark.circle")
                        .font(.footnote)
                }
            }
        }
    }

    private func refundDetail(_ payment: PaymentStatus) -> String {
        switch payment.myObligation?.status {
        case .due:
            tr("아직 결제 전이에요. 결제 후 취소하면 환불 상태가 여기에 표시돼요.")
        case .paid:
            tr("결제 완료 상태예요. 참석하면 미팅 후 환불 절차가 진행돼요.")
        case .refundPending:
            tr("환불이 진행 중이에요. 완료되면 여기에 표시돼요.")
        case .refunded:
            tr("전액 환불이 완료됐어요.")
        case .held:
            tr("취소 사유를 확인하고 있어요. 확인이 끝나기 전에는 환불·몰수가 확정되지 않아요.")
        case .expired:
            tr("결제 기한이 지나 종료됐어요. 결제하지 않은 금액은 청구되지 않아요.")
        case .waived:
            tr("방지금이 면제됐어요.")
        case .unknown, nil:
            tr("환불 상태를 확인하고 있어요.")
        }
    }

    // MARK: Cancel

    private func cancelCard(_ payment: PaymentStatus) -> some View {
        let slot = MeetingFlowStore.Slot.cancel(applicationId)
        return formationCard {
            VStack(alignment: .leading, spacing: 8) {
                if flow.hasUnknownOutcome(slot) {
                    OnboardingCaption(
                        text: tr("이전 취소 요청의 결과를 확인하지 못했어요. 같은 요청으로 다시 확인해 주세요."),
                        isWarning: true)
                    WaitAction(symbol: "", title: tr("같은 요청으로 다시 확인")) {
                        Task { await cancel() }
                    }
                    .disabled(flow.isBusy(slot))
                } else {
                    WaitAction(symbol: "", title: tr("미팅 취소하기")) {
                        asksCancel = true
                    }
                    .disabled(flow.isBusy(slot))
                    Text(tr("한 명이 취소하면 미팅 전체가 취소돼요."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func cancel() async {
        notice = nil
        do {
            let result = try await flow.cancel(applicationId: applicationId)
            notice = result.outcome == .cancelledFaultHeld
                ? tr("미팅이 취소됐어요. 취소한 분의 방지금은 확인 후 처리돼요.")
                : nil
            await store.planFlow.refreshApplication(id: applicationId)
            await store.planFlow.refreshApplications(teamId: teamId)
        } catch let failure as FormationFailure {
            notice = flow.hasUnknownOutcome(MeetingFlowStore.Slot.cancel(applicationId))
                ? nil : failure.userMessage
            if failure.requiresRefresh { await refresh() }
        } catch { notice = FormationFailure.generic.userMessage }
    }
}
