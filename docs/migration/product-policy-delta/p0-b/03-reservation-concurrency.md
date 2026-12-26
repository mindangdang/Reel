# P0-B 03. Reservation and Concurrency

> 정책 근거: PP-OD-07, 15, 02, 02-S1, 12-S1, 17.
> 기존 `[start,end)` 예약 의미와 lock ordering 패턴의 코드 근거는
> [09-foundation-reuse-migration.md](09-foundation-reuse-migration.md).

## 1. 보장할 불변식

| ID | 불변식 |
|---|---|
| INV-PP-03 | 동일 사용자의 겹치는 tentative/confirmed 예약은 최대 1개 구간 집합만 존재한다 |
| INV-PP-04 | 동일 application에 Meeting은 최대 1개다 |
| INV-PP-11 | 오래된 plan_version·terms_digest로는 동의 완료·확정할 수 없다 |
| INV-PP-12 | 차단·제한 이후에는 새 확정(confirmed)이 생기지 않는다 |
| INV-PP-02 | 팀당 동시 공개 Plan ≤3 (사용자당 활성 Team ≤4는 INV-PP-01) |
| INV-PP-13 | 결제 완료와 취소가 경합해도 Meeting은 최대 1회만 확정되고, 확정되지 않은 결제분은 환불 경로에 들어간다 |

## 2. 임시 예약과 최종 예약

- **임시 예약(tentative)**: 전원 동의 완료 시점에 4명 전원에 대해
  원자적으로 획득한다. 유효 기간은 결제 기한(1시간)과 같다.
  목적은 결제 대기 중 같은 시간대의 다른 확정을 막아, 돈을 낸 뒤
  충돌로 환불받는 상황을 원천 차단하는 것이다.
- **최종 예약(confirmed)**: 전원 결제 완료 TX에서 tentative 행의
  status를 승격한다. 새 행을 만들지 않아 구간 동일성이 유지된다.
- **해제(released)**: 결제 실패·만료·취소·무효화 시 전이한다.
  행은 삭제하지 않는다.

임시 예약이 필요한 이유와 대안 기각 근거는 AD-03
([00 §3](00-design-overview.md))에 기록했다. 임시 예약은 신청 단계가
아니라 동의 완료 단계에서만 잡으므로 복수 신청(PP-OD-07)을 막지 않는다.

DB 강제:

```sql
-- 설계 예시 (migration 아님)
EXCLUDE USING gist (
  account_id WITH =,
  during WITH &&
) WHERE (status IN ('tentative','confirmed'))
```

`during`은 `tstzrange(starts_at, ends_at, '[)')`다. 인접 구간
`[10,11)`과 `[11,12)`는 겹치지 않으며 이동 시간 버퍼는 두지 않는다
(기존 PD-Q13-3의 인접 허용 원칙 승계).

## 3. 동의 완료와 예약 충돌의 처리

전원 동의가 완료됐으나 임시 예약 획득에 실패한 application은
`consent_complete` 대기 상태에 머문다.

- 결제 기한은 시작되지 않는다. 돈을 먼저 받지 않는다.
- 충돌 상대 예약이 해제되면 worker가 대기 application을
  consent_complete 도달 순서(FIFO)로 재시도한다.
- 대기 중 만남 시작이 임박해 결제 창을 열 수 없게 되면 expired로
  종료하고 결과만 통지한다.
- 대기 상태의 상대 투영은 "동의 진행 중"과 구분하지 않는다.
  예약 충돌 사실과 충돌 상대는 공개하지 않는다.

승자/패자 결과: 먼저 임시 예약을 획득한 application이 결제 기회를
갖고, 패자는 대기 또는 만료다. 패자의 동의 행은 보존되지만
terms_digest가 바뀌면 재동의가 필요하다.

## 4. 잠금 순서와 격리 수준

### 4.1 Canonical lock order

모든 쓰기 TX는 아래 순서로만 행 잠금(`FOR UPDATE`)을 획득한다.
같은 계층 안에서는 PK 오름차순으로 잠근다.

```text
1. safety fence (block/restriction 관련 account 행, account_id 순)
2. team 행 (team_id 순)
3. plan 행 (plan_id 순)
4. application 행
5. meeting 행
6. participant_reservation 행 (account_id 순)
7. payment_obligation 행 (account_id 순)
8. settlement_case 행
9. question_quota / chat_room / group 행
10. outbox 삽입 (잠금 없음, append)
```

- 순서를 건너뛰는 것은 허용되나 역행은 금지한다.
- 기존 Foundation guard/lock 패턴과의 정합은 09 문서에서 대조했다.
  신규 writer(결제·정산)는 이 순서의 7–8 계층에 편입한다 (PP-TD-01 S6).
- 잠금 대기 timeout을 설정하고, timeout 시 재시도 가능한 오류로
  반환한다. 클라이언트 journal이 같은 idempotency key로 재시도한다.

### 4.2 Isolation level

