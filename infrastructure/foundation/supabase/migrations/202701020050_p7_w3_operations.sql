create sequence reel_private.appeal_notice_seq;
create or replace function reel_private.account_restriction_notice_enqueue(
  p_event text, x reel_private.account_restriction)
returns void language plpgsql volatile set search_path = '' as $$
begin
  perform 1 from reel_private.account_guard
    where principal_id = x.account_id and not access_revoked for share;
  if found then
    perform reel_private.outbox_enqueue(
      p_event, x.id, case when p_event like 'safety.appeal.%'
        then nextval('reel_private.appeal_notice_seq') else x.revision end, x.account_id);
  end if;
end;
$$;

alter table reel_private.local_inbox
  drop constraint local_inbox_destination_kind_check,
  add constraint local_inbox_destination_kind_check
    check (destination_kind in (
      'invitation', 'invitation_batch', 'team',
      'plan', 'application', 'consent', 'reservation', 'meeting',
      'question', 'venue', 'interest', 'after',
      'payment', 'settlement', 'group', 'reunion', 'report', 'restriction'));

create or replace function reel_private.inbox_project(
  p_event uuid, p_recipient uuid, p_kind text, p_destination uuid
) returns boolean language plpgsql volatile set search_path = '' as $$
declare ep bigint;
begin
  if p_kind is null or p_kind not in (
      'invitation','invitation_batch','team',
      'plan','application','consent','reservation','meeting',
      'question','venue','interest','after',
      'payment','settlement','group','reunion','report','restriction')
     or p_destination is null then return false; end if;
  select epoch into ep from reel_private.account_guard
    where principal_id = p_recipient and not access_revoked for share;
  if not found then return false; end if;
  -- OD-S4-06: report notices reach a restricted reporter, and
  -- existing-appointment/finance notices keep projecting while
  -- restricted so the confirmed Meeting, payment, refund and
  -- settlement surfaces stay reachable from the inbox. New-
  -- formation kinds keep the profileAllowed gate, so restriction
  -- still stops new matching notices. Relation revalidation at
  -- list/mark-read time remains authoritative for every kind.
  if p_kind not in ('report','restriction') and not coalesce(
      reel_private.account_capability(p_recipient)->>'profileAllowed'
        = 'true', false)
     and not (
       p_kind in ('application', 'consent', 'reservation', 'meeting',
                  'question', 'venue', 'payment', 'settlement',
                  'reunion')
       and exists (select 1 from reel_private.user_account u
                   where u.id = p_recipient
                     and u.account_state = 'restricted'
                     and u.registration_complete))
  then return false; end if;
  if not exists (select 1 from reel_private.outbox
      where id = p_event and recipient = p_recipient
        and recipient_epoch = ep
        and event_type not in (
          'formation.delivery.sms','formation.delivery.link_share'))
  then return false; end if;
  insert into reel_private.local_inbox(
      event_id, recipient, recipient_epoch, destination_kind, destination_id)
    values (p_event, p_recipient, ep, p_kind, p_destination)
    on conflict do nothing;
  return exists (select 1 from reel_private.local_inbox
    where event_id = p_event and recipient = p_recipient
      and recipient_epoch = ep and destination_kind = p_kind
      and destination_id = p_destination and revoked_at is null);
end $$;
create or replace function reel_private.inbox_preserve_existing_appointment(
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
       'report','restriction');
