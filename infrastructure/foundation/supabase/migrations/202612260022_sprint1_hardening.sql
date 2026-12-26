-- Sprint 1 hardening (forward-only, .001~.021 unmodified).
--
-- Audit fixes, no policy or design change:
--   AUD-S1-03 (worker starvation): promote attempts are rotated
--     behind unattempted waiters (last_worker_attempt_at
--     ordering) and every worker claim reserves a per-phase
--     quota, so a waiting head or an expiry flood cannot starve
--     the other phases. FIFO acquisition itself is unchanged:
--     reservation_try_acquire still refuses a conflicting later
--     waiter while an earlier conflicting waiter stands
--     (Decision 11); only the attempt order rotates, and an
--     independent later application was never FIFO-blocked.
--     Driver-side deadline scheduling, full-batch drain and
--     claim chunk / lease validation live in
--     reservation-worker.ts.
--   AUD-S1-05 (rate-limit durable consumption):
--     application_create / application_consent_decide return a
--     formation_error_envelope for every business error raised
--     after the rate bucket is consumed. The body runs in a
--     subtransaction that rolls back on such an error while the
--     bucket increment (and notice promotion) commits with the
--     envelope, so failed attempts durably consume budget and
--     RATE_LIMITED keeps its retryAfterSeconds. Errors before
--     consumption (validation, actor, replay authorization, the
--     create preliminary eligibility/digest shed, the decide
--     party lock) still raise the PT sqlstate and consume
--     nothing. Client contract: both transports must be handled
--     for these two RPCs; an envelope error is a confirmed
--     business failure of that attempt, stores no receipt, and
--     a same-key retry is a new attempt that consumes again
--     (a lost success response still replays from the receipt
--     without consuming). application_photo_access is
--     deliberately unchanged: its probing failures stay
--     uncharged existence-hiding PT404s.
--   P2-1 (counter lock order): cascade and create loops
--     pre-lock the outgoing-counter rows they may touch, in
--     applicant_team_id order, before locking application rows,
--     so counter locks are never taken in application-id order
--     against a concurrent cascade/create taking them in a
--     different team order.
--   P2-2 (ended/blocked DTO + replay re-authorization): a
--     terminal, consent-due, party-blocked or team-disbanded
--     application projects a result-only DTO (no opponent
--     members/photos/terms/consent detail), and idempotency
--     replay re-checks current read authorization under the
--     application lock instead of returning the stored DTO
--     projection unlocked.
-- No provider, PG or remote change.

-- ---------------------------------------------------------------------
-- 1. Worker promote-attempt rotation (AUD-S1-03).
-- ---------------------------------------------------------------------
alter table reel_private.application
  add column last_worker_attempt_at timestamptz;
create index application_promote_attempt_idx
  on reel_private.application(last_worker_attempt_at nulls first, id)
  where status = 'consent_complete';

-- Worker phase of a due application, or null when not due.
-- Phase order is the materialization priority: payment expiry,
-- wait-cap expiry, consent expiry, promote. The quota in
-- reservation_worker_select reserves slots for every phase, so
-- priority orders the backfill without letting one phase's
-- flood occupy the whole claim.
create function reel_private.reservation_worker_phase(
  p_app reel_private.application
) returns integer language sql stable set search_path = '' as $$
  select case reel_private.reservation_worker_due_kind(p_app)
    when 'payment_expired' then 0
    when 'wait_expired' then 1
    when 'consent_expired' then 2
    when 'promote' then 3
  end;
$$;

