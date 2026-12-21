-- Gate 2a local-only extensions; no operational provider/transport policy.
-- Preserve .005 rows and all earlier migrations.
alter table reel_private.outbox
  add column last_failure text check (last_failure in ('transient','unknown','rejected','unauthorized')),
  add column deadletter_at timestamptz,
  add constraint outbox_deadletter_terminal check (deadletter_at is null or outcome='rejected');

-- Optional local policy wrapper. The .005 primitive remains the authority for
-- guard/fence/transaction checks. No production defaults or retry cap.
create function reel_private.outbox_commit_with_policy(p_id uuid,p_fence uuid,p_result text,p_retry_seconds integer,p_max_attempts integer)
returns text language plpgsql volatile set search_path='' as $$
declare n bigint;
declare actual text;
declare final text;
begin
  if p_max_attempts is null or p_max_attempts<=0 or p_result is null
      or p_result not in ('accepted','unknown','transient','rejected') then
    raise sqlstate 'PT422' using message='VALIDATION_FAILED';
  end if;
  select attempts into n from reel_private.outbox where id=p_id;
  actual := case when p_result in ('unknown','transient') and n>=p_max_attempts then 'rejected' else p_result end;
  if not reel_private.outbox_commit_local(p_id,p_fence,actual,p_retry_seconds) then return 'stale'; end if;
  select outcome into final from reel_private.outbox where id=p_id;
  update reel_private.outbox set
    last_failure=case when final='unauthorized' then 'unauthorized'
      when p_result in ('unknown','transient','rejected') then p_result else last_failure end,
    deadletter_at=case when final='rejected' and (p_result='rejected' or n>=p_max_attempts)
      then clock_timestamp() else deadletter_at end
    where id=p_id;
  return case when final is null then 'retry' else 'committed' end;
end $$;

-- Local notification routing only: no URL, arbitrary JSON, content or token.
-- The domain producer owns relationship authorization and must revoke the
-- projection in its transaction on loss of that authorization.
create table reel_private.local_inbox (
  event_id uuid primary key references reel_private.outbox(id),
  recipient uuid not null references reel_private.account_guard(principal_id),
  recipient_epoch bigint not null,
  destination_kind text not null check(destination_kind in ('invitation','invitation_batch','team')),
  destination_id uuid not null,
  created_at timestamptz not null default clock_timestamp(),
  read_at timestamptz,
  revoked_at timestamptz
);
alter table reel_private.local_inbox enable row level security;
create index local_inbox_recipient_idx on reel_private.local_inbox(recipient,created_at,event_id);

create function reel_private.inbox_project(p_event uuid,p_recipient uuid,p_kind text,p_destination uuid)
returns boolean language plpgsql volatile set search_path='' as $$
declare ep bigint;
begin
  if p_kind is null or p_kind not in ('invitation','invitation_batch','team') or p_destination is null then return false; end if;
  select epoch into ep from reel_private.account_guard where principal_id=p_recipient and not access_revoked for share;
  if not found or not coalesce(reel_private.account_capability(p_recipient)->>'profileAllowed'='true',false) then return false; end if;
  if not exists(select 1 from reel_private.outbox where id=p_event and recipient=p_recipient and recipient_epoch=ep
    and event_type not in ('formation.delivery.sms','formation.delivery.link_share')) then return false; end if;
  insert into reel_private.local_inbox(event_id,recipient,recipient_epoch,destination_kind,destination_id)
    values(p_event,p_recipient,ep,p_kind,p_destination) on conflict do nothing;
  return exists(select 1 from reel_private.local_inbox where event_id=p_event and recipient=p_recipient
    and recipient_epoch=ep and destination_kind=p_kind and destination_id=p_destination and revoked_at is null);
end $$;

