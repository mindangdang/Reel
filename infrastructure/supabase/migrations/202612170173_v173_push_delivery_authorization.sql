-- Payloads are reconstructed from live sources. A unique lease claim
-- fences send and receipt completions independently of the job's own lease.
alter table app_private.push_deliveries
  add column registration_id uuid,
  add column claim_id uuid;
update app_private.push_deliveries set payload=null where payload is not null;

create or replace function public.push_materialize_deliveries(batch jsonb) returns jsonb
language plpgsql security definer set search_path='' as $$
declare t timestamptz:=app_private.clock(); result jsonb;
begin
  if jsonb_typeof(batch) is distinct from 'array' or jsonb_array_length(batch)>400 then
    raise exception 'push batch invalid';
  end if;
    with input as (
      select * from jsonb_to_recordset(batch) as x(
        "jobId" uuid, attempt int, optional boolean, token text, badge int, payload jsonb)
    ), resolved as (
      select i.*,
        coalesce(j.person,n.user_id) recipient, d.registration_id,
        least(coalesce(j.expires_at,n.created_at+interval '24 hours'),d.valid_until) deadline
      from input i
      left join app_private.v16_group_push_jobs j on i.optional and (j.id,j.attempts)=(i."jobId",i.attempt)
        and j.finished_at is null and j.lease_until>t
      left join public.notifications n on not i.optional and (n.id,n.push_attempts)=(i."jobId",i.attempt)
        and n.push_processed_at is null and n.push_lease_until>statement_timestamp()
      join public.device_tokens d on d.token=i.token and d.user_id=coalesce(j.person,n.user_id)
        and d.invalidated_at is null and d.valid_until>t
    ), inserted as (
      insert into app_private.push_deliveries(job_id,optional,recipient,token,registration_id,expires_at,created_at,updated_at)
      select r."jobId",r.optional,r.recipient,r.token,r.registration_id,r.deadline,t,t
      from resolved r where r.deadline>t
      on conflict(job_id,token) do nothing returning id
    )
    select to_jsonb(count(*)) into result from inserted;
  return result;
end $$;

create or replace function public.push_record_tickets(batch jsonb) returns void
language plpgsql security definer set search_path='' as $$
declare t timestamptz:=app_private.clock();
begin
  with input as (
    select * from jsonb_to_recordset(batch) as x(id uuid,claim uuid,state text,"ticketId" text,error text)
  ), updated as (
    update app_private.push_deliveries d set
      state=case when i.state='retry' and d.attempts>=5 then 'failed' else i.state end,

      ticket_id=case when i.state='ticketed' then i."ticketId" else d.ticket_id end,
      ticket_at=case when i.state='ticketed' then t else d.ticket_at end,
      next_attempt_at=case when i.state='retry' then t+app_private.push_backoff(d.attempts) else d.next_attempt_at end,
      lease_until=null,
      payload=null,claim_id=null,
      last_error=i.error,updated_at=t
    from input i where (d.id,d.claim_id)=(i.id,i.claim) and d.lease_until>t and d.state in ('queued','retry')
    returning d.*
  )
  delete from public.device_tokens tok using updated u
  where u.state='invalid_token' and (tok.token,tok.user_id,tok.registration_id)=(u.token,u.recipient,u.registration_id);
end $$;

create or replace function public.push_claim_receipts(batch_limit int) returns jsonb
language plpgsql security definer set search_path='' as $$
declare t timestamptz:=app_private.clock(); result jsonb;
begin
  update app_private.push_deliveries set state='receipt_expired',payload=null,updated_at=t
  where state='ticketed' and ticket_at<t-interval '24 hours';
    with pending as (
      select d.id from app_private.push_deliveries d
      where d.state='ticketed' and d.ticket_id is not null
        and d.ticket_at<=t-interval '15 minutes'
        and coalesce(d.receipt_claimed_at,'-infinity')<=t-interval '10 minutes'
      order by d.ticket_at,d.id limit least(greatest(batch_limit,1),1000)
      for update skip locked
    ), claimed as (
      update app_private.push_deliveries d set receipt_claimed_at=t,claim_id=gen_random_uuid(),updated_at=t
      from pending p where d.id=p.id returning d.id,d.ticket_id,d.claim_id
    )
    select coalesce(jsonb_agg(jsonb_build_object('id',id,'ticketId',ticket_id,'claim',claim_id)),'[]'::jsonb) into result from claimed;
  return result;
