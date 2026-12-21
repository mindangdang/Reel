# R1-C → R1-D (Gate 2a local only)

Base: main `fd026ccea9789d5c1e84dea123b4ecea7342a10f` (#83/#85).
No production provider, remote database or deployment; no R2, B3/B4/B9/Gate
closure. This is not production legal consent or a physical deletion flow.

## Local simulator

1. On a Mac with the pinned CLI, Docker and PostgreSQL client, run
   `bash infrastructure/foundation/local.sh start`, then `reset` only on
   this disposable stack. Use `bash infrastructure/foundation/local.sh test`
   for real JWT/PostgREST/Storage and server policy regression.
2. In `infrastructure/foundation`, run
   `node tests/create-onboarding-account.mjs`. Output is one synthetic
   email/password and **public** key; never provide the service-role key to
   the app. Make a fresh account for each full run.
3. Install the Debug simulator app. Launch with the public key as
   `SIMCTL_CHILD_REEL_LOCAL_PUBLIC_KEY` and argument `-foundation-local`
   (or configure these in Xcode's Run action). Only HTTP 127.0.0.1:55321
   is accepted. The explicit local-mode marker and validated public key
   persist in Debug across process death. A missing/invalid configuration
   fails closed; the old Debug shortcut flags have no effect in this mode.
   Sign out before explicitly returning to the old Debug demo mode with
   `-foundation-demo`. Demo and Release configs do not compile local mode.
4. Enter synthetic credentials, confirm independent synthetic policy rows,
   save region, nickname, intro, and ≥3 interests. Use a synthetic image
   (e.g. solid color), not personal or face-verification photos. Terminate
   and reopen after each saved step; the current server intent selects the
   missing step. An attested pending photo can complete after relaunch;
   cancel an unattested pending image before selecting new bytes. A failed
   replacement must preserve the old active photo.
5. Review, optionally save self-reported demographics, complete. Reopen
   and check completed status, toggle disclosure OFF, verify matching still
   not available, and exercise photo replacement/delete and reupload. Sign
   out/switch; check no previous profile/photo. For withdrawal, prepare,
   reauthenticate the same synthetic account, and check deletion_pending
   status after a fresh sign-in, not physical removal.

## Test separation

- `profile-http.mjs` adds a real JWT vertical checkpoint sequence to the
  existing backend HTTP suite; it runs on the isolated Linux foundation CI.
  Existing malformed PNG fixtures include missing PLTE and Swift RGB/RGBA
  metadata-stripped images. No migration changed.
- `LocalOnboardingIntegrationTests` includes mock transport, exact DTO
  keys, UUID/retry, route, restricted/no-profile, late response isolation,
  PNG raster/metadata contract. The opt-in
  `testLiveLocalVerticalSliceWhenConfigured` needs fresh synthetic account
  credentials via XCTest runner environment variables
  `REEL_LOCAL_PUBLIC_KEY`, `REEL_LOCAL_TEST_EMAIL`,
  `REEL_LOCAL_TEST_PASSWORD`. It is skipped in ordinary isolated macOS CI.
- Do not confuse Linux backend HTTP success or macOS mock tests with a real
  iOS-to-Supabase run. Record actual simulator execution, build and test
  counts before R1-D acceptance. Timing-only Demo smoke failures are
  separate from compile/functional failures.

Unresolved product policy is unchanged: retention, legal documents, actual
PASS/face/provider rules, candidate reads, optional profile fields, R2/R4+.
Candidate-photo disclosure is a server setting, not consent or a public URL.
