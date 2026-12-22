import CryptoKit
import Foundation

/// Idempotency-key journal: one key per user intent, persisted across
/// process death so a lost response can be retried with the identical key
/// and payload. Only UUIDs and a payload digest persist — never the raw
/// payload (phone numbers, report statements, tokens). The journal is
/// namespaced to the domain account and discarded on account switch.
///
/// Slot convention: "<rpc>:<entityId>" (entityId is the batch /
/// invitation / acceptance / team / target ID the mutation acts on, or
/// "self" for account-scoped creates). A changed payload under the same
/// slot is a new intent and mints a new key.
struct MutationJournal {
    struct Entry: Codable { let digest: String; let key: UUID }
    let defaults: UserDefaults
    let account: UUID
    private var namespace: String { "reel.foundation.mutations." + account.uuidString }
    /// Pre-promotion DEBUG namespace; read once so an in-flight intent
    /// keeps its key across the upgrade, then written to the new one.
    private var legacyNamespace: String { "reel.foundation.local.mutations." + account.uuidString }

    private func entries() -> [String: Entry] {
        if let data = defaults.data(forKey: namespace),
           let value = try? JSONDecoder().decode([String: Entry].self, from: data) { return value }
        return defaults.data(forKey: legacyNamespace)
            .flatMap { try? JSONDecoder().decode([String: Entry].self, from: $0) } ?? [:]
    }

    func key<Payload: Encodable>(_ slot: String, _ payload: Payload) throws -> UUID {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        // Account-scoped digest input; the raw payload is never stored.
        var material = Data(account.uuidString.utf8)
        material.append(try encoder.encode(payload))
        let digest = Data(SHA256.hash(data: material)).base64EncodedString()
        var saved = entries()
        if let entry = saved[slot], entry.digest == digest { return entry.key }
        let key = UUID()
        saved[slot] = Entry(digest: digest, key: key)
        defaults.set(try encoder.encode(saved), forKey: namespace)
        return key
    }

    /// Confirmed outcome (success or definitive server rejection): the
    /// intent is finished and its key must not be reused for a new intent.
    func finish(_ slot: String) {
        var saved = entries()
        saved.removeValue(forKey: slot)
        defaults.set(try? JSONEncoder().encode(saved), forKey: namespace)
    }

    func clear() { defaults.removeObject(forKey: namespace); defaults.removeObject(forKey: legacyNamespace) }
}

/// In-flight mutation guard + unknown-outcome key retention for one
/// account session. Duplicate taps while a mutation runs are dropped;
/// an unknown outcome keeps the intent (and its journal key) so the
/// user's explicit retry reuses it, while a confirmed outcome finishes it.
@MainActor
final class MutationIntentTracker {
    private var inFlight: Set<String> = []
    private(set) var unknownOutcomeSlots: Set<String> = []

    /// Returns false when the same slot is already running.
    func begin(_ slot: String) -> Bool {
        guard !inFlight.contains(slot) else { return false }
        inFlight.insert(slot)
        return true
    }

    func end(_ slot: String, failure: FormationFailure?) {
        inFlight.remove(slot)
        if failure == .unknownOutcome || failure == .providerUnavailable {
            unknownOutcomeSlots.insert(slot)
        } else {
            unknownOutcomeSlots.remove(slot)
        }
    }

    func isInFlight(_ slot: String) -> Bool { inFlight.contains(slot) }
    func hasUnknownOutcome(_ slot: String) -> Bool { unknownOutcomeSlots.contains(slot) }

    func reset() {
        inFlight = []
        unknownOutcomeSlots = []
    }
}
