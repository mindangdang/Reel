-- R2-A independent review: close response authorization and rate-budget gaps.
-- Forward-only replacement of .007 functions; no R2-B/R2-D writers or providers.
-- Existing signatures, owners and ACLs are preserved by CREATE OR REPLACE.

create or replace function reel_private.formation_respond_internal(
  p_actor uuid, p_invitation uuid, p_action text, p_key uuid,
  p_canonical text, p_token_digest bytea, p_member_mode boolean,
  p_raw_token text default null
) returns jsonb language plpgsql volatile set search_path = '' as $$
declare v_i reel_private.invitation%rowtype;
declare v_batch_state text;
declare v_a reel_private.invite_acceptance%rowtype;
declare v_existing reel_private.invite_acceptance%rowtype;
declare v_token reel_private.invitation_token%rowtype;
declare v_replay jsonb;
declare v_rate jsonb;
declare v_now timestamptz;
declare v_result jsonb;
declare v_acceptance_id uuid;
declare v_revision bigint;
declare v_consumed boolean;
begin
  select * into v_i from reel_private.invitation where id = p_invitation;
  if not found then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  perform 1 from reel_private.invite_batch where id = v_i.batch_id for update;
  select state into v_batch_state from reel_private.invite_batch where id = v_i.batch_id;
  select * into v_i from reel_private.invitation where id = p_invitation for update;
  select * into v_a from reel_private.invite_acceptance
  where id = v_i.acceptance_id for update;
  select * into v_token from reel_private.invitation_token
  where invitation_id = p_invitation for update;

  v_rate := reel_private.formation_rate_consume(
    'invite_respond_actor',
    reel_private.formation_rate_subject('actor:' || p_actor::text));
  if not (v_rate->>'allowed')::boolean then
    return reel_private.formation_error_envelope(
      'RATE_LIMITED', 429, (v_rate->>'retryAfterSeconds')::integer);
  end if;
  v_rate := reel_private.formation_rate_consume(
    'invite_respond_global', reel_private.formation_rate_subject('global'));
  if not (v_rate->>'allowed')::boolean then
    return reel_private.formation_error_envelope(
      'RATE_LIMITED', 429, (v_rate->>'retryAfterSeconds')::integer);
  end if;

  -- Reject unavailable relations before receipt lookup, including aliases
  -- of the original acceptance. Withdrawal remains possible after issuer
  -- revocation, but its projection must not disclose the issuer's profile.
  if reel_private.formation_pair_blocked(v_i.inviter, p_actor)
     or (p_action <> 'withdraw' and not reel_private.formation_allowed(v_i.inviter))
     or (v_a.id is not null and v_a.accepter <> p_actor)
     or (v_i.state <> 'open' and not p_member_mode
         and v_i.responded_token_digest is distinct from p_token_digest
         and v_token.digest is distinct from p_token_digest) then
    return reel_private.formation_error_envelope('INVITE_INVALID', 404);
  end if;
  begin
    v_replay := reel_private.receipt_lookup(
      p_actor, 'invite_respond', p_invitation, p_key, p_canonical);
  exception when sqlstate 'PT422' then
    -- Rate charges survive this expected semantic conflict.
    return reel_private.formation_error_envelope('IDEMPOTENCY_KEY_CONFLICT', 422);
  end;
  if v_replay is not null then
    if v_a.id is not null then
      return jsonb_build_object('data',
        reel_private.formation_acceptance_projection(v_a.id, p_actor)
        || case when v_a.invitation_id <> p_invitation
          then jsonb_build_object('duplicateWaiting', true) else '{}'::jsonb end);
    end if;
    return reel_private.formation_error_envelope('INVITE_INVALID', 404);
  end if;

  v_now := clock_timestamp();
  if p_action = 'withdraw' then
    if v_a.id is null or v_a.accepter <> p_actor
       or (not p_member_mode
           and v_i.responded_token_digest is distinct from p_token_digest) then
      return reel_private.formation_error_envelope('INVITE_INVALID', 404);
    end if;
    if v_a.state = 'waiting' and v_a.wait_expires_at <= v_now then
      perform reel_private.formation_expire_acceptance(v_a.id);
    elsif v_a.state = 'waiting' then
      update reel_private.invite_acceptance
      set state = 'withdrawn', terminal_at = v_now,
          terminal_reason = 'withdrawn', revision = revision + 1
      where id = v_a.id returning revision into v_revision;
      perform reel_private.formation_propagate_acceptance_terminal(
        v_a.id, 'withdrawn', 'withdrawn', v_now);
      perform reel_private.formation_notify(
        v_i.inviter, 'formation.invitation.withdrawn', v_a.id, v_revision,
        'invitation_batch', v_a.batch_id);
    elsif v_a.state <> 'withdrawn' and v_a.state <> 'expired' then
      return reel_private.formation_error_envelope('INVALID_STATE', 409);
    end if;
    v_result := jsonb_build_object('data',
      reel_private.formation_acceptance_projection(v_a.id, p_actor));
    perform reel_private.formation_operation_record('invite_respond', p_invitation, p_key);
    perform reel_private.receipt_store(
      p_actor, 'invite_respond', p_invitation, p_key, p_canonical,
      jsonb_build_object('data', jsonb_build_object(
        'acceptanceId', v_a.id, 'inviteBatchId', v_i.batch_id,
        'invitationId', p_invitation,
        'state', v_result->'data'->>'state')));
    return v_result;
  end if;

  if v_i.state <> 'open' then
    if v_a.id is not null and v_a.accepter = p_actor
       and (p_member_mode
            or v_i.responded_token_digest is not distinct from p_token_digest) then
      if (p_action = 'accept' and v_a.state in ('waiting', 'selected'))
         or (p_action = 'decline' and v_a.state = 'declined') then
        v_result := jsonb_build_object('data',
          reel_private.formation_acceptance_projection(v_a.id, p_actor)
          || case when v_a.invitation_id <> p_invitation
            then jsonb_build_object('duplicateWaiting', true) else '{}'::jsonb end);
        perform reel_private.formation_operation_record(
          'invite_respond', p_invitation, p_key);
        perform reel_private.receipt_store(
          p_actor, 'invite_respond', p_invitation, p_key, p_canonical,
          jsonb_build_object('data', jsonb_build_object(
            'acceptanceId', v_a.id, 'inviteBatchId', v_i.batch_id,
            'invitationId', p_invitation,
            'state', v_result->'data'->>'state')));
        return v_result;
      end if;
      return reel_private.formation_error_envelope('INVITE_ALREADY_RESPONDED', 409);
    end if;
    if v_i.state = 'expired' or v_i.expires_at <= v_now then
      return reel_private.formation_error_envelope('INVITE_EXPIRED', 410);
    end if;
    return reel_private.formation_error_envelope('INVITE_INVALID', 404);
  end if;

  if v_i.expires_at <= v_now then
    perform reel_private.formation_expire_invitation(p_invitation);
    return reel_private.formation_error_envelope('INVITE_EXPIRED', 410);
  end if;
  if v_batch_state <> 'open' then
    return reel_private.formation_error_envelope('INVITE_INVALID', 404);
  end if;
  if p_actor = v_i.inviter then
    return reel_private.formation_error_envelope('VALIDATION_FAILED', 422);
  end if;
  if not reel_private.formation_allowed(v_i.inviter)
     or reel_private.formation_pair_blocked(v_i.inviter, p_actor)
     or reel_private.formation_same_active_team(v_i.inviter, p_actor) then
    return reel_private.formation_error_envelope('INVITE_INVALID', 404);
  end if;
  if p_member_mode then
    if v_i.target_account is distinct from p_actor or v_token.digest is null then
      return reel_private.formation_error_envelope('INVITE_INVALID', 404);
    end if;
  elsif v_token.digest is distinct from p_token_digest then
    return reel_private.formation_error_envelope('INVITE_INVALID', 404);
  end if;

  if p_action = 'accept' then
    select * into v_existing from reel_private.invite_acceptance
    where inviter = v_i.inviter and accepter = p_actor and state = 'waiting'
    for update;
    if found and v_existing.wait_expires_at <= v_now then
      perform 1 from reel_private.invite_batch
      where id = v_existing.batch_id for update;
      perform 1 from reel_private.invitation
      where id = v_existing.invitation_id for update;
      perform reel_private.formation_expire_acceptance(v_existing.id);
      v_existing := null;
    end if;

    if p_member_mode then
      update reel_private.invitation_token
      set digest = null, consumed_at = v_now, consumed_by = p_actor
      where invitation_id = p_invitation and digest is not null
        and expires_at > v_now;
      v_consumed := found;
    else
      v_consumed := reel_private.invitation_token_consume(
        p_invitation, p_raw_token, p_actor);
    end if;
    if not v_consumed then
      return reel_private.formation_error_envelope('INVITE_INVALID', 404);
    end if;

    if v_existing.id is not null then
      update reel_private.invitation
      set state = 'accepted', acceptance_id = v_existing.id,
          responded_at = v_now, responded_token_digest = v_token.digest,
          revision = revision + 1
      where id = p_invitation;
      update reel_private.invite_batch set revision = revision + 1
      where id = v_i.batch_id;
      perform reel_private.formation_revoke_invitation_inbox(p_invitation);
      v_result := jsonb_build_object('data',
        reel_private.formation_acceptance_projection(v_existing.id, p_actor)
        || jsonb_build_object('duplicateWaiting', true));
      perform reel_private.formation_operation_record(
        'invite_respond', p_invitation, p_key);
      perform reel_private.receipt_store(
        p_actor, 'invite_respond', p_invitation, p_key, p_canonical,
        jsonb_build_object('data', jsonb_build_object(
          'acceptanceId', v_existing.id, 'inviteBatchId', v_i.batch_id,
          'invitationId', p_invitation, 'state', 'waiting')));
      return v_result;
    end if;

    insert into reel_private.invite_acceptance(
      batch_id, invitation_id, inviter, accepter, state,
      responded_at, wait_expires_at)
    values (
      v_i.batch_id, p_invitation, v_i.inviter, p_actor, 'waiting',
      v_now, v_now + interval '7 days')
    returning id, revision into v_acceptance_id, v_revision;
    update reel_private.invitation
    set state = 'accepted', acceptance_id = v_acceptance_id,
        responded_at = v_now, responded_token_digest = v_token.digest,
        revision = revision + 1
    where id = p_invitation;
    update reel_private.invite_batch set revision = revision + 1
    where id = v_i.batch_id;
    perform reel_private.formation_revoke_invitation_inbox(p_invitation);
    perform reel_private.formation_notify(
      v_i.inviter, 'formation.invitation.accepted', v_acceptance_id,
      v_revision, 'invitation_batch', v_i.batch_id);
    v_result := jsonb_build_object('data',
      reel_private.formation_acceptance_projection(v_acceptance_id, p_actor));
    if reel_private.formation_limit_warning(p_actor) is not null then
      v_result := jsonb_set(v_result, '{data,limitWarning}',
        reel_private.formation_limit_warning(p_actor));
    end if;
    perform reel_private.formation_operation_record(
      'invite_respond', p_invitation, p_key);
    perform reel_private.receipt_store(
      p_actor, 'invite_respond', p_invitation, p_key, p_canonical,
      jsonb_build_object('data', jsonb_build_object(
        'acceptanceId', v_acceptance_id, 'inviteBatchId', v_i.batch_id,
        'invitationId', p_invitation, 'state', 'waiting')));
    return v_result;
  end if;

  -- decline: terminal for this invitation generation only.
  perform reel_private.invitation_token_cancel(p_invitation, v_i.inviter);
  insert into reel_private.invite_acceptance(
    batch_id, invitation_id, inviter, accepter, state,
    responded_at, terminal_at, terminal_reason)
  values (
    v_i.batch_id, p_invitation, v_i.inviter, p_actor, 'declined',
    v_now, v_now, 'declined')
  returning id, revision into v_acceptance_id, v_revision;
  update reel_private.invitation
  set state = 'declined', acceptance_id = v_acceptance_id,
      responded_at = v_now, terminal_at = v_now,
      terminal_reason = 'declined',
      responded_token_digest = v_token.digest, revision = revision + 1
  where id = p_invitation;
  update reel_private.invite_batch set revision = revision + 1
  where id = v_i.batch_id;
  perform reel_private.formation_revoke_invitation_inbox(p_invitation);
  perform reel_private.formation_notify(
    v_i.inviter, 'formation.invitation.declined', v_acceptance_id,
    v_revision, 'invitation_batch', v_i.batch_id);
  v_result := jsonb_build_object('data',
    reel_private.formation_acceptance_projection(v_acceptance_id, p_actor));
  perform reel_private.formation_operation_record(
    'invite_respond', p_invitation, p_key);
  perform reel_private.receipt_store(
    p_actor, 'invite_respond', p_invitation, p_key, p_canonical,
    jsonb_build_object('data', jsonb_build_object(
      'acceptanceId', v_acceptance_id, 'inviteBatchId', v_i.batch_id,
      'invitationId', p_invitation, 'state', 'declined')));
  return v_result;