end $$;
create or replace function reel_private.formation_inbox_relation(
  p_actor uuid, p_kind text, p_destination uuid, p_event uuid
) returns boolean language plpgsql stable set search_path = '' as $$
declare v_i reel_private.invitation%rowtype;
declare v_batch_state text;
declare v_event_type text;
declare v_aggregate uuid;
declare v_a reel_private.invite_acceptance%rowtype;
declare v_t reel_private.team%rowtype;
begin
  if p_actor is null or p_kind is null or p_destination is null then
    return false;
  end if;
  if p_kind = 'invitation' then
    select * into v_i from reel_private.invitation where id = p_destination;
    if not found or v_i.target_account is distinct from p_actor
       or v_i.state <> 'open' or v_i.expires_at <= clock_timestamp() then
      return false;
    end if;
    select state into v_batch_state from reel_private.invite_batch
    where id = v_i.batch_id;
    return v_batch_state = 'open'
      and reel_private.formation_allowed(v_i.inviter)
      and not reel_private.formation_pair_blocked(v_i.inviter, p_actor);
  end if;
  select o.event_type, o.aggregate_id into v_event_type, v_aggregate
  from reel_private.outbox o
  where o.id = p_event and o.recipient = p_actor;
  if not found then return false; end if;
  if p_kind = 'restriction' then
    return v_event_type in ('safety.restriction.noticed','safety.restriction.shortened',
      'safety.restriction.lifted','safety.restriction.expired','safety.appeal.received',
      'safety.appeal.pending','safety.appeal.decided','safety.appeal.invalidated')
      and v_aggregate=p_destination and exists (
        select from reel_private.account_restriction x
        where x.id=p_destination and x.account_id=p_actor and x.purged_at is null);
  end if;
  if p_kind = 'invitation_batch' then
    select * into v_a from reel_private.invite_acceptance
    where id = v_aggregate and batch_id = p_destination;
    if not found
       or (p_actor is distinct from v_a.inviter
           and p_actor is distinct from v_a.accepter) then
      return false;
    end if;
    if v_event_type in (
        'formation.invitation.accepted',
        'formation.invitation.selected')
       and reel_private.formation_pair_blocked(v_a.inviter, v_a.accepter) then
      return false;
    end if;
    if v_event_type = 'formation.invitation.selected'
       and not exists (
         select 1 from reel_private.team t
         where t.id = v_a.selected_team_id and t.state = 'active') then
      return false;
    end if;
    return true;
  elsif p_kind = 'team' then
    select * into v_t from reel_private.team where id = p_destination;
    if not found
       or (p_actor is distinct from v_t.inviter
           and p_actor is distinct from v_t.accepter) then
      return false;
    end if;
    if v_event_type = 'formation.team.disbanded' then
      return true;
    end if;
    return v_t.state = 'active'
      and not reel_private.formation_pair_blocked(v_t.inviter, v_t.accepter);
  end if;
  if p_kind in ('plan','application','consent','reservation',
                'meeting','question','venue','interest','after',
                'payment','settlement','group','reunion','report') then
    return reel_private.sprint1_inbox_relation(
      p_actor, p_kind, p_destination, p_event);
  end if;
  return false;
