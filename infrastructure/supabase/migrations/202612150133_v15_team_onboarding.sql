-- Team enrollment outlives individual searches. Keep the V14 records untouched.
create table app_private.v15_team_onboarding_links (
  id uuid primary key default gen_random_uuid(),
  first_member uuid not null references public.profiles on delete cascade,
  second_member uuid not null references public.profiles on delete cascade,
  linked_at timestamptz not null,
  disconnected_at timestamptz,
  unique(first_member,second_member),
  check(first_member<second_member)
);
create index v15_team_onboarding_links_second on app_private.v15_team_onboarding_links(second_member);

create table app_private.v15_team_onboarding_invites (
  id uuid primary key default gen_random_uuid(),
  sender uuid not null references public.profiles on delete cascade,
  respondent uuid references public.profiles on delete set null,
  token_hash bytea not null unique,
  created_at timestamptz not null default app_private.clock(),
  expires_at timestamptz not null,
  state text not null default 'PENDING' check(state in ('PENDING','ACCEPTED','DECLINED','CANCELLED','EXPIRED')),
  check(sender<>respondent)
);
create unique index v15_team_one_pending_invite on app_private.v15_team_onboarding_invites(sender) where state='PENDING';
create index v15_team_onboarding_invites_sender on app_private.v15_team_onboarding_invites(sender,created_at desc);

alter table app_private.v15_team_onboarding_links enable row level security;
alter table app_private.v15_team_onboarding_invites enable row level security;
revoke all on app_private.v15_team_onboarding_links,app_private.v15_team_onboarding_invites from public,anon,authenticated;

insert into app_private.v15_team_onboarding_links(first_member,second_member,linked_at)
select least(owner,partner),greatest(owner,partner),min(coalesce(joined_at,created_at))
from app_private.socialing_units
where paired and partner is not null and state in ('ACCEPTED','WAITING','MATCHED')
group by 1,2;

create function app_private.v15_pair_linked(a uuid,b uuid) returns boolean
language sql stable set search_path='' as $$
  select exists(select 1 from app_private.v15_team_onboarding_links l
      where (l.first_member,l.second_member)=(least(a,b),greatest(a,b)) and l.disconnected_at is null)
    and app_private.active(a) and app_private.active(b) and app_private.socialing_safe_pair(a,b)
$$;

create function app_private.v15_team_eligible(team uuid) returns boolean
language sql stable set search_path='' as $$
  select exists(select 1 from app_private.socialing_units u where u.id=team and u.paired and u.partner is not null
    and app_private.v15_pair_linked(u.owner,u.partner))
$$;

create function app_private.v15_link_friends(a uuid,b uuid) returns uuid
language plpgsql set search_path='' as $$
declare link_id uuid; t timestamptz:=app_private.clock();
begin
  if not app_private.active(a) or not app_private.active(b) or not app_private.socialing_safe_pair(a,b) then
    raise exception '친구 연결을 사용할 수 없어요.';
  end if;
  insert into app_private.v15_team_onboarding_links(first_member,second_member,linked_at)
    values(least(a,b),greatest(a,b),t)
    on conflict(first_member,second_member) do update set
      linked_at=case when v15_team_onboarding_links.disconnected_at is not null then excluded.linked_at
        else v15_team_onboarding_links.linked_at end,
      disconnected_at=null returning id into link_id;
  -- Availability is checked at runtime after the V15 settings and credit migrations.
  if app_private.v15_enabled() then
    perform app_private.v15_credit_record(a,'v15_welcome','v15_welcome',app_private.v15_credit_value('v15_welcome'),link_id,null);
    perform app_private.v15_credit_record(b,'v15_welcome','v15_welcome',app_private.v15_credit_value('v15_welcome'),link_id,null);
  end if;
  return link_id;
end $$;

