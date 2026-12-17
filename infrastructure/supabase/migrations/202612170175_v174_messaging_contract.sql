-- V17.4 Phase 1: server messaging contracts.
-- Private posts gain a stable client identity with an authoritative ack,
-- cursor pagination, and a content-free authorized revision signal. Group
-- sends dedupe in every room and reject conflicting payload reuse. Existing
-- authorization, rate limits, rewards and push triggers are preserved.

-- Private message identity. Historical rows keep client_id null.
alter table app_private.activity_conversation_posts add column client_id uuid;
create unique index activity_conversation_client_id
  on app_private.activity_conversation_posts(author,scope,context_id,client_id)
  where client_id is not null;
create index activity_conversation_cursor
  on app_private.activity_conversation_posts(scope,context_id,created_at desc,id desc);
drop index app_private.activity_conversation_recent;

-- Group send payload fingerprint for conflict detection. Legacy rows null.
alter table app_private.friend_conversation_sends add column request_hash text;

-- Content-free private-conversation revision signal on the existing
-- own-row RLS + Realtime table. A separate counter keeps message sync from
-- triggering the client's full privacy reset.
alter table public.chat_policy_revisions
  add column private_revision bigint not null default 0;

create function app_private.bump_private_revision(viewer_id uuid) returns void
language sql set search_path='' as $$
  insert into public.chat_policy_revisions as r(viewer,private_revision) values(viewer_id,1)
  on conflict(viewer) do update set private_revision=r.private_revision+1
$$;
revoke all on function app_private.bump_private_revision(uuid)
  from public,anon,authenticated,service_role;

create function app_private.private_post_revision() returns trigger
language plpgsql set search_path='' as $$
declare peer uuid;
begin
  select case when i.sender=new.author then i.recipient else i.sender end into peer
  from app_private.activity_introductions i where i.id=new.context_id;
  perform app_private.bump_private_revision(new.author);
  if peer is not null then perform app_private.bump_private_revision(peer); end if;
  return new;
end $$;
create trigger private_post_revision after insert on app_private.activity_conversation_posts
  for each row when (new.scope='private') execute function app_private.private_post_revision();
revoke all on function app_private.private_post_revision()
  from public,anon,authenticated,service_role;

create function app_private.introduction_state_revision() returns trigger
language plpgsql set search_path='' as $$
begin
  perform app_private.bump_private_revision(new.sender);
  perform app_private.bump_private_revision(new.recipient);
  return new;
end $$;
create trigger introduction_state_revision after update of state
  on app_private.activity_introductions
  for each row when (old.state is distinct from new.state)
  execute function app_private.introduction_state_revision();
revoke all on function app_private.introduction_state_revision()
  from public,anon,authenticated,service_role;

create function app_private.account_status_revision() returns trigger
language plpgsql set search_path='' as $$
begin
  perform app_private.bump_private_revision(new.user_id);
  return new;
end $$;
create trigger account_status_revision after update of status
  on public.private_user_data
  for each row when (old.status is distinct from new.status)
  execute function app_private.account_status_revision();
revoke all on function app_private.account_status_revision()
  from public,anon,authenticated,service_role;

-- Duplicate private posts can no longer exist through the idempotent path;
-- keep the inbox insert conflict-safe regardless.
create or replace function app_private.push_private_post() returns trigger
language plpgsql set search_path='' as $$
begin
  insert into public.notifications(user_id,title,body,path,created_at,private_post)
  select peer.uid,'새 개인 메시지','앱에서 새 메시지를 확인해 주세요.',
    '/activity-conversation/'||i.id||'?scope=private',new.created_at,new.id
  from app_private.activity_introductions i
  cross join lateral (select case when i.sender=new.author then i.recipient else i.sender end uid) peer
  where i.id=new.context_id and i.state='ACCEPTED' and new.author in (i.sender,i.recipient)
    and app_private.activity_introduction_readable(i,peer.uid)
    and app_private.socialing_safe_pair(new.author,peer.uid)
  on conflict(private_post) where private_post is not null do nothing;
  return new;
end $$;
revoke all on function app_private.push_private_post()
  from public,anon,authenticated,service_role;

-- Private post with stable client identity. Authorization is checked before
-- any dedupe return; a retry consumes no rate limit and inserts nothing.
create function app_private.v174_private_post(who uuid,body jsonb) returns jsonb
language plpgsql set search_path='' as $$
declare
  cid uuid; content text; token uuid; i app_private.activity_introductions;
  existing app_private.activity_conversation_posts; inserted app_private.activity_conversation_posts;
  now_at timestamptz:=app_private.clock();
