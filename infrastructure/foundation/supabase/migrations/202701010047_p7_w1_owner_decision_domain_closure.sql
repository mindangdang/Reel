-- P7 W1 Owner Decision domain closure (Q10, Q27 C, Q29/Q30,
-- Q31 B/Q40 A, OD-A12). Forward migration only; .001-.046 are
-- unchanged.
--
-- Q10: a restricted account may pause/close its own existing Plan
-- (exit only). Create/update/publish/approve/reactivate keep the
-- formation gate. Pause/close cascade and refund contracts are
-- unchanged: unconfirmed applications terminate (paid obligations
-- refund), confirmed Meetings are not cascade targets.
-- Q27 C: contact exchange is removed as a feature. No contact
-- value was ever stored; consent creation is now refused on the
-- server and consent state is no longer projected (constant
-- false/false keeps the DTO shape for shipped clients). Existing
-- consent rows and receipts are preserved inert; physical purge
-- belongs to the W3 retention implementation, not this slice.
-- Termination paths still delete consent rows (existing contract,
-- also required by Q31). Friendship chat, report, block and
-- relationship end are unchanged.
-- Q29/Q30: withdrawing interest terminates a pending after request
-- for the same pair in either direction; accept revalidates
-- mutual interest and Meeting cancellation under the Meeting lock
-- with a post-lock clock. An accepted Friendship is never ended
-- by interest withdrawal. Same-Meeting re-request stays forbidden
-- and the ends_at + 7d deadline is unchanged. An invalidated
-- (absence-confirmed) interest can no longer be revived by send.
-- Q31 B/Q40 A: a Friendship ends after 90 days without a normal
-- direct-chat message, measured from the later of the current
-- period start and the last sent message inside the current
-- period. Views/reads record no activity. Reconnection resets the
-- period start, so messages from a past period never extend the
-- current one. The lifecycle Worker expires due rows exactly
-- once; chat send also refuses past the deadline so a stalled
-- Worker cannot extend a relationship. Physical deletion stays
-- with W3 retention.
-- OD-A12: every general user-block entry point applies the same
-- Friendship termination policy. friendship_block and
-- meeting_block_counterpart already ran relationship_block_cascade
-- (.027), but safety_block (the teammate/profile entry point) only
-- ran safety_terminate_pair, so a blocked pair's Friendship stayed
-- active behind the pair-block read/write gates and revived on
-- unblock. The cascade now hangs off the formation_block insert
-- itself (same shared-core shape as group_block_cascade, .032),
-- so no present or future entry point can skip it, and pairs
-- blocked before .047 are ended by backfill below. Chat access
-- stays pair-block gated while blocked and the ended Friendship
-- never auto-restores on unblock. Confirmed Meetings and
-- payment/refund obligations are not cascade targets and stay
-- independent of the block.

-- ----------------------------------------------------------------
-- Q31/Q40 schema: current period start + end reason.
-- ----------------------------------------------------------------
alter table reel_private.friendship
  add column current_period_started_at timestamptz,
  add column ended_reason text
    check (ended_reason in ('manual', 'blocked', 'inactivity'));

-- Backfill the period start from the latest accepted after
-- decision for the pair (reconnection evidence), else formation.
update reel_private.friendship f
set current_period_started_at = coalesce(
  (select max(ar.decided_at)
     from reel_private.after_request ar
    where ar.status = 'accepted'
      and least(ar.requester_id, ar.recipient_id) = f.account_low
      and greatest(ar.requester_id, ar.recipient_id)
            = f.account_high),
  f.created_at);

alter table reel_private.friendship
  alter column current_period_started_at set not null,
  alter column current_period_started_at
    set default clock_timestamp();

create index friendship_active_period_idx
  on reel_private.friendship(current_period_started_at)
  where status = 'active';

-- Single deadline definition shared by the expiry RPC, the chat
-- gate and the backlog area. Only sent messages inside the
-- current period count as activity.
create function reel_private.friendship_inactivity_deadline(
  p_friendship reel_private.friendship)
returns timestamptz language sql stable set search_path = '' as $$
  select greatest(
           p_friendship.current_period_started_at,
           coalesce(
             (select max(m.created_at)
                from reel_private.direct_chat_message m
               where m.friendship_id = p_friendship.id
                 and m.status = 'sent'
                 and m.created_at
                       >= p_friendship.current_period_started_at),
             p_friendship.current_period_started_at))
         + interval '90 days'
$$;


