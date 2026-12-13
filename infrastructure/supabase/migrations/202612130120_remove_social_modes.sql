-- Preserve explicit invitation consent without opening profiles that were previously private.
update public.private_user_data set accepting_invites=false where social_mode is distinct from 'I';
alter table public.private_user_data alter column accepting_invites set default false;

drop trigger meeting_intent_mode_change on public.private_user_data;
drop function app_private.meeting_intent_mode_change();
drop trigger social_story_mode_revision on public.private_user_data;
create trigger invitation_consent_revision after update of accepting_invites on public.private_user_data
  for each row when (old.accepting_invites is distinct from new.accepting_invites)
  execute function app_private.notify_intent_revision();

CREATE OR REPLACE FUNCTION app_private.receptive(uid uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  select exists(select 1 from public.private_user_data where user_id=uid and accepting_invites)
$function$;

CREATE OR REPLACE FUNCTION app_private.can_discover(uid uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  select app_private.active(uid)
$function$;

CREATE OR REPLACE FUNCTION app_private.groups_action_v61(uid uuid, action text, body jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare gid uuid := (body->>'groupId')::uuid; target uuid; i public.group_invitations%rowtype; g public.groups%rowtype;
  m_id uuid; reply_to uuid; t timestamptz := app_private.clock(); c public.app_config%rowtype; member_total int;
begin
  select * into c from public.app_config;
  if action='create_group' then
    perform app_private.limit_action(uid,'create_group',6);
    if jsonb_typeof(body->'invitees') is distinct from 'array'
      then raise exception '모임에 초대할 친구를 2~5명 선택해 주세요.'; end if;
    if jsonb_array_length(body->'invitees') not between c.group_min-1 and c.group_max-1
      or (select count(distinct v) from jsonb_array_elements_text(body->'invitees') v) <> jsonb_array_length(body->'invitees')
      then raise exception '모임에 초대할 친구를 2~5명 선택해 주세요.'; end if;
    perform app_private.require_group_plan(app_private.group_plan_members(uid,null,
      array(select v::uuid from jsonb_array_elements_text(body->'invitees') v)));
    insert into public.groups(creator,name,description,created_at)
      values(uid,trim(body->>'name'),coalesce(trim(body->>'description'),''),t) returning id into gid;
    insert into public.group_members(group_id,user_id,joined_at,last_read_at) values(gid,uid,t,t);
    for target in select v::uuid from jsonb_array_elements_text(body->'invitees') v loop
      perform app_private.invite(uid,gid,target);
    end loop;
  elsif action='invite' then
    target:=(body->>'userId')::uuid;
    if not exists(select 1 from public.group_invitations where group_id=gid and invitee=target and status='PENDING'
      and sender=uid and app_private.member(uid,gid)) then
      perform app_private.require_group_plan(app_private.group_plan_members(uid,gid,array[target]));
      perform app_private.invite(uid,gid,target);
    end if;
  elsif action in ('accept_invite','decline_invite') then
    select * into i from public.group_invitations where group_id=gid and invitee=uid;
    if i.status is distinct from 'PENDING' then raise exception '응답할 수 있는 초대가 없어요.'; end if;
    if action='decline_invite' then
      update public.group_invitations set status='DECLINED' where group_id=gid and invitee=uid;
    else
      select * into g from public.groups where id=gid;
      if not app_private.invitation_open(gid,i.sender,uid)
        then raise exception '모임 가입 조건을 다시 확인해 주세요. 초대 화면에서 이동 시간을 새로 확인할 수 있어요.'; end if;
      update public.group_invitations set status='ACCEPTED' where group_id=gid and invitee=uid;
      insert into public.group_members(group_id,user_id,joined_at,last_read_at) values(gid,uid,t,t);
      perform app_private.event(uid,'group_invite_accepted',gid);
      member_total := app_private.member_count(gid);
      if member_total>=c.group_min and g.activated_at is null then
        update public.groups set status='ACTIVE',activated_at=t,deadline=t+make_interval(days=>c.first_meeting_days) where id=gid;
        perform app_private.system_message(gid,'모임이 시작됐어요. 14일 안에 첫 만남을 함께 준비해 보세요.');
        perform app_private.event(uid,'group_activated',gid);
      elsif g.activated_at is not null then
        perform app_private.system_message(gid,'새 구성원이 모임에 합류했어요.');
      end if;
    end if;
  elsif action in ('leave_group','send_message','mark_read') then
    if not app_private.member(uid,gid) then raise exception '모임 구성원만 이용할 수 있어요.'; end if;
    if action='leave_group' then
      if exists(select 1 from public.deposits d join public.meetings m on m.id=d.meeting_id where m.group_id=gid and d.user_id=uid and d.status in ('HELD','PAYMENT_PENDING'))
        then raise exception '진행 중인 약속 참석을 취소한 뒤 탈퇴해 주세요.'; end if;
      update public.group_members set left_at=t where group_id=gid and user_id=uid;
      if app_private.member_count(gid)=0 then
        update public.groups set status='DISBANDED' where id=gid;
      end if;
    elsif action='send_message' then
      if not app_private.open_group(gid) then raise exception '구성원이 3명 이상인 활성 모임에서 메시지를 보낼 수 있어요.'; end if;
      reply_to := (body->>'replyId')::uuid;
      if reply_to is not null and not exists(select 1 from public.messages
        where id=reply_to and group_id=gid and not app_private.pair_blocked(uid,author))
        then raise exception '이 메시지에는 답장할 수 없어요.'; end if;
      insert into public.messages(group_id,author,body,reply_id,created_at) values(gid,uid,trim(body->>'text'),reply_to,t)
      returning id into m_id;
      if not exists(select 1 from public.messages where author=uid and group_id=gid and id<>m_id) then perform app_private.event(uid,'first_message',gid); end if;
      insert into public.notifications(user_id,title,body,path,created_at,chat_author)
      select user_id,'새 그룹 메시지','모임에 새 메시지가 도착했어요.','/group/'||gid,t,uid
      from public.group_members where group_id=gid and left_at is null and user_id<>uid
        and not app_private.pair_blocked(user_id,uid);
      return jsonb_build_object('id',m_id);
    else
      update public.group_members set last_read_at=t where group_id=gid and user_id=uid;
    end if;
  end if;
  return jsonb_build_object('id',gid);
end $function$;

CREATE OR REPLACE FUNCTION app_private.recommendations(uid uuid, page_offset integer, tag text)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  select case when app_private.active(uid)
    then app_private.discovery(uid,page_offset,tag,null) else '[]'::jsonb end
$function$;

CREATE OR REPLACE FUNCTION app_private.app_query_v60(action text, body jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid := auth.uid(); answer jsonb; gid uuid; target uuid; page_offset int; filter_tag text;
begin
  if uid is null then raise exception '로그인이 필요해요.'; end if;
  if action='self' then return app_private.self(uid); end if;
  if action='interests' then return (select jsonb_agg(to_jsonb(i) order by label) from public.interests i); end if;
  if not app_private.active(uid) then raise exception '가입 및 인증을 완료해 주세요.'; end if;
  case action
    when 'recommendations', 'discovery_map' then
      perform app_private.limit_action(uid,'recommendations',45);
      if not app_private.can_discover(uid) then
        if action='recommendations' then return '[]'::jsonb; end if;
        raise exception '가입 및 인증을 완료해 주세요.';
      end if;
      page_offset := coalesce((body->>'offset')::int,0);
      filter_tag := nullif(body->>'tag','');
      if page_offset not between 0 and 480 or length(filter_tag)>64
        then raise exception '검색 범위를 확인해 주세요.'; end if;
      if page_offset=0 then perform app_private.event(uid,'recommendations_viewed'); end if;
      answer := case when action='discovery_map' then app_private.discovery_page(uid,page_offset,filter_tag)
        else app_private.recommendations(uid,page_offset,filter_tag) end;
    when 'group_candidates' then
      gid := (body->>'id')::uuid;
      if not app_private.member(uid,gid) then raise exception '모임 구성원만 친구를 초대할 수 있어요.'; end if;
      perform app_private.limit_action(uid,'group_candidates',45);
      if not app_private.can_discover(uid) then return '[]'::jsonb; end if;
      page_offset := coalesce((body->>'offset')::int,0);
      if page_offset not between 0 and 480 or length(body->>'tag')>64 then raise exception '검색 범위를 확인해 주세요.'; end if;
      answer := case when exists(select 1 from public.groups g where g.id=gid and g.status not in ('EXPIRED','DISBANDED')
        and (g.deadline is null or g.deadline>app_private.clock() or g.first_verified_at is not null))
        and app_private.member_count(gid)+(select count(*) from public.group_invitations i where i.group_id=gid and i.status='PENDING')
          < (select group_max from public.app_config)
        then app_private.discovery(uid,page_offset,body->>'tag',gid) else '[]'::jsonb end;
    when 'profile' then
      perform app_private.limit_action(uid,'profile',60);
      target := (body->>'id')::uuid;
      if app_private.visible_person(uid,target) then
        answer := app_private.profile_card(uid,target) || jsonb_build_object('inviteEligible',app_private.receptive(target)
          and app_private.eligible(uid,target));
      end if;
    when 'groups' then
      answer := (select coalesce(jsonb_agg(app_private.group_card(uid,g.id) order by g.created_at desc),'[]'::jsonb)
        from public.groups g join public.group_members m on m.group_id=g.id where m.user_id=uid and m.left_at is null);
    when 'group' then answer := app_private.group_card(uid,(body->>'id')::uuid);
    when 'invites' then
      answer := (select coalesce(jsonb_agg(jsonb_build_object('id',g.id,'name',g.name,'description',g.description,
        'sender',p.nickname,'senderProfile',app_private.profile_card(uid,i.sender),'date',i.created_at,
        'members',(select coalesce(jsonb_agg(jsonb_build_object('id',mp.user_id,'nickname',mp.nickname)
          order by gm.joined_at,mp.user_id),'[]'::jsonb)
          from public.group_members gm join public.profiles mp using(user_id)
          where gm.group_id=g.id and gm.left_at is null and gm.user_id<>i.sender and app_private.eligible(uid,gm.user_id)))
        order by i.created_at desc),'[]'::jsonb) from public.group_invitations i join public.groups g on i.group_id=g.id
        join public.profiles p on p.user_id=i.sender where i.invitee=uid and i.status='PENDING'
        and app_private.invitation_open(g.id,i.sender,uid));
    when 'chat' then
      gid := (body->>'id')::uuid;
      if not public.can_read_group_chat(gid) then raise exception '모임 구성원만 대화를 볼 수 있어요.'; end if;
      answer := app_private.messages_for(uid,gid,(body->>'beforeAt')::timestamptz,(body->>'beforeId')::uuid);
    when 'meetings' then
      answer := (select coalesce(jsonb_agg(app_private.meeting_card(uid,m.id) order by m.starts_at nulls last,m.created_at desc),'[]'::jsonb)
        from public.meetings m where app_private.member(uid,m.group_id));
    when 'meeting' then answer := app_private.meeting_card(uid,(body->>'id')::uuid);
    when 'deposits' then
      answer := (select coalesce(jsonb_agg(jsonb_build_object('id',d.id,'meetingId',m.id,'title',m.title,'amount',d.amount,'version',d.version,
        'status',d.status,'dispute',(select status from public.disputes where deposit_id=d.id)) order by m.created_at desc,d.version desc),'[]'::jsonb)
        from public.deposits d join public.meetings m on m.id=d.meeting_id where d.user_id=uid);
    when 'blocks' then
      answer := (select coalesce(jsonb_agg(jsonb_build_object('id',p.user_id,'name',p.nickname)),'[]'::jsonb)
        from public.user_blocks b join public.profiles p on p.user_id=b.blocked where b.blocker=uid);
    when 'notifications' then
      answer := (select coalesce(jsonb_agg(to_jsonb(n)-array['user_id','push_processed_at','push_lease_until','push_attempts','chat_author'] order by created_at desc),'[]'::jsonb)
        from (select * from public.notifications where user_id=uid
          and app_private.can_read_notice(uid,title,chat_author) order by created_at desc limit 60) n);
    when 'moderation' then
      if not app_private.is_admin(uid) then raise exception '관리자 권한이 필요해요.'; end if;
      answer := jsonb_build_object('reports',(select coalesce(jsonb_agg(to_jsonb(r) order by created_at),'[]'::jsonb)
        from (select * from public.reports where status='OPEN' order by created_at limit 100) r),
        'disputes',(select coalesce(jsonb_agg(to_jsonb(d) order by created_at),'[]'::jsonb)
        from (select * from public.disputes where status='OPEN' order by created_at limit 100) d),
        'noShows',(select coalesce(jsonb_agg(to_jsonb(x)),'[]'::jsonb) from (
          select d.id,m.title from public.deposits d join public.meetings m on m.id=d.meeting_id
          join public.meeting_participants p on (p.meeting_id,p.user_id,p.version)=(d.meeting_id,d.user_id,d.version)
          where d.status='UNDER_REVIEW' and p.state='REVIEW'
          and not exists(select 1 from public.disputes a where a.deposit_id=d.id and a.status='OPEN')
          order by m.starts_at limit 100) x));
    else raise exception '지원하지 않는 조회입니다.';
  end case;
  return answer;
end $function$;

CREATE OR REPLACE FUNCTION app_private.app_command_v62(action text, body jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid := auth.uid(); t timestamptz; target uuid; gid uuid; mid uuid; did uuid; report_id uuid; loc jsonb; decision text;
begin
  if uid is null then raise exception '로그인이 필요해요.'; end if;
  if length(coalesce(body::text,''))>16000 then raise exception '요청이 너무 길어요.'; end if;
  perform app_private.limit_action(uid,'commands',case when action='send_message' then 120 else 80 end);
  if action in ('accept_invite','decline_invite','leave_group','send_message','mark_read',
      'propose_meeting','revise_meeting','vote','select_candidate','attend','pay','consent_and_pay',
      'cancel_attendance','cancel_meeting','checkin_challenge','checkin','mock_checkin','dispute') then
    -- The shared gate coordinates account changes, moderation and maintenance.
    -- Unrelated groups can advance concurrently. All mutable group actions use the same scope.
    perform pg_advisory_xact_lock_shared(21437,1);
    if action in ('accept_invite','decline_invite','leave_group','send_message','mark_read','propose_meeting') then
      gid := (body->>'groupId')::uuid;
    else
      select group_id into gid from public.meetings where id=(body->>'meetingId')::uuid;
    end if;
    if gid is not null then perform pg_advisory_xact_lock(hashtextextended(gid::text,21437)); end if;
  else
    perform app_private.lock_state();
  end if;
  t := app_private.clock();
  if action='invitation_consent' then
    if not app_private.active(uid) or jsonb_typeof(body->'acceptingInvites') is distinct from 'boolean'
      or body-'acceptingInvites'<>'{}' then raise exception '초대 수신 설정을 확인해 주세요.'; end if;
    update public.private_user_data set accepting_invites=(body->>'acceptingInvites')::boolean where user_id=uid;
    return jsonb_build_object('ok',true);
  end if;
  if action in ('terms','mock_identity','mock_face','save_profile','set_location') then return app_private.onboarding(uid,action,body); end if;
  if action='delete_request' then
    update public.private_user_data set status='DELETION_REQUESTED' where user_id=uid;
    delete from public.device_tokens where user_id=uid;
    perform app_private.event(uid,'deletion_requested');
    return jsonb_build_object('ok',true);
  end if;
  if not app_private.active(uid) then raise exception '가입 및 인증을 완료해 주세요.'; end if;
  if action not in ('clock') and gid is null then
    update public.profiles set last_active=t where user_id=uid and last_active<t-interval '10 minutes';
  end if;
  if action in ('create_group','invite','accept_invite','decline_invite','leave_group','send_message','mark_read') then
    return app_private.groups_action(uid,action,body);
  end if;
  if action in ('propose_meeting','revise_meeting','vote','select_candidate','attend','pay','cancel_attendance','cancel_meeting','dispute') then
    return app_private.change_meeting(uid,action,body);
  end if;
  if action='consent_and_pay' then return app_private.consent_and_pay(uid,body); end if;
  if action in ('checkin_challenge','checkin') then
    return app_private.checkin_request(uid,action,body);
  end if;
  if action='mock_checkin' then
    if not app_private.mock() then raise exception '테스트 환경 전용 기능입니다.'; end if;
    mid := (body->>'meetingId')::uuid;
    loc := app_private.mock_location(uid,mid);
    return app_private.meetings_action(uid,'checkin',loc);
  elsif action='clock' then
    if not app_private.mock() then raise exception '테스트 환경 전용 기능입니다.'; end if;
    if body ? 'reset' and (body->>'reset')::boolean then
      update app_private.runtime set test_now=null where singleton;
    elsif body ? 'meetingId' then
      select starts_at into t from public.meetings where id=(body->>'meetingId')::uuid and app_private.member(uid,group_id);
      if t is null or t<app_private.clock() then raise exception '앞으로 진행할 약속을 선택해 주세요.'; end if;
      update app_private.runtime set test_now=t where singleton;
    else
      update app_private.runtime set test_now=t+make_interval(mins=>greatest(1,least((body->>'minutes')::int,21600))) where singleton;
    end if;
    perform app_private.maintenance();
  elsif action='block' then
    target := (body->>'userId')::uuid;
    if not app_private.eligible(uid,target) and not exists(select 1 from public.group_members m
      where m.user_id=target and m.left_at is null and app_private.member(uid,m.group_id)) then raise exception '차단할 수 없는 사용자예요.'; end if;
    insert into public.user_blocks(blocker,blocked,created_at) values(uid,target,t) on conflict do nothing;
    update public.group_invitations set status='DECLINED' where status='PENDING' and (sender,invitee) in ((uid,target),(target,uid));
  elsif action='unblock' then
    delete from public.user_blocks where blocker=uid and blocked=(body->>'userId')::uuid;
  elsif action='report' then
    target := (body->>'userId')::uuid; gid := (body->>'groupId')::uuid; mid := (body->>'messageId')::uuid;
    if num_nonnulls(target,gid,mid)<>1 or
      (target is not null and not app_private.eligible(uid,target) and not exists(select 1 from public.group_members m
        where m.user_id=target and m.left_at is null and app_private.member(uid,m.group_id))) or
      (gid is not null and not app_private.member(uid,gid)) or
      (mid is not null and not exists(select 1 from public.messages where id=mid and public.can_read_group_message(group_id,author)))
      then raise exception '신고 대상을 확인해 주세요.'; end if;
    insert into public.reports(reporter,target_user,target_group,target_message,reason,created_at)
    values(uid,target,gid,mid,trim(body->>'reason'),t);
  elsif action='notifications_settings' then
    update public.private_user_data set notifications_enabled=(body->>'enabled')::boolean where user_id=uid;
    if not (body->>'enabled')::boolean then delete from public.device_tokens where user_id=uid; end if;
  elsif action='register_push' then
    if (body->>'token') is null or (body->>'token') !~ '^(Expo|Exponent)PushToken\[[a-zA-Z0-9_-]{6,120}\]$'
      or not exists(select 1 from public.private_user_data where user_id=uid and notifications_enabled)
      then raise exception '알림 설정과 기기 토큰을 확인해 주세요.'; end if;
    insert into public.device_tokens(token,user_id,created_at) values(body->>'token',uid,t)
    on conflict(token) do update set user_id=excluded.user_id,created_at=excluded.created_at;
  elsif action='unregister_push' then
    delete from public.device_tokens where user_id=uid and token=body->>'token';
  elsif action='read_notification' then
    update public.notifications set read_at=t where user_id=uid and id=(body->>'id')::uuid;
  elsif action in ('review_report','review_dispute','review_no_show') then
    if not app_private.is_admin(uid) then raise exception '관리자 권한이 필요해요.'; end if;
    decision := body->>'decision';
    if action='review_report' then
      report_id := (body->>'id')::uuid;
      if decision is null or decision not in ('DISMISSED','RESOLVED','RESTRICT') then raise exception '검토 결과를 선택해 주세요.'; end if;
      update public.reports set status=case when decision='RESTRICT' then 'RESOLVED' else decision end
        where id=report_id and status='OPEN' returning target_user into target;
      if not found then raise exception '처리할 신고가 없어요.'; end if;
      if decision='RESTRICT' then
        if target is null then raise exception '계정 제한은 사용자 신고에서 선택해 주세요.'; end if;
        update public.private_user_data set status='RESTRICTED' where user_id=target and status='ACTIVE';
      end if;
      perform app_private.event(uid,'report_reviewed',report_id);
    elsif action='review_dispute' then
      if decision is null or decision not in ('RESOLVED','REJECTED') then raise exception '검토 결과를 선택해 주세요.'; end if;
      update public.disputes set status=decision where id=(body->>'id')::uuid and status='OPEN' returning deposit_id into did;
      if not found then raise exception '처리할 이의제기가 없어요.'; end if;
      if decision='RESOLVED' then perform app_private.refund(did,uid); end if;
      perform app_private.event(uid,'dispute_reviewed',did);
    else
      did := (body->>'id')::uuid;
      if exists(select 1 from public.disputes where deposit_id=did and status='OPEN') then raise exception '이의제기가 진행 중이에요.'; end if;
      update public.meeting_participants p set state='NO_SHOW' from public.deposits d
        where d.id=did and d.status='UNDER_REVIEW' and (p.meeting_id,p.user_id,p.version)=(d.meeting_id,d.user_id,d.version) and p.state='REVIEW';
      if not found then raise exception '심사할 참석 기록이 없어요.'; end if;
      perform app_private.event(uid,'no_show_confirmed',did);
    end if;
  else raise exception '지원하지 않는 요청입니다.';
  end if;
  return jsonb_build_object('ok',true);
end $function$;

CREATE OR REPLACE FUNCTION public.social_story(action text, body jsonb DEFAULT '{}'::jsonb)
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
  v7_request boolean:=action in ('get_v7','view_v7','set_v7','clear_v7','report_v7','photo_v7','discover_v7');
  activity_value text; purpose_value text; available_value timestamptz; duration_value int; budget_value int;
  accepts_value boolean:=false; image_value bytea;
begin
  if uid is null or app_private.active(uid) is distinct from true then raise exception '가입 및 인증을 완료해 주세요.'; end if;
  if length((body-'photo')::text)>(case when v7_request then 1200 else 600 end)
    or length(body->>'photo')>350000 or (body ? 'photo' and action<>'set_v7') then
    raise exception '입력 항목을 확인해 주세요.';
  end if;
  if action in ('set','clear','report','set_v7','clear_v7','report_v7') then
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
  elsif action in ('set','set_v7') then
    select * into story from app_private.social_stories where user_id=uid;
    perform app_private.limit_action(uid,'story_write',6);
    if kind_value not in ('TEXT','MEETING_INTENT','BORED_NOW') and not (v7_request and kind_value='ACTIVITY_INTENT') then
      raise exception '스토리 유형을 확인해 주세요.';
    end if;
    if not v7_request and story.v7 and story.text is not null and story.expires_at>t then
      raise exception '현재 스토리 화면에서 수정해 주세요.';
    end if;
    note:=case kind_value when 'MEETING_INTENT' then '새로운 친구를 만나고 싶어요'
      when 'BORED_NOW' then '나 지금 심심해요'
      when 'ACTIVITY_INTENT' then '함께할 사람 찾아요'
      else trim(regexp_replace(coalesce(body->>'text',''),'[[:space:]]+',' ','g')) end;
    audience:=coalesce(body->>'scope',case when not v7_request or story.v7 then story.scope end);
    if v7_request then
      if jsonb_typeof(body->'acceptsProposals') not in ('boolean','null') then
        raise exception '활동 제안 수신 설정을 확인해 주세요.';
      end if;
      activity_value:=nullif(body->>'activity','');
      if activity_value is not null then
        if not exists(select 1 from app_private.intent_activities a where a.id=activity_value and a.active)
          or kind_value not in ('TEXT','ACTIVITY_INTENT') then raise exception '활동을 다시 골라 주세요.'; end if;
        purpose_value:=coalesce(body->>'purpose','hobby');
        if not exists(select 1 from app_private.intent_policies p where (p.purpose,p.method)=(purpose_value,'offline') and p.enabled) then
          raise exception '지원하는 만남 목적을 골라 주세요.';
        end if;
      end if;
      available_value:=(body->>'availableAt')::timestamptz;
      duration_value:=(body->>'durationMinutes')::int;
      budget_value:=(body->>'budgetMax')::int;
      accepts_value:=coalesce((body->>'acceptsProposals')::boolean,false);
      if (kind_value='ACTIVITY_INTENT' and (activity_value is null or available_value is null))
        or (kind_value<>'ACTIVITY_INTENT' and (available_value is not null or duration_value is not null or budget_value is not null))
        or (available_value is not null and (available_value>t+interval '30 days'
          or (available_value<=t and available_value is distinct from story.available_at)))
        or (accepts_value and activity_value is null) then
        raise exception '활동과 만날 시간을 확인해 주세요.';
      end if;
      if kind_value='TEXT' then
        if body->>'photo' is not null then
          begin
            image_value:=app_private.story_jpeg(decode(body->>'photo','base64'));
          exception when invalid_parameter_value then
            raise exception '사진을 다시 선택해 주세요.';
          end;
          if image_value is null then raise exception '사진을 다시 선택해 주세요.'; end if;
        elsif not (body ? 'photo') and story.kind='TEXT' and story.text is not null and story.expires_at>t then
          image_value:=story.photo;
        end if;
        if note='' and image_value is not null then note:='일상 사진'; end if;
      elsif body ? 'photo' then raise exception '일상 스토리에 사진을 올릴 수 있어요.';
      end if;
    end if;
    strength:=case when kind_value<>'TEXT' then coalesce((body->>'intensity')::int,
      case when kind_value=story.kind and story.text is not null and story.expires_at>t then story.intensity
        when kind_value='BORED_NOW' then 3 else 2 end) end;
    lifetime:=case when kind_value='BORED_NOW' then interval '2 hours' else interval '24 hours' end;
    if char_length(note) not between 1 and 80 or audience is null or audience not in ('new','met','all')
      or (kind_value<>'TEXT' and strength not between 1 and 3) then
      raise exception '메시지, 공개 범위와 만남 의사 강도를 확인해 주세요.';
    end if;
    if note ~* '(https?://|www[.]|[[:alnum:]_.+-]+@[[:alnum:].-]+|([0-9][ .()-]*){7,}|[가-힣]+(로|길)[ ]*[0-9]+|[가-힣]+(동|리)[ ]+[0-9]+[-][0-9]+)' then
      raise exception '연락처, 링크, 상세 주소는 스토리에 올릴 수 없어요.';
    end if;
    unchanged:=story.text is not null and story.expires_at>t
      and (story.kind,story.text,story.scope,story.intensity,story.v7,story.activity_id,story.purpose,story.available_at,
        story.duration_minutes,story.budget_max,story.accepts_proposals,story.photo) is not distinct from
        (kind_value,note,audience,strength,v7_request,activity_value,purpose_value,available_value,duration_value,budget_value,accepts_value,image_value);
    if not unchanged then
      if ((v7_request or expected_version is not null) and story.version::text is distinct from expected_version)
        or (((story.text is not null and story.expires_at>t and (story.kind<>kind_value or story.v7<>v7_request)) or expected is not null)
          and (story.id::text is distinct from expected or story.text is null or story.expires_at<=t)) then
        raise exception '스토리가 바뀌었어요. 다시 확인해 주세요.';
      end if;
      insert into app_private.social_stories as s(user_id,text,scope,kind,intensity,created_at,expires_at,v7,activity_id,purpose,
        available_at,duration_minutes,budget_max,accepts_proposals,photo)
        values(uid,note,audience,kind_value,strength,t,t+lifetime,v7_request,activity_value,purpose_value,
          available_value,duration_value,budget_value,accepts_value,image_value)
        on conflict(user_id) do update set text=excluded.text,scope=excluded.scope,kind=excluded.kind,intensity=excluded.intensity,
          v7=excluded.v7,activity_id=excluded.activity_id,purpose=excluded.purpose,available_at=excluded.available_at,
          duration_minutes=excluded.duration_minutes,budget_max=excluded.budget_max,accepts_proposals=excluded.accepts_proposals,photo=excluded.photo,
          version=excluded.version,
          id=case when s.text is null or s.expires_at<=t or (s.kind,s.v7)<>(excluded.kind,excluded.v7) then excluded.id else s.id end,
          created_at=case when s.text is null or s.expires_at<=t or (s.kind,s.v7)<>(excluded.kind,excluded.v7) then t else s.created_at end,
          expires_at=case when s.text is null or s.expires_at<=t or (s.kind,s.v7)<>(excluded.kind,excluded.v7) then excluded.expires_at else s.expires_at end;
    end if;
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
      'savedScope',case when story.v7 then story.scope end,'savedVersion',story.version,'canPost',true);
  end if;
  if story.v7 and story.text is not null and story.expires_at>t then
    return jsonb_build_object('now',t,'story',null,'savedScope',null,'canPost',false,'v7Active',true);
  end if;
  return jsonb_build_object('now',t,'story',app_private.story_card(story)||jsonb_build_object('scope',story.scope,'version',story.version),
    'savedScope',story.scope,'canPost',app_private.active(uid));
end $function$;

CREATE OR REPLACE FUNCTION app_private.story_visible(viewer uuid, target uuid, audience text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  select app_private.story_card(s)
  from app_private.social_stories s join public.private_user_data u using(user_id)
  where s.user_id=target and not s.v7 and app_private.active(target)
    and app_private.active(viewer) and not app_private.discovery_blocked(viewer,target)
    and ((audience is distinct from 'met' and s.scope in ('new','all') and app_private.can_discover(viewer)
        and app_private.receptive(target) and app_private.eligible(viewer,target))
      or (audience is distinct from 'new' and s.scope in ('met','all') and app_private.met(viewer,target)))
$function$;

CREATE OR REPLACE FUNCTION app_private.self(uid uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  select jsonb_build_object('id',uid,'now',app_private.clock(),'active',app_private.active(uid),
    'status',coalesce(u.status,'PENDING'),'acceptingInvites',coalesce(u.accepting_invites,false),
    'terms',u.terms_at is not null,'identity',u.identity_at is not null,'face',u.face_at is not null,
    'age',app_private.age(uid),'admin',app_private.platform_operator(uid),'notificationsEnabled',coalesce(u.notifications_enabled,true),
    'contentOperator',app_private.active(uid) and exists(select 1 from app_private.content_operators where user_id=uid),
    'supplierOperator',app_private.active(uid) and exists(
      select 1 from app_private.v82_partner_members m join app_private.v82_partners s on s.id=m.partner
      where m.uid=uid and s.status='APPROVED' and (not s.fixture or app_private.mock())
    ),
    'nickname',p.nickname,'gender',p.gender,'photo',coalesce(p.photo_path,
      (select f.photo_path from public.face_verifications f where f.user_id=uid order by id desc limit 1)),
    'bio',p.bio,'region',l.region,'interests',coalesce(
      (select jsonb_agg(interest_id order by interest_id) from public.user_interests where user_id=uid),'[]'::jsonb))
  from (select uid as user_id) s left join public.private_user_data u using(user_id)
  left join public.profiles p using(user_id) left join public.user_locations l using(user_id)
$function$;

CREATE OR REPLACE FUNCTION public.meeting_intent(action text, body jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid:=auth.uid(); t timestamptz:=app_private.clock(); start_time timestamptz;
  end_time timestamptz; boundary timestamp:=t at time zone 'Asia/Seoul'; i app_private.meeting_intents;
begin
  if uid is null or not app_private.active(uid) then raise exception '가입 및 인증을 완료해 주세요.'; end if;
  if length(body::text)>1000 then raise exception '입력 항목을 확인해 주세요.'; end if;
  if action in ('set','clear') then perform pg_advisory_xact_lock_shared(21437,1); end if;
  if action='get' then
    perform app_private.limit_action(uid,'meeting_intent_read',60);
  elsif action='clear' then
    perform app_private.limit_action(uid,'meeting_intent_clear',12);
    delete from app_private.meeting_intents where user_id=uid;
  elsif action='set' then
    perform app_private.limit_action(uid,'meeting_intent_write',6);
    start_time:=case when body->>'preset'='custom' then coalesce((body->>'startsAt')::timestamptz,t) else t end;
    end_time:=case body->>'preset'
      when 'now' then t+interval '2 hours'
      when 'tonight' then (date_trunc('day',boundary)+interval '1 day') at time zone 'Asia/Seoul'
      when 'tomorrow' then (date_trunc('day',boundary)+interval '2 days') at time zone 'Asia/Seoul'
      when 'weekend' then (date_trunc('week',boundary)+interval '7 days') at time zone 'Asia/Seoul'
      when 'custom' then (body->>'endsAt')::timestamptz end;
    if start_time is null or end_time is null or start_time<t-interval '1 minute'
      or end_time<=greatest(t,start_time) or end_time>t+interval '14 days'
      or coalesce((body->>'intensity')::int,0) not between 1 and 3 then
      raise exception '희망 강도와 14일 이내의 공개 시간을 확인해 주세요.';
    end if;
    if body->>'scope'<>'met' and not app_private.receptive(uid) then
      raise exception '새 친구에게 공개하려면 초대 수신에 동의해 주세요.';
    end if;
    insert into app_private.meeting_intents as v(user_id,intensity,activity,scope,starts_at,ends_at,updated_at)
    values(uid,(body->>'intensity')::int,body->>'activity',body->>'scope',start_time,end_time,t)
    on conflict(user_id) do update set intensity=excluded.intensity,activity=excluded.activity,
      scope=excluded.scope,starts_at=excluded.starts_at,ends_at=excluded.ends_at,updated_at=excluded.updated_at;
    perform app_private.event(uid,'meeting_intent_set');
  else raise exception '지원하지 않는 요청이에요.';
  end if;
  select * into i from app_private.meeting_intents where user_id=uid;
  return jsonb_build_object('now',t,'intent',app_private.intent_card(i));
end $function$;

CREATE OR REPLACE FUNCTION app_private.valid_situation(meta jsonb)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
declare field text; upper_bound integer; lower_bound integer; values_list jsonb;
begin
  if jsonb_typeof(meta) is distinct from 'object' or length(meta::text)>2200
    or meta-array['description','icon','purpose','availability','days','hours','months','startsAt','endsAt',
      'tags','representative','priority','enabled','requires']<>'{}'
    or jsonb_typeof(meta->'description') is distinct from 'string' or length(trim(meta->>'description')) not between 1 and 120
    or (meta->>'description') ~ '[[:cntrl:]]'
    or jsonb_typeof(meta->'icon') is distinct from 'string'
    or meta->>'icon' not in ('coffee','sun','moon','activity','book-open','image','shopping-bag','map-pin','users','gift','grid')
    or jsonb_typeof(meta->'purpose') is distinct from 'string'
    or meta->>'purpose' not in ('friend','hobby','companion','conversation','study','regular')
    or jsonb_typeof(meta->'enabled') is distinct from 'boolean'
    or jsonb_typeof(meta->'representative') is distinct from 'boolean'
    or jsonb_typeof(meta->'priority') is distinct from 'number'
    or (meta->>'priority') !~ '^-?[0-9]{1,3}$'
    or (meta->>'priority')::integer not between -100 and 100
    or jsonb_typeof(meta->'tags') is distinct from 'array'
    or jsonb_typeof(meta->'requires') is distinct from 'string'
    or meta->>'requires' not in ('offline','activities','voice','online','dating')
    or jsonb_typeof(meta->'availability') is distinct from 'array'
    or not app_private.valid_intent_availability(meta->'availability','Asia/Seoul') then
    return false;
  end if;
  if jsonb_array_length(meta->'tags')>8 or exists(select 1 from jsonb_array_elements(meta->'tags') v
    where jsonb_typeof(v) is distinct from 'string' or v #>> '{}' !~ '^[A-Za-z0-9-]{1,30}$')
    or exists(select 1 from jsonb_array_elements(meta->'availability') v where not (v ? 'weekday')
      or jsonb_typeof(v->'weekday') is distinct from 'number') then return false; end if;
  foreach field in array array['days','hours','months'] loop
    if jsonb_typeof(meta->field) is distinct from 'array' then return false; end if;
    values_list:=meta->field;
    upper_bound:=case field when 'days' then 7 when 'months' then 12 else 23 end;
    lower_bound:=case when field='hours' then 0 else 1 end;
    if jsonb_array_length(values_list)>24 or exists(select 1 from jsonb_array_elements(values_list) v
      where case when jsonb_typeof(v)='number' and v::text ~ '^[0-9]{1,2}$'
        then v::text::integer not between lower_bound and upper_bound else true end) then return false; end if;
  end loop;
  foreach field in array array['startsAt','endsAt'] loop
    if meta ? field and (jsonb_typeof(meta->field) is distinct from 'string'
      or (meta->>field) !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(Z|[+-][0-9]{2}:[0-9]{2})$') then
      return false;
    end if;
    perform (meta->>field)::timestamptz;
  end loop;
  return not (meta ?& array['startsAt','endsAt']) or (meta->>'startsAt')::timestamptz<(meta->>'endsAt')::timestamptz;
exception when data_exception then return false;
end $function$;

update app_private.intent_presets set situation=situation-'modes' where situation ? 'modes';

CREATE OR REPLACE FUNCTION app_private.situation_available(p app_private.intent_presets, zone text)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  select p.active and not exists(select 1 from unnest(p.activity_ids) ids(id)
    where not exists(select 1 from app_private.intent_activities a where a.id=ids.id and a.active))
    and (p.event_id is null or (app_private.experience_enabled('activities') and exists(
      select 1 from app_private.activities e where e.id=p.event_id and app_private.activity_visible(e))))
    and (p.situation is null or (
      p.situation->'enabled'='true'
      and (p.situation->>'requires'='offline' or (p.situation->>'requires'='activities' and app_private.experience_enabled('activities')))
      and coalesce((p.situation->>'startsAt')::timestamptz<=app_private.clock(),true)
      and coalesce((p.situation->>'endsAt')::timestamptz>app_private.clock(),true)
      and (p.situation->'months'='[]' or p.situation->'months' @> to_jsonb(extract(month from app_private.clock() at time zone zone)::integer))))
$function$;

CREATE OR REPLACE FUNCTION app_private.situation_home_snapshot(uid uuid, zone text)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  with context as materialized (
    select (app_private.clock() at time zone zone) as local_now,
      (select f.value from app_private.lifestyle_fields f where f.user_id=uid and f.field='setting') as setting,
      (select f.value from app_private.lifestyle_fields f where f.user_id=uid and f.field='schedule') as schedule,
      array(select distinct a.id from public.user_interests ui join public.interests i on i.id=ui.interest_id
        join app_private.intent_activities a on a.id=app_private.intent_activity_id(i.label)
        where ui.user_id=uid) as interests,
      array(select distinct a.id from app_private.activity_saves s join app_private.activities e on e.id=s.activity_id
        join app_private.intent_activities a on a.id=app_private.intent_activity_id(e.title) or a.id=case e.category
          when 'outdoor' then 'walk' when 'culture' then 'exhibition' when 'food' then 'food-tour' when 'photo' then 'photography'
          when 'market' then 'market' when 'indoor' then 'board-games' end
        where s.user_id=uid and a.active and app_private.activity_visible(e) and app_private.experience_enabled('activities')) as wishlist,
      coalesce((select array_agg(distinct a.id) from app_private.user_intents i
        join app_private.user_intent_activities t on t.intent_id=i.id
        join app_private.intent_activities a on a.id=coalesce(t.activity_id,app_private.intent_activity_id(t.custom_label)) and a.active
        where i.user_id=uid and i.status in ('active','draft','paused')
          and i.frequency in ('weekly','several_weekly')), '{}'::text[]) as recurring
  ), nearby_candidates as materialized (
    select n.user_id
    from public.user_locations origin cross join public.app_config c
    join public.user_locations n on extensions.st_dwithin(origin.point,n.point,c.prefilter_m)
    where origin.user_id=uid and uid<>n.user_id
    order by n.point operator(extensions.<->) origin.point,n.user_id
    limit 80
  ), public_demand as materialized (
    select t.activity_id as id
    from nearby_candidates n join app_private.user_intents i on i.user_id=n.user_id
    join app_private.user_intent_activities t on t.intent_id=i.id and t.activity_id is not null
    where app_private.intent_visible(uid,i,'new')
    group by t.activity_id having count(distinct i.user_id)>=5
  ), shortcuts as materialized (select * from app_private.activity_shortcuts s where s.user_id=uid),
  presets as materialized (
    select p.id,'preset' as kind,p.activity_ids,
      coalesce((p.situation->>'representative')::boolean,false) as representative,
      coalesce((p.situation->>'priority')::integer,0) as priority,
      p.situation is not null as has_situation,
      p.activity_ids && c.interests as interest,p.activity_ids && c.wishlist as wishlist,
      p.activity_ids && c.recurring as recurring,
      exists(select 1 from public_demand d where d.id=any(p.activity_ids)) as aggregate_demand,
      coalesce((p.situation->'tags' ? c.setting)
        or (c.schedule like 'weekend%' and p.situation->'days'='[6,7]')
        or (c.schedule like '%Evening' and p.situation->'hours' @> '[18]'),false) as lifestyle,
      coalesce(p.situation->'days'<>'[]' and p.situation->'days' @> to_jsonb(extract(isodow from c.local_now)::integer),false) as day_match,
      coalesce(p.situation->'hours'<>'[]' and p.situation->'hours' @> to_jsonb(extract(hour from c.local_now)::integer),false) as hour_match,
      coalesce(p.situation->'months'<>'[]',false) as seasonal,
      coalesce(s.uses,0) as uses,s.last_used_at,s.favorite_at,
      exists(select 1 from shortcuts recent where recent.target_type='activity' and recent.target_id=any(p.activity_ids)
        and recent.last_used_at is not null) as recent_activity,
      jsonb_strip_nulls(jsonb_build_object('id',p.id,'kind','preset','title',p.title,'description',p.situation->>'description',
        'icon',coalesce(p.situation->>'icon','users'),'search',app_private.situation_search(p.activity_ids,p,zone),
        'eventId',p.event_id,'favorite',s.favorite_at is not null,
        'activityLabel',(select string_agg(a.label,' · ' order by ids.ordinality) from unnest(p.activity_ids) with ordinality ids(id,ordinality)
          join app_private.intent_activities a on a.id=ids.id))) as card
    from app_private.intent_presets p cross join context c
    left join shortcuts s on s.target_type='preset' and s.target_id=p.id
    where (p.situation is not null or s.target_id is not null) and app_private.situation_available(p,zone)
  ), ranked as (
    select card || jsonb_build_object('reason',case
      when wishlist then 'wishlist' when interest then 'interest' when uses>0 or recent_activity then 'recent'
      when recurring then 'recurring' when lifestyle then 'lifestyle' when seasonal then 'season'
      when hour_match then 'time' when day_match then 'day' else 'discover' end) as card,
      priority+case when hour_match then 80 else 0 end+case when day_match then 44 else 0 end
        +case when seasonal then 30 else 0 end+case when interest then 55 else 0 end+case when wishlist then 65 else 0 end
        +case when recurring then 25 else 0 end+case when lifestyle then 20 else 0 end
        +case when aggregate_demand then 9 else 0 end
        +case when recent_activity then 16 else 0 end+least(uses*5,25) as score,id
    from presets where has_situation and not representative
  ), activity_cards as (
    select a.id,'activity' as kind,s.uses,s.last_used_at,s.favorite_at,
      jsonb_build_object('id',a.id,'kind','activity','title',a.label,'activityLabel',a.label,'icon','users',
        'favorite',s.favorite_at is not null,'search',app_private.situation_search(array[a.id],null,zone)) as card
    from app_private.intent_activities a join shortcuts s on s.target_type='activity' and s.target_id=a.id where a.active
  ), all_shortcuts as (
    select id,kind,uses,last_used_at,favorite_at,card from presets
    union all select id,kind,uses,last_used_at,favorite_at,card from activity_cards
  )
  select jsonb_build_object(
    'representative',coalesce((select jsonb_agg(card order by priority desc,id)
      from (select card,priority,id from presets where representative order by priority desc,id limit 2) top),'[]'),
    'suggested',coalesce((select jsonb_agg(card order by score desc,id)
      from (select card,score,id from ranked order by score desc,id limit 3) top),'[]'),
    'recent',coalesce((select jsonb_agg(card order by last_used_at desc,id,kind)
      from (select card,last_used_at,id,kind from all_shortcuts where last_used_at is not null
        order by last_used_at desc,id,kind limit 6) top),'[]'),
    'frequent',coalesce((select jsonb_agg(card order by uses desc,last_used_at desc,id,kind)
      from (select card,uses,last_used_at,id,kind from all_shortcuts where uses>1
        order by uses desc,last_used_at desc,id,kind limit 3) top),'[]'),
    'favorites',coalesce((select jsonb_agg(card order by favorite_at desc,id,kind)
      from (select card,favorite_at,id,kind from all_shortcuts where favorite_at is not null
        order by favorite_at desc,id,kind limit 12) top),'[]'))
$function$;

CREATE OR REPLACE FUNCTION public.situation_home(action text, body jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  uid uuid:=auth.uid();
  zone text:=coalesce(body->>'timezone','Asia/Seoul');
  selected_id text:=body->>'id';
  target_kind text:=body->>'kind';
  source text:=body->>'source';
  favorite boolean;
  now_at timestamptz:=app_private.clock();
begin
  if not app_private.active(uid) then
    raise exception using errcode='42501',message='가입 및 인증을 완료해 주세요.';
  end if;
  if jsonb_typeof(body) is distinct from 'object' or length(body::text)>7100 then raise exception '활동 요청을 확인해 주세요.'; end if;
  if action='save_preset' then
    if not app_private.can_operate_content(uid) then
      raise exception using errcode='42501',message='콘텐츠 운영 권한이 필요해요.';
    end if;
    if body-array['id','title','activityIds','frequency','combination','eventId','active','createOnly','situation']<>'{}'
      or (body ? 'situation' and not app_private.valid_situation(body->'situation')) then
      raise exception '상황 추천의 시간, 공개 조건과 내용을 확인해 주세요.';
    end if;
    perform public.intent_catalog('save_preset',body-'situation');
    update app_private.intent_presets set situation=body->'situation' where id=selected_id;
    return jsonb_build_object('ok',true);
  end if;
  if action='list' then
    if body-'timezone'<>'{}' or (body ? 'timezone' and jsonb_typeof(body->'timezone') is distinct from 'string') or length(zone)>64
      or not exists(select 1 from pg_catalog.pg_timezone_names where name=zone) then raise exception '시간대를 확인해 주세요.'; end if;
    perform app_private.limit_action(uid,'situation_home_read',90);
    return app_private.situation_home_snapshot(uid,zone);
  end if;
  if action='clear_recent' then
    if body<>'{}' then raise exception '활동 요청을 확인해 주세요.'; end if;
    perform app_private.limit_action(uid,'situation_home_write',120);
    perform pg_advisory_xact_lock(21437,hashtext(uid::text));
    delete from app_private.activity_shortcuts where user_id=uid and favorite_at is null;
    update app_private.activity_shortcuts set last_used_at=null,uses=0 where user_id=uid and last_used_at is not null;
    return jsonb_build_object('ok',true);
  end if;
  if action not in ('record','favorite') or action is null then raise exception '지원하지 않는 활동 요청이에요.'; end if;
  if body-array['id','kind','source','favorite','timezone']<>'{}'
    or (body ? 'timezone' and jsonb_typeof(body->'timezone') is distinct from 'string') or length(zone)>64
    or not exists(select 1 from pg_catalog.pg_timezone_names where name=zone) then raise exception '활동 요청을 확인해 주세요.'; end if;
  if action='record' and (body ? 'favorite' or jsonb_typeof(body->'source') is distinct from 'string'
    or source not in ('impression','representative','recommended','favorite','frequent','recent','search','picker','friend_search')) then
    raise exception '활동 경로를 확인해 주세요.';
  elsif action='favorite' and (body ? 'source' or jsonb_typeof(body->'favorite') is distinct from 'boolean') then
    raise exception '즐겨찾기 설정을 확인해 주세요.';
  end if;
  perform app_private.limit_action(uid,'situation_home_write',120);
  if action='record' and source in ('search','friend_search') and not (body ?| array['kind','id']) then
    perform app_private.event(uid,'activity_'||source);
    return jsonb_build_object('ok',true);
  end if;
  if jsonb_typeof(body->'kind') is distinct from 'string' or target_kind not in ('preset','activity')
    or jsonb_typeof(body->'id') is distinct from 'string' or selected_id !~ '^[a-z][a-z0-9-]{1,39}$' then
    raise exception '선택한 활동을 확인해 주세요.';
  end if;
  if target_kind='preset' and not exists(select 1 from app_private.intent_presets p
    where p.id=selected_id and app_private.situation_available(p,zone))
    or target_kind='activity' and not exists(select 1 from app_private.intent_activities a where a.id=selected_id and a.active) then
    raise exception '현재 사용할 수 없는 활동이에요.';
  end if;
  if action='record' and source in ('impression','representative','recommended') and not exists(
    select 1 from app_private.intent_presets p where target_kind='preset' and p.id=selected_id and p.situation is not null
      and (source<>'representative' or p.situation->'representative'='true')
      and (source<>'recommended' or p.situation->'representative'='false')) then
    raise exception '상황 카드를 확인해 주세요.';
  end if;
  if action='record' and source in ('impression','friend_search') then
    perform app_private.event(uid,case when source='impression' then 'situation_card_impression' else 'activity_friend_search' end);
    return jsonb_build_object('ok',true);
  end if;
  perform pg_advisory_xact_lock(21437,hashtext(uid::text));
  if action='record' then
    insert into app_private.activity_shortcuts as s(user_id,target_type,target_id,last_used_at,uses)
      values(uid,target_kind,selected_id,now_at,1)
      on conflict on constraint activity_shortcuts_pkey do update set last_used_at=greatest(s.last_used_at,now_at),uses=least(s.uses+1,1000);
    delete from app_private.activity_shortcuts s where s.user_id=uid and s.favorite_at is null
      and (s.target_type,s.target_id) in (select x.target_type,x.target_id from app_private.activity_shortcuts x
        where x.user_id=uid and x.favorite_at is null order by x.last_used_at desc,x.target_id,x.target_type offset 40);
    perform app_private.event(uid,case when source in ('representative','recommended') then 'situation_card_'||source
      else 'activity_'||source end);
  else
    favorite:=(body->>'favorite')::boolean;
    if favorite then
      if (select count(*) from app_private.activity_shortcuts s where s.user_id=uid and s.favorite_at is not null)>=12
        and not exists(select 1 from app_private.activity_shortcuts s where s.user_id=uid and s.target_type=target_kind
          and s.target_id=selected_id and s.favorite_at is not null) then raise exception '즐겨찾기는 12개까지 저장할 수 있어요.'; end if;
      insert into app_private.activity_shortcuts as s(user_id,target_type,target_id,favorite_at)
        values(uid,target_kind,selected_id,now_at)
        on conflict on constraint activity_shortcuts_pkey do update set favorite_at=coalesce(s.favorite_at,now_at);
    else
      delete from app_private.activity_shortcuts s where s.user_id=uid and s.target_type=target_kind and s.target_id=selected_id
        and s.last_used_at is null;
      update app_private.activity_shortcuts s set favorite_at=null where s.user_id=uid and s.target_type=target_kind and s.target_id=selected_id;
    end if;
  end if;
  return jsonb_build_object('ok',true);
end $function$;

CREATE OR REPLACE FUNCTION public.friend_discovery(action text, body jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid:=auth.uid(); old_friends boolean:=action='met'; gender_value text;
  same_gender boolean:=coalesce((body->>'sameGender')::boolean,false); time_limit int:=coalesce((body->>'minutes')::int,0);
  page_offset int:=coalesce((body->>'offset')::int,0); tag text:=nullif(body->>'tag','');
  desired text:=nullif(body->>'intentActivity',''); aid uuid:=nullif(body->>'activity','')::uuid;
  current_only boolean:=coalesce((body->>'available')::boolean,false);
  search jsonb;
  today date:=(app_private.clock() at time zone 'Asia/Seoul')::date; result jsonb;
begin
  if uid is null or not app_private.active(uid) or not app_private.can_discover(uid) then
    raise exception '가입 및 인증을 완료해 주세요.';
  end if;
  if length(body::text)>6800 or action not in ('new','met') or page_offset not between 0 and 480
    or time_limit not between 0 and 180 or length(tag)>64 then raise exception '검색 조건을 확인해 주세요.'; end if;
  perform app_private.limit_action(uid,'recommendations',45);
  if jsonb_typeof(body->'intent') is not null and body->'intent'<>'null' then
    search:=app_private.intent_search_input(body->'intent');
    same_gender:=same_gender or (search->>'sameGender')::boolean;
    search:=search||jsonb_build_object('keys',app_private.intent_keys(search->'activities'));
  end if;
  select gender into gender_value from public.profiles where user_id=uid;
  if aid is not null then
    perform app_private.require_experience(uid,'activities');
    if not exists(select 1 from app_private.activities a where a.id=aid and app_private.activity_visible(a))
      then raise exception '이 활동을 지금 확인할 수 없어요.'; end if;
  end if;

  with new_nearby as materialized (
    select nearby.user_id from public.user_locations l
    cross join public.app_config c join public.user_locations nearby
      on extensions.st_dwithin(l.point,nearby.point,c.prefilter_m)
    where not old_friends and l.user_id=uid and nearby.user_id<>uid
  ), viewer_mix as materialized (
    select p.gender,count(*)::numeric as shown
    from app_private.discovery_exposure e join public.profiles p on p.user_id=e.candidate
    where not same_gender and not old_friends and e.viewer=uid and e.day>=today-7 and e.day<today
      and p.gender in ('여성','남성')
    group by p.gender
  ), candidates as materialized (
    select p.*, app_private.minutes(uid,p.user_id) as route
    from public.profiles p
    where p.user_id<>uid and not app_private.discovery_blocked(uid,p.user_id) and (not same_gender or (gender_value in ('여성','남성') and p.gender=gender_value))
      and (case when old_friends then app_private.met(uid,p.user_id)
        else p.user_id in (select user_id from new_nearby) and app_private.receptive(p.user_id)
          and app_private.eligible(uid,p.user_id) end)
      and (tag is null or exists(select 1 from public.user_interests u where u.user_id=p.user_id and u.interest_id=tag))
      and (aid is null or exists(select 1 from app_private.activity_saves s
        where s.activity_id=aid and s.user_id=p.user_id and s.public_interest))
  ), ranked as materialized (
    select p.user_id,coalesce((selected.marker->>'intensity')::int,i.intensity,0) as intensity,
      coalesce(selected.top_tier,0) as tier,
      case when search is not null then app_private.intent_rank(selected.quality,selected.slot_score,selected.frequency_score,p.route,
        (selected.marker->>'intensity')::int,least(common.total,4)/4,
          coalesce(lifestyle.overlap,.5),case
            when search->>'budgetMax' is null or selected.cards#>>'{0,budgetMax}' is null then .5
            when (selected.cards#>>'{0,budgetMax}')::int <= (search->>'budgetMax')::int then 1 else 0 end)
      else
      .43*(1-least(coalesce(p.route,180),180)::numeric/180)
      + .21*least(common.total,4)/4
      + .08*least(shared.total,2)/2
      + .08*(1-least(abs(app_private.age(uid)-app_private.age(p.user_id)),3)::numeric/3)
      + coalesce(.027*coalesce((selected.marker->>'intensity')::int,i.intensity)
        + case when i.starts_at<=app_private.clock()+interval '2 hours' then .04 else 0 end
        + case when i.activity=desired then .035 else 0 end,0)
      end
      + case when exposure.total=0 then .025 else 0 end
      - .10*least(exposure.total,14)/14
      - .025*greatest(0,coalesce(mix.shown*2/nullif((select sum(shown) from viewer_mix),0),1)-1) as score,
      jsonb_build_object('id',p.user_id,'nickname',p.nickname,'age',app_private.age(p.user_id),'photo',p.photo_path,
        'region',app_private.public_life_zone(p.region),'bio',p.bio,'verified',true,
        'minutes',case when p.route<=180 then ceil(p.route::numeric/30)*30 end,
        'interests',all_tags.labels,'commonInterests',common.labels,'commonActivities',shared.labels,
        'intent',case when desired is not null then app_private.intent_card(i)-'scope'
          when i.intensity=(selected.marker->>'intensity')::int and search is null
            and selected.cards->0->>'startsAt'=to_jsonb(i.starts_at)#>>'{}' then app_private.intent_card(i)-'scope'
          else selected.marker end,'intents',coalesce(selected.cards,'[]')) as card
    from candidates p left join viewer_mix mix on mix.gender=p.gender
    left join app_private.meeting_intents i on i.user_id=p.user_id and i.ends_at>app_private.clock()
      and (i.scope='all' or i.scope=action)
    left join lateral app_private.intents_for(uid,p.user_id,action,search) selected on true
    cross join lateral (select avg(case when own.value=peer.value then 1::numeric else 0 end) as overlap
      from app_private.lifestyle_fields peer join app_private.lifestyle_fields own on own.user_id=uid and own.field=peer.field
      where search is not null and peer.user_id=p.user_id and peer.shared) lifestyle
    cross join lateral (select coalesce(jsonb_agg(a.label order by a.label),'[]') labels from public.user_interests t
      join public.interests a on a.id=t.interest_id where t.user_id=p.user_id) all_tags
    cross join lateral (select count(*)::numeric total,coalesce(jsonb_agg(a.label order by a.label),'[]') labels
      from public.user_interests t join public.user_interests v using(interest_id)
      join public.interests a on a.id=t.interest_id where t.user_id=p.user_id and v.user_id=uid) common
    cross join lateral (select count(*)::numeric total,coalesce(jsonb_agg(a.title order by a.title),'[]') labels
      from app_private.activity_saves t join app_private.activity_saves v using(activity_id)
      join app_private.activities a on a.id=t.activity_id where t.user_id=p.user_id and v.user_id=uid
        and t.public_interest and app_private.activity_visible(a)) shared
    cross join lateral (select count(*)::numeric total from app_private.discovery_exposure e
      where e.candidate=p.user_id and e.day>=today-7 and e.day<today) exposure
    where (time_limit=0 or p.route<=time_limit)
      and (search is null or selected.top_tier is not null)
      and (desired is null or i.activity=desired)
      and (not current_only or selected.marker is not null or i.user_id is not null or (not old_friends and exists(
        select 1 from app_private.availability_windows w where w.user_id=p.user_id and w.scope='friends'
        and w.ends_at>app_private.clock() and w.starts_at<app_private.clock()+interval '72 hours')))
    order by tier desc,score desc,p.user_id limit 25 offset page_offset
  ), page as materialized (select * from ranked order by tier desc,score desc,user_id limit 24),
  exposures as (
    insert into app_private.discovery_exposure(day,viewer,candidate,intensity)
    select today,uid,user_id,intensity from page on conflict do nothing returning 1
  )
  select jsonb_build_object('now',app_private.clock(),'people',coalesce((select jsonb_agg(card||jsonb_build_object('story',app_private.story_visible(uid,user_id,action)) order by tier desc,score desc,user_id) from page),'[]'),
    'nextOffset',case when (select count(*) from ranked)>24 and page_offset<480 then page_offset+24 end,
    'checkingRoutes',not old_friends and not app_private.mock() and exists(
      select 1 from app_private.transit_pairs(uid) p where app_private.route_pair_state(p.a_id,p.b_id)='checking'))
  into result;
  if page_offset=0 then
    perform app_private.event(uid,case when same_gender then 'same_gender_discovery_viewed' else 'friend_discovery_viewed' end);
  end if;
  return result;
end $function$;

CREATE OR REPLACE FUNCTION app_private.experience_catalog_write_v60(action text, body jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid:=auth.uid(); aid uuid:=(body->>'id')::uuid; a app_private.activities;
  gid uuid:=(body->>'groupId')::uuid; result jsonb; consent boolean;
begin
  perform app_private.require_experience(uid,'activities');
  if length(body::text)>4000 or action not in ('save','unsave','interest','view','create_group','share','propose','report') then
    raise exception '놀거리 요청을 확인해 주세요.';
  end if;
  perform app_private.limit_action(uid,'catalog_write',45);

  if action='unsave' then
    perform pg_advisory_xact_lock_shared(21437,1);
    delete from app_private.activity_saves where user_id=uid and activity_id=aid;
    return jsonb_build_object('ok',true);
  end if;
  if action in ('interest','create_group') then
    perform app_private.require_experience(uid,'activity_matching');
    -- Keep new matching operations consistent with block, account and mode changes.
    if action='create_group' then perform app_private.lock_state();
    else perform pg_advisory_xact_lock_shared(21437,1); end if;
    perform app_private.require_experience(uid,'activity_matching');
  end if;
  if action in ('share','propose') then
    perform pg_advisory_xact_lock_shared(21437,1);
    if gid is null then raise exception '활동을 함께할 그룹을 골라 주세요.'; end if;
    perform pg_advisory_xact_lock(hashtextextended(gid::text,21437));
  end if;
  select * into a from app_private.activities where id=aid and app_private.activity_visible(activities) for share;
  if action='interest' and (body->'enabled')='false'::jsonb then
    update app_private.activity_saves set public_interest=false where user_id=uid and activity_id=aid;
    return jsonb_build_object('ok',true);
  end if;
  if a.id is null then raise exception '지금 이용할 수 없는 활동이에요.'; end if;
  if action='save' then
    insert into app_private.activity_saves(user_id,activity_id) values(uid,aid) on conflict do nothing;
    if found then perform app_private.event(uid,'activity_bookmarked',aid); end if;
  elsif action='interest' then
    if jsonb_typeof(body->'enabled') is distinct from 'boolean' or not app_private.receptive(uid)
      then raise exception '초대 수신에 동의한 뒤 관심을 표시해 주세요.'; end if;
    update app_private.activity_saves set public_interest=true where user_id=uid and activity_id=aid and not public_interest;
    if found then perform app_private.event(uid,'activity_interest_enabled',aid);
    elsif not exists(select 1 from app_private.activity_saves where user_id=uid and activity_id=aid)
      then raise exception '활동을 저장한 뒤 관심을 표시해 주세요.'; end if;
  elsif action='view' then
    perform app_private.event(uid,'activity_viewed',aid);
  elsif action='create_group' then
    if not app_private.can_discover(uid) or jsonb_typeof(body->'invitees') is distinct from 'array'
      or jsonb_array_length(body->'invitees') not between 2 and 5 then raise exception '초대할 친구를 2~5명 골라 주세요.'; end if;
    if exists (select 1 from jsonb_array_elements_text(body->'invitees') i(target)
      where not exists(select 1 from app_private.activity_saves s where s.user_id=i.target::uuid and s.activity_id=aid and s.public_interest))
      then raise exception '활동 초대를 받고 싶은 친구만 선택해 주세요.'; end if;
    result:=public.app_command('create_group',body);
    gid:=(result->>'id')::uuid;
    insert into app_private.group_activities values(gid,aid,uid,a.title,app_private.clock());
    insert into public.messages(group_id,author,body,kind,activity_id,created_at)
      values(gid,uid,a.title,'TEXT',aid,app_private.clock());
    perform app_private.event(uid,'activity_group_created',gid);
    return result;
  elsif action in ('share','propose') then
    if not app_private.active(uid) or not app_private.member(uid,gid) or not app_private.open_group(gid) then
      raise exception '활성 그룹 구성원만 활동을 공유할 수 있어요.';
    end if;
    if action='share' then
      insert into app_private.group_activities values(gid,aid,uid,a.title,app_private.clock()) on conflict do nothing;
      if found then
        insert into public.messages(group_id,author,body,kind,activity_id,created_at)
          values(gid,uid,a.title,'TEXT',aid,app_private.clock());
        perform app_private.event(uid,'activity_shared_to_group',gid);
      end if;
    else
      if a.public_point is null then raise exception '공개 장소가 지정된 활동을 골라 주세요.'; end if;
      if a.kind='EVENT' and exists (select 1 from jsonb_array_elements_text(body->'candidates') v
        where v::timestamptz not between a.starts_at and a.ends_at) then
        raise exception '행사 운영 기간 안에서 시간을 골라 주세요.';
      end if;
      result:=public.app_command('propose_meeting',jsonb_build_object('groupId',gid,'title',left(a.title,60),
        'place',a.place,'address',a.address,'lat',extensions.st_y(a.public_point::extensions.geometry),
        'lon',extensions.st_x(a.public_point::extensions.geometry),'candidates',body->'candidates'));
      insert into app_private.meeting_activities(meeting_id,activity_id,title,place,address,public_point)
        values((result->>'id')::uuid,aid,a.title,a.place,a.address,a.public_point);
      return result;
    end if;
  else
    insert into app_private.content_reports(activity_id,reporter,reason) values(aid,uid,trim(body->>'reason'))
      on conflict(activity_id,reporter) do nothing;
  end if;
  return jsonb_build_object('ok',true);
end $function$;

CREATE OR REPLACE FUNCTION public.lightning_write(action text, body jsonb DEFAULT '{}'::jsonb)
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
  if action='create' then perform pg_advisory_xact_lock(hashtextextended(uid::text,21463)); end if;
  t:=case when app_private.mock() then app_private.clock() else clock_timestamp() end;

  if action='create' then
    if not app_private.can_discover(uid) then raise exception '가입 및 인증을 완료한 뒤 약속을 제안해 주세요.'; end if;
    requested:=(body->>'requestId')::uuid;
    select * into m from app_private.lightning_meetings where host=uid and request_id=requested;
    if found then return app_private.lightning_card(uid,m); end if;
    gid:=(body->>'groupId')::uuid;
    if requested is null or not app_private.member(uid,gid) or not exists(
      select 1 from public.groups where id=gid and status not in ('DISBANDED','EXPIRED')
    ) or jsonb_typeof(body->'recipients') is distinct from 'array' then
      raise exception '함께 만났던 친구와 그룹을 골라 주세요.';
    end if;
    select array_agg(distinct value::uuid) into recipients from jsonb_array_elements_text(body->'recipients');
    if coalesce(cardinality(recipients),0) not between 1 and 5 or uid=any(recipients)
      or jsonb_array_length(body->'recipients')<>cardinality(recipients)
      or exists(select 1 from unnest(recipients) r(id) where id is null or not app_private.met_in_group(uid,id,gid))
      or exists(select 1 from unnest(recipients) a(id) cross join unnest(recipients) b(id)
        where a.id<b.id and not app_private.met_in_group(a.id,b.id,gid))
      then raise exception '모든 초대 대상이 같은 그룹의 인증 만남에서 서로 만난 적이 있어야 해요.'; end if;
    if exists(select 1 from app_private.lightning_meetings n join app_private.lightning_invitations i on i.meeting_id=n.id
      where n.host=uid and i.recipient=any(recipients) and ((i.status='DECLINED' and i.updated_at>t-interval '24 hours')
        or (n.status in ('PENDING','CONFIRMED') and n.starts_at>t and (i.status='ACCEPTED' or (i.status='INVITED' and n.respond_by>t)))))
      then raise exception '아직 응답을 기다리거나 최근에 거절한 친구가 있어요.'; end if;
    if (select count(*) from app_private.lightning_meetings where host=uid and created_at>t-interval '24 hours')>=6
      then raise exception '오늘 보낼 수 있는 번개약속 초대를 모두 보냈어요.'; end if;
  else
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
  end if;

  if action in ('create','revise') then
    if action='revise' and (m.host<>uid or not app_private.can_discover(uid) or t>=m.starts_at)
      then raise exception '약속을 변경할 수 있는 시간이 지났거나 권한이 없어요.'; end if;
    select * into venue_row from app_private.lightning_venues v where v.id=(body->>'venueId')::uuid and v.enabled;
    if not found then raise exception '공개 만남 장소를 골라 주세요.'; end if;
    select schedule.start_time,schedule.cutoff,schedule.note into start_time,cutoff,raw_note
    from app_private.lightning_schedule(body,t) schedule;
    if action='create' then
      insert into app_private.lightning_meetings(group_id,host,request_id,activity,venue_id,venue,address,note,cost,starts_at,respond_by,created_at)
      values(gid,uid,requested,body->>'activity',venue_row.id,venue_row.name,venue_row.address,raw_note,(body->>'cost')::int,start_time,cutoff,t)
      returning * into m;
      insert into app_private.lightning_invitations(meeting_id,recipient,updated_at)
        select m.id,id,t from unnest(recipients) id;
      perform app_private.event(uid,'lightning_created',m.id);
    else
      update app_private.lightning_meetings set activity=body->>'activity',venue_id=venue_row.id,venue=venue_row.name,
        address=venue_row.address,note=raw_note,cost=(body->>'cost')::int,starts_at=start_time,respond_by=cutoff,
        version=version+1,status='PENDING' where id=mid returning * into m;
      update app_private.lightning_invitations i set status=case when app_private.met_in_group(uid,i.recipient,gid)
        and not exists(select 1 from app_private.lightning_invitations j where j.meeting_id=m.id and j.recipient<>i.recipient
          and j.status in ('INVITED','ACCEPTED') and app_private.pair_blocked(i.recipient,j.recipient))
        then 'INVITED' else 'EXPIRED' end,updated_at=t
        where i.meeting_id=m.id and i.status in ('INVITED','ACCEPTED');
    end if;
    for notice_user in select i.recipient from app_private.lightning_invitations i where i.meeting_id=m.id and i.status='INVITED' loop
      perform app_private.lightning_notice(m,notice_user,uid,action,case when action='create' then '새 초대가 왔어요' else '약속 내용이 바뀌었어요' end);
    end loop;
  elsif action='cancel' then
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

CREATE OR REPLACE FUNCTION app_private.change_meeting_before_friend_groups(uid uuid, action text, body jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
begin
  if action='propose_meeting' and not app_private.can_discover(uid) then
    raise exception '가입 및 인증을 완료한 뒤 약속을 제안해 주세요.';
  end if;
  return app_private.change_meeting_v4(uid,action,body);
end $function$;

CREATE OR REPLACE FUNCTION public.universal_intent(action text, body jsonb DEFAULT '{}'::jsonb)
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
    if action is null or action not in ('save','pause','reactivate','delete') then raise exception '지원하지 않는 요청이에요.'; end if;
    perform app_private.lock_state();
    perform app_private.limit_action(uid,'universal_intent_write',18);
    iid:=nullif(body->>'id','')::uuid;
    if iid is not null then
      select * into i from app_private.user_intents where id=iid and user_id=uid and status<>'deleted' for update;
      if not found then raise exception '수정할 수 있는 만남 의사가 없어요.'; end if;
      if (body->>'revision')::int is distinct from i.revision then raise exception '만남 의사가 변경됐어요. 새로 고침해 주세요.'; end if;
    elsif action<>'save' then raise exception '수정할 만남 의사를 선택해 주세요.';
    end if;
    if action='save' then
      input:=body->'input';
      if jsonb_typeof(input) is distinct from 'object' or input-array['title','description','purpose','method','combination','timezone',
        'availability','scheduleCondition','frequency','frequencyCondition','region','durationMinutes','minPeople','maxPeople','budgetMax',
        'intensity','scope','allowSimilar','openToCategory','status','publication','eventId','activities']<>'{}'
        then raise exception '입력 항목을 확인해 주세요.'; end if;
      terms:=app_private.parse_intent_terms(input->'activities',iid);
      zone:=coalesce(input->>'timezone','Asia/Seoul'); slots:=coalesce(input->'availability','[]');
      schedule_level:=coalesce(input->>'scheduleCondition','unknown');
      frequency_level:=coalesce(input->>'frequencyCondition','unknown');
      frequency_value:=coalesce(input->>'frequency','undecided');
      title_value:=btrim(input->>'title'); notes:=coalesce(btrim(input->>'description'),'');
      destination:=nullif(btrim(input->>'region'),''); purpose_value:=coalesce(input->>'purpose','friend');
      method_value:=coalesce(input->>'method','offline'); intensity_value:=coalesce((input->>'intensity')::int,2);
      state_value:=coalesce(input->>'status','draft'); scope_value:=coalesce(input->>'scope','private');
      duration_value:=(input->>'durationMinutes')::int; min_size:=coalesce((input->>'minPeople')::int,3);
      max_size:=coalesce((input->>'maxPeople')::int,6); budget_value:=(input->>'budgetMax')::int;
      timer:=coalesce(input->>'publication','fortnight'); event_value:=nullif(input->>'eventId','')::uuid;
      if not exists(select 1 from app_private.intent_policies where (purpose,method)=(purpose_value,method_value) and enabled)
        then raise exception '지금은 오프라인 친구 만남을 설정할 수 있어요.'; end if;
      if not app_private.valid_intent_availability(slots,zone)
        or not coalesce(length(title_value) between 1 and 60,false) or length(notes)>240
        or schedule_level not in ('unknown','flexible','preferred','required')
        or frequency_level not in ('unknown','flexible','preferred','required')
        or frequency_value not in ('once','occasionally','weekly','several_weekly','undecided')
        or (frequency_level in ('required','preferred') and frequency_value='undecided')
        or (schedule_level in ('required','preferred'))<>(jsonb_array_length(slots)>0)
        or (schedule_level='required' and not exists(select 1 from jsonb_array_elements(slots) v where v?'weekday' or (v->>'end')::timestamptz>t))
        or state_value not in ('active','draft','paused') or scope_value not in ('private','new','met','all')
        or coalesce(input->>'combination','all') not in ('all','any') or intensity_value not between 1 and 3
        or timer not in ('now','fortnight','month') or min_size not between 3 and 6 or max_size not between min_size and 6
        or (duration_value is not null and duration_value not between 15 and 480)
        or (budget_value is not null and budget_value not between 0 and 10000000)
        or length(destination)>30 or coalesce(destination~'[0-9@/]' or destination~'[[:cntrl:]]',false)
        or (event_value is not null and event_value is distinct from i.event_id and not exists(
          select 1 from app_private.activities a where a.id=event_value and app_private.activity_visible(a)))
        then raise exception '제목, 시간, 빈도, 인원과 공개 범위를 확인해 주세요.'; end if;
      expires:=t+case timer when 'now' then interval '2 hours' when 'month' then interval '30 days' else interval '14 days' end;
    else
      state_value:=case action when 'pause' then 'paused' when 'delete' then 'deleted' else 'active' end;
      scope_value:=i.scope;
      expires:=case action when 'reactivate' then t+
        case when i.expires_at-i.starts_at<=interval '2 hours' then interval '2 hours'
          when i.expires_at-i.starts_at>interval '14 days' then interval '30 days' else interval '14 days' end
        else i.expires_at end;
      if action='reactivate' and i.schedule_condition='required' and not exists(
        select 1 from jsonb_array_elements(i.availability) v where v?'weekday' or (v->>'end')::timestamptz>t)
        then raise exception '지난 필수 일정은 수정한 뒤 다시 공개해 주세요.'; end if;
    end if;
    if state_value='active' and scope_value='private' then state_value:='draft'; end if;
    if state_value='active' and scope_value in ('all','new') and not app_private.receptive(uid)
      then raise exception '새 친구에게 공개하려면 초대 수신에 동의해 주세요.'; end if;
    if state_value='active' then
      select count(*) into existing_count from app_private.user_intents
      where user_id=uid and status='active' and expires_at>t and id is distinct from iid;
      if existing_count>=5 then raise exception '공개 중인 만남 의사는 최대 5개예요.'; end if;
    end if;
    if iid is null and (select count(*) from app_private.user_intents where user_id=uid and status<>'deleted')>=20
      then raise exception '만남 의사는 최대 20개 보관할 수 있어요.'; end if;
    if action='save' then
      insert into app_private.user_intents as u(id,user_id,title,description,purpose,method,combination,timezone,availability,schedule_condition,
        frequency,frequency_condition,duration_minutes,min_people,max_people,region,budget_max,intensity,scope,allow_similar,open_to_category,
        status,starts_at,expires_at,updated_at,event_id)
      values(coalesce(iid,gen_random_uuid()),uid,title_value,notes,purpose_value,method_value,coalesce(input->>'combination','all'),zone,slots,
        schedule_level,frequency_value,frequency_level,duration_value,min_size,max_size,destination,budget_value,intensity_value,scope_value,
        coalesce((input->>'allowSimilar')::boolean,false),coalesce((input->>'openToCategory')::boolean,false),state_value,t,expires,t,event_value)
      on conflict(id) do update set title=excluded.title,description=excluded.description,purpose=excluded.purpose,method=excluded.method,
        combination=excluded.combination,timezone=excluded.timezone,availability=excluded.availability,schedule_condition=excluded.schedule_condition,
        frequency=excluded.frequency,frequency_condition=excluded.frequency_condition,duration_minutes=excluded.duration_minutes,
        min_people=excluded.min_people,max_people=excluded.max_people,region=excluded.region,budget_max=excluded.budget_max,
        intensity=excluded.intensity,scope=excluded.scope,allow_similar=excluded.allow_similar,open_to_category=excluded.open_to_category,
        status=excluded.status,starts_at=excluded.starts_at,expires_at=excluded.expires_at,updated_at=t,revision=u.revision+1,legacy=false,event_id=excluded.event_id
      returning id into iid;
      delete from app_private.user_intent_activities where intent_id=iid;
      insert into app_private.user_intent_activities(intent_id,activity_id,custom_label,position)
        select iid,value->>'id',value->>'label',position from jsonb_array_elements(terms) with ordinality as v(value,position);
    else
      update app_private.user_intents set legacy=false,status=state_value,expires_at=expires,
        starts_at=case when action='reactivate' then t else starts_at end,updated_at=t,revision=revision+1 where id=iid;
    end if;
    if i.legacy then delete from app_private.meeting_intents where user_id=uid; end if;
    if state_value='deleted' then delete from app_private.user_intents where id=iid; end if;
  end if;
  return jsonb_build_object('now',t,'intents',coalesce((select jsonb_agg(app_private.intent_display(u,true) order by u.updated_at desc,u.id)
    from app_private.user_intents u where user_id=uid and status<>'deleted'),'[]'));
exception when invalid_text_representation or numeric_value_out_of_range or invalid_parameter_value then
  raise exception '입력 항목을 확인해 주세요.';
end $function$;

CREATE OR REPLACE FUNCTION app_private.group_plan_members(uid uuid, gid uuid, targets uuid[])
 RETURNS uuid[]
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
declare members uuid[]; cap int; minimum int;
begin
  select group_max,group_min into cap,minimum from public.app_config;
  if not coalesce(app_private.active(uid) and app_private.can_discover(uid),false) then
    raise exception '가입 및 인증을 완료한 뒤 초대해 주세요.';
  end if;
  if targets is null or array_position(targets,null) is not null
    or cardinality(targets)<>(select count(distinct x) from unnest(targets) x)
    or uid=any(targets) or (gid is null and cardinality(targets) not between minimum-1 and cap-1)
    or (gid is not null and cardinality(targets)<>1) then
    raise exception '모임에 초대할 친구를 확인해 주세요.';
  end if;
  if gid is not null then
    if not app_private.member(uid,gid) or not exists(select 1 from public.groups g where g.id=gid
      and g.status not in ('EXPIRED','DISBANDED') and (g.deadline is null or g.deadline>app_private.clock() or g.first_verified_at is not null))
    then raise exception '초대할 수 없는 모임이에요.'; end if;
    if exists(select 1 from public.group_invitations i where i.group_id=gid and i.invitee=any(targets))
      then raise exception '이 모임에서 이미 보낸 초대예요.'; end if;
    select array_agg(user_id) into members from (
      select m.user_id from public.group_members m where m.group_id=gid and m.left_at is null
      union select i.invitee from public.group_invitations i where i.group_id=gid and i.status='PENDING'
    ) current_plan;
    if members && targets then raise exception '이미 모임에 참가한 친구예요.'; end if;
  else
    members := array[uid];
  end if;
  if cardinality(members)+cardinality(targets)>cap then raise exception '모임 초대 인원이 가득 찼어요.'; end if;
  if exists(select 1 from unnest(targets) x where not coalesce(app_private.receptive(x) and app_private.eligible(uid,x) and not app_private.pair_blocked(uid,x),false))
    then raise exception '지금 초대를 받을 수 없는 친구예요.'; end if;
  return members||targets;
end $function$;

CREATE OR REPLACE FUNCTION app_private.invite(uid uuid, gid uuid, target uuid)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare g public.groups%rowtype;
begin
  if not app_private.can_discover(uid) then raise exception '가입 및 인증을 완료한 뒤 초대해 주세요.'; end if;
  select * into g from public.groups where id=gid;
  if not app_private.member(uid,gid) or g.status in ('EXPIRED','DISBANDED')
    or (g.first_verified_at is null and g.deadline <= app_private.clock()) then raise exception '초대할 수 없는 모임이에요.'; end if;
  if exists(select 1 from public.group_invitations where group_id=gid and invitee=target and status='PENDING') then return; end if;
  if not app_private.receptive(target) then raise exception '지금 초대를 받을 수 없는 친구예요.'; end if;
  if not app_private.eligible(uid,target) or not app_private.group_all_eligible(gid,target)
    then raise exception '모든 구성원과 친구 조건이 맞아야 초대할 수 있어요.'; end if;
  perform app_private.limit_action(uid,'group_invite',24);
  if app_private.member_count(gid)+(select count(*) from public.group_invitations where group_id=gid and status='PENDING')
    >= (select group_max from public.app_config) then raise exception '모임 초대 인원이 가득 찼어요.'; end if;
  insert into public.group_invitations(group_id,invitee,sender,created_at) values(gid,target,uid,app_private.clock())
    on conflict(group_id,invitee) do nothing;
  if not found then raise exception '이 모임에서 이미 응답한 초대예요.'; end if;
  perform app_private.notice(target,'새 모임 초대',g.name,'/groups');
  perform app_private.event(uid,'group_invited',gid);
end $function$;

CREATE OR REPLACE FUNCTION public.group_experience_write(action text, body jsonb DEFAULT '{}'::jsonb)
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
    when 'availability_set','availability_clear' then
      perform app_private.require_experience(uid,'availability');
      scope_key:=coalesce(gid::text,'friends');
      if action='availability_clear' then
        delete from app_private.availability_windows where user_id=uid and scope=scope_key;
      else
        start_time:=(body->>'startsAt')::timestamptz; end_time:=(body->>'endsAt')::timestamptz;
        if start_time is null or end_time is null or not isfinite(start_time) or not isfinite(end_time)
          or start_time<t-interval '2 minutes' or end_time>t+interval '14 days'
          or end_time<greatest(start_time,t)+interval '30 minutes' or end_time>start_time+interval '48 hours' then
          raise exception '오늘부터 14일 이내에 30분~48시간의 가능 시간을 골라 주세요.';
        end if;
        if gid is null and not app_private.receptive(uid) then
          raise exception '새 친구에게 알리려면 초대 수신에 동의해 주세요.';
        end if;
        insert into app_private.availability_windows values(uid,scope_key,greatest(start_time,t),end_time,(body->>'budget')::int)
          on conflict(user_id,scope) do update set starts_at=excluded.starts_at,ends_at=excluded.ends_at,budget=excluded.budget;
        perform app_private.event(uid,'availability_enabled');
      end if;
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
    when 'quest_start','quest_complete' then
      perform app_private.require_experience(uid,'group_quests');
      if gid is null or not app_private.open_group(gid) then raise exception '활성 그룹에서만 퀘스트를 진행할 수 있어요.'; end if;
      season_month:=date_trunc('month',t at time zone 'Asia/Seoul')::date;
      choice:=body->>'quest';
      if action='quest_start' then
        if not exists(select 1 from app_private.quest_templates q join app_private.activities a on a.id=q.activity_id
          where q.id=choice and app_private.activity_visible(a)) then raise exception '진행할 수 없는 퀘스트예요.'; end if;
        insert into app_private.group_quests values(gid,choice,season_month,t,null) on conflict do nothing;
        if found then perform app_private.event(uid,'quest_started',gid); end if;
      else
        if (body->'confirmed') is distinct from 'true'::jsonb then raise exception '활동을 함께 마쳤는지 확인해 주세요.'; end if;
        update app_private.group_quests set completed_at=t
          where group_id=gid and quest=choice and season=season_month and completed_at is null;
        if found then perform app_private.event(uid,'quest_completed',gid);
        elsif not exists(select 1 from app_private.group_quests where group_id=gid and quest=choice and season=season_month)
          then raise exception '이번 달에 시작한 퀘스트만 완료할 수 있어요.'; end if;
      end if;
    when 'role_claim','role_release' then
      perform app_private.require_experience(uid,'group_planner');
      if gid is null or not app_private.open_group(gid) then raise exception '활성 그룹에서만 역할을 정할 수 있어요.'; end if;
      choice:=body->>'role';
      if action='role_release' then
        delete from app_private.group_plan_roles where group_id=gid and activity_id=aid and role=choice and assignee=uid;
      else
        if not exists(select 1 from app_private.activities a where a.id=aid and app_private.activity_visible(a) and choice=any(a.roles)) then
          raise exception '준비 목록에 있는 역할을 골라 주세요.';
        end if;
        insert into app_private.group_plan_roles values(gid,aid,choice,uid)
          on conflict(group_id,activity_id,role) do update set assignee=excluded.assignee
          where group_plan_roles.assignee=uid or not app_private.member(group_plan_roles.assignee,gid);
        if not found then raise exception '이미 다른 친구가 맡은 역할이에요.'; end if;
      end if;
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

revoke all on function app_private.situation_available(app_private.intent_presets,text),
  app_private.situation_home_snapshot(uuid,text) from public,anon,authenticated;
drop function app_private.situation_home_snapshot(uuid,text,text);
drop function app_private.situation_available(app_private.intent_presets,text,text);
drop function app_private.social_preferences(uuid,jsonb);
drop function public.dev_seed_email(integer);
drop function public.dev_mock_enabled();
alter table public.private_user_data drop column social_mode;
