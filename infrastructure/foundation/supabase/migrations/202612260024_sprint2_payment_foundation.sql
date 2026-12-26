-- Sprint 2 S2-A Payment Foundation (forward-only, .001~.023
-- unmodified). Provider-neutral cash deposit domain; no real PG
-- is selected, configured or called (P8 gate, AGENTS.md). The
-- only provider code the schema accepts is 'fake', exercised by
-- the local fake provider (payment-provider.ts) and the DB
-- suite; activating a real provider is a later forward
-- migration plus legal/PG review, never a config flip here.
--
-- Approved policy inputs (registry section 0, P0-B 04):
--   PP-OD-01  KRW 10,000 per person, server-derived; the client
--             never sends an amount and the amount is a CHECK.
--   PP-OD-02/02-S1 + Sprint 1 Decision 4: payment_deadline =
--             min(reservation_acquired_at + 1h, starts_at), at
--             least 15 minutes of lead re-judged at acquisition
--             (.021 already enforces both on the reservation).
--   PP-OD-15/17: all-member explicit consent, then payment;
--             the Meeting confirms only when every obligation
--             is paid (or waived) -- never before.
--   PP-OD-03: full refund for a cancellation until 6 hours
--             before the meeting start.
--   PP-OD-03-S1 + OD-B1: a meeting confirmed with under 6 hours
--             to start refunds in full when cancelled within
--             grace_until = min(confirmed_at + 30m, starts_at).
--   PP-OD-04/05: only the at-fault absentee forfeits; victim
--             distribution is EXTERNAL_REVIEW_PENDING.
--
-- Fail-closed boundaries (undecided policy is blocked, never
-- invented here):
--   * Delayed approval disposition (Sprint 1 Decision 4,
--     unresolved): an approval whose provider approved_at is
--     past the payment deadline, or that arrives after the
--     application terminated, does NOT pay the obligation, does
--     NOT revive confirmation and does NOT auto-refund. The
--     provider_payment is recorded 'held' and a reconciliation
--     case (late_approval_disposition_pending) is opened for
--     the Owner decision. Money movement waits for that
--     decision; the record preserves the claim.
--   * Cancellation fault (P0-B 04 section 5.2, OD-B11 open): a
--     confirmed-meeting cancellation outside the full-refund
--     window opens a settlement_case in held_external_review
--     and holds every obligation. No forfeiture, no refund and
--     no meeting termination is automated.
--   * Victim payout (PP-OD-05): settlement_line.kind has no
--     victim_payout value at all, so a payout line cannot be
--     created before external review; forfeit_record lines are
--     records only and no writer creates them in S2-A.
--   * Amount/currency mismatch and unknown approvals are
--     recorded and routed to reconciliation, never applied.
--
-- Scope: payment_obligation / payment_intent /
-- provider_payment / provider_event_inbox / payment_refund /
-- settlement_case / settlement_line / reconciliation_case, the
-- obligation writer inside reservation_try_acquire, the refund
-- disposition inside application_reservation_release, all-paid
-- confirmation (application status 'confirmed', reservation
-- and participant rows promoted in place), the authenticated
-- payment_intent_create / payment_status / payment_cancel RPCs
-- and the service-role provider-event ingest + refund worker
-- RPCs. Attendance, questions, chat and after are later
-- Sprint 2 slices; a confirmed application is the Meeting
-- aggregate until then (application_reservation.confirmed_at
-- is the confirmation instant grace is computed from).

-- ---------------------------------------------------------------------
-- 1. Application lifecycle: 'confirmed' (Meeting formed, all
--    obligations paid) and 'cancelled' (confirmed meeting
--    cancelled inside the full-refund window, or a
--    payment_pending cancellation is 'withdrawn' as before).
--    'confirmed' is deliberately NOT application_is_active:
--    Plan-change, block and disband cascades filter on
--    is_active, so none of them can dissolve a confirmed
--    Meeting or its obligations (P0-B 04 F9); the outgoing
--    counter also stops counting it as an in-flight
--    application (Decision 7 cap is about applications).
-- ---------------------------------------------------------------------
alter table reel_private.application
  drop constraint application_status_check,
  add constraint application_status_check check (status in (
    'applied', 'consenting', 'reconsent_required',
    'consent_complete', 'payment_pending', 'confirmed',
    'declined', 'withdrawn', 'expired', 'invalidated',
    'cancelled'));
alter table reel_private.application
  drop constraint application_check5,
  add constraint application_decided_at_check check (
    (status in ('declined', 'withdrawn', 'expired',
                'invalidated', 'cancelled'))
    = (decided_at is not null));

-- A confirmed reservation that is later released (full-refund
-- cancellation) keeps confirmed_at as history; .021's equality
-- check assumed confirmed was terminal for the row.
alter table reel_private.application_reservation
  drop constraint application_reservation_check4,
  add constraint application_reservation_confirmed_at_check
    check (status <> 'confirmed' or confirmed_at is not null);

create or replace function reel_private.application_is_terminal(
  p_status text
) returns boolean language sql immutable set search_path = '' as $$
  select p_status in (
    'declined', 'withdrawn', 'expired', 'invalidated',
    'cancelled');
$$;

-- ---------------------------------------------------------------------
-- 2. Payment aggregates. Amounts are server-derived constants:
--    every money row is exactly KRW 10,000 (INV-PP-07), so a
--    client- or provider-supplied amount can only ever match or
--    be rejected to reconciliation, never set the price.
-- ---------------------------------------------------------------------
create table reel_private.payment_obligation (
  id uuid primary key default gen_random_uuid(),
  application_id uuid not null
    references reel_private.application(id),
  application_reservation_id uuid not null
    references reel_private.application_reservation(id),
  account_id uuid not null
    references reel_private.user_account(id),
  amount_krw integer not null default 10000
    check (amount_krw = 10000),
  currency text not null default 'KRW' check (currency = 'KRW'),
  status text not null default 'due' check (status in (
    'due', 'paid', 'refund_pending', 'refunded', 'held',
    'expired', 'waived')),
  payment_deadline timestamptz not null,
  paid_at timestamptz,
  refunded_at timestamptz,
  held_reason text check (held_reason is null
    or char_length(held_reason) between 1 and 64),
  revision bigint not null default 1 check (revision > 0),
  created_at timestamptz not null default clock_timestamp(),
  updated_at timestamptz not null default clock_timestamp(),
  unique (application_reservation_id, account_id),
  check ((status in ('paid', 'refund_pending', 'refunded'))
         = (paid_at is not null)
         or status = 'held'),
  check ((status = 'refunded') = (refunded_at is not null)),
  check ((status = 'held') = (held_reason is not null))
);
create index payment_obligation_application_idx
  on reel_private.payment_obligation(application_id, status);
