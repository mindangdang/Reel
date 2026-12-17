-- V17.3 Workstream C1: persistent push delivery lifecycle.
-- Per-recipient/device delivery rows with Expo ticket + receipt tracking,
-- bounded retries with backoff, invalid-token cleanup, queue lease/recovery,
-- duplicate suppression (unique job+token), expiration, and metrics.
-- Semantics are at-least-once; no exactly-once claim is made anywhere.

alter table public.device_tokens
  add column platform text check(platform in ('ios','android')),
  add column app_version text,
  add column last_seen_at timestamptz,
  add column invalidated_at timestamptz;

-- Message-preview opt-in for communication notifications. Default off: the
-- lock screen shows the sender, not the message text.
create table app_private.push_preferences (
  person uuid primary key references public.private_user_data on delete cascade,
  preview_enabled boolean not null default false,
  updated_at timestamptz not null
);
alter table app_private.push_preferences enable row level security;
revoke all on app_private.push_preferences from public,anon,authenticated;

create table app_private.push_deliveries (
  id uuid primary key default gen_random_uuid(),
  job_id uuid not null,
  optional boolean not null default false,
  recipient uuid not null references public.private_user_data on delete cascade,
  token text not null,
  state text not null default 'queued' check(state in
    ('queued','retry','ticketed','receipt_ok','receipt_expired','suppressed','invalid_token','failed','config_error')),
  attempts int not null default 0,
  ticket_id text,
  ticket_at timestamptz,
  receipt_claimed_at timestamptz,
  next_attempt_at timestamptz not null default app_private.clock(),
  lease_until timestamptz,
  expires_at timestamptz not null,
  payload jsonb,
  badge int,
  last_error text,
  created_at timestamptz not null default app_private.clock(),
  updated_at timestamptz not null default app_private.clock(),
  unique(job_id,token)
);
create index push_deliveries_retry on app_private.push_deliveries(next_attempt_at,id)
  where state in ('queued','retry');
create index push_deliveries_receipts on app_private.push_deliveries(ticket_at,id)
  where state='ticketed';
create index push_deliveries_token on app_private.push_deliveries(token)
  where state in ('queued','retry','ticketed');
alter table app_private.push_deliveries enable row level security;
revoke all on app_private.push_deliveries from public,anon,authenticated;

-- Materialize one delivery per (job, device). Reclaiming a job after lease
-- expiry returns the existing rows, so already-ticketed devices are never
-- resent (duplicate suppression). Token ownership is verified here and
-- again in push_guard_deliveries immediately before sending.
create function public.push_materialize_deliveries(batch jsonb) returns jsonb
language plpgsql security definer set search_path='' as $$
declare t timestamptz:=app_private.clock();
begin
  if jsonb_typeof(batch) is distinct from 'array' or jsonb_array_length(batch)>400 then
    raise exception 'push batch invalid';
  end if;
  return (
    with input as (
      select * from jsonb_to_recordset(batch) as x(
        "jobId" uuid, attempt int, optional boolean, token text, badge int, payload jsonb)
    ), resolved as (
      select i.*,
        case when i.optional then (select j.person from app_private.v16_group_push_jobs j where j.id=i."jobId")
             else (select n.user_id from public.notifications n where n.id=i."jobId") end recipient
      from input i
    ), inserted as (
      insert into app_private.push_deliveries(job_id,optional,recipient,token,state,expires_at,payload,badge,created_at,updated_at)
      select r."jobId",coalesce(r.optional,false),r.recipient,r.token,
        case when exists(select 1 from public.device_tokens d
              where d.token=r.token and d.user_id=r.recipient and d.invalidated_at is null)
             then 'queued' else 'suppressed' end,
        t+interval '24 hours',r.payload,r.badge,t,t
      from resolved r where r.recipient is not null
      on conflict(job_id,token) do nothing
      returning *
    ), all_rows as (
      select * from inserted
      union all
      select d.* from app_private.push_deliveries d
      join resolved r on (d.job_id,d.token)=(r."jobId",r.token)
      where not exists(select 1 from inserted i where i.id=d.id)
    )
    select coalesce(jsonb_agg(jsonb_build_object(
      'id',a.id,'jobId',a.job_id,'token',a.token,'badge',a.badge,'payload',a.payload,
      'state',case when a.state='retry' and a.next_attempt_at>t then 'waiting' else a.state end)
      order by a.created_at,a.id),'[]'::jsonb)
    from all_rows a
  );
end $$;

