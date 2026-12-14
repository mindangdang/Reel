-- V15 activation affects new searches only. Existing offers and rooms retain their terms.
create table app_private.v15_matching_policy (
  singleton boolean primary key default true check(singleton),
  enabled boolean not null default false,
  candidate_limit int not null default 3 check(candidate_limit between 1 and 5),
  round_interval interval not null default interval '10 minutes'
    check(round_interval between interval '1 minute' and interval '1 hour'),
  response_window interval not null default interval '24 hours'
    check(response_window between interval '1 minute' and interval '48 hours'),
  plan_window interval not null default interval '48 hours'
    check(plan_window between interval '1 hour' and interval '72 hours'),
  component_limit int not null default 12 check(component_limit between 2 and 14),
  team_limit int not null default 512 check(team_limit between 2 and 1024),
  rematch_period interval not null default interval '7 days' check(rematch_period>interval '0'),
  rematch_first_cost int not null default 20 check(rematch_first_cost between 1 and 100),
  rematch_second_cost int not null default 40 check(rematch_second_cost between 1 and 100),
  rematch_first_wait interval not null default interval '24 hours' check(rematch_first_wait>=interval '0'),
  rematch_second_wait interval not null default interval '72 hours' check(rematch_second_wait>=interval '0'),
  last_round_at timestamptz
);
insert into app_private.v15_matching_policy default values;
alter table app_private.socialing_matches add column v15 boolean not null default false;

create table app_private.v15_searches (
  unit uuid primary key references app_private.socialing_units on delete cascade,
  available_at timestamptz not null default '-infinity',
  last_offered timestamptz,
  description text not null default '' check(length(description)<=180)
);
create table app_private.v15_activity_choices (
  unit uuid not null,
  uid uuid not null,
  activities text[] not null check(cardinality(activities) between 1 and 8),
  open_to_new boolean not null,
  primary key (unit,uid),
  foreign key(unit,uid) references app_private.socialing_preferences(unit,uid) on delete cascade
);

create table app_private.v15_rounds (
  id uuid primary key default gen_random_uuid(),
  opened_at timestamptz not null,
  deadline timestamptz not null check(deadline>opened_at),
  closed_at timestamptz,
  synthetic boolean not null
);
create table app_private.v15_round_observations (
  round uuid not null references app_private.v15_rounds on delete cascade,
  unit uuid not null references app_private.v15_searches on delete cascade,
  position int not null,
  queued_at timestamptz not null,
  primary key(round,unit)
);
create table app_private.v15_round_teams (
  round uuid not null references app_private.v15_rounds on delete cascade,
  unit uuid not null references app_private.v15_searches on delete cascade,
  component int not null,
  released_at timestamptz,
  outcome text check(outcome in ('MATCHED','UNASSIGNED','WITHDRAWN','REMATCH','UNAVAILABLE')),
  primary key(round,unit)
);
create unique index v15_one_open_round on app_private.v15_round_teams(unit) where released_at is null;
create type app_private.v15_pair as (
  activity text, windows tstzmultirange, quality numeric, common_activities text[], budget int
);
create table app_private.v15_candidates (
  id uuid primary key default gen_random_uuid(),
  round uuid not null,
  a uuid not null,
  b uuid not null,
  activity text not null,
  windows tstzmultirange not null,
  quality numeric not null,
  fairness numeric not null,
  common_activities text[] not null,
  budget int not null,
  match uuid unique references app_private.socialing_matches on delete set null,
  check(a<b),
  unique(round,a,b),
  unique(round,id),
  foreign key(round,a) references app_private.v15_round_teams on delete cascade,
  foreign key(round,b) references app_private.v15_round_teams on delete cascade
);
create index v15_round_candidate_b on app_private.v15_candidates(round,b);
create index v15_previous_pair on app_private.v15_candidates(a,b,round);
create table app_private.v15_responses (
  round uuid not null,
  unit uuid not null,
  uid uuid not null references public.profiles on delete cascade,
  choices uuid[] not null,
  rematch boolean not null default false,
  submitted boolean not null default false,
  primary key(round,unit,uid),
  foreign key(round,unit) references app_private.v15_round_teams on delete cascade
);
create table app_private.v15_rematches (
  round uuid not null,
  unit uuid not null,
  uid uuid not null references public.profiles on delete cascade,
  created_at timestamptz not null,
  available_at timestamptz not null check(available_at>=created_at),
  cost int not null,
  primary key(round,unit,uid),
  foreign key(round,unit) references app_private.v15_round_teams on delete cascade
);
create index v15_recent_rematches on app_private.v15_rematches(uid,created_at desc);

alter table app_private.v15_matching_policy enable row level security;
alter table app_private.v15_searches enable row level security;
alter table app_private.v15_activity_choices enable row level security;
alter table app_private.v15_rounds enable row level security;
alter table app_private.v15_round_teams enable row level security;
alter table app_private.v15_round_observations enable row level security;
alter table app_private.v15_candidates enable row level security;
alter table app_private.v15_responses enable row level security;
alter table app_private.v15_rematches enable row level security;
revoke all on app_private.v15_matching_policy,app_private.v15_searches,app_private.v15_activity_choices,
  app_private.v15_rounds,app_private.v15_round_teams,app_private.v15_round_observations,app_private.v15_candidates,
  app_private.v15_responses,app_private.v15_rematches from public,anon,authenticated;

