import Foundation

// S3-F integration: AnswerMediaService over FormationAPI
// (.029 reserve RPC + answer-media Edge relay). Reserve is
// idempotent per key; upload/read bytes move only through
// the Edge, which re-authorizes the question-party
// predicate on every request.
struct ServerAnswerMediaService: AnswerMediaService {
    let api: FormationAPI

    func reserve(applicationId: UUID, questionId: UUID,
                 idempotencyKey: UUID) async throws
        -> AnswerMediaReservation {
        try await api.answerMediaReserve(
            applicationId: applicationId, questionId: questionId,
            idempotencyKey: idempotencyKey)
    }

    func upload(_ key: AnswerMediaKey, pngData: Data) async throws {
        try await api.answerMediaUpload(
            applicationId: key.applicationId,
            questionId: key.questionId, mediaId: key.mediaId,
            pngData: pngData)
    }

    func fetch(_ key: AnswerMediaKey) async throws -> Data {
        try await api.answerMediaFetch(
            applicationId: key.applicationId,
            questionId: key.questionId, mediaId: key.mediaId)
    }
}
