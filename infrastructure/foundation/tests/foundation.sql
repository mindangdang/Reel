\set ON_ERROR_STOP on
begin;
-- Synthetic fixture and RPC are rolled back; never a shipped product endpoint.
insert into auth.users(id) values ('00000000-0000-4000-8000-000000000010');
insert into auth.sessions(id,user_id) values ('00000000-0000-4000-8000-000000000011','00000000-0000-4000-8000-000000000010');
insert into reel_private.account_guard(principal_id) values ('00000000-0000-4000-8000-000000000001');
insert into reel_private.user_account(id) values ('00000000-0000-4000-8000-000000000001');
insert into reel_private.auth_identity(auth_user_id,account_id)
  values ('00000000-0000-4000-8000-000000000010','00000000-0000-4000-8000-000000000001');
create function public.foundation_test_write(p_key uuid, p_operation uuid, p_value integer, p_fail boolean default false)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare a uuid := reel_private.lock_actor();
declare canonical text := format('["%s",%s,%s]',p_operation,p_value,p_fail::text);
declare result jsonb;
begin
  result := reel_private.receipt_lookup(a,'test',a,p_key,canonical);
  if result is not null then return result; end if;
  begin
    insert into reel_private.operation values ('test',a,p_operation) on conflict do nothing;
    if found then
      insert into reel_private.outbox(event_type,aggregate_id,revision,recipient,recipient_epoch)
        select 'test',p_operation,0,a,epoch from reel_private.account_guard where principal_id=a;
      if p_fail then raise sqlstate 'P0002'; end if;
    end if;
    result := '{"data":{"ok":true}}';
  exception when sqlstate 'P0002' then
    result := reel_private.error_envelope('INVALID_STATE','Invalid state');
  end;
  perform reel_private.receipt_store(a,'test',a,p_key,canonical,result);
  return result;
end;
$$;
revoke execute on function public.foundation_test_write(uuid,uuid,integer,boolean) from public, anon, service_role;
grant execute on function public.foundation_test_write(uuid,uuid,integer,boolean) to authenticated;
do $$
begin
  if has_function_privilege('anon','public.foundation_context()','EXECUTE')
     or has_function_privilege('service_role','public.foundation_context()','EXECUTE')
     or has_schema_privilege('authenticated','reel_private','USAGE')
     or has_table_privilege('service_role','reel_private.receipt','SELECT')
     or has_function_privilege('authenticated','reel_private.actor()','EXECUTE') then
    raise exception 'privilege leak';
  end if;
end $$;
set local role anon;
do $$ begin
  perform public.foundation_context();
  raise exception 'anon succeeded';
exception when insufficient_privilege then null; end $$;
reset role;
set local role authenticated;
select set_config('request.jwt.claims','{"sub":"00000000-0000-4000-8000-000000000010","session_id":"00000000-0000-4000-8000-000000000011","role":"authenticated"}',true);
do $$
declare k uuid := '00000000-0000-4000-8000-000000000002';
declare op uuid := '00000000-0000-4000-8000-000000000003';
declare failed_op uuid := '00000000-0000-4000-8000-000000000004';
declare failed_key uuid := '00000000-0000-4000-8000-000000000005';
begin
  if public.foundation_context() #>> '{data,authenticated}' <> 'true' then raise exception 'identity'; end if;
  if public.foundation_test_write(k,op,1) is distinct from public.foundation_test_write(k,op,1) then raise exception 'replay'; end if;
  begin
    perform public.foundation_test_write(k,op,2);
    raise exception 'conflict accepted';
  exception when sqlstate 'PT422' then null; end;
  perform public.foundation_test_write(gen_random_uuid(),op,1);
  if public.foundation_test_write(failed_key,failed_op,1,true) #>> '{error,code}' <> 'INVALID_STATE' then raise exception 'failure'; end if;
  if public.foundation_test_write(failed_key,failed_op,1,true) #>> '{error,code}' <> 'INVALID_STATE' then raise exception 'failure replay'; end if;
end $$;
reset role;
do $$ begin
  if (select count(*) from reel_private.operation) <> 1
     or (select count(*) from reel_private.outbox) <> 1
     or (select count(*) from reel_private.receipt) <> 3 then raise exception 'atomicity'; end if;
end $$;
update reel_private.account_guard set access_revoked=true,epoch=epoch+1;
set local role authenticated;
do $$ begin
  perform public.foundation_test_write('00000000-0000-4000-8000-000000000002','00000000-0000-4000-8000-000000000003',1);
  raise exception 'revoked replay accepted';
exception when sqlstate 'PT404' then null; end $$;
reset role;
rollback;

