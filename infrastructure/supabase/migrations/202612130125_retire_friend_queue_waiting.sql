-- Migration 121 moved independent matching out of this queue. Socialing still uses its own WAITING state.
update app_private.friend_group_queue set state='IDLE' where state='WAITING';

alter table app_private.friend_group_queue drop constraint friend_group_queue_state_check,
  add constraint friend_group_queue_state_check check (state in ('IDLE','PROPOSED','ACCEPTED','ACTIVE'));
drop index app_private.friend_group_waiting;

CREATE OR REPLACE FUNCTION app_private.friend_group_actions(action text, body jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare who uuid:=auth.uid(); entry app_private.friend_group_queue; item app_private.friend_group_matches;
  peer uuid; next_peer uuid;
begin
  if not app_private.active(who) then raise exception '가입 및 인증을 완료해 주세요.'; end if;
  if jsonb_typeof(body) is distinct from 'object' or length(body::text)>1800 then raise exception '그룹 조건을 확인해 주세요.'; end if;
  if action in ('chat_entered','first_activity_seen') then
    if exists(select 1 from app_private.friend_group_matches m where m.room=(body->>'id')::uuid and m.activation_v113)
      and public.can_read_group_chat((body->>'id')::uuid) and (action='chat_entered' or exists(
        select 1 from public.audit_logs l where l.entity=(body->>'id')::uuid and l.event='friend_group_first_activity_recommended')) then
      insert into public.audit_logs(actor,event,entity,created_at)
        values(who,'friend_group_'||action,(body->>'id')::uuid,app_private.clock()) on conflict do nothing;
      return 'true'::jsonb;
    end if;
    return 'false'::jsonb;
  end if;
  perform app_private.lock_state();
  perform app_private.limit_action(who,'friend_group_write',60);
  select * into entry from app_private.friend_group_queue where uid=who;
  if entry.match is not null then
    select * into item from app_private.friend_group_matches where id=entry.match;
    if item.state='PROPOSED' and (item.expires_at<=app_private.clock()
      or item.activation_v113 and entry.state='PROPOSED' and entry.respond_by<=app_private.clock()) then
      perform app_private.friend_match_ready(item.id);
      select * into entry from app_private.friend_group_queue where uid=who;
      select * into item from app_private.friend_group_matches where id=entry.match;
    end if;
  end if;
  case action
    when 'accept', 'decline' then
      if entry.state in ('PROPOSED','ACCEPTED') and item.state='PROPOSED' and item.id=(body->>'id')::uuid then
        if action='accept' then
          if item.activation_v113 and not app_private.friend_match_eligible(entry) then
            raise exception '공개 동의와 프로필 정보를 다시 확인해 주세요.';
          end if;
          if entry.state='PROPOSED' then
            update app_private.friend_group_queue set state='ACCEPTED' where uid=who;
            perform app_private.event(who,'friend_group_accepted',item.id);
          end if;
        else
          update app_private.friend_group_queue set state='IDLE',match=null where uid=who;
          perform app_private.event(who,'friend_group_declined',item.id);
        end if;
        perform app_private.friend_match_ready(item.id);
      end if;
    when 'review' then
      if entry.state='ACTIVE' and item.room=(body->>'id')::uuid then
        peer:=(body->>'peer')::uuid;
        if not app_private.friend_room_pair(who,peer,item.room) then raise exception '볼 수 없는 소개 카드예요.'; end if;
        if item.activation_v113 and not peer=any(entry.intro_seen) then
          select q.uid into next_peer from app_private.friend_group_queue q
            where q.match=item.id and q.state='ACTIVE' and not q.uid=any(entry.intro_seen)
              and app_private.friend_match_eligible(q) and app_private.friend_room_pair(who,q.uid,item.room) order by q.uid limit 1;
          if peer is distinct from next_peer or not app_private.friend_match_eligible(entry) then
            raise exception '현재 카드의 프로필을 확인해 주세요.';
          end if;
          if cardinality(entry.intro_seen)=0 then perform app_private.event(who,'friend_group_intro_started',item.room); end if;
        end if;
        update app_private.friend_group_queue set intro_seen=array_append(intro_seen,peer) where uid=who and not peer=any(intro_seen);
        if found and (item.activation_v113 and app_private.friend_intro_complete(who,item.room) or not item.activation_v113
          and not exists(select 1 from app_private.friend_group_queue q where q.match=entry.match and q.state='ACTIVE'
            and app_private.friend_room_pair(who,q.uid,item.room) and q.uid<>peer and not q.uid=any(entry.intro_seen))) then
          perform app_private.event(who,'friend_group_intro_complete',item.room);
        end if;
      end if;
    when 'privacy' then
      if jsonb_typeof(body->'shareBasics') is distinct from 'boolean' or jsonb_typeof(body->'sharePhoto') is distinct from 'boolean'
        or jsonb_typeof(body->'receive') is distinct from 'boolean' then raise exception '공개 설정을 확인해 주세요.'; end if;
      if (body->'shareBasics'='false'::jsonb or body->'sharePhoto'='false'::jsonb) and entry.disclosure_at is not null then
        if entry.state='ACTIVE' and item.activation_v113 then
          perform app_private.groups_action(who,'leave_group',jsonb_build_object('groupId',item.room));
          perform app_private.event(who,'friend_group_disclosure_withdrawn',item.room);
        elsif entry.state in ('PROPOSED','ACCEPTED') then
          update app_private.friend_group_queue set state='IDLE',match=null where uid=who;
          if item.id is not null then perform app_private.friend_match_ready(item.id); end if;
        end if;
        update app_private.friend_group_queue set disclosure_at=null where uid=who;
      end if;
      update app_private.friend_group_queue set share_basics=(body->>'shareBasics')::boolean,
        share_photo=(body->>'sharePhoto')::boolean,receive=(body->>'receive')::boolean where uid=who;
      if item.room is not null then perform app_private.bump_friend_room(item.room); end if;
    else raise exception '그룹 요청을 확인해 주세요.';
  end case;
  return app_private.friend_group_status(who);
exception when invalid_text_representation or check_violation or not_null_violation then
  raise exception '나이, 이동 거리, 가능한 시간과 공개 설정을 확인해 주세요.';
end $function$;

CREATE OR REPLACE FUNCTION app_private.friend_group_status(who uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  select data.value||jsonb_build_object(
    'introRequired',gate.required,
    'v113',coalesce(m.activation_v113,false),'replacements',coalesce(m.replacements,0),
    'profileReady',app_private.friend_match_profile(who),
    'offered',case when m.activation_v113 then 4 else (select count(*) from app_private.friend_group_offers f where f.match=m.id) end,
    'expiresAt',case when m.state='PROPOSED' then
      case when m.activation_v113 and q.state='PROPOSED' then q.respond_by else m.expires_at end end)
    ||case when m.activation_v113 then jsonb_build_object('intro',coalesce((select jsonb_agg(card order by card->>'id')
      from jsonb_array_elements(data.value->'intro') v(card) join app_private.friend_group_queue peer on peer.uid=(card->>'id')::uuid
      where app_private.friend_match_eligible(q) and app_private.friend_match_eligible(peer)),'[]'::jsonb)) else '{}'::jsonb end
    ||case when gate.required then '{"members":[],"lastMessageAt":null}'::jsonb else '{}'::jsonb end
  from (values(who)) requested(id) left join app_private.friend_group_queue q on q.uid=requested.id
  left join app_private.friend_group_matches m on m.id=q.match
  cross join lateral (select app_private.friend_group_status_before_activation(who) value) data
  cross join lateral (select coalesce(m.activation_v113 and m.room is not null
    and not app_private.friend_intro_complete(who,m.room),false) required) gate
$function$;

CREATE OR REPLACE FUNCTION public.pilot_operations(action text, body jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare who uuid:=auth.uid(); notification_id uuid; recipient uuid; address text; settings app_private.v12_settings;
begin
  if who is null or app_private.mock() or jsonb_typeof(body) is distinct from 'object' or length(body::text)>512
    then raise exception '파일럿 운영 요청을 확인해 주세요.'; end if;
  perform app_private.limit_action(who,'v12_pilot_operations',40);
  if action='email_preference' then
    return jsonb_build_object('enabled',exists(select 1 from app_private.v12_email_preferences where uid=who));
  elsif action='email_consent' and jsonb_typeof(body->'enabled')='boolean' then
    perform app_private.lock_state();
    if (body->>'enabled')::boolean then
      if not app_private.v12_member(who) or not exists(select 1 from auth.users u
        where u.id=who and u.email_confirmed_at is not null and u.email is not null
          and not (lower(u.email) like '%@privaterelay.appleid.com' and exists(
            select 1 from app_private.v12_apple_accounts where uid=who and (not relay_enabled or disconnected))))
        then raise exception '승인된 계정과 확인된 이메일이 필요해요.'; end if;
      insert into app_private.v12_email_preferences(uid) values(who) on conflict do nothing;
      if found then perform app_private.event(who,'pilot_email_allowed'); end if;
    else
      delete from app_private.v12_email_preferences where uid=who;
      if found then perform app_private.event(who,'pilot_email_withdrawn'); end if;
    end if;
    return '{"ok":true}'::jsonb;
  end if;
  if not app_private.v12_admin(who) then raise exception '운영자 2단계 인증이 필요해요.'; end if;
  case action
  when 'status' then
    select * into settings from app_private.v12_settings;
    return jsonb_build_object('matching',settings.matching,'payment',settings.payment,'recruitment',settings.recruitment,
      'waiting',(select count(*) from app_private.socialing_preferences p
        join app_private.socialing_units u on u.id=p.unit
        where u.state='WAITING' and u.expires_at>app_private.clock() and app_private.v12_member(p.uid)),
      'offers',(select count(distinct q.match) from app_private.friend_group_queue q
        where q.state in ('PROPOSED','ACCEPTED') and app_private.v12_member(q.uid)),
      'groups',(select count(distinct q.match) from app_private.friend_group_queue q
        where q.state='ACTIVE' and app_private.v12_member(q.uid)),
      'scheduled',(select count(*) from app_private.v7_proposals p where (p.friend_activity is not null or p.pilot_direct_deposit)
        and p.status='CONFIRMED' and p.starts_at>=statement_timestamp() and app_private.v12_member(p.host)),
      'paid', (select count(*) from app_private.v12_payments where paid_at is not null and channel_mode='LIVE'),
      'returned', (select count(*) from app_private.v12_payments where returned_at is not null and channel_mode='LIVE'),
      'review', (select count(*) from app_private.v12_payments where state in ('PAYMENT_REVIEW','REFUND_FAILED')));
  when 'participant' then
    recipient:=(body->>'uid')::uuid;
    return coalesce((select jsonb_build_object('status',u.status,
      'identity',exists(select 1 from public.identity_verifications i where i.user_id=recipient and i.verified_at=u.identity_at and i.provider='portone_v2'),
      'face',case when u.face_at is not null then 'VERIFIED' else f.state end,
      'approved',coalesce(m.approved,false),
      'matchState',q.state,
      'lastMatchFailure',(select case l.event when 'friend_group_offer_expired' then '응답 기한 만료'
        when 'friend_group_ineligible' then '참가 조건 변경' when 'friend_group_declined' then '참가 거절' end
        from public.audit_logs l where l.actor=recipient and l.created_at>=q.joined_at
        and l.event in ('friend_group_offer_expired','friend_group_ineligible','friend_group_declined')
        order by l.created_at desc,l.id desc limit 1),
      'phoneChange',exists(select 1 from app_private.v12_phone_change_windows w where w.uid=recipient
        and w.expires_at>statement_timestamp()))
      from public.private_user_data u left join app_private.v12_face_submissions f on f.uid=u.user_id
      left join app_private.v12_pilot_members m on m.uid=u.user_id
      left join app_private.friend_group_queue q on q.uid=u.user_id where u.user_id=recipient),'{}');
  when 'phone_change' then
    recipient:=(body->>'uid')::uuid;
    perform app_private.lock_state();
    if recipient=who or not app_private.v12_member(recipient) or jsonb_typeof(body->'enabled') is distinct from 'boolean'
      then raise exception '승인된 참가자의 본인 확인 요청을 검토해 주세요.'; end if;
    delete from app_private.v12_identity_attempts where uid=recipient and phone_change and verified_at is null;
    if (body->>'enabled')::boolean then
      insert into app_private.v12_phone_change_windows(uid,expires_at) values(recipient,statement_timestamp()+interval '30 minutes')
        on conflict(uid) do update set expires_at=excluded.expires_at;
      perform app_private.event(who,'pilot_phone_change_allowed',recipient);
    else
      delete from app_private.v12_phone_change_windows where uid=recipient;
      perform app_private.event(who,'pilot_phone_change_revoked',recipient);
    end if;
    return '{"ok":true}'::jsonb;
  when 'email_queue' then
    return coalesce((select jsonb_agg(to_jsonb(v)) from (
      select n.id,n.title,n.created_at from public.notifications n
      join app_private.v12_email_preferences e on e.uid=n.user_id and n.created_at>=e.agreed_at
      left join app_private.v12_manual_deliveries d on d.notification=n.id
      where n.read_at is null and n.created_at>=statement_timestamp()-interval '24 hours'
        and (d.notification is null or d.operator=who and d.sent_at is null)
        and app_private.v12_member(n.user_id)
        and app_private.v12_email_notice(n.path,n.title)
      order by n.created_at limit 30
    ) v),'[]');
  when 'email_reserve', 'email_sent' then
    notification_id:=(body->>'id')::uuid;
    perform app_private.lock_state();
    select n.user_id,u.email into recipient,address from public.notifications n
      join auth.users u on u.id=n.user_id and u.email_confirmed_at is not null
      join app_private.v12_email_preferences e on e.uid=n.user_id and n.created_at>=e.agreed_at
      where n.id=notification_id and n.created_at>=statement_timestamp()-interval '24 hours'
        and (action='email_sent' or n.read_at is null)
        and app_private.v12_member(n.user_id)
        and app_private.v12_email_notice(n.path,n.title);
    if recipient is null or address is null then raise exception '수신 동의와 최신 알림을 확인해 주세요.'; end if;
    if action='email_reserve' then
      if exists(select 1 from app_private.v12_manual_deliveries d where d.owner=recipient
        and d.notification<>notification_id and d.reserved_at>statement_timestamp()-interval '1 hour')
        then raise exception '최근 안내를 확인한 후 한 시간 뒤 다시 시도해 주세요.'; end if;
      insert into app_private.v12_manual_deliveries(notification,owner,operator)
        values(notification_id,recipient,who) on conflict do nothing;
      if found then perform app_private.event(who,'pilot_manual_email_reserved',notification_id); end if;
      if not exists(select 1 from app_private.v12_manual_deliveries d where d.notification=notification_id
        and d.operator=who and d.sent_at is null) then raise exception '이미 처리 중이거나 전달된 알림이에요.'; end if;
      return jsonb_build_object('email',address);
    end if;
    update app_private.v12_manual_deliveries set sent_at=statement_timestamp()
      where notification=notification_id and operator=who and sent_at is null;
    if not found then raise exception '전달 예약 기록을 확인해 주세요.'; end if;
    perform app_private.event(who,'pilot_manual_email_sent',notification_id);
    return '{"ok":true}'::jsonb;
  else raise exception '운영 작업을 확인해 주세요.';
  end case;
end $function$;
