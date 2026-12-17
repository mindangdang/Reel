-- V17.4 Phase 2: expose the sender's own client identity on group chat
-- reads so the client can reconcile optimistic pending rows with the
-- authoritative message by stable identity (never by text/timestamp).
-- Only the viewer's own sends are annotated; other members' tokens stay
-- private. Authorization is unchanged: the wrapped query still decides
-- which messages are visible at all.

alter function public.app_query(text,jsonb) set schema app_private;
alter function app_private.app_query(text,jsonb) rename to app_query_v174_base;
revoke all on function app_private.app_query_v174_base(text,jsonb)
  from public,anon,authenticated,service_role;

create function public.app_query(action text,body jsonb default '{}') returns jsonb
language plpgsql security definer set search_path='' as $$
declare result jsonb:=app_private.app_query_v174_base(action,body);
begin
  if action='chat' and jsonb_typeof(result)='array' then
    select coalesce(jsonb_agg(
      value || jsonb_build_object('clientId', s.token)
      order by ordinality),'[]'::jsonb) into result
    from jsonb_array_elements(result) with ordinality v
    left join app_private.friend_conversation_sends s
      on s.message=(v.value->>'id')::uuid and s.sender=auth.uid()
      and s.room=(body->>'id')::uuid;
  end if;
  return result;
end $$;

revoke all on function public.app_query(text,jsonb) from public,anon,service_role;
grant execute on function public.app_query(text,jsonb) to authenticated;
