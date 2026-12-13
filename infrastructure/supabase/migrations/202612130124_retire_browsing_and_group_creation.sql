-- The invite picker remains scoped to an existing group. Public RPC entry points retain their grants.
CREATE OR REPLACE FUNCTION app_private.group_invite_candidates(uid uuid, page_offset integer, tag text, group_scope uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  with ranked as (
    select p.user_id,
      c.w_transit * (1 - app_private.minutes(uid,p.user_id)::numeric/c.transit_max)
      + c.w_interest * coalesce(sim.shared::numeric/nullif(sim.total,0),0)
      + c.w_age * (1 - abs(app_private.age(uid)-app_private.age(p.user_id))::numeric/c.age_gap)
      + c.w_activity * greatest(0,1 - greatest(0,extract(epoch from app_private.clock()-p.last_active))/2592000) as score
    from public.user_locations l
    join public.user_locations nearby on nearby.user_id<>uid
    join public.profiles p on p.user_id=nearby.user_id
    cross join public.app_config c
    cross join lateral (
      select count(*) filter(where n=2) shared,count(*) total from (
        select count(*) n from public.user_interests where user_id in (uid,p.user_id) group by interest_id
      ) s
    ) sim
    where l.user_id=uid and extensions.st_dwithin(l.point,nearby.point,c.prefilter_m)
    and app_private.receptive(p.user_id) and app_private.eligible(uid,p.user_id)
    and not app_private.member(p.user_id,group_scope)
      and not exists(select 1 from public.group_invitations i where i.group_id=group_scope and i.invitee=p.user_id)
    and (tag is null or exists(
      select 1 from public.user_interests i where i.user_id=p.user_id and i.interest_id=tag))
    order by score desc,p.user_id limit 24 offset greatest(0,least(page_offset,100000))
  )
  select coalesce(jsonb_agg(app_private.profile_card(uid,user_id) order by score desc,user_id),'[]'::jsonb) from ranked
$function$;

revoke all on function app_private.group_invite_candidates(uuid,integer,text,uuid) from public, anon, authenticated;

CREATE OR REPLACE FUNCTION app_private.app_query_v60(action text, body jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid := auth.uid(); answer jsonb; gid uuid; target uuid; page_offset int;
begin
  if uid is null then raise exception '로그인이 필요해요.'; end if;
  if action='self' then return app_private.self(uid); end if;
  if action='interests' then return (select jsonb_agg(to_jsonb(i) order by label) from public.interests i); end if;
  if not app_private.active(uid) then raise exception '가입 및 인증을 완료해 주세요.'; end if;
  case action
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
        then app_private.group_invite_candidates(uid,page_offset,body->>'tag',gid) else '[]'::jsonb end;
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
  if action in ('invite','accept_invite','decline_invite','leave_group','send_message','mark_read') then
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

CREATE OR REPLACE FUNCTION app_private.groups_action_v61(uid uuid, action text, body jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare gid uuid := (body->>'groupId')::uuid; target uuid; i public.group_invitations%rowtype; g public.groups%rowtype;
  m_id uuid; reply_to uuid; t timestamptz := app_private.clock(); c public.app_config%rowtype; member_total int;
begin
  select * into c from public.app_config;
  if action='invite' then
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

CREATE OR REPLACE FUNCTION app_private.experience_catalog_write_v60(action text, body jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid:=auth.uid(); aid uuid:=(body->>'id')::uuid; a app_private.activities;
  gid uuid:=(body->>'groupId')::uuid; result jsonb;
begin
  perform app_private.require_experience(uid,'activities');
  if length(body::text)>4000 or action not in ('save','unsave','interest','view','share','propose','report') then
    raise exception '놀거리 요청을 확인해 주세요.';
  end if;
  perform app_private.limit_action(uid,'catalog_write',45);

  if action='unsave' then
    perform pg_advisory_xact_lock_shared(21437,1);
    delete from app_private.activity_saves where user_id=uid and activity_id=aid;
    return jsonb_build_object('ok',true);
  end if;
  if action='interest' then
    perform app_private.require_experience(uid,'activity_matching');
    -- Keep new matching operations consistent with block, account and mode changes.
    perform pg_advisory_xact_lock_shared(21437,1);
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

drop function app_private.discovery_page(uuid,integer,text);
drop function app_private.recommendations(uuid,integer,text);
drop function app_private.discovery(uuid,integer,text,uuid);

CREATE OR REPLACE FUNCTION public.group_preflight(body jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid:=auth.uid(); gid uuid:=(body->>'groupId')::uuid; members uuid[]; result jsonb; plan jsonb; search jsonb;
  stored app_private.intent_group_plans; creator uuid;
begin
  if length(body::text)>8500 then raise exception '그룹 초대 조건을 확인해 주세요.'; end if;
  result:=app_private.group_preflight_v61(body);
  if result->>'state'<>'ready' then return result; end if;
  select * into stored from app_private.intent_group_plans where group_id=gid;
  if stored is not null then
    select g.creator into creator from public.groups g where id=gid;
    search:=stored.search;
    members:=app_private.group_plan_members(uid,gid,array(select value::uuid from jsonb_array_elements_text(body->'invitees')));
    plan:=app_private.intent_group_plan(coalesce(creator,uid),members,search,stored.activity_keys);
    if plan is null then return jsonb_build_object('state','intent_conflict'); end if;
    return result||jsonb_build_object('intentPlan',plan-'keys');
  end if;
  return result;
end $function$;

CREATE OR REPLACE FUNCTION app_private.group_plan_members(uid uuid, gid uuid, targets uuid[])
 RETURNS uuid[]
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
declare members uuid[]; cap int;
begin
  select group_max into cap from public.app_config;
  if not coalesce(app_private.active(uid) and app_private.can_discover(uid),false) then
    raise exception '가입 및 인증을 완료한 뒤 초대해 주세요.';
  end if;
  if targets is null or array_position(targets,null) is not null
    or cardinality(targets)<>(select count(distinct x) from unnest(targets) x)
    or uid=any(targets) or gid is null or cardinality(targets)<>1 then
    raise exception '모임에 초대할 친구를 확인해 주세요.';
  end if;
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
  if cardinality(members)+cardinality(targets)>cap then raise exception '모임 초대 인원이 가득 찼어요.'; end if;
  if exists(select 1 from unnest(targets) x where not coalesce(app_private.receptive(x) and app_private.eligible(uid,x) and not app_private.pair_blocked(uid,x),false))
    then raise exception '지금 초대를 받을 수 없는 친구예요.'; end if;
  return members||targets;
end $function$;

CREATE OR REPLACE FUNCTION app_private.group_preflight_v61(body jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid:=auth.uid(); members uuid[]; plan_state text;
begin
  if uid is null then raise exception '로그인이 필요해요.'; end if;
  if (case when jsonb_typeof(body->'invitees')='array' then jsonb_array_length(body->'invitees') <> 1 else true end)
    then raise exception '모임에 초대할 친구를 확인해 주세요.'; end if;
  perform pg_advisory_xact_lock_shared(21437,1);
  perform app_private.limit_action(uid,'group_preflight',90);
  members:=app_private.group_plan_members(uid,(body->>'groupId')::uuid,
    array(select value::uuid from jsonb_array_elements_text(body->'invitees')));
  plan_state:=app_private.group_plan_state(members);
  if plan_state='checking' then
    perform pg_advisory_xact_lock(hashtextextended(uid::text,21521));
    delete from app_private.group_route_requests where owner_id=uid and expires_at<=now();
    if (select count(*) from (
      select from_id,to_id from app_private.group_route_requests where owner_id=uid
      union select a,b from app_private.group_plan_pairs(members) where state='checking'
    ) active_requests)>30 then
      raise exception '이동 시간 확인 요청이 많아요. 잠시 후 다시 시도해 주세요.';
    end if;
    insert into app_private.group_route_requests(owner_id,from_id,to_id,group_id,expires_at)
      select uid,a,b,(body->>'groupId')::uuid,now()+interval '30 minutes' from app_private.group_plan_pairs(members) where state='checking'
      on conflict(owner_id,from_id,to_id) do update set group_id=excluded.group_id
        where app_private.group_route_requests.group_id is distinct from excluded.group_id;
  end if;
  return jsonb_build_object('state',plan_state);
end $function$;

CREATE OR REPLACE FUNCTION app_private.groups_action_v62(uid uuid, action text, body jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare gid uuid:=(body->>'groupId')::uuid; creator uuid; plan jsonb;
  stored app_private.intent_group_plans; members uuid[];
begin
  if action in ('invite','accept_invite') then
    if action='invite' and exists(select 1 from public.group_invitations i
      where i.group_id=gid and i.invitee=(body->>'userId')::uuid and i.status='PENDING'
        and i.sender=uid and app_private.member(uid,gid)) then
      return app_private.groups_action_v61(uid,action,body);
    end if;
    select * into stored from app_private.intent_group_plans where group_id=gid;
    if found and (case when action='invite' then app_private.member(uid,gid)
      else exists(select 1 from public.group_invitations i where i.group_id=gid and i.invitee=uid and i.status='PENDING') end) then
      select g.creator into creator from public.groups g where id=gid;
      members:=case when action='invite' then app_private.group_plan_members(uid,gid,array[(body->>'userId')::uuid])
        else app_private.intent_group_members(gid) end;
      if creator is null or not creator=any(members) then
        raise exception '활동 초대 조건을 확인할 수 없어요.'; end if;
      perform app_private.require_group_plan(members);
      plan:=app_private.intent_group_plan(creator,members,stored.search,stored.activity_keys);
      if plan is null then raise exception '초대 이후 함께할 활동이나 일정이 달라졌어요. 그룹 제안을 다시 확인해 주세요.'; end if;
    end if;
  end if;
  return app_private.groups_action_v61(uid,action,body);
end $function$;
