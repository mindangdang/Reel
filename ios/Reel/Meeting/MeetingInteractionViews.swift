import CoreLocation
import PhotosUI
import SwiftUI

// S2-E question/answer, temporary group chat and attendance
// screens (.025 contract, handoff 16), extended by S3-A:
// answer kinds + answer deletion, chat message deletion,
// settlement dispute, and meeting-context report. Owner
// approvals rendered here: question deletion does not
// restore quota, answers cannot be edited, chat is readable
// for 7 days after closing, attendance check-in is
// startsAt-30m..+30m within 200m, dispute window is 48h and
// non-response is never consent. All windows and quotas are
// server projections; the client clock only formats them.

// MARK: - Questions

struct ServerQuestionListView: View {
    @Bindable var store: FormationHomeStore
    let applicationId: UUID
    var isReunion = false
    @State private var notice: String?
    @State private var recipientSlot: String?
    @State private var draft = ""
    @State private var answerDrafts: [UUID: String] = [:]
    @State private var deleting: MeetingQuestion?
    @State private var deletingAnswer: MeetingQuestion?
    @State private var abandoningReserve: MeetingQuestion?
    @State private var pickedPhotos: [UUID: PhotosPickerItem] = [:]
    @State private var sharingPhoto: Set<UUID> = []
    @Environment(\.scenePhase) private var scenePhase

