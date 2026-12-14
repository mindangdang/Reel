-- The historical queue still drains, with V15 units excluded at both selection boundaries.
create or replace function app_private.socialing_candidates(anchor app_private.socialing_units,t timestamptz)
returns table(units uuid[],composition text,windows tstzmultirange,score numeric) language sql stable set search_path='' as $$
  with recursive segment as not materialized (
    select x.* from app_private.socialing_units x where x.state='WAITING' and x.expires_at>t
      and not exists(select 1 from app_private.v15_searches s where s.unit=x.id)
      and (x.activity,x.district,x.purpose)=(anchor.activity,anchor.district,anchor.purpose)
      and exists(select 1 from app_private.v7_venues v where v.enabled and v.area=x.district)
      and app_private.socialing_available(x.owner)
      and (not x.paired or app_private.socialing_available(x.partner) and app_private.socialing_safe_pair(x.owner,x.partner))
  ), head as materialized (
    select x.* from segment x where x.id<>anchor.id order by x.joined_at,x.id limit 8
  ), pool as materialized (
    select * from segment where id=anchor.id
    union all select * from head
    union all
    (select id,owner,partner,paired,activity,district,purpose,version,state,token_hash,expires_at,joined_at,created_at,rematched_at from (
      (select x.*,true as ahead from segment x where (x.joined_at,x.id)>(anchor.joined_at,anchor.id)
        and not exists(select 1 from head h where h.id=x.id) order by x.joined_at,x.id limit 7)
      union all
      (select x.*,false as ahead from segment x where (x.joined_at,x.id)<(anchor.joined_at,anchor.id)
        and not exists(select 1 from head h where h.id=x.id) order by x.joined_at,x.id limit 7)
    ) remaining order by ahead desc,joined_at,id limit 7)
  ), eligible as materialized (
    select u.id,u.paired,count(p.uid)::int as people,
      case when u.paired then (array_agg(p.windows order by p.uid))[1]*(array_agg(p.windows order by p.uid))[2]
        else (array_agg(p.windows))[1] end as slots,
      array(select fmt from unnest(case when u.paired then array['2+2','2+1+1']
          else array['2+1+1','1+1+1+1'] end) fmt where not exists(
        select 1 from app_private.socialing_preferences x where x.unit=u.id and not fmt=any(x.formats))) as formats
    from pool u join app_private.socialing_preferences p on p.unit=u.id and p.version=u.version
    group by u.id,u.paired
    having count(p.uid)=case when u.paired then 2 else 1 end
  ), search(units,last,people,pairs,slots,formats) as (
    select array[e.id],null::uuid,e.people,e.paired::int,e.slots,e.formats from eligible e where e.id=anchor.id
    union all
    select s.units||e.id,e.id,s.people+e.people,s.pairs+e.paired::int,s.slots*e.slots,
      array(select f from unnest(s.formats) f where f=any(e.formats))
    from search s join eligible e on e.id<>anchor.id and (s.last is null or e.id>s.last)
    where s.people+e.people<=4 and s.slots && e.slots and s.formats && e.formats
  ), options as materialized (
    select s.units,f.format,
      app_private.socialing_common(s.slots,c.minutes,t+interval '12 hours') windows
    from search s cross join app_private.socialing_catalog() c
    cross join lateral (select case s.pairs when 2 then '2+2' when 1 then '2+1+1' else '1+1+1+1' end format) f
    where s.people=4 and c.id=anchor.activity and f.format=any(s.formats)
  ), participants as materialized (
    select p.unit,p.uid,p.genders,p.relationship_intent,profile.gender,l.point,l.region,
      app_private.age(p.uid) age,app_private.socialing_legacy_preferences(p.uid,anchor.purpose,p.budget) legacy,
      array(select i.interest_id from public.user_interests i where i.user_id=p.uid) interests
    from pool u join app_private.socialing_preferences p on (p.unit,p.version)=(u.id,u.version)
    join public.profiles profile on profile.user_id=p.uid
    join public.user_locations l on l.user_id=p.uid
  ), edge_inputs as materialized (
    -- Bound the inputs before running the eligibility and legacy scoring functions.
    select e.id src,other.id dst,a.legacy left_person,b.legacy right_person,a.age left_age,b.age right_age,
      a.point left_point,b.point right_point,a.region=b.region same_region,a.interests left_interests,b.interests right_interests
    from eligible e join eligible other on other.id>e.id and e.slots && other.slots and e.formats && other.formats
    join participants a on a.unit=e.id join participants b on b.unit=other.id
    where a.gender=any(b.genders) and b.gender=any(a.genders)
      and app_private.socialing_intent_compatible(a.relationship_intent,b.relationship_intent)
      and app_private.socialing_safe_pair(a.uid,b.uid)
  ), scored as materialized (
    select src,dst,app_private.friend_match_fit(left_person,right_person,left_age,right_age,
      extensions.st_distance(left_point,right_point)/1000,
      (select count(*)::int from unnest(left_interests) i where i=any(right_interests)),same_region) fit
    from edge_inputs
  ), edges as materialized (
    select src,dst,count(*) samples,count(fit) viable,min(fit) weakest,sum(fit) total,sum(fit*fit) squares
    from scored group by src,dst
  )
  select o.units,o.format,o.windows,min(e.weakest)*.50+sum(e.total)/sum(e.samples)*.45
      -sqrt(greatest(0,sum(e.squares)/sum(e.samples)-power(sum(e.total)/sum(e.samples),2)))*.05
    from options o cross join lateral unnest(o.units) a(src) cross join lateral unnest(o.units) b(dst)
    join edges e on (e.src,e.dst)=(a.src,b.dst)
    where o.windows<>'{}'
    group by o.units,o.format,o.windows
    having sum(e.viable)=case o.format when '2+2' then 4 when '2+1+1' then 5 else 6 end
