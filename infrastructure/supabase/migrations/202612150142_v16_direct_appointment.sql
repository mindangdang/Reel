-- Keep the same appointment, version, terms confirmation and escrow paths.
-- A custom title, shorter duration and estimate wrap a validated catalog slot.
alter table app_private.friend_group_activities
  add column direct_estimate int check(direct_estimate between 0 and 200000);

create or replace function app_private.socialing_plan_ready(p app_private.v7_proposals, gid uuid) returns boolean
language sql stable set search_path='' as $$
  select exists(select 1 from app_private.friend_group_engagement e
    where e.room=gid and e.state in ('TRIAL','EXTENDED','ACTIVITY_AGREED','ESTABLISHED')
      and app_private.friend_agreement_count(p.id,p.version,gid,
        case when e.state='ESTABLISHED' then p.expires_at else e.deadline end)=4)
    and exists(select 1 from app_private.friend_group_activities a
      cross join lateral app_private.socialing_plan_candidates(a.experience_match,p.id,false,true) c
      where a.id=p.id and (app_private.socialing_plan_activity(c.activity),c.venue,c.starts,c.final_price)
        =(p.activity,p.venue,p.starts_at,p.budget)
      and case when a.direct_estimate is null then c.ends_at=p.ends_at
        else p.ends_at between p.starts_at+interval '30 minutes' and c.ends_at end)
    and not exists(select 1 from app_private.v7_participants a join app_private.v7_participants b
      on a.proposal_id=b.proposal_id and a.user_id<b.user_id
      where a.proposal_id=p.id and not app_private.socialing_safe_pair(a.user_id,b.user_id))
$$;

