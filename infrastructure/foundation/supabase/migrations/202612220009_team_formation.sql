-- R2-B team formation backend. Gate 2a isolated local implementation only.
-- TEAM-07 (choose), TEAM-09 (my teams), TEAM-10 (team detail) and
-- TEAM-12 (leave/disband). TEAM-11/COND is R2-C, SAFETY is R2-D and UI is
-- R2-E; none of those are implemented here. No real SMS/APNs/PASS/provider
-- integration and no official B6/Gate promotion.
--
-- Team creation is inseparable from R2-A acceptance consumption: the Team
-- row is created in the same transaction that calls
-- formation_acceptance_consume_selection, which inserts the
-- formation_active_team_pair registry row, marks the acceptance selected
-- and notifies the accepter. Dissolution deletes the registry row in the
-- same transaction that disbands the Team. This resolves INV-R2A-04.
--
-- There is deliberately no foreign key from
-- formation_active_team_pair.team_id to team(id) and none from
-- invite_acceptance.selected_team_id to team(id): R2-A boundary fixtures
-- insert registry rows and call the consume primitive with synthetic team
-- ids directly, and those checks must keep passing unmodified. Writer
-- drift is instead made impossible by the deferred constraint trigger
-- below, which enforces at commit that an active Team has exactly its
-- registry row and a disbanded Team has none.

-- Composite source key so a Team row can only reference the acceptance
-- of its own inviter/accepter pair; no writer can attach a Team to
-- another pair's acceptance.
create unique index invite_acceptance_team_source_key
  on reel_private.invite_acceptance(batch_id, id, inviter, accepter);

create table reel_private.team (
  id uuid primary key default gen_random_uuid(),
  inviter uuid not null references reel_private.user_account(id),
  accepter uuid not null references reel_private.user_account(id),
  account_low uuid not null references reel_private.user_account(id),
  account_high uuid not null references reel_private.user_account(id),
  source_batch_id uuid not null,
  source_acceptance_id uuid not null,
  state text not null default 'active' check (state in ('active', 'disbanded')),
  revision bigint not null default 1 check (revision > 0),
  created_at timestamptz not null default clock_timestamp(),
  disbanded_at timestamptz,
  disbanded_by uuid references reel_private.user_account(id),
  disband_reason text check (disband_reason in ('member_leave', 'block_cascade')),
  constraint team_source_acceptance_key unique (source_acceptance_id),
  foreign key (source_batch_id, source_acceptance_id, inviter, accepter)
    references reel_private.invite_acceptance(batch_id, id, inviter, accepter),
  check (inviter <> accepter),
  check (account_low < account_high),
  check (account_low = least(inviter, accepter)),
  check (account_high = greatest(inviter, accepter)),
  check (
    (state = 'active' and disbanded_at is null
      and disbanded_by is null and disband_reason is null)
    or
    (state = 'disbanded' and disbanded_at is not null
      and disbanded_by is not null and disband_reason is not null)
  ),
  check (disbanded_by is null or disbanded_by in (inviter, accepter))
);
-- Canonical pair uniqueness: A-B and B-A are the same active pair.
create unique index team_active_pair_key
  on reel_private.team(account_low, account_high)
  where state = 'active';
create index team_low_member_idx
  on reel_private.team(account_low, state, created_at desc, id desc);
create index team_high_member_idx
  on reel_private.team(account_high, state, created_at desc, id desc);
alter table reel_private.team enable row level security;

