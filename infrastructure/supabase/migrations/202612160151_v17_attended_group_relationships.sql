-- An archived room is only a relationship context when both people attended
-- a completed appointment in that room. Chat and group settings keep their own gates.
create function app_private.v17_group_coattendees(viewer_id uuid,counterpart_id uuid,room_id uuid) returns boolean
language sql stable set search_path='' as $$
  select coalesce(viewer_id<>counterpart_id and app_private.active(viewer_id) and app_private.active(counterpart_id)
    and not app_private.discovery_blocked(viewer_id,counterpart_id) and exists(
      select 1 from app_private.friend_group_activities a
      join app_private.v7_proposals p on p.id=a.id
      join app_private.v7_participants x on (x.proposal_id,x.user_id)=(p.id,viewer_id)
      join app_private.v7_participants y on (y.proposal_id,y.user_id)=(p.id,counterpart_id)
      where a.room=room_id and p.ends_at<=app_private.clock()
        and p.status='CONFIRMED'
        and app_private.v7_verified_attendee(p.id,viewer_id) and app_private.v7_verified_attendee(p.id,counterpart_id)
    ),false)
$$;

create or replace function app_private.matched_joint_allowed(who uuid,peer uuid,introduction_id uuid) returns boolean
language sql stable set search_path='' as $$
  select exists(
    select 1 from app_private.activity_introductions i
    where i.id=introduction_id and i.state='ACCEPTED'
      and ((i.sender,i.recipient)=(who,peer) or (i.recipient,i.sender)=(who,peer))
      and app_private.activity_introduction_readable(i,who)
      and case when i.scope='friend_group' then
        (app_private.friend_room_pair(who,peer,i.context_id) or app_private.v17_group_coattendees(who,peer,i.context_id))
        and app_private.friend_group_receive(peer)
        else app_private.activity_preference(peer) end
  )
$$;

create or replace function app_private.v82_people_scope(viewer uuid,target uuid,scope text,sid uuid) returns boolean
language sql stable set search_path='' as $$
  select case scope
    when 'matched' then app_private.matched_joint_allowed(viewer,target,sid)
    when 'friend_group' then
      (app_private.friend_room_pair(viewer,target,sid) or app_private.v17_group_coattendees(viewer,target,sid))
      and app_private.friend_group_receive(target)
    else app_private.v82_people_scope_before_friend_groups(viewer,target,scope,sid) end
$$;

create or replace function app_private.activity_introduction_readable(i app_private.activity_introductions,who uuid) returns boolean
language sql stable set search_path='' as $$
  select case i.scope
    when 'friend_group' then who in (i.sender,i.recipient) and case
      when i.state='ACCEPTED' then app_private.active(i.sender) and app_private.active(i.recipient)
        and not app_private.discovery_blocked(i.sender,i.recipient)
      else app_private.v82_people_scope(i.sender,i.recipient,'friend_group',i.context_id) end
    when 'recall' then who in (i.sender,i.recipient)
      and app_private.friend_recall_pair(i.context_id,i.sender,i.recipient)
      and (i.state='ACCEPTED' or app_private.activity_preference(i.recipient))
    else app_private.activity_introduction_readable_before_friend_groups(i,who) end
$$;

-- Co-attendance permits a response even after the original room closes.
create or replace function app_private.friend_expired_interest_visible(i app_private.activity_introductions,who uuid)
returns boolean language sql stable set search_path='' as $$
  select i.scope='friend_group' and i.state='PENDING' and who in (i.sender,i.recipient)
    and app_private.active(i.sender) and app_private.active(i.recipient)
    and not app_private.discovery_blocked(i.sender,i.recipient)
    and app_private.friend_group_receive(i.recipient)
    and not app_private.v17_group_coattendees(i.sender,i.recipient,i.context_id)
    and exists(select 1 from app_private.friend_group_engagement e where e.room=i.context_id
      and e.state<>'CLOSED' and i.created_at<coalesce(e.ended_at,greatest(e.deadline,e.next_check_at))
      and not app_private.friend_engagement_open(e.room)
      and app_private.member(i.sender,e.room) and app_private.member(i.recipient,e.room))
$$;

-- Keep the existing unavailable state when the original scope closes unless
-- the same pair still qualifies under the verified co-attendance gate.
create or replace function app_private.joint_request_view(r app_private.joint_experience_requests,who uuid)
returns jsonb language plpgsql stable set search_path='' as $$
declare item jsonb:=app_private.joint_request_view_before_engagement(r,who); gid uuid;
begin
  if item->>'state'='PENDING' then
    if r.discovery_scope='friend_group' then gid:=r.discovery_context;
    elsif r.discovery_scope='matched' then
      select i.context_id into gid from app_private.activity_introductions i
        where i.id=r.discovery_context and i.scope='friend_group';
    end if;
    if gid is not null and not app_private.friend_engagement_open(gid)
       and not coalesce(app_private.v82_people_scope(r.sender,r.recipient,r.discovery_scope,r.discovery_context),false) then
      return jsonb_set(item,'{state}','"UNAVAILABLE"'::jsonb);
    end if;
  end if;
  return item;
end $$;

-- Expose peers from this appointment only. Existing accepted chat IDs and the
-- existing scoped profile photo contract apply, with no new media grants.
alter function public.activity_connections(text,jsonb) set schema app_private;
alter function app_private.activity_connections(text,jsonb) rename to v17_activity_connections;
revoke all on function app_private.v17_activity_connections(text,jsonb) from public,anon,authenticated,service_role;
revoke all on function app_private.v17_group_coattendees(uuid,uuid,uuid) from public,anon,authenticated;

create function public.activity_connections(action text,body jsonb default '{}') returns jsonb
language plpgsql security definer set search_path='' as $$
declare who uuid:=auth.uid(); pid uuid;
begin
  if action is distinct from 'appointment_peers' then return app_private.v17_activity_connections(action,body); end if;
  if not coalesce(app_private.active(who),false) or jsonb_typeof(body) is distinct from 'object' or length(body::text)>150 then
    raise exception '만남 주소를 확인해 주세요.';
  end if;
  pid:=(body->>'id')::uuid;
  perform app_private.limit_action(who,'appointment_peers',90);
  return (select coalesce(jsonb_agg(jsonb_build_object('id',p.user_id,'nickname',p.nickname,
    'room',a.room,'photo',app_private.social_profile_photo(who,p.photo_path),
    'chatId',case when i.state='ACCEPTED' and app_private.activity_introduction_readable(i,who) then i.id end,
    'jointAllowed',coalesce(app_private.matched_joint_allowed(who,p.user_id,i.id),false),
    'canRequest',i.id is null and app_private.friend_group_receive(p.user_id))
    order by p.nickname,p.user_id),'[]')
    from app_private.friend_group_activities a join app_private.v7_proposals meeting on meeting.id=a.id
    join app_private.v7_participants peer on peer.proposal_id=a.id and peer.user_id<>who
    join public.profiles p on p.user_id=peer.user_id
    left join app_private.activity_introductions i
      on least(i.sender,i.recipient)=least(who,p.user_id) and greatest(i.sender,i.recipient)=greatest(who,p.user_id)
    where a.id=pid and meeting.ends_at<=app_private.clock() and meeting.status='CONFIRMED'
      and app_private.v7_verified_attendee(pid,who) and app_private.v7_verified_attendee(pid,p.user_id)
      and app_private.v17_group_coattendees(who,p.user_id,a.room));
end $$;
revoke all on function public.activity_connections(text,jsonb) from public,anon;
grant execute on function public.activity_connections(text,jsonb) to authenticated;