-- The activity is always constructed from a checked option, with a server-owned revision.
create or replace function app_private.socialing_select_plan(who uuid, s app_private.socialing_matches, gid uuid, body jsonb)
returns uuid language plpgsql set search_path='' as $$
declare t timestamptz:=app_private.clock(); e app_private.friend_group_engagement; selected record; p app_private.v7_proposals;
  aid uuid; followup boolean; roster uuid[];
  direct jsonb:=body->'direct'; plan_title text; plan_cost_note text; plan_minutes int; estimate int; plan_end timestamptz;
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
  plan_title:=selected.label;
  plan_cost_note:='예상 1인 이용료 · 예약 여부는 장소에 확인해 주세요.';
  plan_minutes:=selected.minutes;
  if direct is not null then
    if not s.v15 or jsonb_typeof(direct) is distinct from 'object'
      or jsonb_typeof(direct->'title') is distinct from 'string'
      or jsonb_typeof(direct->'minutes') is distinct from 'number'
      or jsonb_typeof(direct->'estimate') is distinct from 'number'
      or direct->>'minutes' !~ '^[0-9]{2,3}$' or direct->>'estimate' !~ '^[0-9]{1,6}$' then
      raise exception '직접 제안할 활동과 시간, 예상 비용을 확인해 주세요.';
    end if;
    plan_title:=btrim(direct->>'title');
    plan_minutes:=(direct->>'minutes')::int;
    estimate:=(direct->>'estimate')::int;
    if length(plan_title) not between 2 and 60 or plan_title ~ '[[:cntrl:]]'
      or plan_minutes not between 30 and selected.minutes or plan_minutes%15<>0
      or estimate>(select min(pref.budget) from app_private.socialing_preferences pref where pref.unit=any(s.units))
      or estimate<selected.final_price then
      raise exception '공통 예산과 검증된 장소의 활동 시간·이용료를 확인해 주세요.';
    end if;
    plan_cost_note:='직접 입력한 예상 비용 · 1인 '||estimate||'원. 이용료 및 예약은 장소에 확인해 주세요.';
  end if;
  plan_end:=selected.starts+make_interval(mins=>plan_minutes);
  if (p.activity,p.venue,p.starts_at,p.ends_at,p.budget) =
    (app_private.socialing_plan_activity(selected.activity),selected.venue,selected.starts,plan_end,selected.final_price)
    and exists(select 1 from app_private.friend_group_activities a where a.id=p.id
      and a.title=plan_title and a.direct_estimate is not distinct from estimate) then return p.id; end if;
  if exists(select 1 from app_private.v7_mock_deposits d where (d.proposal_id,d.version)=(p.id,p.version) and d.refunded_at is null)
    or exists(select 1 from app_private.v12_payments d where (d.proposal,d.version)=(p.id,p.version)
      and d.state not in ('PAYMENT_FAILED','REFUNDED','CANCELLED')) then
    raise exception '예치금 반환을 위해 현재 약속을 취소한 뒤 새 조건을 골라 주세요.';
  end if;
  roster:=array(select app_private.friend_engagement_roster(gid));
  if cardinality(roster)<>4 then raise exception '참여할 수 있는 네 명의 그룹원이 필요해요.'; end if;
  if p.id is null then
    insert into app_private.friend_group_activities(id,room,proposer,title,venue,budget,minutes,minimum,options,chosen,cost_note,experience_match,direct_estimate)
      values(aid,gid,who,plan_title,selected.place,selected.final_price,plan_minutes,4,array[selected.starts],1,plan_cost_note,s.match,estimate);
    insert into app_private.v7_proposals(id,host,activity,purpose,venue,starts_at,ends_at,budget,deposit_amount,min_people,max_people,
      open,request_id,status,created_at,expires_at,friend_activity)
      values(aid,who,app_private.socialing_plan_activity(selected.activity),'friend',selected.venue,selected.starts,plan_end,selected.final_price,5000,4,4,
        false,aid,'CONSENT_PENDING',t,
        least(t+interval '72 hours',selected.starts-interval '30 minutes',case when not followup then e.deadline end),aid);
    insert into app_private.v7_participants(proposal_id,user_id,status)
      select aid,r,'INVITED' from unnest(roster) r;
    insert into app_private.friend_group_ballots(activity,uid,choices)
      select aid,r,array[1] from unnest(roster) r;
  else
    update app_private.friend_group_activities set title=plan_title,venue=selected.place,budget=selected.final_price,
      minutes=plan_minutes,options=array[selected.starts],cost_note=plan_cost_note,direct_estimate=estimate where id=aid;
    update app_private.v7_proposals set activity=app_private.socialing_plan_activity(selected.activity),venue=selected.venue,starts_at=selected.starts,
      ends_at=plan_end,budget=selected.final_price,version=version+1,
      expires_at=least(t+interval '72 hours',selected.starts-interval '30 minutes',case when not followup then e.deadline end)
      where id=aid;
  end if;
  perform app_private.friend_engagement_notice(gid,'함께할 활동이 제안됐어요',
    '네 명이 최신 시간과 장소에 동의하면 개인 예치를 진행할 수 있어요.','/my-group?activity='||aid);
  perform app_private.event(who,case when p.id is null then 'socialing_plan_selected' else 'socialing_plan_revised' end,aid);
  if p.id is null then
    perform app_private.event(who,'friend_group_commitment_opened',aid);
    if estimate is null and selected.rank=1 then perform app_private.event(who,'socialing_plan_default_selected',aid); end if;
  end if;
  return aid;
end $$;

alter function public.socialing_plan(text,jsonb) set schema app_private;
revoke all on function app_private.socialing_plan(text,jsonb) from public,anon,authenticated;

create function public.socialing_plan(action text,body jsonb default '{}') returns jsonb
language plpgsql security definer set search_path='' as $$
declare result jsonb; budget int;
begin
  result:=app_private.socialing_plan(action,body);
  if action='list' and result is not null and result->'canChoose'='true'::jsonb then
    select min(p.budget) into budget from app_private.socialing_matches s
      join app_private.socialing_preferences p on p.unit=any(s.units)
      where s.match=(body->>'match')::uuid and s.v15;
    return result||jsonb_build_object('directEnabled',budget is not null,'directBudget',budget);
  end if;
  return result;
end $$;
revoke all on function public.socialing_plan(text,jsonb) from public,anon;
grant execute on function public.socialing_plan(text,jsonb) to authenticated;
