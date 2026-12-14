create table app_private.v15_escrow (
  proposal uuid not null references app_private.v7_proposals on delete cascade,
  person uuid not null references public.profiles on delete cascade,
  version int not null,
  amount int not null check(amount between 1 and 100),
  state text not null default 'HELD' check(state in ('HELD','RETURNED','FORFEITED')),
  created_at timestamptz not null default app_private.clock(),
  settled_at timestamptz,
  settlement text,
  requested_at timestamptz,
  request_reason text,
  reviewed_at timestamptz,
  reviewer uuid references auth.users on delete set null,
  decision text check(decision in ('REFUND','CONFIRMED_ATTENDANCE','NO_SHOW')),
  review_evidence text,
  primary key(proposal,person,version),
  check((state='HELD')=(settled_at is null))
);
create index v15_escrow_open on app_private.v15_escrow(proposal,version) where state='HELD';
alter table app_private.v15_escrow enable row level security;
revoke all on app_private.v15_escrow from public,anon,authenticated;

create table app_private.v15_cancel_agreements (
  proposal uuid references app_private.v7_proposals on delete cascade,
  person uuid references public.profiles on delete cascade,
  version int not null,
  primary key(proposal,person,version)
);
alter table app_private.v15_cancel_agreements enable row level security;
revoke all on app_private.v15_cancel_agreements from public,anon,authenticated;

create function app_private.v15_credit_plan(pid uuid) returns boolean
language sql stable set search_path='' as $$
  select exists(select 1 from app_private.friend_group_activities a
    join app_private.socialing_matches s on s.match=a.experience_match where a.id=pid and s.v15)
$$;

create function app_private.v15_engagement_deadline() returns trigger language plpgsql set search_path='' as $$
declare cutoff timestamptz;
begin
  select s.latest_agreement into cutoff from app_private.socialing_matches s
    join app_private.friend_group_matches m on m.id=s.match where m.room=new.room and s.v15;
  if not found then return new; end if;
  new.max_extensions:=0;
  if tg_op='INSERT' then new.original_deadline:=least(new.original_deadline,cutoff); end if;
  if new.state in ('TRIAL','EXTENDED') then
    new.deadline:=least(new.deadline,cutoff);
    new.next_check_at:=greatest(new.activated_at,least(new.next_check_at,new.deadline));
  end if;
  return new;
end $$;
create trigger v15_engagement_deadline before insert or update of deadline on app_private.friend_group_engagement
  for each row execute function app_private.v15_engagement_deadline();

create function app_private.v15_safe_attendance_roster(p app_private.v7_proposals) returns boolean
language sql stable set search_path='' as $$
  select not exists(select 1 from app_private.v7_participants a
    join app_private.v7_participants b on b.proposal_id=a.proposal_id and a.user_id<b.user_id
    where a.proposal_id=p.id and a.status='JOINED' and b.status='JOINED'
      and (not app_private.active(a.user_id) or not app_private.active(b.user_id)
        or not app_private.socialing_safe_pair(a.user_id,b.user_id)))
$$;

create function app_private.v15_escrow_return(pid uuid,subject uuid,revision int,because text) returns boolean
language plpgsql set search_path='' as $$
declare hold app_private.v15_escrow; gid uuid;
begin
  perform app_private.lock_state();
  update app_private.v15_escrow set state='RETURNED',settled_at=app_private.clock(),settlement=because
    where (proposal,person,version)=(pid,subject,revision) and state in ('HELD','FORFEITED') returning * into hold;
  if not found then return false; end if;
  select a.room into gid from app_private.friend_group_activities a where a.id=pid;
  if not app_private.v15_credit_record(subject,'v15_release','v15_release:'||pid||':'||revision,hold.amount,pid,gid)
  then raise exception '크레딧 반환 내역을 확인해 주세요.'; end if;
  return true;
end $$;

create function app_private.v15_settle_revised_plan() returns trigger language plpgsql set search_path='' as $$
declare hold app_private.v15_escrow;
begin
  if new.version=old.version and new.status not in ('CANCELLED','INVALIDATED') then return new; end if;
  for hold in select * from app_private.v15_escrow e
    where e.proposal=old.id and e.version=old.version and e.state='HELD' order by person loop
    perform app_private.v15_escrow_return(hold.proposal,hold.person,hold.version,case when new.version<>old.version then 'REVISED'
      when old.status='CONSENT_PENDING' and old.expires_at<=app_private.clock() then 'EXPIRED' else 'CANCELLED' end);
  end loop;
  return new;
