import SwiftUI
import MapKit

// S2-E Meeting screens, extended by S3-A: payment waiting /
// participant progress / failure-retry-expiry, confirmed
// Meeting detail with venue set/change consent,
// refund/settlement status with dispute entry, and
// meeting-context report entry. Questions, chat and
// attendance live in MeetingInteractionViews.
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
    /// Owning team when known; nil after team dissolution /
    /// inbox resolution without an active team. Only the
    /// team-list refresh is skipped then — the Meeting and
    /// refund projections are relation-checked server-side.
    let teamId: UUID?
    let applicationId: UUID
    @State private var notice: String?
    @State private var asksCancel = false
    @State private var photos = PhotoBook()
    @Environment(\.scenePhase) private var scenePhase

    private var flow: MeetingFlowStore { store.meetingFlow }
    private var section: MeetingFlowStore.Section<PaymentStatus> {
        flow.payment(applicationId: applicationId)
    }
    private var detail: ApplicationDetail? {
        store.planFlow.applicationDetails[applicationId]
    }

    /// 결제를 기다리는 동안은 청록, 확정되면 파랑, 끝났거나 취소됐으면 조용한 색
    private var tone: Tone { (section.value?.applicationStatus ?? detail?.summary.status ?? .paymentPending).tone }

    var body: some View {
        FormationScreen(tone: tone) {
            if let notice { OnboardingCaption(text: notice, isWarning: true) }
            if let payment = section.value {
                if section.failure != nil {
                    failureRow { Task { await refresh() } }
                }
                ServerHead(word: payment.applicationStatus.bigWord, isWaiting: payment.isPaymentPending)
                statusCard(payment)
                if let detail, !detail.opponentMembers.isEmpty { opponents(detail) }
                if let detail, let snapshot = detail.summary.snapshot {
                    termsCard(snapshot, payment: payment)
                }
                if payment.showsInteractionCard {
                    ServerVenueCard(flow: flow, applicationId: applicationId, notice: $notice)
                    interactionCard
                }
                if payment.showsInteractionCard || payment.showsReportCard {
                    MeetingSafetyCard(store: store, applicationId: applicationId, isReunion: false)
                }
                refundCard(payment)
                settlementCard
                if payment.isPaymentPending || (payment.isConfirmed && payment.meetingStartsAt.map { $0 > Date() } == true) {
                    cancelCard(payment)
                }
            } else if let failure = section.failure {
                ServerNotice {
                    Label(tr("미팅 상태를 불러오지 못했어요"),
                          systemImage: "wifi.exclamationmark")
                } description: {
                    // Permission/state failures keep their own
                    // copy; only transport failures read as a
                    // connection problem.
                    Text(failure == .unknownOutcome || failure == .generic
                         ? tr("연결을 확인하고 다시 시도해 주세요.")
                         : failure.userMessage)
                } actions: {
                    Button(tr("다시 시도")) { Task { await refresh() } }
                        .buttonStyle(ServerPill())
                }
            } else {
                ProgressView().tint(.white).frame(maxWidth: .infinity).padding(.vertical, 40)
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
        if let payment = section.value, payment.showsInteractionCard || payment.showsReportCard {
            await flow.refreshMeetingDetail(applicationId: applicationId)
            if payment.showsInteractionCard {
                await flow.refreshAttendance(applicationId: applicationId)
            }
        }
        await store.planFlow.refreshApplication(id: applicationId)
        await store.planFlow.revalidatePhotos(
            applicationId: applicationId)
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
                    .font(.subheadline).foregroundStyle(.vibeSoft)
                if payment.isCompleted {
                    completedParticipantsRow
                } else if payment.totalCount > 0 {
                    progressRow(payment)
                }
                if let deadline = payment.paymentDeadline, payment.isPaymentPending {
                    Label(tr("\(PlanFormat.deadline(deadline))까지 결제해 주세요"),
                          systemImage: "clock")
                        .font(.footnote.weight(.semibold))
                    Text(tr("기한 안에 승인된 결제는 늦게 도착해도 유효해요. 기한이 지나면 임시 예약이 해제되고, 이미 결제한 분은 전액 환불돼요."))
                        .font(.footnote).foregroundStyle(.vibeSoft)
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
        case .completed: tr("미팅이 끝났어요")
        default: tr("미팅 상태")
        }
    }

    private func detail(_ payment: PaymentStatus) -> String {
        switch payment.applicationStatus {
        case .paymentPending:
            tr("네 명 모두 방지금을 결제하면 미팅이 확정돼요. 아직 확정된 건 아니에요.")
        case .confirmed:
            tr("전원 결제가 끝나 미팅이 확정됐어요.")
        case .cancelled:
            tr("취소된 미팅이에요. 환불 상태는 아래에서 확인할 수 있어요.")
        case .completed:
            tr("끝난 미팅이에요. 환불 상태는 아래에서 확인할 수 있어요.")
        case .ended, .withdrawn, .expired, .paymentFailed:
            tr("이 미팅은 마무리됐어요.")
        default:
            tr("상태를 확인하고 있어요.")
        }
    }

    /// Completed Meeting: the other three participants by name
    /// (my teammate + both opponents) from the Application
    /// projection; individual obligation states stay private.
    @ViewBuilder private var completedParticipantsRow: some View {
        if let detail {
            let names = detail.myTeamConsents.filter { !$0.isMe }
                .map(\.nickname)
                + detail.opponentMembers.map(\.nickname)
            if !names.isEmpty {
                Label(tr("함께한 참가자 \(names.joined(separator: " · "))"),
                      systemImage: "person.3")
                    .font(.footnote).foregroundStyle(.vibeSoft)
            }
        }
    }

    private func progressRow(_ payment: PaymentStatus) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            BesideOrBelow {
                HStack(spacing: 8) {
                    ForEach(0..<payment.totalCount, id: \.self) { index in
                        Image(systemName: index < payment.paidCount
                              ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(index < payment.paidCount
                                             ? AnyShapeStyle(.vibeInk)
                                             : AnyShapeStyle(.vibeSoft))
                            .accessibilityHidden(true)
                    }
                }
                Spacer(minLength: 0)
                Text(tr("\(payment.paidCount)/\(payment.totalCount)명 결제 완료"))
                    .font(.footnote).foregroundStyle(.vibeSoft)
            }
            .accessibilityElement(children: .combine)
            Text(tr("다른 참가자 개인의 결제 여부는 공개되지 않아요."))
                .font(.footnote).foregroundStyle(.vibeSoft)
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
            ServerAction(title: tr("결제 상태 새로고침")) {
                Task { await refresh() }
            }
            .accessibilityIdentifier("foundation-meeting-refresh")
        } else if payment.canPay && store.allowsPaymentIntent != true {
            OnboardingCaption(text: tr("결제 서비스 연결 전에는 방지금을 결제할 수 없어요."), isWarning: true)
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
            .accessibilityIdentifier("foundation-meeting-pay")
            Text(tr("결제 수단 연결이 끝나기 전에는 결제 완료로 표시되지 않아요."))
                .font(.footnote).foregroundStyle(.vibeSoft)
        } else if payment.isPaymentPending {
            Text(tr("결제가 진행 중이에요. 상태가 바뀌면 여기에 표시돼요."))
                .font(.footnote).foregroundStyle(.vibeSoft)
            ServerAction(title: tr("결제 상태 새로고침")) {
                Task { await refresh() }
            }
            .accessibilityIdentifier("foundation-meeting-refresh")
        }
    }

    private func pay() async {
        guard store.allowsPaymentIntent == true else { return }
        notice = nil
        do {
            _ = try await flow.pay(applicationId: applicationId)
            await store.planFlow.refreshApplication(id: applicationId)
            if let teamId {
                await store.planFlow.refreshApplications(teamId: teamId)
            }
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
                FitWord(word: (payment.meetingStartsAt ?? snapshot.startsAt).bigWhen, limit: 10)
                    .frame(height: 78)
                    .padding(.vertical, 4)
                    .accessibilityHidden(true)
                Label(snapshot.activityTitles.joined(separator: " · "),
                      systemImage: "square.grid.2x2").font(.subheadline)
                Label(PlanFormat.range(payment.meetingStartsAt ?? snapshot.startsAt,
                                       payment.meetingEndsAt ?? snapshot.endsAt),
                      systemImage: "calendar").font(.subheadline)
                Label(snapshot.regionLabel, systemImage: "mappin.and.ellipse")
                    .font(.subheadline)
                Label(tr("방지금 1인 \(payment.amountKRW)원"), systemImage: "wonsign.circle")
                    .font(.subheadline)
            }
        }
    }

    /// 상대 팀 두 사람. 사진은 서버가 준 것을 그때그때 저장 도구에서 읽는다: 거둔 사진이나 끊긴 관계의 사진은 남지 않는다.
    private func opponents(_ detail: ApplicationDetail) -> some View {
        let team = CandidateTeam(detail) { id in
            photos.image(id, from: store.planFlow.cachedPhoto(photoId: id, applicationId: applicationId))
        }
        return PairPhotos(members: team.members)
            .frame(height: 200)
            .task(id: detail.opponentMembers.compactMap { $0.photos.first?.id }) {
                for id in detail.opponentMembers.compactMap({ $0.photos.first?.id }) {
                    await store.planFlow.loadPhoto(photoId: id, applicationId: applicationId)
                }
            }
    }

    private var interactionCard: some View {
        formationCard {
            VStack(alignment: .leading, spacing: 4) {
                meetingLink(title: tr("질문과 답변"),
                            subtitle: tr("상대 팀원에게 개인당 3개까지 질문할 수 있어요."),
                            symbol: "questionmark.bubble",
                            identifier: "foundation-meeting-question") {
                    ServerQuestionListView(store: store, applicationId: applicationId)
                }
                Divider()
                meetingLink(title: tr("그룹 채팅"),
                            subtitle: flow.detail(applicationId: applicationId).value?.chatSummary ?? tr("채팅 상태를 확인하고 있어요."),
                            symbol: "bubble.left.and.bubble.right",
                            identifier: "foundation-meeting-chat") {
                    ServerChatView(store: store, applicationId: applicationId)
                }
                Divider()
                meetingLink(title: tr("출석 확인"),
                            subtitle: tr("시작 30분 전부터 30분 후까지, 장소에서 200m 안에서 체크인해요."),
                            symbol: "location",
                            identifier: "foundation-meeting-attendance") {
                    ServerAttendanceView(store: store, applicationId: applicationId)
                }
                Divider()
                meetingLink(title: tr("호감과 애프터"),
                            subtitle: tr("만남 뒤 서로 호감을 보내고, 애프터를 신청할 수 있어요."),
                            symbol: "heart",
                            identifier: "foundation-meeting-interest") {
                    RelationshipInterestEntryView(
                        home: store, applicationId: applicationId)
                }
                Divider()
                meetingLink(title: tr("우리 그룹"),
                            subtitle: tr("네 명의 그룹 유지 투표와 다시 만나기를 정해요."),
                            symbol: "person.3",
                            identifier: "foundation-meeting-group") {
                    ServerGroupResolveView(store: store,
                                           applicationId: applicationId)
                }
            }
        }
    }

    private func meetingLink<Destination: View>(
        title: String, subtitle: String, symbol: String,
        identifier: String = "foundation-meeting-link",
        @ViewBuilder destination: () -> Destination
    ) -> some View {
        NavigationLink {
            destination()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .frame(width: 36, height: 36)
                    .background(.vibeFaint, in: Circle())
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.subheadline.weight(.semibold))
                    Text(subtitle).font(.footnote).foregroundStyle(.vibeSoft)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.vibeSoft)
                    .accessibilityHidden(true)
            }
            .padding(.vertical, 8)
            .contentShape(Rectangle())
            .foregroundStyle(.primary)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(identifier)
    }

    // MARK: Refund / settlement

    private func refundCard(_ payment: PaymentStatus) -> some View {
        formationCard {
            VStack(alignment: .leading, spacing: 8) {
                Text(tr("환불 · 정산")).font(.headline)
                Text(refundDetail(payment))
                    .font(.subheadline).foregroundStyle(.vibeSoft)
                if let until = payment.fullRefundUntil, payment.isConfirmed {
                    Label(tr("\(PlanFormat.deadline(until))까지 취소하면 전액 환불돼요"),
                          systemImage: "arrow.uturn.backward.circle")
                        .font(.footnote)
                }
                if let grace = payment.graceUntil, payment.isConfirmed {
                    Text(tr("확정 직후 취소 유예는 \(PlanFormat.deadline(grace))까지예요."))
                        .font(.footnote).foregroundStyle(.vibeSoft)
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

    // MARK: Settlement status (S3-A, consume-only)

    @ViewBuilder private var settlementCard: some View {
        if let settlement = flow.attendance(applicationId: applicationId)
            .value?.settlement {
            formationCard {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(tr("정산 상태")).font(.headline)
                        Spacer(minLength: 0)
                        PlanStatusPill(
                            text: settlementLabel(settlement),
                            emphasized: settlement.isHeldForReview)
                    }
                    Text(settlementDetail(settlement))
                        .font(.subheadline).foregroundStyle(.vibeSoft)
                    if let deadline = settlement.disputeDeadlineAt,
                       settlement.canFileDispute(now: Date()) {
                        Label(tr("이의 제기는 \(PlanFormat.deadline(deadline))까지 가능해요"),
                              systemImage: "clock")
                            .font(.footnote)
                    }
                    if settlement.canFileDispute(now: Date())
                        || flow.hasUnknownOutcome(
                            MeetingFlowStore.Slot.dispute(applicationId)) {
                        meetingLink(
                            title: tr("출석 판정에 이의 제기하기"),
                            subtitle: tr("판정이 잘못됐다면 운영팀 확인을 요청할 수 있어요."),
                            symbol: "hand.raised") {
                            ServerAttendanceView(store: store,
                                                 applicationId: applicationId)
                        }
                    }
                }
            }
        }
    }

    private func settlementLabel(_ settlement: SettlementProjection) -> String {
        switch settlement.status {
        case "closed": tr("정산 완료")
        case "held_external_review": tr("확인 중")
        case "open", "held": tr("진행 중")
        default: tr("확인 중")
        }
    }

    private func settlementDetail(_ settlement: SettlementProjection) -> String {
        if settlement.isClosed {
            return tr("정산이 마무리됐어요. 환불 완료 여부는 위 환불 상태에서 확인할 수 있어요.")
        }
        if settlement.isHeldForReview {
            if settlement.myObligationStatus == .held {
                return tr("출석 판정을 확인하고 있어요. 확인이 끝나기 전에는 환불·몰수가 확정되지 않고, 참석하신 분들의 환불은 먼저 진행돼요.")
            }
            return tr("상대 측 출석 판정을 확인하고 있어요. 확인이 끝나면 정산이 마무리돼요.")
        }
        return tr("정산 절차가 진행 중이에요.")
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
                    ServerAction(title: tr("같은 요청으로 다시 확인")) {
                        Task { await cancel() }
                    }
                    .disabled(flow.isBusy(slot))
                } else {
                    ServerAction(title: tr("미팅 취소하기")) {
                        asksCancel = true
                    }
                    .disabled(flow.isBusy(slot))
                    .accessibilityIdentifier("foundation-meeting-cancel")
                    Text(tr("한 명이 취소하면 미팅 전체가 취소돼요."))
                        .font(.footnote).foregroundStyle(.vibeSoft)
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
            if let teamId {
                await store.planFlow.refreshApplications(teamId: teamId)
            }
        } catch let failure as FormationFailure {
            notice = flow.hasUnknownOutcome(MeetingFlowStore.Slot.cancel(applicationId))
                ? nil : failure.userMessage
            if failure.requiresRefresh { await refresh() }
        } catch { notice = FormationFailure.generic.userMessage }
    }
}

