# 웹 빌드·배포 및 모바일 공유 의존성 (Phase 2A-07)

> 기준선: main `96614cc582c23dd8819d11a98f8444959a682ba3` (PR #50 병합 확인).
> 핵심 사실: 현행 웹은 독립 웹앱이 아니라 Expo 모바일과 같은 코드베이스를 Metro로 웹 export한 SPA다. Expo 모바일 제거와 웹 전환은 독립 트랙이지만(D-07/D-09), 현재 빌드 파이프라인은 하나로 묶여 있다.

## 1. 빌드·배포 의존성

| 항목 | 현행 상태 | 근거 |
|---|---|---|
| 워크스페이스/lockfile | npm workspace 단일(`frontend`), 루트 `package-lock.json` 1개 | `package.json` |
| 웹 개발 스크립트 | 루트 `web: node scripts/dev.mjs web`, frontend `expo start --web` | `package.json`, `frontend/package.json` |
| 웹 빌드 스크립트 | 루트 `build:pilot:web: node scripts/build-pilot-web.mjs` (frontend에는 export 스크립트 없음) | `package.json` |
| Expo 웹 출력 | `web.output: "single"` (SPA), favicon은 `assets/reel/reel.png` | `frontend/app.json` |
| Metro/Babel 설정 | `metro.config.js`/`babel.config.js` 없음 — Metro 기본값 + `app.json` 플러그인 11개 | `frontend/app.json` |
| 배포 워크플로 | **없음.** `.github/workflows/` 3개(checks/fast-checks/ios-app)는 전부 검증용이며 웹 산출물을 어디에도 올리지 않는다. `export_web`은 CI 검증 플래그일 뿐 배포가 아니다 | `.github/workflows/checks.yml` |
| 호스팅 | 문서상 Cloudflare Pages 전제(출력 경로 `frontend/dist`, `_headers` 적용, SPA 진입점 복귀). 레포에 `wrangler.*`/`vercel.json`/`netlify.toml`/`_redirects` 없음. 실제 Pages 프로젝트·도메인 연결 상태는 UNKNOWN | `docs/DEPLOYMENT_RUNBOOK.md` |
| EAS | build 프로필 3종(development/preview/production)만, submit 빈 객체, 웹 배포 설정 없음 | `frontend/eas.json` |

### `scripts/build-pilot-web.mjs`가 강제하는 것 (fail-closed)

- 배포 환경 검증: `EXPO_PUBLIC_DEPLOYMENT_ENV`는 staging/production만, Supabase 키는 publishable(anon) 키만, origin은 경로·포트 없는 HTTPS만, OAuth provider allowlist(kakao/google/apple — Kakao는 RM-34 제거 후보), `EXPO_PUBLIC_OAUTH_LINKING`이 설정돼 있으면 빌드 실패(수동 OAuth 연결 금지 강제, RM-08).
- Metro에는 공개 변수 **allowlist 8개만** 전달한다: `EXPO_PUBLIC_DEPLOYMENT_ENV`, `EXPO_PUBLIC_PILOT_ORIGIN`, `EXPO_PUBLIC_SUPABASE_URL`, `EXPO_PUBLIC_SUPABASE_PUBLISHABLE_KEY`, `EXPO_PUBLIC_OAUTH_PROVIDERS`, `EXPO_PUBLIC_PILOT_SUPPORT_URL`, `EXPO_PUBLIC_SENTRY_DSN`, `EXPO_PUBLIC_RELEASE_SHA` (+ `EXPO_NO_DOTENV=1`, `NODE_ENV=production`). 나머지 `EXPO_PUBLIC_*`는 전부 스트립되므로 Google 클라이언트 ID 등 네이티브용 공개 변수는 파일럿 웹 번들에 없다.
- `expo export --platform web` → `frontend/dist`. `index.html` 존재와 최상위 `404.html` 부재를 강제한다(SPA 폴백은 호스팅 몫). 소스맵은 배포 폴더 밖(`SENTRY_SOURCE_MAP_DIR`)으로 분리하고 배포 결과에 `.map`이 남으면 실패한다.
- `_headers` 생성: HSTS, nosniff, 프레임 거부, Referrer-Policy, Permissions-Policy(geolocation·camera는 self), CSP(§5), AASA Content-Type.
- association 파일은 `APPLE_TEAM_ID`와 `ANDROID_SHA256_FINGERPRINTS`가 둘 다 있을 때만 생성하고, 한쪽만 있으면 빌드가 실패한다(`scripts/app-links.mjs`).
- 빌드 스크립트가 앱 소스 `frontend/src/lib/monitoring-event.ts`를 import한다 — 빌드 도구와 앱 코드가 결합돼 있다.

## 2. 도메인·Redirect·Deep Link·association

| 항목 | 현행 상태 | 비고 |
|---|---|---|
| 웹 origin | `EXPO_PUBLIC_PILOT_ORIGIN`으로 주입. 레포에 실제 도메인 값 없음 | 운영 상태 UNKNOWN |
| 지원 URL | `EXPO_PUBLIC_PILOT_SUPPORT_URL`(선택). 전용 지원 페이지 라우트는 없음 | LEGAL_SUPPORT 간극 |
| 앱 scheme | Expo `dongnefriend://`, Swift `reel://` — 불일치 | D-10: 승계 의무 없음, 프로비저닝 시 확정 |
| Bundle ID / package | Expo `app.dongnefriend.mobile`, Swift `app.reel.onboarding` — 불일치 | APNs·association·OAuth audience 결정 전 단일화 필요 |
| Universal/App Links | 기본 꺼짐. `REEL_ENABLE_NATIVE_LINKS=1` + HTTPS origin일 때만 `associatedDomains: applinks:<host>`와 Android intentFilters(autoVerify) 주입 | `frontend/app.config.ts` |
| association 경로 9개 | `/friend-team-invite/*`, `/auth-callback`, `/payment-return`, `/onboarding`, `/notifications`, `/group/*`, `/group-activity/*`, `/activity-conversation/*`, `/my-group` | `frontend/app-links.json`. `/payment-return`은 D-08로 소멸 후보 |
| association 파일 | `/.well-known/apple-app-site-association`, `/.well-known/assetlinks.json`을 빌드 시 조건부 생성. 게시 여부 UNKNOWN | `scripts/app-links.mjs` |
| OAuth 복귀 | 웹 `<PILOT_ORIGIN>/auth-callback`, 네이티브 `dongnefriend://auth-callback` | 로컬 `config.toml`에는 localhost·앱 scheme Redirect만 있고 호스팅 allowlist는 UNKNOWN |
| PASS 복귀 | `/onboarding`, 전화번호 변경 시 `/settings?section=phone` | 전용 콜백 라우트 없음 |
| 결제 복귀 | `/payment-return?checkout=<id>` | D-08 폐기 후보 |

`frontend/app-links.json`은 웹 association 파일 생성(`scripts/app-links.mjs`)과 네이티브 intentFilters(`frontend/app.config.ts`)가 공유한다. 한쪽만 지우면 다른 쪽이 깨진다.

## 3. 브라우저 전용 API vs Expo/RN 전용 API

`frontend/src` 기준 사용량 (파일 수):

| API | 파일 수 | 비고 |
|---|---:|---|
| `window.` | 10 | oauth, api, monitoring.web, pilot-payment, portone 등 |
| `document.` | 1 | `lib/portone.ts` CDN 스크립트 주입뿐 |
| `localStorage` | 1 | `friend-invite-storage.ts` (네이티브는 AsyncStorage 분기) |
| `sessionStorage` | 5 | oauth 플로우 상태, auth-intent, pending invite 등 |
| `navigator.` | 5 | 인앱브라우저 UA 차단, 공유, 클립보드 |
| `Platform.OS` | 29 (65건) | 플랫폼 분기의 중심 |
| `react-native` import | 71 | UI 프리미티브 전반 (웹은 react-native-web 렌더링) |
| `expo-router` import | 84건 | 라우팅 전체가 Expo Router |
| AsyncStorage | 11 | 웹에서는 localStorage로 폴백 |
| SecureStore | 2 | Supabase client, push |
| expo-notifications | 1 | 동적 import, 웹은 로드 자체를 건너뜀 |
| WebView 직접 사용 | 0 | PASS 네이티브 시트 내부에서만 (SDK 경유) |
| apple-authentication / google-signin / web-browser | 각 1 | 전부 `oauth-native.ts`에 격리 |

플랫폼 전용 파일은 단 3개다: `PassNative.web.tsx`, `lib/moment-storage.web.ts`, `lib/monitoring.web.ts`. 나머지 코드는 단일 코드베이스로 웹·모바일을 동시 서빙한다.

핵심 절단점:

- **세션 스토리지**: 네이티브만 SecureStore(청크 저장 + AsyncStorage 마이그레이션), 웹은 Supabase 기본 브라우저 스토리지. PKCE 고정, `detectSessionInUrl: false` (`frontend/src/infrastructure/supabase/client.ts`).
- **푸시**: `lib/push.ts`가 SecureStore·expo-crypto·Constants를 직접 import하지만 웹에서는 비활성이다. 모듈 자체는 웹 번들에 포함된다. APNs 전환(D-12) 시 `push.ts`/`push-native.ts`/`push-contract.ts`가 교체 지점이다.
- **OAuth**: 웹 PKCE(`oauth.ts`)와 네이티브 ID 토큰(`oauth-native.ts`)이 Platform 분기로 갈라진다. 네이티브 SDK import가 한 파일에 격리돼 절단점은 깨끗하지만, `oauth.ts`가 `oauth-native.ts`를 정적 import하므로 현재 웹 번들에도 네이티브 모듈이 포함된다(실행만 안 됨).

## 4. 웹·모바일 공유 모듈 분류

`frontend/src` 총 313파일: `app/` 69, `features/` 202(27개 도메인), `lib/` 26, `components/` 7, `infrastructure/supabase/` 5, `design/` 4.

| 분류 | 공유 모듈 | 비고 |
|---|---|---|
| 인증 | `lib/config.ts`, `lib/auth-config.ts`, `lib/env-validation.ts`, `infrastructure/supabase/client.ts`, `features/social-profile/oauth*.ts`, `auth-intent.ts` | fail-closed 게이트 포함. 웹 가입 범위(OD-19)와 무관하게 계약 공유가 전제 |
| API | `lib/api.ts`, `infrastructure/supabase/{rpc,contracts,database.types}.ts`, `lib/app-contract.ts` | `@/lib/` import 파일 152개 |
| UI | `components/ui*`, `components/glass.tsx`, `components/photos.tsx`, `design/{theme.tsx,tokens.ts,global.css}` | 전부 react-native 프리미티브 + react-native-web 전제. `@/components` import 149파일 |
| 에셋 | `frontend/assets/` 29파일 | 아이콘/favicon/splash와 화면이 공유 |
| 설정 | `frontend/app.json`, `frontend/app.config.ts`, `frontend/app-links.json`, `frontend/eas.json` | 웹·네이티브 설정이 한 파일에 공존 |
| 비즈니스 로직 | `features/` 202파일 전체 + `lib/` 도메인 모듈(portone, pilot-payment, push, location, pending-friend-invite 등) | 웹 목표 표면이 쓰는 부분집합이 선언돼 있지 않음 |

의존성도 단일 `frontend/package.json`이다. 웹 전용(`react-dom`, `react-native-web`, `@sentry/browser`)과 네이티브 전용(google-signin, apple-authentication, notifications 등)이 한 목록에 있어, 모바일 제거 시 웹이 실제로 쓰는 부분집합을 분리해야 한다. 현재 그 경계는 선언돼 있지 않다.

## 5. CSP와 외부 origin (웹 빌드 산출물)

`scripts/build-pilot-web.mjs`가 생성하는 CSP의 외부 origin:

| 지시어 | origin | 용도 |
|---|---|---|
| `script-src` | `https://cdn.portone.io` | PortOne browser SDK (PASS·결제 공유, 필수) |
| `connect-src` | Supabase origin + `wss://` Realtime, iamport 3호스트, Sentry origin(설정 시) | API·실시간·결제 브리지·오류 보고 |
| `frame-src`, `form-action` | `checkout-service.prod.iamport.co`, `payment-bridge.prod.iamport.co` | PortOne 결제 창 |
| `img-src` | Supabase origin | signed URL 사진 |

iamport 호스트(`checkout-service`/`payment-bridge`/`tx-gateway-service.prod.iamport.co`)가 PASS 브라우저 흐름에도 필요한지는 레포에서 확인 불가 — UNKNOWN. 이름상 결제용으로 보이나 PASS도 같은 browser-sdk.js가 여는 창이라, 제거 전 PASS 실여정 검증이 필수다. 상세는 [portone-dependencies.md](portone-dependencies.md).

## 6. Expo 모바일 제거 시 웹이 함께 깨지는 의존성 (별도 목록)

1. **단일 Metro 번들**: 웹 빌드는 모바일과 같은 `frontend/index.ts` 진입점(`configure-validation` → `monitoring` → `expo-router/entry`)에서 출발한다. Expo 제거는 웹 빌드 파이프라인 자체의 소멸이다. 독립 웹앱으로 가려면 진입점·라우터(expo-router import 84건)·UI 프리미티브(react-native import 71파일)를 전부 교체해야 한다.
2. **`lib/configure-validation.ts`**: 웹 CSP 하 zod JIT 비활성화. 진입점 첫 import라 순서 의존성이 있으며 새 웹 빌드로 이식이 필수다.
3. **`lib/monitoring.ts`/`monitoring.web.ts` 쌍**: Metro의 `.web.ts` 치환에 파일럿 웹 실패 보고가 의존한다. 호출처 다수(`pilot-api.ts`, `pilot-payment.ts` 등).
4. **`lib/config.ts`의 `app.json` import**: 런타임 코드가 Expo 설정을 직접 읽는다.
5. **플랫폼 치환 파일 3개와 `Platform.OS` 분기 65건**: Metro의 `.web.ts` 해석이 없으면 네이티브 모듈(SecureStore, notifications, PassNative)이 웹 번들에 그대로 들어간다.
6. **빌드 스크립트-앱 소스 결합**: `scripts/build-pilot-web.mjs`가 `frontend/src/lib/monitoring-event.ts`를 import한다.
7. **단일 `frontend/package.json`**: 웹 부분집합 경계가 선언돼 있지 않다 (§4).
8. **`app-links.json` 이중 사용**: 웹 association과 네이티브 intentFilters가 같은 파일을 공유한다 (§2).
9. **`app.json` 플러그인 11개**: 웹 빌드가 네이티브 플러그인 선언(location, notifications, contacts, image-picker, secure-store, apple-authentication, 로컬 communication-notifications 등)을 그대로 끌고 간다.

결론: 웹 유지·전환(RM-27)과 Expo 모바일 제거(RM-28)는 게이트가 독립이지만, 현재 코드에서는 웹이 Expo 빌드 체계 위에 얹혀 있어 **웹 전환 방식 결정(2B-07, OD-19)이 모바일 제거보다 먼저** 필요하다. Expo Web 재사용을 택하면 위 결합을 유지한 채 모바일 전용 라우트·모듈만 걷어내는 작업이 되고, 독립 웹앱을 택하면 인증·API 계약 공유 방식과 PASS 웹 흐름 재사용이 핵심 비교 기준이다.