-- Recheck ownership/membership/blocking/preferences near dispatch. A device
-- reassigned to another account, a blocked sender, a departed member, or a
-- disabled preference suppresses the delivery instead of sending stale data.
create function public.push_guard_deliveries(ids uuid[]) returns jsonb
language sql security definer set search_path='' as $$
  select coalesce(jsonb_agg(jsonb_build_object(
    'id',d.id,
    'allowed', coalesce(
      exists(select 1 from public.device_tokens tok
        where tok.token=d.token and tok.user_id=d.recipient and tok.invalidated_at is null)
      and app_private.active(d.recipient)
      and exists(select 1 from public.private_user_data u
        where u.user_id=d.recipient and u.notifications_enabled)
      and d.expires_at>app_private.clock()
      and (sender.id is null or (
        app_private.socialing_safe_pair(d.recipient,sender.id)
        and (conversation.type is distinct from 'group'
             or app_private.member(d.recipient,conversation.id))))
    ,false),
    'previewAllowed', coalesce((select p.preview_enabled from app_private.push_preferences p
      where p.person=d.recipient),false),
    'avatarAllowed', coalesce(sender.id is null or (
      app_private.socialing_safe_pair(d.recipient,sender.id)
      and (conversation.type is distinct from 'group'
           or app_private.member(d.recipient,conversation.id))),false)
  )),'[]'::jsonb)
  from app_private.push_deliveries d
  left join lateral (select nullif(d.payload->'data'->'reelComm'->'sender'->>'id','')::uuid id) sender on true
  left join lateral (select
      nullif(d.payload->'data'->'reelComm'->'conversation'->>'id','')::uuid id,
      d.payload->'data'->'reelComm'->'conversation'->>'type' type) conversation on true
  where d.id=any(ids) and d.state in ('queued','retry')
$$;

create function app_private.push_backoff(attempt int) returns interval
language sql immutable set search_path='' as $$
  select make_interval(secs=>least(30*(1<<greatest(attempt-1,0)),3600))
$$;

create function public.push_record_tickets(batch jsonb) returns void
language plpgsql security definer set search_path='' as $$
declare t timestamptz:=app_private.clock();
begin
  with input as (
    select * from jsonb_to_recordset(batch) as x(id uuid,state text,"ticketId" text,error text)
  ), updated as (
    update app_private.push_deliveries d set
      state=case when i.state='retry' and d.attempts+1>=5 then 'failed' else i.state end,
      attempts=d.attempts+case when i.state in ('retry','ticketed') then 1 else 0 end,
      ticket_id=case when i.state='ticketed' then i."ticketId" else d.ticket_id end,
      ticket_at=case when i.state='ticketed' then t else d.ticket_at end,
      next_attempt_at=case when i.state='retry' then t+app_private.push_backoff(d.attempts+1) else d.next_attempt_at end,
      lease_until=null,
      payload=case when i.state in ('suppressed','invalid_token','failed')
                    or (i.state='retry' and d.attempts+1>=5) then null else d.payload end,
      last_error=i.error,updated_at=t
    from input i where d.id=i.id and d.state in ('queued','retry')
    returning d.*
  )
  delete from public.device_tokens tok using updated u
  where u.state='invalid_token' and tok.token=u.token;
end $$;

-- Expo guidance: check receipts ~15 minutes after sending; receipts are
-- cleared after 24 hours, after which the delivery is receipt_expired
-- (provider acceptance unknown, not a delivery failure claim).
create function public.push_claim_receipts(batch_limit int) returns jsonb
language plpgsql security definer set search_path='' as $$
declare t timestamptz:=app_private.clock();
begin
  update app_private.push_deliveries set state='receipt_expired',payload=null,updated_at=t
  where state='ticketed' and ticket_at<t-interval '24 hours';
  return (
    with pending as (
      select d.id from app_private.push_deliveries d
      where d.state='ticketed' and d.ticket_id is not null
        and d.ticket_at<=t-interval '15 minutes'
        and coalesce(d.receipt_claimed_at,'-infinity')<=t-interval '10 minutes'
      order by d.ticket_at,d.id limit least(greatest(batch_limit,1),1000)
      for update skip locked
    ), claimed as (
      update app_private.push_deliveries d set receipt_claimed_at=t,updated_at=t
      from pending p where d.id=p.id returning d.id,d.ticket_id
    )
    select coalesce(jsonb_agg(jsonb_build_object('id',id,'ticketId',ticket_id)),'[]'::jsonb) from claimed
  );
end $$;

