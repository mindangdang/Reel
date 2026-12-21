#if DEBUG
import UIKit
import XCTest
@testable import Reel

private final class OnboardingMemoryStore: SessionStore, @unchecked Sendable {
    private let lock = NSLock()
    private var saved: AuthSession?
    func load() throws -> AuthSession? { lock.withLock { saved } }
    func save(_ session: AuthSession) throws { lock.withLock { saved = session } }
    func clear() throws { lock.withLock { saved = nil } }
}

@MainActor
final class LocalOnboardingIntegrationTests: XCTestCase {
    private func domain(_ name: String = UUID().uuidString) -> UserDefaults {
        UserDefaults(suiteName: "reel.tests.local." + name)!
    }

    func testJournalRetainsSameIntentAcrossInstancesAndSeparatesAccounts() throws {
        let defaults = domain(), a = UUID(), b = UUID()
        let first = LocalMutationJournal(defaults: defaults, account: a)
        defer { first.clear(); LocalMutationJournal(defaults: defaults, account: b).clear() }
        let body = FoundationOnboardingAPI.Save(p_patch: FoundationProfilePatch(nickname: "합성"), p_revision: 1)
        let key = try first.key("profile_save", body)
        let reopened = LocalMutationJournal(defaults: defaults, account: a)
        XCTAssertEqual(try reopened.key("profile_save", body), key)
        XCTAssertNotEqual(try LocalMutationJournal(defaults: defaults, account: b).key("profile_save", body), key)
        XCTAssertNotEqual(try reopened.key("profile_save", FoundationOnboardingAPI.Save(p_patch: FoundationProfilePatch(nickname: "새 값"), p_revision: 1)), key)
        let changed = try reopened.key("profile_save", body)
        XCTAssertNotEqual(changed, key)
        reopened.finish("profile_save")
        XCTAssertNotEqual(try reopened.key("profile_save", body), changed)
    }

