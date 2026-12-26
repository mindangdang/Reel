-- Sprint 3 S3-B Relationship query/block linkage (forward-only,
-- .001~.025 unmodified; .026 is reserved for the parallel
-- payment/settlement/Worker stabilization lane, .028 for
-- S3-C Group/Reunion). Stacked on main af3a2505.
--
-- Why this migration exists: .025 landed the Interest/After/
-- Friendship mutations and direct-chat reads, but no query
-- surface enumerates my Friendships or resolves one
-- Friendship by id (nickname/status/contact-consent/last
-- message), and no block path exists that does not expose
-- the counterpart accountId (safety_block is addressed by
-- p_target_user_ref, which .025 deliberately never projects
-- for meeting opponents). This slice adds exactly those
-- missing surfaces and nothing else:
--
--   friendship_list(integer)          -- my Friendships
--   friendship_detail(uuid)           -- one Friendship
--   friendship_block(uuid, uuid)      -- block from Friendship
--   meeting_block_counterpart(uuid, text, uuid)
--                                     -- block by opponent slot
--
-- Policy (P0-B 06, PP-OD-11/20, OD-B5): Interest, mutual
-- interest, After request, accepted After, Friendship and
-- contact-exchange consent stay distinct states; nothing
-- here creates any of them. A block ends the Friendship and
-- withdraws contact-exchange consent visibility (06 §4.2);
-- reconnection is only via a new After path, so unblocking
-- never revives an ended Friendship. Blocked pairs are
-- existence-hidden from list/detail exactly like
-- meeting_interest_list hides them. Contact values are
-- never stored or projected here -- consent state only,
-- fail-closed until the contact-value policy is approved.
-- Counterpart accountIds never leave the server: people are
-- nickname + opaque slot/ref only.

-- ---------------------------------------------------------------------
-- 1. Friendship projection. One row shape for list and detail
--    so the client decodes a single DTO. sourceApplicationId
--    + counterpartSlot let the client reuse meeting_report
--    (slot-addressed) for report linkage without any new
--    report surface; lastMessage is a preview only (deleted
--    bodies stay tombstoned).
-- ---------------------------------------------------------------------
create function reel_private.friendship_dto(
  p_friendship reel_private.friendship, p_actor uuid
) returns jsonb language plpgsql stable set search_path = '' as $$
declare v_counterpart uuid;
declare v_meeting reel_private.meeting%rowtype;
declare v_ref text;
declare v_last reel_private.direct_chat_message%rowtype;
begin
  v_counterpart := case when p_friendship.account_low = p_actor
                        then p_friendship.account_high
                        else p_friendship.account_low end;
  select * into v_meeting from reel_private.meeting
    where id = p_friendship.source_meeting_id;
  v_ref := reel_private.meeting_ref(v_meeting, p_actor,
                                    v_counterpart);
  select * into v_last from reel_private.direct_chat_message m
    where m.friendship_id = p_friendship.id
    order by m.created_at desc, m.id desc
    limit 1;
  return jsonb_build_object(
    'friendshipId', p_friendship.id,
    'counterpartNickname', (
      select pr.nickname from reel_private.profile pr
      where pr.account_id = v_counterpart),
    'counterpartSlot', case v_ref
      when 'opponent_a' then 'a'
      when 'opponent_b' then 'b'
      else null end,
    'status', p_friendship.status,
    'sourceApplicationId', v_meeting.application_id,
    'createdAt', p_friendship.created_at,
    'endedAt', p_friendship.ended_at,
    'contactExchange', jsonb_build_object(
      'myConsent', exists (
        select 1 from reel_private.contact_exchange_consent c
        where c.friendship_id = p_friendship.id
          and c.account_id = p_actor),
      'mutualConsent', (
        select count(*) >= 2
        from reel_private.contact_exchange_consent c
        where c.friendship_id = p_friendship.id)),
    'lastMessage', case when v_last.id is null then null
      else jsonb_build_object(
        'messageId', v_last.id,
        'senderRef', case when v_last.sender_id = p_actor
                          then 'me' else 'friend' end,
        'body', v_last.body,
        'status', v_last.status,
        'createdAt', v_last.created_at) end);
end $$;

-- My Friendships, most recent direct-chat activity first.
-- Ended Friendships stay listed (history/detail remain
-- readable); a pair blocked in either direction is hidden
-- entirely, mirroring meeting_interest_list.
create function public.friendship_list(p_limit integer)
returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_rows jsonb;
begin
  if p_limit is null or p_limit < 1 or p_limit > 100 then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  perform reel_private.formation_lock_guards(
    array[v_actor], false);
  select coalesce(jsonb_agg(row order by activity desc,
                                     created_at desc, id desc),
                  '[]'::jsonb)
    into v_rows
  from (
    select f.id, f.created_at,
      coalesce((select max(m.created_at)
                from reel_private.direct_chat_message m
                where m.friendship_id = f.id),
               f.created_at) as activity,
      reel_private.friendship_dto(f, v_actor) as row
    from reel_private.friendship f
    where (f.account_low = v_actor
           or f.account_high = v_actor)
      and not reel_private.formation_pair_blocked(
        f.account_low, f.account_high)
    order by activity desc, f.created_at desc, f.id desc
    limit p_limit) s;
  return jsonb_build_object('data', jsonb_build_object(
    'friendships', v_rows));
