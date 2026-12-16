-- Run against a disposable local database after the group history fixture.
begin;
do $$
declare
  base timestamptz:=app_private.clock();
  slot timestamptz:=(date_trunc('day',base at time zone 'Asia/Seoul')+interval '1 day 12 hours') at time zone 'Asia/Seoul';
  start_windows tstzmultirange:=tstzmultirange(tstzrange(slot,slot+interval '3 hours','[)'));
  gid uuid:=gen_random_uuid();
  mid uuid:=gen_random_uuid();
  unit_a uuid:=gen_random_uuid();
  unit_b uuid:=gen_random_uuid();
  ops constant uuid:='10000000-0000-4000-8000-000000000030';
  roster uuid[]:=array(select ('10000000-0000-4000-8000-'||lpad(n::text,12,'0'))::uuid from generate_series(1,4) n);
  member_id uuid;
  context app_private.socialing_matches;
  pid uuid;
  photo_id uuid;
  message_id uuid;
  introduction_id uuid;
  next_room uuid:=gen_random_uuid();
  next_match uuid:=gen_random_uuid();
  next_roster uuid[]:=array[roster[1],roster[4]];
  command jsonb;
  result jsonb;
  balance_before integer;
begin
  update public.profiles set gender='남성' where user_id=roster[1];
  insert into app_private.socialing_units(id,owner,partner,paired,activity,district,purpose,state,expires_at)
  values(unit_a,roster[1],roster[2],true,'cafe','마포구','friend','MATCHED',slot),
    (unit_b,roster[3],roster[4],true,'cafe','마포구','friend','MATCHED',slot);
  insert into app_private.socialing_preferences(unit,uid,version,windows,formats,genders,budget)
  select case when n<=2 then unit_a else unit_b end, roster[n],1,start_windows,
    array['2+2'],array['남성','여성','미공개'],20000 from generate_series(1,4) n;
  insert into app_private.friend_group_matches(id,activation_v113,expires_at) values(mid,true,slot);
  insert into app_private.socialing_matches(match,units,activity,district,composition,windows,latest_agreement,refined,experience_flow,v15)
  values(mid,array[unit_a,unit_b],'cafe','마포구','2+2',start_windows,slot-interval '2 hours',true,true,true)
  returning * into context;
  insert into public.groups(id,name,description,status,created_at,activated_at)
  values(gid,'크레딧 검증 그룹','로컬 데이터','ACTIVE',base,base);
  insert into public.group_members(group_id,user_id,joined_at) select gid,u,base from unnest(roster) u;
  insert into app_private.friend_group_queue(uid,state,match,min_age,max_age,km,schedule,occupation,purpose,budget,
    share_basics,share_photo,disclosure_at)
  select u,'ACTIVE',mid,19,99,30,array['WEEKEND'],'other','friend',20000,true,true,base from unnest(roster) u;
  update app_private.friend_group_matches set state='ACTIVE',room=gid where id=mid;
  assert (select deadline<=slot-interval '2 hours' and max_extensions=0
    from app_private.friend_group_engagement where room=gid), 'V15 group must respect deadline without extensions';
  insert into app_private.socialing_venue_hours values('mangwon','cafe',
    extract(isodow from slot at time zone 'Asia/Seoul'),'09:00','19:00',4000,false,true,slot+interval '1 day',true);
  foreach member_id in array roster loop
    assert app_private.v15_credit_record(member_id,'v15_welcome','v15_welcome',100,mid,gid), 'new grant accepted';
    assert not app_private.v15_credit_record(member_id,'v15_welcome','v15_welcome',100,mid,gid), 'duplicate grant ignored';
  end loop;

  perform set_config('request.jwt.claim.sub',roster[1]::text,true);
  result:=app_private.groups_action(roster[1],'send_message',jsonb_build_object('groupId',gid,'text','어느 쪽 산책로를 좋아하세요?'));
  message_id:=(result->>'id')::uuid;
  perform set_config('request.jwt.claim.sub',roster[2]::text,true);
  result:=app_private.groups_action(roster[2],'send_message',jsonb_build_object(
    'groupId',gid,'text','강이 보이는 길을 좋아해요.','replyId',message_id));
  message_id:=(result->>'id')::uuid;
  assert not exists(select 1 from app_private.friend_points f where f.room=gid and f.reason='v15_chat'),
    'single reply is insufficient';
  perform set_config('request.jwt.claim.sub',roster[1]::text,true);
  perform app_private.groups_action(roster[1],'send_message',jsonb_build_object(
    'groupId',gid,'text','그럼 망원 쪽은 어떠세요?','replyId',message_id));
  assert (select count(*) from app_private.friend_points f where f.room=gid and f.reason='v15_chat' and f.delta=5)=2,
    'reply chain should reward both contributors';
  begin
    -- Exercise real operations at the cutover without relying on the Edge process.
    assert public.group_moments('config',jsonb_build_object('room',gid))='{"enabled":false,"legacyPhoto":true}';
    result:=public.socialing_photo(roster[1],gid,null,'reserve',true);
    photo_id:=(result->>'id')::uuid;
    assert photo_id is not null, result::text;
    update app_private.v16_moment_policy set enabled=true;
    assert public.group_moments('config',jsonb_build_object('room',gid))='{"enabled":true,"legacyPhoto":false}';
    assert public.socialing_photo(roster[1],gid,null,'reserve',true)->>'allowed'='false';
    assert public.socialing_photo(roster[1],gid,photo_id,'publish',true)->>'allowed'='true';
    assert public.socialing_photo(roster[1],gid,photo_id,'publish',true)->>'allowed'='false';
    assert public.socialing_photo(roster[2],gid,photo_id,'read')->>'allowed'='true';

    photo_id:=gen_random_uuid();
    assert public.v16_moment_media(roster[1],gid,photo_id,'reserve',null,null,repeat('a',64))->>'state'='PENDING';
    update app_private.v16_moment_policy set enabled=false;
    assert public.v16_moment_media(roster[1],gid,photo_id,'finalize',null,null,repeat('a',64))->>'allowed'='false';
    assert public.group_moments('status',jsonb_build_object('room',gid,'id',photo_id))->>'state'='PENDING';
    update app_private.v16_moment_policy set enabled=true;
    result:=public.v16_moment_media(roster[1],gid,photo_id,'finalize',null,null,repeat('a',64));
    assert result->>'state'='PUBLISHED' and result->>'messageId' is not null;
    assert public.v16_moment_media(roster[1],gid,photo_id,'finalize',null,null,repeat('a',64))=result;
    assert (select count(*) from public.messages m where (m.id,m.group_id)=((result->>'messageId')::uuid,gid))=1;
    raise no_data_found;
  exception when no_data_found then null;
  end;
  balance_before:=app_private.friend_points_balance(roster[1]);
  pid:=app_private.socialing_select_plan(roster[1],context,gid,jsonb_build_object('activity','cafe','venue','mangwon','startsAt',slot));
  command:=jsonb_build_object('id',pid,'version',1,'agreed',true);
  result:=public.friend_commitment('status',command);
  assert result->'creditMode'='true' and result->'canDeposit'='false', 'credit without consent is unavailable';
  begin
    perform public.friend_commitment('deposit',command);
    assert false, 'missing agreement must reject deposit';
  exception when raise_exception then
    assert sqlerrm='최신 약속과 모든 참가자의 동의를 확인해 주세요.', sqlerrm;
  end;
  foreach member_id in array roster loop
    perform set_config('request.jwt.claim.sub',member_id::text,true);
    perform app_private.friend_engagement_agreement(member_id,pid,1,true);
  end loop;
  perform set_config('request.jwt.claim.sub',roster[1]::text,true);
  result:=public.friend_commitment('deposit',command);
  assert result->>'deposit'='HELD' and result->>'status'='CONSENT_PENDING', result::text;
  perform public.friend_commitment('deposit',command);
  assert app_private.friend_points_balance(roster[1])=balance_before-20, 'false duplicate debit';
  assert (select not app_private.v12_payment_eligible(roster[1],p) from app_private.v7_proposals p where id=pid),
    'V15 appointment cannot enter the cash payment path';

  perform app_private.socialing_select_plan(roster[1],context,gid,
    jsonb_build_object('activity','cafe','venue','mangwon','startsAt',slot+interval '30 minutes','version',1));
  assert app_private.friend_points_balance(roster[1])=balance_before, 'revision must return old hold';
  begin
    perform public.friend_commitment('deposit',command);
    assert false, 'outdated version must reject deposit';
  exception when raise_exception then assert sqlerrm='최신 약속과 참가 조건을 확인해 주세요.', sqlerrm;
  end;

  command:=command||'{"version":2}';
  foreach member_id in array roster loop
    perform set_config('request.jwt.claim.sub',member_id::text,true);
    perform app_private.friend_engagement_agreement(member_id,pid,2,true);
  end loop;
  perform set_config('request.jwt.claim.sub',roster[1]::text,true);
  perform public.friend_commitment('deposit',command);
  result:=public.friend_commitment('cancel',command);
  assert result->>'status'='CONSENT_PENDING' and result->>'cancelCount'='1', result::text;
  result:=public.friend_commitment('cancel',command||'{"agreed":false}');
  assert result->>'cancelCount'='0', result::text;
  foreach member_id in array roster loop
    perform set_config('request.jwt.claim.sub',member_id::text,true);
    result:=public.friend_commitment('cancel',command);
  end loop;
  assert result->>'status'='CANCELLED' and app_private.friend_points_balance(roster[1])=balance_before,
    'unanimous cancellation must release existing credits';

  perform set_config('request.jwt.claim.sub',roster[1]::text,true);
  pid:=app_private.socialing_select_plan(roster[1],context,gid,
    jsonb_build_object('activity','cafe','venue','mangwon','startsAt',slot+interval '30 minutes'));
  command:=jsonb_build_object('id',pid,'version',1,'agreed',true);
  foreach member_id in array roster loop
    perform set_config('request.jwt.claim.sub',member_id::text,true);
    perform app_private.friend_engagement_agreement(member_id,pid,1,true);
  end loop;
  perform set_config('request.jwt.claim.sub',roster[1]::text,true);
  perform public.friend_commitment('deposit',command);
  update app_private.v7_proposals set expires_at=base-interval '1 second' where id=pid;
  perform app_private.friend_commitment_tick();
  result:=public.friend_commitment('status',command);
  assert result->>'status'='EXPIRED' and result->>'deposit'='REFUNDED', result::text;

  pid:=app_private.socialing_select_plan(roster[1],context,gid,
    jsonb_build_object('activity','cafe','venue','mangwon','startsAt',slot+interval '30 minutes'));
  command:=jsonb_build_object('id',pid,'version',1,'agreed',true);
  foreach member_id in array roster loop
    perform set_config('request.jwt.claim.sub',member_id::text,true);
    perform app_private.friend_engagement_agreement(member_id,pid,1,true);
  end loop;
  foreach member_id in array roster loop
    perform set_config('request.jwt.claim.sub',member_id::text,true);
    result:=public.friend_commitment('deposit',command);
  end loop;
  assert result->>'status'='CONFIRMED' and result->>'funded'='4', result::text;
  assert not exists(select 1 from app_private.v7_mock_deposits where proposal_id=pid), 'unexpected cash mock deposit';
  assert not exists(select 1 from app_private.v12_payments where proposal=pid), 'unexpected real payment';

  update app_private.runtime set test_now=slot+interval '30 minutes';
  foreach member_id in array roster[1:3] loop
    perform set_config('request.jwt.claim.sub',member_id::text,true);
    result:=public.friend_commitment('challenge',command);
    assert result ? 'nonce', result::text;
    result:=public.friend_commitment('checkin',command||jsonb_build_object('nonce',result->'nonce',
      'measuredAt',clock_timestamp(),'accuracy',5,'lon',126.8959,'lat',37.5539));
    assert result->>'status'='CHECKED_IN', result::text;
    assert exists(select 1 from app_private.v15_escrow e where e.proposal=pid and e.person=member_id
      and e.version=1 and e.state='RETURNED' and e.settlement='GPS'), 'GPS must return credits';
  end loop;
  assert app_private.friend_points_balance(roster[1])=balance_before+30, 'verified quorum awards thirty credits';
  update app_private.runtime set test_now=slot+interval '4 hours';
  perform set_config('request.jwt.claim.sub',ops::text,true);
  assert public.friend_commitment('status',command) is null, 'outsider received private commitment';
  begin
    perform public.friend_commitment('review',command||jsonb_build_object('person',roster[4],'decision','NO_SHOW','evidence','확인되지 않은 대기 정보만으로 확정 시도'));
    assert false, 'absence without participant evidence must reject';
  exception when raise_exception then assert sqlerrm='당사자의 설명과 독립 참석 증거를 확인해 주세요.', sqlerrm;
  end;
  perform set_config('request.jwt.claim.sub',roster[4]::text,true);
  result:=public.friend_commitment('dispute',command||jsonb_build_object('reason','제시된 장소에 도착하지 못했습니다.'));
  assert result->>'review'='OPEN', result::text;
  perform set_config('request.jwt.claim.sub',ops::text,true);
  assert exists(
    select 1 from jsonb_array_elements(public.friend_commitment('review_queue')) item
    where item->>'activity'=pid::text and item->>'person'=roster[4]::text and item->>'creditMode'='true'
  ), 'V15 review omitted a disputed credit escrow';
  assert public.friend_commitment('review',command||jsonb_build_object('person',roster[4],'decision','NO_SHOW',
    'evidence','지난 체크인 시각, 참가자 확인 및 본인 설명을 검토했습니다.'))='true', 'review failed';
  perform set_config('request.jwt.claim.sub',roster[4]::text,true);
  result:=public.friend_points('wallet','{}');
  assert result#>>'{reliability,verifiedFailures}'='1', result::text;
  assert public.friend_commitment('memory_status',command) is null, 'unverified participation grants memory access';
  result:=public.friend_commitment('dispute',command||jsonb_build_object('reason','판정 근거 이의제기와 반환을 요청합니다.'));
  assert result->>'review'='OPEN', result::text;
  perform set_config('request.jwt.claim.sub',ops::text,true);
  assert public.friend_commitment('review',command||jsonb_build_object('person',roster[4],'decision','REFUND'))='true',
    'appeal should reverse forfeiture';
  perform set_config('request.jwt.claim.sub',roster[4]::text,true);
  result:=public.friend_points('wallet','{}');
  assert result#>>'{reliability,verifiedFailures}'='0', result::text;

  perform set_config('request.jwt.claim.sub',roster[1]::text,true);
  result:=public.friend_commitment('memory_note',command||jsonb_build_object('note','한강을 걸으며 이야기했어요.'));
  assert result->>'note'='한강을 걸으며 이야기했어요.' and result->>'canRemove'='true', result::text;
  perform public.friend_commitment('memory_note',command||jsonb_build_object('note','한강을 걸으며 이야기했어요.'));
  assert app_private.friend_points_balance(roster[1])=balance_before+40, 'memory credit must be granted once';
  result:=public.friend_points('wallet','{}');
  assert result#>>'{reliability,verified}'='1' and result#>>'{reliability,verifiedFailures}'='0', result::text;
  assert exists(select 1 from jsonb_array_elements(result->'entries') entry
    where entry->>'source'='earned' and entry->>'synthetic'='true'), result::text;
  result:=public.friend_commitment('memory_remove',command);
  assert result->>'note' is null, 'deleted memory remains visible';
  assert not has_function_privilege('authenticated','public.v15_album_photo(uuid,uuid,uuid,uuid,text,boolean)','EXECUTE'),
    'only the photo service may manage reservations';
  assert has_function_privilege('service_role','public.v15_album_photo(uuid,uuid,uuid,uuid,text,boolean)','EXECUTE'),
    'photo service must retain appointment album access';
  assert not has_function_privilege('service_role','app_private.socialing_photo(uuid,uuid,uuid,text,boolean)','EXECUTE')
    and not has_function_privilege('authenticated','app_private.socialing_photo(uuid,uuid,uuid,text,boolean)','EXECUTE'),
    'internal photo writes must be reachable only through the appointment checks';
  result:=public.v15_album_photo(roster[1],gid,pid,null,'reserve',true);
  assert result->>'allowed'='false', 'photo upload must wait for verified attendee consent';
  foreach member_id in array roster[1:3] loop
    perform set_config('request.jwt.claim.sub',member_id::text,true);
    result:=public.friend_commitment('memory_photo_consent',command);
  end loop;
  assert result->>'canUpload'='true', result::text;
  result:=public.v15_album_photo(roster[1],gid,pid,null,'reserve',true);
  photo_id:=(result->>'id')::uuid;
  assert photo_id is not null, result::text;
  assert public.socialing_photo(roster[1],gid,photo_id,'publish',true)->>'allowed'='false',
    'the old publish endpoint must reject even an appointment reservation';
  assert public.v15_album_photo(roster[1],gid,pid,photo_id,'publish',true)->>'allowed'='true', 'photo publication failed';
  assert public.socialing_photo(roster[2],gid,photo_id,'read')->>'allowed'='true', 'verified peer must receive access';
  assert public.socialing_photo(roster[4],gid,photo_id,'read')->>'allowed'='false', 'unverified person received photo access';
  assert app_private.friend_points_balance(roster[1])=balance_before+40, 'text-plus-photo memory award exceeded once';
  result:=public.friend_commitment('memory_photo_consent',command||'{"agreed":false}');
  assert result->>'canUpload'='false' and result->'photos'='[]', result::text;
  assert public.socialing_photo(roster[1],gid,photo_id,'read')->>'allowed'='false', 'revocation must close access immediately';
  assert public.v15_album_photo(roster[1],gid,pid,photo_id,'publish',true)->>'allowed'='false', 'revoked photo cannot republish';
  perform public.friend_commitment('memory_photo_consent',command);
  result:=public.v15_album_photo(roster[1],gid,pid,null,'reserve',true);
  photo_id:=(result->>'id')::uuid;
  assert public.v15_album_photo(roster[1],gid,pid,photo_id,'publish',true)->>'allowed'='true', 'consent renewed for new photo';
  perform set_config('request.jwt.claim.sub',roster[4]::text,true);
  begin
    perform public.socialing_shares('report',jsonb_build_object('room',gid,'id',photo_id));
    assert false, 'an inaccessible album photo cannot be reported by id';
  exception when raise_exception then assert sqlerrm='이 공유를 신고할 수 없어요.', sqlerrm;
  end;
  begin
    perform set_config('request.jwt.claim.sub',roster[2]::text,true);
    assert public.socialing_shares('report',jsonb_build_object('room',gid,'id',photo_id))='true';
    assert exists(select 1 from public.reports where reporter=roster[2] and target_group=gid
      and target_user=roster[1] and reason='소셜링 공유 신고 '||photo_id), 'report evidence must remain';
    assert exists(select 1 from app_private.friend_group_matches where id=mid and state='CLOSED'), 'reported group must close';
    assert exists(select 1 from app_private.socialing_shares where id=photo_id), 'room closure must retain photo metadata';
    assert public.socialing_photo(roster[2],gid,photo_id,'read')->>'allowed'='false', 'reported photo must be private';
    raise no_data_found;
  exception when no_data_found then null;
  end;
  begin
    -- Leave the old context while keeping attendance and the account's receiving setting.
    update public.group_members set left_at=app_private.clock() where group_id=gid and user_id=any(next_roster);
    insert into app_private.friend_group_matches(id,activation_v113,expires_at)
      values(next_match,true,app_private.clock()+interval '1 day');
    insert into public.groups(id,name,description,status,created_at,activated_at)
      values(next_room,'새 친구 그룹','격리 테스트','ACTIVE',app_private.clock(),app_private.clock());
    insert into public.group_members(group_id,user_id,joined_at)
      select next_room,member,app_private.clock() from unnest(next_roster) member;
    insert into app_private.friend_group_queue(uid,state,match,min_age,max_age,km,schedule,occupation,purpose,budget,
      share_basics,share_photo,disclosure_at,receive)
      select member,'ACTIVE',next_match,19,99,30,array['WEEKEND'],'other','friend',20000,true,true,app_private.clock(),true
      from unnest(next_roster) member
      on conflict(uid) do update set state=excluded.state,match=excluded.match;
    update app_private.friend_group_matches set state='ACTIVE',room=next_room where id=next_match;
    update app_private.friend_group_queue set receive=true where uid=any(roster);
    perform set_config('request.jwt.claim.sub',roster[1]::text,true);
    assert public.friend_group('status','{}')->>'room'=next_room::text, 'the attendee must have a different active group';
    result:=public.activity_connections('appointment_peers',command);
    assert jsonb_array_length(result)=2 and result @> jsonb_build_array(jsonb_build_object(
      'id',roster[2],'room',gid,'canRequest',true)), jsonb_build_object('peers',result,'clock',app_private.clock(),
      'appointment',(select jsonb_build_object('status',p.status,'end',p.ends_at,'room',a.room)
        from app_private.v7_proposals p join app_private.friend_group_activities a on a.id=p.id where p.id=pid),
      'verified',array[app_private.v7_verified_attendee(pid,roster[1]),app_private.v7_verified_attendee(pid,roster[2])],
      'blocked',app_private.discovery_blocked(roster[1],roster[2]))::text;
    assert not public.can_read_group_chat(gid), 'the archived appointment must not grant room access';
    assert not app_private.v82_people_scope(roster[1],roster[4],'friend_group',gid), 'no-show has no archived access';
    assert not app_private.v82_people_scope(roster[1],roster[2],'friend_group',gen_random_uuid()), 'room must match attendance';
    update app_private.friend_group_queue set receive=false where uid=roster[2];
    assert not app_private.v82_people_scope(roster[1],roster[2],'friend_group',gid), 'must honor the receiving setting';
    update app_private.friend_group_queue set receive=true where uid=roster[2];
    assert public.friend_points('interest',jsonb_build_object('scope','friend_group','id',gid,
      'peer',roster[2],'message','다음에도 산책할까요?'))='true', 'archived peer request failed';
    select i.id into introduction_id from app_private.activity_introductions i where (i.sender,i.recipient)=(roster[1],roster[2]);
    perform set_config('request.jwt.claim.sub',roster[2]::text,true);
    assert public.activity_connections('inbox') @> jsonb_build_array(jsonb_build_object(
      'id',introduction_id,'state','PENDING')), 'the archived request is missing from the recipient inbox';
    perform public.activity_connections('accept',jsonb_build_object('id',introduction_id));
    assert public.activity_connections('appointment_peers',command) @> jsonb_build_array(jsonb_build_object(
      'id',roster[1],'chatId',introduction_id,'jointAllowed',true)), 'accepted conversation and joint proposal must be available';
    perform set_config('request.jwt.claim.sub',roster[4]::text,true);
    assert public.activity_connections('appointment_peers',command)='[]', 'nonattendee received archived profiles';
    perform set_config('request.jwt.claim.sub',roster[1]::text,true);
    begin
      insert into public.reports(reporter,target_user,reason,created_at)
        values(roster[1],roster[2],'격리된 참석자 신고 검증',app_private.clock());
      assert not public.activity_connections('appointment_peers',command) @> jsonb_build_array(jsonb_build_object(
        'id',roster[2])), 'reported attendees must be excluded under the existing safety gate';
      raise no_data_found;
    exception when no_data_found then null;
    end;
    insert into public.user_blocks(blocker,blocked) values(roster[1],roster[2]);
    perform set_config('request.jwt.claim.sub',roster[1]::text,true);
    assert not public.activity_connections('appointment_peers',command) @> jsonb_build_array(jsonb_build_object(
      'id',roster[2])), 'blocked attendees must disappear';
    raise no_data_found;
  exception when no_data_found then null;
  end;
  insert into public.user_blocks(blocker,blocked) values(roster[1],roster[2]);
  assert exists(select 1 from app_private.friend_group_matches where id=mid and state='CLOSED'), 'blocked group must close';
  assert exists(select 1 from app_private.v7_proposals where id=pid and status='CONFIRMED'), 'completed evidence must remain';
  assert not has_table_privilege('authenticated','app_private.v15_escrow','SELECT'), 'escrow table should be private';
end $$;
rollback;
