do $$
declare
  author constant uuid := '10000000-0000-4000-8000-000000000001';
  reader constant uuid := '10000000-0000-4000-8000-000000000002';
  room constant uuid := '20000000-0000-4000-8000-000000000004';
  now_at constant timestamptz := statement_timestamp();
  message_id uuid;
  moment_id uuid := gen_random_uuid();
begin
  insert into app_private.socialing_shares(room,author,note,state)
    values(room,author,'기존 그룹 일상 기록','READY');
  insert into app_private.socialing_shares(room,author,photo,state,created_at)
    values(room,author,true,'READY',now_at-interval '1 day'),(room,author,true,'PENDING',now_at);
  insert into app_private.v16_group_notification_preferences values(room,reader,'digest','Asia/Seoul',19);
  insert into public.messages(group_id,author,body,kind,created_at)
    values(room,author,'사진을 공유했어요.','MOMENT',now_at) returning id into message_id;
  insert into app_private.v16_moments(id,room,author,caption,mission,fingerprint,message,state,published_at)
    values(moment_id,room,author,'기존 사진','right-now',repeat('a',64),message_id,'PUBLISHED',now_at);
  insert into app_private.v16_moment_reactions values(moment_id,reader,'👍');
  perform app_private.v15_credit_record(author,'v15_mission','mission:right-now',5,message_id,room);
  assert exists(select 1 from app_private.v16_group_push_events e join app_private.v16_group_push_jobs j on j.id=e.job
    where e.person=reader and e.subject=message_id and e.kind='photo' and j.mode='digest');
end $$;
