# R2-C Team Profile and Matching-Condition Backend Handoff

Baseline: `main` `72f017f` (PR #93 merged; R1, R2-0, R2-A and R2-B
`LOCAL_COMPLETE`). Branch: `phase4/team-conditions`. Migration:
`supabase/migrations/202612220011_team_conditions.sql` (forward-only;
`.001`~`.010` unmodified). Tests: `tests/team-condition-db.mjs`,
`tests/team-condition-http.mjs`, `local.sh upgrade-r2c`.

This is Gate 2a isolated local implementation only. Fake/local delivery
is not SMS, APNs, PASS, staging, device, provider, B3/B4/B6/B9, or
official Gate verification. R2-C local completion is not R2
`LOCAL_COMPLETE`, official B6 completion, or Gate 2/3 GO. Real
providers remain R8. R2-D owns the public block writer/cascade, R2-E
owns SwiftUI, R3 owns the Credit Ledger and R4 owns Matching Rounds;
none of those are implemented here.

Scope implemented: TEAM-11 (team profile save), COND-01 (condition
draft save as a new immutable version), COND-02 (current draft read),
COND-03 (peer approve/reject on the exact current version), the
TEAM-10 projection `teamProfile`/`teamCondition` slots, TEAM-09
per-Team condition state/version, and the TEAM-R2B-07 NULL hardening of
the R2-B internal primitives R2-C consumes.

## Implemented APIs

| API ID | Status | Code location | Evidence |
|---|---|---|---|
| TEAM-11 | IMPLEMENTED | `public.team_profile_save(uuid,text,text,bigint,uuid)` in migration `.011` | DB first-write/projection/notify/both-member edit, CAS and grapheme boundary, concurrent-edit race checks; HTTP profile save + stale-revision 409 check in CI suite |
| COND-01 | IMPLEMENTED | `public.team_condition_save(uuid,bigint,jsonb,jsonb,text,boolean,uuid)` in `.011` | DB first save/auto-approval/canonical schedule, CAS, schedule/activity/region boundaries, concurrent-edit race checks; HTTP condition save + GPS-field 422 check in CI suite |
| COND-02 | IMPLEMENTED | `public.team_condition_get(uuid)` in `.011` | DB draft/summary, past-slot filtering, non-member/disbanded/blocked/revoked denial checks; HTTP draft read + non-member 404 checks in CI suite |
| COND-03 | IMPLEMENTED | `public.team_condition_decide(uuid,uuid,bigint,text,uuid)` in `.011` | DB approve/reject/duplicate/stale-version checks, edit-vs-decide and dissolve/revoke/block races; HTTP peer approve + non-member 404 checks in CI suite |
| TEAM-10 delta | IMPLEMENTED | `reel_private.team_projection(uuid,uuid)` replaced in `.011` | `teamProfile` slot filled from `team_profile`, `teamCondition` summary added; DB projection assertions in profile/condition checks |
| TEAM-09 delta | IMPLEMENTED | `public.my_teams()` replaced in `.011` | `conditionState`/`conditionVersion` added per Team (null until first condition write); DB list assertions; HTTP list assertion in CI suite |

The DTO is the R1/R2-A/R2-B camelCase technical contract. The
api-catalog snake_case names and shapes are candidate contract names;
R2-E/B4 must either adopt this DTO explicitly or add a translation
layer with contract tests (COND-R2C-02).

### DTO shapes

- Team profile (`teamProfile` in the TEAM-10 projection, null until
  first written): `{name, intro, revision, updatedBy, updatedAt}`.
  `intro` is null when unset or saved empty/whitespace-only.
- Condition summary (`teamCondition` in the TEAM-10 projection, null
  until first written): `{state:'awaiting_peer'|'approved'|'rejected',
  version, conditionVersionId, authorRef, myDecision, peerDecision}`
  where each decision is `'approved'|'rejected'|null` for the current
  version only. Unwritten (null) is distinct from `awaiting_peer`.
- COND-01/COND-03 response: `{team, condition, applied:null}` where
  `condition` is the COND-02 draft below and `team` is the TEAM-10
  projection. TEAM-11 response: `{team}`.
