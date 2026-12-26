import Foundation
import Observation

// S2-E store: payment, questions, chat, attendance and
// refund/settlement projections for one Meeting
// (applicationId).
//
// Same discipline as PlanFlowStore:
// - server projection is authoritative; no optimistic
//   payment/question/chat/attendance success
// - every mutation goes through the shared journal runner
//   (account-namespaced, survives logout, never auto
//   re-executed) with a canonical payload, so an unknown
//   outcome keeps the original idempotency key and only an
//   explicit same-payload retry ends the intent
// - reads are guarded by the home session generation plus a
//   per-resource sequence, so a stale response (logout,
//   account switch, superseded refresh) never applies
// - partial failure keeps the last good projection visible
//   with a failure marker instead of fabricating empty data

@MainActor
@Observable
final class MeetingFlowStore {
    struct Section<Value: Sendable>: Sendable {
        var value: Value?
        var failure: FormationFailure?
        var isLoading = false
    }

    enum Slot {
        static func pay(_ applicationId: UUID) -> String {
            "payment_intent_create:\(applicationId.uuidString)"
        }
        static func cancel(_ applicationId: UUID) -> String {
            "payment_cancel:\(applicationId.uuidString)"
        }
        static func sendQuestion(_ applicationId: UUID, slot: String) -> String {
            "question_send:\(applicationId.uuidString):\(slot)"
        }
        static func answerQuestion(_ questionId: UUID) -> String {
            "question_answer:\(questionId.uuidString)"
        }
        static func deleteQuestion(_ questionId: UUID) -> String {
            "question_delete:\(questionId.uuidString)"
        }
        static func sendChat(_ applicationId: UUID) -> String {
            "chat_send:\(applicationId.uuidString)"
        }
        static func checkIn(_ applicationId: UUID) -> String {
            "attendance_checkin:\(applicationId.uuidString)"
        }
        static func confirm(_ applicationId: UUID, slot: String) -> String {
            "attendance_confirm_counterpart:\(applicationId.uuidString):\(slot)"
        }
    }

    private let runner: FormationMutationRunner
    private let defaults: UserDefaults
    private let service: any MeetingService
    private let generation: @MainActor () -> UUID

    private(set) var payments: [UUID: Section<PaymentStatus>] = [:]
    private(set) var questionLists: [UUID: Section<QuestionList>] = [:]
    private(set) var chats: [UUID: Section<ChatList>] = [:]
    private(set) var attendances: [UUID: Section<AttendanceStatus>] = [:]

    private var busySlots: [String: Int] = [:]
    private var unknownSlots: Set<String> = []
    private var sequences: [String: Int] = [:]
    /// Coordinate captured for an unfinished check-in intent,
    /// in memory only, so an explicit retry in this session
    /// replays the identical payload. Never persisted; the
    /// journal holds only its HMAC digest.
    private var pendingCheckIn: [UUID: CheckInCoordinate] = [:]

    init(runner: FormationMutationRunner, defaults: UserDefaults,
         service: any MeetingService,
         generation: @escaping @MainActor () -> UUID) {
        self.runner = runner
        self.defaults = defaults
        self.service = service
        self.generation = generation
        syncUnknownSlots()
    }

    func isBusy(_ slot: String) -> Bool { (busySlots[slot] ?? 0) > 0 }
    func hasUnknownOutcome(_ slot: String) -> Bool { unknownSlots.contains(slot) }

    func purge() {
        payments = [:]
        questionLists = [:]
        chats = [:]
        attendances = [:]
        pendingCheckIn = [:]
        sequences = sequences.mapValues { $0 + 1 }
        syncUnknownSlots()
    }

    private func syncUnknownSlots() {
        unknownSlots = runner.mutations.unknownOutcomeSlots
    }

    // MARK: Canonical mutation payloads

    private struct IdPayload: Encodable {
        let applicationId: String
        var slot: String? = nil
        var questionId: String? = nil
        var body: String? = nil
        var attended: Bool? = nil
        var latitude: Double? = nil
        var longitude: Double? = nil
        var accuracyMeters: Double? = nil
    }