begin
  if not coalesce(app_private.active(who),false) then
    raise exception '가입 및 인증을 완료해 주세요.'; end if;
  if jsonb_typeof(body) is distinct from 'object' or length(body::text)>2600 then
    raise exception '요청 내용을 확인해 주세요.'; end if;
  begin
    cid:=(body->>'context')::uuid;
    token:=(body->>'clientId')::uuid;
  exception when invalid_text_representation then
    raise exception '메시지 요청을 확인해 주세요.';
  end;
  content:=btrim(coalesce(body->>'text',''));
  if length(content) not between 1 and 400 then
    raise exception '활동 대화 요청을 확인해 주세요.'; end if;
  select * into i from app_private.activity_introductions where id=cid;
  if i.id is null or i.state<>'ACCEPTED'
    or not coalesce(app_private.activity_introduction_readable(i,who),false) then
    raise exception '열 수 없는 대화예요.'; end if;
  if token is not null then
    select * into existing from app_private.activity_conversation_posts p
    where (p.author,p.scope,p.context_id,p.client_id)=(who,'private',cid,token);
    if existing.id is not null then
      if existing.body<>content then
        raise exception '같은 전송 ID로 다른 메시지를 보낼 수 없어요.'; end if;
      return jsonb_build_object('id',existing.id,'clientId',token,
        'createdAt',existing.created_at,'duplicate',true);
    end if;
  end if;
  perform app_private.lock_state();
  perform app_private.limit_action(who,'activity_connection_write',45);
  -- Re-check authorization after the lock, mirroring the legacy path.
  select * into i from app_private.activity_introductions where id=cid;
  if i.id is null or i.state<>'ACCEPTED'
    or not coalesce(app_private.activity_introduction_readable(i,who),false) then
    raise exception '열 수 없는 대화예요.'; end if;
  if token is not null then
    select * into existing from app_private.activity_conversation_posts p
    where (p.author,p.scope,p.context_id,p.client_id)=(who,'private',cid,token);
    if existing.id is not null then
      if existing.body<>content then
        raise exception '같은 전송 ID로 다른 메시지를 보낼 수 없어요.'; end if;
      return jsonb_build_object('id',existing.id,'clientId',token,
        'createdAt',existing.created_at,'duplicate',true);
    end if;
  end if;
  if (select count(*) from app_private.activity_conversation_posts where author=who
    and created_at>=now_at-interval '1 hour')>=20 then
    raise exception '잠시 후 다시 보내 주세요.'; end if;
  insert into app_private.activity_conversation_posts(author,scope,context_id,body,created_at,client_id)
    values(who,'private',cid,content,now_at,token)
    on conflict(author,scope,context_id,client_id) where client_id is not null do nothing
    returning * into inserted;
  if inserted.id is null then
    select * into existing from app_private.activity_conversation_posts p
    where (p.author,p.scope,p.context_id,p.client_id)=(who,'private',cid,token);
    if existing.body<>content then
      raise exception '같은 전송 ID로 다른 메시지를 보낼 수 없어요.'; end if;
    return jsonb_build_object('id',existing.id,'clientId',token,
      'createdAt',existing.created_at,'duplicate',true);
  end if;
  if token is null then return 'true'::jsonb; end if;
  return jsonb_build_object('id',inserted.id,'clientId',token,
    'createdAt',inserted.created_at,'duplicate',false);
end $$;
revoke all on function app_private.v174_private_post(uuid,jsonb)
  from public,anon,authenticated,service_role;

-- Private conversation read with cursor pagination. The decorated context
-- and latest page still come from the existing chain (which also marks the
-- returned latest messages read); older pages are queried here under the
-- same authorization the chain just enforced.
create function app_private.v174_private_conversation(who uuid,body jsonb) returns jsonb
language plpgsql set search_path='' as $$
declare
  cid uuid; before_at timestamptz; before_id uuid; result jsonb; page jsonb;
  page_count int; oldest_at timestamptz; oldest_id uuid; more boolean;
