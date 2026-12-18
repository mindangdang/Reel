-- Profile fields are private unless an existing disclosure contract says otherwise.
create table app_private.native_profile_extras (
  account uuid primary key references public.profiles on delete cascade,
  details jsonb not null check(jsonb_typeof(details)='object' and octet_length(details::text)<=2048)
);
alter table app_private.native_profile_extras enable row level security;
revoke all on app_private.native_profile_extras from public,anon,authenticated,service_role;

create function app_private.store_native_extras(who uuid, info jsonb) returns void
language plpgsql set search_path='' as $$
declare field text; value jsonb; cleaned jsonb:='{}'; text_value text;
begin
  for field,value in select * from jsonb_each(info) loop
    if value='null'::jsonb then continue; end if;
    if field='height' and jsonb_typeof(value)='number' and value::text ~ '^[0-9]{3}$'
      and (value::text)::int between 130 and 220 then
      cleaned:=cleaned||jsonb_build_object(field,value);
    elsif field in ('drinking','smoking','exercise') and value #>> '{}' in ('none','sometimes','often') then
      cleaned:=cleaned||jsonb_build_object(field,value);
    elsif field='mbti' and jsonb_typeof(value)='string' and value #>> '{}' ~ '^[EI][NS][FT][JP]$' then
      cleaned:=cleaned||jsonb_build_object(field,value);
    elsif field='traits' and jsonb_typeof(value)='array' and jsonb_array_length(value)<=3
      and jsonb_array_length(value)=(select count(distinct id) from jsonb_array_elements_text(value) id)
      and not exists(select 1 from jsonb_array_elements_text(value) id where id not in
        ('lively','calm','funny','listener','shy','warm','honest','playful','planner','spontaneous','homebody','outgoing','foodie','curious')) then
      cleaned:=cleaned||jsonb_build_object(field,value);
    elsif field in ('school','major','job','friendsSay') and jsonb_typeof(value)='string' then
      text_value:=btrim(regexp_replace(normalize(value #>> '{}',NFC),'[[:space:]]+',' ','g'));
      if text_value='' then continue; end if;
      if char_length(text_value)>(case when field='friendsSay' then 60 else 30 end)
        or not app_private.v174_visible_text(text_value) or text_value ~ '[[:cntrl:]]' then
        raise exception using errcode='22023',message='Invalid optional profile field',detail='invalid_extras'; end if;
      cleaned:=cleaned||jsonb_build_object(field,text_value);
    else
      raise exception using errcode='22023',message='Invalid optional profile field',detail='invalid_extras';
    end if;
  end loop;
  if cleaned='{}'::jsonb then
    delete from app_private.native_profile_extras where account=who;
  else
    insert into app_private.native_profile_extras(account,details) values(who,cleaned)
    on conflict(account) do update set details=excluded.details;
  end if;
end $$;
revoke all on function app_private.store_native_extras(uuid,jsonb) from public,anon,authenticated,service_role;

-- Guard all client write paths. A privileged offline correction without a user
-- JWT remains possible for operators and should follow existing audit practice.
-- Historical profiles are not rewritten and legacy empty biographies survive.
create function app_private.guard_registered_profile() returns trigger
language plpgsql set search_path='' as $$
begin
  if auth.uid() is not null then
    if tg_op='UPDATE' and old.gender in ('여성','남성','기타') and old.gender is distinct from new.gender then
      raise exception using errcode='PT409',message='Gender is fixed after registration',detail='gender_immutable';
    end if;
    if (tg_op='INSERT' or old.bio is distinct from new.bio)
      and char_length(btrim(regexp_replace(normalize(new.bio,NFC),'[[:space:]]+',' ','g')))>100 then
      raise exception using errcode='22023',message='Biography is too long',detail='invalid_profile';
    end if;
  end if;
  return new;
end $$;
create trigger reel_registered_profile before insert or update of gender,bio on public.profiles
  for each row execute function app_private.guard_registered_profile();
revoke all on function app_private.guard_registered_profile() from public,anon,authenticated,service_role;

create or replace function app_private.v174_onboarding_state(who uuid) returns jsonb
language sql stable set search_path='' as $$
  select jsonb_build_object('version',1,'accountId',who,'status',coalesce(u.status,'PENDING'),
    'active',app_private.active(who),'policyVersion',s.policy_version,
    'termsUrl',s.terms_url,'privacyUrl',s.privacy_url,
    'consented',case when app_private.mock() then u.terms_at is not null else exists(
      select 1 from app_private.v12_policy_acceptances a where a.uid=who and a.version=s.policy_version) end,
    'phoneVerified',exists(select 1 from app_private.verified_contact_phones c where c.user_id=who),
    'identityVerified',exists(select 1 from public.identity_verifications i where (i.user_id,i.verified_at)=(who,u.identity_at)
      and (app_private.mock() or i.provider='portone_v2')),
    'identityAvailable',app_private.v12_enabled('identity'),
    'faceVerified',exists(select 1 from public.face_verifications f where (f.user_id,f.verified_at)=(who,u.face_at)
      and (app_private.mock() or f.provider='operator_review')),
    'faceState',(select f.state from app_private.v12_face_submissions f where f.uid=who),
    'faceAvailable',app_private.v12_enabled('face'),
    'verifiedAge',case when u.identity_at is not null then app_private.age(who) end,
    'region',l.region,'hasCurrentLocation',l.point is not null,
    'extras',e.details,
    'profile',case when p.user_id is not null then jsonb_build_object('nickname',p.nickname,
      'gender',case p.gender when '여성' then 'female' when '남성' then 'male' when '기타' then 'other' else 'undisclosed' end,
      'bio',p.bio,'interests',(select coalesce(jsonb_agg(i.interest_id order by i.interest_id),'[]')
        from public.user_interests i where i.user_id=who)) end)
  from app_private.v12_settings s
  left join public.private_user_data u on u.user_id=who
  left join app_private.native_profile_extras e on e.account=who
  left join public.user_locations l on l.user_id=who
  left join public.profiles p on p.user_id=who
$$;
create or replace function public.native_onboarding_v1(action text,body jsonb default '{}') returns jsonb
language plpgsql security definer set search_path='' as $$
declare who uuid:=auth.uid(); state jsonb; name text; biography text; selected text[]; gender_value text; measured timestamptz;
begin
  if who is null or coalesce(auth.jwt()->>'is_anonymous','false')='true' then raise insufficient_privilege; end if;
  if jsonb_typeof(body) is distinct from 'object' or octet_length(body::text)>8192 then
    raise exception using errcode='22023',message='Invalid request',detail='invalid_request'; end if;
  if action='status' then return app_private.v174_onboarding_state(who); end if;
  perform app_private.lock_state();
  state:=app_private.v174_onboarding_state(who);
  if state->>'status' not in ('PENDING','ACTIVE') then raise insufficient_privilege; end if;
  if action='consent' then
    perform public.pilot_access('consent',body);
    return app_private.v174_onboarding_state(who);
  end if;
  if state->'consented' is distinct from 'true'::jsonb
    or state->'identityVerified' is distinct from 'true'::jsonb
    or state->'faceVerified' is distinct from 'true'::jsonb
    or (not app_private.mock() and state->'phoneVerified' is distinct from 'true'::jsonb) then
    raise exception using errcode='PT409',message='Verification required',detail='verification_required';
  end if;
  if action='extras' then
    if state->'active' is distinct from 'true'::jsonb then
      raise exception using errcode='PT409',message='Profile required',detail='verification_required'; end if;
    perform app_private.limit_action(who,'native_onboarding_profile',20);
    perform app_private.store_native_extras(who,body);
  elsif action='region' then
    -- Region lookup coordinates do not enter this contract.
    if body ?| array['lat','lon','point','coordinates'] then
      raise exception using errcode='22023',message='Region accepts no coordinates',detail='invalid_request'; end if;
    perform app_private.limit_action(who,'native_onboarding_region',20);
    perform app_private.onboarding(who,'set_location',jsonb_build_object('region',body->'region','keepCurrentPosition',true));
  elsif action='position' then
    if body->>'source' is distinct from 'device_gps' or state->>'region' is null
      or jsonb_typeof(body->'lat') is distinct from 'number' or jsonb_typeof(body->'lon') is distinct from 'number'
      or jsonb_typeof(body->'accuracyMeters') is distinct from 'number'
      or (body->>'accuracyMeters')::numeric not between 0 and 50000
      or jsonb_typeof(body->'measuredAt') is distinct from 'string'
      or body->>'measuredAt' !~ 'T[0-9:.]+(Z|[+-][0-9]{2}:[0-9]{2})$' then
      raise exception using errcode='22023',message='Invalid device observation',detail='invalid_location';
    end if;
    measured:=(body->>'measuredAt')::timestamptz;
    if measured not between app_private.clock()-interval '5 minutes' and app_private.clock()+interval '30 seconds' then
      raise exception using errcode='22023',message='Device observation is stale',detail='invalid_location';
    end if;
    perform app_private.limit_action(who,'native_onboarding_region',20);
    perform app_private.onboarding(who,'set_location',jsonb_build_object('region',state->'region',
      'lat',body->'lat','lon',body->'lon'));
  elsif action='finish' then
    if jsonb_typeof(body->'nickname') is distinct from 'string' or jsonb_typeof(body->'bio') is distinct from 'string'
      or jsonb_typeof(body->'interests') is distinct from 'array' then
      raise exception using errcode='22023',message='Invalid profile',detail='invalid_profile'; end if;
    name:=btrim(regexp_replace(normalize(body->>'nickname',NFC),'[[:space:]]+',' ','g'));
    biography:=btrim(regexp_replace(normalize(body->>'bio',NFC),'[[:space:]]+',' ','g'));
    gender_value:=case body->>'gender' when 'female' then '여성' when 'male' then '남성' when 'other' then '기타' end;
    if gender_value is null or char_length(name) not between 1 and 24 or char_length(biography) not between 5 and 100
      or not app_private.v174_visible_text(name) or not app_private.v174_visible_text(biography)
      or name ~ '[[:cntrl:]]' or biography ~ '[[:cntrl:]]' or state->>'region' is null then
      raise exception using errcode='22023',message='Invalid profile',detail='invalid_profile'; end if;
    select array_agg(value #>> '{}' order by value #>> '{}') into selected
      from jsonb_array_elements(body->'interests') e(value);
    if coalesce(cardinality(selected),0)<3 or cardinality(selected)<>(select count(distinct item) from unnest(selected) item)
      or exists(select 1 from unnest(selected) item where not exists(
        select 1 from public.interests i where i.id=item and i.catalog_category is not null)) then
      raise exception using errcode='22023',message='Invalid interests',detail='invalid_interests'; end if;
    if state->'active'='true'::jsonb and state->'profile'=
      jsonb_build_object('nickname',name,'gender',body->>'gender','bio',biography,'interests',to_jsonb(selected)) then
      return state;
    end if;
    perform app_private.limit_action(who,'native_onboarding_profile',20);
    perform app_private.v174_store_profile(who,name,gender_value,biography,selected,true);
  else
    raise exception using errcode='22023',message='Unknown onboarding action',detail='invalid_request';
  end if;
  return app_private.v174_onboarding_state(who);
end $$;

-- Release only onboarding reservations. Existing friendship and application
-- history use their own policy and are preserved when reservations end.
create function app_private.release_invalid_native_team() returns trigger
language plpgsql set search_path='' as $$
declare disabling uuid; other uuid;
begin
  if tg_table_name='private_user_data' then
    disabling:=new.user_id;
  elsif tg_table_name='user_blocks' then
    disabling:=new.blocker; other:=new.blocked;
  else
    disabling:=new.reporter; other:=new.target_user;
    if other is null or new.status='DISMISSED' then return null; end if;
  end if;
  delete from app_private.native_team_members where link in (
    select mine.link from app_private.native_team_members mine
    where mine.person=disabling and (other is null or exists(
      select 1 from app_private.native_team_members peer where peer.link=mine.link and peer.person=other)));
  return null;
end $$;
create trigger reel_native_team_account_status after update of status on public.private_user_data
  for each row when (new.status='RESTRICTED' and old.status is distinct from new.status)
  execute function app_private.release_invalid_native_team();
create trigger reel_native_team_block after insert on public.user_blocks
  for each row execute function app_private.release_invalid_native_team();
create trigger reel_native_team_report after insert or update of status on public.reports
  for each row execute function app_private.release_invalid_native_team();
revoke all on function app_private.release_invalid_native_team() from public,anon,authenticated,service_role;

delete from app_private.native_team_members where link in (
  select l.id from app_private.v15_team_onboarding_links l
  where not app_private.v15_pair_linked(l.first_member,l.second_member));
