-- Sprint 1 D-2 Reservation / worker / cascade backend
-- (forward-only, .001~.020 unmodified).
--
-- Approved inputs (2026-12-25): Sprint 1 Owner Decision 4 as
-- amended (payment_deadline = min(reservation_acquired_at + 1h,
-- meeting starts_at); at acquisition at least 15 minutes must
-- remain before the meeting start, re-judged at that instant;
-- delayed PG approval disposition stays unresolved), Decision 7
-- (consent_complete wait cap min(consent_completed_at + 24h,
-- starts_at - 15m)), Decision 10 (a Plan overlapping a CONFIRMED
-- reservation is excluded from discovery; a tentative reservation
-- is not an exclusion), Decision 11 (FIFO is strict only among
-- resource-conflicting applications; independent reservations are
-- never blocked by a global FIFO), PP-OD-15/17 (all-member
-- explicit consent, then atomic temporary reservation) and
-- INV-PP-03 (one person's overlapping tentative/confirmed
-- reservations form at most one interval set, [start, end)).
-- Contract: docs/migration/product-policy-delta/p0-b/
-- 13-sprint1-api-handoff.md section 4 (PP-C-05~08, D-2 part).
--
-- Scope: application_reservation / participant_reservation, the
-- D-1 hook bodies (application_consent_completed acquires,
-- application_reservation_release releases), the B-3
-- discovery_reservation_conflict body (confirmed only), the
-- application DTO reservation projection, the reservation inbox
-- relation, and the expiry/promotion worker RPCs (service-role
-- only). Sprint 1 ends at tentative / payment_pending: there is
-- no cash payment, no Meeting and no confirmed reservation writer
-- here; confirmation is Sprint 2's promotion of these same rows.
-- No provider, PG or remote change.
--
-- btree_gist: measured available on the local PostgreSQL 16 used
-- for this slice's tests (CREATE EXTENSION + EXCLUDE below).
-- Hosted Supabase availability/permission is NOT_VERIFIED
-- (OD-B25); this migration fails closed if the extension cannot
-- be created there. Fallback protocol if it cannot: drop the
-- EXCLUDE constraint and rely on the guard-lock interval check
-- every reservation writer already performs -- lock the four
-- party account_guard rows exclusive in account_id order
-- (canonical order, 03 section 7.1), re-check overlap against
-- active participant_reservation rows under that lock, then
-- insert in account_id order. Writers are exactly
-- reservation_try_acquire (consent completion + worker
-- promotion) today; any future writer (reunion, reschedule,
-- Sprint 2 confirmation) must take the same guard set before
-- touching participant_reservation, or the fallback guarantee
-- does not hold. With the extension present the EXCLUDE is the
-- final backstop and the pre-check only turns the common
-- conflict into a wait without burning the transaction.

create extension if not exists btree_gist with schema extensions;

-- ---------------------------------------------------------------------
-- 1. Reservation aggregates. application_reservation is the
--    per-application, per-consent-generation acquisition record
--    (a Plan-change reconsent cycle releases one row and may
--    acquire a fresh one; history is never deleted).
--    participant_reservation is the per-person interval the
--    EXCLUDE constraint guards. Sprint 1 writes tentative only;
--    confirmed exists so Sprint 2 promotes the same rows and
--    discovery can already judge confirmed overlap.
-- ---------------------------------------------------------------------
-- Opclass lookup for the EXCLUDE: btree_gist may live in
-- extensions (fresh install above) or public (pre-installed).
set search_path = extensions, public, pg_catalog;

create table reel_private.application_reservation (
  id uuid primary key default gen_random_uuid(),
  application_id uuid not null
    references reel_private.application(id),
  consent_generation bigint not null check (consent_generation > 0),
  status text not null default 'tentative'
    check (status in ('tentative', 'confirmed', 'released', 'expired')),
  starts_at timestamptz not null,
  ends_at timestamptz not null,
  acquired_at timestamptz not null,
  payment_deadline timestamptz not null,
  confirmed_at timestamptz,
  released_at timestamptz,
  release_reason text,
  revision bigint not null default 1 check (revision > 0),
  created_at timestamptz not null default clock_timestamp(),
  updated_at timestamptz not null default clock_timestamp(),
  check (starts_at < ends_at),
  -- Decision 4: deadline is min(acquired + 1h, starts_at) and
  -- acquisition required >= 15 minutes of remaining lead time.
  check (payment_deadline <= starts_at),
  check (payment_deadline <= acquired_at + interval '1 hour'),
  check (starts_at - acquired_at >= interval '15 minutes'),
  check ((status = 'confirmed') = (confirmed_at is not null)),
  check ((status in ('released', 'expired'))
         = (released_at is not null)),
  check (release_reason is null
         or status in ('released', 'expired'))
);
-- At most one active reservation per application, whichever
-- consent generation acquired it.
create unique index application_reservation_active_key
  on reel_private.application_reservation(application_id)
  where status in ('tentative', 'confirmed');
