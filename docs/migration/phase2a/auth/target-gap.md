# 현행·목표 차이 및 폐기 후보 (2A-02)

> 기준선 `77a5fef`. 실제 삭제는 수행하지 않는다. 분류만 기록한다.
> OD-23(Clean Baseline 채택)은 미결정이며, 아래 처분은 채택(baseline-EXCLUDE)과
> 기각(Strategy A 전진 마이그레이션) 양쪽에서 유효하게 기술했다.

## 1. D-04/D-05/D-11 현행·목표 차이

### D-04 — 전화 가입 허용, 매칭 참여 전 PASS 서버 강제

| 지점 | AS-IS | TO-BE | 규칙 |
|---|---|---|---|
| PASS 위치 | 가입 온보딩 내부 단계. 자격이 PENDING+identity_at null+현 정책 버전 동의로 제한 | 가입 확정 후 매칭 진입 전 완료. 라운드 진입 시 팀 양쪽 PASS 검사 | AUTH-038/061 |
| 가입 확정 | ACTIVE 전이가 PASS+얼굴+프로필 뒤. save_profile이 identity+face 요구 | 가입 확정(C-12)은 PASS와 분리, 확정 후 user 등급 | AUTH-025/059 |
| 등급 | authenticated vs active() 이진. user 등급 없음 | anon→authenticated→user→user+PASS, 게이트 단일 출처 C-50 | AUTH-019/057 |
| Formation | active() false면 초대/수락/팀 생성 차단 | PASS 전 허용 범위는 OD-03 미결정. 팀 조건 draft·승인은 user로 확정 | AUTH-061 |
| 매칭 게이트 | active+v12_member(파일럿 승인+실 provider)+스위치+동의 합성 | 양쪽 PASS가 핵심 조건. 승인·얼굴 포함 여부는 OD-03 | AUTH-058 |
| 연령 | PASS 생일 서버 판정. 미성년 기록·상태 전이 없음 | 미성년 서버 기록(C-04), 상태는 OD-03 | AUTH-044 |
| 번호 불일치 | PASS 번호와 계정 번호 무검사, 조용히 바인딩 | 결정 전 조용한 바인딩 금지, 불일치 상태 반환(C-04). OD-03/05 | AUTH-048 |
| 중복 신원 | 전화 다이제스트 unique (CI/DI 미사용) | 기준 유지/변경은 OD-03 | AUTH-045 |
| PASS 상태 조회 | 불리언만 노출, 시도 상태·부족 항목 계약 없음 | C-50 capability + C-70 시도 상태 신설 | AUTH-060 |
| PASS 폐기·만료 | 없음. 한 번 완료하면 무기한 유효 | C-64 만료·재검증·강등 신설 (정책 결정 후) | AUTH-062 |

### D-05 — Supabase Auth 6자리 SMS OTP

- AS-IS: 전화 OTP 구현 전면 부재. Expo/Edge/FastAPI/config 어디에도 phone OTP 발송·검증,
  SMS 공급자 설정이 없고 Swift는 4자리 코드 UI+Demo 서비스뿐이며 Release는 차단된다(AUTH-013).
- TO-BE: C-02/C-03 계약으로 anon→authenticated 등급 상승. 확인 성공은 가입 확정도 PASS도 아님을
  타입으로 구분하고 C-50 capability를 반환한다. Swift UI 4→6자리, SMS 공급자 계약·rate-limit·
  재전송 간격·E.164 정규화, 전화↔OAuth 계정 연결(C-63)이 전부 신규다.
- 재사용 가능 현행 로직: 가입 의도 기록 구조(AUTH-002), 로그인 경로 계정 자동 생성 방지 원칙
  `shouldCreateUserForMode`(AUTH-012), 전화번호 정규화 이중 구현(AUTH-046, 단일화 권장).
- SMS 공급자 계약·비용·남용 제한, 전화번호 변경/계정 복구는 OD-05 미결정이다.

