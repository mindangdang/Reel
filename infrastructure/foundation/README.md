# Gate 2a — isolated local foundation

Owner approved Gate 2a after PR #76 (`050f561`). This is a separate workdir,
not the legacy `infrastructure/supabase` project. No remote CLI commands,
production data, product feature activation or provider integration.

## Run
Requires Node >=24, pinned Supabase CLI 3.5.0, local Docker context and psql.
From repository root:
```sh
npm exec --yes --package=supabase@3.5.0 -- supabase --version
bash infrastructure/foundation/local.sh start
bash infrastructure/foundation/local.sh reset
bash infrastructure/foundation/local.sh test
bash infrastructure/foundation/local.sh reset
bash infrastructure/foundation/local.sh test
bash infrastructure/foundation/local.sh stop
```
Only local ports 55321/55322; no linked project allowed. Reset destroys only
this disposable foundation. Tests create synthetic auth users via local
Auth admin and fixture SQL within a rollback transaction. Do not run against
another stack or set remote Docker context. Never copy local keys into git.
`local.sh start` creates a synthetic invitation Edge secret in the ignored
`supabase/functions/.env`; the DB stores only its digest verifier. R2-A
invitation implementation, lock order, R2-B consumption contract, and
unresolved issues are in [INVITATION_HANDOFF.md](INVITATION_HANDOFF.md).
Use `bash infrastructure/foundation/local.sh upgrade-r2a` for the immediate
`.006` to `.007` forward-upgrade check. R2-B team formation
(TEAM-07/09/10/12), its lock order, R2-C/R2-D consumption contracts and
unresolved issues are in [TEAM_FORMATION_HANDOFF.md](TEAM_FORMATION_HANDOFF.md);
use `bash infrastructure/foundation/local.sh upgrade-r2b` for the
`.008` to `.010` forward-upgrade check. R2-C team profile and matching
conditions (TEAM-11/COND), its revision/approval model, R2-D/R4
consumption contracts and unresolved issues are in
[TEAM_CONDITION_HANDOFF.md](TEAM_CONDITION_HANDOFF.md); use
`bash infrastructure/foundation/local.sh upgrade-r2c` for the `.010` to
latest forward-upgrade check with a pre-existing active Team. R2-D
block/report (SAFETY-01..03), its atomic cascade, lock order, R2-E/R2-F
consumption contracts and unresolved issues are in
[FORMATION_SAFETY_HANDOFF.md](FORMATION_SAFETY_HANDOFF.md); use
`bash infrastructure/foundation/local.sh upgrade-r2d` for the `.012` to
latest forward-upgrade check with a pre-existing approved condition.
R2-E-0b relation-authorized block, restricted-account safety/leave
capability and the minimal safety Team projection are in
[FORMATION_CLIENT_HARDENING_HANDOFF.md](FORMATION_CLIENT_HARDENING_HANDOFF.md);
use `bash infrastructure/foundation/local.sh upgrade-r2e0b` for the
`.014` to latest forward-upgrade check with pre-existing Teams, an
approved condition, a block row and a restricted member.
Accepter waiting recovery (`invite_my_waiting`, migration `.016`) is
covered by `tests/invitation-db.mjs` in `local.sh test`; use
`bash infrastructure/foundation/local.sh upgrade-waiting-recovery` for
the `.015` to latest forward-upgrade check with a pre-existing live
selection wait seeded before the upgrade.
Use `bash infrastructure/foundation/local.sh upgrade-formation-all` to run
every Formation direct upgrade in predecessor order, each asserting its
own step invariants, with the full `local.sh test` suite once after the
final step; the first failure stops the chain. CI runs this command in
the Backend foundation workflow.
`pgcrypto` is the sole added extension; verify its installed version with
`select extversion from pg_extension where extname='pgcrypto';` on the local DB.

## Reservation worker

