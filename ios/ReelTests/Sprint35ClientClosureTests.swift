import Foundation
import XCTest
@testable import Reel

// Sprint 3.5 PR-1 (M1 client closure + M4 regression tests).
// Store/adapter-level pins for: definitive-denial clearing,
// session-failure promotion, completed-meeting entry points,
// inbox resolution without an active team, interest terminal
// states, journal reconciliation (reunion TERMS_CHANGED, plan
// version move + legacy slot, answer-media reserve slot),
// foreground refresh behavior, and photo evict/revalidate.
// None of this is backend, HTTP or Simulator E2E proof.

@MainActor
final class Sprint35ClientClosureTests: XCTestCase {
    private let accountId = UUID(
        uuidString: "22222222-2222-4222-8222-222222222222")!
    private let applicationId = UUID(
        uuidString: "11111111-1111-4111-8111-111111111111")!

    private func defaults() -> UserDefaults {
        UserDefaults(suiteName: "reel.tests.s35.\(UUID())")!
    }
    private func runner(_ defaults: UserDefaults)
        -> FormationMutationRunner {
        FormationMutationRunner(accountId: accountId,
                                defaults: defaults)
    }
    private let otherAccountId = UUID(
        uuidString: "dddddddd-dddd-4ddd-8ddd-dddddddddddd")!
    private func meetingStore(
        _ defaults: UserDefaults, _ service: FakeMeetingService,
        account: UUID? = nil
    ) -> MeetingFlowStore {
        let fixed = UUID()
        return MeetingFlowStore(
            runner: FormationMutationRunner(
                accountId: account ?? accountId, defaults: defaults),
            defaults: defaults, service: service,
            generation: { fixed })
    }
    private func answeredQuestion(_ questionId: UUID,
                                  isMine: Bool = false)
        -> MeetingQuestion {
        MeetingQuestion(
            id: questionId, isMine: isMine,
            counterpartNickname: "지민", counterpartSlot: "a",
            body: "질문", state: .answered,
            answer: MeetingAnswer(
                answerId: UUID(), kind: .text, body: "답변",
                createdAt: Date()),
            createdAt: Date())
    }

    // MARK: Definitive denial vs transient

    func testFailureClassification() {
        for failure in [FormationFailure.unavailable, .forbidden,
                        .accountRestricted, .unauthenticated,
                        .registrationIncomplete] {
            XCTAssertTrue(failure.isDefinitiveDenial, "\(failure)")
        }
        for failure in [FormationFailure.unknownOutcome, .generic,
                        .rateLimited(retryAfterSeconds: 1),
                        .invalidState, .versionConflict] {
            XCTAssertFalse(failure.isDefinitiveDenial, "\(failure)")
        }
        XCTAssertTrue(FormationFailure.unauthenticated.isSessionFailure)
        XCTAssertTrue(FormationFailure.accountRestricted.isSessionFailure)
        XCTAssertFalse(FormationFailure.forbidden.isSessionFailure)
        XCTAssertFalse(FormationFailure.unavailable.isSessionFailure)
    }

    func testRelationshipDenialClearsTransientKeepsAndPromotes()
        async {
        let service = FakeRelationshipService()
        let defaults = defaults()
        let fixed = UUID()
        let store = RelationshipFlowStore(
            runner: runner(defaults), defaults: defaults,
            service: service, generation: { fixed })
        var promoted: [FormationFailure] = []
        store.onSessionFailure = { promoted.append($0) }

        await store.refreshInterests(applicationId: applicationId)
        XCTAssertEqual(
            store.interests(applicationId: applicationId).value?.count, 1)

        await service.setInterestsFailure(.unknownOutcome)
        await store.refreshInterests(applicationId: applicationId)
        // Transient: last projection stays with failure marker.
        XCTAssertEqual(
            store.interests(applicationId: applicationId).value?.count, 1)
        XCTAssertEqual(
            store.interests(applicationId: applicationId).failure,
            .unknownOutcome)

        await service.setInterestsFailure(.accountRestricted)
        await store.refreshInterests(applicationId: applicationId)
        // Definitive denial: projection clears, session promotes.
        XCTAssertNil(
            store.interests(applicationId: applicationId).value)
        XCTAssertEqual(
            store.interests(applicationId: applicationId).failure,
            .accountRestricted)
        XCTAssertEqual(promoted, [.accountRestricted])
    }

    func testFriendshipEvictionAndDetailDenial() async {
        let service = FakeRelationshipService()
        let defaults = defaults()
        let fixed = UUID()
        let store = RelationshipFlowStore(
            runner: runner(defaults), defaults: defaults,
            service: service, generation: { fixed })
        let friendshipId = FakeRelationshipService.friendshipId

        await store.refreshFriendships()
        await store.refreshFriendship(id: friendshipId)
        await store.refreshDirectChat(id: friendshipId)
        XCTAssertNotNil(store.friendshipDetail(id: friendshipId).value)
        XCTAssertNotNil(store.directChat(id: friendshipId).value)

        // Vanished from the list: detail/chat caches evict.
        await service.setFriendships([])
        await store.refreshFriendships()
        XCTAssertNil(store.friendshipDetail(id: friendshipId).value)
        XCTAssertNil(store.directChat(id: friendshipId).value)

        // Detail definitive denial also removes the list row so
        // it cannot seed a fallback header. Reload detail and
        // chat first so the nil assertions below are not
        // trivially true from the earlier eviction.
        await service.setFriendships([FakeRelationshipService.friendship])
        await store.refreshFriendships()
        await store.refreshFriendship(id: friendshipId)
        await store.refreshDirectChat(id: friendshipId)
        XCTAssertNotNil(store.friendshipDetail(id: friendshipId).value)
        XCTAssertEqual(
            store.directChat(id: friendshipId).value?.messages.count, 1)
        await service.setFriendshipFailure(.unavailable)
        await store.refreshFriendship(id: friendshipId)
        XCTAssertNil(store.friendshipDetail(id: friendshipId).value)
        XCTAssertEqual(store.friendshipList.value?.count, 0)
        XCTAssertNil(store.directChat(id: friendshipId).value)
    }

    func testGroupDenialClearsAndListEvicts() async {
        let service = FakeGroupService()
        let defaults = defaults()
        let fixed = UUID()
        let store = GroupFlowStore(
            runner: runner(defaults), defaults: defaults,
            service: service, generation: { fixed })
        var promoted: [FormationFailure] = []
        store.onSessionFailure = { promoted.append($0) }
        let groupId = FakeGroupService.group.id

        await store.refreshGroups()
        await store.refreshProposals(groupId: groupId)
        XCTAssertNotNil(store.group(id: groupId).value)
        XCTAssertEqual(store.proposalList(groupId: groupId).value?.count, 1)

        await service.setGroups([])
        await store.refreshGroups()
        XCTAssertNil(store.group(id: groupId).value)
        XCTAssertNil(store.proposalList(groupId: groupId).value)

        await service.setGroups([FakeGroupService.group])
        await store.refreshGroups()
        await service.setGroupsFailure(.unauthenticated)
        await store.refreshGroups()
        XCTAssertNil(store.groupList.value)
        XCTAssertNil(store.group(id: groupId).value)
        XCTAssertEqual(promoted, [.unauthenticated])
    }

    func testMeetingDenialClearsAllSections() async {
        let service = FakeMeetingService()
        let defaults = defaults()
        let fixed = UUID()
        let store = MeetingFlowStore(
            runner: runner(defaults), defaults: defaults,
            service: service, generation: { fixed })
        var promoted: [FormationFailure] = []
        store.onSessionFailure = { promoted.append($0) }

        await store.refreshMeetingDetail(applicationId: applicationId)
        await store.refreshPayment(applicationId: applicationId)
        await store.refreshQuestions(applicationId: applicationId)
        await store.refreshChat(applicationId: applicationId)
        await store.refreshAttendance(applicationId: applicationId)
        XCTAssertNotNil(store.detail(applicationId: applicationId).value)
        XCTAssertNotNil(store.payment(applicationId: applicationId).value)
        XCTAssertNotNil(store.chat(applicationId: applicationId).value)

        await service.setChatFailure(.unknownOutcome)
        await store.refreshChat(applicationId: applicationId)
        XCTAssertNotNil(store.chat(applicationId: applicationId).value)

        await service.setChatFailure(.forbidden)
        await store.refreshChat(applicationId: applicationId)
        XCTAssertNil(store.chat(applicationId: applicationId).value)
        XCTAssertNil(store.payment(applicationId: applicationId).value)
        XCTAssertNil(store.questionList(applicationId: applicationId).value)
        XCTAssertNil(store.attendance(applicationId: applicationId).value)
        XCTAssertNil(store.detail(applicationId: applicationId).value)
        XCTAssertTrue(promoted.isEmpty)

        await service.setChatFailure(.unauthenticated)
        await store.refreshChat(applicationId: applicationId)
        XCTAssertEqual(promoted, [.unauthenticated])
    }

