-- Invite scopes distinguish onboarding pair formation from ordinary friendship.
alter table app_private.v15_team_onboarding_invites add column onboarding_team boolean not null default false;
drop index app_private.v15_team_one_pending_invite;
create unique index v15_team_one_pending_invite on app_private.v15_team_onboarding_invites(sender)
  where state='PENDING' and not onboarding_team;

-- At most one current onboarding pair per person and two seats per existing link.
-- This reserves partners without starting an activity or a matching round.
create table app_private.native_team_members (
  person uuid primary key references public.profiles on delete cascade,
  link uuid not null references app_private.v15_team_onboarding_links on delete cascade,
  slot smallint not null check(slot in (1,2)),
  unique(link,slot)
);
alter table app_private.native_team_members enable row level security;
revoke all on app_private.native_team_members from public,anon,authenticated,service_role;

create function app_private.v174_release_onboarding_team() returns trigger
language plpgsql set search_path='' as $$
begin
  delete from app_private.native_team_members where link=new.id;
  return null;
end $$;
create trigger v174_release_onboarding_team after update of disconnected_at on app_private.v15_team_onboarding_links
  for each row when (new.disconnected_at is not null and old.disconnected_at is null)
  execute function app_private.v174_release_onboarding_team();

create function app_private.v174_close_deleted_account_offers() returns trigger
language plpgsql set search_path='' as $$
begin
  update app_private.v15_team_onboarding_links set disconnected_at=app_private.clock()
    where id=(select link from app_private.native_team_members where person=new.user_id)
      and disconnected_at is null;
  update app_private.v15_team_onboarding_invites set state='CANCELLED'
    where sender=new.user_id and onboarding_team and state='PENDING';
  return null;
end $$;
create trigger v174_close_deleted_account_offers after update of status on public.private_user_data
  for each row when (new.status='DELETION_REQUESTED' and old.status is distinct from new.status)
  execute function app_private.v174_close_deleted_account_offers();

create function app_private.v174_team_state(who uuid) returns jsonb
language sql stable set search_path='' as $$
  select jsonb_build_object('version',1,
    'team',(select jsonb_build_object('id',l.id,'partnerId',peer.person,'linkedAt',l.linked_at)
      from app_private.native_team_members a join app_private.native_team_members peer on peer.link=a.link and peer.slot<>a.slot
      join app_private.v15_team_onboarding_links l on l.id=a.link
      where a.person=who and app_private.v15_pair_linked(who,peer.person)),
    'invites',(select coalesce(jsonb_agg(jsonb_build_object('id',i.id,'state',
      case when i.state='PENDING' and i.expires_at<=app_private.clock() then 'EXPIRED' else i.state end,
      'expiresAt',i.expires_at) order by i.created_at desc,i.id desc),'[]')
      from (select id,state,expires_at,created_at from app_private.v15_team_onboarding_invites
        where sender=who and onboarding_team order by created_at desc,id desc limit 20) i))
$$;

