# Sprint 2 S2-E Meeting SwiftUI 핸드오프

> 기준: PR #129 `sprint2/payment-meeting` (main `0ec50ef` +
> .024). 이 PR은 #129 위에 쌓인다 — 결제 RPC/DTO가 #129에만
> 있어 main 기준이면 계약 없는 호출이 되기 때문이다.
> #129 병합 시 base를 main으로 재지정하고, 부모 브랜치는
> 자식 PR이 열려 있는 동안 삭제하지 않는다.
> `ios/`가 유일 UI 정본이며 기존 FormationScreen/
> formationCard/PlanStatusPill 디자인을 그대로 쓴다.

## 1. Owner 승인 반영 (2026-12-26)

| 승인 | 클라이언트 반영 |
|---|---|
| 지연 승인 deadline 기준 | provider `approvedAt`이 기한 내면 늦은 webhook도 유효함을 결제 화면에 명시. 판정은 서버 |
| 개인 취소 = 전체 취소 | `payment_cancel` 하나로 미팅 전체 취소. 확인 문구에 명시 |
| 출석 −30~+30분 / 200m | 체크인 창·반경 문구와 결과 코드(too_far/outside_window/inconclusive) 표시. 판정은 서버 |
| 질문 삭제 quota 미복원, 답변 수정 불가 | 삭제 확인 문구, 답변 수정 UI 없음 |
| 채팅 종료 후 7일 열람 | `readUntil` 표시, 종료 후 전송 UI 없음 |

## 2. DTO 계약 10건

확정 = .024 구현과 대조 완료. 제안 = .025 병렬 진행 중이라
P0-B 05/06/08(PP-C-13~18) 기준으로 클라이언트가 먼저
구현한 형태이며, .025 확정 시 이 표와 어댑터를 맞춘다.
모든 쓰기는 journal idempotency key를 `p_idempotency_key`로
그대로 전달하고, 오류는 `{error:{code}}` envelope 또는
PT-code raise를 쓴다. 상대 개인은 accountId가 아닌 opaque
slot(`a`/`b`)으로만 지목한다.

