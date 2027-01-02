import SwiftUI

// Server-backed safety screens (R2-E-1c / E1-7): report sheet with
// the Q1 taxonomy, own block/report lists, and the restricted
// account safety surface (Q6). Entry points exist only where the
// server authorized the relation (active Team partner, own block
// list, safety_team_targets); there is no arbitrary-UUID, phone, or
// user-search block/report path. Report and block are independent:
// submitting a report never blocks, dissolves, sanctions, or
// notifies the target, and the raw statement is never persisted.

/// Unknown-outcome notice for stores without a FormationFlowStore
/// (restricted safety) and per-row safety actions.
struct SafetyUnknownNotice: View {
    let isBusy: Bool
    let hasUnknownOutcome: Bool
    let retryTitle: String
    let onRetry: () -> Void

    var body: some View {
        if hasUnknownOutcome {
            VStack(spacing: 6) {
                OnboardingCaption(
                    text: tr("이전 요청의 결과를 확인하지 못했어요. 같은 내용으로 다시 확인해 주세요."),
                    isWarning: true)
                ServerAction(title: retryTitle) { onRetry() }
                    .disabled(isBusy)
            }
        }
    }
}

// MARK: - 신고

struct FormationReportForm: View {
    let nickname: String?
    @Binding var reason: FormationReportReason?
    @Binding var statement: String
    let isBusy: Bool
    let hasUnknownOutcome: Bool
    let isLocked: Bool
    let notice: String?
    let onSubmit: () -> Void

    private var isSubmittable: Bool {
        FormationReportValidation.isSubmittable(
            reason: reason, statement: statement)
    }

    var body: some View {
        FormationScreen(tone: .wine) {
            if let notice { OnboardingCaption(text: notice, isWarning: true) }
            ServerHead(word: poster("신고"), height: 92)
            formationCard {
                VStack(alignment: .leading, spacing: 10) {
                    Text(nickname.map { tr("\($0) 님 신고하기") } ?? tr("신고하기"))
                        .font(.headline)
                    Text(tr("신고해도 상대에게 알려지지 않고, 차단과는 별개예요."))
                        .font(.subheadline).foregroundStyle(.vibeSoft)
                    ForEach(FormationReportReason.allCases, id: \.self) { candidate in
                        Button {
                            Haptic.select()
                            reason = candidate
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: reason == candidate
                                      ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(reason == candidate
                                                     ? AnyShapeStyle(.vibeInk)
                                                     : AnyShapeStyle(.vibeSoft))
                                    .accessibilityHidden(true)
                                Text(verbatim: candidate.label)
                                    .foregroundStyle(.primary)
                                Spacer(minLength: 0)
                            }
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(TapStyle())
                        .disabled(isLocked)
                        .accessibilityAddTraits(reason == candidate ? .isSelected : [])
                    }
                }
            }
            formationCard {
                VStack(alignment: .leading, spacing: 8) {
                    Text(reason == .other
                         ? tr("상세 내용 (필수)")
                         : tr("상세 내용 (선택)"))
                        .font(.headline)
                    TextEditor(text: $statement)
                        .frame(minHeight: 96)
                        .disabled(isLocked)
                        .serverField()
                        .accessibilityLabel(tr("상세 내용"))
                    Text(verbatim: "\(statement.trimmingCharacters(in: .whitespacesAndNewlines).count) / 2000")
                        .font(.footnote).foregroundStyle(.vibeSoft)
                        .monospacedDigit()
                    if reason == .other,
                       statement.trimmingCharacters(
                           in: .whitespacesAndNewlines).isEmpty {
                        Text(tr("기타를 고르면 상세 내용을 적어 주세요."))
                            .font(.footnote).foregroundStyle(.vibeSoft)
                    }
                    SafetyUnknownNotice(
                        isBusy: isBusy, hasUnknownOutcome: hasUnknownOutcome,
                        retryTitle: tr("같은 내용으로 다시 확인"),
                        onRetry: onSubmit)
                    ServerAction(title: tr("신고 제출"), kind: .main) { onSubmit() }
                        .disabled(isBusy || (!isSubmittable && !hasUnknownOutcome))
                }
            }
        }
        .announcesWarning(notice)
    }
}

