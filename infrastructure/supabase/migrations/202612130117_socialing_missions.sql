create or replace function app_private.friend_point_policy() returns jsonb
language sql immutable set search_path='' as $$
  select '{
    "version":3,"dailyCap":20,
    "delta":{"welcome":10,"first":5,"restart":3,"reply":1,"exchange":2,"proposal":3,"vote":1,
      "confirmed":5,"attended":5,"interest":-5,"pair":0,"program":-5,"recall":-5,"mission":2},
    "missions":[
      {"id":"interests","title":"취향 세 가지 소개하기","hint":"좋아하는 음식, 음악이나 여가 활동을 알려 주세요.","hours":72},
      {"id":"plan","title":"이번 활동에서 하고 싶은 것","hint":"첫 만남에서 함께 하고 싶은 일을 하나 알려 주세요.","hours":72},
      {"id":"question","title":"상대 팀에게 질문하기","hint":"편하게 답할 수 있는 질문을 하나 남겨 주세요.","hours":72}
    ]
  }'::jsonb
$$;

create function public.socialing_missions(action text,body jsonb default '{}') returns jsonb
language plpgsql security definer set search_path='' as $$
declare who uuid:=auth.uid(); gid uuid; policy jsonb:=app_private.friend_point_policy(); active_at timestamptz;
  selected jsonb; mission_id text; message text; normalized text; receipt uuid; message_at timestamptz;
begin
  if not app_private.active(who) or action is null or action not in ('list','complete')
    or jsonb_typeof(body) is distinct from 'object' or length(body::text)>1500 then
    raise exception '소개 미션을 확인해 주세요.';
  end if;
  gid:=(body->>'room')::uuid;
  if action='complete' then perform app_private.lock_state(); end if;
  select e.activated_at into active_at
    from app_private.friend_group_engagement e join app_private.friend_group_matches m on m.room=e.room
    join app_private.socialing_matches s on s.match=m.id and s.refined where e.room=gid;
  if active_at is null or not app_private.friend_room(who,gid) or not app_private.friend_intro_complete(who,gid) then
    if action='list' then return '[]'; end if;
    raise exception '그룹원 소개를 확인한 뒤 미션에 참여할 수 있어요.';
  end if;
  if action='complete' then
    perform app_private.limit_action(who,'socialing_mission',10);
    mission_id:=body->>'mission';
    select x into selected from jsonb_array_elements(policy->'missions') x where x->>'id'=mission_id;
    if selected is null or app_private.clock()>=active_at+make_interval(hours=>(selected->>'hours')::int) then
      raise exception '기한이 남은 미션을 선택해 주세요.';
    end if;
    if exists(select 1 from app_private.friend_points where owner=who and dedupe='mission:'||mission_id) then
      raise exception '이미 크레딧을 받은 미션이에요.';
    end if;
    message:=btrim(body->>'message');
    normalized:=app_private.friend_normalize_chat(message);
    if message is null or length(message)>300 or length(normalized)<12 or normalized ~ '^(.)\1+$' or exists(
      select 1 from app_private.friend_points p join public.messages m on m.id=p.reference
      where p.owner=who and p.reason='mission' and app_private.friend_normalize_chat(m.body)=normalized) then
      raise exception '내 이야기나 질문을 12자 이상 새로 작성해 주세요.';
    end if;
    receipt:=(app_private.groups_action(who,'send_message',jsonb_build_object(
      'groupId',gid,'text',message))->>'id')::uuid;
    if receipt is null then raise exception '미션 메시지를 다시 확인해 주세요.'; end if;
    if not app_private.friend_points_record(who,'mission','mission:'||mission_id,receipt,gid) then
      raise exception '오늘 획득할 수 있는 크레딧을 모두 받았어요.';
    end if;
  end if;
  message_at:=app_private.clock();
  return (select coalesce(jsonb_agg(x- 'hours'||jsonb_build_object(
    'reward',(policy->'delta'->>'mission')::int,
    'expiresAt',active_at+make_interval(hours=>(x->>'hours')::int),
    'expired',message_at>=active_at+make_interval(hours=>(x->>'hours')::int),
    'completed',exists(select 1 from app_private.friend_points where owner=who and dedupe='mission:'||(x->>'id'))
  )),'[]') from jsonb_array_elements(policy->'missions') x);
end $$;

revoke all on function public.socialing_missions(text,jsonb) from public,anon,authenticated;
grant execute on function public.socialing_missions(text,jsonb) to authenticated;