end $$;

create or replace function public.push_record_receipts(batch jsonb) returns void
language plpgsql security definer set search_path='' as $$
declare t timestamptz:=app_private.clock();
begin
  with input as (
    select * from jsonb_to_recordset(batch) as x(id uuid,claim uuid,"ticketId" text,state text,error text)
  ), updated as (
    update app_private.push_deliveries d set
      state=case when i.state='retry' and d.attempts>=5 then 'failed' else i.state end,
      ticket_id=case when i.state='retry' then null else d.ticket_id end,
      ticket_at=case when i.state='retry' then null else d.ticket_at end,
      receipt_claimed_at=null,claim_id=null,
      next_attempt_at=case when i.state='retry' then t+app_private.push_backoff(d.attempts) else d.next_attempt_at end,
      payload=null,
      last_error=i.error,updated_at=t
    from input i where (d.id,d.claim_id,d.ticket_id)=(i.id,i.claim,i."ticketId") and d.state='ticketed'
      and d.receipt_claimed_at>t-interval '10 minutes'
    returning d.*
  )
  delete from public.device_tokens tok using updated u
  where u.state='invalid_token' and (tok.token,tok.user_id,tok.registration_id)=(u.token,u.recipient,u.registration_id);
end $$;

create or replace function public.push_claim_retries(batch_limit int) returns jsonb
language plpgsql security definer set search_path='' as $$
declare t timestamptz:=app_private.clock(); result jsonb;
begin
  update app_private.push_deliveries set state='failed',payload=null,last_error='expired',updated_at=t
  where state in ('queued','retry') and (expires_at<=t or attempts>=5) and coalesce(lease_until,'-infinity')<=t;
    with pending as (
      select d.id from app_private.push_deliveries d
      where d.state in ('queued','retry') and d.attempts<5 and d.next_attempt_at<=t and d.expires_at>t
        and coalesce(d.lease_until,'-infinity')<=t
      order by d.next_attempt_at,d.id limit least(greatest(batch_limit,1),100)
      for update skip locked
    ), claimed as (
      update app_private.push_deliveries d set lease_until=t+interval '2 minutes',claim_id=gen_random_uuid(),attempts=d.attempts+1,updated_at=t
      from pending p where d.id=p.id returning d.*
    )
    select coalesce(jsonb_agg(jsonb_build_object(
      'id',id,'claim',claim_id)
      order by next_attempt_at,id),'[]'::jsonb) into result from claimed;
  return result;
end $$;

-- Private messages retain the existing chat authorization. Inbox rows carry
-- a reference, never a copy of the message or a cached profile-photo path.
alter table public.notifications add column private_post uuid;
create unique index notifications_private_post on public.notifications(private_post) where private_post is not null;

create function app_private.push_private_post() returns trigger
language plpgsql set search_path='' as $$
begin
  insert into public.notifications(user_id,title,body,path,created_at,private_post)
  select peer.uid,'새 개인 메시지','앱에서 새 메시지를 확인해 주세요.',
    '/activity-conversation/'||i.id||'?scope=private',new.created_at,new.id
  from app_private.activity_introductions i
  cross join lateral (select case when i.sender=new.author then i.recipient else i.sender end uid) peer
  where i.id=new.context_id and i.state='ACCEPTED' and new.author in (i.sender,i.recipient)
    and app_private.activity_introduction_readable(i,peer.uid)
    and app_private.socialing_safe_pair(new.author,peer.uid);
  return new;
end $$;
create trigger push_private_post after insert on app_private.activity_conversation_posts
  for each row when (new.scope='private') execute function app_private.push_private_post();

-- Mark only messages actually returned by the authorized conversation read.
alter function public.activity_connections(text,jsonb) set schema app_private;
alter function app_private.activity_connections(text,jsonb) rename to activity_connections_before_push;
create function public.activity_connections(action text,body jsonb default '{}') returns jsonb
language plpgsql security definer set search_path='' as $$
declare result jsonb;
begin
  result:=app_private.activity_connections_before_push(action,body);
  if action='conversation' and body->>'scope'='private' then
    update public.notifications n set read_at=app_private.clock()
    where n.user_id=auth.uid() and n.read_at is null and private_post in (
      select (post->>'id')::uuid from jsonb_array_elements(result->'posts') post);
  end if;
  return result;
