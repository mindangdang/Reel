-- Photo access is mediated by group-moments. No client receives a storage URL.
insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
values('group-moments','group-moments',false,950000,array['image/jpeg']);

create table app_private.v16_moment_policy (
  singleton boolean primary key default true check (singleton),
  enabled boolean not null default false
);
insert into app_private.v16_moment_policy default values;
create table app_private.v16_moments (
  id uuid primary key,
  room uuid not null,
  author uuid references public.profiles(user_id) on delete set null,
  caption text check(length(caption)<=300),
  mission text check(mission in ('right-now','favorite-place','favorite-food','recent-activity','weekend','my-taste','first-meeting')),
  fingerprint text not null check(fingerprint~'^[0-9a-f]{64}$'),
  message uuid unique,
  state text not null default 'PENDING' check(state in ('PENDING','PUBLISHED','DELETED')),
  reserved_at timestamptz not null default app_private.clock(),
  published_at timestamptz,
  deleted_at timestamptz,
  cleaned_at timestamptz,
  check(state<>'PUBLISHED' or (message is not null and published_at is not null)),
  check((state='DELETED')=(deleted_at is not null))
);
create index v16_moments_cleanup on app_private.v16_moments (reserved_at,id) where cleaned_at is null;
create table app_private.v16_moment_reactions (
  moment uuid not null references app_private.v16_moments on delete cascade,
  person uuid not null references public.profiles(user_id) on delete cascade,
  emoji text not null check(emoji in ('❤️','👍','😊','🙌')),
  primary key(moment,person)
);
alter table app_private.v16_moment_policy enable row level security;
alter table app_private.v16_moments enable row level security;
alter table app_private.v16_moment_reactions enable row level security;
revoke all on app_private.v16_moment_policy,app_private.v16_moments,app_private.v16_moment_reactions from public,anon,authenticated;

alter table public.messages drop constraint messages_kind_check;
alter table public.messages add constraint messages_kind_check check(kind in ('TEXT','SYSTEM','MOMENT')) not valid;
alter table public.messages validate constraint messages_kind_check;

create function app_private.v16_moment_enabled(who uuid,gid uuid) returns boolean
language sql stable set search_path='' as $$
  select (select enabled from app_private.v16_moment_policy)
    and app_private.socialing_share_room(who,gid)
$$;

create function app_private.v16_moment_visible(who uuid,m app_private.v16_moments) returns boolean
language sql stable set search_path='' as $$
  select coalesce(m.state='PUBLISHED' and m.author is not null
    and app_private.v16_moment_enabled(who,m.room)
    and app_private.friend_room(m.author,m.room)
    and m.published_at>=app_private.group_chat_since(who,m.room)
    and (who=m.author or app_private.socialing_safe_pair(who,m.author))
    and not exists(select 1 from public.reports r where (r.reporter,r.target_message)=(who,m.message)
      and r.status<>'DISMISSED'),false)
$$;

create function app_private.v16_moment_message_visible(who uuid,wanted_message uuid) returns boolean
language sql stable set search_path='' as $$
  select exists(select 1 from app_private.v16_moments m where m.message=wanted_message
    and app_private.v16_moment_visible(who,m))
$$;

create function public.can_read_v16_moment_message(wanted_message uuid) returns boolean
language sql stable security definer set search_path='' as $$
  select app_private.v16_moment_message_visible(auth.uid(),wanted_message)
$$;
revoke all on function public.can_read_v16_moment_message(uuid) from public,anon;
grant execute on function public.can_read_v16_moment_message(uuid) to authenticated;

create policy v16_moment_chat_read on public.messages as restrictive for select to authenticated
  using(kind<>'MOMENT' or public.can_read_v16_moment_message(id));

create function app_private.v16_moment_reactions_for(who uuid,m app_private.v16_moments) returns jsonb
language sql stable set search_path='' as $$
  select coalesce(jsonb_agg(jsonb_build_object('userId',r.person,'name',p.nickname,'emoji',r.emoji)
    order by r.person),'[]'::jsonb)
  from app_private.v16_moment_reactions r join public.profiles p on p.user_id=r.person
  where r.moment=m.id and app_private.friend_room(r.person,m.room)
    and (r.person=who or app_private.socialing_safe_pair(who,r.person))
    and (r.person=m.author or app_private.socialing_safe_pair(m.author,r.person))
$$;