end $$;

create or replace function public.invite_respond(
  p_invite_token text, p_action text, p_idempotency_key uuid
) returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_actor uuid;
declare v_digest bytea;
declare v_invitation uuid;
declare v_inviter uuid;
declare v_rate jsonb;
begin
  if p_idempotency_key is null
     or p_action is null or p_action not in ('accept', 'decline', 'withdraw') then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  v_digest := reel_private.invitation_digest(p_invite_token);
  if v_digest is not null then
    select i.id, i.inviter into v_invitation, v_inviter
    from reel_private.invitation i
    left join reel_private.invitation_token t on t.invitation_id = i.id
    where t.digest = v_digest or i.responded_token_digest = v_digest
    limit 1;
  end if;
  if v_invitation is null then
    perform reel_private.formation_lock_guards(array[v_actor], true);
    perform reel_private.formation_require_formation(v_actor);
    v_rate := reel_private.formation_rate_consume(
      'invite_respond_actor',
      reel_private.formation_rate_subject('actor:' || v_actor::text));
    if not (v_rate->>'allowed')::boolean then
      return reel_private.formation_error_envelope(
        'RATE_LIMITED', 429, (v_rate->>'retryAfterSeconds')::integer);
    end if;
    v_rate := reel_private.formation_rate_consume(
      'invite_respond_global', reel_private.formation_rate_subject('global'));
    if not (v_rate->>'allowed')::boolean then
      return reel_private.formation_error_envelope(
        'RATE_LIMITED', 429, (v_rate->>'retryAfterSeconds')::integer);
    end if;
    return reel_private.formation_error_envelope('INVITE_INVALID', 404);
  end if;
  perform reel_private.formation_advisory_inviter(v_inviter);
  perform reel_private.formation_lock_guards(array[v_actor, v_inviter], true);
  perform reel_private.formation_require_formation(v_actor);
  return reel_private.formation_respond_internal(
    v_actor, v_invitation, p_action, p_idempotency_key,
    jsonb_build_array(p_action, encode(v_digest, 'hex'))::text,
    v_digest, false, p_invite_token);
