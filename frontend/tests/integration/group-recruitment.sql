-- V6.2.1 uses the standard verified fixture accounts. All mutations roll back.
begin;
do $scenario$
declare
  host constant uuid:='10000000-0000-4000-8000-000000000001';
  first_member constant uuid:='10000000-0000-4000-8000-000000000002';
  second_member constant uuid:='10000000-0000-4000-8000-000000000003';
  candidate constant uuid:='10000000-0000-4000-8000-000000000004';
  alternate constant uuid:='10000000-0000-4000-8000-000000000005';
  alternate_two constant uuid:='10000000-0000-4000-8000-000000000006';
  v_group_id uuid:=gen_random_uuid();
  paused_id uuid:=gen_random_uuid();
  closed_id uuid:=gen_random_uuid();
  expired_id uuid:=gen_random_uuid();
  capacity_id uuid:=gen_random_uuid();
  history_id uuid:=gen_random_uuid();
  confirmed_meeting uuid:=gen_random_uuid();
  gid uuid; uid uuid; application_id uuid; approval_notice uuid; selected_intent uuid;
  application jsonb; group_data jsonb; note_count int;
  t timestamptz:=app_private.clock();
  activity constant jsonb:='{"activities":[{"id":"cafe-study"}],"purpose":"study","method":"offline"}';
  offer constant jsonb:='{"activities":[{"id":"cafe-study"}],"purpose":"study","status":"active","scope":"new","title":"카공 모임"}';
  deadline timestamptz:=t+interval '12 days';