    private var flow: MeetingFlowStore { store.meetingFlow }
    private var section: MeetingFlowStore.Section<QuestionList> {
        flow.questionList(applicationId: applicationId)
    }
    private var opponents: [MeetingParticipant] {
        if isReunion {
            let detail = flow.detail(applicationId: applicationId)
            guard !detail.isLoading, detail.failure == nil else { return [] }
            return detail.value?.reunionQuestionRecipients ?? []
        }
        let members = store.planFlow.applicationDetails[applicationId]?.opponentMembers ?? []
        return members.compactMap { member in
            guard let slot = member.slot else { return nil }
            return MeetingParticipant(ref: "opponent_\(slot)", nickname: member.nickname, attendedAt: nil)
        }
    }
    var body: some View {
        FormationScreen(tone: .sky) {
            if let notice { OnboardingCaption(text: notice, isWarning: true) }
            ServerHead(word: poster("질문"), height: 104)
            if let list = section.value {
                if section.failure != nil {
                    failureRow { Task { await refresh() } }
                }
                quotaCard(list)
                if list.questions.isEmpty {
                    ServerNotice {
                        Label(tr("아직 질문이 없어요"), systemImage: "questionmark.bubble")
                    } description: {
                        Text(tr("궁금한 점을 상대 팀원에게 직접 물어보세요."))
                    }
                }
                ForEach(list.questions) { question in
                    questionCard(question)
                }
                if list.canSend { composeCard(list) }
            } else if let failure = section.failure {
                failureView(failure: failure) { Task { await refresh() } }
            } else {
                ProgressView().tint(.white).frame(maxWidth: .infinity).padding(.vertical, 40)
                OnboardingCaption(text: tr("질문을 불러오고 있어요"))
            }
        }
        .navigationTitle(tr("질문과 답변"))
        .task { await refresh() }
        .refreshable { await refresh() }
        .onChange(of: scenePhase) { _, phase in
            // Foreground re-read also revalidates answer media
            // (onQuestionsRefreshed revokes cached bytes).
            if phase == .active { Task { await refresh() } }
        }
        .confirmationDialog(tr("질문을 삭제할까요?"),
                            isPresented: Binding(
                                get: { deleting != nil },
                                set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible) {
            Button(tr("삭제하기"), role: .destructive) {
                if let deleting { Task { await delete(deleting) } }
            }
            Button(tr("취소"), role: .cancel) { deleting = nil }
        } message: {
            Text(tr("삭제해도 사용한 질문 개수는 돌아오지 않아요."))
        }
        .confirmationDialog(tr("답변을 삭제할까요?"),
                            isPresented: Binding(
                                get: { deletingAnswer != nil },
                                set: { if !$0 { deletingAnswer = nil } }),
                            titleVisibility: .visible) {
            Button(tr("삭제하기"), role: .destructive) {
                if let deletingAnswer {
                    Task { await deleteAnswer(deletingAnswer) }
                }
            }
            Button(tr("취소"), role: .cancel) { deletingAnswer = nil }
        } message: {
            Text(tr("삭제한 답변은 되돌릴 수 없고, 다시 답변할 수도 없어요."))
        }
        .confirmationDialog(tr("사진 답변을 포기할까요?"),
                            isPresented: Binding(
                                get: { abandoningReserve != nil },
                                set: { if !$0 { abandoningReserve = nil } }),
                            titleVisibility: .visible) {
            Button(tr("사진 포기하고 텍스트로 답하기")) {
                if let abandoningReserve {
                    abandonReserve(abandoningReserve)
                }
            }
            Button(tr("돌아가기"), role: .cancel) {
                abandoningReserve = nil
            }
        } message: {
            Text(tr("첨부하려던 사진은 보내지 않아요. 포기하면 텍스트만으로 답변할 수 있어요."))
        }
        .announcesWarning(notice)
    }

    private func refresh() async {
        await flow.refreshQuestions(applicationId: applicationId)
        if isReunion {
            await flow.refreshMeetingDetail(applicationId: applicationId)
        } else {
            await store.planFlow.refreshApplication(id: applicationId)
        }
        if !opponents.contains(where: { $0.slot == recipientSlot }) {
            recipientSlot = opponents.first?.slot
        }
    }

    private func quotaCard(_ list: QuestionList) -> some View {
        formationCard {
            VStack(alignment: .leading, spacing: 6) {
                Text(tr("남은 질문 \(list.quotaRemaining)개")).font(.headline)
                Text(tr("개인당 미팅마다 \(list.quotaLimit)개까지 보낼 수 있어요. 질문과 답변은 당사자만 볼 수 있고, 답변은 한 번만 보낼 수 있어요."))
                    .font(.footnote).foregroundStyle(.vibeSoft)
            }
        }
    }

    private func questionCard(_ question: MeetingQuestion) -> some View {
        formationCard {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(question.isMine
                         ? tr("\(question.counterpartNickname)님에게 보낸 질문")
                         : tr("\(question.counterpartNickname)님의 질문"))
                        .font(.subheadline.weight(.semibold))
                    Spacer(minLength: 0)
                    PlanStatusPill(text: questionStateLabel(question))
                }
                if let body = question.body {
                    Text(body).font(.body)
                } else {
                    Text(tr("삭제된 질문이에요."))
                        .font(.body).foregroundStyle(.vibeSoft)
                }
                if let answer = question.answer {
                    Divider()
                    HStack {
                        Text(tr("답변")).font(.footnote.weight(.semibold))
                            .foregroundStyle(.vibeSoft)
                        Spacer(minLength: 0)
                        if answer.kind == .dailyShare {
                            PlanStatusPill(text: tr("일상 공유"))
                        }
                    }
                    if answer.deleted {
                        Text(tr("삭제된 답변이에요."))
                            .font(.body).foregroundStyle(.vibeSoft)
                    } else {
                        if answer.kind == .dailyShare {
                            // .029: parties-only Edge fetch;
                            // revoked media renders the
                            // placeholder inside AnswerMediaView.
                            if let mediaRef = answer.mediaRef,
                               let mediaId = UUID(uuidString: mediaRef) {
                                AnswerMediaView(
                                    key: AnswerMediaKey(
                                        applicationId: applicationId,
                                        questionId: question.id,
                                        mediaId: mediaId),
                                    service: store.answerMediaService,
                                    cache: store.answerMediaCache)
                            } else {
                                Label(tr("일상 공유로 답했어요"),
                                      systemImage: "photo")
                                    .font(.body)
                            }
                        }
                        if let body = answer.body {
                            Text(body).font(.body)
                        } else if answer.kind != .dailyShare {
                            Text(tr("삭제된 답변이에요."))
                                .font(.body).foregroundStyle(.vibeSoft)
                        }
                    }
                    if question.canDeleteAnswer {
                        ServerAction(title: tr("답변 삭제하기")) {
                            deletingAnswer = question
                        }
                    }
                    if question.isMine, !answer.deleted,
                       let slot = question.counterpartSlot {
                        NavigationLink {
                            MeetingReportView(
                                store: store, applicationId: applicationId,
                                targetSlot: slot,
                                targetNickname: question.counterpartNickname,
                                context: .answer, contextRefId: answer.answerId)
                        } label: {
                            Text(tr("답변 신고하기"))
                                .font(.footnote).foregroundStyle(.vibeSoft)
                        }
                    }
                } else if question.canAnswer {
                    let answerSlot = MeetingFlowStore.Slot
                        .answerQuestion(question.id)
                    let reserveSlot = MeetingFlowStore.Slot
                        .answerMediaReserve(question.id)
                    if flow.hasUnknownOutcome(answerSlot) {
                        OnboardingCaption(
                            text: tr("이전 답변의 결과를 확인하지 못했어요. 같은 답변으로 다시 확인해 주세요."),
                            isWarning: true)
                    }
                    ServerInput(tr("답변을 입력해 주세요. 보낸 뒤에는 수정할 수 없어요."),
                              text: answerBinding(question.id), axis: .vertical)
                        .accessibilityIdentifier("foundation-question-answer-input")
                        .serverField()
                        .disabled(flow.hasUnknownOutcome(reserveSlot))
                    // Retained photo reserve (Owner approval
                    // 2026-12-27): retry the photo answer, or
                    // explicitly abandon the reservation —
                    // the attached photo is then not sent —
                    // to answer with text only. While an
                    // answer intent itself is unfinished the
                    // store denies abandonment and only the
                    // same-answer retry above is offered.
                    if flow.canAbandonAnswerMediaReserve(
                        questionId: question.id) {
                        OnboardingCaption(
                            text: tr("사진 답변 예약이 남아 있어 텍스트 답변을 보낼 수 없어요. 사진을 포기하면 텍스트만으로 답할 수 있어요."),
                            isWarning: true)
                        ServerAction(title: tr("사진 답변 포기하기")) {
                            abandoningReserve = question
                        }
                        .disabled(sharingPhoto.contains(question.id))
                    }
                    // .029 daily_share: reserve -> Edge upload
                    // -> meeting_answer_send(mediaRef). The
                    // photo is visible only to the asker.
                    PhotosPicker(
                        selection: Binding(
                            get: { pickedPhotos[question.id] },
                            set: { pickedPhotos[question.id] = $0 }),
                        matching: .images) {
                        Label(tr("일상 공유 사진으로 답하기"),
                              systemImage: "photo")
                            .font(.subheadline.weight(.semibold))
                    }
                    // Payload lock: while a reserve (or an
                    // answer intent) is retained, changing the
                    // picked photo would upload different bytes
                    // under the immutable reservation and
                    // deadlock on conflict. The picker unlocks
                    // only via confirmed outcome or explicit
                    // abandonment above (review P2).
                    .disabled(sharingPhoto.contains(question.id)
                              || flow.hasUnknownOutcome(
                                    MeetingFlowStore.Slot
                                        .answerQuestion(question.id))
                              || flow.hasUnknownOutcome(
                                    MeetingFlowStore.Slot
                                        .answerMediaReserve(question.id)))
                    if pickedPhotos[question.id] != nil {
                        OnboardingPrimaryButton(
                            title: tr("사진 답변 보내기"),
                            isWide: true, showsArrow: false,
                            isBusy: sharingPhoto.contains(question.id)
                        ) {
                            Task { await answerWithPhoto(question) }
                        }
                        .disabled(sharingPhoto.contains(question.id))
                    }
                    Text(tr("사진은 질문한 상대만 볼 수 있어요."))
                        .font(.footnote).foregroundStyle(.vibeSoft)
                    let slot = MeetingFlowStore.Slot.answerQuestion(question.id)
                    OnboardingPrimaryButton(
                        title: flow.hasUnknownOutcome(slot)
                            ? tr("같은 답변으로 다시 확인") : tr("답변 보내기"),
                        isWide: true, showsArrow: false,
                        isBusy: flow.isBusy(slot)
                    ) {
                        Task { await answer(question) }
                    }
                    .disabled(flow.isBusy(slot)
                              || flow.hasUnknownOutcome(
                                MeetingFlowStore.Slot
                                    .answerMediaReserve(question.id))
                              || (answerDrafts[question.id] ?? "")
                                  .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityIdentifier("foundation-question-answer-send")
                }
                if question.canDelete {
                    ServerAction(title: tr("질문 삭제하기")) {
                        deleting = question
                    }
                }
                if !question.isMine, question.body != nil,
                   let slot = question.counterpartSlot {
                    NavigationLink {
                        MeetingReportView(
                            store: store, applicationId: applicationId,
                            targetSlot: slot,
                            targetNickname: question.counterpartNickname,
                            context: .question, contextRefId: question.id)
                    } label: {
                        Text(tr("질문 신고하기"))
                            .font(.footnote).foregroundStyle(.vibeSoft)
                    }
                }
            }
        }
    }