    private func run<Value: Sendable>(
        slot: String,
        payload: IdPayload,
        operation: @escaping @Sendable (any MeetingService, UUID) async throws -> Value
    ) async throws -> Value {
        let journal = MutationJournal(defaults: defaults, account: runner.accountId)
        if journal.pendingSlots().contains(slot),
           (try? journal.matches(slot, payload)) != true {
            throw FormationFlowError.payloadMismatch
        }
        busySlots[slot, default: 0] += 1
        defer {
            busySlots[slot, default: 1] -= 1
            if busySlots[slot] == 0 { busySlots[slot] = nil }
            syncUnknownSlots()
        }
        let epoch = generation()
        let service = self.service
        return try await runner.performMutation(
            slot: slot, payload: payload,
            isEpochCurrent: { [generation = self.generation] in generation() == epoch }
        ) { key in
            try await operation(service, key)
        }
    }

    // MARK: Reads

    private func nextSequence(_ key: String) -> Int {
        let value = (sequences[key] ?? 0) + 1
        sequences[key] = value
        return value
    }
    private func isCurrent(_ key: String, _ sequence: Int, _ epoch: UUID) -> Bool {
        generation() == epoch && sequences[key] == sequence
    }

    func payment(applicationId: UUID) -> Section<PaymentStatus> {
        payments[applicationId] ?? Section()
    }
    func refreshPayment(applicationId: UUID) async {
        let key = "payment:\(applicationId)"
        let epoch = generation()
        let sequence = nextSequence(key)
        var section = payments[applicationId] ?? Section()
        section.isLoading = true
        payments[applicationId] = section
        do {
            let value = try await service.paymentStatus(applicationId: applicationId)
            guard isCurrent(key, sequence, epoch) else { return }
            payments[applicationId] = Section(value: value)
        } catch {
            guard isCurrent(key, sequence, epoch) else { return }
            var failed = payments[applicationId] ?? Section()
            failed.failure = FormationFailure(error)
            failed.isLoading = false
            payments[applicationId] = failed
        }
    }

    func questionList(applicationId: UUID) -> Section<QuestionList> {
        questionLists[applicationId] ?? Section()
    }
    func refreshQuestions(applicationId: UUID) async {
        let key = "questions:\(applicationId)"
        let epoch = generation()
        let sequence = nextSequence(key)
        var section = questionLists[applicationId] ?? Section()
        section.isLoading = true
        questionLists[applicationId] = section
        do {
            let value = try await service.questions(applicationId: applicationId)
            guard isCurrent(key, sequence, epoch) else { return }
            questionLists[applicationId] = Section(value: value)
        } catch {
            guard isCurrent(key, sequence, epoch) else { return }
            var failed = questionLists[applicationId] ?? Section()
            failed.failure = FormationFailure(error)
            failed.isLoading = false
            questionLists[applicationId] = failed
        }
    }

    func chat(applicationId: UUID) -> Section<ChatList> {
        chats[applicationId] ?? Section()
    }
    func refreshChat(applicationId: UUID) async {
        let key = "chat:\(applicationId)"
        let epoch = generation()
        let sequence = nextSequence(key)
        var section = chats[applicationId] ?? Section()
        section.isLoading = true
        chats[applicationId] = section
        do {
            let value = try await service.chat(applicationId: applicationId, cursor: nil)
            guard isCurrent(key, sequence, epoch) else { return }
            chats[applicationId] = Section(value: Self.sortedChat(value))
        } catch {
            guard isCurrent(key, sequence, epoch) else { return }
            var failed = chats[applicationId] ?? Section()
            failed.failure = FormationFailure(error)
            failed.isLoading = false
            chats[applicationId] = failed
        }
    }
    func loadMoreChat(applicationId: UUID) async {
        guard let current = chats[applicationId]?.value,
              let cursor = current.nextCursor else { return }
        let key = "chat:\(applicationId)"
        let epoch = generation()
        let sequence = nextSequence(key)
        do {
            let page = try await service.chat(applicationId: applicationId, cursor: cursor)
            guard isCurrent(key, sequence, epoch),
                  var merged = chats[applicationId]?.value else { return }
            var seen = Set(merged.messages.map(\.id))
            merged.messages += page.messages.filter { seen.insert($0.id).inserted }
            merged.nextCursor = page.nextCursor
            merged.canSend = page.canSend
            merged.canRead = page.canRead
            chats[applicationId] = Section(value: Self.sortedChat(merged))
        } catch {
            guard isCurrent(key, sequence, epoch) else { return }
            var failed = chats[applicationId] ?? Section()
            failed.failure = FormationFailure(error)
            failed.isLoading = false
            chats[applicationId] = failed
        }
    }
    private static func sortedChat(_ chat: ChatList) -> ChatList {
        var chat = chat
        chat.messages.sort { $0.createdAt < $1.createdAt }
        return chat
    }