/// Report sheet for the general flow (Team partner entry point).
struct ServerReportSheet: View {
    @Bindable var store: FormationHomeStore
    let targetUserRef: UUID
    let teamId: UUID?
    let nickname: String?
    @State private var reason: FormationReportReason?
    @State private var statement = ""
    @State private var notice: String?
    @State private var payloadKnown = false
    @Environment(\.dismiss) private var dismiss

    private var flow: FormationFlowStore { store.flow }
    private var slot: String {
        FormationFlowStore.Slot.report(targetUserRef, teamId: teamId)
    }

    var body: some View {
        NavigationStack {
            FormationReportForm(
                nickname: nickname, reason: $reason, statement: $statement,
                isBusy: flow.isBusy(slot),
                hasUnknownOutcome: flow.hasUnknownOutcome(slot),
                isLocked: flow.hasUnknownOutcome(slot) && payloadKnown,
                notice: notice,
                onSubmit: { Task { await submit() } })
                .navigationTitle(tr("신고"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(tr("취소")) { dismiss() }
                    }
                }
        }
    }

    private func submit() async {
        guard let reason else { return }
        notice = nil
        payloadKnown = true
        do {
            _ = try await flow.submitReport(
                targetUserRef: targetUserRef, reason: reason,
                teamId: teamId, statement: statement)
            Haptic.success()
            dismiss()
        } catch FormationFlowError.payloadMismatch {
            payloadKnown = false
            notice = tr("이전 요청과 같은 내용으로 입력해 주세요.")
        } catch let failure as FormationFailure {
            notice = flow.hasUnknownOutcome(slot) ? nil : failure.userMessage
        } catch { notice = FormationFailure.generic.userMessage }
    }
}

/// Report sheet for the restricted safety surface.
struct RestrictedReportSheet: View {
    @Bindable var store: RestrictedSafetyStore
    let targetUserRef: UUID
    let teamId: UUID?
    let nickname: String?
    @State private var reason: FormationReportReason?
    @State private var statement = ""
    @State private var notice: String?
    @State private var payloadKnown = false
    @Environment(\.dismiss) private var dismiss

    private var slot: String {
        FormationFlowStore.Slot.report(targetUserRef, teamId: teamId)
    }

    var body: some View {
        NavigationStack {
            FormationReportForm(
                nickname: nickname, reason: $reason, statement: $statement,
                isBusy: store.isBusy(slot),
                hasUnknownOutcome: store.hasUnknownOutcome(slot),
                isLocked: store.hasUnknownOutcome(slot) && payloadKnown,
                notice: notice,
                onSubmit: { Task { await submit() } })
                .navigationTitle(tr("신고"))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(tr("취소")) { dismiss() }
                    }
                }
        }
    }

    private func submit() async {
        guard let reason else { return }
        notice = nil
        payloadKnown = true
        do {
            _ = try await store.submitReport(
                targetUserRef: targetUserRef, reason: reason,
                teamId: teamId, statement: statement)
            Haptic.success()
            dismiss()
        } catch FormationFlowError.payloadMismatch {
            payloadKnown = false
            notice = tr("이전 요청과 같은 내용으로 입력해 주세요.")
        } catch let failure as FormationFailure {
            notice = store.hasUnknownOutcome(slot) ? nil : failure.userMessage
        } catch { notice = FormationFailure.generic.userMessage }
    }
}

/// Retry entry points for unconfirmed safety intents whose relation
/// row may already be gone (applied-but-unconfirmed block/leave).
/// Without this, the journal intent could never confirm and a later
/// fresh action would replay as a silent no-op under the same key.
struct PendingSafetyActionsCard: View {
    let actions: [PendingSafetyAction]
    let isBusy: (String) -> Bool
    let onRetry: (PendingSafetyAction) -> Void

