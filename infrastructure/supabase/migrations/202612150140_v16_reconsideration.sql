-- Delay a new search until the round outcome is known and both members consent
-- to the same quote. Existing rounds, choices and credit entries remain intact.
alter table app_private.v15_matching_policy
  add column rematch_limit int not null default 2 check(rematch_limit between 1 and 2),
  add column reapply_limit int not null default 3 check(reapply_limit between 1 and 20),
  add column reapply_window interval not null default interval '1 hour' check(reapply_window>interval '0');

alter table app_private.v15_round_teams
  drop constraint v15_round_teams_outcome_check,
  add constraint v15_round_teams_outcome_check
    check(outcome in ('MATCHED','UNASSIGNED','WITHDRAWN','REMATCH','UNAVAILABLE','NO_RESPONSE','REVIEW_REQUIRED')),
  add column reconsider_until timestamptz,
  add column reconsider_edges uuid[] not null default '{}';

create index v16_round_reconsideration on app_private.v15_round_teams(unit,reconsider_until)
  where reconsider_until is not null;

alter table app_private.v15_responses
  add column rematch_cost int,
  add column rematch_wait_hours numeric;

alter table app_private.v15_searches add column requested_at timestamptz;

-- Collect only live offers whose opponent accepted unanimously. For a new
-- search it is enough to have one such offer; an attempted team acceptance
-- of any issued candidate exempts the team even if that edge fell through.
create function app_private.v16_reconsider_edges(rid uuid,team uuid,t timestamptz) returns uuid[]
language sql stable set search_path='' as $$
  with offered as materialized (
    select e.*
    from app_private.v15_candidates e
    where e.round=rid and team in (e.a,e.b)
  ), unsafe as (
    select 1
    from offered e
    join app_private.socialing_units own on own.id=team
    join app_private.socialing_units peer on peer.id=case when e.a=team then e.b else e.a end
    cross join lateral unnest(array[own.owner,own.partner]) own_member(uid)
    cross join lateral unnest(array[peer.owner,peer.partner]) peer_member(uid)
    where not app_private.socialing_safe_pair(own_member.uid,peer_member.uid)
  )
  select array(select e.id from offered e
    join app_private.socialing_units peer on peer.id=case when e.a=team then e.b else e.a end
    where e.match is null
      and app_private.v15_unanimous(rid,peer.id,e.id)
      and app_private.v15_search_ready(peer.id,t)
      and app_private.v15_live_windows(row(e.*)::app_private.v15_candidates,t+interval '4 hours')<>'{}'
      and not exists(select 1 from offered x where app_private.v15_unanimous(rid,team,x.id))
      and not exists(select 1 from unsafe)
    order by e.id)
$$;

create or replace function app_private.v15_rematch_is_voluntary(rid uuid,team uuid,t timestamptz) returns boolean
language sql stable set search_path='' as $$
  select cardinality(app_private.v16_reconsider_edges(rid,team,t))>0
$$;

-- A cancelled search has no remaining preference rows. Keep its previously
-- recorded deadline for reapplication and continue honoring safety changes.
create function app_private.v16_reconsider_live(review app_private.v15_round_teams,t timestamptz)
returns boolean language sql stable set search_path='' as $$
  select coalesce(review.reconsider_until>t and exists(
    select 1 from app_private.socialing_units own
    where own.id=review.unit and app_private.socialing_safe_pair(own.owner,own.partner)
      and case when own.state='WAITING' then
        review.reconsider_edges && app_private.v16_reconsider_edges(review.round,review.unit,t)
      else exists(
        select 1 from app_private.v15_candidates e
        join app_private.socialing_units peer on peer.id=case when e.a=review.unit then e.b else e.a end
        where e.id=any(review.reconsider_edges) and app_private.v15_search_ready(peer.id,t)
          and not exists(select 1 from unnest(array[own.owner,own.partner]) own_member(uid)
            cross join unnest(array[peer.owner,peer.partner]) peer_member(uid)
            where not app_private.socialing_safe_pair(own_member.uid,peer_member.uid))
      ) end
  ),false)
