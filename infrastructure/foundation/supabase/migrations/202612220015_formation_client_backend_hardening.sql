-- R2-E-0b formation client backend hardening (R2-E Owner Decisions
-- Q5/Q6; forward-only, .001~.014 unmodified).
--
-- Q5 / SAFE-R2D-09: safety_block is relation-authorized. A fresh block
-- is allowed only against the actor's current active Team partner or a
-- target the actor already blocks (duplicate/heal). Knowledge of an
-- arbitrary UUID is not authorization: a nonexistent account, an
-- unrelated account, a reverse-block-only account and a report-history-
-- only account all return the uniform PT404 RESOURCE_NOT_FOUND, before
-- any rate budget is consumed, so the response is not an existence or
-- nickname oracle. A same-key receipt replay returns only the current
-- directional projection and never re-executes or restores a relation.
-- safety_unblock likewise succeeds only while the actor's own
-- directional block exists (same-key replay excepted); every other
-- target is the same uniform PT404. Unblocking restores nothing, and a
-- later fresh block needs a new authorized relation.
--
-- Q6 / SAFE-R2D-04 + TEAM-R2B-02: a live-session, not-revoked,
-- registration-complete restricted/underage account may use only the
-- safety surface (block, unblock, report, own block/report list), the
-- minimal safety Team projection below, and team_leave for its own
-- existing Team. formationAllowed is unchanged: invitation, selection,
-- Team profile, condition, my_teams/team_detail and every other general
-- Formation capability keep the existing denial. Registration-incomplete
-- accounts keep REGISTRATION_INCOMPLETE, deletion_pending keeps
-- ACCOUNT_RESTRICTED, and a revoked guard/session is never re-admitted.
--
-- Lock contract (canonical R2-A/B/C/D order, never reversed):
--   live actor session
--   -> inviter advisory locks for BOTH pair members, sorted by account id
--   -> sorted account guard set UPDATE for the guards that exist
--      (a missing target guard must not throw before the actor
--      capability and relation predicates, or existence would leak
--      through the error split)
--   -> safety capability, receipt replay, relation authorization
--   -> domain rows via the existing cascade/dissolve primitives
--   -> receipt / operation / outbox / inbox.
-- team_leave keeps its existing inviter-advisory entry point; only its
-- capability gate changes. The minimal projection locks the actor and
-- snapshot partners' guards SHARE in sorted order (the my_teams
-- pattern), then re-reads active Teams, so a block/dissolve/revoke that
-- commits first is never projected stale.
--
-- Out of scope, unchanged: waiting/open-invitation/ended-relation block
-- entry points and the report-target relation gate (residual Owner
-- decision), report taxonomy server enforcement (R-36/B4), SAFE-R2D-08
-- pre-registration phone-invite P1, INV-R2A-01/02, providers (R8).
-- Existing block rows are preserved as-is; no grandfathering policy is
-- created and no row is deleted by this migration.

-- Sorted guard locking that tolerates a missing target guard. The
-- actor's guard always exists (auth_identity -> user_account ->
-- account_guard FK chain); a missing entry can only be a target UUID
-- with no account, which the relation predicate then rejects uniformly.
-- Locking only existing rows in sorted order cannot invert the
-- canonical order: every writer that can create a relation with the
-- actor must first take the actor's guard, which the caller holds.
create function reel_private.formation_lock_guards_present(
  p_accounts uuid[], p_exclusive boolean
) returns void language plpgsql volatile set search_path = '' as $$
declare v_account uuid;
begin
  if p_accounts is null
     or exists (select 1 from unnest(p_accounts) x where x is null)
     or not exists (select 1 from unnest(p_accounts) x) then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  for v_account in select distinct x from unnest(p_accounts) x order by x loop
    if p_exclusive then
      perform 1 from reel_private.account_guard
      where principal_id = v_account for update;
    else
      perform 1 from reel_private.account_guard
      where principal_id = v_account for share;
    end if;
  end loop;
end $$;