create function public.push_record_receipts(batch jsonb) returns void
language plpgsql security definer set search_path='' as $$
declare t timestamptz:=app_private.clock();
begin
  with input as (
    select * from jsonb_to_recordset(batch) as x(id uuid,state text,error text)
  ), updated as (
    update app_private.push_deliveries d set
      state=case when i.state='retry' and d.attempts>=5 then 'failed' else i.state end,
      ticket_id=case when i.state='retry' then null else d.ticket_id end,
      ticket_at=case when i.state='retry' then null else d.ticket_at end,
      receipt_claimed_at=null,
      next_attempt_at=case when i.state='retry' then t+app_private.push_backoff(d.attempts) else d.next_attempt_at end,
      payload=case when i.state='retry' and d.attempts<5 then d.payload else null end,
      last_error=i.error,updated_at=t
    from input i where d.id=i.id and d.state='ticketed'
    returning d.*
  )
  delete from public.device_tokens tok using updated u
  where u.state='invalid_token' and tok.token=u.token;
end $$;

create function public.push_claim_retries(batch_limit int) returns jsonb
language plpgsql security definer set search_path='' as $$
declare t timestamptz:=app_private.clock();
begin
  update app_private.push_deliveries set state='failed',payload=null,last_error='expired',updated_at=t
  where state in ('queued','retry') and expires_at<=t;
  return (
    with pending as (
      select d.id from app_private.push_deliveries d
      where d.state='retry' and d.next_attempt_at<=t and d.expires_at>t
        and coalesce(d.lease_until,'-infinity')<=t
      order by d.next_attempt_at,d.id limit least(greatest(batch_limit,1),100)
      for update skip locked
    ), claimed as (
      update app_private.push_deliveries d set lease_until=t+interval '2 minutes',updated_at=t
      from pending p where d.id=p.id returning d.*
    )
    select coalesce(jsonb_agg(jsonb_build_object(
      'id',id,'jobId',job_id,'token',token,'state',state,'badge',badge,'payload',payload)
      order by next_attempt_at,id),'[]'::jsonb) from claimed
  );
end $$;

create function public.push_delivery_metrics() returns jsonb
language sql security definer set search_path='' as $$
  select jsonb_build_object(
    'windowHours',24,
    'byState',coalesce((select jsonb_object_agg(state,count) from (
      select state,count(*)::int count from app_private.push_deliveries
      where created_at>app_private.clock()-interval '24 hours' group by state) s),'{}'::jsonb),
    'invalidTokens24h',(select count(*)::int from app_private.push_deliveries
      where state='invalid_token' and updated_at>app_private.clock()-interval '24 hours'),
    'configErrors24h',(select count(*)::int from app_private.push_deliveries
      where state='config_error' and updated_at>app_private.clock()-interval '24 hours'),
    'pendingRetries',(select count(*)::int from app_private.push_deliveries where state='retry'),
    'awaitingReceipts',(select count(*)::int from app_private.push_deliveries where state='ticketed'))
$$;

revoke execute on function public.push_materialize_deliveries(jsonb),public.push_guard_deliveries(uuid[]),
  public.push_record_tickets(jsonb),public.push_claim_receipts(int),public.push_record_receipts(jsonb),
  public.push_claim_retries(int),public.push_delivery_metrics()
  from public,anon,authenticated;
grant execute on function public.push_materialize_deliveries(jsonb),public.push_guard_deliveries(uuid[]),
  public.push_record_tickets(jsonb),public.push_claim_receipts(int),public.push_record_receipts(jsonb),
  public.push_claim_retries(int),public.push_delivery_metrics()
  to service_role;
revoke execute on function app_private.push_backoff(int) from public,anon,authenticated,service_role;

-- claim_push wrapper: attach badge count and the v1 data envelope.
alter function public.claim_push() set schema app_private;
alter function app_private.claim_push() rename to claim_push_before_v173;
create function public.claim_push() returns jsonb
language sql security definer set search_path='' as $$
  select coalesce(jsonb_agg(
    job || jsonb_build_object(
      'badge',coalesce((select count(*)::int from public.notifications n
        where n.user_id=recipient.id and n.read_at is null),0),
      'messages',coalesce((select jsonb_agg(
          message || jsonb_build_object('data',
            jsonb_build_object(
              'v',1,
              'eventId',coalesce(message->'data'->'reelComm'->>'eventId',job->>'id'),
              'kind',coalesce(message->'data'->'reelComm'->>'kind',
                case when message->'data'->>'path' like '/deposit/%' then 'deposit'
                     when message->'data'->>'path' like '/checkin/%' then 'checkin'
                     when message->'data'->>'path' like '/meeting%' then 'appointment'
                     when message->'data'->>'path' like '/group%' then 'invite'
                     else 'system' end))
            || coalesce(message->'data','{}'::jsonb))
          order by ord)
        from jsonb_array_elements(job->'messages') with ordinality as m(message,ord)),'[]'::jsonb))
    order by ord),'[]'::jsonb)
  from jsonb_array_elements(app_private.claim_push_before_v173()) with ordinality as j(job,ord)
  left join lateral (select coalesce(
    (select gj.person from app_private.v16_group_push_jobs gj where gj.id=(job->>'id')::uuid),
    (select n.user_id from public.notifications n where n.id=(job->>'id')::uuid)) id) recipient on true