create index payment_obligation_account_idx
  on reel_private.payment_obligation(account_id, status);

-- One payment attempt record per idempotency key; at most one
-- ACTIVE intent per obligation (P0-B 04 section 9), so a second
-- key cannot start a parallel charge while one is created /
-- processing / unknown. An unknown intent blocks new intents
-- until provider lookup resolves it.
create table reel_private.payment_intent (
  id uuid primary key default gen_random_uuid(),
  obligation_id uuid not null
    references reel_private.payment_obligation(id),
  account_id uuid not null
    references reel_private.user_account(id),
  provider text not null check (provider in ('fake')),
  idempotency_key uuid not null,
  status text not null default 'created' check (status in (
    'created', 'processing', 'succeeded', 'failed', 'expired',
    'unknown')),
  provider_ref text check (provider_ref is null
    or char_length(provider_ref) between 1 and 200),
  failure_code text check (failure_code is null
    or char_length(failure_code) between 1 and 64),
  expires_at timestamptz not null,
  created_at timestamptz not null default clock_timestamp(),
  updated_at timestamptz not null default clock_timestamp(),
  unique (account_id, idempotency_key),
  check ((status = 'failed') = (failure_code is not null)
         or status <> 'failed')
);
create unique index payment_intent_active_key
  on reel_private.payment_intent(obligation_id)
  where status in ('created', 'processing', 'unknown');
create index payment_intent_obligation_idx
  on reel_private.payment_intent(obligation_id, created_at desc);

-- A provider-approved charge as reported by webhook/lookup.
-- Recorded even when it cannot be applied (mismatch, late,
-- duplicate): the row is the evidence a refund obligation or a
-- reconciliation case hangs off. Amount is NOT check-fixed
-- here -- a wrong amount must be recordable to be reconciled.
create table reel_private.provider_payment (
  id uuid primary key default gen_random_uuid(),
  intent_id uuid references reel_private.payment_intent(id),
  obligation_id uuid
    references reel_private.payment_obligation(id),
  provider text not null check (provider in ('fake')),
  provider_payment_ref text not null
    check (char_length(provider_payment_ref) between 1 and 200),
  amount_krw integer not null check (amount_krw > 0),
  currency text not null check (char_length(currency) = 3),
  status text not null check (status in (
    'approved', 'refund_pending', 'refunded', 'held')),
  approved_at timestamptz,
  held_reason text check (held_reason is null
    or char_length(held_reason) between 1 and 64),
  created_at timestamptz not null default clock_timestamp(),
  updated_at timestamptz not null default clock_timestamp(),
  unique (provider, provider_payment_ref),
  check ((status = 'held') = (held_reason is not null))
);
create index provider_payment_obligation_idx
  on reel_private.provider_payment(obligation_id, status);

-- Webhook inbox: the raw event is stored before any state
-- transition and (provider, event_id) dedupes redelivery
-- (F3). Signature verification belongs to the provider adapter
-- before ingest; an unverified event never reaches this table
-- (P0-B 04 section 8). Payload is the verified event body.
create table reel_private.provider_event_inbox (
  id uuid primary key default gen_random_uuid(),
  provider text not null check (provider in ('fake')),
  event_id text not null
    check (char_length(event_id) between 1 and 200),
  event_type text not null
    check (char_length(event_type) between 1 and 64),
  payload jsonb not null check (jsonb_typeof(payload) = 'object'),
  payload_digest bytea not null
    check (octet_length(payload_digest) = 32),
  status text not null default 'received' check (status in (
    'received', 'processed', 'ignored',
    'reconciliation_required')),
  result_code text check (result_code is null
    or char_length(result_code) between 1 and 64),
  received_at timestamptz not null default clock_timestamp(),
  processed_at timestamptz,
  unique (provider, event_id),
  check ((status = 'received') = (processed_at is null))
);
create index provider_event_inbox_status_idx
  on reel_private.provider_event_inbox(status, received_at)
  where status = 'received';

-- Refund obligation: a full-amount return owed to one person,
-- bound to the exact provider_payment it reverses. At most one
-- active refund per provider_payment and at most one succeeded
-- refund ever (INV-PP-14: no double refund); a failed refund
-- may be retried as a new row. Cumulative outflow per
-- obligation is therefore capped at the 10,000 paid in.
create table reel_private.payment_refund (
  id uuid primary key default gen_random_uuid(),
  obligation_id uuid not null
    references reel_private.payment_obligation(id),
  provider_payment_id uuid not null
    references reel_private.provider_payment(id),
  account_id uuid not null
    references reel_private.user_account(id),
  amount_krw integer not null default 10000
    check (amount_krw = 10000),
  currency text not null default 'KRW' check (currency = 'KRW'),
  reason_code text not null check (reason_code in (
    'payment_window_expired', 'reservation_released',
    'meeting_cancelled_full_refund', 'duplicate_approval',
    'confirmation_blocked')),
  status text not null default 'requested' check (status in (
    'requested', 'processing', 'succeeded', 'failed',
    'unknown')),
  idempotency_key uuid not null unique,
  provider_refund_ref text check (provider_refund_ref is null
    or char_length(provider_refund_ref) between 1 and 200),
  failure_code text check (failure_code is null
    or char_length(failure_code) between 1 and 64),
  attempts integer not null default 0 check (attempts >= 0),
  claimed_by text check (claimed_by is null
    or char_length(claimed_by) between 1 and 128),
  claimed_until timestamptz,
  created_at timestamptz not null default clock_timestamp(),
  updated_at timestamptz not null default clock_timestamp(),
  check ((claimed_by is null) = (claimed_until is null))
);
create unique index payment_refund_active_key
  on reel_private.payment_refund(provider_payment_id)
  where status in ('requested', 'processing', 'unknown');
