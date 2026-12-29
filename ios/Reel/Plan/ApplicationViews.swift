import SwiftUI

// S1-E Application / Consent / Reservation screens.
//
// Privacy projection rules rendered here (PP-OD-07-S1): my team's
// individual consent rows are visible inside my team; the opponent
// team is only an aggregate progress state. Decline/withdraw shows
// the other side a result only, so there is no reason field.
// A tentative reservation is never presented as a confirmed
// Meeting; payment itself is Sprint 2, this surface only shows the
// payment-pending state and its server-issued deadline.

struct ServerApplicationListView: View {
    @Bindable var store: FormationHomeStore
    let teamId: UUID
    @State private var direction: ApplicationDirection = .received
    @Environment(\.scenePhase) private var scenePhase

    private var flow: PlanFlowStore { store.planFlow }
    private var section: PlanFlowStore.Section<[ApplicationSummary]> {
        flow.applicationList(teamId: teamId)
    }
    private var visible: [ApplicationSummary] {
        (section.value ?? []).filter { $0.direction == direction }
    }

    var body: some View {
        FormationScreen {
            Picker(tr("신청 구분"), selection: $direction) {
                Text(tr("받은 신청")).tag(ApplicationDirection.received)
                Text(tr("보낸 신청")).tag(ApplicationDirection.sent)
            }
            .pickerStyle(.segmented)
            content
        }
        .navigationTitle(tr("미팅 신청"))
        .task { await flow.refreshApplications(teamId: teamId) }
        .refreshable { await flow.refreshApplications(teamId: teamId) }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task { await flow.refreshApplications(teamId: teamId) }
            }
        }
    }

    @ViewBuilder private var content: some View {
        if section.value != nil {
            if section.failure != nil {
                failureRow { Task { await flow.refreshApplications(teamId: teamId) } }
            }
            if visible.isEmpty {
                ContentUnavailableView {
                    Label(direction == .received ? tr("받은 신청이 없어요")
                          : tr("보낸 신청이 없어요"),
                          systemImage: "tray")
                } description: {
                    Text(direction == .received
                         ? tr("상대 팀이 신청하면 여기에 보여요.")
                         : tr("상대 팀을 둘러보고 신청해 보세요."))
                }
            }
            ForEach(visible) { application in
                NavigationLink {
                    ServerApplicationDetailView(store: store, teamId: teamId,
                                                applicationId: application.id)
                } label: {
                    ApplicationRow(application: application)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("foundation-application-row")
            }
        } else if section.failure != nil {
            ContentUnavailableView {
                Label(tr("신청을 불러오지 못했어요"), systemImage: "wifi.exclamationmark")
            } description: {
                Text(tr("연결을 확인하고 다시 시도해 주세요."))
            } actions: {
                Button(tr("다시 시도")) {
                    Task { await flow.refreshApplications(teamId: teamId) }
                }
                .buttonStyle(.bordered)
            }
        } else {
            ProgressView().frame(maxWidth: .infinity).padding(.vertical, 40)
            OnboardingCaption(text: tr("신청을 불러오고 있어요"))
        }
    }
}

private struct ApplicationRow: View {
    let application: ApplicationSummary
    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                // Ended projections (.022 P2-2) are result-only:
                // no opponent name and no terms to show.
                if !application.opponentTeamName.isEmpty {
                    Text(application.opponentTeamName).font(.headline).lineLimit(1)
                }
                if let snapshot = application.snapshot {
                    Text(verbatim: snapshot.activityTitles.joined(separator: " · ")
                         + " · " + PlanFormat.range(snapshot.startsAt,
                                                    snapshot.endsAt))
                        .font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                    Text(snapshot.regionLabel)
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            PlanStatusPill(text: application.status.label,
                           emphasized: application.status == .paymentPending
                               || application.myConsentState == .pending
                                   && application.status.isActive)
        }
        .padding(16)
        .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .foregroundStyle(.primary)
        .background(Color.primary.opacity(0.05),
                    in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}

// MARK: - 신청 상세 · 동의 · 임시 예약

struct ServerApplicationDetailView: View {
    @Bindable var store: FormationHomeStore
    /// Owning team when known; nil when resolved from the
    /// inbox after team dissolution. Only team-list refreshes
    /// are skipped then.
    let teamId: UUID?
    let applicationId: UUID
    @State private var notice: String?
    @State private var asksDecline = false
    @State private var asksWithdraw = false
    @Environment(\.scenePhase) private var scenePhase

