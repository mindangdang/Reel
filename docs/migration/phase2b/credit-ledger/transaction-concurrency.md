# 트랜잭션 / 경합 설계

## 공통 프로토콜

[B2 boundary](../state-concurrency/transaction-boundaries.md) 수락. PostgreSQL READ COMMITTED, PostgREST POST VOLATILE RPC 단일 DB transaction, 변경 가능한 빈 집합을 고정 guard row로 직렬화, lock 후 별도 SQL로 최신 snapshot 읽음. 행 잠금은 transaction end까지. 누락 guard는 선행 생성/고유키 경합, 실패 시 전체 retry. transaction 중 외부 호출 금지.

순서 G: 관련 account guard `user_id` 오름차순(일정/삭제·권한 변경은 처음부터 FOR UPDATE, 단일 적립·차감은 상태 확인 FOR SHARE), 필요 시 B2 invite/Team/round → Group → Appointment → 동의/참석/예약 → 정렬 pair → L: CreditAccount `account_id` 오름차순 FOR UPDATE → Hold `hold_id` 오름차순 → intent/settlement/usage → operation/receipt(대상 scope를 동일 guard로 직렬화; receipt 경쟁 별 unique, 잠금 후 재확인). 동일 순서 모든 writer/maintenance/correction. 계정 전체 집합을 선조회 후 잠금·revision 재확인; 더 앞선 lock 필요 시 abort/retry, lock upgrade 금지. 정산에 필요한 삭제된 account guard는 PII 아닌 durable tombstone(동일 stable ordering key)을 유지; B3/B9 합의 전 PENDING_DEPENDENCY. claim/lease transaction은 business lock 없이 끝낸 뒤 새 TX, queue ack는 commit 후. 단순 read→공제 및 skip locked 계정 차감 금지.

요청 replay/status 역시 같은 transaction 내 현재 guard FOR SHARE(변경 가능성이 있는 호출은 처음부터 배타 잠금)와 관계/target·epoch 인가 잠금 아래 receipt/operation을 읽고 sanitized snapshot 반환; TTL 경과 operation 조회도 동일하다. 철회·삭제 이전에 선형화한 읽기는 허용, 이후는 거부. 유효한 성공 재생이면 변경 없음; 변경은 G/L 경계 후 receipt claim 및 unique 충돌 fresh read. Receipt miss(새 요청 key 포함)에서도 canonical logical operation을 관련 lock 아래 먼저 조회한다. 이미 성공이면 저장된 immutable input identity 및 정책/수량 snapshot으로 동일성을 평가해 authorized result를 재생하고 live balance/cap/deadline/현재 정책으로 다시 평가하지 않는다. server snapshot을 현재 정책으로 재계산해 충돌시키지 않는다. canonical operation이 존재하지 않을 때만 신규 상태 가드를 실행한다. 요청 scope/fingerprint 또한 lock 아래 확인. 계정/target을 재검증해 외부 scope끼리 충돌하면 constraint violation 분기. 동일 key 다른 payload 422; 성공 스냅샷 저장과 분개 atomic. 실패 receipt는 [RTD-01](../api-contracts/remaining-technical-decisions.md) 적용; 업무 효과 rollback. 일시적 실패(40001/40P01/lock timeout/network) receipt terminal로 저장 금지. 조건 회복은 새 의도/키(영속 operation은 성공 전까지 미소비), 조건부 오류 영구 캐시 금지(B2). 유효한 이전 성공 조회는 deadline보다 앞서지만 현재 인가 이후. 늦은 final clock 가드는 모든 잠금 후. error 우선 형식·인증→인가→replay/hash→deadline/종료→version→state/policy→업무 제약. DB 세부값 숨김.

표에서 LP는 커밋되는 조건부 쓰기/유일 삽입 시점(실패 rollback, 실제 가시성 commit); in-tx failure는 effect rollback, transient는 동일 키 whole TX retry. G/L은 위 lock 순서, RC=READ COMMITTED. 모든 후보 check/unique는 [schema](ledger-schema.md)와 짝.

