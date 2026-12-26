# Sprint 2 S2-E Meeting SwiftUI 핸드오프

> 기준: PR #129 `sprint2/payment-meeting` (main `0ec50ef` +
> .024) 위에 stacked. .025 백엔드 계약(PR #131
> `sprint2/meeting-lifecycle`, 핸드오프 15)과 2026-12-26
> 정렬 완료 — 백엔드 계약이 정본이며, 이 문서는 정렬된
> 클라이언트 계약이다. (구 `15-sprint2-meeting-swiftui-
> handoff.md`의 제안 계약은 폐기; 15번은 백엔드 핸드오프.)
> #129 병합 시 base를 main으로 재지정하고, 부모 브랜치는
> 자식 PR이 열려 있는 동안 삭제하지 않는다. #131 병합
> 전까지 질문/채팅/출석 RPC는 서버에 없어 화면은 일반
> 실패 상태를 보인다(가짜 성공 없음).
> `ios/`가 유일 UI 정본이며 기존 FormationScreen/
> formationCard/PlanStatusPill 디자인을 그대로 쓴다.

## 1. Owner 승인 반영 (2026-12-26)

| 승인 | 클라이언트 반영 |
|---|---|
| 지연 승인 deadline 기준 | provider `approvedAt`이 기한 내면 늦은 webhook도 유효함을 결제 화면에 명시. 판정은 서버 |
| 개인 취소 = 전체 취소 | `payment_cancel` 하나로 미팅 전체 취소. .025 outcome `cancelled_fault_held` 문구 반영 |
| 출석 −30~+30분 / 200m | 체크인 창·반경 문구와 결과(within_radius/outside_radius/inconclusive, 창 밖은 `CHECKIN_WINDOW_CLOSED` 오류) 표시. 판정은 서버 |
| 질문 삭제 quota 미복원, 답변 수정 불가 | 삭제 확인 문구, 답변 수정 UI 없음 |
| 채팅 종료 후 7일 열람 | `chatClosesAt+7일` 표시, 종료 후 전송 UI 없음 |

## 2. DTO 계약 (정렬 완료)

모든 쓰기는 journal idempotency key를 `p_idempotency_key`로
그대로 전달하고, 오류는 `{error:{code}}` envelope 또는
PT-code raise를 쓴다. 상대 개인은 accountId가 아닌 opaque
slot(`a`/`b`)으로 지목하고, 응답 ref는
`me|teammate|opponent_a|opponent_b`다. 닉네임과 채팅
개폐 시각은 `meeting_status` participants/chatOpensAt/
chatClosesAt에서만 온다.

