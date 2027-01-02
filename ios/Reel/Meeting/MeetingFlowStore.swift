import Foundation
import Observation

// S2-E store, extended by S3-A: meeting detail/venue,
// payment, questions/answers, chat, attendance,
// settlement/dispute and report projections for one
// Meeting (applicationId).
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
//   with a failure marker instead of fabricating empty data;
//   a definitive denial clears every section of the Meeting
//   (relation revoked: payment/questions/chat/attendance all
//   close together) and session failures promote home

@MainActor
@Observable
final class MeetingFlowStore {
    struct Section<Value: Sendable>: Sendable {
        var value: Value?
        var failure: FormationFailure?
        var isLoading = false
    }

    enum Slot {
        static func venueSet(_ applicationId: UUID) -> String {
            "venue_set:\(applicationId.uuidString)"
        }
        static func venueDecide(_ venueId: UUID) -> String {
            "venue_decide:\(venueId.uuidString)"
        }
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
        /// Daily-share reserve, retained until the answer send
        /// confirms so its retry recovers the same mediaRef.
        static func answerMediaReserve(_ questionId: UUID) -> String {
            "answer_media_reserve:\(questionId.uuidString)"
        }
        static func deleteQuestion(_ questionId: UUID) -> String {
            "question_delete:\(questionId.uuidString)"
        }
        static func deleteAnswer(_ answerId: UUID) -> String {
            "answer_delete:\(answerId.uuidString)"
        }
        static func sendChat(_ applicationId: UUID) -> String {
            "chat_send:\(applicationId.uuidString)"
        }
        static func deleteChat(_ messageId: UUID) -> String {
            "chat_delete:\(messageId.uuidString)"
        }
        static func checkIn(_ applicationId: UUID) -> String {
            "attendance_checkin:\(applicationId.uuidString)"
        }
        static func confirm(_ applicationId: UUID, slot: String) -> String {
            "attendance_confirm_counterpart:\(applicationId.uuidString):\(slot)"
        }
        static func dispute(_ applicationId: UUID) -> String {
            "settlement_dispute:\(applicationId.uuidString)"
        }
        static func report(_ applicationId: UUID, slot: String,
                           context: MeetingReportContext,
                           contextRefId: UUID?) -> String {
            "meeting_report:\(applicationId.uuidString):\(slot)"
                + ":\(context.rawValue):\(contextRefId?.uuidString ?? "-")"
        }
    }

    private let runner: FormationMutationRunner
    private let defaults: UserDefaults
    private let service: any MeetingService
    private let generation: @MainActor () -> UUID
    /// Session-level read failure promotion (Sprint 3.5).
    var onSessionFailure: (@MainActor (FormationFailure) -> Void)?

