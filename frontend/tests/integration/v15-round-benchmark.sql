-- Fixed cohorts of at most 16 teams with identical availability within each cohort.
update app_private.v15_matching_policy set enabled=true;
create temp table sample_teams on commit drop as
select a.uid unit,a.uid owner,b.uid partner,a.fixture_time-(a.n/2)*interval '10 minutes' joined_at,
  date_trunc('day',a.fixture_time,'Asia/Seoul')+interval '3 days 9 hours'
    +((a.n/2)/16)*interval '6 hours' starts
from friend_benchmark_pool a join friend_benchmark_pool b on b.n=a.n+1 where a.n%2=1;
delete from public.user_blocks b using sample_teams t
where (b.blocker,b.blocked)=(t.owner,t.partner);
insert into app_private.v15_team_onboarding_links(first_member,second_member,linked_at)
select owner,partner,joined_at from sample_teams;
insert into app_private.socialing_units(id,owner,partner,paired,activity,district,purpose,state,joined_at,expires_at)
select unit,owner,partner,true,'boardgame','마포구','friend','WAITING',joined_at,starts+interval '2 days' from sample_teams;
insert into app_private.socialing_preferences(unit,uid,version,windows,formats,genders,budget,relationship_intent)
select t.unit,x.uid,1,tstzmultirange(tstzrange(starts,starts+interval '3 hours','[)')),
  array['2+2'],array['여성','남성'],20000,1
from sample_teams t cross join lateral unnest(array[t.owner,t.partner]) x(uid);
insert into app_private.v15_searches(unit) select unit from sample_teams;
insert into app_private.v15_activity_choices(unit,uid,activities,open_to_new)
select p.unit,p.uid,array['boardgame','cafe'],true
from app_private.socialing_preferences p join sample_teams t using(unit);

create temp table v15_phase on commit drop as select clock_timestamp() started;
select app_private.v15_open_round(app_private.clock());
alter table v15_phase add column open_ms numeric,add column settle_ms numeric;
update v15_phase set open_ms=extract(epoch from clock_timestamp()-started)*1000;

-- Preference overlap varies deterministically by team and peer, equally for both friends.
insert into app_private.v15_responses(round,unit,uid,choices,submitted)
select rt.round,rt.unit,x.uid,
  array(select e.id from app_private.v15_candidates e where e.round=rt.round and rt.unit in (e.a,e.b)
    and mod(right(e.a::text,4)::int+right(e.b::text,4)::int,5)<>0),true
from app_private.v15_round_teams rt join sample_teams t using(unit)
cross join lateral unnest(array[t.owner,t.partner]) x(uid);
update v15_phase set started=clock_timestamp();
select app_private.v15_close_round(id,app_private.clock()) from app_private.v15_rounds;
update v15_phase set settle_ms=extract(epoch from clock_timestamp()-started)*1000;

with incoming as (
  select a unit from app_private.v15_candidates union all select b from app_private.v15_candidates
), exposures as (
  select t.unit,t.joined_at,count(i.unit) exposed from sample_teams t left join incoming i using(unit) group by 1,2
), histogram as (
  select exposed,count(*) teams from exposures group by exposed
), invariants as (
  select (select count(*) from exposures where exposed>(select candidate_limit from app_private.v15_matching_policy))
    +(select count(*) from app_private.v15_candidates where windows='{}' or quality is null
      or match is not null and (not app_private.v15_unanimous(round,a,id) or not app_private.v15_unanimous(round,b,id)))
    +(select count(*) from (select unit from (select unnest(units) unit from app_private.socialing_matches where v15) e
      group by unit having count(*)>1) duplicates) violations
)
select jsonb_build_object(
  'users',(select count(*) from friend_benchmark_pool),'teams',(select count(*) from sample_teams),
  'candidateMs',round(open_ms,2),'settlementMs',round(settle_ms,2),
  'edges',(select count(*) from app_private.v15_candidates),
  'teamsMatched',(select 2*count(*) from app_private.v15_candidates where match is not null),
  'meanCandidateFit',(select round(avg(quality),3) from app_private.v15_candidates),
  'meanMatchedFit',(select round(avg(quality),3) from app_private.v15_candidates where match is not null),
  'exposure',(select jsonb_object_agg(exposed,teams) from histogram),
  'longWaitUnmatched',(select count(*) from exposures e where e.joined_at<app_private.clock()-interval '24 hours'
    and not exists(select 1 from app_private.v15_candidates c where c.match is not null and e.unit in (c.a,c.b))),
  'violations',coalesce((select violations from invariants),0))
from v15_phase;
