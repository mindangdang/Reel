-- V17.2 audit fix: manual region selection must be saveable without
-- location permission. user_locations.point becomes nullable and
-- app_private.onboarding (latest body from 202612160157, gender validation
-- kept) accepts set_location/save_profile with a region and no coordinates,
-- storing a null point. Distance-based matching already excludes null
-- points via st_dwithin/st_distance, so region-only users stay out of
-- distance matching until they grant location; existing rows are untouched.

alter table public.user_locations alter column point drop not null;

create or replace function app_private.onboarding(uid uuid, action text, body jsonb) returns jsonb language plpgsql set search_path = '' as $$
declare t timestamptz := app_private.clock(); loc extensions.geography; photo text; region_name text;
begin
  if action='terms' then
    insert into public.private_user_data(user_id,terms_at) values(uid,t) on conflict(user_id) do update set terms_at=excluded.terms_at where private_user_data.terms_at is null;
    if found then perform app_private.event(uid,'signup_started'); end if;
  elsif action='mock_identity' then
    perform app_private.mock_identity_verification(uid);
  elsif action='mock_face' then
    perform app_private.mock_face_verification(uid,body->>'photo');
  elsif action in ('save_profile','set_location') then
    if not exists(select 1 from public.private_user_data u where u.user_id=uid and u.identity_at is not null
      and u.face_at is not null and u.status in ('PENDING','ACTIVE')) then raise exception '인증을 먼저 완료해 주세요.'; end if;
    if action='set_location' or not exists(select 1 from public.user_locations where user_id=uid) then
      region_name := trim(body->>'region');
      if region_name is null or region_name !~ '^[가-힣]+( [가-힣]+){0,2}(구|시|군|읍|면|동|도)$' or length(region_name)>30
        then raise exception '주소 대신 행정구역만 입력해 주세요.'; end if;
      -- Coordinates are optional: a manually chosen region (location
      -- permission denied) stores a null point instead of blocking signup.
      -- One-sided coordinates still go through points() and are rejected.
      loc := case when body->>'lon' is null and body->>'lat' is null then null
        else app_private.points((body->>'lon')::double precision,(body->>'lat')::double precision) end;
      insert into public.user_locations(user_id,point,region) values(uid,loc,region_name)
        on conflict(user_id) do update set point=excluded.point,region=excluded.region,revision=gen_random_uuid();
      delete from public.transit_time_cache where from_id=uid or to_id=uid;
      perform app_private.mock_transit_routing(uid);
      update public.profiles set region=region_name where user_id=uid;
    end if;
    if action='save_profile' then
      if body->>'gender' is null or body->>'gender' not in ('여성','남성','기타')
        then raise exception '성별을 선택해 주세요.'; end if;
      select f.photo_path into photo from public.face_verifications f join public.private_user_data u
        on f.user_id=u.user_id and f.verified_at=u.face_at where f.user_id=uid order by f.id desc limit 1;
      if photo is null or jsonb_typeof(body->'interests') is distinct from 'array' or jsonb_array_length(body->'interests') not between 1 and 10
        then raise exception '사진 인증과 관심사를 확인해 주세요.'; end if;
      insert into public.profiles(user_id,nickname,gender,photo_path,bio,region,last_active)
      select uid,trim(body->>'nickname'),body->>'gender',photo,trim(body->>'bio'),l.region,t
      from public.user_locations l where l.user_id=uid
      on conflict(user_id) do update set nickname=excluded.nickname,gender=excluded.gender,photo_path=excluded.photo_path,bio=excluded.bio,last_active=t;
      delete from public.user_interests where user_id=uid;
      insert into public.user_interests select uid,i from jsonb_array_elements_text(body->'interests') i group by i;
      update public.private_user_data set status='ACTIVE' where user_id=uid and status='PENDING';
      if found then perform app_private.event(uid,'signup_completed'); end if;
    end if;
  end if;
  return jsonb_build_object('ok',true);
end $$;