    private func questionStateLabel(_ question: MeetingQuestion) -> String {
        switch question.state {
        case .sent: tr("답변 대기")
        case .answered: tr("답변 완료")
        case .deleted: tr("삭제됨")
        case .expired: tr("마무리됨")
        case .unknown: tr("확인 중")
        }
    }

    private func answerBinding(_ id: UUID) -> Binding<String> {
        Binding(get: { answerDrafts[id] ?? "" },
                set: { answerDrafts[id] = $0 })
    }

    @ViewBuilder private func composeCard(_ list: QuestionList) -> some View {
        formationCard {
            VStack(alignment: .leading, spacing: 10) {
                Text(tr("새 질문")).font(.headline)
                if list.quotaRemaining == 0 {
                    Text(tr("질문을 모두 사용했어요. 삭제해도 개수는 돌아오지 않아요."))
                        .font(.footnote).foregroundStyle(.vibeSoft)
                } else if !opponents.isEmpty {
                    Picker(tr("받는 사람"), selection: $recipientSlot) {
                        ForEach(opponents) { member in
                            Text(member.nickname ?? tr("상대 팀원")).tag(member.slot)
                        }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("foundation-question-recipient")
                    ServerInput(tr("궁금한 점을 입력해 주세요"),
                              text: $draft, axis: .vertical)
                        .accessibilityIdentifier("foundation-question-input")
                        .serverField()
                    let slot = recipientSlot.map {
                        MeetingFlowStore.Slot.sendQuestion(applicationId, slot: $0)
                    }
                    OnboardingPrimaryButton(
                        title: slot.map(flow.hasUnknownOutcome) == true
                            ? tr("같은 질문으로 다시 확인") : tr("질문 보내기"),
                        isWide: true, showsArrow: false,
                        isBusy: slot.map(flow.isBusy) ?? false
                    ) {
                        Task { await send() }
                    }
                    .disabled(recipientSlot == nil
                              || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                              || (slot.map(flow.isBusy) ?? false))
                    .accessibilityIdentifier("foundation-question-send")
                    Text(tr("연락처나 외부 연락을 유도하는 내용은 보낼 수 없어요."))
                        .font(.footnote).foregroundStyle(.vibeSoft)
                } else {
                    Text(tr("상대 팀 정보를 확인하고 있어요."))
                        .font(.footnote).foregroundStyle(.vibeSoft)
                }
            }
        }
    }

    private func send() async {
        guard let recipientSlot, opponents.contains(where: { $0.slot == recipientSlot }),
              section.value?.canSend == true else { return }
        notice = nil
        do {
            _ = try await flow.sendQuestion(
                applicationId: applicationId, recipientSlot: recipientSlot, body: draft)
            draft = ""
        } catch let failure as FormationFailure {
            notice = flow.hasUnknownOutcome(
                MeetingFlowStore.Slot.sendQuestion(applicationId, slot: recipientSlot))
                ? nil : failure.userMessage
        } catch { notice = FormationFailure.generic.userMessage }
    }

    private func answer(_ question: MeetingQuestion) async {
        notice = nil
        do {
            _ = try await flow.answerQuestion(
                applicationId: applicationId, questionId: question.id,
                body: answerDrafts[question.id] ?? "")
            answerDrafts[question.id] = nil
        } catch let failure as FormationFailure {
            notice = flow.hasUnknownOutcome(
                MeetingFlowStore.Slot.answerQuestion(question.id))
                ? nil : failure.userMessage
        } catch { notice = FormationFailure.generic.userMessage }
    }

    private func abandonReserve(_ question: MeetingQuestion) {
        abandoningReserve = nil
        guard !sharingPhoto.contains(question.id) else { return }
        notice = nil
        if flow.abandonAnswerMediaReserve(questionId: question.id) {
            // The attached photo will not be sent; the text
            // draft stays so it can be sent as-is or edited.
            pickedPhotos[question.id] = nil
            notice = tr("사진 답변을 포기했어요. 텍스트로 답변해 주세요.")
        } else {
            // Denied safely (e.g. an answer intent turned out
            // to be unfinished): refresh so the card shows
            // the retry the store actually allows.
            notice = tr("이전 답변의 결과를 먼저 확인해 주세요.")
            Task { await refresh() }
        }
    }

    private func answerWithPhoto(_ question: MeetingQuestion) async {
        guard let item = pickedPhotos[question.id],
              !sharingPhoto.contains(question.id) else { return }
        sharingPhoto.insert(question.id)
        defer { sharingPhoto.remove(question.id) }
        notice = nil
        do {
            guard let data = try await item.loadTransferable(type: Data.self),
                  let image = UIImage(data: data),
                  let png = image.pngData(), png.count <= 5 * 1024 * 1024
            else {
                notice = tr("사진을 불러오지 못했어요. 다른 사진으로 다시 시도해 주세요.")
                return
            }
            let service = store.answerMediaService
            // Reserve through the journal with the intent
            // retained: an unknown answer outcome retries
            // against the identical mediaRef instead of
            // minting a new one the journaled answer payload
            // can never match.
            let reservation = try await flow.reserveAnswerMedia(
                applicationId: applicationId, questionId: question.id,
                service: service)
            try await service.upload(
                AnswerMediaKey(applicationId: applicationId,
                               questionId: question.id,
                               mediaId: reservation.mediaId),
                pngData: png)
            let caption = (answerDrafts[question.id] ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            _ = try await flow.answerQuestion(
                applicationId: applicationId, questionId: question.id,
                kind: .dailyShare,
                body: caption.isEmpty ? nil : caption,
                mediaRef: reservation.mediaRef)
            flow.finishAnswerMediaReserve(questionId: question.id)
            pickedPhotos[question.id] = nil
            answerDrafts[question.id] = nil
        } catch FormationFlowError.payloadMismatch {
            notice = tr("이전 답변의 결과를 확인하지 못했어요. 같은 사진과 내용으로 다시 확인해 주세요.")
            await refresh()
        } catch let failure as FormationFailure {
            let answerUnknown = flow.hasUnknownOutcome(
                MeetingFlowStore.Slot.answerQuestion(question.id))
            if !answerUnknown, failure.isConfirmedRejection {
                // Answer definitively rejected: the retained
                // reserve ends so a fresh photo may reserve.
                flow.finishAnswerMediaReserve(questionId: question.id)
            }
            notice = answerUnknown ? nil : failure.userMessage
        } catch { notice = FormationFailure.generic.userMessage }
    }

    private func delete(_ question: MeetingQuestion) async {
        notice = nil
        deleting = nil
        do {
            _ = try await flow.deleteQuestion(
                applicationId: applicationId, questionId: question.id)
        } catch let failure as FormationFailure {
            notice = flow.hasUnknownOutcome(
                MeetingFlowStore.Slot.deleteQuestion(question.id))
                ? nil : failure.userMessage
            if failure.requiresRefresh { await refresh() }
        } catch { notice = FormationFailure.generic.userMessage }
    }

    private func deleteAnswer(_ question: MeetingQuestion) async {
        guard let answer = question.answer else { return }
        notice = nil
        deletingAnswer = nil
        do {
            _ = try await flow.deleteAnswer(
                applicationId: applicationId, answerId: answer.answerId)
        } catch let failure as FormationFailure {
            notice = flow.hasUnknownOutcome(
                MeetingFlowStore.Slot.deleteAnswer(answer.answerId))
                ? nil : failure.userMessage
            if failure.requiresRefresh { await refresh() }
        } catch { notice = FormationFailure.generic.userMessage }
    }
}

// MARK: - Chat

struct ServerChatView: View {
    @Bindable var store: FormationHomeStore
    let applicationId: UUID
    @State private var notice: String?
    @State private var draft = ""
    @State private var deleting: ChatMessage?
    @Environment(\.scenePhase) private var scenePhase

    private var flow: MeetingFlowStore { store.meetingFlow }
    private var section: MeetingFlowStore.Section<ChatList> {
        flow.chat(applicationId: applicationId)
    }

    var body: some View {
        FormationScreen(tone: .blue) {
            if let notice, section.value?.canSend != true { OnboardingCaption(text: notice, isWarning: true) }
            if let chat = section.value {
                if section.failure != nil {
                    failureRow { Task { await flow.refreshChat(applicationId: applicationId) } }
                }
                windowCard(chat)
                if chat.nextCursor != nil {
                    ServerAction(title: tr("이전 메시지 보기")) {
                        Task { await flow.loadMoreChat(applicationId: applicationId) }
                    }
                }
                if chat.messages.isEmpty {
                    ServerNotice {
                        Label(tr("아직 메시지가 없어요"),
                              systemImage: "bubble.left.and.bubble.right")
                    } description: {
                        Text(chat.canSend
                             ? tr("만남 장소를 정하는 첫 메시지를 보내 보세요.")
                             : tr("채팅이 열리면 여기에 메시지가 보여요."))
                    }
                }
                ForEach(chat.messages) { message in
                    messageRow(message)
                }
            } else if let failure = section.failure {
                failureView(failure: failure) {
                    Task { await flow.refreshChat(applicationId: applicationId) }
                }
            } else {
                ProgressView().tint(.white).frame(maxWidth: .infinity).padding(.vertical, 40)
                OnboardingCaption(text: tr("채팅을 불러오고 있어요"))
            }
        }
        // 글칸은 늘 화면 맨 아래에 있고, 말은 그 뒤로 지나간다.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if section.value?.canSend == true {
                VStack(spacing: 0) {
                    // 화면은 맨 아래에서 시작하므로, 못 보낸 까닭은 글칸 바로 위에 적는다.
                    if let notice {
                        OnboardingCaption(text: notice, isWarning: true)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                            .background(Tone.blue.plate, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                            .padding(.horizontal, VibePageMetrics.edge)
                    }
                    composer
                }
                .environment(\.vibe, .blue)
            }
        }
        .modifier(StartsAtEnd())
        .navigationTitle(tr("그룹 채팅"))
        .task { await flow.refreshChat(applicationId: applicationId) }
        .refreshable { await flow.refreshChat(applicationId: applicationId) }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task { await flow.refreshChat(applicationId: applicationId) }
            }
        }
        .confirmationDialog(tr("메시지를 삭제할까요?"),
                            isPresented: Binding(
                                get: { deleting != nil },
                                set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible) {
            Button(tr("삭제하기"), role: .destructive) {
                if let deleting { Task { await delete(deleting) } }
            }
            Button(tr("취소"), role: .cancel) { deleting = nil }
        } message: {
            Text(tr("삭제한 메시지는 모두에게 삭제된 메시지로 보여요."))
        }
        .announcesWarning(notice)
    }

