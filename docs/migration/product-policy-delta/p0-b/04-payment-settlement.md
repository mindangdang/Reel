# P0-B 04. Cash Payment and Settlement

> 정책 근거: PP-OD-01, 02, 02-S1, 03, 03-S1, 04, 05, 17, 22.
> 실제 PG는 선택·연동하지 않는다. provider-neutral 포트와 local fake만
> 설계한다. 법률·PG 검토 완료를 가정하지 않는다.

## 1. 승인 정책 요약

- 개인당 현금 10,000원 (PP-OD-01 A). 대표 결제 없음.
- 양 팀 전원 동의 후 결제 시작, 기한 1시간 (PP-OD-02 C, 02-S1 B).
- 전원 결제 완료 이후 Meeting 확정.
- 일반 취소는 만남 6시간 전까지 전액 환불 (PP-OD-03 B).
- 만남까지 6시간 미만인 상태에서 확정된 약속은 확정 후 30분 이내
  취소 시 전액 환불, 이후 귀책 심사 (PP-OD-03-S1 B).
- 귀책 불참 개인의 방지금만 몰수 (PP-OD-04 A).
- 피해팀 분배는 EXTERNAL_REVIEW_PENDING (PP-OD-05 D).
- 파일럿 기간 별도 서비스 이용료 없음 (PP-OD-22 A).

## 2. 책임 분리

| 개념 | Entity | 책임 |
|---|---|---|
| Payment intent | payment_intent | 사용자가 결제를 시도한 기록. idempotency 단위 |
| Provider payment | provider_payment | PG가 승인한 실거래 기록. webhook/조회로 확정 |
| Commitment | payment_obligation (paid 상태) | 방지금이 확보됐다는 도메인 사실. 잔액이 아니다 |
| Refund | refund | 환불 명령과 그 실행 결과. obligation과 분리 |
| Attendance adjudication | attendance_adjudication (06 문서) | 참석·귀책 판정. 정산의 입력 |
| Settlement | settlement_case/line | 판정 결과를 금전 이동 명령으로 변환 |
| Reconciliation | provider_event_inbox + 대사 작업 | PG 기록과 내부 기록의 불일치 탐지·복구 |

기존 Credit/Hold의 제품 의미와 잔액 단위는 재사용하지 않는다.
승계하는 것은 append-only 기록, idempotency, operation receipt,
outbox 같은 불변식 패턴뿐이다 (AD-04).

금액은 서버가 도출한다. 클라이언트는 금액을 보내지 않으며,
obligation 금액은 CHECK로 10,000원에 고정한다 (INV-PP-07).
수수료가 없는 파일럿 정책(PP-OD-22)에 따라 금액 분해 항목도 만들지
않는다. PG 수수료 부담 주체는 외부 검토 항목이다 (11 문서).

## 3. 결제 흐름과 상태 기계

```text
obligation: due ──(intent 성공)──▶ paid
            due ──(기한 만료)──▶ expired (신청 종료와 함께)
            paid ──(환불 개시)──▶ refund_pending ──▶ refunded
            paid ──(판정 확정)──▶ forfeited / settled
            (면제) ──▶ waived (intent 없음)
intent: created → processing → succeeded / failed / expired / unknown
refund: requested → processing → succeeded / failed / unknown
```

### 3.1 정상 흐름

1. 동의 완료 + 임시 예약 획득 TX에서 obligation 4행을 `due`로 만들고
   payment_deadline(1시간)을 설정한다.
2. 각 사용자가 결제 화면에서 intent를 생성한다. intent 생성은
   idempotency key로 중복을 막는다.
3. PG 승인 결과는 webhook 또는 복귀 조회로 provider_payment에
   기록되고, obligation이 `paid`로 전이한다.
4. 4명 전원 `paid`가 되는 TX에서 Meeting을 확정한다 (03 §4.3).
   이 TX가 확정 시점(confirmed_at)을 기록한다. 환불 유예 계산의
   기준이다.

### 3.2 경계 조건

- **결제 기한이 만남 시작을 초과하는 경우**: payment_deadline은
  `min(동의완료+1시간, meeting starts_at)`으로 캡한다. 만남 시작
  이후의 결제 완료로 확정하는 전이는 금지한다.
  동의 완료 시점에 만남까지 남은 시간이 15분 미만이면(OD-B2 A 확정)
  결제 창을 열지 않고 신청을 종료한다.
- **30분 환불 유예가 만남 시작과 겹치는 경우**: 유예 종료는
  `min(confirmed_at+30분, starts_at)`이다. 만남 시작 이후의 취소는
  참석·노쇼 판정 경로로 처리한다.
