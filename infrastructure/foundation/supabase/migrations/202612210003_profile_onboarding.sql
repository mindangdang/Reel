-- R1-B isolated Gate 2a; forward-only; local synthetic policies.
create table reel_private.policy_version (
 policy_id text not null,version text not null,required boolean not null,active boolean not null default false,document_ref text not null,
 primary key(policy_id,version)
);
create unique index policy_current on reel_private.policy_version(policy_id) where active;
insert into reel_private.policy_version values
 ('terms','local-v1',true,true,'local-only:terms'),
 ('privacy','local-v1',true,true,'local-only:privacy'),
 ('location','local-v1',true,true,'local-only:location'),
 ('marketing','local-v1',false,true,'local-only:marketing');
create table reel_private.consent_record (
 id bigint generated always as identity primary key,account_id uuid not null references reel_private.user_account,
 policy_id text not null,version text not null,granted boolean not null,recorded_at timestamptz not null default clock_timestamp(),
 foreign key(policy_id,version) references reel_private.policy_version
);
create index consent_latest on reel_private.consent_record(account_id,policy_id,version,id desc);
create table reel_private.interest(id text primary key);
-- SwiftUI InterestCatalog IDs; no fabricated people counts.
insert into reel_private.interest values ('coffee'),('food'),('dessert'),('bakery'),('brunch'),('cooking'),('baking'),('homecafe'),('tea'),('wine'),('cocktail'),('beer'),('whisky'),('makgeolli'),('spicy'),('streetfood'),('tteokbokki'),('bbq'),('sushi'),('noodles'),('vegan'),('latenight'),('run'),('hiking'),('climbing'),('gym'),('yoga'),('pilates'),('swimming'),('cycling'),('tennis'),('badminton'),('pingpong'),('soccer'),('basketball'),('baseball'),('bowling'),('golf'),('surfing'),('snow'),('skate'),('boxing'),('dance'),('diving'),('walk'),('hangang'),('travel'),('daytrip'),('drive'),('camping'),('beach'),('nightview'),('stargazing'),('themepark'),('popup'),('market'),('palace'),('festival'),('fishing'),('sauna'),('alley'),('show'),('photo'),('film'),('drawing'),('lettering'),('pottery'),('knitting'),('woodwork'),('flower'),('diary'),('candle'),('blocks'),('design'),('architecture'),('video'),('movie'),('kdrama'),('binge'),('anime'),('romcom'),('horror'),('thriller'),('scifi'),('indiefilm'),('documentary'),('variety'),('webtoon'),('musical'),('theater'),('comedy'),('music'),('concert'),('musicfest'),('kpop'),('hiphop'),('rnb'),('indiemusic'),('rock'),('jazz'),('classical'),('edm'),('karaoke'),('guitar'),('piano'),('vinyl'),('songwriting'),('busking'),('game'),('escape'),('console'),('pcgame'),('mobilegame'),('arcade'),('darts'),('billiards'),('puzzle'),('cards'),('mafia'),('mystery'),('quiz'),('chess'),('book'),('novel'),('poetry'),('bookshop'),('writing'),('language'),('history'),('science'),('space'),('philosophy'),('psychology'),('money'),('podcast'),('coding'),('ai'),('startup'),('fashion'),('vintage'),('sneakers'),('makeup'),('skincare'),('perfume'),('nail'),('tattoo'),('accessory'),('interior'),('minimal'),('stationery'),('dog'),('cat'),('smallpets'),('aquarium'),('birds'),('plants'),('garden'),('forest'),('shelter'),('environment'),('mbti'),('astrology'),('tarot'),('saju'),('meditation'),('journaling'),('volunteering'),('morning'),('napping'),('deeptalk'),('memes'),('jokes'),('homebody'),('convenience'),('photobooth'),('gadgets'),('cars'),('collecting');
create table reel_private.profile (
 account_id uuid primary key references reel_private.user_account,
 nickname text,intro text,region text,optional jsonb not null default '{}',revision bigint not null default 0
);
create table reel_private.user_interest (
 account_id uuid not null references reel_private.user_account,
 interest_id text not null references reel_private.interest,primary key(account_id,interest_id)
);
create table reel_private.media_asset (
 id uuid primary key default gen_random_uuid(),account_id uuid not null references reel_private.user_account,
 state text not null default 'pending' check(state in ('pending','active','retired')),
 object_name text generated always as (account_id::text || '/' || id::text || '.png') stored unique
);
create unique index media_one_pending on reel_private.media_asset(account_id) where state='pending';
create unique index media_one_active on reel_private.media_asset(account_id) where state='active';
insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types) values
 ('reel-profile-photos','reel-profile-photos',false,5242880,array['image/png']),
 ('reel-verification-originals','reel-verification-originals',false,null,null);
