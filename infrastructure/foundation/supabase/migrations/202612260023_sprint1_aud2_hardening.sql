-- Sprint 1 AUD2 hardening (forward-only, .001~.022 unmodified).
--
-- Audit fixes, no policy or design change:
--   AUD2-02 (rate-limit lock boundary): .022 consumed the
--     application_create / application_consent_decide rate
--     bucket only after taking the opponent party guards
--     (exclusive) and the Team/Plan/application row locks, so
--     a rate-limited request still queued on -- and briefly
--     held -- the opponent's canonical lock set before being
--     refused. Both wrappers now consume before any opponent
--     lock: create after the preliminary eligibility/digest
--     shed, decide after an unlocked party check. A limited
--     request therefore touches only its own actor bucket row
--     (plus the receipt advisory lock) and never waits on or
--     holds opponent locks. Receipt replay stays free and
--     pre-consumption: receipt_lookup's advisory lock
--     serializes a concurrent same-key attempt behind the
--     first, so the duplicate replays from the committed
--     receipt at the first lookup instead of consuming.
--     Existence hiding is unchanged: a non-party decide and an
--     ineligible/stale-digest create still raise PT404/PT409
--     before consumption, and only an already-authorized party
--     can observe RATE_LIMITED. Post-consumption bodies, the
--     envelope conversion and durable bucket charging are
--     exactly as .022. Lock order: receipt advisory -> actor
--     bucket row -> canonical guards/Teams/Plans/application.
--     Only these two wrappers consume their scopes, always in
--     this order, so no path holds the bucket while waiting
--     on a lock whose holder waits on the same bucket.
--   AUD2-03 (worker quota starvation): .022 reserved
--     ceil(limit/4) slots per phase in fixed [promote,
--     payment, wait, consent] order, so at limit 5/6/9 the
--     consent-expiry phase received no slot at all (and at
--     limit 1/2/3 whole expiry phases were excluded) for as
--     long as the earlier phases kept a backlog. The quota is
--     now exact: floor(limit/4) per phase plus one extra slot
--     for limit % 4 phases, with the extra slots rotating
--     across claims via a sequence cursor. Every phase is
--     guaranteed floor(limit/4) slots per claim, and at
--     limit < 4 -- where one claim cannot cover four phases
--     -- the rotating cursor bounds any phase's exclusion to
--     at most 3 consecutive claims under a sustained backlog.
--     Backfill, phase return order, promote-attempt rotation
--     and strict FIFO acquisition are unchanged.
-- Driver-side drain budgeting (AUD2-04) lives in
-- reservation-worker.ts. No provider, PG or remote change.

-- ---------------------------------------------------------------------
-- 1. Fair rotating phase quota (AUD2-03).
-- ---------------------------------------------------------------------
-- Rotation cursor for the remainder slots. A sequence (not a
-- locked singleton row) so claiming never serializes workers
-- or holds a lock for the caller's transaction; gaps and
-- rollbacks only shift the rotation phase. The cursor
-- advances once per selection, including partial/idle ones.
create sequence reel_private.reservation_worker_rotation_seq;

create or replace function reel_private.reservation_worker_select(
  p_limit integer, p_worker_id text, p_claim boolean
) returns uuid[] language plpgsql volatile set search_path = '' as $$
declare v_base integer := p_limit / 4;
declare v_remainder integer := p_limit % 4;
declare v_cursor integer :=
  (nextval('reel_private.reservation_worker_rotation_seq') % 4)::integer;
declare v_ids uuid[] := '{}';
declare v_phases integer[] := '{}';
declare v_chunk uuid[];
declare v_pass integer;
declare v_phase integer;
declare v_take integer;
begin
  for v_pass in 1..2 loop
    -- Quota pass: floor(limit/4) slots per phase plus one
    -- rotating remainder slot, summing to exactly p_limit, so
    -- no phase is squeezed out by an earlier phase's ceil
    -- reservation. Backfill follows materialization priority
    -- and fills slots a phase could not use, so a claim is
    -- partial only when the eligible due set is exhausted.
    foreach v_phase in array array[0, 1, 2, 3]
    loop
      v_take := case when v_pass = 1
        then v_base + case
          when ((v_phase - v_cursor + 4) % 4) < v_remainder
            then 1 else 0 end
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

