# B4 표적 기술 리뷰 및 patch proposal

대상 기준선 #71 B4 [codex-review](../api-contracts/codex-review.md), [catalog](../api-contracts/api-catalog.json), [idempotency](../api-contracts/idempotency-matrix.md), [errors](../api-contracts/error-catalog.md), [DEP](../api-contracts/dependency-register.md), [B2 리뷰](../state-concurrency/b4-review-results.md) #72. 전 계약 재작성/정본 수정 없음.

| REV | 결과 | 근거 / 잔여 |
| --- | --- | --- |
| REV-01 | CHANGE_REQUIRED | APPT-02/CREDIT-02 batch 한 DB transaction(일정 먼저, 마지막 동의 rollback); 독립 CREDIT-02 mutation 없음. B2 수락, TX-04~08. B3/구현 PENDING_DEPENDENCY |
| REV-02 | CHANGE_REQUIRED | IDEM-10/11은 내부 version batch, 외부 APPT-02 key. IDEM-12/13의 이유별 key는 상호배타 못 보장하므로 settle:hold 공통 + unique hold/판정 revision, receipt hash/TTL 독립. B4 실패 cache/TTL, B6 lease 미확정 |
| REV-03 | VERIFIED | B5 설계 범위에서 TX-01~16 직렬화·error precedence·rollback/retry 명세. 실제 경합/장애 테스트 PENDING_DEPENDENCY C4/6-4; 일정/판정 정책 PENDING_DECISION |
| REV-05 | CHANGE_REQUIRED | CREDIT-01~07 DTO·권한·operation 정합화 필요. BL-01~09 구조 설계, R-04/DEP-G1-01 여전히 PENDING_DEPENDENCY, 귀속 및 OD-04/10 PENDING_DECISION |
| REV-04/06~08 | OUT_OF_SCOPE | B2, B3/B9, B6 소유. 관련 edge만 이관, 전체 B4 동결 미판정 |

## API ID 단위 patch proposals

공통: 서버 도출 actor/amount/source/IDs, version + opaque operation ref, client key UUID scope B2; timeout 동일 키 replay (현재 인가 필수), authorized status/read receipt lookup(신규 endpoint 명세는 B4 결정). 다른 key 동일 논리 event에도 durable dedupe. DB error detail/raw SQL/타인 잔액/증거/타 그룹/원장 내부 PK 직접 노출 금지. INSUFFICIENT_CREDITS details 본인 `required,available`만(본인이 부족하지 않으면 generic; 대상자 식별 금지). 상태/만료/stale 오류 우선순위 TX; 기존 B4 코드를 우선 사용(신규 code 제안은 동결 전 B4 검토).

| ID | 요청/응답·부작용 수정 제안 (기존 계약의 차이) |
| --- | --- |
| CREDIT-01 | balance 모호 → available, held, total, ledger_revision; entries signed delta_available/delta_held, reason, redacted ref, seq/cursor; read snapshot 일관(동일 SQL snapshot, 페이지마다 watermark; 현재 잔액과 과거 페이지 섞지 않음). 가입·own account/policy 인가. purchase/top-up 없음. CREDIT-001/016/017/018/019 |
| CREDIT-02 | per-user request/response를 내부 batch `appointment_id,appointment_version_id,participants[4],policy_version_id,batch_operation_id`로 교체. 서버 금액, all_held or failure; 성공 4 entries/holds, 부분 0; APPT-02에서 원자, 클라이언트 escrow_state는 own-only read. IDEM-11 client key는 APPT-02로 이동. APPOINTMENT_VERSION_MISMATCH/INVALID_STATE/SCHEDULE_CONFLICT 가드 연결. CREDIT-010/011 |
| CREDIT-03 | request `intent_id`, version/revision/hold/authoritative outcome server reload; `settlement{operation_ref,state,settled_at}` internal, pending/blocked는 status. 최초 RETURN/FORFEIT 공통 key, no additional available debit; ESCROW_ALREADY_SETTLED는 상충 시, 같은 결과는 replay. stale intent no-op. CREDIT-012~015 |
| CREDIT-04 | submit/state 분리(제출 idempotency_key 필수; 조회 없음), hold_id + version/review revision + request_ref, 제한 statement 저장·로그 금지. approval 전 POLICY_NOT_DECIDED, public DTO 자신 상태/결론만. CREDIT-015 |
| CREDIT-05/MATCH-07 | quote 조회 read와 consent write 분리; write quote+team+round+generation+key 필수, 동일 terms 양쪽 동의. 내부 batch(account pair), 원자 차감+재진입, one consumed quote per generation; cost+policy_version+expires, 자기 결과만. INSUFFICIENT_CREDITS/QUOTE_EXPIRED, 다른 member 잔액 숨김. CREDIT-008/001; CREDIT-009 conditional scope 제외 |
| CREDIT-06 | user supplied reason/source/amount 금지. immutable internal event, policy snapshot, account, cap bucket, event time; result granted/cap_reached/not_enabled, entry_ref? (no-op에는 없음), operation_ref. 정책 version이 key 아님, 계정별 cap 합산. CREDIT-002~007(006 repeat 포함) |
| CREDIT-07 | RETIRED 유지, cash endpoint/PortOne 결제 분기 부재 검증, legacy retired 표면만 ACTION_RETIRED. CREDIT-020/RM-29~32; PASS 공유는 별 신원 API |
| APPT-01 | appointment_id/version_id + base_version, end/range/approved duration(OD-01/PD-05), consent reset; formed 수정 금지, 교체 별 policy. CREDIT-010/012 |
| APPT-02 | version_id+version+group_id 및 key, 마지막 동의 atomic batch; formed only with all holds, 실패면 last consent 포함 rollback; proposal prior consents still valid. response own hold status/operation ref + group formed state, 타인 escrow details/금액 금지. ACCESS_REVOKED/INVALID_STATE 보강, deadline/version/schedule/insufficient/escrow errors. CREDIT-010~012 |
| APPT-03 | version_id/deadline/formed + actor-only escrow summary/receipt status, 다른 사용자 hold 정보 없음. Group 종료 후 일반 접근 제한, own wallet receipt 별 권한; B9 pending. CREDIT-011/012 |
| APPT-04 | version_id, server checkin attempt_id/nonce binding; GPS transient only; checked_in ≠ final attended, 판정+intent 동일 transaction, 별 settle worker. CREDIT-013; 기존 오류+version mismatch, state conflict |
| APPT-05 | meeting_confirmed 독립, actor settlement pending/applied, authoritative attendance decision revision 내부 only. 반환/몰수 방향 클라이언트 결정 불가. CREDIT-013/014 |
| APPT-06 / CREDIT-04 | 명확한 appointment/version/hold/request identity, cancel/reschedule vs dispute 중복 제출 scope 구분. 신청 ≠ 승인; B5-PD-03~06 전 자동 전이 금지. CREDIT-012/015 |
| APPT-07 | OUT_OF_SCOPE C-69, 신규 Credit posting과 분리; 채택 여부 OD-06/12 |
| OPS-06 | dispute/hold/version/decision revision, actor scoped reviewed authorization, idempotency key, approved code + reason ref; correction original entry unique, arbitrary mint/partial? 금지 전 policy; existing outcome stale reject. no raw evidence to general ops. CREDIT-014/015/016 |
| PRIV-01/02 | delete 요청 epoch, revoke new posting, disclosure에 미정산 obligation 상태만, 원장/타인 보존; 기간/재가입 policy 미확정. CREDIT-001/016/017, INV-29 |

