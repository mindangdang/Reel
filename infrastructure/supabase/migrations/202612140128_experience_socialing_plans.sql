-- Only operator-reviewed public places and prices participate in recommendations.
create table app_private.socialing_venue_hours (
  venue text references app_private.v7_venues,
  activity text,
  weekday int check(weekday between 1 and 7),
  opens time not null,
  closes time not null check(closes>opens),
  per_person int not null check(per_person between 0 and 200000),
  booking_required boolean not null,
  beginner_friendly boolean not null,
  verified_until timestamptz not null,
  fixture boolean not null,
  primary key(venue,activity,weekday,opens)
);
alter table app_private.socialing_venue_hours enable row level security;
revoke all on app_private.socialing_venue_hours from public,anon,authenticated;

create table app_private.socialing_followup_availability (
  match uuid references app_private.socialing_matches on delete cascade,
  uid uuid references public.profiles on delete cascade,
  windows tstzmultirange not null,
  preferred_activity text,
  primary key(match,uid)
);
alter table app_private.socialing_followup_availability enable row level security;
revoke all on app_private.socialing_followup_availability from public,anon,authenticated;

alter table app_private.friend_group_activities add column experience_match uuid references app_private.socialing_matches on delete set null;
create index friend_group_activities_experience on app_private.friend_group_activities(experience_match)
  where experience_match is not null;

create function app_private.socialing_plan_activity(raw text) returns text
language sql immutable set search_path='' as $$
  select case raw
    when 'boardgame' then 'board-games' when 'doubles' then 'badminton' when 'escape' then 'escape-room'
    when 'food' then 'food-tour' when 'exhibit' then 'exhibition' when 'cafe' then 'coffee'
    when 'career' then 'networking' when 'social' then 'meet' else raw end
$$;

insert into app_private.intent_activities(id,label,category,tags)
select 'bowling','볼링',category,array['training','indoors'] from app_private.intent_activities where id='badminton'
on conflict do nothing;

create function app_private.socialing_plan_candidates(mid uuid, aid uuid, followup boolean, recheck boolean default false)
returns table(activity text, venue text, starts timestamptz, ends_at timestamptz, label text, place text, address text,
  minutes int, normal_price int, final_price int, booking boolean, fixture boolean,
  benefit uuid, benefit_title text, benefit_terms text, benefit_expires timestamptz, benefit_minimum int, rank bigint)
