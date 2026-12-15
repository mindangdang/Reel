-- Store only enumerated feedback. Production departure feedback is aggregated when the status changes.
create table app_private.v16_signup_sources (
  person uuid primary key references auth.users on delete cascade,
  source text not null check(source in ('friend','community','social','search','advertising','other')),
  recorded_at timestamptz not null default app_private.clock()
);
create table app_private.v16_departure_counts (
  month date not null,
  reason text not null check(reason in ('no_partner','wait','candidate_quality','reconsideration','conversation',
    'notifications','scheduling','meeting','credits','technical','safety','other','skipped')),
  total bigint not null default 1,
  primary key(month,reason)
);
alter table app_private.v16_signup_sources enable row level security;
alter table app_private.v16_departure_counts enable row level security;
revoke all on app_private.v16_signup_sources,app_private.v16_departure_counts from public,anon,authenticated;

create function app_private.v16_count_departure() returns trigger
language plpgsql set search_path='' as $$
declare reason text:=current_setting('find_friend.departure_reason',true);
begin
  if app_private.mock() or (select environment from app_private.runtime)<>'production'
    or exists(select 1 from public.identity_verifications where user_id=new.user_id and provider='mock')
    or exists(select 1 from public.face_verifications where user_id=new.user_id and provider='mock') then return null; end if;
  insert into app_private.v16_departure_counts(month,reason)
    values(date_trunc('month',app_private.clock() at time zone 'Asia/Seoul')::date,coalesce(nullif(reason,''),'skipped'))
    on conflict on constraint v16_departure_counts_pkey do update set total=v16_departure_counts.total+1;
  return null;
end $$;
revoke all on function app_private.v16_count_departure() from public,anon,authenticated;
create trigger v16_count_departure after update of status on public.private_user_data
  for each row when (old.status is distinct from new.status and new.status='DELETION_REQUESTED')
  execute function app_private.v16_count_departure();

alter function public.app_command(text,jsonb) set schema app_private;
alter function app_private.app_command(text,jsonb) rename to app_command_before_v16_feedback;
revoke all on function app_private.app_command_before_v16_feedback(text,jsonb) from public,anon,authenticated;
create function public.app_command(action text,body jsonb default '{}') returns jsonb
language plpgsql security definer set search_path='' as $$
declare who uuid:=auth.uid(); reason text:=body->>'reason'; source text:=body->>'source'; answer jsonb;
begin
  if action='v16_signup_source' then
    if who is null or not exists(select 1 from auth.users u where u.id=who and u.created_at>=app_private.clock()-interval '30 days')
      or jsonb_typeof(body) is distinct from 'object' or (body-'source')<>'{}'
      or source is null or source not in ('friend','community','social','search','advertising','other') then
      raise exception '가입 경로를 확인해 주세요.';
    end if;
    if not app_private.mock() and (select environment from app_private.runtime)='production' then
      insert into app_private.v16_signup_sources(person,source) values(who,source) on conflict do nothing;
    end if;
    return jsonb_build_object('ok',true);
  end if;
  if action='delete_request' then
    -- Unknown or omitted answers must not prevent processing account deletion.
    perform set_config('find_friend.departure_reason',case when reason in ('no_partner','wait','candidate_quality',
      'reconsideration','conversation','notifications','scheduling','meeting','credits','technical','safety','other')
      then reason else 'skipped' end,true);
    answer:=app_private.app_command_before_v16_feedback(action,body);
    perform set_config('find_friend.departure_reason','',true);
    return answer;
  end if;
  return app_private.app_command_before_v16_feedback(action,body);
end $$;
revoke all on function public.app_command(text,jsonb) from public,anon;
grant execute on function public.app_command(text,jsonb) to authenticated;

create index v16_moments_room_published on app_private.v16_moments(room,published_at) where published_at is not null;

create function public.v16_pilot_metrics(body jsonb) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare baseline jsonb:=public.v15_pilot_metrics(body);
  cohort uuid[]; since_at timestamptz; through_at timestamptz; additions jsonb;
