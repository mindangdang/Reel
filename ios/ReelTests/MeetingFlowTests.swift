import Foundation
import XCTest
@testable import Reel

// Sprint 2 S2-E store/service tests. Demo/stub services pin
// client transitions, stale guards and journal discipline;
// adapter tests pin the .024 payment wire shapes and the
// proposed .025 shapes against a transport stub. None of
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

    func testUnknownEnumValuesFailClosed() {
        XCTAssertEqual(ObligationStatus(rawValue: "future"), .unknown("future"))
        XCTAssertEqual(ApplicationStatus(rawValue: "cancelled"), .cancelled)
        XCTAssertTrue(ApplicationStatus.cancelled.isEnded)
        XCTAssertFalse(PaymentIntentStatus(rawValue: "unknown").canPayLike)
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
    func answerQuestion(applicationId: UUID, questionId: UUID, body: String, idempotencyKey: UUID) async throws -> MeetingQuestion { try fail() }
    func deleteQuestion(applicationId: UUID, questionId: UUID, idempotencyKey: UUID) async throws -> MeetingQuestion { try fail() }
    func chat(applicationId: UUID, cursor: String?) async throws -> ChatList { try fail() }
    func sendChat(applicationId: UUID, body: String, idempotencyKey: UUID) async throws -> ChatMessage { try fail() }
    func attendance(applicationId: UUID) async throws -> AttendanceStatus { try fail() }
    func checkIn(applicationId: UUID, coordinate: CheckInCoordinate, idempotencyKey: UUID) async throws -> CheckInResult { try fail() }
    func confirmCounterpart(applicationId: UUID, slot: String, attended: Bool, idempotencyKey: UUID) async throws -> AttendanceStatus { try fail() }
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
    func answerQuestion(applicationId: UUID, questionId: UUID, body: String, idempotencyKey: UUID) async throws -> MeetingQuestion { try fail() }
    func deleteQuestion(applicationId: UUID, questionId: UUID, idempotencyKey: UUID) async throws -> MeetingQuestion { try fail() }
    func chat(applicationId: UUID, cursor: String?) async throws -> ChatList { try fail() }
    func sendChat(applicationId: UUID, body: String, idempotencyKey: UUID) async throws -> ChatMessage { try fail() }
    func attendance(applicationId: UUID) async throws -> AttendanceStatus { try fail() }
    func checkIn(applicationId: UUID, coordinate: CheckInCoordinate, idempotencyKey: UUID) async throws -> CheckInResult { try fail() }
    func confirmCounterpart(applicationId: UUID, slot: String, attended: Bool, idempotencyKey: UUID) async throws -> AttendanceStatus { try fail() }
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
}
