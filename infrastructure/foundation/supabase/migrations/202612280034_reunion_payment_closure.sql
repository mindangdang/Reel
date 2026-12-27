-- The proposal and its reservation are immutable anchors for the same
-- provider, refund and settlement ledgers as an initial meeting.
alter table reel_private.reunion_proposal
  drop constraint reunion_proposal_status_check,
  drop constraint reunion_proposal_check2,
  add constraint reunion_proposal_status_check check (status in (
    'proposed','consenting','consent_complete','payment_pending','confirmed',
    'declined','expired','withdrawn','invalidated','payment_failed','cancelled')),
  add constraint reunion_proposal_decided_check check (
    (status in ('declined','expired','withdrawn','invalidated','payment_failed','cancelled'))
    = (decided_at is not null));

alter table reel_private.settlement_case
  add column reunion_proposal_id uuid references reel_private.reunion_proposal(id);
update reel_private.settlement_case c set reunion_proposal_id = r.reunion_proposal_id
from reel_private.application_reservation r
where r.id = c.application_reservation_id and c.application_id is null;
alter table reel_private.settlement_case add constraint settlement_case_anchor_check
  check ((application_id is null) <> (reunion_proposal_id is null));

create function reel_private.reunion_payment_dto(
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
    'myIntent', (select jsonb_build_object('intentId', i.id, 'status', i.status)
      from reel_private.payment_intent i where i.obligation_id = o.id
      order by (i.status in ('created','processing','unknown')) desc,
        i.created_at desc, i.id desc limit 1))
  from (select 1) seed
  left join reel_private.application_reservation r on r.id = p_proposal.reservation_id
  left join reel_private.payment_obligation o
    on o.application_reservation_id = r.id and o.account_id = p_actor;
$$;

create function public.reunion_payment_status(p_proposal_id uuid)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_actor uuid;
declare v_locked record;
begin
  if p_proposal_id is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  select * into v_locked from reel_private.reunion_lock(v_actor, p_proposal_id);
  return jsonb_build_object('data',
    reel_private.reunion_payment_dto(v_locked.o_proposal, v_actor));
end $$;

-- Both public entry points authorize and lock their own aggregate before
-- entering the shared intent state machine. Never accept an arbitrary actor.
create function reel_private.payment_intent_start(
  v_actor uuid, p_application_id uuid, p_proposal_id uuid, p_status text,
  p_idempotency_key uuid
) returns jsonb language plpgsql volatile set search_path = '' as $$
declare v_anchor uuid := coalesce(p_application_id, p_proposal_id);
declare v_action text := case when p_proposal_id is null then 'payment_intent_create'
                              else 'reunion_payment_intent_create' end;
declare v_reservation reel_private.application_reservation%rowtype;
declare v_obligation reel_private.payment_obligation%rowtype;
declare v_intent reel_private.payment_intent%rowtype;
declare v_canonical text;
declare v_replay jsonb;
begin
  v_canonical := jsonb_build_object('action', v_action,
    case when p_proposal_id is null then 'applicationId' else 'proposalId' end,
    v_anchor)::text;
  v_replay := reel_private.receipt_lookup(v_actor, v_action, v_anchor,
    p_idempotency_key, v_canonical);
  if v_replay is not null then return v_replay; end if;
  if exists (select 1 from reel_private.payment_intent
    where account_id = v_actor and idempotency_key = p_idempotency_key) then
    raise sqlstate 'PT422' using message = 'IDEMPOTENCY_KEY_CONFLICT';
  end if;
  if p_status <> 'payment_pending' then
    raise sqlstate 'PT409' using message = 'INVALID_STATE';
  end if;
  select * into v_reservation
    from reel_private.application_reservation
    where (application_id = p_application_id or reunion_proposal_id = p_proposal_id) and status = 'tentative'
    for update;
  if not found then
    raise sqlstate 'PT409' using message = 'INVALID_STATE';
  end if;
  select * into v_obligation from reel_private.payment_obligation
    where application_reservation_id = v_reservation.id
      and account_id = v_actor
    for update;
  if not found then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  if v_obligation.status in ('paid', 'refund_pending', 'refunded') then
    raise sqlstate 'PT409' using message = 'PAYMENT_ALREADY_PAID';
  end if;
  if v_obligation.status <> 'due' then
    raise sqlstate 'PT409' using message = 'INVALID_STATE';
  end if;
  if clock_timestamp() > v_obligation.payment_deadline then
    raise sqlstate 'PT409' using message = 'PAYMENT_DEADLINE_PASSED';
  end if;
  select * into v_intent from reel_private.payment_intent
    where obligation_id = v_obligation.id
      and status in ('created', 'processing', 'unknown')
    for update;
  if found then
    raise sqlstate 'PT409' using message = 'PAYMENT_INTENT_ACTIVE';
  end if;
  insert into reel_private.payment_intent(
      obligation_id, account_id, provider, idempotency_key,
      status, expires_at)
    values (
      v_obligation.id, v_actor, 'fake', p_idempotency_key,
      'created', v_obligation.payment_deadline)
    returning * into v_intent;
  v_replay := jsonb_build_object('data', jsonb_build_object(
    'intentId', v_intent.id,
    'obligationId', v_obligation.id,
    'provider', v_intent.provider,
    'status', v_intent.status,
    'amountKrw', 10000, 'currency', 'KRW',
    'paymentDeadline', v_obligation.payment_deadline));
  v_replay := jsonb_set(v_replay, '{data}', v_replay->'data' || case
    when p_proposal_id is null then jsonb_build_object('applicationId', p_application_id)
    else jsonb_build_object('proposalId', p_proposal_id) end);
  perform reel_private.receipt_store(
    v_actor, v_action, v_anchor,
    p_idempotency_key, v_canonical, v_replay);
  return v_replay;