create function reel_private.inbox_list(p_recipient uuid)
returns table(event_id uuid,destination_kind text,destination_id uuid,created_at timestamptz,read_at timestamptz)
language plpgsql volatile set search_path='' as $$
declare ep bigint;
begin
  select epoch into ep from reel_private.account_guard where principal_id=p_recipient and not access_revoked for share;
  if not found or not coalesce(reel_private.account_capability(p_recipient)->>'profileAllowed'='true',false) then return; end if;
  return query select i.event_id,i.destination_kind,i.destination_id,i.created_at,i.read_at
    from reel_private.local_inbox i where i.recipient=p_recipient and i.recipient_epoch=ep and i.revoked_at is null
    order by i.created_at desc,i.event_id;
end $$;

create function reel_private.inbox_mark_read(p_recipient uuid,p_event uuid)
returns boolean language plpgsql volatile set search_path='' as $$
declare ep bigint;
begin
  select epoch into ep from reel_private.account_guard where principal_id=p_recipient and not access_revoked for share;
  if not found or not coalesce(reel_private.account_capability(p_recipient)->>'profileAllowed'='true',false) then return false; end if;
  update reel_private.local_inbox set read_at=coalesce(read_at,clock_timestamp())
    where event_id=p_event and recipient=p_recipient and recipient_epoch=ep and revoked_at is null;
  return found;
end $$;

create function reel_private.inbox_revoke(p_recipient uuid,p_event uuid)
returns boolean language plpgsql volatile set search_path='' as $$
begin
  perform 1 from reel_private.account_guard where principal_id=p_recipient for share;
  update reel_private.local_inbox set revoked_at=coalesce(revoked_at,clock_timestamp())
    where event_id=p_event and recipient=p_recipient;
  return found;
end $$;

-- Typed delivery intent is an independent, private routing projection.
-- For non-account destinations the outbox recipient is the issuer's
-- authorization/epoch scope_account, NOT the external recipient identity.
create table reel_private.invitation_delivery_intent (
  event_id uuid primary key references reel_private.outbox(id),
  channel text not null check(channel in ('member_push','sms','link_share')),
  recipient_ref uuid not null,
  invitation_id uuid not null references reel_private.invitation_token(invitation_id),
  generation bigint not null check(generation>0),
  expires_at timestamptz not null,
  issuer uuid not null references reel_private.account_guard(principal_id),
  issuer_epoch bigint not null,
  unique(channel,recipient_ref,invitation_id,generation)
);
alter table reel_private.invitation_delivery_intent enable row level security;

-- Address/token values live only in encrypted ciphertext. Caller supplies
-- a 256-bit random runtime key over a bound trusted channel; no persisted key,
-- provider, production key policy, or public transport. Reads are private.
create table reel_private.invitation_delivery_secret (
  invitation_id uuid primary key references reel_private.invitation_token(invitation_id),
  generation bigint not null check(generation>0),
  ciphertext bytea not null
);
alter table reel_private.invitation_delivery_secret enable row level security;

create function reel_private.invitation_secret_put(p_invitation uuid,p_issuer uuid,p_token text,p_phone text,p_key text)
returns boolean language plpgsql volatile set search_path='' as $$
declare t reel_private.invitation_token%rowtype;
begin
  if p_key is null or p_key !~ '^[0-9a-f]{64}$' or (p_phone is not null and p_phone !~ '^\+[1-9][0-9]{6,14}$') then return false; end if;
  perform 1 from reel_private.account_guard where principal_id=p_issuer for share;
  if not coalesce(reel_private.account_capability(p_issuer)->>'formationAllowed'='true',false) then return false; end if;
  select * into t from reel_private.invitation_token where invitation_id=p_invitation and issuer=p_issuer for update;
  if not found or t.digest is null or t.expires_at<=clock_timestamp()
      or t.digest is distinct from reel_private.invitation_digest(p_token) then return false; end if;
  insert into reel_private.invitation_delivery_secret(invitation_id,generation,ciphertext)
    values(p_invitation,t.generation,extensions.pgp_sym_encrypt(jsonb_build_object('token',p_token,'phone',p_phone)::text,p_key,'cipher-algo=aes256,compress-algo=0'))
    on conflict(invitation_id) do nothing;
  return found;
end $$;