-- No client storage policy, including SELECT/signing. Edge mediates bytes.
alter table reel_private.policy_version enable row level security;
alter table reel_private.consent_record enable row level security;
alter table reel_private.interest enable row level security;
alter table reel_private.profile enable row level security;
alter table reel_private.user_interest enable row level security;
alter table reel_private.media_asset enable row level security;
revoke all on all tables in schema reel_private from public,anon,authenticated,service_role;
create function reel_private.profile_actor() returns uuid language plpgsql volatile set search_path='' as $$
declare a uuid := reel_private.require_capability('profile');
begin
 perform pg_advisory_xact_lock(hashtextextended('profile:'||a::text,0));
 return a;
end $$;
-- Registration changes capability. Exclusive guard FIRST; no lock upgrade.
create function reel_private.registration_actor() returns uuid language plpgsql volatile set search_path='' as $$
declare s uuid := reel_private.live_subject(); a uuid;
begin
 select i.account_id into a from reel_private.auth_identity i join reel_private.account_guard g on g.principal_id=i.account_id
 where i.auth_user_id=s and not g.access_revoked for update of g;
 if not found then raise sqlstate 'PT404' using message='RESOURCE_NOT_FOUND'; end if;
 if reel_private.account_capability(a)->>'profileAllowed' <> 'true' then raise sqlstate 'PT403' using message='ACCOUNT_RESTRICTED'; end if;
 perform pg_advisory_xact_lock(hashtextextended('profile:'||a::text,0));
 return a;
end $$;
create function reel_private.current_consents(a uuid) returns jsonb language sql stable set search_path='' as $$
 select coalesce(jsonb_agg(jsonb_build_object('policyId',p.policy_id,'version',p.version,'required',p.required,
 'documentRef',p.document_ref,'granted',coalesce(c.granted,false)) order by p.policy_id),'[]'::jsonb)
 from reel_private.policy_version p left join lateral (select granted from reel_private.consent_record r
 where r.account_id=a and r.policy_id=p.policy_id and r.version=p.version order by id desc limit 1) c on true where p.active
$$;
create function reel_private.profile_data(a uuid) returns jsonb language sql stable set search_path='' as $$
 select jsonb_build_object('nickname',p.nickname,'intro',p.intro,'region',p.region,'optional',coalesce(p.optional,'{}'::jsonb),
 'revision',coalesce(p.revision,0),'interestIds',coalesce((select jsonb_agg(interest_id order by interest_id)
 from reel_private.user_interest where account_id=a),'[]'::jsonb),
 'photoId',(select id from reel_private.media_asset where account_id=a and state='active'),
 'pendingPhotoId',(select id from reel_private.media_asset where account_id=a and state='pending'))
 from (select a account_id) x left join reel_private.profile p using(account_id)
$$;
create function reel_private.profile_missing(a uuid) returns jsonb language sql stable set search_path='' as $$
 select to_jsonb(array_remove(array[
 case when exists(select 1 from jsonb_array_elements(reel_private.current_consents(a)) c where (c->>'required')::boolean and not (c->>'granted')::boolean) then 'CONSENT_REQUIRED' end,
 case when p->>'nickname' is null then 'NICKNAME_REQUIRED' end,
 case when p->>'intro' is null then 'INTRO_REQUIRED' end,
 case when p->>'region' is null then 'REGION_REQUIRED' end,
 case when jsonb_array_length(p->'interestIds')<3 then 'INTERESTS_REQUIRED' end],null))
 from (select reel_private.profile_data(a) p) x
$$;
create function public.registration_intent_get() returns jsonb language plpgsql volatile security definer set search_path='' as $$
declare a uuid := reel_private.profile_actor();
begin return jsonb_build_object('data',jsonb_build_object('capability',reel_private.account_capability(a),
 'consents',reel_private.current_consents(a),'profile',reel_private.profile_data(a),'missingItems',reel_private.profile_missing(a))); end $$;
