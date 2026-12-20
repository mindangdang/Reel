# Matching Policy Delta — Q11/Q12/Q13 Owner Decision 반영 패키지

2026-12-20 저녁 Owner Decision 3건을 정본에 반영하고, 기존 B1~B9 설계의 영향 범위와 B2/B5 Delta·B4 재통합 인수인계를 기록한 문서 패키지다.

- 기준선: `origin/main` `a1253a0e93ef0bf8f7afc834096703f197554233` (PR #74 B4 통합본 병합). PR #68~#74 전부 병합 확인.
- 브랜치: `phase2b/owner-decisions-matching-escrow`
- 담당: Muse (OD 정본·B1 Delta). B2/B5 Delta는 Codex, B4 재통합은 Muse, B4 최종 기술 검증은 Codex.
- 범위: 문서만 변경한다. 제품 코드·SwiftUI·DB migration·SQL·CI·인프라·provider 변경 없음. Phase 2A 역사 산출물 무수정. 신규 핵심 기술 설계 확정 없음. 미승인 정책 확정 없음.
- 판정 경계: **B4 COMPLETE 아님, Gate 2 GO 아님, R-04/GAP-027 폐쇄 아님.** Gate 1 조건부 이관(DEP-G1-01 크레딧 독립 폐쇄, DEP-G1-02 운영 UNKNOWN 5)은 그대로 유지한다.

## 확정 결정 요약

| ID | 결정 | 핵심 |
|---|---|---|
| Q11 | 팀 투표 (OD-01) | 한 명 이상 찬성 + 다른 팀원 반대 없음으로 팀 찬성 성립 가능. 최초 찬성 알림 후 최소 6시간 반대 기회, 무반대 시 미응답=찬성, 양인 명시 찬성 즉시 확정, 명시적 반대 시 불성립, 확정 전 변경·철회 허용. 팀 찬성 ≠ 최종 배정 |
| Q12 | 매칭 시작 예치 (OD-04/10/09) | 예치 시점을 매칭 시작으로 이동. 두 팀원 각각 명시 승인(승인≠실행), 잔액 부족 시 충족까지 대기, 라운드별 독립 예치, 배정 전 실패·취소 전액 반환, 매칭 후 취소 기한 내 반환·이후 몰수 원칙. 내부 크레딧 전용 |
| Q13 | 자동 약속 성립 (OD-10/01) | 배정 성공 시 Group·Appointment 자동 성립. 별도 4인 동의 단계와 72시간 기한·파기 규칙 폐기. 날짜·시간대·정확한 시각·장소 시스템 추천(알고리즘·확정 방식 미결정). 배정 트랜잭션에서 일정 충돌 검사·예약. 세부 미합의만으로 파기 금지 |

기존 결정 중 충돌하지 않는 부분은 유지한다: 활성 Team 최대 4개, 동일 구성원 중복 금지, 복수 Team 동시 매칭, 조건 버전·승인(Q4), 매칭 전 PASS/face 자격, Team/Group/Friendship 생명주기 독립, 만남 후 상호 호감 Friendship, 만남 확인 Group 자동 만료 없음(Q6), 개인정보·GPS·연락처 정책(Q8~Q10), 실현금 결제 제외, SwiftUI 정식 클라이언트, Clean Baseline 채택과 프로비저닝·종료 별도 승인.

## 파일 구성

| 파일 | 내용 |
|---|---|
| [decision-crosswalk.md](decision-crosswalk.md) | 기존 OD·Q1~Q10과 Q11~Q13 대조, supersede 관계, 정본 반영 위치 |
| [impact-register.json](impact-register.json) | B1~B9 영향 등록부 (UNAFFECTED/REQUIRES_UPDATE/SUPERSEDED/PENDING_DECISION/PENDING_TECHNICAL_DESIGN), 재사용 범위, 현재 목표 계약으로 쓸 수 없는 부분 |
| [domain-model-delta.md](domain-model-delta.md) | B1 엔티티·관계·불변식 변경 요구사항 |
| [pending-decisions.md](pending-decisions.md) | 임의 확정하지 않은 정책 16건 (담당 Task·차단 범위·결정 시점) |
| [b2-handoff.md](b2-handoff.md) | Codex B2 Delta 인수인계 (전이·경합 변경 대상 ID) |
| [b5-handoff.md](b5-handoff.md) | Codex B5 Delta 인수인계 (원장·예치 변경 대상 ID) |
| [b4-handoff.md](b4-handoff.md) | B4 재통합 인수인계 (API·오류·멱등·RTD/REV 영향) |

## 정본 반영 위치

- [01_PRODUCT_SPEC.md](../../01_PRODUCT_SPEC.md): §1, §2.2~§2.3, F-30/F-31/F-33/F-34/F-38/F-39/F-40/F-48, X-02/X-03/X-06, D-02/D-08, §5.2 OD-01/04/09/10/19, §6.
- [03_TARGET_ARCHITECTURE.md](../../03_TARGET_ARCHITECTURE.md): §1~§2, C-17/C-20/C-21/C-27/C-28/C-29/C-30/C-31/C-41/C-53/C-54/C-55/C-56/C-57/C-58/C-59, §4.1, §6, 재사용 목록.
- [04_REMOVAL_MANIFEST.md](../../04_REMOVAL_MANIFEST.md): RM-28 게이트와 대체 조건.
- [05_MIGRATION_PLAN.md](../../05_MIGRATION_PLAN.md): Phase 2B/5/6, T-024/T-025/T-028a/T-028b/T-049, 2B-01/02/03/05, 5-1/5-3/5-4/5-5/5-8, 6-1/6-3/6-4/6-5/6-9, §9 OD 게이트, 착지표, 임계경로.
- [06_EXECUTION_ROADMAP.md](../../06_EXECUTION_ROADMAP.md): 기준선 `a1253a0`, B1~B10 상태, DAG Delta 순서, Gate 2 차단 사유, §9 다음 작업.
- [../domain-model/decision-register.md](../domain-model/decision-register.md) §7: Q11~Q13 기록과 supersede 대조. Q5/Q7 원문은 역사 기록으로 보존하고 주석만 추가했다.
- [../domain-model/invariants.md](../domain-model/invariants.md): INV-13/14 SUPERSEDED, INV-30~33 신설, 관련 행 수정.
- [../domain-model/traceability.json](../domain-model/traceability.json): 불변식 33건, decision_changes Q11~Q13, F-31/F-33/F-34/F-38/F-39/F-40 착지 갱신.
- [AGENTS.md](../../../../AGENTS.md), [docs/DEVELOPMENT.md](../../../DEVELOPMENT.md): Q11~Q13 요약과 Delta 경계.
- B1/B2/B4/B5 README와 B1 handoff에 상태 배너를 추가했다. B2/B4/B5/B3/B9 설계 본문은 이 패키지에서 재작성하지 않는다.

## 집계 변화

| 항목 | 변화 |
|---|---|
| Feature 63 (REQUIRED 44/UNDECIDED 9/RETIRED 10) | 재정의 F-31/F-34/F-38/F-39/F-40, 분류 변화 없음 |
| Contract 71 (변경 35/무변경 6/폐기·보류 8/신규 22, 유지 63) | 재정의 C-20/C-27/C-29/C-30/C-55/C-56/C-58 등, 집계 변화 없음 |
| Rule 278 (AUTH 80/TEAM 29/CREDIT 20/SAFETY 79/PUSH 70) | 영향 ID는 impact-register 참조, 집계 변화 없음 |
| Invariant 29 → 33 | INV-13/14 SUPERSEDED, INV-30~33 신설, REQUIRES_UPDATE 12건 |
| OD 23 (RESOLVED 2/PARTIALLY 18/OPEN 2/DEFERRED 1) | 변화 없음. 신규 잔여 질문이 남아 RESOLVED 승격 없음 |
| RM 39 | 변화 없음 |

## 실행 순서

1. OD 정본 및 B1 Delta 반영 — Muse (이 패키지).
2. B2 Delta 설계 — Codex. B5 Delta 설계 — Codex. 두 작업은 병렬 가능하며 공통 변경 요구사항은 [b2-handoff.md](b2-handoff.md)와 [b5-handoff.md](b5-handoff.md)에 먼저 명시했다.
3. B2/B5 공동 경계 검증.
4. B4 Delta 통합 — Muse.
5. B4 최종 기술 검증 — Codex.
6. B3/B6/B7 후속 설계.

기존 설계 완료 기록은 보존하되, Q11~Q13과 충돌하는 부분은 재검토 필요 상태로 표시했다. 충돌 부분은 Delta·재통합 전까지 현재 목표 계약으로 사용하지 않는다.
