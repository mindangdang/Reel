import CryptoKit
import Foundation
import Security

/// Why a journal lookup refused to mint or reuse a key. Every case is
/// fail-closed: no mutation may be dispatched with a fresh key while a
/// previous intent for the slot might still have committed.
enum MutationJournalError: Error, Equatable {
    /// An unfinished intent exists for the slot with a different
    /// canonical payload. The original intent must be confirmed first
    /// (explicit same-payload retry or server-state reconciliation);
    /// a changed payload is not a new intent until then.
    case pendingPayloadMismatch
    /// Persisted journal data exists but cannot be decoded. It is kept
    /// untouched rather than overwritten with a fresh key.
    case corrupted
    /// Journal entries exist but their per-account HMAC key is gone, so
    /// payload identity can no longer be verified. Minting a new HMAC
    /// key (or a new idempotency key) could duplicate the mutation.
    case hmacKeyMissing
}

/// Idempotency-key journal: one key per user intent, persisted across
/// process death so a lost response can be retried with the identical key
/// and payload. Only UUIDs and a payload digest persist — never the raw
/// payload (phone numbers, report statements, tokens).
///
/// Owner Decision B (2026-12-23): the journal's lifetime is separate
/// from the auth session. Logout, account switch, and session revocation
/// delete tokens, screen state, and photo caches, but preserve this
/// account-namespaced journal and its HMAC key so the same account can
/// recover an unknown-outcome intent after re-login or relaunch. A
/// different account has its own namespace and can never read, reuse, or
/// execute another account's entries. Nothing re-executes automatically:
/// only the user's explicit retry of the same intent reuses the key.
/// An entry is removed only when its outcome is confirmed (`finish`) or
/// the account itself is deleted (`eraseForAccountDeletion`). There is
/// deliberately no client-side TTL: retention is linked to the server
/// receipt policy (RTD-02, undecided), and an entry is never expired
/// locally and re-run under a new key while that policy is open.
///
/// Slot convention: "<rpc>:<entityId>" (entityId is the batch /
/// invitation / acceptance / team / target ID the mutation acts on, or
/// "self" for account-scoped creates).
struct MutationJournal {
    struct Entry: Codable {
        let digest: String
        let key: UUID
        /// When the intent was first journaled. Optional so entries
        /// written before this field existed still decode; a missing
        /// or old timestamp never expires the entry (see RTD-02 note
        /// above) — it only records age for a future receipt policy.
        let createdAt: Date?
    }
    let defaults: UserDefaults
    let account: UUID
    private var namespace: String { "reel.foundation.mutations." + account.uuidString }
    /// Pre-promotion DEBUG namespace; migrated once into `namespace` so
    /// an in-flight intent keeps its key across the upgrade.
    private var legacyNamespace: String { "reel.foundation.local.mutations." + account.uuidString }
    private var hmacQuery: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword,
         kSecAttrService as String: "reel.foundation.mutations.hmac",
         kSecAttrAccount as String: account.uuidString]
    }

    private func decode(_ data: Data) throws -> [String: Entry] {
        do { return try JSONDecoder().decode([String: Entry].self, from: data) }
        catch { throw MutationJournalError.corrupted }
    }

    private func entries() throws -> [String: Entry] {
        let current = try defaults.data(forKey: namespace).map { try decode($0) }
        guard let legacyData = defaults.data(forKey: legacyNamespace) else {
            return current ?? [:]
        }
        // Merge legacy-only slots into the current namespace (current
        // wins per slot) so no preserved intent is lost or resurrected,
        // then keep a single namespace. A corrupted current journal
        // still fails closed above instead of falling back to legacy.
        var merged = try decode(legacyData)
        for (slot, entry) in current ?? [:] { merged[slot] = entry }
        if let data = try? JSONEncoder().encode(merged) {
            defaults.set(data, forKey: namespace)
            defaults.removeObject(forKey: legacyNamespace)
        }
        return merged
    }

    private func persist(_ saved: [String: Entry]) throws {
        defaults.set(try JSONEncoder().encode(saved), forKey: namespace)
        defaults.removeObject(forKey: legacyNamespace)
    }

    /// Random per-account HMAC key in the Keychain. Payloads can be
    /// low-entropy (phone numbers, short statements), so a plain digest
    /// of account+payload would be brute-forceable from the defaults
    /// plist alone; the key never leaves the Keychain. Its lifetime
    /// matches the journal's: it survives logout/account switch with
    /// the entries it protects and is erased only with them. If entries
    /// exist but the key is gone, refuse instead of minting a new key
    /// whose digests would never match the preserved entries.
    private func hmacKey(hasPendingEntries: Bool) throws -> SymmetricKey {
        var read = hmacQuery
        read[kSecReturnData as String] = true
        read[kSecMatchLimit as String] = kSecMatchLimitOne
        var value: CFTypeRef?
        let status = SecItemCopyMatching(read as CFDictionary, &value)
        if status == errSecSuccess {
            guard let data = value as? Data, data.count == 32 else {
                throw MutationJournalError.corrupted
            }
            return SymmetricKey(data: data)
        }
        guard status == errSecItemNotFound else { throw FormationFailure.generic }
        guard !hasPendingEntries else { throw MutationJournalError.hmacKeyMissing }
        let key = SymmetricKey(size: .bits256)
        let data = key.withUnsafeBytes { Data($0) }
        let attrs: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        ]
        let added = SecItemAdd(hmacQuery.merging(attrs) { _, new in new } as CFDictionary, nil)
        if added == errSecDuplicateItem { return try hmacKey(hasPendingEntries: hasPendingEntries) }
        guard added == errSecSuccess else { throw FormationFailure.generic }
        return key
    }

    /// One journaled intent and whether it already existed unfinished
    /// before this attempt. The distinction decides what a failure
    /// proves: a confirmed rejection of a FRESH intent confirms that
    /// dispatch was not applied, but the same rejection on a RETRY of
    /// an unfinished intent confirms nothing about the original
    /// dispatch — server capability/state checks can run before
    /// `receipt_lookup` (e.g. `.007 invite_link_create` rejects a
    /// restricted account before consulting the receipt), and
    /// client-side validation runs before dispatch entirely. A retry
    /// intent therefore ends only on a successful receipt replay or
    /// an explicit RPC-specific reconciliation, never on the current
    /// attempt's failure alone.
    struct Intent {
        let key: UUID
        let isRetryOfUnfinishedIntent: Bool
    }

    private func digest<Payload: Encodable>(
        _ payload: Payload, hasPendingEntries: Bool
    ) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        var material = Data(account.uuidString.utf8)
        material.append(try encoder.encode(payload))
        return Data(HMAC<SHA256>.authenticationCode(
            for: material, using: try hmacKey(hasPendingEntries: hasPendingEntries)))
            .base64EncodedString()
    }

    /// The intent for one dispatch. The payload must be the canonical
    /// form of exactly what the mutation will send (normalized
    /// values, sorted set-like arrays, expected revision included):
    /// the digest is the only payload identity that persists.
    /// Re-asking with the same canonical payload returns the
    /// preserved key as a retry; asking with a different payload
    /// while the intent is unfinished throws
    /// `pendingPayloadMismatch` and leaves the entry untouched.
    func intent<Payload: Encodable>(_ slot: String, _ payload: Payload) throws -> Intent {
        var saved = try entries()
        let digest = try digest(payload, hasPendingEntries: !saved.isEmpty)
        if let entry = saved[slot] {
            guard entry.digest == digest else {
                throw MutationJournalError.pendingPayloadMismatch
            }
            return Intent(key: entry.key, isRetryOfUnfinishedIntent: true)
        }
        let key = UUID()
        saved[slot] = Entry(digest: digest, key: key, createdAt: Date())
        try persist(saved)
        return Intent(key: key, isRetryOfUnfinishedIntent: false)
    }

    /// Key only, without the fresh/retry distinction. Production
    /// mutation paths must use `intent(_:_:)` so a retry rejection is
    /// never mistaken for confirmation of the original dispatch.
    func key<Payload: Encodable>(_ slot: String, _ payload: Payload) throws -> UUID {
        try intent(slot, payload).key
    }

    /// Whether the slot's unfinished intent carries exactly this
    /// canonical payload, without minting or dispatching anything.
    /// Used by RPC-specific reconciliation that must tell a
    /// still-confirmable intent (payload matches a current candidate)
    /// from one the server contract has superseded (no current
    /// candidate matches). A missing entry is `false`; a corrupted
    /// journal or missing HMAC key throws and fails closed.
    func matches<Payload: Encodable>(_ slot: String, _ payload: Payload) throws -> Bool {
        let saved = try entries()
        guard let entry = saved[slot] else { return false }
        return entry.digest == (try digest(payload, hasPendingEntries: true))
    }

    /// Confirmed outcome (success or definitive server rejection): the
    /// intent is finished and its key must not be reused for a new
    /// intent. Also the reconciliation exit: a caller may finish a
    /// slot only when a server projection proves the original intent
    /// was applied or definitively not applied — never on refresh
    /// alone. With `ifKey`, removal happens only if the slot still
    /// holds that exact intent, so a late response from a dead session
    /// can clean up its own confirmed outcome without ever deleting a
    /// newer intent the same account journaled after re-login. A
    /// journal that cannot be read or re-encoded is left as-is;
    /// replaying the same key later is always safe.
    func finish(_ slot: String, ifKey key: UUID? = nil) {
        guard var saved = try? entries() else { return }
        if let key, saved[slot]?.key != key { return }
        saved.removeValue(forKey: slot)
        try? persist(saved)
    }

    /// Slots with an unfinished intent (unknown outcome or process
    /// death mid-mutation). Used to restore unknown-outcome marks
    /// after relaunch/re-login; the key itself is reused via
    /// `key(_:_:)`. Reading marks never executes anything. A corrupted
    /// journal yields no marks, but `key(_:_:)` then fails closed.
    func pendingSlots() -> Set<String> {
        guard let saved = try? entries() else { return [] }
        return Set(saved.keys)
    }

    /// Terminal erasure for a deleted account only — never on logout,
    /// account switch, or session revocation (Owner Decision B).
    /// Removes this account's entries and HMAC key; other accounts'
    /// namespaces are untouched.
    func eraseForAccountDeletion() {
        defaults.removeObject(forKey: namespace)
        defaults.removeObject(forKey: legacyNamespace)
        SecItemDelete(hmacQuery as CFDictionary)
    }
}