    var body: some View {
        if !actions.isEmpty {
            formationCard {
                VStack(alignment: .leading, spacing: 8) {
                    Text(tr("확인 필요한 요청")).font(.headline)
                    Text(tr("이전 요청의 결과를 확인하지 못했어요. 같은 내용으로 다시 확인해 주세요."))
                        .font(.subheadline).foregroundStyle(.vibeSoft)
                    ForEach(actions) { action in
                        ServerAction(title: title(action)) {
                            onRetry(action)
                        }
                        .disabled(isBusy(action.slot))
                    }
                }
            }
        }
    }

    private func title(_ action: PendingSafetyAction) -> String {
        switch action.kind {
        case .block: tr("차단 같은 요청으로 다시 확인")
        case .unblock: tr("차단 해제 같은 요청으로 다시 확인")
        case .report: tr("신고 같은 내용으로 다시 확인")
        case .leave: tr("팀 나가기 같은 요청으로 다시 확인")
        }
    }
}

// MARK: - 차단·신고 목록 (공통 행)

struct SafetyListsContent: View {
    let lists: FormationSafetyLists?
    let failure: FormationFailure?
    let isLoading: Bool
    let unblockBusy: (UUID) -> Bool
    let unblockUnknown: (UUID) -> Bool
    let onUnblock: (FormationBlockedUser) -> Void
    let onRetry: () -> Void

    var body: some View {
        if let lists {
            formationCard {
                VStack(alignment: .leading, spacing: 10) {
                    Text(tr("차단한 사람")).font(.headline)
                    if lists.blocks.isEmpty {
                        Text(tr("차단한 사람이 없어요."))
                            .font(.subheadline).foregroundStyle(.vibeSoft)
                    }
                    ForEach(lists.blocks) { blocked in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(blocked.nickname ?? tr("이름 없음"))
                                        .font(.subheadline.weight(.semibold))
                                    Text(verbatim: blocked.blockedAt.formatted(
                                        date: .abbreviated, time: .shortened))
                                        .font(.footnote).foregroundStyle(.vibeSoft)
                                }
                                Spacer(minLength: 0)
                                if unblockBusy(blocked.targetUserRef) {
                                    ProgressView()
                                } else {
                                    ServerAction(title: tr("차단 풀기"), kind: .small) {
                                        onUnblock(blocked)
                                    }
                                    .disabled(unblockUnknown(blocked.targetUserRef))
                                }
                            }
                            SafetyUnknownNotice(
                                isBusy: unblockBusy(blocked.targetUserRef),
                                hasUnknownOutcome: unblockUnknown(blocked.targetUserRef),
                                retryTitle: tr("같은 요청으로 다시 확인")) {
                                onUnblock(blocked)
                            }
                        }
                    }
                    Text(tr("차단을 풀어도 끝난 팀·초대는 돌아오지 않아요."))
                        .font(.footnote).foregroundStyle(.vibeSoft)
                }
            }
            formationCard {
                VStack(alignment: .leading, spacing: 10) {
                    Text(tr("내 신고")).font(.headline)
                    if lists.reports.isEmpty {
                        Text(tr("신고한 내역이 없어요."))
                            .font(.subheadline).foregroundStyle(.vibeSoft)
                    }
                    ForEach(lists.reports) { report in
                        HStack(spacing: 12) {
                            Text(reportStateText(report.state))
                                .font(.subheadline.weight(.semibold))
                            Spacer(minLength: 0)
                            Text(verbatim: report.createdAt.formatted(
                                date: .abbreviated, time: .shortened))
                                .font(.footnote).foregroundStyle(.vibeSoft)
                        }
                        .frame(minHeight: 44)
                    }
                }
            }
        } else if failure != nil {
            ServerNotice {
                Label(tr("목록을 불러오지 못했어요"), systemImage: "wifi.exclamationmark")
            } description: {
                Text(tr("연결을 확인하고 다시 시도해 주세요."))
            } actions: {
                Button(tr("다시 시도")) { onRetry() }.buttonStyle(ServerPill())
            }
        } else {
            ProgressView().tint(.white).frame(maxWidth: .infinity).padding(.vertical, 40)
        }
        if let failure, lists != nil {
            OnboardingCaption(text: failure.userMessage, isWarning: true)
        }
        if isLoading, lists != nil {
            ProgressView().tint(.white).frame(maxWidth: .infinity)
        }
    }

    private func reportStateText(_ state: ReportState) -> String {
        switch state {
        case .submitted: tr("접수됐어요")
        case .underReview: tr("확인하고 있어요")
        case .resolved: tr("처리가 끝났어요")
        case .rejected: tr("처리가 끝났어요")
        case .unknown: tr("상태를 확인하고 있어요")
        }
    }
}

