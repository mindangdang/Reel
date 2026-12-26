# Sprint 3 S3-C Group/Reunion Backend Handoff (.028)

Migration allocation: `.026` Codex (payment/settlement/Worker
stabilization), `.027` S3-B, `.028` this package
(`202612270028_sprint3_group_reunion.sql`). Forward-only;
`.001`~`.025` unmodified. Canon: PP-OD-26-S1/S2/S3, OD-B6,
`07-group-reunion.md`.

## Tables (reel_private)

- `meeting_group` (origin_meeting_id UNIQUE, retention_meeting_id,
  status formed/retention_voting/retained/dissolved,
  retention_deadline, dissolved_reason operator-only)
- `meeting_group_member` (group_id, account_id, team_id, left_at)
- `group_retention_vote` (group_id, meeting_id, account_id,
  decision retain/decline, deadline)
- `reunion_proposal` (group_id, proposer_id, starts_at, ends_at,
  region_code/anywhere, activity_codes, waiver_requested, status
  proposed/consenting/consent_complete/payment_pending/confirmed/
  declined/expired/withdrawn/invalidated/payment_failed,
  consent_deadline, terms_digest, reservation_id, meeting_id)
- `reunion_consent` (proposal_id, account_id, decision,
  consent_meeting, consent_waiver)

Anchor generalization (XOR, existing rows untouched):
`application_reservation` / `participant_reservation` /
`payment_obligation` / `meeting` gain `reunion_proposal_id`
(application_id nullable); `meeting.group_id`;
`settlement_case.application_id` nullable so the existing
`settlement_open` writer works unchanged on reunion meetings.
Waived reunions create four `payment_obligation.status='waived'`
rows and zero provider_payment/payment_refund rows.

## RPCs for S3-D (authenticated, member-only, opaque refs)

- `group_list()` -> `{data:{groups:[GroupDTO]}}`
- `group_get(p_group_id)`, `group_for_application(p_application_id)`
  -> `{data:GroupDTO}`
- `group_retention_vote(p_group_id, p_meeting_id, p_decision,
  p_idempotency_key)` decision `retain|decline` -> GroupDTO
- `group_leave(p_group_id, p_idempotency_key)` -> GroupDTO
- `reunion_propose(p_group_id, p_starts_at, p_ends_at,
  p_region_code, p_anywhere, p_activity_codes text[],
  p_waiver_requested, p_idempotency_key)` -> ProposalDTO
- `reunion_list(p_group_id)` -> `{data:{proposals:[ProposalDTO]}}`
- `reunion_get(p_proposal_id)` -> ProposalDTO
- `reunion_consent_decide(p_proposal_id, p_decision,
  p_consent_waiver, p_terms_digest, p_idempotency_key)` -> ProposalDTO
- `reunion_withdraw(p_proposal_id, p_idempotency_key)` -> ProposalDTO
- `group_worker_run(p_limit)` service-role only.

GroupDTO: `{groupId, status, originMeetingId,
retentionMeetingId, retentionDeadline, myVote|null,
members:[{ref: me|teammate|opponent_a|opponent_b, nickname,
left}], revision}`. No dissolved reason, no decliner/block
fact (result only).

ProposalDTO: `{proposalId, groupId, status, proposedByMe,
proposerRef, startsAt, endsAt, regionCode, anywhere,
activityCodes, waiverRequested, consentDeadline, termsDigest,
myDecision|null, myConsentWaiver, consentedCount,
waiverConsentedCount, meetingId|null,
myObligation:{status, amountKrw, paymentDeadline}|null,
revision, createdAt}`.

Errors: PT404 RESOURCE_NOT_FOUND (non-member/missing,
existence-hidden), PT403 ACCOUNT_RESTRICTED,
PT409 GROUP_RETENTION_CLOSED / REUNION_NOT_ELIGIBLE /
TERMS_CHANGED / INVALID_STATE, PT422 VALIDATION_FAILED.

## Outbox events for S3-E

Existing outbox shape only (event_type, aggregate_id,
revision, recipient; no body/PII), destination kinds `group`
and `reunion` (not yet in `local_inbox` kind list, so inbox
projection fails closed until S3-E wires it):
`group.retention_opened`, `group.retention_vote`,
`group.retained`, `group.dissolved`, `reunion.proposed`,
`reunion.consent`, `reunion.consent_complete`,
`reunion.payment_pending`, `reunion.confirmed`,
`reunion.decided` (result only).

## Fail-closed choices (Owner questions in PR body)

F1 consent deadline min(+24h, starts-15m); F2 no invented
waiver frequency cap (fresh unanimous waiver consent + one
open proposal per proposer); F3 block dissolves lazily,
restricted cannot vote/propose/consent, leave allowed;
F4 proposal shape = time/region/activity/waiver only;
F5 retained requires >=1 attended per team, absentees vote;
F6 first decision final, meeting-consent-without-waiver ends
the proposal; F7 leave dissolves.

## Codex-boundary gaps (not rewritten here)

1. `payment_intent_create` / `payment_status` /
   `payment_cancel` are application-keyed: a deposit-required
   reunion reaches `payment_pending` with four due obligations
   but has no intent-creation RPC yet. All-paid confirmation
   is driven by `group_worker_run` once obligations read paid.
2. `meeting_worker_run` (.025) is application-keyed and must
   skip reunion meetings (`application_id is null`);
   `group_worker_run` completes them and opens round-2 voting.
3. Meeting-surface RPCs (venue/question/chat/attendance/
   interest) are application-keyed, so a reunion meeting is
   not yet reachable through them.
4. Block creation does not dissolve Groups synchronously;
   dissolution materializes on the next Group RPC/worker run.