create function app_private.v174_accept_team(who uuid, bearer text) returns jsonb
language plpgsql set search_path='' as $$
declare i app_private.v15_team_onboarding_invites; link_id uuid; t timestamptz:=app_private.clock();
begin
  -- The same transaction lock governs team, matching and block mutations.
  perform app_private.lock_state();
  if app_private.v15_enabled() and app_private.active(who) and bearer ~ '^[a-f0-9]{64}$' then
    select * into i from app_private.v15_team_onboarding_invites
      where onboarding_team and token_hash=extensions.digest(bearer,'sha256');
  end if;
  if i.id is null or not app_private.active(i.sender)
    or i.sender=who or not app_private.socialing_safe_pair(who,i.sender) then
    raise exception using errcode='PT404',message='Invitation unavailable',detail='invite_state:unavailable';
  end if;
  if i.state='ACCEPTED' and i.respondent=who and exists(
    select 1 from app_private.native_team_members a join app_private.native_team_members b
      on a.link=b.link where a.person=who and b.person=i.sender) then
    return app_private.v174_team_state(who)||jsonb_build_object('acceptedInviteId',i.id,'duplicate',true);
  end if;
  if i.state='PENDING' and i.expires_at<=t or i.state='EXPIRED' then
    raise exception using errcode='PT410',message='Invitation expired',detail='invite_state:expired';
  elsif i.state='CANCELLED' then
    raise exception using errcode='PT410',message='Invitation cancelled',detail='invite_state:cancelled';
  elsif i.state<>'PENDING' then
    raise exception using errcode='PT409',message='Invitation consumed',detail='invite_state:consumed';
  end if;
  if exists(select 1 from app_private.native_team_members where person in (who,i.sender))
    or app_private.socialing_open(who) or app_private.socialing_open(i.sender) then
    raise exception using errcode='PT409',message='A team already exists',detail='team_conflict';
  end if;
  perform app_private.limit_action(who,'v15_team_onboarding',20);
  link_id:=app_private.v15_link_friends(who,i.sender);
  insert into app_private.native_team_members values
    (least(who,i.sender),link_id,1),(greatest(who,i.sender),link_id,2);
  update app_private.v15_team_onboarding_invites set respondent=who,state='ACCEPTED' where id=i.id;
  update app_private.v15_team_onboarding_invites set
    state=case when expires_at<=t then 'EXPIRED' else 'CANCELLED' end
    where sender in (who,i.sender) and state='PENDING' and onboarding_team;
  perform app_private.event(who,'v15_team_linked',i.id);
  return app_private.v174_team_state(who)||jsonb_build_object('acceptedInviteId',i.id,'duplicate',false);
end $$;

create function public.native_team_v1(action text,body jsonb default '{}') returns jsonb
language plpgsql security definer set search_path='' as $$
declare who uuid:=auth.uid(); i app_private.v15_team_onboarding_invites; bearer text; wanted uuid;
  link_id uuid; t timestamptz:=app_private.clock();
begin
  if not app_private.v15_enabled() or not coalesce(app_private.active(who),false) then
    raise insufficient_privilege; end if;
  if jsonb_typeof(body) is distinct from 'object' or octet_length(body::text)>512 then
    raise exception using errcode='22023',message='Invalid invitation request'; end if;
  if action='status' then return app_private.v174_team_state(who); end if;
  perform app_private.lock_state();
  if not app_private.active(who) then raise insufficient_privilege; end if;
  if action='accept' then
    bearer:=body->>'token';
    if bearer ~ '^[a-f0-9]{64}$' then
      select * into i from app_private.v15_team_onboarding_invites where token_hash=extensions.digest(bearer,'sha256');
    end if;
    if i.id is not null and not i.onboarding_team then
      if not app_private.active(i.sender) or not app_private.socialing_safe_pair(who,i.sender)
        or i.state='ACCEPTED' and i.respondent=who and not app_private.v15_pair_linked(who,i.sender) then
        raise exception using errcode='PT404',message='Invitation unavailable',detail='invite_state:unavailable';
      end if;
      perform public.v15_team_onboarding('accept',body);
      return app_private.v174_team_state(who)||jsonb_build_object('acceptedInviteId',i.id,'duplicate',i.state='ACCEPTED');
    end if;
    return app_private.v174_accept_team(who,bearer);
  end if;
  if action in ('issue','reissue') then
    bearer:=body->>'token';
    if bearer is null or bearer !~ '^[a-f0-9]{64}$' then
      raise exception using errcode='22023',message='Invalid invitation token'; end if;
    select * into i from app_private.v15_team_onboarding_invites where token_hash=extensions.digest(bearer,'sha256');
    if i.id is not null then
      if i.sender=who and i.onboarding_team then return app_private.v174_team_state(who)||
        jsonb_build_object('issuedInviteId',i.id,'duplicate',true); end if;
      raise exception using errcode='PT409',message='Invitation token conflict',detail='operation_conflict';
    end if;
    if exists(select 1 from app_private.native_team_members where person=who) or app_private.socialing_open(who) then
      raise exception using errcode='PT409',message='A team already exists',detail='team_conflict'; end if;
    perform app_private.limit_action(who,'v15_team_onboarding',20);
    update app_private.v15_team_onboarding_invites set state='EXPIRED'
      where sender=who and onboarding_team and state='PENDING' and expires_at<=t;
    if action='reissue' then
      update app_private.v15_team_onboarding_invites set state='CANCELLED'
        where id=(body->>'id')::uuid and sender=who and onboarding_team and state='PENDING';
      if not found then raise exception using errcode='PT404',message='Invitation unavailable'; end if;
    end if;
    if (select count(*) from app_private.v15_team_onboarding_invites
      where sender=who and onboarding_team and state='PENDING')>=10 then
      raise exception using errcode='PT429',message='Too many outstanding invitations',detail='invitation_limit';
    end if;
    insert into app_private.v15_team_onboarding_invites(sender,token_hash,expires_at,onboarding_team)
      values(who,extensions.digest(bearer,'sha256'),t+interval '7 days',true) returning * into i;
    perform app_private.event(who,'v15_team_invited',i.id);
    return app_private.v174_team_state(who)||jsonb_build_object('issuedInviteId',i.id,'duplicate',false);
  elsif action='cancel' then
    wanted:=(body->>'id')::uuid;
    update app_private.v15_team_onboarding_invites set state='CANCELLED'
      where id=wanted and sender=who and onboarding_team and state='PENDING' and expires_at>t;
  elsif action='withdraw' then
    select link into link_id from app_private.native_team_members where person=who;
    update app_private.v15_team_onboarding_links set disconnected_at=t
      where id=link_id and disconnected_at is null;
  else
    raise exception using errcode='22023',message='Unknown invitation action';
  end if;
  return app_private.v174_team_state(who);
