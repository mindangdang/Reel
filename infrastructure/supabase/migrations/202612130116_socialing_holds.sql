-- The match ID is also the first appointment ID for refined 2:2 matches.
-- The pre-appointment row keeps the existing hold and refund ledger address stable.
alter table app_private.socialing_matches add column funding_deadline timestamptz;

create or replace function app_private.friend_engagement_activity_changed() returns trigger
language plpgsql set search_path='' as $$
declare gid uuid;
begin
  if tg_table_name='v7_participants' then
    select a.room into gid from app_private.friend_group_activities a where a.id=new.proposal_id;
  else
    select a.room into gid from app_private.friend_group_activities a where a.id=new.friend_activity;
    if old.version=new.version and
      (new.activity,new.venue,new.starts_at,new.ends_at,new.budget) is distinct from
      (old.activity,old.venue,old.starts_at,old.ends_at,old.budget)
      and exists(select 1 from app_private.friend_group_engagement e where e.room=gid)
      and not (old.status='PROPOSED' and new.status='CONSENT_PENDING' and exists(
        select 1 from app_private.socialing_matches s where s.match=new.id and s.refined))
    then raise exception '활동 조건을 변경할 때 활동 버전을 갱신해 주세요.'; end if;
  end if;
  if gid is not null then perform app_private.friend_engagement_sync(gid); end if;
  return new;
end $$;

create function app_private.socialing_hold_count(mid uuid) returns int
language sql stable set search_path='' as $$
  select count(*)::int from app_private.v7_mock_deposits d
    join app_private.v7_proposals p on (p.id,p.version)=(d.proposal_id,d.version)
    where d.proposal_id=mid and d.amount=p.deposit_amount and d.refunded_at is null
$$;

create function app_private.socialing_hold_status(who uuid,mid uuid) returns jsonb
language sql stable set search_path='' as $$
  select jsonb_build_object('amount',5000,'deadline',s.funding_deadline,'mock',app_private.mock(),
    'state',m.state,'funded',app_private.socialing_hold_count(mid),
    'mine',case when d.refunded_at is not null then 'REFUNDED' when d.held_at is not null then 'HELD' else 'UNPAID' end)
  from app_private.socialing_matches s join app_private.friend_group_matches m on m.id=s.match
  join app_private.friend_group_offers f on (f.match,f.uid)=(s.match,who)
  left join app_private.v7_proposals p on p.id=s.match
  left join app_private.v7_mock_deposits d on (d.proposal_id,d.version,d.user_id)=(p.id,p.version,who)
  where s.match=mid and s.refined and s.funding_deadline is not null
$$;

create function app_private.socialing_prepare_hold(s app_private.socialing_matches,roster uuid[],t timestamptz) returns boolean
language plpgsql set search_path='' as $$
declare first_slot timestamptz; deadline timestamptz; venue_id text;
begin
  select min(lower(w)) into first_slot from unnest(s.windows) w
    where lower(w)>t+interval '2 hours';
  select id into venue_id from app_private.v7_venues where enabled and area=s.district order by id limit 1;
  if first_slot is null or venue_id is null then return false; end if;
  deadline:=least(t+interval '24 hours',first_slot-interval '2 hours');
  update app_private.socialing_matches set funding_deadline=deadline where match=s.match;
  update app_private.friend_group_matches set expires_at=deadline where id=s.match;
  if app_private.mock() then
    insert into app_private.v7_proposals(id,host,activity,purpose,venue,starts_at,ends_at,budget,deposit_amount,
      min_people,max_people,open,request_id,status,created_at,expires_at,friend_activity)
    values(s.match,roster[1],'meet','friend',venue_id,first_slot,first_slot+interval '1 hour',0,5000,
      4,4,false,gen_random_uuid(),'PROPOSED',t,deadline,s.match);
    insert into app_private.v7_participants(proposal_id,user_id,status)
      select s.match,uid,'INVITED' from unnest(roster) v(uid);
  end if;
  return true;
end $$;

create function app_private.socialing_close_hold() returns trigger
language plpgsql set search_path='' as $$
begin
  if old.state='PROPOSED' or exists(select 1 from app_private.v7_proposals
    where id=new.id and status in ('PROPOSED','CONSENT_PENDING')) then
    update app_private.v7_proposals set status='CANCELLED' where id=new.id and status='PROPOSED';
    perform app_private.friend_commitment_cancel(new.id);
  end if;
  return new;
