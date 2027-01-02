# 06. Execution Roadmap — Wave 기반 실행 계획·진행 상태

> **2026-12-24 제품 정책 전환 (P0-A):** 친구 약속을 미팅으로 확장하는 신규 정책이
> 확정됐다([01 §0](01_PRODUCT_SPEC.md)). 실행 단계는 P0(정책·명세 리팩토링)~P8(외부
> 공급자·출시)로 재편하며, 기존 R0~R11·공식 Phase/Task/Gate ID와의 매핑은 §4.10과
> [product-policy-delta/05-roadmap-mapping.md](product-policy-delta/05-roadmap-mapping.md)를
> 따른다. 기존 R3~R6 구현은 보류하고, R2 `LOCAL_COMPLETE`는 미선언이며 PR #110
> Draft를 보존한다. 이 배너와 §4.10은 공식 인수 기준을 완화하지 않는다.

> **Gate 2a — Owner 승인 (PR #76 병합 `050f561`, 2026-12-20):** Gate 2/B10 이전에도 격리된 로컬 Clean Baseline, 공통 schema/migration, 인증·인가/API/worker 골격, Swift API Client 및 실행 테스트를 허용한다. 기존 2C-01 원격 프로비저닝, 운영 데이터 사용·기존 환경 수정/삭제, 미승인 정책/제품 기능 활성화 및 배포는 금지한다. Gate 2/3 GO, B4 COMPLETE, R-04/GAP-027 폐쇄 또는 DEP-G1-01/02 완료를 의미하지 않는다. B3 DRAFT, B4 FREEZE_PENDING, B5 PARTIAL 유지. 기존 공식 인수 기준은 그대로 유지하고 이후 기능별 설계·구현·검증은 Vertical Slice 단위로 수행한다. [실행 및 회원가입 인수 조건](../../infrastructure/foundation/README.md).

> **Q11~Q13 Delta (기준선 #75):** #75 merge c0690ab 기준 B2/B5 공동 경계 및 B4 Delta 설계 제출; 공식 B4 COMPLETE 아님. [RTD](phase2b/api-contracts/remaining-technical-decisions.md), [준비 분류](phase2b/matching-policy-delta/pending-decisions.md); 기존 표의 Delta 필요 상태는 이 변경 제출로 갱신되며 Gate 2 GO 및 실제 검증은 아님.

> **R0~R11 Vertical Slice 실행 재편 (Owner 결정, 2026-12-20):** 기존 A/B/C 패키지와 공식 Phase·Task·Gate ID는 유지한다. R1~R7은 내부 서비스와 공급자 독립 인터페이스를 격리 로컬에서 먼저 닫고, 실제 외부 공급자 연동은 R8, 스테이징·실기기·공식 Gate 인수는 R9에서 수행한다. 로컬 완료와 공식 완료를 분리하며 Gate 2/3 기준은 완화하지 않는다. 상세는 §4.9, 공급자 코드 근거는 [provider-integration-inventory.md](provider-integration-inventory.md)를 따른다.
>
> 기준선: `origin/main` `27bca143cb11c2e00d9b70342a37a34c48c86619` (PR #89 병합 커밋, 2026-12-22 KST 조회). B1(2B-01) MERGED/COMPLETE, B2 상태·동시성 설계 병합(PR #72), B4 계약 초안(PR #71)·B2/B5 통합본 병합(PR #74, INTEGRATED / CODEX_REVIEW_PENDING), B5 원장 설계 병합·PARTIAL(PR #73), B9 개인정보 정책 PARTIAL/REVIEW, B3 보안 분석 초안 DRAFT(PR #70), Q11~Q13 B2/B5/B4 Delta 병합(PR #76), Gate 2a 격리 로컬 foundation 병합(PR #78), R1-A(PR #81)·R1-B(PR #83)·R1-C(PR #86)·R1-D(PR #89)와 R2-0(PR #88)이 병합됐다. 공식 B4 동결 판정은 보류한다([phase2b/matching-policy-delta/](phase2b/matching-policy-delta/README.md)). R1 Q1-A/Q2-A/Q3-A/Q4-A/Q5-B/Q6-B와 R2 Q1~Q7(2026-12-21), 초대 토큰 운반 방식 A(URL fragment, 2026-12-22 Owner 확정)를 반영한다. **이 R1-E 정합화 PR이 병합되면 R1은 `LOCAL_COMPLETE`이며 R2-A 착수 게이트가 충족된다**(§2·§4.9.1). 이는 공식 Phase 3·4 진입, B6 공식 완료, Gate 2/3 GO가 아니다. 상태는 §10 유지보수 규칙대로 갱신한다.
> 이 문서는 [01](01_PRODUCT_SPEC.md)~[05](05_MIGRATION_PLAN.md)의 **하위 실행 계획**이다. 제품 정책, 기술 계약, Phase 완료 조건을 재정의하지 않는다. 정본과 충돌하면 정본이 우선한다.
> UI/UX 디자인 정본은 `ios/` 내부 SwiftUI 디자인 체계다(OD-17 RESOLVED). 제품·보안 정책은 01·03 정본을 따른다.

## 1. 목적·정본 관계·관리 원칙

새 에이전트가 이전 대화 없이 전체 진행 상황, 담당 작업, 선행 의존성, 병렬 실행 가능 범위, 다음 작업, 의사결정 사항을 파악할 수 있게 하는 것이 목적이다.

| 문서 | 책임 |
|---|---|
| [01_PRODUCT_SPEC.md](01_PRODUCT_SPEC.md) | 제품 요구사항·확정 결정 D-01~D-13·OD 상태 |
| [02_CODEBASE_AUDIT.md](02_CODEBASE_AUDIT.md) | 기존 코드베이스 감사 |
| [03_TARGET_ARCHITECTURE.md](03_TARGET_ARCHITECTURE.md) | 목표 아키텍처·계약 C-01~C-71 |
| [04_REMOVAL_MANIFEST.md](04_REMOVAL_MANIFEST.md) | 제거 대상 RM·제거 조건 |
| [05_MIGRATION_PLAN.md](05_MIGRATION_PLAN.md) | 기술적 이행 순서·공식 Task·Phase Gate |
| 06_EXECUTION_ROADMAP.md (이 문서) | Wave·작업 배분·진행 상태·실행 관리 |

관리 원칙:

- Wave ID(A1~C11), 실행 Wave ID(R0~R11), 공식 Task ID(2A-01 등)는 별개 식별자다. 번호가 같다고 가정하지 않는다. 매핑이 어긋나면 공식 계획(05)을 우선하고 §4 각 Wave의 조정 메모에 근거를 남긴다.
- 분석 완료, PR 병합, 실행 테스트 검증은 구분한다. `MERGED`는 산출물이 main에 반영됐다는 뜻일 뿐, 해당 도메인의 구현·운영 검증 완료를 의미하지 않는다.
- R1~R7의 로컬 검증과 R8~R9의 실제 공급자·스테이징·실기기 검증은 별도 상태로 관리한다. `LOCAL_COMPLETE`는 공급자 연결이나 공식 Phase/Gate 완료가 아니며, fake·mock·계약 테스트 성공을 실제 공급자 검증으로 승격하지 않는다.
- 확인 근거가 없는 상태는 `UNKNOWN`으로 표시하고 완료 처리하지 않는다.
- 사용자 결정은 01~05 정본에 먼저 반영하고, 실행 순서·담당 변경만 이 문서에 반영한다.

상태 체계:

| 상태 | 의미 |
|---|---|
| NOT_STARTED | 미착수 (선행 조건 미충족 포함) |
| READY | 선행 조건 충족, 착수 가능 |
| IN_PROGRESS | 작업 진행 중 |
| REVIEW | 산출물 작성 완료, 검수·병합 대기. B9처럼 미결정 정책·기술 설계로 공식 인수 기준을 충족하지 못하면 PARTIAL/REVIEW로 유지하고, B3 초안은 DRAFT로 표기한다 |
| MERGED | PR 병합 및 산출물 반영 확인 |
| BLOCKED | 의존성·검증·사용자 결정으로 차단 |
| LOCAL_COMPLETE | 격리 로컬 내부 Slice와 공급자 독립 계약 테스트 완료. 실제 공급자·공식 Gate 미완료 |
| PROVIDER_INTEGRATED | 승인된 환경에서 실제 공급자 어댑터 연결 완료. 스테이징·실기기 공식 인수와 구분 |
| OFFICIAL_GATE_PASS | 05의 공식 Phase/Gate 인수 기준을 실제 환경 증거로 충족 |

## 2. 최신 기준선 및 진행 현황

- 기준선 main: `27bca14` (PR #89 병합, 2026-12-22 KST 조회). 직전 병합: #81(R1-A) → #84(R1 계약 handoff) → #85(R1 Q1~Q6 정본) → #83(R1-B, 병합 커밋 `fd026cc`) → #87(R2 handoff·Q1~Q7 정본, `bafffc5`) → #86(R1-C, `2351ab9`) → #88(R2-0, `3ef6fac`) → #89(R1-D, `27bca14`). 열린 PR은 조회 시점 0건이다. #82(iOS 화면 다듬기)는 `ios/` 디자인 정본 범위이며 R Wave 진척으로 산입하지 않는다.
- **완료된 Wave: Wave 1, Wave 2, Wave 3 (Phase 2A COMPLETE).** PR #51~#67이 전부 병합됐다(§2.1). A10(2A-08)·A11(2A-09)·A12(2A-11)가 MERGED이고, A12 통합 검증의 **Gate 1 GO**(조건부 — 2A-04 부분 충족과 1.5-1 운영 UNKNOWN 5항목의 후속 이관을 Owner가 PR #67 병합으로 수용)가 main에 확정됐다. 근거: [phase2a/integration/gate-1-closure.md](phase2a/integration/gate-1-closure.md).
- **현재 실행: R1-E 정합화(이 PR). R1-A~R1-D는 병합·실행 증거가 확정됐고, 이 PR 병합으로 R1 `LOCAL_COMPLETE` 판정이 성립한다**(§4.9.1 인수 대조). Owner가 승인한 잔여(일반 Home 미연동, 중단·응답 유실 등 실제 UI 검증)는 R1 완료를 막지 않고 R2-E/R2-F로 이관한다(§4.9.1). 공식 Phase 3 완료(3-12)·Gate 2/3 완료가 아니며 실제 공급자는 R8, 공식 인수는 R9다. R0도 완료로 승격하지 않는다: R2-0(PR #88)으로 B6 **로컬** outbox·토큰 계약은 R2 생산자용으로 고정됐으나 공식 B6(2B-06)는 여전히 NOT_STARTED이고, B8 잠정 baseline 최종화(Gate 2 전), 관측·seed 잔여가 남는다. B3 DRAFT, B4 FREEZE_PENDING, B5 PARTIAL, B9 PARTIAL/REVIEW, B7/B8 잔여, R-04/GAP-027, R-24, Gate 1 이관은 유지한다. B4 COMPLETE/Gate 2 GO 아님.
- **R1-B~R1-D·R2-0 실제 범위:** R1-B(PR #83)는 동의·프로필·지역·관심사·사진 저장과 제한 계정·탈퇴 요청 경로, R1-C(PR #86)는 SwiftUI 온보딩의 격리 로컬 API 연결(Debug 전용 loopback, Release 격리), R1-D(PR #89)는 실제 iOS/HTTP E2E 실행기와 증거 handoff(`infrastructure/foundation/ONBOARDING_E2E_HANDOFF.md`, PARTIAL 표기는 아래 이관 항목 때문이며 §4.9.1 R1-D 기준 자체는 충족), R2-0(PR #88)은 durable outbox·초대 토큰·암호화 전달 의도·인박스 투영의 로컬 primitive다(`infrastructure/foundation/FORMATION_FOUNDATION_HANDOFF.md`). R2-0은 Formation 도메인·공개 API·실제 SMS/APNs를 포함하지 않는다.
- **R1-A 실제 구현 범위(PR #81, 16파일):** Auth subject→불투명 도메인 계정 ID 매핑, private deny-by-default 테이블·self-only RPC(`identity_ensure_account`/`identity_context`/`identity_end_session`), live session·revocation·account guard, 가입/PASS/얼굴/capability 상태 분리(C-50 DB 파생), Swift 세션 actor·Keychain·single-flight refresh·계정 전환 격리, DEBUG 전용 loopback 로컬 Auth 어댑터(Release 바이너리 부재 검사). 동의·프로필·사진 구현과 온보딩 UI 연결은 포함되지 않았고, 실제 공급자(PASS·Google/Apple·SMS·얼굴)는 R8이다. 근거: `infrastructure/foundation/IDENTITY_HANDOFF.md`(읽기 전용 참조). 그 문서와 foundation README의 CI 서술은 PR #81 병합 전 시점이라, 최신 상태는 이 절의 증거를 우선한다.
- 횡단 CI PR #62·#64가 병합돼 §8.1 정책에 반영됐다(§8.3).
- Phase 1.5는 동결 완료(FROZEN, Phase 2A 진입 GO)다. 근거: [phase2a/preflight/freeze-gate-closure.md](phase2a/preflight/freeze-gate-closure.md) (PR #55).
- OD 상태는 05 §9가 정본이다: 총 23개, RESOLVED 2(OD-17/23) / PARTIALLY_RESOLVED 18 / OPEN 2(OD-11/22) / DEFERRED 1(OD-15). Q8/Q10으로 OD-13이 OPEN에서 PARTIALLY_RESOLVED로 이동했으나 관련 OD 모두 잔여 질문이 남아 RESOLVED로 올리지 않았다. Feature는 REQUIRED 44, 유지 계약 63, RM 39건으로 Q1~Q13 재분류 변화가 없고, 불변식은 INV-01~33이다(INV-13/14 SUPERSEDED, INV-30~33 신설). **OD-23 Strategy B(Clean Baseline) 채택은 승인·확정**됐고, 신규 Supabase 프로비저닝과 기존 환경 종료·삭제는 별도 승인 대상이며 미승인 상태다.
- **CI·실행 증거(2026-12-22 KST 조회):** PR #81 head `d7c575f`와 PR #83 head `e86df74`는 각각 체크 success 14·failure 2(`ios-build`·집계 `ios-app`)였고 실패를 성공으로 기록하지 않는다. 다만 두 PR의 Backend Foundation·App checks는 success였고, 이후 통합 증거가 이를 대체한다: PR #86 head `1126d77`, PR #88 head `4f91938`, PR #89 검토 head `c3b364c`는 각각 체크 **16/16 success**(foundation·app-checks·ios-app 포함)다. PR #89 실제 실행 증거(Owner Mac, 실행 커밋 `89162a7`): 실제 E2E **3/3 PASS**(controller 1+SwiftUI 2, 실패·건너뜀 0), iOS 회귀 **76/76 PASS**(옵트인 실제 E2E 3건 제외), Release 빌드·Debug 전용 코드의 Release 바이너리 제외 PASS, Foundation clean install과 전진 업그레이드 4경로(`upgrade`/`upgrade-r1a`/`upgrade-r1b`/`upgrade-r2-foundation`) 각각 전체 스위트 PASS(R1/R2-0 회귀 포함). GitHub 일반 iOS 워크플로에서는 실제 E2E 3건이 옵트인이라 CI success만으로 실제 E2E PASS를 주장하지 않으며, 실제 E2E 근거는 handoff의 Mac 실행 기록이다. 격리 로컬·시뮬레이터 증거이므로 공급자·실기기·공식 Gate 검증으로 승격하지 않는다.

### 2.1 PR #51~#89 실제 상태 (2026-12-20~22 조회)

체크 결과는 각 PR head의 check-run 스냅샷이다. 집계 게이트(`app-checks`/`ios-app`) 실패는 상당 부분 "CI 실행 중 base 전진" 게이트 때문이며, 병합 자체는 사용자가 수행했다. 실패를 성공으로 기록하지 않는다.

| PR | 제목 요지 | 상태 | 변경 범위 | head 체크 스냅샷 |
|---|---|---|---|---|
| #51 | Phase 1.5 게이트 판정 + RM-01 삭제 | MERGED | 7파일 +183/-27 (문서 + `providers.ts` 삭제) | 15/15 success |
| #52 | 웹 라우트·공급자 인벤토리 (2A-07) | MERGED | 6파일, `phase2a/web-providers/` | success 6, 계획상 skip 6 |
| #53 | API 계약 인벤토리 | MERGED | 5파일, `phase2a/api-contracts/` | 13 success, ios-build·ios-app failure |
| #54 | DB 객체 인벤토리·의존성 그래프 (2A-01) | MERGED | 21파일, `phase2a/db-graph/` | 15/15 success |
| #55 | Phase 1.5 freeze gate closure (OD-17, TD-033) | MERGED | 29파일 (정본·문서 정리 + legacy 게이트) | 15/15 success |
| #56 | Push 규칙 추출 (2A-06) | MERGED | 11파일, `phase2a/push/` | 13 success, app-checks failure, native-extension cancelled |
| #57 | 인증·PASS·동의 규칙 (2A-02) | MERGED | 7파일, `phase2a/auth/` | 15/15 success |
| #58 | 채팅·Moment·미디어·안전 규칙 (2A-05) | MERGED | 10파일, `phase2a/chat-safety/` | 15/15 success |
| #59 | 크레딧·약속 규칙 + T-007 (2A-04, 2A-10 일부) | MERGED | 10파일, `phase2a/credit-commitment/` | 13 success, app-checks·ios-app failure |
| #60 | 팀 구성·매칭 규칙 감사 (2A-03) | MERGED | 10파일, `phase2a/team-matching/` | 14 success, ios-app failure |
| #61 | 문서 전용 PR 경량 체크 (CI) | MERGED | 3파일 (`scripts/ci-checks.mjs`, 테스트, `docs/TESTING.md`) | 13 success, app-checks·ios-app failure (병합 전 base 전진) |
| #62 | CI 분류 축소 (PR A) | MERGED | 3파일 (`scripts/ci-checks.mjs`, 테스트, `docs/TESTING.md`) | 14 success, ios-build 계획상 skipped |
| #63 | Wave 기반 실행 로드맵 (06) 추가 | MERGED | 06 문서 | docs-only 경량 CI success, 계획상 skip |
| #64 | planner 전용 PR 브라우저 E2E 생략 (CI PR C) | MERGED | CI 분류 | 14 success, ios-build 계획상 skipped |
| #65 | 테스트 자산 매핑 (A10, 2A-08) | MERGED | 7파일, `phase2a/test-assets/` | docs-only 경량 CI success, 계획상 skip |
| #66 | 의존성 폐쇄·객체 분류 (A11, 2A-09) | MERGED | `phase2a/dependency-closure/` | 조회 시점 12 success, app-checks failure(원인 UNKNOWN, 하위 잡 전부 success), ios-build in_progress |
| #67 | Phase 2A A12 통합 검증·OD-23 기록·Gate 1 판정 (2A-11) | MERGED | 13파일 +25,501/-59, `phase2a/integration/` + 정본 | docs-only 경량 CI: success 6(app-checks·ios-app·database·quality·db-plan·ios-plan), 계획상 skip 6 |
| #68 | B1 공통 도메인 모델·ERD 골격과 Owner Decision 정본 반영 (2B-01) | MERGED | `phase2b/domain-model/` 7파일 + 정본, head `625e34f`, 병합 커밋 `198a572` | docs-only 경량 CI success·계획상 skip (B1 보고 기준) |
| #69 | Q1~Q10 Owner Decision 정본 반영·로드맵 재배분·B2/B4/B5 인수인계 | MERGED | 14파일 +471/-287, head `d2db30f`, 병합 커밋 `46483d8` | docs-only 경량 CI success 6, 계획상 skip 6 |
| #70 | B9 개인정보 정책(PARTIAL/REVIEW)·B3 보안 분석 초안(DRAFT) | MERGED | `phase2b/privacy/` 8파일 + `phase2b/security/` 5파일 | UNKNOWN (이 문서 갱신 시점 재조회하지 않음) |
| #71 | B4 API 계약 골격 초안(DRAFT_COMPLETE) | MERGED | `phase2b/api-contracts/` 11파일 | UNKNOWN (이 문서 갱신 시점 재조회하지 않음) |
| #72 | B2 상태머신·동시성 설계 | MERGED | `phase2b/state-concurrency/` | UNKNOWN (이 문서 갱신 시점 재조회하지 않음) |
| #73 | B5 크레딧 원장 설계(PARTIAL) | MERGED | `phase2b/credit-ledger/`, 병합 커밋 `83f239e` | UNKNOWN (이 문서 갱신 시점 재조회하지 않음) |
| #74 | B4 API 계약 B2/B5 통합 | MERGED | `phase2b/api-contracts/`, 병합 커밋 `a1253a0` | UNKNOWN (이 문서 갱신 시점 재조회하지 않음) |
| #75 | Q11~Q13 정책 정본·Delta 인수인계 | MERGED | 정본 + `phase2b/matching-policy-delta/`, 병합 커밋 `c0690ab` | UNKNOWN (이 문서 갱신 시점 재조회하지 않음) |
| #76 | Q11~Q13 B2/B5/B4 matching contract final delta | MERGED | `phase2b/` 설계, 병합 커밋 `050f561` | UNKNOWN (이 문서 갱신 시점 재조회하지 않음) |
| #77 | SwiftUI 후보·매칭·방·홈 화면 | MERGED | `ios/`, 병합 커밋 `f0c59c4` | UNKNOWN (이 문서 갱신 시점 재조회하지 않음) |
| #78 | Gate 2a 격리 로컬 backend foundation·Swift API client | MERGED | `infrastructure/foundation/`, `ios/Reel/Networking/`, 병합 커밋 `b5d7aaf` | UNKNOWN (이 문서 갱신 시점 재조회하지 않음) |
| #79 | iOS 위치 권한 테스트 격리·Release blur 차단 | MERGED | `ios/`, 병합 커밋 `71a6466` | UNKNOWN (이 문서 갱신 시점 재조회하지 않음) |
| #80 | Vertical Slice R0~R11 실행 로드맵 재편·공급자 R8 이관 | MERGED | `docs/migration/` 3파일, 병합 커밋 `6747da7` | docs-only 경량 CI success·계획상 skip (PR #80 보고 기준) |
| #82 | iOS 화면 다듬기(유리 로그인·칩, 방패 모션 등) | MERGED | `ios/` 13파일, 병합 커밋 `ed2b6ff` | success 7, 계획상 skip 5 (head `a33ce89` 체크 12건) |
| #81 | R1-A 내부 계정·Auth·Swift 세션 foundation | MERGED | 16파일 +1240/-47, head `d7c575f`, 병합 커밋 `daeb117` | head 체크 success 14·failure 2(`ios-build`·`ios-app`); main `daeb117` push App checks·iOS app Success(§2) |
| #83 | R1-B 동의·프로필·사진 온보딩 백엔드 | MERGED | 13파일 +1196/-4, head `e86df74`, 병합 커밋 `fd026cc` | head 체크 success 14·failure 2(`ios-build`·`ios-app`); foundation·app-checks success, 이후 #86/#89 통합 증거로 대체(§2) |
| #84 | R1 계약 handoff·R1-A 상태 정합화 | MERGED | 3파일 +267/-21, head `7b5c58d`, 병합 커밋 `4177fcd` | docs-only success 6, 계획상 skip 6 |
| #85 | R1 Q1~Q6 Owner 확정 정본 반영 | MERGED | 14파일 +315/-186, head `5f92da1`, 병합 커밋 `3ddb442` | docs-only success 6, 계획상 skip 6 |
| #86 | R1-C SwiftUI 온보딩 격리 로컬 API 연결 | MERGED | 20파일 +1735/-62, head `1126d77`, 병합 커밋 `2351ab9` | head 체크 16/16 success |
| #87 | R2 팀 형성 handoff + Q1~Q7 Owner 확정 | MERGED | 9파일 +741/-69, head `8145bde`, 병합 커밋 `bafffc5` | docs-only success 6, 계획상 skip 6 |
| #88 | R2-0 durable outbox·초대 토큰 foundation | MERGED | 11파일 +1505/-2, head `4f91938`, 병합 커밋 `3ef6fac` | head 체크 16/16 success |
| #89 | R1-D 실제 온보딩 UI 실행기·증거 handoff(PARTIAL) | MERGED | 8파일 +438/-2, 검토 head `c3b364c`, 병합 커밋 `27bca14` | head 체크 16/16 success; 실제 E2E 3/3·iOS 회귀 76/76은 Mac 실행 기록(§2) |

### 2.2 현재 상태 (2027-01-01, main `4588482`)

이 절이 현재 진행 상태의 정본이다. §2·§2.1·§3~§5·§9의
2026-12-22 기준 서술은 역사 기록이며, 현재 상태와 다르면 이 절과
§4.10을 따른다. 기준선은 main `4588482`(PR #158 W1 도메인
구현·#159 문서 CI 수정·#160 Owner Decision 정본 병합 포함,
migration `.001`~`.047`). 열린 PR은 #156(iOS 새 디자인,
draft)이며, P7 W2 운영 정책은 브랜치
`p7/w2-operating-policy`에서 migration `.048`로 구현
완료됐으나 PR 생성 예정·병합 전이고 검증은 최신 head CI
기준이다. OD-A1~A12는 2027-01-01 모두 A로 승인됐다.
Owner 승인 Q1~Q40의 정책·구현·검증·
운영 활성화 단계는 [04 §0.6](product-policy-delta/04-owner-technical-decisions.md)이
정본이며, 출처·복구 등급은
[복구 레지스트리](product-policy-delta/owner-decision-q1-q40-recovery.md)가
정본이다. 실행 계획은 §4.10.3의 7개 단위로 축소한다.

상태 구분: `MERGED`는 main 반영 사실, `LOCAL_COMPLETE`는 단계
DoD 대조를 거친 선언, `NOT_RUN`은 미실행 검증, `BLOCKED`는
결정·외부 검토로 차단, `OFFICIAL_GATE_PASS`는 공식 Gate 인수다.
병합을 `LOCAL_COMPLETE`나 Gate GO로 소급 승격하지 않는다.

| 단계 | 상태 | 근거 |
|---|---|---|
| P0-A~P0-D | MERGED. Design Freeze CONDITIONAL_GO, P1 Entry GO (Gate 아님) | PR #114~#118, main `b91202a` |
| P1 Foundation Closure | MERGED(구현). R2/P1 `LOCAL_COMPLETE` 판정 문서 없음 — 선언 UNKNOWN | PR #110 병합, Sprint 1 후속 병합 |
| P2 Plan·Discovery | MERGED(로컬). 선언 없음, 공급자·실기기 NOT_RUN | migration `.017`~`.019`, PR #119~#121 |
| P3 신청·동의·예약 | MERGED(로컬). 선언 없음 | `.020`~`.023`, PR #123~#128 |
| P4 현금 방지금 | MERGED(로컬/fake). 실제 PG·피해팀 지급 BLOCKED(법률·PG 검토) | `.024`~`.026`, `.034`~`.037`, `.039`~`.040` |
| P5 질문·채팅 | MERGED(로컬). 선언 없음, APNs NOT_RUN | `.027`~`.031` |
| P6 참석·애프터·재만남 | MERGED(로컬). 선언 없음 | `.028`, `.032`~`.037` |
| P7 통합 검증 | 부분 MERGED, `LOCAL_COMPLETE` 미선언, Gate 2 NOT_RUN(Q24 B 보류 차단 유지). 잔여는 §4.10.3 | PR #150~#155, #158~#160 병합, W2(`.048`) 병합 전 |
| P8 공급자·출시 | NOT_STARTED / BLOCKED. Gate 2 미판정, 프로비저닝·공급자 승인 없음, `CONFIGURED_VERIFIED` 0건 | provider-integration-inventory.md |

| Sprint | 상태 | 근거 |
|---|---|---|
| Sprint 1 (P1~P3) | MERGED | PR #119~#128, `.017`~`.023` |
| Sprint 2 (결제·Meeting) | MERGED(로컬/fake) | PR #129~#137, `.024`~`.026` |
| Sprint 3 (관계·Group·미디어) | MERGED(로컬) | PR #132~#140, `.027`~`.031` |
| Sprint 3.5 (재만남 결제·폐쇄) | MERGED(로컬) | PR #143/#145/#147/#149, `.032`~`.037` |
| Sprint 4-A 화면 E2E | MERGED | PR #151 |
| 4인 화면 여정 하네스 | MERGED(하네스 구현) / 라이브 여정 NOT_RUN. Owner Mac 실행 전에는 SCREEN_PASS가 아니다 | PR #153, `run-screen-journey.sh` |
| S4-B1 운영자 인가·감사 | MERGED(로컬 API). 콘솔·권한 활성화 미완료 | PR #150, `.038` |
| S4-B2 금융 운영 | MERGED(로컬 API). 활성화 미완료 | PR #152, `.039`~`.040` |
| S4-B3 신고·계정 제한 | MERGED(로컬 API). 활성화·잔여 정책 미완료 | PR #155, `.041`~`.043`, OD-S4-04~09 |
| S4-B4 Worker 운영 | MERGED. 제한 만료 lifecycle 연결 포함. 호스팅·경보·권한 활성화 미완료 | PR #154, `.044`~`.046` |
| P7 W1 도메인 종결 | MERGED. 운영 활성화 대기 | PR #158, `.047` |
| P7 W2 운영 정책 | 구현 완료(브랜치 `p7/w2-operating-policy`, 병합 전). 검증은 최신 head CI 기준, 운영 권한 미활성화 | migration `.048`, OD-A3~A6·A11 |

공식 Gate: Gate 1 GO(조건부)만 공식 통과다. Gate 2·3은
미판정이며, Sprint 4 운영 구현 병합이 Gate 2 GO를 의미하지
않는다. SAFE-R2D-08·INV-R2A-01/02는 실 SMS 활성화와 Gate 2
주장을 계속 차단한다. 기능별 Backend/SwiftUI/테스트/공급자
상태와 fail-closed 갭은
[product-policy-delta/p0-b/10-verification-matrix.md](product-policy-delta/p0-b/10-verification-matrix.md)
§0, 미결정 결정 순서는
[product-policy-delta/p0-b/11-open-decisions.md](product-policy-delta/p0-b/11-open-decisions.md)
§6을 따른다.

## 3. 전체 Phase 로드맵

Phase 명칭·범위·게이트의 정본은 05 §1이다. 아래는 실행 관리용 요약이며, 종료 조건의 판정은 05를 따른다.

| Phase | 목표 | 공식 게이트 Task | 현재 상태 |
|---|---|---|---|
| 0 | CI 및 개발 환경 안정화 | — (T-001 COMPLETE) | 완료 |
| 1 | 코드베이스 감사 | — (PR #48) | 완료 |
| 1.5 | 제품·기술 명세 정합성 및 기준선 확정 | 1.5-5 | 완료·동결 (PR #50, #51, #55) |
| 2A | 기존 규칙·계약·의존성 추출 | 2A-11 (= A12, Gate 1) | 완료 — Gate 1 GO, PR #67 병합으로 main 확정 |
| 2B | 공통 데이터 모델·아키텍처 설계 | 2B-10 (= B10, Gate 2) | 진행 중 — B1 MERGED/COMPLETE, B3 DRAFT, B4 FREEZE_PENDING, B5 PARTIAL, B9 PARTIAL/REVIEW, B6/B7/B8 잔여. Q11~Q13 Delta는 PR #76 병합, 공식 동결 보류 |
| 2C | 공통 백엔드 기반 구현 | 2C-11 (= C11, Gate 3) | R0 로컬 foundation 진행 중(PR #78·#81·#88 로컬 증거, 완료 아님). 원격·공급자·Gate 3는 R8/R9 |
| 3 | 인증·가입·프로필 Swift Vertical Slice | 3-12 | R1-A~R1-D 병합·실행 증거 확정, 이 R1-E PR 병합 시 R1 `LOCAL_COMPLETE`. 공식 완료(3-12)는 R8/R9 실제 공급자·실서버 증거 필요 |
| 4 | Team Formation 및 다중 팀 | 4-12 | R2-0 로컬 계약 병합(PR #88). 이 R1-E PR 병합 후 R2-A 착수 가능. 공식 완료는 R8/R9 SMS·APNs 증거 필요 |
| 5 | Team Matching·투표·그룹 생성 | 5-8 | R3 Credit Ledger → R4 Matching Engine 예정 |
| 6 | 채팅·크레딧·약속 등 후속 기능 | 6-11 | R5 그룹·채팅·약속 → R6 참석·정산·Friendship 예정 |
| 7 | Web 경험 및 접근성 | 7-3 | R7 웹·내부 E2E 예정(B7/2B-07 결정 선행) |
| 8 | Expo Mobile 및 레거시 제거 | 8-1 게이트 → 8-3c | R10 예정(R9 공식 인수 후) |
| 9 | 최종 CI·품질·릴리스 안정화 | 9-3 | R11 예정 |

공식 Task는 05 §7·§8에 이미 정의돼 있다(3: 12개, 4: 12개, 5: 8개, 6: 11개, 7: 3개, 8: 6개, 9: 3개). R0~R11은 이 Task들의 실행 순서와 증거 분리만 관리하며 새 공식 Task를 만들지 않는다.

## 4. Wave 1~8 작업 패키지

총 33개 패키지(A1~A12, B1~B10, C1~C11). 완료 조건은 05의 해당 Task 인수 기준을 요약한 것이며, 판정은 05를 따른다. A/B/C 표는 패키지 정의와 공식 의존성을 보존하고, 실제 실행 시점과 로컬/공급자/공식 증거 분리는 §4.9 R0~R11이 우선한다. 예를 들어 B6의 R0 산출물은 Slice 입력용 outbox 계약 초안이며, B4 이후 공식 B6 완료 판정을 대체하지 않는다. C1/C5/C6의 실제 원격·공급자 부분은 R8, C11 Gate 3 판정은 R9에서 수행한다.

### Wave 1 — 구조 및 계약 인벤토리 (Phase 2A 전반)

| ID | Agent | 공식 Task | 목표·핵심 산출물 | 선행 | 병렬 | 완료 조건 | 상태 | PR·산출물 경로 | 차단·미결정 |
|---|---|---|---|---|---|---|---|---|---|
| A1 | Codex | 2A-01 | DB 객체 인벤토리·의존성 그래프 | 1.5-5 | A2~A4와 병행 수행됨 | 전 객체 분류·소비자 기록, 미확인은 UNKNOWN 명시 | MERGED | #54, `phase2a/db-graph/` (21파일) | 운영 등록·소비자 범위 UNKNOWN은 `unresolved.json` |
| A2 | Muse | 2A-01 보조 (구 T-009) | API 계약·소비자·불일치 분석 | 1.5-5 | A1·A3·A4와 병행 수행됨 | 계약 전수·소비자·불일치 기록 | MERGED | #53, `phase2a/api-contracts/` (5파일) | RPC action 세그먼트 과대근사 경고 — 2B 동결 전 본문 정독/실행 캡처로 확정 필요 |
| A3 | Muse | 2A-07 | Web 라우트·외부 공급자 인벤토리 | 1.5-5 | A1·A2·A4와 병행 수행됨 | 전 라우트 분류, 공급자 목록 | MERGED | #52, `phase2a/web-providers/` (6파일) | 공급자 운영 상태 전부 UNKNOWN (CONFIGURED_VERIFIED 0) |
| A4 | Muse | 1.5-1~1.5-5 일부 + 2A-10 일부 | Phase 1.5 사전 검증·RM-01 제거 | 없음 | A1~A3와 병행 수행됨 | 게이트 판정 기록, RM-01 참조 0 | MERGED | #51, `phase2a/preflight/` | — |

조정 메모:

- A2는 공식 2A Task 번호가 없다. 산출물 자체가 "2A-01 보조(기존 T-009 계약 추출 범위)"로 기록돼 있어 그대로 연결한다.
- PR #55(Phase 1.5 정합성 보완·iOS 디자인 정본 확정, 1.5-3/1.5-4/1.5-5)는 Wave 패키지가 아니라 Phase 1.5 동결 작업이다. Wave 2 착수 기준선 `77a5fef`는 PR #55 병합 후 main이다.
- Wave 1 산출물은 탐색 인덱스다. 도메인 규칙의 최종 근거는 Wave 2가 기준선의 실제 유효 구현에서 확보했다.

### Wave 2 — 도메인별 비즈니스 규칙 추출 (Phase 2A 후반)

A5~A9는 동일 기준선(`77a5fef`)에서 병렬 수행됐고 전부 병합됐다.

| ID | Agent | 공식 Task | 목표·핵심 산출물 | 선행 | 병렬 | 완료 조건 | 상태 | PR·산출물 경로 | 차단·미결정 |
|---|---|---|---|---|---|---|---|---|---|
| A5 | Muse | 2A-02 | 인증·PASS·동의 규칙 카탈로그 (AUTH 80건) | A1~A3 | A6~A9와 병렬 | 규칙마다 출처·테스트 유무, RM-34/35 분류 | MERGED | #57, `phase2a/auth/` (7파일) | UNKNOWN 11, OWNER_ACTION 8 (`unresolved.md`) |
| A6 | Codex | 2A-03 | Team Formation·Matching 규칙 (TEAM 29건) | A1 | A5, A7~A9와 병렬 | 후보·투표·선택·만료 전이표 완결 | MERGED | #60, `phase2a/team-matching/` (10파일) | 복수 팀 활성 정의·경쟁 정책 미결정 (`unresolved.md`) |
| A7 | Codex | 2A-04, 2A-10 일부(T-007) | 크레딧·약속·체크인 규칙 (CREDIT 20건), 지갑 가드 실측 | A1 | A5·A6, A8·A9와 병렬 | 크레딧 전용 흐름이 결제 없이 닫힘을 증거로 확인 | MERGED | #59, `phase2a/credit-commitment/` (10파일) | "결제 제거 전 독립 폐쇄 미입증" 판정 유지. OD-04 수치 미결정 (OD-23 채택 확정) |
| A8 | Muse | 2A-05 | 채팅·Moment·미디어·안전 규칙 (SAFETY 79건) | A1 | A5~A7, A9와 병렬 | 규칙 출처 완비, 차단 전파 표 | MERGED | #58, `phase2a/chat-safety/` (10파일) | UNKNOWN 20, OD-10/13/14 등 연결 |
| A9 | Muse | 2A-06 | Push·비동기 전달 규칙 (PUSH 70건), APNs 이식 분리 | A1 | A5~A8과 병렬 | 이식 규칙과 Expo 전용 폐기 규칙 분리 | MERGED | #56, `phase2a/push/` (11파일) | 운영 cron/Vault/APNs 자격 UNKNOWN |

조정 메모: 공식 2A-10(RM-01 삭제 + T-007 가드 확인)은 A4(PR #51, RM-01)와 A7(PR #59, T-007)로 분할 수행돼 산출물 기준 완료 상태다. A12 게이트에서 최종 확인한다.

### Wave 3 — 검증 자산·의존성 폐쇄·통합 (Phase 2A 종료)

| ID | Agent | 공식 Task | 목표·핵심 산출물 | 선행 | 병렬 | 완료 조건 | 상태 | PR·산출물 경로 | 차단·미결정 |
|---|---|---|---|---|---|---|---|---|---|
| A10 | Muse | 2A-08 | 기존 테스트 자산 매핑·검증 공백 정리 (이식/대체/폐기 판정) | A5~A9 | A11과 병렬 | REQUIRED 규칙마다 검증 수단 지정 | MERGED | #65, `phase2a/test-assets/` (7파일) | GAP 30건은 후속 Phase 이관 |
| A11 | Codex | 2A-09 | 의존성 폐쇄 분석·baseline-EXCLUDE 목록 확정안, 제거 가능성 판정 | A1~A9 | A10과 병렬 | 제외 객체가 유지 경로에서 도달 불가임을 그래프로 증명 | MERGED | #66, `phase2a/dependency-closure/` | UNDECIDED 1,539·UNKNOWN 46 보수 보호, 분리 미완 6건은 B 단계 이관 |
| A12 | Muse | 2A-11 | Phase 2A 통합 검증·마이그레이션 전략 비교·OD-23 결정 기록 | A10, A11, 2A-10 | 없음 (순차) | OD-23 결정 기록 없이는 Phase 2B 진입 불가 | MERGED | #67, `phase2a/integration/` (6파일), Gate 1 GO 판정 | 프로비저닝·종료 별도 승인, 2A-04 부분 충족·운영 UNKNOWN 5항목 이관 |

### Wave 4 — 공통 아키텍처 핵심 설계 (Phase 2B 전반)

전 패키지가 Gate 1(OD-23 결정) 이후에만 착수한다(05 §5). Gate 1 GO 유지, B1은 PR #68 병합으로 MERGED/COMPLETE이며 Q1~Q10 반영(PR #69 병합) 후 Phase 2B가 진행 중이다. B9는 PARTIAL/REVIEW, B3 초안은 DRAFT이며(PR #70 병합), B2 설계는 병합됐다(PR #72). 2026-12-20 저녁 Q11~Q13으로 B1 Delta가 [phase2b/matching-policy-delta/](phase2b/matching-policy-delta/README.md)에 기록됐고 B2/B5 Delta가 후속이다. 2B 범위는 횡단 규칙+계약 골격이며, 도메인 상세는 Phase 3~6 슬라이스 첫 단계에서 확정한다. B3 최종 확정은 B4 이후로 유지하고 초안은 DRAFT다.

| ID | Agent | 공식 Task | 목표·핵심 산출물 | 선행 | 병렬 | 완료 조건 | 상태 | PR·산출물 경로 | 차단·미결정 |
|---|---|---|---|---|---|---|---|---|---|
| B1 | Muse | 2B-01 | 공통 데이터 모델·ERD 골격 (도메인 경계·식별자·소유권·공통 불변식) + 신규 Owner Decision(OD-02/03/07/09/10, Q1~Q10 정합화) 정본 반영 | Gate 1 (2A-02~2A-05, 2A-11) | 없음 | 전 REQUIRED 규칙이 모델에 자리 있음, 상세는 슬라이스로 이관 명시 | MERGED/COMPLETE | PR #68, `phase2b/domain-model/` (7파일). Q1~Q10 후속 갱신 PR #69 병합(main `46483d8`), Q11~Q13 B1 Delta는 `phase2b/matching-policy-delta/` | 잔여 정책은 B2~B9 차단 조건으로 이관. Gate 1 조건부 이관 유지 |
| B2 | Codex | 2B-02 | 상태 전이·불변식·동시성 횡단 규칙 (Q1 동시 매칭·일정 충돌, Q2 명시 수락, Q3 Team 해체, Q4 조건 승인, Q6 만남 후 유지, Q11 팀 찬성, Q12 예치 승인·대기, Q13 자동 성립) | B1, Q1~Q13 반영 | B3 초안·B4·B5·B9와 병렬 | 불법 전이가 제약/함수로 차단 가능하게 설계 | MERGED + DELTA_DESIGN_SUBMITTED | PR #72, `phase2b/state-concurrency/`, 인수인계 `phase2b/matching-policy-delta/b2-handoff.md` | 공동 TX 설계 제출; 일정·알림·취소 등 slice 정책 및 실행 검증 잔여. 개인정보·보안 제약은 privacy/security handoff 참조 |
| B3 | Muse(분석 초안) / Codex(최종 기술 설계) | 2B-04 | 위협 모델·권한 매트릭스 초안, 이후 인증·권한·RLS·RPC 보안 경계 최종 확정 | B1 + B4 재통합·최종 검증(2B-03) | 초안은 B2/B4/B5/B9와 병렬 | anon/authenticated/service_role 경계가 객체별로 명시(최종 판정은 B4 이후) | DRAFT (최종 NOT_STARTED) | PR #70 병합, [phase2b/security/](phase2b/security/README.md) 5파일 | OD-03 잔여, OD-22 OPEN. 최종 확정은 B4 재통합 이후, 반대·예치 승인 인가 표면 입력 추가(Q11/Q12). B3 COMPLETE 선언 금지 |

조정 메모: 실행 계획상 B2·B3는 B1 완료 후 병렬이지만, 공식 의존성은 2B-04(B3)가 2B-03(B4)에 의존한다. 공식 계획을 우선하므로 B3의 확정 산출물은 B4 계약 골격 이후에 닫고, B1 이후 병렬로 진행할 수 있는 것은 위협 모델·권한 매트릭스 초안까지다. 착수 시점에 이 경계를 작업 지시에 명시한다.

### Wave 5 — 공통 아키텍처 세부 설계 및 통합 (Phase 2B 후반)

| ID | Agent | 공식 Task | 목표·핵심 산출물 | 선행 | 병렬 | 완료 조건 | 상태 | PR·산출물 경로 | 차단·미결정 |
|---|---|---|---|---|---|---|---|---|---|
| B4 | Codex | 2B-03 | 공통 API 계약 골격·오류·멱등성, anon 표면 최소화, 관계별 접근·명시 수락·조건 버전·예치 승인·팀 찬성/배정/자동 성립·일정 충돌 오류·후보 사진 인가·접근 철회 | B1, Q1~Q13 반영, B2/B5 Delta | B2·B5·B9·B3 초안과 병렬 | 전 액션에 계약 자리와 오류 체계 존재 | DELTA_DESIGN_SUBMITTED / FREEZE_PENDING | PR #71 초안 + PR #74 통합본 병합, `phase2b/api-contracts/`, 인수인계 `phase2b/matching-policy-delta/b4-handoff.md` | Q11~Q13 Delta 제출. A2 과대근사 448행(위치 확정 405/미확정 43)·응답 UNKNOWN 잔여 157행 확정 필요(R-24), RTD-01~10 재검토와 PD 정책 잔여. 개인정보·보안 제약은 privacy/security handoff 참조 |
| B5 | Codex | 2B-05 | 크레딧 원장·정산 아키텍처 (매칭 시작 예치 원자성, 잔액 부족 대기, 배정 전 반환·승계, 반환·노쇼 몰수, 독립 폐쇄 입증) | B1, A7, Q7/Q12 반영 | B2·B4·B9와 병렬 | 중복 차감·음수 잔액이 구조적으로 불가 | PARTIAL + DELTA_DESIGN_SUBMITTED | PR #73, `phase2b/credit-ledger/`, 인수인계 `phase2b/matching-policy-delta/b5-handoff.md` | 크레딧 독립 폐쇄(R-04/GAP-027), OD-04 수치, 취소 기한·부분 참석 정책안. 충돌 부분은 현재 목표 계약 아님. 원장 보존·계정 삭제 경계는 privacy handoff 참조 |
| B6 | Codex | 2B-06 | APNs·Queue·Worker·장애 복구 설계 | A9, B4 재통합·최종 검증 | B4·B5·B9와 병렬 (공식 의존성은 2B-03) | Expo 토큰 전제 0건 | NOT_STARTED | — | OD-16/21 자격 해당 부분. 후보 확인·반대 기한·예치 승인·잔액 대기 알림 종류 입력(Q11/Q12). R2-0(PR #88)의 로컬 outbox·토큰 계약은 B6 공식 완료가 아니며 B6 입력으로 승계한다 |
| B7 | Muse | 2B-07 | Web 아키텍처 및 참여 범위 비교·결정 (OD-19, 웹 투표 여부 포함) | A3, A12, B4 재통합·최종 검증 | 의존성 충족 후 | 방식 1개와 웹 투표 여부 확정 | NOT_STARTED | — | OD-19 결정 필요(웹 찬성·반대·철회·예치 승인 범위 포함) |
| B8 | Codex | 2B-08 | Baseline 구성·마이그레이션 순서 (Clean Baseline 명세) | A11, B3, B5, B6, B9 | 의존성 충족 후 | 포함/제외가 객체 단위로 확정, PASS 공유분 삭제 대상 0 | NOT_STARTED | — | OD-12, OD-06/11/22 해당 부분. B2/B5 Delta·B4 재통합 완료가 선행에 추가 |
| B9 | Muse(정책·분석) / Codex(핵심 기술 설계 검토) | 2B-09 | 개인정보 인벤토리·관계 기반 접근·생명주기·보존·삭제·익명화 정책 (Q8/Q9/Q10 포함) | A5, A8, B1, Q1~Q13 반영 | B2·B4·B5·B3 초안과 병렬 | 전 개인정보 항목에 수집·공개·보존·삭제 규칙 존재 | PARTIAL/REVIEW + REQUIRES_UPDATE (Q11~Q13 입력) | PR #70 병합, [phase2b/privacy/](phase2b/privacy/README.md) 8파일 | 투표 공개 범위, 예치 승인·일정 예약·추천 데이터, 보존 기간·필수 범위, AI 사진 공개, GPS 세부 등 미결정 |
| B10 | Muse(통합 검증, 필요시 Codex 기술 검증) | 2B-10 | Phase 2B 통합 검증 (Gate 2) | B1~B9 | 없음 (순차) | 전 산출물 리뷰 통과 기록 존재 | NOT_STARTED | — | B4 동결 미완, B9 PARTIAL/REVIEW 또는 B3 DRAFT 상태에서는 Gate 2 GO 금지 |

조정 메모: 환경·공급자 설정 명세는 별도 패키지가 아니라 관련 인증(B3)·Push(B6)·Web(B7)·Baseline(B8) 설계에 포함한다. 스키마·계약에 영향을 주는 OD는 Gate 2까지 일괄 유예하지 않고 해당 설계 작업 시작 전에 해결한다(05 §9의 결정 작업 열 참조).

### Wave 6 — 공통 백엔드 기반 구축 (Phase 2C 전반)

Strategy B 채택이 확정됐으므로 C1은 신규 환경 프로비저닝(별도 Owner 승인 후), C2는 Clean Baseline 골격으로 수행한다.

| ID | Agent | 공식 Task | 목표·핵심 산출물 | 선행 | 병렬 | 완료 조건 | 상태 | PR·산출물 경로 | 차단·미결정 |
|---|---|---|---|---|---|---|---|---|---|
| C1 | Codex | 2C-01 | 승인된 전략에 따른 격리 DB Baseline 구축 (새 Supabase 환경 프로비저닝, owner 승인 후) | Gate 2 (B8, B10, owner 승인) | C3와 병렬 가능 | Auth 설정(D-05/D-11) 확인, 구 환경 무변경 | NOT_STARTED | — | 프로비저닝 명시 승인 필요 |
| C2 | Codex | 2C-02, 2C-03 | 공통 스키마·보안 기반 구현 (baseline 골격, RLS 헬퍼, 신원 기반 스키마 골격) | C1 (공식: 2B-04/2B-08/2B-10, 2B-09) | 없음 (C1 후 순차) | 클린 설치(또는 업그레이드) 성공, 제외 객체 부재, 타인 데이터 접근 차단 | NOT_STARTED | — | OD-12, OD-22 |
| C3 | Muse | 공식 Task 없음 (2C-01/2C-09/2C-10 보조) | 환경·공급자 설정 및 운영 문서 | Gate 2 | C1·C2와 독립 진행 가능 | 설정 체크리스트·운영 문서가 실제 구성과 일치 | NOT_STARTED | — | 공급자 운영 상태 UNKNOWN 해소 필요 |

조정 메모: C3는 공식 Task가 없는 실행 관리 패키지다. 공식 산출물(환경 분리, seed/demo 분리 2C-09, 관측 기반 2C-10)의 문서화를 담당하며, 공식 Task의 완료 판정을 대체하지 않는다.

### Wave 7 — 공통 백엔드 기능 구현 (Phase 2C 후반)

공통 기반(C2)과 작업별 파일 소유권이 확정되면 병렬 실행한다. 2C 범위는 골격+검증된 재사용 로직까지이며, 기능별 액션 구현은 Phase 3~6 슬라이스 몫이다.

| ID | Agent | 공식 Task | 목표·핵심 산출물 | 선행 | 병렬 | 완료 조건 | 상태 | PR·산출물 경로 | 차단·미결정 |
|---|---|---|---|---|---|---|---|---|---|
| C4 | Codex | 2C-04 | 크레딧 원장 기반 (계정·분개·dedupe·잔액 조회 골격) | C2, B5 | C5~C7과 병렬 | 중복 분개 0, 잔액=분개 합, 액션 미구현 명시 | NOT_STARTED | — | — |
| C5 | Codex | 2C-05, 2C-06 | 인증·권한·Edge 기반 (Bearer 검증, PASS 연동 골격) | C1 (공식: 2C-01, 2C-05) | C4, C6, C7과 병렬 | 네이티브 Bearer PASS, 위조 값 거부(골격 범위) | NOT_STARTED | — | PASS 실검증은 Phase 3(3-6) |
| C6 | Codex | 2C-07 | APNs·비동기 Worker 기반 (토큰 테이블, claim/retry, 전송 어댑터 골격) | C2, B6, APNs 자격 | C4·C5·C7과 병렬 | Expo 의존 0, 재시도·무효 토큰 골격 검증 | NOT_STARTED | — | OD-16/21 자격, 실기기 검증은 Phase 4 |
| C7 | Muse | 2C-08, 2C-09, 2C-10 | 테스트 준비·운영 문서 (CI baseline 검증, seed/demo 분리, 관측 기반) | C1·C2, C3 | C4~C6과 병렬 | baseline 깨지면 CI red, prod mock/fixture 0, 무설정 경보 | NOT_STARTED | — | OD-22 운영 지표 권한 |

### Wave 8 — 공통 백엔드 검증 (Phase 2C 종료)

| ID | Agent | 공식 Task | 목표·핵심 산출물 | 선행 | 병렬 | 완료 조건 | 상태 | PR·산출물 경로 | 차단·미결정 |
|---|---|---|---|---|---|---|---|---|---|
| C8 | Codex | 2C-11 입력 (공식 단일 Task 없음) | 인증·권한·보안 테스트 | C4~C7 | C9·C10과 병렬 | 권한 경계·RLS·Bearer 검증 증거 | NOT_STARTED | — | — |
| C9 | Codex | 2C-11 입력 (공식 단일 Task 없음) | 트랜잭션·동시성·원장 테스트 | C4~C7 | C8·C10과 병렬 | 원장 정합성·동시성 검증 증거 | NOT_STARTED | — | — |
| C10 | Codex | 2C-11 입력 (공식 단일 Task 없음) | Cron·Worker·재시도·장애 복구 테스트 | C4~C7 | C8·C9와 병렬 | 재시도·복구·경보 검증 증거 | NOT_STARTED | — | 운영 cron 등록 상태 UNKNOWN |
| C11 | Codex | 2C-11 | Phase 2C 통합 검증 (Gate 3) | C8~C10 (공식: 2C-01~2C-10 전부) | 없음 (순차) | 공통 기반 테스트 green, 제외 객체 부재 증거 | NOT_STARTED | — | — |

조정 메모: C8~C10은 공식 2C-11 게이트 판정의 입력 증거를 만드는 실행 분해이며, 공식 Task를 새로 만들지 않는다. 게이트 판정 자체는 C11(2C-11)이 수행한다.

### 4.9 R0~R11 Vertical Slice 실행 Wave

R Wave는 A/B/C 분석·설계 패키지를 대체하지 않는다. B3~B9 잔여는 아래 매핑대로 관련 Slice 직전·구현 중에 닫고, 공식 완료 판정은 05 인수 기준을 따른다. Muse는 문서·조사·정책 추적·테스트 시나리오·기계적 정합화를, Codex는 코드·DB·RLS·트랜잭션·알고리즘·보안·실행 검증을 담당한다. 같은 파일을 두 Agent가 동시에 수정하지 않으며, 병렬 작업은 파일 소유권과 계약 경계를 분리한다.

| Wave | 목표·공식 Task | 선행 조건 | 병렬 가능 작업 | 담당 | 완료 기준 |
|---|---|---|---|---|---|
| **R0 / Phase 2C Foundation 안정화** | 격리 로컬 Clean Baseline, 공통 schema/migration, guard/receipt/outbox, 인증·인가/API/worker 골격, Swift API Client, CI·seed·관측 골격. 2C-02~2C-05, 2C-08~2C-10 로컬 부분 | Gate 2a, PR #78 foundation | R0-1/R1-A 완료분은 PR #78·#81, B6 로컬 outbox·토큰 계약은 R2-0(PR #88)으로 병합(§2 증거). 잔여는 공식 B6 설계, B8 잠정 baseline, seed·관측 골격이며 R0 완료로 표시하지 않는다. Muse는 B3/B6/B8 Slice 입력·테스트 시나리오 정합화 | Codex 주도, Muse 문서·시나리오 | 로컬 reset 반복·클린 설치·RLS/grants·receipt/outbox·Swift client 실행 테스트 증거. 원격 프로비저닝·공급자 호출 없음. Gate 3 아님 |
| **R1 / Phase 3 내부 계정·인증·프로필** | 계정·Auth·RLS·capability·Keychain·세션, 동의·프로필·지역·관심사·사진 저장, SwiftUI 온보딩 로컬 API 연결. 3-1~3-11 내부 부분(3-9는 인터페이스·폴백만) | R0 공통 경계, B3/B4/B9 R1 입력 | R1-A~R1-D 병합·실행 증거 확정. **이 R1-E 정합화 PR 병합 시 `LOCAL_COMPLETE`** (§4.9.1). Owner 승인 잔여는 R2-E/R2-F 이관. 계약·미결정 분류는 [r1-contract-handoff.md](r1-contract-handoff.md) | Codex 구현·검증, Muse 정책 추적·시나리오·정합화 | §4.9.1 R1-A~R1-E 로컬 인수 충족. 실제 Google/Apple·SMS·PASS·얼굴·AI와 3-12는 R8/R9 |
| **R2 / Phase 4 초대·팀 구성** | 초대 링크·명시 수락·선택·복수 팀(≤4)·팀 프로필/조건 초안·승인·안전·딥링크·알림 인박스 내부 여정(R2 Q1~Q7 입력). 4-1~4-4, 4-6, 4-7, 4-9~4-11 내부 부분 | R1 `LOCAL_COMPLETE`, B6 로컬 outbox·토큰 계약 (R2 Q1~Q7 2026-12-21, 토큰 운반 A 2026-12-22 확정) | R2-A~D `LOCAL_COMPLETE`(PR #91·#93·#94·#96 병합). R2-E-0 클라이언트 계약과 R2-E Q1~Q7 확정(2026-12-22, [r2-client-contract.md](r2-client-contract.md) §7) 후, Q5·Q6 backend 보완 **R2-E-0b**를 R2-E-1 관련 화면 연결의 선행 Slice로 수행한다. B7 웹 결정 조사, R3 원장 계약 준비와 병렬 가능 | Codex 구현·동시성, Muse 정책·시나리오 | 초대→수락 대기→선택→복수 팀 로컬 E2E, 상한·중복 쌍·해체·차단·열거 방지 검증. SMS/APNs 실제 발송과 4-12는 R8/R9 |
| **R3 / Phase 5 Credit Ledger** | append-only 원장, Available/Held, 예치 승인≠실행, 라운드별 hold, 반환·몰수 intent, dedupe·projection. 2C-04, 5-1·5-5·6-4 원장 부분 | R2 `LOCAL_COMPLETE` 판정(계약 준비만 병렬 가능), R1 계정 경계, B5 Delta, OD-04 수치(Q-C PENDING) 또는 비활성 정책 분기 | R2 후반에는 계약 준비만 병렬 가능하고 구현 착수는 R2 `LOCAL_COMPLETE` 판정 후이며, 예치 결합은 R3 계약 후. 구현 입력 handoff: [r3-credit-implementation-handoff.md](r3-credit-implementation-handoff.md) (READY=입력 준비, 착수 게이트·5-1 완료·활성화·R-04 폐쇄 아님, PD-Q12 SLICE_BLOCKER 유지. 2026-12-24 최종 정리: baseline main `4179d0a`, 계약 부록·R2/R4 경계·Q-A~Q-D 확장·Codex 단계별 프롬프트 포함. R2 `LOCAL_COMPLETE` 미선언이라 착수 게이트 미충족, PR #110 R2-F Draft 대기. 2026-12-24 Q-A/Q-B 승인, Q-C PENDING으로 활성화 차단 유지, Q-D R5/R6 연기) | Codex 주도, Muse 정책·정합화 | 중복·음수·부분 예치 불가, 잔액=분개 합, 실패 receipt/replay, 독립 폐쇄 그래프 증거 축적. R-04/GAP-027 최종 폐쇄는 실제 증거 종합 후 |
| **R4 / Phase 5 Matching Engine** | 조건 승인, 후보, Q11 팀 찬성, Q12 매칭 시작 예치, Q13 배정·Group·Appointment 자동 성립, 운영 골격. 5-1~5-7 내부 부분(5-6은 인터페이스·폴백만) | R2 `LOCAL_COMPLETE` 판정, 단계별 R3-A 동결/R3-B 병합, 구조 결정 S1~S7과 단계별 PD-04·PD-02·PD-08·PD-09a·B5-PD-08 및 세부 파라미터(재찬성 상한·기산점, 시간대 tie-break, 알림 필드, 자격 상실·제한 전환·대기 중 철회 처분) 결정(단계별 게이트는 handoff §7)(PD-Q11-1~5·Q-A-S1/S2·Q-B-S1/S2/S4·PD-Q13-1/3 승인 완료, Q-C는 활성화 게이트), PASS·얼굴 상태 모델 | B7 웹, R5 채팅 계약 준비와 병렬 가능. 구현 입력 handoff: [r4-matching-implementation-handoff.md](r4-matching-implementation-handoff.md) (CONDITIONAL_READY=입력 부분 준비, 착수·활성화 게이트 미충족. 2026-12-24 검토: baseline main `6d96f9d` (PR #112 병합), 상태 머신·TX 계약·미확정 정책·R4-A~F 분할·Codex 프롬프트 포함. R4 `LOCAL_COMPLETE`는 R4-D 병합+R4-F Simulator 실스택 검증 PASS 필수(R4-E 서버 검증만으로 선언 불가). R2 `LOCAL_COMPLETE` 미선언·R3 미구현이라 착수 게이트 미충족, PD-04·PD-02·PD-08·PD-09a·B5-PD-08과 세부 파라미터 BLOCKING_NOW 잔여, Q-C PENDING 활성화 차단, Q-D R5/R6 연기. 2026-12-24 Owner Decision 12개 승인 반영(decision-register §15)) | Codex 알고리즘·TX·검증, Muse 정책·시나리오 | 후보→투표→팀 찬성→배정→자동 성립 서버 검증(R4-E)과 SwiftUI Simulator 실스택 여정·시각 검수(R4-F, Q-C 비활성 시 fixture 정책 전제, 실잔액 검증은 Q-C 이후), 일정 충돌·공유 구성원·차단 제외·미배정 반환 검증. 실제 PASS·얼굴·AI와 5-8은 R8/R9 |
| **R5 / Phase 6 그룹·채팅·약속** | 그룹 수명, 채팅·Moment·미디어 내부 저장, 약속 세부 조율·추천 인터페이스, 홈·설정. 6-1~6-3, 6-6, 6-7, 6-9 내부 부분 | R4 Group/Appointment, B9 보존·공개 범위 Slice 입력, PD-Q13-2 또는 비활성 분기 | R6 정산 계약, R7 웹 표면 준비와 병렬 가능 | Codex 구현·보안, Muse 정책·시나리오 | 비구성원·차단·Group 종료 접근 차단, 채팅/Moment·약속 조율 로컬 E2E. MapKit 표시는 내부 구현, 외부 장소·교통 공급자와 운영 미디어 검증은 R8/R9 |
| **R6 / Phase 6 참석·정산·Friendship** | 참석 판정 입력, 취소·노쇼 정산, 지갑, 호감·Friendship, 계정 삭제·보존 연쇄. 6-4, 6-5, 6-8, 6-10의 Friendship·삭제 부분(6-10 AI 부분은 OD-11 결정 후 R8) | R3 원장, R5 약속, PD-Q12-5/6·PD-Q13-4 또는 비활성 분기 | R7 웹·통합 시나리오와 병렬 가능 | Codex TX·검증, Muse 정책·정합화 | 참석/취소/노쇼 정산 멱등성, 지갑=원장, 상호 호감 Friendship, 삭제 후 접근 차단 로컬 검증. 실기기 GPS·정책 수치·6-11은 R8/R9 |
| **R7 / Phase 7 웹·내부 E2E** | 웹 가입·초대·체험·소개·접근성·법적 표면 내부 구현, R1~R6 전 여정 통합·회귀, B3~B9 증거 종합. 7-1~7-3 내부 부분 | B7/2B-07 결정, R2 초대 계약, R1~R6 로컬 Slice | 공급자별 R8 준비 조사와 병렬 가능하나 실제 연결·배포 금지 | Muse 문서·웹 범위·시나리오, Codex 코드·보안·E2E | 웹 내부 여정과 전 Slice 로컬 E2E, 접근성·실데이터 비노출·회귀 증거. 실제 도메인·콜백·독립 가동과 7-3 공식 완료는 R8/R9 |
| **Gate 2 판정 지점 (2B-10)** | B3~B9 설계·계약 동결과 R1~R7 로컬 Slice 증거 종합 판정. R8 구현 증거는 판정 입력이 아니다 | B3/B4/B6/B7/B8/B9 공식 완료 경계 충족, C-69/OD-12 결정, DEP-G1-01 증거 종합 | 없음(순차 판정) | Muse 증거 정합화, Codex 기술 검증 | 05 Gate 2 기준 PASS/FAIL 명시. FAIL이면 R8 활성화 금지 |
| **R8 / Phase 3~7 실제 외부 공급자 연동** | 승인된 환경 프로비저닝과 Supabase Auth·SMS·Google/Apple·PortOne PASS·얼굴 판정·APNs·장소/교통·AI 어댑터 연결. 2C-01, 2C-05~2C-07, 3-9, 4-5, 4-8, 5-6, 6-10 AI 부분 | **Gate 2(B10) 공식 판정**, 운영 UNKNOWN 5항목(DEP-G1-02) 조회 완료, 프로비저닝·공급자별 계약/자격/비용/개인정보 승인, OD-11 결정 | 공급자별 어댑터는 계약·파일 소유권 분리 시 병렬 가능 | Codex 연동·보안·실행 검증, Muse 정책·운영 문서·정합화 | 공급자별 sandbox/TEST→승인 환경 연결, 콜백·서명·재인가·실패/재시도 증거. `PROVIDER_INTEGRATED`까지만 표시 |
| **R9 / 스테이징·실기기·Gate 인수 검증** | 스테이징·실기기·실번호·실계정 여정으로 Gate 3와 Phase 3~7 종료 기준 판정. 2C-11, 3-12, 4-12, 5-8, 6-11, 7-3 | R8 완료, DEP-G1-01/02 최종 증거(R8 전 조회 결과 포함) | Gate별 증거 수집은 병렬 가능, 판정은 의존 순서대로 | Codex 실행 검증, Muse 증거 정합화·Gate 문서 | 05 공식 인수 기준별 PASS/FAIL 증거. 미충족 Gate는 GO로 표시하지 않음 |
| **R10 / Phase 8 레거시 제거** | RM-28 게이트 후 Expo 모바일·결제/Kakao/이메일·Expo Push 등 잔여 레거시 제거. 8-1, 8-2, 8-3a~8-3c, 선택 8-4 | R9 공식 인수, 8-1 전 항목 증거 | 제거 단계는 8-3a→8-3b→8-3c 순차 | Codex 코드·CI, Muse 제거 근거·문서 정합화 | Full CI·웹 회귀·PASS 무손상·삭제 참조 0. 구 환경 종료·삭제는 8-4 별도 승인 |
| **R11 / Phase 9 출시 검증** | 루트 도구 체인·CI·문서 정리, 스토어 빌드·운영 체크리스트·릴리스 검증. 9-1~9-3 | R10 완료, 출시·스토어 별도 승인 | 문서 정리와 릴리스 증거 수집 병렬 가능 | Codex 검증, Muse 문서·정책 추적 | 9-3 출시 게이트 PASS 또는 명시 연기, 잔여 UNKNOWN/OD 소유자·기한 기록 |

#### 4.9.1 R1 세부 인수 조건

| 단계 | 범위 | 로컬 완료 기준 |
|---|---|---|
| R1-A (**로컬 완료, PR #81 병합**) | 내부 계정·Auth·RLS·capability·Keychain·세션 | 가입/PASS/얼굴/자격 상태 분리, capability 단일 출처, anon/authenticated/service 경계, 세션 저장·복원·만료·계정 전환 격리, fake OAuth/OTP 경계 테스트. 증거: §2 |
| R1-B (**로컬 완료, PR #83 병합**) | 동의·프로필·지역·관심사·사진 저장 | R1 Q1-A~Q6-B(2026-12-21) 확정 입력: 가입 완료 집합, F-12 독립 필수 동의, 후보 사진 공개 기본값 ON/OFF 시작 불가, validation·178개 카탈로그, 나이·성별 모델 포함·기타 선택정보 연기, 제한 계정 안내·거부·탈퇴 요청 경로. 동의 버전·공개 범위, 프로필/지역/관심사 저장·복원, 인증 원본과 공개 프로필 사진의 저장·접근 분리, 사진 형식·메타데이터 검증, 삭제·접근 철회 상태. 증거: PR #83 foundation success + PR #86/#89 clean·전진 업그레이드 전체 스위트(§2). #83 head iOS 실패 2건은 숨기지 않으며 이후 통합 증거로 대체한다 |
| R1-C (**로컬 완료, PR #86 병합**) | SwiftUI 온보딩 실제 로컬 API 연결 | Release가 fake 성공으로 진행하지 않고, 로컬 내부 API의 성공·pending·실패·재시도 상태를 화면에 반영. PASS·얼굴은 비동기 pending 상태 표현 가능. 증거: PR #86 체크 16/16 + PR #89 실제 iOS/HTTP 여정·Release 격리. 실패·재시도의 실제 UI 전이 일부는 아래 이관표대로 NOT_RUN |
| R1-D (**로컬 완료, PR #89 병합**) | 내부 E2E·보안·회귀 검증 | 가입 시작→동의→프로필→사진→가입 확정 로컬 여정, 타 계정·비인가 접근 거부, 멱등·중복 확정, 계정 전환 오염, Demo/Release 경계 회귀. 증거: 실제 E2E 3/3, iOS 회귀 76/76, Foundation clean+업그레이드 4경로, PR #89 체크 16/16. 아래 이관 항목의 실제 UI 검증은 NOT_RUN이며 PASS로 기록하지 않는다 |
| R1-E (**이 정합화 PR; 병합 시 R1 `LOCAL_COMPLETE`**) | 구현 결과 정본 정합화 | 실제 계약·상태·테스트 증거를 05/06과 관련 계약(01/03, decision-register §11, api-catalog(B4 입력), R1/R2 handoff)에 반영하고, 토큰 fragment·rate-limit는 B3 입력, 전화번호 보존 잔여는 B9 입력으로 승계하며, R8로 남은 공급자 항목과 공식 3-12 미완료를 명시. B3 DRAFT·B4 FREEZE_PENDING·B9 PARTIAL/REVIEW 상태는 승격하지 않는다 |

**R1 판정 (2026-12-22):** R1-A~R1-D 인수 기준의 핵심 여정·보안·회귀는 실제 실행 증거로 충족됐고, 아래 잔여의 실제 UI 검증은 NOT_RUN이지만 Owner가 R2-E/R2-F 이관을 승인해 판정을 막지 않는다. 이 R1-E PR 병합으로 **R1 `LOCAL_COMPLETE`**가 성립한다. `ONBOARDING_E2E_HANDOFF.md`의 PARTIAL은 이 이관 항목 때문이며, 잔여를 PASS로 기록하지 않는다.

| 이관 항목 (실제 UI 검증 NOT_RUN) | 기존 부분 증거 | 이관처 |
|---|---|---|
| 일반 Home 미연동(가입 완료 `.ready`까지만 연결) | 실제 E2E에서 `.ready` 도달 PASS | **R2-E** Team/Home SwiftUI 연동에서 연결 |
| 사진 reserve/upload 중 앱 종료·재실행 복원 | 서버 사진 재시도·접근 철회 PASS, pending 복원 계약 존재 | **R2-E** 상태 반영 + **R2-F** 실제 UI 검증 |
| mutation 응답 유실, 네트워크 연결 끊김 | XCTest 전송 오류 처리 PASS | **R2-E** 실패·재시도 상태 + **R2-F** 실제 UI 검증 |
| revision 충돌, JWT 만료의 실제 UI 전이 | HTTP/SQL에서 revision 충돌·JWT 만료/refresh PASS | **R2-F** 실제 UI 검증(필요 시 R2-E 화면 보완) |

R2-A 착수 조건은 이 PR 병합으로 모두 충족된다: ① R1 `LOCAL_COMPLETE`, ② B6 로컬 outbox·토큰 계약(R2-0 PR #88 병합, 체크 16/16, PR #89 업그레이드 회귀 PASS), ③ 초대 토큰 운반 방식 A(URL fragment, 2026-12-22 Owner 확정; 01 §2.2, 03 C-08/C-15/C-25, decision-register §11). 공식 B6 완료·Gate 2/3 통과가 아니며, 공개 미리보기/수락 endpoint의 rate-limit·열거 방지 메커니즘 구현과 관계 인가 wrapper는 R2-A 자체 범위다(수치는 설정 분리, PSD-07). 생산 키 보관·전화번호 보존 기간·실제 수집, worker 정식 신원·복구·APNs fence는 Gate 2/R8 잔여다.

R1 입력은 B1 도메인 모델, B2 가입 상태 전이, B4 IDN 계약·RTD, B3 권한 매트릭스 초안, B9 공개·보존 정책, Gate 2a foundation, Swift `OnboardingService` 프로토콜이다. 실제 공급자 SDK·자격·실번호·PASS 채널은 R1 입력이 아니며 R1을 차단하지 않는다. PSD-02/PSD-07 등 수치·세부 계약은 R1 구현 직전에 확정하되, 확정 전에는 응답 균일성·시도 제한·rate-limit의 자리만 고정하고 임의 수치를 제품 정책으로 승격하지 않는다.

#### 4.9.2 B3~B9 잔여 설계 매핑

| 패키지 | 현재 상태 | Slice별 처리 시점 | 공식 완료 경계 |
|---|---|---|---|
| B3 보안(2B-04) | DRAFT | R0 공통 grants/RLS/writer guard, R1 Auth/capability/session, R2~R7 관계 인가, 공급자 콜백·worker 인증 설계 | 설계는 Gate 2 전 최종 확정, R8 콜백·worker 구현 증거와 분리 |
| B4 API 계약(2B-03) | FREEZE_PENDING | R1부터 Slice별 계약 상세 확정, RTD/R-24 관련 증거를 해당 Slice에서 닫음 | 전 Slice 계약·증거 종합 후 Gate 2 전 동결 판정 |
| B5 크레딧 원장(2B-05) | PARTIAL | R3 원장 구현·증거 축적, R4 예치 결합, R6 정산, R7 증거 종합 | R-04/GAP-027(DEP-G1-01)은 Gate 2 판정 입력으로 종합하고 실제 독립 폐쇄 증거로만 종료. 미폐쇄 시 관련 R8 크레딧 활성화 차단 |
| B6 Push/Worker(2B-06) | NOT_STARTED (공식) / 로컬 계약 R2-0 완료 | R2-0(PR #88) outbox lease·fence·토큰·암호화 전달 의도·인박스 투영 로컬 계약, R2 생산자·공개 endpoint rate-limit, R4/R5 알림 종류, Gate 2 전 worker 인증·장애 복구 공식 설계, R8 APNs 어댑터 | 실제 APNs·실기기 증거는 R8/R9, 로컬 계약과 공식 설계 완료를 구분 |
| B7 웹(2B-07) | NOT_STARTED | R2~R6과 병렬 조사·결정, R7 구현 직전 확정 | OD-19 웹 방식·웹 투표 범위 결정 없이는 R7 공식 범위 확정 금지 |
| B8 Baseline(2B-08) | NOT_STARTED | R0 잠정 로컬 baseline·포함/제외·seed·secret 분리, Slice별 객체 추가, R7 최종 인벤토리 | 최종 명세는 Gate 2 전 확정(R0 산출물은 그 전 잠정본), R8 프로비저닝 입력. PASS 공유분 보호 유지 |
| B9 개인정보(2B-09) | PARTIAL/REVIEW | R1 동의·사진·삭제, R2 초대·연락처·안전, R4 후보 사진·투표 공개, R5 채팅·Moment·GPS, R6 보존·정산, R7 종합 | 미결정 기간·범위는 PENDING_DECISION으로 운반하고 Gate 2 전 기술 검토 종합 |

승인 경계:

- 승인은 네 층으로 분리한다. ① Gate 2a 격리 로컬 foundation. ② Owner R Wave 지시에 따른 R0-1/R1-A 병렬 착수와 R1~R7 로컬 내부 구현 유예(공식 Phase/Gate 진입 의존성보다 먼저, 격리 로컬·비활성·미배포 한정). ③ R8 프로비저닝·공급자 승인. ④ R10 삭제·R11 제출 승인. ②는 Gate 2/3 GO, 공식 Phase 진입·완료, 원격·공급자·배포 승인이 아니다.
- R1~R7 로컬 구현 중 미결정 정책 분기는 비활성으로 남긴다. OD-11은 R8 진입 전까지 결정해야 하며 결정 전 AI는 기존 Swift 프로토콜·비활성 폴백 유지까지만 허용한다. 미결정이면 3-9/5-6/6-10 AI 부분과 관련 Gate가 차단되고, F-17/F-51 폐기·연기는 별도 OD 변경이 필요하다. C-69(Kakao 교통)/OD-12 존폐는 공식 기준대로 Gate 2 전에 결정하며, 미채택 기본값은 승인된 기본값이 아니다.
- R8 전에는 Gate 2(B10) 판정, 운영 UNKNOWN 5항목(DEP-G1-02) 조회, 신규 환경 프로비저닝, 공급자별 계약·자격·비용·개인정보 처리를 각각 확인·승인받는다. 공급자별 상태는 개별 관리하되, 필수 공급자가 막힌 Gate는 R9에서 GO로 판정하지 않는다. R10 구 환경 종료·삭제와 R11 스토어 제출도 별도 승인이다.

### 4.10 P0~P8 정책 전환 실행 단계 (P0-C 통합, 2026-12-25)

승인 50개와 P0-B 설계를 반영한 실행 단계 정본이다. R0~R11·공식
Phase/Task/Gate 매핑은
[product-policy-delta/05-roadmap-mapping.md](product-policy-delta/05-roadmap-mapping.md)를
참조한다. 공식 Phase/Task/Gate ID와 인수 기준은 유지하고 완화하지
않는다. 단계 완료 표기는 `LOCAL_COMPLETE` /
`PROVIDER_INTEGRATED` / `OFFICIAL_GATE_PASS`를 분리하며, 로컬
완료를 공식 Gate 완료로 승격하지 않는다. P0-A·P0-A.1·P0-B·P0-C·P0-D는 병합 완료됐다(PR #114~#118,
main `b91202a`). P0-D 판정은 Design Freeze CONDITIONAL_GO,
P1 Entry GO이며 동결 제외 목록은 각 단계 entry condition이다.

| 단계 | 목표 | 담당 | 핵심 게이트 |
|---|---|---|---|
| P0-A | 제품 정책 정본화·영향 분석 | Muse | PR #114 병합 완료 |
| P0-A.1 | Owner 승인 36개 레지스트리 | Muse | PR #115 병합 완료 |
| P0-B | 핵심 도메인·기술 계약 재설계 (설계만) | Muse | PR #116 병합 완료. 승인 44개 반영 |
| P0-C | 전체 정본 통합·실행 게이트 정합화 | Muse | PR #117 병합 완료. 승인 50개 반영 |
| P0-D | 독립 검증·착수 판정 (Gate 2 아님) | Muse | PR #118 병합 완료. CONDITIONAL_GO / P1 Entry GO |
| P1 | 기존 Foundation 검증·변경 범위 정합화 | Muse | Sprint 1 S1-A. PR #110·R2 검증 잔여 포함, R2 판정은 여기서 |
| P2 | 약속 등록 및 팀 추천 | Muse | Sprint 1 B-2/B-3·S1-C. SD-02 병렬 착수 |
| P3 | 상호 수락 및 약속 확정 | Muse | Sprint 1 D-1/D-2·S1-E. SD-02 병렬 착수 |
| P4 | 현금 노쇼 방지금 | Codex/Muse | 방지금 PP-OD 확정, 실제 PG는 P8 |
| P5 | 제한적 질문 및 연락용 채팅 | Codex/Muse | 질문·채팅 PP-OD 확정 |
| P6 | 오프라인 만남 및 애프터 | Codex/Muse | 판정·호감 PP-OD 확정 |
| P7 | 통합 검증 | Codex/Muse | Gate 2 판정은 P7 말미/P8 진입 전 |
| P8 | 외부 공급자 연동 및 출시 | Codex/Muse | Gate 2 GO·공급자별 승인 필수 |

기존 R3(Credit Ledger)는 P4 현금으로 대체되고 원장 패턴만 흡수 후보이며, R4(자동
라운드·투표·ASSIGN)는 P2 추천+P3 상호 수락으로 대체되고 동시성·journal 패턴만 흡수
후보다. R5 채팅은 P5로 축소되고 Moment는 보류, R8/R9는 P8(+P7 로컬 통합), R10은
P8 후반으로 매핑한다. DEP-G1-01/R-04·GAP-027은 현금 전환으로 명제 재정의가 필요하며
임의 폐쇄하지 않는다.

#### 4.10.1 단계별 정의 (P1~P8)

각 단계는 Goal, Scope/Non-scope, 선행·의존성, Owner Decision,
Technical Contract, Invariant, Test, 결정 선행조건, Definition of
Done, 검증 환경, Gate·외부 제한, handoff를 명시한다. 계약·불변식·
테스트 본문 정본은 p0-b/08·10이며 여기서는 ID만 연결한다.
미결정 분기는 `POLICY_NOT_DECIDED`로 비활성 구현하거나 결정 후로
미룬다. P3와 P4는 설계상 상호 의존하므로 계약 선행 확정(동의
완료→임시 예약→결제→확정 전이)과 실제 구현 순서를 구분한다.

**P1 — Foundation Closure**

- Goal: PR #110 보존·최신 main 통합 계획, R2-F 잔여 검증, 안전·초대·인증 blocker 처분.
- Scope: Simulator 여정·시각 검수, relaunch 복구, Release 확인, SAFE-R2D-08·INV-R2A-01/02 처분표. Non-scope: 신규 도메인 구현, 조건 모델 증거의 신규 정책 승격.
- 선행: P0-D 판정 (검증 자체는 병렬 가능). OD: OD-B18, OD-B24 일부.
- Contract/Invariant/Test: 기존 Formation 계약 유지분. 전용 T-PP 없음. 기존 회귀·upgrade 스위트 재사용.
- 결정 선행: blocker 처분 방향. DoD: R2 판정이 증거로 성립하거나 보류 사유가 항목별 명시됨. 필수 NOT_RUN이면 `LOCAL_COMPLETE` 선언 보류.
- 검증 환경: 로컬 실스택 + Simulator(실기기 아님). Gate: R2 판정은 Gate 2 GO가 아니다. 외부 연동 금지.
- Handoff: P2 착수 입력(유지 자산 목록, 잔여 blocker).

**P2 — Plan and Discovery**

- Goal: Plan·Plan Version, 공개 Plan 상한 3개, 탐색 인가·규칙 랭킹, 성별 hard filter, 실제 사진 ≥1·AI 표시, SwiftUI 탐색 화면.
- Scope: PP-C-01~04, 25. Non-scope: 신청·결제 활성화, ML 랭킹.
- 선행: P1 판정. OD: PP-OD-08·12~14·16·25, OD-B3, OD-B4. Contract: PP-C-01~04, 25. Invariant: INV-PP-01, 02, 09. Test: T-PP-01~07, 48.
- 결정 선행: OD-B3 잔여(제재), OD-B4 잔여(구성 표현), OD-B16 취향 항목, OD-B22 수치, OD-B24 재인증.
- DoD: 등록→탐색 로컬 여정 PASS, 비인가 사진 접근 거부, 정확 GPS 입력 0건. 검증: 로컬 실스택·SwiftUI 통합. Gate: 로컬 완료만, 외부 연동 금지.
- Handoff: 탐색 인가 관계와 Plan snapshot을 P3에 전달.

**P3 — Application, Consent and Reservation**

- Goal: 신청·수락·전원 동의, snapshot·terms_digest, 임시 예약, 일정 배타성, 동시성·취소 cascade.
- Scope: PP-C-05~08, 12. Non-scope: 실제 PG, 이중 확정 게이트 검증은 확정 전이가 있는 P4에서 수행.
- 선행: P2 후보 관계. OD: PP-OD-06·07·15·17, OD-B2(결제 창 게이트). Contract: PP-C-05~08, 12. Invariant: INV-PP-03, 04, 11, 12. Test: T-PP-08~12, 41, 45~47, 50~52.
- 결정 선행: OD-B25 btree_gist·fallback(BLOCKING_NOW), OD-B9, OD-B23, worker 스케줄러·DB 권한 확정.
- DoD: 동의·예약 경합에서 불변식 유지, 멱등·receipt replay. 검증: 동시성 TX 테스트·로컬 실스택. Gate: 로컬 완료만.
- Handoff: 동의 완료·임시 예약 상태를 P4 결제 입력으로 전달.

**P4 — Cash Payment and Settlement**

- Goal: provider-neutral Payment Port, local fake PG, 결제·환불·정산·대사, 장애 복구·보상 트랜잭션.
- Scope: PP-C-09~12, 26, 27, 29, 30. Non-scope: 실제 PG 연동, 피해팀 지급 활성화(외부 검토 전 비활성).
- 선행: P3 확정 전이 계약. OD: PP-OD-01~05, OD-B1, OD-B2. Contract: PP-C-09~12, 26, 27, 29, 30. Invariant: INV-PP-07, 08, 13~15, 17, 18. Test: T-PP-13~20, 40, 42.
- 결정 선행: OD-B7·OD-B17 외부 검토 착수, OD-B10, OD-B11, 운영자 표면 최소 구현.
- DoD: 중복 결제·이중 환불 불가, fake 장애 주입 복구, 서버 기록 일치. 검증: fake PG fault-injection·worker crash. Gate: 실제 PG는 P8, 지급 fail-closed 유지.
- Handoff: 정산 판정 입력을 P6 참석 판정과 연결.

**P5 — Questions and Temporary Chat**

- Goal: 질문 쿼터 3개, 당사자 전용 인가, 일상 공유형 답변, 미디어 업로드·접근 제어, 서버 시간 채팅 개폐.
- Scope: PP-C-13~16. Non-scope: 독립 피드·미션·보상 복원.
- 선행: P3 관계 인가, P4 확정 상태. OD: PP-OD-09·10·21·24-S1. Contract: PP-C-13~16. Invariant: INV-PP-06, 09, 10. Test: T-PP-21~26, 49, 52.
- 결정 선행: OD-B8 보존, OD-B13.
- DoD: 쿼터 우회·비인가·종료 후 접근 차단 검증. 검증: RLS/인가·로컬 E2E. Gate: 로컬 완료만.
- Handoff: 신고 증거·보존 정책을 P6·P7에 전달.

**P6 — Attendance, After and Reunion**

- Goal: 참석 증거·판정, 호감 창, 애프터 신청·수락, Friendship·개인 채팅, Group 유지 투표 24시간, 재만남·면제.
- Scope: PP-C-17~24, 26, 31, 32. Non-scope: GPS 자동 몰수.
- 선행: P3 확정, P4 정산 계약. OD: PP-OD-02~04·11·19·20·26, OD-B5, OD-B6. Contract: PP-C-17~24, 26, 31, 32. Invariant: INV-PP-03, 09, 16. Test: T-PP-19, 20, 27~39, 43, 44, 49.
- 결정 선행: OD-B12 수치, OD-B14, OD-B15, OD-B6 잔여.
- DoD: 판정→정산 멱등성, 호감 공개 규칙, 전원 동의 원자 확정. 검증: 로컬 실스택·동시성. Gate: 로컬 완료만.
- Handoff: 전 여정 시나리오를 P7에 전달.

**P7 — Local Integration**

- Goal: 실제 로컬 스택 통합, DB/API/Worker/SwiftUI E2E, upgrade·회귀, Release isolation, Gate 증거 준비.
- Scope: 전 여정 통합. Non-scope: 실제 공급자 연결, Gate GO 선언.
- 선행: P2~P6 로컬 완료. OD: PP-OD-23, OD-B19, OD-B21 판정 입력. Contract: PP-C-01~34 전체. Test: T-PP-40 및 전 T-PP 재실행, 단계 게이트 표(p0-b/10 §4).
- 결정 선행: Gate 2 입력 목록 확정, B3~B9 잔여 증거 종합.
- DoD: 로컬 전 여정 PASS/NOT_RUN 표 완성. 검증: 로컬 실스택. Gate: Gate 2 공식 판정은 P7 말미/P8 진입 전 공식 기준대로 수행하며 이 단계 완료가 GO가 아니다.
- Handoff: Gate 2 판정 자료와 P8 공급자별 인수 기준.

**P8 — External Providers and Release**

- Goal: 법률·PG 검토, 실제 외부 공급자 연동, 실기기·staging 검증, 운영·보안·정산 검증, 출시 준비.
- Scope: 공급자별 어댑터·인수, 레거시 제거. Non-scope: Gate 미충족 상태의 활성화.
- 선행: Gate 2 공식 판정, 프로비저닝·공급자별 승인. OD: OD-B7, OD-B17, OD-B20. Contract: PP-C-09, 10, 30 및 공급자 계약. Test: 공급자별 인수 테스트를 착수 전 신설한다(현재 T-PP 배정 없음).
- 결정 선행: PG 선정·현금 보관 형태, 피해팀 지급 활성화, 운영 UNKNOWN 조회.
- DoD: 공급자별 `PROVIDER_INTEGRATED`와 Gate별 PASS/FAIL 증거. 미충족 Gate는 GO로 표기하지 않는다. 검증: staging·실기기.
- Handoff: 출시 체크리스트와 운영 인수.

#### 4.10.2 Sprint 1 실행 순서 (P1~P3 통합, 2026-12-25 착수)

목표 완료일 2027-01-05. 종료 시 실제 로컬 스택에서 가입→프로필→
친구 초대→Team 생성→Plan 생성·공개→상대 팀 탐색→미팅 신청·수락→
전원 명시적 동의→임시 예약 여정이 동작해야 한다. 실제 현금 결제는
Sprint 2로 인계하고 임시 예약을 최종 Meeting 확정으로 표현하지
않는다. S1-A~F 전체를 Muse가 담당한다(2026-12-25 Owner 결정).
실행 정책 SD-01/02와 Sprint 1 Owner 결정 11개는
[product-policy-delta/04](product-policy-delta/04-owner-technical-decisions.md)
§0.3이 정본이며, 별도 정책·설계 PR 없이 구현 PR에 계약 보완·
migration·코드·테스트·문서 갱신을 포함한다.

| 단위 | 내용 | 선행 | 산출 |
|---|---|---|---|
| S1-A | Foundation Closure: PR #110 통합 판단, 유지 여정 검증, safety fence·차단 인가, SAFE-R2D-08/INV-R2A-01·02 영향, btree_gist 스파이크 | P0-D GO | 유지 자산 판정, SUPERSEDED 대응표 |
| B-1 | Foundation adapter: fence_version, discovery 자격 투영, 다중 사진 스키마, inbox kind, 오류 taxonomy | 없음(SD-02) | migration .017, API handoff |
| B-2 | Plan CRUD·양측 공개 승인·공개 상한 3 | B-1, 결정 1·3·5 | migration .018, PP-C-01/02 |
| B-3 | Discovery hard filter·랭킹·cursor·사진 발급 재인가 | B-2, 결정 3·9·10 | migration .019, PP-C-03/04 |
| S1-C | Plan/Discovery SwiftUI (ios/ 정본 유지) | B-2 계약·mock | 실 API 연결 |
| D-1 | Application·Consent(terms_digest, 활성 발신 상한 10) | B-2, 결정 2·6·8 | migration .020, PP-C-05~08 |
| D-2 | Reservation EXCLUDE·worker·cascade·충돌 범위 FIFO | D-1, 결정 4·7·11 | migration .021, Sprint 2 결제 인계 상태 |
| S1-E | Application/Consent/Reservation SwiftUI | D-1 계약·mock | 실 API 연결 |
| S1-F | 통합 E2E(성공+실패 여정), production readiness | B-3·D-2·S1-C/E | 로컬 실스택 E2E 증거 |

미해결 Foundation 안전성 결함에 의존하는 기능은 통합 완료로
선언하지 않는다. 공식 Gate, 외부 공급자 활성화, 출시 기준은
Sprint 1로 완화되지 않으며 병합은 Owner가 수행한다.

#### 4.10.3 출시 중심 실행 단위 (2027-01-01 재편)

기존 P7-A~E와 W0~W8 분할을 아래 7개 단위로 축소·매핑한다.
변경 표면을 공유하는 작업은 한 PR로 통합하고, 금융·인가·데이터
삭제처럼 독립 검증이 필요한 변경만 분리한다. 문서나 기능마다
별도 PR을 요구하지 않는다. 재사용이 원칙이다: Supabase
Auth/MFA, 기존 운영자 API(B1~B4), lifecycle Worker,
heartbeat/backlog를 그대로 쓰고, 별도 분석 플랫폼·메시지
브로커·새 관리자 백엔드를 만들지 않는다. 초기 출시에서
제외한다: 연락처 교환(Q27 C), AI 추천, 신규 취향 기능,
다국어·교통 연동. 안전한 호환 DTO 정리만을 위한 독립 PR은
만들지 않고 관련 변경에 포함한다. 계정 연결 공급자별 구현은
단위 7의 실제 인증 연동과 통합한다.

| 단위 | 필요 코드 변경 | 의존성 | 담당 | 완료 기준(DoD) |
|---|---|---|---|---|
| 1. Owner Decision 정본 종결 | 없음(문서 전용). 복구 레지스트리 저장, Q1~Q40 선택·정책 요약·출처·복구 등급·상태 등재, 번호·세부 확인 표시(OD-A1·A2 확정 반영) | 없음 | Muse | 선택 40/40, 04 §0.6·11 §6·본 절 정합, W2·W3 착수/차단 구분, Owner 확인 목록 제출 |
| 2. W1 도메인 종결 | PR #158 재사용(Q10/Q27 C/Q29/Q30/Q31 B/Q40, `.047`). 신규 PR 금지 | 단위 1 | Muse | #158 병합 완료(main `4588482`), Q1~Q9 회귀 유지 |
| 3. 운영 정책 구현(W2) | Q11~Q14·Q16·Q25·Q26을 OD-A3~A6·A11 확정값으로 기존 운영자 API·감사·OD-S4-04~09에 추가해 migration `.048`로 구현 완료(브랜치 `p7/w2-operating-policy`, 병합 전) | 단위 2 | Muse+Codex(인가·금융 경계) | 최신 head CI 검증·병합, W3 소비 계약(SLA·backlog·감사·결제 상태) 유지, 운영 활성화는 단위 5·7과 분리 |
| 4. 개인정보 및 Worker(W3) | Q15 보존표·Q20~Q23, 기존 연락처 동의 기록 파기, SLA·경보를 lifecycle Worker·heartbeat/backlog에 통합. 법정 보존·미디어 기산점·호스트·키 주기·경보 수신자는 확인·승인 전 국소 차단 | 단위 3 | Codex(Worker)+Muse | 확정분 purge·경보 로컬 검증, 물리 삭제는 이 단위에서만, 활성화는 별도 승인 |
| 5. 운영자 콘솔과 #156 디자인 통합 | 기존 운영자 API 소비 콘솔, #156 디자인을 현 main에 재기준해 서버 화면 통합, #158 반영 계약(연락처 UI 제거 등) 적용 | 단위 2, 3 | Muse+Codex(인가 경계) | 콘솔 조회·조작·감사 확인, 통합 트리 서버 여정 동작. 권한 활성화는 범위 밖 |
| 6. 로컬 실스택 통합 검증 및 Gate 2 차단 해소 | #153 하네스 4인 라이브 여정, Q24 B 재개 판단, SAFE-R2D-08·INV-R2A-01/02 처분 | 단위 2, 5 | Muse+Owner Mac | 전 여정 PASS/NOT_RUN 표, Gate 2 판정 입력 완성. 판정 자체는 Owner |
| 7. 외부 공급자·스테이징·실기기 검증 및 출시 | 승인 후 PG/SMS/PASS·얼굴/APNs/소셜 연동, 계정 연결 공급자 구현 통합, Worker 상시 실행·경보 활성화 | Gate 2 GO, 프로비저닝·공급자별 승인, 법률·PG 외부 검토(Q34·Q35, 번호는 OD-A1로 확정) | Codex+Muse | §4.10.4 체크리스트 전 항목 증거 확보 |

기존 표기 매핑(추적용, 중복 설명 없음): P7-A→단위 5,
P7-B→단위 5, P7-C→단위 6, P7-D→단위 6, P7-E→폐지(아래),
W1→단위 2, W2(신고·제재)→단위 3, W3(보존·삭제)→단위 4,
W4(콘솔)→단위 5, W5/P8(공급자)→단위 7. 그 외 W 표기는
기록에서 확인되지 않아 배정하지 않는다.

삭제·통합한 작업과 근거:

- P7-E의 Friendship 차단·종료 신규 개발: Q1~Q5 추인과 기존
  구현·회귀 증거로 종결되는 영역이라 중복 배정하지 않는다.
  차단 시 Friendship 종료를 신규 정책으로 다시 열지 않는다.
- orphaned media cleanup·채팅 이력 cursor: 실제 결함과 운영
  필요성이 확인되지 않았다. 확인되면 독립 패키지가 아니라
  단위 4 또는 6의 기존 작업에 통합한다.
- 연락처 교환·AI 추천·신규 취향·다국어·교통: 초기 출시 제외.
- 호환 DTO 정리 독립 PR, 공급자별 계정 연결 선행 구현: 각각
  관련 변경과 단위 7에 통합한다.

병렬 가능: 단위 3·4 준비와 단위 5 디자인 재기준. 순차 필수:
단위 1 → 2 → 5(통합 본실행) → 6 → Gate 2 판정 → 7.
Q24 B 보류에 따른 Gate 2 차단은 유지하며, 재개 여부는
단위 6에서 Gate 2 판정 전에 Owner가 판단한다. 법률·PG
외부 검토는 완료로 승격하지 않으며, Q34·Q35·Q38·Q39
번호는 OD-A1 신규 Owner 확인으로 확정됐다(04 §0.6).

#### 4.10.4 Production 출시 인수 체크리스트

로컬 테스트·CI 통과는 운영 검증이 아니다. 아래 전 항목의
실제 증거가 있어야 출시 인수이며, 미완료 항목은 NOT_RUN으로
남긴다.

- [ ] 기존 데이터 forward upgrade 및 백업 복구 검증
- [ ] 실제 서버 4인 전체 여정(가입부터 애프터·정산까지)
- [ ] 실제 공급자별 승인·검증(PG, SMS, PASS·얼굴, APNs, 소셜)
- [ ] 결제·환불 대사 및 장애 복구(지연 승인, webhook 유실 포함)
- [ ] 운영자 최소 권한 및 승인 체계 활성화
- [ ] Worker 상시 실행·재시작·경보 검증
- [ ] 개인정보 접근·보존·삭제 실행 검증
- [ ] 실기기 및 Release 빌드 검증
- [ ] 운영 장애 대응 및 롤백 절차 검증

#### 4.10.5 OD-M01~M18 실행 소유권 (2027-01-02 계약 동결)

기준선 main `dbb057b`(PR #162 병합, migration `.048`). 계약
정본은 [product-policy-delta/07](product-policy-delta/07-od-m01-m18-matching-negotiation-contract.md)이며
목표는 2027-01-03 Fake Provider BE–iOS Core E2E다. 실제
Provider·Production 활성화는 별도 Gate로 유지한다.

| 담당 | 범위 | 의존성 |
|---|---|---|
| Muse | 정책 정본·기술 계약·추적표 | 없음 (문서 전용) |
| PR #156 (head `9399094`) | 모든 iOS 구현·통합, 풀·조율 화면, #163 통지 iOS 연동 | DTO fixture로 병렬 착수, 실제 연동은 A·C 병합 후 |
| PR #163 (draft head `a49574a`) | W3 운영 백엔드 완결·계약 동결 인계, 콘솔 현 범위 유지 | #156 병합 대기 없음, 풀·조율 포함 금지 |
| Codex A | Rolling Matching Pool 백엔드 `.051` | main 기준 착수, 병합은 #163 `.049`·`.050` 이후 |
| Codex C | 일정 조율 백엔드 `.052` | main 기준 착수, Application 생성 계약은 A 소비 |
| Codex D | 외부 인증·결제 Provider | Fake E2E 선행 조건 아님 |
| Codex F | 독립 통합 E2E 검증, Worker·테스트 등록 통합 `.053` 예약 | A·C·#156 통합 후 판정 |

병합 순서: #163 → A(`.051`) → C(`.052`) → #156 통합 → F 판정.
16인 Core E2E와 실패 경로 F-M01~F-M10 중 하나라도 NOT_RUN이면
INTERNAL_E2E_GO를 선언하지 않는다(07 §9).

## 5. 의존성 DAG 및 병렬 실행 계획

아래 DAG는 A/B/C 패키지의 공식 의존성이다. R0~R11 로컬 실행 순서와 Gate 2 판정 지점은 §4.9가 우선하며, DAG의 Gate 순서는 공식 완료 판정 순서로 유지한다.

```mermaid
flowchart TD
  W1["Wave 1: A1~A4 MERGED"] --> W2["Wave 2: A5~A9 MERGED"]
  W2 --> A10["A10 테스트 자산 (MERGED)"]
  W2 --> A11["A11 의존성 폐쇄 (MERGED)"]
  A10 --> A12["A12 통합 검증"]
  A11 --> A12
  A12 --> G1{"Gate 1: OD-23 결정"}
  G1 --> B1["B1 데이터 모델"]
  B1 --> B2["B2 상태 전이"]
  B1 --> B4["B4 API 계약 골격"]
  B1 --> B5["B5 원장 설계"]
  B1 --> B9["B9 개인정보 설계"]
  B2 --> BD["Q11~Q13 Delta: B2/B5 병렬 설계"]
  B5 --> BD
  BD --> BC["B2/B5 공동 경계 검증"]
  BC --> B4R["B4 Delta 재통합 (Muse)"]
  B4 --> B4R
  B4R --> B4V["B4 최종 기술 검증 (Codex)"]
  B4V --> B3["B3 보안 경계"]
  B4V --> B6["B6 APNs 설계"]
  B4V --> B7["B7 Web 아키텍처"]
  B3 --> B8["B8 Baseline 명세"]
  B5 --> B8
  B6 --> B8
  B9 --> B8
  B2 --> B10["B10 통합 검증"]
  B7 --> B10
  B8 --> B10
  B10 --> G2{"Gate 2"}
  G2 --> C1["C1 Baseline 구축"]
  G2 --> C3["C3 환경·운영 문서"]
  C1 --> C2["C2 스키마·보안 기반"]
  C2 --> C4["C4 원장 기반"]
  C1 --> C5["C5 인증·Edge 기반"]
  C2 --> C6["C6 APNs 기반"]
  C2 --> C7["C7 테스트·운영"]
  C4 --> C8["C8 보안 테스트"]
  C5 --> C8
  C6 --> C10["C10 Worker 테스트"]
  C4 --> C9["C9 원장 테스트"]
  C7 --> C11["C11 통합 검증"]
  C8 --> C11
  C9 --> C11
  C10 --> C11
  C11 --> G3{"Gate 3 → Phase 3"}
```

핵심 경계:

- Wave 3 완료(A10·A11·A12 MERGED, Gate 1 GO 유지) → Wave 4/5 진행 중. 기준선은 main `27bca14`이며 B3 DRAFT, B4 FREEZE_PENDING, B5 PARTIAL, B9 PARTIAL/REVIEW를 유지한다.
- Q11~Q13 Delta는 PR #75·#76으로 병합됐으나 공식 B4 동결은 보류한다. 개인정보·보안 제약과 후속 검토 항목은 [phase2b/privacy/handoff.md](phase2b/privacy/handoff.md)·[phase2b/security/handoff.md](phase2b/security/handoff.md)에 있다.
- 실행 순서는 R0/R1(R1-A~R1-D 병합, 이 R1-E PR 병합 시 R1 `LOCAL_COMPLETE`) → R2(R2-0 완료, R2-A 착수 가능) → R3 → R4 → R5 → R6 → R7 → Gate 2(B10) 공식 판정 → R8 실제 공급자 연동 → R9 스테이징·실기기·Gate 인수 → R10 레거시 제거 → R11 출시 검증이다. B7 웹 결정과 공급자 준비 조사는 관련 Slice와 병렬 가능하나 실제 연결은 R8 전 금지한다.
- C1 원격 프로비저닝과 C5/C6 실제 공급자 부분은 R8로 이관한다. C2/C4/C7의 로컬 골격 증거는 R0/R3/R7에서 축적하되 C11 Gate 3는 R9에서 판정한다.
- Phase 8 Expo Mobile 제거는 R9 공식 인수(6-11 게이트, 7-3 웹 독립 가동 포함) 이후 8-1 RM-28 게이트 점검을 거쳐 진행한다.

병렬 실행 규칙: 동일 기준선에서 독립 브랜치로 시작하고, 파일 소유권과 변경 범위를 분리한다. Wave 전환 시 최신 main을 다시 확인하고 기준선 SHA를 이 문서에 갱신한다.

## 6. Gate 및 사용자 결정 사항

### Gate 1 — Phase 2A 종료 (A12 / 2A-11): GO

- 도메인별 규칙·계약·테스트·의존성 통합 완료 ([phase2a/integration/](phase2a/integration/README.md)).
- **OD-23 사용자 결정 기록 완료**: Strategy B(Clean Baseline) 채택 승인·확정 (2026-12-20).
- 신규 환경 프로비저닝과 기존 환경 종료·삭제는 별도 승인 대상이며 미승인 상태다. 프로비저닝은 C1(2C-01) 착수 전, 종료·삭제는 8-4 전에 각각 승인받는다.
- 미검증 운영 환경·외부 의존성(공급자 운영 상태, cron/Vault/APNs 자격, PASS 실연동)은 UNKNOWN으로 이관됐으며, 운영 UNKNOWN 5항목 조회는 프로비저닝·종료 결정 전 선행 조건이다.
- 2A-04 인수 기준은 부분 충족 상태로 B5/B8/C4에 이관됐다. 판정 근거와 B 패키지별 차단 조건은 [gate-1-closure.md](phase2a/integration/gate-1-closure.md)를 따른다.

### Gate 2 — Phase 2B 종료 (B10 / 2B-10)

- 공통 데이터 모델 및 보안 계약 확정.
- 도메인 간 불변식 및 트랜잭션 경계 확정.
- Baseline 구성 및 검증 방법 확정.
- Phase 2C 구현을 차단하는 미결정 사항 해소 (OD-12, OD-22 포함).
- 스키마·계약에 영향을 주는 OD 잔여(OD-01/02/03/04/07/08/09/10/13/14/19 등 해당 부분)는 각 설계 작업 시작 전에 해결한다. B1 핵심 정책과 Q1~Q13은 2026-12-20 결정으로 확정돼 정본에 반영됐으나, B3/B4/B5/B6/B7/B8/B9 잔여가 남아 Gate 2 GO를 선언하지 않는다.
- **R2 이관 blocker (2026-12-22, PR #96 병합 시점)**: SAFE-R2D-08(P1, 미가입 번호 초대의 차단 중 SMS 발송·unblock 후 토큰 부활)은 실 SMS 활성화와 Gate 2 주장을 차단하며 해결 전 실제 provider 연결을 금지한다. INV-R2A-01/02(P1, 초대 secret 키 보관·canonical phone identity)와 suppressed invitation 5초 dispatch masking의 timing side-channel 잔여 위험도 Gate 2/R8 검증 항목이다. 처분은 [r2-client-contract.md](r2-client-contract.md) §0·§8, 기록은 [decision-register §12](phase2b/domain-model/decision-register.md). R2-A~D `LOCAL_COMPLETE`는 Gate 2 GO가 아니다.
- Gate 2a와 R0~R7 로컬 구현은 Gate 2를 대체하지 않는다. R1 `LOCAL_COMPLETE`와 R2-0 로컬 계약도 Gate 2 입력일 뿐이며 공식 B6 완료가 아니다. B10 공식 판정은 R8 원격·공급자 활성화 전에 수행하며, 로컬 Slice 증거는 판정 입력일 뿐 기준 완화가 아니다.

### Gate 3 — Phase 2C 종료 (C11 / 2C-11)

- 승인된 Baseline 재현 가능 (클린 설치 또는 업그레이드 검증).
- 공통 인증·권한·원장·비동기 기반 검증.
- 필수 보안 및 회귀 테스트 통과, 제외 객체(RM-29~RM-36) 부재 증거.
- Phase 3 Swift Vertical Slice 구현 준비 완료.
- R0 로컬 foundation 증거만으로 Gate 3를 판정하지 않는다. 2C-01 원격 환경과 2C-06/2C-07 공급자 골격의 실제 증거를 포함한 공식 판정은 R9에서 수행한다.

사용자 결정 사항의 전체 목록과 차단 관계는 01 §5.2와 05 §9가 정본이다. 이 문서는 결정 내용을 복제하지 않고, 각 패키지의 차단 열에서 관련 OD를 가리킨다.

## 7. Agent 배분 원칙

Muse 담당:

- 문서·조사·인벤토리·계약 추출.
- 정책 추적·테스트 시나리오·기계적 정합화.
- 기존 코드 및 테스트 매핑.
- 운영·환경 문서 작성.

Codex 담당:

- 코드·DB·RLS·트랜잭션·동시성.
- 매칭 알고리즘·보안·아키텍처.
- 백엔드·Swift 구현 및 실행·통합 검증.
- 복잡한 DB 의존성 및 폐쇄 분석.

배분 변경은 이 문서에 기록한다. A12와 B1은 Owner 작업 지시로 Muse가 수행했다. **2026-12-20 재배분: B2 Codex, B3 분석 초안 Muse·최종 기술 설계 Codex, B4 Codex, B5 Codex, B6 Codex, B7 Muse, B8 Codex, B9 정책·분석 Muse·핵심 기술 설계 검토 Codex, B10 통합 검증 Muse(필요시 Codex 기술 검증).** 근거는 문서·분석·통합 검토는 Muse 우선, 코딩·핵심 기술 설계는 Codex 우선이라는 원칙이며, 담당 변경으로 공식 Task 인수 기준이나 기술적 의존성을 완화하지 않는다. 병렬 작업은 동일 기준선·독립 브랜치·분리된 파일 소유권을 전제로 하며, 같은 정본 파일을 두 패키지가 동시에 수정하지 않는다.

## 8. CI 및 PR 검수 정책

아래는 실제 코드(`scripts/ci-checks.mjs`, `.github/workflows/checks.yml`, `.github/workflows/ios-app.yml`)로 검증한 정책이며, PR #62·#64 반영분은 §8.3에 기록한다.

### 8.1 현재 정책 (PR #61·#62·#64 병합 반영)

- 문서 전용 판정은 허용목록(allowlist)이다: `.github/` 밖의 `*.md`/`*.markdown`, `LICENSE`, 그리고 최상위 또는 한 단계 깊이 `docs/` 아래의 md·txt·json·csv·이미지(png/jpg/svg/webp/gif). `docs/` 아래 실행 파일(`tools/*.py`, `*.mjs`, `*.sql` 등), `docs/` 밖 JSON, `.github/` 아래 md는 문서가 아니며 기존 선택/Full 분류를 유지한다.
- 문서 전용 PR은 경량 검사만 실행한다: plan(`db-plan`/`ios-plan`) + `quality` 잡의 docs 스위트(구조 검사 `test:structure` + legacy 게이트 `check-legacy.mjs`) + gitleaks + 집계 게이트(`database`, `app-checks`, `ios-app`). e2e·DB·iOS build 등 제품 검사는 계획상 skip이며, 집계 게이트는 계획과 실제 결과가 일치할 때만 통과한다(의도적 skip과 실패를 구분).
- 제품 코드 변경은 경로 분류에 따라 선택 검사를 실행하고, 분류 불가·고위험(인증·결제·개인정보 등 키워드)·공유 경로(`.github/`, `scripts/`, 패키지 파일 등)·위험 마이그레이션·빈 diff·사용 불가 diff는 Full CI로 안전하게 폴백한다.
- PR 실행 중 base가 전진하면 원칙적으로 Full CI로 승격되지만, 문서 전용 diff는 예외로 경량 검사를 현재 test-merge 트리에서 실행한다. 집계 게이트는 실행 중 base가 다시 움직이면 실패하므로, 검사되지 않은 트리가 병합되지 않는다.
- main push·태그·merge_group·스케줄·수동 실행 등 비PR 이벤트는 diff 기반 선택 없이 Full CI를 실행한다.
- Branch Protection/Rulesets는 설정돼 있지 않다(D-13, 선택 사항·비차단). 집계 게이트 green 확인은 병합 전 수동 확인 사항이다.

### 8.2 분석 근거 확보와의 구분

문서 전용 CI 경량화와, 분석 근거 확보를 위한 도메인 테스트 실행은 별개 절차다. 규칙 추출 패키지(A5~A9 등)가 도메인 테스트를 실행해 근거를 확보한 것은 CI 정책과 무관한 작업 절차이며, 문서 PR의 경량 CI 통과가 도메인 규칙의 실행 검증을 의미하지 않는다. 반대로 경량 CI 때문에 분석 근거용 테스트 실행을 생략해서는 안 된다.

### 8.3 CI 분류 축소 반영 (PR #62·#64 병합)

- PR #62(`ci/pr-a-safe-narrowing`)와 PR #64(`ci/core-scripts-skip-browser-e2e`)가 병합됐다. `full`은 App 검사만 의미하고 iOS/native는 독립 선택되며, scripts/.github/inert/테스트 전용 분류가 축소됐고, planner 전용 diff는 브라우저 E2E를 생략한다. §8.1의 문서 전용 경량 정책은 그대로 유지된다.
- 남은 알려진 과다 선택: base 전진+코드 변경 시 Full 강제, 고위험 제품 코드·공유 lib/api의 App-Full, planner 엄격성 경합. Phase 9의 전체 CI 최적화 계획(9-1, D-13: 전환 완료 후 별도)은 유지한다. Expo 종속 단계의 조건부 전환(8-2)은 최적화가 아니라 정확성 작업이다.

## 9. 다음 실행 가능 작업

기준선 `27bca14` 시점의 역사 기록이다. 현재 상태와 다음 작업은 §2.2와 §4.10.3(출시 중심 실행 단위)이 정본이다. 아래는 역사 기록이다:

1. **이 R1-E PR 병합으로 R1 `LOCAL_COMPLETE` 확정** 후 **R2-A 초대 구현 착수 가능**하다. 입력은 [r2-implementation-handoff.md](r2-implementation-handoff.md) §2 Q1~Q7, 토큰 운반 A(URL fragment), R2-0 primitive이며, 공개 endpoint rate-limit·열거 방지와 관계 인가 wrapper는 R2-A 범위에서 구현·실행 검증한다. 실제 공급자·원격 환경은 건드리지 않는다.
2. R2-E에서 일반 Home 연결과 중단·응답 유실 상태 반영을, R2-F에서 사진 중단·응답 유실·revision 충돌·JWT 만료·네트워크 끊김의 실제 UI 검증을 수행한다(§4.9.1 이관표). 이관 항목을 완료로 표시하지 않는다.
3. B7 웹 결정은 R2~R6과 병렬로 진행한다. 공식 B6·B3/B4/B9 잔여는 Gate 2 전에 종합한다.
4. Gate 2(B10)는 B3~B9 잔여와 Slice 증거를 종합해 R8 전에 판정한다. C1 프로비저닝과 실제 공급자 연결은 별도 Owner 승인 전까지 착수하지 않는다.

## 10. 유지보수 규칙

- 각 작업의 PR 병합 후 이 문서의 진행 상태를 갱신한다 (상태, PR 번호, 산출물 경로, head 체크 결과).
- Wave 전환 시 기준선 SHA 및 선행 조건 충족 여부를 갱신한다.
- 사용자 결정은 01~05 정본에 우선 반영하고, 이 문서에는 결정이 실행 계획에 미치는 영향만 기록한다.
- 실행 순서·담당 Agent 변경은 이 문서에 반영하고, 조정 근거를 남긴다.
- 정본과 이 문서가 충돌하면 정본이 우선한다. 충돌을 발견하면 이 문서를 정본에 맞게 고친다.
- UNKNOWN 및 미결정 사항은 확인 근거 없이 완료 처리하지 않는다.
- R Wave 상태는 `LOCAL_COMPLETE` / `PROVIDER_INTEGRATED` / `OFFICIAL_GATE_PASS`를 분리해 기록한다. 로컬 완료를 공식 Task·Phase·Gate 완료로 소급 변경하지 않는다.
- 공급자 운영 상태는 [provider-integration-inventory.md](provider-integration-inventory.md)의 코드 근거와 R8/R9 실제 증거로만 갱신한다. env 이름·SDK import·fake 성공은 운영 설정 증거가 아니다.
