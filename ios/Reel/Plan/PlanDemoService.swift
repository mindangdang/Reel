#if DEBUG || REEL_DEMO
import Foundation

// Explicit mock fixture for S1-C/E screen development while the
// backend API contract (S1-B/D) is unconfirmed. Debug/Demo builds
// only; Release uses UnconnectedPlanService and the release
// isolation check forbids this type name in the Release bundle.
//
// The fixture simulates server projections and state transitions so
// every screen state (loading/empty/error, consent progress,
// reconsent, tentative reservation, payment pending, ended) is
// reachable. Fixture choices that touch undecided policy (e.g. the
// applicant's own consent starting as pending, publication approval
// states) are sample projections only and decide nothing: the real
// server projection will drive the same UI.

actor DemoPlanService: PlanService {
    private var plansByTeam: [UUID: [PlanSummary]] = [:]
    private var applicationsByTeam: [UUID: [ApplicationDetail]] = [:]
    /// Idempotency receipts: a retry with the same key replays the
    /// original result instead of applying the mutation twice.
    private var planReceipts: [UUID: PlanSummary] = [:]
    private var applicationReceipts: [UUID: ApplicationDetail] = [:]

    static let catalog: [ActivityOption] = PlanCatalog.activities
    static func titles(for codes: [String]) -> [String] {
        codes.map { code in catalog.first { $0.id == code }?.label ?? code }
    }
    private let delay: Duration

    init(delay: Duration = .milliseconds(150)) {
        self.delay = delay
    }

    private func wait() async {
        if delay > .zero { try? await Task.sleep(for: delay) }
    }

    // MARK: Fixtures

    private static func fixedId(_ suffix: String) -> UUID {
        let tail = String(repeating: "0", count: max(0, 12 - suffix.count)) + suffix
        return UUID(uuidString: "00000000-0000-4000-8000-\(tail)")!
    }

    private func seedPlans(teamId: UUID) -> [PlanSummary] {
        if let existing = plansByTeam[teamId] { return existing }
        let now = Date()
        let seeded = [
            PlanSummary(
                id: UUID(), teamId: teamId, status: .published,
                activityCodes: ["coffee", "walk"], activityTitles: ["카페", "산책"],
                startsAt: now.addingTimeInterval(2 * 24 * 3600),
                endsAt: now.addingTimeInterval(2 * 24 * 3600 + 3 * 3600),
                regionLabel: "마포구", genderConditionLabel: "상대 팀 구성 제한 없음",
                genderCompositions: [], version: 1, publishRequested: true,
                publishApproval: .approved,
                myPublishApproval: .consented, updatedAt: now,
                versionId: UUID()),
            PlanSummary(
                id: UUID(), teamId: teamId, status: .draft,
                activityCodes: ["culture"], activityTitles: ["전시·영화"],
                startsAt: now.addingTimeInterval(5 * 24 * 3600),
                endsAt: now.addingTimeInterval(5 * 24 * 3600 + 4 * 3600),
                regionLabel: "성동구", genderConditionLabel: "여성 1명·남성 1명 팀",
                genderCompositions: [["female", "male"]], version: 1,
                publishRequested: true,
                publishApproval: .awaitingPartner,
                myPublishApproval: .pending, updatedAt: now,
                versionId: UUID()),
        ]
        plansByTeam[teamId] = seeded
        return seeded
    }

    private func seedApplications(teamId: UUID) -> [ApplicationDetail] {
        if let existing = applicationsByTeam[teamId] { return existing }
        let now = Date()
        func snapshot(days: Double, region: String, activities: [String],
                      digest: String) -> TermsSnapshot {
            TermsSnapshot(
                startsAt: now.addingTimeInterval(days * 24 * 3600),
                endsAt: now.addingTimeInterval(days * 24 * 3600 + 2 * 3600),
                regionLabel: region, activityTitles: activities,
                depositAmountKRW: 10_000, digest: digest)
        }
        func summary(_ suffix: String, _ direction: ApplicationDirection,
                     _ status: ApplicationStatus, _ team: String,
                     _ terms: TermsSnapshot, mine: MyConsentState,
                     consentDeadline: Date? = nil,
                     paymentDeadline: Date? = nil) -> ApplicationSummary {
            ApplicationSummary(
                id: UUID(), direction: direction, status: status,
                opponentTeamName: team, snapshot: terms, myConsentState: mine,
                consentDeadline: consentDeadline, paymentDeadline: paymentDeadline,
                updatedAt: now)
        }
        let me = TeamConsentMember(id: UUID(), nickname: "나",
                                   isMe: true, state: .pending)
        let partnerDone = TeamConsentMember(id: UUID(), nickname: "팀원",
                                            isMe: false, state: .consented)
        let partnerPending = TeamConsentMember(id: partnerDone.id, nickname: "팀원",
                                               isMe: false, state: .pending)
        let seeded: [ApplicationDetail] = [
            ApplicationDetail(
                summary: summary("21", .received, .consenting, "연남 산책단",
                                 snapshot(days: 2, region: "마포구",
                                          activities: ["카페", "산책"], digest: "demo-digest-21"),
                                 mine: .pending,
                                 consentDeadline: now.addingTimeInterval(20 * 3600)),
                myTeamConsents: [me, partnerDone],
                opponentProgress: .inProgress, reservation: nil),
            ApplicationDetail(
                summary: summary("22", .sent, .applied, "성수 전시회",
                                 snapshot(days: 5, region: "성동구",
                                          activities: ["전시·영화"], digest: "demo-digest-22"),
                                 mine: .consented,
                                 consentDeadline: now.addingTimeInterval(22 * 3600)),
                myTeamConsents: [
                    TeamConsentMember(id: me.id, nickname: me.nickname,
                                      isMe: true, state: .consented),
                    partnerPending,
                ],
                opponentProgress: .inProgress, reservation: nil),
            ApplicationDetail(
                summary: summary("23", .received, .paymentPending, "망원 러닝크루",
                                 snapshot(days: 3, region: "마포구",
                                          activities: ["러닝", "카페"], digest: "demo-digest-23"),
                                 mine: .consented,
                                 paymentDeadline: now.addingTimeInterval(42 * 60)),
                myTeamConsents: [
                    TeamConsentMember(id: me.id, nickname: me.nickname,
                                      isMe: true, state: .consented),
                    partnerDone,
                ],
                opponentProgress: .complete,
                reservation: ReservationProjection(
                    state: .tentative, expiresAt: now.addingTimeInterval(42 * 60))),
            ApplicationDetail(
                summary: summary("24", .sent, .declined, "홍대 밴드부",
                                 snapshot(days: 4, region: "마포구",
                                          activities: ["공연"], digest: "demo-digest-24"),
                                 mine: .consented),
                myTeamConsents: [
                    TeamConsentMember(id: me.id, nickname: me.nickname,
                                      isMe: true, state: .consented),
                    partnerDone,
                ],
                opponentProgress: .ended, reservation: nil),
        ]
        applicationsByTeam[teamId] = seeded
        return seeded
    }

    private func discoveryCards() -> [DiscoveryCard] {
        let now = Date()
        func member(_ suffix: String, _ nickname: String, _ age: Int,
                    _ gender: String, _ intro: String,
                    _ interests: [String], ai: Bool) -> DiscoveryMember {
            DiscoveryMember(
                id: Self.fixedId(suffix), nickname: nickname, age: age,
                genderLabel: gender, intro: intro, interestLabels: interests,
                photos: [
                    DiscoveryPhoto(id: Self.fixedId(suffix + "1"), kind: .real, photoRef: nil),
                ] + (ai ? [DiscoveryPhoto(id: Self.fixedId(suffix + "2"),
                                          kind: .aiGenerated, photoRef: nil)] : []))
        }
        // Teams with a seeded live application (연남/성수/망원) sit
        // later so the first cards are applyable in the demo.
        let teams: [(String, String, [String], String, Double)] = [
            ("한강 피크닉", "돗자리와 보드게임", ["picnic", "boardgame"], "여의도", 2),
            ("을지로 맛집탐험", "노포 투어 중", ["meal", "drinks"], "을지로", 3),
            ("북촌 사진산책", "필름 카메라 들고 걸어요", ["photo", "walk"], "북촌", 3),
            ("연남 산책단", "주말마다 연남동 골목을 걸어요", ["coffee", "walk"], "마포구", 4),
            ("성수 전시회", "전시 보고 커피 마시는 팀", ["culture", "coffee"], "성동구", 5),
            ("망원 러닝크루", "한강 러닝 후 브런치", ["running", "coffee"], "마포구", 6),
            ("홍대 밴드부", "공연 보러 다녀요", ["performance", "drinks"], "마포구", 7),
        ]
        return teams.enumerated().map { index, team in
            DiscoveryCard(
                planId: Self.fixedId("3\(index)"),
                teamName: team.0, teamIntro: team.1,
                members: [
                    member("b\(index)1", "민지\(index + 1)", 22 + index, "여성",
                           "안녕하세요, \(team.0)예요", Self.titles(for: team.2),
                           ai: index == 1),
                    member("b\(index)2", "준호\(index + 1)", 23 + index, "남성",
                           "반갑습니다", Self.titles(for: team.2), ai: false),
                ],
                activityCodes: team.2, activityTitles: Self.titles(for: team.2),
                startsAt: now.addingTimeInterval(team.4 * 24 * 3600),
                endsAt: now.addingTimeInterval(team.4 * 24 * 3600 + 3 * 3600),
                regionLabel: team.3,
                termsPreview: TermsSnapshot(
                    startsAt: now.addingTimeInterval(team.4 * 24 * 3600),
                    endsAt: now.addingTimeInterval(team.4 * 24 * 3600 + 3 * 3600),
                    regionLabel: team.3,
                    activityTitles: Self.titles(for: team.2),
                    depositAmountKRW: 10_000,
                    digest: "demo-terms-\(index)"))
        }
    }

    // MARK: Plan

    func teamPlans(teamId: UUID) async throws -> TeamPlanList {
        await wait()
        progressPartnerApprovals(teamId: teamId)
        let plans = seedPlans(teamId: teamId)
        return TeamPlanList(
            plans: plans,
            publishedCount: plans.filter { $0.status == .published }.count,
            publishedLimit: 3,
            genderOptions: [
                GenderCompositionOption(composition: ["female", "male"],
                                        label: "여성 1명·남성 1명 팀"),
                GenderCompositionOption(composition: ["female", "female"],
                                        label: "여성 2명 팀"),
                GenderCompositionOption(composition: ["male", "male"],
                                        label: "남성 2명 팀"),
            ],
            activitySuggestions: Self.catalog)
    }

    func plan(id: UUID) async throws -> PlanSummary {
        await wait()
        for plans in plansByTeam.values {
            if let plan = plans.first(where: { $0.id == id }) { return plan }
        }
        throw FormationFailure.unavailable
    }

    /// Fixture progression: after my approval, the teammate's
    /// approval lands before the next read, publishing the Plan if
    /// the cap allows. Mirrors both-teammate approval (OD-1).
    private func progressPartnerApprovals(teamId: UUID) {
        guard var plans = plansByTeam[teamId] else { return }
        var published = plans.filter { $0.status == .published }.count
        for index in plans.indices
        where plans[index].publishApproval == .awaitingPartner
            && plans[index].publishRequested
            && plans[index].myPublishApproval == .consented
            && (plans[index].status == .draft || plans[index].status == .paused)
            && published < 3 {
            plans[index].status = .published
            plans[index].publishApproval = .approved
            published += 1
        }
        plansByTeam[teamId] = plans
    }

    func createPlan(teamId: UUID, input: PlanInput,
                    idempotencyKey: UUID) async throws -> PlanSummary {
        await wait()
        if let receipt = planReceipts[idempotencyKey] { return receipt }
        guard input.isSubmittable else { throw FormationFailure.validation }
        var plans = seedPlans(teamId: teamId)
        let created = PlanSummary(
            id: UUID(), teamId: teamId, status: .draft,
            activityCodes: input.activityCodes,
            activityTitles: Self.titles(for: input.activityCodes),
            startsAt: input.startsAt,
            endsAt: input.endsAt, regionLabel: input.anywhere ? "어디서나" : input.regionLabel,
            genderConditionLabel: genderLabel(for: input.genderCompositions),
            genderCompositions: input.genderCompositions, version: 1,
            publishRequested: false,
            publishApproval: .awaitingPartner,
            myPublishApproval: .pending, updatedAt: Date(),
            versionId: UUID(), anywhere: input.anywhere)
        plans.append(created)
        plansByTeam[teamId] = plans
        planReceipts[idempotencyKey] = created
        return created
    }

    func updatePlan(planId: UUID, input: PlanInput, expectedVersion: Int,
                    idempotencyKey: UUID) async throws -> PlanSummary {
        await wait()
        guard input.isSubmittable else { throw FormationFailure.validation }
        for (teamId, plans) in plansByTeam {
            guard let index = plans.firstIndex(where: { $0.id == planId }) else { continue }
            guard plans[index].version == expectedVersion else {
                throw FormationFailure.versionConflict
            }
            if let receipt = planReceipts[idempotencyKey] { return receipt }
            var updated = plans[index]
            updated.activityCodes = input.activityCodes
            updated.activityTitles = Self.titles(for: input.activityCodes)
            updated.startsAt = input.startsAt
            updated.endsAt = input.endsAt
            updated.regionLabel = input.anywhere ? "어디서나" : input.regionLabel
            updated.anywhere = input.anywhere
            updated.genderCompositions = input.genderCompositions
            updated.genderConditionLabel = genderLabel(for: input.genderCompositions)
            updated.myPublishApproval = .pending
            updated.version += 1
            // A condition change is a new version identity; prior
            // publish/approve intents bind to the old one.
            updated.versionId = UUID()
            updated.updatedAt = Date()
            if updated.status == .published {
                // Fixture projection: an edited published Plan leaves
                // discovery until the server re-approves it, and live
                // applications need fresh consent on the new terms.
                updated.status = .paused
                updated.publishApproval = .awaitingPartner
                markReconsent(teamId: teamId)
            }
            plansByTeam[teamId]?[index] = updated
            planReceipts[idempotencyKey] = updated
            return updated
        }
        throw FormationFailure.unavailable
    }

    /// Records MY publication approval. The Plan becomes published
    /// only when both teammates approved (OD-1); until then it
    /// stays unpublished and unexposed.
    func publishPlan(planId: UUID, versionId: UUID,
                     idempotencyKey: UUID) async throws -> PlanSummary {
        await wait()
        if let receipt = planReceipts[idempotencyKey] { return receipt }
        let result = try transition(planId: planId) { plans, index in
            guard plans[index].versionId == versionId else {
                throw FormationFailure.versionConflict
            }
            let published = plans.filter { $0.status == .published }.count
            guard plans[index].status == .published || published < 3 else {
                throw FormationFailure.planLimitReached
            }
            plans[index].myPublishApproval = .consented
            plans[index].publishRequested = true
            if plans[index].publishApproval == .approved
                || plans[index].publishApproval == .notRequired {
                plans[index].status = .published
                plans[index].publishApproval = .approved
            }
        }
        planReceipts[idempotencyKey] = result
        return result
    }

    func approvePlan(planId: UUID, versionId: UUID,
                     idempotencyKey: UUID) async throws -> PlanSummary {
        await wait()
        if let receipt = planReceipts[idempotencyKey] { return receipt }
        let result = try transition(planId: planId) { plans, index in
            guard plans[index].versionId == versionId else {
                throw FormationFailure.versionConflict
            }
            let published = plans.filter { $0.status == .published }.count
            guard plans[index].status == .published || published < 3 else {
                throw FormationFailure.planLimitReached
            }
            plans[index].myPublishApproval = .consented
            // Both approved + publish intent publishes in this TX;
            // approval alone stays awaiting (contract plan_approve).
            if plans[index].publishRequested,
               plans[index].publishApproval == .awaitingPartner {
                plans[index].status = .published
                plans[index].publishApproval = .approved
            }
        }
        planReceipts[idempotencyKey] = result
        return result
    }

    func pausePlan(planId: UUID, idempotencyKey: UUID) async throws -> PlanSummary {
        await wait()
        if let receipt = planReceipts[idempotencyKey] { return receipt }
        let result = try transition(planId: planId) { plans, index in
            guard plans[index].status == .published else {
                throw FormationFailure.invalidState
            }
            plans[index].status = .paused
        }
        planReceipts[idempotencyKey] = result
        return result
    }

    func closePlan(planId: UUID, idempotencyKey: UUID) async throws -> PlanSummary {
        await wait()
        if let receipt = planReceipts[idempotencyKey] { return receipt }
        let result = try transition(planId: planId) { plans, index in
            plans[index].status = .closed
        }
        planReceipts[idempotencyKey] = result
        return result
    }

    private func transition(
        planId: UUID,
        _ change: (inout [PlanSummary], Int) throws -> Void
    ) throws -> PlanSummary {
        for (teamId, plans) in plansByTeam {
            guard let index = plans.firstIndex(where: { $0.id == planId }) else { continue }
            var copy = plans
            try change(&copy, index)
            copy[index].updatedAt = Date()
            plansByTeam[teamId] = copy
            return copy[index]
        }
        throw FormationFailure.unavailable
    }

    private func genderLabel(for compositions: [[String]]) -> String {
        if compositions.isEmpty { return "상대 팀 구성 제한 없음" }
        return compositions.map { composition in
            switch composition.sorted() {
            case ["female", "male"]: "여성 1명·남성 1명 팀"
            case ["female", "female"]: "여성 2명 팀"
            case ["male", "male"]: "남성 2명 팀"
            default: composition.joined(separator: "·")
            }
        }.joined(separator: " 또는 ")
    }

    private func markReconsent(teamId: UUID) {
        guard var applications = applicationsByTeam[teamId] else { return }
        for index in applications.indices
        where applications[index].summary.status.isActive
            && applications[index].summary.status != .paymentPending {
            applications[index].summary.status = .reconsentRequired
            applications[index].summary.myConsentState = .pending
            if applications[index].summary.snapshot != nil {
                applications[index].summary.snapshot?.digest += "-v2"
            }
            applications[index].myTeamConsents = applications[index].myTeamConsents.map {
                var member = $0
                member.state = .pending
                return member
            }
            applications[index].opponentProgress = .inProgress
        }
        applicationsByTeam[teamId] = applications
    }

    // MARK: Discovery

    func discovery(basisPlanId: UUID, filter: DiscoveryFilter,
                   cursor: String?) async throws -> DiscoveryPage {
        await wait()
        // Contract discovery_list has no filter parameters; the
        // client narrows already-loaded cards locally.
        _ = filter
        let cards = discoveryCards()
        let pageSize = 3
        let offset = cursor.flatMap(Int.init) ?? 0
        guard offset < cards.count else {
            return DiscoveryPage(cards: [], nextCursor: nil)
        }
        let page = Array(cards[offset..<min(offset + pageSize, cards.count)])
        let next = offset + pageSize < cards.count ? String(offset + pageSize) : nil
        return DiscoveryPage(cards: page, nextCursor: next)
    }

    // MARK: Application / Consent

    func applications(teamId: UUID) async throws -> [ApplicationSummary] {
        await wait()
        return seedApplications(teamId: teamId).map(\.summary)
    }

    func myApplications() async throws -> [ApplicationSummary] {
        await wait()
        return applicationsByTeam.values.flatMap { $0 }.map(\.summary)
    }

    func application(id: UUID) async throws -> ApplicationDetail {
        await wait()
        for applications in applicationsByTeam.values {
            if let found = applications.first(where: { $0.id == id }) { return found }
        }
        throw FormationFailure.unavailable
    }

    func apply(basisPlanId: UUID, targetPlanId: UUID, termsDigest: String,
               idempotencyKey: UUID) async throws -> ApplicationDetail {
        await wait()
        if let receipt = applicationReceipts[idempotencyKey] { return receipt }
        guard let card = discoveryCards().first(where: { $0.planId == targetPlanId })
        else { throw FormationFailure.unavailable }
        guard card.termsPreview.digest == termsDigest else {
            throw FormationFailure.versionConflict
        }
        // The basis Plan's team owns the new application.
        var ownerTeam: UUID?
        for (teamId, plans) in plansByTeam
        where plans.contains(where: { $0.id == basisPlanId && $0.status == .published }) {
            ownerTeam = teamId
        }
        guard let teamId = ownerTeam else { throw FormationFailure.invalidState }
        var applications = seedApplications(teamId: teamId)
        guard !applications.contains(where: {
            $0.summary.opponentTeamName == card.teamName && $0.summary.status.isActive
        }) else { throw FormationFailure.duplicate }
        let now = Date()
        // Derived Meeting terms: interval intersection (at least 60
        // minutes, OD-5), activity intersection, region of the card.
        let basis = plansByTeam[teamId]?.first { $0.id == basisPlanId }
        let startsAt = max(basis?.startsAt ?? card.startsAt, card.startsAt)
        let endsAt = min(basis?.endsAt ?? card.endsAt, card.endsAt)
        guard endsAt.timeIntervalSince(startsAt) >= 3600 else {
            throw FormationFailure.validation
        }
        let sharedCodes = card.activityCodes.filter {
            basis?.activityCodes.contains($0) ?? false
        }
        let detail = ApplicationDetail(
            summary: ApplicationSummary(
                id: UUID(), direction: .sent, status: .applied,
                opponentTeamName: card.teamName,
                snapshot: TermsSnapshot(
                    startsAt: startsAt, endsAt: endsAt,
                    regionLabel: card.regionLabel,
                    activityTitles: sharedCodes.isEmpty
                        ? (basis?.activityTitles ?? card.activityTitles)
                        : Self.titles(for: sharedCodes),
                    depositAmountKRW: 10_000,
                    digest: "demo-digest-\(targetPlanId.uuidString.prefix(8))"),
                // Applying records the applicant's consent for the
                // shown terms (OD-2); a digest change reopens it.
                myConsentState: .consented,
                consentDeadline: min(now.addingTimeInterval(24 * 3600), startsAt),
                paymentDeadline: nil, updatedAt: now),
            myTeamConsents: [
                TeamConsentMember(id: UUID(), nickname: "나",
                                  isMe: true, state: .consented),
                TeamConsentMember(id: UUID(), nickname: "팀원",
                                  isMe: false, state: .pending),
            ],
            opponentProgress: .inProgress, reservation: nil)
        applications.append(detail)
        applicationsByTeam[teamId] = applications
        applicationReceipts[idempotencyKey] = detail
        return detail
    }

    func consent(applicationId: UUID, digest: String,
                 idempotencyKey: UUID) async throws -> ApplicationDetail {
        await wait()
        if let receipt = applicationReceipts[idempotencyKey] { return receipt }
        let result = try mutateApplication(id: applicationId) { detail in
            guard detail.summary.status.isActive,
                  detail.summary.status != .paymentPending
            else { throw FormationFailure.invalidState }
            guard detail.summary.snapshot?.digest == digest else {
                throw FormationFailure.versionConflict
            }
            detail.summary.myConsentState = .consented
            detail.myTeamConsents = detail.myTeamConsents.map {
                var member = $0
                if member.isMe { member.state = .consented }
                return member
            }
            // Fixture progression: when my team is fully consented
            // and the opponent side completes, the tentative
            // reservation is acquired and payment becomes due. The
            // deadline mirrors the approved cap for display only.
            let myTeamDone = detail.myTeamConsents.allSatisfy { $0.state == .consented }
            if myTeamDone, detail.summary.direction == .received {
                detail.opponentProgress = .complete
            }
            if myTeamDone, detail.opponentProgress == .complete {
                let deadline = min(Date().addingTimeInterval(3600),
                                   detail.summary.snapshot?.startsAt
                                       ?? Date().addingTimeInterval(3600))
                detail.summary.status = .paymentPending
                detail.summary.paymentDeadline = deadline
                detail.reservation = ReservationProjection(state: .tentative,
                                                           expiresAt: deadline)
            } else if detail.summary.status == .applied
                        || detail.summary.status == .reconsentRequired {
                detail.summary.status = .consenting
            }
            detail.summary.updatedAt = Date()
        }
        applicationReceipts[idempotencyKey] = result
        return result
    }

    func decline(applicationId: UUID, idempotencyKey: UUID) async throws -> ApplicationDetail {
        await wait()
        if let receipt = applicationReceipts[idempotencyKey] { return receipt }
        let result = try mutateApplication(id: applicationId) { detail in
            guard detail.summary.status.isActive else {
                throw FormationFailure.invalidState
            }
            detail.summary.status = .declined
            detail.summary.myConsentState = .declined
            detail.opponentProgress = .ended
            detail.reservation = detail.reservation.map {
                ReservationProjection(state: .released, expiresAt: $0.expiresAt)
            }
            detail.summary.updatedAt = Date()
        }
        applicationReceipts[idempotencyKey] = result
        return result
    }

    func withdraw(applicationId: UUID, idempotencyKey: UUID) async throws -> ApplicationDetail {
        await wait()
        if let receipt = applicationReceipts[idempotencyKey] { return receipt }
        let result = try mutateApplication(id: applicationId) { detail in
            guard detail.summary.status.isActive else {
                throw FormationFailure.invalidState
            }
            detail.summary.status = .withdrawn
            detail.opponentProgress = .ended
            detail.reservation = detail.reservation.map {
                ReservationProjection(state: .released, expiresAt: $0.expiresAt)
            }
            detail.summary.updatedAt = Date()
        }
        applicationReceipts[idempotencyKey] = result
        return result
    }

    private func mutateApplication(
        id: UUID, _ change: (inout ApplicationDetail) throws -> Void
    ) throws -> ApplicationDetail {
        for (teamId, applications) in applicationsByTeam {
            guard let index = applications.firstIndex(where: { $0.id == id })
            else { continue }
            var copy = applications
            try change(&copy[index])
            applicationsByTeam[teamId] = copy
            return copy[index]
        }
        throw FormationFailure.unavailable
    }
}
#endif
