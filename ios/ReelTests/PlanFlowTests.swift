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
            XCTAssertFalse(store.hasUnknownOutcome(PlanFlowStore.Slot.publishPlan(extra)))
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
        stub.discoveryHandler = { filter, _ in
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
        XCTAssertLessThanOrEqual(deadline,
                                 try XCTUnwrap(consented.summary.snapshot).startsAt)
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
        detail.summary.snapshot?.digest = "stale-digest"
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

    // MARK: Completed Application (.025 completed + refunded)

    func testCompletedStatusMappingAndMeetingEntry() throws {
        // Server `completed` must not fall into unknown: it is
        // neither active nor ended/result-only, and the Meeting
        // detail (refund state) stays reachable from it.
        let status = try JSONDecoder().decode(
            ApplicationStatus.self, from: Data("\"completed\"".utf8))
        XCTAssertEqual(status, .completed)
        XCTAssertEqual(status.rawValue, "completed")
        XCTAssertFalse(status.isActive)
        XCTAssertFalse(status.isEnded)
        XCTAssertTrue(status.opensMeetingDetail)
        // Sprint 3.5: paymentFailed/expired/ended may carry
        // payment history, so the Meeting/refund card stays
        // reachable from them too.
        for open in [ApplicationStatus.paymentPending, .confirmed,
                     .cancelled, .paymentFailed, .expired, .ended] {
            XCTAssertTrue(open.opensMeetingDetail)
        }
        for closed in [ApplicationStatus.applied, .consenting,
                       .consentComplete, .reconsentRequired, .declined,
                       .withdrawn, .invalidated, .unknown("future")] {
            XCTAssertFalse(closed.opensMeetingDetail)
        }
    }

    func testCompletedDetailKeepsParticipantsAndSurvivesRelaunch()
        async throws {
        // Completed projects like confirmed: terms, my teammate
        // and both opponents stay visible after list + detail
        // refresh (not stripped as an ended projection), a purge
        // (logout/account switch) drops it, and a fresh store
        // (relaunch) re-reads it from the server projection.
        let applicationId = UUID()
        var detail = makeDetail(id: applicationId, status: .completed,
                                photoId: UUID())
        detail.myTeamConsents = [
            TeamConsentMember(id: UUID(), nickname: "나", isMe: true,
                              state: .consented),
            TeamConsentMember(id: UUID(), nickname: "동료", isMe: false,
                              state: .consented),
        ]
        detail.opponentMembers.append(DiscoveryMember(
            id: UUID(), nickname: "상대2", age: 25, genderLabel: "여성",
            intro: nil, interestLabels: [], photos: [], slot: "b"))
        let stub = StubPlanService()
        stub.applicationsHandler = { _ in [detail.summary] }
        stub.applicationHandler = { _ in detail }
        let store = makeStore(service: stub)
        await store.refreshApplications(teamId: teamId)
        await store.refreshApplication(id: applicationId)
        await store.refreshApplications(teamId: teamId)
        let loaded = try XCTUnwrap(store.applicationDetails[applicationId])
        XCTAssertEqual(loaded.summary.status, .completed)
        XCTAssertNotNil(loaded.summary.snapshot)
        XCTAssertEqual(loaded.myTeamConsents.count, 2)
        XCTAssertEqual(loaded.opponentMembers.map(\.nickname),
                       ["상대", "상대2"])
        store.purge()
        XCTAssertNil(store.applicationDetails[applicationId])
        XCTAssertNil(store.applicationList(teamId: teamId).value)
        let relaunched = makeStore(service: stub)
        await relaunched.refreshApplication(id: applicationId)
        XCTAssertEqual(
            relaunched.applicationDetails[applicationId]?.summary.status,
            .completed)
        XCTAssertEqual(
            relaunched.applicationDetails[applicationId]?
                .opponentMembers.count, 2)
    }

    func testStaleCompletedDetailResponseIsDroppedAfterPurge()
        async throws {
        // A completed-detail read dispatched before purge must
        // not repopulate the purged store when it lands late
        // (account isolation / stale-response defense).
        let applicationId = UUID()
        let detail = makeDetail(id: applicationId, status: .completed,
                                photoId: nil)
        let stub = StubPlanService()
        stub.applicationHandler = { _ in
            try await Task.sleep(for: .milliseconds(200))
            return detail
        }
        let store = makeStore(service: stub)
        let late = Task { await store.refreshApplication(id: applicationId) }
        try await Task.sleep(for: .milliseconds(30))
        store.purge()
        await late.value
        XCTAssertNil(store.applicationDetails[applicationId])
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
        // Metropolitan-wide (광역) names are not district codes
        // (AUD-S1-06), matching the server/Formation rule.
        XCTAssertFalse(PlanInput.isValidRegionCode("서울시"))
        XCTAssertFalse(PlanInput.isValidRegionCode("서울특별시"))
        XCTAssertFalse(PlanInput.isValidRegionCode("부산광역시"))
        XCTAssertFalse(PlanInput.isValidRegionCode("인천시"))
        var metro = futureInput()
        metro.regionLabel = "서울시"
        XCTAssertFalse(metro.isSubmittable)
    }

    func testAnywherePlanPreservesRegionOnEdit() async throws {
        let store = demoStore()
        var input = futureInput()
        input.anywhere = true
        input.regionLabel = ""
        XCTAssertTrue(input.isSubmittable)
        let plan = try await store.createPlan(teamId: teamId, input: input)
        XCTAssertTrue(plan.anywhere)
        input.activityCodes = ["walk"]
        let updated = try await store.updatePlan(plan, input: input)
        XCTAssertTrue(updated.anywhere)
        XCTAssertEqual(updated.regionLabel, "어디서나")
    }

    func testPlanInputRequiresCatalogActivitiesAndOneHour() {
        var input = futureInput()
        input.endsAt = input.startsAt.addingTimeInterval(59 * 60)
        XCTAssertFalse(input.isSubmittable)
        input.endsAt = input.startsAt.addingTimeInterval(60 * 60)
        XCTAssertTrue(input.isSubmittable)
        input.activityCodes = ["unknown"]
        XCTAssertFalse(input.isSubmittable)
        input.activityCodes = PlanCatalog.activities.prefix(6).map(\.id)
        XCTAssertFalse(input.isSubmittable)
    }

    // MARK: Publish/approve version binding (AUD-S1-01/02)

    private func makePlan(versionId: UUID?) -> PlanSummary {
        PlanSummary(
            id: UUID(), teamId: teamId, status: .draft,
            activityCodes: ["coffee"], activityTitles: ["카페"],
            startsAt: Date().addingTimeInterval(86_400),
            endsAt: Date().addingTimeInterval(90_000), regionLabel: "마포구",
            genderConditionLabel: "제한 없음", genderCompositions: [], version: 1,
            publishRequested: true,
            publishApproval: .awaitingPartner, myPublishApproval: .pending,
            updatedAt: Date(), versionId: versionId)
    }

    func testApproveBindsToDisplayedVersionNotServerCurrent() async throws {
        // Displayed v1, server already at v2: the approval request
        // must carry v1 and be rejected (PT409), never re-bound
        // to v2 behind the user's back.
        let displayed = UUID()
        let serverCurrent = UUID()
        let stub = StubPlanService()
        let approvedPlan = makePlan(versionId: serverCurrent)
        stub.approveHandler = { versionId, _ in
            guard versionId == serverCurrent else {
                throw FormationFailure.versionConflict
            }
            return approvedPlan
        }
        let store = makeStore(service: stub)
        do {
            _ = try await store.approvePlan(makePlan(versionId: displayed))
            XCTFail("stale displayed version must conflict")
        } catch let failure as FormationFailure {
            XCTAssertEqual(failure, .versionConflict)
        }
        XCTAssertEqual(stub.approveVersionIds, [displayed])
    }

    func testPublishUnknownOutcomeRetryReplaysSameVersionAndKey() async throws {
        let displayed = UUID()
        let plan = makePlan(versionId: displayed)
        let stub = StubPlanService()
        stub.publishHandler = { _, _ in
            if stub.publishVersionIds.count == 1 {
                throw FormationFailure.unknownOutcome
            }
            return plan
        }
        let store = makeStore(service: stub)
        do {
            _ = try await store.publishPlan(plan)
            XCTFail("first attempt is an unknown outcome")
        } catch let failure as FormationFailure {
            XCTAssertEqual(failure, .unknownOutcome)
        }
        XCTAssertTrue(store.hasUnknownOutcome(PlanFlowStore.Slot.publishPlan(plan)))
        XCTAssertEqual(store.unknownPublishIntent(planId: plan.id)?.versionId ?? nil,
                       displayed)
        XCTAssertEqual(store.unknownPublishIntent(planId: plan.id)?.isApprove,
                       false)
        // Approving a newer version while the old intent is
        // unfinished is refused locally without dispatching.
        var newer = plan
        newer.versionId = UUID()
        do {
            _ = try await store.publishPlan(newer)
            XCTFail("new version must not bypass the unfinished intent")
        } catch FormationFlowError.payloadMismatch {
            XCTAssertEqual(stub.publishVersionIds, [displayed])
        }
        // The identical intent retries with the same version+key.
        _ = try await store.publishPlan(plan)
        XCTAssertEqual(stub.publishVersionIds, [displayed, displayed])
        XCTAssertEqual(stub.publishKeys.count, 2)
        XCTAssertEqual(stub.publishKeys[0], stub.publishKeys[1])
        XCTAssertFalse(store.hasUnknownOutcome(PlanFlowStore.Slot.publishPlan(plan)))
        XCTAssertNil(store.unknownPublishIntent(planId: plan.id))
    }

    // MARK: Discovery epoch restart / photo cache

    private func makeCard(name: String, photoId: UUID? = nil) -> DiscoveryCard {
        DiscoveryCard(
            planId: UUID(), teamName: name, teamIntro: nil,
            members: photoId.map { id in
                [DiscoveryMember(
                    id: UUID(), nickname: "상대", age: 24,
                    genderLabel: "여성", intro: nil, interestLabels: [],
                    photos: [DiscoveryPhoto(id: id, kind: .real,
                                            photoRef: id)])]
            } ?? [],
            activityCodes: ["coffee"], activityTitles: ["카페"],
            startsAt: Date(), endsAt: Date(), regionLabel: "마포구",
            termsPreview: TermsSnapshot(
                startsAt: Date(), endsAt: Date(), regionLabel: "마포구",
                activityTitles: ["카페"], depositAmountKRW: 10_000,
                digest: "digest-\(name)"))
    }

    func testDiscoveryEpochRestartReplacesAndCannotLoop() async throws {
        let stub = StubPlanService()
        let first = makeCard(name: "첫 팀")
        let restarted = makeCard(name: "재시작 팀")
        stub.discoveryHandler = { _, cursor in
            if cursor == nil {
                return DiscoveryPage(cards: [first], nextCursor: "c1")
            }
            // PT422 restart: fresh first page, but it hands back
            // the cursor that just failed.
            return DiscoveryPage(cards: [restarted], nextCursor: "c1",
                                 restartedEpoch: true)
        }
        let store = makeStore(service: stub)
        await store.loadDiscovery(basisPlanId: UUID(), filter: .none)
        XCTAssertEqual(store.discovery.cards.map(\.teamName), ["첫 팀"])
        await store.loadMoreDiscovery()
        // Replaced, not appended onto the stale epoch; pagination
        // stops instead of looping restart -> same cursor.
        XCTAssertEqual(store.discovery.cards.map(\.teamName), ["재시작 팀"])
        XCTAssertFalse(store.discovery.hasMore)
        let calls = stub.discoveryCalls
        await store.loadMoreDiscovery()
        XCTAssertEqual(stub.discoveryCalls, calls)
        XCTAssertEqual(store.discovery.cards.map(\.teamName), ["재시작 팀"])
    }

    func testDiscoveryIneligibilityClearsEarlierPagesAndPhotos() async throws {
        let stub = StubPlanService()
        let photoId = UUID()
        let first = makeCard(name: "첫 팀")
        let second = makeCard(name: "다음 팀", photoId: photoId)
        let eligible = LockedBox(true)
        stub.discoveryHandler = { _, cursor in
            if !eligible.value {
                return DiscoveryPage(cards: [], nextCursor: nil, eligibility: DiscoveryEligibility(
                    eligible: false, myReasons: ["PHOTO_DISCLOSURE_OFF"],
                    teammateEligible: true, basisReasons: []))
            }
            if cursor == nil { return DiscoveryPage(cards: [first], nextCursor: "c1") }
            return DiscoveryPage(cards: [second], nextCursor: "c2")
        }
        stub.photoHandler = { _ in Data([1]) }
        let store = makeStore(service: stub)
        let basis = UUID()
        await store.loadDiscovery(basisPlanId: basis, filter: .none)
        await store.loadMoreDiscovery()
        await store.loadPhoto(photoId: photoId, basisPlanId: basis, opponentPlanId: second.planId)
        XCTAssertNotNil(store.cachedPhoto(photoId: photoId, basisPlanId: basis, opponentPlanId: second.planId))
        eligible.value = false
        await store.refreshDiscovery()
        XCTAssertTrue(store.discovery.cards.isEmpty)
        XCTAssertFalse(store.discovery.hasMore)
        XCTAssertNil(store.cachedPhoto(photoId: photoId, basisPlanId: basis, opponentPlanId: second.planId))
    }

    func testPhotoCacheEvictsUnreferencedPhotosOnRefresh() async throws {
        let photoId = UUID()
        let withPhoto = makeCard(name: "사진 팀", photoId: photoId)
        let without = makeCard(name: "다른 팀")
        let stub = StubPlanService()
        let box = LockedBox<[DiscoveryCard]>([withPhoto])
        stub.discoveryHandler = { _, _ in
            DiscoveryPage(cards: box.value, nextCursor: nil)
        }
        stub.photoHandler = { _ in Data([0x01]) }
        let store = makeStore(service: stub)
        let basis = UUID()
        await store.loadDiscovery(basisPlanId: basis, filter: .none)
        await store.loadPhoto(photoId: photoId, basisPlanId: basis,
                              opponentPlanId: withPhoto.planId)
        XCTAssertNotNil(store.cachedPhoto(photoId: photoId, basisPlanId: basis,
                                          opponentPlanId: withPhoto.planId))
        // Refresh drops the relation: its photo bytes are evicted.
        box.value = [without]
        await store.loadDiscovery(basisPlanId: basis, filter: .none)
        XCTAssertNil(store.cachedPhoto(photoId: photoId, basisPlanId: basis,
                                       opponentPlanId: withPhoto.planId))
    }

    // MARK: Relation-scoped photo cache (AUD2-01)

    private func makeDetail(id: UUID, status: ApplicationStatus = .consenting,
                            photoId: UUID?,
                            updatedAt: Date = Date()) -> ApplicationDetail {
        ApplicationDetail(
            summary: ApplicationSummary(
                id: id, direction: .received, status: status,
                opponentTeamName: "상대 팀",
                snapshot: status.isEnded ? nil : TermsSnapshot(
                    startsAt: Date(), endsAt: Date(), regionLabel: "마포구",
                    activityTitles: ["카페"], depositAmountKRW: 10_000,
                    digest: "digest"),
                myConsentState: .pending, consentDeadline: nil,
                paymentDeadline: nil, updatedAt: updatedAt),
            myTeamConsents: [], opponentProgress: .inProgress,
            reservation: nil,
            opponentMembers: photoId.map { photo in
                [DiscoveryMember(
                    id: UUID(), nickname: "상대", age: 24,
                    genderLabel: "여성", intro: nil, interestLabels: [],
                    photos: [DiscoveryPhoto(id: photo, kind: .real,
                                            photoRef: photo)])]
            } ?? [])
    }

    func testApplicationSafetyUsesProjectedSlotsAndRetainsUnknownBlockKey() async throws {
        let id = UUID()
        let photo = UUID()
        var detail = makeDetail(id: id, photoId: photo)
        detail.opponentMembers[0].slot = "b"
        let projected = detail
        let service = StubPlanService()
        service.applicationHandler = { _ in projected }
        service.photoHandler = { _ in Data([1]) }
        let store = makeStore(service: service)
        await store.refreshApplication(id: id)
        await store.loadPhoto(photoId: photo, applicationId: id)
        XCTAssertNotNil(store.cachedPhoto(photoId: photo, applicationId: id))
        do {
            _ = try await store.blockOpponent(applicationId: id, slot: .a)
            XCTFail("Missing opponent slot")
        } catch FormationFailure.unavailable {}
        XCTAssertTrue(service.blockKeys.isEmpty)

        let intent = PlanFlowStore.Slot.blockOpponent(id, .b)
        do {
            _ = try await store.blockOpponent(applicationId: id, slot: .b)
            XCTFail("Expected lost response")
        } catch FormationFailure.unknownOutcome {}
        XCTAssertTrue(store.hasUnknownOutcome(intent))
        XCTAssertNil(store.cachedPhoto(photoId: photo, applicationId: id))
        XCTAssertNil(store.applicationDetails[id])

        let state = try await store.blockOpponent(applicationId: id, slot: .b)
        XCTAssertEqual(state, .unblocked)
        XCTAssertEqual(service.blockKeys.count, 2)
        XCTAssertEqual(service.blockKeys.first, service.blockKeys.last)
        XCTAssertFalse(store.hasUnknownOutcome(intent))
        XCTAssertFalse(store.hasSafetyActions(applicationId: id))
    }

    func testApplicationReportRetryRequiresSameStatement() async throws {
        let id = UUID()
        var detail = makeDetail(id: id, photoId: UUID())
        detail.opponentMembers[0].slot = "a"
        let projected = detail
        let service = StubPlanService()
        service.applicationHandler = { _ in projected }
        let store = makeStore(service: service)
        await store.refreshApplication(id: id)
        do {
            try await store.reportOpponent(applicationId: id, slot: .a, reason: .other, statement: "사유")
            XCTFail("Expected lost response")
        } catch FormationFailure.unknownOutcome {}
        do {
            try await store.reportOpponent(applicationId: id, slot: .a, reason: .other, statement: "변경")
            XCTFail("Changed content must not be dispatched")
        } catch FormationFlowError.payloadMismatch {}
        try await store.reportOpponent(applicationId: id, slot: .a, reason: .other, statement: " 사유 ")
        XCTAssertEqual(service.reportKeys.count, 2)
        XCTAssertEqual(service.reportKeys.first, service.reportKeys.last)
        XCTAssertNotNil(store.applicationDetails[id])
    }

    func testApplicationSafetyRejectsEndedAndAmbiguousProjections() {
        var detail = makeDetail(id: UUID(), photoId: UUID())
        detail.opponentMembers[0].slot = "a"
        for status in [ApplicationStatus.consenting, .paymentPending, .confirmed, .completed] {
            detail.summary.status = status
            XCTAssertEqual(Set(detail.safetyOpponents.keys), [.a])
        }
        for status in [ApplicationStatus.invalidated, .declined, .cancelled, .unknown("future")] {
            detail.summary.status = status
            XCTAssertTrue(detail.safetyOpponents.isEmpty)
        }
        detail.summary.status = .consenting
        let duplicate = detail.opponentMembers[0]
        detail.opponentMembers.append(duplicate)
        XCTAssertTrue(detail.safetyOpponents.isEmpty)
    }

    func testPhotoBytesAreNotReusedAcrossRelations() async throws {
        // Same photoId in a discovery card and an Application:
        // each relation authorizes separately, and dropping one
        // relation evicts only its own bytes (AUD2-01).
        let photoId = UUID()
        let card = makeCard(name: "사진 팀", photoId: photoId)
        let applicationId = UUID()
        let stub = StubPlanService()
        let cards = LockedBox<[DiscoveryCard]>([card])
        stub.discoveryHandler = { _, _ in
            DiscoveryPage(cards: cards.value, nextCursor: nil)
        }
        let detail = makeDetail(id: applicationId, photoId: photoId)
        stub.applicationHandler = { _ in detail }
        stub.photoHandler = { _ in Data([0x01]) }
        let store = makeStore(service: stub)
        let basis = UUID()
        await store.loadDiscovery(basisPlanId: basis, filter: .none)
        await store.refreshApplication(id: applicationId)
        await store.loadPhoto(photoId: photoId, basisPlanId: basis,
                              opponentPlanId: card.planId)
        XCTAssertEqual(stub.photoCalls, 1)
        XCTAssertNotNil(store.cachedPhoto(photoId: photoId, basisPlanId: basis,
                                          opponentPlanId: card.planId))
        // Not visible to the Application relation yet.
        XCTAssertNil(store.cachedPhoto(photoId: photoId,
                                       applicationId: applicationId))
        await store.loadPhoto(photoId: photoId, applicationId: applicationId)
        XCTAssertEqual(stub.photoCalls, 2)
        XCTAssertNotNil(store.cachedPhoto(photoId: photoId,
                                          applicationId: applicationId))
        // Discovery drops the card: only its bytes are evicted.
        cards.value = []
        await store.loadDiscovery(basisPlanId: basis, filter: .none)
        XCTAssertNil(store.cachedPhoto(photoId: photoId, basisPlanId: basis,
                                       opponentPlanId: card.planId))
        XCTAssertNotNil(store.cachedPhoto(photoId: photoId,
                                          applicationId: applicationId))
        // A load for a relation whose projection does not
        // reference the photo never dispatches.
        await store.loadPhoto(photoId: photoId, basisPlanId: basis,
                              opponentPlanId: card.planId)
        XCTAssertEqual(stub.photoCalls, 2)
    }

    /// 화면이 그림으로 풀어 둔 사진도 저장 도구가 바이트를 거두면 함께 사라진다. 새 카드와 만남 화면이 모두 이 사진첩을 거친다.
    func testDecodedPhotoIsDroppedWithItsBytes() async throws {
        let applicationId = UUID(), photoId = UUID()
        let bytes = try XCTUnwrap(UIGraphicsImageRenderer(size: CGSize(width: 2, height: 2)).image { $0.fill(CGRect(x: 0, y: 0, width: 2, height: 2)) }.pngData())
        let stub = StubPlanService()
        let detail = makeDetail(id: applicationId, photoId: photoId)
        stub.applicationHandler = { _ in detail }
        stub.photoHandler = { _ in bytes }
        let store = makeStore(service: stub), book = PhotoBook()
        func shown() -> UIImage? { book.image(photoId, from: store.cachedPhoto(photoId: photoId, applicationId: applicationId)) }
        await store.refreshApplication(id: applicationId)
        XCTAssertNil(shown(), "받기 전에는 보여 줄 그림이 없다")
        await store.loadPhoto(photoId: photoId, applicationId: applicationId)
        XCTAssertNotNil(shown())
        XCTAssertTrue(shown() === shown(), "같은 사진은 한 번만 푼다")
        let before = store.photoCacheEpoch
        store.evictAllPhotos()
        XCTAssertNil(shown(), "거둔 사진은 화면에 남지 않는다")
        XCTAssertGreaterThan(store.photoCacheEpoch, before, "화면이 붙잡은 상대 정보와 열어 둔 창도 이 신호로 닫힌다")
        await store.loadPhoto(photoId: photoId, applicationId: applicationId)
        XCTAssertNotNil(shown())
        let evicted = store.photoCacheEpoch
        store.purge()
        XCTAssertNil(shown(), "계정이 바뀌면 남지 않는다")
        XCTAssertGreaterThan(store.photoCacheEpoch, evicted)
    }

    /// 앱이 모르는 활동이 와도 조건에서 빼지 않는다. 신청과 동의는 보이는 내용에 하는 것이다.
    func testTermsKeepActivitiesTheAppDoesNotKnow() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let terms = TermsSnapshot(startsAt: start, endsAt: start.addingTimeInterval(3 * 3600), regionLabel: "마포구",
                                  activityTitles: ["카페", "연날리기"], depositAmountKRW: 10_000, digest: "digest")
        let plan = TeamPlan(terms)
        XCTAssertEqual(plan.activities.count, 2)
        XCTAssertEqual(plan.activities.first, .coffee)
        XCTAssertEqual(plan.activities.last?.title, "연날리기")
        XCTAssertEqual(plan.length, 180)
        XCTAssertTrue(terms.whereAndWhat.contains("연날리기"))
    }

    func testListRefreshEndedOrAbsentInvalidatesDetailAndPhoto() async throws {
        let photoId = UUID()
        let applicationId = UUID()
        let active = makeDetail(id: applicationId, photoId: photoId)
        let stub = StubPlanService()
        let list = LockedBox<[ApplicationSummary]>([active.summary])
        stub.applicationsHandler = { _ in list.value }
        stub.applicationHandler = { _ in active }
        stub.photoHandler = { _ in Data([0x01]) }
        let store = makeStore(service: stub)
        await store.refreshApplications(teamId: teamId)
        await store.refreshApplication(id: applicationId)
        await store.loadPhoto(photoId: photoId, applicationId: applicationId)
        XCTAssertNotNil(store.cachedPhoto(photoId: photoId,
                                          applicationId: applicationId))
        // List now reports the Application ended/result-only:
        // cached opponent profile and photo are invalidated.
        list.value = [makeDetail(id: applicationId, status: .ended,
                                 photoId: nil).summary]
        await store.refreshApplications(teamId: teamId)
        XCTAssertTrue(
            store.applicationDetails[applicationId]?.opponentMembers.isEmpty
                == true)
        XCTAssertNil(store.cachedPhoto(photoId: photoId,
                                       applicationId: applicationId))
        // Re-seed active, then the Application disappears from
        // this team's list (block/removal): detail is dropped.
        list.value = [active.summary]
        await store.refreshApplications(teamId: teamId)
        await store.refreshApplication(id: applicationId)
        await store.loadPhoto(photoId: photoId, applicationId: applicationId)
        XCTAssertNotNil(store.cachedPhoto(photoId: photoId,
                                          applicationId: applicationId))
        list.value = []
        await store.refreshApplications(teamId: teamId)
        XCTAssertNil(store.applicationDetails[applicationId])
        XCTAssertNotNil(store.applicationDetailFailures[applicationId])
        XCTAssertNil(store.cachedPhoto(photoId: photoId,
                                       applicationId: applicationId))
    }

    func testLateDetailResponseCannotRestoreInvalidatedDetail() async throws {
        let photoId = UUID()
        let applicationId = UUID()
        let active = makeDetail(id: applicationId, photoId: photoId)
        let stub = StubPlanService()
        let list = LockedBox<[ApplicationSummary]>([active.summary])
        let slowDetail = LockedBox<Bool>(false)
        stub.applicationsHandler = { _ in list.value }
        stub.applicationHandler = { _ in
            if slowDetail.value {
                try await Task.sleep(for: .milliseconds(200))
            }
            return active
        }
        let store = makeStore(service: stub)
        await store.refreshApplications(teamId: teamId)
        await store.refreshApplication(id: applicationId)
        XCTAssertEqual(
            store.applicationDetails[applicationId]?.opponentMembers.count, 1)
        // A detail read dispatched before the list reports the
        // Application ended must not restore the opponent
        // profile when it lands afterwards.
        slowDetail.value = true
        let late = Task { await store.refreshApplication(id: applicationId) }
        try await Task.sleep(for: .milliseconds(30))
        list.value = [makeDetail(id: applicationId, status: .ended,
                                 photoId: nil).summary]
        await store.refreshApplications(teamId: teamId)
        await late.value
        XCTAssertTrue(
            store.applicationDetails[applicationId]?.opponentMembers.isEmpty
                == true)
    }

    func testLatePhotoResponseCannotReviveWithdrawnPhoto() async throws {
        // Withdrawal, then re-disclosure, while the original
        // load is in flight: the late response must not cache;
        // only a fresh load under the new disclosure may.
        let photoId = UUID()
        let applicationId = UUID()
        let stub = StubPlanService()
        let detail = LockedBox<ApplicationDetail>(
            makeDetail(id: applicationId, photoId: photoId))
        stub.applicationHandler = { _ in detail.value }
        stub.photoHandler = { _ in
            if stub.photoCalls == 1 {
                try await Task.sleep(for: .milliseconds(200))
            }
            return Data([0x01])
        }
        let store = makeStore(service: stub)
        await store.refreshApplication(id: applicationId)
        let late = Task {
            await store.loadPhoto(photoId: photoId,
                                  applicationId: applicationId)
        }
        try await Task.sleep(for: .milliseconds(30))
        detail.value = makeDetail(id: applicationId, photoId: nil)
        await store.refreshApplication(id: applicationId)
        detail.value = makeDetail(id: applicationId, photoId: photoId)
        await store.refreshApplication(id: applicationId)
        await late.value
        XCTAssertNil(store.cachedPhoto(photoId: photoId,
                                       applicationId: applicationId))
        await store.loadPhoto(photoId: photoId, applicationId: applicationId)
        XCTAssertNotNil(store.cachedPhoto(photoId: photoId,
                                          applicationId: applicationId))
    }

    func testDetailRefreshFailureClearsOpponentProfileAndPhoto() async throws {
        let photoId = UUID()
        let applicationId = UUID()
        let stub = StubPlanService()
        let denied = LockedBox<Bool>(false)
        let detail = makeDetail(id: applicationId, photoId: photoId)
        stub.applicationHandler = { _ in
            if denied.value { throw FormationFailure.unavailable }
            return detail
        }
        stub.photoHandler = { _ in Data([0x01]) }
        let store = makeStore(service: stub)
        await store.refreshApplication(id: applicationId)
        await store.loadPhoto(photoId: photoId, applicationId: applicationId)
        XCTAssertNotNil(store.cachedPhoto(photoId: photoId,
                                          applicationId: applicationId))
        denied.value = true
        await store.refreshApplication(id: applicationId)
        XCTAssertNotNil(store.applicationDetailFailures[applicationId])
        // Sprint 3.5 definitive-denial clearing: the whole
        // detail closes, not just the opponent profile.
        XCTAssertNil(store.applicationDetails[applicationId])
        XCTAssertNil(store.cachedPhoto(photoId: photoId,
                                       applicationId: applicationId))
    }

    func testDiscoveryFailureEvictsDiscoveryPhotos() async throws {
        let photoId = UUID()
        let card = makeCard(name: "사진 팀", photoId: photoId)
        let stub = StubPlanService()
        let failing = LockedBox<Bool>(false)
        stub.discoveryHandler = { _, _ in
            if failing.value { throw FormationFailure.generic }
            return DiscoveryPage(cards: [card], nextCursor: nil)
        }
        stub.photoHandler = { _ in Data([0x01]) }
        let store = makeStore(service: stub)
        let basis = UUID()
        await store.loadDiscovery(basisPlanId: basis, filter: .none)
        await store.loadPhoto(photoId: photoId, basisPlanId: basis,
                              opponentPlanId: card.planId)
        XCTAssertNotNil(store.cachedPhoto(photoId: photoId, basisPlanId: basis,
                                          opponentPlanId: card.planId))
        failing.value = true
        await store.loadDiscovery(basisPlanId: basis, filter: .none)
        XCTAssertNil(store.cachedPhoto(photoId: photoId, basisPlanId: basis,
                                       opponentPlanId: card.planId))
    }

    // MARK: Legacy publish/approve journal slot (AUD2-05)

    func testLegacyPublishSlotIsRecognizedAsUnfinishedIntent() {
        let planId = UUID()
        let versionId = UUID()
        // Current slot carries the displayed version.
        let current = PlanFlowStore.parsePublishIntentSlot(
            "plan_publish:\(planId.uuidString):\(versionId.uuidString)",
            planId: planId)
        XCTAssertEqual(current?.isApprove, false)
        XCTAssertEqual(current?.versionId, versionId)
        // Legacy slot without a version, and the unbound
        // `:none` form, are unfinished intents with no version
        // to replay — never silently discarded (AUD2-05).
        let legacy = PlanFlowStore.parsePublishIntentSlot(
            "plan_approve:\(planId.uuidString)", planId: planId)
        XCTAssertEqual(legacy?.isApprove, true)
        XCTAssertNil(legacy?.versionId)
        let unbound = PlanFlowStore.parsePublishIntentSlot(
            "plan_publish:\(planId.uuidString):none", planId: planId)
        XCTAssertEqual(unbound?.isApprove, false)
        XCTAssertNil(unbound?.versionId)
        // Another Plan's slot and a malformed version are not
        // this Plan's intent.
        XCTAssertNil(PlanFlowStore.parsePublishIntentSlot(
            "plan_publish:\(UUID().uuidString)", planId: planId))
        XCTAssertNil(PlanFlowStore.parsePublishIntentSlot(
            "plan_publish:\(planId.uuidString):bogus", planId: planId))
        XCTAssertNil(PlanFlowStore.parsePublishIntentSlot(
            "plan_pause:\(planId.uuidString)", planId: planId))
    }
}

