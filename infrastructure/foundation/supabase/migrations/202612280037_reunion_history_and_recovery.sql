-- Keep the .036 lock order and the original stored Inbox kinds.
-- Authorize using the stored event before projecting its navigation target.
create or replace function public.reunion_list(p_group_id uuid)
returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_group reel_private.meeting_group%rowtype;
declare v_rows jsonb;
begin
  if p_group_id is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  v_group := reel_private.group_lock(v_actor, p_group_id);
  select coalesce(jsonb_agg(
      reel_private.reunion_dto(p, v_actor)
      order by p.created_at, p.id), '[]'::jsonb)
    into v_rows
  from reel_private.reunion_proposal p
  where p.group_id = p_group_id
    and (p.meeting_id is null or exists (
      select 1 from reel_private.meeting m
      join reel_private.meeting_participant mp on mp.meeting_id = m.id
      where m.id = p.meeting_id and m.reunion_proposal_id = p.id
        and mp.account_id = v_actor));
  return jsonb_build_object('data',
    jsonb_build_object('proposals', v_rows));
end $$;

create or replace function reel_private.reunion_lock(
  p_actor uuid, p_proposal_id uuid,
  out o_group reel_private.meeting_group,
  out o_proposal reel_private.reunion_proposal
) language plpgsql volatile set search_path = '' as $$
declare v_group_id uuid;
begin
  select group_id into v_group_id
  from reel_private.reunion_proposal where id = p_proposal_id;
  if not found then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  o_group := reel_private.group_lock(p_actor, v_group_id);
  select * into o_proposal from reel_private.reunion_proposal
    where id = p_proposal_id for update;
  -- The member row is retained for history. Once a meeting exists,
  -- its participant snapshot governs access, including after departure.
  if o_proposal.meeting_id is not null and not exists (
    select 1 from reel_private.meeting m
    join reel_private.meeting_participant mp on mp.meeting_id = m.id
    where m.id = o_proposal.meeting_id and m.reunion_proposal_id = o_proposal.id
      and mp.account_id = p_actor
  ) then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
end $$;

create or replace function public.reunion_payment_intent_create(
  p_proposal_id uuid, p_idempotency_key uuid
) returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_actor uuid;
declare v_locked record;
declare v_replay jsonb;
begin
  if p_proposal_id is null or p_idempotency_key is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  select * into v_locked from reel_private.reunion_lock(v_actor, p_proposal_id);
  perform reel_private.meeting_require_sender(v_actor);
  if (v_locked.o_proposal).waiver_requested then
    raise sqlstate 'PT409' using message = 'INVALID_STATE';
  end if;
  -- An ended group cannot initiate another payment. The original
  -- participant may recover only their committed, exact request.
  if (v_locked.o_group).status = 'dissolved' then
    if (v_locked.o_proposal).meeting_id is not null then
      v_replay := reel_private.receipt_lookup(
        v_actor, 'reunion_payment_intent_create', p_proposal_id, p_idempotency_key,
        jsonb_build_object('action', 'reunion_payment_intent_create',
                           'proposalId', p_proposal_id)::text);
      if v_replay is not null and exists (
        select 1 from reel_private.payment_intent i
        join reel_private.payment_obligation o on o.id = i.obligation_id
        where i.account_id = v_actor and o.account_id = v_actor
          and o.reunion_proposal_id = p_proposal_id
          and o.application_reservation_id = (v_locked.o_proposal).reservation_id
          and i.idempotency_key = p_idempotency_key
          and i.id = (v_replay #>> '{data,intentId}')::uuid
          and o.id = (v_replay #>> '{data,obligationId}')::uuid
      ) then
        return v_replay;
      end if;
    end if;
    raise sqlstate 'PT409' using message = 'INVALID_STATE';
  end if;
  return reel_private.payment_intent_start(v_actor, null, p_proposal_id,
    (v_locked.o_proposal).status, p_idempotency_key);
end $$;

create or replace function public.formation_inbox_list(
  p_limit integer default 100
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_epoch bigint;
declare v_limit integer := least(greatest(coalesce(p_limit, 100), 1), 100);
declare v_events jsonb;
begin
  v_actor := reel_private.formation_actor_account();
  perform reel_private.formation_lock_guards(array[v_actor], false);
  perform reel_private.formation_require_formation(v_actor);
  select epoch into v_epoch from reel_private.account_guard
  where principal_id = v_actor;
  select coalesce(jsonb_agg(jsonb_build_object(
      'eventId', i.event_id,
      'eventType', o.event_type,
      'destinationKind', case
        when i.destination_kind in ('payment', 'settlement') and exists (
          select 1 from reel_private.payment_obligation ob
          join reel_private.application_reservation r on r.id = ob.application_reservation_id
          where ob.account_id = v_actor and ob.reunion_proposal_id = i.destination_id
            and r.reunion_proposal_id = ob.reunion_proposal_id
        ) then 'reunion'
        when i.destination_kind in ('question', 'venue') and exists (
          select 1 from reel_private.meeting m
          join reel_private.meeting_participant mp on mp.meeting_id = m.id
          where m.reunion_proposal_id = i.destination_id and mp.account_id = v_actor
        ) then 'reunion'
        else i.destination_kind
      end,
      'destinationId', i.destination_id,
      'createdAt', i.created_at,
      'readAt', i.read_at)
    order by i.created_at desc, i.event_id), '[]'::jsonb)
  into v_events
  from (
    select i.*
    from reel_private.local_inbox i
    where i.recipient = v_actor and i.recipient_epoch = v_epoch
      and i.revoked_at is null
      and reel_private.formation_inbox_relation(
        v_actor, i.destination_kind, i.destination_id, i.event_id)
    order by i.created_at desc, i.event_id
    limit v_limit
  ) i
  join reel_private.outbox o on o.id = i.event_id;
  return jsonb_build_object('data', jsonb_build_object('events', v_events));
end $$;