$$;

create function app_private.socialing_match_batch_v14() returns int
language plpgsql set search_path='' as $$
declare anchor app_private.socialing_units; chosen record; p app_private.socialing_preferences;
  q app_private.friend_group_queue; mid uuid; deadline timestamptz; last_agreement timestamptz;
  t timestamptz:=app_private.clock(); created int:=0;
begin
  perform app_private.lock_state();
  update app_private.socialing_units u set state='EXPIRED'
    where u.state in ('PENDING','ACCEPTED','WAITING') and u.expires_at<=t;
  update app_private.socialing_units u set state='CANCELLED'
    where u.state in ('PENDING','ACCEPTED','WAITING') and
      (not app_private.active(u.owner) or (u.partner is not null and
        (not app_private.active(u.partner) or not app_private.socialing_safe_pair(u.owner,u.partner))));
  delete from app_private.socialing_preferences p0 using app_private.socialing_units u
    where p0.unit=u.id and u.state in ('CANCELLED','DECLINED','EXPIRED');
  for anchor in
    with waiting as materialized (
      select u.* from app_private.socialing_units u where state='WAITING' and expires_at>t
        and not exists(select 1 from app_private.v15_searches s where s.unit=u.id)
    )
    (select * from waiting order by joined_at,id limit 24)
    union all
    (select * from waiting order by joined_at,id limit 12 offset
      (select 24+12*(floor(extract(epoch from t)/600)::bigint % greatest(1,ceil((count(*)-24)/12.0)::int)) from waiting))
  loop
    if not exists(select 1 from app_private.socialing_units u where u.id=anchor.id and u.state='WAITING') then continue; end if;
    select * into chosen from app_private.socialing_candidates(anchor,t) c
      order by (c.composition='2+2') desc,c.score desc,c.units limit 1;
    if not found then continue; end if;
    select min(lower(w)-interval '6 hours'),max(upper(w)-make_interval(mins=>c.minutes)-interval '2 hours')
      into deadline,last_agreement from unnest(chosen.windows) w
      cross join app_private.socialing_catalog() c where c.id=anchor.activity;
    deadline:=least(t+interval '24 hours',deadline);
    insert into app_private.friend_group_matches(activation_v113,expires_at) values(true,deadline) returning id into mid;
    insert into app_private.socialing_matches(match,units,activity,district,composition,windows,latest_agreement,refined)
      select mid,chosen.units,anchor.activity,anchor.district,chosen.composition,chosen.windows,last_agreement,
        chosen.composition='2+2' and bool_and(p0.relationship_intent is not null)
      from app_private.socialing_preferences p0 where p0.unit=any(chosen.units);
    for p in select * from app_private.socialing_preferences sp where sp.unit=any(chosen.units) loop
      q:=app_private.socialing_legacy_preferences(p.uid,anchor.purpose,p.budget);
      insert into app_private.friend_group_queue(uid,state,match,joined_at,min_age,max_age,km,schedule,occupation,
        purpose,budget,share_basics,share_photo,receive,disclosure_at,respond_by)
      values (p.uid,'PROPOSED',mid,t,q.min_age,q.max_age,q.km,q.schedule,q.occupation,
        q.purpose,p.budget,true,true,false,t,deadline)
      on conflict(uid) do update set state='PROPOSED',match=mid,joined_at=t,schedule=excluded.schedule,
        purpose=excluded.purpose,budget=excluded.budget,share_basics=true,share_photo=true,receive=false,
        disclosure_at=t,respond_by=deadline,reminder_at=null,intro_seen='{}';
      insert into app_private.friend_group_offers(match,uid) values(mid,p.uid);
      perform app_private.notice(p.uid,'함께할 그룹을 찾았어요','공통 활동과 일정을 확인하고 참가 여부를 알려 주세요.','/my-group');
      perform app_private.event(p.uid,'friend_group_proposed',mid);
    end loop;
    update app_private.socialing_units set state='MATCHED' where id=any(chosen.units);
    perform app_private.event(null,'socialing_match_proposed',mid);
    created:=created+1;
  end loop;
  return created;
