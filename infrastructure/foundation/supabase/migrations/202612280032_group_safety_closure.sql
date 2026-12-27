-- Sprint 3.5 Owner decisions. Freeze the four-member relation at confirmation.
-- A block must survive an immediate unblock, including before the first Group read.
create function reel_private.group_origin_created()
returns trigger language plpgsql set search_path = '' as $$
declare v_id uuid;
begin
  for v_id in
    select distinct m.id from inserted_participants i
    join reel_private.meeting m on m.id = i.meeting_id
    where m.application_id is not null
    order by m.id
  loop
    perform reel_private.group_ensure_for_meeting(v_id);
  end loop;
  return null;
end $$;

create trigger group_origin_created
after insert on reel_private.meeting_participant
referencing new table as inserted_participants
for each statement execute function reel_private.group_origin_created();

-- Existing meetings may predate the first Group read.
select reel_private.group_ensure_for_meeting(m.id)
from reel_private.meeting m where m.application_id is not null
  and not exists (select 1 from reel_private.meeting_group g
                  where g.origin_meeting_id = m.id);

-- Acquire the complete set once, before any domain locks. A pair can share
-- multiple Groups. Account deletion covers all Groups of the withdrawing user.
create function reel_private.group_safety_guards(p_actor uuid, p_target uuid)
returns uuid[] language sql stable set search_path = '' as $$
  select array_agg(distinct id order by id) from (
    select p_actor as id
    union all select p_target where p_target is not null
    union all
    select member.account_id
    from reel_private.meeting_group_member actor
    join reel_private.meeting_group g on g.id = actor.group_id
    join reel_private.meeting_group_member member on member.group_id = g.id
    where actor.account_id = p_actor and g.status <> 'dissolved'
      and (p_target is null or exists (
        select 1 from reel_private.meeting_group_member other
        where other.group_id = g.id and other.account_id = p_target))
  ) parties;
$$;

create function reel_private.group_safety_cascade()
returns trigger language plpgsql set search_path = '' as $$
declare v_group reel_private.meeting_group%rowtype;
declare v_actor uuid;
declare v_target uuid;
begin
  if tg_table_name = 'formation_block' then
    v_actor := new.blocker;
    v_target := new.blocked;
  else
    v_actor := new.id;
  end if;
  for v_group in
    select g.* from reel_private.meeting_group g
    join reel_private.meeting_group_member a on a.group_id = g.id
    where a.account_id = v_actor and g.status <> 'dissolved'
      and (v_target is null or exists (
        select 1 from reel_private.meeting_group_member b
        where b.group_id = g.id and b.account_id = v_target))
    order by g.id for update of g
  loop
    perform reel_private.group_dissolve(v_group,
      case when v_target is null then 'member_left' else 'blocked' end);
  end loop;
  return new;
end $$;

create trigger group_block_cascade after insert on reel_private.formation_block
for each row execute function reel_private.group_safety_cascade();

create trigger group_deletion_cascade after update of account_state on reel_private.user_account
for each row when (new.account_state = 'deletion_pending' and old.account_state <> new.account_state)
execute function reel_private.group_safety_cascade();

revoke execute on function reel_private.group_origin_created(),
  reel_private.group_safety_guards(uuid, uuid), reel_private.group_safety_cascade()
from public, anon, authenticated, service_role;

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
    reel_private.group_safety_guards(v_actor, p_target_user_ref), true);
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

