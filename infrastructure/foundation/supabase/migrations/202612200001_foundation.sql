-- Gate 2a isolated baseline only. Never apply to the existing project.
create schema if not exists extensions;
create extension if not exists pgcrypto with schema extensions;
create schema reel_private;
revoke all on schema reel_private from public, anon, authenticated, service_role;
alter default privileges revoke execute on functions from public;
alter default privileges in schema reel_private revoke all on tables from public, anon, authenticated, service_role;

create table reel_private.account_guard (
  principal_id uuid primary key,
  epoch bigint not null default 0 check (epoch >= 0),
  access_revoked boolean not null default false
);
create table reel_private.operation (
  action text not null,
  target_id uuid not null,
  operation_id uuid not null,
  primary key (action, target_id, operation_id)
);
create table reel_private.receipt (
  principal_id uuid not null references reel_private.account_guard,
  action text not null,
  target_id uuid not null,
  idempotency_key uuid not null,
  payload_hash bytea not null check (octet_length(payload_hash) = 32),
  envelope jsonb not null check (jsonb_typeof(envelope) = 'object'),
  primary key (principal_id, action, target_id, idempotency_key)
);
create table reel_private.outbox (
  id uuid primary key default gen_random_uuid(),
  event_type text not null,
  aggregate_id uuid not null,
  revision bigint not null check (revision >= 0),
  recipient uuid not null references reel_private.account_guard,
  recipient_epoch bigint not null check (recipient_epoch >= 0),
  unique (event_type, aggregate_id, revision, recipient)
);
-- No worker claims or retention policy until B6/B9 approval.
alter table reel_private.account_guard enable row level security;
alter table reel_private.operation enable row level security;
alter table reel_private.receipt enable row level security;
alter table reel_private.outbox enable row level security;
revoke all on all tables in schema reel_private from public, anon, authenticated, service_role;

create function reel_private.actor() returns uuid
language plpgsql stable set search_path = '' as $$
declare subject uuid;
begin
  -- PostgREST validates JWT signature/expiry before setting claims.
  subject := auth.uid();
  if auth.role() is distinct from 'authenticated' or subject is null
     or coalesce(auth.jwt()->>'is_anonymous', 'false') <> 'false' then
    raise sqlstate 'PT401' using message = 'UNAUTHENTICATED';
  end if;
  return subject;
end;
$$;

-- Caller must acquire the complete sorted guard set first. This helper is
-- the single-account case only. Writers changing eligibility take UPDATE.
create function reel_private.lock_actor() returns uuid
language plpgsql volatile set search_path = '' as $$
declare subject uuid := reel_private.actor();
begin
  perform 1 from reel_private.account_guard
    where principal_id = subject and not access_revoked for share;
  if not found then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  return subject;
end;
$$;

create function reel_private.error_envelope(code text, message text)
returns jsonb language sql immutable set search_path = '' as $$
  select jsonb_build_object('error', jsonb_build_object('code', code, 'message', message));
$$;

-- Only trusted, typed, currently authorized slice writers may call these.
-- Acquire domain locks before receipt locks; never accept a client hash.
-- Typed caller supplies NFC canonical UTF-8 JSON (RTD-02), no sensitive values.
create function reel_private.receipt_lookup(
  p_actor uuid, p_action text, p_target uuid, p_key uuid, p_canonical text
) returns jsonb language plpgsql volatile set search_path = '' as $$
declare existing reel_private.receipt%rowtype;
begin
  if p_actor is null or p_action is null or p_action = '' or p_target is null or p_key is null or p_canonical is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  -- Transaction scoped serialization; hash collisions only over-serialize.
  perform pg_advisory_xact_lock(hashtextextended(
    jsonb_build_array(p_actor,p_action,p_target,p_key)::text, 0));
  select * into existing from reel_private.receipt
    where principal_id=p_actor and action=p_action and target_id=p_target and idempotency_key=p_key;
  if not found then return null; end if;
  if existing.payload_hash <> extensions.digest(convert_to(p_canonical,'UTF8'),'sha256') then
    raise sqlstate 'PT422' using message = 'IDEMPOTENCY_KEY_CONFLICT';
  end if;
  return existing.envelope;
end;
$$;

create function reel_private.receipt_store(
  p_actor uuid, p_action text, p_target uuid, p_key uuid, p_canonical text, p_envelope jsonb
) returns void language sql volatile set search_path = '' as $$
  insert into reel_private.receipt values (
    p_actor,p_action,p_target,p_key,extensions.digest(convert_to(p_canonical,'UTF8'),'sha256'),p_envelope
  );
$$;

-- Safe diagnostic: returns no identifier or profile; no account creation.
create function public.foundation_context() returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  perform reel_private.actor();
  return jsonb_build_object('data', jsonb_build_object('authenticated', true));
end;
$$;
revoke execute on function public.foundation_context() from public, anon, service_role;
grant execute on function public.foundation_context() to authenticated;
revoke execute on all functions in schema reel_private from public, anon, authenticated, service_role;