-- Safety/leave-only actor predicate. Deliberately separate from
-- formation_require_formation: it relaxes only the account-state check
-- for restricted/underage and must never be reused as a general
-- Formation gate. Caller holds the actor guard lock.
create function reel_private.formation_require_safety(p_account uuid)
returns void language plpgsql volatile set search_path = '' as $$
declare v_capability jsonb := reel_private.account_capability(p_account);
declare v_revoked boolean;
begin
  select g.access_revoked into v_revoked
  from reel_private.account_guard g where g.principal_id = p_account;
  if not found or v_capability is null or v_revoked then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  if v_capability->>'accountState' = 'deletion_pending' then
    raise sqlstate 'PT403' using message = 'ACCOUNT_RESTRICTED';
  end if;
  if v_capability->>'registrationComplete' <> 'true' then
    raise sqlstate 'PT403' using message = 'REGISTRATION_INCOMPLETE';
  end if;
  if v_capability->>'accountState' not in ('normal', 'restricted', 'underage') then
    raise sqlstate 'PT403' using message = 'ACCOUNT_RESTRICTED';
  end if;
end $$;

-- Q5 relation predicate. Target existence is absorbed here: both
-- branches are FK-backed relations, so a nonexistent UUID, an unrelated
-- account, a reverse-block-only account and a report-history-only
-- account are indistinguishable (all false). Caller holds both pair
-- advisories and the existing guards UPDATE, so the predicate reads
-- linearized state.
create function reel_private.safety_block_authorized(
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
    );
$$;