create function public.group_moments(action text,body jsonb default '{}') returns jsonb
language plpgsql security definer set search_path='' as $$
declare who uuid:=auth.uid(); gid uuid; wanted uuid; m app_private.v16_moments; chosen text;
begin
  if who is null or jsonb_typeof(body) is distinct from 'object' or length(body::text)>1200 then
    raise exception '사진 요청을 확인해 주세요.';
  end if;
  gid:=(body->>'room')::uuid;
  if action='config' then
    return jsonb_build_object('enabled',coalesce(app_private.v16_moment_enabled(who,gid),false));
  end if;
  wanted:=(body->>'id')::uuid;
  if action='react' then perform app_private.lock_state(); end if;
  select * into m from app_private.v16_moments x where (x.id,x.room)=(wanted,gid);
  if action='status' then
    if not app_private.active(who) or m.author is distinct from who then
      return jsonb_build_object('state','MISSING','messageId',null);
    end if;
    return jsonb_build_object('state',m.state,'messageId',m.message);
  end if;
  if not app_private.v16_moment_visible(who,m) then raise exception '이 사진을 볼 수 없어요.'; end if;
  if action='reactions' then return jsonb_build_object('reactions',app_private.v16_moment_reactions_for(who,m)); end if;
  if action is distinct from 'react' or not body ? 'emoji' then raise exception '사진 요청을 확인해 주세요.'; end if;
  chosen:=body->>'emoji';
  if chosen is not null and chosen not in ('❤️','👍','😊','🙌') then raise exception '반응을 확인해 주세요.'; end if;
  if chosen is distinct from (select r.emoji from app_private.v16_moment_reactions r
    where (r.moment,r.person)=(m.id,who)) then
    perform app_private.limit_action(who,'v16_moment_react',30);
    if chosen is null then
      delete from app_private.v16_moment_reactions r where (r.moment,r.person)=(m.id,who);
    else
      insert into app_private.v16_moment_reactions(moment,person,emoji) values(m.id,who,chosen)
        on conflict(moment,person) do update set emoji=excluded.emoji;
    end if;
    update public.messages as chat set body=chat.body where chat.id=m.message;
  end if;
  return jsonb_build_object('reactions',app_private.v16_moment_reactions_for(who,m));
exception when invalid_text_representation then raise exception '사진 요청을 확인해 주세요.';
end $$;
revoke all on function public.group_moments(text,jsonb) from public,anon;
grant execute on function public.group_moments(text,jsonb) to authenticated;

-- Only the Edge function can attest that a checked immutable object exists. A receipt,
-- message and optional mission credit commit together under the existing state lock.
create function public.v16_moment_media(actor uuid,wanted_room uuid,wanted_id uuid,operation text,
  note text default null,mission_id text default null,digest text default null) returns jsonb