end $$;
create trigger socialing_close_hold after update of state on app_private.friend_group_matches
for each row when (old.state is distinct from new.state and new.state='CLOSED') execute function app_private.socialing_close_hold();

create or replace function app_private.friend_match_ready(mid uuid) returns void
language plpgsql set search_path='' as $$
declare context app_private.socialing_matches; offer app_private.friend_group_matches;
  roster uuid[]; accepted int; gid uuid; person uuid; t timestamptz:=app_private.clock();
begin
  select * into context from app_private.socialing_matches where match=mid;
  if not found then perform app_private.friend_match_ready_before_socialing(mid); return; end if;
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
end $$;

create function public.socialing_hold(action text,body jsonb default '{}') returns jsonb
language plpgsql security definer set search_path='' as $$
declare who uuid:=auth.uid(); mid uuid; s app_private.socialing_matches; m app_private.friend_group_matches;
  result jsonb; t timestamptz:=app_private.clock();
begin
  if not app_private.active(who) or jsonb_typeof(body) is distinct from 'object' or length(body::text)>400
    or action is null or action not in ('status','hold') then raise exception '노쇼 방지금 상태를 확인해 주세요.'; end if;
  mid:=(body->>'id')::uuid;
  if action='hold' then perform app_private.lock_state(); end if;
  result:=app_private.socialing_hold_status(who,mid);
  if result is null or action='status' then return result; end if;
  perform app_private.limit_action(who,'socialing_hold',12);
  if not app_private.mock() then raise exception '현재 노쇼 방지금 결제를 이용할 수 없어요.'; end if;
  if body->'amount' is distinct from '5000'::jsonb or body->'agreed' is distinct from 'true'::jsonb then
    raise exception '5,000원 모의 예치와 반환 조건에 동의해 주세요.';
  end if;
  select * into s from app_private.socialing_matches where match=mid;
  select * into m from app_private.friend_group_matches where id=mid;
  if m.state<>'PROPOSED' then return result; end if;
  perform app_private.friend_match_ready(mid);
  if (select state from app_private.friend_group_matches where id=mid)<>'PROPOSED' then
    return app_private.socialing_hold_status(who,mid);
  end if;
  if t>=s.funding_deadline or not exists(select 1 from app_private.v7_proposals p
    join app_private.v7_participants v on v.proposal_id=p.id
    where p.id=mid and p.status='PROPOSED' and v.user_id=who)
    or not exists(select 1 from app_private.friend_group_queue where (match,uid,state)=(mid,who,'ACCEPTED')) then
    raise exception '현재 매칭과 입금 마감을 확인해 주세요.';
  end if;
  insert into app_private.v7_mock_deposits(proposal_id,user_id,version,amount,held_at)
    select mid,who,p.version,p.deposit_amount,t from app_private.v7_proposals p where p.id=mid
    on conflict do nothing;
  if found then perform app_private.event(who,'socialing_mock_hold',mid); end if;
  perform app_private.friend_match_ready(mid);
  return app_private.socialing_hold_status(who,mid);
end $$;

create function app_private.socialing_offer_peers(who uuid,mid uuid default null) returns setof uuid
language sql stable set search_path='' as $$
  select peer.uid from app_private.friend_group_queue own
  join app_private.socialing_matches s on s.match=own.match and s.refined
  join app_private.friend_group_matches m on m.id=s.match and m.state='PROPOSED' and m.expires_at>app_private.clock()
  join app_private.socialing_units u on u.id=any(s.units) and who not in (u.owner,u.partner)
  join app_private.friend_group_queue peer on peer.match=s.match and peer.uid in (u.owner,u.partner)
  where own.uid=who and (mid is null or m.id=mid) and own.state in ('PROPOSED','ACCEPTED')
    and peer.state in ('PROPOSED','ACCEPTED') and peer.share_basics
    and app_private.friend_match_eligible(own) and app_private.friend_match_eligible(peer)
    and app_private.socialing_safe_pair(who,peer.uid)
$$;