end $$;

create trigger v15_settle_revised_plan after update of version,status on app_private.v7_proposals
  for each row when (old.version<>new.version or old.status<>new.status) execute function app_private.v15_settle_revised_plan();

create function app_private.v15_cancel_revoked_consent() returns trigger language plpgsql set search_path='' as $$
begin
  if exists(select 1 from app_private.v7_proposals p join app_private.v15_escrow e
    on (p.id,p.version)=(e.proposal,e.version) where p.id=old.activity and p.version=old.version
    and p.status='CONSENT_PENDING' and e.state='HELD') then
    perform app_private.friend_commitment_cancel(old.activity);
  end if;
  return old;
end $$;
create trigger v15_cancel_revoked_consent after delete on app_private.friend_engagement_agreements
  for each row execute function app_private.v15_cancel_revoked_consent();

-- The existing processor still handles every historical cash deposit.
create or replace function app_private.v12_payment_eligible(who uuid,p app_private.v7_proposals) returns boolean
language sql stable set search_path='' as $$
  select coalesce(app_private.v12_member(who) and app_private.active(who)
    and not app_private.v15_credit_plan(p.friend_activity)
    and app_private.friend_commitment_available(who,p)
    and app_private.v7_safe_roster(who,p)
    and exists(select 1 from app_private.v7_venues v where v.id=p.venue and v.enabled)
    and ((p.friend_activity is not null and exists(select 1 from app_private.friend_group_activities a
        where a.id=p.friend_activity
          and (a.experience_match is null or p.status='CONFIRMED' or app_private.socialing_plan_ready(p,a.room))
          and app_private.friend_activity_visible(a,who) and app_private.friend_intro_complete(who,a.room)))
      or (p.pilot_direct_deposit and who in (p.host,p.direct_peer))),false)
$$;