### D-11 — Supabase JWT Bearer + 서버 권한 검증, App Attest 제외

- AS-IS와 정합하는 부분: RPC는 authenticated grant+`auth.uid()` 기반이라 사용자 식별을 클라이언트
  입력에 의존하지 않고(AUTH-019), RLS는 직접 테이블 접근을 사실상 차단한다(AUTH-022).
  Edge는 Bearer 토큰을 `getUser`로 검증한다. 단 익명 명시 거부(`is_anonymous`)는
  pilot-verification/pilot-payments에만 있고 그 외 Edge는 getUser 확인만 한다(AUTH-020/034).
- 차이 지점:
  - pilot-verification Edge는 웹 origin env 미설정 시 네이티브·워커 포함 전 액션 403이다.
    Origin 게이트를 웹 표면 전용으로 축소하고 env 결합을 해소해야 한다(AUTH-051, C-32).
  - Edge 전 함수가 `verify_jwt=false`이고 service_role RPC에 actor 인자를 넘기는 구조라
    RPC 내부 actor 검증 누락이 곧 인가 우회다(AUTH-020).
  - FastAPI는 Origin 정확 일치를 요구해 네이티브 무Origin 호출이 403이다. 존폐 자체가
    OD-11 조건부다(AUTH-021).
  - 익명 인증 진입점은 없으나 RPC 디스패처는 `auth.uid()` 존재만 보므로, 대시보드에서 익명
    로그인이 켜져 있으면 익명 사용자가 authenticated 등급으로 온보딩 액션을 호출할 수 있는
    구조다. 대시보드 설정은 UNKNOWN(AUTH-034).
  - Swift에는 세션 저장·복원 자체가 없다(AUTH-033). Keychain 복원은 C-24 신설이다.

## 2. RM-34 Kakao 로그인 잔재 분류

분류 기준: ① 폐기 인증 방식 전용 ② 전화 인증 재사용 가능 공통 로직 ③ PASS 공유 의존성
④ 외부 공급자 설정 확인 필요 ⑤ 미확인 소비자 존재.

| 객체 | 분류 | 근거 |
|---|---|---|
| provider 집합의 'kakao' (`frontend/src/lib/auth-config.ts:12,15`, `env-validation.ts:27,88`, `auth-intent.ts:8-12`) | ① 전용 (집합 구조 자체는 ② 공통이라 항목만 제거) | Google/Apple과 같은 집합에 섞여 있어 제거 시 타입·검증 동시 수정 (AUTH-011) |
| oauth 분기·라벨 (`oauth.ts:28-31,39,99-104`, `SocialingInvite.tsx:10` 버튼) | ① 전용 + ② 공통: 브라우저 OAuth 경로는 Android Apple도 사용하므로 경로 자체는 유지 | AUTH-010 |
| 버튼 variant kakao (`components/ui/controls.tsx:6,11`) | ① 전용 | OD-17상 Expo 디자인은 정본 아님, Phase 8 삭제와 동행 가능 |
| 인앱브라우저 UA 검출 KAKAOTALK (`oauth.ts:65`, `pilot-payment.ts:56`) | 유지 | 로그인 방식과 무관한 웹 표면 방어 (RM-34 명시) |
| Kakao Map/교통 (`functions/_shared/kakao-transit.ts`, transit-refresh, `kakao_transit_consent` 등) | 별도 처분 (C-69, OD-06/OD-12). 로그인 폐기와 함께 지우면 안 됨 | RM-34 비고 |
| Supabase Auth Kakao provider 설정, Kakao 개발자 앱 | ④ 공급자 설정 확인 필요 (hosted 대시보드 상태 UNKNOWN) | config.toml에 provider 섹션 없음 |
| auth.identities의 kakao 행 (기존 계정) | ⑤ 미확인 소비자: D-06으로 이관 의무 없으나 Strategy A에서는 기존 kakao 계정 로그인 경로 상실 영향 확인 필요 | OD-23 양쪽 영향 |

