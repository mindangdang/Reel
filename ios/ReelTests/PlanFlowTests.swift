import Foundation
import XCTest
@testable import Reel

// Sprint 1 S1-C/E store/service tests. The Demo fixture and stub
// services pin client state transitions, pagination, stale-response
// guards and journal discipline; they are not backend, HTTP or
// Simulator E2E proof. Adapter tests pin the handoff 13 wire
// shapes against a transport stub; they are not live-stack proof.

@MainActor
final class PlanFlowTests: XCTestCase {
    private let teamId = UUID(uuidString: "11111111-1111-4111-8111-111111111111")!
    private let accountId = UUID(uuidString: "22222222-2222-4222-8222-222222222222")!

    private func makeStore(service: any PlanService) -> PlanFlowStore {
        let fixed = UUID()
        let defaults = UserDefaults(suiteName: "reel.tests.plan.\(UUID())")!
        return PlanFlowStore(
            runner: FormationMutationRunner(accountId: accountId, defaults: defaults),
            defaults: defaults, service: service,
            generation: { fixed })
    }

    private func demoStore() -> PlanFlowStore {
        let fixed = UUID()
        let defaults = UserDefaults(suiteName: "reel.tests.plan.\(UUID())")!
        return PlanFlowStore(
            runner: FormationMutationRunner(accountId: accountId, defaults: defaults),
            defaults: defaults, service: DemoPlanService(delay: .zero),
            generation: { fixed })
    }

    private func futureInput(activity: String = "coffee") -> PlanInput {
        PlanInput(activityCodes: [activity],
                  startsAt: Date().addingTimeInterval(3 * 24 * 3600),
                  endsAt: Date().addingTimeInterval(3 * 24 * 3600 + 2 * 3600),
                  regionLabel: "마포구", genderCompositions: [])
    }

    // MARK: Plan list / publish cap

    func testPlanListSeedAndPublishCap() async throws {
        let store = demoStore()
        await store.refreshPlans(teamId: teamId)
        let list = try XCTUnwrap(store.planList(teamId: teamId).value)
        XCTAssertEqual(list.publishedLimit, 3)
        XCTAssertEqual(list.publishedCount, 1)
        XCTAssertFalse(list.genderOptions.isEmpty)

        // Both teammates must approve (OD-1): publish records my
        // approval, the fixture partner approval lands on refresh.
        for _ in 0..<2 {
            let created = try await store.createPlan(teamId: teamId, input: futureInput())
            let approved = try await store.publishPlan(created)
            XCTAssertEqual(approved.myPublishApproval, .consented)
            XCTAssertNotEqual(approved.status, .published)
            await store.refreshPlans(teamId: teamId)
        }
        XCTAssertEqual(store.planList(teamId: teamId).value?.publishedCount, 3)
        // At the cap, approving another Plan is a confirmed
        // plan-limit rejection, not an unknown outcome.
        let extra = try await store.createPlan(teamId: teamId, input: futureInput())
        do {
            _ = try await store.publishPlan(extra)
            XCTFail("publish beyond the cap must fail")
        } catch let failure as FormationFailure {
            XCTAssertEqual(failure, .planLimitReached)
            XCTAssertFalse(store.hasUnknownOutcome(PlanFlowStore.Slot.publishPlan(extra.id)))
        }
    }

    func testUpdatePublishedPlanPausesAndRequiresReconsent() async throws {
        let store = demoStore()
        await store.refreshPlans(teamId: teamId)
        await store.refreshApplications(teamId: teamId)
        let published = try XCTUnwrap(
            store.planList(teamId: teamId).value?.plans.first { $0.status == .published })
        let updated = try await store.updatePlan(published, input: futureInput(activity: "walk"))
        XCTAssertEqual(updated.version, published.version + 1)
        XCTAssertEqual(updated.status, .paused)
        let applications = try XCTUnwrap(store.applicationList(teamId: teamId).value)
        XCTAssertTrue(applications.contains { $0.status == .reconsentRequired })
        XCTAssertTrue(applications.allSatisfy {
            $0.status != .reconsentRequired || $0.myConsentState == .pending
        })
    }

    func testStaleVersionUpdateIsVersionConflict() async throws {
        let store = demoStore()
        await store.refreshPlans(teamId: teamId)
        let plan = try XCTUnwrap(store.planList(teamId: teamId).value?.plans.first)
        let input = futureInput()
        _ = try await store.updatePlan(plan, input: input)
        do {
            // Same payload, stale revision: the server CAS rejects.
            _ = try await store.updatePlan(plan, input: input)
            XCTFail("stale version must conflict")
        } catch let failure as FormationFailure {
            XCTAssertEqual(failure, .versionConflict)
        }
    }

