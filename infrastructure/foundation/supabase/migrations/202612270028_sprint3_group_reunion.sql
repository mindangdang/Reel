-- Sprint 3 S3-C Group retention & reunion backend
-- (forward-only, .001~.025 unmodified; .026 reserved for the
-- Codex payment/settlement/Worker stabilization lane and .027
-- for S3-B, so this package is .028 by allocation).
--
-- Canon: PP-OD-26-S1/S2/S3 + OD-B6 (registry section 0) and
-- p0-b/07-group-reunion.md. Confirmed policy implemented:
--   * Group retention: within 24h after the meeting ends all
--     four members must explicitly consent to retain; a
--     decline or non-response by the deadline dissolves the
--     Group. Meeting/settlement/report records are never
--     deleted by dissolution. Group lifecycle is independent
--     of Friendship; the contact-chat close policy (.025) is
--     untouched.
--   * Reunion: one retained-Group member proposes, all four
--     explicitly consent (meeting consent and waiver consent
--     recorded separately), then the existing reservation /
--     participant EXCLUDE / payment-obligation contracts are
--     reused. Unanimous waiver consent creates explicitly
--     'waived' obligations -- no provider_payment or refund
--     row is ever fabricated for a waived reunion.
--   * A reunion Meeting re-opens the retention vote at its
--     end (round identified by meeting_id, PP-C-23).
--
-- Fail-closed choices for genuinely undecided items (Owner
-- questions in the PR body; none is silently invented policy):
--   F1 Proposal consent deadline (canon: numeric value open):
--      min(proposed_at + 24h, starts_at - 15m), mirroring the
--      Sprint 1 consent caps. Consent-complete wait cap:
--      min(consent_completed_at + 24h, starts_at - 15m).
--   F2 Waiver abuse cap (open): no frequency cap is invented;
--      instead every waiver needs fresh unanimous explicit
--      waiver consent for that one reunion, a retained Group
--      (so a real attended meeting precedes it), and at most
--      one open proposal per proposer. A numeric cap remains
--      an Owner decision.
--   F3 Block/restriction (OD-B6 residual): any blocked pair
--      inside the Group dissolves it (lazily materialized on
--      the next Group RPC / worker run, because the block
--      writer is outside this package), invalidates open
--      proposals and releases a tentative reunion reservation;
--      confirmed meetings/records stand. Restricted accounts
--      cannot vote/propose/consent (meeting_require_sender);
--      leaving stays allowed. The block fact is never exposed:
--      dissolution reason is operator-side only, DTOs and
--      notices carry the result only.
--   F4 Proposal shape (open): starts/ends (>= 60 minutes,
--      >= 15 minutes lead at acquisition), region/anywhere via
--      the existing Plan region rule, 1..5 active catalog
--      activity codes, waiver flag. No venue, no free text.
--   F5 Retention eligibility (OD-B6 residual): the vote opens
--      at meeting end, but 'retained' additionally requires at
--      least one attended_at per team (p0-b/07 section 1, P0-D
--      P0-5); absentees still vote (all four must consent).
--      Attendance evidence can arrive after the end, so an
--      all-retain vote waits in retention_voting until the
--      deadline instead of dissolving early.
--   F6 Vote/consent changes: first explicit decision is final
--      (same decision replays idempotently). Consent to the
--      meeting without waiver consent on a waiver proposal
--      ends the proposal (p0-b/07 section 3.2: never silently
--      convert to a paid reunion).
--   F7 Leaving a retained Group dissolves it (p0-b/07 default
--     案); no 3-person reunion exists.
--
-- Anchor generalization (schema only, no payment/settlement/
-- Worker code rewritten): a reunion has no application, so
-- application_reservation / participant_reservation /
-- payment_obligation / meeting / settlement_case gain a
-- reunion_proposal_id alternative anchor with an XOR check.
-- Existing rows and writers are unaffected (application_id
-- stays set on every pre-.028 row). Known Codex-boundary gaps
-- this creates are listed in the PR body (application-keyed
-- payment intent/status/cancel and meeting_worker_run).
--
-- Group creation is lazy (group_ensure_for_meeting) plus a
-- backfill below, because meeting confirmation
-- (payment_maybe_confirm / meeting_ensure) is the Codex lane;
-- every Group RPC and group_worker_run materialize/refresh
-- state, so no user-visible path depends on the worker alone.

-- ---------------------------------------------------------------------
-- 1. Group / retention / reunion aggregates.
-- ---------------------------------------------------------------------
create table reel_private.meeting_group (
  id uuid primary key default gen_random_uuid(),
  origin_meeting_id uuid not null unique
    references reel_private.meeting(id),
  -- Current retention round (origin meeting first, then each
  -- confirmed reunion meeting). Votes bind to this meeting_id.
  retention_meeting_id uuid not null
    references reel_private.meeting(id),
  status text not null default 'formed' check (status in (
    'formed', 'retention_voting', 'retained', 'dissolved')),
  retention_deadline timestamptz,
  dissolved_at timestamptz,
  -- Operator-side only; never projected to members (result
  -- only, p0-b/07 section 2: decline/block facts stay hidden).
  dissolved_reason text check (dissolved_reason is null
    or dissolved_reason in (
      'retention_declined', 'retention_expired',
      'meeting_cancelled', 'meeting_not_held',
      'blocked', 'member_left')),
  revision bigint not null default 1 check (revision > 0),
  created_at timestamptz not null default clock_timestamp(),
  updated_at timestamptz not null default clock_timestamp(),
  check ((status = 'dissolved') = (dissolved_at is not null)),
  check ((status = 'dissolved') = (dissolved_reason is not null)),
  check (status <> 'retention_voting'
         or retention_deadline is not null)
);
create index meeting_group_worker_idx
  on reel_private.meeting_group(status, retention_deadline);

create table reel_private.meeting_group_member (
  group_id uuid not null
    references reel_private.meeting_group(id),
  account_id uuid not null
    references reel_private.user_account(id),
  team_id uuid not null references reel_private.team(id),
  left_at timestamptz,
  created_at timestamptz not null default clock_timestamp(),
  primary key (group_id, account_id)
);
create index meeting_group_member_account_idx
  on reel_private.meeting_group_member(account_id, group_id);

create table reel_private.group_retention_vote (
  group_id uuid not null
    references reel_private.meeting_group(id),
  meeting_id uuid not null references reel_private.meeting(id),
  account_id uuid not null
    references reel_private.user_account(id),
  decision text not null check (decision in ('retain', 'decline')),
  deadline timestamptz not null,
  decided_at timestamptz not null default clock_timestamp(),
  primary key (group_id, meeting_id, account_id)
);

create table reel_private.reunion_proposal (
  id uuid primary key default gen_random_uuid(),
  group_id uuid not null
    references reel_private.meeting_group(id),
  proposer_id uuid not null
    references reel_private.user_account(id),
  starts_at timestamptz not null,
  ends_at timestamptz not null,
  region_code text,
  anywhere boolean not null default false,
  activity_codes text[] not null,
  waiver_requested boolean not null default false,
  status text not null default 'proposed' check (status in (
    'proposed', 'consenting', 'consent_complete',
    'payment_pending', 'confirmed',
    'declined', 'expired', 'withdrawn', 'invalidated',
    'payment_failed')),
  consent_deadline timestamptz not null,
  consent_completed_at timestamptz,
  terms_digest text not null
    check (terms_digest ~ '^[0-9a-f]{64}$'),
  reservation_id uuid
    references reel_private.application_reservation(id),
  meeting_id uuid unique references reel_private.meeting(id),
  decided_at timestamptz,
  revision bigint not null default 1 check (revision > 0),
  created_at timestamptz not null default clock_timestamp(),
  updated_at timestamptz not null default clock_timestamp(),
  check (ends_at - starts_at >= interval '60 minutes'),
  check ((anywhere and region_code is null)
         or (not anywhere and region_code is not null)),
  check (cardinality(activity_codes) between 1 and 5),
  check ((status in ('declined', 'expired', 'withdrawn',
                     'invalidated', 'payment_failed'))
         = (decided_at is not null)),
  check (status <> 'confirmed' or meeting_id is not null)
);
create index reunion_proposal_group_idx
  on reel_private.reunion_proposal(group_id, status);
