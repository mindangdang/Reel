-- Optional feedback is private and bound to the agreed appointment version.
create table app_private.socialing_feedback (
  appointment uuid references app_private.v7_proposals on delete cascade,
  version int not null,
  viewer uuid references public.profiles on delete cascade,
  phase text not null check(phase in ('expectation','satisfaction')),
  rating smallint not null check(rating between 1 and 5),
  recorded_at timestamptz not null default app_private.clock(),
  primary key(appointment,version,viewer,phase)
);
alter table app_private.socialing_feedback enable row level security;
revoke all on app_private.socialing_feedback from public,anon,authenticated;

create function public.socialing_feedback(action text,body jsonb default '{}') returns jsonb
language plpgsql security definer set search_path='' as $$
declare who uuid:=auth.uid(); p app_private.v7_proposals; phase_name text;
  value int; existing int;
begin
  if action is null or action not in ('read','save') or not app_private.active(who)
    or jsonb_typeof(body) is distinct from 'object' or length(body::text)>400 then return null; end if;
  phase_name:=body->>'phase';
  if phase_name is null or phase_name not in ('expectation','satisfaction') then return null; end if;
  if action='save' then perform app_private.lock_state(); end if;
  select v.* into p from app_private.v7_proposals v join app_private.friend_group_activities a on a.id=v.id
    join app_private.v7_participants x on x.proposal_id=v.id and x.user_id=who
    where v.id=(body->>'id')::uuid and a.experience_match is not null
      and (phase_name='expectation' and app_private.friend_room(who,a.room)
        and v.status in ('CONSENT_PENDING','CONFIRMED') and app_private.clock()<v.starts_at
        or phase_name='satisfaction' and v.ends_at<=app_private.clock() and app_private.v7_verified_attendee(v.id,who));
  if p.id is null then return null; end if;
  if action='save' then
    if (body->>'version')::int is distinct from p.version then
      raise exception '최신 약속을 다시 열어 주세요.';
    end if;
    value:=(body->>'rating')::int;
    if value is null or value not between 1 and 5 then raise exception '1점부터 5점까지 선택해 주세요.'; end if;
    perform app_private.limit_action(who,'socialing_feedback',25);
    insert into app_private.socialing_feedback(appointment,version,viewer,phase,rating)
      values(p.id,p.version,who,phase_name,value)
      on conflict(appointment,version,viewer,phase) do update set rating=excluded.rating,recorded_at=excluded.recorded_at;
  end if;
  select f.rating into existing from app_private.socialing_feedback f
    where (f.appointment,f.version,f.viewer,f.phase)=(p.id,p.version,who,phase_name);
  return jsonb_build_object('version',p.version,'rating',existing);
exception when invalid_text_representation or numeric_value_out_of_range then
  raise exception '약속과 응답을 확인해 주세요.';
end $$;
revoke all on function public.socialing_feedback(text,jsonb) from public,anon,authenticated;
grant execute on function public.socialing_feedback(text,jsonb) to authenticated;