language plpgsql security definer set search_path='' as $$
declare m app_private.v16_moments; receipt uuid; now_at timestamptz;
begin
  if operation not in ('read','eligible') then perform app_private.lock_state(); end if;
  now_at:=app_private.clock();
  if operation='cleanup' then
    with stale as (
      select id from app_private.v16_moments x where x.cleaned_at is null
        and (x.state='PENDING' and x.reserved_at<now_at-interval '48 hours'
          or x.state='PUBLISHED' and (x.author is null or not exists(select 1 from public.groups g where g.id=x.room)))
      order by reserved_at,id limit 100
    )
    update app_private.v16_moments x set state='DELETED',deleted_at=now_at,caption=null,mission=null
      where x.id in (select id from stale);
    return (select coalesce(jsonb_agg(jsonb_build_object('room',x.room,'id',x.id)),'[]'::jsonb)
      from (select x.room,x.id from app_private.v16_moments x where x.state='DELETED' and x.cleaned_at is null
        and x.deleted_at<now_at-interval '1 hour' order by x.deleted_at,x.id limit 100) x);
  end if;
  if operation='cleaned' then
    update app_private.v16_moments x set cleaned_at=now_at
      where (x.room,x.id)=(wanted_room,wanted_id) and x.state='DELETED'
        and x.deleted_at<now_at-interval '1 hour';
    return jsonb_build_object('allowed',found);
  end if;
  if actor is null or wanted_room is null or wanted_id is null then return jsonb_build_object('allowed',false); end if;
  select * into m from app_private.v16_moments x where x.id=wanted_id;
  if operation='read' then
    return jsonb_build_object('allowed',m.room=wanted_room and app_private.v16_moment_visible(actor,m));
  end if;
  if m.id is not null and (m.room,m.author) is distinct from (wanted_room,actor) then
    return jsonb_build_object('allowed',false);
  end if;
  if operation in ('delete','discard') then
    if operation='discard' and m.state='PUBLISHED' then
      return jsonb_build_object('allowed',false,'code','CONFLICT');
    end if;
    if m.id is null then
      if not app_private.v16_moment_enabled(actor,wanted_room) then return jsonb_build_object('allowed',false); end if;
      -- An explicit discard may beat the first reserve on another device.
      insert into app_private.v16_moments(id,room,author,fingerprint,state,deleted_at)
        values(wanted_id,wanted_room,actor,repeat('0',64),'DELETED',now_at);
    elsif not app_private.active(actor) then
      return jsonb_build_object('allowed',false);
    elsif m.state<>'DELETED' then
      update app_private.v16_moments set state='DELETED',deleted_at=now_at,caption=null,mission=null where id=m.id;
      delete from app_private.v16_moment_reactions where moment=m.id;
      if m.message is not null then perform app_private.bump_friend_room(m.room); end if;
    end if;
    return jsonb_build_object('allowed',true,'state','DELETED','messageId',m.message);
  end if;
  if not app_private.v16_moment_enabled(actor,wanted_room) or not app_private.open_group(wanted_room)
    or m.state='DELETED' then
    return jsonb_build_object('allowed',false);
  end if;
  if operation='eligible' then return jsonb_build_object('allowed',true); end if;
  if digest is null or digest!~'^[0-9a-f]{64}$' or length(note)>300
    or mission_id not in ('right-now','favorite-place','favorite-food','recent-activity','weekend','my-taste','first-meeting') then
    return jsonb_build_object('allowed',false,'code','INVALID');
  end if;
  if m.id is not null and (m.fingerprint,m.caption,m.mission) is distinct from (digest,note,mission_id) then
    return jsonb_build_object('allowed',false,'code','CONFLICT');
  end if;
  if m.state='PUBLISHED' and operation in ('reserve','finalize') then
    return jsonb_build_object('allowed',true,'state',m.state,'messageId',m.message);
  end if;
  if operation='reserve' then
    if m.id is null then
      perform app_private.limit_action(actor,'v16_moment_upload',10);
      insert into app_private.v16_moments(id,room,author,caption,mission,fingerprint)
        values(wanted_id,wanted_room,actor,note,mission_id,digest);
    end if;
    return jsonb_build_object('allowed',true,'state','PENDING','messageId',null);
  end if;
  if operation='finalize' and m.state='PENDING' then
    insert into public.messages(group_id,author,body,kind,created_at)
      values(m.room,m.author,'사진을 공유했어요.','MOMENT',now_at) returning id into receipt;
    update app_private.v16_moments set state='PUBLISHED',message=receipt,published_at=now_at where id=m.id;
    if m.mission is not null and app_private.v15_room(m.room)
      and not exists(select 1 from app_private.friend_points credit
        join app_private.v16_moments earlier on earlier.message=credit.reference
        where credit.owner=actor and credit.reason='v15_mission' and earlier.fingerprint=m.fingerprint) then
      perform app_private.v15_credit_record(m.author,'v15_mission','mission:'||m.mission,
        app_private.v15_credit_value('v15_mission'),receipt,m.room);
    end if;
    return jsonb_build_object('allowed',true,'state','PUBLISHED','messageId',receipt);
  end if;
  return jsonb_build_object('allowed',false,'code','CONFLICT');
end $$;

revoke all on function app_private.v16_moment_enabled(uuid,uuid),
  app_private.v16_moment_visible(uuid,app_private.v16_moments),
  app_private.v16_moment_message_visible(uuid,uuid),
  app_private.v16_moment_reactions_for(uuid,app_private.v16_moments),
  public.v16_moment_media(uuid,uuid,uuid,text,text,text,text) from public,anon,authenticated;
grant execute on function public.v16_moment_media(uuid,uuid,uuid,text,text,text,text) to service_role;

-- Only eligible group members can report an accessible Moment. Report status
-- changes invalidate the reporter's cached pages.
create function app_private.v16_moment_check_report() returns trigger
language plpgsql set search_path='' as $$
begin
  if exists(select 1 from app_private.v16_moments m where m.message=new.target_message)
    and not app_private.v16_moment_message_visible(new.reporter,new.target_message) then
    raise exception '신고 대상을 확인해 주세요.';
  end if;
  return new;
