-- V17.1 product pruning, step 2: migration 152 retired the new-creation
-- entry points behind public wrappers. This migration removes the dead
-- branches from the private bodies themselves, so the retired behavior no
-- longer exists anywhere, instead of only being unreachable. Each body is
-- the previous definition with only the retired branches deleted; every
-- preserved action, validation, lock, rate limit, security definer and
-- search_path is unchanged, and create-or-replace keeps the existing ACLs
-- (browser roles still cannot execute the private bodies). No table or row
-- is deleted: existing invitations, stories, waits, intents, applications
-- and records all stay readable and finishable through the preserved paths.
-- v82_people is intentionally not touched here.

-- Lightning invitee lookup reads (groups/candidates/venues) are gone; list/detail stay.
create or replace function app_private.lightning_read(action text, body jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid:=auth.uid(); target uuid:=(body->>'target')::uuid; gid uuid:=(body->>'groupId')::uuid;
begin
  if uid is null or not app_private.active(uid) then raise exception '가입 및 인증을 완료해 주세요.'; end if;
  perform app_private.limit_action(uid,'lightning_read',60);
  if action='list' then
    return (select coalesce(jsonb_agg(card order by starts_at desc),'[]') from (
      select app_private.lightning_card(uid,m) card,m.starts_at from app_private.lightning_meetings m
      where m.host=uid or exists(select 1 from app_private.lightning_invitations i where i.meeting_id=m.id
        and i.recipient=uid and app_private.met_in_group(uid,m.host,m.group_id))
      order by m.starts_at desc limit 60) x where card is not null);
  elsif action='detail' then
    return (select app_private.lightning_card(uid,m) from app_private.lightning_meetings m where m.id=(body->>'id')::uuid);
  end if;
  raise exception '지원하지 않는 조회예요.';
end $function$;
revoke all on function app_private.lightning_read(text,jsonb) from public,anon,authenticated,service_role;

-- Lightning create/revise bodies are gone; cancel/accept/decline/withdraw/complete stay.
create or replace function app_private.lightning_write(action text, body jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid:=auth.uid(); mid uuid:=(body->>'id')::uuid; gid uuid; recipients uuid[]; requested uuid;
  t timestamptz; start_time timestamptz; cutoff timestamptz; raw_note text; notice_user uuid;
  m app_private.lightning_meetings; venue_row app_private.lightning_venues; response text; old_status text; new_status text;
begin
  if uid is null or not app_private.active(uid) then raise exception '가입 및 인증을 완료해 주세요.'; end if;
  if length(body::text)>2000 then raise exception '입력 범위를 확인해 주세요.'; end if;
  perform app_private.limit_action(uid,'lightning_write',12);
  perform pg_advisory_xact_lock_shared(21437,1);
  if not app_private.active(uid) then raise exception '가입 및 인증을 완료해 주세요.'; end if;
  t:=case when app_private.mock() then app_private.clock() else clock_timestamp() end;

  select * into m from app_private.lightning_meetings where id=mid for update;
  t:=case when app_private.mock() then app_private.clock() else clock_timestamp() end;
  if m.id is null or app_private.lightning_card(uid,m) is null then raise exception '이 번개약속을 이용할 수 없어요.'; end if;
  if m.version is distinct from (body->>'version')::int then raise exception '약속이 바뀌었어요. 최신 내용을 확인해 주세요.'; end if;
  old_status:=app_private.lightning_status(m);
  if old_status not in ('PENDING','CONFIRMED') and (old_status,action)<>('COMPLETED','complete') then
    if action='cancel' and old_status='CANCELLED' and m.host=uid then return app_private.lightning_card(uid,m); end if;
    raise exception '이미 끝난 번개약속이에요.';
  end if;
  gid:=m.group_id;

  if action='cancel' then
    if m.host<>uid or t>=m.starts_at then raise exception '약속 시작 전 개설자만 취소할 수 있어요.'; end if;
    update app_private.lightning_meetings set status='CANCELLED' where id=m.id returning * into m;
    for notice_user in select i.recipient from app_private.lightning_invitations i where i.meeting_id=m.id and i.status in ('INVITED','ACCEPTED') loop
      perform app_private.lightning_notice(m,notice_user,uid,'cancel','약속이 취소됐어요');
    end loop;
  elsif action in ('accept','decline','withdraw') then
    select status into response from app_private.lightning_invitations where meeting_id=m.id and recipient=uid;
    if (action,response) in (('accept','ACCEPTED'),('decline','DECLINED'),('withdraw','WITHDRAWN')) then
      return app_private.lightning_card(uid,m);
    end if;
    if response is null or (action in ('accept','decline') and (response<>'INVITED' or t>=m.respond_by))
      or (action='withdraw' and (response<>'ACCEPTED' or t>=m.starts_at)) then
      raise exception '응답할 수 있는 초대가 아니에요.';
    end if;
    if action='accept' and (app_private.lightning_accepted(m.id)>=5 or exists(
      select 1 from app_private.lightning_invitations i where i.meeting_id=m.id and i.status='ACCEPTED'
        and not app_private.met_in_group(uid,i.recipient,gid)
    )) then raise exception '현재 참여 중인 친구들과 함께할 수 없어요.'; end if;
    update app_private.lightning_invitations set status=case action
      when 'accept' then 'ACCEPTED' when 'decline' then 'DECLINED' else 'WITHDRAWN' end,updated_at=t
      where meeting_id=m.id and recipient=uid;
    new_status:=app_private.lightning_status(m);
    update app_private.lightning_meetings set status=new_status where id=m.id returning * into m;
    perform app_private.event(uid,'lightning_'||action,m.id);
    perform app_private.lightning_notice(m,m.host,uid,action||uid::text,case action when 'accept' then '친구가 초대를 수락했어요'
      when 'decline' then '친구가 초대에 응답했어요' else '친구가 참석을 취소했어요' end);
    if action='accept' then
      for notice_user in select i.recipient from app_private.lightning_invitations i
        where i.meeting_id=m.id and i.status='ACCEPTED' and i.recipient<>uid loop
        perform app_private.lightning_notice(m,notice_user,uid,'participant:'||uid,'새 참석자가 합류했어요');
      end loop;
    end if;
    if new_status='CONFIRMED' and old_status<>'CONFIRMED' then
      perform app_private.lightning_notice(m,uid,m.host,'confirmed','약속이 성립했어요');
    end if;
  elsif action='complete' then
    if old_status not in ('CONFIRMED','COMPLETED') or t<m.starts_at or t>m.starts_at+interval '7 days'
      or (uid<>m.host and not exists(select 1 from app_private.lightning_invitations i
        where i.meeting_id=m.id and i.recipient=uid and i.status='ACCEPTED')) then
      raise exception '참석자가 약속 시간 이후에 만남을 확인할 수 있어요.';
    end if;
    insert into app_private.lightning_attendance values(m.id,uid,t) on conflict do nothing;
    if old_status='CONFIRMED' and exists(select 1 from app_private.lightning_attendance a where a.meeting_id=m.id and a.user_id=m.host)
      and exists(select 1 from app_private.lightning_attendance a join app_private.lightning_invitations i
        on i.meeting_id=a.meeting_id and i.recipient=a.user_id and i.status='ACCEPTED'
        where a.meeting_id=m.id and app_private.met_in_group(m.host,a.user_id,m.group_id)) then
      update app_private.lightning_meetings set status='COMPLETED' where id=m.id returning * into m;
      perform app_private.event(uid,'lightning_completed',m.id);
      for notice_user in select i.recipient from app_private.lightning_invitations i
        where i.meeting_id=m.id and i.status='ACCEPTED' loop
        perform app_private.lightning_notice(m,notice_user,m.host,'completed','만남이 완료됐어요');
      end loop;
    end if;
  else raise exception '지원하지 않는 요청이에요.';
  end if;
  return app_private.lightning_card(uid,m);
end $function$;
revoke all on function app_private.lightning_write(text,jsonb) from public,anon,authenticated,service_role;

-- Story set/set_v7 posting is gone and canPost is always false; get/view/discover/photo/clear/report stay.
create or replace function app_private.social_story(action text, body jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid:=auth.uid(); t timestamptz:=app_private.clock(); note text; audience text;
  kind_value text:=coalesce(body->>'kind','TEXT'); strength int; lifetime interval;
  unchanged boolean; expected text:=body->>'expectedStoryId';
  expected_version text:=body->>'expectedVersion';
  story app_private.social_stories; target uuid; report uuid; card jsonb; category text;
  v7_request boolean:=action in ('get_v7','view_v7','clear_v7','report_v7','photo_v7','discover_v7');
  activity_value text; purpose_value text; available_value timestamptz; duration_value int; budget_value int;
  accepts_value boolean:=false; image_value bytea;
begin
  if uid is null or app_private.active(uid) is distinct from true then raise exception '가입 및 인증을 완료해 주세요.'; end if;
  if length((body-'photo')::text)>(case when v7_request then 1200 else 600 end)
    or length(body->>'photo')>350000 or (body ? 'photo') then
    raise exception '입력 항목을 확인해 주세요.';
  end if;
  if action in ('clear','report','clear_v7','report_v7') then
    perform app_private.lock_state();
    t:=app_private.clock();
  end if;
  if action in ('get','get_v7') then
    perform app_private.limit_action(uid,'story_read',90);
  elsif action in ('view','view_v7') then
    perform app_private.limit_action(uid,'story_view',90);
    if v7_request then return app_private.story_v7_visible(uid,(body->>'id')::uuid); end if;
    return app_private.story_visible(uid,(body->>'id')::uuid);
  elsif action='discover_v7' then
    perform app_private.limit_action(uid,'story_discover',45);
    return (select coalesce(jsonb_agg(recent.card order by recent.created_at desc,recent.id),'[]') from (
      select jsonb_build_object('id',p.user_id,'nickname',p.nickname,'story',visible.card,
        'canOpenProfile',app_private.v7_pair(uid,s.user_id)
          and exists(select 1 from app_private.v7_preferences pref where pref.user_id=s.user_id and pref.discoverable)) as card,s.created_at,s.id
      from app_private.social_stories s join public.profiles p using(user_id)
      cross join lateral (select app_private.story_v7_visible(uid,s.user_id) as card) visible
      where s.v7 and s.user_id<>uid and s.text is not null and s.expires_at>t and visible.card is not null
      order by s.created_at desc,s.id limit 8
    ) recent);
  elsif action='photo_v7' then
    perform app_private.limit_action(uid,'story_photo',120);
    target:=(body->>'id')::uuid;
    select * into story from app_private.social_stories where user_id=target and v7 and text is not null and expires_at>t
      and id=(body->>'storyId')::uuid and version=(body->>'version')::uuid;
    if found and (target=uid or app_private.story_v7_visible(uid,target) is not null) then
      return to_jsonb(translate(encode(story.photo,'base64'),E'\n\r',''));
    end if;
    return null;
  elsif action in ('clear','clear_v7') then
    perform app_private.limit_action(uid,'story_write',6);
    update app_private.social_stories set text=null,version=gen_random_uuid(),photo=null,accepts_proposals=false,
      activity_id=null,available_at=null,duration_minutes=null,budget_max=null,purpose=null
      where user_id=uid and text is not null and (v7_request or not v7)
      and (not v7_request or (expected is not null and expected_version is not null))
      and (expected is null or id::text=expected) and (expected_version is null or version::text=expected_version);
    if not found and exists(select 1 from app_private.social_stories where user_id=uid and text is not null and expires_at>t) then
      raise exception '스토리가 바뀌었어요. 다시 확인해 주세요.';
    end if;
  elsif action in ('report','report_v7') then
    perform app_private.limit_action(uid,'story_report',6);
    target:=(body->>'id')::uuid;
    category:=body->>'category';
    if category is null or category not in ('스팸','성희롱','개인정보 침해','괴롭힘 및 기타') then
      raise exception '신고 사유를 선택해 주세요.';
    end if;
    card:=case when v7_request then app_private.story_v7_visible(uid,target) else app_private.story_visible(uid,target) end;
    if uid=target or card is null or card->>'id' is distinct from body->>'storyId' then
      raise exception '지금 확인할 수 있는 스토리가 아니에요.';
    end if;
    if not exists(select 1 from app_private.story_report_evidence where story_id=(card->>'id')::uuid and reporter=uid) then
      insert into public.reports(reporter,target_user,reason,created_at)
        values(uid,target,'스토리 · '||category,t) returning id into report;
      insert into app_private.story_report_evidence values(report,(card->>'id')::uuid,uid,card->>'text',t+interval '90 days');
    end if;
    return jsonb_build_object('ok',true);
  else
    raise exception '지원하지 않는 요청이에요.';
  end if;
  select * into story from app_private.social_stories where user_id=uid;
  if v7_request then
    return jsonb_build_object('now',t,'story',app_private.story_v7_card(story)||jsonb_build_object('scope',story.scope),
      'savedScope',case when story.v7 then story.scope end,'savedVersion',story.version,'canPost',false);
  end if;
  if story.v7 and story.text is not null and story.expires_at>t then
    return jsonb_build_object('now',t,'story',null,'savedScope',null,'canPost',false,'v7Active',true);
  end if;
  return jsonb_build_object('now',t,'story',app_private.story_card(story)||jsonb_build_object('scope',story.scope,'version',story.version),
    'savedScope',story.scope,'canPost',false);
end $function$;
revoke all on function app_private.social_story(text,jsonb) from public,anon,authenticated,service_role;

-- Availability registration, quest start and role claim are gone; clearing, completing, releasing, followups, memories and preferences stay.
create or replace function app_private.group_experience_write(action text, body jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid:=auth.uid(); gid uuid:=(body->>'groupId')::uuid; mid uuid:=(body->>'meetingId')::uuid;
  aid uuid:=(body->>'activityId')::uuid; t timestamptz:=app_private.clock(); start_time timestamptz; end_time timestamptz;
  choice text; season_month date; scope_key text;
begin
  if uid is null or not app_private.active(uid) then raise exception '가입 및 인증을 완료해 주세요.'; end if;
  if length(body::text)>3500 then raise exception '요청이 너무 길어요.'; end if;
  perform app_private.limit_action(uid,'group_experience_write',55);
  perform pg_advisory_xact_lock_shared(21437,1);
  if mid is not null then select group_id into gid from public.meetings where id=mid; end if;
  if gid is not null then
    perform pg_advisory_xact_lock(hashtextextended(gid::text,21437));
    if not app_private.member(uid,gid) then raise exception '현재 그룹 구성원만 이용할 수 있어요.'; end if;
  end if;

  case action
    when 'availability_clear' then
      perform app_private.require_experience(uid,'availability');
      scope_key:=coalesce(gid::text,'friends');
      delete from app_private.availability_windows where user_id=uid and scope=scope_key;
    when 'followup' then
      perform app_private.require_experience(uid,'meeting_followups');
      if not app_private.attended_verified(uid,mid) or coalesce(body->>'answer','') not in ('again','later','enough') then
        raise exception '본인이 참여한 인증 약속에서만 응답할 수 있어요.';
      end if;
      insert into app_private.meeting_followups values(mid,uid,body->>'answer',t) on conflict do nothing;
      if found then perform app_private.event(uid,'followup_submitted',mid); end if;
    when 'memory_save','memory_delete' then
      perform app_private.require_experience(uid,'group_memories');
      if not app_private.attended_verified(uid,mid) then raise exception '본인이 참석한 만남의 기록만 남길 수 있어요.'; end if;
      if action='memory_delete' then
        delete from app_private.group_memories where meeting_id=mid and owner_id=uid;
      else
        if length(trim(coalesce(body->>'note',''))) not between 1 and 300
          or jsonb_typeof(body->'revisit') is distinct from 'boolean' then raise exception '한 줄 기록을 확인해 주세요.'; end if;
        insert into app_private.group_memories values(mid,uid,trim(body->>'note'),(body->>'revisit')::boolean,t)
          on conflict(meeting_id) do update set note=excluded.note,revisit=excluded.revisit,updated_at=t
          where group_memories.owner_id=uid;
        if not found then raise exception '작성자만 이 기록을 고칠 수 있어요.'; end if;
        perform app_private.event(uid,'memory_saved',mid);
      end if;
    when 'quest_complete' then
      perform app_private.require_experience(uid,'group_quests');
      if gid is null or not app_private.open_group(gid) then raise exception '활성 그룹에서만 퀘스트를 진행할 수 있어요.'; end if;
      season_month:=date_trunc('month',t at time zone 'Asia/Seoul')::date;
      choice:=body->>'quest';
      if (body->'confirmed') is distinct from 'true'::jsonb then raise exception '활동을 함께 마쳤는지 확인해 주세요.'; end if;
      update app_private.group_quests set completed_at=t
        where group_id=gid and quest=choice and season=season_month and completed_at is null;
      if found then perform app_private.event(uid,'quest_completed',gid);
      elsif not exists(select 1 from app_private.group_quests where group_id=gid and quest=choice and season=season_month)
        then raise exception '이번 달에 시작한 퀘스트만 완료할 수 있어요.'; end if;
    when 'role_release' then
      perform app_private.require_experience(uid,'group_planner');
      if gid is null or not app_private.open_group(gid) then raise exception '활성 그룹에서만 역할을 정할 수 있어요.'; end if;
      choice:=body->>'role';
      delete from app_private.group_plan_roles where group_id=gid and activity_id=aid and role=choice and assignee=uid;
    when 'preferences' then
      insert into app_private.experience_preferences(user_id,groups,meetings,saved_events,trends,quests,followups,quiet_from,quiet_until)
      values(uid,(body->>'groups')::boolean,(body->>'meetings')::boolean,(body->>'saved_events')::boolean,
        (body->>'trends')::boolean,(body->>'quests')::boolean,(body->>'followups')::boolean,(body->>'quiet_from')::int,(body->>'quiet_until')::int)
      on conflict(user_id) do update set groups=excluded.groups,meetings=excluded.meetings,saved_events=excluded.saved_events,
        trends=excluded.trends,quests=excluded.quests,followups=excluded.followups,quiet_from=excluded.quiet_from,quiet_until=excluded.quiet_until;
    else raise exception '지원하지 않는 그룹 요청입니다.';
  end case;
  return jsonb_build_object('ok',true);
end $function$;
revoke all on function app_private.group_experience_write(text,jsonb) from public,anon,authenticated,service_role;

-- New waitlist entries are gone; catalog/visit/cohort/track/my_wait/withdraw and operator actions stay.
create or replace function app_private.v7_market(action text, body jsonb default '{}'::jsonb) returns jsonb
language plpgsql security definer set search_path='' as $$
declare
  uid uuid := auth.uid();
  region_key text := body->>'region'; activity_key text := body->>'activity'; slot_key text := body->>'slot';
  event_key text := body->>'event'; cohort_key text; today date := (now() at time zone 'Asia/Seoul')::date;
  w app_private.v7_market_wait;
  experiments boolean := (select enabled from app_private.v7_market_experiment);
begin
  if body is null or jsonb_typeof(body)<>'object' or length(body::text)>500 then
    raise exception '요청을 확인해 주세요.';
  end if;

  if action='catalog' then
    -- No filter input, totals, per-listing detail, counts below five, or overlapping rollups.
    return jsonb_build_object(
      'campaigns',coalesce((select jsonb_agg(jsonb_build_object('region',c.region,'activity',c.activity,'slot',c.slot,'label',a.label)
        order by c.region,c.activity,c.slot) from app_private.v7_market_campaigns c
        join app_private.intent_activities a on a.id=c.activity where c.enabled and a.active),'[]'::jsonb),
      'cells',coalesce((select jsonb_agg(jsonb_build_object('region',s.region,'activity',s.activity,'slot',s.slot,
        'band',case when s.total<10 then '5–9' when s.total<20 then '10–19' else '20+' end)
        order by s.region,s.activity,s.slot) from (
        select region,activity,slot,count(*) total from app_private.v7_market_open_supply()
        group by region,activity,slot having count(*)>=5
      ) s),'[]'::jsonb));
  end if;

  if action='visit' then
    if experiments and uid is null and event_key in ('preview_viewed','preview_filtered')
      and body->>'visitor' ~ '^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$'
    then
      insert into app_private.v7_market_visits values(today,
        extensions.digest(today::text||':'||(body->>'visitor'),'sha256'),event_key) on conflict do nothing;
    end if;
    return 'true'::jsonb;
  end if;

  if app_private.active(uid) is distinct from true then raise exception '가입을 완료한 뒤 이용할 수 있어요.'; end if;
  perform app_private.limit_action(uid,'v7_market',75);

  if action in ('cohort','track') then
    if not experiments then return 'null'::jsonb; end if;
    select cohort into cohort_key from app_private.v7_market_assignments where user_id=uid;
    if cohort_key is null and action='cohort' then
      insert into app_private.v7_market_assignments(user_id,cohort) values(uid,
        (array['A','B','C'])[1+mod(get_byte(extensions.digest('v7-market-1:'||uid::text,'sha256'),0),3)])
        on conflict(user_id) do nothing;
      select cohort into cohort_key from app_private.v7_market_assignments where user_id=uid;
    end if;
    if action='cohort' then return jsonb_build_object('cohort',cohort_key); end if;
    if cohort_key is not null and event_key in ('people_browsed','activities_browsed','opportunity_viewed','proposal_viewed') then
      insert into public.audit_logs(actor,event,created_at) values(uid,'v7_market_'||event_key,now()) on conflict do nothing;
    end if;
    return 'null'::jsonb;
  end if;

  if action='my_wait' then
    return coalesce((select jsonb_agg(jsonb_build_object('id',id,'region',region,'activity',activity,'slot',slot,'status',status)
      order by created_at desc,id) from app_private.v7_market_wait where user_id=uid and status<>'WITHDRAWN'),'[]'::jsonb);
  end if;
  if action='withdraw' then
    update app_private.v7_market_wait set status='WITHDRAWN' where id::text=body->>'id' and user_id=uid;
    return 'true'::jsonb;
  end if;

  if action='ops_access' then return to_jsonb(app_private.can_operate_content(uid)); end if;
  if not app_private.can_operate_content(uid) then raise exception '운영 권한이 필요해요.'; end if;
  if action='ops_catalog' then
    return jsonb_build_object(
      'enabled',experiments,'canRunExperiment',app_private.is_admin(uid),
      'activities',coalesce((select jsonb_agg(jsonb_build_object('id',id,'label',label) order by label,id)
        from app_private.intent_activities where active),'[]'::jsonb),
      'campaigns',coalesce((select jsonb_agg(jsonb_build_object('region',c.region,'activity',c.activity,'slot',c.slot,
        'label',a.label,'enabled',c.enabled) order by c.region,c.activity,c.slot)
        from app_private.v7_market_campaigns c join app_private.intent_activities a on a.id=c.activity),'[]'::jsonb),
      'queue',coalesce((select jsonb_agg(jsonb_build_object('id',q.id,'region',q.region,'activity',q.activity,'slot',q.slot,
        'status',q.status,'canReview',app_private.v7_market_can_review(q.entry)) order by q.created_at,q.id)
        from (select m.*,m as entry from app_private.v7_market_wait m where status='WAITING'
          and app_private.active(user_id) order by created_at,id limit 40) q),'[]'::jsonb));
  end if;
  if action='ops_campaign' then
    if region_key is null or region_key not in ('seoul-northwest','seoul-southwest','seoul-northeast','seoul-southeast')
      or slot_key is null or slot_key not in ('weekday-evening','weekend')
      or not exists(select 1 from app_private.intent_activities where id=activity_key)
      or jsonb_typeof(body->'enabled') is distinct from 'boolean'
    then raise exception '지역, 활동, 시간대와 운영 상태를 확인해 주세요.'; end if;
    insert into app_private.v7_market_campaigns values(region_key,activity_key,slot_key,(body->>'enabled')::boolean)
      on conflict(region,activity,slot) do update set enabled=excluded.enabled;
  elsif action='ops_supply' then
    if not exists(select 1 from app_private.v7_market_campaigns where (region,activity,slot)=(region_key,activity_key,slot_key))
      or not exists(select 1 from app_private.group_recruitment_settings r where r.group_id::text=body->>'groupId'
        and r.status='OPEN' and activity_key=any(r.activity_ids) and region_key=app_private.v7_market_region(r.area))
    then raise exception '선택한 활동과 지역에서 공개 모집 중인 모임을 확인해 주세요.'; end if;
    insert into app_private.v7_market_supply values((body->>'groupId')::uuid,region_key,activity_key,slot_key)
      on conflict(group_id) do update set region=excluded.region,activity=excluded.activity,slot=excluded.slot;
  elsif action='ops_unlist' then
    delete from app_private.v7_market_supply where group_id::text=body->>'groupId';
  elsif action='ops_review' then
    select * into w from app_private.v7_market_wait where id::text=body->>'id' and status='WAITING' for update;
    if not found or not app_private.v7_market_can_review(w) then raise exception '현재 조건에 맞는 공개 모집이 없어요.'; end if;
    update app_private.v7_market_wait set status='READY' where id=w.id;
    insert into public.notifications(user_id,title,body,path,created_at) values(w.user_id,'희망 활동을 다시 찾아봤어요',
      '조건에 맞는 공개 모집이 있어요. 상세 조건을 확인해 주세요.','/try-together',now());
  elsif action='ops_experiment' then
    if not app_private.is_admin(uid) or jsonb_typeof(body->'enabled') is distinct from 'boolean' then
      raise exception '최고관리자 확인이 필요해요.';
    end if;
    update app_private.v7_market_experiment set enabled=(body->>'enabled')::boolean;
  else
    raise exception '지원하지 않는 요청입니다.';
  end if;
  return 'true'::jsonb;
end
$$;
revoke all on function app_private.v7_market(text,jsonb) from public,anon,authenticated,service_role;

-- The browsing feed is gone; flags/detail/candidates stay.
create or replace function app_private.experience_catalog(action text, body jsonb default '{}'::jsonb) returns jsonb
language plpgsql security definer set search_path='' as $$
declare uid uuid:=auth.uid(); aid uuid; page_offset int; section text; a app_private.activities;
begin
  if action='flags' then
    if uid is null or not app_private.active(uid) then raise exception '가입 및 인증을 완료해 주세요.'; end if;
    return (select jsonb_object_agg(name,app_private.experience_enabled(name)) from app_private.experience_flags);
  end if;
  perform app_private.require_experience(uid,'activities');
  perform app_private.limit_action(uid,'catalog_'||case when action='candidates' then 'matching' else 'read' end,45);
  aid:=(body->>'id')::uuid;
  select * into a from app_private.activities where id=aid and app_private.activity_visible(activities);
  if action='detail' then
    if a.id is null then return null; end if;
    return app_private.activity_card(a,uid);
  elsif action='candidates' then
    perform app_private.require_experience(uid,'activity_matching');
    if not app_private.can_discover(uid) then raise exception 'E 모드에서 친구를 찾을 수 있어요.'; end if;
    if a.id is null then raise exception '지금 추천할 수 없는 활동이에요.'; end if;
    perform app_private.limit_action(uid,'recommendations',45);
    page_offset:=coalesce((body->>'offset')::int,0);
    if page_offset not between 0 and 240 then raise exception '검색 범위를 확인해 주세요.'; end if;
    return app_private.activity_candidates(uid,aid,page_offset);
  end if;
  raise exception '지원하지 않는 놀거리 조회입니다.';
end $$;
revoke all on function app_private.experience_catalog(text,jsonb) from public,anon,authenticated,service_role;

-- Turning journey sharing on is gone; reading the choice and turning it off stay.
create or replace function app_private.group_journey_lightning(mid uuid, share boolean default null) returns boolean
language plpgsql security definer set search_path='' as $$
declare uid uuid:=auth.uid(); gid uuid; allowed boolean;
begin
  if uid is null or not app_private.active(uid) then raise exception '가입 및 인증을 완료해 주세요.'; end if;
  perform app_private.limit_action(uid,'group_journey_lightning',30);
  select m.group_id into gid from app_private.lightning_meetings m where m.id=mid and m.status='COMPLETED';
  if gid is null then raise exception '완료한 번개약속만 공유할 수 있어요.'; end if;
  if share is not null then
    perform pg_advisory_xact_lock(hashtextextended(gid::text,21437));
  end if;
  if not app_private.member(uid,gid) then raise exception '현재 그룹 구성원만 이용할 수 있어요.'; end if;
  if share is null then
    select a.journey_shared into allowed from app_private.lightning_attendance a where a.meeting_id=mid and a.user_id=uid;
    if found then return allowed; end if;
  elsif share is false then
    update app_private.lightning_attendance a set journey_shared=false where a.meeting_id=mid and a.user_id=uid;
    if found then return false; end if;
  end if;
  raise exception '참여를 확인한 번개약속만 공유할 수 있어요.';
end $$;
revoke all on function app_private.group_journey_lightning(uuid,boolean) from public,anon,authenticated,service_role;

-- Intent save/reactivate are gone; list/pause/delete stay.
create or replace function app_private.universal_intent(action text, body jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid:=auth.uid(); t timestamptz:=app_private.clock(); i app_private.user_intents;
  iid uuid; input jsonb; terms jsonb; zone text; slots jsonb; destination text; scope_value text;
  purpose_value text; method_value text; intensity_value int; state_value text; timer text;
  schedule_level text; frequency_level text; frequency_value text; duration_value int; min_size int; max_size int; budget_value int;
  expires timestamptz; event_value uuid; title_value text; notes text; existing_count int;
begin
  if uid is null or not app_private.active(uid) then raise exception '가입 및 인증을 완료해 주세요.'; end if;
  if jsonb_typeof(body) is distinct from 'object' or length(body::text)>6000 then raise exception '입력 항목을 확인해 주세요.'; end if;
  if action='list' then
    perform app_private.limit_action(uid,'universal_intent_list',60);
  else
    if action is null or action not in ('pause','delete') then raise exception '지원하지 않는 요청이에요.'; end if;
    perform app_private.lock_state();
    perform app_private.limit_action(uid,'universal_intent_write',18);
    iid:=nullif(body->>'id','')::uuid;
    if iid is not null then
      select * into i from app_private.user_intents where id=iid and user_id=uid and status<>'deleted' for update;
      if not found then raise exception '수정할 수 있는 만남 의사가 없어요.'; end if;
      if (body->>'revision')::int is distinct from i.revision then raise exception '만남 의사가 변경됐어요. 새로 고침해 주세요.'; end if;
    else raise exception '수정할 만남 의사를 선택해 주세요.';
    end if;
    state_value:=case action when 'pause' then 'paused' else 'deleted' end;
    expires:=i.expires_at;
    update app_private.user_intents set status=state_value,expires_at=expires,
      updated_at=t,revision=revision+1 where id=iid;
    if state_value='deleted' then delete from app_private.user_intents where id=iid; end if;
  end if;
  return jsonb_build_object('now',t,'intents',coalesce((select jsonb_agg(app_private.intent_display(u,true) order by u.updated_at desc,u.id)
    from app_private.user_intents u where user_id=uid and status<>'deleted'),'[]'));
exception when invalid_text_representation or numeric_value_out_of_range or invalid_parameter_value then
  raise exception '입력 항목을 확인해 주세요.';
end $function$;
revoke all on function app_private.universal_intent(text,jsonb) from public,anon,authenticated,service_role;

-- Discovery search/profile and re-enabling discoverability are gone; settings and turning it off stay.
create or replace function app_private.v7_discovery(action text,body jsonb default '{}') returns jsonb
language plpgsql security definer set search_path='' as $$
declare uid uuid:=auth.uid(); aid text:=nullif(body->>'activity',''); focus uuid:=(body->>'person')::uuid;
  why text:=nullif(body->>'purpose','');
begin
  if uid is null or app_private.active(uid) is distinct from true then raise exception '가입 및 인증을 완료해 주세요.'; end if;
  if action is null or action not in ('settings','preferences')
    or length(body::text)>1000 then raise exception '요청을 확인해 주세요.'; end if;
  perform app_private.limit_action(uid,'v7_discovery_'||action,case when action='preferences' then 12 else 90 end);
  if action='preferences' then
    perform app_private.lock_state();
    if jsonb_typeof(body->'discoverable') is distinct from 'boolean'
      or (body->>'discoverable')::boolean
      or jsonb_typeof(body->'otherActivities') is distinct from 'boolean'
      or ((body->>'otherActivities')::boolean and not (body->>'discoverable')::boolean)
      then raise exception '공개 설정을 확인해 주세요.'; end if;
    insert into app_private.v7_preferences(user_id,discoverable,other_activities)
    values(uid,(body->>'discoverable')::boolean,(body->>'otherActivities')::boolean)
    on conflict(user_id) do update set discoverable=excluded.discoverable,other_activities=excluded.other_activities;
  end if;
  if action in ('settings','preferences') then
    return jsonb_build_object('discoverable',coalesce((select discoverable from app_private.v7_preferences where user_id=uid),false),
      'otherActivities',coalesce((select other_activities from app_private.v7_preferences where user_id=uid),false));
  end if;
  raise exception '요청을 확인해 주세요.';
exception when data_exception then raise exception '검색 조건을 확인해 주세요.';
end $$;
revoke all on function app_private.v7_discovery(text,jsonb) from public,anon,authenticated,service_role;

-- Recruitment list/apply, new public consent and reopening (OPEN) are gone; detail/mine/manage/summary/refresh/withdraw/review, consent withdrawal and PAUSED/CLOSED stay.
create or replace function public.group_recruitment_before_pilot(action text,body jsonb default '{}') returns jsonb
language plpgsql security definer set search_path='' as $$
declare uid uuid:=auth.uid(); gid uuid; aid uuid; iid uuid; expected text[]; ids text[]; a app_private.group_join_applications;
  config app_private.group_recruitment_settings; application jsonb; criteria jsonb; state text; next_status text; msg text;
  area text; frequency text; allowed boolean; activity text; page_offset int; page_size int; t timestamptz;
begin
  if uid is null or not app_private.active(uid) then raise exception '가입 및 인증을 완료해 주세요.'; end if;
  expected:=case action
    when 'detail' then array['groupId','criteria']
    when 'summary' then '{}'::text[]
    when 'mine' then '{}'::text[]
    when 'manage' then array['groupId']
    when 'consent' then array['groupId','agreed']
    when 'settings' then array['groupId','status','activityIds','area','frequency']
    when 'withdraw' then array['applicationId']
    when 'review' then array['applicationId','decision']
    when 'refresh' then array['groupId','criteria','applicationId'] end;
  if expected is null or jsonb_typeof(body) is distinct from 'object' or length(body::text)>8500
    or body-expected<>'{}' then raise exception '모집 요청을 확인해 주세요.'; end if;
  if (body->'criteria') is not null and body->'criteria'<>'null' then
    criteria:=app_private.intent_search_input(body->'criteria');
  end if;
  gid:=(body->>'groupId')::uuid;
  aid:=(body->>'applicationId')::uuid;
  iid:=(body->>'intentId')::uuid;
  if action in ('detail','manage','consent','settings','refresh') and gid is null
    or action in ('withdraw','review') and aid is null then raise exception '모임과 신청을 확인해 주세요.'; end if;

  if action in ('detail','mine','manage','summary') then
    perform pg_advisory_xact_lock_shared(21437,1);
    perform app_private.limit_action(uid,'recruitment_read',90);
  else
    -- Same gate as direct group invitations. No reservation or membership can change during validation.
    perform app_private.lock_state();
    perform app_private.limit_action(uid,'recruitment_'||action,case action when 'review' then 12 else 24 end);
    if not app_private.active(uid) then raise exception '가입 및 인증을 완료해 주세요.'; end if;
  end if;
  t:=app_private.clock();

  if action='summary' then
    return jsonb_build_object(
      'pending', (select count(*) from app_private.group_join_applications request
        join public.groups g on g.id=request.group_id
        where g.creator=uid and request.state='PENDING' and request.resolved_at is null and request.expires_at>t
          and app_private.recruitment_manager(g.id,uid)
          and app_private.recruitment_application_status(request)='PENDING'),
      'openGroupIds', (select coalesce(jsonb_agg(r.group_id order by r.group_id),'[]'::jsonb)
        from public.group_members member join app_private.group_recruitment_settings r on r.group_id=member.group_id
        join public.groups g on g.id=r.group_id
        where member.user_id=uid and member.left_at is null and r.status='OPEN'
          and g.status not in ('EXPIRED','DISBANDED')
          and (g.first_verified_at is not null or g.deadline>t)
          and app_private.recruitment_manager(g.id,g.creator) and app_private.recruitment_opted_in(g.id)
          and app_private.recruitment_slots(g.id)>0));
  elsif action='mine' then
    return (select coalesce(jsonb_agg(app_private.recruitment_application(r,uid,false) order by r.created_at desc,r.id),'[]')
      from (select * from app_private.group_join_applications where applicant_id=uid order by created_at desc,id limit 40) r);
  elsif action='detail' then
    select * into a from app_private.group_join_applications r where r.group_id=gid and r.applicant_id=uid
      order by r.created_at desc,r.id limit 1;
    state:=app_private.recruitment_application_status(a);
    if state in ('PENDING','APPROVED') then
      state:=app_private.recruitment_state(gid,uid,a.intent_id,coalesce(a.criteria,criteria),state='APPROVED');
    else
      state:=app_private.recruitment_viewer_state(gid,uid,null,criteria,false,false,true);
    end if;
    if a.id is not null then application:=app_private.recruitment_application(a,uid,false); end if;
    if state='eligible' and a.approved_at is null then
      insert into public.audit_logs(actor,event,entity,created_at) values(uid,'recruitment_detail',gid,t) on conflict do nothing;
    end if;
    return jsonb_build_object('group',case when state='eligible' then app_private.recruitment_card(uid,gid,criteria) end,
      'state',case when state='closed' and a.id is null then 'unavailable' else state end,'application',application);
  elsif action='manage' then
    if not app_private.member(uid,gid) then raise exception '모임 구성원만 이용할 수 있어요.'; end if;
    select * into config from app_private.group_recruitment_settings where group_id=gid;
    allowed:=app_private.recruitment_manager(gid,uid);
    return jsonb_build_object('canManage',allowed,
      'consent',exists(select 1 from app_private.group_recruitment_consent c join public.group_members m
        using(group_id,user_id,joined_at) where c.group_id=gid and c.user_id=uid and m.left_at is null),
      'consentCount',(select count(*) from app_private.group_recruitment_consent c join public.group_members m
        using(group_id,user_id,joined_at) where c.group_id=gid and m.left_at is null and app_private.active(m.user_id)),
      'memberCount',app_private.member_count(gid),'status',coalesce(config.status,'CLOSED'),
      'activityIds',coalesce(config.activity_ids,'{}'),'area',config.area,'frequency',config.frequency,
      'applications',case when allowed then (select coalesce(jsonb_agg(app_private.recruitment_application(r,uid,true)
        order by r.created_at desc,r.id),'[]')
        from (select * from app_private.group_join_applications where group_id=gid
          order by created_at desc,id limit 40) r) else '[]'::jsonb end);
  elsif action='consent' then
    if not app_private.member(uid,gid) or jsonb_typeof(body->'agreed') is distinct from 'boolean'
      then raise exception '구성원과 공개 동의 설정을 확인해 주세요.'; end if;
    if not (body->>'agreed')::boolean then
      delete from app_private.group_recruitment_consent where group_id=gid and user_id=uid;
      update app_private.group_recruitment_settings set status='PAUSED',updated_at=t where group_id=gid and status='OPEN';
    end if;
    return jsonb_build_object('id',gid);
  elsif action='settings' then
    if not app_private.recruitment_manager(gid,uid) then raise exception '모집 설정을 변경할 수 없어요.'; end if;
    select * into config from app_private.group_recruitment_settings where group_id=gid;
    next_status:=body->>'status';
    area:=case when body?'area' then nullif(btrim(body->>'area'),'') else config.area end;
    frequency:=case when body?'frequency' then body->>'frequency' else config.frequency end;
    if next_status is null or next_status not in ('PAUSED','CLOSED')
      or (area is not null and (length(area)>30 or area!~'^[가-힣]{2,12}([ ][가-힣]{2,12}){0,2}$'
        or area!~'(구|시|군|도|생활권)$'))
      or (frequency is not null and frequency not in ('once','occasionally','weekly','several_weekly','undecided'))
      or (body?'activityIds' and jsonb_typeof(body->'activityIds') is distinct from 'array')
      then raise exception '모집 설정을 확인해 주세요.'; end if;
    if body?'activityIds' then
      if jsonb_array_length(body->'activityIds')>5 or exists(select 1 from jsonb_array_elements(body->'activityIds') v
        where jsonb_typeof(v)<>'string' or not exists(select 1 from app_private.intent_activities c
          where c.id=v#>>'{}' and c.active)) then raise exception '모집 활동을 확인해 주세요.'; end if;
      select array(select distinct value from jsonb_array_elements_text(body->'activityIds') order by value) into ids;
    else
      ids:=coalesce(config.activity_ids,'{}');
    end if;
    insert into app_private.group_recruitment_settings(group_id,status,activity_ids,area,frequency,updated_at)
      values(gid,next_status,ids,area,frequency,t)
    on conflict(group_id) do update set status=excluded.status,activity_ids=excluded.activity_ids,
      area=excluded.area,frequency=excluded.frequency,updated_at=excluded.updated_at
    where (group_recruitment_settings.status,group_recruitment_settings.activity_ids,group_recruitment_settings.area,
      group_recruitment_settings.frequency) is distinct from (excluded.status,excluded.activity_ids,excluded.area,excluded.frequency);
    if next_status='CLOSED' then
      -- This group can have more pending applications than one maintenance batch.
      for a in select r.* from app_private.group_join_applications r where r.group_id=gid and r.state='PENDING'
        and r.resolved_at is null order by r.id
      loop
        state:=app_private.recruitment_application_status(a);
        if state<>'JOINED' then perform app_private.recruitment_resolve(a,case when state='EXPIRED' then state else 'INVALIDATED' end); end if;
      end loop;
    end if;
    return jsonb_build_object('id',gid);
  elsif action='refresh' then
    if aid is not null then
      select * into a from app_private.group_join_applications r where r.id=aid and r.group_id=gid;
      if a.id is null or not app_private.recruitment_manager(gid,uid) or
        app_private.recruitment_application_status(a) not in ('PENDING','APPROVED')
        then return jsonb_build_object('state','unavailable'); end if;
    else
      select * into a from app_private.group_join_applications r where r.group_id=gid and r.applicant_id=uid
        and r.state='PENDING' and r.resolved_at is null order by r.created_at desc,r.id limit 1;
    end if;
    state:=app_private.recruitment_refresh(gid,coalesce(a.applicant_id,uid),a.intent_id,coalesce(a.criteria,criteria),a.approved_at is not null,a.id is null);
    return jsonb_build_object('state',state);
  end if;

  select * into a from app_private.group_join_applications r where r.id=aid;
  if action='withdraw' then
    if a.id is null or a.applicant_id<>uid then raise exception '신청을 찾을 수 없어요.'; end if;
    if app_private.recruitment_application_status(a) in ('PENDING','APPROVED') then
      perform app_private.recruitment_resolve(a,'WITHDRAWN');
    end if;
  else
    if a.id is null or not app_private.recruitment_manager(a.group_id,uid) then raise exception '신청을 찾을 수 없어요.'; end if;
    if body->>'decision' is null or body->>'decision' not in ('approve','decline')
      then raise exception '신청에 대한 답변을 확인해 주세요.'; end if;
    state:=app_private.recruitment_application_status(a);
    if state in ('INVALIDATED','EXPIRED') and a.state='PENDING' then
      perform app_private.recruitment_resolve(a,state);
    elsif state='PENDING' and body->>'decision'='decline' then
      perform app_private.recruitment_resolve(a,'DECLINED');
      perform app_private.event(uid,'recruitment_declined',a.id);
    elsif state='PENDING' then
      state:=app_private.recruitment_state(a.group_id,a.applicant_id,a.intent_id,a.criteria,false,true);
      if state='checking' then raise exception '이동 시간을 확인 중이에요. 잠시 후 다시 확인해 주세요.'; end if;
      if state<>'eligible' then raise exception '현재 모임 참여 조건을 충족하지 않아요.'; end if;
      perform app_private.groups_action_v61(uid,'invite',jsonb_build_object('groupId',a.group_id,'userId',a.applicant_id));
      update app_private.group_join_applications set approved_at=t,expires_at=t+interval '72 hours' where id=a.id returning * into a;
      perform app_private.recruitment_notice(a,'APPROVED');
      perform app_private.event(uid,'recruitment_approved',a.id);
    end if;
  end if;
  select * into a from app_private.group_join_applications r where r.id=aid;
  return app_private.recruitment_application(a,uid,action='review');
exception when invalid_text_representation or numeric_value_out_of_range then
  raise exception '모집 요청을 확인해 주세요.';
end $$;
revoke all on function public.group_recruitment_before_pilot(text,jsonb) from public,anon,authenticated,service_role;

-- Helpers whose only caller was a branch removed above. Plain drops (no
-- cascade): if anything still depended on them, this migration would fail
-- instead of silently taking dependents with it. Helpers still used by
-- preserved paths (v7_options, v7_profile, parse_intent_terms, story_jpeg,
-- activity_candidates) stay.
drop function app_private.recruitment_page(uuid,jsonb,text,integer,integer);
drop function app_private.lightning_schedule(jsonb,timestamptz);
drop function app_private.v7_queue_routes(uuid,uuid);
