-- S4-B2 Owner decisions, confirmed by the Owner on 2026-12-30:
-- one role per operator, two-person fault confirmation (attended and
-- excused verdicts stay one-person), and no manual refund recording --
-- refunds are Worker-only. The registry remains empty by default.
-- .038 allowed multiple roles and a refund.record permission ceiling.
-- Refuse the upgrade explicitly instead of deleting operator state:
-- the Owner first revokes extra roles (registry, or owner SQL for a
-- registry_admin holder) and removes any refund.record permission
-- row, then reruns this migration. See README for the procedure.
do $$
declare
  v_multi_role bigint;
  v_manual_refund bigint;
begin
  select count(*) into v_multi_role from (
    select operator_id from reel_private.operator_role
    group by operator_id having count(*) > 1) multi;
  select count(*) into v_manual_refund from reel_private.operator_permission
    where action = 'refund.record';
  if v_multi_role > 0 or v_manual_refund > 0 then
    raise exception 'S4-B2 upgrade preflight: % operator(s) hold multiple roles and % refund.record permission row(s) exist. Revoke extra roles via the registry and delete refund.record permission rows, then rerun migration .040.',
      v_multi_role, v_manual_refund;
  end if;
end;
$$;
alter table reel_private.operator_role add constraint operator_single_role unique (operator_id);
alter table reel_private.operator_permission add constraint no_manual_refund
  check (action <> 'refund.record');
alter table reel_private.audit_log
  drop constraint audit_log_reason_code_check,
  add constraint audit_log_reason_code_check check (reason_code in (
    'manual_enrollment', 'access_granted', 'access_revoked', 'access_suspended',
    'access_restored', 'case_viewed', 'pg_match', 'overdue_acknowledged',
    'attendance_confirmed', 'excusing_evidence', 'fault_evidence')),
  drop constraint audit_log_result_check,
  add constraint audit_log_result_check check (result in ('applied', 'viewed', 'proposed'));

alter table reel_private.settlement_case add column overdue_acknowledged_at timestamptz;
create index settlement_overdue_ack_idx on reel_private.settlement_case(id)
  where overdue_acknowledged_at is null and review_deadline_at is not null;

-- A fault proposal is a stored cross-time authorization artifact tied to
-- the settlement.review permission. Revoking and re-granting that
-- permission must not revive an old proposal. A policy epoch captures
-- the permission generation at proposal time; validity reads take no
-- epoch lock, so this adds no lock-order cycle against
-- operator_authorize (accounts, then permission FOR SHARE) and leaves
-- B1 operator revision semantics untouched.
create table reel_private.settlement_review_policy (
  id boolean primary key check (id),
  epoch bigint not null default 0 check (epoch >= 0)
);
insert into reel_private.settlement_review_policy values (true, 0);
alter table reel_private.settlement_review_policy enable row level security;
create function reel_private.settlement_review_policy_changed()
returns trigger language plpgsql set search_path = '' as $$
begin
  update reel_private.settlement_review_policy set epoch = epoch + 1 where id;
  return coalesce(new, old);
end;
$$;
create trigger settlement_review_policy_granted
  after insert on reel_private.operator_permission
  for each row when (new.role_name = 'settlement_reviewer'
    and new.action = 'settlement.review')
  execute function reel_private.settlement_review_policy_changed();
create trigger settlement_review_policy_revoked
  after delete on reel_private.operator_permission
  for each row when (old.role_name = 'settlement_reviewer'
    and old.action = 'settlement.review')
  execute function reel_private.settlement_review_policy_changed();

create table reel_private.fault_proposal (
  case_id uuid not null references reel_private.settlement_case,
  participant_id uuid not null,
  revision bigint not null,
  reviewer_id uuid not null references reel_private.operator_account,
  reviewer_revision bigint not null,
  policy_epoch bigint not null,
  primary key (case_id, participant_id, revision)
);
alter table reel_private.fault_proposal enable row level security;

-- A permanent failure must block the existing .026 retry path. Never
-- turn an unknown outcome into a fresh refund attempt.
create function reel_private.escalate_permanent_refund()
returns trigger language plpgsql set search_path = '' as $$
begin
  insert into reel_private.reconciliation_case(kind, provider, obligation_id,
      provider_payment_id, dedupe_key)
    select 'refund_unknown_escalation', p.provider, new.obligation_id, p.id,
      'refund-permanent:' || new.id::text
    from reel_private.provider_payment p where p.id = new.provider_payment_id
    on conflict (dedupe_key) do nothing;
  return new;