    // MARK: Discovery pagination / filter

    func testDiscoveryPaginationAndFilterReset() async throws {
        let store = demoStore()
        await store.refreshPlans(teamId: teamId)
        let basis = try XCTUnwrap(
            store.planList(teamId: teamId).value?.plans.first { $0.status == .published })
        await store.loadDiscovery(basisPlanId: basis.id, filter: .none)
        XCTAssertEqual(store.discovery.cards.count, 3)
        XCTAssertTrue(store.discovery.hasMore)
        await store.loadMoreDiscovery()
        XCTAssertEqual(store.discovery.cards.count, 6)
        await store.loadMoreDiscovery()
        XCTAssertEqual(store.discovery.cards.count, 7)
        XCTAssertFalse(store.discovery.hasMore)
        // No duplicate cards across pages.
        XCTAssertEqual(Set(store.discovery.cards.map(\.planId)).count, 7)
        // Every AI photo is labeled in the projection.
        for card in store.discovery.cards {
            for member in card.members {
                for photo in member.photos where photo.kind == .aiGenerated {
                    XCTAssertTrue(photo.kind.requiresAILabel)
                }
            }
        }
        // Contract discovery has no filter parameters; the service
        // returns the ranked page regardless of the local filter.
        await store.loadDiscovery(
            basisPlanId: basis.id,
            filter: DiscoveryFilter(activityCode: "running", regionLabel: nil))
        XCTAssertEqual(store.discovery.cards.count, 3)
        XCTAssertTrue(store.discovery.cards.allSatisfy { !$0.termsPreview.digest.isEmpty })
    }

    func testStaleDiscoveryResponseIsDropped() async throws {
        let stub = StubPlanService()
        let slow = DiscoveryCard(
            planId: UUID(), teamName: "느린 팀", teamIntro: nil, members: [],
            activityCodes: ["coffee"], activityTitles: ["카페"],
            startsAt: Date(), endsAt: Date(),
            regionLabel: "마포구",
            termsPreview: TermsSnapshot(startsAt: Date(), endsAt: Date(),
                                        regionLabel: "마포구",
                                        activityTitles: ["카페"],
                                        depositAmountKRW: 10_000, digest: "slow"))
        let fast = DiscoveryCard(
            planId: UUID(), teamName: "빠른 팀", teamIntro: nil, members: [],
            activityCodes: ["walk"], activityTitles: ["산책"],
            startsAt: Date(), endsAt: Date(),
            regionLabel: "마포구",
            termsPreview: TermsSnapshot(startsAt: Date(), endsAt: Date(),
                                        regionLabel: "마포구",
                                        activityTitles: ["산책"],
                                        depositAmountKRW: 10_000, digest: "fast"))
        stub.discoveryHandler = { filter in
            if filter.activityCode == "coffee" {
                try await Task.sleep(for: .milliseconds(200))
                return DiscoveryPage(cards: [slow], nextCursor: nil)
            }
            return DiscoveryPage(cards: [fast], nextCursor: nil)
        }
        let store = makeStore(service: stub)
        let basis = UUID()
        let first = Task {
            await store.loadDiscovery(
                basisPlanId: basis,
                filter: DiscoveryFilter(activityCode: "coffee", regionLabel: nil))
        }
        try await Task.sleep(for: .milliseconds(30))
        await store.loadDiscovery(
            basisPlanId: basis,
            filter: DiscoveryFilter(activityCode: "walk", regionLabel: nil))
        await first.value
        XCTAssertEqual(store.discovery.cards.map(\.teamName), ["빠른 팀"])
    }

    // MARK: Application / consent / reservation

    func testReceivedConsentReachesTentativeReservation() async throws {
        let store = demoStore()
        await store.refreshApplications(teamId: teamId)
        let received = try XCTUnwrap(
            store.applicationList(teamId: teamId).value?
                .first { $0.direction == .received && $0.status == .consenting })
        await store.refreshApplication(id: received.id)
        let detail = try XCTUnwrap(store.applicationDetails[received.id])
        XCTAssertEqual(detail.summary.myConsentState, .pending)
        XCTAssertEqual(detail.opponentProgress, .inProgress)
        let consented = try await store.consent(detail)
        XCTAssertEqual(consented.summary.status, .paymentPending)
        XCTAssertEqual(consented.reservation?.state, .tentative)
        let deadline = try XCTUnwrap(consented.summary.paymentDeadline)
        XCTAssertLessThanOrEqual(deadline, consented.summary.snapshot.startsAt)
        // Tentative is not a confirmed Meeting.
        XCTAssertNotEqual(consented.summary.status, .confirmed)
    }

