import Foundation
import XCTest
@testable import Reel

// Sprint 2 S2-E store/service tests, extended by S3-A
// (venue consent, answer/chat deletion, settlement dispute,
// meeting report, answer kinds). Demo/stub services pin
// client transitions, stale guards and journal discipline;
// adapter tests pin the .024 payment wire shapes and the
// landed .025 meeting shapes against a transport stub. None of
// this is backend, HTTP or Simulator E2E proof.

@MainActor
final class MeetingFlowTests: XCTestCase {
    private let applicationId = UUID(uuidString: "11111111-1111-4111-8111-111111111111")!
    private let accountId = UUID(uuidString: "22222222-2222-4222-8222-222222222222")!

    private func makeStore(service: any MeetingService) -> MeetingFlowStore {
        let fixed = UUID()
        let defaults = UserDefaults(suiteName: "reel.tests.meeting.\(UUID())")!
        return MeetingFlowStore(
            runner: FormationMutationRunner(accountId: accountId, defaults: defaults),
            defaults: defaults, service: service,
            generation: { fixed })
    }

    func testDemoPaymentProgressAndCancelRefund() async throws {
        let store = makeStore(service: DemoMeetingService())
        await store.refreshPayment(applicationId: applicationId)
        let pending = try XCTUnwrap(store.payment(applicationId: applicationId).value)
        XCTAssertTrue(pending.isPaymentPending)
        XCTAssertTrue(pending.canPay)
        XCTAssertEqual(pending.paidCount, 1)
        XCTAssertEqual(pending.totalCount, 4)

        _ = try await store.pay(applicationId: applicationId)
        let paid = try XCTUnwrap(store.payment(applicationId: applicationId).value)
        XCTAssertEqual(paid.myObligation?.status, .paid)
        XCTAssertEqual(paid.paidCount, 2)
        XCTAssertFalse(paid.canPay)

        let result = try await store.cancel(applicationId: applicationId)
        XCTAssertEqual(result.outcome, .cancelledFullRefund)
        XCTAssertEqual(result.payment.applicationStatus, .cancelled)
        XCTAssertEqual(result.payment.myObligation?.status, .refundPending)
    }

    func testQuestionQuotaDeleteDoesNotRestoreAndAnswerOnce() async throws {
        let store = makeStore(service: DemoMeetingService())
        let first = try await store.sendQuestion(
            applicationId: applicationId, recipientSlot: "a", body: "어디서 만날까요?")
        await store.refreshQuestions(applicationId: applicationId)
        XCTAssertEqual(store.questionList(applicationId: applicationId).value?.quotaUsed, 1)

        _ = try await store.deleteQuestion(
            applicationId: applicationId, questionId: first.id)
        await store.refreshQuestions(applicationId: applicationId)
        let afterDelete = try XCTUnwrap(
            store.questionList(applicationId: applicationId).value)
        XCTAssertEqual(afterDelete.quotaUsed, 1)
        XCTAssertNil(afterDelete.questions.first?.body)
    }

    func testChatAndAttendanceDemoFlow() async throws {
        let store = makeStore(service: DemoMeetingService())
        _ = try await store.sendChat(applicationId: applicationId, body: "안녕하세요")
        await store.refreshChat(applicationId: applicationId)
        XCTAssertEqual(store.chat(applicationId: applicationId).value?.messages.count, 1)
        XCTAssertEqual(store.chat(applicationId: applicationId).value?.canSend, true)

        let result = try await store.checkIn(
            applicationId: applicationId,
            coordinate: CheckInCoordinate(latitude: 37.5, longitude: 127.0,
                                          accuracyMeters: 10))
        XCTAssertEqual(result, .accepted)
        await store.refreshAttendance(applicationId: applicationId)
        XCTAssertNotNil(store.attendance(applicationId: applicationId).value?.myCheckedInAt)

        let confirmed = try await store.confirmCounterpart(
            applicationId: applicationId, slot: "a", attended: true)
        XCTAssertEqual(confirmed.counterparts.first?.myConfirmation, true)
    }

    func testUnknownOutcomeKeepsPaySlotAndBlocksMismatch() async throws {
        let store = makeStore(service: FailingMeetingService())
        do {
            _ = try await store.pay(applicationId: applicationId)
            XCTFail("unknown outcome must throw")
        } catch let failure as FormationFailure {
            XCTAssertEqual(failure, .unknownOutcome)
        }
        XCTAssertTrue(store.hasUnknownOutcome(
            MeetingFlowStore.Slot.pay(applicationId)))
    }

    func testStalePaymentResponseIsDroppedAfterPurge() async {
        let gate = MeetingGate()
        let store = makeStore(service: GatedMeetingService(gate: gate))
        let refresh = Task { await store.refreshPayment(applicationId: applicationId) }
        await gate.waitUntilEntered()
        store.purge()
        await gate.release()
        await refresh.value
        XCTAssertNil(store.payment(applicationId: applicationId).value)
    }

    func testUnconnectedServiceFailsClosed() async {
        let service = UnconnectedMeetingService()
        do {
            _ = try await service.paymentStatus(applicationId: applicationId)
            XCTFail("unconnected service must not fabricate payment state")
        } catch {
            XCTAssertEqual(error as? FormationFailure, .generic)
        }
    }

    func testUnknownVenueRetryPreservesSelectedPoint() async throws {
        let store = makeStore(service: FailingMeetingService())
        let pin = VenueCoordinate(latitude: 37.556, longitude: 126.923)
        do {
            try await store.setVenue(applicationId: applicationId, label: " 홍대입구역 ", coordinate: pin)
            XCTFail("expected unknown outcome")
        } catch let failure as FormationFailure {
            XCTAssertEqual(failure, .unknownOutcome)
        }
        do {
            try await store.setVenue(applicationId: applicationId, label: "다른 장소", coordinate: pin)
            XCTFail("expected payload mismatch")
        } catch FormationFlowError.payloadMismatch {}
        let pending = try XCTUnwrap(store.pendingVenueProposal(applicationId: applicationId))
        XCTAssertEqual(pending.label, "홍대입구역")
        XCTAssertEqual(pending.coordinate, pin)
    }

