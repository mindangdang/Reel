import XCTest
@testable import Reel

// S3-E 미디어 캐시/stale 방어와 인박스 모델·스토어 시험.
// 서버 인가 자체는 media-inbox-db.mjs가 검증한다.
@MainActor
final class MediaInboxTests: XCTestCase {
    private func key(_ media: UUID = UUID()) -> AnswerMediaKey {
        AnswerMediaKey(applicationId: UUID(), questionId: UUID(),
                       mediaId: media)
    }

    func testCacheIsPerRelationship() async {
        let cache = AnswerMediaCache()
        let a = key(), b = key()
        let gen = cache.begin(a)
        let stored = cache.store(Data([1]), for: a,
                                       token: gen)
        XCTAssertTrue(stored)
        let hitA = cache.cached(a)
        let hitB = cache.cached(b)
        XCTAssertEqual(hitA, Data([1]))
        XCTAssertNil(hitB)
    }

    func testStaleResponseAfterRevokeIsDropped() async {
        let cache = AnswerMediaCache()
        let a = key()
        let gen = cache.begin(a)
        cache.revoke(a)
        let stored = cache.store(Data([1]), for: a,
                                       token: gen)
        XCTAssertFalse(stored)
        let hit = cache.cached(a)
        XCTAssertNil(hit)
    }

