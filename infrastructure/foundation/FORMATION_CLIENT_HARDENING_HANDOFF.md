# R2-E-0b Formation Client Backend Hardening Handoff

Baseline: `main` `47fe0a06a295bf548edc56a7b432944bd6f1871c` (PR #97
merged; R1, R2-0, R2-A, R2-B, R2-C and R2-D `LOCAL_COMPLETE`).
Branch: `phase4/formation-client-backend-hardening`. Migration:
`supabase/migrations/202612220015_formation_client_backend_hardening.sql`
(forward-only; `.001`~`.014` unmodified). Tests:
`tests/safety-db.mjs` (26 checks), `tests/safety-http.mjs`,
`tests/team-db.mjs` restricted-leave expectation,
`local.sh upgrade-r2e0b`.

This is Gate 2a isolated local implementation only. It is not R2
`LOCAL_COMPLETE`, official B4/B6 completion, Gate 2/3 GO, or provider,
staging or device verification. Real providers remain R8. R2-E-1 owns
SwiftUI consumption; R2-F owns internal E2E. No SwiftUI, R3/R4/R5/R6,
provider or remote-environment change is included.

Implemented Owner Decisions: R2-E Q5 (relation-authorized block) and
Q6 (restricted-account safety/leave exception), plus Q7 regression
verification with no condition-decide code change.

## Implemented APIs

| Issue / API | Status | Code location | Evidence |
|---|---|---|---|
| SAFE-R2D-09 relation-authorized block | IMPLEMENTED | `public.safety_block(uuid,uuid)`, `public.safety_unblock(uuid,uuid)`, `reel_private.safety_block_authorized(uuid,uuid)` in `.015` | DB oracle matrix, directional/duplicate/replay/non-restoration, rate-order and race checks; HTTP uniform-404 checks in CI suite |
| SAFE-R2D-04 restricted safety capability | IMPLEMENTED | `reel_private.formation_require_safety(uuid)` gate in block/unblock/report/list/targets in `.015` | DB restricted/underage success plus deletion-pending/incomplete/revoked denial; HTTP restricted flow in CI suite |
| TEAM-R2B-02 restricted Team leave | IMPLEMENTED | `public.team_leave(uuid,uuid)` safety gate in `.015`, reusing `formation_team_dissolve_internal` | DB restricted/underage leave, registry/evidence assertions, duplicate-leave race; team-db restricted-leave check; HTTP restricted leave in CI suite |
| Minimal safety projection | IMPLEMENTED | `public.safety_team_targets()` in `.015` | DB exact-field/privacy/stale-projection race checks; HTTP exact DTO check in CI suite |
| COND-R2C-03 / Q7 | VERIFIED, code unchanged | Existing `public.team_condition_decide(...)` | DB Q7 check: same-key replay, new-key repeat, opposite decision, stale version, same-key payload conflict, restricted replay `PT403`, post-block replay `PT404` |

### Signatures and DTOs

All RPCs are authenticated-only `SECURITY DEFINER` functions with
`search_path=''`; `anon` and `service_role` have no execute grant.
Responses keep the existing `{data:{...}}` envelope. Errors keep the
existing SQLSTATE `PT<http-status>` plus code-as-message convention.

- `public.safety_block(p_target_user_ref uuid, p_idempotency_key uuid)`
  → `{data:{block:{targetUserRef, state:'blocked'|'unblocked',
  blockedAt}}}`. `blockedAt` is null exactly when the current
  directional state is unblocked (same-key replay after unblock).
- `public.safety_unblock(p_target_user_ref uuid,
  p_idempotency_key uuid)` → same block DTO.
- `public.safety_report_submit(p_target_user_ref uuid,
  p_reason_code text, p_context jsonb, p_statement text,
  p_idempotency_key uuid)` → `{data:{report:{reportId, state,
  createdAt}}}`. Context remains null or `{"team_id": uuid}` only.
