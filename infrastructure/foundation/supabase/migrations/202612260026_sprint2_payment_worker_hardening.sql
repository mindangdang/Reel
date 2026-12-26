-- Sprint 2: isolate charge dispositions, reauthorize receipts and bound worker work.
-- Existing RPC signatures and the fake-only provider boundary are retained.
create or replace function reel_private.payment_create_refund(
  p_obligation reel_private.payment_obligation,
  p_reason text
) returns uuid language plpgsql volatile set search_path = '' as $$
declare v_payment reel_private.provider_payment%rowtype;
declare v_refund_id uuid;
begin
  select * into v_payment from reel_private.provider_payment
    where obligation_id = p_obligation.id
      and status = 'approved'
    order by created_at, id
    limit 1
    for update;
  if not found then
    raise sqlstate 'PT409' using message = 'INVALID_STATE';
  end if;
  select id into v_refund_id from reel_private.payment_refund
    where provider_payment_id = v_payment.id
      and status in ('requested', 'processing', 'unknown',
                     'succeeded')
    order by created_at, id
    limit 1;
  if v_refund_id is not null then
    return v_refund_id;
  end if;
  insert into reel_private.payment_refund(
      obligation_id, provider_payment_id, account_id,
      reason_code, idempotency_key)
    values (
      p_obligation.id, v_payment.id, p_obligation.account_id,
      p_reason, gen_random_uuid())
    returning id into v_refund_id;
  update reel_private.provider_payment set
    status = 'refund_pending', updated_at = clock_timestamp()
  where id = v_payment.id;
  update reel_private.payment_obligation set
    status = 'refund_pending', held_reason = null,
    revision = revision + 1, updated_at = clock_timestamp()
  where id = p_obligation.id
    and status in ('paid', 'held');
  return v_refund_id;
end $$;

-- Keep the viewer's disposition visible after reservation release. The
-- existing client reads myIntent to suppress a second charge after refresh.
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
        'status', i.status, 'failureCode', i.failure_code)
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

create or replace function public.payment_intent_create(
  p_application_id uuid, p_idempotency_key uuid
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_app reel_private.application%rowtype;
declare v_reservation reel_private.application_reservation%rowtype;
declare v_obligation reel_private.payment_obligation%rowtype;
declare v_intent reel_private.payment_intent%rowtype;
declare v_canonical text;
declare v_replay jsonb;
begin
  if p_application_id is null or p_idempotency_key is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  v_app := reel_private.application_lock(v_actor, p_application_id);
  perform reel_private.meeting_require_sender(v_actor);
  v_canonical := jsonb_build_object(
    'action', 'payment_intent_create',
    'applicationId', p_application_id)::text;
  v_replay := reel_private.receipt_lookup(
    v_actor, 'payment_intent_create', p_application_id,
    p_idempotency_key, v_canonical);
  if v_replay is not null then
    return v_replay;
  end if;
  if v_app.status <> 'payment_pending' then
    raise sqlstate 'PT409' using message = 'INVALID_STATE';
  end if;
  select * into v_reservation
    from reel_private.application_reservation
    where application_id = v_app.id and status = 'tentative'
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
    'applicationId', v_app.id,
    'provider', v_intent.provider,
    'status', v_intent.status,
    'amountKrw', 10000, 'currency', 'KRW',
    'paymentDeadline', v_obligation.payment_deadline));
  perform reel_private.receipt_store(
    v_actor, 'payment_intent_create', p_application_id,
    p_idempotency_key, v_canonical, v_replay);
  return v_replay;
end $$;

