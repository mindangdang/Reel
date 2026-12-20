# 논리/물리 스키마 후보 (DDL 아님)

PostgreSQL app_private 기본, 사용자 공개 RPC만 DTO. UUID는 서버 생성, timestamp는 timestamptz UTC. C는 signed bigint (정수), 모든 합/연산은 numeric으로 범위 검사 후 bigint 캐스팅; API JSON decimal string, Swift Int64 / Web BigInt (RTD-04). 금액 최대값/한도는 정책이며 오버플로 실패는 rollback. 모든 필드 NOT NULL 기본, ? 선택. 아래 이름은 설계 후보.

| 객체 | 필드와 후보 제약/인덱스 |
| --- | --- |
| CreditAccount | account_id PK, credit_subject_id UNIQUE (계정 삭제 후 불변 익명 내부 식별자), state(active/frozen/closed), available bigint CHECK >=0, held bigint CHECK >=0, ledger_seq bigint CHECK >=0, revision, created_at; account guard와 별도 개인 매핑(삭제 정책 참조). 생성 시 모두 0; 지갑 자료는 account_id로 조회 |
| CreditOperation | operation_id PK, kind, canonical_key UNIQUE(kind, canonical_key), semantic_fingerprint, source_event_type/id, policy_version_id FK RESTRICT, recorded_at, actor_kind, result_code, result_ref?, event_at; business identity는 아래, policy version은 내용이지 identity 아님. 성공/정책상 no-op(상한)만 지속; 오류는 요청 receipt에서 별도 관리. index(source_event_type, source_event_id) |
| LedgerEntry | entry_id PK; account_id FK RESTRICT, operation_id FK RESTRICT, seq, entry_kind, delta_a, delta_h, hold_id?, source_ref(opaque), reversal_of? FK RESTRICT, created_at; UNIQUE(account_id,seq), UNIQUE(operation_id,account_id,entry_kind), partial UNIQUE(reversal_of) WHERE reversal_of IS NOT NULL(전액 1회 정정); cursor index(account_id,seq DESC). zero vector 금지; amount는 vector에서 도출. partial UNIQUE(hold_id) WHERE entry_kind=HOLD, partial UNIQUE(hold_id) WHERE entry_kind IN (RETURN,FORFEIT); hold_id 참조는 preallocated hold_id, 지연 FK 또는 정해진 삽입 순서. 원본과 account/방향/수량 동일 검증은 writer + deferred trigger 후보 |
| EscrowHold | hold_id PK, entry_id FK RESTRICT, round_id, team_id, participant_ref, account_id FK RESTRICT, amount bigint CHECK >0, policy_version FK RESTRICT, hold_entry_id UNIQUE FK RESTRICT, created_by_operation FK RESTRICT, owner_kind(entry/assignment), obligation_revision bigint NOT NULL, current_intent_id? (deferred FK), assignment_id?/appointment_id? FK RESTRICT, state HELD/RETURNED/FORFEITED, settled_at?, settled_operation_id?; UNIQUE(entry_id,participant_ref), UNIQUE(entry_id,account_id); owner_kind=assignment iff assignment/appointment 참조 모두 존재. 승계 및 intent 교체는 HELD + obligation_revision CAS, 원본 entry/amount immutable; terminal iff 두 종결 필드 존재; index(account_id,state), index(entry_id,state). |
| SettlementIntent | intent_id PK, hold_id FK RESTRICT, source_type(round_end/cancellation/attendance), source_id, decision_revision, obligation_revision, outcome RETURN/FORFEIT, policy_version, status pending/applied/stale/blocked; UNIQUE(hold_id,source_type,source_id,decision_revision), UNIQUE(hold_id,obligation_revision); Hold current_intent_id와 obligation_revision 일치가 소비 전제; round_end은 RETURN만 허용, current obligation revision 검증; 동일 revision 다른 outcome 거부; lease 별 queue. |
| Settlement | settlement_id PK, hold_id UNIQUE FK RESTRICT, intent_id UNIQUE FK RESTRICT, operation_id UNIQUE FK RESTRICT, terminal_entry_id UNIQUE FK RESTRICT, outcome, amount>0, settled_at, attribution_state?; hold별 최초 정산 단일. 정정은 SettlementCorrection(correction_id PK, settlement_id FK RESTRICT, approved_review_revision, operation_id UNIQUE, entry_id UNIQUE, UNIQUE(settlement_id) — 전액 최초 정정 하나만 허용하는 안), 기존 정산/판정 유지. FORFEIT 귀속 미정이면 별 allocation pending row(hold/settlement unique); 승인 전 분배 없음 |
| IdempotencyReceipt | principal_ref, action, target_ref, key uuid, payload_hash, result_ref?, sanitized_result, outcome, expires_at; PK(principal_ref,action,target_ref,key), index(expires_at). actor delete 시 조회 중단; TTL은 B4/B9 미확정. 도메인 operation/unique key는 receipt TTL과 독립. payload에 PII 원문 없음 |
| CreditPolicyVersion | policy_version_id PK, immutable version, event_kind, lifecycle draft/approved/retired, amount, limits, cap_scope, cap_timezone, effective_at; 승인된 effective version만 posting(예치된 amount와 반환은 과거 snapshot), approval audit ref; 정책 승인 전 미설정/disabled. PolicyUsage(account_id,cap_bucket,event_kind,window_start) PK, count/amount >=0, account lock 하 갱신; 버전 변경이 cap 리셋을 의미하지 않음. cap semantics OD-04 |
| AccountIdentityMap | user_id UNIQUE, credit_subject_id UNIQUE, guard_epoch; 개인정보 영역의 매핑, 원장 FK는 매핑/auth.users/profiles로 cascade하지 않음. PII 삭제와 분개 유지 독립. 내부 guard tombstone의 PII 분리(B3/B9) |