create or replace function public.can_read_friend_group_photo(object_name text) returns boolean
language sql stable security definer set search_path='' as $$
  select exists(select 1 from app_private.friend_group_queue q
    join public.profiles p on p.user_id=q.uid and p.photo_path=object_name
    join app_private.friend_group_matches m on m.id=q.match
    where q.state='ACTIVE' and q.share_photo and app_private.friend_room_pair(auth.uid(),q.uid,m.room)
      and (not m.activation_v113 or exists(select 1 from app_private.friend_group_queue own
        where own.uid=auth.uid() and own.match=m.id and own.state='ACTIVE' and app_private.friend_match_eligible(own)
          and app_private.friend_match_eligible(q))))
    or exists(select 1 from app_private.socialing_offer_peers(auth.uid()) as peer(person)
      join public.profiles p on p.user_id=peer.person and p.photo_path=object_name
      join app_private.friend_group_queue q on q.uid=peer.person and q.share_photo)
$$;

alter function app_private.socialing_review_view(uuid,uuid) rename to socialing_review_view_without_hold;
create function app_private.socialing_review_view(who uuid,mid uuid) returns jsonb
language sql stable set search_path='' as $$
  select app_private.socialing_review_view_without_hold(who,mid)||jsonb_build_object('match',mid,
    'deposit',app_private.socialing_hold_status(who,mid),
    'profiles',coalesce((select jsonb_agg(jsonb_build_object('id',p.user_id,'name',p.nickname,
      'photo',case when q.share_photo then p.photo_path end,'age',app_private.age(p.user_id),'gender',nullif(p.gender,'미공개'),
      'region',substring(p.region from '^[가-힣]{1,12}[구동읍면시군]$'),'intent',x.relationship_intent) order by p.user_id)
      from app_private.socialing_offer_peers(who,mid) as peer(person)
      join public.profiles p on p.user_id=peer.person
      join app_private.friend_group_queue q on q.uid=peer.person
      join app_private.socialing_matches s on s.match=mid
      join app_private.socialing_preferences x on x.uid=peer.person and x.unit=any(s.units)),'[]'),
    'opponents',coalesce((select jsonb_agg(q.uid order by q.uid)
      from app_private.socialing_matches s join app_private.socialing_units u on u.id=any(s.units)
      join app_private.friend_group_queue q on q.uid in (u.owner,u.partner) and q.match=s.match
      where s.match=mid and who not in (u.owner,u.partner)),'[]'))
$$;

-- Prevent the synthetic placeholder from being read or changed as an appointment.
alter function public.friend_commitment(text,jsonb) set schema app_private;
alter function app_private.friend_commitment(text,jsonb) rename to friend_commitment_v130;
create function public.friend_commitment(action text,body jsonb default '{}') returns jsonb
language plpgsql security definer set search_path='' as $$
declare mid uuid;
begin
  if action in ('status','deposit','withdraw','cancel','challenge','checkin','dispute','review') then
    mid:=(body->>'id')::uuid;
    if exists(select 1 from app_private.socialing_matches s join app_private.v7_proposals p on p.id=s.match
      where s.match=mid and s.refined) then
      if not exists(select 1 from app_private.friend_group_activities a where a.id=mid and a.chosen is not null) then return null; end if;
      if action='deposit' then raise exception '매칭에서 이미 예치한 노쇼 방지금을 사용해요.'; end if;
      if action='status' then
        return app_private.friend_commitment_v130(action,body)||jsonb_build_object('canDeposit',false,'prepaid',true);
      end if;
    end if;
  end if;
  return app_private.friend_commitment_v130(action,body);
end $$;

revoke all on function app_private.socialing_hold_count(uuid),app_private.socialing_hold_status(uuid,uuid),
  app_private.socialing_prepare_hold(app_private.socialing_matches,uuid[],timestamptz),app_private.socialing_close_hold(),
  app_private.socialing_offer_peers(uuid,uuid),
  app_private.socialing_review_view(uuid,uuid),app_private.socialing_review_view_without_hold(uuid,uuid),
  app_private.friend_commitment_v130(text,jsonb),public.socialing_hold(text,jsonb),public.friend_commitment(text,jsonb)
  from public,anon,authenticated;
grant execute on function public.socialing_hold(text,jsonb),public.friend_commitment(text,jsonb) to authenticated;

alter function app_private.friend_commitment_open(uuid,app_private.friend_group_activities,int,text,uuid[],int)
  rename to friend_commitment_open_v130;
create function app_private.friend_commitment_open(who uuid,a app_private.friend_group_activities,selected int,
  venue_id text,roster uuid[],required_minimum int) returns void