end;
$$;
create trigger permanent_refund after update of status on reel_private.payment_refund
  for each row when (new.status = 'failed' and new.failure_code in ('account_closed','permanent_failure'))
  execute function reel_private.escalate_permanent_refund();

insert into reel_private.reconciliation_case(kind, provider, obligation_id, provider_payment_id, dedupe_key)
  select 'refund_unknown_escalation', p.provider, r.obligation_id, p.id,
    'refund-permanent:' || r.id::text
  from reel_private.payment_refund r join reel_private.provider_payment p on p.id = r.provider_payment_id
  where r.status = 'failed' and r.failure_code in ('account_closed', 'permanent_failure')
    and p.status = 'refund_pending' and not exists (
      select from reel_private.payment_refund newer
      where newer.provider_payment_id = p.id and newer.status <> 'failed')
  on conflict (dedupe_key) do nothing;

-- An unresolved intent and a refund for an unknown ID previously had
-- inbox entries but no case. Link by internal IDs, without copying payloads.
create function reel_private.escalate_unknown_event()
returns trigger language plpgsql set search_path = '' as $$
begin
  if new.result_code = 'intent_unknown' then
    insert into reel_private.reconciliation_case(kind, provider, event_id, obligation_id, dedupe_key)
      select 'unknown_approval', new.provider, new.event_id, i.obligation_id,
        'intent-unknown:' || i.id::text
      from reel_private.payment_intent i where i.id = (new.payload->>'intentId')::uuid
      on conflict (dedupe_key) do nothing;
  elsif new.result_code = 'unknown_refund' then
    insert into reel_private.reconciliation_case(kind, provider, event_id, dedupe_key)
      values ('refund_unknown_escalation', new.provider, new.event_id,
        'unknown-refund:' || new.provider || ':' || new.event_id)
      on conflict (dedupe_key) do nothing;
  end if;
  return new;
end;
$$;
create trigger unknown_financial_event after update of result_code on reel_private.provider_event_inbox
  for each row execute function reel_private.escalate_unknown_event();

-- Preserve unresolved outcomes already ingested on .038. A missing or
-- malformed intent link cannot become evidence for a different charge.
insert into reel_private.reconciliation_case(kind, provider, event_id, obligation_id, dedupe_key)
  select 'unknown_approval', e.provider, e.event_id, i.obligation_id, 'intent-unknown:' || i.id::text
  from reel_private.provider_event_inbox e join reel_private.payment_intent i
    on i.id::text = e.payload->>'intentId'
  where e.result_code = 'intent_unknown' and i.status = 'unknown'
  on conflict (dedupe_key) do nothing;
insert into reel_private.reconciliation_case(kind, provider, event_id, dedupe_key)
  select 'refund_unknown_escalation', e.provider, e.event_id,
    'unknown-refund:' || e.provider || ':' || e.event_id
  from reel_private.provider_event_inbox e where e.result_code = 'unknown_refund'
  on conflict (dedupe_key) do nothing;

