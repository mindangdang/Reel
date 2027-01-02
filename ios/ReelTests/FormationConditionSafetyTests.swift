import Foundation
import SwiftUI
import XCTest
@testable import Reel

// R2-E-1c condition/safety tests (mock transport). These pin the
// journal consumption contract (PR #102) for condition save/decide,
// block/unblock, report, and the restricted-account safety surface;
// they are not HTTP, simulator E2E, or provider evidence.

private final class SafetyRequestBox: @unchecked Sendable {
    private let lock = NSLock()
    private var requests: [URLRequest] = []
    func append(_ request: URLRequest) { lock.withLock { requests.append(request) } }
    var all: [URLRequest] { lock.withLock { requests } }
    func paths() -> [String] { all.compactMap { $0.url?.path } }
    func body(of request: URLRequest) -> [String: Any] {
        guard let data = request.httpBody,
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return [:] }
        return object
    }
    func keys(forPath path: String) -> [String] {
        all.filter { $0.url?.path == path }.compactMap {
            body(of: $0)["p_idempotency_key"] as? String
        }
    }
    func count(forPath path: String) -> Int {
        all.filter { $0.url?.path == path }.count
    }
}

private final class SafetyScript: @unchecked Sendable {
    private let lock = NSLock()
    private var counts: [String: Int] = [:]
    func attempt(_ path: String) -> Int {
        lock.withLock {
            counts[path, default: 0] += 1
            return counts[path]!
        }
    }
}

private func safetyHTTP(_ request: URLRequest, _ status: Int = 200,
                        _ json: String) throws -> (Data, URLResponse) {
    (Data(json.utf8),
     try XCTUnwrap(HTTPURLResponse(url: XCTUnwrap(request.url), statusCode: status,
                                   httpVersion: nil, headerFields: nil)))
}