-- Registry/Team consistency is enforced at commit, not statement time,
-- because creation inserts the Team row before the consume primitive
-- inserts the registry row, and dissolution updates the Team before
-- deleting the registry row. The current row is re-read so multiple
-- queued trigger events for one Team all judge the final state.
-- SECURITY DEFINER because the deferred trigger fires at commit, after
-- the calling security-definer RPC has restored the client role, which
-- has no access to reel_private.
create function reel_private.team_registry_consistent() returns trigger
language plpgsql volatile security definer set search_path = '' as $$
declare v_team reel_private.team%rowtype;
declare v_id uuid := case when tg_op = 'DELETE' then old.id else new.id end;
begin
  select * into v_team from reel_private.team where id = v_id;
  if not found then
    if exists (
      select 1 from reel_private.formation_active_team_pair t
      where t.team_id = v_id
    ) then
      raise sqlstate '23514' using message = 'TEAM_REGISTRY_DRIFT';
    end if;
    return null;
  end if;
  if v_team.state = 'active' then
    if not exists (
      select 1 from reel_private.formation_active_team_pair t
      where t.team_id = v_team.id
        and t.account_low = v_team.account_low
        and t.account_high = v_team.account_high
    ) then
      raise sqlstate '23514' using message = 'TEAM_REGISTRY_DRIFT';
    end if;
  elsif exists (
    select 1 from reel_private.formation_active_team_pair t
    where t.team_id = v_team.id
  ) then
    raise sqlstate '23514' using message = 'TEAM_REGISTRY_DRIFT';
  end if;
  return null;
end $$;
create constraint trigger team_registry_consistency
  after insert or update or delete on reel_private.team
  deferrable initially deferred
  for each row execute function reel_private.team_registry_consistent();

-- The mirror check on the registry side: deleting or repointing the
-- registry row of a real Team cannot commit unless the Team is disbanded
-- (or removed) in the same transaction, and a registry row cannot be
-- attached to a disbanded Team. A registry row whose team_id has no Team
-- row is the R2-A boundary fixture and remains allowed.
create function reel_private.formation_active_team_pair_consistent()
returns trigger
language plpgsql volatile security definer set search_path = '' as $$
declare v_team_id uuid;
declare v_team reel_private.team%rowtype;
begin
  foreach v_team_id in array array[
    case when tg_op in ('UPDATE', 'DELETE') then old.team_id end,
    case when tg_op in ('INSERT', 'UPDATE') then new.team_id end
  ] loop
    if v_team_id is null then continue; end if;
    select * into v_team from reel_private.team where id = v_team_id;
    if not found then continue; end if;
    if v_team.state = 'active' then
      if not exists (
        select 1 from reel_private.formation_active_team_pair t
        where t.team_id = v_team.id
          and t.account_low = v_team.account_low
          and t.account_high = v_team.account_high
      ) then
        raise sqlstate '23514' using message = 'TEAM_REGISTRY_DRIFT';
      end if;
    elsif exists (
      select 1 from reel_private.formation_active_team_pair t
      where t.team_id = v_team.id
    ) then
      raise sqlstate '23514' using message = 'TEAM_REGISTRY_DRIFT';
    end if;
  end loop;
  return null;
end $$;
create constraint trigger formation_active_team_pair_consistency
  after insert or update or delete
  on reel_private.formation_active_team_pair
  deferrable initially deferred
  for each row
  execute function reel_private.formation_active_team_pair_consistent();

-- Team-stage disclosure (R2 Q3-B+): nickname, general profile photo
-- reference and PASS-verified age/gender only (waiting-stage summary),
-- plus intro/region/interestIds. Declared age/gender, verification/face
-- originals and contact data are never disclosed. Candidate-photo
-- disclosure settings do not govern Team relations. A subject who is not
-- Formation-allowed, or is blocked with the viewer, discloses nothing.
create function reel_private.team_profile_summary(
  p_viewer uuid, p_subject uuid
) returns jsonb language plpgsql stable set search_path = '' as $$
declare v_base jsonb;
declare v_intro text;
declare v_region text;
declare v_interests jsonb;
begin
  v_base := reel_private.formation_profile_summary(p_viewer, p_subject, 'waiting');
  if p_subject is null
     or not reel_private.formation_allowed(p_subject)
     or (p_viewer is not null and p_viewer <> p_subject
         and reel_private.formation_pair_blocked(p_viewer, p_subject)) then
    return jsonb_build_object(
      'nickname', null, 'photoRef', null,
      'intro', null, 'region', null, 'interestIds', '[]'::jsonb);
  end if;
  select p.intro, p.region into v_intro, v_region
  from reel_private.profile p where p.account_id = p_subject;
  select coalesce(jsonb_agg(u.interest_id order by u.interest_id), '[]'::jsonb)
    into v_interests
  from reel_private.user_interest u where u.account_id = p_subject;
  return v_base || jsonb_build_object(
    'intro', v_intro, 'region', v_region, 'interestIds', v_interests);