-- An operator can only acknowledge an already recorded provider result.
-- The evidence must be the exact transaction, not a sibling payment on the
-- same obligation. The server-only ingest remains the sole money writer.
create function reel_private.reconciliation_verified(c reel_private.reconciliation_case)
returns boolean language sql stable set search_path = '' as $$
  select case
    when c.kind = 'refund_unknown_escalation' and c.dedupe_key like 'refund-unknown:%' then
      exists (select from reel_private.payment_refund r
        join reel_private.provider_payment p on p.id = r.provider_payment_id
        join reel_private.provider_event_inbox e on e.provider = p.provider
        where c.dedupe_key = 'refund-unknown:' || r.id::text
          and r.obligation_id = c.obligation_id and p.provider = c.provider
          and p.status = 'refunded' and r.status = 'succeeded'
          and r.amount_krw = p.amount_krw and r.currency = p.currency
          and e.event_type = 'refund.succeeded' and e.result_code = 'refund_succeeded'
          and e.payload->>'refundId' = r.id::text
          and e.payload->>'providerRefundRef' = r.provider_refund_ref)
    when c.kind = 'unknown_approval' and c.dedupe_key like 'intent-unknown:%' then
      exists (select from reel_private.payment_intent i
        join reel_private.provider_payment p on p.intent_id = i.id
        join reel_private.provider_event_inbox e on e.provider = p.provider
        where c.dedupe_key = 'intent-unknown:' || i.id::text
          and i.obligation_id = c.obligation_id and p.obligation_id = i.obligation_id
          and p.provider = c.provider and i.status = 'succeeded'
          and i.provider_ref = p.provider_payment_ref and p.amount_krw = 10000 and p.currency = 'KRW'
          and p.status in ('approved','refunded')
          and not exists (select from reel_private.provider_payment other
            where other.intent_id = i.id and other.id <> p.id and other.status <> 'refunded')
          and e.result_code in ('confirmed','obligation_paid','late_approval_refund_created',
            'duplicate_approval_refund_created','confirm_after_start_pending','confirmation_blocked')
          and (e.result_code <> 'confirmation_blocked' or (p.status = 'refunded' and exists (
            select from reel_private.payment_refund r
            join reel_private.provider_event_inbox result on result.provider = p.provider
            where r.provider_payment_id = p.id and r.status = 'succeeded'
              and r.amount_krw = p.amount_krw and r.currency = p.currency
              and result.result_code = 'refund_succeeded'
              and result.payload->>'refundId' = r.id::text
              and result.payload->>'providerRefundRef' = r.provider_refund_ref)))
          and e.event_type = 'payment.approved' and e.payload->>'intentId' = i.id::text
          and e.payload->>'providerPaymentRef' = p.provider_payment_ref
          and e.payload->>'amountKrw' = p.amount_krw::text and e.payload->>'currency' = p.currency)
      or exists (select from reel_private.payment_intent i
        join reel_private.provider_event_inbox e on e.provider = c.provider
        where c.dedupe_key = 'intent-unknown:' || i.id::text
          and i.obligation_id = c.obligation_id and i.status = 'failed'
          and e.event_type = 'payment.failed' and e.result_code = 'intent_failed'
          and e.payload->>'intentId' = i.id::text
          and not exists (select from reel_private.provider_payment p where p.intent_id = i.id))
    when c.kind = 'settlement_review_overdue' then
      exists (select from reel_private.settlement_case s
        where c.dedupe_key = 'settlement-review-overdue:' || s.id::text
          and s.overdue_acknowledged_at is not null
          and not exists (select from reel_private.payment_obligation o
            where o.application_reservation_id = s.application_reservation_id and o.status = 'held'
              and not exists (select from reel_private.attendance_adjudication a
                join reel_private.meeting m on m.id = a.meeting_id
                where m.application_reservation_id = s.application_reservation_id
                  and a.account_id = o.account_id and a.basis = 'operator_review')))
    else false end;
$$;

-- Case-scoped opaque IDs prevent a reviewer correlating participants across cases.
create function reel_private.case_participant(p_case uuid, p_account uuid)
returns uuid language sql immutable strict set search_path = '' as $$
  select left(encode(extensions.digest(p_case::text || p_account::text,'sha256'), 'hex'), 32)::uuid;
$$;

create function reel_private.reviewable(s reel_private.settlement_case, p_account uuid)
returns boolean language sql stable set search_path = '' as $$
  select s.status = 'held_external_review'
    and (s.dispute_deadline_at is null or s.dispute_deadline_at < statement_timestamp())
    and exists (select from reel_private.payment_obligation o
      join reel_private.meeting m on m.application_reservation_id = o.application_reservation_id
      join reel_private.meeting_participant mp on mp.meeting_id = m.id and mp.account_id = o.account_id
      where o.application_reservation_id = s.application_reservation_id
        and o.account_id = p_account and o.status = 'held'
        and not exists (select from reel_private.attendance_adjudication a
          where a.meeting_id = m.id and a.account_id = o.account_id and a.basis = 'operator_review'));
$$;

-- The overdue alert stays acknowledgeable after review closes the
-- settlement case: acknowledging records that the deadline was missed,
-- it does not reopen review. A closed case qualifies only while its
-- settlement_review_overdue reconciliation case is still open, so
-- ordinary closed cases never grow an acknowledge action.
create function reel_private.overdue_acknowledgeable(s reel_private.settlement_case)
returns boolean language sql stable set search_path = '' as $$
  select s.review_deadline_at is not null
    and s.review_deadline_at < statement_timestamp()
    and s.overdue_acknowledged_at is null
    and (s.status = 'held_external_review'
      or exists (
        select from reel_private.reconciliation_case c
        where c.status = 'open'
          and c.dedupe_key = 'settlement-review-overdue:' || s.id::text));
$$;