end $$;

create or replace function public.invite_respond_member(
  p_invitation_id uuid, p_action text, p_idempotency_key uuid
) returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_actor uuid;
declare v_inviter uuid;
declare v_target uuid;
declare v_rate jsonb;
begin
  if p_invitation_id is null or p_idempotency_key is null
     or p_action is null or p_action not in ('accept', 'decline') then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  select inviter, target_account into v_inviter, v_target
  from reel_private.invitation where id = p_invitation_id and channel = 'member_push';
  if not found or v_target is distinct from v_actor then
    perform reel_private.formation_lock_guards(array[v_actor], true);
    perform reel_private.formation_require_formation(v_actor);
  v_rate := reel_private.formation_rate_consume(
    'invite_respond_actor',
    reel_private.formation_rate_subject('actor:' || v_actor::text));
  if not (v_rate->>'allowed')::boolean then
    return reel_private.formation_error_envelope(
      'RATE_LIMITED', 429, (v_rate->>'retryAfterSeconds')::integer);
  end if;
  v_rate := reel_private.formation_rate_consume(
    'invite_respond_global', reel_private.formation_rate_subject('global'));
  if not (v_rate->>'allowed')::boolean then
    return reel_private.formation_error_envelope(
      'RATE_LIMITED', 429, (v_rate->>'retryAfterSeconds')::integer);
  end if;
    return reel_private.formation_error_envelope('INVITE_INVALID', 404);
  end if;
  perform reel_private.formation_advisory_inviter(v_inviter);
  perform reel_private.formation_lock_guards(array[v_actor, v_inviter], true);
  perform reel_private.formation_require_formation(v_actor);
  return reel_private.formation_respond_internal(
    v_actor, p_invitation_id, p_action, p_idempotency_key,
    jsonb_build_array(p_action, 'member')::text, null, true);