    private var flow: PlanFlowStore { store.planFlow }
    private var detail: ApplicationDetail? { flow.applicationDetails[applicationId] }

    var body: some View {
        FormationScreen {
            if let notice { OnboardingCaption(text: notice, isWarning: true) }
            if let detail {
                if flow.applicationDetailFailures[applicationId] != nil {
                    failureRow { Task { await flow.refreshApplication(id: applicationId) } }
                }
                statusCard(detail)
                if !detail.opponentMembers.isEmpty {
                    opponentCard(detail)
                }
                if let snapshot = detail.summary.snapshot {
                    termsCard(snapshot)
                }
                if !detail.myTeamConsents.isEmpty {
                    consentCard(detail)
                }
                if detail.reservation != nil || detail.summary.status == .paymentPending {
                    reservationCard(detail)
                }
                if detail.summary.status.opensMeetingDetail {
                    meetingCard(detail)
                }
                if detail.summary.status.isActive {
                    actionCard(detail)
                }
            } else if let failure =
                        flow.applicationDetailFailures[applicationId] {
                ContentUnavailableView {
                    Label(failure.isDefinitiveDenial
                          ? tr("더 이상 이용할 수 없어요")
                          : tr("신청을 불러오지 못했어요"),
                          systemImage: "wifi.exclamationmark")
                } description: {
                    Text(failure.isDefinitiveDenial
                         ? failure.userMessage
                         : tr("연결을 확인하고 다시 시도해 주세요."))
                } actions: {
                    Button(tr("다시 시도")) {
                        Task { await flow.refreshApplication(id: applicationId) }
                    }
                    .buttonStyle(.bordered)
                }
            } else {
                ProgressView().frame(maxWidth: .infinity).padding(.vertical, 40)
                OnboardingCaption(text: tr("신청 상태를 불러오고 있어요"))
            }
        }
        .navigationTitle(tr("신청 상태"))
        .task { await refresh() }
        .refreshable { await refresh() }
        .onChange(of: scenePhase) { _, phase in
            // Relaunch / foreground recovery: the server projection
            // is re-read; nothing is restored from a local cache.
            if phase == .active {
                Task { await refresh() }
            }
        }
        .confirmationDialog(tr("이 신청을 거절할까요?"), isPresented: $asksDecline,
                            titleVisibility: .visible) {
            Button(tr("거절하기"), role: .destructive) {
                if let detail { Task { await decline(detail) } }
            }
            Button(tr("취소"), role: .cancel) {}
        } message: {
            Text(tr("상대 팀에게는 결과만 알려지고, 누가 거절했는지는 공개되지 않아요."))
        }
        .confirmationDialog(tr("신청을 철회할까요?"), isPresented: $asksWithdraw,
                            titleVisibility: .visible) {
            Button(tr("철회하기"), role: .destructive) {
                if let detail { Task { await withdraw(detail) } }
            }
            Button(tr("취소"), role: .cancel) {}
        } message: {
            Text(tr("상대 팀에게는 결과만 알려지고, 이유는 공개되지 않아요."))
        }
        .announcesWarning(notice)
    }

    private func refresh() async {
        await flow.refreshApplication(id: applicationId)
        if let teamId {
            await flow.refreshApplications(teamId: teamId)
        }
        await flow.revalidatePhotos(applicationId: applicationId)
    }