/// Process-wide in-flight dispatch registry, keyed by account +
/// slot. Session transitions (logout/re-login, reauthentication,
/// normal<->restricted) create a new runner/store for the same
/// account while a previous dispatch may still be running; the
/// journal alone cannot stop the two from dispatching the same
/// intent concurrently. If both ran, the first success would
/// finish the journal entry and the second attempt's lost response
/// would leave a stale unknown mark whose next tap mints a new
/// key and duplicates the effect. One dispatch per account+slot
/// per process is therefore enforced here, across runners and the
/// onboarding write path alike.
@MainActor
enum MutationDispatchRegistry {
    private static var owners: [String: UUID] = [:]

    private static func key(account: UUID, slot: String) -> String {
        account.uuidString + ":" + slot
    }

    static func acquire(account: UUID, slot: String, owner: UUID) -> Bool {
        let key = key(account: account, slot: slot)
        guard owners[key] == nil else { return false }
        owners[key] = owner
        return true
    }

    static func release(account: UUID, slot: String, owner: UUID) {
        let key = key(account: account, slot: slot)
        if owners[key] == owner { owners[key] = nil }
    }
}

/// In-flight mutation guard + unknown-outcome key retention for one
/// account session. Duplicate taps while a mutation runs are dropped;
/// an unknown outcome keeps the intent (and its journal key) so the
/// user's explicit retry reuses it, while a confirmed outcome finishes it.
@MainActor
final class MutationIntentTracker {
    private let accountId: UUID
    private let ownerId = UUID()
    private var inFlight: Set<String> = []
    private(set) var unknownOutcomeSlots: Set<String> = []