end $$;

-- One Friendship by id (entry from an accepted After, where
-- only the friendshipId is known, and detail refresh after
-- end/contact-consent). Non-member and blocked pairs get
-- the same PT404 as a missing id.
create function public.friendship_detail(p_friendship_id uuid)
returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_friendship reel_private.friendship%rowtype;
begin
  if p_friendship_id is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  v_friendship := reel_private.friendship_lock(
    v_actor, p_friendship_id);
  if reel_private.formation_pair_blocked(
       v_friendship.account_low, v_friendship.account_high) then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  return jsonb_build_object('data', jsonb_build_object(
    'friendship',
    reel_private.friendship_dto(v_friendship, v_actor)));
end $$;

-- ---------------------------------------------------------------------
-- 2. Block linkage without accountId exposure. Both entry
--    points run the existing safety cascade
--    (safety_terminate_pair: waits/invitations/Team/inbox)
--    and then end the pair's Friendship + contact consent
--    (P0-B 06 §4.2). Interest/After rows are not rewritten:
--    every .025 read/write already hides or rejects blocked
--    pairs, and a requested After stays undecidable while
--    blocked. Rate budget, receipt and operation record
--    mirror safety_block (.015) exactly; a replay heals a
--    block row that never cascaded and never re-blocks
--    after an unblock.
-- ---------------------------------------------------------------------
create function reel_private.relationship_block_cascade(
  p_actor uuid, p_target uuid
) returns void language plpgsql volatile set search_path = '' as $$
begin
  update reel_private.friendship
    set status = 'ended', ended_at = clock_timestamp(),
        ended_by = p_actor
  where account_low = least(p_actor, p_target)
    and account_high = greatest(p_actor, p_target)
    and status = 'active';
  delete from reel_private.contact_exchange_consent c
  using reel_private.friendship f
  where c.friendship_id = f.id
    and f.account_low = least(p_actor, p_target)
    and f.account_high = greatest(p_actor, p_target);
end $$;

create function reel_private.relationship_block_apply(
  p_actor uuid, p_target uuid
) returns integer language plpgsql volatile
set search_path = '' as $$
declare v_existing boolean;
declare v_rate jsonb;
begin
  -- Caller holds both pair guards (friendship_lock or
  -- meeting_lock) and has passed formation_require_safety.
  -- Returns the rate-limit retry-after seconds (no write
  -- performed) or null when the block was applied.
  v_existing := exists (
    select 1 from reel_private.formation_block
    where blocker = p_actor and blocked = p_target);
  if not v_existing then
    v_rate := reel_private.formation_rate_consume(
      'safety_block_actor',
      reel_private.formation_rate_subject(
        'actor:' || p_actor::text));
    if not (v_rate->>'allowed')::boolean then
      return (v_rate->>'retryAfterSeconds')::integer;
    end if;
  end if;
  insert into reel_private.formation_block(blocker, blocked)
  values (p_actor, p_target)
  on conflict (blocker, blocked) do nothing;
  perform reel_private.safety_terminate_pair(p_actor, p_target);
  perform reel_private.relationship_block_cascade(
    p_actor, p_target);
  return null;
end $$;

create function public.friendship_block(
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

-- Block a meeting opponent by slot (Interest/After surface,
-- where no Friendship may exist yet). The meeting relation
-- is the authorization: meeting_lock existence-hides
-- non-participants and the slot only ever resolves inside
-- the opponent team.
create function public.meeting_block_counterpart(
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

-- ---------------------------------------------------------------------
-- 3. Grants: authenticated relationship surfaces only;
--    private helpers stay fully revoked (same posture as
--    .025, scoped to this slice's functions so parallel
--    lanes' grants are untouched).
-- ---------------------------------------------------------------------
revoke execute on function
  reel_private.friendship_dto(reel_private.friendship, uuid),
  reel_private.relationship_block_cascade(uuid, uuid),
  reel_private.relationship_block_apply(uuid, uuid)
  from public, anon, authenticated, service_role;
revoke execute on function
  public.friendship_list(integer),
  public.friendship_detail(uuid),
  public.friendship_block(uuid, uuid),
  public.meeting_block_counterpart(uuid, text, uuid)
  from public, anon, service_role;
grant execute on function
  public.friendship_list(integer),
  public.friendship_detail(uuid),
  public.friendship_block(uuid, uuid),
  public.meeting_block_counterpart(uuid, text, uuid)
  to authenticated;