    func testApplyThenDuplicateIsRejected() async throws {
        let store = demoStore()
        await store.refreshPlans(teamId: teamId)
        let basis = try XCTUnwrap(
            store.planList(teamId: teamId).value?.plans.first { $0.status == .published })
        await store.loadDiscovery(basisPlanId: basis.id, filter: .none)
        let target = try XCTUnwrap(store.discovery.cards.first)
        let applied = try await store.apply(basisPlan: basis, target: target)
        XCTAssertEqual(applied.summary.direction, .sent)
        XCTAssertEqual(applied.summary.status, .applied)
        // Applying records the applicant's consent for shown terms.
        XCTAssertEqual(applied.summary.myConsentState, .consented)
        do {
            _ = try await store.apply(basisPlan: basis, target: target)
            XCTFail("duplicate active application must fail")
        } catch let failure as FormationFailure {
            XCTAssertEqual(failure, .duplicate)
        }
    }

    func testDeclineAndWithdrawEndApplications() async throws {
        let store = demoStore()
        await store.refreshApplications(teamId: teamId)
        let list = try XCTUnwrap(store.applicationList(teamId: teamId).value)
        let received = try XCTUnwrap(
            list.first { $0.direction == .received && $0.status.isActive
                && $0.status != .paymentPending })
        await store.refreshApplication(id: received.id)
        let declined = try await store.decline(
            XCTUnwrap(store.applicationDetails[received.id]))
        XCTAssertEqual(declined.summary.status, .declined)
        XCTAssertEqual(declined.opponentProgress, .ended)

        let sent = try XCTUnwrap(
            list.first { $0.direction == .sent && $0.status.isActive })
        await store.refreshApplication(id: sent.id)
        let withdrawn = try await store.withdraw(
            XCTUnwrap(store.applicationDetails[sent.id]))
        XCTAssertEqual(withdrawn.summary.status, .withdrawn)
        XCTAssertEqual(withdrawn.opponentProgress, .ended)
    }

    func testConsentWithStaleDigestConflicts() async throws {
        let store = demoStore()
        await store.refreshApplications(teamId: teamId)
        let received = try XCTUnwrap(
            store.applicationList(teamId: teamId).value?
                .first { $0.direction == .received && $0.status == .consenting })
        await store.refreshApplication(id: received.id)
        var detail = try XCTUnwrap(store.applicationDetails[received.id])
        detail.summary.snapshot.digest = "stale-digest"
        do {
            _ = try await store.consent(detail)
            XCTFail("stale digest consent must conflict")
        } catch let failure as FormationFailure {
            XCTAssertEqual(failure, .versionConflict)
        }
    }

    // MARK: Journal discipline

    func testUnknownOutcomeKeepsKeyAndBlocksPayloadChange() async throws {
        let stub = StubPlanService()
        let created = PlanSummary(
            id: UUID(), teamId: teamId, status: .draft,
            activityCodes: ["coffee"], activityTitles: ["카페"],
            startsAt: Date().addingTimeInterval(86_400),
            endsAt: Date().addingTimeInterval(90_000), regionLabel: "마포구",
            genderConditionLabel: "제한 없음", genderCompositions: [], version: 1,
            publishRequested: false,
            publishApproval: .awaitingPartner, myPublishApproval: .pending,
            updatedAt: Date())
        stub.createPlanHandler = { attempt, _ in
            if attempt == 1 { throw FormationFailure.unknownOutcome }
            return created
        }
        let store = makeStore(service: stub)
        let input = futureInput()
        do {
            _ = try await store.createPlan(teamId: teamId, input: input)
            XCTFail("first attempt is an unknown outcome")
        } catch let failure as FormationFailure {
            XCTAssertEqual(failure, .unknownOutcome)
        }
        XCTAssertTrue(store.hasUnknownOutcome(PlanFlowStore.Slot.createPlan(teamId)))
        // A changed payload for the unfinished intent is refused
        // locally without dispatching.
        do {
            _ = try await store.createPlan(teamId: teamId,
                                           input: futureInput(activity: "meal"))
            XCTFail("payload change must be refused")
        } catch FormationFlowError.payloadMismatch {
            XCTAssertEqual(stub.createAttempts, 1)
        }
        // The identical payload retries with the original key.
        let result = try await store.createPlan(teamId: teamId, input: input)
        XCTAssertEqual(result.id, created.id)
        XCTAssertEqual(stub.createKeys.count, 2)
        XCTAssertEqual(stub.createKeys[0], stub.createKeys[1])
        XCTAssertFalse(store.hasUnknownOutcome(PlanFlowStore.Slot.createPlan(teamId)))
    }

