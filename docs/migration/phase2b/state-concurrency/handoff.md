# 인수인계

> **Q11~Q13 Delta (기준선 #75):** 이전 통합/제안의 충돌 항목은 역사 기록이며 현재 목표 계약은 [공동 경계](../state-concurrency/transaction-boundaries.md) 및 [RTD](../api-contracts/remaining-technical-decisions.md) 우선. 정책 미결정·실행 NOT_RUN·공식 Gate 유지.

| 담당 | 받아야 할 설계와 반환 증거 |
| --- | --- |
| B3 / 2B-04 | account guard 및 epoch와 B2 lock order 채택 여부. 안전 관계 writer의 동기화, 후보·Group 관계 재인가, 서명 URL/구독 철회, 존재 비노출 및 worker 권한을 확정. C13/C16/C17 접근 증거 |
| B4 / 2B-03 | [API별 patch](b4-review-results.md)와 IDEM scope, 상태/세대/API 오류·경계 확정, TEAM-001~029 추적성 반영. R-24 대상별 증거 수준과 남은 폐기 경로를 닫아야 동결 가능 |
| B5 / 2B-05 | [공동 트랜잭션 경계](transaction-boundaries.md#b5-협업-계약) 수락 또는 수정 요구. 정렬 account guard → Group/Appointment/예약 → B5 원장 잠금. version-bound operation, 전원 성공/실패, in-transaction 호출 및 판정 intent 소비. 역순 잠금 경로 없음과 C10/C12/C14/C16 증거 |
| B6 / 2B-06 | 도메인 outbox에 목적지 컨텍스트·세대·고유 event ID. lifecycle과 알림 발송 분리, worker claim/lease와 business CAS 분리. 철회 후 원문·권한 누설 없음 |
| B8 / 2B-08, B9 / 2B-09 | 전략 B 객체 포함과 백필/보존 근거. 인증 원본·GPS·공유 증거·원장 내부 참조 보존 분리, F-23 및 현금 경로 비포함. OD-23 신규 인프라 실행은 별도 승인 |
| Phase 2C | 2C-03 account guard/독립 자격·동의 상태 골격, 2C-04 B5 내부 경계, 2C-07 outbox/worker 권한 인터페이스. pinned PostgreSQL의 exclusion 지원 및 retention/FK/grant 검토. 구현 전에 B3/B5 확인 |
| Phase 3~6 | 전이표 Task 및 C01~C18을 각 Contract 단계에 채택. 5-1/5-3/6-3 공통 경계 의존 반영. 미결정 항목이 필요한 전이는 Owner 결정 후 활성화 |

## 공통 문서 수정 요청

- **03** §4.1에 C-14만 팀 슬롯 소비, same-version 시작과 마감 레이스, C-29/C-30 동기 작성 트랜잭션 및 중간 상태 의미를 반영한다. 삭제/권한 철회의 저장소 경계는 B3/B9 합의 후 명시한다.
- **05/06**은 5-4의 두 팀 슬롯 원자성과 6-3/6-4 B5 합의 의존을 기록한다. B2 상태는 문서 PR의 CI 및 검토 결과에 맞춰 갱신한다. B2~B9 종합 게이트는 별도 판정한다.
- **B1**의 `MatchingEntry`, `GroupMembership`, `Appointment`, `AttendanceRecord` 용어와 실제 슬라이스 상태를 동결 때 대조한다. 기존 INV ID는 유지한다.
- **B4**의 DEP-B2-01/02는 검토 후 설계 근거 연결, DEP-B2-03/04/05는 정책·B5 의존을 유지, DEP-B2-06~08은 Owner 승인 전 미결정으로 둔다.

## 현재 인수인계 (#75 이후 Delta)
B2/B5 공동 경계와 B4 RTD 설계 반영; B5 PARTIAL, B4 REVIEW_PENDING(공식 COMPLETE 아님). B3: 모든 writer/guard·grants, 투표/예치 승인 인가, 현재 auth replay·worker 인증. B6: durable candidate notice/dispatch basis·lease/fence/ACK; B9: vote audience/approval/hold/예약 데이터 보존·PII 없는 tombstone. B8/C4: 새 entry Hold 및 END/ASSIGN/settlement roots 포함/제외·현금 경로 독립 폐쇄 실제 근거. [PD 준비 분류](../matching-policy-delta/pending-decisions.md), [QV](../state-concurrency/concurrency-test-matrix.md); Gate 1 DEP-G1-01/02, R-24 및 Gate 2 유지.
