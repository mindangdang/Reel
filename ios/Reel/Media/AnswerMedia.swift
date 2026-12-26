import Foundation
import Observation

// S3-E 일상 공유 답변 미디어 (PP-C-14). 서버 계약: 답변자는
// 질문에 결합된 예약(answer_media_reserve) → Edge 업로드
// (answer-media 함수, PNG 검증·attest) → meeting_answer_send의
// media_ref로 원자 결합한다. 읽기는 그 질문의 질문자·답변자만
// 가능하고, Edge가 매 요청 재인가하므로 삭제·차단·계정 제한
// 뒤에는 바이트가 오지 않는다. 이 파일은 새 파일만으로
// 구성되며 Meeting 화면 연결은 통합자가 아래 훅으로 붙인다.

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

/// 관계별 메모리 캐시 + stale 응답 방어.
/// - 키마다 세대(generation)를 둬, 취소(revoke)나 새 요청
///   뒤에 도착한 옛 응답은 버린다.
/// - 디스크에 쓰지 않는다. 계정 전환·로그아웃 시
///   `clearAll()`을 호출해야 한다(통합 훅).
actor AnswerMediaCache {
    private var bytes: [AnswerMediaKey: Data] = [:]
    private var generations: [AnswerMediaKey: Int] = [:]
    private var epoch = 0

    func cached(_ key: AnswerMediaKey) -> Data? { bytes[key] }

    /// 요청 시작 시점의 토큰. 완료 시 `store`가 현재 세대와
    /// 비교해 stale 응답을 버린다.
    func begin(_ key: AnswerMediaKey) -> Int {
        generations[key, default: 0] += 1
        return generations[key]!
    }

    @discardableResult
    func store(_ data: Data, for key: AnswerMediaKey,
               generation: Int) -> Bool {
        guard generations[key] == generation else { return false }
        bytes[key] = data
        return true
    }

    /// 삭제·차단·제한 통지를 받으면 해당 관계의 바이트와
    /// 진행 중 응답을 모두 무효화한다.
    func revoke(_ key: AnswerMediaKey) {
        bytes[key] = nil
        generations[key, default: 0] += 1
    }

    func revoke(applicationId: UUID) {
        for key in bytes.keys where key.applicationId == applicationId {
            bytes[key] = nil
        }
        for key in generations.keys
        where key.applicationId == applicationId {
            generations[key, default: 0] += 1
        }
    }

    func clearAll() {
        bytes.removeAll()
        generations.removeAll()
        epoch += 1
    }
}

@MainActor
@Observable
final class AnswerMediaStore {
    enum Phase: Equatable {
        case idle
        case loading
        case loaded
        /// 인가 취소·삭제·차단 등. 존재 여부를 구분하지 않는다.
        case unavailable
    }

    private let service: AnswerMediaService
    private let cache: AnswerMediaCache
    private(set) var phase: Phase = .idle
    private(set) var data: Data?
    private var currentKey: AnswerMediaKey?

    init(service: AnswerMediaService,
         cache: AnswerMediaCache = AnswerMediaCache()) {
        self.service = service
        self.cache = cache
    }

    func load(_ key: AnswerMediaKey) async {
        currentKey = key
        if let hit = await cache.cached(key) {
            data = hit
            phase = .loaded
            return
        }
        phase = .loading
        let generation = await cache.begin(key)
        do {
            let fetched = try await service.fetch(key)
            // 화면이 다른 관계로 이동했거나 취소가 끼어들면
            // 이 응답은 버린다.
            guard currentKey == key else { return }
            guard await cache.store(fetched, for: key,
                                    generation: generation) else {
                phase = .unavailable
                data = nil
                return
            }
            data = fetched
            phase = .loaded
        } catch {
            guard currentKey == key else { return }
            await cache.revoke(key)
            data = nil
            phase = .unavailable
        }
    }

    /// 답변 삭제·차단·제한을 알게 된 통합자가 호출한다.
    func invalidate(_ key: AnswerMediaKey) async {
        await cache.revoke(key)
        if currentKey == key {
            data = nil
            phase = .unavailable
        }
    }
}