-- Quota selection shared by candidates (claiming, SKIP LOCKED,
-- lease-filtered) and the single-transaction run convenience
-- (unlocked snapshot; process re-judges everything). First pass
-- reserves ceil(limit/4) slots per phase; the backfill pass
-- then fills any remaining slots in phase order, so a claim is
-- partial only when the eligible due set is exhausted (the
-- driver drain relies on that). Promote rows order by
-- last_worker_attempt_at nulls first: a waiter the worker just
-- attempted and left waiting rotates behind every unattempted
-- or older-attempted waiter, which is the retry backoff --
-- bounded by the worker cadence, with no hard exclusion that
-- could delay promotion after a release or an expiry in the
-- same run. Expiry phases keep their .021 order and are never
-- delayed by a promote attempt timestamp: a waiter crossing
-- its wait cap becomes phase 1 and is selected on expiry
-- priority regardless of last_worker_attempt_at.
create function reel_private.reservation_worker_select(
  p_limit integer, p_worker_id text, p_claim boolean
) returns uuid[] language plpgsql volatile set search_path = '' as $$
declare v_quota integer := greatest(1, ceil(p_limit / 4.0)::integer);
declare v_ids uuid[] := '{}';
declare v_phases integer[] := '{}';
declare v_chunk uuid[];
declare v_pass integer;
declare v_phase integer;
declare v_take integer;
begin
  for v_pass in 1..2 loop
    -- Quota pass reserves promote first, then expiries in
    -- priority order: with limit < 4 not every phase can be
    -- reserved, and promote (the phase expiry priority would
    -- otherwise starve) must not be the one squeezed out.
    -- Backfill follows materialization priority.
    foreach v_phase in array case when v_pass = 1
        then array[3, 0, 1, 2] else array[0, 1, 2, 3] end
    loop
      v_take := case when v_pass = 1
        then least(v_quota, p_limit - cardinality(v_ids))
        else p_limit - cardinality(v_ids) end;
      if v_take <= 0 then
        continue;
      end if;
      if p_claim then
        select coalesce(array_agg(id order by
            case when v_phase = 3
              then last_worker_attempt_at end nulls first,
            consent_complete_at nulls last, id), '{}')
          into v_chunk
        from (
          select a.id, a.last_worker_attempt_at,
            a.consent_complete_at
          from reel_private.application a
          where a.status in ('applied', 'consenting',
                             'reconsent_required',
                             'consent_complete', 'payment_pending')
            and reel_private.reservation_worker_phase(a) = v_phase
            and not (a.id = any (v_ids))
            and (a.reservation_worker_lease_until is null
                 or a.reservation_worker_lease_until
                    <= clock_timestamp()
                 or a.reservation_worker_lease_owner = p_worker_id)
          order by
            case when v_phase = 3
              then a.last_worker_attempt_at end nulls first,
            a.consent_complete_at nulls last, a.id
          limit v_take
          for update of a skip locked
        ) picked;
      else
        select coalesce(array_agg(id order by
            case when v_phase = 3
              then last_worker_attempt_at end nulls first,
            consent_complete_at nulls last, id), '{}')
          into v_chunk
        from (
          select a.id, a.last_worker_attempt_at,
            a.consent_complete_at
          from reel_private.application a
          where a.status in ('applied', 'consenting',
                             'reconsent_required',
                             'consent_complete', 'payment_pending')
            and reel_private.reservation_worker_phase(a) = v_phase
            and not (a.id = any (v_ids))
          order by
            case when v_phase = 3
              then a.last_worker_attempt_at end nulls first,
            a.consent_complete_at nulls last, a.id
          limit v_take
        ) picked;
      end if;
      v_ids := v_ids || v_chunk;
      v_phases := v_phases
        || array_fill(v_phase, array[cardinality(v_chunk)]);
    end loop;
  end loop;
  -- Return in phase order (expiries processed before promotes
  -- inside one chunk, so a release and the promotion it enables
  -- land in the same chunk); selection order breaks ties, which
  -- keeps each phase's own ordering.
  select coalesce(array_agg(id order by phase, ord), '{}')
    into v_ids
  from unnest(v_ids, v_phases) with ordinality as t(id, phase, ord);
  return v_ids;
end $$;