end $$;
create or replace function public.account_restriction_expire_due(p_limit integer)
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
    perform reel_private.account_restriction_notice_enqueue('safety.restriction.expired',x);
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
      'contextEvidence', case r.context_kind
        when 'chat_message' then (select body from reel_private.meeting_chat_message where id=r.context_ref_id)
        when 'question' then (select body from reel_private.meeting_question where id=r.context_ref_id)
        when 'answer' then (select body from reel_private.meeting_answer where id=r.context_ref_id)
      end,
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
      'history', coalesce((select jsonb_agg(reel_private.account_restriction_summary(h)
          order by h.lifted_at desc) from reel_private.account_restriction h
        where h.account_id=v_target and h.state='lifted' and h.purged_at is null),'[]'::jsonb),
      'warnings', coalesce((select jsonb_agg(
          reel_private.account_restriction_summary(w)
          order by w.restricted_at, w.id)
        from reel_private.account_restriction w
        where w.account_id = v_target and w.state = 'recorded' and w.purged_at is null),
        '[]'::jsonb),
      'pendingProposal', (select
          reel_private.account_action_proposal_summary(pp)||jsonb_build_object(
            'valid',reel_private.account_action_proposal_valid(pp),
            'canConfirm',pp.proposer_id<>v_actor.operator_id)
        from reel_private.account_action_proposal pp
        where pp.account_id = v_target and pp.state = 'pending'),
      'appeals', coalesce((select jsonb_agg(
          reel_private.account_appeal_summary(aa)||jsonb_build_object('groundsDetail',aa.grounds_detail)
          order by aa.created_at, aa.id)
        from reel_private.account_restriction_appeal aa
        where aa.account_id = v_target and exists (select from reel_private.account_restriction h where h.id=aa.restriction_id and h.purged_at is null)), '[]'::jsonb));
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
    if not found or x.state = 'recorded' or x.purged_at is not null then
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
    perform reel_private.account_restriction_notice_enqueue('safety.appeal.received',x);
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
    case when v_decision='upheld' then 'safety.appeal.decided' else 'safety.appeal.pending' end, x);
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
create or replace function public.account_restriction_notice()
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
             where account_id = v_actor and purged_at is null
             order by restricted_at desc, id desc limit 20) x),
      '[]'::jsonb),
    'appeals', coalesce((select jsonb_agg(
        jsonb_build_object(
          'appealId', a.id, 'restrictionId', a.restriction_id,
          'state', a.state, 'receivedAt', a.received_at,
          'decision', a.decision, 'decidedAt', a.decided_at,
          'approvalState', case when a.state='received' then 'review'
            when a.decision='upheld' then 'applied'
            else (select case when p.state='pending' and not reel_private.account_action_proposal_valid(p)
              then 'invalidated' else p.state end from reel_private.account_action_proposal p where p.appeal_id=a.id order by p.created_at desc,p.id desc limit 1)
          end)
        order by a.created_at desc, a.id desc)
      from (select * from reel_private.account_restriction_appeal
             where account_id = v_actor and exists (
               select from reel_private.account_restriction x
               where x.id=restriction_id and x.purged_at is null)
             order by created_at desc, id desc limit 20) a),
      '[]'::jsonb),
    'appealMethod', '고객지원 채널로 본인확인과 이의제기 근거를 제출해 주세요. 통지 후 30일 이내 접수할 수 있어요.'));
end;
$$;
CREATE OR REPLACE FUNCTION reel_private.worker_stages_valid(p_stages jsonb)
 RETURNS boolean
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO ''
as $$
declare
  v_stage text;
  v_value jsonb;
  v_count_key text;
  v_count_value jsonb;
begin
  if p_stages is null or jsonb_typeof(p_stages) <> 'object' then
    return false;
  end if;
  for v_stage, v_value in select key, value from jsonb_each(p_stages) loop
    if v_stage not in ('reservation', 'meeting', 'group', 'refund',
                       'backlog', 'account_restriction_expiry',
                       'friendship_expiry','retention','media','alerts','notices')
       or jsonb_typeof(v_value) <> 'object'
       or v_value - 'status' - 'counts' <> '{}'::jsonb
       or v_value->>'status' not in ('succeeded', 'failed', 'timed_out',
                                     'busy', 'deferred')
       or jsonb_typeof(v_value->'counts') <> 'object' then
      return false;
    end if;
    if (select count(*) from jsonb_object_keys(v_value->'counts')) > 16 then
      return false;
    end if;
    for v_count_key, v_count_value in
      select key, value from jsonb_each(v_value->'counts') loop
      if v_count_key !~ '^[a-z][a-zA-Z]{0,31}$'
         or jsonb_typeof(v_count_value) <> 'number'
         or v_count_value::text !~ '^[0-9]{1,7}$'
         or (v_count_value::text)::bigint > 1000000 then
        return false;
      end if;
    end loop;
  end loop;
  return true;
end $$;

-- The inbox is durable at commit. Optional delivery is separately fenced.
create function reel_private.project_restriction_notice() returns trigger
language plpgsql set search_path='' as $$
begin
  perform reel_private.inbox_project(new.id,new.recipient,'restriction',new.aggregate_id);
  return new;