end $$;

-- Active-member projection. teamProfile is the R2-C TEAM-11 slot and is
-- explicitly null until R2-C implements it; R2-B does not pre-implement
-- Team profile or condition approval.
create function reel_private.team_projection(
  p_team uuid, p_viewer uuid
) returns jsonb language plpgsql stable set search_path = '' as $$
declare v_t reel_private.team%rowtype;
declare v_partner uuid;
begin
  select * into v_t from reel_private.team where id = p_team;
  if not found or v_t.state <> 'active'
     or p_viewer not in (v_t.inviter, v_t.accepter) then
    return null;
  end if;
  v_partner := case when p_viewer = v_t.inviter
    then v_t.accepter else v_t.inviter end;
  return jsonb_build_object(
    'teamId', v_t.id,
    'state', v_t.state,
    'revision', v_t.revision,
    'createdAt', v_t.created_at,
    'sourceBatchId', v_t.source_batch_id,
    'sourceAcceptanceId', v_t.source_acceptance_id,
    'members', jsonb_build_array(
      jsonb_build_object(
        'userRef', v_t.inviter,
        'isMe', p_viewer = v_t.inviter,
        'role', 'inviter',
        'profileSummary',
          reel_private.team_profile_summary(p_viewer, v_t.inviter)),
      jsonb_build_object(
        'userRef', v_t.accepter,
        'isMe', p_viewer = v_t.accepter,
        'role', 'accepter',
        'profileSummary',
          reel_private.team_profile_summary(p_viewer, v_t.accepter))),
    'partnerProfileSummary',
      reel_private.team_profile_summary(p_viewer, v_partner),
    'teamProfile', null);
end $$;

-- Minimal projection for disbanded Teams and for receipt replay when the
-- current relation no longer authorizes profile disclosure. It carries no
-- member or profile data, so replay can never resurrect an active profile
-- after dissolution, block or revocation.
create function reel_private.team_minimal_projection(p_team uuid)
returns jsonb language plpgsql stable set search_path = '' as $$
declare v_t reel_private.team%rowtype;
begin
  select * into v_t from reel_private.team where id = p_team;
  if not found then return null; end if;
  if v_t.state = 'disbanded' then
    return jsonb_build_object(
      'teamId', v_t.id, 'state', 'disbanded',
      'disbandedAt', v_t.disbanded_at);
  end if;
  return jsonb_build_object('teamId', v_t.id, 'state', v_t.state);
end $$;

-- Internal dissolution primitive, shared by TEAM-12 and the future R2-D
-- block cascade (reason 'block_cascade').
--
-- Caller obligations: the caller must already hold the complete sorted
-- account guards UPDATE for both members (and, for Formation-domain
-- writers, the inviter advisory lock before the guards). This primitive
-- locks the Team row, disbands it, deletes the active-pair registry row,
-- revokes prior team-destination inbox projections and notifies the
-- partner, all in the caller's transaction. It deliberately does not
-- require the partner to be Formation-allowed and does not check the
-- actor's capability: the public wrapper checks the actor, and R2-D must
-- be able to dissolve a Team whose partner is restricted or blocked.
-- No Group, Friendship, Matching or Credit Ledger cascade exists here;
-- those lifecycles are independent of the two-person Team.
create function reel_private.formation_team_dissolve_internal(
  p_team uuid, p_actor uuid, p_reason text
) returns jsonb language plpgsql volatile set search_path = '' as $$
declare v_t reel_private.team%rowtype;
declare v_partner uuid;
declare v_revision bigint;
begin
  if p_team is null or p_actor is null
     or p_reason not in ('member_leave', 'block_cascade') then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  select * into v_t from reel_private.team where id = p_team for update;
  if not found or p_actor not in (v_t.inviter, v_t.accepter) then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  v_partner := case when p_actor = v_t.inviter
    then v_t.accepter else v_t.inviter end;
  if v_t.state = 'disbanded' then
    return jsonb_build_object(
      'team', reel_private.team_minimal_projection(p_team),
      'alreadyDisbanded', true,
      'partner', v_partner);
  end if;
  update reel_private.team
  set state = 'disbanded',
      disbanded_at = clock_timestamp(),
      disbanded_by = p_actor,
      disband_reason = p_reason,
      revision = revision + 1
  where id = p_team
  returning revision into v_revision;
  delete from reel_private.formation_active_team_pair
  where team_id = p_team
    and account_low = v_t.account_low
    and account_high = v_t.account_high;
  -- Revoke prior team-destination projections before recording the
  -- dissolution notice itself, which also uses the team destination.
  update reel_private.local_inbox
  set revoked_at = coalesce(revoked_at, clock_timestamp())
  where destination_kind = 'team' and destination_id = p_team
    and revoked_at is null;
  perform reel_private.formation_notify(
    v_partner, 'formation.team.disbanded', p_team, v_revision,
    'team', p_team);
  return jsonb_build_object(
    'team', reel_private.team_minimal_projection(p_team),
    'alreadyDisbanded', false,
    'partner', v_partner);
