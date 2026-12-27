-- Sprint 3 receipt-replay reauthorization (forward-only,
-- .001~.029 unmodified). Migration order: .026 (main,
-- payment/worker hardening) -> .027 (relationship query) ->
-- .028 (group/reunion) -> .029 (media/inbox) -> .030 here.
-- This file only redefines .025 relationship mutations, so
-- it also applies cleanly on a tree that has .025+.027
-- without .028/.029 yet (the #134 branch); the stack
-- integration re-verifies the full chain.
--
-- Defect: the .025 relationship mutations returned the
-- stored idempotency receipt before re-checking current
-- authorization. A mutation that succeeded, followed by a
-- counterpart block / account restriction / Friendship
-- termination, followed by a same-key retry returned the
-- past success DTO (mutual-interest flag, afterRequestId,
-- friendshipId, mutual contact-consent state, message
-- body) even though a new key in that state is rejected
-- and the pair is existence-hidden from every read.
--
-- Fix, mirroring the .026 meeting-surface pattern: current
-- authorization (meeting_require_sender for affirmative
-- mutations, pair-blocked, Friendship active, decision
-- role) is checked BEFORE receipt_lookup, with exactly the
-- error a new key gets in that state. Time-window and
-- settled-state checks stay after the lookup, so a retry
-- that is still authorized returns the stored receipt with
-- no duplicate side effects, and the receipt row is never
-- deleted: unblocking / lifting a restriction restores
-- replay of the original outcome. Lock order is unchanged
-- (meeting_lock / friendship_lock first, receipt advisory
-- lock inside receipt_lookup); idempotency scope and
-- canonical payloads are unchanged.
--
-- Deliberately unchanged (audited, no counterpart DTO):
-- friendship_end and meeting_report are safety exits whose
-- receipts carry only the actor-supplied id / own report
-- projection, and they must stay available while blocked
-- or restricted; .027 friendship_block /
-- meeting_block_counterpart replay already recomputes
-- current blocked/status and never re-blocks. Interest
-- withdraw and After withdraw are retractions: they gain
-- the pair-blocked gate but no sender gate, so a restricted
-- account can still retract. friendship_contact_consent
-- gains the sender gate its affirmative peers already had.

create or replace function public.meeting_interest_send(
  p_application_id uuid, p_recipient_slot text,
  p_idempotency_key uuid
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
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
    returning * into v_interest;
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

create or replace function public.meeting_interest_withdraw(
  p_application_id uuid, p_recipient_slot text,
  p_idempotency_key uuid
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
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

create or replace function public.meeting_after_request(
  p_application_id uuid, p_recipient_slot text,
  p_idempotency_key uuid
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_meeting reel_private.meeting%rowtype;
declare v_recipient uuid;
declare v_request reel_private.after_request%rowtype;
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
    raise sqlstate 'PT409' using message = 'AFTER_NOT_ELIGIBLE';
  end if;
  v_canonical := jsonb_build_array('meeting_after_request',
    p_recipient_slot)::text;
  v_replay := reel_private.receipt_lookup(
    v_actor, 'meeting_after_request', p_application_id,
    p_idempotency_key, v_canonical);
  if v_replay is not null then return v_replay; end if;
  if v_meeting.status = 'cancelled'
     or clock_timestamp() > v_meeting.ends_at
                              + interval '7 days'
     or not reel_private.meeting_mutual_interest(
          v_meeting.id, v_actor, v_recipient) then
    raise sqlstate 'PT409' using message = 'AFTER_NOT_ELIGIBLE';
  end if;
  select * into v_request from reel_private.after_request
    where meeting_id = v_meeting.id
      and ((requester_id = v_actor
            and recipient_id = v_recipient)
        or (requester_id = v_recipient
            and recipient_id = v_actor))
    for update;
  if found then
    -- One request per pair per meeting; a declined/expired
    -- request is not re-openable from the same meeting
    -- (P0-B 06 section 4.1 default), an accepted one is
    -- already a friendship.
    raise sqlstate 'PT409' using message = 'AFTER_NOT_ELIGIBLE';
  end if;
  insert into reel_private.after_request(
      meeting_id, requester_id, recipient_id, status,
      idempotency_key, expires_at)
    values (v_meeting.id, v_actor, v_recipient, 'requested',
            p_idempotency_key,
            v_meeting.ends_at + interval '7 days')
    returning * into v_request;
  v_replay := jsonb_build_object('data', jsonb_build_object(
    'afterRequestId', v_request.id,
    'recipientRef', 'opponent_' || p_recipient_slot,
    'status', v_request.status,
    'expiresAt', v_request.expires_at));
  perform reel_private.receipt_store(
    v_actor, 'meeting_after_request', p_application_id,
    p_idempotency_key, v_canonical, v_replay);
  return v_replay;
end $$;

create or replace function public.meeting_after_decide(
  p_application_id uuid, p_after_request_id uuid,
  p_decision text, p_idempotency_key uuid
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_meeting reel_private.meeting%rowtype;
declare v_request reel_private.after_request%rowtype;
declare v_friendship reel_private.friendship%rowtype;
declare v_canonical text;
declare v_replay jsonb;
declare v_now timestamptz := clock_timestamp();
begin
  if p_application_id is null or p_after_request_id is null
     or p_idempotency_key is null or p_decision is null
     or p_decision not in ('accept', 'decline', 'withdraw') then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  v_meeting := reel_private.meeting_lock(v_actor, p_application_id);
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
              ended_by = null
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

create or replace function public.friendship_chat_send(
  p_friendship_id uuid, p_body text, p_idempotency_key uuid
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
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
          v_friendship.account_high) then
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

create or replace function public.friendship_contact_consent(
  p_friendship_id uuid, p_idempotency_key uuid
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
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
  perform reel_private.meeting_require_sender(v_actor);
  if v_friendship.status <> 'active'
     or reel_private.formation_pair_blocked(
          v_friendship.account_low,
          v_friendship.account_high) then
    raise sqlstate 'PT409' using message = 'INVALID_STATE';
  end if;
  v_canonical := jsonb_build_array(
    'friendship_contact_consent')::text;
  v_replay := reel_private.receipt_lookup(
    v_actor, 'friendship_contact_consent', p_friendship_id,
    p_idempotency_key, v_canonical);
  if v_replay is not null then return v_replay; end if;
  insert into reel_private.contact_exchange_consent(
      friendship_id, account_id)
    values (v_friendship.id, v_actor)
    on conflict (friendship_id, account_id) do nothing;
  v_replay := jsonb_build_object('data', jsonb_build_object(
    'friendshipId', v_friendship.id, 'myConsent', true,
    'mutualConsent', (
      select count(*) >= 2
      from reel_private.contact_exchange_consent c
      where c.friendship_id = v_friendship.id)));
  perform reel_private.receipt_store(
    v_actor, 'friendship_contact_consent', p_friendship_id,
    p_idempotency_key, v_canonical, v_replay);
  return v_replay;
end $$;

-- Grants unchanged from .025; restated so this slice's
-- posture is explicit (create or replace keeps ACLs).
revoke execute on function
  public.meeting_interest_send(uuid, text, uuid),
  public.meeting_interest_withdraw(uuid, text, uuid),
  public.meeting_after_request(uuid, text, uuid),
  public.meeting_after_decide(uuid, uuid, text, uuid),
  public.friendship_chat_send(uuid, text, uuid),
  public.friendship_contact_consent(uuid, uuid)
  from public, anon, service_role;
grant execute on function
  public.meeting_interest_send(uuid, text, uuid),
  public.meeting_interest_withdraw(uuid, text, uuid),
  public.meeting_after_request(uuid, text, uuid),
  public.meeting_after_decide(uuid, uuid, text, uuid),
  public.friendship_chat_send(uuid, text, uuid),
  public.friendship_contact_consent(uuid, uuid)
  to authenticated;