/// 나 탭 → 차단한 사람·내 신고 (general flow).
struct ServerSafetyListsView: View {
    @Bindable var store: FormationHomeStore
    @State private var notice: String?
    @State private var reporting: PendingSafetyAction?

    private var flow: FormationFlowStore { store.flow }

    var body: some View {
        FormationScreen(tone: .navy) {
            if let notice { OnboardingCaption(text: notice, isWarning: true) }
            ServerHead(word: poster("안전"))
            // General leave included: after an applied-but-
            // unconfirmed leave the team row is gone, so this card
            // is the only same-key confirmation entry (the
            // restricted surface already offered it).
            PendingSafetyActionsCard(
                actions: flow.pendingSafetyActions,
                isBusy: { flow.isBusy($0) },
                onRetry: { action in Task { await retry(action) } })
            SafetyListsContent(
                lists: flow.safetyLists, failure: flow.safetyFailure,
                isLoading: flow.isLoadingSafety,
                unblockBusy: { flow.isBusy(FormationFlowStore.Slot.unblock($0)) },
                unblockUnknown: {
                    flow.hasUnknownOutcome(FormationFlowStore.Slot.unblock($0))
                },
                onUnblock: { blocked in Task { await unblock(blocked) } },
                onRetry: { Task { await flow.refreshSafetyLists() } })
        }
        .navigationTitle(tr("안전"))
        .navigationBarTitleDisplayMode(.inline)
        .task { await flow.refreshSafetyLists() }
        .refreshable { await flow.refreshSafetyLists() }
        .sheet(item: $reporting) { action in
            ServerReportSheet(store: store, targetUserRef: action.targetUserRef,
                              teamId: action.teamId, nickname: nil)
        }
        .announcesWarning(notice)
    }

    private func retry(_ action: PendingSafetyAction) async {
        notice = nil
        do {
            switch action.kind {
            case .block:
                let block = try await flow.blockUser(
                    targetUserRef: action.targetUserRef, teamId: action.teamId)
                guard block.state == .blocked else {
                    notice = tr("현재 차단 상태가 아니에요.")
                    return
                }
            case .unblock:
                let block = try await flow.unblockUser(targetUserRef: action.targetUserRef)
                guard block.state == .unblocked else {
                    notice = tr("현재 차단 상태예요.")
                    return
                }
            case .report:
                reporting = action
                return
            case .leave:
                _ = try await flow.leaveTeam(
                    teamId: action.teamId ?? action.targetUserRef)
            }
            Haptic.success()
        } catch let failure as FormationFailure {
            notice = flow.hasUnknownOutcome(action.slot)
                ? nil : failure.userMessage
        } catch { notice = FormationFailure.generic.userMessage }
    }

    private func unblock(_ blocked: FormationBlockedUser) async {
        notice = nil
        do {
            let block = try await flow.unblockUser(targetUserRef: blocked.targetUserRef)
            guard block.state == .unblocked else {
                notice = tr("현재 차단 상태예요.")
                return
            }
            Haptic.success()
        } catch let failure as FormationFailure {
            let slot = FormationFlowStore.Slot.unblock(blocked.targetUserRef)
            notice = flow.hasUnknownOutcome(slot) ? nil : failure.userMessage
        } catch { notice = FormationFailure.generic.userMessage }
    }
}

