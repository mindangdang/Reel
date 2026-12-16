-- Reserve in one channel at a time. A legacy reservation can finish within its
-- existing 15-minute window when cutover happens during the storage write.
create function app_private.v17_legacy_photo_enabled(who uuid,gid uuid) returns boolean
language sql stable set search_path='' as $$
  select coalesce((select not enabled from app_private.v16_moment_policy)
    and app_private.socialing_share_room(who,gid) and app_private.open_group(gid),false)
$$;
revoke all on function app_private.v17_legacy_photo_enabled(uuid,uuid) from public,anon,authenticated;

create or replace function public.socialing_photo(actor uuid,mid uuid,photo uuid,operation text,consent boolean default false) returns jsonb
language plpgsql security definer set search_path='' as $$
begin
  if operation in ('read','delete','cleanup','cleaned') then
    return app_private.socialing_photo(actor,mid,photo,operation,consent);
  end if;
  if operation in ('reserve','publish') then
    perform app_private.lock_state();
    -- Serialize reservations with an operator update to the singleton policy.
    perform 1 from app_private.v16_moment_policy for share;
    if operation='reserve' and app_private.v17_legacy_photo_enabled(actor,mid) then
      return app_private.socialing_photo(actor,mid,photo,operation,consent);
    end if;
    if operation='publish' and consent is true and app_private.open_group(mid) and exists(
      select 1 from app_private.socialing_shares s
      where (s.id,s.room,s.author)=(socialing_photo.photo,mid,actor) and s.photo
        and not exists(select 1 from app_private.v15_album a where a.photo=s.id)
    ) then
      return app_private.socialing_photo(actor,mid,photo,operation,consent);
    end if;
  end if;
  return jsonb_build_object('allowed',false);
end $$;

alter function public.group_moments(text,jsonb) set schema app_private;
alter function app_private.group_moments(text,jsonb) rename to v16_group_moments;
revoke all on function app_private.v16_group_moments(text,jsonb) from public,anon,authenticated,service_role;

create function public.group_moments(action text,body jsonb default '{}') returns jsonb
language plpgsql security definer set search_path='' as $$
declare result jsonb;
begin
  result:=app_private.v16_group_moments(action,body);
  if action='config' then
    return result || jsonb_build_object('legacyPhoto',
      app_private.v17_legacy_photo_enabled(auth.uid(),(body->>'room')::uuid));
  end if;
  return result;
end $$;
revoke all on function public.group_moments(text,jsonb) from public,anon;
grant execute on function public.group_moments(text,jsonb) to authenticated;
