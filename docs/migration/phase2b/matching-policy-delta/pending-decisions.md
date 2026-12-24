# Pending Decisions — Q11/Q12/Q13 잔여 정책 결정

아래 항목은 임의 확정하지 않았다. 각 항목의 담당 Task, 차단 범위, 결정 필요 시점을 기록한다. 결정이 내려지면 decision-register에 후속 기록을 남기고 관련 정본·설계를 갱신한다. 2026-12-24 Q-A/Q-B 승인, Q-C PENDING, Q-D DEFERRED가 decision-register §14에 기록됐다.

| ID | 항목 | 관련 결정 | 담당 Task | 차단 범위 | 결정 필요 시점 |
|---|---|---|---|---|---|
| PD-Q11-1 | 알림 발송의 정확한 기준 및 발송 실패 시 처리 (6시간 반대 기한 기산 근거) | Q11 | B2 Delta, B6 | 팀 찬성 확정 전이, 후보 확인 알림 계약, INV-22/30 집행 | B2 Delta 설계 확정 전 |
| PD-Q11-2 | 6시간 반대 기한과 Round 종료 기한의 관계 (라운드 마감 후 반대 기한 잔존 여부, 봉인 시점) | Q11 | B2 Delta | 라운드 상태머신, 후보 제시 수명, 배정 가능 시점 | B2 Delta 설계 확정 전 |
| PD-Q11-3 | 최초 찬성 철회 후 재찬성 시 기한 재설정 여부 | Q11 | B2 Delta | 투표 전이, 반대 기한 계산 | B2 Delta 설계 확정 전 |
| PD-Q11-4 | 팀원 찬성·반대 사실의 팀 내 공개 범위와 후보 팀에 대한 공개 여부 | Q11 | B9, B4 재통합 | disclosure matrix, MATCH-04 응답 표면 | B4 재통합 전 |
| PD-Q12-1 | 예치 승인 유효기간 및 철회 조건 | Q12, Q-A | R4 COND-07 | 핵심 해소(2026-12-24 Q-A C안: 튜플 바인딩·START 전 철회·START 재검증). 철회 알림·쿨다운, 해체·차단·제한 처분은 잔여 | R4 계약 확정 전(잔여 하위) |
| PD-Q12-2 | 조건·예치 금액·정책 버전 변경 시 승인 무효화 범위 | Q12, Q-A | R4 COND-07 | 해소(2026-12-24 Q-A C안: 바인딩 대상 변경 시 자동 무효화) | — |
| PD-Q12-3 | 잔액 충족 시 자동 시작 또는 명시적 재시작 | Q12, Q-B | R4 COND-04 | 해소(2026-12-24 Q-B B안: 명시적 재시작, 자동 START·자동 예치 금지, 새 key 재검증) | — |
| PD-Q12-4 | 잔액 대기 만료 및 취소 정책 | Q12, Q-B | R4 COND-04 | 핵심 해소(2026-12-24 Q-B B안: 조건 일정 경과 시 자동 종료·양쪽 취소권). 자동 종료 기준·통지, 취소 시 승인 소멸 여부, 해체 파급은 잔여(양쪽 취소권 자체는 승인됨) | R4 계약 확정 전(잔여 하위) |
| PD-Q12-5 | 매칭 후 취소 반환 기한 수치 (원칙은 Q12 확정) | Q12, Q-D | R5/R6 약속 정책 | DEFERRED(2026-12-24 Q-D). 전액 정산·배타성 invariant 유지, 취소 정산 writer 비활성 | R5/R6 약속 정책 설계 시 |
| PD-Q13-1 | 날짜·시간대 추천 및 최종 확정 방식 | Q13 | B2 Delta 입력, Owner 결정 | 조건 스키마 표현, 추천 계약 자리 | Phase 5 전 |
| PD-Q13-2 | 정확한 시각·장소 추천 및 최종 확정 방식 | Q13 | B2 Delta 입력, Owner 결정 | C-29 세부 조율 계약, APPT-01 전용/폐기 판정 | Phase 6 전 |
| PD-Q13-3 | 일정 예약 범위·이동시간·시간대 충돌 세부 규칙 | Q13, Q1 | B2 Delta | ScheduleReservation 모델, 배정 guard | B2 Delta 설계 확정 전 |
| PD-Q13-4 | 세부 시각·장소 미합의 시 참석 판정 | Q13 | B2 Delta, Owner 결정 | 체크인 창, 참석 판정·몰수 가능 상태 | Phase 6 전 |
| PD-Q12-6 | 부분 참석·이의제기·예외 정산 | Q7/Q12, Q-D | R5/R6 약속 정책 | DEFERRED(2026-12-24 Q-D). 정산 intent 유형, 이의 계약 | R5/R6 약속 정책 설계 시 |
| PD-Q11-5 | 재고려(REVIEW_REQUIRED) 경로 존폐 | Q11 | B2 Delta | 라운드 상태머신, MATCH-05/06 결과 상태 | B2 Delta 설계 확정 전 |
| PD-Q12-7 | 예치 금액 및 보상 수치 | Q12, OD-04, Q-C | Owner 결정 (OD-04) | PENDING(2026-12-24 Q-C). 지급량·예치량·참석 보상·welcome grant 미확정, disabled seed·활성화 차단 유지. 참석 보상과 예치금 반환 구분 | Phase 5 전 (수치), Phase 6 전 (수익화) |

