-- Isolated predicates, retries and lease fencing. All changes roll back.
begin;
do $$
declare
  run uuid;
  job jsonb;
  retry jsonb;
  media uuid;
  owner_id uuid:=gen_random_uuid();
  audit_id uuid;
  receipt_key uuid:=gen_random_uuid();
  result jsonb;
begin
  assert not has_function_privilege('authenticated','public.worker_retention(integer,boolean)','execute');
  assert not has_function_privilege('authenticated','public.worker_delivery_claim(text)','execute');
  assert not has_table_privilege('service_role','reel_private.retention_policy','update');
  assert not has_table_privilege('service_role','reel_private.legal_hold','delete');

  delete from reel_private.worker_heartbeat;
  for i in 1..3 loop
    run:=gen_random_uuid();
    perform public.worker_heartbeat_begin('lifecycle','w3',run);
    perform public.worker_heartbeat_finish('lifecycle','w3',run,'failed',
      '{"meeting":{"status":"failed","counts":{"failed":1}}}',500);
  end loop;
  assert (select consecutive_failures=3 from reel_private.worker_heartbeat where instance_id='w3');
  assert (select severity='critical' from reel_private.worker_signals() where signal='lifecycle');
  run:=gen_random_uuid();
  perform public.worker_heartbeat_begin('lifecycle','w3',run);
  perform public.worker_heartbeat_finish('lifecycle','w3',run,'succeeded','{}',500);
  assert not exists (select from reel_private.worker_signals() where signal='lifecycle');
  perform public.worker_alerts();
  update reel_private.worker_heartbeat set last_started_at=statement_timestamp()-interval '2 minutes'
    where instance_id='w3';
  assert (select severity='warning' from reel_private.worker_signals() where signal='lifecycle');
  perform public.worker_alerts();
  assert (public.worker_alerts()->'data'->>'transitions')::int=0;
  update reel_private.worker_heartbeat set last_started_at=statement_timestamp()-interval '5 minutes'
    where instance_id='w3';
  perform public.worker_alerts();
  assert (select severity='critical' from reel_private.worker_alert where signal='lifecycle');
  update reel_private.worker_heartbeat set last_started_at=clock_timestamp() where instance_id='w3';
  perform public.worker_alerts();
  assert (select severity='resolved' from reel_private.worker_alert where signal='lifecycle');
  update reel_private.worker_heartbeat set last_started_at=statement_timestamp()-interval '5 minutes'
    where instance_id='w3';
  perform public.worker_alerts();
  assert (select count(*)>=2 from reel_private.delivery_attempt
    where signal='lifecycle' and severity='critical' and channel='email');
  update reel_private.delivery_attempt set available_at='infinity'
    where channel='email';
  update reel_private.delivery_attempt set available_at=clock_timestamp()
    where channel='email' and signal='lifecycle'
      and revision=(select revision from reel_private.worker_alert where signal='lifecycle');
  job:=public.worker_delivery_claim('email')->'data';
  assert job->>'severity'='critical';
  assert public.worker_delivery_claim('email')->'data'='null'::jsonb;
  assert (public.worker_delivery_finish((job->>'id')::uuid,(job->>'fence')::uuid,'retry')->>'data')::boolean;
  update reel_private.delivery_attempt set available_at=clock_timestamp() where id=(job->>'id')::uuid;
  retry:=public.worker_delivery_claim('email')->'data';
  assert retry->>'id'=job->>'id' and retry->>'fence'<>job->>'fence';
  assert not (public.worker_delivery_finish((job->>'id')::uuid,(job->>'fence')::uuid,'sent')->>'data')::boolean;
  assert (public.worker_delivery_finish((retry->>'id')::uuid,(retry->>'fence')::uuid,'sent')->>'data')::boolean;

  update reel_private.worker_heartbeat set updated_at=statement_timestamp()-interval '30 days';
  assert (public.worker_retention(50,true)->'data'->>'heartbeats')::int=0;
  assert (public.worker_retention(50,false)->'data'->>'heartbeats')::int=1;
  insert into reel_private.audit_log(database_actor,role_at_action,action,target_kind,target_id,
    reason_code,idempotency_key,request_digest,after_revision,result,occurred_at)
  values(session_user,'database_owner','registry.enroll','operator',gen_random_uuid(),
    'manual_enrollment',receipt_key,extensions.digest('w3','sha256'),0,'applied',
    statement_timestamp()-interval '2 years'+interval '1 second') returning id into audit_id;
  assert not exists(select from reel_private.retention_candidates where id=audit_id);
  insert into reel_private.audit_log(database_actor,role_at_action,action,target_kind,target_id,
    reason_code,idempotency_key,request_digest,after_revision,result,occurred_at)
  values(session_user,'database_owner','registry.enroll','operator',gen_random_uuid(),
    'manual_enrollment',receipt_key,extensions.digest('w3','sha256'),0,'applied',
    statement_timestamp()-interval '2 years') returning id into audit_id;
  assert exists(select from reel_private.retention_candidates where id=audit_id);
  result:=public.worker_retention(50,false)->'data';
  assert (result->>'dryRun')::boolean and (result->>'processed')::int=0;
  update reel_private.retention_policy set purge_enabled=true,media_enabled=true;
  insert into reel_private.legal_hold(scope,subject_id) values('audit',audit_id);
  perform public.worker_retention(50,false);
  assert exists(select from reel_private.audit_log where id=audit_id);
  update reel_private.legal_hold set released_at=clock_timestamp() where subject_id=audit_id;
  perform public.worker_retention(50,true);
  assert exists(select from reel_private.audit_log where id=audit_id);
  perform public.worker_retention(50,false);
  assert not exists(select from reel_private.audit_log where id=audit_id);
  assert exists(select from reel_private.operator_receipt where idempotency_key=receipt_key);
  perform public.worker_retention(50,false);
  assert (select count(*)=1 from reel_private.operator_receipt where idempotency_key=receipt_key);

  insert into reel_private.account_guard(principal_id) values(owner_id);
  insert into reel_private.user_account(id) values(owner_id);
  insert into reel_private.media_asset(account_id,state) values(owner_id,'retired') returning id into media;
  assert media is not null;
  insert into reel_private.legal_hold(scope,subject_id) values('media',media);
  assert not exists(select from reel_private.retention_media where id=media);
  update reel_private.legal_hold set released_at=clock_timestamp() where subject_id=media;
  perform public.worker_retention(500,false);
  update reel_private.media_retirement set lease_until='infinity' where id<>media;
  job:=public.worker_media_claim(1)->'data'->0;
  assert (job->>'id')::uuid=media;
  insert into storage.objects(bucket_id,name) values(job->>'bucket',job->>'object_name') on conflict do nothing;
  assert not (public.worker_media_finish(media,(job->>'fence')::uuid,'done')->>'data')::boolean;
  assert exists(select from reel_private.media_asset where id=media);
  update reel_private.media_retirement set lease_until=clock_timestamp() where id=media;
  retry:=public.worker_media_claim(1)->'data'->0;
  -- Simulate the Storage API having removed this key inside the rollback fixture.
  update storage.objects set name='w3-moved/'||name
    where bucket_id=job->>'bucket' and name=job->>'object_name';
  assert not (public.worker_media_finish(media,(job->>'fence')::uuid,'done')->>'data')::boolean;
  assert (public.worker_media_finish(media,(retry->>'fence')::uuid,'done')->>'data')::boolean;
  assert not exists(select from reel_private.media_asset where id=media);
end $$;
rollback;
select 'W3 retention, alert lifecycle and fencing PASS';
