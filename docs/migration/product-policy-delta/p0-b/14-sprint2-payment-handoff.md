# Sprint 2 S2-A Payment Foundation 핸드오프 (.024)

> 기준: main `0ec50ef`, migration `.001`~`.023` 무수정,
> forward migration `.024_sprint2_payment_foundation.sql`만 추가.
> 실제 PG 연동·피해팀 지급 활성화는 법률·PG 검토와 별도 승인
> 전까지 금지(AGENTS.md, P8 게이트). 스키마가 허용하는 provider
> 코드는 `fake`뿐이다.
>
> 후속: Owner 결정 7건(2026-12-26, 레지스트리 §0.4)으로
> §4의 지연 승인·취소 귀책 fail-closed 처분은 `.025`
> (S2-C/D, [15 문서](15-sprint2-meeting-handoff.md))에서
> 전액 환불/개인 귀책 held로 교체됐다. 이 문서는 `.024`
> 시점 기록으로 보존한다.

## 1. 확정 정책의 구현 위치

| 정책 | 구현 |
|---|---|
| 개인당 10,000원, 서버 결정 (PP-OD-01) | 모든 금전 행 `amount_krw = 10000` CHECK, 클라이언트 금액 파라미터 없음 |
| deadline = min(획득+1h, 시작), 최소 15분 (Sprint 1 결정 4) | .021 예약 행이 강제, obligation이 그 deadline을 복사 |
| 전원 결제 전 미확정 (PP-OD-15/17) | `payment_maybe_confirm`: 4개 obligation 전부 paid/waived일 때만 application `confirmed` + 예약/참가 행 승격, `confirmed_at` 기록 |
| 시작 6h 전 전액 환불 (PP-OD-03) | `payment_cancel`: `now < starts_at - 6h`이면 전원 환불 의무 생성 + `cancelled` |
| grace = min(확정+30m, 시작) (PP-OD-03-S1, OD-B1) | 확정 시점에 시작까지 6h 미만이었으면 grace 이내 취소 전액 환불 |
| 활성 intent 1개, event 중복 방지 (04 §9) | obligation당 활성 intent 부분 UNIQUE, `provider_event_inbox` (provider,event_id) UNIQUE |
| 확정 전 종료 시 결제분 전액 환불 (04 §5.1) | 예약 해제 disposition: paid→환불 의무, due→expired |

## 2. 스키마 (.024)

- `payment_obligation`: 예약×개인, due/paid/refund_pending/
  refunded/held/expired/waived. 예약 획득 TX에서 4행 생성,
  .024 이전 tentative 예약은 마이그레이션에서 backfill.
- `payment_intent`: idempotency key UNIQUE(개인 단위), 활성
  (created/processing/unknown) obligation당 1개. unknown은
  provider 조회로 해소되기 전까지 새 intent를 막는다.
- `provider_payment`: 승인 기록. 적용 불가(불일치·지연·중복)도
  행으로 남겨 환불/대사의 근거가 된다.
- `provider_event_inbox`: 원본 payload + digest, 상태
  received/processed/ignored/reconciliation_required.
  서명 검증은 어댑터 책임이며 미검증 이벤트는 들어오지 않는다.
- `payment_refund`: 환불 의무. provider_payment당 활성 1개,
  성공 1개까지만(이중 환불 불가). 실패 행은 워커 claim이
  새 행으로 재개한다.
- `settlement_case`/`settlement_line`: S2-A는 held 케이스만
  연다. line kind는 refund/forfeit_record뿐 — 피해자 지급
  kind 자체가 없어 외부 검토 전 생성 불가(fail-closed).
- `reconciliation_case`: 자동 금전 이동으로 해소하면 안 되는
  불일치 큐. dedupe_key로 멱등.
- application 상태 `confirmed`/`cancelled` 추가. `confirmed`는
  `application_is_active`가 아니므로 Plan 변경·차단·해체
  캐스케이드가 확정 미팅과 obligation을 해체하지 못한다(F9).

## 3. RPC

인증(authenticated):
- `payment_status(applicationId)`: 내 obligation, paidCount/
  totalCount, deadline, confirmedAt, graceUntil,
  fullRefundUntil. 상대 obligation id는 노출하지 않는다.
- `payment_intent_create(applicationId, idempotencyKey)`:
  receipt replay, 활성 intent 충돌 `PAYMENT_INTENT_ACTIVE`,
  기한 경과 `PAYMENT_DEADLINE_PASSED`, 기결제
  `PAYMENT_ALREADY_PAID`.
- `payment_cancel(applicationId, idempotencyKey)`: 결과
  `cancelled_full_refund` 또는 `held_external_review`.

서비스 롤 전용:
- `payment_provider_event_ingest(provider, eventId, eventType,
  payload)`: `payment.approved|failed|unknown`,
  `refund.succeeded|failed|unknown`. 기한 준수는 provider
  `approvedAt`으로 판정한다(기한 내 승인·늦은 webhook은 유효).
- `payment_refund_claim(limit, workerId, leaseSeconds)`:
  lease claim(SKIP LOCKED), 실패 환불 재개 포함.
- `payment_reconciliation_open(limit)`: 열린 대사 케이스.

TS: `payment-provider.ts`(포트 + fake, fault injection),
`payment-refund-worker.ts`(claim→refund→ingest 드라이버,
재claim 시 같은 idempotency key로 이중 환불 방지).

## 4. fail-closed로 차단된 미확정 항목 (임의 확정 금지)

1. **지연 승인 처분** (Sprint 1 결정 4 미해결): deadline 이후
   승인됐거나 종료 후 도착한 승인은 obligation을 paid로 만들지
   않고, 확정을 부활시키지 않고, 자동 환불도 하지 않는다.
   `provider_payment` held + `late_approval_disposition_pending`
   대사 케이스로 보존한다. Owner 결정 후 처분 경로를 전진
   마이그레이션으로 연다.
2. **취소 귀책** (04 §5.2, OD-B11): 전액 환불 창 밖 확정 미팅
   취소는 미팅을 확정 상태로 유지하고 obligation을 held,
   settlement_case를 `held_external_review`로 연다. 몰수·환불
   자동 전이는 없다.
3. **피해자 지급** (PP-OD-05): settlement_line에 지급 kind가
   없고 몰수 확정 전이도 없다. 법률·PG 검토 전 활성화 금지.
4. 금액·통화 불일치, 미지 intent 승인, 시작 후 확정 시도,
   refund unknown은 대사 케이스로만 간다.

## 5. 검증

- `tests/payment-db.mjs` (local.sh test, hardening 뒤):
  obligation 생성, intent 멱등/활성 1개, 전원 결제 확정,
  중복 webhook/중복 승인 환불, 6h·grace 전액 환불, 창 밖
  held, 만료 환불, 지연 승인 held, 금액 불일치, 권한.
- `tests/payment-provider.test.mjs`: fake 포트 계약과 환불
  워커 결과 집계.
- `local.sh upgrade-sprint2-payment`: .023→최신 전진 업그레이드.
- 미검증: 실제 PG, Supabase 호스팅 환경, SwiftUI 결제 화면,
  참석 판정·질문·채팅·애프터(후속 Sprint 2 슬라이스).
