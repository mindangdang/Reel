-- P7 W2 (.048): operating policy implementation.
--
-- Owner Decisions (2027-01-01, OD-A1~A12 all approved A; Q1~Q40 kept):
--   Q11/OD-A3 report taxonomy rude/fake/unsafe/spam/other (other needs
--     a statement); sanction reasons harassment/impersonation/
--     safety_violation/spam_abuse/meeting_abuse/service_abuse/other
--     (other needs detail). A report alone never sanctions.
--   Q12/OD-A4 sanction levels warning/24h/7d/30d/indefinite; the
--     fixed-term cap is 30 days. No report-count auto-sanction.
--   Q13/OD-A5 safety_reviewer reviews reports; one account_admin
--     imposes warning/fixed-term; two distinct account_admins impose
--     indefinite restrictions and execute manual lift/shorten; the
--     Worker auto-releases expiry. Appeal review is independent of
--     the case reviewer and executor. Permissions stay unseeded.
--   Q14/OD-A6 report SLA: receipt immediate, urgent first review
--     24h, normal 72h, final decision 7d target, elapsed time from
--     receipt including weekends/holidays. Breach is alert/audit
--     state only; nothing auto-approves, rejects or lifts.
--   Q16 restriction appeal via the support channel: notice of
--     reason/period/method, identity check and grounds, filed within
--     30 days of notice (material-error/new-evidence exception),
--     7d review target, independent review, upheld/shortened/lifted
--     outcome notice and history, no reporter identity disclosure,
--     no automatic release, separate from payment/no-show disputes.
--   Q25 fault re-determination at most once after the initial
--     operator verdict, new evidence or clear error only, two-person
--     confirmation, completed money movement never directly changed.
--   Q26/OD-A11 payment failure codes provider_declined/
--     insufficient_funds/payment_expired/authentication_failed/
--     provider_unavailable/unknown_failure with fixed Korean
--     guidance; unknown outcome stays a separate payment state that
--     never prompts or creates a new payment; raw provider errors
--     are never exposed.
--
-- Existing operator API, audit, finance ledger and lifecycle Worker
-- are reused. No real PG, victim payout or operator permission is
-- activated here, and no data is deleted. Legacy rows written under
-- the pre-W2 free-code contract are preserved as-is; the new
-- taxonomies bind new writes (insert triggers, so reviewing or
-- lifting a legacy row never fails on its historical code).

-- ---------------------------------------------------------------------
-- Audit and permission vocabulary for W2.
-- ---------------------------------------------------------------------
alter table reel_private.operator_permission
  drop constraint operator_permission_check,
  add constraint operator_permission_check check (case role_name
    when 'ops_readonly' then action in ('audit.list', 'worker.backlog', 'queue.list')
    when 'safety_reviewer' then action in ('report.view', 'report.review')
    when 'account_admin' then action in ('account.restrict', 'account.lift', 'account.appeal')
    when 'settlement_reviewer' then action in ('settlement.view', 'settlement.review')
    when 'finance_reconciler' then action in ('reconciliation.view', 'reconciliation.resolve', 'refund.record')
    else false end);

alter table reel_private.audit_log
  drop constraint audit_log_action_check,
  add constraint audit_log_action_check check (action in (
    'registry.enroll', 'registry.grant', 'registry.revoke',
    'registry.suspend', 'registry.activate', 'registry.admin_revoke',
    'report.view', 'report.review', 'account.restrict', 'account.lift',
    'account.appeal', 'settlement.view', 'settlement.review',
    'reconciliation.view', 'reconciliation.resolve', 'refund.record')),
  drop constraint audit_log_target_kind_check,
  add constraint audit_log_target_kind_check check (target_kind in (
    'operator', 'report', 'account', 'settlement',
    'reconciliation', 'refund')),
  drop constraint audit_log_reason_code_check,
  add constraint audit_log_reason_code_check check (reason_code in (
    'manual_enrollment', 'access_granted', 'access_revoked',
    'access_suspended', 'access_restored', 'case_viewed', 'pg_match',
    'overdue_acknowledged', 'attendance_confirmed', 'excusing_evidence',
    'fault_evidence', 'report_viewed', 'report_assigned',
    'report_reassigned', 'report_resolved', 'report_rejected',
    'report_triaged', 'account_viewed', 'account_restricted',
    'account_lifted', 'account_shortened', 'restriction_expired',
    'appeal_registered', 'appeal_upheld', 'appeal_shortened',
    'appeal_lifted', 'redetermination_new_evidence',
    'redetermination_clear_error'));

-- ---------------------------------------------------------------------
-- Q11/OD-A3 + Q14/OD-A6: report taxonomy and SLA state.
-- Urgency is an operator triage classification (the classification
-- rule itself is an operating standard, not invented here); it
-- defaults to normal and a safety reviewer may escalate it. The SLA
-- clock always starts at receipt (created_at), so escalating late
-- records the breach instead of hiding it. First review is the
-- first assignment or audited detail view, whichever comes first.
-- ---------------------------------------------------------------------
alter table reel_private.safety_report
  add column urgency text not null default 'normal'
    check (urgency in ('normal', 'urgent')),
  add column urgency_set_by_operator_id uuid
    references reel_private.operator_account(id),
  add column urgency_set_at timestamptz,
  add column first_reviewed_at timestamptz,
  add constraint safety_report_urgency_shape check (
    (urgency = 'normal' and urgency_set_by_operator_id is null
       and urgency_set_at is null)
    or (urgency = 'urgent' and urgency_set_by_operator_id is not null
       and urgency_set_at is not null));

-- Backfill first review from the assignment history / decision time
-- that already exist; legacy closed rows without attribution keep
-- null and report an unknown first-review state.
update reel_private.safety_report r
   set first_reviewed_at = coalesce(
     (select min(a.assigned_at)
        from reel_private.safety_report_assignment a
       where a.report_id = r.id),
     r.decided_at)
 where r.state <> 'submitted';

create index safety_report_sla_idx
  on reel_private.safety_report(urgency, created_at, id)
  where state in ('submitted', 'under_review');

-- New reports must use the approved taxonomy; other requires a
-- statement. Insert-only so legacy rows stay reviewable.
create function reel_private.validate_safety_report_taxonomy()
returns trigger language plpgsql set search_path = '' as $$
begin
  if new.reason_code not in ('rude', 'fake', 'unsafe', 'spam', 'other')
     or (new.reason_code = 'other'
         and (new.statement is null
              or char_length(btrim(new.statement)) = 0)) then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  return new;
end;
$$;
create trigger safety_report_taxonomy
  before insert on reel_private.safety_report
  for each row execute function reel_private.validate_safety_report_taxonomy();

-- SLA projection consumed by the operator queue and the W3 Worker
-- backlog. Pure derivation from receipt time: breach changes no
-- report state and triggers no automatic decision or release.
create function reel_private.safety_report_sla(
  r reel_private.safety_report, p_now timestamptz)
returns jsonb language sql stable set search_path = '' as $$
  with bounds as (
    select r.created_at
             + case when r.urgency = 'urgent'
                    then interval '24 hours' else interval '72 hours' end
             as first_deadline,
           r.created_at + interval '7 days' as final_deadline)
  select jsonb_build_object(
    'urgency', r.urgency,
    'receivedAt', r.created_at,
    'firstReviewDeadlineAt', b.first_deadline,
    'firstReviewedAt', r.first_reviewed_at,
    'firstReviewState', case
      when r.first_reviewed_at is not null
        then case when r.first_reviewed_at <= b.first_deadline
                  then 'met' else 'met_late' end
      when r.state in ('resolved', 'rejected') then 'unknown'
      when p_now > b.first_deadline then 'overdue'
      else 'pending' end,
    'finalDeadlineAt', b.final_deadline,
    'decidedAt', r.decided_at,
    'finalState', case
      when r.decided_at is not null
        then case when r.decided_at <= b.final_deadline
                  then 'met' else 'met_late' end
      when r.state in ('resolved', 'rejected') then 'unknown'
      when p_now > b.final_deadline then 'overdue'
      else 'pending' end)
  from bounds b;
$$;

-- ---------------------------------------------------------------------
-- Q11/Q12 (OD-A3/A4): sanction reason taxonomy and levels.
-- level is null only on pre-W2 legacy rows. A warning is recorded
-- history (state 'recorded'): it never changes account_state, never
-- advances the guard epoch and never blocks a later restriction.
-- Fixed levels derive expires_at from restricted_at server-side, so
-- the 30-day cap holds by construction; the insert trigger also
-- caps any direct write. notified_at is when the restriction notice
-- was issued to the account (the Q16 appeal clock starts there).
-- ---------------------------------------------------------------------
alter table reel_private.account_restriction
  add column level text check (level in (
    'warning', 'hours_24', 'days_7', 'days_30', 'indefinite')),
  add column reason_detail text check (
    reason_detail is null
    or (char_length(reason_detail) between 1 and 2000
        and reason_detail !~ '[\x00-\x08\x0b-\x1f\x7f-\x9f]')),
  add column notified_at timestamptz,
  add column confirmed_by_operator_id uuid
    references reel_private.operator_account(id),
  drop constraint account_restriction_state_check,
  add constraint account_restriction_state_check
    check (state in ('active', 'lifted', 'recorded')),
  drop constraint account_restriction_check1,
  add constraint account_restriction_shape check (
    (state = 'active' and lifted_at is null
       and lifted_by_operator_id is null and lift_kind is null
       and lift_reason_code is null)
    or (state = 'lifted' and lifted_at is not null
       and lift_kind is not null and lift_reason_code is not null
       and (lift_kind = 'expiry') = (lifted_by_operator_id is null))
    or (state = 'recorded' and level = 'warning'
       and lifted_at is null and lifted_by_operator_id is null
       and lift_kind is null and lift_reason_code is null)),
  add constraint account_restriction_level_shape check (
    level is null
    or (level = 'warning' and expires_at is null)
    or (level = 'indefinite' and expires_at is null)
    or (level = 'hours_24'
        and expires_at = restricted_at + interval '24 hours')
    or (level = 'days_7'
        and expires_at = restricted_at + interval '7 days')
    or (level = 'days_30'
        and expires_at = restricted_at + interval '30 days'));

create function reel_private.validate_account_restriction_policy()
returns trigger language plpgsql set search_path = '' as $$
begin
  if new.reason_code not in ('harassment', 'impersonation',
        'safety_violation', 'spam_abuse', 'meeting_abuse',
        'service_abuse', 'other')
     or (new.reason_code = 'other'
         and (new.reason_detail is null
              or char_length(btrim(new.reason_detail)) = 0))
     or (new.expires_at is not null
         and new.expires_at > new.restricted_at + interval '30 days') then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  return new;
end;
$$;
create trigger account_restriction_policy
  before insert on reel_private.account_restriction
  for each row
  execute function reel_private.validate_account_restriction_policy();

-- ---------------------------------------------------------------------
-- Q13/OD-A5: two-person approval for indefinite restriction and
-- manual lift/shorten. Mirrors the .040 fault proposal contract: a
-- stored proposal bound to the proposer, their operator revision
-- and a permission policy epoch, so role changes and permission
-- revoke/re-grant cycles cannot launder or revive an approval. One
-- pending action per account; the confirmer must be a different
-- account_admin and repeats the exact proposed terms.
-- ---------------------------------------------------------------------
create table reel_private.account_action_policy (
  id boolean primary key check (id),
  epoch bigint not null default 0 check (epoch >= 0)
);
insert into reel_private.account_action_policy values (true, 0);
alter table reel_private.account_action_policy enable row level security;

create function reel_private.account_action_policy_changed()
returns trigger language plpgsql set search_path = '' as $$
begin
  update reel_private.account_action_policy set epoch = epoch + 1 where id;
  return coalesce(new, old);
end;
$$;
create trigger account_action_policy_granted
  after insert on reel_private.operator_permission
  for each row when (new.role_name = 'account_admin'
    and new.action in ('account.restrict', 'account.lift', 'account.appeal'))
  execute function reel_private.account_action_policy_changed();
create trigger account_action_policy_revoked
  after delete on reel_private.operator_permission
  for each row when (old.role_name = 'account_admin'
    and old.action in ('account.restrict', 'account.lift', 'account.appeal'))
  execute function reel_private.account_action_policy_changed();

create table reel_private.account_action_proposal (
  id uuid primary key default gen_random_uuid(),
  account_id uuid not null references reel_private.user_account(id),
  kind text not null check (kind in ('restrict_indefinite', 'lift', 'shorten')),
  restriction_id uuid references reel_private.account_restriction(id),
  related_report_id uuid references reel_private.safety_report(id),
  reason_code text not null
    check (char_length(reason_code) between 1 and 64
      and reason_code ~ '^[a-z]' and reason_code !~ '[^a-z0-9_]'),
  reason_detail text check (
    reason_detail is null
    or (char_length(reason_detail) between 1 and 2000
        and reason_detail !~ '[\x00-\x08\x0b-\x1f\x7f-\x9f]')),
  new_level text check (new_level in ('hours_24', 'days_7', 'days_30')),
  expected_restriction_revision bigint
    check (expected_restriction_revision is null
           or expected_restriction_revision > 0),
  appeal_id uuid,
  proposer_id uuid not null references reel_private.operator_account(id),
  proposer_revision bigint not null,
  policy_epoch bigint not null,
  state text not null default 'pending'
    check (state in ('pending', 'applied', 'superseded')),
  confirmed_by_operator_id uuid references reel_private.operator_account(id),
  created_at timestamptz not null default clock_timestamp(),
  decided_at timestamptz,
  check ((kind = 'restrict_indefinite' and restriction_id is null
            and new_level is null
            and expected_restriction_revision is null)
      or (kind = 'lift' and restriction_id is not null
            and new_level is null
            and expected_restriction_revision is not null)
      or (kind = 'shorten' and restriction_id is not null
            and new_level is not null
            and expected_restriction_revision is not null)),
  check ((state = 'pending' and confirmed_by_operator_id is null
            and decided_at is null)
      or (state = 'applied' and confirmed_by_operator_id is not null
            and confirmed_by_operator_id <> proposer_id
            and decided_at is not null)
      or (state = 'superseded' and decided_at is not null))
);
create unique index account_action_proposal_pending_idx
  on reel_private.account_action_proposal(account_id)
  where state = 'pending';
