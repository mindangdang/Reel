-- R2-0 / Gate 2a local primitives. No public RPCs, provider or Formation domain.
-- Preserve .001 identity and preexisting intents. No payload or new TTL policy.
alter table reel_private.outbox
  add column available_at timestamptz not null default clock_timestamp(),
  add column fence uuid,
  add column lease_until timestamptz,
  add column claim_xid xid8,
  add column attempts bigint not null default 0 check (attempts >= 0),
  add column outcome text check (outcome in ('accepted','rejected','unauthorized')),
  add column committed_at timestamptz,
  add column committed_xid xid8,
  add column acked_at timestamptz,
  add constraint outbox_lease_pair check ((fence is null) = (lease_until is null)),
  add constraint outbox_claim_xid_pair check ((fence is null) = (claim_xid is null)),
  add constraint outbox_commit_xid_pair check ((committed_at is null) = (committed_xid is null)),
  add constraint outbox_result_pair check ((outcome is null) = (committed_at is null)),
  add constraint outbox_ack_state check (acked_at is null or (committed_at is not null and fence is null));
create index outbox_claim_idx on reel_private.outbox(available_at,id) where acked_at is null;

-- Typed producer only. The caller already holds the complete sorted guards
-- and domain locks; event kind is a server constant, not a request field.
-- Existing identity, including first recipient epoch, is never rewritten.
create function reel_private.outbox_enqueue(
  p_event_type text, p_aggregate uuid, p_revision bigint, p_recipient uuid
) returns uuid language plpgsql volatile set search_path = '' as $$
declare e bigint;
declare result uuid;
begin
  if p_event_type is null or p_event_type !~ '^[a-z][a-z_.]{0,63}$'
     or p_aggregate is null or p_revision is null or p_revision < 0 or p_recipient is null then
    raise sqlstate 'PT422' using message='VALIDATION_FAILED';
  end if;
  select epoch into e from reel_private.account_guard
    where principal_id=p_recipient and not access_revoked for share;
  if not found then raise sqlstate 'PT404' using message='RESOURCE_NOT_FOUND'; end if;
  insert into reel_private.outbox(event_type,aggregate_id,revision,recipient,recipient_epoch)
    values(p_event_type,p_aggregate,p_revision,p_recipient,e)
    on conflict (event_type,aggregate_id,revision,recipient) do nothing
    returning id into result;
  if result is null then
    select id into result from reel_private.outbox where event_type=p_event_type
      and aggregate_id=p_aggregate and revision=p_revision and recipient=p_recipient;
  end if;
  return result;
end $$;

-- Claim transaction must commit before execution. SKIP LOCKED allows
-- independent workers; a fresh UUID fences every reclaim, even an ack-only one.
-- Lease and retry delay are explicit local runtime settings, not product policy.
create function reel_private.outbox_claim(p_lease_seconds integer)
returns table(id uuid,aggregate_id uuid,recipient_epoch bigint,fence uuid,committed boolean)
language plpgsql volatile set search_path = '' as $$
declare selected uuid;
begin
  if p_lease_seconds is null or p_lease_seconds <= 0 then
    raise sqlstate 'PT422' using message='VALIDATION_FAILED';
  end if;
  select o.id into selected from reel_private.outbox o
    where o.acked_at is null and o.available_at <= clock_timestamp()
      and (o.lease_until is null or o.lease_until <= clock_timestamp())
    order by o.available_at,o.id for update skip locked limit 1;
  if not found then return; end if;
  return query update reel_private.outbox o set
    fence=gen_random_uuid(), lease_until=clock_timestamp()+make_interval(secs=>p_lease_seconds),
    claim_xid=pg_current_xact_id(),attempts=o.attempts+1
    where o.id=selected
    returning o.id,o.aggregate_id,o.recipient_epoch,o.fence,o.committed_at is not null;
end $$;

-- Advisory preflight only. Never use this result as a durable authorization
-- grant. Lock guards before the outbox in the committing transaction too.
create function reel_private.outbox_reauthorize(p_id uuid,p_fence uuid)
returns boolean language plpgsql volatile set search_path = '' as $$
declare recipient_id uuid;
declare g reel_private.account_guard%rowtype;
declare o reel_private.outbox%rowtype;
begin
  select recipient into recipient_id from reel_private.outbox where id=p_id;
  if not found then return false; end if;
  select * into g from reel_private.account_guard where principal_id=recipient_id for share;
  select * into o from reel_private.outbox where id=p_id for update;
  return coalesce(o.fence=p_fence and o.lease_until>clock_timestamp()
    and o.claim_xid<>pg_current_xact_id()
    and o.acked_at is null and o.committed_at is null and g.epoch=o.recipient_epoch
    and not g.access_revoked and reel_private.account_capability(recipient_id)->>'profileAllowed'='true',false);
end $$;

