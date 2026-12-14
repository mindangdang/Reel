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