    func attendance(applicationId: UUID) -> Section<AttendanceStatus> {
        attendances[applicationId] ?? Section()
    }
    func refreshAttendance(applicationId: UUID) async {
        let key = "attendance:\(applicationId)"
        let epoch = generation()
        let sequence = nextSequence(key)
        var section = attendances[applicationId] ?? Section()
        section.isLoading = true
        attendances[applicationId] = section
        do {
            let value = try await service.attendance(applicationId: applicationId)
            guard isCurrent(key, sequence, epoch) else { return }
            attendances[applicationId] = Section(value: value)
            // Server proof the check-in landed reconciles an
            // unfinished intent without a re-dispatch (the
            // coordinate payload can no longer be reproduced
            // after relaunch). Projection alone never
            // reconciles any other slot.
            if value.myCheckedInAt != nil,
               hasUnknownOutcome(Slot.checkIn(applicationId)) {
                runner.reconcileIntent(slot: Slot.checkIn(applicationId))
                pendingCheckIn[applicationId] = nil
                syncUnknownSlots()
            }
        } catch {
            guard isCurrent(key, sequence, epoch) else { return }
            var failed = attendances[applicationId] ?? Section()
            failed.failure = FormationFailure(error)
            failed.isLoading = false
            attendances[applicationId] = failed
        }
    }

    // MARK: Payment mutations

    /// Creates the payment intent only. A created intent is
    /// not a paid obligation and never presented as success;
    /// the refreshed payment_status projection decides.
    @discardableResult
    func pay(applicationId: UUID) async throws -> PaymentIntentResult {
        let result = try await run(
            slot: Slot.pay(applicationId),
            payload: IdPayload(applicationId: applicationId.uuidString)
        ) { service, key in
            try await service.createPaymentIntent(
                applicationId: applicationId, idempotencyKey: key)
        }
        await refreshPayment(applicationId: applicationId)
        return result
    }

    /// One person's cancellation cancels the whole Meeting
    /// (Owner approval). Outside the full-refund window the
    /// server holds obligations for fault review instead of
    /// cancelling; the outcome projection says which.
    @discardableResult
    func cancel(applicationId: UUID) async throws -> PaymentCancelResult {
        let result = try await run(
            slot: Slot.cancel(applicationId),
            payload: IdPayload(applicationId: applicationId.uuidString)
        ) { service, key in
            try await service.cancelMeeting(
                applicationId: applicationId, idempotencyKey: key)
        }
        payments[applicationId] = Section(value: result.payment)
        return result
    }

    // MARK: Question mutations

    @discardableResult
    func sendQuestion(applicationId: UUID, recipientSlot: String,
                      body: String) async throws -> MeetingQuestion {
        let body = body.trimmingCharacters(in: .whitespacesAndNewlines)
        let question = try await run(
            slot: Slot.sendQuestion(applicationId, slot: recipientSlot),
            payload: IdPayload(applicationId: applicationId.uuidString,
                               slot: recipientSlot, body: body)
        ) { service, key in
            try await service.sendQuestion(
                applicationId: applicationId, recipientSlot: recipientSlot,
                body: body, idempotencyKey: key)
        }
        await refreshQuestions(applicationId: applicationId)
        return question
    }

