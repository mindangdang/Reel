-- S4-B4 Worker observability, part 3: operator read contract.
--
-- Reuses the B1 operator model unchanged: the caller first obtains a
-- single-use proof for action 'worker.backlog' (already inside the
-- .038 ops_readonly permission ceiling; no permission row is seeded
-- here, so activation stays an Owner Decision) and then calls this
-- service_role-only RPC. Worker execution/claim RPCs are never
-- exposed to operators, and this read surface cannot run work.
--
-- The response is a masked aggregate DTO: heartbeat latest state per
-- instance plus the .045 backlog areas. No account, payment or
-- provider identifiers and no payloads. Like the B2 finance list,
-- this masked list read writes no audit row (proposal section 2.6:
-- list reads are not audited; sensitive detail views are). There is
-- no detail operation.
--
-- Freshness thresholds are not decided here: the DTO carries ages
-- and each kind's existing cadence contract, and the console or
-- alerting layer judges staleness. A kind with no heartbeat row
-- reports state 'never_run' instead of disappearing.
create function public.ops_worker_status(p_proof uuid, p_request jsonb)
returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare
  v_now timestamptz := clock_timestamp();
  v_workers jsonb;
begin
  if p_request->>'action' is distinct from 'worker.backlog'
     or p_request->>'operation' is distinct from 'status' then
    raise sqlstate 'PT403' using message = 'FORBIDDEN';
  end if;
  perform reel_private.operator_authorize(p_proof, p_request, 'worker.backlog');
  if p_request <> jsonb_build_object(
       'action', 'worker.backlog', 'operation', 'status') then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;

  select jsonb_agg(kind_summary order by kind_summary->>'kind')
    into v_workers
  from (
    select jsonb_build_object(
      'kind', kind,
      -- Existing driver contracts, reported as facts for the
      -- console: lifecycle ticks every 30s; the reservation loop
      -- refuses intervals above 60s. Neither is an alert threshold.
      'cadenceSeconds', case kind when 'lifecycle' then 30 else 60 end,
      'state', case
        when summary.instance_count = 0 then 'never_run'
        when summary.any_running then 'running'
        else 'finished' end,
      'instanceCount', summary.instance_count,
      'latestStartedAt', summary.latest_started_at,
      'latestFinishedAt', summary.latest_finished_at,
      'latestSuccessAt', summary.latest_success_at,
      'startedAgeSeconds', floor(extract(epoch from
        v_now - summary.latest_started_at))::bigint,
      'finishedAgeSeconds', floor(extract(epoch from
        v_now - summary.latest_finished_at))::bigint,
      'successAgeSeconds', floor(extract(epoch from
        v_now - summary.latest_success_at))::bigint,
      'instances', coalesce(instances.rows, '[]'::jsonb)
    ) as kind_summary
    from (values ('lifecycle'), ('reservation')) as kinds(kind)
    left join lateral (
      select count(*) as instance_count,
        coalesce(bool_or(last_finished_at is null
          or last_started_at > last_finished_at), false) as any_running,
        max(last_started_at) as latest_started_at,
        max(last_finished_at) as latest_finished_at,
        max(last_success_at) as latest_success_at
      from reel_private.worker_heartbeat h
      where h.worker_kind = kinds.kind
    ) summary on true
    left join lateral (
      select jsonb_agg(instance_row order by instance_row->>'lastStartedAt' desc)
        as rows
      from (
        select jsonb_build_object(
          'instanceId', h.instance_id,
          'state', case
            when h.last_finished_at is null
              or h.last_started_at > h.last_finished_at then 'running'
            else 'finished' end,
          'lastStartedAt', h.last_started_at,
          'lastFinishedAt', h.last_finished_at,
          'lastSuccessAt', h.last_success_at,
          'lastOutcome', h.last_outcome,
          'lastDurationMs', h.last_duration_ms,
          'stages', h.stages,
          'failures', h.failures,
          'startedAgeSeconds', floor(extract(epoch from
            v_now - h.last_started_at))::bigint,
          'finishedAgeSeconds', floor(extract(epoch from
            v_now - h.last_finished_at))::bigint,
          'successAgeSeconds', floor(extract(epoch from
            v_now - h.last_success_at))::bigint
        ) as instance_row
        from reel_private.worker_heartbeat h
        where h.worker_kind = kinds.kind
        order by h.last_started_at desc, h.instance_id
        limit 20
      ) recent
    ) instances on true
  ) summaries;

  return jsonb_build_object(
    'generatedAt', v_now,
    'workers', v_workers,
    'backlog', jsonb_build_object(
      'areas', reel_private.worker_backlog_areas()));
end $$;

revoke execute on all functions in schema reel_private
  from public, anon, authenticated, service_role;
revoke execute on function public.ops_worker_status(uuid, jsonb)
  from public, anon, authenticated, service_role;
grant execute on function public.ops_worker_status(uuid, jsonb)
  to service_role;
notify pgrst, 'reload schema';