- 기본 READ COMMITTED + 명시적 행 잠금 + UNIQUE/EXCLUDE 제약.
- 근거: 불변식의 최종 방어선이 제약이므로, 잠금 순서가 지켜지는 한
  직렬화 실패 없이 안전하다. SERIALIZABLE 전면 적용은 재시도 폭증과
  worker 처리량 저하를 부른다.
- 예외: 정산 확정(settlement finalization)은 판정 version CAS와
  case 행 잠금으로 직렬화하며, 필요 시 해당 TX만 SERIALIZABLE로
  올릴 수 있게 계약에 명시한다.

### 4.3 Transaction boundary

| TX | 포함 범위 | 포함하지 않는 것 |
|---|---|---|
| 신청 생성 | application + 신청자 동의 + receipt + outbox | 알림 발송(push) |
| 개인 동의 | consent 행 + 상태 전이 + (4명 도달 시) 임시 예약 시도 + obligation 생성 + outbox | PG 호출 |
| 결제 완료 반영 | provider_payment 기록 + obligation 전이 + (전원 완료 시) Meeting/Group/chat 생성 + 예약 승격 + outbox | webhook 응답 이후 작업 |
| 취소 | 상태 전이 + 예약 해제 + refund 행 생성 + outbox | 실제 환불 PG 호출 (worker) |
| 만료 worker | 상태 전이 + 예약 해제 + refund 행 + outbox | push 발송 |

외부 호출(PG, push, SMS)은 TX 안에 넣지 않는다. outbox가 TX 커밋과
원자적으로 기록되고 worker가 비동기로 실행한다.

## 5. 대표 경쟁 조건 interleaving

### 5.1 동시 공개 Plan 상한 (INV-PP-02)

```text
T1 publish(plan A): team 행 잠금 → 공개 수 2 확인 → published → 커밋
T2 publish(plan B): team 행 잠금 대기 → 공개 수 3 확인 → 거부(PLAN_LIMIT)
```
team 행 잠금이 직렬화하므로 상한 위반이 불가능하다.

### 5.2 두 신청의 동의 완료 경합 (INV-PP-03)

```text
App X, App Y 모두 사용자 U 포함, 시간 겹침
T1 X 동의 완료: 예약 4행 삽입 성공 → payment_pending
T2 Y 동의 완료: 예약 삽입 시 EXCLUDE 위반 → consent_complete 대기
```
EXCLUDE 제약이 최종 방어선이다. T2는 오류를 사용자 실패로 노출하지
않고 대기 상태로 전이한다.

### 5.3 전원 결제 완료와 취소 경합 (INV-PP-13)

```text
T1 결제 완료 반영: application 행 잠금 → 전원 paid 확인 → confirmed
T2 취소: application 행 잠금 대기 → confirmed 확인 → 취소 규칙 경로
   (확정 후 취소로 처리, 04 §5 환불 규칙 적용)
역순이면 T2가 먼저 withdrawn, T1은 상태 확인 후 확정 포기 +
결제분 refund 행 생성
```
application 행 잠금이 승자를 결정하고, 패자는 정의된 보상 경로로 간다.
Meeting 중복 생성은 application_id UNIQUE가 막는다.

### 5.4 차단과 확정 경합 (INV-PP-12)

```text
T1 차단: safety fence 잠금 → block 삽입 → 진행 신청 invalidated 표시
T2 동의 완료: fence 확인 단계에서 block 발견 → 확정 경로 진입 거부
```
모든 확정 경로 TX는 시작 시 safety fence를 확인한다. 차단 TX와
확정 TX 중 먼저 fence를 잡은 쪽이 이기며, 확정 이후 차단이면
안전 취소 심사 경로(04 §5.3)로 처리한다. "차단 이후 신규 확정"은
어느 순서에서도 생기지 않는다.

### 5.5 오래된 snapshot으로 확정 시도 (INV-PP-11)

Plan 수정으로 terms_digest가 바뀐 뒤 구 digest 동의가 4명에 도달해도,
동의 완료 TX가 현재 digest와 대조해 불일치 시 재동의 요구 상태로
되돌린다. version CAS(`plan.current_version_id`)가 경합 중 변경을
감지한다.

### 5.6 Worker 재시도와 stale lease

- worker는 outbox/만료 대상 행을 lease(`lease_until`, `lease_owner`)로
  claim한다. lease 만료 후 다른 worker가 재claim할 수 있다.
- 모든 worker 전이는 상태 precondition을 다시 확인한다
  (예: 이미 confirmed인 application을 만료시키지 않음).
  stale lease를 가진 worker가 늦게 실행해도 precondition 실패로
  no-op이 된다.
- 외부 작업(환불 PG 호출)은 idempotency key로 중복 실행을 막는다
  (04 §4).

## 6. Safety fence

차단·제한·탈퇴 같은 안전 사건은 진행 중 전이를 무효화해야 한다.
기존 S4 cascade fence 패턴을 승계해, 안전 사건마다 account의
`fence_version`을 증가시키고, 확정 경로 TX는 읽은 fence_version이
TX 종료 시점에도 유효한지 잠금 하에 확인한다. fence가 바뀐 TX는
중단하고 재평가한다. 이로써 "차단 직전 스냅샷으로 확정"이 불가능하다.

