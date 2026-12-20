# B5 (2B-05) 크레딧 원장 횡단 설계

> **Q11~Q13 Delta (기준선 #75):** 공동 TX 및 RTD 수정안은 [B2 공동 경계](../state-concurrency/transaction-boundaries.md), [RTD](../api-contracts/remaining-technical-decisions.md), [검증 QV](../state-concurrency/concurrency-test-matrix.md). 충돌 이전 규칙/기계 집계는 역사 기록; B4 COMPLETE/B5 폐쇄/Gate 2 GO 아님.

> **상태 갱신(2026-12-20 저녁)**: Q12 Owner Decision으로 예치 시점이 매칭 시작으로 이동해 Delta 재설계가 필요하다(PARTIAL + REQUIRES_UPDATE). 인수인계는 [../matching-policy-delta/b5-handoff.md](../matching-policy-delta/b5-handoff.md)를 따른다. 아래 설계 중 Q12와 충돌하는 예치 트리거·batch 부분은 현재 목표 계약으로 사용하지 않으며, 원장 구조 재사용 범위와 R-04/GAP-027 미폐쇄는 그대로 유지한다.

기준선: main `d62275598fd86d8d91dd70000a381171208dc14d` (PR #72 B2 병합). #68 B1 COMPLETE, #69 Q1~Q10, #70 B9 PARTIAL/REVIEW·B3 DRAFT, #71 B4 DRAFT_COMPLETE, #72 B2 설계 병합. 06의 B2/B4 상태 표기가 제출 이전인 곳은 PR 사실과 구분한다. OD-23 Strategy B, Gate 1 GO/R-04 조건부 이관 유지. 별도 승인 없는 신규 환경·구 환경 변경 금지. B5는 설계 제출 **PARTIAL** (실제 R-04 및 B4 통합·정책 승인 미완료); Gate 2 GO 선언 아님.

정본: [AGENTS](../../../../AGENTS.md), [개발 기준](../../../DEVELOPMENT.md), [01](../../01_PRODUCT_SPEC.md) §5.1, §6, [03](../../03_TARGET_ARCHITECTURE.md) §4.1/C-29/30/41/57/68, [04](../../04_REMOVAL_MANIFEST.md) RM-29~32, [05](../../05_MIGRATION_PLAN.md) 2B-05, [06](../../06_EXECUTION_ROADMAP.md) B5, [B1](../domain-model/README.md), [B2](../state-concurrency/README.md), [B4](../api-contracts/README.md), [A7](../../phase2a/credit-commitment/README.md), [A11](../../phase2a/dependency-closure/README.md), [A12](../../phase2a/integration/README.md). 수치·승인된 목표와 설계 제안 구분. 신규 기능/API/SQL 구현은 없다.

| 공식 05 2B-05 / 06 B5 및 B1 handoff 인수 기준 | 대응 산출물 | 판정 |
| --- | --- | --- |
| 계정/분개/dedupe/잔액 도출, 정책 수치 분리; A7 2A-04 원장 불변식 번역 | [architecture](ledger-architecture.md), [schema](ledger-schema.md), [policy](credit-policy-matrix.md) | 설계 완료 |
| C-68 획득 내부 이벤트와 재탐색 차감 | policy, [B4](b4-review-results.md) | 설계 완료, OD-04/01/환영 배치 PENDING_DECISION |
| 동의·예치·확정을 원자적으로, 4인 잔액 부족 또는 부분 예치 금지, 72h 경합 | [escrow](escrow-settlement.md), [concurrency](transaction-concurrency.md) TX-04~08 | B2 병합 설계와 정합, 일정 정책 및 실제 함수 PENDING_DEPENDENCY |
| 정상 참석 반환·노쇼 확정 몰수, 취소/부분 참석/재약속/이의/예외 정책안 | escrow, [pending](pending-decisions.md) | 확정 Q7 반영, 나머지 승인 대기 |
| 중복 차감·음수 잔액 구조적 불가(정합성 시나리오 표) | schema, concurrency, [verification](verification-matrix.md) | 구조 설계 및 검증 사양 완료; DB 테스트 미실행 |
| 유지→현금 간선 0 재계산, 크레딧 독립 폐쇄 입증(R-04; R-46 수치 정책 별도) | [closure](independent-closure.md) | 목표 그래프 분리, 현행 독립 폐쇄 미입증; B8/C4 실제 검증 필수 |
| 후속 2C-04/6-4 의존, 도메인별 차감 상세는 슬라이스 | [handoff](handoff.md) | 이관 명시 |
| 계정 삭제·Team 해체·다른 Group 동시 확정(시나리오 1/2/4/7) | concurrency, escrow, [handoff](handoff.md) | 설계 사양, B3/B9 미확정 경계 |
| 표적 REV-01/02/03/05 및 추적성 | B4, verification | patch proposal; B4 전체 동결 아님 |

공식 완료 조건을 실행 증거 없이 PASS로 승격하지 않는다. 모든 파일은 설계 문서이며 구현 스키마가 아니다.