- `public.safety_blocks_reports()` →
  `{data:{blocks:[{targetUserRef, nickname, blockedAt}],
  reports:[{reportId, state, createdAt}]}}`, own rows only, newest
  first, capped at 100 each. `nickname` is nullable if the blocked
  account has no profile row. Report rows expose no target, reason or
  statement.
- `public.safety_team_targets()` →
  `{data:{teams:[{teamId, partnerUserRef, partnerNickname}]}}`.
  Own active Teams only, newest Team first (`created_at desc, id
  desc`). `partnerNickname` is nullable if the partner has no profile
  row. There is no pagination parameter; the product invariant caps
  active Teams per account at four. No other field is returned.
- `public.team_leave(p_team_id uuid, p_idempotency_key uuid)` → the
  existing `{data:{team, myActiveTeamCount, preserved}}` DTO.

## Q5 relation authorization contract

A fresh `safety_block` is authorized only when, after the canonical
locks are held, at least one branch holds:

```sql
exists (
  select 1 from reel_private.team
  where state = 'active'
    and account_low = least(actor, target)
    and account_high = greatest(actor, target))
or exists (
  select 1 from reel_private.formation_block
  where blocker = actor and blocked = target)
```

The second branch is the duplicate/heal path for the actor's own
pre-existing directional block, including rows created before `.015`;
existing rows are preserved and none is deleted or grandfathered by
the migration. A same-idempotency-key receipt replay is also allowed
after current actor/session capability validation; it returns only
the current directional projection, heals a still-live relation if
the actor's block row exists, and never re-blocks after an unblock or
restores a terminated relation.

Every other fresh block target is the uniform
`PT404 RESOURCE_NOT_FOUND`: nonexistent UUID, unrelated account,
reverse-block-only account, report-history-only account,
waiting-acceptance-only relation, open-invitation-only relation and
ended-Team relation. Target existence is absorbed into the relation
predicate, the capability check precedes the predicate, and rate
budget is consumed only after authorization for a genuinely new
block row, so neither the error split nor rate exhaustion reveals
existence, nickname or target capability state.

`safety_unblock` succeeds only while the actor's own directional
block row exists, plus same-key replay returning the current
projection. A new-key duplicate unblock, reverse-block-only target,
unrelated account and nonexistent UUID are the same uniform `PT404`.
The reverse block is preserved and never revealed. Unblock restores
no invitation, acceptance, Team, condition, token or approval; a
later fresh block requires a new authorized relation. Duplicate
block and unblock heal run the existing `safety_terminate_pair`
cascade so a fixture/direct-SQL block row cannot resurrect a live
relation when removed.

Waiting/open-invitation/ended-relation block entry points are not
implemented. The report-target relation gate is also not decided
here: report submission keeps its `.013` target/context validation,
so an arbitrary existing UUID can still be reported and a nonexistent
UUID is `PT404`. That residual existence distinction is a separate
Owner decision, not part of Q5.

## Q6 capability contract

`formationAllowed` and `formation_require_formation` are unchanged.
The new `formation_require_safety` predicate is used only by block,
unblock, report, own block/report list, minimal projection and
`team_leave`. It requires a live authenticated session (enforced by
`formation_actor_account`), a not-revoked account guard,
registration completion, and account state `normal`, `restricted` or
`underage`.