begin
  if (body->>'beforeAt' is null)<>(body->>'beforeId' is null) then
    raise exception '대화 페이지를 확인해 주세요.'; end if;
  begin
    cid:=(body->>'context')::uuid;
    before_at:=(body->>'beforeAt')::timestamptz;
    before_id:=(body->>'beforeId')::uuid;
  exception when invalid_text_representation or datetime_field_overflow then
    raise exception '대화 페이지를 확인해 주세요.';
  end;
  result:=app_private.activity_connections_before_push('conversation',body);
  update public.notifications n set read_at=app_private.clock()
  where n.user_id=who and n.read_at is null and private_post in (
    select (post->>'id')::uuid from jsonb_array_elements(result->'posts') post);
  if before_at is null then
    select coalesce(jsonb_agg(post || jsonb_build_object('clientId',p.client_id)
      order by (post->>'createdAt')::timestamptz,(post->>'id')::uuid),'[]'::jsonb),
      count(*)
    into page,page_count
    from jsonb_array_elements(result->'posts') post
    left join app_private.activity_conversation_posts p on p.id=(post->>'id')::uuid;
    if page_count>0 then
      oldest_at:=(page->0->>'createdAt')::timestamptz;
      oldest_id:=(page->0->>'id')::uuid;
      select exists(select 1 from app_private.activity_conversation_posts m
        where (m.scope,m.context_id)=('private',cid) and app_private.active(m.author)
          and (m.author=who or not app_private.discovery_blocked(who,m.author))
          and (m.created_at,m.id)<(oldest_at,oldest_id)) into more;
    else more:=false; end if;
    return result || jsonb_build_object('posts',page,'hasMore',more,
      'nextCursor',case when more then jsonb_build_object(
        'beforeAt',oldest_at,'beforeId',oldest_id) end);
  end if;
  with fetched as (
    select m.id,m.body,m.author,m.created_at,m.client_id,p.nickname
    from app_private.activity_conversation_posts m
    join public.profiles p on p.user_id=m.author
    where (m.scope,m.context_id)=('private',cid) and app_private.active(m.author)
      and (m.author=who or not app_private.discovery_blocked(who,m.author))
      and (m.created_at,m.id)<(before_at,before_id)
    order by m.created_at desc,m.id desc limit 51
  ), page_rows as (select * from fetched order by created_at desc,id desc limit 50)
  select coalesce(jsonb_agg(jsonb_build_object('id',q.id,'text',q.body,'nickname',q.nickname,
      'mine',q.author=who,'role',null,'createdAt',q.created_at,'clientId',q.client_id)
      order by q.created_at,q.id),'[]'::jsonb),
    (select count(*)>50 from fetched),
    (select q2.created_at from page_rows q2 order by q2.created_at,q2.id limit 1),
    (select q3.id from page_rows q3 order by q3.created_at,q3.id limit 1)
  into page,more,oldest_at,oldest_id
  from page_rows q;
  update public.notifications n set read_at=app_private.clock()
  where n.user_id=who and n.read_at is null and private_post in (
    select (post->>'id')::uuid from jsonb_array_elements(page) post);
  return result || jsonb_build_object('posts',page,'hasMore',more,
    'nextCursor',case when more then jsonb_build_object(
      'beforeAt',oldest_at,'beforeId',oldest_id) end);
end $$;
revoke all on function app_private.v174_private_conversation(uuid,jsonb)
  from public,anon,authenticated,service_role;

create or replace function public.activity_connections(action text,body jsonb default '{}') returns jsonb
language plpgsql security definer set search_path='' as $$
declare result jsonb;
begin
  if action='post' and body->>'scope'='private' then
    return app_private.v174_private_post(auth.uid(),body);
  end if;
  if action='conversation' and body->>'scope'='private' then
    return app_private.v174_private_conversation(auth.uid(),body);
  end if;
  result:=app_private.activity_connections_before_push(action,body);
  if action in ('report_post','report_introduction') then
    perform app_private.bump_private_revision(auth.uid());
  end if;
  return result;
end $$;
revoke all on function public.activity_connections(text,jsonb) from public,anon,service_role;
grant execute on function public.activity_connections(text,jsonb) to authenticated;

-- Group sends: dedupe in every room, conflict rejection, richer ack.
create or replace function app_private.groups_action(uid uuid,action text,body jsonb) returns jsonb
language plpgsql set search_path='' as $$
declare
  gid uuid; request_token uuid; receipt uuid; wanted_reply uuid; prompt_id uuid;
  result jsonb; earned jsonb; friend_room boolean; digest text; stored_hash text;
  sent_at timestamptz; duplicate boolean:=false; request_text text;