    private func windowCard(_ chat: ChatList) -> some View {
        formationCard {
            VStack(alignment: .leading, spacing: 6) {
                Text(chat.canSend ? tr("채팅이 열려 있어요")
                     : chat.canRead ? tr("채팅이 종료됐어요")
                     : tr("채팅이 아직 열리지 않았어요"))
                    .font(.headline)
                if let opensAt = chat.opensAt, !chat.canSend, !chat.canRead {
                    Text(tr("\(PlanFormat.deadline(opensAt))에 열려요."))
                        .font(.footnote).foregroundStyle(.vibeSoft)
                }
                if let closesAt = chat.closesAt, chat.canSend {
                    Text(tr("\(PlanFormat.deadline(closesAt))까지 보낼 수 있어요."))
                        .font(.footnote).foregroundStyle(.vibeSoft)
                }
                if let readUntil = chat.readUntil, chat.canRead, !chat.canSend {
                    Text(tr("\(PlanFormat.deadline(readUntil))까지 지난 메시지를 볼 수 있어요."))
                        .font(.footnote).foregroundStyle(.vibeSoft)
                }
                Text(tr("연락처나 외부 연락을 유도하는 내용은 보낼 수 없어요."))
                    .font(.footnote).foregroundStyle(.vibeSoft)
            }
        }
    }

    private func messageRow(_ message: ChatMessage) -> some View {
        HStack {
            if message.isMine { Spacer(minLength: 40) }
            VStack(alignment: message.isMine ? .trailing : .leading, spacing: 3) {
                if !message.isMine {
                    Text(message.senderNickname)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.vibeSoft)
                }
                Text(message.body ?? tr("삭제된 메시지예요."))
                    .font(.body)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(message.isMine
                                ? AnyShapeStyle(.vibeInk)
                                : AnyShapeStyle(.vibeFaint),
                                in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .foregroundStyle(message.isMine ? AnyShapeStyle(.vibeDeep)
                                     : AnyShapeStyle(.primary))
                HStack(spacing: 12) {
                    Text(Calendar.current.isDateInToday(message.createdAt) ? message.createdAt.clockText : PlanFormat.deadline(message.createdAt))
                    if message.canDelete {
                        Button(tr("삭제하기")) { deleting = message }
                            .buttonStyle(ChatNoteStyle())
                            .disabled(flow.isBusy(MeetingFlowStore.Slot.deleteChat(message.id)))
                    }
                    if !message.isMine, !message.deleted, let slot = message.senderSlot {
                        NavigationLink(tr("신고하기")) {
                            MeetingReportView(
                                store: store, applicationId: applicationId,
                                targetSlot: slot,
                                targetNickname: message.senderNickname,
                                context: .chatMessage, contextRefId: message.id)
                        }
                        .buttonStyle(ChatNoteStyle())
                    }
                }
                .font(.caption).foregroundStyle(.vibeSoft)
            }
            if !message.isMine { Spacer(minLength: 40) }
        }
    }