- 두 캡 모두 서버 시간으로 판정하며 클라이언트 표시와 무관하다.

## 4. 실패 시나리오 설계

외부 PG 호출과 DB TX를 하나의 원자적 작업으로 가정하지 않는다.
모든 외부 결과는 inbox에 먼저 기록하고, 상태 전이는 멱등하게 적용한다.

| # | 시나리오 | 설계 |
|---|---|---|
| F1 | 일부만 결제하고 기한 만료 | 신청 payment_failed 종료, 임시 예약 해제, 결제 완료분 전액 refund 행 생성 후 worker 실행. 미결제자에게 불이익 없음 |
| F2 | 동일 결제 요청 재전송 | intent idempotency_key UNIQUE + receipt replay. 같은 결과 반환, 이중 승인 없음 |
| F3 | 중복 webhook | provider_event_inbox.event_id UNIQUE로 dedupe. 재수신은 no-op + 200 응답 |
| F4 | 순서 역전 webhook (취소 후 승인 등) | 이벤트를 상태 기계에 적용할 때 전이 가능 여부 검사. 불가능한 전이는 기록만 하고 대사 큐로 보냄. 최종 상태는 PG 조회로 확정 |
| F5 | PG 승인 후 로컬 DB 반영 실패 | webhook inbox가 원본. inbox 처리 worker가 재시도. 클라이언트 복귀 조회도 같은 전이를 멱등 적용 |
| F6 | 기한 만료 이후 도착한 승인 | 신청이 이미 종료됐으면 obligation을 paid로 만들지 않고 즉시 전액 refund 경로로 보냄. 확정 부활 금지 |
| F7 | 전원 결제 완료와 취소 경쟁 | 03 §5.3. application 행 잠금이 승자 결정, 패자는 환불/취소 규칙 경로 |
| F8 | 전원 결제 완료와 예약 충돌 경쟁 | 임시 예약이 이미 배타성을 보장하므로 확정 시점 충돌은 발생하지 않음. EXCLUDE 위반 시 확정 TX 중단 + 대사 경보 |
| F9 | 결제 완료 후 차단·제한·팀 해체 | Meeting·obligation 유지. 안전 취소 심사(§5.3) 또는 참석 판정으로 정산. 자동 몰수·자동 환불 없음 |
| F10 | 환불 요청 실패·결과 불명 | refund status=unknown으로 두고 PG 조회로 확정. unknown 동안 재요청 금지, 대사 worker가 해소 |
| F11 | 환불 완료 후 중복 요청 | refund idempotency + obligation 상태 검사로 no-op. 이중 환불 불가 (INV-PP-14) |
| F12 | Worker crash·lease 만료 | lease 재claim + precondition 재확인 (03 §5.6). 외부 호출은 idempotency key로 중복 방지 |
| F13 | 판정 정정 후 정산 수정 | 정산은 append-only. 정정 판정은 보상 settlement_line을 추가. 이미 지급된 금액의 회수는 자동화하지 않고 운영 심사 (기존 B5-PD-06 원칙 승계) |
| F14 | 운영 심사 중 정산 보류 | settlement_case=held 상태에서는 어떤 금전 이동도 실행하지 않음. 심사 종료 전이만 허용 |
| F15 | Provider 기록과 내부 기록 불일치 | 일일 대사 작업이 PG 거래 목록과 provider_payment를 대조. 불일치는 경보 + 수동 해소 큐. 자동 보정은 환불 방향만 허용하고 몰수 방향 자동 보정은 금지 |

## 5. 취소와 환불 규칙

### 5.1 규칙표

취소 주체는 참가자 개인이다. 2:2 구조에서 1인의 취소는 Meeting
전체를 취소한다. 취소 단위(개인 vs 팀)의 정책 확인은 11 문서에
남기되, 스키마는 개인 취소 기록 + Meeting 단위 효과로 수용한다.

| 취소 시점 | 처리 |
|---|---|
| 확정 전 (결제 대기 중) | 신청 종료, 결제분 전액 환불 |
| 확정 후, 만남 6시간 전까지 | 전액 환불 (전원) |
| 6시간 미만 확정 약속, 확정 후 30분 이내 (단 만남 시작 전) | 전액 환불 (전원) (PP-OD-03-S1) |
| 그 이후 | 귀책 심사. 심사 결과에 따라 취소자 몰수 또는 전액 환불. 상대 팀은 원칙적으로 전액 환불 |

