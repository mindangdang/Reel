#if DEBUG || REEL_DEMO
import Foundation

// Explicit mock fixture for S2-E screen development.
// Debug/Demo builds only; Release uses
// ServerMeetingService through the server composition root
// (UnconnectedMeetingService without a session), and the
// release isolation check must not find this type there.
// Fixture transitions decide no policy: they only make every
// screen state reachable.

actor DemoMeetingService: MeetingService {
    private var details: [UUID: MeetingDetail] = [:]
    private var payments: [UUID: PaymentStatus] = [:]
    private var questionLists: [UUID: QuestionList] = [:]
    private var chats: [UUID: ChatList] = [:]
    private var attendances: [UUID: AttendanceStatus] = [:]
    private var receipts: [UUID: UUID] = [:]

    private func seedDetail(_ applicationId: UUID) -> MeetingDetail {
        if let existing = details[applicationId] { return existing }
        let now = Date()
        let seeded = MeetingDetail(
            applicationId: applicationId, status: .confirmed,
            startsAt: now.addingTimeInterval(3 * 24 * 3600),
            endsAt: now.addingTimeInterval(3 * 24 * 3600 + 3 * 3600),
            chatOpensAt: now.addingTimeInterval(3 * 24 * 3600 - 6 * 3600),
            chatClosesAt: now.addingTimeInterval(3 * 24 * 3600 + 3 * 3600),
            chatState: .scheduled, venue: nil, pendingVenue: nil,
            participants: [
                MeetingParticipant(ref: "me", nickname: "나", attendedAt: nil),
                MeetingParticipant(ref: "teammate", nickname: "동료", attendedAt: nil),
                MeetingParticipant(ref: "opponent_a", nickname: "상대 1", attendedAt: nil),
                MeetingParticipant(ref: "opponent_b", nickname: "상대 2", attendedAt: nil),
            ],
            revision: 1)
        details[applicationId] = seeded
        return seeded
    }

    func meetingDetail(applicationId: UUID) async throws -> MeetingDetail {
        seedDetail(applicationId)
    }

    func setVenue(applicationId: UUID, label: String,
                  latitude: Double, longitude: Double,
                  idempotencyKey: UUID) async throws -> MeetingDetail {
        var detail = seedDetail(applicationId)
        guard detail.pendingVenue == nil else {
            throw FormationFailure.invalidState
        }
        let venue = MeetingVenue(
            venueId: UUID(), version: (detail.venue?.version ?? 0) + 1,
            label: label, latitude: latitude, longitude: longitude)
        if detail.venue == nil {
            detail.venue = venue
        } else {
            detail.pendingVenue = PendingMeetingVenue(
                venue: venue, proposedByMe: true,
                myDecision: nil, consentCount: 0)
        }
        detail.revision += 1
        details[applicationId] = detail
        return detail
    }

    func decideVenue(applicationId: UUID, venueId: UUID,
                     decision: VenueDecision,
                     idempotencyKey: UUID) async throws -> MeetingDetail {
        var detail = seedDetail(applicationId)
        guard var pending = detail.pendingVenue,
              pending.venue.venueId == venueId else {
            throw FormationFailure.invalidState
        }
        if decision == .reject {
            detail.pendingVenue = nil
        } else {
            // Fixture only: my consent is recorded; activation
            // still needs the other three participants, which
            // the demo never fabricates.
            if pending.myDecision != .consent {
                pending.consentCount += 1
            }
            pending.myDecision = .consent
            detail.pendingVenue = pending
        }
        detail.revision += 1
        details[applicationId] = detail
        return detail
    }

    private func seedPayment(_ applicationId: UUID) -> PaymentStatus {
        if let existing = payments[applicationId] { return existing }
        let now = Date()
        let seeded = PaymentStatus(
            applicationId: applicationId,
            applicationStatus: .paymentPending,
            reservationState: .tentative,
            amountKRW: 10_000, currency: "KRW",
            myObligation: MyObligation(obligationId: UUID(), status: .due,
                                       paidAt: nil, refundedAt: nil),
            paidCount: 1, totalCount: 4,
            paymentDeadline: now.addingTimeInterval(3600),
            confirmedAt: nil, graceUntil: nil,
            fullRefundUntil: now.addingTimeInterval(2 * 24 * 3600),
            meetingStartsAt: now.addingTimeInterval(3 * 24 * 3600),
            meetingEndsAt: now.addingTimeInterval(3 * 24 * 3600 + 3 * 3600))
        payments[applicationId] = seeded
        return seeded
    }

    func paymentStatus(applicationId: UUID) async throws -> PaymentStatus {
        seedPayment(applicationId)
    }

    func createPaymentIntent(applicationId: UUID,
                             idempotencyKey: UUID) async throws -> PaymentIntentResult {
        var payment = seedPayment(applicationId)
        if let intentId = receipts[idempotencyKey] {
            return PaymentIntentResult(
                intentId: intentId,
                obligationId: payment.myObligation?.obligationId ?? UUID(),
                applicationId: applicationId, provider: "fake",
                status: .succeeded, amountKRW: 10_000, currency: "KRW",
                paymentDeadline: payment.paymentDeadline)
        }
        guard payment.canPay else { throw FormationFailure.invalidState }
        let intentId = UUID()
        receipts[idempotencyKey] = intentId
        payment.myObligation?.status = .paid
        payment.myObligation?.paidAt = Date()
        payment.paidCount = min(payment.paidCount + 1, payment.totalCount)
        if payment.paidCount >= payment.totalCount {
            payment.applicationStatus = .confirmed
            payment.reservationState = .confirmed
            payment.confirmedAt = Date()
        }
        payments[applicationId] = payment
        return PaymentIntentResult(
            intentId: intentId,
            obligationId: payment.myObligation?.obligationId ?? UUID(),
            applicationId: applicationId, provider: "fake",
            status: .succeeded, amountKRW: 10_000, currency: "KRW",
            paymentDeadline: payment.paymentDeadline)
    }

    func cancelMeeting(applicationId: UUID,
                       idempotencyKey: UUID) async throws -> PaymentCancelResult {
        var payment = seedPayment(applicationId)
        payment.applicationStatus = .cancelled
        payment.reservationState = .released
        if payment.myObligation?.status == .paid {
            payment.myObligation?.status = .refundPending
        } else {
            payment.myObligation?.status = .expired
        }
        payments[applicationId] = payment
        return PaymentCancelResult(
            applicationId: applicationId, applicationStatus: .cancelled,
            outcome: .cancelledFullRefund, payment: payment)
    }

    private func seedQuestions(_ applicationId: UUID) -> QuestionList {
        if let existing = questionLists[applicationId] { return existing }
        let seeded = QuestionList(questions: [], quotaUsed: 0,
                                  quotaLimit: 3, canSend: true)
        questionLists[applicationId] = seeded
        return seeded
    }

    func questions(applicationId: UUID) async throws -> QuestionList {
        seedQuestions(applicationId)
    }

    func sendQuestion(applicationId: UUID, recipientSlot: String, body: String,
                      idempotencyKey: UUID) async throws -> MeetingQuestion {
        var list = seedQuestions(applicationId)
        guard list.canSend, list.quotaRemaining > 0 else {
            throw FormationFailure.planLimitReached
        }
        let question = MeetingQuestion(
            id: UUID(), isMine: true, counterpartNickname: "상대",
            counterpartSlot: recipientSlot, body: body, state: .sent,
            answer: nil, createdAt: Date())
        list.questions.append(question)
        list.quotaUsed += 1
        questionLists[applicationId] = list
        return question
    }

    func answerQuestion(applicationId: UUID, questionId: UUID,
                        kind: AnswerKind, body: String?, mediaRef: String?,
                        idempotencyKey: UUID) async throws -> MeetingQuestion {
        var list = seedQuestions(applicationId)
        guard let index = list.questions.firstIndex(where: { $0.id == questionId }),
              list.questions[index].canAnswer else {
            throw FormationFailure.invalidState
        }
        list.questions[index].answer = MeetingAnswer(
            answerId: UUID(), kind: kind, body: body,
            mediaRef: mediaRef, createdAt: Date())
        list.questions[index].state = .answered
        questionLists[applicationId] = list
        return list.questions[index]
    }

    func deleteAnswer(applicationId: UUID, answerId: UUID,
                      idempotencyKey: UUID) async throws -> UUID {
        var list = seedQuestions(applicationId)
        guard let index = list.questions.firstIndex(
            where: { $0.answer?.answerId == answerId }) else {
            throw FormationFailure.unavailable
        }
        list.questions[index].answer?.body = nil
        list.questions[index].answer?.mediaRef = nil
        list.questions[index].answer?.deleted = true
        questionLists[applicationId] = list
        return answerId
    }

    func deleteQuestion(applicationId: UUID, questionId: UUID,
                        idempotencyKey: UUID) async throws -> MeetingQuestion {
        var list = seedQuestions(applicationId)
        guard let index = list.questions.firstIndex(where: { $0.id == questionId })
        else { throw FormationFailure.unavailable }
        list.questions[index].body = nil
        list.questions[index].state = .deleted
        questionLists[applicationId] = list
        return list.questions[index]
    }

    private func seedChat(_ applicationId: UUID) -> ChatList {
        if let existing = chats[applicationId] { return existing }
        let now = Date()
        let seeded = ChatList(
            messages: [], opensAt: now.addingTimeInterval(-3600),
            closesAt: now.addingTimeInterval(3 * 3600),
            readUntil: now.addingTimeInterval(7 * 24 * 3600 + 3 * 3600),
            canSend: true, canRead: true)
        chats[applicationId] = seeded
        return seeded
    }

    func chat(applicationId: UUID, cursor: String?) async throws -> ChatList {
        seedChat(applicationId)
    }

    func sendChat(applicationId: UUID, body: String,
                  idempotencyKey: UUID) async throws -> ChatMessage {
        var chat = seedChat(applicationId)
        guard chat.canSend else { throw FormationFailure.invalidState }
        let message = ChatMessage(id: UUID(), isMine: true,
                                  senderNickname: "나", body: body,
                                  createdAt: Date())
        chat.messages.append(message)
        chats[applicationId] = chat
        return message
    }

    func deleteChat(applicationId: UUID, messageId: UUID,
                    idempotencyKey: UUID) async throws -> UUID {
        var chat = seedChat(applicationId)
        guard let index = chat.messages.firstIndex(
            where: { $0.id == messageId }) else {
            throw FormationFailure.unavailable
        }
        chat.messages[index].body = nil
        chat.messages[index].deleted = true
        chats[applicationId] = chat
        return messageId
    }

    private func seedAttendance(_ applicationId: UUID) -> AttendanceStatus {
        if let existing = attendances[applicationId] { return existing }
        let now = Date()
        let seeded = AttendanceStatus(
            myState: .pending, myCheckedInAt: nil,
            checkInOpensAt: now.addingTimeInterval(-1800),
            checkInClosesAt: now.addingTimeInterval(1800),
            canCheckIn: true,
            counterparts: [
                CounterpartAttendance(slot: "a", nickname: "상대 1",
                                      state: .pending, myConfirmation: nil),
                CounterpartAttendance(slot: "b", nickname: "상대 2",
                                      state: .pending, myConfirmation: nil),
            ],
            settlement: SettlementProjection(
                status: "held_external_review",
                reasonCode: "attendance_adjudication",
                disputeDeadlineAt: now.addingTimeInterval(48 * 3600),
                reviewDeadlineAt: now.addingTimeInterval(7 * 24 * 3600),
                victimDistribution: "equal_split_victim_team",
                faultRef: "me", myObligationStatus: .held))
        attendances[applicationId] = seeded
        return seeded
    }

    func attendance(applicationId: UUID) async throws -> AttendanceStatus {
        seedAttendance(applicationId)
    }

    func checkIn(applicationId: UUID, coordinate: CheckInCoordinate,
                 idempotencyKey: UUID) async throws -> CheckInResult {
        var attendance = seedAttendance(applicationId)
        attendance.myCheckedInAt = Date()
        attendance.myState = .attended
        attendance.canCheckIn = false
        attendances[applicationId] = attendance
        return .accepted
    }

    func confirmCounterpart(applicationId: UUID, slot: String, attended: Bool,
                            idempotencyKey: UUID) async throws -> AttendanceStatus {
        var attendance = seedAttendance(applicationId)
        if let index = attendance.counterparts.firstIndex(where: { $0.slot == slot }) {
            attendance.counterparts[index].myConfirmation = attended
        }
        attendances[applicationId] = attendance
        return attendance
    }

    func fileDispute(applicationId: UUID, statement: String?,
                     idempotencyKey: UUID) async throws -> AttendanceStatus {
        var attendance = seedAttendance(applicationId)
        guard attendance.settlement?.canFileDispute(now: Date()) == true
        else { throw FormationFailure.invalidState }
        attendance.myState = .disputed
        attendances[applicationId] = attendance
        return attendance
    }

    func report(applicationId: UUID, targetSlot: String,
                reason: FormationReportReason,
                context: MeetingReportContext, contextRefId: UUID?,
                statement: String?,
                idempotencyKey: UUID) async throws -> MeetingReportResult {
        MeetingReportResult(reportId: UUID(), state: "submitted",
                            createdAt: Date())
    }
}
#endif
