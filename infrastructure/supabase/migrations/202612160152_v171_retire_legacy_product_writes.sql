-- V17.1 product pruning: retire new-creation entry points of legacy surfaces
-- while preserving every existing record and the read/withdraw/close paths
-- that let people finish or undo what they already started. No rows are
-- deleted and no open recruitment is changed in bulk.
--
-- Each public RPC keeps its signature, security definer and search_path.
-- The previous body moves to app_private unchanged (147 wrapper pattern)
-- and the new public wrapper only rejects the retired actions before
-- delegating, so all preserved behavior and validation stay identical.

-- People discovery: global/saved browsing and new saves end. Scoped lists
-- (program/attended/community/friends), settings and unsaving stay. A
-- single-person lookup must also name one of those scopes: without a scope
-- (or with global/saved) it would resurrect the retired random-discovery
-- policy one known UUID at a time, so it is rejected like a list search.
alter function public.v82_people(text,jsonb) set schema app_private;
revoke all on function app_private.v82_people(text,jsonb) from public,anon,authenticated,service_role;
create function public.v82_people(action text,body jsonb default '{}') returns jsonb
language plpgsql security definer set search_path='' as $$
begin
  if action='search' and jsonb_typeof(body)='object'
     and coalesce(body->>'scope','global') in ('global','saved') then
    raise exception '전체 탐색과 저장 목록 검색은 종료됐어요.';
  end if;
  if action='save' and body->'enabled'='true'::jsonb then
    raise exception '사람 저장은 종료됐어요. 저장 해제는 계속 할 수 있어요.';
  end if;
  return app_private.v82_people(action,body);
end $$;
revoke all on function public.v82_people(text,jsonb) from public,anon,authenticated;
grant execute on function public.v82_people(text,jsonb) to authenticated;

-- Universal intents: no new or reactivated intents. Listing, pausing and
-- deleting existing intents stay.
alter function public.universal_intent(text,jsonb) set schema app_private;
revoke all on function app_private.universal_intent(text,jsonb) from public,anon,authenticated,service_role;
create function public.universal_intent(action text,body jsonb default '{}') returns jsonb
language plpgsql security definer set search_path='' as $$
begin
  if action in ('save','reactivate') then
    raise exception '새 만남 의사는 등록할 수 없어요. 기존 의사는 일시중지하거나 삭제할 수 있어요.';
  end if;
  return app_private.universal_intent(action,body);
end $$;
revoke all on function public.universal_intent(text,jsonb) from public,anon,authenticated,service_role;
grant execute on function public.universal_intent(text,jsonb) to authenticated;

-- V7 discovery: search/profile end and discoverability cannot be turned
-- back on. Settings reads and turning discoverability off stay.
alter function public.v7_discovery(text,jsonb) set schema app_private;
revoke all on function app_private.v7_discovery(text,jsonb) from public,anon,authenticated,service_role;
create function public.v7_discovery(action text,body jsonb default '{}') returns jsonb
language plpgsql security definer set search_path='' as $$
begin
  if action in ('search','profile') then
    raise exception '새 친구 탐색은 종료됐어요.';
  end if;
  if action='preferences' and body->'discoverable'='true'::jsonb then
    raise exception '탐색 공개는 다시 켤 수 없어요. 공개 해제는 계속 할 수 있어요.';
  end if;
  return app_private.v7_discovery(action,body);
end $$;
revoke all on function public.v7_discovery(text,jsonb) from public,anon,authenticated;
grant execute on function public.v7_discovery(text,jsonb) to authenticated;

-- Group recruitment: applying, opening, new public consent and the public
-- list end. Detail/mine/manage/summary/review/withdraw/refresh, consent
-- withdrawal and PAUSED/CLOSED settings stay, so existing applications can
-- still be reviewed, withdrawn or closed. The 092 pilot gate only covered
-- apply and settings OPEN, both retired here for everyone, so this wrapper
-- delegates straight to the pre-pilot body; create-or-replace keeps the
-- existing ACL (authenticated only).
create or replace function public.group_recruitment(action text,body jsonb default '{}') returns jsonb
language plpgsql security definer set search_path='' as $$
begin
  if action='apply' then
    raise exception '새 모집 신청은 종료됐어요. 기존 신청은 확인하고 철회할 수 있어요.';
  end if;
  if action='list' then
    raise exception '공개 모집 목록은 종료됐어요.';
  end if;
  if action='settings' and body->>'status'='OPEN' then
    raise exception '모집을 새로 열 수 없어요. 일시중지와 종료는 계속 할 수 있어요.';
  end if;
  if action='consent' and body->'agreed'='true'::jsonb then
    raise exception '모집 공개 동의는 새로 할 수 없어요. 동의 철회는 계속 할 수 있어요.';
  end if;
  return public.group_recruitment_before_pilot(action,body);
end $$;

-- Lightning meetings: creating or revising invitations and the invitee
-- lookup reads end. Existing invitations can still be answered, cancelled,
-- withdrawn and completed, and list/detail stay.
alter function public.lightning_write(text,jsonb) set schema app_private;
revoke all on function app_private.lightning_write(text,jsonb) from public,anon,authenticated,service_role;
create function public.lightning_write(action text,body jsonb default '{}') returns jsonb
language plpgsql security definer set search_path='' as $$
begin
  if action in ('create','revise') then
    raise exception '새 번개약속은 만들거나 바꿀 수 없어요. 기존 약속 응답과 취소는 계속 할 수 있어요.';
  end if;
  return app_private.lightning_write(action,body);