$$;

create function app_private.v16_save_reconsideration(rid uuid,team uuid,t timestamptz)
returns boolean language plpgsql set search_path='' as $$
declare options uuid[]; cutoff timestamptz;
begin
  options:=app_private.v16_reconsider_edges(rid,team,t);
  if cardinality(options)=0 then return false; end if;
  select greatest(t, least(max(upper(w)) - interval '4 hours' - min(c.minutes)*interval '1 minute',
    t+(select rematch_period from app_private.v15_matching_policy where singleton)))
    into cutoff from app_private.v15_candidates e
    join app_private.socialing_catalog() c on c.id=e.activity
    cross join lateral unnest(app_private.v15_live_windows(e,t+interval '4 hours')) w
    where e.id=any(options);
  if cutoff is null or cutoff<=t then return false; end if;
  update app_private.v15_round_teams set reconsider_edges=options,reconsider_until=cutoff
    where (round,unit)=(rid,team);
  return true;
end $$;

create function app_private.v16_release_reconsideration(rid uuid,team uuid)
returns void language plpgsql set search_path='' as $$
begin
  update app_private.v15_round_teams set outcome='UNASSIGNED',reconsider_until=null,reconsider_edges='{}'
    where (round,unit)=(rid,team) and outcome='REVIEW_REQUIRED';
  update app_private.v15_searches set available_at='-infinity'
    where unit=team and available_at='infinity';
end $$;

create or replace function app_private.v15_close_round(rid uuid,t timestamptz) returns int
language plpgsql set search_path='' set jit=off as $$
declare r app_private.v15_rounds; pool int; edge app_private.v15_candidates; chosen uuid[];
  teams uuid[]; matched int:=0;
  remaining record; result text;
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
            where (x.round,x.unit,x.uid)=(rid,u.id,person) and (x.submitted or x.rematch)))
    )
    select 1 from awaiting_response where app_private.v15_search_ready(id,t)
  ) then return 0; end if;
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
  for remaining in
    select u.id,app_private.v15_search_ready(u.id,t) ready,
      (select count(*) from app_private.v15_responses x where (x.round,x.unit)=(rid,u.id)
        and x.uid in (u.owner,u.partner) and (x.submitted or x.rematch))=2 responded
    from app_private.v15_round_teams rt join app_private.socialing_units u on u.id=rt.unit
    where rt.round=rid and rt.released_at is null
  loop
    if not remaining.ready then
      result:='UNAVAILABLE';
    elsif not remaining.responded then
      result:='NO_RESPONSE';
    elsif app_private.v16_save_reconsideration(rid,remaining.id,t) then
      result:='REVIEW_REQUIRED';
    else
      result:='UNASSIGNED';
    end if;
    update app_private.v15_round_teams set released_at=t,outcome=result where (round,unit)=(rid,remaining.id);
    -- Defer pausing until everyone's outcome is computed against the same snapshot.
  end loop;
  update app_private.socialing_units u set state='EXPIRED'
    from app_private.v15_round_teams rt where (rt.round,rt.unit)=(rid,u.id)
      and rt.outcome='NO_RESPONSE' and u.state='WAITING';
  update app_private.v15_searches s set available_at='infinity'
    from app_private.v15_round_teams rt where (rt.round,rt.unit)=(rid,s.unit) and rt.outcome='REVIEW_REQUIRED';
  update app_private.v15_responses set rematch=false,rematch_cost=null,rematch_wait_hours=null
    where round=rid and rematch;
  update app_private.v15_rounds set closed_at=t where id=rid;
  return matched;
end $$;

create or replace function app_private.v15_rematch_quote(team app_private.socialing_units,t timestamptz) returns jsonb
language sql stable set search_path='' as $$
  select jsonb_build_object('available',n.used<p.rematch_limit,'cost',case when n.used=0 then p.rematch_first_cost else p.rematch_second_cost end,
    'waitHours',extract(epoch from case when n.used=0 then p.rematch_first_wait else p.rematch_second_wait end)/3600)
  from app_private.v15_matching_policy p cross join lateral (
    select coalesce(max(attempts),0) used from (
      select count(*) attempts from app_private.v15_rematches h
      where h.uid in (team.owner,team.partner) and h.created_at>t-p.rematch_period group by h.uid
    ) per_person
  ) n where p.singleton