$$;
revoke execute on function public.claim_push() from public,anon,authenticated;
grant execute on function public.claim_push() to service_role;
revoke execute on function app_private.claim_push_before_v173() from public,anon,authenticated,service_role;

-- app_command wrapper: device registration with platform metadata, preview
-- preference, and account-switch isolation. Registering a token that
-- belonged to another account reassigns it and cancels that account's
-- pending deliveries to this device.
alter function public.app_command(text,jsonb) set schema app_private;
alter function app_private.app_command(text,jsonb) rename to app_command_before_v173_push;
create function public.app_command(action text,body jsonb default '{}') returns jsonb
language plpgsql security definer set search_path='' as $$
declare uid uuid:=auth.uid(); t timestamptz:=app_private.clock(); answer jsonb; previous_owner uuid;
begin
  if action='register_push_device' then
    if uid is null or not app_private.active(uid)
      or (body->>'token') is null
      or (body->>'token') !~ '^(Expo|Exponent)PushToken\[[a-zA-Z0-9_-]{6,120}\]$'
      or (body->>'platform') not in ('ios','android')
      or length(coalesce(body->>'appVersion',''))>40
      or not exists(select 1 from public.private_user_data where user_id=uid and notifications_enabled)
      then raise exception '알림 설정과 기기 토큰을 확인해 주세요.'; end if;
    perform app_private.limit_action(uid,'push_register',30);
    select user_id into previous_owner from public.device_tokens where token=body->>'token';
    insert into public.device_tokens(token,user_id,created_at,platform,app_version,last_seen_at,invalidated_at)
    values(body->>'token',uid,t,body->>'platform',body->>'appVersion',t,null)
    on conflict(token) do update set user_id=excluded.user_id,created_at=excluded.created_at,
      platform=excluded.platform,app_version=excluded.app_version,
      last_seen_at=excluded.last_seen_at,invalidated_at=null;
    if previous_owner is not null and previous_owner<>uid then
      update app_private.push_deliveries set state='suppressed',payload=null,
        last_error='account_switch',updated_at=t
      where token=body->>'token' and recipient=previous_owner and state in ('queued','retry');
    end if;
    return jsonb_build_object('ok',true);
  end if;
  if action='push_preview_settings' then
    if uid is null or not app_private.active(uid) or jsonb_typeof(body->'enabled') is distinct from 'boolean'
      then raise exception '알림 설정을 확인해 주세요.'; end if;
    insert into app_private.push_preferences(person,preview_enabled,updated_at)
    values(uid,(body->>'enabled')::boolean,t)
    on conflict(person) do update set preview_enabled=excluded.preview_enabled,updated_at=excluded.updated_at;
    return jsonb_build_object('ok',true);
  end if;
  answer:=app_private.app_command_before_v173_push(action,body);
  if action='notifications_settings' and coalesce(body->>'enabled','')='false' and uid is not null then
    update app_private.push_deliveries set state='suppressed',payload=null,
      last_error='notifications_disabled',updated_at=t
    where recipient=uid and state in ('queued','retry');
  end if;
  return answer;
end $$;
revoke all on function public.app_command(text,jsonb) from public,anon;
grant execute on function public.app_command(text,jsonb) to authenticated;
revoke execute on function app_private.app_command_before_v173_push(text,jsonb)
  from public,anon,authenticated,service_role;

create function app_private.push_delivery_cleanup() returns void
language sql set search_path='' as $$
  delete from app_private.push_deliveries
  where state in ('receipt_ok','receipt_expired','suppressed','invalid_token','failed','config_error')
    and updated_at<app_private.clock()-interval '14 days';
  delete from public.device_tokens
  where invalidated_at is not null and invalidated_at<app_private.clock()-interval '30 days'
$$;
revoke execute on function app_private.push_delivery_cleanup() from public,anon,authenticated,service_role;
select cron.schedule('dongne-v173-push-delivery-retention','23 4 * * *','select app_private.push_delivery_cleanup()');