    func testClearAllDropsEverything() async {
        let cache = AnswerMediaCache()
        let a = key()
        let gen = cache.begin(a)
        _ = cache.store(Data([1]), for: a, token: gen)
        cache.clearAll()
        let hit = cache.cached(a)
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

    func testInboxRetryConfirmsBadgeAndForgetsRemovedEvents() async {
        actor Stub: InboxService {
            var events: [InboxEvent]
            var fails = true
            init(_ events: [InboxEvent]) { self.events = events }
            func list(limit: Int?) async throws -> [InboxEvent] { events }
            func markRead(eventId: UUID) async throws {
                if fails { throw URLError(.notConnectedToInternet) }
            }
            func recover(removing id: UUID) {
                fails = false
                events.removeAll { $0.eventId == id }
            }
        }
        let events = (0..<2).map { _ in
            InboxEvent(eventId: UUID(), eventType: "group.retained",
                       destinationKind: .group, destinationId: UUID(), createdAt: Date(), readAt: nil)
        }
        let service = Stub(events)
        let store = InboxStore(service: service)
        await store.load()
        for event in events { await store.markRead(event) }
        XCTAssertTrue(store.markReadFailed)
        await service.recover(removing: events[1].eventId)
        await store.load()
        var confirmed: [UUID] = []
        await store.retryMarkRead { confirmed.append($0.eventId) }
        XCTAssertEqual(confirmed, [events[0].eventId])
        XCTAssertFalse(store.markReadFailed)
        XCTAssertEqual(store.unreadCount, 0)
    }

    private actor MediaService: AnswerMediaService {
        private var pending: [CheckedContinuation<Data, Error>] = []
        private var waiting: CheckedContinuation<Void, Never>?
        private var expectedCount = 0

        func reserve(applicationId: UUID, questionId: UUID,
                     idempotencyKey: UUID) async throws -> AnswerMediaReservation {
            throw URLError(.badServerResponse)
        }

        func upload(_ key: AnswerMediaKey, pngData: Data) async throws {
            throw URLError(.badServerResponse)
        }

        func fetch(_ key: AnswerMediaKey) async throws -> Data {
            try await withCheckedThrowingContinuation { continuation in
                pending.append(continuation)
                if pending.count == expectedCount {
                    waiting?.resume()
                    waiting = nil
                }
            }
        }

        func waitForFetch(count: Int = 1) async {
            guard pending.count < count else { return }
            expectedCount = count
            await withCheckedContinuation { waiting = $0 }
        }

        func finish(_ result: Result<Data, Error>) {
            pending.removeFirst().resume(with: result)
        }
    }

    private func start(_ store: AnswerMediaStore, _ key: AnswerMediaKey,
                       _ service: MediaService) async -> Task<Void, Never> {
        let task = Task { await store.load(key) }
        await service.waitForFetch()
        return task
    }

    func testSameKeyAfterClearRejectsPreviousEpoch() {
        let cache = AnswerMediaCache()
        let media = key()
        let old = cache.begin(media)
        cache.clearAll()
        let fresh = cache.begin(media)
        XCTAssertFalse(cache.store(Data([1]), for: media, token: old))
        XCTAssertTrue(cache.store(Data([2]), for: media, token: fresh))
        XCTAssertFalse(cache.store(Data([1]), for: media, token: old))
        XCTAssertEqual(cache.cached(media), Data([2]))
    }

    func testAccountSwitchOldResponseCannotOverwriteNewDisplay() async {
        let cache = AnswerMediaCache()
        let media = key()
        let oldService = MediaService()
        let newService = MediaService()
        let old = AnswerMediaStore(service: oldService, cache: cache)
        let fresh = AnswerMediaStore(service: newService, cache: cache)
        let first = await start(old, media, oldService)
        cache.clearAll()
        let second = await start(fresh, media, newService)
        await newService.finish(.success(Data([2])))
        await second.value
        await oldService.finish(.success(Data([1])))
        await first.value
        XCTAssertNil(old.data)
        XCTAssertEqual(fresh.data, Data([2]))
        XCTAssertEqual(cache.cached(media), Data([2]))
    }

    func testReentryReauthorizesCachedBytesAndDenialClearsAllStores() async {
        let cache = AnswerMediaCache()
        let media = key()
        let service = MediaService()
        let first = AnswerMediaStore(service: service, cache: cache)
        let second = AnswerMediaStore(service: service, cache: cache)
        let initial = await start(first, media, service)
        await service.finish(.success(Data([1])))
        await initial.value
        XCTAssertEqual(first.data, Data([1]))
        let reload = await start(second, media, service)
        XCTAssertNil(second.data)
        XCTAssertEqual(second.phase, .loading)
        await service.finish(.failure(URLError(.noPermissionsToReadFile)))
        await reload.value
        XCTAssertEqual(second.phase, .unavailable)
        XCTAssertEqual(first.phase, .unavailable)
        XCTAssertNil(first.data)
        XCTAssertNil(second.data)
        XCTAssertNil(cache.cached(media))
    }

    func testRevocationClearsDisplayedAndPendingBytes() async {
        let cache = AnswerMediaCache()
        let media = key()
        let service = MediaService()
        let shown = AnswerMediaStore(service: service, cache: cache)
        let pending = AnswerMediaStore(service: service, cache: cache)
        let invalidations: [() -> Void] = [
            { cache.clearAll() }, // block, restriction, logout
            { cache.revoke(applicationId: media.applicationId) }, // deletion
            { shown.invalidate(media) }
        ]
        for invalidate in invalidations {
            let initial = await start(shown, media, service)
            await service.finish(.success(Data([1])))
            await initial.value
            let late = await start(pending, media, service)
            invalidate()
            XCTAssertNil(shown.data)
            XCTAssertEqual(shown.phase, .unavailable)
            await service.finish(.success(Data([2])))
            await late.value
            XCTAssertNil(pending.data)
            XCTAssertNil(cache.cached(media))
        }
    }

    /// Photo open -> background -> counterpart deletes ->
    /// foreground: displayed bytes are evicted before any
    /// refetch, and the re-authorization fetch denial keeps
    /// the photo unavailable instead of restoring it.
    func testForegroundRevalidateEvictsDeletedPhoto() async {
        let cache = AnswerMediaCache()
        let media = key()
        let service = MediaService()
        let store = AnswerMediaStore(service: service, cache: cache)
        let initial = await start(store, media, service)
        await service.finish(.success(Data([1])))
        await initial.value
        XCTAssertEqual(store.data, Data([1]))
        XCTAssertEqual(store.phase, .loaded)

        store.revalidateOnForeground()
        XCTAssertNil(store.data)
        XCTAssertEqual(store.phase, .unavailable)
        XCTAssertNil(cache.cached(media))

        let reload = await start(store, media, service)
        await service.finish(.failure(URLError(.noPermissionsToReadFile)))
        await reload.value
        XCTAssertNil(store.data)
        XCTAssertEqual(store.phase, .unavailable)
        XCTAssertNil(cache.cached(media))
    }

    func testSameStoreRejectsStaleFailureAndKeyChange() async {
        let cache = AnswerMediaCache()
        let media = key()
        let service = MediaService()
        let store = AnswerMediaStore(service: service, cache: cache)
        let old = await start(store, media, service)
        let fresh = Task { await store.load(media) }
        await service.waitForFetch(count: 2)
        await service.finish(.failure(URLError(.noPermissionsToReadFile)))
        await old.value
        await service.finish(.success(Data([2])))
        await fresh.value
        XCTAssertEqual(store.data, Data([2]))
        let other = key()
        let late = await start(store, media, service)
        let next = Task { await store.load(other) }
        await service.waitForFetch(count: 2)
        await service.finish(.success(Data([3])))
        await late.value
        XCTAssertNil(store.data)
        XCTAssertEqual(cache.cached(media), Data([2]))
        await service.finish(.success(Data([4])))
        await next.value
        XCTAssertEqual(store.data, Data([4]))
        store.disappear()
        XCTAssertNil(store.data)
        XCTAssertEqual(store.phase, .idle)
    }

    func testHomeInvalidationHooksClearActiveMediaAndRejectLateFetch() async throws {
        let environment = try FoundationAPIEnvironment(
            baseURL: XCTUnwrap(URL(string: "http://127.0.0.1:55321")), publicKey: "synthetic")
        let api = FormationAPI(
            client: FoundationAPIClient(environment: environment) { request in
                let body = Data(#"{"error":{"code":"ACCOUNT_RESTRICTED"}}"#.utf8)
                let response = try XCTUnwrap(HTTPURLResponse(
                    url: XCTUnwrap(request.url), statusCode: 403, httpVersion: nil, headerFields: nil))
                return (body, response)
            }, tokenProvider: { "synthetic" })
        let home = FormationHomeStore(api: api, accountId: UUID())
        let cache = home.answerMediaCache
        let media = key()
        let service = MediaService()
        let shown = AnswerMediaStore(service: service, cache: cache)
        let pending = AnswerMediaStore(service: service, cache: cache)
        let invalidations: [() async -> Void] = [
            { home.evictPartner(UUID()) },
            { home.relationshipFlow.onBlockConfirmed?() },
            { home.meetingFlow.onQuestionOrAnswerDeleted?(media.applicationId) },
            {
                await home.refresh()
                XCTAssertEqual(home.sessionFailure, .accountRestricted)
            },
            { home.purge() }
        ]
        for invalidate in invalidations {
            let initial = await start(shown, media, service)
            await service.finish(.success(Data([1])))
            await initial.value
            let late = await start(pending, media, service)
            await invalidate()
            XCTAssertNil(shown.data)
            await service.finish(.success(Data([2])))
            await late.value
            XCTAssertNil(pending.data)
            XCTAssertNil(cache.cached(media))
        }
    }

    func testRelationshipRefreshClearsAndRequestsReauthorization() async {
        let cache = AnswerMediaCache()
        let media = key()
        let service = MediaService()
        let store = AnswerMediaStore(service: service, cache: cache)
        let initial = await start(store, media, service)
        await service.finish(.success(Data([1])))
        await initial.value
        let revision = store.refreshRevision
        cache.revalidate(applicationId: UUID())
        XCTAssertEqual(store.data, Data([1]))
        cache.revalidate(applicationId: media.applicationId)
        XCTAssertEqual(store.refreshRevision, revision + 1)
        XCTAssertNil(store.data)
        XCTAssertNil(cache.cached(media))
    }
}
