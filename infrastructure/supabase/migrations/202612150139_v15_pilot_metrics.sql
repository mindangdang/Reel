-- Preserve the V14 pilot endpoint and its denominators. V15 reports cohort-only counts.
create function public.v15_pilot_metrics(body jsonb) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare cohort uuid[]; since_at timestamptz; through_at timestamptz; result jsonb;
begin
  if not app_private.is_admin(auth.uid()) or app_private.mock()
    or (select environment from app_private.runtime)<>'production' then return '{}'::jsonb; end if;
  if jsonb_typeof(body) is distinct from 'object' or length(body::text)>2200
    or jsonb_typeof(body->'cohort') is distinct from 'array' then raise exception '파일럿 관찰 조건을 확인해 주세요.'; end if;
  cohort:=array(select distinct value::uuid from jsonb_array_elements_text(body->'cohort'));
  since_at:=(body->>'from')::timestamptz;
  through_at:=(body->>'through')::timestamptz;
  if cardinality(cohort) not between 4 and 24 or since_at is null or through_at is null
    or through_at<since_at or through_at>app_private.clock() or through_at-since_at>interval '90 days' then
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
    select u.* from app_private.v15_searches s join app_private.socialing_units u on s.unit=u.id
    where u.owner in (select uid from people) and u.partner in (select uid from people)
  ), observed as materialized (
    select o.*,r.opened_at,r.closed_at,t.outcome,t.released_at
    from app_private.v15_round_observations o join units u on u.id=o.unit
    join app_private.v15_rounds r on r.id=o.round and not r.synthetic
    left join app_private.v15_round_teams t on (t.round,t.unit)=(o.round,o.unit)
    where r.opened_at between since_at and through_at
  ), edges as materialized (
    select c.*,r.closed_at,
      app_private.v15_unanimous(c.round,c.a,c.id) accepted_a,app_private.v15_unanimous(c.round,c.b,c.id) accepted_b
    from app_private.v15_candidates c join observed r on (r.round,r.unit)=(c.round,c.a)
    join observed peer on (peer.round,peer.unit)=(c.round,c.b)
  ), exposures as (
    select o.round,o.unit,count(e.id) cards from observed o
    left join edges e on e.round=o.round and o.unit in(e.a,e.b) group by o.round,o.unit
  ), waits as (
    select extract(epoch from min(o.opened_at)-o.queued_at)/60.0 minutes
    from observed o join exposures e using(round,unit) where e.cards>0 group by o.unit,o.queued_at
  ), rooms as materialized (
    select distinct m.room,m.id,m.created_at from edges e
    join app_private.friend_group_matches m on m.id=e.match and m.created_at<=through_at where m.room is not null
  ), plans as materialized (
    select p.*,r.room group_room from rooms r
    join app_private.friend_group_activities a on a.experience_match=r.id
    join app_private.v7_proposals p on p.id=a.id and p.created_at<=through_at
  ), conversation as (
    select m.group_id,count(distinct m.author) authors,bool_or(parent.author<>m.author) replied,
      count(*) messages from rooms r join public.messages m on m.group_id=r.room
    left join public.messages parent on (parent.group_id,parent.id)=(r.room,m.reply_id)
    where m.author in (select uid from people) and m.created_at between r.created_at and through_at
    group by m.group_id
  ), escrows as materialized (
    select e.* from plans p join app_private.v15_escrow e on (p.id,p.version)=(e.proposal,e.version)
    where e.created_at<=through_at and e.person in (select uid from people)
  ), credits as (
    select u.uid,
      coalesce(sum(f.delta) filter(where f.source='earned' and f.created_at>=since_at),0) earned,
      coalesce(-sum(f.delta) filter(where f.source='search' and f.created_at>=since_at),0) spent,
      coalesce(sum(f.delta),0) balance
    from people u left join app_private.friend_points f
      on f.owner=u.uid and f.created_at<=through_at and f.synthetic is false group by u.uid
  )
  select jsonb_build_object(
    'eligiblePeople',(select count(*) from people),
    'window',jsonb_build_object('from',since_at,'through',through_at),
    'onboarding',jsonb_build_object(
      'eligiblePeopleCreated',(select count(*) from people p join auth.users u on u.id=p.uid
        where u.created_at between since_at and through_at),
      'invitations',(select count(*) from app_private.v15_team_onboarding_invites i
        where i.sender in(select uid from people) and i.created_at between since_at and through_at),
      'linkedTeams',(select count(*) from app_private.v15_team_onboarding_links l
        where l.linked_at between since_at and through_at and l.first_member in(select uid from people)
          and l.second_member in(select uid from people)),
      'teamsStarted',(select count(*) from units u where u.created_at between since_at and through_at),
      'teamsWithActivityAgreement',(select count(*) from units u
        where u.created_at between since_at and through_at and u.joined_at<=through_at
          and (select count(*) from app_private.v15_activity_choices a where a.unit=u.id)=2)),
    'matching',jsonb_build_object(
      'teamRounds',(select count(*) from exposures),
      'zeroCandidateTeamRounds',(select count(*) from exposures where cards=0),
      'candidateHistogram',(select coalesce(jsonb_object_agg(cards,n),'{}') from
        (select cards,count(*) n from exposures group by cards) h),
      'waitSample',(select count(*) from waits),
      'meanWaitMinutes',(select avg(minutes) from waits),
      'p50WaitMinutes',(select percentile_cont(.50) within group(order by minutes) from waits),
      'p95WaitMinutes',(select percentile_cont(.95) within group(order by minutes) from waits),
      'resolvedEdges',(select count(*) from edges where closed_at<=through_at),
      'agreedTeamEdges',(select coalesce(sum(accepted_a::int+accepted_b::int),0) from edges where closed_at<=through_at),
      'mutuallyAcceptedEdges',(select count(*) from edges where closed_at<=through_at and accepted_a and accepted_b),
      'matchedEdges',(select count(*) from rooms),
      'paidRematchTeamRounds',(select count(*) from observed where outcome='REMATCH' and released_at<=through_at),
      'unassignedTeamRounds',(select count(*) from observed where outcome='UNASSIGNED' and released_at<=through_at)),
    'engagement',jsonb_build_object(
      'rooms',(select count(*) from rooms),
      'roomsWithMultipleAuthors',(select count(*) from conversation where authors>1),
      'roomsWithReplies',(select count(*) from conversation where replied),
      'roomsWithMediaOrMission',(select count(distinct l.entity) from public.audit_logs l
        join rooms r on r.room=l.entity where l.actor in(select uid from people)
        and l.created_at between r.created_at and through_at
        and l.event in ('socialing_share_posted','socialing_mission_posted','socialing_photo_posted')),
      'roomsWithProposedPlan',(select count(distinct group_room) from plans),
      'roomsWithVerifiedMeeting',(select count(distinct group_room) from plans
        where status='CONFIRMED' and verified_at<=through_at),
      'expiredRooms',(select count(*) from rooms r join app_private.friend_group_engagement e on e.room=r.room
        where e.original_deadline<=through_at and e.state='EXPIRED'),
      'satisfactionCount',(select count(*) from app_private.socialing_feedback f join plans p
        on (p.id,p.version)=(f.appointment,f.version) where f.phase='satisfaction'
        and f.viewer in (select uid from people) and f.recorded_at<=through_at),
      'memories',(select count(*) from app_private.v15_memories m join plans p on p.id=m.proposal
        where m.share is not null and m.recorded_at<=through_at)),
    'credit',jsonb_build_object(
      'people',(select count(*) from credits),
      'earned',(select coalesce(sum(earned),0) from credits),
      'spentOnSearch',(select coalesce(sum(spent),0) from credits),
      'p50RecordedBalance',(select percentile_cont(.50) within group(order by balance) from credits),
      'escrows',(select count(*) from escrows),
      'escrowsSettled',(select count(*) from escrows where settled_at<=through_at),
      'escrowsReturned',(select count(*) from escrows where state='RETURNED' and settled_at<=through_at),
      'verifiedNoShows',(select count(*) from escrows where state='FORFEITED' and settled_at<=through_at)))
  into result;
  return result;
exception when invalid_text_representation or invalid_datetime_format or datetime_field_overflow then
  raise exception '파일럿 관찰 조건을 확인해 주세요.';
end $$;
revoke all on function public.v15_pilot_metrics(jsonb) from public,anon,authenticated;
grant execute on function public.v15_pilot_metrics(jsonb) to authenticated;
