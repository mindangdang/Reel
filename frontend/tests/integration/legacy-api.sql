-- A fully onboarded actor with catalog access must receive the unknown-action errors.
-- V17.1 additionally rejects every retired new-creation action with its exact
-- guidance message, while preserved read/withdraw paths keep delegating.
begin;
select set_config('request.jwt.claim.sub','10000000-0000-4000-8000-000000000001',true);
set local role authenticated;
do $$
declare request record;
begin
  assert (public.app_query('self')->>'active')::boolean, 'Expected an active fixture';
  for request in select * from (values
    ('app_query','recommendations','지원하지 않는 조회입니다.',
      '{"id":"40000000-0000-4000-8000-000000000010","name":"폐기 API 검증",
        "invitees":["10000000-0000-4000-8000-000000000002","10000000-0000-4000-8000-000000000003"]}'::jsonb),
    ('app_query','discovery_map','지원하지 않는 조회입니다.',
      '{"id":"40000000-0000-4000-8000-000000000010","name":"폐기 API 검증",
        "invitees":["10000000-0000-4000-8000-000000000002","10000000-0000-4000-8000-000000000003"]}'::jsonb),
    ('app_command','create_group','지원하지 않는 요청입니다.',
      '{"id":"40000000-0000-4000-8000-000000000010","name":"폐기 API 검증",
        "invitees":["10000000-0000-4000-8000-000000000002","10000000-0000-4000-8000-000000000003"]}'::jsonb),
    ('experience_catalog_write','create_group','놀거리 요청을 확인해 주세요.',
      '{"id":"40000000-0000-4000-8000-000000000010","name":"폐기 API 검증",
        "invitees":["10000000-0000-4000-8000-000000000002","10000000-0000-4000-8000-000000000003"]}'::jsonb),
    ('v82_people','search','전체 탐색과 저장 목록 검색은 종료됐어요.','{}'::jsonb),
    ('v82_people','search','전체 탐색과 저장 목록 검색은 종료됐어요.','{"scope":"global"}'::jsonb),
    ('v82_people','search','전체 탐색과 저장 목록 검색은 종료됐어요.','{"scope":"saved"}'::jsonb),
    ('v82_people','search','전체 탐색과 저장 목록 검색은 종료됐어요.',
      '{"person":"10000000-0000-4000-8000-000000000002"}'::jsonb),
    ('v82_people','search','전체 탐색과 저장 목록 검색은 종료됐어요.',
      '{"scope":"global","person":"10000000-0000-4000-8000-000000000002"}'::jsonb),
    ('v82_people','search','전체 탐색과 저장 목록 검색은 종료됐어요.',
      '{"scope":"saved","person":"10000000-0000-4000-8000-000000000002"}'::jsonb),
    ('v82_people','save','사람 저장은 종료됐어요. 저장 해제는 계속 할 수 있어요.',
      '{"person":"10000000-0000-4000-8000-000000000002","enabled":true}'::jsonb),
    ('universal_intent','save','새 만남 의사는 등록할 수 없어요. 기존 의사는 일시중지하거나 삭제할 수 있어요.',
      '{"input":{"title":"폐기 검증"}}'::jsonb),
    ('universal_intent','reactivate','새 만남 의사는 등록할 수 없어요. 기존 의사는 일시중지하거나 삭제할 수 있어요.',
      '{"id":"40000000-0000-4000-8000-000000000010","revision":1}'::jsonb),
    ('v7_discovery','search','새 친구 탐색은 종료됐어요.','{}'::jsonb),
    ('v7_discovery','profile','새 친구 탐색은 종료됐어요.',
      '{"person":"10000000-0000-4000-8000-000000000002"}'::jsonb),
    ('v7_discovery','preferences','탐색 공개는 다시 켤 수 없어요. 공개 해제는 계속 할 수 있어요.',
      '{"discoverable":true,"otherActivities":false}'::jsonb),
    ('group_recruitment','apply','새 모집 신청은 종료됐어요. 기존 신청은 확인하고 철회할 수 있어요.',
      '{"groupId":"40000000-0000-4000-8000-000000000010"}'::jsonb),
    ('group_recruitment','list','공개 모집 목록은 종료됐어요.','{}'::jsonb),
    ('group_recruitment','settings','모집을 새로 열 수 없어요. 일시중지와 종료는 계속 할 수 있어요.',
      '{"groupId":"40000000-0000-4000-8000-000000000010","status":"OPEN"}'::jsonb),
    ('group_recruitment','consent','모집 공개 동의는 새로 할 수 없어요. 동의 철회는 계속 할 수 있어요.',
      '{"groupId":"40000000-0000-4000-8000-000000000010","agreed":true}'::jsonb),
    ('lightning_write','create','새 번개약속은 만들거나 바꿀 수 없어요. 기존 약속 응답과 취소는 계속 할 수 있어요.','{}'::jsonb),
    ('lightning_write','revise','새 번개약속은 만들거나 바꿀 수 없어요. 기존 약속 응답과 취소는 계속 할 수 있어요.','{}'::jsonb),
    ('lightning_read','groups','번개약속 초대 대상 조회는 종료됐어요.','{}'::jsonb),
    ('lightning_read','candidates','번개약속 초대 대상 조회는 종료됐어요.','{}'::jsonb),
    ('lightning_read','venues','번개약속 초대 대상 조회는 종료됐어요.','{}'::jsonb),
    ('social_story','set','새 스토리는 올릴 수 없어요. 기존 스토리는 삭제할 수 있어요.',
      '{"text":"폐기 검증","scope":"new"}'::jsonb),
    ('social_story','set_v7','새 스토리는 올릴 수 없어요. 기존 스토리는 삭제할 수 있어요.',
      '{"text":"폐기 검증","scope":"new"}'::jsonb),
    ('group_experience_write','availability_set','가능 시간 등록은 종료됐어요. 등록 해제는 계속 할 수 있어요.','{}'::jsonb),
    ('group_experience_write','quest_start','새 퀘스트는 시작할 수 없어요. 진행 중인 퀘스트는 완료할 수 있어요.','{}'::jsonb),
    ('group_experience_write','role_claim','새 역할 맡기는 종료됐어요. 역할 해제는 계속 할 수 있어요.','{}'::jsonb),
    ('v7_market','wait','대기 등록은 종료됐어요. 기존 대기는 철회할 수 있어요.',
      '{"region":"seoul-northwest","activity":"coffee","slot":"weekend"}'::jsonb),
    ('experience_catalog','feed','놀거리 목록은 종료됐어요. 저장한 활동 상세는 계속 확인할 수 있어요.',
      '{"section":"event"}'::jsonb),
    ('v7_proposal','create','현재 조건으로 함께 제안할 수 없어요. 사람이나 일정을 다시 골라 주세요.',
      '{"direct":true,"agreed":true,"open":false,"people":["40000000-0000-4000-8000-000000000010"],
        "activity":"coffee","purpose":"friend","venueId":"mangwon","budget":0}'::jsonb),
    ('v7_proposal','search','현재 조건으로 함께 제안할 수 없어요. 사람이나 일정을 다시 골라 주세요.',
      '{"activity":"coffee","purpose":"friend","person":"40000000-0000-4000-8000-000000000010"}'::jsonb),
    ('v7_proposal','create','현재 조건으로 함께 제안할 수 없어요. 사람이나 일정을 다시 골라 주세요.',
      '{"direct":true,"agreed":true,"open":false,"people":["40000000-0000-4000-8000-000000000010"],
        "scope":"global","activity":"coffee","purpose":"friend","venueId":"mangwon","budget":0}'::jsonb),
    ('v7_proposal','create','현재 조건으로 함께 제안할 수 없어요. 사람이나 일정을 다시 골라 주세요.',
      '{"direct":true,"agreed":true,"open":false,"people":["40000000-0000-4000-8000-000000000010"],
        "scope":"program","scopeId":"40000000-0000-4000-8000-000000000099",
        "activity":"coffee","purpose":"friend","venueId":"mangwon","budget":0}'::jsonb),
    ('v7_proposal','search','현재 조건으로 함께 제안할 수 없어요. 사람이나 일정을 다시 골라 주세요.',
      '{"activity":"coffee","purpose":"friend","person":"40000000-0000-4000-8000-000000000010","scope":"saved"}'::jsonb),
    ('discovery_preview','set','가입 전 프로필 공개 동의는 새로 할 수 없어요. 동의 철회는 계속 할 수 있어요.',
      '{"scope":"community","id":"40000000-0000-4000-8000-000000000010","enabled":true}'::jsonb)
  ) as retired(rpc,action,error,body) loop
    begin
      execute format('select public.%I($1,$2)',request.rpc) using request.action,request.body;
      raise assert_failure using message='Retired RPC accepted '||request.rpc||'/'||request.action;
    exception when raise_exception then
      assert sqlerrm=request.error, sqlerrm;
    end;
  end loop;
  begin
    perform public.group_journey_lightning('40000000-0000-4000-8000-000000000010',true);
    raise assert_failure using message='Retired journey sharing accepted';
  exception when raise_exception then
    assert sqlerrm='번개약속 기록 공유는 새로 켤 수 없어요. 공유 해제는 계속 할 수 있어요.', sqlerrm;
  end;
  -- Preserved paths still delegate to the previous bodies.
  assert (public.social_story('get')->>'canPost')::boolean is false, 'Story posting must stay off';
  assert (public.social_story('get_v7')->>'canPost')::boolean is false, 'V7 story posting must stay off';
  assert (public.social_story('clear')->>'canPost')::boolean is false, 'Story clear must not report posting on';
  perform public.v82_people('settings');
  perform public.universal_intent('list');
  perform public.v7_discovery('settings');
  perform public.group_recruitment('mine');
  perform public.group_recruitment('summary');
  perform public.lightning_read('list');
  perform public.v7_market('my_wait');
  perform public.experience_catalog('flags');
end $$;
rollback;
