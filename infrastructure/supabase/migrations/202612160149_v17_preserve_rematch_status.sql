-- Keep the V14 rematch flag alongside the V17 selected-friend projection.
create or replace function app_private.socialing_view(who uuid,u app_private.socialing_units) returns jsonb
language sql stable set search_path='' as $$
  select app_private.socialing_view_v130(who,u)||jsonb_build_object(
    'rematching',u.rematched_at is not null,
    'teamFriend',case when exists(select 1 from app_private.v15_searches s where s.unit=u.id)
      and app_private.socialing_safe_pair(u.owner,u.partner)
      then case when u.owner=who then u.partner else u.owner end end)
$$;