    private func delete(_ message: ChatMessage) async {
        notice = nil
        deleting = nil
        do {
            _ = try await flow.deleteChat(
                applicationId: applicationId, messageId: message.id)
        } catch let failure as FormationFailure {
            notice = flow.hasUnknownOutcome(
                MeetingFlowStore.Slot.deleteChat(message.id))
                ? nil : failure.userMessage
            if failure.requiresRefresh {
                await flow.refreshChat(applicationId: applicationId)
            }
        } catch { notice = FormationFailure.generic.userMessage }
    }

    private var composer: some View {
        let slot = MeetingFlowStore.Slot.sendChat(applicationId), isUnsure = flow.hasUnknownOutcome(slot)
        let title = isUnsure ? tr("같은 메시지로 다시 확인") : tr("메시지 보내기")
        return VStack(alignment: .leading, spacing: 8) {
            // 보냈는지 모를 때는 화살표 하나로는 뜻이 전해지지 않아서 글로도 적는다.
            if isUnsure { Text(title).font(.footnote.weight(.semibold)).padding(.leading, 16) }
            HStack(alignment: .bottom, spacing: 8) {
                TextField(tr("메시지를 입력해 주세요"), text: $draft, prompt: Text(tr("메시지를 입력해 주세요")).foregroundStyle(.white.opacity(0.75)), axis: .vertical)
                    .lineLimit(1...5)
                    .accessibilityIdentifier("foundation-chat-input")
                    .padding(.horizontal, 18)
                    .padding(.vertical, 13)
                    .frame(minHeight: 48)
                    .onboardingGlass(in: RoundedRectangle(cornerRadius: 24, style: .continuous), selected: false)
                Button { Task { await send() } } label: {
                    Group {
                        if flow.isBusy(slot) { ProgressView().tint(.black) } else { Image(systemName: isUnsure ? "arrow.clockwise" : "arrow.up").font(.title3.weight(.bold)) }
                    }
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .foregroundStyle(.vibeDeep)
                    .frame(width: 48, height: 48)
                    .background(.vibeInk, in: Circle())
                }
                .buttonStyle(TapStyle(scale: 0.94, bounce: 0))
                .disabled(flow.isBusy(slot) || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityLabel(title)
                .accessibilityIdentifier("foundation-chat-send")
            }
        }
        .foregroundStyle(.white)
        .frame(maxWidth: 520)
        .padding(.horizontal, VibePageMetrics.edge)
        .padding(.vertical, 8)
    }

    private func send() async {
        notice = nil
        do {
            _ = try await flow.sendChat(applicationId: applicationId, body: draft)
            draft = ""
        } catch let failure as FormationFailure {
            notice = flow.hasUnknownOutcome(MeetingFlowStore.Slot.sendChat(applicationId))
                ? nil : failure.userMessage
        } catch { notice = FormationFailure.generic.userMessage }
    }
}

/// 말풍선 아래의 작은 글자 단추. 보이는 것은 작아도 누르는 자리는 44pt다.
struct ChatNoteStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.caption.weight(.semibold))
            .contentShape(Rectangle().inset(by: -14))
            .opacity(configuration.isPressed ? 0.6 : 1)
    }
}

/// 대화는 가장 최근 말에서 시작하고, 새 말이 오면 따라 내려간다. 말이 적을 때는 위에서부터 쌓인다.
struct StartsAtEnd: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content.defaultScrollAnchor(.bottom, for: .initialOffset).defaultScrollAnchor(.bottom, for: .sizeChanges)
        } else {
            content.defaultScrollAnchor(.bottom)
        }
    }
}

// MARK: - Attendance

struct ServerAttendanceView: View {
    @Bindable var store: FormationHomeStore
    let applicationId: UUID
    @State private var notice: String?
    @State private var locating = false
    @State private var disputeDraft = ""
    @State private var asksDispute = false
    @Environment(\.scenePhase) private var scenePhase

    private var flow: MeetingFlowStore { store.meetingFlow }
    private var section: MeetingFlowStore.Section<AttendanceStatus> {
        flow.attendance(applicationId: applicationId)
    }