// MARK: - 제한 계정 안전 화면 (Q6)

/// The only Formation surface a restricted/underage account gets:
/// minimal team targets with block/report/leave, own lists, and the
/// existing logout/withdrawal paths. No general Team, condition,
/// invitation, profile, or matching UI is reachable from here.
struct RestrictedSafetyView: View {
    @Bindable var store: RestrictedSafetyStore
    let accountState: String
    let onWithdraw: () -> Void
    let onSignOut: () -> Void
    @State private var notice: String?
    @State private var reporting: FormationSafetyTeamTarget?
    @State private var reportingPending: PendingSafetyAction?
    @State private var blocking: FormationSafetyTeamTarget?
    @State private var leaving: FormationSafetyTeamTarget?
    @State private var asksSignOut = false
    @State private var asksWithdraw = false

    var body: some View {
        FormationScreen(tone: .navy) {
            if let notice { OnboardingCaption(text: notice, isWarning: true) }
            ServerHead(word: poster("안전"))
            formationCard {
                VStack(alignment: .leading, spacing: 6) {
                    Text(tr("계정 이용이 제한됐어요")).font(.headline)
                    Text(accountState == "underage"
                         ? tr("팀원 차단·신고, 팀 나가기와 탈퇴 요청을 할 수 있어요.")
                         : tr("새 미팅은 만들 수 없어요. 기존 약속과 환불·정산은 계속 이용할 수 있어요."))
                        .font(.subheadline).foregroundStyle(.vibeSoft)
                }
            }
            if accountState == "restricted" { restrictionCard }
            targetsCard
            PendingSafetyActionsCard(
                actions: store.pendingSafetyActions,
                isBusy: { store.isBusy($0) },
                onRetry: { action in Task { await retry(action) } })
            SafetyListsContent(
                lists: store.lists, failure: store.failure,
                isLoading: store.isLoading,
                unblockBusy: { store.isBusy(FormationFlowStore.Slot.unblock($0)) },
                unblockUnknown: {
                    store.hasUnknownOutcome(FormationFlowStore.Slot.unblock($0))
                },
                onUnblock: { blocked in Task { await unblock(blocked) } },
                onRetry: { Task { await store.refresh() } })
            formationCard {
                VStack(alignment: .leading, spacing: 8) {
                    ServerAction(title: tr("탈퇴 요청")) {
                        asksWithdraw = true
                    }
                    ServerAction(title: tr("로그아웃")) {
                        asksSignOut = true
                    }
                }
            }
        }
        .navigationTitle(tr("안전"))
        .navigationBarTitleDisplayMode(.inline)
        .task { await refreshSafety() }
        .refreshable { await refreshSafety() }
        .sheet(item: $reporting) { target in
            RestrictedReportSheet(
                store: store, targetUserRef: target.partnerUserRef,
                teamId: target.teamId, nickname: target.partnerNickname)
        }
        .sheet(item: $reportingPending) { action in
            RestrictedReportSheet(
                store: store, targetUserRef: action.targetUserRef,
                teamId: action.teamId, nickname: nil)
        }
        .confirmationDialog(
            blocking?.partnerNickname.map { tr("\($0) 님을 차단할까요?") }
                ?? tr("팀원을 차단할까요?"),
            isPresented: Binding(get: { blocking != nil },
                                 set: { if !$0 { blocking = nil } }),
            titleVisibility: .visible) {
            Button(tr("차단하기"), role: .destructive) {
                if let target = blocking {
                    blocking = nil
                    Task { await block(target) }
                }
            }
            Button(tr("취소"), role: .cancel) { blocking = nil }
        } message: {
            Text(tr("차단하면 팀이 해체되고 서로 다시 만나지 않아요."))
        }
        .confirmationDialog(tr("팀에서 나갈까요?"),
                            isPresented: Binding(get: { leaving != nil },
                                                 set: { if !$0 { leaving = nil } }),
                            titleVisibility: .visible) {
            Button(tr("팀 나가기"), role: .destructive) {
                if let target = leaving {
                    leaving = nil
                    Task { await leave(target) }
                }
            }
            Button(tr("취소"), role: .cancel) { leaving = nil }
        } message: {
            Text(tr("나가면 팀이 해체돼요. 상대 동의는 필요하지 않아요."))
        }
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
        .announcesWarning(notice)
    }

