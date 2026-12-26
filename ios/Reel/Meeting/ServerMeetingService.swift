import Foundation

// Server adapter for Sprint 2 S2-E.
//
// - payment_status / payment_intent_create / payment_cancel
//   are the confirmed .024 contract (PR #129, handoff 14).
//   Amount/currency are never parameters; the journal key is
//   forwarded unchanged as p_idempotency_key.
// - question_*/chat_*/attendance_* are the proposed .025
//   contract (handoff 15, PP-C-13~18). Until .025 lands these
//   calls fail as ordinary server errors and the screens show
//   the failure state; no result is ever fabricated.
// - Optional proposed fields (myIntent, settlement) decode
//   when present and are ignored when absent, so the .024
//   DTO keeps working unchanged.

struct ServerMeetingService: MeetingService {
    let api: FormationAPI

    // MARK: Wire DTOs

    private struct ObligationDTO: Decodable {
        let obligationId: UUID
        let status: String
        let paidAt: Date?
        let refundedAt: Date?
    }
    private struct IntentDTO: Decodable {
        let status: String
        let failureCode: String?
    }
    private struct SettlementDTO: Decodable {
        let status: String
        let reasonCode: String?
    }
    private struct PaymentDTO: Decodable {
        let applicationId: UUID
        let applicationStatus: String
        let reservationState: String?
        let amountKrw: Int
        let currency: String
        let myObligation: ObligationDTO?
        let paidCount: Int
        let totalCount: Int
        let paymentDeadline: Date?
        let confirmedAt: Date?
        let graceUntil: Date?
        let fullRefundUntil: Date?
        // Absent in the no-reservation .024 projection.
        let meetingStartsAt: Date?
        let meetingEndsAt: Date?
        // Proposed .025 additions.
        let myIntent: IntentDTO?
        let settlement: SettlementDTO?
    }
    private struct PaymentIntentDTO: Decodable {
        let intentId: UUID
        let obligationId: UUID
        let applicationId: UUID
        let provider: String
        let status: String
        let amountKrw: Int
        let currency: String
        let paymentDeadline: Date?
    }
    private struct PaymentCancelDTO: Decodable {
        let applicationId: UUID
        let applicationStatus: String
        let outcome: String
        let payment: PaymentDTO
    }

    private struct AnswerDTO: Decodable {
        let answerId: UUID
        let body: String?
        let createdAt: Date
        let deleted: Bool?
    }
    private struct QuestionDTO: Decodable {
        let questionId: UUID
        let isMine: Bool
        let counterpartNickname: String
        let counterpartSlot: String?
        let body: String?
        let state: String
        let answer: AnswerDTO?
        let createdAt: Date
    }
    private struct QuestionListDTO: Decodable {
        let questions: [QuestionDTO]
        let quotaUsed: Int
        let quotaLimit: Int
        let canSend: Bool
    }

    private struct ChatMessageDTO: Decodable {
        let messageId: UUID
        let isMine: Bool
        let senderNickname: String
        let body: String?
        let createdAt: Date
        let deleted: Bool?
    }
    private struct ChatListDTO: Decodable {
        let messages: [ChatMessageDTO]
        let opensAt: Date?
        let closesAt: Date?
        let readUntil: Date?
        let canSend: Bool
        let canRead: Bool
        let nextCursor: String?
    }

    private struct CounterpartDTO: Decodable {
        let slot: String
        let nickname: String
        let state: String
        let myConfirmation: Bool?
    }
    private struct AttendanceDTO: Decodable {
        let myState: String
        let myCheckedInAt: Date?
        let checkInOpensAt: Date?
        let checkInClosesAt: Date?
        let canCheckIn: Bool
        let counterparts: [CounterpartDTO]
    }
    private struct CheckInDTO: Decodable {
        let result: String
        let checkedInAt: Date?
    }

    // MARK: Request bodies

    private struct ApplicationIdBody: Encodable {
        let p_application_id: String
    }
    private struct QuestionSendBody: Encodable {
        let p_application_id: String
        let p_recipient_slot: String
        let p_body: String
    }
    private struct QuestionAnswerBody: Encodable {
        let p_application_id: String
        let p_question_id: String
        let p_body: String
    }
    private struct QuestionDeleteBody: Encodable {
        let p_application_id: String
        let p_question_id: String
    }
    private struct ChatListBody: Encodable {
        let p_application_id: String
        let p_cursor: FormationNullable<String>
        let p_limit: Int
    }
    private struct ChatSendBody: Encodable {
        let p_application_id: String
        let p_body: String
    }
    private struct CheckInBody: Encodable {
        let p_application_id: String
        let p_latitude: Double
        let p_longitude: Double
        let p_accuracy_meters: Double
    }
    private struct ConfirmBody: Encodable {
        let p_application_id: String
        let p_slot: String
        let p_attended: Bool
    }