- 환불은 원결제 수단으로의 PG 환불을 기본으로 한다. 부분 환불은
  정책에 없으므로 만들지 않는다 (PP-OD-03에서 단계별 부분 환불 미채택).
- 무료 취소 남용 방지(횟수·쿨다운)는 미결정이다 (11 문서).
  취소 이력 기록은 남겨 정책 도입 시 소급 없이 적용 가능하게 한다.

### 5.2 귀책 심사

- 심사 입력: 취소 시점, 사유 코드, 상대 팀 확인, 운영자 판단.
- 심사 중 obligation은 refund_pending이 아니라 `held` 성격의
  보류 상태로 둔다. 심사 기한 수치와 미응답 처리는 11 문서.
- 안전 사유 취소(차단·신고 연동)는 별도 심사한다 (PP-OD-17).
  안전 취소자를 귀책으로 몰수하는 자동 전이는 금지한다.

### 5.3 확정 후 차단·해체

차단·팀 해체만으로 Meeting을 자동 무효화하지 않는다 (기존 Q3 승계).
당사자는 안전 취소 심사를 요청할 수 있고, 심사 결과로 환불·몰수를
결정한다. 참석 의무와 정산 기록은 심사 종료까지 보존한다.

## 6. 정산

1. Meeting 종료 후 참석 판정(06 문서)이 확정되면 settlement_case를 연다.
2. 참석자·면책 불참자: 전액 환불 line.
3. 귀책 불참자: 몰수 line. 몰수 금액은 내부 원장에
   `forfeit_suspense` 계정으로 기록한다. 이는 회계 기록이며
   현금 보관의 법적 성격을 주장하지 않는다.
4. (P0-D 수정) 피해팀 지급 line은 외부 검토 완료와 Owner 확정
   전에는 생성 자체를 하지 않는다 (§9·01 §3.5와 단일 정본).
   지급 의무 후보는 settlement_case의 held_external_review 상태와
   판정 기록으로만 보존한다 (fail-closed).
5. 이의제기 기간 중에는 정산을 확정하지 않는다. 기간 수치는
   11 문서 Owner 확인 항목이다.
6. 판정 정정 시 보상 line을 추가한다 (F13). (P0-D) line 유일성은
   (case_id, account_id, kind, adjudication_version)으로 두어
   2회 이상 정정을 수용하고, obligation은 terminal에서 직접
   역전이하지 않고 case 재개+보상 line으로만 정정한다. 몰수는
   귀속 확정 전까지 obligation `held`(forfeit_pending 성격)로
   두고 forfeited 확정 전이는 외부 검토 전 비활성이다. case는
   외부 검토 해소 전까지 held_external_review로 열어 둔다.

GPS만으로 자동 몰수하는 전이는 존재하지 않는다. 몰수는 판정 확정
(상대 확인 일치 또는 운영 심사) 이후에만 가능하다.

## 7. 법률·PG 검토와 fail-closed 경계

다음은 법률·PG 검토가 필요한 기능이며, 검토 완료 전 활성화 조건을
충족하지 못하면 비활성으로 둔다.

| 기능 | 검토 질문 | 비활성 시 동작 |
|---|---|---|
| 방지금 보관 | 플랫폼이 현금을 보관하는 형태의 허용성, 전자금융·선불 수단 해당 여부 | 실제 PG 연동 자체를 시작하지 않음 (P8 게이트) |
| 몰수 | 몰수 약관의 유효성, 소비자 보호 | 몰수 line은 기록만, 귀속 확정 전이 비활성 |
| 피해팀 지급 | 지급의 법적 성격, 세무, 부정 수급 | 지급 line 미생성, case held_external_review 보류 (위 §6) |
| 환불 | 청약철회·환불 기한 의무 | 정책 환불 규칙은 유지하되 법정 의무가 더 강하면 그쪽 우선으로 계약에 명시 |
| PG 계약 | 계약 주체, 수수료, 정산 주기, 부분 취소 지원 | provider-neutral 포트만 구현, fake로 검증 |

검토 질문의 상세 목록은 기존 03 §6.7 OD-6-1~13을 승계하며
P0-C에서 정본 등록한다. 이 설계는 어떤 법적 결론도 내리지 않는다.

## 8. Provider-neutral 포트와 fake

```text
PaymentProviderPort
  createIntent(obligation, idempotencyKey) -> providerRef
  getPayment(providerRef) -> status, amount, approvedAt
  refund(providerPaymentId, amount, idempotencyKey) -> refundRef
  getRefund(refundRef) -> status
  getByIdempotencyKey(idempotencyKey) -> providerRef, status  (P0-D)
  verifyWebhook(headers, body) -> event (서명 검증, replay 방지)
```