| # | RPC | 요청 | 응답 핵심 필드 |
|---|---|---|---|
| 1 | `payment_status` (.024) | `p_application_id` | applicationStatus, reservationState, amountKrw, currency, myObligation{obligationId,status,paidAt,refundedAt}, paidCount, totalCount, paymentDeadline, confirmedAt, graceUntil, fullRefundUntil, meetingStartsAt/EndsAt(예약 없으면 부재) |
| 2 | `payment_intent_create` (.024) | `p_application_id` + key | intentId, obligationId, applicationId, provider, status, amountKrw, currency, paymentDeadline. 오류 PAYMENT_INTENT_ACTIVE / PAYMENT_DEADLINE_PASSED / PAYMENT_ALREADY_PAID |
| 3 | `payment_cancel` (.024→.025 의미 교체) | `p_application_id` + key | applicationId, applicationStatus, outcome(cancelled_full_refund/cancelled_fault_held), payment(#1) |
| 4 | `meeting_status` (.025) | `p_application_id` | status, startsAt/endsAt, chatOpensAt/chatClosesAt, chatState(scheduled/open/read_only/closed/cancelled), venue/pendingVenue, participants[{ref,nickname,attendedAt}] |
| 5 | `meeting_question_list` | `p_application_id` | questions[], quotaUsed, quotaLimit (canSend 없음 — status=confirmed+quota로 UI 게이팅, 판정은 서버) |
| 6 | `meeting_question_send` | `p_application_id, p_recipient_slot, p_body` + key | {question, quotaUsed, quotaLimit}. 오류 QUESTION_QUOTA_EXCEEDED |
| 7 | `meeting_answer_send` / `meeting_question_delete` | `p_application_id, p_question_id(, p_answer_kind='text', p_body, p_media_ref=null)` + key | {question} (삭제 시 body null tombstone). 오류 ANSWER_ALREADY_EXISTS |
| 8 | `meeting_chat_list` | `p_application_id, p_limit`(≤200, cursor 없음) | messages[](최신 페이지 오름차순), chatState. 200개 초과 과거 이력은 서버 페이징 추가 전까지 도달 불가 |
| 9 | `meeting_chat_send` | `p_application_id, p_body` + key | {message}. 오류 CHAT_NOT_OPEN |
| 10 | `meeting_attendance_status` | `p_application_id` | meetingStatus, checkinOpensAt/ClosesAt, participants[{ref,attendedAt,adjudication{status,basis,provisional}}], settlement |
| 11 | `meeting_checkin` / `meeting_attendance_confirm` | `p_latitude, p_longitude, p_accuracy_m`(정수) / `p_target_slot, p_result(attended/absent)` + key | {checkinResult: within_radius/outside_radius/inconclusive, distanceBucket, attendance} / {attendance}. 오류 CHECKIN_WINDOW_CLOSED |

question DTO: `{questionId, askerRef, recipientRef,
body|null, status(sent/answered/deleted/expired), createdAt,
answer{answerId,answerKind,body|null,mediaRef,status,
createdAt}|null}` — 당사자 전용 투영.
chat message DTO: `{messageId, senderRef, body|null,
status(sent/deleted), createdAt}`.

### 서버가 투영하지 않는 필드 (잔여)

- `myIntent`: payment_status에 없음. 결제 실패/재시도는
  obligation 상태 + PAYMENT_INTENT_ACTIVE로만 표시한다.
- `settlement`: payment_status에 없음. .025 정산 투영은
  `meeting_attendance_status.settlement`에 있다(클라이언트
  결제 화면은 아직 소비하지 않음).
- `myConfirmation`: 출석 상대 확인의 내 기록이 투영되지
  않아 버튼은 미선택으로 렌더링한다(추측 금지).
- 채팅 cursor/페이징, venue 설정·동의 UI, 호감/애프터/
  Friendship UI는 이번 슬라이스 범위 밖이다.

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
  재실행 후에는 attendance의 attendedAt이 서버 증거일
  때만 intent를 reconcile한다.
- 오류 코드 allowlist/FoundationFailure에 .025 코드
  (QUESTION_QUOTA_EXCEEDED, ANSWER_ALREADY_EXISTS,
  CHAT_NOT_OPEN, CHECKIN_WINDOW_CLOSED)를 등록했다. 미등록
  코드는 invalidResponse(unknown outcome)로 처리돼
  journal이 풀리지 않는다.
- ApplicationStatus에 .024의 `cancelled`를 추가하고,
  Application opponentMembers의 slot을 클라이언트 투영에
  보존했다(질문 수신자·출석 확인 지목용).

## 4. 잔여 질의

1. `myIntent`/`myConfirmation` 투영 추가 여부(없으면 위
   축소 표시 유지).
2. 채팅 페이징(cursor) 계약.
3. 실제 PG checkout 진입 계약(provider redirect/SDK)은
   P8 게이트 뒤 별도 슬라이스다. 현재 결제 버튼은 intent
   생성까지만 수행하고 완료를 가장하지 않는다.

## 5. 검증

- `MeetingFlowTests`: Demo 결제 진행/취소 환불, 질문
  quota·삭제 미복원, 채팅/출석, unknown-outcome journal
  유지, purge 후 stale 응답 폐기, Unconnected fail-closed,
  .024 payment wire 매핑·key 전달·오류 코드 분류,
  예약 없는 투영 디코딩, .025 question/chat/attendance
  wire 매핑(ref→slot/닉네임, p_accuracy_m 정수, cursor
  부재)과 .025 오류 코드 확정 거절 분류.
- NOT_RUN: Simulator/실기기, 실제 PG, .025 백엔드 실연동
  (CI ios-build + transport stub까지), 위치 권한 실제 흐름.
