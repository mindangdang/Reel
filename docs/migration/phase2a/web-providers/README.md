# Phase 2A 웹·공급자 인벤토리 (2A-07)

Reel의 기존 웹앱 기능과 외부 공급자 의존성을 전수 조사한 결과다. Phase 2B 웹 아키텍처 결정(2B-07, OD-19)과 신규 환경 프로비저닝(1.5-1 보조)의 입력으로 쓴다. A1/A2/A4와 독립적으로 수행했다.

## 기준선

- Repository: `mindangdang/Reel`
- Baseline: main `96614cc582c23dd8819d11a98f8444959a682ba3` (PR #50 병합 확인 후 해당 커밋에서 분기)
- Branch: `phase2a/web-provider-inventory`
- 참조: [01_PRODUCT_SPEC.md](../../01_PRODUCT_SPEC.md) ~ [05_MIGRATION_PLAN.md](../../05_MIGRATION_PLAN.md), 확정 결정 D-01~D-13
- 방법: 정적 전수 조사만 수행했다. 제품 코드·의존성·배포 설정을 변경하지 않았고, 외부 서비스 등록·결제·배포·Secret 변경을 수행하지 않았다. 운영 대시보드를 조회하지 않았으므로 실제 운영 설정 상태는 UNKNOWN으로 표기한다.

## 확정 요구사항 반영

- SwiftUI는 유일한 정식 모바일 클라이언트다(D-07). 웹앱은 사용자 유입·소개·가입·설치 전 체험·접근성을 담당한다(D-09). 웹 구현 기술은 미확정이다(OD-19).
- 실현금 결제는 제외하고 크레딧은 유지한다(D-08). PortOne PASS는 유지한다.
- 푸시는 Expo Push에서 APNs 직접 연동으로 전환한다(D-12). 전화 가입은 6자리 Supabase Auth SMS OTP를 사용한다(D-05).
- 웹 기능의 구체적인 유지 범위는 OD-19에서 결정하므로 본 인벤토리는 임의 확정하지 않는다.

## 결과 요약

### 웹 라우트 ([web-routes.md](web-routes.md))

- 라우트 67개(동적 17개) + 레이아웃 2개를 전수 분류했다. 접근 권한은 PUB 11 / TAB 4 / ACT 50 / PILOT 1 / NONE 1이며, `/friend-points`가 유일한 가드 미선언 라우트다.
- 웹 목표 역할: INTRODUCTION 1, SIGNUP 1, EXPERIENCE 5, INVITATION 3, CALLBACK 2, LEGAL_SUPPORT 1(부분), OPERATIONS 7, MOBILE_ONLY 36, UNKNOWN 11, ACQUISITION 전용 0.
- 약관·개인정보·지원 전용 웹 페이지와 F-61 웹 체험, 전화 SMS OTP 가입 경로는 현행에 없다. `/payment-return`·`/payment`·`/reel-preview`는 폐기 후보이고, UNDECIDED 29개는 OD-06/OD-19 결정 전 확정 금지다.
- 현행 웹은 모바일과 같은 67개 라우트 전체를 Expo SPA로 서빙한다. 웹 전용 실질 동작은 운영 화면 1개와 결제 복귀, OAuth 웹 흐름, PortOne 웹 로드뿐이다.

### 웹 빌드·공유 의존성 ([web-dependencies.md](web-dependencies.md))

- 웹 빌드는 `scripts/build-pilot-web.mjs`가 fail-closed로 검증하며 공개 변수 8개만 Metro에 통과시킨다. 배포 워크플로는 없고 호스팅은 문서상 Cloudflare Pages 전제이나 실제 상태는 UNKNOWN이다.
- `frontend/src` 313파일 중 플랫폼 전용 파일은 3개뿐이라 웹과 모바일이 단일 코드베이스·단일 Metro 번들·단일 `package.json`을 공유한다.
- Expo 모바일 제거 시 웹이 함께 깨지는 의존성 9건을 별도 목록으로 작성했다. 웹 전환 방식 결정(2B-07)이 모바일 제거보다 먼저 필요하다.

### 외부 공급자 ([provider-inventory.md](provider-inventory.md))

- 공급자 30행을 전수 표로 작성했다: KEEP 17, REPLACE 1(Expo Push→APNs), REMOVE_CANDIDATE 4(Kakao 로그인, PortOne 결제, 레거시 relay, content-ingest), UNDECIDED 8.
- `CONFIGURED_VERIFIED`는 0건이다. 코드 존재만으로 운영 설정을 판정하지 않았으며, 전 공급자의 실제 상태는 미검증이며, 표에는 문서상 미설정 주장이 있는 항목을 CONFIG_REQUIRED, 주장조차 없는 항목을 UNKNOWN으로 표기했다.
- SMS 공급자와 APNs 직접 연동 코드는 존재하지 않아 둘 다 신규 구축이다. Edge Function 9개, pg_cron 18종, Webhook 3곳, 환경 변수 이름 마스터 목록을 함께 기록했다.

### PortOne 분리 ([portone-dependencies.md](portone-dependencies.md))

- `@portone/react-native-sdk`는 PASS 전용, `@portone/browser-sdk`는 import 0건의 사문 의존성, 웹은 PASS·결제가 같은 CDN 로더를 공유한다.
- 공유 의존성 8건(CDN 로더, CSP, 환경 변수, 모니터링 모듈, config.toml, DB 스위치, app-links, 문서)과 PASS 보호 목록 7건을 작성했다.
- iamport CSP 호스트가 PASS에도 필요한지는 UNKNOWN이며, 제거 전 PASS 실여정 검증이 필수다.

### 신규 환경 준비 ([provisioning-checklist.md](provisioning-checklist.md))

- Clean Baseline 채택(OD-23) 시 필요한 설정 28항목을 선행 조건·담당자·검증 방법·현재 확인 상태와 함께 목록화했다. 실제 프로비저닝은 수행하지 않았다.
- APNs 전환 설정 목록과 차단 관계(OD-23 게이트, Apple 등록·Bundle ID 리드타임, 웹 도메인 의존, SMS/PASS 계약 리드타임)를 별도로 정리했다.

## 문서 구성

1. [README.md](README.md) — 기준선 및 결과 요약 (본 문서)
2. [web-routes.md](web-routes.md) — 전체 웹 라우트 분류
3. [web-dependencies.md](web-dependencies.md) — 웹 빌드 및 모바일 공유 의존성
4. [provider-inventory.md](provider-inventory.md) — 외부 공급자 목록
5. [portone-dependencies.md](portone-dependencies.md) — PASS/결제 공유 의존성
6. [provisioning-checklist.md](provisioning-checklist.md) — 신규 환경 설정 준비 목록