IDEM-09/10: last consent key와 batch identity 구분; IDEM-11: batch + per hold UNIQUE; IDEM-12/13: 같은 first settlement key, stale revision no-op, correction 별 승인 identity; IDEM-14 체크인 attempt, 판정 intent; IDEM-16 deletion guard; IDEM-17 worker lease/terminal CAS. 기존 IDEM-11의 잔액부족 오류 영구 캐시·B2 조건부 retry 금지의 충돌은 definitive error 제한 저장(보존 기간 pending)과 transient failure 미저장, 새로운 의도는 새 key로 통일 제안. 동일 key payload 충돌은 422; 기간 만료 후 operation fingerprint 일치 필요. DEP-B5-01/02/04는 설계 연결, DEP-B5-03 정책 및 DEP-B5-05/G1-01 실제 폐쇄 미완료.

## CREDIT 규칙 추적성 17건 (B4 초안 CREDIT-018/019만 명시한 범위 보강)

A7 역사적 분류를 변경하지 않는다. 신규 연결은 target semantic 원칙/검증 제안, 구현 field 근거 또는 R-24 해소 선언 아님.

| A7 ID | B4 연결 후보 | 근거 / 상태 |
| --- | --- | --- |
| CREDIT-001 | CREDIT-01/02/03/05/06 | 단일 계정·합·dedupe·nonnegative, BL-01~03; legacy debt 미승계 |
| CREDIT-002 | CREDIT-06, TEAM formation event | 환영 생애1회; 시점 PENDING_DECISION |
| CREDIT-003 | CREDIT-06 | legacy 보상 유지 범위 OD-12 PENDING_DECISION |
| CREDIT-004 | CREDIT-06 | 첫 상호교류, cap policy |
| CREDIT-005 | CREDIT-06 | mission id, 보상/채택 OD-06/04/10 |
| CREDIT-006 | APPT-04/05, CREDIT-06 | verified attendance/repeat, cap policy |
| CREDIT-007 | CREDIT-06 | memory event, 보통 Moment 확대 금지 |
| CREDIT-008 | MATCH-07/CREDIT-05 | same quote pair atomic |
| CREDIT-009 | CREDIT-05/06 conditional only | 모의 활동 지출은 신규 재탐색과 동일하지 않음; 별 채택/API 필요 PENDING_DECISION |
| CREDIT-010 | APPT-01/02/CREDIT-02 | version/consent |
| CREDIT-011 | APPT-02/03/CREDIT-02 | batch atomic, Q5 replaces per-user partial |
| CREDIT-012 | APPT-06/03/CREDIT-03 | cancellation/expiry; policy pending |
| CREDIT-013 | APPT-04/05/CREDIT-03/06 | server judgment/return separately grant |
| CREDIT-014 | CREDIT-03/OPS-06 | final no show + settle |
| CREDIT-015 | CREDIT-04/03/OPS-06/APPT-06 | dispute/review/correction, PENDING_DECISION |
| CREDIT-016 | OPS-06/CREDIT-01 | approved reversal, negative guard |
| CREDIT-017 | CREDIT-01/06/PRIV-01 | observed no TTL, retention and event policy pending |

CREDIT-018/019 기존 연결 유지, CREDIT-020 CREDIT-07 RETIRE(RM-29~32). B4 담당자가 rule refs/traceability 및 error catalog 변경을 적용하고 R-24 segment_overapprox 증거를 별도 재검증한다.