@MainActor
final class FormationConditionSafetyTests: XCTestCase {
    private nonisolated let accountId = UUID(uuidString: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa")!
    private nonisolated let partnerRef = UUID(uuidString: "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb")!
    private nonisolated let teamId = UUID(uuidString: "11111111-1111-4111-8111-111111111111")!
    private nonisolated let versionId = UUID(uuidString: "33333333-3333-4333-8333-333333333333")!
    private nonisolated let acceptanceId = UUID(uuidString: "66666666-6666-4666-8666-666666666666")!
    private nonisolated let batchId = UUID(uuidString: "22222222-2222-4222-8222-222222222222")!

    private func makeAPI(
        handler: @escaping @Sendable (URLRequest) async throws -> (Data, URLResponse)
    ) throws -> FormationAPI {
        let environment = try FoundationAPIEnvironment(
            baseURL: XCTUnwrap(URL(string: "http://127.0.0.1:55321")),
            publicKey: "sb_publishable_mock")
        return FormationAPI(
            client: FoundationAPIClient(environment: environment, transport: handler),
            tokenProvider: { "synthetic-token" })
    }

    private func makeStore(
        defaults: UserDefaults, account: UUID? = nil,
        handler: @escaping @Sendable (URLRequest) async throws -> (Data, URLResponse)
    ) throws -> FormationHomeStore {
        FormationHomeStore(api: try makeAPI(handler: handler),
                           accountId: account ?? accountId, defaults: defaults)
    }

    private func freshDefaults() -> UserDefaults {
        UserDefaults(suiteName: "reel.tests.safety.\(UUID())")!
    }

    private nonisolated func futureSchedule() -> FormationConditionSchedule {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Seoul")!
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        let day = calendar.date(byAdding: .day, value: 7,
                                to: calendar.startOfDay(for: Date()))!
        return FormationConditionSchedule(
            timezone: "Asia/Seoul",
            days: [.init(date: formatter.string(from: day), hourSlots: [18, 19])])
    }

    private nonisolated func draftJSON(
        version: Int = 1, state: String = "awaiting_peer",
        author: UUID? = nil, myDecision: String? = "approved",
        peerDecision: String? = nil
    ) -> String {
        let schedule = futureSchedule()
        let day = schedule.days[0]
        func decision(_ value: String?) -> String {
            value.map { "\"\($0)\"" } ?? "null"
        }
        return """
        {"state":"\(state)","version":\(version),
        "conditionVersionId":"\(versionId.uuidString)",
        "authorRef":"\((author ?? accountId).uuidString)",
        "myDecision":\(decision(myDecision)),
        "peerDecision":\(decision(peerDecision)),
        "schedule":{"timezone":"Asia/Seoul","days":[
          {"date":"\(day.date)","hourSlots":[18,19]}]},
        "activities":["저녁"],"regionCode":"강남구","anywhere":false,
        "createdAt":"2026-12-23T00:00:00+00:00"}
        """
    }

    private nonisolated func conditionResultJSON(
        version: Int = 1, state: String = "awaiting_peer",
        author: UUID? = nil, myDecision: String? = "approved",
        peerDecision: String? = nil
    ) -> String {
        """
        {"data":{"team":{"teamId":"\(teamId.uuidString)","state":"active"},
        "condition":\(draftJSON(version: version, state: state, author: author,
                                myDecision: myDecision,
                                peerDecision: peerDecision)),
        "applied":null}}
        """
    }

    private nonisolated func conditionGetJSON(draft: String?) -> String {
        "{\"data\":{\"teamId\":\"\(teamId.uuidString)\",\"draft\":\(draft ?? "null"),\"applied\":null}}"
    }

    private nonisolated func myTeamsJSON(withTeam: Bool) -> String {
        let teams = withTeam ? """
        [{"teamId":"\(teamId.uuidString)","state":"active","stage":"active",
        "revision":1,"createdAt":"2026-12-23T00:00:00+00:00",
        "partnerUserRef":"\(partnerRef.uuidString)",
        "partnerSummary":{"nickname":"지우","photoRef":null},
        "conditionState":null,"conditionVersion":null}]
        """ : "[]"
        return """
        {"data":{"teams":\(teams),"activeCount":\(withTeam ? 1 : 0),"limit":4,
        "waitingChoiceCount":0,"waitingSelectionCount":0}}
        """
    }

    private nonisolated func listsJSON(blocked: Bool = false,
                                       reported: Bool = false) -> String {
        let blocks = blocked ? """
        [{"targetUserRef":"\(partnerRef.uuidString)","nickname":"지우",
        "blockedAt":"2026-12-23T00:00:00+00:00"}]
        """ : "[]"
        let reports = reported ? """
        [{"reportId":"\(versionId.uuidString)","state":"submitted",
        "createdAt":"2026-12-23T00:00:00+00:00"}]
        """ : "[]"
        return "{\"data\":{\"blocks\":\(blocks),\"reports\":\(reports)}}"
    }

    private nonisolated func hydration(
        _ request: URLRequest, withTeam: Bool = true
    ) throws -> (Data, URLResponse)? {
        switch request.url?.path {
        case "/rest/v1/rpc/my_teams":
            return try safetyHTTP(request, 200, myTeamsJSON(withTeam: withTeam))
        case "/rest/v1/rpc/invite_batches":
            return try safetyHTTP(request, 200, #"{"data":{"batches":[]}}"#)
        case "/rest/v1/rpc/formation_inbox_list":
            return try safetyHTTP(request, 200, #"{"data":{"events":[]}}"#)
        case "/rest/v1/rpc/invite_my_waiting":
            return try safetyHTTP(request, 200, #"{"data":{"acceptances":[]}}"#)
        case "/rest/v1/rpc/safety_blocks_reports":
            return try safetyHTTP(request, 200, listsJSON())
        default:
            return nil
        }
    }

    // Scenario 1: first write uses base version 0 and the author is
    // auto-approved into awaiting_peer (applied stays null).
    func testConditionFirstWriteAuthorAutoApproved() async throws {
        let box = SafetyRequestBox()
        let store = try makeStore(defaults: freshDefaults()) { request in
            box.append(request)
            if request.url?.path == "/rest/v1/rpc/team_condition_save" {
                return try safetyHTTP(request, 200, self.conditionResultJSON())
            }
            if let response = try self.hydration(request) { return response }
            return try safetyHTTP(request, 404,
                #"{"code":"PT404","message":"RESOURCE_NOT_FOUND"}"#)
        }
        let draft = try await store.flow.saveCondition(
            teamId: teamId, expectedBaseVersion: 0, schedule: futureSchedule(),
            activities: ["저녁"], regionCode: "강남구", anywhere: false)
        XCTAssertEqual(draft.state, .awaitingPeer)
        XCTAssertEqual(draft.myDecision, .approved)
        XCTAssertNil(draft.peerDecision)
        let save = try XCTUnwrap(box.all.first {
            $0.url?.path == "/rest/v1/rpc/team_condition_save"
        })
        XCTAssertEqual(box.body(of: save)["p_expected_base_version"] as? Int, 0)
        XCTAssertEqual(store.flow.conditionDraft(teamId: teamId)?.version, 1)
        XCTAssertFalse(store.mutations.hasUnknownOutcome(
            FormationFlowStore.Slot.conditionSave(teamId)))
    }

    // Scenario 2: peer approve/reject, same terminal decision repeat
    // is success, opposite decision is INVALID_STATE (Q7).
    func testConditionDecideAndSameTerminalRepeat() async throws {
        let box = SafetyRequestBox()
        let store = try makeStore(defaults: freshDefaults()) { request in
            box.append(request)
            if request.url?.path == "/rest/v1/rpc/team_condition_decide" {
                let decision = box.body(of: request)["p_decision"] as? String
                if decision == "reject" {
                    return try safetyHTTP(request, 409,
                        #"{"code":"PT409","message":"INVALID_STATE"}"#)
                }
                return try safetyHTTP(request, 200, self.conditionResultJSON(
                    state: "approved", author: self.partnerRef,
                    myDecision: "approved", peerDecision: "approved"))
            }
            if let response = try self.hydration(request) { return response }
            return try safetyHTTP(request, 404,
                #"{"code":"PT404","message":"RESOURCE_NOT_FOUND"}"#)
        }
        let draft = FormationConditionDraft(
            state: .awaitingPeer, version: 1, conditionVersionId: versionId,
            authorRef: partnerRef, myDecision: nil, peerDecision: .approved,
            schedule: futureSchedule(), activities: ["저녁"],
            regionCode: "강남구", anywhere: false, createdAt: Date())
        let approved = try await store.flow.decideCondition(
            teamId: teamId, draft: draft, approve: true)
        XCTAssertEqual(approved.state, .approved)
        // Same terminal decision under a fresh intent: idempotent success.
        let repeated = try await store.flow.decideCondition(
            teamId: teamId, draft: approved, approve: true)
        XCTAssertEqual(repeated.state, .approved)
        // Opposite decision: confirmed INVALID_STATE, journal finished.
        do {
            _ = try await store.flow.decideCondition(
                teamId: teamId, draft: approved, approve: false)
            XCTFail("opposite decision must fail")
        } catch let failure as FormationFailure {
            XCTAssertEqual(failure, .invalidState)
        }
        XCTAssertFalse(store.mutations.hasUnknownOutcome(
            FormationFlowStore.Slot.conditionDecide(versionId)))
        let decide = try XCTUnwrap(box.all.first {
            $0.url?.path == "/rest/v1/rpc/team_condition_decide"
        })
        XCTAssertEqual(box.body(of: decide)["p_condition_version_id"] as? String,
                       versionId.uuidString)
        XCTAssertEqual(box.body(of: decide)["p_version"] as? Int, 1)
    }

    // Scenario 3: editing creates a new version and invalidates the
    // previous approval (back to awaiting_peer, peer decision nil).
    func testConditionEditInvalidatesApproval() async throws {
        let store = try makeStore(defaults: freshDefaults()) { request in
            if request.url?.path == "/rest/v1/rpc/team_condition_save" {
                return try safetyHTTP(request, 200, self.conditionResultJSON(
                    version: 2, state: "awaiting_peer",
                    myDecision: "approved", peerDecision: nil))
            }
            if let response = try self.hydration(request) { return response }
            return try safetyHTTP(request, 404,
                #"{"code":"PT404","message":"RESOURCE_NOT_FOUND"}"#)
        }
        let draft = try await store.flow.saveCondition(
            teamId: teamId, expectedBaseVersion: 1, schedule: futureSchedule(),
            activities: ["저녁"], regionCode: "강남구", anywhere: false)
        XCTAssertEqual(draft.version, 2)
        XCTAssertEqual(draft.state, .awaitingPeer)
        XCTAssertNil(draft.peerDecision)
    }

    // Scenario 4: stale base version conflicts, the latest projection
    // is reloaded for display, and a fresh intent's journal finishes.
    func testConditionVersionConflictReloadsLatest() async throws {
        let store = try makeStore(defaults: freshDefaults()) { request in
            switch request.url?.path {
            case "/rest/v1/rpc/team_condition_save":
                return try safetyHTTP(request, 409,
                    #"{"code":"PT409","message":"VERSION_CONFLICT"}"#)
            case "/rest/v1/rpc/team_condition_get":
                return try safetyHTTP(request, 200, self.conditionGetJSON(
                    draft: self.draftJSON(version: 3, author: self.partnerRef,
                                          myDecision: nil,
                                          peerDecision: "approved")))
            default:
                if let response = try self.hydration(request) { return response }
                return try safetyHTTP(request, 404,
                    #"{"code":"PT404","message":"RESOURCE_NOT_FOUND"}"#)
            }
        }
        do {
            _ = try await store.flow.saveCondition(
                teamId: teamId, expectedBaseVersion: 0,
                schedule: futureSchedule(), activities: [],
                regionCode: nil, anywhere: true)
            XCTFail("stale save must conflict")
        } catch let failure as FormationFailure {
            XCTAssertEqual(failure, .versionConflict)
        }
        XCTAssertEqual(store.flow.conditionDraft(teamId: teamId)?.version, 3)
        XCTAssertFalse(store.mutations.hasUnknownOutcome(
            FormationFlowStore.Slot.conditionSave(teamId)))
    }

    // Scenario 5: fresh-submission validation (Q2 minimum, activity
    // and region bounds, server date range) dispatches nothing.
    func testConditionFreshValidationDispatchesNothing() async throws {
        let box = SafetyRequestBox()
        let store = try makeStore(defaults: freshDefaults()) { request in
            box.append(request)
            if let response = try self.hydration(request) { return response }
            return try safetyHTTP(request, 200, self.conditionResultJSON())
        }
        let future = futureSchedule()
        let empty = FormationConditionSchedule(timezone: "Asia/Seoul", days: [])
        let past = FormationConditionSchedule(
            timezone: "Asia/Seoul",
            days: [.init(date: "2020-01-01", hourSlots: [10])])
        let duplicateDays = FormationConditionSchedule(
            timezone: "Asia/Seoul",
            days: [future.days[0], future.days[0]])
        let cases: [(FormationConditionSchedule, [String], String?, Bool)] = [
            (empty, [], nil, true),
            (past, [], nil, true),
            (duplicateDays, [], nil, true),
            (future, ["a", "a"], nil, true),
            (future, ["1", "2", "3", "4", "5", "6"], nil, true),
            (future, [String(repeating: "가", count: 21)], nil, true),
            (future, [], "서울시", false),
            (future, [], "강남구", true),
            (future, [], nil, false),
        ]
        for (schedule, activities, region, anywhere) in cases {
            do {
                _ = try await store.flow.saveCondition(
                    teamId: teamId, expectedBaseVersion: 0, schedule: schedule,
                    activities: activities, regionCode: region,
                    anywhere: anywhere)
                XCTFail("invalid fresh condition must not submit")
            } catch is FormationClientError {
                // expected
            }
        }
        XCTAssertEqual(box.count(forPath: "/rest/v1/rpc/team_condition_save"), 0)
        XCTAssertTrue(FormationConditionValidation.isValidRegionCode("강남구"))
        XCTAssertTrue(FormationConditionValidation.isValidRegionCode("수원시"))
        XCTAssertFalse(FormationConditionValidation.isValidRegionCode("서울특별시"))
        XCTAssertFalse(FormationConditionValidation.isValidRegionCode("강남동"))
    }

    // Scenario 6: a same-key/same-payload retry after the slot has
    // passed reaches the server replay; time validation applies to
    // fresh submissions only.
    func testConditionRetryAfterSlotPassesUsesSameKey() async throws {
        let box = SafetyRequestBox()
        let defaults = freshDefaults()
        let past = FormationConditionSchedule(
            timezone: "Asia/Seoul",
            days: [.init(date: "2020-01-01", hourSlots: [10])])
        // Seed the unconfirmed intent as a previous session left it.
        let journal = MutationJournal(defaults: defaults, account: accountId)
        let payload = FormationFlowStore.ConditionSavePayload(
            teamId: teamId, expectedBaseVersion: 0, schedule: past,
            activities: [], regionCode: nil, anywhere: true)
        let seeded = try journal.intent(
            FormationFlowStore.Slot.conditionSave(teamId), payload)
        let store = try makeStore(defaults: defaults) { request in
            box.append(request)
            if request.url?.path == "/rest/v1/rpc/team_condition_save" {
                return try safetyHTTP(request, 200, self.conditionResultJSON())
            }
            if let response = try self.hydration(request) { return response }
            return try safetyHTTP(request, 404,
                #"{"code":"PT404","message":"RESOURCE_NOT_FOUND"}"#)
        }
        XCTAssertTrue(store.flow.hasUnknownOutcome(
            FormationFlowStore.Slot.conditionSave(teamId)))
        _ = try await store.flow.saveCondition(
            teamId: teamId, expectedBaseVersion: 0, schedule: past,
            activities: [], regionCode: nil, anywhere: true)
        XCTAssertEqual(box.keys(forPath: "/rest/v1/rpc/team_condition_save"),
                       [seeded.key.uuidString.lowercased()])
        XCTAssertFalse(store.flow.hasUnknownOutcome(
            FormationFlowStore.Slot.conditionSave(teamId)))
    }

    // Scenarios 7 + 17: block success evicts team/waiting/condition
    // projections and re-reads them; the ended waiting row and team
    // never reappear from a stale projection.
    func testBlockEvictsRelationProjections() async throws {
        let script = SafetyScript()
        let store = try makeStore(defaults: freshDefaults()) { request in
            switch request.url?.path {
            case "/rest/v1/rpc/safety_block":
                _ = script.attempt("block")
                return try safetyHTTP(request, 200, """
                {"data":{"block":{"targetUserRef":"\(self.partnerRef.uuidString)",
                "state":"blocked","blockedAt":"2026-12-23T00:00:00+00:00"}}}
                """)
            case "/rest/v1/rpc/team_condition_get":
                return try safetyHTTP(request, 200, self.conditionGetJSON(
                    draft: self.draftJSON()))
            case "/rest/v1/rpc/invite_my_waiting":
                if script.attempt("waiting") == 1 {
                    return try safetyHTTP(request, 200, """
                    {"data":{"acceptances":[{
                    "acceptanceId":"\(self.acceptanceId.uuidString)",
                    "inviteBatchId":"\(self.batchId.uuidString)",
                    "state":"waiting",
                    "respondedAt":"2026-12-23T00:00:00+00:00",
                    "waitExpiresAt":"2026-12-30T00:00:00+00:00",
                    "counterpartyProfileSummary":{"nickname":"지우","photoRef":null}}]}}
                    """)
                }
                return try safetyHTTP(request, 200, #"{"data":{"acceptances":[]}}"#)
            case "/rest/v1/rpc/my_teams":
                return try safetyHTTP(request, 200,
                    self.myTeamsJSON(withTeam: script.attempt("teams") == 1))
            case "/rest/v1/rpc/safety_blocks_reports":
                return try safetyHTTP(request, 200, self.listsJSON(blocked: true))
            default:
                if let response = try self.hydration(request) { return response }
                return try safetyHTTP(request, 404,
                    #"{"code":"PT404","message":"RESOURCE_NOT_FOUND"}"#)
            }
        }
        await store.refresh()
        await store.flow.refreshWaiting()
        _ = try await store.flow.loadCondition(teamId: teamId)
        XCTAssertEqual(store.activeTeams.count, 1)
        XCTAssertEqual(store.flow.waitingAcceptances.count, 1)
        XCTAssertNotNil(store.flow.conditionDraft(teamId: teamId))

        _ = try await store.flow.blockUser(targetUserRef: partnerRef,
                                           teamId: teamId)
        XCTAssertTrue(store.activeTeams.isEmpty)
        XCTAssertTrue(store.flow.waitingAcceptances.isEmpty)
        XCTAssertNil(store.flow.conditionDraft(teamId: teamId))
        XCTAssertFalse(store.flow.hasLoadedCondition(teamId: teamId))
        XCTAssertEqual(store.flow.safetyLists?.blocks.count, 1)
        XCTAssertEqual(store.flow.safetyLists?.blocks.first?.nickname, "지우")
    }

    // Scenario 8: unblock restores nothing; projections stay as the
    // server returns them (no team comes back).
    func testUnblockDoesNotRestoreRelation() async throws {
        let store = try makeStore(defaults: freshDefaults()) { request in
            switch request.url?.path {
            case "/rest/v1/rpc/safety_unblock":
                return try safetyHTTP(request, 200, """
                {"data":{"block":{"targetUserRef":"\(self.partnerRef.uuidString)",
                "state":"unblocked","blockedAt":null}}}
                """)
            case "/rest/v1/rpc/safety_blocks_reports":
                return try safetyHTTP(request, 200, self.listsJSON())
            default:
                if let response = try self.hydration(request, withTeam: false) {
                    return response
                }
                return try safetyHTTP(request, 404,
                    #"{"code":"PT404","message":"RESOURCE_NOT_FOUND"}"#)
            }
        }
        let block = try await store.flow.unblockUser(targetUserRef: partnerRef)
        XCTAssertEqual(block.state, .unblocked)
        XCTAssertTrue(store.activeTeams.isEmpty)
        XCTAssertTrue(store.flow.safetyLists?.blocks.isEmpty == true)
    }

    // Scenario 9: an unauthorized block target is the uniform
    // unavailable response; a fresh rejection finishes the intent.
    func testBlockUnauthorizedIsUniformUnavailable() async throws {
        let store = try makeStore(defaults: freshDefaults()) { request in
            if request.url?.path == "/rest/v1/rpc/safety_block" {
                return try safetyHTTP(request, 404,
                    #"{"code":"PT404","message":"RESOURCE_NOT_FOUND"}"#)
            }
            if let response = try self.hydration(request) { return response }
            return try safetyHTTP(request, 404,
                #"{"code":"PT404","message":"RESOURCE_NOT_FOUND"}"#)
        }
        do {
            _ = try await store.flow.blockUser(targetUserRef: partnerRef)
            XCTFail("unauthorized block must fail")
        } catch let failure as FormationFailure {
            XCTAssertEqual(failure, .unavailable)
        }
        XCTAssertFalse(store.flow.hasUnknownOutcome(
            FormationFlowStore.Slot.block(partnerRef)))
    }

    // Scenarios 10 + 11: Q1 taxonomy validation and report/block
    // independence (no block dispatch, team untouched).
    func testReportValidationAndBlockIndependence() async throws {
        XCTAssertEqual(FormationReportReason.allCases.map(\.rawValue),
                       ["rude", "fake", "unsafe", "spam", "other"])
        XCTAssertFalse(FormationReportValidation.isSubmittable(
            reason: nil, statement: "내용"))
        XCTAssertFalse(FormationReportValidation.isSubmittable(
            reason: .other, statement: "   "))
        XCTAssertTrue(FormationReportValidation.isSubmittable(
            reason: .other, statement: "상세"))
        XCTAssertTrue(FormationReportValidation.isSubmittable(
            reason: .rude, statement: ""))
        XCTAssertFalse(FormationReportValidation.isSubmittable(
            reason: .rude, statement: String(repeating: "가", count: 2001)))

        let box = SafetyRequestBox()
        let store = try makeStore(defaults: freshDefaults()) { request in
            box.append(request)
            switch request.url?.path {
            case "/rest/v1/rpc/safety_report_submit":
                return try safetyHTTP(request, 200, """
                {"data":{"report":{"reportId":"\(self.versionId.uuidString)",
                "state":"submitted","createdAt":"2026-12-23T00:00:00+00:00"}}}
                """)
            case "/rest/v1/rpc/safety_blocks_reports":
                return try safetyHTTP(request, 200,
                    self.listsJSON(reported: true))
            default:
                if let response = try self.hydration(request) { return response }
                return try safetyHTTP(request, 404,
                    #"{"code":"PT404","message":"RESOURCE_NOT_FOUND"}"#)
            }
        }
        await store.refresh()
        // other without a statement never dispatches.
        do {
            _ = try await store.flow.submitReport(
                targetUserRef: partnerRef, reason: .other,
                teamId: teamId, statement: "  ")
            XCTFail("other requires a statement")
        } catch is FormationClientError {
            // expected: client validation before dispatch
        }
        XCTAssertEqual(box.count(forPath: "/rest/v1/rpc/safety_report_submit"), 0)

        let report = try await store.flow.submitReport(
            targetUserRef: partnerRef, reason: .rude,
            teamId: teamId, statement: "")
        XCTAssertEqual(report.state, .submitted)
        XCTAssertEqual(box.count(forPath: "/rest/v1/rpc/safety_block"), 0)
        XCTAssertEqual(store.activeTeams.count, 1)
        XCTAssertEqual(store.flow.safetyLists?.reports.count, 1)
        XCTAssertTrue(store.flow.safetyLists?.blocks.isEmpty == true)
        let submitted = try XCTUnwrap(box.all.first {
            $0.url?.path == "/rest/v1/rpc/safety_report_submit"
        })
        XCTAssertEqual(box.body(of: submitted)["p_reason_code"] as? String, "rude")
        XCTAssertTrue(box.body(of: submitted)["p_statement"] is NSNull)
    }

    // Scenarios 15 + 16: a lost block response keeps the key; a
    // retry rejection (capability/state check before receipt lookup)
    // retains the journal; the eventual same-key replay confirms
    // with exactly one server effect.
    func testBlockRetryRejectionRetainsJournalUntilReplay() async throws {
        let box = SafetyRequestBox()
        let script = SafetyScript()
        let applied = SafetyScript()
        let store = try makeStore(defaults: freshDefaults()) { request in
            box.append(request)
            switch request.url?.path {
            case "/rest/v1/rpc/safety_block":
                switch script.attempt("block") {
                case 1:
                    _ = applied.attempt("effect")
                    throw FoundationAPIError.transientTransport
                case 2:
                    return try safetyHTTP(request, 404,
                        #"{"code":"PT404","message":"RESOURCE_NOT_FOUND"}"#)
                default:
                    return try safetyHTTP(request, 200, """
                    {"data":{"block":{"targetUserRef":"\(self.partnerRef.uuidString)",
                    "state":"blocked","blockedAt":"2026-12-23T00:00:00+00:00"}}}
                    """)
                }
            case "/rest/v1/rpc/safety_blocks_reports":
                return try safetyHTTP(request, 200, self.listsJSON(blocked: true))
            default:
                if let response = try self.hydration(request, withTeam: false) {
                    return response
                }
                return try safetyHTTP(request, 404,
                    #"{"code":"PT404","message":"RESOURCE_NOT_FOUND"}"#)
            }
        }
        let slot = FormationFlowStore.Slot.block(partnerRef)
        do {
            _ = try await store.flow.blockUser(targetUserRef: partnerRef)
            XCTFail("lost response is unknown outcome")
        } catch let failure as FormationFailure {
            XCTAssertEqual(failure, .unknownOutcome)
        }
        XCTAssertTrue(store.flow.hasUnknownOutcome(slot))
        do {
            _ = try await store.flow.blockUser(targetUserRef: partnerRef)
            XCTFail("retry rejection still fails the attempt")
        } catch let failure as FormationFailure {
            XCTAssertEqual(failure, .unavailable)
        }
        // The retry rejection proved nothing about the original
        // dispatch: journal and mark survive.
        XCTAssertTrue(store.flow.hasUnknownOutcome(slot))
        _ = try await store.flow.blockUser(targetUserRef: partnerRef)
        XCTAssertFalse(store.flow.hasUnknownOutcome(slot))
        let keys = box.keys(forPath: "/rest/v1/rpc/safety_block")
        XCTAssertEqual(keys.count, 3)
        XCTAssertEqual(Set(keys).count, 1)
    }

    // Scenario 12 (store half): the restricted store reads only the
    // minimal targets + own lists and runs block/report/leave/
    // unblock; no general Formation endpoint is touched.
    func testRestrictionNoticeUsesAccountProjectionAndClearsOnPurge() async throws {
        let api = try makeAPI { request in
            XCTAssertEqual(request.url?.path, "/rest/v1/rpc/account_restriction_notice")
            return try safetyHTTP(request, 200, """
            {"data":{"accountState":"restricted","restrictions":[
              {"restrictionId":"\(self.versionId.uuidString)","state":"active",
               "level":"days_7","reasonCode":"other","restrictedAt":"2027-01-01T00:00:00Z",
               "expiresAt":"2027-01-08T00:00:00Z","appealDeadlineAt":"2027-01-31T00:00:00Z"}],
              "appeals":[{"restrictionId":"\(self.versionId.uuidString)","state":"received","decision":null}],
              "appealMethod":"고객지원 채널로 접수해 주세요."}}
            """)
        }
        let store = RestrictedSafetyStore(
            api: api, accountId: accountId, defaults: freshDefaults())
        await store.refreshRestrictionNotice()
        let notice = try XCTUnwrap(store.restrictionNotice).get()
        let active = try XCTUnwrap(notice.active)
        XCTAssertEqual(active.reasonCode, "other")
        XCTAssertEqual(active.expiresAt, active.restrictedAt.addingTimeInterval(7 * 86400))
        XCTAssertEqual(notice.appeals.first?.restrictionId, active.restrictionId)
        XCTAssertEqual(notice.appealMethod, "고객지원 채널로 접수해 주세요.")
        store.purge()
        XCTAssertNil(store.restrictionNotice)
    }

    func testRestrictedSafetyStoreSurface() async throws {
        let box = SafetyRequestBox()
        let script = SafetyScript()
        let api = try makeAPI { request in
            box.append(request)
            switch request.url?.path {
            case "/rest/v1/rpc/safety_team_targets":
                let gone = script.attempt("targets") > 2
                return try safetyHTTP(request, 200, gone
                    ? #"{"data":{"teams":[]}}"#
                    : """
                    {"data":{"teams":[{"teamId":"\(self.teamId.uuidString)",
                    "partnerUserRef":"\(self.partnerRef.uuidString)",
                    "partnerNickname":"지우"}]}}
                    """)
            case "/rest/v1/rpc/safety_blocks_reports":
                return try safetyHTTP(request, 200, self.listsJSON())
            case "/rest/v1/rpc/safety_block":
                return try safetyHTTP(request, 200, """
                {"data":{"block":{"targetUserRef":"\(self.partnerRef.uuidString)",
                "state":"blocked","blockedAt":"2026-12-23T00:00:00+00:00"}}}
                """)
            case "/rest/v1/rpc/safety_report_submit":
                return try safetyHTTP(request, 200, """
                {"data":{"report":{"reportId":"\(self.versionId.uuidString)",
                "state":"submitted","createdAt":"2026-12-23T00:00:00+00:00"}}}
                """)
            case "/rest/v1/rpc/safety_unblock":
                return try safetyHTTP(request, 200, """
                {"data":{"block":{"targetUserRef":"\(self.partnerRef.uuidString)",
                "state":"unblocked","blockedAt":null}}}
                """)
            case "/rest/v1/rpc/team_leave":
                return try safetyHTTP(request, 200, """
                {"data":{"team":{"teamId":"\(self.teamId.uuidString)",
                "state":"disbanded"},"myActiveTeamCount":0,
                "preserved":{"groupIds":[],"appointmentIds":[]}}}
                """)
            default:
                return try safetyHTTP(request, 403,
                    #"{"code":"PT403","message":"ACCOUNT_RESTRICTED"}"#)
            }
        }
        let store = RestrictedSafetyStore(
            api: api, accountId: accountId, defaults: freshDefaults())
        await store.refresh()
        XCTAssertEqual(store.targets.count, 1)
        XCTAssertEqual(store.targets.first?.partnerNickname, "지우")
        _ = try await store.submitReport(
            targetUserRef: partnerRef, reason: .unsafe,
            teamId: teamId, statement: "위협")
        _ = try await store.blockUser(targetUserRef: partnerRef)
        XCTAssertTrue(store.targets.isEmpty)
        _ = try await store.leaveTeam(teamId: teamId)
        _ = try await store.unblockUser(targetUserRef: partnerRef)
        let allowed: Set<String> = [
            "/rest/v1/rpc/safety_team_targets",
            "/rest/v1/rpc/safety_blocks_reports",
            "/rest/v1/rpc/safety_block",
            "/rest/v1/rpc/safety_report_submit",
            "/rest/v1/rpc/team_leave",
            "/rest/v1/rpc/safety_unblock",
        ]
        XCTAssertTrue(Set(box.paths()).isSubset(of: allowed),
                      "restricted store touched \(box.paths())")
    }

    // Scenario 14: purge drops projections, the same account
    // recovers the unknown mark from the preserved journal, another
    // account never sees it, and a late response is discarded.
    func testRestrictedPurgeIsolationAndLateResponse() async throws {
        let defaults = freshDefaults()
        let script = SafetyScript()
        let gate = SafetyGate()
        let api = try makeAPI { request in
            switch request.url?.path {
            case "/rest/v1/rpc/safety_block":
                if script.attempt("block") == 1 {
                    throw FoundationAPIError.transientTransport
                }
                await gate.hold()
                return try safetyHTTP(request, 200, """
                {"data":{"block":{"targetUserRef":"\(self.partnerRef.uuidString)",
                "state":"blocked","blockedAt":"2026-12-23T00:00:00+00:00"}}}
                """)
            case "/rest/v1/rpc/safety_team_targets":
                return try safetyHTTP(request, 200, #"{"data":{"teams":[]}}"#)
            case "/rest/v1/rpc/safety_blocks_reports":
                return try safetyHTTP(request, 200, self.listsJSON())
            default:
                return try safetyHTTP(request, 404,
                    #"{"code":"PT404","message":"RESOURCE_NOT_FOUND"}"#)
            }
        }
        let slot = FormationFlowStore.Slot.block(partnerRef)
        let first = RestrictedSafetyStore(
            api: api, accountId: accountId, defaults: defaults)
        do {
            _ = try await first.blockUser(targetUserRef: partnerRef)
            XCTFail("lost response is unknown outcome")
        } catch let failure as FormationFailure {
            XCTAssertEqual(failure, .unknownOutcome)
        }
        first.purge()
        XCTAssertTrue(first.targets.isEmpty)
        XCTAssertFalse(first.hasUnknownOutcome(slot))

        let sameAccount = RestrictedSafetyStore(
            api: api, accountId: accountId, defaults: defaults)
        XCTAssertTrue(sameAccount.hasUnknownOutcome(slot))
        let otherAccount = RestrictedSafetyStore(
            api: api, accountId: partnerRef, defaults: defaults)
        XCTAssertFalse(otherAccount.hasUnknownOutcome(slot))

        // Late response after purge: discarded, never applied.
        let task = Task { try await sameAccount.blockUser(
            targetUserRef: partnerRef) }
        for _ in 0..<200 {
            if await gate.isWaiting { break }
            try await Task.sleep(for: .milliseconds(5))
        }
        sameAccount.purge()
        await gate.release()
        do {
            _ = try await task.value
            XCTFail("late response must be discarded")
        } catch let failure as FormationFailure {
            XCTAssertEqual(failure, .unauthenticated)
        }
        XCTAssertTrue(sameAccount.targets.isEmpty)
    }

    // Review P1-1: an applied-but-unconfirmed block removes the
    // relation row; the pending action stays reachable from the
    // journal slot so the same-key replay can confirm it instead of
    // a later fresh block silently replaying as a no-op.
    func testPendingBlockActionReachableAfterRowGone() async throws {
        let defaults = freshDefaults()
        let script = SafetyScript()
        let store = try makeStore(defaults: defaults) { request in
            switch request.url?.path {
            case "/rest/v1/rpc/safety_block":
                if script.attempt("block") == 1 {
                    throw FoundationAPIError.transientTransport
                }
                return try safetyHTTP(request, 200, """
                {"data":{"block":{"targetUserRef":"\(self.partnerRef.uuidString)",
                "state":"blocked","blockedAt":"2026-12-23T00:00:00+00:00"}}}
                """)
            case "/rest/v1/rpc/safety_blocks_reports":
                return try safetyHTTP(request, 200, self.listsJSON(blocked: true))
            default:
                if let response = try self.hydration(request, withTeam: false) {
                    return response
                }
                return try safetyHTTP(request, 404,
                    #"{"code":"PT404","message":"RESOURCE_NOT_FOUND"}"#)
            }
        }
        do {
            _ = try await store.flow.blockUser(targetUserRef: partnerRef,
                                               teamId: teamId)
            XCTFail("lost response is unknown outcome")
        } catch let failure as FormationFailure {
            XCTAssertEqual(failure, .unknownOutcome)
        }
        // Relaunch: no team row, but the pending action is listed.
        let relaunched = try makeStore(defaults: defaults) { request in
            if request.url?.path == "/rest/v1/rpc/safety_block" {
                return try safetyHTTP(request, 200, """
                {"data":{"block":{"targetUserRef":"\(self.partnerRef.uuidString)",
                "state":"blocked","blockedAt":"2026-12-23T00:00:00+00:00"}}}
                """)
            }
            if request.url?.path == "/rest/v1/rpc/safety_blocks_reports" {
                return try safetyHTTP(request, 200, self.listsJSON(blocked: true))
            }
            if let response = try self.hydration(request, withTeam: false) {
                return response
            }
            return try safetyHTTP(request, 404,
                #"{"code":"PT404","message":"RESOURCE_NOT_FOUND"}"#)
        }
        let pending = relaunched.flow.pendingSafetyActions
        XCTAssertEqual(pending.count, 1)
        XCTAssertEqual(pending.first?.kind, .block)
        XCTAssertEqual(pending.first?.targetUserRef, partnerRef)
        _ = try await relaunched.flow.blockUser(
            targetUserRef: partnerRef, teamId: pending.first?.teamId)
        XCTAssertTrue(relaunched.flow.pendingSafetyActions.isEmpty)
    }

    // Review P1-4: block eviction is local-first; a transient
    // refresh failure after the confirmed block must not leave the
    // dissolved team on screen.
    func testBlockEvictionSurvivesRefreshFailure() async throws {
        let script = SafetyScript()
        let store = try makeStore(defaults: freshDefaults()) { request in
            switch request.url?.path {
            case "/rest/v1/rpc/safety_block":
                return try safetyHTTP(request, 200, """
                {"data":{"block":{"targetUserRef":"\(self.partnerRef.uuidString)",
                "state":"blocked","blockedAt":"2026-12-23T00:00:00+00:00"}}}
                """)
            case "/rest/v1/rpc/my_teams":
                if script.attempt("teams") == 1 {
                    return try safetyHTTP(request, 200,
                        self.myTeamsJSON(withTeam: true))
                }
                throw FoundationAPIError.transientTransport
            case "/rest/v1/rpc/safety_blocks_reports":
                return try safetyHTTP(request, 200, self.listsJSON(blocked: true))
            default:
                if let response = try self.hydration(request) { return response }
                return try safetyHTTP(request, 404,
                    #"{"code":"PT404","message":"RESOURCE_NOT_FOUND"}"#)
            }
        }
        await store.refresh()
        XCTAssertEqual(store.activeTeams.count, 1)
        _ = try await store.flow.blockUser(targetUserRef: partnerRef,
                                           teamId: teamId)
        XCTAssertTrue(store.activeTeams.isEmpty)
        XCTAssertEqual(store.flow.safetyLists?.blocks.count, 1)
    }

    // Render smoke for the new screens (not visual regression).
    func testE1CScreensRender() async throws {
        let store = try makeStore(defaults: freshDefaults()) { request in
            if request.url?.path == "/rest/v1/rpc/team_condition_get" {
                return try safetyHTTP(request, 200, self.conditionGetJSON(
                    draft: self.draftJSON(author: self.partnerRef,
                                          myDecision: nil,
                                          peerDecision: "approved")))
            }
            if let response = try self.hydration(request) { return response }
            return try safetyHTTP(request, 404,
                #"{"code":"PT404","message":"RESOURCE_NOT_FOUND"}"#)
        }
        await store.refresh()
        _ = try await store.flow.loadCondition(teamId: teamId)
        await store.flow.refreshSafetyLists()
        let restricted = RestrictedSafetyStore(
            api: store.api, accountId: accountId, defaults: freshDefaults())
        let views: [AnyView] = [
            AnyView(NavigationStack {
                ServerConditionView(store: store, teamId: teamId,
                                    partnerNickname: "지우")
            }),
            AnyView(NavigationStack { ServerSafetyListsView(store: store) }),
            AnyView(NavigationStack {
                RestrictedSafetyView(store: restricted,
                                     accountState: "restricted",
                                     onWithdraw: {}, onSignOut: {})
            }),
            AnyView(ServerReportSheet(store: store, targetUserRef: partnerRef,
                                      teamId: teamId, nickname: "지우")),
        ]
        for view in views {
            assertFormationScreenRenders(view)
        }
    }
}

private actor SafetyGate {
    private var waiter: CheckedContinuation<Void, Never>?
    var isWaiting: Bool { waiter != nil }
    func hold() async { await withCheckedContinuation { waiter = $0 } }
    func release() { waiter?.resume(); waiter = nil }
}
