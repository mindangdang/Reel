-- V17.3 Workstream C2: communication-notification payload producer.
-- Replaces the group push message builder so a realtime job carrying exactly
-- one visible chat message or Moment reply includes a validated `reelComm`
-- block (contract v1) for the iOS Notification Service Extension. Digest
-- jobs, reactions, Moment posts, and multi-event batches stay ordinary
-- notifications. All existing preference/quiet-hours/membership/blocking/
-- read-state filters are preserved; eligibility is rechecked again in
-- push_guard_deliveries immediately before sending.
--
-- Avatar privacy: only the private-bucket object path is included here.
-- push-dispatch mints a short-lived (30 min), single-object signed URL at
-- send time after the guard recheck. The bucket stays private and no
-- permanent public URL is ever placed in a payload. A block or consent
-- change after dispatch cannot recall an already-delivered notification or
-- an unexpired signed URL; the short expiry bounds that window.

create or replace function app_private.v16_group_push_messages(j app_private.v16_group_push_jobs,t timestamptz)
returns jsonb language plpgsql stable set search_path='' as $$
declare
  comm jsonb;
  visible_count int;
  ev app_private.v16_group_push_events;
begin
  -- Existing eligibility gate (unchanged semantics from 202612150144).
  if not exists(
    select 1 from public.private_user_data u
    left join app_private.experience_preferences p on p.user_id=u.user_id
    left join app_private.v16_group_notification_preferences prefs
      on (prefs.room,prefs.person)=(j.room,j.person)
    where u.user_id=j.person and u.notifications_enabled and coalesce(p.groups,true)
      and coalesce(prefs.mode,'realtime')=j.mode
      and app_private.v16_group_notification_member(j.person,j.room)
      and j.finished_at is null and j.expires_at>t
      and not app_private.v16_group_push_quiet(p,t)
      and exists(select 1 from app_private.v16_group_push_events e where e.job=j.id
        and app_private.v16_group_push_event_visible(e,j.room))
  ) then
    return '[]'::jsonb;
  end if;

  if j.mode='realtime' then
    select count(*) into visible_count
    from app_private.v16_group_push_events e
    where e.job=j.id and app_private.v16_group_push_event_visible(e,j.room);
    if visible_count=1 then
      select e.* into ev from app_private.v16_group_push_events e
      where e.job=j.id and app_private.v16_group_push_event_visible(e,j.room);
      -- Only genuine person-to-person content is communication-eligible:
      -- group chat messages and replies to a Moment. Reactions and Moment
      -- posts remain ordinary notifications.
      if ev.kind in ('chat','reply') then
        select jsonb_build_object(
          'v',1,
          'kind',case when ev.kind='reply' then 'moment_reply' else 'group_message' end,
          'eventId',ev.subject,
          'messageId',ev.subject,
          'sender',jsonb_build_object('id',ev.actor,'name',sender.nickname)
            || case when sender.photo_path is not null
                    then jsonb_build_object('avatarPath',sender.photo_path) else '{}'::jsonb end,
          'conversation',jsonb_build_object(
            'id',j.room,'type','group','groupName',g.name,
            'others',coalesce((select jsonb_agg(jsonb_build_object('id',m.user_id,'name',pr.nickname)
                order by pr.nickname)
              from (select gm.user_id from public.group_members gm
                    where gm.group_id=j.room and gm.left_at is null
                      and gm.user_id not in (j.person,ev.actor)
                    order by gm.user_id limit 8) m
              join public.profiles pr on pr.user_id=m.user_id),'[]'::jsonb)),
          'path','/group/'||j.room)
          || case when coalesce((select p.preview_enabled from app_private.push_preferences p
                      where p.person=j.person),false)
                  then jsonb_build_object('preview',left(msg.body,160)) else '{}'::jsonb end
        into comm
        from public.profiles sender
        join public.groups g on g.id=j.room
        join public.messages msg on msg.id=ev.subject
        where sender.user_id=ev.actor;
      end if;
    end if;
  end if;

  return coalesce((
    select jsonb_agg(jsonb_build_object('to',d.token,
      'title',case when j.mode='digest' then '그룹 소셜 알림 요약' else '새 그룹 활동' end,
      'body',case when j.mode='digest' then '그룹에 새로 올라온 소식을 확인해 보세요.'
                  else '그룹에 새로운 소식이 있어요.' end,
      'data',jsonb_build_object('path','/group/'||j.room,'conversationId',j.room)
        || case when comm is not null then jsonb_build_object('reelComm',comm) else '{}'::jsonb end)
      order by d.token)
    from public.device_tokens d
    where d.user_id=j.person and d.invalidated_at is null
  ),'[]'::jsonb);
end $$;
revoke execute on function app_private.v16_group_push_messages(app_private.v16_group_push_jobs,timestamptz)
  from public,anon,authenticated,service_role;