create function public.policy_consent_get() returns jsonb language plpgsql volatile security definer set search_path='' as $$
declare a uuid := reel_private.profile_actor();
begin return jsonb_build_object('data',reel_private.current_consents(a)); end $$;
create function public.policy_consent_record(p_policy_id text,p_version text,p_granted boolean,p_idempotency_key uuid) returns jsonb
language plpgsql volatile security definer set search_path='' as $$
declare a uuid := reel_private.profile_actor(); v reel_private.policy_version%rowtype;
 canon text; replay jsonb; result jsonb := '{"data":{"recorded":true}}';
begin
 if p_granted is null then raise sqlstate 'PT422' using message='VALIDATION_FAILED'; end if;
 select * into v from reel_private.policy_version where policy_id=p_policy_id and active for share;
 if not found or v.version is distinct from p_version then raise sqlstate 'PT409' using message='CONSENT_VERSION_STALE'; end if;
 if v.required and not p_granted then raise sqlstate 'PT422' using message='VALIDATION_FAILED'; end if;
 canon := jsonb_build_array(p_policy_id,p_version,p_granted)::text;
 replay := reel_private.receipt_lookup(a,'policy_consent_record',a,p_idempotency_key,canon);
 if replay is not null then return replay; end if;
 if (select granted from reel_private.consent_record where account_id=a and policy_id=p_policy_id and version=p_version order by id desc limit 1) is distinct from p_granted then
 insert into reel_private.consent_record(account_id,policy_id,version,granted) values(a,p_policy_id,p_version,p_granted); end if;
 perform reel_private.receipt_store(a,'policy_consent_record',a,p_idempotency_key,canon,result); return result;
end $$;
create function public.profile_get() returns jsonb language plpgsql volatile security definer set search_path='' as $$
declare a uuid := reel_private.profile_actor();
begin return jsonb_build_object('data',reel_private.profile_data(a)); end $$;
create function public.interest_catalog() returns jsonb language plpgsql volatile security definer set search_path='' as $$
begin perform reel_private.require_capability('profile');
 return jsonb_build_object('data',(select jsonb_agg(id order by id) from reel_private.interest)); end $$;
