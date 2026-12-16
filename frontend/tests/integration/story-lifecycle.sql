-- Use the existing demo accounts. No fixture changes persist.
begin;
do $test$
declare
  viewer constant uuid:='10000000-0000-4000-8000-000000000001';
  author constant uuid:='10000000-0000-4000-8000-000000000002';
  t timestamptz:=app_private.clock();
  offer constant jsonb:='{"activities":[{"id":"cafe-study"}],"purpose":"study","status":"active","scope":"new","title":"통합 스토리와 별도인 카공"}';
  search jsonb:=app_private.intent_search_input('{"activities":[{"id":"cafe-study"}],"purpose":"study","method":"offline"}');
  quick jsonb:='{"kind":"MEETING_INTENT","scope":"new"}';
  story jsonb;
  replacement jsonb;
  blocked jsonb;
  story_id uuid;
begin
  delete from app_private.social_stories where user_id=author;
  delete from app_private.availability_windows where user_id=author;
  update public.private_user_data set accepting_invites=true where user_id=author;
  perform set_config('request.jwt.claim.sub',author::text,true);
  assert public.social_story('get')->'savedScope'='null'::jsonb;
  assert (public.social_story('get')->>'canPost')::boolean is false;
  begin
    perform public.social_story('set','{"kind":"MEETING_INTENT"}');
    raise assert_failure using message='Retired story posting accepted';
  exception when raise_exception then
    assert sqlerrm='새 스토리는 올릴 수 없어요. 기존 스토리는 삭제할 수 있어요.', sqlerrm;
  end;
  -- Seed the pre-existing story directly; posting is retired.
  insert into app_private.social_stories(user_id,text,scope,kind,intensity,created_at,expires_at)
    values(author,'새로운 친구를 만나고 싶어요','new','MEETING_INTENT',2,t,t+interval '24 hours');
  story:=public.social_story('get')->'story';
  assert story->>'kind'='MEETING_INTENT' and story->>'intensity'='2';
  assert (story->>'expiresAt')::timestamptz=t+interval '24 hours';
  begin
    perform public.social_story('set',quick);
    raise assert_failure using message='Retired story posting accepted over an active story';
  exception when raise_exception then
    assert sqlerrm='새 스토리는 올릴 수 없어요. 기존 스토리는 삭제할 수 있어요.', sqlerrm;
  end;
  assert public.social_story('get')->'story'=story;
  assert (select marker->>'storyId' from app_private.intents_for(viewer,author,'new'))=story->>'id';
  search:=search||jsonb_build_object('keys',app_private.intent_keys(search->'activities'));
  assert (select marker is null from app_private.intents_for(viewer,author,'new',search));
  begin
    perform public.social_story('set','{"kind":"BORED_NOW"}');
    raise assert_failure using message='Retired story replacement accepted';
  exception when raise_exception then
    assert sqlerrm='새 스토리는 올릴 수 없어요. 기존 스토리는 삭제할 수 있어요.', sqlerrm;
  end;
  update app_private.social_stories set id=gen_random_uuid(),version=gen_random_uuid(),
    text='나 지금 심심해요',kind='BORED_NOW',intensity=3,created_at=t,expires_at=t+interval '2 hours'
    where user_id=author;
  replacement:=public.social_story('get')->'story';
  assert replacement->>'id'<>story->>'id' and replacement->>'intensity'='3';
  assert (replacement->>'expiresAt')::timestamptz=t+interval '2 hours';
  begin
    perform public.social_story('clear',jsonb_build_object('expectedStoryId',story->>'id'));
    raise assert_failure using message='Removed a replacement using its predecessor ID';
  exception when raise_exception then null;
  end;
  insert into app_private.user_intents(user_id,title,purpose,method,combination,timezone,
    schedule_condition,frequency,frequency_condition,intensity,scope,status,
    starts_at,expires_at,updated_at)
  values(author,'통합 스토리와 별도인 카공','study','offline','all','Asia/Seoul',
    'unknown','undecided','unknown',2,'new','active',t,t+interval '14 days',t)
  returning id into story_id;
  insert into app_private.user_intent_activities(intent_id,position,activity_id)
    values(story_id,1,'cafe-study');
  assert (select cards @> '[{"title":"통합 스토리와 별도인 카공"}]' from app_private.intents_for(viewer,author,'new',search));
  assert (select marker->>'storyId' from app_private.intents_for(viewer,author,'new'))=replacement->>'id';
  perform set_config('request.jwt.claim.sub',viewer::text,true);
  perform public.app_command('block',jsonb_build_object('userId',author));
  assert (select marker is null from app_private.intents_for(viewer,author,'new'));
  perform public.app_command('unblock',jsonb_build_object('userId',author));
  blocked:=public.contact_privacy('add','{"phone":"+1 (202) 555-0102"}');
  assert (select marker is null from app_private.intents_for(viewer,author,'new'));
  perform public.contact_privacy('remove',jsonb_build_object('id',blocked#>>'{entries,0,id}'));
  perform set_config('request.jwt.claim.sub',author::text,true);
  perform public.app_command('invitation_consent','{"acceptingInvites":false}');
  assert (select marker is null from app_private.intents_for(viewer,author,'new'));
  perform public.app_command('invitation_consent','{"acceptingInvites":true}');
  assert app_private.story_visible(viewer,author,'new')->>'id'=replacement->>'id';
  update app_private.social_stories set scope='met',intensity=1,version=gen_random_uuid()
    where user_id=author;
  story:=public.social_story('get')->'story';
  assert story->>'id'=replacement->>'id' and story->>'expiresAt'=replacement->>'expiresAt' and story->>'intensity'='1';
  assert story->>'version'<>replacement->>'version';
  begin
    perform public.social_story('set',jsonb_build_object('kind','BORED_NOW','scope','all',
      'expectedStoryId',replacement->>'id','expectedVersion',replacement->>'version'));
    raise assert_failure using message='Retired story posting accepted from a stale editor';
  exception when raise_exception then
    assert sqlerrm='새 스토리는 올릴 수 없어요. 기존 스토리는 삭제할 수 있어요.', sqlerrm;
  end;
  begin
    perform public.social_story('clear',jsonb_build_object('expectedStoryId',replacement->>'id','expectedVersion',replacement->>'version'));
    raise assert_failure using message='A stale editor deleted a newer story version';
  exception when raise_exception then null;
  end;
  assert app_private.story_visible(viewer,author,'new') is null;
  perform public.social_story('clear',jsonb_build_object('expectedStoryId',story->>'id','expectedVersion',story->>'version'));
  assert public.social_story('get') @> '{"story":null,"savedScope":"met"}';
  assert (select cards @> '[{"title":"통합 스토리와 별도인 카공"}]' from app_private.intents_for(viewer,author,'new',search));
  update app_private.runtime set test_now=t+interval '1 minute' where singleton;
  update app_private.social_stories set id=gen_random_uuid(),version=gen_random_uuid(),
    text='나 지금 심심해요',kind='BORED_NOW',scope='new',intensity=3,
    created_at=t+interval '1 minute',expires_at=t+interval '2 hours 1 minute'
    where user_id=author;
  replacement:=public.social_story('get')->'story';
  update app_private.runtime set test_now=(replacement->>'expiresAt')::timestamptz where singleton;
  perform app_private.clean_social_stories();
  assert public.social_story('get') @> '{"story":null,"savedScope":"new"}';
  assert (select marker->>'storyId' is null from app_private.intents_for(viewer,author,'new'));
  assert exists (select 1 from app_private.social_stories where user_id=author and text is null);
end
$test$;
rollback;