| Actor | Safety block/unblock/report/list/targets | Own existing Team leave | General Formation |
|---|---|---|---|
| Normal, registration complete | Allowed, subject to Q5/team membership | Allowed | Existing rules |
| Restricted, registration complete | Allowed, subject to Q5/team membership | Allowed | Denied `PT403 ACCOUNT_RESTRICTED` |
| Underage, registration complete | Allowed, subject to Q5/team membership | Allowed | Denied `PT403 ACCOUNT_RESTRICTED` |
| Deletion-pending | Denied `PT403 ACCOUNT_RESTRICTED` | Denied `PT403 ACCOUNT_RESTRICTED` | Denied |
| Registration incomplete (normal/restricted/underage) | Denied `PT403 REGISTRATION_INCOMPLETE` | Denied `PT403 REGISTRATION_INCOMPLETE` | Denied |
| Deletion-pending and registration incomplete | Denied `PT403 ACCOUNT_RESTRICTED` | Denied `PT403 ACCOUNT_RESTRICTED` | Denied |
| Account guard revoked | Denied `PT404 RESOURCE_NOT_FOUND` | Denied `PT404 RESOURCE_NOT_FOUND` | Denied |
| No live session / revoked session | Denied `PT401 UNAUTHENTICATED` | Denied `PT401 UNAUTHENTICATED` | Denied |

`team_leave` first resolves membership: a non-member or nonexistent
Team is uniform `PT404` for every actor state. A restricted or
underage member leaves through the same atomic
`formation_team_dissolve_internal` path as a normal member: Team
disbanded, active-pair registry row deleted, selected acceptance and
condition profile/version/approval/state preserved audit-only,
exactly one generic partner notice, and repeat/same-key leave stays
idempotent without duplicate dissolution, slot return or notice.

General Formation denial for restricted/underage actors was verified
for invitation issue/send/accept, teammate selection, Team profile
save, condition save/get/decide, `my_teams`, `team_detail` and partner
photo access. The safety exception must not be reused as a general
Formation gate.

## Minimal projection consumption contract

R2-E-1 restricted UI entry path:

1. When the account capability shows restricted/underage, do not call
   `my_teams` or `team_detail`; call `safety_team_targets()` to list
   the only Teams the user can act on.
2. Render only `partnerNickname` (with a neutral fallback for null)
   and use `partnerUserRef` solely as the block/report target and
   `teamId` solely as the leave target or report `team_id` context.
3. Refresh the projection after block, leave, account switch and
   session/account-state change; do not cache it across accounts.
   A block or leave removes the Team from the next projection.
4. `PT403 REGISTRATION_INCOMPLETE`, `PT403 ACCOUNT_RESTRICTED`
   (deletion-pending) and `PT404 RESOURCE_NOT_FOUND` (revoked guard)
   are terminal for this surface; do not fall back to general
   Formation reads.

The projection locks the actor and snapshot partners' guards `SHARE`
in sorted order, validates the safety predicate, then re-reads active
Teams. A block, dissolve or revoke that commits first therefore
cannot produce a stale Team row, and a concurrent dissolve/block
waits for the projection transaction. Direct table access and the
private helpers remain unavailable to client roles.

## Lock order and transaction integrity

Canonical order is preserved and never reversed:

1. Live actor session via `formation_actor_account()`.
2. Pair inviter advisory locks for both members in sorted account
   order (`safety_pair_advisories`) for block/unblock/report;
   `team_leave` keeps its existing inviter advisory entry point.
3. Sorted account guards `UPDATE`. Block/unblock/report use
   `formation_lock_guards_present`, which locks only guards that
   exist so a missing target guard cannot throw before capability and
   relation checks and split existent/nonexistent targets. Every
   writer that could create a relation with the actor must take the
   actor guard, which the caller holds, so skipping a nonexistent
   target guard cannot invert the order.
4. Safety capability, receipt replay, relation authorization.
5. Domain rows through the existing cascade/dissolve primitives.
6. Receipt, operation, outbox and inbox writes.

Rate budget is consumed after authorization and only for a genuinely
new block row, an actual unblock or a new report. Duplicate/heal,
replay and denied attempts consume no safety rate budget. Forced
cascade failure still rolls back the whole block transaction.