-- F2 abuse bound: one open proposal per proposer per Group.
create unique index reunion_proposal_open_proposer_key
  on reel_private.reunion_proposal(group_id, proposer_id)
  where status in ('proposed', 'consenting',
                   'consent_complete', 'payment_pending');

create table reel_private.reunion_consent (
  proposal_id uuid not null
    references reel_private.reunion_proposal(id),
  account_id uuid not null
    references reel_private.user_account(id),
  decision text not null check (decision in ('consent', 'decline')),
  consent_meeting boolean not null default false,
  consent_waiver boolean not null default false,
  decided_at timestamptz not null default clock_timestamp(),
  primary key (proposal_id, account_id),
  check (decision <> 'consent' or consent_meeting),
  check (decision <> 'decline'
         or (not consent_meeting and not consent_waiver))
);

alter table reel_private.meeting_group enable row level security;
alter table reel_private.meeting_group_member
  enable row level security;
alter table reel_private.group_retention_vote
  enable row level security;
alter table reel_private.reunion_proposal
  enable row level security;
alter table reel_private.reunion_consent enable row level security;

insert into reel_private.error_taxonomy values
  ('PT409', 'GROUP_RETENTION_CLOSED', 'STATE_CONFLICT', 409, false),
  ('PT409', 'REUNION_NOT_ELIGIBLE', 'STATE_CONFLICT', 409, false)
on conflict (sqlstate, message_code) do nothing;

-- ---------------------------------------------------------------------
-- 2. Anchor generalization: reunion alternative to application.
--    XOR checks keep every row anchored to exactly one
--    aggregate; the participant EXCLUDE constraint itself is
--    unchanged and now also guards reunion intervals.
-- ---------------------------------------------------------------------
alter table reel_private.application_reservation
  add column reunion_proposal_id uuid
    references reel_private.reunion_proposal(id),
  alter column application_id drop not null,
  alter column consent_generation drop not null,
  add constraint application_reservation_anchor_check
    check ((application_id is null)
           <> (reunion_proposal_id is null)),
  add constraint application_reservation_generation_check
    check ((application_id is not null)
           = (consent_generation is not null));
create unique index application_reservation_reunion_active_key
  on reel_private.application_reservation(reunion_proposal_id)
  where status in ('tentative', 'confirmed')
    and reunion_proposal_id is not null;

alter table reel_private.participant_reservation
  add column reunion_proposal_id uuid
    references reel_private.reunion_proposal(id),
  alter column application_id drop not null,
  add constraint participant_reservation_anchor_check
    check ((application_id is null)
           <> (reunion_proposal_id is null));

alter table reel_private.payment_obligation
  add column reunion_proposal_id uuid
    references reel_private.reunion_proposal(id),
  alter column application_id drop not null,
  add constraint payment_obligation_anchor_check
    check ((application_id is null)
           <> (reunion_proposal_id is null));
create index payment_obligation_reunion_idx
  on reel_private.payment_obligation(reunion_proposal_id, status)
  where reunion_proposal_id is not null;

alter table reel_private.meeting
  add column reunion_proposal_id uuid unique
    references reel_private.reunion_proposal(id),
  add column group_id uuid
    references reel_private.meeting_group(id),
  alter column application_id drop not null,
  add constraint meeting_anchor_check
    check ((application_id is null)
           <> (reunion_proposal_id is null));

-- settlement_open (.025) inserts application_id from the
-- meeting; a reunion meeting has none, so the column must
-- accept null for the existing writer to keep working
-- unchanged on reunion meetings (waived obligations are
-- skipped there; paid ones refund/hold as usual).
alter table reel_private.settlement_case
  alter column application_id drop not null;

-- ---------------------------------------------------------------------
-- 3. Shared helpers. Lock order: the four member guards
--    exclusive in account_id order (canonical, p0-b/03 7.1),
--    then the group row, then proposal/reservation/payment
--    rows, then receipt/outbox. Every writer below either
--    holds that set or documents that its caller does.
-- ---------------------------------------------------------------------
create function reel_private.group_member_ids(p_group uuid)
returns uuid[] language sql stable set search_path = '' as $$
  select coalesce(array_agg(account_id order by account_id),
                  '{}'::uuid[])
  from reel_private.meeting_group_member
  where group_id = p_group;
$$;

create function reel_private.group_any_pair_blocked(p_group uuid)
returns boolean language sql stable set search_path = '' as $$
  select exists (
    select 1
    from reel_private.meeting_group_member x
    join reel_private.meeting_group_member y
      on y.group_id = x.group_id
     and x.account_id < y.account_id
    where x.group_id = p_group
      and reel_private.formation_pair_blocked(
        x.account_id, y.account_id));
$$;

-- Outbox producer for S3-E. Payload is the existing outbox
-- shape only (event_type, aggregate_id, revision, recipient):
-- no chat/question body, no PII. Destination kinds 'group'
-- and 'reunion' are not yet in local_inbox's kind list, so
-- inbox_project fails closed (returns false) until S3-E wires
-- the inbox relation; the outbox event itself is durable.
-- Caller holds every recipient guard (formation_notify
-- re-entry is then a no-op share lock).
create function reel_private.group_notify(
  p_group reel_private.meeting_group, p_event_type text,
  p_kind text, p_destination uuid,
  p_revision bigint default null
) returns void language plpgsql volatile set search_path = '' as $$
declare v_recipient uuid;
begin
  foreach v_recipient in array
    reel_private.group_member_ids(p_group.id)
  loop
    perform reel_private.formation_notify(
      v_recipient, p_event_type, p_destination,
      coalesce(p_revision, p_group.revision),
      p_kind, p_destination);
  end loop;
end $$;

-- Create (or fetch) the Group for a meeting. Idempotent via
-- the origin_meeting_id unique key; members snapshot the
-- meeting participants (team side frozen, as in .025). A
-- reunion meeting already carries its group_id.
create function reel_private.group_ensure_for_meeting(
  p_meeting_id uuid
) returns reel_private.meeting_group
language plpgsql volatile set search_path = '' as $$
declare v_meeting reel_private.meeting%rowtype;
declare v_group reel_private.meeting_group%rowtype;
begin
  select * into v_meeting from reel_private.meeting
    where id = p_meeting_id;
  if not found then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  if v_meeting.group_id is not null then
    select * into v_group from reel_private.meeting_group
      where id = v_meeting.group_id;
    return v_group;
  end if;
  insert into reel_private.meeting_group(
      origin_meeting_id, retention_meeting_id, status)
    values (v_meeting.id, v_meeting.id, 'formed')
    on conflict (origin_meeting_id) do nothing
    returning * into v_group;
  if v_group.id is null then
    select * into v_group from reel_private.meeting_group
      where origin_meeting_id = v_meeting.id;
    return v_group;
  end if;
  insert into reel_private.meeting_group_member(
      group_id, account_id, team_id)
    select v_group.id, account_id, team_id
    from reel_private.meeting_participant
    where meeting_id = v_meeting.id
    on conflict (group_id, account_id) do nothing;
  return v_group;
end $$;

-- Backfill Groups for meetings confirmed before .028.
insert into reel_private.meeting_group(
    origin_meeting_id, retention_meeting_id, status)