begin
  assert not has_table_privilege('authenticated','app_private.group_recruitment_settings','SELECT');
  assert not has_table_privilege('authenticated','app_private.group_join_applications','UPDATE');
  assert not has_function_privilege('anon','public.group_recruitment(text,jsonb)','EXECUTE');
  update public.private_user_data set accepting_invites=true,
    age_tolerance=10,max_travel_minutes=180
    where user_id in (host,first_member,second_member,candidate,alternate,alternate_two);
  delete from public.user_blocks where blocker in (host,first_member,second_member,candidate,alternate,alternate_two)
    and blocked in (host,first_member,second_member,candidate,alternate,alternate_two);
  foreach uid in array array[host,first_member,second_member,candidate,alternate,alternate_two] loop
    perform app_private.mock_transit_routing(uid);
  end loop;
  foreach gid in array array[v_group_id,paused_id,closed_id,expired_id,capacity_id,history_id] loop
    insert into public.groups(id,creator,name,description,status,created_at,activated_at,deadline,first_verified_at)
      values(gid,host,'V6.2.1 검증 모임','모집 공개 소개','ACTIVE',t-interval '2 days',t-interval '2 days',deadline,
        case when gid=history_id then t-interval '1 day' end);
    insert into public.group_members(group_id,user_id,joined_at,last_read_at)
      select gid,person,t-interval '2 days',t-interval '2 days' from unnest(array[host,first_member,second_member]) person;
  end loop;
  insert into public.meetings(id,group_id,proposer,title,place,address,point,created_at,starts_at,status,deposit_amount)
    values(confirmed_meeting,history_id,host,'확정 약속','공개 장소','확정 약속 상세 주소',app_private.points(126.9,37.5),
      t-interval '1 day',t+interval '2 days','CONFIRMED',10000);
  insert into public.messages(group_id,author,body,created_at)
    values(history_id,host,'가입 전 채팅',t-interval '1 day');
  foreach uid in array array[first_member,second_member] loop
    insert into app_private.user_intents(user_id,title,purpose,method,combination,timezone,
      schedule_condition,frequency,frequency_condition,intensity,scope,status,
      starts_at,expires_at,updated_at)
    values(uid,'카공 모임','study','offline','all','Asia/Seoul',
      'unknown','undecided','unknown',2,'new','active',t,t+interval '14 days',t)
    returning id into selected_intent;
    insert into app_private.user_intent_activities(intent_id,position,activity_id)
      values(selected_intent,1,'cafe-study');
  end loop;
  perform set_config('request.jwt.claim.sub',candidate::text,true);
  begin
    perform public.group_recruitment('list');
    raise assert_failure using message='Retired recruitment list accepted';
  exception when raise_exception then
    assert sqlerrm='공개 모집 목록은 종료됐어요.', sqlerrm;
  end;

  perform set_config('request.jwt.claim.sub',host::text,true);
  begin
    perform public.group_recruitment('settings',jsonb_build_object('groupId',v_group_id,'status','OPEN'));
    raise assert_failure using message='Retired recruitment opening accepted';
  exception when raise_exception then
    assert sqlerrm='모집을 새로 열 수 없어요. 일시중지와 종료는 계속 할 수 있어요.', sqlerrm;
  end;
  begin
    perform public.group_recruitment('consent',jsonb_build_object('groupId',v_group_id,'agreed',true));
    raise assert_failure using message='Retired recruitment consent accepted';
  exception when raise_exception then
    assert sqlerrm='모집 공개 동의는 새로 할 수 없어요. 동의 철회는 계속 할 수 있어요.', sqlerrm;
  end;
  -- Seed the pre-existing consent and open settings directly.
  foreach gid in array array[v_group_id,paused_id,closed_id,expired_id,capacity_id,history_id] loop
    insert into app_private.group_recruitment_consent(group_id,user_id,joined_at)
      select gm.group_id,gm.user_id,gm.joined_at from public.group_members gm where gm.group_id=gid;
    insert into app_private.group_recruitment_settings(group_id,status,activity_ids,area,updated_at)
      values(gid,'OPEN',case when gid in (v_group_id,history_id) then array['cafe-study'] else '{}'::text[] end,
        '마포구',t);
  end loop;

  perform set_config('request.jwt.claim.sub',candidate::text,true);
  group_data:=public.group_recruitment('detail',jsonb_build_object('groupId',v_group_id,'criteria',activity));
  assert group_data->>'state'='eligible', group_data::text;
  perform public.group_recruitment('detail',jsonb_build_object('groupId',v_group_id,'criteria',activity));
  assert (select count(*) from public.audit_logs where actor=candidate and entity=v_group_id and event='recruitment_detail')=1;
  assert group_data#>>'{group,memberCount}'='3' and group_data#>>'{group,area}'='마포구';
  assert not (group_data->'group' ?| array['members','point','chat','meetings','deposits','availability']);
  begin
    perform public.group_recruitment('list',jsonb_build_object('criteria',activity));
    raise assert_failure using message='Retired recruitment list accepted';
  exception when raise_exception then
    assert sqlerrm='공개 모집 목록은 종료됐어요.', sqlerrm;
  end;
  assert public.group_recruitment('detail',jsonb_build_object('groupId',v_group_id,'criteria',
    activity||'{"purpose":"hobby"}'))->>'state'='unavailable';
  assert (public.group_recruitment('detail',jsonb_build_object('groupId',history_id,'criteria',activity))#>>'{group,hasMet}')::boolean;
  begin
    perform public.group_recruitment('settings',jsonb_build_object('groupId',v_group_id,'status','CLOSED'));
    raise assert_failure using message='outsider changed group recruitment';
  exception when raise_exception then null;
  end;
  begin
    perform public.group_recruitment('apply',jsonb_build_object('groupId',v_group_id,'criteria',activity,'message','010-2222-1234'));
    raise assert_failure using message='Retired recruitment application accepted';
  exception when raise_exception then
    assert sqlerrm='새 모집 신청은 종료됐어요. 기존 신청은 확인하고 철회할 수 있어요.', sqlerrm;
  end;
  update public.private_user_data set accepting_invites=false where user_id=candidate;
  group_data:=public.group_recruitment('detail',jsonb_build_object('groupId',v_group_id,'criteria',activity));
  assert group_data->>'state'='eligible' and not (group_data->'group' ?| array['members','point','chat','meetings','deposits','availability']);
  update public.transit_time_cache set expires_at=t-interval '1 second'
    where (from_id,to_id) in ((candidate,host),(host,candidate));
  assert public.group_recruitment('detail',jsonb_build_object('groupId',v_group_id,'criteria',activity))->>'state'='checking';
  assert public.group_recruitment('refresh',jsonb_build_object('groupId',v_group_id,'criteria',activity))->>'state'='eligible';
  begin
    perform public.group_recruitment('apply',jsonb_build_object('groupId',v_group_id,'criteria',activity));
    raise assert_failure using message='Retired recruitment application accepted while read-only';
  exception when raise_exception then
    assert sqlerrm='새 모집 신청은 종료됐어요. 기존 신청은 확인하고 철회할 수 있어요.', sqlerrm;
  end;
  assert public.group_recruitment('summary')->'pending'='0'::jsonb;
  update public.private_user_data set accepting_invites=true where user_id=candidate;
  -- Seed the pre-existing pending applications directly.
  insert into app_private.group_join_applications(group_id,applicant_id,criteria,message,created_at,expires_at)
    values(v_group_id,candidate,app_private.intent_search_input(activity),'함께 공부해요',t,t+interval '72 hours')
    returning id into application_id;
  insert into app_private.group_join_applications(group_id,applicant_id,created_at,expires_at)
    values(closed_id,candidate,t,t+interval '72 hours'),(expired_id,candidate,t,t+interval '72 hours');
  assert public.group_recruitment('mine')
    @> jsonb_build_array(jsonb_build_object('id',application_id,'status','PENDING'));
  begin
    perform public.group_recruitment('apply',jsonb_build_object('groupId',capacity_id));
    raise assert_failure using message='Retired recruitment application accepted at the pending cap';
  exception when raise_exception then
    assert sqlerrm='새 모집 신청은 종료됐어요. 기존 신청은 확인하고 철회할 수 있어요.', sqlerrm;
  end;

  perform set_config('request.jwt.claim.sub',host::text,true);
  group_data:=public.group_recruitment('summary');
  assert group_data->'pending'='3'::jsonb, 'The host sees all pending requests before processing them';
  assert group_data->'openGroupIds' @> jsonb_build_array(v_group_id);
  perform public.group_recruitment('settings',jsonb_build_object('groupId',closed_id,'status','CLOSED'));
  update app_private.group_join_applications set expires_at=t-interval '1 second' where group_join_applications.group_id=expired_id;
  perform app_private.recruitment_maintenance();
  assert exists(select 1 from app_private.group_join_applications where group_join_applications.group_id=expired_id and state='EXPIRED');
  application:=public.group_recruitment('manage',jsonb_build_object('groupId',v_group_id))#>'{applications,0}';
  assert application->>'qualification'='eligible' and application#>>'{applicant,id}'=candidate::text
    and application->>'message'='함께 공부해요', application::text;
  perform public.group_recruitment('settings',jsonb_build_object('groupId',v_group_id,'status','PAUSED'));
  begin
    perform public.group_recruitment('review',jsonb_build_object('applicationId',application_id,'decision','approve'));
    raise assert_failure using message='paused group application approved';
  exception when raise_exception then null;
  end;
  begin
    perform public.group_recruitment('settings',jsonb_build_object('groupId',v_group_id,'status','OPEN'));
    raise assert_failure using message='Retired recruitment reopening accepted';
  exception when raise_exception then
    assert sqlerrm='모집을 새로 열 수 없어요. 일시중지와 종료는 계속 할 수 있어요.', sqlerrm;
  end;
  update app_private.group_recruitment_settings s set status='OPEN',updated_at=t where s.group_id=v_group_id;

  perform set_config('request.jwt.claim.sub',alternate::text,true);
  begin
    perform public.group_recruitment('withdraw',jsonb_build_object('applicationId',application_id));
    raise assert_failure using message='unrelated user withdrew an application';
  exception when raise_exception then null;
  end;
  perform set_config('request.jwt.claim.sub',candidate::text,true);
  assert public.group_recruitment('withdraw',jsonb_build_object('applicationId',application_id))->>'status'='WITHDRAWN';
  insert into app_private.group_join_applications(group_id,applicant_id,created_at,expires_at)
    values(paused_id,candidate,t,t+interval '72 hours') returning id into application_id;
  application:=jsonb_build_object('id',application_id);
  perform set_config('request.jwt.claim.sub',host::text,true);
  assert public.group_recruitment('review',jsonb_build_object('applicationId',application->>'id','decision','decline'))->>'status'='DECLINED';
  update app_private.group_join_applications set created_at=t-interval '2 days' where id=(application->>'id')::uuid;
  perform set_config('request.jwt.claim.sub',candidate::text,true);
  begin
    perform public.group_recruitment('apply',jsonb_build_object('groupId',paused_id));
    raise assert_failure using message='Retired recruitment application accepted after decline';
  exception when raise_exception then
    assert sqlerrm='새 모집 신청은 종료됐어요. 기존 신청은 확인하고 철회할 수 있어요.', sqlerrm;
  end;

  -- Begin the next fixture segment outside the previous one-minute application rate window.
  delete from app_private.rate_limits where user_id=candidate and action='recruitment_apply';

  -- Exercise withdrawn invitation consent, expired approval, and deleted intent without consuming the fixture's invite.
  begin
    insert into app_private.user_intents(user_id,title,purpose,method,combination,timezone,
      schedule_condition,frequency,frequency_condition,intensity,scope,status,
      starts_at,expires_at,updated_at)
    values(candidate,'선택한 카공 의사','study','offline','all','Asia/Seoul',
      'unknown','undecided','unknown',2,'new','active',t,t+interval '14 days',t)
    returning id into selected_intent;
    insert into app_private.user_intent_activities(intent_id,position,activity_id)
      values(selected_intent,1,'cafe-study');
    insert into app_private.group_join_applications(group_id,applicant_id,intent_id,criteria,created_at,expires_at)
      values(history_id,candidate,selected_intent,app_private.intent_search_input(activity),t,t+interval '72 hours')
      returning id into application_id;
    update public.private_user_data set accepting_invites=false where user_id=candidate;
    assert public.group_recruitment('mine') @> jsonb_build_array(jsonb_build_object('id',application_id,'status','INVALIDATED'));
    update public.private_user_data set accepting_invites=true where user_id=candidate;
    perform set_config('request.jwt.claim.sub',host::text,true);
    assert public.group_recruitment('review',jsonb_build_object('applicationId',application_id,'decision','approve'))->>'status'='APPROVED';
    perform set_config('request.jwt.claim.sub',candidate::text,true);
    update app_private.group_join_applications set expires_at=t-interval '1 second' where id=application_id;
    assert public.group_recruitment('mine') @> jsonb_build_array(jsonb_build_object('id',application_id,'status','EXPIRED'));
    begin
      perform public.app_command('accept_invite',jsonb_build_object('groupId',history_id));
      raise assert_failure using message='expired recruitment invitation was accepted';
    exception when raise_exception then assert sqlerrm like '%신청 상태를 확인%';
    end;
    update app_private.group_join_applications set expires_at=t+interval '1 day' where id=application_id;
    perform public.universal_intent('delete',jsonb_build_object('id',selected_intent,'revision',1));
    assert public.group_recruitment('mine') @> jsonb_build_array(jsonb_build_object('id',application_id,'status','INVALIDATED'));
    assert exists(select 1 from public.group_invitations i where i.group_id=history_id and i.invitee=candidate and i.status='DECLINED');
    raise sqlstate 'ZX001';
  exception when sqlstate 'ZX001' then null;
  end;

  -- Verify physical routes in both directions, approved/final status, and existing history boundaries.
  update public.transit_time_cache set expires_at=t-interval '1 second'
    where from_id=second_member and to_id=candidate;
  assert public.group_recruitment('detail',jsonb_build_object('groupId',history_id,'criteria',activity))->>'state'='checking';
  assert public.group_recruitment('refresh',jsonb_build_object('groupId',history_id,'criteria',activity))->>'state'='eligible';
  assert not public.can_read_group_chat(history_id);
  insert into app_private.group_join_applications(group_id,applicant_id,criteria,created_at,expires_at)
    values(history_id,candidate,app_private.intent_search_input(activity),t,t+interval '72 hours')
    returning id into application_id;
  perform set_config('request.jwt.claim.sub',host::text,true);
  assert public.group_recruitment('review',jsonb_build_object('applicationId',application_id,'decision','approve'))->>'status'='APPROVED';
  select count(*) into note_count from public.notifications where user_id=candidate and title='모임 참여 신청 승인';
  assert public.group_recruitment('review',jsonb_build_object('applicationId',application_id,'decision','approve'))->>'status'='APPROVED';
  assert (select count(*) from public.notifications where user_id=candidate and title='모임 참여 신청 승인')=note_count;
  select id into strict approval_notice from public.notifications where user_id=candidate and title='모임 참여 신청 승인';
  perform public.app_command('read_notification',jsonb_build_object('id',approval_notice));
  assert (select read_at from public.notifications where id=approval_notice) is null;
  perform set_config('request.jwt.claim.sub',candidate::text,true);
  perform public.app_command('read_notification',jsonb_build_object('id',approval_notice));
  assert (select read_at from public.notifications where id=approval_notice) is not null;
  assert not app_private.member(candidate,history_id);
  perform set_config('request.jwt.claim.sub',candidate::text,true);
  assert public.app_query('invites') @> jsonb_build_array(jsonb_build_object('id',history_id));
  perform public.app_command('accept_invite',jsonb_build_object('groupId',history_id));
  perform public.app_command('accept_invite',jsonb_build_object('groupId',history_id));
  assert public.group_recruitment('mine') @> jsonb_build_array(jsonb_build_object('id',application_id,'status','JOINED'));
  assert app_private.member(candidate,history_id) and public.can_read_group_chat(history_id);
  assert not public.can_read_group_message_at(history_id,host,t-interval '1 day');
  assert (select g.deadline from public.groups g where id=history_id)=deadline;
  assert (select m.status from public.meetings m where m.id=confirmed_meeting)='CONFIRMED';
  assert not exists(select 1 from public.meeting_participants m where m.meeting_id=confirmed_meeting and m.user_id=candidate);
  assert not exists(select 1 from public.deposits d where d.meeting_id=confirmed_meeting and d.user_id=candidate);
  begin
    perform public.app_command('attend',jsonb_build_object('meetingId',confirmed_meeting,'consent',true,'version',1));
    raise assert_failure using message='recruited member changed an already confirmed meeting';
  exception when raise_exception then assert sqlerrm like '%가입 전에 확정%';
  end;
  insert into public.meetings(id,group_id,proposer,title,place,address,point,created_at,starts_at,status,deposit_amount)
    values(gen_random_uuid(),history_id,host,'다음 약속','공개 장소','다음 약속 장소',app_private.points(126.9,37.5),
      t+interval '1 day',t+interval '2 days','CONFIRMED',10000)
    returning id into confirmed_meeting;
  perform public.app_command('attend',jsonb_build_object('meetingId',confirmed_meeting,'consent',true,'version',1));
  assert exists(select 1 from public.meeting_participants m where m.meeting_id=confirmed_meeting and m.user_id=candidate);
  insert into public.meeting_checkins(meeting_id,version,user_id,checked_at)
    values(confirmed_meeting,1,candidate,t+interval '2 days');
  update public.meeting_participants set state='CHECKED_IN' where meeting_id=confirmed_meeting and user_id=candidate;
  update public.meetings set verified_at=t+interval '2 days',status='VERIFIED' where id=confirmed_meeting;
  perform app_private.recruitment_first_meeting(confirmed_meeting);
  assert (select count(*) from public.audit_logs where actor=candidate and entity=application_id and event='recruitment_first_meeting')=1;

  -- A block involving a non-manager invalidates the application and prevents review from exposing its author.
  insert into app_private.group_join_applications(group_id,applicant_id,created_at,expires_at)
    values(capacity_id,candidate,t,t+interval '72 hours') returning id into application_id;
  perform set_config('request.jwt.claim.sub',second_member::text,true);
  perform public.contact_privacy('add','{"phone":"+12025550104"}');
  perform set_config('request.jwt.claim.sub',candidate::text,true);
  assert public.group_recruitment('mine') @> jsonb_build_array(jsonb_build_object('id',application_id,'status','INVALIDATED'));
  delete from app_private.contact_blocks where owner_id=second_member and digest=app_private.verified_contact_digest(candidate);
  insert into public.user_blocks values(second_member,candidate,t);
  assert public.group_recruitment('mine') @> jsonb_build_array(jsonb_build_object('id',application_id,'status','INVALIDATED'));
  perform set_config('request.jwt.claim.sub',host::text,true);
  application:=public.group_recruitment('review',jsonb_build_object('applicationId',application_id,'decision','approve'));
  assert application->>'status'='INVALIDATED' and application->'applicant'='null';
  assert not exists(select 1 from public.group_invitations i where i.group_id=capacity_id and i.invitee=candidate);
  delete from public.user_blocks where blocker=second_member and blocked=candidate;
  insert into public.group_members(group_id,user_id,joined_at,last_read_at)
    select capacity_id,person,t,t from unnest(array[alternate,alternate_two,candidate]) person;
  assert app_private.member_count(capacity_id)=6;
  -- Consent withdrawal stays available and pauses the open group.
  perform set_config('request.jwt.claim.sub',host::text,true);
  perform public.group_recruitment('consent',jsonb_build_object('groupId',capacity_id,'agreed',false));
  group_data:=public.group_recruitment('manage',jsonb_build_object('groupId',capacity_id));
  assert group_data->>'status'='PAUSED' and group_data->>'consent'='false', group_data::text;
  perform set_config('request.jwt.claim.sub',candidate::text,true);
  begin
    perform public.group_recruitment('list');
    raise assert_failure using message='Retired recruitment list accepted for a full group';
  exception when raise_exception then
    assert sqlerrm='공개 모집 목록은 종료됐어요.', sqlerrm;
  end;
end
$scenario$;
rollback;
