-- R1-A / Gate 2a. Isolated Clean Baseline only. No provider, signup completion
-- endpoint, policy activation or operations role grant.
create table reel_private.user_account (
  id uuid primary key references reel_private.account_guard(principal_id),
  registration_complete boolean not null default false,
  pass_status text not null default 'not_started'
    check (pass_status in ('not_started','pending','verified','failed','expired')),
  face_status text not null default 'not_started'
    check (face_status in ('not_started','pending','verified','failed','expired')),
  account_state text not null default 'normal'
    check (account_state in ('normal','restricted','underage','deletion_pending'))
);
create table reel_private.auth_identity (
  auth_user_id uuid primary key references auth.users(id) on delete cascade,
  account_id uuid not null references reel_private.user_account(id)
);
create index auth_identity_account_idx on reel_private.auth_identity(account_id);
-- An explicit revocation closes the DB boundary immediately, even while a
-- previously issued access token is still cryptographically valid.
create table reel_private.revoked_session (
  session_id uuid primary key references auth.sessions(id) on delete cascade
);
alter table reel_private.user_account enable row level security;
alter table reel_private.auth_identity enable row level security;
alter table reel_private.revoked_session enable row level security;
revoke all on all tables in schema reel_private from public, anon, authenticated, service_role;

create function reel_private.jwt_session_id() returns uuid
language plpgsql stable set search_path = '' as $$
declare sid uuid;
begin
  begin
    sid := (auth.jwt()->>'session_id')::uuid;
  exception when invalid_text_representation then
    raise sqlstate 'PT401' using message = 'UNAUTHENTICATED';
  end;
  if sid is null then raise sqlstate 'PT401' using message = 'UNAUTHENTICATED'; end if;
  return sid;
end;
$$;

-- Called only after PostgREST verified the JWT. Lock session before account
-- guards; logout uses an exclusive session lock. No token or PII persistence.
create function reel_private.live_subject() returns uuid
language plpgsql volatile set search_path = '' as $$
declare subject uuid := reel_private.actor();
declare sid uuid := reel_private.jwt_session_id();
begin
  perform 1 from auth.sessions s
    where s.id = sid and s.user_id = subject
      and (s.not_after is null or s.not_after > clock_timestamp())
    for share;
  if not found or exists (select 1 from reel_private.revoked_session r where r.session_id = sid)
    or not exists (select 1 from auth.users u where u.id = subject
                   and (u.banned_until is null or u.banned_until <= clock_timestamp())) then
    raise sqlstate 'PT401' using message = 'UNAUTHENTICATED';
  end if;
  return subject;
end;
$$;

-- The existing guard now resolves the opaque domain ID, never the auth UUID.
-- All R1-B+ writes: session -> sorted account guards -> domain -> receipt.
create or replace function reel_private.lock_actor() returns uuid
language plpgsql volatile set search_path = '' as $$
declare subject uuid := reel_private.live_subject();
declare account uuid;
begin
  select i.account_id into account from reel_private.auth_identity i
    join reel_private.account_guard g on g.principal_id = i.account_id
    where i.auth_user_id = subject and not g.access_revoked for share of g;
  if not found then raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND'; end if;
  return account;
end;
$$;

-- Pure capability projection. Must be called only after the guard set has
-- been locked; no client JWT metadata or caller-supplied account is trusted.
create function reel_private.account_capability(p_account uuid) returns jsonb
language sql stable set search_path = '' as $$
  select jsonb_build_object(
    'accountId', a.id,
    'authTier', case when a.registration_complete then 'user' else 'authenticated' end,
    'registrationComplete', a.registration_complete,
    'passStatus', a.pass_status,
    'faceStatus', a.face_status,
    'accountState', a.account_state,
    'profileAllowed', a.account_state = 'normal' and not g.access_revoked,
    'formationAllowed', a.registration_complete and a.account_state = 'normal' and not g.access_revoked,
    'matchingEligible', a.registration_complete and a.pass_status = 'verified'
      and a.face_status = 'verified' and a.account_state = 'normal' and not g.access_revoked,
    'missingItems', to_jsonb(array_remove(array[
      case when not a.registration_complete then 'REGISTRATION_INCOMPLETE' end,
      case when a.pass_status <> 'verified' then 'PASS_REQUIRED' end,
      case when a.face_status <> 'verified' then 'FACE_VERIFICATION_REQUIRED' end,
      case when a.account_state <> 'normal' or g.access_revoked then 'ACCOUNT_RESTRICTED' end
    ], null))
  ) from reel_private.user_account a
    join reel_private.account_guard g on g.principal_id = a.id
    where a.id = p_account;
