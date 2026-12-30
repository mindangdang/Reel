-- S4-B4 Worker observability, part 1: heartbeat persistence.
--
-- The lifecycle driver previously reported only a stdout JSON line
-- (lifecycle-worker-run.mjs). A dead or hung driver was invisible to
-- the server. This migration adds one latest-state row per
-- (worker_kind, instance_id) plus begin/finish report RPCs for the
-- machine (service_role) surface only. Operator reads live in .046
-- behind the B1 operator model; the two interfaces stay separate.
--
-- Fencing: begin stamps a fresh run_id and supersedes any previous
-- unfinished run of the same instance. finish only lands when its
-- run_id is still the instance's current run, so a late finish from
-- a superseded run can never overwrite newer state; it returns
-- recorded=false instead of raising, because heartbeat recording
-- must never change a domain outcome. Instance ids must be unique
-- per concurrent driver process (same contract as lease worker ids).
--
-- No history table: retention of run history is an undecided Owner
-- Decision, so only the latest state per instance is kept. Rows for
-- ephemeral instance ids accumulate until that decision lands;
-- hosted drivers should set a stable instance id.
create sequence reel_private.worker_heartbeat_run_seq;

create table reel_private.worker_heartbeat (
  worker_kind text not null check (worker_kind in ('lifecycle', 'reservation')),
  instance_id text not null check (
    char_length(instance_id) between 1 and 128
    and instance_id ~ '^[A-Za-z0-9][A-Za-z0-9._:-]*$'),
  run_id uuid not null,
  run_seq bigint not null,
  last_started_at timestamptz not null,
  last_finished_at timestamptz,
  last_success_at timestamptz,
  last_outcome text check (last_outcome in ('succeeded', 'partial_failure', 'failed')),
  last_duration_ms integer check (last_duration_ms >= 0),
  stages jsonb not null default '{}'::jsonb check (jsonb_typeof(stages) = 'object'),
  failures jsonb not null default '[]'::jsonb check (jsonb_typeof(failures) = 'array'),
  updated_at timestamptz not null default clock_timestamp(),
  primary key (worker_kind, instance_id),
  -- last_finished_at may precede last_started_at while a newer run
  -- is in flight; that ordering is how readers detect "running".
  check ((last_finished_at is null) = (last_outcome is null))
);
create index worker_heartbeat_kind_started_idx
  on reel_private.worker_heartbeat (worker_kind, last_started_at desc);
alter table reel_private.worker_heartbeat enable row level security;

-- Stage payloads are allowlisted aggregates only: known stage names,
-- a status enum, and bounded integer counts. Anything else (ids,
-- payloads, free text) is rejected so heartbeat storage can never
-- become a side channel for personal or financial data.
-- account_restriction_expiry is the reserved B3 (OD-S4-07) stage
-- name; no stage runs under it until B3 merges and B4 wires it.
create function reel_private.worker_stages_valid(p_stages jsonb)
returns boolean language plpgsql immutable set search_path = '' as $$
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
                       'backlog', 'account_restriction_expiry')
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

