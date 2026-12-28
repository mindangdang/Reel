import Foundation
import Observation

/// Shared journal-backed mutation engine (PR #101/#102 contract),
/// extracted in R2-E-1c so the restricted-account safety store runs
/// the identical intent discipline as the general Home store without
/// forcing a `FormationHomeStore` into existence for an account the
/// server denies general Formation. One runner per account session;
/// the account-namespaced journal itself outlives the session
/// (Owner Decision B) and is only erased on account deletion.
///
/// Confirmation means success (fresh apply or receipt replay), a
/// confirmed rejection of a FRESH intent, or an explicit RPC-specific
/// reconciliation — a retry of an unfinished intent that fails, even
/// with a domain rejection, confirms nothing about the original
/// dispatch (capability/state/version/validation checks can precede
/// the server receipt lookup), so its journal entry and
/// unknown-outcome mark are retained. `payload` must be the canonical
/// form of exactly what `operation` sends. While an intent is
/// unfinished, a changed payload for the same slot is refused as
/// `unknownOutcome` without dispatching — the original intent must
/// be confirmed first.
@MainActor
@Observable
final class FormationMutationRunner {
    let accountId: UUID
    let defaults: UserDefaults
    let mutations: MutationIntentTracker

    init(accountId: UUID, defaults: UserDefaults = .standard) {
        self.accountId = accountId
        self.defaults = defaults
        self.mutations = MutationIntentTracker(accountId: accountId)
        // Restore unknown-outcome marks for intents left unfinished by
        // process death or a previous session of this account (logout /
        // relaunch); their journal keys are reused only on the user's
        // explicit retry. Seeding marks executes nothing.
        mutations.seedUnknownOutcomes(
            MutationJournal(defaults: defaults, account: accountId).pendingSlots())
    }

    /// `isEpochCurrent` binds the dispatch to the owning
    /// store's session generation: a result that lands after logout
    /// or account switch still finishes exactly its own journal
    /// intent (conditional on its key) but is never handed to a
    /// caller of the new session.
    /// `retainsIntentOnSuccess` is for a two-step intent whose
    /// first step's result must be recoverable by the second
    /// step's retry (answer-media reserve -> answer send): a
    /// successful first step keeps its journal entry and
    /// unknown-outcome mark, so an explicit retry replays the
    /// same key and recovers the identical result instead of
    /// minting a new one the second step's payload cannot
    /// match. The caller finishes the retained intent with
    /// `reconcileIntent(slot:)` once the second step's outcome
    /// is confirmed (success or confirmed rejection).
    func performMutation<Payload: Encodable, Value: Sendable>(
        slot: String,
        payload: Payload,
        retainsIntentOnSuccess: Bool = false,
        isEpochCurrent: @escaping @MainActor () -> Bool,
        operation: @escaping @Sendable (UUID) async throws -> Value
    ) async throws -> Value {
        // Guard first: a rejected duplicate must never overwrite the
        // in-flight intent's journal key.
        guard mutations.begin(slot) else { throw FormationFailure.invalidState }
        let journal = MutationJournal(defaults: defaults, account: accountId)
        // Unknown-outcome mark without a journal entry means the
        // intent was already confirmed elsewhere (late response from
        // a dead session, or reconciliation). Dispatching now would
        // mint a new key and could duplicate the confirmed effect:
        // refuse once, clear the stale mark, and require a refresh
        // before any new intent for this slot. A retained intent
        // always has its journal entry, so it never trips this.
        if mutations.hasUnknownOutcome(slot), !journal.pendingSlots().contains(slot) {
            mutations.end(slot, failure: .invalidState)
            throw FormationFailure.unknownOutcome
        }
        let intent: MutationJournal.Intent
        do {
            intent = try journal.intent(slot, payload)
        } catch is MutationJournalError {
            // Pending payload mismatch / corrupted journal / missing
            // HMAC key: fail closed as an unknown outcome so the UI
            // asks for confirmation of the previous intent instead of
            // dispatching a possibly duplicate mutation under a new key.
            mutations.end(slot, failure: .unknownOutcome)
            throw FormationFailure.unknownOutcome
        } catch {
            mutations.end(slot, failure: .generic)
            throw FormationFailure.generic
        }
        let key = intent.key
        do {
            let value = try await operation(key)
            if retainsIntentOnSuccess {
                // Keep entry + mark: the result must be
                // recoverable by same-key replay until the
                // dependent step confirms (see above).
                mutations.end(slot, failure: .unknownOutcome,
                              retainsUnknownOutcome: true)
            } else {
                mutations.end(slot, failure: nil)
                // Confirmed success finishes exactly this intent, even if
                // logout/account switch happened mid-mutation: conditional
                // removal cannot delete a newer intent journaled after a
                // same-account re-login, and the result itself is never
                // handed to a caller of the new session.
                journal.finish(slot, ifKey: key)
            }
            guard isEpochCurrent() else { throw FormationFailure.unauthenticated }
            return value
        } catch let failure as FormationFailure where failure == .unauthenticated
            && !isEpochCurrent() {
            mutations.end(slot, failure: failure,
                          retainsUnknownOutcome: intent.isRetryOfUnfinishedIntent)
            throw failure
        } catch {
            // Cancellation mid-mutation is also an unknown outcome: the
            // request may have committed, so the key is retained.
            let failure = error is CancellationError
                ? FormationFailure.unknownOutcome : FormationFailure(error)
            // After purge the store belongs to a dead session; do not
            // leave an unknown-outcome mark behind for a later reuse
            // (the preserved journal re-seeds it on the next
            // same-account store). Only a confirmed rejection of a
            // fresh intent finishes exactly this intent (conditional
            // on its key): a retry rejection — capability, state,
            // version, validation, reauthentication, or client-side
            // validation before dispatch — can precede the server
            // receipt lookup and proves nothing about the original
            // dispatch, and auth/rate-limit/generic/idempotency-
            // conflict/provider/unknown outcomes likewise keep the
            // preserved entry.
            mutations.end(slot, failure: isEpochCurrent() ? failure : nil,
                          retainsUnknownOutcome: intent.isRetryOfUnfinishedIntent)
            if failure.finishesJournalIntent(
                isRetryOfUnfinishedIntent: intent.isRetryOfUnfinishedIntent) {
                journal.finish(slot, ifKey: key)
            }
            throw failure
        }
    }

    /// Explicit RPC-specific reconciliation exit (handoff §7): the
    /// caller has server-contract proof the original intent was
    /// applied or can no longer apply, so its journal entry and
    /// unknown-outcome mark finish without a dispatch. Never call
    /// this on refresh or projection alone for a CAS-less intent.
    func reconcileIntent(slot: String) {
        MutationJournal(defaults: defaults, account: accountId).finish(slot)
        mutations.clearUnknownOutcome(slot)
    }

    func purge() {
        mutations.clearUnknownOutcomes()
    }
}