select id, id, 'formed' from reel_private.meeting
where application_id is not null
on conflict (origin_meeting_id) do nothing;
insert into reel_private.meeting_group_member(
    group_id, account_id, team_id)
select g.id, mp.account_id, mp.team_id
from reel_private.meeting_group g
join reel_private.meeting_participant mp
  on mp.meeting_id = g.origin_meeting_id
on conflict (group_id, account_id) do nothing;
update reel_private.meeting m
  set group_id = g.id
from reel_private.meeting_group g
where g.origin_meeting_id = m.id and m.group_id is null;

-- Release a tentative reunion reservation and dispose its
-- obligations through the existing .024 disposition (due
-- expires, paid refunds in full, waived untouched). Caller
-- holds guards + group + proposal locks.
create function reel_private.reunion_release_reservation(
  p_proposal reel_private.reunion_proposal, p_reason text
) returns void language plpgsql volatile set search_path = '' as $$
declare v_reservation reel_private.application_reservation%rowtype;
declare v_now timestamptz := clock_timestamp();
declare v_status text :=
  case when p_reason = 'expired' then 'expired'
       else 'released' end;
begin
  if p_proposal.reservation_id is null then
    return;
  end if;
  select * into v_reservation
    from reel_private.application_reservation
    where id = p_proposal.reservation_id for update;
  if not found or v_reservation.status <> 'tentative' then
    return;
  end if;
  perform reel_private.payment_dispose_obligations(
    v_reservation, p_reason);
  update reel_private.participant_reservation
    set status = v_status, released_at = v_now,
        release_reason = p_reason, updated_at = v_now
    where application_reservation_id = v_reservation.id
      and status = 'tentative';
  update reel_private.application_reservation
    set status = v_status, released_at = v_now,
        release_reason = p_reason,
        revision = revision + 1, updated_at = v_now
    where id = v_reservation.id;
end $$;

-- Terminal proposal transition (result-only notice).
create function reel_private.reunion_terminate(
  p_group reel_private.meeting_group,
  p_proposal reel_private.reunion_proposal,
  p_status text, p_release_reason text
) returns reel_private.reunion_proposal
language plpgsql volatile set search_path = '' as $$
declare v_proposal reel_private.reunion_proposal%rowtype;
begin
  if p_release_reason is not null then
    perform reel_private.reunion_release_reservation(
      p_proposal, p_release_reason);
  end if;
  update reel_private.reunion_proposal
    set status = p_status, decided_at = clock_timestamp(),
        revision = revision + 1, updated_at = clock_timestamp()
    where id = p_proposal.id
    returning * into v_proposal;
  perform reel_private.group_notify(
    p_group, 'reunion.decided', 'reunion', v_proposal.id,
    v_proposal.revision);
  return v_proposal;
end $$;

-- Dissolve the Group: open proposals invalidate (tentative
-- reservations release), confirmed meetings and every
-- meeting/settlement/report record stand. Caller holds
-- guards + group lock. Idempotent.
create function reel_private.group_dissolve(
  p_group reel_private.meeting_group, p_reason text
) returns reel_private.meeting_group
language plpgsql volatile set search_path = '' as $$
declare v_group reel_private.meeting_group%rowtype;
declare v_proposal reel_private.reunion_proposal%rowtype;
begin
  if p_group.status = 'dissolved' then
    return p_group;
  end if;
  for v_proposal in
    select * from reel_private.reunion_proposal
    where group_id = p_group.id
      and status in ('proposed', 'consenting',
                     'consent_complete', 'payment_pending')
    order by created_at, id
    for update
  loop
    perform reel_private.reunion_terminate(
      p_group, v_proposal, 'invalidated', 'confirmation_blocked');
  end loop;
  update reel_private.meeting_group
    set status = 'dissolved', dissolved_at = clock_timestamp(),
        dissolved_reason = p_reason,
        revision = revision + 1, updated_at = clock_timestamp()
    where id = p_group.id
    returning * into v_group;
  perform reel_private.group_notify(
    v_group, 'group.dissolved', 'group', v_group.id);
  return v_group;
end $$;

-- F5 eligibility: at least one attended participant per team
-- in the round meeting.
create function reel_private.group_meeting_held(p_meeting uuid)
returns boolean language sql stable set search_path = '' as $$
  select count(distinct team_id) >= 2
  from reel_private.meeting_participant
  where meeting_id = p_meeting and attended_at is not null;
$$;

create function reel_private.group_all_retain(
  p_group uuid, p_meeting uuid
) returns boolean language sql stable set search_path = '' as $$
  select (select count(*) from reel_private.group_retention_vote
          where group_id = p_group and meeting_id = p_meeting
            and decision = 'retain') >= 4
     and not exists (
       select 1 from reel_private.group_retention_vote
       where group_id = p_group and meeting_id = p_meeting
         and decision = 'decline');
$$;

-- Confirm a reunion whose reservation + obligations are in
-- place (all waived, or all paid): promote the reservation
-- rows in place and create the Meeting projection with the
-- same chat window derivation as .025. The Group's retention
-- round moves to the new meeting; status stays 'retained'
-- until that meeting ends and the vote re-opens.
create function reel_private.reunion_confirm_meeting(
  p_group reel_private.meeting_group,
  p_proposal reel_private.reunion_proposal,
  p_reservation reel_private.application_reservation
) returns reel_private.reunion_proposal
language plpgsql volatile set search_path = '' as $$
declare v_now timestamptz := clock_timestamp();
declare v_meeting reel_private.meeting%rowtype;
declare v_proposal reel_private.reunion_proposal%rowtype;
declare v_group reel_private.meeting_group%rowtype;
begin
  update reel_private.application_reservation
    set status = 'confirmed', confirmed_at = v_now,
        revision = revision + 1, updated_at = v_now
    where id = p_reservation.id;
  update reel_private.participant_reservation
    set status = 'confirmed', updated_at = v_now
    where application_reservation_id = p_reservation.id
      and status = 'tentative';
  insert into reel_private.meeting(
      reunion_proposal_id, group_id,
      application_reservation_id, status,
      starts_at, ends_at, confirmed_at,
      chat_opens_at, chat_closes_at)
    values (
      p_proposal.id, p_group.id, p_reservation.id, 'confirmed',
      p_proposal.starts_at, p_proposal.ends_at, v_now,
      greatest(v_now,
               p_proposal.starts_at - interval '6 hours'),
      p_proposal.ends_at)
    returning * into v_meeting;
  insert into reel_private.meeting_participant(
      meeting_id, account_id, team_id)
    select v_meeting.id, account_id, team_id
    from reel_private.meeting_group_member
    where group_id = p_group.id
    on conflict (meeting_id, account_id) do nothing;
  insert into reel_private.meeting_question_quota(
      meeting_id, asker_id, used_count)
    select v_meeting.id, account_id, 0
    from reel_private.meeting_participant
    where meeting_id = v_meeting.id
    on conflict (meeting_id, asker_id) do nothing;
  update reel_private.reunion_proposal
    set status = 'confirmed', meeting_id = v_meeting.id,
        revision = revision + 1, updated_at = v_now
    where id = p_proposal.id
    returning * into v_proposal;
  update reel_private.meeting_group
    set retention_meeting_id = v_meeting.id,
        retention_deadline = null,
        revision = revision + 1, updated_at = v_now
    where id = p_group.id
    returning * into v_group;
  perform reel_private.group_notify(
    v_group, 'reunion.confirmed', 'reunion', v_proposal.id,
    v_proposal.revision);
  return v_proposal;
end $$;