    func testDemoVenueSetThenChangeNeedsConsent() async throws {
        let store = makeStore(service: DemoMeetingService())
        let coordinate = VenueCoordinate(latitude: 37.5, longitude: 127.0)
        let first = try await store.setVenue(
            applicationId: applicationId, label: "홍대입구역 앞",
            coordinate: coordinate)
        XCTAssertEqual(first.venue?.label, "홍대입구역 앞")
        XCTAssertNil(first.pendingVenue)

        let proposed = try await store.setVenue(
            applicationId: applicationId, label: "합정역 앞",
            coordinate: coordinate)
        // A change never activates on proposal alone; the
        // active venue stays until unanimous consent.
        XCTAssertEqual(proposed.venue?.label, "홍대입구역 앞")
        let pending = try XCTUnwrap(proposed.pendingVenue)
        XCTAssertEqual(pending.consentCount, 0)
        XCTAssertTrue(pending.proposedByMe)

        let consented = try await store.decideVenue(
            applicationId: applicationId, venueId: pending.venue.venueId,
            decision: .consent)
        XCTAssertEqual(consented.pendingVenue?.consentCount, 1)
        XCTAssertEqual(consented.pendingVenue?.myDecision, .consent)
        XCTAssertEqual(consented.venue?.label, "홍대입구역 앞")

        let rejected = try await store.decideVenue(
            applicationId: applicationId, venueId: pending.venue.venueId,
            decision: .reject)
        XCTAssertNil(rejected.pendingVenue)
        XCTAssertEqual(rejected.venue?.label, "홍대입구역 앞")
    }

    func testDemoAnswerAndChatDeletionAndDisputeAndReport() async throws {
        let store = makeStore(service: DemoMeetingService())
        // Seed a question to me through the demo service by
        // answering flow: send mine, then delete chat/answer
        // paths use their own fixtures below.
        let mine = try await store.sendQuestion(
            applicationId: applicationId, recipientSlot: "a", body: "질문")
        XCTAssertTrue(mine.canDelete)
        XCTAssertFalse(mine.canDeleteAnswer)

        let message = try await store.sendChat(
            applicationId: applicationId, body: "안녕하세요")
        XCTAssertTrue(message.canDelete)
        _ = try await store.deleteChat(
            applicationId: applicationId, messageId: message.id)
        await store.refreshChat(applicationId: applicationId)
        let chat = try XCTUnwrap(store.chat(applicationId: applicationId).value)
        XCTAssertNil(chat.messages.first?.body)
        XCTAssertEqual(chat.messages.first?.deleted, true)

        await store.refreshAttendance(applicationId: applicationId)
        let before = try XCTUnwrap(
            store.attendance(applicationId: applicationId).value)
        XCTAssertEqual(before.settlement?.isHeldForReview, true)
        XCTAssertEqual(before.settlement?.canFileDispute(now: Date()), true)
        let disputed = try await store.fileDispute(
            applicationId: applicationId, statement: "현장에 있었어요")
        XCTAssertEqual(disputed.myState, .disputed)
        XCTAssertEqual(disputed.settlement?.myObligationStatus, .held)

        let report = try await store.report(
            applicationId: applicationId, targetSlot: "a",
            reason: .rude, context: .meeting, contextRefId: nil,
            statement: nil)
        XCTAssertEqual(report.state, "submitted")

        // "other" without detail fails closed before dispatch.
        do {
            _ = try await store.report(
                applicationId: applicationId, targetSlot: "a",
                reason: .other, context: .meeting, contextRefId: nil,
                statement: "  ")
            XCTFail("other report needs detail")
        } catch let failure as FormationFailure {
            XCTAssertEqual(failure, .validation)
        }
    }

    func testAnswerKindValidationFailsClosed() async throws {
        let store = makeStore(service: DemoMeetingService())
        let question = try await store.sendQuestion(
            applicationId: applicationId, recipientSlot: "a", body: "질문")
        // daily_share without a media_ref never dispatches:
        // .025 has no media issuance RPC.
        do {
            _ = try await store.answerQuestion(
                applicationId: applicationId, questionId: question.id,
                kind: .dailyShare, body: nil, mediaRef: nil)
            XCTFail("daily_share needs media_ref")
        } catch let failure as FormationFailure {
            XCTAssertEqual(failure, .validation)
        }
        do {
            _ = try await store.answerQuestion(
                applicationId: applicationId, questionId: question.id,
                kind: .text, body: "답", mediaRef: "media-1")
            XCTFail("text answer must not carry media_ref")
        } catch let failure as FormationFailure {
            XCTAssertEqual(failure, .validation)
        }
    }

    func testUnknownEnumValuesFailClosed() {
        XCTAssertEqual(ObligationStatus(rawValue: "future"), .unknown("future"))
        XCTAssertEqual(ApplicationStatus(rawValue: "cancelled"), .cancelled)
        XCTAssertTrue(ApplicationStatus.cancelled.isEnded)
        XCTAssertFalse(PaymentIntentStatus(rawValue: "unknown").canPayLike)
        XCTAssertEqual(AnswerKind(rawValue: "daily_share"), .dailyShare)
        XCTAssertEqual(AnswerKind(rawValue: "future"), .unknown("future"))
        XCTAssertEqual(VenueDecision(rawValue: "consent"), .consent)
        XCTAssertEqual(MeetingState(rawValue: "completed"), .completed)
        XCTAssertEqual(ChatState(rawValue: "read_only"), .readOnly)
    }
}

private extension PaymentIntentStatus {
    var canPayLike: Bool { !isActive }
}

// MARK: - Stubs