/// Thread-safe cell for stub handlers in tests.
private final class LockedBox<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var _value: Value
    init(_ value: Value) { _value = value }
    var value: Value {
        get { lock.withLock { _value } }
        set { lock.withLock { _value = newValue } }
    }
}

/// Minimal stub: only the handlers a test installs are live; the
/// rest fail closed like the unconnected service.
private final class StubPlanService: PlanService, @unchecked Sendable {
    private let lock = NSLock()
    var discoveryHandler:
        (@Sendable (DiscoveryFilter, String?) async throws -> DiscoveryPage)?
    var createPlanHandler: (@Sendable (Int, UUID) async throws -> PlanSummary)?
    var publishHandler: (@Sendable (UUID, UUID) async throws -> PlanSummary)?
    var approveHandler: (@Sendable (UUID, UUID) async throws -> PlanSummary)?
    var photoHandler: (@Sendable (UUID) async throws -> Data)?
    var applicationsHandler:
        (@Sendable (UUID) async throws -> [ApplicationSummary])?
    var applicationHandler:
        (@Sendable (UUID) async throws -> ApplicationDetail)?
    private var _blockKeys: [UUID] = []
    private var _reportKeys: [UUID] = []
    var blockKeys: [UUID] { lock.withLock { _blockKeys } }
    var reportKeys: [UUID] { lock.withLock { _reportKeys } }

