-- Catalog v1 uses the IDs and ordering of SwiftUI PR #27, 2a97609.
-- Labels already stored for the original ten IDs remain available to legacy callers.
alter table public.interests add column catalog_category text,
  add column catalog_category_order smallint, add column catalog_item_order smallint;
insert into public.interests(id,label,catalog_category,catalog_category_order,catalog_item_order)
values
  ('coffee','coffee','food',0,0),
  ('food','food','food',0,1),
  ('dessert','dessert','food',0,2),
  ('bakery','bakery','food',0,3),
  ('brunch','brunch','food',0,4),
  ('cooking','cooking','food',0,5),
  ('baking','baking','food',0,6),
  ('homecafe','homecafe','food',0,7),
  ('tea','tea','food',0,8),
  ('wine','wine','food',0,9),
  ('cocktail','cocktail','food',0,10),
  ('beer','beer','food',0,11),
  ('whisky','whisky','food',0,12),
  ('makgeolli','makgeolli','food',0,13),
  ('spicy','spicy','food',0,14),
  ('streetfood','streetfood','food',0,15),
  ('tteokbokki','tteokbokki','food',0,16),
  ('bbq','bbq','food',0,17),
  ('sushi','sushi','food',0,18),
  ('noodles','noodles','food',0,19),
  ('vegan','vegan','food',0,20),
  ('latenight','latenight','food',0,21),
  ('run','run','active',1,0),
  ('hiking','hiking','active',1,1),
  ('climbing','climbing','active',1,2),
  ('gym','gym','active',1,3),
  ('yoga','yoga','active',1,4),
  ('pilates','pilates','active',1,5),
  ('swimming','swimming','active',1,6),
  ('cycling','cycling','active',1,7),
  ('tennis','tennis','active',1,8),
  ('badminton','badminton','active',1,9),
  ('pingpong','pingpong','active',1,10),
  ('soccer','soccer','active',1,11),
  ('basketball','basketball','active',1,12),
  ('baseball','baseball','active',1,13),
  ('bowling','bowling','active',1,14),
  ('golf','golf','active',1,15),
  ('surfing','surfing','active',1,16),
  ('snow','snow','active',1,17),
  ('skate','skate','active',1,18),
  ('boxing','boxing','active',1,19),
  ('dance','dance','active',1,20),
  ('diving','diving','active',1,21),
  ('walk','walk','out',2,0),
  ('hangang','hangang','out',2,1),
  ('travel','travel','out',2,2),
  ('daytrip','daytrip','out',2,3),
  ('drive','drive','out',2,4),
  ('camping','camping','out',2,5),
  ('beach','beach','out',2,6),
  ('nightview','nightview','out',2,7),
  ('stargazing','stargazing','out',2,8),
  ('themepark','themepark','out',2,9),
  ('popup','popup','out',2,10),
  ('market','market','out',2,11),
  ('palace','palace','out',2,12),
  ('festival','festival','out',2,13),
  ('fishing','fishing','out',2,14),
  ('sauna','sauna','out',2,15),
  ('alley','alley','out',2,16),
  ('show','show','art',3,0),
  ('photo','photo','art',3,1),
  ('film','film','art',3,2),
  ('drawing','drawing','art',3,3),
  ('lettering','lettering','art',3,4),
  ('pottery','pottery','art',3,5),
  ('knitting','knitting','art',3,6),
  ('woodwork','woodwork','art',3,7),
  ('flower','flower','art',3,8),
  ('diary','diary','art',3,9),
  ('candle','candle','art',3,10),
  ('blocks','blocks','art',3,11),
  ('design','design','art',3,12),
  ('architecture','architecture','art',3,13),
  ('video','video','art',3,14),
  ('movie','movie','screen',4,0),
  ('kdrama','kdrama','screen',4,1),
  ('binge','binge','screen',4,2),
  ('anime','anime','screen',4,3),
  ('romcom','romcom','screen',4,4),
  ('horror','horror','screen',4,5),
  ('thriller','thriller','screen',4,6),
  ('scifi','scifi','screen',4,7),
  ('indiefilm','indiefilm','screen',4,8),
  ('documentary','documentary','screen',4,9),
  ('variety','variety','screen',4,10),
  ('webtoon','webtoon','screen',4,11),
  ('musical','musical','screen',4,12),
  ('theater','theater','screen',4,13),
  ('comedy','comedy','screen',4,14),
  ('music','music','music',5,0),
  ('concert','concert','music',5,1),
  ('musicfest','musicfest','music',5,2),
  ('kpop','kpop','music',5,3),
  ('hiphop','hiphop','music',5,4),
  ('rnb','rnb','music',5,5),
  ('indiemusic','indiemusic','music',5,6),
  ('rock','rock','music',5,7),
  ('jazz','jazz','music',5,8),
  ('classical','classical','music',5,9),
  ('edm','edm','music',5,10),
  ('karaoke','karaoke','music',5,11),
  ('guitar','guitar','music',5,12),
  ('piano','piano','music',5,13),
  ('vinyl','vinyl','music',5,14),
  ('songwriting','songwriting','music',5,15),
  ('busking','busking','music',5,16),
  ('game','game','game',6,0),
  ('escape','escape','game',6,1),
  ('console','console','game',6,2),
  ('pcgame','pcgame','game',6,3),
  ('mobilegame','mobilegame','game',6,4),
  ('arcade','arcade','game',6,5),
  ('darts','darts','game',6,6),
  ('billiards','billiards','game',6,7),
  ('puzzle','puzzle','game',6,8),
  ('cards','cards','game',6,9),
  ('mafia','mafia','game',6,10),
  ('mystery','mystery','game',6,11),
  ('quiz','quiz','game',6,12),
  ('chess','chess','game',6,13),
  ('book','book','learn',7,0),
  ('novel','novel','learn',7,1),
  ('poetry','poetry','learn',7,2),
  ('bookshop','bookshop','learn',7,3),
  ('writing','writing','learn',7,4),
  ('language','language','learn',7,5),
  ('history','history','learn',7,6),
  ('science','science','learn',7,7),
  ('space','space','learn',7,8),
  ('philosophy','philosophy','learn',7,9),
  ('psychology','psychology','learn',7,10),
  ('money','money','learn',7,11),
  ('podcast','podcast','learn',7,12),
  ('coding','coding','learn',7,13),
  ('ai','ai','learn',7,14),
  ('startup','startup','learn',7,15),
  ('fashion','fashion','style',8,0),
  ('vintage','vintage','style',8,1),
  ('sneakers','sneakers','style',8,2),
  ('makeup','makeup','style',8,3),
  ('skincare','skincare','style',8,4),
  ('perfume','perfume','style',8,5),
  ('nail','nail','style',8,6),
  ('tattoo','tattoo','style',8,7),
  ('accessory','accessory','style',8,8),
  ('interior','interior','style',8,9),
  ('minimal','minimal','style',8,10),
  ('stationery','stationery','style',8,11),
  ('dog','dog','nature',9,0),
  ('cat','cat','nature',9,1),
  ('smallpets','smallpets','nature',9,2),
  ('aquarium','aquarium','nature',9,3),
  ('birds','birds','nature',9,4),
  ('plants','plants','nature',9,5),
  ('garden','garden','nature',9,6),
  ('forest','forest','nature',9,7),
  ('shelter','shelter','nature',9,8),
  ('environment','environment','nature',9,9),
  ('mbti','mbti','mind',10,0),
  ('astrology','astrology','mind',10,1),
  ('tarot','tarot','mind',10,2),
  ('saju','saju','mind',10,3),
  ('meditation','meditation','mind',10,4),
  ('journaling','journaling','mind',10,5),
  ('volunteering','volunteering','mind',10,6),
  ('morning','morning','mind',10,7),
  ('napping','napping','mind',10,8),
  ('deeptalk','deeptalk','daily',11,0),
  ('memes','memes','daily',11,1),
  ('jokes','jokes','daily',11,2),
  ('homebody','homebody','daily',11,3),
  ('convenience','convenience','daily',11,4),
  ('photobooth','photobooth','daily',11,5),
  ('gadgets','gadgets','daily',11,6),
  ('cars','cars','daily',11,7),
  ('collecting','collecting','daily',11,8)