create function app_private.v15_enabled() returns boolean
language sql stable set search_path='' as $$
  select enabled from app_private.v15_matching_policy where singleton
$$;

-- Preserve intent catalog IDs and normalize exact aliases. Keep other user input private
-- until both teammates independently select the same normalized custom activity.
create function app_private.v15_normalize_activity(raw text) returns text
language sql stable set search_path='' as $$
  with input as (select lower(regexp_replace(btrim(raw),'[[:space:]·-]+','','g')) key)
  select coalesce(
    (select c.id from app_private.socialing_catalog() c,input
      where key in (regexp_replace(c.id,'[[:space:]·-]+','','g'),regexp_replace(c.label,'[[:space:]·-]+','','g'))
        or (c.id,key) in (('boardgame','boardgames'),('cafe','카페에서이야기하기'),('cafe','coffee'),
          ('exhibit','전시회관람'),('escape','escaperoom'),('food','foodtour')) order by c.id limit 1),
    (select coalesce((select v.id from app_private.socialing_catalog() v
        where app_private.socialing_plan_activity(v.id)=c.id order by v.id limit 1),'intent:'||c.id)
      from app_private.intent_activities c,input
      where c.active and (key in (regexp_replace(c.id,'[[:space:]·-]+','','g'),regexp_replace(c.label,'[[:space:]·-]+','','g'))
        or exists(select 1 from app_private.intent_activity_aliases a where a.activity_id=c.id
          and a.active and a.listed and regexp_replace(lower(a.label),'[[:space:]·-]+','','g')=key))
      order by c.id limit 1),
    'custom:'||lower(regexp_replace(btrim(raw),'[[:space:]]+',' ','g')))
$$;

create function app_private.v15_activity_label(key text) returns text
language sql stable set search_path='' as $$
  select coalesce((select c.label from app_private.socialing_catalog() c where c.id=key),
    (select c.label from app_private.intent_activities c where 'intent:'||c.id=key),substring(key from 8))
$$;

create function app_private.v15_team_activities(team uuid) returns text[]
language sql stable set search_path='' as $$
  select array(select activity from app_private.v15_activity_choices x
    cross join lateral unnest(x.activities) activity where x.unit=team
    group by activity having count(*)=(select count(*) from app_private.socialing_preferences p where p.unit=team)
    order by activity)
$$;

-- Apply hard rules again at resolution and before rendering any profile.
create function app_private.v15_search_ready(team uuid,t timestamptz) returns boolean
language sql stable set search_path='' as $$
  select coalesce((select app_private.v15_team_eligible(u.id) and u.state='WAITING'
    and u.expires_at>t and s.available_at<=t
    and app_private.socialing_available(u.owner) and app_private.socialing_available(u.partner)
    and exists(select 1 from app_private.v7_venues v where v.area=u.district and v.enabled)
    and (select count(*) from app_private.socialing_preferences p
      join app_private.v15_activity_choices x using(unit,uid)
      where p.unit=u.id and p.version=u.version and '2+2'=any(p.formats)
        and p.uid in (u.owner,u.partner))=2
    from app_private.socialing_units u join app_private.v15_searches s on s.unit=u.id where u.id=team),false)
$$;

-- Both recommendation and settlement require a full activity within one Seoul date.
create function app_private.v15_day_windows(windows tstzmultirange,minutes int,after_at timestamptz)
returns tstzmultirange language sql immutable set search_path='' as $$
  select coalesce(range_agg(slot),'{}')
  from unnest(app_private.socialing_common(windows,minutes,after_at)) w
  cross join lateral generate_series(date_trunc('day',lower(w),'Asia/Seoul'),
    upper(w),interval '24 hours') day_start
  cross join lateral (select w*tstzrange(day_start,day_start+interval '24 hours','[)') slot) day_slot
  where upper(slot)-lower(slot)>=make_interval(mins=>minutes)
$$;

create function app_private.v15_pair_fit(a uuid,b uuid,after_at timestamptz) returns app_private.v15_pair
language sql stable set search_path='' as $$
  with inputs as (
    select l.purpose,l.activity preferred,
      (select array_agg(p.windows order by p.uid) from app_private.socialing_preferences p where p.unit=l.id) aw,
      (select array_agg(p.windows order by p.uid) from app_private.socialing_preferences p where p.unit=r.id) bw,
      app_private.v15_team_activities(l.id) aa,app_private.v15_team_activities(r.id) ba,
      (select bool_and(x.open_to_new) from app_private.v15_activity_choices x where x.unit in (a,b)) open
    from app_private.socialing_units l join app_private.socialing_units r
      on r.id=b and (l.district,l.purpose)=(r.district,r.purpose)
    where l.id=a and not array[l.owner,l.partner] && array[r.owner,r.partner]
  ), options as (
    select i.*,array(select x from unnest(i.aa) x where x=any(i.ba) order by x) common
      from inputs i
  ), activity_and_windows as materialized (
    select opts.common,c.id activity,
      app_private.v15_day_windows(opts.aw[1]*opts.aw[2]*opts.bw[1]*opts.bw[2],c.minutes,after_at) windows
    from options opts join lateral (
      select c.* from app_private.socialing_catalog() c where c.id=any(opts.common)
        or opts.open and not exists(
          select 1 from app_private.socialing_catalog() fallback where fallback.id=any(opts.common))
          and c.id=opts.preferred
      order by (c.id=opts.preferred) desc,c.id limit 1
    ) c on true
  ), scores as materialized (
    select app_private.socialing_fit(pa,pb,u.purpose) fit,least(pa.budget,pb.budget) budget
    from activity_and_windows w join app_private.socialing_units u on u.id=a
    join app_private.socialing_preferences pa on pa.unit=a
    join app_private.socialing_preferences pb on pb.unit=b
    where w.windows<>'{}'
  )
  select (w.activity,w.windows,
    .50*s.weakest+.45*s.mean-.05*s.variation+least(cardinality(w.common),5)*.06,
    w.common,s.budget)::app_private.v15_pair
  from activity_and_windows w cross join lateral (
    select min(fit) weakest,avg(fit) mean,stddev_pop(fit) variation,min(budget) budget
    from scores having count(fit)=4
  ) s