create function reel_private.invitation_secret_get(p_invitation uuid,p_issuer uuid,p_key text)
returns jsonb language plpgsql volatile set search_path='' as $$
declare t reel_private.invitation_token%rowtype;
declare encrypted bytea;
declare body jsonb;
begin
  if p_key is null or p_key !~ '^[0-9a-f]{64}$' then return null; end if;
  perform 1 from reel_private.account_guard where principal_id=p_issuer for share;
  if not coalesce(reel_private.account_capability(p_issuer)->>'formationAllowed'='true',false) then return null; end if;
  select * into t from reel_private.invitation_token where invitation_id=p_invitation and issuer=p_issuer for share;
  if not found or t.digest is null or t.expires_at<=clock_timestamp() then return null; end if;
  select ciphertext into encrypted from reel_private.invitation_delivery_secret where invitation_id=p_invitation and generation=t.generation;
  if not found then return null; end if;
  begin
    body:=extensions.pgp_sym_decrypt(encrypted,p_key)::jsonb;
  exception when others then return null;
  end;
  if t.digest is distinct from reel_private.invitation_digest(body->>'token') then return null; end if;
  return body;
end $$;

create function reel_private.invitation_secret_invalidate()
returns trigger language plpgsql set search_path='' as $$
begin
  if new.generation<>old.generation or new.digest is null or new.expires_at<=clock_timestamp() then
    delete from reel_private.invitation_delivery_secret where invitation_id=new.invitation_id;
  end if;
  return new;
end $$;
create trigger invitation_secret_invalidate after update on reel_private.invitation_token
for each row execute function reel_private.invitation_secret_invalidate();

-- Expiry is checked on every read. Trusted cleanup may remove expired rows;
-- no retention duration, daemon or operational deletion schedule is chosen.
create function reel_private.invitation_secret_purge_expired()
returns bigint language plpgsql volatile set search_path='' as $$
declare n bigint;
begin
  delete from reel_private.invitation_delivery_secret s using reel_private.invitation_token t
    where t.invitation_id=s.invitation_id and t.expires_at<=clock_timestamp();
  get diagnostics n=row_count;
  return n;
end $$;

-- Caller owns full sorted account/domain lock set, and supplies an opaque
-- recipient reference (member account UUID for push; never phone text).
create function reel_private.invitation_delivery_enqueue(p_invitation uuid,p_issuer uuid,p_channel text,p_recipient_ref uuid)
returns uuid language plpgsql volatile set search_path='' as $$
declare t reel_private.invitation_token%rowtype;
declare scope_account uuid;
declare ep bigint;
declare ev uuid;
begin
  if p_channel is null or p_channel not in ('member_push','sms','link_share') or p_recipient_ref is null then return null; end if;
  scope_account:=case when p_channel='member_push' then p_recipient_ref else p_issuer end;
  perform 1 from reel_private.account_guard where principal_id in(p_issuer,scope_account) order by principal_id for share;
  select epoch into ep from reel_private.account_guard where principal_id=p_issuer and not access_revoked;
  if not found or not coalesce(reel_private.account_capability(p_issuer)->>'formationAllowed'='true',false)
    or not coalesce(reel_private.account_capability(scope_account)->>'profileAllowed'='true',false) then return null; end if;
  select * into t from reel_private.invitation_token where invitation_id=p_invitation and issuer=p_issuer for share;
  if not found or t.digest is null or t.expires_at<=clock_timestamp() then return null; end if;
  if p_channel='sms' and not exists(select 1 from reel_private.invitation_delivery_secret where invitation_id=p_invitation and generation=t.generation) then return null; end if;
  ev:=reel_private.outbox_enqueue('formation.delivery.'||p_channel,p_invitation,t.generation,scope_account);
  insert into reel_private.invitation_delivery_intent(event_id,channel,recipient_ref,invitation_id,generation,expires_at,issuer,issuer_epoch)
    values(ev,p_channel,p_recipient_ref,p_invitation,t.generation,t.expires_at,p_issuer,ep) on conflict do nothing;
  if not exists(select 1 from reel_private.invitation_delivery_intent where event_id=ev and recipient_ref=p_recipient_ref and channel=p_channel) then
    raise sqlstate 'PT422' using message='VALIDATION_FAILED';
  end if;
  return ev;