create or replace function public.friendship_block(
  p_friendship_id uuid, p_idempotency_key uuid
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_friendship reel_private.friendship%rowtype;
declare v_target uuid;
declare v_canonical text;
declare v_replay jsonb;
declare v_result jsonb;
declare v_retry integer;
begin
  if p_friendship_id is null or p_idempotency_key is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  select * into v_friendship from reel_private.friendship
    where id = p_friendship_id and v_actor in (account_low, account_high);
  if not found then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  perform reel_private.formation_lock_guards(
    reel_private.group_safety_guards(v_actor,
      case when v_friendship.account_low = v_actor then v_friendship.account_high
           else v_friendship.account_low end), true);
  v_friendship := reel_private.friendship_lock(
    v_actor, p_friendship_id);
  v_target := case when v_friendship.account_low = v_actor
                   then v_friendship.account_high
                   else v_friendship.account_low end;
  v_canonical := jsonb_build_array('friendship_block')::text;
  v_replay := reel_private.receipt_lookup(
    v_actor, 'friendship_block', p_friendship_id,
    p_idempotency_key, v_canonical);
  if v_replay is not null then
    if exists (select 1 from reel_private.formation_block
               where blocker = v_actor and blocked = v_target) then
      perform reel_private.safety_terminate_pair(
        v_actor, v_target);
      perform reel_private.relationship_block_cascade(
        v_actor, v_target);
    end if;
    select * into v_friendship from reel_private.friendship
      where id = p_friendship_id;
    return jsonb_build_object('data', jsonb_build_object(
      'friendshipId', p_friendship_id,
      'status', v_friendship.status,
      'blocked', exists (
        select 1 from reel_private.formation_block
        where blocker = v_actor and blocked = v_target)));
  end if;
  perform reel_private.formation_require_safety(v_actor);
  v_retry := reel_private.relationship_block_apply(
    v_actor, v_target);
  if v_retry is not null then
    return reel_private.formation_error_envelope(
      'RATE_LIMITED', 429, v_retry);
  end if;
  select * into v_friendship from reel_private.friendship
    where id = p_friendship_id;
  v_result := jsonb_build_object('data', jsonb_build_object(
    'friendshipId', p_friendship_id,
    'status', v_friendship.status,
    'blocked', true));
  perform reel_private.formation_operation_record(
    'friendship_block', p_friendship_id, p_idempotency_key);
  perform reel_private.receipt_store(
    v_actor, 'friendship_block', p_friendship_id,
    p_idempotency_key, v_canonical, v_result);
  return v_result;
end $$;

create or replace function public.meeting_block_counterpart(
  p_application_id uuid, p_target_slot text,
  p_idempotency_key uuid
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_meeting reel_private.meeting%rowtype;
declare v_target uuid;
declare v_canonical text;
declare v_replay jsonb;
declare v_result jsonb;
declare v_retry integer;
begin
  if p_application_id is null or p_idempotency_key is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  -- Resolve the immutable opponent slot before locking. Recheck membership
  -- and resolve it again under the meeting lock below.
  select m.* into v_meeting from reel_private.meeting m
  join reel_private.meeting_participant mp on mp.meeting_id = m.id
  where (m.application_id = p_application_id or m.reunion_proposal_id = p_application_id)
    and mp.account_id = v_actor;
  if not found then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  v_target := reel_private.meeting_opponent_slot_account(
    v_meeting, v_actor, p_target_slot);
  perform reel_private.formation_lock_guards(
    reel_private.group_safety_guards(v_actor, v_target) || array(
      select account_id from reel_private.meeting_participant
      where meeting_id = v_meeting.id), true);
  v_meeting := reel_private.meeting_lock(
    v_actor, p_application_id);
  v_target := reel_private.meeting_opponent_slot_account(
    v_meeting, v_actor, p_target_slot);
  v_canonical := jsonb_build_array(
    'meeting_block_counterpart', p_target_slot)::text;
  v_replay := reel_private.receipt_lookup(
    v_actor, 'meeting_block_counterpart', p_application_id,
    p_idempotency_key, v_canonical);
  if v_replay is not null then
    if exists (select 1 from reel_private.formation_block
               where blocker = v_actor and blocked = v_target) then
      perform reel_private.safety_terminate_pair(
        v_actor, v_target);
      perform reel_private.relationship_block_cascade(
        v_actor, v_target);
    end if;
    return jsonb_build_object('data', jsonb_build_object(
      'counterpartRef', 'opponent_' || p_target_slot,
      'blocked', exists (
        select 1 from reel_private.formation_block
        where blocker = v_actor and blocked = v_target)));
  end if;
  perform reel_private.formation_require_safety(v_actor);
  v_retry := reel_private.relationship_block_apply(
    v_actor, v_target);
  if v_retry is not null then
    return reel_private.formation_error_envelope(
      'RATE_LIMITED', 429, v_retry);
  end if;
  v_result := jsonb_build_object('data', jsonb_build_object(
    'counterpartRef', 'opponent_' || p_target_slot,
    'blocked', true));
  perform reel_private.formation_operation_record(
    'meeting_block_counterpart', p_application_id,
    p_idempotency_key);
  perform reel_private.receipt_store(
    v_actor, 'meeting_block_counterpart', p_application_id,
    p_idempotency_key, v_canonical, v_result);
  return v_result;
end $$;

create or replace function reel_private.withdrawal_actor(p_exclusive boolean) returns uuid
language plpgsql volatile set search_path='' as $$
declare s uuid:=reel_private.live_subject();a uuid;
begin
 if p_exclusive then
  select i.account_id into a from reel_private.auth_identity i where i.auth_user_id=s;
  if not found then raise sqlstate 'PT404' using message='RESOURCE_NOT_FOUND'; end if;
  perform reel_private.formation_lock_guards(reel_private.group_safety_guards(a, null), true);
 else
  select i.account_id into a from reel_private.auth_identity i join reel_private.account_guard g on g.principal_id=i.account_id
  where i.auth_user_id=s for share of g;
 end if;
 if not found then raise sqlstate 'PT404' using message='RESOURCE_NOT_FOUND'; end if;
 perform reel_private.live_subject();
 if exists(select 1 from reel_private.user_account u join reel_private.account_guard g on g.principal_id=u.id
 where u.id=a and g.access_revoked and u.account_state='normal') then raise sqlstate 'PT404' using message='RESOURCE_NOT_FOUND'; end if;
 return a;
end $$;

create or replace function reel_private.group_refresh(p_group_id uuid)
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
  v_now := clock_timestamp();
  if v_group.status = 'dissolved' then
    return v_group;
  end if;
  -- Reconcile pre-upgrade blocks, departures and revoked accounts.
  if exists (select 1 from reel_private.meeting_group_member m
    join reel_private.user_account u on u.id = m.account_id
    join reel_private.account_guard a on a.principal_id = m.account_id
    where m.group_id = v_group.id and (u.account_state = 'deletion_pending' or a.access_revoked))
  then
    return reel_private.group_dissolve(v_group, 'member_left');
  end if;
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
    if exists (select 1 from reel_private.meeting_group_member m
      join reel_private.user_account u on u.id = m.account_id
      where m.group_id = v_group.id and u.account_state <> 'normal') then
      perform reel_private.reunion_terminate(
        v_group, v_proposal, 'invalidated', 'confirmation_blocked');
    elsif v_proposal.status in ('proposed', 'consenting')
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

create or replace function public.group_retention_vote(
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
  -- .031: current authorization before receipt_lookup.
  perform reel_private.meeting_require_sender(v_actor);
  if exists (select 1 from reel_private.meeting_group_member
             where group_id = p_group_id
               and account_id = v_actor
               and left_at is not null) then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  if v_group.dissolved_reason in ('blocked', 'member_left') then
    raise sqlstate 'PT409' using message = 'GROUP_RETENTION_CLOSED';
  end if;
  v_canonical := jsonb_build_array(
    'group_retention_vote', p_meeting_id, p_decision)::text;
  v_replay := reel_private.receipt_lookup(
    v_actor, 'group_retention_vote', p_group_id,
    p_idempotency_key, v_canonical);
  if v_replay is not null then return v_replay; end if;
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

create or replace function public.reunion_propose(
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
  -- .031: current authorization before receipt_lookup. The
  -- retained-status eligibility check stays after the lookup
  -- (settled state), with the same error as before.
  perform reel_private.meeting_require_sender(v_actor);
  if exists (select 1 from reel_private.meeting_group_member
       where group_id = p_group_id and account_id = v_actor
         and left_at is not null) then
    raise sqlstate 'PT409' using message = 'REUNION_NOT_ELIGIBLE';
  end if;
  if v_group.dissolved_reason in ('blocked', 'member_left') then
    raise sqlstate 'PT409' using message = 'REUNION_NOT_ELIGIBLE';
  end if;
  v_canonical := jsonb_build_array(
    'reunion_propose', v_digest)::text;
  v_replay := reel_private.receipt_lookup(
    v_actor, 'reunion_propose', p_group_id,
    p_idempotency_key, v_canonical);
  if v_replay is not null then return v_replay; end if;
  perform reel_private.plan_activity_assert_catalog(v_codes);
  if v_group.status <> 'retained' then
    raise sqlstate 'PT409' using message = 'REUNION_NOT_ELIGIBLE';
  end if;
  v_now := clock_timestamp();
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
        terms_digest, created_at)
      values (
        p_group_id, v_actor, p_starts_at, p_ends_at,
        v_region, p_anywhere, v_codes, p_waiver_requested,
        'proposed', v_deadline, v_digest, v_now)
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

create or replace function public.reunion_consent_decide(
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
  -- .031: current authorization before receipt_lookup.
  perform reel_private.meeting_require_sender(v_actor);
  if exists (select 1 from reel_private.meeting_group_member
             where group_id = v_group.id
               and account_id = v_actor
               and left_at is not null) then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  if v_group.dissolved_reason in ('blocked', 'member_left') then
    raise sqlstate 'PT409' using message = 'INVALID_STATE';
  end if;
  v_canonical := jsonb_build_array(
    'reunion_consent_decide', p_decision, p_consent_waiver,
    p_terms_digest)::text;
  v_replay := reel_private.receipt_lookup(
    v_actor, 'reunion_consent_decide', p_proposal_id,
    p_idempotency_key, v_canonical);
  if v_replay is not null then return v_replay; end if;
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