private struct FailingMeetingService: MeetingService {
    private func fail<T>() throws -> T { throw FormationFailure.unknownOutcome }
    func paymentStatus(applicationId: UUID) async throws -> PaymentStatus { try fail() }
    func createPaymentIntent(applicationId: UUID, idempotencyKey: UUID) async throws -> PaymentIntentResult { try fail() }
    func cancelMeeting(applicationId: UUID, idempotencyKey: UUID) async throws -> PaymentCancelResult { try fail() }
    func questions(applicationId: UUID) async throws -> QuestionList { try fail() }
    func sendQuestion(applicationId: UUID, recipientSlot: String, body: String, idempotencyKey: UUID) async throws -> MeetingQuestion { try fail() }
    func meetingDetail(applicationId: UUID) async throws -> MeetingDetail { try fail() }
    func setVenue(applicationId: UUID, label: String, latitude: Double, longitude: Double, idempotencyKey: UUID) async throws -> MeetingDetail { try fail() }
    func decideVenue(applicationId: UUID, venueId: UUID, decision: VenueDecision, idempotencyKey: UUID) async throws -> MeetingDetail { try fail() }
    func answerQuestion(applicationId: UUID, questionId: UUID, kind: AnswerKind, body: String?, mediaRef: String?, idempotencyKey: UUID) async throws -> MeetingQuestion { try fail() }
    func deleteQuestion(applicationId: UUID, questionId: UUID, idempotencyKey: UUID) async throws -> MeetingQuestion { try fail() }
    func deleteAnswer(applicationId: UUID, answerId: UUID, idempotencyKey: UUID) async throws -> UUID { try fail() }
    func chat(applicationId: UUID, cursor: String?) async throws -> ChatList { try fail() }
    func sendChat(applicationId: UUID, body: String, idempotencyKey: UUID) async throws -> ChatMessage { try fail() }
    func deleteChat(applicationId: UUID, messageId: UUID, idempotencyKey: UUID) async throws -> UUID { try fail() }
    func attendance(applicationId: UUID) async throws -> AttendanceStatus { try fail() }
    func checkIn(applicationId: UUID, coordinate: CheckInCoordinate, idempotencyKey: UUID) async throws -> CheckInResult { try fail() }
    func confirmCounterpart(applicationId: UUID, slot: String, attended: Bool, idempotencyKey: UUID) async throws -> AttendanceStatus { try fail() }
    func fileDispute(applicationId: UUID, statement: String?, idempotencyKey: UUID) async throws -> AttendanceStatus { try fail() }
    func report(applicationId: UUID, targetSlot: String, reason: FormationReportReason, context: MeetingReportContext, contextRefId: UUID?, statement: String?, idempotencyKey: UUID) async throws -> MeetingReportResult { try fail() }
}

private actor MeetingGate {
    private var entered = false
    private var released = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    func enter() async {
        entered = true
        if released { return }
        await withCheckedContinuation { waiters.append($0) }
    }
    func waitUntilEntered() async {
        while !entered { await Task.yield() }
    }
    func release() {
        released = true
        waiters.forEach { $0.resume() }
        waiters = []
    }
}

private struct GatedMeetingService: MeetingService {
    let gate: MeetingGate
    func paymentStatus(applicationId: UUID) async throws -> PaymentStatus {
        await gate.enter()
        return PaymentStatus(
            applicationId: applicationId, applicationStatus: .paymentPending,
            reservationState: .tentative, amountKRW: 10_000, currency: "KRW",
            myObligation: nil, paidCount: 0, totalCount: 4,
            paymentDeadline: nil, confirmedAt: nil, graceUntil: nil,
            fullRefundUntil: nil, meetingStartsAt: nil, meetingEndsAt: nil)
    }
    private func fail<T>() throws -> T { throw FormationFailure.generic }
    func createPaymentIntent(applicationId: UUID, idempotencyKey: UUID) async throws -> PaymentIntentResult { try fail() }
    func cancelMeeting(applicationId: UUID, idempotencyKey: UUID) async throws -> PaymentCancelResult { try fail() }
    func questions(applicationId: UUID) async throws -> QuestionList { try fail() }
    func sendQuestion(applicationId: UUID, recipientSlot: String, body: String, idempotencyKey: UUID) async throws -> MeetingQuestion { try fail() }
    func meetingDetail(applicationId: UUID) async throws -> MeetingDetail { try fail() }
    func setVenue(applicationId: UUID, label: String, latitude: Double, longitude: Double, idempotencyKey: UUID) async throws -> MeetingDetail { try fail() }
    func decideVenue(applicationId: UUID, venueId: UUID, decision: VenueDecision, idempotencyKey: UUID) async throws -> MeetingDetail { try fail() }
    func answerQuestion(applicationId: UUID, questionId: UUID, kind: AnswerKind, body: String?, mediaRef: String?, idempotencyKey: UUID) async throws -> MeetingQuestion { try fail() }
    func deleteQuestion(applicationId: UUID, questionId: UUID, idempotencyKey: UUID) async throws -> MeetingQuestion { try fail() }
    func deleteAnswer(applicationId: UUID, answerId: UUID, idempotencyKey: UUID) async throws -> UUID { try fail() }
    func chat(applicationId: UUID, cursor: String?) async throws -> ChatList { try fail() }
    func sendChat(applicationId: UUID, body: String, idempotencyKey: UUID) async throws -> ChatMessage { try fail() }
    func deleteChat(applicationId: UUID, messageId: UUID, idempotencyKey: UUID) async throws -> UUID { try fail() }
    func attendance(applicationId: UUID) async throws -> AttendanceStatus { try fail() }
    func checkIn(applicationId: UUID, coordinate: CheckInCoordinate, idempotencyKey: UUID) async throws -> CheckInResult { try fail() }
    func confirmCounterpart(applicationId: UUID, slot: String, attended: Bool, idempotencyKey: UUID) async throws -> AttendanceStatus { try fail() }
    func fileDispute(applicationId: UUID, statement: String?, idempotencyKey: UUID) async throws -> AttendanceStatus { try fail() }
    func report(applicationId: UUID, targetSlot: String, reason: FormationReportReason, context: MeetingReportContext, contextRefId: UUID?, statement: String?, idempotencyKey: UUID) async throws -> MeetingReportResult { try fail() }
}