    // MARK: Mapping

    private func payment(_ dto: PaymentDTO) -> PaymentStatus {
        PaymentStatus(
            applicationId: dto.applicationId,
            applicationStatus: ApplicationStatus(rawValue: dto.applicationStatus),
            reservationState: dto.reservationState.map(ReservationState.init(rawValue:)),
            amountKRW: dto.amountKrw,
            currency: dto.currency,
            myObligation: dto.myObligation.map {
                MyObligation(obligationId: $0.obligationId,
                             status: ObligationStatus(rawValue: $0.status),
                             paidAt: $0.paidAt, refundedAt: $0.refundedAt)
            },
            paidCount: dto.paidCount,
            totalCount: dto.totalCount,
            paymentDeadline: dto.paymentDeadline,
            confirmedAt: dto.confirmedAt,
            graceUntil: dto.graceUntil,
            fullRefundUntil: dto.fullRefundUntil,
            meetingStartsAt: dto.meetingStartsAt,
            meetingEndsAt: dto.meetingEndsAt,
            myIntent: dto.myIntent.map {
                MyPaymentIntent(status: PaymentIntentStatus(rawValue: $0.status),
                                failureCode: $0.failureCode)
            },
            settlement: dto.settlement.map {
                SettlementProjection(status: $0.status, reasonCode: $0.reasonCode)
            })
    }

    private func question(_ dto: QuestionDTO) -> MeetingQuestion {
        MeetingQuestion(
            id: dto.questionId,
            isMine: dto.isMine,
            counterpartNickname: dto.counterpartNickname,
            counterpartSlot: dto.counterpartSlot,
            body: dto.body,
            state: QuestionState(rawValue: dto.state),
            answer: dto.answer.map {
                MeetingAnswer(answerId: $0.answerId, body: $0.body,
                              createdAt: $0.createdAt,
                              deleted: $0.deleted ?? ($0.body == nil))
            },
            createdAt: dto.createdAt)
    }

    private func message(_ dto: ChatMessageDTO) -> ChatMessage {
        ChatMessage(id: dto.messageId, isMine: dto.isMine,
                    senderNickname: dto.senderNickname, body: dto.body,
                    createdAt: dto.createdAt,
                    deleted: dto.deleted ?? (dto.body == nil))
    }

    private func attendance(_ dto: AttendanceDTO) -> AttendanceStatus {
        AttendanceStatus(
            myState: AttendanceState(rawValue: dto.myState),
            myCheckedInAt: dto.myCheckedInAt,
            checkInOpensAt: dto.checkInOpensAt,
            checkInClosesAt: dto.checkInClosesAt,
            canCheckIn: dto.canCheckIn,
            counterparts: dto.counterparts.map {
                CounterpartAttendance(
                    slot: $0.slot, nickname: $0.nickname,
                    state: AttendanceState(rawValue: $0.state),
                    myConfirmation: $0.myConfirmation)
            })
    }

    private func id(_ value: UUID) -> String { value.uuidString.lowercased() }

    // MARK: Payment (.024 confirmed)

    func paymentStatus(applicationId: UUID) async throws -> PaymentStatus {
        let dto = try await api.meetingRead(
            "payment_status",
            ApplicationIdBody(p_application_id: id(applicationId)),
            PaymentDTO.self)
        return payment(dto)
    }

    func createPaymentIntent(applicationId: UUID,
                             idempotencyKey: UUID) async throws -> PaymentIntentResult {
        let dto = try await api.meetingMutate(
            "payment_intent_create",
            ApplicationIdBody(p_application_id: id(applicationId)),
            key: idempotencyKey, PaymentIntentDTO.self)
        return PaymentIntentResult(
            intentId: dto.intentId, obligationId: dto.obligationId,
            applicationId: dto.applicationId, provider: dto.provider,
            status: PaymentIntentStatus(rawValue: dto.status),
            amountKRW: dto.amountKrw, currency: dto.currency,
            paymentDeadline: dto.paymentDeadline)
    }

