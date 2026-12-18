-- Thumbnails derive from the verified original and inherit its disclosure.
create function app_private.profile_thumbnail(path text) returns text
language sql immutable strict set search_path='' as $$
  select case when path ~ '^[a-f0-9-]+/[a-f0-9-]+\.jpg$' then left(path,-4)||'.thumb.jpg' end
$$;
revoke all on function app_private.profile_thumbnail(text) from public,anon,authenticated,service_role;

create function public.profile_thumbnail_readable(object_name text) returns boolean
language sql stable security definer set search_path='' as $$
  select auth.uid() is not null and object_name ~ '^[a-f0-9-]+/[a-f0-9-]+\.thumb\.jpg$'
    and (public.pilot_profile_photo_readable(left(object_name,-10)||'.jpg')
      or public.can_read_friend_group_photo(left(object_name,-10)||'.jpg')
      or public.can_read_experience_photo(left(object_name,-10)||'.jpg'))
$$;
revoke all on function public.profile_thumbnail_readable(text) from public,anon;
grant execute on function public.profile_thumbnail_readable(text) to authenticated;
create policy profile_thumbnail_read on storage.objects for select to authenticated
  using(bucket_id='profile-photos' and public.profile_thumbnail_readable(name));

create function public.profile_media(person uuid) returns jsonb
language sql stable security definer set search_path='' as $$
  select jsonb_build_object('resourceId',p.user_id,'revision',p.photo_path,'original',p.photo_path,
    'thumbnail',(select o.name from storage.objects o where o.bucket_id='profile-photos'
      and o.name=app_private.profile_thumbnail(p.photo_path)))
  from public.profiles p where p.user_id=person and app_private.active(person) and app_private.active(auth.uid())
    and exists(select 1 from storage.objects o where o.bucket_id='profile-photos' and o.name=p.photo_path)
    and (public.pilot_profile_photo_readable(p.photo_path) or public.can_read_friend_group_photo(p.photo_path)
      or public.can_read_experience_photo(p.photo_path))
$$;
revoke all on function public.profile_media(uuid) from public,anon;
grant execute on function public.profile_media(uuid) to authenticated;

create function app_private.push_avatar_resource(viewer uuid,sender uuid,original text) returns text
language sql stable set search_path='' as $$
  select o.name from public.profiles p join storage.objects o
    on o.name in (p.photo_path,app_private.profile_thumbnail(p.photo_path))
  where p.user_id=sender and p.photo_path=original and o.bucket_id='profile-photos'
    and o.metadata->>'mimetype' in ('image/jpeg','image/png')
    and case when o.metadata->>'size' ~ '^[0-9]{1,9}$' then (o.metadata->>'size')::int<=524288 else false end
    and (app_private.can_read_friend_group_photo_for(viewer,original)
      or app_private.can_read_experience_photo_for(viewer,original))
  order by (o.name=original) limit 1
$$;
revoke all on function app_private.push_avatar_resource(uuid,uuid,text) from public,anon,authenticated,service_role;

-- Dispatch receives only the authorized representation. It never guesses a path.
create or replace function public.push_authorize_deliveries(batch jsonb) returns jsonb
language sql security definer set search_path='' as $$
  select coalesce(jsonb_agg(jsonb_build_object(
    'id',d.id,'claim',d.claim_id,'jobId',d.job_id,'accountId',d.recipient,'message',jsonb_strip_nulls(m.value),
    'avatarResource',app_private.push_avatar_resource(d.recipient,
      (m.value #>> '{data,reelComm,sender,id}')::uuid,m.value #>> '{data,reelComm,sender,avatarPath}'),
    'ttl',greatest(0,extract(epoch from (d.expires_at-app_private.clock()))::int)
  )),'[]'::jsonb)
  from jsonb_to_recordset(batch) as input(id uuid,claim uuid)
  join app_private.push_deliveries d on (d.id,d.claim_id)=(input.id,input.claim)
  left join public.device_tokens v on (v.token,v.user_id,v.registration_id)=(d.token,d.recipient,d.registration_id)
    and v.invalidated_at is null and v.valid_until>app_private.clock()
  left join public.private_user_data u on u.user_id=d.recipient and u.notifications_enabled
  left join lateral (select case when v.token is not null and u.user_id is not null
      and d.expires_at>app_private.clock() then
      app_private.push_live_message(d.job_id,d.optional,d.recipient,d.token,app_private.clock()) end value
    offset 0) m on true
  where d.state in ('queued','retry') and d.lease_until>app_private.clock()
$$;

drop function app_private.push_avatar(uuid,uuid,text);
