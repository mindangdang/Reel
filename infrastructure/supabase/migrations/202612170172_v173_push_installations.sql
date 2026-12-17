-- A per-installation capability can revoke that installation even after logout.
-- Consenting to notifications and proving ownership of a device are separate.
create table app_private.push_installations (
  capability bytea primary key,
  generation bigint not null check (generation > 0),
  updated_at timestamptz not null
);
alter table app_private.push_installations enable row level security;
revoke all on app_private.push_installations from public,anon,authenticated;

alter table public.device_tokens
  add column installation bytea references app_private.push_installations on delete cascade,
  add column registration_id uuid not null default gen_random_uuid(),
  add column valid_until timestamptz;
create unique index device_tokens_installation on public.device_tokens(installation) where installation is not null;

-- Old registrations lack an installation proof. They must renew through the
-- new RPC before dispatch can use them.
update app_private.push_deliveries set state='suppressed',payload=null,last_error='registration_upgrade'
  where state in ('queued','retry','ticketed');

create function public.reconcile_push_installation(secret text, revision bigint, account uuid default null,
  expo_token text default null, device_platform text default null, version text default null)
returns jsonb language plpgsql security definer set search_path='' as $$
declare key bytea; t timestamptz:=app_private.clock(); existing public.device_tokens;
  allowed boolean; active_until timestamptz; registration uuid;
begin
  if secret is null or secret !~ '^[a-f0-9]{64}$' or revision is null or revision<=0 then
    raise exception '기기 등록 정보를 확인해 주세요.';
  end if;
  if account is not null and account is distinct from auth.uid() then
    raise exception '로그인 계정이 바뀌었어요.';
  end if;
  if expo_token is not null and (account is null
     or expo_token !~ '^(Expo|Exponent)PushToken\[[a-zA-Z0-9_-]{6,120}\]$'
     or coalesce(device_platform,'') not in ('ios','android') or length(coalesce(version,''))>40) then
    raise exception '기기 등록 정보를 확인해 주세요.';
  end if;
  key:=extensions.digest(secret,'sha256');
  -- Use a single lock order for reconciling two installations and the same
  -- provider token. An earlier request cannot restore a revoked generation.
  perform app_private.lock_state();
  if not exists(select 1 from app_private.push_installations where capability=key) then
    if account is null or not app_private.active(account) then
      return jsonb_build_object('registered',false,'validUntil',null);
    end if;
    perform app_private.limit_action(account,'push_installation_prepare',20);
    insert into app_private.push_installations values(key,revision,t);
  else
    update app_private.push_installations set generation=revision,updated_at=t
      where capability=key and generation<revision;
  end if;
  if not found then return jsonb_build_object('registered',false,'validUntil',null); end if;
  allowed:=expo_token is not null and app_private.active(account)
    and exists(select 1 from public.private_user_data u where u.user_id=account and u.notifications_enabled);
  if allowed then
    select * into existing from public.device_tokens where token=expo_token;
    if existing.installation is distinct from key and existing.user_id is distinct from account
      and existing.valid_until>t then
      raise exception '이 기기의 이전 알림 등록이 만료된 뒤 다시 시도해 주세요.';
    end if;
  end if;
  delete from public.device_tokens d where d.installation=key
    and (not allowed or (d.token,d.user_id) is distinct from (expo_token,account));
  if allowed then
    active_until:=t+interval '24 hours';
    registration:=case when existing.installation=key and existing.user_id=account and existing.valid_until>t
      then existing.registration_id else gen_random_uuid() end;
    insert into public.device_tokens(token,user_id,created_at,platform,app_version,last_seen_at,invalidated_at,
      installation,registration_id,valid_until)
    values(expo_token,account,t,device_platform,version,t,null,key,registration,active_until)
    on conflict(token) do update set user_id=excluded.user_id,platform=excluded.platform,
      app_version=excluded.app_version,last_seen_at=t,invalidated_at=null,installation=key,
      registration_id=registration,valid_until=active_until;
  end if;
  return jsonb_build_object('registered',allowed,'validUntil',active_until);
end $$;
revoke all on function public.reconcile_push_installation(text,bigint,uuid,text,text,text) from public;
grant execute on function public.reconcile_push_installation(text,bigint,uuid,text,text,text) to anon,authenticated;

-- Keep the legacy disable action and preview write, but retire token-only
-- registration so possession of a copied token cannot take over a device.
alter function public.app_command(text,jsonb) set schema app_private;
alter function app_private.app_command(text,jsonb) rename to app_command_before_installations;
create function public.app_command(action text,body jsonb default '{}') returns jsonb
language plpgsql security definer set search_path='' as $$
begin
  if action in ('register_push','register_push_device') then
    raise exception '새 버전에서 이 기기의 알림을 등록해 주세요.';
  end if;
  return app_private.app_command_before_installations(action,body);
end $$;
revoke all on function app_private.app_command_before_installations(text,jsonb) from public,anon,authenticated,service_role;
revoke all on function public.app_command(text,jsonb) from public,anon;
grant execute on function public.app_command(text,jsonb) to authenticated;

create function public.push_preview_preference() returns boolean
language sql stable security definer set search_path='' as $$
  select coalesce((select preview_enabled from app_private.push_preferences where person=auth.uid()),false)
$$;
revoke all on function public.push_preview_preference() from public,anon;
grant execute on function public.push_preview_preference() to authenticated;