- COND-02 response: `{teamId, draft, applied:null}`. `draft` is null
  until first written, otherwise the summary fields plus
  `{schedule:{timezone:'Asia/Seoul',days:[{date,hourSlots:[int]}]},
  activities:[string], regionCode, anywhere, createdAt}`. Past slots
  (Asia/Seoul) are filtered from the returned copy only; the stored
  version never changes, so `days` can be empty in a draft whose stored
  slots have all passed. `applied` is always null in R2-C: no Matching
  Round consumes the approved snapshot yet (R4 owns the round-applied
  version).
- TEAM-09 entries add `conditionState` and `conditionVersion` (both
  null until first condition write). No Swift decoder consumes
  `my_teams`/team-detail DTOs yet (R2-E), so the additive fields break
  no existing client contract; R2-E must still freeze them
  (COND-R2C-02).

### Error contract

Errors are raised as SQLSTATE `PT<http-status>` with the code as the
message, matching the existing Foundation convention (PostgREST maps
`PT409`/`PT422`/`PT404`/`PT403` to that HTTP status; the HTTP suite
asserts 409/422/404 in CI, COND-R2C-01).

- `PT422 VALIDATION_FAILED`: NULL/invalid arguments, name/intro/activity
  length or control characters, schedule shape/timezone/date/hour
  violations, past or beyond-bound schedule slots, region shape or
  broad-region code, region/anywhere mutual exclusion, unknown JSON
  fields at either schedule level (exact GPS, personal conditions such
  as budget/gender preference/purpose, and any other smuggled input),
  negative expected revision/version, decision not `approve`/`reject`.
- `PT422 IDEMPOTENCY_KEY_CONFLICT`: same actor/action/key with a
  different semantic payload (the canonical payload includes the Team
  id, expected revision/version and the normalized inputs, so reusing a
  key on another Team conflicts; the same key under a different action
  or actor is independent).
- `PT409 VERSION_CONFLICT`: expected profile revision / condition base
  version mismatch, or a decide against a non-current version id or
  version number (stale approval/rejection never touches the current
  version). Clients re-read current state and retry (T-R2-15).
- `PT409 INVALID_STATE`: author rejecting their own version (the author
  saves a new version instead), approving a rejected version, or
  rejecting an approved version. There is no approval withdrawal
  (R2 Q4-A): a rejected version can only proceed by a new version, and
  an approved version can only be superseded by a new version.
- `PT404 RESOURCE_NOT_FOUND`: non-member, nonexistent Team, disbanded
  Team and blocked pair are indistinguishable (existence
  non-disclosure), including same-key replay after dissolution, block
  or revocation. Catalog `NOT_TEAM_MEMBER`/`ACCESS_REVOKED` are
  deliberately collapsed into this code (COND-R2C-02).
- `PT403 ACCOUNT_RESTRICTED` / `REGISTRATION_INCOMPLETE`: the actor's
  current capability, revalidated under locks on every read and write.
  PASS/face are not required for profile/condition writes (OD-03);
  they are R4 matching gates.

