# 제거 차단 요소

EXCLUDE로 확정하지 못하고 MODIFY 또는 UNDECIDED로 남긴 제거 대상과, 그 차단 이유다.
기계 판독 가능한 목록은 `baseline-exclude.json`의 `exclude_after_decoupling`에 있다.

## 1. 결제 분리 미입증 (RM-29~32, D-08)

A7 결론대로 전체 간선 기준 크레딧 폐쇄는 결제 객체에 도달한다. 이번 계산에서도
`table:app_private.v12_payments`는 유지 폐쇄 K 안에 있고 유지 객체로부터의 incoming이 10건이다
(`friend_commitment_before_socialing`, `friend_engagement_agreement`, `socialing_select_plan`,
환불 트리거 체인 등). VERIFIED 간선만으로는 도달하지 않지만, 호출 간선이 STATIC이라
그것이 분리 완료를 뜻하지 않는다.

- EXCLUDE 확정: `edge:pilot-payments`, `cron:dongne-pilot-payments`, `external:portone-payments`,
  `pilot_payment_*` RPC 6종, `v12_payment_maintenance()`, `v12_admit_payment(...)`,
  `client:expo:lib/pilot-payment.ts`와 그 구성요소.
- 분리 수술 후 제외: `table:app_private.v12_payments`. plan 변경 SQL의 직접 검사,
  deposit·취소·체크인 업데이트가 닿는 환불 트리거(`v12_withdraw_refund`/`v12_proposal_refund` →
  `v12_attention_on_change` → `v12_queue_refund`), `v7_checkin`의 `v7_mock_deposits` 갱신,
  공개 래퍼 체인의 레거시 분기를 2B에서 끊어야 한다. 마이그레이션 094에 크레딧 로직과
  결제 분기가 혼재해 파일 단위 삭제도 불가능하다.
- `cron:dongne-pilot-reminders`는 유지 알림(F-39/F-42/F-48)과 `deposit_due` 결제 분기가
  혼합돼 있어 MODIFY다. 결제 분기만 수술해야 한다.
- 구 환경의 진행 중 결제/환불 정산 확인과 PortOne 결제 채널 해지는 운영 확인이 선행돼야 하며,
  공유 secret 보호는 `shared-dependencies.md`를 따른다.
- RM-29 대상 중 `app/payment.tsx`, `payment-return.tsx`, `features/deposits/Payment.tsx`는
  A1 그래프 client 객체(109개)에 없어 분석 범위 V 밖이다. 이 분석이 EXCLUDE로 다룬 것은
  `lib/pilot-payment.ts`뿐이며, 나머지와 소비처(`commitment-api.ts` 등 MODIFY)의 수술은
  Phase 8 repo 삭제 단계에서 RM-29로 처리해야 한다.

## 2. 디스패처 결합 (RM-14/RM-36 레거시 스키마)

RM-14는 구세대 스키마 약 90테이블의 baseline-EXCLUDE를 전제하지만, 현재 그래프에서는
migration 테이블 222개 중 유지 폐쇄 K 밖에 있는 것은 41개(UNDECIDED 40 + EXCLUDE 1)뿐이다.
모놀리식 디스패처(`app_command`/`app_query`와 그 하위 함수들) 본문이 레거시 테이블·함수를
직접 참조하고, A1 그래프는 테이블 접근을 특정 액션 분기에 귀속하지 못한다.
따라서 도달 가능한 레거시 객체를 EXCLUDE하면 "유지 객체 → EXCLUDE 간선 0건"이 깨진다.

- 이번 분석에서 EXCLUDE한 레거시는 도달 불가임이 증명된 것뿐이다
  (`group_experience_write`, `legacy_group_invites`, lightning 클라이언트 등).
- 나머지 레거시 객체는 MODIFY(가지 정리 대상)로 분류했다. 2B에서 디스패처를 계약 단위로
  재설계하면서 액션 가지별 도달성을 다시 계산해야 EXCLUDE 범위가 넓어진다.
- socialing-era 팀매칭 라운드 로직은 D-02로 재사용 후보이므로 구세대 취급하지 않았다.

## 3. 개별 분리 차단 객체