end $$;
create trigger project_restriction_notice after insert on reel_private.outbox
for each row when (new.event_type like 'safety.restriction.%' or new.event_type like 'safety.appeal.%')
execute function reel_private.project_restriction_notice();

create function reel_private.project_appeal_outcome() returns trigger
language plpgsql set search_path='' as $$
begin
  perform reel_private.account_restriction_notice_enqueue(
    case when new.state='applied' then 'safety.appeal.decided' else 'safety.appeal.invalidated' end,
    x) from reel_private.account_restriction x where x.id=new.restriction_id;
  return new;
end $$;
create trigger project_appeal_outcome after update of state on reel_private.account_action_proposal
for each row when (new.appeal_id is not null and old.state='pending' and new.state<>'pending')
execute function reel_private.project_appeal_outcome();

-- Re-anchor only existing, still-authorized notices. No historical push fan-out.
insert into reel_private.local_inbox(event_id,recipient,recipient_epoch,destination_kind,destination_id)
select o.id,o.recipient,g.epoch,'restriction',o.aggregate_id
from reel_private.outbox o join reel_private.account_guard g on g.principal_id=o.recipient
where not g.access_revoked and reel_private.formation_inbox_relation(
  o.recipient,'restriction',o.aggregate_id,o.id)
on conflict do nothing;

alter table reel_private.worker_heartbeat add column consecutive_failures integer not null default 0;
create function reel_private.count_worker_failures() returns trigger
language plpgsql set search_path='' as $$
begin
  new.consecutive_failures:=case when new.last_outcome='succeeded' then 0
    else old.consecutive_failures+1 end;
  return new;
end $$;
create trigger count_worker_failures before update of last_finished_at on reel_private.worker_heartbeat
for each row execute function reel_private.count_worker_failures();

create table reel_private.worker_alert (
  signal text primary key, severity text not null check (severity in ('warning','critical','resolved')),
  changed_at timestamptz not null default clock_timestamp(),
  revision bigint not null default 1
);
create table reel_private.delivery_attempt (
  id uuid primary key, channel text not null check (channel in ('email','push','notice')),
  signal text not null, severity text, revision bigint,
  created_at timestamptz not null default clock_timestamp(),
  available_at timestamptz not null default clock_timestamp(),
  attempts integer not null default 0, fence uuid,
  state text not null default 'pending' check (state in ('pending','sent','failed','cancelled')),
  unique(signal,revision,channel)
);
create index delivery_due on reel_private.delivery_attempt(channel,available_at) where state='pending';

create function reel_private.enqueue_notice() returns trigger language plpgsql set search_path='' as $$
begin
  insert into reel_private.delivery_attempt(id,channel,signal)
    values(new.event_id,'notice','account_update') on conflict do nothing;
  return new;
end $$;
create trigger enqueue_notice after insert on reel_private.local_inbox
for each row when (new.destination_kind in ('report','restriction'))
execute function reel_private.enqueue_notice();

create function reel_private.worker_signals() returns table(signal text,severity text)
language sql stable set search_path='' as $$
  with workers as (
    select k.kind, max(case
      when h.instance_id is null or h.consecutive_failures>=3
        or h.last_started_at<=statement_timestamp()-interval '5 minutes' then 2
      when h.last_started_at<=statement_timestamp()-interval '2 minutes' then 1
      else 0 end) as weight
    from (values ('lifecycle'),('reservation')) k(kind)
    left join reel_private.worker_heartbeat h on h.worker_kind=k.kind
    group by k.kind
  ), areas as (select * from jsonb_each(reel_private.worker_backlog_areas()))
  select kind,case weight when 2 then 'critical' else 'warning' end from workers where weight>0
  union all
  select key||'_overdue','warning' from areas where (value->>'overdue')::bigint>0
  union all
  select 'finance_unknown','critical' where exists (
    select from reel_private.payment_intent where status='unknown'
    union all select from reel_private.payment_refund where status='unknown'
    union all select from reel_private.reconciliation_case where status='open')
  union all
  select 'refund_failed','critical' from areas where (value->>'permanentFailed')::bigint>0
  union all
  select 'retention_failed','critical' where exists (select from reel_private.retention_failure where attempts>=5)
  union all
  select 'media_failed','critical' where exists (select from reel_private.media_retirement where state='failed')
  union all
  select 'delivery_failed','warning' where exists (select from reel_private.delivery_attempt where state='failed')
