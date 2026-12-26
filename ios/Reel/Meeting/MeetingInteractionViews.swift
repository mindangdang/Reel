import CoreLocation
import SwiftUI

// S2-E question/answer, temporary group chat and attendance
// screens (proposed .025 contract, handoff 15). Owner
// approvals rendered here: question deletion does not
// restore quota, answers cannot be edited, chat is readable
// for 7 days after closing, attendance check-in is
// startsAt-30m..+30m within 200m. All windows and quotas are
// server projections; the client clock only formats them.

// MARK: - Questions

struct ServerQuestionListView: View {
    @Bindable var store: FormationHomeStore
    let applicationId: UUID
    @State private var notice: String?
    @State private var recipientSlot: String?
    @State private var draft = ""
    @State private var answerDrafts: [UUID: String] = [:]
    @State private var deleting: MeetingQuestion?

    private var flow: MeetingFlowStore { store.meetingFlow }
    private var section: MeetingFlowStore.Section<QuestionList> {
        flow.questionList(applicationId: applicationId)
    }
    private var opponents: [DiscoveryMember] {
        store.planFlow.applicationDetails[applicationId]?.opponentMembers ?? []
    }

    var body: some View {
        FormationScreen {
            if let notice { OnboardingCaption(text: notice, isWarning: true) }
            if let list = section.value {
                if section.failure != nil {
                    failureRow { Task { await refresh() } }
                }
                quotaCard(list)
                if list.questions.isEmpty {
                    ContentUnavailableView {
                        Label(tr("아직 질문이 없어요"), systemImage: "questionmark.bubble")
                    } description: {
                        Text(tr("궁금한 점을 상대 팀원에게 직접 물어보세요."))
                    }
                }
                ForEach(list.questions) { question in
                    questionCard(question)
                }
                if list.canSend { composeCard(list) }
            } else if section.failure != nil {
                failureView { Task { await refresh() } }
            } else {
                ProgressView().frame(maxWidth: .infinity).padding(.vertical, 40)
                OnboardingCaption(text: tr("질문을 불러오고 있어요"))
            }
        }
        .navigationTitle(tr("질문과 답변"))
        .task { await refresh() }
        .refreshable { await refresh() }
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
        .announcesWarning(notice)
    }

    private func refresh() async {
        await flow.refreshQuestions(applicationId: applicationId)
        await store.planFlow.refreshApplication(id: applicationId)
        if recipientSlot == nil {
            recipientSlot = opponents.first { $0.slot != nil }?.slot
        }
    }