$$;

create function app_private.v15_live_windows(edge app_private.v15_candidates,after_at timestamptz)
returns tstzmultirange language sql stable set search_path='' as $$
  select coalesce((select app_private.v15_day_windows(f.windows*edge.windows,c.minutes,after_at)
    from app_private.v15_pair_fit(edge.a,edge.b,after_at) f
    join app_private.socialing_catalog() c on c.id=edge.activity and f.activity=c.id),'{}')
$$;

-- Exact optimization within each connected review pool. The candidate graph construction
-- bounds pool size before voting opens, so resolution never needs to approximate.
create function app_private.v15_choose_pairs(teams uuid[], edge_ids uuid[], src uuid[], dst uuid[],
  scores numeric[], fairness numeric[]) returns uuid[]
language sql immutable set search_path='' as $$
  with recursive edges as materialized (
    select * from unnest(edge_ids,src,dst,scores,fairness) e(id,a,b,quality,fair)
  ), search(remaining,picked,quality,fair) as (
    select teams,'{}'::uuid[],0::numeric,0::numeric
    union all
    select array_remove(array_remove(s.remaining,s.remaining[1]),option.peer),
      case when option.id is null then s.picked else array_append(s.picked,option.id) end,
      s.quality+option.quality,s.fair+option.fair
    from search s cross join lateral (
      select null::uuid id,null::uuid peer,0::numeric quality,0::numeric fair
      union all
      select e.id,case when e.a=s.remaining[1] then e.b else e.a end,e.quality,e.fair from edges e
      where (e.a=s.remaining[1] and e.b=any(s.remaining)) or (e.b=s.remaining[1] and e.a=any(s.remaining))
    ) option
    where cardinality(s.remaining)>0
  )
  select picked from search where cardinality(remaining)=0
    order by cardinality(picked) desc,quality desc,fair desc,picked limit 1
$$;

create function app_private.v15_open_round(t timestamptz) returns int
language plpgsql set search_path='' set jit=off as $$
declare policy app_private.v15_matching_policy; rid uuid; deadline timestamptz; edge record;
  degrees int[]; components int[]; left_component int; right_component int;
  n int; i int; added int:=0;
