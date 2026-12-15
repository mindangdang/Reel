-- Social push preferences and delivery are independent of the in-app inbox.
create table app_private.v16_group_notification_preferences (
  room uuid not null references public.groups on delete cascade,
  person uuid not null references public.private_user_data on delete cascade,
  mode text not null check(mode in ('realtime','digest','off')),
  timezone text not null,
  digest_hour int not null check(digest_hour between 0 and 23),
  primary key(room,person)
);

create table app_private.v16_group_push_jobs (
  id uuid primary key default gen_random_uuid(),
  room uuid not null references public.groups on delete cascade,
  person uuid not null references public.private_user_data on delete cascade,
  mode text not null check(mode in ('realtime','digest')),
  due_at timestamptz not null,
  expires_at timestamptz not null,
  attempts int not null default 0,
  lease_until timestamptz,
  finished_at timestamptz,
  unique(room,person,mode,due_at)
);
create index v16_group_push_due on app_private.v16_group_push_jobs(due_at,id) where finished_at is null;

create table app_private.v16_group_push_events (
  job uuid not null references app_private.v16_group_push_jobs on delete cascade,
  person uuid not null references public.private_user_data on delete cascade,
  actor uuid not null references public.private_user_data on delete cascade,
  subject uuid not null references public.messages on delete cascade,
  kind text not null check(kind in ('chat','photo','reply','reaction')),
  created_at timestamptz not null,
  primary key(person,actor,subject,kind)
);
create index v16_group_push_events_job on app_private.v16_group_push_events(job);
alter table app_private.v16_group_notification_preferences enable row level security;
alter table app_private.v16_group_push_jobs enable row level security;
alter table app_private.v16_group_push_events enable row level security;
revoke all on app_private.v16_group_notification_preferences,
  app_private.v16_group_push_jobs,app_private.v16_group_push_events from public,anon,authenticated;

create function app_private.v16_group_notification_member(who uuid,gid uuid) returns boolean
language sql stable set search_path='' as $$
  select app_private.active(who) and app_private.member(who,gid)
    and exists(select 1 from public.groups g where g.id=gid and g.activated_at is not null
      and g.status in ('ACTIVE','MEETING_SCHEDULED','VERIFIED'))
    and (not exists(select 1 from app_private.friend_group_matches m where m.room=gid)
      or app_private.friend_room(who,gid))
$$;

create function public.group_notification_preferences(action text,body jsonb default '{}') returns jsonb
language plpgsql security definer set search_path='' as $$
declare who uuid:=auth.uid(); gid uuid; prefs app_private.v16_group_notification_preferences;
  chosen_mode text; local_zone text; local_hour int;
begin
  if jsonb_typeof(body) is distinct from 'object' or length(body::text)>500 then
    raise exception '알림 설정을 확인해 주세요.';
  end if;
  gid:=(body->>'room')::uuid;
  if not app_private.v16_group_notification_member(who,gid) then
    raise exception '현재 그룹의 알림 설정을 열 수 없어요.';
  end if;
  if action='get' then
    select * into prefs from app_private.v16_group_notification_preferences p where (p.room,p.person)=(gid,who);
    return jsonb_build_object('mode',coalesce(prefs.mode,'realtime'),
      'timezone',coalesce(prefs.timezone,'Asia/Seoul'),'digestHour',coalesce(prefs.digest_hour,19));
  end if;
  if action is distinct from 'set' then raise exception '알림 설정을 확인해 주세요.'; end if;
  perform app_private.limit_action(who,'v16_group_push_settings',20);
  select * into prefs from app_private.v16_group_notification_preferences p where (p.room,p.person)=(gid,who);
  chosen_mode:=body->>'mode';
  local_zone:=coalesce(body->>'timezone',prefs.timezone,'Asia/Seoul');
  local_hour:=coalesce((body->>'digestHour')::int,prefs.digest_hour,19);
  if chosen_mode is null or chosen_mode not in ('realtime','digest','off') or local_hour not between 0 and 23
    or length(local_zone)>80 or not exists(select 1 from pg_catalog.pg_timezone_names where name=local_zone) then
    raise exception '알림 설정 또는 시간대를 확인해 주세요.';
  end if;
  insert into app_private.v16_group_notification_preferences(room,person,mode,timezone,digest_hour)
    values(gid,who,chosen_mode,local_zone,local_hour)
    on conflict(room,person) do update set mode=excluded.mode,timezone=excluded.timezone,digest_hour=excluded.digest_hour;
  if (coalesce(prefs.mode,'realtime'),coalesce(prefs.timezone,'Asia/Seoul'),coalesce(prefs.digest_hour,19))
    is distinct from (chosen_mode,local_zone,local_hour) then
    update app_private.v16_group_push_jobs j set finished_at=app_private.clock(),lease_until=null
      where (j.room,j.person)=(gid,who) and j.finished_at is null;
  end if;
  return jsonb_build_object('mode',chosen_mode,'timezone',local_zone,'digestHour',local_hour);
