# R1-A — internal identity / R1-B handoff

Scope: Owner-approved Gate 2a isolated local baseline; R8 owns external
PASS/Google/Apple/SMS/face. No Gate 2/3 GO, B3/B4/B9 closure, R-04 closure,
remote provisioning, consent/profile/photo implementation or onboarding wiring.
Base: main `6747da7b6482f2aae73680dccfa5461be19a3dc6` (PR #80;
PR #79 is the original R1-A baseline).

## Account / actor contract

- `auth.users.id` is the Auth subject; `reel_private.user_account.id` is the opaque
  stable domain account ID, also `account_guard.principal_id` and all future
  domain foreign keys. `auth_identity.auth_user_id` is unique; mapping allows
  future many Auth identities to an account, but no account linking/merger is
  exposed. PASS duplicate/mismatch handling remains OD-03/05/R8.
- PostgREST verifies JWT; `reel_private.actor()` is the raw Auth subject, not a
  domain ID. `live_subject()` requires a current Auth session tied to that
  subject, no session revocation or Auth ban; `lock_actor()` resolves domain
  account and locks its guard for SHARE, rejects revoked accounts. This is a
  deliberate forward change to the baseline helper; all existing receipt/
  outbox operations use **domain** account ID from now on.
- `identity_ensure_account()` (no arguments) creates a pending domain account
  idempotently, with a per-Auth-subject transaction lock and unique binding.
  `identity_context()` (no arguments) returns current own capability only.
  `identity_end_session()` explicitly revokes only the JWT's session; then
  GoTrue local-scope logout invalidates its refresh token. No direct tables,
  arbitrary ID lookup, service_role RPC grants, public state setters, or
  anonymous access. Private tables deny by default even if grants drift.
- Response envelope `{data: {accountId, authTier, registrationComplete,
  passStatus, faceStatus, accountState, profileAllowed, formationAllowed,
  matchingEligible, missingItems}}`. C-50 is DB-derived. Pending account
  can edit its own future profile; registered normal accounts can perform
  Formation without PASS/face; matching requires registration, both
  verifications and normal/nonrevoked state. Check both teammates under
  guards and all relationship/domain rules at future action time.
- `require_capability('profile'|'formation'|'matching')` is a private
  fail-closed single-actor helper (B4 safe error codes). For multi-account
  actions acquire session lock then **complete sorted** guard set before
  domain and receipt locks; do not call the single-actor lock first if that
  breaks ordering. Re-check eligibility after locking. Current deny behavior
  for restricted/underage/deletion_pending is a local safe boundary, not
  final PSD-06 policy, and not physical deletion.
- `change_account_guard(account, revoke)` uses UPDATE and bumps epoch.
  Future typed trusted transitions must call it in the same transaction
  **before** writes changing account/eligibility. No application grants.
  Registration completion must require consent versions (C-12/C-66) and
  atomically commit; R1-B must not expose a client-set completion flag.
  R8 supplies verified attempt/evidence binding (see `identity-provider.ts`);
  no invented PASS policy, expiration numbers, or provider result setter.

## Swift

`AuthService` (refresh, capability, logout), `AuthSession`,
`SessionFoundation` actor (start with real adapter, restore, accessToken,
capability requery, logout), `KeychainSessionStore` and injected cache reset.
One session actor per environment; use a distinct environment Keychain namespace,
never share with Expo. R1-C wires lifecycle/UI, cache and cancellation of
in-flight account requests (the session actor cancels its own refresh and
checks generation; a product API caller must discard responses from prior
account generations). Use the existing FoundationAPIClient, no automatic
mutation retries; preserve original idempotency key when retry is allowed.
Logout clears locally first; network failure is reported, not remote success.
Session capability is server-derived, client UI is not the security boundary.

`LocalAuthService` is DEBUG-only and restricted to 127.0.0.1:55321 with a public
key. Password signup is disabled in CLI config; synthetic accounts are created
by local test harness with local admin credentials (never shipped in app).
The 60-second JWT lifetime applies **only** to this disposable local CLI
config so the real expiry test is executable, not a production TTL decision.
Release and Demo contain no local adapter or credentials. No onboarding changes.

## Verification

`bash infrastructure/foundation/local.sh {start|reset|upgrade|test|stop}` uses the
existing isolated script. SQL transactions test default grants/RLS, account
guards and capability, mocked claims only for SQL-layer tests; HTTP uses
real Auth-issued tokens, distinct users, parallel account ensure, revoked
account/session, provider fixture transitions via local psql, expiry, refresh
and logout. CI tests a clean install, then the forward upgrade via the local-only
`local.sh upgrade` command, which resets to the prior baseline and applies
the new migration. No legacy/remote target.
Swift XCTest covers real Keychain (simulator), session restore, single-flight
refresh, account-switch late result, error distinction, logout and local
adapter HTTP contract using injected transport. Real JWT integration is in
the backend workflow, not the separate macOS simulator job. Release binary
guard runs in iOS workflow.

CI evidence — PR #81 implementation head `ea4b2940e800152771b53af0098479a944c082a6`:

- [Backend Foundation run 50638374962](https://github.com/mindangdang/Reel/actions/runs/50638374962): **PASS**. Clean installation and forward upgrade both applied migration `202612200002_identity.sql`; SQL isolation/capability and real JWT expiry, refresh and logout passed twice.
- [App checks run 50638374943](https://github.com/mindangdang/Reel/actions/runs/50638374943): **PASS**, including legacy DB regression, quality, browser E2E and aggregate on the PR #80 base.
- [iOS run 50638374942](https://github.com/mindangdang/Reel/actions/runs/50638374942): Debug app/XCTest bundle and Release build **PASS**; Release binary guard (Demo code and local Auth bypass absent) **PASS**; XCTest **FAIL** (62/63 unit tests, including 7/8 session tests; real Keychain storage/restore/logout failed with generic storage error; 2/4 UI smoke passed). The same two UI smoke failures reproduced on [main #80 run 50638223155](https://github.com/mindangdang/Reel/actions/runs/50638223155): profile completion remained in loading and the date edit screen rendered but XCTest accessibility lookup timed out. The original non-escaping transport compile failure was corrected by marking the retained initializer parameter `@escaping`.

Follow-up head `29842c4f35ab4d52cd57dbba516c5ad8bda85084`: [Backend Foundation 50641195511](https://github.com/mindangdang/Reel/actions/runs/50641195511) and [App checks 50641195523](https://github.com/mindangdang/Reel/actions/runs/50641195523) **PASS**; [iOS 50641195535](https://github.com/mindangdang/Reel/actions/runs/50641195535) **FAIL**. Debug build, entitlement inspection, Release build and Release binary guards passed. The app could not launch: the unit/Keychain suite did not execute and 0/4 UI tests passed (launch failures, not UI assertions).

Root cause evidence: run 50638374942's simulator Security log recorded Reel `copy_matching` and `delete` returning -34018 (missing app identifier/access group) with signing disabled. The subsequent run 50641195535 generated `FAKETEAMID.app.reel.onboarding` in the simulator xcent (linked into `__TEXT,__entitlements`), then manually replaced the app's signature with restricted entitlements. Its xcresult crash reports show `SIGKILL (Code Signature Invalid)`, termination namespace `CODESIGNING`, `Taskgated Invalid Signature`; launchd reports restricted entitlements and failed signature validation. The post-build re-sign is removed. Xcode's own simulator-only signing and embedded app ID supply the default private Keychain group; CI inspects those artifacts, preflights actual simctl install/launch/terminate, and logs the launch boundary if it fails. Real Keychain operations, tests, Release signing/guards and application code are unchanged in this follow-up. The previous Debug blur opt-in remains as-is. Fresh simulator launch, Keychain and UI acceptance results remain pending until the new CI run completes.

These are isolated CI/simulator checks, not provider integration, real-device
validation, or Gate 2/3 acceptance.