    // MARK: Projection decoding / fail-closed

    func testUnknownStatusValuesDecodeTolerantly() throws {
        let decoder = JSONDecoder()
        let plan = try decoder.decode(PlanStatus.self, from: Data("\"future_state\"".utf8))
        XCTAssertEqual(plan, .unknown("future_state"))
        let application = try decoder.decode(
            ApplicationStatus.self, from: Data("\"consent_complete\"".utf8))
        XCTAssertEqual(application, .consentComplete)
        let photo = try decoder.decode(
            DiscoveryPhotoKind.self, from: Data("\"ai_generated\"".utf8))
        XCTAssertTrue(photo.requiresAILabel)
    }

    func testUnconnectedServiceFailsClosed() async {
        let service = UnconnectedPlanService()
        do {
            _ = try await service.teamPlans(teamId: teamId)
            XCTFail("unconnected service must not fabricate data")
        } catch let failure as FormationFailure {
            XCTAssertEqual(failure, .generic)
        } catch {
            XCTFail("unexpected error \(error)")
        }
    }

    func testPlanInputValidation() {
        XCTAssertTrue(futureInput().isSubmittable)
        var past = futureInput()
        past.startsAt = Date().addingTimeInterval(-3600)
        XCTAssertFalse(past.isSubmittable)
        var empty = futureInput()
        empty.activityCodes = []
        XCTAssertFalse(empty.isSubmittable)
        var reversed = futureInput()
        reversed.endsAt = reversed.startsAt
        XCTAssertFalse(reversed.isSubmittable)
        XCTAssertTrue(PlanInput.isValidRegionCode("마포구"))
        XCTAssertTrue(PlanInput.isValidRegionCode("수원시"))
        XCTAssertFalse(PlanInput.isValidRegionCode("연남동"))
        XCTAssertFalse(PlanInput.isValidRegionCode("서울"))
        XCTAssertFalse(PlanInput.isValidRegionCode("seoul-mapo"))
    }
}

/// Minimal stub: only the handlers a test installs are live; the
/// rest fail closed like the unconnected service.
private final class StubPlanService: PlanService, @unchecked Sendable {
    private let lock = NSLock()
    var discoveryHandler: (@Sendable (DiscoveryFilter) async throws -> DiscoveryPage)?
    var createPlanHandler: (@Sendable (Int, UUID) async throws -> PlanSummary)?
    private var _createAttempts = 0
    private var _createKeys: [UUID] = []
    var createAttempts: Int { lock.withLock { _createAttempts } }
    var createKeys: [UUID] { lock.withLock { _createKeys } }

    func discovery(basisPlanId: UUID, filter: DiscoveryFilter,
                   cursor: String?) async throws -> DiscoveryPage {
        guard let discoveryHandler else { throw FormationFailure.generic }
        return try await discoveryHandler(filter)
    }

    func createPlan(teamId: UUID, input: PlanInput,
                    idempotencyKey: UUID) async throws -> PlanSummary {
        guard let createPlanHandler else { throw FormationFailure.generic }
        let attempt = lock.withLock { () -> Int in
            _createAttempts += 1
            _createKeys.append(idempotencyKey)
            return _createAttempts
        }
        return try await createPlanHandler(attempt, idempotencyKey)
    }

