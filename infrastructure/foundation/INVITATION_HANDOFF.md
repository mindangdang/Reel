# R2-A Invitation Backend Handoff

Original baseline: `main` `2a31527c0ebddde551e7046c8f15a7742e8479d0`
(PR #90 merged, R1 `LOCAL_COMPLETE`, R2-0 Foundation reused).
Implementation head before main integration:
`777fd26c532bbb12fd8d721d7bd200f9e9aa9ac5`.
Integrated main: `c262c716e5f26f3706ab25531ac2508cc6fc1746`
(PR #92 merged; scoped `plist@5.0.1` High-audit fix).
Integration merge: `5e483731b01113f04789e8558a2cec98dee88c2c`.
Branch: `phase4/invitation-backend`. PR: #91.

This is Gate 2a isolated local implementation only. Fake/local delivery is
not SMS, APNs, PASS, staging, device, provider, B3/B4/B6/B9, or official
Gate verification.

## R2-A acceptance verdict

R2-A's own TEAM-01~06/08, relation-photo, and inbox scope is implemented
and locally verified. The independent-review hardening in forward-only
migration `.008` is included; migrations `.001`~`.007` were not rewritten.
No unresolved R2-A-owned P0/P1 remains. The P1 items below are explicit
boundaries transferred to Gate 2/R8, identity, R2-B, or R2-D, with the
blocking conditions stated in the disposition table. They are not PASS and
must not be treated as provider or official-Gate evidence.

Subject to the final PR-head CI recorded in PR #91, R2-A satisfies its local
acceptance criteria and becomes `LOCAL_COMPLETE` when PR #91 is merged.
That is not R2 `LOCAL_COMPLETE`, official B6 completion, or Gate 2/3 GO.
Real providers remain R8 and official acceptance remains R9.

PR #92 removed the High `plist` audit failure. Moderate npm audit entries
(22 package entries across `css-what`, `glob`, and `minimatch`) remain a
separate security residual; total vulnerabilities are not zero.

## Implemented APIs

| API ID | Status | Code location | Evidence |
|---|---|---|---|
| TEAM-01 | IMPLEMENTED | `public.invite_link_create(uuid,text)` in migration `.007`; Edge `supabase/functions/invitation/index.ts` action `create_link` | DB link lifecycle/replay test; HTTP Edge test in CI suite |
| TEAM-02 | IMPLEMENTED | `public.invite_send_phones(jsonb,uuid,text)` in `.007`; terminal-state phone projection hardened in `.008`; Edge action `send_phones` | DB member/nonmember, duplicate, blocked, resend/reissue, terminal receipt replay tests; HTTP Edge test in CI suite |
| TEAM-03 | IMPLEMENTED | `public.invite_preview(text)` in `.007`, authenticated-viewer block/same-team boundary hardened in `.008` | DB anon/authenticated valid/expired/invalid/blocked and rate-limit tests; HTTP anon test in CI suite |
| TEAM-04 | IMPLEMENTED | `public.invite_respond(text,text,uuid)`, `public.invite_respond_member(uuid,text,uuid)`, `public.invite_withdraw(uuid,uuid)`; response authorization/replay hardened in `.008` | DB accept/decline/withdraw, null-action, alias replay, blocked/invalid rate charging, duplicate, concurrency tests; HTTP accept/withdraw/member tests in CI suite |
| TEAM-05 | IMPLEMENTED | `public.invite_batches(uuid,integer)`, `public.invite_manage(text,uuid,uuid,bigint,uuid,text)`; null-action rejection in `.008` | DB cancel/close/resend/reissue/revision/idempotency/null-action tests; HTTP Edge resend/reissue test in CI suite |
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
- Migration `.008` forward-only replaces `.007` response/preview/manage and
  phone-projection functions. Existing signatures, owners, and ACLs are
  preserved by `CREATE OR REPLACE`; no R2-B/R2-D writer or provider is added.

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

## Independent review hardening (REV-01~05)

Codex independent-review findings were corrected in commit `777fd26` by
forward-only migration `.008` plus DB regressions. `.001`~`.007` were
preserved.

| ID | Correction | Verification evidence |
|---|---|---|
| REV-01 | SQL `NULL` action is rejected with `PT422` in bearer respond, member respond, and manage; it cannot fall through to decline or a successful no-op receipt. | `review: null action never mutates and duplicate token replay keeps acceptance DTO`; invitation remains `open`, no acceptance is created. |
| REV-02 | Duplicate/alias invitations resolve the bound acceptance through `invitation.acceptance_id`; same-key and duplicate-token replay return the canonical acceptance DTO with `duplicateWaiting=true` where applicable. Bound actor and current issuer access are rechecked before replay, and alias withdrawal propagates to the original acceptance/invitations and notifies the original batch. | Same review check covers canonical `acceptanceId`, exact replay DTO, third-party `INVITE_INVALID`, issuer-revocation replay denial/photo denial, and alias withdrawal. |
| REV-03 | Blocked, invalid, already-responded, expired, self-response, and expected idempotency-conflict response paths return sanitized envelopes (`404`/`409`/`410`/`422`) after actor/global rate consumption, so expected failures do not roll back their rate budget. Unknown bearer tokens and invalid member IDs are also charged. | `review: blocked previews and responses, invalid member IDs and receipt conflicts are bounded`; blocked attempts and invalid member ID reach `RATE_LIMITED`, and receipt conflict consumes the actor budget. |
| REV-04 | Authenticated preview resolves the known viewer and applies block/same-team boundaries before nickname disclosure; known phone target boundaries are also checked. Member-ID response is restricted to `member_push` invitations addressed to the actor. Anonymous bearer preview still has no actor identity to check. | Blocked authenticated preview returns uniform `INVITE_INVALID`; invalid/non-member response is uniform and rate-charged. Existing member/nonmember DB and HTTP suites remain in Foundation CI. |
| REV-05 | Same-key phone-send replay preserves uniform dispatch metadata but projects the invitation's current terminal state instead of resurrecting a stale `open` state. | `review: phone send receipt reflects terminal state`; after batch cancellation, replay returns the same invitation ID with `state='cancelled'`. |

These corrections close the R2-A-owned review findings. They do not close
the transferred P1 boundaries in INV-R2A-01~04.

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

### R2-B start conditions

R2-B local implementation may start when all of the following are true:

1. PR #91 is merged, so `main` contains migrations `.007`/`.008`, this
   handoff, and the PR #92 audit fix. Do not base R2-B on an unmerged R2-A
   branch unless the owner explicitly approves a stacked branch.
2. The R2-B branch is created from that latest `main`; migrations remain
   sequential after `.008` and `.001`~`.008` are not rewritten.
3. TEAM-07 is implemented only through the transaction contract above:
   Team creation, selection consumption, active-pair registry insertion,
   acceptance transition, and notification commit or roll back together.
   No public TEAM-07 success path may bypass `formation_acceptance_consume_selection`.
4. Team dissolution and active-pair registry deletion are designed and
   tested as one inseparable writer. If the registry is replaced, the
   same-team/count functions are replaced in the same migration before
   selection is enabled.
5. R2-B tests cover selection at the four-team limit, duplicate pair,
   dissolve/re-form, withdraw-versus-select, block-versus-select, and
   concurrent selection of the same acceptance.
6. R2-D may proceed in parallel only under the shared advisory/guard/domain
   lock order. R2-B must reserve the block-cascade/dissolution hook and must
   not claim block-driven team dissolution is complete until R2-D lands.
7. DTO naming (`waiting` vs catalog `waiting_choice`, camelCase vs
   snake_case) must be frozen or translated with contract tests before
   R2-E connects UI; this does not block R2-B backend schema work.
8. INV-R2A-01/02 do not block local R2-B schema/transaction work, but they
   block real phone collection, real SMS/member-push delivery, and any
   provider/Gate claim until Gate 2/R8 and identity decisions are verified.

## Tests run

### Local isolated PostgreSQL evidence (pre-`.008`)

Local isolated PostgreSQL 17.12 with Supabase auth/storage stubs, before the
independent-review hardening:

- Clean migration application `.001` through `.007`: PASS.
- Forward upgrade `.006` fixture to `.007`, existing delivery intent becomes
  `attempt = 1`: PASS.
- `tests/foundation.sql`: PASS.
- `tests/identity.sql`: PASS.
- Node unit suites (`shared`, PNG validation, PG diagnostic, local worker,
  invitation worker): 46 PASS.
- `tests/invitation-db.mjs`: 19 checks PASS at that point, covering
  grants/RLS, secret fail-closed, link/phone lifecycle, disclosure/photo,
  batch close, decline/cancel/reissue/resend/expiry, member/nonmember
  uniformity, duplicate prevention, blocked/same-team boundaries,
  capability, rate limits, worker secret/cancel, selection consumption,
  acceptance expiry, secret nonexposure, concurrency, rollback, and
  idempotency-key conflicts.

Docker/Supabase stack was unavailable in that local environment, so the
real Auth/PostgREST/Edge/Storage HTTP path was verified in CI rather than
claimed as a local pass.

### CI evidence at implementation head `777fd26`

- Backend foundation run `50958601150`, job `foundation`: PASS.
  - Clean installation and forward-upgrade paths in
    `.github/workflows/backend-foundation.yml` each run `local.sh test`,
    including `formation-db.mjs`, `invitation-db.mjs` (22 checks after
    `.008`), and `invitation-http.mjs` against real local
    Auth/PostgREST/Edge/Storage.
  - The workflow does not directly run `local.sh upgrade-r2a`; see
    INV-R2A-16.
- iOS run `50958601153`: `ios-plan`, `ios-build`, and `ios-app` PASS.
- App checks run `50958601154`: database, integration, upgrade,
  native-extension, ai-gateway, and e2e PASS; `quality`/`app-checks`
  failed only because that head predated the PR #92 High-audit fix.

### Integrated-head CI evidence

Integration merge `5e48373` contains main `c262c71` (PR #92 merged) plus
implementation head `777fd26`; the merge changed only `package.json` and
`package-lock.json` relative to `777fd26`, preserving `.007`, `.008`, and
all invitation tests.

- Backend foundation run `50968814762`, job `foundation`: PASS.
- App checks run `50968814855`: PASS, including `quality` (High npm audit
  gate), `app-checks`, database/integration/upgrade, native-extension,
  ai-gateway, and e2e.
- iOS run `50968814771`: PASS, including `ios-plan`, `ios-build`, and
  `ios-app`.
- Total check runs at integration merge `5e48373`: 16 success, 0 failure,
  0 skipped.

`local.sh start` creates `supabase/functions/.env` with a synthetic local
`REEL_INVITATION_SECRET_KEY` if absent. The invitation HTTP fixture writes
only the SHA-256 digest verifier into
`formation_invitation_config.secret_key_digest`. The raw key is never stored
in the DB.

## INV-R2A-01~16 disposition

`TRANSFERRED` means the item is outside R2-A's local acceptance scope and is
owned by the named later Slice/gate. It does not mean resolved or PASS.

| ID | Priority | Disposition | Owner | Blocking condition |
|---|---|---|---|---|
| INV-R2A-01 | P1 | TRANSFERRED | Gate 2/R8 + key-management owner | Blocks real phone collection, real delivery, key rotation, and provider/Gate claims. Does not block local R2-B schema work. |
| INV-R2A-02 | P1 | TRANSFERRED | Identity owner + Gate 2/R8 | Blocks canonical member/nonmember branching beyond confirmed Auth phone and provider delivery. Local R2-B may start; identity contract must freeze before R2-E/provider connection. |
| INV-R2A-03 | P1 | TRANSFERRED | R2-D | Blocks R2-D completion and any claim that block cascades through invites/waits/teams/photo/inbox. R2-B must reserve the dissolution hook under shared locks. |
| INV-R2A-04 | P1 | TRANSFERRED | R2-B | Blocks public TEAM-07 success and R2-B local completion until Team creation/selection consumption and dissolution/registry deletion are inseparable and tested. Does not block R2-B start. |
| INV-R2A-05 | P2 | TRANSFERRED | B3/PSD-07 + Gate 2 | Blocks public/provider exposure with approved source identity and rate numbers. Local atomic mechanism is implemented. |
| INV-R2A-06 | P2 | TRANSFERRED | R7/R8 | Blocks production universal-link/web landing. Fragment-only transport must be preserved. |
| INV-R2A-07 | P2 | TRANSFERRED | R2-E/B4 | Blocks client handling of lost issuance response until explicit reissue UX/contract is implemented. |
| INV-R2A-08 | P2 | TRANSFERRED | R2-E/B4 | Blocks stable large-history pagination. Current limit-only lists are local-scope only. |
| INV-R2A-09 | P2 | TRANSFERRED | B6/B9 | Blocks a defined restricted-recipient notification recovery guarantee. |
| INV-R2A-10 | P2 | TRANSFERRED | B6/R2-F | Blocks unattended expiry/purge operation until trusted scheduler/worker identity and retention policy exist. |
| INV-R2A-11 | P2 | TRANSFERRED | R8 | Blocks real SMS/APNs outcome and unknown-result reconciliation claims. Local fake `sent` is not delivery evidence. |
| INV-R2A-12 | P2 | TRANSFERRED | B9/R2-F | Blocks account-deletion/retention completion for invitation phone data. |
| INV-R2A-13 | P2 | TRANSFERRED | R2-E/B4 | Blocks final client list semantics until terminal-acceptance inclusion/filtering is frozen. |
| INV-R2A-14 | P2 | PARTIALLY_RESOLVED | B3/R2-F | `.008` charges blocked/invalid/already-responded/expired/self-response and expected respond receipt conflicts through envelopes. Null/invalid validation and raised manage conflicts can still roll back rate increments; decide and test those paths before public exposure. |
| INV-R2A-15 | P2 | TRANSFERRED | Owner/R2-E | Blocks final decline-while-waiting product semantics. Current behavior preserves the original waiting acceptance and records the second invitation as declined. |
| INV-R2A-16 | P2 | TRANSFERRED | CI/R2-F | Direct CI execution of `local.sh upgrade-r2a` (`.006` fixture to current `.008`) remains NOT_RUN. Clean and earlier forward-upgrade Foundation paths pass; add the workflow step through an authorized workflow change or record an equivalence decision. |

Separate security residual: Moderate npm audit entries (22) across
`css-what`, `glob`, and `minimatch` remain after PR #92. They are not
INV-R2A items and do not block the High audit gate, but they must remain
visible until compatible parent updates or separately reviewed major
overrides land.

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
| INV-R2A-14 | P2 | migration `.008`: `formation_respond_internal`, `invite_respond`, `invite_respond_member`, `invite_manage` | Failed abuse attempts consume rate-limit budget | `.008` envelope errors commit actor/global bucket increments for blocked/invalid/already-responded/expired/self-response and expected respond receipt conflicts; null/invalid validation raises before charging and raised manage PT409/PT422 paths can roll increments back | Set a small limit and repeat null-action respond/manage or version-conflict manage calls | Decide which validation/manage failures count; convert those paths to envelope returns or use a separate rate-limit transaction | Success, envelope-error, validation-error, and manage exception-error bucket counts and 429 reachability |
| INV-R2A-15 | P2 | migration `.007`: `formation_respond_internal` decline | Declining a second invitation while already waiting has explicit product meaning | Second invitation records `declined` and notifies inviter; original waiting acceptance remains | Accept link 1, decline link 2 from same inviter, inspect acceptances/notifications | Owner/R2-E decision: no-op, return existing waiting, or keep separate declined record | Decline-while-waiting state, notification, and wait-status consistency |
| INV-R2A-16 | P2 | `local.sh` `upgrade-r2a`; `.github/workflows/backend-foundation.yml` | CI directly verifies immediate `.006` predecessor upgrade to current migrations | `upgrade-r2a` exists and standalone `.006` fixture upgrade passed pre-`.008`; workflow runs clean and `.001`–`.004` forward paths to current `.008`, but still does not run `upgrade-r2a` | Inspect workflow; no `upgrade-r2a` step | Add workflow step through an authorized workflow change, or record why existing paths are equivalent | CI `.006` fixture to `.008`, then invitation DB/HTTP tests |