Terminal duplicate decisions are idempotent successes, not errors:
repeating the peer's recorded decision with a new key, and the author
re-approving their auto-approved version, succeed with no new approval
row, state change or notification (COND-R2C-03 records this
interpretation against the catalog's `DUPLICATE_REQUEST` candidate).

## Schema and revision/approval model

Separate revisions, per the canonical contracts (api-catalog TEAM-11
`expected_revision`, COND-01 `expected_base_version`, COND-03
`condition_version_id` + `version`; R2 Q4-A). The Team lifecycle
revision (`reel_private.team.revision`) is untouched by
profile/condition writes; Team membership, lifecycle and the
active-pair registry are reused from R2-B and not duplicated.

- `reel_private.team_profile(team_id PK/FK, name, intro, revision,
  updated_by, created_at, updated_at)`: one row per Team, created at
  revision 1. A guard trigger enforces revision increments of exactly
  one, no Team move, writes only on an active Team, and deletion only
  after dissolution (retention purge).
- `reel_private.team_condition_version(id PK, team_id FK, version,
  author FK, schedule jsonb, activities jsonb, region_code, anywhere,
  timezone='Asia/Seoul', created_at, unique(team_id,version),
  unique(id,team_id))`: immutable condition versions. Content updates
  are trigger-blocked; deletes only after dissolution.
- `reel_private.team_condition_approval(condition_version_id, team_id,
  member FK, decision, decided_at, PK(condition_version_id,member),
  FK(condition_version_id,team_id) -> version(id,team_id))`: one
  decision per member per exact version. Immutable like versions.
- `reel_private.team_condition_state(team_id PK/FK,
  current_version_id, current_version, state, updated_at,
  FK(current_version_id,team_id) -> version(id,team_id))`: the current
  pointer and approval state. No state row means unwritten.

Invariants enforced at DB level for every writer, not only the RPCs:

1. Approval binds to an exact version. Saving creates version
   `current+1`, the author auto-approves that version, and the state
   becomes `awaiting_peer`; a peer approval of an older version never
   applies to a newer version, including after an approved version is
   edited (the new version starts `awaiting_peer` with only the new
   author's approval).
2. `approved` holds iff both members approved the same current
   version; `rejected` iff the author approved and the peer rejected
   the current version; `awaiting_peer` iff only the author approval
   exists. A deferred constraint trigger judges the final state at
   commit on all three condition tables: pointer is the maximum
   version, every version carries its author's `approved` row, no
   approval belongs to a non-member, and state matches the current
   version's approval rows. Partial states, phantom approvals, pointer
   drift and non-member approvals cannot commit.
3. Write guards (statement-time triggers): no version/approval/state/
   profile write on a disbanded Team, version numbers are sequential
   (`max+1`, no gaps), and an approval row can only be created for the
   Team's latest version, so a peer decision cannot be attached to a
   superseded version after a newer version exists. The deferred
   triggers also reject a write followed by dissolution inside the same
   transaction; dissolution is its own transaction after writes commit
   (the normal RPC shape). Retained rows of a disbanded Team are
   audit-only and are never restored or extended by any writer.
4. Retention purge is all-or-nothing: deleting a disbanded Team's
   approval/state/version/profile rows in one transaction commits;
   a partial purge (e.g. one approval row) fails the deferred
   consistency check. An active Team's history cannot be deleted.
5. All four tables have RLS enabled and no client-role privileges
   (including `service_role`); the blanket private-schema revoke at the
   end of `.011` changes no pre-existing ACL (verified by ACL diff
   against a `.010` database: only the new objects are added, the four
   new RPCs and `my_teams()` are `authenticated`-only SECURITY DEFINER
   with `search_path=''`, internal helpers are owner-only).

### Input validation and technical contracts

All inputs are server-validated; lengths are grapheme counts (UAX #29
helper from `.004`) after trim and NFC normalization. Team name is
required, at most 12 graphemes; intro optional, at most 30. Activities
are free text, at most 5, each at most 20 graphemes, duplicates after
trim/NFC rejected. Schedule is Asia/Seoul dates with 1-hour slots,
canonicalized sorted by date and hour; duplicate dates/hours, unknown
fields, non-integer/out-of-range hours and invalid dates are rejected.
Region is a region code or `anywhere`, mutually exclusive; exact GPS
and personal conditions are not inputs.

The following are technical contracts fixed in R2-C because the
canonical contract does not define them yet; they are fail-closed input
bounds, not product policy, and R2-E/B4 must replace or ratify them at
DTO freeze (COND-R2C-09):

- Region code shape `^[가-힣]{1,12}[구시군]$` with the profile region
  rule's broad-region exclusion (`특별시`/`광역시` suffix and
  `서울시`/`부산시`/`대구시`/`인천시`/`대전시`/`울산시` rejected, as in
  `.003`/`.004`; `세종특별자치시` passes as a city-level code).
  Province-level codes ending in `도` are rejected by the shape.
- Schedule bounds: at most 31 dates, at most 744 total slots, dates
  within today (Asia/Seoul) .. today+366 days. A slot whose start hour
  has begun today is past and rejected for a new write.
- Zero activities and an empty schedule day list are storable drafts
  (no canonical minimum). R4 must re-validate schedule/activity
  usability at matching start.
- Schedule input shape is `{timezone:'Asia/Seoul',
  days:[{date:'YYYY-MM-DD',hourSlots:[int]}]}` (catalog candidate is
  `{dates:[{date,hour_slots}]}`; COND-R2C-02).

Time-dependent schedule bounds are checked after idempotency replay,
so a same-key retry after a slot passes replays instead of failing
validation; structural validation always runs. Replay returns the
current authorized projection, not the stored response, after current
authorization is revalidated (see Transactions).

## Transactions, CAS and lock order

One RPC is one DB transaction; any failure rolls back the whole
mutation (condition/profile row, approval, state, receipt, operation
and notification intent together; verified by forced outbox-failure
checks). No external I/O runs inside the transaction.

Canonical lock order for writers (`team_profile_save`,
`team_condition_save`, `team_condition_decide`), identical to R2-A/R2-B
writers: routing read (inviter/accepter and membership only; both are
immutable) and structural input validation, then inviter advisory
lock, complete sorted account guards UPDATE, actor capability
revalidation, Team row FOR UPDATE, active/block revalidation, domain
row FOR UPDATE (profile row or condition state row), receipt lookup
(its advisory lock is taken inside, after domain locks), expected
revision/version CAS against the post-lock READ COMMITTED snapshot,
domain writes, receipt store, operation record, notification intent
(`formation_notify` to the partner/author, destination `team`).

- CAS: profile save requires `expected_revision` = current revision
  (0 when unwritten); condition save requires `expected_base_version`
  = current version (0 when unwritten) and is allowed from every state
  (unwritten, awaiting, approved, rejected). Concurrent edits with the
  same expected value serialize on the guards and exactly one succeeds;
  the loser gets `VERSION_CONFLICT` with no side effect.
- Decide binds to both `condition_version_id` and `version` of the
  current version under the state row lock; a stale decide racing an
  edit either linearizes before the edit (decision on the old version,
  then the edit creates a fresh `awaiting_peer` version) or fails
  `VERSION_CONFLICT` after it. It never applies to the new version.
- Readers (`team_condition_get`, TEAM-10 `team_detail`, TEAM-09
  `my_teams`) take sorted guards SHARE before any Team SHARE lock, the
  same guard-then-domain order as writers, so SHARE/UPDATE pairs
  serialize without deadlock (staged-race checked both orders,
  including `my_teams` versus a condition write and profile versus
  condition writes). Readers revalidate membership, active state,
  block relation and actor capability after locks.
- Dissolution, revocation and block races linearize on the same
  guards: a write/decide that waits behind `team_leave`, a guard
  revoke, or a block-row fixture transaction fails `RESOURCE_NOT_FOUND`
  after the winner commits and creates no approval/version. The real
  R2-D block writer race is NOT_RUN (COND-R2C-08).
- Idempotency: same key + same semantic payload replays with no new
  revision/version/approval/notification, including concurrent
  same-key submission and response-loss retry. Replay first
  revalidates current membership, active state, block relation and
  capability, so replay after dissolution/block/revocation returns
  `RESOURCE_NOT_FOUND` and never resurrects data; while still
  authorized it returns the current projection (which may be newer
  than the original response if the partner edited meanwhile).

Notifications are outbox/inbox intents only (`formation.team.
profile_updated`, `formation.team.condition_saved`,
`formation.team.condition_approved`, `formation.team.
condition_rejected`; aggregate Team id, revision = profile revision or
condition version, recipient the partner/author). Outbox uniqueness
includes event type, so profile revision 1 and condition version 1 do
not collide. Dissolution revokes prior team-destination inbox
projections before recording the disband notice (R2-B primitive), which
also revokes R2-C notices. No APNs/SMS dispatch exists (R8).

## R2-B projection integration and TEAM-R2B-07

`team_projection` keeps every R2-B field and disclosure rule, fills
`teamProfile` from `team_profile` (null until written) and adds
`teamCondition` (null until written). Team-stage member disclosure
(nickname, general photo reference, PASS-verified age/gender only,
intro/region/interests) is unchanged; candidate-photo disclosure does
not govern Team relations, and verification/face originals are never
disclosed. `my_teams()` is byte-identical to `.009` except the two
added condition fields (verified by source diff and ACL diff).

TEAM-R2B-07 is resolved in `.011` by forward replacement with
signatures and ACLs preserved (create-or-replace; ACL diff against
`.010` shows no change to existing functions):

- `team_projection(team, null)`, `team_projection(null, viewer)` and a
  non-member viewer return null instead of the full member view.
- `team_profile_summary(null, subject)` returns the nulled summary
  (nickname/photo/intro/region null, interests empty).
- `formation_profile_summary` discloses nothing for a NULL viewer
  outside the `preview` stage and nothing for unknown/NULL stages
  (previously an unknown stage fell through to the waiting-stage
  summary); the anonymous TEAM-03 preview (NULL viewer, `preview`,
  nickname only) is preserved and regression-checked through
  `invite_preview`.
- `formation_team_dissolve_internal` rejects NULL team/actor/reason
  with `PT422` before locking (previously a NULL reason skipped the
  reason check) and uses `is distinct from` membership checks.

## R2-D dissolution/block consumption contract

- Dissolution (leave or block cascade) does not delete or mutate R2-C
  rows. The profile, condition versions, approvals and state are
  retained audit-only; every R2-C read/write/decide/replay on the
  disbanded Team returns `RESOURCE_NOT_FOUND`, direct-SQL writes
  cannot commit (write guards + deferred triggers), and no writer may
  restore or extend them. Unblocking must not restore the Team or its
  condition approval.
- The block writer must follow the R2-B canonical order, extended for
  R2-C: advisory inviter lock(s) first (sorted by inviter when a
  cascade touches several Teams), then the complete sorted guard set
  UPDATE for every touched account, then the block row insert, then
  re-read each pair's active Team under those locks and call
  `formation_team_dissolve_internal(team, blocker, 'block_cascade')`
  per Team in deterministic order. Taking guards before an inviter
  advisory can deadlock against an R2-C writer holding the advisory
  and waiting for guards. R2-C reads/writes already enforce the block
  boundary against `formation_block` rows (404, summary nulling,
  replay denial); only the writer/cascade is missing.
- Dissolution must be its own transaction after any profile/condition
  write commits; a transaction that writes R2-C rows and disbands the
  same Team cannot commit (deferred triggers). The block cascade must
  not insert or update condition/profile rows.
- Retention purge of a disbanded Team's R2-C rows, if a future
  retention policy requires it, deletes approval + state + version +
  profile rows in one transaction; partial purge cannot commit.
  Account-deletion/restriction cascades for Teams remain the open
  TEAM-R2B-02 decision; until then a restricted member cannot write,
  decide or leave, and the partner can still dissolve.

## R4 immutable snapshot consumption contract

R4 Matching must copy, not reference, the approved condition at round
creation. The snapshot source is the current version row plus its two
approval rows, which are immutable and cannot be extended after
dissolution or superseded-version approval fabrication.

- Identify the snapshot by Team id + `condition_version_id` +
  `version`. Approval evidence is the two approval rows for that exact
  version: the author's `approved` row (auto-approval, `author` on the
  version row) and the peer's explicit `approved` row, each with
  `decided_at`. State `approved` alone is not evidence; R4 must verify
  both rows for the copied version.