begin
  perform app_private.lock_state();
  select * into policy from app_private.v15_matching_policy where singleton;
  if not policy.enabled or policy.last_round_at>t-policy.round_interval then return 0; end if;
  update app_private.v15_matching_policy set last_round_at=t where singleton;
  deadline:=t+policy.response_window;
  insert into app_private.v15_rounds(opened_at,deadline,synthetic)
    values(t,deadline,app_private.mock()) returning id into rid;
  delete from app_private.v15_round_observations o using app_private.v15_rounds r
    where r.id=o.round and r.opened_at<t-interval '90 days';
  -- Evaluate readiness once per waiting team after excluding teams in an open round.
  with waiting_units as materialized (
    select u.id,u.joined_at,coalesce(s.last_offered,u.joined_at) priority_at
    from app_private.socialing_units u join app_private.v15_searches s on s.unit=u.id
    where u.state='WAITING'
      and not exists(select 1 from app_private.v15_round_teams rt where rt.unit=u.id and rt.released_at is null)
  )
  insert into app_private.v15_round_observations(round,unit,position,queued_at)
    select rid,u.id,row_number() over(order by u.priority_at,u.joined_at,u.id)::int,u.joined_at
    from waiting_units u where app_private.v15_search_ready(u.id,t)
    order by u.priority_at,u.joined_at,u.id limit policy.team_limit;
  if not found then
    delete from app_private.v15_rounds where id=rid;
    return 0;
  end if;
  degrees:=array_fill(0,array[policy.team_limit]);
  components:=array(select generate_series(1,policy.team_limit));
  for edge in
    with teams as materialized (
      select u.id,u.purpose,u.district,u.joined_at,o.position n,
        (select (array_agg(p.windows order by p.uid))[1]*(array_agg(p.windows order by p.uid))[2]
          from app_private.socialing_preferences p where p.unit=u.id) windows
      from app_private.v15_round_observations o
      join app_private.socialing_units u on u.id=o.unit where o.round=rid
    ), pairs as materialized (
      select a.id a,b.id b,a.n an,b.n bn,
        app_private.v15_pair_fit(a.id,b.id,deadline+interval '4 hours') fit,
        least(168,extract(epoch from t-least(a.joined_at,b.joined_at))/3600) wait
      from teams a join teams b on a.id<b.id and (a.district,a.purpose)=(b.district,b.purpose) and a.windows && b.windows
      where not exists(select 1 from app_private.v15_candidates old
        join app_private.v15_rounds r on r.id=old.round
        where (old.a,old.b)=(a.id,b.id) and r.opened_at>t-interval '24 hours')
    ), eligible as materialized (
      select p.*,(fit).quality quality from pairs p where (fit).activity is not null
    ), scarcity as (
      select team,count(*) supply from (
        select a team from eligible union all select b from eligible
      ) incoming group by team
    )
    select e.*,e.wait+1.0/sa.supply+1.0/sb.supply fairness
    from eligible e join scarcity sa on sa.team=e.a join scarcity sb on sb.team=e.b
    order by e.quality+.002*e.wait+.04/sa.supply+.04/sb.supply desc,least(an,bn),greatest(an,bn)
  loop
    if degrees[edge.an]>=policy.candidate_limit or degrees[edge.bn]>=policy.candidate_limit then continue; end if;
    left_component:=components[edge.an];
    right_component:=components[edge.bn];
    if left_component<>right_component then
      select count(*) into n from unnest(components) component where component in (left_component,right_component);
      if n>policy.component_limit then continue; end if;
      components:=array_replace(components,right_component,left_component);
      update app_private.v15_round_teams set component=left_component
        where round=rid and component=right_component;
    end if;
    insert into app_private.v15_round_teams(round,unit,component)
      values(rid,edge.a,left_component),(rid,edge.b,left_component) on conflict(round,unit) do nothing;
    insert into app_private.v15_candidates(round,a,b,activity,windows,quality,fairness,common_activities,budget)
      values(rid,edge.a,edge.b,(edge.fit).activity,(edge.fit).windows,edge.quality,
        edge.fairness,(edge.fit).common_activities,(edge.fit).budget);
    degrees[edge.an]:=degrees[edge.an]+1;
    degrees[edge.bn]:=degrees[edge.bn]+1;
    added:=added+1;
  end loop;
  if added=0 then
    update app_private.v15_rounds set closed_at=t where id=rid;
    return 0;
  end if;
  update app_private.v15_searches s set last_offered=t
    from app_private.v15_round_teams rt where (rt.round,rt.unit)=(rid,s.unit);
  for edge in
    select u.id,u.owner,u.partner from app_private.v15_round_teams rt join app_private.socialing_units u on u.id=rt.unit
    where rt.round=rid
  loop
    perform app_private.notice(edge.owner,'이번 라운드의 상대 팀이 도착했어요','친구와 만나고 싶은 상대를 골라 보세요.','/socialing');
    perform app_private.notice(edge.partner,'이번 라운드의 상대 팀이 도착했어요','친구와 만나고 싶은 상대를 골라 보세요.','/socialing');
    perform app_private.event(edge.owner,'v15_candidates_opened',edge.id);
  end loop;
  return added;
end $$;

create function app_private.v15_unanimous(rid uuid,team uuid,cid uuid) returns boolean
language sql stable set search_path='' as $$
  select count(*)=2 from app_private.v15_responses r
  join app_private.socialing_units u on u.id=r.unit and r.uid in (u.owner,u.partner)
  where (r.round,r.unit)=(rid,team) and r.submitted and not r.rematch and cid=any(r.choices)
$$;

create function app_private.v15_rematch_is_voluntary(rid uuid,team uuid,t timestamptz) returns boolean
language sql stable set search_path='' as $$
  select coalesce(bool_and(rt.released_at is null and app_private.v15_search_ready(rt.unit,t)
    and app_private.v15_live_windows(e,t+interval '4 hours')<>'{}'
    and app_private.v15_unanimous(rid,rt.unit,e.id)),false)
  from app_private.v15_candidates e
  join app_private.v15_round_teams rt on (rt.round,rt.unit)=(e.round,case when e.a=team then e.b else e.a end)
  where e.round=rid and team in (e.a,e.b)
$$;

create function app_private.v15_create_match(edge app_private.v15_candidates,t timestamptz) returns uuid
language plpgsql set search_path='' as $$
declare mid uuid; gid uuid; p app_private.socialing_preferences; q app_private.friend_group_queue;
  u app_private.socialing_units; first_slot tstzrange; fixed_window tstzmultirange;
  plan_deadline timestamptz; district_name text;
