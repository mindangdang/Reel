import Foundation
import XCTest
@testable import Reel

/// A local-only XCTest client. The coordinator sends one request at a time
/// over loopback. The simulator contacts Auth, PostgREST and Edge directly.
@MainActor
final class Sprint3SimulatorTests: XCTestCase {
    private struct Request: Decodable {
        let path: String
        let method: String
        let type: String
        let apiKey: String
        let token: String?
        let body: Data?
        let account: UUID?
        let replay: Bool
        let loseResponse: Bool
        let foreignReplay: Bool
        let reunionQuestion: Bool
        let reunionCancel: Bool
    }

    private enum JourneyFailure: Error { case missingJournal, unlockedCancellation }

    private struct Reply: Encodable {
        let status: Int
        let body: Data
        let key: UUID?
        let cacheControl: String?
        let contentType: String?
        let photoKind: String?
    }

    func testLocalJourney() async throws {
        guard let address = ProcessInfo.processInfo.environment["REEL_SPRINT3_CHANNEL"] else {
            throw XCTSkip("Run with run-sprint3-simulators.sh")
        }
        let channel = try XCTUnwrap(URL(string: address))
        guard channel.scheme == "http", channel.host == "127.0.0.1" else {
            return XCTFail("Local channel required")
        }
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        var poll = URLRequest(url: channel, timeoutInterval: 300)
        poll.httpMethod = "POST"
        while true {
            let (data, response) = try await session.data(for: poll)
            let status = try XCTUnwrap(response as? HTTPURLResponse).statusCode
            if status == 204 { return }
            guard status == 200 else { return XCTFail("Coordinator unavailable") }
            let input = try JSONDecoder().decode(Request.self, from: data)
            let target = try XCTUnwrap(URL(string: "http://127.0.0.1:55321" + input.path))
            guard target.host == "127.0.0.1", target.port == 55321 else {
                return XCTFail("Only the local Foundation stack is permitted")
            }
            var request = URLRequest(url: target)
            request.httpMethod = input.method
            request.setValue(input.apiKey, forHTTPHeaderField: "apikey")
            request.setValue(input.type, forHTTPHeaderField: "Content-Type")
            if let token = input.token {
                request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
            }
            request.httpBody = input.body
            if input.loseResponse || input.replay || input.reunionCancel || input.reunionQuestion {
                poll.httpBody = try JSONEncoder().encode(try await nativeRequest(input))
                continue
            }
            if input.foreignReplay {
                let account = try XCTUnwrap(input.account)
                let body = try JSONDecoder().decode([String: UUID].self, from: XCTUnwrap(input.body))
                let slot = GroupFlowStore.Slot.payReunion(try XCTUnwrap(body["p_proposal_id"]))
                XCTAssertFalse(MutationJournal(defaults: .standard, account: account).pendingSlots().contains(slot))
            }
            let (bytes, result) = try await FoundationAPIClient.defaultTransport(request)
            let http = try XCTUnwrap(result as? HTTPURLResponse)
            let code = http.statusCode
            poll.httpBody = try JSONEncoder().encode(Reply(
                status: code, body: bytes, key: nil,
                cacheControl: http.value(forHTTPHeaderField: "Cache-Control"),
                contentType: http.value(forHTTPHeaderField: "Content-Type"),
                photoKind: http.value(forHTTPHeaderField: "X-Photo-Kind")))
        }
    }

    // Run the production adapters and account-scoped journal. Suppress only the
    // committed response, before the client can decode it or finish its slot.
    private actor Capture {
        var reply: Reply?

        func send(_ request: URLRequest, input: Request) async throws -> (Data, URLResponse) {
            let (bytes, response) = try await FoundationAPIClient.defaultTransport(request)
            if request.url?.path == input.path {
                let http = try XCTUnwrap(response as? HTTPURLResponse)
                let fields = try JSONDecoder().decode([String: String].self, from: XCTUnwrap(request.httpBody))
                let key = try XCTUnwrap(fields["p_idempotency_key"].flatMap(UUID.init(uuidString:)))
                reply = Reply(status: http.statusCode, body: input.loseResponse ? Data() : bytes,
                              key: key, cacheControl: nil, contentType: nil, photoKind: nil)
                if input.loseResponse && http.statusCode == 200 { throw FoundationAPIError.transport }
            }
            return (bytes, response)
        }
    }

