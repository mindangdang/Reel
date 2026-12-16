-- Existing community with a verified meeting for the scoped participant integration test.
begin;
do $$
declare
  c timestamptz:=app_private.clock();
  host constant uuid:='10000000-0000-4000-8000-000000000001';
  seoyun constant uuid:='10000000-0000-4000-8000-000000000002';
  junho constant uuid:='10000000-0000-4000-8000-000000000003';
  harin constant uuid:='10000000-0000-4000-8000-000000000004';
  success constant uuid:='20000000-0000-4000-8000-000000000621';
  mid constant uuid:='30000000-0000-4000-8000-000000000621';
  iid uuid;
  uid uuid;
begin
  assert app_private.mock() and exists(select 1 from app_private.local_fixture_authorization), 'Disposable development fixtures required';
  assert not exists(select 1 from public.groups where id=success), 'Start from a fresh disposable seed';
  insert into public.groups(id,creator,name,description,status,created_at,activated_at,deadline,first_verified_at)
  values(success,host,'퇴근 후 동네 식사 모임','동네에서 함께 가볍게 저녁을 먹어요.','VERIFIED',
      c-interval '4 days',c-interval '4 days',c+interval '10 days',c-interval '2 days');
  insert into public.group_members(group_id,user_id,joined_at)
    select success,u,c-interval '4 days' from unnest(array[host,junho,harin]) u;
  insert into public.meetings(id,group_id,proposer,title,place,address,point,created_at,starts_at,status,verified_at,closed_at,deposit_amount)
  select mid,success,host,'첫 동네 저녁 모임',place,address,point,c-interval '3 days',c-interval '2 days',
    status,c-interval '2 days',c-interval '2 days'+interval '1 hour',deposit_amount
    from public.meetings where id='30000000-0000-4000-8000-000000000004';
  insert into public.meeting_participants(meeting_id,user_id,version,state)
    select mid,u,1,'CHECKED_IN' from unnest(array[host,junho,harin]) u;
  perform app_private.system_message(success,'기존 그룹 대화 확인용 기록');
  insert into app_private.v7_preferences(user_id,discoverable)
  values(host,true) on conflict(user_id) do update set discoverable=excluded.discoverable;
  -- Intent creation, recruitment consent and opening are retired RPC
  -- actions; seed the pre-existing rows directly.
  foreach uid in array array[seoyun,junho,harin] loop
    insert into app_private.user_intents(user_id,title,purpose,method,combination,timezone,
      schedule_condition,frequency,frequency_condition,intensity,scope,status,starts_at,expires_at,updated_at)
    values(uid,'가볍게 저녁 먹기','companion','offline','all','Asia/Seoul',
      'unknown','undecided','unknown',2,'new','active',c,c+interval '2 hours',c)
    returning id into iid;
    insert into app_private.user_intent_activities(intent_id,position,activity_id) values(iid,1,'meal');
  end loop;
  insert into app_private.group_recruitment_consent(group_id,user_id,joined_at)
    select group_id,user_id,joined_at from public.group_members where group_id=success;
  insert into app_private.group_recruitment_settings(group_id,status,activity_ids,area,frequency,updated_at)
    values(success,'OPEN',array['meal'],'마포구','once',c);
end $$;
commit;