begin
  if baseline='{}'::jsonb then return baseline; end if;
  cohort:=array(select distinct value::uuid from jsonb_array_elements_text(body->'cohort'));
  since_at:=(body->>'from')::timestamptz;
  through_at:=(body->>'through')::timestamptz;
  with people as materialized (
    select p.uid,u.created_at from app_private.v12_pilot_members p join auth.users u on u.id=p.uid
    where p.uid=any(cohort) and p.approved
      and exists(select 1 from public.identity_verifications i where i.user_id=p.uid and i.provider='portone_v2' and i.verified_at<=through_at)
      and exists(select 1 from app_private.v12_policy_acceptances a where a.uid=p.uid and a.accepted_at<=through_at)
      and not exists(select 1 from public.identity_verifications i where i.user_id=p.uid and i.provider='mock')
      and not exists(select 1 from public.face_verifications f where f.user_id=p.uid and f.provider='mock')
  ), units as materialized (
    select u.* from app_private.v15_searches s join app_private.socialing_units u on u.id=s.unit
    where u.owner in(select uid from people) and u.partner in(select uid from people)
  ), created as (
    select p.*, i.created_at as invited, l.linked_at as linked, u.joined_at as queued
    from people p
    left join lateral (select min(i.created_at) created_at from app_private.v15_team_onboarding_invites i
      where i.sender=p.uid and i.created_at between p.created_at and through_at) i on true
    left join lateral (select min(l.linked_at) linked_at from app_private.v15_team_onboarding_links l
      where p.uid in(l.first_member,l.second_member) and l.linked_at between p.created_at and through_at
      and (case when p.uid=l.first_member then l.second_member else l.first_member end) in(select uid from people)) l on true
    left join lateral (select min(u.joined_at) joined_at from units u where p.uid in(u.owner,u.partner)
      and u.joined_at between l.linked_at and through_at) u on true
    where p.created_at between since_at and through_at
  ), observed as materialized (
    select o.unit,o.round,o.queued_at,r.opened_at,t.outcome,t.released_at
    from app_private.v15_round_observations o join units u on u.id=o.unit
    join app_private.v15_rounds r on r.id=o.round and not r.synthetic
    left join app_private.v15_round_teams t on (t.round,t.unit)=(o.round,o.unit)
    where r.opened_at between since_at and through_at
  ), responses as (
    select s.unit,s.round,bool_and(s.submitted) and count(*)=2 as complete,
      bool_and(s.choices='{}') as empty
    from observed o join app_private.v15_responses s using(unit,round) group by s.unit,s.round
  ), edges as materialized (
    select e.*,o.opened_at,o.queued_at queued_a,p.queued_at queued_b
    from app_private.v15_candidates e join observed o on (o.round,o.unit)=(e.round,e.a)
    join observed p on (p.round,p.unit)=(e.round,e.b)
  ), rooms as materialized (
    select m.room,m.id,m.created_at,e.opened_at,s.units
    from edges e join app_private.friend_group_matches m on m.id=e.match
    join app_private.socialing_matches s on s.match=m.id
    where m.room is not null and m.created_at<=through_at
  ), milestones as (
    select r.room,r.created_at,r.opened_at,photos.first_photo,photos.authors,photos.mission,photos.replied,photos.cross_team_replied,
      chat.first_reply,plan.first_proposed,plan.first_confirmed,plan.verified,plan.direct
    from rooms r
    left join lateral (
      select min(m.published_at) first_photo,count(distinct m.author) authors,bool_or(m.mission is not null) mission,
        bool_or(reply.author<>m.author) replied,
        bool_or(not exists(select 1 from units u where u.id=any(r.units)
          and m.author in(u.owner,u.partner) and reply.author in(u.owner,u.partner))) filter(where reply.author is not null) cross_team_replied
      from app_private.v16_moments m
      left join public.messages reply on (reply.group_id,reply.reply_id)=(r.room,m.message) and reply.created_at<=through_at
        and reply.author in(select uid from people)
      where m.room=r.room and m.author in(select uid from people) and m.published_at between r.created_at and through_at
    ) photos on true
    left join lateral (
      select min(m.created_at) first_reply from public.messages m
      join public.messages parent on (parent.group_id,parent.id)=(m.group_id,m.reply_id)
      where m.group_id=r.room and m.created_at<=through_at and m.author<>parent.author
        and m.author in(select uid from people) and parent.author in(select uid from people)
    ) chat on true
    left join lateral (
      select min(p.created_at) first_proposed,
        min(confirmation.confirmed_at) first_confirmed,
        bool_or(p.verified_at<=through_at) verified,bool_or(a.direct_estimate is not null) direct
      from app_private.friend_group_activities a join app_private.v7_proposals p on p.id=a.id
      left join lateral (select min(l.created_at) confirmed_at from public.audit_logs l where l.entity=p.id
        and l.event='friend_group_activity_confirmed' and l.created_at<=through_at) confirmation on true
      where a.experience_match=r.id and p.created_at<=through_at
    ) plan on true
  )
  select jsonb_build_object(
    'activation',jsonb_build_object('started',(select count(*) from created),
      'invited',(select count(*) from created where invited is not null),
      'linked',(select count(*) from created where linked is not null),
      'queued',(select count(*) from created where queued is not null),
      'signupToInviteP50Minutes',(select percentile_cont(.5) within group(order by extract(epoch from invited-created_at)/60) from created),
      'inviteToLinkP50Minutes',(select percentile_cont(.5) within group(order by extract(epoch from linked-invited)/60) from created where linked>=invited),
      'linkToQueueP50Minutes',(select percentile_cont(.5) within group(order by extract(epoch from queued-linked)/60) from created),
      'sources',(select coalesce(jsonb_object_agg(source,n),'{}') from
        (select s.source,count(*) n from created p join app_private.v16_signup_sources s on s.person=p.uid
          where s.recorded_at<=through_at group by s.source) s)),
    'decisions',jsonb_build_object('complete',(select count(*) from responses where complete),
      'empty',(select count(*) from responses where complete and empty),
      'noResponse',(select count(*) from observed where outcome='NO_RESPONSE' and released_at<=through_at),
      'freeWait',(select count(*) from observed where outcome='UNASSIGNED' and released_at<=through_at),
      'paid',(select count(*) from observed where outcome='REMATCH' and released_at<=through_at),
      'distinctSelectedEdges',(select count(distinct e.id) from edges e join app_private.v15_responses s
        on s.round=e.round and s.unit in(e.a,e.b) and s.submitted and e.id=any(s.choices))),
    'relationship', (select jsonb_build_object('rooms',count(*),'photoRooms',count(first_photo),
      'multiPhotoAuthorRooms',count(*) filter(where authors>=2),'photoMissionRooms',count(*) filter(where mission),
      'photoReplyRooms',count(*) filter(where replied),'crossTeamPhotoReplyRooms',count(*) filter(where cross_team_replied),
      'photoConfirmedRooms',count(*) filter(where first_photo is not null and first_confirmed is not null),
      'photoVerifiedRooms',count(*) filter(where first_photo is not null and verified),
      'otherConfirmedRooms',count(*) filter(where first_photo is null and first_confirmed is not null),
      'otherVerifiedRooms',count(*) filter(where first_photo is null and verified),
      'directProposalRooms',count(*) filter(where direct),'proposedRooms',count(first_proposed),
      'exposureToAssignP50Minutes',percentile_cont(.5) within group(order by extract(epoch from created_at-opened_at)/60),
      'assignToReplyP50Minutes',percentile_cont(.5) within group(order by extract(epoch from first_reply-created_at)/60),
      'assignToPhotoP50Minutes',percentile_cont(.5) within group(order by extract(epoch from first_photo-created_at)/60),
      'assignToConfirmationP50Minutes',percentile_cont(.5) within group(order by extract(epoch from first_confirmed-created_at)/60))
      from milestones))
  into additions;
  return baseline||jsonb_build_object('v16',additions);
end $$;
revoke all on function public.v16_pilot_metrics(jsonb) from public,anon,authenticated;
grant execute on function public.v16_pilot_metrics(jsonb) to authenticated;

create function public.v16_departure_summary(first_month date,last_month date) returns jsonb
language plpgsql stable security definer set search_path='' as $$
begin
  if not app_private.is_admin(auth.uid()) or app_private.mock()
    or (select environment from app_private.runtime)<>'production' then return '{}'::jsonb; end if;
  if first_month is null or last_month is null or last_month<first_month or last_month-first_month>366 then
    raise exception '월별 조회 기간을 확인해 주세요.';
  end if;
  return (select coalesce(jsonb_object_agg(reason,total),'{}') from
    (select reason,sum(total) total from app_private.v16_departure_counts where month between first_month and last_month
      group by reason having sum(total)>=5) counts);
end $$;
revoke all on function public.v16_departure_summary(date,date) from public,anon,authenticated;
grant execute on function public.v16_departure_summary(date,date) to authenticated;