-- ---------------------------------------------------------------------
-- 2. Rate-limit boundary before opponent locks (AUD2-02).
--    Bodies (*_impl) are unchanged from .022; only the wrapper
--    order moves: validation, actor, replay, preliminary shed /
--    party check, consume, then the canonical lock set.
-- ---------------------------------------------------------------------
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
  -- AUD2-02: consume before the opponent lock set. A limited
  -- attempt returns here holding only its own bucket row; it
  -- never queues on the opponent guards/Team/Plan rows. An
  -- allowed attempt holds the bucket row while taking the
  -- canonical locks, which only serializes this actor's own
  -- creates (the sole consumer of this scope).
  v_rate := reel_private.formation_rate_consume(
    'application_create_actor',
    reel_private.formation_rate_subject(v_actor::text));
  if not coalesce((v_rate->>'allowed')::boolean, false) then
    return reel_private.formation_error_envelope(
      'RATE_LIMITED', 429,
      (v_rate->>'retryAfterSeconds')::integer);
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
  -- Defensive replay recheck under the locks, as .022. A
  -- concurrent same-key attempt normally never reaches here:
  -- receipt_lookup's advisory lock serializes it behind the
  -- first attempt, so it replays at the first lookup above
  -- without consuming.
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
  -- AUD2-02 unlocked party check: membership is immutable, so
  -- this existence-hiding PT404 cannot be invalidated by the
  -- wait for the canonical locks, and a non-party still raises
  -- before consuming anything.
  select * into v_app from reel_private.application
    where id = p_application_id;
  if not found
     or reel_private.application_viewer_team(v_app, v_actor)
        is null then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  v_canonical := normalize(jsonb_build_array(
    p_application_id, p_decision, p_terms_digest)::text, NFC);
  v_replay := reel_private.receipt_lookup(
    v_actor, 'application_consent_decide', p_application_id,
    p_idempotency_key, v_canonical);
  if v_replay is not null then
    -- Replay re-authorization under the full application lock,
    -- as .022; a replay never consumes rate budget.
    perform reel_private.application_lock(v_actor, p_application_id);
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
  -- AUD2-02: consume before application_lock. A limited party
  -- attempt returns here without queueing on the opponent
  -- guards/Team/Plan/application rows (and without promoting
  -- queued notices; the next unlocked call promotes them).
  v_rate := reel_private.formation_rate_consume(
    'application_consent_actor',
    reel_private.formation_rate_subject(v_actor::text));
  if not coalesce((v_rate->>'allowed')::boolean, false) then
    return reel_private.formation_error_envelope(
      'RATE_LIMITED', 429,
      (v_rate->>'retryAfterSeconds')::integer);
  end if;
  v_app := reel_private.application_lock(v_actor, p_application_id);
  v_my_team := reel_private.application_viewer_team(v_app, v_actor);
  -- Defensive replay recheck under the locks, as in create.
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

revoke all on all tables in schema reel_private
  from public, anon, authenticated, service_role;
revoke all on sequence reel_private.reservation_worker_rotation_seq
  from public, anon, authenticated, service_role;
revoke execute on all functions in schema reel_private
  from public, anon, authenticated, service_role;
revoke execute on function
  public.application_create(uuid, uuid, text, uuid),
  public.application_consent_decide(uuid, text, text, uuid)
  from public, anon, service_role;
grant execute on function
  public.application_create(uuid, uuid, text, uuid),
  public.application_consent_decide(uuid, text, text, uuid)
  to authenticated;