    private func nativeRequest(_ input: Request) async throws -> Reply {
        let token = try XCTUnwrap(input.token)
        let account = try XCTUnwrap(input.account)
        let fields = try JSONDecoder().decode([String: String].self, from: XCTUnwrap(input.body))
        let environment = try FoundationAPIEnvironment(
            baseURL: XCTUnwrap(URL(string: "http://127.0.0.1:55321")), publicKey: input.apiKey)
        let capture = Capture()
        let client = FoundationAPIClient(environment: environment) { request in
            try await capture.send(request, input: input)
        }
        let api = FormationAPI(client: client, tokenProvider: { token })
        if input.reunionQuestion {
            let id = try XCTUnwrap(fields["p_application_id"].flatMap(UUID.init(uuidString:)))
            let meeting = ServerMeetingService(api: api)
            let detail = try await meeting.meetingDetail(applicationId: id)
            let slot = try XCTUnwrap(fields["p_recipient_slot"])
            XCTAssertEqual(detail.reunionQuestionRecipients.compactMap(\.slot).sorted(), ["a", "b"])
            XCTAssertTrue(detail.reunionQuestionRecipients.contains { $0.slot == slot })
            let before = try await meeting.questions(applicationId: id)
            XCTAssertTrue(before.canSend)
            let question = try await meeting.sendQuestion(
                applicationId: id, recipientSlot: slot, body: XCTUnwrap(fields["p_body"]),
                idempotencyKey: XCTUnwrap(fields["p_idempotency_key"].flatMap(UUID.init(uuidString:))))
            XCTAssertEqual(question.counterpartSlot, slot)
            let after = try await meeting.questions(applicationId: id)
            XCTAssertEqual(after.quotaRemaining, before.quotaRemaining - 1)
        } else {
            let id = try XCTUnwrap(fields["p_proposal_id"].flatMap(UUID.init(uuidString:)))
            let epoch = UUID()
            let store = GroupFlowStore(
                runner: FormationMutationRunner(accountId: account, defaults: .standard),
                defaults: .standard, service: ServerGroupService(api: api), generation: { epoch })
            let slot = GroupFlowStore.Slot.payReunion(id)
            if input.loseResponse {
                let events = try await ServerInboxService(api: api).list(limit: 100)
                XCTAssertTrue(events.contains {
                    $0.eventType == "payment.needed" && $0.destinationId == id && $0.destinationKind == .reunion
                })
                do {
                    _ = try await store.payReunion(proposalId: id)
                    XCTFail("The committed reply should have been lost")
                } catch {
                    XCTAssertEqual(FormationFailure(error), .unknownOutcome)
                }
                XCTAssertTrue(store.hasUnknownOutcome(slot))
                XCTAssertTrue(UserDefaults.standard.synchronize())
            } else if input.replay {
                guard store.hasUnknownOutcome(slot) else {
                    throw JourneyFailure.missingJournal
                }
                await store.refreshProposal(id: id)
                let proposal = try XCTUnwrap(store.proposal(id: id).value)
                await store.refreshGroup(id: proposal.groupId)
                await store.refreshProposals(groupId: proposal.groupId)
                let group = try XCTUnwrap(store.group(id: proposal.groupId).value)
                XCTAssertEqual(group.status, .dissolved)
                XCTAssertFalse(group.canProposeReunion)
                XCTAssertTrue(group.showsReunions(store.proposalList(groupId: group.id).value ?? []))
                let meeting = ServerMeetingService(api: api)
                let detail = try await meeting.meetingDetail(applicationId: id)
                XCTAssertEqual(detail.reunionProposalId, id)
                let attendance = try await meeting.attendance(applicationId: id)
                XCTAssertEqual(attendance.counterparts.count, 2)
                let events = try await ServerInboxService(api: api).list(limit: 100)
                XCTAssertFalse(events.contains {
                    $0.eventType == "payment.needed" && $0.destinationId == id
                })
                await store.refreshPayment(proposalId: id)
                let paid = try XCTUnwrap(store.payment(proposalId: id).value)
                XCTAssertEqual(paid.myObligation?.status, .paid)
                do {
                    _ = try await store.cancelReunion(proposalId: id)
                    throw JourneyFailure.unlockedCancellation
                } catch {
                    XCTAssertEqual(FormationFailure(error), .invalidState)
                }
                let restored = try await store.payReunion(proposalId: id)
                XCTAssertEqual(restored.intentId, paid.myIntent?.intentId)
                XCTAssertFalse(store.hasUnknownOutcome(slot))
                XCTAssertTrue(store.payment(proposalId: id).value?.canCancel(now: Date()) == true)
            } else {
                XCTAssertFalse(store.hasUnknownOutcome(slot))
                let result = try await store.cancelReunion(proposalId: id)
                XCTAssertEqual(result.payment.status, .cancelled)
            }
        }
        let reply = await capture.reply
        return try XCTUnwrap(reply)
    }
}
