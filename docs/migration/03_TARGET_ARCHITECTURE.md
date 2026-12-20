# 03. 목표 아키텍처 (Phase 1.5 확정본)

> 기준선: main `8d119cf` (PR #47·#48 병합). 확정 결정 D-01~D-13([01 §5.1](01_PRODUCT_SPEC.md))이 기존 가설·제안보다 우선한다.
> 관측 사실 / 확정 결정 / 설계 제안 / 미결정을 구분한다. ID 체계: `F-` `C-` `TD-` `RM-` `T-` `OD-` `D-` `MT-`.
> **Clean Baseline(B) 채택은 OD-23으로 승인·확정됐다**(2026-12-20 Owner 결정, [phase2a/integration/strategy-comparison.md](phase2a/integration/strategy-comparison.md)). 단 신규 Supabase 프로비저닝 실행과 기존 환경 종료·데이터 삭제는 별도 승인 대상이며 아직 승인되지 않았다. 본 문서의 Baseline B 서술은 채택 확정 전제이며, Strategy A(전진 마이그레이션) fallback(§1)은 역사적 대안 기록으로만 유지한다. Feature는 총 63건(REQUIRED 45, F-62 복수 팀 관리·F-63 웹 표면 포함), OD는 총 23건(RESOLVED 2 / PARTIALLY_RESOLVED 15 / OPEN 5 / DEFERRED 1)이다([01](01_PRODUCT_SPEC.md) 정본).

## 1. 목표 구조 (확정 결정 반영)

| 컴포넌트 | 역할 | 근거 |
|---|---|---|
| SwiftUI 앱 | 유일한 정식 모바일 클라이언트. 유지 결정 모바일 기능 전부 구현·검증 후 Expo 모바일 제거. F-62 복수 팀 관리(목록·전환·추가 형성·탈퇴·해체·만료 표시, REQUIRED)는 C-51/C-52/C-65가 담당 | D-07, D-03 |
| Web App | F-63 웹 표면(REQUIRED): 사용자 유입·서비스 소개·가입·설치 전 체험·접근성 표면. 단순 콜백·법적 페이지만 남기지 않는다. 담당 계약 C-33/C-61/C-62, 웹 트랙은 Phase 7 | D-09 |
| Supabase Auth | 인증·세션. 전화 가입은 6자리 SMS OTP, 매칭 참여는 PASS 게이트 | D-04, D-05 |
| PostgreSQL/RPC/RLS | 비즈니스 규칙·트랜잭션·권한의 정본. **Baseline B 채택 확정(OD-23)** 신규 Clean Baseline + 신규 Supabase 환경(프로비저닝은 별도 승인 후) | D-06, OD-23, [02 §12](02_CODEBASE_AUDIT.md) |
| Edge Functions | 외부 공급자 및 서버 전용 작업(PASS, 사진, APNs 발송, 정리 워커) | 기존 경계 유지, 결제 Edge는 제외(D-08) |
| FastAPI | AI 기능 자체는 확정(F-17 AI 사진·F-51 AI 활동 추천, C-09/C-19 REQUIRED). 미결정은 공급자와 **구현 위치**(Edge/FastAPI/외부 API 중 택1)이며 OD-11에서 결정한다. FastAPI 채택 시에만 유지, 현 범위 확장 금지 | OD-11 |
| APNs | iOS 푸시 직접 전송. Expo Push 릴레이 임시안은 없다 | D-12 |
| Expo 모바일 | 전환 완료까지 동결된 참조 구현(계약·규칙·테스트 참조) | D-07 |

인증은 Supabase JWT Bearer + 서버 권한 검증이며 App Attest는 제외한다(D-11). 기존 Bundle ID 승계 의무가 없고 정식 Bundle ID는 프로비저닝 단계에서 확정한다(D-10). 웹 구현 기술은 현 단계에서 확정하지 않으며, 기존 Expo Web 재사용과 독립 웹앱 전환의 비교 작업(2B-07, 결정 게이트 Phase 2B)이 계획에 포함돼 있다. 2B-07 비교 기준: ① 계약 공유 방식(계약 패키지에서 웹 타입 생성·대조가 가능한가, §4.2), ② PASS 웹 흐름 재사용(PortOne CDN 로더·콜백을 그대로 쓰는가), ③ association 파일·법적 URL(약관/개인정보/지원)의 안정적 서빙, ④ 빌드·배포 독립성(Expo 모바일 제거 Phase 8과 웹 배포가 서로를 깨지 않는가), ⑤ 초대 랜딩→가입→앱 핸드오프(C-08/C-62) 연속성.

**Baseline 전략 게이트(OD-23)와 Strategy A fallback.** Baseline B(객체 선별 후 신규 환경에 Clean Baseline 구축) 채택은 OD-23으로 확정됐고, 실제 프로비저닝 착수는 별도 Owner 승인 후에만 가능하다(2C-01). Strategy A는 채택되지 않은 대안의 역사 기록이며, 그 내용은 다음과 같았다: 기존 Supabase 환경을 유지한 채 전진 마이그레이션으로 EXCLUDE 대상 객체를 제거·비활성화하고, 계약(C-01~C-71)과 도메인 규칙은 동일하게 적용하되, (a) 데이터 보존·행 수 대조·운영 사용 확인이 다시 필요해지고([04](04_REMOVAL_MANIFEST.md)의 baseline-EXCLUDE 항목 검증 열이 전진 마이그레이션 기준으로 복귀), (b) 구 액션 호환·업그레이드 테스트가 필요하며, (c) 신규 환경 프로비저닝은 하지 않는다. 어느 전략이든 계약 표면과 PASS 게이트·투표 규칙은 바뀌지 않는다.

백엔드 전면 재작성은 제안하지 않는다. 바꾸는 것은 (B 채택 시) Clean Baseline으로의 객체 선별·계약 재범위화([02 §12](02_CODEBASE_AUDIT.md)), 네이티브 인증 경계, APNs 전송 경로, Swift 서비스 계층, 웹 표면 역할이다. 재사용 규모 수치(테이블 REUSE 59+ADAPT 49 등)는 [02 §12](02_CODEBASE_AUDIT.md)의 잠정(provisional) 분류이며, app_private 함수 565개가 미분류라 재사용률은 Phase 2A 의존성 폐쇄 추출 후에만 확정된다(§9). 보안 자세(RLS deny-by-default, definer `search_path` 고정, mock 이중 게이트, 원장 dedupe)는 보존 자산이다.

**도메인 분리 원칙.** Team Formation(초대→선택→2인 팀→팀 프로필→팀 조건)과 Team Matching(후보 제시→개별 투표→상호 선택→4인 그룹)은 순차·독립 도메인이다(D-01/D-02). 가입 확정은 팀 형성을 암시하지 않고, 팀 조건 제출은 라운드 진입이 아니며, 초대 수락은 팀 확정이 아니다. 계약 네임스페이스도 Formation(C-06~C-08, C-13~C-17, C-51, C-52, C-65)과 Matching(C-19~C-21, C-27, C-53~C-57)으로 분리한다. D-01의 "팀 단위 조건만" 경계: 하드 자격(PASS·차단·연령)과 팀 조건(일정·활동·지역)만 매칭 입력이며, 개인 조건(예산·성별 선호·관계 목적 등)은 연기다. 목적(purpose)·점수 입력(관심사·거리)의 허용 여부는 OD-01에서 Phase 2B 계약 동결 전에 확정한다(A M-05).

## 2. 시스템 컴포넌트와 책임 경계

```text
SwiftUI 앱 (유일한 정식 모바일 클라이언트)          Web App (유입·소개·가입·체험·접근성)
 ├─ Supabase Auth (Google/Apple, 전화 OTP 6자리)      ├─ 같은 Supabase Auth·API 계약 공유
 ├─ RPC: 도메인별 타입 계약 (team_id 스코프)          ├─ 초대 랜딩·체험·앱 핸드오프 (C-61/C-62)
 ├─ Realtime: invalidation 전용 구독                  └─ 약관/개인정보/지원, association 파일
 └─ Edge Functions: PASS/사진/APNs (Bearer 인증)
PostgreSQL (Baseline B 채택 시 신규 Clean Baseline / 미채택 시 Strategy A 전진 마이그레이션): app_private + RLS + 트리거 불변조건 + pg_cron
Edge 워커: APNs 발송(C-60), 정리/교통 (Vault secret + heartbeat)
FastAPI: AI 기능은 확정, 구현 위치가 FastAPI로 결정될 때만 (OD-11)
외부 공급자: PortOne(PASS 전용), Apple, Google, SMS, APNs. Kakao Map/교통은 존폐 처분 미결정(C-69, OD-06/OD-12에서 Phase 2B 전 확정)
Expo 모바일: 동결 참조 구현. 기존 Supabase 환경: 동결 참조, 폐기는 별도 승인
```

책임 경계 원칙:
- **비즈니스 규칙의 정본은 DB다.** 상태 전이, 팀 상한 4(D-03), PASS 게이트(D-04), 투표·상호 선택, 예치/반환, 연령 게이트는 RPC/트리거가 강제하고 클라이언트는 표시와 입력만 담당한다.
- **클라이언트는 테이블을 직접 조회하지 않는다.** RPC + invalidation 전용 realtime + 컬럼 grant 패턴을 따른다.
- **서버 전용 작업과 공급자 비밀은 Edge에만 둔다.** PortOne은 PASS 공급자로만 남는다. 결제 채널 키·웹훅 secret(`PORTONE_PAYMENT_CHANNEL_KEY`/`PORTONE_PAYMENT_CHANNEL_MODE`/`PORTONE_WEBHOOK_SECRET`)은 baseline에 포함하지 않되, PASS와 공유하는 `PORTONE_API_SECRET`·`PORTONE_STORE_ID`는 PASS용으로 유지한다 — 이 둘을 "결제 env"로 지우면 PASS가 503이 된다(D-08, [04](04_REMOVAL_MANIFEST.md) RM-30 열거식 분리).
- **웹과 모바일은 같은 인증·API 계약을 소비한다.** 매칭 참여 PASS 게이트는 웹에서도 동일하게 서버가 강제한다. 웹에서 투표까지 허용할지는 D-09 범위를 넘는 제품 결정이므로 **OD-19 하위 항목**으로 분리해 Phase 2B에서 결정한다. 결정 전 기본값은 "웹은 가입·체험·초대까지, 매칭 본기능(후보·투표·상호 선택)은 앱"이며, 계약을 미리 열어 두지 않는다(보안 표면 확대 방지).
- **권한 등급**: `anon`(비인증) → `authenticated`(인증됐으나 가입 확정 C-12 전 — 프로필·약관 미완료일 수 있음) → `user`(가입 확정, PASS 미완료) → `user+PASS`(매칭 참여 가능). 등급과 별개로 계정 상태(`accountState`: 정상/제한/미성년/삭제 유예)가 있으며 C-50 capability가 함께 반환한다. 게이트 판정의 단일 출처는 C-50이며, 거부 시 구조화 오류 `PASS_REQUIRED` 등을 반환한다. 팀 양쪽 구성원 모두 PASS여야 팀이 라운드에 진입한다(D-04).
- **PASS 전 허용 범위(PASS-before-Formation)는 미결정이다.** D-04는 "매칭 참여 전 PASS"만 정한다. PASS 미완료 사용자가 프로필·초대·수락·팀원 선택·팀 조건 초안/승인까지 가능한지, 얼굴 확인(C-05)이 매칭 게이트에 포함되는지와 그 시점은 **OD-03에서 Phase 2B에 결정**하며 Phase 3/4를 차단한다. 아래 계약 표의 Formation 계약 Auth는 이 게이트 결정에 조건부다(기본 표기는 가입 확정 `user`이며, OD-03이 PASS 선행을 요구하면 해당 계약만 상향한다). 단, 팀 조건 초안 작성·승인 자체에 PASS를 요구하지 않는 것(C-20 draft/C-53=`user`, PASS 검사는 라운드 진입 시 한 번)은 D-04 해석으로 확정한다.

## 3. Swift 모듈 및 서비스 계층

현 `OnboardingService` 단일 프로토콜(23메서드, 동기 4개, 전체 모델 전달, 오류 6-case, 세션 없음)은 폐기하고 도메인별 서비스로 나눈다(TD-004). 화면(UI)은 유지·재사용하되 서비스 경계만 교체한다.

| 계층 | 구성 | 규칙 |
|---|---|---|
| App | `ReelApp`, 라우터(딥링크 전 phase 처리), 세션 복원 | phase 전이는 세션 상태의 파생값. 딥링크는 큐에 보관 후 적절한 phase에서 소비(TD-007) |
| Feature UI | 온보딩/팀/홈/채팅/프로필 등 화면 | 뷰는 서비스 프로토콜만 호출, 모델 전체를 서비스에 넘기지 않음 |
| Domain services | `AuthService`, `IdentityService`, `ProfileService`, `InviteService`, `TeamService`, `MatchingService`, `ChatService`, `CommitmentService`(약속/예치/체크인), `PushService`, `SafetyService` | 전부 `async throws`, DTO 입출력, 취소 전파 |
| Contract layer | RPC 액션별 Codable 요청/응답 + 검증 | Expo zod에 종속된 계약을 클라이언트 독립 계약으로 분리한다(§4.2, Phase 2). 액션 문자열은 계약 층 안에만 존재 |
| Transport | Supabase Swift 클라이언트 또는 REST 직접 호출, Edge/FastAPI HTTP | 토큰 주입, 재시도/백오프, 멱등 키, 타임아웃 일원화 |
| Session/cache | Keychain 세션, 계정 격리 캐시 | 쿼리 키 `[uid, scope, …]`, 계정 전환/차단/개인정보 리비전 시 전체 삭제(TD-014) |
| Demo | `Demo*Service` 구현체 일체 | `#if DEBUG \|\| REEL_DEMO` 격리 유지, Release 배제 CI 검사 유지. Demo bundle id 분리는 프로비저닝 시 정식 ID(D-10)와 함께 확정한다(현 단계 확정 아님) |

오류 체계(제안): `AppError`를 인증 만료/권한/검증/충돌(상태 전이 불가)/rate-limit/네트워크/취소/서버로 분류하고, 화면 문구는 분류별로 분리한다. `CancellationError`는 오류로 표시하지 않는다(TD-010). 서버 오류 코드(RPC가 반환하는 구조화 코드)를 계약 층에서 이 체계로 매핑한다.

세션: Supabase Auth, refresh token은 Keychain, 앱 재시작 시 복원, 가입 진행 상태는 서버 상태(가입 의도 바인딩)에서 재개한다. D-10으로 Bundle ID·세션 승계 의무가 없어 신규 환경 재로그인을 전제한다. 홈 상태는 전역 행동(PASS 미완료 등)과 팀별 상태 배열(최대 4팀)로 분리한다(C-43/C-51).

## 4. API Contract Matrix (C-01~C-71)

C-01~C-23은 현 `OnboardingService` 23메서드에 대응하고, C-24~C-49는 감사에서 신설한 계약, C-50~C-65는 Phase 1.5에서 D-결정으로 신설이 필요해진 계약, C-66~C-71은 리뷰(B M-8)에서 누락이 확인돼 신설한 계약이다. 전수 영향 검토 결과: **변경 31 / 무변경 11 / 폐기·보류 7(C-18 흡수, C-35 조건부, C-45~C-49) / 신규 22(C-50~C-71) = 총 71**. (C-35는 OD-11에서 FastAPI가 채택될 때만 baseline에 포함되므로 무변경에서 폐기·보류로 재분류했다.) 각 계약에 기존 구현, 목표 계약, 인증, 변경 이유(D-ID), 의존성, 검증 방법을 명시했다. Auth 표기: `anon`=비인증, `authenticated`=인증됐으나 가입 확정(C-12) 전, `user`=가입 확정(PASS 미완료 포함), `user+PASS`=가입 확정+서버 PASS 완료, `aal2`=운영자 MFA, `worker`=워커 secret, `internal`=서버 내부 이벤트(클라이언트 호출 불가). 모든 팀·매칭 계약은 `team_id`를 명시 인자로 받고, 최대 4팀 상한은 팀 확정(C-14) 한 지점의 원자 검사로만 강제한다(발송·수락 검사는 점유 없는 사전 안내 검사). Formation 계약의 Auth는 PASS 전 허용 범위 결정(OD-03, Phase 2B, Phase 3/4 차단)에 조건부다.

| Contract ID | Domain | Swift Method (목표) | Existing Endpoint/RPC | Target Contract | Auth | Gap/신설 사유 | Action/Phase |
|---|---|---|---|---|---|---|---|
| C-01 | 인증 | `AuthService.signIn(provider)` | Supabase `signInWithIdToken` google/apple (Expo `oauth-native.ts:53,77`) | Google/Apple + 전화 가입이 동일 계정 등급 모델로 수렴. 응답에 가입 여부만이 아니라 **capability 상태(C-50)** 포함. 로그인 직후 등급은 가입 확정 전이면 `authenticated`, 확정 후면 `user`/`user+PASS`다. 웹 OAuth(PKCE)와 Swift 네이티브가 같은 세션/가입 의도 계약 공유. Kakao·이메일 OTP는 베이스라인에 없음 | anon→authenticated/user | [변경] D-04, D-09, D-11 | 의존: C-02, C-24, C-50, C-63. 검증: 실공급자 로그인, 웹↔앱 동일 계정, 미인증 등급으로 매칭 API 거부 확인 |
| C-02 | 전화 OTP | `IdentityService.sendPhoneCode(phone)` | 없음 (이메일 OTP만) | **6자리 Supabase Auth SMS OTP로 확정** (4자리 UI·커스텀 OTP안 폐기). 발송 rate-limit/재전송 간격/번호 형식(E.164) 서버·공급자 정책 명시. 웹 가입도 동일 경로 | anon | [변경] D-05, D-04, D-09 | 의존: Supabase SMS 공급자, C-03. 검증: 실번호 발송, 재전송 간격·일일 상한, 웹/Swift 동일 동작 |
| C-03 | 전화 OTP | `IdentityService.checkPhoneCode(code)` | 없음 | 확인 성공=**인증 완료(`authenticated` 등급)**일 뿐 가입 확정도 PASS도 아님을 응답 타입으로 구분한다. 응답은 고정값이 아니라 **C-50 capability를 그대로 반환**한다 — 기존 PASS 완료 계정이 전화 OTP로 재로그인하면 `matchingEligible: true`일 수 있다. 자기신고 생일로 19세 보증하는 문서안 폐기 — 연령은 PASS(C-04)가 보증 | anon→authenticated | [변경] D-05, D-04 | 의존: C-02, C-50. 검증: 오답 시도 제한, 만료, PASS 미완료 계정의 매칭 계약 호출 시 `PASS_REQUIRED`, 기존 PASS 계정 재로그인 시 capability 일치 |
| C-04 | 본인인증 | `IdentityService.verifyIdentity()` | Edge `pilot-verification` + RPC `pilot_identity`, mock `mock_identity` | 등급 상승 계약으로 재정의: 서버 발급 시도→PortOne 검증→**계정에 PASS 상태 바인딩**+신원 다이제스트 중복 검사+미성년 서버 기록. 클라이언트 age/gender/phone 값 신뢰 금지(TD-005 유지). 완료 시 capability 재조회 유도. **PASS에 기록된 전화번호와 계정 전화번호가 다를 때의 허용 여부**와 그 경우 C-64 재바인딩 요구 여부는 미결정이며 OD-03/OD-05에서 Phase 3 전에 결정한다(결정 전에는 불일치를 조용히 바인딩하지 않고 불일치 상태를 반환). PASS 수행 시점(가입 확정 전 허용 여부)도 OD-03 게이트(Phase 2B)에 조건부다 | user→user+PASS (OD-03 조건부) | [변경] D-04 | 의존: Edge `pilot-verification`, C-50, C-64, C-70. 검증: 위조 값 거부, 동일 신원 중복 계정 차단, 미성년 재가입 차단, 실공급자 검증 |
| C-05 | 얼굴 검증 | `IdentityService.checkFace(photo)` | `pilot_face_review` 운영자 검토, mock `mock_face` | 문서안 유지: 운영자 검토 상태 조회가 기본, 자동 판정은 별도 결정 시 신설 | user / aal2(검토자) | [무변경] 없음 (단, 얼굴 검토가 매칭 게이트에 포함되는지와 확인 시점은 OD-03에서 Phase 2B 전에 확정해 C-50 `matchingEligible` 정의에 반영한다) | 의존: C-37, C-36, C-70. 검증: 검토 상태 전이, aal2 없는 검토 접근 거부 |
| C-06 | 연락처 회원 조회 | `InviteService.lookupMembers(phones)` async | 없음 (지인 차단은 `contact_privacy`) | 조회 결과에 "초대 가능 여부"를 **팀 컨텍스트**로 반환(어느 팀 슬롯/신규 팀인지, 상대의 팀 상한 도달 여부는 노출하지 않음). opt-in 회원만(C-67 토글), 해시 비교+rate-limit 유지. 최소 등급 `user`(가입 확정) — `authenticated`는 조회 불가 | user (최소) | [변경] D-03 | 의존: C-39, C-07, C-51, C-67. 검증: 열거 시도 제한, 비 opt-in 미반환, 상한 도달 상대 정보 비노출 |
| C-07 | 초대 발송 | `InviteService.sendInvites(targets)` | `v15_team_onboarding` invite (링크 토큰 방식) | 다중 초대 ≤5 유지 + **초대가 속할 팀 컨텍스트** 명시(신규 팀 형성용인지 기존 팀인지 — 2인 팀 확정 후 추가 초대는 불가하므로 사실상 신규 팀 단위 배치). 배치 단위 `invite_batch_id` 발급(C-65). 회원 Push/비회원 SMS 분기, 3분 재전송 서버 강제 유지. 웹 초대 발송도 동일 계약. 상한 검사는 **사전 안내 검사**다: 상한 도달 시 경고만 표시하고 슬롯을 점유하지 않으며 확정 보장은 없다(원자 검사는 C-14 한 지점). 최소 등급 `user` — SMS 비용이 발생하므로 `authenticated`는 발송 불가 | user (최소) | [변경] D-03, D-09 | 의존: C-06, C-26, C-65, SMS 공급자. 검증: 채널 분기, 재전송 간격, 배치 조회/취소, 상한 도달 시 경고 표시(점유 없음) |
| C-08 | 초대 조회 | `InviteService.previewInvite(token)` async | anon `v15_team_invite_preview` (상태/만료만) | 웹 랜딩(미설치/미가입)에서 동작하는 anon 계약으로 확장: 초대자 표시 범위, 팀 형성 초대임을 명시(매칭 초대 아님), 만료/소진 상태. 체험(C-61)으로 이어지는 진입점 | anon | [변경] D-09, D-03 | 의존: C-25, C-33, C-61. 검증: anon 열거 제한, 만료 토큰 응답, 웹 랜딩 렌더 |
| C-09 | AI 사진 | `ProfileService.makeAIPhotos(photo)` | 없음 | 문서안 유지 (얼굴 불변, 동일성 폐기 보고, AI 표기, 원본 보존). AI 기능은 확정(F-17 REQUIRED)이며 공급자·구현 위치만 OD-11 미결정 | user | [무변경] 없음 (공급자·위치 OD-11) | 의존: C-37, OD-11. 검증: 동일성 폐기 케이스, 원본 분리 저장 |
| C-10 | 관심사 통계 | `ProfileService.interestPeople(ids)` async | 없음 | 문서안 유지 (실수치 또는 표시 제거, 가짜 수 금지) | user | [무변경] 없음 | 의존: C-11. 검증: 집계 정확성, 소수 표본 비식별 |
| C-11 | 프로필 저장 | `ProfileService.saveProfile(dto)` | `save_profile` + 위치 액션 (`app-contract.ts:48`) | Swift/Web 공유 DTO. 웹 가입 퍼널에서 부분 저장(단계별) 허용하되 공개 범위는 동일 규칙. 선택정보 스키마는 문서안대로 별도 확정. 공개 범위 토글은 C-67 | authenticated/user | [변경] D-09 | 의존: C-12, C-37, C-38, C-67. 검증: 웹 저장→앱 조회 일치, 공개 범위 적용 |
| C-12 | 가입 확정 | `AuthService.completeRegistration(dto)` | 없음 (terms/mock_identity/mock_face/save_profile/set_location 분리 액션) | 원자적 확정 유지 + 반환값을 **계정 capability**로 교체(팀원 반환 폐기, §2 권한 등급). 확정≠PASS≠팀 형성임을 타입으로 분리. 약관·정책 동의 버전 기록(C-66)이 확정의 전제다. 웹/Swift 동일 멱등 키 규칙 | authenticated→user | [변경] D-04, D-09, D-03 | 의존: C-01/C-02/C-03 중 택1(인증 경로) + C-50 + C-66. **C-04(PASS)는 가입 확정의 선행조건이 아니다.** 검증: 중간 실패 시 부분 가입 없음, 중복 확정 멱등, 확정 직후 등급=user(PASS 미완료 가능) |
| C-13 | 초대 수락 대기 | `InviteService.acceptances()` 스트림/폴링 | `v15_team_onboarding status` 5초 폴링 | 배치/팀 컨텍스트별 수락자 목록. 복수 배치가 동시 진행 가능하므로 스트림/폴링 응답은 `invite_batch_id`로 구분. 푸시+재연결 복원 유지 | user | [변경] D-03 | 의존: C-07, C-14, C-59. 검증: 동시 2배치 상태 분리, 재연결 복원 |
| C-14 | 팀원 선택 | `TeamService.chooseTeammate(id)` | 없음 | 수락자 중 1명 선택 시 **팀 확정 + `team_id` 발급 + 양쪽 상한(≤4) 원자 검사**. 미선택자 통지·만료·taken 경합 유지. 상한 초과 시 `TEAM_LIMIT_REACHED` 구조화 오류. **슬롯 점유 검사는 이 확정 지점 한 곳의 원자 검사로 단일화**한다(발송 C-07·수락 C-15는 점유 없는 사전 안내 검사). 최소 등급 `user` | user (최소) | [변경] D-03 | 의존: C-13, C-51, C-52. 검증: 동시 선택 경합(§4.1 동시성), 5번째 팀 확정 거부, 상한-1에서 동시 확정 2건 중 1건만 성공, 미선택자 통지 도달 |
| C-15 | 초대 응답 | `InviteService.answerInvite(token, accept)` | `v15_team_onboarding` accept/decline | 수락=선택 대기 유지 + 응답에 배치/초대자 컨텍스트. 웹에서 수락 후 앱 핸드오프(C-62) 가능. 수락 시점 상한 검사는 **사전 안내 검사**로, 선택 대기 상태는 슬롯을 점유하지 않는다(점유·확정 검사는 C-14 원자 검사 한 지점) | user | [변경] D-03, D-09 | 의존: C-08, C-16, C-62. 검증: 중복 수락 멱등, 만료 응답, 웹 수락→앱 이어받기 |
| C-16 | 선택 대기 | `InviteService.waitForChoice(token)` | 없음 | 대기 대상이 `invite_batch_id`로 특정됨. 복수 배치 대기 동시 가능, 각각 독립 타임아웃/미선택 통지 | user | [변경] D-03 | 의존: C-15, C-59. 검증: 배치별 결과 분리, 타임아웃 통지 |
| C-17 | 팀 프로필 | `TeamService.saveTeamProfile(dto)` | 없음 | `team_id` 스코프 저장/조회. 상대 팀에 보이는 범위는 후보 제시(C-54) 단계와 상호 선택 후(C-56)로 차등. 최소 등급 `user` | user (최소) | [변경] D-03 | 의존: C-14, C-54. 검증: 타 팀 프로필 무단 조회 거부, 단계별 노출 범위 |
| C-18 | 팀원 일정 | `TeamService.teammateDays()` | 일반 availability만 존재 | **독립 계약 폐기.** "팀원이 고른 날"은 개인 조건 제출(F-29)의 잔재이며 D-01은 팀 단위 조건만 인정한다. 일정 협의는 팀 조건 초안(C-20)+팀원 승인(C-53)으로 흡수 | — | [폐기·보류] D-01 | 의존: C-20, C-53 (대체). 검증: 베이스라인에 개인 일정 제출 액션 부재 확인 |
| C-19 | AI 활동 추천 | `MatchingService.activityIdeas()` | 없음 | 추천 단위가 개인이 아닌 **팀**(`team_id`, 두 구성원 관심사). 산출물은 팀 조건(C-20)의 활동 후보로만 쓰이며 개인 조건으로 저장되지 않음. 폴백 기본 목록 유지. AI 기능은 확정(F-51 REQUIRED)이며 공급자·구현 위치만 OD-11 미결정 | user | [변경] D-01, D-03 | 의존: C-20, OD-11. 검증: 추천 실패 폴백, 타 팀 데이터 미사용 |
| C-20 | 팀 조건 draft / 라운드 진입 | `MatchingService.saveConditionsDraft(dto)`, `MatchingService.enterRound(teamID, version)` | `socialing` start_team/confirm/revise | **전면 재정의, 두 단계로 분리.** (1) `draft`: 팀원 누구나 일정·활동·지역만 작성·수정(예산/성별 선호/관계 목적 등 개인 조건 필드 제거), 버전 관리(수정 시 버전 증가+기존 승인 무효 C-53). PASS 없이 초안 저장 가능. (2) `submit/enterRound`: 양쪽 승인(C-53)+**양쪽 PASS**를 이 진입 시점에 한 번 검사해 라운드 진입 자격을 부여. draft 저장·승인은 라운드 진입이 아니다 | draft: user / enterRound: user+PASS (양쪽) | [변경] D-01, D-02, D-03, D-04 | 의존: C-17, C-38, C-50, C-53. 검증: 개인 조건 필드 거부, PASS 미완료 팀의 draft 저장 성공·enterRound 거부(`PASS_REQUIRED`), 버전 충돌 처리 |
| C-21 | 대기 추정 | `MatchingService.expectedWait()` | rematch waitHours (재추천 대기) | 불투명 탐색 ETA 폐기 → **라운드 일정 계약**으로 교체: 다음 라운드 시작/후보 제시 마감/투표 마감 시각 반환. 추정 불가 시 nil 숨김 원칙 유지. 라운드 일정 자체는 정보 조회라 `user`로 낮춘다(팀 스코프 진입·후보 상태는 C-27 `user+PASS`) | user | [변경] D-02 | 의존: C-54. 검증: 라운드 시각 정확성, 라운드 외 상태 응답 |
| C-22 | 팀원 프로필 | `TeamService.teammateProfile()` | 없음 (일반 프로필 조회는 존재) | `team_id` 스코프: 해당 팀 상대 구성원만 조회. 복수 팀 상대 프로필 혼선 방지, 공개 범위 동의(F-12) 유지 | user | [변경] D-03 | 의존: C-14, C-51. 검증: 비소속 팀 상대 조회 거부 |
| C-23 | 계정 삭제 | `AuthService.deleteAccount()` async throws | `delete_request` (`app-contract.ts:43`) | async 삭제 유지. (Baseline B 채택 시) 레거시 기록 보존 경계가 단순해지고, 실결제 기록 보존 의무가 사라짐(크레딧 원장 보존은 유지). 소속 팀/진행 중 라운드/그룹 처리 규칙 명시(팀 해산 C-52 연동), 삭제 유예 상태는 C-50 `accountState`에 표시, APNs 토큰 폐기(C-26), Apple revoke 유지 | user | [변경] D-06, D-08 | 의존: C-52, C-58, C-26, C-71. 검증: 삭제 후 PII 잔존 0, 팀 상대 통지, 원장 보존 |
| C-24 | 세션 복원 | `AuthService.restoreSession()` | Expo SecureStore 세션 | Keychain 복원 유지 + **Expo 세션 승계 없음**(신규 bundle id·신규 환경, 재로그인 전제). 웹 세션과 앱 세션은 같은 계정·등급을 보되 토큰은 분리. 가입 의도 재개는 서버 상태 기준 | user | [변경] D-09, D-10 | 의존: C-01, C-50, C-62. 검증: 재시작 복원, 계정 전환 캐시 격리, 웹 가입→앱 로그인 등급 일치 |
| C-25 | 딥링크 라우팅 | 라우터 전 phase 처리 | app-links 9경로, 구버전 리다이렉트 8개 | 신규 bundle id 기준 유니버설 링크/association 파일 신설(승계 없음). 경로는 팀/라운드/그룹 ID를 운반하되 토큰·전화번호 금지(§4.1 ID 스코핑). 구버전 `dongnefriend://` 호환은 베이스라인에서 제외(유입 측정 후 별도 결정) | anon/user | [변경] D-09, D-10 | 의존: C-08, C-33, C-59. 검증: 전 phase 딥링크 소비, 미설치 시 웹 폴백, ID 없는 매칭 링크 거부 |
| C-26 | 푸시 등록 | `PushService.register(apnsToken)` | `reconcile_push_installation`, `push_installations` | **APNs 디바이스 토큰** 계약으로 교체(Expo 토큰 형식 폐기). 토큰은 신규 bundle id(topic) 기준, 환경(sandbox/production) 구분, revision fence·목적지 허용목록 유지. 생명주기 명시: 알림 권한 상태(요청/거부/provisional) 기록, 환경(sandbox/production)·topic(=bundle id) 바인딩, 해제 조건(로그아웃·계정 전환·계정 삭제 시 토큰 폐기). **anon 사전 조정은 proof 없이는 등록 불가**로 확정한다 — 서버 발급 proof(챌린지) 없는 anon 등록 경로는 계약에서 제거(TD-021 보안 구멍을 남기지 않음) | user | [변경] D-12, D-10 | 의존: C-59, C-60. 검증: 실기기 등록, 토큰 회전, 계정 전환·삭제 시 이전 계정 토큰 무효, proof 없는 anon 등록 거부, 탈취 시나리오 |
| C-27 | 매칭 탐색/배정 | `MatchingService.searchState/matchResult` | `socialing` 라운드 RPC군 | **불투명 탐색 계약 폐기, 라운드 계약군으로 분해**: 후보 제시(C-54)·구성원별 투표(C-55)·상호 선택 결과/그룹 생성(C-56)·철회/재탐색(C-57). C-27은 라운드 상태 조회(팀 스코프: 대기/후보 제시/투표 중/상호 선택/미선택/만료)로 축소. 사진 비공개는 상호 선택 전까지 서버 강제. 결과 상태는 배정 확정/미배정/무응답/재고려 대기로 구분(C-56) | user+PASS | [변경] D-01, D-02, D-03, D-04 | 의존: C-20, C-53..C-57. 검증: 상태 전이 전수, 상호 선택 전 사진·신원 비공개, 차단 상대 후보 제외 |
| C-28 | 그룹 채팅/Moment | `ChatService` + Edge `group-moments` | `app_query('chat')`, `group_moments`, realtime invalidation | 계약 재사용 유지 + `group_id` 스코프 명시(복수 팀→복수 그룹 동시 존재). 그룹은 상호 선택(C-56)으로만 생성됨을 전제로 명시 | user | [변경] D-03 | 의존: C-56, C-58. 검증: 동시 2그룹 메시지 분리, 비구성원 접근 거부 |
| C-29 | 약속/동의 | `CommitmentService.propose/consent` | commitments RPC군 (마이그레이션 137, 142) | 문서안 유지: 최신 버전 4인 동의, 변경 시 초기화. D-02의 4인 그룹과 정합 | user | [무변경] D-02 확인 | 의존: C-28. 검증: 동의 초기화, 최신 버전만 예치 가능 |
| C-30 | 크레딧 예치/반환 | `CommitmentService.deposit/dispute` | `friend_commitment`, `v15_escrow`, 원장 `friend_points` | **크레딧 전용으로 축소**: 20C 예치/반환/몰수/이의, dedupe 멱등 유지. 카드 보증금 분기·PortOne 확인 후 확정 로직 삭제 | user | [변경] D-08 | 의존: C-29, C-41. 검증: 중복 차감 0, 판정 규칙, 결제 경로 부재 확인 |
| C-31 | GPS 체크인 | `CommitmentService.checkIn(location)` | checkin RPC, `checkin_challenges` | 문서안 유지 (창/반경/정확도 서버 판정) | user | [무변경] 없음 | 의존: C-30. 검증: 창·반경·정확도 경계값 |
| C-32 | 네이티브 인증 경계 | 전 Edge/FastAPI 호출 | 웹 Origin 게이트 | **Bearer JWT + 서버 인가로 확정, App Attest 제외**(D-11). Origin 게이트는 웹 표면 전용으로 축소. `pilot-payments` 브라우저 액션은 계약 자체가 폐기되므로 전환 대상에서 제거. `pilot-verification` env 결합(`DONGNE_PILOT_WEB_ORIGIN` 미설정 시 전면 403) 해소 유지. FastAPI 호출 경계는 OD-11에서 FastAPI 채택 시에만 존재(C-35). attestation 부재에 따른 남용 방어는 rate-limit·서버 인가로 대체 명시 | user | [변경] D-11, D-08, D-09 | 의존: C-01, C-33. 검증: 무Origin Bearer 통과, 웹 위조 Origin 거부, env 미설정 경보 |
| C-33 | 웹 표면 | 웹앱 (유입·소개·가입·체험) | `/auth-callback`, `/payment-return`, 초대 랜딩 | **최소 표면에서 취득·소개·가입·체험 표면으로 확장**: 소개/랜딩, 웹 가입(전화 OTP/OAuth), 초대 랜딩, 체험(C-61), 앱 핸드오프(C-62), 약관/개인정보/지원, association 파일. `/payment-return` 삭제. 웹은 Swift와 **같은 API 계약**을 소비하며 매칭 참여는 PASS 게이트 동일 적용. 웹 투표 허용은 OD-19 하위 항목(Phase 2B 결정)이며 결정 전 기본값은 웹=가입·체험·초대, 매칭 본기능은 앱이다. 웹 트랙은 Phase 7로 통일한다(구 6-8 착수분 포함) | anon/authenticated/user | [변경] D-09, D-08 | 의존: C-01..C-03, C-08, C-25, C-61, C-62. Phase 7. 검증: 웹 가입→앱 로그인 연속성, 초대 랜딩, 법적 URL 유효, 결제 복귀 경로 부재 |
| C-34 | 신고/차단 | `SafetyService.report/block` | 신고/차단 RPC군 | 문서안 유지. 차단 효과는 후보 제외(C-54)·그룹 닫기까지 서버 강제(의존성으로 명시) | user | [무변경] 없음 | 의존: C-54, C-28. 검증: 차단 상대 후보/노출 0, 캐시 리셋 |
| C-35 | AI 해석 | FastAPI EP-04~EP-06 | 현 계약 유지 | **조건부 계약**: AI 기능(C-09/C-19)은 확정이나 구현 위치는 OD-11에서 Edge/FastAPI/외부 중 택1. FastAPI 채택 시에만 baseline에 포함되며 그 경우 Bearer 전환, App Attest 요구 없음. 미채택 시 계약 자체가 소멸한다. [04](04_REMOVAL_MANIFEST.md) RM-09/RM-26과 동일 판정 | user | [폐기·보류] OD-11 채택 시에만 포함 (무변경 아님) | 의존: C-32, OD-11. 검증: 채택 시 무Origin Bearer·배포 경로, 미채택 시 baseline 부재 확인 |
| C-36 | 운영 콘솔 | 웹 유지 권장 | `/pilot-operations`, `/moderation` 등 | 웹 잔류 유지 + **결제/마켓 운영면 제거**, PASS·얼굴 검토 큐(C-04/C-05), 매칭 라운드 운영(**운영자 라운드 개설/마감 강제**를 별도 액션으로 명시 — 자동 라운드와 구분), 계정 제한/이의제기 심사(C-71)가 운영 계약에 포함됨을 명시 | admin/aal2 | [변경] D-08, D-09 | 의존: C-04, C-05, C-54, C-71. 검증: aal2 게이트, 검토 감사 기록 |
| C-37 | 프로필 사진 업로드/재인증 (F-16) | `ProfileService.uploadPhoto(photo)`, `requestPhotoChange(photo)` | Edge `pilot-verification` photo-upload + RPC `pilot_profile_photo`, 버킷 `profile-photos` SELECT 정책 3개 | 문서안 유지 (Edge 경유 업로드, 변경 시 재인증, 서명 URL). 업로드 액션은 Edge `pilot-verification`의 photo-upload/photo-status/photo-cleanup에 의존하므로 해당 액션은 보호 대상이다([04](04_REMOVAL_MANIFEST.md) 보호 목록) | user | [무변경] 없음 | 의존: C-09, C-11, Edge `pilot-verification` photo 액션. 검증: 직접 업로드 정책 부재, 재인증 전이 |
| C-38 | 활동지역/GPS (F-19) | `ProfileService.saveRegion(region)`, `updateLocation(coord)` | `/activity-region`, 위치 액션, `user_locations`(geography) | 개인 활동지역과 **팀 매칭 지역 조건(C-20)**을 별도 필드로 구분(개인 지역이 자동 매칭 조건이 되지 않음). 구·시·군 검증·GPS 분리 유지 | user | [변경] D-01 | 의존: C-11, C-20. 검증: 개인 지역 변경이 제출된 팀 조건을 바꾸지 않음 |
| C-39 | 지인 차단 (F-24) | `SafetyService.syncContactBlocks(hashes)` | RPC `contact_privacy`, `contact_blocks`(digest) | 문서안 유지 (해시 전송, 후보 제외 서버 강제). C-06 opt-in과 범위 분리 유지 | user | [무변경] 없음 | 의존: C-06, C-54. 검증: 차단 지인 후보 제외 |
| C-40 | 친구 목록 (F-25) | `InviteService.friends()` | `/friends`, RPC `v7_relationship` | "연결된 친구"와 **현재 팀 상대(복수)**를 구분 표시. 친구 목록에서 팀을 고르는 구 흐름(F-26)은 베이스라인에 없음 | user | [변경] D-03 | 의존: C-51. 검증: 팀 상대 표시 정확성, 차단 상대 제외 |
| C-41 | 크레딧 지갑 조회 (F-43) | `CommitmentService.wallet()` | RPC `friend_points`, `/friend-points` | 문서안 유지: 잔액·원장 조회 전용. **크레딧 구매/충전 계약은 신설하지 않음**(실결제 제외의 귀결) | user | [무변경] D-08 확인 | 의존: C-30, C-57. 검증: 잔액=원장 합계, 구매 경로 부재 |
| C-42 | 공동참석 후속 (F-45) | `SafetyService.followUp(...)` 계열 | 검증 참석 전제 후속 RPC군 | 문서안 유지 (검증 공동참석 전제, UUID 직접 제안 재도입 금지) | user | [무변경] 없음 | 의존: C-31. 검증: 미검증 관계 후속 거부 |
| C-43 | 홈 상태 (F-59) | `HomeService.state()` | 홈 상태 우선순위 규칙(Expo), `app_query` | 단일 다음 행동 → **전역 행동(PASS 미완료 등) + 팀별 상태 배열**로 교체. 팀마다 Formation/Matching/그룹 단계가 다를 수 있음을 DTO로 표현 | user | [변경] D-03, D-04 | 의존: C-50, C-51. 검증: 복수 팀 상태 조합 전수, PASS 게이트 행동 우선순위 |
| C-44 | 설정/알림 설정 (F-60) | `SettingsService.load/save`, `PushService.setPreviewPreference` | `/settings`, `/notifications`, RPC `push_preview_preference` | 문서안 유지 (미리보기 선호, 삭제 진입). 팀별 알림 음소거는 C-59에서, 연락처 opt-in·공개 범위 토글은 C-67에서 다룸 | user | [무변경] 없음 | 의존: C-23, C-26, C-67. 검증: 선호 저장/적용 |
| C-45 | 장소 혜택 교환 (F-44, UNDECIDED) | `BenefitsService.redeem(...)` | RPC `socialing_benefits`, `/benefit-redemption` | UNDECIDED 보조면을 (Baseline B 채택 시) Clean Baseline에 **싣지 않음**(Strategy A 시에도 비활성 유지, 재채택은 별도 결정). 채택 시 신규 계약으로 재제안(크레딧 차감 원자성은 그때 설계) | — | [폐기·보류] D-06, D-08 | 의존: 재채택 결정. 검증: 베이스라인 RPC 목록에 부재 확인 |
| C-46 | 공개 활동·프로그램 (F-46, UNDECIDED) | `ProgramsService.catalog/apply` | RPC `experience_catalog` 등, `/experiences` | 동상. 웹 표면(D-09)은 취득/가입/체험이지 프로그램 카탈로그가 아님 | — | [폐기·보류] D-06, D-09 | 의존: 재채택 결정. 검증: 동상 |
| C-47 | 공급자/파트너 운영 (F-47, UNDECIDED) | 웹 유지 권장 | RPC `experience_partner`, `/experience-operations`, `/experience-partners` | 동상. 운영 콘솔(C-36)은 PASS/얼굴/라운드 운영으로 한정 | — | [폐기·보류] D-06 | 의존: 재채택 결정. 검증: 동상 |
| C-48 | 사람 탐색 (F-55, UNDECIDED) | `DiscoveryService.people(scope)` | RPC `v82_people`, `/people` | 동상. 후보 제시는 라운드(C-54) 안에서만 일어나며 독립 탐색 계약 없음 | — | [폐기·보류] D-06, D-02 | 의존: 재채택 결정. 검증: 동상 |
| C-49 | 기존 기록 조회 (F-56, UNDECIDED) | `RecordsService.legacyRecords()` | 기존 모집·번개·스토리 읽기 RPC군 | **Baseline B 채택 시 신규 환경에는 기존 기록이 존재하지 않으므로 계약 자체가 성립하지 않음**(Strategy A 채택 시에는 기존 기록 접근 범위를 OD-23 결정과 함께 재평가). 구 환경 기록 접근이 필요하면 별도 이관 결정 필요 | — | [폐기·보류] D-06 | 의존: 이관 결정. 검증: 신규 환경 데이터 부재 확인 |
| C-50 | 인증·권한 | `AuthService.capability()` | 없음 (신설) | **Capability/자격 상태 조회**: `authTier`(anon/authenticated/user/user+PASS), `accountState`(정상/제한/미성년/삭제 유예), PASS 완료, 얼굴 상태, `matchingEligible`, 부족 항목 목록. 모든 게이트 거부의 공통 근거. `matchingEligible` 정의는 얼굴 게이트 포함 여부와 PASS 전 Formation 허용 범위(OD-03, Phase 2B 결정)에 조건부다 | authenticated/user | [신규] C-01/C-12 응답에 묻으면 웹·앱·재개 시점마다 판정이 갈라짐. 게이트 판정의 단일 출처 필요 | Phase 2B 설계, 3 구현. 검증: 계약 테스트 + 게이트/경합 케이스 |
| C-51 | 팀 형성 | `TeamService.myTeams()` | 없음 (신설) | **내 팀 목록**(F-62 복수 팀 관리의 조회 진입점): 활성 팀 ≤4, 팀별 단계(형성/조건/라운드/그룹), 상한 사용량. 활성 팀 정의(해산/만료/그룹 종료 후 산정)와 동일 상대 중복 팀 허용은 OD-02에서 Phase 2B 불변조건 확정 전에 결정하며, 결정 후 DTO를 확정한다(미정 표시를 DTO에 남기지 않음) | user | [신규] 기존 계약 전부 단수 팀 전제. 다중 팀(D-03)의 조회 진입점이 없음 | Phase 4. 검증: 계약 테스트 + 게이트/경합 케이스 |
| C-52 | 팀 형성 | `TeamService.leave/dissolve(teamID)` | 없음 (신설) | **팀 생명주기**: 나가기/해산/상대 이탈 처리, 진행 중 라운드·그룹·예치에 대한 연쇄 규칙, 상대 통지 | user | [신규] `disconnect` 액션은 있으나 다중 팀·라운드·예치 연쇄 의미가 정의돼 있지 않음 | Phase 4. 검증: 계약 테스트 + 게이트/경합 케이스 |
| C-53 | 매칭 | `MatchingService.approveConditions(teamID, version)` | 없음 (신설) | **팀 조건 승인**: 상대가 작성한 조건 draft 버전(C-20)에 대한 팀원 승인/반려. 승인 자체는 `user`로 가능하고 PASS 검사는 라운드 진입(C-20 enterRound) 시점에 한 번만 수행한다. 양쪽 승인+양쪽 PASS일 때만 라운드 진입 자격 | user | [신규] 팀 단위 조건(D-01)은 "누가 정했는가"가 계약 문제. 개인 조건 각자 제출(F-29)의 대체재이며 C-20 단독으로는 한 명이 일방 결정 가능 | Phase 5. 검증: PASS 미완료 팀원 승인 성공, 진입 시점 PASS 검사 1회, 버전 불일치 승인 거부 |
| C-54 | 매칭 | `MatchingService.candidates(teamID)` | 없음 (신설) | **후보 제시**: 라운드 단위 후보 팀 목록, 팀 프로필·조건 요약, 사진 비공개, 제시 마감 시각. 후보 상한은 정책 기본값 ≤3(`candidate_limit` 기본 3, 1~5 가변 — 마이그레이션 134:5). **제외 규칙(서버 강제)**: ① 공유 구성원이 있는 팀 쌍(A+B 팀과 A+C 팀) 제외(현행 `v15_pair_fit` 134:194의 구성원 교집합 검사 보존), ② 차단 쌍(C-34 신고/차단, C-39 지인 차단) 중 하나라도 걸리는 팀 쌍 제외, ③ 이미 그룹 중인 팀·진행 중 라운드 팀 제외, ④ 동일 팀 쌍 재제시는 현행대로 24시간 내 재제시 금지(134 후보 생성의 24h 제외)를 기본으로 하고 조정은 OD-01(Phase 2B 동결 전) | user+PASS | [신규] C-27 문서안은 불투명 탐색이라 후보 DTO가 없음. D-02로 후보 제시가 1급 계약이 됨 | Phase 5. 검증: 공유 구성원 쌍·차단 쌍·24h 내 동일 쌍 후보 부재, 후보 수 상한 |
| C-55 | 매칭 | `MatchingService.vote(teamID, candidateID, choice)` | 없음 (신설) | **구성원별 투표**: 구성원 각자가 선택 후보 집합을 제출한다(복수 선택 가능, 제출 상한 5개 — 140:258; 후보 상한 ≤3과는 별개). **집계 규칙(현행 코드 기준)**: 팀 선택 = 구성원 2인 모두 제출했고 두 제출 집합 모두에 해당 후보가 포함됨(`v15_unanimous` 134:350-356). 명시적 거절 액션은 없고, 제출 집합에 없는 후보는 그 구성원의 미선택이다. 1인 찬성+1인 미선택이면 팀 선택이 아니다. 마감 전 수정 제출 가능(upsert), 마감 후 제출 거부. 팀원 선택 내용 공개는 현행대로 상호 공개(`partnerSelected` 134:526)이며 변경 시 OD-01 | user+PASS | [신규] 투표는 팀 단위가 아니라 구성원 단위(D-02). 기존 `round_choices`는 개인 조건 모델에 묶여 있어 팀 조건·다중 팀 스코프로 재정의 필요 | Phase 5. 검증: 1인 찬성+1인 미선택 시 팀 미선택, 마감 미투표, 마감 후 수정 거부, 멱등 제출 |
| C-56 | 매칭 | `MatchingService.matchOutcome(teamID)` | 없음 (신설) | **상호 선택 결과/그룹 생성**: 상호 선택 = 양 팀 모두 팀 선택 성립(양 팀 전원 찬성, 134:473). 복수 상호 선택 간선이 경합하면 `v15_choose_pairs`(134:233-248, 475)가 팀당 한 쌍만 배정하며, **배정되지 않은 상호 선택 쌍은 그룹이 되지 않는다**(결과는 미배정으로 통지). 배정 확정 시에만 4인 그룹+공통 일정 개설. 마감 의미: 전원 응답 시 조기 마감, 마감 시각 도달 시 미응답 팀은 무응답(NO_RESPONSE) 처리(140 `v15_close_round` 최종본). 결과 상태 구분: 배정 확정/미배정/무응답/재고려 대기(REVIEW_REQUIRED, C-57)/재탐색(REMATCH) | user+PASS | [신규] 그룹 생성 트리거가 계약으로 명시돼 있지 않음. C-28은 그룹 존재를 전제할 뿐 | Phase 5. 검증: 복수 상호 선택 경합 시 한 쌍만 배정, 미배정 상호 쌍 그룹 미개설, 마감 미투표 결과 상태 |
| C-57 | 매칭·크레딧 | `MatchingService.withdraw/rematch(teamID)` | 없음 (신설) | **철회/재탐색**: 라운드 철회, 미배정 후 재탐색 신청. 현행 의미(140 재고려): 상대 팀이 전원 찬성한 후보가 남아 있는 팀은 재고려 대기(REVIEW_REQUIRED)가 되고, 재탐색은 양쪽 구성원이 동일 비용·대기 quote에 동의할 때만 성립하며 비용은 각자 부담·각자 차감한다. 비용 사전 고지 DTO 포함. 수치·상한 조정은 OD-01/OD-04(Phase 2B 동결 전) | user+PASS | [신규] 재탐색 비용(F-33)이 C-21/C-27에 흩어져 있고 크레딧 지출 계약이 없음(D-08로 지출 경로는 크레딧만 남음) | Phase 5. 검증: 계약 테스트 + 게이트/경합 케이스 |
| C-58 | 그룹 | `ChatService.groupLifecycle(groupID)` | 없음 (신설) | **그룹 생명주기**: 48h+연장 투표/정족수, 종료, 장기 전환, 만료 시 채팅·예치 처리 | user | [신규] F-38에 대응하는 계약이 C-01..C-49에 없음(C-28은 채팅만) | Phase 6. 검증: 계약 테스트 + 게이트/경합 케이스 |
| C-59 | 알림 | `PushService.inbox()` | 없음 (신설) | **알림 인박스+페이로드 계약**: 종류별(초대/선택/후보/투표 마감/상호 선택/그룹) `team_id`·`round_id`·`group_id` 운반, 목적지 허용목록, 팀별 음소거, 읽음 처리 | user | [신규] C-44는 설정뿐, C-26은 토큰 등록뿐. 다중 팀에서 알림 컨텍스트가 없으면 오라우팅됨. 현행 `push-contract.ts`의 목적지 검증은 클라이언트 측이라 서버 계약으로 승격 필요 | Phase 4. 검증: 계약 테스트 + 게이트/경합 케이스 |
| C-60 | 알림(내부) | (서버 내부) APNs 발송 워커 | 없음 (신설) | **APNs 발송 워커 계약**: 발송 큐 claim, APNs HTTP/2 전송, provider token(.p8) 발급·회전·topic(=bundle id) 바인딩, sandbox/production 환경 불일치(`BadDeviceToken`) 처리, 410 `Unregistered` 시 토큰 즉시 폐기, collapse-id/thread-id는 `team_id` 기반(다중 팀 알림 묶음), 만료·우선순위 지정, 재시도 상한·중복 방지, heartbeat. Communication Notifications entitlement는 Xcode 타깃 이전(RM-21)과 연동. **웹 푸시는 하지 않는다**(웹 알림은 인박스 C-59 조회로만) | worker | [신규] C-26은 등록만 다룸. Expo 발송기(`exp.host`) 교체(D-12)의 서버 측 계약이 없음 | Phase 2C 골격, 4 완성. 검증: 계약 테스트 + 게이트/경합 케이스 |
| C-61 | 웹 | 웹 체험 세션 | 없음 (신설) | **웹 체험 세션**: anon 체험 상태(예시 팀/후보 흐름), 실사용자 데이터 비노출, 가입 전환 시 상태 인계 범위 | anon | [신규] D-09의 "체험"은 C-33 표면만으로 부족하고, 실후보 노출 없는 체험 데이터 계약이 필요. 폐기된 둘러보기(F-54)의 재도입과 구분 명시 | Phase 7 (범위 OD-19, 웹 투표 허용은 OD-19 하위 항목 Phase 2B 결정). 검증: 계약 테스트 + 게이트/경합 케이스 |
| C-62 | 웹·인증 | 웹→앱 핸드오프 코드 | 없음 (신설) | **웹→앱 핸드오프**: 초대 토큰+가입 진행 상태를 앱으로 넘기는 1회성 코드, 만료/재사용 방지, 미설치 시 웹 계속 | anon/user | [신규] C-25 딥링크는 경로만 다룸. 웹 가입(D-09) 후 앱에서 등급·초대가 이어지는 계약이 없음 | Phase 7. 검증: 계약 테스트 + 게이트/경합 케이스 |
| C-63 | 인증 | `AuthService.linkAccount(...)` | 없음 (신설) | **계정 연결**: 연결 시나리오 3종을 명시한다. ① 전화 계정→OAuth 추가: 로그인된 전화 계정에 Google/Apple 자격을 연결, 정본은 기존 계정. ② OAuth 계정→전화 추가: 로그인된 OAuth 계정에 전화 OTP로 번호를 연결(Supabase 전화 인증은 기존 OAuth 계정에 자동 연결되지 않으므로 명시 절차 필요), 정본은 기존 계정. ③ 양쪽 모두 PASS 완료 후 충돌: 신원 다이제스트가 이미 다른 계정에 바인딩돼 있으면 병합하지 않고 구조화 오류로 거부하며 운영자 심사(C-36/C-71)로 넘긴다. PASS 전화번호와 계정 전화번호 불일치 정책은 OD-03/OD-05에서 Phase 3 전에 결정 | user | [신규] D-04/D-05/D-09로 진입 경로가 3개가 되며 중복 계정·PASS 중복(C-04)과 충돌. 기존 계약에 연결 개념 없음 | Phase 3. 검증: 시나리오 ①② 연결 후 동일 계정·등급 유지, ③ 충돌 거부, 중복 계정 생성 방지 |
| C-64 | 본인인증 | `IdentityService.changePhone/reverify()` | 없음 (신설) | **신원 변경/재인증**: 전화번호 변경 시 PASS 재바인딩, PASS 만료·재검증, 등급 강등/복원 규칙. 현행 Edge `pilot-verification`의 identity-change-* 액션에 의존하므로 보호 대상이다. C-04 전화번호 불일치 시 재바인딩 요구 여부는 OD-03/OD-05 결정(Phase 3 전)에 따름 | user | [신규] C-04는 최초 인증만 다룸. 번호 변경이 등급 우회 경로가 되지 않으려면 별도 계약 필요(현행 Edge `identity-change-*` 액션의 계약화) | Phase 3. 검증: 계약 테스트 + 게이트/경합 케이스 |
| C-65 | 팀 형성 | `InviteService.batches()` | 없음 (신설) | **초대 배치 관리**: 배치 목록/상태, 개별 취소·재발송, 만료 처리 | user | [신규] C-07은 발송, C-13은 수락 대기일 뿐. 다중 배치 동시 진행(D-03)에서 관리 계약이 없음 | Phase 4. 검증: 계약 테스트 + 게이트/경합 케이스 |
| C-66 | 동의 | `AuthService.policyConsent()` | `v12_policy_acceptances`(마이그레이션 092:19), consent 액션(092:93-100) | **약관·정책 동의 버전 기록**: 현재 정책 버전·약관/개인정보 URL 조회, 동의 기록(버전 단위), 버전 상향 시 재동의 게이트. 가입 확정(C-12)의 전제이며 C-12 내부에 흡수하지 않는다 | authenticated/user | [신규] 동의 기록 객체는 재사용 대상인데 계약이 없어 웹·앱 재동의 판정이 갈라질 수 있음 | Phase 3 (설계 2B). 검증: 버전 상향 시 재동의 요구, 미동의 가입 확정 거부 |
| C-67 | 개인정보 설정 | `SettingsService.contactOptIn/disclosureScope` | `contact_privacy` RPC(지인 차단 목록), 프로필 공개 범위 동의(F-12) | **연락처 opt-in + 공개 범위 토글**: 연락처 조회(C-06)에 노출될지 여부(opt-in, 기본값 정책 명시), 프로필 공개 범위 단계 토글. 지인 차단(C-39)과 범위 분리 유지 | user | [신규] C-06이 opt-in을 전제하는데 설정 계약이 없고, 공개 범위 동의 토글도 계약 부재 | Phase 3(공개 범위)·4(opt-in 검증). 검증: opt-in 해제 시 C-06 미반환, 공개 범위 단계별 노출 |
| C-68 | 크레딧(내부) | (서버 내부) 크레딧 획득 이벤트 | `v15_credit_policy`(136:19-20), `v15_credit_record`(136:27) | **크레딧 획득 내부 이벤트 명세**: 사유별 금액·일일 상한(환영 100/채팅 5/미션 5/참석 30/메모리 10/반복 20 등 정책표), dedupe 키, 사용자 단위 일일 상한은 팀 간 공유(복수 팀에서도 합산). 클라이언트 호출 불가, 서버 도메인 이벤트에서만 발생. 수치 조정은 OD-04 | internal | [신규] 획득 규칙이 서버 내부라는 이유로 계약이 없었으나, 복수 팀·일일 상한 상호작용과 dedupe는 명세가 필요함 | Phase 4(환영)·5·6. 검증: 중복 지급 0, 일일 상한 팀 간 합산, 정책표 대조 |
| C-69 | 교통 | `CommitmentService.transit(...)` / 워커 | Edge `transit-refresh`, `_shared/kakao-transit.ts`, TransitConsent | **교통/Kakao Map 처분 계약(조건부)**: 존폐를 OD-06/OD-12에서 Phase 2B 전에 확정한다. 채택 시에만 baseline에 포함되며, 그 경우 교통 조회·동의·워커 갱신 계약을 확정한다. 미채택 시 Edge·공급자 키·동의 UI를 함께 제외한다([04](04_REMOVAL_MANIFEST.md) RM-34의 Kakao Map 별도 결정과 동일) | user/worker | [신규] §2 외부 공급자에 확정처럼 표기됐으나 계약도 존폐 결정도 없음 | Phase 2B 처분 결정, 채택 시 Phase 6 구현. 검증: 처분 기록, 미채택 시 baseline·env 부재 |
| C-70 | 본인인증 | `IdentityService.passAttemptStatus()`, `facePreviewURL()` | Edge `pilot-verification` face-preview(108), identity-change-status(119), pass-attempt | **PASS 시도 상태 조회 + 얼굴 미리보기 서명 URL**: 진행 중 PASS 시도 상태(시작/검증 중/실패/만료), 얼굴 미리보기 단기 서명 URL 발급(권한·만료 명시) | user | [신규] 현행 Edge 액션이 있으나 계약화되지 않아 C-04/C-05 재개 흐름이 정의되지 않음 | Phase 3. 검증: 시도 만료·재시도, 서명 URL 만료·타인 접근 거부 |
| C-71 | 계정 제한 | `SafetyService.restrictionStatus/appeal()` | `v12_allowed` capability(092:59) | **계정 제한/이의제기**: 제한 상태·사유 분류·해제 조건 조회(C-50 `accountState`와 연동), 이의제기 제출, 운영자 심사(C-36). 미성년·삭제 유예 상태 표시 포함 | user / aal2(심사자) | [신규] 제한 계정 상태가 등급 모델에 없어 게이트 거부를 설명할 계약이 없음 | Phase 3(상태·조회)·6(이의제기 운영 완성). 검증: 제한 계정 매칭 거부 사유 표시, 이의제기 전이 |

### 4.1 횡단 계약 규칙

- **요청/응답 타입**: 계약 패키지의 스키마가 정본이며 Swift Codable DTO와 웹 타입은 거기서 생성·대조한다(§4.2). 응답 검증 실패는 서버 오류와 구분해 로깅한다.
- **오류 taxonomy**: 서버는 구조화 오류 `{code, message, details?}`를 반환하고 클라이언트는 `code`로만 분기한다. 분류: 인증(`UNAUTHENTICATED`/`SESSION_EXPIRED`), 권한 등급(`PASS_REQUIRED`/`FACE_REVIEW_PENDING`/`ADMIN_REQUIRED`/`ACCOUNT_RESTRICTED`/`REGISTRATION_INCOMPLETE`), 검증(`VALIDATION_FAILED`), 상태 충돌(`INVALID_STATE`/`VERSION_CONFLICT`/`ROUND_CLOSED`/`INVITE_EXPIRED`/`ALREADY_SELECTED`), 상한/자격(`TEAM_LIMIT_REACHED`/`NOT_ELIGIBLE`/`BLOCKED_RELATION`), 자원(`INSUFFICIENT_CREDITS`), 제한(`RATE_LIMITED`), 서버(`INTERNAL`/`PROVIDER_UNAVAILABLE`). 폐기 액션은 `ACTION_RETIRED`로 명시 거부한다.
- **멱등성**: 부작용 계약(C-07/C-12/C-14/C-20/C-23/C-30/C-55/C-57)은 클라이언트 생성 멱등 키(UUID) 필수. 서버는 (계정, 액션, 키)로 결과 스냅샷을 보존한다. 크레딧 `(owner,dedupe)` 패턴을 유지·확장한다.
- **동시성**: 팀 상한 경합은 팀 확정(C-14) 트랜잭션 한 지점에서 양쪽 사용자 행 잠금 후 활성 팀 수 재계산으로 막는다(상한-1에서 동시 확정 2건 중 1건만 성공). 발송·수락 검사는 점유 없는 사전 안내 검사다. 투표 마감은 서버 시각 단일 판정, 상호 선택 배정(`v15_choose_pairs`)과 그룹 생성은 단일 트랜잭션 + (라운드, 팀 쌍) 유일 제약, 조건 승인은 버전에 바인딩한다. 팀 선택 집계는 양 구성원 제출 집합의 교집합(C-55)이다.
- **버전 관리**: Baseline B 채택 시(OD-23) 계약은 v1부터 시작하고 구 액션 호환을 유지하지 않는다(Strategy A 채택 시 호환·업그레이드 규칙을 OD-23 결정과 함께 확정). 파괴적 변경은 새 액션 또는 `contractVersion` 상향으로만 하고, 클라이언트 최소 버전 게이트를 둔다. Swift와 Web이 같은 버전을 소비한다.
- **ID 스코핑**: 팀·라운드·그룹·초대 배치는 불투명 UUID로만 운반한다. 전화번호·토큰·좌표는 알림 페이로드/URL에 넣지 않는다. 팀 컨텍스트가 필요한 알림에 `teamId`가 없으면 발송을 거부하고, 딥링크 진입 시 서버 상태를 재조회한다.

### 4.2 계약 정본 분리 (Phase 2)

Expo Zod에 종속된 계약을 클라이언트 독립 계약으로 분리하는 작업을 Phase 2에 포함한다. 실측: zod 사용 파일 72개, 스키마 선언 318건, `JsonRpc` 58종, 정적 추출 가능한 (RPC,액션) 쌍 91개이며 액션이 변수로 전달되는 호출은 액션 유니온 타입을 함께 파싱해야 한다. 요청 본문은 TS 타입뿐인 경우가 많아 요청/응답 비대칭이 있다.

채택안: 계약 패키지(예: `contracts/`)에 액션별 요청/응답 zod 스키마 + 오류 코드 + 멱등/인증 등급 메타데이터를 두고, `z.toJSONSchema`로 JSON Schema를 산출해 Swift Codable 생성·대조와 웹 타입 추론으로 전파한다. refine/transform 손실분은 검증 규칙 목록으로 명시하고 양쪽 단위 테스트로 고정한다. 유지 결정된 계약(C-01~C-44 중 폐기 제외 + C-50~C-71, 단 C-35/C-69는 조건부)만 추출하며, 구 액션 호환 스키마는 Baseline B 채택 시 만들지 않는다(D-06/OD-23). 작업 분해는 [05](05_MIGRATION_PLAN.md) Phase 2A/2B를 따른다.

## 5. 인증·인가·세션·오류 처리

- 인증: Supabase Auth. Google/Apple + 전화 OTP 6자리(D-05)가 정식 가입 경로이고(Kakao·이메일 OTP 제외), PASS는 매칭 참여 게이트다(D-04). 권한 등급은 `anon → authenticated(가입 미확정) → user(가입 확정) → user+PASS`이며, 계정 상태(제한/미성년/삭제 유예)는 등급과 별도로 C-50이 반환한다. PASS 전 Formation 허용 범위와 얼굴 게이트 포함 여부는 OD-03(Phase 2B 결정, Phase 3/4 차단)에 조건부다. 네이티브 인증은 JWT Bearer + 서버 권한 검증, App Attest 제외(D-11). 운영자는 MFA(aal2) 유지.
- 인가: DB가 정본이다. RLS deny-by-default + definer RPC 내부 검사(`auth.uid()`, `is_admin`, 공개 범위 동의)를 클라이언트가 우회할 수 없어야 한다. anon RPC 11개는 rate-limit/열거 방어를 스테이징에서 검증한다(TD-020).
- 세션: Keychain 보관, 자동 갱신, 계정 전환 시 캐시·이미지 캐시 전체 삭제(TD-014). 가입 의도는 UID+세션 바인딩으로 재개한다.
- 오류: §3 오류 체계. 네트워크 재시도는 멱등 계약에만, 지수 백오프+상한. 취소는 오류 표시 없이 전파한다.
- 관측성: 현재 Swift 로깅 0건이다. PII를 제외한 구조화 로깅/크래시 수집을 도입하되, 전화번호·위치·토큰은 기록하지 않는다. 공급자(Sentry 등)는 OD-16.

## 6. 핵심 도메인 상태 전이와 무결성

서버가 강제하는 불변조건이며, Swift는 이 전이를 표시만 한다. 규칙 수치는 현행 문서/코드 기준이고 충돌 항목은 OD로 분리했다.

- **Team Formation** (D-03): 다중 초대 ≤5(회원 Push/비회원 SMS)→수락/거절/만료→초대자가 수락자 중 1명 선택→2인 팀 확정(`team_id` 발급, 양쪽 상한 ≤4 원자 검사)→미선택자 통지/해제→팀 프로필·팀 조건 등록. 불변조건: 구성원 정확히 2명, 사용자당 활성 팀 최대 4개, 동시 생성에서도 상한 초과 불가, 팀 데이터는 구성원만 접근. 활성 산정·해체·탈퇴·만료와 중복 팀 허용은 OD-02 미결정이다.
- **Team Matching** (D-01/D-02): 팀 조건 draft 작성(버전 관리, `user`)→팀원 승인(C-53, `user`)→라운드 진입 시 양쪽 PASS 확인 1회(C-20 enterRound, D-04)→후보 선정·제시(공유 구성원 쌍·차단 쌍·동일 쌍 24h 재제시 제외, 후보 상한 정책 기본값 ≤3, 사진 비공개)→구성원 개별 투표(팀 선택=양 구성원 제출 집합에 모두 포함, `v15_unanimous` 134:350-356)→양 팀 전원 찬성 시 상호 선택 성립(134:473), 복수 간선 경합 시 `v15_choose_pairs`가 한 쌍만 배정하고 미배정 상호 쌍은 그룹이 되지 않음→배정 확정 시 4인 그룹+공통 일정 개설. 마감 미투표는 무응답 처리, 재고려 대기에서 양쪽 동의 시 크레딧 재탐색(F-33, C-57). 복수 팀 동시 매칭·일정 충돌과 집계 세부 조정은 OD-01(Phase 2B 동결 전) 미결정이다.
- **그룹 수명**: 48시간 + 24시간 연장(정족수 3 vs 4 충돌, OD-10), 종료/장기 전환. 채팅 정책 리비전과 차단 시 방 닫기 트리거가 안전 불변조건이다.
- **약속/예치**: 제안 버전이 바뀌면 기존 동의는 무효. 최신 버전 4인 동의 후에만 예치 가능. 예치 20C는 원장 dedupe로 중복 차감 방지, 반환/몰수는 체크인 판정과 이의제기 결과에 종속. 실현금 결제는 없으며(D-08) PortOne은 PASS 전용이다.
- **체크인**: 시간 창·반경·위치 정확도는 서버가 판정한다. 클라이언트 GPS 값만으로 참석을 확정하지 않는다.
- **계정 삭제**: 삭제 요청→유예/확정→스토리지 객체 정리, 크레딧 원장 기록은 보존 의무와 삭제 의무의 경계를 OD-14로 확정한다(실결제 기록 보존 의무는 D-08로 소멸). APNs 토큰 폐기와 Apple revoke(TD-022) 포함.

## 7. Mock/Demo/Production 격리

- Demo 서비스는 `#if DEBUG || REEL_DEMO` 격리와 Release 배제 CI 검사를 유지한다. Demo 전용 스킴을 만들고, Demo bundle id 분리는 프로비저닝 시 정식 ID(D-10)와 함께 확정한다(TD-009).
- 서버 mock은 이중 게이트(`runtime.mock` + 로컬 fixture 인가 행)를 유지하고, 운영 체크리스트에 mock=false·인가 행 부재 확인을 넣는다(TD-029).
- 설정 게이트: staging/production 미설정 fail-closed, 비밀 키 번들 차단을 Swift에도 포팅한다(Expo `lib/config.ts:15-58` 동등).
- Demo/테스트 fixture는 유효한 개발·검증 수단이므로 유지한다. 삭제 대상이 아니다([04](04_REMOVAL_MANIFEST.md) 원칙).

## 8. 테스트 계층과 배포

| 계층 | 대상 | 기존 자산 | 목표 |
|---|---|---|---|
| DB 통합/업그레이드 | 마이그레이션·RPC·트리거 | integration 56파일, CI DB 샤드 | 그대로 유지, 신규 계약마다 케이스 추가 |
| 계약 테스트 | RPC 액션 DTO/오류/멱등 | Expo zod 스키마, unit 규칙 | Swift 계약 층 테스트로 포팅, 액션 전수 대조 |
| Swift 단위 | 상태 전이·검증·캐시 격리 | Model 36 + Service 15 = 51개 (UI 4개는 아래 행, 합계 55개) | 미시험 영역([02](02_CODEBASE_AUDIT.md) Swift 감사) 확장 |
| Swift UI | 핵심 여정 | UI 4개 | 가입→초대→팀→매칭→채팅→동의→예치→체크인 여정 |
| Edge/FastAPI | 웹훅·워커·AI | edge 테스트, pytest 37 | CI에서 실행, NOT_RUN 해소 |
| 실기기/공급자 | PASS/APNs/Apple/PortOne | CONFIG_REQUIRED | OD-16 게이트로 검증, mock 결과를 운영 검증으로 표기 금지 |

배포: 스토어 릴리스만(OTA 없음). 정식 Bundle ID와 Apple Developer 설정은 프로비저닝 단계에서 확정한다(D-10). CI 설계(fail-closed gate, 고위험 Full CI, Release 데모 배제)는 유지하고 Expo 모바일 종속 단계만 제거 Phase에서 교체한다. Branch Protection은 D-13으로 선택 사항이며 배포·마이그레이션 게이트가 아니다. CI 추가 성능 최적화는 전환 완료까지 보류한다.

## 9. 재사용 vs 재설계

| 구분 | 항목 |
|---|---|
| 재사용 (REUSE/ADAPT) | (Baseline B 채택 시) 선별 객체([02 §12.2](02_CODEBASE_AUDIT.md) **잠정 분류**: 테이블 REUSE 59+ADAPT 49, RPC REUSE 36+ADAPT 27 — app_private 함수 565개 미분류라 재사용률은 Phase 2A 의존성 폐쇄 추출 후 확정되며, 팀 프로필/팀 조건 저장소 같은 신설 객체가 ADAPT에 섞여 있어 신설분은 REUSE/ADAPT가 아니다), 라운드 투표·상호 선택 로직, 크레딧 원장 규칙, 통신 알림 Swift 확장, Demo 격리, CI planner/gate, integration 테스트 유효 시나리오, cleanup-legacy, app-links 생성 |
| 이전 (MIGRATE) | Expo feature 계약(zod→Codable), 계정 격리 캐시 규칙, 세션 저장 규칙, 푸시 fence 규칙, unit 규칙 테스트, e2e 여정, 예시 자산 (Expo 디자인 토큰·컴포넌트는 OD-17 확정으로 폐기되어 이전 대상이 아니며, UI/UX 정본은 `ios/` 내부 SwiftUI 디자인 체계다) |
| 재설계 (REBUILD/REDESIGN) | 디스패처 계약 2종, Swift 서비스 프로토콜→도메인 서비스, 네이티브 인증 경계, APNs 푸시, 웹앱 표면(유입·가입·체험), 복수 팀 상태 모델, 루트 도구 체인(제거 Phase) |
| 결정 후 판단 | Baseline 전략 채택·프로비저닝(OD-23, Phase 2A 종료 결정·2B/2C 차단), 보조면 기능(OD-06), AI 공급자·구현 위치(OD-11 — AI 기능 자체는 확정), UNKNOWN 객체 처분(OD-12 — AI 포함 단일 원칙: 동결 전 결정하거나 미포함+후속 추가 가능을 명시), 웹 구현 기술·웹 투표 허용(OD-19, 2B-07 비교·Phase 2B 결정), 교통/Kakao Map 존폐(C-69, OD-06/OD-12) |
