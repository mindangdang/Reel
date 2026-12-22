-- R2-D formation safety backend (SAFETY-01 report, SAFETY-02 block/unblock,
-- SAFETY-03 block/report list). Gate 2a isolated local implementation only.
--
-- Confirmed policy (R2 Q5-B): a directional block is enforced in both
-- directions for Formation access; blocking terminates the pair's open
-- invitations and selection waits and dissolves the pair's active two-person
-- Team in the same transaction; unblocking never restores terminated
-- invitations, waits, Teams or condition approvals; a report alone never
-- blocks, dissolves or sanctions. Existing Group/Appointment/Friendship/
-- Credit Ledger lifecycles are not cascaded here (R5/R6 decisions), no real
-- SMS/APNs/provider is integrated (R8), and SAFETY-04 contact-hash sync is
-- out of scope.
--
-- Lock contract (canonical R2-A/B/C order, never reversed):
--   live actor session
--   -> inviter advisory locks for BOTH pair members, sorted by account id
--      (every pair writer takes the inviter advisory of one of the two
--      members, so holding both serializes invite issue/respond/withdraw,
--      choose, leave, profile/condition writes and photo access)
--   -> complete sorted account guard set UPDATE (actor + target)
--   -> actor capability and target existence revalidation
--   -> domain rows (batch -> invitation -> acceptance -> token -> team)
--   -> receipt / operation / outbox / inbox.
-- The affected domain set is computed only after the advisory and guard
-- locks are held, so there is no routing-snapshot lock-set growth and no
-- guard-then-advisory path. READ COMMITTED re-reads after each lock wait
-- give the linearized state.
--
-- REUSE: formation_block + formation_pair_blocked (.007), inviter advisory
-- and sorted guard helpers (.007), formation_require_formation (.007),
-- expire/propagate/notify/revoke-inbox primitives (.007),
-- formation_team_dissolve_internal(team, blocker, 'block_cascade')
-- (.009/.011), receipt/operation/rate/outbox/inbox primitives
-- (.001/.005/.006/.007). EXTEND: dissolve also revokes the selected notice
-- (TEAM-R2B-08); inbox relation becomes event-aware; worker reauthorization
-- revalidates relation notices; a phone invitation issued to a known
-- blocked member is stored suppressed-open with a dead token (uniform
-- surfaces, never revivable); invite_manage resend/reissue mimic
-- progression for suppressed invitations.
-- NEW: safety_report table and the SAFETY-01..03 public RPCs.

-- ---------------------------------------------------------------------
-- SAFETY-01 report storage. Moderation workflow, reason taxonomy and
-- retention are undecided (R-36); this table is the submission/audit
-- boundary only. The statement is private evidence: it is never copied to
-- receipt (keyed fingerprint only), outbox or inbox, and the target is
-- never notified. Server-log redaction is a deployment requirement.
-- ---------------------------------------------------------------------
create table reel_private.safety_report (
  id uuid primary key default gen_random_uuid(),
  reporter uuid not null references reel_private.user_account(id),
  target uuid not null references reel_private.user_account(id),
  reason_code text not null
    check (char_length(reason_code) between 1 and 64
      and reason_code ~ '^[a-z]' and reason_code !~ '[^a-z0-9_]'),
  statement text check (
    statement is null
    or (char_length(statement) between 1 and 2000
        and statement !~ '[\x00-\x08\x0b-\x1f\x7f-\x9f]')),
  context_team_id uuid references reel_private.team(id),
  state text not null default 'submitted'
    check (state in ('submitted', 'under_review', 'resolved', 'rejected')),
  created_at timestamptz not null default clock_timestamp(),
  check (reporter <> target)
);
create index safety_report_reporter_idx
  on reel_private.safety_report(reporter, created_at desc, id desc);
create index safety_report_target_idx
  on reel_private.safety_report(target, created_at desc, id desc);
alter table reel_private.safety_report enable row level security;

-- Local technical rate bounds only (PSD-07 numbers remain undecided);
-- these values must not be promoted as product policy.
insert into reel_private.formation_rate_config(scope, window_seconds, max_attempts)
values
  ('safety_block_actor', 3600, 60),
  ('safety_report_actor', 3600, 30)