### vector와 부호

| entry_kind | delta_a | delta_h | 의미 |
| --- | ---: | ---: | --- |
| GRANT/OPENING | +n | 0 | 승인 이벤트/별도 승인 import |
| SPEND | -n | 0 | 비용 차감 |
| HOLD | -n | +n | A → H, hold 1개 |
| RETURN | +n | -n | 저장된 hold 원액 |
| FORFEIT | 0 | -n | H만 제거, 추가 지출 없음 |
| REVERSE_GRANT / REVERSE_SPEND | -n / +n | 0 | 원분개 반대, A 부족 시 실패 |
| CORRECT_FORFEIT | +n | 0 | 승인된 전액 정정; 최초 H 제거는 보존, H 다시 만들지 않음 |

n>0, CHECK entry_kind별 부호/합(delta_a=-delta_h 등), hold/settlement 참조 필요 여부. operation kind별 규정 cardinality(grant/spend 1, rematch 2 distinct account, hold batch 2 distinct account/hold, settlement 1, correction 1)는 writer+deferred per-operation 검사; 모든 leg의 operation/hold/owner/amount match를 검증한다. 0C 정책이 허용될 경우 효과 없는 operation, 예치 필수 조건과 0C 처리 여부는 승인 전 활성화하지 않는다. 상태 표시용 fee/cap 결과는 entry가 아니다. Materialized projection은 같은 writer 외 갱신 금지, projection의 조건 UPDATE로 A/H bounds 재검증. SQL CHECK로 cross-row SUM/FK 상대 행 상태를 직접 보장할 수 없으므로 writer와 deferred constraint trigger 후보(hold-entry/settlement/원장 projection 정합), 감사 reconciliation. 대량 SUM trigger 매 분개 실행은 O(history); writer의 증분 계산 및 해당 operation/hold의 지역 검증 + 비동기 전체 대조; C4에서 실행 비용과 우회 가능성 검증. role에는 table DML과 private function EXECUTE 기본 REVOKE, 제한된 SECURITY DEFINER 진입(고정 search_path, fully qualified, auth·epoch 확인), service_role도 직접 writer 우회 금지. 관리자 별도 목적별 함수, RLS 및 grants B3 확정 전 PENDING_DEPENDENCY.

### Canonical identity (typed fields, 길이 제한, canonical serialization; string concat 모호성 금지)

- `grant:{event_kind}:{immutable_event_id}:{account_id}` (welcome은 account 생애 1회, 정책 변경/팀 재구성으로 리셋 금지)
- `rematch:{round_id}:{team_id}:{accepted_quote_id}` (별도 unique round/team/재진입 세대 single consumed quote; 두 계정 각 leg)
- `hold_batch:{entry_id}` (2인 snapshot fingerprint; 회원/금액/정책 server-generated, entry/account별 unique)
- `settle:{hold_id}` (RETURN/FORFEIT는 key에 방향을 넣지 않음; 승인된 intent revision payload 일치 검사. stale intent는 operation을 선점하지 않음)
- `correct:{original_entry_id}` / correction intent approved revision; 별도 종류, 원본 unique.
- 요청 scope B2 (principal, API action, target, key); hash는 canonical version + action + 의미 필드(IDs, version, decision, quote 등; server policy snapshot은 operation fingerprint에). GPS/토큰/시도 시간·request_id 제외; 체크인은 server attempt binding. Replay는 현재 인가 후 sanitized receipt와 참조만, 타인 DTO 저장/반환 금지.

operation과 모든 ledger/hold/settlement/projection writes는 단일 transaction. duplicate insert race는 account/controller lock 아래 read-after-lock 또는 unique 충돌 후 fresh read(예외 subtransaction); 동일 fingerprint만 재생. 업무 key는 원래 식별자/원천이 보존되는 동안 영속. 파기 승인 시 재처리 fence/tombstone을 범위 검토 없이 제거하지 않는다.