create index application_reservation_deadline_idx
  on reel_private.application_reservation(payment_deadline)
  where status = 'tentative';

create table reel_private.participant_reservation (
  id uuid primary key default gen_random_uuid(),
  application_reservation_id uuid not null
    references reel_private.application_reservation(id),
  application_id uuid not null
    references reel_private.application(id),
  account_id uuid not null
    references reel_private.user_account(id),
  starts_at timestamptz not null,
  ends_at timestamptz not null,
  during tstzrange generated always as
    (tstzrange(starts_at, ends_at, '[)')) stored,
  status text not null default 'tentative'
    check (status in ('tentative', 'confirmed', 'released', 'expired')),
  released_at timestamptz,
  release_reason text,
  created_at timestamptz not null default clock_timestamp(),
  updated_at timestamptz not null default clock_timestamp(),
  unique (application_reservation_id, account_id),
  check (starts_at < ends_at),
  check (not isempty(during)),
  check ((status in ('released', 'expired'))
         = (released_at is not null)),
  -- INV-PP-03: [start, end) -- an interval ending exactly when
  -- another starts does not conflict; no travel buffer.
  exclude using gist (
    account_id with =,
    during with &&
  ) where (status in ('tentative', 'confirmed'))
);
create index participant_reservation_account_idx
  on reel_private.participant_reservation(account_id, starts_at)
  where status in ('tentative', 'confirmed');
create index participant_reservation_application_idx
  on reel_private.participant_reservation(application_id);

alter table reel_private.application_reservation
  enable row level security;
alter table reel_private.participant_reservation
  enable row level security;

set search_path = public;

-- Worker lease columns on the application aggregate. The lease
-- covers the claim -> process gap of the external worker driver
-- (reservation_worker_candidates claims, then one
-- reservation_worker_process call per application in its own
-- transaction); the per-application advisory lock inside process
-- is the in-transaction duplicate guard. A lease never extends
-- any policy deadline: expiry is judged from the policy
-- timestamps alone, so a stale lease only delays materialization
-- until it lapses.
alter table reel_private.application
  add column reservation_worker_lease_owner text
    check (reservation_worker_lease_owner is null
           or char_length(reservation_worker_lease_owner)
              between 1 and 128),
  add column reservation_worker_lease_until timestamptz,
  add constraint application_worker_lease_pair
    check ((reservation_worker_lease_owner is null)
           = (reservation_worker_lease_until is null));
create index application_consent_complete_wait_idx
  on reel_private.application(consent_complete_at, id)
  where status = 'consent_complete';
create index application_payment_pending_idx
  on reel_private.application(id)
  where status = 'payment_pending';

-- ---------------------------------------------------------------------
-- 2. Shared helpers. Canonical lock order (03 section 7.1): the
--    four party guards sorted, then Team rows sorted, then Plan
--    rows sorted, then the application row, then reservation
--    rows in account_id order, then receipt/outbox/inbox. Every
--    function below either takes that order or documents that
--    its caller already holds it (re-locking rows this
--    transaction already holds is a no-op re-entry, so the hook
--    can lock defensively without inverting anything).
-- ---------------------------------------------------------------------

-- Consent-complete wait cap (Decision 7). The cap instant
-- itself is still acquirable -- at starts_at - 15m exactly the
-- 15-minute lead rule is met -- so due means strictly past.
create function reel_private.reservation_wait_cap(
  p_app reel_private.application
) returns timestamptz language sql immutable set search_path = '' as $$
  select least(p_app.consent_complete_at + interval '24 hours',
               p_app.meeting_starts_at - interval '15 minutes');
$$;

create function reel_private.reservation_wait_due(
  p_app reel_private.application
) returns boolean language sql stable set search_path = '' as $$
  select p_app.status = 'consent_complete'
    and p_app.consent_complete_at is not null
    and clock_timestamp()
        > reel_private.reservation_wait_cap(p_app);
$$;

