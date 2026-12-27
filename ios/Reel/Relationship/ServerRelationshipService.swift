import Foundation

// Server adapter for Sprint 3 S3-B, aligned to the landed
// backend contract:
//
// - meeting_interest_send/withdraw/list,
//   meeting_after_request/decide/list,
//   friendship_chat_send/list, friendship_contact_consent,
//   friendship_end, meeting_report are .025 (PR #131).
//   People are addressed by opponent slot ("a"/"b") and
//   projected back as refs (opponent_a/opponent_b); the
//   Interest/After lists carry no nickname, so nicknames
//   join from meeting_status participants (same precedent
//   as ServerMeetingService). A meeting_status failure
//   degrades to placeholder nicknames, never masks the
//   primary read.
// - friendship_list/friendship_detail/friendship_block/
//   meeting_block_counterpart are .027 (this package).
// - Reuses FormationAPI.meetingRead/meetingMutate as-is:
//   same envelope, journal-key forwarding
//   (p_idempotency_key) and error mapping. No Networking
//   change. INTEREST_NOT_OPEN / AFTER_NOT_ELIGIBLE are not
//   in FormationFailure's mapping and surface as .generic;
//   the views render the window/eligibility copy for that
//   case instead of inventing a server decision.

struct ServerRelationshipService: RelationshipService {
    let api: FormationAPI

    // MARK: Wire DTOs

    private struct MeetingParticipantDTO: Decodable {
        let ref: String
        let nickname: String?
        let attendedAt: Date?
    }
    private struct MeetingStatusDTO: Decodable {
        let applicationId: UUID
        let status: String
        let endsAt: Date
        let participants: [MeetingParticipantDTO]
    }

    private struct InterestDTO: Decodable {
        let interestId: UUID
        let direction: String
        let counterpartRef: String
        let status: String
        let mutual: Bool
        let createdAt: Date
    }
    private struct InterestListDTO: Decodable {
        let interests: [InterestDTO]
    }
    private struct InterestResultDTO: Decodable {
        // Withdraw result carries no interestId.
        let interestId: UUID?
        let recipientRef: String
        let status: String
        let mutual: Bool
    }

    private struct AfterDTO: Decodable {
        let afterRequestId: UUID
        let direction: String
        let counterpartRef: String
        let status: String
        let expiresAt: Date
        let createdAt: Date
    }
    private struct AfterListDTO: Decodable {
        let afterRequests: [AfterDTO]
    }
    private struct AfterRequestResultDTO: Decodable {
        let afterRequestId: UUID
        let recipientRef: String
        let status: String
        let expiresAt: Date
    }
    private struct AfterDecideResultDTO: Decodable {
        let afterRequestId: UUID
        let status: String
        let friendshipId: UUID?
    }

    private struct ContactExchangeDTO: Decodable {
        let myConsent: Bool
        let mutualConsent: Bool
    }
    private struct DirectMessageDTO: Decodable {
        let messageId: UUID
        let senderRef: String
        let body: String?
        let status: String
        let createdAt: Date
    }
    private struct FriendshipDTO: Decodable {
        let friendshipId: UUID
        let counterpartNickname: String?
        let counterpartSlot: String?
        let status: String
        let sourceApplicationId: UUID?
        let createdAt: Date
        let endedAt: Date?
        let contactExchange: ContactExchangeDTO
        let lastMessage: DirectMessageDTO?
    }
    private struct FriendshipListDTO: Decodable {
        let friendships: [FriendshipDTO]
    }
    private struct FriendshipDetailDTO: Decodable {
        let friendship: FriendshipDTO
    }
    private struct DirectChatListDTO: Decodable {
        let messages: [DirectMessageDTO]
        let status: String
        // Absent on the blocked-pair empty projection (.025
        // returns only messages + status there).
        let contactExchange: ContactExchangeDTO?
    }
    private struct DirectChatSendDTO: Decodable {
        let message: DirectMessageDTO
    }
    private struct ContactConsentDTO: Decodable {
        let friendshipId: UUID
        let myConsent: Bool
        let mutualConsent: Bool
    }
    private struct FriendshipEndDTO: Decodable {
        let friendshipId: UUID
        let status: String
    }
    private struct FriendshipBlockDTO: Decodable {
        let friendshipId: UUID
        let status: String
        let blocked: Bool
    }
    private struct MeetingBlockDTO: Decodable {
        let counterpartRef: String
        let blocked: Bool
    }