    func blockOpponent(applicationId: UUID, slot: ApplicationOpponentSlot,
                       idempotencyKey: UUID) async throws -> BlockState {
        let first = lock.withLock {
            _blockKeys.append(idempotencyKey)
            return _blockKeys.count == 1
        }
        if first { throw FormationFailure.unknownOutcome }
        return .unblocked
    }

    func reportOpponent(applicationId: UUID, slot: ApplicationOpponentSlot,
                        reason: FormationReportReason, statement: String?,
                        idempotencyKey: UUID) async throws {
        let first = lock.withLock {
            _reportKeys.append(idempotencyKey)
            return _reportKeys.count == 1
        }
        if first { throw FormationFailure.unknownOutcome }
    }

    private var _createAttempts = 0
    private var _createKeys: [UUID] = []
    private var _discoveryCalls = 0
    private var _publishVersionIds: [UUID] = []
    private var _publishKeys: [UUID] = []
    private var _approveVersionIds: [UUID] = []
    private var _photoCalls = 0
    var createAttempts: Int { lock.withLock { _createAttempts } }
    var createKeys: [UUID] { lock.withLock { _createKeys } }
    var discoveryCalls: Int { lock.withLock { _discoveryCalls } }
    var publishVersionIds: [UUID] { lock.withLock { _publishVersionIds } }
    var publishKeys: [UUID] { lock.withLock { _publishKeys } }
    var approveVersionIds: [UUID] { lock.withLock { _approveVersionIds } }
    var photoCalls: Int { lock.withLock { _photoCalls } }

