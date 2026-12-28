import Foundation
import Observation

// S3-E 일상 공유 답변 미디어 (PP-C-14). 서버 계약: 답변자는
// 질문에 결합된 예약(answer_media_reserve) → Edge 업로드
// (answer-media 함수, PNG 검증·attest) → meeting_answer_send의
// media_ref로 원자 결합한다. 읽기는 그 질문의 질문자·답변자만
// 가능하고, Edge가 매 요청 재인가하므로 삭제·차단·계정 제한
// 뒤에는 바이트가 오지 않는다.

/// 미디어가 속한 관계 단위. 캐시와 stale 응답 방어는 이
/// 키 단위로만 동작한다(다른 질문·미팅으로 새지 않음).
struct AnswerMediaKey: Hashable, Sendable {
    let applicationId: UUID
    let questionId: UUID
    let mediaId: UUID
}

struct AnswerMediaReservation: Decodable, Equatable, Sendable {
    let mediaId: UUID
    let mediaRef: String
    let questionId: UUID
    let state: String
}

/// 통합자가 실제 전송 계층을 주입하는 경계. Networking
/// 공통 파일은 건드리지 않는다.
protocol AnswerMediaService: Sendable {
    func reserve(applicationId: UUID, questionId: UUID,
                 idempotencyKey: UUID) async throws
        -> AnswerMediaReservation
    /// Edge 업로드. PNG 바이트만 허용되며 서버가 다시 검증한다.
    func upload(_ key: AnswerMediaKey, pngData: Data) async throws
    /// Edge 읽기. 인가가 취소됐으면 throw 하며 바이트는 없다.
    func fetch(_ key: AnswerMediaKey) async throws -> Data
}

/// 캐시와 표시 상태를 같은 MainActor에서 갱신한다. 무효화와
/// 응답 검증 사이에 다른 작업이 끼어들지 않도록 await를 두지 않는다.
@MainActor
final class AnswerMediaCache {
    struct Token: Equatable {
        fileprivate let epoch: Int
        fileprivate let generation: Int
    }

    private var bytes: [AnswerMediaKey: Data] = [:]
    private var generations: [AnswerMediaKey: Int] = [:]
    private var epoch = 0
    private let stores = NSHashTable<AnswerMediaStore>.weakObjects()

    func register(_ store: AnswerMediaStore) {
        stores.add(store)
    }

    func cached(_ key: AnswerMediaKey) -> Data? { bytes[key] }

    func begin(_ key: AnswerMediaKey) -> Token {
        let generation = (generations[key] ?? 0) + 1
        generations[key] = generation
        return Token(epoch: epoch, generation: generation)
    }

    func isCurrent(_ token: Token, for key: AnswerMediaKey) -> Bool {
        token.epoch == epoch && generations[key] == token.generation
    }

    @discardableResult
    func store(_ data: Data, for key: AnswerMediaKey, token: Token) -> Bool {
        guard isCurrent(token, for: key) else { return false }
        bytes[key] = data
        return true
    }

    func revoke(_ key: AnswerMediaKey) {
        bytes[key] = nil
        generations[key, default: 0] += 1
        for store in stores.allObjects where store.currentKey == key {
            store.clear()
        }
    }

    func revoke(applicationId: UUID) {
        for key in generations.keys where key.applicationId == applicationId {
            revoke(key)
        }
    }

    /// 관계 갱신 후 같은 키가 계속 표시돼도 화면의 task를 다시 시작한다.
    func revalidate(applicationId: UUID) {
        revoke(applicationId: applicationId)
        for store in stores.allObjects where store.currentKey?.applicationId == applicationId {
            store.refreshRevision += 1
        }
    }

    func clearAll() {
        epoch += 1
        bytes.removeAll()
        generations.removeAll()
        for store in stores.allObjects {
            store.clear()
        }
    }
}

@MainActor
@Observable
final class AnswerMediaStore {
    enum Phase: Equatable {
        case idle
        case loading
        case loaded
        case unavailable
    }

    private let service: AnswerMediaService
    private let cache: AnswerMediaCache
    private(set) var phase: Phase = .idle
    private(set) var data: Data?
    fileprivate(set) var currentKey: AnswerMediaKey?
    fileprivate(set) var refreshRevision = 0
    private var requestGeneration = 0

    init(service: AnswerMediaService, cache: AnswerMediaCache? = nil) {
        self.service = service
        self.cache = cache ?? AnswerMediaCache()
        self.cache.register(self)
    }

    func load(_ key: AnswerMediaKey) async {
        guard !Task.isCancelled else { return }
        requestGeneration += 1
        let request = requestGeneration
        currentKey = key
        data = nil
        phase = .loading
        let token = cache.begin(key)
        do {
            // 매 진입과 갱신에서 Edge가 현재 질문 당사자 권한을 확인한다.
            let fetched = try await service.fetch(key)
            guard currentKey == key, requestGeneration == request else { return }
            guard !Task.isCancelled, cache.store(fetched, for: key, token: token) else {
                clear()
                return
            }
            data = fetched
            phase = .loaded
        } catch {
            guard currentKey == key, requestGeneration == request else { return }
            guard !Task.isCancelled, cache.isCurrent(token, for: key) else {
                clear()
                return
            }
            cache.revoke(key)
        }
    }

    func invalidate(_ key: AnswerMediaKey) {
        cache.revoke(key)
    }

    /// Foreground return re-authorizes the displayed photo even
    /// when no parent list refresh runs (e.g. the meeting detail
    /// refresh does not re-read questions): cached/displayed
    /// bytes are evicted first, then the view task re-runs and
    /// Edge re-checks current authorization, so a photo the
    /// counterpart deleted while backgrounded cannot stay shown.
    func revalidateOnForeground() {
        guard let currentKey else { return }
        cache.revalidate(applicationId: currentKey.applicationId)
    }

    fileprivate func clear() {
        requestGeneration += 1
        data = nil
        phase = .unavailable
    }

    func disappear() {
        clear()
        currentKey = nil
        phase = .idle
    }
}
