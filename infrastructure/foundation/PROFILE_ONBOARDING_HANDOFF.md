# R1-B — R1-C integration handoff (isolated Gate 2a)
Base: main `daeb1172a6a61f17aa90f983ce432d8018a0a15b`. No provider,
remote migration/provisioning, legacy removal, Swift wiring, Gate 2/3 GO,
or B3/B4/B9/R-04/GAP-027 closure. This is a **draft implementation awaiting CI**.

## Transport and state
Use FoundationAPIClient with current real Supabase JWT and public key.
After identity_ensure_account, call registration_intent_get on launch, re-entry,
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
| IDN-17 internal transport check | profile_photo_access {p_photo_id,p_action:upload/read} | {objectName} (not a URL or authorization token) |

Profile DTO: {nickname:string?,intro:string?,region:string?,optional:object,
revision:int,interestIds:string[],photoId:UUID?,pendingPhotoId:UUID?}.
An absent profile returns null scalar values, revision=0, empty selections.
Patch accepts only nickname, intro, region, interestIds, optional. Omitted keys
are preserved; optional object replaces all optional fields ({} clears it).
Nickname 1–24 Unicode code points; intro 5–100, no control characters; region
matches Swift 구·시·군 format, excludes broad metropolitan names, not a full
administrative gazetteer. Three or more distinct valid IDs in any interest
write. Optional allowlist: height 140–200, MBTI, drinking/smoking/exercise/pets/
texting/weekend (none/sometimes/often), school/major/job (≤100 chars).
No verified gender, age, social IDs, exact coordinates, photos in JSON,
or external provider inputs. Swift grapheme limits vs SQL code points may differ.

Required local policy versions (terms, privacy, location) match existing
SwiftUI consent screen; marketing is optional and can be withdrawn.
`local-v1` and `local-only:*` are synthetic fixtures, NOT legal text.
Registration checks all active required versions + nickname + intro + region
+ ≥3 interests, in a single DB transaction with exclusive account guard.
Missing items: CONSENT_REQUIRED, NICKNAME_REQUIRED, INTRO_REQUIRED,
REGION_REQUIRED, INTERESTS_REQUIRED. Photo is not a registration gate in this
local slice; exact photo requirement, disclosure consent relationship, gender
and verification sequencing need Owner/Muse alignment. No invite intent
handoff, explicit invite acceptance remains R2. User may register without
PASS/face; registration_complete returns matchingEligible=false until
both verifications; no client setter exists.

## Photos
1. POST reserve RPC; persist returned photoId and request UUID.
2. Encode profile image as PNG (not original verification image), no text/
   EXIF metadata. POST /functions/v1/profile-photo?photoId=<uuid> with raw
   image/png, bearer/public key, max 5 MiB, dimensions ≤4096 (local technical
   safety limits, not production policy). Same bytes can retry; a changed
   image needs cancellation and new reserve. No overwrite, no caller paths.
3. Commit RPC only after upload. DB verifies a Storage object exists at the
   server-generated reserved path. Activation atomically retires previous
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
PNG chunk allowlist rejects common embedded metadata; full image decoding/
malware scan, quota, abuse protection, and image validity/format policy are
future production work.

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
REGISTRATION_INCOMPLETE / PHOTO_REAUTH_REQUIRED, 404 RESOURCE_NOT_FOUND
(not owned or revoked), 409 CONSENT_VERSION_STALE / VERSION_CONFLICT /
INVALID_STATE (missing bytes or pending reserve), 422 VALIDATION_FAILED,
503 PROVIDER_UNAVAILABLE. No replay after revoke. Refresh on expiry only
through R1-A; if server state changed, refresh DTO and use new key for a new
intent. No retry of validation errors with changed payload under old key.

## Verification / limitations
Local preflight FAIL: missing pinned CLI cache, home unwritable, loopback
allocation denied. Standalone initdb failed shared memory permission.
Local execution environment disconnected and did not recover; remote branch
implementation transferred through GitHub connector. No local DB/Auth/Storage
PASS, no local static compiler result. Backend CI runs existing R1-A tests,
new JWT profile/media smoke, clean install and upgrades from .001 and .002
(with R1-A account preservation check). CI pending at handoff creation.
No real providers, operational policies, counts, candidate reads, verified
gender, social ID linkage, legal version publication, or physical deletion.
Policy version re-consent is checked by registration completion and resume,
not globally wired into R1-A formation/matching capability for existing users;
global renewal gating/required withdrawal remains policy/integration work.
No production deployment readiness claim. 