$$;

-- Future RPCs must check current capability in the transaction in addition
-- to object/relationship rules. Restricted-state product exceptions remain
-- undecided; the local foundation grants none. No public gate-test endpoint.
create function reel_private.require_capability(p_capability text) returns uuid
language plpgsql volatile set search_path = '' as $$
declare account uuid := reel_private.lock_actor();
declare c jsonb := reel_private.account_capability(account);
begin
  if p_capability is null or p_capability not in ('profile','formation','matching') then
    raise sqlstate 'PT403' using message = 'FORBIDDEN';
  end if;
  if c->>'accountState' <> 'normal' then raise sqlstate 'PT403' using message = 'ACCOUNT_RESTRICTED'; end if;
  if p_capability = 'profile' and c->>'profileAllowed' = 'true' then return account; end if;
  if c->>'registrationComplete' <> 'true' then raise sqlstate 'PT403' using message = 'REGISTRATION_INCOMPLETE'; end if;
  if p_capability = 'formation' and c->>'formationAllowed' = 'true' then return account; end if;
  if p_capability = 'matching' and c->>'matchingEligible' = 'true' then return account; end if;
  if c->>'passStatus' <> 'verified' then raise sqlstate 'PT403' using message = 'PASS_REQUIRED'; end if;
  if c->>'faceStatus' <> 'verified' then raise sqlstate 'PT403' using message = 'FACE_VERIFICATION_REQUIRED'; end if;
  raise sqlstate 'PT403' using message = 'FORBIDDEN';
end;
$$;

-- Trusted guard mutation boundary: take UPDATE lock and advance epoch before
-- changing account data. No registration or verification setter is shipped.
-- R1-B/R8 implement evidence-checked transitions in the same transaction.
create function reel_private.change_account_guard(p_account uuid, p_revoke boolean)
returns void language plpgsql volatile set search_path = '' as $$
begin
  update reel_private.account_guard set epoch = epoch + 1, access_revoked = p_revoke
    where principal_id = p_account;
  if not found then raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND'; end if;
end;
$$;

-- Authentication alone creates a pending account, not a registered user.
-- Serialize retries/concurrent calls per Auth user. Linking multiple Auth
-- identities / cross-provider deduplication remain explicitly unimplemented.
create function public.identity_ensure_account() returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
declare subject uuid := reel_private.live_subject();
declare account uuid;
begin
  perform pg_advisory_xact_lock(hashtextextended('identity:' || subject::text, 0));
  select account_id into account from reel_private.auth_identity where auth_user_id = subject;
  if not found then
    account := gen_random_uuid();
    insert into reel_private.account_guard(principal_id) values (account);
    insert into reel_private.user_account(id) values (account);
    insert into reel_private.auth_identity(auth_user_id,account_id) values (subject,account);
  end if;
  account := reel_private.lock_actor();
  return jsonb_build_object('data', reel_private.account_capability(account));
end;
$$;

create function public.identity_context() returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
declare account uuid;
begin
  account := reel_private.lock_actor();
  return jsonb_build_object('data', reel_private.account_capability(account));
end;
$$;

-- Current session only; idempotent while JWT is valid. Explicit DB revocation
-- precedes Auth logout (which revokes refresh tokens). No account-wide logout.
create function public.identity_end_session() returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
declare subject uuid := reel_private.actor();
declare sid uuid := reel_private.jwt_session_id();
begin
  perform 1 from auth.sessions where id = sid and user_id = subject for update;
  if found then
    insert into reel_private.revoked_session(session_id) values (sid) on conflict do nothing;
  end if;
  return jsonb_build_object('data',jsonb_build_object('revoked',true));
end;
$$;

-- Keep the old diagnostic response intact, now with current session checking.
create or replace function public.foundation_context() returns jsonb
language plpgsql volatile security definer set search_path = '' as $$
begin
  perform reel_private.live_subject();
  return jsonb_build_object('data', jsonb_build_object('authenticated', true));
end;
$$;

revoke execute on all functions in schema reel_private from public, anon, authenticated, service_role;
revoke execute on function public.identity_ensure_account(), public.identity_context(),
  public.identity_end_session(), public.foundation_context() from public, anon, service_role;
grant execute on function public.identity_ensure_account(), public.identity_context(),
  public.identity_end_session(), public.foundation_context() to authenticated;
