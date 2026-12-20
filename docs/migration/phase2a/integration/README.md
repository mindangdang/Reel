# Phase 2A 통합 검증 (A12 / 2A-11) — Gate 1

- 기준선: `origin/main` `a1ce9035f6865fa999189f4b929ad9a0303aaac4` (PR #66 병합 커밋, 2026-12-20 조회)
- 브랜치: `phase2a/integration-gate`
- 판정: **Gate 1 GO** (Phase 2B 진입 가능, B1 착수 가능). 단 신규 Supabase 프로비저닝과 기존 환경 종료·데이터 삭제는 **승인되지 않았으며** 각각 별도 Owner 승인이 필요하다. 판정 근거와 조건은 [gate-1-closure.md](gate-1-closure.md).
- OD-23: **RESOLVED — Strategy B(Clean Baseline) 채택 승인**. 근거와 승인 범위 3분할은 [strategy-comparison.md](strategy-comparison.md).
- 이 문서는 분석·판정 기록이다. 제품 코드·DB·CI·운영 환경 변경, 실제 객체 삭제, Phase 2B 선행 착수는 포함하지 않는다. Gate 1 판정과 이 PR의 병합 상태는 별개다.

## 산출물 인덱스

| 파일 | 내용 |
|---|---|
| [consistency-audit.md](consistency-audit.md) | 2A-01~2A-10 인수 기준 대조, 집계 재검증, 발견된 충돌 |
| [traceability-matrix.json](traceability-matrix.json) | Feature → Rule → Contract/API → DB Object → Disposition → Test/Gap → Target Task 참조 관계와 검증 결과 |
| [unresolved-register.md](unresolved-register.md) | 잔여 위험 중복 제거 등록부 (차단 범위·후속 Task·해소 조건) |
| [strategy-comparison.md](strategy-comparison.md) | Strategy A/B 비교와 OD-23 승인 근거·범위 |
| [gate-1-closure.md](gate-1-closure.md) | Gate 1 판정, 차단 조건, Phase 2B 인수인계 |

기존 정보는 파일·ID 참조로 연결하며 중복 복제하지 않는다. 문서 우선순위는 01~05 정본 > [06 실행 로드맵](../../06_EXECUTION_ROADMAP.md) > 개별 분석 산출물이며, 공식 Task·Gate·의존성은 [05](../../05_MIGRATION_PLAN.md) 기준이다.

## 기준선 확인 결과

- 최신 main `a1ce903`가 예상 SHA와 일치한다. PR #62~#66은 전부 MERGED다 (#62 `0872e44`, #63 `351fc09`, #64 `56892be`, #65 `7b5b4c1`, #66 `e3fa661`).
- PR head 체크: #62·#64는 14 success + ios-build 계획상 skipped, #63·#65는 docs-only 경량 CI success + 계획상 skipped다. #66은 조회 시점 12 success, `app-checks` failure, `ios-build` in_progress였다. `app-checks`는 집계 게이트이며 병합 직후(07:50:58Z 시작, 병합 07:50:28Z) 7초 만에 실패해 base 전진 게이트로 추정되나, 로그를 확인하지 못했으므로 원인은 **UNKNOWN**으로 기록한다. 하위 검증 잡(database·quality·e2e·DB 통합/업그레이드 등)은 전부 success였다.
- main push CI의 최신 실행 결과는 조회 수단으로 확인하지 못했다: **UNKNOWN**. PR 단위 체크와 병합 상태를 main CI 성공으로 표현하지 않는다.
- A1~A11 산출물이 전부 존재한다: `db-graph/`(A1), `api-contracts/`(A2, 2A-01 보조), `web-providers/`(A3, 2A-07), `preflight/`(A4, 1.5 + 2A-10 일부), `auth/`(A5), `team-matching/`(A6), `credit-commitment/`(A7, 2A-10 일부 포함), `chat-safety/`(A8), `push/`(A9), `test-assets/`(A10), `dependency-closure/`(A11).

## 집계 재검증 (데이터 자체 재계산)

| 항목 | 예상 | 재계산 | 판정 |
|---|---:|---:|---|
| REQUIRED 기능 | 45 | 45 (F-01~F-63 중 REQUIRED 45/UNDECIDED 9/RETIRED 9) | 일치 |
| Wave 2 규칙 | 278 | 278 (AUTH 80/TEAM 29/CREDIT 20/SAFETY 79/PUSH 70) | 일치 |
| API 계약 | 584 | 584 (rpc 516/auth 22/edge 32/http 6/realtime 4/storage 3/table 1) | 일치 |
| 테스트 자산 | 129 | 129 (test 90/support 29/config 7/ci 3) | 일치 |
| 신규 검증 공백 | 30 | 30 (GAP-001~030, P0 18/P1 11/P2 1) | 일치 |
| DB 객체 | 10,454 | 10,454 | 일치 |
| KEEP / MODIFY | 7,099 / 1,654 | 7,099 / 1,654 | 일치 |
| EXCLUDE | 116 | 116 | 일치 |
| UNDECIDED / UNKNOWN | 1,539 / 46 | 1,539 / 46 | 일치 |

불일치는 없었다. 세부 검증(참조 무결성, 도달성 재계산, PASS 보호)은 [consistency-audit.md](consistency-audit.md)에 기록한다. 문서상 보고 결과와 실행 결과를 구분하며, 이전 PASS(PASS_PRIOR 53건)는 기준선 `77a5fef` 시점 기록으로 현재 재실행 결과가 아니다.
