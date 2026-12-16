-- Run against the active schema after both fresh install and upgrade.
do $$
begin
  assert not exists(select 1 from information_schema.columns
    where table_schema in ('public','app_private') and column_name='social_mode'),
    'Retired profile column exists';
  assert not exists(select 1 from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid=p.pronamespace
    where n.nspname in ('public','app_private') and (
      p.proname ~ '^(social_preferences|meeting_intent|meeting_intent_mode_change|friend_match_batch|friend_discovery|friend_group_before_pilot|friend_match_ready_legacy.*|friend_match_ready_before_socialing|dev_seed_email|dev_mock_enabled)$'
      or p.prosrc ~* 'social_mode|socialMode|social_preferences|friend_match_batch\(')),
    'Retired routine or routine reference exists';
  assert not exists(select 1 from information_schema.triggers
    where trigger_schema in ('public','app_private')
      and trigger_name in ('meeting_intent_mode_change','social_story_mode_revision')),
    'Retired trigger exists';
  assert not exists(select 1 from app_private.intent_presets where situation ? 'modes'),
    'Retired situation metadata exists';
  assert not exists(select 1 from cron.job where command ~ 'friend_match_batch|meeting_intent_mode_change'),
    'Retired job exists';
  assert to_regclass('app_private.meeting_intents') is null, 'Duplicate intent table exists';
  assert to_regprocedure('app_private.socialing_match_batch()') is not null, 'Socialing match batch missing';
  assert not has_function_privilege('authenticated','app_private.maintain_socialing_offers()','EXECUTE'),
    'Offer maintenance exposed as a user action';
end $$;

do $$
begin
  assert not exists(select 1 from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid=p.pronamespace
    where n.nspname in ('public','app_private') and (
      p.proname in ('discovery','discovery_page','recommendations','notify_intent_revision')
      or p.prosrc ~ '\mdiscovery_exposure\M'
      or p.prosrc ~ $retired$'(discovery_map|create_group|needsConsent)'$retired$
      or (p.proname ~ '^app_query' and p.prosrc ~ $retired$'recommendations'$retired$))),
    'Retired server action, routine or response key exists';
  assert to_regclass('app_private.friend_group_waiting') is null, 'Retired queue index exists';
  assert to_regclass('app_private.discovery_exposure') is null, 'Retired browse exposure table exists';
  assert not exists(select 1 from pg_trigger where tgname in ('invitation_consent_revision',
    'notify_universal_intent_revision','social_story_discovery_revision','wishlist_discovery_revision',
    'wishlist_delete_discovery_revision')), 'Retired browse fan-out trigger exists';
  assert not exists(select 1 from pg_constraint where conrelid='app_private.friend_group_queue'::regclass
    and pg_get_constraintdef(oid) like '%WAITING%'), 'Retired queue state is still accepted';
  assert not exists(select 1 from app_private.friend_group_queue where state='WAITING'), 'Queue rows were not migrated';
  assert to_regprocedure('app_private.group_invite_candidates(uuid,integer,text,uuid)') is not null;
  assert not has_function_privilege('authenticated','app_private.group_invite_candidates(uuid,integer,text,uuid)','EXECUTE');
end $$;

