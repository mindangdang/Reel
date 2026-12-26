-- Sprint 2 S2-C/D Meeting Lifecycle (forward-only, .001~.024
-- unmodified). Stacked on S2-A payment foundation (.024, PR
-- #129). No real PG is selected, configured or called (P8
-- gate); the provider code stays 'fake' only and victim payout
-- stays fail-closed (no payout settlement_line kind exists).
--
-- Owner decisions approved 2026-12-26 (registry section 0.4,
-- Sprint 2 decisions 1-7) implemented here:
--   1 Delayed approval: provider approved_at <= payment
--     deadline is valid even when the webhook arrives late;
--     approved after the deadline (or after the application
--     terminated) is refunded in full and never revives
--     confirmation. Replaces the .024 held/reconciliation
--     disposition (late_approval_disposition_pending).
--   2 Personal cancellation cancels the whole Meeting; only
--     the cancelling person's obligation is held as the fault
--     candidate, everyone else refunds in full. Replaces the
--     .024 outside-window hold-everything disposition.
--   3 Attendance: check-in window starts_at-30m..starts_at+30m,
--     radius 200m, GPS accuracy worse than 100m is
--     inconclusive (never absence evidence). Venue: any
--     participant may set the first venue; a change needs
--     every participant's explicit re-consent. Raw GPS
--     coordinates are never stored.
--   4 Disputes: 48h from the provisional adjudication notice,
--     operator review within 7 days, non-response is never
--     consent. Attendees refund immediately at settlement;
--     the fault candidate stays held.
--   5 Questions: deleting a question does not restore quota,
--     answers cannot be edited, deleted bodies are tombstoned
--     (report evidence is preserved operator-side).
--   6 Group chat: readable for 7 days after close, deleted
--     after 90 days, report evidence preserved.
--   7 Victim compensation: settlement stays
--     held_external_review; the pre-decided distribution is an
--     equal split across the victim team, recorded on the
--     case only -- no payout line is created before legal/PG
--     review (PP-OD-05).
--
-- Confirmed policy inputs (registry section 0~0.3, P0-B
-- 04/05/06): questions only after confirmation, 3 per person
-- per Meeting to a specific opponent, 1 answer each, parties
-- only, daily-share is an answer kind (PP-OD-09/24-S1); group
-- chat opens 6h before start (or at confirmation when later)
-- and closes at the scheduled end (PP-OD-10); attendance is
-- GPS check-in + counterpart confirmation + operator dispute
-- review (PP-OD-19), only the at-fault absentee forfeits
-- (PP-OD-04); interest opens max(both attended_at)+30m and
-- closes ends_at+7d, recipient sees the sender immediately
-- (OD-B5, PP-OD-11-S2); after needs mutual interest plus an
-- explicit accept, then Friendship + direct chat, contact
-- exchange only on mutual consent (PP-OD-11-S3/20/20-S1).
--
-- The confirmed application remains the aggregate anchor;
-- reel_private.meeting is its lifecycle projection (venue,
-- chat window, attendance, settlement) created in the same
-- transaction as confirmation. Application status gains
-- 'completed' (meeting window ended, worker-materialized);
-- 'completed' is neither application_is_active nor terminal,
-- so cascades still cannot dissolve it and the DTO projects
-- it explicitly.

-- ---------------------------------------------------------------------
-- 1. Application lifecycle: 'completed'.
-- ---------------------------------------------------------------------
alter table reel_private.application
  drop constraint application_status_check,
  add constraint application_status_check check (status in (
    'applied', 'consenting', 'reconsent_required',
    'consent_complete', 'payment_pending', 'confirmed',
    'completed',
    'declined', 'withdrawn', 'expired', 'invalidated',
    'cancelled'));
-- decided_at stays null for confirmed/completed: completion is
-- not a consent decision.

-- ---------------------------------------------------------------------
-- 2. Widen .024 vocabularies for decisions 1/2/4/7 and the
--    safety-report meeting context. No existing value is
--    removed; historical rows keep their meaning.
-- ---------------------------------------------------------------------
alter table reel_private.payment_refund
  drop constraint payment_refund_reason_code_check,
  add constraint payment_refund_reason_code_check
    check (reason_code in (
      'payment_window_expired', 'reservation_released',
      'meeting_cancelled_full_refund', 'duplicate_approval',
      'confirmation_blocked',
      'late_approval', 'cancellation_refund',
      'attendance_refund'));
alter table reel_private.settlement_case
  drop constraint settlement_case_reason_code_check,
  add constraint settlement_case_reason_code_check
    check (reason_code in (
      'cancellation_fault_review', 'attendance_adjudication',
      'personal_cancellation')),
  add column fault_account_id uuid
    references reel_private.user_account(id),
  add column dispute_deadline_at timestamptz,
  add column review_deadline_at timestamptz,
  add column victim_distribution text
    check (victim_distribution is null
           or victim_distribution = 'equal_split_victim_team'),
  add column victim_team_id uuid references reel_private.team(id);
alter table reel_private.reconciliation_case
  drop constraint reconciliation_case_kind_check,
  add constraint reconciliation_case_kind_check check (kind in (
    'late_approval_disposition_pending', 'amount_mismatch',
    'unknown_approval', 'confirm_after_start_pending',
    'refund_unknown_escalation',
    'settlement_review_overdue'));
-- Report evidence context for meeting surfaces (decision 5/6):
-- the report row is the operator-side preservation anchor; a
-- tombstoned question/chat body referenced here is exempt
-- from purge until the report resolves.
alter table reel_private.safety_report
  add column context_application_id uuid
    references reel_private.application(id),
  add column context_kind text check (context_kind is null
    or context_kind in ('question', 'answer', 'chat_message',
                        'meeting')),
  add column context_ref_id uuid;

insert into reel_private.error_taxonomy values
  ('PT409', 'QUESTION_QUOTA_EXCEEDED', 'QUOTA_EXCEEDED', 409, false),
  ('PT409', 'ANSWER_ALREADY_EXISTS', 'STATE_CONFLICT', 409, false),
  ('PT409', 'CHAT_NOT_OPEN', 'STATE_CONFLICT', 409, true),
  ('PT409', 'CHECKIN_WINDOW_CLOSED', 'STATE_CONFLICT', 409, false),
  ('PT409', 'VENUE_CHANGE_CONSENT_REQUIRED', 'STATE_CONFLICT', 409, true),
  ('PT409', 'DISPUTE_WINDOW_CLOSED', 'STATE_CONFLICT', 409, false),
  ('PT409', 'INTEREST_NOT_OPEN', 'STATE_CONFLICT', 409, true),
  ('PT409', 'AFTER_NOT_ELIGIBLE', 'STATE_CONFLICT', 409, false)
on conflict (sqlstate, message_code) do nothing;

-- ---------------------------------------------------------------------
-- 3. Meeting aggregate + participants + venue.
--    starts_at/ends_at snapshot the confirmed reservation;
--    chat opens max(confirmed_at, starts_at-6h) and closes at
--    ends_at (PP-OD-10). Venue coordinates are participant-
--    only, used solely as the check-in reference point, and
--    cleared by the worker after settlement closes (P0-B 06
--    section 5); they are never a matching input.
-- ---------------------------------------------------------------------
create table reel_private.meeting (
  id uuid primary key default gen_random_uuid(),
  application_id uuid not null unique
    references reel_private.application(id),
  application_reservation_id uuid not null unique
    references reel_private.application_reservation(id),
  status text not null default 'confirmed' check (status in (
    'confirmed', 'completed', 'cancelled')),
  starts_at timestamptz not null,
  ends_at timestamptz not null,
  confirmed_at timestamptz not null,
  chat_opens_at timestamptz not null,
  chat_closes_at timestamptz not null,
  cancelled_at timestamptz,
  cancelled_by uuid references reel_private.user_account(id),
  cancellation_fault_account_id uuid
    references reel_private.user_account(id),
  revision bigint not null default 1 check (revision > 0),
  created_at timestamptz not null default clock_timestamp(),
  updated_at timestamptz not null default clock_timestamp(),
  check (ends_at > starts_at),
  check (chat_closes_at = ends_at),
  check ((status = 'cancelled') = (cancelled_at is not null))
);
create index meeting_worker_idx
  on reel_private.meeting(status, ends_at);

-- Participant snapshot at confirmation: team side is frozen so
-- later Team dissolution cannot rewrite who attended, asked,
-- or is owed a refund. attended_at is the provisional
-- attendance instant (P0-B 06 section 5), set once.
create table reel_private.meeting_participant (
  meeting_id uuid not null references reel_private.meeting(id),
  account_id uuid not null
    references reel_private.user_account(id),
  team_id uuid not null references reel_private.team(id),
  attended_at timestamptz,
  created_at timestamptz not null default clock_timestamp(),
  primary key (meeting_id, account_id)
);
create index meeting_participant_account_idx
  on reel_private.meeting_participant(account_id, meeting_id);

-- Venue versions: the first set is active immediately (any
-- participant, decision 3); a change is a pending version
-- that activates only when every participant explicitly
-- consents. Consent rows bind to the exact version.
create table reel_private.meeting_venue (
  id uuid primary key default gen_random_uuid(),
  meeting_id uuid not null references reel_private.meeting(id),
  version integer not null check (version > 0),
  label text not null check (char_length(label) between 1 and 200
    and label !~ '[\x00-\x08\x0b-\x1f\x7f-\x9f]'),
  latitude double precision not null
    check (latitude between -90 and 90),
  longitude double precision not null
    check (longitude between -180 and 180),
  proposed_by uuid not null
    references reel_private.user_account(id),
  status text not null check (status in (
    'active', 'pending_consent', 'superseded', 'rejected')),
  created_at timestamptz not null default clock_timestamp(),
  activated_at timestamptz,
  unique (meeting_id, version)
);
create unique index meeting_venue_active_key
  on reel_private.meeting_venue(meeting_id)
  where status = 'active';
create unique index meeting_venue_pending_key
  on reel_private.meeting_venue(meeting_id)
  where status = 'pending_consent';
create table reel_private.meeting_venue_consent (
  venue_id uuid not null references reel_private.meeting_venue(id),
  account_id uuid not null
    references reel_private.user_account(id),
  decision text not null check (decision in ('consent', 'reject')),
  decided_at timestamptz not null default clock_timestamp(),
  primary key (venue_id, account_id)
);

alter table reel_private.meeting enable row level security;
alter table reel_private.meeting_participant
  enable row level security;
alter table reel_private.meeting_venue enable row level security;
alter table reel_private.meeting_venue_consent
  enable row level security;