    func teamPlans(teamId: UUID) async throws -> TeamPlanList {
        TeamPlanList(plans: [], publishedCount: 0, publishedLimit: 3,
                     genderOptions: [], activitySuggestions: [])
    }
    func plan(id: UUID) async throws -> PlanSummary {
        throw FormationFailure.generic
    }
    func updatePlan(planId: UUID, input: PlanInput, expectedVersion: Int,
                    idempotencyKey: UUID) async throws -> PlanSummary {
        throw FormationFailure.generic
    }
    func publishPlan(planId: UUID, idempotencyKey: UUID) async throws -> PlanSummary {
        throw FormationFailure.generic
    }
    func approvePlan(planId: UUID, idempotencyKey: UUID) async throws -> PlanSummary {
        throw FormationFailure.generic
    }
    func pausePlan(planId: UUID, idempotencyKey: UUID) async throws -> PlanSummary {
        throw FormationFailure.generic
    }
    func closePlan(planId: UUID, idempotencyKey: UUID) async throws -> PlanSummary {
        throw FormationFailure.generic
    }
    func applications(teamId: UUID) async throws -> [ApplicationSummary] { [] }
    func application(id: UUID) async throws -> ApplicationDetail {
        throw FormationFailure.generic
    }
    func apply(basisPlanId: UUID, targetPlanId: UUID, termsDigest: String,
               idempotencyKey: UUID) async throws -> ApplicationDetail {
        throw FormationFailure.generic
    }
    func consent(applicationId: UUID, digest: String,
                 idempotencyKey: UUID) async throws -> ApplicationDetail {
        throw FormationFailure.generic
    }
    func decline(applicationId: UUID, idempotencyKey: UUID) async throws -> ApplicationDetail {
        throw FormationFailure.generic
    }
    func withdraw(applicationId: UUID, idempotencyKey: UUID) async throws -> ApplicationDetail {
        throw FormationFailure.generic
    }
}

// MARK: - Server adapter (handoff 13 wire contract)

private final class RecordingTransport: @unchecked Sendable {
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
                                       httpVersion: nil,
                                       headerFields: ["x-photo-kind": "REAL"])!
        return (Data(text.utf8), response)
    }
}

@MainActor
final class ServerPlanServiceTests: XCTestCase {
    private let planId = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa"
    private let versionId = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb"
    private let teamId = "11111111-1111-4111-8111-111111111111"

    private func makeService(_ recorder: RecordingTransport) throws -> ServerPlanService {
        let environment = try FoundationAPIEnvironment(
            baseURL: XCTUnwrap(URL(string: "http://127.0.0.1:55321")),
            publicKey: "synthetic")
        let client = FoundationAPIClient(
            environment: environment,
            transport: { request in try await recorder.transport(request) })
        return ServerPlanService(api: FormationAPI(
            client: client, tokenProvider: { "test-token" }))
    }

    private var planJSON: String {
        """
        {"data":{"planId":"\(planId)","teamId":"\(teamId)",
        "status":"draft","publicationState":"awaiting_teammate_approval",
        "revision":3,"publishRequestedBy":"22222222-2222-4222-8222-222222222222",
        "version":{"versionId":"\(versionId)","versionNo":2,
        "activityCodes":["coffee","walk"],
        "startsAt":"2026-12-27T18:00:00+09:00",
        "endsAt":"2026-12-27T21:00:00+09:00",
        "regionCode":"마포구","anywhere":false,
        "genderCondition":{"allowedCompositions":[["female","male"]]},
        "digest":"abc"},
        "approvals":[{"accountId":"22222222-2222-4222-8222-222222222222",
        "approved":true,"isMe":true},
        {"accountId":"33333333-3333-4333-8333-333333333333",
        "approved":false,"isMe":false}],
        "publishedAt":null,"expiresAt":null}}
        """
    }

    func testPublishFetchesVersionAndForwardsJournalKey() async throws {
        let recorder = RecordingTransport()
        let plan = planJSON
        recorder.handler = { _, _ in (200, plan) }
        let service = try makeService(recorder)
        let key = UUID()
        let summary = try await service.publishPlan(
            planId: XCTUnwrap(UUID(uuidString: planId)), idempotencyKey: key)
        XCTAssertEqual(summary.versionId, UUID(uuidString: versionId))
        XCTAssertTrue(summary.publishRequested)
        XCTAssertEqual(summary.publishApproval, .awaitingPartner)
        XCTAssertEqual(summary.myPublishApproval, .consented)
        XCTAssertEqual(recorder.requests.map(\.path),
                       ["/rest/v1/rpc/plan_get", "/rest/v1/rpc/plan_publish"])
        let publish = try XCTUnwrap(recorder.requests.last?.body)
        XCTAssertEqual(publish["p_version_id"] as? String, versionId)
        XCTAssertEqual(publish["p_idempotency_key"] as? String,
                       key.uuidString.lowercased())
    }