create index account_action_proposal_account_idx
  on reel_private.account_action_proposal(account_id, created_at, id);
alter table reel_private.account_action_proposal enable row level security;

-- ---------------------------------------------------------------------
-- Q16: restriction appeal record. Receipt happens on the support
-- channel; an operator registers it here with the identity-check
-- result and grounds. The appeal never releases the restriction by
-- itself: shortened/lifted outcomes create a two-person proposal
-- (proposer = appeal reviewer) and take effect only on confirmation
-- by a second account_admin.
-- ---------------------------------------------------------------------
create table reel_private.account_restriction_appeal (
  id uuid primary key default gen_random_uuid(),
  restriction_id uuid not null
    references reel_private.account_restriction(id),
  account_id uuid not null references reel_private.user_account(id),
  received_at timestamptz not null,
  identity_verified boolean not null,
  grounds_code text not null
    check (char_length(grounds_code) between 1 and 64
      and grounds_code ~ '^[a-z]' and grounds_code !~ '[^a-z0-9_]'),
  grounds_detail text not null
    check (char_length(grounds_detail) between 1 and 2000
      and grounds_detail !~ '[\x00-\x08\x0b-\x1f\x7f-\x9f]'),
  exception_reason_code text
    check (exception_reason_code in ('material_error', 'new_evidence')),
  state text not null default 'received'
    check (state in ('received', 'decided')),
  registered_by_operator_id uuid not null
    references reel_private.operator_account(id),
  reviewer_operator_id uuid references reel_private.operator_account(id),
  decision text check (decision in ('upheld', 'shortened', 'lifted')),
  new_level text check (new_level in ('hours_24', 'days_7', 'days_30')),
  decided_at timestamptz,
  revision bigint not null default 1 check (revision > 0),
  created_at timestamptz not null default clock_timestamp(),
  check ((state = 'received' and reviewer_operator_id is null
            and decision is null and decided_at is null)
      or (state = 'decided' and reviewer_operator_id is not null
            and decision is not null and decided_at is not null)),
  check ((decision = 'shortened') = (new_level is not null))
);
create unique index account_restriction_appeal_pending_idx
  on reel_private.account_restriction_appeal(restriction_id)
  where state = 'received';
create index account_restriction_appeal_account_idx
  on reel_private.account_restriction_appeal(account_id, created_at, id);
alter table reel_private.account_restriction_appeal enable row level security;

alter table reel_private.account_action_proposal
  add constraint account_action_proposal_appeal_fk
  foreign key (appeal_id)
  references reel_private.account_restriction_appeal(id);

-- ---------------------------------------------------------------------
-- Q14: operator report surface with SLA projection and triage.
-- Based on the .042 bodies; list/detail/assign/decide contracts,
-- separation (OD-S4-04), CAS and idempotency are unchanged.
-- ---------------------------------------------------------------------
create or replace function reel_private.safety_report_summary(
  r reel_private.safety_report, p_can_act boolean)
returns jsonb language sql stable set search_path = '' as $$
  select jsonb_build_object(
    'targetId', r.id, 'revision', r.revision, 'state', r.state,
    'reasonCode', r.reason_code, 'contextKind', r.context_kind,
    'createdAt', r.created_at,
    'ageSeconds', greatest(0,
      floor(extract(epoch from statement_timestamp() - r.created_at))),
    'assigneeId', r.assignee_operator_id,
    'evidenceState', r.evidence_state,
    'urgency', r.urgency,
    'sla', reel_private.safety_report_sla(r, statement_timestamp()),
    'actions', case when not p_can_act then array[]::text[]
      when r.state = 'submitted' then array['assign', 'triage']
      when r.state = 'under_review' then array['assign', 'decide', 'triage']
      else array[]::text[] end);
$$;

create or replace function reel_private.safety_report_detail(
  r reel_private.safety_report, p_can_act boolean)
returns jsonb language sql stable set search_path = '' as $$
  select reel_private.safety_report_summary(r, p_can_act)
    || jsonb_build_object(
      'reporterId', r.reporter, 'targetAccountId', r.target,
      'statement', r.statement,
      'contextTeamId', r.context_team_id,
      'contextApplicationId', r.context_application_id,
      'contextReunionProposalId', r.context_reunion_proposal_id,
      'contextRefId', r.context_ref_id,
      'urgencySetById', r.urgency_set_by_operator_id,
      'urgencySetAt', r.urgency_set_at,
      'decidedById', r.decided_by_operator_id,
      'decidedAt', r.decided_at,
      'decisionReasonCode', r.decision_reason_code,
      'assignments', coalesce((select jsonb_agg(jsonb_build_object(
          'fromOperatorId', a.from_operator_id,
          'toOperatorId', a.to_operator_id,
          'assignedById', a.assigned_by_operator_id,
          'assignedAt', a.assigned_at)
          order by a.assigned_at, a.id)
        from reel_private.safety_report_assignment a
        where a.report_id = r.id), '[]'::jsonb));
$$;