    private(set) var details: [UUID: Section<MeetingDetail>] = [:]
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
    /// Venue proposal captured for an unfinished intent, in
    /// memory only, same discipline as pendingCheckIn: an
    /// explicit same-session retry replays the identical
    /// label/coordinate payload; after relaunch the journal
    /// digest alone guards the slot and a changed payload is
    /// refused instead of silently re-keyed.
    private var pendingVenue: [UUID: (label: String, coordinate: VenueCoordinate)] = [:]
    /// Cache of the counterpart-confirmation choice of an
    /// unfinished intent, so the UI can lock the opposite
    /// choice until the intent confirms. The persistence is
    /// the journal itself (Owner approval 2026-12-27): the
    /// canonical payload's HMAC digest is account-namespaced
    /// and survives relaunch/logout (Owner Decision B), and
    /// the choice is recovered after relaunch by matching
    /// the two candidate payloads against that digest — the
    /// raw choice is never persisted outside the journal.
    /// This cache only avoids re-deriving it in-session; it
    /// is not observable state (the unknown-outcome mark is).
    @ObservationIgnored private var pendingConfirm: [String: Bool] = [:]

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
        details = [:]
        payments = [:]
        questionLists = [:]
        chats = [:]
        attendances = [:]
        pendingCheckIn = [:]
        pendingVenue = [:]
        pendingConfirm = [:]
        sequences = sequences.mapValues { $0 + 1 }
        syncUnknownSlots()
    }

    private func syncUnknownSlots() {
        unknownSlots = runner.mutations.unknownOutcomeSlots
    }

    /// Definitive denial on any Meeting read revokes the
    /// whole relation locally: every section for the
    /// application clears so no stale card keeps its actions.
    /// Transient failure keeps only that section's last
    /// projection with its failure marker.
    private func applyFailure<Value: Sendable>(
        _ failure: FormationFailure,
        applicationId: UUID,
        to section: inout Section<Value>
    ) {
        if failure.isDefinitiveDenial {
            section.value = nil
            details[applicationId] = Section(failure: failure)
            payments[applicationId] = Section(failure: failure)
            questionLists[applicationId] = Section(failure: failure)
            chats[applicationId] = Section(failure: failure)
            attendances[applicationId] = Section(failure: failure)
            // Invalidate in-flight reads of every cleared
            // section (review P1-3): a late success
            // dispatched before the denial must not
            // resurrect a revoked section.
            for key in ["detail", "payment", "questions",
                        "chat", "attendance"] {
                sequences["\(key):\(applicationId)", default: 0] += 1
            }
        }
        section.failure = failure
        section.isLoading = false
        if failure.isSessionFailure { onSessionFailure?(failure) }
    }

    // MARK: Canonical mutation payloads

    /// Canonical journal payload. Optional fields encode
    /// only when present (synthesized encodeIfPresent), so
    /// adding S3-A fields does not change the digest of any
    /// pre-existing intent.
    private struct IdPayload: Encodable {
        let applicationId: String
        var slot: String? = nil
        var questionId: String? = nil
        var body: String? = nil
        var attended: Bool? = nil
        var latitude: Double? = nil
        var longitude: Double? = nil
        var accuracyMeters: Double? = nil
        var label: String? = nil
        var venueId: String? = nil
        var decision: String? = nil
        var answerId: String? = nil
        var messageId: String? = nil
        var answerKind: String? = nil
        var mediaRef: String? = nil
        var reasonCode: String? = nil
        var contextKind: String? = nil
        var contextRefId: String? = nil
    }

    private func run<Value: Sendable>(
        slot: String,
        payload: IdPayload,
        retainsIntentOnSuccess: Bool = false,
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
        do {
            return try await runner.performMutation(
                slot: slot, payload: payload,
                retainsIntentOnSuccess: retainsIntentOnSuccess,
                isEpochCurrent: { [generation = self.generation] in generation() == epoch }
        ) { key in
                try await operation(service, key)
            }
        } catch {
            // A session failure on a mutation routes the
            // same as one on a read (current epoch only, so
            // a dead session cannot poison the new one).
            let failure = FormationFailure(error)
            if generation() == epoch, failure.isSessionFailure {
                onSessionFailure?(failure)
            }
            throw error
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
            applyFailure(FormationFailure(error),
                         applicationId: applicationId, to: &failed)
            payments[applicationId] = failed
        }
    }

    func detail(applicationId: UUID) -> Section<MeetingDetail> {
        details[applicationId] ?? Section()
    }
    func refreshMeetingDetail(applicationId: UUID) async {
        let key = "detail:\(applicationId)"
        let epoch = generation()
        let sequence = nextSequence(key)
        var section = details[applicationId] ?? Section()
        section.isLoading = true
        details[applicationId] = section
        do {
            let value = try await service.meetingDetail(
                applicationId: applicationId)
            guard isCurrent(key, sequence, epoch) else { return }
            details[applicationId] = Section(value: value)
        } catch {
            guard isCurrent(key, sequence, epoch) else { return }
            var failed = details[applicationId] ?? Section()
            applyFailure(FormationFailure(error),
                         applicationId: applicationId, to: &failed)
            details[applicationId] = failed
        }
    }

    var onQuestionOrAnswerDeleted: (@MainActor (UUID) -> Void)?
    var onQuestionsRefreshed: (@MainActor (UUID) -> Void)?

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
            // Server proof an unfinished answer intent landed:
            // only I can answer a question addressed to me and
            // answers are uneditable, so a projected answer
            // reconciles the answer (and its retained media
            // reserve) without a re-dispatch. This also frees
            // pre-fix intents whose mediaRef is unrecoverable.
            // A retained reserve whose answer is already
            // projected is likewise moot (one uneditable answer
            // per question), even if the answer intent itself
            // already finished and only the reserve was left
            // behind by a crash between the two finishes.
            for question in value.questions
            where question.answer != nil && !question.isMine {
                // Only a question addressed to me can carry
                // my answer; a counterpart's answer to my
                // question is never reconciliation proof.
                let answerSlot = Slot.answerQuestion(question.id)
                let reserveSlot = Slot.answerMediaReserve(question.id)
                // Never reconcile under an in-flight dispatch
                // (review P1-4): deleting the journal mid-
                // dispatch would leave the unknown mark
                // without its key, so a retry would re-key
                // and ANSWER_ALREADY_EXISTS would surface as
                // definitive failure. The dispatch completion
                // (or the next refresh) reconciles instead.
                if !isBusy(answerSlot), !isBusy(reserveSlot),
                   hasUnknownOutcome(answerSlot)
                    || hasUnknownOutcome(reserveSlot) {
                    runner.reconcileIntent(slot: answerSlot)
                    runner.reconcileIntent(slot: reserveSlot)
                    syncUnknownSlots()
                }
            }
        } catch {
            guard isCurrent(key, sequence, epoch) else { return }
            var failed = questionLists[applicationId] ?? Section()
            applyFailure(FormationFailure(error),
                         applicationId: applicationId, to: &failed)
            questionLists[applicationId] = failed
        }
        onQuestionsRefreshed?(applicationId)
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
            applyFailure(FormationFailure(error),
                         applicationId: applicationId, to: &failed)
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
            applyFailure(FormationFailure(error),
                         applicationId: applicationId, to: &failed)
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
            // Same proof for a counterpart confirmation: the
            // projection recording exactly the journaled
            // choice proves that choice is the server state,
            // so the unfinished intent (and its opposite-choice
            // lock) ends without a re-dispatch. A nil or
            // opposite projection proves nothing about the
            // original dispatch and retains the intent; only a
            // receipt replay or this matching projection ends
            // it, never a retry rejection.
            for counterpart in value.counterparts {
                guard let recorded = counterpart.myConfirmation,
                      pendingConfirmChoice(
                        applicationId: applicationId,
                        slot: counterpart.slot) == recorded
                else { continue }
                runner.reconcileIntent(
                    slot: Slot.confirm(applicationId,
                                       slot: counterpart.slot))
                pendingConfirm["\(applicationId):\(counterpart.slot)"] = nil
                syncUnknownSlots()
            }
        } catch {
            guard isCurrent(key, sequence, epoch) else { return }
            var failed = attendances[applicationId] ?? Section()
            applyFailure(FormationFailure(error),
                         applicationId: applicationId, to: &failed)
            attendances[applicationId] = failed
        }
    }

    // MARK: Venue mutations

    /// The proposal captured for the first dispatch is
    /// reused on an explicit same-session retry, so the
    /// journal payload (and key) stay identical.
    func pendingVenueProposal(applicationId: UUID) -> (label: String, coordinate: VenueCoordinate)? {
        pendingVenue[applicationId]
    }

    @discardableResult
    func setVenue(applicationId: UUID, label: String,
                  coordinate: VenueCoordinate) async throws -> MeetingDetail {
        let label = label.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !label.isEmpty, label.count <= 200,
              (-90...90).contains(coordinate.latitude),
              (-180...180).contains(coordinate.longitude) else {
            throw FormationFailure.validation
        }
        guard !isBusy(Slot.venueSet(applicationId)) else {
            throw FormationFlowError.payloadMismatch
        }
        if let previous = pendingVenue[applicationId],
           previous.label != label || previous.coordinate != coordinate {
            throw FormationFlowError.payloadMismatch
        }
        pendingVenue[applicationId] = (label, coordinate)
        do {
            let value = try await run(
                slot: Slot.venueSet(applicationId),
                payload: IdPayload(applicationId: applicationId.uuidString,
                                   latitude: coordinate.latitude,
                                   longitude: coordinate.longitude,
                                   label: label)
            ) { service, key in
                try await service.setVenue(
                    applicationId: applicationId, label: label,
                    latitude: coordinate.latitude,
                    longitude: coordinate.longitude,
                    idempotencyKey: key)
            }
            pendingVenue[applicationId] = nil
            details[applicationId] = Section(value: value)
            return value
        } catch {
            if !hasUnknownOutcome(Slot.venueSet(applicationId)) {
                pendingVenue[applicationId] = nil
            }
            throw error
        }
    }

    @discardableResult
    func decideVenue(applicationId: UUID, venueId: UUID,
                     decision: VenueDecision) async throws -> MeetingDetail {
        guard decision == .consent || decision == .reject else {
            throw FormationFailure.validation
        }
        let value = try await run(
            slot: Slot.venueDecide(venueId),
            payload: IdPayload(applicationId: applicationId.uuidString,
                               venueId: venueId.uuidString,
                               decision: decision.rawValue)
        ) { service, key in
            try await service.decideVenue(
                applicationId: applicationId, venueId: venueId,
                decision: decision, idempotencyKey: key)
        }
        details[applicationId] = Section(value: value)
        return value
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
        try await answerQuestion(applicationId: applicationId,
                                 questionId: questionId, kind: .text,
                                 body: body, mediaRef: nil)
    }

    /// Answer kinds mirror the .025 validation exactly:
    /// text needs a body and no media_ref; daily_share
    /// needs a media_ref (body optional). No .025 RPC
    /// issues a media_ref, so a daily_share compose without
    /// one fails closed here instead of dispatching.
    @discardableResult
    func answerQuestion(applicationId: UUID, questionId: UUID,
                        kind: AnswerKind, body: String?,
                        mediaRef: String?) async throws -> MeetingQuestion {
        let trimmedBody = body?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let body = (trimmedBody?.isEmpty == true) ? nil : trimmedBody
        switch kind {
        case .text:
            guard body != nil, mediaRef == nil else {
                throw FormationFailure.validation
            }
        case .dailyShare:
            guard let mediaRef, !mediaRef.isEmpty, mediaRef.count <= 300
            else { throw FormationFailure.validation }
        case .unknown:
            throw FormationFailure.validation
        }
        let question = try await run(
            slot: Slot.answerQuestion(questionId),
            payload: IdPayload(applicationId: applicationId.uuidString,
                               questionId: questionId.uuidString, body: body,
                               answerKind: kind == .text ? nil : kind.rawValue,
                               mediaRef: mediaRef)
        ) { service, key in
            try await service.answerQuestion(
                applicationId: applicationId, questionId: questionId,
                kind: kind, body: body, mediaRef: mediaRef,
                idempotencyKey: key)
        }
        await refreshQuestions(applicationId: applicationId)
        return question
    }

    /// Daily-share reserve through the journal (Sprint 3.5):
    /// the intent is retained on success, so if the answer
    /// send's outcome is unknown, the explicit retry replays
    /// this reserve with the same key and recovers the
    /// identical mediaRef the answer payload was journaled
    /// with — a fresh reserve would mint a new mediaRef and
    /// deadlock the answer slot on payload mismatch. The
    /// caller finishes the retained intent via
    /// `finishAnswerMediaReserve(questionId:)` once the
    /// answer outcome is confirmed.
    func reserveAnswerMedia(
        applicationId: UUID, questionId: UUID,
        service: any AnswerMediaService
    ) async throws -> AnswerMediaReservation {
        try await run(
            slot: Slot.answerMediaReserve(questionId),
            payload: IdPayload(
                applicationId: applicationId.uuidString,
                questionId: questionId.uuidString),
            retainsIntentOnSuccess: true
        ) { _, key in
            try await service.reserve(
                applicationId: applicationId, questionId: questionId,
                idempotencyKey: key)
        }
    }

    /// The answer outcome is confirmed (success or confirmed
    /// rejection): the retained reserve intent ends and a
    /// future answer may reserve afresh.
    func finishAnswerMediaReserve(questionId: UUID) {
        runner.reconcileIntent(
            slot: Slot.answerMediaReserve(questionId))
        syncUnknownSlots()
    }

    /// Whether the retained reserve may be explicitly
    /// abandoned so a text-only answer can be sent instead
    /// (Owner approval 2026-12-27). Denied while an answer
    /// intent for the question is unfinished — its journaled
    /// payload carries the reserved mediaRef, so it must be
    /// confirmed by same-payload retry or projection first —
    /// while a reserve/answer dispatch is in flight, and
    /// once an answer is already projected (abandoning then
    /// is a no-op; the projection reconciliation in
    /// `refreshQuestions` owns that cleanup).
    func canAbandonAnswerMediaReserve(questionId: UUID) -> Bool {
        let reserveSlot = Slot.answerMediaReserve(questionId)
        let answerSlot = Slot.answerQuestion(questionId)
        let pending = MutationJournal(
            defaults: defaults, account: runner.accountId).pendingSlots()
        guard hasUnknownOutcome(reserveSlot)
                || pending.contains(reserveSlot),
              !hasUnknownOutcome(answerSlot),
              !pending.contains(answerSlot),
              !isBusy(reserveSlot), !isBusy(answerSlot)
        else { return false }
        return !questionLists.values.contains { section in
            section.value?.questions.contains {
                $0.id == questionId && !$0.isMine
                    && $0.answer != nil
            } == true
        }
    }

    /// Explicit user abandonment of the retained reserve:
    /// the abandonment itself is the termination event for
    /// the journal intent (Owner approval 2026-12-27), so
    /// the entry and its unknown-outcome mark end here and
    /// cannot resurrect on relaunch, and a text-only answer
    /// (or a fresh reserve under a new key) may proceed.
    /// The journal is account-namespaced, so another
    /// account can neither see nor abandon this intent.
    /// No server cleanup contract for an orphaned
    /// reservation/media exists, so none is invented: the
    /// orphan is left for server-side cleanup and the text
    /// answer never blocks on it. Returns false (no-op)
    /// when `canAbandonAnswerMediaReserve` denies it.
    @discardableResult
    func abandonAnswerMediaReserve(questionId: UUID) -> Bool {
        guard canAbandonAnswerMediaReserve(questionId: questionId)
        else { return false }
        runner.reconcileIntent(
            slot: Slot.answerMediaReserve(questionId))
        syncUnknownSlots()
        return true
    }

    /// Tombstones my answer; the question and its quota are
    /// untouched and the answer cannot be re-sent.
    @discardableResult
    func deleteAnswer(applicationId: UUID,
                      answerId: UUID) async throws -> UUID {
        let deleted = try await run(
            slot: Slot.deleteAnswer(answerId),
            payload: IdPayload(applicationId: applicationId.uuidString,
                               answerId: answerId.uuidString)
        ) { service, key in
            try await service.deleteAnswer(
                applicationId: applicationId, answerId: answerId,
                idempotencyKey: key)
        }
        onQuestionOrAnswerDeleted?(applicationId)
        await refreshQuestions(applicationId: applicationId)
        return deleted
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
        onQuestionOrAnswerDeleted?(applicationId)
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

    @discardableResult
    func deleteChat(applicationId: UUID,
                    messageId: UUID) async throws -> UUID {
        let deleted = try await run(
            slot: Slot.deleteChat(messageId),
            payload: IdPayload(applicationId: applicationId.uuidString,
                               messageId: messageId.uuidString)
        ) { service, key in
            try await service.deleteChat(
                applicationId: applicationId, messageId: messageId,
                idempotencyKey: key)
        }
        await refreshChat(applicationId: applicationId)
        return deleted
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

    /// Canonical payload of a counterpart confirmation; the
    /// single construction both dispatch and post-relaunch
    /// choice recovery match against, so their digests can
    /// never drift apart.
    private func confirmPayload(applicationId: UUID, slot: String,
                                attended: Bool) -> IdPayload {
        IdPayload(applicationId: applicationId.uuidString,
                  slot: slot, attended: attended)
    }

    /// The choice of an unfinished confirmation intent,
    /// recovered from the journal (in-session reads reuse
    /// the derived cache): exactly one of the two
    /// candidate canonical payloads matches the persisted
    /// HMAC digest, and that match is the persisted choice.
    /// Another account's journal namespace and HMAC key can
    /// never produce the match. A corrupted journal or
    /// missing HMAC key yields nil (fail-closed at dispatch:
    /// the journal still refuses the opposite payload), and
    /// a confirmed outcome finishes the journal entry, so
    /// the choice and its opposite-choice lock clear with
    /// it. Reading the choice never dispatches anything.
    func pendingConfirmChoice(applicationId: UUID,
                              slot: String) -> Bool? {
        let confirmSlot = Slot.confirm(applicationId, slot: slot)
        guard hasUnknownOutcome(confirmSlot) else { return nil }
        let key = "\(applicationId):\(slot)"
        if let cached = pendingConfirm[key] { return cached }
        let journal = MutationJournal(
            defaults: defaults, account: runner.accountId)
        let derived = [true, false].first { attended in
            (try? journal.matches(
                confirmSlot,
                confirmPayload(applicationId: applicationId,
                               slot: slot, attended: attended))) == true
        }
        if let derived { pendingConfirm[key] = derived }
        return derived
    }

    @discardableResult
    func confirmCounterpart(applicationId: UUID, slot: String,
                            attended: Bool) async throws -> AttendanceStatus {
        let key = "\(applicationId):\(slot)"
        // The choice cache is deliberately not written here:
        // an opposite-choice attempt against an unfinished
        // intent is refused by the journal payload check, and
        // caching it first would poison the lock. The journal
        // digest is the persisted choice; `pendingConfirmChoice`
        // derives and caches it from there.
        do {
            let value = try await run(
                slot: Slot.confirm(applicationId, slot: slot),
                payload: confirmPayload(applicationId: applicationId,
                                        slot: slot, attended: attended)
            ) { service, key in
                try await service.confirmCounterpart(
                    applicationId: applicationId, slot: slot,
                    attended: attended, idempotencyKey: key)
            }
            pendingConfirm[key] = nil
            attendances[applicationId] = Section(value: value)
            return value
        } catch {
            if !hasUnknownOutcome(Slot.confirm(applicationId, slot: slot)) {
                pendingConfirm[key] = nil
            }
            throw error
        }
    }

    // MARK: Settlement dispute / report mutations

    /// Filing never moves money and never decides the
    /// verdict; it marks my adjudication disputed for
    /// operator review inside the 48h window.
    @discardableResult
    func fileDispute(applicationId: UUID,
                     statement: String?) async throws -> AttendanceStatus {
        let trimmedStatement = statement?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let statement = (trimmedStatement?.isEmpty == true)
            ? nil : trimmedStatement
        guard statement.map({ $0.count <= 2000 }) ?? true else {
            throw FormationFailure.validation
        }
        let value = try await run(
            slot: Slot.dispute(applicationId),
            payload: IdPayload(applicationId: applicationId.uuidString,
                               body: statement)
        ) { service, key in
            try await service.fileDispute(
                applicationId: applicationId, statement: statement,
                idempotencyKey: key)
        }
        attendances[applicationId] = Section(value: value)
        return value
    }

    @discardableResult
    func report(applicationId: UUID, targetSlot: String,
                reason: FormationReportReason,
                context: MeetingReportContext, contextRefId: UUID?,
                statement: String?) async throws -> MeetingReportResult {
        let trimmedStatement = statement?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let statement = (trimmedStatement?.isEmpty == true)
            ? nil : trimmedStatement
        // "other" needs detail (report taxonomy rule); the
        // server only validates reason format/length.
        guard targetSlot == "a" || targetSlot == "b",
              statement.map({ $0.count <= 2000 }) ?? true,
              reason != .other || statement != nil else {
            throw FormationFailure.validation
        }
        return try await run(
            slot: Slot.report(applicationId, slot: targetSlot,
                              context: context, contextRefId: contextRefId),
            payload: IdPayload(applicationId: applicationId.uuidString,
                               slot: targetSlot, body: statement,
                               reasonCode: reason.rawValue,
                               contextKind: context.rawValue,
                               contextRefId: contextRefId?.uuidString)
        ) { service, key in
            try await service.report(
                applicationId: applicationId, targetSlot: targetSlot,
                reason: reason, context: context,
                contextRefId: contextRefId, statement: statement,
                idempotencyKey: key)
        }
    }
}