end $$;

create or replace function public.payment_intent_create(
  p_application_id uuid, p_idempotency_key uuid
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_app reel_private.application%rowtype;
begin
  if p_application_id is null or p_idempotency_key is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  v_app := reel_private.application_lock(v_actor, p_application_id);
  perform reel_private.meeting_require_sender(v_actor);
  return reel_private.payment_intent_start(v_actor, p_application_id, null,
    v_app.status, p_idempotency_key);
end $$;

create function public.reunion_payment_intent_create(
  p_proposal_id uuid, p_idempotency_key uuid
) returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_actor uuid;
declare v_locked record;
begin
  if p_proposal_id is null or p_idempotency_key is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  select * into v_locked from reel_private.reunion_lock(v_actor, p_proposal_id);
  perform reel_private.meeting_require_sender(v_actor);
  if (v_locked.o_group).status = 'dissolved' or (v_locked.o_proposal).waiver_requested then
    raise sqlstate 'PT409' using message = 'INVALID_STATE';
  end if;
  return reel_private.payment_intent_start(v_actor, null, p_proposal_id,
    (v_locked.o_proposal).status, p_idempotency_key);
end $$;


-- Resolve the immutable anchor before touching any charge or refund.
-- Ingestion keeps a valid provider approval time even if delivery was late.
create function reel_private.reunion_anchor_lock(p_proposal uuid)
returns reel_private.reunion_proposal language plpgsql volatile set search_path = '' as $$
declare v_group_id uuid;
declare v_proposal reel_private.reunion_proposal%rowtype;
begin
  select group_id into v_group_id from reel_private.reunion_proposal where id = p_proposal;
  if not found then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  perform reel_private.formation_lock_guards(reel_private.group_member_ids(v_group_id), true);
  perform 1 from reel_private.meeting_group where id = v_group_id for update;
  select * into v_proposal from reel_private.reunion_proposal where id = p_proposal for update;
  perform 1 from reel_private.application_reservation where id = v_proposal.reservation_id for update;
  return v_proposal;
end $$;

create function reel_private.payment_anchor_lock(p_obligation reel_private.payment_obligation)
returns text language plpgsql volatile set search_path = '' as $$
declare v_proposal reel_private.reunion_proposal%rowtype;
declare v_group reel_private.meeting_group%rowtype;
begin
  if p_obligation.application_id is not null then
    return (reel_private.reservation_lock_application(p_obligation.application_id)).status;
  end if;
  v_proposal := reel_private.reunion_anchor_lock(p_obligation.reunion_proposal_id);
  if v_proposal.status = 'payment_pending' then
    select * into v_group from reel_private.meeting_group where id = v_proposal.group_id;
    if v_group.status <> 'retained' or reel_private.group_any_pair_blocked(v_group.id)
      or exists (select 1 from reel_private.meeting_group_member m
        join reel_private.user_account u on u.id = m.account_id
        join reel_private.account_guard a on a.principal_id = m.account_id
        where m.group_id = v_group.id and (m.left_at is not null
          or a.access_revoked or u.account_state <> 'normal')) then
      v_proposal := reel_private.reunion_terminate(
        v_group, v_proposal, 'invalidated', 'confirmation_blocked');
    end if;
  end if;
  return v_proposal.status;
end $$;

create or replace function public.payment_provider_event_ingest(
  p_provider text, p_event_id text, p_event_type text,
  p_payload jsonb
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_inbox reel_private.provider_event_inbox%rowtype;
declare v_intent reel_private.payment_intent%rowtype;
declare v_obligation reel_private.payment_obligation%rowtype;
declare v_status_before text;
declare v_proposal reel_private.reunion_proposal%rowtype;
declare v_group reel_private.meeting_group%rowtype;
declare v_payment reel_private.provider_payment%rowtype;
declare v_refund reel_private.payment_refund%rowtype;
declare v_result text := 'ignored';
declare v_status text := 'processed';
declare v_approved_at timestamptz;
declare v_amount integer;
declare v_currency text;
declare v_ref text;
begin
  if p_provider is null or p_provider <> 'fake'
     or p_event_id is null
     or char_length(p_event_id) not between 1 and 200
     or p_event_type is null
     or p_payload is null
     or jsonb_typeof(p_payload) <> 'object' then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  insert into reel_private.provider_event_inbox(
      provider, event_id, event_type, payload, payload_digest)
    values (
      p_provider, p_event_id, p_event_type, p_payload,
      extensions.digest(convert_to(p_payload::text, 'UTF8'),
                        'sha256'))
    on conflict (provider, event_id) do nothing
    returning * into v_inbox;
  if v_inbox.id is null then
    select * into v_inbox from reel_private.provider_event_inbox
      where provider = p_provider and event_id = p_event_id;
    if v_inbox.event_type <> p_event_type or v_inbox.payload <> p_payload then
      raise sqlstate 'PT422' using message = 'IDEMPOTENCY_KEY_CONFLICT';
    end if;
    return jsonb_build_object('data', jsonb_build_object(
      'eventId', p_event_id, 'duplicate', true,
      'status', v_inbox.status,
      'resultCode', v_inbox.result_code));
  end if;

  if p_event_type in ('payment.approved', 'payment.failed',
                      'payment.unknown') then
    select * into v_intent from reel_private.payment_intent
      where id = nullif(p_payload->>'intentId', '')::uuid;
    if not found then
      insert into reel_private.reconciliation_case(
          kind, provider, event_id, detail, dedupe_key)
        values (
          'unknown_approval', p_provider, p_event_id, p_payload,
          'unknown-approval:' || p_provider || ':' || p_event_id)
        on conflict (dedupe_key) do nothing;
      v_status := 'reconciliation_required';
      v_result := 'unknown_intent';
    else
      select * into v_obligation
        from reel_private.payment_obligation
        where id = v_intent.obligation_id;
      -- Canonical lock set before touching payment rows.
      v_status_before := reel_private.payment_anchor_lock(v_obligation);
      select * into v_obligation
        from reel_private.payment_obligation
        where id = v_intent.obligation_id for update;
      select * into v_intent from reel_private.payment_intent
        where id = v_intent.id for update;
      if p_event_type = 'payment.failed' then
        if v_intent.status in ('created', 'processing',
                               'unknown') then
          update reel_private.payment_intent set
            status = 'failed',
            failure_code = coalesce(
              nullif(p_payload->>'failureCode', ''),
              'provider_declined'),
            updated_at = clock_timestamp()
          where id = v_intent.id;
          v_result := 'intent_failed';
        else
          v_result := 'intent_already_terminal';
        end if;
      elsif p_event_type = 'payment.unknown' then
        if v_intent.status in ('created', 'processing') then
          update reel_private.payment_intent set
            status = 'unknown', updated_at = clock_timestamp()
          where id = v_intent.id;
          v_result := 'intent_unknown';
        else
          v_result := 'intent_already_terminal';
        end if;
      else
        v_ref := nullif(p_payload->>'providerPaymentRef', '');
        v_amount := nullif(p_payload->>'amountKrw', '')::integer;
        v_currency := nullif(p_payload->>'currency', '');
        v_approved_at :=
          nullif(p_payload->>'approvedAt', '')::timestamptz;
        if v_ref is null or v_amount is null
           or v_currency is null or v_approved_at is null then
          raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
        end if;
        insert into reel_private.provider_payment(
            intent_id, obligation_id, provider,
            provider_payment_ref, amount_krw, currency, status,
            approved_at, held_reason)
          values (
            v_intent.id, v_obligation.id, p_provider, v_ref,
            v_amount, v_currency, 'held', v_approved_at,
            'pending_disposition')
          on conflict (provider, provider_payment_ref) do nothing
          returning * into v_payment;
        if v_payment.id is null then
          -- Same provider charge redelivered under a new event
          -- id: already recorded and disposed; no-op.
          v_result := 'provider_payment_duplicate';
        elsif v_amount <> 10000 or v_currency <> 'KRW' then
          update reel_private.provider_payment set
            held_reason = 'amount_mismatch',
            updated_at = clock_timestamp()
          where id = v_payment.id;
          insert into reel_private.reconciliation_case(
              kind, provider, event_id, obligation_id,
              provider_payment_id, detail, dedupe_key)
            values (
              'amount_mismatch', p_provider, p_event_id,
              v_obligation.id, v_payment.id, p_payload,
              'amount-mismatch:' || v_payment.id::text)
            on conflict (dedupe_key) do nothing;
          update reel_private.payment_intent set
            status = 'unknown', updated_at = clock_timestamp()
          where id = v_intent.id
            and status in ('created', 'processing');
          v_status := 'reconciliation_required';
          v_result := 'amount_mismatch';
        elsif v_obligation.status in ('paid', 'refund_pending',
                                      'refunded', 'held')
              and v_status_before in ('payment_pending',
                                   'confirmed') then
          -- F16 duplicate approval on an already-paid
          -- obligation: full refund obligation immediately;
          -- double charge never stays with the user.
          update reel_private.provider_payment set
            status = 'approved', held_reason = null,
            updated_at = clock_timestamp()
          where id = v_payment.id
          returning * into v_payment;
          insert into reel_private.payment_refund(
              obligation_id, provider_payment_id, account_id,
              reason_code, idempotency_key)
            values (
              v_obligation.id, v_payment.id,
              v_obligation.account_id, 'duplicate_approval',
              gen_random_uuid())
            on conflict do nothing;
          update reel_private.provider_payment set
            status = 'refund_pending',
            updated_at = clock_timestamp()
          where id = v_payment.id;
          v_result := 'duplicate_approval_refund_created';
        elsif v_status_before <> 'payment_pending'
              or v_obligation.status <> 'due'
              or v_approved_at > v_obligation.payment_deadline then
          -- Decision 1 (2026-12-26): an approval after the
          -- payment deadline, or arriving after the
          -- application terminated, is refunded in full and
          -- never revives confirmation. (approved_at <=
          -- deadline stays valid however late the webhook
          -- arrives: that is the branch below.) The refund
          -- binds to this provider_payment, so the one-active
          -- / one-succeeded refund invariants still cap
          -- outflow at the amount charged.
          update reel_private.provider_payment set
            status = 'approved', held_reason = null,
            updated_at = clock_timestamp()
          where id = v_payment.id
          returning * into v_payment;
          insert into reel_private.payment_refund(
              obligation_id, provider_payment_id, account_id,
              reason_code, idempotency_key)
            values (
              v_obligation.id, v_payment.id,
              v_obligation.account_id, 'late_approval',
              gen_random_uuid())
            on conflict do nothing;
          update reel_private.provider_payment set
            status = 'refund_pending',
            updated_at = clock_timestamp()
          where id = v_payment.id;
          v_result := 'late_approval_refund_created';
        else
          update reel_private.provider_payment set
            status = 'approved', held_reason = null,
            updated_at = clock_timestamp()
          where id = v_payment.id;
          update reel_private.payment_obligation set
            status = 'paid', paid_at = v_approved_at,
            revision = revision + 1,
            updated_at = clock_timestamp()
          where id = v_obligation.id;
          if v_obligation.application_id is not null then
            v_result := reel_private.payment_maybe_confirm(v_obligation.application_id);
          else
            select * into v_proposal from reel_private.reunion_proposal
              where id = v_obligation.reunion_proposal_id;
            select * into v_group from reel_private.meeting_group where id = v_proposal.group_id;
            v_proposal := reel_private.reunion_maybe_confirm_paid(v_group, v_proposal);
            v_result := case when v_proposal.status = 'confirmed'
              then 'confirmed' else 'awaiting_payment' end;
          end if;
          if v_result = 'awaiting_payment' then
            v_result := 'obligation_paid';
          end if;
        end if;
        -- An accepted charge settles its own attempt even when it needs a
        -- refund. Keep the first provider reference on a repeated attempt.
        if v_payment.id is not null and v_amount = 10000 and v_currency = 'KRW' then
          update reel_private.payment_intent set
            status = 'succeeded', provider_ref = v_ref, failure_code = null,
            updated_at = clock_timestamp()
          where id = v_intent.id and status <> 'succeeded';
        end if;
      end if;
    end if;
  elsif p_event_type in ('refund.succeeded', 'refund.failed',
                         'refund.unknown') then
    select * into v_refund from reel_private.payment_refund
      where id = nullif(p_payload->>'refundId', '')::uuid;
    if found then
      -- Same guard/team/plan/application order as cancellation and settlement.
      select * into v_obligation from reel_private.payment_obligation
        where id = v_refund.obligation_id;
      v_status_before := reel_private.payment_anchor_lock(v_obligation);
      perform 1 from reel_private.payment_obligation
        where id = v_obligation.id for update;
      perform 1 from reel_private.provider_payment
        where id = v_refund.provider_payment_id for update;
      select * into v_refund from reel_private.payment_refund
        where id = v_refund.id for update;
    end if;
    if not found then
      v_status := 'reconciliation_required';
      v_result := 'unknown_refund';
    elsif v_refund.status = 'succeeded' then
      v_result := 'refund_already_succeeded';
    elsif v_refund.status = 'failed' then
      -- A conflicting success after a definitive failure may race a replacement.
      -- Stop any replacement and require reconciliation before further outflow.
      if p_event_type = 'refund.succeeded' then
        update reel_private.payment_refund set status = 'unknown',
          claimed_by = null, claimed_until = null, updated_at = clock_timestamp()
        where provider_payment_id = v_refund.provider_payment_id
          and status in ('requested', 'processing');
        insert into reel_private.reconciliation_case(
            kind, provider, event_id, obligation_id, provider_payment_id, detail, dedupe_key)
          values ('refund_unknown_escalation', p_provider, p_event_id,
            v_refund.obligation_id, v_refund.provider_payment_id, p_payload,
            'refund-conflict:' || v_refund.id::text)
          on conflict (dedupe_key) do nothing;
        v_status := 'reconciliation_required';
        v_result := 'refund_unknown';
      else
        v_result := 'refund_failed';
      end if;
    elsif v_refund.status = 'unknown' and p_event_type <> 'refund.succeeded' then
      v_status := 'reconciliation_required';
      v_result := 'refund_unknown';
    elsif p_event_type = 'refund.succeeded' then
      update reel_private.payment_refund set
        status = 'succeeded',
        provider_refund_ref = coalesce(
          nullif(p_payload->>'providerRefundRef', ''),
          provider_refund_ref),
        claimed_by = null, claimed_until = null,
        updated_at = clock_timestamp()
      where id = v_refund.id;
      update reel_private.provider_payment set
        status = 'refunded', updated_at = clock_timestamp()
      where id = v_refund.provider_payment_id;
      -- Only the obligation's own refund settles it; a
      -- duplicate-approval refund leaves a paid obligation paid.
      update reel_private.payment_obligation set
        status = 'refunded', refunded_at = clock_timestamp(),
        held_reason = null, revision = revision + 1,
        updated_at = clock_timestamp()
      where id = v_refund.obligation_id
        and status = 'refund_pending'
        and v_refund.reason_code not in ('duplicate_approval', 'late_approval');
      v_result := 'refund_succeeded';
    elsif p_event_type = 'refund.failed' then
      update reel_private.payment_refund set
        status = 'failed',
        failure_code = coalesce(
          nullif(p_payload->>'failureCode', ''),
          'provider_refund_failed'),
        claimed_by = null, claimed_until = null,
        updated_at = clock_timestamp()
      where id = v_refund.id;
      -- The original obligation stays refund_pending; the worker opens
      -- a fresh refund row on its next claim cycle.
      v_result := 'refund_failed';
    else
      update reel_private.payment_refund set
        status = 'unknown', claimed_by = null,
        claimed_until = null, updated_at = clock_timestamp()
      where id = v_refund.id
        and status in ('requested', 'processing');
      insert into reel_private.reconciliation_case(
          kind, provider, event_id, obligation_id, detail,
          dedupe_key)
        values (
          'refund_unknown_escalation', p_provider, p_event_id,
          v_refund.obligation_id, p_payload,
          'refund-unknown:' || v_refund.id::text)
        on conflict (dedupe_key) do nothing;
      v_status := 'reconciliation_required';
      v_result := 'refund_unknown';
    end if;
  else
    v_result := 'unknown_event_type';
  end if;

  update reel_private.provider_event_inbox set
    status = v_status, result_code = v_result,
    processed_at = clock_timestamp()
  where id = v_inbox.id;
  return jsonb_build_object('data', jsonb_build_object(
    'eventId', p_event_id, 'duplicate', false,
    'status', v_status, 'resultCode', v_result));
end $$;

create or replace function reel_private.settlement_open(
  p_meeting reel_private.meeting
) returns void language plpgsql volatile set search_path = '' as $$
declare v_participant record;
declare v_adjudication reel_private.attendance_adjudication%rowtype;
declare v_obligation reel_private.payment_obligation%rowtype;
declare v_case reel_private.settlement_case%rowtype;
declare v_now timestamptz := clock_timestamp();
declare v_any_held boolean := false;
declare v_fault uuid;
declare v_victim_team uuid;
begin
  select * into v_case from reel_private.settlement_case
    where application_reservation_id
            = p_meeting.application_reservation_id
    for update;
  if found and v_case.status = 'closed' then
    return;
  end if;
  for v_participant in
    select mp.account_id, mp.team_id
    from reel_private.meeting_participant mp
    where mp.meeting_id = p_meeting.id
    order by mp.account_id
  loop
    v_adjudication := reel_private.attendance_adjudicate(
      p_meeting, v_participant.account_id);
    select * into v_obligation
    from reel_private.payment_obligation
    where application_reservation_id
            = p_meeting.application_reservation_id
      and account_id = v_participant.account_id
    for update;
    if v_obligation.id is null
       or v_obligation.status = 'waived' then
      continue;
    end if;
    if v_adjudication.status in ('attended', 'absent_excused')
       and v_obligation.status in ('paid', 'held') then
      perform reel_private.payment_create_refund(
        v_obligation, 'attendance_refund');
    elsif v_obligation.status = 'paid' then
      update reel_private.payment_obligation
        set status = 'held',
            held_reason = 'attendance_adjudication',
            revision = revision + 1, updated_at = v_now
      where id = v_obligation.id;
      v_any_held := true;
      if v_fault is null then
        v_fault := v_participant.account_id;
        select distinct mp.team_id into v_victim_team
        from reel_private.meeting_participant mp
        where mp.meeting_id = p_meeting.id
          and mp.team_id <> v_participant.team_id;
      end if;
    elsif v_obligation.status = 'held' then
      v_any_held := true;
      if v_fault is null then
        v_fault := v_participant.account_id;
        select distinct mp.team_id into v_victim_team
        from reel_private.meeting_participant mp
        where mp.meeting_id = p_meeting.id
          and mp.team_id <> v_participant.team_id;
      end if;
    end if;
  end loop;
  insert into reel_private.settlement_case(
      application_id, reunion_proposal_id, application_reservation_id, status,
      reason_code, fault_account_id, dispute_deadline_at,
      review_deadline_at, victim_distribution, victim_team_id)
    values (
      p_meeting.application_id, p_meeting.reunion_proposal_id,
      p_meeting.application_reservation_id,
      case when v_any_held then 'held_external_review'
           else 'closed' end,
      'attendance_adjudication', v_fault,
      v_now + interval '48 hours',
      v_now + interval '7 days',
      case when v_any_held
           then 'equal_split_victim_team' end,
      v_victim_team)
    on conflict (application_reservation_id) do update set
      status = excluded.status,
      fault_account_id = coalesce(
        reel_private.settlement_case.fault_account_id,
        excluded.fault_account_id),
      dispute_deadline_at = coalesce(
        reel_private.settlement_case.dispute_deadline_at,
        excluded.dispute_deadline_at),
      review_deadline_at = coalesce(
        reel_private.settlement_case.review_deadline_at,
        excluded.review_deadline_at),
      victim_distribution = coalesce(
        reel_private.settlement_case.victim_distribution,
        excluded.victim_distribution),
      victim_team_id = coalesce(
        reel_private.settlement_case.victim_team_id,
        excluded.victim_team_id),
      updated_at = v_now
    returning * into v_case;
  perform reel_private.record_settlement_refunds(v_case.id);
end $$;


-- Preserve confirmed meetings after a Group dissolves. A participant can
-- still see their own attendance and financial disposition.
create function reel_private.meeting_anchor_lock(p_anchor uuid)
returns reel_private.meeting language plpgsql volatile set search_path = '' as $$
declare v_meeting reel_private.meeting%rowtype;
begin
  select * into strict v_meeting from reel_private.meeting
  where application_id = p_anchor or reunion_proposal_id = p_anchor;
  if v_meeting.application_id is not null then
    perform reel_private.reservation_lock_application(p_anchor);
  else
    perform reel_private.reunion_anchor_lock(p_anchor);
  end if;
  select * into v_meeting from reel_private.meeting where id = v_meeting.id for update;
  return v_meeting;
exception when no_data_found or too_many_rows then
  raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
end $$;

create or replace function reel_private.meeting_lock(
  p_actor uuid, p_application uuid
) returns reel_private.meeting
language plpgsql volatile set search_path = '' as $$
declare v_app reel_private.application%rowtype;
begin
  if exists (select 1 from reel_private.meeting where application_id = p_application) then
    v_app := reel_private.application_lock(p_actor, p_application);
  end if;
  if not exists (select 1 from reel_private.meeting m
    join reel_private.meeting_participant mp on mp.meeting_id = m.id
    where (m.application_id = p_application or m.reunion_proposal_id = p_application)
      and mp.account_id = p_actor) then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  return reel_private.meeting_anchor_lock(p_application);
end $$;

create or replace function reel_private.meeting_dto(
  p_meeting reel_private.meeting, p_viewer uuid
) returns jsonb language plpgsql stable set search_path = '' as $$
declare v_venue reel_private.meeting_venue%rowtype;
declare v_pending reel_private.meeting_venue%rowtype;
declare v_now timestamptz := clock_timestamp();
begin
  select * into v_venue from reel_private.meeting_venue
    where meeting_id = p_meeting.id and status = 'active';
  select * into v_pending from reel_private.meeting_venue
    where meeting_id = p_meeting.id
      and status = 'pending_consent';
  return jsonb_build_object(
    'applicationId', p_meeting.application_id,
    'reunionProposalId', p_meeting.reunion_proposal_id,
    'meetingId', p_meeting.id,
    'status', p_meeting.status,
    'startsAt', p_meeting.starts_at,
    'endsAt', p_meeting.ends_at,
    'confirmedAt', p_meeting.confirmed_at,
    'chatOpensAt', p_meeting.chat_opens_at,
    'chatClosesAt', p_meeting.chat_closes_at,
    'chatState', case
      when p_meeting.status = 'cancelled' then 'cancelled'
      when v_now < p_meeting.chat_opens_at then 'scheduled'
      when v_now < p_meeting.chat_closes_at then 'open'
      when v_now <= p_meeting.chat_closes_at
                      + interval '7 days' then 'read_only'
      else 'closed' end,
    'venue', case when v_venue.id is null then null
      else jsonb_build_object(
        'venueId', v_venue.id, 'version', v_venue.version,
        'label', v_venue.label,
        'latitude', v_venue.latitude,
        'longitude', v_venue.longitude) end,
    'pendingVenue', case when v_pending.id is null then null
      else jsonb_build_object(
        'venueId', v_pending.id, 'version', v_pending.version,
        'label', v_pending.label,
        'latitude', v_pending.latitude,
        'longitude', v_pending.longitude,
        'proposedByMe', v_pending.proposed_by = p_viewer,
        'myDecision', (select c.decision
          from reel_private.meeting_venue_consent c
          where c.venue_id = v_pending.id
            and c.account_id = p_viewer),
        'consentCount', (select count(*)
          from reel_private.meeting_venue_consent c
          where c.venue_id = v_pending.id
            and c.decision = 'consent')) end,
    'participants', coalesce((
      select jsonb_agg(jsonb_build_object(
          'ref', reel_private.meeting_ref(
            p_meeting, p_viewer, mp.account_id),
          'nickname', pr.nickname,
          'attendedAt', mp.attended_at)
        order by mp.team_id, mp.account_id)
      from reel_private.meeting_participant mp
      left join reel_private.profile pr
        on pr.account_id = mp.account_id
      where mp.meeting_id = p_meeting.id), '[]'::jsonb),
    'revision', p_meeting.revision);
end $$;

create or replace function reel_private.attendance_dto(
  p_meeting reel_private.meeting, p_viewer uuid
) returns jsonb language plpgsql stable set search_path = '' as $$
declare v_case reel_private.settlement_case%rowtype;
begin
  select * into v_case from reel_private.settlement_case
    where application_reservation_id
            = p_meeting.application_reservation_id;
  return jsonb_build_object(
    'applicationId', p_meeting.application_id,
    'reunionProposalId', p_meeting.reunion_proposal_id,
    'meetingStatus', p_meeting.status,
    'checkinOpensAt', p_meeting.starts_at - interval '30 minutes',
    'checkinClosesAt', p_meeting.starts_at + interval '30 minutes',
    'participants', coalesce((
      select jsonb_agg(jsonb_build_object(
          'ref', reel_private.meeting_ref(
            p_meeting, p_viewer, mp.account_id),
          'attendedAt', mp.attended_at,
          'adjudication', (
            select jsonb_build_object(
              'status', a.status, 'basis', a.basis,
              'provisional', a.provisional,
              'version', a.version,
              'notifiedAt', a.notified_at)
            from reel_private.attendance_adjudication a
            where a.meeting_id = p_meeting.id
              and a.account_id = mp.account_id
            order by a.version desc limit 1))
        order by mp.team_id, mp.account_id)
      from reel_private.meeting_participant mp
      where mp.meeting_id = p_meeting.id), '[]'::jsonb),
    'settlement', case when v_case.id is null then null
      else jsonb_build_object(
        'status', v_case.status,
        'reasonCode', v_case.reason_code,
        'disputeDeadlineAt', v_case.dispute_deadline_at,
        'reviewDeadlineAt', v_case.review_deadline_at,
        'victimDistribution', v_case.victim_distribution,
        'faultRef', case when v_case.fault_account_id is null
          then null
          else reel_private.meeting_ref(
            p_meeting, p_viewer, v_case.fault_account_id) end,
        'myObligationStatus', (
          select o.status from reel_private.payment_obligation o
          where o.application_reservation_id
                  = p_meeting.application_reservation_id
            and o.account_id = p_viewer))
      end);
end $$;

create or replace function public.meeting_settlement_review(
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


alter table reel_private.safety_report
  add column context_reunion_proposal_id uuid references reel_private.reunion_proposal(id),
  add constraint safety_report_context_anchor check (
    context_application_id is null or context_reunion_proposal_id is null);

create or replace function public.meeting_report(
  p_application_id uuid, p_target_slot text,
  p_reason_code text, p_context_kind text,
  p_context_ref_id uuid, p_statement text,
  p_idempotency_key uuid
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_meeting reel_private.meeting%rowtype;
declare v_target uuid;
declare v_report uuid;
declare v_canonical text;
declare v_replay jsonb;
begin
  if p_application_id is null or p_idempotency_key is null
     or p_reason_code is null
     or char_length(p_reason_code) not between 1 and 64
     or p_reason_code !~ '^[a-z]'
     or p_reason_code ~ '[^a-z0-9_]'
     or (p_context_kind is not null
         and p_context_kind not in ('question', 'answer',
                                    'chat_message', 'meeting'))
     or (p_statement is not null
         and (char_length(p_statement) not between 1 and 2000
              or p_statement
                   ~ '[\x00-\x08\x0b-\x1f\x7f-\x9f]')) then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  v_meeting := reel_private.meeting_lock(v_actor, p_application_id);
  v_target := reel_private.meeting_opponent_slot_account(
    v_meeting, v_actor, p_target_slot);
  v_canonical := jsonb_build_array('meeting_report',
    p_target_slot, p_reason_code, p_context_kind,
    p_context_ref_id,
    case when p_statement is null then null
      else encode(extensions.digest(convert_to(
        p_statement || p_idempotency_key::text, 'UTF8'),
        'sha256'), 'hex') end)::text;
  v_replay := reel_private.receipt_lookup(
    v_actor, 'meeting_report', p_application_id,
    p_idempotency_key, v_canonical);
  if v_replay is not null then return v_replay; end if;
  -- The referenced surface must belong to this meeting and
  -- involve the target, so evidence linkage cannot be forged
  -- across meetings.
  if p_context_kind = 'question' and not exists (
       select 1 from reel_private.meeting_question q
       where q.id = p_context_ref_id
         and q.meeting_id = v_meeting.id
         and v_target in (q.asker_id, q.recipient_id)
         and v_actor in (q.asker_id, q.recipient_id)) then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  if p_context_kind = 'answer' and not exists (
       select 1 from reel_private.meeting_answer a
       join reel_private.meeting_question q
         on q.id = a.question_id
       where a.id = p_context_ref_id
         and q.meeting_id = v_meeting.id
         and v_target in (q.asker_id, q.recipient_id)
         and v_actor in (q.asker_id, q.recipient_id)) then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  if p_context_kind = 'chat_message' and not exists (
       select 1 from reel_private.meeting_chat_message m
       where m.id = p_context_ref_id
         and m.meeting_id = v_meeting.id
         and m.sender_id = v_target) then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  insert into reel_private.safety_report(
      reporter, target, reason_code, statement,
      context_application_id, context_reunion_proposal_id, context_kind, context_ref_id)
    values (v_actor, v_target, p_reason_code, p_statement,
            v_meeting.application_id, v_meeting.reunion_proposal_id,
            p_context_kind, p_context_ref_id)
    returning id into v_report;
  v_replay := jsonb_build_object('data', jsonb_build_object(
    'report', reel_private.safety_report_projection(v_report)));
  perform reel_private.receipt_store(
    v_actor, 'meeting_report', p_application_id,
    p_idempotency_key, v_canonical, v_replay);
  return v_replay;
end $$;


create function public.reunion_payment_cancel(p_proposal_id uuid, p_idempotency_key uuid)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_actor uuid;
declare v_locked record;
declare v_group reel_private.meeting_group%rowtype;
declare v_proposal reel_private.reunion_proposal%rowtype;
declare v_reservation reel_private.application_reservation%rowtype;
declare v_meeting reel_private.meeting%rowtype;
declare v_canonical text;
declare v_replay jsonb;
declare v_now timestamptz;
declare v_hold boolean;
declare v_outcome text := 'cancelled_full_refund';
begin
  if p_proposal_id is null or p_idempotency_key is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  select * into v_locked from reel_private.reunion_lock(v_actor, p_proposal_id);
  v_group := v_locked.o_group;
  v_proposal := v_locked.o_proposal;
  perform reel_private.meeting_require_sender(v_actor);
  v_canonical := jsonb_build_array('reunion_payment_cancel', p_proposal_id)::text;
  v_replay := reel_private.receipt_lookup(v_actor, 'reunion_payment_cancel',
    p_proposal_id, p_idempotency_key, v_canonical);
  if v_replay is not null then return v_replay; end if;
  if v_proposal.status = 'payment_pending' then
    v_proposal := reel_private.reunion_terminate(v_group, v_proposal, 'withdrawn', 'cancelled');
  elsif v_proposal.status = 'confirmed' then
    select * into strict v_reservation from reel_private.application_reservation
      where id = v_proposal.reservation_id for update;
    select * into strict v_meeting from reel_private.meeting
      where id = v_proposal.meeting_id for update;
    v_now := clock_timestamp();
    if v_now >= v_meeting.starts_at or v_meeting.status <> 'confirmed'
       or v_reservation.status <> 'confirmed' then
      raise sqlstate 'PT409' using message = 'INVALID_STATE';
    end if;
    v_hold := not v_proposal.waiver_requested
      and not reel_private.payment_in_full_refund_window(v_reservation, v_now);
    update reel_private.meeting set status = 'cancelled', cancelled_at = v_now,
      cancelled_by = v_actor, cancellation_fault_account_id = case when v_hold then v_actor end,
      revision = revision + 1, updated_at = v_now where id = v_meeting.id;
    perform reel_private.payment_create_refund(o,
      case when v_hold then 'cancellation_refund' else 'meeting_cancelled_full_refund' end)
    from reel_private.payment_obligation o
    where o.application_reservation_id = v_reservation.id and o.status = 'paid'
      and (not v_hold or o.account_id <> v_actor)
    order by o.account_id;
    if v_hold then
      v_outcome := 'cancelled_held_for_review';
      update reel_private.payment_obligation set status = 'held',
        held_reason = 'cancellation_fault_review', revision = revision + 1, updated_at = v_now
      where application_reservation_id = v_reservation.id and account_id = v_actor
        and status = 'paid';
      insert into reel_private.settlement_case(
        reunion_proposal_id, application_reservation_id, status, reason_code,
        fault_account_id, review_deadline_at, victim_distribution, victim_team_id)
      select p_proposal_id, v_reservation.id, 'held_external_review', 'personal_cancellation',
        v_actor, v_now + interval '7 days', 'equal_split_victim_team', opponent.team_id
      from reel_private.meeting_participant mine
      join reel_private.meeting_participant opponent
        on opponent.meeting_id = mine.meeting_id and opponent.team_id <> mine.team_id
      where mine.meeting_id = v_meeting.id and mine.account_id = v_actor limit 1;
      perform reel_private.record_settlement_refunds(id) from reel_private.settlement_case
        where application_reservation_id = v_reservation.id;
    end if;
    update reel_private.participant_reservation set status = 'released',
      released_at = v_now, release_reason = 'cancelled', updated_at = v_now
    where application_reservation_id = v_reservation.id and status = 'confirmed';
    update reel_private.application_reservation set status = 'released',
      released_at = v_now, release_reason = 'cancelled', updated_at = v_now, revision = revision + 1
    where id = v_reservation.id;
    v_proposal := reel_private.reunion_terminate(v_group, v_proposal, 'cancelled', null);
    perform reel_private.group_dissolve(v_group, 'meeting_cancelled');
  else
    raise sqlstate 'PT409' using message = 'INVALID_STATE';
  end if;
  v_replay := jsonb_build_object('data', jsonb_build_object(
    'proposalId', p_proposal_id, 'status', v_proposal.status, 'outcome', v_outcome,
    'payment', reel_private.reunion_payment_dto(v_proposal, v_actor)));
  perform reel_private.receipt_store(v_actor, 'reunion_payment_cancel',
    p_proposal_id, p_idempotency_key, v_canonical, v_replay);
  return v_replay;
end $$;

revoke execute on function
  reel_private.reunion_payment_dto(reel_private.reunion_proposal, uuid),
  reel_private.payment_intent_start(uuid,uuid,uuid,text,uuid),
  reel_private.reunion_anchor_lock(uuid),
  reel_private.payment_anchor_lock(reel_private.payment_obligation),
  reel_private.meeting_anchor_lock(uuid)
from public, anon, authenticated, service_role;
revoke execute on function public.reunion_payment_status(uuid),
  public.reunion_payment_intent_create(uuid,uuid), public.reunion_payment_cancel(uuid,uuid)
from public, anon, service_role;
grant execute on function public.reunion_payment_status(uuid),
  public.reunion_payment_intent_create(uuid,uuid), public.reunion_payment_cancel(uuid,uuid)
to authenticated;