end $$;

-- Account/token authority for typed local fake delivery. All relevant guards
-- are acquired sorted before the token row and outbox row. Future domain
-- writers must cancel/revoke their invite under the same lock order; fake
-- acceptance is not proof of actual transport or relationship authorization.
create function reel_private.delivery_lock_current(p_event uuid)
returns boolean language plpgsql volatile set search_path='' as $$
declare o reel_private.outbox%rowtype;
declare d reel_private.invitation_delivery_intent%rowtype;
declare t reel_private.invitation_token%rowtype;
begin
  select * into o from reel_private.outbox where id=p_event;
  if not found then return false; end if;
  if o.event_type not like 'formation.delivery.%' then return true; end if;
  select * into d from reel_private.invitation_delivery_intent where event_id=p_event;
  if not found then return false; end if;
  perform 1 from reel_private.account_guard where principal_id in(o.recipient,d.issuer) order by principal_id for share;
  if not exists(select 1 from reel_private.account_guard where principal_id=d.issuer and epoch=d.issuer_epoch and not access_revoked)
    or not coalesce(reel_private.account_capability(d.issuer)->>'formationAllowed'='true',false) then return false; end if;
  select * into t from reel_private.invitation_token where invitation_id=d.invitation_id for share;
  return coalesce(t.issuer=d.issuer and t.generation=d.generation and t.digest is not null
    and t.expires_at>clock_timestamp() and d.expires_at>clock_timestamp()
    and (d.channel<>'sms' or exists(select 1 from reel_private.invitation_delivery_secret where invitation_id=d.invitation_id and generation=d.generation)),false);
end $$;

create or replace function reel_private.outbox_commit_local(
  p_id uuid,p_fence uuid,p_result text,p_retry_seconds integer
) returns boolean language plpgsql volatile set search_path = '' as $$
declare recipient_id uuid;
declare g reel_private.account_guard%rowtype;
declare o reel_private.outbox%rowtype;
declare delivery_allowed boolean;
begin
  if p_result is null or p_result not in ('accepted','unknown','transient','rejected')
      or p_retry_seconds is null or p_retry_seconds < 0 then
    raise sqlstate 'PT422' using message='VALIDATION_FAILED';
  end if;
  delivery_allowed:=reel_private.delivery_lock_current(p_id);
  select recipient into recipient_id from reel_private.outbox where id=p_id;
  if not found then return false; end if;
  select * into g from reel_private.account_guard where principal_id=recipient_id for share;
  select * into o from reel_private.outbox where id=p_id for update;
  if not coalesce(o.fence=p_fence and o.lease_until>clock_timestamp()
      and o.claim_xid<>pg_current_xact_id()
      and o.acked_at is null and o.committed_at is null,false) then return false; end if;
  if not delivery_allowed or not coalesce(g.epoch=o.recipient_epoch and not g.access_revoked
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


create or replace function reel_private.outbox_reauthorize(p_id uuid,p_fence uuid)
returns boolean language plpgsql volatile set search_path = '' as $$
declare recipient_id uuid;
declare g reel_private.account_guard%rowtype;
declare o reel_private.outbox%rowtype;
begin
  if not reel_private.delivery_lock_current(p_id) then return false; end if;
  select recipient into recipient_id from reel_private.outbox where id=p_id;
  if not found then return false; end if;
  select * into g from reel_private.account_guard where principal_id=recipient_id for share;
  select * into o from reel_private.outbox where id=p_id for update;
  return coalesce(o.fence=p_fence and o.lease_until>clock_timestamp()
    and o.claim_xid<>pg_current_xact_id()
    and o.acked_at is null and o.committed_at is null and g.epoch=o.recipient_epoch
    and not g.access_revoked and reel_private.account_capability(recipient_id)->>'profileAllowed'='true',false);
end $$;


revoke all on all tables in schema reel_private from public, anon, authenticated, service_role;
revoke execute on all functions in schema reel_private from public, anon, authenticated, service_role;
