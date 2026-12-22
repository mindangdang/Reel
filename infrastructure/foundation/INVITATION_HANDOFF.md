# R2-A Invitation Backend Handoff

Baseline: `main` `2a31527c0ebddde551e7046c8f15a7742e8479d0`
(PR #90 merged, R1 `LOCAL_COMPLETE`, R2-0 Foundation reused).
Branch: `phase4/invitation-backend`.

This is Gate 2a isolated local implementation only. Fake/local delivery is
not SMS, APNs, PASS, staging, device, provider, B3/B4/B6/B9, or official
Gate verification.

## Implemented APIs

| API ID | Status | Code location | Evidence |
|---|---|---|---|
| TEAM-01 | IMPLEMENTED | `public.invite_link_create(uuid,text)` in migration `.007`; Edge `supabase/functions/invitation/index.ts` action `create_link` | DB link lifecycle/replay test; HTTP Edge test in CI suite |
| TEAM-02 | IMPLEMENTED | `public.invite_send_phones(jsonb,uuid,text)`; Edge action `send_phones` | DB member/nonmember, duplicate, blocked, resend/reissue tests; HTTP Edge test in CI suite |
| TEAM-03 | IMPLEMENTED | `public.invite_preview(text)` | DB anon valid/expired/invalid and rate-limit tests; HTTP anon test in CI suite |
| TEAM-04 | IMPLEMENTED | `public.invite_respond(text,text,uuid)`, `public.invite_respond_member(uuid,text,uuid)`, `public.invite_withdraw(uuid,uuid)` | DB accept/decline/withdraw, duplicate, concurrency tests; HTTP accept/withdraw/member tests in CI suite |
| TEAM-05 | IMPLEMENTED | `public.invite_batches(uuid,integer)`, `public.invite_manage(text,uuid,uuid,bigint,uuid,text)` | DB cancel/close/resend/reissue/revision/idempotency tests; HTTP Edge resend/reissue test in CI suite |
| TEAM-06 | IMPLEMENTED | `public.invite_acceptances(uuid)` | DB inviter-only list, verified-demographics and expiry tests; HTTP list test in CI suite |
| TEAM-08 | IMPLEMENTED | `public.invite_wait_status(uuid)` | DB waiting/withdrawn/not-selected/expired tests; HTTP wait test in CI suite |
| Relation photo | IMPLEMENTED | `public.formation_photo_access(uuid)`; `profile-photo` Edge read fallback | DB relation/candidate-disclosure/terminal tests; HTTP byte-read test in CI suite |
| Inbox | IMPLEMENTED | `public.formation_inbox_list(integer)`, `public.formation_inbox_mark_read(uuid)` | DB member invite/notification inbox tests; HTTP member inbox test in CI suite |

TEAM-07 selection/team creation, TEAM-09~14, R2-C conditions, R2-D public
safety APIs, and R2-E UI are out of scope and were not implemented.

The implemented DTO is the R1-style camelCase technical contract
(`inviteBatchId`, `invitationId`, `acceptanceId`, `waitExpiresAt`,
`state='waiting'`). The api-catalog snake_case field names and
`waiting_choice` label are candidate contract names; R2-E/B4 must either
adopt this DTO explicitly or add a translation layer with contract tests.

## REUSE / EXTEND / NEW

### REUSE

- `live_subject`, domain account mapping, account guard/epoch, and
  `account_capability.formationAllowed`.
- Receipt lookup/store and canonical operation table.
- Invitation token issue/reissue/cancel/preview/hint/consume primitives.
- Protected delivery secret put/get and generation invalidation trigger.
- Transactional outbox enqueue/claim/lease/fence/commit/ack.
- Local inbox projection allowlist.
- Profile media attestation and private Storage bucket split.

### EXTEND

- `invitation_delivery_intent.attempt`: same-generation resend is a new
  dispatch attempt. Outbox revision is `generation * 1000000000 + attempt`.
- `delivery_lock_current`: when a domain invitation exists, worker commit
  also rechecks batch/invitation state, channel, target, block, same-team,
  member Formation capability, generation, expiry, and secret existence.
- `profile-photo` Edge: read-only fallback from own-photo access to
  `formation_photo_access`; upload remains own-photo only.
- Local worker: `invitation-worker.ts` resolves the protected secret before
  fake SMS/link-share commit; unresolvable secret becomes `rejected`, never
  `accepted`.

### NEW

- `invite_batch`, `invitation`, `invite_acceptance`.
- `formation_block` private pair boundary for R2-D.
- `formation_active_team_pair` pair-uniqueness/count boundary for R2-B.
- Local invitation config and atomic fixed-window rate-limit config/buckets.
- Invitation Edge boundary that forwards the caller JWT and injects only
  the server runtime secret key.
- Private selection-consumption and expiry-maintenance contracts.

## State transitions and DB invariants

| Current state | Action | Precondition | Next state | Side effect |
|---|---|---|---|---|
| none | create link/phone | inviter Formation-allowed; phone count 1..5; no self/duplicate active target | invitation `open`, batch `open` | token digest, protected secret where needed, delivery intent/outbox, member inbox |
| invitation `open` | preview | current token digest, batch open, issuer Formation-allowed | unchanged | nickname/state only; rate bucket increments |
| invitation `open` | accept | explicit authenticated accepter, before 7-day deadline, not self/blocked/same-team, issuer Formation-allowed | invitation `accepted`, acceptance `waiting` | token consumed once, separate 7-day wait, inviter notification |
| invitation `open` | accept with existing waiting pair | same inviter/accepter already waiting | invitation `accepted` pointing to existing acceptance | token consumed, no second waiting row |
| invitation `open` | decline | explicit authenticated decliner before deadline | invitation/acceptance `declined` | token cancelled, inviter notification, re-accept requires new invite |
| acceptance `waiting` | withdraw | accepter only, before wait deadline | acceptance/invitation `withdrawn` | inviter notification, re-accept requires new invite |
| invitation `open` | individual cancel | inviter only | invitation `cancelled` | token/secret/inbox revoked; existing waiting acceptance is not ended |
| invitation `open` | resend | inviter only, at least 3 minutes since last dispatch | invitation `open`, same generation/link | new dispatch attempt/intent |
| invitation `open` | reissue | inviter only, before original deadline | invitation `open`, generation + 1 | old token immediately invalid, expiry unchanged, new secret/dispatch attempt |
| invitation `open` | expiry | DB clock reaches `expires_at` | invitation `expired` | secret deleted, member inbox revoked |
| acceptance `waiting` | wait expiry | DB clock reaches `wait_expires_at` | acceptance/invitation `expired` | one `not_selected` notice to accepter |
| batch `open` | close/cancel | inviter only | batch `closed`/`cancelled`; open invitations `cancelled`; waiting acceptances `not_selected` or `expired` | one unselected notice per affected accepter |
| acceptance `waiting` | R2-B selection consume | caller locks below, both Formation-allowed, no block/same-team, both active-team counts < 4 | acceptance/invitation `selected` | active pair registry row, accepter notification; batch remains open |

DB-enforced invariants include:

- Batch/invitation/acceptance composite foreign keys and inviter consistency.
- Invitation ID/issuer foreign key to the R2-0 token row.
- Partial unique open invitation by `(inviter, target_phone_digest)`.
- Partial unique open invitation by `(inviter, target_account)`.
- Partial unique waiting acceptance by `(inviter, accepter)`.
- Unique responded-token digest for bound duplicate-response identification.
- Unique active team pair and unique selected team ID in the pair registry.
- Kind/channel/target shape checks; revision and dispatch-attempt checks.
- RLS enabled and no client table grants on every private table.

Invitation/acceptance/waiting rows do not occupy an active-team slot. Only
`formation_active_team_pair` counts toward the four-team limit warning and
selection limit.

## Lock order, transaction, and authorization boundaries

Canonical order:

`live Auth session -> inviter advisory lock -> complete sorted account guards
-> batch -> invitation(s) -> acceptance(s) -> token row(s) -> receipt
advisory/row -> rate bucket -> outbox/delivery intent/inbox`

- Mutations lock participating guards `UPDATE`; reads that project a
  relationship lock the actor guard and recheck current capability.
- State, deadline, relationship, block, same-team, and capability are
  rechecked after locks using the DB clock.
- Receipt replay happens only after current actor/relationship authorization
  and returns a current authorized projection, not a stale secret-bearing
  snapshot.
- Same idempotency key plus different semantic payload returns
  `IDEMPOTENCY_KEY_CONFLICT` (`PT422`).
- Domain state, receipt, operation, delivery intent, outbox, and inbox
  projection commit or roll back in one DB transaction. External I/O is
  never performed while DB locks are held.
- Client-submitted account IDs are never authentication evidence. The actor
  is resolved from the live Auth session to the opaque domain account.
- PASS/face-incomplete but registration-complete normal accounts may invite
  and accept. Restricted, underage, deletion-pending, revoked, and
  registration-incomplete accounts cannot perform Formation mutations.
- Preview returns nickname/state only. Waiting/selected relations return
  nickname, general profile photo reference, and PASS-verified age/gender
  only. Declared age/gender and verification/face originals are never
  returned to another account.
- Candidate-photo disclosure does not govern Formation photo access.
- Token transport is URL fragment only (`#invite_token=...`) and API
  submission is request body only. Domain tables store token digest and
  keyed phone digest; raw token/phone are only in encrypted delivery secret
  ciphertext and the one-time trusted creation/reissue response.
- Receipt, outbox, inbox, rate buckets, logs, and error envelopes must not
  contain raw token, raw phone, or runtime secret key.
- Public preview/respond invalid, cancelled, consumed, forged, blocked,
  same-team, and unavailable-issuer cases use uniform `INVITE_INVALID`.
  Expired invitations use `INVITE_EXPIRED` only within the preview/respond
  contract.
- Rate limiting is atomic fixed-window DB enforcement. Numeric values in
  `formation_rate_config` are local configuration only, not PSD-07 policy.

## R2-B consumption contract

R2-B must not create a Team by updating `invite_acceptance` directly.

Caller transaction obligations for
`reel_private.formation_acceptance_consume_selection(
  p_batch, p_acceptance, p_inviter, p_accepter, p_team)`:

1. Resolve the inviter from the live session; never trust a client account ID.
2. Take `formation_advisory_inviter(inviter)`.
3. Lock inviter and accepter guards `UPDATE` in sorted order.
4. Lock the batch row `UPDATE`.
5. Create the Team row in the same transaction.
6. Call the consume function. It locks acceptance/invitation/token, rechecks
   waiting state/deadline/capability/block/same-team/limit, inserts the
   active pair registry row, marks acceptance/invitation `selected`, and
   enqueues the accepter notification.
7. Commit Team creation and acceptance consumption atomically. Any failure
   rolls back both.

Team dissolution in R2-B must delete the corresponding
`formation_active_team_pair` row in the same transaction that dissolves the
team, under the inviter/participant guard discipline it defines. If R2-B
replaces the registry with its own team-membership schema, it must replace
`formation_same_active_team` and `formation_active_team_count` in the same
migration before enabling selection; otherwise same-team and limit checks
can drift.

R2-D block writer must insert into `formation_block` and cascade existing
open invitations, waiting acceptances, photo access, inbox projections, and
existing two-person teams under the same advisory/guard/domain lock order.
Unblocking must not restore terminated invitations, waits, or teams.

## Tests run

Local isolated PostgreSQL 17.12 with Supabase auth/storage stubs:

- Clean migration application `.001` through `.007`: PASS.
- Forward upgrade `.006` fixture to `.007`, existing delivery intent becomes
  `attempt = 1`: PASS.
- `tests/foundation.sql`: PASS.
- `tests/identity.sql`: PASS.
- Node unit suites (`shared`, PNG validation, PG diagnostic, local worker,
  invitation worker): 46 PASS.
- `tests/invitation-db.mjs`: 19 checks PASS, covering grants/RLS, secret
  fail-closed, link/phone lifecycle, disclosure/photo, batch close,
  decline/cancel/reissue/resend/expiry, member/nonmember uniformity,
  duplicate prevention, blocked/same-team boundaries, capability, rate
  limits, worker secret/cancel, selection consumption, acceptance expiry,
  secret nonexposure, same-token/accept-cancel/accept-reissue/duplicate
  phone/withdraw-selection/revoke-accept concurrency, rollback, and
  idempotency-key conflicts.

Not run locally because Docker/Supabase stack is unavailable in this
environment:

- `tests/formation-db.mjs`: NOT_RUN locally; wired into `local.sh test`.
- `tests/http-smoke.mjs`: NOT_RUN locally; wired into `local.sh test`.
- `tests/profile-http.mjs`: NOT_RUN locally; wired into `local.sh test`.
- `tests/invitation-http.mjs`: NOT_RUN locally; wired into `local.sh test`.
  This is the real Auth/PostgREST/Edge/Storage verification path for CI.
- Full `local.sh reset/test` and upgrade matrix: NOT_RUN locally; CI required.

`local.sh start` creates `supabase/functions/.env` with a synthetic local
`REEL_INVITATION_SECRET_KEY` if absent. The invitation HTTP fixture writes
only the SHA-256 digest verifier into
`formation_invitation_config.secret_key_digest`. The raw key is never stored
in the DB.

## Unresolved technical issues

| ID | Priority | File:Function | Expected | Actual | Reproduction | Required Fix | Regression Test |
|---|---|---|---|---|---|---|---|
| INV-R2A-01 | P1 | migration `.007`: `formation_require_secret_key`; Edge `invitation/index.ts` | Production key custody, provisioning, and rotation are defined before real collection | Local Edge env key plus DB digest verifier only; rotation breaks old secret decryption and phone HMAC dedupe | Rotate `REEL_INVITATION_SECRET_KEY` after creating an SMS invite; secret get/resend and duplicate phone detection fail | Gate 2/R8 key-management design, verifier provisioning, dual-key rotation/re-encryption, phone-digest migration, and DB/API parameter-log suppression for authenticator/authenticated/anon/service_role | Create SMS invite, rotate key, resend same link, duplicate phone still deduped |
| INV-R2A-02 | P1 | migration `.007`: `formation_member_for_phone` | Member/nonmember branching uses the canonical verified phone identity | Only confirmed `auth.users.phone` is mapped to a domain account | Register/verify a phone outside Auth phone, then invite it; channel is SMS instead of member Push | Decide canonical phone identity source/table and migration from PASS/Auth; keep response uniform | Member, nonmember, restricted, blocked, and phone-changed cases return same response shape with correct internal channel |
| INV-R2A-03 | P1 | migration `.007`: `formation_block` | R2-D block writer terminates in-progress invite/wait/team and revokes photo/inbox | R2-A checks the pair table, but no writer/cascade exists | Insert a block row for a waiting pair; respond/photo are blocked, but acceptance remains `waiting` until close/expiry | Implement R2-D SAFETY writer/cascade under advisory/guard/domain locks; no restore on unblock | Block during open invite, waiting, selected team, photo read, inbox list, and worker commit |
| INV-R2A-04 | P1 | migration `.007`: `formation_active_team_pair`, `formation_acceptance_consume_selection` | R2-B Team schema and pair registry cannot drift | Registry is a boundary; no Team table/dissolution writer exists yet | Create a team outside consume contract; same-team/limit checks do not see it | R2-B must use consume contract and delete pair on dissolution, or atomically replace check functions with team schema | Selection at limit, duplicate pair, dissolve/re-form, withdraw-vs-select |
| INV-R2A-05 | P2 | migration `.007`: `formation_rate_consume`, `invite_preview` | Public endpoint limiting uses trusted source identity and approved PSD-07 numbers | Atomic DB buckets use global/actor subjects and local numbers; global preview bucket can deny legitimate previews under flood | Exhaust `invite_preview_global`; valid preview returns `RATE_LIMITED` | B3/PSD-07 gateway/source identity, bucket dimensions, and operational numbers; do not trust client IP headers | Concurrent preview/respond flood, legitimate actor isolation, retry-after behavior |
| INV-R2A-06 | P2 | migration `.007`: `formation_link_url` | Production invite link opens web/app landing with fragment token | Local base is `reel://invite`; universal link/web landing are R7/R8 | Inspect created `linkUrl`; no production domain/association exists | Configure approved link base and landing handoff without moving token to path/query | Link opens landing, fragment extracted to body, no token in logs/referrer |
| INV-R2A-07 | P2 | migration `.007`: `invite_link_create`, `invite_manage` replay | Client contract explicitly handles lost issuance response | Same-key replay returns IDs/state with `linkUrl=null`, `reissueRequired=true`; raw link is not stored in receipt | Create link, lose response, retry same key | R2-E client must prompt explicit reissue; do not store raw token in receipt | Replay does not rotate token; explicit reissue invalidates old link |
| INV-R2A-08 | P2 | migration `.007`: `invite_batches`, `formation_inbox_list` | Stable pagination for large batch/inbox histories | Limit-only newest-first lists, maximum 100 | Create more than 100 batches/events; older rows are unreachable | Add cursor contract and index-backed paging in R2-E/B4 | Page through batches/inbox without duplicates or skips under concurrent inserts |
| INV-R2A-09 | P2 | migration `.007`: `formation_notify`; `.006`: `inbox_project` | Notification recovery policy is defined when recipient is temporarily restricted/revoked | Outbox is recorded, but inbox projection is skipped if recipient is not profile-allowed at enqueue; worker can terminal-unauthorize it | Restrict accepter, close batch, restore accepter; not-selected inbox row is absent | B6/B9 decide inbox projection/recovery and epoch semantics | Restricted-at-enqueue then restored recipient sees or deliberately does not see notice exactly once |
| INV-R2A-10 | P2 | migration `.007`: `formation_expire_due` | Trusted scheduler/worker identity periodically expires invitations/waits and purges secrets/rate buckets | Private maintenance function exists; no scheduler or production worker identity | Let invitation/wait expire without relevant read/mutation; stored state remains open/waiting until maintenance or relevant access | B6 worker identity, schedule, lease/fence, and retention policy | Concurrent maintenance and accept/withdraw/select; exactly one expiry notice |
| INV-R2A-11 | P2 | `invitation-worker.ts`; migration `.007`: `formation_dispatch_state` | Real provider outcome and unknown-result reconciliation are defined | Deterministic local fake adapter only; `sent` means local effect accepted | Inspect dispatch state after worker accepted; no SMS/APNs was sent | R8 provider adapter, stable dedupe key, unknown reconciliation, APNs/SMS fences | Provider accepted/rejected/unknown/timeout and cancel-before-commit cases |
| INV-R2A-12 | P2 | migration `.007`: phone digest/secret tables | Phone retention, deletion, and purge schedule are approved | Encrypted phone is deleted on terminal token transitions/expiry maintenance; no B9 retention duration or account-deletion cascade yet | Delete inviter account through future flow; invitation/phone cleanup is undefined | B9 retention/deletion cascade and purge schedule | Account deletion, batch expiry, cancel, decline, accept secret deletion |
| INV-R2A-13 | P2 | migration `.007`: `invite_acceptances` | Client contract states whether terminal acceptances are included | List includes waiting and terminal acceptances with explicit state | Decline/withdraw, then list acceptances; terminal row remains | R2-E/B4 clarify filter or client filters `state='waiting'` | Waiting-only UI count and terminal history behavior |
| INV-R2A-14 | P2 | migration `.007`: `formation_respond_internal`, `invite_manage` | Failed abuse attempts consume rate-limit budget | Envelope errors commit bucket increments; raised PT409/PT422 errors roll the increment back | Set a small limit and repeat self-accept or version-conflict manage calls | Decide which failures count; convert those paths to envelope returns or use a separate rate-limit transaction | Success, envelope-error, and exception-error bucket counts and 429 reachability |
| INV-R2A-15 | P2 | migration `.007`: `formation_respond_internal` decline | Declining a second invitation while already waiting has explicit product meaning | Second invitation records `declined` and notifies inviter; original waiting acceptance remains | Accept link 1, decline link 2 from same inviter, inspect acceptances/notifications | Owner/R2-E decision: no-op, return existing waiting, or keep separate declined record | Decline-while-waiting state, notification, and wait-status consistency |
| INV-R2A-16 | P2 | `local.sh` `upgrade-r2a`; `.github/workflows/backend-foundation.yml` | CI directly verifies immediate `.006` predecessor upgrade | `upgrade-r2a` exists and standalone `.006` fixture upgrade passes, but workflow still runs upgrade paths from `.001`–`.004` only | Inspect workflow; no `upgrade-r2a` step | Add workflow step if permission allows, or record why existing paths are equivalent | CI `.006` fixture to `.007` then invitation DB/HTTP tests |
