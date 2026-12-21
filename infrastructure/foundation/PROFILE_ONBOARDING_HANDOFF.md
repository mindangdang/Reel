# R1-B — R1-C integration handoff (isolated Gate 2a)
Base: post-#81 main; current main `4177fcd89da6ccde9ab688b0f415b5a23d3dd1d7` adds migration documentation only. Q1–Q6 confirmed 2026-12-21; forward delta `202612210004_owner_onboarding_decisions.sql`. No provider,
remote migration/provisioning, legacy removal, Swift wiring, Gate 2/3 GO,
or B3/B4/B9/R-04/GAP-027 closure. This is a **draft implementation awaiting CI**.

## Transport and state
Use FoundationAPIClient with current real Supabase JWT and public key.
After authentication, call account_status_get (404 before identity_ensure_account). For normal accounts call identity_ensure_account then registration_intent_get on launch, re-entry,
successful mutation and ambiguous result. Domain account ID comes from C-50;
never send an actor or verification/account flags. Cancel/drop previous-account
requests and clear local photo bytes on logout/switch. No automatic write retries.

RPCs are POST /rest/v1/rpc/<name>; request keys below are literal. Success
is {data: ...}; failures follow R1-A PostgREST PTnnn mapping (message is safe code).
The Edge function wraps errors as {error:{code,message}}. B4 IDs are reused;
names/DTOs are isolated transport implementations, not a B4 freeze.

| B4 | RPC / request | data |
|---|---|---|
| IDN-05 | registration_intent_get {} | capability (R1-A C-50), consents[], profile, missingItems[] |
| IDN-06 | policy_consent_get {} | [{policyId,version,required,documentRef,granted}] |
| IDN-06 | policy_consent_record {p_policy_id,p_version,p_granted,p_idempotency_key} | {recorded:true} |
| IDN-16/21 | profile_get {} | profile DTO below |
| IDN-16/21 | profile_save {p_patch,p_revision,p_idempotency_key} | {revision} |
| IDN-20 | interest_catalog {} | string[] (178 Swift catalog IDs, no counts) |
| IDN-07 | registration_complete {p_idempotency_key} | current C-50 capability |
| IDN-17 | profile_photo_reserve {p_idempotency_key} | {photoId:UUID} |
| IDN-17 | profile_photo_commit {p_photo_id,p_idempotency_key} | {committed:true} |
| IDN-17 | profile_photo_delete {p_photo_id,p_idempotency_key} | {deleted:true} |
| F-12 / C-66 | candidate_photo_disclosure_set {p_enabled,p_idempotency_key} | current C-50 capability; increments profile revision |
| Q6 | account_status_get {} | {accountState,deletionRequestId?,deletionRequested} |
| Q6 | account_deletion_prepare {} | {challengeId,reauthenticationRequired:true}, or existing minimal status |
| Q6 | account_deletion_request {p_challenge_id,p_idempotency_key} | minimal status |
| IDN-17 internal transport check | profile_photo_access {p_photo_id,p_action:upload/read} | {objectName} (not a URL or authorization token) |

Profile DTO: {nickname:string?,intro:string?,region:string?,optional:{},
age:int?,gender:male|female|other|null,verifiedAge:int?,verifiedGender:male|female|other|null,
candidatePhotoDisclosure:bool,revision:int,interestIds:string[],photoId:UUID?,pendingPhotoId:UUID?}.
An absent profile returns null scalar values, revision=0, empty selections,
candidatePhotoDisclosure=true. Profile patch permits nickname, intro, region,
interestIds, age and gender. All omitted keys are preserved. Declared demographics
are separate from verified data (R8 trusted result only); after registration or
PASS initiation, demographics change is disabled pending policy. Integer age
0–999 is a representational local bound, not legal eligibility. All other
optional writes are rejected; previously stored optional values are not purged
but are not exposed. No client-supplied verified fields or location coordinates.

Q4: nickname 1–24, duplicate allowed; intro 5–100 extended grapheme clusters.
UAX #29 grapheme break data generated from local ICU 79/Unicode 17; NFC and
whitespace trimming, 4096 code-point technical cap, no controls. Swift and
server Unicode versions may differ for newly assigned characters. Region
continues the existing 구·시·군 syntax, not a gazetteer. Exactly 178 catalog IDs;
minimum three distinct known IDs per selection.

Q1/Q2: Required local versions terms, privacy, location, **disclosure** (F-12,
C-66 independent consent). Marketing is optional. local-v1/local-only refs are
synthetic, not legal publications. Registration atomically requires all current
required consents, valid nickname/intro/region, ≥3 interests and one valid
active photo. Missing items CONSENT_REQUIRED, NICKNAME_REQUIRED, INTRO_REQUIRED,
REGION_REQUIRED, INTERESTS_REQUIRED, PHOTO_REQUIRED. No PASS/face requirement
for registration. No invite intent; explicit invite acceptance stays R2.
Q3: candidate-photo setting defaults ON but does not grant consent or access.
OFF excludes matching (CANDIDATE_PHOTO_DISCLOSURE_REQUIRED). C-50 and private
matching gate also require PASS+face, normal/nonrevoked account, current required
consents and valid active photo. Formation remains independent of PASS/face.
Setting changes serialize with the exclusive guard and return fresh capability.
No relationship-based candidate read until R4.

## Photos
1. POST reserve RPC; persist returned photoId and request UUID.
2. Encode profile image as PNG (not original verification image), no text/
   EXIF metadata. POST /functions/v1/profile-photo?photoId=<uuid> with raw
   image/png, bearer/public key, max 5 MiB, dimensions ≤4096 (local technical
   safety limits, not production policy). Same bytes can retry; a changed
   image needs cancellation and new reserve. No overwrite, no caller paths.