create function app_private.v15_commitment_view(who uuid,p app_private.v7_proposals,a app_private.friend_group_activities) returns jsonb
language sql stable set search_path='' as $$
  select jsonb_build_object('venue',case when safety.ok and m.status<>'WITHDRAWN' then v.label end,
    'address',case when safety.ok and m.status<>'WITHDRAWN' then v.address end,
    'status',case when e.settlement='EXPIRED' then 'EXPIRED' else app_private.v7_status(p) end,
    'startsAt',p.starts_at,'deadline',p.expires_at,'minimum',p.min_people,
    'funded',(select count(*) from app_private.v15_escrow h where (h.proposal,h.version)=(p.id,p.version)),
    'amount',coalesce(e.amount,app_private.v15_credit_value('v15_deposit')),'balance',app_private.friend_points_balance(who),
    'mock',app_private.mock(),'creditMode',true,'experienceFlow',true,'version',p.version,
    'eligible',m.status='INVITED',
    'cancelCount',(select count(*) from app_private.v15_cancel_agreements z where (z.proposal,z.version)=(p.id,p.version)),
    'cancelAgreed',exists(select 1 from app_private.v15_cancel_agreements z where (z.proposal,z.person,z.version)=(p.id,who,p.version)),
    'canCancel',safety.ok and m.status in ('INVITED','JOINED') and t.now<p.starts_at
      and p.status in ('CONSENT_PENDING','CONFIRMED')
      and not exists(select 1 from app_private.v7_participants checked where checked.proposal_id=p.id and checked.checked_at is not null),
    'canWithdraw',safety.ok and m.status in ('INVITED','JOINED') and m.checked_at is null and t.now<p.starts_at
      and p.status in ('CONSENT_PENDING','CONFIRMED'),
    'canDeposit',safety.ok and m.status='INVITED' and e.proposal is null
      and p.status='CONSENT_PENDING' and t.now<p.expires_at and app_private.socialing_plan_ready(p,a.room),
    'canCheckIn',coalesce(safety.ok and v.enabled and e.state='HELD' and (app_private.v7_card(who,p)->'canCheckIn')='true',false),
    'canDispute',coalesce(p.status='CONFIRMED' and e.state in ('HELD','FORFEITED') and
      ((e.decision is null and e.requested_at is null and (not safety.ok or t.now>t.closes))
        or (e.decision='NO_SHOW' and (e.requested_at is null or e.requested_at<=e.reviewed_at)
          and t.now<=e.reviewed_at+interval '7 days')),false),
    'checkInOpens',p.starts_at-make_interval(mins=>c.checkin_before),'checkInCloses',t.closes,
    'deposit',case when e.state='RETURNED' then 'REFUNDED' when e.state='FORFEITED' then null
      when e.state='HELD' and p.status='CONFIRMED' and (t.now>t.closes or not safety.ok) then 'UNDER_REVIEW'
      when e.state='HELD' then 'HELD' end,
    'creditForfeited',coalesce(e.state='FORFEITED',false),
    'pointsEarned',(select f.delta from app_private.friend_points f where f.owner=who and f.dedupe='v15_attended:'||p.id),
    'attendance',case when m.checked_at is not null then 'GPS' when e.decision='CONFIRMED_ATTENDANCE' then 'OPERATOR' end,
    'review',case when e.requested_at is not null and (e.reviewed_at is null or e.requested_at>e.reviewed_at) then 'OPEN'
      when e.decision='NO_SHOW' then 'REJECTED' else e.decision end,
    'moderationNote',case when e.decision='NO_SHOW' then e.review_evidence end)
  from app_private.v7_participants m join app_private.v7_venues v on v.id=p.venue
  cross join public.app_config c
  left join app_private.v15_escrow e on (e.proposal,e.person,e.version)=(p.id,who,p.version)
  cross join lateral (select app_private.clock() as now,p.starts_at+make_interval(mins=>c.checkin_after) as closes) t
  cross join lateral (select app_private.friend_activity_visible(a,who) and app_private.v7_safe_roster(who,p)
    and not exists(select 1 from unnest(app_private.v7_members(p.id,true)) person
      where person<>who and not app_private.socialing_safe_pair(person,who)) as ok) safety
  where (m.proposal_id,m.user_id)=(p.id,who)
$$;

create function app_private.v15_credit_deposit(who uuid,p app_private.v7_proposals,a app_private.friend_group_activities) returns void
language plpgsql set search_path='' as $$
declare amount int:=app_private.v15_credit_value('v15_deposit'); roster uuid[]:=app_private.v7_members(p.id,true); member_id uuid;
begin
  if exists(select 1 from app_private.v15_escrow h
    where (h.proposal,h.person,h.version)=(p.id,who,p.version) and h.state='HELD') then return; end if;
  if (app_private.v15_commitment_view(who,p,a)->'canDeposit') is distinct from 'true'::jsonb
    or cardinality(roster)<>p.min_people or not who=any(roster)
    or exists(select 1 from unnest(roster) x where not app_private.friend_activity_visible(a,x)
      or not app_private.friend_commitment_available(x,p)) then
    raise exception '최신 약속과 모든 참가자의 동의를 확인해 주세요.';
  end if;
  if not app_private.v15_credit_record(who,'v15_deposit','v15_deposit:'||p.id||':'||p.version,-amount,p.id,a.room)
  then raise exception '크레딧 예치 내역을 확인해 주세요.'; end if;
  insert into app_private.v15_escrow(proposal,person,version,amount) values(p.id,who,p.version,amount);
  if (select count(*) from app_private.v15_escrow e where (e.proposal,e.version)=(p.id,p.version)
    and e.state='HELD' and e.person=any(roster))<>p.min_people then return; end if;
  update app_private.v7_participants set status='JOINED',consent_version=p.version where proposal_id=p.id and user_id=any(roster);
  update app_private.v7_proposals set status='CONFIRMED' where id=p.id;
  update app_private.friend_group_activities set state='CONFIRMED' where id=a.id;
  update app_private.friend_group_ballots set confirmed=true where activity=a.id and uid=any(roster);
  foreach member_id in array roster loop
    perform app_private.notice(member_id,'약속이 확정됐어요','활동 화면에서 시간과 장소, 체크인 방법을 확인해 주세요.','/my-group?activity='||a.id);
  end loop;
  perform app_private.event(who,'friend_group_activity_confirmed',a.id);
