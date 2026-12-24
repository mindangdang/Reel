# R4 Matching 구현 Handoff

> 상태: 구현 준비 검토 문서. 제품 코드·migration·workflow 변경 없음.
> Baseline: main `35b8f6a` (PR #111 병합). R2 `LOCAL_COMPLETE` 미선언
> (PR #110 R2-F Draft 최종 클라이언트 검증 대기), R3 미구현.
> 이 문서는 기존 B2/B5 계약과 Owner Decision을 재작성하지 않고, R4 구현 입력으로
> 필요한 상태 머신·트랜잭션 계약·미확정 정책·단계 분할만 보완한다.
> 충돌 시 우선순위: Owner Decision register §14(Q-A/Q-B 승인) >
> R3 handoff §2.5/§5.2 > matching-policy-delta > B2/B5 본문.
> 구본 서술(72시간 기한, 4인 동의, entry generation 바인딩 등)은 superseded다.

## 1. Readiness 판정

**CONDITIONAL_READY (구현 입력 부분 준비, 착수·활성화 게이트 미충족)**

- 상태 머신 골격, START/ASSIGN/END 원자성, ASSIGN vs END 배타성, Hold 승계,
  canonical dedupe, journal 3층 구조는 정본으로 충분하다.
- 그러나 투표 기한 체계(PD-Q11-1~5), 배정 슬롯·예약 범위(PD-Q13-1/3),
  후보 산정(PD-04)이 미결정이라 후보 게시~배정 구간의 schema·TX를 동결할 수
  없다. 이 항목들은 R4 writer 기준 BLOCKING_NOW다(R3 primitive 한정
  BLOCKING_NOW 없음 판정과 모순되지 않는다).
- Q-C(수치·welcome grant) PENDING으로 활성화가 차단된다. Q-C 결정 전에는
  disabled seed가 유지된다. quote 발급(B5-PD-08)까지 막히면 승인→START 경로 자체에 도달할 수 없고, fixture quote 전제에서도 잔액 0이라 START는 `balance_wait`다.
  Q-D(배정 후 취소 기한)는 R5/R6로 연기됐고 R4 착수를 막지 않는다.
- 구조 결정(대표: entry generation 할당, worker 정체성, cascade fence 분리, 전체는 §5 S1~S7)은
  정책 수치가 아니라 설계 확정 사항이며 R3-A 시그니처 동결과 맞물린다(§5).
- R4 구현 착수는 R2 `LOCAL_COMPLETE` 판정 이후이며, 단계별 추가 게이트는
  §7을 따른다. R2/R3 완료, Gate GO를 선언하지 않는다.

## 2. 상태 머신 및 핵심 invariant

상태명·내부 표현은 B2 기술 제안이며 제품 정책이 아니다. 전이 의미는 승인
정책을 따른다. 미결정 분기는 `POLICY_NOT_DECIDED`로 닫는다.

### 2.1 엔티티와 상태

| 엔티티 | 상태 | 종료 상태 |
|---|---|---|
| Condition | `none → awaiting_peer → approved` (수정 시 새 불변 버전, 작성자 자동 승인, 상대 명시 승인/반려) | 없음(버전 단위). 반려 시 상태(대기 복귀/버전 폐기)는 R4-A에서 확정 |
| EscrowApproval | `none/approved/withdrawn` + **신규 필요** `invalidated`(바인딩 변경)·`consumed`(START 성공) | 없음 |
| Round | `planned → admitting → voting → sealed → complete` | `complete` |
| RoundEntry | `balance_wait → queued → voting → assigned/unassigned/withdrawn/expired` (재시작 시 entry 동일성은 S1 결정 전 잠정, §3.3) | 뒤 4종 |
| Candidate | `absent → visible → closed` | `closed` |
| 개인 Vote (후보별) | `none/yes/no/withdrawn` | 없음(확정 전 변경 가능) |
| TeamVoteResolution | `pending/objection_window/approved`, 명시 반대는 `blocked` 투영 + **신규 필요** terminal(`blocked` 확정/`expired`) | `approved`(immutable) |
| Assignment/Group/Appointment | `absent → assigned`; Group `scheduled`, Appointment `formed`(detail pending 가능) | R5/R6 |
| Hold | `HELD(entry owner) → HELD(assignment owner) → RETURNED/FORFEITED` | 뒤 2종 중 최초 1개 |

### 2.2 핵심 전이과 가드

| 전이 | 가드 | 효과 |
|---|---|---|
| 조건 작성·수정 | 활성 Team, expected base, 일정·활동·지역만 | 새 버전+작성자 승인, 구승인 제외. 라운드 중 수정은 다음 라운드 초안 |
| 조건 승인/반려 | current version 일치 | 승인만 추가, 라운드 진입 없음. 반려 전이는 정본에 없어 R4에서 신설 |
| 예치 승인/철회 (Q-A) | `(team_id, condition_version_id, quote_id)` 바인딩 | 양쪽 명시 승인, 바인딩 변경 시 자동 무효화, START 전 철회 허용, 차감·잔액 예약 없음 |
| START | 양쪽 조건/예치 승인, 양쪽 PASS+얼굴, 후보 사진 공개 ON, 자격·제한 검사, 잠금 후 두 잔액 검사 | 부족→`balance_wait`(차감 0) / 충족→2인 Hold+`queued`+receipt+outbox 한 commit |
| balance_wait 재시작 (Q-B) | 명시적 행동, 새 intent·새 key, 조건·승인·잔액 재검증 | 자동 START·자동 예치 금지. 조건 일정 경과 시 자동 종료, 양쪽 취소권 |
| 후보 게시 | 진입 봉인, 서로 다른 4인, 공유 구성원·차단·지인 차단 제외, 게시 시점 Team 활성·안전 재확인 | 후보 원자 공개, resolution 초기화, 사진 인가 근거 생성. 제외 범위는 PD-08 결정 전 `POLICY_NOT_DECIDED` |
| 투표 | 후보/세대 인가, expected revision, 미확정, DB clock | vote CAS. 양인 yes 즉시 확정, 1인 yes+qualifying dispatch 후 6h 무반대 확정, 명시 반대 시 불성립(반대 terminal 여부는 PD-Q11-5 결정 전 양쪽 분기, 결정 전 `POLICY_NOT_DECIDED`). 확정 전 변경·철회 허용, 팀 찬성≠배정 |
| seal | round 배타 잠금 후 미결 resolution 재검사 | 양방향 승인 간선만 봉인, 6h 단축 금지. 6h와 마감 선후는 PD-Q11-2 결정 전 `POLICY_NOT_DECIDED` |
| ASSIGN | 4 distinct, 양 Team 승인, entry별 live HELD 2건, 자격/안전/일정 재검사 | Assignment+예약 4건+Group+Appointment+membership+Hold 승계+outbox 한 commit |
| END | 동일 잠금 순서 직렬화, entry CAS | 미배정 terminal+Hold 전액 반환+후보 인가 폐기 한 commit. 배정 선행 시 반환 0 |
| 팀 해체 | 현재 구성원, 상대 동의 없음 | 새 시작/배정 차단, 미배정 entry END, 기존 배정·예치 의무 유지. 세부 처분은 PD-02 결정 전 `POLICY_NOT_DECIDED` |

### 2.3 진입 자격과 조건 스냅샷

- START 가드 열거(R4 계약에서 확정): 활성 2인 Team, 동일 버전 조건 양쪽
  승인, 양쪽 PASS+얼굴(서버 강제), 후보 사진 공개 ON(한쪽 OFF도 차단으로
  명시), 양쪽 예치 승인, 제한·미성년·삭제대기 거부(제한은 `balance_wait`가
  아닌 generic 거절), 조건 일정 유효성 재검증(날짜+1시간 단위, Asia/Seoul,
  지난 일정 제외), 동일 Team 진행 entry 1개.
- 스냅샷: 현재 포인터와 라운드 고정 포인터를 분리한다. 조건 버전은 불변이라
  참조로 충분하나, 팀 프로필(이름·소개·사진)은 버전 밖에 있어 후보 제시
  시점 값의 고정 방식이 필요하다. 현행 `team_condition_state` 단일 행으로는
  applied/draft 분리가 안 되므로 R4 스키마에서 분리한다.
- 재검사 시점: 후보 게시(Team 활성·안전), ASSIGN(자격/차단/세대/승인/Hold).
  라운드 중 자격·안전 상실(PASS/face 만료, 사진 OFF, 제한, 삭제, 차단)의
  entry 처분 전이는 정본에 없어 R4에서 신설한다.

### 2.4 복수 round 독립성

- 사용자당 활성 Team 최대 4개, 복수 팀 동시 매칭 허용, 라운드별 독립 예치,
  다른 라운드에 전용 금지. 승인은 잔액을 예약하지 않으므로 승인 총액이
  잔액을 넘을 수 있고 START 경합 패자는 `balance_wait`가 된다.
- 일정 중복 방지는 ASSIGN 예약에서만 강제된다. 그 전까지 동일 사용자의
  복수 entry가 후보·투표를 병행할 수 있다.
- **갭**: Round가 전역 배치인지, `queued`/`balance_wait` entry의 round 귀속
  시점, admitting 마감 후 재시작의 귀속이 정의되지 않았다. `balance_wait`를
  라운드 봉인으로 종료시키는 구 전이는 Q-B 모델(대기는 START 미성립)과
  충돌하므로 폐기한다. entry-round 귀속 방식은 §5 구조 결정으로 확정한다.
- 순차 라운드 재진입(반환 완료 전 재START, 승인 재사용, 동일 후보 재제시,
  무료 대기/유료 재탐색 F-33 결합)은 미정이다(§6 PD-04b).

### 2.5 종료 사유

정본에는 reason 열거가 없어 후보 없음/상호 찬성 실패/일정 충돌/안전 제외/
자격 상실이 `unassigned`/`expired`로 뭉개진다. R4에서 reason 열거를 신설한다
(명칭은 기술 설계): 예 `assigned / unassigned_no_candidate /
unassigned_not_mutual / unassigned_schedule_conflict / expired_schedule /
withdrawn_member / team_disbanded / eligibility_lost`. reason별 outbox·알림·
후보 인가 폐기 범위를 함께 고정한다.

### 2.6 핵심 invariant

- INV-01~04: 활성 팀 ≤4, 정확히 2인, 활성 쌍 유일, 배치 다중 선택.
- INV-05/06: 두 팀원 자격, 가입·검증·자격 상태 분리.
- INV-07/08: 동일 버전 양측 승인, 명시 시작·적용 버전 불변(예치 승인 결합).
- INV-09/10: 공유 구성원·차단 제외, 후보 사진 인가 접근.
- INV-12: Team/Group/Friendship 독립, cascade 금지.
- INV-15/16/17: 예치·정산 1회, 원장 정합·음수 방지, 현금 경로 분리.
- INV-20/21/22: 팀당 라운드 배정 1회, 개설 시 4인, 알림 목적지·컨텍스트.
- INV-25/26: 사용자 일정 중복 금지, 자동 만료 금지·일방 해체.
- INV-30~33(신설, 강제 방법 문서화 필요): 팀 찬성 성립, 예치 승인·실행
  분리와 잔액 대기, 배정 전 반환과 의무 승계, 자동 약속 성립과 상태 구분.
- INV-13/14(72h 기한, 4인 동의)는 SUPERSEDED. 잔존 서술은 구현 근거로
  쓰지 않는다.

## 3. 트랜잭션·동시성 계약

### 3.1 공통 원칙

한 상태 변경 = write RPC 한 트랜잭션, READ COMMITTED, 잠금 후 별도 SQL로
최신 상태 재조회, 외부 호출은 잠금 밖, DB clock 판정, lock upgrade 금지.

### 3.2 Lock order (통합 템플릿)

R3 §2.5 템플릿에 B2 도메인 내부 순서를 삽입한 통합 순서:

```text
session(확정 필요, §3.7)
→ advisory(primitive별 단일: hold는 inviter, spend는 pair advisory)
→ 정렬 guard UPDATE(principal 정렬, 처음부터 UPDATE)
→ invite batch→invitation→acceptance
→ Team(team_id 정렬)→Round→entry/후보/resolution
   (투표는 round 공유+resolution 배타, seal은 round 배타)
→ Group→Appointment→예약
→ 승인·도메인 행 FOR UPDATE(승인 행은 commit까지 보유)
→ credit account(account_id 정렬)→Hold(hold_id 정렬)
→ intent/settlement/usage→operation/receipt→outbox enqueue
```

- 전이별 guard 집합: START·승인·철회·취소는 해당 Team 2인, 후보 게시·ASSIGN·
  END(상대 entry 포함)는 관계 4인 전원, 투표는 자기 Team 2인+resolution 배타.
  ASSIGN이 4인 guard를 잡지 않으면 일정 예약 봉인이 깨진다. advisory 키는
  실행자가 아닌 canonical 키(team_id 기준)로 고정해 어느 팀원이 실행해도
  같은 직렬화가 성립하게 한다. 도메인 내부 순서는 B2 순서(round→entry→
  candidate→resolution, Group→Appointment→예약)를 R3 템플릿의 도메인 행
  자리에 삽입한 것이며, 해체·차단 writer도 같은 순서를 따라야 한다.
- entry를 먼저 잠그고 guard를 나중에 잡는 순서 금지. inbox 투영은 도메인
  TX에서 하지 않고 worker가 한다. settlement claim/apply는 별도 TX.
- B2/B5의 pair 행 잠금과 R3 spend의 pair advisory는 다른 객체다. 구분 표기.
- guard 정렬 키(principal)와 CreditAccount 정렬 키(account_id)가 다르므로
  단계별 키를 명시한다.
- 예약 writer 봉인은 ASSIGN·DETAIL·R6 취소 writer 전부가 guard UPDATE를
  쓸 때만 성립한다. writer 전수 목록이 R4/R5 설계 산출물이다.
- FK/trigger 숨은 잠금 검증이 필요하다.

### 3.3 START와 원자적 Hold

- 두 승인·자격 확인 → 두 잔액 선검사 → 부족 시 `balance_wait`(Hold/분개/
  잔액 변경 0, 성공 응답) / 충족 시 2인 각각 HOLD, Hold 2건, entry
  `queued`, receipt, outbox 한 commit. 부분 예치 불가.
- canonical operation `hold_batch:{entry_id}`, Hold 유일키
  `(entry_id, account_id)`, fingerprint에 team·condition version·quote·
  승인 revision 2건·참가자·금액 포함(principal 정렬 canonicalize).
- primitive는 승인 검증을 하지 않고 snapshot 일치·잔액만 재검증한다.
  승인·자격·receipt·outbox는 R4 writer 소유다.
- **구조 결정 필요**: entry generation 할당. 두 팀원이 다른 key로 동시
  START하면 각자 새 entry_id를 받아 dedupe가 무력화될 수 있다. Team 잠금
  아래 `(team_id, 진행 generation)` 단일 행 할당/조회 절차를 확정한다.
  `balance_wait` 재시작 시 entry 동일성(재사용 vs 신규+기존 terminal)도
  함께 확정한다. 승인 revision 변경 시 fingerprint 판정도 포함한다.

### 3.4 ASSIGN, END, Hold 승계

- ASSIGN 한 commit: Assignment, 양쪽 슬롯(`(round, team)` unique,
  `(round, sorted team pair)`), Group, membership 4건, Appointment,
  예약 4건(4인 각각 PD-Q13-3 결정본 범위의 UTC 구간 검사·삽입, 겹치면 전체 rollback,
  타인 일정 비노출), 4 Hold owner CAS 승계(새 차감 없음), outbox.
  방어선으로 exclusion 제약(`btree_gist` 가용성 확인 필요).
- END는 동일 순서로 직렬화. 미배정 terminal+전액 RETURN+인가 폐기 한
  commit. 배정 선행 시 END 반환 0, END 선행 시 배정 불가, 반복·stale
  효과 0. `end:{entry_id}`는 호출자 operation, 분개는 `settle:{hold_id}`.
- Hold CAS만으로 부족하다. entry 상태 CAS를 같은 TX에서 수행하고, 예약
  위반 rollback 시 obligation_revision이 변하지 않아 다른 후보 재시도가
  가능해야 한다. 승계 시 revision bump+intent clear로 구 `round_end`
  intent를 stale화한다.
- **갭**: ASSIGN 실행 시점(양팀 찬성 즉시 vs seal 후 일괄)과 일정 충돌
  패자 entry의 후속 상태, 재시도 순서·상한이 미정이다(§6 PD-04, §3.6).

### 3.5 조건 변경·해체·차단·제한 cascade

- 조건 변경: 적용 버전 불변, 예치 승인은 바인딩 변경으로 자동 무효화되나
  queued entry의 snapshot은 변하지 않는다. 대기 만료 기준이 바인딩 버전
  일정인지 수정 초안 일정인지 확정한다.
- 해체·차단: 커밋부터 새 시작/배정 차단, 기존 Group·Hold 의무 유지.
  R2 writer(`formation_team_dissolve_internal`, `safety_terminate_pair`)에
  entry fence를 확장해야 한다. **구조 결정 필요**: fence(상태 전이·인가
  폐기)는 동기, refund는 durable job으로 분리할지. 안전 이탈이 크레딧
  오류로 막히면 안 된다는 관점과, fence 없는 비동기 refund는 후보 사진
  인가 잔존 창을 만든다는 관점을 함께 판단한다.
- 제한: 신규 grant/hold/spend·지갑 조회 거부, 기존 Hold 정산은 시스템
  writer 계속. 대기 중 제한 전환은 generic 거절, 대기 종료 전이는 R4 소유.
  제한 전환 writer의 guard UPDATE 여부는 실구현 확인 항목이다.
- 후보 팀 간 차단 시 approved resolution 처분(END vs 다른 후보)은 미정이다.
- 상대 entry 처분: 한쪽 entry가 END·차단·해체·자격 상실·일정 충돌로 빠질 때
  상대 entry가 queued 복귀/함께 END+전액 반환/다른 후보 수령 중 무엇인지는
  Hold 반환 범위와 직결되는 Owner 결정 대상이다(§6.1 PD-02/PD-08 연동,
  R4-B/C 게이트).

### 3.6 Worker, lease, 장애 복구

- 공통: claim/lease TX는 business lock 없이 종료, 새 TX에서 업무 수행,
  ack는 commit 후. predicate 소진 작업은 성공한 no-op. 중복 전달은 원래
  결과 재생, stale intent는 canonical을 선점하지 않는 no-op.
- 실구현 outbox 패턴 재사용: `FOR UPDATE SKIP LOCKED` claim, fence UUID+
  lease, lease 상실 worker 무효과, commit 후 ack 실패 시 lease 만료 후
  ack-only 복구.
- 거부권 만료: notice intent는 발송 증거가 아니며 qualifying dispatch fact
  기록 후에만 deadline 개시. 미발송 시 silent 승인 금지, 재발송으로 기한
  단축 금지. `t >= deadline` predicate 충족 시 worker 지연과 무관하게
  투표 TX 안에서 먼저 확정한다. dispatch fact의 qualifying 정의와 멱등
  키는 B6 의존이다.
- **구조 결정 필요**: 배정 worker의 트리거(양쪽 approved 동기 시도 vs seal
  worker vs scanner), claim identity, poison pair 처리(시도 기록·백오프·
  상한·dead-letter). 후보 탐색 job identity·lease·게시 중복 CAS도 동일.
  대기 만료 worker의 claim 단위와 재시작/취소 경합 선형화를 확정한다.

### 3.7 멱등성·receipt·journal

3층 구조를 유지한다.

- 클라이언트 journal(Owner Decision B): unknown outcome key+digest 계정별
  보존, 자동 재실행 금지, 명시 재시도는 동일 key+동일 payload. 예치 승인
  intent와 START intent는 별도 slot. 투표·철회·취소 등 R4 신규 mutation의
  slot 설계는 R4 클라이언트 계약에서 정한다.
- 서버 receipt: scope `(principal_id, api_action, target_id,
  idempotency_key)`, payload 해시 비교, 상이 payload 422, 성공 envelope를
  같은 TX에 저장, 재생은 현재 인가 재검사 후에만. START receipt의
  target_id는 team_id로 잡고 payload에 condition version·quote·승인
  revision을 넣는 형태를 확정한다(클라이언트는 START 전 generation을 모름).
- canonical operation: receipt TTL·새 키에서도 업무 효과 1회. receipt
  miss에서도 잠금 아래 canonical을 먼저 조회하고 live 잔액·정책으로
  재평가하지 않는다.
- `balance_wait`는 receipt에 terminal로 저장하지 않는다. 같은 key 재생이
  재실행으로 흘러 Hold를 만들지 않도록 대기 행에 originating key·payload
  해시·결과 snapshot을 저장해 재생 판정을 한다.
- 실패 receipt·TTL(RTD-01/02)은 미합의이며 Gate 2 전 확정 대상이다.
  제한 전환 후 재생 거부 시 journal slot 종료 경로(reconciliation)를
  MATCH-01 상태 조회로 닫을 수 있는지 확정한다.
- R3 템플릿 첫 단계 session의 실체(무엇을 잠그는지)를 확정하거나 삭제한다.

## 4. R3/R4 계약 경계와 순환 의존성

- R3 primitive는 호출자 TX 안에서만 동작하고 도메인 검증은 R4 소유다.
  Hold의 assignment/appointment 참조는 R4 테이블 부재로 opaque UUID +
  obligation_revision CAS이며, FK 연결 전 orphan 0 검증은 R4 migration이
  떠안는다(entry 보존/삭제 정책과 Hold FK RESTRICT 충돌 포함).
- `hold_batch` fingerprint가 R4 승인 revision 형식을 포함하므로 R3-A
  시그니처 동결과 R4 승인 스키마가 사실상 동시 확정 대상이다.
- `round_end` intent의 source·decision revision과 settle 정합 검증이 R4
  entry 상태명에 결합돼 있다.
- Q-C 환영 지급 트리거는 R2/R4 writer의 grant 호출 지점이라 수치 결정이
  R4 결합 시점과 묶인다. 지갑 `own_holds` 가시성(B5-PD-10)은 R3-C/R4
  양쪽 표면에 영향을 준다.
- 승인·대기 계약 준비는 R3와 병렬 가능하나 예치 결합 활성화는
  R3-B+Q-C 이후다. 순환은 위 지점들로 한정되며, R4-A 착수 전에
  R3-A 동결본과 대조해 닫는다.

## 5. 착수 전 구조 결정 (기술 설계, 정책 변경 아님)

| # | 결정 | 마감 |
|---|---|---|
| S1 | entry generation 할당 절차, balance_wait 재시작 entry 동일성, 승인 revision fingerprint 판정 | R4-A schema 동결 전, R3-A 동결과 동시 |
| S2 | entry-round 귀속 방식(R4-A 스키마 동결 전), ASSIGN 실행 시점의 기술안(정책 함의는 Owner 확인, R4-B/C 동결 전) | 단계별 상이 |
| S3 | 배정·후보·만료 worker 트리거·claim·poison 처리 | R4-B/C 동결 전 |
| S4 | cascade fence 동기화 vs refund 비동기 분리, R2 writer 확장 지점 | R4-A 동결 전 |
| S5 | 조건 applied/draft 분리 스키마, 팀 프로필 snapshot, 종료 reason 열거 | R4-A 동결 전 |
| S6 | session 잠금 단계, 도메인 내부 잠금 순서 삽입, pair 명칭 구분 | R4-A 동결 전 |
| S7 | START receipt target·payload, 대기 행 재생 판정 저장, journal slot(R4 mutation) | R4-A/D 계약 동결 전 |

## 6. 미확정 Owner Decision 및 권장안

아래 권장안은 전부 미승인 제안이다. Q-C/Q-D는 결정 제안을 하지 않는다.

### 6.1 BLOCKING_NOW (R4 schema·TX 동결 전)

| ID | 항목 | 권장안 (미승인) | 결정 전 비활성 |
|---|---|---|---|
| PD-Q11-1 | 6h 기산 근거·알림 실패 | inbox 기록 commit 시점 기산, push 실패 무영향, 투영 실패 시 자동 확정 금지 | 무반대 자동 확정 worker |
| PD-Q11-2 | 6h vs 라운드 마감 | 반대 기한 잔존, 봉인=max(마감, 마지막 기한), 일정 전부 경과 시 종료 우선 | 봉인·배정 진입 |
| PD-Q11-3 | 철회 후 재찬성 기한 | 새 6h, 단 봉인 상한 내·반복 연장 제한 | 재찬성 경로 |
| PD-Q11-4 | 찬반 공개 범위 | 팀 내 공개, 후보 팀에는 팀 단위 결과만 | MATCH-04 개인 투표 필드 |
| PD-Q11-5 | 재고려 REVIEW_REQUIRED 존폐 | 폐지, 반대=후보 종료 | 재고려 전이 |
| Q-A-S1 | 해체·차단·제한 시 승인 처분 | Hold 성립 전 승인 소멸+대기 종료, 성립 후 의무 보존 | 정리 전이 |
| Q-A-S2 | 철회 알림·쿨다운 | 즉시 inbox 알림, 쿨다운 없음, 대기 중 철회 시 대기 종료 | 철회 알림 |
| Q-B-S1 | 대기 취소 시 승인 소멸 | 소멸, 재시작은 재승인부터 | 취소 전이의 승인 처리 |
| Q-B-S2 | 자동 종료 기준·통지 | 마지막 슬롯 시작 경과 + 종료 통지 1회 | 자동 종료 worker |
| Q-B-S4 | 대기 중 해체·차단·조건 수정 종료 | Q-A-S1과 동일 원칙 | 해당 종료 전이 |
| PD-Q13-1 | 날짜·시간대 추천·확정 | 조건 교집합 결정적 규칙으로 배정 TX 자동 확정 | 슬롯 확정·자동 성립 E2E |
| PD-Q13-3 | 예약 범위·이동시간·충돌 | 시간대 전체 `[start,end)`, 맞닿음 허용, 버퍼 없음 | 일정 예약·충돌 차단 |
| PD-04a | 목적함수·후보 수·tie-break·제한 단위 | 연결 성분 원자 배정+결정적 tie-break, 후보 상한 ≤3 검토 | 후보·배정 알고리즘 |
| PD-04b | 라운드 수명·철회·재탐색 | 조건 일정 연동 수명, 철회 전액 반환, 재탐색 비용은 Q-C와 함께 | 만료·철회 전이, 재탐색 차감 |
| PD-02 | 해체 시 라운드·투표 처리 | 해체 commit부터 차단, 라운드 종료+배정 전 반환 | 해체 시 라운드 정리 |
| PD-08 | 차단 파급·후보 제외 범위 | 관계별 가드 분리, 신고 자동 파급 없음 | 후보 생성 활성화 |
| PD-09a | PASS·얼굴 게이트 세부 | 사진 변경 시 얼굴 재확인, 유효기간은 R8과 함께 | 실자격 START (로컬 모델 가능) |
| B5-PD-08 | quote 세대·상한 | COND-07 계약에서 확정 (fixture quote 테스트만 가능) | quote 발급 활성화 |

### 6.2 PRE-ACTIVATION (구현 가능, 활성화 전 결정)

- Q-C / PD-Q12-7 / B5-PD-01·02: PENDING. 5-1 SLICE_BLOCKER. R4 예치
  결합·5-1 완료 전 결정. 결정 전 disabled seed·활성화 차단, START 상시
  `balance_wait`. 참석 보상(별도 grant)과 예치금 반환(Hold 원액 RETURN)
  구분 유지.
- Q-A-S3 잔액 비예약 고지, Q-A-S4 만료 승인 표시, Q-B-S3 부족 표시 세부,
  웹 투표 범위(OD-19, R7), PD-10/B5-PD-09·10 보존·receipt TTL(Gate 2).

### 6.3 R5/R6 연기 (R4는 자리만 확보)

- Q-D / PD-Q12-5·6 / B5-PD-03~07: DEFERRED. 전액 정산·정산 배타성
  invariant 유지, 취소 정산 writer 비활성, 취소 버튼 미노출, Hold는 참석
  정산까지 HELD. R4는 취소 전이의 자리(상태명·intent source)만 고정한다.
- PD-Q13-2 세부 시각·장소(R5), PD-Q13-4 미합의 참석 판정(R6),
  PD-03/PD-07 Group 수명(R5, 초기 4인 snapshot 구조만 R4 확정).

## 7. 단계별 구현 계획

전 단계 공통: R2 `LOCAL_COMPLETE` 판정 전 구현 착수 금지. 제품 코드·migration은
각 단계 PR 범위 안에서만, workflow 변경은 Owner 수동 적용 분리, 테스트 약화·
CI 우회 금지, `ios/` 디자인 정본 유지, 자동 병합 금지.

| 단계 | 범위 | 선행 조건 | 병합 기준 |
|---|---|---|---|
| R4-A | entry/승인/START/balance_wait schema·writer, applied/draft 분리, cascade fence, reason 열거 | R2 LOCAL_COMPLETE, R3-A 시그니처 동결 + R3-B primitive 병합(START Hold·END 반환 결합), S1/S4/S5/S6/S7, Q-A/Q-B 잔여 중 COND-04/07 해당분, B5-PD-08, PD-09a | 동시 START·대기 경합 테스트, 부분 예치 0, upgrade 직접 실행 |
| R4-B | 후보 게시·투표·veto 창·seal, worker claim | R4-A, PD-Q11-1~5, PD-04a, PD-08, S2/S3 | 6h 경계·stale generation·후보 인가 테스트 |
| R4-C | ASSIGN/END, Group/Appointment 자동 성립, 예약, Hold 승계 | R4-B, R3-B primitive, PD-Q13-1/3, PD-02 | ASSIGN vs END·일정 충돌·승계 테스트, 미배정 전액 반환 |
| R4-D | SwiftUI 매칭 표면 연동 (Muse) | R4-A~C 계약 동결, Q-A-S3/S4, Q-B-S3 표시 결정 | journal slot, 제한·empty·오류 상태, OD-17 구조 유지 |
| R4-E | 동시성·실패 주입·독립 검증 | R4-A~C | §8 행별 증거 표 PASS/NOT_RUN/이관, P0/P1 0 |

R4-B/C는 R4-A 계약 확정 후 병렬 설계가 가능하나 구현 병합은 순서대로 한다.
Q-C 결정 전에는 어느 단계도 활성화를 주장하지 않으며, 예치 결합 실사용
검증은 Q-C 이후 별도 판정이다. R4 `LOCAL_COMPLETE` 정의는 활성화·Gate GO와
분리해 R4-E에서 명시한다.

## 8. 필수 테스트 (기존 QV + 신규)

기존 QV01~QV09, QV15(거부권 경계, 양쪽 yes vs 철회, 승인 철회 vs START,
balance_wait 재시도, 복수 팀 공유 계정, ASSIGN vs END, 일정 겹침, 실패
주입, 재생·422, lease/fence·dispatch fact)는 전부 NOT_RUN이며 두 연결
barrier·양방향 순서·별도 reader 확인이 실행 기준이다.

신규 필요: 두 팀원 동시 START(다른 key), 대기 중 철회/수정/해체/차단/제한
각각 vs 재시작·취소·만료, 만료 경계, 해체·차단 vs ASSIGN/vote/publish,
approved 후 차단, 후보 publish stale·중복, 배정 worker 중복+poison pair,
복수 entry 동시 END deadlock 부재, 양쪽 신규 계정 lazy 생성, receipt TTL
후 재생+revision 판정, DETAIL vs 취소 intent, FK/trigger 숨은 잠금.

## 9. Codex 구현 프롬프트

각 프롬프트는 그대로 붙여넣을 수 있으며, 게이트를 본문에 명시한다.

### 9.1 R4-A 프롬프트

```text
Reel R4-A Matching entry·예치 승인·START·balance_wait 구현.
게이트: R2 LOCAL_COMPLETE 판정, R3-A 시그니처 동결+R3-B 병합, S1/S4/S5/S6/S7 확정, Q-A/Q-B 잔여 중 COND-04/07 해당분·B5-PD-08·PD-09a 결정 전에는 시작하지 않는다.
Baseline: 착수 시점 최신 main SHA 확인 후 기록. Branch: phase6/matching-entry-start
범위: entry/approval schema, applied/draft 조건 분리, COND-04/07 writer,
cascade fence, 종료 reason 열거, upgrade 명령. 후보·투표·배정 구현 금지.
계약: 본 handoff §2.2~2.3, §3.2~3.3, §3.5, §3.7, §5 S1/S4/S5/S6/S7 확정본.
Q-A 튜플 바인딩·자동 무효화·철회·START 재검증, Q-B 명시 재시작·새 key·
자동 START 금지. Q-C PENDING이라 disabled seed·활성화 차단 유지, 수치 seed 금지.
제약: R3 primitive는 호출자 TX 안에서만 호출, 승인·자격·receipt·outbox는
R4 소유. 테스트 삭제·assertion 약화·CI 우회 금지. workflow 변경은 분리 보고.
인수: 동시 START entry 1개·Hold 2건, 부분 예치 0, balance_wait 원장 무쓰기(대기 행 기록은 COND-04),
대기 경합 전이, upgrade 직접 실행, 기존 R1/R2/R3 회귀 통과.
보고: verdict, baseline/head, 변경 파일, 테스트 exact counts, CI, NOT_RUN, PR URL.
자동 병합 금지.
```

### 9.2 R4-B 프롬프트

```text
Reel R4-B 후보 게시·투표·veto 창·seal 구현.
게이트: R4-A 병합, PD-Q11-1~5와 PD-04a, PD-08 Owner Decision 확정, S2/S3 확정
전에는 시작하지 않는다. 미결정 분기는 POLICY_NOT_DECIDED로 닫는다.
Baseline: 착수 시점 최신 main. Branch: phase6/matching-candidate-vote
범위: candidate/resolution schema·writer, worker claim/lease, 사진 인가.
ASSIGN·Group 생성 금지.
계약: 본 handoff §2.2, §3.2, §3.6. Q11: 양인 yes 즉시, 1인 yes+dispatch
fact 후 6h 무반대, 반대 불성립, 확정 전 변경·철회, 팀 찬성≠배정.
제약: 개인 조건·정확 GPS 점수화 금지, 공유 구성원·차단 제외 서버 강제.
인수: 6h 경계(t<deadline 반대, t>=deadline 확정), stale generation 거부,
후보 인가 종료 후 접근 거부, publish 중복·stale 무효과.
보고 형식은 R4-A와 동일. 자동 병합 금지.
```

### 9.3 R4-C 프롬프트

```text
Reel R4-C ASSIGN/END·Group/Appointment 자동 성립·Hold 승계 구현.
게이트: R4-B 병합, R3-B primitive 병합, PD-Q13-1/3과 PD-02 확정, S2/S3 확정
전에는 시작하지 않는다. Q-D DEFERRED: 취소 정산 writer 비활성 유지.
Baseline: 착수 시점 최신 main. Branch: phase6/matching-assignment
범위: assignment/reservation/group/appointment schema·writer, END 반환,
배정 worker claim·poison 처리, Hold FK 연결+orphan 0 검증.
계약: 본 handoff §3.4~3.6. ASSIGN 한 commit, entry CAS+Hold 승계,
예약 PD-Q13-3 결정본 범위 4인 검사, 미배정 전액 반환, Q13 자동 성립·4인 동의 없음.
제약: 전액 정산·정산 배타성 invariant 유지, 부분 반환 구현 금지.
인수: ASSIGN vs END 양방향, 일정 충돌 rollback 후 재시도, 승계 후 END
반환 0, 중복 worker 무효과, poison pair 상한.
보고 형식은 R4-A와 동일. 자동 병합 금지.
```

### 9.4 R4-D 프롬프트 (Muse 담당, Codex 병렬 시 동일 계약)

```text
Reel R4-D SwiftUI 매칭 표면 서버 연동.
게이트: R4-A~C 계약 동결, Q-A-S3/S4·Q-B-S3 표시 결정 전에는 시작하지 않는다. Q-C 결정 전 활성화 표면
(실잔액·실예치 표시)을 출시 상태로 만들지 않는다.
범위: 승인/START/대기/후보/투표 화면 데이터 소스 교체, journal slot,
empty/오류/제한 상태. ios/ 디자인 정본 구조 유지, 신규 상태 UI는 Owner 검토 분리.
계약: 본 handoff §3.7, Q-A-S3/S4, Q-B-S3 표시 결정본. 부족 주체 비공개.
인수: unknown outcome 재시도 동일 key, 로그아웃/전환 캐시 purge와 journal
보존 대비, 제한 계정 진입점 없음.
보고 형식은 R4-A와 동일. 자동 병합 금지.
```

### 9.5 R4-E 프롬프트

```text
Reel R4-E 동시성·실패 복구·독립 검증.
게이트: R4-A~C 병합 전에는 시작하지 않는다.
범위: 본 handoff §8 전 행 실행, 행별 증거 소유권과 PASS/NOT_RUN/이관 표,
교차 writer 잠금 행렬, 실패 주입 지점 열거·실행. 제품 코드 수정은 현재
범위 P0/P1 최소 수정만, 재현 테스트 선행.
제약: mock/CI 결과를 실스택·provider·기기 증거로 주장 금지. Q-C 미결정
상태의 활성화 검증은 NOT_RUN으로 기록.
인수: 현재 범위 P0/P1 미해결 0, R4 LOCAL_COMPLETE 가능 여부 근거 판정
(활성화·Gate GO와 분리).
보고 형식은 R4-A와 동일. 자동 병합 금지.
```

## 10. 잔여 위험

- PD-Q11/Q13/PD-04 결정이 늦어지면 R4-B/C가 골격에서 멈춘다. R4-A만
  먼저 구현하면 승인·대기 표면이 실사용 없이 쌓이므로 착수 시점 판단이
  필요하다.
- Q-C가 열리기 전에는 동결·구현이 끝나도 매칭 시작 실사용이 불가능하다.
  R4 완료와 활성화를 혼동하지 않는다.
- dispatch fact(B6), receipt TTL(RTD-01/02), 보존·삭제(B9)는 Gate 2 전
  종합 대상이며 R4 단독으로 닫히지 않는다.
- stale 서술(72h, 4인 동의, entry generation 바인딩)이 B2/B5 본문에
  잔존한다. 구현자는 본 handoff §1 우선순위를 따른다.