begin
  if action is null or action not in ('send_message','leave_group') then
    return app_private.groups_action_before_conversation(uid,action,body);
  end if;
  gid:=(body->>'groupId')::uuid;
  friend_room:=exists(select 1 from app_private.friend_group_matches where room=gid);
  if action='leave_group' then
    result:=app_private.groups_action_before_conversation(uid,action,body);
    if friend_room then perform app_private.friend_engagement_sync(gid); end if;
    return result;
  end if;
  if friend_room then
    if not app_private.friend_intro_complete(uid,gid) then
      raise exception '멤버 소개를 모두 확인하면 채팅에 참여할 수 있어요.';
    end if;
    if not app_private.friend_room(uid,gid) or not app_private.open_group(gid) then
      raise exception '현재 그룹에 메시지를 보낼 수 없어요.';
    end if;
  elsif not app_private.member(uid,gid) or not app_private.open_group(gid) then
    raise exception '현재 그룹에 메시지를 보낼 수 없어요.';
  end if;
  begin
    request_token:=(body->>'clientId')::uuid;
    wanted_reply:=(body->>'replyId')::uuid;
    prompt_id:=(body->>'promptId')::uuid;
  exception when invalid_text_representation then
    raise exception '메시지 요청을 확인해 주세요.';
  end;
  if friend_room and wanted_reply is not null and not exists(
    select 1 from public.messages m where (m.group_id,m.id)=(gid,wanted_reply)
    and (m.kind='TEXT' or m.kind='MOMENT' and app_private.v16_moment_message_visible(uid,m.id))
    and m.author is not null and app_private.active(m.author)
    and m.created_at>=app_private.group_chat_since(uid,gid)
    and app_private.friend_group_chat_pair(uid,m.author,gid))
    then raise exception '이 메시지에는 답장할 수 없어요.'; end if;
  request_text:=btrim(coalesce(body->>'text',''));
  digest:=encode(sha256(convert_to(
    request_text||'|'||coalesce(wanted_reply::text,'')
    ||'|'||coalesce(prompt_id::text,''),'UTF8')),'hex');
  if request_token is not null then
    perform pg_advisory_xact_lock(
      hashtextextended(gid::text||':'||uid::text||':'||request_token::text,21437));
    select s.message,s.request_hash into receipt,stored_hash
    from app_private.friend_conversation_sends s
    where (s.room,s.sender,s.token)=(gid,uid,request_token);
    if receipt is not null then
      if stored_hash is not null and stored_hash<>digest then
        raise exception '같은 전송 ID로 다른 메시지를 보낼 수 없어요.';
      end if;
      if stored_hash is null and exists(select 1 from public.messages m
        where m.id=receipt and (m.body<>request_text
          or m.reply_id is distinct from wanted_reply)) then
        raise exception '같은 전송 ID로 다른 메시지를 보낼 수 없어요.';
      end if;
      duplicate:=true;
    end if;
  end if;
  if receipt is null then
    result:=app_private.groups_action_before_conversation(uid,action,body);
    receipt:=(result->>'id')::uuid;
    if request_token is not null then
      insert into app_private.friend_conversation_sends(room,sender,token,message,request_hash)
        values(gid,uid,request_token,receipt,digest)
        on conflict(room,sender,token) do nothing;
    end if;
    if friend_room and prompt_id is not null then
      update app_private.friend_conversation_prompt_views v set answered_at=app_private.clock()
      from app_private.friend_conversation_prompts p
      where (p.id,p.room,v.viewer)=(prompt_id,gid,uid) and v.prompt=p.id and v.shown_at is not null
        and v.answered_at is null and v.dismissed_at is null;
      if found then perform app_private.event(uid,'friend_conversation_prompt_answered',prompt_id); end if;
    end if;
  end if;
  select m.created_at into sent_at from public.messages m where m.id=receipt;
  select coalesce(jsonb_agg(jsonb_build_object('reason',p.reason,'delta',p.delta)
      order by p.created_at,p.id),'[]'::jsonb)
    into earned from app_private.friend_points p
    where p.owner=uid and p.room=gid and p.reference=receipt
      and p.delta>0 and p.reversed is null
      and p.reason in ('first','restart','reply','exchange','v15_chat');
  return jsonb_build_object('id',receipt,'rewards',earned,'clientId',request_token,
    'createdAt',sent_at,'duplicate',duplicate);
exception when invalid_text_representation then
  raise exception '메시지 요청을 확인해 주세요.';
end $$;
revoke all on function app_private.groups_action(uuid,text,jsonb)
  from public,anon,authenticated,service_role;