end $$;

create or replace function app_private.socialing_match_batch() returns int
language plpgsql set search_path='' as $$
declare rid uuid; t timestamptz:=app_private.clock(); created int:=0;
begin
  perform app_private.lock_state();
  for rid in select id from app_private.v15_rounds where closed_at is null and deadline<=t
    order by deadline,id limit 50
  loop
    created:=created+app_private.v15_close_round(rid,t);
  end loop;
  created:=created+app_private.socialing_match_batch_v14();
  perform app_private.v15_open_round(t);
  return created;
end $$;

revoke all on function app_private.socialing_match_batch_v14(),
  app_private.v15_enabled(),app_private.v15_day_windows(tstzmultirange,int,timestamptz),
  app_private.v15_live_windows(app_private.v15_candidates,timestamptz),app_private.v15_normalize_activity(text),app_private.v15_activity_label(text),
  app_private.v15_team_activities(uuid),app_private.v15_search_ready(uuid,timestamptz),
  app_private.v15_pair_fit(uuid,uuid,timestamptz),app_private.v15_choose_pairs(uuid[],uuid[],uuid[],uuid[],numeric[],numeric[]),
  app_private.v15_open_round(timestamptz),app_private.v15_unanimous(uuid,uuid,uuid),
  app_private.v15_rematch_is_voluntary(uuid,uuid,timestamptz),
  app_private.v15_create_match(app_private.v15_candidates,timestamptz),
  app_private.v15_close_round(uuid,timestamptz),app_private.v15_rematch_quote(app_private.socialing_units,timestamptz),
  app_private.v15_round_view(uuid,app_private.socialing_units),
  app_private.v15_submit_round(uuid,app_private.socialing_units,text,jsonb)
  from public,anon,authenticated;