begin
  if not app_private.v15_search_ready(edge.a,t) or not app_private.v15_search_ready(edge.b,t) then return null; end if;
  fixed_window:=app_private.v15_live_windows(edge,t+interval '4 hours');
  select w into first_slot from unnest(fixed_window) w order by lower(w) limit 1;
  if first_slot is null then return null; end if;
  fixed_window:=fixed_window*tstzmultirange(tstzrange(
    date_trunc('day',lower(first_slot),'Asia/Seoul'),date_trunc('day',lower(first_slot),'Asia/Seoul')+interval '24 hours','[)'));
  select least(t+plan_window,lower(first_slot)-interval '2 hours') into plan_deadline
    from app_private.v15_matching_policy where singleton;
  select * into u from app_private.socialing_units where id=edge.a;
  district_name:=u.district;
  insert into app_private.friend_group_matches(activation_v113,created_at,expires_at)
    values(true,t,t+interval '2 hours') returning id into mid;
  insert into app_private.socialing_matches(match,units,activity,district,composition,windows,latest_agreement,refined,v15)
    values(mid,array[edge.a,edge.b],edge.activity,district_name,'2+2',fixed_window,plan_deadline,true,true);
  for p in select * from app_private.socialing_preferences where unit in (edge.a,edge.b) order by uid loop
    q:=app_private.socialing_legacy_preferences(p.uid,u.purpose,p.budget);
    insert into app_private.friend_group_queue(uid,state,match,joined_at,min_age,max_age,km,schedule,occupation,
      purpose,budget,share_basics,share_photo,receive,disclosure_at,respond_by)
    values(p.uid,'ACCEPTED',mid,t,q.min_age,q.max_age,q.km,q.schedule,q.occupation,
      q.purpose,p.budget,true,true,false,t,t+interval '2 hours')
    on conflict(uid) do update set state='ACCEPTED',match=mid,joined_at=t,schedule=excluded.schedule,
      purpose=excluded.purpose,budget=excluded.budget,share_basics=true,share_photo=true,
      disclosure_at=t,respond_by=excluded.respond_by,reminder_at=null,intro_seen='{}';
    insert into app_private.friend_group_offers(match,uid,review_choice) values(mid,p.uid,'ACCEPT');
  end loop;
  insert into app_private.socialing_team_acceptances(match,unit,submitted_at)
    values(mid,edge.a,t),(mid,edge.b,t);
  perform app_private.friend_match_ready(mid);
  select m.room into gid from app_private.friend_group_matches m where id=mid and state='ACTIVE';
  if gid is null then raise exception '그룹을 열지 못했어요. 라운드를 다시 확인할게요.'; end if;
  update app_private.v15_candidates set match=mid where id=edge.id;
  update app_private.socialing_units set state='MATCHED' where id in (edge.a,edge.b);
  update app_private.v15_round_teams set outcome='MATCHED',released_at=t
    where round=edge.round and unit in (edge.a,edge.b);
  return mid;
end $$;

create function app_private.v15_close_round(rid uuid,t timestamptz) returns int
language plpgsql set search_path='' set jit=off as $$
declare r app_private.v15_rounds; pool int; edge app_private.v15_candidates; chosen uuid[];
  teams uuid[]; matched int:=0;
  rematching app_private.socialing_units; quote jsonb; cost int; billed_person uuid; eligible_again_at timestamptz;
begin
  perform app_private.lock_state();
  select * into r from app_private.v15_rounds where id=rid and closed_at is null;
  if not found then return 0; end if;
  if t<r.deadline and exists(
    with awaiting_response as materialized (
      select u.id from app_private.v15_round_teams rt
      join app_private.socialing_units u on u.id=rt.unit
      where rt.round=rid and rt.released_at is null
        and exists(select 1 from unnest(array[u.owner,u.partner]) person
          where not exists(select 1 from app_private.v15_responses x
            where (x.round,x.unit,x.uid)=(rid,u.id,person) and x.submitted))
        and not exists(select 1 from app_private.v15_responses x
          where (x.round,x.unit)=(rid,u.id) and x.uid in (u.owner,u.partner) and x.rematch
          group by x.unit having count(*)=2)
    )
    select 1 from awaiting_response where app_private.v15_search_ready(id,t)
  ) then return 0; end if;
  for rematching in
    select u.* from app_private.v15_round_teams rt join app_private.socialing_units u on u.id=rt.unit
    join app_private.v15_responses x on (x.round,x.unit)=(rt.round,rt.unit)
    where rt.round=rid and rt.released_at is null and x.uid in (u.owner,u.partner) and x.rematch
    group by u.id having count(*)=2
  loop
    if not app_private.v15_search_ready(rematching.id,t)
      or not app_private.v15_rematch_is_voluntary(rid,rematching.id,t) then continue; end if;
    quote:=app_private.v15_rematch_quote(rematching,t);
    cost:=(quote->>'cost')::int;
    if not (quote->>'available')::boolean or exists(
      select 1 from unnest(array[rematching.owner,rematching.partner]) member
      where app_private.friend_points_balance(member)<cost
    ) then continue; end if;
    eligible_again_at:=t+make_interval(secs=>(quote->>'waitHours')::numeric*3600);
    foreach billed_person in array array[rematching.owner,rematching.partner] loop
      perform app_private.v15_credit_record(billed_person,'v15_rematch','v15:rematch:'||rid||':'||rematching.id,
        -cost,rematching.id,null);
      insert into app_private.v15_rematches(round,unit,uid,created_at,available_at,cost)
        values(rid,rematching.id,billed_person,t,eligible_again_at,cost);
    end loop;
    update app_private.v15_round_teams set released_at=t,outcome='REMATCH' where (round,unit)=(rid,rematching.id);
    update app_private.v15_searches set available_at=eligible_again_at where unit=rematching.id;
    update app_private.socialing_units set rematched_at=t,expires_at=greatest(expires_at,eligible_again_at+interval '1 day')
      where id=rematching.id;
    perform app_private.event(rematching.owner,'v15_paid_rematch',rematching.id);
  end loop;
  for pool in select distinct component from app_private.v15_round_teams where round=rid and released_at is null loop
    with pool_teams as materialized (
      select rt.unit from app_private.v15_round_teams rt
      where rt.round=rid and rt.component=pool and rt.released_at is null
    )
    select array_agg(unit order by unit) into teams
      from pool_teams where app_private.v15_search_ready(unit,t);
    if cardinality(teams)<2 or teams is null then continue; end if;
    with pool_edges as materialized (
      select e.* from app_private.v15_candidates e
      where e.round=rid and e.a=any(teams) and e.b=any(teams)
    ), accepted_edges as materialized (
      select e.* from pool_edges e
      where app_private.v15_unanimous(rid,e.a,e.id) and app_private.v15_unanimous(rid,e.b,e.id)
    )
    select app_private.v15_choose_pairs(teams,array_agg(id order by id),array_agg(a order by id),
      array_agg(b order by id),array_agg(quality order by id),array_agg(fairness order by id)) into chosen
      from accepted_edges e where app_private.v15_live_windows(e,t+interval '4 hours')<>'{}';
    for edge in select * from app_private.v15_candidates where id=any(chosen) order by id loop
      if app_private.v15_create_match(edge,t) is not null then matched:=matched+1; end if;
    end loop;
  end loop;
  update app_private.v15_round_teams rt set released_at=t,
    outcome=case when app_private.v15_search_ready(rt.unit,t) then 'UNASSIGNED' else 'UNAVAILABLE' end
    where rt.round=rid and rt.released_at is null;
  update app_private.v15_rounds set closed_at=t where id=rid;
  return matched;