create function reel_private.settlement_actions(s reel_private.settlement_case)
returns text[] language sql stable set search_path = '' as $$
  select array_remove(array[
    case when reel_private.overdue_acknowledgeable(s)
      then 'acknowledge_overdue' end,
    case when exists (select from reel_private.payment_obligation o
        where o.application_reservation_id = s.application_reservation_id
          and reel_private.reviewable(s,o.account_id)) then 'review' end
  ], null);
$$;

create function reel_private.reconciliation_summary(c reel_private.reconciliation_case)
returns jsonb language sql stable set search_path = '' as $$
  select jsonb_build_object('targetId', c.id, 'revision', c.revision,
    'status',c.status, 'cause',case when c.dedupe_key like 'refund-permanent:%' then 'permanent_failure'
      when c.dedupe_key like 'refund-conflict:%' then 'refund_conflict' else c.kind end,
    'createdAt', c.created_at, 'ageSeconds', greatest(0, floor(extract(epoch from statement_timestamp()-c.created_at))),
    'actions', case when c.status = 'open' and reel_private.reconciliation_verified(c)
      then array['resolve'] else array[]::text[] end);
$$;

create function reel_private.settlement_summary(s reel_private.settlement_case)
returns jsonb language sql stable set search_path = '' as $$
  select jsonb_build_object('targetId',s.id, 'revision',s.revision, 'cause',s.reason_code,
    'status',case when reel_private.overdue_acknowledgeable(s) then 'overdue'
      when s.status <> 'held_external_review' then s.status
      when s.review_deadline_at < statement_timestamp() then 'overdue_acknowledged'
      when s.dispute_deadline_at >= statement_timestamp() then 'dispute_window'
      when 'review' = any(reel_private.settlement_actions(s)) then 'pending_review'
      else 'held_external_review' end,
    'createdAt',s.created_at, 'reviewDeadlineAt',s.review_deadline_at,
    'ageSeconds', greatest(0, floor(extract(epoch from statement_timestamp()-s.created_at))),
    'actions',reel_private.settlement_actions(s));
$$;

create function reel_private.finance_queue(p_action text, p_after uuid, p_can_act boolean)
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
        and (s.status = 'held_external_review' or reel_private.overdue_acknowledgeable(s))
        and (p_after is null or s.id > p_after)
    order by id limit 51
  )
  select jsonb_build_object('items', coalesce(jsonb_agg(
    case when p_can_act then item else item || '{"actions":[]}'::jsonb end order by id)
    filter (where n <= 50), '[]'::jsonb), 'nextAfterId', max(id::text) filter (where n = 50 and total > 50))
  from (select *, row_number() over(order by id) n, count(*) over() total from page) rows;
$$;

-- Single validity predicate for a stored fault proposal, shared by the
-- detail projection and the confirmation path so they cannot drift.
-- The proposer must still be an active settlement reviewer at the
-- revision captured when proposing, the settlement.review permission
-- must still be enabled, and its policy epoch must be unchanged since
-- the proposal (no revoke/re-grant cycle in between).
create function reel_private.fault_proposal_valid(p reel_private.fault_proposal)
returns boolean language sql stable set search_path = '' as $$
  select exists (select from reel_private.operator_account a
      join reel_private.operator_role r on r.operator_id = a.id
      where a.id = p.reviewer_id and a.status = 'active'
        and a.revision = p.reviewer_revision and r.role_name = 'settlement_reviewer')
    and exists (select from reel_private.operator_permission
      where role_name = 'settlement_reviewer' and action = 'settlement.review')
    and p.policy_epoch = (select epoch from reel_private.settlement_review_policy where id);
$$;