struct ServerVenueCard: View {
    let flow: MeetingFlowStore
    let applicationId: UUID
    @Binding var notice: String?
    @State private var showMap = false
    @State private var pin: VenueCoordinate?
    @State private var venueLabel = ""
    @State private var asksVenueReject = false
    // MARK: Venue (S3-A, meeting_venue_set/decide)

    var body: some View {
        let section = flow.detail(applicationId: applicationId)
        return formationCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(tr("만남 장소")).font(.headline)
                    Spacer(minLength: 0)
                    if let detail = section.value {
                        PlanStatusPill(
                            text: detail.pendingVenue != nil
                                ? tr("변경 동의 중")
                                : detail.venue != nil ? tr("확정") : tr("미정"),
                            emphasized: detail.venue != nil)
                    }
                }
                if let detail = section.value {
                    if section.failure != nil {
                        failureRow {
                            Task {
                                await flow.refreshMeetingDetail(
                                    applicationId: applicationId)
                            }
                        }
                    }
                    venueBody(detail)
                } else if let failure = section.failure {
                    Text(failure.userMessage)
                        .font(.subheadline).foregroundStyle(.vibeSoft)
                    ServerAction(title: tr("다시 시도")) {
                        Task {
                            await flow.refreshMeetingDetail(
                                applicationId: applicationId)
                        }
                    }
                } else {
                    Text(tr("장소 상태를 불러오고 있어요."))
                        .font(.subheadline).foregroundStyle(.vibeSoft)
                }
            }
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
    }

    @ViewBuilder private func venueBody(_ detail: MeetingDetail) -> some View {
        if let venue = detail.venue {
            Label(venue.label, systemImage: "mappin.and.ellipse")
                .font(.subheadline.weight(.semibold))
        } else {
            Text(tr("아직 정해진 장소가 없어요. 누구든 먼저 정할 수 있어요."))
                .font(.subheadline).foregroundStyle(.vibeSoft)
        }
        if let pending = detail.pendingVenue {
            Divider()
            Text(tr("장소 변경 제안")).font(.subheadline.weight(.semibold))
            Label(pending.venue.label, systemImage: "mappin")
                .font(.subheadline)
            Text(pending.proposedByMe
                 ? tr("내가 제안한 변경이에요. 네 명 모두 동의해야 바뀌어요.")
                 : tr("네 명 모두 동의해야 장소가 바뀌어요."))
                .font(.footnote).foregroundStyle(.vibeSoft)
            Text(tr("동의 \(pending.consentCount)/\(pending.consentTotal)명"))
                .font(.footnote.weight(.semibold))
            if let mine = pending.myDecision {
                Text(mine == .consent
                     ? tr("동의했어요. 나머지 분들의 동의를 기다리고 있어요.")
                     : tr("내 결정이 기록됐어요."))
                    .font(.footnote).foregroundStyle(.vibeSoft)
            }
            if detail.canDecideVenue(now: Date()) {
                let slot = MeetingFlowStore.Slot.venueDecide(
                    pending.venue.venueId)
                if flow.hasUnknownOutcome(slot) {
                    OnboardingCaption(
                        text: tr("이전 결정의 결과를 확인하지 못했어요. 같은 결정으로 다시 확인해 주세요."),
                        isWarning: true)
                }
                HStack(spacing: VibePageMetrics.gap) {
                    ServerAction(title: pending.myDecision == .consent
                                   ? tr("동의했어요 ✓") : tr("동의하기"), kind: .main) {
                        Task { await decideVenue(.consent) }
                    }
                    .disabled(flow.isBusy(slot))
                    .accessibilityIdentifier("foundation-meeting-venue-consent")
                    ServerAction(title: tr("거절하기")) {
                        asksVenueReject = true
                    }
                    .disabled(flow.isBusy(slot))
                    .accessibilityIdentifier("foundation-meeting-venue-reject")
                }
            } else {
                Text(tr("미팅이 시작돼 장소 변경 동의를 받을 수 없어요."))
                    .font(.footnote).foregroundStyle(.vibeSoft)
            }
        } else if detail.canProposeVenue(now: Date()) {
            Divider()
            Text(detail.venue == nil
                 ? tr("장소 정하기") : tr("장소 변경 제안하기"))
                .font(.subheadline.weight(.semibold))
            if detail.venue != nil {
                Text(tr("변경은 네 명 모두 동의해야 확정돼요."))
                    .font(.footnote).foregroundStyle(.vibeSoft)
            }
            let slot = MeetingFlowStore.Slot.venueSet(applicationId)
            if !flow.hasUnknownOutcome(slot) {
                ServerInput(tr("장소 이름 (예: 홍대입구역 9번 출구 앞)"),
                            text: $venueLabel, axis: .vertical)
                    .accessibilityIdentifier("foundation-meeting-venue-input")
                    .serverField()
                    .onChange(of: venueLabel) { pin = nil }
                ServerAction(title: pin == nil ? tr("지도에서 장소 지정") : tr("장소 위치 다시 지정")) {
                    showMap = true
                }
                .accessibilityIdentifier("foundation-meeting-venue-map")
                .disabled(venueLabel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || flow.isBusy(slot))
                .sheet(isPresented: $showMap) {
                    VenuePicker(label: venueLabel, pin: $pin)
                }
            }
            if flow.hasUnknownOutcome(slot) {
                OnboardingCaption(
                    text: flow.pendingVenueProposal(applicationId: applicationId) == nil
                        ? tr("이전 제안의 결과를 확인하지 못했어요. 미팅을 새로고침해 장소를 확인해 주세요.")
                        : tr("이전 제안의 결과를 확인하지 못했어요. 같은 제안으로 다시 확인해 주세요."),
                    isWarning: true)
            }
            OnboardingPrimaryButton(
                title: flow.hasUnknownOutcome(slot)
                    ? tr("같은 제안으로 다시 확인")
                    : tr("선택한 장소 제안하기"),
                isWide: true, showsArrow: false,
                isBusy: flow.isBusy(slot)
            ) {
                Task { await proposeVenue() }
            }
            .disabled(flow.isBusy(slot) || (flow.hasUnknownOutcome(slot)
                      ? flow.pendingVenueProposal(applicationId: applicationId) == nil
                      : pin == nil))
            .accessibilityIdentifier("foundation-meeting-venue-propose")
            Text(tr("지도에서 지정한 장소가 체크인 기준점이에요. 참가자에게만 보여요."))
                .font(.footnote).foregroundStyle(.vibeSoft)
        } else if detail.status == .confirmed {
            Text(tr("미팅이 시작돼 장소를 바꿀 수 없어요."))
                .font(.footnote).foregroundStyle(.vibeSoft)
        }
    }

    private func proposeVenue() async {
        notice = nil
        guard let proposal = flow.pendingVenueProposal(applicationId: applicationId)
                ?? pin.map({ (label: venueLabel, coordinate: $0) }) else { return }
        do {
            let detail = try await flow.setVenue(
                applicationId: applicationId, label: proposal.label,
                coordinate: proposal.coordinate)
            venueLabel = ""
            pin = nil
            notice = detail.pendingVenue != nil
                ? tr("장소 변경을 제안했어요. 네 명 모두 동의하면 확정돼요.")
                : nil
            Haptic.success()
        } catch let failure as FormationFailure {
            notice = flow.hasUnknownOutcome(
                MeetingFlowStore.Slot.venueSet(applicationId))
                ? nil : failure.userMessage
            if failure.requiresRefresh { await flow.refreshMeetingDetail(applicationId: applicationId) }
        } catch { notice = FormationFailure.generic.userMessage }
    }

    private func decideVenue(_ decision: VenueDecision) async {
        guard let pending = flow.detail(applicationId: applicationId)
            .value?.pendingVenue else { return }
        notice = nil
        do {
            let detail = try await flow.decideVenue(
                applicationId: applicationId,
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
            if failure.requiresRefresh { await flow.refreshMeetingDetail(applicationId: applicationId) }
        } catch { notice = FormationFailure.generic.userMessage }
    }

}