$$;

create function app_private.v16_consent_to_reconsider(who uuid,team app_private.socialing_units,body jsonb,t timestamptz)
returns void language plpgsql set search_path='' as $$
declare review app_private.v15_round_teams; quote jsonb; cost int; wait_hours numeric;
  member uuid; eligible_again_at timestamptz; agree boolean;
begin
  if jsonb_typeof(body->'agree') is distinct from 'boolean' then raise exception '재탐색 동의를 확인해 주세요.'; end if;
  agree:=(body->>'agree')::boolean;
  select rt.* into review from app_private.v15_round_teams rt
    where (rt.round,rt.unit)=((body->>'round')::uuid,team.id)
      and who in (team.owner,team.partner);
  if agree and review.outcome='REMATCH' then return; end if;
  if review.outcome is distinct from 'REVIEW_REQUIRED' or team.state<>'WAITING' or team.expires_at<=t
    or not app_private.v15_enabled() or not app_private.v15_team_eligible(team.id) then
    raise exception '라운드 결과에서 새 추천을 신청해 주세요.';
  end if;
  if not app_private.v16_reconsider_live(review,t) then
    perform app_private.v16_release_reconsideration(review.round,team.id);
    return;
  end if;
  quote:=app_private.v15_rematch_quote(team,t);
  cost:=(quote->>'cost')::int;
  wait_hours:=(quote->>'waitHours')::numeric;
  if agree and (not (quote->>'available')::boolean or body->'cost' is distinct from to_jsonb(cost)
      or body->'waitHours' is distinct from to_jsonb(wait_hours)) then
    raise exception '최신 재탐색 비용과 대기 시간을 확인해 주세요.';
  end if;
  update app_private.v15_responses x set rematch=false,rematch_cost=null,rematch_wait_hours=null
    where (x.round,x.unit)=(review.round,team.id) and x.rematch
    and (x.rematch_cost,x.rematch_wait_hours) is distinct from (cost,wait_hours);
  insert into app_private.v15_responses(round,unit,uid,choices,rematch,rematch_cost,rematch_wait_hours)
    values(review.round,team.id,who,'{}',agree,case when agree then cost end,case when agree then wait_hours end)
    on conflict(round,unit,uid) do update set rematch=excluded.rematch,
      rematch_cost=excluded.rematch_cost,rematch_wait_hours=excluded.rematch_wait_hours;
  if not agree or (select count(*) from app_private.v15_responses x
    where (x.round,x.unit)=(review.round,team.id) and x.uid in (team.owner,team.partner) and x.rematch)<>2 then return; end if;
  if app_private.friend_points_balance(team.owner)<cost or app_private.friend_points_balance(team.partner)<cost then
    raise exception '두 친구 모두 재탐색에 필요한 크레딧이 있어야 해요.';
  end if;
  eligible_again_at:=t+make_interval(secs=>wait_hours*3600);
  foreach member in array array[team.owner,team.partner] loop
    if not app_private.v15_credit_record(member,'v15_rematch','v15:rematch:'||review.round||':'||team.id,
      -cost,team.id,null) then raise exception '재탐색 크레딧 기록을 확인해 주세요.'; end if;
    insert into app_private.v15_rematches(round,unit,uid,created_at,available_at,cost)
      values(review.round,team.id,member,t,eligible_again_at,cost);
  end loop;
  update app_private.v15_round_teams set outcome='REMATCH',reconsider_until=null,reconsider_edges='{}'
    where (round,unit)=(review.round,team.id);
  update app_private.v15_searches set available_at=eligible_again_at where unit=team.id;
  update app_private.socialing_units set rematched_at=t,
    expires_at=greatest(expires_at,eligible_again_at+interval '1 day') where id=team.id;
  perform app_private.event(team.owner,'v15_paid_rematch',team.id);