    private func refreshSafety() async {
        async let safety: Void = store.refresh()
        if accountState == "restricted" { await store.refreshRestrictionNotice() }
        await safety
    }

    @ViewBuilder private var restrictionCard: some View {
        formationCard {
            VStack(alignment: .leading, spacing: 6) {
                Text(tr("계정 제한 안내")).font(.headline)
                switch store.restrictionNotice {
                case nil:
                    ProgressView()
                case .failure:
                    Text(tr("제한 안내를 불러오지 못했어요."))
                    ServerAction(title: tr("다시 시도")) {
                        Task { await store.refreshRestrictionNotice() }
                    }
                case .success(let notice):
                    if let active = notice.active {
                        Text(restrictionReason(active.reasonCode))
                        Text(tr("제한 시작"))
                        Text(active.restrictedAt, format: .dateTime.year().month().day().hour().minute())
                        if let end = active.expiresAt {
                            Text(tr("제한 종료"))
                            Text(end, format: .dateTime.year().month().day().hour().minute())
                        } else {
                            Text(tr("종료일이 정해지지 않았어요."))
                        }
                        Text(verbatim: notice.appealMethod)
                        Text(tr("이의제기 접수 기한"))
                        Text(active.appealDeadlineAt, format: .dateTime.year().month().day().hour().minute())
                        if let appeal = notice.appeals.first(where: { $0.restrictionId == active.restrictionId }) {
                            Text(appealStatus(appeal))
                        }
                    } else {
                        Text(tr("현재 적용 중인 제한 내역이 없어요."))
                    }
                }
            }
            .font(.subheadline)
        }
    }

    private func restrictionReason(_ code: String) -> String {
        switch code {
        case "harassment": tr("괴롭힘")
        case "impersonation": tr("사칭")
        case "safety_violation": tr("안전 규칙 위반")
        case "spam_abuse": tr("스팸")
        case "meeting_abuse": tr("미팅 악용")
        case "service_abuse": tr("서비스 악용")
        case "other": tr("기타")
        default: tr("제한 사유 확인 중")
        }
    }

    private func appealStatus(_ appeal: AccountRestrictionNotice.Appeal) -> String {
        if appeal.state == "received" { return tr("이의제기가 접수됐어요.") }
        switch appeal.decision {
        case "upheld": return tr("제한이 유지됐어요.")
        case "shortened": return tr("제한 기간이 단축됐어요.")
        case "lifted": return tr("제한이 해제됐어요.")
        default: return tr("이의제기 상태 확인 중")
        }
    }