-- Create (or fetch) the meeting projection for a confirmed
-- reservation. Caller holds the application lock. Idempotent:
-- confirmation, cancellation and the backfill below all route
-- through here, so a meeting row can never duplicate.
create function reel_private.meeting_ensure(
  p_app reel_private.application,
  p_reservation reel_private.application_reservation
) returns reel_private.meeting
language plpgsql volatile set search_path = '' as $$
declare v_meeting reel_private.meeting%rowtype;
begin
  insert into reel_private.meeting(
      application_id, application_reservation_id, status,
      starts_at, ends_at, confirmed_at,
      chat_opens_at, chat_closes_at)
    values (
      p_app.id, p_reservation.id, 'confirmed',
      p_reservation.starts_at, p_reservation.ends_at,
      p_reservation.confirmed_at,
      greatest(p_reservation.confirmed_at,
               p_reservation.starts_at - interval '6 hours'),
      p_reservation.ends_at)
    on conflict (application_id) do nothing
    returning * into v_meeting;
  if v_meeting.id is null then
    select * into v_meeting from reel_private.meeting
      where application_id = p_app.id;
    return v_meeting;
  end if;
  insert into reel_private.meeting_participant(
      meeting_id, account_id, team_id)
    select v_meeting.id, m.account_id, m.team_id
    from (
      select t.id as team_id, t.inviter as account_id
        from reel_private.team t
        where t.id = p_app.applicant_team_id
      union all
      select t.id, t.accepter from reel_private.team t
        where t.id = p_app.applicant_team_id
      union all
      select t.id, t.inviter from reel_private.team t
        where t.id = p_app.target_team_id
      union all
      select t.id, t.accepter from reel_private.team t
        where t.id = p_app.target_team_id) m
    on conflict (meeting_id, account_id) do nothing;
  insert into reel_private.meeting_question_quota(
      meeting_id, asker_id, used_count)
    select v_meeting.id, account_id, 0
    from reel_private.meeting_participant
    where meeting_id = v_meeting.id
    on conflict (meeting_id, asker_id) do nothing;
  return v_meeting;
end $$;

-- Backfill meetings confirmed under .024 before this
-- migration, with the same chat window derivation.
insert into reel_private.meeting(
    application_id, application_reservation_id, status,
    starts_at, ends_at, confirmed_at,
    chat_opens_at, chat_closes_at)
select r.application_id, r.id, 'confirmed',
       r.starts_at, r.ends_at, r.confirmed_at,
       greatest(r.confirmed_at,
                r.starts_at - interval '6 hours'),
       r.ends_at
from reel_private.application_reservation r
join reel_private.application a on a.id = r.application_id
where r.status = 'confirmed' and a.status = 'confirmed'
on conflict (application_id) do nothing;
insert into reel_private.meeting_participant(
    meeting_id, account_id, team_id)
select m.id, x.account_id, x.team_id
from reel_private.meeting m
join reel_private.application a on a.id = m.application_id
join lateral (
  select t.id as team_id, t.inviter as account_id
    from reel_private.team t where t.id = a.applicant_team_id
  union all
  select t.id, t.accepter from reel_private.team t
    where t.id = a.applicant_team_id
  union all
  select t.id, t.inviter from reel_private.team t
    where t.id = a.target_team_id
  union all
  select t.id, t.accepter from reel_private.team t
    where t.id = a.target_team_id) x on true
on conflict (meeting_id, account_id) do nothing;

-- ---------------------------------------------------------------------
-- 4. Shared meeting guards. Lock order extends the canonical
--    set: application_lock (guards, Teams, Plans, application)
--    then meeting row, then surface rows in id order.
--    Existence hiding: a non-participant gets the same PT404
--    as a missing application (application_lock) or meeting.
-- ---------------------------------------------------------------------
create function reel_private.meeting_lock(
  p_actor uuid, p_application uuid
) returns reel_private.meeting
language plpgsql volatile set search_path = '' as $$
declare v_app reel_private.application%rowtype;
declare v_meeting reel_private.meeting%rowtype;
begin
  v_app := reel_private.application_lock(p_actor, p_application);
  select * into v_meeting from reel_private.meeting
    where application_id = v_app.id for update;
  if not found then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  return v_meeting;
end $$;

-- Restricted/revoked accounts cannot send on any meeting
-- surface (PP-OD-21); reads of own history stay available
-- unless a block applies. Block between any participant pair
-- closes group surfaces for everyone (P0-B 05 section 5:
-- no pair projection inside a broadcast room) and closes
-- pair surfaces between the blocked pair.
create function reel_private.meeting_require_sender(p_actor uuid)
returns void language plpgsql volatile set search_path = '' as $$
declare v_state text;
declare v_revoked boolean;
begin
  select u.account_state, g.access_revoked
    into v_state, v_revoked
  from reel_private.user_account u
  join reel_private.account_guard g on g.principal_id = u.id
  where u.id = p_actor;
  if not found or v_revoked then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  if v_state <> 'normal' then
    raise sqlstate 'PT403' using message = 'ACCOUNT_RESTRICTED';
  end if;
end $$;

create function reel_private.meeting_any_pair_blocked(
  p_meeting uuid
) returns boolean language sql stable set search_path = '' as $$
  select exists (
    select 1
    from reel_private.meeting_participant x
    join reel_private.meeting_participant y
      on y.meeting_id = x.meeting_id
     and x.account_id < y.account_id
    where x.meeting_id = p_meeting
      and reel_private.formation_pair_blocked(
        x.account_id, y.account_id));
$$;

-- Contact / external-inducement pattern gate (PP-OD-21).
-- Deterministic server-side check on every text surface:
-- phone-number shapes, URLs and messenger-id solicitation.
-- A match is a hard reject (VALIDATION_FAILED), never a
-- silent rewrite; the body is not stored.
create function reel_private.meeting_contact_blocked(p_body text)
returns boolean language sql immutable set search_path = '' as $$
  select p_body ~* '(https?://|www\.)'
      or p_body ~ '[0-9]{2,3}[-. ][0-9]{3,4}[-. ][0-9]{4}'
      or p_body ~ '(^|[^0-9])01[016789][0-9]{7,8}([^0-9]|$)'
      or p_body ~* '(카카오톡|카톡|인스타|instagram|텔레그램|telegram|라인\s*아이디|kakao|open\.kakao)';
$$;

create function reel_private.meeting_body_valid(p_body text)
returns boolean language sql immutable set search_path = '' as $$
  select p_body is not null
    and char_length(p_body) between 1 and 1000
    and p_body !~ '[\x00-\x08\x0b-\x1f\x7f-\x9f]';
$$;


-- ---------------------------------------------------------------------
-- 5. Questions (PP-OD-09, decision 5). Quota is a locked
--    counter row: used_count only ever increases, deleting a
--    question never restores it. One answer per question
--    (UNIQUE), answers are immutable (no update path exists),
--    daily-share is an answer kind with an opaque media
--    reference -- no feed, no separate share permission
--    (PP-OD-24-S1). Bodies tombstone on delete; the row and
--    its report linkage survive for operator review.
-- ---------------------------------------------------------------------
create table reel_private.meeting_question_quota (
  meeting_id uuid not null references reel_private.meeting(id),
  asker_id uuid not null references reel_private.user_account(id),
  used_count integer not null default 0
    check (used_count between 0 and 3),
  primary key (meeting_id, asker_id)
);
insert into reel_private.meeting_question_quota(
    meeting_id, asker_id, used_count)
select meeting_id, account_id, 0
from reel_private.meeting_participant
on conflict (meeting_id, asker_id) do nothing;

create table reel_private.meeting_question (
  id uuid primary key default gen_random_uuid(),
  meeting_id uuid not null references reel_private.meeting(id),
  asker_id uuid not null references reel_private.user_account(id),
  recipient_id uuid not null
    references reel_private.user_account(id),
  body text check (body is null
    or char_length(body) between 1 and 1000),
  status text not null default 'sent' check (status in (
    'sent', 'answered', 'expired', 'deleted')),
  idempotency_key uuid not null,
  created_at timestamptz not null default clock_timestamp(),
  deleted_at timestamptz,
  unique (asker_id, idempotency_key),
  check (asker_id <> recipient_id),
  check ((status = 'deleted') = (deleted_at is not null)),
  check (status <> 'deleted' or body is null)
);
create index meeting_question_pair_idx
  on reel_private.meeting_question(meeting_id, asker_id,
                                   recipient_id, created_at);
create table reel_private.meeting_answer (
  id uuid primary key default gen_random_uuid(),
  question_id uuid not null unique
    references reel_private.meeting_question(id),
  answerer_id uuid not null
    references reel_private.user_account(id),
  answer_kind text not null check (answer_kind in (
    'text', 'daily_share')),
  body text check (body is null
    or char_length(body) between 1 and 1000),
  media_ref text check (media_ref is null
    or char_length(media_ref) between 1 and 300),
  status text not null default 'sent' check (status in (
    'sent', 'deleted')),
  idempotency_key uuid not null,
  created_at timestamptz not null default clock_timestamp(),
  deleted_at timestamptz,
  unique (answerer_id, idempotency_key),
  check ((answer_kind = 'daily_share') = (media_ref is not null)),
  check (answer_kind <> 'text' or body is not null
         or status = 'deleted'),
  check ((status = 'deleted') = (deleted_at is not null)),
  check (status <> 'deleted'
         or (body is null and media_ref is null))
);
alter table reel_private.meeting_question_quota
  enable row level security;
alter table reel_private.meeting_question
  enable row level security;
alter table reel_private.meeting_answer
  enable row level security;

-- ---------------------------------------------------------------------
-- 6. Group chat (PP-OD-10, decision 6). One room per meeting;
--    the window lives on the meeting row and is re-judged on
--    server time inside the send transaction. Messages are
--    readable by participants until chat_closes_at + 7 days,
--    then only report-preserved rows survive; the worker
--    purges bodies at chat_closes_at + 90 days except rows
--    referenced by an unresolved report.
-- ---------------------------------------------------------------------
create table reel_private.meeting_chat_message (
  id uuid primary key default gen_random_uuid(),
  meeting_id uuid not null references reel_private.meeting(id),
  sender_id uuid not null references reel_private.user_account(id),
  body text check (body is null
    or char_length(body) between 1 and 1000),
  status text not null default 'sent' check (status in (
    'sent', 'deleted', 'purged')),
  idempotency_key uuid not null,
  created_at timestamptz not null default clock_timestamp(),
  deleted_at timestamptz,
  unique (sender_id, idempotency_key),
  check (status = 'sent' or body is null),
  check ((status = 'deleted') = (deleted_at is not null)
         or status = 'purged')
);
create index meeting_chat_message_idx
  on reel_private.meeting_chat_message(meeting_id, created_at, id);
alter table reel_private.meeting_chat_message
  enable row level security;