end $$;
create trigger v16_moment_check_report before insert on public.reports
  for each row when (new.target_message is not null) execute function app_private.v16_moment_check_report();

create function app_private.v16_moment_report_changed() returns trigger
language plpgsql set search_path='' as $$
begin
  if exists(select 1 from app_private.v16_moments m where m.message=new.target_message) then
    insert into public.chat_policy_revisions as r(viewer) values(new.reporter)
      on conflict(viewer) do update set revision=r.revision+1;
  end if;
  return new;
end $$;
create trigger v16_moment_report_changed after insert or update of status on public.reports
  for each row when (new.target_message is not null) execute function app_private.v16_moment_report_changed();
revoke all on function app_private.v16_moment_check_report(),app_private.v16_moment_report_changed()
  from public,anon,authenticated;

-- Preserve existing chat validation and add visible same-room Moment replies.
create or replace function app_private.groups_action(uid uuid,action text,body jsonb) returns jsonb
language plpgsql set search_path='' as $$
declare gid uuid; request_token uuid; receipt uuid; wanted_reply uuid; prompt_id uuid; result jsonb; earned jsonb;
begin
  if action is null or action not in ('send_message','leave_group') then
    return app_private.groups_action_before_conversation(uid,action,body);
  end if;
  gid:=(body->>'groupId')::uuid;
  if not exists(select 1 from app_private.friend_group_matches where room=gid) then
    return app_private.groups_action_before_conversation(uid,action,body);
  end if;
  if action='leave_group' then
    result:=app_private.groups_action_before_conversation(uid,action,body);
    perform app_private.friend_engagement_sync(gid);
    return result;
  end if;
  if not app_private.friend_intro_complete(uid,gid) then
    raise exception '멤버 소개를 모두 확인하면 채팅에 참여할 수 있어요.';
  end if;
  if not app_private.friend_room(uid,gid) or not app_private.open_group(gid) then
    raise exception '현재 그룹에 메시지를 보낼 수 없어요.';
  end if;
  request_token:=(body->>'clientId')::uuid;
  wanted_reply:=(body->>'replyId')::uuid;
  prompt_id:=(body->>'promptId')::uuid;
  if wanted_reply is not null and not exists(select 1 from public.messages m where (m.group_id,m.id)=(gid,wanted_reply)
    and (m.kind='TEXT' or m.kind='MOMENT' and app_private.v16_moment_message_visible(uid,m.id)) and m.author is not null and app_private.active(m.author)
    and m.created_at>=app_private.group_chat_since(uid,gid) and app_private.friend_group_chat_pair(uid,m.author,gid))
    then raise exception '이 메시지에는 답장할 수 없어요.'; end if;
  if request_token is not null then
    select s.message into receipt from app_private.friend_conversation_sends s where (s.room,s.sender,s.token)=(gid,uid,request_token);
  end if;
  if receipt is null then
    result:=app_private.groups_action_before_conversation(uid,action,body);
    receipt:=(result->>'id')::uuid;
    if request_token is not null then insert into app_private.friend_conversation_sends(room,sender,token,message)
      values(gid,uid,request_token,receipt); end if;
    if prompt_id is not null then
      update app_private.friend_conversation_prompt_views v set answered_at=app_private.clock()
      from app_private.friend_conversation_prompts p
      where (p.id,p.room,v.viewer)=(prompt_id,gid,uid) and v.prompt=p.id and v.shown_at is not null and v.answered_at is null
        and v.dismissed_at is null;
      if found then perform app_private.event(uid,'friend_conversation_prompt_answered',prompt_id); end if;
    end if;
  end if;
  select coalesce(jsonb_agg(jsonb_build_object('reason',p.reason,'delta',p.delta) order by p.created_at,p.id),'[]'::jsonb)
    into earned from app_private.friend_points p where p.owner=uid and p.room=gid and p.reference=receipt
      and p.delta>0 and p.reversed is null and p.reason in ('first','restart','reply','exchange');
  return jsonb_build_object('id',receipt,'rewards',earned);
exception when invalid_text_representation then raise exception '메시지 요청을 확인해 주세요.';
end $$;