    var body: some View {
        FormationScreen(tone: .green) {
            if let notice { OnboardingCaption(text: notice, isWarning: true) }
            ServerHead(word: poster("출석"), height: 104)
            if let attendance = section.value {
                if section.failure != nil {
                    failureRow {
                        Task { await flow.refreshAttendance(applicationId: applicationId) }
                    }
                }
                checkInCard(attendance)
                counterpartCard(attendance)
                if let settlement = attendance.settlement {
                    settlementCard(settlement, attendance: attendance)
                }
            } else if let failure = section.failure {
                failureView(failure: failure) {
                    Task { await flow.refreshAttendance(applicationId: applicationId) }
                }
            } else {
                ProgressView().tint(.white).frame(maxWidth: .infinity).padding(.vertical, 40)
                OnboardingCaption(text: tr("출석 상태를 불러오고 있어요"))
            }
        }
        .navigationTitle(tr("출석 확인"))
        .task { await flow.refreshAttendance(applicationId: applicationId) }
        .refreshable { await flow.refreshAttendance(applicationId: applicationId) }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task {
                    await flow.refreshAttendance(
                        applicationId: applicationId)
                }
            }
        }
        .confirmationDialog(tr("이의 제기를 보낼까요?"),
                            isPresented: $asksDispute,
                            titleVisibility: .visible) {
            Button(tr("이의 제기하기")) {
                Task { await fileDispute() }
            }
            Button(tr("돌아가기"), role: .cancel) {}
        } message: {
            Text(tr("운영팀이 출석 판정을 다시 확인해요. 확인이 끝나기 전에는 환불·몰수가 확정되지 않아요."))
        }
        .announcesWarning(notice)
    }

    // MARK: Settlement / dispute (S3-A, consume-only)

    private func settlementCard(_ settlement: SettlementProjection,
                                attendance: AttendanceStatus) -> some View {
        let slot = MeetingFlowStore.Slot.dispute(applicationId)
        return formationCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(tr("정산 · 이의 제기")).font(.headline)
                    Spacer(minLength: 0)
                    PlanStatusPill(
                        text: settlement.isClosed ? tr("정산 완료")
                            : settlement.isHeldForReview ? tr("확인 중")
                            : tr("진행 중"),
                        emphasized: settlement.isHeldForReview)
                }
                if settlement.isClosed {
                    Text(tr("정산이 마무리됐어요."))
                        .font(.subheadline).foregroundStyle(.vibeSoft)
                } else if settlement.isHeldForReview {
                    if attendance.myState == .disputed {
                        Text(tr("이의 제기가 접수돼 운영팀이 확인하고 있어요."))
                            .font(.subheadline).foregroundStyle(.vibeSoft)
                    } else if settlement.myObligationStatus == .held {
                        Text(tr("출석 판정 때문에 방지금이 보류 중이에요. 판정이 잘못됐다면 기한 안에 이의를 제기할 수 있어요."))
                            .font(.subheadline).foregroundStyle(.vibeSoft)
                    } else {
                        Text(tr("상대 측 출석 판정을 확인하고 있어요. 참석하신 분들의 환불은 먼저 진행돼요."))
                            .font(.subheadline).foregroundStyle(.vibeSoft)
                    }
                    if let deadline = settlement.disputeDeadlineAt {
                        Label(tr("이의 제기 기한 \(PlanFormat.deadline(deadline))"),
                              systemImage: "clock")
                            .font(.footnote)
                    }
                    if settlement.canFileDispute(now: Date())
                        || flow.hasUnknownOutcome(slot) {
                        ServerInput(tr("판정이 잘못됐다고 생각하는 이유 (선택)"),
                                  text: $disputeDraft, axis: .vertical)
                            .accessibilityIdentifier("foundation-attendance-dispute-input")
                            .serverField()
                        if flow.hasUnknownOutcome(slot) {
                            OnboardingCaption(
                                text: tr("이전 이의 제기의 결과를 확인하지 못했어요. 같은 내용으로 다시 확인해 주세요."),
                                isWarning: true)
                        }
                        OnboardingPrimaryButton(
                            title: flow.hasUnknownOutcome(slot)
                                ? tr("같은 내용으로 다시 확인")
                                : tr("이의 제기하기"),
                            isWide: true, showsArrow: false,
                            isBusy: flow.isBusy(slot)
                        ) {
                            asksDispute = true
                        }
                        .disabled(flow.isBusy(slot))
                        .accessibilityIdentifier("foundation-attendance-dispute-send")
                    } else if settlement.myObligationStatus == .held,
                              attendance.myState != .disputed {
                        Text(tr("이의 제기 기한이 지났어요. 운영팀 확인 결과는 정산 상태에 표시돼요."))
                            .font(.footnote).foregroundStyle(.vibeSoft)
                    }
                } else {
                    Text(tr("정산 절차가 진행 중이에요."))
                        .font(.subheadline).foregroundStyle(.vibeSoft)
                }
            }
        }
    }

    private func fileDispute() async {
        notice = nil
        do {
            _ = try await flow.fileDispute(
                applicationId: applicationId, statement: disputeDraft)
            disputeDraft = ""
            notice = tr("이의 제기가 접수됐어요. 운영팀 확인 후 정산 상태에 표시돼요.")
            Haptic.success()
        } catch let failure as FormationFailure {
            notice = flow.hasUnknownOutcome(
                MeetingFlowStore.Slot.dispute(applicationId))
                ? nil : failure.userMessage
            if failure.requiresRefresh {
                await flow.refreshAttendance(applicationId: applicationId)
            }
        } catch { notice = FormationFailure.generic.userMessage }
    }

    private func checkInCard(_ attendance: AttendanceStatus) -> some View {
        let slot = MeetingFlowStore.Slot.checkIn(applicationId)
        return formationCard {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(tr("내 출석")).font(.headline)
                    Spacer(minLength: 0)
                    PlanStatusPill(text: attendanceLabel(attendance.myState),
                                   emphasized: attendance.myState == .attended)
                }
                if let checkedInAt = attendance.myCheckedInAt {
                    Label(tr("\(PlanFormat.deadline(checkedInAt))에 체크인했어요"),
                          systemImage: "location.fill")
                        .font(.subheadline)
                } else {
                    Text(tr("만남 시작 30분 전부터 30분 후까지, 정한 장소에서 200m 안에서 체크인할 수 있어요. 위치는 체크인할 때만 확인하고 원본 좌표는 저장하지 않아요."))
                        .font(.footnote).foregroundStyle(.vibeSoft)
                    if let opens = attendance.checkInOpensAt,
                       let closes = attendance.checkInClosesAt {
                        Label(tr("\(PlanFormat.deadline(opens)) – \(PlanFormat.deadline(closes))"),
                              systemImage: "clock")
                            .font(.footnote)
                    }
                    if flow.hasUnknownOutcome(slot) {
                        OnboardingCaption(
                            text: tr("이전 체크인 결과를 확인하지 못했어요. 같은 요청으로 다시 확인해 주세요."),
                            isWarning: true)
                    }
                    OnboardingPrimaryButton(
                        title: flow.hasUnknownOutcome(slot)
                            ? tr("같은 요청으로 다시 확인") : tr("지금 위치로 체크인하기"),
                        isWide: true, showsArrow: false,
                        isBusy: locating || flow.isBusy(slot)
                    ) {
                        Task { await checkIn() }
                    }
                    .disabled(!attendance.canCheckIn || locating || flow.isBusy(slot))
                    .accessibilityIdentifier("foundation-attendance-checkin")
                    if !attendance.canCheckIn {
                        Text(tr("아직 체크인 시간이 아니거나 이미 종료됐어요."))
                            .font(.footnote).foregroundStyle(.vibeSoft)
                    }
                }
            }
        }
    }

    private func counterpartCard(_ attendance: AttendanceStatus) -> some View {
        formationCard {
            VStack(alignment: .leading, spacing: 10) {
                Text(tr("상대 팀 출석 확인")).font(.headline)
                Text(tr("상대 팀원이 실제로 왔는지 확인해 주세요. 확인만으로 환불·몰수가 확정되지는 않아요."))
                    .font(.footnote).foregroundStyle(.vibeSoft)
                ForEach(attendance.counterparts) { counterpart in
                    let slot = MeetingFlowStore.Slot.confirm(
                        applicationId, slot: counterpart.slot)
                    let unknown = flow.hasUnknownOutcome(slot)
                    let pendingChoice = flow.pendingConfirmChoice(
                        applicationId: applicationId,
                        slot: counterpart.slot)
                        ?? counterpart.myConfirmation
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(counterpart.nickname).font(.subheadline.weight(.semibold))
                            Spacer(minLength: 0)
                            Text(attendanceLabel(counterpart.state))
                                .font(.footnote).foregroundStyle(.vibeSoft)
                        }
                        HStack(spacing: VibePageMetrics.gap) {
                            ServerAction(title: counterpart.myConfirmation == true
                                           ? tr("왔어요 ✓") : tr("왔어요"),
                                         kind: counterpart.myConfirmation == true ? .main : .side) {
                                Task { await confirm(counterpart, attended: true) }
                            }
                            .disabled(flow.isBusy(slot)
                                      || (unknown
                                          && pendingChoice == false))
                            .accessibilityIdentifier("foundation-attendance-confirm-attended")
                            ServerAction(title: counterpart.myConfirmation == false
                                           ? tr("안 왔어요 ✓") : tr("안 왔어요"),
                                         kind: counterpart.myConfirmation == false ? .main : .side) {
                                Task { await confirm(counterpart, attended: false) }
                            }
                            .disabled(flow.isBusy(slot)
                                      || (unknown
                                          && pendingChoice == true))
                            .accessibilityIdentifier("foundation-attendance-confirm-absent")
                        }
                        if unknown {
                            OnboardingCaption(
                                text: tr("이전 확인의 결과를 확인하지 못했어요. 같은 선택으로 다시 확인해 주세요."),
                                isWarning: true)
                        }
                    }
                }
            }
        }
    }

    private func attendanceLabel(_ state: AttendanceState) -> String {
        switch state {
        case .pending: tr("확인 전")
        case .attended: tr("참석")
        case .absentExcused: tr("불참 · 사유 인정")
        case .absentFault: tr("불참")
        case .disputed: tr("확인 중")
        case .unknown: tr("확인 중")
        }
    }

    private func checkIn() async {
        notice = nil
        locating = true
        defer { locating = false }
        do {
            let fresh = try await MeetingLocationProvider.currentCoordinate()
            let coordinate = flow.checkInCoordinate(
                applicationId: applicationId, fresh: fresh)
            let result = try await flow.checkIn(
                applicationId: applicationId, coordinate: coordinate)
            notice = switch result {
            case .accepted: nil
            case .inconclusive:
                tr("위치 정확도가 낮아 판정하지 못했어요. 상대 확인으로 출석을 확인할 수 있어요.")
            case .outsideWindow: tr("체크인 시간이 아니에요.")
            case .tooFar: tr("정한 장소에서 200m보다 멀리 있어요.")
            case .unknown: tr("체크인 결과를 확인하고 있어요.")
            }
            if result == .accepted { Haptic.success() }
        } catch let failure as FormationFailure {
            notice = flow.hasUnknownOutcome(MeetingFlowStore.Slot.checkIn(applicationId))
                ? nil : failure.userMessage
        } catch MeetingLocationError.denied {
            notice = tr("위치 권한이 필요해요. 설정에서 위치를 허용해 주세요.")
        } catch {
            notice = tr("위치를 확인하지 못했어요. 다시 시도해 주세요.")
        }
    }

    private func confirm(_ counterpart: CounterpartAttendance,
                         attended: Bool) async {
        notice = nil
        do {
            _ = try await flow.confirmCounterpart(
                applicationId: applicationId, slot: counterpart.slot,
                attended: attended)
        } catch FormationFlowError.payloadMismatch {
            notice = tr("이전 확인과 같은 선택으로 다시 확인해 주세요.")
        } catch let failure as FormationFailure {
            // Retry rejection is not a confirmed failure of
            // the original confirmation; keep the banner.
            notice = flow.hasUnknownOutcome(
                MeetingFlowStore.Slot.confirm(
                    applicationId, slot: counterpart.slot))
                ? nil : failure.userMessage
        } catch { notice = FormationFailure.generic.userMessage }
    }
}

