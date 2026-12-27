# Sprint 3.5 재만남 결제 및 Meeting 계약

기준은 main #140, Foundation .001~.031이다. Codex가 .032 인가·cascade,
.033 Worker, .034 재만남 결제·회의, .035 Inbox, .036 복수 Group 잠금 순서를 담당한다. Muse는
SwiftUI·운영 UX 및 정본 정책 갱신을 담당한다. 추가 서버 번호는 Codex와 조율한다.

## Owner 승인과 이전 결정 대체

- 11-open-decisions OD-B15의 제안 만료 미결정은 min(제안 시각 + 24시간, 시작 − 15분)으로 대체한다. 면제는 07 §3에 따라 매 회차 4인의 명시 동의가 필요하다. 초기 횟수 제한 없이 기존 제안·동의·출석 기록으로 남용을 관측한다. 반복 제재 기준은 미정이다.
- OD-B6의 불참자 자격 및 차단 미결정은 불참자 포함 4인 유지 동의와 양 팀 각 1명 이상 출석 증거로 대체한다. 구성원 간 차단은 Group을 해체하고 미확정 제안을 취소한다. 해제해도 복원하지 않는다. 확정된 만남과 정산은 보존한다.
- 06 §4의 연락처 공개는 상호 명시 동의 후 최소 정보만 허용하고 철회·차단 후 재조회를 금지한다. 세부 필드와 보관 기간은 미정이다.
- OD-B7의 피해자 보상 및 실제 몰수는 법무·PG 검토 전까지 차단한다. 운영자는 최소 권한 RBAC, 서버 인가 및 감사 로그가 필요하다. 일반 앱에는 운영 권한을 제공하지 않는다. 역할별 권한은 미정이다.
- OD-B8의 접근 제어는 화면 재진입·foreground 복귀·관계 갱신 때 서버 재인가하고 거절 시 캐시와 활성 화면 데이터를 제거한다. 물리 보존 기간은 미정이다.

## PostgREST 계약

모든 ID는 UUID, 시각은 ISO 8601, 응답은 {data: DTO}다.
기존 application RPC는 그대로 사용한다. 재만남에는 다음 authenticated RPC를 사용한다.

| RPC | 요청 JSON | data |
| --- | --- | --- |
| reunion_payment_status | {"p_proposal_id":"UUID"} | Payment |
| reunion_payment_intent_create | {"p_proposal_id":"UUID","p_idempotency_key":"UUID"} | Intent |
| reunion_payment_cancel | {"p_proposal_id":"UUID","p_idempotency_key":"UUID"} | {proposalId, status, outcome, payment: Payment} |

- Payment는 proposalId, status(기존 ReunionProposal.status), reservationState, amountKrw, currency("KRW"), paidCount, totalCount, paymentDeadline, confirmedAt, graceUntil, fullRefundUntil, meetingStartsAt, meetingEndsAt, myObligation, myIntent를 제공한다. 예약 전 reservationState와 예약 시각은 null이고 카운트는 0이다. 종료 후에도 자기 결제 상태를 조회할 수 있다. 면제는 amountKrw 0, myObligation.status waived, myIntent null이다.
- myObligation은 null 또는 {obligationId, status, paidAt, refundedAt}이다. myIntent는 null 또는 {intentId, status}이다. 타인의 결제 상세는 반환하지 않는다.
- Intent는 {proposalId, intentId, obligationId, provider:"fake", status:"created", amountKrw:10000, currency:"KRW", paymentDeadline}이다. 면제 상태에서는 생성할 수 없다.
- payment_pending에서 4명 모두 paid이면 confirmed로 전이한다. unknown은 새 시도를 막고 failed는 새 키로 재시도할 수 있다. 중복 청구와 기한 후 승인, 종료 후 승인은 환불한다. 앱은 응답 유실 시 동일 키를 재사용하고 상태를 다시 조회한다.
- 결제 대기 중 취소는 withdrawn, 확정 후 시작 전 취소는 cancelled로 전이한다. outcome은 cancelled_full_refund 또는 cancelled_held_for_review다. 기존 전액 환불 기간 이후에는 취소자만 검토 보류한다. 면제에는 금전 이동이 없다.
- 로그인한 구성원만 조회하며, 결제 변경은 정상 계정과 본인 의무에 한정한다. 재시도도 현재 인가를 거친다. 타인·없는 대상은 PT404 RESOURCE_NOT_FOUND, 제한된 발신자는 PT403 ACCOUNT_RESTRICTED, 잘못된 입력은 PT422 VALIDATION_FAILED다. 같은 계정이 다른 결제 의무에 기존 intent 키를 재사용하거나 같은 영수증에 다른 요청을 보내면 PT422 IDEMPOTENCY_KEY_CONFLICT다. PT409는 INVALID_STATE, PAYMENT_ALREADY_PAID, PAYMENT_INTENT_ACTIVE 또는 PAYMENT_DEADLINE_PASSED다. 세션 만료는 PT401 UNAUTHENTICATED다.
- 확정 후 기존 meeting_status, meeting_venue_*, meeting_question_*, meeting_answer_*, meeting_chat_*, meeting_checkin, meeting_attendance_*, meeting_dispute_file은 기존 p_application_id 자리에 **proposalId**를 전달한다. meetingId는 표시용이다. Meeting 및 Attendance DTO의 applicationId는 null이고 reunionProposalId가 채워진다. 기존 신청에서는 applicationId가 유지된다. 저장소는 두 anchor 중 하나만 허용한다.
- 변경 요청의 영수증은 계정·행동·제안·키에 귀속된다. 재실행 후에는 최신 상태 조회로 화면을 갱신한다. provider 이벤트 주입과 정산 검토는 service_role 전용이다.
