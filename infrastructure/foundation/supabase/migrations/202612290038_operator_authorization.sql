-- S4-B1. No seeded principals, grants, or enabled business permissions.
create table reel_private.operator_account (
  id uuid primary key default gen_random_uuid(),
  auth_user_id uuid not null unique references auth.users(id) on delete restrict,
  status text not null default 'active' check (status in ('active', 'suspended')),
  revision bigint not null default 0 check (revision >= 0)
);

-- The proposal defines upper bounds. Enabling even one pair requires an
-- explicit owner decision. There is no wildcard, inheritance or worker role.
create table reel_private.operator_permission (
  role_name text not null,
  action text not null,
  primary key (role_name, action),
  check (case role_name
    when 'ops_readonly' then action in ('audit.list', 'worker.backlog', 'queue.list')
    when 'safety_reviewer' then action in ('report.view', 'report.review')
    when 'account_admin' then action in ('account.restrict', 'account.lift')
    when 'settlement_reviewer' then action in ('settlement.view', 'settlement.review')
    when 'finance_reconciler' then action in ('reconciliation.view', 'reconciliation.resolve', 'refund.record')
    else false end)
);

create table reel_private.operator_role (
  operator_id uuid not null references reel_private.operator_account,
  role_name text not null check (role_name in ('registry_admin', 'ops_readonly',
    'safety_reviewer', 'account_admin', 'settlement_reviewer', 'finance_reconciler')),
  primary key (operator_id, role_name)
);

-- One committed audit row doubles as the receipt. Only typed projections
-- enter this table. Never persist the request, credentials, or domain DTO.
create table reel_private.audit_log (
  id uuid primary key default gen_random_uuid(),
  occurred_at timestamptz not null default clock_timestamp(),
  operator_id uuid references reel_private.operator_account,
  database_actor name,
  role_at_action text not null check (role_at_action in ('database_owner', 'registry_admin',
    'ops_readonly', 'safety_reviewer', 'account_admin', 'settlement_reviewer', 'finance_reconciler')),
  action text not null check (action in ('registry.enroll', 'registry.grant', 'registry.revoke',
    'registry.suspend', 'registry.activate', 'registry.admin_revoke', 'report.view', 'report.review',
    'account.restrict', 'account.lift', 'settlement.view', 'settlement.review',
    'reconciliation.view', 'reconciliation.resolve', 'refund.record')),
  target_kind text not null check (target_kind in ('operator', 'report', 'account',
    'settlement', 'reconciliation', 'refund')),
  target_id uuid not null,
  reason_code text not null check (reason_code in ('manual_enrollment', 'access_granted',
    'access_revoked', 'access_suspended', 'access_restored')),
  idempotency_key uuid not null,
  request_digest bytea not null check (octet_length(request_digest) = 32),
  before_revision bigint,
  after_revision bigint not null,
  affected_role text check (affected_role in ('registry_admin', 'ops_readonly',
    'safety_reviewer', 'account_admin', 'settlement_reviewer', 'finance_reconciler')),
  result text not null check (result in ('applied', 'viewed')),
  check (num_nonnulls(operator_id, database_actor) = 1),
  unique nulls not distinct (operator_id, database_actor, action, target_id, idempotency_key)
);
create index audit_log_target on reel_private.audit_log (target_kind, target_id, occurred_at);
create index audit_log_actor on reel_private.audit_log (operator_id, occurred_at);

create function reel_private.reject_audit_change() returns trigger
language plpgsql set search_path = '' as $$
begin
  raise sqlstate 'PT403' using message = 'AUDIT_APPEND_ONLY';
end;
$$;
create trigger audit_append_only before update or delete or truncate on reel_private.audit_log
  for each statement execute function reel_private.reject_audit_change();

-- Only the hash of a short-lived, single-use proof is stored. The raw proof
-- is returned to the trusted caller and must never appear in logs or URLs.
create table reel_private.operator_proof (
  proof_hash bytea primary key,
  operator_id uuid not null references reel_private.operator_account,
  operator_revision bigint not null,
  session_id uuid not null references auth.sessions(id) on delete cascade,
  request_digest bytea not null,
  expires_at timestamptz not null
);
create index operator_proof_expiry on reel_private.operator_proof (expires_at);
create index operator_proof_session on reel_private.operator_proof (session_id);

alter table reel_private.operator_account enable row level security;
alter table reel_private.operator_role enable row level security;
alter table reel_private.operator_permission enable row level security;
alter table reel_private.operator_proof enable row level security;
alter table reel_private.audit_log enable row level security;