-- A durable local *effect* ledger, not an SMS/Push delivery claim. Internal
-- event UUID is also the fake adapter's dedupe key. No identifier beyond ID.
create table reel_private.local_outbox_effect (
  event_id uuid primary key references reel_private.outbox(id)
);
alter table reel_private.local_outbox_effect enable row level security;

-- Commit result and the deterministic local effect in one transaction.
-- A real provider MUST NOT be invoked here (DB locks held). R8 needs its
-- separate delivery/operation reconciliation contract and domain recheck.
-- 'unknown' and 'transient' release lease with delay; 'rejected' is terminal.
-- A worker that loses its lease has no effect even if no one has reclaimed it.
create function reel_private.outbox_commit_local(
  p_id uuid,p_fence uuid,p_result text,p_retry_seconds integer
) returns boolean language plpgsql volatile set search_path = '' as $$
declare recipient_id uuid;
declare g reel_private.account_guard%rowtype;
declare o reel_private.outbox%rowtype;
begin
  if p_result is null or p_result not in ('accepted','unknown','transient','rejected')
      or p_retry_seconds is null or p_retry_seconds < 0 then
    raise sqlstate 'PT422' using message='VALIDATION_FAILED';
  end if;
  select recipient into recipient_id from reel_private.outbox where id=p_id;
  if not found then return false; end if;
  select * into g from reel_private.account_guard where principal_id=recipient_id for share;
  select * into o from reel_private.outbox where id=p_id for update;
  if not coalesce(o.fence=p_fence and o.lease_until>clock_timestamp()
      and o.claim_xid<>pg_current_xact_id()
      and o.acked_at is null and o.committed_at is null,false) then return false; end if;
  if not coalesce(g.epoch=o.recipient_epoch and not g.access_revoked
       and reel_private.account_capability(recipient_id)->>'profileAllowed'='true',false) then
    update reel_private.outbox set outcome='unauthorized',committed_at=clock_timestamp(),committed_xid=pg_current_xact_id() where id=p_id;
    return true;
  end if;
  if p_result in ('unknown','transient') then
    update reel_private.outbox set fence=null,lease_until=null,claim_xid=null,
      available_at=clock_timestamp()+make_interval(secs=>p_retry_seconds) where id=p_id;
    return true;
  end if;
  if p_result='accepted' then
    insert into reel_private.local_outbox_effect(event_id) values(p_id) on conflict do nothing;
  end if;
  update reel_private.outbox set outcome=p_result,committed_at=clock_timestamp(),committed_xid=pg_current_xact_id() where id=p_id;
  return true;
end $$;

-- Separate transaction after result commit. Reclaiming a committed event
-- never repeats the effect; the new claimant performs only this ack.
create function reel_private.outbox_ack(p_id uuid,p_fence uuid)
returns boolean language plpgsql volatile set search_path = '' as $$
begin
  perform 1 from reel_private.outbox where id=p_id for update;
  if not found then return false; end if;
  update reel_private.outbox set acked_at=clock_timestamp(),fence=null,lease_until=null,claim_xid=null
    where id=p_id and fence=p_fence and lease_until>clock_timestamp()
      and claim_xid<>pg_current_xact_id() and committed_xid<>pg_current_xact_id()
      and committed_at is not null and acked_at is null;
  return found;
end $$;

-- One token row per future invitation. A NULL digest is permanently invalid
-- (cancelled/consumed). There is no phone or raw token column. No public lookup.
create table reel_private.invitation_token (
  invitation_id uuid primary key,
  issuer uuid not null references reel_private.user_account(id),
  generation bigint not null default 1 check (generation>0),
  digest bytea unique check (octet_length(digest)=32),
  expires_at timestamptz not null,
  cancelled_at timestamptz,
  consumed_at timestamptz,
  consumed_by uuid references reel_private.user_account(id),
  check ((consumed_at is null) = (consumed_by is null)),
  check (cancelled_at is null or consumed_at is null),
  check ((digest is null) = (cancelled_at is not null or consumed_at is not null))
);
alter table reel_private.invitation_token enable row level security;

-- Format errors and nonexistent/cancelled/consumed tokens have the same
-- negative result. Only the current digest is retained. 256-bit CSPRNG.
create function reel_private.invitation_digest(p_token text)
returns bytea language sql immutable set search_path = '' as $$
  select case when length(p_token)=64 and p_token ~ '^[0-9a-f]+$'
    then extensions.digest(convert_to(p_token,'UTF8'),'sha256') end;
$$;

