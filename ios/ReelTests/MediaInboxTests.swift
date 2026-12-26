import XCTest
@testable import Reel

// S3-E 미디어 캐시/stale 방어와 인박스 모델·스토어 시험.
// 서버 인가 자체는 media-inbox-db.mjs가 검증한다.
final class MediaInboxTests: XCTestCase {
    private func key(_ media: UUID = UUID()) -> AnswerMediaKey {
        AnswerMediaKey(applicationId: UUID(), questionId: UUID(),
                       mediaId: media)
    }

    func testCacheIsPerRelationship() async {
        let cache = AnswerMediaCache()
        let a = key(), b = key()
        let gen = await cache.begin(a)
        let stored = await cache.store(Data([1]), for: a,
                                       generation: gen)
        XCTAssertTrue(stored)
        let hitA = await cache.cached(a)
        let hitB = await cache.cached(b)
        XCTAssertEqual(hitA, Data([1]))
        XCTAssertNil(hitB)
    }

    func testStaleResponseAfterRevokeIsDropped() async {
        let cache = AnswerMediaCache()
        let a = key()
        let gen = await cache.begin(a)
        await cache.revoke(a)
        let stored = await cache.store(Data([1]), for: a,
                                       generation: gen)
        XCTAssertFalse(stored)
        let hit = await cache.cached(a)
        XCTAssertNil(hit)
    }

    func testClearAllDropsEverything() async {
        let cache = AnswerMediaCache()
        let a = key()
        let gen = await cache.begin(a)
        _ = await cache.store(Data([1]), for: a, generation: gen)
        await cache.clearAll()
        let hit = await cache.cached(a)
        XCTAssertNil(hit)
    }

    func testInboxKindRoundTripAndUnknownPreserved() {
        for raw in ["question", "venue", "interest", "after",
                    "payment", "settlement", "group", "reunion",
                    "meeting", "reservation"] {
            XCTAssertEqual(InboxKind(rawValue: raw).rawValue, raw)
        }
        XCTAssertEqual(InboxKind(rawValue: "future_kind"),
                       .unknown("future_kind"))
    }

    func testInboxEventDecodingAndTitles() throws {
        let json = """
        {"events":[{"eventId":"11111111-1111-4111-8111-111111111111",
        "eventType":"question.received","destinationKind":"question",
        "destinationId":"22222222-2222-4222-8222-222222222222",
        "createdAt":"2026-12-27T00:00:00Z","readAt":null}]}
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let result = try decoder.decode(
            InboxListResult.self, from: Data(json.utf8))
        XCTAssertEqual(result.events.count, 1)
        XCTAssertEqual(result.events[0].destinationKind, .question)
        XCTAssertFalse(result.events[0].isRead)
        XCTAssertEqual(result.events[0].title, "질문이 도착했어요")
    }

    @MainActor
    func testInboxStoreMarkReadAndUnreadCount() async {
        struct Stub: InboxService {
            let events: [InboxEvent]
            func list(limit: Int?) async throws -> [InboxEvent] {
                events
            }
            func markRead(eventId: UUID) async throws {}
        }
        let event = InboxEvent(
            eventId: UUID(), eventType: "group.retained",
            destinationKind: .group, destinationId: UUID(),
            createdAt: Date(), readAt: nil)
        let store = InboxStore(service: Stub(events: [event]))
        await store.load()
        XCTAssertEqual(store.unreadCount, 1)
        await store.markRead(event)
        XCTAssertEqual(store.unreadCount, 0)
    }

    @MainActor
    func testMediaStoreUnavailableOnFetchFailure() async {
        struct Failing: AnswerMediaService {
            func reserve(applicationId: UUID, questionId: UUID,
                         idempotencyKey: UUID) async throws
                -> AnswerMediaReservation {
                throw URLError(.badServerResponse)
            }
            func upload(_ key: AnswerMediaKey,
                        pngData: Data) async throws {
                throw URLError(.badServerResponse)
            }
            func fetch(_ key: AnswerMediaKey) async throws -> Data {
                throw URLError(.badServerResponse)
            }
        }
        let store = AnswerMediaStore(service: Failing())
        await store.load(key())
        XCTAssertEqual(store.phase, .unavailable)
        XCTAssertNil(store.data)
    }
}
