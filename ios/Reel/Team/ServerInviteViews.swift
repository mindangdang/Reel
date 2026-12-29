import SwiftUI

/// Navigation identity for a fragment invite token. The token lives
/// only in memory for the respond screen; it is never persisted.
struct InviteTokenRoute: Identifiable, Hashable {
    let token: String
    var id: String { token }
}

// Server-backed invitation screens (R2-E-1b / E1-5). Visual structure
// follows the existing ios/ SwiftUI canon (ServerHomeView cards,
// FacePair/TeamFace, OnboardingCaption, WaitAction); data is only the
// FormationAPI server projection. Condition/safety screens are E1c.
//
// Unknown-outcome discipline (PR #102): while a slot is unconfirmed
// the payload inputs stay locked, the failure is never presented as
// a confirmed failure, and the only action offered is the explicit
// same-key/same-payload retry after refreshing server state.

struct FormationUnknownNotice: View {
    let flow: FormationFlowStore
    let slot: String
    let retryTitle: String
    let onRetry: () -> Void

    var body: some View {
        if flow.hasUnknownOutcome(slot) {
            VStack(spacing: 6) {
                OnboardingCaption(
                    text: tr("이전 요청의 결과를 확인하지 못했어요. 같은 내용으로 다시 확인해 주세요."),
                    isWarning: true)
                WaitAction(symbol: "", title: retryTitle) { onRetry() }
                    .disabled(flow.isBusy(slot))
            }
        }
    }
}

func formationCard<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
    content()
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color.primary.opacity(0.05),
                    in: RoundedRectangle(cornerRadius: 24, style: .continuous))
}

struct FormationScreen<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        ScrollView {
            VStack(spacing: 14) { content }
                .frame(maxWidth: 520)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity)
        }
        .background(ReelBrand.background.ignoresSafeArea())
    }
}

func formationExpiryText(_ date: Date) -> String {
    tr("\(date.formatted(date: .abbreviated, time: .shortened))까지")
}

// MARK: - 초대 만들기 (링크 / 전화 / 받은 링크)

struct ServerInviteCreateView: View {
    @Bindable var store: FormationHomeStore
    @State private var createdLink: FormationCreatedLink?
    @State private var phones: [String] = [""]
    @State private var pastedLink = ""
    @State private var notice: String?
    @State private var respondToken: InviteTokenRoute?
    /// True once a send was attempted in this session, so the locked
    /// fields hold the exact unconfirmed payload. After a relaunch
    /// the payload is not persisted (digest only): fields stay
    /// editable for re-entering the identical numbers, and the
    /// journal refuses any different set without dispatching.
    @State private var phonesPayloadKnown = false
    @Environment(\.dismiss) private var dismiss

    private var flow: FormationFlowStore { store.flow }
    private var linkSlot: String { FormationFlowStore.Slot.createLink }
    private var phonesSlot: String { FormationFlowStore.Slot.sendPhones }
    private var phonesLocked: Bool { flow.hasUnknownOutcome(phonesSlot) && phonesPayloadKnown }