- 어댑터는 외부 호출만 담당하고 도메인 상태 전이는 내부 서비스가
  소유한다.
- local fake provider는 성공·실패·지연·중복 webhook·순서 역전·
  결과 불명을 주입할 수 있어야 하며, 검증 매트릭스(10 문서)의
  fault-injection 테스트가 이를 사용한다.
- webhook 인증: 서명 검증 실패 이벤트는 inbox에 기록하지 않고
  거부한다. timestamp 허용 오차와 event_id dedupe로 replay를 막는다.

## 9. 중복 결제·면제·webhook 판정 세부

- **중복 intent 금지**: obligation당 활성 intent
  (created/processing/unknown)는 최대 1개다(부분 UNIQUE).
  다른 idempotency key로 두 번째 intent를 만들 수 없다.
  unknown intent는 PG 조회로 해소되기 전까지 새 intent 생성을 막는다.
- **중복 승인 보상 (F16)**: 이미 paid인 obligation에 두 번째
  provider_payment 승인이 도착하면, 확정 상태와 무관하게 즉시
  전액 refund 행을 생성한다. 이중 결제가 사용자에게 남지 않는다.
- **intent 생성 순서**: intent 생성 TX는 통합 lock order
  (03 §7.1)에 따라 application 행을 잠그고 payment_pending 상태와
  기한을 확인한 뒤 obligation을 잠근다. (P0-D) obligation
  status=due 검사를 의무화해 paid 이후 새 intent 생성을 차단한다.
  intent/refund는 행 생성 commit → 외부 호출 → 참조 기록의
  2단계로 수행하고, 재claim 시 재호출 전에
  getByIdempotencyKey로 결과 확정을 강제한다 (provider dedupe
  보장은 PG 선정 조건). refund는 provider_payment_id에 결속하고
  활성 환불은 provider_payment당 1개로 제한하며, obligation당
  누적 금전 유출(refund+settlement line)은 10,000원을 초과할 수
  없다 (단일 원장 게이트). 금액·통화 불일치·미지 승인도
  provider_payment 행으로 기록해 환불 의무를 자동 생성하고, 대사
  자동 환불은 확정 Meeting 연결 결제를 제외한다. webhook 확정 TX는
  guard fence·차단·제한 검사를 precondition에 포함하며, 실패 시
  확정 포기+전원 환불로 수렴한다.
- **webhook 판정 기준**: 결제 기한 준수 여부는 검증된 PG 승인
  시각(approved_at)으로 판정한다. 기한 내 승인됐으나 webhook이
  늦게 도착한 결제는 유효하다. 승인 시각을 신뢰할 수 없는
  공급자에서는 수신 시각을 쓰며, 이 차이는 PG 선정 시 확인한다.
- **금액·통화 검증**: webhook 금액·통화가 obligation과 다르면
  상태 전이를 하지 않고 대사 큐로 보낸다.
- **inbox 원본**: provider_event_inbox는 payload를 암호화 보존해
  처리 실패 시 재처리할 수 있게 한다. digest만으로는 부족하다.
- **대사 포트**: PaymentProviderPort에 거래 목록 조회
  `listTransactions(range)`를 추가한다. 공급자가 이를 지원하지
  않으면 대사 방식 자체를 PG 선정 조건으로 삼는다.
- **면제(waived) 분기**: waived obligation에는 refund·settlement
  금전 line을 만들지 않는다 (INV-PP-17). 취소·정산 알고리즘은
  waived를 금전 이동 대상에서 제외한다. 내지 않은 돈이 환불로
  지급되는 경로는 존재하지 않는다.
- **지급 상한**: 피해팀 지급은 금액·수령자가 외부 검토로 확정되기
  전에는 settlement_line 자체를 만들지 않는다. 몰수 총액을 초과하는
  지급 의무가 기록될 수 없다 (INV-PP-18).
- **환불·심사 에스컬레이션**: refund unknown이 3일을 넘기거나
  원결제 수단 환불이 불가능하면 운영자 큐로 에스컬레이션하고
  사용자에게 상태를 통지한다. 심사 기한 초과 시 자동 처분은
  OD-B11 결정 전까지 "환불 방향 기본값"을 제안으로만 둔다.
  돈이 무기한 묶이는 종착 상태는 허용하지 않는다.
- **settled와 refunded 구분**: refunded는 취소·미성립으로 인한
  반환, settled는 참석 판정 후 정산 완료를 뜻한다.