create unique index payment_refund_succeeded_key
  on reel_private.payment_refund(provider_payment_id)
  where status = 'succeeded';
create index payment_refund_claim_idx
  on reel_private.payment_refund(created_at, id)
  where status = 'requested';

-- Settlement: adjudication outcome -> money commands. S2-A
-- only opens held cases (cancellation fault review, external
-- review); line kinds deliberately exclude any victim payout
-- (fail-closed, PP-OD-05) and waived obligations never get a
-- money line (INV-PP-17, enforced by the writers).
create table reel_private.settlement_case (
  id uuid primary key default gen_random_uuid(),
  application_id uuid not null
    references reel_private.application(id),
  application_reservation_id uuid not null unique
    references reel_private.application_reservation(id),
  status text not null default 'open' check (status in (
    'open', 'held', 'held_external_review', 'closed')),
  reason_code text not null check (reason_code in (
    'cancellation_fault_review', 'attendance_adjudication')),
  adjudication_version integer not null default 1
    check (adjudication_version > 0),
  created_at timestamptz not null default clock_timestamp(),
  updated_at timestamptz not null default clock_timestamp()
);
create table reel_private.settlement_line (
  id uuid primary key default gen_random_uuid(),
  settlement_case_id uuid not null
    references reel_private.settlement_case(id),
  account_id uuid not null
    references reel_private.user_account(id),
  obligation_id uuid not null
    references reel_private.payment_obligation(id),
  kind text not null check (kind in ('refund', 'forfeit_record')),
  amount_krw integer not null default 10000
    check (amount_krw = 10000),
  adjudication_version integer not null
    check (adjudication_version > 0),
  created_at timestamptz not null default clock_timestamp(),
  unique (settlement_case_id, account_id, kind,
          adjudication_version)
);

-- Reconciliation queue: every provider/internal mismatch that
-- automation must not resolve by moving money. dedupe_key
-- makes re-ingest and re-runs idempotent.
create table reel_private.reconciliation_case (
  id uuid primary key default gen_random_uuid(),
  kind text not null check (kind in (
    'late_approval_disposition_pending', 'amount_mismatch',
    'unknown_approval', 'confirm_after_start_pending',
    'refund_unknown_escalation')),
  provider text check (provider is null or provider in ('fake')),
  event_id text,
  obligation_id uuid
    references reel_private.payment_obligation(id),
  provider_payment_id uuid
    references reel_private.provider_payment(id),
  detail jsonb not null default '{}'::jsonb
    check (jsonb_typeof(detail) = 'object'),
  status text not null default 'open'
    check (status in ('open', 'resolved')),
  dedupe_key text not null unique
    check (char_length(dedupe_key) between 1 and 300),
  created_at timestamptz not null default clock_timestamp(),
  resolved_at timestamptz,
  check ((status = 'resolved') = (resolved_at is not null))
);
create index reconciliation_case_open_idx
  on reel_private.reconciliation_case(created_at, id)
  where status = 'open';

alter table reel_private.payment_obligation
  enable row level security;
alter table reel_private.payment_intent
  enable row level security;
alter table reel_private.provider_payment
  enable row level security;
alter table reel_private.provider_event_inbox
  enable row level security;
alter table reel_private.payment_refund
  enable row level security;
alter table reel_private.settlement_case
  enable row level security;
alter table reel_private.settlement_line
  enable row level security;
alter table reel_private.reconciliation_case
  enable row level security;

insert into reel_private.error_taxonomy values
  ('PT409', 'PAYMENT_DEADLINE_PASSED', 'STATE_CONFLICT', 409, false),
  ('PT409', 'PAYMENT_ALREADY_PAID', 'STATE_CONFLICT', 409, false),
  ('PT409', 'PAYMENT_INTENT_ACTIVE', 'STATE_CONFLICT', 409, true)
on conflict (sqlstate, message_code) do nothing;

-- ---------------------------------------------------------------------
-- 3. Obligation writer + refund disposition helpers. Lock order
--    extends 03 section 7.1: party guards, Teams, Plans,
--    application, reservation rows, then payment rows in
--    account_id order, then receipt/outbox/inbox. Every writer
--    below either holds that set or documents its caller does.
-- ---------------------------------------------------------------------

-- Four due obligations, one per party, created in the same
-- transaction that acquires the tentative reservation (P0-B 04
-- section 3.1 step 1). The deadline is copied from the
-- reservation row, which .021 already capped at
-- min(acquired + 1h, starts_at) with the 15-minute lead rule.
create function reel_private.payment_create_obligations(
  p_reservation reel_private.application_reservation,
  p_parties uuid[]
) returns void language plpgsql volatile set search_path = '' as $$
declare v_party uuid;
begin
  foreach v_party in array (
    select array_agg(p order by p) from unnest(p_parties) p)
  loop
    insert into reel_private.payment_obligation(
        application_id, application_reservation_id, account_id,
        status, payment_deadline)
      values (
        p_reservation.application_id, p_reservation.id, v_party,
        'due', p_reservation.payment_deadline)
      on conflict (application_reservation_id, account_id)
        do nothing;
  end loop;
end $$;

-- Full-refund obligation for one paid obligation. Idempotent:
-- an existing active/succeeded refund for the same
-- provider_payment is returned unchanged, so duplicate
-- termination/cascade paths cannot double-refund. Waived and
-- unpaid obligations never reach here (INV-PP-17).
create function reel_private.payment_create_refund(
  p_obligation reel_private.payment_obligation,
  p_reason text
) returns uuid language plpgsql volatile set search_path = '' as $$
declare v_payment reel_private.provider_payment%rowtype;
declare v_refund_id uuid;
begin
  select * into v_payment from reel_private.provider_payment
    where obligation_id = p_obligation.id
      and status in ('approved', 'refund_pending')
    order by created_at, id
    limit 1
    for update;
  if not found then
    return null;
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

