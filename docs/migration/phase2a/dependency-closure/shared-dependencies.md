# 공유 의존성 및 보호 근거 (P 집합)

P는 EXCLUDE 판정에서 보호되는 공유 보안·인프라·공급자 의존성과 그 폐쇄,
그리고 신규 Supabase 환경이 플랫폼으로 제공하는 객체다. P 크기는 2,156개이며
구성은 `closure-evidence.json`의 `P_roots`와 `platform_objects`에 기록돼 있다.
PASS 공유 보호 대상의 EXCLUDE는 기계 검증으로 0건임을 확인했다(`tools/verify.py`).

## PortOne PASS 공유 보호 (결제 제거 시 삭제 금지)

결제(F-41 RETIRED, D-08, RM-29~32) 제거와 PASS(F-08 REQUIRED, D-04) 유지는 같은 공급자를 공유한다.
다음은 결제 전용이 아니므로 Baseline과 운영 설정에서 보호한다.

1. `frontend/src/lib/portone.ts`의 `loadPortOne` + CDN(`https://cdn.portone.io/v2/browser-sdk.js`) +
   identity 타입/메서드. 공유 타입 `PortOneResult`/`PortOneBrowser`/`PortOneWindow` 보호,
   결제 타입만 제거(RM-32). `@portone/browser-sdk`는 import 0이라 삭제해도 PASS 무해하나,
   `@portone/react-native-sdk`는 PASS 전용이라 유지한다.
2. CSP `script-src https://cdn.portone.io`와 그 테스트. iamport 3호스트
   (checkout-service/payment-bridge/tx-gateway-service)는 PASS 필요 여부가 UNKNOWN이라
   PASS 실여정 검증 전까지 보호한다.
3. Edge Secret `PORTONE_STORE_ID`, `PORTONE_API_SECRET`, `PORTONE_IDENTITY_CHANNEL_KEY`,
   `DONGNE_PILOT_WEB_ORIGIN`. 앞의 둘과 origin은 결제 Edge와 공유라 지우면 PASS가 503/403이 된다.
   결제 전용 secret(`PORTONE_PAYMENT_CHANNEL_KEY/MODE`, `PORTONE_WEBHOOK_SECRET`,
   `DONGNE_PAYMENT_WORKER_SECRET`, Vault `dongne_payment_worker_*`)만 제거 대상이다.
4. Edge `pilot-verification` 전체 — identity 경로뿐 아니라 photo-upload/photo-status/
   photo-cleanup/face-preview/identity-change 액션 전체(C-37/C-64/C-70 의존).
   `_shared/pilot-monitoring.ts`는 삭제가 아니라 결제분 수술만, `_shared/http.ts` 유지.
5. DB 객체: `rpc:public.pilot_identity(...)`, `table:app_private.v12_identity_attempts`,
   `table:public.identity_verifications`, `table:app_private.verified_contact_phones`,
   `v12_settings.identity_verification` 플래그. 이 중 그래프 객체는 전부 K 또는 P 안에 있고
   EXCLUDE가 아니다.
6. 복귀 경로 `/onboarding`, `/settings?section=phone`, `app-links.json` 해당 항목,
   PassNative, pass-attempt, PilotSignup.
7. PortOne 콘솔의 PASS 채널·스토어 계약. 결제 채널 해지와 분리 확인이 필요하고 운영 상태는 UNKNOWN이다.

PASS Webhook은 없다. 서버 룩업이 유일한 확정 경로이며 `verification-webhook`은
레거시 relay로 PASS와 무관해 RM-15로 EXCLUDE했다.

## Auth·세션 경계

- `external:supabase-auth`: Google/Apple/전화 OTP(D-05) 경계. Kakao(F-02, RM-34)와
  이메일 OTP(F-03, RM-35) 제거가 이 경계를 끊으면 안 된다. 단 웹 이메일 OTP는 OD-19 미결정이라
  이메일 관련 객체를 일괄 EXCLUDE하지 않았다. 운영자 MFA TOTP도 유지 대상이다.
- `external:apple-jwks`, `external:apple-notifications`, Edge `pilot-apple-events`:
  Apple 로그인·계정 삭제(F-01/F-07) 경로. refresh token revoke는 미구현(NEW_REQUIRED, AUTH-032)이고
  웹훅 등록 상태는 UNKNOWN이다.
- `function:app_private.active(uuid)`: 9조건 합성 게이트로 직접 호출자 157개 객체와 결합돼 있다.
  목표 등급 모델(C-50 capability)로 분해해야 하며 EXCLUDE 불가다.
- `function:app_private.mock()`: 유지 도메인 전반에서 읽히는 mock 모드 게이트. 운영값 UNKNOWN.

## Storage·RLS·Realtime

- 버킷 3종(`profile-photos`, `group-moments`, `group-memories`)은 전부 private이며
  Edge 프록시 재검사와 storage_policy가 공유된다. 삭제·보존 정책은 OD-13/OD-14 미결정이라
  관련 객체는 보호한다.
- `rls_policy` 6종, `storage_policy` 3종, `publication:supabase_realtime`과 그 멤버는
  채팅·Moment·정책 리비전(F-35/F-36)의 공유 표면이다.
- `can_read_*` RPC 7종은 RLS 정책 헬퍼로 추정되며 api-contracts에서 UNMAPPED이지만
  삭제 확정이 아니다. 정책 사용처가 UNKNOWN이라 보호했다.

## 도메인 간 공유 객체

Wave 2 다섯 도메인의 규칙 root에 2개 이상 도메인에서 등장하는 객체가 23개 있다.
대표적으로 `active()`, `edge:pilot-verification`, `rpc:public.app_command/app_query`,
`edge:push-dispatch`, `function:app_private.v15_credit_record(...)`,
`rpc:public.v15_team_onboarding(...)`, `table:public.profiles`, `table:public.group_members`다.
이들은 한 도메인의 RETIRE 규칙에 등장해도 다른 도메인의 KEEP/MODIFY 규칙이 보호하므로
객체 단위 EXCLUDE가 불가능하고, 구성요소 단위 분해가 2B 과제다.
유일하게 양쪽 도메인 모두 RETIRE인 공유 객체는 `edge:pilot-payments`이며 EXCLUDE로 확정했다.

## 플랫폼 제공 객체

scope=platform 객체(auth/storage/realtime 스키마 등)와 cron/extensions 스키마 구성요소는
신규 Supabase 환경이 제공하므로 Baseline DDL 작성 대상이 아니다.
K/U 밖에 있는 2,156개를 P로 보호하고 KEEP(플랫폼 제공)으로 분류했다.
이는 "그 객체를 그대로 복사한다"는 뜻이 아니라, Baseline 제외 판정의 대상이 아니라는 뜻이다.

## 웹·빌드 공유 의존성

- `app-links.json`은 웹 association 생성과 네이티브 intentFilters가 공유해 한쪽만 지우면 깨진다.
- 웹 빌드 fail-closed 가드(RM-08)는 변수·가드 자체를 유지하고 웹 전환 시 이식한다.
- Kakao 인앱브라우저 UA 검출은 Kakao 로그인 제거(RM-34)와 무관하게 유지한다.
- Push의 claim/fence/retry/무효 토큰 규칙은 삭제가 아니라 APNs로 이식한다(RM-16/RM-33).