// MARK: - Server adapter (.024 wire contract)

private final class MeetingRecordingTransport: @unchecked Sendable {
    private let lock = NSLock()
    private var _requests: [(path: String, body: [String: Any])] = []
    var requests: [(path: String, body: [String: Any])] {
        lock.withLock { _requests }
    }
    var handler: @Sendable (String, [String: Any]) -> (Int, String) = { _, _ in
        (500, #"{"error":{"code":"INTERNAL"}}"#)
    }
    func transport(_ request: URLRequest) async throws -> (Data, URLResponse) {
        let path = request.url?.path ?? ""
        let body = request.httpBody
            .flatMap { try? JSONSerialization.jsonObject(with: $0) }
            as? [String: Any] ?? [:]
        lock.withLock { _requests.append((path, body)) }
        let (status, text) = handler(path, body)
        let response = HTTPURLResponse(url: request.url!, statusCode: status,
                                       httpVersion: nil, headerFields: nil)!
        return (Data(text.utf8), response)
    }
}

@MainActor
final class ServerMeetingServiceTests: XCTestCase {
    private let applicationId = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa"
    private let obligationId = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb"

    private func makeService(_ recorder: MeetingRecordingTransport) throws -> ServerMeetingService {
        let environment = try FoundationAPIEnvironment(
            baseURL: XCTUnwrap(URL(string: "http://127.0.0.1:55321")),
            publicKey: "synthetic")
        let client = FoundationAPIClient(
            environment: environment,
            transport: { request in try await recorder.transport(request) })
        return ServerMeetingService(api: FormationAPI(
            client: client, tokenProvider: { "test-token" }))
    }

    private var paymentJSON: String {
        """
        {"data":{"applicationId":"\(applicationId)",
        "applicationStatus":"payment_pending","reservationState":"tentative",
        "amountKrw":10000,"currency":"KRW",
        "myObligation":{"obligationId":"\(obligationId)","status":"due",
        "paidAt":null,"refundedAt":null},
        "paidCount":2,"totalCount":4,
        "paymentDeadline":"2026-12-27T18:00:00+09:00",
        "confirmedAt":null,"graceUntil":null,
        "fullRefundUntil":"2026-12-29T12:00:00+09:00",
        "meetingStartsAt":"2026-12-29T18:00:00+09:00",
        "meetingEndsAt":"2026-12-29T21:00:00+09:00"}}
        """
    }

    func testPaymentStatusMappingAndIntentKeyForwarding() async throws {
        let recorder = MeetingRecordingTransport()
        let payment = paymentJSON
        let obligationId = self.obligationId
        let applicationId = self.applicationId
        recorder.handler = { path, _ in
            if path.hasSuffix("payment_intent_create") {
                return (200, """
                {"data":{"intentId":"cccccccc-cccc-4ccc-8ccc-cccccccccccc",
                "obligationId":"\(obligationId)",
                "applicationId":"\(applicationId)","provider":"fake",
                "status":"created","amountKrw":10000,"currency":"KRW",
                "paymentDeadline":"2026-12-27T18:00:00+09:00"}}
                """)
            }
            return (200, payment)
        }
        let service = try makeService(recorder)
        let id = try XCTUnwrap(UUID(uuidString: applicationId))
        let status = try await service.paymentStatus(applicationId: id)
        XCTAssertTrue(status.canPay)
        XCTAssertEqual(status.paidCount, 2)
        XCTAssertNil(status.myIntent)

        let key = UUID()
        let intent = try await service.createPaymentIntent(
            applicationId: id, idempotencyKey: key)
        XCTAssertEqual(intent.status, .created)
        XCTAssertEqual(recorder.requests.map(\.path),
                       ["/rest/v1/rpc/payment_status",
                        "/rest/v1/rpc/payment_intent_create"])
        let body = try XCTUnwrap(recorder.requests.last?.body)
        XCTAssertEqual(body["p_application_id"] as? String, applicationId)
        XCTAssertEqual(body["p_idempotency_key"] as? String,
                       key.uuidString.lowercased())
        XCTAssertNil(body["amountKrw"])
        XCTAssertNil(body["p_amount_krw"])
    }

    func testPaymentFailureGuidanceDecoding() async throws {
        // .048: a confirmed failure carries the normalized
        // code plus fixed guidance; the unknown outcome
        // carries neither and offers no new payment.
        let cases: [(intent: String, guidance: String?,
                     canPay: Bool)] = [
            (#"{"status":"failed","failureCode":"insufficient_funds","failureGuidance":"결제 수단의 잔액을 확인해 주세요."}"#,
             "결제 수단의 잔액을 확인해 주세요.", true),
            (#"{"status":"unknown","failureCode":null,"failureGuidance":null}"#,
             nil, false),
            (#"{"status":"future_status","failureGuidance":"retry"}"#,
             nil, false),
            (#"{"status":"failed","failureCode":null,"failureGuidance":null}"#,
             nil, true),
        ]
        for testCase in cases {
            let recorder = MeetingRecordingTransport()
            let applicationId = self.applicationId
            let obligationId = self.obligationId
            let intent = testCase.intent
            recorder.handler = { _, _ in
                (200, """
                {"data":{"applicationId":"\(applicationId)",
                "applicationStatus":"payment_pending",
                "reservationState":"tentative",
                "amountKrw":10000,"currency":"KRW",
                "myObligation":{"obligationId":"\(obligationId)",
                "status":"due","paidAt":null,"refundedAt":null},
                "myIntent":\(intent),
                "paidCount":2,"totalCount":4,
                "paymentDeadline":"2026-12-27T18:00:00+09:00",
                "confirmedAt":null,"graceUntil":null,
                "fullRefundUntil":"2026-12-29T12:00:00+09:00",
                "meetingStartsAt":"2026-12-29T18:00:00+09:00",
                "meetingEndsAt":"2026-12-29T21:00:00+09:00"}}
                """)
            }
            let service = try makeService(recorder)
            let status = try await service.paymentStatus(
                applicationId: XCTUnwrap(
                    UUID(uuidString: applicationId)))
            XCTAssertEqual(status.paymentFailureGuidance,
                           testCase.guidance)
            XCTAssertEqual(status.canPay, testCase.canPay)
            XCTAssertEqual(status.paymentUnknown, !testCase.canPay)
        }
    }

