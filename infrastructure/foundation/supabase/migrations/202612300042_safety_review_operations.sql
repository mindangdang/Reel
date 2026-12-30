-- S4-B3 (.042): report review + account restriction operations.
--
-- Same operator contract as B1/B2: aal2 proof bound to the exact
-- request, operator_authorize -> operator_replay -> target lock/CAS ->
-- change -> operator_audit in one transaction. The audit row is the
-- idempotency receipt; a replay returns the original projection.
-- Business permissions stay unseeded (activation is a separate
-- decision); the .038 ceiling already bounds safety_reviewer to
-- report.view/report.review and account_admin to
-- account.restrict/account.lift, and one operator holds one role.
--
-- OD-S4-04 is enforced per account, not only by role: an operator who
-- viewed, held or decided any report against an account cannot
-- restrict, lift or view the restriction of that account, and an
-- operator who restricted or lifted an account cannot view, assign
-- or decide reports against it (role changes do not launder the
-- separation). A party to a case (reporter or target) never reviews
-- it, and a reporter never enforces against their own report's
-- target. A restriction with no related report is an independent
-- account_admin action and records related_report_id null.
--
-- Lock order: operator account(s) -> safety_report -> account_guard
-- -> user_account -> account_restriction. User paths take guard
-- before domain rows and never lock a safety_report row, so this
-- order cannot cycle against them.

create function reel_private.safety_report_summary(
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
    'actions', case when not p_can_act then array[]::text[]
      when r.state = 'submitted' then array['assign']
      when r.state = 'under_review' then array['assign', 'decide']
      else array[]::text[] end);
$$;