end $$;

revoke all on function app_private.v174_release_onboarding_team(),app_private.v174_close_deleted_account_offers(),app_private.v174_team_state(uuid),
  app_private.v174_accept_team(uuid,text) from public,anon,authenticated,service_role;
revoke all on function public.native_team_v1(text,jsonb) from public,anon,service_role;
grant execute on function public.native_team_v1(text,jsonb) to authenticated;

-- Compatibility: old invite URLs and handlers still resolve new bearer tokens.
-- Creating a legacy link or reissuing it cannot cancel the native invite pool.
create or replace function public.v15_team_onboarding(action text,body jsonb default '{}') returns jsonb
language plpgsql security definer set search_path='' as $$
declare who uuid:=auth.uid(); peer uuid; invite app_private.v15_team_onboarding_invites;
  token text; t timestamptz:=app_private.clock();
begin
  if who is null or not app_private.active(who) then raise exception '프로필과 본인인증을 완료해 주세요.'; end if;
  if action='status' then return app_private.v15_team_onboarding_view(who); end if;
  if not app_private.v15_enabled() or jsonb_typeof(body) is distinct from 'object' or length(body::text)>300 then
    raise exception '친구 연결을 사용할 수 없어요.';
  end if;
  perform app_private.lock_state();
  perform app_private.limit_action(who,'v15_team_onboarding',20);
  case action
    when 'invite' then
      update app_private.v15_team_onboarding_invites set state=case when expires_at<=t then 'EXPIRED' else 'CANCELLED' end
        where sender=who and state='PENDING' and not onboarding_team;
      token:=encode(extensions.gen_random_bytes(32),'hex');
      insert into app_private.v15_team_onboarding_invites(sender,token_hash,expires_at)
        values(who,extensions.digest(token,'sha256'),t+interval '7 days') returning * into invite;
      perform app_private.event(who,'v15_team_invited',invite.id);
    when 'cancel' then
      update app_private.v15_team_onboarding_invites set state='CANCELLED'
        where id=(body->>'id')::uuid and sender=who and state='PENDING' and expires_at>t;
    when 'accept','decline' then
      token:=body->>'token';
      if token is null or token !~ '^[a-f0-9]{64}$' then
        raise exception using message='이 친구 초대장을 사용할 수 없어요.',detail='invite_state:unavailable';
      end if;
      select * into invite from app_private.v15_team_onboarding_invites where token_hash=extensions.digest(token,'sha256');
      if action='accept' and invite.onboarding_team then
        perform app_private.v174_accept_team(who,token);
        return app_private.v15_team_onboarding_view(who);
      end if;
      if invite.respondent=who and ((action,invite.state) in (('accept','ACCEPTED'),('decline','DECLINED'))) then
        return app_private.v15_team_onboarding_view(who);
      end if;
      if invite.id is null then
        raise exception using message='이 친구 초대장을 사용할 수 없어요.',detail='invite_state:unavailable';
      elsif invite.state in ('ACCEPTED','DECLINED') then
        raise exception using message='이미 응답이 끝난 친구 초대장이에요.',detail='invite_state:consumed';
      elsif invite.state='CANCELLED' then
        raise exception using message='보낸 사람이 취소한 친구 초대장이에요.',detail='invite_state:cancelled';
      elsif invite.state='EXPIRED' or invite.expires_at<=t then
        raise exception using message='응답 기한이 지난 친구 초대장이에요.',detail='invite_state:expired';
      elsif invite.sender=who then
        raise exception using message='내가 보낸 초대장은 내가 수락할 수 없어요.',detail='invite_state:self';
      elsif not app_private.active(invite.sender) or not app_private.socialing_safe_pair(who,invite.sender) then
        raise exception using message='이 친구 초대장을 사용할 수 없어요.',detail='invite_state:unavailable';
      end if;
      if action='accept' then
        perform app_private.v15_link_friends(who,invite.sender);
        perform app_private.event(who,'v15_team_linked',invite.id);
      end if;
      update app_private.v15_team_onboarding_invites set respondent=who,
        state=case when action='accept' then 'ACCEPTED' else 'DECLINED' end where id=invite.id;
      token:=null;
    when 'disconnect' then
      peer:=(body->>'id')::uuid;
      update app_private.v15_team_onboarding_links set disconnected_at=t
        where (first_member,second_member)=(least(who,peer),greatest(who,peer)) and disconnected_at is null;
    else
      raise exception '친구 초대 정보를 확인해 주세요.';
  end case;
  return app_private.v15_team_onboarding_view(who)||jsonb_build_object('token',token);
