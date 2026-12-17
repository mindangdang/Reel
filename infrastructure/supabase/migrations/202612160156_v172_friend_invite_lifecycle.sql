-- V17.2 friend invite lifecycle: the preview RPC reports a coarse state to
-- whoever holds the token instead of only {expiresAt}|null, so an expired,
-- consumed, cancelled or own invite no longer looks valid until acceptance
-- fails. Blocked/report pairs and inactive senders collapse into
-- 'unavailable' so the state never reveals a safety relationship. Accept and
-- decline keep every existing guard (expiry, cancellation, idempotent replay,
-- safe pair) but raise state-specific messages with a machine-readable
-- detail. Function signatures are unchanged (jsonb in/out), so the generated
-- database types need no regeneration.

create or replace function public.v15_team_invite_preview(invite text) returns jsonb
language plpgsql stable security definer set search_path='' as $$
declare found app_private.v15_team_onboarding_invites; who uuid:=auth.uid();
begin
  if not app_private.v15_enabled() or invite is null or invite !~ '^[a-f0-9]{64}$' then
    return jsonb_build_object('state','unavailable');
  end if;
  select * into found from app_private.v15_team_onboarding_invites i
    where i.token_hash=extensions.digest(invite,'sha256');
  if found.id is null then return jsonb_build_object('state','unavailable'); end if;
  if found.state in ('ACCEPTED','DECLINED') then
    return jsonb_build_object('state','consumed');
  end if;
  if found.state='CANCELLED' then return jsonb_build_object('state','cancelled'); end if;
  if found.state='EXPIRED' or found.expires_at<=app_private.clock() then
    return jsonb_build_object('state','expired');
  end if;
  if who is not null and found.sender=who then
    return jsonb_build_object('state','self','expiresAt',found.expires_at);
  end if;
  if not app_private.active(found.sender)
    or (who is not null and not app_private.socialing_safe_pair(who,found.sender)) then
    return jsonb_build_object('state','unavailable');
  end if;
  return jsonb_build_object('state','valid','expiresAt',found.expires_at);
end $$;

create or replace function public.v15_team_onboarding(action text,body jsonb default '{}') returns jsonb
language plpgsql security definer set search_path='' as $$
declare who uuid:=auth.uid(); peer uuid; invite app_private.v15_team_onboarding_invites;
  token text; t timestamptz:=app_private.clock();
begin
  if who is null or not app_private.active(who) then raise exception '프로필과 본인인증을 완료해 주세요.'; end if;
  if action='status' then return app_private.v15_team_onboarding_view(who); end if;
  if not app_private.v15_enabled() or jsonb_typeof(body) is distinct from 'object' or length(body::text)>300 then
    raise exception '친구 연결을 사용할 수 없어요.';
  end if;
  perform app_private.lock_state();
  perform app_private.limit_action(who,'v15_team_onboarding',20);
  case action
    when 'invite' then
      update app_private.v15_team_onboarding_invites set state=case when expires_at<=t then 'EXPIRED' else 'CANCELLED' end
        where sender=who and state='PENDING';
      token:=encode(extensions.gen_random_bytes(32),'hex');
      insert into app_private.v15_team_onboarding_invites(sender,token_hash,expires_at)
        values(who,extensions.digest(token,'sha256'),t+interval '7 days') returning * into invite;
      perform app_private.event(who,'v15_team_invited',invite.id);
    when 'cancel' then
      update app_private.v15_team_onboarding_invites set state='CANCELLED'
        where id=(body->>'id')::uuid and sender=who and state='PENDING' and expires_at>t;
    when 'accept','decline' then
      token:=body->>'token';
      if token is null or token !~ '^[a-f0-9]{64}$' then
        raise exception using message='이 친구 초대장을 사용할 수 없어요.',detail='invite_state:unavailable';
      end if;
      select * into invite from app_private.v15_team_onboarding_invites where token_hash=extensions.digest(token,'sha256');
      if invite.respondent=who and ((action,invite.state) in (('accept','ACCEPTED'),('decline','DECLINED'))) then
        return app_private.v15_team_onboarding_view(who);
      end if;
      if invite.id is null then
        raise exception using message='이 친구 초대장을 사용할 수 없어요.',detail='invite_state:unavailable';
      elsif invite.state in ('ACCEPTED','DECLINED') then
        raise exception using message='이미 응답이 끝난 친구 초대장이에요.',detail='invite_state:consumed';
      elsif invite.state='CANCELLED' then
        raise exception using message='보낸 사람이 취소한 친구 초대장이에요.',detail='invite_state:cancelled';
      elsif invite.state='EXPIRED' or invite.expires_at<=t then
        raise exception using message='응답 기한이 지난 친구 초대장이에요.',detail='invite_state:expired';
      elsif invite.sender=who then
        raise exception using message='내가 보낸 초대장은 내가 수락할 수 없어요.',detail='invite_state:self';
      elsif not app_private.active(invite.sender) or not app_private.socialing_safe_pair(who,invite.sender) then
        raise exception using message='이 친구 초대장을 사용할 수 없어요.',detail='invite_state:unavailable';
      end if;
      if action='accept' then
        perform app_private.v15_link_friends(who,invite.sender);
        perform app_private.event(who,'v15_team_linked',invite.id);
      end if;
      update app_private.v15_team_onboarding_invites set respondent=who,
        state=case when action='accept' then 'ACCEPTED' else 'DECLINED' end where id=invite.id;
      token:=null;
    when 'disconnect' then
      peer:=(body->>'id')::uuid;
      update app_private.v15_team_onboarding_links set disconnected_at=t
        where (first_member,second_member)=(least(who,peer),greatest(who,peer)) and disconnected_at is null;
    else
      raise exception '친구 초대 정보를 확인해 주세요.';
  end case;
  return app_private.v15_team_onboarding_view(who)||jsonb_build_object('token',token);
end $$;