create or replace function public.ops_safety(p_proof uuid, p_request jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_op text := p_request->>'operation';
  v_action_name text := p_request->>'action';
  v_reason text := p_request->>'reasonCode';
  v_decision text := p_request->>'decision';
  v_urgency text := p_request->>'urgency';
  v_state_filter text := p_request->>'state';
  v_target uuid;
  v_assignee uuid;
  v_expected bigint;
  v_idem uuid;
  v_actor reel_private.operator_role;
  v_proof reel_private.operator_proof;
  r reel_private.safety_report;
  v_receipt jsonb;
  v_detail jsonb;
  v_can_act boolean;
  v_audit_reason text;
begin
  if not coalesce(case v_op
      when 'list' then v_action_name = 'report.view'
      when 'detail' then v_action_name = 'report.view'
      when 'assign' then v_action_name = 'report.review'
      when 'decide' then v_action_name = 'report.review'
      when 'triage' then v_action_name = 'report.review'
      end, false) then
    raise sqlstate 'PT403' using message = 'FORBIDDEN';
  end if;
  begin
    v_target := (p_request->>'targetId')::uuid;
    v_assignee := (p_request->>'assigneeId')::uuid;
    v_expected := (p_request->>'expectedRevision')::bigint;
    v_idem := (p_request->>'idempotencyKey')::uuid;
  exception when data_exception then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end;
  select * into v_proof from reel_private.operator_proof
    where proof_hash = extensions.digest(p_proof::text, 'sha256');
  v_actor := reel_private.operator_authorize(
    p_proof, p_request, v_action_name,
    case when v_op = 'assign' then v_assignee end);
  v_can_act := exists (select from reel_private.operator_permission
    where role_name = v_actor.role_name and action = 'report.review');

  if v_op = 'list' then
    if p_request <> jsonb_build_object('action', v_action_name,
          'operation', v_op, 'state', v_state_filter,
          'afterId', p_request->>'afterId')
       or (v_state_filter is not null and v_state_filter not in
             ('submitted', 'under_review', 'resolved', 'rejected'))
       or (p_request->>'afterId' is not null
           and p_request->>'afterId' !~
             '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$') then
      raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
    end if;
    -- Masked queue: no statement, no party IDs, no audit row (B2 list
    -- contract). Detail reads are audited one by one below.
    return reel_private.safety_report_queue(
      v_state_filter, (p_request->>'afterId')::uuid, v_can_act);
  end if;

  if v_target is null or v_idem is null or v_expected is null or v_expected < 1
     or not coalesce(case v_op
       when 'detail' then v_reason = 'report_viewed'
         and p_request = jsonb_build_object('action', v_action_name,
           'operation', v_op, 'targetId', v_target,
           'expectedRevision', v_expected, 'idempotencyKey', v_idem,
           'reasonCode', v_reason)
       when 'assign' then v_reason = 'report_assignment'
         and v_assignee is not null
         and p_request = jsonb_build_object('action', v_action_name,
           'operation', v_op, 'targetId', v_target,
           'expectedRevision', v_expected, 'idempotencyKey', v_idem,
           'assigneeId', v_assignee, 'reasonCode', v_reason)
       when 'triage' then v_reason = 'report_triaged'
         and v_urgency in ('normal', 'urgent')
         and p_request = jsonb_build_object('action', v_action_name,
           'operation', v_op, 'targetId', v_target,
           'expectedRevision', v_expected, 'idempotencyKey', v_idem,
           'urgency', v_urgency, 'reasonCode', v_reason)
       when 'decide' then v_decision in ('resolved', 'rejected')
         and v_reason is not null
         and char_length(v_reason) between 1 and 64
         and v_reason ~ '^[a-z]' and v_reason !~ '[^a-z0-9_]'
         and p_request = jsonb_build_object('action', v_action_name,
           'operation', v_op, 'targetId', v_target,
           'expectedRevision', v_expected, 'idempotencyKey', v_idem,
           'decision', v_decision, 'reasonCode', v_reason)
       end, false) then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;

  v_receipt := reel_private.operator_replay(
    v_actor.operator_id, v_action_name, v_target, v_idem, p_request);
  if v_receipt is not null then
    if v_op = 'detail' then
      raise sqlstate 'PT409' using message = 'IDEMPOTENCY_CONFLICT';
    end if;
    return v_receipt;
  end if;

  select * into r from reel_private.safety_report
    where id = v_target for update;
  if not found then
    raise sqlstate 'PT403' using message = 'FORBIDDEN';
  end if;
  -- A lock wait must not extend either the v_proof or the live session.
  if v_proof.expires_at <= clock_timestamp() then
    raise sqlstate 'PT403' using message = 'FORBIDDEN';
  end if;
  perform reel_private.operator_session(
    (select auth_user_id from reel_private.operator_account
      where id = v_actor.operator_id), v_proof.session_id);
  if r.revision <> v_expected then
    raise sqlstate 'PT409' using message = 'STATE_CONFLICT';
  end if;
  -- A party never reviews their own case, and the enforcement side
  -- never views, assigns or decides reports against the account it
  -- restricted or lifted (OD-S4-04).
  if reel_private.operator_own_account(v_actor.operator_id)
       in (r.reporter, r.target)
     or reel_private.operator_enforced_account(
          v_actor.operator_id, r.target) then
    raise sqlstate 'PT403' using message = 'FORBIDDEN';
  end if;

  if v_op = 'detail' then
    -- First audited detail view starts the review clock (Q14). No
    -- revision bump: the view itself is the audited event, and a
    -- concurrent first view records the same transition once.
    update reel_private.safety_report
       set first_reviewed_at = clock_timestamp()
     where id = v_target and first_reviewed_at is null
       and state in ('submitted', 'under_review')
     returning * into r;
    if not found then
      select * into r from reel_private.safety_report where id = v_target;
    end if;
    v_detail := reel_private.safety_report_detail(r, v_can_act);
    perform reel_private.operator_audit(v_actor, v_action_name, 'report',
      v_target, 'report_viewed', v_idem, p_request, v_expected, v_expected,
      null, 'viewed');
    return v_detail;
  end if;

  if v_op = 'triage' then
    if r.state not in ('submitted', 'under_review')
       or r.urgency = v_urgency then
      raise sqlstate 'PT409' using message = 'STATE_CONFLICT';
    end if;
    v_audit_reason := 'report_triaged';
    update reel_private.safety_report
       set urgency = v_urgency,
           urgency_set_by_operator_id = case when v_urgency = 'urgent'
             then v_actor.operator_id end,
           urgency_set_at = case when v_urgency = 'urgent'
             then clock_timestamp() end,
           revision = revision + 1
     where id = v_target;
  elsif v_op = 'assign' then
    if r.state not in ('submitted', 'under_review')
       or r.assignee_operator_id is not distinct from v_assignee then
      raise sqlstate 'PT409' using message = 'STATE_CONFLICT';
    end if;
    -- The v_assignee must be a live safety reviewer. Their operator row
    -- is already locked by operator_authorize, so a concurrent
    -- suspension or role revocation serializes against this check.
    if not exists (select from reel_private.operator_account a
        join reel_private.operator_role ro on ro.operator_id = a.id
        where a.id = v_assignee and a.status = 'active'
          and ro.role_name = 'safety_reviewer')
       or not exists (select from reel_private.operator_permission
        where role_name = 'safety_reviewer' and action = 'report.review')
       or reel_private.operator_own_account(v_assignee)
            in (r.reporter, r.target)
       or reel_private.operator_enforced_account(v_assignee, r.target) then
      raise sqlstate 'PT403' using message = 'FORBIDDEN';
    end if;
    v_audit_reason := case when r.state = 'submitted'
      then 'report_assigned' else 'report_reassigned' end;
    insert into reel_private.safety_report_assignment(
      report_id, report_revision, from_operator_id, to_operator_id,
      assigned_by_operator_id)
    values (v_target, v_expected + 1, r.assignee_operator_id, v_assignee,
      v_actor.operator_id);
    update reel_private.safety_report
       set state = 'under_review', assignee_operator_id = v_assignee,
           first_reviewed_at = coalesce(first_reviewed_at,
             clock_timestamp()),
           revision = revision + 1
     where id = v_target;
  else
    -- decide: only the current v_assignee closes the case; handover is
    -- an explicit reassignment so the v_decision maker is unambiguous.
    if r.state <> 'under_review' then
      raise sqlstate 'PT409' using message = 'STATE_CONFLICT';
    end if;
    if r.assignee_operator_id <> v_actor.operator_id then
      raise sqlstate 'PT403' using message = 'FORBIDDEN';
    end if;
    v_audit_reason := 'report_' || v_decision;
    update reel_private.safety_report
       set state = v_decision, decided_by_operator_id = v_actor.operator_id,
           decided_at = clock_timestamp(), decision_reason_code = v_reason,
           evidence_state = 'released', revision = revision + 1
     where id = v_target;
    -- Reporter notice carries the result only: a fixed event type and
    -- the report anchor. No v_target, restriction or v_reason data enters
    -- the outbox. A revoked reporter guard skips the notice instead
    -- of rolling back the v_decision. Inbox projection lands in .043.
    perform 1 from reel_private.account_guard
      where principal_id = r.reporter and not access_revoked for share;
    if found then
      perform reel_private.outbox_enqueue(
        'safety.report.decided', v_target, v_expected + 1, r.reporter);
    end if;
  end if;

  return reel_private.operator_audit(v_actor, v_action_name, 'report',
    v_target, v_audit_reason, v_idem, p_request, v_expected, v_expected + 1,
    null, 'applied');
end;
$$;

-- ---------------------------------------------------------------------
-- Q12/Q13/Q16: account sanction surface.
-- ---------------------------------------------------------------------
create or replace function reel_private.account_restriction_summary(
  x reel_private.account_restriction)
returns jsonb language sql stable set search_path = '' as $$
  select jsonb_build_object(
    'restrictionId', x.id, 'accountId', x.account_id,
    'revision', x.revision, 'state', x.state,
    'level', x.level,
    'reasonCode', x.reason_code,
    'reasonDetail', x.reason_detail,
    'relatedReportId', x.related_report_id,
    'restrictedById', x.restricted_by_operator_id,
    'confirmedById', x.confirmed_by_operator_id,
    'restrictedAt', x.restricted_at, 'expiresAt', x.expires_at,
    'notifiedAt', x.notified_at,
    'appealDeadlineAt', coalesce(x.notified_at, x.restricted_at)
      + interval '30 days',
    'liftedAt', x.lifted_at, 'liftedById', x.lifted_by_operator_id,
    'liftKind', x.lift_kind, 'liftReasonCode', x.lift_reason_code);
$$;

create function reel_private.account_action_proposal_summary(
  p reel_private.account_action_proposal)
returns jsonb language sql stable set search_path = '' as $$
  select jsonb_build_object(
    'proposalId', p.id, 'accountId', p.account_id, 'kind', p.kind,
    'restrictionId', p.restriction_id,
    'relatedReportId', p.related_report_id,
    'reasonCode', p.reason_code, 'reasonDetail', p.reason_detail,
    'newLevel', p.new_level,
    'expectedRestrictionRevision', p.expected_restriction_revision,
    'appealId', p.appeal_id,
    'proposerId', p.proposer_id, 'state', p.state,
    'confirmedById', p.confirmed_by_operator_id,
    'createdAt', p.created_at, 'decidedAt', p.decided_at);
$$;

create function reel_private.account_appeal_summary(
  a reel_private.account_restriction_appeal)
returns jsonb language sql stable set search_path = '' as $$
  select jsonb_build_object(
    'appealId', a.id, 'restrictionId', a.restriction_id,
    'accountId', a.account_id, 'revision', a.revision,
    'state', a.state, 'receivedAt', a.received_at,
    'identityVerified', a.identity_verified,
    'groundsCode', a.grounds_code,
    'exceptionReasonCode', a.exception_reason_code,
    'registeredById', a.registered_by_operator_id,
    'reviewerId', a.reviewer_operator_id,
    'decision', a.decision, 'newLevel', a.new_level,
    'decidedAt', a.decided_at,
    'reviewDeadlineAt', a.received_at + interval '7 days',
    'reviewState', case
      when a.decided_at is not null
        then case when a.decided_at <= a.received_at + interval '7 days'
                  then 'met' else 'met_late' end
      when statement_timestamp() > a.received_at + interval '7 days'
        then 'overdue'
      else 'pending' end);
$$;

-- Same validity contract as fault_proposal_valid (.040): proposer
-- still an active account_admin at the captured revision, the
-- permission for the action still enabled, epoch unchanged.
create function reel_private.account_action_proposal_valid(
  p reel_private.account_action_proposal)
returns boolean language sql stable set search_path = '' as $$
  select exists (select from reel_private.operator_account a
      join reel_private.operator_role r on r.operator_id = a.id
      where a.id = p.proposer_id and a.status = 'active'
        and a.revision = p.proposer_revision
        and r.role_name = 'account_admin')
    and exists (select from reel_private.operator_permission
      where role_name = 'account_admin'
        and action = case p.kind
          when 'restrict_indefinite' then 'account.restrict'
          else 'account.lift' end)
    and p.policy_epoch = (select epoch
      from reel_private.account_action_policy where id);
$$;

-- Restriction notice issuance (Q16): a fixed outbox event anchored
-- to the restriction; the account reads reason/period/method via
-- account_restriction_notice(). No reporter identity is included.
-- A revoked guard skips the notice instead of rolling back.
create function reel_private.account_restriction_notice_enqueue(
  p_event text, x reel_private.account_restriction)
returns void language plpgsql volatile set search_path = '' as $$
begin
  perform 1 from reel_private.account_guard
    where principal_id = x.account_id and not access_revoked for share;
  if found then
    perform reel_private.outbox_enqueue(
      p_event, x.id, x.revision, x.account_id);
  end if;
end;
$$;

create or replace function public.ops_account(p_proof uuid, p_request jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_op text := p_request->>'operation';
  v_action_name text := p_request->>'action';
  v_reason text := p_request->>'reasonCode';
  v_detail text := p_request->>'reasonDetail';
  v_level text := p_request->>'level';
  v_target uuid;
  v_restriction_id uuid;
  v_related_report uuid;
  v_appeal_id uuid;
  v_expected bigint;
  v_idem uuid;
  v_received_at timestamptz;
  v_identity boolean;
  v_grounds_code text := p_request->>'groundsCode';
  v_grounds_detail text := p_request->>'groundsDetail';
  v_exception text := p_request->>'exceptionReasonCode';
  v_decision text := p_request->>'decision';
  v_new_level text := p_request->>'newLevel';
  v_actor reel_private.operator_role;
  v_actor_revision bigint;
  v_proof reel_private.operator_proof;
  v_proposer uuid;
  r reel_private.safety_report;
  x reel_private.account_restriction;
  p reel_private.account_action_proposal;
  a reel_private.account_restriction_appeal;
  v_state text;
  v_revoked boolean;
  v_receipt jsonb;
  v_now timestamptz;
  v_kind text;
  v_audit_reason text;
begin
  if not coalesce(case v_op
      when 'status' then v_action_name = 'account.lift'
      when 'restrict' then v_action_name = 'account.restrict'
      when 'lift' then v_action_name = 'account.lift'
      when 'shorten' then v_action_name = 'account.lift'
      when 'appeal_register' then v_action_name = 'account.appeal'
      when 'appeal_decide' then v_action_name = 'account.appeal'
      end, false) then
    raise sqlstate 'PT403' using message = 'FORBIDDEN';
  end if;
  begin
    v_target := (p_request->>'targetId')::uuid;
    v_restriction_id := (p_request->>'restrictionId')::uuid;
    v_related_report := (p_request->>'relatedReportId')::uuid;
    v_appeal_id := (p_request->>'appealId')::uuid;
    v_expected := (p_request->>'expectedRevision')::bigint;
    v_idem := (p_request->>'idempotencyKey')::uuid;
    v_received_at := (p_request->>'receivedAt')::timestamptz;
    v_identity := (p_request->>'identityVerified')::boolean;
  exception when data_exception then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end;
  select * into v_proof from reel_private.operator_proof
    where proof_hash = extensions.digest(p_proof::text, 'sha256');
  -- Lock the pending proposer alongside the actor (fault pattern),
  -- so proposal validity cannot race a registry change.
  if v_op in ('restrict', 'lift', 'shorten') and v_target is not null then
    select proposer_id into v_proposer
      from reel_private.account_action_proposal
     where account_id = v_target and state = 'pending';
  end if;
  v_actor := reel_private.operator_authorize(
    p_proof, p_request, v_action_name, v_proposer);
  select revision into v_actor_revision
    from reel_private.operator_account where id = v_actor.operator_id;

  if v_target is null or v_idem is null
     or not coalesce(case v_op
       when 'status' then v_reason = 'account_viewed'
         and p_request = jsonb_build_object('action', v_action_name,
           'operation', v_op, 'targetId', v_target,
           'idempotencyKey', v_idem, 'reasonCode', v_reason)
       when 'restrict' then
         v_level in ('warning', 'hours_24', 'days_7', 'days_30',
                     'indefinite')
         and v_reason in ('harassment', 'impersonation',
           'safety_violation', 'spam_abuse', 'meeting_abuse',
           'service_abuse', 'other')
         and (v_reason <> 'other'
              or (v_detail is not null
                  and char_length(btrim(v_detail)) between 1 and 2000))
         and (v_detail is null
              or char_length(v_detail) between 1 and 2000)
         and p_request = jsonb_build_object('action', v_action_name,
           'operation', v_op, 'targetId', v_target,
           'relatedReportId', v_related_report, 'level', v_level,
           'idempotencyKey', v_idem, 'reasonCode', v_reason,
           'reasonDetail', v_detail)
       when 'lift' then v_restriction_id is not null
         and v_expected is not null and v_expected >= 1
         and v_reason is not null
         and char_length(v_reason) between 1 and 64
         and v_reason ~ '^[a-z]' and v_reason !~ '[^a-z0-9_]'
         and (v_detail is null
              or char_length(v_detail) between 1 and 2000)
         and p_request = jsonb_build_object('action', v_action_name,
           'operation', v_op, 'targetId', v_target,
           'restrictionId', v_restriction_id,
           'expectedRevision', v_expected,
           'idempotencyKey', v_idem, 'reasonCode', v_reason,
           'reasonDetail', v_detail)
       when 'shorten' then v_restriction_id is not null
         and v_expected is not null and v_expected >= 1
         and v_new_level in ('hours_24', 'days_7', 'days_30')
         and v_reason is not null
         and char_length(v_reason) between 1 and 64
         and v_reason ~ '^[a-z]' and v_reason !~ '[^a-z0-9_]'
         and (v_detail is null
              or char_length(v_detail) between 1 and 2000)
         and p_request = jsonb_build_object('action', v_action_name,
           'operation', v_op, 'targetId', v_target,
           'restrictionId', v_restriction_id,
           'expectedRevision', v_expected, 'newLevel', v_new_level,
           'idempotencyKey', v_idem, 'reasonCode', v_reason,
           'reasonDetail', v_detail)
       when 'appeal_register' then v_restriction_id is not null
         and v_received_at is not null and v_identity is true
         and v_grounds_code is not null
         and char_length(v_grounds_code) between 1 and 64
         and v_grounds_code ~ '^[a-z]'
         and v_grounds_code !~ '[^a-z0-9_]'
         and v_grounds_detail is not null
         and char_length(btrim(v_grounds_detail)) between 1 and 2000
         and (v_exception is null
              or v_exception in ('material_error', 'new_evidence'))
         and p_request = jsonb_build_object('action', v_action_name,
           'operation', v_op, 'targetId', v_target,
           'restrictionId', v_restriction_id,
           'receivedAt', p_request->>'receivedAt',
           'identityVerified', v_identity,
           'groundsCode', v_grounds_code,
           'groundsDetail', v_grounds_detail,
           'exceptionReasonCode', v_exception,
           'idempotencyKey', v_idem)
       when 'appeal_decide' then v_appeal_id is not null
         and v_expected is not null and v_expected >= 1
         and v_decision in ('upheld', 'shortened', 'lifted')
         and ((v_decision = 'shortened')
              = coalesce(v_new_level in ('hours_24', 'days_7', 'days_30'), false))
         and v_reason is not null
         and char_length(v_reason) between 1 and 64
         and v_reason ~ '^[a-z]' and v_reason !~ '[^a-z0-9_]'
         and (v_detail is null
              or char_length(v_detail) between 1 and 2000)
         and p_request = jsonb_build_object('action', v_action_name,
           'operation', v_op, 'targetId', v_target,
           'appealId', v_appeal_id,
           'expectedRevision', v_expected,
           'decision', v_decision, 'newLevel', v_new_level,
           'idempotencyKey', v_idem, 'reasonCode', v_reason,
           'reasonDetail', v_detail)
       end, false) then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;

  v_receipt := reel_private.operator_replay(
    v_actor.operator_id, v_action_name, v_target, v_idem, p_request);
  if v_receipt is not null then
    if v_op = 'status' then
      raise sqlstate 'PT409' using message = 'IDEMPOTENCY_CONFLICT';
    end if;
    return v_receipt;
  end if;

  if v_op = 'restrict' and v_related_report is not null then
    select * into r from reel_private.safety_report
      where id = v_related_report for update;
    if not found or r.target <> v_target then
      raise sqlstate 'PT403' using message = 'FORBIDDEN';
    end if;
    if r.state = 'rejected' then
      raise sqlstate 'PT409' using message = 'STATE_CONFLICT';
    end if;
  end if;
  -- OD-S4-04 separation for every account operation, proposer and
  -- confirmer alike: the review side, a reporter against this
  -- account, and the account itself never enforce or inspect it.
  if reel_private.operator_own_account(v_actor.operator_id) = v_target
     or reel_private.operator_reviewed_account(
          v_actor.operator_id, v_target)
     or exists (select from reel_private.safety_report h
          where h.target = v_target
            and h.reporter = reel_private.operator_own_account(
                  v_actor.operator_id)) then
    raise sqlstate 'PT403' using message = 'FORBIDDEN';
  end if;

  select access_revoked into v_revoked from reel_private.account_guard
    where principal_id = v_target for update;
  if not found then
    raise sqlstate 'PT403' using message = 'FORBIDDEN';
  end if;
  select account_state into v_state from reel_private.user_account
    where id = v_target for update;
  if not found then
    raise sqlstate 'PT403' using message = 'FORBIDDEN';
  end if;
  if v_proof.expires_at <= clock_timestamp() then
    raise sqlstate 'PT403' using message = 'FORBIDDEN';
  end if;
  perform reel_private.operator_session(
    (select auth_user_id from reel_private.operator_account
      where id = v_actor.operator_id), v_proof.session_id);
  v_now := clock_timestamp();

  if v_op = 'status' then
    select * into x from reel_private.account_restriction
      where account_id = v_target and state = 'active';
    perform reel_private.operator_audit(v_actor, v_action_name, 'account',
      v_target, 'account_viewed', v_idem, p_request,
      coalesce(x.revision, 0), coalesce(x.revision, 0), null, 'viewed');
    return jsonb_build_object('targetId', v_target,
      'accountState', v_state,
      'restriction', case when x.id is null then null
        else reel_private.account_restriction_summary(x) end,
      'warnings', coalesce((select jsonb_agg(
          reel_private.account_restriction_summary(w)
          order by w.restricted_at, w.id)
        from reel_private.account_restriction w
        where w.account_id = v_target and w.state = 'recorded'),
        '[]'::jsonb),
      'pendingProposal', (select
          reel_private.account_action_proposal_summary(pp)
        from reel_private.account_action_proposal pp
        where pp.account_id = v_target and pp.state = 'pending'),
      'appeals', coalesce((select jsonb_agg(
          reel_private.account_appeal_summary(aa)
          order by aa.created_at, aa.id)
        from reel_private.account_restriction_appeal aa
        where aa.account_id = v_target), '[]'::jsonb));
  end if;

  -- Two-person kinds: indefinite restrict, manual lift, shorten.
  v_kind := case
    when v_op = 'restrict' and v_level = 'indefinite'
      then 'restrict_indefinite'
    when v_op = 'lift' then 'lift'
    when v_op = 'shorten' then 'shorten' end;

  if v_kind is not null then
    select * into p from reel_private.account_action_proposal
      where account_id = v_target and state = 'pending' for update;
    if not found or not reel_private.account_action_proposal_valid(p) then
      if found then
        -- Stale proposal (role/permission/epoch changed): supersede
        -- it and let this caller become the new proposer. The appeal
        -- link, if any, carries over so the outcome stays traceable.
        update reel_private.account_action_proposal
           set state = 'superseded', decided_at = v_now
         where id = p.id;
      end if;
      -- Validate the underlying state before proposing, so a
      -- proposal never promises an impossible action.
      if v_kind = 'restrict_indefinite' then
        if v_revoked or v_state <> 'normal' then
          raise sqlstate 'PT409' using message = 'STATE_CONFLICT';
        end if;
      else
        select * into x from reel_private.account_restriction
          where id = v_restriction_id and account_id = v_target
          for update;
        if not found then
          raise sqlstate 'PT403' using message = 'FORBIDDEN';
        end if;
        if x.revision <> v_expected or x.state <> 'active' then
          raise sqlstate 'PT409' using message = 'STATE_CONFLICT';
        end if;
        if v_kind = 'shorten'
           and not (x.restricted_at + case v_new_level
                      when 'hours_24' then interval '24 hours'
                      when 'days_7' then interval '7 days'
                      else interval '30 days' end
                    < coalesce(x.expires_at, 'infinity'::timestamptz)) then
          raise sqlstate 'PT409' using message = 'STATE_CONFLICT';
        end if;
      end if;
      insert into reel_private.account_action_proposal(
        account_id, kind, restriction_id, related_report_id,
        reason_code, reason_detail, new_level,
        expected_restriction_revision, appeal_id, proposer_id,
        proposer_revision, policy_epoch)
      values (v_target, v_kind,
        case when v_kind = 'restrict_indefinite' then null
             else v_restriction_id end,
        case when v_kind = 'restrict_indefinite'
             then v_related_report end,
        v_reason, v_detail,
        case when v_kind = 'shorten' then v_new_level end,
        case when v_kind = 'restrict_indefinite' then null
             else v_expected end,
        case when p.id is not null then p.appeal_id end,
        v_actor.operator_id, v_actor_revision,
        (select epoch from reel_private.account_action_policy where id))
      returning * into p;
      v_audit_reason := case v_kind
        when 'restrict_indefinite' then 'account_restricted'
        when 'lift' then 'account_lifted'
        else 'account_shortened' end;
      perform reel_private.operator_audit(v_actor, v_action_name,
        'account', v_target, v_audit_reason, v_idem, p_request,
        coalesce(v_expected, 0), coalesce(v_expected, 0), null,
        'proposed');
      return jsonb_build_object('result', 'proposed',
        'revision', coalesce(v_expected, 0),
        'proposal', reel_private.account_action_proposal_summary(p));
    end if;
    -- Confirmation path: a different account_admin repeating the
    -- exact proposed terms.
    if p.proposer_id = v_actor.operator_id then
      raise sqlstate 'PT403' using message = 'FORBIDDEN';
    end if;
    if p.kind <> v_kind
       or p.reason_code <> v_reason
       or p.reason_detail is distinct from v_detail
       or (v_kind = 'restrict_indefinite'
           and p.related_report_id is distinct from v_related_report)
       or (v_kind <> 'restrict_indefinite'
           and (p.restriction_id <> v_restriction_id
                or p.expected_restriction_revision <> v_expected))
       or (v_kind = 'shorten' and p.new_level <> v_new_level) then
      raise sqlstate 'PT409' using message = 'STATE_CONFLICT';
    end if;
    if v_kind = 'restrict_indefinite' then
      if v_revoked or v_state <> 'normal' then
        raise sqlstate 'PT409' using message = 'STATE_CONFLICT';
      end if;
      insert into reel_private.account_restriction(
        account_id, related_report_id, reason_code, reason_detail,
        level, restricted_by_operator_id, confirmed_by_operator_id,
        restricted_at, expires_at, notified_at)
      values (v_target, v_related_report, v_reason, v_detail,
        'indefinite', p.proposer_id, v_actor.operator_id,
        v_now, null, v_now)
      returning * into x;
      perform reel_private.change_account_guard(v_target, false);
      perform reel_private.inbox_preserve_existing_appointment(v_target);
      update reel_private.user_account set account_state = 'restricted'
        where id = v_target;
      perform reel_private.account_restriction_notice_enqueue(
        'safety.restriction.noticed', x);
      v_audit_reason := 'account_restricted';
    else
      select * into x from reel_private.account_restriction
        where id = v_restriction_id and account_id = v_target
        for update;
      if not found then
        raise sqlstate 'PT403' using message = 'FORBIDDEN';
      end if;
      if x.revision <> v_expected or x.state <> 'active' then
        raise sqlstate 'PT409' using message = 'STATE_CONFLICT';
      end if;
      if v_kind = 'lift' then
        update reel_private.account_restriction
           set state = 'lifted', lifted_at = v_now,
               lifted_by_operator_id = v_actor.operator_id,
               confirmed_by_operator_id = p.proposer_id,
               lift_kind = 'operator', lift_reason_code = v_reason,
               revision = revision + 1
         where id = v_restriction_id
         returning * into x;
        if v_state = 'restricted' and not v_revoked then
          perform reel_private.change_account_guard(v_target, false);
          perform reel_private.inbox_preserve_existing_appointment(
            v_target);
          update reel_private.user_account set account_state = 'normal'
            where id = v_target;
        end if;
        perform reel_private.account_restriction_notice_enqueue(
          'safety.restriction.lifted', x);
        v_audit_reason := 'account_lifted';
      else
        if not (x.restricted_at + case v_new_level
                  when 'hours_24' then interval '24 hours'
                  when 'days_7' then interval '7 days'
                  else interval '30 days' end
                < coalesce(x.expires_at, 'infinity'::timestamptz)) then
          raise sqlstate 'PT409' using message = 'STATE_CONFLICT';
        end if;
        -- A shortened expiry already in the past is released by the
        -- lifecycle Worker expiry path, exactly once, as usual.
        update reel_private.account_restriction
           set level = v_new_level,
               expires_at = restricted_at + case v_new_level
                 when 'hours_24' then interval '24 hours'
                 when 'days_7' then interval '7 days'
                 else interval '30 days' end,
               confirmed_by_operator_id = p.proposer_id,
               revision = revision + 1
         where id = v_restriction_id
         returning * into x;
        perform reel_private.account_restriction_notice_enqueue(
          'safety.restriction.shortened', x);
        v_audit_reason := 'account_shortened';
      end if;
    end if;
    update reel_private.account_action_proposal
       set state = 'applied',
           confirmed_by_operator_id = v_actor.operator_id,
           decided_at = v_now
     where id = p.id;
    perform reel_private.operator_audit(v_actor, v_action_name,
      'account', v_target, v_audit_reason, v_idem, p_request,
      coalesce(v_expected, 0), x.revision, null, 'applied');
    return jsonb_build_object('result', 'applied',
      'revision', x.revision,
      'restriction', reel_private.account_restriction_summary(x));
  end if;

  if v_op = 'restrict' then
    -- Warning / fixed-term: one account_admin (Q13/OD-A5).
    if v_level = 'warning' then
      if v_revoked or v_state not in ('normal', 'restricted') then
        raise sqlstate 'PT409' using message = 'STATE_CONFLICT';
      end if;
    elsif v_revoked or v_state <> 'normal' then
      raise sqlstate 'PT409' using message = 'STATE_CONFLICT';
    end if;
    insert into reel_private.account_restriction(
      account_id, related_report_id, reason_code, reason_detail,
      level, restricted_by_operator_id, restricted_at, expires_at,
      notified_at, state)
    values (v_target, v_related_report, v_reason, v_detail,
      v_level, v_actor.operator_id, v_now,
      case v_level
        when 'hours_24' then v_now + interval '24 hours'
        when 'days_7' then v_now + interval '7 days'
        when 'days_30' then v_now + interval '30 days' end,
      v_now,
      case when v_level = 'warning' then 'recorded' else 'active' end)
    returning * into x;
    if v_level <> 'warning' then
      perform reel_private.change_account_guard(v_target, false);
      perform reel_private.inbox_preserve_existing_appointment(v_target);
      update reel_private.user_account set account_state = 'restricted'
        where id = v_target;
    end if;
    perform reel_private.account_restriction_notice_enqueue(
      'safety.restriction.noticed', x);
    perform reel_private.operator_audit(v_actor, v_action_name,
      'account', v_target, 'account_restricted', v_idem, p_request,
      0, x.revision, null, 'applied');
    return jsonb_build_object('result', 'applied',
      'revision', x.revision,
      'restriction', reel_private.account_restriction_summary(x));
  end if;

  if v_op = 'appeal_register' then
    select * into x from reel_private.account_restriction
      where id = v_restriction_id and account_id = v_target for update;
    if not found or x.state = 'recorded' then
      raise sqlstate 'PT403' using message = 'FORBIDDEN';
    end if;
    -- Filed within 30 days of notice, unless the material-error /
    -- new-evidence exception is claimed (Q16). Receipt is a support
    -- channel fact: it cannot precede the restriction or the future.
    if v_received_at < x.restricted_at or v_received_at > v_now
       or (v_received_at > coalesce(x.notified_at, x.restricted_at)
             + interval '30 days'
           and v_exception is null) then
      raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
    end if;
    if exists (select from reel_private.account_restriction_appeal
        where restriction_id = v_restriction_id
          and state = 'received') then
      raise sqlstate 'PT409' using message = 'STATE_CONFLICT';
    end if;
    insert into reel_private.account_restriction_appeal(
      restriction_id, account_id, received_at, identity_verified,
      grounds_code, grounds_detail, exception_reason_code,
      registered_by_operator_id)
    values (v_restriction_id, v_target, v_received_at, v_identity,
      v_grounds_code, v_grounds_detail, v_exception,
      v_actor.operator_id)
    returning * into a;
    perform reel_private.operator_audit(v_actor, v_action_name,
      'account', v_target, 'appeal_registered', v_idem, p_request,
      0, a.revision, null, 'applied');
    return jsonb_build_object('result', 'applied',
      'revision', a.revision,
      'appeal', reel_private.account_appeal_summary(a));
  end if;

  -- appeal_decide: independent review (Q16). The reviewer is never
  -- the restrictor, confirmer, lifter, report reviewer or reporter.
  select * into a from reel_private.account_restriction_appeal
    where id = v_appeal_id and account_id = v_target for update;
  if not found then
    raise sqlstate 'PT403' using message = 'FORBIDDEN';
  end if;
  if a.revision <> v_expected or a.state <> 'received' then
    raise sqlstate 'PT409' using message = 'STATE_CONFLICT';
  end if;
  select * into x from reel_private.account_restriction
    where id = a.restriction_id for update;
  if v_actor.operator_id in (x.restricted_by_operator_id,
        x.confirmed_by_operator_id, x.lifted_by_operator_id) then
    raise sqlstate 'PT403' using message = 'FORBIDDEN';
  end if;
  if v_decision in ('shortened', 'lifted') then
    if x.state <> 'active' then
      raise sqlstate 'PT409' using message = 'STATE_CONFLICT';
    end if;
    if v_decision = 'shortened'
       and not (x.restricted_at + case v_new_level
                  when 'hours_24' then interval '24 hours'
                  when 'days_7' then interval '7 days'
                  else interval '30 days' end
                < coalesce(x.expires_at, 'infinity'::timestamptz)) then
      raise sqlstate 'PT409' using message = 'STATE_CONFLICT';
    end if;
    if exists (select from reel_private.account_action_proposal
        where account_id = v_target and state = 'pending') then
      raise sqlstate 'PT409' using message = 'STATE_CONFLICT';
    end if;
  end if;
  update reel_private.account_restriction_appeal
     set state = 'decided', reviewer_operator_id = v_actor.operator_id,
         decision = v_decision, new_level = v_new_level,
         decided_at = v_now, revision = revision + 1
   where id = v_appeal_id
   returning * into a;
  if v_decision in ('shortened', 'lifted') then
    -- Execution still needs a second account_admin (Q13): the appeal
    -- reviewer proposes, another operator confirms via lift/shorten.
    insert into reel_private.account_action_proposal(
      account_id, kind, restriction_id, reason_code, reason_detail,
      new_level, expected_restriction_revision, appeal_id,
      proposer_id, proposer_revision, policy_epoch)
    values (v_target,
      case when v_decision = 'lifted' then 'lift' else 'shorten' end,
      x.id, v_reason, v_detail, v_new_level, x.revision, a.id,
      v_actor.operator_id, v_actor_revision,
      (select epoch from reel_private.account_action_policy where id))
    returning * into p;
  end if;
  perform reel_private.account_restriction_notice_enqueue(
    'safety.appeal.decided', x);
  v_audit_reason := 'appeal_' || v_decision;
  perform reel_private.operator_audit(v_actor, v_action_name,
    'account', v_target, v_audit_reason, v_idem, p_request,
    v_expected, a.revision, null,
    case when v_decision = 'upheld' then 'applied'
         else 'proposed' end);
  return jsonb_build_object(
    'result', case when v_decision = 'upheld' then 'applied'
                   else 'proposed' end,
    'revision', a.revision,
    'appeal', reel_private.account_appeal_summary(a),
    'proposal', case when p.id is null then null
      else reel_private.account_action_proposal_summary(p) end);
end;
$$;

-- Q16 notice surface: the account reads its own sanction reason,
-- level, period and appeal method/deadline. Reporter identity, the
-- related report and the operator's internal detail never appear.
create function public.account_restriction_notice()
returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
begin
  v_actor := reel_private.formation_actor_account();
  perform reel_private.formation_lock_guards(array[v_actor], false);
  perform reel_private.formation_require_safety(v_actor);
  return jsonb_build_object('data', jsonb_build_object(
    'accountState', (select account_state
      from reel_private.user_account where id = v_actor),
    'restrictions', coalesce((select jsonb_agg(
        jsonb_build_object(
          'restrictionId', x.id, 'state', x.state, 'level', x.level,
          'reasonCode', x.reason_code,
          'restrictedAt', x.restricted_at, 'expiresAt', x.expires_at,
          'notifiedAt', x.notified_at,
          'appealDeadlineAt', coalesce(x.notified_at, x.restricted_at)
            + interval '30 days',
          'liftedAt', x.lifted_at)
        order by x.restricted_at desc, x.id desc)
      from (select * from reel_private.account_restriction
             where account_id = v_actor
             order by restricted_at desc, id desc limit 20) x),
      '[]'::jsonb),
    'appeals', coalesce((select jsonb_agg(
        jsonb_build_object(
          'appealId', a.id, 'restrictionId', a.restriction_id,
          'state', a.state, 'receivedAt', a.received_at,
          'decision', a.decision, 'decidedAt', a.decided_at)
        order by a.created_at desc, a.id desc)
      from (select * from reel_private.account_restriction_appeal
             where account_id = v_actor
             order by created_at desc, id desc limit 20) a),
      '[]'::jsonb),
    'appealMethod', '고객지원 채널로 본인확인과 이의제기 근거를 제출해 주세요. 통지 후 30일 이내 접수할 수 있어요.'));
end;
$$;

-- ---------------------------------------------------------------------
-- Q25: fault re-determination, at most once after the initial
-- operator verdict. The proposal artifact gains kind/verdict/grounds
-- so every re-determination direction uses the same two-person
-- confirmation as an initial fault verdict. Completed money
-- movement is never directly changed: a refund already issued stays
-- issued and a clawback review case is opened instead; a held
-- obligation follows the new verdict through the existing refund
-- path. Adjudication and settlement lines become append-only at
-- the database level, not only by writer convention.
-- ---------------------------------------------------------------------
alter table reel_private.fault_proposal
  add column proposal_kind text not null default 'fault'
    check (proposal_kind in ('fault', 'redetermination')),
  add column verdict text not null default 'absent_fault'
    check (verdict in ('attended', 'absent_excused', 'absent_fault')),
  add column grounds text
    check (grounds in ('new_evidence', 'clear_error')),
  add constraint fault_proposal_shape check (
    (proposal_kind = 'fault' and verdict = 'absent_fault'
       and grounds is null)
    or (proposal_kind = 'redetermination' and grounds is not null));

create or replace function reel_private.prevent_duplicate_review()
returns trigger language plpgsql set search_path = '' as $$
begin
  -- Common cap for every writer: the initial operator verdict
  -- plus at most one re-determination (Q25). Which of the two a
  -- call may write is each entry point's own contract:
  -- meeting_settlement_review allows only the first,
  -- meeting_settlement_redetermine only the second.
  if (select count(*) from reel_private.attendance_adjudication
       where meeting_id = new.meeting_id
         and account_id = new.account_id
         and basis = 'operator_review') >= 2 then
    raise sqlstate 'PT409' using message = 'STATE_CONFLICT';
  end if;
  return new;
end;
$$;

-- The initial-verdict writer (.034 body, moved to reel_private in
-- .038) gains the once-only guard the relaxed trigger no longer
-- provides on its own: a fault verdict leaves the obligation and
-- case held, so without this check a duplicate initial call would
-- write the second operator verdict that Q25 reserves for the
-- two-person re-determination path. Everything else is unchanged.
create or replace function reel_private.meeting_settlement_review(
  p_application_id uuid, p_account_id uuid, p_verdict text
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_meeting reel_private.meeting%rowtype;
declare v_case reel_private.settlement_case%rowtype;
declare v_latest reel_private.attendance_adjudication%rowtype;
declare v_obligation reel_private.payment_obligation%rowtype;
declare v_case_found boolean;
declare v_now timestamptz;
begin
  if p_application_id is null or p_account_id is null
     or p_verdict is null
     or p_verdict not in ('attended', 'absent_excused',
                          'absent_fault') then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_meeting := reel_private.meeting_anchor_lock(p_application_id);
  if not exists (select 1
      from reel_private.meeting_participant mp
      where mp.meeting_id = v_meeting.id
        and mp.account_id = p_account_id) then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  -- The initial operator verdict is once per participant. Q25
  -- re-determination has its own two-person path
  -- (review_redetermination_case); this entry point must never
  -- act as a second verdict. The anchor lock above serializes
  -- both paths per meeting, and the prevent_duplicate_review
  -- trigger remains the common cap on total operator verdicts.
  if exists (select from reel_private.attendance_adjudication
      where meeting_id = v_meeting.id
        and account_id = p_account_id
        and basis = 'operator_review') then
    raise sqlstate 'PT409' using message = 'STATE_CONFLICT';
  end if;
  -- Only a held obligation in an open case can receive an operator verdict.
  -- A paid attendee must never acquire a forfeit record after refund.
  if not exists (
    select 1 from reel_private.settlement_case c
    join reel_private.payment_obligation o
      on o.application_reservation_id = c.application_reservation_id
    where c.application_reservation_id = v_meeting.application_reservation_id
      and c.status = 'held_external_review' and o.account_id = p_account_id
      and o.status = 'held'
  ) then
    raise sqlstate 'PT409' using message = 'INVALID_STATE';
  end if;
  v_now := clock_timestamp();
  select * into v_latest
  from reel_private.attendance_adjudication
  where meeting_id = v_meeting.id and account_id = p_account_id
  order by version desc limit 1 for update;
  insert into reel_private.attendance_adjudication(
      meeting_id, account_id, version, status, basis,
      provisional, notified_at)
    values (v_meeting.id, p_account_id,
            coalesce(v_latest.version, 0) + 1, p_verdict,
            'operator_review', false, v_now)
    returning * into v_latest;
  if p_verdict = 'attended' then
    update reel_private.meeting_participant
      set attended_at = coalesce(attended_at, v_now)
    where meeting_id = v_meeting.id
      and account_id = p_account_id;
  end if;
  select * into v_obligation
  from reel_private.payment_obligation
  where application_reservation_id
          = v_meeting.application_reservation_id
    and account_id = p_account_id
  for update;
  if v_obligation.id is not null
     and v_obligation.status in ('paid', 'held') then
    if p_verdict in ('attended', 'absent_excused') then
      perform reel_private.payment_create_refund(
        v_obligation, 'attendance_refund');
    else
      update reel_private.payment_obligation
        set status = 'held',
            held_reason = 'attendance_adjudication',
            revision = revision + 1, updated_at = v_now
      where id = v_obligation.id;
    end if;
  end if;
  select * into v_case from reel_private.settlement_case
    where application_reservation_id
            = v_meeting.application_reservation_id
    for update;
  v_case_found := found;
  if p_verdict = 'absent_fault' then
    -- Interest from/to a finally-absent person is void
    -- (P0-B 06 section 3.3); friendships are not auto-deleted.
    update reel_private.meeting_interest
      set status = 'invalidated'
    where meeting_id = v_meeting.id and status = 'sent'
      and (sender_id = p_account_id
           or recipient_id = p_account_id);
  end if;
  if v_case_found then
    update reel_private.settlement_case set
      status = case
        when exists (select 1
            from reel_private.payment_obligation o
            where o.application_reservation_id
                    = v_meeting.application_reservation_id
              and o.status = 'held')
          then 'held_external_review'
        else 'closed' end,
      fault_account_id = case
        when p_verdict = 'absent_fault' then p_account_id
        else fault_account_id end,
      victim_distribution = case
        when p_verdict = 'absent_fault'
          then 'equal_split_victim_team'
        else victim_distribution end,
      victim_team_id = case
        when p_verdict = 'absent_fault' then (
          select distinct mp.team_id
          from reel_private.meeting_participant mp
          where mp.meeting_id = v_meeting.id
            and mp.team_id <> (
              select team_id
              from reel_private.meeting_participant
              where meeting_id = v_meeting.id
                and account_id = p_account_id))
        else victim_team_id end,
      updated_at = v_now
    where id = v_case.id
    returning * into v_case;
    perform reel_private.record_settlement_refunds(v_case.id);
    if p_verdict = 'absent_fault' then
      insert into reel_private.settlement_line(
          settlement_case_id, account_id, obligation_id,
          kind, adjudication_version)
        select v_case.id, p_account_id, v_obligation.id,
               'forfeit_record', v_latest.version
        where v_obligation.id is not null
        on conflict (settlement_case_id, account_id, kind,
                     adjudication_version) do nothing;
    end if;
  end if;
  return jsonb_build_object('data', jsonb_build_object(
    'applicationId', v_meeting.application_id,
    'reunionProposalId', v_meeting.reunion_proposal_id,
    'verdict', p_verdict,
    'adjudicationVersion', v_latest.version,
    'settlementStatus', v_case.status,
    'victimDistribution', v_case.victim_distribution));
end $$;

create function reel_private.reject_adjudication_change()
returns trigger language plpgsql set search_path = '' as $$
begin
  raise sqlstate 'PT403' using message = 'ADJUDICATION_APPEND_ONLY';
end;
$$;
create trigger attendance_adjudication_append_only
  before update or delete or truncate
  on reel_private.attendance_adjudication
  for each statement
  execute function reel_private.reject_adjudication_change();
create trigger settlement_line_append_only
  before update or delete or truncate
  on reel_private.settlement_line
  for each statement
  execute function reel_private.reject_adjudication_change();

alter table reel_private.reconciliation_case
  drop constraint reconciliation_case_kind_check,
  add constraint reconciliation_case_kind_check check (kind in (
    'late_approval_disposition_pending', 'amount_mismatch',
    'unknown_approval', 'confirm_after_start_pending',
    'refund_unknown_escalation', 'settlement_review_overdue',
    'redetermination_clawback'));

-- A participant is re-determinable exactly when one operator verdict
-- exists. The case may already be closed and the obligation already
-- refunded; money handling is decided in the writer below.
create function reel_private.redeterminable(
  s reel_private.settlement_case, p_account uuid)
returns boolean language sql stable set search_path = '' as $$
  select s.status in ('held_external_review', 'closed')
    and exists (select from reel_private.meeting m
      join reel_private.meeting_participant mp
        on mp.meeting_id = m.id and mp.account_id = p_account
      where m.application_reservation_id
              = s.application_reservation_id)
    and (select count(*) from reel_private.attendance_adjudication a
          join reel_private.meeting m on m.id = a.meeting_id
         where m.application_reservation_id
                 = s.application_reservation_id
           and a.account_id = p_account
           and a.basis = 'operator_review') = 1;
$$;

create function reel_private.meeting_settlement_redetermine(
  p_anchor_id uuid, p_account_id uuid, p_verdict text)
returns jsonb language plpgsql volatile set search_path = '' as $$
declare
  v_meeting reel_private.meeting%rowtype;
  v_case reel_private.settlement_case%rowtype;
  v_latest reel_private.attendance_adjudication%rowtype;
  v_prior_verdict text;
  v_obligation reel_private.payment_obligation%rowtype;
  v_now timestamptz := clock_timestamp();
begin
  if p_anchor_id is null or p_account_id is null
     or p_verdict not in ('attended', 'absent_excused', 'absent_fault') then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_meeting := reel_private.meeting_anchor_lock(p_anchor_id);
  if not exists (select 1 from reel_private.meeting_participant mp
      where mp.meeting_id = v_meeting.id
        and mp.account_id = p_account_id) then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  select * into v_case from reel_private.settlement_case
    where application_reservation_id
            = v_meeting.application_reservation_id
    for update;
  if not found
     or not reel_private.redeterminable(v_case, p_account_id) then
    raise sqlstate 'PT409' using message = 'STATE_CONFLICT';
  end if;
  select a.status into v_prior_verdict
    from reel_private.attendance_adjudication a
   where a.meeting_id = v_meeting.id and a.account_id = p_account_id
     and a.basis = 'operator_review'
   order by a.version desc limit 1;
  if v_prior_verdict = p_verdict then
    raise sqlstate 'PT409' using message = 'STATE_CONFLICT';
  end if;
  select * into v_latest from reel_private.attendance_adjudication
    where meeting_id = v_meeting.id and account_id = p_account_id
    order by version desc limit 1 for update;
  insert into reel_private.attendance_adjudication(
      meeting_id, account_id, version, status, basis,
      provisional, notified_at)
    values (v_meeting.id, p_account_id,
            coalesce(v_latest.version, 0) + 1, p_verdict,
            'operator_review', false, v_now)
    returning * into v_latest;
  if p_verdict = 'attended' then
    update reel_private.meeting_participant
      set attended_at = coalesce(attended_at, v_now)
    where meeting_id = v_meeting.id and account_id = p_account_id;
  end if;
  if p_verdict = 'absent_fault' then
    update reel_private.meeting_interest
      set status = 'invalidated'
    where meeting_id = v_meeting.id and status = 'sent'
      and (sender_id = p_account_id or recipient_id = p_account_id);
  end if;
  select * into v_obligation from reel_private.payment_obligation
    where application_reservation_id
            = v_meeting.application_reservation_id
      and account_id = p_account_id
    for update;
  if v_obligation.id is not null then
    if p_verdict in ('attended', 'absent_excused') then
      if v_obligation.status in ('paid', 'held') then
        perform reel_private.payment_create_refund(
          v_obligation, 'attendance_refund');
      end if;
      -- refund_pending/refunded: the completed or in-flight refund
      -- already matches the new verdict; nothing moves again.
    else
      if v_obligation.status = 'paid' then
        update reel_private.payment_obligation
          set status = 'held',
              held_reason = 'attendance_adjudication',
              revision = revision + 1, updated_at = v_now
        where id = v_obligation.id;
      elsif v_obligation.status in ('refund_pending', 'refunded') then
        -- Completed/in-flight money movement is never directly
        -- changed (Q25); recovery is a separate review case.
        insert into reel_private.reconciliation_case(
            kind, obligation_id, dedupe_key)
          values ('redetermination_clawback', v_obligation.id,
            'redetermine-clawback:' || v_obligation.id::text)
          on conflict (dedupe_key) do nothing;
      end if;
    end if;
  end if;
  update reel_private.settlement_case set
    status = case
      when p_verdict = 'absent_fault' then 'held_external_review'
      when exists (select 1 from reel_private.payment_obligation o
          where o.application_reservation_id
                  = v_meeting.application_reservation_id
            and o.status = 'held')
        then 'held_external_review'
      else 'closed' end,
    fault_account_id = case
      when p_verdict = 'absent_fault' then p_account_id
      when fault_account_id = p_account_id then null
      else fault_account_id end,
    victim_distribution = case
      when p_verdict = 'absent_fault'
        then 'equal_split_victim_team'
      when fault_account_id = p_account_id then null
      else victim_distribution end,
    victim_team_id = case
      when p_verdict = 'absent_fault' then (
        select distinct mp.team_id
        from reel_private.meeting_participant mp
        where mp.meeting_id = v_meeting.id
          and mp.team_id <> (
            select team_id from reel_private.meeting_participant
            where meeting_id = v_meeting.id
              and account_id = p_account_id))
      when fault_account_id = p_account_id then null
      else victim_team_id end,
    adjudication_version = v_latest.version,
    updated_at = v_now
  where id = v_case.id
  returning * into v_case;
  perform reel_private.record_settlement_refunds(v_case.id);
  if p_verdict = 'absent_fault' and v_obligation.id is not null then
    insert into reel_private.settlement_line(
        settlement_case_id, account_id, obligation_id,
        kind, adjudication_version)
      values (v_case.id, p_account_id, v_obligation.id,
        'forfeit_record', v_latest.version)
      on conflict (settlement_case_id, account_id, kind,
                   adjudication_version) do nothing;
  end if;
  return jsonb_build_object('data', jsonb_build_object(
    'applicationId', v_meeting.application_id,
    'reunionProposalId', v_meeting.reunion_proposal_id,
    'verdict', p_verdict,
    'adjudicationVersion', v_latest.version,
    'settlementStatus', v_case.status,
    'victimDistribution', v_case.victim_distribution));
end;
$$;

-- Two-person re-determination review: every direction proposes
-- first; a different settlement reviewer confirms the exact verdict
-- and grounds. The initial-verdict path keeps its own
-- once-only guard above and cannot write this second verdict.
create function reel_private.review_redetermination_case(
  s reel_private.settlement_case, actor reel_private.operator_role,
  participant uuid, p_verdict text, p_grounds text
) returns text language plpgsql set search_path = '' as $$
declare
  account uuid;
  proposal reel_private.fault_proposal;
  actor_revision bigint;
  prior_verdict text;
begin
  select mp.account_id into account
    from reel_private.meeting m
    join reel_private.meeting_participant mp on mp.meeting_id = m.id
   where m.application_reservation_id = s.application_reservation_id
     and reel_private.case_participant(s.id, mp.account_id)
           = participant;
  if account is null or not reel_private.redeterminable(s, account) then
    raise sqlstate 'PT409' using message = 'STATE_CONFLICT';
  end if;
  select a.status into prior_verdict
    from reel_private.attendance_adjudication a
    join reel_private.meeting m on m.id = a.meeting_id
   where m.application_reservation_id = s.application_reservation_id
     and a.account_id = account and a.basis = 'operator_review'
   order by a.version desc limit 1;
  if prior_verdict = p_verdict then
    raise sqlstate 'PT409' using message = 'STATE_CONFLICT';
  end if;
  select * into proposal from reel_private.fault_proposal
    where case_id = s.id and participant_id = participant
      and revision = s.revision;
  if not found or not reel_private.fault_proposal_valid(proposal)
     or proposal.proposal_kind <> 'redetermination' then
    select revision into actor_revision
      from reel_private.operator_account where id = actor.operator_id;
    update reel_private.settlement_case set updated_at = clock_timestamp()
      where id = s.id returning revision into s.revision;
    insert into reel_private.fault_proposal
      values (s.id, participant, s.revision, actor.operator_id,
        actor_revision,
        (select epoch from reel_private.settlement_review_policy
          where id),
        'redetermination', p_verdict, p_grounds);
    return 'proposed';
  end if;
  if proposal.reviewer_id = actor.operator_id then
    raise sqlstate 'PT403' using message = 'FORBIDDEN';
  end if;
  if proposal.verdict <> p_verdict or proposal.grounds <> p_grounds then
    raise sqlstate 'PT409' using message = 'STATE_CONFLICT';
  end if;
  perform reel_private.meeting_settlement_redetermine(
    coalesce(s.application_id, s.reunion_proposal_id), account,
    p_verdict);
  return 'applied';
end;
$$;

create or replace function reel_private.settlement_actions(s reel_private.settlement_case)
returns text[] language sql stable set search_path = '' as $$
  select array_remove(array[
    case when reel_private.overdue_acknowledgeable(s)
      then 'acknowledge_overdue' end,
    case when exists (select from reel_private.payment_obligation o
        where o.application_reservation_id = s.application_reservation_id
          and reel_private.reviewable(s,o.account_id)) then 'review' end,
    case when exists (select from reel_private.meeting m
        join reel_private.meeting_participant mp
          on mp.meeting_id = m.id
        where m.application_reservation_id
                = s.application_reservation_id
          and reel_private.redeterminable(s, mp.account_id))
      then 'redetermine' end
  ], null);
$$;

create or replace function reel_private.finance_queue(p_action text, p_after uuid, p_can_act boolean)
returns jsonb language sql stable set search_path = '' as $$
  with page as (
    select id, reel_private.reconciliation_summary(c) item
      from reel_private.reconciliation_case c
      where p_action = 'reconciliation.view' and c.status = 'open'
        and (p_after is null or c.id > p_after)
    union all
    select id, reel_private.settlement_summary(s)
      from reel_private.settlement_case s
      where p_action = 'settlement.view'
        and (s.status = 'held_external_review'
          or reel_private.overdue_acknowledgeable(s)
          or exists (select from reel_private.fault_proposal fp
              where fp.case_id = s.id
                and fp.proposal_kind = 'redetermination'
                and fp.revision = s.revision
                and reel_private.fault_proposal_valid(fp)))
        and (p_after is null or s.id > p_after)
    order by id limit 51
  )
  select jsonb_build_object('items', coalesce(jsonb_agg(
    case when p_can_act then item else item || '{"actions":[]}'::jsonb end order by id)
    filter (where n <= 50), '[]'::jsonb), 'nextAfterId', max(id::text) filter (where n = 50 and total > 50))
  from (select *, row_number() over(order by id) n, count(*) over() total from page) rows;
$$;

create or replace function reel_private.settlement_detail(s reel_private.settlement_case, p_actor uuid, p_can_act boolean)
returns jsonb language sql stable set search_path = '' as $$
  select reel_private.settlement_summary(s) || jsonb_build_object(
    'disputeDeadlineAt', s.dispute_deadline_at,
    'participants', coalesce((select jsonb_agg(jsonb_build_object(
      'participantId', reel_private.case_participant(s.id,mp.account_id),
      'canReview', p_can_act and reel_private.reviewable(s,mp.account_id),
      'canRedetermine', p_can_act
        and reel_private.redeterminable(s,mp.account_id),
      'operatorVerdictCount', (select count(*)
        from reel_private.attendance_adjudication a2
        where a2.meeting_id = m.id and a2.account_id = mp.account_id
          and a2.basis = 'operator_review'),
      'faultPending', proposal.reviewer_id is not null
        and (reel_private.reviewable(s,mp.account_id)
          or reel_private.redeterminable(s,mp.account_id)),
      'proposalKind', proposal.proposal_kind,
      'proposalVerdict', proposal.verdict,
      'proposalGrounds', proposal.grounds,
      'canConfirmFault', p_can_act
        and (reel_private.reviewable(s,mp.account_id)
          or reel_private.redeterminable(s,mp.account_id))
        and coalesce(proposal.reviewer_id <> p_actor, false),
      'amountKrw', o.amount_krw, 'obligationStatus', o.status,
      'payments', (select coalesce(jsonb_agg(jsonb_build_object(
        'status',p.status, 'amountKrw',p.amount_krw, 'currency',p.currency,
        'refunds', (select coalesce(jsonb_agg(jsonb_build_object('status',r.status,
          'amountKrw',r.amount_krw) order by r.created_at,r.id),'[]'::jsonb)
          from reel_private.payment_refund r where r.provider_payment_id = p.id))
        order by p.created_at,p.id),'[]'::jsonb)
        from reel_private.provider_payment p where p.obligation_id = o.id),
      'lines', (select coalesce(jsonb_agg(jsonb_build_object('kind',l.kind,
        'amountKrw',l.amount_krw) order by l.created_at,l.id),'[]'::jsonb)
        from reel_private.settlement_line l where l.settlement_case_id = s.id and l.account_id = mp.account_id),
      'evidence', (select coalesce(jsonb_agg(jsonb_build_object(
        'kind',e.kind, 'result',e.result, 'at',e.created_at) order by e.created_at,e.id),'[]'::jsonb)
        from reel_private.attendance_evidence e where e.meeting_id = m.id and e.account_id = mp.account_id),
      'adjudications', (select coalesce(jsonb_agg(jsonb_build_object(
        'status',a.status, 'basis',a.basis, 'provisional',a.provisional, 'at',a.created_at)
        order by a.version),'[]'::jsonb)
        from reel_private.attendance_adjudication a where a.meeting_id = m.id and a.account_id = mp.account_id)
    ) order by mp.account_id)
      from reel_private.meeting m join reel_private.meeting_participant mp on mp.meeting_id = m.id
      left join reel_private.payment_obligation o on o.application_reservation_id = s.application_reservation_id
        and o.account_id = mp.account_id
      left join reel_private.fault_proposal proposal on proposal.case_id = s.id
        and proposal.participant_id = reel_private.case_participant(s.id,mp.account_id)
        and proposal.revision = s.revision
        and reel_private.fault_proposal_valid(proposal)
      where m.application_reservation_id = s.application_reservation_id),'[]'::jsonb));
$$;

create or replace function public.ops_finance(p_proof uuid, p_request jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  op text := p_request->>'operation';
  action_name text := p_request->>'action';
  reason text := p_request->>'reasonCode';
  target uuid;
  participant uuid;
  expected bigint;
  idem uuid;
  actor reel_private.operator_role;
  other uuid;
  proof reel_private.operator_proof;
  s reel_private.settlement_case;
  c reel_private.reconciliation_case;
  receipt jsonb;
  detail jsonb;
  outcome text := 'applied';
  revision_after bigint;
  domain text;
  can_act boolean;
  verdict text := p_request->>'verdict';
  grounds text := p_request->>'grounds';
begin
  if not coalesce(case op
    when 'list' then action_name in ('settlement.view','reconciliation.view')
    when 'detail' then action_name in ('settlement.view','reconciliation.view')
    when 'review' then action_name = 'settlement.review'
    when 'redetermine' then action_name = 'settlement.review'
    when 'acknowledge_overdue' then action_name = 'settlement.review'
    when 'resolve' then action_name = 'reconciliation.resolve'
    end, false) then
    raise sqlstate 'PT403' using message = 'FORBIDDEN';
  end if;
  domain := split_part(action_name,'.',1);
  begin
    target := (p_request->>'targetId')::uuid;
    expected := (p_request->>'expectedRevision')::bigint;
    participant := (p_request->>'participantId')::uuid;
    idem := (p_request->>'idempotencyKey')::uuid;
  exception when data_exception then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end;
  select * into proof from reel_private.operator_proof
    where proof_hash = extensions.digest(p_proof::text, 'sha256');
  if op in ('list','detail') then
    actor := reel_private.operator_authorize(p_proof,p_request,action_name);
    can_act := exists (select from reel_private.operator_permission
      where role_name = actor.role_name and action = case domain
        when 'settlement' then 'settlement.review' else 'reconciliation.resolve' end);
  end if;
  if op = 'list' then
    if p_request <> jsonb_build_object('action',action_name,'operation',op,'afterId',p_request->>'afterId')
      or (p_request->>'afterId' is not null and p_request->>'afterId' !~ '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$') then
      raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
    end if;
    return reel_private.finance_queue(action_name,(p_request->>'afterId')::uuid,can_act);
  end if;
  if target is null or idem is null or expected is null or expected < 1
    or p_request <> (case when op = 'redetermine'
        then jsonb_build_object('action',action_name,'operation',op,'targetId',target,
          'expectedRevision',expected,'idempotencyKey',idem,'participantId',participant,
          'verdict',verdict,'grounds',grounds,'reasonCode',reason)
        else jsonb_build_object('action',action_name,'operation',op,'targetId',target,
          'expectedRevision',expected,'idempotencyKey',idem,'participantId',participant,'reasonCode',reason)
        end)
    or (op in ('review','redetermine')) <> (participant is not null)
    or not coalesce(case op
      when 'detail' then reason = 'case_viewed'
      when 'review' then reason in ('attendance_confirmed','excusing_evidence','fault_evidence')
      when 'redetermine' then verdict in ('attended','absent_excused','absent_fault')
        and grounds in ('new_evidence','clear_error')
        and reason = 'redetermination_' || grounds
      when 'resolve' then reason in ('pg_match','overdue_acknowledged')
      when 'acknowledge_overdue' then reason = 'overdue_acknowledged' end,false) then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  if (op = 'review' and reason = 'fault_evidence')
     or op = 'redetermine' then
    select reviewer_id into other from reel_private.fault_proposal
      where case_id = target and participant_id = participant and revision = expected;
  end if;
  if op <> 'detail' then
    actor := reel_private.operator_authorize(p_proof,p_request,action_name,other);
  end if;
  receipt := reel_private.operator_replay(actor.operator_id,action_name,target,idem,p_request);
  if receipt is not null then
    if op = 'detail' then raise sqlstate 'PT409' using message = 'IDEMPOTENCY_CONFLICT'; end if;
    return receipt;
  end if;

  if domain = 'settlement' then
    if op in ('review','redetermine') then
      select * into s from reel_private.settlement_case where id = target;
      if not found then raise sqlstate 'PT403' using message = 'FORBIDDEN'; end if;
      perform reel_private.meeting_anchor_lock(coalesce(s.application_id,s.reunion_proposal_id));
    end if;
    select * into s from reel_private.settlement_case where id = target for update;
    if not found then raise sqlstate 'PT403' using message = 'FORBIDDEN'; end if;
    revision_after := s.revision;
  else
    select * into c from reel_private.reconciliation_case where id = target for update;
    if not found then raise sqlstate 'PT403' using message = 'FORBIDDEN'; end if;
    revision_after := c.revision;
  end if;
  -- A lock wait must not extend either the proof or the live session.
  if proof.expires_at <= clock_timestamp() then raise sqlstate 'PT403' using message = 'FORBIDDEN'; end if;
  perform reel_private.operator_session((select auth_user_id from reel_private.operator_account
    where id = actor.operator_id),proof.session_id);
  if revision_after <> expected then raise sqlstate 'PT409' using message = 'STATE_CONFLICT'; end if;
  if op = 'detail' then
    outcome := 'viewed';
    detail := case when domain = 'settlement' then reel_private.settlement_detail(s,actor.operator_id,can_act)
      else reel_private.reconciliation_detail(c) end;
    if not can_act then detail := detail || '{"actions":[]}'::jsonb; end if;
  elsif op = 'resolve' then
    if c.status <> 'open' or not reel_private.reconciliation_verified(c)
      or (c.kind = 'settlement_review_overdue') <> (reason = 'overdue_acknowledged') then
      raise sqlstate 'PT409' using message = 'STATE_CONFLICT';
    end if;
    update reel_private.reconciliation_case set status = 'resolved', resolved_at = clock_timestamp()
      where id = target returning revision into revision_after;
  elsif op = 'acknowledge_overdue' then
    if not reel_private.overdue_acknowledgeable(s) then
      raise sqlstate 'PT409' using message = 'STATE_CONFLICT';
    end if;
    update reel_private.settlement_case set overdue_acknowledged_at = clock_timestamp()
      where id = target returning revision into revision_after;
  elsif op = 'redetermine' then
    outcome := reel_private.review_redetermination_case(
      s,actor,participant,verdict,grounds);
    select revision into revision_after from reel_private.settlement_case where id = target;
  else
    outcome := reel_private.review_financial_case(s,actor,participant,reason);
    select revision into revision_after from reel_private.settlement_case where id = target;
  end if;
  receipt := reel_private.operator_audit(actor,action_name,domain,target,reason,idem,p_request,
    expected,revision_after,null,outcome);
  return coalesce(detail,receipt);
end;
$$;

-- ---------------------------------------------------------------------
-- Q26/OD-A11: payment failure normalization. The provider adapter
-- boundary owns raw-code mapping when a real PG is approved; until
-- then ingest stores only the six approved meanings, and anything
-- unrecognized (including a missing code on a confirmed failure)
-- becomes unknown_failure. The unknown outcome remains the separate
-- intent status 'unknown' with no failure code: it never prompts or
-- creates a new payment (existing active-intent contract). Refund
-- failures keep their separate internal vocabulary and are never
-- projected to the user.
-- ---------------------------------------------------------------------
create function reel_private.payment_failure_normalize(p_code text)
returns text language sql immutable set search_path = '' as $$
  select case when p_code in ('provider_declined', 'insufficient_funds',
      'payment_expired', 'authentication_failed',
      'provider_unavailable', 'unknown_failure')
    then p_code else 'unknown_failure' end;
$$;

create function reel_private.payment_failure_guidance(p_code text)
returns text language sql immutable set search_path = '' as $$
  select case reel_private.payment_failure_normalize(p_code)
    when 'provider_declined' then '결제 수단을 확인해 주세요.'
    when 'insufficient_funds' then '결제 수단의 잔액을 확인해 주세요.'
    when 'payment_expired' then '결제 가능 시간이 지났어요.'
    when 'authentication_failed' then '결제 인증을 다시 확인해 주세요.'
    when 'provider_unavailable'
      then '잠시 후 결제 상태를 다시 확인해 주세요.'
    else '결제를 완료하지 못했어요.' end;
$$;

create function reel_private.normalize_payment_failure()
returns trigger language plpgsql set search_path = '' as $$
begin
  if new.status = 'failed' then
    new.failure_code :=
      reel_private.payment_failure_normalize(new.failure_code);
  end if;
  return new;
end;
$$;
create trigger payment_intent_failure_normalize
  before insert or update of status, failure_code
  on reel_private.payment_intent
  for each row execute function reel_private.normalize_payment_failure();

create function reel_private.normalize_refund_failure()
returns trigger language plpgsql set search_path = '' as $$
begin
  if new.status = 'failed'
     and new.failure_code not in ('account_closed',
       'permanent_failure', 'provider_refund_failed') then
    new.failure_code := 'provider_refund_failed';
  end if;
  return new;
end;
$$;
create trigger payment_refund_failure_normalize
  before insert or update of status, failure_code
  on reel_private.payment_refund
  for each row execute function reel_private.normalize_refund_failure();

-- General Meeting and paid reunion share the same failure contract:
-- normalized code plus fixed guidance, never the raw provider error.
-- Legacy stored codes are normalized on read as well.
create or replace function reel_private.payment_dto(
  p_app reel_private.application, p_viewer uuid
) returns jsonb language plpgsql stable set search_path = '' as $$
declare v_reservation reel_private.application_reservation%rowtype;
declare v_mine reel_private.payment_obligation%rowtype;
declare v_paid integer;
declare v_total integer;
begin
  select * into v_reservation
    from reel_private.application_reservation
    where application_id = p_app.id
    order by (status in ('tentative', 'confirmed')) desc, created_at desc, id desc
    limit 1;
  if not found then
    return jsonb_build_object(
      'applicationId', p_app.id,
      'applicationStatus', p_app.status,
      'reservationState', null,
      'amountKrw', 10000, 'currency', 'KRW',
      'myObligation', null, 'paidCount', 0, 'totalCount', 0,
      'paymentDeadline', null, 'confirmedAt', null,
      'graceUntil', null, 'fullRefundUntil', null);
  end if;
  select * into v_mine from reel_private.payment_obligation
    where application_reservation_id = v_reservation.id
      and account_id = p_viewer;
  select count(*) filter (where status in ('paid', 'waived')),
         count(*)
    into v_paid, v_total
  from reel_private.payment_obligation
  where application_reservation_id = v_reservation.id;
  return jsonb_build_object(
    'applicationId', p_app.id,
    'applicationStatus', p_app.status,
    'reservationState', v_reservation.status,
    'amountKrw', 10000, 'currency', 'KRW',
    'myObligation', case when v_mine.id is null then null
      else jsonb_build_object(
        'obligationId', v_mine.id, 'status', v_mine.status,
        'paidAt', v_mine.paid_at,
        'refundedAt', v_mine.refunded_at) end,
    'myIntent', (select jsonb_build_object(
        'status', i.status,
        'failureCode', case when i.status = 'failed'
          then reel_private.payment_failure_normalize(i.failure_code) end,
        'failureGuidance', case when i.status = 'failed'
          then reel_private.payment_failure_guidance(i.failure_code) end)
      from reel_private.payment_intent i
      where i.obligation_id = v_mine.id
      order by (i.status in ('created', 'processing', 'unknown')) desc,
        i.created_at desc, i.id desc limit 1),
    'paidCount', v_paid, 'totalCount', v_total,
    'paymentDeadline', v_reservation.payment_deadline,
    'confirmedAt', v_reservation.confirmed_at,
    'graceUntil', case
      when v_reservation.confirmed_at is null then null
      else least(v_reservation.confirmed_at
                   + interval '30 minutes',
                 v_reservation.starts_at) end,
    'fullRefundUntil',
      reel_private.payment_full_refund_until(v_reservation),
    'meetingStartsAt', v_reservation.starts_at,
    'meetingEndsAt', v_reservation.ends_at);
end $$;

create or replace function reel_private.reunion_payment_dto(
  p_proposal reel_private.reunion_proposal, p_actor uuid
) returns jsonb language sql stable set search_path = '' as $$
  select jsonb_build_object(
    'proposalId', p_proposal.id, 'status', p_proposal.status,
    'reservationState', r.status,
    'amountKrw', case when p_proposal.waiver_requested then 0 else 10000 end,
    'currency', 'KRW',
    'paidCount', (select count(*) from reel_private.payment_obligation
      where application_reservation_id = r.id and status = 'paid'),
    'totalCount', (select count(*) from reel_private.payment_obligation
      where application_reservation_id = r.id),
    'paymentDeadline', r.payment_deadline, 'confirmedAt', r.confirmed_at,
    'graceUntil', case when r.confirmed_at is not null then
      least(r.confirmed_at + interval '30 minutes', r.starts_at) end,
    'fullRefundUntil', reel_private.payment_full_refund_until(r),
    'meetingStartsAt', r.starts_at, 'meetingEndsAt', r.ends_at,
    'myObligation', case when o.id is not null then jsonb_build_object(
      'obligationId', o.id, 'status', o.status, 'paidAt', o.paid_at,
      'refundedAt', o.refunded_at) end,
    'myIntent', (select jsonb_build_object('intentId', i.id,
        'status', i.status,
        'failureCode', case when i.status = 'failed'
          then reel_private.payment_failure_normalize(i.failure_code) end,
        'failureGuidance', case when i.status = 'failed'
          then reel_private.payment_failure_guidance(i.failure_code) end)
      from reel_private.payment_intent i where i.obligation_id = o.id
      order by (i.status in ('created','processing','unknown')) desc,
        i.created_at desc, i.id desc limit 1))
  from (select 1) seed
  left join reel_private.application_reservation r on r.id = p_proposal.reservation_id
  left join reel_private.payment_obligation o
    on o.application_reservation_id = r.id and o.account_id = p_actor;
$$;

-- W3 Worker consumption contract: reportReview overdue is now the
-- Q14 SLA breach count (was null while no deadline was approved),
-- with urgent/first-review/final breakdowns, and restrictionAppeal
-- carries the Q16 7-day review target. Based on the .047 body; all
-- other areas are unchanged.
create or replace function reel_private.worker_backlog_areas()
returns jsonb language plpgsql stable security definer
set search_path = '' as $$
declare
  v_now timestamptz := clock_timestamp();
  v_areas jsonb;
begin
  select jsonb_build_object(
    'reservation', (
      select jsonb_build_object(
        'waiting', count(*) filter (where not due),
        'overdue', count(*) filter (where due),
        'oldestWaitingAgeSeconds', floor(extract(epoch from
          v_now - min(entered_at) filter (where not due)))::bigint,
        'oldestOverdueAgeSeconds', floor(extract(epoch from
          v_now - min(due_at) filter (where due)))::bigint)
      from (
        select
          case
            when a.status in ('applied', 'consenting', 'reconsent_required')
              then v_now > a.consent_deadline
            else v_now > reel_private.reservation_wait_cap(a)
          end as due,
          case
            when a.status in ('applied', 'consenting', 'reconsent_required')
              then a.consent_deadline
            else reel_private.reservation_wait_cap(a)
          end as due_at,
          case when a.status = 'consent_complete'
            then a.consent_complete_at else a.created_at end as entered_at
        from reel_private.application a
        where a.status in ('applied', 'consenting', 'reconsent_required',
                           'consent_complete')
      ) reservation_area),
    'payment', (
      select jsonb_build_object(
        'waiting', count(*) filter (where payment_deadline >= v_now),
        'overdue', count(*) filter (where payment_deadline < v_now),
        'oldestWaitingAgeSeconds', floor(extract(epoch from
          v_now - min(acquired_at) filter (
            where payment_deadline >= v_now)))::bigint,
        'oldestOverdueAgeSeconds', floor(extract(epoch from
          v_now - min(payment_deadline) filter (
            where payment_deadline < v_now)))::bigint,
        'dueObligationsOverdue', (
          select count(*) from reel_private.payment_obligation o
          where o.status = 'due' and o.payment_deadline < v_now))
      from reel_private.application_reservation r
      where r.status = 'tentative'
        and (exists (select 1 from reel_private.application a
              where a.id = r.application_id
                and a.status = 'payment_pending')
          or exists (select 1 from reel_private.reunion_proposal rp
              where rp.id = r.reunion_proposal_id
                and rp.status = 'payment_pending'))),
    'meeting', jsonb_build_object(
      'waiting', null,
      'overdue', (select count(*) from reel_private.meeting
        where application_id is not null and status = 'confirmed'
          and ends_at <= v_now),
      'oldestWaitingAgeSeconds', null,
      'oldestOverdueAgeSeconds', (select floor(extract(epoch from
          v_now - min(ends_at)))::bigint
        from reel_private.meeting
        where application_id is not null and status = 'confirmed'
          and ends_at <= v_now),
      'reunionMeetingsOverdue', (select count(*)
        from reel_private.meeting
        where reunion_proposal_id is not null and status = 'confirmed'
          and ends_at <= v_now),
      'afterRequestsOverdue', (select count(*)
        from reel_private.after_request
        where status = 'requested' and expires_at < v_now),
      'chatPurgeOverdue', (select count(*)
        from reel_private.meeting_chat_message m
        join reel_private.meeting mt on mt.id = m.meeting_id
        where m.status in ('sent', 'deleted')
          and mt.chat_closes_at + interval '90 days' <= v_now
          and not exists (select 1 from reel_private.safety_report r
            where r.context_kind = 'chat_message'
              and r.context_ref_id = m.id
              and r.state in ('submitted', 'under_review')))),
    'groupRetention', (
      select jsonb_build_object(
        'waiting', count(*) filter (where not due),
        'overdue', count(*) filter (where due),
        'oldestWaitingAgeSeconds', floor(extract(epoch from
          v_now - min(created_at) filter (where not due)))::bigint,
        'oldestOverdueAgeSeconds', floor(extract(epoch from
          v_now - min(due_at) filter (where due)))::bigint,
        -- Composite .033 due set (blocked pairs, departed or revoked
        -- members, reunion-driven work) has no single deadline, so
        -- it is reported as a total beside the decomposed counts.
        'dueTotal', (select count(*)
          from reel_private.group_work_due(v_now)))
      from (
        select g.created_at,
          case
            when g.status = 'retention_voting'
              then g.retention_deadline < v_now
            else mt.ends_at <= v_now or mt.status = 'cancelled'
          end as due,
          case when g.status = 'retention_voting'
            then g.retention_deadline else mt.ends_at end as due_at
        from reel_private.meeting_group g
        join reel_private.meeting mt on mt.id = g.retention_meeting_id
        where g.status = 'retention_voting'
           or (g.status in ('formed', 'retained')
               and (mt.status = 'cancelled' or (mt.ends_at <= v_now
                 and not exists (
                   select 1 from reel_private.group_retention_vote v
                   where v.group_id = g.id and v.meeting_id = mt.id))))
      ) group_area),
    'reunion', (
      select jsonb_build_object(
        'waiting', count(*) filter (where not due),
        'overdue', count(*) filter (where due),
        'oldestWaitingAgeSeconds', floor(extract(epoch from
          v_now - min(created_at) filter (where not due)))::bigint,
        'oldestOverdueAgeSeconds', floor(extract(epoch from
          v_now - min(due_at) filter (where due)))::bigint)
      from (
        select rp.created_at,
          v_now > case rp.status
            when 'consent_complete' then least(
              rp.consent_completed_at + interval '24 hours',
              rp.starts_at - interval '15 minutes')
            when 'payment_pending' then r.payment_deadline
            else rp.consent_deadline end as due,
          case rp.status
            when 'consent_complete' then least(
              rp.consent_completed_at + interval '24 hours',
              rp.starts_at - interval '15 minutes')
            when 'payment_pending' then r.payment_deadline
            else rp.consent_deadline end as due_at
        from reel_private.reunion_proposal rp
        left join reel_private.application_reservation r
          on r.id = rp.reservation_id
        where rp.status in ('proposed', 'consenting',
                            'consent_complete', 'payment_pending')
      ) reunion_area),
    'refund', jsonb_build_object(
      'waiting', (select count(*) from reel_private.payment_refund
        where status = 'requested'
           or (status = 'processing' and claimed_until > v_now)),
      'overdue', (select count(*) from reel_private.payment_refund
        where status = 'processing' and claimed_until <= v_now),
      'oldestWaitingAgeSeconds', (select floor(extract(epoch from
          v_now - min(created_at)))::bigint
        from reel_private.payment_refund
        where status = 'requested'
           or (status = 'processing' and claimed_until > v_now)),
      'oldestOverdueAgeSeconds', (select floor(extract(epoch from
          v_now - min(claimed_until)))::bigint
        from reel_private.payment_refund
        where status = 'processing' and claimed_until <= v_now),
      'unknown', (select count(*) from reel_private.payment_refund
        where status = 'unknown'),
      'unknownOldestAgeSeconds', (select floor(extract(epoch from
          v_now - min(updated_at)))::bigint
        from reel_private.payment_refund where status = 'unknown'),
      'permanentFailed', (select count(*)
        from reel_private.payment_refund r
        join reel_private.provider_payment p
          on p.id = r.provider_payment_id
        where r.status = 'failed'
          and r.failure_code in ('account_closed', 'permanent_failure')
          and p.status = 'refund_pending'
          and not exists (select 1 from reel_private.payment_refund newer
            where newer.provider_payment_id = p.id
              and newer.status <> 'failed')),
      'permanentFailedOldestAgeSeconds', (select floor(extract(
          epoch from v_now - min(r.updated_at)))::bigint
        from reel_private.payment_refund r
        join reel_private.provider_payment p
          on p.id = r.provider_payment_id
        where r.status = 'failed'
          and r.failure_code in ('account_closed', 'permanent_failure')
          and p.status = 'refund_pending'
          and not exists (select 1 from reel_private.payment_refund newer
            where newer.provider_payment_id = p.id
              and newer.status <> 'failed'))),
    'reconciliation', jsonb_build_object(
      'waiting', (select count(*) from reel_private.reconciliation_case
        where status = 'open'),
      'overdue', null,
      'oldestWaitingAgeSeconds', (select floor(extract(epoch from
          v_now - min(created_at)))::bigint
        from reel_private.reconciliation_case where status = 'open'),
      'oldestOverdueAgeSeconds', null,
      'byKind', coalesce((select jsonb_object_agg(kind, cases)
        from (select kind, count(*) as cases
              from reel_private.reconciliation_case
              where status = 'open' group by kind) kinds), '{}'::jsonb)),
    'settlementReview', jsonb_build_object(
      'waiting', (select count(*) from reel_private.settlement_case
        where status = 'held_external_review'
          and (review_deadline_at is null or review_deadline_at >= v_now)),
      'overdue', (select count(*) from reel_private.settlement_case
        where status = 'held_external_review'
          and review_deadline_at < v_now),
      'oldestWaitingAgeSeconds', (select floor(extract(epoch from
          v_now - min(created_at)))::bigint
        from reel_private.settlement_case
        where status = 'held_external_review'
          and (review_deadline_at is null or review_deadline_at >= v_now)),
      'oldestOverdueAgeSeconds', (select floor(extract(epoch from
          v_now - min(review_deadline_at)))::bigint
        from reel_private.settlement_case
        where status = 'held_external_review'
          and review_deadline_at < v_now),
      'overdueUnacknowledged', (select count(*)
        from reel_private.settlement_case
        where status = 'held_external_review'
          and review_deadline_at < v_now
          and overdue_acknowledged_at is null),
      'closedOverdueUnacknowledged', (select count(*)
        from reel_private.settlement_case c
        where c.status = 'closed'
          and c.review_deadline_at is not null
          and c.review_deadline_at < v_now
          and c.overdue_acknowledged_at is null
          and exists (select 1 from reel_private.reconciliation_case r
            where r.dedupe_key = 'settlement-review-overdue:' || c.id::text
              and r.status = 'open'))),
    'reportReview', jsonb_build_object(
      'waiting', (select count(*) from reel_private.safety_report
        where state in ('submitted', 'under_review')),
      -- Q14/OD-A6 SLA: overdue means first review or final decision
      -- past its elapsed-time deadline. Alert state only; the
      -- Worker never auto-decides or auto-releases on breach.
      'overdue', (select count(*) from reel_private.safety_report r
        where r.state in ('submitted', 'under_review')
          and ((r.first_reviewed_at is null
                and v_now > r.created_at + case
                  when r.urgency = 'urgent'
                    then interval '24 hours'
                    else interval '72 hours' end)
            or v_now > r.created_at + interval '7 days')),
      'oldestWaitingAgeSeconds', (select floor(extract(epoch from
          v_now - min(created_at)))::bigint
        from reel_private.safety_report
        where state in ('submitted', 'under_review')),
      'oldestOverdueAgeSeconds', (select floor(extract(epoch from
          v_now - min(least(
            case when r.first_reviewed_at is null
              then r.created_at + case
                when r.urgency = 'urgent'
                  then interval '24 hours'
                  else interval '72 hours' end
              else 'infinity'::timestamptz end,
            r.created_at + interval '7 days'))))::bigint
        from reel_private.safety_report r
        where r.state in ('submitted', 'under_review')
          and ((r.first_reviewed_at is null
                and v_now > r.created_at + case
                  when r.urgency = 'urgent'
                    then interval '24 hours'
                    else interval '72 hours' end)
            or v_now > r.created_at + interval '7 days')),
      'submitted', (select count(*) from reel_private.safety_report
        where state = 'submitted'),
      'underReview', (select count(*) from reel_private.safety_report
        where state = 'under_review'),
      'urgentWaiting', (select count(*)
        from reel_private.safety_report
        where state in ('submitted', 'under_review')
          and urgency = 'urgent'),
      'firstReviewOverdue', (select count(*)
        from reel_private.safety_report r
        where r.state in ('submitted', 'under_review')
          and r.first_reviewed_at is null
          and v_now > r.created_at + case
            when r.urgency = 'urgent' then interval '24 hours'
            else interval '72 hours' end),
      'finalOverdue', (select count(*)
        from reel_private.safety_report
        where state in ('submitted', 'under_review')
          and v_now > created_at + interval '7 days')),
    'restrictionAppeal', jsonb_build_object(
      'waiting', (select count(*)
        from reel_private.account_restriction_appeal
        where state = 'received'),
      'overdue', (select count(*)
        from reel_private.account_restriction_appeal
        where state = 'received'
          and v_now > received_at + interval '7 days'),
      'oldestWaitingAgeSeconds', (select floor(extract(epoch from
          v_now - min(received_at)))::bigint
        from reel_private.account_restriction_appeal
        where state = 'received'),
      'oldestOverdueAgeSeconds', (select floor(extract(epoch from
          v_now - min(received_at + interval '7 days')))::bigint
        from reel_private.account_restriction_appeal
        where state = 'received'
          and v_now > received_at + interval '7 days')),
    'providerEvents', jsonb_build_object(
      'waiting', (select count(*) from reel_private.provider_event_inbox
        where status = 'received'),
      'overdue', null,
      'oldestWaitingAgeSeconds', (select floor(extract(epoch from
          v_now - min(received_at)))::bigint
        from reel_private.provider_event_inbox where status = 'received'),
      'oldestOverdueAgeSeconds', null),
    'accountRestrictionExpiry', (
      select jsonb_build_object(
        'available', true,
        'waiting', count(*) filter (where expires_at > v_now),
        'overdue', count(*) filter (where expires_at <= v_now),
        'oldestWaitingAgeSeconds', floor(extract(epoch from
          v_now - min(restricted_at) filter (
            where expires_at > v_now)))::bigint,
        'oldestOverdueAgeSeconds', floor(extract(epoch from
          v_now - min(expires_at) filter (
            where expires_at <= v_now)))::bigint)
      from reel_private.account_restriction
      where state = 'active' and expires_at is not null),
    'friendshipExpiry', (
      select jsonb_build_object(
        'available', true,
        'waiting', count(*) filter (where deadline > v_now),
        'overdue', count(*) filter (where deadline <= v_now),
        'oldestWaitingAgeSeconds', floor(extract(epoch from
          v_now - min(deadline - interval '90 days') filter (
            where deadline > v_now)))::bigint,
        'oldestOverdueAgeSeconds', floor(extract(epoch from
          v_now - min(deadline) filter (
            where deadline <= v_now)))::bigint)
      from (
        select reel_private.friendship_inactivity_deadline(f)
                 as deadline
        from reel_private.friendship f
        where f.status = 'active'
      ) friendship_area)
  ) into v_areas;
  return v_areas;
end $$;

revoke all on reel_private.account_action_policy,
  reel_private.account_action_proposal,
  reel_private.account_restriction_appeal
  from public, anon, authenticated, service_role;
revoke execute on all functions in schema reel_private
  from public, anon, authenticated, service_role;
revoke execute on function public.ops_safety(uuid, jsonb),
  public.ops_account(uuid, jsonb),
  public.ops_finance(uuid, jsonb),
  public.account_restriction_notice()
  from public, anon, authenticated, service_role;
grant execute on function public.ops_safety(uuid, jsonb),
  public.ops_account(uuid, jsonb),
  public.ops_finance(uuid, jsonb)
  to service_role;
grant execute on function public.account_restriction_notice()
  to authenticated;
notify pgrst, 'reload schema';