    private func quotaCard(_ list: QuestionList) -> some View {
        formationCard {
            VStack(alignment: .leading, spacing: 6) {
                Text(tr("남은 질문 \(list.quotaRemaining)개")).font(.headline)
                Text(tr("개인당 미팅마다 \(list.quotaLimit)개까지 보낼 수 있어요. 질문과 답변은 당사자만 볼 수 있고, 답변은 한 번만 보낼 수 있어요."))
                    .font(.footnote).foregroundStyle(.secondary)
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
                        .font(.body).foregroundStyle(.secondary)
                }
                if let answer = question.answer {
                    Divider()
                    Text(tr("답변")).font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                    if let body = answer.body {
                        Text(body).font(.body)
                    } else {
                        Text(tr("삭제된 답변이에요."))
                            .font(.body).foregroundStyle(.secondary)
                    }
                } else if question.canAnswer {
                    TextField(tr("답변을 입력해 주세요. 보낸 뒤에는 수정할 수 없어요."),
                              text: answerBinding(question.id), axis: .vertical)
                        .textFieldStyle(.roundedBorder)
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
                              || (answerDrafts[question.id] ?? "")
                                  .trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                if question.canDelete {
                    WaitAction(symbol: "", title: tr("질문 삭제하기")) {
                        deleting = question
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
                        .font(.footnote).foregroundStyle(.secondary)
                } else if opponents.contains(where: { $0.slot != nil }) {
                    Picker(tr("받는 사람"), selection: $recipientSlot) {
                        ForEach(opponents.filter { $0.slot != nil }) { member in
                            Text(member.nickname).tag(member.slot)
                        }
                    }
                    .pickerStyle(.segmented)
                    TextField(tr("궁금한 점을 입력해 주세요"),
                              text: $draft, axis: .vertical)
                        .textFieldStyle(.roundedBorder)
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
                    Text(tr("연락처나 외부 연락을 유도하는 내용은 보낼 수 없어요."))
                        .font(.footnote).foregroundStyle(.secondary)
                } else {
                    Text(tr("상대 팀 정보를 확인하고 있어요."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func send() async {
        guard let recipientSlot else { return }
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

    private func delete(_ question: MeetingQuestion) async {
        notice = nil
        deleting = nil
        do {
            _ = try await flow.deleteQuestion(
                applicationId: applicationId, questionId: question.id)
        } catch let failure as FormationFailure {
            notice = failure.userMessage
        } catch { notice = FormationFailure.generic.userMessage }
    }
}

// MARK: - Chat

struct ServerChatView: View {
    @Bindable var store: FormationHomeStore
    let applicationId: UUID
    @State private var notice: String?
    @State private var draft = ""

    private var flow: MeetingFlowStore { store.meetingFlow }
    private var section: MeetingFlowStore.Section<ChatList> {
        flow.chat(applicationId: applicationId)
    }

    var body: some View {
        FormationScreen {
            if let notice { OnboardingCaption(text: notice, isWarning: true) }
            if let chat = section.value {
                if section.failure != nil {
                    failureRow { Task { await flow.refreshChat(applicationId: applicationId) } }
                }
                windowCard(chat)
                if chat.nextCursor != nil {
                    WaitAction(symbol: "", title: tr("이전 메시지 보기")) {
                        Task { await flow.loadMoreChat(applicationId: applicationId) }
                    }
                }
                if chat.messages.isEmpty {
                    ContentUnavailableView {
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
                if chat.canSend { composeCard }
            } else if section.failure != nil {
                failureView { Task { await flow.refreshChat(applicationId: applicationId) } }
            } else {
                ProgressView().frame(maxWidth: .infinity).padding(.vertical, 40)
                OnboardingCaption(text: tr("채팅을 불러오고 있어요"))
            }
        }
        .navigationTitle(tr("그룹 채팅"))
        .task { await flow.refreshChat(applicationId: applicationId) }
        .refreshable { await flow.refreshChat(applicationId: applicationId) }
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
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if let closesAt = chat.closesAt, chat.canSend {
                    Text(tr("\(PlanFormat.deadline(closesAt))까지 보낼 수 있어요."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                if let readUntil = chat.readUntil, chat.canRead, !chat.canSend {
                    Text(tr("\(PlanFormat.deadline(readUntil))까지 지난 메시지를 볼 수 있어요."))
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Text(tr("연락처나 외부 연락을 유도하는 내용은 보낼 수 없어요."))
                    .font(.footnote).foregroundStyle(.secondary)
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
                        .foregroundStyle(.secondary)
                }
                Text(message.body ?? tr("삭제된 메시지예요."))
                    .font(.body)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(message.isMine
                                ? AnyShapeStyle(ReelBrand.accent)
                                : AnyShapeStyle(Color.primary.opacity(0.06)),
                                in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .foregroundStyle(message.isMine ? AnyShapeStyle(.white)
                                     : AnyShapeStyle(.primary))
                Text(PlanFormat.deadline(message.createdAt))
                    .font(.caption2).foregroundStyle(.secondary)
            }
            if !message.isMine { Spacer(minLength: 40) }
        }
        .accessibilityElement(children: .combine)
    }

    private var composeCard: some View {
        let slot = MeetingFlowStore.Slot.sendChat(applicationId)
        return formationCard {
            VStack(alignment: .leading, spacing: 10) {
                TextField(tr("메시지를 입력해 주세요"), text: $draft, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                OnboardingPrimaryButton(
                    title: flow.hasUnknownOutcome(slot)
                        ? tr("같은 메시지로 다시 확인") : tr("메시지 보내기"),
                    isWide: true, showsArrow: false,
                    isBusy: flow.isBusy(slot)
                ) {
                    Task { await send() }
                }
                .disabled(flow.isBusy(slot)
                          || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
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

// MARK: - Attendance

struct ServerAttendanceView: View {
    @Bindable var store: FormationHomeStore
    let applicationId: UUID
    @State private var notice: String?
    @State private var locating = false

    private var flow: MeetingFlowStore { store.meetingFlow }
    private var section: MeetingFlowStore.Section<AttendanceStatus> {
        flow.attendance(applicationId: applicationId)
    }

    var body: some View {
        FormationScreen {
            if let notice { OnboardingCaption(text: notice, isWarning: true) }
            if let attendance = section.value {
                if section.failure != nil {
                    failureRow {
                        Task { await flow.refreshAttendance(applicationId: applicationId) }
                    }
                }
                checkInCard(attendance)
                counterpartCard(attendance)
            } else if section.failure != nil {
                failureView {
                    Task { await flow.refreshAttendance(applicationId: applicationId) }
                }
            } else {
                ProgressView().frame(maxWidth: .infinity).padding(.vertical, 40)
                OnboardingCaption(text: tr("출석 상태를 불러오고 있어요"))
            }
        }
        .navigationTitle(tr("출석 확인"))
        .task { await flow.refreshAttendance(applicationId: applicationId) }
        .refreshable { await flow.refreshAttendance(applicationId: applicationId) }
        .announcesWarning(notice)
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
                        .font(.footnote).foregroundStyle(.secondary)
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
                    if !attendance.canCheckIn {
                        Text(tr("아직 체크인 시간이 아니거나 이미 종료됐어요."))
                            .font(.footnote).foregroundStyle(.secondary)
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
                    .font(.footnote).foregroundStyle(.secondary)
                ForEach(attendance.counterparts) { counterpart in
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(counterpart.nickname).font(.subheadline.weight(.semibold))
                            Text(attendanceLabel(counterpart.state))
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        WaitAction(symbol: "",
                                   title: counterpart.myConfirmation == true
                                       ? tr("왔어요 ✓") : tr("왔어요")) {
                            Task { await confirm(counterpart, attended: true) }
                        }
                        WaitAction(symbol: "",
                                   title: counterpart.myConfirmation == false
                                       ? tr("안 왔어요 ✓") : tr("안 왔어요")) {
                            Task { await confirm(counterpart, attended: false) }
                        }
                    }
                    .accessibilityElement(children: .combine)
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
        } catch let failure as FormationFailure {
            notice = failure.userMessage
        } catch { notice = FormationFailure.generic.userMessage }
    }
}

// MARK: - Shared failure view

private func failureView(retry: @escaping () -> Void) -> some View {
    ContentUnavailableView {
        Label(tr("불러오지 못했어요"), systemImage: "wifi.exclamationmark")
    } description: {
        Text(tr("연결을 확인하고 다시 시도해 주세요."))
    } actions: {
        Button(tr("다시 시도")) { retry() }
            .buttonStyle(.bordered)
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