3. Commit RPC only after upload. DB verifies a Storage object exists at the
   server-generated reserved path, attested object ID/version/size/MIME. Edge validates PNG CRC and decompressed scanline length, checks actual stored bytes, then calls service-role-only profile_photo_attest. On .003 upgrade, old un-attested photos are not accepted; reupload before registration/matching. Activation atomically retires previous
   active image. If commit fails, old image stays active; resume exposes pending
   ID. Retry exact request or cancel pending with delete RPC.
4. GET same Edge URL for ACTIVE image only, current JWT; no signed/public
   URLs or persistent shared cache. Do not log URL/bytes. Delete RPC logically
   retires the asset; repeated delete is safe; pending/retired bytes inaccessible.
5. All mutations blocked once face status differs from not_started
   (PHOTO_REAUTH_REQUIRED). Reauthentication/withdrawal after verification
   needs OD-03; no silent provider state change. R4 candidate relationship
   disclosure will need a new explicitly authorized projection; none enabled now.

Storage `reel-profile-photos` and `reel-verification-originals` both private,
no authenticated/anon object policies. No verification-original access/upload
surface, no signed URL issuance. Edge invokes profile_photo_access with caller
JWT before privileged Storage operation and again before responding. Service
role secrets only inside Edge; no client direct DML. A request already in flight
can race revocation after its last authorization check; bytes already delivered
cannot be recalled. No long-lived grant. DB/Storage are not an atomic unit:
upload-before-commit, failed commit, cancelled reservation or account revoke
can leave inaccessible bytes; retired metadata remains for later reconciliation.
No physical purge/TTL/worker in this slice, no production retention decision.
PNG allowlist, CRC and non-interlaced scanline checks are technical local limits; full pixel decoder/malware scan/quota/abuse protection remain production work. Storage API and DB are not transactional; privileged out-of-band blob deletion without catalog change cannot be detected by a DB-only check.

## Q6 — restricted status and withdrawal
Restricted, underage and deletion_pending accounts cannot use general profile,
formation or matching functions. Dedicated account_status_get exposes only
own account state and request ID, not profile or verification data. A normal
revoked account is still denied. To request deletion: prepare challenge with
the current live session; explicitly sign in again as the same Auth subject
in a NEW session; submit challenge and idempotency UUID with that JWT. Refresh
of old session, another subject or previously created session are not proof.
No external provider adapter here; real local GoTrue password sign-in is the
test proof. The request transaction locks session then exclusive account guard
then domain and receipt; inserts exactly one request, sets deletion_pending,
revokes guard and all mapped existing sessions. Old tokens receive 401; after
a fresh sign-in status/replay returns the existing request without restoring
ordinary access. UI clears sessions/media; no physical deletion, cascade,
worker, cancellation policy or production challenge expiry is decided here.
Requested account state stays pending until a future approved flow. 

## Retry and concurrency
Every RPC mutation takes current live session, account guard, per-account
domain lock, then receipt lock. Registration takes exclusive guard from start.
Immutable operation keys for registration/photo commit complement receipts;
revision conflicts prevent lost profile edits. Same idempotency UUID + same
canonical payload returns acknowledgement; changed payload -> 422
IDEMPOTENCY_KEY_CONFLICT. Current authorization is evaluated before replay;
retired photo commit is not replayable. C-50 is reprojected, not historical.
Read current state after ambiguous results. 
401 UNAUTHENTICATED (expired/logout), 403 ACCOUNT_RESTRICTED /
REGISTRATION_INCOMPLETE / PHOTO_REAUTH_REQUIRED / REAUTHENTICATION_REQUIRED /
CANDIDATE_PHOTO_DISCLOSURE_REQUIRED / PHOTO_REQUIRED / CONSENT_REQUIRED, 404 RESOURCE_NOT_FOUND
(not owned or revoked), 409 CONSENT_VERSION_STALE / VERSION_CONFLICT /
INVALID_STATE (missing/invalid bytes or pending reserve) / DEMOGRAPHICS_CHANGE_PENDING, 422 VALIDATION_FAILED,
503 PROVIDER_UNAVAILABLE. No replay after revoke. Refresh on expiry only
through R1-A; if server state changed, refresh DTO and use new key for a new
intent. No retry of validation errors with changed payload under old key.

## Verification / limitations
Original PR #83 head 1a4ba386: Backend foundation 50743094085 PASS, App checks
50743094068 PASS; iOS 50743094224 build PASS, aggregate FAIL because main
advanced during run. These are NOT evidence for the Q1–Q6 delta.
Local preflight failed (offline CLI, home, loopback); workspace disconnected
again. Remote isolated CI is the execution route. New suite retains original
assertions, supplies valid prerequisites to R1-A matching fixtures, adds Q1–Q6
cases with real JWT/Storage and valid synthetic PNG, and upgrades from .001,
.002 and .003 (existing account/profile/consent preserved).
Q1: missing requirements + un-attested object rejection + completed registration.
Q2: independent version, missing/stale consent, default setting not consent.
Q3: default ON, server gate OFF/re-enable, original/foreign read denied.
Q4: Swift-style grapheme boundaries, catalog 178, duplicate nickname and
invalid/duplicate/minimal interest cases.
Q5: separate declared and verified projection, spoof rejection, optional rejection.
Q6: restricted/underage, same/foreign session proof denial, fresh session,
concurrent request, old session revoked, fresh status/replay.
New CI result pending at time of handoff. No production deployment, actual
provider mapping, candidate read, legal publication or deletion execution.