- Copy under the canonical locks in the round-creation transaction:
  inviter advisory lock, sorted guards UPDATE for both members, actor
  capability revalidation, Team row FOR UPDATE, then re-verify Team
  active, no block relation, state `approved`, and that the copied
  version is still current. Copy schedule/activities/region/anywhere
  and the approval evidence into R4-owned rows in the same
  transaction. Later draft edits create new versions and never mutate
  the copied snapshot; the draft and the round-applied version stay
  independent (Q4).
- Also snapshot the Team profile (name/intro/revision) in the same
  transaction if candidate disclosure uses it: `team_profile` is
  mutable by either member at any time, so referencing it live would
  let a later edit change what candidates see for an existing round.
- R4 must re-validate at matching start, under its own gates: schedule
  still has usable future slots (stored versions can be empty or
  all-past by start time), both members' PASS/face eligibility,
  escrow approval/execution (R3), and the Q11/Q12/Q13 rules. Condition
  approval alone is not matching start and creates no round or escrow.
- A disbanded Team's retained approved version is not a usable
  snapshot: round creation on a disbanded or blocked Team must fail
  even though the rows remain for audit.

## Tests run

Local isolated PostgreSQL 16 with Supabase auth/storage stubs (roles
`anon`/`authenticated`/`service_role`/`authenticator`;
`auth.users`/`auth.sessions`/`auth.uid|role|jwt`;
`storage.buckets`/`storage.objects`). Docker/Supabase stack
unavailable locally, so real Auth/PostgREST/Edge HTTP evidence is
CI-only and not claimed here.

