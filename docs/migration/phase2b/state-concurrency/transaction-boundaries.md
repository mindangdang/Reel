# 트랜잭션 경계

## 공통 계약

**한 상태 변경은 PostgREST POST write RPC 한 트랜잭션**으로 처리한다. 같은 DB의 내부 함수는 이 트랜잭션에 참여한다. 도메인 상태·관련 관계·성공 결과·필요한 outbox를 함께 커밋한다. PASS/파일/푸시 등 외부 요청은 잠금 밖에서 실행하고, DB 반영은 시도·대상 revision·계정 epoch가 일치할 때만 처리한다. 원격 호출 재시도는 외부 operation 결과를 조회할 수 있어야 하며 외부 전송 자체의 정확히 한 번 전달은 보장하지 않는다.

기본 격리는 **READ COMMITTED**. 변경 가능한 집합의 빈 조회에는 행 잠금 효과가 없으므로 항상 존재하는 소유자 행 또는 고유한 관계 행을 잠근다. 잠금 획득 이후 별도 SQL 문에서 최신 상태를 읽는다. PostgREST write RPC는 VOLATILE로 두고 한 SQL 문에서 대기 전 읽은 집계·인가 결과를 재사용하지 않는다. 앱 사전 검사는 UX 안내에 사용한다. [PostgREST 트랜잭션](https://docs.postgrest.org/en/stable/references/transactions.html) · [PostgreSQL 격리](https://www.postgresql.org/docs/current/transaction-iso.html) · [행 잠금](https://www.postgresql.org/docs/current/explicit-locking.html)

### 잠금 순서

1. 대상 **account guard**를 user_id 오름차순. 상태 또는 epoch 조회가 필요한 RPC는 공유 `FOR SHARE`, 가입·삭제·자격 변경·Team 슬롯 증감·일정 변경은 해당 사용자를 처음부터 `FOR UPDATE`. 배정·약속·관계는 관련 구성원 모두 포함한다. 행동 주체만 확인해서 대상 계정 삭제를 통과시키지 않는다.
2. 필요한 경우 초대 batch → invitation → acceptance, 종류별 ID 오름차순.
3. Team 대상 행을 team_id 오름차순 → 라운드 → 해당 엔트리/후보/투표. 팀 조건 포인터는 Team 잠금에서 변경한다. 투표는 라운드 공유 잠금과 후보별 TeamVoteResolution 배타 잠금으로 직렬화한다. Round seal은 배타 잠금이며 후보별 승인·반대·철회와 타이머가 같은 resolution 행에서 경쟁한다.
4. Group → Appointment → 동의/참석/예약. Group lifecycle과 멤버 권한을 Group 잠금 아래 변경한다. 여러 Group이 필요한 후속 정책은 ID 순서 및 한 트랜잭션의 영향 범위를 별도 정의한다.
5. 필요시 정렬 사용자 쌍 잠금 → B5 원장 잠금. B5가 가장 나중에 잡는 원장 잠금의 내부 순서를 정의한다. B5 경로가 도메인 행을 역순으로 획득하는 호출을 금지한다. 같은 사용자 쌍의 동시 호감은 쌍 행으로 직렬화하며, 양측의 신호/evidence는 이 잠금 후 재조회한다.

모든 경로는 잠금 집합을 먼저 파악하고, 중간에 더 앞선 잠금이 필요하면 트랜잭션을 중단해 다시 시작한다. 사전 읽은 대상 집합은 잠금 후 revision·멤버십으로 확인한다. 차단·지인 차단은 관련 account guard를 배타 잠그도록 B3에 제안한다. 변경 경로가 이 규약에 참여하지 않으면 게시·배정의 안전 가드와 선형화할 수 없다. 배치 마감 시 라운드 행만 먼저 잡은 뒤 Team을 역순으로 잠그는 로직을 두지 않는다.

### 기한과 오류

기한은 DB UTC 시각을 기준으로 한다. 허용 구간은 기한 미만, 만료는 이상으로 제안한다. `transaction_timestamp()` 또는 요청 시작 시각은 잠금 대기를 포함하지 않으므로 사용하지 않는다. 잠금 후 전이 직전 `clock_timestamp()`로 평가한다. 모든 필요한 잠금을 획득한 후 최종 조건부 갱신 직전에 재판정한다. 결과는 commit시에만 관찰된다. [PostgreSQL 시각 함수](https://www.postgresql.org/docs/current/functions-datetime.html#FUNCTIONS-DATETIME-CURRENT)

제안 순서는 **형식·인증 → 잠금 후 현재 관계 인가 → 같은 키 비교 및 허용된 성공 재생 → 시간/종료 → 버전 → 상태·정책 → 업무 제약**이다. 예를 들어 만료가 먼저 선형화되면 구버전 투표도 ROUND_CLOSED다(그 호출에 종료 상태를 공개할 인가가 있을 때). 권한 철회 후 과거 페이로드를 반환하지 않는다. 유일/배제 제약 위반은 constraint 이름으로 분기하고 DB 상세값은 숨긴다. 명시적인 대상 충돌은 최신 상태를 확인한 후 새 의도로 요청한다. `40001`, `40P01`, 일시적 잠금 timeout, 결과 불명 연결 단절은 같은 키로 전체 트랜잭션을 제한적으로 재시도한다. Worker는 시도 횟수와 lease를 사용하고 상태 predicate가 이미 소진된 작업은 성공한 no-op으로 처리한다.

### 키와 재시도

요청 scope는 `(principal_id, api_action, target_id, idempotency_key)`. 생성은 부모 컨텍스트나 계정으로 scope를 잡고 신규 ID와 응답을 저장한다. 정규화한 의미 payload에 대상 ID, 기반 버전/세대, 선택 집합 등 동작을 바꾸는 필드를 포함한다. 세션 토큰, GPS 원본, 민감한 초대 원문은 재생 레코드에 넣지 않는다. 체크인은 서버 발급 시도 ID를 payload에 포함하고, 동일 시도에 다른 증거를 덮어쓰지 않는다. 성공 재생과 별도로 영속 도메인 키/조건부 상태 갱신을 둬 키 보존기간 이후나 다른 키에서도 중복 효과를 막는다. receipt·transport는 [B4 RTD](../api-contracts/remaining-technical-decisions.md)를 따른다. 같은 scope·같은 키의 payload 변경은 422 `IDEMPOTENCY_KEY_CONFLICT`. 변경 제출은 새 키와 최신 revision을 사용한다.

## 쓰기 경계

| 이름 | 원자적 쓰기 및 선형화 지점 | 키 또는 방어 |
| --- | --- | --- |
| account, attempt | 가입/자격/삭제 상태·시도 결과·epoch 변경과 사건 기록. 공급자 응답이나 검토는 현재 시도 ID·epoch 기대값으로 조건부 반영 | user_id + attempt generation, provider event dedupe; 삭제 request_id + epoch |
| invite | 명시적 응답·취소·만료는 같은 invite/acceptance 잠금 아래 현재 상태 조건부 갱신. 읽기/가입 링크 착지는 상태 변화 없음 | invite_id + 응답자, 상태 CAS. 취소는 하위 수락 세대를 다시 검증 |
| formation | 양쪽 account 배타 잠금 후 quota·pair·현재 허용 안전 관계를 확인하고, 수락 소비 및 Team 생성. 선택 상태 전이가 커밋될 때만 Team 노출 | acceptance_id 단일 소비; 활성 정렬 쌍 partial UNIQUE |
| team | 해체·조건 포인터 변경·승인은 Team 행으로 직렬화. 해체시 사용자 배타 잠금으로 슬롯 재사용과 직렬화 | 상태 CAS, 조건 (team_id, version), 승인 (version_id, user_id) UNIQUE |
| affinity | 공동 만남 근거와 양 계정 재확인 → 정렬 쌍 잠금 → 방향 신호 추가 → 상호 평가 및 Friendship 삽입 | 방향별 근거 dedupe, 정렬 쌍 active UNIQUE. 근거를 정정할 수 있게 되면 변경 경로도 동일 잠금 순서 사용 |


## Q11~Q13 공동 쓰기 경계 (현재 목표 계약)

이 절은 기존 TR-25/20/27/29~32/44~48 및 B5 BL-04/06·TX-04/05/08의 충돌 부분을 대체한다. TR-34/35/40~43의 기존 동의/72시간 성립 절차는 폐기. 정책 미결정은 [PD](../matching-policy-delta/pending-decisions.md)이며 설정 누락은 POLICY_NOT_DECIDED로 해당 분기만 비활성화한다.

| 경계 | 동기 원자 쓰기 | 영속 업무 식별자 |
|---|---|---|
| VOTE | actor별 후보 투표, resolution revision, 최초 찬성 notice intent, 필요 시 팀 찬성 확정 | (entry, candidate_generation, candidate_pair, actor), resolution 동일 후보·팀 |
| START | 두 승인 확인, start attempt/대기 또는 두 Hold+분개+Available/Held projection+entry queued+outbox | (team, server-issued entry_generation), hold_batch:entry_id |
| ASSIGN | 두 entry/양측 찬성, 네 사람 일정 예약, Assignment+Group+Appointment+membership, Hold obligation 승계, outbox | (round, sorted team pair), unique(round,team) 양쪽 슬롯, group/appointment unique(assignment) |
| END | 미배정 entry terminal 전이, 후보 인가 폐기, 두 Hold 전액 반환·분개·projection·receipt/outbox | end:entry_id; settle:hold_id (방향 미포함) |
| DETAIL | 이미 성립한 약속의 detail revision, 4인 예약 변경(필요 시), outbox | appointment/detail_revision; expected revision |
| SETTLE | 권한 있는 취소/참석 결정과 durable intent; 정산 worker의 Hold CAS+terminal ledger/projection | settle:hold_id; source type/id/revision |

### VOTE — 후보별 투표와 확정

- 개인 vote = none(미응답)/yes/no/withdrawn(명시적 철회 이력; 현재 찬성 아님). 동일 actor의 변경은 expected revision CAS, 최초 삽입은 revision 0. 각 후보 독립. TeamVoteResolution = pending/objection_window/approved; 현재 명시 반대는 blocked 투영이며 확정 전 변경 가능. 승인 확정은 immutable, 라운드 무효화/종료와 별개. 상대 Team 개인 vote 및 타인 식별 사유는 공개하지 않는다.
- 첫 yes episode에 notice intent를 상대 본인에게 한 번 생성, (resolution_id, notice_generation, recipient) UNIQUE. intent 생성/claim/queue ack는 실제 발송 증거가 아니다. B6의 승인된 notification_basis가 qualifying dispatch fact를 서버 DB 시각으로 기록한 뒤에만 deadline = fact_at + at least 6h. 미발송/불명은 silent approval 금지; 재발송 중복으로 기한 단축 금지. PD-Q11-1/2/3/4/5는 notification_basis, round_close_policy, re_yes_policy, disclosure, reconsideration dependency로 명시. 미결정 시 해당 자동 확정/노출/재고려 분기 disabled.
- 같은 resolution lock에서 양쪽 현재 yes면 즉시 approved(발송 여부와 무관), 하나라도 no 또는 현재 yes 없음이면 무반대 확정 금지. 한 yes + 상대 반대 없음 + 유효 발송 fact + DB clock >= deadline + 승인된 round policy면 worker가 approved. 철회·재찬성이 deadline을 재사용할 수 있는지는 정책에 위임하되 이전 episode의 stale worker는 generation CAS로 거부. 구간은 반대 허용 t < deadline, 경계 t >= deadline; 만료 판단과 투표 변경은 동일 lock에서 재평가한다. t >= deadline에서 유효 silent approval predicate가 이미 충족되면 worker 지연과 무관하게 변경을 적용하기 전에 동일 TX로 resolution 확정하고 새 변경을 거부한다(도메인 rejection envelope로 commit, rollback하는 예외 금지). t < deadline에서 변경이 먼저 선형화하면 최신 vote로 타이머가 판정한다. 정책상 deadline이 도래했더라도 silent 승인 조건 불충족인 경우 자동 승인하지 않는다. 양인 명시 찬성은 열려 있는 유효 후보에서만 가능.
- round seal은 후보별 lock보다 앞선 round 배타 잠금에서 resolution을 재조회한다. 승인된 close policy에 따라 due resolution은 동일 lock/DB clock으로 확정하거나 명시적으로 처리를 대기한다. worker 실행 순서로 자격 변경 금지. 미결정 마감 정책으로 6h를 잘라 자동 승인하거나 미승인 간선을 승격하지 않는다. 배정은 양쪽 resolution approved만 소비; 후보/팀/계정 자격을 다시 검증하며 팀 찬성만으로 Group 생성 금지.

### START — 승인과 예치

- EscrowApproval은 actor 본인의 명시 승인/철회, server-issued entry generation, applied condition version, quote(amount, policy version) identity, revision을 바인딩한다. 양쪽 승인 또는 잔액 충족 자체는 차감 아님. 유효기간/무효화/철회 가능 구간/대기 만료/자동 재시도/금액은 PD-Q12-1~4/7; 변경된 terms을 승인 없이 소비하지 않는다.
- account guard(두 user, sorted, 처음부터 필요한 강도) → Team → Round/entry/approval → CreditAccount(두 account sorted UPDATE) → Hold/op/receipt. 잠금 후 팀 활성/자격/PASS/face, condition approvals, escrow approvals와 금액 정책, 현재 generation을 검증. 두 잔액을 먼저 검사. 부족이면 entry balance_wait 및 본인만 특화 사유, 타인 잔액 미공개; Hold/ledger/잔액 변경 0. 대기는 성공 응답이며 기존 키 재생은 그 당시 대기 receipt, 현재 상태는 MATCH-01/새 승인된 재시도에서 조회. 아직 hold_batch operation 미소비.
- 충족이면 two distinct accounts 각각 HOLD(-A,+H) 수행, 두 Hold 생성, entry queued/진입, 성공 receipt 및 outbox 한 commit. 중간 실패 0 효과. 동일 Team의 진행 generation은 unique; 새 Round 새 승인 및 Hold. 서로 다른 Team에서 공유 계정 예치는 L 잠금으로 직렬화하며 잔액 음수/부분 예치 불가. 잔액 대기 재시도는 승인 정책이 허용하는 주체/새 request key로만, 같은 entry에 canonical batch는 1회. 시작 이후 승인 철회는 기존 차감 취소로 취급하지 않고 미배정 취소 계약으로 분리.

### ASSIGN / END — 배정과 반환 경합

- 대상 4 distinct user 및 2 Team 사전 식별 → 4 account guard UPDATE sorted → Team/Round/entry/resolution sorted → 기존 일정 예약 소유자/행 → L(4 CreditAccount sorted, 4 Hold sorted) → operation/receipt. 새 Group/Appointment는 기존 잠금 대상이 아니며 생성 only; FK/trigger 숨은 잠금 검증 필수. 잠금 후 참가자/팀 현재 eligibility/차단/세대, 양 팀 승인, 2 entry 각각 정확히 2 live HELD 및 owner=entry/정책 snapshot, 미배정/미종결 상태를 재조회.
- 서버 승인된 예약 범위의 UTC [start,end) 네 사용자 각각 검사·삽입(이동 여유/범위/시간대 PD-Q13-3). account exclusive로 모든 예약 writer 봉인, exclusion constraint 가능하면 추가; 미확정된 예약 범위로 배정 금지. 동일 사용자 겹침이면 배정 시도 rollback(타인 일정/Group 누출 금지), 해당 Round 종료가 결정된 경우에만 END로 반환; 다른 후보 배정 가능성은 승인된 정책에 따름.
- Assignment, 양쪽 unique slot, Group(scheduled), 4 memberships, Appointment(formed, details pending 가능), reservation 4건, 4 Hold owner를 기존 entry에서 assignment/appointment obligation으로 CAS 승계(새 HOLD/차감 없음), 성공 결과/outbox 생성 한 commit. 어느 단계 실패도 모두 rollback; 기존 held는 보존. final guard clock/time policy 재검사. 배정 슬롯 경쟁자에게 새 Group 없음.
- END는 동일 entry/Team/guard 및 L 순서로 assignment와 직렬화. 배정되지 않은 entry를 실패/취소/해체 종료로 terminal 갱신하고 held 두 건을 각각 RETURN 전액(원 snapshot), terminal settlement/ledger/projection 및 후보 revoke/outbox 함께 commit; 대기 entry는 0 Hold. 배정이 먼저면 ROUND_CLOSED 또는 이미 배정됨(인가된 본인 범위), 이 경로는 반환 0. END가 먼저면 배정 불가. 반복/worker stale 요청 효과 0. 여러 entry 종료는 전체 lock set 사전 확정 또는 각각 원자 END; Team 해체 커밋부터 새 배정 차단, durable 종료 작업 누락 금지. Round complete는 모든 entry terminal(또는 assigned), 미배정 Hold 반환 완료 확인 후.
- 전이·정산의 모든 writer는 동일 guard/lock 순서. 계정 삭제 및 차단 writer는 account guard UPDATE; Group 종료 후 기존 obligation 객체와 시스템 정산 접근은 유지, 일반 사용자의 미디어 접근은 차단.

### DETAIL / SETTLE

- 절대 별도 4인 동의나 72h timeout을 재도입하지 않는다. formed_at(배정 commit), detail_state, attendance_judgment_eligible, forfeiture_eligible을 별개로 표현. 날짜·시간대/정확한 시각·장소 추천 및 확정 권한은 PD-Q13-1/2. 상세 갱신은 기대 revision, 현재 인가, interval 변경 시 4 guard + 기존 예약 교체를 동일 TX; 충돌 시 이전 detail/예약 보존. 미합의만으로 자동 파기 또는 노쇼/몰수 금지.
- 매칭 후 취소는 권한/취소 기한 정책(PD-Q12-5/6) 승인 후 DB clock으로 반환/몰수 intent 생성. 정상 참석은 RETURN, 확정 no_show는 FORFEIT; 출석/몰수 가능 predicate 미결정(PD-Q13-4)이거나 증거 부족이면 판정 보류. 경합하는 취소/참석 decision은 동일 obligation/appointment 및 Hold lock에서 monotonic obligation_revision CAS로 단 하나의 current_intent_id를 갱신한다(typed source revision 별도). Worker는 pointer/revision 일치만 소비하며 terminal 이후 새 방향 금지; correction은 별도 승인·append-only. 정산 worker는 승인된 source type/id/revision을 재조회하고 settle:hold_id 및 terminal unique를 적용한다. Group/Team 종료는 정산 취소가 아니다.
