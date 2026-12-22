-- R2-D independent-review hardening (forward-only; .001~.013
-- unmodified). Fixes the suppressed-invitation dispatch-state oracle
-- found in review of PR #96:
--
-- * The suppressed marker moves from the mutable terminal_reason to a
--   dedicated suppressed_at column, so cancel/expire/batch-close no
--   longer erase it and flip dispatchState sent -> queued.
-- * formation_dispatch_state mimics normal worker latency: a
--   suppressed invitation reads 'queued' for a short window after
--   each (mimicked) dispatch attempt and 'sent' afterwards, so the
--   send/resend/reissue responses and immediate batch projections are
--   indistinguishable from a normal invitation whose worker has not
--   committed yet. A residual timing difference remains if the real
--   worker commits materially faster or slower than the window.
-- * The block cascade no longer terminates suppressed invitations:
--   they are already dead and stored-open for surface uniformity, and
--   a duplicate-block heal changing their state would reveal the
--   block to the inviter.
-- * safety_block replay and safety_unblock heal a block row that
--   never cascaded (direct SQL/fixture boundary) before returning or
--   deleting it, so unblock cannot resurrect a live Team/wait/
--   invitation. After a normal cascade both are no-ops.
-- * safety_terminate_pair re-captures its clock after domain locks so
--   expiry decisions use linearized time.
--
-- No policy change: SAFETY-01..03 contracts, lock order and cascade
-- transitions are otherwise the .013 behavior.

alter table reel_private.invitation
  add column suppressed_at timestamptz;
update reel_private.invitation
set suppressed_at = coalesce(last_dispatch_at, created_at),
    terminal_reason = case when state = 'open' then null
                           else terminal_reason end
where terminal_reason = 'suppressed';

