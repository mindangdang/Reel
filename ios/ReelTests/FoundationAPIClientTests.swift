import Foundation
import XCTest
@testable import Reel

@MainActor
final class FoundationAPIClientTests: XCTestCase {
    private struct Input: Codable { let value: Int }
    private struct Output: Codable, Equatable { let authenticated: Bool }

    private func environment() throws -> FoundationAPIEnvironment {
        try FoundationAPIEnvironment(baseURL: XCTUnwrap(URL(string: "http://127.0.0.1:55321")), publicKey: "synthetic")
    }

    func testAnswerMediaReadBypassesURLCache() async throws {
        let client = FoundationAPIClient(environment: try environment()) { request in
            XCTAssertEqual(request.cachePolicy, .reloadIgnoringLocalCacheData)
            XCTAssertEqual(request.httpMethod, "GET")
            return (Data(), try XCTUnwrap(HTTPURLResponse(
                url: XCTUnwrap(request.url), statusCode: 403, httpVersion: nil, headerFields: nil)))
        }
        do {
            _ = try await client.answerMediaEdge(queryItems: [], png: nil, bearer: "synthetic")
            XCTFail("Expected authorization failure")
        } catch let error as FoundationAPIError {
            XCTAssertEqual(error, .server(code: "RESOURCE_NOT_FOUND", status: 403))
        }
    }

    func testBearerAndKey() async throws {
        let key = UUID()
        let client = FoundationAPIClient(environment: try environment()) { request in
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer synthetic")
            XCTAssertEqual(request.url?.path, "/rest/v1/rpc/foundation_context")
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
            XCTAssertEqual(body["idempotency_key"] as? String, key.uuidString.lowercased())
            return (Data(#"{"data":{"authenticated":true}}"#.utf8),
                    try XCTUnwrap(HTTPURLResponse(url: XCTUnwrap(request.url), statusCode: 200, httpVersion: nil, headerFields: nil)))
        }
        let result = try await client.rpc("foundation_context", body: Input(value: 2), bearer: "synthetic", idempotencyKey: key, response: Output.self)
        XCTAssertEqual(result, Output(authenticated: true))
    }

    func testPersistedErrorAndCancellation() async throws {
        let client = FoundationAPIClient(environment: try environment()) { request in
            (Data(#"{"error":{"code":"INVALID_STATE","message":"private"}} "#.utf8),
             try XCTUnwrap(HTTPURLResponse(url: XCTUnwrap(request.url), statusCode: 200, httpVersion: nil, headerFields: nil)))
        }
        do {
            _ = try await client.rpc("foundation_context", body: Input(value: 2), bearer: "synthetic", response: Output.self)
            XCTFail("Expected business rejection")
        } catch let error as FoundationAPIError {
            XCTAssertEqual(error, .server(code: "INVALID_STATE", status: 409))
            XCTAssertFalse(error.mayRetrySameRequest(isRead: true, idempotencyKey: nil))
        }
        let cancelled = FoundationAPIClient(environment: try environment()) { _ in throw URLError(.cancelled) }
        do {
            _ = try await cancelled.rpc("foundation_context", body: Input(value: 2), bearer: "synthetic", response: Output.self)
            XCTFail("Expected cancellation")
        } catch is CancellationError {}
    }

    func testRetryRequiresReadOrOriginalWriteKey() {
        XCTAssertFalse(FoundationAPIError.transientTransport.mayRetrySameRequest(isRead: false, idempotencyKey: nil))
        XCTAssertTrue(FoundationAPIError.transientTransport.mayRetrySameRequest(isRead: false, idempotencyKey: UUID()))
        XCTAssertFalse(FoundationAPIError.transport.mayRetrySameRequest(isRead: true, idempotencyKey: nil))
        XCTAssertFalse(FoundationAPIError.server(code: "INVALID_STATE", status: 409).mayRetrySameRequest(isRead: true, idempotencyKey: nil))
    }

    func testHTTPSRequiredOutsideLoopback() throws {
        XCTAssertThrowsError(try FoundationAPIEnvironment(baseURL: XCTUnwrap(URL(string: "http://example.com")), publicKey: "synthetic"))
    }
}
