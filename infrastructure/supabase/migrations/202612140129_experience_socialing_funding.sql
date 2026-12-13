-- All four people must agree to the latest terms before either payment path can start.
create or replace function app_private.socialing_engagement_cap() returns trigger language plpgsql set search_path='' as $$
declare context app_private.socialing_matches; first_slot timestamptz; required int;
begin
  select s.* into context from app_private.socialing_matches s
    join app_private.friend_group_matches m on m.id=s.match where m.room=new.room;
  if not found then return new; end if;
  if tg_op='INSERT' then
    select min(lower(w)) into first_slot from unnest(context.windows) w;
    select c.quorum into required from app_private.socialing_catalog() c where c.id=context.activity;
    new.original_deadline:=least(new.original_deadline,first_slot-interval '2 hours');
    new.max_extensions:=least(new.max_extensions,1);
    new.agreement_quorum:=case when context.experience_flow or context.composition<>'1+1+1+1' then 4 else required end;
    new.extension_quorum:=new.agreement_quorum;
    new.deadline:=new.original_deadline;
  end if;
  if new.state in ('TRIAL','EXTENDED') then
    new.deadline:=least(new.deadline,context.latest_agreement);
    new.next_check_at:=greatest(new.activated_at,least(new.next_check_at,new.deadline));
  end if;
  return new;
end $$;

create or replace function app_private.socialing_activity_limits() returns trigger language plpgsql set search_path='' as $$
declare context app_private.socialing_matches; cost int; required int; min_minutes int;
begin
  if new.peer is not null then return new; end if;
  select s.* into context from app_private.socialing_matches s
    join app_private.friend_group_matches m on m.id=s.match where m.room=new.room;
  if not found then return new; end if;
  if context.experience_flow then
    if new.system_template is not null then return null; end if;
    if new.experience_match is distinct from context.match then
      raise exception '그룹 활동은 함께 가능한 추천 조건에서 골라 주세요.';
    end if;
    return new;
  end if;
  -- The old automatic candidates use relative time and unrelated activities.
  if new.system_template is not null and new.system_template<>'meet' then return null; end if;
  if not exists(select 1 from app_private.friend_group_engagement e where e.room=new.room
    and e.state in ('TRIAL','EXTENDED','ACTIVITY_AGREED')) then return new; end if;
  select min(p.budget) into cost from app_private.socialing_preferences p where p.unit=any(context.units);
  select c.quorum,c.minutes into required,min_minutes from app_private.socialing_catalog() c where c.id=context.activity;
  if new.budget>cost or new.minutes<min_minutes or exists(
    select 1 from unnest(new.options) slot
      where not context.windows @> tstzrange(slot,slot+make_interval(mins=>new.minutes),'[)')
  ) then raise exception '그룹의 공통 일정과 활동 시간, 예산을 확인해 주세요.'; end if;
  new.minimum:=greatest(new.minimum,case when context.composition<>'1+1+1+1' then 4 else required end);
  return new;
end $$;

create or replace function app_private.friend_engagement_agreement(who uuid,pid uuid,requested_version int default null,agrees boolean default null)
returns jsonb language plpgsql set search_path='' as $$
declare gid uuid; e app_private.friend_group_engagement; p app_private.v7_proposals; t timestamptz; writable boolean; voted boolean; experience boolean; cutoff timestamptz;
begin
  select a.room into gid from app_private.friend_group_activities a where a.id=pid;
  if not app_private.friend_room(who,gid) or not app_private.friend_intro_complete(who,gid) then return null; end if;
  if agrees is not null then perform app_private.friend_engagement_sync(gid); end if;
  select * into e from app_private.friend_group_engagement where room=gid;
  select * into p from app_private.v7_proposals where id=pid and friend_activity=id;
  if e.room is null or p.id is null or not app_private.friend_agreement_eligible(who,p,gid) then return null; end if;
  t:=app_private.friend_engagement_clock();
  select a.experience_match is not null into experience from app_private.friend_group_activities a where a.id=pid;
  cutoff:=case when experience and e.state='ESTABLISHED' then p.expires_at else e.deadline end;
  select exists(select 1 from app_private.friend_engagement_agreements x where (x.activity,x.version,x.viewer)=(pid,p.version,who)) into voted;
  writable:=coalesce((e.state in ('TRIAL','EXTENDED','ACTIVITY_AGREED') or experience and e.state='ESTABLISHED')
    and (not experience or p.status='CONSENT_PENDING') and t<p.starts_at
    and (p.status='CONFIRMED' or t<p.expires_at)
    and (t<cutoff or (voted and not coalesce(agrees,false) and e.state='ACTIVITY_AGREED' and e.agreed_activity=pid)),false);
  if agrees is not null then
    if requested_version is distinct from p.version or not writable then raise exception '최신 활동 조건을 다시 확인해 주세요.'; end if;
    if agrees then
      insert into app_private.friend_engagement_agreements values(pid,p.version,who,t) on conflict do nothing;
      if found then perform app_private.event(who,'friend_engagement_activity_consent',pid); end if;
    else
      if experience and (exists(select 1 from app_private.v7_mock_deposits d
          where (d.proposal_id,d.version)=(p.id,p.version) and d.refunded_at is null)
        or exists(select 1 from app_private.v12_payments d where (d.proposal,d.version)=(p.id,p.version)
          and d.state not in ('PAYMENT_FAILED','REFUNDED'))) then
        perform app_private.friend_commitment_cancel(p.id);
      end if;
      delete from app_private.friend_engagement_agreements x where (x.activity,x.version,x.viewer)=(pid,p.version,who);
    end if;
    perform app_private.friend_engagement_sync(gid);
    return coalesce(app_private.friend_engagement_agreement(who,pid),jsonb_build_object(
      'required',e.agreement_quorum,'count',0,'version',p.version,'canAgree',false,'agreed',false));
  end if;
  return jsonb_build_object('required',e.agreement_quorum,
    'count',app_private.friend_agreement_count(pid,p.version,gid,cutoff,who),'version',p.version,'canAgree',writable,
    'agreed',voted);