end $$;

create or replace function public.invite_manage(
  p_action text, p_invite_batch_id uuid, p_invitation_id uuid,
  p_expected_revision bigint, p_idempotency_key uuid,
  p_secret_key text default null
) returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_actor uuid;
declare v_accounts uuid[];
declare v_batch reel_private.invite_batch%rowtype;
declare v_i reel_private.invitation%rowtype;
declare v_canonical text;
declare v_replay jsonb;
declare v_rate jsonb;
declare v_now timestamptz;
declare v_target uuid;
declare v_result jsonb;
declare v_link_url text;
declare v_secret jsonb;
declare v_phone text;
declare v_new_token text;
declare v_attempt bigint;
declare v_dispatch boolean;
declare v_event uuid;
declare v_recipient_ref uuid;
begin
  if p_idempotency_key is null or p_invite_batch_id is null
     or p_action is null or p_action not in (
       'cancel_invitation', 'cancel_batch', 'close_unselected',
       'resend', 'reissue')
     or (p_action in ('cancel_invitation', 'resend', 'reissue')
         and p_invitation_id is null) then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  select * into v_batch from reel_private.invite_batch
  where id = p_invite_batch_id;
  if not found or v_batch.inviter <> v_actor then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  if p_invitation_id is not null and not exists (
    select 1 from reel_private.invitation
    where id = p_invitation_id and batch_id = p_invite_batch_id
  ) then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  perform reel_private.formation_advisory_inviter(v_actor);
  select array_agg(distinct x) into v_accounts from (
    select v_actor as x
    union select target_account from reel_private.invitation
      where batch_id = p_invite_batch_id and target_account is not null
    union select accepter from reel_private.invite_acceptance
      where batch_id = p_invite_batch_id
  ) s;
  perform reel_private.formation_lock_guards(v_accounts, true);
  perform reel_private.formation_require_formation(v_actor);
  select * into v_batch from reel_private.invite_batch
  where id = p_invite_batch_id for update;
  perform 1 from reel_private.invitation
  where batch_id = p_invite_batch_id
    and (p_action in ('cancel_batch', 'close_unselected')
         or id = p_invitation_id)
  order by id for update;
  perform 1 from reel_private.invite_acceptance
  where batch_id = p_invite_batch_id
    and (p_action in ('cancel_batch', 'close_unselected')
         or invitation_id = p_invitation_id)
  order by id for update;
  perform 1 from reel_private.invitation_token t
  join reel_private.invitation i on i.id = t.invitation_id
  where i.batch_id = p_invite_batch_id
    and (p_action in ('cancel_batch', 'close_unselected')
         or i.id = p_invitation_id)
  order by t.invitation_id for update of t;
  if p_invitation_id is not null then
    select * into v_i from reel_private.invitation where id = p_invitation_id;
  end if;

  v_target := coalesce(p_invitation_id, p_invite_batch_id);
  v_canonical := jsonb_build_array(
    p_action, p_invite_batch_id, p_invitation_id, p_expected_revision)::text;
  v_replay := reel_private.receipt_lookup(
    v_actor, 'invite_manage', v_target, p_idempotency_key, v_canonical);
  if v_replay is not null then
    return jsonb_build_object('data', jsonb_build_object(
      'batches', jsonb_build_array(
        reel_private.formation_batch_projection(p_invite_batch_id, true)),
      'invitation', case when p_invitation_id is null then null
        else reel_private.formation_invitation_projection(p_invitation_id) end,
      'linkUrl', null, 'linkAvailable', false));
  end if;
  v_rate := reel_private.formation_rate_consume(
    'invite_manage_actor',
    reel_private.formation_rate_subject('actor:' || v_actor::text));
  if not (v_rate->>'allowed')::boolean then
    return reel_private.formation_error_envelope(
      'RATE_LIMITED', 429, (v_rate->>'retryAfterSeconds')::integer);
  end if;
  if p_expected_revision is not null and (
    (p_invitation_id is not null and v_i.revision <> p_expected_revision)
    or (p_invitation_id is null and v_batch.revision <> p_expected_revision)
  ) then
    raise sqlstate 'PT409' using message = 'VERSION_CONFLICT';
  end if;
  v_now := clock_timestamp();

  if p_action = 'cancel_invitation' then
    if v_i.state = 'open' and v_i.expires_at <= v_now then
      perform reel_private.formation_expire_invitation(p_invitation_id);
    elsif v_i.state = 'open' then
      if v_batch.state <> 'open' then
        raise sqlstate 'PT409' using message = 'INVALID_STATE';
      end if;
      perform reel_private.invitation_token_cancel(p_invitation_id, v_actor);
      update reel_private.invitation
      set state = 'cancelled', terminal_at = v_now,
          terminal_reason = 'cancelled', revision = revision + 1
      where id = p_invitation_id;
      update reel_private.invite_batch set revision = revision + 1
      where id = p_invite_batch_id;
      perform reel_private.formation_revoke_invitation_inbox(p_invitation_id);
    elsif v_i.state = 'accepted' then
      raise sqlstate 'PT409' using message = 'INVALID_STATE';
    end if;
  elsif p_action in ('cancel_batch', 'close_unselected') then
    perform reel_private.formation_close_batch_internal(
      p_invite_batch_id,
      case when p_action = 'cancel_batch' then 'cancelled' else 'closed' end,
      case when p_action = 'cancel_batch' then 'cancelled' else 'manual_close' end);
  elsif p_action in ('resend', 'reissue') then
    if v_i.state = 'open' and v_i.expires_at <= v_now then
      perform reel_private.formation_expire_invitation(p_invitation_id);
    elsif v_i.state <> 'open' or v_batch.state <> 'open' then
      raise sqlstate 'PT409' using message = 'INVALID_STATE';
    else
      if p_action = 'resend' and v_i.resend_available_at > v_now then
        return reel_private.formation_error_envelope(
          'INVITE_RESEND_TOO_SOON', 429,
          ceil(extract(epoch from (v_i.resend_available_at - v_now)))::integer);
      end if;
      v_dispatch := not (
        (v_i.target_account is not null
          and (reel_private.formation_pair_blocked(v_actor, v_i.target_account)
            or reel_private.formation_same_active_team(
              v_actor, v_i.target_account)))
        or (v_i.channel = 'member_push'
            and not reel_private.formation_allowed(v_i.target_account))
        or exists (
          select 1 from reel_private.user_account a
          where a.id = v_i.target_account
            and a.account_state in ('underage', 'deletion_pending')));
      if p_action = 'reissue' then
        perform reel_private.formation_require_secret_key(p_secret_key);
        if v_i.channel in ('sms', 'link_share') then
          v_secret := reel_private.invitation_secret_get(
            p_invitation_id, v_actor, p_secret_key);
          if v_i.channel = 'sms' and v_secret is null then
            raise sqlstate 'PT409' using message = 'INVALID_STATE';
          end if;
          v_phone := v_secret->>'phone';
        end if;
        v_new_token := reel_private.invitation_token_reissue(
          p_invitation_id, v_actor);
        if v_new_token is null then
          raise sqlstate 'PT409' using message = 'INVALID_STATE';
        end if;
        if v_i.channel in ('sms', 'link_share')
           and not reel_private.invitation_secret_put(
             p_invitation_id, v_actor, v_new_token,
             case when v_i.channel = 'sms' then v_phone else null end,
             p_secret_key) then
          raise sqlstate 'PT503' using message = 'PROVIDER_UNAVAILABLE';
        end if;
        if v_i.kind = 'link' then
          v_link_url := reel_private.formation_link_url(v_new_token);
        end if;
      elsif v_i.channel in ('sms', 'link_share') and not exists (
        select 1 from reel_private.invitation_delivery_secret s
        join reel_private.invitation_token t
          on t.invitation_id = s.invitation_id and t.generation = s.generation
        where s.invitation_id = p_invitation_id
      ) then
        raise sqlstate 'PT409' using message = 'INVALID_STATE';
      end if;
      v_attempt := v_i.dispatch_attempt + 1;
      if v_dispatch then
        v_recipient_ref := case
          when v_i.channel = 'member_push' then v_i.target_account
          when v_i.channel = 'sms' then v_i.target_ref
          else p_invitation_id end;
        v_event := reel_private.formation_delivery_enqueue_attempt(
          p_invitation_id, v_actor, v_i.channel, v_recipient_ref, v_attempt);
        if v_event is null then
          raise sqlstate 'PT409' using message = 'INVALID_STATE';
        end if;
        if v_i.channel = 'member_push' then
          perform reel_private.formation_revoke_invitation_inbox(p_invitation_id);
          if not reel_private.inbox_project(
            v_event, v_i.target_account, 'invitation', p_invitation_id) then
            raise sqlstate 'PT409' using message = 'INVALID_STATE';
          end if;
        end if;
      end if;
      update reel_private.invitation
      set dispatch_attempt = v_attempt, last_dispatch_at = v_now,
          resend_available_at = v_now + interval '3 minutes',
          revision = revision + 1
      where id = p_invitation_id;
      update reel_private.invite_batch set revision = revision + 1
      where id = p_invite_batch_id;
    end if;
  end if;

  v_result := jsonb_build_object(
    'batches', jsonb_build_array(
      reel_private.formation_batch_projection(p_invite_batch_id, true)),
    'invitation', case when p_invitation_id is null then null
      else reel_private.formation_invitation_projection(p_invitation_id) end,
    'linkUrl', v_link_url,
    'linkAvailable', v_link_url is not null);
  perform reel_private.formation_operation_record(
    'invite_manage', v_target, p_idempotency_key);
  perform reel_private.receipt_store(
    v_actor, 'invite_manage', v_target, p_idempotency_key, v_canonical,
    jsonb_build_object('data', jsonb_build_object(
      'inviteBatchId', p_invite_batch_id,
      'invitationId', p_invitation_id, 'action', p_action)));
  return jsonb_build_object('data', v_result);
