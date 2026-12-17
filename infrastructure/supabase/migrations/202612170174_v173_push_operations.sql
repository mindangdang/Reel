alter table app_private.pilot_worker_health drop constraint pilot_worker_health_worker_check;
alter table app_private.pilot_worker_health add check(worker in ('payments','photos','push'));

create or replace function public.pilot_health(action text default 'status', worker text default null) returns jsonb
language plpgsql security definer set search_path='' as $$
declare
  mode text;
  jobs jsonb;
  workers jsonb;
  finance jsonb;
begin
  if action='heartbeat' then
    if auth.role() is distinct from 'service_role' or worker is null or worker not in ('payments','photos','push') then
      raise insufficient_privilege;
    end if;
    insert into app_private.pilot_worker_health values(worker,statement_timestamp())
      on conflict on constraint pilot_worker_health_pkey do update set succeeded_at=excluded.succeeded_at;
  elsif action is distinct from 'status' or not (coalesce(auth.role()='service_role',false) or app_private.v12_admin(auth.uid())) then
    raise insufficient_privilege;
  end if;
  select environment into mode from app_private.runtime;
  select jsonb_object_agg(expected.name,jsonb_build_object('enabled',coalesce(j.active,false),
    'succeededAt',r.succeeded_at,'healthy',coalesce(j.active and r.succeeded_at>=statement_timestamp()-expected.max_age,false))) into jobs
  from (values ('dongne-friend-group-match',interval '25 minutes'),('dongne-friend-group-commitments',interval '15 minutes'),
    ('dongne-pilot-reminders',interval '25 minutes'),('dongne-pilot-payments',interval '5 minutes'),
    ('dongne-pilot-photo-cleanup',interval '25 minutes'),('dongne-push-dispatch',interval '5 minutes'),('dongne-maintenance',interval '5 minutes')) expected(name,max_age)
  left join cron.job j on j.jobname=expected.name
  left join lateral (select end_time as succeeded_at from cron.job_run_details d where d.jobid=j.jobid and d.status='succeeded'
    and d.end_time>=statement_timestamp()-interval '1 day' order by d.runid desc limit 1) r on true;
  select jsonb_object_agg(expected.name,jsonb_build_object('succeededAt',w.succeeded_at,
    'healthy',coalesce(w.succeeded_at>=statement_timestamp()-expected.max_age,false))) into workers
  from (values ('payments',interval '5 minutes'),('photos',interval '30 minutes'),('push',interval '5 minutes')) expected(name,max_age)
  left join app_private.pilot_worker_health w on w.worker=expected.name;
  select jsonb_build_object(
    'paymentReview',count(*) filter(where state='PAYMENT_REVIEW'),
    'refundFailed',count(*) filter(where state='REFUND_FAILED'),
    'refundDelayed',count(*) filter(where state in ('REFUND_PENDING','REFUND_PROCESSING')
      and coalesce(first_cancel_at, next_attempt)<statement_timestamp()-interval '1 hour'),
    'paymentRecheckDue',count(*) filter(where state in ('PAYMENT_PENDING','PAYMENT_PROCESSING')
      and next_attempt<statement_timestamp()-interval '5 minutes')) into finance
  from app_private.v12_payments where channel_mode=case mode when 'production' then 'LIVE' when 'staging' then 'TEST' end;
  return jsonb_build_object('environment',mode,'database',true,'cron',jobs,'workers',workers,'finance',finance,
    'push',public.push_delivery_metrics(),
    'photoCleanupPending',(select count(*) from app_private.v12_photo_cleanup),
    'policyConfigured',(select policy_version is not null from app_private.v12_settings));
end $$;

-- Scheduled only for provisioned non-mock deployments from the existing Vault.
create function app_private.push_dispatch_tick() returns void
language plpgsql set search_path='' as $$
declare endpoint text; worker text;
begin
  if app_private.mock() or to_regclass('vault.decrypted_secrets') is null
    or to_regprocedure('net.http_post(text,jsonb,jsonb,jsonb,integer)') is null
    or (select environment from app_private.runtime) not in ('staging','production') then return; end if;
  execute $vault$
    select max(decrypted_secret) filter(where name='dongne_push_worker_endpoint'),
      max(decrypted_secret) filter(where name='dongne_push_worker_secret')
    from vault.decrypted_secrets where name in ('dongne_push_worker_endpoint','dongne_push_worker_secret')
  $vault$ into endpoint,worker;
  if endpoint ~ '^https://[a-z0-9.-]+/functions/v1/push-dispatch$' and length(worker)>=32 then
    execute 'select net.http_post(url:=$1,headers:=$2,body:=$3,timeout_milliseconds:=90000)'
      using endpoint,jsonb_build_object('Authorization','Bearer '||worker,'Content-Type','application/json'),'{}'::jsonb;
  end if;
end $$;
revoke all on function app_private.push_dispatch_tick() from public,anon,authenticated,service_role;
select cron.schedule('dongne-push-dispatch','* * * * *','select app_private.push_dispatch_tick()');

create or replace function app_private.push_delivery_cleanup() returns void
language sql set search_path='' as $$
  delete from app_private.push_deliveries
  where state in ('receipt_ok','receipt_expired','suppressed','invalid_token','failed','config_error')
    and updated_at<app_private.clock()-interval '14 days';
  delete from public.device_tokens
  where coalesce(valid_until,invalidated_at,created_at)<app_private.clock()-interval '30 days';
  delete from app_private.push_installations i where i.updated_at<app_private.clock()-interval '30 days'
    and not exists(select 1 from public.device_tokens where installation=i.capability)
$$;
