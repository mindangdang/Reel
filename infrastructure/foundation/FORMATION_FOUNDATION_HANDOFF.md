# R2-0 — durable outbox and invitation token foundation

> **R1-E status note (2026-12-22):** The execution-status and
> remaining-blocker statements below describe the pre-merge state and
> are superseded by later evidence: PR #88 head `4f91938` checks
> 16/16 success and PR #89 Foundation clean/upgrade regression PASS.
> R1 `LOCAL_COMPLETE` and invite-token transport A (URL fragment)
> are recorded in `docs/migration/06_EXECUTION_ROADMAP.md` §4.9.1 and
> decision-register §11 (effective when the R1-E PR merges). This
> remains a local contract only: official B6 completion, public
> endpoint rate-limit implementation (R2-A scope), production key
> custody, phone retention, worker identity/recovery, APNs fence,
> and real providers (R8) are still outstanding.

> The .006 follow-up section below supersedes earlier .005-only descriptions of retry cap, delivery secret storage, typed intent and inbox. Execution remains unverified.

Original base `fd026ccea9789d5c1e84dea123b4ecea7342a10f`; follow-up base main `2351ab99593ea3f286171a7752e949b577fe5cc7` (#86 merged).
Owner decisions R2 Q1–Q7 (2026-12-21, #87 merged) applied only
where relevant to this primitive. Gate 2a isolated local; not B6 completion,
R2-A authorization, Phase 4 entry, Gate GO or production deployment.
R1-C/D remain independent; no Swift/HTTP/profile/identity change.

## DB producer and worker boundary

Reuse `account_guard`, `operation`, `receipt`, original `outbox` unique
identity and domain account IDs (not Auth subject). Migration .005 adds
worker state to existing rows without changing their IDs/epochs. Existing
pending intents are claimable. No generic JSON payload.

| Private SQL primitive | Contract |
|---|---|
| `outbox_enqueue(kind, aggregate, revision, recipient)` | In the same transaction as the domain mutation/operation/receipt. Return stable event UUID, with original recipient epoch; duplicate logical event does not re-arm or rewrite it. New logical revision needs a new identity. Server-owned event-kind constant; no user text or addresses. |
| `outbox_claim(lease_seconds)` | Standalone short transaction, ordered available rows with `FOR UPDATE SKIP LOCKED`; returns ID, aggregate, recipient epoch, new UUID fence and whether result is already committed. Commit before work. Expired lease reclaim increments attempts and rotates fence. |
| `outbox_reauthorize(id,fence)` | Advisory preflight; guard + current epoch + current profile capability + live uncommitted lease. Not a permission grant to cache. |
| `outbox_commit_local(id,fence,result,retry_seconds)` | Lock recipient guard then row, recheck lease/fence/epoch/current account access. Stale returns false and changes nothing. Unauthorized becomes terminal without effect. Accepted atomically inserts one fake effect keyed by event UUID and commits result. Unknown/transient releases lease and schedules same event; rejected commits permanent failure. No real external call while locks held. |
| `outbox_ack(id,fence)` | Separate transaction AFTER result commit; live fence, committed result required. Ack-only reclaim after crash cannot commit another effect. Claim/result transaction IDs enforce separation, including rejection of same-TX ack. |

`LocalWorkerPort` implements the existing `WorkerPort` through injected
private transactions; `runLocalWorkerOnce` is a deterministic local driver.
The local DB adapter `local-worker-db.ts` maps the existing private SQL primitives to `LocalWorkerTransactions` using a bound scalar executor. Every invocation must commit independently. The driver maps unknown/transient to retry, accepted/rejected to terminal processing. If authorization changes on an unknown result,
the committed unauthorized result is ack-only recoverable after lease expiry.
The fake effect is **not** a sent SMS/Push fact or externally exactly-once
delivery. DB transaction IDs are internal enforcement metadata, not API fields.
No daemon, credential, public RPC, Edge function, actual provider or scheduling
service. No production retry cap, TTL, retention, automatic purge or production lease/
backoff values selected; .006 adds optional local cap. Lease and retry inputs are local technical settings,
test fixtures use 60s/0s or 60s delay with deterministic past timestamps.

### Lock order / errors

- App writes: live Auth session -> complete sorted domain account guards
  (UPDATE for eligibility/slot mutations) -> actual domain rows
  (batch/invitation/acceptance/team) -> token row -> receipt -> outbox.
  Existing R1-A/B receipt, typed payload hash and operation identity remain
  the authority; never accept an actor/hash or secret from client metadata.
  Check current authorization before receipt replay. Internal helpers
  re-lock participating guards; caller must already hold the complete sorted
  set before taking domain locks. Never first use a single-account guard in
  a multi-account action. Keep all effects in the same transaction.
- Worker claim and ack take outbox row only, in standalone transactions.
  Worker preflight/commit lock recipient guard SHARE before outbox row.
  No domain locks after outbox lock. R2-A-specific worker wrapper must take
  all relevant guards and domain locks first, validate current invitation/
  relationship/generation/channel authorization, then use these primitives;
  account access alone is NOT Formation relationship authorization.
  Revocation first -> no local effect; already committed effects are not
  retractable. Real providers must run outside DB locks and reconcile
  unknown delivery using stable dedupe/operation key. Preflight alone cannot
  prevent external delivery racing a later revocation.
- Only DB owner/trusted internal caller can invoke primitives. No schema/
  DML/execute grants to anon, authenticated or service_role. RLS enabled on
  new tables. Future service identity and least privilege are B3/B6 work.
- Internal false/null are generic invalid/stale results, not public errors;
  future public RPCs follow R1 PTnnn + RTD-03 current-auth-first contract,
  no existence/phone/other account details. Invalid runtime settings -> safe
  PT422 VALIDATION_FAILED. No arbitrary user error strings are persisted.

## Token primitive (Q1-A / Q2-B)

`invitation_token` stores invitation UUID, issuer domain UUID, generation,
SHA-256 digest, expiry and terminal state, with UUID binding on explicit
consume. 32 bytes pgcrypto CSPRNG encoded as 64 lowercase hex chars; no raw
token/phone columns. Single current digest globally unique. No telephone
matching requirement; phone invite links are bearer links like other links.

- `invitation_token_issue(invitation, issuer)`: only currently formation-
  allowed issuer. New invitation UUID required. Returns raw token once to
  trusted caller, or null; expire after exactly 168 hours from DB clock.
  Existing invitation is not silently overwritten.
- `invitation_token_hint(token)`: private nonlocking ID/issuer hint only for
  building sorted guard set; no exposure to clients. Revalidate after locks.
- `invitation_token_preview(token)`: only valid/expired/invalid; cancellation,
  consumption, old generation, malformed/nonexistent and unavailable issuer
  are uniformly invalid. No identifiers or profile fields, no binding or
  mutation. The future anon projection may add **nickname only** on valid,
  under domain/relationship reauthorization and abuse controls. Viewing,
  opening/deep-link handoff or registration must not call consume.
- `invitation_token_consume(invitation,token,acceptor)`: explicit acceptance
  only. Caller resolves live authenticated domain account, checks invitation
  lifecycle, self/pair, block and existing acceptance rules under full locks.
  Primitive checks issuer/acceptor current Formation capability and distinct
  accounts; locks token row then compares current digest and DB clock.
  One winner, binds acceptor and clears digest. Return false uniformly on
  invalid. Rollback if acceptance write fails. For replay after success,
  authorize/read the actual domain acceptance using existing operation and
  receipt before attempting consumption; receipt must not contain token.
- `invitation_token_reissue(invitation,issuer)`: only valid active token,
  rotate digest + generation atomically, previous token immediately invalid.
  Preserves original expiry (does not implicitly extend the seven-day
  invitation); new invitation uses new ID. No revival after cancel/consume/
  expire. This is a conservative local interpretation; confirm if a future
  reissue should extend invitation lifetime. `invitation_token_cancel` marks
  terminal and removes digest; already consumed is not cancelled here.
  Actual selection waiting (separate 7d), acceptance withdrawal, decline
  and invitation cancel/selection-state separation are R2-A domain rules.

### Transport and secret store boundary

Only return raw issuance/reissue secret over a trusted response **after
commit**; never put it in receipt, ordinary outbox, notification, arbitrary
log, DB statement literal, URL query or request analytics. Use bound SQL
parameters and suppress parameter/error logging; local test uses psql extended
protocol with `log_parameter_max_length=0` and
`log_parameter_max_length_on_error=0`, never prints tokens. No public URI/
HTTP/landing path is installed, so exact fragment/deep-link transport still
needs owner/technical approval (#87 §3.2). Raw token is not recoverable
from digest; lost issuance response requires explicitly authorized reissue,
not returning a raw secret from a receipt. Reissue is not the same as
resending the same link.

Ordinary outbox contains only typed identifiers and epochs. For future
same-link resend, SMS/nonmember recipient and actual delivery use a **separate
protected, encrypted delivery-intent secret store** (opaque reference only
in outbox), with narrowly authorized access, expiry/cancel/consume cleanup
and access logging without values. Its encryption/key rotation, retention,
opaque non-account destination model, and resend lifecycle/rate limits must
be reviewed before implementing R2-A delivery. No phone number is collected,
no raw token is persisted here; current account-recipient FK intentionally
does not pretend a nonmember phone number is an account. An actual phone
delivery intent, E.164 normalization/dedupe and 3-minute resend enforcement
are not implemented. No anonymous lookup endpoint or enumeration load/rate
test yet; uniform internal invalid states and private grants are the minimum.

## Execution and remaining dependencies

```sh
bash infrastructure/foundation/local.sh start
bash infrastructure/foundation/local.sh reset
bash infrastructure/foundation/local.sh test
# Immediate predecessor plus preexisting synthetic outbox row preservation
bash infrastructure/foundation/local.sh upgrade-r2-foundation
bash infrastructure/foundation/local.sh test
bash infrastructure/foundation/local.sh stop
```

Requires pinned CLI/local Docker + PostgreSQL client >=16 (psql bind).
Backend foundation CI additionally retains all previous .001/.002/.003
upgrade and R1 SQL/real JWT/Storage checks. The new real-DB suite covers
rollback/dedupe; two-session SKIP LOCKED; transaction separation;
lease reclaim/stale commit and ack; ack-only recovery; unknown/transient vs
permanent failure; account epoch/revocation; expiration/reissue/cancel,
preview/consume rollback/concurrent consume, permissions and storage
nonexposure. No provider or product domain fixture endpoints.

Follow-up evidence: original CI job 156703445456 applied .005 and passed shared/PNG (40/40) and R1 real-JWT checks, then failed before the first Formation SQL assertion. The original harness suppressed stderr, so the PostgreSQL root cause is not established. The follow-up adds allowlisted stage/class/SQLSTATE diagnostics, an unbound nonsecret connection probe, effective logging settings verification and a nonsecret extended-protocol probe. Protected PGOPTIONS remain mandatory for all fixture/token statements. Diagnostic helper unit test and original diagnostic-only syntax check passed locally. Follow-up adapter tests, actual DB/HTTP, clean/upgrade regressions and CI are NOT_RUN locally: pinned CLI unavailable, loopback denied, isolated initdb failed shared-memory permission, then local executor disconnected. Confirm exact PR head CI before merge or consuming the primitives for R2-A.

Remaining blockers: R1 LOCAL_COMPLETE; B6 local contract review, domain
authorization/delivery intent/nonmember recipient, token transport/secret
store, public anti-enumeration rate limit and operational policies above;
formal worker identity/recovery/APNs installation fence (B3/B6/R8),
retention (B9), and actual providers (R8). Inbox/notification destination
allowlist, full invitation/selection/team/safety domains and UI are separate
R2 tasks. No official B6/Gate completion or automatic merge.

## .006 follow-up — local implementation pending execution evidence

- CI job 156712535832: psql 16/basic connection passed, protected PGOPTIONS
  startup failed permission_denied. The specific server GUC context/SET
  privilege must be confirmed by the new safe pg_settings probe on the
  isolated stack. The local-only `local.sh test` checks Docker project
  label, port, admin identity and schema, then uses container admin to set
  role+database defaults for both parameter-log GUCs. No SET grant,
  superuser grant or production migration. Formation sessions verify both
  effective settings and bound protocol, and test a synthetic bound error
  against psql stderr and the isolated server log without printing values.
- .006 extends the existing queue with optional `outbox_commit_with_policy`
  and explicit max-attempt/backoff settings, last failure and deadletter
  timestamp. No operational cap/backoff defaults. The adapter returns a
  retry/committed/stale result so terminal failures are acknowledged after
  commit. Existing .005 primitives remain callable unchanged in shape.
- `invitation_delivery_enqueue` creates typed immutable delivery intent
  (member_push/sms/link_share) in the caller's transaction with a durable
  event UUID dedupe key, opaque recipient reference, invitation generation
  and expiry. SMS/link_share use issuer account as authorization scope,
  not as external recipient. Worker locks sorted issuer/recipient guards,
  then token, then outbox, and rechecks epoch/generation/expiry; fake
  acceptance only records local effect, never actual SMS/Push.
- `invitation_secret_put/get` encrypt the token and optional normalized
  phone together using pgcrypto AES256 with a supplied synthetic 256-bit
  runtime key, never stored in DB. Separate private ciphertext only,
  generation-bound, current issuer eligibility and expiry rechecked.
  Rotation/cancel/consume/explicit expiry update delete ciphertext in the
  same transaction; natural expiry blocks reads and explicit
  `invitation_secret_purge_expired` removes expired rows. No production
  key custody, phone retention duration, resend throttle, endpoint or
  real phone collection selected. Same-link resend is read-only retrieval
  of current ciphertext; rotation is a separate new generation.
- `inbox_project/list/mark_read/revoke` are private account/epoch-scoped
  projections; destination kind allowlist invitation/invitation_batch/team,
  opaque ID only, immutable first read timestamp, separate from fake result.
  Domain producers must hold complete guard/domain locks and explicitly
  revoke on relationship loss. Actual relationship authorization, paging,
  mute and public session-bound DTOs belong to R2-A~E.
- Recommended token transport for Owner review: URL fragment with no
  query/path bearer, client extracts and submits only over protected
  authenticated request body; alternatively opaque short-lived handoff ID
  exchanged for a token under rate limit. Neither public transport is
  activated. Owner approval and production key custody remain BLOCKED.
- Added real DB scenarios for concurrent enqueue and atomic receipt,
  precommit crash, both revocation/commit orders, rotation/acceptance,
  inverse sorted guards, retry cap, encrypted same-link retrieval and
  stale generation, and inbox isolation/read replay/revocation.
- Execution at follow-up: local preflight failed pinned CLI and home;
  independent initdb failed shmget permission; environment disconnected.
  New DB, log canary, clean/upgrade and R1-A/B/C retest NOT_RUN. Do not
  interpret code or previous CI as execution evidence for this head.