-- Owner-only manual enrollment. No API role can create a registry manager.
-- The database login is the actor for this out-of-band operation.
create function reel_private.operator_enroll(
  p_auth_user_id uuid, p_registry_admin boolean, p_idempotency_key uuid
) returns uuid language plpgsql set search_path = '' as $$
declare
  v_id uuid;
  v_digest bytea := extensions.digest(jsonb_build_array(p_auth_user_id, p_registry_admin)::text, 'sha256');
  v_prior reel_private.audit_log;
begin
  if p_auth_user_id is null or p_registry_admin is null or p_idempotency_key is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  perform 1 from auth.users where id = p_auth_user_id and not is_anonymous for update;
  if not found then raise sqlstate 'PT403' using message = 'FORBIDDEN'; end if;
  select id into v_id from reel_private.operator_account where auth_user_id = p_auth_user_id;
  if found then
    select * into v_prior from reel_private.audit_log
      where database_actor = session_user and action = 'registry.enroll'
        and target_id = v_id and idempotency_key = p_idempotency_key;
    if found and v_prior.request_digest = v_digest then return v_id; end if;
    raise sqlstate 'PT409' using message = 'IDEMPOTENCY_CONFLICT';
  end if;
  insert into reel_private.operator_account(auth_user_id) values (p_auth_user_id) returning id into v_id;
  if p_registry_admin then
    insert into reel_private.operator_role values (v_id, 'registry_admin');
  end if;
  insert into reel_private.audit_log(database_actor, role_at_action, action, target_kind,
    target_id, reason_code, idempotency_key, request_digest, after_revision, affected_role, result)
  values (session_user, 'database_owner', 'registry.enroll', 'operator', v_id,
    'manual_enrollment', p_idempotency_key, v_digest, 0,
    case when p_registry_admin then 'registry_admin' end, 'applied');
  return v_id;
end;
$$;

-- An administrator cannot manage another administrator. The owner can
-- withdraw that authority without relying on the affected account.
create function reel_private.operator_revoke_admin(p_operator uuid, p_key uuid)
returns bigint language plpgsql set search_path = '' as $$
declare v_revision bigint;
begin
  perform 1 from reel_private.operator_account where id = p_operator for update;
  select after_revision into v_revision from reel_private.audit_log
    where database_actor = session_user and action = 'registry.admin_revoke'
      and target_id = p_operator and idempotency_key = p_key;
  if found then return v_revision; end if;
  delete from reel_private.operator_role where operator_id = p_operator and role_name = 'registry_admin';
  if not found then raise sqlstate 'PT409' using message = 'STATE_CONFLICT'; end if;
  update reel_private.operator_account set revision = revision + 1
    where id = p_operator returning revision into v_revision;
  insert into reel_private.audit_log(database_actor, role_at_action, action, target_kind,
    target_id, reason_code, idempotency_key, request_digest, before_revision, after_revision,
    affected_role, result)
  values (session_user, 'database_owner', 'registry.admin_revoke', 'operator', p_operator,
    'access_revoked', p_key, extensions.digest(p_operator::text, 'sha256'),
    v_revision - 1, v_revision, 'registry_admin', 'applied');
  return v_revision;
end;
$$;

-- Both issuance and consumption check the live session, including logout,
-- ban, factor removal and session downgrade. Lock before the registry.
create function reel_private.operator_session(p_subject uuid, p_session uuid)
returns void language plpgsql set search_path = '' as $$
begin
  perform 1 from auth.sessions s
    join auth.users u on u.id = s.user_id
    join auth.mfa_factors f on f.id = s.factor_id and f.user_id = u.id
    where s.id = p_session and u.id = p_subject and s.aal = 'aal2'
      and f.status = 'verified' and not u.is_anonymous
      and (s.not_after is null or s.not_after > clock_timestamp())
      and (u.banned_until is null or u.banned_until <= clock_timestamp())
    for share of s, u, f;
  if not found or exists (select from reel_private.revoked_session where session_id = p_session) then
    raise sqlstate 'PT403' using message = 'FORBIDDEN';
  end if;
end;
$$;

-- The same permission lookup runs at issuance and again under the actor
-- lock. No permission may be inferred from a client-supplied role.
create function reel_private.operator_access(p_actor uuid, p_action text)
returns reel_private.operator_role language plpgsql set search_path = '' as $$
declare v_actor reel_private.operator_role;
begin
  select r.* into v_actor from reel_private.operator_role r
    where r.operator_id = p_actor
      and ((r.role_name = 'registry_admin' and p_action in
        ('registry.grant', 'registry.revoke', 'registry.suspend', 'registry.activate'))
        or exists (select from reel_private.operator_permission p
          where p.role_name = r.role_name and p.action = p_action for share))
    for share of r;
  if not found then raise sqlstate 'PT403' using message = 'FORBIDDEN'; end if;
  return v_actor;
end;
$$;