-- Full lock context for one application without an actor party
-- check (worker / hook paths; membership is immutable, so the
-- unlocked party read cannot be invalidated by the wait).
create function reel_private.reservation_lock_application(
  p_application uuid
) returns reel_private.application
language plpgsql volatile set search_path = '' as $$
declare v_app reel_private.application%rowtype;
begin
  select * into v_app from reel_private.application
    where id = p_application;
  if not found then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  perform reel_private.formation_lock_guards(
    reel_private.application_parties(v_app), true);
  perform 1 from reel_private.team
    where id in (v_app.applicant_team_id, v_app.target_team_id)
    order by id for update;
  perform 1 from reel_private.plan
    where id in (v_app.applicant_plan_id, v_app.target_plan_id)
    order by id for update;
  select * into v_app from reel_private.application
    where id = p_application for update;
  return v_app;
end $$;

-- Acquisition eligibility re-judged under the guard locks:
-- restricted/revoked accounts, a block anywhere among the four
-- parties, a disbanded Team, unpublished or superseded Plans,
-- a gender-condition break, a retired activity code, and loss
-- of identity qualification (PASS/face/19+/real photo/consents)
-- all keep the application waiting. Photo-disclosure OFF is
-- deliberately NOT a blocker: Decision 9 as clarified keeps the
-- in-flight application and lets consent proceed, revoking only
-- photo access and new applications. The boolean result is
-- never exposed per-person; the opponent projection stays
-- consent_in_progress while waiting.
create function reel_private.reservation_acquire_eligible(
  p_app reel_private.application
) returns boolean language plpgsql stable set search_path = '' as $$
declare v_party uuid;
declare v_reasons jsonb;
begin
  if exists (select 1 from reel_private.team t
      where t.id in (p_app.applicant_team_id, p_app.target_team_id)
        and t.state <> 'active') then
    return false;
  end if;
  if exists (
       select 1
       from unnest(reel_private.application_parties(p_app)) x
       join unnest(reel_private.application_parties(p_app)) y
         on x < y
       where reel_private.formation_pair_blocked(x, y)) then
    return false;
  end if;
  if not reel_private.application_consent_eligible(p_app) then
    return false;
  end if;
  foreach v_party in array reel_private.application_parties(p_app) loop
    v_reasons :=
      reel_private.discovery_eligibility(v_party)->'reasons';
    if exists (select 1
        from jsonb_array_elements_text(v_reasons) r
        where r <> 'PHOTO_DISCLOSURE_OFF') then
      return false;
    end if;
  end loop;
  return true;
end $$;

-- Strict FIFO among resource-conflicting waiters (Decision 11):
-- an earlier consent_complete application blocks this one only
-- when their party sets intersect AND their meeting intervals
-- overlap [start, end). Independent applications never wait on
-- each other. A waiter already past its wait cap is logically
-- expired and no longer blocks; the worker materializes it.
-- Ordering token is (consent_complete_at, id), fixed inside the
-- consent transaction under the shared party guard, so two
-- conflicting completions cannot invert their order.
create function reel_private.reservation_fifo_blocked(
  p_app reel_private.application
) returns boolean language sql stable set search_path = '' as $$
  select exists (
    select 1 from reel_private.application other
    where other.id <> p_app.id
      and other.status = 'consent_complete'
      and (other.consent_complete_at, other.id)
          < (p_app.consent_complete_at, p_app.id)
      and not reel_private.reservation_wait_due(other)
      and other.meeting_starts_at < p_app.meeting_ends_at
      and p_app.meeting_starts_at < other.meeting_ends_at
      and reel_private.application_parties(other)
          && reel_private.application_parties(p_app));
$$;

-- Active-interval overlap for any party. An expired-but-not-yet
-- released tentative still blocks: opportunistic release of
-- another application's reservation is forbidden (03 section
-- 7.3); the worker expires it in its own application
-- transaction and only then promotes waiters.
create function reel_private.reservation_interval_blocked(
  p_app reel_private.application
) returns boolean language sql stable set search_path = '' as $$
  select exists (
    select 1 from reel_private.participant_reservation pr
    where pr.application_id <> p_app.id
      and pr.status in ('tentative', 'confirmed')
      and pr.account_id
          = any (reel_private.application_parties(p_app))
      and pr.during && tstzrange(
            p_app.meeting_starts_at, p_app.meeting_ends_at, '[)'));
$$;