end $$;

create function app_private.v15_rematch_quote(team app_private.socialing_units,t timestamptz) returns jsonb
language sql stable set search_path='' as $$
  select jsonb_build_object('available',n.used<2,'cost',case when n.used=0 then p.rematch_first_cost else p.rematch_second_cost end,
    'waitHours',extract(epoch from case when n.used=0 then p.rematch_first_wait else p.rematch_second_wait end)/3600)
  from app_private.v15_matching_policy p cross join lateral (
    select coalesce(max(attempts),0) used from (
      select count(*) attempts from app_private.v15_rematches h
      where h.uid in (team.owner,team.partner) and h.created_at>t-p.rematch_period group by h.uid
    ) per_person
  ) n where p.singleton
$$;

create function app_private.v15_round_view(who uuid,team app_private.socialing_units) returns jsonb
language sql stable set search_path='' as $$
  with status as (
    select rt.round,rt.released_at,rt.outcome,r.deadline,r.closed_at
    from app_private.v15_round_teams rt join app_private.v15_rounds r on r.id=rt.round
    where rt.unit=team.id and who in (team.owner,team.partner)
    order by r.opened_at desc,r.id desc limit 1
  ), current_cards as (
    select e.*,case when e.a=team.id then e.b else e.a end peer, live.windows current_windows
    from status s join app_private.v15_candidates e on e.round=s.round
    join app_private.v15_round_teams opponent
      on (opponent.round,opponent.unit)=(e.round,case when e.a=team.id then e.b else e.a end)
    cross join lateral (select app_private.v15_live_windows(e,app_private.clock()+interval '4 hours') windows) live
    where team.id in (e.a,e.b) and s.released_at is null and s.deadline>app_private.clock()
      and opponent.released_at is null and app_private.v15_search_ready(team.id,app_private.clock())
      and app_private.v15_search_ready(opponent.unit,app_private.clock())
      and live.windows<>'{}'
  )
  select jsonb_build_object(
    'enabled',app_private.v15_enabled(),'unit',team.id,
    'eligible',app_private.v15_team_eligible(team.id),
    'activities',coalesce((select jsonb_agg(app_private.v15_activity_label(k)) from unnest(app_private.v15_team_activities(team.id)) k),'[]'),
    'availableAt',(select case when isfinite(x.available_at) then x.available_at end from app_private.v15_searches x where x.unit=team.id),
    'round',s.round,'deadline',s.deadline,'outcome',s.outcome,
    'submitted',coalesce(mine.submitted,false),'partnerSubmitted',coalesce(peer.submitted,false),
    'selected',coalesce(mine.choices,'{}'),'partnerSelected',coalesce(peer.choices,'{}'),
    'myRematch',coalesce(mine.rematch,false),'partnerRematch',coalesce(peer.rematch,false),
    'rematch',app_private.v15_rematch_quote(team,app_private.clock()),
    'candidates',coalesce((select jsonb_agg(jsonb_build_object(
      'id',c.id,'activity',app_private.v15_activity_label(c.activity),'district',u.district,'purpose',u.purpose,
      'intro',x.description,'budget',c.budget,
      'commonActivities',array(select app_private.v15_activity_label(k) from unnest(c.common_activities) k),
      'activities',array(select app_private.v15_activity_label(k) from unnest(app_private.v15_team_activities(u.id)) k),
      'windows',(select jsonb_agg(jsonb_build_object('start',lower(w),'end',upper(w)) order by lower(w)) from unnest(c.current_windows) w),
      'otherTeams',exists(select 1 from app_private.v15_candidates other
        join app_private.v15_round_teams active_team on active_team.round=other.round
          and active_team.unit=case when other.a=c.peer then other.b else other.a end
        where other.round=c.round and other.id<>c.id and c.peer in (other.a,other.b) and active_team.released_at is null
          and app_private.v15_search_ready(active_team.unit,app_private.clock())
          and app_private.v15_live_windows(other,app_private.clock()+interval '4 hours')<>'{}'),
      'profiles',(select jsonb_agg(jsonb_build_object('name',p.nickname,'age',app_private.age(p.user_id),
        'region',p.region) order by p.user_id) from public.profiles p where p.user_id in (u.owner,u.partner))
      ) order by (select min(lower(w)) from unnest(c.current_windows) w),c.id)
      from current_cards c join app_private.socialing_units u on u.id=c.peer
      join app_private.v15_searches x on x.unit=u.id),'[]'))
  from (select 1) anchor left join status s on true
  left join app_private.v15_responses mine on (mine.round,mine.unit,mine.uid)=(s.round,team.id,who)
  left join app_private.v15_responses peer on peer.round=s.round and peer.unit=team.id and peer.uid<>who