-- Detail is the only surface carrying the statement and party IDs.
-- Context originals (question/chat bodies) are never returned here;
-- the anchors identify them for a separately authorized path.
create function reel_private.safety_report_detail(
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

create function reel_private.safety_report_queue(
  p_state text, p_after uuid, p_can_act boolean)
returns jsonb language plpgsql stable set search_path = '' as $$
declare v_after_created timestamptz;
begin
  if p_after is not null then
    select created_at into v_after_created
      from reel_private.safety_report where id = p_after;
    if not found then
      raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
    end if;
  end if;
  return (
    with page as (
      select r.id, r.created_at,
             reel_private.safety_report_summary(r, p_can_act) as item
        from reel_private.safety_report r
       where (case when p_state is null
                   then r.state in ('submitted', 'under_review')
                   else r.state = p_state end)
         and (p_after is null
              or (r.created_at, r.id) > (v_after_created, p_after))
       order by r.created_at, r.id
       limit 51
    )
    select jsonb_build_object(
      'items', coalesce(jsonb_agg(item order by rows.created_at, rows.id)
        filter (where n <= 50), '[]'::jsonb),
      'nextAfterId', max(rows.id::text)
        filter (where n = 50 and total > 50))
      from (select *, row_number() over (order by created_at, id) as n,
                   count(*) over () as total from page) rows);
end;
$$;


-- The operator's own user account, if any. An operator never reviews
-- a case they are party to and never restricts/lifts themselves.
create function reel_private.operator_own_account(p_operator uuid)
returns uuid language sql stable set search_path = '' as $$
  select i.account_id from reel_private.operator_account o
  join reel_private.auth_identity i on i.auth_user_id = o.auth_user_id
  where o.id = p_operator;
$$;

-- Review-side involvement with an account: holding, deciding,
-- assigning, or audited detail viewing of any report against it.
create function reel_private.operator_reviewed_account(
  p_operator uuid, p_account uuid)
returns boolean language sql stable set search_path = '' as $$
  select exists (
    select from reel_private.safety_report h
    where h.target = p_account
      and (h.assignee_operator_id = p_operator
        or h.decided_by_operator_id = p_operator
        or exists (select from reel_private.safety_report_assignment a
             where a.report_id = h.id
               and (a.from_operator_id = p_operator
                 or a.to_operator_id = p_operator
                 or a.assigned_by_operator_id = p_operator))
        or exists (select from reel_private.audit_log v
             where v.operator_id = p_operator
               and v.action = 'report.view'
               and v.target_kind = 'report' and v.target_id = h.id)));
$$;

-- Enforcement-side involvement: restricting or lifting the account.
create function reel_private.operator_enforced_account(
  p_operator uuid, p_account uuid)
returns boolean language sql stable set search_path = '' as $$
  select exists (
    select from reel_private.account_restriction x
    where x.account_id = p_account
      and (x.restricted_by_operator_id = p_operator
        or x.lifted_by_operator_id = p_operator));
$$;

create function public.ops_safety(p_proof uuid, p_request jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_op text := p_request->>'operation';
  v_action_name text := p_request->>'action';
  v_reason text := p_request->>'reasonCode';
  v_decision text := p_request->>'decision';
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
    v_detail := reel_private.safety_report_detail(r, v_can_act);
    perform reel_private.operator_audit(v_actor, v_action_name, 'report',
      v_target, 'report_viewed', v_idem, p_request, v_expected, v_expected,
      null, 'viewed');
    return v_detail;
  end if;

  if v_op = 'assign' then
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

create function reel_private.account_restriction_summary(
  x reel_private.account_restriction)
returns jsonb language sql stable set search_path = '' as $$
  select jsonb_build_object(
    'restrictionId', x.id, 'accountId', x.account_id,
    'revision', x.revision, 'state', x.state,
    'reasonCode', x.reason_code,
    'relatedReportId', x.related_report_id,
    'restrictedById', x.restricted_by_operator_id,
    'restrictedAt', x.restricted_at, 'expiresAt', x.expires_at,
    'liftedAt', x.lifted_at, 'liftedById', x.lifted_by_operator_id,
    'liftKind', x.lift_kind, 'liftReasonCode', x.lift_reason_code);
$$;

-- OD-S4-06: restrict/lift/expire advance the guard epoch, which
-- would otherwise hide every previously projected inbox notice.
-- Existing-appointment, finance and report notices are re-anchored
-- to the new epoch in the same transaction so the confirmed
-- Meeting/payment/refund/settlement surfaces stay reachable;
-- new-formation kinds (invitation/team/plan/interest/after/group)
-- keep the epoch invalidation. Listing still revalidates the
-- relation per row, so re-anchoring grants no new capability.
-- Caller holds the account guard UPDATE lock and has just advanced
-- the epoch via change_account_guard.
create function reel_private.inbox_preserve_existing_appointment(
  p_account uuid
) returns void language plpgsql volatile set search_path = '' as $$
declare v_epoch bigint;
begin
  select epoch into v_epoch from reel_private.account_guard
    where principal_id = p_account;
  if not found then return; end if;
  update reel_private.local_inbox
     set recipient_epoch = v_epoch
   where recipient = p_account
     and recipient_epoch <> v_epoch
     and revoked_at is null
     and destination_kind in (
       'application', 'consent', 'reservation', 'meeting',
       'question', 'venue', 'payment', 'settlement', 'reunion',
       'report');
end $$;

create function public.ops_account(p_proof uuid, p_request jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_op text := p_request->>'operation';
  v_action_name text := p_request->>'action';
  v_reason text := p_request->>'reasonCode';
  v_target uuid;
  v_restriction_id uuid;
  v_related_report uuid;
  v_expires_at timestamptz;
  v_expected bigint;
  v_idem uuid;
  v_actor reel_private.operator_role;
  v_proof reel_private.operator_proof;
  r reel_private.safety_report;
  x reel_private.account_restriction;
  v_state text;
  v_revoked boolean;
  v_receipt jsonb;
begin
  if not coalesce(case v_op
      when 'status' then v_action_name = 'account.lift'
      when 'restrict' then v_action_name = 'account.restrict'
      when 'lift' then v_action_name = 'account.lift'
      end, false) then
    raise sqlstate 'PT403' using message = 'FORBIDDEN';
  end if;
  begin
    v_target := (p_request->>'targetId')::uuid;
    v_restriction_id := (p_request->>'restrictionId')::uuid;
    v_related_report := (p_request->>'relatedReportId')::uuid;
    v_expected := (p_request->>'expectedRevision')::bigint;
    v_idem := (p_request->>'idempotencyKey')::uuid;
    v_expires_at := (p_request->>'expiresAt')::timestamptz;
  exception when data_exception then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end;
  select * into v_proof from reel_private.operator_proof
    where proof_hash = extensions.digest(p_proof::text, 'sha256');
  v_actor := reel_private.operator_authorize(p_proof, p_request, v_action_name);

  if v_target is null or v_idem is null
     or v_reason is null or char_length(v_reason) not between 1 and 64
     or v_reason !~ '^[a-z]' or v_reason ~ '[^a-z0-9_]'
     or not coalesce(case v_op
       when 'status' then v_reason = 'account_viewed'
         and p_request = jsonb_build_object('action', v_action_name,
           'operation', v_op, 'targetId', v_target,
           'idempotencyKey', v_idem, 'reasonCode', v_reason)
       when 'restrict' then
         p_request = jsonb_build_object('action', v_action_name,
           'operation', v_op, 'targetId', v_target,
           'relatedReportId', v_related_report,
           'expiresAt', p_request->>'expiresAt',
           'idempotencyKey', v_idem, 'reasonCode', v_reason)
       when 'lift' then v_restriction_id is not null
         and v_expected is not null and v_expected >= 1
         and p_request = jsonb_build_object('action', v_action_name,
           'operation', v_op, 'targetId', v_target,
           'restrictionId', v_restriction_id,
           'expectedRevision', v_expected,
           'idempotencyKey', v_idem, 'reasonCode', v_reason)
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

  -- Expiry is judged after replay: a retry of an already-applied
  -- fixed-term restriction returns its receipt even if the expiry
  -- instant has since passed.
  if v_op = 'restrict' and v_expires_at is not null
     and (v_expires_at <= clock_timestamp()
       or v_expires_at = 'infinity'::timestamptz) then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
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
  -- OD-S4-04 at account level, for status/restrict/lift alike: the
  -- review side (viewed/held/decided/assigned any report against
  -- this account), a reporter against this account, and the account
  -- itself never enforce or inspect its restriction, whether or not
  -- this request links that report. Independent restriction stays
  -- available to a truly separate operator.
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

  if v_op = 'status' then
    select * into x from reel_private.account_restriction
      where account_id = v_target and state = 'active';
    perform reel_private.operator_audit(v_actor, v_action_name, 'account',
      v_target, 'account_viewed', v_idem, p_request,
      coalesce(x.revision, 0), coalesce(x.revision, 0), null, 'viewed');
    return jsonb_build_object('targetId', v_target,
      'accountState', v_state,
      'restriction', case when x.id is null then null
        else reel_private.account_restriction_summary(x) end);
  end if;

  if v_op = 'restrict' then
    -- Only a normal account enters restriction. underage and
    -- deletion_pending keep their own meaning, and an already
    -- restricted account is never stacked or silently extended.
    if v_revoked or v_state <> 'normal' then
      raise sqlstate 'PT409' using message = 'STATE_CONFLICT';
    end if;
    if v_expires_at is not null
       and v_expires_at <= clock_timestamp() then
      raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
    end if;
    insert into reel_private.account_restriction(
      account_id, related_report_id, reason_code,
      restricted_by_operator_id, expires_at)
    values (v_target, v_related_report, v_reason, v_actor.operator_id, v_expires_at)
    returning * into x;
    -- Guard epoch advance (the .002 transition contract) invalidates
    -- stale new-formation inbox/outbox projections; it does not end
    -- sessions. Access itself is not revoked, and OD-S4-06 keeps
    -- existing appointments, payments, refunds, inbox notices for
    -- them and safety surfaces working while restricted.
    perform reel_private.change_account_guard(v_target, false);
    perform reel_private.inbox_preserve_existing_appointment(v_target);
    update reel_private.user_account set account_state = 'restricted'
      where id = v_target;
    perform reel_private.operator_audit(v_actor, v_action_name, 'account',
      v_target, 'account_restricted', v_idem, p_request, 0, x.revision,
      null, 'applied');
    return jsonb_build_object('result', 'applied',
      'revision', x.revision,
      'restriction', reel_private.account_restriction_summary(x));
  end if;

  -- lift
  select * into x from reel_private.account_restriction
    where id = v_restriction_id and account_id = v_target for update;
  if not found then
    raise sqlstate 'PT403' using message = 'FORBIDDEN';
  end if;
  if x.revision <> v_expected or x.state <> 'active' then
    raise sqlstate 'PT409' using message = 'STATE_CONFLICT';
  end if;
  update reel_private.account_restriction
     set state = 'lifted', lifted_at = clock_timestamp(),
         lifted_by_operator_id = v_actor.operator_id,
         lift_kind = 'operator', lift_reason_code = v_reason,
         revision = revision + 1
   where id = v_restriction_id
   returning * into x;
  -- Restore only a still-restricted account. If a separate state
  -- (deletion_pending/underage) superseded the restriction, closing
  -- the restriction record must not resurrect the account, and the
  -- guard revocation of that state is left untouched.
  if v_state = 'restricted' and not v_revoked then
    perform reel_private.change_account_guard(v_target, false);
    perform reel_private.inbox_preserve_existing_appointment(v_target);
    update reel_private.user_account set account_state = 'normal'
      where id = v_target;
  end if;
  perform reel_private.operator_audit(v_actor, v_action_name, 'account',
    v_target, 'account_lifted', v_idem, p_request, v_expected, x.revision,
    null, 'applied');
  return jsonb_build_object('result', 'applied', 'revision', x.revision,
    'restriction', reel_private.account_restriction_summary(x));
end;
$$;

-- ---------------------------------------------------------------------
-- Expiry auto-release contract (OD-S4-07). B3 defines and tests this
-- machine interface; wiring it into the lifecycle Worker loop is B4.
-- B4 handoff: call public.account_restriction_expire_due(p_limit)
-- with the service role on each lifecycle tick (p_limit 1..500, same
-- bound as the other worker RPCs). It is idempotent and safe under
-- concurrent callers: each due restriction is lifted at most once,
-- with history and audit in the same transaction. Returns
-- {"data": {"expired": <count lifted by this call>}}. Never expose
-- this RPC to the operator console; it takes no operator proof.
-- ---------------------------------------------------------------------
create function public.account_restriction_expire_due(p_limit integer)
returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare
  v_id uuid;
  v_account uuid;
  x reel_private.account_restriction;
  v_state text;
  v_revoked boolean;
  v_expired integer := 0;
begin
  if p_limit is null or p_limit < 1 or p_limit > 500 then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  for v_id in
    -- Account order matches the sorted guard locking of user paths,
    -- so holding earlier guards while waiting for a later one cannot
    -- cycle against a multi-guard user transaction.
    select id from reel_private.account_restriction
     where state = 'active' and expires_at is not null
       and expires_at <= clock_timestamp()
     order by account_id, expires_at, id
     limit p_limit
  loop
    select account_id into v_account
      from reel_private.account_restriction where id = v_id;
    if not found then
      continue;
    end if;
    select access_revoked into v_revoked from reel_private.account_guard
      where principal_id = v_account for update;
    if not found then
      continue;
    end if;
    select account_state into v_state from reel_private.user_account
      where id = v_account for update;
    select * into x from reel_private.account_restriction
      where id = v_id for update skip locked;
    if not found or x.state <> 'active'
       or x.expires_at is null or x.expires_at > clock_timestamp() then
      continue;
    end if;
    update reel_private.account_restriction
       set state = 'lifted', lifted_at = clock_timestamp(),
           lift_kind = 'expiry', lift_reason_code = 'restriction_expired',
           revision = revision + 1
     where id = v_id
     returning * into x;
    if v_state = 'restricted' and not v_revoked then
      perform reel_private.change_account_guard(x.account_id, false);
      perform reel_private.inbox_preserve_existing_appointment(x.account_id);
      update reel_private.user_account set account_state = 'normal'
        where id = x.account_id;
    end if;
    insert into reel_private.audit_log(
      database_actor, role_at_action, action, target_kind, target_id,
      reason_code, idempotency_key, request_digest, before_revision,
      after_revision, result)
    values (session_user, 'system_worker', 'account.lift', 'account',
      x.account_id, 'restriction_expired', x.id,
      extensions.digest(x.id::text, 'sha256'),
      x.revision - 1, x.revision, 'applied');
    v_expired := v_expired + 1;
  end loop;
  return jsonb_build_object('data',
    jsonb_build_object('expired', v_expired));
end;
$$;

revoke execute on all functions in schema reel_private
  from public, anon, authenticated, service_role;
revoke execute on function public.ops_safety(uuid, jsonb),
  public.ops_account(uuid, jsonb),
  public.account_restriction_expire_due(integer)
  from public, anon, authenticated, service_role;
grant execute on function public.ops_safety(uuid, jsonb),
  public.ops_account(uuid, jsonb),
  public.account_restriction_expire_due(integer)
  to service_role;
notify pgrst, 'reload schema';