Sprint 1 expiry/promotion materialization is driven by
`reservation-worker.ts` (port + `runOnce`/`loop`) through the
service-role RPCs `reservation_worker_candidates` /
`reservation_worker_process` (migrations `.021` + `.022`/
`.023` hardening). Execution budget (AUD2-04): one run
drains claim chunks up to a drain deadline (`--max-drain-ms`,
default 45s for `--once`, the interval for `--loop`) checked
before every claim and every process call; each claim is
sized to the remaining budget at the per-application budget
(`--per-application-budget-ms`, default 250ms, so about
180 applications per default run) and one RPC is bounded by
`--rpc-timeout-ms` (default 15s), so a run's wall time is at
most max-drain + rpc-timeout instead of chunk-size times a
slow RPC. Claimed rows unattempted at the deadline are
reported `deferred` and stay leased to the driver (the loop
reclaims them next iteration; a restart recovers them at
lease expiry), and timed-out process calls are reported
`timedOut` within `failed`. The claim chunk must also fit
its lease at the per-application budget or the driver
refuses the combination. Server claims reserve a fair
per-phase quota (payment expiry / wait-cap expiry / consent
expiry / promote: `floor(limit/4)` each plus rotating
remainder slots, AUD2-03) and rotate promote attempts
behind unattempted waiters (`last_worker_attempt_at`
ordering), so neither a waiting head nor an expiry flood
starves the other phases at any batch size; FIFO
acquisition among conflicting waiters is unchanged. The
executable entry point is `reservation-worker-run.mjs`:

```sh
SUPABASE_URL=http://127.0.0.1:55321 \
SUPABASE_SERVICE_ROLE_KEY=<local service role key> \
node infrastructure/foundation/reservation-worker-run.mjs --once
node infrastructure/foundation/reservation-worker-run.mjs --loop
```

No scheduler is registered by this repository. The connection
point for operations is exactly one of: invoke `--once` from an
external scheduler (cron, pg_cron `net.http_post`, hosted
scheduler) or run `--loop` as a long-lived process. Either way
the cadence must be at most 60 seconds (the loop refuses longer
intervals and schedules start-to-start: sleep is
`max(0, interval - elapsed)`, never a full interval stacked on
the run duration): until the worker runs, a due application keeps its
last projection and an unreleased expired tentative keeps
blocking conflicting acquisition. Duplicate drivers are safe —
the server lease/advisory protocol turns overlapping work into
`skipped`/`noop` — and a crashed driver recovers through lease
expiry with no local state. The script refuses non-loopback URLs
unless `REEL_RESERVATION_WORKER_ALLOW_REMOTE=1` is set (and then
requires HTTPS); the service-role key is injected only through
the environment and never logged. Hosted scheduling, key custody
for a deployed worker, and alerting on the structured JSON run
log remain separate operations decisions; Sprint 2 payment must
keep the same cadence premise against the payment deadline
(handoff 13 section 4).

## Payment foundation (Sprint 2 S2-A, migration `.024`)

Provider-neutral cash deposit domain; no real PG is selected,
configured or called (P8 gate). The schema accepts only provider
`fake`; `payment-provider.ts` is the port plus the deterministic
fault-injectable fake, and `payment-refund-worker.ts` drives
`payment_refund_claim` -> provider refund -> event ingest with
provider idempotency on reclaim. Domain transitions live in SQL:
obligations (KRW 10,000 per person, server-derived) are created
with the tentative reservation, `payment_intent_create` enforces
one active intent per obligation, `payment_provider_event_ingest`
(service-role) dedupes by `(provider, event_id)` and confirms the
meeting only when all four obligations are paid, and
`payment_cancel` applies the 6-hour / 30-minute-grace full-refund
windows. Amount mismatches and unknown refunds go to
`reconciliation_case` with no automated money movement, and
`settlement_line` has no victim-payout kind. Contract and
blocked items: `docs/migration/product-policy-delta/p0-b/14-sprint2-payment-handoff.md`.
Verify with `node tests/payment-db.mjs` in `local.sh test` and
`bash infrastructure/foundation/local.sh upgrade-sprint2-payment`
for the `.023` to latest forward-upgrade check.

## Meeting lifecycle (Sprint 2 S2-C/D, migration `.025`)

Local worker (.026): use the local stack's service role in the process
environment with `SUPABASE_URL=http://127.0.0.1:55321`. Run
`node infrastructure/foundation/lifecycle-worker-run.mjs --once` or
`--loop` (30 seconds, SIGTERM/SIGINT to stop). Each heartbeat reports
reservation, meeting, Group, fake refund and backlog counts. Group
work uses a transaction-scoped lease. A competing tick reports busy.
The next tick can retry after rollback or disconnect. A failed stage
does not suppress subsequent stages. Refund leases last 60 seconds.
Unknown outcomes stay in reconciliation. Review deadlines generate
alerts only. No remote scheduling or external payment provider is used.