private struct VenuePicker: View {
    let label: String
    @Binding var pin: VenueCoordinate?
    @State private var selection: VenueCoordinate?
    @State private var camera: MapCameraPosition = .region(MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 37.557527, longitude: 126.924191),
        latitudinalMeters: 1200, longitudinalMeters: 1200))
    @State private var searching = false
    @State private var message: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                Text(label).font(.headline)
                Button(tr("장소 이름으로 검색")) { Task { await search() } }
                    .disabled(searching)
                Text(message ?? tr("지도에서 실제 만날 지점을 눌러 주세요."))
                    .font(.footnote)
                MapReader { proxy in
                    Map(position: $camera, interactionModes: [.pan, .zoom]) {
                        if let selection {
                            Marker(label, coordinate: CLLocationCoordinate2D(
                                latitude: selection.latitude, longitude: selection.longitude))
                        }
                    }
                    .onTapGesture { point in
                        guard let location = proxy.convert(point, from: .local) else { return }
                        selection = VenueCoordinate(latitude: location.latitude, longitude: location.longitude)
                        message = nil
                    }
                    .accessibilityIdentifier("foundation-meeting-venue-pin")
                }
                Button(tr("이 위치로 지정")) {
                    pin = selection
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
                .disabled(selection == nil || searching)
                .accessibilityIdentifier("foundation-meeting-venue-select")
            }
            .padding()
            .navigationTitle(tr("만남 장소"))
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(tr("취소")) { dismiss() }
                }
            }
        }
    }

    private func search() async {
        searching = true
        defer { searching = false }
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = label
        do {
            let response = try await MKLocalSearch(request: request).start()
            camera = .region(response.boundingRegion)
            selection = nil
            message = tr("검색한 지역에서 정확한 만남 지점을 눌러 주세요.")
        } catch {
            message = tr("장소를 찾지 못했어요. 지도를 움직여 직접 지정하거나 다시 검색해 주세요.")
        }
    }
}

