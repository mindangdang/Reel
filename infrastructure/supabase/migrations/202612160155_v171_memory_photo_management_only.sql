-- V17.1 final acceptance: regular group memory photos are management-only.
-- The retired GroupExperience surface deleted the only UI that could list,
-- read, delete, withdraw, restore or report an existing photo, while the
-- reserve/publish write path stayed open to direct Edge requests. Close the
-- new-write boundary here and keep existing-photo management reachable
-- regardless of the retired experience flags; membership, block and
-- sharing-consent checks are unchanged from 202612050029.

create or replace function public.manage_memory_photo(actor uuid, mid uuid, photo uuid, operation text, consent boolean default false)
returns jsonb language plpgsql security definer set search_path='' as $$
declare gid uuid; row app_private.memory_photos;
begin
  perform app_private.limit_action(actor,'memory_photo',30);
  if operation='delete' then
    update app_private.memory_photos set status='DELETED' where id=photo and owner_id=actor;
    return jsonb_build_object('allowed',found);
  end if;
  if operation in ('reserve','publish') then
    raise exception '기존 그룹 사진은 관리만 할 수 있어요. 새 사진은 올릴 수 없어요.';
  end if;
  if actor is null or not app_private.active(actor) then
    raise exception '가입 및 인증을 완료해 주세요.';
  end if;
  if operation='list' then
    select group_id into gid from public.meetings where id=mid and verified_at is not null;
    if gid is null or not app_private.member(actor,gid) then raise exception '인증된 만남의 그룹 구성원만 이용할 수 있어요.'; end if;
    return jsonb_build_object('canUpload',false,
      'photos',coalesce((select jsonb_agg(jsonb_build_object('id',p.id,'mine',p.owner_id=actor,'shared',p.group_shared) order by p.created_at,p.id)
        from app_private.memory_photos p where p.meeting_id=mid and p.status='READY' and p.owner_id is not null
          and app_private.journey_member_visible(actor,p.owner_id,gid) and (p.group_shared or p.owner_id=actor)),'[]'::jsonb));
  end if;
  select * into row from app_private.memory_photos where id=photo;
  select group_id into gid from public.meetings where id=row.meeting_id and verified_at is not null;
  if gid is null or row.owner_id is null or not app_private.active(row.owner_id) or not app_private.member(row.owner_id,gid)
    or not app_private.member(actor,gid) or app_private.discovery_blocked(actor,row.owner_id) then
    return jsonb_build_object('allowed',false);
  end if;
  if row.status='READY' and row.owner_id=actor and operation in ('withdraw','restore') then
    update app_private.memory_photos set group_shared=operation='restore' where id=photo and status='READY';
    return jsonb_build_object('allowed',found);
  end if;
  if row.status<>'READY' or (not row.group_shared and row.owner_id<>actor) or operation not in ('read','report')
    or (operation='report' and row.owner_id=actor) then return jsonb_build_object('allowed',false); end if;
  if operation='report' then
    insert into app_private.memory_photo_reports(photo_id,reporter) values(photo,actor) on conflict do nothing;
  end if;
  return jsonb_build_object('allowed',true);
end $$;
