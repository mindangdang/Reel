import Foundation

// Server adapter for Sprint 1 Plan/Discovery/Application/Consent/
// Reservation, implementing the confirmed contract in handoff 13
// (B-2 .018, B-3 .019, D-1 .020, D-2 .021).
//
// - Every write forwards the journal idempotency key unchanged as
//   `p_idempotency_key`; unknown outcomes keep the same key.
// - Server projections are authoritative: publication approval,
//   consent progress, eligibility, deadlines. The client never
//   derives state from its own clock.
// - Opponent individual consent and accountId are unrepresentable:
//   opponent members carry only the opaque slot.
// - Photos come only through the re-authorizing profile-photo
//   Edge; withdrawn photos stop immediately (Decision 9).

struct ServerPlanService: PlanService {
    let api: FormationAPI

    // MARK: Wire DTOs

    private struct PlanDTO: Decodable {
        struct Version: Decodable {
            let versionId: UUID
            let versionNo: Int
            let activityCodes: [String]
            let startsAt: Date
            let endsAt: Date
            let regionCode: String?
            let anywhere: Bool
            let genderCondition: GenderCondition?
            let digest: String
        }
        struct GenderCondition: Decodable {
            let allowedCompositions: [[String]]
        }
        struct Approval: Decodable {
            let accountId: UUID
            let approved: Bool
            let isMe: Bool
        }
        let planId: UUID
        let teamId: UUID
        let status: String
        let publicationState: String
        let revision: Int
        let publishRequestedBy: UUID?
        let version: Version
        let approvals: [Approval]
        let publishedAt: Date?
        let expiresAt: Date?
    }

    private struct PlanListDTO: Decodable { let plans: [PlanDTO] }

    private struct PhotoDTO: Decodable {
        let photoId: UUID
        let photoKind: String
        let sortOrder: Int
    }

    private struct MemberDTO: Decodable {
        let nickname: String
        let verifiedAge: Int?
        let verifiedGender: String?
        let interestIds: [String]?
        let photos: [PhotoDTO]
    }

    private struct TermsDTO: Decodable {
        let meetingStartsAt: Date
        let meetingEndsAt: Date
        let regionCode: String?
        let activityCodes: [String]
        let termsDigest: String
    }

    private struct DiscoveryDTO: Decodable {
        struct Card: Decodable {
            let planId: UUID
            let planVersionId: UUID
            let teamId: UUID
            let activityCodes: [String]
            let startsAt: Date
            let endsAt: Date
            let regionCode: String?
            let anywhere: Bool
            let teamIntro: String?
            let members: [MemberDTO]
            let termsPreview: TermsDTO
        }
        struct Eligibility: Decodable {
            let eligible: Bool
            let myReasons: [String]
            let teammateEligible: Bool
            let basisReasons: [String]
        }
        let cards: [Card]
        let nextCursor: String?
        let eligibility: Eligibility?
    }

    private struct ApplicationDTO: Decodable {
        struct ConsentRow: Decodable {
            let accountId: UUID
            let isMe: Bool
            let decision: String?
        }
        struct OpponentMember: Decodable {
            let slot: String
            let nickname: String
            let verifiedAge: Int?
            let verifiedGender: String?
            let photos: [PhotoDTO]
        }
        struct Reservation: Decodable {
            let state: String
            let acquiredAt: Date?
            let paymentDeadline: Date?
        }
        let applicationId: UUID
        let direction: String
        let status: String
        let projectionStatus: String
        let myPlanId: UUID
        // Ended/blocked projections (.022 P2-2) null these fields;
        // consentDeadline/reservation were already optional.
        let opponentPlanId: UUID?
        let terms: TermsDTO?
        let consentDeadline: Date?
        let myTeamConsent: [ConsentRow]
        let opponentMembers: [OpponentMember]
        let opponentConsent: String?
        let reservation: Reservation?
        let revision: Int
        let createdAt: Date
    }

    private struct ApplicationListDTO: Decodable {
        let applications: [ApplicationDTO]
    }

    // MARK: Request bodies (explicit nulls where the contract
    // distinguishes unset from absent)

    private struct GenderConditionBody: Encodable {
        let allowedCompositions: [[String]]
    }