end $$;

-- Extend the R2-A inbox relation with the team destination. Membership in
-- the Team (any state) authorizes listing the notice, so the dissolution
-- notice remains listable after disbanding; the destination carries only
-- the team id and no profile data. Invitation and invitation_batch
-- behavior is unchanged from migration .007.
create or replace function reel_private.formation_inbox_relation(
  p_actor uuid, p_kind text, p_destination uuid
) returns boolean language plpgsql stable set search_path = '' as $$
declare v_i reel_private.invitation%rowtype;
declare v_batch_state text;
begin
  if p_kind = 'invitation' then
    select * into v_i from reel_private.invitation where id = p_destination;
    if not found or v_i.target_account is distinct from p_actor
       or v_i.state <> 'open' or v_i.expires_at <= clock_timestamp() then
      return false;
    end if;
    select state into v_batch_state from reel_private.invite_batch
    where id = v_i.batch_id;
    return v_batch_state = 'open'
      and reel_private.formation_allowed(v_i.inviter)
      and not reel_private.formation_pair_blocked(v_i.inviter, p_actor);
  elsif p_kind = 'invitation_batch' then
    return exists (
      select 1 from reel_private.invite_batch b
      where b.id = p_destination and b.inviter = p_actor
    ) or exists (
      select 1 from reel_private.invite_acceptance a
      where a.batch_id = p_destination and a.accepter = p_actor
    ) or exists (
      select 1 from reel_private.invitation i
      join reel_private.invite_acceptance a on a.id = i.acceptance_id
      where i.batch_id = p_destination and a.accepter = p_actor
    );
  elsif p_kind = 'team' then
    return exists (
      select 1 from reel_private.team t
      where t.id = p_destination
        and p_actor in (t.inviter, t.accepter)
    );
  end if;
  return false;
end $$;