    // MARK: Request bodies

    private struct ApplicationIdBody: Encodable {
        let p_application_id: String
    }
    private struct SlotBody: Encodable {
        let p_application_id: String
        let p_recipient_slot: String
    }
    private struct AfterDecideBody: Encodable {
        let p_application_id: String
        let p_after_request_id: String
        let p_decision: String
    }
    private struct FriendshipIdBody: Encodable {
        let p_friendship_id: String
    }
    private struct FriendshipListBody: Encodable {
        let p_limit: Int
    }
    private struct DirectChatListBody: Encodable {
        let p_friendship_id: String
        let p_limit: Int
    }
    private struct DirectChatSendBody: Encodable {
        let p_friendship_id: String
        let p_body: String
    }
    private struct BlockSlotBody: Encodable {
        let p_application_id: String
        let p_target_slot: String
    }
    private struct ReportBody: Encodable {
        let p_application_id: String
        let p_target_slot: String
        let p_reason_code: String
        let p_context_kind: FormationNullable<String>
        let p_context_ref_id: FormationNullable<String>
        let p_statement: FormationNullable<String>
    }

    // MARK: Mapping

    private func id(_ value: UUID) -> String {
        value.uuidString.lowercased()
    }

    private func slot(forRef ref: String) -> String? {
        switch ref {
        case "opponent_a": "a"
        case "opponent_b": "b"
        default: nil
        }
    }

    private func nickname(forRef ref: String,
                          in meeting: MeetingStatusDTO?) -> String {
        meeting?.participants.first { $0.ref == ref }?.nickname
            ?? "상대"
    }

    private func meetingStatus(
        applicationId: UUID
    ) async -> MeetingStatusDTO? {
        try? await api.meetingRead(
            "meeting_status",
            ApplicationIdBody(p_application_id: id(applicationId)),
            MeetingStatusDTO.self)
    }

    private func message(_ dto: DirectMessageDTO) -> DirectChatMessage {
        DirectChatMessage(
            id: dto.messageId, isMine: dto.senderRef == "me",
            body: dto.body, status: dto.status,
            createdAt: dto.createdAt)
    }

    private func friendship(_ dto: FriendshipDTO) -> FriendshipSummary {
        FriendshipSummary(
            id: dto.friendshipId,
            counterpartNickname: dto.counterpartNickname,
            counterpartSlot: dto.counterpartSlot,
            status: FriendshipStatus(rawValue: dto.status),
            sourceApplicationId: dto.sourceApplicationId,
            createdAt: dto.createdAt,
            endedAt: dto.endedAt,
            contactExchange: ContactExchangeState(
                myConsent: dto.contactExchange.myConsent,
                mutualConsent: dto.contactExchange.mutualConsent),
            lastMessage: dto.lastMessage.map { message($0) })
    }

    // MARK: Interest (.025)

    func interests(applicationId: UUID) async throws -> [MeetingInterest] {
        let dto = try await api.meetingRead(
            "meeting_interest_list",
            ApplicationIdBody(p_application_id: id(applicationId)),
            InterestListDTO.self)
        let meeting = await meetingStatus(applicationId: applicationId)
        return dto.interests.map {
            MeetingInterest(
                id: $0.interestId,
                direction: InterestDirection(rawValue: $0.direction),
                counterpartRef: $0.counterpartRef,
                counterpartSlot: slot(forRef: $0.counterpartRef),
                counterpartNickname: nickname(
                    forRef: $0.counterpartRef, in: meeting),
                status: InterestStatus(rawValue: $0.status),
                mutual: $0.mutual,
                createdAt: $0.createdAt)
        }
    }