$$;

create function public.worker_alerts() returns jsonb language plpgsql security definer set search_path='' as $$
declare transitions int;
begin
  if not pg_try_advisory_xact_lock(742050) then return jsonb_build_object('data',jsonb_build_object('busy',true)); end if;
  with current_signals as (select * from reel_private.worker_signals()),
  changed as (
    insert into reel_private.worker_alert as a(signal,severity)
    select coalesce(s.signal,old.signal),coalesce(s.severity,'resolved')
    from current_signals s full join reel_private.worker_alert old using(signal)
    on conflict(signal) do update set severity=excluded.severity,
      changed_at=clock_timestamp(),revision=a.revision+1
    where a.severity<>excluded.severity returning *
  )
  insert into reel_private.delivery_attempt(id,channel,signal,severity,revision)
    select gen_random_uuid(),c.channel,a.signal,a.severity,a.revision
    from changed a cross join (values ('email'),('push')) c(channel);
  get diagnostics transitions=row_count;
  return jsonb_build_object('data',jsonb_build_object('transitions',transitions/2));
end $$;

create function public.worker_delivery_claim(p_channel text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare job reel_private.delivery_attempt;
declare recipient_id uuid;
begin
  if p_channel is null or p_channel not in ('email','push','notice') then
    raise sqlstate 'PT422' using message='VALIDATION_FAILED';
  end if;
  select * into job from reel_private.delivery_attempt
    where channel=p_channel and state='pending' and available_at<=clock_timestamp()
    order by available_at,id limit 1 for update skip locked;
  if not found then return jsonb_build_object('data',null); end if;
  if job.attempts>=5 then
    update reel_private.delivery_attempt set state='failed',fence=null where id=job.id;
    return jsonb_build_object('data',null);
  end if;
  if p_channel='notice' then
    select i.recipient into recipient_id from reel_private.local_inbox i
    join reel_private.account_guard g on g.principal_id=i.recipient and g.epoch=i.recipient_epoch
    where i.event_id=job.id and i.revoked_at is null and not g.access_revoked
      and reel_private.formation_inbox_relation(i.recipient,i.destination_kind,i.destination_id,i.event_id);
  end if;
  if (p_channel='notice' and recipient_id is null) or (p_channel<>'notice' and not exists (
      select from reel_private.worker_alert where signal=job.signal and revision=job.revision)) then
    update reel_private.delivery_attempt set state='cancelled',fence=null where id=job.id;
    return jsonb_build_object('data',null);
  end if;
  update reel_private.delivery_attempt set attempts=attempts+1,
    available_at=clock_timestamp()+interval '60 seconds',fence=gen_random_uuid()
    where id=job.id returning * into job;
  return jsonb_build_object('data',jsonb_build_object('id',job.id,'fence',job.fence,
    'signal',job.signal,'severity',job.severity,'recipient',recipient_id));
end $$;

create function public.worker_delivery_finish(p_id uuid,p_fence uuid,p_outcome text)
returns jsonb language plpgsql security definer set search_path='' as $$
begin
  if p_outcome is null or p_outcome not in ('sent','retry','failed') then
    raise sqlstate 'PT422' using message='VALIDATION_FAILED';
  end if;
  update reel_private.delivery_attempt set fence=null,
    state=case when p_outcome='retry' and attempts<5 then 'pending'
      when p_outcome='sent' then 'sent' else 'failed' end,
    available_at=clock_timestamp()+make_interval(secs=>30*attempts)
  where id=p_id and fence=p_fence and state='pending' and available_at>clock_timestamp();
  return jsonb_build_object('data',found);
end $$;

create or replace function public.ops_worker_status(p_proof uuid, p_request jsonb)
returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare
  v_now timestamptz := clock_timestamp();
  v_workers jsonb;
begin
  if p_request->>'action' is distinct from 'worker.backlog'
     or p_request->>'operation' is distinct from 'status' then
    raise sqlstate 'PT403' using message = 'FORBIDDEN';
  end if;
  perform reel_private.operator_authorize(p_proof, p_request, 'worker.backlog');
  if p_request <> jsonb_build_object(
       'action', 'worker.backlog', 'operation', 'status') then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;

  select jsonb_agg(kind_summary order by kind_summary->>'kind')
    into v_workers
  from (
    select jsonb_build_object(
      'kind', kind,
      -- Existing driver contracts, reported as facts for the
      -- console: lifecycle ticks every 30s; the reservation loop
      -- refuses intervals above 60s. Neither is an alert threshold.
      'cadenceSeconds', case kind when 'lifecycle' then 30 else 60 end,
      'state', case
        when summary.instance_count = 0 then 'never_run'
        when summary.any_running then 'running'
        else 'finished' end,
      'instanceCount', summary.instance_count,
      'latestStartedAt', summary.latest_started_at,
      'latestFinishedAt', summary.latest_finished_at,
      'latestSuccessAt', summary.latest_success_at,
      'startedAgeSeconds', floor(extract(epoch from
        v_now - summary.latest_started_at))::bigint,
      'finishedAgeSeconds', floor(extract(epoch from
        v_now - summary.latest_finished_at))::bigint,
      'successAgeSeconds', floor(extract(epoch from
        v_now - summary.latest_success_at))::bigint,
      'instances', coalesce(instances.rows, '[]'::jsonb)
    ) as kind_summary
    from (values ('lifecycle'), ('reservation')) as kinds(kind)
    left join lateral (
      select count(*) as instance_count,
        coalesce(bool_or(last_finished_at is null
          or last_started_at > last_finished_at), false) as any_running,
        max(last_started_at) as latest_started_at,
        max(last_finished_at) as latest_finished_at,
        max(last_success_at) as latest_success_at
      from reel_private.worker_heartbeat h
      where h.worker_kind = kinds.kind
    ) summary on true
    left join lateral (
      select jsonb_agg(instance_row order by instance_row->>'lastStartedAt' desc)
        as rows
      from (
        select jsonb_build_object(
          'instanceId', h.instance_id,
          'state', case
            when h.last_finished_at is null
              or h.last_started_at > h.last_finished_at then 'running'
            else 'finished' end,
          'lastStartedAt', h.last_started_at,
          'lastFinishedAt', h.last_finished_at,
          'lastSuccessAt', h.last_success_at,
          'lastOutcome', h.last_outcome,
          'consecutiveFailures',h.consecutive_failures,
          'severity',case when h.consecutive_failures>=3 or h.last_started_at<=v_now-interval '5 minutes' then 'critical'
            when h.last_started_at<=v_now-interval '2 minutes' then 'warning' else 'ok' end,
          'lastDurationMs', h.last_duration_ms,
          'stages', h.stages,
          'failures', h.failures,
          'startedAgeSeconds', floor(extract(epoch from
            v_now - h.last_started_at))::bigint,
          'finishedAgeSeconds', floor(extract(epoch from
            v_now - h.last_finished_at))::bigint,
          'successAgeSeconds', floor(extract(epoch from
            v_now - h.last_success_at))::bigint
        ) as instance_row
        from reel_private.worker_heartbeat h
        where h.worker_kind = kinds.kind
        order by h.last_started_at desc, h.instance_id
        limit 20
      ) recent
    ) instances on true
  ) summaries;

  return jsonb_build_object(
    'generatedAt', v_now,
    'workers', v_workers,
    'alerts',coalesce((select jsonb_agg(to_jsonb(s) order by signal) from reel_private.worker_signals() s),'[]'::jsonb),
    'delivery', (select jsonb_object_agg(state,n) from (select state,count(*) n from reel_private.delivery_attempt group by state) d),
    'retention',jsonb_build_object(
      'latest', (select to_jsonb(r) from reel_private.retention_run r order by r.ran_at desc limit 1),
      'preview', (select to_jsonb(r) from reel_private.retention_run r where dry_run order by r.ran_at desc limit 1),
      'retrying',(select count(*) from reel_private.retention_failure where attempts<5),
      'failed',(select count(*) from reel_private.retention_failure where attempts>=5),
      'mediaPending',(select count(*) from reel_private.media_retirement where state='pending'),
      'mediaFailed',(select count(*) from reel_private.media_retirement where state='failed')),
    'backlog', jsonb_build_object(
      'areas', reel_private.worker_backlog_areas()));
end $$;

-- Only the existing per-action permission can authorize each list. Counts
-- use application, payment and attendance facts, never client telemetry.
create function public.ops_console(p_proof uuid,p_request jsonb) returns jsonb
language plpgsql security definer set search_path='' as $$
declare
  op text:=p_request->>'operation';
  permission text;
  cursor_id uuid;
  items jsonb;
begin
  permission:=case op when 'accounts' then 'account.lift'
    when 'audit' then 'audit.list' when 'metrics' then 'queue.list'
    when 'settlement_history' then 'settlement.view'
    when 'reconciliation_history' then 'reconciliation.view' end;
  if permission is null then raise sqlstate 'PT403' using message='FORBIDDEN'; end if;
  perform reel_private.operator_authorize(p_proof,p_request,permission);
  if p_request<>jsonb_build_object('action',permission,'operation',op,'afterId',p_request->>'afterId')
    or (p_request->>'afterId' is not null and p_request->>'afterId' !~ '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$')
  then raise sqlstate 'PT422' using message='VALIDATION_FAILED'; end if;
  cursor_id:=(p_request->>'afterId')::uuid;
  if op='metrics' then
    return jsonb_build_object('generatedAt',statement_timestamp(),
      'applications',(select count(*) from reel_private.application),
      'matched',(select count(distinct application_id) from reel_private.application_reservation),
      'paymentStarted',(select count(distinct application_id) from reel_private.payment_obligation),
      'paid',(select count(distinct application_id) from reel_private.payment_obligation where paid_at is not null),
      'fullyPaid',(select count(*) from (
        select application_reservation_id from reel_private.payment_obligation
        where application_id is not null group by application_reservation_id
        having count(*)=4 and count(paid_at)=4) paid),
      'paymentSucceeded',(select count(*) from reel_private.payment_intent where status='succeeded'),
      'paymentFailed',(select count(*) from reel_private.payment_intent where status in ('failed','expired')),
      'refundOutstanding',(select count(*) from reel_private.payment_refund where status<>'succeeded'),
      'confirmed',(select count(*) from reel_private.meeting),
      'completed',(select count(*) from reel_private.meeting where status='completed'),
      'groups',(select count(*) from reel_private.meeting_group),
      'retainedGroups',(select count(*) from reel_private.meeting_group where status='retained'),
      'reunionRequests',(select count(*) from reel_private.reunion_proposal),
      'reunions',(select count(*) from reel_private.reunion_proposal where status='confirmed'),
      'attended',(select count(*) from reel_private.meeting_participant where attended_at is not null),
      'noShows',(select count(*) from reel_private.attendance_adjudication a
        where status='absent_fault' and not provisional and not exists (select from reel_private.attendance_adjudication b
          where b.meeting_id=a.meeting_id and b.account_id=a.account_id and b.version>a.version)),
      'reports',(select count(*) from reel_private.safety_report),
      'reportsDecided',(select count(*) from reel_private.safety_report where decided_at is not null),
      'meanReportSeconds',(select round(avg(extract(epoch from decided_at-created_at)))
        from reel_private.safety_report where decided_at is not null),
      'openReports',(select count(*) from reel_private.safety_report where state in ('submitted','under_review')),
      'activeRestrictions',(select count(*) from reel_private.account_restriction where state='active'),
      'restrictions',(select count(*) from reel_private.account_restriction where purged_at is null),
      'appeals',(select count(*) from reel_private.account_restriction_appeal where state='received'),
      'settlements',(select count(*) from reel_private.settlement_case where status<>'closed'),
      'reconciliation',(select count(*) from reel_private.reconciliation_case where status='open'),
      'interests',(select count(*) from reel_private.meeting_interest where status='sent'),
      'afterRequests',(select count(*) from reel_private.after_request),
      'afterAccepted',(select count(*) from reel_private.after_request where status='accepted'));
  elsif op in ('settlement_history','reconciliation_history') then
    select jsonb_agg(item order by id) into items from (
      select id,reel_private.settlement_summary(s) - 'actions' as item
      from reel_private.settlement_case s
      where op='settlement_history' and (cursor_id is null or id>cursor_id)
      union all
      select id,reel_private.reconciliation_summary(c) - 'actions'
      from reel_private.reconciliation_case c
      where op='reconciliation_history' and (cursor_id is null or id>cursor_id)
      order by id limit 30
    ) page;
  elsif op='accounts' then
    select jsonb_agg(to_jsonb(row_data) order by "targetId") into items from (
      select u.id as "targetId",u.account_state as "accountState",
        exists(select from reel_private.account_restriction_appeal a
          where a.account_id=u.id and a.state='received') as "appealPending",
        exists(select from reel_private.account_action_proposal p
          where p.account_id=u.id and p.state='pending') as "approvalPending"
      from reel_private.user_account u
      where (cursor_id is null or u.id>cursor_id) and (
        exists(select from reel_private.account_restriction x where x.account_id=u.id and x.purged_at is null)
        or exists(select from reel_private.account_action_proposal p where p.account_id=u.id and p.state='pending'))
      order by u.id limit 30
    ) row_data;
  else
    select jsonb_agg(to_jsonb(row_data) order by "occurredAt" desc,id desc) into items from (
      select l.id,l.occurred_at as "occurredAt",l.role_at_action as "role",l.operator_id as "operatorId",
        l.action,l.target_kind as "targetKind",l.target_id as "targetId",l.reason_code as "reasonCode",
        l.before_revision as "beforeRevision",l.after_revision as "afterRevision",l.result
      from reel_private.audit_log l where cursor_id is null or (l.occurred_at,l.id) <
        (select occurred_at,id from reel_private.audit_log where id=cursor_id)
      order by l.occurred_at desc,l.id desc limit 30
    ) row_data;
  end if;
  return jsonb_build_object('items',coalesce(items,'[]'::jsonb));
end $$;

alter table reel_private.worker_alert enable row level security;
alter table reel_private.delivery_attempt enable row level security;
revoke all on reel_private.worker_alert,reel_private.delivery_attempt from public,anon,authenticated,service_role;
revoke execute on all functions in schema reel_private from public,anon,authenticated,service_role;
revoke execute on function public.ops_console(uuid,jsonb),public.worker_alerts(),
  public.worker_delivery_claim(text),public.worker_delivery_finish(uuid,uuid,text) from public,anon,authenticated;
grant execute on function public.ops_console(uuid,jsonb),public.worker_alerts(),
  public.worker_delivery_claim(text),public.worker_delivery_finish(uuid,uuid,text) to service_role;
notify pgrst,'reload schema';