-- Acquisition attempt for a consent_complete proposal.
-- Caller holds guards + group + proposal locks. A conflict,
-- eligibility loss or short lead time is a wait (status
-- stays consent_complete), never a user-visible error and
-- never discloses the conflicting counterpart (same posture
-- as .021 reservation_try_acquire). The participant EXCLUDE
-- constraint is the final backstop.
create function reel_private.reunion_try_acquire(
  p_group reel_private.meeting_group,
  p_proposal reel_private.reunion_proposal
) returns reel_private.reunion_proposal
language plpgsql volatile set search_path = '' as $$
declare v_now timestamptz := clock_timestamp();
declare v_reservation reel_private.application_reservation%rowtype;
declare v_proposal reel_private.reunion_proposal%rowtype;
declare v_member uuid;
declare v_members uuid[] :=
  reel_private.group_member_ids(p_group.id);
begin
  if p_proposal.status <> 'consent_complete'
     or p_group.status <> 'retained' then
    return p_proposal;
  end if;
  if p_proposal.starts_at - v_now < interval '15 minutes' then
    return p_proposal;
  end if;
  if reel_private.group_any_pair_blocked(p_group.id)
     or exists (select 1
       from reel_private.meeting_group_member
       where group_id = p_group.id and left_at is not null)
     or exists (select 1
       from reel_private.user_account u
       join reel_private.account_guard g
         on g.principal_id = u.id
       where u.id = any (v_members)
         and (u.account_state <> 'normal' or g.access_revoked))
  then
    return p_proposal;
  end if;
  if exists (select 1
      from reel_private.participant_reservation pr
      where pr.status in ('tentative', 'confirmed')
        and pr.account_id = any (v_members)
        and pr.during && tstzrange(
              p_proposal.starts_at, p_proposal.ends_at, '[)'))
  then
    return p_proposal;
  end if;
  begin
    insert into reel_private.application_reservation(
        reunion_proposal_id, status, starts_at, ends_at,
        acquired_at, payment_deadline)
      values (
        p_proposal.id, 'tentative',
        p_proposal.starts_at, p_proposal.ends_at, v_now,
        least(v_now + interval '1 hour', p_proposal.starts_at))
      returning * into v_reservation;
    foreach v_member in array v_members loop
      insert into reel_private.participant_reservation(
          application_reservation_id, reunion_proposal_id,
          account_id, starts_at, ends_at, status)
        values (
          v_reservation.id, p_proposal.id, v_member,
          p_proposal.starts_at, p_proposal.ends_at, 'tentative');
    end loop;
  exception when exclusion_violation or unique_violation then
    return p_proposal;
  end;
  -- Obligations: explicitly waived (no provider/refund row
  -- is ever created for them) or due under the existing
  -- 1-hour payment deadline (Sprint 1 Decision 4 shape).
  foreach v_member in array v_members loop
    insert into reel_private.payment_obligation(
        reunion_proposal_id, application_reservation_id,
        account_id, status, payment_deadline)
      values (
        p_proposal.id, v_reservation.id, v_member,
        case when p_proposal.waiver_requested
             then 'waived' else 'due' end,
        v_reservation.payment_deadline)
      on conflict (application_reservation_id, account_id)
        do nothing;
  end loop;
  update reel_private.reunion_proposal
    set reservation_id = v_reservation.id,
        revision = revision + 1, updated_at = v_now
    where id = p_proposal.id
    returning * into v_proposal;
  if p_proposal.waiver_requested then
    return reel_private.reunion_confirm_meeting(
      p_group, v_proposal, v_reservation);
  end if;
  update reel_private.reunion_proposal
    set status = 'payment_pending', updated_at = v_now
    where id = v_proposal.id
    returning * into v_proposal;
  perform reel_private.group_notify(
    p_group, 'reunion.payment_pending', 'reunion',
    v_proposal.id, v_proposal.revision);
  return v_proposal;
end $$;

-- All-paid confirmation for a payment_pending reunion. The
-- payment writers are application-keyed (Codex lane), so
-- confirmation is driven from here / group_worker_run once
-- every obligation reads paid or waived.
create function reel_private.reunion_maybe_confirm_paid(
  p_group reel_private.meeting_group,
  p_proposal reel_private.reunion_proposal
) returns reel_private.reunion_proposal
language plpgsql volatile set search_path = '' as $$
declare v_reservation reel_private.application_reservation%rowtype;
begin
  if p_proposal.status <> 'payment_pending'
     or p_proposal.reservation_id is null then
    return p_proposal;
  end if;
  select * into v_reservation
    from reel_private.application_reservation
    where id = p_proposal.reservation_id for update;
  if not found or v_reservation.status <> 'tentative' then
    return p_proposal;
  end if;
  if (select count(*) from reel_private.payment_obligation
      where application_reservation_id = v_reservation.id) <> 4
     or exists (select 1 from reel_private.payment_obligation
      where application_reservation_id = v_reservation.id
        and status not in ('paid', 'waived')) then
    return p_proposal;
  end if;
  if clock_timestamp() >= v_reservation.starts_at
     or reel_private.group_any_pair_blocked(p_group.id) then
    return p_proposal;
  end if;
  return reel_private.reunion_confirm_meeting(
    p_group, p_proposal, v_reservation);
end $$;

-- Materialize every time/block-driven transition for one
-- Group. Caller holds the member guards; this locks the
-- group row. Called by every Group RPC and the worker, so
-- deadlines never depend on a single driver.
create function reel_private.group_refresh(p_group_id uuid)
returns reel_private.meeting_group
language plpgsql volatile set search_path = '' as $$
declare v_group reel_private.meeting_group%rowtype;
declare v_meeting reel_private.meeting%rowtype;
declare v_proposal reel_private.reunion_proposal%rowtype;
declare v_now timestamptz := clock_timestamp();
begin
  select * into v_group from reel_private.meeting_group
    where id = p_group_id for update;
  if not found then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  if v_group.status = 'dissolved' then
    return v_group;
  end if;
  -- F3 block/leave cascade (lazy; block writer is outside
  -- this package). Result only is ever notified.
  if reel_private.group_any_pair_blocked(v_group.id) then
    return reel_private.group_dissolve(v_group, 'blocked');
  end if;
  if exists (select 1 from reel_private.meeting_group_member
             where group_id = v_group.id
               and left_at is not null) then
    return reel_private.group_dissolve(v_group, 'member_left');
  end if;
  select * into v_meeting from reel_private.meeting
    where id = v_group.retention_meeting_id;
  if v_group.status in ('formed', 'retained') then
    if v_meeting.status = 'cancelled' then
      return reel_private.group_dissolve(
        v_group, 'meeting_cancelled');
    end if;
    if v_now >= v_meeting.ends_at
       and not exists (select 1
         from reel_private.group_retention_vote v
         where v.group_id = v_group.id
           and v.meeting_id = v_group.retention_meeting_id) then
      -- OD-B6: vote deadline is meeting end + 24h. Opening
      -- (a round with votes already cast never re-opens;
      -- reunion confirmation points the round at a fresh
      -- meeting with no votes yet).
      -- is materialized here; F5 eligibility is judged at
      -- retention time, not at opening.
      update reel_private.meeting_group
        set status = 'retention_voting',
            retention_deadline =
              v_meeting.ends_at + interval '24 hours',
            revision = revision + 1, updated_at = v_now
        where id = v_group.id
        returning * into v_group;
      perform reel_private.group_notify(
        v_group, 'group.retention_opened', 'group', v_group.id);
    end if;
  end if;
  if v_group.status = 'retention_voting' then
    if reel_private.group_all_retain(
         v_group.id, v_group.retention_meeting_id)
       and reel_private.group_meeting_held(
             v_group.retention_meeting_id) then
      update reel_private.meeting_group
        set status = 'retained', retention_deadline = null,
            revision = revision + 1, updated_at = v_now
        where id = v_group.id
        returning * into v_group;
      perform reel_private.group_notify(
        v_group, 'group.retained', 'group', v_group.id);
    elsif v_now > v_group.retention_deadline then
      -- Non-response (or a held-meeting eligibility miss) by
      -- the deadline dissolves; no implicit retention.
      return reel_private.group_dissolve(
        v_group,
        case when reel_private.group_meeting_held(
                    v_group.retention_meeting_id)
             then 'retention_expired'
             else 'meeting_not_held' end);
    end if;
  end if;
  -- Proposal deadlines / progress.
  for v_proposal in
    select * from reel_private.reunion_proposal
    where group_id = v_group.id
      and status in ('proposed', 'consenting',
                     'consent_complete', 'payment_pending')
    order by created_at, id
    for update
  loop
    if v_proposal.status in ('proposed', 'consenting')
       and v_now > v_proposal.consent_deadline then
      perform reel_private.reunion_terminate(
        v_group, v_proposal, 'expired', null);
    elsif v_proposal.status = 'consent_complete' then
      if v_now > least(
           v_proposal.consent_completed_at
             + interval '24 hours',
           v_proposal.starts_at - interval '15 minutes') then
        perform reel_private.reunion_terminate(
          v_group, v_proposal, 'expired', null);
      else
        perform reel_private.reunion_try_acquire(
          v_group, v_proposal);
      end if;
    elsif v_proposal.status = 'payment_pending' then
      v_proposal := reel_private.reunion_maybe_confirm_paid(
        v_group, v_proposal);
      if v_proposal.status = 'payment_pending'
         and exists (select 1
           from reel_private.application_reservation r
           where r.id = v_proposal.reservation_id
             and r.status = 'tentative'
             and v_now > r.payment_deadline) then
        perform reel_private.reunion_terminate(
          v_group, v_proposal, 'payment_failed', 'expired');
      end if;
    end if;
  end loop;
  select * into v_group from reel_private.meeting_group
    where id = p_group_id;
  return v_group;
