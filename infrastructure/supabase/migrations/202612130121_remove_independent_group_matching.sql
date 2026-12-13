-- The shared room, offer, activity and accounting records still back current socialing.
-- Close obsolete proposals without removing their offers or any live rooms or payment rows.
update app_private.friend_group_matches m set state='CLOSED',expires_at=app_private.clock()
where m.state='PROPOSED' and not exists(select 1 from app_private.socialing_matches s where s.match=m.id);
update app_private.friend_group_queue q set state='IDLE',match=null,respond_by=null,reminder_at=null
where q.state in ('WAITING','PROPOSED','ACCEPTED')
  and not exists(select 1 from app_private.socialing_matches s where s.match=q.match);

-- Keep expiry, safety rechecks and existing reminders on their original schedule.
create function app_private.maintain_socialing_offers() returns void
language plpgsql set search_path='' as $$
declare mid uuid; candidate uuid; t timestamptz:=app_private.clock();
begin
  for mid in select m.id from app_private.friend_group_matches m
    join app_private.socialing_matches s on s.match=m.id
    where m.state='PROPOSED' and (m.expires_at<=t
      or (select count(*) from app_private.friend_group_queue q where q.match=m.id)<4
      or exists(select 1 from app_private.friend_group_queue q where q.match=m.id
        and (q.state='PROPOSED' and q.respond_by<=t or not app_private.friend_match_eligible(q))))
    order by m.expires_at,m.id limit 50
  loop
    perform app_private.friend_match_ready(mid);
  end loop;
  for candidate in update app_private.friend_group_queue q set reminder_at=t
    from app_private.friend_group_matches m join app_private.socialing_matches s on s.match=m.id
    where q.match=m.id and m.state='PROPOSED' and q.state='PROPOSED'
      and q.reminder_at is null and q.respond_by between t and t+interval '3 hours'
    returning q.uid
  loop
    perform app_private.notice(candidate,'그룹 응답 마감이 가까워요','내 그룹에서 참가 여부를 알려 주세요.','/my-group');
  end loop;
end $$;
revoke all on function app_private.maintain_socialing_offers() from public,anon,authenticated;

create or replace function app_private.friend_group_job() returns void
language plpgsql set search_path='' as $$
declare gid uuid;
begin
  perform app_private.lock_state();
  for gid in select e.room from app_private.friend_group_engagement e
    where e.next_check_at<=app_private.friend_engagement_clock() order by e.next_check_at,e.room limit 100
  loop
    perform app_private.friend_engagement_sync(gid);
  end loop;
  perform app_private.maintain_socialing_offers();
  if exists(select 1 from app_private.friend_conversation_policy where singleton and enabled) then
    for gid in select room from app_private.friend_group_engagement
      where state in ('TRIAL','EXTENDED') and deadline>app_private.clock()
      order by hashtextextended(room::text, floor(extract(epoch from app_private.clock())/600)::bigint) limit 100
    loop
      perform app_private.friend_conversation_prepare(gid);
      perform app_private.friend_conversation_notify_first(gid);
    end loop;
  end if;
  perform app_private.socialing_match_batch();
end $$;

drop function app_private.friend_group_job_before_socialing();
drop function app_private.friend_group_job_before_conversation();