-- SAFETY-02 block, relation-authorized. Duplicate block of an existing
-- directional relation is an idempotent success and re-runs the cascade
-- heal; a fresh block of an active Team partner cascades atomically.
-- Rate budget is consumed only after authorization and only for a
-- genuinely new block row.
create or replace function public.safety_block(
  p_target_user_ref uuid, p_idempotency_key uuid
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_replay jsonb;
declare v_rate jsonb;
declare v_result jsonb;
declare v_existing boolean;
begin
  if p_target_user_ref is null or p_idempotency_key is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  if p_target_user_ref = v_actor then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  perform reel_private.safety_pair_advisories(v_actor, p_target_user_ref);
  perform reel_private.formation_lock_guards_present(
    array[v_actor, p_target_user_ref], true);
  perform reel_private.formation_require_safety(v_actor);
  v_replay := reel_private.receipt_lookup(
    v_actor, 'safety_block', p_target_user_ref, p_idempotency_key, '[]');
  if v_replay is not null then
    -- Replay returns the current directional state only. It must not
    -- resurrect a relation that a block row which never cascaded
    -- (direct SQL/fixture boundary) left live, and it must not
    -- re-block after an unblock.
    if exists (
      select 1 from reel_private.formation_block
      where blocker = v_actor and blocked = p_target_user_ref
    ) then
      perform reel_private.safety_terminate_pair(
        v_actor, p_target_user_ref);
    end if;
    return jsonb_build_object('data', jsonb_build_object(
      'block', reel_private.safety_block_projection(
        v_actor, p_target_user_ref)));
  end if;
  if not reel_private.safety_block_authorized(v_actor, p_target_user_ref) then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  v_existing := exists (
    select 1 from reel_private.formation_block
    where blocker = v_actor and blocked = p_target_user_ref);
  if not v_existing then
    v_rate := reel_private.formation_rate_consume(
      'safety_block_actor',
      reel_private.formation_rate_subject('actor:' || v_actor::text));
    if not (v_rate->>'allowed')::boolean then
      return reel_private.formation_error_envelope(
        'RATE_LIMITED', 429, (v_rate->>'retryAfterSeconds')::integer);
    end if;
  end if;
  insert into reel_private.formation_block(blocker, blocked)
  values (v_actor, p_target_user_ref)
  on conflict (blocker, blocked) do nothing;
  perform reel_private.safety_terminate_pair(v_actor, p_target_user_ref);
  v_result := jsonb_build_object('data', jsonb_build_object(
    'block', reel_private.safety_block_projection(
      v_actor, p_target_user_ref)));
  perform reel_private.formation_operation_record(
    'safety_block', p_target_user_ref, p_idempotency_key);
  perform reel_private.receipt_store(
    v_actor, 'safety_block', p_target_user_ref, p_idempotency_key, '[]',
    v_result);
  return v_result;
end $$;

-- SAFETY-02 unblock. Only the actor's own active directional block can
-- be removed; a reverse block is preserved and never revealed, and
-- terminated invitations, waits, Teams, tokens and approvals are not
-- restored. A fresh unblock with no own block row (including a new-key
-- duplicate unblock) is the uniform PT404; a same-key replay returns
-- the current directional projection without re-executing.
create or replace function public.safety_unblock(
  p_target_user_ref uuid, p_idempotency_key uuid
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_replay jsonb;
declare v_rate jsonb;
declare v_result jsonb;
begin
  if p_target_user_ref is null or p_idempotency_key is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  if p_target_user_ref = v_actor then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  perform reel_private.safety_pair_advisories(v_actor, p_target_user_ref);
  perform reel_private.formation_lock_guards_present(
    array[v_actor, p_target_user_ref], true);
  perform reel_private.formation_require_safety(v_actor);
  v_replay := reel_private.receipt_lookup(
    v_actor, 'safety_unblock', p_target_user_ref, p_idempotency_key, '[]');
  if v_replay is not null then
    return jsonb_build_object('data', jsonb_build_object(
      'block', reel_private.safety_block_projection(
        v_actor, p_target_user_ref)));
  end if;
  if not exists (
    select 1 from reel_private.formation_block
    where blocker = v_actor and blocked = p_target_user_ref
  ) then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  v_rate := reel_private.formation_rate_consume(
    'safety_block_actor',
    reel_private.formation_rate_subject('actor:' || v_actor::text));
  if not (v_rate->>'allowed')::boolean then
    return reel_private.formation_error_envelope(
      'RATE_LIMITED', 429, (v_rate->>'retryAfterSeconds')::integer);
  end if;
  -- Heal before removal: a block row that never cascaded (direct
  -- SQL/fixture boundary) must not resurrect its live Team, waits or
  -- invitations when the directional row is deleted. After a normal
  -- block cascade this is a no-op.
  perform reel_private.safety_terminate_pair(v_actor, p_target_user_ref);
  delete from reel_private.formation_block
  where blocker = v_actor and blocked = p_target_user_ref;
  v_result := jsonb_build_object('data', jsonb_build_object(
    'block', reel_private.safety_block_projection(
      v_actor, p_target_user_ref)));
  perform reel_private.formation_operation_record(
    'safety_unblock', p_target_user_ref, p_idempotency_key);
  perform reel_private.receipt_store(
    v_actor, 'safety_unblock', p_target_user_ref, p_idempotency_key, '[]',
    v_result);
  return v_result;
end $$;

-- SAFETY-01 report submission. Only the capability gate changes (Q6);
-- target/context validation, statement privacy, receipt fingerprint,
-- rate policy and the no-block/no-dissolution/no-notice independence
-- are the .013 contract. The report-target relation gate is a residual
-- Owner decision and is deliberately not decided here. The capability
-- check now precedes target existence so an ineligible actor cannot
-- split existent/nonexistent targets by error code.
create or replace function public.safety_report_submit(
  p_target_user_ref uuid, p_reason_code text, p_context jsonb,
  p_statement text, p_idempotency_key uuid
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_team uuid;
declare v_canonical text;
declare v_replay jsonb;
declare v_rate jsonb;
declare v_report uuid;
declare v_result jsonb;
begin
  if p_target_user_ref is null or p_idempotency_key is null
     or p_reason_code is null
     or char_length(p_reason_code) not between 1 and 64
     or p_reason_code !~ '^[a-z]' or p_reason_code ~ '[^a-z0-9_]'
     or (p_statement is not null
         and (char_length(p_statement) not between 1 and 2000
              or p_statement ~ '[\x00-\x08\x0b-\x1f\x7f-\x9f]'))
     or (p_context is not null and (
          jsonb_typeof(p_context) <> 'object'
          or exists (
            select 1 from jsonb_object_keys(p_context) k
            where k <> 'team_id')
          or (p_context ? 'team_id' and (
               jsonb_typeof(p_context->'team_id') <> 'string'
               or (p_context->>'team_id') !~
                 '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$'
                 or char_length(p_context->>'team_id') <> 36)))) then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_team := nullif(p_context->>'team_id', '')::uuid;
  v_actor := reel_private.formation_actor_account();
  if p_target_user_ref = v_actor then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  perform reel_private.safety_pair_advisories(v_actor, p_target_user_ref);
  perform reel_private.formation_lock_guards_present(
    array[v_actor, p_target_user_ref], true);
  perform reel_private.formation_require_safety(v_actor);
  if not exists (
    select 1 from reel_private.user_account where id = p_target_user_ref
  ) then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  if v_team is not null then
    perform 1 from reel_private.team t
    where t.id = v_team
      and t.account_low = least(v_actor, p_target_user_ref)
      and t.account_high = greatest(v_actor, p_target_user_ref)
    for share;
    if not found then
      raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
    end if;
  end if;
  -- The statement itself never enters the receipt canonical (which is
  -- stored as an unsalted hash): only a fingerprint keyed by the
  -- caller-held idempotency UUID, so a leaked receipt cannot be
  -- dictionary-attacked against the statement.
  v_canonical := jsonb_build_array(
    p_reason_code,
    case when p_statement is null then null
      else encode(extensions.digest(
        convert_to(p_statement || p_idempotency_key::text, 'UTF8'),
        'sha256'), 'hex') end,
    v_team)::text;
  v_replay := reel_private.receipt_lookup(
    v_actor, 'safety_report_submit', p_target_user_ref,
    p_idempotency_key, v_canonical);
  if v_replay is not null then
    v_report := (v_replay->'data'->'report'->>'reportId')::uuid;
    if reel_private.safety_report_projection(v_report) is null then
      raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
    end if;
    return jsonb_build_object('data', jsonb_build_object(
      'report', reel_private.safety_report_projection(v_report)));
  end if;
  v_rate := reel_private.formation_rate_consume(
    'safety_report_actor',
    reel_private.formation_rate_subject('actor:' || v_actor::text));
  if not (v_rate->>'allowed')::boolean then
    return reel_private.formation_error_envelope(
      'RATE_LIMITED', 429, (v_rate->>'retryAfterSeconds')::integer);
  end if;
  insert into reel_private.safety_report(
    reporter, target, reason_code, statement, context_team_id)
  values (v_actor, p_target_user_ref, p_reason_code, p_statement, v_team)
  returning id into v_report;
  v_result := jsonb_build_object('data', jsonb_build_object(
    'report', reel_private.safety_report_projection(v_report)));
  perform reel_private.formation_operation_record(
    'safety_report_submit', v_report, p_idempotency_key);
  perform reel_private.receipt_store(
    v_actor, 'safety_report_submit', p_target_user_ref,
    p_idempotency_key, v_canonical, v_result);
  return v_result;
end $$;

-- SAFETY-03 own block list and own report states. Only the capability
-- gate changes (Q6): a restricted/underage actor keeps access to its
-- own block relation (nickname per Q4, no photo) and report states
-- (no target, reason or statement fields).
create or replace function public.safety_blocks_reports()
returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_blocks jsonb;
declare v_reports jsonb;
begin
  v_actor := reel_private.formation_actor_account();
  perform reel_private.formation_lock_guards(array[v_actor], false);
  perform reel_private.formation_require_safety(v_actor);
  select coalesce(jsonb_agg(
      jsonb_build_object(
        'targetUserRef', b.blocked,
        'nickname', p.nickname,
        'blockedAt', b.created_at)
      order by b.created_at desc, b.blocked), '[]'::jsonb)
  into v_blocks
  from (
    select blocked, created_at from reel_private.formation_block
    where blocker = v_actor
    order by created_at desc, blocked
    limit 100
  ) b
  left join reel_private.profile p on p.account_id = b.blocked;
  select coalesce(jsonb_agg(
      jsonb_build_object(
        'reportId', r.id,
        'state', r.state,
        'createdAt', r.created_at)
      order by r.created_at desc, r.id desc), '[]'::jsonb)
  into v_reports
  from (
    select id, state, created_at from reel_private.safety_report
    where reporter = v_actor
    order by created_at desc, id desc
    limit 100
  ) r;
  return jsonb_build_object('data', jsonb_build_object(
    'blocks', v_blocks, 'reports', v_reports));
end $$;

-- Minimal safety Team projection (Q6): the only read path a restricted
-- account needs to identify a block/report/leave target. Own active
-- Teams only, exactly {teamId, partnerUserRef, partnerNickname} per
-- Team; no profile photo, intro, region, interests, age/gender,
-- condition or invitation data, and no general my_teams/team_detail
-- access is restored. A disbanded or block-dissolved Team never
-- reappears; the guard SHARE set freezes the actor against a
-- concurrent revoke/restriction transition while the list is read.
create function public.safety_team_targets()
returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_accounts uuid[];
declare v_teams jsonb;
begin
  v_actor := reel_private.formation_actor_account();
  select array_agg(distinct x) into v_accounts from (
    select v_actor as x
    union select case when t.inviter = v_actor then t.accepter
                      else t.inviter end
      from reel_private.team t
      where t.state = 'active' and v_actor in (t.inviter, t.accepter)
  ) s;
  perform reel_private.formation_lock_guards_present(v_accounts, false);
  perform reel_private.formation_require_safety(v_actor);
  select coalesce(jsonb_agg(
      jsonb_build_object(
        'teamId', t.id,
        'partnerUserRef', t.partner,
        'partnerNickname', p.nickname)
      order by t.created_at desc, t.id desc), '[]'::jsonb)
    into v_teams
  from (
    select team.*,
      case when team.inviter = v_actor then team.accepter
           else team.inviter end as partner
    from reel_private.team team
    where team.state = 'active' and v_actor in (team.inviter, team.accepter)
  ) t
  left join reel_private.profile p on p.account_id = t.partner;
  return jsonb_build_object('data', jsonb_build_object('teams', v_teams));
end $$;

-- TEAM-12 leave. Only the capability gate changes (Q6): a restricted
-- or underage member may leave its own existing Team through the same
-- atomic dissolution primitive, registry deletion, generic partner
-- notice and non-restoration contract. Membership, active-state and
-- receipt semantics are the .009 contract; a non-member or nonexistent
-- Team remains the uniform PT404.
create or replace function public.team_leave(
  p_team_id uuid, p_idempotency_key uuid
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_inviter uuid;
declare v_accepter uuid;
declare v_state text;
declare v_canonical text;
declare v_replay jsonb;
declare v_result jsonb;
begin
  if p_team_id is null or p_idempotency_key is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  select inviter, accepter into v_inviter, v_accepter
  from reel_private.team where id = p_team_id;
  if not found or v_actor not in (v_inviter, v_accepter) then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  perform reel_private.formation_advisory_inviter(v_inviter);
  perform reel_private.formation_lock_guards(
    array[v_inviter, v_accepter], true);
  perform reel_private.formation_require_safety(v_actor);
  select state into v_state from reel_private.team
  where id = p_team_id for update;
  v_canonical := jsonb_build_array(p_team_id)::text;
  v_replay := reel_private.receipt_lookup(
    v_actor, 'team_leave', v_actor, p_idempotency_key, v_canonical);
  if v_replay is null then
    if v_state = 'active' then
      v_result := reel_private.formation_team_dissolve_internal(
        p_team_id, v_actor, 'member_leave');
    end if;
    perform reel_private.formation_operation_record(
      'team_leave', p_team_id, p_idempotency_key);
    perform reel_private.receipt_store(
      v_actor, 'team_leave', v_actor, p_idempotency_key, v_canonical,
      jsonb_build_object('teamId', p_team_id));
  end if;
  -- preserved is empty because no Group/Appointment producer exists yet
  -- (R5); dissolution has no cascade into future Group rows. This is not
  -- a claim that Groups were preserved.
  return jsonb_build_object('data', jsonb_build_object(
    'team', reel_private.team_minimal_projection(p_team_id),
    'myActiveTeamCount', reel_private.formation_active_team_count(v_actor),
    'preserved', jsonb_build_object(
      'groupIds', '[]'::jsonb, 'appointmentIds', '[]'::jsonb)));
end $$;

revoke all on all tables in schema reel_private
  from public, anon, authenticated, service_role;
revoke execute on all functions in schema reel_private
  from public, anon, authenticated, service_role;
revoke execute on function
  public.safety_block(uuid, uuid),
  public.safety_unblock(uuid, uuid),
  public.safety_report_submit(uuid, text, jsonb, text, uuid),
  public.safety_blocks_reports(),
  public.safety_team_targets(),
  public.team_leave(uuid, uuid)
  from public, anon, authenticated, service_role;
grant execute on function
  public.safety_block(uuid, uuid),
  public.safety_unblock(uuid, uuid),
  public.safety_report_submit(uuid, text, jsonb, text, uuid),
  public.safety_blocks_reports(),
  public.safety_team_targets(),
  public.team_leave(uuid, uuid)
  to authenticated;