language sql stable set search_path='' as $$
  with context as materialized (
    select s.*,(select min(p.budget) from app_private.socialing_preferences p where p.unit=any(s.units)) budget
    from app_private.socialing_matches s where s.match=mid
  ), roster as materialized (
    select p.uid, q.km, l.point from context s join app_private.socialing_preferences p on p.unit=any(s.units)
    join app_private.friend_group_queue q on q.uid=p.uid and q.match=mid and q.state in ('PROPOSED','ACCEPTED','ACTIVE')
    join public.user_locations l on l.user_id=p.uid
    where app_private.friend_match_eligible(q)
  ), followup_slots as (
    select count(*) coverage,range_intersect_agg(f.windows) windows
    from app_private.socialing_followup_availability f join roster r using(uid) where f.match=mid
  ), next_preferences as (
    select f.preferred_activity,count(*) votes
    from app_private.socialing_followup_availability f join roster r using(uid)
    where followup and f.match=mid and f.preferred_activity is not null group by f.preferred_activity
  ), previous_activity as (
    select p.activity from app_private.friend_group_activities a join app_private.v7_proposals p on p.id=a.id
    where followup and a.experience_match=mid and p.status='CONFIRMED' and p.verified_at is not null
      and p.ends_at<=app_private.clock() order by p.ends_at desc,p.id limit 1
  ), interests as (
    select i.interest_id,count(*) votes from roster r join public.user_interests i on i.user_id=r.uid
    group by i.interest_id
  ), distances as (
    select v.id,v.label,v.address,max(d.meters) farthest,avg(d.meters) average
    from context s join app_private.v7_venues v on v.enabled and v.area=s.district
    cross join roster r cross join lateral (select extensions.st_distance(r.point,v.point) meters) d
    group by v.id having count(*)=4 and bool_and(d.meters<=r.km*1000)
      and not exists(select 1 from roster a join roster b on a.uid<b.uid where not app_private.socialing_safe_pair(a.uid,b.uid))
  ), open_slots as (
    select h.*,d.label place,d.address,d.farthest,d.average,c.label,c.minutes,
      slot.starts,slot.starts+make_interval(mins=>c.minutes) ends_at,s.budget,s.activity original,
      coalesce(i.votes,0) interest_votes,coalesce(n.votes,0) next_votes,coalesce(old.activity=enabled.id,false) previous
    from context s
    join distances d on true
    join app_private.socialing_venue_hours h on h.venue=d.id and h.fixture=app_private.mock()
    join app_private.socialing_catalog() c on c.id=h.activity and c.quorum<=4
    join app_private.intent_activities enabled on enabled.id=app_private.socialing_plan_activity(h.activity) and enabled.active
    left join interests i on i.interest_id=case h.activity when 'boardgame' then 'game' when 'cafe' then 'coffee'
      when 'running' then 'run' when 'exhibit' then 'show' when 'study' then 'book' else h.activity end
    left join next_preferences n on n.preferred_activity=h.activity
    left join previous_activity old on true
    cross join followup_slots f
    cross join lateral unnest(case
      when recheck and f.coverage=4 then s.windows+f.windows
      when followup and f.coverage=4 then f.windows
      when followup then '{}'::tstzmultirange
      else s.windows end) w
    cross join lateral generate_series(
      lower(w),
      upper(w)-make_interval(mins=>c.minutes), interval '30 minutes') slot(starts)
    where slot.starts>=app_private.clock()+case when recheck then interval '0' else interval '2 hours' end
      and h.verified_until>=slot.starts+make_interval(mins=>c.minutes)
      and extract(isodow from slot.starts at time zone 'Asia/Seoul')=h.weekday
      and (slot.starts at time zone 'Asia/Seoul')::time>=h.opens
      and ((slot.starts+make_interval(mins=>c.minutes)) at time zone 'Asia/Seoul')
        <=(slot.starts at time zone 'Asia/Seoul')::date+h.closes
      and not exists (select 1 from roster r where
        app_private.v7_conflict(r.uid,slot.starts,slot.starts+make_interval(mins=>c.minutes),aid)
        or exists(select 1 from app_private.experience_members m
          join app_private.experience_sessions e on e.cohort=m.cohort
          where m.uid=r.uid and m.state='CONFIRMED' and e.starts_at<slot.starts+make_interval(mins=>c.minutes)
            and e.ends_at>slot.starts))
  ), best as (
    select distinct on (o.activity,o.venue,o.starts) o.*, b.id bid,b.title,b.terms,b.expires_at,b.minimum,
      coalesce(b.final_price,o.per_person) final
    from open_slots o left join lateral (
      select b.* from app_private.socialing_benefits b
      where b.venue=o.venue and b.activity=o.activity and b.normal_price=o.per_person
        and b.maximum=4 and b.applies @> tstzrange(o.starts,o.ends_at,'[)')
        and app_private.socialing_benefit_active(b)
        and (select count(*) from app_private.socialing_benefit_claims claim
          left join app_private.v7_proposals p on (p.id,p.version)=(claim.proposal,claim.version)
          where claim.benefit=b.id and (claim.used_at is not null or p.status='CONFIRMED')
            and (aid is null or claim.proposal is distinct from aid))<b.capacity
      order by b.final_price,b.id limit 1
    ) b on true
    where coalesce(b.final_price,o.per_person)<=o.budget
    order by o.activity,o.venue,o.starts,coalesce(b.final_price,o.per_person),o.opens
  )
  select b.activity,b.venue,b.starts,b.ends_at,b.label,b.place,b.address,b.minutes,b.per_person,b.final,
    b.booking_required,b.fixture,b.bid,b.title,b.terms,b.expires_at,b.minimum,
    row_number() over(order by b.next_votes desc,b.previous desc,(b.activity=b.original) desc,b.interest_votes desc,b.beginner_friendly desc,
      b.farthest+b.average,b.bid is null,b.final,b.starts,b.activity,b.venue)
  from best b
  where not followup or not exists(select 1 from app_private.friend_group_activities a
    join app_private.v7_proposals p on p.id=a.id
    where a.experience_match=mid and p.status='CONFIRMED' and p.ends_at>=b.starts)
$$;

