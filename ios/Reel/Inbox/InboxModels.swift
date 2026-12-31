import Foundation
import Observation

// S3-E 알림함. 서버 formation_inbox_list가 정본이며 payload는
// eventType·destinationKind·destinationId뿐이다(질문·채팅 본문,
// 연락처, 개인 정보 없음). 모르는 종류는 unknown으로 보존해
// 버리지 않되, 눌러도 이동하지 않는다.

enum InboxKind: Equatable, Hashable, Sendable {
    case invitation, invitationBatch, team
    case plan, application, consent, reservation, meeting
    case question, venue, interest, after
    case payment, settlement, group, reunion
    /// S4-B3 reporter result notice; opens the safety surface.
    case report
    case unknown(String)

    init(rawValue: String) {
        switch rawValue {
        case "invitation": self = .invitation
        case "invitation_batch": self = .invitationBatch
        case "team": self = .team
        case "plan": self = .plan
        case "application": self = .application
        case "consent": self = .consent
        case "reservation": self = .reservation
        case "meeting": self = .meeting
        case "question": self = .question
        case "venue": self = .venue
        case "interest": self = .interest
        case "after": self = .after
        case "payment": self = .payment
        case "settlement": self = .settlement
        case "group": self = .group
        case "reunion": self = .reunion
        case "report": self = .report
        default: self = .unknown(rawValue)
        }
    }

    var rawValue: String {
        switch self {
        case .invitation: "invitation"
        case .invitationBatch: "invitation_batch"
        case .team: "team"
        case .plan: "plan"
        case .application: "application"
        case .consent: "consent"
        case .reservation: "reservation"
        case .meeting: "meeting"
        case .question: "question"
        case .venue: "venue"
        case .interest: "interest"
        case .after: "after"
        case .payment: "payment"
        case .settlement: "settlement"
        case .group: "group"
        case .reunion: "reunion"
        case .report: "report"
        case .unknown(let value): value
        }
    }
}

extension InboxKind: Decodable {
    init(from decoder: Decoder) throws {
        self.init(rawValue: try decoder.singleValueContainer()
            .decode(String.self))
    }
}

struct InboxEvent: Decodable, Equatable, Hashable, Sendable,
    Identifiable {
    let eventId: UUID
    let eventType: String
    let destinationKind: InboxKind
    let destinationId: UUID
    let createdAt: Date
    let readAt: Date?

    var id: UUID { eventId }
    var isRead: Bool { readAt != nil }

    /// 본문 없는 존재·결과 알림 문구. 발신자 신원은 앱 안
    /// 조회로만 확인한다(호감 등).
    var title: String {
        switch eventType {
        case "payment.needed": "결제가 필요해요"
        case "payment.expired": "결제 기한이 지났어요"
        case "payment.failed": "결제에 실패했어요"
        case "meeting.confirmed": "만남이 확정됐어요"
        case "meeting.cancelled": "만남이 취소됐어요"
        case "question.received": "질문이 도착했어요"
        case "answer.received": "답변이 도착했어요"
        case "venue.change_requested": "장소 변경 동의가 필요해요"
        case "venue.changed": "장소가 바뀌었어요"
        case "interest.received": "호감이 도착했어요"
        case "after.requested": "애프터 신청이 도착했어요"
        case "after.decided": "애프터 결과가 도착했어요"
        case "group.retention_opened": "그룹 유지 투표가 열렸어요"
        case "group.retention_vote": "그룹 유지 투표가 진행 중이에요"
        case "group.retained": "그룹이 유지됐어요"
        case "group.dissolved": "그룹이 종료됐어요"
        case "reunion.proposed": "다시 만나기 제안이 도착했어요"
        case "reunion.consent": "다시 만나기 동의가 진행 중이에요"
        case "reunion.consent_complete": "다시 만나기 동의가 모였어요"
        case "reunion.payment_pending": "다시 만나기 결제가 필요해요"
        case "reunion.confirmed": "다시 만나기가 확정됐어요"
        case "reunion.decided": "다시 만나기 결과가 도착했어요"
        case "settlement.updated", "settlement.decided":
            "정산 상태가 바뀌었어요"
        case "dispute.filed": "이의 신청이 접수됐어요"
        case "dispute.resolved": "이의 신청 결과가 도착했어요"
        case "refund.completed": "환불이 완료됐어요"
        case "application.received": "신청이 도착했어요"
        case "application.created": "신청을 보냈어요"
        case "application.decided": "신청 결과가 도착했어요"
        case "application.consent_complete": "전원 동의가 모였어요"
        case "application.reconsent_required": "다시 동의가 필요해요"
        case "formation.delivery.member_push": "팀원으로 초대했어요"
        case "formation.invitation.accepted": "초대를 수락했어요"
        case "formation.invitation.declined": "초대에 답했어요"
        case "formation.invitation.withdrawn": "수락이 취소됐어요"
        case "formation.invitation.not_selected": "이번 초대는 마무리됐어요"
        case "formation.invitation.selected": "팀이 됐어요"
        case "formation.team.disbanded": "팀이 끝났어요"
        case "formation.team.profile_updated": "팀 프로필이 바뀌었어요"
        case "formation.team.condition_saved": "약속 조건이 올라왔어요"
        case "formation.team.condition_approved": "약속 조건이 정해졌어요"
        case "formation.team.condition_rejected": "약속 조건을 다시 정해 주세요"
        case "plan.created": "약속이 만들어졌어요"
        case "plan.publish_requested": "약속 공개 승인이 필요해요"
        case "plan.published": "약속이 공개됐어요"
        case "plan.approved": "팀원이 약속을 승인했어요"
        case "plan.updated": "약속 조건이 바뀌었어요"
        case "plan.paused": "약속 공개가 멈췄어요"
        case "plan.closed": "약속이 마무리됐어요"
        case "reservation.acquired": "임시 예약이 잡혔어요"
        case "safety.report.decided": "신고 처리 결과가 도착했어요"
        default: "새 알림이 있어요"
        }
    }

    var symbol: String {
        switch destinationKind {
        case .question: "questionmark.bubble"
        case .venue: "mappin.and.ellipse"
        case .interest: "heart"
        case .after: "person.2"
        case .payment, .settlement: "creditcard"
        case .group, .reunion: "person.3"
        case .meeting, .reservation: "calendar"
        case .invitation, .invitationBatch: "envelope"
        case .team, .plan, .application, .consent: "person.2"
        case .report: "shield"
        case .unknown: "bell"
        }
    }
}