language plpgsql set search_path='' as $$
declare s app_private.socialing_matches; p app_private.v7_proposals; t timestamptz:=app_private.clock();
  appointment_start timestamptz:=a.options[selected]; appointment_end timestamptz;
begin
  perform app_private.lock_state();
  select context.* into s from app_private.socialing_matches context
    join app_private.friend_group_matches m on m.id=context.match and m.room=a.room
    join app_private.friend_group_engagement e on e.room=m.room and e.state in ('TRIAL','EXTENDED','ACTIVITY_AGREED')
    where context.refined and a.peer is null;
  if not found then
    perform app_private.friend_commitment_open_v130(who,a,selected,venue_id,roster,required_minimum);
    return;
  end if;
  if a.id<>s.match and exists(select 1 from app_private.v7_proposals where id=s.match and status='CONFIRMED') then
    perform app_private.friend_commitment_open_v130(who,a,selected,venue_id,roster,required_minimum);
    return;
  elsif a.id<>s.match then raise exception '먼저 노쇼 방지금이 연결된 첫 활동을 확정해 주세요.'; end if;
  select * into p from app_private.v7_proposals where id=a.id;
  if p.status in ('CONSENT_PENDING','CONFIRMED') and p.host=who and p.venue=venue_id
    and p.starts_at=appointment_start then return; end if;
  appointment_end:=appointment_start+make_interval(mins=>a.minutes);
  if not app_private.mock() or p.status is distinct from 'PROPOSED' or a.state<>'VOTING'
    or cardinality(roster)<>4 or required_minimum<>4 or not who=any(roster)
    or not roster @> app_private.v7_members(a.id,true) or app_private.socialing_hold_count(a.id)<>4
    or s.latest_agreement<=t or appointment_start is null or appointment_start<t+interval '15 minutes'
    or not s.windows @> tstzrange(appointment_start,appointment_end,'[)')
    or not exists(select 1 from app_private.v7_venues v where v.enabled and v.id=venue_id and v.area=s.district)
    or exists(select 1 from unnest(roster) v(uid) where not app_private.friend_activity_visible(a,v.uid)
      or not app_private.friend_intro_complete(v.uid,a.room)
      or not exists(select 1 from app_private.friend_group_ballots b where (b.activity,b.uid)=(a.id,v.uid) and selected=any(b.choices)))
    or exists(select 1 from unnest(roster) x cross join unnest(roster) y where x<y and not app_private.socialing_safe_pair(x,y))
  then raise exception '네 명의 예치, 공통 가능 시간과 장소를 확인해 주세요.'; end if;
  p.starts_at:=appointment_start;
  p.ends_at:=appointment_end;
  if exists(select 1 from unnest(roster) v(uid) where not app_private.friend_commitment_available(v.uid,p))
    then raise exception '이미 확정한 일정과 겹치는 사람이 있어요.'; end if;
  update app_private.v7_proposals set host=who,venue=venue_id,starts_at=p.starts_at,ends_at=p.ends_at,
    budget=a.budget,status='CONSENT_PENDING',
    expires_at=least(s.latest_agreement,p.starts_at-interval '5 minutes',t+interval '72 hours')
    where id=a.id;
  update app_private.friend_group_activities set chosen=selected where id=a.id;
  perform app_private.friend_engagement_notice(a.room,'첫 활동의 시간과 장소를 골랐어요',
    '네 명이 최신 약속에 동의하면 확정돼요. 이미 예치한 노쇼 방지금을 사용해요.','/my-group?activity='||a.id);
  perform app_private.event(who,'friend_group_commitment_opened',a.id);
end $$;

create function app_private.socialing_finalize_agreement() returns trigger
language plpgsql set search_path='' as $$
declare p app_private.v7_proposals; a app_private.friend_group_activities; deadline timestamptz;
  person uuid; roster uuid[]; t timestamptz:=app_private.clock();
begin
  if not exists(select 1 from app_private.socialing_matches where match=new.activity and refined) then return new; end if;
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
create trigger socialing_finalize_agreement after insert on app_private.friend_engagement_agreements
  for each row execute function app_private.socialing_finalize_agreement();

revoke all on function app_private.friend_commitment_open(uuid,app_private.friend_group_activities,int,text,uuid[],int),
  app_private.friend_commitment_open_v130(uuid,app_private.friend_group_activities,int,text,uuid[],int),
  app_private.socialing_finalize_agreement() from public,anon,authenticated;