Swift에는 Kakao가 이미 없다(`ios/Reel/Onboarding/OnboardingModel.swift:8`).
빌드 게이트 `scripts/build-pilot-web.mjs:49-50`의 공급자 allowlist(kakao 포함)도 제거 시 함께 수정해야 한다.

## 3. RM-35 이메일 OTP 잔재 분류

| 객체 | 분류 | 근거 |
|---|---|---|
| `signInWithOtp`/`verifyOtp`(email) (`useOnboardingAuth.ts:59-72`), 이메일 입력 UI (`onboarding-auth-sections.tsx:107-112`) | ① 전용 | 전화 OTP는 같은 API 계열이라 호출 형태는 ② 재사용 가능하나 현 코드는 email 고정 (AUTH-012) |
| auth-intent의 'email' provider 기록 (`auth-intent.ts:62,75`, `oauth-flow.ts:79`) | ② 공통 로직에 섞임: 의도 기록 구조는 전화 가입에도 필요, 'email' 값만 제거 | AUTH-002 |
| `shouldCreateUserForMode` (`auth-intent.ts:25-28`) | ② 재사용 가능: 로그인 경로 자동 계정 생성 방지 원칙은 전화 OTP에도 동일 적용 | D-05 신설 시 이전 대상 |
| config.toml `[auth.email] enable_signup=true` (`config.toml:36-38`) | ④ 공급자 설정: baseline에서 이메일 가입 비활성화 필요. 단 다른 이메일 기능 사용 여부 확인 후 끌 것 | hosted 설정 UNKNOWN |
| 운영자 MFA TOTP (`PilotOperations.tsx:38-83`, aal2 게이트) | 유지 — 이메일 OTP와 무관 | RM-35 명시 |
| 이메일 수신 동의 `v12_email_preferences` | 유지/변경 (AUTH-069) — 알림 동의이지 로그인 방식이 아님. 단 켜기 조건이 확인된 이메일 존재라 전화 가입자는 조건 재설계 필요 | `202612130125:141-145` |

이메일 OTP는 이미 로컬 비외부 환경에서만 노출된다. 웹 이메일 OTP 채택 여부는 F-03이 아니라
OD-19 하위 미결정이다.

## 4. Apple (유지, 별도 조사)

- 유지 근거: F-01 REQUIRED. Swift AuthProvider는 apple/google만 존재하고, Expo는 네이티브
  시트+nonce 쌍 검증으로 `signInWithIdToken`을 수행한다(AUTH-009). 폐기 근거 없음.
- 연결 해제 처리: `pilot-apple-events` Edge가 Apple 서버 알림(email-enabled/disabled,
  consent-revoked, account-deleted)을 JWKS 검증 후 반영한다 — 세션 삭제, 타 identity 있으면
  apple identity만 삭제, 없으면 RESTRICTED, relay 이메일 수신 동의 정리(AUTH-031).
  env `APPLE_NOTIFICATION_AUDIENCE`는 ④ 설정 확인 필요.
- 토큰 폐기 의무 공백: 계정 삭제 시 Apple refresh token revoke 호출이 코드에 없다.
  authorization code/refresh token 보관 객체도 발견되지 않아 Supabase 보유 여부 확인이 필요하다
  (UNKNOWN). App Store 계정 삭제 요건상 C-23 구현 시 outbound revoke 신설이 필요하며
  AUTH-031의 수신 경로는 이 의무를 대체하지 않는다(AUTH-032, NEW_REQUIRED).

## 5. PortOne PASS 공유 vs 결제 전용 분리 (코드 검증)