    private struct PlanWriteBody: Encodable {
        let p_team_id: String?
        let p_plan_id: String?
        let p_expected_revision: Int?
        let p_activity_codes: [String]
        let p_starts_at: String
        let p_ends_at: String
        let p_region_code: FormationNullable<String>
        let p_anywhere: Bool
        let p_gender_condition: FormationNullable<GenderConditionBody>

        enum CodingKeys: String, CodingKey {
            case p_team_id, p_plan_id, p_expected_revision, p_activity_codes
            case p_starts_at, p_ends_at, p_region_code, p_anywhere
            case p_gender_condition
        }
        func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encodeIfPresent(p_team_id, forKey: .p_team_id)
            try container.encodeIfPresent(p_plan_id, forKey: .p_plan_id)
            try container.encodeIfPresent(p_expected_revision, forKey: .p_expected_revision)
            try container.encode(p_activity_codes, forKey: .p_activity_codes)
            try container.encode(p_starts_at, forKey: .p_starts_at)
            try container.encode(p_ends_at, forKey: .p_ends_at)
            try container.encode(p_region_code, forKey: .p_region_code)
            try container.encode(p_anywhere, forKey: .p_anywhere)
            try container.encode(p_gender_condition, forKey: .p_gender_condition)
        }
    }

    private struct PlanIdBody: Encodable { let p_plan_id: String }
    private struct TeamIdBody: Encodable { let p_team_id: String }
    private struct PlanVersionBody: Encodable {
        let p_plan_id: String
        let p_version_id: String
    }
    private struct DiscoveryBody: Encodable {
        struct Filter: Encodable {
            let activityCodes: [String]
            let regionCodes: [String]
        }
        let p_basis_plan_id: String
        let p_cursor: FormationNullable<String>
        let p_limit: Int
        let p_filter: FormationNullable<Filter>
    }
    private struct ApplyBody: Encodable {
        let p_my_plan_id: String
        let p_opponent_plan_id: String
        let p_terms_digest: String
    }
    private struct DecideBody: Encodable {
        let p_application_id: String
        let p_decision: String
        let p_terms_digest: FormationNullable<String>
    }
    private struct ApplicationIdBody: Encodable { let p_application_id: String }
    private struct DirectionBody: Encodable { let p_direction: String }

    // MARK: Mapping

    private static func iso(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = TimeZone(identifier: "Asia/Seoul")
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }

    private func planSummary(_ dto: PlanDTO) -> PlanSummary {
        let compositions = dto.version.genderCondition?.allowedCompositions ?? []
        let myApproval = dto.approvals.first { $0.isMe }?.approved ?? false
        let allApproved = !dto.approvals.isEmpty
            && dto.approvals.allSatisfy { $0.approved }
        let approval: PlanPublishApproval = switch dto.publicationState {
        case "published": .approved
        case "awaiting_teammate_approval": .awaitingPartner
        default: allApproved ? .approved : .awaitingPartner
        }
        return PlanSummary(
            id: dto.planId, teamId: dto.teamId,
            status: PlanStatus(rawValue: dto.status),
            activityCodes: dto.version.activityCodes,
            activityTitles: dto.version.activityCodes.map(PlanCatalog.title(for:)),
            startsAt: dto.version.startsAt, endsAt: dto.version.endsAt,
            regionLabel: dto.version.anywhere
                ? "어디서나" : (dto.version.regionCode ?? ""),
            genderConditionLabel: PlanCatalog.genderLabel(for: compositions),
            genderCompositions: compositions,
            version: dto.revision,
            publishRequested: dto.publishRequestedBy != nil,
            publishApproval: approval,
            myPublishApproval: myApproval ? .consented : .pending,
            updatedAt: dto.publishedAt ?? dto.version.startsAt,
            versionId: dto.version.versionId,
            anywhere: dto.version.anywhere)
    }

    private func photoKind(_ raw: String) -> DiscoveryPhotoKind {
        switch raw {
        case "REAL": .real
        case "AI_GENERATED": .aiGenerated
        default: .unknown(raw)
        }
    }

    private func genderLabel(_ raw: String?) -> String? {
        switch raw {
        case "female": "여성"
        case "male": "남성"
        case .some(let other): other
        case nil: nil
        }
    }

    private func consentState(_ decision: String?) -> MyConsentState {
        switch decision {
        case "consent": .consented
        case "decline": .declined
        default: .pending
        }
    }

    private func photo(_ dto: PhotoDTO) -> DiscoveryPhoto {
        DiscoveryPhoto(id: dto.photoId, kind: photoKind(dto.photoKind),
                       photoRef: dto.photoId)
    }

    private func member(_ dto: MemberDTO, index: Int) -> DiscoveryMember {
        DiscoveryMember(
            // Relation-scoped identity only; the server never sends
            // opponent accountId. Index keeps rows stable per card.
            id: UUID(uuidString: "00000000-0000-4000-8000-\(String(format: "%012d", index))")
                ?? UUID(),
            nickname: dto.nickname,
            age: dto.verifiedAge,
            genderLabel: genderLabel(dto.verifiedGender),
            intro: nil,
            interestLabels: dto.interestIds ?? [],
            photos: dto.photos.sorted { $0.sortOrder < $1.sortOrder }.map(photo))
    }

    private func terms(_ dto: TermsDTO) -> TermsSnapshot {
        TermsSnapshot(
            startsAt: dto.meetingStartsAt, endsAt: dto.meetingEndsAt,
            regionLabel: dto.regionCode ?? "어디서나",
            activityTitles: dto.activityCodes.map(PlanCatalog.title(for:)),
            depositAmountKRW: 10_000,
            digest: dto.termsDigest)
    }

    private func applicationDetail(_ dto: ApplicationDTO) -> ApplicationDetail {
        let myDecision = dto.myTeamConsent.first { $0.isMe }?.decision
        let summary = ApplicationSummary(
            id: dto.applicationId,
            direction: dto.direction == "incoming" ? .received : .sent,
            status: ApplicationStatus(rawValue: dto.status),
            opponentTeamName: dto.opponentMembers
                .map(\.nickname).joined(separator: " · "),
            snapshot: dto.terms.map(terms),
            myConsentState: consentState(myDecision),
            consentDeadline: dto.consentDeadline,
            paymentDeadline: dto.reservation?.paymentDeadline,
            updatedAt: dto.createdAt)
        let progress: OpponentConsentProgress =
            if dto.opponentConsent == "complete" { .complete }
            else {
                switch dto.projectionStatus {
                case "payment_pending": .complete
                case "ended": .ended
                case "consent_in_progress": .inProgress
                default: .unknown(dto.projectionStatus)
                }
            }
        return ApplicationDetail(
            summary: summary,
            myTeamConsents: dto.myTeamConsent.map { row in
                TeamConsentMember(
                    id: row.accountId,
                    nickname: row.isMe ? "나" : "팀원",
                    isMe: row.isMe,
                    state: consentState(row.decision))
            },
            opponentProgress: progress,
            reservation: dto.reservation.map {
                ReservationProjection(
                    state: ReservationState(rawValue: $0.state),
                    expiresAt: $0.paymentDeadline)
            },
            opponentMembers: dto.opponentMembers.enumerated().map { index, member in
                DiscoveryMember(
                    id: UUID(uuidString: "00000000-0000-4000-8000-\(String(format: "%012d", index))")
                        ?? UUID(),
                    nickname: member.nickname,
                    age: member.verifiedAge,
                    genderLabel: genderLabel(member.verifiedGender),
                    intro: nil, interestLabels: [],
                    photos: member.photos.sorted { $0.sortOrder < $1.sortOrder }.map(photo),
                    slot: member.slot)
            },
            myPlanId: dto.myPlanId,
            opponentPlanId: dto.opponentPlanId)
    }

    private func writeBody(teamId: UUID?, planId: UUID?,
                           expectedRevision: Int?,
                           input: PlanInput) -> PlanWriteBody {
        PlanWriteBody(
            p_team_id: teamId?.uuidString.lowercased(),
            p_plan_id: planId?.uuidString.lowercased(),
            p_expected_revision: expectedRevision,
            p_activity_codes: input.activityCodes,
            p_starts_at: Self.iso(input.startsAt),
            p_ends_at: Self.iso(input.endsAt),
            p_region_code: FormationNullable(input.anywhere ? nil : input.regionLabel),
            p_anywhere: input.anywhere,
            p_gender_condition: FormationNullable(
                input.genderCompositions.isEmpty
                    ? nil
                    : GenderConditionBody(
                        allowedCompositions: input.genderCompositions)))
    }

    // MARK: Plan

    func teamPlans(teamId: UUID) async throws -> TeamPlanList {
        let dto = try await api.planRead(
            "plan_list_mine",
            TeamIdBody(p_team_id: teamId.uuidString.lowercased()),
            PlanListDTO.self)
        let plans = dto.plans.map(planSummary)
        return TeamPlanList(
            plans: plans,
            publishedCount: plans.filter { $0.status == .published }.count,
            publishedLimit: 3,
            genderOptions: PlanCatalog.genderOptions,
            activitySuggestions: PlanCatalog.activities)
    }

    func plan(id: UUID) async throws -> PlanSummary {
        let dto = try await api.planRead(
            "plan_get",
            PlanIdBody(p_plan_id: id.uuidString.lowercased()),
            PlanDTO.self)
        return planSummary(dto)
    }

    func createPlan(teamId: UUID, input: PlanInput,
                    idempotencyKey: UUID) async throws -> PlanSummary {
        let dto = try await api.planMutate(
            "plan_create",
            writeBody(teamId: teamId, planId: nil,
                      expectedRevision: nil, input: input),
            key: idempotencyKey, PlanDTO.self)
        return planSummary(dto)
    }

    func updatePlan(planId: UUID, input: PlanInput, expectedVersion: Int,
                    idempotencyKey: UUID) async throws -> PlanSummary {
        let dto = try await api.planMutate(
            "plan_update",
            writeBody(teamId: nil, planId: planId,
                      expectedRevision: expectedVersion, input: input),
            key: idempotencyKey, PlanDTO.self)
        return planSummary(dto)
    }

    /// Publish/approve bind to the version the user actually saw
    /// (AUD-S1-01/02): the displayed `versionId` is forwarded
    /// unchanged and never re-fetched, so a teammate's intervening
    /// edit surfaces as PT409 instead of being silently approved.
    /// The journal key is forwarded unchanged, so an
    /// unknown-outcome retry replays the identical intent.
    func publishPlan(planId: UUID, versionId: UUID,
                     idempotencyKey: UUID) async throws -> PlanSummary {
        let dto = try await api.planMutate(
            "plan_publish",
            PlanVersionBody(p_plan_id: planId.uuidString.lowercased(),
                            p_version_id: versionId.uuidString.lowercased()),
            key: idempotencyKey, PlanDTO.self)
        return planSummary(dto)
    }

    func approvePlan(planId: UUID, versionId: UUID,
                     idempotencyKey: UUID) async throws -> PlanSummary {
        let dto = try await api.planMutate(
            "plan_approve",
            PlanVersionBody(p_plan_id: planId.uuidString.lowercased(),
                            p_version_id: versionId.uuidString.lowercased()),
            key: idempotencyKey, PlanDTO.self)
        return planSummary(dto)
    }

    func pausePlan(planId: UUID, idempotencyKey: UUID) async throws -> PlanSummary {
        let dto = try await api.planMutate(
            "plan_pause",
            PlanIdBody(p_plan_id: planId.uuidString.lowercased()),
            key: idempotencyKey, PlanDTO.self)
        return planSummary(dto)
    }

    func closePlan(planId: UUID, idempotencyKey: UUID) async throws -> PlanSummary {
        let dto = try await api.planMutate(
            "plan_close",
            PlanIdBody(p_plan_id: planId.uuidString.lowercased()),
            key: idempotencyKey, PlanDTO.self)
        return planSummary(dto)
    }

    // MARK: Discovery

    func discovery(basisPlanId: UUID, filter: DiscoveryFilter,
                   cursor: String?) async throws -> DiscoveryPage {
        let serverFilter: DiscoveryBody.Filter? =
            (filter.activityCode == nil && filter.regionLabel == nil)
            ? nil
            : DiscoveryBody.Filter(
                activityCodes: filter.activityCode.map { [$0] } ?? [],
                regionCodes: filter.regionLabel.map { [$0] } ?? [])
        func fetch(cursor: String?) async throws -> DiscoveryDTO {
            try await api.planRead(
                "discovery_list",
                DiscoveryBody(
                    p_basis_plan_id: basisPlanId.uuidString.lowercased(),
                    p_cursor: FormationNullable(cursor),
                    p_limit: 20,
                    p_filter: FormationNullable(serverFilter)),
                DiscoveryDTO.self)
        }
        let dto: DiscoveryDTO
        var restartedEpoch = false
        do {
            dto = try await fetch(cursor: cursor)
        } catch {
            // A cursor bound to a changed basis/filter (or tampered)
            // is PT422: drop it and restart the epoch once. A
            // genuinely invalid filter fails again and surfaces.
            // The restart is signalled to the store, which replaces
            // loaded cards instead of appending a first page onto
            // a stale epoch.
            guard cursor != nil,
                  FormationFailure(error) == .validation else { throw error }
            dto = try await fetch(cursor: nil)
            restartedEpoch = true
        }
        return DiscoveryPage(
            cards: dto.cards.map { card in
                DiscoveryCard(
                    planId: card.planId,
                    teamName: card.members.map(\.nickname)
                        .joined(separator: " · "),
                    teamIntro: card.teamIntro,
                    members: card.members.enumerated().map {
                        member($0.element, index: $0.offset)
                    },
                    activityCodes: card.activityCodes,
                    activityTitles: card.activityCodes.map(PlanCatalog.title(for:)),
                    startsAt: card.startsAt, endsAt: card.endsAt,
                    regionLabel: card.anywhere
                        ? "어디서나" : (card.regionCode ?? ""),
                    termsPreview: terms(card.termsPreview),
                    anywhere: card.anywhere)
            },
            nextCursor: dto.nextCursor,
            eligibility: dto.eligibility.map {
                DiscoveryEligibility(
                    eligible: $0.eligible, myReasons: $0.myReasons,
                    teammateEligible: $0.teammateEligible,
                    basisReasons: $0.basisReasons)
            },
            restartedEpoch: restartedEpoch)
    }

    // MARK: Application

    func applications(teamId: UUID) async throws -> [ApplicationSummary] {
        // The server lists by direction for all my teams; scope to
        // this team's Plans so the team screen stays exact.
        async let outgoing = api.planRead(
            "application_list_mine",
            DirectionBody(p_direction: "outgoing"),
            ApplicationListDTO.self)
        async let incoming = api.planRead(
            "application_list_mine",
            DirectionBody(p_direction: "incoming"),
            ApplicationListDTO.self)
        async let plans = api.planRead(
            "plan_list_mine",
            TeamIdBody(p_team_id: teamId.uuidString.lowercased()),
            PlanListDTO.self)
        let teamPlanIds = Set(try await plans.plans.map(\.planId))
        let all = try await outgoing.applications + incoming.applications
        return all
            .filter { teamPlanIds.contains($0.myPlanId) }
            .sorted { $0.createdAt > $1.createdAt }
            .map { applicationDetail($0).summary }
    }

    func myApplications() async throws -> [ApplicationSummary] {
        async let outgoing = api.planRead(
            "application_list_mine",
            DirectionBody(p_direction: "outgoing"),
            ApplicationListDTO.self)
        async let incoming = api.planRead(
            "application_list_mine",
            DirectionBody(p_direction: "incoming"),
            ApplicationListDTO.self)
        let all = try await outgoing.applications + incoming.applications
        return all
            .sorted { $0.createdAt > $1.createdAt }
            .map { applicationDetail($0).summary }
    }

    func application(id: UUID) async throws -> ApplicationDetail {
        let dto = try await api.planRead(
            "application_get",
            ApplicationIdBody(p_application_id: id.uuidString.lowercased()),
            ApplicationDTO.self)
        return applicationDetail(dto)
    }

    func apply(basisPlanId: UUID, targetPlanId: UUID, termsDigest: String,
               idempotencyKey: UUID) async throws -> ApplicationDetail {
        let dto = try await api.planMutate(
            "application_create",
            ApplyBody(p_my_plan_id: basisPlanId.uuidString.lowercased(),
                      p_opponent_plan_id: targetPlanId.uuidString.lowercased(),
                      p_terms_digest: termsDigest),
            key: idempotencyKey, ApplicationDTO.self)
        return applicationDetail(dto)
    }

    func consent(applicationId: UUID, digest: String,
                 idempotencyKey: UUID) async throws -> ApplicationDetail {
        let dto = try await api.planMutate(
            "application_consent_decide",
            DecideBody(p_application_id: applicationId.uuidString.lowercased(),
                       p_decision: "consent",
                       p_terms_digest: FormationNullable(digest)),
            key: idempotencyKey, ApplicationDTO.self)
        return applicationDetail(dto)
    }

    func decline(applicationId: UUID, idempotencyKey: UUID) async throws -> ApplicationDetail {
        // Decline is a terminal act; the contract does not force a
        // digest, so none is sent.
        let dto = try await api.planMutate(
            "application_consent_decide",
            DecideBody(p_application_id: applicationId.uuidString.lowercased(),
                       p_decision: "decline",
                       p_terms_digest: FormationNullable<String>(nil)),
            key: idempotencyKey, ApplicationDTO.self)
        return applicationDetail(dto)
    }

    func withdraw(applicationId: UUID, idempotencyKey: UUID) async throws -> ApplicationDetail {
        let dto = try await api.planMutate(
            "application_withdraw",
            ApplicationIdBody(p_application_id: applicationId.uuidString.lowercased()),
            key: idempotencyKey, ApplicationDTO.self)
        return applicationDetail(dto)
    }

    // MARK: Application safety

    private struct BlockOpponentBody: Encodable {
        let p_application_id: String
        let p_slot: String
    }

    private struct ReportOpponentBody: Encodable {
        let p_application_id: String
        let p_slot: String
        let p_reason_code: String
        let p_statement: FormationNullable<String>
    }

    // The underlying safety RPC also returns a user reference. Only the
    // directional state is needed by the application surface.
    private struct BlockProjection: Decodable {
        struct Block: Decodable { let state: BlockState }
        let block: Block
    }

    func blockOpponent(applicationId: UUID, slot: ApplicationOpponentSlot,
                       idempotencyKey: UUID) async throws -> BlockState {
        let result = try await api.planMutate(
            "application_safety_block",
            BlockOpponentBody(p_application_id: applicationId.uuidString.lowercased(),
                              p_slot: slot.rawValue),
            key: idempotencyKey, BlockProjection.self)
        if case .unknown = result.block.state { throw FoundationAPIError.invalidResponse }
        return result.block.state
    }

    func reportOpponent(applicationId: UUID, slot: ApplicationOpponentSlot,
                        reason: FormationReportReason, statement: String?,
                        idempotencyKey: UUID) async throws {
        let result = try await api.planMutate(
            "application_safety_report",
            ReportOpponentBody(p_application_id: applicationId.uuidString.lowercased(),
                               p_slot: slot.rawValue, p_reason_code: reason.rawValue,
                               p_statement: FormationNullable(statement)),
            key: idempotencyKey, FormationReportResult.self)
        if case .unknown = result.report.state { throw FoundationAPIError.invalidResponse }
    }

    // MARK: Photos

    func photoData(photoId: UUID, basisPlanId: UUID?,
                   opponentPlanId: UUID?,
                   applicationId: UUID?) async throws -> Data {
        var items = [URLQueryItem(name: "photoId",
                                  value: photoId.uuidString.lowercased())]
        if let applicationId {
            items.append(URLQueryItem(
                name: "applicationId",
                value: applicationId.uuidString.lowercased()))
        } else if let basisPlanId, let opponentPlanId {
            items.append(URLQueryItem(
                name: "basisPlanId",
                value: basisPlanId.uuidString.lowercased()))
            items.append(URLQueryItem(
                name: "opponentPlanId",
                value: opponentPlanId.uuidString.lowercased()))
        } else {
            throw FormationFailure.generic
        }
        let (data, _) = try await api.planPhoto(queryItems: items)
        return data
    }
}