- Clean migration application `.001` through `.012`: PASS (independent
  PR #94 review re-ran clean, foundation/identity, and all DB suites).
- `tests/foundation.sql`, `tests/identity.sql`: PASS.
- `tests/invitation-db.mjs` with `.011` applied: 22/22 PASS (check
  count and assertions preserved).
- `tests/team-db.mjs`: 22/22 PASS, after the invitation DB suite.
- `tests/team-condition-db.mjs`: 28/28 PASS (27 at PR head plus the
  `.012` review regression check), after `team-db.mjs` (the
  `local.sh test` order). Checks: grants/RLS/RPC privileges;
  TEAM-R2B-07 NULL hardening + anon preview; profile first
  write/projection/notify/both-member edit; profile CAS + grapheme
  boundaries (12 family-emoji clusters pass, 13 fail); condition first
  save/auto-approval/draft/summary; peer approve + duplicates; reject
  flow + re-save; edit-after-approval invalidation + stale decide;
  condition CAS; schedule boundaries (unknown/GPS fields, invalid
  dates, duplicate dates/hours, 31 dates, today+366, current-hour slot
  past, empty day list); activity/region boundaries (NFC/trim
  duplicates, broad-region exclusion, anywhere, zero activities);
  non-member/nonexistent indistinguishability; disbanded denial +
  replay denial + retained records + no post-disband rows;
  restricted/underage/deletion-pending/incomplete actors; block
  fixture denial; idempotency replay/conflicts/cross-Team key/replay
  returns current projection; revoked actor; past-slot draft
  filtering; immutability + deferred consistency + phantom
  old-version approval + version gap + post-disband direct writes +
  all-or-nothing purge; forced notification-failure rollback (save,
  profile, approve); staged concurrency races with independent
  connections and a lock barrier: concurrent condition edits,
  profile edits, read-vs-write and write-vs-read, `my_teams` vs write,
  profile vs condition, edit vs stale approve/reject, approve-first
  vs edit, both-members approve, same-key and different-key duplicate
  decide, approve/edit vs dissolve in both orders, edit/approve vs
  revoke and vs block fixture, concurrent same-key save and
  response-loss retry.
- `.010` → `.011` upgrade with a pre-existing active Team (the
  `local.sh upgrade-r2c` logic extracted against the isolated cluster:
  seed at `.010`, TEAM-07 choose, apply `.011`, TEAM-11 save, COND-01
  save, COND-03 approve, leave, fixture purge cleanup): PASS. Direct
  CI execution of `local.sh upgrade-r2c` is NOT_RUN (the workflow does
  not run it; COND-R2C-07). The workflow was not edited.
- ACL diff `.010` vs `.011` databases (all `public`/`reel_private`
  function and table ACLs, SECURITY DEFINER flags): only additions;
  no existing ACL changed, `my_teams()` grant preserved, new tables
  RLS-on with owner-only ACL. All new/replaced functions carry
  `search_path=''`.
- `tests/team-condition-http.mjs`: syntax-checked (`node --check`)
  only; real Auth/PostgREST/Edge execution is CI-only. `local.sh test`
  runs it after `team-http.mjs` and before `team-db.mjs`
  (team-condition-db installs its own invitation secret digest).
  HTTP NOT_RUN locally.
- `tests/formation-db.mjs`: NOT_RUN locally (fixed local-stack port
  and Docker log checks; remains in the CI `local.sh test` path).
- Real R2-D block writer race: NOT_RUN (no writer exists; fixture-row
  verification only, COND-R2C-08).
- `bash -n local.sh`, `node --check` on both new suites: PASS.
- `.001`~`.010` unmodified: verified by `git status` (only
  `README.md`/`local.sh` modified, `.011` and the two suites new,
  plus this handoff).

## Unresolved technical issues

| ID | Priority | File:Function | Expected | Actual | Reproduction | Required Fix | Regression Test |
|---|---|---|---|---|---|---|---|
| COND-R2C-01 | P2 | `tests/team-condition-http.mjs`; migration `.011` error raises | HTTP status/code mapping for PT409/PT422/PT404 is verified and frozen | DB suite verifies SQLSTATE+code; HTTP suite asserts PostgREST maps PT409→409 VERSION_CONFLICT, PT422→422 VALIDATION_FAILED, PT404→404, consistent with the existing PT convention, but local execution is NOT_RUN (no Docker stack) | Run `local.sh test` in CI; inspect `team-condition-http` assertions | CI run must pass before merge claim; B4 freezes the status/code table including INVALID_STATE and IDEMPOTENCY_KEY_CONFLICT | CI HTTP suite green; contract test pinning every R2-C error code to its HTTP status |
| COND-R2C-02 | P2 | migration `.011`: DTO projections; api-catalog TEAM-11/COND-01~03 | Client DTO naming/shapes frozen before R2-E connects UI | camelCase DTO; schedule `{days,hourSlots}` vs catalog `{dates,hour_slots}`; region split params vs catalog `{code}\|{anywhere}`; `myDecision`/`peerDecision` vs catalog `approvals[]`; `draft` null when unwritten vs catalog required draft; `applied` always null; replay returns current projection, not stored response; catalog `NOT_TEAM_MEMBER`/`ACCESS_REVOKED` collapsed to `RESOURCE_NOT_FOUND` | Compare RPC outputs with api-catalog TEAM-11/COND-01~03 and TEAM-09/10 | R2-E/B4 freeze naming, shapes, nullability and the non-disclosure error mapping, or add a translation layer with contract tests (shared with TEAM-R2B-04) | Contract test pinning every TEAM-11/COND field name, type, nullability and error code |
| COND-R2C-03 | P2 | migration `.011`: `team_condition_decide` | Terminal duplicate decision semantics are canonical | Same-decision repeat with a new key and author re-approve are idempotent successes with no side effect; opposite decision is `INVALID_STATE`. Catalog lists `DUPLICATE_REQUEST`/`APPROVAL_INCOMPLETE` candidates and Q4-A only fixes no-withdrawal and rejected-version finality, so the duplicate-success reading is an R2-C interpretation (consistent with duplicate-accept/leave idempotence) | Decide approve twice with different keys: second succeeds, one approval row, one notification | B4/owner ratifies duplicate-success or switches to `DUPLICATE_REQUEST` before R2-E relies on it | Duplicate decide (same/new key, author/peer, approved/rejected) assertions already in DB suite; update with the frozen contract |
| COND-R2C-04 | P1 | migration `.011`: condition/profile tables (review finding, FIXED in `.011`) | No new approval/version/profile write on a disbanded Team; no approval on a superseded version; sequential versions | Before the fix, direct SQL committed all of: peer approval + state `approved` after dissolution, a new version on a disbanded Team, a profile insert on a disbanded Team, a peer approval attached to v1 while v4 was current, and a gap version v9. No client path reached these (tables are owner-only), but approval evidence was not DB-protected | Direct SQL on a disbanded awaiting Team: insert peer approval and update state to `approved`; commit succeeded pre-fix | FIXED: statement-time write guards (active Team, sequential version, approval only on latest version) plus deferred write-then-dissolve rejection in `.011` | DB suite immutability + disbanded checks now assert 23514 for each case and all-or-nothing purge; PASS |
| COND-R2C-05 | P2 | migration `.011`: `team_condition_region_canonical` (review finding, FIXED in `.011`) | Matching region rule matches the existing profile region rule | Before the fix `서울특별시`/`부산광역시`/`서울시` passed as matching regions while `.003`/`.004` profile validation rejects them as too broad | `team_condition_region_canonical('서울특별시', false)` returned the code pre-fix | FIXED: broad-region exclusion aligned with `.003`/`.004` in both the canonicalizer and the table check; `세종특별자치시` still passes | DB suite activity/region check asserts the three broad codes fail and 세종특별자치시 passes; PASS |
| COND-R2C-06 | P2 | migration `.011`: `team_text_normalize`; `.004` `profile_save` | Team name/intro/activity cannot be invisible or bidi-spoofed | NBSP is not trimmed (`[[:space:]]` excludes U+00A0), so an NBSP-only or ZWSP/ZWJ-only name passes as non-empty, and bidi controls such as U+202E pass the `[[:cntrl:]]` check. Identical pattern in the existing nickname/intro validation, so this is a shared text policy gap, not an R2-C regression | `team_text_normalize` on NBSP-only, ZWSP×12 and `팀<U+202E>이름` all succeed | Decide one shared text policy (trim set, format/bidi character rejection) for nickname, team name/intro and activities together; do not diverge R2-C alone | Boundary checks for NBSP/ZWSP/ZWJ/bidi in profile and team text suites once the policy is fixed |
| COND-R2C-07 | P2 | `local.sh` `upgrade-r2c`; `.github/workflows/backend-foundation.yml` | CI directly verifies `.010` → `.011` upgrade with a pre-existing active Team | `upgrade-r2c` exists and its logic passed against isolated PostgreSQL; the workflow does not run it (same boundary as TEAM-R2B-03/INV-R2A-16) | Inspect workflow; no `upgrade-r2c` step | Add workflow step through an authorized workflow change, or record an equivalence decision | CI `.010` active-Team fixture to `.011`, then condition DB/HTTP tests |
| COND-R2C-08 | P2 | migration `.011`: block boundary; `.007` `formation_block` | Real R2-D block writer races safely with condition save/decide/read and cascades the Team | R2-C enforces denial/replay boundaries against block rows and the dissolve primitive revokes R2-C notices, but no block writer exists; block races verified with fixture rows under canonical guard locks only (transferred TEAM-R2B-01 boundary) | Insert a `formation_block` row for an active pair: R2-C access is denied, but the Team stays `active` until leave | R2-D implements SAFETY writer/cascade under the lock order in the R2-D contract above; no restore on unblock | Concurrent block vs save/decide/get, block during awaiting/approved, inbox revocation, exactly one disband notice |
| COND-R2C-09 | P2 | migration `.011`: schedule/region/activity validation | Canonical region list, schedule bounds and minimums are product-frozen | Technical contracts only: region shape + broad exclusion (province `도` codes rejected), 31 dates/744 slots/today+366 bounds, current-hour slot counts as past, zero activities and empty day list storable. None is canonical policy | Save a condition with `days:[]`, zero activities, or a `경기도` region and observe the technical-contract outcome | R2-E/B4 (with Q13 recommendation policy) freezes region codes, schedule range/minimums and activity minimum, then replaces the bounds in a forward migration if they change | Boundary checks updated to the frozen values; R4 matching-start revalidation of empty/all-past schedules |

| COND-R2C-10 | P1 | migration `.011`: `team_condition_consistent` (PR #94 review finding, FIXED in `.012`) | Deferred consistency judges every affected Team; a state row never moves Teams | Direct SQL moved `team_condition_state` to another Team (version prepared there) and committed, leaving the source Team with versions but no state row and permanently breaking its condition writes. The deferred trigger judged only the NEW Team | Insert version+author approval for Team B, update Team A's state row to `team_id=B`; commit succeeded pre-fix | FIXED in `.012`: deferred trigger judges OLD and NEW Teams; write guard rejects state `team_id` change | DB suite review check asserts 23514 and source state intact; PASS |
| COND-R2C-11 | P1 | migration `.011`: `team_condition_write_guard` + `team_condition_consistent` (PR #94 review finding, FIXED in `.012`) | No approval evidence can be fabricated for a superseded version, including under concurrency | A peer approval inserted by a direct writer while v1 was latest committed after a concurrent transaction committed v2, completing approval evidence for superseded v1 (statement-time latest check TOCTOU) | Session 1 inserts peer approval on v1 and holds the transaction; session 2 saves v2 and commits; session 1 commits successfully pre-fix | FIXED in `.012`: deferred trigger re-checks at commit that an inserted approval still belongs to the maximum version; public decide is lock-serialized and unaffected | DB suite review check reproduces the interleaving and asserts commit 23514 with v1 approvals unchanged; PASS |

No unresolved R2-C-owned P0/P1 remains. COND-R2C-04 was fixed in `.011`, and the
PR #94 independent review found COND-R2C-10/11 in the same class,
fixed forward-only in `.012` (`.001`~`.011` unchanged) with regression
checks; COND-R2C-08 is the transferred R2-D boundary and blocks R2-D
completion, not R2-C local completion.