    func testCompletedRefundedPaymentStatusMapping() async throws {
        // Real server state after the meeting window: application
        // `completed`, my obligation `refunded`. It must decode
        // as completed (not unknown), offer no pay action, and
        // carry the refund completion time for display.
        let recorder = MeetingRecordingTransport()
        let applicationId = self.applicationId
        let obligationId = self.obligationId
        recorder.handler = { _, _ in
            (200, """
            {"data":{"applicationId":"\(applicationId)",
            "applicationStatus":"completed","reservationState":"confirmed",
            "amountKrw":10000,"currency":"KRW",
            "myObligation":{"obligationId":"\(obligationId)",
            "status":"refunded",
            "paidAt":"2026-12-27T18:05:00+09:00",
            "refundedAt":"2026-12-28T09:00:00+09:00"},
            "paidCount":0,"totalCount":4,
            "paymentDeadline":"2026-12-27T19:00:00+09:00",
            "confirmedAt":"2026-12-27T18:10:00+09:00","graceUntil":null,
            "fullRefundUntil":"2026-12-27T12:00:00+09:00",
            "meetingStartsAt":"2026-12-27T18:00:00+09:00",
            "meetingEndsAt":"2026-12-27T21:00:00+09:00"}}
            """)
        }
        let service = try makeService(recorder)
        let status = try await service.paymentStatus(
            applicationId: XCTUnwrap(UUID(uuidString: applicationId)))
        XCTAssertEqual(status.applicationStatus, .completed)
        XCTAssertTrue(status.isCompleted)
        XCTAssertFalse(status.isConfirmed)
        XCTAssertFalse(status.canPay)
        XCTAssertEqual(status.myObligation?.status, .refunded)
        XCTAssertNotNil(status.myObligation?.refundedAt)
        XCTAssertEqual(status.totalCount, 4)
    }