    func testCreateSendsExplicitNullGenderCondition() async throws {
        let recorder = RecordingTransport()
        let plan = planJSON
        recorder.handler = { _, _ in (200, plan) }
        let service = try makeService(recorder)
        let input = PlanInput(
            activityCodes: ["coffee"],
            startsAt: Date(timeIntervalSince1970: 1_800_000_000),
            endsAt: Date(timeIntervalSince1970: 1_800_007_200),
            regionLabel: "마포구", genderCompositions: [])
        _ = try await service.createPlan(
            teamId: XCTUnwrap(UUID(uuidString: teamId)), input: input,
            idempotencyKey: UUID())
        let body = try XCTUnwrap(recorder.requests.first?.body)
        XCTAssertTrue(body["p_gender_condition"] is NSNull)
        XCTAssertEqual(body["p_region_code"] as? String, "마포구")
        XCTAssertEqual(body["p_anywhere"] as? Bool, false)
    }

    func testDiscoveryFilterAndEligibilityMapping() async throws {
        let recorder = RecordingTransport()
        recorder.handler = { _, _ in
            (200, """
            {"data":{"cards":[],"nextCursor":null,
            "eligibility":{"eligible":false,
            "myReasons":["PHOTO_DISCLOSURE_OFF"],
            "teammateEligible":true,"basisReasons":[]}}}
            """)
        }
        let service = try makeService(recorder)
        let page = try await service.discovery(
            basisPlanId: XCTUnwrap(UUID(uuidString: planId)),
            filter: DiscoveryFilter(activityCode: "coffee", regionLabel: nil),
            cursor: nil)
        XCTAssertEqual(page.eligibility?.myReasons, ["PHOTO_DISCLOSURE_OFF"])
        let body = try XCTUnwrap(recorder.requests.first?.body)
        let filter = try XCTUnwrap(body["p_filter"] as? [String: Any])
        XCTAssertEqual(filter["activityCodes"] as? [String], ["coffee"])
        XCTAssertTrue(body["p_cursor"] is NSNull)
    }

    func testDiscoveryCursorRejectionRestartsEpoch() async throws {
        let recorder = RecordingTransport()
        let lock = NSLock()
        var calls = 0
        recorder.handler = { _, _ in
            let call = lock.withLock { () -> Int in calls += 1; return calls }
            if call == 1 {
                return (422, #"{"code":"PT422","message":"VALIDATION_FAILED"}"#)
            }
            return (200, #"{"data":{"cards":[],"nextCursor":null,"eligibility":null}}"#)
        }
        let service = try makeService(recorder)
        let page = try await service.discovery(
            basisPlanId: XCTUnwrap(UUID(uuidString: planId)),
            filter: .none, cursor: "stale-cursor")
        XCTAssertTrue(page.cards.isEmpty)
        XCTAssertEqual(recorder.requests.count, 2)
        XCTAssertTrue(recorder.requests.last?.body["p_cursor"] is NSNull)
    }

    func testApplicationEndedAndOpponentSlotMapping() async throws {
        let recorder = RecordingTransport()
        recorder.handler = { _, _ in
            (200, """
            {"data":{"applicationId":"cccccccc-cccc-4ccc-8ccc-cccccccccccc",
            "direction":"incoming","status":"ended",
            "projectionStatus":"ended",
            "myPlanId":"\(self.planId)",
            "opponentPlanId":"dddddddd-dddd-4ddd-8ddd-dddddddddddd",
            "terms":{"meetingStartsAt":"2026-12-27T18:00:00+09:00",
            "meetingEndsAt":"2026-12-27T21:00:00+09:00",
            "regionCode":"마포구","activityCodes":["coffee"],
            "termsDigest":"abc"},
            "consentDeadline":"2026-12-26T18:00:00+09:00",
            "myTeamConsent":[{"accountId":"22222222-2222-4222-8222-222222222222",
            "isMe":true,"decision":null}],
            "opponentMembers":[{"slot":"a","nickname":"상대",
            "verifiedAge":25,"verifiedGender":"female","photos":[]}],
            "opponentConsent":"pending","reservation":null,
            "revision":2,"createdAt":"2026-12-25T18:00:00+09:00"}}
            """)
        }
        let service = try makeService(recorder)
        let detail = try await service.application(
            id: XCTUnwrap(UUID(uuidString: "cccccccc-cccc-4ccc-8ccc-cccccccccccc")))
        XCTAssertEqual(detail.summary.status, .ended)
        XCTAssertTrue(detail.summary.status.isEnded)
        XCTAssertEqual(detail.opponentProgress, .ended)
        XCTAssertEqual(detail.opponentMembers.first?.nickname, "상대")
        XCTAssertEqual(detail.summary.direction, .received)
    }
}