end $$;
revoke all on function public.activity_connections(text,jsonb) from public,anon,service_role;
grant execute on function public.activity_connections(text,jsonb) to authenticated;
revoke all on function app_private.activity_connections_before_push(text,jsonb) from public,anon,authenticated,service_role;

create function app_private.push_private_content(n public.notifications,t timestamptz) returns jsonb
language sql stable set search_path='' as $$
  select jsonb_build_object('path',n.path,'conversationId',i.id,'reelComm',jsonb_build_object(
    'v',1,'kind','direct_message','eventId',n.id,'messageId',p.id,
    'sender',jsonb_build_object('id',p.author,'name',pr.nickname,'avatarPath',pr.photo_path),
    'conversation',jsonb_build_object('id',i.id,'type','direct'),'path',n.path,
    'preview',case when pref.preview_enabled then left(p.body,160) end))
  from app_private.activity_conversation_posts p
  join app_private.activity_introductions i on i.id=p.context_id and i.state='ACCEPTED'
  join public.profiles pr on pr.user_id=p.author
  left join app_private.push_preferences pref on pref.person=n.user_id
  left join app_private.experience_preferences delivery_pref on delivery_pref.user_id=n.user_id
  where p.id=n.private_post and p.scope='private' and p.author<>n.user_id
    and p.author in (i.sender,i.recipient) and app_private.activity_introduction_readable(i,n.user_id)
    and app_private.socialing_safe_pair(n.user_id,p.author)
    and not app_private.v16_group_push_quiet(delivery_pref,t) and n.read_at is null
$$;

-- Reuse all existing group visibility gates after materialization. A finished
-- job is no longer claimable but its device deliveries can still be retried.
create function app_private.push_live_message(job uuid, optional boolean, viewer uuid, device text, t timestamptz)
returns jsonb language plpgsql stable set search_path='' as $$
declare g app_private.v16_group_push_jobs; n public.notifications; data jsonb; message jsonb;
begin
  if not app_private.active(viewer) then return null; end if;
  if optional then
    select j.* into g from app_private.v16_group_push_jobs j where (j.id,j.person)=(job,viewer);
    if g.id is null then return null; end if;
    g.finished_at:=null;
    select m into message from jsonb_array_elements(app_private.v16_group_push_messages(g,t)) m
      where device is null or m->>'to'=device limit 1;
    if g.mode='digest' then return jsonb_set(message,'{data,kind}','"digest"'::jsonb); end if;
    if message #> '{data,reelComm}' is null then
      return jsonb_set(message,'{data,kind}',to_jsonb(coalesce((select case e.kind
        when 'reaction' then 'reaction' when 'photo' then 'moment_post' else 'group_message' end
        from app_private.v16_group_push_events e where e.job=g.id
        and app_private.v16_group_push_event_visible(e,g.room)
        order by e.created_at desc limit 1),'group_message')));
    end if;
    return message #- '{data,reelComm,conversation,others}';
  end if;
  select * into n from public.notifications where (id,user_id)=(job,viewer)
    and created_at>t-interval '24 hours';
  if n.id is null then return null; end if;
  if n.chat_author is not null and (n.read_at is not null or not app_private.socialing_safe_pair(viewer,n.chat_author)) then return null; end if;
  data:=case when n.private_post is null then jsonb_build_object('path',n.path)
    else app_private.push_private_content(n,t) end;
  if data is null then return null; end if;
  return jsonb_build_object('to',device,'title','새 Reel 알림','body','앱에서 알림을 확인해 주세요.','data',data);
end $$;

-- Use the same explicit-viewer photo predicates as Storage RLS.
create function app_private.can_read_friend_group_photo_for(viewer uuid,object_name text) returns boolean
language sql stable set search_path='' as $$
  select exists(select 1 from app_private.friend_group_queue q
    join public.profiles p on p.user_id=q.uid and p.photo_path=object_name
    join app_private.friend_group_matches m on m.id=q.match
    where q.state='ACTIVE' and q.share_photo and app_private.friend_room_pair(viewer,q.uid,m.room)
      and (not m.activation_v113 or exists(select 1 from app_private.friend_group_queue own
        where own.uid=viewer and own.match=m.id and own.state='ACTIVE' and app_private.friend_match_eligible(own)
          and app_private.friend_match_eligible(q))))
    or exists(select 1 from app_private.socialing_offer_peers(viewer) as peer(person)
      join public.profiles p on p.user_id=peer.person and p.photo_path=object_name
      join app_private.friend_group_queue q on q.uid=peer.person and q.share_photo)