-- The only authenticated surface issues a proof, never a business result.
-- PostgREST verifies the caller JWT. A service JWT cannot issue a proof.
create function public.operator_session_proof(p_request jsonb) returns uuid
language plpgsql security definer set search_path = '' as $$
declare
  v_claims jsonb := auth.jwt();
  v_subject uuid;
  v_session uuid;
  v_operator uuid;
  v_revision bigint;
  v_proof uuid := gen_random_uuid();
  v_expiry timestamptz;
begin
  if v_claims->>'role' is distinct from 'authenticated'
    or v_claims->>'aal' is distinct from 'aal2'
    or v_claims->>'is_anonymous' = 'true'
    or jsonb_typeof(p_request) is distinct from 'object' then
    raise sqlstate 'PT403' using message = 'FORBIDDEN';
  end if;
  begin
    v_subject := (v_claims->>'sub')::uuid;
    v_session := (v_claims->>'session_id')::uuid;
    v_expiry := to_timestamp((v_claims->>'exp')::bigint);
  exception when data_exception then
    raise sqlstate 'PT403' using message = 'FORBIDDEN';
  end;
  if v_expiry is null or v_expiry <= clock_timestamp() then
    raise sqlstate 'PT403' using message = 'FORBIDDEN';
  end if;
  perform reel_private.operator_session(v_subject, v_session);
  select id, revision into v_operator, v_revision from reel_private.operator_account
    where auth_user_id = v_subject and status = 'active' for share;
  if not found then raise sqlstate 'PT403' using message = 'FORBIDDEN'; end if;
  perform reel_private.operator_access(v_operator, p_request->>'action');
  delete from reel_private.operator_proof where expires_at <= clock_timestamp();
  insert into reel_private.operator_proof values (
    extensions.digest(v_proof::text, 'sha256'), v_operator, v_revision, v_session,
    extensions.digest(p_request::text, 'sha256'),
    least(v_expiry, clock_timestamp() + interval '30 seconds'));
  return v_proof;
end;
$$;

-- Shared entry point for future ops RPCs. The caller supplies a fixed
-- action, never a role. Recheck before receipt lookup or domain access.
create function reel_private.operator_authorize(
  p_proof uuid, p_request jsonb, p_action text, p_registry_target uuid default null
) returns reel_private.operator_role language plpgsql set search_path = '' as $$
declare
  v_proof reel_private.operator_proof;
  v_subject uuid;
begin
  if p_action is distinct from p_request->>'action' then
    raise sqlstate 'PT403' using message = 'FORBIDDEN';
  end if;
  select * into v_proof from reel_private.operator_proof
    where proof_hash = extensions.digest(p_proof::text, 'sha256')
      and request_digest = extensions.digest(p_request::text, 'sha256')
      and expires_at > clock_timestamp();
  if not found then raise sqlstate 'PT403' using message = 'FORBIDDEN'; end if;
  select auth_user_id into v_subject from reel_private.operator_account where id = v_proof.operator_id;
  perform reel_private.operator_session(v_subject, v_proof.session_id);
  -- Registry writers lock both accounts in canonical order. This serializes
  -- grants, revocations and concurrent retries with the protected action.
  perform 1 from reel_private.operator_account
    where id in (v_proof.operator_id, p_registry_target) order by id for update;
  delete from reel_private.operator_proof where proof_hash = v_proof.proof_hash
    and expires_at > clock_timestamp();
  if not found then raise sqlstate 'PT403' using message = 'FORBIDDEN'; end if;
  perform 1 from reel_private.operator_account where id = v_proof.operator_id
    and status = 'active' and revision = v_proof.operator_revision;
  if not found then raise sqlstate 'PT403' using message = 'FORBIDDEN'; end if;
  return reel_private.operator_access(v_proof.operator_id, p_action);
end;
$$;

-- Call with the authorized actor lock held. The audit row is the immutable
-- receipt, so a replay can only return the original allowlisted projection.
create function reel_private.operator_replay(
  p_actor uuid, p_action text, p_target uuid, p_key uuid, p_request jsonb
) returns jsonb language plpgsql set search_path = '' as $$
declare v_prior reel_private.audit_log;
begin
  select * into v_prior from reel_private.audit_log where operator_id = p_actor
    and action = p_action and target_id = p_target and idempotency_key = p_key;
  if not found then return null; end if;
  if v_prior.request_digest <> extensions.digest(p_request::text, 'sha256') then
    raise sqlstate 'PT409' using message = 'IDEMPOTENCY_CONFLICT';
  end if;
  return jsonb_build_object('result', v_prior.result, 'revision', v_prior.after_revision);
end;
$$;