    func discovery(basisPlanId: UUID, filter: DiscoveryFilter,
                   cursor: String?) async throws -> DiscoveryPage {
        guard let discoveryHandler else { throw FormationFailure.generic }
        lock.withLock { _discoveryCalls += 1 }
        return try await discoveryHandler(filter, cursor)
    }

    func photoData(photoId: UUID, basisPlanId: UUID?,
                   opponentPlanId: UUID?,
                   applicationId: UUID?) async throws -> Data {
        guard let photoHandler else { throw FormationFailure.generic }
        lock.withLock { _photoCalls += 1 }
        return try await photoHandler(photoId)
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
    func publishPlan(planId: UUID, versionId: UUID,
                     idempotencyKey: UUID) async throws -> PlanSummary {
        lock.withLock {
            _publishVersionIds.append(versionId)
            _publishKeys.append(idempotencyKey)
        }
        guard let publishHandler else { throw FormationFailure.generic }
        return try await publishHandler(versionId, idempotencyKey)
    }
    func approvePlan(planId: UUID, versionId: UUID,
                     idempotencyKey: UUID) async throws -> PlanSummary {
        lock.withLock { _approveVersionIds.append(versionId) }
        guard let approveHandler else { throw FormationFailure.generic }
        return try await approveHandler(versionId, idempotencyKey)
    }
    func pausePlan(planId: UUID, idempotencyKey: UUID) async throws -> PlanSummary {
        throw FormationFailure.generic
    }
    func closePlan(planId: UUID, idempotencyKey: UUID) async throws -> PlanSummary {
        throw FormationFailure.generic
    }
    func applications(teamId: UUID) async throws -> [ApplicationSummary] {
        guard let applicationsHandler else { return [] }
        return try await applicationsHandler(teamId)
    }
    func myApplications() async throws -> [ApplicationSummary] { [] }
    func application(id: UUID) async throws -> ApplicationDetail {
        guard let applicationHandler else { throw FormationFailure.generic }
        return try await applicationHandler(id)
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

    func testApplicationSafetyWireUsesOnlyApplicationSlotAndKey() async throws {
        let recorder = RecordingTransport()
        recorder.handler = { path, _ in
            if path.hasSuffix("application_safety_block") {
                return (200, #"{"data":{"block":{"state":"blocked"}}}"#)
            }
            return (200, #"{"data":{"report":{"reportId":"11111111-1111-4111-8111-111111111111","state":"submitted","createdAt":"2026-12-27T00:00:00Z"}}}"#)
        }
        let service = try makeService(recorder)
        let applicationId = UUID()
        let key = UUID()
        let state = try await service.blockOpponent(applicationId: applicationId, slot: .a, idempotencyKey: key)
        XCTAssertEqual(state, .blocked)
        try await service.reportOpponent(applicationId: applicationId, slot: .b,
                                         reason: .spam, statement: nil, idempotencyKey: key)
        XCTAssertEqual(recorder.requests.map(\.path), [
            "/rest/v1/rpc/application_safety_block", "/rest/v1/rpc/application_safety_report"
        ])
        let block = try XCTUnwrap(recorder.requests.first?.body)
        let report = try XCTUnwrap(recorder.requests.last?.body)
        XCTAssertEqual(Set(block.keys), ["p_application_id", "p_slot", "p_idempotency_key"])
        XCTAssertEqual(Set(report.keys), Set(block.keys).union(["p_reason_code", "p_statement"]))
        for body in [block, report] {
            XCTAssertEqual(body["p_application_id"] as? String, applicationId.uuidString.lowercased())
            XCTAssertEqual(body["p_idempotency_key"] as? String, key.uuidString.lowercased())
        }
        XCTAssertEqual(block["p_slot"] as? String, "a")
        XCTAssertEqual(report["p_slot"] as? String, "b")
        XCTAssertEqual(report["p_reason_code"] as? String, "spam")
        XCTAssertTrue(report["p_statement"] is NSNull)
    }

    func testPublishForwardsDisplayedVersionAndJournalKey() async throws {
        // AUD-S1-01/02: the displayed version is forwarded as-is;
        // the adapter never re-fetches the server's current
        // version (no plan_get), so a stale screen gets PT409
        // instead of silently approving a newer version.
        let recorder = RecordingTransport()
        let plan = planJSON
        recorder.handler = { _, _ in (200, plan) }
        let service = try makeService(recorder)
        let key = UUID()
        let displayedVersionId = "eeeeeeee-eeee-4eee-8eee-eeeeeeeeeeee"
        let summary = try await service.publishPlan(
            planId: XCTUnwrap(UUID(uuidString: planId)),
            versionId: XCTUnwrap(UUID(uuidString: displayedVersionId)),
            idempotencyKey: key)
        XCTAssertEqual(summary.versionId, UUID(uuidString: versionId))
        XCTAssertTrue(summary.publishRequested)
        XCTAssertEqual(summary.publishApproval, .awaitingPartner)
        XCTAssertEqual(summary.myPublishApproval, .consented)
        XCTAssertEqual(recorder.requests.map(\.path),
                       ["/rest/v1/rpc/plan_publish"])
        let publish = try XCTUnwrap(recorder.requests.last?.body)
        XCTAssertEqual(publish["p_version_id"] as? String, displayedVersionId)
        XCTAssertEqual(publish["p_idempotency_key"] as? String,
                       key.uuidString.lowercased())
        // Approve forwards the displayed version the same way.
        _ = try await service.approvePlan(
            planId: XCTUnwrap(UUID(uuidString: planId)),
            versionId: XCTUnwrap(UUID(uuidString: displayedVersionId)),
            idempotencyKey: UUID())
        XCTAssertEqual(recorder.requests.map(\.path),
                       ["/rest/v1/rpc/plan_publish",
                        "/rest/v1/rpc/plan_approve"])
        XCTAssertEqual(recorder.requests.last?.body["p_version_id"] as? String,
                       displayedVersionId)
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

    func testAnywherePlanSendsExplicitNullRegion() async throws {
        let recorder = RecordingTransport()
        let plan = planJSON
        recorder.handler = { _, _ in (200, plan) }
        let service = try makeService(recorder)
        let input = PlanInput(
            activityCodes: ["coffee"],
            startsAt: Date(timeIntervalSince1970: 1_800_000_000),
            endsAt: Date(timeIntervalSince1970: 1_800_007_200),
            regionLabel: "", genderCompositions: [], anywhere: true)
        _ = try await service.createPlan(
            teamId: XCTUnwrap(UUID(uuidString: teamId)), input: input,
            idempotencyKey: UUID())
        let body = try XCTUnwrap(recorder.requests.first?.body)
        XCTAssertTrue(body["p_region_code"] is NSNull)
        XCTAssertEqual(body["p_anywhere"] as? Bool, true)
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
        XCTAssertTrue(page.restartedEpoch)
        XCTAssertEqual(recorder.requests.count, 2)
        XCTAssertTrue(recorder.requests.last?.body["p_cursor"] is NSNull)
    }

    func testApplicationEndedResultOnlyNullMapping() async throws {
        // .022 P2-2: terminal/blocked DTO is result-only — terms,
        // opponentPlanId, opponentConsent, consentDeadline and
        // reservation are null and both member lists are empty.
        // The client must decode it without fabricating terms.
        let recorder = RecordingTransport()
        recorder.handler = { _, _ in
            (200, """
            {"data":{"applicationId":"cccccccc-cccc-4ccc-8ccc-cccccccccccc",
            "direction":"incoming","status":"ended",
            "projectionStatus":"ended",
            "myPlanId":"\(self.planId)",
            "opponentPlanId":null,"terms":null,"consentDeadline":null,
            "myTeamConsent":[],"opponentMembers":[],
            "opponentConsent":null,"reservation":null,
            "revision":2,"createdAt":"2026-12-25T18:00:00+09:00"}}
            """)
        }
        let service = try makeService(recorder)
        let detail = try await service.application(
            id: XCTUnwrap(UUID(uuidString: "cccccccc-cccc-4ccc-8ccc-cccccccccccc")))
        XCTAssertEqual(detail.summary.status, .ended)
        XCTAssertTrue(detail.summary.status.isEnded)
        XCTAssertEqual(detail.opponentProgress, .ended)
        XCTAssertNil(detail.summary.snapshot)
        XCTAssertNil(detail.opponentPlanId)
        XCTAssertNil(detail.summary.consentDeadline)
        XCTAssertNil(detail.reservation)
        XCTAssertTrue(detail.opponentMembers.isEmpty)
        XCTAssertTrue(detail.myTeamConsents.isEmpty)
        XCTAssertEqual(detail.summary.direction, .received)
    }

    func testApplicationCompletedMappingKeepsTermsAndParticipants()
        async throws {
        // .025: `completed` projects like `confirmed` — terms and
        // all participants present, never result-only.
        let recorder = RecordingTransport()
        recorder.handler = { _, _ in
            (200, """
            {"data":{"applicationId":"cccccccc-cccc-4ccc-8ccc-cccccccccccc",
            "direction":"incoming","status":"completed",
            "projectionStatus":"completed",
            "myPlanId":"\(self.planId)",
            "opponentPlanId":"dddddddd-dddd-4ddd-8ddd-dddddddddddd",
            "terms":{"meetingStartsAt":"2026-12-27T18:00:00+09:00",
            "meetingEndsAt":"2026-12-27T21:00:00+09:00",
            "regionCode":"마포구","activityCodes":["coffee"],
            "termsDigest":"digest"},
            "consentDeadline":null,
            "myTeamConsent":[
              {"accountId":"22222222-2222-4222-8222-222222222222",
               "isMe":true,"decision":"consented"},
              {"accountId":"33333333-3333-4333-8333-333333333333",
               "isMe":false,"decision":"consented"}],
            "opponentMembers":[
              {"slot":"a","nickname":"상대A","verifiedAge":24,
               "verifiedGender":"female","photos":[]},
              {"slot":"b","nickname":"상대B","verifiedAge":25,
               "verifiedGender":"female","photos":[]}],
            "opponentConsent":"complete",
            "reservation":{"state":"confirmed","acquiredAt":null,
            "paymentDeadline":null},
            "revision":9,"createdAt":"2026-12-25T18:00:00+09:00"}}
            """)
        }
        let service = try makeService(recorder)
        let detail = try await service.application(
            id: XCTUnwrap(UUID(uuidString: "cccccccc-cccc-4ccc-8ccc-cccccccccccc")))
        XCTAssertEqual(detail.summary.status, .completed)
        XCTAssertFalse(detail.summary.status.isEnded)
        XCTAssertTrue(detail.summary.status.opensMeetingDetail)
        XCTAssertNotNil(detail.summary.snapshot)
        XCTAssertEqual(detail.myTeamConsents.count, 2)
        XCTAssertEqual(detail.opponentMembers.map(\.nickname),
                       ["상대A", "상대B"])
        XCTAssertEqual(detail.opponentProgress, .complete)
    }
}