$$;

create function app_private.v15_submit_round(who uuid,team app_private.socialing_units,action text,body jsonb)
returns void language plpgsql set search_path='' as $$
declare rid uuid; picked uuid[]; rematch_requested boolean; quote jsonb; t timestamptz:=app_private.clock();
begin
  select r.id into rid from app_private.v15_round_teams rt
    join app_private.v15_rounds r on r.id=rt.round
    where (rt.round,rt.unit)=((body->>'round')::uuid,team.id)
      and rt.released_at is null and r.closed_at is null and r.deadline>t;
  if rid is null or not app_private.v15_search_ready(team.id,t) or who not in (team.owner,team.partner) then
    raise exception '진행 중인 추천 라운드를 확인해 주세요.';
  end if;
  if action='round_choices' then
    if jsonb_typeof(body->'choices') is distinct from 'array' or jsonb_array_length(body->'choices')>5 then
      raise exception '이번 라운드의 상대 팀을 골라 주세요.';
    end if;
    picked:=array(select distinct value::uuid from jsonb_array_elements_text(body->'choices') order by 1);
    if exists(select 1 from unnest(picked) cid where not exists(
      select 1 from app_private.v15_candidates e
      join app_private.v15_round_teams rt on rt.round=e.round and rt.unit=case when e.a=team.id then e.b else e.a end
      where (e.round,e.id)=(rid,cid) and team.id in (e.a,e.b) and rt.released_at is null
        and app_private.v15_search_ready(rt.unit,t)
        and app_private.v15_live_windows(e,t+interval '4 hours')<>'{}')) then
      raise exception '상대 팀의 상태가 바뀌었어요. 추천을 다시 확인해 주세요.';
    end if;
    insert into app_private.v15_responses(round,unit,uid,choices,submitted)
      values(rid,team.id,who,picked,true) on conflict(round,unit,uid)
      do update set choices=excluded.choices,submitted=true,rematch=false;
    perform app_private.event(who,'v15_candidates_submitted',team.id);
  elsif action='round_rematch' then
    if jsonb_typeof(body->'agree') is distinct from 'boolean' then raise exception '재탐색 동의를 확인해 주세요.'; end if;
    rematch_requested:=(body->>'agree')::boolean;
    quote:=app_private.v15_rematch_quote(team,t);
    if rematch_requested and (not (quote->>'available')::boolean or not exists(
      select 1 from jsonb_array_elements(app_private.v15_round_view(who,team)->'candidates')
    )) then raise exception '현재 유료 재탐색을 신청할 수 없어요.'; end if;
    insert into app_private.v15_responses(round,unit,uid,choices,rematch)
      values(rid,team.id,who,'{}',rematch_requested) on conflict(round,unit,uid)
      do update set rematch=excluded.rematch,submitted=false,choices='{}';
    if rematch_requested and (select count(*) from app_private.v15_responses x
      where (x.round,x.unit)=(rid,team.id) and x.uid in (team.owner,team.partner) and x.rematch)=2
      and app_private.v15_rematch_is_voluntary(rid,team.id,t)
      and exists(select 1 from unnest(array[team.owner,team.partner]) member
        where app_private.friend_points_balance(member)<(quote->>'cost')::int) then
      raise exception '두 친구 모두 재탐색에 필요한 크레딧이 있어야 해요.';
    end if;
  end if;
  perform app_private.v15_close_round(rid,t);
end $$;

alter function public.socialing(text,jsonb) set schema app_private;
alter function app_private.socialing(text,jsonb) rename to socialing_v14;
revoke all on function app_private.socialing_v14(text,jsonb) from public,anon,authenticated;
create function public.socialing(action text,body jsonb default '{}') returns jsonb
language plpgsql security definer set search_path='' as $$
declare who uuid:=auth.uid(); u app_private.socialing_units; peer uuid; rid uuid;
  result jsonb; wanted text[]; eligible_again_at timestamptz; t timestamptz:=app_private.clock();