end $$;

create or replace function public.invite_preview(p_invite_token text)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_rate jsonb;
declare v_digest bytea;
declare v_i reel_private.invitation%rowtype;
declare v_batch_state text;
declare v_summary jsonb;
declare v_viewer uuid;
begin
  v_rate := reel_private.formation_rate_consume(
    'invite_preview_global', reel_private.formation_rate_subject('global'));
  if not (v_rate->>'allowed')::boolean then
    return reel_private.formation_error_envelope(
      'RATE_LIMITED', 429, (v_rate->>'retryAfterSeconds')::integer);
  end if;
  v_digest := reel_private.invitation_digest(p_invite_token);
  if v_digest is null then
    return reel_private.formation_error_envelope('INVITE_INVALID', 404);
  end if;
  select i.* into v_i
  from reel_private.invitation_token t
  join reel_private.invitation i on i.id = t.invitation_id
  where t.digest = v_digest;
  if not found or v_i.state not in ('open', 'expired') then
    return reel_private.formation_error_envelope('INVITE_INVALID', 404);
  end if;
  select state into v_batch_state from reel_private.invite_batch
  where id = v_i.batch_id;
  -- An anonymous bearer has no actor identity. For known phone targets and
  -- authenticated viewers, enforce the existing pair boundary before disclosure.
  select account_id into v_viewer from reel_private.auth_identity
    where auth_user_id = auth.uid();
  if reel_private.formation_pair_blocked(v_i.inviter, v_i.target_account)
     or reel_private.formation_same_active_team(v_i.inviter, v_i.target_account)
     or reel_private.formation_same_active_team(v_i.inviter, v_viewer) then
    return reel_private.formation_error_envelope('INVITE_INVALID', 404);
  end if;
  v_summary := reel_private.formation_profile_summary(v_viewer, v_i.inviter, 'preview');
  if v_batch_state <> 'open' or v_summary is null then
    return reel_private.formation_error_envelope('INVITE_INVALID', 404);
  end if;
  return jsonb_build_object('data', jsonb_build_object(
    'inviterNickname', v_summary->>'nickname',
    'state', case when v_i.state = 'expired'
                    or v_i.expires_at <= clock_timestamp()
                  then 'expired' else 'valid' end,
    'isTeamFormationInvite', true,
    'expiresAt', v_i.expires_at));
end $$;

-- Preserve uniform dispatch metadata, but never resurrect a terminal invitation
-- in a same-key phone-send replay.
create or replace function reel_private.formation_phone_invitation_projection(
  p_invitation uuid
) returns jsonb language plpgsql stable set search_path = '' as $$
declare v_result jsonb := reel_private.formation_invitation_projection(p_invitation);
begin
  if v_result is null then return null; end if;
  return v_result || jsonb_build_object(
    'dispatchState', 'queued',
    'dispatchAttempt', 1);
end $$;