    var body: some View {
        FormationScreen {
            if let notice { OnboardingCaption(text: notice, isWarning: true) }
            if let warning = createdLink?.limitWarning {
                OnboardingCaption(
                    text: tr("팀이 \(warning.activeTeamCount)개예요. 팀은 \(warning.limit)개까지 만들 수 있어요."))
            }

            formationCard {
                VStack(alignment: .leading, spacing: 10) {
                    Text(tr("초대 링크")).font(.headline)
                    Text(tr("링크를 받은 친구가 수락하면 팀원을 고를 수 있어요. 링크는 7일 동안 유효해요."))
                        .font(.subheadline).foregroundStyle(.secondary)
                    if let link = createdLink {
                        if link.linkAvailable, let url = link.linkUrl {
                            ShareLink(item: url) {
                                Label(tr("링크 공유하기"), systemImage: "square.and.arrow.up")
                                    .font(.subheadline.weight(.semibold))
                            }
                            Text(verbatim: formationExpiryText(link.invitation.expiresAt))
                                .font(.footnote).foregroundStyle(.secondary)
                        } else if link.reissueRequired {
                            // Lost-response replay: the token is never
                            // re-exposed; explicit reissue is the path.
                            OnboardingCaption(
                                text: tr("링크를 다시 발급해야 해요. 보낸 초대에서 다시 발급해 주세요."),
                                isWarning: true)
                        }
                    }
                    FormationUnknownNotice(flow: flow, slot: linkSlot,
                                           retryTitle: tr("같은 요청으로 다시 확인")) {
                        Task { await createLink() }
                    }
                    if createdLink == nil {
                        WaitAction(symbol: "", title: tr("초대 링크 만들기")) {
                            Task { await createLink() }
                        }
                        .disabled(flow.isBusy(linkSlot))
                        .accessibilityIdentifier("foundation-invite-create-link")
                    }
                }
            }

            formationCard {
                VStack(alignment: .leading, spacing: 10) {
                    Text(tr("전화번호로 초대")).font(.headline)
                    Text(tr("최대 5명까지 초대할 수 있어요."))
                        .font(.subheadline).foregroundStyle(.secondary)
                    ForEach(phones.indices, id: \.self) { index in
                        TextField(tr("전화번호"), text: $phones[index])
                            .accessibilityIdentifier("foundation-invite-phone-input-\(index)")
                            .keyboardType(.phonePad)
                            .textContentType(.telephoneNumber)
                            .disabled(phonesLocked)
                            .padding(12)
                            .background(Color.primary.opacity(0.05),
                                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    if phones.count < 5, !phonesLocked {
                        WaitAction(symbol: "", title: tr("번호 추가")) { phones.append("") }
                    }
                    FormationUnknownNotice(flow: flow, slot: phonesSlot,
                                           retryTitle: tr("같은 번호로 다시 확인")) {
                        Task { await sendPhones() }
                    }
                    WaitAction(symbol: "", title: tr("초대 보내기")) {
                        Task { await sendPhones() }
                    }
                    .accessibilityIdentifier("foundation-invite-send")
                    .disabled(flow.isBusy(phonesSlot)
                              || phones.allSatisfy { $0.trimmingCharacters(in: .whitespaces).isEmpty })
                }
            }

            formationCard {
                VStack(alignment: .leading, spacing: 10) {
                    Text(tr("받은 초대 링크 열기")).font(.headline)
                    TextField(tr("초대 링크 붙여넣기"), text: $pastedLink)
                        .accessibilityIdentifier("foundation-invite-link-input")
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .padding(12)
                        .background(Color.primary.opacity(0.05),
                                    in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    WaitAction(symbol: "", title: tr("초대 확인하기")) {
                        if let url = URL(string: pastedLink.trimmingCharacters(in: .whitespaces)),
                           let token = InviteToken.extract(from: url) {
                            respondToken = InviteTokenRoute(token: token)
                            pastedLink = ""
                        } else {
                            notice = tr("유효하지 않은 초대예요")
                        }
                    }
                    .accessibilityIdentifier("foundation-invite-check-link")
                    .disabled(pastedLink.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
        .navigationTitle(tr("새 팀 만들기"))
        .navigationDestination(item: $respondToken) { route in
            ServerInviteRespondView(store: store, token: route.token)
        }
        .announcesWarning(notice)
    }

    private func createLink() async {
        notice = nil
        do { createdLink = try await flow.createInviteLink() }
        catch let failure as FormationFailure {
            // While the intent is unconfirmed, a retry rejection is
            // not a confirmed failure: only the unknown-outcome
            // notice (same-key retry) is shown.
            notice = flow.hasUnknownOutcome(linkSlot) ? nil : failure.userMessage
        } catch { notice = FormationFailure.generic.userMessage }
    }

    private func sendPhones() async {
        notice = nil
        phonesPayloadKnown = true
        let targets = phones.map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        do {
            _ = try await flow.sendPhoneInvites(phones: targets)
            dismiss()
        } catch FormationFlowError.payloadMismatch {
            phonesPayloadKnown = false
            notice = tr("이전 요청과 같은 번호로 입력해 주세요.")
        } catch let failure as FormationFailure {
            notice = flow.hasUnknownOutcome(phonesSlot) ? nil : failure.userMessage
        } catch { notice = FormationFailure.generic.userMessage }
    }
}

// MARK: - 초대 응답 (토큰 / 회원 초대)

struct ServerInviteRespondView: View {
    @Bindable var store: FormationHomeStore
    /// Fragment token (never persisted) or nil for a member invite.
    var token: String?
    var invitationId: UUID?

    @State private var preview: FormationInvitePreview?
    @State private var previewFailure: FormationFailure?
    @State private var result: FormationAcceptance?
    @State private var notice: String?
    @Environment(\.dismiss) private var dismiss

    private var flow: FormationFlowStore { store.flow }
    private var slot: String {
        if let token { return FormationFlowStore.Slot.respond(token: token) }
        return FormationFlowStore.Slot.respondMember(invitationId ?? UUID())
    }
    private var locked: Bool { flow.hasUnknownOutcome(slot) }

    var body: some View {
        FormationScreen {
            if let notice { OnboardingCaption(text: notice, isWarning: true) }
            if let result {
                formationCard {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(resultTitle(result)).font(.headline)
                        if result.state == .waiting {
                            Text(tr("초대한 친구가 팀원을 정하면 알려 드려요."))
                                .font(.subheadline).foregroundStyle(.secondary)
                            if let expires = result.waitExpiresAt {
                                Text(verbatim: formationExpiryText(expires))
                                    .font(.footnote).foregroundStyle(.secondary)
                            }
                        }
                        if result.duplicateWaiting == true {
                            OnboardingCaption(text: tr("이미 선택을 기다리고 있는 초대가 있어요."))
                        }
                        WaitAction(symbol: "", title: tr("홈으로")) { dismiss() }
                    }
                }
            } else if let previewFailure {
                ContentUnavailableView {
                    Label(tr("초대를 열 수 없어요"), systemImage: "envelope.open")
                } description: {
                    Text(previewFailure.userMessage)
                } actions: {
                    if !previewFailure.isDefinitiveDenial {
                        Button(tr("다시 시도")) {
                            Task { await loadPreview(force: true) }
                        }
                        .buttonStyle(.bordered)
                    }
                }
            } else if token != nil, preview == nil {
                ProgressView().frame(maxWidth: .infinity).padding(.vertical, 40)
            } else {
                formationCard {
                    VStack(alignment: .leading, spacing: 10) {
                        if let preview {
                            Text(tr("\(preview.inviterNickname) 님이 팀원으로 초대했어요"))
                                .font(.headline)
                            Text(verbatim: formationExpiryText(preview.expiresAt))
                                .font(.footnote).foregroundStyle(.secondary)
                            if preview.state == .expired {
                                OnboardingCaption(text: tr("초대가 만료됐어요"), isWarning: true)
                            }
                        } else {
                            Text(tr("팀원으로 초대받았어요")).font(.headline)
                        }
                        Text(tr("수락하면 초대한 친구가 팀원을 고를 때까지 기다려요."))
                            .font(.subheadline).foregroundStyle(.secondary)
                        FormationUnknownNotice(flow: flow, slot: slot,
                                               retryTitle: tr("같은 응답으로 다시 확인")) {
                            Task { await retryUnknown() }
                        }
                        if preview?.state != .expired {
                            WaitAction(symbol: "", title: tr("수락하기")) {
                                Task { await respond(.accept) }
                            }
                            .disabled(flow.isBusy(slot) || locked)
                            .accessibilityIdentifier("foundation-invite-accept")
                            WaitAction(symbol: "", title: tr("거절하기")) {
                                Task { await respond(.decline) }
                            }
                            .disabled(flow.isBusy(slot) || locked)
                            .accessibilityIdentifier("foundation-invite-decline")
                        }
                    }
                }
            }
        }
        .navigationTitle(tr("받은 초대"))
        .task { await loadPreview() }
        .announcesWarning(notice)
    }

    private func resultTitle(_ acceptance: FormationAcceptance) -> String {
        switch acceptance.state {
        case .waiting: tr("수락했어요. 선택을 기다리고 있어요")
        case .declined: tr("초대를 거절했어요")
        case .selected: tr("팀이 됐어요")
        default: tr("초대가 마무리됐어요")
        }
    }

    private func loadPreview(force: Bool = false) async {
        guard let token, preview == nil else { return }
        if force { previewFailure = nil }
        do {
            preview = try await flow.previewInvite(token: token)
            previewFailure = nil
        } catch let failure as FormationFailure {
            previewFailure = failure
        } catch { previewFailure = .generic }
    }

    /// The unconfirmed action is identified by journal digest in
    /// the flow store; only the matching payload is dispatched, so
    /// a stale unknown mark can never turn this tap into the
    /// opposite fresh response.
    private func retryUnknown() async {
        notice = nil
        await store.refresh()
        do {
            if let token {
                result = try await flow.retryRespond(token: token)
            } else if let invitationId {
                result = try await flow.retryRespondMember(invitationId: invitationId)
            }
            if result == nil { notice = tr("이전 응답이 이미 확인됐어요.") }
        } catch let failure as FormationFailure {
            notice = flow.hasUnknownOutcome(slot) ? nil : failure.userMessage
            if failure.requiresRefresh { await store.refresh() }
        } catch { notice = FormationFailure.generic.userMessage }
    }

    private func respond(_ action: InviteRespondAction) async {
        notice = nil
        do {
            if let token {
                result = try await flow.respond(token: token, action: action)
            } else if let invitationId {
                result = try await flow.respondMember(invitationId: invitationId, action: action)
            }
        } catch FormationFlowError.payloadMismatch {
            notice = tr("이전 응답을 먼저 확인해 주세요.")
        } catch let failure as FormationFailure {
            notice = flow.hasUnknownOutcome(slot) ? nil : failure.userMessage
            if failure.requiresRefresh { await store.refresh() }
        } catch { notice = FormationFailure.generic.userMessage }
    }
}

// MARK: - 선택 대기 (수락자)

struct ServerWaitingView: View {
    @Bindable var store: FormationHomeStore
    let acceptance: FormationWaitingAcceptance
    @State private var notice: String?
    @State private var asksWithdraw = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase

    private var flow: FormationFlowStore { store.flow }
    private var slot: String { FormationFlowStore.Slot.withdraw(acceptance.acceptanceId) }
    /// The authoritative server row. Nil once a successful refresh
    /// no longer lists this wait (selected/withdrawn/expired/
    /// blocked): the ended state below shows no counterparty
    /// nickname or photo from the stale row, and a later transient
    /// failure does not resurrect it. Before the first successful
    /// load, the row the user opened stays visible.
    private var current: FormationWaitingAcceptance? {
        flow.waitingDetailRow(for: acceptance)
    }

    var body: some View {
        FormationScreen {
            if let notice { OnboardingCaption(text: notice, isWarning: true) }
            formationCard {
                VStack(alignment: .leading, spacing: 10) {
                    if let current {
                        HStack(spacing: 14) {
                            TeamFace(photo: flow.photo(for: current.counterpartyProfileSummary)
                                .flatMap(UIImage.init(data:)), size: 56)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(title(current)).font(.headline)
                                Text(tr("초대한 친구가 팀원을 정하면 알려 드려요"))
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        if let expires = current.waitExpiresAt {
                            Text(verbatim: formationExpiryText(expires))
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        FormationUnknownNotice(flow: flow, slot: slot,
                                               retryTitle: tr("같은 철회로 다시 확인")) {
                            Task { await withdraw(current) }
                        }
                        WaitAction(symbol: "", title: tr("수락 철회하기")) {
                            asksWithdraw = true
                        }
                        .disabled(flow.isBusy(slot) || flow.hasUnknownOutcome(slot))
                    } else {
                        Text(tr("이번 초대는 마무리됐어요")).font(.headline)
                        Text(tr("팀이 됐거나 선택 대기가 끝났어요. 홈에서 확인해 주세요."))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    if flow.waitingFailure != nil {
                        HStack(spacing: 8) {
                            OnboardingCaption(
                                text: tr("선택 대기 상태를 불러오지 못했어요."),
                                isWarning: true)
                            WaitAction(symbol: "", title: tr("다시 시도")) {
                                Task { await flow.refreshWaiting() }
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle(tr("선택 대기"))
        .task {
            await store.refresh()
            await flow.refreshWaiting()
        }
        .refreshable {
            await store.refresh()
            await flow.refreshWaiting()
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task {
                    await store.refresh()
                    await flow.refreshWaiting()
                }
            }
        }
        .confirmationDialog(tr("수락을 철회할까요?"), isPresented: $asksWithdraw,
                            titleVisibility: .visible) {
            Button(tr("철회하기"), role: .destructive) {
                if let current { Task { await withdraw(current) } }
            }
            Button(tr("취소"), role: .cancel) {}
        }
        .announcesWarning(notice)
    }

    private func title(_ current: FormationWaitingAcceptance) -> String {
        if let nickname = current.counterpartyProfileSummary.nickname, !nickname.isEmpty {
            return tr("\(nickname) 님의 초대")
        }
        return tr("받은 초대")
    }

    private func withdraw(_ current: FormationWaitingAcceptance) async {
        notice = nil
        do {
            _ = try await flow.withdraw(current)
            dismiss()
        } catch let failure as FormationFailure {
            notice = flow.hasUnknownOutcome(slot) ? nil : failure.userMessage
            if failure.requiresRefresh {
                await store.refresh()
                await flow.refreshWaiting()
            }
        } catch { notice = FormationFailure.generic.userMessage }
    }
}

// MARK: - 보낸 초대 배치 / 팀원 선택 (초대자)

struct ServerBatchView: View {
    @Bindable var store: FormationHomeStore
    let batchId: UUID
    @State private var notice: String?
    @State private var sharedLink: String?
    @State private var asksCancelBatch = false
    @State private var asksCloseUnselected = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase

    private var flow: FormationFlowStore { store.flow }
    private var batch: FormationInviteBatch? {
        (store.batches.value ?? []).first { $0.inviteBatchId == batchId }
    }

    var body: some View {
        FormationScreen {
            if let notice { OnboardingCaption(text: notice, isWarning: true) }
            if let batch {
                batchCard(batch)
                acceptancesCard(batch)
            } else if store.batches.hasLoaded {
                ContentUnavailableView {
                    Label(tr("더 이상 이용할 수 없어요"), systemImage: "envelope")
                } description: {
                    Text(tr("이 초대는 마무리됐어요."))
                }
            } else if let failure = store.batches.failure {
                // Load failure is never an endless spinner.
                ContentUnavailableView {
                    Label(tr("초대를 불러오지 못했어요"),
                          systemImage: "wifi.exclamationmark")
                } description: {
                    Text(failure.isDefinitiveDenial
                         ? failure.userMessage
                         : tr("연결을 확인하고 다시 시도해 주세요."))
                } actions: {
                    Button(tr("다시 시도")) {
                        Task {
                            await store.refresh()
                            await flow.refreshAcceptances(batchId: batchId)
                        }
                    }
                    .buttonStyle(.bordered)
                }
            } else {
                ProgressView().frame(maxWidth: .infinity).padding(.vertical, 40)
            }
        }
        .navigationTitle(tr("보낸 초대"))
        .task {
            await store.refresh()
            await flow.refreshAcceptances(batchId: batchId)
        }
        .refreshable {
            await store.refresh()
            await flow.refreshAcceptances(batchId: batchId)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task {
                    await store.refresh()
                    await flow.refreshAcceptances(batchId: batchId)
                }
            }
        }
        .confirmationDialog(tr("초대를 취소할까요?"), isPresented: $asksCancelBatch,
                            titleVisibility: .visible) {
            Button(tr("초대 취소"), role: .destructive) {
                Task { await manage(.cancelBatch, invitationId: nil, revision: nil) }
            }
            Button(tr("취소"), role: .cancel) {}
        }
        .confirmationDialog(tr("선택을 마감할까요?"), isPresented: $asksCloseUnselected,
                            titleVisibility: .visible) {
            Button(tr("마감하기"), role: .destructive) {
                Task { await manage(.closeUnselected, invitationId: nil, revision: nil) }
            }
            Button(tr("취소"), role: .cancel) {}
        }
        .announcesWarning(notice)
    }

    @ViewBuilder private func batchCard(_ batch: FormationInviteBatch) -> some View {
        formationCard {
            VStack(alignment: .leading, spacing: 10) {
                Text(batch.kind == .phone ? tr("전화번호 초대") : tr("초대 링크"))
                    .font(.headline)
                Text(batchStatus(batch)).font(.subheadline).foregroundStyle(.secondary)
                if let expires = batch.expiresAt, batch.state == .open {
                    Text(verbatim: formationExpiryText(expires))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if let sharedLink {
                    ShareLink(item: sharedLink) {
                        Label(tr("링크 공유하기"), systemImage: "square.and.arrow.up")
                            .font(.subheadline.weight(.semibold))
                    }
                }
                ForEach(batch.invitations) { invitation in
                    invitationRow(batch, invitation)
                }
                if batch.state == .open {
                    let batchSlot = FormationFlowStore.Slot.manage(
                        invitationId: nil, batchId: batchId)
                    FormationUnknownNotice(flow: flow, slot: batchSlot,
                                           retryTitle: tr("같은 요청으로 다시 확인")) {
                        Task { await retryBatchManage(batch) }
                    }
                    WaitAction(symbol: "", title: tr("선택 마감하기")) {
                        asksCloseUnselected = true
                    }
                    .disabled(flow.isBusy(batchSlot) || flow.hasUnknownOutcome(batchSlot))
                    WaitAction(symbol: "", title: tr("초대 취소하기")) {
                        asksCancelBatch = true
                    }
                    .disabled(flow.isBusy(batchSlot) || flow.hasUnknownOutcome(batchSlot))
                }
            }
        }
    }

    @ViewBuilder private func invitationRow(
        _ batch: FormationInviteBatch, _ invitation: FormationInvitation
    ) -> some View {
        let slot = FormationFlowStore.Slot.manage(
            invitationId: invitation.invitationId, batchId: batchId)
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(invitationStatus(invitation)).font(.subheadline)
                Spacer(minLength: 0)
                if batch.state == .open, invitation.state == .open {
                    WaitAction(symbol: "", title: tr("다시 보내기")) {
                        Task {
                            await manage(.resend, invitationId: invitation.invitationId,
                                         revision: nil)
                        }
                    }
                    .disabled(flow.isBusy(slot) || flow.hasUnknownOutcome(slot))
                    WaitAction(symbol: "", title: tr("링크 다시 발급")) {
                        Task {
                            await manage(.reissue, invitationId: invitation.invitationId,
                                         revision: nil)
                        }
                    }
                    .disabled(flow.isBusy(slot) || flow.hasUnknownOutcome(slot))
                    WaitAction(symbol: "", title: tr("취소")) {
                        Task {
                            await manage(.cancelInvitation,
                                         invitationId: invitation.invitationId,
                                         revision: nil)
                        }
                    }
                    .disabled(flow.isBusy(slot) || flow.hasUnknownOutcome(slot))
                }
            }
            FormationUnknownNotice(flow: flow, slot: slot,
                                   retryTitle: tr("같은 요청으로 다시 확인")) {
                Task { await retryInvitationManage(batch, invitation) }
            }
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder private func acceptancesCard(_ batch: FormationInviteBatch) -> some View {
        let acceptances = flow.acceptances(batchId: batchId)
        if flow.acceptancesFailure[batchId] != nil, acceptances.isEmpty {
            formationCard {
                VStack(alignment: .leading, spacing: 8) {
                    OnboardingCaption(text: tr("수락한 친구를 불러오지 못했어요."), isWarning: true)
                    WaitAction(symbol: "", title: tr("다시 시도")) {
                        Task { await flow.refreshAcceptances(batchId: batchId) }
                    }
                }
            }
        } else if !acceptances.isEmpty {
            formationCard {
                VStack(alignment: .leading, spacing: 10) {
                    Text(tr("수락한 친구")).font(.headline)
                    ForEach(acceptances) { acceptance in
                        acceptanceRow(batch, acceptance)
                    }
                }
            }
        }
    }

    @ViewBuilder private func acceptanceRow(
        _ batch: FormationInviteBatch, _ acceptance: FormationAcceptance
    ) -> some View {
        let slot = FormationFlowStore.Slot.choose(acceptance.acceptanceId)
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                TeamFace(photo: flow.photo(for: acceptance.counterpartyProfileSummary)
                    .flatMap(UIImage.init(data:)), size: 48)
                VStack(alignment: .leading, spacing: 2) {
                    Text(acceptance.counterpartyProfileSummary.nickname ?? tr("친구"))
                        .font(.subheadline.weight(.semibold))
                    Text(acceptanceStatus(acceptance))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                if batch.state == .open, acceptance.state == .waiting {
                    WaitAction(symbol: "", title: tr("팀원으로 선택")) {
                        Task { await choose(acceptance) }
                    }
                    .disabled(flow.isBusy(slot) || flow.hasUnknownOutcome(slot)
                              || !store.canAddTeam)
                    .accessibilityIdentifier("foundation-invite-choose-teammate")
                }
            }
            if batch.state == .open, acceptance.state == .waiting,
               !store.canAddTeam, store.teams.hasLoaded {
                Text(tr("팀은 \(store.teamLimit)개까지 만들 수 있어요. 팀을 나가면 선택할 수 있어요."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
            FormationUnknownNotice(flow: flow, slot: slot,
                                   retryTitle: tr("같은 선택으로 다시 확인")) {
                Task { await choose(acceptance) }
            }
        }
        .padding(.vertical, 4)
    }

    private func batchStatus(_ batch: FormationInviteBatch) -> String {
        switch batch.state {
        case .open:
            batch.waitingAcceptancesCount > 0
                ? tr("수락한 친구가 있어요. 팀원을 골라 주세요")
                : tr("친구 답장을 기다리고 있어요")
        case .closed: tr("선택이 마감됐어요")
        case .cancelled: tr("초대가 취소됐어요")
        case .expired: tr("초대가 만료됐어요")
        case .unknown: tr("상태를 확인하고 있어요")
        }
    }

    private func invitationStatus(_ invitation: FormationInvitation) -> String {
        switch invitation.state {
        case .open:
            switch invitation.dispatchState {
            case .failed: tr("보내지 못했어요")
            case .queued, .sent, .unknown: tr("답장을 기다리고 있어요")
            }
        case .accepted: tr("수락했어요")
        case .declined: tr("답장이 왔어요")
        case .cancelled: tr("취소됐어요")
        case .expired: tr("만료됐어요")
        case .withdrawn: tr("수락이 취소됐어요")
        case .notSelected: tr("마무리됐어요")
        case .selected: tr("팀이 됐어요")
        case .unknown: tr("상태를 확인하고 있어요")
        }
    }

    private func acceptanceStatus(_ acceptance: FormationAcceptance) -> String {
        var parts: [String] = []
        if let age = acceptance.counterpartyProfileSummary.age {
            parts.append(tr("\(age)세"))
        }
        switch acceptance.state {
        case .waiting: parts.append(tr("선택을 기다리고 있어요"))
        case .selected: parts.append(tr("팀이 됐어요"))
        case .declined: parts.append(tr("거절했어요"))
        case .withdrawn: parts.append(tr("수락이 취소됐어요"))
        case .expired, .notSelected: parts.append(tr("마무리됐어요"))
        case .unknown: parts.append(tr("상태를 확인하고 있어요"))
        }
        return parts.joined(separator: " · ")
    }

    // expectedRevision is deliberately not sent for manage actions:
    // the journal payload must stay identical for a same-key retry
    // after a refresh, and a stale revision value could never be
    // reconstructed once the projection moves. Server state checks
    // still gate every action; CAS remains in use where it is the
    // reconciliation proof (team profile).
    private func manage(_ action: InviteManageAction, invitationId: UUID?,
                        revision: Int?) async {
        notice = nil
        do {
            let result = try await flow.manage(
                action: action, batchId: batchId, invitationId: invitationId,
                expectedRevision: revision)
            if result.linkAvailable, let link = result.linkUrl {
                sharedLink = link
            }
            await flow.refreshAcceptances(batchId: batchId)
        } catch FormationFlowError.payloadMismatch {
            notice = tr("이전 요청을 먼저 확인해 주세요.")
        } catch let failure as FormationFailure {
            let slot = FormationFlowStore.Slot.manage(
                invitationId: invitationId, batchId: batchId)
            notice = flow.hasUnknownOutcome(slot) ? nil : failure.userMessage
            if failure.requiresRefresh {
                await store.refresh()
                await flow.refreshAcceptances(batchId: batchId)
            }
        } catch { notice = FormationFailure.generic.userMessage }
    }

    /// The unconfirmed manage action is identified by journal
    /// digest in the flow store; only the matching candidate is
    /// dispatched (no probing of other actions).
    private func retryInvitationManage(
        _ batch: FormationInviteBatch, _ invitation: FormationInvitation
    ) async {
        await retryManage(invitationId: invitation.invitationId)
    }

    private func retryBatchManage(_ batch: FormationInviteBatch) async {
        await retryManage(invitationId: nil)
    }

    private func retryManage(invitationId: UUID?) async {
        notice = nil
        await store.refresh()
        do {
            if let result = try await flow.retryManage(
                batchId: batchId, invitationId: invitationId) {
                if result.linkAvailable, let link = result.linkUrl {
                    sharedLink = link
                }
                await flow.refreshAcceptances(batchId: batchId)
            } else {
                notice = tr("이전 요청이 이미 확인됐어요.")
            }
        } catch let failure as FormationFailure {
            let slot = FormationFlowStore.Slot.manage(
                invitationId: invitationId, batchId: batchId)
            notice = flow.hasUnknownOutcome(slot) ? nil : failure.userMessage
            if failure.requiresRefresh {
                await store.refresh()
                await flow.refreshAcceptances(batchId: batchId)
            }
        } catch { notice = FormationFailure.generic.userMessage }
    }

    private func choose(_ acceptance: FormationAcceptance) async {
        notice = nil
        do {
            _ = try await flow.choose(batchId: batchId,
                                      acceptanceId: acceptance.acceptanceId)
        } catch let failure as FormationFailure {
            let slot = FormationFlowStore.Slot.choose(acceptance.acceptanceId)
            notice = flow.hasUnknownOutcome(slot) ? nil : failure.userMessage
            if failure.requiresRefresh {
                await store.refresh()
                await flow.refreshAcceptances(batchId: batchId)
            }
        } catch { notice = FormationFailure.generic.userMessage }
    }
}