create or replace function reel_private.safety_terminate_pair(p_actor uuid, p_target uuid)
returns jsonb language plpgsql volatile set search_path = '' as $$
declare v_now timestamptz := clock_timestamp();
declare v_a reel_private.invite_acceptance%rowtype;
declare v_i reel_private.invitation%rowtype;
declare v_team uuid;
declare v_revision bigint;
declare v_waits bigint := 0;
declare v_invitations bigint := 0;
declare v_teams bigint := 0;
begin
  if p_actor is null or p_target is null or p_actor = p_target then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  -- Domain locks in canonical order: batch -> invitation -> acceptance
  -- -> token -> team, each set in deterministic id order.
  perform 1 from reel_private.invite_batch b
  where b.id in (
      select v.batch_id from reel_private.invitation v
      where (v.inviter = p_actor and v.target_account = p_target)
         or (v.inviter = p_target and v.target_account = p_actor)
         or v.acceptance_id in (
           select a.id from reel_private.invite_acceptance a
           where (a.inviter = p_actor and a.accepter = p_target)
              or (a.inviter = p_target and a.accepter = p_actor))
         or v.id in (
           select a.invitation_id from reel_private.invite_acceptance a
           where (a.inviter = p_actor and a.accepter = p_target)
              or (a.inviter = p_target and a.accepter = p_actor)))
    or b.id in (
      select a.batch_id from reel_private.invite_acceptance a
      where (a.inviter = p_actor and a.accepter = p_target)
         or (a.inviter = p_target and a.accepter = p_actor))
  order by b.id for update;
  perform 1 from reel_private.invitation v
  where (v.inviter = p_actor and v.target_account = p_target)
     or (v.inviter = p_target and v.target_account = p_actor)
     or v.acceptance_id in (
       select a.id from reel_private.invite_acceptance a
       where (a.inviter = p_actor and a.accepter = p_target)
          or (a.inviter = p_target and a.accepter = p_actor))
     or v.id in (
       select a.invitation_id from reel_private.invite_acceptance a
       where (a.inviter = p_actor and a.accepter = p_target)
          or (a.inviter = p_target and a.accepter = p_actor))
  order by v.id for update;
  perform 1 from reel_private.invite_acceptance a
  where (a.inviter = p_actor and a.accepter = p_target)
     or (a.inviter = p_target and a.accepter = p_actor)
  order by a.id for update;
  perform 1 from reel_private.invitation_token t
  where t.invitation_id in (
    select v.id from reel_private.invitation v
    where (v.inviter = p_actor and v.target_account = p_target)
       or (v.inviter = p_target and v.target_account = p_actor)
       or v.acceptance_id in (
         select a.id from reel_private.invite_acceptance a
         where (a.inviter = p_actor and a.accepter = p_target)
            or (a.inviter = p_target and a.accepter = p_actor))
       or v.id in (
         select a.invitation_id from reel_private.invite_acceptance a
         where (a.inviter = p_actor and a.accepter = p_target)
            or (a.inviter = p_target and a.accepter = p_actor)))
  order by t.invitation_id for update;
  perform 1 from reel_private.team t
  where t.account_low = least(p_actor, p_target)
    and t.account_high = greatest(p_actor, p_target)
  order by t.id for update;
  -- Expiry decisions use the linearized time after lock waits, not
  -- the pre-lock capture.
  v_now := clock_timestamp();

  -- Selection waits end as the same uniform not_selected transition a
  -- batch close produces; the terminal reason never names the block.
  for v_a in
    select * from reel_private.invite_acceptance a
    where ((a.inviter = p_actor and a.accepter = p_target)
        or (a.inviter = p_target and a.accepter = p_actor))
      and a.state = 'waiting'
    order by a.id
  loop
    if v_a.wait_expires_at <= v_now then
      perform reel_private.formation_expire_acceptance(v_a.id);
    else
      update reel_private.invite_acceptance
      set state = 'not_selected', terminal_at = v_now,
          terminal_reason = 'not_selected', revision = revision + 1
      where id = v_a.id returning revision into v_revision;
      perform reel_private.formation_propagate_acceptance_terminal(
        v_a.id, 'not_selected', 'not_selected', v_now);
      if v_a.accepter <> p_actor then
        perform reel_private.formation_notify(
          v_a.accepter, 'formation.invitation.not_selected', v_a.id,
          v_revision, 'invitation_batch', v_a.batch_id);
      end if;
    end if;
    v_waits := v_waits + 1;
  end loop;

  -- Open pair invitations end as the same uniform cancelled transition
  -- an individual cancel produces: token digest cleared, encrypted
  -- delivery secret deleted, inbox projection revoked, no new notice.
  -- Link invitations have no known recipient and are preserved for other
  -- recipients; the blocked pair simply cannot respond to them.
  -- Suppressed invitations are already dead (cancelled token, no
  -- secret/intent) and must stay stored-open with a uniform inviter
  -- surface; terminating one here (e.g. duplicate-block heal) would
  -- reveal the block through the state change.
  for v_i in
    select * from reel_private.invitation v
    where ((v.inviter = p_actor and v.target_account = p_target)
        or (v.inviter = p_target and v.target_account = p_actor))
      and v.state = 'open'
      and v.suppressed_at is null
    order by v.id
  loop
    if v_i.expires_at <= v_now then
      perform reel_private.formation_expire_invitation(v_i.id);
    else
      perform reel_private.invitation_token_cancel(v_i.id, v_i.inviter);
      delete from reel_private.invitation_delivery_secret
      where invitation_id = v_i.id;
      update reel_private.invitation
      set state = 'cancelled', terminal_at = v_now,
          terminal_reason = 'cancelled', revision = revision + 1
      where id = v_i.id;
      update reel_private.invite_batch set revision = revision + 1
      where id = v_i.batch_id;
      perform reel_private.formation_revoke_invitation_inbox(v_i.id);
    end if;
    v_invitations := v_invitations + 1;
  end loop;

  -- The pair's active Team dissolves through the shared primitive:
  -- registry deletion (both slots returned), prior team-destination
  -- inbox revocation and exactly one uniform disbanded notice to the
  -- partner, inseparable from this transaction.
  select t.id into v_team from reel_private.team t
  where t.account_low = least(p_actor, p_target)
    and t.account_high = greatest(p_actor, p_target)
    and t.state = 'active';
  if v_team is not null then
    perform reel_private.formation_team_dissolve_internal(
      v_team, p_actor, 'block_cascade');
    v_teams := 1;
  end if;

  perform reel_private.safety_revoke_relation_inbox(p_actor, p_target);
  return jsonb_build_object(
    'waitsTerminated', v_waits,
    'invitationsTerminated', v_invitations,
    'teamsDissolved', v_teams);
end $$;

