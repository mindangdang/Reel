-- One authorization predicate and one history query for private reads and retries.
-- The previous compatibility chain built a second page before discarding it.
create function app_private.require_private_conversation(who uuid,cid uuid)
returns app_private.activity_introductions language plpgsql stable set search_path='' as $$
declare i app_private.activity_introductions;
begin
  if not coalesce(app_private.active(who),false) then
    raise exception using errcode='42501',message='가입 및 인증을 완료해 주세요.'; end if;
  select * into i from app_private.activity_introductions where id=cid;
  if i.id is null or i.state<>'ACCEPTED'
    or not coalesce(app_private.activity_introduction_readable(i,who),false)
    or not app_private.socialing_safe_pair(i.sender,i.recipient) then
    raise exception using errcode='PT403',message='열 수 없는 대화예요.',detail='relationship_unavailable'; end if;
  return i;
end $$;
revoke all on function app_private.require_private_conversation(uuid,uuid)
  from public,anon,authenticated,service_role;

create or replace function app_private.v174_private_post(who uuid,body jsonb) returns jsonb
language plpgsql set search_path='' as $$
declare
  cid uuid; content text; token uuid; i app_private.activity_introductions;
  existing app_private.activity_conversation_posts; inserted app_private.activity_conversation_posts;
  now_at timestamptz:=app_private.clock();
begin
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
  perform app_private.lock_state();
  i:=app_private.require_private_conversation(who,cid);
  if token is not null then
    select * into existing from app_private.activity_conversation_posts p
    where (p.author,p.scope,p.context_id,p.client_id)=(who,'private',cid,token);
    if existing.id is not null then
      if existing.body<>content then
        raise exception using message='같은 전송 ID로 다른 메시지를 보낼 수 없어요.', errcode='PT409',detail='operation_conflict'; end if;
      return jsonb_build_object('id',existing.id,'clientId',token,
        'createdAt',existing.created_at,'duplicate',true);
    end if;
  end if;
  perform app_private.limit_action(who,'activity_connection_write',45);
  if (select count(*) from app_private.activity_conversation_posts where author=who
    and created_at>=now_at-interval '1 hour')>=20 then
    raise exception using message='잠시 후 다시 보내 주세요.',errcode='PT429',detail='rate_limited'; end if;
  insert into app_private.activity_conversation_posts(author,scope,context_id,body,created_at,client_id)
    values(who,'private',cid,content,now_at,token)
    returning * into inserted;
  if token is null then return 'true'::jsonb; end if;
  return jsonb_build_object('id',inserted.id,'clientId',token,
    'createdAt',inserted.created_at,'duplicate',false);
end $$;

create or replace function app_private.v174_private_conversation(who uuid,body jsonb) returns jsonb
language plpgsql set search_path='' as $$
declare
  cid uuid; before_at timestamptz; before_id uuid; i app_private.activity_introductions; page jsonb;
  oldest_at timestamptz; oldest_id uuid; more boolean;
begin
  if jsonb_typeof(body) is distinct from 'object' or length(body::text)>2600 then
    raise exception using errcode='22023',message='요청 내용을 확인해 주세요.'; end if;
  if (body->>'beforeAt' is null)<>(body->>'beforeId' is null) then
    raise exception '대화 페이지를 확인해 주세요.'; end if;
  begin
    cid:=(body->>'context')::uuid;
    before_at:=(body->>'beforeAt')::timestamptz;
    before_id:=(body->>'beforeId')::uuid;
  exception when invalid_text_representation or datetime_field_overflow then
    raise exception '대화 페이지를 확인해 주세요.';
  end;
  i:=app_private.require_private_conversation(who,cid);
  perform app_private.limit_action(who,'activity_conversation_read',120);
  with fetched as (
    select m.id,m.body,m.author,m.created_at,m.client_id,p.nickname
    from app_private.activity_conversation_posts m
    join public.profiles p on p.user_id=m.author
    where (m.scope,m.context_id)=('private',cid) and app_private.active(m.author)
      and (m.author=who or not app_private.discovery_blocked(who,m.author))
      and (before_at is null or (m.created_at,m.id)<(before_at,before_id))
    order by m.created_at desc,m.id desc limit 51
  ), page_rows as (select * from fetched order by created_at desc,id desc limit 50)
  select coalesce(jsonb_agg(jsonb_build_object('id',q.id,'text',q.body,'nickname',q.nickname,
      'mine',q.author=who,'role',null,'createdAt',q.created_at,'clientId',case when q.author=who then q.client_id end)
      order by q.created_at,q.id),'[]'::jsonb),
    (select count(*)>50 from fetched),
    (select q2.created_at from page_rows q2 order by q2.created_at,q2.id limit 1),
    (select q3.id from page_rows q3 order by q3.created_at,q3.id limit 1)
  into page,more,oldest_at,oldest_id
  from page_rows q;
  update public.notifications n set read_at=app_private.clock()
  where n.user_id=who and n.read_at is null and private_post in (
    select (post->>'id')::uuid from jsonb_array_elements(page) post);
  return jsonb_build_object('context',app_private.activity_introduction_view(i,who),'posts',page,'hasMore',more,
    'nextCursor',case when more then jsonb_build_object(
      'beforeAt',oldest_at,'beforeId',oldest_id) end);
end $$;