| 객체 | 근거 | 차단 이유 |
|---|---|---|
| `table:app_private.v12_payments` | RM-31 | 유지 commitment 함수에서 도달 (위 1절) |
| `function:app_private.mock_identity_verification(uuid)` | AUTH-054 RETIRE | onboarding 디스패처 mock_identity 분기에서 도달. 분기 제거 필요 |
| `rpc:public.push_claim_receipts(integer)` | RM-33 | `edge:push-dispatch`에서 도달. APNs 발송기 재설계 시 소멸 (PUSH-050) |
| `rpc:public.push_record_receipts(jsonb)` | RM-33 | `edge:push-dispatch`에서 도달. APNs 발송기 재설계 시 소멸 (PUSH-033) |
| `table:app_private.lightning_venues` | RM-12 | RM-12는 무참조로 기록했으나 A1 그래프에서는 도달 가능. 참조 절단 또는 재검증 필요 |
| `rpc:public.guard_v16_group_push(jsonb)` | RM-10 | UNDECIDED 규칙 PUSH-026의 root이고 테스트 소비자가 존재. Owner/OD 확인 필요 |

## 4. 공식 문서 간 충돌로 보호한 객체

- `record_identity_before_pilot`, `record_face_before_pilot`: api-contracts는 RETIRE_CANDIDATE로
  판정했으나 04 RM-10/RM-24는 내부 호출자가 있는 유지 로직으로 명시한다.
  정본(04)을 우선해 EXCLUDE하지 않고 재설계(app_private 이동) 대상으로 보호했다.
  pre-pilot 본문 3개도 같은 이유로 Baseline 포함 전제다.
- `function:app_private.story_jpeg(bytea)`: RM-11이 의도적 보존 주석을 이유로 후보에서 제외했다.
  Baseline 유지 여부는 2B 판단이라 UNDECIDED로 보호했다.
- 지표 RPC 6종과 지표 뷰 3종은 RM-10/RM-13 근거로 EXCLUDE했으나, 대체 운영 지표 설계는
  OD-22/2B 결정 사항이다. 정의 추출이 필요하면 구 환경에서 가져오는 것이 전제다.

## 5. 운영 등록 UNKNOWN으로 인한 차단

- RM-15의 `content-ingest`/`verification-webhook`은 baseline EXCLUDE를 확정했지만,
  구 환경의 외부 스케줄러·웹훅 등록 상태는 UNKNOWN이다. 구 환경 종료 전 대시보드 확인이 필요하다.
- 전 공급자의 운영 상태가 CONFIGURED_VERIFIED 0건이다. cron/Vault/pg_net 활성화,
  웹훅 등록, 호스팅 상태가 확인되지 않아, 운영 경로를 전제로 한 제거는 전부 보류했다.
- `net.http_post/4` 미해결 참조 4건(photo/payment maintenance, kakao refresh, push dispatch)은
  동적 외부 호출이라 도달성 그래프 밖에 있다. 관련 객체는 보호했다.

## 6. 미결정 객체에서 EXCLUDE로 향하는 간선

비-EXCLUDE 객체에서 EXCLUDE 객체로 들어오는 간선은 전수 검사 결과 1건이다:
`client:expo:features/activities/api.ts`(UNDECIDED, F-46) →
`rpc:public.group_experience_write(text, jsonb)`(EXCLUDE, F-57).
F-46이 유지로 결정되면 이 클라이언트는 EXCLUDE된 RPC 없이 재설계돼야 하며,
그 결정 전까지는 차단 요소로 기록한다.

## 7. 미결정 정책으로 인한 차단

UNDECIDED 기능(F-29 연기, F-37/44/46/47/50/53/55/56)과 조건부 계약(C-35 FastAPI,
C-45~C-49 보조면, C-69 Kakao 교통)에 닿는 객체 1,539개는 OD-01/02/03/06/07/10/11/12/13/19/22
결정 전까지 EXCLUDE할 수 없다. C-45~C-49의 "Baseline에 싣지 않음"은 OD-06 결정 전 기본값일 뿐이라
EXCLUDE가 아니라 UNDECIDED로 분류했다.
