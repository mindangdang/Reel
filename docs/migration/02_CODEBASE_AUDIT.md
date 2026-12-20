# 02. 코드베이스 감사

> 감사 기준선: main `b28752f` (PR #46 merge). Phase 1.5 기준선: main `8d119cf` (PR #47·#48 병합).
> §1~§10과 부록은 감사의 관측 사실·인벤토리·근거를 보존한다. §11~§13은 확정 결정 D-01~D-13에 따른 Phase 1.5 재평가 층이며, 관측 사실과 신규 평가를 구분한다.
> ID 체계: 기능 `F-`, 계약 `C-`, 기술부채 `TD-`, 삭제 후보 `RM-`, 작업 `T-`, Owner Decision `OD-`, 확정 결정 `D-`, 복수 팀 영향 `MT-`.

## 1. Baseline

| 항목 | 값 | 근거 |
|---|---|---|
| Main SHA | `b28752f7cfd02a72382d5dc63666a383e630fe72` | GitHub `list_commits(main)` 최상단, 로컬 worktree HEAD 일치, 작업 시작 시 clean |
| PR #46 | 병합 완료 (head `511857a`, base `04d82c0`, 병합자 owner, 2026-12-20 00:45 KST) | GitHub PR 조회 |
| PR #46 Full CI | App run `50503514529` success, iOS run `50503514591` success (app-checks/ios-app/database/ios-build 등 전 잡 success) | check runs 조회 |
| Main push CI (App) | run `50506711214` **FAILURE** — 실제 검사 잡(db-plan, quality, ai-gateway, native-extension, DB integration 1–3, DB upgrade 1–2, e2e)은 전부 성공, 집계 gate `database`·`app-checks`가 `CI plan outputs differ from the app contract: ai_gateway, audit, …` 오류로 실패(`scripts/ci-checks.mjs result` 단계) | 2026-12-20 01:00 KST 브라우저 읽기 전용 확인 |
| Main push CI (iOS) | run `50506711187` **SUCCESS** (16m36s, ios-plan/ios-build/ios-app 전부 success) | 2026-12-20 01:10 KST 최종 확인. main head는 여전히 `b28752f` |
| Branch Protection / Rulesets | **없음** (Settings 직접 확인: ruleset 없음, 클래식 보호 규칙 없음). 필수 검사·최신 상태 강제·CODEOWNERS 강제가 설정돼 있지 않다 | 동상. PR #46 본문의 "확인 불가"는 이 사실로 대체된다(X-16) |
| AGENTS.md 및 하위 지침 | 루트 `AGENTS.md` 1개만 존재. 핵심: 제품 소스 도달 가능성, feature 경계, RPC zod 검증, quality ratchet, 적용된 마이그레이션 수정 금지, 레거시 삭제 전 호출 경로 확인 | `AGENTS.md:1-24` |

**Phase 1.5 기준선 갱신 (2026-12-20).** PR #47(병합 `1764c6a`)과 PR #48(병합 `8d119cf`)이 owner에 의해 병합됐다. main `1764c6a`에서 App checks run `50510542672` SUCCESS(집계 gate 포함 전 잡 성공), iOS run `50510542724`는 UI 테스트 flake 1건(`testSignupFromStartToRegionWithPassFailureRecovery`, 버튼 hittable 실패, 단위 51개 통과)으로 FAILURE였다. main `8d119cf`에서는 App checks run `50511317142` SUCCESS, iOS run `50511317079` SUCCESS로 **main CI green**이다. 따라서 TD-001은 PR #47로 해소됐고, iOS UI flake는 1회 관측됐으나 head에서 재현되지 않았다. PR #48 이후 제품 소스 변경은 없으며 감사 인벤토리(감사 기준선 `b28752f`의 919파일; 현재 main `8d119cf` 추적 파일은 924개로 마이그레이션 문서 5개가 추가됐다)와 근거는 그대로 유효하다. 이 문서에서 919를 인용하는 곳은 모두 감사 기준선 값이다. Branch Protection은 여전히 없으나 D-13으로 선택 사항이며 어떤 게이트에도 넣지 않는다(TD-002 재평가 §13).

## 2. 전체 인벤토리

방법(재현 가능): 감사 기준선 `b28752f`의 Git 추적 파일 919개 목록 기준 접두사 분류(현재 main은 924개). LOC는 바이너리(NUL 포함) 제외 텍스트 줄 수. lockfile·생성물·로컬라이제이션 JSON은 분리 표기. 외부 라이브러리(vendored) 추적 파일은 없다.

| 영역 | 파일 | 텍스트 LOC | 분리 표기 | 바이너리 |
|---|---:|---:|---|---:|
| Swift `ios/` | 58 | Swift 28파일 9,728 | xcstrings 3파일 42,398줄/652키, pbxproj 570 | 13 |
| Expo `frontend/` | 437 | 34,489 | 생성물 `database.types.ts` 1,534 포함 (제외 시 32,955) | 29 |
| Python `backend/` | 24 | 3,144 | `uv.lock` 420 | 0 |
| DB migrations | 169 | 35,490 | 파일명 순서 001→174 (165–169 결번) | 0 |
| Edge Functions | 26 | 1,812 | 함수 9 + `_shared` 11모듈 + 테스트 등 | 0 |
| infrastructure 기타 | 4 | 515 | `supabase.lock` 296 포함 | 0 |
| `scripts/` | 29 | 4,368 | | 0 |
| `.github/` | 4 | 529 | workflows 3 + CODEOWNERS | 0 |
| `docs/` | 159 | md 121파일 6,885 | 이미지 38파일 1.81MB | 38 |
| root/other | 9 | 293 | `package-lock.json` 20,548줄 | 0 |
| **합계(감사 기준선)** | **919** | | 바이너리 80파일 5.62MB | 80 |

수치 정합성 메모: Swift 파일 수는 `ios/` 내 28개가 맞다(앱 25 + 테스트 3). 31개로 세는 방식은 `frontend/plugins/`의 Swift 2개와 통합 테스트 Swift 1개를 포함한 값이다. frontend LOC 34,489는 생성물 포함 총량이며, 생성물 분리 표기(32,955+1,534)와 동일하다. 확장자 분포: tsx 215, sql 204, ts 146, md 124, mjs 53, png 46, swift 31(전 레포), webp 20, json 18, py 18, jpg 13, xcstrings 3, yml 3.

영역별 진입점: Swift `@main ReelApp`(`ios/Reel/ReelApp.swift:3-4`), Expo `frontend/index.ts:1-3`→expo-router, FastAPI `backend/app/main.py:41-53`, Supabase `infrastructure/supabase/config.toml`, CI planner `scripts/ci-checks.mjs`, 루트 `package.json` scripts.

대형 파일: Swift `ProfileCard.swift` 845, `TeamFlowView.swift` 765, `TeamPlanViews.swift` 627, `FriendStepView.swift` 613 (500 LOC 초과 7개). frontend는 테스트가 상위(`supplier-programs.mjs` 1,066 등). migrations 최대 `202612130120_remove_social_modes.sql` 1,429. scripts `test-suites.mjs` 505, `ci-checks.mjs` 432.

## 3. Swift 감사 (`ios/`, 58파일)

- **구조**: 단일 WindowGroup, phase 3분기 welcome→signup→main(`ReelApp.swift:19-23`). 전역 상태는 `AppStore`와 `OnboardingModel`뿐이며 **영속화 없음** — 재시작 시 가입 진행·세션·팀 상태 소실(P0, 실서비스 기준). 팀 흐름은 NavigationStack이 아닌 `@State stage` 9상태 수동 전환이라 뒤로가기/딥링크/상태 복원 불가.
- **서버 연동**: `URLSession`/`Supabase`/`ASAuthorization`/`GoogleSignIn`/`Keychain` 전부 0건. Release는 로그인 첫 탭에서 차단된다(TD-003).
- **Debug/Demo/Release**: 구성 3개(Debug/Release/Demo). Demo bundle id가 Release와 동일 `app.reel.onboarding`(P1, 설치 충돌·데이터 공유). Demo 전용 스킴 없음. Demo 서비스 파일 전체 `#if DEBUG || REEL_DEMO` 격리는 양호하나, `AppStore.demoQuickStart`와 `-onboarding` 실행 인자가 게이트 없이 Release에 포함된다(P1). CI의 Release 데모 배제 검사는 유지 대상이다([02 §8](#8-tooling--ci--docs--resources-감사)).
- **엔타이틀먼트 0개 (P0)**: Sign in with Apple, Push, Associated Domains, App Groups 전부 없음. `DEVELOPMENT_TEAM` 없음. bundle id가 Expo `app.dongnefriend.mobile`과 다르나, D-10으로 승계 의무가 없어 별도 앱인 것 자체는 부채가 아니다. 정식 Bundle ID는 프로비저닝 단계에서 확정한다. AppIcon 1024 슬롯 빈 파일.
- **하드코딩/mock**: Demo 고정값(PASS 24세 `01012345678`, 회원 4명, 관심사 인원 해시 가짜 1,200~88,000, 수락 타이머, AI 추천 고정 6개, 대기 2일) + 앱 본체 하드코딩(관심사 12분류 178개 — 서버 10개와 불일치, 초대 상한 5, 팀 이름 12자 등, `Task.sleep` 46곳).
- **비동기/오류 (P1)**: `Demo.wait`가 취소를 삼킴(`OnboardingDemoService.swift:23-29`), `Error.onboardingFailure`가 `CancellationError`를 `.failed`로 변환(`OnboardingService.swift:166-169`), `try?` 53곳 무음 실패, 재시도/백오프/타임아웃/멱등 키 없음, 폴링/실시간 구독 부재(수락 대기가 단일 long-await).
- **테스트**: 55개(Model 36 + Service 15 + UI 4). 미시험: Release 실동작, Demo 구성 빌드, welcome 외 딥링크, 권한 거부 UI, 피커류, Vision 실기기, VoiceOver/DynamicType, 10개 언어 렌더링, 재시작 복원, 계정 삭제 UI.
- **개인정보/인증 (P0)**: Keychain/토큰/세션 개념 0, 동의 기록·약관 전문·철회 계약 없음, 푸시 토큰 등록 없음, 사진 EXIF 제거/업로드 계약 없음, `reel://` 커스텀 스킴만이라 가로채기 가능. **연령 보증 우회**: 전화 흐름 자기신고 생일 + 미성년 기록이 기기 로컬 UserDefaults라 앱 삭제 시 소실 — 서버 강제 없이는 19세 게이트 무력(TD-008). DynamicType 상한 강제 3곳(P1).

`OnboardingService` 23메서드 전수 매핑은 부록 A. 프로토콜 자체의 설계 부적합(P0): 동기 4개는 네트워크 불가, `saveProfile/register`의 전체 `OnboardingModel`(사진·GPS·전화번호 포함) 전달, 6-case 오류로 HTTP/검증/충돌/rate-limit 구분 불가, 세션/토큰/계정 상태 개념 없음, 팀 모델 타입이 뷰 파일에 정의돼 서비스가 뷰 계층에 의존. `PassIdentity{age,gender,phone}`에 검증 토큰이 없어 서버가 PASS 결과를 신뢰할 근거가 클라이언트 값뿐이다.

## 4. Expo 감사 (`frontend/`, 437파일)

- **라우트**: 69파일(레이아웃 2 + 라우트 67, 동적 파라미터 16). 전수 표는 부록 B. 인바운드 리터럴 0인 라우트 6개 중 구버전 외부 링크 전용 3개는 유지 계약(`docs/USER_WORKFLOW.md` 구버전 표), `/social-action`은 서버 알림/외부 진입 가능성 UNKNOWN이라 삭제 선언 불가. 리다이렉트 전용 8개. **`/friend-points`만 루트 Stack 미선언(P1/UNKNOWN)** — active 가드 적용 여부를 정적으로 확정할 수 없어 이관 전 실측 필요. `+not-found` 없음.
- **Feature 모듈 27개**(202파일, 17,100 LOC): social-profile 33, friend-groups 35, experience-programs 27, chat 15, socialing 12가 상위. 라우트는 얇은 래퍼, 실제 로직은 features에 있어 이관에 유리하다.
- **API 표면**: RPC distinct 71종(리터럴 158건+변수 경유), 전부 백엔드에 이름 존재(ABSENT 0 — 단 존재 증거일 뿐 현재 정의/권한/배포 증거 아님). 실제 계약은 RPC×액션이며 응답 zod 스키마가 정본이라 Swift Codable 전량 재작성이 필요하다. Edge invoke 2종 + fetch 3종, FastAPI fetch 3경로(전부 로컬 전용 게이트), 직접 테이블 조회 1건, 스토리지 버킷 1개, Realtime 채널 4종(invalidation 전용), Auth 호출은 Google/Apple 네이티브·Kakao/웹 PKCE·이메일 OTP·운영자 MFA.
- **인증/상태/캐시 (P0 이관 규칙)**: PKCE+SecureStore 청크 세션, **계정 격리 캐시 규칙**(모든 쿼리 키 `[uid, scope, …]`, 계정 전환/차단/개인정보 리비전 시 캐시+이미지 캐시 전체 삭제 — `lib/api.ts:39-76`), 푸시 등록 fence(revision 선행 영속·generation 가드), 설정 fail-closed 게이트. SwiftUI 캐시 계층이 이 격리를 옮기지 않으면 개인정보 누출이 된다. **Expo 토큰→APNs 토큰 전환은 서버 계약 변경을 수반한다.**
- **테스트**: 81파일(unit 20, component 1, integration 56, e2e 4). integration 56개는 대부분 DB/서버 계약이라 클라이언트 이관과 독립적으로 KEEP. 포팅 가치 규칙: 계정 캐시 격리, 설정 fail-closed, auth intent 바인딩, 세션 청크 무결성, 푸시 허용목록, 초대 1회 claim, PASS attempt 만료, 홈 다음 행동 우선순위, 라운드 선택/마감, Moment 낙관적 업데이트 등.
- **플러그인/배포**: 플러그인 11개, 로컬 communication-notifications 플러그인의 Swift 확장 2파일(223 LOC)은 **SwiftUI 이관 시 그대로 KEEP 가능한 유일한 네이티브 코드**다. expo-updates 없음 → OTA 미사용, 이관은 스토어 릴리스로만. 의존성 51개(dep 41+dev 10), 미사용 후보 `expo-font`, `@portone/browser-sdk`(웹은 CDN 로드).
- **Dead code**: src 312파일 중 import 그래프 도달 308, 미사용 export 사실상 0. **죽은 코드 삭제만으로 줄일 양은 미미하다.** 이관 범위는 코드 정리가 아니라 기능 유지 결정의 문제다.

## 5. FastAPI + Supabase 감사

### 5.1 FastAPI (`backend/`, 24파일) — AI 전용 게이트웨이, 핵심 경로 아님

| ID | Endpoint | Handler | 인증 | 호출자 | 분류 |
|---|---|---|---|---|---|
| EP-01 | `GET /health` | `backend/app/api/routes.py:27-35` | 없음 | `scripts/dev.mjs:157,160`, `scripts/demo.mjs:153` | KEEP |
| EP-02 | `GET /api/v1/ai/status` | `routes.py:38-41` | 세션 | 없음 발견 | UNKNOWN (P2) |
| EP-03 | `POST /api/v1/ai/chat` (SSE) | `routes.py:82-105` | 세션+rate limit | 없음 발견 | UNKNOWN (P2) |
| EP-04 | `POST /api/v1/ai/intents/interpret` | `routes.py:108-136` | 세션, RPC `intent_catalog` | Expo `InterpretDraft.tsx:22`, `recall.ts:65` | KEEP* |
| EP-05 | `POST /api/v1/ai/participants/interpret` | `routes.py:139-160` | 세션+rate limit | Expo `recall.ts:42` | KEEP* |
| EP-06 | `POST /api/v1/ai/programs/draft` | `routes.py:163-186` | 세션+RPC `can_draft_experience` 게이트 | Expo `ProgramCopyDraft.tsx:29` | KEEP* |

\* 해당 Expo 기능이 Swift 제품에 남을 때만 KEEP. 호출자는 전부 보조면(experience-programs/meeting-intents)이다(OD-06/OD-11).

요청·응답 스키마 요약 (전부 pydantic `extra="forbid", strict=True`; POST는 JSON 필수 415, 본문 상한 413, 읽기 5초 초과 408 — `backend/app/api/routes.py:44-65`; 오류는 `{"detail": "<메시지>"}` 형태, 검증 실패도 단일 detail 문자열):

| ID | 요청 | 응답 | 비고 |
|---|---|---|---|
| EP-01 | 없음 | `{"status":"ok","model":"disabled/configured/ready/unavailable"}` | 무인증, `Cache-Control: no-store` |
| EP-02 | 없음 | `{"ready": bool}` | 세션 필수 |
| EP-03 | `ChatRequest{messages: 1~63개, role user/assistant 교대, content 1~8192자}` (`backend/app/llm/schemas.py:24-36`), 상한 128KiB | SSE `data: {JSON}` 프레임만: `{"type":"delta","text":…}` / `{"type":"done"}` / `{"type":"error","message":…}` (`backend/app/llm/service.py:17-18,78-107`) | 스트림 시작 전 오류는 JSON detail+상태코드(429/413/504/503), 시작 후 오류만 SSE error |
| EP-04 | `InterpretRequest{text: 1~500자, timezone: 기본 Asia/Seoul}` (`backend/app/intents/schemas.py:31-49`), 상한 4KiB | `{"draft": IntentDraft, "source": "model/manual"}`. IntentDraft: activities(≤5), combination, purpose, method, frequency, timezone, availability(≤6), region, durationMinutes(15~480), clarification | 모델 실패 시에도 200 + `source:"manual"` 폴백 |
| EP-05 | `RecallRequest{text: 1~160자}` (`backend/app/intents/recall.py:21-22`), 상한 1600B | `RecallDraft{terms: ≤6, nickname?}` (null이면 키 생략) | 모델 실패 시 200 + 빈 초안, 사생활 패턴 422 |
| EP-06 | `ProgramCopyRequest{facts: 2~8개, 각 2~240자}` (`backend/app/intents/program_copy.py:41-42`), 상한 8000B | `ProgramCopyDraft{description, requirements}` | RPC `can_draft_experience` 게이트 403, 모델 실패 시 200 + 빈 초안 |
공통 인증 `require_session`(`backend/app/core/auth.py:21-34`): **allowlist 웹 `Origin` 헤더 정확히 1개 필수**(`auth.py:25-27`, 부재·중복·불일치 전부 403) — 네이티브 SwiftUI는 Origin을 보내지 않아 EP-02~EP-06이 그대로는 사용 불가(P1, TD-018, OD-20). EP-01 `/health`만 무게이트다. Bearer는 Supabase `/auth/v1/user`로 검증, FastAPI는 service-role 키를 보유하지 않는다(양호한 경계). LLM은 로컬 llama.cpp(Gemma, loopback 강제)가 기본, 원격은 staging 전용 — **프로덕션 배포 경로가 설정상 불가능**하고 Dockerfile도 없다(P2). 개인정보 레닥션(`intents/privacy.py`) 존재. 테스트 37개, 이번 감사에서 NOT_RUN(uv 부재).

### 5.2 Supabase 최종 유효 스키마 (정적 재구성)

로컬 DB는 구성하지 못했다(psql/postgres/docker/supabase CLI 부재, 설치는 범위 외). 대신 마이그레이션 169개를 파일명 순서로 재생하는 파서로 최종 유효 스키마를 재구성했다(CREATE/REPLACE/DROP/RENAME/SET SCHEMA/GRANT/REVOKE/RLS/정책/트리거/버킷/cron/확장 추적, 동적 DDL `DO` 블록 2개 수동 검증). **한계**: 컬럼 단위 진화 미재구성(ALTER TABLE 93건), 비-DDL `DO` 블록 3개 미실행, 플랫폼 기본 권한 미모델링, 운영 DB 적용 상태 확인 불가, 내부 참조는 이름 기반이라 동명 오버로드 과대 귀속 가능. 따라서 아래 수치는 "마이그레이션을 전부 적용한 DB" 기준이며 운영 상태 주장이 아니다.

| 객체 | 최종 유효 수 | 비고 |
|---|---:|---|
| 테이블 | 222 (public 29, app_private 193) | 224 생성, 2 DROP. 전 테이블 RLS on, 정책 있는 테이블은 소수 — deny-by-default |
| 뷰 | 3 (app_private 지표, security_invoker 없음) | 소비자 미발견, UNKNOWN |
| 함수 | 694 (public 129, app_private 565) | SECURITY DEFINER 199개 전부 `search_path=''` |
| public RPC | 129 | 62개가 `(action text, body jsonb)→jsonb` 디스패처. 실제 계약은 액션 어휘+zod 스키마 |
| 트리거 | 80 (40개 테이블, 함수 60종) | 핵심 불변조건 담당 |
| RLS 정책 | 9 | 직접 grant는 realtime invalidation용 컬럼 grant뿐 |
| 인덱스 | 129 | |
| 스토리지 버킷 | 3, 전부 private | `profile-photos`, `group-memories`, `group-moments`. 쓰기는 service-role Edge 경유 |
| pg_cron | 18 | 4개가 Vault+pg_net으로 Edge 호출 — **Vault 미설정 시 조용히 no-op (P1)** |
| 확장 | 3 (postgis, pg_cron, pgcrypto) | pg_net/Vault는 플랫폼 제공 가정, 방어적 프로브 |
| Realtime publication | 4개 테이블 | messages(id,group_id) 등 invalidation 전용, DELETE 제외 |

아키텍처 성격: **RPC 중심, deny-by-default**. 클라이언트는 테이블을 직접 조회하지 않고 `public.*` SECURITY DEFINER RPC를 호출하며, 이는 스키마 사용 권한이 회수된 `app_private.*`로 위임한다(`202612100098_v121_release_permissions.sql:19`). Swift는 현재 이 중 **아무것도 호출하지 않는다**(호출 지점 0건).

주요 발견:
- 소비자 미발견 public RPC 8개(지표 6종 `socialing_pilot_metrics`/`v15_pilot_metrics`/`v16_pilot_metrics`/`v16_departure_summary`/`v5_product_metrics`/`v7_market_metrics` + `claim_routes` + `guard_v16_group_push`), app_private 무참조 함수 3개, 무참조 테이블 2개(`legacy_group_invites`, `lightning_venues`) — 전부 UNKNOWN이지 삭제 READY가 아니다(운영자 SQL 사용·외부 스케줄러·웹훅 등록은 레포에서 보이지 않음). 외부 소비자만 없는 내부 구현 3개(`push_delivery_metrics`←`pilot_health`, `record_identity_before_pilot`←`record_identity`, `record_face_before_pilot`←`record_face`)는 KEEP으로 분리했다(부록 D).
- anon grant definer RPC 11개가 비인증 공격 표면이다. 본문 내 rate-limit이 보이지 않아 열거/남용 저항은 플랫폼 제한에 의존(확인 불가, P1 스테이징 검증 필요). 특히 `reconcile_push_installation`은 사전 인증 푸시 설치 조정이라 Swift 출시 전 증명 요건 검토 필요.
- mock 표면은 이중 게이트(`runtime.mock=true` + 로컬 seed 전용 `local_fixture_authorization` 행)로 잘 잠겨 있다. 단 fixture 인가 행이 운영에 닿지 않는지는 운영 체크 항목이다(P2).
- 돈 무결성: 크레딧 dedupe unique `(owner,dedupe)` + 잠금 + 잔액 검사, 결제 unique `(proposal,person,version)`·`transaction_id`, lease claim, webhook/조회 확인 후 finish — 정적으로 이중 지출 경로는 발견되지 않았다. 잔여 위험은 운영 설정(PortOne·웹훅·Vault)이며 확인 불가다.
- PII: 전화번호는 digest 저장(양호), 위치 점·생년월일·얼굴/인증 산출물이 민감 핵심이며 전부 definer RPC/Edge 게이트 뒤에 있다. 계정 삭제 cascade 완전성(스토리지 객체, 원장 보존 vs 삭제)은 스테이징 테스트 필요.
- 스키마의 큰 비중이 구세대 제품(v7 discovery/market, lightning, experience 프로그램, socialing)에 속한다. 쓰기 경로는 마이그레이션 120–126, 152–155에서 일부 폐기됐으나 테이블/데이터는 의도적으로 보존됐다. 존폐는 OD-12/OD-14.

전수 목록: 테이블 222(부록 C, Class 열 포함), public RPC 129(부록 D), 트리거 80(부록 E, Class 열 포함), cron 18(부록 F, Class 열 포함). app_private 함수 565개는 UNKNOWN 3개 명시 + 나머지 전부 KEEP(내부 구현, mock 헬퍼는 이중 게이트 조건부) 규칙으로 재현 가능하게 분류하며 개별 나열은 하지 않는다.

### 5.3 Edge Functions (9개 + `_shared` 11모듈)

전부 `verify_jwt=false`(`infrastructure/supabase/config.toml`), 인증은 함수 내부에서 수행한다.

| Function | 목적 | 인증 | 호출자 | 외부 공급자 | 분류 |
|---|---|---|---|---|---|
| `transit-refresh` | Kakao 경로 작업 처리 | worker secret **평문 `!==` 비교, 최소 길이 없음** 또는 인증 사용자 | Expo 2곳, pg_cron | Kakao Map | KEEP, 인증 비교 수정 P2 |
| `push-dispatch` | 푸시 큐 소진 | `authorizedWorker` | pg_cron | **Expo Push `exp.host`** | REDESIGN (APNs, P1) |
| `content-ingest` | 콘텐츠 작업 | `authorizedWorker` | **없음 발견**, 실제 소스는 `PROVIDER_DISABLED` | 없음 | UNKNOWN P2 |
| `memory-photos` | group-memories 사진 | 사용자 JWT+RPC 게이트 | Expo `lib/private-photo.ts:9` | Storage | KEEP |
| `group-moments` | group-moments 사진 | 사용자 JWT+RPC 게이트 | Expo `moment-api.ts:60` | Storage | KEEP |
| `pilot-verification` | PortOne 본인인증·사진 | 사용자 JWT. Origin 게이트는 **Origin 부재 시 통과**, 존재하나 불일치 시 403, `DONGNE_PILOT_WEB_ORIGIN` 미설정 시 전부 403(워커 포함) (`index.ts:52`) | Expo `pilot-api.ts:41`, pg_cron | PortOne | KEEP, env 결합 가용성 P1 |
| `pilot-payments` | 결제 시작/검증/웹훅/워커 | 브라우저 액션(available/start/verify)은 Origin 정확 일치 필수 — **부재도 403** (`index.ts:53`); 웹훅 서명 / worker secret은 Origin 무관 | Expo, PortOne 웹훅, pg_cron | PortOne | KEEP, Origin 게이트 P1 |
| `pilot-apple-events` | Apple 서버 알림 | Apple JWT JWKS 검증 | Apple (등록 확인 불가) | Apple | KEEP |
| `verification-webhook` | 본인/얼굴 웹훅 중계 | HMAC + relay secret | 외부 중계 (등록 확인 불가) | — | UNKNOWN (PortOne 흐름에 대체됐을 가능성) |

기타: `_shared/providers.ts`는 import하는 곳이 레포 전체에 없고(문서 링크 1건만) 인터페이스 선언뿐이라 유일한 READY 삭제 후보로 재검증했다(RM-01). `CONTENT_WORKER_SECRET`이 정리 경로 3곳(사진 삭제 포함)에 공유됨(P2). CORS `*`(P2, Bearer 인증이라 완화됨).

### 5.4 의존성 경로 (Client → API/RPC/Edge → DB → 트리거/잡/공급자)

Swift는 아래 어느 경로에도 참여하지 않는다. Client=Expo 기준.

- **인증/세션/계정**: Expo → Supabase Auth → `auth.users` → 트리거/RPC가 `private_user_data`/`profiles` 유지. FastAPI는 `/auth/v1/user`로 JWT 검증. 딥링크 scheme `dongnefriend://auth-callback`(config.toml)은 Swift에서 재결정 필요(OD-20).
- **본인인증/동의**: Expo → Edge `pilot-verification` → PortOne → RPC `pilot_identity` → `v12_identity_attempts`. 레거시 중계: 공급자 → Edge `verification-webhook`(HMAC) → `record_identity`/`record_face`. 사진 정리 cron → Edge photo-cleanup.
- **프로필/사진/관심사/지역**: Expo → RPC 디스패처 → `profiles`(컬럼 grant 존재 확인만), `user_interests`, `user_locations`(geography) → transit pairing → Edge `transit-refresh` → Kakao API, cron 2분 간격.
- **친구 초대/팀**: Expo → RPC(`v15_team_onboarding`, 초대 수명주기, anon `v15_team_invite_preview`) → `v15_team_onboarding_links/invites`, `v172_team_setup` → 알림/푸시 잡. Swift 온보딩 도메인의 백엔드 계약은 존재하며, Swift 작업은 클라이언트+타입 계약이다.
- **매칭**: Expo → RPC(v15 라운드, socialing 매칭, friend_group 매칭) → `v15_rounds/candidates/responses/rematches` → cron `dongne-friend-group-match`(10분), `dongne-maintenance`(1분) → 푸시.
- **그룹/채팅/미디어**: Expo → RPC `app_query('chat')` + realtime invalidation → `messages`, `groups`; 미디어는 Edge 경유 버킷 + 보존 cron.
- **활동/약속/체크인**: Expo → RPC(회의 워크플로, commitments, 직접 약속) → `meetings*`, `meeting_checkins`, `checkin_challenges` → cron commitments/reminders.
- **크레딧/예치/결제**: 크레딧 RPC → `v15_credit_record`(dedupe+잠금) → `friend_points` 원장. 실금: Expo → Edge `pilot-payments` → PortOne → 웹훅+조회 확인 → `v12_payments`, 워커 cron 1분 lease claim.
- **푸시/딥링크**: Expo 토큰 등록 → `push_installations` → DB `push_deliveries` 물질화 → cron 1분 → Edge `push-dispatch` → Expo Push → receipts/retries RPC → 보존 cron.
- **AI**: Expo → FastAPI EP-04~EP-06 → 로컬 Gemma 또는 staging 원격 LLM. Edge/SQL에는 AI 없음(예산 테이블 제외). **AI 사진 서버 파이프라인은 부재**다.
- **안전/운영**: 신고/차단 RPC → `reports`, `user_blocks`, `contact_blocks`(digest) 등. 운영은 `is_admin(auth.uid())` 게이트 내장 RPC 방식이며 별도 admin API 표면은 없다.

### 5.5 스토리지 버킷 정책

버킷 3개 전부 private이며 후속 설정 변경 마이그레이션은 없다. `storage.objects` 최종 유효 정책은 **SELECT 3개, 전부 `profile-photos`, 전부 `authenticated` 대상**이다. INSERT/UPDATE/DELETE 정책과 anon 정책은 없다(과거 `own_pending_upload` INSERT 정책은 마이그레이션 095:135-136에서 삭제 — 모든 파일럿 이미지는 서버 콘텐츠 검증을 거친다).

| 버킷 | 생성 | 제한 | 정책 (연산/롤/조건) | 쓰기 | 읽기 |
|---|---|---|---|---|---|
| `profile-photos` | 마이그레이션 001:191-193 | 5MiB, jpeg/png/webp | `verified_photo_read` SELECT/authenticated: `public.pilot_profile_photo_readable(name)` (생성 002:54-56, 조건 교체 095:153-155); `experience_photo_read` SELECT/authenticated: `public.can_read_experience_photo(name)` (048:59-60, 헬퍼 교체 173:239-250); `friend_group_photo_read` SELECT/authenticated: `public.can_read_friend_group_photo(name)` (079:248-249, 헬퍼 교체 173:220-237). permissive라 OR로 허용 | Edge `pilot-verification`만 (service-role, RPC reserve/publish, 정리 삭제). 클라이언트 직접 업로드 차단 | 클라이언트 서명 URL 60초(위 정책이 게이트), Edge face-preview AAL2 45초, push 워커 아바타 서명 URL |
| `group-memories` | 마이그레이션 015:2-4 | 950,000B, jpeg만 | **정책 없음** — anon/authenticated 직접 접근 전부 거부 | Edge `memory-photos` (service-role, Bearer+RPC 게이트 후) | Edge 다운로드 후 재확인하여 바이트 반환. 서명 URL 없음 |
| `group-moments` | 마이그레이션 141:2-4 | 950,000B, jpeg만 | **정책 없음** — 동상 | Edge `group-moments` (service-role, Bearer+RPC 게이트 후) | Edge 바이트 반환만. 클라이언트에 스토리지 URL을 주지 않음(141:1 주석) |

Swift 함의: `profile-photos`만 서명 URL 패턴을 그대로 가져갈 수 있고, 나머지 둘은 Edge 경유 바이트 다운로드가 계약이다. 직접 스토리지 정책을 새로 여는 것은 RPC 게이트+재확인 인가 모델을 우회하므로 별도 결정이 필요하다.

### 5.6 환경 변수 인벤토리 (이름만)

배포 환경에 실제로 설정된 값은 레포로 확인 불가다(T-003 체크리스트 대상). 필수=없으면 기능/기동 실패(fail-closed), 조건부=특정 모드에서만 필수, 선택=없어도 동작.

**Expo 프론트엔드** (설정: `frontend/.env.example` 템플릿, EAS Environment Variables, 파일럿 웹 빌드 환경. 검증 게이트 `frontend/src/lib/config.ts:15-55`):

| 이름 | 소비자 | 필수 여부 |
|---|---|---|
| `EXPO_PUBLIC_SUPABASE_URL`, `EXPO_PUBLIC_SUPABASE_PUBLISHABLE_KEY` | `frontend/src/lib/config.ts:18-19` | 필수. 형식 오류·secret 키면 설정 오류로 API 차단 |
| `EXPO_PUBLIC_DEPLOYMENT_ENV` | `config.ts:17,31`, `scripts/build-pilot-web.mjs:39-42` | 조건부. 웹 빌드는 staging/production만 허용 |
| `EXPO_PUBLIC_PILOT_ORIGIN` | `config.ts:22`, `frontend/app.config.ts:35-36` | 조건부 필수 (local 외 HTTPS origin, 네이티브 링크 시 필수) |
| `EXPO_PUBLIC_OAUTH_PROVIDERS` | `config.ts:23,36` | 선택. 목록 외 값은 설정 오류 |
| `EXPO_PUBLIC_OAUTH_LINKING` | `scripts/build-pilot-web.mjs:52-53` 가드 | 선택(가드). `'0'`/미설정 외 값이면 웹 빌드 실패 (RM-08) |
| `EXPO_PUBLIC_GOOGLE_WEB_CLIENT_ID`, `EXPO_PUBLIC_GOOGLE_IOS_CLIENT_ID`, `EXPO_PUBLIC_GOOGLE_IOS_URL_SCHEME` | `config.ts:24-26`, `app.config.ts:15-21` | 선택. 네이티브 Google 로그인에는 사실상 필수 |
| `EXPO_PUBLIC_EAS_PROJECT_ID` | `config.ts:57-58`, `app.config.ts:23-28` | 선택. 없으면 푸시 미지원 판정 |
| `EXPO_PUBLIC_AI_API_URL`, `EXPO_PUBLIC_EXPERIENCE_WEB_ORIGIN`, `EXPO_PUBLIC_PILOT_SUPPORT_URL`, `EXPO_PUBLIC_SENTRY_DSN`, `EXPO_PUBLIC_RELEASE_SHA` | `frontend/src/features/ai/config.ts:16` 등 | 선택 (DSN 있으면 RELEASE_SHA 40자리 필수) |
| `EXPO_PUBLIC_DONGNE_DEV_SUPABASE_URL/KEY`, `EXPO_PUBLIC_DONGNE_DEV_APP_MODE`, `EXPO_PUBLIC_APP_MODE`, `EXPO_PUBLIC_DONGNE_DEV_AI_URL` | `config.ts:20-21,32,37-40,52` | dev 전용 오버라이드. local 외 존재하면 설정 오류 |
| `GOOGLE_SERVICES_JSON`, `REEL_ENABLE_NATIVE_LINKS` | `frontend/app.config.ts:29-34` | 선택 (빌드 전용) |

**Edge Functions** (설정: Supabase Edge Secrets. 워커 비밀값은 아래 Vault 쌍과 동일값이어야 함):

| 이름 | 소비자 | 필수 여부 |
|---|---|---|
| `SUPABASE_URL`, `SUPABASE_SECRET_KEYS`/`SUPABASE_SERVICE_ROLE_KEY` | `_shared/http.ts:15-20` | 필수/조건부. 플랫폼 주입 추정, 레포에 설정 지시 없음 |
| `DONGNE_PILOT_WEB_ORIGIN` | `pilot-verification/index.ts:8`, `pilot-payments/index.ts:8` | 필수. 미설정 시 §5.3 게이트 동작 |
| `PORTONE_API_SECRET`, `PORTONE_STORE_ID`, `PORTONE_IDENTITY_CHANNEL_KEY` | `pilot-verification/index.ts:127-130`, `pilot-payments/index.ts:57-65` | 조건부 필수 (identity/결제 액션 503) |
| `PORTONE_PAYMENT_CHANNEL_KEY`, `PORTONE_WEBHOOK_SECRET`, `PORTONE_PAYMENT_CHANNEL_MODE` | `pilot-payments/index.ts:58-62` | 조건부 필수 (`configured=false` 시 available false) |
| `DONGNE_PAYMENT_WORKER_SECRET`, `DONGNE_PHOTO_WORKER_SECRET`, `PUSH_WORKER_SECRET`, `CONTENT_WORKER_SECRET`, `TRANSIT_WORKER_SECRET` | 각 함수 워커 인증 (`pilot-payments/index.ts:35-36` 등) | 조건부/필수. 32자 미만이면 인증 실패 (transit은 길이 하한·다이제스트 비교 없음) |
| `EXPO_ACCESS_TOKEN` | `push-dispatch/index.ts:9-10` | 선택. APNs 전환 시 제거 대상 |
| `KAKAO_MAP_REST_API_KEY`, `KAKAO_TRANSIT_ENABLED` | `transit-refresh/index.ts:20-21` | 조건부/킬 스위치 |
| `APPLE_NOTIFICATION_AUDIENCE` | `pilot-apple-events/index.ts:12-13` | 필수 (없으면 503) |
| `IDENTITY_RELAY_SECRET`, `FACE_RELAY_SECRET` | `verification-webhook/index.ts:10-11` | 조건부 필수 (미설정 시 404 은닉) |
| `SENTRY_EDGE_DSN`, `DONGNE_OBSERVABILITY_ENV`, `DONGNE_RELEASE_SHA` | `_shared/pilot-monitoring.ts:14-16,67-69` | 선택 (모니터링만 무효) |

**FastAPI** (설정: 실행 환경 또는 `backend/.env`, 템플릿 `backend/.env.example`. 기동 시 검증 실패는 `ValueError`):

| 이름 | 소비자 | 필수 여부 |
|---|---|---|
| `APP_ENV`, `AI_ENABLED`, `AI_PROVIDER` | `backend/app/core/settings.py:111-127` | 선택/조건부. production이면 AI 강제 비활성, local↔local·remote↔staging 조합만 허용 |
| `AI_ALLOWED_ORIGINS` | `settings.py:134-139` | 조건부. remote는 사실상 필수 |
| `SUPABASE_URL`, `SUPABASE_PUBLISHABLE_KEY` | `settings.py:120-142` | AI 활성 시 필수 |
| `LLM_BASE_URL`, `LLM_API_KEY`, `LLM_REMOTE_ALLOWLIST`, `LLM_REMOTE_MODEL`, `AI_BUDGET_SECRET` | `settings.py:144-164` | remote 조건부 필수 (AI_BUDGET_SECRET은 Vault `dongne_ai_budget_secret`와 동일값) |
| `LLM_CONTEXT_SIZE`, `LLM_MAX_OUTPUT_TOKENS`, `LLM_TEMPERATURE`, `AI_MAX_CONCURRENT_REQUESTS`, `AI_REQUEST_TIMEOUT_SECONDS`, `AI_REQUESTS_PER_USER_MINUTE`, `AI_REQUESTS_PER_MINUTE`, `AI_REMOTE_REQUESTS_PER_DAY`, `AI_REMOTE_USER_REQUESTS_PER_DAY` | `settings.py:124,149-163` | 선택 (기본값·범위 검증) |

**스크립트/CI/Vault**: 스크립트는 `DONGNE_WEB_PORT`, `BACKEND_HOST/PORT`, `DONGNE_DB_STACK`, `SUPABASE_STACK`(설정 시 테스트 스택 중단 가드), `LLM_MODEL_PATH`, `LLAMA_SERVER_BIN`, `APPLE_TEAM_ID`/`ANDROID_SHA256_FINGERPRINTS`(쌍 조건부, app-links), `IOS_BUNDLE_ID`/`ANDROID_PACKAGE`, `SENTRY_SOURCE_MAP_DIR` 등을 읽고, 내부 플래그(`DONGNE_DEMO_CHILD`, `SUPABASE_EXPERIMENTAL_STACK`, `PLAYWRIGHT_BIN` 등)는 스크립트가 주입한다. CI 워크플로는 `secrets.*`/`vars.*` 참조가 0건이고 `GITHUB_TOKEN`만 넘긴다(`checks.yml:306`, `ios-app.yml:140`); `env:` 이름은 `CI_BASE_SHA`, `CI_HEAD_SHA`, `FAST_CHECK_SUITE`, `CI_PLAN`, `CI_GATE` 등 planner 계약 변수다. `infrastructure/supabase/config.toml`에는 env 보간이 없고 전부 리터럴이다. Vault 이름: `dongne_transit_endpoint/worker/gateway_key`, `dongne_payment_worker_endpoint/secret`, `dongne_photo_worker_endpoint/secret`, `dongne_push_worker_endpoint/secret`, `dongne_ai_budget_secret` — Vault/pg_net/항목이 없으면 cron→Edge 호출이 조용히 no-op이다(TD-019).


## 6. (부록 A로 이동) OnboardingService 매핑

23메서드 전수 표는 부록 A에 있다. 요약: 완전 일치 0, 부분 대응 11, 부재 12.

## 7. 분류 (감사 기준선 919파일 100%, 미분류 0)

분류 정의: KEEP=목표 제품에 필요·현 구현 유지 가능, MIGRATE=유효하나 Swift/신규 구조로 이전 필요, REDESIGN=목표 요구와 현 구현·계약 불일치, REMOVE=폐기 근거와 제거 조건 확인(제거 시점은 [04](04_REMOVAL_MANIFEST.md) 참조, 지금 삭제 가능하다는 뜻 아님), ARCHIVE=실행 불필요·역사 보존, UNKNOWN=요구/의존성/운영 상태 확인 불가.
그룹은 감사 기준선 추적 파일 목록을 정확히 분할하며 파일 수 합계는 919다(현재 main 924개와의 차이는 마이그레이션 문서 5개). 각 그룹의 구성원은 표 마지막 열에 명시 목록 또는 재현 가능한 경로 패턴으로 적었으며, 패턴은 `git ls-files` 목록에 대한 접두사 매칭이다(스크립트 검증: 합계 919, 중복 0, 누락 0).

| 그룹 | 파일 | 분류 | 위험 | 조치 | 검증 | 구성원 (명시 목록/재현 패턴) |
|---|---:|---|---|---|---|---|
| ios 프로젝트/문서/설정 | 4 | REDESIGN | P1 | bundle id 결정, Demo 분리, 서명·엔타이틀먼트, AppIcon | 3구성 아카이브 | `ios/README.md`, `ios/Reel-Info.plist`, `ios/Reel.xcodeproj/project.pbxproj`, `ios/Reel.xcodeproj/xcshareddata/xcschemes/Reel.xcscheme` |
| ios 에셋 (ReelLogo 색상본 제외) | 13 | KEEP | P2 | 로고 최적화, GoogleMark 배율 | 에셋 경고 0 | 패턴 `ios/Reel/Assets.xcassets/**`에서 아래 ReelLogo 색상본 png 1개 제외 (AccentColor/AppIcon/DefaultProfile/GoogleMark/ReelLogoBlack/ReelLogoWhite imageset + ReelLogo Contents.json) |
| ios `ReelLogo` 색상본 790KB | 1 | UNKNOWN | P3 | `Image("ReelLogo")` 참조 미발견 — Xcode 확인 후 판단 | 참조 전수 | `ios/Reel/Assets.xcassets/ReelLogo.imageset/reel-logo.png` (같은 imageset의 Contents.json은 위 에셋 그룹) |
| ios 로컬라이제이션 | 3 | KEEP | P2 | 추출 자동화, 번역 검수, 언어 범위 결정 | 누락 키 검사 | `ios/Reel/InfoPlist.xcstrings`, `Interests.xcstrings`, `Onboarding.xcstrings` |
| ios 진입/호스트 | 2 | REDESIGN | P0 | 세션 복원, 딥링크 전 phase, demo 게이트 | 재시작·딥링크 UI 테스트 | `ios/Reel/ReelApp.swift`, `ios/Reel/OnboardingHost.swift` |
| ios 모델/서비스/Demo | 3 | REDESIGN | P0 | 프로토콜 재설계, 실서비스 구현, Demo 격리 유지 | 계약 테스트, Release demo 부재 | `ios/Reel/Onboarding/OnboardingModel.swift`, `OnboardingService.swift`, `OnboardingDemoService.swift` |
| ios 온보딩 UI/킷 | 16 | MIGRATE | P1 | 화면 재사용, 대형 파일 분해, DynamicType 상한 제거 | UI 테스트+접근성 | `ios/Reel/Onboarding/*.swift` 중 위 3개 제외 16개: AIPhotoView, ConsentStepView, FaceStepView, FinishStepViews, FriendStepView, InterestCatalog, InterestSearch, InterestsStepView, OnboardingFeedback, OnboardingFlowView, OnboardingKit, OnboardingStartView, PhoneStepView, ProfileCard, ReelLogoHero, RegionStepView |
| ios 팀 흐름 | 4 | REDESIGN | P0 | 상태머신 영속화·서버 동기화, 매칭 모델 반영 | 상태 전이 테스트 | `ios/Reel/Team/TeamFlowView.swift`, `TeamPlanViews.swift`, `TeamSearchViews.swift`, `TeamWaitingViews.swift` |
| ios 테스트 | 3 | KEEP | P1 | 미시험 영역 확장 | CI 3구성 | `ios/ReelTests/OnboardingModelTests.swift`, `OnboardingServiceTests.swift`, `ios/ReelUITests/OnboardingSmokeTests.swift` |
| ios 스크린샷 | 9 | ARCHIVE | P3 | 구 화면 갱신 또는 아카이브 표시 | 문서 대조 | 패턴 `ios/docs/screenshots/*.jpg` (01~09) |
| frontend root config | 11 | MIGRATE | P1 | bundle/scheme/권한/app-links를 Xcode로, eas 대체 | 실기기 딥링크·권한 | `frontend/` 직하 파일 11개: .env.example, .gitignore, app-links.json, app.config.ts, app.json, eas.json, eslint.config.js, index.ts, jest.config.cjs, package.json, tsconfig.json |
| frontend assets/generated (유지분) | 24 | MIGRATE | P3 | 예시 사진 자산 카탈로그로 | 참조 grep | 패턴 `frontend/assets/generated/*`에서 icon/adaptive/splash.png 제외: person-1~19.webp(19), cafe.webp, board-games/climbing/pet-walk/taekwondo.jpg(4) |
| frontend assets/generated icon/adaptive/splash | 3 | REMOVE | P3 | 이름 참조 0, 스토어/prebuild 재확인 후 제거 | 참조 재확인 | `frontend/assets/generated/icon.png`, `adaptive.png`, `splash.png` |
| frontend assets/reel | 2 | KEEP | P2 | 아이콘/스플래시 재사용 | 자산 규격 | `frontend/assets/reel/meeting.jpeg`, `reel.png` |
| frontend plugins Swift 확장 | 2 | KEEP | P0 | Xcode 타깃으로 그대로 이전 | 실기기 커뮤니케이션 알림 | `frontend/plugins/reel-communication-notifications/ios/AvatarReference.swift`, `NotificationService.swift` (패턴 `frontend/plugins/**/*.swift`) |
| frontend plugins plugin.js | 1 | REMOVE | P2 | Xcode 타깃 설정으로 대체 후 제거 | prebuild 없는 빌드 | `frontend/plugins/reel-communication-notifications/app.plugin.js` |
| frontend src/app 라우트 | 69 | REDESIGN | P1 | NavigationStack+딥링크 라우터, 구버전 8개는 링크 호환 계층 | 부록 B 전수 대조 | 패턴 `frontend/src/app/**` (레이아웃 2 + 라우트 67, 전수표 부록 B) |
| frontend components+design | 11 | REDESIGN | P2 | SwiftUI 컴포넌트, 토큰 이전 | 디자인 검수 | components 7: glass.tsx, photos.tsx, ui.tsx, ui/controls.tsx, ui/feedback.tsx, ui/primitives.tsx, ui/screen.tsx (전부 `frontend/src/components/`); design 4: `frontend/src/design/global.css`, styles.d.ts, theme.tsx, tokens.ts |
| frontend features 핵심 4모듈 | 95 | MIGRATE | P0 | 화면 REDESIGN + api/contract·zod→Codable | RPC/액션 대조 | 패턴 `frontend/src/features/{모듈}/**`: friend-groups 35, social-profile 33, chat 15, socialing 12 |
| frontend features 보조 17모듈 | 87 | MIGRATE | P1 | 범위 결정(OD-06) 후 포팅 | RPC/액션 대조 | 패턴 `frontend/src/features/{모듈}/**`: experience-programs 27, activity-connections 11, meetings 8, people-discovery 5, recruitment 5, experiences 5, discovery 4, joint-experiences 3, meeting-proposals 3, relationships 3, meeting-intents 3, activities 2, notifications 2, contact-privacy 1, checkin 1, deposits 1, groups 3 |
| frontend features UNKNOWN 6모듈 | 20 | UNKNOWN | P2 | 운영/레거시/AI 포함 여부 결정 후 확정 | 결정 기록 | 패턴 `frontend/src/features/{모듈}/**`: content-operations 8, social-stories 4, lightning-meetings 3, market-experiments 3, situations 1, ai 1 (ai는 로컬 AI origin 설정 1파일, meeting-intents는 보조 그룹이라 OD-11 결정 시 함께 이동) |
| frontend infrastructure/supabase | 5 | MIGRATE | P0 | 클라이언트/세션/RPC 검증 포팅 | 세션 승계·계약 테스트 | `frontend/src/infrastructure/supabase/client.ts`, contracts.ts, database.types.ts, rpc.ts, session-storage.ts |
| frontend src/lib | 26 | MIGRATE | P0 | 계정 캐시·설정 게이트·푸시·결제·사진 포팅 | unit 규칙 이식 | 패턴 `frontend/src/lib/*` 26개: account-queries, api, app-contract, auth-config, config, configure-validation, env-validation, format, image-jpeg, location, moment-storage, moment-storage.web, moment-upload-types, monitoring-event, monitoring, monitoring.web, pending-friend-invite, pilot-payment, portone, private-photo, product-observation, push-contract, push-native, push, session-state, types (전부 .ts) |
| frontend tests/component | 1 | ARCHIVE | P3 | 버튼 규칙만 SwiftUI 테스트로 | 중복 탭 케이스 | `frontend/tests/component/button.test.tsx` |
| frontend tests/e2e | 4 | MIGRATE | P1 | 핵심 여정 XCUITest 재구성 | 가입→체크인 여정 | `frontend/tests/e2e/run.cjs`, socialing-db.mjs, socialing-v15.cjs, socialing.cjs |
| frontend tests/integration | 56 | KEEP | P1 | DB/서버 계약이라 독립 유지 | 기존 스위트 | 패턴 `frontend/tests/integration/*` 56개 |
| frontend tests/unit | 20 | MIGRATE | P1 | 규칙 테스트 Swift로 이식 | 케이스 수 대조 | 패턴 `frontend/tests/unit/*` 20개 |
| backend app 진입/라우트/인증/설정 | 4 | REDESIGN | P1 | 네이티브 인증 계약(OD-20), 배포 경로 결정 | pytest+무Origin Bearer | `backend/app/main.py`, `backend/app/api/routes.py`, `backend/app/core/auth.py`, `backend/app/core/settings.py` |
| backend intents | 5 | UNKNOWN | P2 | 기능 존폐(OD-11) 후 KEEP/REMOVE 확정 | 결정 기록 | `backend/app/intents/privacy.py`, program_copy.py, recall.py, schemas.py, service.py |
| backend llm client/remote/rate_limit | 3 | KEEP | P2 | 단일 프로세스 한계 인지 | test_remote_inference | `backend/app/llm/client.py`, remote.py, rate_limit.py |
| backend llm service/schemas (SSE chat) | 2 | UNKNOWN | P2 | 호출자 없음, 존폐 결정 | 결정 기록 | `backend/app/llm/service.py`, schemas.py |
| backend tests | 4 | KEEP | P3 | NOT_RUN 상태 해소는 CI | `npm run test:ai-gateway` | `backend/tests/conftest.py`, test_gateway.py, test_intent_interpretation.py, test_remote_inference.py |
| backend scripts | 3 | KEEP | P3 | dev 전용 유지 | `npm run ai:status` | `backend/scripts/benchmark.mjs`, live-tests.mjs, model.mjs |
| backend pyproject/uv.lock/.env.example | 3 | KEEP | P3 | 레거시 명칭 정리 | — | `backend/pyproject.toml`, `backend/uv.lock`, `backend/.env.example` |
| edge pilot-payments | 4 | KEEP | P1 | Origin 게이트 수정, 웹훅 등록 확인 | webhook.test.ts | `infrastructure/supabase/functions/pilot-payments/index.ts`, portone.ts, webhook.ts, webhook.test.ts |
| edge pilot-verification | 2 | KEEP | P1 | Origin 게이트 수정 | 통합 테스트 | `infrastructure/supabase/functions/pilot-verification/identity.ts`, index.ts |
| edge pilot-apple-events | 2 | KEEP | P2 | Apple 알림 URL 등록 확인 | 대시보드 확인 | `infrastructure/supabase/functions/pilot-apple-events/claims.ts`, index.ts |
| edge memory-photos+group-moments | 3 | KEEP | P2 | worker secret 분리 | 통합 테스트 | `memory-photos/index.ts`, `memory-photos/jpeg.ts`, `group-moments/index.ts` (전부 `infrastructure/supabase/functions/`) |
| edge push-dispatch+shared push | 4 | REDESIGN | P1 | APNs 전환(D-12 확정, 프로비저닝 OD-16/OD-21) | push-delivery.test.ts, 실기기 | `push-dispatch/index.ts`, `_shared/push-delivery.ts`, `_shared/push-delivery.test.ts`, `_shared/push-worker.ts` |
| edge transit-refresh+shared | 3 | KEEP | P2 | worker 인증 비교 통일 | 통합 테스트 | `transit-refresh/index.ts`, `_shared/transit-worker.ts`, `_shared/kakao-transit.ts` |
| edge content-ingest | 1 | UNKNOWN | P2 | 호출자 없음, 운영 확인 | 결정 기록 | `infrastructure/supabase/functions/content-ingest/index.ts` |
| edge verification-webhook+shared webhook | 2 | UNKNOWN | P2 | 공급자 등록 확인 전 제거 금지 | 대시보드 확인 | `verification-webhook/index.ts`, `_shared/webhook.ts` |
| edge _shared http/worker-auth/monitoring+test | 4 | KEEP | P2 | CORS 축소 | edge 타입검사 | `_shared/http.ts`, `_shared/worker-auth.ts`, `_shared/pilot-monitoring.ts`, `_shared/pilot-monitoring.test.ts` |
| edge _shared/providers.ts | 1 | REMOVE | P3 | 소비자 없음 재검증 완료(RM-01) | grep+타입검사 | `infrastructure/supabase/functions/_shared/providers.ts` |
| migrations 전체 | 169 | ARCHIVE | P1 | 적용 이력으로 보존, 수정/삭제 금지. 객체 변경은 전진 마이그레이션 | 업그레이드 테스트 | 패턴 `infrastructure/supabase/migrations/*.sql` 169개 (001~174, 165~169 결번) |
| infra config.toml | 1 | REDESIGN | P1 | scheme/함수 설정 Swift 기준 재검토 | 로컬 스택 기동 | `infrastructure/supabase/config.toml` |
| infra demo fixture | 1 | KEEP | P2 | 운영 반입 금지 체크 유지 | 체크리스트 쿼리 | `infrastructure/supabase/fixtures/demo/socialing.sql` |
| infra .gitignore+supabase.lock | 2 | KEEP | P3 | — | — | `infrastructure/supabase/.gitignore`, `infrastructure/supabase/supabase.lock` |
| scripts ci-checks+test | 2 | KEEP | P1 | planner/gate 계약 유지, Expo 출력만 제거 Phase에 | `node --test scripts/ci-checks.test.mjs` | `scripts/ci-checks.mjs`, `scripts/ci-checks.test.mjs` |
| scripts 테스트 인프라 | 5 | MIGRATE | P1 | DB/upgrade 유지, e2e 대상 교체 | fast-checks database/upgrade | `scripts/test-suites.mjs`, test-suite-catalog.mjs, test-suite-report.mjs, test-stack.mjs, test-preflight.mjs |
| scripts 로컬 스택 | 6 | MIGRATE | P2 | Expo-web 기동 제거, DB/fixture/backend 유지 | demo:status, preflight | `scripts/local-db.mjs`, local-env.mjs, demo.mjs, demo-lock.mjs, demo-lock.test.mjs, dev.mjs |
| scripts frontend 게이트 | 6 | REMOVE | P2 | frontend와 함께 제거, Swift 품질 ratchet은 별도 | planner 동시 갱신 | `scripts/check-imports.mjs`, check-quality.mjs, check-quality.test.mjs, quality-baseline.json, check-design.mjs, check-native-text.mjs |
| scripts check-legacy | 1 | KEEP | P2 | `ios/` 스캔 추가 | `node scripts/check-legacy.mjs` | `scripts/check-legacy.mjs` |
| scripts cleanup-legacy 등 | 3 | KEEP | P1 | 가드 유지 | test:legacy | `scripts/cleanup-legacy.mjs`, legacy-fixture-plan.sql, inventory-local-fixtures.mjs |
| scripts app-links+build-pilot-web 등 | 4 | REDESIGN | P1 | 웹 표면 생존 설계(OD-19) | app-links/build-pilot-web 테스트 | `scripts/app-links.mjs`, app-links.test.mjs, build-pilot-web.mjs, build-pilot-web.test.mjs |
| scripts audit-db-functions | 1 | KEEP | P3 | ios 스캔 추가 | 로컬 DB 대조 | `scripts/audit-db-functions.mjs` |
| scripts simulate-v16-credit | 1 | ARCHIVE | P3 | 소유자 확인 후 아카이브 | 결정 기록 | `scripts/simulate-v16-credit.mjs` |
| .github workflows+CODEOWNERS | 4 | KEEP | P1 | Expo 단계만 제거 Phase에 변경 | planner 테스트 | `.github/CODEOWNERS`, `.github/workflows/checks.yml`, fast-checks.yml, ios-app.yml |
| docs 현행+운영 (유지분) | 18 | KEEP | P2 | 인덱스 갱신 | docs fast-check | `docs/*.md` 중 비-V* 22개에서 아래 전환 4개 제외 18개: CI_OPTIMIZATION_REPORT, DEPLOYMENT_RUNBOOK, DESIGN_SYSTEM, OBSERVABILITY_RUNBOOK, PARTNER_BENEFITS_RUNBOOK, PILOT_OPERATIONS, PILOT_RUNBOOK, PRODUCTION_CHECKLIST, PROVIDER_SETUP, PUSH_NOTIFICATIONS, REEL_DESIGN_SPEC, SCENARIOS, SECURITY_AUDIT, SOCIAL_ENGAGEMENT_DESIGN, TESTING, USER_WORKFLOW, VISUAL_DESIGN_SPEC, WORKFLOW_AUDIT (전부 .md) |
| docs 현행 (전환 반영 필요) | 4 | REDESIGN | P2 | DEVELOPMENT/ARCHITECTURE 등 Swift 전환 반영 | 링크 검사 | `docs/ARCHITECTURE.md`, `docs/DEVELOPMENT.md`, `docs/README.md`, `docs/RELEASES.md` (선정 근거: SwiftUI 전환 미반영·인덱스 낡음. 루트 README/AGENTS는 별도 행) |
| docs 버전 보고서 | 99 | ARCHIVE | P3 | 제자리 보존, 역사로 색인 | 인덱스 정확성 | 패턴 `docs/V*.md` 99개 |
| docs/images | 38 | ARCHIVE | P3 | 보고서와 함께 보존 | 인바운드 링크 grep | 패턴 `docs/images/**` 38개 |
| root package.json | 1 | REDESIGN | P2 | workspace/scripts 재구성(제거 Phase) | npm ci, preflight | `package.json` |
| root package-lock/.env.example/LICENSE/.vscode settings | 4 | KEEP | P3 | lock은 Expo 제거 시 축소 | npm ci | `package-lock.json`, `.env.example`, `LICENSE`, `.vscode/settings.json` |
| root .gitignore | 1 | MIGRATE | P3 | Expo 섹션 제거, Xcode 항목 추가 | — | `.gitignore` |
| root AGENTS.md+README.md | 2 | REDESIGN | P2 | SwiftUI 전환 반영 | 문서 대조 | `AGENTS.md`, `README.md` (루트) |
| root .vscode/extensions.json | 1 | REMOVE | P3 | Expo 확장 추천만 있음, 제거 Phase에 | — | `.vscode/extensions.json` |

**분류 합계 (파일 수, 위 표 합산)**: KEEP 146, MIGRATE 300, REDESIGN 113, REMOVE 12, ARCHIVE 317, UNKNOWN 31. 합계 919(감사 기준선), 미분류 0.
주의: REMOVE 12는 "제거 Phase에 제거"라는 분류이며 지금 삭제 가능하다는 뜻이 아니다. 즉시 삭제 READY는 RM-01 1건뿐이다([04](04_REMOVAL_MANIFEST.md)).

객체 단위 분류: public RPC **KEEP 121 + UNKNOWN 8**(부록 D 행 기준; 내부 구현 3개 `push_delivery_metrics`/`record_identity_before_pilot`/`record_face_before_pilot`는 내부 호출자가 있어 KEEP), app_private 함수 562 KEEP(그룹) + 3 UNKNOWN(`story_jpeg`는 의도적 보존 주석이 있어 삭제 후보 아님, `v123_engagement_pilot`, `v15_rematch_is_voluntary`), 테이블 **KEEP 132 + UNKNOWN 90**(구세대 접두사 규칙: experience_* 19, v7_* 17, socialing_* 13, intent 계열 9, content/lightning/v82 각 5, pod 4, 카탈로그 시대 4, partner 3, story 2, v5 2, saved_experience·legacy_group_invites 각 1 — 부록 C Class 열), 트리거 **KEEP 51 + UNKNOWN(연동) 29**(UNKNOWN 테이블 위 트리거), 정책 9 KEEP, 버킷 3 KEEP, cron **KEEP 12 + UNKNOWN(연동) 6**, 뷰 3 UNKNOWN(`app_private.monthly_voluntary_reunions`, `monthly_shared_participation`, `monthly_activity_connection_metrics`), 확장 KEEP. 개별 행은 부록 C~F.

## 8. Tooling / CI / Docs / Resources 감사

- **CI 전부 KEEP** (기존 설계 유지 원칙): planner의 고위험 regex→Full CI, additive DDL만 단일 cutoff, base-advance/출력계약 fail-closed 집계 gate, iOS Release 데모 배제 검사(Debug에 Demo 서비스 필수, Release에 있으면 실패). Expo 종속은 quality의 expo-doctor/export, browser e2e, native-extension prebuild, static suite 구성뿐이며 Expo 제거 Phase에만 변경한다. 감사 시점 main push 집계 gate 실패(TD-001)는 PR #47로 해소돼 main CI green이다. Branch Protection 부재(TD-002)는 D-13으로 선택 사항이며 게이트가 아니다. CI 추가 성능 최적화는 아키텍처 전환 완료까지 보류한다(D-13).
- **문서-현실 괴리 (P2)**: 루트 README/AGENTS/DEVELOPMENT에 SwiftUI 전환 언급 전무, 정확한 `ios/README.md`(255줄)는 어디서도 링크 안 됨. docs 인덱스에 V17.2/V17.3/REEL_DESIGN_SPEC 누락. 버전 보고서 99+이미지 38은 ARCHIVE(링크 안정성 정책상 이동 금지).
- **웹 표면 (P1)**: 감사 시점에는 콜백/복귀/초대 9경로 생존이 쟁점이었으나, D-09로 웹앱은 유입·소개·가입·체험·접근성 표면으로 유지·전환이 확정됐다. payment-return은 D-08로 소멸하고, 약관/개인정보/지원 전용 웹 페이지는 여전히 미발견이라 확보가 필요하다(OD-19).
- **`check-legacy.mjs`가 `ios/`를 스캔하지 않음 (P2)** — 폐기 식별자가 Swift로 재유입돼도 무검사. `cleanup-legacy`는 dry-run 기본·스택 신원 검증·백업/복구로 안전하게 설계됨(KEEP).
- **리소스**: frontend/assets 29개/426KB 전부 참조 확인(icon/adaptive/splash는 app.json 경유 추정, 삭제 전 검증 필요). 폰트 파일·Expo 로컬라이제이션 없음. ios `ReelLogo` 색상본 790KB(레포 최대 바이너리)는 참조 미발견 UNKNOWN. 로고 PNG 3종 1.62MB가 앱 용량 대부분이라 최적화 후보(P3). 관심사 xcstrings 190키가 백엔드 카탈로그와 중복 소유일 수 있어 drift 위험(P2).

## 9. 기술부채 (TD-001~TD-040)

| ID | Path/Symbol | Role | Dependencies/Consumers | 분류 | 근거 | Risk | Required Action | Verification |
|---|---|---|---|---|---|---|---|---|
| TD-001 | `scripts/ci-checks.mjs` result gate (push 이벤트) | CI 집계 gate | checks.yml database/app-checks 잡 | KEEP | 감사 시점 main run `50506711214` 실패 → PR #47 병합 후 main `8d119cf` App run `50511317142` SUCCESS | 해소 | 조치 완료. 재발 시 T-001 재개 | main push CI green 유지 |
| TD-002 | Branch Protection/Rulesets 부재 | 병합 강제 | 전 PR | KEEP | Settings 확인, 규칙 없음. **D-13으로 선택 사항으로 강등** | P3 | owner가 원하면 독립 설정 가능하나 마이그레이션 게이트·의존성에서 제외(T-002 REMOVE) | 설정 시 Settings 재확인 |
| TD-003 | Swift Release 무연결 | 정식 클라이언트 | 전 사용자 흐름 | REDESIGN | `OnboardingService.swift:112-135`, 서버 호출 0건 | P0 | 프로토콜 재설계+실서비스 구현 (T-015~) | 계약 테스트, 실기기 여정 |
| TD-004 | `OnboardingService` 프로토콜 설계 | 서비스 계약 | 온보딩/팀 전 화면 | REDESIGN | 동기 4개, 전체 모델 전달, 오류 6-case, 세션 없음 (`:40-108`) | P0 | async화, DTO 분리, 오류 체계, 세션 (T-015) | 계약 테스트 |
| TD-005 | `PassIdentity` 검증 토큰 없음 | 본인인증 신뢰 | 가입 확정 | REDESIGN | `OnboardingService.swift:33-38` | P0 | 서버 검증 토큰 기반 계약 (C-04) | 위조 값 거부 테스트 |
| TD-006 | 엔타이틀먼트/서명 팀 부재 | 앱 정체성 | Apple 로그인/Push/링크 | REDESIGN | project.pbxproj. D-10으로 bundle id 승계 의무 없음, 정식 ID는 프로비저닝 시 확정 | P1 | 프로비저닝 시 엔타이틀먼트·서명·AppIcon (T-016) | 3구성 아카이브 |
| TD-007 | 상태 영속화 부재, 딥링크 welcome 외 소실 | 세션/재개 | 초대 재개 계약 | REDESIGN | `ReelApp.swift:27`, AppStore 메모리뿐 | P1 | 세션 복원+딥링크 전 phase (T-017) | 재시작·딥링크 UI 테스트 |
| TD-008 | 연령 보증 우회 (자기신고+로컬 미성년 기록) | 19세 게이트 | 가입 | REDESIGN | `OnboardingModel.swift:61-77,189-202` | P0 | 서버 강제 (OD-03, T-018b) | 앱 삭제 후 재가입 차단 테스트 |
| TD-009 | Demo/Release bundle id 동일, demoQuickStart·실행 인자 Release 잔존 | Demo 격리 | TestFlight/설치 | REDESIGN | pbxproj `:340,369,417`, `OnboardingHost.swift:30-34` | P1 | bundle id 분리, 게이트/제거 (T-016) | Release demo 문자열 부재 |
| TD-010 | 취소 삼킴·무음 실패·재시도/멱등 없음 | 비동기 신뢰성 | 전 서비스 호출 | REDESIGN | `OnboardingDemoService.swift:23-29`, `try?` 53곳 | P1 | 취소 전파, 오류 분류, 멱등 키 ([03](03_TARGET_ARCHITECTURE.md) §5) | 취소/재시도 테스트 |
| TD-011 | DynamicType 상한 3곳, VoiceOver 미검증 | 접근성 | 큰 글씨 사용자 | MIGRATE | `FriendStepView.swift:298` 등 | P1 | 상한 제거, 접근성 검사 | 접근성 스냅샷 |
| TD-012 | 대형 Swift 파일 7개 (500 LOC 초과) | 유지보수 | 온보딩/팀 UI | MIGRATE | ProfileCard 845 등 | P2 | 책임 분해 (연동 작업과 함께) | 파일 크기 ratchet |
| TD-013 | 관심사 178 vs 서버 10, xcstrings 카탈로그 중복 소유 | 데이터 정본 | 프로필/매칭 | REDESIGN | `InterestCatalog.swift:15-73` | P2 | 매핑/정본 결정 (OD-07) | 카탈로그 대조 테스트 |
| TD-014 | Expo 계정 격리 캐시·세션·푸시 fence 이관 규칙 | 개인정보 격리 | Swift 캐시 계층 | MIGRATE | `lib/api.ts:39-76`, `lib/push.ts:36-103` | P0 | 규칙 그대로 포팅 (T-017) | 계정 전환 오염 테스트 |
| TD-015 | `/friend-points` Stack 미선언 가드 UNKNOWN | 크레딧 화면 접근 | 프로필 진입 | UNKNOWN | 라우트 표 부록 B, 인바운드 `ProfileScreen.tsx:70` | P1 | 실측 후 가드 확정 (T-007) | 비활성 계정 접근 테스트 |
| TD-016 | RPC×액션 계약이 zod에만 존재 | Swift 계약 정본 | RPC 71종 | MIGRATE | `frontend/src/infrastructure/supabase/rpc.ts:25,43` | P0 | 타입 계약 층 신설 ([03](03_TARGET_ARCHITECTURE.md) §4) | 액션 전수 대조 |
| TD-017 | Expo 토큰 기반 푸시 전체 | 알림 | push-dispatch, push_installations | REDESIGN | `push-dispatch/index.ts:13` | P1 | APNs 전환 (D-12 확정, 프로비저닝 잔여 OD-16/OD-21, T-030) | 실기기 푸시 |
| TD-018 | 웹 Origin 게이트가 네이티브 차단 (범위 한정) | 인증 계약 | FastAPI EP-02~06, `pilot-payments` 브라우저 액션. `pilot-verification`은 Origin 부재 시 통과하므로 차단 대상이 아니며, 대신 `DONGNE_PILOT_WEB_ORIGIN` 미설정 시 워커 포함 전부 403이 되는 env 결합 가용성 문제 | REDESIGN | `backend/app/core/auth.py:25-27`, `pilot-payments/index.ts:53`, `pilot-verification/index.ts:52` | P1 | 네이티브 인증 계약 (D-11 확정, T-010): FastAPI는 Bearer 기준으로 전환하고, `pilot-payments`는 D-08로 계약 자체가 폐기돼 전환 대상에서 빠진다(§13과 일치). pilot-verification은 env 단일 장애점 해소 | 무Origin Bearer 테스트, env 미설정 시 동작 테스트 |
| TD-019 | cron→Edge Vault 미설정 시 조용히 no-op | 운영 신뢰성 | 결제/푸시/사진정리/교통 잡 4종 | KEEP(보강) | 마이그레이션 019/094/096/174 | P1 | heartbeat/알림 (T-011a) | Vault 제거 환경 경보 테스트 |
| TD-020 | anon definer RPC 11개 rate-limit 부재 | 비인증 표면 | 초대 미리보기 등 | KEEP(검증) | [02 §5.2](#52-supabase-최종-유효-스키마-정적-재구성) 목록 | P1 | 스테이징 남용/열거 테스트 (T-012) | 열거 시도 차단 확인 |
| TD-021 | `reconcile_push_installation` 사전 인증 조정 | 푸시 설치 무결성 | 토큰 등록 | KEEP(검증) | 마이그레이션 172:22 | P1 | 증명 요건 검토 (T-030) | 토큰 탈취 시나리오 테스트 |
| TD-022 | Apple outbound revoke 미구현 | 계정 삭제 | Apple 로그인 출시 게이트 | REDESIGN | `V17.3_OWNER_ACTIONS.md:14` | P0 | revoke 구현·검증 (T-019) | 삭제 후 Apple 연결 해제 확인 |
| TD-023 | 구세대 스키마 약 90테이블 | 데이터/유지보수 | v7/lightning/experience/socialing | UNKNOWN | 접두사 집계 [02 §5.2](#52-supabase-최종-유효-스키마-정적-재구성). D-06으로 baseline-EXCLUDE 경로가 열림 | P1 | §12 분류로 REUSE/ADAPT/REBUILD/EXCLUDE/UNKNOWN 확정, 제외분은 미포함(RM-36) | 객체 인벤토리 대조 |
| TD-024 | 소비자 미발견 객체 (RPC 8, 함수 3, 테이블 2, 뷰 3) | 삭제 판단 | 운영자 사용 가능성 | UNKNOWN | [02 §5.2](#52-supabase-최종-유효-스키마-정적-재구성) | P2 | 운영 사용 확인 후 판단 (RM-10~RM-13) | pg_stat 등 운영 확인 |
| TD-025 | `content-ingest`/`verification-webhook` 호출자·등록 불명 | Edge 운영 | 외부 웹훅/스케줄러 | UNKNOWN | [02 §5.3](#53-edge-functions-9개--_shared-11모듈) | P2 | 대시보드 등록 확인 (RM-15) | 등록 조회 |
| TD-026 | FastAPI EP-02/EP-03 호출자 없음, 프로덕션 배포 경로 없음 | AI 게이트웨이 | AI 기능 존폐 | UNKNOWN | `settings.py:88-107` | P2 | OD-11 결정 (RM-09) | 결정 기록 |
| TD-027 | worker secret 공유·평문 비교·CORS `*` | Edge 보안 | 정리 경로 3종, transit-refresh | KEEP(수정) | `transit-refresh/index.ts:13-15`, `_shared/http.ts:5` | P2 | secret 분리, `authorizedWorker` 통일, CORS 축소 (T-011b) | 인증 테스트 |
| TD-028 | 지표 RPC authenticated+admin 게이트 | 운영 표면 | 지표 RPC 중 authenticated+admin 게이트 4종 (`socialing_pilot_metrics`, `v15_pilot_metrics`, `v16_pilot_metrics`, `v16_departure_summary`) | UNKNOWN | 마이그레이션 132:52ff | P2 | OD-22 결정 | 권한 테스트 |
| TD-029 | mock fixture 인가 행 운영 반입 위험 | 운영 안전 | demo fixture | KEEP(체크) | `fixtures/demo/socialing.sql:11`, 마이그레이션 009:1-9 | P2 | 운영 체크리스트 쿼리 (T-011a) | mock=false 확인 |
| TD-030 | public 스키마에 grant 없는 함수 4개 잔류 | 스키마 위생 | pre-pilot 본문 3+claim_routes | MIGRATE | [02 §5.2](#52-supabase-최종-유효-스키마-정적-재구성) | P3 | 전진 마이그레이션으로 app_private 이동 | DB 테스트 |
| TD-031 | 레거시 명칭 (dongne-*, scheme, 프로젝트명) | 명명/계약 | config/secrets/딥링크 | MIGRATE | config.toml, `.env.example` | P3 | secret 회전·딥링크와 함께 개명 계획 | 링크 호환 테스트 |
| TD-032 | 문서-현실 괴리·인덱스 낡음·디자인 정본 불명 | 개발 지침 | 전 구현자 | REDESIGN | X-09/X-10/X-12 | P2 | 정본 갱신 (T-006) — **후속 판정 (2026-12-20): OD-17 확정으로 디자인 정본 단일화, 인덱스 재편, 레거시 디자인 전용 문서 삭제 완료. AS-IS 문서 고지와 미결정 OD 연결은 phase2a/preflight/freeze-gate-closure.md 참조** | 링크/인덱스 검사 |
| TD-033 | `check-legacy.mjs` ios/ 미스캔, audit-db-functions ios 미스캔 | 레거시 게이트 | Swift 재유입 | KEEP(확장) | `scripts/check-legacy.mjs:24` | P2 | 스캔 경로 추가 (T-005) — **후속 판정 (2026-12-20): 해결. `check-legacy.mjs`에 ios 경로와 Swift·텍스트 설정 확장자를 추가하고 폐기 식별자 주입 fixture로 FAIL/PASS를 검증했으며, `audit-db-functions.mjs` 소비자 탐색에도 ios Swift를 포함했다(실행은 로컬 DB 필요로 NOT_RUN)** | 폐기 식별자 주입 테스트 |
| TD-034 | 웹 표면 전환 설계 부재, 법적 페이지 미발견 | Expo 모바일 제거와 독립 트랙 | 유입/가입/체험/콜백/초대/약관 | REDESIGN | app-links 9경로, D-09, OD-19 | P1 | 웹 유지·전환 설계 (2B-07, Phase 7) | 웹 가입/체험/초대/association 검증 |
| TD-035 | 루트 `test` 스크립트 Expo 결합, package.json workspace 단일 | 도구 체인 | 제거 Phase | REDESIGN | `package.json` scripts | P2 | 제거 Phase 재구성 (T-041) | CI static green |
| TD-036 | `.gitignore` Xcode 항목 부재, .vscode Expo 확장만 | 개발 환경 | Swift 개발자 | MIGRATE | root config | P3 | 제거 Phase 정리 | — |
| TD-037 | 로고 PNG 과대, ReelLogo 색상본 미사용 후보 | 앱 용량 | ios 에셋 | UNKNOWN | 790KB, 참조 미발견 | P3 | Xcode 확인 후 최적화/제거 (RM-05) | 에셋 경고 0 |
| TD-038 | 로컬라이제이션 추출 자동화 없음, 번역 미검수 | i18n | 652키 10언어 | KEEP(보강) | `SWIFT_EMIT_LOC_STRINGS=NO` | P2 | 누락 키 검사, 언어 범위 결정 OD-15 | 언어별 스냅샷 |
| TD-039 | 계정 삭제 cascade 완전성 미검증 | 개인정보/원장 | 스토리지·원장 | UNKNOWN | 정적 분석 한계 | P1 | 스테이징 삭제 테스트 (T-019) | 삭제 후 잔존물 조회 |
| TD-040 | 운영 상태 전반 확인 불가 (배포 마이그레이션, Vault, 웹훅 등록, 공급자) | 운영 | 전 백엔드 | UNKNOWN | 레포만으로 확인 불가 | P1 | 환경별 확인 체크리스트 (T-003) | 체크리스트 완료 기록 |

조치 연결: TD-003→T-015~T-018c, TD-011/TD-012→T-015(연동 작업과 함께), TD-013→T-018c/OD-07, TD-023→T-037, TD-024→T-038, TD-025/TD-026→T-039, TD-028→OD-22/T-038, TD-030→T-038, TD-031→T-040, TD-034→T-034, TD-037→T-016/RM-05, TD-038→T-043/OD-15. 결정 대기 항목은 OD 게이트([05 §9](05_MIGRATION_PLAN.md))를 따른다.

P0는 TD-003~TD-005, TD-008, TD-014, TD-016, TD-022 (7건; TD-006은 D-10으로 P1 강등). 정적 분석으로 확정된 백엔드 보안 P0는 없으며, P0는 전부 Swift 미연결·계약 부재·이관 시 깨뜨리면 사고가 되는 규칙이다.

## 10. 검증 결과

| 명령/확인 | 결과 | 비고 |
|---|---|---|
| `node --test scripts/ci-checks.test.mjs` | PASS (11/11) | node v24.22.1 |
| `node scripts/check-legacy.mjs` | PASS | |
| 산출물 공백 검사: 파일별 `git diff --check --no-index /dev/null docs/migration/<파일>` + `grep -rnP ' +$' docs/migration/` | PASS (공백 오류 0건, trailing whitespace 0건) | 산출물 5종은 untracked라 일반 `git diff --check`는 검사 대상이 없어 공허하므로 `--no-index`로 파일 자체를 검사했다. `--no-index` 종료 코드는 신규 파일 차이로 1이며, 공백 오류 출력은 없었다 |
| GitHub PR #46 조회 + check runs | PASS (병합·Full CI success 확인) | [02 §1](#1-baseline) |
| main push CI 확인 (감사 시점, 브라우저 읽기 전용) | App run `50506711214` FAILURE(집계 gate 2개) / iOS run `50506711187` SUCCESS | TD-001 (이후 PR #47로 해소, 아래 행) |
| Phase 1.5 main CI 확인 | main `8d119cf` App run `50511317142` SUCCESS / iOS run `50511317079` SUCCESS (main green). `1764c6a` iOS flake 1회 관측 | TD-001 해소 |
| Branch Protection Settings 확인 | 없음으로 확인. D-13으로 선택 사항, 게이트 아님 | TD-002 |
| 마이그레이션 169개 정적 재생 | 완료 (이벤트: create-function 1,042, create-table 224, RLS alter 187, create-trigger 90, create-policy 10, cron.schedule 19; 미파싱 1건 수동 검증) | 한계는 §5.2 |
| 소비자 grep (감사 기준선 919파일) | 완료 | 동적 참조 한계 명시 |
| `npm run test:db` / DB 통합·업그레이드 | NOT_RUN | psql/Supabase CLI 부재 |
| iOS 빌드/테스트 | NOT_RUN | Linux 환경, xcodebuild 부재. CI iOS run이 검증 경로 |
| `npm run test:ai-gateway` (pytest 37) | NOT_RUN | uv 부재 |
| Edge Deno 타입검사/테스트 | NOT_RUN | deno 부재 |
| Expo lint/typecheck/unit/e2e | NOT_RUN | `npm ci`/Playwright 미설치, 설치는 범위 외 |
| 운영 DB/공급자/웹훅 등록 상태 | 확인 불가 | TD-040, T-003 |
| Phase 1.5 문서 자기검사 (집계·ID 대조) | PASS | 01 Feature 63행(REQUIRED 45/UNDECIDED 9/RETIRED 9)·OD 23행(RESOLVED 0/PARTIALLY_RESOLVED 16/OPEN 6/DEFERRED 1)·02 MT 26행을 grep으로 재계산해 본문 집계와 대조했다. 링크 전수 검사는 NOT_RUN |

실행하지 않은 검사를 PASS로 기록한 항목은 없다.

## 11. Phase 1.5 재평가 — 복수 팀(최대 4, D-03) 영향 분석

관측 사실(단일 팀 가정 지점)과 확정 결정(D-03)에 따른 요구 변경을 구분한다. 팀 구성원은 정확히 2명이며, 매칭 상태·투표·알림은 대상 팀 ID 또는 매칭 ID로 식별되고, 팀 구성원만 해당 팀의 보호된 데이터에 접근할 수 있다. 서버 트랜잭션·잠금·권한 검증·멱등성 방향은 아래 불변조건과 [03](03_TARGET_ARCHITECTURE.md) §4.1·§6을 따르며, 실제 구현은 Phase 2B 설계 후 Phase 4~5 슬라이스에서 한다.

### 불변조건 (목표 설계)

1. 팀 구성원은 정확히 2명이다.
2. 사용자당 활성 팀은 최대 4개다. "활성"의 산정 기준(형성 중/매칭 중/그룹 진행 중 포함 여부)은 OD-02 미결정.
3. 동시 팀 생성 요청에서도 제한을 초과하지 않는다 — 서버 트랜잭션에서 두 구성원 행 잠금(결정적 순서) 후 활성 팀 수 재검사, 또는 사용자별 카운터 행 잠금. 클라이언트 검사로 대체 불가. 기존 전역 `lock_state()` advisory lock(`202612090002:12-14`)과의 관계(대체/병행, 데드락 순서)는 Phase 2B 설계 입력으로 명시한다.
4. 동일 사용자를 포함하는 두 팀은 서로 매칭될 수 없다 — 현행 `v15_pair_fit`(`202612150134:194`)이 이미 교집합을 제외하므로 Baseline에서 보존하고 회귀 테스트로 고정한다(MT-10).
5. 매칭 상태·투표·알림은 대상 팀 ID 또는 매칭 ID로 식별된다 — "내 현재 팀" 단일 조회 금지.
6. 팀 구성원만 해당 팀의 보호된 데이터(프로필·plan·매칭 상태)에 접근할 수 있다 — RLS/RPC 권한 검증을 팀 멤버십 기준으로.

설계 방향(제안): 팀을 1급 엔터티로 두고 멤버십을 별도 관계로 모델링, 팀 생성·선택·탈퇴는 멱등 키를 받는 단일 RPC 트랜잭션으로, 매칭 신청은 팀 ID를 명시 인자로, 투표는 (매칭/라운드, 팀, 사용자) 단위로 기록한다. 기존 `socialing_units`(owner/partner 행 자체가 팀+신청+상태를 겸함) 구조는 Clean Baseline에서 분리 재설계 대상이다.

### 영향 표

| Impact ID | Path/Symbol | Existing Assumption | Required Change | Dependencies | Risk | Verification |
|---|---|---|---|---|---|---|
| MT-01 | `202612120109_socialing.sql:2-17` `socialing_units` | 행 하나가 팀·초대·매칭 신청·상태를 겸하고 owner/partner 비대칭 | 팀/멤버십/매칭 신청 분리, 대칭 멤버십, 활성 팀 수 제약 | OD-02 활성 산정 | P1 | 동시 생성 경합 테스트로 4개 초과 불가 확인 |
| MT-02 | `202612150133_v15_team_onboarding.sql:8` `unique(first_member,second_member)` | 동일 구성원 쌍은 링크 1개만 | 중복 팀 허용 여부는 OD-02 미결정 — 허용 시 제약 제거+팀 ID 구분, 금지 시 유지 근거 명시 | OD-02 | P1 | 중복 팀 생성 시도 테스트 |
| MT-03 | `202612150133:23` `v15_team_one_pending_invite` | 발신자당 PENDING 초대 1개 | 복수 팀 형성 시도 병행 가능하도록 초대 묶음/시도 ID 단위 제한으로 교체 | OD-02 초대 규칙 | P1 | 병행 초대 2건 생성 테스트 |
| MT-04 | `202612150133:44-53` `v15_pair_linked`/`v15_team_eligible` | 쌍 링크 존재=팀 자격, 팀 수 제한 없음 | 최대 4 검사와 PASS 게이트(D-04)를 자격 판정에 포함 | D-03, D-04 | P0 | 5번째 팀 생성·미인증 매칭 신청 거부 테스트 |
| MT-05 | `202612170161_v172_preserve_friend_setup.sql:27-44` `v15_team_onboarding_view` 최종본, `v172_team_setup`(user PK, `161:2-3`) | 친구 목록+초대 목록에 `complete`(친구>0)·`setupFinished`라는 사용자 단수 완료 개념이 추가돼 온보딩 완료=팀 1개를 가정한다. 팀 목록 개념 없음 | 내 팀 목록(최대 4, 각 팀 상태·프로필·plan) 반환으로 확장하고, `v172_team_setup`/`complete`/`setupFinished` 단수 완료 개념을 제거하거나 유지 정책을 OD-02로 결정 | MT-01, OD-02 | P1 | 팀 4개 사용자 홈 조회 계약 테스트, 두 번째 팀 형성 후 완료 상태 테스트 |
| MT-06 | `202612160156_v172_friend_invite_lifecycle.sql:38-97` `v15_team_onboarding` | 수락 즉시 링크 생성, 선택 단계 없음 | 수락→선택 대기→선택 시 팀 생성 트랜잭션, 미선택자 처리 | OD-02 | P1 | 수락 후 미선택 상태·선택 경합 테스트 |
| MT-07 | `202612150134_v15_round_matching.sql:24-36` `v15_searches`/`v15_activity_choices` | 탐색·활동 선택이 unit+개인 선호(`socialing_preferences`)에 결합 | 팀 단위 조건(일정·활동·지역)만으로 재구성, 개인 조건 제거(D-01) | D-01 | P1 | 개인 조건 없이 후보 선정 재현 테스트 |
| MT-08 | `202612120109:22-31` `socialing_preferences` | 개인별 windows/formats/genders/budget가 매칭 입력 | Baseline에서 제외 또는 팀 조건으로 대체, 개인 조건은 연기(F-29) | D-01 | P2 | 계약에서 개인 조건 필드 부재 확인 |
| MT-09 | `202612150134:61` `v15_one_open_round` | unit당 열린 라운드 1개 (팀 단위로는 타당) | 유지하되 동일 사용자 포함 팀들의 동시 라운드 정책은 OD-01/02 미결정 | OD-01 | P1 | 같은 사용자의 두 팀 동시 신청 시나리오 테스트 |
| MT-10 | `202612150134:194` `v15_pair_fit`, `202612150134:63-82` `v15_candidates` | 후보 산정에서는 `not array[l.owner,l.partner] && array[r.owner,r.partner]`로 구성원 교집합이 이미 제외된다. 다만 테이블 제약·타 경로 보장은 없다 | 신설이 아니라 Baseline에서 교집합 제외를 보존하고 회귀 테스트로 고정한다 | 불변조건 4 | P1 | 교집합 팀 쌍이 후보에 나타나지 않음 검증 |
| MT-11 | `202612150134:84-` `v15_responses`, `202612150140:270-276` 제출 | 투표가 (round,unit,uid) 단위 — 개인 투표 구조 자체는 재사용 가능 | 매칭 ID 명시, 복수 팀 소속 사용자의 투표 분리 유지 | D-02 | P1 | 두 팀 소속 사용자가 각 팀에서 독립 투표 테스트 |
| MT-12 | `202612150140:286-292` `socialing('round_status')` | `limit 1`로 "내 현재 unit" 하나만 반환 | 팀 ID 인자 필수화, 팀별 상태 목록 반환 | MT-05 | P1 | 팀 2개 상태 동시 조회 테스트 |
| MT-13 | `202612160149_v17_preserve_rematch_status.sql:3-9` `socialing_view` 최종본(rematching 추가), `v15_round_view`는 `202612160146`에서 재정의 | 단일 unit 뷰, `teamFriend` 단수 | 팀 목록 뷰로 교체, 팀 프로필·plan 포함 | MT-01 | P2 | 계약 스키마 테스트 |
| MT-14 | `frontend/src/features/friend-groups/home-state.ts:10-52`(판정 로직), `frontend/src/features/social-profile/onboarding-sections.tsx:60` 온보딩 게이트(complete/setupFinished), `frontend/src/features/social-profile/FriendTeam.tsx` 발급 초대 로컬 저장 단수(issued/pending find) | 홈 상태·온보딩 게이트·발급 초대 저장이 unit/팀 단수 전제 | 팀 목록+선택된 팀 컨텍스트로 재설계 (Expo는 참조 동결, Swift 홈 신규 설계 근거) | D-03 | P1 | Swift 홈 상태 모델 테스트(팀 0~4개) |
| MT-15 | `frontend/src/features/socialing/api.ts:14` queryKey `[uid,'socialing']`, `:65` `[uid,'socialing-round']`, `setQueryData` 단수 교체(`:47-57`, `:78-84`); `frontend/src/features/friend-groups/api.ts:87` queryKey `[uid,rpc,action,body]` | 팀 단수 캐시이며 키에 팀 컨텍스트가 없다 | Swift/Web 계약에서 팀 ID를 키·인자로 명시, 계정 격리 유지 | D-11 | P2 | 팀 전환 시 타 팀 데이터 노출 없음 테스트 |
| MT-16 | `frontend/src/features/chat/useGroupChat.ts:64-79` | 채널 자체는 group 단위이나, 그 아래 `friend_group_queue` uid PK(MT-25)가 사용자당 그룹 1개만 표현하므로 복수 그룹 양립 판정은 MT-25 해소에 종속된다 | MT-25 해소 후 유지. 그룹 목록·읽지 않음 집계만 복수화 | MT-25 | P3 | 그룹 2개 동시 구독 테스트(MT-25 검증과 함께) |
| MT-17 | `202612150144_v16_group_notifications.sql:11-118` push jobs | 알림이 room/person 단위, 팀 식별 없음 | 페이로드에 팀/매칭 ID 포함, APNs 직접(D-12)으로 라우팅 | D-12 | P1 | 알림 탭 시 해당 팀/그룹으로 이동 검증 |
| MT-18 | `ios/Reel/Onboarding/OnboardingService.swift:59-105` | `chooseTeammate`/`saveTeam`/`savePlan`/`teammateProfile` 등 팀 식별자 없는 단수 계약 | 전 메서드에 teamID 도입, 팀 목록 조회 추가 | D-03 | P1 | 계약 매핑표 재검증 |
| MT-19 | `ios/Reel/Onboarding/OnboardingModel.swift:149,224,347-374`, `ios/Reel/OnboardingHost.swift:15,20,22,24` `AppStore` 단수 상태(inviter/pendingInvite/acceptedInvite/team), `ios/Reel/Team/TeamFlowView.swift:337` stage 파생 | inviter/teammate/team 단수 상태, 온보딩 종료=팀 1개 | 온보딩 후 팀 추가 형성 흐름(F-62)과 복수 팀 상태 모델 분리 | D-03 | P1 | 두 번째 팀 형성 여정 테스트 |
| MT-20 | `ios/Reel/Team/TeamFlowView.swift:12-46` `TeamProfile`/`TeamPlan` | 식별자 없는 값 타입 | teamID·버전·상태 포함, 팀별 편집 | MT-18 | P2 | 모델 단위 테스트 |
| MT-21 | `202612150136_v15_credit_ledger.sql:18-20`, `202612150137_v15_commitments.sql`, `v15_rematch_quote` 최종본 `202612160146`, `v15_rematches`(uid 기준), `202612150140` `start_team` 재신청 검사 | 크레딧·재탐색 제한/비용·재신청 제한·재고려 차단·크레딧 일일 획득 상한(`136:19`)이 모두 사용자 단위로 누적되고, 예치는 그룹/약속 단위다 | 유지 가능. 복수 팀 동시 약속 시 예치 중복·잔액 경합 규칙과, 한 팀의 재탐색·재신청·일일 상한 소진이 다른 팀의 비용·대기에 영향을 주는지(사용자 단위 제한의 팀 간 공유 여부)를 OD-01/OD-04로 결정해 명시 | D-08, OD-01, OD-04 | P1 | 동시 예치 2건 잔액 무결성 테스트, 한 팀 재탐색 후 다른 팀 비용 조회 테스트 |
| MT-22 | 약속·체크인 (`friend_commitment` RPC군, `commitment-api.ts:54-91`) | 약속 자체는 그룹 ID 단위이나, 그룹 연결이 `friend_group_queue` uid PK(MT-25)에 종속돼 복수 팀 양립 판정은 MT-25 해소에 종속된다 | MT-25 해소 후 유지. 일정 충돌 정책은 OD-01/02 미결정으로 명시 | MT-25, OD-01 | P2 | 충돌 약속 시나리오 결정 후 테스트 |
| MT-23 | RLS/권한 전반 (`socialing_units` 등 app_private + definer RPC) | owner/partner 열 기준 권한 | 멤버십 기준 권한으로 재설계, 팀 데이터 접근은 구성원만 | 불변조건 6 | P0 | 비구성원 접근 거부 테스트 전수 |
| MT-24 | 초대 링크·딥링크 (F-20/F-49, app-links) | 링크가 발신자 단위 | 형성 시도/팀 맥락 식별, 웹 랜딩에서 수락 재개 | D-09 | P2 | 링크 경유 가입→수락 여정 테스트 |
| MT-25 | `202612090079_friend_group_matching.sql:9-10` `friend_group_queue(uid primary key, …)`, `202612150134:389-393` `v15_create_match`의 `on conflict(uid) do update`, `friend_group_status(who)` 최종본(079:251, 이후 125·130 재정의), Expo `friend-groups/api.ts:93` 단수 조회, `socialing_available`(`202612120109:63-66`) | 사용자당 활성 매칭/그룹 1개만 표현 가능하고, 두 번째 매칭이 첫 그룹 연결을 조용히 덮어쓴다. 큐 상태가 IDLE이 아니면 매칭도 막힌다 | 멤버십을 (match/room, uid) 관계로 분리하거나, 동시 그룹 1개 제한을 OD-01 정책으로 명시하고 서버가 두 번째 그룹 개설을 거부한다(덮어쓰기 금지) | D-03, OD-01 | P0 | 같은 사용자의 두 팀이 연속 상호 선택될 때 첫 그룹 접근 유지 또는 명시적 거부 테스트 |
| MT-26 | `202612120109_socialing.sql:56-61` `socialing_open(who)`, 사용처 `202612150140:302` `start_team`(본인·상대 양쪽 검사), `202612150134:627`; `socialing('status')` 단수 반환(`109:181`, 140 status 폴백) | PENDING/ACCEPTED/WAITING unit이 하나라도 있으면 두 번째 팀 신청 자체가 거부되고, status는 `limit 1` 단수 반환이다 | 열린 신청 수 상한을 OD-01/02 정책(동시 매칭 허용 수)으로 교체하고, status는 team_id 인자 필수+목록 반환으로 바꾼다 | D-03, OD-01, OD-02 | P0 | 두 번째 팀 신청 허용/거부 정책 테스트, 팀 2개 status 동시 조회 테스트 |

위 MT-01~MT-26은 현재까지 확인된 주요 범위이며 전수라고 주장하지 않는다. MT-25·MT-26이 뒤늦게 발견된 만큼, Phase 2B 설계에서 DB/RPC/Edge·클라이언트 단수 가정을 다시 전수 점검해야 한다. 미결정(활성 팀 산정, 중복 팀, 동시 매칭 충돌 등)은 [01 §6](01_PRODUCT_SPEC.md)에 결정 시점과 함께 남겼다.

## 12. Phase 1.5 재평가 — Clean Baseline 전략 (D-06, 채택은 OD-23 미결정)

### 12.1 전략 비교와 권고

| 기준 | A. 기존 DB 유지 + 전진 마이그레이션 누적 | B. 유지 로직 추출 + 신규 Clean Baseline (신규 Supabase 환경) |
|---|---|---|
| 레거시 제거 | 제거가 운영 DB 파괴 변경이라 객체마다 안전성을 입증해야 한다. 제외 규모는 테이블 99/222(45%)·public RPC 48/129(37%) | 포함하지 않으면 끝난다. 입증 부담이 "지워도 안전한가"에서 "없어도 제품이 도는가"(격리 환경 테스트)로 바뀐다 |
| 비즈니스 로직 재사용 | 100% 그대로이나 재사용 단위가 169개 파일 재생 결과라 추적이 어렵고, D-03/D-04/D-08/D-12 의미 변경을 ALTER로 얹어야 한다 | 최종 유효 본문을 객체 단위로 선별한다(테이블 REUSE 59+ADAPT 49, RPC REUSE 36+ADAPT 27+REBUILD 2). 의미 변경을 초기 제약으로 표현할 수 있다 |
| 보안·무결성 회귀 위험 | 낮음. 단 anon RPC 11개 등 기존 부채도 승계 | 가장 큰 위험: 선별 누락 시 조용한 규칙 소실. 동등성 검증(§12.3)을 게이트로 삼지 않는 B는 채택 불가 |
| 개발·테스트·운영 복잡도 | 마이그레이션 169개 재생과 업그레이드 경로 테스트가 계속 필요. 환경 1개 | 베이스라인이 소수 파일로 축소되나 전환 기간 환경 2개(기존 동결 참조 + 신규)와 Auth/버킷/cron/Vault/Edge env 프로비저닝이 필요 |
| Swift·Web 계약 통합 비용 | `(action,jsonb)` 디스패처 62개와 은퇴 액션 wrapper까지 계약 표면에 남는다 | 계약 재명명·재범위화 기회. Swift 서버 호출이 0건이라 지금이 교체 비용 최소 시점이다 |

**권고: B(Clean Baseline)를 우선 전략으로 채택하되 조건부다. 단 이 권고는 채택 결정이 아니다.** 채택 여부, 아래 조건 ①~③의 충족 판정, 신규 Supabase 환경 프로비저닝 승인은 OD-23이며 Phase 2A 종료 전(2B 착수 전)에 결정하고 Phase 2B/2C를 차단한다. OD-23 게이트를 통과하기 전까지 이 절과 03·05의 Baseline 서술은 전부 "B 채택 시" 조건부이며, 조건이 빠지거나 채택되지 않으면 Strategy A(기존 DB 유지+전진 마이그레이션)로 회귀한다. 근거는 D-06으로 데이터 이관 비용이 소멸했고, 제외 규모가 크며, 의미 변경 재작업이 A에서도 불가피하고, Swift 계약이 아직 없다는 점이다. 조건: ① 동등성 검증(골든 시나리오+불변조건+grant/정책 인벤토리 대조)을 베이스라인 머지 게이트로 삼을 것, ② 기존 환경은 동결 참조로 유지하고 삭제/리셋은 별도 승인으로 분리할 것(D-06은 원격 DB 삭제 승인이 아니다), ③ UNKNOWN(AI·콘텐츠·메트릭) 처분을 동결 전에 결정하거나 "미포함+후속 전진 마이그레이션 추가 가능"을 명시할 것. 조건 충족 판정 주체는 owner이며 판정 시점은 OD-23 결정 시점이다. 조건이 빠지면 A로 회귀한다.

**기존 마이그레이션 169개를 단순 연결하거나 이름만 변경한 결과는 Clean Baseline이 아니다.** 객체 집합이 그대로라 레거시 테이블, `_before_*` 체인, 은퇴 액션 wrapper, Expo 토큰 정규식까지 전부 들어간다. Clean Baseline의 요건은 객체 단위 선별, 검토된 스쿼시 DDL(최종 유효 정의만, 기본 권한 잠금을 첫 파일에), 필요한 곳의 계약 재명명·재범위화, 의미 변경(D-03/D-04/D-08/D-12)의 초기 제약 반영이다.

**순서(B 채택 시)**: 신규 Baseline 구축(선별 목록 확정→스쿼시 DDL+참조 데이터+프로비저닝 체크리스트) → 격리 환경 검증(동등성·인벤토리 대조) → 클라이언트 전환(Swift 유지 기능 전부 구현·검증 D-07 + 웹 표면 D-09) → 기존 환경 폐기(별도 owner 승인). 기존 환경은 전환 완료까지 버그픽스 외 동결한다.

### 12.2 도메인별 재사용·재설계 분류

분류: `REUSE`=기존 로직·계약 재사용, `ADAPT`=기존 객체를 신규 요구사항에 맞게 수정, `NEW`=기존 객체가 없어 신설(ADAPT와 구분한다), `REBUILD`=구조적 불일치로 재설계, `EXCLUDE`=신규 Baseline에서 제외, `UNKNOWN`=의존성·제품 범위 확인 필요.

**수치는 잠정이다.** 아래 REUSE/ADAPT/EXCLUDE 객체 수는 객체별 목록이 이 문서에 없어 Phase 2A에서 객체 목록으로 검증하기 전까지 잠정이며, 검증 불가능한 정밀도로 인용하지 않는다. 특히 기존 객체 수정(ADAPT)과 신설(NEW, 예: 팀/멤버십 분리 테이블, 최대 4 상한 제약)이 현재 표에서는 ADAPT에 섞여 있어, Phase 2A 객체 목록에서 NEW를 분리해 재계산한다. 그 전까지 ADAPT 수치는 "ADAPT+NEW 잠정 합계"로 읽는다.

**app_private 함수 565개는 미분류다.** 개별 행이 없어 아래 표 수치에 포함되지 않았으며, "유지 객체의 의존성 폐쇄에 들면 REUSE/ADAPT, 아니면 EXCLUDE" 원칙만으로는 재사용 규모를 확정할 수 없다. Phase 2A에서 의존성 폐쇄를 기계 추출해 분류를 확정하기 전까지 재사용 규모 주장은 이 565개를 제외한 잠정값이다.

도메인 배정 규칙: 객체마다 하나의 주 도메인에만 배정하며, 배정 기준은 객체가 속한 제품 흐름(소유 도메인)이다. 예컨대 `socialing_units`처럼 팀·신청·상태를 겸하는 객체는 Invitation/Team에 배정하고 Matching/Group에서 중복 계산하지 않는다. 부록 C 테이블 222개와 부록 D public RPC 129개를 이 규칙으로 배정했다. 트리거 80개는 소속 테이블 분류를 상속하고(유지 35/제외 41/UNKNOWN 4), cron 18개는 유지·적응 11/제외 6/UNKNOWN 1이다. 디스패처(`app_command`/`app_query`/`socialing`)는 액션 단위 분류를 Phase 2A에서 별도 대조한다.

UNKNOWN 처분은 하나로 통일한다: UNKNOWN 객체는 동결 전에 OD로 처분을 결정하거나, "미포함+후속 전진 마이그레이션으로 추가 가능"을 객체별로 명시한 경우에만 미포함으로 동결한다. 같은 UNKNOWN 범주에 제외 확정과 유지 확정을 섞지 않는다.

| 도메인 | 테이블 | RPC | REUSE | ADAPT | REBUILD | EXCLUDE | UNKNOWN | 방향 |
|---|---:|---:|---:|---:|---:|---:|---:|---|
| Auth/Identity | 13 | 13 | 4/6 | 8/5 | – | 1/2 | – | D-04: 가입 허용 상태와 매칭 PASS 게이트 분리. 전화 OTP 6자리(D-05) |
| Profile/Privacy | 8 | 6 | 5/5 | 3/1 | – | – | – | REUSE. 개인 매칭 조건 객체는 만들지 않음(D-01) |
| Invitation/Team (Formation) | 7 | 3 | – | 5/3 | – | 2/– | – | D-03 핵심 변경: 단일 팀 가정 3곳(발신자당 PENDING 1개, `v172_team_setup` user PK, 수락=링크 생성) 재설계, 최대 4 상한 신설 |
| Matching/Group | 26 | 12 | 7/4 | 19/5 | – | –/3 | – | D-02 흐름 유지, 조건은 팀 단위(D-01), 상태는 팀 단위 키잉(D-03), 동일 사용자 포함 팀 쌍 후보 제외 |
| Chat/Media | 15 | 16 | 14/13 | – | – | 1/3 | – | REUSE. 버킷 3개 private와 Edge 경유 업로드 유지 |
| Credit/Commitment/Check-in | 22 | 11 | 11/5 | 6/– | – | 5/6 | – | D-08: 원장·예치·반환·몰수 REUSE, 결제 테이블·RPC·Edge·cron EXCLUDE |
| Notification | 11 | 13 | 2/– | 8/13 | – | 1/– | – | D-12: Expo 토큰 검증·`exp.host` 발송 교체, fence·큐·재시도 구조 재사용 |
| Safety/Moderation | 8 | 1* | 6/1 | – | – | 2/– | – | REUSE. 신고/차단은 디스패처 내부 액션이라 RPC 수에 드러나지 않음 |
| AI | 10 | 4 | – | – | – | – | 10/4 | OD-11 결정 전 동결 불가. 핵심 경로 의존이 없으면 미포함 후 추가 가능 |
| Web/Operations | 15 | 16 | 10/2 | – | –/2 | – | 5/12 | 디스패처 REBUILD 2. D-09 웹 계약은 유지 도메인 계약 공유 |
| Legacy | 87 | 34 | – | – | – | 87/34 | – | EXCLUDE. 단 웹 체험·AI 결정에 따라 일부 UNKNOWN 승격 가능 |
| **합계** | **222** | **129** | **59/36** | **49/27** | **0/2** | **99/48** | **15/16** | |

표기 `a/b`는 테이블/RPC 수다. 부록 C~F의 기존 KEEP/UNKNOWN 열은 감사 시점 분류이며, 위 재분류가 Phase 1.5 평가로 우선한다. 다만 부록 분류와 정반대인 객체가 다수 있어 대조표 없이는 어느 열이 왜 바뀌었는지 추적할 수 없으므로, 객체별 확정 목록과 부록 대조표는 Phase 2A 산출물이며 그 전까지 위 수치는 잠정이다. 이 절 전체는 OD-23 채택 시에만 유효하고, 미채택 시 Strategy A 기준으로 재평가한다.

### 12.3 보존 자산과 회귀 검증 계획

| 경계 | 보존할 것 | 검증 |
|---|---|---|
| RLS·권한 | 전 테이블 RLS on, 정책 없는 테이블 직접 접근 거부, 직접 grant는 invalidation용 컬럼 grant만, app_private 사용권 회수, default privileges 잠금을 베이스라인 첫 파일에 | 격리 환경에서 anon/authenticated 전 테이블 접근 시도 자동 검사, 정책/grant 인벤토리 대조 |
| SECURITY DEFINER | 전부 `search_path=''`, 명시 grant만 실행, anon grant는 승인 목록만, stranded 함수 미포함 | 함수 인벤토리(security/search_path/grants) 자동 추출·대조, anon 열거·남용 케이스 |
| 크레딧 원장 | `(owner,dedupe)` unique, `reversed` unique, 잔액 검사+잠금, 예치/반환/몰수 전이 | dedupe 재시도 1회 반영, 동시 차감 음수 불가, 원장 합계=잔액 |
| 투표·상호 선택·그룹 | 구성원별 투표, 팀 선택=2인 모두 제출·포함(`v15_unanimous`), 상호 선택=양 팀 전원 찬성, 경합 시 `v15_choose_pairs` 배정 쌍만 4인 그룹, 사진 비공개 | 골든 시나리오(한쪽 찬성/양쪽 찬성/거절/만료/재추천), 그룹 정원·멤버 일치, 비멤버 접근 거부 |
| 계정 격리·개인정보 | `auth.uid()` 본인 검사, 공개 범위, 연락처 digest, 위치 비노출, 차단 강제 | 타 계정 토큰 전수 거부, 초대 미리보기가 차단 관계 비노출 |
| 인증·연령 게이트 | PASS 전 매칭 진입 서버 거부(D-04), 6자리 OTP 제한(D-05), 연령 서버 판정, 계정 상태 전이 | 미인증 매칭 시도 거부, OTP 오입력 제한, 미성년 케이스, 클라이언트 플래그 우회 불가 |

기존 DB 통합 테스트 중 유효한 비즈니스 시나리오는 포팅한다: 그대로 포팅(`team-onboarding`, `v15-rounds`, `v15-commitments`, `friend-group-commitment`, `release-security` 계열, `social-privacy`, `v16-moments`, `v16-notifications`, `friend-groups`), 적응 포팅(`push-lifecycle` APNs 토큰, `social-groups` 결제 구간 제거, `pilot-providers` 본인인증만), 부정 테스트 전환(`legacy-api`/`legacy-catalog` — 제외 객체 부재 확인), 포팅 제외(결제·experience/lightning/recruitment/story 계열). 동등성 검증은 골든 시나리오(가입→프로필→초대→선택→팀 조건→PASS→후보 투표→상호 선택→그룹→채팅→동의→예치→체크인→반환/몰수; 이 순서는 PASS 전 Formation 허용 범위가 OD-03으로 결정되기 전까지 **가정**이며 현행 코드의 `active()` 강제 순서와 반대다), 불변조건 SQL 단언, 객체 인벤토리 대조, DDL 밖 설정(Auth OTP, 버킷, cron heartbeat, Vault, Edge env) 프로비저닝 체크리스트로 구성한다.

## 13. Phase 1.5 재평가 — 기술부채 판정 변경 요약

- **TD-001 해소**: PR #47 병합으로 main CI green(§1). T-001은 COMPLETE다.
- **TD-002 강등**: D-13으로 Branch Protection은 선택 사항이다. 어떤 Phase 게이트·의존성·인수 기준에도 넣지 않으며 T-002는 REMOVE다.
- **TD-006 강등**: D-10으로 bundle id 승계 의무가 없어 P0→P1. 엔타이틀먼트·서명은 프로비저닝 단계 과제다.
- **TD-008 재정의**: D-04로 연령 보증은 PASS가 담당하고 전화 자기신고 폴백(F-09)은 폐기됐다. 남은 부채는 PASS 게이트 서버 강제와 미성년 서버 기록이다.
- **TD-017/TD-021 확정**: D-12 APNs 직접으로 전환 방향이 확정됐고 Expo 릴레이 임시안은 없다.
- **TD-018 축소**: D-11 Bearer 확정, App Attest 제외. `pilot-payments`는 D-08로 계약 자체가 폐기돼 전환 대상에서 빠진다.
- **TD-023/TD-024/TD-030 전환**: D-06으로 전진 마이그레이션 청산이 아니라 baseline-EXCLUDE 판정 문제로 바뀌었다(§12.2, RM-36).
- **TD-034 재정의**: D-09로 최소 웹 표면이 아니라 유입·가입·체험 웹앱 전환 설계가 과제다.
- CI 추가 성능 최적화는 D-13으로 아키텍처 전환 완료까지 보류한다. 기존 CI 설계(fail-closed gate, 고위험 Full CI, Release 데모 배제)는 유지한다.


---

## 부록 A. `OnboardingService` 23메서드 전수 매핑

선언 `ios/Reel/Onboarding/OnboardingService.swift:40-108` (`@MainActor protocol`). 전 메서드 실서버 호출 없음. Demo는 sleep+고정값, Release는 async 19개 throw `.notConnected`, 동기 3개 nil, `deleteAccount` no-op. 백엔드 판정: 완전 일치 0 / 부분 대응 11 / 부재 12. 목표 계약은 [03 §4](03_TARGET_ARCHITECTURE.md) C-01~C-23.

| # | 메서드 (선언) | 도메인 | Demo | Release | 기존 백엔드 계약 |
|---|---|---|---|---|---|
| 1 | `signIn(with:) async throws -> Bool` `:43` | 인증 | 0.9s 후 UserDefaults provider 조회 `Demo:31-34` | throw `:113` | 부분: Supabase `signInWithIdToken` google `frontend/src/features/social-profile/oauth-native.ts:53`, apple `:77-79`. 기존가입 Bool·카카오 제외·세션 계약 없음 |
| 2 | `sendCode(to:) async throws` `:45` | 전화 OTP | 0.9s 성공 `Demo:36-38` | throw `:114` | 부재: OTP는 이메일뿐 `useOnboardingAuth.ts:61-66` |
| 3 | `checkCode(_:for:) async throws` `:47` | 전화 OTP | 4자리 통과, 0000만 wrongCode `Demo:41-44` | throw `:115` | 부재: 시도 제한/만료 계약 없음. Supabase SMS 최소 6자리와 4자리 UI 충돌 (`ios/README.md` 서버 절) |
| 4 | `verifyIdentity() async throws -> PassIdentity` `:49` | PASS 본인인증 | 24세/남성/01012345678 `Demo:46-49` | throw `:116` | 부분(mock): `mock_identity` `frontend/src/lib/app-contract.ts:42`, 호출 `onboarding-sections.tsx:166`. 실 PASS는 Edge `pilot-verification`+PortOne CONFIG_REQUIRED |
| 5 | `checkFace(_:) async throws` `:51` | 얼굴 검증 | 1.9s 성공 `Demo:51-53` | throw `:117` | 부분(mock): `mock_face{photo}` `app-contract.ts:47`. 실검증은 운영자 검토(`pilot_face_review`) — 자동 판정 계약 부재 |
| 6 | `member(forPhoneKey:) -> ReelMember?` `:53` 동기 | 연락처 회원 조회 | 번호 숫자합%3==0이면 고정 4명 중 1명 `Demo:56-67` | nil `:118` | 부재: 전화번호 회원 조회 계약 없음. 동기라 네트워크 실구현 불가. 열거(enumeration) 위험 — opt-in+해시+rate-limit 필요 (`ios/README.md`) |
| 7 | `sendInvites(to:[String]) async throws` `:59` | 초대 발송 | 누적·중복 제외 `Demo:69-75` | throw `:119` | 부분(의미 상이): `v15_team_onboarding` invite/accept/decline `social-profile/api.ts:24-38`는 링크 토큰 방식. 전화번호 SMS/Push 분기·3분 간격 계약 부재 |
| 8 | `inviter(token:nameHint:) -> OnboardingInviter?` `:61` 동기 | 초대 조회 | 토큰 무검증, 이름 hint/"지우" `Demo:78-80` | nil `:120` | 부분: `v15_team_invite_preview` `api.ts:48-60`은 상태/만료만 반환. 동기라 실구현 불가 |
| 9 | `makeAIPhotos(from:) async throws -> AIPhotoResult` `:63` | AI 사진 | CoreImage 색보정 3장+dropped 1 `Demo:188-231` | throw `:121` | 부재: AI 사진 생성/얼굴 동일성 계약 없음 |
| 10 | `interestPeople(for:) -> Int?` `:65` 동기 | 관심사 통계 | 해시 가짜 수 `Demo:82-90` | nil `:122` | 부재 |
| 11 | `saveProfile(_ model:) async throws` `:67` | 프로필 저장 | 2.6s, 저장 안 함 `Demo:93-95` | throw `:123` | 부분: `save_profile{nickname,gender,bio?,interests}`+위치 `app-contract.ts:48`. 선택정보·사진·AI여부·지역/GPS 분리 저장 부재. 전체 모델 전달 결합 |
| 12 | `register(_ model:) async throws -> OnboardingTeammate?` `:71` | 가입 확정 | provider 기록, nil `Demo:99-105` | throw `:124` | 부재: 원자적 가입 확정 RPC 없음. terms/mock_identity/mock_face/save_profile/set_location 분리 액션뿐 `app-contract.ts:41-48` |
| 13 | `nextAcceptance(excluding:) async throws -> String` `:78` | 초대 수락 대기 | 순서대로 3.5/3초 간격 반환, 소진 시 3600s 후 failed `Demo:108-120` | throw `:125` | 부분: `v15_team_onboarding status` 5초 폴링 `api.ts:27-32`이나 invite id/상태만. 다중 수락자 의미 없음 |
| 14 | `chooseTeammate(phone:) async throws -> OnboardingTeammate` `:81` | 팀원 선택 | 빈 이름 teammate `Demo:122-125` | throw `:126` | 부재: choose/select teammate 검색 0건 |
| 15 | `answerInvite(token:accept:) async throws` `:83` | 초대 응답 | 0.8s 성공 `Demo:127-129` | throw `:127` | 부분: accept/decline+token `api.ts:24,38`. 단 기존은 수락=연결, Swift는 수락 후 초대자 선택 대기 |
| 16 | `waitForInviterChoice(token:) async throws -> OnboardingTeammate` `:85` | 선택 대기 | 3.5s 후 빈 teammate `Demo:132-136` | throw `:128` | 부재 |
| 17 | `saveTeam(_:) async throws` `:87` | 팀 프로필 | 0.8s 성공 `Demo:138-140` | throw `:129` | 부재: 팀 이름·소개 저장소 없음 |
| 18 | `teammateDays() async throws -> Set<Date>` `:91` | 팀원 일정 | +1/2/5/8/9일 `Demo:143-151` | throw `:130` | 부재(정확): 일반 availability는 있으나 "팀원이 고른 날" 조회 없음 |
| 19 | `activityIdeas() async throws -> [TeamActivity]` `:95` | AI 활동 추천 | 고정 6개 `Demo:154-159` | throw `:131` | 부재: 두 사람 기반 AI 추천 계약 없음 |
| 20 | `savePlan(_:) async throws` `:99` | 팀 plan/매칭 신청 | 1.0s 성공 `Demo:161-163` | throw `:132` | 부분(의미 상이): `socialing` start_team/confirm/revise `socialing/api.ts:45-49`, `socialing_plan`은 매칭 후 계획용. Swift의 날/활동/장소 신청과 불일치 |
| 21 | `expectedMatchWait() async throws -> TimeInterval?` `:102` | 대기 추정 | 2일 고정 `Demo:166-169` | throw `:133` | 부분(상이): rematch waitHours `socialing/contract.ts:103`는 재추천 대기. 매칭 ETA 부재 |
| 22 | `teammateProfile() async throws -> ProfileCardInfo` `:105` | 팀원 프로필 | 고정값 `Demo:172-176` | throw `:134` | 부재 |
| 23 | `deleteAccount()` `:107` 동기 void | 계정 삭제 | UserDefaults 키 삭제 `Demo:178-180` | no-op `:135` | 부분: `delete_request` `app-contract.ts:43`, `SettingsScreen.tsx:96`. 동기·무오류라 확인/유예/Apple revoke 표현 불가 |

## 부록 B. Expo 라우트 전수 (레이아웃 2 + 라우트 67)

방법: nav 리터럴 252건 + 루트 레이아웃 가드 + `app-links.json` 9경로 + 푸시 허용목록 대조. 파일 경로는 `frontend/src/app/` + URL 대응(탭은 `(tabs)/` 하위).

| URL | 목적 | 가드 | 인바운드 (nav 리터럴 수, 첫 사이트) |
|---|---|---|---|
| `—` | 탭 레이아웃+가드 | 레이아웃 | 0 탭 표시 |
| `/activities` | 숨김 탭: 공개 활동 카탈로그 또는 공동참여(JointExperience) | 탭 가드 | 22, `frontend/src/app/discover-search.tsx:12` 숨김 탭(href:null), 링크로 진입 |
| `/` | 홈(친구그룹 홈) FriendGroupHome | 탭 가드 | 0 탭; `/` 리터럴은 nav 추출 제외(홈 복귀 다수) |
| `/me` | 프로필 ProfileScreen | 탭 가드 | 3, `frontend/src/app/_layout.tsx:120` 탭 표시 |
| `/social` | 채팅 목록+공동참여 요청, section=notices→알림 리다이렉트 | 탭 가드 | 15, `frontend/src/app/conversations.tsx:4` 탭 표시 |
| `—` | 루트 Stack+가드+푸시/개인정보 채널 | 레이아웃 | 0 — |
| `/activity-conversation/[id]` | 활동/개인 대화 | active | 2, `frontend/src/features/activity-connections/api.ts:171` ; app-links 네이티브 링크 |
| `/activity-history` | 활동 이력 MeetingsScreen(history) | active | 3, `frontend/src/app/meetings.tsx:5` |
| `/activity-region` | 활동지역 설정 | active | 4, `frontend/src/features/social-profile/ProfileManagement.tsx:32` |
| `/activity-search` | 구버전→discover-search 리다이렉트 체인 | active | 0 **인바운드 리터럴 0** |
| `/activity/[id]` | 활동 상세 ActivityDetail | active | 2, `frontend/src/features/chat/ChatMessageItem.tsx:84` |
| `/auth-callback` | OAuth PKCE 콜백 OAuthCallback | 공개 | 3, `frontend/src/features/social-profile/oauth.ts:71` ; app-links 네이티브 링크 |
| `/availability` | 가능 시간 Availability | active | 1, `frontend/src/features/chat/GroupDetailSections.tsx:100` |
| `/benefit-redemption` | 장소 혜택 Benefits | active | 1, `frontend/src/features/social-profile/PilotOperations.tsx:58` |
| `/checkin` | GPS 체크인(모달) | active·모달 | 2, `frontend/src/features/meetings/MeetingDetail.tsx:111` |
| `/connections` | 구버전→/friends | active | 3, `frontend/src/app/groups.tsx:26` |
| `/content-admin` | 콘텐츠 운영(웹 전용 안내+권한) | active | 1, `frontend/src/features/social-profile/PilotOperations.tsx:52` |
| `/conversations` | 구버전→/social | active | 1, `frontend/src/features/notifications/NotificationsScreen.tsx:19` |
| `/direct-proposal` | 1:1 직접 제안 DirectProposal | active | 1, `frontend/src/features/people-discovery/People.tsx:160` |
| `/discover-search` | 구버전 검색→/activities 또는 /experiences | 공개 | 0 **인바운드 리터럴 0** |
| `/discover` | 구버전→discover-search | 공개 | 0 **인바운드 리터럴 0** |
| `/dispute` | 보증금 이의제기 폼 | active | 2, `frontend/src/features/meetings/MeetingDetail.tsx:116` |
| `/experience-operations/[id]` | 공급자 프로그램 운영 상세 | active | 1, `frontend/src/features/experience-programs/contract.ts:74` |
| `/experience-operations` | 공급자 프로그램 운영 목록 | active | 5, `frontend/src/features/experience-programs/ActivityDemand.tsx:108` |
| `/experience-partners` | 공급자 신청/목록 Partners | active | 1, `frontend/src/features/experience-programs/ProgramCatalog.tsx:35` |
| `/experience-session/[id]` | 프로그램 회차 후속 PostExperience | active | 1, `frontend/src/features/experience-programs/ProgramDetailSections.tsx:123` |
| `/experiences/[id]` | 공개 프로그램 상세 | 공개 | 3, `frontend/src/features/experience-programs/contract.ts:75` |
| `/experiences` | 공개 프로그램 카탈로그(비회원 가능) | 공개 | 5, `frontend/src/app/discover-search.tsx:12` |
| `/friend-invites` | 초대 목록(+번개 목록) | active | 4, `frontend/src/app/groups.tsx:17` |
| `/friend-points` | 크레딧 잔액/원장 PointWallet | **미선언** | 1, `frontend/src/features/social-profile/ProfileScreen.tsx:70` |
| `/friend-team-invite/[token]` | 친구 팀 초대 수락 FriendTeam | 공개 | 2, `frontend/src/features/social-profile/onboarding-destination.ts:26` ; app-links 네이티브 링크 |
| `/friends` | 내 친구 FriendsTab | active | 2, `frontend/src/app/connections.tsx:4` |
| `/group-activity/[id]` | 그룹 약속 상세 GroupActivityDetail | active | 10, `frontend/src/app/my-group.tsx:12` ; app-links 네이티브 링크 |
| `/group-applications` | 그룹 가입 신청 Applications | active | 3, `frontend/src/app/groups.tsx:20` |
| `/group-appointment/[id]` | 그룹 약속 조율 GroupAppointment | active | 6, `frontend/src/app/my-group.tsx:21` |
| `/group-recruitment-settings/[id]` | 모집 관리 Manage | active | 2, `frontend/src/features/groups/ChatGroupSettings.tsx:96` |
| `/group-recruitment/[id]` | 모집 상세 Detail | active | 0 **인바운드 리터럴 0** |
| `/group/[id]` | 그룹 채팅 GroupDetail | active | 11, `frontend/src/app/groups.tsx:34` ; app-links 네이티브 링크 |
| `/groups` | 내 그룹 목록 | active | 4, `frontend/src/features/groups/ChatGroupSettings.tsx:135` |
| `/joint-experience` | 구버전→/activities(공동참여 파라미터 유지) | active | 0 **인바운드 리터럴 0** |
| `/joint-requests` | 구버전→/social?section=requests | active | 1, `frontend/src/features/notifications/NotificationsScreen.tsx:18` |
| `/lightning/[id]` | 번개약속 상세 | active | 2, `frontend/src/features/lightning-meetings/LightningList.tsx:14` |
| `/market-admin` | v7 market 운영 MarketAdmin | active | 2, `frontend/src/features/social-profile/PilotOperations.tsx:53` |
| `/meeting-proposal/[id]` | 2인 제안 상세(+약속 확정) | active | 3, `frontend/src/app/payment-return.tsx:42` |
| `/meeting/[id]` | 약속 상세 MeetingDetail | active | 6, `frontend/src/features/chat/GroupDetailSections.tsx:101` |
| `/meetings` | 구버전→/my-applications 또는 /activity-history | active | 3, `frontend/src/app/friend-invites.tsx:22` |
| `/moderation` | 운영 검토(신고/이의/미인증) | admin | 3, `frontend/src/features/experience-programs/ProgramRoster.tsx:45` |
| `/my-applications` | 신청 상황 MeetingsScreen | active | 3, `frontend/src/app/meetings.tsx:5` |
| `/my-group` | 구버전 그룹 주소→조율/상세/홈 분기 | active | 10, `frontend/src/features/chat/FriendChatHeader.tsx:30` ; app-links 네이티브 링크 |
| `/notifications` | 알림함+프로그램 공지 | active | 6, `frontend/src/app/(tabs)/social.tsx:7` ; app-links 네이티브 링크 |
| `/onboarding` | 가입/온보딩(모달) OnboardingScreen | 공개·모달 | 18, `frontend/src/app/(tabs)/_layout.tsx:27` ; app-links 네이티브 링크 |
| `/payment-return` | PortOne 결제 복귀/상태 확인 | 공개 | 1, `frontend/src/lib/pilot-payment.ts:64` ; app-links 네이티브 링크 |
| `/payment` | 보증금 결제(모달) Payment | active·모달 | 1, `frontend/src/features/meetings/MeetingDetail.tsx:107` |
| `/people-settings` | 탐색 설정 PeopleSettings | active | 1, `frontend/src/features/people-discovery/People.tsx:70` |
| `/people` | 사람 탐색 People | active | 1, `frontend/src/features/people-discovery/api.ts:26` |
| `/photo-change` | 사진 변경/재인증 | active | 2, `frontend/src/features/social-profile/ProfileManagement.tsx:31` |
| `/pilot-operations` | 파일럿 운영 콘솔 | pilot | 1, `frontend/src/features/social-profile/ProfileScreen.tsx:85` |
| `/profile-edit` | 프로필 수정 | active | 6, `frontend/src/features/friend-groups/IntroDeck.tsx:21` |
| `/profile/[id]` | 타인 프로필+차단/신고 | active | 2, `frontend/src/features/groups/InviteCard.tsx:56` |
| `/propose` | 약속 제안(모달) ProposeScreen | active·모달 | 3, `frontend/src/features/chat/ChatMessageItem.tsx:86` |
| `/reel-preview` | 가입 전 둘러보기(예시 2:2) | 공개 | 1, `frontend/src/features/socialing/SocialingInvite.tsx:35` |
| `/report` | 신고 폼 | active | 7, `frontend/src/app/profile/[id].tsx:29` |
| `/settings` | 설정(섹션 파라미터, 구버전 section 매핑 포함) | active | 24, `frontend/src/features/experience-programs/ProgramDetailSections.tsx:227` |
| `/social-action` | 호감 메시지 작성(적격 상대 선택) | active | 0 **인바운드 리터럴 0** |
| `/socialing-group/[id]` | 소셜링 그룹 SocialingGroup | active | 1, `frontend/src/features/chat/GroupDetailSections.tsx:128` |
| `/socialing-invite/[token]` | 소셜링 초대 SocialingInvite | 공개 | 2, `frontend/src/features/social-profile/onboarding-destination.ts:28` |
| `/socialing-welcome` | 미로그인 첫 화면(로그인/가입/둘러보기) | 공개 | 3, `frontend/src/app/(tabs)/_layout.tsx:25` |
| `/socialing` | 팀 소셜링 신청/라운드 SocialingScreen | active | 11, `frontend/src/features/friend-groups/TeamOffer.tsx:59` |
| `/story` | 내 스토리 조회/삭제(작성 없음) | active | 1, `frontend/src/app/story.tsx:39` |

## 부록 C~F. Supabase 최종 유효 객체 전수

아래 표는 마이그레이션 169개 정적 재생 결과다(방법·한계는 §5.2). 운영 DB 적용 상태 주장이 아니다.

### 부록 C. 테이블 222개

| Table | RLS | Policies | Direct grants (anon/auth) | Created | Class |
|---|---|---|---|---|---|
| `app_private.activities` | on | — | — | 202612020010_experience_catalog.sql:120 | UNKNOWN |
| `app_private.activity_contact_preferences` | on | — | — | 202612080062_activity_connections.sql:2 | KEEP |
| `app_private.activity_conversation_posts` | on | — | — | 202612080062_activity_connections.sql:30 | KEEP |
| `app_private.activity_introductions` | on | — | — | 202612080062_activity_connections.sql:14 | KEEP |
| `app_private.activity_report_evidence` | on | — | — | 202612080062_activity_connections.sql:48 | KEEP |
| `app_private.activity_saved_people` | on | — | — | 202612080062_activity_connections.sql:6 | KEEP |
| `app_private.activity_saves` | on | — | — | 202612020010_experience_catalog.sql:170 | UNKNOWN |
| `app_private.activity_shortcuts` | on | — | — | 202612050035_situation_home.sql:4 | KEEP |
| `app_private.activity_start_reminders` | on | — | — | 202612090076_activity_start_reminders.sql:1 | KEEP |
| `app_private.admins` | on | — | — | 202612020001_schema.sql:180 | KEEP |
| `app_private.availability_windows` | on | — | — | 202612020011_group_experiences.sql:1 | KEEP |
| `app_private.checkin_challenges` | on | — | — | 202612020007_meeting_workflow.sql:55 | KEEP |
| `app_private.contact_blocks` | on | — | — | 202612050025_discovery_privacy.sql:14 | KEEP |
| `app_private.contact_secret` | on | — | — | 202612050025_discovery_privacy.sql:3 | KEEP |
| `app_private.content_audit` | on | — | — | 202612020013_experience_operations.sql:4 | UNKNOWN |
| `app_private.content_jobs` | on | — | — | 202612020013_experience_operations.sql:13 | UNKNOWN |
| `app_private.content_operators` | on | — | — | 202612020013_experience_operations.sql:1 | UNKNOWN |
| `app_private.content_reports` | on | — | — | 202612020010_experience_catalog.sql:390 | UNKNOWN |
| `app_private.content_sources` | on | — | — | 202612020010_experience_catalog.sql:107 | UNKNOWN |
| `app_private.deposit_consents` | on | — | — | 202612020010_experience_catalog.sql:2 | KEEP |
| `app_private.discovery_preview_consent` | on | — | — | 202612080054_scoped_people_search.sql:2 | KEEP |
| `app_private.experience_attendance` | on | — | — | 202612080047_experience_programs.sql:81 | UNKNOWN |
| `app_private.experience_choices` | on | — | — | 202612080047_experience_programs.sql:92 | UNKNOWN |
| `app_private.experience_cohorts` | on | — | — | 202612080047_experience_programs.sql:20 | UNKNOWN |
| `app_private.experience_detail_daily` | on | — | — | 202612080061_product_acquisition.sql:2 | UNKNOWN |
| `app_private.experience_events` | on | — | — | 202612080047_experience_programs.sql:129 | UNKNOWN |
| `app_private.experience_feedback` | on | — | — | 202612080047_experience_programs.sql:114 | UNKNOWN |
| `app_private.experience_finance` | on | — | — | 202612080047_experience_programs.sql:68 | UNKNOWN |
| `app_private.experience_flags` | on | — | — | 202612020010_experience_catalog.sql:96 | UNKNOWN |
| `app_private.experience_followup_preferences` | on | — | — | 202612080047_experience_programs.sql:100 | UNKNOWN |
| `app_private.experience_members` | on | — | — | 202612080047_experience_programs.sql:53 | UNKNOWN |
| `app_private.experience_notices` | on | — | — | 202612020011_group_experiences.sql:59 | UNKNOWN |
| `app_private.experience_preferences` | on | — | — | 202612020011_group_experiences.sql:46 | UNKNOWN |
| `app_private.experience_programs` | on | — | — | 202612080047_experience_programs.sql:2 | UNKNOWN |
| `app_private.experience_quality` | on | — | — | 202612090067_experience_connections.sql:20 | UNKNOWN |
| `app_private.experience_sessions` | on | — | — | 202612080047_experience_programs.sql:43 | UNKNOWN |
| `app_private.experience_shared_entries` | on | — | — | 202612080061_product_acquisition.sql:15 | UNKNOWN |
| `app_private.experience_wish_conditions` | on | — | — | 202612090068_activity_demand.sql:2 | UNKNOWN |
| `app_private.experience_wish_queue` | on | — | — | 202612080060_wish_alerts_and_repeat.sql:1 | UNKNOWN |
| `app_private.experience_wishes` | on | — | — | 202612080047_experience_programs.sql:122 | UNKNOWN |
| `app_private.first_discovery_searches` | on | — | — | 202612080061_product_acquisition.sql:10 | KEEP |
| `app_private.friend_conversation_policy` | on | — | — | 202612110107_v123_group_conversation.sql:2 | KEEP |
| `app_private.friend_conversation_prompt_views` | on | — | — | 202612110107_v123_group_conversation.sql:24 | KEEP |
| `app_private.friend_conversation_prompts` | on | — | — | 202612110107_v123_group_conversation.sql:14 | KEEP |
| `app_private.friend_conversation_sends` | on | — | — | 202612110107_v123_group_conversation.sql:35 | KEEP |
| `app_private.friend_engagement_agreements` | on | — | — | 202612110105_group_engagement.sql:55 | KEEP |
| `app_private.friend_engagement_extensions` | on | — | — | 202612110105_group_engagement.sql:47 | KEEP |
| `app_private.friend_engagement_policy` | on | — | — | 202612110105_group_engagement.sql:2 | KEEP |
| `app_private.friend_group_activities` | on | — | — | 202612090080_friend_group_points.sql:1 | KEEP |
| `app_private.friend_group_ballots` | on | — | — | 202612090080_friend_group_points.sql:18 | KEEP |
| `app_private.friend_group_engagement` | on | — | — | 202612110105_group_engagement.sql:23 | KEEP |
| `app_private.friend_group_identity` | on | — | — | 202612110105_group_engagement.sql:15 | KEEP |
| `app_private.friend_group_matches` | on | — | — | 202612090079_friend_group_matching.sql:2 | KEEP |
| `app_private.friend_group_offers` | on | — | — | 202612090079_friend_group_matching.sql:32 | KEEP |
| `app_private.friend_group_program_selections` | on | — | — | 202612090080_friend_group_points.sql:39 | KEEP |
| `app_private.friend_group_programs` | on | — | — | 202612090080_friend_group_points.sql:31 | KEEP |
| `app_private.friend_group_queue` | on | — | — | 202612090079_friend_group_matching.sql:9 | KEEP |
| `app_private.friend_group_wishes` | on | — | — | 202612090081_friend_group_activities.sql:118 | KEEP |
| `app_private.friend_points` | on | — | — | 202612090080_friend_group_points.sql:63 | KEEP |
| `app_private.group_activities` | on | — | — | 202612020010_experience_catalog.sql:179 | UNKNOWN |
| `app_private.group_join_applications` | on | — | — | 202612050036_group_recruitment.sql:28 | KEEP |
| `app_private.group_memories` | on | — | — | 202612020011_group_experiences.sql:11 | KEEP |
| `app_private.group_plan_roles` | on | — | — | 202612020011_group_experiences.sql:39 | KEEP |
| `app_private.group_quests` | on | — | — | 202612020011_group_experiences.sql:31 | KEEP |
| `app_private.group_recruitment_consent` | on | — | — | 202612050036_group_recruitment.sql:20 | KEEP |
| `app_private.group_recruitment_settings` | on | — | — | 202612050036_group_recruitment.sql:8 | KEEP |
| `app_private.group_route_requests` | on | — | — | 202612040021_group_preflight.sql:1 | KEEP |
| `app_private.intent_activities` | on | — | — | 202612050031_intent_catalog.sql:12 | UNKNOWN |
| `app_private.intent_activity_aliases` | on | — | — | 202612050031_intent_catalog.sql:21 | UNKNOWN |
| `app_private.intent_activity_relationships` | on | — | — | 202612050031_intent_catalog.sql:30 | UNKNOWN |
| `app_private.intent_categories` | on | — | — | 202612050031_intent_catalog.sql:6 | UNKNOWN |
| `app_private.intent_group_plans` | on | — | — | 202612050034_intent_groups.sql:1 | UNKNOWN |
| `app_private.intent_policies` | on | — | — | 202612050032_universal_intents.sql:1 | UNKNOWN |
| `app_private.intent_presets` | on | — | — | 202612050031_intent_catalog.sql:38 | UNKNOWN |
| `app_private.joint_experience_requests` | on | — | — | 202612080055_joint_experiences.sql:1 | KEEP |
| `app_private.kakao_transit_budget` | on | — | — | 202612040018_kakao_transit.sql:16 | KEEP |
| `app_private.kakao_transit_consent` | on | — | — | 202612040018_kakao_transit.sql:10 | KEEP |
| `app_private.legacy_group_invites` | on | — | — | 202612040018_kakao_transit.sql:59 | UNKNOWN |
| `app_private.lifestyle_fields` | on | — | — | 202612050026_social_profiles.sql:1 | KEEP |
| `app_private.lightning_attendance` | on | — | — | 202612040017_lightning_meetings.sql:46 | UNKNOWN |
| `app_private.lightning_invitations` | on | — | — | 202612040017_lightning_meetings.sql:37 | UNKNOWN |
| `app_private.lightning_meetings` | on | — | — | 202612040017_lightning_meetings.sql:16 | UNKNOWN |
| `app_private.lightning_notices` | on | — | — | 202612040017_lightning_meetings.sql:53 | UNKNOWN |
| `app_private.lightning_venues` | on | — | — | 202612040017_lightning_meetings.sql:1 | UNKNOWN |
| `app_private.local_fixture_authorization` | on | — | — | 202612020009_discovery_runtime.sql:2 | KEEP |
| `app_private.meeting_activities` | on | — | — | 202612020010_experience_catalog.sql:187 | UNKNOWN |
| `app_private.meeting_followups` | on | — | — | 202612020011_group_experiences.sql:18 | KEEP |
| `app_private.memory_photo_reports` | on | — | — | 202612020015_memory_photos.sql:14 | KEEP |
| `app_private.memory_photos` | on | — | — | 202612020015_memory_photos.sql:6 | KEEP |
| `app_private.partner_acquisitions` | on | — | — | 202612080056_partner_business.sql:11 | UNKNOWN |
| `app_private.partner_business_events` | on | — | — | 202612080056_partner_business.sql:24 | UNKNOWN |
| `app_private.partner_fee_terms` | on | — | — | 202612080056_partner_business.sql:2 | UNKNOWN |
| `app_private.pilot_ai_budget` | on | — | — | 202612100102_v121_ai_budget.sql:2 | KEEP |
| `app_private.pilot_worker_health` | on | — | — | 202612100100_v121_observability.sql:2 | KEEP |
| `app_private.pod_assignment_events` | on | — | — | 202612090066_social_pods.sql:34 | UNKNOWN |
| `app_private.pod_participation` | on | — | — | 202612090066_social_pods.sql:10 | UNKNOWN |
| `app_private.pod_preferences` | on | — | — | 202612090066_social_pods.sql:24 | UNKNOWN |
| `app_private.program_exchange_plans` | on | — | — | 202612090086_program_exchange_plan.sql:2 | KEEP |
| `app_private.push_deliveries` | on | — | — | 202612170170_v173_push_delivery.sql:23 | KEEP |
| `app_private.push_installations` | on | — | — | 202612170172_v173_push_installations.sql:3 | KEEP |
| `app_private.push_preferences` | on | — | — | 202612170170_v173_push_delivery.sql:15 | KEEP |
| `app_private.quest_templates` | on | — | — | 202612020011_group_experiences.sql:25 | KEEP |
| `app_private.rate_limits` | on | — | — | 202612020001_schema.sql:176 | KEEP |
| `app_private.recall_consent` | on | — | — | 202612090067_experience_connections.sql:1 | KEEP |
| `app_private.recall_interests` | on | — | — | 202612090067_experience_connections.sql:7 | KEEP |
| `app_private.recruitment_prior_confirmed` | on | — | — | 202612050037_recruitment_group_history.sql:3 | KEEP |
| `app_private.route_leases` | on | — | — | 202612020002_identity_discovery.sql:209 | KEEP |
| `app_private.runtime` | on | — | — | 202612020001_schema.sql:7 | KEEP |
| `app_private.saved_experience` | on | — | — | 202612090073_saved_experiences.sql:5 | UNKNOWN |
| `app_private.social_engagement_observations` | on | — | — | 202612110108_v123_engagement_metrics.sql:8 | KEEP |
| `app_private.social_pods` | on | — | — | 202612090066_social_pods.sql:1 | UNKNOWN |
| `app_private.social_stories` | on | — | — | 202612050027_social_stories.sql:1 | UNKNOWN |
| `app_private.socialing_benefit_claims` | on | — | — | 202612120111_socialing_benefits.sql:23 | UNKNOWN |
| `app_private.socialing_benefits` | on | — | — | 202612120111_socialing_benefits.sql:2 | UNKNOWN |
| `app_private.socialing_credit_offers` | on | — | — | 202612140131_experience_credits.sql:2 | UNKNOWN |
| `app_private.socialing_credit_uses` | on | — | — | 202612140131_experience_credits.sql:14 | UNKNOWN |
| `app_private.socialing_feedback` | on | — | — | 202612140132_experience_pilot_metrics.sql:2 | UNKNOWN |
| `app_private.socialing_followup_availability` | on | — | — | 202612140128_experience_socialing_plans.sql:18 | UNKNOWN |
| `app_private.socialing_matches` | on | — | — | 202612120109_socialing.sql:33 | UNKNOWN |
| `app_private.socialing_partner_messages` | on | — | — | 202612130114_socialing_partner_review.sql:70 | UNKNOWN |
| `app_private.socialing_preferences` | on | — | — | 202612120109_socialing.sql:22 | UNKNOWN |
| `app_private.socialing_shares` | on | — | — | 202612120112_socialing_shares.sql:2 | UNKNOWN |
| `app_private.socialing_team_acceptances` | on | — | — | 202612130114_socialing_partner_review.sql:7 | UNKNOWN |
| `app_private.socialing_units` | on | — | — | 202612120109_socialing.sql:2 | UNKNOWN |
| `app_private.socialing_venue_hours` | on | — | — | 202612140128_experience_socialing_plans.sql:2 | UNKNOWN |
| `app_private.story_report_evidence` | on | — | — | 202612050027_social_stories.sql:12 | UNKNOWN |
| `app_private.user_intent_activities` | on | — | — | 202612050032_universal_intents.sql:47 | UNKNOWN |
| `app_private.user_intents` | on | — | — | 202612050032_universal_intents.sql:11 | UNKNOWN |
| `app_private.v12_apple_accounts` | on | — | — | 202612100096_v12_pilot_operations.sql:19 | KEEP |
| `app_private.v12_apple_events` | on | — | — | 202612100096_v12_pilot_operations.sql:15 | KEEP |
| `app_private.v12_email_preferences` | on | — | — | 202612100096_v12_pilot_operations.sql:1 | KEEP |
| `app_private.v12_face_submissions` | on | — | — | 202612100095_v12_verification.sql:13 | KEEP |
| `app_private.v12_face_uploads` | on | — | — | 202612100095_v12_verification.sql:21 | KEEP |
| `app_private.v12_identity_attempts` | on | — | — | 202612100095_v12_verification.sql:1 | KEEP |
| `app_private.v12_manual_deliveries` | on | — | — | 202612100096_v12_pilot_operations.sql:5 | KEEP |
| `app_private.v12_payments` | on | — | — | 202612100093_pilot_payment_ledger.sql:31 | KEEP |
| `app_private.v12_phone_change_windows` | on | — | — | 202612100095_v12_verification.sql:9 | KEEP |
| `app_private.v12_photo_cleanup` | on | — | — | 202612100095_v12_verification.sql:26 | KEEP |
| `app_private.v12_pilot_members` | on | — | — | 202612100092_v12_pilot_controls.sql:25 | KEEP |
| `app_private.v12_policy_acceptances` | on | — | — | 202612100092_v12_pilot_controls.sql:19 | KEEP |
| `app_private.v12_reminders` | on | — | — | 202612100096_v12_pilot_operations.sql:35 | KEEP |
| `app_private.v12_settings` | on | — | — | 202612100092_v12_pilot_controls.sql:6 | KEEP |
| `app_private.v15_activity_choices` | on | — | — | 202612150134_v15_round_matching.sql:30 | KEEP |
| `app_private.v15_album` | on | — | — | 202612150138_v15_relationship_milestones.sql:136 | KEEP |
| `app_private.v15_cancel_agreements` | on | — | — | 202612150137_v15_commitments.sql:23 | KEEP |
| `app_private.v15_candidates` | on | — | — | 202612150134_v15_round_matching.sql:65 | KEEP |
| `app_private.v15_credit_policy` | on | — | — | 202612150136_v15_credit_ledger.sql:10 | KEEP |
| `app_private.v15_escrow` | on | — | — | 202612150137_v15_commitments.sql:1 | KEEP |
| `app_private.v15_matching_policy` | on | — | — | 202612150134_v15_round_matching.sql:2 | KEEP |
| `app_private.v15_memories` | on | — | — | 202612150138_v15_relationship_milestones.sql:122 | KEEP |
| `app_private.v15_photo_consents` | on | — | — | 202612150138_v15_relationship_milestones.sql:131 | KEEP |
| `app_private.v15_rematches` | on | — | — | 202612150134_v15_round_matching.sql:95 | KEEP |
| `app_private.v15_responses` | on | — | — | 202612150134_v15_round_matching.sql:85 | KEEP |
| `app_private.v15_round_observations` | on | — | — | 202612150134_v15_round_matching.sql:46 | KEEP |
| `app_private.v15_round_teams` | on | — | — | 202612150134_v15_round_matching.sql:53 | KEEP |
| `app_private.v15_rounds` | on | — | — | 202612150134_v15_round_matching.sql:39 | KEEP |
| `app_private.v15_searches` | on | — | — | 202612150134_v15_round_matching.sql:24 | KEEP |
| `app_private.v15_team_onboarding_invites` | on | — | — | 202612150133_v15_team_onboarding.sql:13 | KEEP |
| `app_private.v15_team_onboarding_links` | on | — | — | 202612150133_v15_team_onboarding.sql:2 | KEEP |
| `app_private.v16_departure_counts` | on | — | — | 202612150143_v16_pilot_funnel.sql:7 | KEEP |
| `app_private.v16_group_notification_preferences` | on | — | — | 202612150144_v16_group_notifications.sql:2 | KEEP |
| `app_private.v16_group_push_events` | on | — | — | 202612150144_v16_group_notifications.sql:25 | KEEP |
| `app_private.v16_group_push_jobs` | on | — | — | 202612150144_v16_group_notifications.sql:11 | KEEP |
| `app_private.v16_moment_policy` | on | — | — | 202612150141_v16_group_moments.sql:5 | KEEP |
| `app_private.v16_moment_reactions` | on | — | — | 202612150141_v16_group_moments.sql:27 | KEEP |
| `app_private.v16_moments` | on | — | — | 202612150141_v16_group_moments.sql:10 | KEEP |
| `app_private.v16_signup_sources` | on | — | — | 202612150143_v16_pilot_funnel.sql:2 | KEEP |
| `app_private.v172_team_setup` | on | — | — | 202612170161_v172_preserve_friend_setup.sql:2 | KEEP |
| `app_private.v5_group_composition` | on | — | — | 202612040020_v5_metrics.sql:1 | UNKNOWN |
| `app_private.v5_invitation_intensity` | on | — | — | 202612040020_v5_metrics.sql:9 | UNKNOWN |
| `app_private.v7_checkin_challenges` | on | — | — | 202612070042_v7_proposals.sql:73 | UNKNOWN |
| `app_private.v7_coordination` | on | — | — | 202612070042_v7_proposals.sql:79 | UNKNOWN |
| `app_private.v7_group_interest` | on | — | — | 202612070043_v7_relationships.sql:6 | UNKNOWN |
| `app_private.v7_group_sources` | on | — | — | 202612070043_v7_relationships.sql:11 | UNKNOWN |
| `app_private.v7_market_assignments` | on | — | — | 202612070045_v7_market.sql:37 | UNKNOWN |
| `app_private.v7_market_campaigns` | on | — | — | 202612070045_v7_market.sql:2 | UNKNOWN |
| `app_private.v7_market_experiment` | on | — | — | 202612070045_v7_market.sql:31 | UNKNOWN |
| `app_private.v7_market_supply` | on | — | — | 202612070045_v7_market.sql:10 | UNKNOWN |
| `app_private.v7_market_visits` | on | — | — | 202612070045_v7_market.sql:43 | UNKNOWN |
| `app_private.v7_market_wait` | on | — | — | 202612070045_v7_market.sql:18 | UNKNOWN |
| `app_private.v7_mock_deposits` | on | — | — | 202612070042_v7_proposals.sql:50 | UNKNOWN |
| `app_private.v7_participants` | on | — | — | 202612070042_v7_proposals.sql:41 | UNKNOWN |
| `app_private.v7_policy` | on | — | — | 202612070042_v7_proposals.sql:1 | UNKNOWN |
| `app_private.v7_preferences` | on | — | — | 202612070041_v7_discovery.sql:1 | UNKNOWN |
| `app_private.v7_proposals` | on | — | — | 202612070042_v7_proposals.sql:20 | UNKNOWN |
| `app_private.v7_repeat_interest` | on | — | — | 202612070043_v7_relationships.sql:1 | UNKNOWN |
| `app_private.v7_venues` | on | — | — | 202612070042_v7_proposals.sql:11 | UNKNOWN |
| `app_private.v82_partner_audit` | on | — | — | 202612080052_experience_partners.sql:22 | UNKNOWN |
| `app_private.v82_partner_members` | on | — | — | 202612080052_experience_partners.sql:15 | UNKNOWN |
| `app_private.v82_partners` | on | — | — | 202612080052_experience_partners.sql:2 | UNKNOWN |
| `app_private.v82_preferences` | on | — | — | 202612080051_direct_proposals.sql:20 | UNKNOWN |
| `app_private.v82_saved_people` | on | — | — | 202612080051_direct_proposals.sql:27 | UNKNOWN |
| `app_private.verified_contact_phones` | on | — | — | 202612050025_discovery_privacy.sql:10 | KEEP |
| `public.app_config` | on | — | — | 202612020001_schema.sql:10 | KEEP |
| `public.audit_logs` | on | — | — | 202612020001_schema.sql:171 | KEEP |
| `public.chat_policy_revisions` | on | own_chat_policy_revision | select->authenticated | 202612020008_chat_safety.sql:21 | KEEP |
| `public.deposits` | on | — | — | 202612020001_schema.sql:133 | KEEP |
| `public.device_tokens` | on | — | — | 202612020001_schema.sql:168 | KEEP |
| `public.discovery_revisions` | on | discovery_revision_owner | select->authenticated | 202612040024_discovery_fairness.sql:124 | KEEP |
| `public.disputes` | on | — | — | 202612020001_schema.sql:151 | KEEP |
| `public.face_verifications` | on | — | — | 202612020001_schema.sql:56 | KEEP |
| `public.group_invitations` | on | — | — | 202612020001_schema.sql:94 | KEEP |
| `public.group_members` | on | — | — | 202612020001_schema.sql:89 | KEEP |
| `public.groups` | on | — | — | 202612020001_schema.sql:82 | KEEP |
| `public.identity_verifications` | on | — | — | 202612020001_schema.sql:52 | KEEP |
| `public.interests` | on | — | — | 202612020001_schema.sql:65 | KEEP |
| `public.meeting_candidates` | on | — | — | 202612020001_schema.sql:120 | KEEP |
| `public.meeting_checkins` | on | — | — | 202612020001_schema.sql:145 | KEEP |
| `public.meeting_participants` | on | — | — | 202612020001_schema.sql:128 | KEEP |
| `public.meeting_revisions` | on | meeting_revision_read | select->authenticated | 202612020007_meeting_workflow.sql:270 | KEEP |
| `public.meeting_votes` | on | — | — | 202612020001_schema.sql:124 | KEEP |
| `public.meetings` | on | — | — | 202612020001_schema.sql:109 | KEEP |
| `public.messages` | on | chat_read, v16_moment_chat_read | select (id, group_id)->authenticated | 202612020001_schema.sql:100 | KEEP |
| `public.notifications` | on | — | — | 202612020001_schema.sql:162 | KEEP |
| `public.payment_transactions` | on | — | — | 202612020001_schema.sql:140 | KEEP |
| `public.private_user_data` | on | — | — | 202612020001_schema.sql:36 | KEEP |
| `public.profiles` | on | profile_read | MINUS select (photo_path)->authenticated; select(user_id,photo_path)->authenticated | 202612020001_schema.sql:43 | KEEP |
| `public.reports` | on | — | — | 202612020001_schema.sql:156 | KEEP |
| `public.transit_time_cache` | on | — | — | 202612020001_schema.sql:71 | KEEP |
| `public.user_blocks` | on | — | — | 202612020001_schema.sql:76 | KEEP |
| `public.user_interests` | on | — | — | 202612020001_schema.sql:67 | KEEP |
| `public.user_locations` | on | — | — | 202612020001_schema.sql:60 | KEEP |

### 부록 D. public RPC 129개

소비자 판정 기준: 외부 호출 언급(expo=edge/fastapi/policy 포함, expo는 frontend/tests 포함)과 내부 SQL 호출자를 구분해 표기한다. 횟수는 이름 언급 횟수이며 호출 사이트 수와 다를 수 있어 근거로 쓰지 않는다. grant가 `none`/`service_role`인 행의 expo 언급은 앱 호출이 아니라 통합 테스트·타입 검사 언급이라 `test`로 표기한다. 내부 구현 행은 `internal: <호출자>`로 표기한다.

| RPC (public) | Args | Returns | Sec | Grants | Consumers* | Class | Final def |
|---|---|---|---|---|---|---|---|
| `activity_card_facts` | ids uuid[] | jsonb | definer | anon,authenticated | expo×13 | KEEP | 202612090072_activity_recommendation_signals.sql:21 |
| `activity_connections` | action text,body jsonb default '{}' | jsonb | definer | authenticated | expo×17 | KEEP | 202612170173_v173_push_delivery_authorization.sql:152 |
| `activity_demand` | action text,body jsonb default '{}' | jsonb | definer | authenticated | expo×12 | KEEP | 202612090081_friend_group_activities.sql:133 |
| `activity_list_context` | program_ids uuid[], group_ids uuid[] | jsonb | definer | authenticated | expo×3 | KEEP | 202612080065_activity_list_context.sql:1 |
| `app_command` | action text,body jsonb default '{}' | jsonb | definer | authenticated | expo×29 | KEEP | 202612170172_v173_push_installations.sql:85 |
| `app_query` | action text,body jsonb default '{}' | jsonb | definer | authenticated | expo×23 | KEEP | 202612050034_intent_groups.sql:181 |
| `can_draft_experience` | — | boolean | definer | authenticated | fastapi×3 | KEEP | 202612090075_program_copy_permission.sql:1 |
| `can_read_experience_photo` | object_name text | boolean | definer | authenticated | policy | KEEP | 202612170173_v173_push_delivery_authorization.sql:247 |
| `can_read_friend_group_photo` | object_name text | boolean | definer | authenticated | policy | KEEP | 202612170173_v173_push_delivery_authorization.sql:233 |
| `can_read_group_chat` | gid uuid | boolean | definer | authenticated | policy | KEEP | 202612110105_group_engagement.sql:101 |
| `can_read_group_message` | gid uuid,sender uuid | boolean | definer | authenticated | policy | KEEP | 202612090079_friend_group_matching.sql:377 |
| `can_read_group_message_at` | gid uuid,sender uuid,sent_at timestamptz | boolean | definer | authenticated | policy | KEEP | 202612090079_friend_group_matching.sql:371 |
| `can_read_meeting_revision` | mid uuid | boolean | definer | authenticated | policy | KEEP | 202612020007_meeting_workflow.sql:276 |
| `can_read_profile` | uid uuid | boolean | definer | authenticated | policy | KEEP | 202612070043_v7_relationships.sql:138 |
| `can_read_v16_moment_message` | wanted_message uuid | boolean | definer | authenticated | policy | KEEP | 202612150141_v16_group_moments.sql:65 |
| `claim_content_jobs` | — | jsonb | definer | service_role | edge×2, test×2 | KEEP | 202612020013_experience_operations.sql:178 |
| `claim_kakao_routes` | uid uuid default null | jsonb | definer | service_role | edge×2 | KEEP | 202612050028_invitation_refresh.sql:132 |
| `claim_push` | — | jsonb | definer | service_role | edge×2, test×2 | KEEP | 202612170170_v173_push_delivery.sql:260 |
| `claim_routes` | uid uuid | jsonb | definer | none | — | UNKNOWN | 202612020009_discovery_runtime.sql:168 |
| `community_activity_summary` | group_id uuid | jsonb | definer | authenticated | expo×4 | KEEP | 202612080059_composition_ranges.sql:54 |
| `community_quality` | ids uuid[] | jsonb | definer | anon,authenticated | expo×3 | KEEP | 202612090067_experience_connections.sql:201 |
| `contact_privacy` | action text, body jsonb DEFAULT '{}'::jsonb | jsonb | definer | authenticated | expo×6 | KEEP | 202612130126_retire_discovery_exposures.sql:3 |
| `content_operation` | action text, body jsonb default '{}'::jsonb | jsonb | definer | authenticated | expo×5 | KEEP | 202612020013_experience_operations.sql:37 |
| `content_operation_item` | activity_id uuid | jsonb | definer | authenticated | expo×4 | KEEP | 202612020013_experience_operations.sql:166 |
| `content_operation_write` | action text, body jsonb default '{}'::jsonb | jsonb | definer | authenticated | expo×7 | KEEP | 202612020013_experience_operations.sql:83 |
| `discovery_preferences` | action text,body jsonb default '{}' | jsonb | definer | authenticated | expo×7 | KEEP | 202612050025_discovery_privacy.sql:119 |
| `discovery_preview` | action text,body jsonb default '{}' | jsonb | definer | authenticated | expo×13 | KEEP | 202612160154_v171_close_discovery_bypasses.sql:53 |
| `experience_catalog` | action text,body jsonb default '{}' | jsonb | definer | authenticated | expo×13 | KEEP | 202612160152_v171_retire_legacy_product_writes.sql:197 |
| `experience_catalog_write` | action text,body jsonb default '{}' | jsonb | definer | authenticated | expo×10 | KEEP | 202612050030_wishlist_visibility.sql:5 |
| `experience_command` | action text,body jsonb default '{}' | jsonb | definer | authenticated | expo×4 | KEEP | 202612090078_activity_planning.sql:192 |
| `experience_connections` | action text, body jsonb default '{}' | jsonb | definer | authenticated | expo×8 | KEEP | 202612090069_live_attendee_recall_and_reporting.sql:87 |
| `experience_follow` | action text, body jsonb default '{}' | jsonb | definer | authenticated | expo×8 | KEEP | 202612090073_saved_experiences.sql:16 |
| `experience_partner` | action text,body jsonb default '{}' | jsonb | definer | authenticated | expo×6 | KEEP | 202612080052_experience_partners.sql:88 |
| `experience_query` | action text,body jsonb default '{}' | jsonb | definer | anon,authenticated | expo×5 | KEEP | 202612080052_experience_partners.sql:670 |
| `experience_summary` | cohort_id uuid | jsonb | definer | anon,authenticated | expo×2 | KEEP | 202612080057_activity_summary.sql:2 |
| `finish_content_job` | job_id uuid, job_attempt int, candidates jsonb, failure_code text default null | boolean | definer | service_role | edge×2 | KEEP | 202612020013_experience_operations.sql:201 |
| `finish_memory_photo_cleanup` | photos uuid[] | void | definer | service_role | edge×2 | KEEP | 202612020015_memory_photos.sql:77 |
| `finish_push` | batch jsonb | void | definer | service_role | edge×2, test×2 | KEEP | 202612150144_v16_group_notifications.sql:252 |
| `friend_activity` | action text,body jsonb default '{}' | jsonb | definer | authenticated | expo×52 | KEEP | 202612130118_socialing_activity_fee.sql:4 |
| `friend_commitment` | action text, body jsonb default '{}' | jsonb | definer | authenticated | expo×79 | KEEP | 202612150138_v15_relationship_milestones.sql:244 |
| `friend_group` | action text, body jsonb DEFAULT '{}'::jsonb | jsonb | definer | authenticated | expo×95 | KEEP | 202612130121_remove_independent_group_matching.sql:229 |
| `friend_group_conversation` | action text,body jsonb default '{}' | jsonb | definer | authenticated | expo×14 | KEEP | 202612110107_v123_group_conversation.sql:147 |
| `friend_points` | action text,body jsonb default '{}' | jsonb | definer | authenticated | expo×36 | KEEP | 202612150138_v15_relationship_milestones.sql:256 |
| `friend_program` | action text,body jsonb default '{}' | jsonb | definer | authenticated | expo×13 | KEEP | 202612100090_friend_group_first_activity.sql:187 |
| `group_experience_read` | action text, body jsonb default '{}'::jsonb | jsonb | definer | authenticated | expo×7 | KEEP | 202612020011_group_experiences.sql:128 |
| `group_experience_write` | action text,body jsonb default '{}' | jsonb | definer | authenticated | expo×19 | KEEP | 202612160152_v171_retire_legacy_product_writes.sql:145 |
| `group_journey_lightning` | mid uuid,share boolean default null | boolean | definer | authenticated | expo×3 | KEEP | 202612160152_v171_retire_legacy_product_writes.sql:182 |
| `group_moments` | action text,body jsonb default '{}' | jsonb | definer | authenticated | expo×11 | KEEP | 202612160150_v17_photo_transition.sql:38 |
| `group_notification_preferences` | action text,body jsonb default '{}' | jsonb | definer | authenticated | expo×5 | KEEP | 202612150144_v16_group_notifications.sql:50 |
| `group_preflight` | body jsonb | jsonb | definer | authenticated | expo×4 | KEEP | 202612130124_retire_browsing_and_group_creation.sql:404 |
| `group_recruitment` | action text,body jsonb default '{}' | jsonb | definer | authenticated | expo×12 | KEEP | 202612160152_v171_retire_legacy_product_writes.sql:73 |
| `group_recruitment_before_pilot` | action text,body jsonb default '{}' | jsonb | definer | none | internal: group_recruitment | KEEP | 202612160153_v171_remove_retired_product_bodies.sql:537 |
| `guard_v16_group_push` | batch jsonb | jsonb | definer | service_role | — | UNKNOWN | 202612150144_v16_group_notifications.sql:240 |
| `intent_catalog` | action text,body jsonb default '{}'::jsonb | jsonb | definer | authenticated | expo×11, fastapi×2 | KEEP | 202612050031_intent_catalog.sql:201 |
| `invite_readiness` | action text,body jsonb default '{}' | jsonb | definer | authenticated | expo×3 | KEEP | 202612050028_invitation_refresh.sql:16 |
| `joint_experience` | action text, body jsonb default '{}' | jsonb | definer | authenticated | expo×14 | KEEP | 202612110108_v123_engagement_metrics.sql:80 |
| `kakao_route_current` | a uuid,b uuid,ar uuid,br uuid,lease_id uuid | boolean | definer | service_role | edge×2, test×4 | KEEP | 202612040022_transit_worker.sql:100 |
| `lightning_read` | action text,body jsonb default '{}' | jsonb | definer | authenticated | expo×13 | KEEP | 202612160152_v171_retire_legacy_product_writes.sql:109 |
| `lightning_write` | action text,body jsonb default '{}' | jsonb | definer | authenticated | expo×18 | KEEP | 202612160152_v171_retire_legacy_product_writes.sql:96 |
| `manage_memory_photo` | actor uuid, mid uuid, photo uuid, operation text, consent boolean default false | jsonb | definer | service_role | edge×1, test×2 | KEEP | 202612160155_v171_memory_photo_management_only.sql:9 |
| `my_activity_facts` | action text, body jsonb default '{}' | jsonb | definer | authenticated | expo×4 | KEEP | 202612110104_v122_my_activity.sql:4 |
| `partner_business` | action text,body jsonb default '{}' | jsonb | definer | authenticated | expo×8 | KEEP | 202612080056_partner_business.sql:69 |
| `pending_memory_photo_cleanup` | — | uuid[] | definer | service_role | edge×2 | KEEP | 202612020015_memory_photos.sql:69 |
| `pilot_access` | action text, body jsonb default '{}' | jsonb | definer | anon,authenticated | expo×12 | KEEP | 202612100092_v12_pilot_controls.sql:66 |
| `pilot_ai_reserve` | user_minute integer, user_day integer, all_minute integer, all_day integer | integer | definer | authenticated | fastapi×2 | KEEP | 202612100102_v121_ai_budget.sql:11 |
| `pilot_apple_event` | event_id text, subject text, kind text, occurred_at timestamptz | void | definer | service_role | edge×2 | KEEP | 202612100096_v12_pilot_operations.sql:217 |
| `pilot_face_preview_for` | actor uuid, target uuid | jsonb | definer | service_role | edge×2 | KEEP | 202612100098_v121_release_permissions.sql:111 |
| `pilot_face_review` | action text, target uuid default null, photo text default null | jsonb | definer | authenticated | expo×5 | KEEP | 202612100095_v12_verification.sql:214 |
| `pilot_health` | action text default 'status', worker text default null | jsonb | definer | authenticated,service_role | edge×4, expo×2 | KEEP | 202612170174_v173_push_operations.sql:4 |
| `pilot_identity` | actor uuid, operation text, attempt uuid default null, proof jsonb default '{}' | jsonb | definer | service_role | edge×4 | KEEP | 202612100095_v12_verification.sql:33 |
| `pilot_operations` | action text, body jsonb DEFAULT '{}'::jsonb | jsonb | definer | authenticated | expo×18 | KEEP | 202612130125_retire_friend_queue_waiting.sql:125 |
| `pilot_payment_begin` | who uuid,pid uuid,v int,pg_mode text,pg_store text,pg_channel text | uuid | definer | service_role | edge×2 | KEEP | 202612100093_pilot_payment_ledger.sql:124 |
| `pilot_payment_cancel_ready` | payment uuid,worker_lease uuid | boolean | definer | service_role | edge×2 | KEEP | 202612100099_v121_payment_integrity.sql:113 |
| `pilot_payment_claim` | — | jsonb | definer | service_role | edge×2 | KEEP | 202612100099_v121_payment_integrity.sql:100 |
| `pilot_payment_finish` | payment uuid,worker_lease uuid | void | definer | service_role | edge×2 | KEEP | 202612100099_v121_payment_integrity.sql:126 |
| `pilot_payment_lookup` | payment uuid,who uuid default null | jsonb | definer | service_role | edge×2 | KEEP | 202612100099_v121_payment_integrity.sql:9 |
| `pilot_payment_observe` | payment uuid,pg_state text,pg_transaction text,pg_at timestamptz,pg_paid timestamptz | text | definer | service_role | edge×2 | KEEP | 202612100099_v121_payment_integrity.sql:25 |
| `pilot_photo_retention` | — | jsonb | definer | service_role | edge×2 | KEEP | 202612170164_v173_photo_retention.sql:16 |
| `pilot_profile_photo` | actor uuid, operation text, object_name text default null | jsonb | definer | service_role | edge×6 | KEEP | 202612100095_v12_verification.sql:167 |
| `pilot_profile_photo_readable` | object_name text | boolean | definer | authenticated | policy | KEEP | 202612100095_v12_verification.sql:138 |
| `product_observation` | action text, body jsonb default '{}' | jsonb | definer | anon,authenticated | expo×14 | KEEP | 202612110108_v123_engagement_metrics.sql:95 |
| `program_exchange` | action text,body jsonb default '{}' | jsonb | definer | anon,authenticated | expo×6 | KEEP | 202612090086_program_exchange_plan.sql:10 |
| `push_authorize_deliveries` | batch jsonb | jsonb | definer | service_role | edge×2 | KEEP | 202612170173_v173_push_delivery_authorization.sql:263 |
| `push_claim_receipts` | batch_limit int | jsonb | definer | service_role | edge×2 | KEEP | 202612170173_v173_push_delivery_authorization.sql:62 |
| `push_claim_retries` | batch_limit int | jsonb | definer | service_role | edge×2, test×6 | KEEP | 202612170173_v173_push_delivery_authorization.sql:106 |
| `push_delivery_metrics` | — | jsonb | definer | service_role | internal: pilot_health | KEEP | 202612170170_v173_push_delivery.sql:232 |
| `push_destination` | event uuid | text | definer | authenticated | expo×2 | KEEP | 202612170173_v173_push_delivery_authorization.sql:285 |
| `push_materialize_deliveries` | batch jsonb | jsonb | definer | service_role | edge×2, test×2 | KEEP | 202612170173_v173_push_delivery_authorization.sql:8 |
| `push_preview_preference` | — | boolean | definer | authenticated | expo×2 | KEEP | 202612170172_v173_push_installations.sql:97 |
| `push_record_receipts` | batch jsonb | void | definer | service_role | edge×2 | KEEP | 202612170173_v173_push_delivery_authorization.sql:83 |
| `push_record_tickets` | batch jsonb | void | definer | service_role | edge×4, test×4 | KEEP | 202612170173_v173_push_delivery_authorization.sql:39 |
| `reconcile_push_installation` | secret text, revision bigint, account uuid default null, expo_token text default null, device_platform text default null, version text default null | jsonb | definer | anon,authenticated | expo×6 | KEEP | 202612170172_v173_push_installations.sql:22 |
| `record_face` | uid uuid, source text, ref text, photo text | void | definer | service_role | edge×2 | KEEP | 202612100095_v12_verification.sql:126 |
| `record_face_before_pilot` | uid uuid, source text, ref text, photo text | void | definer | none | internal: record_face | KEEP | 202612020002_identity_discovery.sql:109 |
| `record_identity` | uid uuid, provider text, ref text, birthday date | void | definer | service_role | edge×2, test×2 | KEEP | 202612100095_v12_verification.sql:116 |
| `record_identity_before_pilot` | uid uuid, provider text, ref text, birthday date | void | definer | none | internal: record_identity | KEEP | 202612020002_identity_discovery.sql:94 |
| `situation_home` | action text, body jsonb DEFAULT '{}'::jsonb | jsonb | definer | authenticated | expo×4 | KEEP | 202612130120_remove_social_modes.sql:784 |
| `social_pods` | action text, body jsonb default '{}' | jsonb | definer | authenticated | expo×4 | KEEP | 202612090066_social_pods.sql:325 |
| `social_profile` | action text,body jsonb default '{}' | jsonb | definer | authenticated | expo×13 | KEEP | 202612050026_social_profiles.sql:62 |
| `social_story` | action text,body jsonb default '{}' | jsonb | definer | authenticated | expo×17 | KEEP | 202612160152_v171_retire_legacy_product_writes.sql:124 |
| `socialing` | action text,body jsonb default '{}' | jsonb | definer | authenticated | edge×1, expo×43, scripts×5 | KEEP | 202612150140_v16_reconsideration.sql:278 |
| `socialing_activity_credit` | action text,body jsonb default '{}' | jsonb | definer | authenticated | expo×11 | KEEP | 202612140131_experience_credits.sql:42 |
| `socialing_benefits` | action text,body jsonb default '{}' | jsonb | definer | authenticated | expo×23 | KEEP | 202612120111_socialing_benefits.sql:60 |
| `socialing_feedback` | action text,body jsonb default '{}' | jsonb | definer | authenticated | expo×14 | KEEP | 202612140132_experience_pilot_metrics.sql:14 |
| `socialing_hold` | action text,body jsonb default '{}' | jsonb | definer | authenticated | expo×4 | KEEP | 202612130116_socialing_holds.sql:141 |
| `socialing_invite_preview` | invite text | jsonb | definer | anon,authenticated | expo×2 | KEEP | 202612120109_socialing.sql:164 |
| `socialing_missions` | action text,body jsonb default '{}' | jsonb | definer | authenticated | expo×11 | KEEP | 202612150138_v15_relationship_milestones.sql:17 |
| `socialing_partner_chat` | action text,body jsonb default '{}' | jsonb | definer | authenticated | expo×12 | KEEP | 202612130114_socialing_partner_review.sql:81 |
| `socialing_photo` | actor uuid,mid uuid,photo uuid,operation text,consent boolean default false | jsonb | definer | service_role | edge×5, test×8 | KEEP | 202612160150_v17_photo_transition.sql:10 |
| `socialing_pilot_metrics` | body jsonb | jsonb | definer | authenticated | — | UNKNOWN | 202612140132_experience_pilot_metrics.sql:52 |
| `socialing_plan` | action text,body jsonb default '{}' | jsonb | definer | authenticated | expo×24 | KEEP | 202612150142_v16_direct_appointment.sql:129 |
| `socialing_shares` | action text,body jsonb default '{}' | jsonb | definer | authenticated | expo×19 | KEEP | 202612160147_v17_legacy_shares_read_only.sql:2 |
| `store_kakao_route` | a uuid,b uuid,ar uuid,br uuid,travel_minutes int,outcome text,lease_id uuid | boolean | definer | service_role | edge×2, test×2 | KEEP | 202612040022_transit_worker.sql:109 |
| `transit_consent` | action text, body jsonb default '{}'::jsonb | jsonb | definer | authenticated | expo×6 | KEEP | 202612040018_kakao_transit.sql:27 |
| `universal_intent` | action text,body jsonb default '{}' | jsonb | definer | authenticated | expo×6 | KEEP | 202612160152_v171_retire_legacy_product_writes.sql:37 |
| `v15_album_photo` | actor uuid,mid uuid,appointment uuid,photo uuid,operation text,consent boolean | jsonb | definer | service_role | edge×1 | KEEP | 202612160147_v17_legacy_shares_read_only.sql:51 |
| `v15_pilot_metrics` | body jsonb | jsonb | definer | authenticated | — | UNKNOWN | 202612150139_v15_pilot_metrics.sql:2 |
| `v15_team_invite_preview` | invite text | jsonb | definer | anon,authenticated | expo×3 | KEEP | 202612160156_v172_friend_invite_lifecycle.sql:11 |
| `v15_team_onboarding` | action text,body jsonb default '{}' | jsonb | definer | authenticated | expo×7 | KEEP | 202612160156_v172_friend_invite_lifecycle.sql:38 |
| `v16_departure_summary` | first_month date,last_month date | jsonb | definer | authenticated | — | UNKNOWN | 202612150143_v16_pilot_funnel.sql:185 |
| `v16_moment_media` | actor uuid,wanted_room uuid,wanted_id uuid,operation text, note text default null,mission_id text default null,digest text default null | jsonb | definer | service_role | edge×6, test×6 | KEEP | 202612150141_v16_group_moments.sql:129 |
| `v16_pilot_metrics` | body jsonb | jsonb | definer | authenticated | — | UNKNOWN | 202612150143_v16_pilot_funnel.sql:69 |
| `v5_product_metrics` | month_start date | jsonb | definer | service_role | — | UNKNOWN | 202612130126_retire_discovery_exposures.sql:70 |
| `v7_discovery` | action text,body jsonb default '{}' | jsonb | definer | authenticated | expo×9 | KEEP | 202612160152_v171_retire_legacy_product_writes.sql:52 |
| `v7_market` | action text,body jsonb default '{}' | jsonb | definer | anon,authenticated | expo×14 | KEEP | 202612160152_v171_retire_legacy_product_writes.sql:167 |
| `v7_market_metrics` | month_start date | jsonb | definer | service_role | — | UNKNOWN | 202612070045_v7_market.sql:296 |
| `v7_proposal` | action text,body jsonb default '{}' | jsonb | definer | authenticated | expo×31 | KEEP | 202612160154_v171_close_discovery_bypasses.sql:14 |
| `v7_relationship` | action text,body jsonb default '{}' | jsonb | definer | authenticated | expo×13 | KEEP | 202612100089_friend_group_commitment.sql:398 |
| `v82_people` | action text,body jsonb default '{}' | jsonb | definer | authenticated | expo×23 | KEEP | 202612160152_v171_retire_legacy_product_writes.sql:18 |

### 부록 E. 트리거 80개

| Trigger | Table | Timing/Events | Function | Defined | Class |
|---|---|---|---|---|---|
| `push_private_post` | `app_private.activity_conversation_posts` | after insert | `app_private.push_private_post` | 202612170173_v173_push_delivery_authorization.sql:146 | KEEP |
| `remember_activity_match` | `app_private.activity_introductions` | before insert,update | `app_private.remember_activity_match` | 202612110103_v122_social_workflow.sql:20 | KEEP |
| `social_engagement_intro_metadata` | `app_private.activity_introductions` | before update | `app_private.social_engagement_request_metadata` | 202612110108_v123_engagement_metrics.sql:38 | KEEP |
| `socialing_introduction_write` | `app_private.activity_introductions` | before insert,update | `app_private.socialing_relationship_write` | 202612140130_experience_relationships.sql:37 | KEEP |
| `audit_admin_membership` | `app_private.admins` | after insert,update,delete | `app_private.audit_operator_membership` | 202612100098_v121_release_permissions.sql:87 | KEEP |
| `experience_contact_block` | `app_private.contact_blocks` | after insert | `app_private.experience_safety_block` | 202612080050_experience_safety.sql:86 | KEEP |
| `audit_content_membership` | `app_private.content_operators` | after insert,update,delete | `app_private.audit_operator_membership` | 202612100098_v121_release_permissions.sql:89 | UNKNOWN(연동) |
| `recruitment_protect_confirmed` | `app_private.deposit_consents` | before insert | `app_private.recruitment_protect_confirmed` | 202612050037_recruitment_group_history.sql:37 | KEEP |
| `friend_program_attendance_points` | `app_private.experience_attendance` | after insert,update | `app_private.friend_program_attendance_points` | 202612090081_friend_group_activities.sql:310 | UNKNOWN(연동) |
| `experience_retract_after_choice` | `app_private.experience_choices` | after delete | `app_private.experience_choice_retracted` | 202612080050_experience_safety.sql:104 | UNKNOWN(연동) |
| `experience_wish_on_publish` | `app_private.experience_cohorts` | after update | `app_private.queue_experience_wishes` | 202612080060_wish_alerts_and_repeat.sql:42 | UNKNOWN(연동) |
| `notify_activity_cohort_change` | `app_private.experience_cohorts` | before update | `app_private.activity_cohort_change_notice` | 202612090074_activity_lifecycle_notices.sql:73 | UNKNOWN(연동) |
| `notify_activity_finance` | `app_private.experience_finance` | after insert | `app_private.activity_finance_notice` | 202612090074_activity_lifecycle_notices.sql:71 | UNKNOWN(연동) |
| `joint_release` | `app_private.experience_members` | after update | `app_private.joint_release_after_rejection` | 202612080055_joint_experiences.sql:242 | UNKNOWN(연동) |
| `program_preview_withdrawal` | `app_private.experience_members` | after update,delete | `app_private.revoke_discovery_preview` | 202612080054_scoped_people_search.sql:105 | UNKNOWN(연동) |
| `socialing_finalize_agreement` | `app_private.friend_engagement_agreements` | after insert | `app_private.socialing_finalize_agreement` | 202612130116_socialing_holds.sql:333 | KEEP |
| `v15_cancel_revoked_consent` | `app_private.friend_engagement_agreements` | after delete | `app_private.v15_cancel_revoked_consent` | 202612150137_v15_commitments.sql:102 | KEEP |
| `socialing_activity_limits` | `app_private.friend_group_activities` | before insert | `app_private.socialing_activity_limits` | 202612120110_socialing_matching.sql:243 | KEEP |
| `socialing_engagement_cap` | `app_private.friend_group_engagement` | before insert,update | `app_private.socialing_engagement_cap` | 202612120110_socialing_matching.sql:220 | KEEP |
| `v15_engagement_deadline` | `app_private.friend_group_engagement` | before insert,update | `app_private.v15_engagement_deadline` | 202612150137_v15_commitments.sql:52 | KEEP |
| `friend_engagement_track` | `app_private.friend_group_matches` | after update | `app_private.friend_engagement_track` | 202612110105_group_engagement.sql:191 | KEEP |
| `friend_first_activity_on_activation` | `app_private.friend_group_matches` | after update | `app_private.friend_first_activity_seed` | 202612100090_friend_group_first_activity.sql:79 | KEEP |
| `friend_points_welcome` | `app_private.friend_group_matches` | after update | `app_private.friend_points_welcome` | 202612090080_friend_group_points.sql:125 | KEEP |
| `socialing_close_hold` | `app_private.friend_group_matches` | after update | `app_private.socialing_close_hold` | 202612130116_socialing_holds.sql:76 | KEEP |
| `friend_program_invite_points` | `app_private.joint_experience_requests` | after insert | `app_private.friend_program_invite_points` | 202612090081_friend_group_activities.sql:293 | KEEP |
| `notify_joint_request` | `app_private.joint_experience_requests` | after update | `app_private.joint_request_notice` | 202612090074_activity_lifecycle_notices.sql:3 | KEEP |
| `social_engagement_joint_metadata` | `app_private.joint_experience_requests` | before update | `app_private.social_engagement_request_metadata` | 202612110108_v123_engagement_metrics.sql:40 | KEEP |
| `socialing_joint_write` | `app_private.joint_experience_requests` | before insert,update | `app_private.socialing_relationship_write` | 202612140130_experience_relationships.sql:39 | KEEP |
| `v7_no_overlapping_lightning_acceptance` | `app_private.lightning_invitations` | before insert,update | `app_private.v7_legacy_booking_guard` | 202612070046_v7_booking_guard.sql:54 | UNKNOWN(연동) |
| `notify_activity_pod` | `app_private.pod_assignment_events` | after insert | `app_private.activity_pod_notice` | 202612090074_activity_lifecycle_notices.sql:75 | UNKNOWN(연동) |
| `pod_record_assignment` | `app_private.pod_participation` | after update | `app_private.pod_record_assignment` | 202612090066_social_pods.sql:112 | UNKNOWN(연동) |
| `notify_activity_mutual` | `app_private.recall_interests` | after insert | `app_private.activity_mutual_notice` | 202612090074_activity_lifecycle_notices.sql:77 | KEEP |
| `v7_market_story_event` | `app_private.social_stories` | after insert,update | `app_private.v7_market_milestone` | 202612070045_v7_market.sql:287 | UNKNOWN(연동) |
| `v15_link_accepted_socialing` | `app_private.socialing_units` | after update | `app_private.v15_link_accepted_socialing` | 202612150133_v15_team_onboarding.sql:80 | UNKNOWN(연동) |
| `recruitment_invalidate_deleted_intent` | `app_private.user_intents` | before delete | `app_private.recruitment_invalidate_deleted_intent` | 202612050036_group_recruitment.sql:560 | UNKNOWN(연동) |
| `track_activity_intent_registration` | `app_private.user_intents` | after insert,update | `app_private.track_activity_intent_registration` | 202612050035_situation_home.sql:351 | UNKNOWN(연동) |
| `v7_market_intent_event` | `app_private.user_intents` | after insert,update | `app_private.v7_market_milestone` | 202612070045_v7_market.sql:285 | UNKNOWN(연동) |
| `v15_operator_attendance_reward` | `app_private.v15_escrow` | after update | `app_private.v15_attendance_changed` | 202612150138_v15_relationship_milestones.sql:118 | KEEP |
| `v172_mark_team_setup` | `app_private.v15_team_onboarding_links` | after insert | `app_private.v172_mark_team_setup` | 202612170161_v172_preserve_friend_setup.sql:22 | KEEP |
| `v16_group_reaction_push` | `app_private.v16_moment_reactions` | after insert | `app_private.v16_enqueue_group_reaction` | 202612150144_v16_group_notifications.sql:151 | KEEP |
| `friend_participant_engagement_changed` | `app_private.v7_participants` | after update | `app_private.friend_engagement_activity_changed` | 202612110105_group_engagement.sql:369 | UNKNOWN(연동) |
| `v12_withdraw_refund` | `app_private.v7_participants` | after update,delete | `app_private.v12_attention_on_change` | 202612100093_pilot_payment_ledger.sql:120 | UNKNOWN(연동) |
| `v15_checkin_reward` | `app_private.v7_participants` | after update | `app_private.v15_attendance_changed` | 202612150138_v15_relationship_milestones.sql:116 | UNKNOWN(연동) |
| `v7_market_participant_event` | `app_private.v7_participants` | after insert,update | `app_private.v7_market_milestone` | 202612070045_v7_market.sql:291 | UNKNOWN(연동) |
| `friend_proposal_engagement_changed` | `app_private.v7_proposals` | after update | `app_private.friend_engagement_activity_changed` | 202612110105_group_engagement.sql:365 | UNKNOWN(연동) |
| `socialing_direct_proposal` | `app_private.v7_proposals` | before insert | `app_private.socialing_direct_write` | 202612140130_experience_relationships.sql:51 | UNKNOWN(연동) |
| `socialing_return_activity_credit` | `app_private.v7_proposals` | after update | `app_private.socialing_return_activity_credit` | 202612140131_experience_credits.sql:39 | UNKNOWN(연동) |
| `v12_proposal_refund` | `app_private.v7_proposals` | after update,delete | `app_private.v12_attention_on_change` | 202612100093_pilot_payment_ledger.sql:118 | UNKNOWN(연동) |
| `v12_set_direct_deposit` | `app_private.v7_proposals` | before insert | `app_private.v12_set_direct_deposit` | 202612100093_pilot_payment_ledger.sql:28 | UNKNOWN(연동) |
| `v15_settle_revised_plan` | `app_private.v7_proposals` | after update | `app_private.v15_settle_revised_plan` | 202612150137_v15_commitments.sql:90 | UNKNOWN(연동) |
| `v15_verified_meeting_reward` | `app_private.v7_proposals` | after update | `app_private.v15_attendance_changed` | 202612150138_v15_relationship_milestones.sql:113 | UNKNOWN(연동) |
| `v7_market_proposal_event` | `app_private.v7_proposals` | after insert,update | `app_private.v7_market_milestone` | 202612070045_v7_market.sql:289 | UNKNOWN(연동) |
| `v7_release_mock_deposits` | `app_private.v7_proposals` | after update | `app_private.v7_release_mock_deposits` | 202612070042_v7_proposals.sql:70 | UNKNOWN(연동) |
| `deposit_revision` | `public.deposits` | after insert,update | `app_private.bump_meeting_revision` | 202612020007_meeting_workflow.sql:305 | KEEP |
| `v5_group_invite_intent` | `public.group_invitations` | after insert | `app_private.v5_capture_invite_intent` | 202612040020_v5_metrics.sql:43 | KEEP |
| `community_preview_withdrawal` | `public.group_members` | after update,delete | `app_private.revoke_discovery_preview` | 202612080054_scoped_people_search.sql:107 | KEEP |
| `recruitment_membership_history` | `public.group_members` | after insert | `app_private.recruitment_membership_history` | 202612050037_recruitment_group_history.sql:25 | KEEP |
| `v5_group_composition` | `public.groups` | after update | `app_private.v5_capture_group_composition` | 202612040020_v5_metrics.sql:31 | KEEP |
| `v7_market_group_event` | `public.groups` | after insert,update | `app_private.v7_market_milestone` | 202612070045_v7_market.sql:293 | KEEP |
| `attendance_revision` | `public.meeting_participants` | after insert,update | `app_private.bump_meeting_revision` | 202612020007_meeting_workflow.sql:303 | KEEP |
| `recruitment_later_checkin` | `public.meeting_participants` | after update | `app_private.recruitment_track_meeting` | 202612050037_recruitment_group_history.sql:73 | KEEP |
| `v7_no_overlapping_regular_attendance` | `public.meeting_participants` | before insert,update | `app_private.v7_legacy_booking_guard` | 202612070046_v7_booking_guard.sql:52 | KEEP |
| `vote_revision` | `public.meeting_votes` | after insert,delete | `app_private.bump_meeting_revision` | 202612020007_meeting_workflow.sql:301 | KEEP |
| `meeting_revision` | `public.meetings` | after insert,update | `app_private.bump_meeting_revision` | 202612020007_meeting_workflow.sql:299 | KEEP |
| `recruitment_first_verified` | `public.meetings` | after update | `app_private.recruitment_track_meeting` | 202612050037_recruitment_group_history.sql:70 | KEEP |
| `v7_no_overlapping_regular_confirmation` | `public.meetings` | before update | `app_private.v7_legacy_booking_guard` | 202612070046_v7_booking_guard.sql:50 | KEEP |
| `friend_points_chat` | `public.messages` | after insert | `app_private.friend_points_chat` | 202612090080_friend_group_points.sql:174 | KEEP |
| `v15_first_exchange` | `public.messages` | after insert | `app_private.v15_first_exchange` | 202612150138_v15_relationship_milestones.sql:54 | KEEP |
| `v16_group_message_push` | `public.messages` | after insert | `app_private.v16_enqueue_group_message` | 202612150144_v16_group_notifications.sql:137 | KEEP |
| `friend_chat_notice` | `public.notifications` | before insert | `app_private.filter_friend_chat_notice` | 202612090079_friend_group_matching.sql:390 | KEEP |
| `v16_separate_chat_push` | `public.notifications` | before insert | `app_private.v16_separate_chat_push` | 202612150144_v16_group_notifications.sql:162 | KEEP |
| `v16_count_departure` | `public.private_user_data` | after update | `app_private.v16_count_departure` | 202612150143_v16_pilot_funnel.sql:31 | KEEP |
| `notify_activity_report_review` | `public.reports` | after update | `app_private.activity_report_review_notice` | 202612090077_activity_report_review_notices.sql:15 | KEEP |
| `v15_close_room_on_report` | `public.reports` | after insert | `app_private.v15_close_unsafe_room` | 202612150137_v15_commitments.sql:343 | KEEP |
| `v16_moment_check_report` | `public.reports` | before insert | `app_private.v16_moment_check_report` | 202612150141_v16_group_moments.sql:238 | KEEP |
| `v16_moment_report_changed` | `public.reports` | after insert,update | `app_private.v16_moment_report_changed` | 202612150141_v16_group_moments.sql:250 | KEEP |
| `block_chat_policy` | `public.user_blocks` | after insert,delete | `app_private.bump_chat_policy` | 202612020008_chat_safety.sql:36 | KEEP |
| `block_lightning_participants` | `public.user_blocks` | after insert | `app_private.lightning_block` | 202612040023_lightning_participants.sql:237 | KEEP |
| `experience_public_block` | `public.user_blocks` | after insert | `app_private.experience_safety_block` | 202612080050_experience_safety.sql:84 | KEEP |
| `v15_close_room_on_block` | `public.user_blocks` | after insert | `app_private.v15_close_unsafe_room` | 202612150137_v15_commitments.sql:341 | KEEP |

### 부록 F. pg_cron 18개

| Cron job | Schedule | Defined | Class |
|---|---|---|---|
| `dongne-activity-start-reminders` | `*/5 * * * *` | 202612090076_activity_start_reminders.sql:34 | KEEP |
| `dongne-ai-budget-retention` | `23 2 * * *` | 202612100102_v121_ai_budget.sql:53 | UNKNOWN(연동) |
| `dongne-experience-maintenance` | `*/5 * * * *` | 202612020014_experience_maintenance.sql:82 | UNKNOWN(연동) |
| `dongne-experience-wishes` | `*/5 * * * *` | 202612080060_wish_alerts_and_repeat.sql:45 | UNKNOWN(연동) |
| `dongne-friend-group-commitments` | `*/5 * * * *` | 202612100089_friend_group_commitment.sql:416 | KEEP |
| `dongne-friend-group-match` | `*/10 * * * *` | 202612090079_friend_group_matching.sql:174 | KEEP |
| `dongne-kakao-transit` | `*/2 * * * *` | 202612040022_transit_worker.sql:132 | KEEP |
| `dongne-maintenance` | `* * * * *` | 202612020004_meetings.sql:222 | KEEP |
| `dongne-pilot-payments` | `* * * * *` | 202612100094_pilot_payment_activity.sql:384 | KEEP |
| `dongne-pilot-photo-cleanup` | `*/10 * * * *` | 202612100096_v12_pilot_operations.sql:212 | KEEP |
| `dongne-pilot-reminders` | `*/10 * * * *` | 202612100096_v12_pilot_operations.sql:76 | KEEP |
| `dongne-push-dispatch` | `* * * * *` | 202612170174_v173_push_operations.sql:67 | KEEP |
| `dongne-recruitment-maintenance` | `*/5 * * * *` | 202612050036_group_recruitment.sql:588 | UNKNOWN(연동) |
| `dongne-social-pods` | `*/5 * * * *` | 202612090066_social_pods.sql:484 | UNKNOWN(연동) |
| `dongne-v15-commitments` | `* * * * *` | 202612150137_v15_commitments.sql:361 | KEEP |
| `dongne-v16-group-social-retention` | `17 4 * * *` | 202612150144_v16_group_notifications.sql:266 | KEEP |
| `dongne-v173-push-delivery-retention` | `23 4 * * *` | 202612170170_v173_push_delivery.sql:352 | KEEP |
| `social-story-retention` | `17 * * * *` | 202612050027_social_stories.sql:113 | UNKNOWN(연동) |