-- ---------------------------------------------------------------------
-- 7. Attendance evidence + adjudication (PP-OD-19, decision
--    3/4). Evidence rows store the verdict inputs only:
--    result, accuracy, distance bucket, instant. Raw GPS
--    coordinates are never accepted into a table -- the
--    check-in RPC computes distance in-transaction and
--    discards the coordinates. Adjudication is versioned;
--    corrections append a new version, never rewrite.
-- ---------------------------------------------------------------------
create table reel_private.attendance_evidence (
  id uuid primary key default gen_random_uuid(),
  meeting_id uuid not null references reel_private.meeting(id),
  account_id uuid not null
    references reel_private.user_account(id),
  kind text not null check (kind in (
    'gps_checkin', 'counterpart_confirmation', 'self_report')),
  reporter_id uuid not null
    references reel_private.user_account(id),
  result text not null check (result in (
    'within_radius', 'outside_radius', 'inconclusive',
    'attended', 'absent')),
  accuracy_m integer check (accuracy_m is null
    or accuracy_m between 0 and 100000),
  distance_bucket text check (distance_bucket is null
    or distance_bucket in ('within_200m', 'over_200m',
                           'unknown')),
  idempotency_key uuid not null,
  created_at timestamptz not null default clock_timestamp(),
  unique (reporter_id, idempotency_key),
  check (kind <> 'gps_checkin' or reporter_id = account_id),
  check (kind <> 'counterpart_confirmation'
         or reporter_id <> account_id)
);
create index attendance_evidence_idx
  on reel_private.attendance_evidence(meeting_id, account_id,
                                      created_at);
create table reel_private.attendance_adjudication (
  id uuid primary key default gen_random_uuid(),
  meeting_id uuid not null references reel_private.meeting(id),
  account_id uuid not null
    references reel_private.user_account(id),
  version integer not null check (version > 0),
  status text not null check (status in (
    'pending', 'attended', 'absent_excused', 'absent_fault',
    'disputed')),
  basis text not null check (basis in (
    'gps_and_counterpart', 'gps_only', 'counterpart_only',
    'no_evidence', 'counterpart_absent', 'dispute',
    'operator_review', 'personal_cancellation')),
  provisional boolean not null default true,
  notified_at timestamptz,
  created_at timestamptz not null default clock_timestamp(),
  unique (meeting_id, account_id, version)
);
create index attendance_adjudication_idx
  on reel_private.attendance_adjudication(meeting_id, account_id,
                                          version desc);
alter table reel_private.attendance_evidence
  enable row level security;
alter table reel_private.attendance_adjudication
  enable row level security;

-- Provisional adjudication from current evidence (P0-B 06
-- section 2.3). GPS alone never forfeits: absent_fault is
-- only ever written by operator review or by the personal-
-- cancellation record (decision 2). Caller holds the meeting
-- lock. Returns the latest adjudication row, appending a new
-- version only when the verdict actually changes.
create function reel_private.attendance_adjudicate(
  p_meeting reel_private.meeting, p_account uuid
) returns reel_private.attendance_adjudication
language plpgsql volatile set search_path = '' as $$
declare v_latest reel_private.attendance_adjudication%rowtype;
declare v_gps boolean;
declare v_confirm_attended boolean;
declare v_confirm_absent boolean;
declare v_status text;
declare v_basis text;
declare v_has_latest boolean;
declare v_now timestamptz := clock_timestamp();
begin
  select * into v_latest
  from reel_private.attendance_adjudication
  where meeting_id = p_meeting.id and account_id = p_account
  order by version desc limit 1 for update;
  v_has_latest := found;
  if v_has_latest and not v_latest.provisional then
    return v_latest;
  end if;
  select
    exists (select 1 from reel_private.attendance_evidence e
      where e.meeting_id = p_meeting.id
        and e.account_id = p_account
        and e.kind = 'gps_checkin'
        and e.result = 'within_radius'),
    exists (select 1 from reel_private.attendance_evidence e
      where e.meeting_id = p_meeting.id
        and e.account_id = p_account
        and e.kind = 'counterpart_confirmation'
        and e.result = 'attended'),
    exists (select 1 from reel_private.attendance_evidence e
      where e.meeting_id = p_meeting.id
        and e.account_id = p_account
        and e.kind = 'counterpart_confirmation'
        and e.result = 'absent')
    into v_gps, v_confirm_attended, v_confirm_absent;
  if v_gps and v_confirm_attended then
    v_status := 'attended'; v_basis := 'gps_and_counterpart';
  elsif v_gps and not v_confirm_absent then
    v_status := 'attended'; v_basis := 'gps_only';
  elsif v_confirm_attended and not v_confirm_absent then
    v_status := 'attended'; v_basis := 'counterpart_only';
  elsif v_confirm_absent and (v_gps or v_confirm_attended) then
    v_status := 'disputed'; v_basis := 'dispute';
  elsif v_confirm_absent then
    v_status := 'pending'; v_basis := 'counterpart_absent';
  else
    v_status := 'pending'; v_basis := 'no_evidence';
  end if;
  if v_status = 'attended' then
    update reel_private.meeting_participant
      set attended_at = coalesce(attended_at, v_now)
    where meeting_id = p_meeting.id and account_id = p_account;
  end if;
  if v_has_latest and v_latest.status = v_status
     and v_latest.basis = v_basis then
    return v_latest;
  end if;
  insert into reel_private.attendance_adjudication(
      meeting_id, account_id, version, status, basis,
      provisional, notified_at)
    values (
      p_meeting.id, p_account,
      coalesce(v_latest.version, 0) + 1, v_status, v_basis,
      true, v_now)
    returning * into v_latest;
  return v_latest;
end $$;

-- ---------------------------------------------------------------------
-- 8. Interest / after / friendship (PP-OD-11/20, OD-B5).
--    Interest rows are pair-private; the recipient sees the
--    sender immediately, nobody else sees existence. After
--    requires mutual interest and an explicit accept; accept
--    creates friendship + direct chat atomically. Contact
--    exchange reveals nothing until both consent rows exist,
--    and the contact value itself is never stored here --
--    consent state only (the value exchange surface is a
--    later slice; storing raw contact data now would exceed
--    the decided policy).
-- ---------------------------------------------------------------------
create table reel_private.meeting_interest (
  id uuid primary key default gen_random_uuid(),
  meeting_id uuid not null references reel_private.meeting(id),
  sender_id uuid not null references reel_private.user_account(id),
  recipient_id uuid not null
    references reel_private.user_account(id),
  status text not null default 'sent' check (status in (
    'sent', 'withdrawn', 'invalidated')),
  idempotency_key uuid not null,
  created_at timestamptz not null default clock_timestamp(),
  withdrawn_at timestamptz,
  unique (meeting_id, sender_id, recipient_id),
  unique (sender_id, idempotency_key),
  check (sender_id <> recipient_id)
);
create table reel_private.after_request (
  id uuid primary key default gen_random_uuid(),
  meeting_id uuid not null references reel_private.meeting(id),
  requester_id uuid not null
    references reel_private.user_account(id),
  recipient_id uuid not null
    references reel_private.user_account(id),
  status text not null default 'requested' check (status in (
    'requested', 'accepted', 'declined', 'withdrawn',
    'expired')),
  idempotency_key uuid not null,
  expires_at timestamptz not null,
  created_at timestamptz not null default clock_timestamp(),
  decided_at timestamptz,
  unique (meeting_id, requester_id, recipient_id),
  unique (requester_id, idempotency_key),
  check (requester_id <> recipient_id),
  check ((status in ('accepted', 'declined', 'withdrawn',
                      'expired'))
         = (decided_at is not null))
);
create table reel_private.friendship (
  id uuid primary key default gen_random_uuid(),
  account_low uuid not null references reel_private.user_account(id),
  account_high uuid not null
    references reel_private.user_account(id),
  source_meeting_id uuid not null
    references reel_private.meeting(id),
  status text not null default 'active' check (status in (
    'active', 'ended')),
  created_at timestamptz not null default clock_timestamp(),
  ended_at timestamptz,
  ended_by uuid references reel_private.user_account(id),
  unique (account_low, account_high),
  check (account_low < account_high),
  check ((status = 'ended') = (ended_at is not null))
);
create table reel_private.direct_chat_message (
  id uuid primary key default gen_random_uuid(),
  friendship_id uuid not null
    references reel_private.friendship(id),
  sender_id uuid not null references reel_private.user_account(id),
  body text check (body is null
    or char_length(body) between 1 and 1000),
  status text not null default 'sent' check (status in (
    'sent', 'deleted')),
  idempotency_key uuid not null,
  created_at timestamptz not null default clock_timestamp(),
  unique (sender_id, idempotency_key),
  check (status = 'sent' or body is null)
);
create index direct_chat_message_idx
  on reel_private.direct_chat_message(friendship_id,
                                      created_at, id);
create table reel_private.contact_exchange_consent (
  friendship_id uuid not null
    references reel_private.friendship(id),
  account_id uuid not null
    references reel_private.user_account(id),
  consented_at timestamptz not null default clock_timestamp(),
  primary key (friendship_id, account_id)
);
alter table reel_private.meeting_interest
  enable row level security;
alter table reel_private.after_request enable row level security;
alter table reel_private.friendship enable row level security;
alter table reel_private.direct_chat_message
  enable row level security;
alter table reel_private.contact_exchange_consent
  enable row level security;


-- ---------------------------------------------------------------------
-- 8b. Replaced .024/.020 functions (decisions 1/2,
--     completed projection, safety relation).
-- ---------------------------------------------------------------------
-- Confirmation now also creates the meeting lifecycle
-- projection in the same transaction (.024 body otherwise).
create or replace function reel_private.payment_maybe_confirm(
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
  perform reel_private.meeting_ensure(v_app, v_reservation);
  perform reel_private.application_notify(
    v_app, 'meeting.confirmed',
    reel_private.application_parties(v_app), 'meeting');
  return 'confirmed';
end $$;

-- Cancellation: decision 2 replaces the .024 outside-window
-- hold-everything disposition (.024 body otherwise).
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
          victim_distribution)
        values (
          v_app.id, v_reservation.id, 'held_external_review',
          'personal_cancellation', v_actor,
          v_now + interval '7 days',
          'equal_split_victim_team')
        on conflict (application_reservation_id) do update set
          fault_account_id = excluded.fault_account_id,
          review_deadline_at = excluded.review_deadline_at,
          victim_distribution = excluded.victim_distribution,
          updated_at = v_now;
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

-- Provider ingest: decision 1 replaces the .024 delayed-
-- approval held disposition (.024 body otherwise).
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
          update reel_private.payment_intent set
            status = 'succeeded', provider_ref = v_ref,
            updated_at = clock_timestamp()
          where id = v_intent.id
            and status in ('created', 'processing', 'unknown');
          v_result := 'late_approval_refund_created';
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

-- DTO: 'completed' projects like 'confirmed' (.024 body
-- otherwise).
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
  if v_app.status in ('confirmed', 'completed') then
    v_status := v_app.status;
    v_projection := v_app.status;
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
  if v_app.status in ('payment_pending', 'confirmed',
                      'completed') then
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