// MARK: - Shared failure view

private func failureView(failure: FormationFailure,
                         retry: @escaping () -> Void) -> some View {
    ServerNotice {
        Label(tr("불러오지 못했어요"), systemImage: "wifi.exclamationmark")
    } description: {
        // Permission/state failures (restricted account,
        // forbidden, gone) keep their own copy instead of
        // reading as a connection problem.
        Text(failure == .unknownOutcome || failure == .generic
             ? tr("연결을 확인하고 다시 시도해 주세요.")
             : failure.userMessage)
    } actions: {
        Button(tr("다시 시도")) { retry() }
            .buttonStyle(ServerPill())
    }
}

// MARK: - Meeting-context report (S3-A, meeting_report)

/// Reports an opponent member in this Meeting's context.
/// The target is addressed by slot only; the server
/// validates the context linkage. "other" requires detail.
struct MeetingReportView: View {
    @Bindable var store: FormationHomeStore
    let applicationId: UUID
    var targetSlot: String? = nil
    var targetNickname: String? = nil
    let context: MeetingReportContext
    let contextRefId: UUID?
    var isReunion = false

    @State private var notice: String?
    @State private var selectedSlot: String?
    @State private var reason: FormationReportReason = .rude
    @State private var statement = ""
    @State private var submitted = false
    @Environment(\.dismiss) private var dismiss

    private var flow: MeetingFlowStore { store.meetingFlow }
    private var opponents: [DiscoveryMember] {
        store.planFlow.applicationDetails[applicationId]?.opponentMembers ?? []
    }
    /// Report targets: Application opponent members while the
    /// relation is live; after it ends (cancelled/completed)
    /// the Application projection drops opponent members, so
    /// fall back to the Meeting participants projection,
    /// which keeps opponent slots for exactly this surface.
    private struct ReportTarget: Identifiable {
        let slot: String
        let nickname: String
        var id: String { slot }
    }
    private var reportTargets: [ReportTarget] {
        let live = opponents.compactMap { member in
            member.slot.map {
                ReportTarget(slot: $0, nickname: member.nickname)
            }
        }
        if !live.isEmpty { return live }
        return (flow.detail(applicationId: applicationId).value?
            .participants ?? []).compactMap { participant in
            participant.slot.map {
                ReportTarget(
                    slot: $0,
                    nickname: participant.nickname ?? tr("상대 팀원"))
            }
        }
    }

    private var effectiveSlot: String? { targetSlot ?? selectedSlot }