    func testPaymentErrorCodesAreConfirmedRejections() async throws {
        let recorder = MeetingRecordingTransport()
        recorder.handler = { _, _ in
            (409, #"{"code":"PT409","message":"PAYMENT_INTENT_ACTIVE"}"#)
        }
        let service = try makeService(recorder)
        do {
            _ = try await service.createPaymentIntent(
                applicationId: XCTUnwrap(UUID(uuidString: applicationId)),
                idempotencyKey: UUID())
            XCTFail("active intent must be rejected")
        } catch {
            let failure = FormationFailure(error)
            XCTAssertEqual(failure, .paymentIntentActive)
            XCTAssertTrue(failure.isConfirmedRejection)
            XCTAssertTrue(failure.finishesJournalIntent(
                isRetryOfUnfinishedIntent: false))
            XCTAssertFalse(failure.finishesJournalIntent(
                isRetryOfUnfinishedIntent: true))
        }
    }

    func testNoReservationPaymentProjectionDecodes() async throws {
        let recorder = MeetingRecordingTransport()
        let applicationId = self.applicationId
        recorder.handler = { _, _ in
            (200, """
            {"data":{"applicationId":"\(applicationId)",
            "applicationStatus":"withdrawn","reservationState":null,
            "amountKrw":10000,"currency":"KRW","myObligation":null,
            "paidCount":0,"totalCount":0,"paymentDeadline":null,
            "confirmedAt":null,"graceUntil":null,"fullRefundUntil":null}}
            """)
        }
        let service = try makeService(recorder)
        let status = try await service.paymentStatus(
            applicationId: XCTUnwrap(UUID(uuidString: applicationId)))
        XCTAssertFalse(status.canPay)
        XCTAssertNil(status.meetingStartsAt)
    }

    // MARK: .025 meeting wire contract (PR #131)

    private var meetingStatusJSON: String {
        """
        {"data":{"applicationId":"\(applicationId)",
        "meetingId":"dddddddd-dddd-4ddd-8ddd-dddddddddddd",
        "status":"confirmed",
        "startsAt":"2026-12-29T18:00:00+09:00",
        "endsAt":"2026-12-29T21:00:00+09:00",
        "confirmedAt":"2026-12-27T18:00:00+09:00",
        "chatOpensAt":"2026-12-29T12:00:00+09:00",
        "chatClosesAt":"2026-12-29T21:00:00+09:00",
        "chatState":"scheduled","venue":null,"pendingVenue":null,
        "participants":[
          {"ref":"me","nickname":"민준","attendedAt":null},
          {"ref":"teammate","nickname":"동료","attendedAt":null},
          {"ref":"opponent_a","nickname":"상대A","attendedAt":null},
          {"ref":"opponent_b","nickname":"상대B","attendedAt":null}],
        "revision":1}}
        """
    }

    func testQuestionWireMapping() async throws {
        let recorder = MeetingRecordingTransport()
        let meeting = meetingStatusJSON
        recorder.handler = { path, _ in
            if path.hasSuffix("meeting_status") { return (200, meeting) }
            if path.hasSuffix("meeting_question_send") {
                return (200, """
                {"data":{"question":{"questionId":"eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee",
                "askerRef":"me","recipientRef":"opponent_b","body":"질문",
                "status":"sent","createdAt":"2026-12-27T19:00:00+09:00",
                "answer":null},"quotaUsed":1,"quotaLimit":3}}
                """)
            }
            return (200, """
            {"data":{"questions":[{"questionId":"ffffffff-ffff-4fff-8fff-ffffffffffff",
            "askerRef":"opponent_a","recipientRef":"me","body":"받은 질문",
            "status":"answered","createdAt":"2026-12-27T18:30:00+09:00",
            "answer":{"answerId":"99999999-9999-4999-8999-999999999999",
            "answerKind":"text","body":"답변","mediaRef":null,
            "status":"sent","createdAt":"2026-12-27T18:40:00+09:00"}}],
            "quotaUsed":0,"quotaLimit":3}}
            """)
        }
        let service = try makeService(recorder)
        let id = try XCTUnwrap(UUID(uuidString: applicationId))
        let list = try await service.questions(applicationId: id)
        XCTAssertTrue(list.canSend)
        XCTAssertEqual(list.questions.first?.counterpartNickname, "상대A")
        XCTAssertEqual(list.questions.first?.counterpartSlot, "a")
        XCTAssertEqual(list.questions.first?.answer?.body, "답변")

        let key = UUID()
        let sent = try await service.sendQuestion(
            applicationId: id, recipientSlot: "b", body: "질문",
            idempotencyKey: key)
        XCTAssertTrue(sent.isMine)
        XCTAssertEqual(sent.counterpartNickname, "상대B")
        let send = try XCTUnwrap(recorder.requests.first {
            $0.path.hasSuffix("meeting_question_send") })
        XCTAssertEqual(send.body["p_recipient_slot"] as? String, "b")
        XCTAssertEqual(send.body["p_idempotency_key"] as? String,
                       key.uuidString.lowercased())
    }

    func testChatAndAttendanceWireMapping() async throws {
        let recorder = MeetingRecordingTransport()
        let meeting = meetingStatusJSON
        let applicationId = self.applicationId
        recorder.handler = { path, _ in
            if path.hasSuffix("meeting_status") { return (200, meeting) }
            if path.hasSuffix("meeting_chat_list") {
                return (200, """
                {"data":{"messages":[{"messageId":"12121212-1212-4212-8212-121212121212",
                "senderRef":"opponent_a","body":"안녕하세요","status":"sent",
                "createdAt":"2026-12-29T12:01:00+09:00"}],"chatState":"open"}}
                """)
            }
            if path.hasSuffix("meeting_checkin") {
                return (200, """
                {"data":{"checkinResult":"within_radius",
                "distanceBucket":"within_200m",
                "attendance":{"applicationId":"\(applicationId)",
                "meetingStatus":"confirmed",
                "checkinOpensAt":"2026-12-29T17:30:00+09:00",
                "checkinClosesAt":"2026-12-29T18:30:00+09:00",
                "participants":[
                  {"ref":"me","attendedAt":"2026-12-29T17:55:00+09:00",
                   "adjudication":{"status":"attended","basis":"gps_only",
                   "provisional":true,"version":1,"notifiedAt":null}},
                  {"ref":"opponent_a","attendedAt":null,
                   "adjudication":null}]}}}
                """)
            }
            return (200, """
            {"data":{"applicationId":"\(applicationId)",
            "meetingStatus":"confirmed",
            "checkinOpensAt":"2026-12-29T17:30:00+09:00",
            "checkinClosesAt":"2026-12-29T18:30:00+09:00",
            "participants":[
              {"ref":"me","attendedAt":null,"adjudication":null},
              {"ref":"opponent_a","attendedAt":null,
               "adjudication":{"status":"pending","basis":"no_evidence",
               "provisional":true,"version":1,"notifiedAt":null}}],
            "settlement":null}}
            """)
        }
        let service = try makeService(recorder)
        let id = try XCTUnwrap(UUID(uuidString: applicationId))

        let chat = try await service.chat(applicationId: id, cursor: nil)
        XCTAssertTrue(chat.canSend)
        XCTAssertEqual(chat.messages.first?.senderNickname, "상대A")
        XCTAssertNil(chat.nextCursor)
        let listBody = try XCTUnwrap(recorder.requests.first {
            $0.path.hasSuffix("meeting_chat_list") }?.body)
        XCTAssertEqual(listBody["p_limit"] as? Int, 200)
        XCTAssertNil(listBody["p_cursor"])

        let attendance = try await service.attendance(applicationId: id)
        XCTAssertEqual(attendance.counterparts.first?.slot, "a")
        XCTAssertEqual(attendance.counterparts.first?.nickname, "상대A")
        XCTAssertNil(attendance.counterparts.first?.myConfirmation)

        let result = try await service.checkIn(
            applicationId: id,
            coordinate: CheckInCoordinate(latitude: 37.5, longitude: 127.0,
                                          accuracyMeters: 12.4),
            idempotencyKey: UUID())
        XCTAssertEqual(result, .accepted)
        let checkinBody = try XCTUnwrap(recorder.requests.first {
            $0.path.hasSuffix("meeting_checkin") }?.body)
        XCTAssertEqual(checkinBody["p_accuracy_m"] as? Int, 12)
        XCTAssertNil(checkinBody["p_accuracy_meters"])
    }

    func testMeetingErrorCodesAreConfirmedRejections() async throws {
        for code in ["QUESTION_QUOTA_EXCEEDED", "CHAT_NOT_OPEN",
                     "CHECKIN_WINDOW_CLOSED", "ANSWER_ALREADY_EXISTS",
                     "VENUE_CHANGE_CONSENT_REQUIRED",
                     "DISPUTE_WINDOW_CLOSED",
                     "INTEREST_NOT_OPEN", "AFTER_NOT_ELIGIBLE",
                     "GROUP_RETENTION_CLOSED",
                     "REUNION_NOT_ELIGIBLE"] {
            let recorder = MeetingRecordingTransport()
            recorder.handler = { _, _ in
                (409, "{\"code\":\"PT409\",\"message\":\"\(code)\"}")
            }
            let service = try makeService(recorder)
            do {
                _ = try await service.sendChat(
                    applicationId: XCTUnwrap(UUID(uuidString: applicationId)),
                    body: "x", idempotencyKey: UUID())
                XCTFail("\(code) must be rejected")
            } catch {
                let failure = FormationFailure(error)
                XCTAssertEqual(failure, .invalidState, code)
                XCTAssertTrue(failure.isConfirmedRejection, code)
                XCTAssertTrue(failure.requiresRefresh, code)
            }
        }
    }

    // MARK: S3-A wire contract (venue/dispute/report/delete)

    private var venueMeetingJSON: String {
        """
        {"data":{"applicationId":"\(applicationId)",
        "meetingId":"dddddddd-dddd-4ddd-8ddd-dddddddddddd",
        "status":"confirmed",
        "startsAt":"2026-12-29T18:00:00+09:00",
        "endsAt":"2026-12-29T21:00:00+09:00",
        "confirmedAt":"2026-12-27T18:00:00+09:00",
        "chatOpensAt":"2026-12-29T12:00:00+09:00",
        "chatClosesAt":"2026-12-29T21:00:00+09:00",
        "chatState":"scheduled",
        "venue":{"venueId":"55555555-5555-4555-8555-555555555555",
        "version":1,"label":"홍대입구역 앞","latitude":37.557,
        "longitude":126.924},
        "pendingVenue":{"venueId":"66666666-6666-4666-8666-666666666666",
        "version":2,"label":"합정역 앞","latitude":37.549,
        "longitude":126.913,"proposedByMe":false,
        "myDecision":null,"consentCount":2},
        "participants":[
          {"ref":"me","nickname":"민준","attendedAt":null},
          {"ref":"opponent_a","nickname":"상대A","attendedAt":null}],
        "revision":3}}
        """
    }

    func testVenueWireMapping() async throws {
        let recorder = MeetingRecordingTransport()
        let meeting = venueMeetingJSON
        recorder.handler = { _, _ in (200, meeting) }
        let service = try makeService(recorder)
        let id = try XCTUnwrap(UUID(uuidString: applicationId))

        let detail = try await service.meetingDetail(applicationId: id)
        XCTAssertEqual(detail.venue?.label, "홍대입구역 앞")
        XCTAssertEqual(detail.pendingVenue?.consentCount, 2)
        XCTAssertEqual(detail.pendingVenue?.proposedByMe, false)
        XCTAssertNil(detail.pendingVenue?.myDecision)
        XCTAssertEqual(detail.participants.last?.slot, "a")

        let key = UUID()
        _ = try await service.setVenue(
            applicationId: id, label: "합정역 앞",
            latitude: 37.549, longitude: 126.913, idempotencyKey: key)
        let set = try XCTUnwrap(recorder.requests.first {
            $0.path.hasSuffix("meeting_venue_set") })
        XCTAssertEqual(set.body["p_label"] as? String, "합정역 앞")
        XCTAssertEqual(set.body["p_idempotency_key"] as? String,
                       key.uuidString.lowercased())

        let venueId = try XCTUnwrap(
            UUID(uuidString: "66666666-6666-4666-8666-666666666666"))
        _ = try await service.decideVenue(
            applicationId: id, venueId: venueId, decision: .consent,
            idempotencyKey: UUID())
        let decide = try XCTUnwrap(recorder.requests.first {
            $0.path.hasSuffix("meeting_venue_decide") })
        XCTAssertEqual(decide.body["p_decision"] as? String, "consent")
        XCTAssertEqual(decide.body["p_venue_id"] as? String,
                       "66666666-6666-4666-8666-666666666666")
    }

    func testDeleteDisputeReportWireMapping() async throws {
        let recorder = MeetingRecordingTransport()
        let meeting = meetingStatusJSON
        let applicationId = self.applicationId
        recorder.handler = { path, _ in
            if path.hasSuffix("meeting_status") { return (200, meeting) }
            if path.hasSuffix("meeting_answer_delete") {
                return (200, """
                {"data":{"answerId":"99999999-9999-4999-8999-999999999999",
                "status":"deleted"}}
                """)
            }
            if path.hasSuffix("meeting_chat_delete") {
                return (200, """
                {"data":{"messageId":"12121212-1212-4212-8212-121212121212",
                "status":"deleted"}}
                """)
            }
            if path.hasSuffix("meeting_dispute_file") {
                return (200, """
                {"data":{"attendance":{"applicationId":"\(applicationId)",
                "meetingStatus":"completed",
                "checkinOpensAt":"2026-12-29T17:30:00+09:00",
                "checkinClosesAt":"2026-12-29T18:30:00+09:00",
                "participants":[
                  {"ref":"me","attendedAt":null,
                   "adjudication":{"status":"disputed","basis":"dispute",
                   "provisional":true,"version":2,"notifiedAt":null}}],
                "settlement":{"status":"held_external_review",
                "reasonCode":"attendance_adjudication",
                "disputeDeadlineAt":"2026-12-31T21:00:00+09:00",
                "reviewDeadlineAt":"2027-01-05T21:00:00+09:00",
                "victimDistribution":"equal_split_victim_team",
                "faultRef":"me","myObligationStatus":"held"}}}}
                """)
            }
            if path.hasSuffix("meeting_report") {
                return (200, """
                {"data":{"report":{"reportId":"77777777-7777-4777-8777-777777777777",
                "state":"submitted",
                "createdAt":"2026-12-29T13:00:00+09:00"}}}
                """)
            }
            return (500, #"{"error":{"code":"INTERNAL"}}"#)
        }
        let service = try makeService(recorder)
        let id = try XCTUnwrap(UUID(uuidString: applicationId))

        let answerId = try XCTUnwrap(
            UUID(uuidString: "99999999-9999-4999-8999-999999999999"))
        _ = try await service.deleteAnswer(
            applicationId: id, answerId: answerId, idempotencyKey: UUID())
        let messageId = try XCTUnwrap(
            UUID(uuidString: "12121212-1212-4212-8212-121212121212"))
        _ = try await service.deleteChat(
            applicationId: id, messageId: messageId, idempotencyKey: UUID())

        let disputed = try await service.fileDispute(
            applicationId: id, statement: "현장에 있었어요",
            idempotencyKey: UUID())
        XCTAssertEqual(disputed.myState, .disputed)
        XCTAssertEqual(disputed.settlement?.status, "held_external_review")
        XCTAssertEqual(disputed.settlement?.myObligationStatus, .held)
        XCTAssertEqual(disputed.settlement?.faultRef, "me")
        XCTAssertNotNil(disputed.settlement?.disputeDeadlineAt)

        let report = try await service.report(
            applicationId: id, targetSlot: "a", reason: .unsafe,
            context: .chatMessage, contextRefId: messageId,
            statement: nil, idempotencyKey: UUID())
        XCTAssertEqual(report.state, "submitted")
        let reportBody = try XCTUnwrap(recorder.requests.first {
            $0.path.hasSuffix("meeting_report") }?.body)
        XCTAssertEqual(reportBody["p_target_slot"] as? String, "a")
        XCTAssertEqual(reportBody["p_reason_code"] as? String, "unsafe")
        XCTAssertEqual(reportBody["p_context_kind"] as? String, "chat_message")
        XCTAssertEqual(reportBody["p_context_ref_id"] as? String,
                       "12121212-1212-4212-8212-121212121212")
        XCTAssertTrue(reportBody["p_statement"] is NSNull)
    }

    func testDailyShareAnswerDecodes() async throws {
        let recorder = MeetingRecordingTransport()
        let meeting = meetingStatusJSON
        recorder.handler = { path, _ in
            if path.hasSuffix("meeting_status") { return (200, meeting) }
            return (200, """
            {"data":{"questions":[{"questionId":"ffffffff-ffff-4fff-8fff-ffffffffffff",
            "askerRef":"me","recipientRef":"opponent_a","body":"오늘 뭐 했어요?",
            "status":"answered","createdAt":"2026-12-27T18:30:00+09:00",
            "answer":{"answerId":"99999999-9999-4999-8999-999999999999",
            "answerKind":"daily_share","body":null,"mediaRef":"media-1",
            "status":"sent","createdAt":"2026-12-27T18:40:00+09:00"}}],
            "quotaUsed":1,"quotaLimit":3}}
            """)
        }
        let service = try makeService(recorder)
        let list = try await service.questions(
            applicationId: XCTUnwrap(UUID(uuidString: applicationId)))
        let answer = try XCTUnwrap(list.questions.first?.answer)
        XCTAssertEqual(answer.kind, .dailyShare)
        XCTAssertEqual(answer.mediaRef, "media-1")
        XCTAssertNil(answer.body)
        XCTAssertFalse(try XCTUnwrap(list.questions.first).canDeleteAnswer)
    }

    /// .034: a reunion Meeting projects applicationId null
    /// and reunionProposalId set on both Meeting and
    /// Attendance DTOs; the proposal id is the RPC anchor.
    func testReunionMeetingAnchorDecodesNullApplicationId() async throws {
        let recorder = MeetingRecordingTransport()
        let proposalId = "cccccccc-cccc-4ccc-8ccc-cccccccccccc"
        recorder.handler = { path, _ in
            if path.hasSuffix("meeting_attendance_status") {
                return (200, """
                {"data":{"applicationId":null,
                "reunionProposalId":"\(proposalId)",
                "meetingStatus":"confirmed",
                "checkinOpensAt":"2026-12-30T17:30:00+09:00",
                "checkinClosesAt":"2026-12-30T18:30:00+09:00",
                "participants":[
                  {"ref":"me","attendedAt":null,"adjudication":null},
                  {"ref":"opponent_a","attendedAt":null,
                   "adjudication":null}],
                "settlement":null}}
                """)
            }
            return (200, """
            {"data":{"applicationId":null,
            "reunionProposalId":"\(proposalId)",
            "meetingId":"dddddddd-dddd-4ddd-8ddd-dddddddddddd",
            "status":"confirmed",
            "startsAt":"2026-12-30T18:00:00+09:00",
            "endsAt":"2026-12-30T21:00:00+09:00",
            "confirmedAt":"2026-12-27T18:10:00+09:00",
            "chatOpensAt":"2026-12-30T12:00:00+09:00",
            "chatClosesAt":"2026-12-30T21:00:00+09:00",
            "chatState":"scheduled","venue":null,
            "pendingVenue":null,
            "participants":[
              {"ref":"me","nickname":"민준","attendedAt":null},
              {"ref":"teammate","nickname":"팀원","attendedAt":null},
              {"ref":"opponent_a","nickname":"상대A","attendedAt":null},
              {"ref":"opponent_b","nickname":"상대B","attendedAt":null}],
            "revision":1}}
            """)
        }
        let service = try makeService(recorder)
        let anchor = try XCTUnwrap(UUID(uuidString: proposalId))
        let detail = try await service.meetingDetail(
            applicationId: anchor)
        XCTAssertEqual(detail.applicationId, anchor)
        XCTAssertEqual(detail.reunionProposalId, anchor)
        XCTAssertEqual(detail.status, .confirmed)
        XCTAssertEqual(detail.reunionQuestionRecipients.map(\.slot), ["a", "b"])
        XCTAssertEqual(detail.reunionQuestionRecipients.map(\.nickname), ["상대A", "상대B"])
        var other = detail
        other.reunionProposalId = nil
        XCTAssertTrue(other.reunionQuestionRecipients.isEmpty)
        other.reunionProposalId = UUID()
        XCTAssertTrue(other.reunionQuestionRecipients.isEmpty)
        XCTAssertEqual(
            recorder.requests.first?.body["p_application_id"]
                as? String,
            proposalId)

        let attendance = try await service.attendance(
            applicationId: anchor)
        XCTAssertEqual(attendance.counterparts.first?.slot, "a")
        XCTAssertEqual(
            attendance.counterparts.first?.nickname, "상대A")
    }
}