-- Allowlisted patch. No GPS, verified gender/age, social IDs, or account flags.
create function public.profile_save(p_patch jsonb,p_revision bigint,p_idempotency_key uuid) returns jsonb
language plpgsql volatile security definer set search_path='' as $$
declare a uuid := reel_private.profile_actor(); k text; v jsonb; t text; canon text; replay jsonb; result jsonb; rev bigint;
begin
 if p_patch is null or jsonb_typeof(p_patch)<>'object' or p_patch='{}'::jsonb or p_revision is null or p_revision<0 then
 raise sqlstate 'PT422' using message='VALIDATION_FAILED'; end if;
 for k,v in select key,value from jsonb_each(p_patch) loop
  if k in ('nickname','intro','region') then
   if jsonb_typeof(v)<>'string' then raise sqlstate 'PT422' using message='VALIDATION_FAILED'; end if;
   t := normalize(btrim(v#>>'{}'),NFC);
   if t ~ '[[:cntrl:]]' or (k='nickname' and (char_length(t) not between 1 and 24 or t !~ '[^[:space:]]'))
    or (k='intro' and (char_length(t) not between 5 and 100 or t !~ '[^[:space:]]'))
    or (k='region' and (t !~ '^[가-힣]{1,12}[구시군]$' or t ~ '(특별시|광역시)$' or t in ('서울시','부산시','대구시','인천시','대전시','울산시'))) then
    raise sqlstate 'PT422' using message='VALIDATION_FAILED'; end if;
   p_patch := jsonb_set(p_patch,array[k],to_jsonb(t));
  elsif k='interestIds' then
   if jsonb_typeof(v)<>'array' then raise sqlstate 'PT422' using message='VALIDATION_FAILED'; end if;
   if jsonb_array_length(v)<3 or exists(select 1 from jsonb_array_elements(v) e where jsonb_typeof(e)<>'string'
    or not exists(select 1 from reel_private.interest i where i.id=e#>>'{}'))
    or (select count(distinct e) from jsonb_array_elements(v) e)<>jsonb_array_length(v) then raise sqlstate 'PT422' using message='VALIDATION_FAILED'; end if;
   p_patch := jsonb_set(p_patch,array[k],(select jsonb_agg(e order by e) from jsonb_array_elements(v) e));
  elsif k='optional' then
   if jsonb_typeof(v)<>'object' then raise sqlstate 'PT422' using message='VALIDATION_FAILED'; end if;
   if exists(select 1 from jsonb_each(v) f where not (
    (f.key='height' and jsonb_typeof(f.value)='number' and f.value::text ~ '^(14[0-9]|1[5-9][0-9]|200)$')
    or (f.key='mbti' and jsonb_typeof(f.value)='string' and (f.value#>>'{}') ~ '^[EI][NS][TF][JP]$')
    or (f.key in ('drinking','smoking','exercise','pets','texting','weekend') and f.value in ('"none"'::jsonb,'"sometimes"'::jsonb,'"often"'::jsonb))
    or (f.key in ('school','major','job') and jsonb_typeof(f.value)='string' and char_length(f.value#>>'{}')<=100)
   )) then raise sqlstate 'PT422' using message='VALIDATION_FAILED'; end if;
  else raise sqlstate 'PT422' using message='VALIDATION_FAILED'; end if;
 end loop;
 canon := normalize(jsonb_build_array(p_revision,p_patch)::text,NFC);
 replay := reel_private.receipt_lookup(a,'profile_save',a,p_idempotency_key,canon);
 if replay is not null then return replay; end if;
 insert into reel_private.profile(account_id) values(a) on conflict do nothing;
 update reel_private.profile set nickname=coalesce(p_patch->>'nickname',nickname),intro=coalesce(p_patch->>'intro',intro),
 region=coalesce(p_patch->>'region',region),optional=coalesce(p_patch->'optional',optional),revision=revision+1
 where account_id=a and revision=p_revision returning revision into rev;
 if not found then raise sqlstate 'PT409' using message='VERSION_CONFLICT'; end if;
 if p_patch?'interestIds' then
 delete from reel_private.user_interest where account_id=a;
 insert into reel_private.user_interest select a,e from jsonb_array_elements_text(p_patch->'interestIds') e; end if;
 result := jsonb_build_object('data',jsonb_build_object('revision',rev));
 perform reel_private.receipt_store(a,'profile_save',a,p_idempotency_key,canon,result); return result;
end $$;
create function public.registration_complete(p_idempotency_key uuid) returns jsonb language plpgsql volatile security definer set search_path='' as $$
declare a uuid := reel_private.registration_actor(); replay jsonb;
begin
 lock table reel_private.policy_version in share mode;
 if reel_private.profile_missing(a)<>'[]'::jsonb then raise sqlstate 'PT403' using message='REGISTRATION_INCOMPLETE'; end if;
 replay := reel_private.receipt_lookup(a,'registration_complete',a,p_idempotency_key,'{}');
 if replay is null then
  if not (select registration_complete from reel_private.user_account where id=a) then
   insert into reel_private.operation(action,target_id,operation_id) values('registration_complete',a,a);
   perform reel_private.change_account_guard(a,false);
   update reel_private.user_account set registration_complete=true where id=a;
  end if;
  perform reel_private.receipt_store(a,'registration_complete',a,p_idempotency_key,'{}','{"data":{"completed":true}}');
 end if;
 return jsonb_build_object('data',reel_private.account_capability(a));
end $$;
-- Immutable upload reservation; replacement activates atomically.
create function reel_private.photo_mutable(a uuid) returns void language plpgsql stable set search_path='' as $$
begin
 if (select face_status from reel_private.user_account where id=a) <> 'not_started' then
 raise sqlstate 'PT403' using message='PHOTO_REAUTH_REQUIRED'; end if;
end $$;
create function public.profile_photo_reserve(p_idempotency_key uuid) returns jsonb language plpgsql volatile security definer set search_path='' as $$
declare a uuid := reel_private.profile_actor(); asset uuid; replay jsonb; result jsonb;
begin
 perform reel_private.photo_mutable(a);
 replay := reel_private.receipt_lookup(a,'profile_photo_reserve',a,p_idempotency_key,'{}'); if replay is not null then return replay; end if;
 if exists(select 1 from reel_private.media_asset where account_id=a and state='pending') then raise sqlstate 'PT409' using message='INVALID_STATE'; end if;
 insert into reel_private.media_asset(account_id) values(a) returning id into asset;
 result := jsonb_build_object('data',jsonb_build_object('photoId',asset));
 perform reel_private.receipt_store(a,'profile_photo_reserve',a,p_idempotency_key,'{}',result); return result;
end $$;
create function public.profile_photo_access(p_photo_id uuid,p_action text) returns jsonb language plpgsql volatile security definer set search_path='' as $$
declare a uuid := reel_private.profile_actor(); path text;
begin
 if p_action='upload' then perform reel_private.photo_mutable(a); end if;
 select object_name into path from reel_private.media_asset where id=p_photo_id and account_id=a
 and ((p_action='upload' and state='pending') or (p_action='read' and state='active'));
 if not found then raise sqlstate 'PT404' using message='RESOURCE_NOT_FOUND'; end if;
 return jsonb_build_object('data',jsonb_build_object('objectName',path));
end $$;
create function public.profile_photo_commit(p_photo_id uuid,p_idempotency_key uuid) returns jsonb language plpgsql volatile security definer set search_path='' as $$
declare a uuid := reel_private.profile_actor(); path text; replay jsonb; result jsonb := '{"data":{"committed":true}}';
begin
 perform reel_private.photo_mutable(a);
 select object_name into path from reel_private.media_asset where id=p_photo_id and account_id=a and state in ('pending','active');
 if not found then raise sqlstate 'PT404' using message='RESOURCE_NOT_FOUND'; end if;
 replay := reel_private.receipt_lookup(a,'profile_photo_commit',a,p_idempotency_key,p_photo_id::text); if replay is not null then return replay; end if;
 if not exists(select 1 from storage.objects where bucket_id='reel-profile-photos' and name=path) then raise sqlstate 'PT409' using message='INVALID_STATE'; end if;
 insert into reel_private.operation(action,target_id,operation_id) values('profile_photo_commit',a,p_photo_id) on conflict do nothing;
 update reel_private.media_asset set state='retired' where account_id=a and state='active' and id<>p_photo_id;
 update reel_private.media_asset set state='active' where id=p_photo_id;
 perform reel_private.receipt_store(a,'profile_photo_commit',a,p_idempotency_key,p_photo_id::text,result); return result;
end $$;
create function public.profile_photo_delete(p_photo_id uuid,p_idempotency_key uuid) returns jsonb language plpgsql volatile security definer set search_path='' as $$
declare a uuid := reel_private.profile_actor(); replay jsonb; result jsonb := '{"data":{"deleted":true}}';
begin
 perform reel_private.photo_mutable(a);
 if not exists(select 1 from reel_private.media_asset where id=p_photo_id and account_id=a) then raise sqlstate 'PT404' using message='RESOURCE_NOT_FOUND'; end if;
 replay := reel_private.receipt_lookup(a,'profile_photo_delete',a,p_idempotency_key,p_photo_id::text); if replay is not null then return replay; end if;
 update reel_private.media_asset set state='retired' where id=p_photo_id;
 perform reel_private.receipt_store(a,'profile_photo_delete',a,p_idempotency_key,p_photo_id::text,result); return result;
end $$;
revoke execute on all functions in schema reel_private from public,anon,authenticated,service_role;
revoke execute on function public.registration_intent_get(),public.policy_consent_get(),public.policy_consent_record(text,text,boolean,uuid),
 public.profile_get(),public.interest_catalog(),public.profile_save(jsonb,bigint,uuid),public.registration_complete(uuid),
 public.profile_photo_reserve(uuid),public.profile_photo_access(uuid,text),public.profile_photo_commit(uuid,uuid),public.profile_photo_delete(uuid,uuid)
 from public,anon,service_role;
grant execute on function public.registration_intent_get(),public.policy_consent_get(),public.policy_consent_record(text,text,boolean,uuid),
 public.profile_get(),public.interest_catalog(),public.profile_save(jsonb,bigint,uuid),public.registration_complete(uuid),
 public.profile_photo_reserve(uuid),public.profile_photo_access(uuid,text),public.profile_photo_commit(uuid,uuid),public.profile_photo_delete(uuid,uuid)
 to authenticated;