-- Expand the existing aggregate without changing historic denominators.
create or replace function public.socialing_pilot_metrics(body jsonb) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare cohort uuid[]; from_at timestamptz; through_at timestamptz; result jsonb;
begin
  if not app_private.is_admin(auth.uid()) or app_private.mock()
    or (select environment from app_private.runtime)<>'production' then return '{}'::jsonb; end if;
  if jsonb_typeof(body) is distinct from 'object' or length(body::text)>2200
    or jsonb_typeof(body->'cohort') is distinct from 'array' then raise exception '파일럿 관찰 조건을 확인해 주세요.'; end if;
  cohort:=array(select distinct value::uuid from jsonb_array_elements_text(body->'cohort'));
  from_at:=(body->>'from')::timestamptz;
  through_at:=(body->>'through')::timestamptz;
  if cardinality(cohort) not between 4 and 24 or from_at is null or through_at is null
    or through_at<from_at or through_at>app_private.clock() or through_at-from_at>interval '90 days' then
    raise exception '동의한 참가자와 최대 90일 관찰 기간을 확인해 주세요.';
  end if;

  with people as materialized (
    select p.uid from app_private.v12_pilot_members p where p.uid=any(cohort) and p.approved
      and exists(select 1 from public.identity_verifications i where i.user_id=p.uid and i.provider='portone_v2'
        and i.verified_at<=through_at)
      and exists(select 1 from app_private.v12_policy_acceptances a where a.uid=p.uid and a.accepted_at<=through_at)
      and not exists(select 1 from public.identity_verifications i where i.user_id=p.uid and i.provider='mock')
      and not exists(select 1 from public.face_verifications f where f.user_id=p.uid and f.provider='mock')
  ), units as materialized (
    select u.* from app_private.socialing_units u where u.created_at<=through_at
      and u.owner in (select uid from people) and (u.partner is null or u.partner in (select uid from people))
  ), queues as materialized (
    select u.id,u.created_at,person.uid,min(l.created_at) queued_at
    from units u join public.audit_logs l on l.entity=u.id and l.event='socialing_queued' and l.created_at<=through_at
    cross join lateral (values (u.owner),(u.partner)) person(uid)
    where person.uid is not null group by u.id,u.created_at,person.uid
  ), first_queues as (
    select distinct on (uid) uid,id,queued_at from queues order by uid,queued_at,id
  ), offered as materialized (
    select s.match,s.units,s.composition,m.room,m.created_at,e.activated_at,e.original_deadline,e.established_at
      from app_private.socialing_matches s join app_private.friend_group_matches m on m.id=s.match
      left join app_private.friend_group_engagement e on e.room=m.room
      where m.created_at between from_at and through_at
        and (select count(*) from app_private.friend_group_offers f where f.match=s.match)=4
        and not exists(select 1 from app_private.friend_group_offers f where f.match=s.match and f.uid not in (select uid from people))
  ), offer_waits as (
    select q.uid,extract(epoch from (min(o.created_at)-q.queued_at))/60.0 minutes
    from first_queues q left join offered o on q.id=any(o.units) and o.created_at>=q.queued_at
    where q.queued_at between from_at and through_at group by q.uid,q.queued_at
  ), group_conversation as (
    select o.room,count(distinct m.author) participants,
      bool_or(m.reply_id is not null and parent.author<>m.author) replies
    from offered o join public.messages m on m.group_id=o.room and m.kind='TEXT'
    left join public.messages parent on parent.group_id=m.group_id and parent.id=m.reply_id
    where m.author in (select uid from people) and m.created_at between o.activated_at and through_at
    group by o.room
  ), verified_visits as materialized (
    select x.user_id uid,p.id,p.verified_at
    from people u join app_private.v7_participants x on x.user_id=u.uid
    join app_private.v7_proposals p on (p.id,p.version)=(x.proposal_id,x.consent_version)
    cross join public.app_config c
    where p.status='CONFIRMED' and p.verified_at<=through_at
      and x.checked_at between p.verified_at-make_interval(mins=>c.overlap_minutes) and p.verified_at
      and not exists(select 1 from app_private.v7_mock_deposits d where (d.proposal_id,d.user_id,d.version)=(p.id,u.uid,p.version))
      and not exists(select 1 from app_private.v12_payments d
        where (d.proposal,d.person,d.version)=(p.id,u.uid,p.version) and d.channel_mode='TEST')
  ), first_meetings as materialized (
    select distinct on (q.uid) q.uid,q.id unit,v.id visit,v.verified_at
    from first_queues q join offered o on q.id=any(o.units) and o.created_at>=q.queued_at
    join app_private.friend_group_activities a on a.room=o.room and a.peer is null
    join verified_visits v on (v.id,v.uid)=(a.id,q.uid)
    where q.queued_at>=from_at and v.verified_at between q.queued_at and q.queued_at+interval '38 days'
    order by q.uid,v.verified_at,v.id
  ), new_contacts as (
    select f.uid,peer.uid peer,f.verified_at
    from first_meetings f join verified_visits peer on peer.id=f.visit and peer.uid<>f.uid
    join app_private.socialing_units u on u.id=f.unit
    where peer.uid is distinct from u.owner and peer.uid is distinct from u.partner
      and not exists(select 1 from verified_visits previous join verified_visits other on other.id=previous.id
        where previous.uid=f.uid and other.uid=peer.uid and previous.verified_at<f.verified_at)
  ), people_funnel as (
    select count(*) filter(where q.queued_at>=from_at) first_queued,
      count(*) filter(where q.queued_at>=from_at and q.queued_at+interval '38 days'<=through_at) observed_first_meeting,
      count(*) filter(where f.uid is not null and q.queued_at+interval '38 days'<=through_at) verified_first_meeting,
      count(*) filter(where f.verified_at+interval '30 days'<=through_at) observed_30_days,
      count(*) filter(where f.verified_at+interval '30 days'<=through_at and exists(
        select 1 from new_contacts n join verified_visits self on self.uid=n.uid
        join verified_visits peer on peer.id=self.id and peer.uid=n.peer
        where n.uid=f.uid and self.verified_at>n.verified_at and self.verified_at<=n.verified_at+interval '30 days')) met_new_contact_again,
      count(*) filter(where f.verified_at+interval '30 days'<=through_at and exists(
        select 1 from queues retry where retry.uid=f.uid and retry.id<>f.unit and retry.created_at>f.verified_at
          and retry.queued_at<=f.verified_at+interval '30 days')) joined_another_search
    from first_queues q left join first_meetings f on f.uid=q.uid
  ), appointments as materialized (
    select o.room,p.id,p.ends_at,p.verified_at,p.status,count(v.uid) as visits
    from offered o join app_private.friend_group_activities a on a.room=o.room and a.peer is null
    join app_private.v7_proposals p on p.friend_activity=a.id
    left join verified_visits v on v.id=p.id
    where p.created_at<=through_at
    group by o.room,p.id
  ), experience as materialized (
    select a.id,o.room,p.version,p.created_at,p.ends_at,p.status
      from offered o join app_private.friend_group_activities a on a.experience_match=o.match
      join app_private.v7_proposals p on p.id=a.id
      where p.created_at between from_at and through_at
      and not exists(select 1 from app_private.v7_mock_deposits d where d.proposal_id=p.id)
      and not exists(select 1 from app_private.v12_payments d where d.proposal=p.id and d.channel_mode='TEST')
  ), agreement as (
    select e.id,max(v.agreed_at) agreed_at
      from experience e join app_private.friend_engagement_agreements v on (v.activity,v.version)=(e.id,e.version)
      where v.agreed_at<=through_at and v.viewer in (select uid from people)
      group by e.id having count(*)=4
  ), payments as (
    select e.id,count(*) filter(where d.created_at<=through_at) started,
      count(*) filter(where d.paid_at<=through_at) paid
      from experience e join app_private.v12_payments d on (d.proposal,d.version)=(e.id,e.version)
      where d.channel_mode='LIVE' and d.person in (select uid from people) group by e.id
  ), matured_roster as (
    select e.id,v.user_id
    from experience e join app_private.v7_participants v on (v.proposal_id,v.consent_version)=(e.id,e.version)
    join payments p on p.id=e.id and p.paid=4
    where e.status='CONFIRMED' and e.ends_at<=through_at and v.status<>'WITHDRAWN'
  ), stages as (
    select o.composition,count(*) proposed,
      count(*) filter(where o.activated_at<=through_at) activated,
      count(*) filter(where o.original_deadline<=through_at) observed_original_window,
      count(*) filter(where o.original_deadline<=through_at and exists(select 1 from public.audit_logs l
        where l.entity=o.room and l.event='friend_engagement_agreed' and l.created_at<o.original_deadline)) agreed_in_original_window,
      count(*) filter(where exists(select 1 from appointments a where a.room=o.room and a.ends_at<=through_at
        and a.status='CONFIRMED')) scheduled_window_elapsed,
      count(*) filter(where o.established_at<=through_at and exists(select 1 from appointments a
        where a.room=o.room and a.verified_at<=through_at and a.visits>=2)) verified_first_meeting,
      count(*) filter(where o.established_at+interval '30 days'<=through_at) observed_30_days,
      count(*) filter(where o.established_at+interval '30 days'<=through_at and
        (select count(*) from appointments a where a.room=o.room and a.verified_at<=o.established_at+interval '30 days' and a.visits>=2)>1)
        met_again_in_30_days
    from offered o group by o.composition
  )
  select jsonb_build_object(
    'eligiblePeople',(select count(*) from people),
    'window',jsonb_build_object('from',from_at,'through',through_at),
    'peopleFunnel',(select to_jsonb(f) from people_funnel f),
    'invites',(select jsonb_build_object('owners',count(distinct u.owner) filter(where paired and u.created_at>=from_at),
      'created',count(*) filter(where paired and u.created_at>=from_at),
      'accepted',count(*) filter(where paired and u.created_at>=from_at and exists(select 1 from public.audit_logs l
        where l.entity=u.id and l.event='socialing_invite_accepted' and l.created_at<=through_at)),
      'queued',(select count(distinct q.id) from queues q where q.queued_at>=from_at)) from units u),
    'groups',(select coalesce(jsonb_agg(to_jsonb(s) order by s.composition),'[]') from stages s),
    'matching',jsonb_build_object(
      'observedFirstQueues',(select count(*) from offer_waits),
      'firstOffers',(select count(minutes) from offer_waits),
      'medianWaitMinutes',(select percentile_cont(0.5) within group(order by minutes) from offer_waits),
      'rematchRequests',(select count(*) from units u where u.rematched_at between from_at and through_at),
      'rematchRequestsWithOffer',(select count(*) from units u where u.rematched_at between from_at and through_at
        and exists(select 1 from offered o where u.id=any(o.units) and o.created_at>=u.rematched_at))),
    'conversation',(select jsonb_build_object('groupsWithMessages',count(*),
      'groupsWithMultipleAuthors',count(*) filter(where participants>=2),
      'groupsWithReplies',count(*) filter(where replies)) from group_conversation),
    'shares',(select count(*) from public.audit_logs l join offered o on o.room=l.entity
      where l.actor in (select uid from people) and l.event in ('socialing_share_posted','socialing_mission_posted','socialing_photo_posted')
        and l.created_at between from_at and through_at),
    'benefits',(select jsonb_build_object('issued',count(*),'redeemed',count(*) filter(where c.used_at<=through_at))
      from app_private.socialing_benefit_claims c join offered o on o.room=c.room
      join app_private.socialing_benefits b on b.id=c.benefit and not b.fixture where c.claimed_at between from_at and through_at),
    'experience',jsonb_build_object(
      'appointments',(select count(*) from experience),
      'defaultRecommendationChosen',(select count(*) from experience e where exists(select 1 from public.audit_logs l
        where l.entity=e.id and l.event='socialing_plan_default_selected' and l.created_at between from_at and through_at)),
      'revisions',(select count(*) from experience e join public.audit_logs l on l.entity=e.id
        where l.event='socialing_plan_revised' and l.created_at between from_at and through_at),
      'groupsWithAppointment',(select count(distinct room) from experience),
      'allAgreed',(select count(*) from agreement),
      'medianAgreementMinutes',(select percentile_cont(0.5) within group(order by
        extract(epoch from a.agreed_at-e.created_at)/60.0) from agreement a join experience e on e.id=a.id),
      'paymentStarted',(select coalesce(sum(started),0) from payments),
      'paid',(select coalesce(sum(paid),0) from payments),
      'fullyFunded',(select count(*) from payments where paid=4),
      'cancelled',(select count(*) from experience where status='CANCELLED' and ends_at<=through_at),
      'checkedIn',(select count(*) from verified_visits v join experience e on e.id=v.id),
      'observedAttendance',(select count(*) from matured_roster),
      'unverifiedAttendance',(select count(*) from matured_roster r where not exists(
        select 1 from verified_visits v where (v.id,v.uid)=(r.id,r.user_id))),
      'missionParticipants',(select count(distinct l.owner) from app_private.friend_points l join offered o on o.room=l.room
        where l.reason='mission' and l.delta>0 and l.owner in (select uid from people)
          and l.created_at between from_at and through_at),
      'feedback',(select coalesce(jsonb_object_agg(f.phase,jsonb_build_object('responses',f.responses,'mean',f.mean)),'{}')
        from (select r.phase,count(*) responses,round(avg(r.rating),2) mean
          from app_private.socialing_feedback r join experience e on (e.id,e.version)=(r.appointment,r.version)
          where r.viewer in (select uid from people) and r.recorded_at between from_at and through_at group by r.phase) f)
    ),
    'relationships',jsonb_build_object(
      'interestSent',(select count(*) from app_private.activity_introductions r
        where r.sender in (select uid from people) and r.recipient in (select uid from people)
          and r.created_at between from_at and through_at),
      'interestAccepted',(select count(*) from app_private.activity_introductions r
        where r.sender in (select uid from people) and r.recipient in (select uid from people)
          and r.created_at>=from_at and r.engagement_accepted_at<=through_at),
      'jointSent',(select count(*) from app_private.joint_experience_requests r
        join app_private.experience_cohorts c on c.id=r.cohort
        join app_private.experience_programs p on p.id=c.program and not p.fixture
        where r.sender in (select uid from people) and r.recipient in (select uid from people)
          and r.created_at between from_at and through_at),
      'jointAccepted',(select count(*) from app_private.joint_experience_requests r
        join app_private.experience_cohorts c on c.id=r.cohort
        join app_private.experience_programs p on p.id=c.program and not p.fixture
        where r.sender in (select uid from people) and r.recipient in (select uid from people)
          and r.created_at>=from_at and r.engagement_accepted_at<=through_at)),
    'reports',(select count(*) from public.reports r join offered o on o.room=r.target_group
      where r.reporter in (select uid from people) and r.created_at between from_at and through_at)
  ) into result;
  return result;
end $$;
revoke all on function public.socialing_pilot_metrics(jsonb) from public,anon,authenticated;
grant execute on function public.socialing_pilot_metrics(jsonb) to authenticated;