create function reel_private.settlement_detail(s reel_private.settlement_case, p_actor uuid, p_can_act boolean)
returns jsonb language sql stable set search_path = '' as $$
  select reel_private.settlement_summary(s) || jsonb_build_object(
    'disputeDeadlineAt', s.dispute_deadline_at,
    'participants', coalesce((select jsonb_agg(jsonb_build_object(
      'participantId', reel_private.case_participant(s.id,mp.account_id),
      'canReview', p_can_act and reel_private.reviewable(s,mp.account_id),
      'faultPending', proposal.reviewer_id is not null
        and reel_private.reviewable(s,mp.account_id),
      'canConfirmFault', p_can_act and reel_private.reviewable(s,mp.account_id)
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

create function reel_private.reconciliation_detail(c reel_private.reconciliation_case)
returns jsonb language sql stable set search_path = '' as $$
  select reel_private.reconciliation_summary(c) || jsonb_build_object(
    'obligationStatus', (select o.status from reel_private.payment_obligation o where o.id = c.obligation_id),
    'payments', (select coalesce(jsonb_agg(jsonb_build_object('amountKrw',p.amount_krw,
      'currency',p.currency, 'status',p.status, 'refunds',
      (select coalesce(jsonb_agg(jsonb_build_object('amountKrw',r.amount_krw, 'status',r.status)
        order by r.created_at,r.id),'[]'::jsonb)
        from reel_private.payment_refund r where r.provider_payment_id = p.id))
        order by p.created_at,p.id),'[]'::jsonb)
      from reel_private.provider_payment p
      where p.id = c.provider_payment_id or (c.provider_payment_id is null and p.obligation_id = c.obligation_id)));
$$;

-- Lock order: operator(s), meeting anchor, settlement row, then the
-- existing domain writer. Worker changes invalidate a proposal by revision.
create function reel_private.review_financial_case(
  s reel_private.settlement_case, actor reel_private.operator_role, participant uuid, reason text
) returns text language plpgsql set search_path = '' as $$
declare
  account uuid;
  proposal reel_private.fault_proposal;
  actor_revision bigint;
  verdict text;
begin
  select o.account_id into account from reel_private.payment_obligation o
    where o.application_reservation_id = s.application_reservation_id
      and reel_private.case_participant(s.id,o.account_id) = participant;
  if account is null or not reel_private.reviewable(s,account) then
    raise sqlstate 'PT409' using message = 'STATE_CONFLICT';
  end if;
  verdict := case reason when 'attendance_confirmed' then 'attended'
    when 'excusing_evidence' then 'absent_excused' when 'fault_evidence' then 'absent_fault' end;
  select * into proposal from reel_private.fault_proposal
    where case_id = s.id and participant_id = participant and revision = s.revision;
  if verdict = 'absent_fault' then
    if not found or not reel_private.fault_proposal_valid(proposal) then
      select revision into actor_revision from reel_private.operator_account where id = actor.operator_id;
      update reel_private.settlement_case set updated_at = clock_timestamp()
        where id = s.id returning revision into s.revision;
      insert into reel_private.fault_proposal
        values (s.id, participant, s.revision, actor.operator_id, actor_revision,
          (select epoch from reel_private.settlement_review_policy where id));
      return 'proposed';
    end if;
    if proposal.reviewer_id = actor.operator_id then
      raise sqlstate 'PT403' using message = 'FORBIDDEN';
    end if;
  end if;
  perform reel_private.meeting_settlement_review(coalesce(s.application_id,s.reunion_proposal_id), account, verdict);
  return 'applied';
end;
$$;

-- Single service endpoint, with a closed mapping from operation to action.
-- No caller-supplied actor, role, provider result, amount or free text.
create function public.ops_finance(p_proof uuid, p_request jsonb)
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
begin
  if not coalesce(case op
    when 'list' then action_name in ('settlement.view','reconciliation.view')
    when 'detail' then action_name in ('settlement.view','reconciliation.view')
    when 'review' then action_name = 'settlement.review'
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
    or p_request <> jsonb_build_object('action',action_name,'operation',op,'targetId',target,
      'expectedRevision',expected,'idempotencyKey',idem,'participantId',participant,'reasonCode',reason)
    or (op = 'review') <> (participant is not null)
    or not coalesce(case op
      when 'detail' then reason = 'case_viewed'
      when 'review' then reason in ('attendance_confirmed','excusing_evidence','fault_evidence')
      when 'resolve' then reason in ('pg_match','overdue_acknowledged')
      when 'acknowledge_overdue' then reason = 'overdue_acknowledged' end,false) then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  if op = 'review' and reason = 'fault_evidence' then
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
    if op = 'review' then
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
  else
    outcome := reel_private.review_financial_case(s,actor,participant,reason);
    select revision into revision_after from reel_private.settlement_case where id = target;
  end if;
  receipt := reel_private.operator_audit(actor,action_name,domain,target,reason,idem,p_request,
    expected,revision_after,null,outcome);
  return coalesce(detail,receipt);
end;
$$;

revoke all on reel_private.fault_proposal, reel_private.settlement_review_policy
  from public, anon, authenticated, service_role;
revoke execute on all functions in schema reel_private from public, anon, authenticated, service_role;
revoke execute on function public.ops_finance(uuid,jsonb) from public, anon, authenticated, service_role;
grant execute on function public.ops_finance(uuid,jsonb) to service_role;
notify pgrst, 'reload schema';
