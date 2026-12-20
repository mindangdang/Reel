# 테스트 자산 매핑 (Phase 2A Task 2A-08 / A10)

기존 테스트 자산을 전수 분류하고, 유지할 제품 요구사항과 비즈니스 규칙에 대한 검증 수단을 지정한다. 후속 구현 에이전트는 이 디렉터리만으로 기존 테스트의 검증 의도와 이식·대체·신규 작성 범위를 추가 감사 없이 파악할 수 있어야 한다.

## 기준선과 범위

- 기준선: `76634000f9487d924f5858693ce30cbfd9a3e724` (2026-12-20 확인 시점 최신 `main`과 일치, PR #64 병합 커밋). 기준선 변경 없음.
- 기준선 CI: PR #64 head(`56892be`) check runs 15개 중 14개 success, `ios-build`만 계획상 skipped. 병합 커밋 자체의 main push CI는 본 조사에서 확인하지 않았다(UNKNOWN, `unresolved.md` 참조).
- Wave 2 규칙 기준선은 `77a5fef`이며, 그 사이 `main` 변경은 CI planner(PR #62/#64)와 문서(PR #63)뿐이라 제품·테스트 코드에 영향이 없다. 단 `scripts/ci-checks.test.mjs`는 기준선에서 15개 테스트로 확인했다.
- OD-23: Owner가 Strategy B(Clean Baseline) 채택을 승인했다. `06_EXECUTION_ROADMAP.md`의 OD-23 OPEN 표기는 이 결정으로 대체된 것으로 취급한다(정본 문서는 본 작업에서 수정하지 않음). 신규 Supabase 프로비저닝과 기존 환경 종료는 별도 승인 대상이다.
- 정본 우선순위: `01`~`05` > `06` > 개별 분석 산출물(본 디렉터리 포함).

## 파일 구성

| 파일 | 내용 |
|---|---|
| `test-inventory.json` | 테스트·지원 자산 129건 전수 인벤토리 (TST-001~TST-129) |
| `rule-coverage.json` | Wave 2 규칙 278건 커버리지 + REQUIRED/UNDECIDED/RETIRED 기능 63건 검증 수단 |
| `test-disposition.json` | 자산별 KEEP/PORT/REPLACE/RETIRE/UNDECIDED 분류 + NEW_REQUIRED 공백 30건 |
| `coverage-gaps.md` | 검증 공백 항목·위험도·후속 Phase |
| `target-test-strategy.md` | 검증 계층, Phase별 산출물·게이트, 위험 10종 검증 설계, 이식 판정 기준 |
| `unresolved.md` | UNKNOWN 및 OD 의존 항목 |

## 집계

### 테스트 자산 (129건)

- kind: test 90 / support 29 / config 7 / ci 3
- 주요 카테고리: db-integration 40파일, frontend-unit 20, config-ci 9, ci-structure 7, db-benchmark 7, db-legacy 6, frontend-integration-node 6, backend-pytest 5, db-upgrade 5, browser-e2e 4, scripts-unit 4, edge-function 3, swift-unit 2, swift-ui 1, web-security 1, 기타 9
- 기존 감사 수치와 일치: `02_CODEBASE_AUDIT.md:64`의 frontend 81 / integration 56은 케이스 수가 아닌 **파일 수**이며 재집계와 동일하다(unit 20 + component 1 + integration 56 + e2e 4). Swift 55(Model 36 + Service 15 + UI 4), backend 37도 재집계와 일치한다.
- 등록됐으나 파일이 없는 스위트 항목은 없다. CI 미연결 자산은 설정 파일·mock을 제외하면 벤치마크, upgrade `--plans` 전용, backend live 케이스, 수동 도구, 데모 seed, 분석 산출물 테스트다(상세는 `test-inventory.json`의 `ci_jobs` 빈 항목).
- 케이스 수는 카테고리별 세는 방법이 달라(선언 수 vs assert 대리 지표) 카테고리 간 합산·비교에 쓰면 안 된다. 파일별 `count_method` 참조.

### 규칙 커버리지 (278건)

Wave 2 규칙 재집계: AUTH 80 / TEAM 29 / CREDIT 20 / SAFETY 79 / PUSH 70 = **278**, 예상 수치와 일치한다.

| 도메인 | FULL | PARTIAL | NONE | UNKNOWN | NOT_APPLICABLE |
|---|---:|---:|---:|---:|---:|
| AUTH (80) | 1 | 55 | 18 | 0 | 6 |
| TEAM (29) | 0 | 24 | 4 | 0 | 1 |
| CREDIT (20) | 1 | 16 | 2 | 0 | 1 |
| SAFETY (79) | 3 | 53 | 20 | 1 | 2 |
| PUSH (70) | 3 | 38 | 20 | 3 | 6 |
| 합계 (278) | **8** | **186** | **64** | **4** | **16** |

- FULL = 핵심 조건 + 적용 가능한 실패 경로 검증, PARTIAL = 일부만, NONE = 검증 테스트 없음, UNKNOWN = 판단 불가, NOT_APPLICABLE = 폐기 규칙이라 목표 검증 불필요(RETIRE disposition 16건 전건).
- 실행 상태: `PASS_PRIOR` 53 / `NOT_RUN` 161 / `NO_TEST` 64. `PASS_PRIOR`는 Wave 2 조사 시점(기준선 `77a5fef`)의 이전 실행 기록이며 현재 기준선 재실행이 아니다. 테스트 존재, 기존 실행 결과, 목표 시스템 검증 상태는 분리 기록한다.

### 이식 분류 (129건)

KEEP 35 / PORT 13 / REPLACE 46 / RETIRE 8 / UNDECIDED 27. 혼합 파일은 `mixed: true`와 `assertion_groups`로 assertion 단위 분리했고, 유지·폐기가 섞인 파일의 최상위 분류는 RETIRE로 두지 않았다(예: 현금 결제 파일의 체크인 challenge는 KEEP, 현금 assertion만 RETIRE 그룹).

### REQUIRED 기능

REQUIRED 45건 전건에 검증 계층·Phase·구체적 검증 수단을 지정했다(`rule-coverage.json`의 `required_features`). 검증 수단 없는 REQUIRED는 0건이다. UNDECIDED 9건·RETIRED 9건도 부재 검증/채택 조건과 함께 기록했다.

## 분석 방법

1. 레포의 실제 테스트 파일, 실행 설정(`package.json`, `jest.config.cjs`, `pyproject.toml`, Xcode scheme), 스위트 등록(`scripts/test-suite-catalog.mjs`), CI 연결(워크플로 3개, `scripts/ci-checks.mjs` planner)을 텍스트 대조로 전수 조사했다. 실행되지 않는 테스트도 포함했다.
2. Wave 2 `rules.json`·`test-mapping.md`의 테스트 참조를 실제 테스트 코드 assertion과 파일:라인 단위로 대조했다. 파일명·테스트명 유사만으로는 커버리지로 인정하지 않았고, 정상/실패·거부/경계/권한·소유권/동시성·멱등성/상태전이·만료 중 적용 가능한 케이스의 행사 여부를 확인했다.
3. 참조 무결성 오류(존재하지 않는 참조는 0건이나, 규칙과 무관한 인용·과소 인용 등)는 `unresolved.md`와 규칙별 `notes`에 기록했다.
4. 분류는 `target-test-strategy.md` §6 판정 순서를 따랐다. 미결정 정책의 기대값은 확정하지 않고 OD에 연결했다.
5. 전체 제품 테스트 재실행은 하지 않았다. 본 조사는 테스트의 존재·연결·assertion 근거만 기록하며, 어떤 항목도 실행 성공을 의미하지 않는다.

## 재현 절차

1. 기준선 `7663400`에서 `frontend/tests`, `backend/tests`, `infrastructure/supabase/functions`, `ios/ReelTests`, `ios/ReelUITests`, `scripts`의 테스트·지원 파일을 열거한다.
2. `scripts/test-suite-catalog.mjs` 등록, 루트 `package.json` 스크립트, `.github/workflows/*.yml` 잡과 대조해 실행 명령·CI 연결을 확인한다.
3. `docs/migration/phase2a/{auth,team-matching,credit-commitment,chat-safety,push}/rules.json`의 규칙 수와 `test_refs`를 재집계하고, 참조 파일의 assertion을 직접 읽어 커버리지를 재판정한다.
4. JSON 기계 검증: 파싱, 테스트 ID 유일성, 규칙 ID 참조 무결성, Wave 2 규칙 전수 포함, REQUIRED 검증 수단 존재, RETIRE 자산에 유지 규칙 누락 여부, NEW_REQUIRED 항목의 목적·계층·Phase 존재를 확인한다.
