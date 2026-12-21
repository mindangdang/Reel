import Foundation

struct OnboardingPolicy: Codable, Equatable, Identifiable, Sendable {
    let policyId: String
    let version: String
    let required: Bool
    let documentRef: String
    let granted: Bool
    var id: String { policyId }
}

struct FoundationProfile: Codable, Equatable, Sendable {
    let nickname: String?
    let intro: String?
    let region: String?
    let age: Int?
    let gender: String?
    let verifiedAge: Int?
    let verifiedGender: String?
    let candidatePhotoDisclosure: Bool
    let revision: Int
    let interestIds: [String]
    let photoId: UUID?
    let pendingPhotoId: UUID?
}

// An omitted property is not a write. There is deliberately no verified
// demographic, GPS, arbitrary optional data or account-state field.
struct FoundationProfilePatch: Codable, Equatable, Sendable {
    var nickname: String? = nil
    var intro: String? = nil
    var region: String? = nil
    var age: Int? = nil
    var gender: String? = nil
    var interestIds: [String]? = nil
}

struct RegistrationIntent: Codable, Equatable, Sendable {
    let capability: IdentityCapability
    let consents: [OnboardingPolicy]
    let profile: FoundationProfile
    let missingItems: [String]
}

struct DeletionPreparation: Decodable, Sendable {
    let challengeId: UUID?
    let reauthenticationRequired: Bool?
    let accountState: String?
    let deletionRequestId: UUID?
    let deletionRequested: Bool?
}

struct FoundationOnboardingAPI: Sendable {
    let client: FoundationAPIClient
    struct Empty: Codable {}
    struct Consent: Codable { let p_policy_id: String; let p_version: String; let p_granted: Bool }
    struct Save: Codable { let p_patch: FoundationProfilePatch; let p_revision: Int }
    struct Revision: Decodable { let revision: Int }
    struct PhotoID: Codable { let p_photo_id: UUID }
    struct Reserved: Decodable { let photoId: UUID }
    struct Setting: Codable { let p_enabled: Bool }
    struct Challenge: Codable { let p_challenge_id: UUID }
    struct Recorded: Decodable { let recorded: Bool }
    struct Committed: Decodable { let committed: Bool }
    struct Deleted: Decodable { let deleted: Bool }

    func read<T: Decodable>(_ name: String, token: String, as type: T.Type) async throws -> T {
        try await client.rpc(name, body: Empty(), bearer: token, response: type)
    }

    func mutate<B: Encodable, T: Decodable>(_ name: String, body: B, token: String, key: UUID, as type: T.Type) async throws -> T {
        try await client.rpc(name, body: body, bearer: token, idempotencyKey: key,
                             idempotencyParameter: "p_idempotency_key", response: type)
    }
}