    var body: some View {
        FormationScreen(tone: .wine) {
            if let notice { OnboardingCaption(text: notice, isWarning: true) }
            ServerHead(word: poster("신고"), height: 92)
            if submitted {
                formationCard {
                    VStack(alignment: .leading, spacing: 8) {
                        Label(tr("신고가 접수됐어요"),
                              systemImage: "checkmark.circle.fill")
                            .font(.headline)
                        Text(tr("운영팀이 확인해요. 신고 내용은 상대에게 공개되지 않아요."))
                            .font(.subheadline).foregroundStyle(.vibeSoft)
                        ServerAction(title: tr("돌아가기")) {
                            dismiss()
                        }
                    }
                }
            } else {
                formationCard {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(contextTitle).font(.headline)
                        if targetSlot == nil {
                            if !reportTargets.isEmpty {
                                Picker(tr("신고 대상"), selection: $selectedSlot) {
                                    ForEach(reportTargets) { target in
                                        Text(target.nickname).tag(Optional(target.slot))
                                    }
                                }
                                .pickerStyle(.segmented)
                            } else {
                                Text(tr("신고할 상대 팀원을 확인할 수 없어요."))
                                    .font(.footnote).foregroundStyle(.vibeSoft)
                                ServerAction(title: tr("다시 시도")) { Task { await refreshTargets() } }
                            }
                        } else if let targetNickname {
                            Text(tr("\(targetNickname)님을 신고해요."))
                                .font(.subheadline).foregroundStyle(.vibeSoft)
                        }
                        Picker(tr("신고 사유"), selection: $reason) {
                            ForEach(FormationReportReason.allCases, id: \.self) { value in
                                Text(value.label).tag(value)
                            }
                        }
                        .pickerStyle(.menu)
                        ServerInput(reason == .other
                                  ? tr("어떤 일이 있었는지 적어 주세요 (필수)")
                                  : tr("어떤 일이 있었는지 적어 주세요 (선택)"),
                                  text: $statement, axis: .vertical)
                            .serverField()
                        if statement.trimmingCharacters(in: .whitespacesAndNewlines).count > 2000 {
                            OnboardingCaption(text: tr("신고 내용은 2,000자까지 입력할 수 있어요."), isWarning: true)
                        }
                        if let slot = effectiveSlot {
                            let reportSlot = MeetingFlowStore.Slot.report(
                                applicationId, slot: slot,
                                context: context, contextRefId: contextRefId)
                            if flow.hasUnknownOutcome(reportSlot) {
                                OnboardingCaption(
                                    text: tr("이전 신고의 결과를 확인하지 못했어요. 같은 내용으로 다시 확인해 주세요."),
                                    isWarning: true)
                            }
                            OnboardingPrimaryButton(
                                title: flow.hasUnknownOutcome(reportSlot)
                                    ? tr("같은 내용으로 다시 확인")
                                    : tr("신고하기"),
                                isWide: true, showsArrow: false,
                                isBusy: flow.isBusy(reportSlot)
                            ) {
                                Task { await submit(slot: slot) }
                            }
                            .disabled(flow.isBusy(reportSlot)
                                      || !FormationReportValidation.isSubmittable(
                                          reason: reason, statement: statement))
                        }
                        Text(tr("신고 내용은 상대에게 공개되지 않아요."))
                            .font(.footnote).foregroundStyle(.vibeSoft)
                    }
                }
            }
        }
        .navigationTitle(tr("신고하기"))
        .task { await refreshTargets() }
        .announcesWarning(notice)
    }

    private func refreshTargets() async {
        if !isReunion { await store.planFlow.refreshApplication(id: applicationId) }
        await flow.refreshMeetingDetail(applicationId: applicationId)
        if selectedSlot == nil { selectedSlot = reportTargets.first?.slot }
    }

    private var contextTitle: String {
        switch context {
        case .question: tr("질문을 신고해요")
        case .answer: tr("답변을 신고해요")
        case .chatMessage: tr("메시지를 신고해요")
        case .meeting: tr("미팅 상대의 언행이나 안전 문제를 신고해요")
        }
    }

    private func submit(slot: String) async {
        notice = nil
        do {
            _ = try await flow.report(
                applicationId: applicationId, targetSlot: slot,
                reason: reason, context: context,
                contextRefId: contextRefId, statement: statement)
            submitted = true
            Haptic.success()
        } catch let failure as FormationFailure {
            notice = flow.hasUnknownOutcome(
                MeetingFlowStore.Slot.report(
                    applicationId, slot: slot, context: context,
                    contextRefId: contextRefId))
                ? nil : failure.userMessage
        } catch { notice = FormationFailure.generic.userMessage }
    }
}

// MARK: - One-shot location

enum MeetingLocationError: Error {
    case denied, unavailable
}

/// Single check-in fix only: no tracking, no persistence.
/// The coordinate is handed to the store for one RPC and
/// then dropped (unknown-outcome retry keeps it in memory
/// for the session, journal stores only a digest).
@MainActor
final class MeetingLocationProvider: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var continuation: CheckedContinuation<CheckInCoordinate, Error>?

    static func currentCoordinate() async throws -> CheckInCoordinate {
        let provider = MeetingLocationProvider()
        return try await provider.request()
    }

    private func request() async throws -> CheckInCoordinate {
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters
        switch manager.authorizationStatus {
        case .denied, .restricted:
            throw MeetingLocationError.denied
        case .notDetermined:
            manager.requestWhenInUseAuthorization()
        default:
            break
        }
        return try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            manager.requestLocation()
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        switch manager.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways:
            if continuation != nil { manager.requestLocation() }
        case .denied, .restricted:
            resume(throwing: MeetingLocationError.denied)
        default:
            break
        }
    }

    func locationManager(_ manager: CLLocationManager,
                         didUpdateLocations locations: [CLLocation]) {
        guard let location = locations.last else {
            resume(throwing: MeetingLocationError.unavailable)
            return
        }
        resume(returning: CheckInCoordinate(
            latitude: location.coordinate.latitude,
            longitude: location.coordinate.longitude,
            accuracyMeters: max(location.horizontalAccuracy, 0)))
    }

    func locationManager(_ manager: CLLocationManager,
                         didFailWithError error: Error) {
        if (error as? CLError)?.code == .denied {
            resume(throwing: MeetingLocationError.denied)
        } else {
            resume(throwing: MeetingLocationError.unavailable)
        }
    }

    private func resume(returning value: CheckInCoordinate) {
        continuation?.resume(returning: value)
        continuation = nil
    }
    private func resume(throwing error: Error) {
        continuation?.resume(throwing: error)
        continuation = nil
    }
}