-- Internal caller resolved the issuer via live session and has acquired
-- all guards and the actual invitation row. Return the secret ONCE, after
-- commit via a trusted response, never in a receipt/outbox or log. Duplicate
-- creation returns generic failure: use authorized reissue after ambiguity.
create function reel_private.invitation_token_issue(p_invitation uuid,p_issuer uuid)
returns text language plpgsql volatile set search_path = '' as $$
declare secret text;
begin
  perform 1 from reel_private.account_guard where principal_id=p_issuer for share;
  if not coalesce(reel_private.account_capability(p_issuer)->>'formationAllowed'='true',false)
      or p_invitation is null then return null; end if;
  secret := encode(extensions.gen_random_bytes(32),'hex');
  insert into reel_private.invitation_token(invitation_id,issuer,digest,expires_at)
    values(p_invitation,p_issuer,reel_private.invitation_digest(secret),clock_timestamp()+interval '168 hours')
    on conflict(invitation_id) do nothing;
  if not found then return null; end if;
  return secret;
end $$;

-- Reissue rotates immediately, never reopens a cancelled/consumed/expired
-- invitation or extends its original 7-day lifetime. New invite is a new ID.
create function reel_private.invitation_token_reissue(p_invitation uuid,p_issuer uuid)
returns text language plpgsql volatile set search_path = '' as $$
declare secret text;
begin
  perform 1 from reel_private.account_guard where principal_id=p_issuer for share;
  if not coalesce(reel_private.account_capability(p_issuer)->>'formationAllowed'='true',false)
    then return null; end if;
  perform 1 from reel_private.invitation_token where invitation_id=p_invitation
    and issuer=p_issuer for update;
  if not found then return null; end if;
  secret := encode(extensions.gen_random_bytes(32),'hex');
  update reel_private.invitation_token set digest=reel_private.invitation_digest(secret),generation=generation+1
    where invitation_id=p_invitation and digest is not null and expires_at>clock_timestamp();
  if not found then return null; end if;
  return secret;
end $$;

-- Internal cancellation can also be used by authorized domain cleanup when
-- an issuer is restricted; caller is responsible for domain authorization.
create function reel_private.invitation_token_cancel(p_invitation uuid,p_issuer uuid)
returns boolean language plpgsql volatile set search_path = '' as $$
begin
  perform 1 from reel_private.account_guard where principal_id=p_issuer for share;
  update reel_private.invitation_token set digest=null,cancelled_at=clock_timestamp()
    where invitation_id=p_invitation and issuer=p_issuer and digest is not null;
  return found;
end $$;

-- Read-only, no binding/consumption. Only valid/expired/invalid, no ID,
-- profile or membership info. Future landing must add rate limiting.
create function reel_private.invitation_token_preview(p_token text)
returns text language sql volatile set search_path = '' as $$
  select coalesce((select case
      when not coalesce(reel_private.account_capability(issuer)->>'formationAllowed'='true',false) then 'invalid'
      when expires_at<=clock_timestamp() then 'expired' else 'valid' end
    from reel_private.invitation_token where digest=reel_private.invitation_digest(p_token)), 'invalid');
$$;

-- Trusted internal lookup hint for constructing the complete sorted guard
-- set BEFORE any domain row lock. Do not expose to anon or clients; revalidate
-- after locks. No phone equality constraint (bearer invitation).
create function reel_private.invitation_token_hint(p_token text)
returns table(invitation_id uuid,issuer uuid) language sql stable set search_path = '' as $$
  select t.invitation_id,t.issuer from reel_private.invitation_token t
    where t.digest=reel_private.invitation_digest(p_token);
$$;

-- Only an explicit acceptance transaction calls this, after live_subject(),
-- both sorted account guards, actual invitation/batch domain locks, current
-- relationship and receipt checks. p_acceptor is the resolved domain ID, never
-- a client argument. The primitive itself also locks guards and rechecks
-- capability. A false result must not create an acceptance. Any subsequent
-- failure rolls back token consumption as well. Preview/signup never call it.
create function reel_private.invitation_token_consume(
  p_invitation uuid,p_token text,p_acceptor uuid
) returns boolean language plpgsql volatile set search_path = '' as $$
declare issuer_id uuid;
declare token_hash bytea := reel_private.invitation_digest(p_token);
begin
  select issuer into issuer_id from reel_private.invitation_token
    where invitation_id=p_invitation and digest=token_hash;
  if not found or p_acceptor is null or p_acceptor=issuer_id then return false; end if;
  perform 1 from reel_private.account_guard
    where principal_id in (issuer_id,p_acceptor) order by principal_id for share;
  if not coalesce(reel_private.account_capability(issuer_id)->>'formationAllowed'='true',false)
    or not coalesce(reel_private.account_capability(p_acceptor)->>'formationAllowed'='true',false)
    then return false; end if;
  perform 1 from reel_private.invitation_token where invitation_id=p_invitation for update;
  if not found then return false; end if;
  update reel_private.invitation_token set digest=null,consumed_at=clock_timestamp(),consumed_by=p_acceptor
    where invitation_id=p_invitation and issuer=issuer_id and digest=token_hash and expires_at>clock_timestamp();
  return found;
end $$;

revoke all on all tables in schema reel_private from public, anon, authenticated, service_role;
revoke execute on all functions in schema reel_private from public, anon, authenticated, service_role;
