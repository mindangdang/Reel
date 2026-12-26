#if DEBUG || REEL_DEMO
import Foundation

// Explicit mock fixture for S3-B screen development.
// Debug/Demo builds only; Release uses
// ServerRelationshipService through the server composition
// root (UnconnectedRelationshipService without a session),
// and the release isolation check must not find this type
// there. Fixture transitions decide no policy: they only
// make every screen state reachable (received interest with
// the sender shown, mutual interest, After request/accept,
// Friendship, direct chat, contact consent, end, block).

actor DemoRelationshipService: RelationshipService {
    private var interestRows: [UUID: [MeetingInterest]] = [:]
    private var afterRows: [UUID: [AfterRequest]] = [:]
    private var friendshipRows: [FriendshipSummary] = []
    private var chatRows: [UUID: [DirectChatMessage]] = [:]
    private var blockedSlots: Set<String> = []

    private func seedInterests(
        _ applicationId: UUID
    ) -> [MeetingInterest] {
        if let existing = interestRows[applicationId] {
            return existing
        }
        // One received interest: the sender is visible
        // immediately, exactly like the .025 projection.
        let seeded = [MeetingInterest(
            id: UUID(), direction: .received,
            counterpartRef: "opponent_a", counterpartSlot: "a",
            counterpartNickname: "지민", status: .sent,
            mutual: false, createdAt: Date())]
        interestRows[applicationId] = seeded
        return seeded
    }

    private func recomputeMutual(_ applicationId: UUID) {
        guard var rows = interestRows[applicationId] else { return }
        for index in rows.indices {
            let slot = rows[index].counterpartSlot
            rows[index].mutual = rows.contains {
                $0.direction == .sent && $0.isActive
                    && $0.counterpartSlot == slot
            } && rows.contains {
                $0.direction == .received && $0.isActive
                    && $0.counterpartSlot == slot
            }
        }
        interestRows[applicationId] = rows
    }

    func interests(
        applicationId: UUID
    ) async throws -> [MeetingInterest] {
        seedInterests(applicationId).filter {
            !blockedSlots.contains(
                "\(applicationId):\($0.counterpartSlot ?? "")")
        }
    }

    func sendInterest(applicationId: UUID, recipientSlot: String,
                      idempotencyKey: UUID) async throws -> InterestResult {
        var rows = seedInterests(applicationId)
        if let index = rows.firstIndex(where: {
            $0.direction == .sent
                && $0.counterpartSlot == recipientSlot
        }) {
            rows[index].status = .sent
        } else {
            rows.append(MeetingInterest(
                id: UUID(), direction: .sent,
                counterpartRef: "opponent_\(recipientSlot)",
                counterpartSlot: recipientSlot,
                counterpartNickname: recipientSlot == "a"
                    ? "지민" : "서연",
                status: .sent, mutual: false, createdAt: Date()))
        }
        interestRows[applicationId] = rows
        recomputeMutual(applicationId)
        let mutual = interestRows[applicationId]?.contains {
            $0.direction == .sent && $0.mutual
                && $0.counterpartSlot == recipientSlot
        } ?? false
        return InterestResult(
            interestId: rows.first {
                $0.direction == .sent
                    && $0.counterpartSlot == recipientSlot
            }?.id,
            recipientRef: "opponent_\(recipientSlot)",
            status: .sent, mutual: mutual)
    }

    func withdrawInterest(applicationId: UUID, recipientSlot: String,
                          idempotencyKey: UUID) async throws -> InterestResult {
        var rows = seedInterests(applicationId)
        for index in rows.indices
        where rows[index].direction == .sent
            && rows[index].counterpartSlot == recipientSlot {
            rows[index].status = .withdrawn
        }
        interestRows[applicationId] = rows
        recomputeMutual(applicationId)
        return InterestResult(
            interestId: nil,
            recipientRef: "opponent_\(recipientSlot)",
            status: .withdrawn, mutual: false)
    }

    func afterRequests(
        applicationId: UUID
    ) async throws -> [AfterRequest] {
        afterRows[applicationId] ?? []
    }

    func requestAfter(applicationId: UUID, recipientSlot: String,
                      idempotencyKey: UUID) async throws -> AfterRequestResult {
        let mutual = seedInterests(applicationId).contains {
            $0.mutual && $0.counterpartSlot == recipientSlot
        }
        guard mutual else { throw FormationFailure.invalidState }
        let request = AfterRequest(
            id: UUID(), direction: .sent,
            counterpartRef: "opponent_\(recipientSlot)",
            counterpartSlot: recipientSlot,
            counterpartNickname: recipientSlot == "a" ? "지민" : "서연",
            status: .requested,
            expiresAt: Date().addingTimeInterval(7 * 24 * 3600),
            createdAt: Date())
        afterRows[applicationId, default: []].append(request)
        return AfterRequestResult(
            afterRequestId: request.id,
            recipientRef: request.counterpartRef,
            status: .requested, expiresAt: request.expiresAt)
    }

    func decideAfter(applicationId: UUID, afterRequestId: UUID,
                     decision: AfterDecision,
                     idempotencyKey: UUID) async throws -> AfterDecideResult {
        guard var rows = afterRows[applicationId],
              let index = rows.firstIndex(where: {
                  $0.id == afterRequestId
              }), rows[index].status.isPending else {
            throw FormationFailure.invalidState
        }
        switch decision {
        case .accept: rows[index].status = .accepted
        case .decline: rows[index].status = .declined
        case .withdraw: rows[index].status = .withdrawn
        }
        afterRows[applicationId] = rows
        var friendshipId: UUID?
        if decision == .accept {
            let summary = FriendshipSummary(
                id: UUID(),
                counterpartNickname: rows[index].counterpartNickname,
                counterpartSlot: rows[index].counterpartSlot,
                status: .active,
                sourceApplicationId: applicationId,
                createdAt: Date(), endedAt: nil,
                contactExchange: ContactExchangeState(
                    myConsent: false, mutualConsent: false),
                lastMessage: nil)
            friendshipRows.append(summary)
            friendshipId = summary.id
        }
        return AfterDecideResult(
            afterRequestId: afterRequestId,
            status: rows[index].status,
            friendshipId: friendshipId)
    }

    func friendships() async throws -> [FriendshipSummary] {
        friendshipRows
    }

    func friendship(id: UUID) async throws -> FriendshipSummary {
        guard let row = friendshipRows.first(where: { $0.id == id })
        else { throw FormationFailure.unavailable }
        return row
    }

    func directChat(friendshipId: UUID) async throws -> FriendshipChat {
        let row = try await friendship(id: friendshipId)
        return FriendshipChat(
            messages: chatRows[friendshipId] ?? [],
            status: row.status,
            contactExchange: row.contactExchange)
    }

    func sendDirectChat(friendshipId: UUID, body: String,
                        idempotencyKey: UUID) async throws -> DirectChatMessage {
        let row = try await friendship(id: friendshipId)
        guard row.isActive else {
            throw FormationFailure.invalidState
        }
        let message = DirectChatMessage(
            id: UUID(), isMine: true, body: body,
            status: "sent", createdAt: Date())
        chatRows[friendshipId, default: []].append(message)
        if let index = friendshipRows.firstIndex(where: {
            $0.id == friendshipId
        }) {
            friendshipRows[index].lastMessage = message
        }
        return message
    }

    func consentContactExchange(
        friendshipId: UUID,
        idempotencyKey: UUID
    ) async throws -> ContactExchangeState {
        guard let index = friendshipRows.firstIndex(where: {
            $0.id == friendshipId
        }), friendshipRows[index].isActive else {
            throw FormationFailure.invalidState
        }
        // Fixture: the counterpart already consented, so my
        // consent completes mutual consent (state only; no
        // contact value is ever shown).
        friendshipRows[index].contactExchange = ContactExchangeState(
            myConsent: true, mutualConsent: true)
        return friendshipRows[index].contactExchange
    }

    func endFriendship(friendshipId: UUID,
                       idempotencyKey: UUID) async throws -> FriendshipStatus {
        guard let index = friendshipRows.firstIndex(where: {
            $0.id == friendshipId
        }) else { throw FormationFailure.unavailable }
        friendshipRows[index].status = .ended
        friendshipRows[index].endedAt = Date()
        friendshipRows[index].contactExchange = ContactExchangeState(
            myConsent: false, mutualConsent: false)
        return .ended
    }

    func blockFriendship(
        friendshipId: UUID,
        idempotencyKey: UUID
    ) async throws -> RelationshipBlockResult {
        _ = try await endFriendship(
            friendshipId: friendshipId,
            idempotencyKey: idempotencyKey)
        friendshipRows.removeAll { $0.id == friendshipId }
        return RelationshipBlockResult(
            blocked: true, friendshipStatus: .ended)
    }

    func blockMeetingCounterpart(
        applicationId: UUID, targetSlot: String,
        idempotencyKey: UUID
    ) async throws -> RelationshipBlockResult {
        blockedSlots.insert("\(applicationId):\(targetSlot)")
        return RelationshipBlockResult(
            blocked: true, friendshipStatus: nil)
    }

    func reportMeetingCounterpart(
        applicationId: UUID, targetSlot: String,
        reason: FormationReportReason, statement: String?,
        idempotencyKey: UUID
    ) async throws -> FormationReport {
        FormationReport(reportId: UUID(), state: .submitted,
                        createdAt: Date())
    }
}
#endif