    @ViewBuilder private var targetsCard: some View {
        formationCard {
            VStack(alignment: .leading, spacing: 10) {
                Text(tr("내 팀원")).font(.headline)
                if store.targets.isEmpty, store.hasLoadedOnce {
                    Text(tr("함께하는 팀원이 없어요."))
                        .font(.subheadline).foregroundStyle(.vibeSoft)
                }
                ForEach(store.targets) { target in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(target.partnerNickname ?? tr("이름 없음"))
                            .font(.subheadline.weight(.semibold))
                        HStack(spacing: VibePageMetrics.gap) {
                            ServerAction(title: tr("신고하기")) {
                                reporting = target
                            }
                            ServerAction(title: tr("차단하기")) {
                                blocking = target
                            }
                            .disabled(store.isBusy(
                                FormationFlowStore.Slot.block(target.partnerUserRef))
                                || store.hasUnknownOutcome(
                                    FormationFlowStore.Slot.block(target.partnerUserRef)))
                            ServerAction(title: tr("팀 나가기")) {
                                leaving = target
                            }
                            .disabled(store.isBusy(
                                FormationFlowStore.Slot.leaveTeam(target.teamId))
                                || store.hasUnknownOutcome(
                                    FormationFlowStore.Slot.leaveTeam(target.teamId)))
                        }
                        SafetyUnknownNotice(
                            isBusy: store.isBusy(
                                FormationFlowStore.Slot.block(target.partnerUserRef)),
                            hasUnknownOutcome: store.hasUnknownOutcome(
                                FormationFlowStore.Slot.block(target.partnerUserRef)),
                            retryTitle: tr("차단 같은 요청으로 다시 확인")) {
                            Task { await block(target) }
                        }
                        SafetyUnknownNotice(
                            isBusy: store.isBusy(
                                FormationFlowStore.Slot.leaveTeam(target.teamId)),
                            hasUnknownOutcome: store.hasUnknownOutcome(
                                FormationFlowStore.Slot.leaveTeam(target.teamId)),
                            retryTitle: tr("팀 나가기 같은 요청으로 다시 확인")) {
                            Task { await leave(target) }
                        }
                    }
                }
            }
        }
    }

    private func retry(_ action: PendingSafetyAction) async {
        notice = nil
        do {
            switch action.kind {
            case .block:
                let block = try await store.blockUser(targetUserRef: action.targetUserRef)
                guard block.state == .blocked else {
                    notice = tr("현재 차단 상태가 아니에요.")
                    return
                }
            case .unblock:
                let block = try await store.unblockUser(targetUserRef: action.targetUserRef)
                guard block.state == .unblocked else {
                    notice = tr("현재 차단 상태예요.")
                    return
                }
            case .report:
                reportingPending = action
                return
            case .leave:
                if let teamId = action.teamId {
                    _ = try await store.leaveTeam(teamId: teamId)
                }
            }
            Haptic.success()
        } catch let failure as FormationFailure {
            notice = store.hasUnknownOutcome(action.slot)
                ? nil : failure.userMessage
            if failure.requiresRefresh { await store.refresh() }
        } catch { notice = FormationFailure.generic.userMessage }
    }

    private func block(_ target: FormationSafetyTeamTarget) async {
        notice = nil
        do {
            let block = try await store.blockUser(targetUserRef: target.partnerUserRef)
            guard block.state == .blocked else {
                notice = tr("현재 차단 상태가 아니에요.")
                return
            }
            Haptic.success()
        } catch let failure as FormationFailure {
            let slot = FormationFlowStore.Slot.block(target.partnerUserRef)
            notice = store.hasUnknownOutcome(slot) ? nil : failure.userMessage
            if failure.requiresRefresh { await store.refresh() }
        } catch { notice = FormationFailure.generic.userMessage }
    }

    private func unblock(_ blocked: FormationBlockedUser) async {
        notice = nil
        do {
            let block = try await store.unblockUser(targetUserRef: blocked.targetUserRef)
            guard block.state == .unblocked else {
                notice = tr("현재 차단 상태예요.")
                return
            }
            Haptic.success()
        } catch let failure as FormationFailure {
            let slot = FormationFlowStore.Slot.unblock(blocked.targetUserRef)
            notice = store.hasUnknownOutcome(slot) ? nil : failure.userMessage
        } catch { notice = FormationFailure.generic.userMessage }
    }

    private func leave(_ target: FormationSafetyTeamTarget) async {
        notice = nil
        do {
            _ = try await store.leaveTeam(teamId: target.teamId)
            Haptic.success()
        } catch let failure as FormationFailure {
            let slot = FormationFlowStore.Slot.leaveTeam(target.teamId)
            notice = store.hasUnknownOutcome(slot) ? nil : failure.userMessage
            if failure.requiresRefresh { await store.refresh() }
        } catch { notice = FormationFailure.generic.userMessage }
    }
}
