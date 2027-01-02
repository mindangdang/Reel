import Foundation

// Server adapter for Sprint 2 S2-E, aligned to the landed
// backend contract (handoff 16):
//
// - payment_status / payment_intent_create / payment_cancel
//   are the .024 contract (PR #129, handoff 14); .025
//   (PR #131) replaced payment_cancel semantics: outside the
//   full-refund window one person's cancel cancels the whole
//   Meeting and the outcome is `cancelled_fault_held`.
//   Amount/currency are never parameters; the journal key is
//   forwarded unchanged as p_idempotency_key.
// - meeting_status/meeting_venue_set/meeting_venue_decide/
//   meeting_question_*/meeting_answer_send/
//   meeting_answer_delete/meeting_chat_*/
//   meeting_attendance_status/meeting_checkin/
//   meeting_attendance_confirm/meeting_dispute_file/
//   meeting_report are the .025 contract (S3-A consumes the
//   venue/dispute/report/delete surfaces S2-E left unused).
//   People are addressed by opponent slot ("a"/"b") and
//   projected back as refs (me/teammate/opponent_a/
//   opponent_b); nicknames come from meeting_status
//   participants. Fields .025 does not project (myIntent,
//   myConfirmation, chat cursor) stay absent/nil and the UI
//   degrades instead of fabricating them.
//   meeting_settlement_review is service-role only in .025
//   (operator review); it is never called from the client.
// - .034: a confirmed reunion Meeting is reached through the
//   same meeting_* RPCs with the proposalId in the
//   p_application_id slot. Meeting/Attendance DTOs then
//   project applicationId null and reunionProposalId set;
//   the adapter keys MeetingDetail by that anchor.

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
        // .048: normalized code + fixed guidance, both null
        // unless the intent is a confirmed failure.
        let failureCode: String?
        let failureGuidance: String?
    }
    private struct SettlementDTO: Decodable {
        let status: String
        let reasonCode: String?
        // meeting_attendance_status projection only; absent
        // on payment_status.
        let disputeDeadlineAt: Date?
        let reviewDeadlineAt: Date?
        let victimDistribution: String?
        let faultRef: String?
        let myObligationStatus: String?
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
        // myIntent projected since .048 (absent in the
        // no-reservation projection); settlement stays
        // decodable-if-present.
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

    /// meeting_status projection (.025): the only source of
    /// participant nicknames and chat open/close instants.
    private struct MeetingParticipantDTO: Decodable {
        let ref: String
        let nickname: String?
        let attendedAt: Date?
    }
    private struct VenueDTO: Decodable {
        let venueId: UUID
        let version: Int
        let label: String
        let latitude: Double
        let longitude: Double
    }
    private struct PendingVenueDTO: Decodable {
        let venueId: UUID
        let version: Int
        let label: String
        let latitude: Double
        let longitude: Double
        let proposedByMe: Bool
        let myDecision: String?
        let consentCount: Int
    }
    private struct MeetingStatusDTO: Decodable {
        // .034: exactly one anchor is populated. A reunion
        // Meeting projects applicationId null and
        // reunionProposalId set; the proposal id is what the
        // meeting_* RPCs take in the p_application_id slot.
        let applicationId: UUID?
        let reunionProposalId: UUID?
        let status: String
        let startsAt: Date
        let endsAt: Date
        let chatOpensAt: Date
        let chatClosesAt: Date
        let chatState: String
        let venue: VenueDTO?
        let pendingVenue: PendingVenueDTO?
        let participants: [MeetingParticipantDTO]
        let revision: Int
    }

    private struct AnswerDTO: Decodable {
        let answerId: UUID
        let answerKind: String
        let body: String?
        let mediaRef: String?
        let status: String
        let createdAt: Date
    }
    private struct QuestionDTO: Decodable {
        let questionId: UUID
        let askerRef: String
        let recipientRef: String
        let body: String?
        let status: String
        let createdAt: Date
        let answer: AnswerDTO?
    }
    private struct QuestionListDTO: Decodable {
        let questions: [QuestionDTO]
        let quotaUsed: Int
        let quotaLimit: Int
    }
    private struct QuestionResultDTO: Decodable {
        let question: QuestionDTO
        let quotaUsed: Int?
        let quotaLimit: Int?
    }

    private struct ChatMessageDTO: Decodable {
        let messageId: UUID
        let senderRef: String
        let body: String?
        let status: String
        let createdAt: Date
    }
    private struct ChatListDTO: Decodable {
        let messages: [ChatMessageDTO]
        let chatState: String
    }
    private struct ChatSendDTO: Decodable {
        let message: ChatMessageDTO
    }

    private struct AdjudicationDTO: Decodable {
        let status: String
        let basis: String?
        let provisional: Bool?
        let version: Int?
        let notifiedAt: Date?
    }
    private struct AttendanceParticipantDTO: Decodable {
        let ref: String
        let attendedAt: Date?
        let adjudication: AdjudicationDTO?
    }
    private struct AttendanceDTO: Decodable {
        // .034 anchor pair, as on MeetingStatusDTO.
        let applicationId: UUID?
        let reunionProposalId: UUID?
        let meetingStatus: String
        let checkinOpensAt: Date
        let checkinClosesAt: Date
        let participants: [AttendanceParticipantDTO]
        let settlement: SettlementDTO?
    }
    private struct DeleteResultDTO: Decodable {
        let answerId: UUID?
        let messageId: UUID?
        let status: String
    }
    private struct ReportDTO: Decodable {
        struct Report: Decodable {
            let reportId: UUID
            let state: String
            let createdAt: Date
        }
        let report: Report
    }
    private struct CheckInDTO: Decodable {
        let checkinResult: String
        let distanceBucket: String?
        let attendance: AttendanceDTO
    }
    private struct ConfirmDTO: Decodable {
        let attendance: AttendanceDTO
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
    private struct AnswerSendBody: Encodable {
        let p_application_id: String
        let p_question_id: String
        let p_answer_kind: String
        let p_body: FormationNullable<String>
        let p_media_ref: FormationNullable<String>
    }
    private struct VenueSetBody: Encodable {
        let p_application_id: String
        let p_label: String
        let p_latitude: Double
        let p_longitude: Double
    }
    private struct VenueDecideBody: Encodable {
        let p_application_id: String
        let p_venue_id: String
        let p_decision: String
    }
    private struct AnswerDeleteBody: Encodable {
        let p_application_id: String
        let p_answer_id: String
    }
    private struct ChatDeleteBody: Encodable {
        let p_application_id: String
        let p_message_id: String
    }
    private struct DisputeBody: Encodable {
        let p_application_id: String
        let p_statement: FormationNullable<String>
    }
    private struct ReportBody: Encodable {
        let p_application_id: String
        let p_target_slot: String
        let p_reason_code: String
        let p_context_kind: FormationNullable<String>
        let p_context_ref_id: FormationNullable<String>
        let p_statement: FormationNullable<String>
    }
    private struct QuestionDeleteBody: Encodable {
        let p_application_id: String
        let p_question_id: String
    }
    private struct ChatListBody: Encodable {
        let p_application_id: String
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
        let p_accuracy_m: Int
    }
    private struct ConfirmBody: Encodable {
        let p_application_id: String
        let p_target_slot: String
        let p_result: String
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
                                failureCode: $0.failureCode,
                                failureGuidance: $0.failureGuidance)
            },
            settlement: dto.settlement.map { settlement($0) })
    }

    private func settlement(_ dto: SettlementDTO) -> SettlementProjection {
        SettlementProjection(
            status: dto.status, reasonCode: dto.reasonCode,
            disputeDeadlineAt: dto.disputeDeadlineAt,
            reviewDeadlineAt: dto.reviewDeadlineAt,
            victimDistribution: dto.victimDistribution,
            faultRef: dto.faultRef,
            myObligationStatus: dto.myObligationStatus
                .map(ObligationStatus.init(rawValue:)))
    }

    private func detail(
        _ dto: MeetingStatusDTO
    ) throws -> MeetingDetail {
        // A Meeting has exactly one authorized anchor.
        guard (dto.applicationId == nil) != (dto.reunionProposalId == nil),
              let anchor = dto.applicationId ?? dto.reunionProposalId else {
            throw FormationFailure.generic
        }
        return MeetingDetail(
            applicationId: anchor,
            reunionProposalId: dto.reunionProposalId,
            status: MeetingState(rawValue: dto.status),
            startsAt: dto.startsAt, endsAt: dto.endsAt,
            chatOpensAt: dto.chatOpensAt, chatClosesAt: dto.chatClosesAt,
            chatState: ChatState(rawValue: dto.chatState),
            venue: dto.venue.map {
                MeetingVenue(venueId: $0.venueId, version: $0.version,
                             label: $0.label, latitude: $0.latitude,
                             longitude: $0.longitude)
            },
            pendingVenue: dto.pendingVenue.map {
                PendingMeetingVenue(
                    venue: MeetingVenue(
                        venueId: $0.venueId, version: $0.version,
                        label: $0.label, latitude: $0.latitude,
                        longitude: $0.longitude),
                    proposedByMe: $0.proposedByMe,
                    myDecision: $0.myDecision
                        .map(VenueDecision.init(rawValue:)),
                    consentCount: $0.consentCount)
            },
            participants: dto.participants.map {
                MeetingParticipant(ref: $0.ref, nickname: $0.nickname,
                                   attendedAt: $0.attendedAt)
            },
            revision: dto.revision)
    }

    private func slot(forRef ref: String) -> String? {
        switch ref {
        case "opponent_a": "a"
        case "opponent_b": "b"
        default: nil
        }
    }

    private func nickname(forRef ref: String,
                          in meeting: MeetingStatusDTO?) -> String {
        if ref == "me" { return "나" }
        return meeting?.participants.first { $0.ref == ref }?.nickname
            ?? "상대"
    }

    private func question(_ dto: QuestionDTO,
                          meeting: MeetingStatusDTO?) -> MeetingQuestion {
        let isMine = dto.askerRef == "me"
        let counterpartRef = isMine ? dto.recipientRef : dto.askerRef
        return MeetingQuestion(
            id: dto.questionId,
            isMine: isMine,
            counterpartNickname: nickname(forRef: counterpartRef,
                                          in: meeting),
            counterpartSlot: slot(forRef: counterpartRef),
            body: dto.body,
            state: QuestionState(rawValue: dto.status),
            answer: dto.answer.map {
                MeetingAnswer(answerId: $0.answerId,
                              kind: AnswerKind(rawValue: $0.answerKind),
                              body: $0.body, mediaRef: $0.mediaRef,
                              createdAt: $0.createdAt,
                              deleted: $0.status == "deleted")
            },
            createdAt: dto.createdAt)
    }

    private func message(_ dto: ChatMessageDTO,
                         meeting: MeetingStatusDTO?) -> ChatMessage {
        ChatMessage(id: dto.messageId, isMine: dto.senderRef == "me",
                    senderNickname: nickname(forRef: dto.senderRef,
                                             in: meeting),
                    senderSlot: slot(forRef: dto.senderRef),
                    body: dto.body,
                    createdAt: dto.createdAt,
                    // deleted and purged both tombstone the body.
                    deleted: dto.status != "sent")
    }

    private func attendance(_ dto: AttendanceDTO,
                            meeting: MeetingStatusDTO?) -> AttendanceStatus {
        let mine = dto.participants.first { $0.ref == "me" }
        // UI gating only: the server re-judges the window
        // under lock (CHECKIN_WINDOW_CLOSED); the client
        // clock never decides the verdict.
        let now = Date()
        let canCheckIn = dto.meetingStatus != "cancelled"
            && now >= dto.checkinOpensAt && now <= dto.checkinClosesAt
        return AttendanceStatus(
            myState: AttendanceState(
                rawValue: mine?.adjudication?.status ?? "pending"),
            // attendedAt is stamped when adjudication first
            // reaches attended; it is the server evidence the
            // store reconciles an unknown check-in against.
            myCheckedInAt: mine?.attendedAt,
            checkInOpensAt: dto.checkinOpensAt,
            checkInClosesAt: dto.checkinClosesAt,
            canCheckIn: canCheckIn,
            counterparts: dto.participants.compactMap { participant in
                guard let slot = slot(forRef: participant.ref) else {
                    return nil
                }
                return CounterpartAttendance(
                    slot: slot,
                    nickname: nickname(forRef: participant.ref,
                                       in: meeting),
                    state: AttendanceState(
                        rawValue: participant.adjudication?.status
                            ?? "pending"),
                    // .025 does not project my own confirmation;
                    // buttons render unselected, never guessed.
                    myConfirmation: nil)
            },
            settlement: dto.settlement.map { settlement($0) })
    }

    private func id(_ value: UUID) -> String { value.uuidString.lowercased() }

    /// Nicknames/chat window live only on meeting_status.
    /// A failure here must not mask the primary read, so it
    /// degrades to placeholder nicknames instead of throwing.
    private func meetingStatus(applicationId: UUID) async -> MeetingStatusDTO? {
        try? await api.meetingRead(
            "meeting_status",
            ApplicationIdBody(p_application_id: id(applicationId)),
            MeetingStatusDTO.self)
    }

    // MARK: Meeting detail / venue (.025)

    func meetingDetail(applicationId: UUID) async throws -> MeetingDetail {
        // Unlike the nickname-degrading helper above, the
        // detail read itself must surface its failure: venue
        // state is never fabricated.
        let dto = try await api.meetingRead(
            "meeting_status",
            ApplicationIdBody(p_application_id: id(applicationId)),
            MeetingStatusDTO.self)
        let meeting = try detail(dto)
        guard meeting.applicationId == applicationId else { throw FormationFailure.generic }
        return meeting
    }

    func setVenue(applicationId: UUID, label: String,
                  latitude: Double, longitude: Double,
                  idempotencyKey: UUID) async throws -> MeetingDetail {
        // First venue activates immediately; a change opens
        // pending_consent and needs unanimous consent. The
        // returned meeting_dto says which happened.
        let dto = try await api.meetingMutate(
            "meeting_venue_set",
            VenueSetBody(p_application_id: id(applicationId),
                         p_label: label, p_latitude: latitude,
                         p_longitude: longitude),
            key: idempotencyKey, MeetingStatusDTO.self)
        return try detail(dto)
    }

    func decideVenue(applicationId: UUID, venueId: UUID,
                     decision: VenueDecision,
                     idempotencyKey: UUID) async throws -> MeetingDetail {
        let dto = try await api.meetingMutate(
            "meeting_venue_decide",
            VenueDecideBody(p_application_id: id(applicationId),
                            p_venue_id: id(venueId),
                            p_decision: decision.rawValue),
            key: idempotencyKey, MeetingStatusDTO.self)
        return try detail(dto)
    }

    // MARK: Payment (.024, cancel semantics .025)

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

    // MARK: Questions (.025)

    func questions(applicationId: UUID) async throws -> QuestionList {
        let dto = try await api.meetingRead(
            "meeting_question_list",
            ApplicationIdBody(p_application_id: id(applicationId)),
            QuestionListDTO.self)
        let meeting = await meetingStatus(applicationId: applicationId)
        // Server rule: confirmed and before ends_at, quota
        // remaining. Derived for UI gating; the server
        // re-judges on send (QUESTION_QUOTA_EXCEEDED /
        // INVALID_STATE).
        let canSend = meeting?.status == "confirmed"
            && dto.quotaUsed < dto.quotaLimit
        return QuestionList(
            questions: dto.questions.map { question($0, meeting: meeting) },
            quotaUsed: dto.quotaUsed,
            quotaLimit: dto.quotaLimit,
            canSend: canSend)
    }

    func sendQuestion(applicationId: UUID, recipientSlot: String, body: String,
                      idempotencyKey: UUID) async throws -> MeetingQuestion {
        let dto = try await api.meetingMutate(
            "meeting_question_send",
            QuestionSendBody(p_application_id: id(applicationId),
                             p_recipient_slot: recipientSlot, p_body: body),
            key: idempotencyKey, QuestionResultDTO.self)
        let meeting = await meetingStatus(applicationId: applicationId)
        return question(dto.question, meeting: meeting)
    }

    func answerQuestion(applicationId: UUID, questionId: UUID,
                        kind: AnswerKind, body: String?, mediaRef: String?,
                        idempotencyKey: UUID) async throws -> MeetingQuestion {
        // daily_share media issuance has no .025 RPC; the
        // store refuses to compose one without a mediaRef,
        // and this adapter forwards exactly what it is given
        // (server validates kind/body/media_ref combination).
        let dto = try await api.meetingMutate(
            "meeting_answer_send",
            AnswerSendBody(p_application_id: id(applicationId),
                           p_question_id: id(questionId),
                           p_answer_kind: kind.rawValue,
                           p_body: FormationNullable(body),
                           p_media_ref: FormationNullable(mediaRef)),
            key: idempotencyKey, QuestionResultDTO.self)
        let meeting = await meetingStatus(applicationId: applicationId)
        return question(dto.question, meeting: meeting)
    }

    func deleteAnswer(applicationId: UUID, answerId: UUID,
                      idempotencyKey: UUID) async throws -> UUID {
        let dto = try await api.meetingMutate(
            "meeting_answer_delete",
            AnswerDeleteBody(p_application_id: id(applicationId),
                             p_answer_id: id(answerId)),
            key: idempotencyKey, DeleteResultDTO.self)
        guard dto.status == "deleted", dto.answerId == answerId else {
            throw FormationFailure.generic
        }
        return answerId
    }

    func deleteQuestion(applicationId: UUID, questionId: UUID,
                        idempotencyKey: UUID) async throws -> MeetingQuestion {
        let dto = try await api.meetingMutate(
            "meeting_question_delete",
            QuestionDeleteBody(p_application_id: id(applicationId),
                               p_question_id: id(questionId)),
            key: idempotencyKey, QuestionResultDTO.self)
        let meeting = await meetingStatus(applicationId: applicationId)
        return question(dto.question, meeting: meeting)
    }

    // MARK: Chat (.025)

    func chat(applicationId: UUID, cursor: String?) async throws -> ChatList {
        // .025 has no cursor: the latest page (limit 200 max)
        // in ascending order. Older history beyond one page
        // is not reachable until the server adds paging, so
        // nextCursor stays nil and load-older is a no-op.
        _ = cursor
        let dto = try await api.meetingRead(
            "meeting_chat_list",
            ChatListBody(p_application_id: id(applicationId), p_limit: 200),
            ChatListDTO.self)
        let meeting = await meetingStatus(applicationId: applicationId)
        let closesAt = meeting?.chatClosesAt
        return ChatList(
            messages: dto.messages.map { message($0, meeting: meeting) },
            opensAt: meeting?.chatOpensAt,
            closesAt: closesAt,
            readUntil: closesAt?.addingTimeInterval(7 * 24 * 3600),
            canSend: dto.chatState == "open",
            canRead: dto.chatState == "open"
                || dto.chatState == "read_only",
            nextCursor: nil)
    }

    func sendChat(applicationId: UUID, body: String,
                  idempotencyKey: UUID) async throws -> ChatMessage {
        let dto = try await api.meetingMutate(
            "meeting_chat_send",
            ChatSendBody(p_application_id: id(applicationId), p_body: body),
            key: idempotencyKey, ChatSendDTO.self)
        return message(dto.message, meeting: nil)
    }

    func deleteChat(applicationId: UUID, messageId: UUID,
                    idempotencyKey: UUID) async throws -> UUID {
        let dto = try await api.meetingMutate(
            "meeting_chat_delete",
            ChatDeleteBody(p_application_id: id(applicationId),
                           p_message_id: id(messageId)),
            key: idempotencyKey, DeleteResultDTO.self)
        guard dto.status == "deleted", dto.messageId == messageId else {
            throw FormationFailure.generic
        }
        return messageId
    }

    // MARK: Attendance (.025)

    func attendance(applicationId: UUID) async throws -> AttendanceStatus {
        let dto = try await api.meetingRead(
            "meeting_attendance_status",
            ApplicationIdBody(p_application_id: id(applicationId)),
            AttendanceDTO.self)
        let meeting = await meetingStatus(applicationId: applicationId)
        return attendance(dto, meeting: meeting)
    }

    func checkIn(applicationId: UUID, coordinate: CheckInCoordinate,
                 idempotencyKey: UUID) async throws -> CheckInResult {
        let dto = try await api.meetingMutate(
            "meeting_checkin",
            CheckInBody(p_application_id: id(applicationId),
                        p_latitude: coordinate.latitude,
                        p_longitude: coordinate.longitude,
                        p_accuracy_m: Int(coordinate.accuracyMeters.rounded())),
            key: idempotencyKey, CheckInDTO.self)
        // within_radius/outside_radius/inconclusive; a closed
        // window is the CHECKIN_WINDOW_CLOSED error instead.
        switch dto.checkinResult {
        case "within_radius": return .accepted
        case "outside_radius": return .tooFar
        case "inconclusive": return .inconclusive
        default: return CheckInResult(rawValue: dto.checkinResult)
        }
    }

    func confirmCounterpart(applicationId: UUID, slot: String, attended: Bool,
                            idempotencyKey: UUID) async throws -> AttendanceStatus {
        let dto = try await api.meetingMutate(
            "meeting_attendance_confirm",
            ConfirmBody(p_application_id: id(applicationId),
                        p_target_slot: slot,
                        p_result: attended ? "attended" : "absent"),
            key: idempotencyKey, ConfirmDTO.self)
        let meeting = await meetingStatus(applicationId: applicationId)
        return attendance(dto.attendance, meeting: meeting)
    }

    // MARK: Settlement dispute / report (.025)

    func fileDispute(applicationId: UUID, statement: String?,
                     idempotencyKey: UUID) async throws -> AttendanceStatus {
        // Consume-only settlement surface: filing marks my
        // adjudication disputed and holds my obligation; the
        // review itself is operator-side
        // (meeting_settlement_review, service-role only).
        let dto = try await api.meetingMutate(
            "meeting_dispute_file",
            DisputeBody(p_application_id: id(applicationId),
                        p_statement: FormationNullable(statement)),
            key: idempotencyKey, ConfirmDTO.self)
        let meeting = await meetingStatus(applicationId: applicationId)
        return attendance(dto.attendance, meeting: meeting)
    }

    func report(applicationId: UUID, targetSlot: String,
                reason: FormationReportReason,
                context: MeetingReportContext, contextRefId: UUID?,
                statement: String?,
                idempotencyKey: UUID) async throws -> MeetingReportResult {
        // The server validates that the referenced surface
        // belongs to this Meeting and involves the target;
        // a forged linkage is an existence-hiding 404.
        let dto = try await api.meetingMutate(
            "meeting_report",
            ReportBody(p_application_id: id(applicationId),
                       p_target_slot: targetSlot,
                       p_reason_code: reason.rawValue,
                       p_context_kind: FormationNullable(context.rawValue),
                       p_context_ref_id: FormationNullable(
                           contextRefId.map { id($0) }),
                       p_statement: FormationNullable(statement)),
            key: idempotencyKey, ReportDTO.self)
        return MeetingReportResult(reportId: dto.report.reportId,
                                   state: dto.report.state,
                                   createdAt: dto.report.createdAt)
    }
}
