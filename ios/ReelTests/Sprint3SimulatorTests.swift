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
    }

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
        var poll = URLRequest(url: channel, timeoutInterval: 120)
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
            let journal = try verifyJournal(input, request: &request)
            if input.loseResponse {
                // Flush before XCTest terminates the host for the relaunch.
                XCTAssertTrue(UserDefaults.standard.synchronize())
            }
            let (bytes, result) = try await FoundationAPIClient.defaultTransport(request)
            let http = try XCTUnwrap(result as? HTTPURLResponse)
            let code = http.statusCode
            if let journal, code == 200, !input.loseResponse {
                journal.store.finish(journal.slot)
            }
            // Drop the response before it reaches the caller or clears the journal.
            poll.httpBody = try JSONEncoder().encode(Reply(
                status: code, body: input.loseResponse ? Data() : bytes, key: journal?.key,
                cacheControl: http.value(forHTTPHeaderField: "Cache-Control"),
                contentType: http.value(forHTTPHeaderField: "Content-Type"),
                photoKind: http.value(forHTTPHeaderField: "X-Photo-Kind")))
        }
    }

    private func verifyJournal(_ input: Request, request: inout URLRequest) throws
        -> (store: MutationJournal, slot: String, key: UUID)? {
        guard input.path == "/rest/v1/rpc/reunion_payment_intent_create",
              let account = input.account else { return nil }
        var body = try JSONDecoder().decode([String: UUID].self, from: XCTUnwrap(input.body))
        let proposal = try XCTUnwrap(body["p_proposal_id"])
        let slot = "reunion_payment_intent_create." + proposal.uuidString
        let store = MutationJournal(defaults: .standard, account: account)
        guard store.pendingSlots().contains(slot) == input.replay else {
            throw NSError(domain: "Unexpected pending journal state", code: 1)
        }
        // Send the other account's exact key for the unauthorized replay probe.
        if input.foreignReplay { return nil }
        let key = try store.key(slot, proposal)
        body["p_idempotency_key"] = key
        request.httpBody = try JSONEncoder().encode(body)
        return (store, slot, key)
    }
}