end $$;

create or replace function app_private.v15_team_onboarding_view(who uuid) returns jsonb
language plpgsql stable set search_path='' as $$
declare friends jsonb; invites jsonb; t timestamptz:=app_private.clock();
begin
  if not app_private.v15_enabled() then
    return jsonb_build_object('enabled',false,'complete',false,'friends','[]'::jsonb,'invites','[]'::jsonb);
  end if;
  select coalesce(jsonb_agg(jsonb_build_object('id',p.user_id,'name',p.nickname) order by p.nickname,p.user_id),'[]')
    into friends from app_private.v15_team_onboarding_links l join public.profiles p
      on p.user_id=case when l.first_member=who then l.second_member else l.first_member end
    where who in (l.first_member,l.second_member) and l.disconnected_at is null
      and app_private.v15_pair_linked(who,p.user_id);
  select coalesce(jsonb_agg(jsonb_build_object('id',i.id,'state',
      case when i.state='PENDING' and i.expires_at<=t then 'EXPIRED' else i.state end,'expiresAt',i.expires_at)
    order by i.created_at desc,i.id desc),'[]') into invites
    from (select * from app_private.v15_team_onboarding_invites where sender=who and not onboarding_team
      order by created_at desc,id desc limit 10) i;
  return jsonb_build_object('enabled',true,'complete',jsonb_array_length(friends)>0,
    'setupFinished',exists(select 1 from app_private.v172_team_setup where user_id=who),'friends',friends,'invites',invites);
end $$;