on conflict (scope) do nothing;

-- Both pair advisories, deterministic order. Advisory locks are
-- transaction-scoped and re-entrant within the transaction.
create function reel_private.safety_pair_advisories(p_a uuid, p_b uuid)
returns void language plpgsql volatile set search_path = '' as $$
begin
  perform reel_private.formation_advisory_inviter(least(p_a, p_b));
  perform reel_private.formation_advisory_inviter(greatest(p_a, p_b));
end $$;

-- Directional projection for the actor's own relation only. It never
-- reveals a reverse block or the target's account state.
create function reel_private.safety_block_projection(p_actor uuid, p_target uuid)
returns jsonb language plpgsql stable set search_path = '' as $$
declare v_created timestamptz;
begin
  select created_at into v_created from reel_private.formation_block
  where blocker = p_actor and blocked = p_target;
  return jsonb_build_object(
    'targetUserRef', p_target,
    'state', case when v_created is null then 'unblocked' else 'blocked' end,
    'blockedAt', v_created);
end $$;

create function reel_private.safety_report_projection(p_report uuid)
returns jsonb language plpgsql stable set search_path = '' as $$
declare v_r reel_private.safety_report%rowtype;
begin
  select * into v_r from reel_private.safety_report where id = p_report;
  if not found then return null; end if;
  return jsonb_build_object(
    'reportId', v_r.id,
    'state', v_r.state,
    'createdAt', v_r.created_at);
end $$;

-- Revoke relation notices whose authorization basis is the pair's live
-- Formation relation: accepted/selected acceptance notices and member
-- invitation notices. Termination notices (not_selected, declined,
-- withdrawn, team disbanded) carry only an event type and a destination
-- the recipient already knows, and remain listable.
create function reel_private.safety_revoke_relation_inbox(p_a uuid, p_b uuid)
returns void language sql volatile set search_path = '' as $$
  update reel_private.local_inbox i
  set revoked_at = coalesce(i.revoked_at, clock_timestamp())
  where i.revoked_at is null
    and (
      (i.destination_kind = 'invitation' and exists (
        select 1 from reel_private.invitation v
        where v.id = i.destination_id
          and ((v.inviter = p_a and v.target_account = p_b)
            or (v.inviter = p_b and v.target_account = p_a))))
      or exists (
        select 1 from reel_private.outbox o
        join reel_private.invite_acceptance a on a.id = o.aggregate_id
        where o.id = i.event_id
          and o.event_type in (
            'formation.invitation.accepted',
            'formation.invitation.selected')
          and ((a.inviter = p_a and a.accepter = p_b)
            or (a.inviter = p_b and a.accepter = p_a)))
    );
$$;

-- Atomic block cascade. Caller holds both inviter advisories and both
-- account guards UPDATE, has revalidated the actor, and has inserted the
-- directional block row in this transaction. Every transition below is
-- part of that transaction: a failure anywhere rolls the block back too.
-- Other recipients in the same batch and other Teams are preserved;
-- selected acceptances keep their historical evidence; condition
-- profile/version/approval rows are audit-only and never rewritten.
create function reel_private.safety_terminate_pair(p_actor uuid, p_target uuid)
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
  for v_i in
    select * from reel_private.invitation v
    where ((v.inviter = p_actor and v.target_account = p_target)
        or (v.inviter = p_target and v.target_account = p_actor))
      and v.state = 'open'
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