end $$;

create function app_private.v15_review_attendance(who uuid,p app_private.v7_proposals,body jsonb) returns boolean
language plpgsql set search_path='' as $$
declare hold app_private.v15_escrow; subject uuid:=(body->>'person')::uuid; verdict text:=body->>'decision';
  evidence text:=btrim(body->>'evidence'); t timestamptz:=app_private.clock();
begin
  if not (app_private.is_admin(who) or app_private.v12_admin(who)) then raise exception '관리자 권한이 필요해요.'; end if;
  select * into hold from app_private.v15_escrow where (proposal,person,version)=(p.id,subject,p.version);
  if hold.person is null or hold.person=who or hold.state='RETURNED' or p.status<>'CONFIRMED'
    or t<=(select p.starts_at+make_interval(mins=>checkin_after) from public.app_config)
    or (hold.decision is not null and (hold.requested_at is null or hold.requested_at<=hold.reviewed_at))
  then return false; end if;
  if verdict='NO_SHOW' then
    if length(coalesce(evidence,'')) not between 12 and 500 or hold.requested_at is null
      or not app_private.v15_safe_attendance_roster(p)
      or (select count(*) from app_private.v7_participants m where m.proposal_id=p.id and m.user_id<>subject
        and m.consent_version=p.version and m.checked_at is not null)<2
    then raise exception '당사자의 설명과 독립 참석 증거를 확인해 주세요.'; end if;
  elsif verdict is null or verdict not in ('REFUND','CONFIRMED_ATTENDANCE') then
    raise exception '참석 검토 결정을 확인해 주세요.';
  end if;
  update app_private.v15_escrow set decision=verdict,reviewed_at=greatest(t,hold.requested_at),reviewer=who,review_evidence=left(evidence,500),
    state=case when verdict='NO_SHOW' then 'FORFEITED' else hold.state end,
    settlement=case when verdict='NO_SHOW' then 'VERIFIED_NO_SHOW' else hold.settlement end,
    settled_at=case when verdict='NO_SHOW' then t else hold.settled_at end
    where (proposal,person,version)=(p.id,subject,p.version);
  if verdict in ('REFUND','CONFIRMED_ATTENDANCE') then
    perform app_private.v15_escrow_return(p.id,subject,p.version,verdict);
  end if;
  perform app_private.event(who,'friend_group_attendance_reviewed',p.id);
  perform app_private.notice(subject,'참석 심사가 처리됐어요','활동 화면에서 내 참석과 크레딧 기록을 확인해 주세요.','/my-group?activity='||p.id);
  return true;
end $$;

alter function public.friend_commitment(text,jsonb) set schema app_private;
alter function app_private.friend_commitment(text,jsonb) rename to friend_commitment_v14;
create function public.friend_commitment(action text,body jsonb default '{}') returns jsonb
language plpgsql security definer set search_path='' as $$
declare who uuid:=auth.uid(); p app_private.v7_proposals; a app_private.friend_group_activities; view_data jsonb;
  pid uuid; t timestamptz:=app_private.clock(); result jsonb;