    func sendInterest(applicationId: UUID, recipientSlot: String,
                      idempotencyKey: UUID) async throws -> InterestResult {
        let dto = try await api.meetingMutate(
            "meeting_interest_send",
            SlotBody(p_application_id: id(applicationId),
                     p_recipient_slot: recipientSlot),
            key: idempotencyKey, InterestResultDTO.self)
        return InterestResult(
            interestId: dto.interestId,
            recipientRef: dto.recipientRef,
            status: InterestStatus(rawValue: dto.status),
            mutual: dto.mutual)
    }

    func withdrawInterest(applicationId: UUID, recipientSlot: String,
                          idempotencyKey: UUID) async throws -> InterestResult {
        let dto = try await api.meetingMutate(
            "meeting_interest_withdraw",
            SlotBody(p_application_id: id(applicationId),
                     p_recipient_slot: recipientSlot),
            key: idempotencyKey, InterestResultDTO.self)
        return InterestResult(
            interestId: dto.interestId,
            recipientRef: dto.recipientRef,
            status: InterestStatus(rawValue: dto.status),
            mutual: dto.mutual)
    }

    // MARK: After (.025)

    func afterRequests(applicationId: UUID) async throws -> [AfterRequest] {
        let dto = try await api.meetingRead(
            "meeting_after_list",
            ApplicationIdBody(p_application_id: id(applicationId)),
            AfterListDTO.self)
        let meeting = await meetingStatus(applicationId: applicationId)
        return dto.afterRequests.map {
            AfterRequest(
                id: $0.afterRequestId,
                direction: InterestDirection(rawValue: $0.direction),
                counterpartRef: $0.counterpartRef,
                counterpartSlot: slot(forRef: $0.counterpartRef),
                counterpartNickname: nickname(
                    forRef: $0.counterpartRef, in: meeting),
                status: AfterStatus(rawValue: $0.status),
                expiresAt: $0.expiresAt,
                createdAt: $0.createdAt)
        }
    }

    func requestAfter(applicationId: UUID, recipientSlot: String,
                      idempotencyKey: UUID) async throws -> AfterRequestResult {
        let dto = try await api.meetingMutate(
            "meeting_after_request",
            SlotBody(p_application_id: id(applicationId),
                     p_recipient_slot: recipientSlot),
            key: idempotencyKey, AfterRequestResultDTO.self)
        return AfterRequestResult(
            afterRequestId: dto.afterRequestId,
            recipientRef: dto.recipientRef,
            status: AfterStatus(rawValue: dto.status),
            expiresAt: dto.expiresAt)
    }

    func decideAfter(applicationId: UUID, afterRequestId: UUID,
                     decision: AfterDecision,
                     idempotencyKey: UUID) async throws -> AfterDecideResult {
        let dto = try await api.meetingMutate(
            "meeting_after_decide",
            AfterDecideBody(p_application_id: id(applicationId),
                            p_after_request_id: id(afterRequestId),
                            p_decision: decision.rawValue),
            key: idempotencyKey, AfterDecideResultDTO.self)
        return AfterDecideResult(
            afterRequestId: dto.afterRequestId,
            status: AfterStatus(rawValue: dto.status),
            friendshipId: dto.friendshipId)
    }

    // MARK: Friendship query (.027) + direct chat (.025)

    func friendships() async throws -> [FriendshipSummary] {
        let dto = try await api.meetingRead(
            "friendship_list",
            FriendshipListBody(p_limit: 100),
            FriendshipListDTO.self)
        return dto.friendships.map { friendship($0) }
    }

    func friendship(id friendshipId: UUID) async throws -> FriendshipSummary {
        let dto = try await api.meetingRead(
            "friendship_detail",
            FriendshipIdBody(p_friendship_id: id(friendshipId)),
            FriendshipDetailDTO.self)
        return friendship(dto.friendship)
    }