| 객체 | 구분 | 근거 |
|---|---|---|
| env `PORTONE_API_SECRET`, `PORTONE_STORE_ID` | PASS 공유 — 유지 필수. 지우면 PASS 503 | pilot-verification `index.ts:127-128`과 pilot-payments `index.ts:57,59` 양쪽 사용 |
| env `DONGNE_PILOT_WEB_ORIGIN` | 공유 — 유지 (단 네이티브 결합은 AUTH-051로 분리 검토) | 양쪽 Edge가 읽음 |
| env `DONGNE_PHOTO_WORKER_SECRET` | PASS/사진 전용 — 유지 | pilot-verification photo-cleanup 워커 인증 (`index.ts:81`) |
| env `PORTONE_IDENTITY_CHANNEL_KEY` | PASS 전용 — 유지 | pilot-verification `index.ts:129`만 사용 |
| env `PORTONE_PAYMENT_CHANNEL_KEY`, `PORTONE_PAYMENT_CHANNEL_MODE`, `PORTONE_WEBHOOK_SECRET`, `DONGNE_PAYMENT_WORKER_SECRET` | 결제 전용 — baseline 제외 후보 | pilot-payments `index.ts:58,60-61`만 사용 |
| Edge `pilot-verification` / `pilot-payments` | 전자 유지, 후자 제외 | 함수 단위 분리돼 있음. 단 pilot-verification의 photo/face/identity-change 액션 전체가 보호 대상 (04 보호 목록) |
| `frontend/src/lib/portone.ts` (CDN 로더, PASS·결제 타입 공존) | 공유 — 로더·공유 타입 유지, 결제 타입/호출만 제거 | 소비자 PilotSignup(PASS)과 pilot-payment(결제), `portone.ts:32-55` |
| `_shared/pilot-monitoring.ts`, `_shared/http.ts` | 공유 — 통째 삭제 금지, 결제분만 수술 | pilot-verification이 import (RM-32) |
| DB `v12_identity_attempts`, `v12_phone_change_windows`, `identity_verifications(provider='portone_v2')`, `verified_contact_phones` | PASS 전용 — 유지 | `202612100095:1-12` |
| DB `v12_payments` | 결제 전용 — 제외 | 정책 버전 스냅샷 용도는 동의 기록과 별개라 PASS에 영향 없음 |
| `v12_settings.payment` 스위치, `v12_allowed` 'payment' capability | 결제 전용이나 동의 게이트 함수에 섞여 있음 — capability 제거 시 함수 수정 필요 | `202612100092:52-66` |
| `@portone/browser-sdk`, `@portone/server-sdk` | 결제 전용/사문 — 제거 후보 | browser-sdk import 0건, server-sdk는 결제 웹훅만 |
| iamport CSP 호스트 3종 | 위치 확정: `scripts/build-pilot-web.mjs:11-14` 정의, `:73-90` CSP connect-src/frame-src/form-action 포함. PASS 흐름에 필요한지는 UNKNOWN이라 검증 전 보호 | AUTH-056 |

## 6. 그 외 변경 후보 요지

- mock 인증 경로(AUTH-054, RETIRE): 목표 환경에서는 폐기하고 로컬 개발 fixture는 별도 설계.
  mock 완료 계정은 실환경에서 PASS 재수행 자격(AUTH-038)이 이미 깨져 있어 구제 경로가 없다.
- 레거시 terms 액션(AUTH-065, RETIRE): C-66 버전 기록 단일 경로로 통합.
- 가입 의도 게이트(AUTH-001~004, MODIFY): UX 규칙은 유지하되 서버 상태(C-50) 기준 재설계.
- 동의 항목 체계(AUTH-070): OD-17상 Swift 항목(위치 필수 분리, 마케팅 선택)이 기준이며
  서버 기록이 이를 따라가야 한다.
- OD-23 양쪽 영향: Baseline B 채택 시 위 EXCLUDE 후보는 신규 baseline 미포함으로 처리되고
  `contact_secret`·다이제스트·identity_verifications 승계 여부가 결정 사항이 된다.
  Strategy A에서는 전진 마이그레이션 제거로 전환되어 기존 계정·행 수·운영 사용 확인이 복귀한다.