    func testHomeSessionPromotionWiring() async throws {
        let environment = try FoundationAPIEnvironment(
            baseURL: XCTUnwrap(URL(string: "http://127.0.0.1:55321")),
            publicKey: "synthetic")
        let client = FoundationAPIClient(environment: environment) {
            request in
            (Data(#"{"error":{"code":"ACCOUNT_RESTRICTED"}}"#.utf8),
             try XCTUnwrap(HTTPURLResponse(
                url: XCTUnwrap(request.url), statusCode: 403,
                httpVersion: nil, headerFields: nil)))
        }
        let api = FormationAPI(client: client) { "synthetic" }
        let home = FormationHomeStore(
            api: api, accountId: accountId, defaults: defaults())
        XCTAssertNil(home.sessionFailure)
        do {
            _ = try await home.groupFlow.resolveGroup(
                applicationId: applicationId)
            XCTFail("restricted resolve must throw")
        } catch let failure as FormationFailure {
            XCTAssertEqual(failure, .accountRestricted)
        }
        XCTAssertEqual(home.sessionFailure, .accountRestricted)
    }

    // MARK: Completed meeting entry points

    func testCompletedMeetingInteractionReachability() {
        func payment(_ status: ApplicationStatus) -> PaymentStatus {
            PaymentStatus(
                applicationId: applicationId, applicationStatus: status,
                reservationState: nil, amountKRW: 10_000,
                currency: "KRW", myObligation: nil, paidCount: 4,
                totalCount: 4, paymentDeadline: nil, confirmedAt: nil,
                graceUntil: nil, fullRefundUntil: nil,
                meetingStartsAt: nil, meetingEndsAt: nil)
        }
        XCTAssertTrue(payment(.confirmed).showsInteractionCard)
        XCTAssertTrue(payment(.completed).showsInteractionCard)
        XCTAssertFalse(payment(.completed).showsReportCard)
        XCTAssertFalse(payment(.cancelled).showsInteractionCard)
        XCTAssertTrue(payment(.cancelled).showsReportCard)
        XCTAssertFalse(payment(.paymentPending).showsInteractionCard)

        for status in [ApplicationStatus.paymentPending, .confirmed,
                       .cancelled, .completed, .paymentFailed,
                       .expired, .ended] {
            XCTAssertTrue(status.opensMeetingDetail, "\(status)")
        }
        for status in [ApplicationStatus.applied, .consenting,
                       .declined, .withdrawn, .invalidated] {
            XCTAssertFalse(status.opensMeetingDetail, "\(status)")
        }
    }

    // MARK: Inbox resolution without active team / interest terminal

    func testApplicationDetailReachableWithoutTeamAndDenialClears()
        async {
        let service = FakePlanService()
        let defaults = defaults()
        let fixed = UUID()
        let store = PlanFlowStore(
            runner: runner(defaults), defaults: defaults,
            service: service, generation: { fixed })
        // Completed detail resolves on its own projection; no
        // active-team match is required at store level.
        await store.refreshApplication(id: applicationId)
        let detail = store.applicationDetails[applicationId]
        XCTAssertEqual(detail?.summary.status, .completed)
        XCTAssertNotNil(detail?.myPlanId)
        XCTAssertNil(store.applicationDetailFailures[applicationId])

        await service.setApplicationFailure(.unavailable)
        await store.refreshApplication(id: applicationId)
        XCTAssertNil(store.applicationDetails[applicationId])
        XCTAssertEqual(
            store.applicationDetailFailures[applicationId],
            .unavailable)
    }

    // MARK: Journal reconciliation

    func testReunionTermsChangedFreshDecisionUnblocked() async throws {
        let service = FakeGroupService()
        let defaults = defaults()
        let fixed = UUID()
        let store = GroupFlowStore(
            runner: runner(defaults), defaults: defaults,
            service: service, generation: { fixed })
        let slot = GroupFlowStore.Slot.decide(
            FakeGroupService.proposal.id)

        await service.setDecideBehavior(.unknownThenSucceed)
        do {
            _ = try await store.decideConsent(
                proposal: FakeGroupService.proposal,
                decision: .consent, consentWaiver: true)
            XCTFail("unknown outcome must throw")
        } catch let failure as FormationFailure {
            XCTAssertEqual(failure, .unknownOutcome)
        }
        XCTAssertTrue(store.hasUnknownOutcome(slot))

        // Terms moved; the fresh explicit decision against the
        // new digest reconciles the superseded intent instead
        // of deadlocking on payload mismatch.
        var moved = FakeGroupService.proposal
        moved.termsDigest = "new-digest"
        await service.setProposal(moved)
        let decided = try await store.decideConsent(
            proposal: moved, decision: .consent, consentWaiver: true)
        XCTAssertEqual(decided.myDecision, .consent)
        XCTAssertFalse(store.hasUnknownOutcome(slot))
    }

    func testReunionRetryRejectionProvesNonCommit() async throws {
        let service = FakeGroupService()
        let defaults = defaults()
        let fixed = UUID()
        let store = GroupFlowStore(
            runner: runner(defaults), defaults: defaults,
            service: service, generation: { fixed })
        let slot = GroupFlowStore.Slot.decide(
            FakeGroupService.proposal.id)

        await service.setDecideBehavior(.unknownThenTermsChanged)
        do {
            _ = try await store.decideConsent(
                proposal: FakeGroupService.proposal,
                decision: .consent, consentWaiver: true)
            XCTFail("unknown outcome must throw")
        } catch let failure as FormationFailure {
            XCTAssertEqual(failure, .unknownOutcome)
        }
        var moved = FakeGroupService.proposal
        moved.termsDigest = "new-digest"
        await service.setProposal(moved)
        // Same-payload retry rejected with TERMS_CHANGED:
        // receipt lookup precedes the terms check, so the
        // original did not commit and the intent finishes.
        do {
            _ = try await store.decideConsent(
                proposal: FakeGroupService.proposal,
                decision: .consent, consentWaiver: true)
            XCTFail("TERMS_CHANGED must throw")
        } catch let failure as FormationFailure {
            XCTAssertEqual(failure, .versionConflict)
        }
        XCTAssertFalse(store.hasUnknownOutcome(slot))

        await service.setDecideBehavior(.succeed)
        let decided = try await store.decideConsent(
            proposal: moved, decision: .consent, consentWaiver: true)
        XCTAssertEqual(decided.myDecision, .consent)
    }

    func testPlanPublishVersionMoveReconciliation() async throws {
        let service = FakePlanService()
        let defaults = defaults()
        let fixed = UUID()
        let store = PlanFlowStore(
            runner: runner(defaults), defaults: defaults,
            service: service, generation: { fixed })
        let v1 = FakePlanService.plan(versionId: FakePlanService.v1)
        let slot = PlanFlowStore.Slot.publishPlan(v1)

        await service.setPublishBehavior(.unknownOnce)
        do {
            _ = try await store.publishPlan(v1)
            XCTFail("unknown outcome must throw")
        } catch let failure as FormationFailure {
            XCTAssertEqual(failure, .unknownOutcome)
        }
        XCTAssertTrue(store.hasUnknownOutcome(slot))

        // Version moved server-side; same-version retry is
        // rejected and reconciles instead of blocking forever.
        let v2 = FakePlanService.plan(versionId: FakePlanService.v2)
        await service.setPlans([v2])
        await service.setPublishBehavior(.versionGate)
        do {
            _ = try await store.publishPlan(v1)
            XCTFail("stale version must conflict")
        } catch let failure as FormationFailure {
            XCTAssertEqual(failure, .versionConflict)
        }
        XCTAssertFalse(store.hasUnknownOutcome(slot))

        let published = try await store.publishPlan(v2)
        XCTAssertEqual(published.versionId, FakePlanService.v2)
    }

    func testPlanPublishLegacySlotReconciliation() async throws {
        let service = FakePlanService()
        let defaults = defaults()
        // Seed a legacy version-less unfinished intent before
        // the store seeds its unknown-outcome marks.
        struct LegacyPayload: Encodable { let planId: String }
        let journal = MutationJournal(
            defaults: defaults, account: accountId)
        _ = try journal.intent(
            "plan_publish:\(FakePlanService.planId.uuidString)",
            LegacyPayload(planId: FakePlanService.planId.uuidString))
        let fixed = UUID()
        let store = PlanFlowStore(
            runner: runner(defaults), defaults: defaults,
            service: service, generation: { fixed })
        XCTAssertNotNil(
            store.unknownPublishIntent(planId: FakePlanService.planId))

        let v2 = FakePlanService.plan(versionId: FakePlanService.v2)
        await service.setPlans([v2])
        await service.setPublishBehavior(.versionGate)
        let published = try await store.publishPlan(v2)
        XCTAssertEqual(published.versionId, FakePlanService.v2)
        XCTAssertNil(
            store.unknownPublishIntent(planId: FakePlanService.planId))
    }

    func testAnswerReserveSlotRecovery() async throws {
        let meeting = FakeMeetingService()
        let media = FakeAnswerMediaService()
        let defaults = defaults()
        let fixed = UUID()
        let store = MeetingFlowStore(
            runner: runner(defaults), defaults: defaults,
            service: meeting, generation: { fixed })
        let questionId = UUID()
        let reserveSlot = MeetingFlowStore.Slot
            .answerMediaReserve(questionId)

        let first = try await store.reserveAnswerMedia(
            applicationId: applicationId, questionId: questionId,
            service: media)
        // Retained until the answer confirms.
        XCTAssertTrue(store.hasUnknownOutcome(reserveSlot))

        await meeting.setAnswerBehavior(.unknownOnce)
        do {
            _ = try await store.answerQuestion(
                applicationId: applicationId, questionId: questionId,
                kind: .dailyShare, body: nil,
                mediaRef: first.mediaRef)
            XCTFail("unknown answer must throw")
        } catch let failure as FormationFailure {
            XCTAssertEqual(failure, .unknownOutcome)
        }

        // Retry recovers the identical reservation under the
        // identical journal key, so the answer payload matches.
        let second = try await store.reserveAnswerMedia(
            applicationId: applicationId, questionId: questionId,
            service: media)
        XCTAssertEqual(second.mediaRef, first.mediaRef)
        let keys = await media.reserveKeys
        XCTAssertEqual(keys.count, 2)
        XCTAssertEqual(keys[0], keys[1])

        _ = try await store.answerQuestion(
            applicationId: applicationId, questionId: questionId,
            kind: .dailyShare, body: nil, mediaRef: second.mediaRef)
        store.finishAnswerMediaReserve(questionId: questionId)
        XCTAssertFalse(store.hasUnknownOutcome(reserveSlot))
    }

    // MARK: Attendance choice journal persistence (2026-12-27)

    func testAttendanceChoiceSurvivesRelaunchAndLocksOpposite()
        async throws {
        let meeting = FakeMeetingService()
        let defaults = defaults()
        let slot = MeetingFlowStore.Slot.confirm(
            applicationId, slot: "a")
        let store = meetingStore(defaults, meeting)
        await meeting.setConfirmBehavior(.unknownOnce)
        do {
            _ = try await store.confirmCounterpart(
                applicationId: applicationId, slot: "a",
                attended: true)
            XCTFail("unknown outcome must throw")
        } catch let failure as FormationFailure {
            XCTAssertEqual(failure, .unknownOutcome)
        }
        XCTAssertTrue(store.hasUnknownOutcome(slot))
        XCTAssertEqual(
            store.pendingConfirmChoice(
                applicationId: applicationId, slot: "a"), true)

        // Relaunch: a fresh runner/store over the same
        // defaults recovers the choice from the journal
        // digest alone, with no projection read.
        let relaunched = meetingStore(defaults, meeting)
        XCTAssertTrue(relaunched.hasUnknownOutcome(slot))
        XCTAssertEqual(
            relaunched.pendingConfirmChoice(
                applicationId: applicationId, slot: "a"), true)

        // Opposite choice is refused before dispatch and
        // does not poison the recovered lock.
        do {
            _ = try await relaunched.confirmCounterpart(
                applicationId: applicationId, slot: "a",
                attended: false)
            XCTFail("opposite choice must be refused")
        } catch FormationFlowError.payloadMismatch {
        }
        var calls = await meeting.confirmCalls
        XCTAssertEqual(calls.count, 1)
        XCTAssertEqual(
            relaunched.pendingConfirmChoice(
                applicationId: applicationId, slot: "a"), true)

        // Same choice retries under the identical journal
        // key; the confirmed outcome clears choice and lock.
        _ = try await relaunched.confirmCounterpart(
            applicationId: applicationId, slot: "a",
            attended: true)
        calls = await meeting.confirmCalls
        XCTAssertEqual(calls.count, 2)
        XCTAssertEqual(calls[0].key, calls[1].key)
        XCTAssertFalse(relaunched.hasUnknownOutcome(slot))
        XCTAssertNil(relaunched.pendingConfirmChoice(
            applicationId: applicationId, slot: "a"))
        XCTAssertFalse(MutationJournal(
            defaults: defaults, account: accountId)
            .pendingSlots().contains(slot))
    }

    func testAttendanceChoiceAccountIsolationAndProjectionClear()
        async throws {
        let meeting = FakeMeetingService()
        let defaults = defaults()
        let slot = MeetingFlowStore.Slot.confirm(
            applicationId, slot: "a")
        let store = meetingStore(defaults, meeting)
        await meeting.setConfirmBehavior(.unknownOnce)
        do {
            _ = try await store.confirmCounterpart(
                applicationId: applicationId, slot: "a",
                attended: false)
            XCTFail("unknown outcome must throw")
        } catch let failure as FormationFailure {
            XCTAssertEqual(failure, .unknownOutcome)
        }

        // Another account sees neither the mark nor the
        // choice, and the original lock is untouched.
        let other = meetingStore(
            defaults, meeting, account: otherAccountId)
        XCTAssertFalse(other.hasUnknownOutcome(slot))
        XCTAssertNil(other.pendingConfirmChoice(
            applicationId: applicationId, slot: "a"))
        XCTAssertEqual(
            store.pendingConfirmChoice(
                applicationId: applicationId, slot: "a"), false)

        // A nil or opposite projection proves nothing and
        // retains the intent.
        let relaunched = meetingStore(defaults, meeting)
        await meeting.setCounterparts([CounterpartAttendance(
            slot: "a", nickname: "지민", state: .pending,
            myConfirmation: true)])
        await relaunched.refreshAttendance(
            applicationId: applicationId)
        XCTAssertTrue(relaunched.hasUnknownOutcome(slot))
        XCTAssertEqual(
            relaunched.pendingConfirmChoice(
                applicationId: applicationId, slot: "a"), false)

        // The projection recording exactly the journaled
        // choice reconciles and clears it.
        await meeting.setCounterparts([CounterpartAttendance(
            slot: "a", nickname: "지민", state: .pending,
            myConfirmation: false)])
        await relaunched.refreshAttendance(
            applicationId: applicationId)
        XCTAssertFalse(relaunched.hasUnknownOutcome(slot))
        XCTAssertNil(relaunched.pendingConfirmChoice(
            applicationId: applicationId, slot: "a"))
        XCTAssertFalse(MutationJournal(
            defaults: defaults, account: accountId)
            .pendingSlots().contains(slot))
    }

    func testAttendanceChoiceRetryRejectionRetainsLock()
        async throws {
        let meeting = FakeMeetingService()
        let defaults = defaults()
        let slot = MeetingFlowStore.Slot.confirm(
            applicationId, slot: "a")
        let store = meetingStore(defaults, meeting)
        await meeting.setConfirmBehavior(.unknownOnce)
        do {
            _ = try await store.confirmCounterpart(
                applicationId: applicationId, slot: "a",
                attended: true)
            XCTFail("unknown outcome must throw")
        } catch let failure as FormationFailure {
            XCTAssertEqual(failure, .unknownOutcome)
        }
        // A confirmed rejection of the RETRY is not a
        // confirmed failure of the original dispatch: the
        // journal entry, mark and choice all survive it.
        await meeting.setConfirmBehavior(.rejectForbidden)
        do {
            _ = try await store.confirmCounterpart(
                applicationId: applicationId, slot: "a",
                attended: true)
            XCTFail("retry rejection must throw")
        } catch let failure as FormationFailure {
            XCTAssertEqual(failure, .forbidden)
        }
        XCTAssertTrue(store.hasUnknownOutcome(slot))
        XCTAssertEqual(
            store.pendingConfirmChoice(
                applicationId: applicationId, slot: "a"), true)
        XCTAssertTrue(MutationJournal(
            defaults: defaults, account: accountId)
            .pendingSlots().contains(slot))

        await meeting.setConfirmBehavior(.succeed)
        _ = try await store.confirmCounterpart(
            applicationId: applicationId, slot: "a",
            attended: true)
        XCTAssertFalse(store.hasUnknownOutcome(slot))
        XCTAssertNil(store.pendingConfirmChoice(
            applicationId: applicationId, slot: "a"))
    }

    // MARK: Media reservation abandonment (2026-12-27)

    func testAnswerMediaAbandonAllowsTextAndDoesNotResurrect()
        async throws {
        let meeting = FakeMeetingService()
        let media = FakeAnswerMediaService()
        let defaults = defaults()
        let store = meetingStore(defaults, meeting)
        let questionId = UUID()
        let reserveSlot = MeetingFlowStore.Slot
            .answerMediaReserve(questionId)

        _ = try await store.reserveAnswerMedia(
            applicationId: applicationId, questionId: questionId,
            service: media)
        XCTAssertTrue(store.hasUnknownOutcome(reserveSlot))
        XCTAssertTrue(store.canAbandonAnswerMediaReserve(
            questionId: questionId))

        // Explicit abandonment terminates the retained
        // intent; the text-only answer then succeeds with
        // no media attached.
        XCTAssertTrue(store.abandonAnswerMediaReserve(
            questionId: questionId))
        XCTAssertFalse(store.hasUnknownOutcome(reserveSlot))
        let answered = try await store.answerQuestion(
            applicationId: applicationId, questionId: questionId,
            body: "텍스트 답변")
        XCTAssertEqual(answered.answer?.kind, .text)
        XCTAssertEqual(answered.answer?.body, "텍스트 답변")
        XCTAssertNil(answered.answer?.mediaRef)
        let calls = await meeting.answerCalls
        XCTAssertEqual(calls.count, 1)
        XCTAssertNil(calls[0].mediaRef)

        // Relaunch: the abandoned intent does not resurrect
        // and a second abandonment is a no-op.
        let relaunched = meetingStore(defaults, meeting)
        XCTAssertFalse(relaunched.hasUnknownOutcome(reserveSlot))
        XCTAssertFalse(relaunched.canAbandonAnswerMediaReserve(
            questionId: questionId))
        XCTAssertFalse(relaunched.abandonAnswerMediaReserve(
            questionId: questionId))
        XCTAssertFalse(MutationJournal(
            defaults: defaults, account: accountId)
            .pendingSlots().contains(reserveSlot))

        // A fresh reserve after abandonment mints a new key
        // instead of replaying the abandoned intent.
        let secondQuestionId = UUID()
        _ = try await store.reserveAnswerMedia(
            applicationId: applicationId,
            questionId: secondQuestionId, service: media)
        XCTAssertTrue(store.abandonAnswerMediaReserve(
            questionId: secondQuestionId))
        _ = try await store.reserveAnswerMedia(
            applicationId: applicationId,
            questionId: secondQuestionId, service: media)
        let keys = await media.reserveKeys
        XCTAssertEqual(keys.count, 3)
        XCTAssertNotEqual(keys[1], keys[2])
    }

    func testAnswerMediaAbandonAccountIsolation() async throws {
        let meeting = FakeMeetingService()
        let media = FakeAnswerMediaService()
        let defaults = defaults()
        let store = meetingStore(defaults, meeting)
        let questionId = UUID()
        let reserveSlot = MeetingFlowStore.Slot
            .answerMediaReserve(questionId)
        _ = try await store.reserveAnswerMedia(
            applicationId: applicationId, questionId: questionId,
            service: media)

        // Another account can neither see nor abandon it.
        let other = meetingStore(
            defaults, meeting, account: otherAccountId)
        XCTAssertFalse(other.hasUnknownOutcome(reserveSlot))
        XCTAssertFalse(other.canAbandonAnswerMediaReserve(
            questionId: questionId))
        XCTAssertFalse(other.abandonAnswerMediaReserve(
            questionId: questionId))
        XCTAssertTrue(store.hasUnknownOutcome(reserveSlot))
        XCTAssertTrue(MutationJournal(
            defaults: defaults, account: accountId)
            .pendingSlots().contains(reserveSlot))

        XCTAssertTrue(store.abandonAnswerMediaReserve(
            questionId: questionId))
        XCTAssertFalse(store.hasUnknownOutcome(reserveSlot))
    }

    func testAnswerMediaAbandonDeniedWhileAnswerUnfinishedOrConfirmed()
        async throws {
        let meeting = FakeMeetingService()
        let media = FakeAnswerMediaService()
        let defaults = defaults()
        let store = meetingStore(defaults, meeting)
        let questionId = UUID()
        let reserveSlot = MeetingFlowStore.Slot
            .answerMediaReserve(questionId)
        let reservation = try await store.reserveAnswerMedia(
            applicationId: applicationId, questionId: questionId,
            service: media)

        // Answer intent unfinished (its payload carries the
        // mediaRef): abandonment is denied and both intents
        // survive for the same-answer retry.
        await meeting.setAnswerBehavior(.unknownOnce)
        do {
            _ = try await store.answerQuestion(
                applicationId: applicationId, questionId: questionId,
                kind: .dailyShare, body: nil,
                mediaRef: reservation.mediaRef)
            XCTFail("unknown answer must throw")
        } catch let failure as FormationFailure {
            XCTAssertEqual(failure, .unknownOutcome)
        }
        XCTAssertFalse(store.canAbandonAnswerMediaReserve(
            questionId: questionId))
        XCTAssertFalse(store.abandonAnswerMediaReserve(
            questionId: questionId))
        XCTAssertTrue(store.hasUnknownOutcome(reserveSlot))
        XCTAssertTrue(store.hasUnknownOutcome(
            MeetingFlowStore.Slot.answerQuestion(questionId)))

        _ = try await store.answerQuestion(
            applicationId: applicationId, questionId: questionId,
            kind: .dailyShare, body: nil,
            mediaRef: reservation.mediaRef)
        store.finishAnswerMediaReserve(questionId: questionId)

        // After the confirmed answer, abandonment is a
        // no-op and cannot reopen the question.
        XCTAssertFalse(store.abandonAnswerMediaReserve(
            questionId: questionId))
        XCTAssertFalse(store.hasUnknownOutcome(reserveSlot))

        // A retained reserve left behind a projected answer
        // is reconciled by the projection, not abandoned.
        let secondQuestionId = UUID()
        _ = try await store.reserveAnswerMedia(
            applicationId: applicationId,
            questionId: secondQuestionId, service: media)
        await meeting.setQuestions(
            [answeredQuestion(secondQuestionId)])
        await store.refreshQuestions(applicationId: applicationId)
        XCTAssertFalse(store.hasUnknownOutcome(
            MeetingFlowStore.Slot
                .answerMediaReserve(secondQuestionId)))
        XCTAssertFalse(store.abandonAnswerMediaReserve(
            questionId: secondQuestionId))
    }

    // MARK: Foreground refresh + photo evict/revalidate

    func testDiscoveryRefreshAndPhotoRevalidateEvict() async {
        let service = FakePlanService()
        let defaults = defaults()
        let fixed = UUID()
        let store = PlanFlowStore(
            runner: runner(defaults), defaults: defaults,
            service: service, generation: { fixed })
        let basisId = FakePlanService.planId
        let card = FakePlanService.card
        let photoId = FakePlanService.photoId

        await store.loadDiscovery(basisPlanId: basisId, filter: .none)
        XCTAssertEqual(store.discovery.cards.count, 1)
        await store.loadPhoto(photoId: photoId, basisPlanId: basisId,
                              opponentPlanId: card.planId)
        XCTAssertNotNil(store.cachedPhoto(
            photoId: photoId, basisPlanId: basisId,
            opponentPlanId: card.planId))
        var calls = await service.photoCalls
        XCTAssertEqual(calls, 1)
        // Cache hit does not refetch; revalidate does.
        await store.loadPhoto(photoId: photoId, basisPlanId: basisId,
                              opponentPlanId: card.planId)
        calls = await service.photoCalls
        XCTAssertEqual(calls, 1)
        await store.loadPhoto(photoId: photoId, basisPlanId: basisId,
                              opponentPlanId: card.planId,
                              revalidate: true)
        calls = await service.photoCalls
        XCTAssertEqual(calls, 2)

        // Block-hook eviction drops bytes immediately.
        store.evictAllPhotos()
        XCTAssertNil(store.cachedPhoto(
            photoId: photoId, basisPlanId: basisId,
            opponentPlanId: card.planId))
        await store.loadPhoto(photoId: photoId, basisPlanId: basisId,
                              opponentPlanId: card.planId)
        XCTAssertNotNil(store.cachedPhoto(
            photoId: photoId, basisPlanId: basisId,
            opponentPlanId: card.planId))

        // Foreground refresh: transient keeps cards, denial clears.
        await service.setDiscoveryFailure(.unknownOutcome)
        await store.refreshDiscovery()
        XCTAssertEqual(store.discovery.cards.count, 1)
        XCTAssertEqual(store.discovery.failure, .unknownOutcome)
        await service.setDiscoveryFailure(.forbidden)
        await store.refreshDiscovery()
        XCTAssertEqual(store.discovery.cards.count, 0)
        XCTAssertNil(store.cachedPhoto(
            photoId: photoId, basisPlanId: basisId,
            opponentPlanId: card.planId))
    }

    // MARK: Inbox titles / mark-read merge / bare status mapping

    func testInboxTitles() {
        func title(_ type: String) -> String {
            InboxEvent(eventId: UUID(), eventType: type,
                       destinationKind: .plan, destinationId: UUID(),
                       createdAt: Date(), readAt: nil).title
        }
        XCTAssertEqual(title("plan.created"), "약속이 만들어졌어요")
        XCTAssertEqual(title("reservation.acquired"), "임시 예약이 잡혔어요")
        XCTAssertEqual(title("application.consent_complete"),
                       "전원 동의가 모였어요")
        XCTAssertEqual(title("application.reconsent_required"),
                       "다시 동의가 필요해요")
    }

    func testInboxMarkReadSurvivesReload() async {
        let event = InboxEvent(
            eventId: UUID(), eventType: "group.retained",
            destinationKind: .group, destinationId: UUID(),
            createdAt: Date(), readAt: nil)
        let service = FakeInboxService(events: [event])
        let store = InboxStore(service: service)
        await store.load()
        XCTAssertEqual(store.unreadCount, 1)
        let confirmed = await store.markRead(event)
        XCTAssertTrue(confirmed)
        XCTAssertEqual(store.unreadCount, 0)
        // Server snapshot still unread (stale): local read wins.
        await store.load()
        XCTAssertEqual(store.unreadCount, 0)
    }

    func testBare403And410Mapping() async throws {
        struct Input: Codable { let value: Int }
        struct Output: Codable { let ok: Bool }
        let environment = try FoundationAPIEnvironment(
            baseURL: XCTUnwrap(URL(string: "http://127.0.0.1:55321")),
            publicKey: "synthetic")
        for (status, code) in [(403, "FORBIDDEN"),
                               (410, "RESOURCE_NOT_FOUND")] {
            let client = FoundationAPIClient(
                environment: environment) { request in
                (Data(),
                 try XCTUnwrap(HTTPURLResponse(
                    url: XCTUnwrap(request.url), statusCode: status,
                    httpVersion: nil, headerFields: nil)))
            }
            do {
                _ = try await client.rpc(
                    "foundation_context", body: Input(value: 1),
                    bearer: "synthetic", response: Output.self)
                XCTFail("bare \(status) must throw")
            } catch let error as FoundationAPIError {
                XCTAssertEqual(error, .server(code: code, status: status))
                XCTAssertTrue(
                    FormationFailure(error).isDefinitiveDenial)
            }
        }
    }
    // MARK: Independent review fixes (P1-1..P1-6, P2)

    /// UI-path level (P1-1): v1 intent unknown, v2 conditions
    /// shown, explicit tap on the displayed v2 reconciles v1
    /// and dispatches only v2 — against the real server
    /// contract where stale publish is INVALID_STATE.
    func testPlanDisplayedVersionTapAfterStaleUnknown()
        async throws {
        let service = FakePlanService()
        let defaults = defaults()
        let fixed = UUID()
        let store = PlanFlowStore(
            runner: runner(defaults), defaults: defaults,
            service: service, generation: { fixed })
        let v1 = FakePlanService.plan(versionId: FakePlanService.v1)
        await service.setPublishBehavior(.unknownOnce)
        do {
            _ = try await store.publishPlan(v1)
            XCTFail("unknown outcome must throw")
        } catch let failure as FormationFailure {
            XCTAssertEqual(failure, .unknownOutcome)
        }
        let v2 = FakePlanService.plan(versionId: FakePlanService.v2)
        await service.setPlans([v2])
        await store.refreshPlans(teamId: FakePlanService.teamId)
        // Explicit confirmation of the shown v2 conditions.
        let published = try await store.publishPlan(v2)
        XCTAssertEqual(published.versionId, FakePlanService.v2)
        XCTAssertNil(store.unknownPublishIntent(
            planId: FakePlanService.planId))
        let calls = await service.publishCalls
        XCTAssertEqual(calls, [FakePlanService.v1, FakePlanService.v2])
    }

    func testPlanInvalidStateSameVersionRetainsIntent()
        async throws {
        let service = FakePlanService()
        let defaults = defaults()
        let fixed = UUID()
        let store = PlanFlowStore(
            runner: runner(defaults), defaults: defaults,
            service: service, generation: { fixed })
        let v1 = FakePlanService.plan(versionId: FakePlanService.v1)
        let slot = PlanFlowStore.Slot.publishPlan(v1)
        await service.setPublishBehavior(.unknownOnce)
        do { _ = try await store.publishPlan(v1); XCTFail() }
        catch let failure as FormationFailure {
            XCTAssertEqual(failure, .unknownOutcome)
        }
        // INVALID_STATE with the version unmoved is some
        // other state rejection: no proof, intent retained.
        await service.setPublishBehavior(.invalidState)
        do { _ = try await store.publishPlan(v1); XCTFail() }
        catch let failure as FormationFailure {
            XCTAssertEqual(failure, .invalidState)
        }
        XCTAssertTrue(store.hasUnknownOutcome(slot))
        await service.setPublishBehavior(.versionGate)
        _ = try await store.publishPlan(v1)
        XCTAssertFalse(store.hasUnknownOutcome(slot))
    }

    /// P1-2: a failed refresh's stale projection never
    /// reconciles a Plan intent (superseded or legacy).
    func testPlanReconciliationRequiresFreshRefresh()
        async throws {
        let service = FakePlanService()
        let defaults = defaults()
        let fixed = UUID()
        let store = PlanFlowStore(
            runner: runner(defaults), defaults: defaults,
            service: service, generation: { fixed })
        let v1 = FakePlanService.plan(versionId: FakePlanService.v1)
        let slot = PlanFlowStore.Slot.publishPlan(v1)
        await service.setPublishBehavior(.unknownOnce)
        do { _ = try await store.publishPlan(v1); XCTFail() }
        catch let failure as FormationFailure {
            XCTAssertEqual(failure, .unknownOutcome)
        }
        await store.refreshPlans(teamId: FakePlanService.teamId)
        let v2 = FakePlanService.plan(versionId: FakePlanService.v2)
        await service.setPlans([v2])
        await service.setTeamPlansFailure(.unknownOutcome)
        do {
            _ = try await store.publishPlan(v2)
            XCTFail("stale projection must not reconcile")
        } catch FormationFlowError.payloadMismatch {
        }
        XCTAssertTrue(store.hasUnknownOutcome(slot))
        var calls = await service.publishCalls
        XCTAssertEqual(calls, [FakePlanService.v1])
        await service.setTeamPlansFailure(nil)
        _ = try await store.publishPlan(v2)
        XCTAssertFalse(store.hasUnknownOutcome(slot))
        calls = await service.publishCalls
        XCTAssertEqual(calls, [FakePlanService.v1, FakePlanService.v2])
    }

    func testPlanLegacyIntentSurvivesFailedRefresh()
        async throws {
        let service = FakePlanService()
        let defaults = defaults()
        struct LegacyPayload: Encodable { let planId: String }
        let journal = MutationJournal(
            defaults: defaults, account: accountId)
        _ = try journal.intent(
            "plan_publish:\(FakePlanService.planId.uuidString)",
            LegacyPayload(planId: FakePlanService.planId.uuidString))
        let fixed = UUID()
        let store = PlanFlowStore(
            runner: runner(defaults), defaults: defaults,
            service: service, generation: { fixed })
        let v2 = FakePlanService.plan(versionId: FakePlanService.v2)
        await service.setPlans([v2])
        await service.setTeamPlansFailure(.unknownOutcome)
        do {
            _ = try await store.publishPlan(v2)
            XCTFail("failed refresh must preserve legacy intent")
        } catch FormationFlowError.payloadMismatch {
        }
        XCTAssertNotNil(store.unknownPublishIntent(
            planId: FakePlanService.planId))
        await service.setTeamPlansFailure(nil)
        _ = try await store.publishPlan(v2)
        XCTAssertNil(store.unknownPublishIntent(
            planId: FakePlanService.planId))
    }

    /// Multiple pending intents reconcile deterministically.
    func testPlanMultiplePendingIntentsDeterministic()
        async throws {
        let service = FakePlanService()
        let defaults = defaults()
        struct SeedPayload: Encodable { let id: String }
        let journal = MutationJournal(
            defaults: defaults, account: accountId)
        let v1 = FakePlanService.plan(versionId: FakePlanService.v1)
        _ = try journal.intent(
            PlanFlowStore.Slot.publishPlan(v1),
            SeedPayload(id: FakePlanService.planId.uuidString))
        _ = try journal.intent(
            PlanFlowStore.Slot.approvePlan(v1),
            SeedPayload(id: FakePlanService.planId.uuidString))
        let fixed = UUID()
        let store = PlanFlowStore(
            runner: runner(defaults), defaults: defaults,
            service: service, generation: { fixed })
        let intents = store.unknownPublishIntents(
            planId: FakePlanService.planId)
        XCTAssertEqual(intents.map(\.slot),
                       intents.map(\.slot).sorted())
        XCTAssertEqual(intents.count, 2)
        let v2 = FakePlanService.plan(versionId: FakePlanService.v2)
        await service.setPlans([v2])
        _ = try await store.publishPlan(v2)
        XCTAssertNil(store.unknownPublishIntent(
            planId: FakePlanService.planId))
    }

    func testPlanSessionPromotionOnMutationAndResolve()
        async throws {
        let service = FakePlanService()
        let defaults = defaults()
        let fixed = UUID()
        let store = PlanFlowStore(
            runner: runner(defaults), defaults: defaults,
            service: service, generation: { fixed })
        var promoted: [FormationFailure] = []
        store.onSessionFailure = { promoted.append($0) }
        await service.setPublishBehavior(.unauthenticated)
        do {
            _ = try await store.publishPlan(
                FakePlanService.plan(versionId: FakePlanService.v1))
            XCTFail()
        } catch let failure as FormationFailure {
            XCTAssertEqual(failure, .unauthenticated)
        }
        XCTAssertEqual(promoted, [.unauthenticated])
        await service.setPlanFailure(.accountRestricted)
        do {
            _ = try await store.resolvePlan(id: FakePlanService.planId)
            XCTFail()
        } catch let failure as FormationFailure {
            XCTAssertEqual(failure, .accountRestricted)
        }
        XCTAssertEqual(promoted, [.unauthenticated, .accountRestricted])
    }

    /// P1-2/P2 reunion: failed refresh preserves the intent;
    /// a different recorded decision is never false success.
    func testReunionReconciliationRequiresFreshRefresh()
        async throws {
        let service = FakeGroupService()
        let defaults = defaults()
        let fixed = UUID()
        let store = GroupFlowStore(
            runner: runner(defaults), defaults: defaults,
            service: service, generation: { fixed })
        let slot = GroupFlowStore.Slot.decide(
            FakeGroupService.proposal.id)
        await service.setDecideBehavior(.unknownThenSucceed)
        do {
            _ = try await store.decideConsent(
                proposal: FakeGroupService.proposal,
                decision: .consent, consentWaiver: true)
            XCTFail()
        } catch let failure as FormationFailure {
            XCTAssertEqual(failure, .unknownOutcome)
        }
        var moved = FakeGroupService.proposal
        moved.termsDigest = "new-digest"
        await service.setProposal(moved)
        await service.setProposalFailure(.unknownOutcome)
        do {
            _ = try await store.decideConsent(
                proposal: moved, decision: .consent,
                consentWaiver: true)
            XCTFail("stale projection must not reconcile")
        } catch FormationFlowError.payloadMismatch {
        }
        XCTAssertTrue(store.hasUnknownOutcome(slot))
        await service.setProposalFailure(nil)
        let decided = try await store.decideConsent(
            proposal: moved, decision: .consent, consentWaiver: true)
        XCTAssertEqual(decided.myDecision, .consent)
        XCTAssertFalse(store.hasUnknownOutcome(slot))
    }

    func testReunionDifferentDecisionNotFalseSuccess()
        async throws {
        let service = FakeGroupService()
        let defaults = defaults()
        let fixed = UUID()
        let store = GroupFlowStore(
            runner: runner(defaults), defaults: defaults,
            service: service, generation: { fixed })
        let slot = GroupFlowStore.Slot.decide(
            FakeGroupService.proposal.id)
        await service.setDecideBehavior(.unknownThenSucceed)
        do {
            _ = try await store.decideConsent(
                proposal: FakeGroupService.proposal,
                decision: .consent, consentWaiver: true)
            XCTFail()
        } catch let failure as FormationFailure {
            XCTAssertEqual(failure, .unknownOutcome)
        }
        var recorded = FakeGroupService.proposal
        recorded.termsDigest = "new-digest"
        recorded.myDecision = .decline
        recorded.myConsentWaiver = false
        await service.setProposal(recorded)
        do {
            _ = try await store.decideConsent(
                proposal: recorded, decision: .consent,
                consentWaiver: true)
            XCTFail("different decision must not report success")
        } catch let failure as FormationFailure {
            XCTAssertEqual(failure, .invalidState)
        }
        XCTAssertFalse(store.hasUnknownOutcome(slot))
    }

    /// P1-3: denial elsewhere invalidates in-flight chat.
    func testMeetingDenialInvalidatesInFlightChat() async {
        let service = FakeMeetingService()
        let defaults = defaults()
        let store = meetingStore(defaults, service)
        await store.refreshMeetingDetail(applicationId: applicationId)
        await store.refreshChat(applicationId: applicationId)
        XCTAssertNotNil(store.detail(applicationId: applicationId).value)
        XCTAssertNotNil(store.chat(applicationId: applicationId).value)
        await service.armChatGate()
        let inFlight = Task {
            await store.refreshChat(applicationId: applicationId)
        }
        while await service.chatGateEntered == false {
            try? await Task.sleep(nanoseconds: 1_000_000)
        }
        await service.setPaymentFailure(.forbidden)
        await store.refreshPayment(applicationId: applicationId)
        XCTAssertNil(store.chat(applicationId: applicationId).value)
        XCTAssertNil(store.detail(applicationId: applicationId).value)
        await service.releaseChat()
        await inFlight.value
        // Late chat success must not resurrect the relation.
        XCTAssertNil(store.chat(applicationId: applicationId).value)
        XCTAssertNil(store.detail(applicationId: applicationId).value)
    }

    func testGroupDenialEvictsProposalsAndInFlight() async {
        let service = FakeGroupService()
        let defaults = defaults()
        let fixed = UUID()
        let store = GroupFlowStore(
            runner: runner(defaults), defaults: defaults,
            service: service, generation: { fixed })
        let groupId = FakeGroupService.group.id
        let proposalId = FakeGroupService.proposal.id
        await store.refreshGroups()
        await store.refreshProposals(groupId: groupId)
        await store.refreshProposal(id: proposalId)
        XCTAssertNotNil(store.proposal(id: proposalId).value)
        await service.armProposalGate()
        let inFlight = Task {
            await store.refreshProposal(id: proposalId)
        }
        while await service.proposalGateEntered == false {
            try? await Task.sleep(nanoseconds: 1_000_000)
        }
        await service.setGroupFailure(.unavailable)
        await store.refreshGroup(id: groupId)
        XCTAssertNil(store.group(id: groupId).value)
        XCTAssertNil(store.proposalList(groupId: groupId).value)
        XCTAssertNil(store.proposal(id: proposalId).value)
        await service.releaseProposal()
        await inFlight.value
        XCTAssertNil(store.proposal(id: proposalId).value)
    }

    func testRelationshipChatDenialEvictsRowAndInFlight()
        async {
        let service = FakeRelationshipService()
        let defaults = defaults()
        let fixed = UUID()
        let store = RelationshipFlowStore(
            runner: runner(defaults), defaults: defaults,
            service: service, generation: { fixed })
        let friendshipId = FakeRelationshipService.friendshipId
        await store.refreshFriendships()
        await store.refreshFriendship(id: friendshipId)
        await store.refreshDirectChat(id: friendshipId)
        XCTAssertEqual(store.friendshipList.value?.count, 1)
        XCTAssertNotNil(store.directChat(id: friendshipId).value)
        await service.armChatGate()
        let inFlight = Task {
            await store.refreshDirectChat(id: friendshipId)
        }
        while await service.chatGateEntered == false {
            try? await Task.sleep(nanoseconds: 1_000_000)
        }
        await service.setFriendshipFailure(.unavailable)
        await store.refreshFriendship(id: friendshipId)
        XCTAssertEqual(store.friendshipList.value?.count, 0)
        XCTAssertNil(store.friendshipDetail(id: friendshipId).value)
        XCTAssertNil(store.directChat(id: friendshipId).value)
        await service.releaseChat()
        await inFlight.value
        XCTAssertNil(store.directChat(id: friendshipId).value)

        // Direct-chat denial alone also evicts row/detail.
        await service.setFriendshipFailure(nil)
        await service.setFriendships([FakeRelationshipService.friendship])
        await store.refreshFriendships()
        await store.refreshFriendship(id: friendshipId)
        await store.refreshDirectChat(id: friendshipId)
        XCTAssertEqual(store.friendshipList.value?.count, 1)
        await service.setDirectChatFailure(.unavailable)
        await store.refreshDirectChat(id: friendshipId)
        XCTAssertEqual(store.friendshipList.value?.count, 0)
        XCTAssertNil(store.friendshipDetail(id: friendshipId).value)
        XCTAssertNil(store.directChat(id: friendshipId).value)
    }

    /// P1-4: projection reconciliation must not delete the
    /// journal under an in-flight answer dispatch, and a
    /// counterpart answer to my question proves nothing.
    func testAnswerReconciliationRaceAndMineCheck()
        async throws {
        let meeting = FakeMeetingService()
        let defaults = defaults()
        let store = meetingStore(defaults, meeting)
        let questionId = UUID()
        let answerSlot = MeetingFlowStore.Slot
            .answerQuestion(questionId)
        await meeting.setQuestions([answeredQuestion(questionId)])
        await meeting.setAnswerBehavior(.unknownOnce)
        await meeting.armAnswerGate()
        let dispatch = Task {
            try await store.answerQuestion(
                applicationId: applicationId, questionId: questionId,
                body: "답변")
        }
        while await meeting.answerGateEntered == false {
            try? await Task.sleep(nanoseconds: 1_000_000)
        }
        XCTAssertTrue(store.isBusy(answerSlot))
        await store.refreshQuestions(applicationId: applicationId)
        // Journal survives the in-flight dispatch.
        XCTAssertTrue(MutationJournal(
            defaults: defaults, account: accountId)
            .pendingSlots().contains(answerSlot))
        await meeting.releaseAnswer()
        do {
            _ = try await dispatch.value
            XCTFail("unknown outcome must throw")
        } catch let failure as FormationFailure {
            XCTAssertEqual(failure, .unknownOutcome)
        }
        XCTAssertTrue(store.hasUnknownOutcome(answerSlot))
        // Now idle: the projected answer reconciles.
        await store.refreshQuestions(applicationId: applicationId)
        XCTAssertFalse(store.hasUnknownOutcome(answerSlot))

        // isMine answer is not my-answer proof for a reserve.
        let media = FakeAnswerMediaService()
        let secondId = UUID()
        let reserveSlot = MeetingFlowStore.Slot
            .answerMediaReserve(secondId)
        _ = try await store.reserveAnswerMedia(
            applicationId: applicationId, questionId: secondId,
            service: media)
        await meeting.setQuestions(
            [answeredQuestion(secondId, isMine: true)])
        await store.refreshQuestions(applicationId: applicationId)
        XCTAssertTrue(store.hasUnknownOutcome(reserveSlot))
        await meeting.setQuestions([answeredQuestion(secondId)])
        await store.refreshQuestions(applicationId: applicationId)
        XCTAssertFalse(store.hasUnknownOutcome(reserveSlot))
    }

    /// P1-6: foreground refresh preserves page-2 cards.
    func testDiscoveryRefreshPreservesPage2() async {
        let service = FakePlanService()
        let defaults = defaults()
        let fixed = UUID()
        let store = PlanFlowStore(
            runner: runner(defaults), defaults: defaults,
            service: service, generation: { fixed })
        await service.setDiscoveryPaging(true)
        await store.loadDiscovery(
            basisPlanId: FakePlanService.planId, filter: .none)
        XCTAssertEqual(store.discovery.cards.count, 1)
        await store.loadMoreDiscovery()
        XCTAssertEqual(store.discovery.cards.count, 2)
        await store.refreshDiscovery()
        XCTAssertEqual(store.discovery.cards.count, 2)
        XCTAssertTrue(store.discovery.cards.contains {
            $0.planId == FakePlanService.card2.planId
        })
        // Definitive denial clears cards and eligibility.
        await service.setDiscoveryFailure(.forbidden)
        await store.refreshDiscovery()
        XCTAssertEqual(store.discovery.cards.count, 0)
        XCTAssertNil(store.discovery.eligibility)
        XCTAssertEqual(store.discovery.failure, .forbidden)
    }

    func testInboxMarkReadRetry() async {
        let event = InboxEvent(
            eventId: UUID(), eventType: "group.retained",
            destinationKind: .group, destinationId: UUID(),
            createdAt: Date(), readAt: nil)
        let service = FakeInboxService(events: [event])
        await service.setMarkReadFailures(1)
        let store = InboxStore(service: service)
        await store.load()
        let confirmed = await store.markRead(event)
        XCTAssertFalse(confirmed)
        XCTAssertTrue(store.markReadFailed)
        XCTAssertEqual(store.unreadCount, 1)
        // Reload alone does not clear the failure.
        await store.load()
        XCTAssertTrue(store.markReadFailed)
        await store.retryMarkRead()
        XCTAssertFalse(store.markReadFailed)
        XCTAssertEqual(store.unreadCount, 0)
        let calls = await service.markReadCalls
        XCTAssertEqual(calls, 2)
    }

    func testInterestOpponentFallback() {
        let participants = [
            MeetingParticipant(ref: "me", nickname: "나",
                               attendedAt: nil),
            MeetingParticipant(ref: "opponent_a", nickname: "지민",
                               attendedAt: nil),
            MeetingParticipant(ref: "opponent_b", nickname: nil,
                               attendedAt: nil),
        ]
        let resolved = RelationshipOpponent.resolve(
            live: [], participants: participants,
            interests: [], afterRequests: [])
        XCTAssertEqual(resolved.map(\.slot), ["a", "b"])
        XCTAssertEqual(resolved.first?.nickname, "지민")
        let fromInterest = RelationshipOpponent.resolve(
            live: [], participants: [],
            interests: [MeetingInterest(
                id: UUID(), direction: .received,
                counterpartRef: "opponent_b",
                counterpartSlot: "b", counterpartNickname: "민서",
                status: .sent, mutual: false, createdAt: Date())],
            afterRequests: [])
        XCTAssertEqual(fromInterest.map(\.slot), ["b"])
        let live = [RelationshipOpponent(slot: "a", nickname: "지민")]
        XCTAssertEqual(RelationshipOpponent.resolve(
            live: live, participants: participants,
            interests: [], afterRequests: []), live)
    }

}

// MARK: - Fakes

private actor FakeRelationshipService: RelationshipService {
    static let friendshipId = UUID(
        uuidString: "33333333-3333-4333-8333-333333333333")!
    static let friendship = FriendshipSummary(
        id: friendshipId, counterpartNickname: "지민",
        counterpartSlot: "a", status: .active,
        sourceApplicationId: nil, createdAt: Date(), endedAt: nil,
        contactExchange: ContactExchangeState(
            myConsent: false, mutualConsent: false),
        lastMessage: nil)
    private var interestsFailure: FormationFailure?
    private var friendshipFailure: FormationFailure?
    private var directChatFailure: FormationFailure?
    private var friendshipList: [FriendshipSummary] = [friendship]
    private var chatGateArmed = false
    private(set) var chatGateEntered = false

    func setInterestsFailure(_ failure: FormationFailure?) {
        interestsFailure = failure
    }
    func setFriendshipFailure(_ failure: FormationFailure?) {
        friendshipFailure = failure
    }
    func setFriendships(_ value: [FriendshipSummary]) {
        friendshipList = value
    }
    func setDirectChatFailure(_ failure: FormationFailure?) {
        directChatFailure = failure
    }
    func armChatGate() { chatGateArmed = true }
    func releaseChat() {
        chatGateArmed = false
    }

    func interests(applicationId: UUID) async throws
        -> [MeetingInterest] {
        if let interestsFailure { throw interestsFailure }
        return [MeetingInterest(
            id: UUID(), direction: .received,
            counterpartRef: "opponent_a", counterpartSlot: "a",
            counterpartNickname: "지민", status: .sent,
            mutual: false, createdAt: Date())]
    }
    func afterRequests(applicationId: UUID) async throws
        -> [AfterRequest] { [] }
    func friendships() async throws -> [FriendshipSummary] {
        friendshipList
    }
    func friendship(id: UUID) async throws -> FriendshipSummary {
        if let friendshipFailure { throw friendshipFailure }
        return Self.friendship
    }
    func directChat(friendshipId: UUID) async throws
        -> FriendshipChat {
        if chatGateArmed {
            chatGateEntered = true
            while chatGateArmed {
                try? await Task.sleep(nanoseconds: 1_000_000)
            }
        }
        if let directChatFailure { throw directChatFailure }
        return FriendshipChat(
            messages: [DirectChatMessage(
                id: UUID(), isMine: false, body: "안녕",
                status: "sent", createdAt: Date())],
            status: .active,
            contactExchange: ContactExchangeState(
                myConsent: false, mutualConsent: false))
    }
    private func fail<T>() throws -> T {
        throw FormationFailure.generic
    }
    func sendInterest(applicationId: UUID, recipientSlot: String,
                      idempotencyKey: UUID) async throws
        -> InterestResult { try fail() }
    func withdrawInterest(applicationId: UUID, recipientSlot: String,
                          idempotencyKey: UUID) async throws
        -> InterestResult { try fail() }
    func requestAfter(applicationId: UUID, recipientSlot: String,
                      idempotencyKey: UUID) async throws
        -> AfterRequestResult { try fail() }
    func decideAfter(applicationId: UUID, afterRequestId: UUID,
                     decision: AfterDecision,
                     idempotencyKey: UUID) async throws
        -> AfterDecideResult { try fail() }
    func sendDirectChat(friendshipId: UUID, body: String,
                        idempotencyKey: UUID) async throws
        -> DirectChatMessage { try fail() }
    func consentContactExchange(friendshipId: UUID,
                                idempotencyKey: UUID) async throws
        -> ContactExchangeState { try fail() }
    func endFriendship(friendshipId: UUID,
                       idempotencyKey: UUID) async throws
        -> FriendshipStatus { try fail() }
    func blockFriendship(friendshipId: UUID,
                         idempotencyKey: UUID) async throws
        -> RelationshipBlockResult { try fail() }
    func blockMeetingCounterpart(applicationId: UUID,
                                 targetSlot: String,
                                 idempotencyKey: UUID) async throws
        -> RelationshipBlockResult { try fail() }
    func reportMeetingCounterpart(applicationId: UUID,
                                  targetSlot: String,
                                  reason: FormationReportReason,
                                  statement: String?,
                                  idempotencyKey: UUID) async throws
        -> FormationReport { try fail() }
}

private actor FakeGroupService: GroupService {
    static let group = MeetingGroup(
        id: UUID(uuidString: "44444444-4444-4444-8444-444444444444")!,
        status: .retained,
        originMeetingId: UUID(
            uuidString: "12121212-1212-4121-8121-121212121212")!,
        retentionMeetingId: nil, retentionDeadline: nil,
        myVote: .retain, members: [], revision: 1)
    static let proposal = ReunionProposal(
        id: UUID(uuidString: "55555555-5555-4555-8555-555555555555")!,
        groupId: group.id, status: .proposed,
        proposedByMe: false, proposerRef: .opponentA,
        startsAt: Date().addingTimeInterval(3 * 24 * 3600),
        endsAt: Date().addingTimeInterval(3 * 24 * 3600 + 3 * 3600),
        regionCode: "마포구", anywhere: false,
        activityCodes: ["meal"], waiverRequested: true,
        consentDeadline: Date().addingTimeInterval(24 * 3600),
        termsDigest: "old-digest", myDecision: nil,
        myConsentWaiver: false, consentedCount: 1,
        waiverConsentedCount: 1, meetingId: nil,
        myObligation: nil, revision: 1, createdAt: Date())

    enum DecideBehavior {
        case succeed, unknownThenSucceed, unknownThenTermsChanged
    }
    private var groupList: [MeetingGroup] = [group]
    private var groupsFailure: FormationFailure?
    private var groupFailure: FormationFailure?
    private var proposalFailure: FormationFailure?
    private var proposalGateArmed = false
    private(set) var proposalGateEntered = false
    private var currentProposal = proposal
    private var decideBehavior: DecideBehavior = .succeed
    private var decideCalls = 0

    func setGroups(_ value: [MeetingGroup]) { groupList = value }
    func setGroupsFailure(_ failure: FormationFailure?) {
        groupsFailure = failure
    }
    func setProposal(_ value: ReunionProposal) {
        currentProposal = value
    }
    func setDecideBehavior(_ behavior: DecideBehavior) {
        decideBehavior = behavior
        decideCalls = 0
    }
    func setGroupFailure(_ failure: FormationFailure?) {
        groupFailure = failure
    }
    func setProposalFailure(_ failure: FormationFailure?) {
        proposalFailure = failure
    }
    func armProposalGate() { proposalGateArmed = true }
    func releaseProposal() {
        proposalGateArmed = false
    }

    func groups() async throws -> [MeetingGroup] {
        if let groupsFailure { throw groupsFailure }
        return groupList
    }
    func group(id: UUID) async throws -> MeetingGroup {
        if let groupFailure { throw groupFailure }
        return Self.group
    }
    func groupForApplication(applicationId: UUID) async throws
        -> MeetingGroup { Self.group }
    func proposals(groupId: UUID) async throws -> [ReunionProposal] {
        [currentProposal]
    }
    func proposal(id: UUID) async throws -> ReunionProposal {
        if proposalGateArmed {
            proposalGateEntered = true
            while proposalGateArmed {
                try? await Task.sleep(nanoseconds: 1_000_000)
            }
        }
        if let proposalFailure { throw proposalFailure }
        return currentProposal
    }
    func decideConsent(proposalId: UUID,
                       decision: ReunionConsentDecision,
                       consentWaiver: Bool, termsDigest: String,
                       idempotencyKey: UUID) async throws
        -> ReunionProposal {
        decideCalls += 1
        switch decideBehavior {
        case .unknownThenSucceed where decideCalls == 1:
            throw FormationFailure.unknownOutcome
        case .unknownThenTermsChanged where decideCalls == 1:
            throw FormationFailure.unknownOutcome
        case .unknownThenTermsChanged where decideCalls == 2:
            throw FormationFailure.versionConflict
        default:
            break
        }
        guard termsDigest == currentProposal.termsDigest else {
            throw FormationFailure.versionConflict
        }
        var decided = currentProposal
        decided.myDecision = decision
        decided.myConsentWaiver = consentWaiver
        currentProposal = decided
        return decided
    }
    private func fail<T>() throws -> T {
        throw FormationFailure.generic
    }
    func voteRetention(groupId: UUID, meetingId: UUID,
                       decision: RetentionDecision,
                       idempotencyKey: UUID) async throws
        -> MeetingGroup { try fail() }
    func leaveGroup(groupId: UUID, idempotencyKey: UUID) async throws
        -> MeetingGroup { try fail() }
    func proposeReunion(groupId: UUID, input: ReunionInput,
                        idempotencyKey: UUID) async throws
        -> ReunionProposal { try fail() }
    func withdrawProposal(proposalId: UUID,
                          idempotencyKey: UUID) async throws
        -> ReunionProposal { try fail() }
    func reunionPaymentStatus(proposalId: UUID) async throws
        -> ReunionPaymentStatus { try fail() }
    func createReunionPaymentIntent(proposalId: UUID,
                                    idempotencyKey: UUID)
        async throws -> ReunionPaymentIntentResult {
        try fail()
    }
    func cancelReunionPayment(proposalId: UUID,
                              idempotencyKey: UUID)
        async throws -> ReunionPaymentCancelResult {
        try fail()
    }
}

private actor FakeMeetingService: MeetingService {
    private var chatFailure: FormationFailure?
    private var paymentFailure: FormationFailure?
    private var chatGateArmed = false
    private(set) var chatGateEntered = false
    private var answerGateArmed = false
    private(set) var answerGateEntered = false
    private var answerUnknownOnce = false
    private var questionList: [MeetingQuestion] = []
    private var counterparts: [CounterpartAttendance] = []
    private(set) var answerCalls:
        [(kind: AnswerKind, body: String?, mediaRef: String?)] = []
    private(set) var confirmCalls:
        [(attended: Bool, key: UUID)] = []

    func setChatFailure(_ failure: FormationFailure?) {
        chatFailure = failure
    }
    func setPaymentFailure(_ failure: FormationFailure?) {
        paymentFailure = failure
    }
    func armChatGate() { chatGateArmed = true }
    func releaseChat() {
        chatGateArmed = false
    }
    func armAnswerGate() { answerGateArmed = true }
    func releaseAnswer() {
        answerGateArmed = false
    }
    enum AnswerBehavior { case succeed, unknownOnce }
    func setAnswerBehavior(_ behavior: AnswerBehavior) {
        answerUnknownOnce = behavior == .unknownOnce
    }
    func setQuestions(_ value: [MeetingQuestion]) {
        questionList = value
    }
    func setCounterparts(_ value: [CounterpartAttendance]) {
        counterparts = value
    }
    enum ConfirmBehavior {
        case succeed, unknownOnce, rejectForbidden
    }
    private var confirmBehavior: ConfirmBehavior = .succeed
    func setConfirmBehavior(_ behavior: ConfirmBehavior) {
        confirmBehavior = behavior
    }

    func paymentStatus(applicationId: UUID) async throws
        -> PaymentStatus {
        if let paymentFailure { throw paymentFailure }
        return PaymentStatus(
            applicationId: applicationId, applicationStatus: .completed,
            reservationState: nil, amountKRW: 10_000, currency: "KRW",
            myObligation: nil, paidCount: 4, totalCount: 4,
            paymentDeadline: nil, confirmedAt: nil, graceUntil: nil,
            fullRefundUntil: nil, meetingStartsAt: nil,
            meetingEndsAt: nil)
    }
    func questions(applicationId: UUID) async throws -> QuestionList {
        QuestionList(questions: questionList, quotaUsed: 0,
                     quotaLimit: 3, canSend: false)
    }
    func chat(applicationId: UUID, cursor: String?) async throws
        -> ChatList {
        if chatGateArmed {
            chatGateEntered = true
            while chatGateArmed {
                try? await Task.sleep(nanoseconds: 1_000_000)
            }
        }
        if let chatFailure { throw chatFailure }
        return ChatList(messages: [], opensAt: nil, closesAt: nil,
                        readUntil: nil, canSend: false, canRead: true)
    }
    func attendance(applicationId: UUID) async throws
        -> AttendanceStatus {
        AttendanceStatus(myState: .attended, myCheckedInAt: Date(),
                         checkInOpensAt: nil, checkInClosesAt: nil,
                         canCheckIn: false, counterparts: counterparts)
    }
    func answerQuestion(applicationId: UUID, questionId: UUID,
                        kind: AnswerKind, body: String?,
                        mediaRef: String?,
                        idempotencyKey: UUID) async throws
        -> MeetingQuestion {
        answerCalls.append((kind, body, mediaRef))
        if answerGateArmed {
            answerGateEntered = true
            while answerGateArmed {
                try? await Task.sleep(nanoseconds: 1_000_000)
            }
        }
        if answerUnknownOnce {
            answerUnknownOnce = false
            throw FormationFailure.unknownOutcome
        }
        return MeetingQuestion(
            id: questionId, isMine: false,
            counterpartNickname: "지민", counterpartSlot: "a",
            body: "질문", state: .answered,
            answer: MeetingAnswer(
                answerId: UUID(), kind: kind, body: body,
                mediaRef: mediaRef, createdAt: Date()),
            createdAt: Date())
    }
    private func fail<T>() throws -> T {
        throw FormationFailure.generic
    }
    func meetingDetail(applicationId: UUID) async throws
        -> MeetingDetail {
        MeetingDetail(
            applicationId: applicationId, status: .completed,
            startsAt: Date(), endsAt: Date().addingTimeInterval(3600),
            chatOpensAt: Date(), chatClosesAt: Date(),
            chatState: .closed, venue: nil, pendingVenue: nil,
            participants: [
                MeetingParticipant(ref: "opponent_a",
                                   nickname: "지민", attendedAt: nil),
                MeetingParticipant(ref: "opponent_b",
                                   nickname: "민서", attendedAt: nil),
            ], revision: 1)
    }
    func setVenue(applicationId: UUID, label: String,
                  latitude: Double, longitude: Double,
                  idempotencyKey: UUID) async throws
        -> MeetingDetail { try fail() }
    func decideVenue(applicationId: UUID, venueId: UUID,
                     decision: VenueDecision,
                     idempotencyKey: UUID) async throws
        -> MeetingDetail { try fail() }
    func createPaymentIntent(applicationId: UUID,
                             idempotencyKey: UUID) async throws
        -> PaymentIntentResult { try fail() }
    func cancelMeeting(applicationId: UUID,
                       idempotencyKey: UUID) async throws
        -> PaymentCancelResult { try fail() }
    func sendQuestion(applicationId: UUID, recipientSlot: String,
                      body: String,
                      idempotencyKey: UUID) async throws
        -> MeetingQuestion { try fail() }
    func deleteQuestion(applicationId: UUID, questionId: UUID,
                        idempotencyKey: UUID) async throws
        -> MeetingQuestion { try fail() }
    func deleteAnswer(applicationId: UUID, answerId: UUID,
                      idempotencyKey: UUID) async throws
        -> UUID { try fail() }
    func sendChat(applicationId: UUID, body: String,
                  idempotencyKey: UUID) async throws
        -> ChatMessage { try fail() }
    func deleteChat(applicationId: UUID, messageId: UUID,
                    idempotencyKey: UUID) async throws
        -> UUID { try fail() }
    func checkIn(applicationId: UUID,
                 coordinate: CheckInCoordinate,
                 idempotencyKey: UUID) async throws
        -> CheckInResult { try fail() }
    func confirmCounterpart(applicationId: UUID, slot: String,
                            attended: Bool,
                            idempotencyKey: UUID) async throws
        -> AttendanceStatus {
        confirmCalls.append((attended, idempotencyKey))
        switch confirmBehavior {
        case .unknownOnce:
            confirmBehavior = .succeed
            throw FormationFailure.unknownOutcome
        case .rejectForbidden:
            throw FormationFailure.forbidden
        case .succeed:
            break
        }
        counterparts = [CounterpartAttendance(
            slot: slot, nickname: "지민", state: .pending,
            myConfirmation: attended)]
        return try await attendance(applicationId: applicationId)
    }
    func fileDispute(applicationId: UUID, statement: String?,
                     idempotencyKey: UUID) async throws
        -> AttendanceStatus { try fail() }
    func report(applicationId: UUID, targetSlot: String,
                reason: FormationReportReason,
                context: MeetingReportContext, contextRefId: UUID?,
                statement: String?,
                idempotencyKey: UUID) async throws
        -> MeetingReportResult { try fail() }
}

private actor FakeAnswerMediaService: AnswerMediaService {
    private(set) var reserveKeys: [UUID] = []
    private let mediaId = UUID()
    func reserve(applicationId: UUID, questionId: UUID,
                 idempotencyKey: UUID) async throws
        -> AnswerMediaReservation {
        reserveKeys.append(idempotencyKey)
        return AnswerMediaReservation(
            mediaId: mediaId, mediaRef: mediaId.uuidString,
            questionId: questionId, state: "reserved")
    }
    func upload(_ key: AnswerMediaKey, pngData: Data) async throws {}
    func fetch(_ key: AnswerMediaKey) async throws -> Data { Data() }
}

private actor FakePlanService: PlanService {
    static let planId = UUID(
        uuidString: "66666666-6666-4666-8666-666666666666")!
    static let teamId = UUID(
        uuidString: "77777777-7777-4777-8777-777777777777")!
    static let v1 = UUID(
        uuidString: "88888888-8888-4888-8888-888888888888")!
    static let v2 = UUID(
        uuidString: "99999999-9999-4999-8999-999999999999")!
    static let photoId = UUID(
        uuidString: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa")!
    static func plan(versionId: UUID) -> PlanSummary {
        PlanSummary(
            id: planId, teamId: teamId, status: .draft,
            activityCodes: ["meal"], activityTitles: ["식사"],
            startsAt: Date().addingTimeInterval(86_400),
            endsAt: Date().addingTimeInterval(86_400 + 3 * 3600),
            regionLabel: "마포구", genderConditionLabel: "제한 없음",
            genderCompositions: [], version: 1,
            publishRequested: false, publishApproval: .notRequired,
            myPublishApproval: .pending, updatedAt: Date(),
            versionId: versionId)
    }
    static let card = DiscoveryCard(
        planId: UUID(
            uuidString: "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb")!,
        teamName: "상대 팀", teamIntro: nil,
        members: [DiscoveryMember(
            id: UUID(), nickname: "지민", age: nil,
            genderLabel: nil, intro: nil, interestLabels: [],
            photos: [DiscoveryPhoto(
                id: photoId, kind: .real, photoRef: photoId)])],
        activityCodes: ["meal"], activityTitles: ["식사"],
        startsAt: Date().addingTimeInterval(86_400),
        endsAt: Date().addingTimeInterval(86_400 + 3 * 3600),
        regionLabel: "마포구",
        termsPreview: TermsSnapshot(
            startsAt: Date().addingTimeInterval(86_400),
            endsAt: Date().addingTimeInterval(86_400 + 3 * 3600),
            regionLabel: "마포구", activityTitles: ["식사"],
            depositAmountKRW: 10_000, digest: "digest"))

    static let card2 = DiscoveryCard(
        planId: UUID(
            uuidString: "cccccccc-cccc-4ccc-8ccc-cccccccccccc")!,
        teamName: "둘째 팀", teamIntro: nil,
        members: card.members,
        activityCodes: ["meal"], activityTitles: ["식사"],
        startsAt: Date().addingTimeInterval(86_400),
        endsAt: Date().addingTimeInterval(86_400 + 3 * 3600),
        regionLabel: "마포구", termsPreview: card.termsPreview)

    enum PublishBehavior {
        case succeed, unknownOnce, versionGate, invalidState
        case unauthenticated
    }
    private var plans: [PlanSummary] = [plan(versionId: v1)]
    private var publishBehavior: PublishBehavior = .succeed
    private var applicationFailure: FormationFailure?
    private var discoveryFailure: FormationFailure?
    private var teamPlansFailure: FormationFailure?
    private var planFailure: FormationFailure?
    private var discoveryPaging = false
    private(set) var photoCalls = 0
    private(set) var publishCalls: [UUID] = []
    private(set) var approveCalls: [UUID] = []

    func setPlans(_ value: [PlanSummary]) { plans = value }
    func setPublishBehavior(_ behavior: PublishBehavior) {
        publishBehavior = behavior
    }
    func setApplicationFailure(_ failure: FormationFailure?) {
        applicationFailure = failure
    }
    func setDiscoveryFailure(_ failure: FormationFailure?) {
        discoveryFailure = failure
    }
    func setTeamPlansFailure(_ failure: FormationFailure?) {
        teamPlansFailure = failure
    }
    func setPlanFailure(_ failure: FormationFailure?) {
        planFailure = failure
    }
    func setDiscoveryPaging(_ value: Bool) {
        discoveryPaging = value
    }

    func teamPlans(teamId: UUID) async throws -> TeamPlanList {
        if let teamPlansFailure { throw teamPlansFailure }
        return TeamPlanList(plans: plans, publishedCount: 0,
                     publishedLimit: 3, genderOptions: [],
                     activitySuggestions: [])
    }
    func plan(id: UUID) async throws -> PlanSummary {
        if let planFailure { throw planFailure }
        return plans.first { $0.id == id }
            ?? Self.plan(versionId: Self.v1)
    }
    func publishPlan(planId: UUID, versionId: UUID,
                     idempotencyKey: UUID) async throws -> PlanSummary {
        publishCalls.append(versionId)
        switch publishBehavior {
        case .unknownOnce:
            publishBehavior = .versionGate
            throw FormationFailure.unknownOutcome
        case .versionGate:
            // Server contract (.018 plan_publish): receipt
            // lookup first, stale version is INVALID_STATE,
            // never VERSION_CONFLICT.
            guard plans.first(where: { $0.id == planId })?
                .versionId == versionId else {
                throw FormationFailure.invalidState
            }
        case .invalidState:
            throw FormationFailure.invalidState
        case .unauthenticated:
            throw FormationFailure.unauthenticated
        case .succeed:
            break
        }
        var published = plans.first { $0.id == planId }
            ?? Self.plan(versionId: versionId)
        published.status = .published
        published.versionId = versionId
        plans = [published]
        return published
    }
    func discovery(basisPlanId: UUID, filter: DiscoveryFilter,
                   cursor: String?) async throws -> DiscoveryPage {
        if let discoveryFailure { throw discoveryFailure }
        if discoveryPaging {
            return cursor == nil
                ? DiscoveryPage(cards: [Self.card],
                                nextCursor: "page2")
                : DiscoveryPage(cards: [Self.card2],
                                nextCursor: nil)
        }
        return DiscoveryPage(cards: [Self.card], nextCursor: nil)
    }
    func application(id: UUID) async throws -> ApplicationDetail {
        if let applicationFailure { throw applicationFailure }
        return ApplicationDetail(
            summary: ApplicationSummary(
                id: id, direction: .sent, status: .completed,
                opponentTeamName: "상대 팀",
                snapshot: Self.card.termsPreview,
                myConsentState: .consented, consentDeadline: nil,
                paymentDeadline: nil, updatedAt: Date()),
            myTeamConsents: [], opponentProgress: .complete,
            reservation: nil, opponentMembers: [],
            myPlanId: Self.planId, opponentPlanId: Self.card.planId)
    }
    func photoData(photoId: UUID, basisPlanId: UUID?,
                   opponentPlanId: UUID?,
                   applicationId: UUID?) async throws -> Data {
        photoCalls += 1
        return Data([1, 2, 3])
    }
    private func fail<T>() throws -> T {
        throw FormationFailure.generic
    }
    func createPlan(teamId: UUID, input: PlanInput,
                    idempotencyKey: UUID) async throws
        -> PlanSummary { try fail() }
    func updatePlan(planId: UUID, input: PlanInput,
                    expectedVersion: Int,
                    idempotencyKey: UUID) async throws
        -> PlanSummary { try fail() }
    func approvePlan(planId: UUID, versionId: UUID,
                     idempotencyKey: UUID) async throws
        -> PlanSummary {
        approveCalls.append(versionId)
        // Same .018 contract as publish: stale = INVALID_STATE.
        guard plans.first(where: { $0.id == planId })?
            .versionId == versionId else {
            throw FormationFailure.invalidState
        }
        var approved = plans.first { $0.id == planId }
            ?? Self.plan(versionId: versionId)
        approved.status = .published
        approved.versionId = versionId
        plans = [approved]
        return approved
    }
    func pausePlan(planId: UUID, idempotencyKey: UUID) async throws
        -> PlanSummary { try fail() }
    func closePlan(planId: UUID, idempotencyKey: UUID) async throws
        -> PlanSummary { try fail() }
    func applications(teamId: UUID) async throws
        -> [ApplicationSummary] { [] }
    func myApplications() async throws -> [ApplicationSummary] { [] }
    func apply(basisPlanId: UUID, targetPlanId: UUID,
               termsDigest: String,
               idempotencyKey: UUID) async throws
        -> ApplicationDetail { try fail() }
    func consent(applicationId: UUID, digest: String,
                 idempotencyKey: UUID) async throws
        -> ApplicationDetail { try fail() }
    func decline(applicationId: UUID,
                 idempotencyKey: UUID) async throws
        -> ApplicationDetail { try fail() }
    func withdraw(applicationId: UUID,
                  idempotencyKey: UUID) async throws
        -> ApplicationDetail { try fail() }
}

private actor FakeInboxService: InboxService {
    private let stored: [InboxEvent]
    private var markReadFailures = 0
    private(set) var markReadCalls = 0
    init(events: [InboxEvent]) { stored = events }
    func setMarkReadFailures(_ value: Int) {
        markReadFailures = value
    }
    func list(limit: Int?) async throws -> [InboxEvent] { stored }
    func markRead(eventId: UUID) async throws {
        markReadCalls += 1
        if markReadFailures > 0 {
            markReadFailures -= 1
            throw FormationFailure.unknownOutcome
        }
    }
}