-- SAFETY-02 block. Duplicate block (same or new key) is an idempotent
-- success and re-runs the cascade, which is a no-op once terminated and
-- heals a pre-existing block row that never cascaded.
create function public.safety_block(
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

-- SAFETY-02 unblock. Only the actor's directional relation is removed;
-- a reverse block is preserved and never revealed. Terminated
-- invitations, waits, Teams, tokens and approvals are not restored:
-- re-formation requires a new explicit invite/accept/choose procedure,
-- allowed only once no directional block remains in either direction.
create function public.safety_unblock(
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

-- SAFETY-01 report submission. Independent of block: no automatic
-- block, dissolution or sanction, and no notice to the target. The only
-- context the current domain can authorize is a Team shared by reporter
-- and target; group/message/moment contexts belong to later slices and
-- are rejected rather than silently dropped. Attachment evidence policy
-- is undecided, so no attachment field is accepted.
create function public.safety_report_submit(
  p_target_user_ref uuid, p_reason_code text, p_context jsonb,
  p_statement text, p_idempotency_key uuid
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_team uuid;
declare v_canonical text;
declare v_replay jsonb;
declare v_rate jsonb;
declare v_report uuid;
declare v_result jsonb;
begin
  if p_target_user_ref is null or p_idempotency_key is null
     or p_reason_code is null
     or char_length(p_reason_code) not between 1 and 64
     or p_reason_code !~ '^[a-z]' or p_reason_code ~ '[^a-z0-9_]'
     or (p_statement is not null
         and (char_length(p_statement) not between 1 and 2000
              or p_statement ~ '[\x00-\x08\x0b-\x1f\x7f-\x9f]'))
     or (p_context is not null and (
          jsonb_typeof(p_context) <> 'object'
          or exists (
            select 1 from jsonb_object_keys(p_context) k
            where k <> 'team_id')
          or (p_context ? 'team_id' and (
               jsonb_typeof(p_context->'team_id') <> 'string'
               or (p_context->>'team_id') !~
                 '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$'
                 or char_length(p_context->>'team_id') <> 36)))) then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_team := nullif(p_context->>'team_id', '')::uuid;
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
  if v_team is not null then
    perform 1 from reel_private.team t
    where t.id = v_team
      and t.account_low = least(v_actor, p_target_user_ref)
      and t.account_high = greatest(v_actor, p_target_user_ref)
    for share;
    if not found then
      raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
    end if;
  end if;
  -- The statement itself never enters the receipt canonical (which is
  -- stored as an unsalted hash): only a fingerprint keyed by the
  -- caller-held idempotency UUID, so a leaked receipt cannot be
  -- dictionary-attacked against the statement.
  v_canonical := jsonb_build_array(
    p_reason_code,
    case when p_statement is null then null
      else encode(extensions.digest(
        convert_to(p_statement || p_idempotency_key::text, 'UTF8'),
        'sha256'), 'hex') end,
    v_team)::text;
  v_replay := reel_private.receipt_lookup(
    v_actor, 'safety_report_submit', p_target_user_ref,
    p_idempotency_key, v_canonical);
  if v_replay is not null then
    v_report := (v_replay->'data'->'report'->>'reportId')::uuid;
    if reel_private.safety_report_projection(v_report) is null then
      raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
    end if;
    return jsonb_build_object('data', jsonb_build_object(
      'report', reel_private.safety_report_projection(v_report)));
  end if;
  v_rate := reel_private.formation_rate_consume(
    'safety_report_actor',
    reel_private.formation_rate_subject('actor:' || v_actor::text));
  if not (v_rate->>'allowed')::boolean then
    return reel_private.formation_error_envelope(
      'RATE_LIMITED', 429, (v_rate->>'retryAfterSeconds')::integer);
  end if;
  insert into reel_private.safety_report(
    reporter, target, reason_code, statement, context_team_id)
  values (v_actor, p_target_user_ref, p_reason_code, p_statement, v_team)
  returning id into v_report;
  v_result := jsonb_build_object('data', jsonb_build_object(
    'report', reel_private.safety_report_projection(v_report)));
  perform reel_private.formation_operation_record(
    'safety_report_submit', v_report, p_idempotency_key);
  perform reel_private.receipt_store(
    v_actor, 'safety_report_submit', p_target_user_ref,
    p_idempotency_key, v_canonical, v_result);
  return v_result;
end $$;

-- SAFETY-03 own block list and own report states. The block list shows
-- only the nickname the actor already knows (no photo reference, whose
-- access the block revokes); the report list carries no target, reason
-- or statement fields. Cursor pagination is a later B4 contract item;
-- the local bound is the newest 100 of each.
create function public.safety_blocks_reports()
returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_blocks jsonb;
declare v_reports jsonb;
begin
  v_actor := reel_private.formation_actor_account();
  perform reel_private.formation_lock_guards(array[v_actor], false);
  perform reel_private.formation_require_formation(v_actor);
  select coalesce(jsonb_agg(
      jsonb_build_object(
        'targetUserRef', b.blocked,
        'nickname', p.nickname,
        'blockedAt', b.created_at)
      order by b.created_at desc, b.blocked), '[]'::jsonb)
  into v_blocks
  from (
    select blocked, created_at from reel_private.formation_block
    where blocker = v_actor
    order by created_at desc, blocked
    limit 100
  ) b
  left join reel_private.profile p on p.account_id = b.blocked;
  select coalesce(jsonb_agg(
      jsonb_build_object(
        'reportId', r.id,
        'state', r.state,
        'createdAt', r.created_at)
      order by r.created_at desc, r.id desc), '[]'::jsonb)
  into v_reports
  from (
    select id, state, created_at from reel_private.safety_report
    where reporter = v_actor
    order by created_at desc, id desc
    limit 100
  ) r;
  return jsonb_build_object('data', jsonb_build_object(
    'blocks', v_blocks, 'reports', v_reports));
end $$;

-- TEAM-R2B-08: dissolution (leave or block cascade) also revokes the
-- selected notice, scoped by the source acceptance aggregate so other
-- Teams from the same batch keep their notices. Body is otherwise the
-- .011 primitive unchanged.
create or replace function reel_private.formation_team_dissolve_internal(
  p_team uuid, p_actor uuid, p_reason text
) returns jsonb language plpgsql volatile set search_path = '' as $$
declare v_t reel_private.team%rowtype;
declare v_partner uuid;
declare v_revision bigint;
begin
  if p_team is null or p_actor is null or p_reason is null
     or p_reason not in ('member_leave', 'block_cascade') then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  select * into v_t from reel_private.team where id = p_team for update;
  if not found
     or (p_actor is distinct from v_t.inviter
         and p_actor is distinct from v_t.accepter) then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  v_partner := case when p_actor = v_t.inviter
    then v_t.accepter else v_t.inviter end;
  if v_t.state = 'disbanded' then
    return jsonb_build_object(
      'team', reel_private.team_minimal_projection(p_team),
      'alreadyDisbanded', true,
      'partner', v_partner);
  end if;
  update reel_private.team
  set state = 'disbanded',
      disbanded_at = clock_timestamp(),
      disbanded_by = p_actor,
      disband_reason = p_reason,
      revision = revision + 1
  where id = p_team
  returning revision into v_revision;
  delete from reel_private.formation_active_team_pair
  where team_id = p_team
    and account_low = v_t.account_low
    and account_high = v_t.account_high;
  -- Revoke prior team-destination projections before recording the
  -- dissolution notice itself, which also uses the team destination.
  -- This also revokes R2-C profile/condition notices; the condition
  -- rows themselves are retained for audit and are never restored.
  update reel_private.local_inbox
  set revoked_at = coalesce(revoked_at, clock_timestamp())
  where destination_kind = 'team' and destination_id = p_team
    and revoked_at is null;
  -- The selected notice (invitation_batch destination) is a relation
  -- notice for this Team only; revoke it by aggregate, never by batch.
  update reel_private.local_inbox i
  set revoked_at = coalesce(i.revoked_at, clock_timestamp())
  where i.revoked_at is null
    and i.event_id in (
      select o.id from reel_private.outbox o
      where o.event_type = 'formation.invitation.selected'
        and o.aggregate_id = v_t.source_acceptance_id);
  perform reel_private.formation_notify(
    v_partner, 'formation.team.disbanded', p_team, v_revision,
    'team', p_team);
  return jsonb_build_object(
    'team', reel_private.team_minimal_projection(p_team),
    'alreadyDisbanded', false,
    'partner', v_partner);
end $$;

-- Event-aware inbox relation. Relation notices (accepted, selected,
-- team profile/condition) fail closed once the pair is blocked or the
-- Team is disbanded; termination notices remain listable. This is the
-- read-side backstop behind the cascade's projection revocation.
create function reel_private.formation_inbox_relation(
  p_actor uuid, p_kind text, p_destination uuid, p_event uuid
) returns boolean language plpgsql stable set search_path = '' as $$
declare v_i reel_private.invitation%rowtype;
declare v_batch_state text;
declare v_event_type text;
declare v_aggregate uuid;
declare v_a reel_private.invite_acceptance%rowtype;
declare v_t reel_private.team%rowtype;
begin
  if p_actor is null or p_kind is null or p_destination is null then
    return false;
  end if;
  if p_kind = 'invitation' then
    select * into v_i from reel_private.invitation where id = p_destination;
    if not found or v_i.target_account is distinct from p_actor
       or v_i.state <> 'open' or v_i.expires_at <= clock_timestamp() then
      return false;
    end if;
    select state into v_batch_state from reel_private.invite_batch
    where id = v_i.batch_id;
    return v_batch_state = 'open'
      and reel_private.formation_allowed(v_i.inviter)
      and not reel_private.formation_pair_blocked(v_i.inviter, p_actor);
  end if;
  select o.event_type, o.aggregate_id into v_event_type, v_aggregate
  from reel_private.outbox o
  where o.id = p_event and o.recipient = p_actor;
  if not found then return false; end if;
  if p_kind = 'invitation_batch' then
    select * into v_a from reel_private.invite_acceptance
    where id = v_aggregate and batch_id = p_destination;
    if not found
       or (p_actor is distinct from v_a.inviter
           and p_actor is distinct from v_a.accepter) then
      return false;
    end if;
    if v_event_type in (
        'formation.invitation.accepted',
        'formation.invitation.selected')
       and reel_private.formation_pair_blocked(v_a.inviter, v_a.accepter) then
      return false;
    end if;
    if v_event_type = 'formation.invitation.selected'
       and not exists (
         select 1 from reel_private.team t
         where t.id = v_a.selected_team_id and t.state = 'active') then
      return false;
    end if;
    return true;
  elsif p_kind = 'team' then
    select * into v_t from reel_private.team where id = p_destination;
    if not found
       or (p_actor is distinct from v_t.inviter
           and p_actor is distinct from v_t.accepter) then
      return false;
    end if;
    if v_event_type = 'formation.team.disbanded' then
      return true;
    end if;
    return v_t.state = 'active'
      and not reel_private.formation_pair_blocked(v_t.inviter, v_t.accepter);
  end if;
  return false;
end $$;

-- The event-less form cannot distinguish relation from termination
-- notices for batch/team destinations, so it fails closed there.
create or replace function reel_private.formation_inbox_relation(
  p_actor uuid, p_kind text, p_destination uuid
) returns boolean language plpgsql stable set search_path = '' as $$
begin
  if p_kind = 'invitation' then
    return reel_private.formation_inbox_relation(
      p_actor, p_kind, p_destination, null);
  end if;
  return false;
end $$;

create or replace function public.formation_inbox_list(
  p_limit integer default 100
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_epoch bigint;
declare v_limit integer := least(greatest(coalesce(p_limit, 100), 1), 100);
declare v_events jsonb;
begin
  v_actor := reel_private.formation_actor_account();
  perform reel_private.formation_lock_guards(array[v_actor], false);
  perform reel_private.formation_require_formation(v_actor);
  select epoch into v_epoch from reel_private.account_guard
  where principal_id = v_actor;
  select coalesce(jsonb_agg(jsonb_build_object(
      'eventId', i.event_id,
      'eventType', o.event_type,
      'destinationKind', i.destination_kind,
      'destinationId', i.destination_id,
      'createdAt', i.created_at,
      'readAt', i.read_at)
    order by i.created_at desc, i.event_id), '[]'::jsonb)
  into v_events
  from (
    select i.*
    from reel_private.local_inbox i
    where i.recipient = v_actor and i.recipient_epoch = v_epoch
      and i.revoked_at is null
      and reel_private.formation_inbox_relation(
        v_actor, i.destination_kind, i.destination_id, i.event_id)
    order by i.created_at desc, i.event_id
    limit v_limit
  ) i
  join reel_private.outbox o on o.id = i.event_id;
  return jsonb_build_object('data', jsonb_build_object('events', v_events));
end $$;

create or replace function public.formation_inbox_mark_read(p_event_id uuid)
returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_epoch bigint;
declare v_kind text;
declare v_destination uuid;
begin
  if p_event_id is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  perform reel_private.formation_lock_guards(array[v_actor], true);
  perform reel_private.formation_require_formation(v_actor);
  select epoch into v_epoch from reel_private.account_guard
  where principal_id = v_actor;
  select destination_kind, destination_id into v_kind, v_destination
  from reel_private.local_inbox
  where event_id = p_event_id and recipient = v_actor
    and recipient_epoch = v_epoch and revoked_at is null
  for update;
  if not found then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  if not reel_private.formation_inbox_relation(
      v_actor, v_kind, v_destination, p_event_id) then
    update reel_private.local_inbox
    set revoked_at = clock_timestamp() where event_id = p_event_id;
    return reel_private.formation_error_envelope('RESOURCE_NOT_FOUND', 404);
  end if;
  update reel_private.local_inbox
  set read_at = coalesce(read_at, clock_timestamp())
  where event_id = p_event_id;
  return jsonb_build_object('data', jsonb_build_object('read', true));
end $$;

-- Worker reauthorization: a claimed delivery intent or relation notice
-- is revalidated against current block/relation state before dispatch.
-- Pair guard SHARE locks serialize this check against the block writer's
-- guard UPDATE locks, so a commit either linearizes before the block or
-- observes it and is unauthorized. Termination notices stay authorized.
create or replace function reel_private.delivery_lock_current(p_event uuid)
returns boolean language plpgsql volatile set search_path = '' as $$
declare o reel_private.outbox%rowtype;
declare d reel_private.invitation_delivery_intent%rowtype;
declare t reel_private.invitation_token%rowtype;
declare i reel_private.invitation%rowtype;
declare v_batch_state text;
declare v_a reel_private.invite_acceptance%rowtype;
declare v_t reel_private.team%rowtype;
begin
  select * into o from reel_private.outbox where id = p_event;
  if not found then return false; end if;
  if o.event_type in (
      'formation.invitation.accepted', 'formation.invitation.selected',
      'formation.invitation.declined', 'formation.invitation.withdrawn',
      'formation.invitation.not_selected') then
    select * into v_a from reel_private.invite_acceptance
    where id = o.aggregate_id;
    if not found then return false; end if;
    perform reel_private.formation_lock_guards(
      array[v_a.inviter, v_a.accepter], false);
    -- Re-read under the guard locks: the pre-lock snapshot may be
    -- stale against a concurrent leave/close/block commit.
    select * into v_a from reel_private.invite_acceptance
    where id = o.aggregate_id;
    if o.event_type in (
        'formation.invitation.accepted',
        'formation.invitation.selected')
       and reel_private.formation_pair_blocked(v_a.inviter, v_a.accepter) then
      return false;
    end if;
    if o.event_type = 'formation.invitation.accepted'
       and v_a.state <> 'waiting' then
      return false;
    end if;
    if o.event_type = 'formation.invitation.selected'
       and not exists (
         select 1 from reel_private.team tm
         where tm.id = v_a.selected_team_id and tm.state = 'active') then
      return false;
    end if;
    return true;
  end if;
  if o.event_type like 'formation.team.%' then
    select * into v_t from reel_private.team where id = o.aggregate_id;
    if not found then return false; end if;
    perform reel_private.formation_lock_guards(
      array[v_t.inviter, v_t.accepter], false);
    select * into v_t from reel_private.team where id = o.aggregate_id;
    if o.event_type = 'formation.team.disbanded' then
      return true;
    end if;
    return v_t.state = 'active'
      and not reel_private.formation_pair_blocked(v_t.inviter, v_t.accepter);
  end if;
  if o.event_type not like 'formation.delivery.%' then return true; end if;
  select * into d from reel_private.invitation_delivery_intent
  where event_id = p_event;
  if not found then return false; end if;
  perform 1 from reel_private.account_guard
  where principal_id in (o.recipient, d.issuer)
  order by principal_id for share;
  if not exists (
    select 1 from reel_private.account_guard
    where principal_id = d.issuer and epoch = d.issuer_epoch
      and not access_revoked
  ) or not reel_private.formation_allowed(d.issuer) then
    return false;
  end if;
  select * into i from reel_private.invitation where id = d.invitation_id;
  if found then
    select state into v_batch_state from reel_private.invite_batch
    where id = i.batch_id;
    if v_batch_state <> 'open' or i.state <> 'open'
       or i.expires_at <= clock_timestamp() or i.inviter <> d.issuer
       or i.channel <> d.channel
       or (d.channel = 'member_push'
           and (i.target_account is distinct from d.recipient_ref
                or o.recipient <> i.target_account
                or not reel_private.formation_allowed(i.target_account)))
       or (i.target_account is not null
           and (reel_private.formation_pair_blocked(
                  i.inviter, i.target_account)
             or reel_private.formation_same_active_team(
                  i.inviter, i.target_account))) then
      return false;
    end if;
  end if;
  select * into t from reel_private.invitation_token
  where invitation_id = d.invitation_id for share;
  return coalesce(
    t.issuer = d.issuer and t.generation = d.generation
    and t.digest is not null and t.expires_at > clock_timestamp()
    and d.expires_at > clock_timestamp()
    and (d.channel = 'member_push' or exists (
      select 1 from reel_private.invitation_delivery_secret
      where invitation_id = d.invitation_id
        and generation = d.generation)),
    false);
end $$;

-- A phone invitation issued to a known blocked member must not revive
-- on unblock or resend, and must not reveal the block on any
-- inviter-visible surface. It stays stored open (so batch/invitation
-- projections, duplicate detection and cancel behave uniformly) with
-- an internal 'suppressed' marker, but its token is cancelled, its
-- secret deleted and no delivery intent or inbox projection is
-- created. invite_manage resend/reissue mimic the normal
-- attempt/revision progression for marked invitations without
-- creating a token, secret, intent or inbox row, even after unblock.
-- The marker is never projected.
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
    set terminal_reason = 'suppressed'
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

-- invite_manage (.008 body) with one R2-D change: resend/reissue of a
-- suppressed invitation mimics the normal progression without
-- reviving delivery. All other behavior is unchanged.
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
      if v_i.terminal_reason = 'suppressed' then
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

-- Steady-state dispatch masking for suppressed invitations: a normal
-- phone invitation reaches 'sent' once the worker commits, so a
-- permanently 'queued' suppressed invitation would reveal the block
-- in batch projections. The send/replay projection (.008) still
-- forces queued/attempt 1 uniformly at issue time.
create or replace function reel_private.formation_dispatch_state(
  p_invitation uuid
) returns text language plpgsql stable set search_path = '' as $$
declare v_outcome text;
declare v_deadletter timestamptz;
begin
  if exists (select 1 from reel_private.invitation
             where id = p_invitation
               and terminal_reason = 'suppressed') then
    return 'sent';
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

-- Upgrade reconciliation: .012 had no block writer, so a pre-existing
-- formation_block row can only come from fixtures/direct SQL, but such
-- a row must not leave a live pair relation that a later unblock
-- would resurrect. Run the same cascade once per blocked pair.
do $$
declare v_pair record;
begin
  for v_pair in
    select distinct least(blocker, blocked) as a,
      greatest(blocker, blocked) as b,
      (array_agg(blocker order by blocker))[1] as actor,
      (array_agg(blocked order by blocker))[1] as target
    from reel_private.formation_block
    group by least(blocker, blocked), greatest(blocker, blocked)
    order by 1, 2
  loop
    perform reel_private.safety_pair_advisories(v_pair.a, v_pair.b);
    perform reel_private.formation_lock_guards(
      array[v_pair.a, v_pair.b], true);
    perform reel_private.safety_terminate_pair(
      v_pair.actor, v_pair.target);
  end loop;
end $$;

revoke all on all tables in schema reel_private
  from public, anon, authenticated, service_role;
revoke execute on all functions in schema reel_private
  from public, anon, authenticated, service_role;
revoke execute on function
  public.safety_block(uuid, uuid),
  public.safety_unblock(uuid, uuid),
  public.safety_report_submit(uuid, text, jsonb, text, uuid),
  public.safety_blocks_reports()
  from public, anon, authenticated, service_role;
grant execute on function
  public.safety_block(uuid, uuid),
  public.safety_unblock(uuid, uuid),
  public.safety_report_submit(uuid, text, jsonb, text, uuid),
  public.safety_blocks_reports()
  to authenticated;