-- TEAM-07. Choose a waiting accepter and create the two-person Team.
--
-- Lock order follows the R2-A canonical order: inviter advisory lock,
-- sorted account guards UPDATE, batch, invitation, acceptance, token,
-- then receipt. Both guards UPDATE serialize every Formation writer that
-- touches either account (creation, dissolution, withdraw, respond,
-- batch close), which is what makes the four-team limit and canonical
-- pair checks race-safe; the consume primitive rechecks them as backstop.
-- Receipt target is the actor, so reusing one idempotency key for a
-- different acceptance is an IDEMPOTENCY_KEY_CONFLICT. The stored receipt
-- envelope is minimal (ids only); replay re-projects current state under
-- current authorization and never returns a stale profile.
create function public.team_choose_teammate(
  p_invite_batch_id uuid, p_acceptance_id uuid, p_idempotency_key uuid
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_batch uuid;
declare v_inviter uuid;
declare v_accepter uuid;
declare v_invitation uuid;
declare v_batch_state text;
declare v_acceptance_state text;
declare v_wait_expires timestamptz;
declare v_canonical text;
declare v_replay jsonb;
declare v_team_id uuid;
declare v_team_state text;
declare v_message text;
declare v_constraint text;
begin
  if p_invite_batch_id is null or p_acceptance_id is null
     or p_idempotency_key is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  select batch_id, inviter, accepter, invitation_id
    into v_batch, v_inviter, v_accepter, v_invitation
  from reel_private.invite_acceptance where id = p_acceptance_id;
  if not found or v_inviter <> v_actor or v_batch <> p_invite_batch_id then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  perform reel_private.formation_advisory_inviter(v_actor);
  perform reel_private.formation_lock_guards(array[v_actor, v_accepter], true);
  perform reel_private.formation_require_formation(v_actor);
  select state into v_batch_state from reel_private.invite_batch
  where id = p_invite_batch_id for update;
  perform 1 from reel_private.invitation where id = v_invitation for update;
  select batch_id, inviter, accepter, state, wait_expires_at
    into v_batch, v_inviter, v_accepter, v_acceptance_state, v_wait_expires
  from reel_private.invite_acceptance where id = p_acceptance_id for update;
  if v_batch <> p_invite_batch_id or v_inviter <> v_actor then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  perform 1 from reel_private.invitation_token
  where invitation_id = v_invitation for update;

  v_canonical := jsonb_build_array(p_invite_batch_id, p_acceptance_id)::text;
  v_replay := reel_private.receipt_lookup(
    v_actor, 'team_choose_teammate', v_actor, p_idempotency_key, v_canonical);
  if v_replay is not null then
    v_team_id := (v_replay->>'teamId')::uuid;
    select state into v_team_state from reel_private.team where id = v_team_id;
    if not found then
      raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
    end if;
    if v_team_state = 'active'
       and reel_private.formation_allowed(v_accepter)
       and not reel_private.formation_pair_blocked(v_actor, v_accepter) then
      return jsonb_build_object('data', jsonb_build_object(
        'team', reel_private.team_projection(v_team_id, v_actor),
        'myActiveTeamCount',
          reel_private.formation_active_team_count(v_actor)));
    end if;
    return jsonb_build_object('data', jsonb_build_object(
      'team', reel_private.team_minimal_projection(v_team_id),
      'myActiveTeamCount',
        reel_private.formation_active_team_count(v_actor)));
  end if;

  -- Prechecks under locks. The consume primitive remains the backstop and
  -- rechecks every condition; on any failure here the acceptance is not
  -- consumed and remains waiting.
  if v_batch_state <> 'open' then
    raise sqlstate 'PT409' using message = 'INVALID_STATE';
  end if;
  if v_acceptance_state = 'selected' then
    raise sqlstate 'PT409' using message = 'ALREADY_SELECTED';
  end if;
  if v_acceptance_state <> 'waiting'
     or v_wait_expires <= clock_timestamp() then
    raise sqlstate 'PT409' using message = 'INVALID_STATE';
  end if;
  if not reel_private.formation_allowed(v_accepter) then
    raise sqlstate 'PT403' using message = 'FORBIDDEN';
  end if;
  -- A block is never confirmed to the counterparty.
  if reel_private.formation_pair_blocked(v_actor, v_accepter) then
    raise sqlstate 'PT409' using message = 'INVALID_STATE';
  end if;
  if reel_private.formation_same_active_team(v_actor, v_accepter) then
    raise sqlstate 'PT409' using message = 'DUPLICATE_TEAM';
  end if;
  if reel_private.formation_active_team_count(v_actor) >= 4 then
    raise sqlstate 'PT409' using message = 'TEAM_LIMIT_REACHED';
  end if;
  -- The partner's limit is not exposed; it is a generic state error.
  if reel_private.formation_active_team_count(v_accepter) >= 4 then
    raise sqlstate 'PT409' using message = 'INVALID_STATE';
  end if;

  v_team_id := gen_random_uuid();
  begin
    insert into reel_private.team(
      id, inviter, accepter, account_low, account_high,
      source_batch_id, source_acceptance_id)
    values (
      v_team_id, v_actor, v_accepter,
      least(v_actor, v_accepter), greatest(v_actor, v_accepter),
      p_invite_batch_id, p_acceptance_id);
    perform reel_private.formation_acceptance_consume_selection(
      p_invite_batch_id, p_acceptance_id, v_actor, v_accepter, v_team_id);
  exception
    when sqlstate 'PT409' then
      get stacked diagnostics v_message = message_text;
      if v_message = 'TEAM_LIMIT_REACHED'
         and reel_private.formation_active_team_count(v_actor) < 4 then
        raise sqlstate 'PT409' using message = 'INVALID_STATE';
      end if;
      raise;
    when sqlstate 'PT403' then
      if reel_private.formation_pair_blocked(v_actor, v_accepter) then
        raise sqlstate 'PT409' using message = 'INVALID_STATE';
      end if;
      raise;
    when unique_violation then
      get stacked diagnostics v_constraint = constraint_name;
      if v_constraint = 'team_source_acceptance_key' then
        raise sqlstate 'PT409' using message = 'ALREADY_SELECTED';
      end if;
      raise sqlstate 'PT409' using message = 'DUPLICATE_TEAM';
  end;

  perform reel_private.formation_operation_record(
    'team_choose_teammate', v_team_id, p_idempotency_key);
  perform reel_private.receipt_store(
    v_actor, 'team_choose_teammate', v_actor, p_idempotency_key, v_canonical,
    jsonb_build_object(
      'teamId', v_team_id,
      'acceptanceId', p_acceptance_id,
      'inviteBatchId', p_invite_batch_id));
  return jsonb_build_object('data', jsonb_build_object(
    'team', reel_private.team_projection(v_team_id, v_actor),
    'myActiveTeamCount', reel_private.formation_active_team_count(v_actor)));
end $$;

-- TEAM-09. The actor's active Teams plus selection-wait counts. Waiting
-- invitations/acceptances do not occupy a Team slot. Partner summaries
-- use Team-stage disclosure and null out when the partner is not
-- Formation-allowed or is blocked with the actor.
create function public.my_teams()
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
          reel_private.team_profile_summary(v_actor, t.partner))
      order by t.created_at desc, t.id desc), '[]'::jsonb)
    into v_teams
  from (
    select team.*,
      case when team.inviter = v_actor then team.accepter
           else team.inviter end as partner
    from reel_private.team team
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
        and a.wait_expires_at > clock_timestamp())));
