-- R2-E waiting recovery (forward-only, .001~.015 unmodified).
--
-- Resolves the E1b BACKEND_FIX_REQUIRED (contract section 4.1): an
-- accepter's selection waits could not be rediscovered from server
-- projections alone (invite_wait_status needs a batchId the client
-- only had in a same-device local cache, invite_batches is
-- inviter-only, my_teams exposed only a count, and no inbox event
-- reaches the accepter while waiting). invite_my_waiting() is the
-- accepter-side list projection: the caller's own live waits only,
-- so a new device / cache loss / re-login restores the waiting
-- screen and its withdraw action from the server alone.
--
-- Disclosure is not widened. Each row is the minimal restore DTO
-- {acceptanceId, inviteBatchId, state, respondedAt, waitExpiresAt,
-- counterpartyProfileSummary}; the summary is exactly the
-- invite_wait_status counterparty summary (waiting stage:
-- nickname/photoRef plus PASS-verified age/gender keys only, via
-- formation_profile_summary). No invitationId, revision, terminal
-- fields, self summary, inviter/accepter account ids, token, phone
-- or target ref is exposed. Terminal acceptances
-- (declined/withdrawn/expired/not_selected/selected) are never
-- returned, and neither is a wait whose pair is blocked in either
-- direction or whose batch is no longer open: a block cascade
-- already terminates the wait as not_selected, and the predicates
-- also cover a block row / closed batch that never cascaded
-- (direct-SQL boundary), so an ended relation never reappears.
-- invite_wait_status is unchanged: an explicit batch query still
-- re-projects that one acceptance, terminal states included.
--
-- Gate parity with invite_wait_status / invite_withdraw: live
-- session (PT401), then formation_require_formation (restricted /
-- underage / deletion_pending PT403 ACCOUNT_RESTRICTED,
-- registration-incomplete PT403 REGISTRATION_INCOMPLETE, revoked
-- guard PT404, formation-ineligible PT403 FORBIDDEN). The Q6 safety
-- exception (.015) deliberately does not extend here: a restricted
-- account's allowed surface stays block/report/own lists/minimal
-- Team targets/team_leave, and withdraw itself keeps the same
-- formation gate, so listing waits it cannot act on would only
-- widen disclosure. An empty list is a success, never PT404: the
-- client treats the projection as the authoritative waiting set.
--
-- Lock contract (canonical R2-A/B/C/D order, never reversed):
--   live actor session
--   -> snapshot of the actor's waiting inviters (routing read)
--   -> inviter advisory locks for the snapshot inviters, ascending
--      account-id order (the safety pair order; single-inviter
--      writers take one, so advisory waits always ascend and cannot
--      cycle)
--   -> sorted account guard set UPDATE (actor + snapshot inviters)
--   -> actor capability revalidation
--   -> domain rows for the snapshot acceptances in canonical order
--      (batch -> invitation -> acceptance -> token, id order each)
--   -> lazy expiry of due snapshot waits (formation_expire_
--      acceptance, the invite_wait_status / invite_acceptances
--      side effect: terminal transition + one not_selected notice)
--   -> projection re-read under the locks.
-- A wait accepted concurrently after the snapshot is still safe to
-- project: every transition of the actor's acceptances (choose,
-- withdraw, batch close, block cascade, expiry maintenance,
-- respond) must first take the actor's account guard UPDATE, which
-- this function holds, and a just-accepted wait cannot already be
-- due for lazy expiry (7-day wait). Its inviter summary is read
-- through formation_profile_summary, which re-checks formation
-- eligibility and the pair block at read time; a block row cannot
-- be inserted concurrently because safety_block also needs the
-- actor guard. No pagination cap, mirroring invite_acceptances:
-- a capped list could not be the authoritative restore set.
--
-- my_teams waitingSelectionCount is aligned to the same predicate
-- (live, unexpired, pair not blocked, batch open) so the Home
-- count always equals the restore list length; waitingChoiceCount
-- (inviter side, whose list includes terminal rows) is unchanged.
--
-- Out of scope, unchanged: waiting/open-invitation/ended-relation
-- block entry points and the report relation gate (SAFE-R2D-09
-- residual), SAFE-R2D-08 pre-registration phone-invite P1,
-- INV-R2A-01/02, report taxonomy server enforcement (R-36/B4),
-- providers (R8). No schema change and no existing row is touched
-- except the lazy expiry transition above.

-- Minimal accepter-side waiting projection. Caller holds the actor
-- guard UPDATE (and, for snapshot rows, the inviter advisory/guard
-- and domain locks); the row is re-validated here so a stale caller
-- snapshot can never project a terminal, blocked or closed-batch
-- wait. Returns null for anything that is not the viewer's own
-- live wait.
create function reel_private.formation_waiting_projection(
  p_acceptance uuid, p_viewer uuid
) returns jsonb language plpgsql stable set search_path = '' as $$
declare v_a reel_private.invite_acceptance%rowtype;
declare v_batch_state text;
begin
  select * into v_a from reel_private.invite_acceptance
  where id = p_acceptance;
  if not found or v_a.accepter <> p_viewer or v_a.state <> 'waiting'
     or v_a.wait_expires_at <= clock_timestamp()
     or reel_private.formation_pair_blocked(v_a.inviter, v_a.accepter) then
    return null;
  end if;
  select state into v_batch_state from reel_private.invite_batch
  where id = v_a.batch_id;
  if v_batch_state <> 'open' then
    return null;
  end if;
  return jsonb_build_object(
    'acceptanceId', v_a.id,
    'inviteBatchId', v_a.batch_id,
    'state', 'waiting',
    'respondedAt', v_a.responded_at,
    'waitExpiresAt', v_a.wait_expires_at,
    'counterpartyProfileSummary',
      reel_private.formation_profile_summary(p_viewer, v_a.inviter, 'waiting'));