begin
  if jsonb_typeof(body) is distinct from 'object' or length(body::text)>2200 then
    raise exception '약속 정보를 확인해 주세요.';
  end if;
  if action='review_queue' and (app_private.is_admin(who) or app_private.v12_admin(who)) then
    result:=app_private.friend_commitment_v14(action,body);
    return coalesce(result,'[]')||(select coalesce(jsonb_agg(to_jsonb(q)),'[]') from (
      select e.proposal as activity,e.person,e.request_reason as "reviewReason",e.requested_at as "requestedAt",
        proposal.starts_at as "startsAt",activity.title,u.nickname as name,app_private.mock() as mock,true as "creditMode"
      from app_private.v15_escrow e
      join app_private.v7_proposals proposal on (proposal.id,proposal.version)=(e.proposal,e.version)
      join app_private.friend_group_activities activity on activity.id=proposal.friend_activity
      join public.profiles u on u.user_id=e.person
      cross join public.app_config c
      where proposal.status='CONFIRMED' and e.state in ('HELD','FORFEITED')
        and (e.reviewed_at is null or e.requested_at>e.reviewed_at)
        and app_private.clock()>proposal.starts_at+make_interval(mins=>c.checkin_after)
      order by e.requested_at nulls last,proposal.starts_at limit 100) q);
  end if;
  if action not in ('status','deposit','cancel','withdraw','checkin','challenge','dispute','review') then
    return app_private.friend_commitment_v14(action,body);
  end if;
  pid:=(body->>'id')::uuid;
  if not app_private.v15_credit_plan(pid) then return app_private.friend_commitment_v14(action,body); end if;
  if not app_private.active(who) then raise exception '가입 및 인증을 완료해 주세요.'; end if;
  if action<>'status' then
    perform app_private.lock_state();
    perform app_private.limit_action(who,'v15_commitment_'||action,case when action in ('challenge','checkin') then 8 else 30 end);
  end if;
  select * into p from app_private.v7_proposals where id=pid;
  select * into a from app_private.friend_group_activities where id=pid;
  if p.id is null then return null; end if;
  if action='review' then return to_jsonb(app_private.v15_review_attendance(who,p,body)); end if;
  view_data:=app_private.v15_commitment_view(who,p,a);
  if action='status' then return view_data; end if;
  if view_data is null or (body->>'version')::int is distinct from p.version then
    raise exception '최신 약속과 참가 조건을 확인해 주세요.';
  end if;
  if action='deposit' and body->'agreed'='true'::jsonb then
    perform app_private.v15_credit_deposit(who,p,a);
  elsif action='cancel' and view_data->'canCancel'='true'::jsonb then
    if body->'agreed'='false'::jsonb then
      delete from app_private.v15_cancel_agreements z where (z.proposal,z.person,z.version)=(p.id,who,p.version);
    else
      insert into app_private.v15_cancel_agreements values(p.id,who,p.version) on conflict do nothing;
      if (select count(*) from app_private.v15_cancel_agreements z where (z.proposal,z.version)=(p.id,p.version))=p.min_people then
        perform app_private.friend_commitment_cancel(p.id);
      elsif found and (view_data->>'cancelCount')::int=0 then
        perform app_private.notice(m.user_id,'약속 취소 요청이 있어요','그룹 약속 화면에서 조건을 확인하고 응답해 주세요.','/my-group?activity='||p.id)
          from app_private.v7_participants m where m.proposal_id=p.id and m.user_id<>who and m.status in ('INVITED','JOINED');
      end if;
    end if;
  elsif action='withdraw' and view_data->'canWithdraw'='true'::jsonb then
    if p.status='CONFIRMED' and exists(select 1 from app_private.v7_participants m
      where m.proposal_id=p.id and m.checked_at is not null) then raise exception '참석이 시작된 약속은 취소할 수 없어요.'; end if;
    perform app_private.friend_commitment_cancel(p.id);
  elsif action in ('challenge','checkin') then
    if view_data->>'attendance' is not null then return jsonb_build_object('status','CHECKED_IN'); end if;
    if view_data->'canCheckIn' is distinct from 'true'::jsonb then raise exception '현재 체크인할 수 없어요.'; end if;
    result:=app_private.v7_checkin(who,p,action,body);
    if result->>'status'='CHECKED_IN' then perform app_private.v15_escrow_return(p.id,who,p.version,'GPS'); end if;
    return result;
  elsif action='dispute' and view_data->'canDispute'='true'::jsonb and length(btrim(body->>'reason')) between 1 and 500 then
    update app_private.v15_escrow set requested_at=greatest(t,reviewed_at+interval '1 microsecond'),request_reason=btrim(body->>'reason')
      where (proposal,person,version)=(p.id,who,p.version);
    perform app_private.event(who,'friend_group_attendance_disputed',p.id);
  else
    raise exception '현재 약속 상태를 다시 확인해 주세요.';
  end if;
  select * into p from app_private.v7_proposals where id=pid;
  return app_private.v15_commitment_view(who,p,a);
exception when data_exception then raise exception '약속 정보를 확인해 주세요.';
end $$;

create function app_private.v15_close_unsafe_room() returns trigger
language plpgsql security definer set search_path='' as $$
declare first_person uuid; other_person uuid; target_room uuid; gid uuid; pid uuid; hold app_private.v15_escrow;
  t timestamptz:=app_private.clock();