-- ---------------------------------------------------------------------
-- 3. The acquisition attempt. Caller holds the canonical lock
--    set (consent decide does; the worker takes it). Returns
--    'acquired' or 'waiting'; a conflict, an eligibility loss
--    or a short lead time is a wait, never a user-visible
--    error, and the conflict counterpart is never disclosed.
--    Success is atomic: application_reservation + four
--    participant rows (account_id order) + payment_pending
--    transition + revision bump + reservation notice.
-- ---------------------------------------------------------------------
create function reel_private.reservation_try_acquire(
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
  -- Decision 4 lead-time re-judgment at the acquisition
  -- instant, and the Decision 7 wait cap (the cap already
  -- implies the lead rule, but both are judged explicitly so a
  -- future cap change cannot silently drop the lead rule).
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
  -- Savepoint: the EXCLUDE constraint is the final backstop
  -- (a writer that bypassed the guard protocol, a fixture).
  -- Its violation rolls back only the reservation inserts;
  -- the consent rows and consent_complete state survive and
  -- the application waits (03 section 7.2). Deadlock (40P01)
  -- and lock timeout (55P03) are NOT caught: they abort the
  -- whole transaction for a same-key retry.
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

-- D-1 hook body: called inside the deciding transaction after
-- the consent_complete transition, with the canonical lock set
-- already held. Re-locking is a no-op re-entry and keeps the
-- hook safe for any future caller that does not hold it.
create or replace function reel_private.application_consent_completed(
  p_application uuid
) returns void language plpgsql volatile set search_path = '' as $$
begin
  perform reel_private.reservation_lock_application(p_application);
  perform reel_private.reservation_try_acquire(p_application);
end $$;

-- D-1 hook body: every non-confirmation exit from
-- consent_complete/payment_pending releases the tentative
-- reservation in the same transaction (withdraw/decline before
-- payment-pending have no reservation yet; block/disband/Plan
-- cascade and worker expiry release it here). Idempotent: no
-- active row is a no-op, so duplicate terminate/cascade paths
-- cannot double-release. Participant rows move in account_id
-- order. No notice here: the decided/reconsent result notice
-- already covers the transition, reason-free.
create or replace function reel_private.application_reservation_release(
  p_application uuid, p_reason text
) returns void language plpgsql volatile set search_path = '' as $$
declare v_status text :=
  case when p_reason = 'expired' then 'expired' else 'released' end;
declare v_reservation uuid;
begin
  update reel_private.application_reservation set
    status = v_status,
    released_at = clock_timestamp(),
    release_reason = p_reason,
    revision = revision + 1,
    updated_at = clock_timestamp()
  where application_id = p_application
    and status in ('tentative', 'confirmed')
  returning id into v_reservation;
  if v_reservation is null then
    return;
  end if;
  update reel_private.participant_reservation set
    status = v_status,
    released_at = clock_timestamp(),
    release_reason = p_reason,
    updated_at = clock_timestamp()
  where id in (
    select id from reel_private.participant_reservation
    where application_reservation_id = v_reservation
      and status in ('tentative', 'confirmed')
    order by account_id
    for update);
end $$;

-- ---------------------------------------------------------------------
-- 4. Discovery confirmed-reservation exclusion (Decision 10).
--    Only a CONFIRMED reservation overlapping the meeting
--    intersection for any member of either Team excludes the
--    Plan; tentative never does. Judged on current rows like
--    every other hard-filter predicate.
-- ---------------------------------------------------------------------
create or replace function reel_private.discovery_reservation_conflict(
  p_basis_team uuid, p_candidate_team uuid,
  p_starts_at timestamptz, p_ends_at timestamptz
) returns boolean language sql stable set search_path = '' as $$
  select exists (
    select 1
    from reel_private.participant_reservation pr
    join reel_private.team t
      on t.id in (p_basis_team, p_candidate_team)
     and pr.account_id in (t.inviter, t.accepter)
    where pr.status = 'confirmed'
      and pr.during && tstzrange(p_starts_at, p_ends_at, '[)'));
$$;

-- ---------------------------------------------------------------------
-- 5. Application DTO reservation projection. The D-1 DTO
--    hardcodes reservation:null, so the body is replaced here
--    (the .020 file is untouched) with the identical projection
--    plus the active reservation while payment_pending. A
--    consent_complete wait still projects consent_in_progress
--    with reservation:null -- the wait, its cause and the
--    conflict counterpart stay undisclosed. payment_pending is
--    a temporary reservation, never a final Meeting.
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
     or reel_private.application_consent_due(v_app) then
    v_status := 'ended';
    v_projection := 'ended';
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
  if v_app.status = 'payment_pending' then
    select jsonb_build_object(
        'state', r.status,
        'acquiredAt', r.acquired_at,
        'paymentDeadline', r.payment_deadline)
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
-- 6. Worker (PP-C-27, service-role/internal only). Canonical
--    driver protocol, one application per transaction:
--      ids := reservation_worker_candidates(limit, worker, lease)
--      for id in ids: reservation_worker_process(id, worker)
--    candidates claims leases (SKIP LOCKED, expired leases are
--    reclaimable); process re-judges every precondition under
--    the canonical lock set plus a per-application advisory
--    lock, so duplicate workers, a stale lease or a replayed
--    process call are no-ops rather than double transitions.
--    reservation_worker_run is the single-transaction batch
--    convenience for local/ops use: it selects without claiming
--    (claiming first would invert the lock order) and isolates
--    each application in a subtransaction. Phase order is
--    expiries first, then FIFO promotion attempts, so a release
--    and the promotion it enables land in the same run.
--    Operating premise: the worker runs on a short cadence
--    (<= 1 minute recommended); until it runs, a due
--    application keeps its last projection and an unreleased
--    expired tentative keeps blocking conflicting acquisition.
-- ---------------------------------------------------------------------
create function reel_private.reservation_worker_due_kind(
  p_app reel_private.application
) returns text language plpgsql stable set search_path = '' as $$
begin
  if p_app.status in ('applied', 'consenting', 'reconsent_required')
     and reel_private.application_consent_due(p_app) then
    return 'consent_expired';
  end if;
  if reel_private.reservation_wait_due(p_app) then
    return 'wait_expired';
  end if;
  if p_app.status = 'payment_pending' and exists (
       select 1 from reel_private.application_reservation r
       where r.application_id = p_app.id
         and r.status = 'tentative'
         and clock_timestamp() > r.payment_deadline) then
    return 'payment_expired';
  end if;
  if p_app.status = 'consent_complete' then
    return 'promote';
  end if;
  return null;
end $$;

create function public.reservation_worker_candidates(
  p_limit integer, p_worker_id text, p_lease_seconds integer
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_ids uuid[];
begin
  if p_limit is null or p_limit < 1 or p_limit > 500
     or p_worker_id is null
     or char_length(p_worker_id) not between 1 and 128
     or p_lease_seconds is null
     or p_lease_seconds < 1 or p_lease_seconds > 3600 then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  with due as (
    select a.id,
      case
        when a.status = 'payment_pending' then 0
        when a.status = 'consent_complete'
             and reel_private.reservation_wait_due(a) then 1
        when a.status in ('applied', 'consenting',
                          'reconsent_required') then 2
        else 3 end as phase,
      a.consent_complete_at
    from reel_private.application a
    where a.status in ('applied', 'consenting',
                       'reconsent_required', 'consent_complete',
                       'payment_pending')
      and reel_private.reservation_worker_due_kind(a) is not null
      and (a.reservation_worker_lease_until is null
           or a.reservation_worker_lease_until
              <= clock_timestamp()
           or a.reservation_worker_lease_owner = p_worker_id)
    order by phase, a.consent_complete_at nulls last, a.id
    limit p_limit
    for update of a skip locked
  ), claimed as (
    update reel_private.application a set
      reservation_worker_lease_owner = p_worker_id,
      reservation_worker_lease_until =
        clock_timestamp()
        + make_interval(secs => p_lease_seconds)
    from due where a.id = due.id
    returning a.id, due.phase, due.consent_complete_at
  )
  select coalesce(array_agg(id order by phase,
           consent_complete_at nulls last, id), '{}')
    into v_ids
  from claimed;
  return jsonb_build_object('data', jsonb_build_object(
    'applicationIds', to_jsonb(v_ids)));
end $$;

-- One application, one transaction. Expiry transitions go
-- through application_terminate, so the reservation release,
-- the result-only decided notice and the outgoing counter move
-- atomically with the status change. The payment-deadline
-- instant itself is still valid (strictly-past expires), the
-- same boundary rule as the consent deadline.
create function public.reservation_worker_process(
  p_application_id uuid, p_worker_id text
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_app reel_private.application%rowtype;
declare v_kind text;
declare v_action text;
begin
  if p_application_id is null or p_worker_id is null
     or char_length(p_worker_id) not between 1 and 128 then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  if not pg_try_advisory_xact_lock(hashtextextended(
       'reservation-worker:' || p_application_id::text, 0)) then
    return jsonb_build_object('data', jsonb_build_object(
      'applicationId', p_application_id, 'action', 'skipped'));
  end if;
  v_app := reel_private.reservation_lock_application(
    p_application_id);
  if v_app.reservation_worker_lease_owner is not null
     and v_app.reservation_worker_lease_owner <> p_worker_id
     and v_app.reservation_worker_lease_until
         > clock_timestamp() then
    return jsonb_build_object('data', jsonb_build_object(
      'applicationId', p_application_id, 'action', 'skipped',
      'status', v_app.status));
  end if;
  update reel_private.application set
    reservation_worker_lease_owner = p_worker_id,
    reservation_worker_lease_until =
      clock_timestamp() + interval '5 minutes'
  where id = v_app.id
  returning * into v_app;
  v_kind := reel_private.reservation_worker_due_kind(v_app);
  if v_kind in ('consent_expired', 'wait_expired',
                'payment_expired') then
    v_app := reel_private.application_terminate(
      v_app, 'expired', true);
    v_action := 'expired';
  elsif v_kind = 'promote' then
    v_action := reel_private.reservation_try_acquire(v_app.id);
    select * into v_app from reel_private.application
      where id = v_app.id;
  else
    v_action := 'noop';
  end if;
  update reel_private.application set
    reservation_worker_lease_owner = null,
    reservation_worker_lease_until = null
  where id = v_app.id
  returning * into v_app;
  return jsonb_build_object('data', jsonb_build_object(
    'applicationId', v_app.id, 'action', v_action,
    'status', v_app.status));
end $$;

create function public.reservation_worker_run(
  p_limit integer, p_worker_id text
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_id uuid;
declare v_result jsonb;
declare v_counts jsonb := jsonb_build_object(
  'expired', 0, 'acquired', 0, 'waiting', 0,
  'noop', 0, 'skipped', 0, 'failed', 0);
declare v_action text;
begin
  if p_limit is null or p_limit < 1 or p_limit > 500
     or p_worker_id is null
     or char_length(p_worker_id) not between 1 and 128 then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  for v_id in
    select a.id
    from reel_private.application a
    where a.status in ('applied', 'consenting',
                       'reconsent_required', 'consent_complete',
                       'payment_pending')
      and reel_private.reservation_worker_due_kind(a) is not null
    order by
      case
        when a.status = 'payment_pending' then 0
        when a.status = 'consent_complete'
             and reel_private.reservation_wait_due(a) then 1
        when a.status in ('applied', 'consenting',
                          'reconsent_required') then 2
        else 3 end,
      a.consent_complete_at nulls last, a.id
    limit p_limit
  loop
    begin
      v_result := public.reservation_worker_process(
        v_id, p_worker_id);
      v_action := v_result->'data'->>'action';
    exception when others then
      -- One application's failure (deadlock, lock timeout)
      -- rolls back only its subtransaction; the next run
      -- retries it from the same preconditions.
      v_action := 'failed';
    end;
    v_counts := jsonb_set(v_counts, array[v_action],
      to_jsonb(coalesce((v_counts->>v_action)::integer, 0) + 1));
  end loop;
  return jsonb_build_object('data', v_counts);
end $$;

-- ---------------------------------------------------------------------
-- 7. Inbox relation for kind='reservation' (the Plan and
--    Application/Consent branches from .018/.020 are preserved;
--    destination is the application id, exactly like the
--    consent kind). The acquired notice is a relation notice:
--    listable for a party while the application is active, and
--    revoked by termination, disband or a party block -- the
--    decided result notice carries the ending, reason-free.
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
  if p_kind not in ('application', 'consent', 'reservation') then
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
  select * into v_app from reel_private.application
    where id = p_destination;
  if not found
     or reel_private.application_viewer_team(v_app, p_actor)
          is null then
    return false;
  end if;
  if v_event_type = 'application.decided' then
    return true;
  end if;
  -- The acquired notice describes a live tentative reservation;
  -- a reconsent cycle that released it revokes the notice even
  -- though the application itself is still active.
  if v_event_type = 'reservation.acquired'
     and v_app.status <> 'payment_pending' then
    return false;
  end if;
  return reel_private.application_is_active(v_app.status)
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
  public.reservation_worker_candidates(integer, text, integer),
  public.reservation_worker_process(uuid, text),
  public.reservation_worker_run(integer, text)
  from public, anon, authenticated;
grant execute on function
  public.reservation_worker_candidates(integer, text, integer),
  public.reservation_worker_process(uuid, text),
  public.reservation_worker_run(integer, text)
  to service_role;