| TX / 시나리오 | 보호 BL, transaction / linearization | lock·isolation·constraint | operation/retry·최종 상태 / 검증 |
| --- | --- | --- | --- |
| TX-01 동일 계정 동시 차감 | 01/02/03. 1 spend TX, account guarded conditional projection write | G share → L; RC, A>=0, op/entry unique | 서로 다른 op로 잔액 30, 각 20 경쟁: 성공 1/실패 1, A=10; 같은 op는 1회. rollback 실패 |
| TX-02 지급과 차감 | 01/02. 각 event TX, L projection write | G→L RC, range/check | grant:event vs spend:event; 먼저 grant면 spend 가능, 먼저 부족이면 차감 실패, grant 성공. 동일 key replay; 별도 새 요청 정책 |
| TX-03 동일 이벤트 중복 지급 | 02/03. 업무 unique insert + projection/cap | G→L→cap→op RC, (kind,key), (op,account,entry_kind) unique | 동일 사건/다른 요청 키/정책 버전 변경에도 지급 1회, hash 충돌은 reject. cap reached no-op 고정 |
| TX-04 2인 중 1 잔액 부족 | BL-01~06 START | G→entry approvals→L 2 accounts | balance_wait; 0 HOLD/분개; 새 허용 request로 재시도 |
| TX-05 복수 Round 예치·배정 | BL-01/06 | START L 공통 account 직렬화; ASSIGN G UPDATE 4인 예약 | 충분한 잔액만 성공; 일정 겹침 배정 하나 |
| TX-06 버전 수정 vs 예치 | SUPERSEDED Q12/Q13 | 실행 경로 없음 | 공동 START/ASSIGN 검증으로 대체 |
| TX-07 마지막 동의/예치 vs 72h | SUPERSEDED Q12/Q13 | 실행 경로 없음 | 공동 START/ASSIGN 검증으로 대체 |
| TX-08 배정 일정 충돌 | ASSIGN rollback | G 4인→entry/resolution→reservation→L | 기존 Hold 유지; terminal END 결정시 두 전액 RETURN |
| TX-09 반환 vs 몰수 동시 | 01~05. B2 판정 revision check+HELD CAS+terminal entry | G→Group/APPT/attendance→L→hold→intent→settlement RC, UNIQUE(hold), terminal CHECK | settle:hold 방향 공통. 현재 authorized outcome만; stale/conflicting loser 무효, H=0, A 증가 또는 동일. 새 판정 after terminal은 correction only |
| TX-10 worker 중복 전달 | 03/05. claim 별 TX, business settlement commit+outbox | G→Group/APPT→L→hold/intent RC, settlement/operation UNIQUE | 같은 intent 두 worker, ack loss에도 applied 한번. 실패 retry; duplicate no-op, no effect for stale |
| TX-11 commit 이후 응답 유실 | 03. receipt 및 durable op same commit, replay auth | G/L 및 scoped receipt unique RC | 같은 키 재생(동일 hash); 새 키도 영속 op 조회, 새로운 event 아님. ttl 경과 후 op lookup(현재 인가) 효과 0. 다른 payload 422 |
| TX-12 정산 도중 장애 | 02/04/05. before commit rollback; after commit replay+ack | G→APPT/attendance→L→hold→intent RC, entry/settlement constraints | kill after ledger before projection/terminal: rollback 모두, pending 유지. kill after commit: return result once. worker scanner finds pending |
| TX-13 계정 삭제 vs 미정산 | 02/04/09. revoke guard epoch commit vs posting/settlement | G exclusive for delete; then appropriate Group/APPT→L; RC, FK RESTRICT | delete request:epoch; 먼저 삭제면 신규 hold/grant/spend 금지, 기존 obligation 정산만 가능; 먼저 확정이면 delete는 미정산 발견 후 제한보존, 타인 불변. PII purge 별 승인 |
| TX-14 재탐색 | 새 entry/generation·새 승인; 별도 비용 정책 미결 | START 동일 lock; 이전 Hold 반환 확인 | quote만으로 예치 대체 금지; 재탐색 정책 승인 전 disabled |
| TX-15 정정/보상과 새 차감 | 01/02/05. 원 entry·approval 확인+projection write+correction unique | G→관련 도메인→L→hold(if escrow) RC, reversal_of UNIQUE | reverse:original; spend 먼저로 A 부족하면 blocked (debt/임의 clawback 금지), approved correction 1회 |
| TX-16 팀 해체/Group 종료 vs 정산 | 05/09. 각 domain transaction, 정산 독립 intent | G→Team(해체) 또는 Group/APPT→L; RC, FK RESTRICT | 해체가 hold/settlement를 소멸시키지 않음; 종료 후 시스템 settlement retry 성공; 사용자 권한 별도 |

Account rows를 하나씩 정렬 획득(단순 IN 질의의 물리 scan 순서 가정 금지). FK/trigger 통한 숨은 락도 이 순서에 들어오는지 C4/6-4에서 분석 및 병렬 시험; pg deadlock detect 후 전 TX 제한 재시도. SERIALIZABLE 의무 아님(guard+unique/exclusion으로 write skew 차단); 격리 상향 시 40001 retry 필요. deadline commit 시점과 연산 linearization 시각 차는 B2 제안(최종 update의 DB 시각을 판정 시각); 승인된 해석 범위 내 적용.

Q11~Q13 변경 경계와 시나리오는 [B2 공동 계약](../state-concurrency/transaction-boundaries.md) 및 [동시성 테스트](../state-concurrency/concurrency-test-matrix.md) 우선. TX-09/10 source는 typed obligation(round_end/cancel/attendance), TX-13/16은 미배정 END와 배정 후 의무 유지로 구분한다.