$$;
create or replace function public.can_read_friend_group_photo(object_name text) returns boolean
language sql stable security definer set search_path='' as $$
  select app_private.can_read_friend_group_photo_for(auth.uid(),object_name)
$$;
revoke all on function app_private.can_read_friend_group_photo_for(uuid,text) from public,anon,authenticated,service_role;

create function app_private.can_read_experience_photo_for(viewer uuid,object_name text) returns boolean
language sql stable set search_path='' as $$
  select exists(select 1 from public.profiles p join app_private.experience_members m on p.user_id=m.uid
    where p.photo_path=object_name and app_private.experience_preview(m.cohort,viewer,m.uid)
      and (app_private.mock() or not exists (
        select 1 from public.face_verifications f where f.photo_path=object_name and f.provider='operator_review'
      )))
$$;
create or replace function public.can_read_experience_photo(object_name text) returns boolean
language sql stable security definer set search_path='' as $$
  select app_private.can_read_experience_photo_for(auth.uid(),object_name)
$$;
revoke all on function app_private.can_read_experience_photo_for(uuid,text) from public,anon,authenticated,service_role;

create function app_private.push_avatar(viewer uuid,sender uuid,object_name text) returns boolean
language sql stable set search_path='' as $$
  select exists(select 1 from public.profiles p join storage.objects o on o.name=p.photo_path
    where p.user_id=sender and p.photo_path=object_name and o.bucket_id='profile-photos'
      and o.metadata->>'mimetype' in ('image/jpeg','image/png')
      and case when o.metadata->>'size' ~ '^[0-9]{1,9}$' then (o.metadata->>'size')::int<=524288 else false end
      and (app_private.can_read_friend_group_photo_for(viewer,o.name)
        or app_private.can_read_experience_photo_for(viewer,o.name)))
$$;

create function public.push_authorize_deliveries(batch jsonb) returns jsonb
language sql security definer set search_path='' as $$
  select coalesce(jsonb_agg(jsonb_build_object(
    'id',d.id,'claim',d.claim_id,'jobId',d.job_id,'accountId',d.recipient,'message',jsonb_strip_nulls(m.value),
    'avatarAllowed',coalesce(app_private.push_avatar(d.recipient,
      (m.value #>> '{data,reelComm,sender,id}')::uuid,m.value #>> '{data,reelComm,sender,avatarPath}'),false),
    'ttl',greatest(0,extract(epoch from (d.expires_at-app_private.clock()))::int)
  )),'[]'::jsonb)
  from jsonb_to_recordset(batch) as input(id uuid,claim uuid)
  join app_private.push_deliveries d on (d.id,d.claim_id)=(input.id,input.claim)
  left join public.device_tokens v on (v.token,v.user_id,v.registration_id)=(d.token,d.recipient,d.registration_id)
    and v.invalidated_at is null and v.valid_until>app_private.clock()
  left join public.private_user_data u on u.user_id=d.recipient and u.notifications_enabled
  left join lateral (select case when v.token is not null and u.user_id is not null
      and d.expires_at>app_private.clock() then
      app_private.push_live_message(d.job_id,d.optional,d.recipient,d.token,app_private.clock()) end value
    offset 0) m on true
  where d.state in ('queued','retry') and d.lease_until>app_private.clock()
$$;

-- A tap carries only the opaque job ID. An old account, stale invitation or
-- invalid payload cannot cause navigation to another account's destination.
create function public.push_destination(event uuid) returns text
language sql stable security definer set search_path='' as $$
  select app_private.push_live_message(event,
    exists(select 1 from app_private.v16_group_push_jobs where id=event and person=auth.uid()),
    auth.uid(),null,app_private.clock()) #>> '{data,path}'
$$;
revoke all on function public.push_destination(uuid) from public,anon;
grant execute on function public.push_destination(uuid) to authenticated;
revoke all on function public.push_authorize_deliveries(jsonb) from public,anon,authenticated;
grant execute on function public.push_authorize_deliveries(jsonb) to service_role;
drop function public.push_guard_deliveries(uuid[]);
revoke all on function app_private.push_private_post(),app_private.push_private_content(public.notifications,timestamptz),
  app_private.push_live_message(uuid,boolean,uuid,text,timestamptz),app_private.push_avatar(uuid,uuid,text)
  from public,anon,authenticated,service_role;