    func testLiteralRPCKeysAndNoUnapprovedFields() async throws {
        let environment = try FoundationAPIEnvironment(baseURL: XCTUnwrap(URL(string: "http://127.0.0.1:55321")), publicKey: "sb_publishable_mock")
        let key = UUID()
        let client = FoundationAPIClient(environment: environment) { request in
            XCTAssertEqual(request.url?.path, "/rest/v1/rpc/profile_save")
            let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
            XCTAssertEqual(Set(body.keys), ["p_patch", "p_revision", "p_idempotency_key"])
            XCTAssertEqual(body["p_idempotency_key"] as? String, key.uuidString.lowercased())
            let patch = try XCTUnwrap(body["p_patch"] as? [String: Any])
            XCTAssertEqual(Set(patch.keys), ["nickname", "age", "gender"])
            return (Data(#"{"data":{"revision":4}}"#.utf8),
                    try XCTUnwrap(HTTPURLResponse(url: XCTUnwrap(request.url), statusCode: 200, httpVersion: nil, headerFields: nil)))
        }
        let response = try await FoundationOnboardingAPI(client: client).mutate(
            "profile_save", body: FoundationOnboardingAPI.Save(p_patch: FoundationProfilePatch(nickname: "합성", age: 23, gender: "other"), p_revision: 3),
            token: "synthetic", key: key, as: FoundationOnboardingAPI.Revision.self)
        XCTAssertEqual(response.revision, 4)
    }

    func testStaleAndRevisionErrorsAreNotCollapsed() async throws {
        for code in ["CONSENT_VERSION_STALE", "VERSION_CONFLICT", "DEMOGRAPHICS_CHANGE_PENDING"] {
            let environment = try FoundationAPIEnvironment(baseURL: XCTUnwrap(URL(string: "http://127.0.0.1:55321")), publicKey: "sb_publishable_mock")
            let client = FoundationAPIClient(environment: environment) { request in
                (Data("{\"code\":\"PT409\",\"message\":\"\(code)\"}".utf8),
                 try XCTUnwrap(HTTPURLResponse(url: XCTUnwrap(request.url), statusCode: 409, httpVersion: nil, headerFields: nil)))
            }
            do {
                _ = try await FoundationOnboardingAPI(client: client).read("profile_get", token: "synthetic", as: FoundationProfile.self)
                XCTFail("expected server error")
            } catch let error as FoundationAPIError {
                XCTAssertEqual(error, .server(code: code, status: 409))
            }
        }
    }

    func testPNGIsBoundedAndContainsNoMetadata() throws {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 24, height: 24)).image { ctx in
            UIColor.red.setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 24, height: 24))
        }
        let png = try LocalProfilePNG.encode(image)
        XCTAssertLessThanOrEqual(png.count, 5 * 1024 * 1024)
        XCTAssertNotNil(UIImage(data: png))
        let bytes = [UInt8](png)
        var pos = 8, types: [String] = []
        while pos + 12 <= bytes.count {
            let size = bytes[pos..<pos+4].reduce(0) { ($0 << 8) | Int($1) }
            types.append(String(decoding: bytes[pos+4..<pos+8], as: UTF8.self))
            pos += 12 + size
        }
        XCTAssertEqual(types.first, "IHDR")
        XCTAssertEqual(types.last, "IEND")
        XCTAssertTrue(Set(types).isSubset(of: ["IHDR", "IDAT", "IEND"]))
        XCTAssertEqual(pos, bytes.count)
    }

    func testRoutingFromServerMissingItemsNotVerification() {
        let cap = IdentityCapability(accountId: UUID(), authTier: "authenticated", registrationComplete: false,
                                     passStatus: "not_started", faceStatus: "not_started", accountState: "normal",
                                     profileAllowed: true, formationAllowed: false, matchingEligible: false,
                                     missingItems: ["PASS_REQUIRED", "FACE_VERIFICATION_REQUIRED"])
        let profile = FoundationProfile(nickname: nil, intro: nil, region: nil, age: nil, gender: nil,
                                        verifiedAge: nil, verifiedGender: nil, candidatePhotoDisclosure: true,
                                        revision: 0, interestIds: [], photoId: nil, pendingPhotoId: nil)
        let cases: [([String], LocalOnboardingStage)] = [
            (["CONSENT_REQUIRED", "PHOTO_REQUIRED"], .consent), (["REGION_REQUIRED"], .step(.region)),
            (["NICKNAME_REQUIRED"], .step(.nickname)), (["INTRO_REQUIRED"], .step(.bio)),
            (["INTERESTS_REQUIRED"], .step(.interests)), (["PHOTO_REQUIRED"], .step(.face)),
            ([], .review), (["UNKNOWN"], .loading)
        ]
        for (missing, expected) in cases {
            XCTAssertEqual(LocalOnboardingStage.from(RegistrationIntent(capability: cap, consents: [], profile: profile, missingItems: missing)), expected)
        }
    }

    func testRestrictedStatusDoesNotFetchGeneralProfile() async throws {
        let subject = UUID()
        let environment = try FoundationAPIEnvironment(baseURL: XCTUnwrap(URL(string: "http://127.0.0.1:55321")), publicKey: "sb_publishable_mock")
        let controller = try LocalOnboardingController(environment: environment, transport: { request in
            let path = try XCTUnwrap(request.url?.path)
            let data: Data
            if path == "/auth/v1/token" {
                data = try JSONSerialization.data(withJSONObject: ["access_token":"synthetic", "refresh_token":"refresh",
                    "expires_at":Date().addingTimeInterval(3600).timeIntervalSince1970, "user":["id":subject.uuidString]])
            } else {
                XCTAssertEqual(path, "/rest/v1/rpc/account_status_get")
                data = Data(#"{"data":{"accountState":"underage","deletionRequested":false}}"#.utf8)
            }
            return (data, try XCTUnwrap(HTTPURLResponse(url: XCTUnwrap(request.url), statusCode: 200, httpVersion: nil, headerFields: nil)))
        }, store: OnboardingMemoryStore(), defaults: domain())
        controller.signIn(email: "synthetic@example.invalid", password: "synthetic")
        try await wait(controller)
        XCTAssertEqual(controller.stage, .restricted)
        XCTAssertEqual(controller.status?.accountState, "underage")
        XCTAssertNil(controller.intent)
        XCTAssertNil(controller.photoBytes)
    }

    private func wait(_ controller: LocalOnboardingController) async throws {
        for _ in 0..<400 {
            if !controller.busy { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTFail("onboarding request did not finish")
    }

    // Opt-in actual simulator test. The synthetic account must be fresh,
    // generated by the local fixture helper, never a production account.
    func testLiveLocalVerticalSliceWhenConfigured() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let publicKey = env["REEL_LOCAL_PUBLIC_KEY"], let email = env["REEL_LOCAL_TEST_EMAIL"],
              let password = env["REEL_LOCAL_TEST_PASSWORD"] else { throw XCTSkip("Requires isolated local Supabase and fresh synthetic account") }
        let environment = try FoundationAPIEnvironment(baseURL: XCTUnwrap(URL(string: "http://127.0.0.1:55321")), publicKey: publicKey)
        let store = KeychainSessionStore(service: "reel.tests.live." + UUID().uuidString)
        defer { try? store.clear() }
        let defaults = domain()
        let first = try LocalOnboardingController(environment: environment, store: store, defaults: defaults)
        first.signIn(email: email, password: password); try await wait(first)
        XCTAssertEqual(first.stage, .consent, first.message ?? "")
        let policies = try XCTUnwrap(first.intent?.consents)
        first.saveConsents(Set(policies.filter(\.required).map(\.id))); try await wait(first)
        XCTAssertEqual(first.stage, .step(.region), first.message ?? "")
        first.form.setRegionName("마포구"); first.saveStep(.region); try await wait(first)
        XCTAssertEqual(first.stage, .step(.nickname), first.message ?? "")
        // Recreate the controller/session actor, using only its Keychain state.
        let restarted = try LocalOnboardingController(environment: environment, store: store, defaults: defaults)
        restarted.restore(); try await wait(restarted)
        XCTAssertEqual(restarted.stage, .step(.nickname), restarted.message ?? "")
        XCTAssertEqual(restarted.form.region, "마포구")
        restarted.form.nickname = "합성"; restarted.saveStep(.nickname); try await wait(restarted)
        restarted.form.bio = "합성 테스트 프로필입니다"; restarted.saveStep(.bio); try await wait(restarted)
        restarted.form.interests = ["coffee", "book", "run"]; restarted.saveStep(.interests); try await wait(restarted)
        XCTAssertEqual(restarted.stage, .step(.face), restarted.message ?? "")
        let image = UIGraphicsImageRenderer(size: CGSize(width: 32, height: 32)).image { ctx in
            UIColor.blue.setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 32, height: 32))
        }
        restarted.upload(image); try await wait(restarted)
        XCTAssertEqual(restarted.stage, .review, restarted.message ?? "")
        XCTAssertNotNil(restarted.photoBytes)
        restarted.complete(); try await wait(restarted)
        XCTAssertEqual(restarted.stage, .ready, restarted.message ?? "")
        XCTAssertEqual(restarted.intent?.capability.matchingEligible, false)
        restarted.setDisclosure(false); try await wait(restarted)
        XCTAssertEqual(restarted.intent?.profile.candidatePhotoDisclosure, false)
        restarted.signOut(); try await wait(restarted)
        XCTAssertNil(restarted.photoBytes)
        XCTAssertNil(try store.load())
    }
}
#endif