Concurrency was verified with independent DB connections and lock
barriers for block vs invite issue/reissue/withdraw/leave/profile/
condition/photo/detail/replay, mutual block, block vs unblock in
both orders, concurrent duplicate block/leave/report, block/leave/
projection vs revoke, block vs restriction transition in both
orders, leave after a restriction transition, report after revoke,
and minimal projection vs block/dissolve/revoke. Accept-first and
choose-first were raced against the partner block; the reverse
orders are sequential denial-then-success checks because a denied
block transaction releases its locks on error (the choose check
additionally holds the pair advisories to prove the choose waits on
the lock barrier before succeeding). Choose-first creates the
authorizing Team and the partner block then dissolves it; a
waiting-only relation does not authorize a block. Leave-first makes
the later block `PT404` with no second notice; block-first makes
leave the idempotent already-disbanded success. Error code, message,
projection and rate consumption are uniform for unauthorized
targets; guard-lock wait time under contention is not claimed to be
timing-uniform.

## Verification

Local isolated PostgreSQL 17.12 (auth/storage stubs, no Docker):

- Clean migrations `.001`~`.015` apply: PASS.
- `tests/foundation.sql`, `tests/identity.sql`: PASS.
- `tests/invitation-db.mjs`: 22/22 PASS.
- `tests/team-db.mjs`: 22/22 PASS.
- `tests/team-condition-db.mjs`: 28/28 PASS.
- `tests/safety-db.mjs`: 26/26 PASS, including the Q5 oracle matrix,
  Q6 restricted surface/projection/general denial, Q7 regression and
  the concurrency checks above.
- Node unit suites (`shared`, `png-validation`, `pg-diagnostic`,
  `local-worker`, `invitation-worker`): 46/46 PASS.
- `.014` → `.015` direct-upgrade replica of
  `local.sh upgrade-r2e0b` (pre-existing active Teams, approved
  condition, pre-existing block row, restricted member; projection,
  general denial, report, block cascade, duplicate-block heal, list,
  unblock, fresh re-block `PT404`, repeat leave, fixture cleanup):
  PASS.

`NOT_RUN` locally: `tests/safety-http.mjs` and the other real
Auth/PostgREST/Edge HTTP suites (no Docker in this environment; they
are the CI foundation path), direct `local.sh upgrade-r2e0b`
execution under Supabase CLI/Docker (the isolated replica above is
the local evidence; the CI workflow does not invoke this upgrade
case), and all provider/staging/device verification.

## Dependency dispositions

| ID | Disposition |
|---|---|
| SAFE-R2D-09 | RESOLVED by `.015` Q5 relation authorization and uniform `PT404` |
| SAFE-R2D-04 | RESOLVED by `.015` Q6 safety capability and minimal projection |
| TEAM-R2B-02 | RESOLVED by `.015` restricted/underage `team_leave` exception |
| COND-R2C-03 | RESOLVED as regression-verified Q7 behavior; no code change |
| SAFE-R2D-08 | P1 TRANSFER unchanged: pre-registration phone invite reusable after block/unblock, including SMS during block; blocks real-SMS activation and Gate 2 claims |
| INV-R2A-01/02 | TRANSFER unchanged: secret-key custody/rotation and canonical phone identity; Gate 2/R8 |
| Report-target relation gate | Residual Owner decision; not implemented or decided here |
| Report taxonomy server enforcement | TRANSFER unchanged to R-36/B4 |
| Waiting/open/ended-relation block entry | Not implemented; requires a separate Owner decision and contract |

## R2-F integration checklist

- Restricted account: projection → report with Team context → block →
  projection empty → list → unblock → fresh block `PT404` → repeat
  leave; general Formation surfaces remain denied throughout.
- Relation oracle: unrelated, reverse-block-only, report-only,
  waiting-only, open-invitation-only, ended-Team and nonexistent
  targets return identical block/unblock errors over HTTP.
- Account-state transitions while the restricted UI is open:
  restriction, deletion-pending, registration incompletion and
  revoke must clear or deny the projection without stale targets.
- Q7 decide replay across restriction and block dissolution.
- `.014` → `.015` upgrade with pre-existing block rows and restricted
  members before any staging promotion; direct upgrade-case CI wiring
  remains a workflow decision outside this slice.
