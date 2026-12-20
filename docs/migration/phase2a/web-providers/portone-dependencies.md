# PortOne PASS/결제 의존성 분리 (Phase 2A-07)

> 기준선: main `96614cc582c23dd8819d11a98f8444959a682ba3` (PR #50 병합 확인).
> 확정 요구사항: PortOne PASS는 유지하고 실현금 결제는 제외한다(D-08). 크레딧은 유지한다.
> `portone|iamport` 매칭 파일은 기준선 기준 마이그레이션·문서 포함 51개(`package-lock.json` 제외 시 50개)다. 아래 분류는 결제 제거 시 PASS가 깨지지 않기 위한 수술 지도이며, 본 인벤토리는 어느 파일도 삭제하지 않는다.

## 1. SDK 분리 (중요 정정 포함)

| SDK | 선언 | 실제 사용 | 판정 |
|---|---|---|---|
| `@portone/react-native-sdk` | `frontend/package.json` dependencies | `frontend/src/features/social-profile/PassNative.tsx` 단 1곳 — 네이티브 PASS 시트(`IdentityVerification`, 복귀 스킴 `dongnefriend://`). 웹은 `PassNative.web.tsx` 스텁 | **PASS 전용, 보호** |
| `@portone/browser-sdk` | `frontend/package.json` devDependencies | **import 0건, 완전 미사용.** 웹 PASS·결제 모두 CDN 스크립트(`https://cdn.portone.io/v2/browser-sdk.js`)를 동적 로드한다 | 사문 의존성. 삭제해도 PASS·결제 어느 쪽도 깨지지 않음 (RM-07/RM-32) |
| `@portone/server-sdk` | package.json에 없음, Deno `npm:` 스펙 | 결제 웹훅 서명 검증에서만 사용 (`pilot-payments/webhook.ts`) | 결제 전용, 제거 후보 |
| CDN browser-sdk.js | `frontend/src/lib/portone.ts`가 주입 | 웹 PASS와 웹 결제가 같은 로더·같은 스크립트를 공유 | **공유, 보호** (§3) |

결제는 웹 전용이다. `pilotPaymentBrowser()`가 `Platform.OS === 'web'` + origin 일치를 강제하므로 네이티브 결제 SDK 사용은 없다. Swift(`ios/Reel`)에는 PortOne 코드가 없고 PASS는 UI 문구/데모 서비스 수준이다 — Swift PASS 실연동은 신규 구현이다.

## 2. PASS 전용 (KEEP)

| 파일/객체 | 근거 |
|---|---|
| `frontend/src/features/social-profile/PassNative.tsx` / `PassNative.web.tsx` | 네이티브 PASS 시트와 웹 스텁 |
| `frontend/src/features/social-profile/pass-attempt.ts` | PASS 시도 상태머신(15분 TTL, 서버 조회로만 확정, 콜백 불신) |
| `frontend/src/features/social-profile/PilotSignup.tsx` | `identity-start`/`identity-change-start` → 웹 `requestIdentityVerification` / 네이티브 `PassNative` 분기. 시도 ID를 AsyncStorage(`reel.pass-attempt`)에 영속해 복귀 시 서버 재확인 |
| `frontend/src/features/social-profile/pilot-api.ts`의 verification 부분 | `pilot-verification?action=…` fetch 래퍼 (파일 자체는 사진 액션과 공유) |
| `infrastructure/supabase/functions/pilot-verification/identity.ts` | `GET https://api.portone.io/identity-verifications/pass-<attempt>`, 채널 키·LIVE/TEST·버전 V2 검증, CI/DI 미수집 |
| `infrastructure/supabase/functions/pilot-verification/index.ts`의 identity 액션 | `identity-start`/`identity-change-start`/`identity-verify`. 복귀 URL `/onboarding` 또는 `/settings?section=phone`. **PASS Webhook 없음** — 서버 룩업이 유일한 확정 경로 |
| DB `app_private.v12_identity_attempts`, `public.pilot_identity` RPC, `public.identity_verifications`(provider=`portone_v2`), `app_private.verified_contact_phones` | 마이그레이션 `202612100095`, `202612020001` |
| `frontend/tests/integration/pilot-providers.test.mjs` | identity 룩업 바인딩 테스트 |

주의: `pilot-verification` Edge Function은 identity 경로뿐 아니라 photo-upload/photo-status/photo-cleanup/face-preview/identity-change 액션 전체를 담당한다. 함수 단위 삭제는 PASS와 사진·신원 변경을 함께 깨뜨린다.

## 3. 공유 의존성 (SHARED) — 결제 제거 시 수술 필요, 통째 삭제 금지

1. **`frontend/src/lib/portone.ts` (53행)** — 단일 CDN 로더가 양쪽을 서빙한다. `loadPortOne()`와 `PortOneResult`/`PortOneBrowser`/`PortOneWindow` 타입은 공유, `PortOneIdentityRequest` + `requestIdentityVerification`은 PASS, `PortOnePaymentRequest` + `requestPayment`는 결제 전용이다. 오류 문구 "인증·결제 화면"도 공유라 결제 제거 시 문구 수정이 필요하다.
2. **CSP (`scripts/build-pilot-web.mjs`)** — `script-src`의 `cdn.portone.io`는 PASS·결제 공유로 필수다. `connect-src`의 iamport 3호스트(`checkout-service`/`payment-bridge`/`tx-gateway-service.prod.iamport.co`)와 `frame-src`/`form-action`의 checkout+bridge는 이름상 결제용이나, **PASS 브라우저 흐름에도 필요한지는 레포에서 확인 불가(UNKNOWN)**. PASS도 같은 browser-sdk.js가 여는 창이므로 제거 전 PASS 실여정 검증이 필수다.
3. **환경 변수** — 공유: `PORTONE_STORE_ID`, `PORTONE_API_SECRET`(두 Edge Function이 각각 읽음), `DONGNE_PILOT_WEB_ORIGIN`(양쪽 origin 게이트, 로직 중복 구현). PASS 전용: `PORTONE_IDENTITY_CHANNEL_KEY`. 결제 전용: `PORTONE_PAYMENT_CHANNEL_KEY`, `PORTONE_PAYMENT_CHANNEL_MODE`, `PORTONE_WEBHOOK_SECRET`, `DONGNE_PAYMENT_WORKER_SECRET`. 클라이언트 `EXPO_PUBLIC_*` 중 PortOne 변수는 없으며 storeId/channelKey는 서버가 응답으로 전달한다.
4. **공통 인증/origin 모듈** — 두 함수 모두 Bearer 토큰 + 익명 사용자 거부 + origin 정확 일치 게이트를 쓰고, `_shared/http.ts`의 `serviceClient`와 `_shared/pilot-monitoring.ts`의 `observePilotRequest`를 공유한다. 모니터링 파일에는 결제 operations·Failure 타입·operation 추출 분기·provider 매핑(`identity-*`도 `portone`으로 태깅)·payments heartbeat 분기가 섞여 있어 파일 삭제가 아니라 수술 대상이다. `pilot-verification`도 import하므로 삭제하면 PASS 관측과 함수 자체가 깨진다.
5. **`infrastructure/supabase/config.toml`** — 두 함수 모두 `verify_jwt=false`(자체 인증). 결제 함수 항목만 제거 가능하다.
6. **DB 설정 스위치** — `app_private.v12_settings`의 `identity_verification`/`payment` 플래그가 한 테이블에 공존하고, `pilot_access` status의 `identity`/`payment` 필드를 클라이언트 `pilot-api.ts`의 zod 스키마가 함께 요구한다. 결제 필드 제거 시 클라이언트 스키마 동시 수정이 필요하다. 참고로 운영자 `switch` 액션은 matching/payment/recruitment만 토글 가능하고 identity 토글 경로는 없다.
7. **`frontend/app-links.json`** — `/payment-return`(결제)과 `/onboarding`(PASS 복귀)이 같은 association 경로 목록에 공존한다. 결제 경로만 제거한다.
8. **문서** — `docs/PROVIDER_SETUP.md`의 PASS 절과 결제 절, "공통" 표에 공유 변수가 혼재한다. `docs/DEPLOYMENT_RUNBOOK.md`, `docs/V17.3_OWNER_ACTIONS.md`(PASS)도 함께 정리 대상이다.

## 4. 결제 전용 (REMOVE_CANDIDATE — D-08)

| 파일/객체 | 근거 |
|---|---|
| `frontend/src/lib/pilot-payment.ts` 전체 | `pilot-payments/{available,start,verify}` invoke, `requestPayment`(CARD, 5,000원 고정), `/payment-return` 복귀 검증 |
| `frontend/src/app/payment-return.tsx`, `frontend/src/app/payment.tsx`, 루트 레이아웃 라우트 등록 | 결제 복귀·결제 화면 |
| 소비자 7파일 | `payment-return.tsx`, `friend-groups/ActivityCommitment.tsx`, `CommitmentModeration.tsx`, `commitment-api.ts`, `commitment-sections.tsx`, `meetings/meeting-entries.ts`, `people-discovery/DirectProposal.tsx` — 전부 `pilot-payment.ts` import. 단 `paymentStateLabel`은 크레딧/모의 표시에도 쓰이므로 라벨 분리 필요 |
| `infrastructure/supabase/functions/pilot-payments/{index,portone,webhook}.ts` 전체 | 액션 `available/start/verify/webhook/worker`, `api.portone.io/payments/...` pre-register/lookup/cancel |
| DB `app_private.v12_payments`, RPC `pilot_payment_begin/lookup/observe/claim/cancel_ready/finish`, cron `dongne-pilot-payments`(1분), Vault `dongne_payment_worker_endpoint/secret` | 마이그레이션 `202612100093`, `202612100094`, `202612100099` |
| 레거시 `public.deposits`/`payment_transactions` | 현행 파일럿 결제와 별개 레거시 |
| `frontend/tests/integration/portone-payment.test.mjs`, `pilot-payments.sql`, `pilot-payments/webhook.test.ts` | 루트 `package.json` test 스크립트와 `.github/workflows/checks.yml`이 참조하므로 함께 정리 |
| `PilotOperations.tsx`의 `dongne-pilot-payments` 라벨 | 운영 화면 표시 |

크레딧 경로는 PortOne을 우회한다. 모의 예치(`app_private.v7_mock_deposits`, `mock_deposit`)와 크레딧 모드(`creditMode`)는 `commitment-api.ts`에서 RPC 직행이며, 이는 크레딧 유지 결정(D-08)과 정합하다. 다만 `ActivityCommitment.tsx`의 `canPay`가 credit/mock/실결제를 한 식으로 묶으므로 결제 제거 시 이 분기 수술이 필요하다.

## 5. mock 경로와 fail-closed

- `mock_identity`: 클라이언트 버튼은 `mockMode`일 때만 노출되고, `mockMode`는 로컬 빌드 + 로컬 Supabase + `EXPO_PUBLIC_APP_MODE=mock` 삼중 게이트다. 서버 `pilot_identity`는 mock 환경에서 예외를 던지고, `record_identity`는 비로컬에서 provider `mock`/`portone_v2`만 허용한다.
- `verification-webhook` Edge Function은 PortOne이 아닌 레거시 relay(`IDENTITY_RELAY_SECRET`/`FACE_RELAY_SECRET`)이며 비로컬에서 사실상 차단된다. PASS 확정 경로와 무관하다.
- Fail-closed: PASS는 secret/store/channel 중 하나라도 없으면 503, origin 미설정/불일치 403, 채널·환경 불일치 시 예외, 클라이언트 콜백 불신·서버 룩업 확정. 결제도 설정 6조건 미충족 시 `available: false`/503이며 DB가 환경-채널 모드 쌍(staging=TEST, production=LIVE)을 강제한다.

## 6. PASS 보호 목록 (결제 제거 시 건드리면 PASS가 깨지는 것)

1. `frontend/src/lib/portone.ts`의 `loadPortOne` + CDN URL + identity 타입/메서드 — 파일 삭제 금지, 결제 타입만 제거.
2. CSP `script-src https://cdn.portone.io`와 그 테스트. iamport 3호스트는 **검증 전까지 보호**(UNKNOWN).
3. Edge Secret `PORTONE_STORE_ID`, `PORTONE_API_SECRET`, `PORTONE_IDENTITY_CHANNEL_KEY`, `DONGNE_PILOT_WEB_ORIGIN` — "결제용"으로 오인해 지우면 PASS가 503이 된다.
4. `pilot-verification` 함수 전체(identity + photo/face/identity-change 액션) + `config.toml`의 해당 항목 + `_shared/pilot-monitoring.ts`(수술만) + `_shared/http.ts`.
5. DB `pilot_identity` RPC, `v12_identity_attempts`, `identity_verifications`, `v12_settings.identity_verification`, `pilot_access`의 `identity` 필드와 클라이언트 zod 스키마.
6. 복귀 경로 `/onboarding`, `/settings?section=phone`과 `app-links.json`의 해당 항목, `PassNative.tsx` + `@portone/react-native-sdk`, `pass-attempt.ts`, AsyncStorage 시도 영속.
7. PortOne 콘솔 측 PASS 채널·스토어 계약 자체 — 결제 채널 해지와 분리 확인 필요(운영 상태 UNKNOWN).

이 목록은 [04_REMOVAL_MANIFEST.md](../../04_REMOVAL_MANIFEST.md)의 RM-29~RM-32 및 보호 목록과 정합하며, 본 인벤토리는 그 실행을 수행하지 않는다.