create or replace function public.safety_block(
  p_target_user_ref uuid, p_idempotency_key uuid
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_replay jsonb;
declare v_rate jsonb;
declare v_result jsonb;
begin
  if p_target_user_ref is null or p_idempotency_key is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  if p_target_user_ref = v_actor then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  perform reel_private.safety_pair_advisories(v_actor, p_target_user_ref);
  perform reel_private.formation_lock_guards(
    array[v_actor, p_target_user_ref], true);
  perform reel_private.formation_require_formation(v_actor);
  if not exists (
    select 1 from reel_private.user_account where id = p_target_user_ref
  ) then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  v_replay := reel_private.receipt_lookup(
    v_actor, 'safety_block', p_target_user_ref, p_idempotency_key, '[]');
  if v_replay is not null then
    -- A replay must not resurrect a relation that a block row which
    -- never cascaded (direct SQL/fixture boundary) left live.
    if exists (
      select 1 from reel_private.formation_block
      where blocker = v_actor and blocked = p_target_user_ref
    ) then
      perform reel_private.safety_terminate_pair(
        v_actor, p_target_user_ref);
    end if;
    return jsonb_build_object('data', jsonb_build_object(
      'block', reel_private.safety_block_projection(
        v_actor, p_target_user_ref)));
  end if;
  -- An already-existing directional block consumes no rate budget:
  -- the duplicate/heal cascade must never be rate-limited away.
  if not exists (
    select 1 from reel_private.formation_block
    where blocker = v_actor and blocked = p_target_user_ref
  ) then
    v_rate := reel_private.formation_rate_consume(
      'safety_block_actor',
      reel_private.formation_rate_subject('actor:' || v_actor::text));
    if not (v_rate->>'allowed')::boolean then
      return reel_private.formation_error_envelope(
        'RATE_LIMITED', 429, (v_rate->>'retryAfterSeconds')::integer);
    end if;
  end if;
  insert into reel_private.formation_block(blocker, blocked)
  values (v_actor, p_target_user_ref)
  on conflict (blocker, blocked) do nothing;
  perform reel_private.safety_terminate_pair(v_actor, p_target_user_ref);
  v_result := jsonb_build_object('data', jsonb_build_object(
    'block', reel_private.safety_block_projection(
      v_actor, p_target_user_ref)));
  perform reel_private.formation_operation_record(
    'safety_block', p_target_user_ref, p_idempotency_key);
  perform reel_private.receipt_store(
    v_actor, 'safety_block', p_target_user_ref, p_idempotency_key, '[]',
    v_result);
  return v_result;
end $$;

create or replace function public.safety_unblock(
  p_target_user_ref uuid, p_idempotency_key uuid
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_replay jsonb;
declare v_rate jsonb;
declare v_result jsonb;
begin
  if p_target_user_ref is null or p_idempotency_key is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  if p_target_user_ref = v_actor then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  perform reel_private.safety_pair_advisories(v_actor, p_target_user_ref);
  perform reel_private.formation_lock_guards(
    array[v_actor, p_target_user_ref], true);
  perform reel_private.formation_require_formation(v_actor);
  if not exists (
    select 1 from reel_private.user_account where id = p_target_user_ref
  ) then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  v_replay := reel_private.receipt_lookup(
    v_actor, 'safety_unblock', p_target_user_ref, p_idempotency_key, '[]');
  if v_replay is not null then
    return jsonb_build_object('data', jsonb_build_object(
      'block', reel_private.safety_block_projection(
        v_actor, p_target_user_ref)));
  end if;
  if exists (
    select 1 from reel_private.formation_block
    where blocker = v_actor and blocked = p_target_user_ref
  ) then
    v_rate := reel_private.formation_rate_consume(
      'safety_block_actor',
      reel_private.formation_rate_subject('actor:' || v_actor::text));
    if not (v_rate->>'allowed')::boolean then
      return reel_private.formation_error_envelope(
        'RATE_LIMITED', 429, (v_rate->>'retryAfterSeconds')::integer);
    end if;
  end if;
  -- Heal before removal: a block row that never cascaded (direct
  -- SQL/fixture boundary) must not resurrect its live Team, waits or
  -- invitations when the directional row is deleted. After a normal
  -- block cascade this is a no-op.
  if exists (
    select 1 from reel_private.formation_block
    where blocker = v_actor and blocked = p_target_user_ref
  ) then
    perform reel_private.safety_terminate_pair(
      v_actor, p_target_user_ref);
  end if;
  delete from reel_private.formation_block
  where blocker = v_actor and blocked = p_target_user_ref;
  v_result := jsonb_build_object('data', jsonb_build_object(
    'block', reel_private.safety_block_projection(
      v_actor, p_target_user_ref)));
  perform reel_private.formation_operation_record(
    'safety_unblock', p_target_user_ref, p_idempotency_key);
  perform reel_private.receipt_store(
    v_actor, 'safety_unblock', p_target_user_ref, p_idempotency_key, '[]',
    v_result);
  return v_result;
end $$;

create or replace function reel_private.formation_create_invitation_internal(
  p_batch uuid, p_inviter uuid, p_kind text, p_channel text,
  p_target_account uuid, p_phone_digest bytea, p_target_ref uuid,
  p_phone text, p_secret_key text, p_dispatch boolean
) returns jsonb language plpgsql volatile set search_path = '' as $$
declare v_id uuid := gen_random_uuid();
declare v_token text;
declare v_expires timestamptz;
declare v_now timestamptz := clock_timestamp();
declare v_event uuid;
declare v_recipient_ref uuid;
declare v_suppressed boolean;
begin
  v_token := reel_private.invitation_token_issue(v_id, p_inviter);
  if v_token is null then
    raise sqlstate 'PT409' using message = 'INVALID_STATE';
  end if;
  select expires_at into v_expires from reel_private.invitation_token
  where invitation_id = v_id;
  insert into reel_private.invitation(
    id, batch_id, inviter, kind, channel, target_account,
    target_phone_digest, target_ref, dispatch_attempt,
    last_dispatch_at, resend_available_at, expires_at)
  values (
    v_id, p_batch, p_inviter, p_kind, p_channel, p_target_account,
    p_phone_digest, p_target_ref, 1,
    v_now, v_now + interval '3 minutes', v_expires);
  if p_channel in ('sms', 'link_share') then
    if not reel_private.invitation_secret_put(
      v_id, p_inviter, v_token,
      case when p_channel = 'sms' then p_phone else null end,
      p_secret_key) then
      raise sqlstate 'PT503' using message = 'PROVIDER_UNAVAILABLE';
    end if;
  end if;
  v_suppressed := p_target_account is not null
    and reel_private.formation_pair_blocked(p_inviter, p_target_account);
  if v_suppressed then
    perform reel_private.invitation_token_cancel(v_id, p_inviter);
    delete from reel_private.invitation_delivery_secret
    where invitation_id = v_id;
    update reel_private.invitation
    set suppressed_at = v_now
    where id = v_id;
  elsif p_dispatch then
    v_recipient_ref := case
      when p_channel = 'member_push' then p_target_account
      when p_channel = 'sms' then p_target_ref
      else v_id end;
    v_event := reel_private.formation_delivery_enqueue_attempt(
      v_id, p_inviter, p_channel, v_recipient_ref, 1);
    if v_event is null then
      raise sqlstate 'PT409' using message = 'INVALID_STATE';
    end if;
    if p_channel = 'member_push'
       and not reel_private.inbox_project(
         v_event, p_target_account, 'invitation', v_id) then
      raise sqlstate 'PT409' using message = 'INVALID_STATE';
    end if;
  end if;
  return jsonb_build_object(
    'invitationId', v_id, 'token', v_token, 'expiresAt', v_expires);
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
      if v_i.suppressed_at is not null then
        -- Uniform resend/reissue for a suppressed (blocked-target)
        -- invitation: mimic attempt/revision progression only. No
        -- token, secret, delivery intent or inbox row is created,
        -- even after unblock, so it can never revive.
        v_dispatch := false;
      else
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

-- Dispatch-state masking for suppressed invitations with normal
-- worker-latency mimicry (see header). The marker column survives
-- termination transitions, so a suppressed invitation cancelled,
-- expired or closed after the window keeps reading 'sent' exactly
-- like a normal invitation terminated after worker commit.
create or replace function reel_private.formation_dispatch_state(
  p_invitation uuid
) returns text language plpgsql stable set search_path = '' as $$
declare v_outcome text;
declare v_deadletter timestamptz;
declare v_suppressed timestamptz;
declare v_last_dispatch timestamptz;
begin
  select suppressed_at, last_dispatch_at
    into v_suppressed, v_last_dispatch
  from reel_private.invitation where id = p_invitation;
  if v_suppressed is not null then
    return case
      when clock_timestamp() >=
        coalesce(v_last_dispatch, v_suppressed) + interval '5 seconds'
      then 'sent' else 'queued' end;
  end if;
  select o.outcome, o.deadletter_at into v_outcome, v_deadletter
  from reel_private.invitation_delivery_intent d
  join reel_private.outbox o on o.id = d.event_id
  where d.invitation_id = p_invitation
  order by d.attempt desc
  limit 1;
  if not found then return 'queued'; end if;
  if v_outcome = 'accepted' then return 'sent'; end if;
  if v_outcome in ('rejected', 'unauthorized') or v_deadletter is not null then
    return 'failed';
  end if;
  return 'queued';
end $$;

revoke all on all tables in schema reel_private
  from public, anon, authenticated, service_role;
revoke execute on all functions in schema reel_private
  from public, anon, authenticated, service_role;
revoke execute on function
  public.safety_block(uuid, uuid),
  public.safety_unblock(uuid, uuid),
  public.invite_manage(text, uuid, uuid, bigint, uuid, text)
  from public, anon, authenticated, service_role;
grant execute on function
  public.safety_block(uuid, uuid),
  public.safety_unblock(uuid, uuid),
  public.invite_manage(text, uuid, uuid, bigint, uuid, text)
  to authenticated;