-- Disposition of every obligation on a reservation that is
-- being released. Tentative release (expiry, withdraw, block,
-- disband, reconsent) is pre-confirmation, so paid money
-- refunds in full (P0-B 04 section 5.1 row 1) and due
-- obligations expire with no penalty. A confirmed reservation
-- reaching release without refund rows already created by the
-- full-refund cancellation path is a fault/safety question:
-- obligations are held and a held_external_review settlement
-- case is opened -- no automated forfeiture or refund.
create function reel_private.payment_dispose_obligations(
  p_reservation reel_private.application_reservation,
  p_reason text
) returns void language plpgsql volatile set search_path = '' as $$
declare v_obligation reel_private.payment_obligation%rowtype;
declare v_refund_reason text;
begin
  v_refund_reason := case
    when p_reason = 'expired' then 'payment_window_expired'
    when p_reason = 'cancelled' then 'meeting_cancelled_full_refund'
    when p_reason = 'confirmation_blocked'
      then 'confirmation_blocked'
    else 'reservation_released' end;
  for v_obligation in
    select * from reel_private.payment_obligation
    where application_reservation_id = p_reservation.id
    order by account_id
    for update
  loop
    if v_obligation.status = 'due' then
      update reel_private.payment_obligation set
        status = 'expired', revision = revision + 1,
        updated_at = clock_timestamp()
      where id = v_obligation.id;
      update reel_private.payment_intent set
        status = 'expired', updated_at = clock_timestamp()
      where obligation_id = v_obligation.id
        and status in ('created', 'processing');
    elsif v_obligation.status = 'paid'
       and p_reservation.status = 'tentative' then
      perform reel_private.payment_create_refund(
        v_obligation, v_refund_reason);
    elsif v_obligation.status = 'paid'
       and p_reservation.status = 'confirmed' then
      update reel_private.payment_obligation set
        status = 'held',
        held_reason = 'cancellation_fault_review',
        revision = revision + 1, updated_at = clock_timestamp()
      where id = v_obligation.id;
    end if;
  end loop;
  if p_reservation.status = 'confirmed' and exists (
       select 1 from reel_private.payment_obligation
       where application_reservation_id = p_reservation.id
         and status = 'held') then
    insert into reel_private.settlement_case(
        application_id, application_reservation_id, status,
        reason_code)
      values (
        p_reservation.application_id, p_reservation.id,
        'held_external_review', 'cancellation_fault_review')
      on conflict (application_reservation_id) do nothing;
  end if;
end $$;

-- Full-refund window for a confirmed meeting (PP-OD-03 +
-- PP-OD-03-S1/OD-B1): strictly before starts_at - 6h, or --
-- when confirmation happened inside the last 6 hours -- at or
-- before grace_until = min(confirmed_at + 30m, starts_at).
-- At/after starts_at there is no cancellation refund; that is
-- attendance adjudication territory.
create function reel_private.payment_full_refund_until(
  p_reservation reel_private.application_reservation
) returns timestamptz language sql immutable
set search_path = '' as $$
  select case
    when p_reservation.confirmed_at is null then null
    when p_reservation.starts_at
         - p_reservation.confirmed_at >= interval '6 hours'
      then p_reservation.starts_at - interval '6 hours'
    else least(p_reservation.confirmed_at + interval '30 minutes',
               p_reservation.starts_at) end;
$$;

create function reel_private.payment_in_full_refund_window(
  p_reservation reel_private.application_reservation,
  p_now timestamptz
) returns boolean language sql immutable
set search_path = '' as $$
  select p_reservation.status = 'confirmed'
    and p_now < p_reservation.starts_at
    and (
      (p_reservation.starts_at - p_reservation.confirmed_at
         >= interval '6 hours'
       and p_now < p_reservation.starts_at - interval '6 hours')
      or
      (p_reservation.starts_at - p_reservation.confirmed_at
         < interval '6 hours'
       and p_now <= least(
         p_reservation.confirmed_at + interval '30 minutes',
         p_reservation.starts_at)));
$$;

-- ---------------------------------------------------------------------
-- 4. Reservation acquisition now also creates the four payment
--    obligations atomically. Body is .021 verbatim except the
--    obligation insert before the notice; the savepoint still
--    covers only the reservation inserts, and obligations are
--    written after it succeeds so a conflict wait leaves no
--    obligation behind.
-- ---------------------------------------------------------------------
create or replace function reel_private.reservation_try_acquire(
  p_application uuid
) returns text language plpgsql volatile set search_path = '' as $$
declare v_app reel_private.application%rowtype;
declare v_now timestamptz;
declare v_reservation reel_private.application_reservation%rowtype;
declare v_party uuid;
begin
  select * into v_app from reel_private.application
    where id = p_application for update;
  if not found or v_app.status <> 'consent_complete' then
    return 'waiting';
  end if;
  v_now := clock_timestamp();
  if v_app.meeting_starts_at - v_now < interval '15 minutes'
     or v_now > reel_private.reservation_wait_cap(v_app) then
    return 'waiting';
  end if;
  if not reel_private.reservation_acquire_eligible(v_app) then
    return 'waiting';
  end if;
  if reel_private.reservation_fifo_blocked(v_app) then
    return 'waiting';
  end if;
  if reel_private.reservation_interval_blocked(v_app) then
    return 'waiting';
  end if;
  begin
    insert into reel_private.application_reservation(
        application_id, consent_generation, status,
        starts_at, ends_at, acquired_at, payment_deadline)
      values (
        v_app.id, v_app.consent_generation, 'tentative',
        v_app.meeting_starts_at, v_app.meeting_ends_at,
        v_now,
        least(v_now + interval '1 hour', v_app.meeting_starts_at))
      returning * into v_reservation;
    foreach v_party in array (
      select array_agg(p order by p)
      from unnest(reel_private.application_parties(v_app)) p)
    loop
      insert into reel_private.participant_reservation(
          application_reservation_id, application_id, account_id,
          starts_at, ends_at, status)
        values (
          v_reservation.id, v_app.id, v_party,
          v_app.meeting_starts_at, v_app.meeting_ends_at,
          'tentative');
    end loop;
  exception when exclusion_violation or unique_violation then
    return 'waiting';
  end;
  perform reel_private.payment_create_obligations(
    v_reservation, reel_private.application_parties(v_app));
  update reel_private.application set
    status = 'payment_pending',
    revision = revision + 1,
    updated_at = clock_timestamp()
  where id = v_app.id
  returning * into v_app;
  perform reel_private.application_notify(
    v_app, 'reservation.acquired',
    reel_private.application_parties(v_app), 'reservation');
  return 'acquired';
