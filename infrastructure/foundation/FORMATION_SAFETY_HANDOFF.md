# R2-D Block/Report (Formation Safety) Backend Handoff

Baseline: `main` `a5f1bd5b5707b40dfb08d40e9292a1f124b2a5cd` (PR #94 and
PR #95 merged; R1, R2-0, R2-A, R2-B and R2-C `LOCAL_COMPLETE`).
Branch: `phase4/formation-safety`. Migrations:
`supabase/migrations/202612220013_formation_safety.sql` +
`202612220014_formation_safety_review_hardening.sql` (forward-only;
`.001`~`.012` unmodified; `.014` is the independent-review fix for
the suppressed-invitation dispatch-state oracle). Tests: `tests/safety-db.mjs` (21 checks),
`tests/safety-http.mjs`, `local.sh upgrade-r2d`.

This is Gate 2a isolated local implementation only. Fake/local delivery
is not SMS, APNs, PASS, staging, device, provider, B3/B4/B6/B9, or
official Gate verification. R2-D local completion is not R2
`LOCAL_COMPLETE`, official B6 completion, or Gate 2/3 GO. Real
providers remain R8. R2-E owns SwiftUI, R2-F owns internal E2E, R4 owns
candidate exclusion, R5/R6 own Group/Appointment/Friendship/Credit
cascade policy; none of those are implemented here.

Scope implemented: SAFETY-01 (report submit), SAFETY-02 (block/unblock
with the atomic Formation cascade), SAFETY-03 (own block list and own
report status), the event-aware inbox relation backstop, worker
dispatch revalidation for relation notices, and closure of
INV-R2A-03, TEAM-R2B-01, TEAM-R2B-08 and COND-R2C-08 (see
"Dependency dispositions"). SAFETY-04 (contact-hash sync) is out of
scope and not implemented.

Confirmed policy (R2 Q5-B): block is directional, but Formation access
enforcement is bidirectional while either direction exists. Block
rejects new invite/accept/choose, terminates in-progress invitations
and selection waits, auto-dissolves the existing two-person Team with
the blocked partner, and blocks partner profile/photo access. Unblock
never restores terminated invitations, waits, Teams or approvals;
re-formation requires a new explicit procedure and is possible only
when both directional blocks are gone. Report alone causes no
immediate Formation sanction. Block existence is never directly
exposed to the blocked party; responses stay uniform.

## Implemented APIs

| API ID | Status | Code location | Evidence |
|---|---|---|---|
| SAFETY-02 block | IMPLEMENTED | `public.safety_block(uuid,uuid)` in migration `.013` | DB directional/duplicate/cascade/rollback/race checks; HTTP block + relation-surface closure in CI suite |
| SAFETY-02 unblock | IMPLEMENTED | `public.safety_unblock(uuid,uuid)` in `.013` | DB directional/duplicate/non-restoration/re-formation checks; HTTP unblock + new-Team check in CI suite |
| SAFETY-01 | IMPLEMENTED | `public.safety_report_submit(uuid,text,jsonb,text,uuid)` in `.013` | DB independence/privacy/validation/idempotency checks; HTTP report + target-list privacy in CI suite |
| SAFETY-03 | IMPLEMENTED | `public.safety_blocks_reports()` in `.013` | DB own-list/no-incoming-block/no-target-in-report checks; HTTP list shape checks in CI suite |
| SAFETY-04 | NOT_IMPLEMENTED (deferred) | — | Contact-hash sync is out of R2-D scope; no code added |

The DTO is the R1/R2-A/B/C camelCase technical contract. The
api-catalog snake_case names and shapes are candidate contract names;
R2-E/B4 must either adopt this DTO explicitly or add a translation
layer with contract tests (SAFE-R2D-02).

### DTO shapes

- Block/unblock response: `{block:{targetUserRef, state:'blocked'|
  'unblocked', blockedAt}}`. `blockedAt` is the directional row's
  creation time, or null when unblocked. The reverse direction is
  never revealed.
- Report response: `{report:{reportId, state, createdAt}}` where
  `state` is `'submitted'|'under_review'|'resolved'|'rejected'`
  (only `submitted` is produced in R2-D; transitions are an operations
  workflow, SAFE-R2D-03).
- SAFETY-03 response: `{blocks:[{targetUserRef, nickname, blockedAt}],
  reports:[{reportId, state, createdAt}]}`. Blocks are the caller's
  own directional blocks only, newest first, capped at 100; nickname
  only, no photo reference. Reports carry no target, reason or
  statement fields. Cursor pagination is deferred to the B4 freeze
  (SAFE-R2D-02).
- Report request: `p_target_user_ref`, `p_reason_code`,
  `p_context` (null or `{"team_id": uuid}` only), `p_statement`
  (null or 1–2000 chars, no control characters except newline/tab),
  `p_idempotency_key`. Group/message/moment context and attachments
  are rejected with `PT422` rather than silently dropped, because no
  current domain can authorize them (SAFE-R2D-03).

### Error contract

Errors are raised as SQLSTATE `PT<http-status>` with the code as the
message, matching the existing Foundation convention.

- `PT422 VALIDATION_FAILED`: NULL/self target, NULL idempotency key,
  reason-code shape (`^[a-z][a-z0-9_]{0,63}$`, technical format only;
  taxonomy undecided), statement bounds/control characters, unknown
  context keys or non-UUID `team_id`.
- `PT404 RESOURCE_NOT_FOUND`: nonexistent target account, report
  context Team that is not exactly the reporter+target pair (any Team
  state is acceptable evidence), revoked actor. Indistinguishable by
  design.
- `PT403 ACCOUNT_RESTRICTED` / `PT403 REGISTRATION_INCOMPLETE`: actor
  capability via the existing `formation_require_formation`, same as
  every other R2 writer. Whether restricted accounts need a safety
  exception is undecided (SAFE-R2D-04); R1 Q6-B status guidance plus
  general-function denial is the current canon.
- `PT422 IDEMPOTENCY_KEY_CONFLICT`: same key reused with a different
  canonical payload (report reason/statement/team; block/unblock
  payload is the target alone).
- `RATE_LIMITED` error envelope (HTTP 429 shape in the envelope):
  `safety_block_actor` 60/hour shared by block+unblock,
  `safety_report_actor` 30/hour. These are local technical bounds
  only, not PSD-07 policy (SAFE-R2D-05). A limited attempt commits
  only the rate bucket; no receipt, so the same key may retry later.
- Blocking a restricted, incomplete or revoked target is allowed when
  the account exists; the target's state is never revealed. Duplicate
  block/unblock is idempotent success. Receipt replay returns the
  current directional/report projection, never a stale relation
  payload.

## REUSE / EXTEND / NEW classification

| Class | Item |
|---|---|
| REUSE | `reel_private.formation_block` (`.007`), `formation_pair_blocked`, `formation_advisory_inviter`, `formation_lock_guards`, `formation_require_formation`, `formation_expire_invitation`, `formation_expire_acceptance`, `formation_propagate_acceptance_terminal`, `formation_notify`, `formation_revoke_invitation_inbox`, `formation_team_dissolve_internal(team, blocker, 'block_cascade')`, receipt/operation/rate/outbox/inbox primitives |
| EXTEND | `formation_team_dissolve_internal` also revokes the `formation.invitation.selected` notice (TEAM-R2B-08); event-aware `formation_inbox_relation(actor,kind,destination,event)` + list/mark-read; `delivery_lock_current` revalidates relation notices at worker commit/reauthorize; phone invitation to a known blocked member is stored suppressed-open with a dead token and uniform surfaces; `invite_manage` resend/reissue mimic progression for suppressed invitations; `formation_dispatch_state` masks suppressed dispatch as `sent` |
| NEW | `reel_private.safety_report` table, SAFETY-01..03 RPCs, `safety_pair_advisories`, `safety_terminate_pair`, `safety_revoke_relation_inbox`, safety rate scopes |

## Schema

- `formation_block(blocker, blocked, created_at)`, PK
  `(blocker, blocked)`, `blocker <> blocked` (`.007`, unchanged).
- `safety_report(id, reporter, target, reason_code, statement,
  context_team_id, state, created_at)`; reporter <> target; state in
  `submitted|under_review|resolved|rejected`, default `submitted`;
  indexes on `(reporter, created_at)` and `(target, created_at)`.
  RLS enabled, no policies; no client-role grants on either table.
  The statement is stored only as private operations evidence: it is
  absent from receipts (the canonical carries only a statement
  fingerprint keyed by the idempotency UUID), outbox, inbox and
  every projection. Note the idempotency UUID is itself stored in
  the receipt/operation rows, so a leaked receipt still allows
  guessing short statements against the fingerprint
  (SAFE-R2D-11); the statement row is the primary evidence either
  way. Deployment
  must keep log-parameter redaction (`log_parameter_max_length=0`)
  so statements do not reach server logs (SAFE-R2D-03). Retention/deletion policy is undecided
  (SAFE-R2D-03).

## Block cascade transaction

One transaction, canonical lock order, never reversed:

1. Live actor session via `formation_actor_account()`.
2. Inviter advisory locks for **both** pair members, sorted by
   account id (`safety_pair_advisories`). Every pair writer takes the
   inviter advisory of one pair member and/or the account guards of
   the pair members, so holding both advisories plus both guards
   serializes invite issue/respond/withdraw, choose, leave,
   profile/condition writes and photo authorization against the
   cascade. The affected domain set is computed only after these
   locks; there is no routing snapshot and no lock-set growth.
3. Complete sorted account guards `UPDATE` for actor+target.
4. Actor capability and target existence revalidation.
5. Domain rows batch → invitation → acceptance → token → team,
   deterministic id order.
6. Receipt lookup/rate bucket (duplicate block/unblock consumes no
   rate budget, so the heal cascade cannot be rate-limited away),
   then operation/outbox/inbox writes during/after the cascade.

Cascade transitions (`safety_terminate_pair`, after inserting the
directional block row; it also runs on duplicate block so a
pre-existing fixture row is healed):

| Domain | Transition | Preserved state |
|---|---|---|
| Waiting acceptance (pair, either direction) | `not_selected` with generic terminal reason; accepted invitations propagate; exactly one `formation.invitation.not_selected` notice to the accepter unless the accepter is the blocker; expired waits take the existing expiry path | Other accepters in the batch; batch stays open |
| Open pair invitation (known target) | Token cancelled, delivery secret deleted, state `cancelled`, generic terminal reason, batch revision +1, invitation inbox revoked, no new notice; expired invitations take the expiry path | Link invitations with no known recipient stay valid for other recipients; the blocked pair still cannot respond |
| Active pair Team | `formation_team_dissolve_internal(team, blocker, 'block_cascade')`: Team `disbanded`, registry row deleted inseparably, team-destination inbox revoked, exactly one `formation.team.disbanded` notice to the non-blocker | Selected acceptance evidence; other Teams of both members |
| Team profile/condition | Not written, not deleted | Profile/version/approval/state rows preserved exactly as audit-only evidence; an approved condition on a disbanded Team is not a usable R4 snapshot |
| Relation inbox | `accepted`/`selected` acceptance-aggregate notices revoked | Termination notices (`not_selected`, `disbanded`) remain listable/markable |

Terminal reasons are deliberately generic (`cancelled`/
`not_selected`); the block row plus operation/receipt records are the
audit trail. Any failure rolls back the whole transaction, including
the block row and receipt; the same idempotency key retries cleanly
(forced-failure DB check).

Phone invitation to a known blocked member: stored suppressed-open
with an internal `suppressed_at` marker column (`.014`; `.013` used
`terminal_reason`, which termination transitions overwrote) — state
stays `open` so batch/invitation projections, duplicate detection
(`DUPLICATE_REQUEST`) and inviter cancel (revision parity) are
uniform, while the token is cancelled, the secret deleted, and no
delivery intent or inbox projection exists. Dispatch projection
mimics normal worker latency: `queued` for 5 seconds after each
(mimicked) dispatch attempt, then `sent`, so send/resend/reissue
responses and immediate batch projections match a normal invitation
whose worker has not committed yet; the marker survives
cancel/expire/close, so the delivered `sent` state also survives
termination. A residual timing difference remains if the real
worker commits materially faster or slower than the window.
`invite_manage` resend/reissue mimic the normal too-soon/attempt/
revision progression without creating a token, secret, intent or
inbox row, even after unblock, so the invitation can never revive;
respond requires a live token digest and stays `INVITE_INVALID`.
The marker is never projected, and the block cascade (including
duplicate-block heal) does not terminate suppressed invitations,
whose state change would reveal the block. (Independent review P1s:
the earlier stored-cancelled design leaked the block through batch
projection, duplicate-send and resend surfaces; the `.013`
suppressed-open design still leaked it through instant `sent`
dispatch state, marker loss on termination, and heal-cascade
cancellation — all fixed in `.014` with regression assertions.)

## Relation authorization, inbox and worker revalidation

- Read/write paths (choose, detail, condition, profile, photo,
  summaries, respond, preview, manage dispatch) already enforced
  `formation_pair_blocked`; R2-D adds the writer and proves the races
  against it. Photo authorization re-checks in the Edge function
  before and after byte download with `cache-control: private,
  no-store`; bytes already delivered cannot be recalled
  (SAFE-R2D-06).
- Inbox: `formation_inbox_relation` is now event-aware. Relation
  notices (`selected`, team profile/condition) fail closed when the
  pair is blocked or the Team is not active, and `accepted` fails
  closed when the pair is blocked, even if
  a projection escaped cascade revocation; mark-read then revokes
  instead of confirming. Termination notices remain accessible, as
  does an `accepted` notice after leave/batch-close (historical
  notice; worker dispatch of it is still revalidated, below). The
  old 3-argument form is a fail-closed wrapper for batch/team
  destinations because it cannot distinguish relation from
  termination notices.
- Worker: `delivery_lock_current` revalidates relation notices under
  sorted pair/member guard `SHARE` locks at claim-reauthorize and
  commit. A dispatch either linearizes before the block or observes
  it and commits `unauthorized` with no local effect. Team and
  acceptance state are re-read under the guard locks, so leave and
  batch-close also close relation-notice dispatch. Termination
  notices stay dispatchable. Delivery intents keep the existing
  revalidation (blocked pair invitations have no live intent).

## Report independence

Report creates only the `safety_report` row, operation and receipt:
no block, no dissolution, no invitation termination, no target
notification or outbox event. Block after report and report after
block both work, including concurrently. Same-key replay returns the
same report; a new key is a new submission subject to the rate bound;
duplicate semantics beyond idempotency are undecided (SAFE-R2D-03).

## Dependency dispositions

| ID | Disposition | Evidence |
|---|---|---|
| INV-R2A-03 | RESOLVED | Real block writer + cascade; block-vs-issue/reissue/resend/accept/withdraw races both orders in `tests/safety-db.mjs`; suppressed phone invitation no longer revivable |
| TEAM-R2B-01 | RESOLVED | `formation_team_dissolve_internal(team, blocker, 'block_cascade')` driven by `safety_block`; block-vs-choose/leave races both orders, exactly one dissolution/notice/slot return |
| TEAM-R2B-08 | RESOLVED | Dissolve revokes the `selected` notice scoped by source acceptance aggregate (not batch destination, so sibling Teams from one batch are unaffected); inbox backstop + HTTP inbox assertions |
| COND-R2C-08 | RESOLVED | Block-vs-profile/condition-save/approve/reject races both orders; condition rows preserved audit-only; no approval evidence created after dissolution |

## Tests run

Local isolated PostgreSQL 16 (no Docker in this environment;
migrations `.001`~`.013` applied to a disposable instance):

- `tests/foundation.sql`: PASS. `tests/identity.sql`: PASS.
- `tests/invitation-db.mjs`: 22/22 PASS (one assertion strengthened:
  blocked phone send now has no secret/token and a suppressed-open
  stored invitation; uniform response and no-intent assertions preserved).
- `tests/team-db.mjs`: 22/22 PASS.
- `tests/team-condition-db.mjs`: 28/28 PASS.
- `tests/safety-db.mjs`: 21/21 PASS — grants/RLS, directional and
  duplicate semantics, capability boundaries, open-invitation /
  waiting / Team+condition cascades, non-restoration and explicit
  re-formation, suppressed-send uniformity, report independence and
  privacy, inbox backstop, worker claim-then-block revalidation,
  forced-failure atomic rollback, rate bounds, and real block-writer
  races using independent connections with lock barriers. Both
  linearization orders are staged for issue, reissue, accept,
  withdraw, choose, leave, profile save, condition save, approve,
  photo, mutual block, block/unblock toggle, same-key concurrent
  duplicates, revoke and report; reject and detail are staged in
  one order with the reverse covered sequentially, and resend,
  replay and worker claim-then-block are sequential checks (the
  resend path shares the reissue lock discipline).
- Node unit suites (`shared`, `png-validation`, `pg-diagnostic`,
  `local-worker`, `invitation-worker`): 46/46 PASS.
- Direct `.012` → `.013` upgrade on the isolated instance with a
  pre-existing active Team and approved condition: block cascade
  dissolved the Team (`block_cascade`), registry empty, condition
  state/approvals preserved, report submit worked. PASS.
- Independent review of PR #96 (`.014`): reproduced the
  dispatch-state oracle and unblock-resurrection boundary against
  `.013`, fixed them in `.014`, and re-ran on isolated PostgreSQL
  16: clean `.001`~`.014`, invitation-db 22/22, team-db 22/22,
  team-condition-db 28/28, safety-db 21/21 (with the new oracle/
  heal assertions), foundation/identity SQL PASS, `.012`→`.014`
  upgrade replica with a pre-existing block row (reconciliation
  dissolved the Team, registry empty, approved condition and
  selected acceptance preserved), and `.013`→`.014` suppressed
  marker backfill. `local.sh upgrade-r2d` now seeds the pre-existing
  block row so the reconciliation itself is asserted when run.
- `tests/safety-http.mjs` is wired into `local.sh test` and passed in
  CI (PR #96 `foundation` job, real Auth/PostgREST/Edge stack,
  `local.sh test` five times across clean/upgrade resets), as did
  `tests/formation-db.mjs`. Both were NOT_RUN in the Docker-less
  local environment and are not claimed as local PASS.
- `local.sh upgrade-r2d` is wired into usage but, like
  `upgrade-r2a`/`upgrade-r2b`/`upgrade-r2c`, is not executed by the
  current foundation workflow; the isolated-PG replica above is the
  upgrade evidence (SAFE-R2D-01).

## R2-E / R2-F consumption contract

- R2-E: consume SAFETY-01..03 DTOs above; block/unblock/report are
  idempotency-keyed writes (keep the original UUID on unknown
  outcomes); `RATE_LIMITED` is an error envelope, other errors map
  from `PT<status>`; never render a "you were blocked" state — the
  server deliberately does not disclose it; after block, Team detail
  and condition reads return `RESOURCE_NOT_FOUND`, so navigation must
  treat that as "no longer available", not an error screen.
- R2-F: internal E2E should cover block during waiting selection,
  block with approved condition, unblock non-restoration, and report
  privacy through the real stack; provider-backed delivery stays R8.

## Future responsibilities

- R4: candidate exclusion for blocked pairs at matching start; an
  approved condition on a disbanded Team is never a round snapshot.
- R5/R6: existing 4-person Group/Appointment/escrow/Friendship/Credit
  impact of block is undecided and deferred; R2-D team dissolution
  alone does not invalidate them, and no such cascade exists here.
- R8/Gate 2: canonical verified phone identity for phone invitations
  (identity binding is not invented here), real SMS/APNs providers,
  worker identity (B6), SAFETY-04 contact-hash sync.

## Unresolved technical issues

| ID | Priority | File:Function | Expected | Actual | Reproduction | Required Fix | Regression Test |
|---|---|---|---|---|---|---|---|
| SAFE-R2D-01 | P2 | `local.sh:upgrade-r2d`, `tests/safety-http.mjs` | Direct CI execution evidence for the `.012`→latest upgrade and HTTP suite | Wired into `local.sh`; local Docker-less run NOT_RUN, isolated-PG replica PASS | Run `local.sh upgrade-r2d` and `local.sh test` in CI | Confirm CI job actually executes them; do not claim PASS until observed | CI run on this PR |
| SAFE-R2D-02 | P2 | migration `.013`: SAFETY DTOs | B4-frozen DTO names/shapes and cursor pagination | camelCase technical DTO, 100-row cap, no cursor | Compare api-catalog SAFETY-01..03 with DTO section above | R2-E/B4 adopt or translate with contract tests | R2-E contract tests |
| SAFE-R2D-03 | P2 | migration `.013`:`safety_report_submit` | Report taxonomy, moderation workflow, retention, attachments, group/message/moment context, duplicate semantics | Format-only reason code, `submitted` only, team context only, statement stored as private evidence | Submit report with `group_id` context → `PT422` | Operations-console/R-36 decision, then forward migration | Report validation checks in `safety-db` |
| SAFE-R2D-04 | P2 | migration `.013`: SAFETY RPC capability | Decided safety access for restricted/underage/deletion-pending accounts | Same `formation_require_formation` denial as other R2 writers (`ACCOUNT_RESTRICTED`) | Restrict actor, call `safety_block` → `PT403` | Owner decision on safety exception vs R1 Q6-B | Capability-boundary check in `safety-db` |
| SAFE-R2D-05 | P2 | migration `.013`: rate config | PSD-07 policy numbers for block/report abuse bounds | Local technical bounds 60/h block+unblock, 30/h report | Inspect `formation_rate_config` safety scopes | PSD-07 decision; adjust config only | Rate-bound check in `safety-db` |
| SAFE-R2D-06 | P2 | Edge `profile-photo` | Recall of already-delivered photo bytes after block | Reauthorization before/after download, `private, no-store`; delivered bytes cannot be recalled | Fetch photo, block, bytes already on device remain | Accept residual risk or product decision on client cache purge (R2-E) | Photo race checks in `safety-db` |
| SAFE-R2D-08 | P1 (transferred) | migration `.013`:`safety_terminate_pair` | Block terminates pair invitations issued before the target registered | Phone invitation with `target_account=null` is not matched by the cascade; respond is blocked only while the block exists and the token can revive after unblock | Send SMS to unregistered phone, register target with that phone within the 7-day token life, block: resend/reissue or a delayed worker dispatch still sends SMS to the blocked party (dispatch checks require target_account), and after unblock respond with the original token succeeds | Canonical phone identity (Gate 2/R8); partial secret-key phone re-resolution in invite_manage/worker is possible under the current contract but leaves the unblock-revival path and needs a new safety Edge surface for block-time termination, so it was not half-implemented in R2-D. Blocks real SMS activation and any Gate 2 claim; does not block the R2-D local merge as an explicit P1 transfer (INV-R2A-02 boundary) | New safety-db check once identity resolution exists |
| SAFE-R2D-09 | P2 | migration `.013`:`safety_block`/`safety_blocks_reports` | No account-existence/nickname oracle for arbitrary UUIDs | Nonexistent target `PT404` vs existing success; own block list returns current nickname without prior relation | Block a known-but-unrelated account UUID, read SAFETY-03 | B4/privacy decision: relation-gated target refs or uniform nonexistent response; record residual | Contract test per decided behavior |
| SAFE-R2D-07 | P2 | migration `.013`:`safety_blocks_reports` | Decided block-list disclosure (nickname) | Own blocks list shows target nickname, no photo | Call SAFETY-03 after block | B4/privacy review confirmation | List checks in `safety-db`/`safety-http` |
| SAFE-R2D-10 | P2 | migration `.013`:`safety_block`/`safety_unblock` duplicate path | Abuse bounds cover duplicate requests | Duplicate block/unblock consume no rate budget (heal must not be rate-limited) but each new key writes receipt+operation rows and re-runs cascade locks, so receipt storage and pair lock contention are unbounded | Block, then duplicate-block with 1000 fresh keys; receipt rows grow, bucket unchanged | PSD-07 decision: separate generous duplicate bucket or no-op-duplicate receipt elision with replay semantics preserved | Rate-bound check in `safety-db` |
| SAFE-R2D-11 | P2 | migration `.013`:`safety_report_submit` fingerprint | Receipt leak does not enable statement guessing | Fingerprint is keyed by the idempotency UUID, which is stored in the receipt/operation rows, so short statements are guessable from a leaked receipt | Submit report, recompute fingerprint from stored key, match payload hash | Server-secret HMAC fingerprint or direct statement comparison on replay (needs secret plumbing decision) | Report idempotency checks in `safety-db` |
| SAFE-R2D-12 | P2 | migration `.013` upgrade reconciliation DO block | Online-safe lock ordering during migration | Pair advisories/guards accumulate in one transaction in pair order, not global sorted order, so a concurrent live block writer can deadlock with the migration; a missing guard row aborts it fail-closed | Pre-existing pairs (1,100),(2,3) plus concurrent safety_block(2,3) during migration | Run in a maintenance window (current assumption), or pre-acquire all advisories/guards sorted in a future reconciliation | `local.sh upgrade-r2d` replica |
