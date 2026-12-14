-- A completed shared activity, previously accepted relationship, or mutually accepted external link is required.
create function app_private.socialing_relationship_allowed(a uuid,b uuid) returns boolean
language sql stable set search_path='' as $$
  select coalesce(a<>b and app_private.socialing_safe_pair(a,b) and app_private.active(a) and app_private.active(b) and (
    app_private.met(a,b)
    or exists(select 1 from app_private.v7_participants x join app_private.v7_participants y using(proposal_id)
      join app_private.v7_proposals p on p.id=x.proposal_id
      where x.user_id=a and y.user_id=b and p.ends_at<=app_private.clock()
        and app_private.v7_verified_attendee(p.id,a) and app_private.v7_verified_attendee(p.id,b))
    or exists(select 1 from app_private.experience_attendance x join app_private.experience_attendance y using(session)
      join app_private.experience_sessions s on s.id=x.session
      where x.uid=a and y.uid=b and x.source='HOST' and y.source='HOST' and s.ends_at<=app_private.clock())
    or exists(select 1 from app_private.activity_introductions i where
      (i.sender,i.recipient) in ((a,b),(b,a)) and i.state='ACCEPTED')
    or exists(select 1 from app_private.joint_experience_requests i where
      (i.sender,i.recipient) in ((a,b),(b,a)) and (i.state in ('ACCEPTED','CONFIRMED') or i.engagement_accepted_at is not null))
    or exists(select 1 from app_private.socialing_units u where u.paired and u.token_hash is not null
      and (u.owner,u.partner) in ((a,b),(b,a)))
  ),false)
$$;

create or replace function app_private.socialing_peer_allowed(who uuid,peer uuid) returns boolean
language sql stable set search_path='' as $$
  select app_private.socialing_relationship_allowed(who,peer)
$$;

create function app_private.socialing_relationship_write() returns trigger
language plpgsql set search_path='' as $$
begin
  if tg_op='UPDATE' and (new.state<>'ACCEPTED' or old.state=new.state) then return new; end if;
  if not app_private.socialing_relationship_allowed(new.sender,new.recipient) then
    raise exception '공동 활동 참석이 확인되지 않은 상대에게는 개인 요청을 보낼 수 없어요.';
  end if;
  return new;
end $$;

create trigger socialing_introduction_write before insert or update of state on app_private.activity_introductions
  for each row execute function app_private.socialing_relationship_write();
create trigger socialing_joint_write before insert or update of state on app_private.joint_experience_requests
  for each row execute function app_private.socialing_relationship_write();

create function app_private.socialing_direct_write() returns trigger
language plpgsql set search_path='' as $$
begin
  if not app_private.socialing_relationship_allowed(new.host,new.direct_peer) then
    raise exception '공동 활동 참석이 확인되지 않은 상대에게는 개인 요청을 보낼 수 없어요.';
  end if;
  return new;
end $$;

create trigger socialing_direct_proposal before insert on app_private.v7_proposals
  for each row when (new.direct_peer is not null) execute function app_private.socialing_direct_write();

alter function app_private.friend_group_status(uuid) rename to friend_group_status_before_experience;
create function app_private.friend_group_status(who uuid) returns jsonb
language sql stable set search_path='' as $$
  select jsonb_set(s.value,'{members}',(select coalesce(jsonb_agg(m.item||
    jsonb_build_object('relationshipAllowed',app_private.socialing_relationship_allowed(who,(m.item->>'id')::uuid))
    order by m.position),'[]') from jsonb_array_elements(s.value->'members') with ordinality m(item,position)))
  from (select app_private.friend_group_status_before_experience(who) value) s
$$;

create or replace function app_private.friend_point_policy() returns jsonb
language sql immutable set search_path='' as $$
  select '{
    "version":4,"dailyCap":20,
    "delta":{"welcome":10,"first":5,"restart":3,"reply":1,"exchange":2,"proposal":3,"vote":1,
      "confirmed":5,"attended":5,"interest":0,"pair":0,"program":0,"recall":0,"mission":2,"activity_credit":-2},
    "missions":[
      {"id":"interests","title":"네 명의 공통점 찾기","hint":"좋아하는 음식, 음악이나 활동을 세 가지 알려 주세요.","hours":72},
      {"id":"plan","title":"이번 만남에서 가장 기대되는 것","hint":"첫 만남에서 함께 하고 싶은 일을 하나 알려 주세요.","hours":72},
      {"id":"question","title":"두 팀의 밸런스 게임","hint":"두 가지 선택이 있는 가벼운 질문을 그룹에 남겨 주세요.","hours":72}
    ]
  }'::jsonb
$$;

revoke all on function app_private.socialing_relationship_allowed(uuid,uuid),app_private.socialing_relationship_write(),
  app_private.socialing_direct_write(),app_private.friend_group_status(uuid) from public,anon,authenticated;

-- The directory stays visible under its existing disclosure policy. Personal actions use the same write policy.
alter function public.activity_connections(text,jsonb) set schema app_private;
alter function app_private.activity_connections(text,jsonb) rename to activity_connections_before_experience;
create function public.activity_connections(action text, body jsonb default '{}') returns jsonb
language plpgsql security definer set search_path='' as $$
declare result jsonb; field text; cards jsonb;
begin
  result:=app_private.activity_connections_before_experience(action,body);
  if action='board' and result->'open'='true'::jsonb then
    foreach field in array array['recommended','people','saved'] loop
      select coalesce(jsonb_agg(card.item||jsonb_build_object('relationshipAllowed',
        app_private.socialing_relationship_allowed(auth.uid(),(card.item->>'id')::uuid)) order by card.position),'[]')
        into cards from jsonb_array_elements(result->field) with ordinality card(item,position);
      result:=jsonb_set(result,array[field],cards);
    end loop;
  end if;
  return result;
end $$;
revoke all on function app_private.activity_connections_before_experience(text,jsonb),
  public.activity_connections(text,jsonb) from public,anon,authenticated;
grant execute on function public.activity_connections(text,jsonb) to authenticated;