create function app_private.socialing_plan_ready(p app_private.v7_proposals, gid uuid) returns boolean
language sql stable set search_path='' as $$
  select exists(select 1 from app_private.friend_group_engagement e
    where e.room=gid and e.state in ('TRIAL','EXTENDED','ACTIVITY_AGREED','ESTABLISHED')
      and app_private.friend_agreement_count(p.id,p.version,gid,
        case when e.state='ESTABLISHED' then p.expires_at else e.deadline end)=4)
    and exists(select 1 from app_private.friend_group_activities a
      cross join lateral app_private.socialing_plan_candidates(a.experience_match,p.id,false,true) c
      where a.id=p.id and (app_private.socialing_plan_activity(c.activity),c.venue,c.starts,c.ends_at,c.final_price)
        =(p.activity,p.venue,p.starts_at,p.ends_at,p.budget))
    and not exists(select 1 from app_private.v7_participants a join app_private.v7_participants b
      on a.proposal_id=b.proposal_id and a.user_id<b.user_id
      where a.proposal_id=p.id and not app_private.socialing_safe_pair(a.user_id,b.user_id))
$$;

-- The activity is always constructed from a checked option, with a server-owned revision.
create function app_private.socialing_select_plan(who uuid, s app_private.socialing_matches, gid uuid, body jsonb)
returns uuid language plpgsql set search_path='' as $$
declare t timestamptz:=app_private.clock(); e app_private.friend_group_engagement; selected record; p app_private.v7_proposals;
  aid uuid; followup boolean; roster uuid[];
begin
  perform app_private.lock_state();
  if not app_private.friend_room(who,gid) then raise exception '활동을 정할 수 있는 그룹인지 확인해 주세요.'; end if;
  perform app_private.limit_action(who,'socialing_select_plan',20);
  perform app_private.friend_engagement_sync(gid);
  select * into e from app_private.friend_group_engagement where room=gid;
  followup:=e.state='ESTABLISHED';
  if not coalesce(e.state in ('TRIAL','EXTENDED','ACTIVITY_AGREED','ESTABLISHED'),false) then
    raise exception '활동을 정할 수 있는 그룹인지 확인해 주세요.';
  end if;
  if followup and not exists(select 1 from app_private.v7_participants m
    join app_private.v7_proposals recent on recent.id=m.proposal_id
    join app_private.friend_group_activities a on a.id=recent.friend_activity
    where a.room=gid and m.user_id=who and app_private.v7_verified_attendee(recent.id,who) and recent.ends_at<=t) then
    raise exception '이 그룹의 공동 활동에 참석한 뒤 다음 활동을 골라 주세요.';
  end if;
  select v.* into p from app_private.friend_group_activities a join app_private.v7_proposals v on v.id=a.id
    where a.experience_match=s.match and v.status='CONSENT_PENDING' order by a.created_at desc limit 1;
  if p.id is not null and p.expires_at<=t then
    perform app_private.friend_commitment_cancel(p.id);
    p:=null;
  end if;
  if not followup and exists(select 1 from app_private.friend_group_activities a join app_private.v7_proposals v on v.id=a.id
    where a.experience_match=s.match and v.status='CONFIRMED') then
    raise exception '이미 첫 활동이 확정됐어요.';
  end if;
  aid:=coalesce(p.id,gen_random_uuid());
  if p.id is not null and (body->>'version')::int is distinct from p.version then
    raise exception '최신 약속을 다시 열어 주세요.';
  end if;
  select * into selected from app_private.socialing_plan_candidates(s.match,aid,followup) c
    where (c.activity,c.venue,c.starts)=(body->>'activity',body->>'venue',(body->>'startsAt')::timestamptz);
  if not found then raise exception '현재 가능한 활동, 시간과 장소를 다시 골라 주세요.'; end if;
  if (p.activity,p.venue,p.starts_at,p.ends_at,p.budget) =
    (app_private.socialing_plan_activity(selected.activity),selected.venue,selected.starts,selected.ends_at,selected.final_price) then return p.id; end if;
  if exists(select 1 from app_private.v7_mock_deposits d where (d.proposal_id,d.version)=(p.id,p.version) and d.refunded_at is null)
    or exists(select 1 from app_private.v12_payments d where (d.proposal,d.version)=(p.id,p.version)
      and d.state not in ('PAYMENT_FAILED','REFUNDED','CANCELLED')) then
    raise exception '예치금 반환을 위해 현재 약속을 취소한 뒤 새 조건을 골라 주세요.';
  end if;
  roster:=array(select app_private.friend_engagement_roster(gid));
  if cardinality(roster)<>4 then raise exception '참여할 수 있는 네 명의 그룹원이 필요해요.'; end if;
  if p.id is null then
    insert into app_private.friend_group_activities(id,room,proposer,title,venue,budget,minutes,minimum,options,chosen,cost_note,experience_match)
      values(aid,gid,who,selected.label,selected.place,selected.final_price,selected.minutes,4,array[selected.starts],1,
        '예상 1인 이용료 · 예약 여부는 장소에 확인해 주세요.',s.match);
    insert into app_private.v7_proposals(id,host,activity,purpose,venue,starts_at,ends_at,budget,deposit_amount,min_people,max_people,
      open,request_id,status,created_at,expires_at,friend_activity)
      values(aid,who,app_private.socialing_plan_activity(selected.activity),'friend',selected.venue,selected.starts,selected.ends_at,selected.final_price,5000,4,4,
        false,aid,'CONSENT_PENDING',t,
        least(t+interval '72 hours',selected.starts-interval '30 minutes',case when not followup then e.deadline end),aid);
    insert into app_private.v7_participants(proposal_id,user_id,status)
      select aid,r,'INVITED' from unnest(roster) r;
    insert into app_private.friend_group_ballots(activity,uid,choices)
      select aid,r,array[1] from unnest(roster) r;
  else
    update app_private.friend_group_activities set title=selected.label,venue=selected.place,budget=selected.final_price,
      minutes=selected.minutes,options=array[selected.starts] where id=aid;
    update app_private.v7_proposals set activity=app_private.socialing_plan_activity(selected.activity),venue=selected.venue,starts_at=selected.starts,
      ends_at=selected.ends_at,budget=selected.final_price,version=version+1,
      expires_at=least(t+interval '72 hours',selected.starts-interval '30 minutes',case when not followup then e.deadline end)
      where id=aid;
  end if;
  perform app_private.friend_engagement_notice(gid,'함께할 활동이 제안됐어요',
    '네 명이 최신 시간과 장소에 동의하면 개인 예치를 진행할 수 있어요.','/my-group?activity='||aid);
  perform app_private.event(who,case when p.id is null then 'socialing_plan_selected' else 'socialing_plan_revised' end,aid);
  if p.id is null then
    perform app_private.event(who,'friend_group_commitment_opened',aid);
    if selected.rank=1 then perform app_private.event(who,'socialing_plan_default_selected',aid); end if;
  end if;
  return aid;