    func cancelMeeting(applicationId: UUID,
                       idempotencyKey: UUID) async throws -> PaymentCancelResult {
        let dto = try await api.meetingMutate(
            "payment_cancel",
            ApplicationIdBody(p_application_id: id(applicationId)),
            key: idempotencyKey, PaymentCancelDTO.self)
        return PaymentCancelResult(
            applicationId: dto.applicationId,
            applicationStatus: ApplicationStatus(rawValue: dto.applicationStatus),
            outcome: PaymentCancelOutcome(rawValue: dto.outcome),
            payment: payment(dto.payment))
    }

    // MARK: Questions (proposed .025)

    func questions(applicationId: UUID) async throws -> QuestionList {
        let dto = try await api.meetingRead(
            "question_list",
            ApplicationIdBody(p_application_id: id(applicationId)),
            QuestionListDTO.self)
        return QuestionList(questions: dto.questions.map(question),
                            quotaUsed: dto.quotaUsed,
                            quotaLimit: dto.quotaLimit,
                            canSend: dto.canSend)
    }

    func sendQuestion(applicationId: UUID, recipientSlot: String, body: String,
                      idempotencyKey: UUID) async throws -> MeetingQuestion {
        let dto = try await api.meetingMutate(
            "question_send",
            QuestionSendBody(p_application_id: id(applicationId),
                             p_recipient_slot: recipientSlot, p_body: body),
            key: idempotencyKey, QuestionDTO.self)
        return question(dto)
    }

    func answerQuestion(applicationId: UUID, questionId: UUID, body: String,
                        idempotencyKey: UUID) async throws -> MeetingQuestion {
        let dto = try await api.meetingMutate(
            "question_answer",
            QuestionAnswerBody(p_application_id: id(applicationId),
                               p_question_id: id(questionId), p_body: body),
            key: idempotencyKey, QuestionDTO.self)
        return question(dto)
    }

    func deleteQuestion(applicationId: UUID, questionId: UUID,
                        idempotencyKey: UUID) async throws -> MeetingQuestion {
        let dto = try await api.meetingMutate(
            "question_delete",
            QuestionDeleteBody(p_application_id: id(applicationId),
                               p_question_id: id(questionId)),
            key: idempotencyKey, QuestionDTO.self)
        return question(dto)
    }

    // MARK: Chat (proposed .025)

    func chat(applicationId: UUID, cursor: String?) async throws -> ChatList {
        let dto = try await api.meetingRead(
            "chat_list",
            ChatListBody(p_application_id: id(applicationId),
                         p_cursor: FormationNullable(cursor), p_limit: 50),
            ChatListDTO.self)
        return ChatList(messages: dto.messages.map(message),
                        opensAt: dto.opensAt, closesAt: dto.closesAt,
                        readUntil: dto.readUntil, canSend: dto.canSend,
                        canRead: dto.canRead, nextCursor: dto.nextCursor)
    }

    func sendChat(applicationId: UUID, body: String,
                  idempotencyKey: UUID) async throws -> ChatMessage {
        let dto = try await api.meetingMutate(
            "chat_send",
            ChatSendBody(p_application_id: id(applicationId), p_body: body),
            key: idempotencyKey, ChatMessageDTO.self)
        return message(dto)
    }

    // MARK: Attendance (proposed .025)

    func attendance(applicationId: UUID) async throws -> AttendanceStatus {
        let dto = try await api.meetingRead(
            "attendance_status",
            ApplicationIdBody(p_application_id: id(applicationId)),
            AttendanceDTO.self)
        return attendance(dto)
    }

    func checkIn(applicationId: UUID, coordinate: CheckInCoordinate,
                 idempotencyKey: UUID) async throws -> CheckInResult {
        let dto = try await api.meetingMutate(
            "attendance_checkin",
            CheckInBody(p_application_id: id(applicationId),
                        p_latitude: coordinate.latitude,
                        p_longitude: coordinate.longitude,
                        p_accuracy_meters: coordinate.accuracyMeters),
            key: idempotencyKey, CheckInDTO.self)
        return CheckInResult(rawValue: dto.result)
    }

    func confirmCounterpart(applicationId: UUID, slot: String, attended: Bool,
                            idempotencyKey: UUID) async throws -> AttendanceStatus {
        let dto = try await api.meetingMutate(
            "attendance_confirm_counterpart",
            ConfirmBody(p_application_id: id(applicationId),
                        p_slot: slot, p_attended: attended),
            key: idempotencyKey, AttendanceDTO.self)
        return attendance(dto)
    }
}
