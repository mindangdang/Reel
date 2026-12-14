-- A V14 match opens after consent. Previous matches retain their existing obligations.
alter table app_private.socialing_matches add column experience_flow boolean not null default false;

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
      if context.funding_deadline is not null and app_private.socialing_hold_count(mid)<4 then
        return;
      end if;
    elsif accepted<4 then
      return;
    end if;
    update app_private.socialing_matches
      set experience_flow=(context.funding_deadline is null) where match=mid;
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
      from app_private.socialing_catalog() c where c.id=context.activity and context.funding_deadline is not null;
    foreach person in array roster loop
      perform app_private.notice(person,'소셜링 그룹이 열렸어요','그룹 채팅에서 이야기하고 첫 활동을 골라 보세요.','/group/'||gid);
      perform app_private.event(person,'friend_group_active',gid);
    end loop;
    perform app_private.event(null,'socialing_group_active',gid);
    return;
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

create or replace function app_private.friend_intro_complete(who uuid,gid uuid) returns boolean
language sql stable set search_path='' as $$
  select exists(select 1 from app_private.socialing_matches s
    join app_private.friend_group_matches m on m.id=s.match
    where m.room=gid and s.experience_flow and app_private.member(who,gid))
    or not exists(select 1 from app_private.friend_group_matches m where m.room=gid and m.activation_v113)
    or exists(select 1 from app_private.friend_group_queue q join app_private.friend_group_matches m on m.id=q.match
      where q.uid=who and q.state='ACTIVE' and m.room=gid and app_private.friend_match_eligible(q)
      and not exists(select 1 from app_private.friend_group_queue peer where peer.match=m.id and peer.state='ACTIVE'
        and not peer.uid=any(q.intro_seen) and app_private.friend_match_eligible(peer)
        and app_private.friend_room_pair(who,peer.uid,gid)))
    or (not app_private.friend_engagement_open(gid) and exists(select 1 from app_private.friend_group_activities a
      where a.room=gid and a.chosen is not null and app_private.friend_expired_appointment_member(who,a.id,gid)))
$$;

create or replace function public.friend_commitment(action text,body jsonb default '{}') returns jsonb
language plpgsql security definer set search_path='' as $$
declare mid uuid;
begin
  if action in ('status','deposit','withdraw','cancel','challenge','checkin','dispute','review') then
    mid:=(body->>'id')::uuid;
    if exists(select 1 from app_private.socialing_matches s join app_private.v7_proposals p on p.id=s.match
      where s.match=mid and s.refined and s.funding_deadline is not null) then
      if not exists(select 1 from app_private.friend_group_activities a where a.id=mid and a.chosen is not null) then return null; end if;
      if action='deposit' then raise exception '매칭에서 이미 예치한 노쇼 방지금을 사용해요.'; end if;
      if action='status' then
        return app_private.friend_commitment_v130(action,body)||jsonb_build_object('canDeposit',false,'prepaid',true);
      end if;
    end if;
  end if;
  return app_private.friend_commitment_v130(action,body);
end $$;

create or replace function app_private.socialing_finalize_agreement() returns trigger
language plpgsql set search_path='' as $$
declare p app_private.v7_proposals; a app_private.friend_group_activities; deadline timestamptz;
  person uuid; roster uuid[]; t timestamptz:=app_private.clock();
begin
  if not exists(select 1 from app_private.socialing_matches where match=new.activity and refined and funding_deadline is not null) then return new; end if;
  select * into p from app_private.v7_proposals where (id,version,status)=(new.activity,new.version,'CONSENT_PENDING');
  select * into a from app_private.friend_group_activities where id=p.id;
  if a.id is null or p.expires_at<=t then return new; end if;
  select e.deadline into deadline from app_private.friend_group_engagement e
    where e.room=a.room and e.state in ('TRIAL','EXTENDED','ACTIVITY_AGREED');
  if deadline is null or app_private.friend_agreement_count(p.id,p.version,a.room,deadline)<4 then return new; end if;
  roster:=app_private.v7_members(p.id,true);
  if cardinality(roster)<>4 or app_private.socialing_hold_count(p.id)<>4
    or exists(select 1 from unnest(roster) v(uid) where not app_private.friend_commitment_available(v.uid,p))
    or exists(select 1 from unnest(roster) x cross join unnest(roster) y where x<y and not app_private.socialing_safe_pair(x,y))
  then
    perform app_private.friend_commitment_cancel(p.id);
    return new;
  end if;
  update app_private.v7_participants set status='JOINED',consent_version=p.version where proposal_id=p.id and user_id=any(roster);
  update app_private.v7_proposals set status='CONFIRMED' where id=p.id;
  update app_private.friend_group_activities set state='CONFIRMED' where id=a.id;
  foreach person in array roster loop
    update app_private.friend_group_ballots set confirmed=true where (activity,uid)=(a.id,person);
    perform app_private.friend_points_record(person,'confirmed','confirmed:'||a.id,a.id,a.room);
  end loop;
  perform app_private.event(null,'friend_group_activity_confirmed',a.id);
  return new;
end $$;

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
    'experienceFlow',s.experience_flow,'match',s.match,
    'windows',(select jsonb_agg(jsonb_build_object('start',lower(w),'end',upper(w)) order by lower(w)) from unnest(s.windows) w),
    'budget',(select min(p.budget) from app_private.socialing_preferences p where p.unit=any(s.units)))
  into summary from app_private.friend_group_queue q join app_private.socialing_matches s on s.match=q.match
    join app_private.socialing_catalog() c on c.id=s.activity where q.uid=who;
  return result||jsonb_build_object('socialing',summary);
end $function$;