end $$;

-- TEAM-08 list form. The caller's own live selection waits,
-- newest first; empty when there are none.
create function public.invite_my_waiting()
returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_inviters uuid[];
declare v_accounts uuid[];
declare v_snapshot uuid[];
declare v_acceptances jsonb;
declare r record;
begin
  v_actor := reel_private.formation_actor_account();
  -- Routing snapshot: inviters and acceptance ids of the actor's
  -- waiting rows, including due-but-not-yet-transitioned waits so
  -- lazy expiry below covers them exactly like invite_wait_status.
  select array_agg(distinct inviter), array_agg(id)
    into v_inviters, v_snapshot
  from reel_private.invite_acceptance
  where accepter = v_actor and state = 'waiting';
  if v_inviters is not null then
    for r in select x from unnest(v_inviters) x order by x loop
      perform reel_private.formation_advisory_inviter(r.x);
    end loop;
  end if;
  select array_agg(distinct x) into v_accounts from (
    select v_actor as x
    union select unnest(coalesce(v_inviters, '{}'::uuid[]))
  ) s;
  perform reel_private.formation_lock_guards(v_accounts, true);
  perform reel_private.formation_require_formation(v_actor);
  if v_snapshot is not null then
    perform 1 from reel_private.invite_batch b
    where b.id in (
      select a.batch_id from reel_private.invite_acceptance a
      where a.id = any (v_snapshot))
    order by b.id for update;
    perform 1 from reel_private.invitation i
    where i.id in (
      select a.invitation_id from reel_private.invite_acceptance a
      where a.id = any (v_snapshot))
    order by i.id for update;
    perform 1 from reel_private.invite_acceptance a
    where a.id = any (v_snapshot)
    order by a.id for update;
    perform 1 from reel_private.invitation_token t
    where t.invitation_id in (
      select a.invitation_id from reel_private.invite_acceptance a
      where a.id = any (v_snapshot))
    order by t.invitation_id for update;
    for r in
      select id from reel_private.invite_acceptance
      where id = any (v_snapshot) and state = 'waiting'
        and wait_expires_at <= clock_timestamp()
      order by id
    loop
      perform reel_private.formation_expire_acceptance(r.id);
    end loop;
  end if;
  -- The projection helper re-validates each row (including the
  -- expiry boundary against a fresh clock), so null projections
  -- are filtered out rather than aggregated as JSON null elements.
  select coalesce(jsonb_agg(
      p.projection order by p.responded_at desc, p.id desc), '[]'::jsonb)
    into v_acceptances
  from (
    select a.id, a.responded_at,
      reel_private.formation_waiting_projection(a.id, v_actor) as projection
    from reel_private.invite_acceptance a
    where a.accepter = v_actor and a.state = 'waiting'
      and a.wait_expires_at > clock_timestamp()
      and not reel_private.formation_pair_blocked(a.inviter, a.accepter)
      and exists (
        select 1 from reel_private.invite_batch b
        where b.id = a.batch_id and b.state = 'open')
  ) p
  where p.projection is not null;
  return jsonb_build_object('data',
    jsonb_build_object('acceptances', v_acceptances));
end $$;

-- TEAM-09 with waitingSelectionCount aligned to the
-- invite_my_waiting predicate. Behavior is otherwise the .011
-- definition, unchanged.
create or replace function public.my_teams()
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
  perform reel_private.formation_lock_guards(v_accounts, false);
  perform reel_private.formation_require_formation(v_actor);
  select coalesce(jsonb_agg(
      jsonb_build_object(
        'teamId', t.id,
        'state', 'active',
        'stage', 'active',
        'revision', t.revision,
        'createdAt', t.created_at,
        'partnerUserRef', t.partner,
        'partnerSummary',
          reel_private.team_profile_summary(v_actor, t.partner),
        'conditionState', t.condition_state,
        'conditionVersion', t.condition_version)
      order by t.created_at desc, t.id desc), '[]'::jsonb)
    into v_teams
  from (
    select team.*,
      case when team.inviter = v_actor then team.accepter
           else team.inviter end as partner,
      cs.state as condition_state,
      cs.current_version as condition_version
    from reel_private.team team
    left join reel_private.team_condition_state cs
      on cs.team_id = team.id
    where team.state = 'active' and v_actor in (team.inviter, team.accepter)
  ) t;
  return jsonb_build_object('data', jsonb_build_object(
    'teams', v_teams,
    'activeCount', reel_private.formation_active_team_count(v_actor),
    'limit', 4,
    'waitingChoiceCount', (
      select count(*) from reel_private.invite_acceptance a
      where a.inviter = v_actor and a.state = 'waiting'
        and a.wait_expires_at > clock_timestamp()),
    'waitingSelectionCount', (
      select count(*) from reel_private.invite_acceptance a
      where a.accepter = v_actor and a.state = 'waiting'
        and a.wait_expires_at > clock_timestamp()
        and not reel_private.formation_pair_blocked(a.inviter, a.accepter)
        and exists (
          select 1 from reel_private.invite_batch b
          where b.id = a.batch_id and b.state = 'open'))));
end $$;

revoke all on all tables in schema reel_private
  from public, anon, authenticated, service_role;
revoke execute on all functions in schema reel_private
  from public, anon, authenticated, service_role;
revoke execute on function
  public.invite_my_waiting(),
  public.my_teams()
  from public, anon, authenticated, service_role;
grant execute on function
  public.invite_my_waiting(),
  public.my_teams()
  to authenticated;