## 7. 기존 Foundation 순서와의 통합과 예약 세부

### 7.1 통합 lock order

기존 Foundation 순서(live actor session → inviter advisory →
정렬된 account guard set → capability 재검증 → domain rows →
receipt/outbox/inbox)와 신규 순서를 하나로 통합한다.

```text
0. live actor session (FOR SHARE), advisory lock (쌍 연산은 id 순)
1. account_guard 행 집합 (관련 계정 전원, account_id 순 FOR UPDATE)
   - safety fence는 guard 행과 분리된 account_fence 행의
     fence_version이다 (P0-D: epoch 재사용 금지. guard 행 컬럼으로
     두면 guard FOR SHARE + advisory lock 순서의 profile writer와
     trigger UPDATE가 교착한다 — B-1 CI에서 실증).
2. capability 재검증
3. team → plan/plan_version → application/application_consent →
   meeting → participant_reservation → payment_obligation →
   payment_intent/provider_payment/refund → settlement_case →
   settlement_line (P0-D: 누락 Entity 계층 배정)
4. question_quota → question → chat_room → group/group_member/
   group_retention_vote → reunion_proposal/reunion_consent →
   interest → after_request → friendship → attendance_evidence/
   adjudication → block/report → profile_photo/verification
5. receipt / operation / outbox / inbox (마지막)
```

차단 TX와 동의 완료 TX는 모두 1단계에서 관련 계정 guard 행을
같은 순서로 잠그므로 교착과 fence 우회가 생기지 않는다.
계약 카탈로그(08 §2)의 TX·lock 열은 이 순서를 따른다.

### 7.2 EXCLUDE 위반과 TX 분할

동의 행 삽입과 예약 삽입을 한 TX에 넣으면 EXCLUDE 위반 시 동의까지
롤백된다. 따라서 동의 완료 TX는 savepoint를 사용한다: consent 행과
상태 전이를 먼저 확정하고, 예약 삽입은 savepoint 안에서 시도한다.
위반 시 savepoint만 롤백하고 application을 consent_complete 대기로
전이한 뒤 커밋한다. 동의 행 보존이 보장된다.

### 7.3 FIFO와 만료 처리

- barging 방지: 예약 획득 TX는 자기보다 먼저 consent_complete에
  도달한 겹치는 대기 application이 있으면 획득을 시도하지 않고
  대기한다. 도달 순서는 consent_complete_at으로 판정한다.
  (P0-D 수정) "겹치는"은 계정 집합이 교차하고 시간 구간이 겹치는
  경우로 정의한다. 미커밋 대기 TX가 보이지 않아 순서가 역전되는
  race를 막기 위해, 동의 완료 TX는 관련 4계정 guard를 잠근 상태에서
  순서 토큰(consent_complete_at, application_id)을 확정하고, 획득
  TX도 같은 guard 잠금 하에서 대기 집합을 판정한다. 엄격 FIFO와
  슬롯 활용의 균형 수준은 Owner 확인 항목으로 남긴다.
- 대기 상한: consent_complete 대기는
  `min(consent_complete_at + 대기 상한, meeting_starts_at - 최소
  리드타임)`까지만 유지하고 이후 expired로 종료한다.
  대기 상한 수치는 OD-B23과 함께 확정한다.
- 만료된 tentative 해제: (P0-D 수정, 구 기회적 해제 폐기) 타 신청의
  예약 행만 released로 바꾸는 기회적 해제는 금지한다. 만료 전이는
  신청 단위 TX(신청 종료+예약 해제+환불 행 생성의 원자화)로만
  수행한다. 획득 경로가 만료 tentative와 충돌하면 대기로 전이하고,
  승격 worker가 만료 전이를 먼저 수행한 뒤 재시도를 구동한다.
  worker 지연 상한은 운영 지표로 관리한다.
- confirmed 예약은 Meeting 종료·취소 시 released로 전이한다.
  종료된 Meeting의 구간은 새 예약과 겹쳐도 무방하다.
- (P0-D) 예약 4행 삽입 순서는 account_id 오름차순으로 고정한다.
  EXCLUDE 위반(23P01)만 대기로 전이하고, 교착(40P01)·lock
  timeout(55P03)은 전체 TX 재시도로 분류한다. `during`에는
  NOT NULL·`NOT isempty(during)`·하한<상한 CHECK를 둔다.
- (P0-D) btree_gist fallback(guard 잠금+구간 검사)을 채택하는 경우,
  예약 writer 전원(동의 완료·승격 worker·재만남·일정 변경)이 관련
  계정 guard를 account_id 순으로 잠근 뒤 구간 검사를 수행하는
  프로토콜을 계약으로 확정해야 하며, 그 확정이 OD-B25 해소의
  대체 조건이 된다. Supabase 실환경 확장 가용성·권한은
  NOT_VERIFIED이며 P1/P2 스파이크로 앞당겨 확인한다.