end $$;

-- Member-authorized group lock: existence hiding for
-- non-members (same PT404 as a missing group), guards first.
create function reel_private.group_lock(
  p_actor uuid, p_group_id uuid
) returns reel_private.meeting_group
language plpgsql volatile set search_path = '' as $$
declare v_members uuid[];
begin
  if not exists (select 1
      from reel_private.meeting_group_member
      where group_id = p_group_id and account_id = p_actor) then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  v_members := reel_private.group_member_ids(p_group_id);
  perform reel_private.formation_lock_guards(v_members, true);
  return reel_private.group_refresh(p_group_id);
end $$;

-- ---------------------------------------------------------------------
-- 4. DTOs. Opaque refs only (me/teammate/opponent_a/
--    opponent_b, same vocabulary as meeting_dto); no account
--    id, no decline/block fact, no dissolved_reason.
-- ---------------------------------------------------------------------
create function reel_private.group_member_ref(
  p_group uuid, p_viewer uuid, p_account uuid
) returns text language plpgsql stable set search_path = '' as $$
declare v_my_team uuid;
declare v_team_id uuid;
declare v_team reel_private.team%rowtype;
begin
  if p_account = p_viewer then return 'me'; end if;
  select team_id into v_my_team
  from reel_private.meeting_group_member
  where group_id = p_group and account_id = p_viewer;
  select team_id into v_team_id
  from reel_private.meeting_group_member
  where group_id = p_group and account_id = p_account;
  if v_team_id is null then return null; end if;
  if v_team_id = v_my_team then return 'teammate'; end if;
  select * into v_team from reel_private.team where id = v_team_id;
  return case when p_account = v_team.inviter
              then 'opponent_a' else 'opponent_b' end;
end $$;

create function reel_private.group_dto(
  p_group reel_private.meeting_group, p_viewer uuid
) returns jsonb language plpgsql stable set search_path = '' as $$
begin
  return jsonb_build_object(
    'groupId', p_group.id,
    'status', p_group.status,
    'originMeetingId', p_group.origin_meeting_id,
    'retentionMeetingId', p_group.retention_meeting_id,
    'retentionDeadline', p_group.retention_deadline,
    'myVote', (select v.decision
      from reel_private.group_retention_vote v
      where v.group_id = p_group.id
        and v.meeting_id = p_group.retention_meeting_id
        and v.account_id = p_viewer),
    'members', coalesce((
      select jsonb_agg(jsonb_build_object(
          'ref', reel_private.group_member_ref(
            p_group.id, p_viewer, m.account_id),
          'nickname', pr.nickname,
          'left', m.left_at is not null)
        order by m.team_id, m.account_id)
      from reel_private.meeting_group_member m
      left join reel_private.profile pr
        on pr.account_id = m.account_id
      where m.group_id = p_group.id), '[]'::jsonb),
    'revision', p_group.revision);
end $$;

create function reel_private.reunion_dto(
  p_proposal reel_private.reunion_proposal, p_viewer uuid
) returns jsonb language plpgsql stable set search_path = '' as $$
declare v_my reel_private.reunion_consent%rowtype;
declare v_obligation reel_private.payment_obligation%rowtype;
begin
  select * into v_my from reel_private.reunion_consent
    where proposal_id = p_proposal.id and account_id = p_viewer;
  select * into v_obligation
    from reel_private.payment_obligation
    where reunion_proposal_id = p_proposal.id
      and account_id = p_viewer
    order by created_at desc limit 1;
  return jsonb_build_object(
    'proposalId', p_proposal.id,
    'groupId', p_proposal.group_id,
    'status', p_proposal.status,
    'proposedByMe', p_proposal.proposer_id = p_viewer,
    'proposerRef', reel_private.group_member_ref(
      p_proposal.group_id, p_viewer, p_proposal.proposer_id),
    'startsAt', p_proposal.starts_at,
    'endsAt', p_proposal.ends_at,
    'regionCode', p_proposal.region_code,
    'anywhere', p_proposal.anywhere,
    'activityCodes', to_jsonb(p_proposal.activity_codes),
    'waiverRequested', p_proposal.waiver_requested,
    'consentDeadline', p_proposal.consent_deadline,
    'termsDigest', p_proposal.terms_digest,
    'myDecision', v_my.decision,
    'myConsentWaiver', coalesce(v_my.consent_waiver, false),
    'consentedCount', (select count(*)
      from reel_private.reunion_consent c
      where c.proposal_id = p_proposal.id
        and c.decision = 'consent'),
    'waiverConsentedCount', (select count(*)
      from reel_private.reunion_consent c
      where c.proposal_id = p_proposal.id
        and c.consent_waiver),
    'meetingId', p_proposal.meeting_id,
    'myObligation', case when v_obligation.id is null
      then null else jsonb_build_object(
        'status', v_obligation.status,
        'amountKrw', v_obligation.amount_krw,
        'paymentDeadline', v_obligation.payment_deadline)
      end,
    'revision', p_proposal.revision,
    'createdAt', p_proposal.created_at);
end $$;

create function reel_private.reunion_terms_digest(
  p_group uuid, p_starts_at timestamptz, p_ends_at timestamptz,
  p_region_code text, p_anywhere boolean,
  p_activity_codes text[], p_waiver_requested boolean
) returns text language sql immutable set search_path = '' as $$
  select encode(extensions.digest(convert_to(normalize(
    jsonb_build_array('reunion', p_group, p_starts_at, p_ends_at,
      p_region_code, p_anywhere, p_activity_codes,
      p_waiver_requested)::text, NFC), 'UTF8'), 'sha256'), 'hex');
$$;

