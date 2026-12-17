-- V17.2 audit fix: stop collecting signup attribution. The client form was
-- removed in V17.2; this removes the remaining server collection path
-- (app_command 'v16_signup_source' from 202612150143). Existing rows in
-- app_private.v16_signup_sources and the v16_pilot_metrics aggregate that
-- reads them are preserved; only new collection is rejected. The
-- delete_request departure-feedback branch is unchanged.

create or replace function public.app_command(action text,body jsonb default '{}') returns jsonb
language plpgsql security definer set search_path='' as $$
declare reason text:=body->>'reason'; answer jsonb;
begin
  if action='v16_signup_source' then
    raise exception '지원하지 않는 요청이에요.';
  end if;
  if action='delete_request' then
    -- Unknown or omitted answers must not prevent processing account deletion.
    perform set_config('find_friend.departure_reason',case when reason in ('no_partner','wait','candidate_quality',
      'reconsideration','conversation','notifications','scheduling','meeting','credits','technical','safety','other')
      then reason else 'skipped' end,true);
    answer:=app_private.app_command_before_v16_feedback(action,body);
    perform set_config('find_friend.departure_reason','',true);
    return answer;
  end if;
  return app_private.app_command_before_v16_feedback(action,body);
end $$;
revoke all on function public.app_command(text,jsonb) from public,anon;
grant execute on function public.app_command(text,jsonb) to authenticated;