create function reel_private.operator_audit(
  p_actor reel_private.operator_role, p_action text, p_kind text, p_target uuid,
  p_reason text, p_key uuid, p_request jsonb, p_before bigint, p_after bigint,
  p_role text, p_result text
) returns jsonb language plpgsql set search_path = '' as $$
begin
  insert into reel_private.audit_log(operator_id, role_at_action, action, target_kind,
    target_id, reason_code, idempotency_key, request_digest, before_revision,
    after_revision, affected_role, result)
  values (p_actor.operator_id, p_actor.role_name, p_action, p_kind, p_target,
    p_reason, p_key, extensions.digest(p_request::text, 'sha256'), p_before, p_after,
    p_role, p_result);
  return jsonb_build_object('result', p_result, 'revision', p_after);
end;
$$;

create function public.ops_operator_change(p_proof uuid, p_request jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  v_actor reel_private.operator_role;
  v_target reel_private.operator_account;
  v_action text := p_request->>'action';
  v_role text := p_request->>'role';
  v_reason text := p_request->>'reasonCode';
  v_target_id uuid;
  v_key uuid;
  v_expected bigint;
  v_replay jsonb;
begin
  begin
    v_target_id := (p_request->>'targetId')::uuid;
    v_key := (p_request->>'idempotencyKey')::uuid;
    v_expected := (p_request->>'expectedRevision')::bigint;
  exception when data_exception then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end;
  v_actor := reel_private.operator_authorize(p_proof, p_request, v_action, v_target_id);
  if v_target_id is null or v_key is null or v_expected is null or v_expected < 0
    or p_request <> jsonb_build_object('action', v_action, 'targetId', v_target_id,
      'idempotencyKey', v_key, 'expectedRevision', v_expected, 'role', v_role, 'reasonCode', v_reason)
    or v_reason is distinct from (case v_action
      when 'registry.grant' then 'access_granted' when 'registry.revoke' then 'access_revoked'
      when 'registry.suspend' then 'access_suspended' when 'registry.activate' then 'access_restored' end)
    or (v_role is not null) <> (v_action in ('registry.grant', 'registry.revoke')) then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  if v_target_id = v_actor.operator_id or v_role = 'registry_admin'
    or exists (select from reel_private.operator_role
      where operator_id = v_target_id and role_name = 'registry_admin') then
    raise sqlstate 'PT403' using message = 'FORBIDDEN';
  end if;
  if v_action = 'registry.grant' and not exists (
    select from reel_private.operator_permission where role_name = v_role for share
  ) then raise sqlstate 'PT403' using message = 'FORBIDDEN'; end if;
  v_replay := reel_private.operator_replay(v_actor.operator_id, v_action, v_target_id, v_key, p_request);
  if v_replay is not null then return v_replay; end if;
  select * into v_target from reel_private.operator_account where id = v_target_id;
  if not found then raise sqlstate 'PT403' using message = 'FORBIDDEN'; end if;
  if v_target.revision <> v_expected
    or (v_action in ('registry.grant', 'registry.suspend') and v_target.status <> 'active')
    or (v_action = 'registry.activate' and v_target.status <> 'suspended') then
    raise sqlstate 'PT409' using message = 'STATE_CONFLICT';
  end if;
  if v_action = 'registry.grant' then
    insert into reel_private.operator_role values (v_target_id, v_role) on conflict do nothing;
  elsif v_action = 'registry.revoke' then
    delete from reel_private.operator_role where operator_id = v_target_id and role_name = v_role;
  else
    update reel_private.operator_account
      set status = case when v_action = 'registry.suspend' then 'suspended' else 'active' end
      where id = v_target_id;
  end if;
  if not found then raise sqlstate 'PT409' using message = 'STATE_CONFLICT'; end if;
  update reel_private.operator_account set revision = revision + 1 where id = v_target_id;
  return reel_private.operator_audit(v_actor, v_action, 'operator', v_target_id,
    v_reason, v_key, p_request, v_expected, v_expected + 1, v_role, 'applied');
end;
$$;

-- .034 retained the .025 service grant. The .024 reconciliation queue also
-- returns raw detail. Neither has a worker caller. Keep both internal until
-- B2 adds authorization, masking, CAS and audited views/writes.
alter function public.meeting_settlement_review(uuid, uuid, text) set schema reel_private;
alter function public.payment_reconciliation_open(integer) set schema reel_private;
revoke all on all tables in schema reel_private from public, anon, authenticated, service_role;
revoke execute on all functions in schema reel_private from public, anon, authenticated, service_role;
revoke execute on function public.operator_session_proof(jsonb),
  public.ops_operator_change(uuid, jsonb) from public, anon, authenticated, service_role;
grant execute on function public.operator_session_proof(jsonb) to authenticated;
grant execute on function public.ops_operator_change(uuid, jsonb) to service_role;
notify pgrst, 'reload schema';