    func directChat(friendshipId: UUID) async throws -> FriendshipChat {
        // .025 has no cursor: latest page (limit 200 max) in
        // ascending order, same as the group chat adapter.
        let dto = try await api.meetingRead(
            "friendship_chat_list",
            DirectChatListBody(p_friendship_id: id(friendshipId),
                               p_limit: 200),
            DirectChatListDTO.self)
        return FriendshipChat(
            messages: dto.messages.map { message($0) },
            status: FriendshipStatus(rawValue: dto.status),
            contactExchange: ContactExchangeState(
                myConsent: dto.contactExchange?.myConsent ?? false,
                mutualConsent: dto.contactExchange?.mutualConsent
                    ?? false))
    }

    func sendDirectChat(friendshipId: UUID, body: String,
                        idempotencyKey: UUID) async throws -> DirectChatMessage {
        let dto = try await api.meetingMutate(
            "friendship_chat_send",
            DirectChatSendBody(p_friendship_id: id(friendshipId),
                               p_body: body),
            key: idempotencyKey, DirectChatSendDTO.self)
        return message(dto.message)
    }

    func consentContactExchange(
        friendshipId: UUID,
        idempotencyKey: UUID
    ) async throws -> ContactExchangeState {
        let dto = try await api.meetingMutate(
            "friendship_contact_consent",
            FriendshipIdBody(p_friendship_id: id(friendshipId)),
            key: idempotencyKey, ContactConsentDTO.self)
        return ContactExchangeState(
            myConsent: dto.myConsent,
            mutualConsent: dto.mutualConsent)
    }

    func endFriendship(friendshipId: UUID,
                       idempotencyKey: UUID) async throws -> FriendshipStatus {
        let dto = try await api.meetingMutate(
            "friendship_end",
            FriendshipIdBody(p_friendship_id: id(friendshipId)),
            key: idempotencyKey, FriendshipEndDTO.self)
        return FriendshipStatus(rawValue: dto.status)
    }

    // MARK: Block/report linkage (.027 block, .025 report)

    func blockFriendship(
        friendshipId: UUID,
        idempotencyKey: UUID
    ) async throws -> RelationshipBlockResult {
        let dto = try await api.meetingMutate(
            "friendship_block",
            FriendshipIdBody(p_friendship_id: id(friendshipId)),
            key: idempotencyKey, FriendshipBlockDTO.self)
        return RelationshipBlockResult(
            blocked: dto.blocked,
            friendshipStatus: FriendshipStatus(rawValue: dto.status))
    }

    func blockMeetingCounterpart(
        applicationId: UUID, targetSlot: String,
        idempotencyKey: UUID
    ) async throws -> RelationshipBlockResult {
        let dto = try await api.meetingMutate(
            "meeting_block_counterpart",
            BlockSlotBody(p_application_id: id(applicationId),
                          p_target_slot: targetSlot),
            key: idempotencyKey, MeetingBlockDTO.self)
        return RelationshipBlockResult(
            blocked: dto.blocked, friendshipStatus: nil)
    }

    func reportMeetingCounterpart(
        applicationId: UUID, targetSlot: String,
        reason: FormationReportReason, statement: String?,
        idempotencyKey: UUID
    ) async throws -> FormationReport {
        let trimmed = statement?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let dto = try await api.meetingMutate(
            "meeting_report",
            ReportBody(
                p_application_id: id(applicationId),
                p_target_slot: targetSlot,
                p_reason_code: reason.rawValue,
                // Meeting-level context: .025 context kinds do
                // not include direct-chat messages, so a
                // Friendship report anchors to its source
                // Meeting instead of forging a message link.
                p_context_kind: FormationNullable("meeting"),
                p_context_ref_id: FormationNullable(nil),
                p_statement: FormationNullable(
                    trimmed?.isEmpty == true ? nil : trimmed)),
            key: idempotencyKey, FormationReportResult.self)
        return dto.report
    }
}
