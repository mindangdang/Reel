-- V17.3 (Workstream B): face-photo retention sweep.
--
-- Confirmed gap: a PENDING operator-review submission was retained forever
-- if never reviewed, and a RETAKE submission row (and its consent record)
-- was retained forever after its photo was queued for deletion. The
-- existing cleanup only aged un-published uploads and replaced/retake
-- photo objects. This service-only sweep runs from the pilot-verification
-- photo-cleanup worker before object cleanup:
--   * PENDING older than 30 days -> RETAKE, photo queued for deletion,
--     face approval cleared (it is already null while pending), audited.
--   * RETAKE older than 30 days -> submission row deleted (photo object
--     deletion is already queued by the retake transition / this sweep).
-- VERIFIED photos are the member's profile photo and are not touched.
-- Operator authorization (admin + AAL2 via app_private.v12_admin) and
-- preview/review audit events already exist and are unchanged.
create function public.pilot_photo_retention() returns jsonb
language plpgsql security definer set search_path='' as $$
declare expired integer; purged integer;
begin
  perform app_private.lock_state();
  with aged as (
    update app_private.v12_face_submissions f
    set state='RETAKE', reviewed_at=statement_timestamp(), reviewer=null
    where f.state='PENDING' and f.consented_at < statement_timestamp() - interval '30 days'
    returning f.uid, f.photo
  ), queued as (
    insert into app_private.v12_photo_cleanup select photo from aged on conflict do nothing
    returning photo
  )
  select count(*) into expired from aged;
  if expired > 0 then
    update public.private_user_data u set face_at=null
    where exists (
      select 1 from app_private.v12_face_submissions f
      where f.uid=u.user_id and f.state='RETAKE'
        and f.consented_at < statement_timestamp() - interval '30 days'
    );
    perform app_private.event(null, 'pilot_photo_retention_expired', null);
  end if;
  with removed as (
    delete from app_private.v12_face_submissions f
    where f.state='RETAKE' and f.reviewed_at is not null
      and f.reviewed_at < statement_timestamp() - interval '30 days'
    returning f.photo
  ), queued as (
    insert into app_private.v12_photo_cleanup select photo from removed on conflict do nothing
    returning photo
  )
  select count(*) into purged from removed;
  return jsonb_build_object('expired', expired, 'purged', purged);
end $$;

revoke execute on function public.pilot_photo_retention() from public, anon, authenticated;
grant execute on function public.pilot_photo_retention() to service_role;
