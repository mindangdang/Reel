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

-- V17.1 (migration 153): the retired branches are removed from the private
-- bodies themselves, not only blocked by the 152 wrappers. Scoped per
-- routine because preserved actions reuse some words elsewhere (for
-- example experience_catalog 'candidates' and universal_intent 'list').
do $$
declare bodies jsonb;
begin
  select jsonb_object_agg(p.proname,p.prosrc) into bodies
  from pg_catalog.pg_proc p join pg_catalog.pg_namespace n on n.oid=p.pronamespace
  where (n.nspname='app_private' and p.proname in (
      'lightning_read','lightning_write','social_story','group_experience_write',
      'v7_market','experience_catalog','group_journey_lightning',
      'universal_intent','v7_discovery'))
     or (n.nspname='public' and p.proname='group_recruitment_before_pilot');
  assert bodies->>'lightning_read' !~ $r$'(groups|candidates|venues)'$r$, 'Retired lightning_read branch exists';
  assert bodies->>'lightning_write' !~ $r$'(create|revise)'$r$, 'Retired lightning_write branch exists';
  assert bodies->>'lightning_write' !~ 'lightning_schedule', 'Retired lightning schedule call exists';
  assert bodies->>'social_story' !~ $r$'(set|set_v7)'$r$, 'Retired social_story branch exists';
  assert bodies->>'social_story' !~ $r$'canPost',true$r$, 'Story posting reported on';
  assert bodies->>'group_experience_write' !~ $r$'(availability_set|quest_start|role_claim)'$r$,
    'Retired group_experience_write branch exists';
  assert bodies->>'v7_market' !~ $r$'wait'$r$, 'Retired v7_market wait branch exists';
  assert bodies->>'experience_catalog' !~ $r$'feed'$r$, 'Retired experience_catalog feed branch exists';
  assert bodies->>'group_journey_lightning' ~ 'journey_shared=false'
    and bodies->>'group_journey_lightning' !~ 'journey_shared=share',
    'Journey sharing can still be turned on in the body';
  assert bodies->>'universal_intent' !~ $r$'(save|reactivate)'$r$, 'Retired universal_intent branch exists';
  assert bodies->>'v7_discovery' !~ $r$'(search|profile)'$r$, 'Retired v7_discovery branch exists';
  assert bodies->>'v7_discovery' !~ 'v7_queue_routes', 'Retired discovery route queueing exists';
  assert bodies->>'group_recruitment_before_pilot' !~ $r$'(list|apply)'$r$,
    'Retired group_recruitment branch exists';
  assert bodies->>'group_recruitment_before_pilot' !~ 'recruitment_page',
    'Retired recruitment list call exists';
  assert bodies->>'group_recruitment_before_pilot' !~ 'insert into app_private.group_recruitment_consent',
    'New recruitment consent can still be recorded in the body';
  assert bodies->>'group_recruitment_before_pilot' ~ $r$next_status not in \('PAUSED','CLOSED'\)$r$,
    'Recruitment can still be reopened in the body';
  -- Helpers whose only caller was a removed branch stay dropped; helpers
  -- still used by preserved paths stay.
  assert to_regprocedure('app_private.recruitment_page(uuid,jsonb,text,integer,integer)') is null,
    'Dead recruitment_page exists';
  assert to_regprocedure('app_private.lightning_schedule(jsonb,timestamptz)') is null,
    'Dead lightning_schedule exists';
  assert to_regprocedure('app_private.v7_queue_routes(uuid,uuid)') is null,
    'Dead v7_queue_routes exists';
  assert to_regprocedure('app_private.v7_options(uuid,text,uuid,text)') is not null,
    'Preserved v7_options missing';
  assert to_regprocedure('app_private.parse_intent_terms(jsonb,uuid)') is not null,
    'Preserved parse_intent_terms missing';
  assert to_regprocedure('app_private.story_jpeg(bytea)') is not null,
    'Preserved story_jpeg missing';
  assert to_regprocedure('app_private.activity_candidates(uuid,uuid,integer)') is not null,
    'Preserved activity_candidates missing';
end $$;