create or replace function app_private.messages_for(uid uuid,gid uuid,before_at timestamptz,before_id uuid) returns jsonb
language sql stable set search_path='' as $$
  select coalesce(jsonb_agg(jsonb_build_object('id',x.id,'author',x.author,'name',p.nickname,'text',x.body,
    'activityId',x.activity_id,'replyId',reply.id,'replyText',reply.body,'replyName',original.nickname,'kind',x.kind,
    'createdAt',x.created_at,'replyMomentId',reply_moment.id,
    'moment',case when x.moment_id is not null then jsonb_build_object(
      'id',moment.id,'caption',moment.caption,'missionId',moment.mission,
      'reactions',app_private.v16_moment_reactions_for(uid,moment)) end)
    order by x.created_at,x.id),'[]'::jsonb)
  from (select chat.*,media.id moment_id from public.messages chat
    left join app_private.v16_moments media on media.message=chat.id
    where chat.group_id=gid and chat.created_at>=app_private.group_chat_since(uid,gid)
      and app_private.friend_group_chat_pair(uid,chat.author,gid)
      and (chat.kind<>'MOMENT' or app_private.v16_moment_visible(uid,media))
      and (before_at is null or (chat.created_at,chat.id)<(before_at,before_id))
    order by chat.created_at desc,chat.id desc limit 60) x
  left join app_private.v16_moments moment on moment.id=x.moment_id
  left join public.profiles p on p.user_id=x.author
  left join public.messages reply on reply.id=x.reply_id and reply.created_at>=app_private.group_chat_since(uid,gid)
    and reply.author is not null and app_private.active(reply.author) and app_private.friend_group_chat_pair(uid,reply.author,gid)
    and (reply.kind<>'MOMENT' or app_private.v16_moment_message_visible(uid,reply.id))
  left join app_private.v16_moments reply_moment on reply_moment.message=reply.id
  left join public.profiles original on original.user_id=reply.author
  where public.can_read_group_chat(gid)
$$;

-- Group-list previews and unread counts follow the same photo visibility as chat.
create or replace function app_private.group_card_v11(uid uuid,gid uuid) returns jsonb language sql stable set search_path = '' as $$
  select jsonb_build_object('id',g.id,'name',g.name,'description',g.description,'creator',g.creator,
    'friendGroup',exists(select 1 from app_private.friend_group_matches f where f.room=g.id),
    'status',case when g.status not in ('DISBANDED','EXPIRED') and g.first_verified_at is null and g.deadline<=app_private.clock() then 'EXPIRED' else g.status end,
    'deadline',g.deadline,'activatedAt',g.activated_at,'canChat',app_private.open_group(gid),
    'memberCount',app_private.member_count(gid),
    'pendingCount',(select count(*) from public.group_invitations i where i.group_id=gid and i.status='PENDING'),
    'declinedCount',(select count(*) from public.group_invitations i where i.group_id=gid and i.status='DECLINED'),
    'latestMessage',(select x.body from public.messages x where x.group_id=gid and public.can_read_group_chat(gid)
      and x.created_at>=app_private.group_chat_since(uid,gid) and app_private.friend_group_chat_pair(uid,x.author,gid)
      and (x.kind<>'MOMENT' or app_private.v16_moment_message_visible(uid,x.id))
      order by x.created_at desc,x.id desc limit 1),
    'latestAt',(select x.created_at from public.messages x where x.group_id=gid and public.can_read_group_chat(gid)
      and x.created_at>=app_private.group_chat_since(uid,gid) and app_private.friend_group_chat_pair(uid,x.author,gid)
      and (x.kind<>'MOMENT' or app_private.v16_moment_message_visible(uid,x.id))
      order by x.created_at desc,x.id desc limit 1),
    'members',coalesce((select jsonb_agg(jsonb_build_object('id',p.user_id,'nickname',p.nickname) order by m.joined_at)
      from public.group_members m join public.profiles p using(user_id)
      where m.group_id=gid and m.left_at is null and app_private.journey_member_visible(uid,p.user_id,gid)),'[]'::jsonb),
    'unread',(select count(*) from public.messages x join public.group_members m on m.group_id=x.group_id and m.user_id=uid
      where x.group_id=gid and x.author is distinct from uid and app_private.friend_group_chat_pair(uid,x.author,gid) and x.created_at>coalesce(m.last_read_at,m.joined_at)
        and (x.kind<>'MOMENT' or app_private.v16_moment_message_visible(uid,x.id))))
  from public.groups g where g.id=gid and app_private.member(uid,gid)
$$;
