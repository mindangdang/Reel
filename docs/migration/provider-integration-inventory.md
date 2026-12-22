# 외부 공급자 통합 인벤토리 — R8 이관 기준

> 기준선: `origin/main` `71a6466da06f7c5073b746c12ca6863bdb4817df` (PR #79 병합, 2026-12-20).
> 목적: R1~R7 내부 Vertical Slice가 실제 공급자에 막히지 않도록 기존 코드·계약·재사용 후보를 고정하고, 실제 연결을 R8, 스테이징·실기기·공식 Gate 인수를 R9로 분리한다.
> 관련 정본: [05_MIGRATION_PLAN.md](05_MIGRATION_PLAN.md), [06_EXECUTION_ROADMAP.md](06_EXECUTION_ROADMAP.md), [Phase 2A 공급자 인벤토리](phase2a/web-providers/provider-inventory.md), [PortOne 의존성 분리](phase2a/web-providers/portone-dependencies.md), [APNs 이식 분리](phase2a/push/apns-transition.md).

## 판정 원칙

- 코드·SDK import·환경 변수 이름의 존재는 운영 설정 증거가 아니다. 대시보드·콘솔·계약·실호출 증거가 없으면 운영 상태는 `UNKNOWN` 또는 `CONFIG_REQUIRED`로 둔다. Phase 2A 기준 `CONFIGURED_VERIFIED`는 0건이다.
- `reuse_candidate`는 SwiftUI/Clean Baseline에서 그대로 복사할 수 있는 코드와, 규칙·상태머신·테스트 시나리오만 이식할 후보를 구분한다. Expo/React Native 코드는 원칙적으로 규칙 이식 원본이다.
- R1~R7에서는 공급자 독립 포트, 서버 소유 상태, 결정적 fake, contract test만 구현한다. 실제 SDK·자격·콜백·실번호·실기기 호출은 R8/R9에서 수행한다.
- fake·mock·데모 성공은 `LOCAL_COMPLETE` 증거일 뿐 `PROVIDER_INTEGRATED`나 공식 Phase/Gate 완료가 아니다.
- 신규 Supabase 프로비저닝, 공급자 계약·자격 발급, 비용 발생, 개인정보 처리 범위 확정, 기존 환경 종료·삭제는 각각 별도 Owner 승인 대상이다.

## 1. 공급자별 인벤토리

| provider | existing_path | existing_contract | reuse_candidate | legacy_dependency | test_strategy | integration_wave | blocker |
|---|---|---|---|---|---|---|---|
| Supabase Auth (세션·JWT) | `frontend/src/infrastructure/supabase/client.ts:27-61`, `frontend/src/lib/api.ts:47-90`, `backend/app/core/auth.py:37-53`, `infrastructure/foundation/supabase/config.toml:22-29`, `ios/Reel/Networking/FoundationAPIClient.swift:58-125` | D-11 Supabase JWT Bearer + 서버 인가, App Attest 제외. 가입·PASS·얼굴·자격 상태와 capability 분리. 로컬 foundation은 signup/anonymous 비활성, 진단 RPC만 공개 | PKCE, Keychain 세션, foreground refresh, 계정 전환 캐시 격리, fail-closed 규칙 이식. `auth-intent.ts` 의도 게이트·nonce 규칙과 Swift API client 재사용 | `active()` 9조건 합성 게이트는 PASS 미완료 가입 상태를 표현 불가. Kakao·이메일 OTP는 RM-34/35, mock 계정은 로컬 전용 | R1 fake issuer/로컬 세션으로 만료·회전·계정 전환·capability·RLS 계약 테스트. R8/R9 실제 프로젝트 세션 수명·refresh 확인 | 내부 계정·세션 R1, 실제 호스팅 연결 R8, 검증 R9 | Auth 대시보드 provider·redirect·세션 수명·자동 연결 정책 UNKNOWN. PSD-02 세부 계약, 신규 프로비저닝 승인 |
| SMS OTP (전화 가입) | 실제 발송 코드 없음. 이메일 OTP만 `frontend/src/features/social-profile/useOnboardingAuth.ts:62-66`; Swift 계약 `ios/Reel/Onboarding/OnboardingService.swift:45-47`, 데모 `OnboardingDemoService.swift:36-44` | D-05 6자리 Supabase Auth SMS OTP. 응답은 세션+capability, PASS 미완료와 구분 | 발송 코드 재사용 없음. 로그인 경로 계정 자동 생성 금지, 가입 의도 바인딩, 6자리 Swift UI 규칙만 이식 | PASS 전화번호와 계정 전화번호 바인딩 무검사, 중복 신원 기준 재정의 필요 | R1 fake sender로 만료·오답·시도 제한·재전송·열거 응답 균일성 테스트. R8 sandbox/실발송, R9 실기기 수신 | 포트·상태 R1, 공급자+Supabase phone provider R8 | SMS 공급자 계약·발신번호·비용·남용 제한 OD-05, PSD-07 수치, 대시보드 설정 UNKNOWN |
| 초대 SMS | 발송 코드 없음. Swift 계약 주석 `ios/Reel/Onboarding/OnboardingService.swift:54-59`; Expo 토큰 보관 `frontend/src/lib/pending-friend-invite.ts` | 미가입 번호는 초대 링크 SMS, 가입 번호는 Push. 명시 수락 전 자동 팀 생성 금지, 재전송 간격 서버 강제, 회원 여부 열거 방지 | 토큰·pending 초대 동기화 규칙 이식. 발송 자체는 신규 | 레거시 그룹 초대와 TO-BE 팀 초대 의미 차이. Push는 APNs 신규 구축과 결합 | R2 fake sender로 회원/비회원 분기·재전송·만료·열거 응답 테스트. R8 실제 SMS/APNs, R9 실기기 | 포트·분기 R2, 실제 발송 R8 | SMS 계약, 초대 도메인·Universal Link, PSD-07 수치, 전화번호 보존 기간. **SAFE-R2D-08(P1): 미가입 번호 초대는 차단 중 SMS 발송·unblock 후 토큰 부활 경로가 남아 실 SMS 활성화와 Gate 2 주장을 차단한다. canonical phone identity(Gate 2/R8) 해결 전 실제 provider 연결 금지** ([r2-client-contract.md](r2-client-contract.md) §0.1) |
| Google 로그인 | `frontend/src/features/social-profile/oauth-native.ts:37-55`, `oauth.ts:66-88`, `lib/auth-config.ts:130-138`; Swift `AuthProvider.google`와 `OnboardingService.signIn(with:)`만 존재 | 네이티브 ID token → Supabase `signInWithIdToken`, 웹 PKCE. 가입 의도 분리, 첫 신원은 명시적 가입 전환 게이트 | 의도 바인딩·취소 구분·계정 선택 강제 규칙 이식. Swift Google SDK 통합은 신규 | Expo bundle ID·scheme·pilot origin 종속. 최종 Bundle ID 결정 전 OAuth 클라이언트 확정 불가 | R1 fake provider로 의도·취소·첫 신원·계정 충돌 테스트. R8 실계정, R9 실기기 | 포트 R1, Google Cloud+Supabase provider R8 | Google Cloud 프로젝트·클라이언트·audience·skip-nonce 결정 UNKNOWN, Bundle ID |
| Apple 로그인·서버 알림·revoke | `oauth-native.ts:57-125`, Edge `pilot-apple-events`, Swift `AuthProvider.apple`만 존재. 계정 삭제 revoke 호출 없음 | 해시 nonce를 Apple에, raw nonce를 Supabase에 전달. 최초 이름 캡처 후 덮어쓰기 금지. 삭제 시 revoke는 B4 설계만 존재 | nonce 쌍·이름 캡처·콜백 검증 규칙 이식. Swift AuthenticationServices 신규 구현 | Apple Developer·App ID·키·refresh token 보유 주체 UNKNOWN. Expo bundle ID 종속 | R1 fake provider로 nonce·취소·첫 신원 테스트. R8 서버 알림 등록·revoke 실계정 삭제, R9 실기기 | 포트 R1, Apple/Supabase 등록·revoke R8 | Apple Developer 셋업 부재(D-10), Bundle ID, 키 보관·revoke 승인 |
| PortOne PASS | 서버 `infrastructure/supabase/functions/pilot-verification/identity.ts:17-58`, `index.ts:124-160`; Expo `PassNative.tsx`, `pass-attempt.ts`, `PilotSignup.tsx:45-131`; Swift `verifyIdentity()` 프로토콜만 존재 | 시도 UUID·15분 TTL 발급 후 클라이언트 실행, 서버가 PortOne identity verification을 조회해 확정. PortOne Webhook 없음(레거시 identity/face relay webhook `infrastructure/supabase/functions/verification-webhook/index.ts`는 운영 차단 상태로 R10 제거·등록 실태 UNKNOWN), 콜백 불신, CI/DI 미수집, fail-closed | 서버 룩업 바인딩·전화 정규화·시도 상태머신·다이제스트 중복 차단·번호 변경 규칙 이식. Swift SDK는 신규 선정 | PASS 자격이 가입 초기 상태에 묶여 OD-03 매칭 전 게이트 표현 불가. 결제와 CDN·env·모니터링·CSP 공유, PASS 보호 목록 유지 | R1 fake adapter로 발급·만료·중복·미성년·번호 불일치·pending 상태 테스트. R8 TEST→LIVE 실여정, R9 실기기 | 상태·포트 R1, 계약·채널·Secret·SDK R8 | 계약·채널·env UNKNOWN/CONFIG_REQUIRED, 중복 기준·미성년 기록·만료/재검증 OD-03, 웹 PASS OD-19 |
| 얼굴 인증 (판정) | 외부 공급자 없음. 운영자 검토 DB/RPC `202612100095_v12_verification.sql`, Edge `pilot-verification/index.ts:88-122`, Swift `FaceStepView.swift:191`, `OnboardingService.checkFace` | 제출→PENDING→운영자 승인/재제출. 현행은 PASS 선행, 승인 사진이 프로필 사진으로 설정됨 | 제출·대기·재제출·교체 시 승인 무효화·AAL2 미리보기·감사 상태머신 이식 | 인증 원본과 공개 프로필 사진이 동일 객체라 Q8/B9 분리 원칙과 충돌. Swift 동기 판정 UI와 비동기 PENDING 계약 불일치 | R1 상태 전이·pending UI·원본 비공개·타인 접근 거부 테스트. R8 판정 방식 확정 후 운영 절차 또는 공급자 실판정, R9 검증 | 상태·저장 분리 R1-B, 판정 방식·실연동 R8 | 운영자 검토 유지 vs 자동 공급자 도입 미결정, 보존 기간·재심사 범위, PASS/얼굴 순서 |
| 사진 콘텐츠 검증 | `infrastructure/supabase/functions/memory-photos/jpeg.ts:3-12`, `pilot-verification/index.ts:99-110` | JPEG 디코드·재인코딩으로 메타데이터 제거, 크기 상한. 얼굴 존재·본인 일치·AI 생성 여부는 검사하지 않음 | 메타데이터 제거·크기 상한 로직 이식 후보 | `memory-photos` 모듈 결합, 버킷 정책 CONFIG_REQUIRED | R1 비JPEG·과대·메타데이터 입력 거부/제거, 인증/공개 저장 분리 테스트 | 내부 구현 R1-B. 외부 검출 도입 시에만 R8 | 없음(내부). 사진 형식 검증을 얼굴 판정으로 오인 금지 |
| APNs 직접 발송 | 구현 없음. Swift 권한 요청만 `HomeView.swift:332`, `MeView.swift:108`, `FinishStepViews.swift:565`; 토큰 등록·entitlements 없음 | D-12 직접 APNs, C-26 등록/C-59 인박스·페이로드/C-60 워커. hex token+환경+topic, 동기 오류 매핑, provider token 운용 필요 | 권한 요청 UI와 Expo Push의 공급자 독립 규칙만 재사용 | 신규 구축. B6 설계 미착수 | R0~R2 fake transport로 claim/fence/retry/재인가/dedupe, R8 reason→상태 매핑, R9 sandbox/production 실기기 표시·탭 재조회 | outbox 설계 R0, 생산자 R2/R4/R5, 실제 APNs R8, 실기기 R9 | B6, Apple Developer·Bundle ID·키·entitlements OD-16/18/21, Android/FCM·badge 의도 UNKNOWN |
| Expo Push (기존) | Edge `push-dispatch/index.ts:9-14`, `_shared/push-worker.ts`, `_shared/push-delivery.ts`, `frontend/src/lib/push.ts:55-105`, DB `202612170170/172/173` | job→기기별 delivery, 라이브 payload 재구성·발송 직전 재인가, claim/lease/fence, at-least-once. team_id/round_id 운반 없음 | claim/fence/retry, 토큰 fence, payload 상한·검증, 목적지 허용목록·탭 재조회, worker 인증·heartbeat 규칙 이식 | Expo token·ticket/receipt·오류 문자열·EAS project ID는 EXPO_ONLY, RM-16/33. config_error terminal·외부 중복 창 재결정 필요 | 기존 push-delivery/contract/registration 테스트를 APNs 계약으로 포팅, fake sender 경합·lease·재인가 테스트 | 내부 outbox 재구현 R0~R2, Expo 발송기 재사용 안 함, 제거 R10 | 운영 cron/Vault/token/실기기 표시 UNKNOWN, payload 개인정보 최소 필드 B3/B6/B9 |
| 지도·지역 (MapKit/CoreLocation) | `ios/Reel/Onboarding/RegionStepView.swift:2,56,325,350-404`, `ios/Reel/Team/TeamPlanViews.swift:2,383,544-561` | 구·시·군 지역 선택, GPS 거부 시 수기 입력, 지역과 정확한 좌표 분리. OS 프레임워크라 별도 키 없음 | Swift 지역 UI·검색·자동완성 재사용 | Expo location 코드는 Swift로 대체. 정확한 GPS는 매칭 입력·점수화 금지, 원본 영구 보존 금지 | 지역 토큰·GPS 거부·근사 위치·늦은 응답 경합 테스트, R9 실기기 권한 흐름 | 지역 R1-B, 팀 plan R2, 약속 표시 R5. R8 공급자 연동 불요 | GPS 일시 보존·정확도·로그 비노출·좌표 저장 범위 B9 잔여 |
| Kakao 대중교통 | `infrastructure/supabase/functions/_shared/kakao-transit.ts:3-4`, `transit-refresh/index.ts:20-21`, 관련 RPC | 좌표쌍→최소 이동시간 캐시, 기본 off, timeout과 OK/NO_ROUTE/UNAVAILABLE 분류 | timeout·상태 분류·캐시 fence 패턴을 이동시간 포트로 재사용 가능 | TransitConsent·좌표쌍 캐시가 레거시 도메인과 결합. C-69 조건부 | fake fetch 상태 매핑·캐시 만료·킬 스위치 테스트. 채택 시 R8 실제 호출 | 존폐는 Gate 2 전 결정, 채택 시 내부 포트 R5/R6·실제 호출 R8, 미채택 시 R10 제거 | C-69 존폐 OD-06/OD-12 미결정, 키·호출 CONFIG_REQUIRED/UNKNOWN |
| 장소 추천 | 추천 엔진 없음. 근접 자산은 정적 `lightning_venues` 시드와 MapKit 이름 검색뿐 | Q13 정확한 시각·장소 시스템 추천, 알고리즘·최종 확정 방식 미결정 | 정적 후보 풀 패턴과 MapKit 검색·표시만 후보 | lightning 도메인 자체가 OD-06 처분 대상일 수 있음 | 내부 후보 포트·규칙 폴백·미합의 시 약속 유지 테스트. 공급자 채택 시 R8 계약 테스트 | 내부 인터페이스·폴백 R5, 외부 공급자 채택 시 R8 | PD-Q13-2/4, 공급자 미선정이라 R8 범위 UNKNOWN |
| AI 프로필 사진 | Swift `OnboardingService.makeAIPhotos`, `AIPhotoView.swift:233`, 데모 `OnboardingDemoService.swift:214-221`; 서버 구현 없음 | 얼굴 불변, 배경·조명·구도 변경, 동일성 비교 후 달라진 결과 폐기·장수 보고, AI 표기, 원본 선택 가능 | Swift 화면·프로토콜·결과 타입 재사용. 데모 색보정은 폴백/플레이스홀더만 | 없음. 원본과 AI 결과 공개·보존 정책 미확정 | 동일성 폐기·원본 분리·AI 표기·실패 시 원본 폴백 테스트 | 기존 프로토콜·비활성 폴백 유지 R1-B/C(OD-11 결정 전 신규 AI 구현 금지), 생성·동일성 공급자 R8, 진실성 검증 R9 | OD-11 공급자·모델·임계·비용, B9 공개·보존 정책 |
| AI 활동 추천·FastAPI LLM | Swift `activityIdeas()`·데모 고정 목록·기본 보기 폴백; `backend/app/api/routes.py`, `backend/app/llm/*`, `backend/app/core/settings.py:88-107` | 추천 단위는 팀, 산출물은 팀 조건 활동 후보로만 사용, 실패 시 기본 보기. FastAPI는 보조면 의도 해석용이며 F-17/F-51 호출 경로 없음 | Swift 프로토콜·폴백, 구조화 출력 검증·rate-limit·예산·allowlist 가드 패턴 후보 | FastAPI 채택 여부는 OD-11/C-35 조건부. 프로덕션 배포 경로 없음 | 타 팀 데이터 미사용·입력 범위·실패 폴백 테스트. 채택 시 Bearer·무Origin·예산 테스트 | 기존 폴백 유지 R2/R4(OD-11 결정 전 신규 AI 구현 금지), 실제 AI/FastAPI 채택 시 R8 | OD-11 구현 위치·모델·데이터 범위·비용, B9 추천 데이터 정책 |

| Supabase Storage·Realtime·운영 관측 | Storage `frontend/src/components/photos.tsx:45`, `infrastructure/supabase/functions/group-moments/index.ts:58`, `memory-photos/index.ts:39`; Realtime `frontend/src/features/chat/useGroupChat.ts:64-79`; Sentry 경계 `frontend/src/lib/monitoring.web.ts:12`; pg_cron/Vault 전제 `infrastructure/supabase/functions/_shared/worker-auth.ts:1` | private 버킷·서명 URL, postgres_changes 구독 후 재조회, 관측 이벤트 최소화. 버킷 정책·Realtime publication·cron/Vault 등록·Sentry 프로젝트는 CONFIG_REQUIRED/UNKNOWN | 서명 URL 만료·재인가, 구독은 힌트·본문은 재조회라는 규칙 이식 | 레거시 버킷·테이블 결합, 운영 등록 실태 UNKNOWN | R1/R5 로컬 저장·구독·재조회·접근 거부 테스트. R8 실제 버킷·publication·cron/Vault·관측 연결, R9 실기기 | 내부 저장·재조회 경계 R1/R5, 실제 운영 연결 R8 | 프로비저닝 승인, 버킷·보존 정책, 운영 UNKNOWN 조회 |

## 2. R1~R7 내부 포트 경계

공급자 어댑터는 도메인 상태를 직접 소유하지 않는다. 내부 서비스가 시도·명령·결과·오류·멱등성·재인가를 소유하고, 어댑터는 승인된 외부 호출과 정규화된 결과 반환만 담당한다.

| 경계 | 내부 서비스가 소유 | R8 어댑터가 담당 | 금지 사항 |
|---|---|---|---|
| 계정·세션 | 계정 상태, capability, 세션 epoch/revoke, Keychain 저장, 계정 전환 격리 | Google/Apple/Supabase Auth 실제 교환과 콜백 | 클라이언트 콜백만으로 가입·자격 확정 |
| 전화·초대 SMS | 시도/초대 상태, 만료·재전송·열거 응답, 수신자 참조와 보존 | SMS 발송과 공급자 오류 정규화 | 전화번호 원문을 로그·분석 이벤트에 기록 |
| PASS·얼굴 | PASS/얼굴 상태 분리, 시도 바인딩, 미성년·불일치·pending, 매칭 게이트 합성 | PortOne 룩업, 얼굴 판정자 호출 또는 운영 검토 연결 | 인증 원본을 후보에게 공개, PASS 완료를 초대·팀 형성 전제로 사용 |
| Push | outbox, recipient 재인가, team/round/group ID, dedupe, 인박스·음소거 | APNs token·provider token·HTTP/2 전송과 reason 매핑 | payload에 불필요한 개인정보 포함, 탭 시 재조회 없는 목적지 신뢰 |
| 지도·장소 | 지역 단위 조건, 후보·추천 상태, 약속 확정 상태 | 채택 시 장소·교통 공급자 조회 | 정확한 GPS를 매칭 입력·점수화에 사용, 원본 GPS 영구 보존 |
| AI | 입력 범위, 결과 채택·폐기, AI 표기, 원본 보존, 폴백 | 채택 시 생성·추천·동일성 판정 호출 | OD-11 결정 전 실사용자 데이터 전송, AI 결과를 본인 확인 원본으로 대체 |

## 3. R8 진입 체크리스트

R8은 아래가 모두 확인된 공급자부터 개별 착수한다. 하나가 막혀도 다른 공급자의 R1~R7 로컬 완료 상태는 되돌리지 않는다.

1. Gate 2(B10) 공식 판정과 해당 Slice의 B3/B4/B9 입력 확정.
2. 신규 환경 프로비저닝 승인과 staging/production 분리, secret 보관·회전 방식 확정.
3. 공급자 계약·계정·채널·키·발신번호·Bundle ID·도메인 등 자격과 비용 승인.
4. 개인정보 처리 항목·보존 기간·국외 이전·위탁 범위와 사용자 고지 확정.
5. sandbox/TEST 환경, 실패·재시도·콜백 서명·재인가·감사 로그 테스트 계획.
6. 운영 UNKNOWN 5항목과 기존 외부 등록·진행 중 결제/환불 조회 결과 기록.
7. R9 실기기·실번호·실계정 검증 담당자와 공식 Gate 증거 형식 확정.

## 4. 승인 필요 사항과 UNKNOWN

- **승인 필요:** 신규 Supabase 프로비저닝, SMS/PASS/APNs/AI/지도 공급자 계약과 비용, Apple Developer·Bundle ID·키 보관, 얼굴 판정 방식, OD-11 AI 공급자·데이터 범위, C-69 Kakao 교통 존폐, 웹 PASS·웹 투표 OD-19, 구 환경 종료·삭제.
- **UNKNOWN:** 모든 공급자의 실제 계정·프로젝트·채널·대시보드 설정, cron/Vault/pg_net 등록, Expo Push 운영 상태, PortOne PASS/결제 채널 분리, Apple refresh token 보유 주체, 장소 추천 공급자·알고리즘, AI 모델·동일성 임계·비용.
- **정정:** Phase 2A 문서의 “Swift 전화 OTP 4자리” 서술은 현재 코드 기준 구식이다. 현재 Swift 데모와 계약은 6자리이며, 실제 SMS 공급자만 부재하다.