struct InboxListResult: Decodable, Equatable, Sendable {
    let events: [InboxEvent]
}

/// 통합자가 실제 전송 계층을 주입하는 경계. 공통 내비게이션과
/// FormationHomeStore는 건드리지 않는다.
protocol InboxService: Sendable {
    func list(limit: Int?) async throws -> [InboxEvent]
    func markRead(eventId: UUID) async throws
}

@MainActor
@Observable
final class InboxStore {
    private let service: InboxService
    private(set) var events: [InboxEvent] = []
    private(set) var isLoading = false
    private(set) var loadFailed = false
    private(set) var markReadFailed = false
    /// Events whose mark-read the server has not confirmed;
    /// the banner retry re-sends exactly these instead of
    /// merely reloading the list (review P2).
    private var failedMarkReadIds: Set<UUID> = []
    private var loadGeneration = 0

    init(service: InboxService) { self.service = service }

    var unreadCount: Int { events.filter { !$0.isRead }.count }

    func load() async {
        loadGeneration += 1
        let generation = loadGeneration
        isLoading = true
        loadFailed = false
        do {
            let fetched = try await service.list(limit: 100)
            guard generation == loadGeneration else { return }
            // Read state is monotonic: a markRead confirmed
            // while this load was in flight must not be undone
            // by the older server snapshot.
            let localReadAt: [UUID: Date] = Dictionary(
                uniqueKeysWithValues: events.compactMap { event in
                    event.readAt.map { (event.eventId, $0) }
                })
            events = fetched.map { event in
                guard event.readAt == nil,
                      let readAt = localReadAt[event.eventId]
                else { return event }
                return InboxEvent(
                    eventId: event.eventId, eventType: event.eventType,
                    destinationKind: event.destinationKind,
                    destinationId: event.destinationId,
                    createdAt: event.createdAt, readAt: readAt)
            }
            // A reload that shows a failed event read on the
            // server clears its failure; one that still shows
            // it unread keeps the banner truthful.
            failedMarkReadIds = failedMarkReadIds.filter { id in
                events.first { $0.eventId == id }?.isRead != true
            }
            markReadFailed = !failedMarkReadIds.isEmpty
        } catch {
            guard generation == loadGeneration else { return }
            loadFailed = true
        }
        isLoading = false
    }

    /// Returns whether the server confirmed the read, so the
    /// caller can mirror it (unread badge) only on success.
    @discardableResult
    func markRead(_ event: InboxEvent) async -> Bool {
        guard !event.isRead else { return true }
        do {
            try await service.markRead(eventId: event.eventId)
            failedMarkReadIds.remove(event.eventId)
            markReadFailed = !failedMarkReadIds.isEmpty
            // Apply onto the current list even if a load
            // landed meanwhile: read state is monotonic, so a
            // confirmed read is never dropped.
            if let index = events.firstIndex(where: {
                $0.eventId == event.eventId
            }) {
                let old = events[index]
                events[index] = InboxEvent(
                    eventId: old.eventId, eventType: old.eventType,
                    destinationKind: old.destinationKind,
                    destinationId: old.destinationId,
                    createdAt: old.createdAt, readAt: Date())
            }
            return true
        } catch {
            // 서버가 정본이다. 실패하면 읽지 않은 상태로 두고
            // 실패를 표시한다.
            failedMarkReadIds.insert(event.eventId)
            markReadFailed = true
            return false
        }
    }

    /// Banner retry for mark-read failures: re-send the
    /// unconfirmed reads, then reload so the list and the
    /// banner both reflect the server state.
    func retryMarkRead() async {
        for id in Array(failedMarkReadIds) {
            if let event = events.first(where: {
                $0.eventId == id
            }), !event.isRead {
                _ = await markRead(event)
            } else {
                failedMarkReadIds.remove(id)
            }
        }
        markReadFailed = !failedMarkReadIds.isEmpty
        await load()
    }
}