end $$;

create function public.socialing_plan(action text,body jsonb default '{}') returns jsonb
language plpgsql security definer set search_path='' as $$
declare who uuid:=auth.uid(); gid uuid; s app_private.socialing_matches; m app_private.friend_group_matches;
  e app_private.friend_group_engagement; p app_private.v7_proposals; followup boolean; options jsonb; preferred text;
begin
  if action is null or action not in ('list','choose','availability') or not app_private.active(who)
    or jsonb_typeof(body) is distinct from 'object' or length(body::text)>1000 then raise exception '활동 제안을 확인해 주세요.'; end if;
  select context.* into s from app_private.socialing_matches context
    join app_private.friend_group_queue q on q.match=context.match and q.uid=who
    where context.match=(body->>'match')::uuid and context.funding_deadline is null
      and app_private.friend_match_eligible(q);
  if s.match is null then return null; end if;
  select * into m from app_private.friend_group_matches where id=s.match;
  gid:=m.room;
  if m.state='ACTIVE' and s.experience_flow and app_private.friend_room(who,gid) then
    select * into e from app_private.friend_group_engagement where room=gid;
  elsif action<>'list' or m.state<>'PROPOSED' or m.expires_at<=app_private.clock() then return null;
  end if;
  if action='choose' then return to_jsonb(app_private.socialing_select_plan(who,s,gid,body)); end if;
  if action='availability' then
    if e.state is distinct from 'ESTABLISHED' or not exists(select 1 from app_private.v7_proposals v
      where v.id=e.established_activity and v.ends_at<=app_private.clock()) then
      raise exception '첫 활동이 끝나면 다음 일정을 등록할 수 있어요.';
    end if;
    perform app_private.lock_state();
    if not app_private.friend_room(who,gid) then return null; end if;
    perform app_private.limit_action(who,'socialing_followup_availability',25);
    preferred:=body->>'preferredActivity';
    if preferred is not null and not exists(select 1 from app_private.socialing_catalog() where id=preferred) then
      raise exception '다음에 함께할 활동을 다시 골라 주세요.';
    end if;
    insert into app_private.socialing_followup_availability(match,uid,windows,preferred_activity)
      values(s.match,who,app_private.socialing_windows(body->'windows'),preferred)
      on conflict(match,uid) do update set windows=excluded.windows,preferred_activity=excluded.preferred_activity;
    return 'true';
  end if;
  followup:=coalesce(e.state='ESTABLISHED',false);
  select v.* into p from app_private.friend_group_activities a join app_private.v7_proposals v on v.id=a.id
    where a.experience_match=s.match and (v.status='CONSENT_PENDING' and v.expires_at>app_private.clock()
      or v.status='CONFIRMED' and v.ends_at>app_private.clock()) order by a.created_at desc limit 1;
  if p.status='CONFIRMED' or followup and not exists(select 1 from app_private.v7_participants x
    join app_private.v7_proposals v on v.id=x.proposal_id
    join app_private.friend_group_activities a on a.id=v.friend_activity
    where a.room=gid and x.user_id=who and app_private.v7_verified_attendee(v.id,who) and v.ends_at<=app_private.clock()) then
    options:='[]';
  else
    select coalesce(jsonb_agg(jsonb_build_object('activity',c.activity,'label',c.label,'venue',c.venue,'place',c.place,
      'address',c.address,'startsAt',c.starts,'endsAt',c.ends_at,'minutes',c.minutes,'normalPrice',c.normal_price,
      'finalPrice',c.final_price,'bookingRequired',c.booking,'fixture',c.fixture,'benefitId',c.benefit,
      'benefitTitle',c.benefit_title,'benefitTerms',c.benefit_terms,'benefitExpiresAt',c.benefit_expires,
      'benefitMinimum',c.benefit_minimum) order by c.rank),'[]')
    into options from (
      select ranked.* from (select all_slots.*,dense_rank() over(order by first_rank) as activity_rank from (
        select all_slots.*, min(rank) over(partition by activity) as first_rank,
          row_number() over(partition by activity order by rank) as option_number
        from app_private.socialing_plan_candidates(s.match,p.id,followup) all_slots
        where body->>'activity' is null or all_slots.activity=body->>'activity'
      ) all_slots) ranked where activity_rank<=5 and option_number<=3
    ) c;
  end if;
  return jsonb_build_object('options',options,'appointment',p.id,'version',p.version,'followup',followup,
    'commonInterests',(select coalesce(jsonb_agg(tags.label order by tags.label),'[]') from (
      select i.label from app_private.friend_group_offers f
      join public.user_interests u on u.user_id=f.uid join public.interests i on i.id=u.interest_id
      join app_private.friend_group_queue q on q.match=f.match and q.uid=f.uid and q.share_basics
      where f.match=s.match
      group by i.label having count(distinct f.uid)=4 order by i.label limit 4
    ) tags),
    'canAddAvailability',followup and exists(select 1 from app_private.v7_proposals v
      where v.id=e.established_activity and v.ends_at<=app_private.clock()),
    'availabilityCount',(select count(*) from app_private.socialing_followup_availability f
      where f.match=s.match and f.uid in (select app_private.friend_engagement_roster(gid))),
    'canChoose',gid is not null and p.status is distinct from 'CONFIRMED');
exception when invalid_text_representation or invalid_datetime_format or datetime_field_overflow then
  raise exception '활동 제안을 확인해 주세요.';
end $$;

revoke all on function app_private.socialing_plan_activity(text),
  app_private.socialing_plan_candidates(uuid,uuid,boolean,boolean),
  app_private.socialing_plan_ready(app_private.v7_proposals,uuid),
  app_private.socialing_select_plan(uuid,app_private.socialing_matches,uuid,jsonb),
  public.socialing_plan(text,jsonb) from public,anon,authenticated;
grant execute on function public.socialing_plan(text,jsonb) to authenticated;