    init(accountId: UUID) {
        self.accountId = accountId
    }

    /// Returns false when the same slot is already running, in this
    /// tracker or in another session's runner for the same account.
    func begin(_ slot: String) -> Bool {
        guard !inFlight.contains(slot),
              MutationDispatchRegistry.acquire(
                account: accountId, slot: slot, owner: ownerId)
        else { return false }
        inFlight.insert(slot)
        return true
    }

    /// `retainsUnknownOutcome` is true when the attempt was a retry
    /// of a pre-existing unfinished intent: even a confirmed
    /// rejection of that attempt leaves the original outcome
    /// unconfirmed, so the mark (and journal entry) must survive.
    func end(_ slot: String, failure: FormationFailure?,
             retainsUnknownOutcome: Bool = false) {
        inFlight.remove(slot)
        MutationDispatchRegistry.release(
            account: accountId, slot: slot, owner: ownerId)
        // Any failure that retains the journal entry (unknown outcome,
        // provider unavailable, auth/rate-limit/generic/idempotency
        // conflict, or any failure of a retry) keeps the
        // unknown-outcome mark so the UI locks the payload until the
        // intent is confirmed.
        if let failure, retainsUnknownOutcome || !failure.isConfirmedRejection {
            unknownOutcomeSlots.insert(slot)
        } else {
            unknownOutcomeSlots.remove(slot)
        }
    }

    func isInFlight(_ slot: String) -> Bool { inFlight.contains(slot) }
    func hasUnknownOutcome(_ slot: String) -> Bool { unknownOutcomeSlots.contains(slot) }

    func seedUnknownOutcomes(_ slots: Set<String>) {
        unknownOutcomeSlots.formUnion(slots)
    }

    /// Session purge: unknown-outcome marks are dropped with the
    /// session (the journal itself is preserved per Owner Decision B
    /// and re-seeds marks on the next same-account store), but slots
    /// with an operation still running stay guarded until it ends.
    func clearUnknownOutcomes() {
        unknownOutcomeSlots = []
    }

    /// One slot's outcome was confirmed by explicit RPC-specific
    /// reconciliation (server-contract proof, not a retry failure).
    func clearUnknownOutcome(_ slot: String) {
        unknownOutcomeSlots.remove(slot)
    }
}
