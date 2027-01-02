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

private actor OnboardingResponseGate {
    private var waiter: CheckedContinuation<Void, Never>?
    func hold() async { await withCheckedContinuation { waiter = $0 } }
    func waiting() -> Bool { waiter != nil }
    func release() { waiter?.resume(); waiter = nil }
}

private struct OnboardingTestEnvelope<T: Encodable>: Encodable { let data: T }

private actor PhotoRetryFixture {
    let account = UUID()
    let old = UUID()
    let replacement = UUID()
    let oldPNG: Data
    let catalog: [String]
    private var reserved = false
    private var committed = false
    private var attemptedBytes: Data?
    private(set) var reserveCount = 0
    private(set) var uploadCount = 0

    init(oldPNG: Data, catalog: [String]) { self.oldPNG = oldPNG; self.catalog = catalog }

    private func envelope<T: Encodable>(_ value: T) throws -> Data {
        try JSONEncoder().encode(OnboardingTestEnvelope(data: value))
    }

    func respond(_ request: URLRequest) throws -> (Data, URLResponse) {
        let url = try XCTUnwrap(request.url)
        var status = 200
        var headers: [String: String] = [:]
        let cap = IdentityCapability(accountId: account, authTier: "user", registrationComplete: true,
            passStatus: "not_started", faceStatus: "not_started", accountState: "normal", profileAllowed: true,
            formationAllowed: true, matchingEligible: false, missingItems: ["PASS_REQUIRED"])
        let profile = FoundationProfile(nickname: "합성", intro: "합성 테스트 프로필", region: "마포구",
            age: nil, gender: nil, verifiedAge: nil, verifiedGender: nil, candidatePhotoDisclosure: true,
            revision: 1, interestIds: ["coffee", "book", "run"], photoId: committed ? replacement : old,
            pendingPhotoId: reserved && !committed ? replacement : nil)
        let data: Data
        switch url.path {
        case "/auth/v1/token":
            data = try JSONSerialization.data(withJSONObject: ["access_token":"synthetic", "refresh_token":"refresh",
                "expires_at":Date().addingTimeInterval(3600).timeIntervalSince1970, "user":["id":account.uuidString]])
        case "/rest/v1/rpc/account_status_get":
            data = Data(#"{"data":{"accountState":"normal","deletionRequested":false}}"#.utf8)
        case "/rest/v1/rpc/identity_ensure_account", "/rest/v1/rpc/identity_context":
            data = try envelope(cap)
        case "/rest/v1/rpc/interest_catalog":
            data = try envelope(catalog)
        case "/rest/v1/rpc/policy_consent_get":
            data = Data(#"{"data":[]}"#.utf8)
        case "/rest/v1/rpc/profile_get":
            data = try envelope(profile)
        case "/rest/v1/rpc/registration_intent_get":
            data = try envelope(RegistrationIntent(capability: cap, consents: [], profile: profile, missingItems: []))
        case "/rest/v1/rpc/profile_photo_reserve":
            reserveCount += 1
            reserved = true
            data = try envelope(["photoId":replacement])
        case "/functions/v1/profile-photo":
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer synthetic")
            let id = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first?.value
            if request.httpMethod == "POST" {
                XCTAssertEqual(id, replacement.uuidString.lowercased())
                XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "image/png")
                let bytes = try XCTUnwrap(request.httpBody)
                uploadCount += 1
                if let attemptedBytes { XCTAssertEqual(bytes, attemptedBytes) } else { attemptedBytes = bytes }
                if uploadCount == 1 {
                    status = 503
                    data = Data(#"{"error":{"code":"PROVIDER_UNAVAILABLE","message":"redacted"}}"#.utf8)
                } else { data = Data(#"{"data":{"uploaded":true}}"#.utf8) }
            } else {
                XCTAssertEqual(id, (committed ? replacement : old).uuidString.lowercased())
                headers = ["Content-Type":"image/png"]
                if committed { data = try XCTUnwrap(attemptedBytes) } else { data = oldPNG }
            }
        case "/rest/v1/rpc/profile_photo_commit":
            XCTAssertEqual(uploadCount, 2)
            committed = true
            data = Data(#"{"data":{"committed":true}}"#.utf8)
        default:
            XCTFail("Unexpected path: " + url.path); throw FoundationAPIError.invalidResponse
        }
        return (data, try XCTUnwrap(HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: headers)))
    }
}

@MainActor
final class LocalOnboardingIntegrationTests: XCTestCase {
    private func domain(_ name: String = UUID().uuidString) -> UserDefaults {
        UserDefaults(suiteName: "reel.tests.local." + name)!
    }

    func testHTTPSWithoutIdentityProviderDoesNotUseLocalAuth() throws {
        let environment = try FoundationAPIEnvironment(
            baseURL: XCTUnwrap(URL(string: "https://example.invalid")), publicKey: "sb_publishable_mock")
        let controller = try ServerOnboardingController(
            environment: environment, transport: { _ in
                XCTFail("No requests are allowed without a configured identity provider")
                throw FoundationAPIError.configuration
            }, store: OnboardingMemoryStore(), defaults: domain())

        controller.restore()
        controller.signIn(email: "synthetic@example.invalid", password: "synthetic")
        XCTAssertFalse(controller.authenticationAvailable)
        XCTAssertEqual(controller.stage, .login)
        XCTAssertFalse(controller.busy)
        XCTAssertNil(controller.intent)
        XCTAssertNil(controller.homeStore)
    }

    func testJournalRetainsSameIntentAcrossInstancesAndSeparatesAccounts() throws {
        let defaults = domain(), a = UUID(), b = UUID()
        let first = LocalMutationJournal(defaults: defaults, account: a)
        defer {
            first.eraseForAccountDeletion()
            LocalMutationJournal(defaults: defaults, account: b).eraseForAccountDeletion()
        }
        let body = FoundationOnboardingAPI.Save(p_patch: FoundationProfilePatch(nickname: "합성"), p_revision: 1)
        let key = try first.key("profile_save", body)
        let reopened = LocalMutationJournal(defaults: defaults, account: a)
        XCTAssertEqual(try reopened.key("profile_save", body), key)
        XCTAssertNotEqual(try LocalMutationJournal(defaults: defaults, account: b).key("profile_save", body), key)
        // Owner Decision B: while the intent is unfinished, a changed
        // payload must not mint a new key (the original may have
        // committed); the preserved key stays available for the
        // explicit same-payload retry.
        XCTAssertThrowsError(try reopened.key(
            "profile_save",
            FoundationOnboardingAPI.Save(p_patch: FoundationProfilePatch(nickname: "새 값"), p_revision: 1))
        ) { XCTAssertEqual($0 as? MutationJournalError, .pendingPayloadMismatch) }
        XCTAssertEqual(try reopened.key("profile_save", body), key)
        // Only a confirmed outcome finishes the intent; a changed
        // payload is a new intent with a new key after that.
        reopened.finish("profile_save")
        let changed = try reopened.key(
            "profile_save",
            FoundationOnboardingAPI.Save(p_patch: FoundationProfilePatch(nickname: "새 값"), p_revision: 1))
        XCTAssertNotEqual(changed, key)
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
        let account = UUID()
        let environment = try FoundationAPIEnvironment(baseURL: XCTUnwrap(URL(string: "http://127.0.0.1:55321")), publicKey: "sb_publishable_mock")
        let controller = try LocalOnboardingController(environment: environment, transport: { request in
            let path = try XCTUnwrap(request.url?.path)
            let data: Data
            if path == "/auth/v1/token" {
                data = try JSONSerialization.data(withJSONObject: ["access_token":"synthetic", "refresh_token":"refresh",
                    "expires_at":Date().addingTimeInterval(3600).timeIntervalSince1970, "user":["id":subject.uuidString]])
            } else if path == "/rest/v1/rpc/account_status_get" {
                data = Data(#"{"data":{"accountState":"underage","deletionRequested":false}}"#.utf8)
            } else {
                // E1c Q6 identity binding only; no general profile,
                // intent, or Formation read may follow.
                XCTAssertEqual(path, "/rest/v1/rpc/identity_context")
                data = Data("""
                {"data":{"accountId":"\(account.uuidString)",
                "authTier":"user","registrationComplete":true,
                "passStatus":"not_started","faceStatus":"not_started",
                "accountState":"underage","profileAllowed":false,
                "formationAllowed":false,"matchingEligible":false,
                "missingItems":["ACCOUNT_RESTRICTED"]}}
                """.utf8)
            }
            return (data, try XCTUnwrap(HTTPURLResponse(url: XCTUnwrap(request.url), statusCode: 200, httpVersion: nil, headerFields: nil)))
        }, store: OnboardingMemoryStore(), defaults: domain())
        controller.signIn(email: "synthetic@example.invalid", password: "synthetic")
        try await wait(controller)
        XCTAssertEqual(controller.stage, .restricted)
        XCTAssertEqual(controller.status?.accountState, "underage")
        XCTAssertNil(controller.intent)
        XCTAssertNil(controller.photoBytes)
        XCTAssertNil(controller.homeStore)
        XCTAssertEqual(controller.safetyStore?.accountId, account)
    }

    func testAccountSwitchDiscardsLateOldPhotoAndProfile() async throws {
        let gate = OnboardingResponseGate()
        let a = UUID(), b = UUID(), photo = UUID()
        let environment = try FoundationAPIEnvironment(baseURL: XCTUnwrap(URL(string: "http://127.0.0.1:55321")), publicKey: "sb_publishable_mock")
        let catalog = InterestCategory.all.flatMap(\.items)
        let png = try LocalProfilePNG.encode(UIGraphicsImageRenderer(size: CGSize(width: 16, height: 16)).image { ctx in
            UIColor.blue.setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 16, height: 16))
        })
        let transport: FoundationAPIClient.Transport = { request in
            let path = try XCTUnwrap(request.url?.path)
            let first = request.value(forHTTPHeaderField: "Authorization") == "Bearer a-token"
            let capability = IdentityCapability(accountId: first ? a : b, authTier: "user", registrationComplete: first,
                passStatus: "not_started", faceStatus: "not_started", accountState: "normal", profileAllowed: true,
                formationAllowed: first, matchingEligible: false, missingItems: ["PASS_REQUIRED"])
            let profile = FoundationProfile(nickname: first ? "계정 A" : nil, intro: first ? "합성 프로필 A" : nil, region: first ? "마포구" : nil,
                age: nil, gender: nil, verifiedAge: nil, verifiedGender: nil, candidatePhotoDisclosure: true,
                revision: first ? 1 : 0, interestIds: first ? ["run", "coffee", "book"] : [], photoId: first ? photo : nil, pendingPhotoId: nil)
            let data: Data
            var headers: [String: String] = [:]
            switch path {
            case "/auth/v1/token":
                let body = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: String])
                let isA = body["email"] == "a@example.invalid"
                data = try JSONSerialization.data(withJSONObject: ["access_token":isA ? "a-token" : "b-token", "refresh_token":"refresh",
                    "expires_at":Date().addingTimeInterval(3600).timeIntervalSince1970, "user":["id":(isA ? a : b).uuidString]])
            case "/rest/v1/rpc/account_status_get":
                data = Data(#"{"data":{"accountState":"normal","deletionRequested":false}}"#.utf8)
            case "/rest/v1/rpc/identity_ensure_account", "/rest/v1/rpc/identity_context":
                data = try JSONEncoder().encode(OnboardingTestEnvelope(data: capability))
            case "/rest/v1/rpc/interest_catalog":
                data = try JSONEncoder().encode(OnboardingTestEnvelope(data: catalog))
            case "/rest/v1/rpc/policy_consent_get":
                data = Data(#"{"data":[]}"#.utf8)
            case "/rest/v1/rpc/profile_get":
                data = try JSONEncoder().encode(OnboardingTestEnvelope(data: profile))
            case "/rest/v1/rpc/registration_intent_get":
                data = try JSONEncoder().encode(OnboardingTestEnvelope(data: RegistrationIntent(capability: capability, consents: [], profile: profile,
                    missingItems: first ? [] : ["CONSENT_REQUIRED"])))
            case "/functions/v1/profile-photo":
                XCTAssertTrue(first)
                await gate.hold() // Deliberately ignores cancellation.
                data = png; headers = ["Content-Type":"image/png"]
            case "/rest/v1/rpc/identity_end_session":
                data = Data(#"{"data":{"revoked":true}}"#.utf8)
            case "/auth/v1/logout":
                data = Data()
            default:
                XCTFail("Unexpected path: " + path); throw FoundationAPIError.invalidResponse
            }
            return (data, try XCTUnwrap(HTTPURLResponse(url: XCTUnwrap(request.url), statusCode: 200, httpVersion: nil, headerFields: headers)))
        }
        let controller = try LocalOnboardingController(environment: environment, transport: transport, store: OnboardingMemoryStore(), defaults: domain())
        controller.signIn(email: "a@example.invalid", password: "synthetic")
        for _ in 0..<400 {
            if await gate.waiting() { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        let held = await gate.waiting()
        XCTAssertTrue(held)
        guard held else { return }
        controller.signOut(); try await wait(controller)
        controller.signIn(email: "b@example.invalid", password: "synthetic"); try await wait(controller)
        await gate.release()
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(controller.stage, .consent)
        XCTAssertEqual(controller.intent?.capability.accountId, b)
        XCTAssertEqual(controller.form.nickname, "")
        XCTAssertNil(controller.photoBytes)
        XCTAssertNil(controller.form.photo)
    }

    func testFailedReplacementKeepsActiveAndRetriesSameReservation() async throws {
        let oldPNG = try LocalProfilePNG.encode(UIGraphicsImageRenderer(size: CGSize(width: 16, height: 16)).image { ctx in
            UIColor.red.setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 16, height: 16))
        })
        let newImage = UIGraphicsImageRenderer(size: CGSize(width: 16, height: 16)).image { ctx in
            UIColor.green.setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 16, height: 16))
        }
        let fixture = PhotoRetryFixture(oldPNG: oldPNG, catalog: InterestCategory.all.flatMap(\.items))
        let environment = try FoundationAPIEnvironment(baseURL: XCTUnwrap(URL(string: "http://127.0.0.1:55321")), publicKey: "sb_publishable_mock")
        let controller = try LocalOnboardingController(environment: environment, transport: { request in
            try await fixture.respond(request)
        }, store: OnboardingMemoryStore(), defaults: domain())
        controller.signIn(email: "synthetic@example.invalid", password: "synthetic"); try await wait(controller)
        let oldID = try XCTUnwrap(controller.intent?.profile.photoId)
        XCTAssertEqual(controller.photoBytes, oldPNG)
        controller.edit(.step(.face))
        controller.upload(newImage); try await wait(controller)
        XCTAssertEqual(controller.intent?.profile.photoId, oldID)
        let pending = try XCTUnwrap(controller.intent?.profile.pendingPhotoId)
        XCTAssertEqual(controller.photoBytes, oldPNG)
        controller.edit(.step(.face))
        controller.uploadPending(); try await wait(controller)
        XCTAssertEqual(controller.intent?.profile.photoId, pending)
        XCTAssertNil(controller.intent?.profile.pendingPhotoId)
        XCTAssertNotEqual(controller.photoBytes, oldPNG)
        let reserves = await fixture.reserveCount
        let uploads = await fixture.uploadCount
        XCTAssertEqual(reserves, 1)
        XCTAssertEqual(uploads, 2)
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
              let password = env["REEL_LOCAL_TEST_PASSWORD"] else {
            if env["REEL_LOCAL_LIVE_REQUIRED"] == "1" { XCTFail("Missing live controller fixture"); return }
            throw XCTSkip("Requires isolated local Supabase and fresh synthetic account")
        }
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
        XCTAssertEqual(restarted.intent?.capability.registrationComplete, true)
        XCTAssertEqual(restarted.intent?.capability.formationAllowed, true)
        XCTAssertEqual(restarted.intent?.capability.passStatus, "not_started")
        XCTAssertEqual(restarted.intent?.capability.faceStatus, "not_started")
        XCTAssertEqual(restarted.intent?.capability.matchingEligible, false)
        restarted.setDisclosure(false); try await wait(restarted)
        XCTAssertEqual(restarted.intent?.profile.candidatePhotoDisclosure, false)
        // Session + completed intent restored from Keychain after restart.
        let completed = try LocalOnboardingController(environment: environment, store: store, defaults: defaults)
        completed.restore(); try await wait(completed)
        XCTAssertEqual(completed.stage, .ready)
        XCTAssertNotNil(completed.photoBytes)
        completed.edit(.step(.face))
        let replacement = UIGraphicsImageRenderer(size: CGSize(width: 32, height: 32)).image { ctx in
            UIColor.green.setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 32, height: 32))
        }
        let oldID = try XCTUnwrap(completed.intent?.profile.photoId)
        completed.upload(replacement); try await wait(completed)
        let newID = try XCTUnwrap(completed.intent?.profile.photoId)
        XCTAssertNotEqual(oldID, newID)
        completed.deletePhoto(newID); try await wait(completed)
        XCTAssertEqual(completed.stage, .step(.face))
        XCTAssertNil(completed.photoBytes)
        completed.upload(image); try await wait(completed)
        XCTAssertEqual(completed.stage, .ready)
        completed.prepareWithdrawal(); try await wait(completed)
        XCTAssertEqual(completed.stage, .withdrawal)
        completed.withdraw(email: email, password: password); try await wait(completed)
        XCTAssertEqual(completed.stage, .restricted)
        XCTAssertEqual(completed.status?.deletionRequested, true)
        XCTAssertNil(completed.photoBytes)
        XCTAssertNil(try store.load())
    }
}
#endif