    private func statusCard(_ detail: ApplicationDetail) -> some View {
        formationCard {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    if !detail.summary.opponentTeamName.isEmpty {
                        Text(detail.summary.opponentTeamName).font(.headline)
                    }
                    Spacer(minLength: 0)
                    PlanStatusPill(text: detail.summary.status.label,
                                   emphasized: detail.summary.status == .paymentPending
                                       || detail.summary.status == .confirmed)
                }
                Text(statusDetail(detail))
                    .font(.subheadline).foregroundStyle(.secondary)
                if let deadline = detail.summary.consentDeadline,
                   detail.summary.status.isActive,
                   detail.summary.status != .paymentPending {
                    Label(tr("\(PlanFormat.deadline(deadline))까지 전원 동의가 필요해요"),
                          systemImage: "clock")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func statusDetail(_ detail: ApplicationDetail) -> String {
        switch detail.summary.status {
        case .applied, .consenting:
            tr("양 팀 네 명 모두 명시적으로 동의해야 다음 단계로 가요.")
        case .consentComplete:
            tr("전원 동의했어요. 겹치는 일정이 없는지 확인하고 있어요.")
        case .paymentPending:
            tr("임시 예약이 잡혔어요. 아직 미팅이 확정된 건 아니에요.")
        case .confirmed:
            tr("미팅이 확정됐어요.")
        case .cancelled:
            tr("미팅이 취소됐어요. 환불 상태는 미팅 화면에서 확인할 수 있어요.")
        case .completed:
            tr("미팅이 끝났어요. 환불 상태는 미팅 화면에서 확인할 수 있어요.")
        case .reconsentRequired:
            tr("약속 조건이 바뀌었어요. 약속이 다시 공개된 뒤 새 조건에 동의할 수 있어요.")
        case .declined, .withdrawn, .expired, .invalidated, .paymentFailed, .ended:
            tr("이 신청은 마무리됐어요. 다른 팀을 둘러볼 수 있어요.")
        case .unknown:
            tr("상태를 확인하고 있어요.")
        }
    }

    private func opponentCard(_ detail: ApplicationDetail) -> some View {
        formationCard {
            VStack(alignment: .leading, spacing: 10) {
                Text(tr("상대 팀")).font(.headline)
                ForEach(detail.opponentMembers) { member in
                    HStack(spacing: 12) {
                        MemberFace(member: member, size: 48,
                                   photo: member.photos.first.flatMap {
                                       flow.cachedPhoto(photoId: $0.id,
                                                        applicationId: detail.id)
                                           .flatMap(UIImage.init(data:))
                                   })
                        VStack(alignment: .leading, spacing: 2) {
                            Text(member.nickname).font(.subheadline.weight(.semibold))
                            Text([member.age.map { tr("\($0)세") },
                                  member.genderLabel].compactMap { $0 }
                                .joined(separator: " · "))
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                    .task {
                        if let photoId = member.photos.first?.id {
                            await flow.loadPhoto(photoId: photoId,
                                                 applicationId: detail.id)
                        }
                    }
                }
            }
        }
    }

    private func termsCard(_ snapshot: TermsSnapshot) -> some View {
        return formationCard {
            VStack(alignment: .leading, spacing: 8) {
                Text(tr("동의할 조건")).font(.headline)
                Label(snapshot.activityTitles.joined(separator: " · "),
                      systemImage: "sparkles").font(.subheadline)
                Label(PlanFormat.range(snapshot.startsAt, snapshot.endsAt),
                      systemImage: "calendar").font(.subheadline)
                Label(snapshot.regionLabel, systemImage: "mappin.and.ellipse")
                    .font(.subheadline)
                Label(tr("방지금 1인 \(snapshot.depositAmountKRW)원 · 전원 결제하면 확정"),
                      systemImage: "won.circle").font(.subheadline)
                Text(tr("정확한 장소는 확정된 뒤 정해요. 조건이 바뀌면 다시 동의가 필요해요."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private func consentCard(_ detail: ApplicationDetail) -> some View {
        formationCard {
            VStack(alignment: .leading, spacing: 10) {
                Text(tr("동의 현황")).font(.headline)
                ForEach(detail.myTeamConsents) { member in
                    HStack(spacing: 10) {
                        Image(systemName: member.state == .consented
                              ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(member.state == .consented
                                             ? AnyShapeStyle(ReelBrand.accent)
                                             : AnyShapeStyle(.secondary))
                            .accessibilityHidden(true)
                        Text(member.isMe ? tr("\(member.nickname) (나)") : member.nickname)
                            .font(.subheadline)
                        Spacer(minLength: 0)
                        Text(member.state == .consented ? tr("동의했어요")
                             : member.state == .declined ? tr("동의하지 않았어요")
                             : tr("동의 전"))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                }
                HStack(spacing: 10) {
                    Image(systemName: detail.opponentProgress == .complete
                          ? "checkmark.circle.fill" : "person.2")
                        .foregroundStyle(detail.opponentProgress == .complete
                                         ? AnyShapeStyle(ReelBrand.accent)
                                         : AnyShapeStyle(.secondary))
                        .accessibilityHidden(true)
                    Text(tr("상대 팀")).font(.subheadline)
                    Spacer(minLength: 0)
                    Text(opponentLabel(detail.opponentProgress))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
                Text(tr("상대 팀원 개인의 동의 여부는 공개되지 않아요."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private func opponentLabel(_ progress: OpponentConsentProgress) -> String {
        switch progress {
        case .inProgress: tr("동의 진행 중")
        case .complete: tr("동의 완료")
        case .ended: tr("마무리됨")
        case .unknown: tr("확인 중")
        }
    }

    private func reservationCard(_ detail: ApplicationDetail) -> some View {
        formationCard {
            VStack(alignment: .leading, spacing: 8) {
                Text(tr("임시 예약")).font(.headline)
                switch detail.reservation?.state {
                case .tentative:
                    Text(tr("이 시간은 임시로 잡혀 있어요. 네 명 모두 방지금을 결제하면 미팅이 확정돼요."))
                        .font(.subheadline).foregroundStyle(.secondary)
                case .confirmed where detail.summary.status == .confirmed:
                    Text(tr("예약이 확정됐어요.")).font(.subheadline)
                        .foregroundStyle(.secondary)
                case .released:
                    Text(tr("임시 예약이 해제됐어요.")).font(.subheadline)
                        .foregroundStyle(.secondary)
                default:
                    Text(tr("예약 상태를 확인하고 있어요.")).font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                if let deadline = detail.summary.paymentDeadline,
                   detail.summary.status == .paymentPending {
                    Label(tr("\(PlanFormat.deadline(deadline))까지 결제 대기 중이에요"),
                          systemImage: "clock")
                        .font(.footnote.weight(.semibold))
                    Text(tr("기한이 지나면 임시 예약이 해제되고 신청이 마무리돼요."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func meetingCard(_ detail: ApplicationDetail) -> some View {
        NavigationLink {
            ServerMeetingView(store: store, teamId: teamId,
                              applicationId: detail.id)
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(detail.summary.status == .confirmed
                         ? tr("확정된 미팅")
                         : detail.summary.status == .completed
                             ? tr("완료된 미팅") : tr("결제 · 미팅"))
                        .font(.headline)
                    Text(detail.summary.status == .paymentPending
                         ? tr("방지금 결제와 참가자 진행 상황을 확인해요.")
                         : tr("질문, 채팅, 출석과 환불 상태를 확인해요."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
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
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("foundation-application-meeting")
    }

    @ViewBuilder private func actionCard(_ detail: ApplicationDetail) -> some View {
        formationCard {
            VStack(alignment: .leading, spacing: 8) {
                if detail.summary.myConsentState == .pending,
                   detail.summary.status != .paymentPending {
                    if flow.hasUnknownOutcome(PlanFlowStore.Slot.consent(detail)) {
                        OnboardingCaption(
                            text: tr("이전 요청의 결과를 확인하지 못했어요. 같은 내용으로 다시 확인해 주세요."),
                            isWarning: true)
                    }
                    OnboardingPrimaryButton(
                        title: detail.summary.status == .reconsentRequired
                            ? tr("새 조건에 동의하기") : tr("이 조건에 동의하기"),
                        isWide: true, showsArrow: false,
                        isBusy: flow.isBusy(PlanFlowStore.Slot.consent(detail))
                    ) {
                        Task { await consent(detail) }
                    }
                    .disabled(flow.isBusy(PlanFlowStore.Slot.consent(detail)))
                    .accessibilityIdentifier("foundation-application-consent")
                }
                if detail.summary.status == .paymentPending {
                    Text(tr("결제와 취소는 미팅 화면에서 진행해요. 기한이 지나면 임시 예약이 해제돼요."))
                        .font(.footnote).foregroundStyle(.secondary)
                } else {
                    HStack(spacing: 4) {
                        if detail.summary.direction == .received {
                            WaitAction(symbol: "", title: flow.hasUnknownOutcome(
                                PlanFlowStore.Slot.decline(detail.id))
                                ? tr("같은 요청으로 다시 확인") : tr("거절하기")) {
                                if flow.hasUnknownOutcome(
                                    PlanFlowStore.Slot.decline(detail.id)) {
                                    Task { await decline(detail) }
                                } else {
                                    asksDecline = true
                                }
                            }
                            .disabled(flow.isBusy(PlanFlowStore.Slot.decline(detail.id)))
                            .accessibilityIdentifier("foundation-application-decline")
                        } else {
                            WaitAction(symbol: "", title: flow.hasUnknownOutcome(
                                PlanFlowStore.Slot.withdraw(detail.id))
                                ? tr("같은 요청으로 다시 확인") : tr("신청 철회하기")) {
                                if flow.hasUnknownOutcome(
                                    PlanFlowStore.Slot.withdraw(detail.id)) {
                                    Task { await withdraw(detail) }
                                } else {
                                    asksWithdraw = true
                                }
                            }
                            .disabled(flow.isBusy(PlanFlowStore.Slot.withdraw(detail.id)))
                            .accessibilityIdentifier("foundation-application-withdraw")
                        }
                    }
                    if flow.hasUnknownOutcome(PlanFlowStore.Slot.decline(detail.id))
                        || flow.hasUnknownOutcome(PlanFlowStore.Slot.withdraw(detail.id)) {
                        OnboardingCaption(
                            text: tr("이전 요청의 결과를 확인하지 못했어요. 같은 요청으로 다시 확인해 주세요."),
                            isWarning: true)
                    }
                }
            }
        }
    }

    private func consent(_ detail: ApplicationDetail) async {
        notice = nil
        do {
            _ = try await flow.consent(detail)
            Haptic.success()
            if let teamId {
                await flow.refreshApplications(teamId: teamId)
            }
        } catch FormationFlowError.payloadMismatch {
            notice = tr("조건이 바뀌었어요. 새로고침해서 새 조건을 확인해 주세요.")
            await flow.refreshApplication(id: applicationId)
        } catch let failure as FormationFailure {
            notice = flow.hasUnknownOutcome(PlanFlowStore.Slot.consent(detail))
                ? nil : failure.userMessage
            if failure.requiresRefresh {
                await flow.refreshApplication(id: applicationId)
            }
        } catch { notice = FormationFailure.generic.userMessage }
    }

    private func decline(_ detail: ApplicationDetail) async {
        notice = nil
        do {
            _ = try await flow.decline(detail)
            if let teamId {
                await flow.refreshApplications(teamId: teamId)
            }
        } catch let failure as FormationFailure {
            notice = flow.hasUnknownOutcome(PlanFlowStore.Slot.decline(detail.id))
                ? nil : failure.userMessage
            if failure.requiresRefresh {
                await flow.refreshApplication(id: applicationId)
            }
        } catch { notice = FormationFailure.generic.userMessage }
    }

    private func withdraw(_ detail: ApplicationDetail) async {
        notice = nil
        do {
            _ = try await flow.withdraw(detail)
            if let teamId {
                await flow.refreshApplications(teamId: teamId)
            }
        } catch let failure as FormationFailure {
            notice = flow.hasUnknownOutcome(PlanFlowStore.Slot.withdraw(detail.id))
                ? nil : failure.userMessage
            if failure.requiresRefresh {
                await flow.refreshApplication(id: applicationId)
            }
        } catch { notice = FormationFailure.generic.userMessage }
    }
}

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
        Group {
            if resolved {
                ServerApplicationDetailView(store: store, teamId: teamId,
                                            applicationId: applicationId)
            } else if let failure {
                ContentUnavailableView {
                    Label(failure.isDefinitiveDenial
                          ? tr("더 이상 이용할 수 없어요")
                          : tr("신청을 불러오지 못했어요"),
                          systemImage: "bell.slash")
                } description: {
                    Text(failure.isDefinitiveDenial
                         ? failure.userMessage
                         : tr("연결을 확인하고 다시 시도해 주세요."))
                } actions: {
                    Button(tr("다시 시도")) { Task { await resolve() } }
                        .buttonStyle(.bordered)
                }
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task { await resolve() }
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