create or replace function public.payment_cancel(
  p_application_id uuid, p_idempotency_key uuid
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_app reel_private.application%rowtype;
declare v_reservation reel_private.application_reservation%rowtype;
declare v_canonical text;
declare v_replay jsonb;
declare v_outcome text;
declare v_meeting reel_private.meeting%rowtype;
declare v_now timestamptz;
begin
  if p_application_id is null or p_idempotency_key is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  v_app := reel_private.application_lock(v_actor, p_application_id);
  v_now := clock_timestamp();
  perform reel_private.meeting_require_sender(v_actor);
  v_canonical := jsonb_build_object(
    'action', 'payment_cancel',
    'applicationId', p_application_id)::text;
  v_replay := reel_private.receipt_lookup(
    v_actor, 'payment_cancel', p_application_id,
    p_idempotency_key, v_canonical);
  if v_replay is not null then
    return v_replay;
  end if;
  if v_app.status = 'payment_pending' then
    v_app := reel_private.application_terminate(
      v_app, 'withdrawn', true);
    v_outcome := 'cancelled_full_refund';
  elsif v_app.status = 'confirmed' then
    select * into v_reservation
      from reel_private.application_reservation
      where application_id = v_app.id and status = 'confirmed'
      for update;
    if not found then
      raise sqlstate 'PT409' using message = 'INVALID_STATE';
    end if;
    if v_now >= v_reservation.starts_at then
      -- After the start instant there is no cancellation;
      -- attendance adjudication governs (decision 3/4).
      raise sqlstate 'PT409' using message = 'INVALID_STATE';
    end if;
    if reel_private.payment_in_full_refund_window(
         v_reservation, v_now) then
      -- Create refunds while obligations are still 'paid',
      -- then release: disposition sees refund_pending rows and
      -- leaves them, so the confirmed-release hold never fires.
      perform reel_private.payment_create_refund(
        o, 'meeting_cancelled_full_refund')
      from reel_private.payment_obligation o
      where o.application_reservation_id = v_reservation.id
        and o.status = 'paid'
      order by o.account_id;
      perform reel_private.application_reservation_release(
        v_app.id, 'cancelled');
      update reel_private.application set
        status = 'cancelled', decided_at = v_now,
        revision = revision + 1, updated_at = v_now
      where id = v_app.id
      returning * into v_app;
      v_meeting := reel_private.meeting_ensure(
        v_app, v_reservation);
      update reel_private.meeting set
        status = 'cancelled', cancelled_at = v_now,
        cancelled_by = v_actor, revision = revision + 1,
        updated_at = v_now
      where id = v_meeting.id and status = 'confirmed';
      perform reel_private.application_notify(
        v_app, 'meeting.cancelled',
        reel_private.application_parties(v_app), 'meeting');
      v_outcome := 'cancelled_full_refund';
    else
      -- Decision 2 (2026-12-26): one person's cancellation
      -- cancels the whole Meeting. Only the cancelling
      -- person's obligation is held as the fault candidate;
      -- every other paid obligation refunds in full. The
      -- settlement case records the pre-decided equal-split
      -- victim distribution (decision 7) and a 7-day review
      -- deadline (decision 4); no payout line is created.
      v_meeting := reel_private.meeting_ensure(
        v_app, v_reservation);
      update reel_private.meeting set
        status = 'cancelled', cancelled_at = v_now,
        cancelled_by = v_actor,
        cancellation_fault_account_id = v_actor,
        revision = revision + 1, updated_at = v_now
      where id = v_meeting.id and status = 'confirmed';
      perform reel_private.payment_create_refund(
        o, 'cancellation_refund')
      from reel_private.payment_obligation o
      where o.application_reservation_id = v_reservation.id
        and o.status = 'paid' and o.account_id <> v_actor
      order by o.account_id;
      update reel_private.payment_obligation set
        status = 'held',
        held_reason = 'cancellation_fault_review',
        revision = revision + 1, updated_at = v_now
      where application_reservation_id = v_reservation.id
        and account_id = v_actor and status = 'paid';
      insert into reel_private.settlement_case(
          application_id, application_reservation_id, status,
          reason_code, fault_account_id, review_deadline_at,
          victim_distribution, victim_team_id)
        values (
          v_app.id, v_reservation.id, 'held_external_review',
          'personal_cancellation', v_actor,
          v_now + interval '7 days',
          'equal_split_victim_team', (
            select team_id from reel_private.meeting_participant
            where meeting_id = v_meeting.id and account_id <> v_actor
              and team_id <> reel_private.application_viewer_team(v_app, v_actor)
            limit 1))
        on conflict (application_reservation_id) do update set
          fault_account_id = excluded.fault_account_id,
          review_deadline_at = excluded.review_deadline_at,
          victim_distribution = excluded.victim_distribution,
          victim_team_id = excluded.victim_team_id,
          updated_at = v_now;
      perform reel_private.record_settlement_refunds(id)
        from reel_private.settlement_case
        where application_reservation_id = v_reservation.id;
      perform reel_private.application_reservation_release(
        v_app.id, 'cancelled');
      update reel_private.application set
        status = 'cancelled', decided_at = v_now,
        revision = revision + 1, updated_at = v_now
      where id = v_app.id
      returning * into v_app;
      perform reel_private.application_notify(
        v_app, 'meeting.cancelled',
        reel_private.application_parties(v_app), 'meeting');
      v_outcome := 'cancelled_fault_held';
    end if;
  else
    raise sqlstate 'PT409' using message = 'INVALID_STATE';
  end if;
  v_replay := jsonb_build_object('data', jsonb_build_object(
    'applicationId', v_app.id,
    'applicationStatus', v_app.status,
    'outcome', v_outcome,
    'payment', reel_private.payment_dto(v_app, v_actor)));
  perform reel_private.receipt_store(
    v_actor, 'payment_cancel', p_application_id,
    p_idempotency_key, v_canonical, v_replay);
  return v_replay;
end $$;

create or replace function public.payment_provider_event_ingest(
  p_provider text, p_event_id text, p_event_type text,
  p_payload jsonb
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_inbox reel_private.provider_event_inbox%rowtype;
declare v_intent reel_private.payment_intent%rowtype;
declare v_obligation reel_private.payment_obligation%rowtype;
declare v_app reel_private.application%rowtype;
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
      v_app := reel_private.reservation_lock_application(
        v_obligation.application_id);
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
              and v_app.status in ('payment_pending',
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
        elsif v_app.status <> 'payment_pending'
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
          v_result := reel_private.payment_maybe_confirm(
            v_app.id);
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
      v_app := reel_private.reservation_lock_application(v_obligation.application_id);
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

create or replace function public.payment_refund_claim(
  p_limit integer, p_worker_id text, p_lease_seconds integer
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_rows jsonb;
declare v_retry_ids uuid[];
begin
  if p_limit is null or p_limit < 1 or p_limit > 500
     or p_worker_id is null
     or char_length(p_worker_id) not between 1 and 128
     or p_lease_seconds is null
     or p_lease_seconds < 1 or p_lease_seconds > 3600 then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  -- Serialize retry creation with refund event ingestion. Recheck eligibility
  -- under the charge locks in a fresh statement after a concurrent outcome.
  select array_agg(candidate.id) into v_retry_ids from (
    select r.id
    from reel_private.payment_refund r
    join reel_private.provider_payment p on p.id = r.provider_payment_id
    where r.status = 'failed'
      and p.status = 'refund_pending'
      and r.id = (select latest.id from reel_private.payment_refund latest
        where latest.provider_payment_id = r.provider_payment_id
        order by latest.created_at desc, latest.id desc limit 1)
      and not exists (select 1 from reel_private.reconciliation_case c
        where c.provider_payment_id = p.id and c.status = 'open')
      and not exists (
        select 1 from reel_private.payment_refund active
        where active.provider_payment_id = r.provider_payment_id
          and active.status in ('requested', 'processing',
                                'unknown', 'succeeded'))
    order by r.created_at, r.id limit p_limit for update of p skip locked
  ) candidate;
  insert into reel_private.payment_refund(
      obligation_id, provider_payment_id, account_id,
      reason_code, idempotency_key)
  select r.obligation_id, r.provider_payment_id, r.account_id,
         r.reason_code, gen_random_uuid()
  from reel_private.payment_refund r
  join reel_private.provider_payment p on p.id = r.provider_payment_id
  where r.id = any(v_retry_ids) and r.status = 'failed'
    and p.status = 'refund_pending'
    and not exists (select 1 from reel_private.reconciliation_case c
      where c.provider_payment_id = p.id and c.status = 'open')
    and not exists (select 1 from reel_private.payment_refund other
      where other.provider_payment_id = p.id and other.status <> 'failed')
  on conflict do nothing;
  with claimable as (
    select id from reel_private.payment_refund
    where status = 'requested'
       or (status = 'processing'
           and claimed_until <= clock_timestamp())
    order by created_at, id
    limit p_limit
    for update skip locked
  ), claimed as (
    update reel_private.payment_refund r set
      status = 'processing', claimed_by = p_worker_id,
      claimed_until = clock_timestamp()
        + make_interval(secs => p_lease_seconds),
      attempts = attempts + 1,
      updated_at = clock_timestamp()
    from claimable c
    where r.id = c.id
    returning r.id, r.obligation_id, r.provider_payment_id,
      r.account_id, r.amount_krw, r.currency, r.reason_code,
      r.idempotency_key
  )
  select coalesce(jsonb_agg(jsonb_build_object(
      'refundId', id, 'obligationId', obligation_id,
      'providerPaymentId', provider_payment_id,
      'providerPaymentRef', (select p.provider_payment_ref
        from reel_private.provider_payment p where p.id = provider_payment_id),
      'accountId', account_id, 'amountKrw', amount_krw,
      'currency', currency, 'reasonCode', reason_code,
      'idempotencyKey', idempotency_key)
    order by id), '[]'::jsonb)
    into v_rows
  from claimed;
  return jsonb_build_object('data', jsonb_build_object(
    'refunds', v_rows));
end $$;

-- Repair attempts with recorded valid charges, excluding held mismatches.
update reel_private.payment_intent i
set status = 'succeeded', provider_ref = coalesce(i.provider_ref, p.provider_payment_ref),
    failure_code = null, updated_at = clock_timestamp()
from (
  select distinct on (intent_id) intent_id, provider_payment_ref
  from reel_private.provider_payment
  where status in ('approved', 'refund_pending', 'refunded')
    and amount_krw = 10000 and currency = 'KRW'
  order by intent_id, created_at, id
) p
where i.id = p.intent_id and (i.status <> 'succeeded' or i.failure_code is not null);

-- Repair .025 duplicate-refund projections only with an outstanding primary command.
update reel_private.payment_obligation o
set status = 'refund_pending', refunded_at = null, revision = revision + 1,
    updated_at = clock_timestamp()
where o.status = 'refunded' and exists (
  select 1 from reel_private.payment_refund r
  join reel_private.provider_payment p on p.id = r.provider_payment_id
  where r.obligation_id = o.id and p.status = 'refund_pending'
    and r.reason_code not in ('duplicate_approval', 'late_approval')
    and r.status <> 'succeeded');

-- A settlement line records the disposition, once per obligation. The refund
-- row remains the source of provider outcome, including unknown and retries.
create function reel_private.record_settlement_refunds(p_case uuid)
returns void language sql volatile set search_path = '' as $$
  insert into reel_private.settlement_line(
    settlement_case_id, account_id, obligation_id, kind, adjudication_version)
  select c.id, o.account_id, o.id, 'refund', coalesce((
    select max(a.version) from reel_private.attendance_adjudication a
    join reel_private.meeting m on m.id = a.meeting_id
    where m.application_reservation_id = c.application_reservation_id
      and a.account_id = o.account_id), 1)
  from reel_private.settlement_case c
  join reel_private.payment_obligation o
    on o.application_reservation_id = c.application_reservation_id
  where c.id = p_case and o.status in ('refund_pending', 'refunded')
    and exists (select 1 from reel_private.payment_refund r
      where r.obligation_id = o.id
        and r.reason_code not in ('duplicate_approval', 'late_approval'))
    and not exists (select 1 from reel_private.settlement_line l
      where l.obligation_id = o.id and l.kind = 'refund')
  on conflict do nothing;
$$;

revoke execute on function reel_private.record_settlement_refunds(uuid)
  from public, anon, authenticated, service_role;

select reel_private.record_settlement_refunds(id)
from reel_private.settlement_case;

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
      application_id, application_reservation_id, status,
      reason_code, fault_account_id, dispute_deadline_at,
      review_deadline_at, victim_distribution, victim_team_id)
    values (
      p_meeting.application_id,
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

create or replace function public.meeting_settlement_review(
  p_application_id uuid, p_account_id uuid, p_verdict text
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_app reel_private.application%rowtype;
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
  v_app := reel_private.reservation_lock_application(
    p_application_id);
  select * into v_meeting from reel_private.meeting
    where application_id = p_application_id for update;
  if not found then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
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
    'applicationId', p_application_id,
    'verdict', p_verdict,
    'adjudicationVersion', v_latest.version,
    'settlementStatus', v_case.status,
    'victimDistribution', v_case.victim_distribution));
end $$;

create or replace function public.meeting_chat_send(
  p_application_id uuid, p_body text, p_idempotency_key uuid
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_meeting reel_private.meeting%rowtype;
declare v_message reel_private.meeting_chat_message%rowtype;
declare v_canonical text;
declare v_replay jsonb;
declare v_now timestamptz;
begin
  if p_application_id is null or p_idempotency_key is null
     or not reel_private.meeting_body_valid(p_body) then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  if reel_private.meeting_contact_blocked(p_body) then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  v_meeting := reel_private.meeting_lock(v_actor, p_application_id);
  perform reel_private.meeting_require_sender(v_actor);
  if reel_private.meeting_any_pair_blocked(v_meeting.id) then
    raise sqlstate 'PT409' using message = 'CHAT_NOT_OPEN';
  end if;
  v_canonical := jsonb_build_array('meeting_chat_send',
    encode(extensions.digest(convert_to(
      p_body || p_idempotency_key::text, 'UTF8'), 'sha256'),
      'hex'))::text;
  v_replay := reel_private.receipt_lookup(
    v_actor, 'meeting_chat_send', p_application_id,
    p_idempotency_key, v_canonical);
  if v_replay is not null then return v_replay; end if;
  v_now := clock_timestamp();
  if v_meeting.status = 'cancelled'
     or v_now < v_meeting.chat_opens_at
     or v_now >= v_meeting.chat_closes_at then
    raise sqlstate 'PT409' using message = 'CHAT_NOT_OPEN';
  end if;
  insert into reel_private.meeting_chat_message(
      meeting_id, sender_id, body, status, idempotency_key)
    values (v_meeting.id, v_actor, p_body, 'sent',
            p_idempotency_key)
    returning * into v_message;
  v_replay := jsonb_build_object('data', jsonb_build_object(
    'message', jsonb_build_object(
      'messageId', v_message.id, 'senderRef', 'me',
      'body', v_message.body, 'status', v_message.status,
      'createdAt', v_message.created_at)));
  perform reel_private.receipt_store(
    v_actor, 'meeting_chat_send', p_application_id,
    p_idempotency_key, v_canonical, v_replay);
  return v_replay;
end $$;

create or replace function public.meeting_question_send(
  p_application_id uuid, p_recipient_slot text, p_body text,
  p_idempotency_key uuid
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_meeting reel_private.meeting%rowtype;
declare v_recipient uuid;
declare v_quota reel_private.meeting_question_quota%rowtype;
declare v_question reel_private.meeting_question%rowtype;
declare v_canonical text;
declare v_replay jsonb;
begin
  if p_application_id is null or p_idempotency_key is null
     or not reel_private.meeting_body_valid(p_body) then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  if reel_private.meeting_contact_blocked(p_body) then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  v_meeting := reel_private.meeting_lock(v_actor, p_application_id);
  perform reel_private.meeting_require_sender(v_actor);
  v_recipient := reel_private.meeting_opponent_slot_account(
    v_meeting, v_actor, p_recipient_slot);
  if reel_private.formation_pair_blocked(v_actor, v_recipient) then
    raise sqlstate 'PT409' using message = 'INVALID_STATE';
  end if;
  v_canonical := jsonb_build_array('meeting_question_send',
    p_recipient_slot,
    encode(extensions.digest(convert_to(
      p_body || p_idempotency_key::text, 'UTF8'), 'sha256'),
      'hex'))::text;
  v_replay := reel_private.receipt_lookup(
    v_actor, 'meeting_question_send', p_application_id,
    p_idempotency_key, v_canonical);
  if v_replay is not null then return v_replay; end if;
  if v_meeting.status <> 'confirmed'
     or clock_timestamp() >= v_meeting.ends_at then
    raise sqlstate 'PT409' using message = 'INVALID_STATE';
  end if;
  select * into v_quota
  from reel_private.meeting_question_quota
  where meeting_id = v_meeting.id and asker_id = v_actor
  for update;
  if not found then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  if v_quota.used_count >= 3 then
    raise sqlstate 'PT409'
      using message = 'QUESTION_QUOTA_EXCEEDED';
  end if;
  update reel_private.meeting_question_quota
    set used_count = used_count + 1
  where meeting_id = v_meeting.id and asker_id = v_actor;
  insert into reel_private.meeting_question(
      meeting_id, asker_id, recipient_id, body, status,
      idempotency_key)
    values (v_meeting.id, v_actor, v_recipient, p_body,
            'sent', p_idempotency_key)
    returning * into v_question;
  v_replay := jsonb_build_object('data', jsonb_build_object(
    'question', reel_private.meeting_question_dto(
      v_question, v_actor, v_meeting),
    'quotaUsed', v_quota.used_count + 1, 'quotaLimit', 3));
  perform reel_private.receipt_store(
    v_actor, 'meeting_question_send', p_application_id,
    p_idempotency_key, v_canonical, v_replay);
  return v_replay;
end $$;

create or replace function public.meeting_answer_send(
  p_application_id uuid, p_question_id uuid,
  p_answer_kind text, p_body text, p_media_ref text,
  p_idempotency_key uuid
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_meeting reel_private.meeting%rowtype;
declare v_question reel_private.meeting_question%rowtype;
declare v_canonical text;
declare v_replay jsonb;
begin
  if p_application_id is null or p_question_id is null
     or p_idempotency_key is null
     or p_answer_kind is null
     or p_answer_kind not in ('text', 'daily_share')
     or (p_answer_kind = 'text'
         and not reel_private.meeting_body_valid(p_body))
     or (p_body is not null
         and not reel_private.meeting_body_valid(p_body))
     or (p_answer_kind = 'daily_share'
         and (p_media_ref is null
              or char_length(p_media_ref) not between 1 and 300))
     or (p_answer_kind = 'text' and p_media_ref is not null) then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  if p_body is not null
     and reel_private.meeting_contact_blocked(p_body) then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  v_meeting := reel_private.meeting_lock(v_actor, p_application_id);
  perform reel_private.meeting_require_sender(v_actor);
  select * into v_question from reel_private.meeting_question
    where id = p_question_id and meeting_id = v_meeting.id
    for update;
  -- Existence hiding: only the recipient can answer, and a
  -- third party cannot distinguish missing from not-theirs.
  if not found or v_question.recipient_id <> v_actor then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  if reel_private.formation_pair_blocked(
       v_question.asker_id, v_actor) then
    raise sqlstate 'PT409' using message = 'INVALID_STATE';
  end if;
  v_canonical := jsonb_build_array('meeting_answer_send',
    p_question_id, p_answer_kind,
    case when p_body is null then null
      else encode(extensions.digest(convert_to(
        p_body || p_idempotency_key::text, 'UTF8'), 'sha256'),
        'hex') end,
    p_media_ref)::text;
  v_replay := reel_private.receipt_lookup(
    v_actor, 'meeting_answer_send', p_application_id,
    p_idempotency_key, v_canonical);
  if v_replay is not null then return v_replay; end if;
  if v_meeting.status <> 'confirmed'
     or clock_timestamp() >= v_meeting.ends_at
     or v_question.status = 'deleted' then
    raise sqlstate 'PT409' using message = 'INVALID_STATE';
  end if;
  if exists (select 1 from reel_private.meeting_answer
      where question_id = v_question.id) then
    raise sqlstate 'PT409'
      using message = 'ANSWER_ALREADY_EXISTS';
  end if;
  insert into reel_private.meeting_answer(
      question_id, answerer_id, answer_kind, body, media_ref,
      status, idempotency_key)
    values (v_question.id, v_actor, p_answer_kind, p_body,
            p_media_ref, 'sent', p_idempotency_key);
  update reel_private.meeting_question
    set status = 'answered'
  where id = v_question.id and status = 'sent'
  returning * into v_question;
  v_replay := jsonb_build_object('data', jsonb_build_object(
    'question', reel_private.meeting_question_dto(
      v_question, v_actor, v_meeting)));
  perform reel_private.receipt_store(
    v_actor, 'meeting_answer_send', p_application_id,
    p_idempotency_key, v_canonical, v_replay);
  return v_replay;
end $$;

create or replace function public.meeting_checkin(
  p_application_id uuid,
  p_latitude double precision, p_longitude double precision,
  p_accuracy_m integer, p_idempotency_key uuid
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_meeting reel_private.meeting%rowtype;
declare v_venue reel_private.meeting_venue%rowtype;
declare v_now timestamptz;
declare v_result text;
declare v_bucket text;
declare v_distance double precision;
declare v_canonical text;
declare v_replay jsonb;
begin
  if p_application_id is null or p_idempotency_key is null
     or p_latitude is null or p_latitude not between -90 and 90
     or p_longitude is null
     or p_longitude not between -180 and 180
     or p_accuracy_m is null
     or p_accuracy_m not between 0 and 100000 then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  v_meeting := reel_private.meeting_lock(v_actor, p_application_id);
  perform reel_private.meeting_require_sender(v_actor);
  v_now := clock_timestamp();
  -- Coordinates never enter the receipt canonical either.
  v_canonical := jsonb_build_array('meeting_checkin')::text;
  v_replay := reel_private.receipt_lookup(
    v_actor, 'meeting_checkin', p_application_id,
    p_idempotency_key, v_canonical);
  if v_replay is not null then return v_replay; end if;
  if v_meeting.status = 'cancelled' then
    raise sqlstate 'PT409' using message = 'INVALID_STATE';
  end if;
  if v_now < v_meeting.starts_at - interval '30 minutes'
     or v_now > v_meeting.starts_at + interval '30 minutes' then
    raise sqlstate 'PT409'
      using message = 'CHECKIN_WINDOW_CLOSED';
  end if;
  select * into v_venue from reel_private.meeting_venue
    where meeting_id = v_meeting.id and status = 'active';
  if not found or p_accuracy_m > 100 then
    v_result := 'inconclusive';
    v_bucket := 'unknown';
  else
    -- Haversine distance in metres; coordinates discarded
    -- after this computation.
    v_distance := 6371000 * 2 * asin(sqrt(
      power(sin(radians(p_latitude - v_venue.latitude) / 2), 2)
      + cos(radians(v_venue.latitude))
        * cos(radians(p_latitude))
        * power(sin(radians(
            p_longitude - v_venue.longitude) / 2), 2)));
    if v_distance <= 200 then
      v_result := 'within_radius';
      v_bucket := 'within_200m';
    else
      v_result := 'outside_radius';
      v_bucket := 'over_200m';
    end if;
  end if;
  insert into reel_private.attendance_evidence(
      meeting_id, account_id, kind, reporter_id, result,
      accuracy_m, distance_bucket, idempotency_key)
    values (v_meeting.id, v_actor, 'gps_checkin', v_actor,
            v_result, p_accuracy_m, v_bucket,
            p_idempotency_key)
    on conflict (reporter_id, idempotency_key) do nothing;
  perform reel_private.attendance_adjudicate(v_meeting, v_actor);
  v_replay := jsonb_build_object('data', jsonb_build_object(
    'checkinResult', v_result,
    'distanceBucket', v_bucket,
    'attendance', reel_private.attendance_dto(
      v_meeting, v_actor)));
  perform reel_private.receipt_store(
    v_actor, 'meeting_checkin', p_application_id,
    p_idempotency_key, v_canonical, v_replay);
  return v_replay;
end $$;

create or replace function public.meeting_attendance_confirm(
  p_application_id uuid, p_target_slot text, p_result text,
  p_idempotency_key uuid
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_meeting reel_private.meeting%rowtype;
declare v_target uuid;
declare v_now timestamptz;
declare v_canonical text;
declare v_replay jsonb;
begin
  if p_application_id is null or p_idempotency_key is null
     or p_result is null
     or p_result not in ('attended', 'absent') then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  v_meeting := reel_private.meeting_lock(v_actor, p_application_id);
  perform reel_private.meeting_require_sender(v_actor);
  v_now := clock_timestamp();
  v_target := reel_private.meeting_opponent_slot_account(
    v_meeting, v_actor, p_target_slot);
  v_canonical := jsonb_build_array(
    'meeting_attendance_confirm', p_target_slot, p_result)::text;
  v_replay := reel_private.receipt_lookup(
    v_actor, 'meeting_attendance_confirm', p_application_id,
    p_idempotency_key, v_canonical);
  if v_replay is not null then return v_replay; end if;
  if v_meeting.status = 'cancelled'
     or v_now < v_meeting.starts_at - interval '30 minutes'
     or v_now > v_meeting.ends_at + interval '48 hours' then
    raise sqlstate 'PT409'
      using message = 'CHECKIN_WINDOW_CLOSED';
  end if;
  insert into reel_private.attendance_evidence(
      meeting_id, account_id, kind, reporter_id, result,
      idempotency_key)
    values (v_meeting.id, v_target,
            'counterpart_confirmation', v_actor, p_result,
            p_idempotency_key)
    on conflict (reporter_id, idempotency_key) do nothing;
  perform reel_private.attendance_adjudicate(v_meeting, v_target);
  v_replay := jsonb_build_object('data', jsonb_build_object(
    'attendance', reel_private.attendance_dto(
      v_meeting, v_actor)));
  perform reel_private.receipt_store(
    v_actor, 'meeting_attendance_confirm', p_application_id,
    p_idempotency_key, v_canonical, v_replay);
  return v_replay;
end $$;

create or replace function public.meeting_venue_set(
  p_application_id uuid, p_label text,
  p_latitude double precision, p_longitude double precision,
  p_idempotency_key uuid
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_meeting reel_private.meeting%rowtype;
declare v_active reel_private.meeting_venue%rowtype;
declare v_version integer;
declare v_canonical text;
declare v_replay jsonb;
begin
  if p_application_id is null or p_idempotency_key is null
     or p_label is null
     or char_length(p_label) not between 1 and 200
     or p_latitude is null or p_latitude not between -90 and 90
     or p_longitude is null
     or p_longitude not between -180 and 180 then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  v_meeting := reel_private.meeting_lock(v_actor, p_application_id);
  perform reel_private.meeting_require_sender(v_actor);
  if reel_private.meeting_any_pair_blocked(v_meeting.id) then
    raise sqlstate 'PT409' using message = 'INVALID_STATE';
  end if;
  v_canonical := jsonb_build_array('meeting_venue_set',
    p_label, p_latitude, p_longitude)::text;
  v_replay := reel_private.receipt_lookup(
    v_actor, 'meeting_venue_set', p_application_id,
    p_idempotency_key, v_canonical);
  if v_replay is not null then return v_replay; end if;
  if v_meeting.status <> 'confirmed'
     or clock_timestamp() >= v_meeting.starts_at then
    raise sqlstate 'PT409' using message = 'INVALID_STATE';
  end if;
  select coalesce(max(version), 0) + 1 into v_version
  from reel_private.meeting_venue
  where meeting_id = v_meeting.id;
  select * into v_active from reel_private.meeting_venue
    where meeting_id = v_meeting.id and status = 'active'
    for update;
  if not found then
    insert into reel_private.meeting_venue(
        meeting_id, version, label, latitude, longitude,
        proposed_by, status, activated_at)
      values (v_meeting.id, v_version, p_label, p_latitude,
              p_longitude, v_actor, 'active',
              clock_timestamp());
  else
    if exists (select 1 from reel_private.meeting_venue
        where meeting_id = v_meeting.id
          and status = 'pending_consent') then
      raise sqlstate 'PT409'
        using message = 'VENUE_CHANGE_CONSENT_REQUIRED';
    end if;
    insert into reel_private.meeting_venue(
        meeting_id, version, label, latitude, longitude,
        proposed_by, status)
      values (v_meeting.id, v_version, p_label, p_latitude,
              p_longitude, v_actor, 'pending_consent');
  end if;
  update reel_private.meeting set
    revision = revision + 1, updated_at = clock_timestamp()
  where id = v_meeting.id returning * into v_meeting;
  v_replay := jsonb_build_object('data',
    reel_private.meeting_dto(v_meeting, v_actor));
  perform reel_private.receipt_store(
    v_actor, 'meeting_venue_set', p_application_id,
    p_idempotency_key, v_canonical, v_replay);
  return v_replay;
end $$;

create or replace function public.meeting_venue_decide(
  p_application_id uuid, p_venue_id uuid, p_decision text,
  p_idempotency_key uuid
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_meeting reel_private.meeting%rowtype;
declare v_venue reel_private.meeting_venue%rowtype;
declare v_canonical text;
declare v_replay jsonb;
begin
  if p_application_id is null or p_venue_id is null
     or p_idempotency_key is null
     or p_decision is null
     or p_decision not in ('consent', 'reject') then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  v_meeting := reel_private.meeting_lock(v_actor, p_application_id);
  perform reel_private.meeting_require_sender(v_actor);
  if reel_private.meeting_any_pair_blocked(v_meeting.id) then
    raise sqlstate 'PT409' using message = 'INVALID_STATE';
  end if;
  v_canonical := jsonb_build_array('meeting_venue_decide',
    p_venue_id, p_decision)::text;
  v_replay := reel_private.receipt_lookup(
    v_actor, 'meeting_venue_decide', p_application_id,
    p_idempotency_key, v_canonical);
  if v_replay is not null then return v_replay; end if;
  select * into v_venue from reel_private.meeting_venue
    where id = p_venue_id and meeting_id = v_meeting.id
    for update;
  if not found or v_venue.status <> 'pending_consent'
     or v_meeting.status <> 'confirmed'
     or clock_timestamp() >= v_meeting.starts_at then
    raise sqlstate 'PT409' using message = 'INVALID_STATE';
  end if;
  insert into reel_private.meeting_venue_consent(
      venue_id, account_id, decision)
    values (v_venue.id, v_actor, p_decision)
    on conflict (venue_id, account_id) do update
      set decision = excluded.decision,
          decided_at = clock_timestamp();
  if p_decision = 'reject' then
    update reel_private.meeting_venue
      set status = 'rejected' where id = v_venue.id;
  elsif (select count(*) from reel_private.meeting_venue_consent c
          where c.venue_id = v_venue.id
            and c.decision = 'consent') >= 4 then
    update reel_private.meeting_venue
      set status = 'superseded'
    where meeting_id = v_meeting.id and status = 'active';
    update reel_private.meeting_venue
      set status = 'active', activated_at = clock_timestamp()
    where id = v_venue.id;
  end if;
  update reel_private.meeting set
    revision = revision + 1, updated_at = clock_timestamp()
  where id = v_meeting.id returning * into v_meeting;
  v_replay := jsonb_build_object('data',
    reel_private.meeting_dto(v_meeting, v_actor));
  perform reel_private.receipt_store(
    v_actor, 'meeting_venue_decide', p_application_id,
    p_idempotency_key, v_canonical, v_replay);
  return v_replay;
end $$;

alter table reel_private.meeting add column last_worker_failure_at timestamptz;

create or replace function public.meeting_worker_run(p_limit integer)
returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_now timestamptz := clock_timestamp();
declare v_meeting reel_private.meeting%rowtype;
declare v_completed integer := 0;
declare v_failed integer := 0;
declare v_skipped integer := 0;
declare v_purged integer := 0;
declare v_escalated integer := 0;
begin
  if p_limit is null or p_limit < 1 or p_limit > 500 then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  -- Canonical lock order (application before meeting, as in
  -- meeting_lock): candidates are read unlocked, then each
  -- application is locked before its meeting row.
  -- Reunion meetings have their own worker and no application lock key.
  for v_meeting in
    select * from reel_private.meeting
    where application_id is not null and status = 'confirmed' and ends_at <= v_now
    order by last_worker_failure_at nulls first, ends_at, id
    limit p_limit
  loop
    begin
      if not pg_try_advisory_xact_lock(hashtextextended(
           'meeting-worker:' || v_meeting.application_id::text, 0)) then
        v_skipped := v_skipped + 1;
        continue;
      end if;
      perform reel_private.reservation_lock_application(
        v_meeting.application_id);
      select * into v_meeting from reel_private.meeting
        where id = v_meeting.id for update skip locked;
      if not found then
        continue;
      end if;
      if v_meeting.status <> 'confirmed'
         or v_meeting.ends_at > clock_timestamp() then
        continue;
      end if;
      if not exists (select 1 from reel_private.application
        where id = v_meeting.application_id and status = 'confirmed') then
        raise sqlstate 'PT409' using message = 'INVALID_STATE';
      end if;
      update reel_private.meeting
        set status = 'completed', revision = revision + 1,
            updated_at = clock_timestamp()
      where id = v_meeting.id
      returning * into v_meeting;
      update reel_private.application
        set status = 'completed', revision = revision + 1,
            updated_at = clock_timestamp()
      where id = v_meeting.application_id
        and status = 'confirmed';
      update reel_private.meeting_question
        set status = 'expired'
      where meeting_id = v_meeting.id and status = 'sent';
      perform reel_private.settlement_open(v_meeting);
      v_completed := v_completed + 1;
    exception when others then
      -- Roll back this meeting only. The next tick retries the due row.
      update reel_private.meeting set last_worker_failure_at = clock_timestamp()
        where id = v_meeting.id and status = 'confirmed';
      v_failed := v_failed + 1;
    end;
  end loop;
  update reel_private.after_request
    set status = 'expired', decided_at = v_now
  where id in (select id from reel_private.after_request
    where status = 'requested' and expires_at < v_now
    order by expires_at, id limit p_limit for update skip locked);
  with due as (
    select m.id from reel_private.meeting_chat_message m
    join reel_private.meeting mt on mt.id = m.meeting_id
    where m.status in ('sent', 'deleted')
      and mt.chat_closes_at + interval '90 days' <= v_now
      and not exists (
        select 1 from reel_private.safety_report r
        where r.context_kind = 'chat_message'
          and r.context_ref_id = m.id
          and r.state in ('submitted', 'under_review'))
    order by mt.chat_closes_at, m.id limit p_limit
    for update of m skip locked
  ), purged as (
    update reel_private.meeting_chat_message m
      set status = 'purged', body = null
    from due where m.id = due.id returning m.id)
  select count(*) into v_purged from purged;
  -- Venue coordinates are check-in reference only; clear
  -- them once settlement is closed (P0-B 06 section 5).
  update reel_private.meeting_venue v
    set latitude = 0, longitude = 0
  where v.id in (
    select venue.id from reel_private.meeting_venue venue
    join reel_private.meeting mt on mt.id = venue.meeting_id
    join reel_private.settlement_case c
      on c.application_reservation_id = mt.application_reservation_id
    where c.status = 'closed'
      and (venue.latitude <> 0 or venue.longitude <> 0)
    order by venue.id limit p_limit for update of venue skip locked);
  with overdue as (
    select c.id, c.application_id
    from reel_private.settlement_case c
    where c.status = 'held_external_review'
      and c.review_deadline_at is not null
      and c.review_deadline_at < v_now
      and not exists (select 1 from reel_private.reconciliation_case r
        where r.dedupe_key = 'settlement-review-overdue:' || c.id::text)
    order by c.review_deadline_at, c.id limit p_limit)
  insert into reel_private.reconciliation_case(
      kind, detail, dedupe_key)
    select 'settlement_review_overdue',
           jsonb_build_object(
             'settlementCaseId', id,
             'applicationId', application_id),
           'settlement-review-overdue:' || id::text
    from overdue
    on conflict (dedupe_key) do nothing;
  get diagnostics v_escalated = row_count;
  return jsonb_build_object('data', jsonb_build_object(
    'completed', v_completed, 'failed', v_failed, 'skipped', v_skipped, 'chatPurged', v_purged,
    'reviewEscalated', v_escalated));
end $$;

-- Read-only aggregate telemetry. No participant, payment or provider identifiers.
create function public.lifecycle_worker_backlog()
returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('data', jsonb_build_object(
    'reservations', (select count(*) from reel_private.application a
      where a.status in ('applied', 'consenting', 'reconsent_required',
                         'consent_complete', 'payment_pending')
        and reel_private.reservation_worker_due_kind(a) is not null),
    'meetings', (select count(*) from reel_private.meeting
      where application_id is not null and status = 'confirmed' and ends_at <= statement_timestamp()),
    'refunds', (select count(*) from reel_private.payment_refund
      where status in ('requested', 'processing')),
    'unknownRefunds', (select count(*) from reel_private.payment_refund
      where status = 'unknown'),
    'failedRefunds', (select count(*) from reel_private.payment_refund r
      join reel_private.provider_payment p on p.id = r.provider_payment_id
      where r.status = 'failed' and p.status = 'refund_pending'
        and not exists (select 1 from reel_private.payment_refund next
          where next.provider_payment_id = p.id and next.status <> 'failed')),
    'overdueReviews', (select count(*) from reel_private.settlement_case
      where status = 'held_external_review' and review_deadline_at < statement_timestamp())
  ));
$$;

revoke execute on function public.lifecycle_worker_backlog()
  from public, anon, authenticated;
grant execute on function public.lifecycle_worker_backlog() to service_role;
