# 06. Execution Roadmap — Wave 기반 실행 계획·진행 상태

> 기준선: `origin/main` `08c033bd349bd6e0ee6f77d1c36933d49d2317b3` (2026-12-20 KST 조회, PR #67 병합 커밋). B1(2B-01)에서 갱신했으며, 상태는 §10 유지보수 규칙대로 갱신한다.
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

- Wave ID(A1~C11)와 공식 Task ID(2A-01 등)는 별개 식별자다. 번호가 같다고 가정하지 않는다. 매핑이 어긋나면 공식 계획(05)을 우선하고 §4 각 Wave의 조정 메모에 근거를 남긴다.
- 분석 완료, PR 병합, 실행 테스트 검증은 구분한다. `MERGED`는 산출물이 main에 반영됐다는 뜻일 뿐, 해당 도메인의 구현·운영 검증 완료를 의미하지 않는다.
- 확인 근거가 없는 상태는 `UNKNOWN`으로 표시하고 완료 처리하지 않는다.
- 사용자 결정은 01~05 정본에 먼저 반영하고, 실행 순서·담당 변경만 이 문서에 반영한다.

상태 체계:

| 상태 | 의미 |
|---|---|
| NOT_STARTED | 미착수 (선행 조건 미충족 포함) |
| READY | 선행 조건 충족, 착수 가능 |
| IN_PROGRESS | 작업 진행 중 |
| REVIEW | 산출물 작성 완료, 검수·병합 대기 |
| MERGED | PR 병합 및 산출물 반영 확인 |
| BLOCKED | 의존성·검증·사용자 결정으로 차단 |

## 2. 최신 기준선 및 진행 현황

- 기준선 main: `08c033b` (PR #67 병합, 2026-12-20). 직전 병합: #62 → #63 → #64(`7663400`) → #65 → #66(`a1ce903`) → #67(`08c033b`).
- **완료된 Wave: Wave 1, Wave 2, Wave 3 (Phase 2A COMPLETE).** PR #51~#67이 전부 병합됐다(§2.1). A10(2A-08)·A11(2A-09)·A12(2A-11)가 MERGED이고, A12 통합 검증의 **Gate 1 GO**(조건부 — 2A-04 부분 충족과 1.5-1 운영 UNKNOWN 5항목의 후속 이관을 Owner가 PR #67 병합으로 수용)가 main에 확정됐다. 근거: [phase2a/integration/gate-1-closure.md](phase2a/integration/gate-1-closure.md).
- **현재 작업: B1(2B-01) REVIEW (Muse 수행, Owner 병합 대기).** 신규 Owner Decision(OD-02/03/07/09/10)을 정본에 반영하고 공통 도메인 모델·ERD 골격과 B2~B9 인수인계를 작성했다. B1 PR 병합 후 B2/B4/B5/B9 병렬 착수가 가능하고, B3는 초안 병렬·최종 확정은 B4 이후, B6/B7은 B4 이후 확정한다. 패키지별 차단 조건은 [phase2b/domain-model/handoff.md](phase2b/domain-model/handoff.md)를 따른다.
- 횡단 CI PR #62·#64가 병합돼 §8.1 정책에 반영됐다(§8.3).
- Phase 1.5는 동결 완료(FROZEN, Phase 2A 진입 GO)다. 근거: [phase2a/preflight/freeze-gate-closure.md](phase2a/preflight/freeze-gate-closure.md) (PR #55).
- OD 상태는 05 §9가 정본이다: 총 23개, RESOLVED 2(OD-17/23) / PARTIALLY_RESOLVED 17 / OPEN 3(OD-11/13/22) / DEFERRED 1(OD-15). 2026-12-20 Owner Decision으로 OD-02/03/07/09/10의 핵심 정책이 확정됐으나 잔여 질문이 남아 PARTIALLY_RESOLVED를 유지한다. Feature는 REQUIRED 44(F-23 폐기), 유지 계약 63, RM 39건이다. **OD-23 Strategy B(Clean Baseline) 채택은 승인·확정**됐고, 신규 Supabase 프로비저닝과 기존 환경 종료·삭제는 별도 승인 대상이며 미승인 상태다.
- main push CI의 최신 실행 결과는 이 문서 작성 시 조회 수단으로 확인하지 못했다: `UNKNOWN`. (PR 단위 체크 결과는 §2.1에 기록한다.)

### 2.1 PR #51~#67 실제 상태 (2026-12-20 조회)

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

## 3. 전체 Phase 로드맵

Phase 명칭·범위·게이트의 정본은 05 §1이다. 아래는 실행 관리용 요약이며, 종료 조건의 판정은 05를 따른다.

| Phase | 목표 | 공식 게이트 Task | 현재 상태 |
|---|---|---|---|
| 0 | CI 및 개발 환경 안정화 | — (T-001 COMPLETE) | 완료 |
| 1 | 코드베이스 감사 | — (PR #48) | 완료 |
| 1.5 | 제품·기술 명세 정합성 및 기준선 확정 | 1.5-5 | 완료·동결 (PR #50, #51, #55) |
| 2A | 기존 규칙·계약·의존성 추출 | 2A-11 (= A12, Gate 1) | 완료 — Gate 1 GO, PR #67 병합으로 main 확정 |
| 2B | 공통 데이터 모델·아키텍처 설계 | 2B-10 (= B10, Gate 2) | 진행 중 — B1 REVIEW (Muse, Owner 병합 대기). 병합 후 B2/B4/B5/B9 병렬, B3 최종 확정은 B4 이후 |
| 2C | 공통 백엔드 기반 구현 | 2C-11 (= C11, Gate 3) | NOT_STARTED |
| 3 | 인증·가입·프로필 Swift Vertical Slice | 3-12 | NOT_STARTED |
| 4 | Team Formation 및 다중 팀 | 4-12 | NOT_STARTED |
| 5 | Team Matching·투표·그룹 생성 | 5-8 | NOT_STARTED |
| 6 | 채팅·크레딧·약속 등 후속 기능 | 6-11 | NOT_STARTED |
| 7 | Web 경험 및 접근성 | 7-3 | NOT_STARTED (2B-07 결정 + 4-1 이후 Phase 4~6과 병행 가능) |
| 8 | Expo Mobile 및 레거시 제거 | 8-1 게이트 → 8-3c | NOT_STARTED (유지 기능의 Swift 구현·검증 이후) |
| 9 | 최종 CI·품질·릴리스 안정화 | 9-3 | NOT_STARTED |

Phase 3~9의 상세 Wave는 Phase 2C 종료 전 별도 계획으로 확정한다. 확정되지 않은 작업 패키지를 이 문서에서 임의 생성하지 않는다. 공식 Task는 05 §7·§8에 이미 정의돼 있다(3: 12개, 4: 12개, 5: 8개, 6: 11개, 7: 3개, 8: 6개, 9: 3개).

## 4. Wave 1~8 작업 패키지

총 33개 패키지(A1~A12, B1~B10, C1~C11). 완료 조건은 05의 해당 Task 인수 기준을 요약한 것이며, 판정은 05를 따른다.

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

전 패키지가 Gate 1(OD-23 결정) 이후에만 착수한다(05 §5). Gate 1 GO와 PR #67 병합으로 B1을 수행했고 현재 REVIEW다. 2B 범위는 횡단 규칙+계약 골격이며, 도메인 상세는 Phase 3~6 슬라이스 첫 단계에서 확정한다. B3 최종 확정은 B4 이후로 유지한다.

| ID | Agent | 공식 Task | 목표·핵심 산출물 | 선행 | 병렬 | 완료 조건 | 상태 | PR·산출물 경로 | 차단·미결정 |
|---|---|---|---|---|---|---|---|---|---|
| B1 | Muse | 2B-01 | 공통 데이터 모델·ERD 골격 (도메인 경계·식별자·소유권·공통 불변식) + 신규 Owner Decision(OD-02/03/07/09/10) 정본 반영 | Gate 1 (2A-02~2A-05, 2A-11) | 없음 | 전 REQUIRED 규칙이 모델에 자리 있음, 상세는 슬라이스로 이관 명시 | REVIEW | `phase2b/domain-model/` (7파일), 브랜치 `phase2b/domain-model` | OD-02/03/07/09/10 핵심 확정 반영 완료. 잔여 정책은 B2~B9 차단 조건으로 이관 |
| B2 | Codex | 2B-02 | 상태 전이·불변식·동시성 횡단 규칙 | B1 | B3와 병렬 계획 (아래 조정 메모) | 불법 전이가 제약/함수로 차단 가능하게 설계 | NOT_STARTED (B1 병합 후 READY) | — | OD-01, OD-02/09/10 잔여 해당 부분 |
| B3 | Codex | 2B-04 | 인증·권한·RLS·RPC 보안 경계, 자격 상태 분리 권한 모델 | B1 + B4(2B-03) | B2와 병렬 계획 (아래 조정 메모) | anon/authenticated/service_role 경계가 객체별로 명시 | NOT_STARTED (B1 병합 후 초안 READY, 최종 확정은 B4 이후) | — | OD-03 잔여, OD-22 해당 부분 |

조정 메모: 실행 계획상 B2·B3는 B1 완료 후 병렬이지만, 공식 의존성은 2B-04(B3)가 2B-03(B4)에 의존한다. 공식 계획을 우선하므로 B3의 확정 산출물은 B4 계약 골격 이후에 닫고, B1 이후 병렬로 진행할 수 있는 것은 위협 모델·권한 매트릭스 초안까지다. 착수 시점에 이 경계를 작업 지시에 명시한다.

### Wave 5 — 공통 아키텍처 세부 설계 및 통합 (Phase 2B 후반)

| ID | Agent | 공식 Task | 목표·핵심 산출물 | 선행 | 병렬 | 완료 조건 | 상태 | PR·산출물 경로 | 차단·미결정 |
|---|---|---|---|---|---|---|---|---|---|
| B4 | Codex | 2B-03 | 공통 API 계약 골격·오류·멱등성, anon 표면 최소화 | B1 | B5·B6·B9와 병렬 | 전 액션에 계약 자리와 오류 체계 존재 | NOT_STARTED (B1 병합 후 READY) | — | A2 과대근사 448행·응답 UNKNOWN 170행 확정 필요 |
| B5 | Codex | 2B-05 | 크레딧 원장·정산 아키텍처 (횡단 설계) | B1, A7 | B4·B6·B9와 병렬 | 중복 차감·음수 잔액이 구조적으로 불가 | NOT_STARTED (B1 병합 후 READY) | — | 크레딧 독립 폐쇄(R-04), OD-04 수치 해당 부분 |
| B6 | Codex | 2B-06 | APNs·Queue·Worker·장애 복구 설계 | A9, B4 | B4·B5·B9와 병렬 (공식 의존성은 2B-03) | Expo 토큰 전제 0건 | NOT_STARTED | — | OD-16/21 자격 해당 부분 |
| B7 | Muse | 2B-07 | Web 아키텍처 및 참여 범위 비교·결정 (OD-19, 웹 투표 여부 포함) | A3, A12, B4 | 의존성 충족 후 | 방식 1개와 웹 투표 여부 확정 | NOT_STARTED | — | OD-19 결정 필요 |
| B8 | Codex | 2B-08 | Baseline 구성·마이그레이션 순서 (Clean Baseline 명세) | A11, B3, B5, B6, B9 | 의존성 충족 후 | 포함/제외가 객체 단위로 확정, PASS 공유분 삭제 대상 0 | NOT_STARTED | — | OD-12, OD-06/11/22 해당 부분 |
| B9 | Codex | 2B-09 | 개인정보·보존·삭제·익명화 설계 (후보 사진 인가·Friendship 포함) | A5, A8, B1 | B4~B6와 병렬 | 전 개인정보 항목에 수집·공개·보존·삭제 규칙 존재 | NOT_STARTED (B1 병합 후 READY) | — | OD-07 잔여/08/13/14 해당 부분 |
| B10 | Codex | 2B-10 | Phase 2B 통합 검증 (Gate 2) | B1~B9 | 없음 (순차) | 전 산출물 리뷰 통과 기록 존재 | NOT_STARTED | — | — |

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

## 5. 의존성 DAG 및 병렬 실행 계획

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
  B4 --> B3["B3 보안 경계"]
  B4 --> B6["B6 APNs 설계"]
  B4 --> B7["B7 Web 아키텍처"]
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

- Wave 3 완료(A10·A11·A12 MERGED, Gate 1 GO) → Wave 4 진행 중. B1은 REVIEW(Owner 병합 대기)이며, 나머지 B 패키지는 B1 병합과 각 선행 조건·OD 잔여 차단 조건을 따른다.
- B1 완료 → B2/B4/B5/B9 병렬. B3·B6·B7은 B4 계약 골격 이후에 확정한다(공식 의존성 우선, §4 Wave 4 조정 메모).
- Wave 5 통합 검증(B10) → Gate 2 → Wave 6.
- C1 → C2 → Wave 7. C3는 Gate 2 이후 독립 진행, C5는 공식 의존성상 C1 이후 착수 가능하다.
- Wave 8 통합 검증(C11) → Gate 3 → Phase 3.
- Phase 7 Web 작업은 Web 아키텍처(B7/2B-07)와 관련 계약(4-1 초대 계약) 확정 후 Phase 4~6과 병렬 진행 가능하다.
- Phase 8 Expo Mobile 제거는 유지 대상 기능의 Swift 구현·검증(6-11 게이트, 7-3 웹 독립 가동) 이후 8-1 RM-28 게이트 점검을 거쳐 진행한다.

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
- 스키마·계약에 영향을 주는 OD 잔여(OD-01/02/03/07/08/09/19 등 해당 부분)는 각 설계 작업 시작 전에 해결한다. OD-02/03/07/09/10의 핵심 정책은 2026-12-20 결정으로 확정돼 B1에 반영됐다.

### Gate 3 — Phase 2C 종료 (C11 / 2C-11)

- 승인된 Baseline 재현 가능 (클린 설치 또는 업그레이드 검증).
- 공통 인증·권한·원장·비동기 기반 검증.
- 필수 보안 및 회귀 테스트 통과, 제외 객체(RM-29~RM-36) 부재 증거.
- Phase 3 Swift Vertical Slice 구현 준비 완료.

사용자 결정 사항의 전체 목록과 차단 관계는 01 §5.2와 05 §9가 정본이다. 이 문서는 결정 내용을 복제하지 않고, 각 패키지의 차단 열에서 관련 OD를 가리킨다.

## 7. Agent 배분 원칙

Muse 담당:

- 문서·인벤토리·계약 추출.
- 기존 코드 및 테스트 매핑.
- 제한된 범위의 정형 분석.
- 운영·환경 문서 작성.

Codex 담당:

- 복잡한 DB 의존성 및 폐쇄 분석.
- 매칭 알고리즘·트랜잭션·동시성.
- 데이터 모델·보안·아키텍처.
- 백엔드 구현 및 통합 검증.

배분 변경은 이 문서에 기록한다. A12는 당초 Codex 배정이었으나 실제 수행은 Muse가 담당했다. **B1도 당초 Codex 배정이었으나 Owner 작업 지시로 Muse가 수행했다.** 근거: B1 범위가 개념적·논리적 도메인 모델, Owner Decision 정본 반영, 문서 정합과 인수인계로 한정되고, 상세 DB·트랜잭션·보안 아키텍처는 B2~B9의 Codex 작업으로 이관되기 때문이다. **문서·분석·통합 검토는 Muse 우선, 코딩·핵심 기술 설계는 Codex 우선 배정을 원칙으로 한다.** 단순 문서 작업(상태 갱신·정합성 기록·인덱스 정리 등 기술 검증 요구사항이 낮은 작업)도 Muse 우선이며, 기존 작업 범위와 기술 검증 요구사항은 유지한다. 병렬 작업은 동일 기준선·독립 브랜치·분리된 파일 소유권을 전제로 하며, 같은 파일을 두 패키지가 동시에 수정하지 않는다.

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

기준선 `08c033b` 시점:

1. **B1 PR 병합** — 공통 도메인 모델·ERD 골격과 신규 Owner Decision 정본 반영을 main에 확정한다 (Owner 병합, 브랜치 `phase2b/domain-model`).
2. B1 병합 후 **B2/B4/B5/B9 병렬 착수**, B3는 위협 모델·권한 매트릭스 초안까지 병렬하고 최종 확정은 B4 이후, B6/B7은 B4 이후 확정한다. 입력은 [phase2b/domain-model/handoff.md](phase2b/domain-model/handoff.md)를 따른다.
3. B8은 B3/B5/B6/B9 이후, B10(Gate 2)은 B1~B9 이후다.

C1 프로비저닝은 별도 Owner 승인 전까지 착수하지 않는다. C 패키지는 Gate 2 이후다.

## 10. 유지보수 규칙

- 각 작업의 PR 병합 후 이 문서의 진행 상태를 갱신한다 (상태, PR 번호, 산출물 경로, head 체크 결과).
- Wave 전환 시 기준선 SHA 및 선행 조건 충족 여부를 갱신한다.
- 사용자 결정은 01~05 정본에 우선 반영하고, 이 문서에는 결정이 실행 계획에 미치는 영향만 기록한다.
- 실행 순서·담당 Agent 변경은 이 문서에 반영하고, 조정 근거를 남긴다.
- 정본과 이 문서가 충돌하면 정본이 우선한다. 충돌을 발견하면 이 문서를 정본에 맞게 고친다.
- UNKNOWN 및 미결정 사항은 확인 근거 없이 완료 처리하지 않는다.
- Phase 3~9 상세 Wave는 Phase 2C 종료 전 별도 계획으로 확정해 이 문서에 추가한다. 그 전까지 임의 패키지를 만들지 않는다.