기존 PD 체계와의 관계: PD-10-3은 Q13으로 supersede돼 재개 상태이고, PD-10-1은 취소 기한 원칙 확정으로 부분 해소 범위가 갱신됐다. 위 PD-Q11/Q12/Q13 항목은 decision-register §5 표와 함께 읽는다.

## 구현 준비 분류 (공식 Gate 변경 아님)

- GLOBAL_BLOCKER: C2 공통 receipt/guard retention 및 금액 정수 계약 집행, B3 권한/모든 writer guard, B6 공통 outbox/worker 인증·lease 정책, B9 tombstone·권한 철회/보존 경계, B8 객체 포함/제외·seed/secret 환경 분리, B7 웹 결정, 공식 R-24 동결 조건 및 B10 Gate 2. DEP-G1-01/02 유지. 신규 Supabase 프로비저닝·기존 종료는 별도 승인.
- SLICE_BLOCKER: PD-Q11-1~5 (5-3/B6/B9: 알림 근거, 마감, 재찬성, 공개 범위, 재고려); PD-Q12-7 (5-1: amount, Q-C PENDING; 재탐색 별도). PD-Q12-1~4 핵심은 Q-A/Q-B 승인으로 해소됐고 잔여 하위 질문은 R4 COND-04/07 계약 확정 전 확정 대상이며, Q-D(PD-Q12-5/6)는 R5/R6로 연기됐다, PD-Q13-1/3 (5-1/5-4: 일정 입력·예약), PD-Q13-2 (6-3), PD-Q12-5/6 및 PD-Q13-4 (6-4/6-5: 취소·참석·몰수). 해당 정책 분기 disabled, 공통 기반 구조를 수치 없이 설계할 수 있다. 기존 OD/PSD의 공식 Gate 조건은 그대로.
- DEFERRED: 추천 알고리즘 상세(정책 및 예약 representation 승인 후 5-1/6-3), API DTO 최종 명칭·worker 성능 튜닝·fixture 구현(각 slice); RLS 상세는 B3에서 먼저 확정해야 할 객체 경계와 slice별 predicate 상세를 구분. R-24 비핵심 증거 후속 처리 제안은 현행 동결 요건을 대체하지 않는다.
- RESOLVED: 공동 transaction 경계, lock order, canonical dedupe, receipt·wire·privacy 원칙, 승인/예치 분리, 자동 성립, terminal settlement. 실행 증거는 NOT_RUN.

현행 05/06의 B4 완료→B3/B6/B7 최종, B8 종합, B10 Gate 2 의존을 그대로 유지. 정책 slice blocker를 이유로 공통 설계까지 반복하지 않는 방향은 권고이며, B4 COMPLETE 전 B3/B6/B7 확정 및 B10 전 C1~C11 착수 허용은 Owner의 명시 변경 승인 필요. 제안: 공통 guard/receipt/ledger/outbox의 격리된 skeleton만 별도 승인된 Gate 2a로 선행하고 제품 writer 활성화·프로비저닝·공식 freeze는 기존 Gate 2 유지. 승인 전 시행하지 않는다.