-- Inbox relation: completed meetings keep their notice
-- (.024 body otherwise).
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
     and v_app.status not in ('confirmed', 'completed') then
    return false;
  end if;
  return (reel_private.application_is_active(v_app.status)
          or v_app.status in ('confirmed', 'completed'))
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

-- Safety: a confirmed/completed meeting counterpart stays
-- block-authorized (.020 body otherwise).
create or replace function reel_private.safety_block_authorized(
  p_actor uuid, p_target uuid
) returns boolean language sql stable set search_path = '' as $$
  select p_actor is not null and p_target is not null
    and p_actor <> p_target
    and (
      exists (
        select 1 from reel_private.team t
        where t.state = 'active'
          and t.account_low = least(p_actor, p_target)
          and t.account_high = greatest(p_actor, p_target))
      or exists (
        select 1 from reel_private.formation_block b
        where b.blocker = p_actor and b.blocked = p_target)
      or exists (
        select 1 from reel_private.application a
        join reel_private.team at on at.id = a.applicant_team_id
        join reel_private.team tt on tt.id = a.target_team_id
        where (reel_private.application_is_active(a.status)
               or a.status in ('confirmed', 'completed'))
          and ((p_actor in (at.inviter, at.accepter)
                and p_target in (tt.inviter, tt.accepter))
            or (p_actor in (tt.inviter, tt.accepter)
                and p_target in (at.inviter, at.accepter))))
    );
$$;

create or replace function reel_private.safety_context_authorized(
  p_actor uuid, p_target uuid, p_context_kind text, p_context_id uuid
) returns boolean language plpgsql stable set search_path = '' as $$
declare v_app reel_private.application%rowtype;
begin
  if p_actor is null or p_target is null or p_actor = p_target then
    return false;
  end if;
  if p_context_kind = 'team' then
    return reel_private.safety_block_authorized(p_actor, p_target);
  end if;
  if p_context_kind = 'application' and p_context_id is not null then
    select * into v_app from reel_private.application
      where id = p_context_id;
    if not found
       or not reel_private.application_is_active(v_app.status) then
      return false;
    end if;
    return reel_private.application_viewer_team(v_app, p_actor)
             is not null
      and reel_private.application_viewer_team(v_app, p_target)
             is not null
      and reel_private.application_viewer_team(v_app, p_actor)
            <> reel_private.application_viewer_team(v_app, p_target);
  end if;
  return false;
end $$;

create or replace function reel_private.safety_context_authorized(
  p_actor uuid, p_target uuid, p_context_kind text, p_context_id uuid
) returns boolean language plpgsql stable set search_path = '' as $$
declare v_app reel_private.application%rowtype;
begin
  if p_actor is null or p_target is null or p_actor = p_target then
    return false;
  end if;
  if p_context_kind = 'team' then
    return reel_private.safety_block_authorized(p_actor, p_target);
  end if;
  if p_context_kind = 'application' and p_context_id is not null then
    select * into v_app from reel_private.application
      where id = p_context_id;
    if not found
       or not (reel_private.application_is_active(v_app.status)
               or v_app.status in ('confirmed', 'completed')) then
      return false;
    end if;
    return reel_private.application_viewer_team(v_app, p_actor)
             is not null
      and reel_private.application_viewer_team(v_app, p_target)
             is not null
      and reel_private.application_viewer_team(v_app, p_actor)
            <> reel_private.application_viewer_team(v_app, p_target);
  end if;
  return false;
end $$;


-- ---------------------------------------------------------------------
-- 9. Participant slot refs. Account ids of opponents never
--    leave the server (application DTO precedent): surfaces
--    address opponents by slot 'a'/'b' (inviter/accepter of
--    the opponent team) and project sender refs relative to
--    the viewer.
-- ---------------------------------------------------------------------
create function reel_private.meeting_opponent_slot_account(
  p_meeting reel_private.meeting, p_viewer uuid, p_slot text
) returns uuid language plpgsql stable set search_path = '' as $$
declare v_my_team uuid;
declare v_opp_team uuid;
declare v_team reel_private.team%rowtype;
begin
  if p_slot is null or p_slot not in ('a', 'b') then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  select team_id into v_my_team
  from reel_private.meeting_participant
  where meeting_id = p_meeting.id and account_id = p_viewer;
  if not found then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  select distinct team_id into v_opp_team
  from reel_private.meeting_participant
  where meeting_id = p_meeting.id and team_id <> v_my_team;
  select * into v_team from reel_private.team where id = v_opp_team;
  return case p_slot when 'a' then v_team.inviter
                     else v_team.accepter end;
end $$;

create function reel_private.meeting_ref(
  p_meeting reel_private.meeting, p_viewer uuid, p_account uuid
) returns text language plpgsql stable set search_path = '' as $$
declare v_my_team uuid;
declare v_team_id uuid;
declare v_team reel_private.team%rowtype;
begin
  if p_account = p_viewer then return 'me'; end if;
  select team_id into v_my_team
  from reel_private.meeting_participant
  where meeting_id = p_meeting.id and account_id = p_viewer;
  select team_id into v_team_id
  from reel_private.meeting_participant
  where meeting_id = p_meeting.id and account_id = p_account;
  if v_team_id is null then return null; end if;
  if v_team_id = v_my_team then return 'teammate'; end if;
  select * into v_team from reel_private.team where id = v_team_id;
  return case when p_account = v_team.inviter
              then 'opponent_a' else 'opponent_b' end;
end $$;

