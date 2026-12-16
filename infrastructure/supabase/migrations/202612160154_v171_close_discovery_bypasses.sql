-- V17.1 follow-up: close the remaining random-discovery bypasses found in
-- review. Knowing a UUID plus a legacy discoverable/direct-purpose opt-in
-- must not resurrect new random relationships now that global discovery is
-- retired. Scoped relationships (program/community/attended/friends) keep
-- working through the same v82_people_scope boundary the people list uses,
-- and existing proposals, chats and check-ins are untouched.

-- Direct proposals: the UI always arrives from a scoped people list, so the
-- create request must either name that scope and pass the scope check for
-- the recipient, or the pair must already have met. Non-direct proposal
-- creation is the preserved core appointment path and is unchanged.
alter function public.v7_proposal(text,jsonb) set schema app_private;
revoke all on function app_private.v7_proposal(text,jsonb) from public,anon,authenticated,service_role;
create function public.v7_proposal(action text,body jsonb default '{}') returns jsonb
language plpgsql security definer set search_path='' as $$
declare
  peer uuid;
begin
  if action='create' and jsonb_typeof(body)='object' then
    if body->'direct' is distinct from 'true'::jsonb then
      return app_private.v7_proposal(action,body);
    end if;
    if jsonb_typeof(body->'people')='array' and jsonb_array_length(body->'people')=1 then
      peer:=(body->'people'->>0)::uuid;
    end if;
    if peer is null
       or not (coalesce(app_private.v7_met(auth.uid(),peer),false)
         or (coalesce(body->>'scope','') in ('program','community','attended','friends')
           and coalesce(app_private.v82_people_scope(
             auth.uid(),peer,body->>'scope',(body->>'scopeId')::uuid),false))) then
      raise exception '현재 조건으로 함께 제안할 수 없어요. 사람이나 일정을 다시 골라 주세요.';
    end if;
  end if;
  if action='search' and jsonb_typeof(body)='object' and body->>'person' is not null then
    peer:=(body->>'person')::uuid;
    if not (coalesce(app_private.v7_met(auth.uid(),peer),false)
         or (coalesce(body->>'scope','') in ('program','community','attended','friends')
           and coalesce(app_private.v82_people_scope(
             auth.uid(),peer,body->>'scope',(body->>'scopeId')::uuid),false))) then
      raise exception '현재 조건으로 함께 제안할 수 없어요. 사람이나 일정을 다시 골라 주세요.';
    end if;
  end if;
  return app_private.v7_proposal(action,body);
end $$;
revoke all on function public.v7_proposal(text,jsonb) from public,anon,authenticated;
grant execute on function public.v7_proposal(text,jsonb) to authenticated;

-- Community preview consent fed the retired public recruitment surface, so
-- new consent ends there; withdrawal stays. Program preview consent is part
-- of the preserved public-program journey and is unchanged.
alter function public.discovery_preview(text,jsonb) set schema app_private;
revoke all on function app_private.discovery_preview(text,jsonb) from public,anon,authenticated,service_role;
create function public.discovery_preview(action text,body jsonb default '{}') returns jsonb
language plpgsql security definer set search_path='' as $$
begin
  if action='set' and body->>'scope'='community' and body->'enabled'='true'::jsonb then
    raise exception '가입 전 프로필 공개 동의는 새로 할 수 없어요. 동의 철회는 계속 할 수 있어요.';
  end if;
  return app_private.discovery_preview(action,body);
end $$;
revoke all on function public.discovery_preview(text,jsonb) from public,anon,authenticated;
grant execute on function public.discovery_preview(text,jsonb) to authenticated;