begin
  if not app_private.active(who) then raise exception '가입 및 인증을 완료해 주세요.'; end if;
  if jsonb_typeof(body) is distinct from 'object' or length(body::text)>4000 then
    raise exception '소셜링 조건을 확인해 주세요.'; end if;
  if action='round_status' then
    select u0.* into u from app_private.socialing_units u0
      join app_private.v15_searches s on s.unit=u0.id
      where who in (u0.owner,u0.partner)
      order by (u0.state in ('ACCEPTED','WAITING') and u0.expires_at>t) desc,u0.created_at desc,u0.id desc limit 1;
    return app_private.v15_round_view(who,u);
  end if;
  if app_private.v15_enabled() and action in ('solo','invite','invite_peer') then
    raise exception '서로 인증된 친구를 연결한 뒤 함께 소셜링을 신청해 주세요.';
  end if;
  if action='start_team' then
    perform app_private.lock_state();
    perform app_private.limit_action(who,'socialing_write',36);
    peer:=(body->>'peer')::uuid;
    if not app_private.v15_enabled() or not coalesce(app_private.v15_pair_linked(who,peer),false)
      or not app_private.socialing_available(who) or not app_private.socialing_available(peer)
      or app_private.socialing_open(who) or app_private.socialing_open(peer) then
      raise exception '친구 연결과 진행 중인 소셜링을 확인해 주세요.';
    end if;
    if not exists(select 1 from app_private.socialing_catalog() c where c.id=body->>'activity')
      or not exists(select 1 from app_private.v7_venues v where v.enabled and v.area=body->>'district') then
      raise exception '활동과 만날 지역을 확인해 주세요.';
    end if;
    select coalesce(max(h.available_at),'-infinity') into eligible_again_at
      from app_private.v15_rematches h where h.uid in(who,peer) and h.available_at>t;
    insert into app_private.socialing_units(owner,partner,paired,activity,district,purpose,state,expires_at)
      values(who,peer,true,body->>'activity',body->>'district',body->>'purpose','ACCEPTED',
        greatest(t+interval '7 days',eligible_again_at+interval '1 day')) returning * into u;
    insert into app_private.v15_searches(unit,description,available_at)
      values(u.id,coalesce(btrim(body->>'description'),''),eligible_again_at);
    perform app_private.notice(peer,'친구가 팀 소셜링을 시작했어요','이번에 함께할 활동과 가능한 일정을 골라 주세요.','/socialing');
    return app_private.socialing_view(who,u)||jsonb_build_object('v15',true);
  end if;
  if action in ('confirm','revise','cancel','round_choices','round_rematch') then
    perform app_private.lock_state();
    select u0.* into u from app_private.socialing_units u0 join app_private.v15_searches s on s.unit=u0.id
      where u0.id=(body->>'id')::uuid and who in (u0.owner,u0.partner);
    if u.id is not null then
      if action in ('round_choices','round_rematch') then
        perform app_private.limit_action(who,'v15_round_response',40);
        perform app_private.v15_submit_round(who,u,action,body);
        select * into u from app_private.socialing_units where id=u.id;
        return app_private.v15_round_view(who,u);
      end if;
      if action='confirm' then
        if not app_private.v15_team_eligible(u.id) or not app_private.v15_enabled() then
          raise exception '현재 친구 연결과 가입 인증을 먼저 확인해 주세요.'; end if;
        if u.state='WAITING' and (body->>'version')::int=u.version then
          return app_private.socialing_view(who,u)||jsonb_build_object('v15',true);
        end if;
        if jsonb_typeof(body->'activities') is distinct from 'array'
          or jsonb_array_length(body->'activities') not between 1 and 8
          or exists(select 1 from jsonb_array_elements(body->'activities') x
            where jsonb_typeof(x)<>'string' or length(btrim(x#>>'{}')) not between 1 and 40 or x#>>'{}' ~ '[[:cntrl:]]')
          or jsonb_typeof(body->'openToNew') is distinct from 'boolean' then
          raise exception '이번에 함께하고 싶은 활동을 하나 이상 등록해 주세요.';
        end if;
        wanted:=array(select distinct app_private.v15_normalize_activity(value) from jsonb_array_elements_text(body->'activities') order by 1);
        result:=app_private.socialing_v14(action,body||jsonb_build_object('formats',jsonb_build_array('2+2')));
        insert into app_private.v15_activity_choices(unit,uid,activities,open_to_new)
          values(u.id,who,wanted,(body->>'openToNew')::boolean)
          on conflict(unit,uid) do update set activities=excluded.activities,open_to_new=excluded.open_to_new;
        return result||jsonb_build_object('v15',true);
      end if;
      if action='revise' and exists(select 1 from app_private.v15_round_teams rt where rt.unit=u.id and rt.released_at is null) then
        raise exception '라운드가 끝난 뒤 조건을 변경할 수 있어요.';
      end if;
      result:=app_private.socialing_v14(action,body);
      if action='cancel' then
        update app_private.v15_round_teams rt set released_at=t,outcome='WITHDRAWN'
          where rt.unit=u.id and rt.released_at is null returning rt.round into rid;
        if rid is not null then perform app_private.v15_close_round(rid,t); end if;
      end if;
      return result||jsonb_build_object('v15',true);
    end if;
  end if;
  if action in ('round_choices','round_rematch') then
    raise exception '진행 중인 추천 라운드를 확인해 주세요.';
  end if;
  result:=app_private.socialing_v14(action,body);
  if action='status' and result is not null then
    return result||jsonb_build_object('v15',exists(select 1 from app_private.v15_searches s where s.unit=(result->>'id')::uuid));
  end if;
  return result;
exception when invalid_text_representation or check_violation or not_null_violation then
  raise exception '최신 소셜링 상태와 입력을 확인해 주세요.';
end $$;

revoke all on function public.socialing(text,jsonb) from public,anon,authenticated;
grant execute on function public.socialing(text,jsonb) to authenticated;