end $$;

create or replace function app_private.v12_payment_eligible(who uuid,p app_private.v7_proposals) returns boolean
language sql stable set search_path='' as $$
  select coalesce(app_private.v12_member(who) and app_private.active(who)
    and app_private.friend_commitment_available(who,p)
    and app_private.v7_safe_roster(who,p)
    and exists(select 1 from app_private.v7_venues v where v.id=p.venue and v.enabled)
    and ((p.friend_activity is not null and exists(select 1 from app_private.friend_group_activities a
        where a.id=p.friend_activity
          and (a.experience_match is null or p.status='CONFIRMED' or app_private.socialing_plan_ready(p,a.room))
          and app_private.friend_activity_visible(a,who) and app_private.friend_intro_complete(who,a.room)))
      -- Pair and route eligibility is checked at creation and acceptance. A
      -- stale discovery route must not prevent payment or an agreed check-in.
      or (p.pilot_direct_deposit and who in (p.host,p.direct_peer))),false)
$$;

create or replace function public.friend_commitment(action text,body jsonb default '{}') returns jsonb
language plpgsql security definer set search_path='' as $$
declare mid uuid; p app_private.v7_proposals; a app_private.friend_group_activities; result jsonb;
begin
  if action in ('status','deposit','withdraw','cancel','challenge','checkin','dispute','review') then
    mid:=(body->>'id')::uuid;
    if action='deposit' then perform app_private.lock_state(); end if;
    if action in ('status','deposit') then
      select * into a from app_private.friend_group_activities where id=mid and experience_match is not null;
      if found then
        select * into p from app_private.v7_proposals where id=a.id;
        if action='deposit' and p.status='CONSENT_PENDING' and p.expires_at>app_private.clock()
          and not app_private.socialing_plan_ready(p,a.room) then
          raise exception '네 명의 최신 동의와 약속 조건을 확인한 뒤 예치할 수 있어요.';
        end if;
        result:=app_private.friend_commitment_v130(action,body);
        if action='status' and result is not null and result<>'null'::jsonb then
          return result||jsonb_build_object('canDeposit',coalesce((result->>'canDeposit')::boolean,false)
            and p.status='CONSENT_PENDING' and app_private.socialing_plan_ready(p,a.room),'experienceFlow',true);
        end if;
        return result;
      end if;
    end if;
    if exists(select 1 from app_private.socialing_matches s join app_private.v7_proposals legacy on legacy.id=s.match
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

-- No new obligations may enter the legacy matching hold path.
drop function app_private.socialing_prepare_hold(app_private.socialing_matches,uuid[],timestamptz);

create or replace function app_private.friend_activity_view(a app_private.friend_group_activities,who uuid) returns jsonb
language sql stable set search_path='' as $$
  select app_private.friend_activity_view_before_activation(a,who)||jsonb_build_object(
    'mine',coalesce(a.proposer=who,false),'system',a.system_template is not null,
    'depositRequired',a.deposit_required,'commitmentStarted',a.chosen is not null and a.deposit_required,
    'experienceFlow',a.experience_match is not null)
$$;