create function reel_private.meeting_dto(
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

create function public.meeting_status(p_application_id uuid)
returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_meeting reel_private.meeting%rowtype;
begin
  if p_application_id is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  v_meeting := reel_private.meeting_lock(v_actor, p_application_id);
  return jsonb_build_object(
    'data', reel_private.meeting_dto(v_meeting, v_actor));
end $$;

-- Venue set/change (decision 3): first venue by any
-- participant activates immediately; a change opens a
-- pending version and only activates on unanimous explicit
-- consent (meeting_venue_decide). A rejected change leaves
-- the active venue untouched. Venue locks after start.
create function public.meeting_venue_set(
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
  v_canonical := jsonb_build_array('meeting_venue_set',
    p_label, p_latitude, p_longitude)::text;
  v_replay := reel_private.receipt_lookup(
    v_actor, 'meeting_venue_set', p_application_id,
    p_idempotency_key, v_canonical);
  if v_replay is not null then return v_replay; end if;
  perform reel_private.meeting_require_sender(v_actor);
  if v_meeting.status <> 'confirmed'
     or clock_timestamp() >= v_meeting.starts_at then
    raise sqlstate 'PT409' using message = 'INVALID_STATE';
  end if;
  if reel_private.meeting_any_pair_blocked(v_meeting.id) then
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

create function public.meeting_venue_decide(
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
  v_canonical := jsonb_build_array('meeting_venue_decide',
    p_venue_id, p_decision)::text;
  v_replay := reel_private.receipt_lookup(
    v_actor, 'meeting_venue_decide', p_application_id,
    p_idempotency_key, v_canonical);
  if v_replay is not null then return v_replay; end if;
  perform reel_private.meeting_require_sender(v_actor);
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

-- ---------------------------------------------------------------------
-- 10. Question / answer RPCs. Send window: confirmed until
--     the scheduled end (P0-B 05 section 2.3: end/cancel
--     blocks new sends, existing parties keep reading while
--     not blocked). Quota decrements under the quota row
--     lock in the same transaction as the insert.
-- ---------------------------------------------------------------------
create function reel_private.meeting_question_dto(
  p_question reel_private.meeting_question, p_viewer uuid,
  p_meeting reel_private.meeting
) returns jsonb language plpgsql stable set search_path = '' as $$
declare v_answer reel_private.meeting_answer%rowtype;
begin
  select * into v_answer from reel_private.meeting_answer
    where question_id = p_question.id;
  return jsonb_build_object(
    'questionId', p_question.id,
    'askerRef', reel_private.meeting_ref(
      p_meeting, p_viewer, p_question.asker_id),
    'recipientRef', reel_private.meeting_ref(
      p_meeting, p_viewer, p_question.recipient_id),
    'body', p_question.body,
    'status', p_question.status,
    'createdAt', p_question.created_at,
    'answer', case when v_answer.id is null then null
      else jsonb_build_object(
        'answerId', v_answer.id,
        'answerKind', v_answer.answer_kind,
        'body', v_answer.body,
        'mediaRef', v_answer.media_ref,
        'status', v_answer.status,
        'createdAt', v_answer.created_at) end);
end $$;

create function public.meeting_question_send(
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
  v_recipient := reel_private.meeting_opponent_slot_account(
    v_meeting, v_actor, p_recipient_slot);
  v_canonical := jsonb_build_array('meeting_question_send',
    p_recipient_slot,
    encode(extensions.digest(convert_to(
      p_body || p_idempotency_key::text, 'UTF8'), 'sha256'),
      'hex'))::text;
  v_replay := reel_private.receipt_lookup(
    v_actor, 'meeting_question_send', p_application_id,
    p_idempotency_key, v_canonical);
  if v_replay is not null then return v_replay; end if;
  perform reel_private.meeting_require_sender(v_actor);
  if v_meeting.status <> 'confirmed'
     or clock_timestamp() >= v_meeting.ends_at then
    raise sqlstate 'PT409' using message = 'INVALID_STATE';
  end if;
  if reel_private.formation_pair_blocked(v_actor, v_recipient) then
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

-- Parties-only list: questions I asked or received. A
-- teammate or the other opponent sees nothing of the pair;
-- a blocked pair sees nothing either (evidence stays
-- operator-side). Cancelled meetings close reading.
create function public.meeting_question_list(
  p_application_id uuid
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_meeting reel_private.meeting%rowtype;
declare v_rows jsonb;
declare v_quota integer;
begin
  if p_application_id is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  v_meeting := reel_private.meeting_lock(v_actor, p_application_id);
  if v_meeting.status = 'cancelled' then
    return jsonb_build_object('data', jsonb_build_object(
      'questions', '[]'::jsonb, 'quotaUsed', 0,
      'quotaLimit', 3));
  end if;
  select coalesce(jsonb_agg(
      reel_private.meeting_question_dto(q, v_actor, v_meeting)
      order by q.created_at, q.id), '[]'::jsonb)
    into v_rows
  from reel_private.meeting_question q
  where q.meeting_id = v_meeting.id
    and (q.asker_id = v_actor or q.recipient_id = v_actor)
    and not reel_private.formation_pair_blocked(
      q.asker_id, q.recipient_id);
  select used_count into v_quota
  from reel_private.meeting_question_quota
  where meeting_id = v_meeting.id and asker_id = v_actor;
  return jsonb_build_object('data', jsonb_build_object(
    'questions', v_rows,
    'quotaUsed', coalesce(v_quota, 0), 'quotaLimit', 3));
end $$;

create function public.meeting_answer_send(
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
  perform reel_private.meeting_require_sender(v_actor);
  select * into v_question from reel_private.meeting_question
    where id = p_question_id and meeting_id = v_meeting.id
    for update;
  -- Existence hiding: only the recipient can answer, and a
  -- third party cannot distinguish missing from not-theirs.
  if not found or v_question.recipient_id <> v_actor then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  if v_meeting.status <> 'confirmed'
     or clock_timestamp() >= v_meeting.ends_at
     or v_question.status = 'deleted' then
    raise sqlstate 'PT409' using message = 'INVALID_STATE';
  end if;
  if reel_private.formation_pair_blocked(
       v_question.asker_id, v_actor) then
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

-- Tombstone delete (decision 5): own question/answer only,
-- body nulled, quota untouched, row preserved. A reported
-- item keeps its evidence through the safety_report context
-- linkage; participant views show the tombstone.
create function public.meeting_question_delete(
  p_application_id uuid, p_question_id uuid,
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
     or p_idempotency_key is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  v_meeting := reel_private.meeting_lock(v_actor, p_application_id);
  v_canonical := jsonb_build_array('meeting_question_delete',
    p_question_id)::text;
  v_replay := reel_private.receipt_lookup(
    v_actor, 'meeting_question_delete', p_application_id,
    p_idempotency_key, v_canonical);
  if v_replay is not null then return v_replay; end if;
  select * into v_question from reel_private.meeting_question
    where id = p_question_id and meeting_id = v_meeting.id
    for update;
  if not found or v_question.asker_id <> v_actor then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  if v_question.status <> 'deleted' then
    update reel_private.meeting_question
      set status = 'deleted', body = null,
          deleted_at = clock_timestamp()
    where id = v_question.id
    returning * into v_question;
  end if;
  v_replay := jsonb_build_object('data', jsonb_build_object(
    'question', reel_private.meeting_question_dto(
      v_question, v_actor, v_meeting)));
  perform reel_private.receipt_store(
    v_actor, 'meeting_question_delete', p_application_id,
    p_idempotency_key, v_canonical, v_replay);
  return v_replay;
end $$;

create function public.meeting_answer_delete(
  p_application_id uuid, p_answer_id uuid,
  p_idempotency_key uuid
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_meeting reel_private.meeting%rowtype;
declare v_answer reel_private.meeting_answer%rowtype;
declare v_canonical text;
declare v_replay jsonb;
begin
  if p_application_id is null or p_answer_id is null
     or p_idempotency_key is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  v_meeting := reel_private.meeting_lock(v_actor, p_application_id);
  v_canonical := jsonb_build_array('meeting_answer_delete',
    p_answer_id)::text;
  v_replay := reel_private.receipt_lookup(
    v_actor, 'meeting_answer_delete', p_application_id,
    p_idempotency_key, v_canonical);
  if v_replay is not null then return v_replay; end if;
  select a.* into v_answer
  from reel_private.meeting_answer a
  join reel_private.meeting_question q on q.id = a.question_id
  where a.id = p_answer_id and q.meeting_id = v_meeting.id
  for update of a;
  if not found or v_answer.answerer_id <> v_actor then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  if v_answer.status <> 'deleted' then
    update reel_private.meeting_answer
      set status = 'deleted', body = null, media_ref = null,
          deleted_at = clock_timestamp()
    where id = v_answer.id;
  end if;
  v_replay := jsonb_build_object('data', jsonb_build_object(
    'answerId', p_answer_id, 'status', 'deleted'));
  perform reel_private.receipt_store(
    v_actor, 'meeting_answer_delete', p_application_id,
    p_idempotency_key, v_canonical, v_replay);
  return v_replay;
end $$;

-- ---------------------------------------------------------------------
-- 11. Group chat RPCs (PP-OD-10, decision 6). Send is judged
--     on server time under the meeting lock, so a message
--     racing the close instant either commits strictly
--     before closes_at or is rejected. Any participant-pair
--     block closes sending for the whole room and closes
--     participant reading (operator evidence preserved).
-- ---------------------------------------------------------------------
create function public.meeting_chat_send(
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
  v_canonical := jsonb_build_array('meeting_chat_send',
    encode(extensions.digest(convert_to(
      p_body || p_idempotency_key::text, 'UTF8'), 'sha256'),
      'hex'))::text;
  v_replay := reel_private.receipt_lookup(
    v_actor, 'meeting_chat_send', p_application_id,
    p_idempotency_key, v_canonical);
  if v_replay is not null then return v_replay; end if;
  perform reel_private.meeting_require_sender(v_actor);
  v_now := clock_timestamp();
  if v_meeting.status = 'cancelled'
     or v_now < v_meeting.chat_opens_at
     or v_now >= v_meeting.chat_closes_at then
    raise sqlstate 'PT409' using message = 'CHAT_NOT_OPEN';
  end if;
  if reel_private.meeting_any_pair_blocked(v_meeting.id) then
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

create function public.meeting_chat_list(
  p_application_id uuid, p_limit integer
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_meeting reel_private.meeting%rowtype;
declare v_rows jsonb;
declare v_now timestamptz := clock_timestamp();
begin
  if p_application_id is null or p_limit is null
     or p_limit < 1 or p_limit > 200 then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  v_meeting := reel_private.meeting_lock(v_actor, p_application_id);
  -- Read window: until closes_at + 7 days (decision 6).
  -- Cancelled meetings and any-pair block close reading
  -- immediately; report evidence stays operator-side.
  if v_meeting.status = 'cancelled'
     or v_now > v_meeting.chat_closes_at + interval '7 days'
     or reel_private.meeting_any_pair_blocked(v_meeting.id) then
    return jsonb_build_object('data', jsonb_build_object(
      'messages', '[]'::jsonb,
      'chatState', reel_private.meeting_dto(
        v_meeting, v_actor)->>'chatState'));
  end if;
  select coalesce(jsonb_agg(row order by created_at, id),
                  '[]'::jsonb)
    into v_rows
  from (
    select m.created_at, m.id, jsonb_build_object(
        'messageId', m.id,
        'senderRef', reel_private.meeting_ref(
          v_meeting, v_actor, m.sender_id),
        'body', m.body, 'status', m.status,
        'createdAt', m.created_at) as row
    from reel_private.meeting_chat_message m
    where m.meeting_id = v_meeting.id
    order by m.created_at desc, m.id desc
    limit p_limit) s;
  return jsonb_build_object('data', jsonb_build_object(
    'messages', v_rows,
    'chatState', reel_private.meeting_dto(
      v_meeting, v_actor)->>'chatState'));
end $$;

create function public.meeting_chat_delete(
  p_application_id uuid, p_message_id uuid,
  p_idempotency_key uuid
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_meeting reel_private.meeting%rowtype;
declare v_message reel_private.meeting_chat_message%rowtype;
declare v_canonical text;
declare v_replay jsonb;
begin
  if p_application_id is null or p_message_id is null
     or p_idempotency_key is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  v_meeting := reel_private.meeting_lock(v_actor, p_application_id);
  v_canonical := jsonb_build_array('meeting_chat_delete',
    p_message_id)::text;
  v_replay := reel_private.receipt_lookup(
    v_actor, 'meeting_chat_delete', p_application_id,
    p_idempotency_key, v_canonical);
  if v_replay is not null then return v_replay; end if;
  select * into v_message
  from reel_private.meeting_chat_message
  where id = p_message_id and meeting_id = v_meeting.id
  for update;
  if not found or v_message.sender_id <> v_actor then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  if v_message.status = 'sent' then
    update reel_private.meeting_chat_message
      set status = 'deleted', body = null,
          deleted_at = clock_timestamp()
    where id = v_message.id;
  end if;
  v_replay := jsonb_build_object('data', jsonb_build_object(
    'messageId', p_message_id, 'status', 'deleted'));
  perform reel_private.receipt_store(
    v_actor, 'meeting_chat_delete', p_application_id,
    p_idempotency_key, v_canonical, v_replay);
  return v_replay;
end $$;


-- ---------------------------------------------------------------------
-- 12. Attendance RPCs (decision 3). Check-in coordinates are
--     parameters only: distance is computed in-transaction
--     against the active venue and the coordinates are then
--     discarded -- no table ever stores them. Accuracy worse
--     than 100m, or no venue, records inconclusive evidence,
--     which is never absence evidence.
-- ---------------------------------------------------------------------
create function reel_private.attendance_dto(
  p_meeting reel_private.meeting, p_viewer uuid
) returns jsonb language plpgsql stable set search_path = '' as $$
declare v_case reel_private.settlement_case%rowtype;
begin
  select * into v_case from reel_private.settlement_case
    where application_reservation_id
            = p_meeting.application_reservation_id;
  return jsonb_build_object(
    'applicationId', p_meeting.application_id,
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

create function public.meeting_attendance_status(
  p_application_id uuid
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_meeting reel_private.meeting%rowtype;
begin
  if p_application_id is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  v_meeting := reel_private.meeting_lock(v_actor, p_application_id);
  return jsonb_build_object('data',
    reel_private.attendance_dto(v_meeting, v_actor));
end $$;

create function public.meeting_checkin(
  p_application_id uuid,
  p_latitude double precision, p_longitude double precision,
  p_accuracy_m integer, p_idempotency_key uuid
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_meeting reel_private.meeting%rowtype;
declare v_venue reel_private.meeting_venue%rowtype;
declare v_now timestamptz := clock_timestamp();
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
  -- Coordinates never enter the receipt canonical either.
  v_canonical := jsonb_build_array('meeting_checkin')::text;
  v_replay := reel_private.receipt_lookup(
    v_actor, 'meeting_checkin', p_application_id,
    p_idempotency_key, v_canonical);
  if v_replay is not null then return v_replay; end if;
  perform reel_private.meeting_require_sender(v_actor);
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

-- Counterpart confirmation: an opponent states attended /
-- absent for the slot target. One live statement per
-- reporter+target: a newer statement supersedes by evidence
-- order in adjudication (latest per reporter wins there via
-- existence of both -> disputed, which routes to review
-- rather than trusting either side).
create function public.meeting_attendance_confirm(
  p_application_id uuid, p_target_slot text, p_result text,
  p_idempotency_key uuid
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_meeting reel_private.meeting%rowtype;
declare v_target uuid;
declare v_now timestamptz := clock_timestamp();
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
  v_target := reel_private.meeting_opponent_slot_account(
    v_meeting, v_actor, p_target_slot);
  v_canonical := jsonb_build_array(
    'meeting_attendance_confirm', p_target_slot, p_result)::text;
  v_replay := reel_private.receipt_lookup(
    v_actor, 'meeting_attendance_confirm', p_application_id,
    p_idempotency_key, v_canonical);
  if v_replay is not null then return v_replay; end if;
  perform reel_private.meeting_require_sender(v_actor);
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

-- ---------------------------------------------------------------------
-- 13. Settlement (decisions 4/7). Opening settlement (worker,
--     at ends_at): attendees and excused absentees refund
--     immediately; pending/disputed/fault candidates stay
--     held under a held_external_review case with a 48h
--     dispute deadline and a 7-day review deadline. The
--     victim distribution is pre-decided (equal split across
--     the victim team) and recorded on the case only -- no
--     payout line exists to create (PP-OD-05 fail-closed).
--     Non-response never becomes consent: an undisputed
--     pending verdict is finalized only by operator review,
--     and an overdue review escalates to reconciliation
--     instead of auto-forfeiting or auto-refunding.
-- ---------------------------------------------------------------------
create function reel_private.settlement_open(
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
      updated_at = v_now;
end $$;

-- Dispute (decision 4): a participant disputes their own
-- provisional verdict within 48h of the settlement notice.
-- Filing holds their obligation (already held) and marks
-- the adjudication disputed; it never moves money.
create function public.meeting_dispute_file(
  p_application_id uuid, p_statement text,
  p_idempotency_key uuid
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_meeting reel_private.meeting%rowtype;
declare v_case reel_private.settlement_case%rowtype;
declare v_latest reel_private.attendance_adjudication%rowtype;
declare v_now timestamptz := clock_timestamp();
declare v_canonical text;
declare v_replay jsonb;
begin
  if p_application_id is null or p_idempotency_key is null
     or (p_statement is not null
         and (char_length(p_statement) not between 1 and 2000
              or p_statement
                   ~ '[\x00-\x08\x0b-\x1f\x7f-\x9f]')) then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  v_meeting := reel_private.meeting_lock(v_actor, p_application_id);
  v_canonical := jsonb_build_array('meeting_dispute_file',
    case when p_statement is null then null
      else encode(extensions.digest(convert_to(
        p_statement || p_idempotency_key::text, 'UTF8'),
        'sha256'), 'hex') end)::text;
  v_replay := reel_private.receipt_lookup(
    v_actor, 'meeting_dispute_file', p_application_id,
    p_idempotency_key, v_canonical);
  if v_replay is not null then return v_replay; end if;
  select * into v_case from reel_private.settlement_case
    where application_reservation_id
            = v_meeting.application_reservation_id
    for update;
  if not found or v_case.status <> 'held_external_review'
     or v_case.dispute_deadline_at is null
     or v_now > v_case.dispute_deadline_at
     or not exists (select 1
         from reel_private.payment_obligation o
         where o.application_reservation_id
                 = v_meeting.application_reservation_id
           and o.account_id = v_actor
           and o.status = 'held') then
    raise sqlstate 'PT409'
      using message = 'DISPUTE_WINDOW_CLOSED';
  end if;
  select * into v_latest
  from reel_private.attendance_adjudication
  where meeting_id = v_meeting.id and account_id = v_actor
  order by version desc limit 1 for update;
  if not found or not v_latest.provisional then
    raise sqlstate 'PT409' using message = 'INVALID_STATE';
  end if;
  if v_latest.status <> 'disputed' then
    insert into reel_private.attendance_adjudication(
        meeting_id, account_id, version, status, basis,
        provisional, notified_at)
      values (v_meeting.id, v_actor, v_latest.version + 1,
              'disputed', 'dispute', true, v_now);
  end if;
  insert into reel_private.attendance_evidence(
      meeting_id, account_id, kind, reporter_id, result,
      idempotency_key)
    values (v_meeting.id, v_actor, 'self_report', v_actor,
            'attended', p_idempotency_key)
    on conflict (reporter_id, idempotency_key) do nothing;
  v_replay := jsonb_build_object('data', jsonb_build_object(
    'attendance', reel_private.attendance_dto(
      v_meeting, v_actor)));
  perform reel_private.receipt_store(
    v_actor, 'meeting_dispute_file', p_application_id,
    p_idempotency_key, v_canonical, v_replay);
  return v_replay;
end $$;

-- Operator review (service-role): the only writer of final
-- absent_fault / absent_excused verdicts. Fault keeps the
-- obligation held under held_external_review with the
-- pre-decided equal-split victim distribution recorded;
-- excused/attended refunds. No payout line is created and
-- no forfeiture transition exists (decision 7).
create function public.meeting_settlement_review(
  p_application_id uuid, p_account_id uuid, p_verdict text
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_app reel_private.application%rowtype;
declare v_meeting reel_private.meeting%rowtype;
declare v_case reel_private.settlement_case%rowtype;
declare v_latest reel_private.attendance_adjudication%rowtype;
declare v_obligation reel_private.payment_obligation%rowtype;
declare v_case_found boolean;
declare v_now timestamptz := clock_timestamp();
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


-- ---------------------------------------------------------------------
-- 14. Interest / after / friendship RPCs (OD-B5, PP-OD-11/20).
--     Interest is pair-private; the recipient learns the
--     sender immediately, third parties (teammates included)
--     see nothing. Withdrawal excludes the row from mutual
--     judgement but cannot un-show the recipient. After
--     requires mutual interest; accept is explicit and
--     creates friendship + direct chat in one transaction.
-- ---------------------------------------------------------------------
create function reel_private.meeting_interest_open(
  p_meeting reel_private.meeting, p_sender uuid,
  p_recipient uuid, p_now timestamptz
) returns boolean language plpgsql stable set search_path = '' as $$
declare v_sender_at timestamptz;
declare v_recipient_at timestamptz;
begin
  select attended_at into v_sender_at
  from reel_private.meeting_participant
  where meeting_id = p_meeting.id and account_id = p_sender;
  select attended_at into v_recipient_at
  from reel_private.meeting_participant
  where meeting_id = p_meeting.id and account_id = p_recipient;
  if v_sender_at is null or v_recipient_at is null then
    return false;
  end if;
  return p_now >= greatest(v_sender_at, v_recipient_at)
                    + interval '30 minutes'
     and p_now <= p_meeting.ends_at + interval '7 days';
end $$;

create function reel_private.meeting_mutual_interest(
  p_meeting uuid, p_a uuid, p_b uuid
) returns boolean language sql stable set search_path = '' as $$
  select exists (select 1 from reel_private.meeting_interest i
      where i.meeting_id = p_meeting and i.sender_id = p_a
        and i.recipient_id = p_b and i.status = 'sent')
     and exists (select 1 from reel_private.meeting_interest i
      where i.meeting_id = p_meeting and i.sender_id = p_b
        and i.recipient_id = p_a and i.status = 'sent');
$$;

create function public.meeting_interest_send(
  p_application_id uuid, p_recipient_slot text,
  p_idempotency_key uuid
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_meeting reel_private.meeting%rowtype;
declare v_recipient uuid;
declare v_interest reel_private.meeting_interest%rowtype;
declare v_canonical text;
declare v_replay jsonb;
begin
  if p_application_id is null or p_idempotency_key is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  v_meeting := reel_private.meeting_lock(v_actor, p_application_id);
  v_recipient := reel_private.meeting_opponent_slot_account(
    v_meeting, v_actor, p_recipient_slot);
  v_canonical := jsonb_build_array('meeting_interest_send',
    p_recipient_slot)::text;
  v_replay := reel_private.receipt_lookup(
    v_actor, 'meeting_interest_send', p_application_id,
    p_idempotency_key, v_canonical);
  if v_replay is not null then return v_replay; end if;
  perform reel_private.meeting_require_sender(v_actor);
  if v_meeting.status = 'cancelled'
     or reel_private.formation_pair_blocked(
          v_actor, v_recipient) then
    raise sqlstate 'PT409' using message = 'INTEREST_NOT_OPEN';
  end if;
  if not reel_private.meeting_interest_open(
       v_meeting, v_actor, v_recipient, clock_timestamp()) then
    raise sqlstate 'PT409' using message = 'INTEREST_NOT_OPEN';
  end if;
  insert into reel_private.meeting_interest(
      meeting_id, sender_id, recipient_id, status,
      idempotency_key)
    values (v_meeting.id, v_actor, v_recipient, 'sent',
            p_idempotency_key)
    on conflict (meeting_id, sender_id, recipient_id) do update
      set status = 'sent', withdrawn_at = null
    returning * into v_interest;
  v_replay := jsonb_build_object('data', jsonb_build_object(
    'interestId', v_interest.id,
    'recipientRef', 'opponent_' || p_recipient_slot,
    'status', v_interest.status,
    'mutual', reel_private.meeting_mutual_interest(
      v_meeting.id, v_actor, v_recipient)));
  perform reel_private.receipt_store(
    v_actor, 'meeting_interest_send', p_application_id,
    p_idempotency_key, v_canonical, v_replay);
  return v_replay;
end $$;

create function public.meeting_interest_withdraw(
  p_application_id uuid, p_recipient_slot text,
  p_idempotency_key uuid
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_meeting reel_private.meeting%rowtype;
declare v_recipient uuid;
declare v_canonical text;
declare v_replay jsonb;
begin
  if p_application_id is null or p_idempotency_key is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  v_meeting := reel_private.meeting_lock(v_actor, p_application_id);
  v_recipient := reel_private.meeting_opponent_slot_account(
    v_meeting, v_actor, p_recipient_slot);
  v_canonical := jsonb_build_array('meeting_interest_withdraw',
    p_recipient_slot)::text;
  v_replay := reel_private.receipt_lookup(
    v_actor, 'meeting_interest_withdraw', p_application_id,
    p_idempotency_key, v_canonical);
  if v_replay is not null then return v_replay; end if;
  update reel_private.meeting_interest
    set status = 'withdrawn',
        withdrawn_at = clock_timestamp()
  where meeting_id = v_meeting.id and sender_id = v_actor
    and recipient_id = v_recipient and status = 'sent';
  v_replay := jsonb_build_object('data', jsonb_build_object(
    'recipientRef', 'opponent_' || p_recipient_slot,
    'status', 'withdrawn',
    'mutual', reel_private.meeting_mutual_interest(
      v_meeting.id, v_actor, v_recipient)));
  perform reel_private.receipt_store(
    v_actor, 'meeting_interest_withdraw', p_application_id,
    p_idempotency_key, v_canonical, v_replay);
  return v_replay;
end $$;

-- Own interest view: sent by me and received by me (sender
-- visible immediately, PP-OD-11-S2). Blocked pairs are
-- hidden both ways.
create function public.meeting_interest_list(
  p_application_id uuid
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_meeting reel_private.meeting%rowtype;
declare v_rows jsonb;
begin
  if p_application_id is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  v_meeting := reel_private.meeting_lock(v_actor, p_application_id);
  select coalesce(jsonb_agg(jsonb_build_object(
      'interestId', i.id,
      'direction', case when i.sender_id = v_actor
                        then 'sent' else 'received' end,
      'counterpartRef', reel_private.meeting_ref(
        v_meeting, v_actor,
        case when i.sender_id = v_actor then i.recipient_id
             else i.sender_id end),
      'status', i.status,
      'mutual', reel_private.meeting_mutual_interest(
        v_meeting.id, i.sender_id, i.recipient_id),
      'createdAt', i.created_at)
    order by i.created_at, i.id), '[]'::jsonb)
    into v_rows
  from reel_private.meeting_interest i
  where i.meeting_id = v_meeting.id
    and (i.sender_id = v_actor or i.recipient_id = v_actor)
    and not reel_private.formation_pair_blocked(
      i.sender_id, i.recipient_id);
  return jsonb_build_object('data', jsonb_build_object(
    'interests', v_rows));
end $$;

create function public.meeting_after_request(
  p_application_id uuid, p_recipient_slot text,
  p_idempotency_key uuid
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_meeting reel_private.meeting%rowtype;
declare v_recipient uuid;
declare v_request reel_private.after_request%rowtype;
declare v_canonical text;
declare v_replay jsonb;
begin
  if p_application_id is null or p_idempotency_key is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  v_meeting := reel_private.meeting_lock(v_actor, p_application_id);
  v_recipient := reel_private.meeting_opponent_slot_account(
    v_meeting, v_actor, p_recipient_slot);
  v_canonical := jsonb_build_array('meeting_after_request',
    p_recipient_slot)::text;
  v_replay := reel_private.receipt_lookup(
    v_actor, 'meeting_after_request', p_application_id,
    p_idempotency_key, v_canonical);
  if v_replay is not null then return v_replay; end if;
  perform reel_private.meeting_require_sender(v_actor);
  if v_meeting.status = 'cancelled'
     or clock_timestamp() > v_meeting.ends_at
                              + interval '7 days'
     or reel_private.formation_pair_blocked(
          v_actor, v_recipient)
     or not reel_private.meeting_mutual_interest(
          v_meeting.id, v_actor, v_recipient) then
    raise sqlstate 'PT409' using message = 'AFTER_NOT_ELIGIBLE';
  end if;
  select * into v_request from reel_private.after_request
    where meeting_id = v_meeting.id
      and ((requester_id = v_actor
            and recipient_id = v_recipient)
        or (requester_id = v_recipient
            and recipient_id = v_actor))
    for update;
  if found then
    -- One request per pair per meeting; a declined/expired
    -- request is not re-openable from the same meeting
    -- (P0-B 06 section 4.1 default), an accepted one is
    -- already a friendship.
    raise sqlstate 'PT409' using message = 'AFTER_NOT_ELIGIBLE';
  end if;
  insert into reel_private.after_request(
      meeting_id, requester_id, recipient_id, status,
      idempotency_key, expires_at)
    values (v_meeting.id, v_actor, v_recipient, 'requested',
            p_idempotency_key,
            v_meeting.ends_at + interval '7 days')
    returning * into v_request;
  v_replay := jsonb_build_object('data', jsonb_build_object(
    'afterRequestId', v_request.id,
    'recipientRef', 'opponent_' || p_recipient_slot,
    'status', v_request.status,
    'expiresAt', v_request.expires_at));
  perform reel_private.receipt_store(
    v_actor, 'meeting_after_request', p_application_id,
    p_idempotency_key, v_canonical, v_replay);
  return v_replay;
end $$;

create function public.meeting_after_decide(
  p_application_id uuid, p_after_request_id uuid,
  p_decision text, p_idempotency_key uuid
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_meeting reel_private.meeting%rowtype;
declare v_request reel_private.after_request%rowtype;
declare v_friendship reel_private.friendship%rowtype;
declare v_canonical text;
declare v_replay jsonb;
declare v_now timestamptz := clock_timestamp();
begin
  if p_application_id is null or p_after_request_id is null
     or p_idempotency_key is null or p_decision is null
     or p_decision not in ('accept', 'decline', 'withdraw') then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  v_meeting := reel_private.meeting_lock(v_actor, p_application_id);
  v_canonical := jsonb_build_array('meeting_after_decide',
    p_after_request_id, p_decision)::text;
  v_replay := reel_private.receipt_lookup(
    v_actor, 'meeting_after_decide', p_application_id,
    p_idempotency_key, v_canonical);
  if v_replay is not null then return v_replay; end if;
  select * into v_request from reel_private.after_request
    where id = p_after_request_id
      and meeting_id = v_meeting.id
    for update;
  if not found
     or (v_request.requester_id <> v_actor
         and v_request.recipient_id <> v_actor) then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  if v_request.status <> 'requested' then
    raise sqlstate 'PT409' using message = 'INVALID_STATE';
  end if;
  if v_now > v_request.expires_at then
    update reel_private.after_request
      set status = 'expired', decided_at = v_now
    where id = v_request.id;
    raise sqlstate 'PT409' using message = 'INVALID_STATE';
  end if;
  if p_decision = 'withdraw' then
    if v_request.requester_id <> v_actor then
      raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
    end if;
    update reel_private.after_request
      set status = 'withdrawn', decided_at = v_now
    where id = v_request.id returning * into v_request;
  else
    if v_request.recipient_id <> v_actor then
      raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
    end if;
    perform reel_private.meeting_require_sender(v_actor);
    if reel_private.formation_pair_blocked(
         v_request.requester_id, v_request.recipient_id) then
      raise sqlstate 'PT409' using message = 'INVALID_STATE';
    end if;
    if p_decision = 'decline' then
      update reel_private.after_request
        set status = 'declined', decided_at = v_now
      where id = v_request.id returning * into v_request;
    else
      update reel_private.after_request
        set status = 'accepted', decided_at = v_now
      where id = v_request.id returning * into v_request;
      insert into reel_private.friendship(
          account_low, account_high, source_meeting_id, status)
        values (
          least(v_request.requester_id, v_request.recipient_id),
          greatest(v_request.requester_id,
                   v_request.recipient_id),
          v_meeting.id, 'active')
        on conflict (account_low, account_high) do update
          set status = 'active', ended_at = null,
              ended_by = null
        returning * into v_friendship;
    end if;
  end if;
  v_replay := jsonb_build_object('data', jsonb_build_object(
    'afterRequestId', v_request.id,
    'status', v_request.status,
    'friendshipId', v_friendship.id));
  perform reel_private.receipt_store(
    v_actor, 'meeting_after_decide', p_application_id,
    p_idempotency_key, v_canonical, v_replay);
  return v_replay;
end $$;

create function public.meeting_after_list(
  p_application_id uuid
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_meeting reel_private.meeting%rowtype;
declare v_rows jsonb;
begin
  if p_application_id is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  v_meeting := reel_private.meeting_lock(v_actor, p_application_id);
  select coalesce(jsonb_agg(jsonb_build_object(
      'afterRequestId', r.id,
      'direction', case when r.requester_id = v_actor
                        then 'sent' else 'received' end,
      'counterpartRef', reel_private.meeting_ref(
        v_meeting, v_actor,
        case when r.requester_id = v_actor then r.recipient_id
             else r.requester_id end),
      'status', r.status,
      'expiresAt', r.expires_at,
      'createdAt', r.created_at)
    order by r.created_at, r.id), '[]'::jsonb)
    into v_rows
  from reel_private.after_request r
  where r.meeting_id = v_meeting.id
    and (r.requester_id = v_actor or r.recipient_id = v_actor)
    and not reel_private.formation_pair_blocked(
      r.requester_id, r.recipient_id);
  return jsonb_build_object('data', jsonb_build_object(
    'afterRequests', v_rows));
end $$;

-- Friendship direct chat + contact consent. The friendship
-- is addressed by id; membership is existence-hidden. A
-- block ends sending and reading; ending the friendship
-- closes sending and withdraws contact consent visibility.
create function reel_private.friendship_lock(
  p_actor uuid, p_friendship uuid
) returns reel_private.friendship
language plpgsql volatile set search_path = '' as $$
declare v_friendship reel_private.friendship%rowtype;
begin
  select * into v_friendship from reel_private.friendship
    where id = p_friendship;
  if not found
     or (v_friendship.account_low <> p_actor
         and v_friendship.account_high <> p_actor) then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  -- Both guards, sorted: serializes against a concurrent
  -- block of the pair (safety_block takes the same set).
  perform reel_private.formation_lock_guards(
    array[v_friendship.account_low,
          v_friendship.account_high], true);
  select * into v_friendship from reel_private.friendship
    where id = p_friendship for update;
  return v_friendship;
end $$;

create function public.friendship_chat_send(
  p_friendship_id uuid, p_body text, p_idempotency_key uuid
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_friendship reel_private.friendship%rowtype;
declare v_message reel_private.direct_chat_message%rowtype;
declare v_canonical text;
declare v_replay jsonb;
begin
  if p_friendship_id is null or p_idempotency_key is null
     or not reel_private.meeting_body_valid(p_body) then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  v_friendship := reel_private.friendship_lock(
    v_actor, p_friendship_id);
  v_canonical := jsonb_build_array('friendship_chat_send',
    encode(extensions.digest(convert_to(
      p_body || p_idempotency_key::text, 'UTF8'), 'sha256'),
      'hex'))::text;
  v_replay := reel_private.receipt_lookup(
    v_actor, 'friendship_chat_send', p_friendship_id,
    p_idempotency_key, v_canonical);
  if v_replay is not null then return v_replay; end if;
  perform reel_private.meeting_require_sender(v_actor);
  if v_friendship.status <> 'active'
     or reel_private.formation_pair_blocked(
          v_friendship.account_low,
          v_friendship.account_high) then
    raise sqlstate 'PT409' using message = 'CHAT_NOT_OPEN';
  end if;
  insert into reel_private.direct_chat_message(
      friendship_id, sender_id, body, status, idempotency_key)
    values (v_friendship.id, v_actor, p_body, 'sent',
            p_idempotency_key)
    returning * into v_message;
  v_replay := jsonb_build_object('data', jsonb_build_object(
    'message', jsonb_build_object(
      'messageId', v_message.id, 'senderRef', 'me',
      'body', v_message.body, 'status', v_message.status,
      'createdAt', v_message.created_at)));
  perform reel_private.receipt_store(
    v_actor, 'friendship_chat_send', p_friendship_id,
    p_idempotency_key, v_canonical, v_replay);
  return v_replay;
end $$;

create function public.friendship_chat_list(
  p_friendship_id uuid, p_limit integer
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_friendship reel_private.friendship%rowtype;
declare v_rows jsonb;
begin
  if p_friendship_id is null or p_limit is null
     or p_limit < 1 or p_limit > 200 then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  v_friendship := reel_private.friendship_lock(
    v_actor, p_friendship_id);
  if reel_private.formation_pair_blocked(
       v_friendship.account_low, v_friendship.account_high) then
    return jsonb_build_object('data', jsonb_build_object(
      'messages', '[]'::jsonb, 'status', v_friendship.status));
  end if;
  select coalesce(jsonb_agg(row order by created_at, id),
                  '[]'::jsonb)
    into v_rows
  from (
    select m.created_at, m.id, jsonb_build_object(
        'messageId', m.id,
        'senderRef', case when m.sender_id = v_actor
                          then 'me' else 'friend' end,
        'body', m.body, 'status', m.status,
        'createdAt', m.created_at) as row
    from reel_private.direct_chat_message m
    where m.friendship_id = v_friendship.id
    order by m.created_at desc, m.id desc
    limit p_limit) s;
  return jsonb_build_object('data', jsonb_build_object(
    'messages', v_rows, 'status', v_friendship.status,
    'contactExchange', jsonb_build_object(
      'myConsent', exists (select 1
        from reel_private.contact_exchange_consent c
        where c.friendship_id = v_friendship.id
          and c.account_id = v_actor),
      'mutualConsent', (
        select count(*) >= 2
        from reel_private.contact_exchange_consent c
        where c.friendship_id = v_friendship.id))));
end $$;

create function public.friendship_contact_consent(
  p_friendship_id uuid, p_idempotency_key uuid
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_friendship reel_private.friendship%rowtype;
declare v_canonical text;
declare v_replay jsonb;
begin
  if p_friendship_id is null or p_idempotency_key is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  v_friendship := reel_private.friendship_lock(
    v_actor, p_friendship_id);
  v_canonical := jsonb_build_array(
    'friendship_contact_consent')::text;
  v_replay := reel_private.receipt_lookup(
    v_actor, 'friendship_contact_consent', p_friendship_id,
    p_idempotency_key, v_canonical);
  if v_replay is not null then return v_replay; end if;
  if v_friendship.status <> 'active'
     or reel_private.formation_pair_blocked(
          v_friendship.account_low,
          v_friendship.account_high) then
    raise sqlstate 'PT409' using message = 'INVALID_STATE';
  end if;
  insert into reel_private.contact_exchange_consent(
      friendship_id, account_id)
    values (v_friendship.id, v_actor)
    on conflict (friendship_id, account_id) do nothing;
  v_replay := jsonb_build_object('data', jsonb_build_object(
    'friendshipId', v_friendship.id, 'myConsent', true,
    'mutualConsent', (
      select count(*) >= 2
      from reel_private.contact_exchange_consent c
      where c.friendship_id = v_friendship.id)));
  perform reel_private.receipt_store(
    v_actor, 'friendship_contact_consent', p_friendship_id,
    p_idempotency_key, v_canonical, v_replay);
  return v_replay;
end $$;

create function public.friendship_end(
  p_friendship_id uuid, p_idempotency_key uuid
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_friendship reel_private.friendship%rowtype;
declare v_canonical text;
declare v_replay jsonb;
begin
  if p_friendship_id is null or p_idempotency_key is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  v_friendship := reel_private.friendship_lock(
    v_actor, p_friendship_id);
  v_canonical := jsonb_build_array('friendship_end')::text;
  v_replay := reel_private.receipt_lookup(
    v_actor, 'friendship_end', p_friendship_id,
    p_idempotency_key, v_canonical);
  if v_replay is not null then return v_replay; end if;
  if v_friendship.status = 'active' then
    update reel_private.friendship
      set status = 'ended', ended_at = clock_timestamp(),
          ended_by = v_actor
    where id = v_friendship.id
    returning * into v_friendship;
    delete from reel_private.contact_exchange_consent
    where friendship_id = v_friendship.id;
  end if;
  v_replay := jsonb_build_object('data', jsonb_build_object(
    'friendshipId', v_friendship.id,
    'status', v_friendship.status));
  perform reel_private.receipt_store(
    v_actor, 'friendship_end', p_friendship_id,
    p_idempotency_key, v_canonical, v_replay);
  return v_replay;
end $$;

-- ---------------------------------------------------------------------
-- 15. Meeting report (decisions 5/6 evidence preservation).
--     A participant reports an opponent slot with an optional
--     surface reference; the safety_report row anchors the
--     evidence so tombstone/purge paths preserve it until
--     resolution. Reporting never auto-blocks or sanctions.
-- ---------------------------------------------------------------------
create function public.meeting_report(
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
      context_application_id, context_kind, context_ref_id)
    values (v_actor, v_target, p_reason_code, p_statement,
            p_application_id, p_context_kind, p_context_ref_id)
    returning id into v_report;
  v_replay := jsonb_build_object('data', jsonb_build_object(
    'report', reel_private.safety_report_projection(v_report)));
  perform reel_private.receipt_store(
    v_actor, 'meeting_report', p_application_id,
    p_idempotency_key, v_canonical, v_replay);
  return v_replay;
end $$;

-- ---------------------------------------------------------------------
-- 16. Meeting worker (service-role, idempotent): complete
--     ended meetings and open settlement, expire unanswered
--     questions and after requests, purge chat bodies 90
--     days after close (report-preserved rows exempt), clear
--     venue coordinates after settlement closes, and
--     escalate overdue settlement reviews to reconciliation
--     (decision 4: never auto-dispose held money).
-- ---------------------------------------------------------------------
create function public.meeting_worker_run(p_limit integer)
returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_now timestamptz := clock_timestamp();
declare v_meeting reel_private.meeting%rowtype;
declare v_completed integer := 0;
declare v_purged integer := 0;
declare v_escalated integer := 0;
begin
  if p_limit is null or p_limit < 1 or p_limit > 500 then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  -- Canonical lock order (application before meeting, as in
  -- meeting_lock): candidates are read unlocked, then each
  -- application is locked before its meeting row.
  for v_meeting in
    select * from reel_private.meeting
    where status = 'confirmed' and ends_at <= v_now
    order by ends_at, id
    limit p_limit
  loop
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
  end loop;
  update reel_private.after_request
    set status = 'expired', decided_at = v_now
  where status = 'requested' and expires_at < v_now;
  with purged as (
    update reel_private.meeting_chat_message m
      set status = 'purged', body = null
    from reel_private.meeting mt
    where mt.id = m.meeting_id
      and m.status in ('sent', 'deleted')
      and mt.chat_closes_at + interval '90 days' <= v_now
      and not exists (
        select 1 from reel_private.safety_report r
        where r.context_kind = 'chat_message'
          and r.context_ref_id = m.id
          and r.state in ('submitted', 'under_review'))
    returning m.id)
  select count(*) into v_purged from purged;
  -- Venue coordinates are check-in reference only; clear
  -- them once settlement is closed (P0-B 06 section 5).
  update reel_private.meeting_venue v
    set latitude = 0, longitude = 0
  from reel_private.meeting mt
  join reel_private.settlement_case c
    on c.application_reservation_id
         = mt.application_reservation_id
  where v.meeting_id = mt.id
    and c.status = 'closed'
    and (v.latitude <> 0 or v.longitude <> 0);
  with overdue as (
    select c.id, c.application_id
    from reel_private.settlement_case c
    where c.status = 'held_external_review'
      and c.review_deadline_at is not null
      and c.review_deadline_at < v_now
    limit p_limit)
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
    'completed', v_completed, 'chatPurged', v_purged,
    'reviewEscalated', v_escalated));
end $$;

-- ---------------------------------------------------------------------
-- 17. Grants: authenticated meeting surfaces, service-role
--     operator/worker paths, private schema fully revoked
--     (same posture as .024).
-- ---------------------------------------------------------------------
revoke all on all tables in schema reel_private
  from public, anon, authenticated, service_role;
revoke execute on all functions in schema reel_private
  from public, anon, authenticated, service_role;
revoke execute on function
  public.meeting_status(uuid),
  public.meeting_venue_set(uuid, text, double precision,
                           double precision, uuid),
  public.meeting_venue_decide(uuid, uuid, text, uuid),
  public.meeting_question_send(uuid, text, text, uuid),
  public.meeting_question_list(uuid),
  public.meeting_answer_send(uuid, uuid, text, text, text, uuid),
  public.meeting_question_delete(uuid, uuid, uuid),
  public.meeting_answer_delete(uuid, uuid, uuid),
  public.meeting_chat_send(uuid, text, uuid),
  public.meeting_chat_list(uuid, integer),
  public.meeting_chat_delete(uuid, uuid, uuid),
  public.meeting_attendance_status(uuid),
  public.meeting_checkin(uuid, double precision,
                         double precision, integer, uuid),
  public.meeting_attendance_confirm(uuid, text, text, uuid),
  public.meeting_dispute_file(uuid, text, uuid),
  public.meeting_interest_send(uuid, text, uuid),
  public.meeting_interest_withdraw(uuid, text, uuid),
  public.meeting_interest_list(uuid),
  public.meeting_after_request(uuid, text, uuid),
  public.meeting_after_decide(uuid, uuid, text, uuid),
  public.meeting_after_list(uuid),
  public.friendship_chat_send(uuid, text, uuid),
  public.friendship_chat_list(uuid, integer),
  public.friendship_contact_consent(uuid, uuid),
  public.friendship_end(uuid, uuid),
  public.meeting_report(uuid, text, text, text, uuid, text, uuid)
  from public, anon, service_role;
grant execute on function
  public.meeting_status(uuid),
  public.meeting_venue_set(uuid, text, double precision,
                           double precision, uuid),
  public.meeting_venue_decide(uuid, uuid, text, uuid),
  public.meeting_question_send(uuid, text, text, uuid),
  public.meeting_question_list(uuid),
  public.meeting_answer_send(uuid, uuid, text, text, text, uuid),
  public.meeting_question_delete(uuid, uuid, uuid),
  public.meeting_answer_delete(uuid, uuid, uuid),
  public.meeting_chat_send(uuid, text, uuid),
  public.meeting_chat_list(uuid, integer),
  public.meeting_chat_delete(uuid, uuid, uuid),
  public.meeting_attendance_status(uuid),
  public.meeting_checkin(uuid, double precision,
                         double precision, integer, uuid),
  public.meeting_attendance_confirm(uuid, text, text, uuid),
  public.meeting_dispute_file(uuid, text, uuid),
  public.meeting_interest_send(uuid, text, uuid),
  public.meeting_interest_withdraw(uuid, text, uuid),
  public.meeting_interest_list(uuid),
  public.meeting_after_request(uuid, text, uuid),
  public.meeting_after_decide(uuid, uuid, text, uuid),
  public.meeting_after_list(uuid),
  public.friendship_chat_send(uuid, text, uuid),
  public.friendship_chat_list(uuid, integer),
  public.friendship_contact_consent(uuid, uuid),
  public.friendship_end(uuid, uuid),
  public.meeting_report(uuid, text, text, text, uuid, text, uuid)
  to authenticated;
revoke execute on function
  public.meeting_settlement_review(uuid, uuid, text),
  public.meeting_worker_run(integer)
  from public, anon, authenticated;
grant execute on function
  public.meeting_settlement_review(uuid, uuid, text),
  public.meeting_worker_run(integer)
  to service_role;