exception when invalid_text_representation or numeric_value_out_of_range then raise exception '알림 설정을 확인해 주세요.';
end $$;
revoke all on function public.group_notification_preferences(text,jsonb) from public,anon;
grant execute on function public.group_notification_preferences(text,jsonb) to authenticated;

create function app_private.v16_group_digest_due(at_time timestamptz,zone text,local_hour int) returns timestamptz
language sql stable set search_path='' as $$
  with local as (
    select date_trunc('day',at_time at time zone zone)+make_interval(hours=>local_hour) cutoff
  )
  select (case when cutoff at time zone zone>at_time then cutoff else cutoff+interval '1 day' end) at time zone zone
  from local
$$;

create function app_private.v16_enqueue_group_push(who uuid,sender uuid,gid uuid,wanted uuid,category text) returns void
language plpgsql set search_path='' as $$
declare prefs app_private.v16_group_notification_preferences; chosen text; scheduled timestamptz;
  now_at timestamptz:=app_private.clock(); job_id uuid;
begin
  if who is null or sender is null or sender=who or not app_private.v16_group_notification_member(who,gid)
    or not app_private.active(sender) or not app_private.socialing_safe_pair(who,sender) then return; end if;
  select * into prefs from app_private.v16_group_notification_preferences p where (p.room,p.person)=(gid,who);
  chosen:=coalesce(prefs.mode,'realtime');
  if chosen='off' or exists(select 1 from app_private.v16_group_push_events e
    where (e.person,e.actor,e.subject,e.kind)=(who,sender,wanted,category)) then return; end if;
  scheduled:=case when chosen='digest' then app_private.v16_group_digest_due(now_at,prefs.timezone,prefs.digest_hour)
    else date_trunc('minute',now_at)+interval '1 minute' end;
  insert into app_private.v16_group_push_jobs as j(room,person,mode,due_at,expires_at)
    values(gid,who,chosen,scheduled,scheduled+case when chosen='digest' then interval '8 hours' else interval '2 hours' end)
    on conflict(room,person,mode,due_at) do update set due_at=excluded.due_at where j.finished_at is null
    returning id into job_id;
  if job_id is not null then
    insert into app_private.v16_group_push_events(job,person,actor,subject,kind,created_at)
      values(job_id,who,sender,wanted,category,now_at) on conflict do nothing;
  end if;
end $$;

create function app_private.v16_enqueue_group_message() returns trigger
language plpgsql set search_path='' as $$
declare category text; recipient uuid;
begin
  category:=case when new.kind='MOMENT' then 'photo'
    when exists(select 1 from public.messages m where m.id=new.reply_id and m.kind='MOMENT') then 'reply' else 'chat' end;
  for recipient in select m.user_id from public.group_members m
    where m.group_id=new.group_id and m.left_at is null and m.user_id<>new.author
    order by m.user_id
  loop
    perform app_private.v16_enqueue_group_push(recipient,new.author,new.group_id,new.id,category);
  end loop;
  return new;
end $$;
create trigger v16_group_message_push after insert on public.messages
  for each row when (new.kind in ('TEXT','MOMENT') and new.author is not null)
  execute function app_private.v16_enqueue_group_message();

