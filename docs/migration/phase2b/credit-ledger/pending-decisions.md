# 잔여 결정·정책안

확정 Q3/Q5/Q6/Q7/Q9/Q10 및 D-08은 수정하지 않는다. [B2 PD-05/06/10](../state-concurrency/pending-decisions.md), [01 OD](../../01_PRODUCT_SPEC.md), [A7 state transitions](../../phase2a/credit-commitment/state-transitions.md). 아래는 제안이며 승인 전 실제 정책/자동 동작 금지. 2026-12-24 R3 Q-A/Q-B는 승인됐으나(decision-register §14) 이 문서의 B5-PD-01/02(Q-C 수치·welcome grant)는 `PENDING`으로 disabled seed·활성화 차단을 유지하고, 참석 보상(별도 grant)과 예치금 반환(Hold 원액 RETURN 정산)을 구분한다. 취소 기한 Q-D는 R5/R6로 연기돼 전액 정산 invariant와 취소 정산 writer 비활성을 유지한다.

| ID / 상태 | 선택지 및 권장 검토안 | 승인/차단 |
| --- | --- | --- |
| B5-PD-01 PENDING_DECISION OD-04 | 원장 수치(예치량·참석 보상(예치금 반환과 별도 grant)·재탐색)/한도·절사·cap timezone/정책 변경 시점·0C 허용. 현행 A7 수치 유지 vs 조정; 계정 단위 cap, immutable version·사전 고지를 권장(재탐색 시 양쪽 quote). 정책 version 교체가 pending hold 금액 변경하지 않음 | Q-C 결정 시점(R4 결합·5-1 완료 전), 승인 전 disabled seed·활성화 차단; 수익화 Phase6 전(D-08 현금 제외 불변) |
| B5-PD-02 PENDING_DECISION OD-04 | 신규 가입 vs 최초 팀/친구 연결 지급. 현행은 latter, 가입 보상으로 변경은 별 결정. 생애 1회 dedupe; 환영 Phase4 vs 6-4 task OWNER_ACTION | Q-C 결정 시점(R4 결합·5-1 완료 전); 승인 전 지급 미활성·활성화 차단 |
| B5-PD-03 PENDING_DECISION OD-10/04 | 현행 CREDIT-012 확정 취소 4인 투표, 사전 철회 제한. 미성립은 지속 hold 없음. 확정 후 전원 취소 시 원액 반환 vs 부분/일방 취소·벌칙; 권장 확정 취소 별 decision, 정책 승인 후 원액 반환 안, 노쇼 판정과 경합은 revision lock | Owner 6-3/6-4 전; 취소 기한/정족수 미확정 |
| B5-PD-04 PENDING_DECISION OD-10/04 | 부분 참석: 개인 정상 참석 반환은 Q7, 공동 만남 확인/보상/호감 자격·나머지 노쇼는 분리. 미체크인 자동 몰수 금지 제안, 현행 운영 심사(타 체크인 2인, 근거). 미심사 +72h 반환 legacy를 신규 자동 정책으로 승격 금지 | Owner 6-5 전, B2 PD-06/09 |
| B5-PD-05 PENDING_DECISION OD-10 | 재약속: 기존 확정 버전 불변, 별 version/appointment로 전원 동의 후 교체. 기존 예약/hold release와 신규 reserve/hold atomic 교체 or 먼저 취소 후 새 약속. 권장 먼저 승인된 취소·정산 후 새 전이, 72h 원래 Group 기한 자동 연장 금지; 후속 만남에 적용할 기한/회차 별 승인 | Owner 6-3/6-4, B2 PD-06 |
| B5-PD-06 PENDING_DECISION OD-10/04/22 | 이의/정정: 현행 7일·1~500자/운영자 근거, unsafe/미신청 fallback. 권장 사유 제한 접근, 판정 revision 고정, FORFEIT 정정 원액 보상, 반환 후 반대 판정·부족 reversal은 자동 재차감/negative 금지 및 수동 미해결 의무. 판정 권한/시한/정정 횟수/책임 분리 미결정 | Owner+B3 6-4/6-5, OD-22 |
| B5-PD-07 PENDING_DECISION OD-04/10 | 몰수금 소각 vs 시스템 목적 pool vs 참가자 분배; Q7 user held 제거만 확정. attribution_pending 비지출 기록으로 귀속 결정 전 어떤 계정에도 적립 금지; 분배 채택 때 승인 operation 추가 | Owner 6-4 전, 현금화/환율 금지 |
| B5-PD-08 PENDING_DECISION OD-01 | 예약 시간 범위/이동 여유·해제/일정 공개 (B2 PD-05), quote 세대/상한. B2 제안 반개구간 UTC를 schema 후보로 수락 | 계약 동결 및 5-5/6-3 전 |
| B5-PD-09 PENDING_DECISION OD-13/14, PSD-11 | 원장 필수 보존 범위/기간, 이의 증빙·삭제 유예·재가입/환영 dedupe, 재식별 mapping 접근/삭제. 보존과 PII 접근 차단 분리; 파기 미승인 상태에서 자동 TTL 없음 | Owner+법적 검토 B9/출시 전, 2C schema 및 3-7 |
| B5-PD-10 PENDING_DEPENDENCY B3/B4/B6/B9 | SECURITY DEFINER/RLS/grant, receipt TTL/semantic hash/실패 cache, 내부 queue lease/경보, after-delete opaque guard 참조, authorized own hold 조회 범위 | B3/B4 계약 동결 및 B8/C4 전, B6/3-7/6-4 |
| B5-PD-11 PENDING_DECISION OD-06/12 | 레거시 활동 모의 차감·reward branch·미션/추억 보조면 채택; 기존 운영 음수 원장/부분예치/미정산 발견 시 migration 아닌 별 Owner 승인·행별 근거 정합화 | B8/C4 baseline 명세, 구 환경 종료 8-4 별도 승인 |

정책 선택지의 상세(DTO·전이·실제 양/기간)는 미확정. R-04/R-03 운영 조회와 R-46 수치 정책 및 GAP-012/013 기대값 검증은 [closure](independent-closure.md) / [verification](verification-matrix.md).
