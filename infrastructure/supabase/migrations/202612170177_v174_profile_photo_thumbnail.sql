-- V17.4 Phase 4: profile-photo thumbnails bound to the same photo revision.
-- The thumbnail object is `<photo>.thumb.jpg` in the existing private
-- profile-photos bucket. Every disclosure predicate evaluates the base
-- photo, so a thumbnail is readable exactly when its full photo is; no
-- predicate is widened and no public URL is introduced. Existing photos
-- without a thumbnail keep the authorized full-size fallback.

create function app_private.profile_photo_base(object_name text) returns text
language sql immutable set search_path='' as $$
  select case when object_name like '%.thumb.jpg'
    then left(object_name, length(object_name) - length('.thumb.jpg')) || '.jpg'
    else object_name end
$$;
revoke all on function app_private.profile_photo_base(text) from public,anon,authenticated,service_role;

create or replace function app_private.can_read_friend_group_photo_for(viewer uuid,object_name text) returns boolean
language sql stable set search_path='' as $$
  select exists(select 1 from app_private.friend_group_queue q
    join public.profiles p on p.user_id=q.uid and p.photo_path=app_private.profile_photo_base(object_name)
    join app_private.friend_group_matches m on m.id=q.match
    where q.state='ACTIVE' and q.share_photo and app_private.friend_room_pair(viewer,q.uid,m.room)
      and (not m.activation_v113 or exists(select 1 from app_private.friend_group_queue own
        where own.uid=viewer and own.match=m.id and own.state='ACTIVE' and app_private.friend_match_eligible(own)
          and app_private.friend_match_eligible(q))))
    or exists(select 1 from app_private.socialing_offer_peers(viewer) as peer(person)
      join public.profiles p on p.user_id=peer.person and p.photo_path=app_private.profile_photo_base(object_name)
      join app_private.friend_group_queue q on q.uid=peer.person and q.share_photo)
$$;

create or replace function app_private.can_read_experience_photo_for(viewer uuid,object_name text) returns boolean
language sql stable set search_path='' as $$
  select exists(select 1 from public.profiles p join app_private.experience_members m on p.user_id=m.uid
    where p.photo_path=app_private.profile_photo_base(object_name) and app_private.experience_preview(m.cohort,viewer,m.uid)
      and (app_private.mock() or not exists (
        select 1 from public.face_verifications f
        where f.photo_path=app_private.profile_photo_base(object_name) and f.provider='operator_review'
      )))
$$;

create or replace function public.pilot_profile_photo_readable(object_name text) returns boolean
language sql stable security definer set search_path='' as $$
  select auth.uid() is not null and (
    exists (
      select 1 from app_private.v12_face_submissions f join public.private_user_data u on u.user_id=f.uid
      where f.photo=app_private.profile_photo_base(object_name) and f.state<>'RETAKE'
        and u.status in ('PENDING','ACTIVE') and f.uid=auth.uid()
    ) or exists (
      select 1 from public.profiles p join public.private_user_data u using(user_id)
      where p.photo_path=app_private.profile_photo_base(object_name) and u.status in ('PENDING','ACTIVE')
        and (p.user_id=auth.uid() and u.face_at is not null
          or app_private.mock() and public.can_read_profile(p.user_id))
    )
  )
$$;

-- Communication Notification avatars reuse the same thumbnail
-- representation: the requested object may be the thumbnail, while the
-- disclosure predicates still evaluate the base photo.
create or replace function app_private.push_avatar(viewer uuid,sender uuid,object_name text) returns boolean
language sql stable set search_path='' as $$
  select exists(select 1 from public.profiles p join storage.objects o on o.name=object_name
    where p.user_id=sender and p.photo_path=app_private.profile_photo_base(object_name)
      and o.bucket_id='profile-photos'
      and o.metadata->>'mimetype' in ('image/jpeg','image/png')
      and case when o.metadata->>'size' ~ '^[0-9]{1,9}$' then (o.metadata->>'size')::int<=524288 else false end
      and (app_private.can_read_friend_group_photo_for(viewer,p.photo_path)
        or app_private.can_read_experience_photo_for(viewer,p.photo_path)))
$$;

-- Authorize a thumbnail upload only for the owner's current submission.
create function public.pilot_profile_photo_thumb(actor uuid, object_name text) returns text
language plpgsql security definer set search_path='' as $$
begin
  if actor is null or app_private.mock() then raise exception '계정을 확인해 주세요.'; end if;
  perform app_private.limit_action(actor,'pilot_face_photo_thumb',16);
  if not exists(select 1 from app_private.v12_face_submissions f
    where f.uid=actor and f.photo=object_name) then
    raise exception '사진 요청을 확인해 주세요.';
  end if;
  return left(object_name, length(object_name) - length('.jpg')) || '.thumb.jpg';
end $$;
revoke execute on function public.pilot_profile_photo_thumb(uuid,text) from public,anon,authenticated;
grant execute on function public.pilot_profile_photo_thumb(uuid,text) to service_role;