-- Q10: exit gate (normal/restricted only).
CREATE OR REPLACE FUNCTION public.plan_pause(p_plan_id uuid, p_idempotency_key uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
as $$
declare v_actor uuid;
declare v_team uuid;
declare v_t reel_private.team%rowtype;
declare v_p reel_private.plan%rowtype;
declare v_canonical text;
declare v_replay jsonb;
begin
  if p_plan_id is null or p_idempotency_key is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  v_team := reel_private.plan_team_of(v_actor, p_plan_id);
  v_t := reel_private.plan_lock_team_existing(v_actor, v_team);
  select * into v_p from reel_private.plan
  where id = p_plan_id for update;
  v_canonical := normalize(jsonb_build_array(p_plan_id)::text, NFC);
  v_replay := reel_private.receipt_lookup(
    v_actor, 'plan_pause', p_plan_id, p_idempotency_key, v_canonical);
  if v_replay is not null then
    return jsonb_build_object('data',
      reel_private.plan_dto(p_plan_id, v_actor));
  end if;
  if v_p.status = 'closed'
     or (v_p.status <> 'published'
         and v_p.publish_requested_by is null) then
    raise sqlstate 'PT409' using message = 'INVALID_STATE';
  end if;
  update reel_private.plan set
    status = case when status = 'published' then 'paused' else status end,
    approval_round = approval_round + 1,
    publish_requested_by = null,
    published_at = null,
    expires_at = null,
    revision = revision + 1,
    updated_at = clock_timestamp()
  where id = p_plan_id;
  perform reel_private.plan_version_superseded(
    p_plan_id, v_p.current_version_id, null);
  perform reel_private.receipt_store(
    v_actor, 'plan_pause', p_plan_id, p_idempotency_key, v_canonical,
    jsonb_build_object('planId', p_plan_id));
  perform reel_private.formation_operation_record(
    'plan_pause', p_plan_id, p_idempotency_key);
  perform reel_private.plan_notify_peer(
    p_plan_id, v_actor, 'plan.paused');
  return jsonb_build_object('data',
    reel_private.plan_dto(p_plan_id, v_actor));
end $$;

-- Q10: exit gate (normal/restricted only).
CREATE OR REPLACE FUNCTION public.plan_close(p_plan_id uuid, p_idempotency_key uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
as $$
declare v_actor uuid;
declare v_team uuid;
declare v_t reel_private.team%rowtype;
declare v_p reel_private.plan%rowtype;
declare v_canonical text;
declare v_replay jsonb;
begin
  if p_plan_id is null or p_idempotency_key is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  v_team := reel_private.plan_team_of(v_actor, p_plan_id);
  v_t := reel_private.plan_lock_team_existing(v_actor, v_team);
  select * into v_p from reel_private.plan
  where id = p_plan_id for update;
  v_canonical := normalize(jsonb_build_array(p_plan_id)::text, NFC);
  v_replay := reel_private.receipt_lookup(
    v_actor, 'plan_close', p_plan_id, p_idempotency_key, v_canonical);
  if v_replay is not null then
    return jsonb_build_object('data',
      reel_private.plan_dto(p_plan_id, v_actor));
  end if;
  if v_p.status = 'closed' then
    raise sqlstate 'PT409' using message = 'INVALID_STATE';
  end if;
  update reel_private.plan set
    status = 'closed',
    publish_requested_by = null,
    published_at = null,
    expires_at = null,
    closed_at = clock_timestamp(),
    revision = revision + 1,
    updated_at = clock_timestamp()
  where id = p_plan_id;
  perform reel_private.plan_version_superseded(
    p_plan_id, v_p.current_version_id, null);
  perform reel_private.receipt_store(
    v_actor, 'plan_close', p_plan_id, p_idempotency_key, v_canonical,
    jsonb_build_object('planId', p_plan_id));
  perform reel_private.formation_operation_record(
    'plan_close', p_plan_id, p_idempotency_key);
  perform reel_private.plan_notify_peer(
    p_plan_id, v_actor, 'plan.closed');
  return jsonb_build_object('data',
    reel_private.plan_dto(p_plan_id, v_actor));
end $$;

-- Q29: invalidated interest cannot be revived.
CREATE OR REPLACE FUNCTION public.meeting_interest_send(p_application_id uuid, p_recipient_slot text, p_idempotency_key uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
as $$
declare v_actor uuid;
declare v_meeting reel_private.meeting%rowtype;
declare v_recipient uuid;
declare v_interest reel_private.meeting_interest%rowtype;
declare v_canonical text;
declare v_replay jsonb;
begin
  if p_application_id is null or p_idempotency_key is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  v_meeting := reel_private.meeting_lock(v_actor, p_application_id);
  v_recipient := reel_private.meeting_opponent_slot_account(
    v_meeting, v_actor, p_recipient_slot);
  perform reel_private.meeting_require_sender(v_actor);
  if reel_private.formation_pair_blocked(
       v_actor, v_recipient) then
    raise sqlstate 'PT409' using message = 'INTEREST_NOT_OPEN';
  end if;
  v_canonical := jsonb_build_array('meeting_interest_send',
    p_recipient_slot)::text;
  v_replay := reel_private.receipt_lookup(
    v_actor, 'meeting_interest_send', p_application_id,
    p_idempotency_key, v_canonical);
  if v_replay is not null then return v_replay; end if;
  if v_meeting.status = 'cancelled' then
    raise sqlstate 'PT409' using message = 'INTEREST_NOT_OPEN';
  end if;
  if not reel_private.meeting_interest_open(
       v_meeting, v_actor, v_recipient, clock_timestamp()) then
    raise sqlstate 'PT409' using message = 'INTEREST_NOT_OPEN';
  end if;
  insert into reel_private.meeting_interest(
      meeting_id, sender_id, recipient_id, status,
      idempotency_key)
    values (v_meeting.id, v_actor, v_recipient, 'sent',
            p_idempotency_key)
    on conflict (meeting_id, sender_id, recipient_id) do update
      set status = 'sent', withdrawn_at = null
      where reel_private.meeting_interest.status <> 'invalidated'
    returning * into v_interest;
  if v_interest.id is null then
    raise sqlstate 'PT409' using message = 'INTEREST_NOT_OPEN';
  end if;
  v_replay := jsonb_build_object('data', jsonb_build_object(
    'interestId', v_interest.id,
    'recipientRef', 'opponent_' || p_recipient_slot,
    'status', v_interest.status,
    'mutual', reel_private.meeting_mutual_interest(
      v_meeting.id, v_actor, v_recipient)));
  perform reel_private.receipt_store(
    v_actor, 'meeting_interest_send', p_application_id,
    p_idempotency_key, v_canonical, v_replay);
  return v_replay;
end $$;

-- Q29: withdrawal terminates the pending after request.
CREATE OR REPLACE FUNCTION public.meeting_interest_withdraw(p_application_id uuid, p_recipient_slot text, p_idempotency_key uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
as $$
declare v_actor uuid;
declare v_meeting reel_private.meeting%rowtype;
declare v_recipient uuid;
declare v_canonical text;
declare v_replay jsonb;
begin
  if p_application_id is null or p_idempotency_key is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  v_meeting := reel_private.meeting_lock(v_actor, p_application_id);
  v_recipient := reel_private.meeting_opponent_slot_account(
    v_meeting, v_actor, p_recipient_slot);
  if reel_private.formation_pair_blocked(
       v_actor, v_recipient) then
    raise sqlstate 'PT409' using message = 'INTEREST_NOT_OPEN';
  end if;
  v_canonical := jsonb_build_array('meeting_interest_withdraw',
    p_recipient_slot)::text;
  v_replay := reel_private.receipt_lookup(
    v_actor, 'meeting_interest_withdraw', p_application_id,
    p_idempotency_key, v_canonical);
  if v_replay is not null then return v_replay; end if;
  update reel_private.meeting_interest
    set status = 'withdrawn',
        withdrawn_at = clock_timestamp()
  where meeting_id = v_meeting.id and sender_id = v_actor
    and recipient_id = v_recipient and status = 'sent';
  -- A pending after request needs mutual interest; losing it in
  -- either direction ends the request. An accepted Friendship is
  -- a separate lifecycle and is never ended here (Q30).
  update reel_private.after_request
    set status = 'withdrawn', decided_at = clock_timestamp()
  where meeting_id = v_meeting.id and status = 'requested'
    and ((requester_id = v_actor and recipient_id = v_recipient)
      or (requester_id = v_recipient
          and recipient_id = v_actor));
  v_replay := jsonb_build_object('data', jsonb_build_object(
    'recipientRef', 'opponent_' || p_recipient_slot,
    'status', 'withdrawn',
    'mutual', reel_private.meeting_mutual_interest(
      v_meeting.id, v_actor, v_recipient)));
  perform reel_private.receipt_store(
    v_actor, 'meeting_interest_withdraw', p_application_id,
    p_idempotency_key, v_canonical, v_replay);
  return v_replay;
end $$;

-- Q30/Q31: accept revalidation + period reset.
CREATE OR REPLACE FUNCTION public.meeting_after_decide(p_application_id uuid, p_after_request_id uuid, p_decision text, p_idempotency_key uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
as $$
declare v_actor uuid;
declare v_meeting reel_private.meeting%rowtype;
declare v_request reel_private.after_request%rowtype;
declare v_friendship reel_private.friendship%rowtype;
declare v_canonical text;
declare v_replay jsonb;
declare v_now timestamptz;
begin
  if p_application_id is null or p_after_request_id is null
     or p_idempotency_key is null or p_decision is null
     or p_decision not in ('accept', 'decline', 'withdraw') then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  v_meeting := reel_private.meeting_lock(v_actor, p_application_id);
  -- The decision clock is read after the Meeting lock so a
  -- request queued before expiry cannot accept after it.
  v_now := clock_timestamp();
  select * into v_request from reel_private.after_request
    where id = p_after_request_id
      and meeting_id = v_meeting.id
    for update;
  if not found
     or (v_request.requester_id <> v_actor
         and v_request.recipient_id <> v_actor)
     or (p_decision = 'withdraw'
         and v_request.requester_id <> v_actor)
     or (p_decision <> 'withdraw'
         and v_request.recipient_id <> v_actor) then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  if p_decision <> 'withdraw' then
    perform reel_private.meeting_require_sender(v_actor);
  end if;
  if reel_private.formation_pair_blocked(
       v_request.requester_id, v_request.recipient_id) then
    raise sqlstate 'PT409' using message = 'INVALID_STATE';
  end if;
  v_canonical := jsonb_build_array('meeting_after_decide',
    p_after_request_id, p_decision)::text;
  v_replay := reel_private.receipt_lookup(
    v_actor, 'meeting_after_decide', p_application_id,
    p_idempotency_key, v_canonical);
  if v_replay is not null then return v_replay; end if;
  if v_request.status <> 'requested' then
    raise sqlstate 'PT409' using message = 'INVALID_STATE';
  end if;
  if v_now > v_request.expires_at then
    update reel_private.after_request
      set status = 'expired', decided_at = v_now
    where id = v_request.id;
    raise sqlstate 'PT409' using message = 'INVALID_STATE';
  end if;
  if p_decision = 'withdraw' then
    update reel_private.after_request
      set status = 'withdrawn', decided_at = v_now
    where id = v_request.id returning * into v_request;
  else
    if p_decision = 'decline' then
      update reel_private.after_request
        set status = 'declined', decided_at = v_now
      where id = v_request.id returning * into v_request;
    else
      -- Accept revalidates eligibility at decision time: mutual
      -- interest must still hold, the Meeting must not be
      -- cancelled, and the requester must still be a normal
      -- account (a restriction after requesting blocks new
      -- formation; the refusal does not reveal the state).
      -- Decline/withdraw stay available regardless.
      if v_meeting.status = 'cancelled'
         or not reel_private.meeting_mutual_interest(
              v_meeting.id, v_request.requester_id,
              v_request.recipient_id)
         or not exists (
              select 1
                from reel_private.user_account u
                join reel_private.account_guard g
                  on g.principal_id = u.id
               where u.id = v_request.requester_id
                 and u.account_state = 'normal'
                 and not g.access_revoked) then
        raise sqlstate 'PT409' using message = 'INVALID_STATE';
      end if;
      update reel_private.after_request
        set status = 'accepted', decided_at = v_now
      where id = v_request.id returning * into v_request;
      insert into reel_private.friendship(
          account_low, account_high, source_meeting_id, status)
        values (
          least(v_request.requester_id, v_request.recipient_id),
          greatest(v_request.requester_id,
                   v_request.recipient_id),
          v_meeting.id, 'active')
        on conflict (account_low, account_high) do update
          set status = 'active', ended_at = null,
              ended_by = null, ended_reason = null,
              current_period_started_at = clock_timestamp()
        returning * into v_friendship;
    end if;
  end if;
  v_replay := jsonb_build_object('data', jsonb_build_object(
    'afterRequestId', v_request.id,
    'status', v_request.status,
    'friendshipId', v_friendship.id));
  perform reel_private.receipt_store(
    v_actor, 'meeting_after_decide', p_application_id,
    p_idempotency_key, v_canonical, v_replay);
  return v_replay;
end $$;

-- Q27 C: consent creation is disabled on the server. The
-- existence-hiding lock and sender gate keep their order; every
-- otherwise-valid call is refused and no row or receipt is
-- written, so retries keep refusing.
CREATE OR REPLACE FUNCTION public.friendship_contact_consent(p_friendship_id uuid, p_idempotency_key uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
as $$
declare v_actor uuid;
declare v_friendship reel_private.friendship%rowtype;
begin
  if p_friendship_id is null or p_idempotency_key is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  v_friendship := reel_private.friendship_lock(
    v_actor, p_friendship_id);
  perform reel_private.meeting_require_sender(v_actor);
  -- Q27 C: contact exchange consent can no longer be created.
  raise sqlstate 'PT409' using message = 'INVALID_STATE';
end $$;

-- Q27 C: consent state is no longer projected.
CREATE OR REPLACE FUNCTION reel_private.friendship_dto(p_friendship reel_private.friendship, p_actor uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
as $$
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
    'createdAt', p_friendship.current_period_started_at,
    'endedAt', p_friendship.ended_at,
    'contactExchange', jsonb_build_object(
      'myConsent', false, 'mutualConsent', false),
    'lastMessage', case when v_last.id is null then null
      else jsonb_build_object(
        'messageId', v_last.id,
        'senderRef', case when v_last.sender_id = p_actor
                          then 'me' else 'friend' end,
        'body', v_last.body,
        'status', v_last.status,
        'createdAt', v_last.created_at) end);
end $$;

CREATE OR REPLACE FUNCTION public.friendship_chat_list(p_friendship_id uuid, p_limit integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
as $$
declare v_actor uuid;
declare v_friendship reel_private.friendship%rowtype;
declare v_rows jsonb;
begin
  if p_friendship_id is null or p_limit is null
     or p_limit < 1 or p_limit > 200 then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  v_friendship := reel_private.friendship_lock(
    v_actor, p_friendship_id);
  if reel_private.formation_pair_blocked(
       v_friendship.account_low, v_friendship.account_high) then
    return jsonb_build_object('data', jsonb_build_object(
      'messages', '[]'::jsonb, 'status', v_friendship.status));
  end if;
  select coalesce(jsonb_agg(row order by created_at, id),
                  '[]'::jsonb)
    into v_rows
  from (
    select m.created_at, m.id, jsonb_build_object(
        'messageId', m.id,
        'senderRef', case when m.sender_id = v_actor
                          then 'me' else 'friend' end,
        'body', m.body, 'status', m.status,
        'createdAt', m.created_at) as row
    from reel_private.direct_chat_message m
    where m.friendship_id = v_friendship.id
    order by m.created_at desc, m.id desc
    limit p_limit) s;
  return jsonb_build_object('data', jsonb_build_object(
    'messages', v_rows, 'status', v_friendship.status,
    'contactExchange', jsonb_build_object(
      'myConsent', false, 'mutualConsent', false)));
end $$;

-- Q31: chat send refuses past the inactivity deadline.
CREATE OR REPLACE FUNCTION public.friendship_chat_send(p_friendship_id uuid, p_body text, p_idempotency_key uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
as $$
declare v_actor uuid;
declare v_friendship reel_private.friendship%rowtype;
declare v_message reel_private.direct_chat_message%rowtype;
declare v_canonical text;
declare v_replay jsonb;
begin
  if p_friendship_id is null or p_idempotency_key is null
     or not reel_private.meeting_body_valid(p_body) then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  v_friendship := reel_private.friendship_lock(
    v_actor, p_friendship_id);
  perform reel_private.meeting_require_sender(v_actor);
  if v_friendship.status <> 'active'
     or reel_private.formation_pair_blocked(
          v_friendship.account_low,
          v_friendship.account_high)
     or reel_private.friendship_inactivity_deadline(v_friendship)
          <= clock_timestamp() then
    raise sqlstate 'PT409' using message = 'CHAT_NOT_OPEN';
  end if;
  v_canonical := jsonb_build_array('friendship_chat_send',
    encode(extensions.digest(convert_to(
      p_body || p_idempotency_key::text, 'UTF8'), 'sha256'),
      'hex'))::text;
  v_replay := reel_private.receipt_lookup(
    v_actor, 'friendship_chat_send', p_friendship_id,
    p_idempotency_key, v_canonical);
  if v_replay is not null then return v_replay; end if;
  insert into reel_private.direct_chat_message(
      friendship_id, sender_id, body, status, idempotency_key)
    values (v_friendship.id, v_actor, p_body, 'sent',
            p_idempotency_key)
    returning * into v_message;
  v_replay := jsonb_build_object('data', jsonb_build_object(
    'message', jsonb_build_object(
      'messageId', v_message.id, 'senderRef', 'me',
      'body', v_message.body, 'status', v_message.status,
      'createdAt', v_message.created_at)));
  perform reel_private.receipt_store(
    v_actor, 'friendship_chat_send', p_friendship_id,
    p_idempotency_key, v_canonical, v_replay);
  return v_replay;
end $$;

CREATE OR REPLACE FUNCTION public.friendship_end(p_friendship_id uuid, p_idempotency_key uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
as $$
declare v_actor uuid;
declare v_friendship reel_private.friendship%rowtype;
declare v_canonical text;
declare v_replay jsonb;
begin
  if p_friendship_id is null or p_idempotency_key is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  v_friendship := reel_private.friendship_lock(
    v_actor, p_friendship_id);
  v_canonical := jsonb_build_array('friendship_end')::text;
  v_replay := reel_private.receipt_lookup(
    v_actor, 'friendship_end', p_friendship_id,
    p_idempotency_key, v_canonical);
  if v_replay is not null then return v_replay; end if;
  if v_friendship.status = 'active' then
    update reel_private.friendship
      set status = 'ended', ended_at = clock_timestamp(),
          ended_by = v_actor, ended_reason = 'manual'
    where id = v_friendship.id
    returning * into v_friendship;
    delete from reel_private.contact_exchange_consent
    where friendship_id = v_friendship.id;
  end if;
  v_replay := jsonb_build_object('data', jsonb_build_object(
    'friendshipId', v_friendship.id,
    'status', v_friendship.status));
  perform reel_private.receipt_store(
    v_actor, 'friendship_end', p_friendship_id,
    p_idempotency_key, v_canonical, v_replay);
  return v_replay;
end $$;

CREATE OR REPLACE FUNCTION reel_private.relationship_block_cascade(p_actor uuid, p_target uuid)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO ''
as $$
begin
  update reel_private.friendship
    set status = 'ended', ended_at = clock_timestamp(),
        ended_by = p_actor, ended_reason = 'blocked'
  where account_low = least(p_actor, p_target)
    and account_high = greatest(p_actor, p_target)
    and status = 'active';
  delete from reel_private.contact_exchange_consent c
  using reel_private.friendship f
  where c.friendship_id = f.id
    and f.account_low = least(p_actor, p_target)
    and f.account_high = greatest(p_actor, p_target);
end $$;

-- OD-A12 shared core: inserting a block row ends the pair's
-- Friendship and deletes its contact-consent rows, whichever
-- entry point created the block (safety_block, friendship_block,
-- meeting_block_counterpart, or a future surface). Callers hold
-- the pair guards before inserting, so the Friendship row lock
-- taken here keeps the guards -> Friendship order chat send uses.
-- The explicit cascade calls in relationship_block_apply and the
-- replay heals stay as idempotent no-ops on top of this.
create function reel_private.formation_block_relationship_cascade()
returns trigger language plpgsql set search_path = '' as $$
begin
  perform reel_private.relationship_block_cascade(
    new.blocker, new.blocked);
  return new;
end $$;

drop trigger if exists formation_block_relationship_cascade
  on reel_private.formation_block;
create trigger formation_block_relationship_cascade
after insert on reel_private.formation_block
for each row execute function
  reel_private.formation_block_relationship_cascade();

-- OD-A12 backfill: pairs blocked before .047 through safety_block
-- can still hold an active Friendship (and consent rows) behind
-- the pair-block gates. End them now so unblocking later cannot
-- revive the relationship or its chat.
update reel_private.friendship f
set status = 'ended', ended_at = clock_timestamp(),
    ended_by = (
      select b.blocker from reel_private.formation_block b
      where least(b.blocker, b.blocked) = f.account_low
        and greatest(b.blocker, b.blocked) = f.account_high
      order by b.blocker limit 1),
    ended_reason = 'blocked'
where f.status = 'active'
  and exists (
    select 1 from reel_private.formation_block b
    where least(b.blocker, b.blocked) = f.account_low
      and greatest(b.blocker, b.blocked) = f.account_high);
delete from reel_private.contact_exchange_consent c
using reel_private.friendship f
where c.friendship_id = f.id
  and exists (
    select 1 from reel_private.formation_block b
    where least(b.blocker, b.blocked) = f.account_low
      and greatest(b.blocker, b.blocked) = f.account_high);

-- Q31/Q40 expiry RPC. Same contract shape as
-- account_restriction_expire_due (.042): service role only,
-- p_limit 1..500, exactly-once under concurrent ticks, idempotent
-- re-runs, {data:{expired:n}}.
create function public.friendship_expire_due(p_limit integer)
returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare
  v_id uuid;
  v_low uuid;
  v_high uuid;
  x reel_private.friendship;
  v_expired integer := 0;
begin
  if p_limit is null or p_limit < 1 or p_limit > 500 then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  for v_id in
    -- Pair order matches the sorted guard locking of user paths.
    -- Candidates are due rows only (deadline in the WHERE), so
    -- active-but-recently-messaged rows cannot starve the limit
    -- slots; the period-start prefilter bounds the scan.
    select f.id from reel_private.friendship f
     where f.status = 'active'
       and f.current_period_started_at
             <= clock_timestamp() - interval '90 days'
       and reel_private.friendship_inactivity_deadline(f)
             <= clock_timestamp()
     order by f.account_low, f.account_high, f.id
     limit p_limit
  loop
    select account_low, account_high into v_low, v_high
      from reel_private.friendship where id = v_id;
    if not found then
      continue;
    end if;
    perform reel_private.formation_lock_guards(
      array[v_low, v_high], true);
    select * into x from reel_private.friendship
      where id = v_id for update skip locked;
    if not found or x.status <> 'active'
       or reel_private.friendship_inactivity_deadline(x)
            > clock_timestamp() then
      continue;
    end if;
    update reel_private.friendship
       set status = 'ended', ended_at = clock_timestamp(),
           ended_by = null, ended_reason = 'inactivity'
     where id = v_id;
    delete from reel_private.contact_exchange_consent
    where friendship_id = v_id;
    v_expired := v_expired + 1;
  end loop;
  return jsonb_build_object('data',
    jsonb_build_object('expired', v_expired));
end;
$$;


CREATE OR REPLACE FUNCTION reel_private.worker_stages_valid(p_stages jsonb)
 RETURNS boolean
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO ''
as $$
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
                       'backlog', 'account_restriction_expiry',
                       'friendship_expiry')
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

-- Q31 backlog area (waiting = active before the
-- 90-day deadline, overdue = past it and not yet expired).
create or replace function reel_private.worker_backlog_areas()
returns jsonb language plpgsql stable security definer
set search_path = '' as $$
declare
  v_now timestamptz := clock_timestamp();
  v_areas jsonb;
begin
  select jsonb_build_object(
    'reservation', (
      select jsonb_build_object(
        'waiting', count(*) filter (where not due),
        'overdue', count(*) filter (where due),
        'oldestWaitingAgeSeconds', floor(extract(epoch from
          v_now - min(entered_at) filter (where not due)))::bigint,
        'oldestOverdueAgeSeconds', floor(extract(epoch from
          v_now - min(due_at) filter (where due)))::bigint)
      from (
        select
          case
            when a.status in ('applied', 'consenting', 'reconsent_required')
              then v_now > a.consent_deadline
            else v_now > reel_private.reservation_wait_cap(a)
          end as due,
          case
            when a.status in ('applied', 'consenting', 'reconsent_required')
              then a.consent_deadline
            else reel_private.reservation_wait_cap(a)
          end as due_at,
          case when a.status = 'consent_complete'
            then a.consent_complete_at else a.created_at end as entered_at
        from reel_private.application a
        where a.status in ('applied', 'consenting', 'reconsent_required',
                           'consent_complete')
      ) reservation_area),
    'payment', (
      select jsonb_build_object(
        'waiting', count(*) filter (where payment_deadline >= v_now),
        'overdue', count(*) filter (where payment_deadline < v_now),
        'oldestWaitingAgeSeconds', floor(extract(epoch from
          v_now - min(acquired_at) filter (
            where payment_deadline >= v_now)))::bigint,
        'oldestOverdueAgeSeconds', floor(extract(epoch from
          v_now - min(payment_deadline) filter (
            where payment_deadline < v_now)))::bigint,
        'dueObligationsOverdue', (
          select count(*) from reel_private.payment_obligation o
          where o.status = 'due' and o.payment_deadline < v_now))
      from reel_private.application_reservation r
      where r.status = 'tentative'
        and (exists (select 1 from reel_private.application a
              where a.id = r.application_id
                and a.status = 'payment_pending')
          or exists (select 1 from reel_private.reunion_proposal rp
              where rp.id = r.reunion_proposal_id
                and rp.status = 'payment_pending'))),
    'meeting', jsonb_build_object(
      'waiting', null,
      'overdue', (select count(*) from reel_private.meeting
        where application_id is not null and status = 'confirmed'
          and ends_at <= v_now),
      'oldestWaitingAgeSeconds', null,
      'oldestOverdueAgeSeconds', (select floor(extract(epoch from
          v_now - min(ends_at)))::bigint
        from reel_private.meeting
        where application_id is not null and status = 'confirmed'
          and ends_at <= v_now),
      'reunionMeetingsOverdue', (select count(*)
        from reel_private.meeting
        where reunion_proposal_id is not null and status = 'confirmed'
          and ends_at <= v_now),
      'afterRequestsOverdue', (select count(*)
        from reel_private.after_request
        where status = 'requested' and expires_at < v_now),
      'chatPurgeOverdue', (select count(*)
        from reel_private.meeting_chat_message m
        join reel_private.meeting mt on mt.id = m.meeting_id
        where m.status in ('sent', 'deleted')
          and mt.chat_closes_at + interval '90 days' <= v_now
          and not exists (select 1 from reel_private.safety_report r
            where r.context_kind = 'chat_message'
              and r.context_ref_id = m.id
              and r.state in ('submitted', 'under_review')))),
    'groupRetention', (
      select jsonb_build_object(
        'waiting', count(*) filter (where not due),
        'overdue', count(*) filter (where due),
        'oldestWaitingAgeSeconds', floor(extract(epoch from
          v_now - min(created_at) filter (where not due)))::bigint,
        'oldestOverdueAgeSeconds', floor(extract(epoch from
          v_now - min(due_at) filter (where due)))::bigint,
        -- Composite .033 due set (blocked pairs, departed or revoked
        -- members, reunion-driven work) has no single deadline, so
        -- it is reported as a total beside the decomposed counts.
        'dueTotal', (select count(*)
          from reel_private.group_work_due(v_now)))
      from (
        select g.created_at,
          case
            when g.status = 'retention_voting'
              then g.retention_deadline < v_now
            else mt.ends_at <= v_now or mt.status = 'cancelled'
          end as due,
          case when g.status = 'retention_voting'
            then g.retention_deadline else mt.ends_at end as due_at
        from reel_private.meeting_group g
        join reel_private.meeting mt on mt.id = g.retention_meeting_id
        where g.status = 'retention_voting'
           or (g.status in ('formed', 'retained')
               and (mt.status = 'cancelled' or (mt.ends_at <= v_now
                 and not exists (
                   select 1 from reel_private.group_retention_vote v
                   where v.group_id = g.id and v.meeting_id = mt.id))))
      ) group_area),
    'reunion', (
      select jsonb_build_object(
        'waiting', count(*) filter (where not due),
        'overdue', count(*) filter (where due),
        'oldestWaitingAgeSeconds', floor(extract(epoch from
          v_now - min(created_at) filter (where not due)))::bigint,
        'oldestOverdueAgeSeconds', floor(extract(epoch from
          v_now - min(due_at) filter (where due)))::bigint)
      from (
        select rp.created_at,
          v_now > case rp.status
            when 'consent_complete' then least(
              rp.consent_completed_at + interval '24 hours',
              rp.starts_at - interval '15 minutes')
            when 'payment_pending' then r.payment_deadline
            else rp.consent_deadline end as due,
          case rp.status
            when 'consent_complete' then least(
              rp.consent_completed_at + interval '24 hours',
              rp.starts_at - interval '15 minutes')
            when 'payment_pending' then r.payment_deadline
            else rp.consent_deadline end as due_at
        from reel_private.reunion_proposal rp
        left join reel_private.application_reservation r
          on r.id = rp.reservation_id
        where rp.status in ('proposed', 'consenting',
                            'consent_complete', 'payment_pending')
      ) reunion_area),
    'refund', jsonb_build_object(
      'waiting', (select count(*) from reel_private.payment_refund
        where status = 'requested'
           or (status = 'processing' and claimed_until > v_now)),
      'overdue', (select count(*) from reel_private.payment_refund
        where status = 'processing' and claimed_until <= v_now),
      'oldestWaitingAgeSeconds', (select floor(extract(epoch from
          v_now - min(created_at)))::bigint
        from reel_private.payment_refund
        where status = 'requested'
           or (status = 'processing' and claimed_until > v_now)),
      'oldestOverdueAgeSeconds', (select floor(extract(epoch from
          v_now - min(claimed_until)))::bigint
        from reel_private.payment_refund
        where status = 'processing' and claimed_until <= v_now),
      'unknown', (select count(*) from reel_private.payment_refund
        where status = 'unknown'),
      'unknownOldestAgeSeconds', (select floor(extract(epoch from
          v_now - min(updated_at)))::bigint
        from reel_private.payment_refund where status = 'unknown'),
      'permanentFailed', (select count(*)
        from reel_private.payment_refund r
        join reel_private.provider_payment p
          on p.id = r.provider_payment_id
        where r.status = 'failed'
          and r.failure_code in ('account_closed', 'permanent_failure')
          and p.status = 'refund_pending'
          and not exists (select 1 from reel_private.payment_refund newer
            where newer.provider_payment_id = p.id
              and newer.status <> 'failed')),
      'permanentFailedOldestAgeSeconds', (select floor(extract(
          epoch from v_now - min(r.updated_at)))::bigint
        from reel_private.payment_refund r
        join reel_private.provider_payment p
          on p.id = r.provider_payment_id
        where r.status = 'failed'
          and r.failure_code in ('account_closed', 'permanent_failure')
          and p.status = 'refund_pending'
          and not exists (select 1 from reel_private.payment_refund newer
            where newer.provider_payment_id = p.id
              and newer.status <> 'failed'))),
    'reconciliation', jsonb_build_object(
      'waiting', (select count(*) from reel_private.reconciliation_case
        where status = 'open'),
      'overdue', null,
      'oldestWaitingAgeSeconds', (select floor(extract(epoch from
          v_now - min(created_at)))::bigint
        from reel_private.reconciliation_case where status = 'open'),
      'oldestOverdueAgeSeconds', null,
      'byKind', coalesce((select jsonb_object_agg(kind, cases)
        from (select kind, count(*) as cases
              from reel_private.reconciliation_case
              where status = 'open' group by kind) kinds), '{}'::jsonb)),
    'settlementReview', jsonb_build_object(
      'waiting', (select count(*) from reel_private.settlement_case
        where status = 'held_external_review'
          and (review_deadline_at is null or review_deadline_at >= v_now)),
      'overdue', (select count(*) from reel_private.settlement_case
        where status = 'held_external_review'
          and review_deadline_at < v_now),
      'oldestWaitingAgeSeconds', (select floor(extract(epoch from
          v_now - min(created_at)))::bigint
        from reel_private.settlement_case
        where status = 'held_external_review'
          and (review_deadline_at is null or review_deadline_at >= v_now)),
      'oldestOverdueAgeSeconds', (select floor(extract(epoch from
          v_now - min(review_deadline_at)))::bigint
        from reel_private.settlement_case
        where status = 'held_external_review'
          and review_deadline_at < v_now),
      'overdueUnacknowledged', (select count(*)
        from reel_private.settlement_case
        where status = 'held_external_review'
          and review_deadline_at < v_now
          and overdue_acknowledged_at is null),
      'closedOverdueUnacknowledged', (select count(*)
        from reel_private.settlement_case c
        where c.status = 'closed'
          and c.review_deadline_at is not null
          and c.review_deadline_at < v_now
          and c.overdue_acknowledged_at is null
          and exists (select 1 from reel_private.reconciliation_case r
            where r.dedupe_key = 'settlement-review-overdue:' || c.id::text
              and r.status = 'open'))),
    'reportReview', jsonb_build_object(
      'waiting', (select count(*) from reel_private.safety_report
        where state in ('submitted', 'under_review')),
      'overdue', null,
      'oldestWaitingAgeSeconds', (select floor(extract(epoch from
          v_now - min(created_at)))::bigint
        from reel_private.safety_report
        where state in ('submitted', 'under_review')),
      'oldestOverdueAgeSeconds', null,
      'submitted', (select count(*) from reel_private.safety_report
        where state = 'submitted'),
      'underReview', (select count(*) from reel_private.safety_report
        where state = 'under_review')),
    'providerEvents', jsonb_build_object(
      'waiting', (select count(*) from reel_private.provider_event_inbox
        where status = 'received'),
      'overdue', null,
      'oldestWaitingAgeSeconds', (select floor(extract(epoch from
          v_now - min(received_at)))::bigint
        from reel_private.provider_event_inbox where status = 'received'),
      'oldestOverdueAgeSeconds', null),
    'accountRestrictionExpiry', (
      select jsonb_build_object(
        'available', true,
        'waiting', count(*) filter (where expires_at > v_now),
        'overdue', count(*) filter (where expires_at <= v_now),
        'oldestWaitingAgeSeconds', floor(extract(epoch from
          v_now - min(restricted_at) filter (
            where expires_at > v_now)))::bigint,
        'oldestOverdueAgeSeconds', floor(extract(epoch from
          v_now - min(expires_at) filter (
            where expires_at <= v_now)))::bigint)
      from reel_private.account_restriction
      where state = 'active' and expires_at is not null),
    'friendshipExpiry', (
      select jsonb_build_object(
        'available', true,
        'waiting', count(*) filter (where deadline > v_now),
        'overdue', count(*) filter (where deadline <= v_now),
        'oldestWaitingAgeSeconds', floor(extract(epoch from
          v_now - min(deadline - interval '90 days') filter (
            where deadline > v_now)))::bigint,
        'oldestOverdueAgeSeconds', floor(extract(epoch from
          v_now - min(deadline) filter (
            where deadline <= v_now)))::bigint)
      from (
        select reel_private.friendship_inactivity_deadline(f)
                 as deadline
        from reel_private.friendship f
        where f.status = 'active'
      ) friendship_area)
  ) into v_areas;
  return v_areas;
end $$;

revoke execute on all functions in schema reel_private
  from public, anon, authenticated, service_role;
revoke execute on function
  public.plan_pause(uuid, uuid),
  public.plan_close(uuid, uuid),
  public.meeting_interest_send(uuid, text, uuid),
  public.meeting_interest_withdraw(uuid, text, uuid),
  public.meeting_after_decide(uuid, uuid, text, uuid),
  public.friendship_chat_send(uuid, text, uuid),
  public.friendship_contact_consent(uuid, uuid),
  public.friendship_chat_list(uuid, integer),
  public.friendship_end(uuid, uuid),
  public.friendship_expire_due(integer)
  from public, anon, authenticated, service_role;
grant execute on function
  public.plan_pause(uuid, uuid),
  public.plan_close(uuid, uuid),
  public.meeting_interest_send(uuid, text, uuid),
  public.meeting_interest_withdraw(uuid, text, uuid),
  public.meeting_after_decide(uuid, uuid, text, uuid),
  public.friendship_chat_send(uuid, text, uuid),
  public.friendship_contact_consent(uuid, uuid),
  public.friendship_chat_list(uuid, integer),
  public.friendship_end(uuid, uuid)
  to authenticated;
grant execute on function public.friendship_expire_due(integer)
  to service_role;
notify pgrst, 'reload schema';

