import SwiftUI

// S3-B Friendship detail: personal (direct) chat,
// contact-exchange mutual consent, Friendship termination,
// block/report linkage (.025 chat/consent/end/report, .027
// detail/block).
//
// Contact exchange is consent state only: even after mutual
// consent no contact value is stored or shown until that
// policy is approved (fail-closed). Ending or blocking
// closes sending immediately; a block also existence-hides
// the pair server-side, so the view dismisses instead of
// refreshing into a not-found state.

struct FriendshipDetailView: View {
    @Bindable var flow: RelationshipFlowStore
    let friendshipId: UUID
    @State private var notice: String?
    @State private var draft = ""
    @State private var asksEnd = false
    @State private var asksBlock = false
    @State private var reporting: ReportTarget?
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dismiss) private var dismiss

    private struct ReportTarget: Identifiable {
        var applicationId: UUID
        var slot: String
        var nickname: String
        var id: String { "\(applicationId):\(slot)" }
    }

    private var detail: RelationshipFlowStore.Section<FriendshipSummary> {
        flow.friendshipDetail(id: friendshipId)
    }
    private var chat: RelationshipFlowStore.Section<FriendshipChat> {
        flow.directChat(id: friendshipId)
    }
    /// Detail projection wins; the list row seeds the header
    /// while detail loads so entry from the list never
    /// flashes an empty screen. A definitive denial closes
    /// the screen: the list row must not resurrect a revoked
    /// relation (chat/actions included).
    private var summary: FriendshipSummary? {
        if detail.failure?.isDefinitiveDenial == true
            || chat.failure?.isDefinitiveDenial == true {
            return nil
        }
        return detail.value ?? flow.friendshipList.value?.first {
            $0.id == friendshipId
        }
    }

    var body: some View {
        FormationScreen {
            if let notice {
                OnboardingCaption(text: notice, isWarning: true)
            }
            if let summary {
                if detail.failure != nil || chat.failure != nil {
                    failureRow { Task { await refresh() } }
                }
                headerCard(summary)
                contactCard(summary)
                messagesSection(summary)
                if summary.isActive {
                    composeCard
                    actionsCard(summary)
                } else {
                    endedCard
                }
            } else if let failure = detail.failure ?? chat.failure {
                if failure.isDefinitiveDenial {
                    ContentUnavailableView {
                        Label(tr("더 이상 이용할 수 없어요"),
                              systemImage: "person.2.slash")
                    } description: {
                        Text(failure.userMessage)
                    }
                } else {
                    relationshipFailureView {
                        Task { await refresh() }
                    }
                }
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 40)
                OnboardingCaption(
                    text: tr("친구 정보를 불러오고 있어요"))
            }
        }
        .navigationTitle(
            summary.map { tr("\($0.displayName)님") }
                ?? tr("친구"))
        .task { await refresh() }
        .refreshable { await refresh() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await refresh() } }
        }
        .confirmationDialog(
            tr("친구 관계를 종료할까요?"),
            isPresented: $asksEnd, titleVisibility: .visible
        ) {
            Button(tr("친구 종료하기"), role: .destructive) {
                Task { await end() }
            }
            Button(tr("취소"), role: .cancel) {}
        } message: {
            Text(tr("종료하면 개인 채팅을 더 보낼 수 없고, 연락처 교환 동의도 철회돼요."))
        }
        .confirmationDialog(
            tr("차단할까요?"),
            isPresented: $asksBlock, titleVisibility: .visible
        ) {
            Button(tr("차단하기"), role: .destructive) {
                Task { await block() }
            }
            Button(tr("취소"), role: .cancel) {}
        } message: {
            Text(tr("차단하면 친구 관계가 종료되고 서로의 화면에서 사라져요. 상대에게 차단 사실은 알리지 않아요."))
        }
        .sheet(item: $reporting) { target in
            NavigationStack {
                RelationshipReportView(
                    flow: flow,
                    applicationId: target.applicationId,
                    slot: target.slot,
                    nickname: target.nickname)
            }
        }
        .announcesWarning(notice)
    }

    private func refresh() async {
        await flow.refreshFriendship(id: friendshipId)
        await flow.refreshDirectChat(id: friendshipId)
    }

    // MARK: Cards

    private func headerCard(
        _ summary: FriendshipSummary
    ) -> some View {
        formationCard {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(tr("\(summary.displayName)님"))
                        .font(.headline)
                    Spacer(minLength: 0)
                    PlanStatusPill(
                        text: summary.isActive
                            ? tr("친구") : tr("종료됨"),
                        emphasized: summary.isActive)
                }
                Text(tr("\(PlanFormat.deadline(summary.createdAt))에 애프터가 성립됐어요."))
                    .font(.footnote).foregroundStyle(.secondary)
                if let endedAt = summary.endedAt {
                    Text(tr("\(PlanFormat.deadline(endedAt))에 종료됐어요."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func contactCard(
        _ summary: FriendshipSummary
    ) -> some View {
        let state = chat.value?.contactExchange
            ?? summary.contactExchange
        let slot = RelationshipFlowStore.Slot.consentContact(
            friendshipId)
        return formationCard {
            VStack(alignment: .leading, spacing: 8) {
                Text(tr("연락처 교환"))
                    .font(.headline)
                if state.mutualConsent {
                    Label(tr("양쪽 모두 동의했어요"),
                          systemImage: "checkmark.circle.fill")
                        .font(.subheadline.weight(.semibold))
                    Text(tr("연락처 공개 방식이 확정되기 전에는 실제 연락처가 표시되지 않아요."))
                        .font(.footnote).foregroundStyle(.secondary)
                } else if state.myConsent {
                    Text(tr("내 동의가 접수됐어요. 상대도 동의하면 양쪽 동의가 완료돼요. 한쪽 동의만으로는 연락처가 공개되지 않아요."))
                        .font(.footnote).foregroundStyle(.secondary)
                } else {
                    Text(tr("양쪽이 모두 명시적으로 동의해야 연락처 교환이 성립돼요. 한쪽 동의만으로는 상대 연락처가 공개되지 않아요."))
                        .font(.footnote).foregroundStyle(.secondary)
                    if summary.isActive {
                        OnboardingPrimaryButton(
                            title: flow.hasUnknownOutcome(slot)
                                ? tr("같은 요청으로 다시 확인")
                                : tr("연락처 교환에 동의하기"),
                            isWide: true, showsArrow: false,
                            isBusy: flow.isBusy(slot)
                        ) {
                            Task { await consent() }
                        }
                        .disabled(flow.isBusy(slot))
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func messagesSection(
        _ summary: FriendshipSummary
    ) -> some View {
        if let chat = chat.value {
            if chat.messages.isEmpty {
                ContentUnavailableView {
                    Label(tr("아직 메시지가 없어요"),
                          systemImage: "bubble.left.and.bubble.right")
                } description: {
                    Text(summary.isActive
                         ? tr("첫 메시지를 보내 대화를 시작해 보세요.")
                         : tr("종료된 친구 관계예요."))
                }
            }
            ForEach(chat.messages) { message in
                messageRow(message, summary: summary)
            }
        } else if chat.failure == nil {
            ProgressView()
                .frame(maxWidth: .infinity)
                .padding(.vertical, 24)
            OnboardingCaption(
                text: tr("개인 채팅을 불러오고 있어요"))
        }
    }

    private func messageRow(
        _ message: DirectChatMessage,
        summary: FriendshipSummary
    ) -> some View {
        HStack {
            if message.isMine { Spacer(minLength: 40) }
            VStack(alignment: message.isMine ? .trailing : .leading,
                   spacing: 3) {
                if !message.isMine {
                    Text(summary.displayName)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                Text(message.deleted
                     ? tr("삭제된 메시지예요.")
                     : message.body ?? tr("삭제된 메시지예요."))
                    .font(.body)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(
                        message.isMine
                            ? AnyShapeStyle(ReelBrand.accent)
                            : AnyShapeStyle(
                                Color.primary.opacity(0.06)),
                        in: RoundedRectangle(
                            cornerRadius: 20, style: .continuous))
                    .foregroundStyle(
                        message.isMine
                            ? AnyShapeStyle(.white)
                            : AnyShapeStyle(.primary))
                Text(PlanFormat.deadline(message.createdAt))
                    .font(.caption2).foregroundStyle(.secondary)
            }
            if !message.isMine { Spacer(minLength: 40) }
        }
        .accessibilityElement(children: .combine)
    }

    private var composeCard: some View {
        let slot = RelationshipFlowStore.Slot.sendDirectChat(
            friendshipId)
        return formationCard {
            VStack(alignment: .leading, spacing: 10) {
                TextField(tr("메시지를 입력해 주세요"),
                          text: $draft, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                Text(tr("연락처나 외부 연락을 유도하는 내용은 보낼 수 없어요."))
                    .font(.footnote).foregroundStyle(.secondary)
                OnboardingPrimaryButton(
                    title: flow.hasUnknownOutcome(slot)
                        ? tr("같은 메시지로 다시 확인")
                        : tr("메시지 보내기"),
                    isWide: true, showsArrow: false,
                    isBusy: flow.isBusy(slot)
                ) {
                    Task { await send() }
                }
                .disabled(
                    flow.isBusy(slot)
                    || draft.trimmingCharacters(
                        in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    private func actionsCard(
        _ summary: FriendshipSummary
    ) -> some View {
        let endSlot = RelationshipFlowStore.Slot
            .endFriendship(friendshipId)
        let blockSlot = RelationshipFlowStore.Slot
            .blockFriendship(friendshipId)
        let endUnknown = flow.hasUnknownOutcome(endSlot)
        let blockUnknown = flow.hasUnknownOutcome(blockSlot)
        return formationCard {
            VStack(alignment: .leading, spacing: 4) {
                if endUnknown || blockUnknown {
                    OnboardingCaption(
                        text: tr("이전 요청의 결과를 확인하지 못했어요. 같은 요청으로 다시 확인해 주세요."),
                        isWarning: true)
                }
                if let applicationId = summary.sourceApplicationId,
                   let slot = summary.counterpartSlot {
                    WaitAction(symbol: "", title: tr("신고하기")) {
                        reporting = ReportTarget(
                            applicationId: applicationId,
                            slot: slot,
                            nickname: summary.displayName)
                    }
                    Divider()
                }
                WaitAction(
                    symbol: "",
                    title: blockUnknown
                        ? tr("차단 같은 요청으로 다시 확인")
                        : tr("차단하기")) {
                    if blockUnknown {
                        Task { await block() }
                    } else {
                        asksBlock = true
                    }
                }
                .disabled(flow.isBusy(blockSlot) || endUnknown)
                Divider()
                WaitAction(
                    symbol: "",
                    title: endUnknown
                        ? tr("종료 같은 요청으로 다시 확인")
                        : tr("친구 관계 종료하기")) {
                    if endUnknown {
                        Task { await end() }
                    } else {
                        asksEnd = true
                    }
                }
                .disabled(flow.isBusy(endSlot) || blockUnknown)
            }
        }
    }

    private var endedCard: some View {
        formationCard {
            VStack(alignment: .leading, spacing: 6) {
                Text(tr("종료된 친구 관계예요"))
                    .font(.headline)
                Text(tr("개인 채팅을 더 보낼 수 없고, 연락처 교환 동의는 철회됐어요. 지난 메시지는 볼 수 있어요."))
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    // MARK: Mutations

    private func send() async {
        notice = nil
        do {
            _ = try await flow.sendDirectChat(
                friendshipId: friendshipId, body: draft)
            draft = ""
        } catch let failure as FormationFailure {
            notice = flow.hasUnknownOutcome(
                RelationshipFlowStore.Slot.sendDirectChat(
                    friendshipId))
                ? nil : failure.userMessage
            if failure.requiresRefresh { await refresh() }
        } catch { notice = FormationFailure.generic.userMessage }
    }

    private func consent() async {
        notice = nil
        do {
            _ = try await flow.consentContactExchange(
                friendshipId: friendshipId)
        } catch let failure as FormationFailure {
            notice = flow.hasUnknownOutcome(
                RelationshipFlowStore.Slot.consentContact(
                    friendshipId))
                ? nil : failure.userMessage
            if failure.requiresRefresh { await refresh() }
        } catch { notice = FormationFailure.generic.userMessage }
    }

    private func end() async {
        notice = nil
        do {
            _ = try await flow.endFriendship(
                friendshipId: friendshipId)
        } catch let failure as FormationFailure {
            notice = flow.hasUnknownOutcome(
                RelationshipFlowStore.Slot.endFriendship(friendshipId))
                ? nil : failure.userMessage
            if failure.requiresRefresh { await refresh() }
        } catch { notice = FormationFailure.generic.userMessage }
    }

    private func block() async {
        notice = nil
        do {
            _ = try await flow.blockFriendship(
                friendshipId: friendshipId)
            dismiss()
        } catch let failure as FormationFailure {
            notice = flow.hasUnknownOutcome(
                RelationshipFlowStore.Slot.blockFriendship(friendshipId))
                ? nil : failure.userMessage
            if failure.requiresRefresh { await refresh() }
        } catch { notice = FormationFailure.generic.userMessage }
    }
}