struct MeetingSafetyCard: View {
    let store: FormationHomeStore
    let applicationId: UUID
    let isReunion: Bool
    @State private var blocking: MeetingParticipant?
    @State private var notice: String?

    private var flow: RelationshipFlowStore { store.relationshipFlow }
    private var opponents: [MeetingParticipant] {
        (store.meetingFlow.detail(applicationId: applicationId).value?.participants ?? [])
            .filter { $0.slot != nil }
    }

    var body: some View {
        formationCard {
            VStack(alignment: .leading, spacing: 12) {
                NavigationLink {
                    MeetingReportView(store: store, applicationId: applicationId,
                                      context: .meeting, contextRefId: nil, isReunion: isReunion)
                } label: {
                    Label(tr("신고하기"), systemImage: "exclamationmark.bubble")
                    Spacer()
                    Image(systemName: "chevron.right")
                }
                .buttonStyle(.plain)
                ForEach(opponents) { opponent in
                    if let slot = opponent.slot {
                        let key = RelationshipFlowStore.Slot.blockCounterpart(applicationId, slot: slot)
                        let name = opponent.nickname ?? tr("상대 팀원") + " " + slot.uppercased()
                        ServerAction(title: flow.hasUnknownOutcome(key)
                                     ? tr("\(name) 차단 결과 다시 확인") : tr("\(name) 차단하기")) {
                            blocking = opponent
                        }
                        .disabled(flow.isBusy(key))
                    }
                }
                if opponents.isEmpty {
                    ServerAction(title: tr("차단할 상대 팀원 다시 불러오기")) {
                        Task { await store.meetingFlow.refreshMeetingDetail(applicationId: applicationId) }
                    }
                }
                if let notice { OnboardingCaption(text: notice, isWarning: true) }
            }
        }
        .confirmationDialog(tr("이 상대를 차단할까요?"), isPresented: Binding(
            get: { blocking != nil }, set: { if !$0 { blocking = nil } }),
            titleVisibility: .visible, presenting: blocking) { opponent in
                Button(tr("차단하기"), role: .destructive) {
                    Task { await block(opponent) }
                }
                Button(tr("돌아가기"), role: .cancel) {}
            } message: { opponent in
                Text(opponent.nickname ?? tr("상대 팀원"))
            }
    }

    private func block(_ opponent: MeetingParticipant) async {
        guard let slot = opponent.slot else { return }
        do {
            let result = try await flow.blockMeetingCounterpart(applicationId: applicationId, targetSlot: slot)
            notice = result.blocked ? tr("차단했어요.") : tr("현재 차단 상태가 아니에요.")
            await store.meetingFlow.refreshMeetingDetail(applicationId: applicationId)
        } catch {
            notice = FormationFailure(error).userMessage
        }
    }
}
