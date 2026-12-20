# 예치·정산 / B2 협업 계약

[B2 transaction-boundaries](../state-concurrency/transaction-boundaries.md) 및 [B2 pending](../state-concurrency/pending-decisions.md) PD-05/06/10을 수락한다. B2 PR #72 병합으로 미완료 가정 대신 직접 계약 일치. 단 실제 함수, 일정 범위·예약 해제, 허용 취소/판정 revision, account guard 구현은 PENDING_DEPENDENCY/DECISION. B2 전이표에 별도 lifecycle 추가하지 않는다.

## 동기 확정

- Group 생성 시 DB의 created_at+72h를 immutable deadline으로 기록(Q5). 최신 `appointment_id, appointment_version_id, version, group_id, participant_ref[4]` snapshot은 B2 소유. Group/Appointment version 잠금 이후 동일 구성원 4인의 동의 확인; 금액·policy_version은 서버 승인 정책 조회(동의 금액 및 정책 변경 시 새 버전/재동의 제안, OD-04).
- APPT-02 마지막 동의 RPC 내부에서 B2가 account guard 4인/Group/Appointment/동의·예약을 잠그고 일정 점유(tstzrange, exclusion; B2 PD-05) 먼저 확인/삽입한다. B5 내부 `hold_batch(operation_id, appointment_version_id, participant refs+accounts, policy_version)` 호출. 사용자 ID 및 금액은 서버 도출. canonical op = version, request UUID와 별개.
- B5는 모든 계정을 정렬 잠근 뒤 상태/available 및 정책 snapshot 확인; 하나라도 부족하면 batch 실패(부족 사용자의 정보는 당사자 이외에 반환하지 않음). 4개의 HOLD entry와 hold 상태·projection을 동일 transaction에 기록하고 내부 all_success(hold refs, operation_id) 또는 failure(code, caller-only details)를 반환한다. 아무 부분 예치도 commit하지 않음.
- B2가 DB clock_timestamp()로 최종 시각을 확인하고 (<deadline) Appointment formed 및 Group 전이·outbox와 함께 commit. 마지막 동의/예약/예치/분개/operation/성립 전체 rollback on failure. 기존 커밋된 동의는 유지. 업무 실패 후 조건을 해결하고 새 요청 키, commit 불명 동일 요청 키; timeout 후 본인 상태/receipt 조회. CREDIT-02는 직접 사용자 변이 RPC 아님. 외부 saga/callback 금지.
- 최초 성립 전에 예치 요청은 논리적 요청/실패 결과일 뿐 hold 생성되지 않는다. HELD는 커밋된 확정 약속의 예치만 의미한다. 만료 worker도 동일 잠금·DB 시각; 이미 formed면 no-op(실제 만남은 72h 이후 가능); 미성립이면 B2 Group 종료. 데이터 import에 legacy partial hold가 발견되면 자동 폐기하지 말고 별도 승인 정합화 큐.

## 예치·의무 상태

| 이벤트/전이 | 선행과 effect | 실패/복구 |
| --- | --- | --- |
| HOLD_REQUESTED → HELD | 위 동기 4인 일괄 확정, hold PK+entry unique | 부족/일정/version/time failure이면 요청 실패, 지속 hold 없음 |
| final attendance → SettlementIntent pending | B2의 server-authorized final decision(hold_id, version, participant, decision_id/revision, present/no_show, policy_version)과 durable intent 동시 commit. GPS 원문 없음 | 아직 판정 없음/이의 정책 미확정이면 held 유지, 운영 큐 |
| pending → RETURNED | worker B2 guard/Group/APPT/attendance/hold 순서; 현재 authorized final revision·present와 동일, HELD CAS + RETURN vector, settlement + outbox + intent applied commit | 중복은 원 settlement replay; stale revision은 stale/no-op. 금액은 hold snapshot |
| pending → FORFEITED | 동일 조건, no_show 확정. FORFEIT vector (0,-amount), attribution pending | 단순 미체크인·timeout은 몰수 불가; 방향은 client/queue payload가 아니라 DB 판정에서 도출 |
| pending → 실패/재시도 | 업무 상태 mismatch는 stale/blocked 기록(금융 effect 없음); DB 오류 rollback, pending 유지 | lease/backoff/retry B6; 재시작 스캔 pending/HELD without final intent; 무한 재시도 아닌 age/attempt 경보·수동 검토 |
| terminal → correction | 이의/운영 승인 별도 immutable review revision. 최초 settlement 보존; FORFEIT 정정 시 +amount A, H=0. 반환→몰수 정정은 자동 재차감하지 않음(회수 정책 미결정) | 동일 원분개 unique, 승인 없거나 A 부족은 재정기록 없이 blocked; 정책 합의 전 correction 실행 비활성 |
| Team 해체/Group 종료/계정 철회 | 정산 의무 상태 독립, 기존 hold·판정 ref 보존; user 콘텐츠 인가 철회 | worker는 목적 제한 시스템 권한, 기존 obligation만 정산. 개인 raw 데이터 삭제와 분리 |

현 단계 SettlementIntent의 typed source는 attendance 최종판정만 지원한다. 취소/예외는 Owner 승인 후 별 typed authorized adjudication ID/revision 및 유일성으로 schema 확장해야 하며 attendance를 위조해 재사용하지 않는다. 승인 전 비활성. SettlementIntent는 attendance 최종판정과 같은 트랜잭션, 정산 소비는 별 transaction(한 hold 단위). Group 전체 동시 종결 필요성 미결정이나 사용자별 금액·정산은 독립; 정상 참석자 반환은 다른 사람 판정 대기와 분리 제안. Group meeting_confirmed와 정산 완료는 다른 사실(Q6). 최초 intent의 revision이 소비 전에 교체될 수 있는지 B2 정책 승인 필요; 설계는 현재 authorized decision 재검사, 이미 최초 settlement가 존재하면 correction만 가능. 잘못된 queue event를 성공 처리하지 않는다.

## B2/B5 통합 반환 및 복구

- B2 → B5: IDs(opaque UUID), immutable version snapshot, 계정/참가자와 policy refs, expected guard epochs; B5는 첫 도메인 lock을 다시 획득하지 않음. 일정 검사/예약 먼저, hold batch 다음, 최종 deadline 확인 후 확정. 순서는 [TX](transaction-concurrency.md).
- B5 → B2: internal `{status:all_held, batch_operation_id, holds[4]}` 또는 typed failure, no partial success. payload의 타인 잔액·금액·hold_id는 Group DTO에 유출하지 않음. APPT state formed/collecting/not_formed와 actor own receipt 별도.
- Settlement consumer receives intent_id only; server reload authoritative version+decision+hold+policy and terminal compare. returns applied/already_applied/stale/blocked with operation_id internal. Worker lease fencing outside business CAS; commit/ack 순서 안전.
- Group 종료 후 worker는 콘텐츠 접근 권한을 요구하지 않되 보존된 안정적 appointment evidence만; 삭제/재약속/의미 변경에서 참조 파괴 금지. 현재 권한 허용된 본인 지갑/operation 조회를 결과 확인에 사용, APPT 종료 후 본인 이의 접근은 B9 미결정.