create function public.worker_heartbeat_begin(
  p_worker_kind text, p_instance_id text, p_run_id uuid
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare
  v_now timestamptz := clock_timestamp();
begin
  if p_worker_kind not in ('lifecycle', 'reservation')
     or p_instance_id is null
     or char_length(p_instance_id) not between 1 and 128
     or p_instance_id !~ '^[A-Za-z0-9][A-Za-z0-9._:-]*$'
     or p_run_id is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  insert into reel_private.worker_heartbeat (
      worker_kind, instance_id, run_id, run_seq, last_started_at,
      last_finished_at, last_outcome, last_duration_ms, stages,
      failures, updated_at)
    values (p_worker_kind, p_instance_id, p_run_id,
      nextval('reel_private.worker_heartbeat_run_seq'), v_now,
      null, null, null, '{}'::jsonb, '[]'::jsonb, v_now)
    -- The previous run's finish/outcome/stages stay visible while
    -- this run is in flight; finish replaces them atomically.
    on conflict (worker_kind, instance_id) do update set
      run_id = excluded.run_id,
      run_seq = excluded.run_seq,
      last_started_at = excluded.last_started_at,
      updated_at = excluded.updated_at;
  return jsonb_build_object('data', jsonb_build_object(
    'recorded', true, 'startedAt', v_now));
end $$;

create function public.worker_heartbeat_finish(
  p_worker_kind text, p_instance_id text, p_run_id uuid,
  p_outcome text, p_stages jsonb, p_duration_ms integer
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare
  v_now timestamptz := clock_timestamp();
  v_row reel_private.worker_heartbeat;
  v_failed integer;
  v_stages integer;
  v_outcome text;
begin
  if p_worker_kind not in ('lifecycle', 'reservation')
     or p_instance_id is null
     or char_length(p_instance_id) not between 1 and 128
     or p_instance_id !~ '^[A-Za-z0-9][A-Za-z0-9._:-]*$'
     or p_run_id is null
     or p_outcome not in ('succeeded', 'partial_failure', 'failed')
     or p_duration_ms is null or p_duration_ms < 0
     or p_duration_ms > 3600000
     or not reel_private.worker_stages_valid(p_stages) then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  select * into v_row from reel_private.worker_heartbeat
    where worker_kind = p_worker_kind and instance_id = p_instance_id
    for update;
  -- Unknown instance or superseded run: fenced, not an error. The
  -- newer run's state is the truth; this result is stale.
  if not found or v_row.run_id <> p_run_id then
    return jsonb_build_object('data', jsonb_build_object('recorded', false));
  end if;
  -- Idempotent replay of the same finish (response lost in transit):
  -- keep the first finish instant and success stamp.
  if v_row.last_finished_at is not null
     and v_row.last_finished_at >= v_row.last_started_at then
    return jsonb_build_object('data', jsonb_build_object('recorded', true));
  end if;
  -- Outcome is derived from stage statuses, not trusted from the
  -- caller, so last_success_at can never advance past a failed
  -- stage. p_outcome is validated above for contract shape only.
  select count(*) filter (
           where value->>'status' in ('failed', 'timed_out')),
         count(*)
    into v_failed, v_stages
    from jsonb_each(p_stages);
  v_outcome := case
    when v_failed = 0 then 'succeeded'
    when v_failed = v_stages then 'failed'
    else 'partial_failure' end;
  update reel_private.worker_heartbeat set
      last_finished_at = v_now,
      last_outcome = v_outcome,
      last_duration_ms = p_duration_ms,
      stages = p_stages,
      failures = coalesce((
        select jsonb_agg(stage order by stage)
        from jsonb_each(p_stages) as s(stage, value)
        where value->>'status' in ('failed', 'timed_out')), '[]'::jsonb),
      last_success_at = case when v_outcome = 'succeeded'
        then v_now else last_success_at end,
      updated_at = v_now
    where worker_kind = p_worker_kind and instance_id = p_instance_id
      and run_id = p_run_id;
  return jsonb_build_object('data', jsonb_build_object('recorded', true));
end $$;

revoke all on reel_private.worker_heartbeat
  from public, anon, authenticated, service_role;
revoke all on sequence reel_private.worker_heartbeat_run_seq
  from public, anon, authenticated, service_role;
revoke execute on all functions in schema reel_private
  from public, anon, authenticated, service_role;
revoke execute on function
  public.worker_heartbeat_begin(text, text, uuid),
  public.worker_heartbeat_finish(text, text, uuid, text, jsonb, integer)
  from public, anon, authenticated, service_role;
grant execute on function
  public.worker_heartbeat_begin(text, text, uuid),
  public.worker_heartbeat_finish(text, text, uuid, text, jsonb, integer)
  to service_role;
notify pgrst, 'reload schema';
