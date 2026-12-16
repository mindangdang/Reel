-- Use isolated integration fixture accounts. All changes roll back.
begin;
do $scenario$
<<fixture>>
declare
  host constant uuid:='10000000-0000-4000-8000-000000000001';
  first_friend constant uuid:='10000000-0000-4000-8000-000000000002';
  second_friend constant uuid:='10000000-0000-4000-8000-000000000003';
  third_friend constant uuid:='10000000-0000-4000-8000-000000000004';
  t timestamptz:=app_private.clock();
  venue_event constant uuid:='40000000-0000-4000-8000-000000000010';
  combination_activities constant jsonb:='[{"id":"cafe-study"},{"id":"cafe-tour"}]';
  base constant jsonb:='{"title":"검증용 카페 모임","status":"active","scope":"new","purpose":"hobby","intensity":3}';
  times jsonb:=jsonb_build_array(jsonb_build_object('start',t+interval '1 day','end',t+interval '1 day 2 hours'));
  primary_id uuid; secondary_id uuid; paused jsonb; input jsonb; search jsonb;
  entries jsonb; plan jsonb; group_id uuid:=gen_random_uuid(); i int;
begin
  assert not has_table_privilege('authenticated','app_private.user_intents','SELECT');
  assert not has_table_privilege('authenticated','app_private.user_intent_activities','UPDATE');
  assert not has_function_privilege('anon','public.universal_intent(text,jsonb)','EXECUTE');
  assert app_private.intent_activity_score(array['cafe-study','cafe-tour'],array['cafe-study'],true,false,false,false)=0;
  assert app_private.intent_activity_score(array['cafe-study','cafe-tour'],array['cafe-study'],false,false,false,false)=1;
  assert app_private.intent_activity_score(array['cafe-study'],array['cafe-tour'],true,true,true,false) between .5 and .99;
  assert app_private.intent_activity_score(array['cafe-study'],array['running'],true,true,true,true)=0;
  delete from app_private.user_intents where user_id in (first_friend,second_friend,third_friend);
  update public.private_user_data set accepting_invites=true where user_id in (first_friend,second_friend,third_friend);

  perform set_config('request.jwt.claim.sub',first_friend::text,true);
  begin
    perform public.universal_intent('save',jsonb_build_object('input',base));
    raise assert_failure using message='Retired intent creation accepted';
  exception when raise_exception then
    assert sqlerrm='새 만남 의사는 등록할 수 없어요. 기존 의사는 일시중지하거나 삭제할 수 있어요.', sqlerrm;
  end;
  -- Seed the pre-existing intents and story directly; creation is retired.
  insert into app_private.user_intents(user_id,title,purpose,method,combination,timezone,availability,
    schedule_condition,frequency,frequency_condition,duration_minutes,intensity,scope,status,
    starts_at,expires_at,updated_at)
  values(first_friend,'검증용 카페 모임','hobby','offline','all','Asia/Seoul',times,
    'required','weekly','required',60,3,'new','active',t,t+interval '2 hours',t)
  returning id into primary_id;
  insert into app_private.user_intent_activities(intent_id,position,activity_id)
    values(primary_id,1,'cafe-study'),(primary_id,2,'cafe-tour');
  entries:=public.universal_intent('list')->'intents';
  assert entries#>>'{0,id}'=primary_id::text and entries#>>'{0,status}'='active'
    and (entries#>>'{0,endsAt}')::timestamptz=t+interval '2 hours';
  perform public.experience_catalog_write('save',jsonb_build_object('id',venue_event));
  begin
    perform public.social_story('set','{"text":"주말에 카페에서 과제할까요?","scope":"new"}');
    raise assert_failure using message='Retired story posting accepted';
  exception when raise_exception then
    assert sqlerrm='새 스토리는 올릴 수 없어요. 기존 스토리는 삭제할 수 있어요.', sqlerrm;
  end;
  insert into app_private.social_stories(user_id,text,scope,created_at,expires_at)
    values(first_friend,'주말에 카페에서 과제할까요?','new',t,t+interval '24 hours')
    on conflict(user_id) do update set text=excluded.text,scope=excluded.scope,kind='TEXT',
      intensity=null,v7=false,activity_id=null,purpose=null,available_at=null,
      duration_minutes=null,budget_max=null,accepts_proposals=false,photo=null,
      id=gen_random_uuid(),version=gen_random_uuid(),
      created_at=excluded.created_at,expires_at=excluded.expires_at;
  assert jsonb_array_length(public.universal_intent('list')->'intents')=1;
  insert into app_private.user_intents(user_id,title,purpose,method,combination,timezone,
    schedule_condition,frequency,frequency_condition,intensity,scope,status,
    starts_at,expires_at,updated_at,event_id)
  values(first_friend,'나만 보는 일정','hobby','offline','all','Asia/Seoul',
    'unknown','undecided','unknown',3,'private','draft',t,t+interval '14 days',t,venue_event)
  returning id into secondary_id;
  insert into app_private.user_intent_activities(intent_id,position,custom_label)
    values(secondary_id,1,'테스트 공예');
  assert exists(select 1 from app_private.user_intents where title='나만 보는 일정' and scope='private' and status='draft' and event_id is not null);

  perform set_config('request.jwt.claim.sub',second_friend::text,true);
  insert into app_private.user_intents(user_id,title,purpose,method,combination,timezone,availability,
    schedule_condition,frequency,frequency_condition,duration_minutes,intensity,scope,status,
    starts_at,expires_at,updated_at)
  values(second_friend,'검증용 다른 카페 모임','hobby','offline','all','Asia/Seoul',times,
    'required','weekly','required',60,1,'new','active',t,t+interval '2 hours',t)
  returning id into secondary_id;
  insert into app_private.user_intent_activities(intent_id,position,activity_id)
    values(secondary_id,1,'cafe-study'),(secondary_id,2,'cafe-tour');
  entries:=public.universal_intent('list')->'intents';
  assert entries @> jsonb_build_array(jsonb_build_object('id',secondary_id,'status','active'));
  begin
    perform public.universal_intent('delete',jsonb_build_object('id',primary_id,'revision',1));
    raise assert_failure using message='changed another user intent';
  exception when raise_exception then null;
  end;
  assert not public.universal_intent('list')->'intents' @> jsonb_build_array(jsonb_build_object('id',primary_id));

  perform set_config('request.jwt.claim.sub',third_friend::text,true);
  for i in 1..5 loop
    insert into app_private.user_intents(user_id,title,purpose,method,combination,timezone,
      schedule_condition,frequency,frequency_condition,intensity,scope,allow_similar,status,
      starts_at,expires_at,updated_at)
    values(third_friend,case i when 1 then '별개 달리기' when 2 then '둘러보는 카페'
        else '상한 확인 '||(i-2) end,
      'hobby','offline','all','Asia/Seoul','unknown','undecided','unknown',3,'new',i=2,'active',
      t,t+interval '14 days',t)
    returning id into secondary_id;
    insert into app_private.user_intent_activities(intent_id,position,activity_id)
      values(secondary_id,1,case i when 1 then 'running' when 2 then 'cafe-tour' else 'movie' end);
  end loop;
  assert (select count(*) from app_private.user_intents
    where user_id=third_friend and status='active' and expires_at>t)=5;
  begin
    perform public.universal_intent('save',jsonb_build_object('input',base||'{"activities":[{"id":"running"}]}'));
    raise assert_failure using message='Retired intent creation accepted at the active cap';
  exception when raise_exception then
    assert sqlerrm='새 만남 의사는 등록할 수 없어요. 기존 의사는 일시중지하거나 삭제할 수 있어요.', sqlerrm;
  end;

  perform set_config('request.jwt.claim.sub',host::text,true);
  search:=jsonb_build_object('activities','[{"label":"카공"},{"id":"cafe-tour"}]'::jsonb,'combination','any',
    'frequency','weekly','frequencyCondition','required','scheduleCondition','flexible','purpose','hobby');
  assert (select cards @> '[{"reason":"same_activity"}]' from app_private.intents_for(host,first_friend,'new',
    app_private.intent_search_input(search)||jsonb_build_object('keys',app_private.intent_keys(search->'activities'))));
  assert public.app_query('profile',jsonb_build_object('id',first_friend))->'intents'
    @> jsonb_build_array(jsonb_build_object('id',primary_id));
  assert not public.app_query('profile',jsonb_build_object('id',first_friend))::text like '%나만 보는 일정%';

  search:=app_private.intent_search_input(search);
  plan:=app_private.intent_group_plan(host,array[host,first_friend,second_friend],search);
  assert plan->>'label' like '%카페%';
  assert (plan->>'startsAt')::timestamptz=t+interval '1 day';
  assert app_private.intent_group_plan(host,array[host,first_friend,second_friend],
    app_private.intent_search_input(search||jsonb_build_object('scheduleCondition','required','availability',
      jsonb_build_array(jsonb_build_object('start',t+interval '2 days','end',t+interval '2 days 2 hours'))))) is null;
  -- Previously formed groups retain their saved plan and invitation checks.
  insert into public.groups(id,creator,name,description) values(group_id,host,'기존 활동 그룹','기존 활동 그룹');
  insert into public.group_members(group_id,user_id,joined_at) values(group_id,host,app_private.clock());
  perform public.app_command('invite',jsonb_build_object('groupId',group_id,'userId',first_friend));
  perform public.app_command('invite',jsonb_build_object('groupId',group_id,'userId',second_friend));
  insert into app_private.intent_group_plans(group_id,search,activity_keys,label)
    values(group_id,search||jsonb_build_object('purpose',plan->>'purpose'),
      array(select value from jsonb_array_elements_text(plan->'keys')),plan->>'label');
  assert public.app_query('group',jsonb_build_object('id',group_id))->>'intentTitle'=plan->>'label';

  perform set_config('request.jwt.claim.sub',first_friend::text,true);
  assert public.app_query('invites') @> jsonb_build_array(jsonb_build_object('id',group_id,'intentTitle',plan->>'label'));
  paused:=public.universal_intent('pause',jsonb_build_object('id',primary_id,'revision',1));
  assert paused->'intents' @> jsonb_build_array(jsonb_build_object('id',primary_id,'status','paused'));
  perform set_config('request.jwt.claim.sub',second_friend::text,true);
  begin
    perform public.app_command('accept_invite',jsonb_build_object('groupId',group_id));
    raise assert_failure using message='accepted after a member paused their intent';
  exception when raise_exception then assert sqlerrm like '%초대 이후%';
  end;
  assert exists(select 1 from public.group_invitations where group_invitations.group_id=fixture.group_id and invitee=second_friend and status='PENDING');

  perform set_config('request.jwt.claim.sub',first_friend::text,true);
  begin
    perform public.universal_intent('reactivate',jsonb_build_object('id',primary_id,'revision',2));
    raise assert_failure using message='Retired intent reactivation accepted';
  exception when raise_exception then
    assert sqlerrm='새 만남 의사는 등록할 수 없어요. 기존 의사는 일시중지하거나 삭제할 수 있어요.', sqlerrm;
  end;
  -- Restore the pre-existing active state directly to exercise the
  -- preserved invitation acceptance path.
  update app_private.user_intents set status='active',starts_at=t,expires_at=t+interval '2 hours',
    updated_at=t,revision=revision+1 where id=primary_id;
  perform public.app_command('accept_invite',jsonb_build_object('groupId',group_id));
  perform set_config('request.jwt.claim.sub',second_friend::text,true);
  perform public.app_command('accept_invite',jsonb_build_object('groupId',group_id));
  assert public.app_query('group',jsonb_build_object('id',group_id))->>'status'='ACTIVE';
  select id into strict secondary_id from app_private.user_intents
    where user_id=second_friend and title='검증용 다른 카페 모임';
  perform public.universal_intent('delete',jsonb_build_object('id',secondary_id,'revision',1));
  assert not exists(select 1 from app_private.user_intents where id=secondary_id);
  update app_private.user_intents set starts_at=t-interval '3 hours',expires_at=t-interval '1 hour' where id=primary_id;
  perform set_config('request.jwt.claim.sub',first_friend::text,true);
  assert public.universal_intent('list')->'intents' @> jsonb_build_array(jsonb_build_object('id',primary_id,'status','expired'));
  perform set_config('request.jwt.claim.sub',host::text,true);
  assert not (public.app_query('profile',jsonb_build_object('id',first_friend))->'intents'
    @> jsonb_build_array(jsonb_build_object('id',primary_id)));
end
$scenario$;
rollback;