on conflict(id) do update set catalog_category=excluded.catalog_category,
  catalog_category_order=excluded.catalog_category_order,catalog_item_order=excluded.catalog_item_order;

create function public.interest_catalog_v1() returns jsonb
language sql stable security definer set search_path='' as $$
  select jsonb_build_object('version',1,'categories',jsonb_agg(
    jsonb_build_object('id',c.catalog_category,'items',c.items) order by c.catalog_category_order))
  from (select catalog_category,catalog_category_order,
    jsonb_agg(id order by catalog_item_order) items from public.interests
    where catalog_category is not null group by catalog_category,catalog_category_order) c
$$;
revoke all on function public.interest_catalog_v1() from public;
grant execute on function public.interest_catalog_v1() to anon,authenticated;

-- Global eligible-member counts, withheld for fewer than five members.
-- In non-mock environments fixtures cannot qualify via v12_member.
create function public.interest_popularity_v1() returns jsonb
language sql stable security definer set search_path='' as $$
  with eligible as materialized (
    select p.user_id from public.private_user_data p
    where p.status='ACTIVE' and app_private.active(p.user_id)
      and (app_private.mock() or app_private.v12_member(p.user_id))
  ), popularity as (
    select u.interest_id,count(*) n from public.user_interests u join eligible e on e.user_id=u.user_id
    group by u.interest_id
  )
  select jsonb_build_object('version',1,'items',jsonb_agg(jsonb_build_object('id',i.id,
    'count',case when p.n>=5 then p.n end) order by i.id))
  from public.interests i left join popularity p on p.interest_id=i.id
  where i.catalog_category is not null and auth.uid() is not null
$$;
revoke all on function public.interest_popularity_v1() from public,anon;
grant execute on function public.interest_popularity_v1() to authenticated;

