\set ON_ERROR_STOP on
begin;
-- No fixture is installed by migrations. SQL-only grants below roll back.
do $$
declare r text;
declare t text;
begin
  foreach r in array array['anon','authenticated','service_role'] loop
    foreach t in array array['user_account','auth_identity','revoked_session'] loop
      if has_schema_privilege(r,'reel_private','USAGE')
        or has_table_privilege(r,'reel_private.'||t,'SELECT,INSERT,UPDATE,DELETE')
        or has_function_privilege(r,'reel_private.change_account_guard(uuid,boolean)','EXECUTE')
        or has_function_privilege(r,'reel_private.require_capability(text)','EXECUTE') then
        raise exception 'identity private privilege leak';
      end if;
    end loop;
  end loop;
  if has_function_privilege('anon','public.identity_ensure_account()','EXECUTE')
     or has_function_privilege('service_role','public.identity_ensure_account()','EXECUTE') then
    raise exception 'identity RPC grant leak';
  end if;
end $$;
insert into auth.users(id) values ('00000000-0000-4000-8000-000000000020'),('00000000-0000-4000-8000-000000000021');
insert into auth.sessions(id,user_id) values
  ('00000000-0000-4000-8000-000000000022','00000000-0000-4000-8000-000000000020'),
  ('00000000-0000-4000-8000-000000000023','00000000-0000-4000-8000-000000000021');
set local role authenticated;
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000020","session_id":"00000000-0000-4000-8000-000000000022","role":"authenticated"}',true);
do $$
declare c jsonb := public.identity_ensure_account()->'data';
begin
  if c->>'authTier' <> 'authenticated' or c->>'formationAllowed' <> 'false'
    or c->>'profileAllowed' <> 'true' or c->>'matchingEligible' <> 'false'
    or c is distinct from public.identity_ensure_account()->'data' then raise exception 'pending account'; end if;
end $$;
reset role;
-- Defense in depth independent of schema/table privilege: even if read/update
-- grants are accidentally given temporarily, deny-by-default RLS hides rows.
grant usage on schema reel_private to authenticated;
grant select, update on reel_private.user_account to authenticated;
set local role authenticated;
do $$ begin
  if exists (select 1 from reel_private.user_account) then raise exception 'RLS leak'; end if;
  update reel_private.user_account set pass_status='verified';
  if found then raise exception 'RLS update bypass'; end if;
end $$;
reset role;
revoke all on reel_private.user_account from authenticated;
revoke all on schema reel_private from authenticated;
do $$
declare a uuid; photo uuid; obj uuid; path text; ver text;
begin
  select account_id into strict a from reel_private.auth_identity where auth_user_id='00000000-0000-4000-8000-000000000020';
  if a='00000000-0000-4000-8000-000000000020' then raise exception 'auth ID reused'; end if;
  if reel_private.require_capability('profile') <> a then raise exception 'profile gate'; end if;
  begin
    perform reel_private.require_capability('formation');
    raise exception 'unregistered formation';
  exception when sqlstate 'PT403' then if sqlerrm <> 'REGISTRATION_INCOMPLETE' then raise; end if; end;
  -- Local transaction-only fixture: simulate R1-B registration.
  -- Actual bytes/attestation are exercised by independent HTTP tests.
  insert into reel_private.consent_record(account_id,policy_id,version,granted)
  select a,policy_id,version,true from reel_private.policy_version where active and required;
  insert into reel_private.media_asset(account_id,state) values(a,'active') returning id,object_name into photo,path;
  insert into storage.objects(bucket_id,name,metadata,version) values('reel-profile-photos',path,'{"size":10,"mimetype":"image/png"}',gen_random_uuid()::text) returning id,version into obj,ver;
  update reel_private.media_asset set attested_object_id=obj,attested_version=ver,attested_size=10 where id=photo;
  perform reel_private.change_account_guard(a,false);
  update reel_private.user_account set registration_complete=true where id=a;
  if reel_private.require_capability('formation') <> a then raise exception 'pre-PASS formation'; end if;
  begin
    perform reel_private.require_capability('matching');
    raise exception 'pre-PASS matching';
  exception when sqlstate 'PT403' then if sqlerrm <> 'PASS_REQUIRED' then raise; end if; end;
  perform reel_private.change_account_guard(a,false);
  update reel_private.user_account set pass_status='verified' where id=a;
  begin
    perform reel_private.require_capability('matching');
    raise exception 'face gate bypass';
  exception when sqlstate 'PT403' then if sqlerrm <> 'FACE_VERIFICATION_REQUIRED' then raise; end if; end;
  perform reel_private.change_account_guard(a,false);
  update reel_private.user_account set face_status='verified' where id=a;
  if reel_private.require_capability('matching') <> a then raise exception 'both gates'; end if;
  perform public.candidate_photo_disclosure_set(false,gen_random_uuid());
  begin
    perform reel_private.require_capability('matching');
    raise exception 'disclosure off bypass';
  exception when sqlstate 'PT403' then if sqlerrm <> 'CANDIDATE_PHOTO_DISCLOSURE_REQUIRED' then raise; end if; end;
  perform public.candidate_photo_disclosure_set(true,gen_random_uuid());
  if reel_private.require_capability('matching') <> a then raise exception 'disclosure re-enable'; end if;
  perform reel_private.change_account_guard(a,false);
  update reel_private.user_account set account_state='restricted' where id=a;
  begin
    perform reel_private.require_capability('matching');
    raise exception 'restricted matching';
  exception when sqlstate 'PT403' then if sqlerrm <> 'ACCOUNT_RESTRICTED' then raise; end if; end;
  perform reel_private.change_account_guard(a,true);
  begin
    perform public.identity_context();
    raise exception 'revoked account read';
  exception when sqlstate 'PT404' then null; end;
end $$;
set local role authenticated;
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000021","session_id":"00000000-0000-4000-8000-000000000022","role":"authenticated"}',true);
do $$ begin
  perform public.identity_ensure_account();
  raise exception 'mismatched session accepted';
exception when sqlstate 'PT401' then null; end $$;
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000021","session_id":"00000000-0000-4000-8000-000000000023","role":"authenticated"}',true);
do $$
begin
  if public.identity_ensure_account() #>> '{data,authTier}' <> 'authenticated' then raise exception 'B context'; end if;
  perform public.identity_end_session();
  begin
    perform public.identity_context();
    raise exception 'revoked session access';
  exception when sqlstate 'PT401' then null; end;
end $$;
reset role;
rollback;
