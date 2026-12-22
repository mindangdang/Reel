# R2-B Team Formation Backend Handoff

Baseline: `main` `83efe9e` (PR #91 merged; R2-A `LOCAL_COMPLETE`).
Branch: `phase4/team-formation`. Migrations:
`supabase/migrations/202612220009_team_formation.sql` plus review
hardening `202612220010_team_registry_integrity.sql` (forward-only;
`.001`~`.009` unmodified by the hardening).

This is Gate 2a isolated local implementation only. Fake/local delivery is
not SMS, APNs, PASS, staging, device, provider, B3/B4/B6/B9, or official
Gate verification. R2-B local completion is not R2 `LOCAL_COMPLETE`,
official B6 completion, or Gate 2/3 GO. Real providers remain R8.

Scope implemented: TEAM-07 (choose), TEAM-09 (my teams), TEAM-10 (team
detail), TEAM-12 (leave/disband). TEAM-11/COND is R2-C, SAFETY is R2-D,
UI is R2-E; none of those are implemented here. This resolves INV-R2A-04
(Team creation/selection consumption and dissolution/registry deletion
are inseparable and tested).

## Implemented APIs

| API ID | Status | Code location | Evidence |
|---|---|---|---|
| TEAM-07 | IMPLEMENTED | `public.team_choose_teammate(uuid,uuid,uuid)` in migration `.009` | DB choose/batch/limit/duplicate/terminal/security/replay/concurrency checks; HTTP choose/replay/nonmember checks in CI suite |
| TEAM-09 | IMPLEMENTED | `public.my_teams()` in `.009` | DB list/count/waiting-count/block-summary checks; HTTP waiting/active/after-leave checks in CI suite |
| TEAM-10 | IMPLEMENTED | `public.team_detail(uuid)` in `.009` | DB both-member disclosure, nonmember/disbanded/blocked 404 checks; HTTP partner/nonmember checks in CI suite |
| TEAM-12 | IMPLEMENTED | `public.team_leave(uuid,uuid)` in `.009`, via `reel_private.formation_team_dissolve_internal(uuid,uuid,text)` | DB disband/slot-return/notice-once/replay/concurrent-leave checks; HTTP leave/disband-replay checks in CI suite |
| Inbox `team` destination | IMPLEMENTED | `reel_private.formation_inbox_relation` replaced in `.009` (invitation/invitation_batch behavior unchanged) | DB disband notice listable + mark-read; HTTP disband inbox check in CI suite |

The DTO is the R1/R2-A camelCase technical contract (`teamId`, `state`,
`revision`, `partnerProfileSummary`, `myActiveTeamCount`, `activeCount`,
`waitingChoiceCount`, `waitingSelectionCount`). The api-catalog
snake_case names are candidate contract names; R2-E/B4 must either adopt
this DTO explicitly or add a translation layer with contract tests
(TEAM-R2B-04).

### DTO shapes

- Team projection (active member view): `{teamId, state:'active',
  revision, createdAt, sourceBatchId, sourceAcceptanceId,
  members:[{userRef, isMe, role:'inviter'|'accepter', profileSummary}],
  partnerProfileSummary, teamProfile:null}`. `teamProfile` is the R2-C
  TEAM-11 slot, explicitly `null` until R2-C implements it. `userRef` is
  the opaque domain account id.
- Team-stage `profileSummary`: `{nickname, photoRef, intro, region,
  interestIds}` plus `age`/`gender` keys only when PASS-verified.
  Declared age/gender, verification/face originals and contact data are
  never disclosed. Candidate-photo disclosure does not govern Team
  relations. A partner who is not Formation-allowed or is blocked with
  the viewer discloses `nickname/photoRef/intro/region = null`,
  `interestIds = []`, and no age/gender.
- Minimal projection (disbanded, or replay without current disclosure
  authorization): `{teamId, state, disbandedAt?}` — no members/profile.
- TEAM-07 response: `{data:{team, myActiveTeamCount}}`.
- TEAM-09 response: `{data:{teams:[{teamId, state:'active',
  stage:'active', revision, createdAt, partnerUserRef, partnerSummary}],
  activeCount, limit:4, waitingChoiceCount, waitingSelectionCount}}`,
  newest first. Only active Teams; waiting invitations/acceptances do
  not occupy a slot.
- TEAM-10 response: `{data:{team}}`.
- TEAM-12 response: `{data:{team:minimal, myActiveTeamCount,
  preserved:{groupIds:[], appointmentIds:[]}}}`. `preserved` is empty
  because no Group/Appointment producer exists yet (R5); dissolution has
  no cascade into future Group rows. This is not a claim that Groups
  were preserved (TEAM-R2B-05).

### Error contract

Raised `PTnnn` SQLSTATEs with `message = CODE`, matching R2-A style:

| Case | SQLSTATE | Code |
|---|---|---|
| Null argument | PT422 | `VALIDATION_FAILED` |
| Acceptance/team not found, not inviter/member, wrong batch, disbanded team detail, blocked team detail | PT404 | `RESOURCE_NOT_FOUND` |
| Actor restricted/underage/deletion-pending | PT403 | `ACCOUNT_RESTRICTED` |
| Actor registration-incomplete | PT403 | `REGISTRATION_INCOMPLETE` |
| Partner not Formation-allowed at choose | PT403 | `FORBIDDEN` (generic; restricted vs revoked not revealed) |
| Own active-team count already 4 | PT409 | `TEAM_LIMIT_REACHED` |
| Partner count already 4, blocked pair, batch closed, acceptance withdrawn/declined/not-selected/expired/wait-deadline passed | PT409 | `INVALID_STATE` (generic; partner state and block existence are not confirmed to the counterparty) |
| Same canonical pair already has an active Team | PT409 | `DUPLICATE_TEAM` |
| Acceptance already selected (different idempotency key) | PT409 | `ALREADY_SELECTED` |
| Same idempotency key, different semantic payload | PT422 | `IDEMPOTENCY_KEY_CONFLICT` |

Wait-deadline expiry at choose is `INVALID_STATE`; no `SELECTION_EXPIRED`
code was invented (catalog `INVITE_EXPIRED` belongs to the invite
preview/respond contract).

## Team schema and DB invariants

`reel_private.team`: `id`, `inviter`, `accepter`, canonical
`account_low`/`account_high` (`low < high`, `low = least(inviter,
accepter)`, `high = greatest(...)`, `inviter <> accepter`),
`source_batch_id` + `source_acceptance_id`, `state`
(`active`/`disbanded`), `revision > 0`, `created_at`, and
`disbanded_at`/`disbanded_by`/`disband_reason`
(`member_leave`/`block_cascade`) with consistency checks (active ⇒ all
disband fields null; disbanded ⇒ all set; `disbanded_by` is a member).
No automatic Team expiry. RLS enabled, no client grants.

DB-enforced invariants:

- Partial unique index `team_active_pair_key(account_low, account_high)
  WHERE state='active'`: A-B and B-A are one canonical active pair.
- `unique(source_acceptance_id)`: one acceptance creates at most one
  Team, ever. Re-formation requires a new acceptance.
- Composite FK `(source_batch_id, source_acceptance_id, inviter,
  accepter) -> invite_acceptance(batch_id, id, inviter, accepter)` (new
  unique index `invite_acceptance_team_source_key`): a Team row can only
  reference its own pair's acceptance.
- Deferred constraint triggers `team_registry_consistency` (on `team`,
  including delete) and `formation_active_team_pair_consistency` (on the
  registry; both SECURITY DEFINER, because they fire at commit after the
  calling RPC restored the client role): at commit, an active Team must
  have exactly its `formation_active_team_pair` registry row
  `(low, high, team_id=id)`, and a disbanded Team must have no registry
  row. Deleting or repointing only the registry row, deleting only the
  Team row, or re-attaching a registry row to a disbanded Team cannot
  commit. Violations raise SQLSTATE `23514` `TEAM_REGISTRY_DRIFT`.
- Migration `.010` (independent-review fix): FKs
  `formation_active_team_pair.team_id -> team(id)` and
  `invite_acceptance.selected_team_id -> team(id)`, plus deferred
  acceptance-leg triggers (`team_acceptance_consistency`,
  `invite_acceptance_team_consistency`, SQLSTATE `23514`
  `TEAM_ACCEPTANCE_DRIFT`): a Team's source acceptance must be `selected`
  with `selected_team_id` naming that Team, and an acceptance carrying
  `selected_team_id` must be that Team's selected source acceptance.
  `.009` had deliberately omitted these FKs so R2-A fixtures could use
  synthetic team ids; that weakened the production invariant for test
  compatibility (phantom registry rows and dangling selected acceptances
  could commit) and was removed. Fixtures now build real
  batch/invitation/acceptance/Team/registry chains; the 22 invitation
  checks and their assertions are preserved. Together with the `.009`
  triggers, no writer -- public RPC, internal primitive or direct SQL --
  can commit a partial Team/registry/acceptance state. `.010` fails
  closed if a disposable local database already contains phantom rows;
  reset or clean it before upgrading.
- The four-team limit is enforced by the guard-lock discipline below
  plus the consume primitive's recount under those locks; it is not a
  bare COUNT pre-check. Registry rows are the count authority
  (`formation_active_team_count`), so R2-A synthetic registry fixtures
  also count, by design.

## Transactions and lock order

Canonical order (R2-A): `live Auth session -> inviter advisory lock ->
complete sorted account guards -> batch -> invitation -> acceptance ->
token -> receipt advisory/row -> outbox/inbox`. TEAM-07 locks invitation
before acceptance to match `formation_respond_internal` and
`invite_manage`; the consume primitive then re-locks
acceptance/invitation/token in the same transaction.

Race-safety argument: every Formation writer that touches an account
(choose, leave, withdraw, respond, batch manage) takes that account's
guard `UPDATE` in sorted order before domain locks. Two writers touching
either member of a pair therefore serialize on the guards, so the
limit/pair/block/capability/deadline rechecks after lock acquisition
observe current committed state (READ COMMITTED statement snapshots).
The inviter advisory lock additionally serializes each inviter's batch
domain. Reads that project a relationship (`team_detail`, `my_teams`)
take the relevant guards `SHARE`, so dissolution cannot interleave with
the projection. No external I/O happens inside these transactions.

### TEAM-07 creation transaction

1. Resolve actor from the live session; routing-read the acceptance.
   Not found / actor is not the inviter / batch mismatch ⇒ PT404
   (the accepter and third parties cannot select).
2. `formation_advisory_inviter(actor)`; sorted guards UPDATE
   `[actor, accepter]`; `formation_require_formation(actor)` (PASS/face
   are matching gates, not Formation gates).
3. Lock batch, invitation, acceptance, token UPDATE; recheck routing.
4. Receipt lookup, action `team_choose_teammate`, **target = actor**,
   canonical `[batch, acceptance]`. Targeting the actor makes reuse of
   one key for a different acceptance an `IDEMPOTENCY_KEY_CONFLICT`.
   The stored envelope is minimal ids only
   (`{teamId, acceptanceId, inviteBatchId}`). Replay re-projects current
   state under current authorization: full projection only if the Team
   is active, the partner is Formation-allowed and the pair is not
   blocked; otherwise the minimal projection. Replay never resurrects
   a profile after dissolution, block or revocation.
5. Fresh prechecks under locks (consume remains backstop): batch open,
   acceptance waiting and before wait deadline, partner
   Formation-allowed, pair not blocked, no same active Team, own count
   < 4, partner count < 4. On any failure the acceptance is **not**
   consumed and remains waiting.
6. Insert the Team row, then call
   `formation_acceptance_consume_selection(batch, acceptance, inviter,
   accepter, team_id)` in the same transaction. It rechecks
   waiting/deadline/capability/block/same-team/limit, inserts the
   registry row, marks acceptance/invitation `selected`, and notifies
   the accepter (`formation.invitation.selected`, destination
   `invitation_batch`). Team creation and acceptance consumption commit
   or roll back together; the batch row stays `open` (the R2-A batch
   projection derives a `closed` label when no open invitation or
   waiting acceptance remains — derived-label semantics are R2-A's).
7. Operation record (`team_choose_teammate`, target = team) and receipt
   store in the same transaction.

Consume failures inside step 6 are mapped without leaking partner
state: `TEAM_LIMIT_REACHED` is kept only when the actor's own count is
≥ 4, otherwise generic `INVALID_STATE`; a block appearing between
precheck and consume maps `FORBIDDEN` to generic `INVALID_STATE`;
unique violations map to `DUPLICATE_TEAM` (pair) or `ALREADY_SELECTED`
(source acceptance). The exception block rolls back to its savepoint,
including the Team insert.

### TEAM-12 dissolution transaction

Routing-read the Team; non-member/nonexistent ⇒ PT404.
`formation_advisory_inviter(team.inviter)`, sorted guards UPDATE for
both members, `formation_require_formation(actor)` (a restricted member
cannot leave via the public API, consistent with `invite_withdraw`;
account-restriction cascade is deferred, TEAM-R2B-02), lock the Team
row UPDATE, receipt lookup (action `team_leave`, target = actor,
canonical `[team]`; same key for a different Team conflicts). Fresh
leave calls the internal primitive; repeat leave with a new key on an
already-disbanded Team stores its receipt and returns the minimal
projection with no duplicate notice. Replay returns the current minimal
projection. A disbanded Team is never restored.

### Internal dissolution primitive (R2-D consumption)

`reel_private.formation_team_dissolve_internal(p_team, p_actor,
p_reason)` with `p_reason in ('member_leave', 'block_cascade')`.

Caller obligations: the caller must already hold the complete sorted
account guards UPDATE for both members (and, for Formation-domain
writers, the inviter advisory lock before the guards). `p_actor` must
be a Team member (it becomes `disbanded_by`).

Behavior, all in the caller's transaction: locks the Team row UPDATE;
if already disbanded, returns `{team:minimal, alreadyDisbanded:true,
partner}` with no side effects; otherwise sets
`state='disbanded'`, `disbanded_at/by/reason`, `revision+1`, deletes
the registry row, revokes prior `team`-destination inbox projections,
then `formation_notify(partner, 'formation.team.disbanded', team,
revision, 'team', team)`. Returns `{team:minimal,
alreadyDisbanded:false, partner}`.

It deliberately does not require the partner to be Formation-allowed
and does not check the actor's capability (the public wrapper checks
the actor; R2-D must dissolve Teams whose partner is restricted or
blocked). If the partner's guard is revoked, `formation_notify`
records no outbox row; if the partner is restricted, the outbox row is
recorded but no inbox projection is created (INV-R2A-09 boundary).
No Group, Friendship, Matching or Credit Ledger cascade exists here.

Photo access after dissolution: `formation_photo_access` authorizes a
`selected` acceptance only while its registry row exists, so registry
deletion in the dissolution transaction revokes Team-relation photo
access atomically. Verified by DB and HTTP checks; `.007` code was not
changed.

Inbox `team` destination: membership in the Team (any state) authorizes
listing, so the dissolution notice remains listable after disbanding;
the destination carries only the team id. A blocked member can still
list the notice id; no profile data is exposed.

## INV-R2A-04 resolution evidence

- Team creation only through the consume contract above; no public
  TEAM-07 path updates `invite_acceptance` directly.
- Dissolution and registry deletion are one inseparable writer
  (`formation_team_dissolve_internal`), shared by TEAM-12 and reserved
  for the R2-D block cascade.
- Deferred triggers plus `.010` FKs make Team/registry/acceptance drift
  uncommittable, including for direct SQL writers (tested: active Team
  without registry, disband-without-registry-delete, mismatched-pair
  source FK, phantom registry row, consume with a synthetic team id,
  Team+registry without consumption, selected-acceptance repointing to a
  phantom or another Team, unselecting while the Team exists, waiting
  acceptance carrying a foreign `selected_team_id`).
- DB checks: selection at the four-team limit (own and partner,
  sequential and concurrent), duplicate canonical pair (sequential and
  reverse-pair concurrent), dissolve/re-form, withdraw-versus-choose
  (both directions), batch-close-versus-choose, block-fixture-versus-
  choose, concurrent selection of the same acceptance (same key replays,
  different key loses), concurrent leave by both members,
  dissolution-versus-re-formation, revoke-versus-choose, forced-failure
  rollback. R2-A invitation DB suite still passes 22/22 unmodified.

## R2-C consumption contract

- Consume `reel_private.team` as the Team schema; do not create a
  parallel team-membership table. If the registry is ever replaced,
  `formation_same_active_team`/`formation_active_team_count` and the
  deferred trigger must be replaced in the same migration before
  selection is enabled.
- `teamProfile` in the projection is the TEAM-11 slot (currently
  `null`). R2-C owns Team profile and condition approval; it must keep
  the authorization boundary: active member + current capability +
  block boundary, Team-stage disclosure only, existence
  non-disclosure for non-members/disbanded Teams.
- Writers that mutate Team-adjacent state must follow the canonical
  lock order (advisory inviter → sorted guards UPDATE → domain rows)
  and recheck current state after locks.
- `revision` increments on dissolution (1 → 2). R2-C condition/profile
  revisions should not reuse this column without a contract decision.

## R2-D consumption contract

- Block writer inserts into `reel_private.formation_block` and cascades
  under the canonical lock order: advisory inviter lock(s) first, then
  the complete sorted guard set UPDATE for every account the cascade
  touches, then the block row insert, then re-read the pair's active
  Team under those locks, then call
  `formation_team_dissolve_internal(team, blocker, 'block_cascade')`.
  Reading the active Team or inserting the block row before holding both
  guards can miss a concurrently committed choose and leave a blocked
  pair with an active Team. Multi-Team cascades must acquire the whole
  sorted guard set once and lock Team rows in a deterministic order;
  acquiring guards Team-by-Team can deadlock against `my_teams` SHARE
  sets and `invite_manage` multi-account guard sets. The primitive
  cannot verify caller-held guards, so this order is contractual.
- R2-B already enforces the read/choose boundaries against
  `formation_block` rows (choose generic `INVALID_STATE`, detail/photo
  404, summary nulling, replay minimal). What does not exist yet is the
  writer and its cascade through open invitations, waiting acceptances,
  inbox projections and Teams (INV-R2A-03). Unblocking must not restore
  terminated invitations, waits or Teams.
- The block-versus-choose race with a real R2-D writer is **NOT_RUN**;
  R2-B verified fixture-based authorization only (TEAM-R2B-01).

## Tests run

Local isolated PostgreSQL 16.16 with Supabase auth/storage stubs
(roles `anon`/`authenticated`/`service_role`/`authenticator`;
`auth.users`/`auth.sessions`/`auth.uid|role|jwt`; `storage.buckets`/
`storage.objects`), server-level `log_parameter_max_length=0`. Docker /
Supabase stack unavailable locally, so real Auth/PostgREST/Edge/Storage
HTTP evidence is CI-only and not claimed here.

- Clean migration application `.001` through `.010`: PASS.
- `tests/foundation.sql`, `tests/identity.sql`: PASS.
- `tests/invitation-db.mjs` with `.009`+`.010` applied: 22/22 PASS
  (check count and assertions preserved; same-team/limit/consume fixtures
  now create real Team rows instead of synthetic registry rows).
- `tests/team-db.mjs`: 22/22 PASS, in `local.sh test` order after the
  invitation DB suite. Checks: grants/RLS/privileges; choose +
  disclosure; same-batch multiple Teams; leave/disband/notice-once;
  re-formation; duplicate pair; own/partner limits; terminal/expired/
  closed-batch rejection; nonmember authorization; restricted/underage/
  deletion-pending/incomplete; block fixture; receipt replay/conflicts;
  forced rollback + drift trigger + internal dissolve primitive;
  phantom team references + acceptance drift (`.010`);
  concurrent same acceptance; concurrent reverse pair; concurrent
  4th/5th limit; concurrent partner limit; withdraw/close versus
  choose; concurrent leave; dissolution versus re-formation; revoke
  versus choose. Concurrency checks use independent psql sessions with
  a lock barrier (`pg_stat_activity` wait state), not sequential calls.
- `.008` → `.010` upgrade with a seeded waiting acceptance, TEAM-07
  choose on the upgraded DB, acceptance `selected`/`selected_team_id`
  assertion, and fixture cleanup (the `local.sh upgrade-r2b` logic,
  extracted against the isolated cluster): PASS. `.009` → `.010` upgrade
  with an existing active Team also PASS. Direct CI execution of `local.sh upgrade-r2b` is NOT_RUN
  (workflow does not run it; same boundary as INV-R2A-16,
  TEAM-R2B-03). The workflow was not edited.
- `tests/formation-db.mjs`: NOT_RUN locally beyond its probe (psql
  major, connection and log-setting checks passed; the suite then
  requires `docker logs supabase_db_reel-gate2a-foundation`, unavailable
  without Docker). It remains in the CI `local.sh test` path.
- `tests/team-http.mjs`: syntax-checked (`node --check`) only; real
  Auth/PostgREST/Edge execution is CI-only. `local.sh test` runs it
  after `invitation-http.mjs` and before `team-db.mjs` (team-db
  installs its own invitation secret digest and leaves undrained
  delivery intents).
- `bash -n local.sh`, `node --check` on both new suites: PASS.

## Unresolved technical issues

| ID | Priority | File:Function | Expected | Actual | Reproduction | Required Fix | Regression Test |
|---|---|---|---|---|---|---|---|
| TEAM-R2B-01 | P1 | migration `.009`: `team_choose_teammate`, `formation_team_dissolve_internal`; `.007`: `formation_block` | R2-D block writer races safely with choose/detail/photo/inbox and cascades Teams | R2-B enforces boundaries against block rows and provides the dissolution primitive, but no block writer exists; block-versus-choose verified with fixture rows only | Insert a `formation_block` row for a waiting/active pair: choose/detail/photo are denied, but the acceptance stays `waiting` and the Team stays `active` until leave/expiry | R2-D implements SAFETY writer/cascade under canonical locks, calling `formation_team_dissolve_internal(..., 'block_cascade')`; no restore on unblock | Concurrent block vs choose, block during waiting/active Team, photo/inbox revocation, exactly one disband notice |
| TEAM-R2B-02 | P2 | migration `.009`: `team_leave` | Restricted/underage/deletion-pending member's Teams have a defined cascade | Public leave requires Formation capability (consistent with `invite_withdraw`); the partner can still leave and dissolve. No account-restriction cascade exists | Restrict a Team member; their `team_leave` returns `ACCOUNT_RESTRICTED`, Team remains active until partner leaves | Owner/B6 decision on restriction/deletion cascade for Teams, then implement under canonical locks | Restrict/delete-pending each member; Team state, slots, notices, photo access |
| TEAM-R2B-03 | P2 | `local.sh` `upgrade-r2b`; `.github/workflows/backend-foundation.yml` | CI directly verifies `.008` → `.010` upgrade | `upgrade-r2b` exists and its logic passed against isolated PostgreSQL; the workflow runs clean and earlier forward-upgrade paths to `.009` but does not run `upgrade-r2b` (same as INV-R2A-16) | Inspect workflow; no `upgrade-r2b` step | Add workflow step through an authorized workflow change, or record an equivalence decision | CI `.008` waiting-acceptance fixture to `.010`, then team DB/HTTP tests |
| TEAM-R2B-04 | P2 | migration `.009`: DTO projections and error contract | Client DTO naming and error semantics are frozen before R2-E connects UI | camelCase DTO with `waitingChoiceCount`/`partnerSummary`/`userRef`; api-catalog snake_case names not adopted or translated; catalog `BLOCKED_RELATION`/`INVITE_EXPIRED`/`NOT_TEAM_MEMBER`/`ACCESS_REVOKED` are deliberately collapsed to generic `INVALID_STATE`/`RESOURCE_NOT_FOUND` for block/existence non-disclosure, but that deviation is not yet frozen in the catalog | Compare `my_teams()` output and choose/detail/leave error codes with api-catalog TEAM-07/09/10/12 | R2-E/B4 freeze naming and the non-disclosure error mapping, or add a translation layer with contract tests (shared with R2-A DTO boundary) | Contract test pinning every TEAM-07/09/10/12 field name, type and error code |
| TEAM-R2B-05 | P2 | migration `.009`: `team_leave` `preserved` | Leave response reports actually preserved Groups/Appointments | `preserved` is always empty arrays because no Group/Appointment producer exists (R5); dissolution has no Group cascade code | Leave a Team; `preserved.groupIds` is `[]` regardless of future Group state | R5 defines Group/Appointment preservation semantics and fills this field; until then clients must not treat empty as proof | Leave with an active Group/Appointment; preserved ids match surviving rows |
| TEAM-R2B-06 | P2 | migration `.009`: `my_teams` partner guard set | Partner summaries are read under the same guard snapshot as the Team list | The partner account set is computed before guard SHARE locks; a Team created after that snapshot is listed (the actor guard SHARE freezes the actor's Team set and waiting counts), but the new partner's guard is not held, so a concurrent partner restriction/block commit can interleave with that partner's summary projection | Choose commits a new Team for the actor between `my_teams` partner-set computation and guard acquisition, then the partner is restricted before the list query | Recompute-and-retry when the partner set grows after locking (never lock additional guards out of sorted order), or document the summary as point-in-time per partner | Concurrent choose + partner restriction versus `my_teams` summary assertions |
| TEAM-R2B-07 | P2 | migration `.009`: `team_projection`, `formation_team_dissolve_internal`, `team_profile_summary` | Internal primitives fail closed on NULL arguments | `p_viewer not in (inviter, accepter)` and `p_reason not in (...)` are NULL (not true) for NULL input, so the membership/reason checks are skipped; dissolve then aborts on the disband-field consistency check, and projection would return the full member view to a NULL viewer. No public path reaches these with NULL (actor is session-derived and arguments are PT422-checked, internal functions are revoked from client roles), but R2-C/R2-D will consume these primitives | Direct internal call `team_projection(team, null)` as a privileged role returns the full projection | Add explicit `is null` checks (forward migration) before R2-C consumes `team_projection` or R2-D consumes the dissolve primitive | NULL viewer/reason internal-call regression checks |
| TEAM-R2B-08 | P3 | migration `.009`: `formation_team_dissolve_internal` inbox revocation | Dissolution revokes prior relation notices | Only `team`-destination inbox projections are revoked; the `formation.invitation.selected` notice (`invitation_batch` destination) remains listable/markable by the accepter after dissolution or block. It exposes only event type, destination id and timestamps the accepter already knows | Choose, then leave; accepter lists inbox and still sees the selected notice | R2-D decides inbox revocation scope for block cascade and applies it to dissolution consistently | Dissolve/block, then inbox list assertions for both destinations |
| TEAM-R2B-09 | P2 | `tests/team-db.mjs` dissolution-versus-re-formation check | Active-Team dissolution races re-formation choose in both orders | The check pre-dissolves the old Team, then races a duplicate leave against the new choose; choose-first (`DUPLICATE_TEAM`) versus leave-first (choose succeeds) ordering against an active Team is not reproduced, though duplicate pair, concurrent leave and sequential re-formation are each covered | Inspect the check: `leave(A, old.teamId)` runs before the race starts | Add a staged race holding the leave transaction open while choose waits on guards, and the reverse | Both orderings assert exactly one active Team and the loser's code/state |

No unresolved R2-B-owned P0/P1 remains. TEAM-R2B-01 is the transferred
R2-D boundary (INV-R2A-03); it blocks R2-D completion and any claim
that block cascades through Teams, not R2-B local completion.
