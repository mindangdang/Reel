# 외부 공급자 인벤토리 (Phase 2A-07)

> 기준선: main `96614cc582c23dd8819d11a98f8444959a682ba3` (PR #50 병합 확인).
> 방법: 레포 전체에서 SDK import, 외부 HTTP URL, 환경 변수 이름, Webhook, Cron, Callback, 공급자 문서를 검색했다. 환경 변수는 **이름만** 기록한다.
> 판정 원칙: 코드에 환경 변수 이름이 존재한다는 사실만으로 실제 공급자가 설정됐다고 판정하지 않는다. 레포 문서(`docs/V17.3_OWNER_ACTIONS.md`, `docs/migration/01_PRODUCT_SPEC.md`)의 미설정 주장이 있는 항목은 CONFIG_REQUIRED, 주장조차 없는 항목은 UNKNOWN으로 표기하며, 어느 쪽도 운영 설정이 검증된 것은 아니다. `CONFIGURED_VERIFIED` 판정 가능한 항목은 0건이다.

## 1. 공급자 전수 표

Target Status: `KEEP` / `REPLACE` / `REMOVE_CANDIDATE` / `UNDECIDED`.
Configuration Evidence: `CONFIGURED_VERIFIED` / `CONFIG_REQUIRED` / `UNKNOWN`.

| Provider | Purpose | Code Path | SDK | Environment Variable Names | Callback/Webhook | Target Status | Configuration Evidence | Verification |
|---|---|---|---|---|---|---|---|---|
| Supabase Auth | OAuth·이메일 OTP·MFA·세션 | `frontend/src/infrastructure/supabase/client.ts`, `features/social-profile/oauth*.ts` | `@supabase/supabase-js` | `EXPO_PUBLIC_SUPABASE_URL`, `EXPO_PUBLIC_SUPABASE_PUBLISHABLE_KEY` | `<PILOT_ORIGIN>/auth-callback`, `dongnefriend://auth-callback`; 공급자 콘솔 등록값 `https://<SUPABASE_HOST>/auth/v1/callback` | KEEP (전화 SMS OTP 신설, Kakao 제거, 웹 이메일 OTP 채택은 OD-19) | CONFIG_REQUIRED | 대시보드 provider·Redirect allowlist 조회 (1.5-1) |
| Supabase DB (PostgreSQL/RLS/RPC) | 전 도메인 데이터·권한 | `infrastructure/supabase/migrations/` 169개, `frontend/src/infrastructure/supabase/{rpc,contracts}.ts` | `@supabase/supabase-js` | 위와 동일, Edge `SUPABASE_URL`, `SUPABASE_SECRET_KEYS`, `SUPABASE_SERVICE_ROLE_KEY` | 없음 | KEEP | CONFIG_REQUIRED | 호스팅 프로젝트·적용 마이그레이션 조회 |
| Supabase Storage | 프로필 사진·추억·Moment (private 버킷 3개: `profile-photos`, `group-memories`, `group-moments`) | `frontend/src/components/photos.tsx`, Edge `memory-photos`, `group-moments`, `pilot-verification` | `@supabase/supabase-js` | 위와 동일 | 없음 (signed URL) | KEEP | CONFIG_REQUIRED | 버킷·정책 조회 |
| Supabase Realtime | 채팅·발견·약속 리비전 채널 | `frontend/src/app/_layout.tsx`, `features/chat/`, `features/discovery/`, `features/meetings/` | `@supabase/supabase-js` | 위와 동일 (CSP `wss://`) | 없음 | KEEP | CONFIG_REQUIRED | 채널 동작 스테이징 검증 |
| Supabase Edge Functions | 공급자 연동·워커 9개 (§2) | `infrastructure/supabase/functions/` | `npm:@supabase/supabase-js@2.120.0`, `jose` | §2 표 | 함수별 (§2) | KEEP (결제·레거시 제외) | CONFIG_REQUIRED | 배포 목록·Secret 이름 조회 |
| pg_cron / pg_net / Vault | 스케줄 18종, Edge 호출, secret 이름 10종 | `infrastructure/supabase/migrations/` | 없음 (확장) | Vault 이름 `dongne_*_endpoint/secret` 10종 | cron → Edge (pg_net 경유) | KEEP (결제 cron 제외) | CONFIG_REQUIRED (pg_net/Vault는 마이그레이션이 만들지 않음) | 확장 활성화·Vault 입력 조회 |
| Apple Sign In | OAuth 로그인 | `features/social-profile/oauth-native.ts`, `frontend/app.json` (`usesAppleSignIn`) | `expo-apple-authentication` | 없음 (Supabase 대시보드 설정) | Supabase Auth 경유 | KEEP | CONFIG_REQUIRED | Apple Developer·Supabase provider 조회 |
| Apple 서버 알림 | 계정 이벤트 수신 | Edge `pilot-apple-events` (`appleid.apple.com` JWKS 검증) | `jose` | `APPLE_NOTIFICATION_AUDIENCE` | `https://<SUPABASE_HOST>/functions/v1/pilot-apple-events` | KEEP | CONFIG_REQUIRED | Apple 콘솔 등록 조회 |
| Apple 계정 삭제 revoke | 토큰 폐기 | **미구현** (`/auth/revoke` 호출 없음) | 없음 | 없음 | 없음 | KEEP (신규 구현 필요) | CONFIG_REQUIRED | 구현 후 실계정 검증 |
| APNs (직접) | iOS 푸시 | **직접 연동 코드 없음.** Swift에 entitlements·토큰 등록 없음 | 없음 | 없음 | 없음 | KEEP (D-12 신규 구축) | CONFIG_REQUIRED | Apple Developer 키·실기기 검증 |
| Google OAuth | 로그인 | `features/social-profile/oauth-native.ts`, `frontend/app.config.ts` | `@react-native-google-signin/google-signin` | `EXPO_PUBLIC_GOOGLE_WEB_CLIENT_ID`, `EXPO_PUBLIC_GOOGLE_IOS_CLIENT_ID`, `EXPO_PUBLIC_GOOGLE_IOS_URL_SCHEME` | Supabase Auth 경유 | KEEP | CONFIG_REQUIRED | Google Cloud 클라이언트 조회 |
| Kakao Login | 로그인 | `features/social-profile/oauth.ts`, `lib/auth-config.ts` | 없음 (Supabase provider 경유) | 없음 (Supabase 대시보드 설정) | Supabase Auth 경유 | REMOVE_CANDIDATE (F-02 RETIRED, RM-34) | CONFIG_REQUIRED | 제거 후 로그인 여정 |
| Kakao 대중교통 | 길찾기 캐시 | Edge `transit-refresh`, `_shared/kakao-transit.ts` (`dapi.kakao.com`) | 없음 (HTTP) | `KAKAO_MAP_REST_API_KEY`, `KAKAO_TRANSIT_ENABLED`, `TRANSIT_WORKER_SECRET` | cron 2분 | UNDECIDED (OD-06/OD-12, 기본 off) | CONFIG_REQUIRED | 유지 결정 후 키·호출 검증 |
| PortOne PASS | 본인인증 (19세+, 매칭 게이트) | `frontend/src/lib/portone.ts`, `features/social-profile/PassNative.tsx`, Edge `pilot-verification` | 웹 CDN `cdn.portone.io`, `@portone/react-native-sdk` | `PORTONE_STORE_ID`, `PORTONE_API_SECRET`, `PORTONE_IDENTITY_CHANNEL_KEY`, `DONGNE_PILOT_WEB_ORIGIN` | 복귀 `/onboarding`, `/settings?section=phone`. Webhook 없음(서버 조회 확정) | KEEP | CONFIG_REQUIRED | 계약·채널·Secret 조회, 실여정 검증 |
| PortOne 결제 | 5,000원 카드 보증금 | `frontend/src/lib/pilot-payment.ts`, Edge `pilot-payments` | 웹 CDN 공유, `@portone/server-sdk`(Deno `npm:`, 웹훅 서명) | `PORTONE_STORE_ID`, `PORTONE_API_SECRET`(공유), `PORTONE_PAYMENT_CHANNEL_KEY`, `PORTONE_PAYMENT_CHANNEL_MODE`, `PORTONE_WEBHOOK_SECRET`, `DONGNE_PAYMENT_WORKER_SECRET` | 복귀 `/payment-return`, Webhook `/functions/v1/pilot-payments/webhook`, cron 1분 | REMOVE_CANDIDATE (D-08, RM-29~RM-32) | CONFIG_REQUIRED | 진행 중 결제/환불 부재 확인 (1.5-1) |
| SMS 공급자 | 전화 OTP 발송 | **없음.** 전화 OTP 코드 자체가 Expo/Swift에 실연결 없음 | 없음 | 없음 | 없음 | KEEP (D-05 신규 계약) | CONFIG_REQUIRED | 공급자 계약·발신번호·Supabase phone provider 설정 |
| Expo Push | 푸시 발송·영수증 | Edge `push-dispatch` (`exp.host`), `frontend/src/lib/push.ts` | `expo-notifications` | `EXPO_PUBLIC_EAS_PROJECT_ID`, `EXPO_ACCESS_TOKEN`, `PUSH_WORKER_SECRET` | cron 1분 | REPLACE (D-12 APNs 직접, RM-16/RM-33) | CONFIG_REQUIRED | APNs 대체 후 실기기 검증 |
| Expo EAS | 네이티브 빌드 | `frontend/eas.json`, `frontend/app.config.ts` | 없음 (CLI) | `EXPO_PUBLIC_EAS_PROJECT_ID`, `GOOGLE_SERVICES_JSON` | 없음 | UNDECIDED (Swift 전환 후 필요성 재평가) | CONFIG_REQUIRED | EAS 프로젝트 조회 |
| FCM | Android 푸시 | **코드 없음.** 문서 지시와 `.gitignore` 항목만 | 없음 | `GOOGLE_SERVICES_JSON` | 없음 | UNDECIDED (Android 범위 결정 필요) | CONFIG_REQUIRED | 범위 결정 후 등록 검증 |
| AI (로컬 Gemma/llama.cpp) | 의도 해석·프로그램 초안 | `backend/` FastAPI 6개 엔드포인트, `backend/scripts/model.mjs` | fastapi/httpx/pydantic/uvicorn | `AI_ENABLED`, `AI_PROVIDER`, `LLM_BASE_URL`, `LLM_MODEL_PATH` 등 (§4) | 없음 | UNDECIDED (OD-11 구현 위치) | CONFIG_REQUIRED (프로덕션 미배포) | OD-11 결정 후 배포 검증 |
| AI (원격 게이트웨이) | staging 전용 원격 추론 | `backend/` (`AI_PROVIDER=remote`) | OpenAI 호환 HTTP | `LLM_REMOTE_ALLOWLIST`, `LLM_REMOTE_MODEL`, `LLM_API_KEY`, `AI_BUDGET_SECRET` | 없음 | UNDECIDED (OD-11) | CONFIG_REQUIRED | 공급자·비용·개인정보 정책 결정 |
| Sentry (웹) | 브라우저 오류 추적 | `frontend/src/lib/monitoring.web.ts` | `@sentry/browser` | `EXPO_PUBLIC_SENTRY_DSN`, `EXPO_PUBLIC_RELEASE_SHA`, `SENTRY_SOURCE_MAP_DIR` | 없음 | KEEP (웹 전환 시 이식) | CONFIG_REQUIRED | DSN·릴리스·소스맵 업로드 검증 |
| Sentry (Edge) | Edge 오류 보고 (envelope 직접 POST) | `infrastructure/supabase/functions/_shared/pilot-monitoring.ts` | 없음 (HTTP) | `SENTRY_EDGE_DSN`, `DONGNE_OBSERVABILITY_ENV`, `DONGNE_RELEASE_SHA` | 없음 | KEEP | CONFIG_REQUIRED | DSN 설정 후 이벤트 수신 검증 |
| Cloudflare Pages (추정) | 웹 호스팅 | `scripts/build-pilot-web.mjs` (`_headers` 생성), `docs/DEPLOYMENT_RUNBOOK.md` | 없음 | `EXPO_PUBLIC_PILOT_ORIGIN`, `EXPO_PUBLIC_PILOT_SUPPORT_URL` | SPA 폴백, association 파일 | UNDECIDED (OD-19 웹 기술과 함께) | UNKNOWN (프로젝트 존재 미확인) | Pages 프로젝트·도메인·`_headers` 적용 조회 |
| 레거시 relay | 본인인증·얼굴 외부 중계 | Edge `verification-webhook` | 없음 (HMAC) | `IDENTITY_RELAY_SECRET`, `FACE_RELAY_SECRET` | `/functions/v1/verification-webhook/{identity,face}` | REMOVE_CANDIDATE (RM-15, baseline EXCLUDE 확정) | UNKNOWN (외부 등록 여부) | 등록 조회 (1.5-1) |
| 콘텐츠 공급자 | 프로그램 콘텐츠 적재 | Edge `content-ingest` (mock 데이터만) | 없음 | `CONTENT_WORKER_SECRET` | 없음 | REMOVE_CANDIDATE (RM-15) | CONFIG_REQUIRED | 실공급자 없음 확인 |
| 지도 | 장소 표시·링크 | Swift MapKit, Google Maps 외부 링크 1건, `expo-location` | OS 프레임워크 | 없음 | 없음 | KEEP (OS 기본) | UNKNOWN (실기기 미검증) | 실기기 검증 |
| 이메일 발송 | Auth 메일 | Supabase Auth 내장 발송만. 커스텀 SMTP·발송 공급자 없음 | 없음 | 없음 | 없음 | UNDECIDED (웹 인증 수단 OD-19) | CONFIG_REQUIRED | SMTP 필요 여부 결정 |
| 분석(analytics) | 제품 분석 | **없음** (Mixpanel/Amplitude/PostHog/GA 흔적 없음) | 없음 | 없음 | 없음 | UNDECIDED | UNKNOWN | 필요 여부 결정 |
| GitHub Actions | CI 검증 전용 | `.github/workflows/` 3개 | actions/checkout 등 | secrets/vars 참조 0건 | schedule 주 1회 (checks) | KEEP | UNKNOWN (본 인벤토리에서 CI 실행 상태 미확인) | PR CI 결과 |

집계: 공급자 행 30개 — KEEP 17, REPLACE 1, REMOVE_CANDIDATE 4, UNDECIDED 8. `CONFIGURED_VERIFIED`는 0건이며, 이는 "설정되지 않았다"는 주장이 아니라 레포만으로 운영 설정을 검증할 수 없다는 뜻이다.

## 2. Edge Functions 전수 (9개, 전부 `verify_jwt=false` 자체 인증)

| 함수 | 역할 | 외부 호출 | Env 이름 | Target Status |
|---|---|---|---|---|
| `pilot-verification` | PASS 시작/검증/번호변경 + 얼굴 사진 status/upload/preview/cleanup | PortOne `api.portone.io/identity-verifications/*`, Storage `profile-photos` | `PORTONE_STORE_ID`, `PORTONE_API_SECRET`, `PORTONE_IDENTITY_CHANNEL_KEY`, `DONGNE_PILOT_WEB_ORIGIN`, `DONGNE_PHOTO_WORKER_SECRET` | KEEP |
| `pilot-payments` | 결제 available/start/verify/webhook/worker | PortOne `api.portone.io/payments/*` | `PORTONE_STORE_ID`, `PORTONE_API_SECRET`, `PORTONE_PAYMENT_CHANNEL_KEY`, `PORTONE_PAYMENT_CHANNEL_MODE`, `PORTONE_WEBHOOK_SECRET`, `DONGNE_PAYMENT_WORKER_SECRET`, `DONGNE_PILOT_WEB_ORIGIN` | REMOVE_CANDIDATE |
| `pilot-apple-events` | Apple 서버 알림 수신 | `appleid.apple.com` JWKS | `APPLE_NOTIFICATION_AUDIENCE` | KEEP |
| `push-dispatch` | 푸시 발송/영수증 | `exp.host/--/api/v2/push/*` | `PUSH_WORKER_SECRET`, `EXPO_ACCESS_TOKEN` | REPLACE (APNs 발송기로) |
| `transit-refresh` | Kakao 길찾기 캐시 갱신 | `dapi.kakao.com/v2/routing/publictraffic` | `KAKAO_MAP_REST_API_KEY`, `KAKAO_TRANSIT_ENABLED`, `TRANSIT_WORKER_SECRET` | UNDECIDED |
| `memory-photos` | 추억 사진 upload/list/read/delete/cleanup | Storage `group-memories` | `CONTENT_WORKER_SECRET` | KEEP |
| `group-moments` | Moment 사진 upload/delete/discard/cleanup | Storage `group-moments` | `CONTENT_WORKER_SECRET` | KEEP |
| `content-ingest` | mock 콘텐츠 적재 | 없음 | `CONTENT_WORKER_SECRET` | REMOVE_CANDIDATE |
| `verification-webhook` | 레거시 identity/face relay 수신 | 없음 (RPC 기록) | `IDENTITY_RELAY_SECRET`, `FACE_RELAY_SECRET` | REMOVE_CANDIDATE |

공통: `_shared/http.ts`(`SUPABASE_URL`, `SUPABASE_SECRET_KEYS`/`SUPABASE_SERVICE_ROLE_KEY`), `_shared/pilot-monitoring.ts`(Sentry), `_shared/worker-auth.ts`(32자 미만 worker secret 거부, fail-closed). CORS 허용 origin은 `DONGNE_PILOT_WEB_ORIGIN` 단일이다. `infrastructure/supabase/config.toml`은 로컬 전용 설정으로, 수동 연결·익명 로그인 비활성화, 이메일 가입 활성, localhost·앱 scheme Redirect만 기록돼 있다. Google/Apple/Kakao/SMS provider 블록은 레포에 없으며 호스팅 값은 UNKNOWN이라 대시보드 수동 설정 전제다.

## 3. Cron·Webhook·Callback 총괄

- pg_cron 18종 (마이그레이션 등록 기준): 1분 4종(maintenance, v15-commitments, pilot-payments, push-dispatch), 2분 1종(kakao-transit), 5분 6종, 10분 3종, 시간·일 4종. Edge 호출형은 Vault endpoint/secret 쌍 + pg_net 경유이며 미설정 시 no-op이다. 결제 cron `dongne-pilot-payments`만 REMOVE_CANDIDATE이고 나머지는 도메인 유지 여부에 연동된다.
- Webhook 수신 지점 3곳: PortOne 결제(`/functions/v1/pilot-payments/webhook`, 제거 후보), Apple 서버 알림(`/functions/v1/pilot-apple-events`, 유지), 레거시 relay(`/functions/v1/verification-webhook/*`, 제거 후보). **PASS Webhook은 없다** — 서버 조회가 유일한 확정 경로다.
- Callback/복귀: OAuth `<PILOT_ORIGIN>/auth-callback`·`dongnefriend://auth-callback`, PASS `/onboarding`·`/settings?section=phone`, 결제 `/payment-return`(제거 후보), Universal/App Links 9경로([web-dependencies.md](web-dependencies.md) §2).
- GitHub 워크플로 3개는 배포를 하지 않으며 secrets/vars 참조가 0건이다. 배포는 전부 수동 절차(런북) 전제다.

## 4. 환경 변수 이름 마스터 목록 (값 없음)

- **웹/Expo 공개** (`EXPO_PUBLIC_*`): `SUPABASE_URL`, `SUPABASE_PUBLISHABLE_KEY`, `DEPLOYMENT_ENV`, `PILOT_ORIGIN`, `PILOT_SUPPORT_URL`, `OAUTH_PROVIDERS`, `OAUTH_LINKING`(설정 시 빌드 실패 가드), `GOOGLE_WEB_CLIENT_ID`, `GOOGLE_IOS_CLIENT_ID`, `GOOGLE_IOS_URL_SCHEME`, `EAS_PROJECT_ID`, `EXPERIENCE_WEB_ORIGIN`, `SENTRY_DSN`, `RELEASE_SHA`, `AI_API_URL`(로컬), dev 전용 `DONGNE_DEV_SUPABASE_URL`, `DONGNE_DEV_SUPABASE_KEY`, `DONGNE_DEV_APP_MODE`, `DONGNE_DEV_AI_URL`, `APP_MODE`. 파일럿 웹 빌드는 이 중 8개만 통과시킨다.
- **빌드/링크 생성**: `APPLE_TEAM_ID`, `ANDROID_SHA256_FINGERPRINTS`, `IOS_BUNDLE_ID`, `ANDROID_PACKAGE`, `REEL_ENABLE_NATIVE_LINKS`, `GOOGLE_SERVICES_JSON`, `SENTRY_SOURCE_MAP_DIR`.
- **Edge Secrets**: `SUPABASE_URL`, `SUPABASE_SECRET_KEYS`, `SUPABASE_SERVICE_ROLE_KEY`, `PORTONE_STORE_ID`, `PORTONE_API_SECRET`, `PORTONE_IDENTITY_CHANNEL_KEY`, `PORTONE_PAYMENT_CHANNEL_KEY`, `PORTONE_PAYMENT_CHANNEL_MODE`, `PORTONE_WEBHOOK_SECRET`, `DONGNE_PILOT_WEB_ORIGIN`, `DONGNE_PAYMENT_WORKER_SECRET`, `DONGNE_PHOTO_WORKER_SECRET`, `CONTENT_WORKER_SECRET`, `PUSH_WORKER_SECRET`, `EXPO_ACCESS_TOKEN`, `TRANSIT_WORKER_SECRET`, `KAKAO_MAP_REST_API_KEY`, `KAKAO_TRANSIT_ENABLED`, `APPLE_NOTIFICATION_AUDIENCE`, `IDENTITY_RELAY_SECRET`, `FACE_RELAY_SECRET`, `SENTRY_EDGE_DSN`, `DONGNE_OBSERVABILITY_ENV`, `DONGNE_RELEASE_SHA`.
- **Vault 이름 10종**: `dongne_transit_endpoint`, `dongne_transit_worker`, `dongne_transit_gateway_key`, `dongne_payment_worker_endpoint`, `dongne_payment_worker_secret`, `dongne_photo_worker_endpoint`, `dongne_photo_worker_secret`, `dongne_push_worker_endpoint`, `dongne_push_worker_secret`, `dongne_ai_budget_secret`.
- **FastAPI 백엔드**: `AI_ENABLED`, `AI_PROVIDER`, `APP_ENV`, `AI_ALLOWED_ORIGINS`, `AI_MAX_CONCURRENT_REQUESTS`, `AI_REQUEST_TIMEOUT_SECONDS`, `AI_BUDGET_SECRET`, `AI_REQUESTS_PER_USER_MINUTE`, `AI_REQUESTS_PER_MINUTE`, `AI_REMOTE_REQUESTS_PER_DAY`, `AI_REMOTE_USER_REQUESTS_PER_DAY`, `SUPABASE_URL`, `SUPABASE_PUBLISHABLE_KEY`, `LLM_BASE_URL`, `LLM_API_KEY`, `LLM_REMOTE_ALLOWLIST`, `LLM_REMOTE_MODEL`, `LLM_CONTEXT_SIZE`, `LLM_MAX_OUTPUT_TOKENS`, `LLM_TEMPERATURE`, `LLM_MODEL_PATH`, `LLM_GPU_LAYERS`, `LLM_PARALLEL`, `LLM_STARTUP_TIMEOUT_SECONDS`, `LLAMA_SERVER_BIN`, `BACKEND_HOST`, `BACKEND_PORT`, `DONGNE_WEB_PORT`.
- **CI/테스트/로컬 도구**: `CI_BASE_SHA`, `CI_HEAD_SHA`, `CI_BASE_REF`, `FAST_CHECK_*`, `SUPABASE_STACK`, `DONGNE_E2E_*`, `DONGNE_TEST_*`, `PLAYWRIGHT_BIN` 등. `.env.example` 3종(루트/frontend/backend)이 위 이름들의 부분집합을 문서화한다.

## 5. UNKNOWN / Owner 확인 필요

1. 모든 공급자의 실제 계정·프로젝트·채널 존재 여부 (Supabase 호스팅, Cloudflare Pages, EAS, Apple Developer, PortOne 계약 포함) — 1.5-1 운영 상태 축소 확인의 입력이다.
2. Supabase Auth 대시보드 설정(OAuth provider secret, SMS, SMTP, Site URL/Redirect allowlist) — 신규 환경에서는 전량 재구성 대상이다.
3. pg_net/Vault 활성화 여부와 Vault 10종 입력 여부.
4. 진행 중 결제/환불, 외부 Webhook·스케줄러 등록(특히 `verification-webhook`, `content-ingest`) 여부.
5. Expo bundle ID(`app.dongnefriend.mobile`)와 Swift bundle ID(`app.reel.onboarding`), scheme(`dongnefriend://` vs `reel://`) 불일치 — APNs/association/OAuth audience 결정 전 단일화 필요.
6. Swift 전화 OTP UI가 4자리로 확정 요구사항(6자리 Supabase SMS OTP)과 불일치 — 전환 작업 항목.
