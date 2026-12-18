alter table public.device_tokens
  add column transport text not null default 'expo',
  add column transport_environment text,
  add constraint push_device_transport check(
    (transport='expo' and transport_environment is null) or
    (transport='apns' and platform='ios' and coalesce(transport_environment,'') in ('sandbox','production'))
  );

-- Same SecureStore/capability protocol across transports.
create function app_private.reconcile_push_device(secret text, revision bigint, account uuid,
  expo_token text, device_platform text, version text, provider text, environment text)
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
     or not (case provider when 'expo' then expo_token ~ '^(Expo|Exponent)PushToken\[[a-zA-Z0-9_-]{6,120}\]$'
       and coalesce(device_platform,'') in ('ios','android') and environment is null
       when 'apns' then expo_token ~ '^apns:(sandbox|production):[a-f0-9]+$'
       and device_platform='ios' and environment in ('sandbox','production') else false end)
     or length(coalesce(version,''))>40) then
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
      installation,registration_id,valid_until,transport,transport_environment)
    values(expo_token,account,t,device_platform,version,t,null,key,registration,active_until,provider,environment)
    on conflict(token) do update set user_id=excluded.user_id,platform=excluded.platform,
      app_version=excluded.app_version,last_seen_at=t,invalidated_at=null,installation=key,
      registration_id=registration,valid_until=active_until,transport=excluded.transport,
      transport_environment=excluded.transport_environment;
  end if;
  return jsonb_build_object('registered',allowed,'validUntil',active_until);
end $$;

revoke all on function app_private.reconcile_push_device(text,bigint,uuid,text,text,text,text,text)
  from public,anon,authenticated,service_role;

create or replace function public.reconcile_push_installation(secret text, revision bigint, account uuid default null,
  expo_token text default null, device_platform text default null, version text default null)
returns jsonb language sql security definer set search_path='' as $$
  select app_private.reconcile_push_device(secret,revision,account,expo_token,device_platform,version,'expo',null)
$$;

create function public.reconcile_apns_installation(secret text,revision bigint,account uuid default null,
  device_token text default null,environment text default null,version text default null)
returns jsonb language plpgsql security definer set search_path='' as $$
begin
  if device_token is not null and (environment is null or environment not in ('sandbox','production')
    or device_token !~ '^[A-Fa-f0-9]+$' or length(device_token) not between 32 and 256
    or length(device_token)%2<>0) then
    raise exception using errcode='22023',message='Invalid APNs device registration',detail='invalid_device';
  end if;
  return app_private.reconcile_push_device(secret,revision,account,
    case when device_token is not null then 'apns:'||environment||':'||lower(device_token) end,
    'ios',version,'apns',environment);
end $$;
revoke all on function public.reconcile_apns_installation(text,bigint,uuid,text,text,text) from public,service_role;
grant execute on function public.reconcile_apns_installation(text,bigint,uuid,text,text,text) to anon,authenticated;

create function public.native_push_destination(event uuid) returns jsonb
language sql stable security definer set search_path='' as $$
  with destination as (
    select case when raw like '/my-group?activity=%' then 'group-activity'
        else split_part(raw,'/',2) end resource,
      substring(raw from '[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}')::uuid id,raw
    from (select public.push_destination(event) raw) x
  )
  select case
    when raw='/group/'||id and public.can_read_group_chat(id)
      then jsonb_build_object('kind','group_conversation','id',id)
    when raw='/activity-conversation/'||id||'?scope=private' and exists(
      select 1 from app_private.activity_introductions i where i.id=destination.id
        and app_private.activity_introduction_readable(i,auth.uid())
        and app_private.socialing_safe_pair(i.sender,i.recipient))
      then jsonb_build_object('kind','private_conversation','id',id)
    when (raw='/my-group?activity='||id or resource in ('group-activity','group-appointment','meeting-proposal','deposit','checkin')
        and raw='/'||resource||'/'||id) and exists(
      select 1 from app_private.v7_participants p where p.proposal_id=destination.id and p.user_id=auth.uid()
        and p.status in ('INVITED','JOINED'))
      then jsonb_build_object('kind','appointment','id',id,'resource',resource)
    when raw='/meeting/'||id and exists(select 1 from public.meetings m where m.id=destination.id
        and public.can_read_group_chat(m.group_id))
      then jsonb_build_object('kind','appointment','id',id,'resource','meeting')
    when raw='/socialing' then jsonb_build_object('kind','matching')
    when raw in ('/friend-invites','/groups','/group-applications','/friend-invites?kind=groups')
      then jsonb_build_object('kind','invitations')
    else jsonb_build_object('kind','inbox') end
  from destination
$$;
revoke all on function public.native_push_destination(uuid) from public,anon,service_role;
grant execute on function public.native_push_destination(uuid) to authenticated;

-- The compatibility RPCs forward into reconcile_push_device. Existing token-only
-- app_command registration remains rejected by the installed wrapper.