-- ---------------------------------------------------------------------
-- 5. Public RPCs (authenticated, member-only).
-- ---------------------------------------------------------------------
create function public.group_list()
returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_group_id uuid;
declare v_rows jsonb := '[]'::jsonb;
declare v_group reel_private.meeting_group%rowtype;
begin
  v_actor := reel_private.formation_actor_account();
  for v_group_id in
    select group_id from reel_private.meeting_group_member
    where account_id = v_actor
    order by created_at, group_id
  loop
    v_group := reel_private.group_lock(v_actor, v_group_id);
    v_rows := v_rows || jsonb_build_array(
      reel_private.group_dto(v_group, v_actor));
  end loop;
  return jsonb_build_object('data',
    jsonb_build_object('groups', v_rows));
end $$;

create function public.group_get(p_group_id uuid)
returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_group reel_private.meeting_group%rowtype;
begin
  if p_group_id is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  v_group := reel_private.group_lock(v_actor, p_group_id);
  return jsonb_build_object('data',
    reel_private.group_dto(v_group, v_actor));
end $$;

-- Entry point from a meeting screen: resolve (and lazily
-- create) the Group for an application the actor took part in.
create function public.group_for_application(
  p_application_id uuid
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_meeting reel_private.meeting%rowtype;
declare v_group reel_private.meeting_group%rowtype;
begin
  if p_application_id is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  select m.* into v_meeting
  from reel_private.meeting m
  join reel_private.meeting_participant mp
    on mp.meeting_id = m.id and mp.account_id = v_actor
  where m.application_id = p_application_id;
  if not found then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  v_group := reel_private.group_ensure_for_meeting(v_meeting.id);
  v_group := reel_private.group_lock(v_actor, v_group.id);
  return jsonb_build_object('data',
    reel_private.group_dto(v_group, v_actor));
end $$;

-- PP-C-23 retention vote. First decision is final (F6); a
-- decline dissolves immediately with the result only
-- notified. Deadline instant is inclusive (OD-B6 boundary).
create function public.group_retention_vote(
  p_group_id uuid, p_meeting_id uuid, p_decision text,
  p_idempotency_key uuid
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_group reel_private.meeting_group%rowtype;
declare v_existing reel_private.group_retention_vote%rowtype;
declare v_canonical text;
declare v_replay jsonb;
begin
  if p_group_id is null or p_meeting_id is null
     or p_idempotency_key is null
     or p_decision is null
     or p_decision not in ('retain', 'decline') then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  v_group := reel_private.group_lock(v_actor, p_group_id);
  v_canonical := jsonb_build_array(
    'group_retention_vote', p_meeting_id, p_decision)::text;
  v_replay := reel_private.receipt_lookup(
    v_actor, 'group_retention_vote', p_group_id,
    p_idempotency_key, v_canonical);
  if v_replay is not null then return v_replay; end if;
  perform reel_private.meeting_require_sender(v_actor);
  if exists (select 1 from reel_private.meeting_group_member
             where group_id = p_group_id
               and account_id = v_actor
               and left_at is not null) then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  select * into v_existing
    from reel_private.group_retention_vote
    where group_id = p_group_id and meeting_id = p_meeting_id
      and account_id = v_actor;
  if found then
    if v_existing.decision <> p_decision then
      raise sqlstate 'PT409' using message = 'INVALID_STATE';
    end if;
    v_replay := jsonb_build_object('data',
      reel_private.group_dto(v_group, v_actor));
    perform reel_private.receipt_store(
      v_actor, 'group_retention_vote', p_group_id,
      p_idempotency_key, v_canonical, v_replay);
    return v_replay;
  end if;
  if v_group.status <> 'retention_voting'
     or v_group.retention_meeting_id <> p_meeting_id
     or clock_timestamp() > v_group.retention_deadline then
    raise sqlstate 'PT409'
      using message = 'GROUP_RETENTION_CLOSED';
  end if;
  insert into reel_private.group_retention_vote(
      group_id, meeting_id, account_id, decision, deadline)
    values (p_group_id, p_meeting_id, v_actor, p_decision,
            v_group.retention_deadline);
  update reel_private.meeting_group
    set revision = revision + 1, updated_at = clock_timestamp()
    where id = p_group_id
    returning * into v_group;
  perform reel_private.group_notify(
    v_group, 'group.retention_vote', 'group', v_group.id);
  if p_decision = 'decline' then
    v_group := reel_private.group_dissolve(
      v_group, 'retention_declined');
  else
    v_group := reel_private.group_refresh(p_group_id);
  end if;
  v_replay := jsonb_build_object('data',
    reel_private.group_dto(v_group, v_actor));
  perform reel_private.receipt_store(
    v_actor, 'group_retention_vote', p_group_id,
    p_idempotency_key, v_canonical, v_replay);
  return v_replay;
end $$;

-- F7: leaving dissolves the Group (records stand). Allowed
-- for restricted accounts; it is a protective exit.
create function public.group_leave(
  p_group_id uuid, p_idempotency_key uuid
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_group reel_private.meeting_group%rowtype;
declare v_canonical text;
declare v_replay jsonb;
begin
  if p_group_id is null or p_idempotency_key is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  v_group := reel_private.group_lock(v_actor, p_group_id);
  v_canonical := jsonb_build_array('group_leave')::text;
  v_replay := reel_private.receipt_lookup(
    v_actor, 'group_leave', p_group_id,
    p_idempotency_key, v_canonical);
  if v_replay is not null then return v_replay; end if;
  update reel_private.meeting_group_member
    set left_at = coalesce(left_at, clock_timestamp())
    where group_id = p_group_id and account_id = v_actor;
  v_group := reel_private.group_dissolve(v_group, 'member_left');
  v_replay := jsonb_build_object('data',
    reel_private.group_dto(v_group, v_actor));
  perform reel_private.receipt_store(
    v_actor, 'group_leave', p_group_id,
    p_idempotency_key, v_canonical, v_replay);
  return v_replay;
end $$;

-- PP-C-24 reunion propose. The proposer consent row is
-- recorded explicitly at proposal time (meeting consent, and
-- waiver consent iff waiver is requested).
create function public.reunion_propose(
  p_group_id uuid, p_starts_at timestamptz,
  p_ends_at timestamptz, p_region_code text,
  p_anywhere boolean, p_activity_codes text[],
  p_waiver_requested boolean, p_idempotency_key uuid
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_group reel_private.meeting_group%rowtype;
declare v_codes text[];
declare v_region text;
declare v_digest text;
declare v_deadline timestamptz;
declare v_proposal reel_private.reunion_proposal%rowtype;
declare v_canonical text;
declare v_replay jsonb;
declare v_now timestamptz := clock_timestamp();
begin
  if p_group_id is null or p_idempotency_key is null
     or p_starts_at is null or p_ends_at is null
     or p_anywhere is null or p_waiver_requested is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_codes := reel_private.plan_activity_canonical(
    p_activity_codes);
  v_region := reel_private.team_condition_region_canonical(
    p_region_code, p_anywhere);
  perform reel_private.plan_interval_assert(
    p_starts_at, p_ends_at);
  v_actor := reel_private.formation_actor_account();
  v_group := reel_private.group_lock(v_actor, p_group_id);
  v_digest := reel_private.reunion_terms_digest(
    p_group_id, p_starts_at, p_ends_at, v_region, p_anywhere,
    v_codes, p_waiver_requested);
  v_canonical := jsonb_build_array(
    'reunion_propose', v_digest)::text;
  v_replay := reel_private.receipt_lookup(
    v_actor, 'reunion_propose', p_group_id,
    p_idempotency_key, v_canonical);
  if v_replay is not null then return v_replay; end if;
  perform reel_private.meeting_require_sender(v_actor);
  perform reel_private.plan_activity_assert_catalog(v_codes);
  if v_group.status <> 'retained'
     or exists (select 1 from reel_private.meeting_group_member
       where group_id = p_group_id and account_id = v_actor
         and left_at is not null) then
    raise sqlstate 'PT409' using message = 'REUNION_NOT_ELIGIBLE';
  end if;
  -- F1 consent deadline; a proposal that cannot be consented
  -- to with the 15-minute acquisition lead intact is invalid.
  v_deadline := least(v_now + interval '24 hours',
                      p_starts_at - interval '15 minutes');
  if v_deadline <= v_now then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  begin
    insert into reel_private.reunion_proposal(
        group_id, proposer_id, starts_at, ends_at,
        region_code, anywhere, activity_codes,
        waiver_requested, status, consent_deadline,
        terms_digest)
      values (
        p_group_id, v_actor, p_starts_at, p_ends_at,
        v_region, p_anywhere, v_codes, p_waiver_requested,
        'proposed', v_deadline, v_digest)
      returning * into v_proposal;
  exception when unique_violation then
    raise sqlstate 'PT409' using message = 'REUNION_NOT_ELIGIBLE';
  end;
  insert into reel_private.reunion_consent(
      proposal_id, account_id, decision,
      consent_meeting, consent_waiver)
    values (v_proposal.id, v_actor, 'consent', true,
            p_waiver_requested);
  perform reel_private.group_notify(
    v_group, 'reunion.proposed', 'reunion', v_proposal.id,
    v_proposal.revision);
  v_replay := jsonb_build_object('data',
    reel_private.reunion_dto(v_proposal, v_actor));
  perform reel_private.receipt_store(
    v_actor, 'reunion_propose', p_group_id,
    p_idempotency_key, v_canonical, v_replay);
  return v_replay;
end $$;

create function public.reunion_list(p_group_id uuid)
returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_group reel_private.meeting_group%rowtype;
declare v_rows jsonb;
begin
  if p_group_id is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  v_group := reel_private.group_lock(v_actor, p_group_id);
  select coalesce(jsonb_agg(
      reel_private.reunion_dto(p, v_actor)
      order by p.created_at, p.id), '[]'::jsonb)
    into v_rows
  from reel_private.reunion_proposal p
  where p.group_id = p_group_id;
  return jsonb_build_object('data',
    jsonb_build_object('proposals', v_rows));
end $$;

-- Resolve a proposal to its group with member authorization.
create function reel_private.reunion_lock(
  p_actor uuid, p_proposal_id uuid,
  out o_group reel_private.meeting_group,
  out o_proposal reel_private.reunion_proposal
) language plpgsql volatile set search_path = '' as $$
declare v_group_id uuid;
begin
  select group_id into v_group_id
  from reel_private.reunion_proposal where id = p_proposal_id;
  if not found then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  o_group := reel_private.group_lock(p_actor, v_group_id);
  select * into o_proposal from reel_private.reunion_proposal
    where id = p_proposal_id for update;
end $$;

create function public.reunion_get(p_proposal_id uuid)
returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_locked record;
begin
  if p_proposal_id is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  select * into v_locked
    from reel_private.reunion_lock(v_actor, p_proposal_id);
  return jsonb_build_object('data',
    reel_private.reunion_dto(v_locked.o_proposal, v_actor));
end $$;

-- PP-C-24 consent. Terms digest binds the exact snapshot
-- (CAS); first decision is final (F6). All-consent moves to
-- consent_complete and attempts acquisition in the same TX.
create function public.reunion_consent_decide(
  p_proposal_id uuid, p_decision text,
  p_consent_waiver boolean, p_terms_digest text,
  p_idempotency_key uuid
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_locked record;
declare v_group reel_private.meeting_group%rowtype;
declare v_proposal reel_private.reunion_proposal%rowtype;
declare v_existing reel_private.reunion_consent%rowtype;
declare v_canonical text;
declare v_replay jsonb;
declare v_now timestamptz := clock_timestamp();
begin
  if p_proposal_id is null or p_idempotency_key is null
     or p_decision is null
     or p_decision not in ('consent', 'decline')
     or p_consent_waiver is null
     or p_terms_digest is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  select * into v_locked
    from reel_private.reunion_lock(v_actor, p_proposal_id);
  v_group := v_locked.o_group;
  v_proposal := v_locked.o_proposal;
  v_canonical := jsonb_build_array(
    'reunion_consent_decide', p_decision, p_consent_waiver,
    p_terms_digest)::text;
  v_replay := reel_private.receipt_lookup(
    v_actor, 'reunion_consent_decide', p_proposal_id,
    p_idempotency_key, v_canonical);
  if v_replay is not null then return v_replay; end if;
  perform reel_private.meeting_require_sender(v_actor);
  if exists (select 1 from reel_private.meeting_group_member
             where group_id = v_group.id
               and account_id = v_actor
               and left_at is not null) then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  if p_terms_digest <> v_proposal.terms_digest then
    raise sqlstate 'PT409' using message = 'TERMS_CHANGED';
  end if;
  select * into v_existing from reel_private.reunion_consent
    where proposal_id = p_proposal_id and account_id = v_actor;
  if found then
    if v_existing.decision <> p_decision
       or v_existing.consent_waiver <> p_consent_waiver then
      raise sqlstate 'PT409' using message = 'INVALID_STATE';
    end if;
    v_replay := jsonb_build_object('data',
      reel_private.reunion_dto(v_proposal, v_actor));
    perform reel_private.receipt_store(
      v_actor, 'reunion_consent_decide', p_proposal_id,
      p_idempotency_key, v_canonical, v_replay);
    return v_replay;
  end if;
  if v_proposal.status not in ('proposed', 'consenting')
     or v_now > v_proposal.consent_deadline
     or v_group.status <> 'retained' then
    raise sqlstate 'PT409' using message = 'REUNION_NOT_ELIGIBLE';
  end if;
  if not v_proposal.waiver_requested and p_consent_waiver then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  if p_decision = 'decline' then
    insert into reel_private.reunion_consent(
        proposal_id, account_id, decision)
      values (p_proposal_id, v_actor, 'decline');
    v_proposal := reel_private.reunion_terminate(
      v_group, v_proposal, 'declined', null);
  elsif v_proposal.waiver_requested and not p_consent_waiver then
    -- F6 / p0-b/07 3.2: meeting consent without waiver
    -- consent never converts to a paid reunion; the proposal
    -- ends and a new proposal is required.
    insert into reel_private.reunion_consent(
        proposal_id, account_id, decision,
        consent_meeting, consent_waiver)
      values (p_proposal_id, v_actor, 'consent', true, false);
    v_proposal := reel_private.reunion_terminate(
      v_group, v_proposal, 'declined', null);
  else
    insert into reel_private.reunion_consent(
        proposal_id, account_id, decision,
        consent_meeting, consent_waiver)
      values (p_proposal_id, v_actor, 'consent', true,
              p_consent_waiver);
    if (select count(*) from reel_private.reunion_consent
        where proposal_id = p_proposal_id
          and decision = 'consent'
          and consent_meeting
          and (not v_proposal.waiver_requested
               or consent_waiver)) >= 4 then
      update reel_private.reunion_proposal
        set status = 'consent_complete',
            consent_completed_at = v_now,
            revision = revision + 1, updated_at = v_now
        where id = p_proposal_id
        returning * into v_proposal;
      perform reel_private.group_notify(
        v_group, 'reunion.consent_complete', 'reunion',
        v_proposal.id, v_proposal.revision);
      v_proposal := reel_private.reunion_try_acquire(
        v_group, v_proposal);
    else
      update reel_private.reunion_proposal
        set status = 'consenting',
            revision = revision + 1, updated_at = v_now
        where id = p_proposal_id
        returning * into v_proposal;
      perform reel_private.group_notify(
        v_group, 'reunion.consent', 'reunion', v_proposal.id,
        v_proposal.revision);
    end if;
  end if;
  v_replay := jsonb_build_object('data',
    reel_private.reunion_dto(v_proposal, v_actor));
  perform reel_private.receipt_store(
    v_actor, 'reunion_consent_decide', p_proposal_id,
    p_idempotency_key, v_canonical, v_replay);
  return v_replay;
end $$;

create function public.reunion_withdraw(
  p_proposal_id uuid, p_idempotency_key uuid
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_locked record;
declare v_group reel_private.meeting_group%rowtype;
declare v_proposal reel_private.reunion_proposal%rowtype;
declare v_canonical text;
declare v_replay jsonb;
begin
  if p_proposal_id is null or p_idempotency_key is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  select * into v_locked
    from reel_private.reunion_lock(v_actor, p_proposal_id);
  v_group := v_locked.o_group;
  v_proposal := v_locked.o_proposal;
  v_canonical := jsonb_build_array('reunion_withdraw')::text;
  v_replay := reel_private.receipt_lookup(
    v_actor, 'reunion_withdraw', p_proposal_id,
    p_idempotency_key, v_canonical);
  if v_replay is not null then return v_replay; end if;
  if v_proposal.proposer_id <> v_actor then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  if v_proposal.status not in (
       'proposed', 'consenting', 'consent_complete',
       'payment_pending') then
    raise sqlstate 'PT409' using message = 'INVALID_STATE';
  end if;
  v_proposal := reel_private.reunion_terminate(
    v_group, v_proposal, 'withdrawn', 'confirmation_blocked');
  v_replay := jsonb_build_object('data',
    reel_private.reunion_dto(v_proposal, v_actor));
  perform reel_private.receipt_store(
    v_actor, 'reunion_withdraw', p_proposal_id,
    p_idempotency_key, v_canonical, v_replay);
  return v_replay;
end $$;

-- ---------------------------------------------------------------------
-- 6. Worker (service-role, idempotent): materialize Groups
--    for confirmed meetings, complete ended reunion meetings
--    (settlement via the existing .025 settlement_open;
--    waived obligations create no money rows there), then
--    refresh every non-dissolved Group (retention open/expire,
--    proposal expiry, consent_complete retry, all-paid
--    confirmation, payment-deadline failure).
--    NOTE (Codex boundary): meeting_worker_run (.025) is
--    application-keyed and must skip reunion meetings
--    (application_id is null); this worker completes them.
-- ---------------------------------------------------------------------
create function public.group_worker_run(p_limit integer)
returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_now timestamptz := clock_timestamp();
declare v_meeting_id uuid;
declare v_group_id uuid;
declare v_members uuid[];
declare v_meeting reel_private.meeting%rowtype;
declare v_ensured integer := 0;
declare v_completed integer := 0;
declare v_refreshed integer := 0;
begin
  if p_limit is null or p_limit < 1 or p_limit > 500 then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  for v_meeting_id in
    select m.id from reel_private.meeting m
    where m.application_id is not null
      and (m.ends_at <= v_now or m.status = 'cancelled')
      and not exists (select 1
        from reel_private.meeting_group g
        where g.origin_meeting_id = m.id)
    order by m.created_at, m.id
    limit p_limit
  loop
    perform reel_private.group_ensure_for_meeting(v_meeting_id);
    v_ensured := v_ensured + 1;
  end loop;
  for v_meeting_id in
    select id from reel_private.meeting
    where reunion_proposal_id is not null
      and status = 'confirmed' and ends_at <= v_now
    order by ends_at, id
    limit p_limit
  loop
    select group_id into v_group_id from reel_private.meeting
      where id = v_meeting_id;
    v_members := reel_private.group_member_ids(v_group_id);
    perform reel_private.formation_lock_guards(v_members, true);
    select * into v_meeting from reel_private.meeting
      where id = v_meeting_id for update;
    if v_meeting.status <> 'confirmed'
       or v_meeting.ends_at > clock_timestamp() then
      continue;
    end if;
    update reel_private.meeting
      set status = 'completed', revision = revision + 1,
          updated_at = clock_timestamp()
      where id = v_meeting_id
      returning * into v_meeting;
    update reel_private.meeting_question
      set status = 'expired'
      where meeting_id = v_meeting_id and status = 'sent';
    perform reel_private.settlement_open(v_meeting);
    v_completed := v_completed + 1;
  end loop;
  -- Only groups with a pending transition are candidates, so
  -- the limit is spent on work, not on idle retained groups.
  for v_group_id in
    select g.id from reel_private.meeting_group g
    where g.status <> 'dissolved'
      and (reel_private.group_any_pair_blocked(g.id)
        or exists (select 1
          from reel_private.meeting_group_member m
          where m.group_id = g.id and m.left_at is not null)
        or (g.status = 'retention_voting'
            and (g.retention_deadline < v_now
                 or reel_private.group_all_retain(
                      g.id, g.retention_meeting_id)))
        or (g.status in ('formed', 'retained')
            and exists (select 1 from reel_private.meeting mt
              where mt.id = g.retention_meeting_id
                and (mt.ends_at <= v_now
                     or mt.status = 'cancelled'))
            and not exists (select 1
              from reel_private.group_retention_vote v
              where v.group_id = g.id
                and v.meeting_id = g.retention_meeting_id))
        or exists (select 1
          from reel_private.reunion_proposal rp
          where rp.group_id = g.id
            and rp.status in ('consent_complete',
                              'payment_pending')
             or (rp.group_id = g.id
                 and rp.status in ('proposed', 'consenting')
                 and rp.consent_deadline < v_now)))
    order by g.created_at, g.id
    limit p_limit
  loop
    v_members := reel_private.group_member_ids(v_group_id);
    perform reel_private.formation_lock_guards(v_members, true);
    perform reel_private.group_refresh(v_group_id);
    v_refreshed := v_refreshed + 1;
  end loop;
  return jsonb_build_object('data', jsonb_build_object(
    'ensured', v_ensured, 'reunionCompleted', v_completed,
    'refreshed', v_refreshed));
end $$;

-- ---------------------------------------------------------------------
-- 7. Grants (same posture as .024/.025).
-- ---------------------------------------------------------------------
revoke all on all tables in schema reel_private
  from public, anon, authenticated, service_role;
revoke execute on all functions in schema reel_private
  from public, anon, authenticated, service_role;
revoke execute on function
  public.group_list(),
  public.group_get(uuid),
  public.group_for_application(uuid),
  public.group_retention_vote(uuid, uuid, text, uuid),
  public.group_leave(uuid, uuid),
  public.reunion_propose(uuid, timestamptz, timestamptz, text,
                         boolean, text[], boolean, uuid),
  public.reunion_list(uuid),
  public.reunion_get(uuid),
  public.reunion_consent_decide(uuid, text, boolean, text, uuid),
  public.reunion_withdraw(uuid, uuid)
  from public, anon, service_role;
grant execute on function
  public.group_list(),
  public.group_get(uuid),
  public.group_for_application(uuid),
  public.group_retention_vote(uuid, uuid, text, uuid),
  public.group_leave(uuid, uuid),
  public.reunion_propose(uuid, timestamptz, timestamptz, text,
                         boolean, text[], boolean, uuid),
  public.reunion_list(uuid),
  public.reunion_get(uuid),
  public.reunion_consent_decide(uuid, text, boolean, text, uuid),
  public.reunion_withdraw(uuid, uuid)
  to authenticated;
revoke execute on function public.group_worker_run(integer)
  from public, anon, authenticated;
grant execute on function public.group_worker_run(integer)
  to service_role;