create function app_private.v15_link_accepted_socialing() returns trigger
language plpgsql set search_path='' as $$
begin
  if old.partner is distinct from new.partner and old.state='PENDING' and new.state='ACCEPTED' then
    perform app_private.v15_link_friends(new.owner,new.partner);
  elsif old.state='PENDING' and new.state='ACCEPTED' and new.partner is not null then
    perform app_private.v15_link_friends(new.owner,new.partner);
  end if;
  return null;
end $$;
create trigger v15_link_accepted_socialing after update of state on app_private.socialing_units
for each row when (old.state='PENDING' and new.state='ACCEPTED' and new.partner is not null)
execute function app_private.v15_link_accepted_socialing();

create function app_private.v15_team_onboarding_view(who uuid) returns jsonb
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
    from (select * from app_private.v15_team_onboarding_invites where sender=who
      order by created_at desc,id desc limit 10) i;
  return jsonb_build_object('enabled',true,'complete',jsonb_array_length(friends)>0,'friends',friends,'invites',invites);
end $$;

create function public.v15_team_invite_preview(invite text) returns jsonb
language plpgsql stable security definer set search_path='' as $$
begin
  if not app_private.v15_enabled() or invite is null or invite !~ '^[a-f0-9]{64}$' then return null; end if;
  return (select jsonb_build_object('expiresAt',i.expires_at) from app_private.v15_team_onboarding_invites i
    where i.token_hash=extensions.digest(invite,'sha256') and i.state='PENDING'
      and i.expires_at>app_private.clock() and app_private.active(i.sender));
end $$;

create function public.v15_team_onboarding(action text,body jsonb default '{}') returns jsonb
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
        where sender=who and state='PENDING';
      token:=encode(extensions.gen_random_bytes(32),'hex');
      insert into app_private.v15_team_onboarding_invites(sender,token_hash,expires_at)
        values(who,extensions.digest(token,'sha256'),t+interval '7 days') returning * into invite;
      perform app_private.event(who,'v15_team_invited',invite.id);
    when 'cancel' then
      update app_private.v15_team_onboarding_invites set state='CANCELLED'
        where id=(body->>'id')::uuid and sender=who and state='PENDING' and expires_at>t;
    when 'accept','decline' then
      token:=body->>'token';
      if token is null or token !~ '^[a-f0-9]{64}$' then raise exception '이 친구 초대장을 사용할 수 없어요.'; end if;
      select * into invite from app_private.v15_team_onboarding_invites where token_hash=extensions.digest(token,'sha256');
      if invite.respondent=who and ((action,invite.state) in (('accept','ACCEPTED'),('decline','DECLINED'))) then
        return app_private.v15_team_onboarding_view(who);
      end if;
      if invite.id is null or invite.state<>'PENDING' or invite.expires_at<=t or invite.sender=who
        or not app_private.active(invite.sender) or not app_private.socialing_safe_pair(who,invite.sender) then
        raise exception '이 친구 초대장을 사용할 수 없어요.';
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

alter function app_private.socialing_peer_allowed(uuid,uuid) rename to socialing_peer_allowed_v14;
create function app_private.socialing_peer_allowed(who uuid,peer uuid) returns boolean
language plpgsql stable set search_path='' as $$
begin
  if app_private.v15_enabled() then return app_private.v15_pair_linked(who,peer); end if;
  return app_private.socialing_peer_allowed_v14(who,peer);
end $$;

revoke all on function app_private.v15_pair_linked(uuid,uuid),app_private.v15_team_eligible(uuid),
  app_private.v15_link_friends(uuid,uuid),app_private.v15_link_accepted_socialing(),
  app_private.v15_team_onboarding_view(uuid),app_private.socialing_peer_allowed(uuid,uuid),
  app_private.socialing_peer_allowed_v14(uuid,uuid),public.v15_team_onboarding(text,jsonb),
  public.v15_team_invite_preview(text) from public,anon,authenticated;
grant execute on function public.v15_team_onboarding(text,jsonb) to authenticated;
grant execute on function public.v15_team_invite_preview(text) to anon,authenticated;