CREATE OR REPLACE FUNCTION public.friend_group_before_pilot(action text, body jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare who uuid:=auth.uid(); entry app_private.friend_group_queue; item app_private.friend_group_matches;
  peer uuid; next_peer uuid;
begin
  if not app_private.active(who) then raise exception '가입 및 인증을 완료해 주세요.'; end if;
  if jsonb_typeof(body) is distinct from 'object' or length(body::text)>1800 then raise exception '그룹 조건을 확인해 주세요.'; end if;
  if action in ('chat_entered','first_activity_seen') then
    if exists(select 1 from app_private.friend_group_matches m where m.room=(body->>'id')::uuid and m.activation_v113)
      and public.can_read_group_chat((body->>'id')::uuid) and (action='chat_entered' or exists(
        select 1 from public.audit_logs l where l.entity=(body->>'id')::uuid and l.event='friend_group_first_activity_recommended')) then
      insert into public.audit_logs(actor,event,entity,created_at)
        values(who,'friend_group_'||action,(body->>'id')::uuid,app_private.clock()) on conflict do nothing;
      return 'true'::jsonb;
    end if;
    return 'false'::jsonb;
  end if;
  perform app_private.lock_state();
  perform app_private.limit_action(who,'friend_group_write',60);
  select * into entry from app_private.friend_group_queue where uid=who;
  if entry.match is not null then
    select * into item from app_private.friend_group_matches where id=entry.match;
    if item.state='PROPOSED' and (item.expires_at<=app_private.clock()
      or item.activation_v113 and entry.state='PROPOSED' and entry.respond_by<=app_private.clock()) then
      perform app_private.friend_match_ready(item.id);
      select * into entry from app_private.friend_group_queue where uid=who;
      select * into item from app_private.friend_group_matches where id=entry.match;
    end if;
  end if;
  case action
    when 'accept', 'decline' then
      if entry.state in ('PROPOSED','ACCEPTED') and item.state='PROPOSED' and item.id=(body->>'id')::uuid then
        if action='accept' then
          if item.activation_v113 and not app_private.friend_match_eligible(entry) then
            raise exception '공개 동의와 프로필 정보를 다시 확인해 주세요.';
          end if;
          if entry.state='PROPOSED' then
            update app_private.friend_group_queue set state='ACCEPTED' where uid=who;
            perform app_private.event(who,'friend_group_accepted',item.id);
          end if;
        else
          update app_private.friend_group_queue set state='IDLE',match=null where uid=who;
          perform app_private.event(who,'friend_group_declined',item.id);
        end if;
        perform app_private.friend_match_ready(item.id);
      end if;
    when 'review' then
      if entry.state='ACTIVE' and item.room=(body->>'id')::uuid then
        peer:=(body->>'peer')::uuid;
        if not app_private.friend_room_pair(who,peer,item.room) then raise exception '볼 수 없는 소개 카드예요.'; end if;
        if item.activation_v113 and not peer=any(entry.intro_seen) then
          select q.uid into next_peer from app_private.friend_group_queue q
            where q.match=item.id and q.state='ACTIVE' and not q.uid=any(entry.intro_seen)
              and app_private.friend_match_eligible(q) and app_private.friend_room_pair(who,q.uid,item.room) order by q.uid limit 1;
          if peer is distinct from next_peer or not app_private.friend_match_eligible(entry) then
            raise exception '현재 카드의 프로필을 확인해 주세요.';
          end if;
          if cardinality(entry.intro_seen)=0 then perform app_private.event(who,'friend_group_intro_started',item.room); end if;
        end if;
        update app_private.friend_group_queue set intro_seen=array_append(intro_seen,peer) where uid=who and not peer=any(intro_seen);
        if found and (item.activation_v113 and app_private.friend_intro_complete(who,item.room) or not item.activation_v113
          and not exists(select 1 from app_private.friend_group_queue q where q.match=entry.match and q.state='ACTIVE'
            and app_private.friend_room_pair(who,q.uid,item.room) and q.uid<>peer and not q.uid=any(entry.intro_seen))) then
          perform app_private.event(who,'friend_group_intro_complete',item.room);
        end if;
      end if;
    when 'privacy' then
      if jsonb_typeof(body->'shareBasics') is distinct from 'boolean' or jsonb_typeof(body->'sharePhoto') is distinct from 'boolean'
        or jsonb_typeof(body->'receive') is distinct from 'boolean' then raise exception '공개 설정을 확인해 주세요.'; end if;
      if (body->'shareBasics'='false'::jsonb or body->'sharePhoto'='false'::jsonb) and entry.disclosure_at is not null then
        if entry.state='ACTIVE' and item.activation_v113 then
          perform app_private.groups_action(who,'leave_group',jsonb_build_object('groupId',item.room));
          perform app_private.event(who,'friend_group_disclosure_withdrawn',item.room);
        elsif entry.state in ('WAITING','PROPOSED','ACCEPTED') then
          update app_private.friend_group_queue set state='IDLE',match=null where uid=who;
          if item.id is not null then perform app_private.friend_match_ready(item.id); end if;
        end if;
        update app_private.friend_group_queue set disclosure_at=null where uid=who;
      end if;
      update app_private.friend_group_queue set share_basics=(body->>'shareBasics')::boolean,
        share_photo=(body->>'sharePhoto')::boolean,receive=(body->>'receive')::boolean where uid=who;
      if item.room is not null then perform app_private.bump_friend_room(item.room); end if;
    else raise exception '그룹 요청을 확인해 주세요.';
  end case;
  return app_private.friend_group_status(who);
exception when invalid_text_representation or check_violation or not_null_violation then
  raise exception '나이, 이동 거리, 가능한 시간과 공개 설정을 확인해 주세요.';
end $function$;

alter function public.friend_group_before_pilot(text,jsonb) set schema app_private;
alter function app_private.friend_group_before_pilot(text,jsonb) rename to friend_group_actions;
revoke all on function app_private.friend_group_actions(text,jsonb) from public,anon,authenticated;

alter function app_private.friend_group_before_socialing(text,jsonb) rename to friend_group_room_action;
alter function app_private.friend_group_v130(text,jsonb) rename to friend_group_with_socialing_summary;

CREATE OR REPLACE FUNCTION app_private.friend_group_room_action(action text, body jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare who uuid:=auth.uid(); gid uuid; result jsonb;
begin
  if not app_private.active(who) then raise exception '가입 및 인증을 완료해 주세요.'; end if;
  if jsonb_typeof(body) is distinct from 'object' or length(body::text)>1800 then raise exception '그룹 조건을 확인해 주세요.'; end if;
  if action='activity_agreement' then return app_private.friend_engagement_agreement(who,(body->>'id')::uuid); end if;
  -- Polling only takes the shared lock while this user's group has a transition to process.
  if action='status' then
    select e.room into gid from app_private.friend_group_queue q join app_private.friend_group_matches m on m.id=q.match
      join app_private.friend_group_engagement e on e.room=m.room where q.uid=who and e.next_check_at<=app_private.friend_engagement_clock();
    if gid is not null then perform app_private.lock_state(); end if;
    if gid is null then return app_private.friend_engagement_status(who,false); end if;
    return app_private.friend_engagement_status(who,true);
  end if;
  if action in ('extend','agree_activity') then
    if jsonb_typeof(body->'agree') is distinct from 'boolean' then raise exception '참여 의사를 확인해 주세요.'; end if;
    perform app_private.lock_state();
    perform app_private.limit_action(who,'friend_engagement_write',40);
    if action='agree_activity' then
      result:=app_private.friend_engagement_agreement(who,(body->>'id')::uuid,(body->>'version')::int,(body->>'agree')::boolean);
      if result is null then raise exception '참여할 수 있는 활동에서 의사를 확인해 주세요.'; end if;
      return result;
    end if;
    perform app_private.friend_engagement_extend(who,(body->>'id')::uuid,(body->>'agree')::boolean);
    return app_private.friend_engagement_status(who,false);
  end if;
  if action in ('review','privacy','chat_entered','first_activity_seen') then
    perform app_private.lock_state();
    select m.room into gid from app_private.friend_group_queue q join app_private.friend_group_matches m on m.id=q.match
      join app_private.friend_group_engagement e on e.room=m.room where q.uid=who and e.next_check_at<=app_private.friend_engagement_clock();
    if gid is not null then perform app_private.friend_engagement_sync(gid); end if;
  end if;
  if action='accept' then
    perform app_private.lock_state();
    if not app_private.v12_allowed(who,'matching') then
      raise exception '현재 승인된 파일럿 참가자만 매칭에 참여할 수 있어요.';
    end if;
  end if;
  result:=app_private.friend_group_actions(action,body);
  if jsonb_typeof(result) is distinct from 'object' then return result; end if;
  return app_private.friend_engagement_status(who,false);
exception when invalid_text_representation or numeric_value_out_of_range then
  raise exception '그룹 조건을 확인해 주세요.';
end $function$;

CREATE OR REPLACE FUNCTION app_private.friend_group_with_socialing_summary(action text, body jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare who uuid:=auth.uid(); result jsonb; summary jsonb;
begin
  result:=app_private.friend_group_room_action(action,body);
  if action not in ('status','accept','decline','review','extend','privacy') or jsonb_typeof(result)<>'object' then return result; end if;
  select jsonb_build_object('activity',c.label,'minutes',c.minutes,'district',s.district,'composition',s.composition,'quorum',case when s.composition<>'1+1+1+1' then 4 else c.quorum end,
    'windows',(select jsonb_agg(jsonb_build_object('start',lower(w),'end',upper(w)) order by lower(w)) from unnest(s.windows) w),
    'budget',(select min(p.budget) from app_private.socialing_preferences p where p.unit=any(s.units)))
  into summary from app_private.friend_group_queue q join app_private.socialing_matches s on s.match=q.match
    join app_private.socialing_catalog() c on c.id=s.activity where q.uid=who;
  return result||jsonb_build_object('socialing',summary);
end $function$;

CREATE OR REPLACE FUNCTION public.friend_group(action text, body jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare who uuid:=auth.uid(); mid uuid; result jsonb;
begin
  if action in ('team_vote','team_accept','rematch') then
    if not app_private.active(who) or jsonb_typeof(body) is distinct from 'object' or length(body::text)>400
      then raise exception '매칭 제안을 확인해 주세요.'; end if;
    perform app_private.socialing_review(who,action,body);
    action:='status';
  end if;
  if action='accept' then
    perform app_private.lock_state();
    if exists(select 1 from app_private.friend_group_queue q
      join app_private.socialing_matches s on s.match=q.match and s.refined
      where (q.uid,q.match)=(who,(body->>'id')::uuid)) then
      raise exception '파트너와 합의한 뒤 팀으로 수락해 주세요.';
    end if;
  end if;
  result:=app_private.friend_group_with_socialing_summary(action,body);
  if action in ('status','accept','decline','review','extend','privacy') and result->'socialing'<>'null'::jsonb then
    select match into mid from app_private.friend_group_queue where uid=who;
    return jsonb_set(result,'{socialing,review}',coalesce(app_private.socialing_review_view(who,mid),'null'));
  end if;
  return result;
end $function$;

drop function app_private.friend_group_before_engagement(text,jsonb);

CREATE OR REPLACE FUNCTION app_private.friend_match_ready(mid uuid)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare context app_private.socialing_matches; offer app_private.friend_group_matches;
  roster uuid[]; accepted int; gid uuid; person uuid; t timestamptz:=app_private.clock();
begin
  select * into context from app_private.socialing_matches where match=mid;
  if not found then return; end if;
  select * into offer from app_private.friend_group_matches where id=mid and state='PROPOSED';
  if not found then return; end if;
  select array_agg(q.uid order by q.uid),count(*) filter(where q.state='ACCEPTED') into roster,accepted
    from app_private.friend_group_queue q where q.match=mid and app_private.friend_match_eligible(q);
  if cardinality(roster)=4 and t<offer.expires_at and not exists(
    select 1 from app_private.socialing_preferences a join app_private.socialing_preferences b on a.uid<b.uid
      where a.unit=any(context.units) and b.unit=any(context.units)
        and (not app_private.socialing_safe_pair(a.uid,b.uid)
          or a.unit<>b.unit and not app_private.socialing_pair_ok(a,b))
  ) then
    if context.refined then
      if (select count(*) from app_private.socialing_team_acceptances a where a.match=mid)<2 then return; end if;
      if context.funding_deadline is null and app_private.socialing_prepare_hold(context,roster,t) then
        foreach person in array roster loop
          perform app_private.notice(person,'두 팀이 모두 수락했어요','내 노쇼 방지금 조건을 확인해 주세요.','/my-group');
        end loop;
        return;
      elsif context.funding_deadline is not null and app_private.socialing_hold_count(mid)<4 then
        return;
      end if;
    elsif accepted<4 then
      return;
    end if;
    if not context.refined or context.funding_deadline is not null then
    insert into public.groups(name,description,status,created_at,activated_at)
      select c.label||' 소셜링','공통 활동과 실제 가능한 날짜가 맞는 친구들','ACTIVE',t,t
        from app_private.socialing_catalog() c where c.id=context.activity returning id into gid;
    insert into public.group_members(group_id,user_id,joined_at) select gid,uid,t from unnest(roster) u(uid);
    update app_private.friend_group_queue set state='ACTIVE',intro_seen='{}' where match=mid;
    update app_private.friend_group_matches set room=gid,state='ACTIVE' where id=mid;
    insert into app_private.friend_group_activities(id,room,system_template,title,venue,minutes,budget,cost_note,minimum,options)
      select case when context.refined then mid else gen_random_uuid() end,gid,'meet',c.label,context.district||' · 투표 후 공개 장소 선택',c.minutes,0,
        '장소 이용료는 장소를 고를 때 확인해 주세요.',
        case when context.composition<>'1+1+1+1' then 4 else c.quorum end,
        array(select lower(w) from unnest(context.windows) w order by lower(w) limit 3)
      from app_private.socialing_catalog() c where c.id=context.activity;
    foreach person in array roster loop
      perform app_private.notice(person,'소셜링 그룹이 열렸어요','친구 소개를 확인하고 첫 만남을 정해요.','/group/'||gid);
      perform app_private.event(person,'friend_group_active',gid);
    end loop;
    perform app_private.event(null,'socialing_group_active',gid);
    return;
    end if;
  end if;
  -- A declined or expired offer is closed as a whole. Members can explicitly start a new search.
  update app_private.friend_group_matches set state='CLOSED',expires_at=t where id=mid;
  for person in update app_private.friend_group_queue set state='IDLE',match=null where match=mid returning uid loop
    perform app_private.notice(person,'소셜링 제안이 종료됐어요','홈에서 새로운 소셜링을 시작할 수 있어요.','/socialing');
  end loop;
  if context.refined then
    update app_private.socialing_units set state='CANCELLED' where id=any(context.units) and state='MATCHED';
  end if;
  perform app_private.event(null,'socialing_match_closed',mid);
end $function$;

drop function app_private.friend_match_batch();
drop function app_private.friend_match_ready_before_socialing(uuid);
drop function app_private.friend_match_ready_legacy(uuid);
drop function app_private.friend_match_ready_legacy_before_pilot(uuid);
drop function app_private.friend_match_common(uuid[]);