end $$;

-- Backfill: tentative reservations acquired before .024 get
-- their obligations at migration time with the reservation's
-- own deadline, so an in-flight payment window survives the
-- upgrade unchanged. Released/expired history gets none.
insert into reel_private.payment_obligation(
    application_id, application_reservation_id, account_id,
    status, payment_deadline)
select r.application_id, r.id, pr.account_id, 'due',
       r.payment_deadline
from reel_private.application_reservation r
join reel_private.participant_reservation pr
  on pr.application_reservation_id = r.id
where r.status = 'tentative'
on conflict (application_reservation_id, account_id) do nothing;

-- ---------------------------------------------------------------------
-- 5. Reservation release now disposes obligations in the same
--    transaction. Body is .021 verbatim except the disposition
--    call, which runs while the reservation row still carries
--    its pre-release status (tentative vs confirmed decides
--    refund vs hold) and before participant rows move.
-- ---------------------------------------------------------------------
create or replace function reel_private.application_reservation_release(
  p_application uuid, p_reason text
) returns void language plpgsql volatile set search_path = '' as $$
declare v_status text :=
  case when p_reason = 'expired' then 'expired' else 'released' end;
declare v_reservation reel_private.application_reservation%rowtype;
begin
  select * into v_reservation
    from reel_private.application_reservation
    where application_id = p_application
      and status in ('tentative', 'confirmed')
    for update;
  if not found then
    return;
  end if;
  perform reel_private.payment_dispose_obligations(
    v_reservation, p_reason);
  update reel_private.application_reservation set
    status = v_status,
    released_at = clock_timestamp(),
    release_reason = p_reason,
    revision = revision + 1,
    updated_at = clock_timestamp()
  where id = v_reservation.id;
  update reel_private.participant_reservation set
    status = v_status,
    released_at = clock_timestamp(),
    release_reason = p_reason,
    updated_at = clock_timestamp()
  where id in (
    select id from reel_private.participant_reservation
    where application_reservation_id = v_reservation.id
      and status in ('tentative', 'confirmed')
    order by account_id
    for update);
end $$;

-- ---------------------------------------------------------------------
-- 6. All-paid confirmation. Caller holds the canonical lock set
--    (provider-event ingest takes reservation_lock_application).
--    Confirmation is the only writer of application
--    'confirmed' and promotes the same reservation/participant
--    rows in place; confirmed_at is stamped here and is the
--    grace anchor. Preconditions re-judged under lock: still
--    payment_pending, every obligation paid/waived, meeting
--    not yet started, no party block and no restricted/revoked
--    party (P0-B 04 section 9 webhook fence). A block or
--    restriction discovered at this instant abandons
--    confirmation and refunds everyone (confirmation_blocked);
--    a start-time overrun is reconciliation, never a
--    retroactive confirmation.
-- ---------------------------------------------------------------------
create function reel_private.payment_maybe_confirm(
  p_application uuid
) returns text language plpgsql volatile set search_path = '' as $$
declare v_app reel_private.application%rowtype;
declare v_reservation reel_private.application_reservation%rowtype;
declare v_now timestamptz := clock_timestamp();
begin
  select * into v_app from reel_private.application
    where id = p_application for update;
  if not found or v_app.status <> 'payment_pending' then
    return 'not_payment_pending';
  end if;
  select * into v_reservation
    from reel_private.application_reservation
    where application_id = v_app.id and status = 'tentative'
    for update;
  if not found then
    return 'no_tentative_reservation';
  end if;
  if exists (
       select 1 from reel_private.payment_obligation
       where application_reservation_id = v_reservation.id
         and status not in ('paid', 'waived')) then
    return 'awaiting_payment';
  end if;
  if (select count(*) from reel_private.payment_obligation
       where application_reservation_id = v_reservation.id) <> 4 then
    return 'awaiting_payment';
  end if;
  if v_now >= v_reservation.starts_at then
    insert into reel_private.reconciliation_case(
        kind, detail, dedupe_key)
      values (
        'confirm_after_start_pending',
        jsonb_build_object('applicationId', v_app.id),
        'confirm-after-start:' || v_app.id::text)
      on conflict (dedupe_key) do nothing;
    return 'confirm_after_start_pending';
  end if;
  if exists (
       select 1
       from unnest(reel_private.application_parties(v_app)) x
       join unnest(reel_private.application_parties(v_app)) y
         on x < y
       where reel_private.formation_pair_blocked(x, y))
     or exists (
       select 1 from reel_private.user_account u
       join reel_private.account_guard g
         on g.principal_id = u.id
       where u.id = any (reel_private.application_parties(v_app))
         and (u.account_state <> 'normal' or g.access_revoked)) then
    perform reel_private.application_reservation_release(
      v_app.id, 'confirmation_blocked');
    update reel_private.application set
      status = 'invalidated', decided_at = v_now,
      revision = revision + 1, updated_at = v_now
    where id = v_app.id
    returning * into v_app;
    perform reel_private.application_notify(
      v_app, 'application.decided',
      reel_private.application_parties(v_app), 'application');
    return 'confirmation_blocked';
  end if;
  update reel_private.application_reservation set
    status = 'confirmed', confirmed_at = v_now,
    revision = revision + 1, updated_at = v_now
  where id = v_reservation.id
  returning * into v_reservation;
  update reel_private.participant_reservation set
    status = 'confirmed', updated_at = v_now
  where id in (
    select id from reel_private.participant_reservation
    where application_reservation_id = v_reservation.id
      and status = 'tentative'
    order by account_id
    for update);
  update reel_private.application set
    status = 'confirmed', revision = revision + 1,
    updated_at = v_now
  where id = v_app.id
  returning * into v_app;
  perform reel_private.application_notify(
    v_app, 'meeting.confirmed',
    reel_private.application_parties(v_app), 'meeting');
  return 'confirmed';
end $$;