-- V16.1 (migration 145): dead objects stay dropped; lease-aware overloads stay.
do $$
begin
  assert to_regprocedure('app_private.intent_rank(numeric,numeric,numeric,numeric,int,numeric,numeric,numeric)') is null, 'Dead intent_rank exists';
  assert to_regprocedure('app_private.group_card_v61(uuid,uuid)') is null, 'Dead group_card_v61 exists';
  assert to_regprocedure('app_private.group_route_authorized_v61(app_private.group_route_requests)') is null, 'Dead group_route_authorized_v61 exists';
  assert to_regprocedure('app_private.legacy_invite_pair(uuid,uuid)') is null, 'Dead legacy_invite_pair exists';
  assert to_regprocedure('public.store_route(uuid,uuid,uuid,uuid,int)') is null, 'Dead store_route exists';
  assert to_regprocedure('public.store_kakao_route(uuid,uuid,uuid,uuid,int,text)') is null, 'Superseded store_kakao_route exists';
  assert to_regprocedure('public.kakao_route_current(uuid,uuid,uuid,uuid)') is null, 'Superseded kakao_route_current exists';
  assert to_regprocedure('app_private.recruitment_refresh(uuid,uuid,uuid,jsonb,bool)') is null, 'Superseded recruitment_refresh exists';
  assert to_regprocedure('app_private.friend_group_repeat_30d(timestamptz,timestamptz)') is null, 'Dead friend_group_repeat_30d exists';
  assert to_regprocedure('app_private.friend_group_pilot(uuid[],timestamptz,timestamptz)') is null, 'Dead friend_group_pilot exists';
  assert to_regclass('app_private.trust_metrics') is null, 'Dead trust_metrics view exists';
  assert to_regclass('app_private.mvp_metrics') is null, 'Dead mvp_metrics view exists';
  assert to_regprocedure('public.store_kakao_route(uuid,uuid,uuid,uuid,int,text,uuid)') is not null, 'Lease-aware store_kakao_route missing';
  assert to_regprocedure('public.kakao_route_current(uuid,uuid,uuid,uuid,uuid)') is not null, 'Lease-aware kakao_route_current missing';
  assert to_regprocedure('app_private.recruitment_refresh(uuid,uuid,uuid,jsonb,bool,bool)') is not null, 'Current recruitment_refresh missing';
end $$;

-- V17.1 (migration 152): retired-action wrappers stay public with their
-- original grants; the previous bodies live in app_private, unreachable
-- from browser roles.
do $$
declare routine text;
begin
  foreach routine in array array[
    'v82_people(text,jsonb)','universal_intent(text,jsonb)','v7_discovery(text,jsonb)',
    'lightning_write(text,jsonb)','lightning_read(text,jsonb)','social_story(text,jsonb)',
    'group_experience_write(text,jsonb)','v7_market(text,jsonb)','experience_catalog(text,jsonb)'] loop
    assert to_regprocedure('public.'||routine) is not null, 'Missing wrapper public.'||routine;
    assert to_regprocedure('app_private.'||routine) is not null, 'Missing retired body app_private.'||routine;
    assert has_function_privilege('authenticated','public.'||routine,'EXECUTE'),
      'Wrapper grant changed public.'||routine;
    assert not has_function_privilege('authenticated','app_private.'||routine,'EXECUTE'),
      'Retired body exposed app_private.'||routine;
    assert not has_function_privilege('anon','app_private.'||routine,'EXECUTE'),
      'Retired body exposed to anon app_private.'||routine;
  end loop;
  assert has_function_privilege('anon','public.v7_market(text,jsonb)','EXECUTE'),
    'v7_market anon grant changed';
  assert not has_function_privilege('anon','public.v82_people(text,jsonb)','EXECUTE');
  assert not has_function_privilege('anon','public.universal_intent(text,jsonb)','EXECUTE');
  assert not has_function_privilege('anon','public.group_recruitment(text,jsonb)','EXECUTE');
  assert has_function_privilege('authenticated','public.group_recruitment(text,jsonb)','EXECUTE');
  assert not has_function_privilege('authenticated','public.group_recruitment_before_pilot(text,jsonb)','EXECUTE');
  assert to_regprocedure('public.group_journey_lightning(uuid,boolean)') is not null;
  assert to_regprocedure('app_private.group_journey_lightning(uuid,boolean)') is not null;
  assert has_function_privilege('authenticated','public.group_journey_lightning(uuid,boolean)','EXECUTE');
  assert not has_function_privilege('authenticated','app_private.group_journey_lightning(uuid,boolean)','EXECUTE');
  assert not has_function_privilege('anon','public.group_journey_lightning(uuid,boolean)','EXECUTE');
end $$;