end $$;

-- TEAM-10. Active-member Team detail. Non-members and disbanded Teams are
-- indistinguishable from nonexistent Teams (existence non-disclosure).
-- A current block relation also returns RESOURCE_NOT_FOUND: the block
-- boundary wins over membership for profile/photo disclosure.
create function public.team_detail(p_team_id uuid)
returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_inviter uuid;
declare v_accepter uuid;
declare v_state text;
begin
  if p_team_id is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  select inviter, accepter, state into v_inviter, v_accepter, v_state
  from reel_private.team where id = p_team_id;
  if not found or v_actor not in (v_inviter, v_accepter)
     or v_state <> 'active' then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  perform reel_private.formation_lock_guards(
    array[v_inviter, v_accepter], false);
  perform reel_private.formation_require_formation(v_actor);
  select state into v_state from reel_private.team
  where id = p_team_id for share;
  if v_state <> 'active'
     or reel_private.formation_pair_blocked(v_inviter, v_accepter) then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  return jsonb_build_object('data', jsonb_build_object(
    'team', reel_private.team_projection(p_team_id, v_actor)));
end $$;

-- TEAM-12. Leave and disband the two-person Team. Either member may leave
-- without partner consent; the registry row is deleted in the same
-- transaction, returning both members' slots. A disbanded Team is never
-- restored: re-formation requires a new explicit invite/accept/choose.
-- Receipt target is the actor, so reusing one idempotency key for a
-- different Team conflicts. Replay and repeat leave return the current
-- minimal projection with no duplicate notification.
create function public.team_leave(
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
  perform reel_private.formation_require_formation(v_actor);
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
  public.team_choose_teammate(uuid, uuid, uuid),
  public.my_teams(),
  public.team_detail(uuid),
  public.team_leave(uuid, uuid)
  from public, anon, authenticated, service_role;
grant execute on function
  public.team_choose_teammate(uuid, uuid, uuid),
  public.my_teams(),
  public.team_detail(uuid),
  public.team_leave(uuid, uuid)
  to authenticated;