create or replace function public.reservation_worker_candidates(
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
  v_ids := reel_private.reservation_worker_select(
    p_limit, p_worker_id, true);
  update reel_private.application a set
    reservation_worker_lease_owner = p_worker_id,
    reservation_worker_lease_until =
      clock_timestamp() + make_interval(secs => p_lease_seconds)
  where a.id = any (v_ids);
  return jsonb_build_object('data', jsonb_build_object(
    'applicationIds', to_jsonb(v_ids)));
end $$;

-- One application, one transaction (as .021), plus the promote
-- attempt timestamp that rotates a still-waiting application
-- behind unattempted waiters in later claims. The timestamp is
-- written only for a promote attempt: expiry materialization
-- and a fresh consent completion are never backoff-delayed.
create or replace function public.reservation_worker_process(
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
    update reel_private.application set
      last_worker_attempt_at = clock_timestamp()
    where id = v_app.id
    returning * into v_app;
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

create or replace function public.reservation_worker_run(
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
  foreach v_id in array reel_private.reservation_worker_select(
      p_limit, null, false)
  loop
    begin
      v_result := public.reservation_worker_process(
        v_id, p_worker_id);
      v_action := v_result->'data'->>'action';
    exception when others then
      v_action := 'failed';
    end;
    v_counts := jsonb_set(v_counts, array[v_action],
      to_jsonb(coalesce((v_counts->>v_action)::integer, 0) + 1));
  end loop;
  return jsonb_build_object('data', v_counts);
end $$;

-- A fresh consent completion (including a reconsent cycle)
-- starts with no promote attempt history, so the new waiter is
-- not rotated behind waiters attempted in a previous cycle.
create or replace function reel_private.application_consent_completed(
  p_application uuid
) returns void language plpgsql volatile set search_path = '' as $$
begin
  perform reel_private.reservation_lock_application(p_application);
  update reel_private.application set
    last_worker_attempt_at = null
  where id = p_application;
  perform reel_private.reservation_try_acquire(p_application);
end $$;

-- ---------------------------------------------------------------------
-- 2. Counter lock order (P2-1). The counter trigger takes the
--    applicant Team's counter row lock on every active ->
--    terminal transition and on insert. A loop terminating
--    applications in id order therefore used to take counter
--    locks in arbitrary team order, deadlocking against a
--    concurrent loop over an overlapping team set. Every loop
--    now pre-locks the counter rows it may touch in
--    applicant_team_id order before locking any application
--    row. Single-application paths (decide/withdraw/get/worker
--    process) take at most one counter row and already hold
--    the guard/Team/Plan locks that serialize them against the
--    cascades (plan row for a Plan change, party guards for a
--    block, Team row for a disband), so their order is safe.
-- ---------------------------------------------------------------------
create function reel_private.application_counter_prelock(
  p_team_ids uuid[]
) returns void language plpgsql volatile set search_path = '' as $$
begin
  -- Materialize missing rows in the same sorted order so the
  -- FOR UPDATE below always has a row to lock; a zero row is
  -- the counter's neutral state and the trigger's upsert
  -- increments it exactly as before.
  insert into reel_private.application_outgoing_counter(
      applicant_team_id, active_count)
    select distinct t, 0
    from unnest(coalesce(p_team_ids, '{}')) t
    where t is not null
    order by t
    on conflict (applicant_team_id) do nothing;
  perform 1 from reel_private.application_outgoing_counter
    where applicant_team_id = any (coalesce(p_team_ids, '{}'))
    order by applicant_team_id
    for update;
end $$;

create or replace function reel_private.plan_version_superseded(
  p_plan uuid, p_old_version uuid, p_new_version uuid
) returns void language plpgsql volatile set search_path = '' as $$
declare v_app reel_private.application%rowtype;
declare v_terms jsonb;
begin
  perform reel_private.application_counter_prelock(array(
    select distinct applicant_team_id
    from reel_private.application
    where (applicant_plan_id = p_plan or target_plan_id = p_plan)
      and reel_private.application_is_active(status)));
  for v_app in
    select * from reel_private.application
    where (applicant_plan_id = p_plan or target_plan_id = p_plan)
      and reel_private.application_is_active(status)
    order by id
    for update
  loop
    if reel_private.application_consent_due(v_app) then
      perform reel_private.application_terminate(
        v_app, 'expired', false);
      continue;
    end if;
    if p_new_version is null then
      perform reel_private.application_terminate(
        v_app, 'invalidated', false);
      continue;
    end if;
    v_terms := reel_private.meeting_terms(
      case when v_app.applicant_plan_id = p_plan then p_new_version
        else (select current_version_id from reel_private.plan
              where id = v_app.applicant_plan_id) end,
      case when v_app.target_plan_id = p_plan then p_new_version
        else (select current_version_id from reel_private.plan
              where id = v_app.target_plan_id) end);
    if v_terms is null
       or (v_terms->>'meetingStartsAt')::timestamptz
            <= clock_timestamp() then
      perform reel_private.application_terminate(
        v_app, 'invalidated', false);
      continue;
    end if;
    if v_app.status in ('consent_complete', 'payment_pending') then
      perform reel_private.application_reservation_release(
        v_app.id, 'reconsent_required');
    end if;
    update reel_private.application set
      applicant_plan_version_id = case
        when applicant_plan_id = p_plan then p_new_version
        else (select current_version_id from reel_private.plan
              where id = applicant_plan_id) end,
      target_plan_version_id = case
        when target_plan_id = p_plan then p_new_version
        else (select current_version_id from reel_private.plan
              where id = target_plan_id) end,
      meeting_starts_at =
        (v_terms->>'meetingStartsAt')::timestamptz,
      meeting_ends_at = (v_terms->>'meetingEndsAt')::timestamptz,
      meeting_region_code = v_terms->>'regionCode',
      meeting_activity_codes = array(
        select e #>> '{}'
        from jsonb_array_elements(v_terms->'activityCodes') e),
      terms_digest = v_terms->>'termsDigest',
      consent_generation = consent_generation + 1,
      status = 'reconsent_required',
      consent_complete_at = null,
      consent_deadline = least(consent_deadline,
        (v_terms->>'meetingStartsAt')::timestamptz),
      revision = revision + 1,
      updated_at = clock_timestamp()
    where id = v_app.id
    returning * into v_app;
    perform reel_private.application_notify_unlocked(
      v_app, 'application.reconsent_required',
      reel_private.application_parties(v_app), 'consent');
  end loop;
end $$;

create or replace function reel_private.application_block_cascade()
returns trigger language plpgsql volatile set search_path = '' as $$
declare v_app reel_private.application%rowtype;
begin
  perform reel_private.application_counter_prelock(array(
    select distinct a.applicant_team_id
    from reel_private.application a
    where reel_private.application_is_active(a.status)
      and new.blocker = any (reel_private.application_parties(a))
      and new.blocked = any (reel_private.application_parties(a))));
  for v_app in
    select a.* from reel_private.application a
    where reel_private.application_is_active(a.status)
      and new.blocker = any (reel_private.application_parties(a))
      and new.blocked = any (reel_private.application_parties(a))
    order by a.id
    for update of a
  loop
    perform reel_private.application_terminate(
      v_app, 'invalidated', false);
  end loop;
  return new;
end $$;

create or replace function reel_private.application_team_disband_cascade()
returns trigger language plpgsql volatile set search_path = '' as $$
declare v_app reel_private.application%rowtype;
begin
  perform reel_private.application_counter_prelock(array(
    select distinct applicant_team_id
    from reel_private.application
    where (applicant_team_id = new.id or target_team_id = new.id)
      and reel_private.application_is_active(status)));
  for v_app in
    select * from reel_private.application
    where (applicant_team_id = new.id or target_team_id = new.id)
      and reel_private.application_is_active(status)
    order by id
    for update
  loop
    perform reel_private.application_terminate(
      v_app, 'invalidated', false);
  end loop;
  return new;
end $$;

-- ---------------------------------------------------------------------
-- 3. Result-only DTO for ended / blocked applications (P2-2).
--    Decision 6 already limits the opponent projection of an
--    ending to the result; the DTO now matches it in full: once
--    an application is terminal, consent-due, party-blocked or
--    either Team is disbanded, no opponent member, photo, terms
--    or consent detail is projected to either side. The field
--    set is unchanged (clients keep one DTO shape); detail
--    fields are null/empty. Safety block/report addressing by
--    slot only ever applied to an active application, so the
--    empty opponentMembers of an ended DTO removes no live
--    capability. An active, unblocked application projects
--    exactly as .021.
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
  if v_app.status = 'payment_pending' then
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
-- 4. Rate-limit envelope conversion (AUD-S1-05) and replay
--    re-authorization (P2-2). The public wrappers keep every
--    pre-consumption check raising exactly as .020 (validation,
--    actor, replay, preliminary shed, party lock), consume the
--    bucket, and run the post-consumption body (the *_impl
--    functions) in a subtransaction: a business error rolls the
--    body back and returns formation_error_envelope, so the
--    bucket increment commits and the attempt is durably
--    charged. An error with no error_taxonomy row (deadlock,
--    lock timeout, internal failure) is re-raised unchanged and
--    rolls the whole transaction back for a same-key retry.
-- ---------------------------------------------------------------------
create function reel_private.application_error_envelope(
  p_sqlstate text, p_code text,
  p_retry_after_seconds integer default null
) returns jsonb language plpgsql volatile set search_path = '' as $$
declare v_status integer;
begin
  select http_status into v_status
  from reel_private.error_taxonomy
  where sqlstate = p_sqlstate and message_code = p_code;
  if not found then
    return null;
  end if;
  return reel_private.formation_error_envelope(
    p_code, v_status, p_retry_after_seconds);
end $$;

-- Post-consumption application_create body. The caller holds
-- the party guards and both Team/Plan rows and has consumed
-- the actor bucket; every raise here becomes an envelope in
-- the wrapper with this subtransaction rolled back.
create function reel_private.application_create_impl(
  p_actor uuid, p_my_team uuid, p_opp_team uuid,
  p_my_plan_id uuid, p_opponent_plan_id uuid,
  p_terms_digest text, p_idempotency_key uuid, p_canonical text
) returns jsonb language plpgsql volatile set search_path = '' as $$
declare v_my_team_row reel_private.team%rowtype;
declare v_opp_team_row reel_private.team%rowtype;
declare v_existing reel_private.application%rowtype;
declare v_due reel_private.application%rowtype;
declare v_terms jsonb;
declare v_now timestamptz;
declare v_count integer;
declare v_app reel_private.application%rowtype;
begin
  select * into v_my_team_row from reel_private.team
    where id = p_my_team;
  select * into v_opp_team_row from reel_private.team
    where id = p_opp_team;
  -- P2-1: both Teams' counter rows, sorted, before the
  -- existing-pair and due-expiry loops can terminate anything.
  perform reel_private.application_counter_prelock(
    array[p_my_team, p_opp_team]);
  select * into v_existing from reel_private.application
    where pair_low_plan_id = least(p_my_plan_id, p_opponent_plan_id)
      and pair_high_plan_id = greatest(p_my_plan_id, p_opponent_plan_id)
      and reel_private.application_is_active(status)
    for update;
  if found then
    v_existing := reel_private.application_expire_if_due(
      v_existing, true);
    if reel_private.application_is_active(v_existing.status) then
      raise sqlstate 'PT409' using message = 'INVALID_STATE';
    end if;
  end if;
  if not reel_private.discovery_pair_eligible(
       p_my_plan_id, p_opponent_plan_id) then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  v_terms := reel_private.meeting_terms(
    (select current_version_id from reel_private.plan
     where id = p_my_plan_id),
    (select current_version_id from reel_private.plan
     where id = p_opponent_plan_id));
  if v_terms is null then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  if v_terms->>'termsDigest' is distinct from p_terms_digest then
    raise sqlstate 'PT409' using message = 'TERMS_CHANGED';
  end if;
  for v_due in
    select * from reel_private.application a
    where a.applicant_team_id = p_my_team
      and reel_private.application_consent_due(a)
    order by a.id
    for update
  loop
    perform reel_private.application_expire_if_due(v_due, false);
  end loop;
  select active_count into v_count
  from reel_private.application_outgoing_counter
  where applicant_team_id = p_my_team
  for update;
  if coalesce(v_count, 0) >= 10 then
    raise sqlstate 'PT409' using message = 'QUOTA_EXCEEDED';
  end if;
  v_now := clock_timestamp();
  begin
    insert into reel_private.application(
        applicant_team_id, applicant_plan_id,
        applicant_plan_version_id, target_team_id, target_plan_id,
        target_plan_version_id, applicant_account_id,
        meeting_starts_at, meeting_ends_at, meeting_region_code,
        meeting_activity_codes, terms_digest, status,
        consent_deadline, created_at, updated_at)
      values (
        p_my_team, p_my_plan_id,
        (select current_version_id from reel_private.plan
         where id = p_my_plan_id),
        p_opp_team, p_opponent_plan_id,
        (select current_version_id from reel_private.plan
         where id = p_opponent_plan_id),
        p_actor,
        (v_terms->>'meetingStartsAt')::timestamptz,
        (v_terms->>'meetingEndsAt')::timestamptz,
        v_terms->>'regionCode',
        array(select e #>> '{}'
              from jsonb_array_elements(v_terms->'activityCodes') e),
        p_terms_digest, 'applied',
        least(v_now + interval '24 hours',
              (v_terms->>'meetingStartsAt')::timestamptz),
        v_now, v_now)
      returning * into v_app;
  exception when unique_violation then
    raise sqlstate 'PT409' using message = 'INVALID_STATE';
  end;
  insert into reel_private.application_consent(
      application_id, account_id, team_id, decision, terms_digest,
      consent_generation)
    values (v_app.id, p_actor, p_my_team, 'consent',
      p_terms_digest, v_app.consent_generation);
  perform reel_private.application_notify(
    v_app, 'application.received',
    array[v_opp_team_row.inviter, v_opp_team_row.accepter],
    'application');
  perform reel_private.application_notify(
    v_app, 'application.created',
    array[case when p_actor = v_my_team_row.inviter
      then v_my_team_row.accepter else v_my_team_row.inviter end],
    'application');
  perform reel_private.receipt_store(
    p_actor, 'application_create', p_opponent_plan_id,
    p_idempotency_key, p_canonical,
    jsonb_build_object('applicationId', v_app.id));
  perform reel_private.formation_operation_record(
    'application_create', v_app.id, p_idempotency_key);
  return jsonb_build_object('data',
    reel_private.application_dto(v_app.id, p_actor));
end $$;

create or replace function public.application_create(
  p_my_plan_id uuid, p_opponent_plan_id uuid,
  p_terms_digest text, p_idempotency_key uuid
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_my_team uuid;
declare v_my_team_row reel_private.team%rowtype;
declare v_opp_plan reel_private.plan%rowtype;
declare v_opp_team_row reel_private.team%rowtype;
declare v_canonical text;
declare v_replay jsonb;
declare v_rate jsonb;
declare v_terms jsonb;
declare v_state text;
declare v_dto jsonb;
declare v_sqlstate text;
declare v_message text;
declare v_envelope jsonb;
begin
  if p_my_plan_id is null or p_opponent_plan_id is null
     or p_terms_digest is null
     or p_terms_digest !~ '^[0-9a-f]{64}$'
     or p_idempotency_key is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  v_my_team := reel_private.plan_team_of(v_actor, p_my_plan_id);
  select * into v_opp_plan from reel_private.plan
    where id = p_opponent_plan_id;
  if not found or v_opp_plan.team_id = v_my_team then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  select * into v_my_team_row from reel_private.team
    where id = v_my_team;
  select * into v_opp_team_row from reel_private.team
    where id = v_opp_plan.team_id;
  v_canonical := normalize(jsonb_build_array(
    p_my_plan_id, p_opponent_plan_id, p_terms_digest)::text, NFC);
  v_replay := reel_private.receipt_lookup(
    v_actor, 'application_create', p_opponent_plan_id,
    p_idempotency_key, v_canonical);
  if v_replay is not null then
    -- P2-2 replay re-authorization: the stored result is
    -- re-read under the full application lock with current
    -- account state, and the DTO itself shrinks when the
    -- application has since ended or a party block landed.
    perform reel_private.application_lock(
      v_actor, (v_replay->>'applicationId')::uuid);
    select account_state into v_state from reel_private.user_account
      where id = v_actor;
    if v_state = 'deletion_pending' then
      raise sqlstate 'PT403' using message = 'ACCOUNT_RESTRICTED';
    end if;
    v_dto := reel_private.application_dto(
      (v_replay->>'applicationId')::uuid, v_actor);
    if v_dto is null then
      raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
    end if;
    return jsonb_build_object('data', v_dto);
  end if;
  -- Preliminary unlocked shed, unchanged from .020: ineligible
  -- or stale-digest attempts raise before occupying the
  -- opponent locks and before consuming rate budget.
  if not reel_private.discovery_pair_eligible(
       p_my_plan_id, p_opponent_plan_id) then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  v_terms := reel_private.meeting_terms(
    (select current_version_id from reel_private.plan
     where id = p_my_plan_id),
    (select current_version_id from reel_private.plan
     where id = p_opponent_plan_id));
  if v_terms is null then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  if v_terms->>'termsDigest' is distinct from p_terms_digest then
    raise sqlstate 'PT409' using message = 'TERMS_CHANGED';
  end if;
  perform reel_private.formation_lock_guards(
    array[v_my_team_row.inviter, v_my_team_row.accepter,
          v_opp_team_row.inviter, v_opp_team_row.accepter], true);
  perform reel_private.application_notice_promote(v_actor);
  perform 1 from reel_private.team
    where id in (v_my_team, v_opp_plan.team_id)
    order by id for update;
  perform 1 from reel_private.plan
    where id in (p_my_plan_id, p_opponent_plan_id)
    order by id for update;
  -- A concurrent same-key create may have committed while this
  -- call waited on the guards: replay it instead of consuming
  -- budget and failing on the symmetric duplicate.
  v_replay := reel_private.receipt_lookup(
    v_actor, 'application_create', p_opponent_plan_id,
    p_idempotency_key, v_canonical);
  if v_replay is not null then
    perform reel_private.application_lock(
      v_actor, (v_replay->>'applicationId')::uuid);
    select account_state into v_state from reel_private.user_account
      where id = v_actor;
    if v_state = 'deletion_pending' then
      raise sqlstate 'PT403' using message = 'ACCOUNT_RESTRICTED';
    end if;
    v_dto := reel_private.application_dto(
      (v_replay->>'applicationId')::uuid, v_actor);
    if v_dto is null then
      raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
    end if;
    return jsonb_build_object('data', v_dto);
  end if;
  v_rate := reel_private.formation_rate_consume(
    'application_create_actor',
    reel_private.formation_rate_subject(v_actor::text));
  if not coalesce((v_rate->>'allowed')::boolean, false) then
    return reel_private.formation_error_envelope(
      'RATE_LIMITED', 429,
      (v_rate->>'retryAfterSeconds')::integer);
  end if;
  begin
    return reel_private.application_create_impl(
      v_actor, v_my_team, v_opp_plan.team_id,
      p_my_plan_id, p_opponent_plan_id,
      p_terms_digest, p_idempotency_key, v_canonical);
  exception when others then
    get stacked diagnostics
      v_sqlstate = returned_sqlstate, v_message = message_text;
    v_envelope := reel_private.application_error_envelope(
      v_sqlstate, v_message);
    if v_envelope is null then
      raise;
    end if;
    return v_envelope;
  end;
end $$;

-- Post-consumption application_consent_decide body. The caller
-- holds the application lock context and has consumed the
-- actor bucket; raises become envelopes in the wrapper.
create function reel_private.application_consent_decide_impl(
  p_actor uuid, p_application_id uuid, p_decision text,
  p_terms_digest text, p_idempotency_key uuid,
  p_canonical text, p_my_team uuid
) returns jsonb language plpgsql volatile set search_path = '' as $$
declare v_app reel_private.application%rowtype;
declare v_valid uuid[];
declare v_state text;
begin
  select * into v_app from reel_private.application
    where id = p_application_id for update;
  select account_state into v_state from reel_private.user_account
    where id = p_actor;
  if v_state = 'deletion_pending' then
    raise sqlstate 'PT403' using message = 'ACCOUNT_RESTRICTED';
  end if;
  if reel_private.application_is_terminal(v_app.status) then
    raise sqlstate 'PT409' using message = 'INVALID_STATE';
  end if;
  if reel_private.application_consent_due(v_app) then
    v_app := reel_private.application_expire_if_due(v_app, true);
    perform reel_private.receipt_store(
      p_actor, 'application_consent_decide', p_application_id,
      p_idempotency_key, p_canonical,
      jsonb_build_object('applicationId', v_app.id));
    perform reel_private.formation_operation_record(
      'application_consent_decide', v_app.id, p_idempotency_key);
    return jsonb_build_object('data',
      reel_private.application_dto(v_app.id, p_actor));
  end if;
  if v_app.status = 'payment_pending' then
    raise sqlstate 'PT409' using message = 'INVALID_STATE';
  end if;
  if exists (select 1 from reel_private.team t
      where t.id in (v_app.applicant_team_id, v_app.target_team_id)
        and t.state <> 'active')
     or exists (
       select 1
       from unnest(reel_private.application_parties(v_app)) x
       join unnest(reel_private.application_parties(v_app)) y
         on x < y
       where reel_private.formation_pair_blocked(x, y)) then
    v_app := reel_private.application_terminate(
      v_app, 'invalidated', true);
    perform reel_private.receipt_store(
      p_actor, 'application_consent_decide', p_application_id,
      p_idempotency_key, p_canonical,
      jsonb_build_object('applicationId', v_app.id));
    perform reel_private.formation_operation_record(
      'application_consent_decide', v_app.id, p_idempotency_key);
    return jsonb_build_object('data',
      reel_private.application_dto(v_app.id, p_actor));
  end if;
  if p_decision = 'consent' then
    if v_state <> 'normal' then
      raise sqlstate 'PT403' using message = 'ACCOUNT_RESTRICTED';
    end if;
    if p_terms_digest is distinct from v_app.terms_digest then
      raise sqlstate 'PT409' using message = 'TERMS_CHANGED';
    end if;
    if not reel_private.application_consent_eligible(v_app) then
      raise sqlstate 'PT409' using message = 'INVALID_STATE';
    end if;
    insert into reel_private.application_consent(
        application_id, account_id, team_id, decision, terms_digest,
        consent_generation)
      values (v_app.id, p_actor, p_my_team, 'consent',
        p_terms_digest, v_app.consent_generation)
      on conflict (application_id, account_id, consent_generation)
      do nothing;
    v_valid := reel_private.application_valid_consents(v_app);
    if v_app.status = 'consent_complete' then
      null;
    elsif cardinality(v_valid) >= 4 then
      update reel_private.application set
        status = 'consent_complete',
        consent_complete_at = clock_timestamp(),
        updated_at = clock_timestamp()
      where id = v_app.id
      returning * into v_app;
      perform reel_private.application_notify(
        v_app, 'application.consent_complete',
        reel_private.application_parties(v_app), 'consent');
      perform reel_private.application_consent_completed(v_app.id);
      select * into v_app from reel_private.application
        where id = v_app.id;
    elsif v_app.status = 'applied' then
      update reel_private.application set
        status = 'consenting',
        updated_at = clock_timestamp()
      where id = v_app.id
      returning * into v_app;
    end if;
  else
    insert into reel_private.application_consent(
        application_id, account_id, team_id, decision, terms_digest,
        consent_generation)
      values (v_app.id, p_actor, p_my_team, p_decision,
        v_app.terms_digest, v_app.consent_generation)
      on conflict (application_id, account_id, consent_generation)
      do update set decision = excluded.decision,
        terms_digest = excluded.terms_digest,
        decided_at = clock_timestamp();
    v_app := reel_private.application_terminate(
      v_app,
      case when p_decision = 'decline'
        then 'declined' else 'withdrawn' end,
      true);
  end if;
  perform reel_private.receipt_store(
    p_actor, 'application_consent_decide', p_application_id,
    p_idempotency_key, p_canonical,
    jsonb_build_object('applicationId', v_app.id));
  perform reel_private.formation_operation_record(
    'application_consent_decide', v_app.id, p_idempotency_key);
  return jsonb_build_object('data',
    reel_private.application_dto(v_app.id, p_actor));
end $$;

create or replace function public.application_consent_decide(
  p_application_id uuid, p_decision text, p_terms_digest text,
  p_idempotency_key uuid
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_app reel_private.application%rowtype;
declare v_my_team uuid;
declare v_canonical text;
declare v_replay jsonb;
declare v_rate jsonb;
declare v_state text;
declare v_dto jsonb;
declare v_sqlstate text;
declare v_message text;
declare v_envelope jsonb;
begin
  if p_application_id is null or p_idempotency_key is null
     or p_decision is null
     or p_decision not in ('consent', 'decline', 'withdraw')
     or p_terms_digest is null
     or p_terms_digest !~ '^[0-9a-f]{64}$' then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  v_app := reel_private.application_lock(v_actor, p_application_id);
  v_my_team := reel_private.application_viewer_team(v_app, v_actor);
  v_canonical := normalize(jsonb_build_array(
    p_application_id, p_decision, p_terms_digest)::text, NFC);
  v_replay := reel_private.receipt_lookup(
    v_actor, 'application_consent_decide', p_application_id,
    p_idempotency_key, v_canonical);
  if v_replay is not null then
    select account_state into v_state from reel_private.user_account
      where id = v_actor;
    if v_state = 'deletion_pending' then
      raise sqlstate 'PT403' using message = 'ACCOUNT_RESTRICTED';
    end if;
    v_dto := reel_private.application_dto(p_application_id, v_actor);
    if v_dto is null then
      raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
    end if;
    return jsonb_build_object('data', v_dto);
  end if;
  v_rate := reel_private.formation_rate_consume(
    'application_consent_actor',
    reel_private.formation_rate_subject(v_actor::text));
  if not coalesce((v_rate->>'allowed')::boolean, false) then
    return reel_private.formation_error_envelope(
      'RATE_LIMITED', 429,
      (v_rate->>'retryAfterSeconds')::integer);
  end if;
  begin
    return reel_private.application_consent_decide_impl(
      v_actor, p_application_id, p_decision, p_terms_digest,
      p_idempotency_key, v_canonical, v_my_team);
  exception when others then
    get stacked diagnostics
      v_sqlstate = returned_sqlstate, v_message = message_text;
    v_envelope := reel_private.application_error_envelope(
      v_sqlstate, v_message);
    if v_envelope is null then
      raise;
    end if;
    return v_envelope;
  end;
end $$;

-- Withdraw replay re-authorization parity (P2-2): the replay
-- DTO is re-read under the application lock the function
-- already holds, with current account state, and a null DTO
-- (no longer a party) is existence-hidden instead of
-- returning data:null. Withdraw has no rate bucket and keeps
-- raising PT errors.
create or replace function public.application_withdraw(
  p_application_id uuid, p_idempotency_key uuid
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_app reel_private.application%rowtype;
declare v_canonical text;
declare v_replay jsonb;
declare v_state text;
declare v_dto jsonb;
begin
  if p_application_id is null or p_idempotency_key is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  v_app := reel_private.application_lock(v_actor, p_application_id);
  v_canonical := normalize(
    jsonb_build_array(p_application_id)::text, NFC);
  v_replay := reel_private.receipt_lookup(
    v_actor, 'application_withdraw', p_application_id,
    p_idempotency_key, v_canonical);
  select account_state into v_state from reel_private.user_account
    where id = v_actor;
  if v_state = 'deletion_pending' then
    raise sqlstate 'PT403' using message = 'ACCOUNT_RESTRICTED';
  end if;
  if v_replay is not null then
    v_dto := reel_private.application_dto(p_application_id, v_actor);
    if v_dto is null then
      raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
    end if;
    return jsonb_build_object('data', v_dto);
  end if;
  if reel_private.application_viewer_team(v_app, v_actor)
       is distinct from v_app.applicant_team_id then
    raise sqlstate 'PT403' using message = 'FORBIDDEN';
  end if;
  if v_app.status = 'withdrawn' then
    perform reel_private.receipt_store(
      v_actor, 'application_withdraw', p_application_id,
      p_idempotency_key, v_canonical,
      jsonb_build_object('applicationId', v_app.id));
    return jsonb_build_object('data',
      reel_private.application_dto(v_app.id, v_actor));
  end if;
  if reel_private.application_is_terminal(v_app.status)
     or v_app.status = 'payment_pending' then
    raise sqlstate 'PT409' using message = 'INVALID_STATE';
  end if;
  v_app := reel_private.application_expire_if_due(v_app, true);
  if not reel_private.application_is_terminal(v_app.status) then
    v_app := reel_private.application_terminate(
      v_app, 'withdrawn', true);
  end if;
  perform reel_private.receipt_store(
    v_actor, 'application_withdraw', p_application_id,
    p_idempotency_key, v_canonical,
    jsonb_build_object('applicationId', v_app.id));
  perform reel_private.formation_operation_record(
    'application_withdraw', v_app.id, p_idempotency_key);
  return jsonb_build_object('data',
    reel_private.application_dto(v_app.id, v_actor));
end $$;

revoke all on all tables in schema reel_private
  from public, anon, authenticated, service_role;
revoke execute on all functions in schema reel_private
  from public, anon, authenticated, service_role;
revoke execute on function
  public.application_create(uuid, uuid, text, uuid),
  public.application_consent_decide(uuid, text, text, uuid),
  public.application_withdraw(uuid, uuid)
  from public, anon, service_role;
grant execute on function
  public.application_create(uuid, uuid, text, uuid),
  public.application_consent_decide(uuid, text, text, uuid),
  public.application_withdraw(uuid, uuid)
  to authenticated;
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