end $$;
revoke all on function public.lightning_write(text,jsonb) from public,anon,authenticated;
grant execute on function public.lightning_write(text,jsonb) to authenticated;

alter function public.lightning_read(text,jsonb) set schema app_private;
revoke all on function app_private.lightning_read(text,jsonb) from public,anon,authenticated,service_role;
create function public.lightning_read(action text,body jsonb default '{}') returns jsonb
language plpgsql security definer set search_path='' as $$
begin
  if action in ('groups','candidates','venues') then
    raise exception '번개약속 초대 대상 조회는 종료됐어요.';
  end if;
  return app_private.lightning_read(action,body);
end $$;
revoke all on function public.lightning_read(text,jsonb) from public,anon,authenticated;
grant execute on function public.lightning_read(text,jsonb) to authenticated;

-- Stories: posting ends and the own-story read reports canPost=false.
-- Viewing, clearing and reporting existing stories stay.
alter function public.social_story(text,jsonb) set schema app_private;
revoke all on function app_private.social_story(text,jsonb) from public,anon,authenticated,service_role;
create function public.social_story(action text,body jsonb default '{}') returns jsonb
language plpgsql security definer set search_path='' as $$
declare result jsonb;
begin
  if action in ('set','set_v7') then
    raise exception '새 스토리는 올릴 수 없어요. 기존 스토리는 삭제할 수 있어요.';
  end if;
  result:=app_private.social_story(action,body);
  if action in ('get','get_v7') and jsonb_typeof(result)='object' then
    return result||'{"canPost":false}'::jsonb;
  end if;
  return result;
end $$;
revoke all on function public.social_story(text,jsonb) from public,anon,authenticated;
grant execute on function public.social_story(text,jsonb) to authenticated;

-- Group experiences: registering availability, starting quests and claiming
-- roles end. Clearing availability, completing quests, releasing roles,
-- followups, memories and preferences stay.
alter function public.group_experience_write(text,jsonb) set schema app_private;
revoke all on function app_private.group_experience_write(text,jsonb) from public,anon,authenticated,service_role;
create function public.group_experience_write(action text,body jsonb default '{}') returns jsonb
language plpgsql security definer set search_path='' as $$
begin
  if action='availability_set' then
    raise exception '가능 시간 등록은 종료됐어요. 등록 해제는 계속 할 수 있어요.';
  end if;
  if action='quest_start' then
    raise exception '새 퀘스트는 시작할 수 없어요. 진행 중인 퀘스트는 완료할 수 있어요.';
  end if;
  if action='role_claim' then
    raise exception '새 역할 맡기는 종료됐어요. 역할 해제는 계속 할 수 있어요.';
  end if;
  return app_private.group_experience_write(action,body);
end $$;
revoke all on function public.group_experience_write(text,jsonb) from public,anon,authenticated;
grant execute on function public.group_experience_write(text,jsonb) to authenticated;

-- V7 market: new waitlist entries end. Cohort/track/visit, reading and
-- withdrawing existing waits, and operator actions stay. The public
-- anon+authenticated grant is preserved.
alter function public.v7_market(text,jsonb) set schema app_private;
revoke all on function app_private.v7_market(text,jsonb) from public,anon,authenticated,service_role;
create function public.v7_market(action text,body jsonb default '{}') returns jsonb
language plpgsql security definer set search_path='' as $$
begin
  if action='wait' then
    raise exception '대기 등록은 종료됐어요. 기존 대기는 철회할 수 있어요.';
  end if;
  return app_private.v7_market(action,body);
end $$;
revoke all on function public.v7_market(text,jsonb) from public,anon,authenticated;
grant execute on function public.v7_market(text,jsonb) to anon,authenticated;

-- Journey sharing of completed lightning meetings cannot be turned on;
-- reading the current choice and turning sharing off stay.
alter function public.group_journey_lightning(uuid,boolean) set schema app_private;
revoke all on function app_private.group_journey_lightning(uuid,boolean) from public,anon,authenticated,service_role;
create function public.group_journey_lightning(mid uuid,share boolean default null) returns boolean
language plpgsql security definer set search_path='' as $$
begin
  if share is true then
    raise exception '번개약속 기록 공유는 새로 켤 수 없어요. 공유 해제는 계속 할 수 있어요.';
  end if;
  return app_private.group_journey_lightning(mid,share);
end $$;
revoke all on function public.group_journey_lightning(uuid,boolean) from public,anon,authenticated;
grant execute on function public.group_journey_lightning(uuid,boolean) to authenticated;

-- Experience catalog: the browsing feed ends with its last consumer.
-- Flags, detail and candidates for existing activities stay.
alter function public.experience_catalog(text,jsonb) set schema app_private;
revoke all on function app_private.experience_catalog(text,jsonb) from public,anon,authenticated,service_role;
create function public.experience_catalog(action text,body jsonb default '{}') returns jsonb
language plpgsql security definer set search_path='' as $$
begin
  if action='feed' then
    raise exception '놀거리 목록은 종료됐어요. 저장한 활동 상세는 계속 확인할 수 있어요.';
  end if;
  return app_private.experience_catalog(action,body);
end $$;
revoke all on function public.experience_catalog(text,jsonb) from public,anon,authenticated;
grant execute on function public.experience_catalog(text,jsonb) to authenticated;