end $$;

create or replace function app_private.v15_submit_round(who uuid,team app_private.socialing_units,action text,body jsonb)
returns void language plpgsql set search_path='' as $$
declare rid uuid; picked uuid[]; t timestamptz:=app_private.clock();
begin
  if action='round_rematch' then
    perform app_private.v16_consent_to_reconsider(who,team,body,t);
    return;
  end if;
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
  end if;
  perform app_private.v15_close_round(rid,t);
end $$;

create or replace function public.socialing(action text,body jsonb default '{}') returns jsonb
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
    if exists(select 1 from app_private.v15_round_teams rt
      join app_private.socialing_units prior on prior.id=rt.unit
      where rt.reconsider_until>t and array[who,peer] && array[prior.owner,prior.partner]
        and app_private.v16_reconsider_live(rt,t)) then
      raise exception '이전 신청의 재탐색 대기가 풀린 뒤 다시 신청할 수 있어요.';
    end if;
    if exists(select 1 from app_private.v15_matching_policy p cross join unnest(array[who,peer]) member
      where (select count(*) from app_private.v15_searches s join app_private.socialing_units prior on prior.id=s.unit
        where member in (prior.owner,prior.partner)
          and coalesce(s.requested_at,prior.created_at) between t-p.reapply_window and t)>=p.reapply_limit
    ) then raise exception '잠시 뒤 소셜링을 다시 신청해 주세요.'; end if;
    select coalesce(max(h.available_at),'-infinity') into eligible_again_at
      from app_private.v15_rematches h where h.uid in(who,peer) and h.available_at>t;
    insert into app_private.socialing_units(owner,partner,paired,activity,district,purpose,state,expires_at)
      values(who,peer,true,body->>'activity',body->>'district',body->>'purpose','ACCEPTED',
        greatest(t+interval '7 days',eligible_again_at+interval '1 day')) returning * into u;
    insert into app_private.v15_searches(unit,description,available_at,requested_at)
      values(u.id,coalesce(btrim(body->>'description'),''),eligible_again_at,t);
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
      if action='revise' and exists(select 1 from app_private.v15_round_teams rt
        where rt.unit=u.id and (rt.released_at is null or rt.outcome='REVIEW_REQUIRED')) then
        raise exception '진행 중인 추천을 마친 뒤 조건을 변경할 수 있어요.';
      end if;
      if action='cancel' then
        select rt.round into rid from app_private.v15_round_teams rt where rt.unit=u.id and rt.released_at is null;
        if rid is not null then perform app_private.v16_save_reconsideration(rid,u.id,t); end if;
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

create or replace function app_private.socialing_match_batch() returns int
language plpgsql set search_path='' as $$
declare rid uuid; review app_private.v15_round_teams; t timestamptz:=app_private.clock(); created int:=0;
begin
  perform app_private.lock_state();
  for rid in select id from app_private.v15_rounds where closed_at is null and deadline<=t
    order by deadline,id limit 50
  loop
    created:=created+app_private.v15_close_round(rid,t);
  end loop;
  created:=created+app_private.socialing_match_batch_v14();
  for review in select rt.* from app_private.v15_round_teams rt
    join app_private.socialing_units u on u.id=rt.unit
    where rt.outcome='REVIEW_REQUIRED' and u.state='WAITING' and not app_private.v16_reconsider_live(rt,t)
  loop
    perform app_private.v16_release_reconsideration(review.round,review.unit);
  end loop;
  perform app_private.v15_open_round(t);
  return created;
end $$;

revoke all on function app_private.v16_reconsider_edges(uuid,uuid,timestamptz),
  app_private.v16_reconsider_live(app_private.v15_round_teams,timestamptz),
  app_private.v16_save_reconsideration(uuid,uuid,timestamptz),
  app_private.v16_release_reconsideration(uuid,uuid),
  app_private.v16_consent_to_reconsider(uuid,app_private.socialing_units,jsonb,timestamptz)
  from public,anon,authenticated;
