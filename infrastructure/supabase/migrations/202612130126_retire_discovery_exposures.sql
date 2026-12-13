-- Retire the 30-day exposure cache and its listeners. Current participant boards compute visibility on every query.

CREATE OR REPLACE FUNCTION public.contact_privacy(action text, body jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare uid uuid:=auth.uid(); number text; own_digest bytea; changed bytea;
begin
  if uid is null or not app_private.active(uid) then raise exception '가입 및 인증을 완료해 주세요.'; end if;
  if length(body::text)>256 or action is null or action not in ('get','add','remove') then
    raise exception '입력 항목을 확인해 주세요.';
  end if;
  if action<>'get' then perform app_private.lock_state(); end if;
  perform app_private.limit_action(uid,'contact_privacy_'||action,case when action='get' then 45 else 12 end);
  own_digest:=app_private.verified_contact_digest(uid);
  if action='add' then
    if own_digest is null then raise exception '인증된 전화번호를 연결한 뒤 이용할 수 있어요.'; end if;
    number:=app_private.normalize_contact_phone(body->>'phone');
    if number is null then raise exception '휴대폰 번호 또는 국가번호가 포함된 전화번호를 입력해 주세요.'; end if;
    if (select count(*) from app_private.contact_blocks where owner_id=uid)>=200 then
      raise exception '차단한 번호는 최대 200개까지 관리할 수 있어요.';
    end if;
    insert into app_private.contact_blocks(owner_id,digest,suffix)
      values(uid,app_private.contact_digest(number),right(number,2))
      on conflict(owner_id,digest) do nothing returning digest into changed;
  elsif action='remove' then
    delete from app_private.contact_blocks where owner_id=uid and id=(body->>'id')::uuid returning digest into changed;
  end if;
  if changed is not null then
    insert into public.discovery_revisions as r(viewer) values(uid)
    on conflict(viewer) do update set revision=r.revision+1;
  end if;
  return jsonb_build_object('available',own_digest is not null,'entries',coalesce(
    (select jsonb_agg(jsonb_build_object('id',id,'suffix',suffix) order by created_at desc,id)
      from app_private.contact_blocks where owner_id=uid),'[]'));
end $function$;

CREATE OR REPLACE FUNCTION app_private.experience_maintenance()
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare t timestamptz:=app_private.clock(); m app_private.lightning_meetings; i app_private.lightning_invitations;
begin
  perform app_private.experience_maintenance_v4();
  for m in select * from app_private.lightning_meetings where status in ('PENDING','CONFIRMED')
    and (respond_by<=t or starts_at between t and t+interval '1 hour')
    and (starts_at>=t-interval '1 day' or starts_at<=t-interval '7 days' or status='PENDING')
    order by starts_at desc limit 300 for update skip locked loop
    if m.respond_by<=t then
      for i in update app_private.lightning_invitations set status='EXPIRED',updated_at=t
        where meeting_id=m.id and status='INVITED' returning * loop
        perform app_private.lightning_notice(m,i.recipient,m.host,'invitation_expired','초대 응답 시간이 지났어요');
      end loop;
      update app_private.lightning_meetings set status=app_private.lightning_status(m) where id=m.id
        and status is distinct from app_private.lightning_status(m);
    end if;
    if app_private.lightning_status(m)='CONFIRMED' and m.starts_at between t and t+interval '1 hour' then
      for i in select * from app_private.lightning_invitations where meeting_id=m.id and status='ACCEPTED' loop
        perform app_private.lightning_notice(m,i.recipient,m.host,'reminder','곧 약속이 시작돼요');
        perform app_private.lightning_notice(m,m.host,i.recipient,'reminder','곧 약속이 시작돼요');
      end loop;
    end if;
  end loop;
end $function$;

CREATE OR REPLACE FUNCTION public.v5_product_metrics(month_start date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare starts timestamptz:=month_start::timestamp at time zone 'Asia/Seoul';
  period_end timestamptz:=(month_start+interval '1 month') at time zone 'Asia/Seoul'; summary jsonb;
begin
  if app_private.mock() then return '{}'::jsonb; end if;
  if month_start is null or extract(day from month_start)<>1 or period_end>app_private.clock() then
    raise exception '종료된 집계 월의 첫 날짜를 입력해 주세요.';
  end if;
  with formed as (
    select c.composition,g.first_verified_at,
      (select count(*) from public.meetings m where m.group_id=c.group_id and m.verified_at<period_end) as verified
    from app_private.v5_group_composition c join public.groups g on g.id=c.group_id
    where c.activated_at>=starts and c.activated_at<period_end
  ), targeted as (
    select s.intensity,count(*) total,count(*) filter(where m.joined_at<period_end) accepted
    from public.group_invitations i join app_private.v5_invitation_intensity s using(group_id,invitee)
    left join public.group_members m on (m.group_id,m.user_id)=(i.group_id,i.invitee)
    where i.created_at>=starts and i.created_at<period_end group by s.intensity
  ), lightning as materialized (
    select m.id,m.host,exists(select 1 from public.audit_logs a
      where a.entity=m.id and a.event='lightning_accept' and a.created_at<period_end) formed
    from app_private.lightning_meetings m where m.created_at>=starts and m.created_at<period_end
  ), lightning_recipients as (
    select count(*) total,count(*) filter(where exists(select 1 from public.audit_logs a
      where (a.entity,a.actor)=(i.meeting_id,i.recipient) and a.event='lightning_accept' and a.created_at<period_end)) accepted
    from app_private.lightning_invitations i join lightning l on l.id=i.meeting_id
  ), lightning_repeat as (
    select count(*) uses from lightning group by host
  )
  select jsonb_build_object(
    'sameGenderGroupPct',(select app_private.v5_rate(count(*) filter(where composition='same'),count(*)) from formed),
    'mixedGenderGroupPct',(select app_private.v5_rate(count(*) filter(where composition='mixed'),count(*)) from formed),
    'sameGenderFirstMeetingPct',(select app_private.v5_rate(count(*) filter(where first_verified_at<period_end),count(*)) from formed where composition='same'),
    'sameGenderRepeatPct',(select app_private.v5_rate(count(*) filter(where verified>=2),count(*)) from formed where composition='same' and verified>=1),
    'intensity',(select jsonb_agg(jsonb_build_object('level',level,
      'inviteSharePct',app_private.v5_rate(coalesce(i.total,0),(select sum(total)::bigint from targeted)),
      'inviteAcceptPct',app_private.v5_rate(i.accepted,i.total)) order by level)
      from generate_series(0,3) level left join targeted i on i.intensity=level),
    'lightningProposedPct',app_private.v5_rate((select count(*) from lightning_repeat),
      (select count(*) from public.profiles p where app_private.can_discover(p.user_id) and app_private.active(p.user_id))),
    'lightningInviteAcceptedPct',(select app_private.v5_rate(accepted,total) from lightning_recipients),
    'lightningFormedPct',(select app_private.v5_rate(count(*) filter(where formed),count(*)) from lightning),
    'lightningRepeatPct',(select app_private.v5_rate(count(*) filter(where uses>=2),count(*)) from lightning_repeat)
  ) into summary;
  return summary;
end $function$;

drop trigger invitation_consent_revision on public.private_user_data;
drop trigger notify_universal_intent_revision on app_private.user_intents;
drop trigger social_story_discovery_revision on app_private.social_stories;
drop trigger wishlist_discovery_revision on app_private.activity_saves;
drop trigger wishlist_delete_discovery_revision on app_private.activity_saves;
drop function app_private.notify_intent_revision();
drop table app_private.discovery_exposure;