create function app_private.v174_store_profile(who uuid, name text, gender_value text, biography text, selected text[], native boolean)
returns void language plpgsql set search_path='' as $$
declare photo text; region_value text;
begin
  select f.photo_path into photo from public.face_verifications f join public.private_user_data u
    on f.user_id=u.user_id and f.verified_at=u.face_at where f.user_id=who order by f.id desc limit 1;
  select region into region_value from public.user_locations where user_id=who;
  if photo is null or region_value is null then raise exception '사진 인증과 활동 지역을 확인해 주세요.'; end if;
  insert into public.profiles(user_id,nickname,gender,photo_path,bio,region,last_active)
  values(who,name,gender_value,photo,biography,region_value,app_private.clock())
  on conflict(user_id) do update set nickname=excluded.nickname,gender=excluded.gender,
    photo_path=excluded.photo_path,bio=excluded.bio,region=excluded.region,last_active=excluded.last_active;
  delete from public.user_interests i where i.user_id=who and (native or i.interest_id=any(
    array['coffee','walk','photo','book','run','show','food','movie','music','game']));
  insert into public.user_interests(user_id,interest_id)
    select who,id from unnest(selected) id on conflict do nothing;
  update public.private_user_data set status='ACTIVE' where user_id=who and status='PENDING';
  if found then perform app_private.event(who,'signup_completed'); end if;
end $$;
revoke all on function app_private.v174_store_profile(uuid,text,text,text,text[],boolean)
  from public,anon,authenticated,service_role;

-- NFC plus Unicode scalar length is stable across Swift and PostgreSQL.
create function app_private.v174_visible_text(value text) returns boolean
language sql immutable strict set search_path='' as $$
  select length(regexp_replace(value,'[[:space:][:cntrl:]' ||
    U&'\00AD\034F\061C\115F\1160\180E\2000-\200F\2028-\202F\205F-\206F\2800\3000\3164\FE00-\FE0F\FEFF\FFA0' ||
    ']','','g'))>0
$$;
revoke all on function app_private.v174_visible_text(text) from public,anon,authenticated,service_role;

create function app_private.v174_onboarding_state(who uuid) returns jsonb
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
    'region',l.region,'hasCurrentLocation',l.point is not null,
    'profile',case when p.user_id is not null then jsonb_build_object('nickname',p.nickname,
      'gender',case p.gender when '여성' then 'female' when '남성' then 'male' when '기타' then 'other' else 'undisclosed' end,
      'bio',p.bio,'interests',(select coalesce(jsonb_agg(i.interest_id order by i.interest_id),'[]')
        from public.user_interests i where i.user_id=who)) end)
  from app_private.v12_settings s
  left join public.private_user_data u on u.user_id=who
  left join public.user_locations l on l.user_id=who
  left join public.profiles p on p.user_id=who
$$;
revoke all on function app_private.v174_onboarding_state(uuid) from public,anon,authenticated,service_role;

create function public.native_onboarding_v1(action text,body jsonb default '{}') returns jsonb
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
  if action='region' then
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
    if gender_value is null or char_length(name) not between 1 and 24 or char_length(biography) not between 5 and 60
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
revoke all on function public.native_onboarding_v1(text,jsonb) from public,anon,service_role;
grant execute on function public.native_onboarding_v1(text,jsonb) to authenticated;

-- The frozen client keeps its existing form contract.
create or replace function app_private.onboarding(uid uuid, action text, body jsonb) returns jsonb language plpgsql set search_path = '' as $$
declare t timestamptz := app_private.clock(); loc extensions.geography; region_name text;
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
      if action='set_location' and body->'keepCurrentPosition'='true'::jsonb
        and body->>'lon' is null and body->>'lat' is null then
        insert into public.user_locations(user_id,point,region) values(uid,null,region_name)
          on conflict(user_id) do update set region=excluded.region;
      else
        loc := case when body->>'lon' is null and body->>'lat' is null then null
          else app_private.points((body->>'lon')::double precision,(body->>'lat')::double precision) end;
        insert into public.user_locations(user_id,point,region) values(uid,loc,region_name)
          on conflict(user_id) do update set point=excluded.point,region=excluded.region,revision=gen_random_uuid();
        delete from public.transit_time_cache where from_id=uid or to_id=uid;
        perform app_private.mock_transit_routing(uid);
      end if;
      update public.profiles set region=region_name where user_id=uid;
    end if;
    if action='save_profile' then
      if body->>'gender' is null or body->>'gender' not in ('여성','남성','기타')
        then raise exception '성별을 선택해 주세요.'; end if;
      if jsonb_typeof(body->'interests') is distinct from 'array' or jsonb_array_length(body->'interests') not between 1 and 10
        then raise exception '사진 인증과 관심사를 확인해 주세요.'; end if;
      perform app_private.v174_store_profile(uid,trim(body->>'nickname'),body->>'gender',trim(body->>'bio'),
        array(select jsonb_array_elements_text(body->'interests')),false);
    end if;
  end if;
  return jsonb_build_object('ok',true);
end $$;