create function app_private.v16_enqueue_group_reaction() returns trigger
language plpgsql set search_path='' as $$
declare item app_private.v16_moments;
begin
  select * into item from app_private.v16_moments where id=new.moment and state='PUBLISHED';
  if app_private.v16_moment_visible(new.person,item) then
    perform app_private.v16_enqueue_group_push(item.author,new.person,item.room,item.message,'reaction');
  end if;
  return new;
end $$;
create trigger v16_group_reaction_push after insert on app_private.v16_moment_reactions
  for each row execute function app_private.v16_enqueue_group_reaction();

-- Existing chat notices still appear in the inbox. Their optional device
-- delivery is provided by the grouped queue so each batch is delivered once.
create function app_private.v16_separate_chat_push() returns trigger
language plpgsql set search_path='' as $$
begin
  new.push_processed_at:=coalesce(new.push_processed_at,app_private.clock());
  return new;
end $$;
create trigger v16_separate_chat_push before insert on public.notifications
  for each row when (new.title='새 그룹 메시지' and new.chat_author is not null)
  execute function app_private.v16_separate_chat_push();

update public.notifications set push_processed_at=app_private.clock(),push_lease_until=null
  where title='새 그룹 메시지' and chat_author is not null and push_processed_at is null;

create function app_private.v16_group_push_event_visible(e app_private.v16_group_push_events,gid uuid) returns boolean
language sql stable set search_path='' as $$
  select app_private.v16_group_notification_member(e.actor,gid)
    and app_private.socialing_safe_pair(e.person,e.actor)
    and exists(select 1 from public.messages m where (m.group_id,m.id)=(gid,e.subject)
      and m.created_at>=app_private.group_chat_since(e.person,gid)
      and case
        when e.kind='photo' then app_private.v16_moment_message_visible(e.person,m.id)
        when e.kind='reply' then app_private.v16_moment_message_visible(e.person,m.reply_id)
        when e.kind='reaction' then app_private.v16_moment_message_visible(e.person,m.id)
          and exists(select 1 from app_private.v16_moments photo
            join app_private.v16_moment_reactions r on r.moment=photo.id where photo.message=m.id and r.person=e.actor)
        else app_private.friend_group_chat_pair(e.person,m.author,gid)
      end)
    and (e.kind='reaction' or not exists(select 1 from public.group_members member
      where (member.group_id,member.user_id)=(gid,e.person) and member.last_read_at>=e.created_at))
$$;

create function app_private.v16_group_push_quiet(p app_private.experience_preferences,t timestamptz) returns boolean
language sql stable set search_path='' as $$
  select coalesce(mod(extract(hour from t at time zone p.timezone)::int-p.quiet_from+24,24)
    <mod(p.quiet_until-p.quiet_from+24,24),false)
$$;

create function app_private.v16_group_push_messages(j app_private.v16_group_push_jobs,t timestamptz) returns jsonb
language sql stable set search_path='' as $$
  select coalesce(jsonb_agg(jsonb_build_object('to',d.token,
    'title',case when j.mode='digest' then '그룹 소셜 알림 요약' else '새 그룹 활동' end,
    'body',case when j.mode='digest' then '그룹에 새로 올라온 소식을 확인해 보세요.' else '그룹에 새로운 소식이 있어요.' end,
    'data',jsonb_build_object('path','/group/'||j.room)) order by d.token),'[]'::jsonb)
  from public.device_tokens d
  join public.private_user_data u using(user_id)
  left join app_private.experience_preferences p on p.user_id=u.user_id
  left join app_private.v16_group_notification_preferences prefs on (prefs.room,prefs.person)=(j.room,j.person)
  where d.user_id=j.person and u.notifications_enabled and coalesce(p.groups,true)
    and coalesce(prefs.mode,'realtime')=j.mode and app_private.v16_group_notification_member(j.person,j.room)
    and j.finished_at is null and j.expires_at>t
    and not app_private.v16_group_push_quiet(p,t)
    and exists(select 1 from app_private.v16_group_push_events e where e.job=j.id
      and app_private.v16_group_push_event_visible(e,j.room))
$$;