-- ---------------------------------------------------------------------
-- 7. Authenticated payment RPCs. The amount is never a
--    parameter. Existence hiding matches application_lock:
--    a non-party gets the same PT404 as a missing application.
-- ---------------------------------------------------------------------
create function reel_private.payment_dto(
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
      and status in ('tentative', 'confirmed')
    order by created_at desc, id desc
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

create function public.payment_status(p_application_id uuid)
returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_app reel_private.application%rowtype;
begin
  if p_application_id is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  v_app := reel_private.application_lock(v_actor, p_application_id);
  return jsonb_build_object(
    'data', reel_private.payment_dto(v_app, v_actor));
end $$;

-- Intent creation: idempotent on (actor, idempotency_key);
-- the same key replayed returns the same intent, a different
-- key while an intent is active is PAYMENT_INTENT_ACTIVE, and
-- an unknown intent keeps blocking until provider lookup
-- resolves it (section 9). Only the obligation owner may
-- create an intent, only while due and inside the deadline
-- (the deadline instant itself is still valid, matching the
-- consent/payment boundary rule).
create function public.payment_intent_create(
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

-- Cancellation by any one party (P0-B 04 section 5.1: one
-- person's cancellation cancels the meeting; the unit policy
-- confirmation stays in 11-open-decisions).
--   payment_pending: application ends 'withdrawn', paid
--     obligations refund in full via the release disposition.
--   confirmed + full-refund window: application 'cancelled',
--     reservation released, every paid obligation refunds.
--   confirmed outside the window: FAIL-CLOSED. The meeting
--     stays confirmed, obligations are held and a
--     held_external_review settlement case records the fault
--     review; no forfeiture/refund is automated (OD-B11).
create function public.payment_cancel(
  p_application_id uuid, p_idempotency_key uuid
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_app reel_private.application%rowtype;
declare v_reservation reel_private.application_reservation%rowtype;
declare v_canonical text;
declare v_replay jsonb;
declare v_outcome text;
declare v_now timestamptz := clock_timestamp();
begin
  if p_application_id is null or p_idempotency_key is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  v_app := reel_private.application_lock(v_actor, p_application_id);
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
      perform reel_private.application_notify(
        v_app, 'meeting.cancelled',
        reel_private.application_parties(v_app), 'meeting');
      v_outcome := 'cancelled_full_refund';
    else
      update reel_private.payment_obligation set
        status = 'held',
        held_reason = 'cancellation_fault_review',
        revision = revision + 1, updated_at = v_now
      where application_reservation_id = v_reservation.id
        and status = 'paid';
      insert into reel_private.settlement_case(
          application_id, application_reservation_id, status,
          reason_code)
        values (
          v_app.id, v_reservation.id, 'held_external_review',
          'cancellation_fault_review')
        on conflict (application_reservation_id) do nothing;
      v_outcome := 'held_external_review';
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

-- ---------------------------------------------------------------------
-- 8. Provider event ingest (service-role only; the adapter has
--    already verified the webhook signature or performed the
--    provider lookup). Inbox-first: the event row is the
--    durable record, (provider, event_id) redelivery is a
--    no-op, and every transition is idempotent. Event types:
--      payment.approved {intentId, providerPaymentRef,
--                        amountKrw, currency, approvedAt}
--      payment.failed   {intentId, failureCode}
--      payment.unknown  {intentId}
--      refund.succeeded {refundId, providerRefundRef}
--      refund.failed    {refundId, failureCode}
--      refund.unknown   {refundId}
--    Deadline compliance is judged on the provider approved_at
--    (P0-B 04 section 9): approved inside the window but
--    delivered late is valid; approved after the deadline is
--    the unresolved delayed-approval disposition and is held
--    for reconciliation, never applied and never auto-refunded.
-- ---------------------------------------------------------------------
create function public.payment_provider_event_ingest(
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
          -- Delayed approval: disposition UNRESOLVED (Sprint 1
          -- Decision 4). Fail closed -- held record plus
          -- reconciliation case; no paid transition, no
          -- confirmation revival, no automated refund.
          update reel_private.provider_payment set
            held_reason = 'late_approval_disposition_pending',
            updated_at = clock_timestamp()
          where id = v_payment.id;
          insert into reel_private.reconciliation_case(
              kind, provider, event_id, obligation_id,
              provider_payment_id, detail, dedupe_key)
            values (
              'late_approval_disposition_pending', p_provider,
              p_event_id, v_obligation.id, v_payment.id,
              p_payload,
              'late-approval:' || v_payment.id::text)
            on conflict (dedupe_key) do nothing;
          update reel_private.payment_intent set
            status = 'unknown', updated_at = clock_timestamp()
          where id = v_intent.id
            and status in ('created', 'processing');
          v_status := 'reconciliation_required';
          v_result := 'late_approval_held';
        else
          update reel_private.provider_payment set
            status = 'approved', held_reason = null,
            updated_at = clock_timestamp()
          where id = v_payment.id;
          update reel_private.payment_intent set
            status = 'succeeded', provider_ref = v_ref,
            updated_at = clock_timestamp()
          where id = v_intent.id;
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
      end if;
    end if;
  elsif p_event_type in ('refund.succeeded', 'refund.failed',
                         'refund.unknown') then
    select * into v_refund from reel_private.payment_refund
      where id = nullif(p_payload->>'refundId', '')::uuid
      for update;
    if not found then
      v_status := 'reconciliation_required';
      v_result := 'unknown_refund';
    elsif v_refund.status = 'succeeded' then
      v_result := 'refund_already_succeeded';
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
        and status = 'refund_pending';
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
      -- The obligation stays refund_pending; the worker opens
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

-- Refund worker claim: requested rows (plus expired processing
-- leases) move to processing under a lease; SKIP LOCKED makes
-- duplicate workers disjoint. A failed refund whose obligation
-- is still refund_pending is re-opened as a fresh row here so
-- retry policy lives in one place.
create function public.payment_refund_claim(
  p_limit integer, p_worker_id text, p_lease_seconds integer
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_rows jsonb;
begin
  if p_limit is null or p_limit < 1 or p_limit > 500
     or p_worker_id is null
     or char_length(p_worker_id) not between 1 and 128
     or p_lease_seconds is null
     or p_lease_seconds < 1 or p_lease_seconds > 3600 then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  insert into reel_private.payment_refund(
      obligation_id, provider_payment_id, account_id,
      reason_code, idempotency_key)
  select r.obligation_id, r.provider_payment_id, r.account_id,
         r.reason_code, gen_random_uuid()
  from reel_private.payment_refund r
  join reel_private.payment_obligation o
    on o.id = r.obligation_id
  where r.status = 'failed'
    and o.status = 'refund_pending'
    and not exists (
      select 1 from reel_private.payment_refund active
      where active.provider_payment_id = r.provider_payment_id
        and active.status in ('requested', 'processing',
                              'unknown', 'succeeded'))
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
      'accountId', account_id, 'amountKrw', amount_krw,
      'currency', currency, 'reasonCode', reason_code,
      'idempotencyKey', idempotency_key)
    order by id), '[]'::jsonb)
    into v_rows
  from claimed;
  return jsonb_build_object('data', jsonb_build_object(
    'refunds', v_rows));
end $$;

create function public.payment_reconciliation_open(
  p_limit integer
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_rows jsonb;
begin
  if p_limit is null or p_limit < 1 or p_limit > 500 then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  select coalesce(jsonb_agg(row order by created_at, id),
                  '[]'::jsonb)
    into v_rows
  from (
    select created_at, id, jsonb_build_object(
        'caseId', id, 'kind', kind, 'provider', provider,
        'eventId', event_id, 'obligationId', obligation_id,
        'providerPaymentId', provider_payment_id,
        'detail', detail, 'createdAt', created_at) as row
    from reel_private.reconciliation_case
    where status = 'open'
    order by created_at, id
    limit p_limit) s;
  return jsonb_build_object('data', jsonb_build_object(
    'cases', v_rows));
end $$;

-- ---------------------------------------------------------------------
-- 9. DTO: confirmed projection. Body is .022 verbatim except
--    the confirmed status/projection branch and the reservation
--    projection now also serving a confirmed reservation (with
--    confirmedAt). A blocked/disbanded confirmed meeting still
--    projects result-only here (privacy), while payment_status
--    keeps the viewer's own obligation readable.
-- ---------------------------------------------------------------------
create or replace function reel_private.application_dto(
  p_application uuid, p_viewer uuid
) returns jsonb language plpgsql stable set search_path = '' as $$
declare v_app reel_private.application%rowtype;
declare v_my_team uuid;
declare v_my_team_row reel_private.team%rowtype;
declare v_opp_team_row reel_private.team%rowtype;
declare v_status text;
declare v_projection text;
declare v_my_consent jsonb;
declare v_opponent_members jsonb;
declare v_valid uuid[];
declare v_opponent_complete boolean;
declare v_reservation jsonb;
begin
  select * into v_app from reel_private.application
    where id = p_application;
  if not found then return null; end if;
  v_my_team := reel_private.application_viewer_team(v_app, p_viewer);
  if v_my_team is null then return null; end if;
  select * into v_my_team_row from reel_private.team
    where id = v_my_team;
  select * into v_opp_team_row from reel_private.team
    where id = case when v_my_team = v_app.applicant_team_id
      then v_app.target_team_id else v_app.applicant_team_id end;
  if reel_private.application_is_terminal(v_app.status)
     or reel_private.application_consent_due(v_app)
     or v_my_team_row.state <> 'active'
     or v_opp_team_row.state <> 'active'
     or exists (
       select 1
       from unnest(reel_private.application_parties(v_app)) x
       join unnest(reel_private.application_parties(v_app)) y
         on x < y
       where reel_private.formation_pair_blocked(x, y)) then
    return jsonb_build_object(
      'applicationId', v_app.id,
      'direction', case when v_my_team = v_app.applicant_team_id
        then 'outgoing' else 'incoming' end,
      'status', 'ended',
      'projectionStatus', 'ended',
      'myPlanId', case when v_my_team = v_app.applicant_team_id
        then v_app.applicant_plan_id else v_app.target_plan_id end,
      'opponentPlanId', null,
      'terms', null,
      'consentDeadline', null,
      'myTeamConsent', '[]'::jsonb,
      'opponentMembers', '[]'::jsonb,
      'opponentConsent', null,
      'reservation', null,
      'revision', v_app.revision,
      'createdAt', v_app.created_at);
  end if;
  if v_app.status = 'confirmed' then
    v_status := 'confirmed';
    v_projection := 'confirmed';
  elsif v_app.status = 'payment_pending' then
    v_status := 'payment_pending';
    v_projection := 'payment_pending';
  elsif v_app.status = 'reconsent_required' then
    v_status := 'reconsent_required';
    v_projection := 'consent_in_progress';
  else
    v_status := 'consenting';
    v_projection := 'consent_in_progress';
  end if;
  select coalesce(jsonb_agg(jsonb_build_object(
      'accountId', m.account_id,
      'isMe', m.account_id = p_viewer,
      'decision', c.decision) order by m.ord), '[]'::jsonb)
    into v_my_consent
  from (values (1, v_my_team_row.inviter),
               (2, v_my_team_row.accepter)) m(ord, account_id)
  left join reel_private.application_consent c
    on c.application_id = v_app.id
   and c.account_id = m.account_id
   and c.terms_digest = v_app.terms_digest
   and c.consent_generation = v_app.consent_generation;
  select coalesce(jsonb_agg(member order by ord), '[]'::jsonb)
    into v_opponent_members
  from (
    select m.ord, jsonb_build_object(
      'slot', case m.ord when 1 then 'a' else 'b' end,
      'nickname', p.nickname,
      'verifiedAge', u.verified_age,
      'verifiedGender', u.verified_gender,
      'photos', case
        when reel_private.candidate_photo_on(m.account_id) then
          coalesce((
            select jsonb_agg(jsonb_build_object(
                'photoId', a.id, 'photoKind', a.photo_kind,
                'sortOrder', a.sort_order)
              order by a.sort_order, a.id)
            from reel_private.media_asset a
            where a.account_id = m.account_id
              and a.state = 'active'
              and reel_private.media_photo_valid(a.id)), '[]'::jsonb)
        else '[]'::jsonb end
    ) as member
    from (values (1, v_opp_team_row.inviter),
                 (2, v_opp_team_row.accepter)) m(ord, account_id)
    join reel_private.user_account u on u.id = m.account_id
    left join reel_private.profile p on p.account_id = m.account_id
  ) s;
  v_valid := reel_private.application_valid_consents(v_app);
  v_opponent_complete :=
    v_opp_team_row.inviter = any (v_valid)
    and v_opp_team_row.accepter = any (v_valid);
  v_reservation := null;
  if v_app.status in ('payment_pending', 'confirmed') then
    select jsonb_build_object(
        'state', r.status,
        'acquiredAt', r.acquired_at,
        'paymentDeadline', r.payment_deadline,
        'confirmedAt', r.confirmed_at)
      into v_reservation
    from reel_private.application_reservation r
    where r.application_id = v_app.id
      and r.status in ('tentative', 'confirmed');
  end if;
  return jsonb_build_object(
    'applicationId', v_app.id,
    'direction', case when v_my_team = v_app.applicant_team_id
      then 'outgoing' else 'incoming' end,
    'status', v_status,
    'projectionStatus', v_projection,
    'myPlanId', case when v_my_team = v_app.applicant_team_id
      then v_app.applicant_plan_id else v_app.target_plan_id end,
    'opponentPlanId', case when v_my_team = v_app.applicant_team_id
      then v_app.target_plan_id else v_app.applicant_plan_id end,
    'terms', jsonb_build_object(
      'meetingStartsAt', v_app.meeting_starts_at,
      'meetingEndsAt', v_app.meeting_ends_at,
      'regionCode', v_app.meeting_region_code,
      'activityCodes', to_jsonb(v_app.meeting_activity_codes),
      'termsDigest', v_app.terms_digest),
    'consentDeadline', v_app.consent_deadline,
    'myTeamConsent', v_my_consent,
    'opponentMembers', v_opponent_members,
    'opponentConsent', case when v_opponent_complete
      then 'complete' else 'pending' end,
    'reservation', v_reservation,
    'revision', v_app.revision,
    'createdAt', v_app.created_at);
end $$;

-- ---------------------------------------------------------------------
-- 10. Inbox relation: 'meeting' kind for meeting.confirmed /
--     meeting.cancelled. Body is .021 verbatim except the
--     meeting branch; destination is the application id.
--     meeting.confirmed is listable while confirmed and not
--     party-blocked; meeting.cancelled is a result notice and
--     stays listable like application.decided.
-- ---------------------------------------------------------------------
create or replace function reel_private.sprint1_inbox_relation(
  p_actor uuid, p_kind text, p_destination uuid, p_event uuid
) returns boolean language plpgsql stable set search_path = '' as $$
declare v_event_type text;
declare v_aggregate uuid;
declare v_app reel_private.application%rowtype;
begin
  if p_actor is null or p_destination is null then
    return false;
  end if;
  if p_kind = 'plan' then
    select o.event_type, o.aggregate_id into v_event_type, v_aggregate
    from reel_private.outbox o
    where o.id = p_event and o.recipient = p_actor;
    if not found or v_aggregate is distinct from p_destination
       or v_event_type not in (
         'plan.created', 'plan.updated', 'plan.publish_requested',
         'plan.approved', 'plan.published', 'plan.paused',
         'plan.closed') then
      return false;
    end if;
    return exists (
      select 1 from reel_private.plan p
      join reel_private.team t on t.id = p.team_id
      where p.id = p_destination and t.state = 'active'
        and (p_actor = t.inviter or p_actor = t.accepter)
        and not reel_private.formation_pair_blocked(
          t.inviter, t.accepter));
  end if;
  if p_kind not in ('application', 'consent', 'reservation',
                    'meeting') then
    return false;
  end if;
  select o.event_type, o.aggregate_id into v_event_type, v_aggregate
  from reel_private.outbox o
  where o.id = p_event and o.recipient = p_actor;
  if not found or v_aggregate is distinct from p_destination then
    return false;
  end if;
  if p_kind = 'application' and v_event_type not in (
       'application.received', 'application.created',
       'application.decided') then
    return false;
  end if;
  if p_kind = 'consent' and v_event_type not in (
       'application.consent_complete',
       'application.reconsent_required') then
    return false;
  end if;
  if p_kind = 'reservation'
     and v_event_type <> 'reservation.acquired' then
    return false;
  end if;
  if p_kind = 'meeting' and v_event_type not in (
       'meeting.confirmed', 'meeting.cancelled') then
    return false;
  end if;
  select * into v_app from reel_private.application
    where id = p_destination;
  if not found
     or reel_private.application_viewer_team(v_app, p_actor)
          is null then
    return false;
  end if;
  if v_event_type in ('application.decided',
                      'meeting.cancelled') then
    return true;
  end if;
  if v_event_type = 'reservation.acquired'
     and v_app.status <> 'payment_pending' then
    return false;
  end if;
  if v_event_type = 'meeting.confirmed'
     and v_app.status <> 'confirmed' then
    return false;
  end if;
  return (reel_private.application_is_active(v_app.status)
          or v_app.status = 'confirmed')
    and not exists (select 1 from reel_private.team t
      where t.id in (v_app.applicant_team_id, v_app.target_team_id)
        and t.state <> 'active')
    and not exists (
      select 1
      from unnest(reel_private.application_parties(v_app)) x
      join unnest(reel_private.application_parties(v_app)) y
        on x < y
      where reel_private.formation_pair_blocked(x, y));
end $$;

revoke all on all tables in schema reel_private
  from public, anon, authenticated, service_role;
revoke execute on all functions in schema reel_private
  from public, anon, authenticated, service_role;
revoke execute on function
  public.payment_status(uuid),
  public.payment_intent_create(uuid, uuid),
  public.payment_cancel(uuid, uuid)
  from public, anon, service_role;
grant execute on function
  public.payment_status(uuid),
  public.payment_intent_create(uuid, uuid),
  public.payment_cancel(uuid, uuid)
  to authenticated;
revoke execute on function
  public.payment_provider_event_ingest(text, text, text, jsonb),
  public.payment_refund_claim(integer, text, integer),
  public.payment_reconciliation_open(integer)
  from public, anon, authenticated;
grant execute on function
  public.payment_provider_event_ingest(text, text, text, jsonb),
  public.payment_refund_claim(integer, text, integer),
  public.payment_reconciliation_open(integer)
  to service_role;