begin
  if tg_table_name='user_blocks' then
    first_person:=new.blocker;
    other_person:=new.blocked;
  else
    if new.status='DISMISSED' then return new; end if;
    first_person:=new.reporter;
    other_person:=new.target_user;
    target_room:=new.target_group;
  end if;
  if first_person is null or (other_person is null and target_room is null) then return new; end if;
  perform app_private.lock_state();
  for gid in select m.room from app_private.friend_group_matches m join app_private.socialing_matches s on s.match=m.id
    where s.v15 and m.state='ACTIVE' and app_private.member(first_person,m.room)
      and (target_room=m.room or target_room is null and app_private.member(other_person,m.room)) order by m.room loop
    for pid in select p.id from app_private.v7_proposals p join app_private.friend_group_activities a on a.id=p.friend_activity
      where a.room=gid and (p.status='CONSENT_PENDING' or p.status='CONFIRMED' and p.ends_at>t)
        and not exists(select 1 from app_private.v7_participants v where v.proposal_id=p.id and v.checked_at is not null)
      order by p.id loop
      perform app_private.friend_commitment_cancel(pid);
    end loop;
    for hold in select h.* from app_private.v15_escrow h join app_private.friend_group_activities a on a.id=h.proposal
      where a.room=gid and h.state='HELD' order by h.proposal,h.person loop
      perform app_private.v15_escrow_return(hold.proposal,hold.person,hold.version,'SAFETY');
    end loop;
    update app_private.friend_group_queue set state='IDLE',match=null where match in
      (select m.id from app_private.friend_group_matches m where m.room=gid);
    update app_private.friend_group_matches set state='CLOSED',expires_at=t where room=gid and state='ACTIVE';
    update public.groups set status='EXPIRED' where id=gid and status in ('ACTIVE','MEETING_SCHEDULED','VERIFIED');
    perform app_private.event(null,'v15_group_closed_for_safety',gid);
  end loop;
  return new;
end $$;
create trigger v15_close_room_on_block after insert on public.user_blocks
  for each row execute function app_private.v15_close_unsafe_room();
create trigger v15_close_room_on_report after insert on public.reports
  for each row execute function app_private.v15_close_unsafe_room();

create function app_private.v15_commitment_maintenance() returns void
language plpgsql set search_path='' as $$
declare hold app_private.v15_escrow; t timestamptz:=app_private.clock();
begin
  perform app_private.lock_state();
  for hold in select e.* from app_private.v15_escrow e join app_private.v7_proposals p on (p.id,p.version)=(e.proposal,e.version)
    cross join public.app_config c
    where e.state='HELD' and p.status='CONFIRMED' and e.reviewed_at is null
      and (not app_private.v15_safe_attendance_roster(p)
        or e.requested_at is null and t>p.starts_at+make_interval(mins=>c.checkin_after)+interval '72 hours')
    order by p.starts_at,e.person limit 200 loop
    perform app_private.v15_escrow_return(hold.proposal,hold.person,hold.version,'UNCERTAIN_ATTENDANCE');
  end loop;
end $$;

select cron.schedule('dongne-v15-commitments','* * * * *','select app_private.v15_commitment_maintenance()');

revoke all on function app_private.v15_engagement_deadline(),
  app_private.v15_safe_attendance_roster(app_private.v7_proposals),app_private.v15_credit_plan(uuid),app_private.v15_escrow_return(uuid,uuid,int,text),
  app_private.v15_settle_revised_plan(),app_private.v15_cancel_revoked_consent(),
  app_private.v15_commitment_view(uuid,app_private.v7_proposals,app_private.friend_group_activities),
  app_private.v15_credit_deposit(uuid,app_private.v7_proposals,app_private.friend_group_activities),
  app_private.v15_review_attendance(uuid,app_private.v7_proposals,jsonb),
  app_private.v15_commitment_maintenance(),app_private.v15_close_unsafe_room(),app_private.friend_commitment_v14(text,jsonb),
  public.friend_commitment(text,jsonb) from public,anon,authenticated;
grant execute on function public.friend_commitment(text,jsonb) to authenticated;