-- Keep required notices on their original queue and add optional social jobs
-- through the same worker interface.
alter function public.claim_push() set schema app_private;
alter function app_private.claim_push() rename to claim_push_before_v16_social;
alter function public.finish_push(jsonb) set schema app_private;
alter function app_private.finish_push(jsonb) rename to finish_push_before_v16_social;

create function public.claim_push() returns jsonb
language plpgsql security definer set search_path='' as $$
declare legacy jsonb; social jsonb; t timestamptz:=app_private.clock();
begin
  legacy:=app_private.claim_push_before_v16_social();
  with pending as (
    select j.id from app_private.v16_group_push_jobs j
    left join app_private.experience_preferences p on p.user_id=j.person
    where j.finished_at is null and j.due_at<=t and j.expires_at>t and j.attempts<5
      and coalesce(j.lease_until,'-infinity')<=t and not app_private.v16_group_push_quiet(p,t)
    order by j.due_at,j.id limit 40 for update of j skip locked
  ), leased as (
    update app_private.v16_group_push_jobs j
    set attempts=j.attempts+1,lease_until=t+make_interval(mins=>2*(1<<j.attempts))
    from pending where j.id=pending.id returning j.*
  )
  select coalesce(jsonb_agg(jsonb_build_object('id',j.id,'attempt',j.attempts,'optional',true,
    'messages',app_private.v16_group_push_messages(j,t)) order by j.due_at,j.id),'[]'::jsonb)
    into social from leased j;
  return legacy||social;
end $$;

create function public.guard_v16_group_push(batch jsonb) returns jsonb
language sql security definer set search_path='' as $$
  with clock as (select app_private.clock() t)
  select coalesce(jsonb_agg(jsonb_build_object('id',j.id,'attempt',j.attempts,
    'optional',true,'messages',app_private.v16_group_push_messages(j,clock.t))), '[]'::jsonb)
  from (select distinct request.id,request.attempt
    from jsonb_to_recordset(batch) as request(id uuid,attempt int) limit 100) p
  join app_private.v16_group_push_jobs j on (j.id,j.attempts)=(p.id,p.attempt)
  cross join clock
  where j.lease_until>clock.t and j.finished_at is null
$$;

create function public.finish_push(batch jsonb) returns void
language plpgsql security definer set search_path='' as $$
declare t timestamptz:=app_private.clock();
begin
  perform app_private.finish_push_before_v16_social(batch);
  update app_private.v16_group_push_jobs j set finished_at=t,lease_until=null
    from jsonb_to_recordset(batch) as p(id uuid,attempt int)
    where (j.id,j.attempts)=(p.id,p.attempt) and j.finished_at is null and j.lease_until>t;
end $$;

create function app_private.v16_group_push_cleanup() returns void
language sql set search_path='' as $$
  delete from app_private.v16_group_push_jobs where expires_at<app_private.clock()-interval '14 days'
$$;
select cron.schedule('dongne-v16-group-social-retention','17 4 * * *','select app_private.v16_group_push_cleanup()');

revoke execute on function app_private.v16_group_notification_member(uuid,uuid),
  app_private.v16_group_digest_due(timestamptz,text,int),
  app_private.v16_enqueue_group_push(uuid,uuid,uuid,uuid,text),
  app_private.v16_enqueue_group_message(),app_private.v16_enqueue_group_reaction(),
  app_private.v16_separate_chat_push(),
  app_private.v16_group_push_event_visible(app_private.v16_group_push_events,uuid),
  app_private.v16_group_push_quiet(app_private.experience_preferences,timestamptz),
  app_private.v16_group_push_messages(app_private.v16_group_push_jobs,timestamptz),
  app_private.v16_group_push_cleanup(),app_private.claim_push_before_v16_social(),app_private.finish_push_before_v16_social(jsonb)
  from public,anon,authenticated,service_role;
revoke execute on function public.claim_push(),public.finish_push(jsonb),public.guard_v16_group_push(jsonb)
  from public,anon,authenticated;
grant execute on function public.claim_push(),public.finish_push(jsonb),public.guard_v16_group_push(jsonb) to service_role;