    @discardableResult
    func answerQuestion(applicationId: UUID, questionId: UUID,
                        body: String) async throws -> MeetingQuestion {
        let body = body.trimmingCharacters(in: .whitespacesAndNewlines)
        let question = try await run(
            slot: Slot.answerQuestion(questionId),
            payload: IdPayload(applicationId: applicationId.uuidString,
                               questionId: questionId.uuidString, body: body)
        ) { service, key in
            try await service.answerQuestion(
                applicationId: applicationId, questionId: questionId,
                body: body, idempotencyKey: key)
        }
        await refreshQuestions(applicationId: applicationId)
        return question
    }

    /// Deletion tombstones the body and does not restore the
    /// sender's quota (Owner approval).
    @discardableResult
    func deleteQuestion(applicationId: UUID,
                        questionId: UUID) async throws -> MeetingQuestion {
        let question = try await run(
            slot: Slot.deleteQuestion(questionId),
            payload: IdPayload(applicationId: applicationId.uuidString,
                               questionId: questionId.uuidString)
        ) { service, key in
            try await service.deleteQuestion(
                applicationId: applicationId, questionId: questionId,
                idempotencyKey: key)
        }
        await refreshQuestions(applicationId: applicationId)
        return question
    }

    // MARK: Chat mutation

    @discardableResult
    func sendChat(applicationId: UUID, body: String) async throws -> ChatMessage {
        let body = body.trimmingCharacters(in: .whitespacesAndNewlines)
        let message = try await run(
            slot: Slot.sendChat(applicationId),
            payload: IdPayload(applicationId: applicationId.uuidString, body: body)
        ) { service, key in
            try await service.sendChat(
                applicationId: applicationId, body: body, idempotencyKey: key)
        }
        await refreshChat(applicationId: applicationId)
        return message
    }

    // MARK: Attendance mutations

    /// The coordinate captured for the first dispatch is
    /// reused on an explicit same-session retry, so the
    /// journal payload (and key) stay identical.
    func checkInCoordinate(applicationId: UUID,
                           fresh: CheckInCoordinate) -> CheckInCoordinate {
        if hasUnknownOutcome(Slot.checkIn(applicationId)),
           let pending = pendingCheckIn[applicationId] {
            return pending
        }
        return fresh
    }

    @discardableResult
    func checkIn(applicationId: UUID,
                 coordinate: CheckInCoordinate) async throws -> CheckInResult {
        pendingCheckIn[applicationId] = coordinate
        do {
            let result = try await run(
                slot: Slot.checkIn(applicationId),
                payload: IdPayload(applicationId: applicationId.uuidString,
                                   latitude: coordinate.latitude,
                                   longitude: coordinate.longitude,
                                   accuracyMeters: coordinate.accuracyMeters)
            ) { service, key in
                try await service.checkIn(
                    applicationId: applicationId, coordinate: coordinate,
                    idempotencyKey: key)
            }
            pendingCheckIn[applicationId] = nil
            await refreshAttendance(applicationId: applicationId)
            return result
        } catch {
            if !hasUnknownOutcome(Slot.checkIn(applicationId)) {
                pendingCheckIn[applicationId] = nil
            }
            throw error
        }
    }

    @discardableResult
    func confirmCounterpart(applicationId: UUID, slot: String,
                            attended: Bool) async throws -> AttendanceStatus {
        let value = try await run(
            slot: Slot.confirm(applicationId, slot: slot),
            payload: IdPayload(applicationId: applicationId.uuidString,
                               slot: slot, attended: attended)
        ) { service, key in
            try await service.confirmCounterpart(
                applicationId: applicationId, slot: slot,
                attended: attended, idempotencyKey: key)
        }
        attendances[applicationId] = Section(value: value)
        return value
    }
}