| # | RPC | 상태 | 요청 | 응답 핵심 필드 |
|---|---|---|---|---|
| 1 | `payment_status` | 확정 .024 | `p_application_id` | applicationStatus, reservationState, amountKrw, currency, myObligation{obligationId,status,paidAt,refundedAt}, paidCount, totalCount, paymentDeadline, confirmedAt, graceUntil, fullRefundUntil, meetingStartsAt/EndsAt(예약 없으면 부재) |
| 2 | `payment_intent_create` | 확정 .024 | `p_application_id` + key | intentId, obligationId, applicationId, provider, status, amountKrw, currency, paymentDeadline. 오류 PAYMENT_INTENT_ACTIVE / PAYMENT_DEADLINE_PASSED / PAYMENT_ALREADY_PAID |
| 3 | `payment_cancel` | 확정 .024 | `p_application_id` + key | applicationId, applicationStatus, outcome(cancelled_full_refund/held_external_review), payment(#1) |
| 4 | `question_list` | 제안 .025 | `p_application_id` | questions[], quotaUsed, quotaLimit, canSend |
| 5 | `question_send` | 제안 .025 | `p_application_id, p_recipient_slot, p_body` + key | question DTO. 오류 후보 QUESTION_QUOTA_EXCEEDED |
| 6 | `question_answer` / `question_delete` | 제안 .025 | `p_application_id, p_question_id(, p_body)` + key | question DTO (삭제 시 body null tombstone) |
| 7 | `chat_list` | 제안 .025 | `p_application_id, p_cursor, p_limit` | messages[], opensAt, closesAt, readUntil, canSend, canRead, nextCursor |
| 8 | `chat_send` | 제안 .025 | `p_application_id, p_body` + key | message DTO. 오류 후보 CHAT_CLOSED |
| 9 | `attendance_status` | 제안 .025 | `p_application_id` | myState, myCheckedInAt, checkInOpensAt/ClosesAt, canCheckIn, counterparts[{slot,nickname,state,myConfirmation}] |
| 10 | `attendance_checkin` / `attendance_confirm_counterpart` | 제안 .025 | 좌표(일시 처리) / `p_slot, p_attended` + key | checkin {result: accepted/inconclusive/outside_window/too_far, checkedInAt} / #9 DTO. 오류 후보 ATTENDANCE_WINDOW_CLOSED |

question DTO: `{questionId, isMine, counterpartNickname,
counterpartSlot, body|null, state, answer{answerId,body|null,
createdAt,deleted}|null, createdAt}` — 당사자 전용 투영.
chat message DTO: `{messageId, isMine, senderNickname,
body|null, createdAt, deleted}`.

### 제안 필드 (있으면 디코딩, 없으면 무시)

- #1 `myIntent{status, failureCode}`: 결제 실패/재시도와
  unknown을 "아직 시작 안 함"과 구분하기 위해 필요.
  .024에는 없어 현재는 obligation 상태 +
  PAYMENT_INTENT_ACTIVE만으로 표시한다.
- #1 `settlement{status, reasonCode}`: 환불/정산 화면용.
  .024는 obligation status(held/refund_pending/refunded)만
  노출한다.

## 3. 클라이언트 규율

- mutation journal/account isolation/stale 방어는
  PlanFlowStore와 동일: 공유 `FormationMutationRunner`,
  계정 네임스페이스 journal(로그아웃에도 보존, 자동 재실행
  없음), 세션 generation + 리소스 sequence로 stale 응답
  폐기, purge 시 Meeting 상태 전체 폐기.
- Release fake 성공 금지: 서버 세션 경로는
  `ServerMeetingService`, 세션 없는 경로는
  `UnconnectedMeetingService`(항상 실패), Demo fixture는
  `#if DEBUG || REEL_DEMO` 전용이다. intent 생성 성공을
  결제 완료로 표시하지 않는다.
- 체크인 좌표는 1회 전송용이며 클라이언트에 저장하지
  않는다. unknown-outcome 재시도는 같은 세션에서 캡처한
  좌표를 재사용해 journal payload를 동일하게 유지하고,
  재실행 후에는 attendance_status의 myCheckedInAt이 서버
  증거일 때만 intent를 reconcile한다.
- `PAYMENT_*` 오류 코드를 FoundationAPIClient allowlist와
  FormationFailure에 등록했다. 등록 전에는 미지 코드가
  invalidResponse(unknown outcome)로 처리돼 journal이
  풀리지 않았다.
- ApplicationStatus에 .024의 `cancelled`를 추가하고,
  Application opponentMembers의 slot을 클라이언트 투영에
  보존했다(질문 수신자·출석 확인 지목용).

## 4. 계약 질의 (.025 확정 필요)

1. question/chat/attendance RPC 이름과 파라미터 이름이
   위 표와 같은가. 다르면 어댑터만 교체하면 된다.
2. `myIntent`/`settlement`를 payment_status에 추가할 수
   있는가. 없으면 결제 실패 표시는 obligation due +
   재시도 가능으로 축소된다.
3. 질문 수신자·출석 확인의 slot 지목이 서버 계약과
   맞는가 (application_safety_*의 slot 패턴 승계 가정).
4. chat cursor 방향(과거 페이지)과 limit 상한.
5. 체크인 venue 좌표가 미설정일 때 result 코드
   (inconclusive 가정)와 정확도 기준.
6. 실제 PG checkout 진입 계약(provider redirect/SDK)은
   P8 게이트 뒤 별도 슬라이스다. 현재 결제 버튼은 intent
   생성까지만 수행하고 완료를 가장하지 않는다.

## 5. 검증

- `MeetingFlowTests`: Demo 결제 진행/취소 환불, 질문
  quota·삭제 미복원, 채팅/출석, unknown-outcome journal
  유지, purge 후 stale 응답 폐기, Unconnected fail-closed,
  .024 payment wire 매핑·key 전달·오류 코드 분류,
  예약 없는 투영 디코딩.
- NOT_RUN: Simulator/실기기, 실제 PG, .025 백엔드 연동,
  위치 권한 실제 흐름.