Stacked on the payment foundation; Owner decisions 1-7
(2026-12-26, registry section 0.4) replace the `.024`
fail-closed dispositions: a delayed approval inside the
deadline is valid however late the webhook arrives, past the
deadline (or after termination) it refunds in full without
reviving confirmation, and one person's outside-window
cancellation cancels the whole meeting with only the
canceller held. The confirmed application gains a `meeting`
projection (venue with unanimous-consent changes, questions
with a 3-per-person quota and daily-share answer kind, group
chat open 6h before start to the scheduled end with 7-day
read / 90-day purge, GPS check-in evidence without raw
coordinates, versioned attendance adjudication, settlement
with 48h disputes and 7-day operator review, interest /
after / friendship). Attendees refund at settlement; the
fault candidate stays held under `held_external_review` with
the pre-decided equal-split victim distribution recorded
only -- no payout line exists before legal/PG review.
Contract: `docs/migration/product-policy-delta/p0-b/15-sprint2-meeting-handoff.md`.
Verify with `node tests/meeting-db.mjs` in `local.sh test`
and `bash infrastructure/foundation/local.sh
upgrade-sprint2-meeting` for the `.024` to latest
forward-upgrade check.

## Boundaries
- PostgREST verifies Bearer token signature/expiry; actor uses auth.uid/role,
  rejects anonymous/privileged users. Diagnostic RPC returns only boolean.
  No product registration endpoint. Shared TS actor requires a trusted verifier.
- Private schema, no client DML or internal RPC execution including service_role.
  No RLS allow policies. Slice writers must lock the complete sorted account
  guard set (SHARE versus UPDATE) before domain locks and current authorization
  before receipt lookup. Account epoch and revoke flag are distinct from purge.
- Trusted typed writers call receipt lookup then store in the same transaction;
  hash canonical UTF-8 input (TS NFC helper; SQL fixture uses fixed compact typed
  fields). No generic public write. Receipt scoped by actor/action/target/key;
  operation identity and outbox unique identity are independent of receipt.
  Business rejection rolls back effects in a subtransaction and commits safe
  rejection receipt; auth/validation/transient failures are not persisted.
  No TTL, purge, dispatch, lease or queue provider is enabled.
- Swift client is additive and not wired to demo/onboarding. Inject environment
  URL/public key and validated user token; no logs, no redirects, no automatic
  retries. For unknown write outcomes caller keeps original UUID.
- A11 KEEP/MODIFY/UNKNOWN and PASS shared protection remain intact in legacy.
  No copied legacy migration or deleted object. B8 final inventory and R-04 /
  GAP-027 real closure evidence remain open.

## Verification / next slice
Local Node shared tests, Swift typecheck and standalone mocked Swift RPC smoke passed. Local CLI cache missing;
sandbox rejects loopback listens and PostgreSQL shared memory, and simulator
service is unavailable. DB reset, verified JWT HTTP smoke and iOS XCTest
require CI or unrestricted local runtime; not yet PASS. Existing Expo source
was not edited (local older #73 checkout: unit 92 passed; aggregate npm test
blocked by loopback test). CI baseline workflow resets twice and tests.

GLOBAL_BLOCKER (before production/Gate 2): B3 final role grants and writer
review; B9 retention/TTL/tombstones, B6 queue/lease/fence/auth, B8 full baseline
inventory, DEP-G1-01/02, R-04/GAP-027 and separate provisioning approval.
SLICE_BLOCKER: OTP/session, approved PASS sandbox provider integration, face
verification, profile/photo storage split, action RLS and disclosure rules,
onboarding service wiring and actual iPhone test; no live provider without approval.
DEFERRED: APNs/provider queue, matching Q11–Q13 unresolved branches,
credit ledger, physical deletion and remote environment shutdown; no policy
numbers chosen. Gate 2/3 not GO; B3 DRAFT, B4 FREEZE_PENDING, B5 PARTIAL remain.
