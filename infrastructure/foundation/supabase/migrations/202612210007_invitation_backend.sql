-- R2-A invitation backend. Gate 2a isolated local implementation only.
-- Reuses R2-0 token, protected delivery intent, outbox and inbox primitives.
-- No real SMS/APNs/PASS/provider integration and no official Gate promotion.

-- Delivery attempts: same token generation may be resent. The R2-0 intent
-- identity gains an attempt dimension; existing rows are attempt 1.
alter table reel_private.invitation_delivery_intent
  add column attempt bigint not null default 1 check (attempt > 0);
do $$
declare constraint_name text;
begin
  select conname into constraint_name
  from pg_constraint
  where conrelid = 'reel_private.invitation_delivery_intent'::regclass
    and contype = 'u'
    and pg_get_constraintdef(oid) like '%channel%recipient_ref%invitation_id%generation%'
  limit 1;
  if constraint_name is not null then
    execute format('alter table reel_private.invitation_delivery_intent drop constraint %I', constraint_name);
  end if;
end $$;
create unique index invitation_delivery_intent_attempt_key
  on reel_private.invitation_delivery_intent(channel, recipient_ref, invitation_id, generation, attempt);
alter table reel_private.invitation_token
  add constraint invitation_token_id_issuer_key unique (invitation_id, issuer);

-- Local configuration only. PSD-07 rate-limit numbers and production key
-- custody remain undecided; these values must not be promoted as policy.
create table reel_private.formation_invitation_config (
  singleton boolean primary key default true check (singleton),
  secret_key_digest bytea check (secret_key_digest is null or octet_length(secret_key_digest) = 32),
  link_base text not null default 'reel://invite'
    check (length(link_base) between 1 and 200 and position('?' in link_base) = 0 and position('#' in link_base) = 0),
  updated_at timestamptz not null default clock_timestamp()
);
insert into reel_private.formation_invitation_config(singleton) values (true);

create table reel_private.formation_rate_config (
  scope text primary key,
  window_seconds integer not null check (window_seconds between 1 and 86400),
  max_attempts integer not null check (max_attempts > 0),
  updated_at timestamptz not null default clock_timestamp()
);
insert into reel_private.formation_rate_config(scope, window_seconds, max_attempts) values
  ('invite_preview_global', 60, 300),
  ('invite_respond_actor', 60, 60),
  ('invite_respond_global', 60, 600),
  ('invite_create_actor', 3600, 30),
  ('invite_phone_actor', 3600, 30),
  ('invite_manage_actor', 3600, 120);

create table reel_private.formation_rate_bucket (
  bucket_key bytea primary key check (octet_length(bucket_key) = 32),
  scope text not null,
  window_started_at timestamptz not null,
  attempts bigint not null check (attempts >= 0),
  updated_at timestamptz not null default clock_timestamp()
);
create index formation_rate_bucket_updated_idx
  on reel_private.formation_rate_bucket(updated_at);

-- R2-D owns the public block writer and cascade. R2-A only consumes this
-- private pair boundary; it is not an unconditional-allow placeholder.
create table reel_private.formation_block (
  blocker uuid not null references reel_private.user_account(id),
  blocked uuid not null references reel_private.user_account(id),
  created_at timestamptz not null default clock_timestamp(),
  primary key (blocker, blocked),
  check (blocker <> blocked)
);
create index formation_block_blocked_idx on reel_private.formation_block(blocked, blocker);

-- R2-B owns Team creation/dissolution. This registry is the pair-uniqueness
-- and active-team-count boundary consumed by R2-A and selection.
create table reel_private.formation_active_team_pair (
  account_low uuid not null references reel_private.user_account(id),
  account_high uuid not null references reel_private.user_account(id),
  team_id uuid not null unique,
  created_at timestamptz not null default clock_timestamp(),
  primary key (account_low, account_high),
  check (account_low < account_high)
);
create index formation_active_team_pair_high_idx
  on reel_private.formation_active_team_pair(account_high, account_low);

create table reel_private.invite_batch (
  id uuid primary key default gen_random_uuid(),
  inviter uuid not null references reel_private.user_account(id),
  kind text not null check (kind in ('link', 'phone')),
  state text not null default 'open' check (state in ('open', 'closed', 'cancelled')),
  revision bigint not null default 1 check (revision > 0),
  created_at timestamptz not null default clock_timestamp(),
  closed_at timestamptz,
  close_reason text check (close_reason in ('manual_close', 'cancelled', 'expired')),
  unique (id, inviter),
  check ((state = 'open') = (closed_at is null)),
  check ((state = 'open') = (close_reason is null))
);
create index invite_batch_inviter_created_idx
  on reel_private.invite_batch(inviter, created_at desc, id desc);

create table reel_private.invitation (
  id uuid primary key,
  batch_id uuid not null,
  inviter uuid not null,
  kind text not null check (kind in ('link', 'phone')),
  channel text not null check (channel in ('link_share', 'sms', 'member_push')),
  state text not null default 'open'
    check (state in ('open', 'accepted', 'declined', 'cancelled', 'expired', 'withdrawn', 'not_selected', 'selected')),
  revision bigint not null default 1 check (revision > 0),
  target_account uuid references reel_private.user_account(id),
  target_phone_digest bytea check (target_phone_digest is null or octet_length(target_phone_digest) = 32),
  target_ref uuid,
  dispatch_attempt bigint not null default 0 check (dispatch_attempt >= 0),
  last_dispatch_at timestamptz,
  resend_available_at timestamptz,
  expires_at timestamptz not null,
  created_at timestamptz not null default clock_timestamp(),
  responded_at timestamptz,
  terminal_at timestamptz,
  terminal_reason text,
  acceptance_id uuid,
  responded_token_digest bytea check (responded_token_digest is null or octet_length(responded_token_digest) = 32),
  unique (batch_id, id),
  foreign key (batch_id, inviter) references reel_private.invite_batch(id, inviter),
  foreign key (id, inviter) references reel_private.invitation_token(invitation_id, issuer),
  check (target_account is null or target_account <> inviter),
  check (
    (kind = 'link' and channel = 'link_share' and target_account is null
      and target_phone_digest is null and target_ref is null)
    or
    (kind = 'phone' and channel in ('sms', 'member_push')
      and target_phone_digest is not null and target_ref is not null)
  ),
  check (resend_available_at is null or last_dispatch_at is null or resend_available_at >= last_dispatch_at),
  check (state = 'open' or terminal_at is not null or state = 'accepted'),
  check (state <> 'accepted' or acceptance_id is not null)
);
create index invitation_batch_idx on reel_private.invitation(batch_id, created_at, id);
create index invitation_inviter_state_idx on reel_private.invitation(inviter, state, expires_at);
create unique index invitation_open_phone_key
  on reel_private.invitation(inviter, target_phone_digest)
  where state = 'open' and target_phone_digest is not null;
create unique index invitation_open_target_key
  on reel_private.invitation(inviter, target_account)
  where state = 'open' and target_account is not null;
create unique index invitation_responded_token_key
  on reel_private.invitation(responded_token_digest)
  where responded_token_digest is not null;

create table reel_private.invite_acceptance (
  id uuid primary key default gen_random_uuid(),
  batch_id uuid not null,
  invitation_id uuid not null unique,
  inviter uuid not null,
  accepter uuid not null references reel_private.user_account(id),
  state text not null
    check (state in ('waiting', 'declined', 'withdrawn', 'expired', 'not_selected', 'selected')),
  revision bigint not null default 1 check (revision > 0),
  responded_at timestamptz not null default clock_timestamp(),
  wait_expires_at timestamptz,
  terminal_at timestamptz,
  terminal_reason text,
  selected_team_id uuid,
  unique (batch_id, id),
  foreign key (batch_id, invitation_id) references reel_private.invitation(batch_id, id),
  foreign key (batch_id, inviter) references reel_private.invite_batch(id, inviter),
  check (inviter <> accepter),
  check (state <> 'waiting' or wait_expires_at is not null),
  check (state <> 'declined' or wait_expires_at is null),
  check (state <> 'selected' or selected_team_id is not null),
  check (state in ('waiting', 'selected') or terminal_at is not null)
);
create index invite_acceptance_batch_idx
  on reel_private.invite_acceptance(batch_id, responded_at, id);
create index invite_acceptance_accepter_idx
  on reel_private.invite_acceptance(accepter, state, wait_expires_at);
create unique index invite_acceptance_waiting_pair_key
  on reel_private.invite_acceptance(inviter, accepter)
  where state = 'waiting';
alter table reel_private.invitation
  add constraint invitation_acceptance_fk
  foreign key (acceptance_id) references reel_private.invite_acceptance(id)
  deferrable initially deferred;

alter table reel_private.formation_invitation_config enable row level security;
alter table reel_private.formation_rate_config enable row level security;
alter table reel_private.formation_rate_bucket enable row level security;
alter table reel_private.formation_block enable row level security;
alter table reel_private.formation_active_team_pair enable row level security;
alter table reel_private.invite_batch enable row level security;
alter table reel_private.invitation enable row level security;
alter table reel_private.invite_acceptance enable row level security;

create function reel_private.formation_error_envelope(
  p_code text, p_status integer, p_retry_after_seconds integer default null
) returns jsonb language plpgsql volatile set search_path = '' as $$
declare v_error jsonb;
begin
  perform set_config('response.status', p_status::text, true);
  v_error := jsonb_build_object('code', p_code, 'message', p_code);
  if p_retry_after_seconds is not null then
    v_error := v_error || jsonb_build_object('retryAfterSeconds', greatest(p_retry_after_seconds, 1));
  end if;
  return jsonb_build_object('error', v_error);
end $$;

create function reel_private.formation_actor_account() returns uuid
language plpgsql volatile set search_path = '' as $$
declare v_subject uuid := reel_private.live_subject();
declare v_account uuid;
begin
  select i.account_id into v_account
  from reel_private.auth_identity i where i.auth_user_id = v_subject;
  if not found then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  return v_account;
end $$;

create function reel_private.formation_advisory_inviter(p_inviter uuid) returns void
language sql volatile set search_path = '' as $$
  select pg_advisory_xact_lock(hashtextextended('formation-inviter:' || p_inviter::text, 0));
$$;

create function reel_private.formation_lock_guards(p_accounts uuid[], p_exclusive boolean)
returns void language plpgsql volatile set search_path = '' as $$
declare v_account uuid;
declare v_expected integer;
begin
  if p_accounts is null or exists (select 1 from unnest(p_accounts) x where x is null) then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  select count(distinct x) into v_expected from unnest(p_accounts) x;
  if v_expected = 0 then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  for v_account in select distinct x from unnest(p_accounts) x order by x loop
    if p_exclusive then
      perform 1 from reel_private.account_guard where principal_id = v_account for update;
    else
      perform 1 from reel_private.account_guard where principal_id = v_account for share;
    end if;
    if not found then
      raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
    end if;
  end loop;
end $$;

create function reel_private.formation_allowed(p_account uuid) returns boolean
language sql stable set search_path = '' as $$
  select coalesce(reel_private.account_capability(p_account)->>'formationAllowed' = 'true', false);
$$;

create function reel_private.formation_require_formation(p_account uuid) returns void
language plpgsql volatile set search_path = '' as $$
declare v_capability jsonb := reel_private.account_capability(p_account);
declare v_revoked boolean;
begin
  select g.access_revoked into v_revoked
  from reel_private.account_guard g where g.principal_id = p_account;
  if not found or v_capability is null or v_revoked then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  if v_capability->>'accountState' <> 'normal' then
    raise sqlstate 'PT403' using message = 'ACCOUNT_RESTRICTED';
  end if;
  if v_capability->>'registrationComplete' <> 'true' then
    raise sqlstate 'PT403' using message = 'REGISTRATION_INCOMPLETE';
  end if;
  if v_capability->>'formationAllowed' <> 'true' then
    raise sqlstate 'PT403' using message = 'FORBIDDEN';
  end if;
end $$;

create function reel_private.formation_pair_blocked(p_a uuid, p_b uuid) returns boolean
language sql stable set search_path = '' as $$
  select p_a is not null and p_b is not null and exists (
    select 1 from reel_private.formation_block b
    where (b.blocker = p_a and b.blocked = p_b)
       or (b.blocker = p_b and b.blocked = p_a)
  );
$$;

create function reel_private.formation_same_active_team(p_a uuid, p_b uuid) returns boolean
language sql stable set search_path = '' as $$
  select p_a is not null and p_b is not null and exists (
    select 1 from reel_private.formation_active_team_pair t
    where t.account_low = least(p_a, p_b) and t.account_high = greatest(p_a, p_b)
  );
$$;

create function reel_private.formation_active_team_count(p_account uuid) returns bigint
language sql stable set search_path = '' as $$
  select count(*) from reel_private.formation_active_team_pair t
  where t.account_low = p_account or t.account_high = p_account;
$$;

create function reel_private.formation_limit_warning(p_account uuid) returns jsonb
language plpgsql stable set search_path = '' as $$
declare v_count bigint := reel_private.formation_active_team_count(p_account);
begin
  if v_count >= 4 then
    return jsonb_build_object('limit', 4, 'activeTeamCount', v_count);
  end if;
  return null;
end $$;

create function reel_private.formation_rate_subject(p_value text) returns bytea
language sql immutable set search_path = '' as $$
  select extensions.digest(convert_to(p_value, 'UTF8'), 'sha256');
$$;

create function reel_private.formation_rate_consume(p_scope text, p_subject_digest bytea)
returns jsonb language plpgsql volatile set search_path = '' as $$
declare v_config reel_private.formation_rate_config%rowtype;
declare v_now timestamptz := clock_timestamp();
declare v_bucket_key bytea;
declare v_attempts bigint;
declare v_window_started timestamptz;
begin
  select * into v_config from reel_private.formation_rate_config where scope = p_scope;
  if not found or p_subject_digest is null or octet_length(p_subject_digest) <> 32 then
    return jsonb_build_object('allowed', false, 'retryAfterSeconds', 60);
  end if;
  v_bucket_key := extensions.digest(
    convert_to(p_scope || ':' || encode(p_subject_digest, 'hex'), 'UTF8'), 'sha256');
  insert into reel_private.formation_rate_bucket(
    bucket_key, scope, window_started_at, attempts, updated_at)
  values (v_bucket_key, p_scope, v_now, 1, v_now)
  on conflict (bucket_key) do update set
    window_started_at = case
      when reel_private.formation_rate_bucket.window_started_at
           + make_interval(secs => v_config.window_seconds) <= v_now then v_now
      else reel_private.formation_rate_bucket.window_started_at end,
    attempts = case
      when reel_private.formation_rate_bucket.window_started_at
           + make_interval(secs => v_config.window_seconds) <= v_now then 1
      else least(reel_private.formation_rate_bucket.attempts + 1, v_config.max_attempts + 1) end,
    updated_at = v_now
  returning attempts, window_started_at into v_attempts, v_window_started;
  return jsonb_build_object(
    'allowed', v_attempts <= v_config.max_attempts,
    'retryAfterSeconds', greatest(1, ceil(extract(epoch from
      (v_window_started + make_interval(secs => v_config.window_seconds) - v_now)))::integer)
  );
end $$;

create function reel_private.formation_rate_purge_expired() returns bigint
language plpgsql volatile set search_path = '' as $$
declare v_count bigint;
begin
  delete from reel_private.formation_rate_bucket b
  using reel_private.formation_rate_config c
  where c.scope = b.scope
    and b.window_started_at + make_interval(secs => c.window_seconds) <= clock_timestamp();
  get diagnostics v_count = row_count;
  return v_count;
end $$;

create function reel_private.formation_secret_key_valid(p_key text) returns boolean
language sql stable set search_path = '' as $$
  select p_key is not null and p_key ~ '^[0-9a-f]{64}$' and exists (
    select 1 from reel_private.formation_invitation_config c
    where c.singleton
      and c.secret_key_digest = extensions.digest(convert_to(p_key, 'UTF8'), 'sha256')
  );
$$;

create function reel_private.formation_require_secret_key(p_key text) returns void
language plpgsql volatile set search_path = '' as $$
begin
  if not reel_private.formation_secret_key_valid(p_key) then
    raise sqlstate 'PT503' using message = 'PROVIDER_UNAVAILABLE';
  end if;
end $$;

create function reel_private.formation_link_url(p_token text) returns text
language plpgsql stable set search_path = '' as $$
declare v_base text;
begin
  if p_token is null or p_token !~ '^[0-9a-f]{64}$' then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  select link_base into v_base from reel_private.formation_invitation_config where singleton;
  return coalesce(v_base, 'reel://invite') || '#invite_token=' || p_token;
end $$;

create function reel_private.formation_phone_normalize(p_phone text) returns text
language plpgsql immutable set search_path = '' as $$
declare v_phone text;
begin
  if p_phone is null or length(p_phone) > 32 then return null; end if;
  v_phone := regexp_replace(btrim(p_phone), '[[:space:]().-]', '', 'g');
  if v_phone like '00%' then
    v_phone := '+' || substr(v_phone, 3);
  elsif v_phone ~ '^01[016789][0-9]{7,8}$' then
    v_phone := '+82' || substr(v_phone, 2);
  end if;
  if v_phone !~ '^\+[1-9][0-9]{6,14}$' then return null; end if;
  return v_phone;
end $$;

create function reel_private.formation_phone_digest(p_phone text, p_key text) returns bytea
language sql immutable set search_path = '' as $$
  select extensions.hmac(convert_to(p_phone, 'UTF8'), convert_to(p_key, 'UTF8'), 'sha256');
$$;

create function reel_private.formation_member_for_phone(p_phone text) returns uuid
language sql stable set search_path = '' as $$
  select i.account_id
  from auth.users u
  join reel_private.auth_identity i on i.auth_user_id = u.id
  where u.phone in (substr(p_phone, 2), p_phone)
    and u.phone_confirmed_at is not null
  limit 1;
$$;

create function reel_private.formation_profile_summary(
  p_viewer uuid, p_subject uuid, p_stage text
) returns jsonb language plpgsql stable set search_path = '' as $$
declare v_nickname text;
declare v_photo uuid;
declare v_pass text;
declare v_age integer;
declare v_gender text;
declare v_result jsonb;
begin
  if p_subject is null or not reel_private.formation_allowed(p_subject)
     or (p_viewer is not null and p_viewer <> p_subject
         and reel_private.formation_pair_blocked(p_viewer, p_subject)) then
    if p_stage = 'preview' then return null; end if;
    return jsonb_build_object('nickname', null, 'photoRef', null);
  end if;
  select p.nickname, a.pass_status, a.verified_age, a.verified_gender
    into v_nickname, v_pass, v_age, v_gender
  from reel_private.user_account a
  left join reel_private.profile p on p.account_id = a.id
  where a.id = p_subject;
  if p_stage = 'preview' then
    if v_nickname is null then return null; end if;
    return jsonb_build_object('nickname', v_nickname);
  end if;
  if p_stage = 'terminal' then
    return jsonb_build_object('nickname', v_nickname, 'photoRef', null);
  end if;
  select m.id into v_photo
  from reel_private.media_asset m
  where m.account_id = p_subject and m.state = 'active'
    and reel_private.has_valid_profile_photo(p_subject)
  limit 1;
  v_result := jsonb_build_object('nickname', v_nickname, 'photoRef', v_photo);
  if v_pass = 'verified' and v_age is not null then
    v_result := v_result || jsonb_build_object('age', v_age);
  end if;
  if v_pass = 'verified' and v_gender is not null then
    v_result := v_result || jsonb_build_object('gender', v_gender);
  end if;
  return v_result;
end $$;

create function reel_private.formation_dispatch_state(p_invitation uuid) returns text
language plpgsql stable set search_path = '' as $$
declare v_outcome text;
declare v_deadletter timestamptz;
begin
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

create function reel_private.formation_invitation_projection(p_invitation uuid)
returns jsonb language plpgsql stable set search_path = '' as $$
declare v_i reel_private.invitation%rowtype;
declare v_acceptance_state text;
declare v_wait_expires timestamptz;
declare v_state text;
begin
  select * into v_i from reel_private.invitation where id = p_invitation;
  if not found then return null; end if;
  if v_i.acceptance_id is not null then
    select a.state, a.wait_expires_at into v_acceptance_state, v_wait_expires
    from reel_private.invite_acceptance a where a.id = v_i.acceptance_id;
  end if;
  v_state := case
    when v_i.state = 'open' and v_i.expires_at <= clock_timestamp() then 'expired'
    when v_i.state = 'accepted' and v_acceptance_state = 'waiting'
      and v_wait_expires <= clock_timestamp() then 'expired'
    else v_i.state end;
  return jsonb_build_object(
    'inviteBatchId', v_i.batch_id,
    'invitationId', v_i.id,
    'kind', v_i.kind,
    'revision', v_i.revision,
    'state', v_state,
    'targetRef', v_i.target_ref,
    'expiresAt', v_i.expires_at,
    'dispatchState', reel_private.formation_dispatch_state(v_i.id),
    'dispatchAttempt', v_i.dispatch_attempt,
    'resendAvailableAt', v_i.resend_available_at,
    'acceptanceId', v_i.acceptance_id,
    'createdAt', v_i.created_at,
    'respondedAt', v_i.responded_at
  );
end $$;

create function reel_private.formation_phone_invitation_projection(
  p_invitation uuid
) returns jsonb language plpgsql stable set search_path = '' as $$
declare v_result jsonb := reel_private.formation_invitation_projection(p_invitation);
begin
  if v_result is null then return null; end if;
  return v_result || jsonb_build_object(
    'state', 'open',
    'dispatchState', 'queued',
    'dispatchAttempt', 1,
    'acceptanceId', null,
    'respondedAt', null);
end $$;

create function reel_private.formation_batch_projection(
  p_batch uuid, p_include_invitations boolean default true
) returns jsonb language plpgsql stable set search_path = '' as $$
declare v_b reel_private.invite_batch%rowtype;
declare v_state text;
declare v_invitations jsonb := '[]'::jsonb;
declare v_acceptances bigint;
declare v_waiting bigint;
declare v_expires timestamptz;
begin
  select * into v_b from reel_private.invite_batch where id = p_batch;
  if not found then return null; end if;
  select count(*) into v_acceptances
  from reel_private.invite_acceptance a where a.batch_id = p_batch;
  select count(*) into v_waiting
  from reel_private.invite_acceptance a
  where a.batch_id = p_batch and a.state = 'waiting'
    and a.wait_expires_at > clock_timestamp();
  select greatest(
      (select max(i.expires_at) from reel_private.invitation i where i.batch_id = p_batch),
      (select max(a.wait_expires_at) from reel_private.invite_acceptance a where a.batch_id = p_batch)
    ) into v_expires;
  v_state := case
    when v_b.state <> 'open' then v_b.state
    when exists (
      select 1 from reel_private.invitation i
      where i.batch_id = p_batch and i.state = 'open' and i.expires_at > clock_timestamp()
    ) or exists (
      select 1 from reel_private.invite_acceptance a
      where a.batch_id = p_batch and a.state = 'waiting'
        and a.wait_expires_at > clock_timestamp()
    ) then 'open'
    when exists (
      select 1 from reel_private.invitation i
      where i.batch_id = p_batch
        and (i.state = 'expired' or (i.state = 'open' and i.expires_at <= clock_timestamp()))
    ) or exists (
      select 1 from reel_private.invite_acceptance a
      where a.batch_id = p_batch
        and (a.state = 'expired'
          or (a.state = 'waiting' and a.wait_expires_at <= clock_timestamp()))
    ) then 'expired'
    else 'closed' end;
  if p_include_invitations then
    select coalesce(jsonb_agg(
      reel_private.formation_invitation_projection(i.id)
      order by i.created_at, i.id), '[]'::jsonb)
    into v_invitations
    from reel_private.invitation i where i.batch_id = p_batch;
  end if;
  return jsonb_build_object(
    'inviteBatchId', v_b.id,
    'kind', v_b.kind,
    'state', v_state,
    'revision', v_b.revision,
    'invitations', v_invitations,
    'acceptancesCount', v_acceptances,
    'waitingAcceptancesCount', v_waiting,
    'expiresAt', v_expires,
    'createdAt', v_b.created_at,
    'closedAt', v_b.closed_at
  );
end $$;

create function reel_private.formation_acceptance_projection(
  p_acceptance uuid, p_viewer uuid
) returns jsonb language plpgsql stable set search_path = '' as $$
declare v_a reel_private.invite_acceptance%rowtype;
declare v_state text;
declare v_stage text;
declare v_inviter_summary jsonb;
declare v_accepter_summary jsonb;
begin
  select * into v_a from reel_private.invite_acceptance where id = p_acceptance;
  if not found then return null; end if;
  v_state := case
    when v_a.state = 'waiting' and v_a.wait_expires_at <= clock_timestamp()
      then 'expired' else v_a.state end;
  v_stage := case
    when v_state = 'waiting' then 'waiting'
    when v_state = 'selected' and exists (
      select 1 from reel_private.formation_active_team_pair t
      where t.team_id = v_a.selected_team_id
        and t.account_low = least(v_a.inviter, v_a.accepter)
        and t.account_high = greatest(v_a.inviter, v_a.accepter)
    ) then 'waiting'
    else 'terminal' end;
  v_inviter_summary := reel_private.formation_profile_summary(p_viewer, v_a.inviter, v_stage);
  v_accepter_summary := reel_private.formation_profile_summary(p_viewer, v_a.accepter, v_stage);
  return jsonb_build_object(
    'acceptanceId', v_a.id,
    'inviteBatchId', v_a.batch_id,
    'invitationId', v_a.invitation_id,
    'state', v_state,
    'revision', v_a.revision,
    'respondedAt', v_a.responded_at,
    'waitExpiresAt', v_a.wait_expires_at,
    'terminalAt', v_a.terminal_at,
    'teamId', v_a.selected_team_id,
    'inviterProfileSummary', v_inviter_summary,
    'accepterProfileSummary', v_accepter_summary,
    'counterpartyProfileSummary', case
      when p_viewer = v_a.inviter then v_accepter_summary
      when p_viewer = v_a.accepter then v_inviter_summary
      else jsonb_build_object('nickname', null, 'photoRef', null) end
  );
end $$;

create function reel_private.formation_notify(
  p_recipient uuid, p_event_type text, p_aggregate uuid, p_revision bigint,
  p_destination_kind text, p_destination uuid
) returns uuid language plpgsql volatile set search_path = '' as $$
declare v_event uuid;
begin
  if exists (
    select 1 from reel_private.account_guard
    where principal_id = p_recipient and access_revoked
  ) then
    return null;
  end if;
  v_event := reel_private.outbox_enqueue(p_event_type, p_aggregate, p_revision, p_recipient);
  perform reel_private.inbox_project(v_event, p_recipient, p_destination_kind, p_destination);
  return v_event;
end $$;

create function reel_private.formation_revoke_invitation_inbox(p_invitation uuid)
returns void language sql volatile set search_path = '' as $$
  update reel_private.local_inbox
  set revoked_at = coalesce(revoked_at, clock_timestamp())
  where destination_kind = 'invitation' and destination_id = p_invitation
    and revoked_at is null;
$$;

create function reel_private.formation_operation_record(
  p_action text, p_target uuid, p_key uuid
) returns void language sql volatile set search_path = '' as $$
  insert into reel_private.operation(action, target_id, operation_id)
  values (p_action, p_target, p_key) on conflict do nothing;
$$;

-- Caller holds inviter advisory, complete sorted guards, batch and invitation.
create function reel_private.formation_expire_invitation(p_invitation uuid)
returns boolean language plpgsql volatile set search_path = '' as $$
declare v_i reel_private.invitation%rowtype;
begin
  select * into v_i from reel_private.invitation where id = p_invitation;
  if not found or v_i.state <> 'open' or v_i.expires_at > clock_timestamp() then
    return false;
  end if;
  update reel_private.invitation
  set state = 'expired', terminal_at = v_i.expires_at,
      terminal_reason = 'expired', revision = revision + 1
  where id = p_invitation;
  update reel_private.invite_batch set revision = revision + 1 where id = v_i.batch_id;
  delete from reel_private.invitation_delivery_secret where invitation_id = p_invitation;
  perform reel_private.formation_revoke_invitation_inbox(p_invitation);
  return true;
end $$;

-- Duplicate-waiting invitations point at the original acceptance. Every
-- terminal acceptance transition must close all of those invitations too.
create function reel_private.formation_propagate_acceptance_terminal(
  p_acceptance uuid, p_state text, p_reason text, p_terminal_at timestamptz
) returns void language plpgsql volatile set search_path = '' as $$
declare r record;
begin
  for r in
    update reel_private.invitation
    set state = p_state, terminal_at = p_terminal_at,
        terminal_reason = p_reason, revision = revision + 1
    where acceptance_id = p_acceptance and state = 'accepted'
    returning id, batch_id
  loop
    update reel_private.invite_batch
    set revision = revision + 1 where id = r.batch_id;
    perform reel_private.formation_revoke_invitation_inbox(r.id);
  end loop;
end $$;

-- Caller holds inviter advisory, complete sorted guards, batch, acceptance
-- and invitation. Expiry is the one unselected notice for this acceptance.
create function reel_private.formation_expire_acceptance(p_acceptance uuid)
returns boolean language plpgsql volatile set search_path = '' as $$
declare v_a reel_private.invite_acceptance%rowtype;
declare v_revision bigint;
begin
  select * into v_a from reel_private.invite_acceptance where id = p_acceptance;
  if not found or v_a.state <> 'waiting' or v_a.wait_expires_at > clock_timestamp() then
    return false;
  end if;
  update reel_private.invite_acceptance
  set state = 'expired', terminal_at = v_a.wait_expires_at,
      terminal_reason = 'wait_expired', revision = revision + 1
  where id = p_acceptance returning revision into v_revision;
  perform reel_private.formation_propagate_acceptance_terminal(
    v_a.id, 'expired', 'wait_expired', v_a.wait_expires_at);
  perform reel_private.formation_notify(
    v_a.accepter, 'formation.invitation.not_selected', v_a.id, v_revision,
    'invitation_batch', v_a.batch_id);
  return true;
end $$;

-- Caller holds inviter advisory, all participant guards, batch, invitations,
-- acceptances and token rows. First acceptance/selection never calls this.
create function reel_private.formation_close_batch_internal(
  p_batch uuid, p_state text, p_reason text
) returns boolean language plpgsql volatile set search_path = '' as $$
declare v_b reel_private.invite_batch%rowtype;
declare v_a reel_private.invite_acceptance%rowtype;
declare v_i reel_private.invitation%rowtype;
declare v_revision bigint;
declare v_now timestamptz := clock_timestamp();
begin
  select * into v_b from reel_private.invite_batch where id = p_batch;
  if not found or v_b.state <> 'open' then return false; end if;
  for v_a in
    select * from reel_private.invite_acceptance
    where batch_id = p_batch and state = 'waiting' order by id
  loop
    if v_a.wait_expires_at <= v_now then
      perform reel_private.formation_expire_acceptance(v_a.id);
    else
      update reel_private.invite_acceptance
      set state = 'not_selected', terminal_at = v_now,
          terminal_reason = p_reason, revision = revision + 1
      where id = v_a.id returning revision into v_revision;
      perform reel_private.formation_propagate_acceptance_terminal(
        v_a.id, 'not_selected', p_reason, v_now);
      perform reel_private.formation_notify(
        v_a.accepter, 'formation.invitation.not_selected', v_a.id, v_revision,
        'invitation_batch', p_batch);
    end if;
  end loop;
  for v_i in
    select * from reel_private.invitation
    where batch_id = p_batch and state = 'open' order by id
  loop
    if v_i.expires_at <= v_now then
      perform reel_private.formation_expire_invitation(v_i.id);
    else
      perform reel_private.invitation_token_cancel(v_i.id, v_i.inviter);
      update reel_private.invitation
      set state = 'cancelled', terminal_at = v_now,
          terminal_reason = p_reason, revision = revision + 1
      where id = v_i.id;
      perform reel_private.formation_revoke_invitation_inbox(v_i.id);
    end if;
  end loop;
  update reel_private.invite_batch
  set state = p_state, closed_at = v_now, close_reason = p_reason,
      revision = revision + 1
  where id = p_batch;
  return true;
end $$;

create function reel_private.formation_delivery_enqueue_attempt(
  p_invitation uuid, p_issuer uuid, p_channel text,
  p_recipient_ref uuid, p_attempt bigint
) returns uuid language plpgsql volatile set search_path = '' as $$
declare v_i reel_private.invitation%rowtype;
declare v_batch_state text;
declare v_token reel_private.invitation_token%rowtype;
declare v_scope uuid;
declare v_epoch bigint;
declare v_event uuid;
declare v_revision bigint;
begin
  if p_attempt is null or p_attempt < 1 or p_attempt > 999999999
     or p_channel not in ('member_push', 'sms', 'link_share')
     or p_recipient_ref is null then
    return null;
  end if;
  select * into v_i from reel_private.invitation where id = p_invitation;
  if not found or v_i.inviter <> p_issuer or v_i.channel <> p_channel
     or v_i.state <> 'open' or v_i.expires_at <= clock_timestamp() then
    return null;
  end if;
  select state into v_batch_state from reel_private.invite_batch where id = v_i.batch_id;
  if v_batch_state <> 'open' then return null; end if;
  v_scope := case when p_channel = 'member_push' then v_i.target_account else p_issuer end;
  if v_scope is null or (p_channel = 'member_push' and p_recipient_ref <> v_i.target_account) then
    return null;
  end if;
  perform reel_private.formation_lock_guards(array[p_issuer, v_scope], false);
  select epoch into v_epoch from reel_private.account_guard
  where principal_id = p_issuer and not access_revoked;
  if not found or not reel_private.formation_allowed(p_issuer)
     or not coalesce(reel_private.account_capability(v_scope)->>'profileAllowed' = 'true', false)
     or (p_channel = 'member_push' and not reel_private.formation_allowed(v_scope))
     or (v_i.target_account is not null
         and reel_private.formation_pair_blocked(p_issuer, v_i.target_account)) then
    return null;
  end if;
  select * into v_token from reel_private.invitation_token
  where invitation_id = p_invitation and issuer = p_issuer for share;
  if not found or v_token.digest is null or v_token.expires_at <= clock_timestamp() then
    return null;
  end if;
  if p_channel in ('sms', 'link_share') and not exists (
    select 1 from reel_private.invitation_delivery_secret
    where invitation_id = p_invitation and generation = v_token.generation
  ) then
    return null;
  end if;
  v_revision := v_token.generation * 1000000000 + p_attempt;
  v_event := reel_private.outbox_enqueue(
    'formation.delivery.' || p_channel, p_invitation, v_revision, v_scope);
  insert into reel_private.invitation_delivery_intent(
    event_id, channel, recipient_ref, invitation_id, generation,
    expires_at, issuer, issuer_epoch, attempt)
  values (
    v_event, p_channel, p_recipient_ref, p_invitation, v_token.generation,
    v_token.expires_at, p_issuer, v_epoch, p_attempt)
  on conflict do nothing;
  if not exists (
    select 1 from reel_private.invitation_delivery_intent
    where event_id = v_event and channel = p_channel
      and recipient_ref = p_recipient_ref and invitation_id = p_invitation
      and generation = v_token.generation and attempt = p_attempt
  ) then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  return v_event;
end $$;

-- Caller holds inviter advisory and sorted participant guards. The raw token
-- in the returned private JSON is for the trusted response/worker boundary
-- only and must never be copied into receipt, outbox, inbox or logs.
create function reel_private.formation_create_invitation_internal(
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
  if p_dispatch then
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
       and not reel_private.inbox_project(v_event, p_target_account, 'invitation', v_id) then
      raise sqlstate 'PT409' using message = 'INVALID_STATE';
    end if;
  end if;
  return jsonb_build_object(
    'invitationId', v_id, 'token', v_token, 'expiresAt', v_expires);
end $$;

-- Shared explicit-response transition. Caller resolved the actor from the
-- live session, took the inviter advisory lock and locked actor+inviter
-- guards UPDATE in sorted order. This function then locks batch ->
-- invitation -> acceptance -> token -> receipt -> rate bucket -> outbox.
create function reel_private.formation_respond_internal(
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
  where invitation_id = p_invitation for update;
  select * into v_token from reel_private.invitation_token
  where invitation_id = p_invitation for update;

  if reel_private.formation_pair_blocked(v_i.inviter, p_actor) then
    return reel_private.formation_error_envelope('INVITE_INVALID', 404);
  end if;
  v_replay := reel_private.receipt_lookup(
    p_actor, 'invite_respond', p_invitation, p_key, p_canonical);
  if v_replay is not null then
    if v_a.id is not null then
      return jsonb_build_object('data',
        reel_private.formation_acceptance_projection(v_a.id, p_actor));
    end if;
    return jsonb_build_object('data',
      reel_private.formation_invitation_projection(p_invitation));
  end if;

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
        'invitation_batch', v_i.batch_id);
    elsif v_a.state <> 'withdrawn' and v_a.state <> 'expired' then
      raise sqlstate 'PT409' using message = 'INVALID_STATE';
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
          reel_private.formation_acceptance_projection(v_a.id, p_actor));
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
      raise sqlstate 'PT409' using message = 'INVITE_ALREADY_RESPONDED';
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
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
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

-- R2-B selection consumption contract. Caller holds inviter advisory,
-- sorted inviter+accepter guards UPDATE and the batch row, and creates the
-- Team row in the same transaction. This consumes exactly one waiting
-- acceptance; withdraw and selection serialize on guards + acceptance.
create function reel_private.formation_acceptance_consume_selection(
  p_batch uuid, p_acceptance uuid, p_inviter uuid,
  p_accepter uuid, p_team uuid
) returns jsonb language plpgsql volatile set search_path = '' as $$
declare v_a reel_private.invite_acceptance%rowtype;
declare v_batch_state text;
declare v_now timestamptz := clock_timestamp();
declare v_revision bigint;
begin
  if p_team is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  select state into v_batch_state from reel_private.invite_batch where id = p_batch;
  select * into v_a from reel_private.invite_acceptance
  where id = p_acceptance for update;
  if not found or v_a.batch_id <> p_batch or v_a.inviter <> p_inviter
     or v_a.accepter <> p_accepter then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  perform 1 from reel_private.invitation where id = v_a.invitation_id for update;
  perform 1 from reel_private.invitation_token
  where invitation_id = v_a.invitation_id for update;
  if v_batch_state <> 'open' or v_a.state <> 'waiting'
     or v_a.wait_expires_at <= v_now then
    raise sqlstate 'PT409' using message = 'INVALID_STATE';
  end if;
  if not reel_private.formation_allowed(p_inviter)
     or not reel_private.formation_allowed(p_accepter)
     or reel_private.formation_pair_blocked(p_inviter, p_accepter) then
    raise sqlstate 'PT403' using message = 'FORBIDDEN';
  end if;
  if reel_private.formation_same_active_team(p_inviter, p_accepter) then
    raise sqlstate 'PT409' using message = 'DUPLICATE_TEAM';
  end if;
  if reel_private.formation_active_team_count(p_inviter) >= 4
     or reel_private.formation_active_team_count(p_accepter) >= 4 then
    raise sqlstate 'PT409' using message = 'TEAM_LIMIT_REACHED';
  end if;
  insert into reel_private.formation_active_team_pair(
    account_low, account_high, team_id)
  values (least(p_inviter, p_accepter), greatest(p_inviter, p_accepter), p_team);
  update reel_private.invite_acceptance
  set state = 'selected', selected_team_id = p_team, revision = revision + 1
  where id = p_acceptance returning revision into v_revision;
  perform reel_private.formation_propagate_acceptance_terminal(
    p_acceptance, 'selected', 'selected', v_now);
  perform reel_private.formation_notify(
    p_accepter, 'formation.invitation.selected', p_acceptance, v_revision,
    'invitation_batch', p_batch);
  return reel_private.formation_acceptance_projection(p_acceptance, p_inviter);
end $$;

-- Trusted maintenance only; no public RPC. Best-effort per inviter so one
-- contended pair does not block expiry of unrelated invitations.
create function reel_private.formation_expire_due(p_limit integer default 100)
returns jsonb language plpgsql volatile set search_path = '' as $$
declare v_acceptances bigint := 0;
declare v_invitations bigint := 0;
declare r record;
begin
  if p_limit is null or p_limit < 1 or p_limit > 1000 then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  perform set_config('lock_timeout', '50ms', true);
  for r in
    select a.id, a.batch_id, a.invitation_id, a.inviter, a.accepter
    from reel_private.invite_acceptance a
    where a.state = 'waiting' and a.wait_expires_at <= clock_timestamp()
    order by a.inviter, a.wait_expires_at, a.id
    limit p_limit
  loop
    if not pg_try_advisory_xact_lock(
      hashtextextended('formation-inviter:' || r.inviter::text, 0)) then
      continue;
    end if;
    begin
      perform reel_private.formation_lock_guards(array[r.inviter, r.accepter], true);
      perform 1 from reel_private.invite_batch where id = r.batch_id for update;
      perform 1 from reel_private.invitation where id = r.invitation_id for update;
      perform 1 from reel_private.invite_acceptance where id = r.id for update;
      perform 1 from reel_private.invitation_token
      where invitation_id = r.invitation_id for update;
      if reel_private.formation_expire_acceptance(r.id) then
        v_acceptances := v_acceptances + 1;
      end if;
    exception when lock_not_available or deadlock_detected then
      null;
    end;
  end loop;
  for r in
    select i.id, i.batch_id, i.inviter, i.target_account
    from reel_private.invitation i
    where i.state = 'open' and i.expires_at <= clock_timestamp()
    order by i.inviter, i.expires_at, i.id
    limit p_limit
  loop
    if not pg_try_advisory_xact_lock(
      hashtextextended('formation-inviter:' || r.inviter::text, 0)) then
      continue;
    end if;
    begin
      perform reel_private.formation_lock_guards(
        case when r.target_account is null then array[r.inviter]
             else array[r.inviter, r.target_account] end, true);
      perform 1 from reel_private.invite_batch where id = r.batch_id for update;
      perform 1 from reel_private.invitation where id = r.id for update;
      perform 1 from reel_private.invitation_token
      where invitation_id = r.id for update;
      if reel_private.formation_expire_invitation(r.id) then
        v_invitations := v_invitations + 1;
      end if;
    exception when lock_not_available or deadlock_detected then
      null;
    end;
  end loop;
  perform reel_private.invitation_secret_purge_expired();
  perform reel_private.formation_rate_purge_expired();
  return jsonb_build_object(
    'expiredAcceptances', v_acceptances,
    'expiredInvitations', v_invitations);
end $$;

create function reel_private.formation_inbox_relation(
  p_actor uuid, p_kind text, p_destination uuid
) returns boolean language plpgsql stable set search_path = '' as $$
declare v_i reel_private.invitation%rowtype;
declare v_batch_state text;
begin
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
  elsif p_kind = 'invitation_batch' then
    return exists (
      select 1 from reel_private.invite_batch b
      where b.id = p_destination and b.inviter = p_actor
    ) or exists (
      select 1 from reel_private.invite_acceptance a
      where a.batch_id = p_destination and a.accepter = p_actor
    ) or exists (
      select 1 from reel_private.invitation i
      join reel_private.invite_acceptance a on a.id = i.acceptance_id
      where i.batch_id = p_destination and a.accepter = p_actor
    );
  end if;
  return false;
end $$;

-- Extend the R2-0 worker authorization with current domain state. Token-only
-- primitive fixtures without a domain invitation retain R2-0 behavior.
create or replace function reel_private.delivery_lock_current(p_event uuid)
returns boolean language plpgsql volatile set search_path = '' as $$
declare o reel_private.outbox%rowtype;
declare d reel_private.invitation_delivery_intent%rowtype;
declare t reel_private.invitation_token%rowtype;
declare i reel_private.invitation%rowtype;
declare v_batch_state text;
begin
  select * into o from reel_private.outbox where id = p_event;
  if not found then return false; end if;
  if o.event_type not like 'formation.delivery.%' then return true; end if;
  select * into d from reel_private.invitation_delivery_intent where event_id = p_event;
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
    select state into v_batch_state from reel_private.invite_batch where id = i.batch_id;
    if v_batch_state <> 'open' or i.state <> 'open'
       or i.expires_at <= clock_timestamp() or i.inviter <> d.issuer
       or i.channel <> d.channel
       or (d.channel = 'member_push'
           and (i.target_account is distinct from d.recipient_ref
                or o.recipient <> i.target_account
                or not reel_private.formation_allowed(i.target_account)))
       or (i.target_account is not null
           and (reel_private.formation_pair_blocked(i.inviter, i.target_account)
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
      where invitation_id = d.invitation_id and generation = d.generation)),
    false);
end $$;

-- TEAM-01. The secret key is injected only by the trusted Edge boundary;
-- the DB stores only its digest verifier. Receipt never stores the link.
create function public.invite_link_create(
  p_idempotency_key uuid, p_secret_key text
) returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_actor uuid;
declare v_replay jsonb;
declare v_rate jsonb;
declare v_batch uuid;
declare v_created jsonb;
declare v_invitation uuid;
declare v_result jsonb;
declare v_warning jsonb;
begin
  if p_idempotency_key is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  perform reel_private.formation_advisory_inviter(v_actor);
  perform reel_private.formation_lock_guards(array[v_actor], true);
  perform reel_private.formation_require_formation(v_actor);
  perform reel_private.formation_require_secret_key(p_secret_key);
  v_replay := reel_private.receipt_lookup(
    v_actor, 'invite_link_create', v_actor, p_idempotency_key, '{}');
  if v_replay is not null then
    v_batch := (v_replay->'data'->>'inviteBatchId')::uuid;
    v_invitation := (v_replay->'data'->>'invitationId')::uuid;
    perform 1 from reel_private.invite_batch
    where id = v_batch and inviter = v_actor for update;
    if not found then
      raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
    end if;
    perform 1 from reel_private.invitation
    where id = v_invitation and batch_id = v_batch for update;
    perform reel_private.formation_expire_invitation(v_invitation);
    v_result := reel_private.formation_invitation_projection(v_invitation)
      || jsonb_build_object(
        'linkUrl', null, 'linkAvailable', false, 'reissueRequired', true);
    v_warning := reel_private.formation_limit_warning(v_actor);
    if v_warning is not null then
      v_result := v_result || jsonb_build_object('limitWarning', v_warning);
    end if;
    return jsonb_build_object('data', v_result);
  end if;
  v_rate := reel_private.formation_rate_consume(
    'invite_create_actor',
    reel_private.formation_rate_subject('actor:' || v_actor::text));
  if not (v_rate->>'allowed')::boolean then
    return reel_private.formation_error_envelope(
      'RATE_LIMITED', 429, (v_rate->>'retryAfterSeconds')::integer);
  end if;
  insert into reel_private.invite_batch(inviter, kind)
  values (v_actor, 'link') returning id into v_batch;
  v_created := reel_private.formation_create_invitation_internal(
    v_batch, v_actor, 'link', 'link_share', null, null, null,
    null, p_secret_key, true);
  v_invitation := (v_created->>'invitationId')::uuid;
  v_result := reel_private.formation_invitation_projection(v_invitation)
    || jsonb_build_object(
      'linkUrl', reel_private.formation_link_url(v_created->>'token'),
      'linkAvailable', true, 'reissueRequired', false);
  v_warning := reel_private.formation_limit_warning(v_actor);
  if v_warning is not null then
    v_result := v_result || jsonb_build_object('limitWarning', v_warning);
  end if;
  perform reel_private.formation_operation_record(
    'invite_link_create', v_invitation, p_idempotency_key);
  perform reel_private.receipt_store(
    v_actor, 'invite_link_create', v_actor, p_idempotency_key, '{}',
    jsonb_build_object('data', jsonb_build_object(
      'inviteBatchId', v_batch, 'invitationId', v_invitation)));
  return jsonb_build_object('data', v_result);
end $$;

-- TEAM-02. Direct phone input only, at most five. The response shape does
-- not reveal membership or channel. Raw phone exists only in the encrypted
-- delivery secret; duplicate detection uses a keyed digest.
create function public.invite_send_phones(
  p_targets jsonb, p_idempotency_key uuid, p_secret_key text
) returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_actor uuid;
declare v_phones text[] := array[]::text[];
declare v_phone text;
declare v_item jsonb;
declare v_hints uuid[] := array[]::uuid[];
declare v_target uuid;
declare v_guards uuid[];
declare v_digests bytea[] := array[]::bytea[];
declare v_canonical text;
declare v_replay jsonb;
declare v_rate jsonb;
declare v_batch uuid;
declare v_top_batch uuid;
declare v_results jsonb := '[]'::jsonb;
declare v_receipt_results jsonb := '[]'::jsonb;
declare v_existing_invitation uuid;
declare v_existing_batch uuid;
declare v_existing_acceptance uuid;
declare v_channel text;
declare v_dispatch boolean;
declare v_target_state text;
declare v_created jsonb;
declare v_invitation uuid;
declare v_target_ref uuid;
declare v_warning jsonb;
declare v_index integer;
begin
  if p_idempotency_key is null or p_targets is null
     or jsonb_typeof(p_targets) <> 'array'
     or jsonb_array_length(p_targets) < 1
     or jsonb_array_length(p_targets) > 5 then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  for v_item in select value from jsonb_array_elements(p_targets) loop
    if jsonb_typeof(v_item) <> 'object'
       or (select count(*) from jsonb_object_keys(v_item)) <> 1
       or not (v_item ? 'phone_e164')
       or jsonb_typeof(v_item->'phone_e164') <> 'string' then
      raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
    end if;
    v_phone := reel_private.formation_phone_normalize(v_item->>'phone_e164');
    if v_phone is null or v_phone = any (v_phones) then
      raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
    end if;
    v_phones := array_append(v_phones, v_phone);
  end loop;

  v_actor := reel_private.formation_actor_account();
  foreach v_phone in array v_phones loop
    v_hints := array_append(
      v_hints, reel_private.formation_member_for_phone(v_phone));
  end loop;
  perform reel_private.formation_advisory_inviter(v_actor);
  select array_agg(distinct x) into v_guards
  from unnest(array[v_actor] || v_hints) x where x is not null;
  perform reel_private.formation_lock_guards(v_guards, true);
  perform reel_private.formation_require_formation(v_actor);
  perform reel_private.formation_require_secret_key(p_secret_key);
  foreach v_phone in array v_phones loop
    v_digests := array_append(
      v_digests, reel_private.formation_phone_digest(v_phone, p_secret_key));
  end loop;
  select jsonb_agg(encode(d, 'hex') order by ord)::text into v_canonical
  from unnest(v_digests) with ordinality as x(d, ord);
  v_replay := reel_private.receipt_lookup(
    v_actor, 'invite_send_phones', v_actor, p_idempotency_key, v_canonical);
  if v_replay is not null then
    v_top_batch := (v_replay->'data'->>'inviteBatchId')::uuid;
    for v_item in
      select value from jsonb_array_elements(v_replay->'data'->'results')
    loop
      v_existing_batch := (v_item->>'inviteBatchId')::uuid;
      v_invitation := (v_item->>'invitationId')::uuid;
      perform 1 from reel_private.invite_batch
      where id = v_existing_batch and inviter = v_actor for update;
      if not found then
        raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
      end if;
      perform 1 from reel_private.invitation
      where id = v_invitation and batch_id = v_existing_batch for update;
      perform reel_private.formation_expire_invitation(v_invitation);
      v_results := v_results || jsonb_build_array(
        reel_private.formation_phone_invitation_projection(v_invitation));
    end loop;
    v_warning := reel_private.formation_limit_warning(v_actor);
    return jsonb_build_object('data', jsonb_build_object(
      'inviteBatchId', v_top_batch, 'results', v_results)
      || case when v_warning is null then '{}'::jsonb
              else jsonb_build_object('limitWarning', v_warning) end);
  end if;

  for v_index in 1 .. array_length(v_phones, 1) loop
    if reel_private.formation_member_for_phone(v_phones[v_index])
       is distinct from v_hints[v_index] then
      raise sqlstate 'PT409' using message = 'INVALID_STATE';
    end if;
    if v_hints[v_index] = v_actor then
      raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
    end if;
  end loop;
  v_rate := reel_private.formation_rate_consume(
    'invite_phone_actor',
    reel_private.formation_rate_subject('actor:' || v_actor::text));
  if not (v_rate->>'allowed')::boolean then
    return reel_private.formation_error_envelope(
      'RATE_LIMITED', 429, (v_rate->>'retryAfterSeconds')::integer);
  end if;

  for v_index in 1 .. array_length(v_phones, 1) loop
    v_phone := v_phones[v_index];
    v_target := v_hints[v_index];
    v_existing_invitation := null;
    v_existing_batch := null;
    v_existing_acceptance := null;

    select i.id, i.batch_id into v_existing_invitation, v_existing_batch
    from reel_private.invitation i
    where i.inviter = v_actor and i.state = 'open'
      and (i.target_phone_digest = v_digests[v_index]
           or (v_target is not null and i.target_account = v_target))
    order by i.created_at, i.id
    limit 1;
    if v_existing_invitation is not null then
      perform 1 from reel_private.invite_batch
      where id = v_existing_batch for update;
      perform 1 from reel_private.invitation
      where id = v_existing_invitation for update;
      if reel_private.formation_expire_invitation(v_existing_invitation) then
        v_existing_invitation := null;
        v_existing_batch := null;
      end if;
    end if;

    if v_existing_invitation is null and v_target is not null then
      select a.id, a.invitation_id, a.batch_id
        into v_existing_acceptance, v_existing_invitation, v_existing_batch
      from reel_private.invite_acceptance a
      where a.inviter = v_actor and a.accepter = v_target
        and a.state = 'waiting'
      limit 1;
      if v_existing_acceptance is not null then
        perform 1 from reel_private.invite_batch
        where id = v_existing_batch for update;
        perform 1 from reel_private.invitation
        where id = v_existing_invitation for update;
        perform 1 from reel_private.invite_acceptance
        where id = v_existing_acceptance for update;
        if reel_private.formation_expire_acceptance(v_existing_acceptance) then
          v_existing_acceptance := null;
          v_existing_invitation := null;
          v_existing_batch := null;
        end if;
      end if;
    end if;

    if v_existing_invitation is not null then
      raise sqlstate 'PT409' using message = 'DUPLICATE_REQUEST';
    end if;

    if v_batch is null then
      insert into reel_private.invite_batch(inviter, kind)
      values (v_actor, 'phone') returning id into v_batch;
      v_top_batch := v_batch;
    end if;
    select account_state into v_target_state
    from reel_private.user_account where id = v_target;
    if v_target is not null
       and reel_private.formation_allowed(v_target)
       and not reel_private.formation_pair_blocked(v_actor, v_target)
       and not reel_private.formation_same_active_team(v_actor, v_target) then
      v_channel := 'member_push';
      v_dispatch := true;
    else
      v_channel := 'sms';
      v_dispatch := not (
        (v_target is not null
          and (reel_private.formation_pair_blocked(v_actor, v_target)
            or reel_private.formation_same_active_team(v_actor, v_target)))
        or coalesce(
          v_target_state in ('underage', 'deletion_pending'), false));
    end if;
    v_target_ref := gen_random_uuid();
    v_created := reel_private.formation_create_invitation_internal(
      v_batch, v_actor, 'phone', v_channel, v_target,
      v_digests[v_index], v_target_ref, v_phone, p_secret_key, v_dispatch);
    v_invitation := (v_created->>'invitationId')::uuid;
    v_results := v_results || jsonb_build_array(
      reel_private.formation_phone_invitation_projection(v_invitation));
    v_receipt_results := v_receipt_results || jsonb_build_array(
      jsonb_build_object(
        'inviteBatchId', v_batch, 'invitationId', v_invitation));
  end loop;

  if v_batch is not null then
    perform reel_private.formation_operation_record(
      'invite_send_phones', v_batch, p_idempotency_key);
  end if;
  perform reel_private.receipt_store(
    v_actor, 'invite_send_phones', v_actor, p_idempotency_key, v_canonical,
    jsonb_build_object('data', jsonb_build_object(
      'inviteBatchId', v_top_batch, 'results', v_receipt_results)));
  v_warning := reel_private.formation_limit_warning(v_actor);
  return jsonb_build_object('data', jsonb_build_object(
    'inviteBatchId', v_top_batch, 'results', v_results)
    || case when v_warning is null then '{}'::jsonb
            else jsonb_build_object('limitWarning', v_warning) end);
end $$;

-- TEAM-03. Anonymous preview is rate-limited before lookup and returns
-- nickname/state only. Invalid, cancelled, consumed, blocked and
-- unavailable-issuer invitations are indistinguishable.
create function public.invite_preview(p_invite_token text)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_rate jsonb;
declare v_digest bytea;
declare v_i reel_private.invitation%rowtype;
declare v_batch_state text;
declare v_summary jsonb;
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
  v_summary := reel_private.formation_profile_summary(null, v_i.inviter, 'preview');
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

-- TEAM-04 bearer-token explicit response. Link opening/signup never calls
-- this; accept binds the first explicit accepter and consumes the token.
create function public.invite_respond(
  p_invite_token text, p_action text, p_idempotency_key uuid
) returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_actor uuid;
declare v_digest bytea;
declare v_invitation uuid;
declare v_inviter uuid;
declare v_rate jsonb;
begin
  if p_idempotency_key is null
     or p_action not in ('accept', 'decline', 'withdraw') then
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

-- Member-push invitations are accepted by opaque invitation ID from the
-- authorized inbox; no token is placed in a push/inbox payload.
create function public.invite_respond_member(
  p_invitation_id uuid, p_action text, p_idempotency_key uuid
) returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_actor uuid;
declare v_inviter uuid;
declare v_target uuid;
begin
  if p_invitation_id is null or p_idempotency_key is null
     or p_action not in ('accept', 'decline') then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  select inviter, target_account into v_inviter, v_target
  from reel_private.invitation where id = p_invitation_id;
  if not found or v_target is distinct from v_actor then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  perform reel_private.formation_advisory_inviter(v_inviter);
  perform reel_private.formation_lock_guards(array[v_actor, v_inviter], true);
  perform reel_private.formation_require_formation(v_actor);
  return reel_private.formation_respond_internal(
    v_actor, p_invitation_id, p_action, p_idempotency_key,
    jsonb_build_array(p_action, 'member')::text, null, true);
end $$;

create function public.invite_withdraw(
  p_acceptance_id uuid, p_idempotency_key uuid
) returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_actor uuid;
declare v_inviter uuid;
declare v_accepter uuid;
declare v_invitation uuid;
begin
  if p_acceptance_id is null or p_idempotency_key is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  select inviter, accepter, invitation_id
    into v_inviter, v_accepter, v_invitation
  from reel_private.invite_acceptance where id = p_acceptance_id;
  if not found or v_accepter <> v_actor then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  perform reel_private.formation_advisory_inviter(v_inviter);
  perform reel_private.formation_lock_guards(array[v_actor, v_inviter], true);
  perform reel_private.formation_require_formation(v_actor);
  return reel_private.formation_respond_internal(
    v_actor, v_invitation, 'withdraw', p_idempotency_key,
    jsonb_build_array('withdraw', p_acceptance_id)::text, null, true);
end $$;

-- TEAM-05 list. Only the inviter's own batches are visible.
create function public.invite_batches(
  p_invite_batch_id uuid default null, p_limit integer default 50
) returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_actor uuid;
declare v_limit integer := least(greatest(coalesce(p_limit, 50), 1), 100);
declare v_batches jsonb;
begin
  v_actor := reel_private.formation_actor_account();
  perform reel_private.formation_lock_guards(array[v_actor], false);
  perform reel_private.formation_require_formation(v_actor);
  if p_invite_batch_id is not null and not exists (
    select 1 from reel_private.invite_batch
    where id = p_invite_batch_id and inviter = v_actor
  ) then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  perform 1 from reel_private.invite_batch b
  where b.inviter = v_actor
    and (p_invite_batch_id is null or b.id = p_invite_batch_id)
  order by b.created_at desc, b.id desc
  limit v_limit
  for share;
  select coalesce(jsonb_agg(
    reel_private.formation_batch_projection(b.id, true)
    order by b.created_at desc, b.id desc), '[]'::jsonb)
  into v_batches
  from (
    select id, created_at from reel_private.invite_batch
    where inviter = v_actor
      and (p_invite_batch_id is null or id = p_invite_batch_id)
    order by created_at desc, id desc
    limit v_limit
  ) b;
  return jsonb_build_object('data', jsonb_build_object('batches', v_batches));
end $$;

-- TEAM-05 management. Individual cancel never ends a selection wait;
-- batch close/cancel ends waits and sends one unselected notice each.
-- Resend keeps generation/link; reissue rotates immediately.
create function public.invite_manage(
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
     or p_action not in (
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

-- TEAM-06. Inviter-only accepter list with stage-limited disclosure.
create function public.invite_acceptances(p_invite_batch_id uuid)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_actor uuid;
declare v_accounts uuid[];
declare v_acceptances jsonb;
declare r record;
begin
  if p_invite_batch_id is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  if not exists (
    select 1 from reel_private.invite_batch
    where id = p_invite_batch_id and inviter = v_actor
  ) then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  perform reel_private.formation_advisory_inviter(v_actor);
  select array_agg(distinct x) into v_accounts from (
    select v_actor as x
    union select accepter from reel_private.invite_acceptance
      where batch_id = p_invite_batch_id
  ) s;
  perform reel_private.formation_lock_guards(v_accounts, true);
  perform reel_private.formation_require_formation(v_actor);
  perform 1 from reel_private.invite_batch
  where id = p_invite_batch_id for update;
  perform 1 from reel_private.invitation
  where batch_id = p_invite_batch_id order by id for update;
  perform 1 from reel_private.invite_acceptance
  where batch_id = p_invite_batch_id order by id for update;
  perform 1 from reel_private.invitation_token t
  join reel_private.invitation i on i.id = t.invitation_id
  where i.batch_id = p_invite_batch_id
  order by t.invitation_id for update of t;
  for r in
    select id from reel_private.invite_acceptance
    where batch_id = p_invite_batch_id and state = 'waiting'
      and wait_expires_at <= clock_timestamp()
    order by id
  loop
    perform reel_private.formation_expire_acceptance(r.id);
  end loop;
  select coalesce(jsonb_agg(
    reel_private.formation_acceptance_projection(a.id, v_actor)
    order by a.responded_at, a.id), '[]'::jsonb)
  into v_acceptances
  from reel_private.invite_acceptance a
  where a.batch_id = p_invite_batch_id;
  return jsonb_build_object('data',
    jsonb_build_object('acceptances', v_acceptances));
end $$;

-- TEAM-08. Accepter-only selection-wait status.
create function public.invite_wait_status(p_invite_batch_id uuid)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_actor uuid;
declare v_acceptance uuid;
declare v_inviter uuid;
declare v_invitation uuid;
begin
  if p_invite_batch_id is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  select a.id, a.inviter, a.invitation_id
    into v_acceptance, v_inviter, v_invitation
  from reel_private.invite_acceptance a
  where a.accepter = v_actor
    and (a.batch_id = p_invite_batch_id or exists (
      select 1 from reel_private.invitation i
      where i.batch_id = p_invite_batch_id and i.acceptance_id = a.id))
  order by a.responded_at desc, a.id desc
  limit 1;
  if not found then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  perform reel_private.formation_advisory_inviter(v_inviter);
  perform reel_private.formation_lock_guards(array[v_actor, v_inviter], true);
  perform reel_private.formation_require_formation(v_actor);
  perform 1 from reel_private.invite_batch
  where id = p_invite_batch_id for update;
  perform 1 from reel_private.invitation
  where id = v_invitation for update;
  perform 1 from reel_private.invite_acceptance
  where id = v_acceptance for update;
  perform 1 from reel_private.invitation_token
  where invitation_id = v_invitation for update;
  perform reel_private.formation_expire_acceptance(v_acceptance);
  return jsonb_build_object('data',
    reel_private.formation_acceptance_projection(v_acceptance, v_actor));
end $$;

-- Relationship-authorized general profile photo access. Candidate-photo
-- disclosure settings do not govern Formation relations, and verification
-- originals are never reachable through this wrapper.
create function public.formation_photo_access(p_photo_id uuid)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
declare v_actor uuid;
declare v_owner uuid;
declare v_acceptance uuid;
declare v_inviter uuid;
declare v_accepter uuid;
declare v_batch uuid;
declare v_invitation uuid;
declare v_state text;
declare v_wait_expires timestamptz;
declare v_team uuid;
declare v_path text;
begin
  if p_photo_id is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  select account_id into v_owner from reel_private.media_asset
  where id = p_photo_id;
  if not found or v_owner = v_actor then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  select a.id, a.inviter, a.accepter, a.batch_id, a.invitation_id,
         a.state, a.wait_expires_at, a.selected_team_id
    into v_acceptance, v_inviter, v_accepter, v_batch, v_invitation,
         v_state, v_wait_expires, v_team
  from reel_private.invite_acceptance a
  where ((a.inviter = v_actor and a.accepter = v_owner)
      or (a.inviter = v_owner and a.accepter = v_actor))
    and a.state in ('waiting', 'selected')
  order by case when a.state = 'waiting' then 0 else 1 end,
    a.responded_at desc, a.id desc
  limit 1;
  if not found then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  perform reel_private.formation_advisory_inviter(v_inviter);
  perform reel_private.formation_lock_guards(array[v_actor, v_owner], true);
  perform reel_private.formation_require_formation(v_actor);
  perform 1 from reel_private.invite_batch where id = v_batch for update;
  perform 1 from reel_private.invitation where id = v_invitation for update;
  select state, wait_expires_at, selected_team_id
    into v_state, v_wait_expires, v_team
  from reel_private.invite_acceptance where id = v_acceptance for update;
  if not reel_private.formation_allowed(v_owner)
     or reel_private.formation_pair_blocked(v_actor, v_owner)
     or not (
       (v_state = 'waiting' and v_wait_expires > clock_timestamp())
       or (v_state = 'selected' and exists (
         select 1 from reel_private.formation_active_team_pair t
         where t.team_id = v_team
           and t.account_low = least(v_actor, v_owner)
           and t.account_high = greatest(v_actor, v_owner)))) then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  select object_name into v_path from reel_private.media_asset
  where id = p_photo_id and account_id = v_owner and state = 'active'
    and reel_private.has_valid_profile_photo(v_owner)
  for share;
  if not found then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  return jsonb_build_object('data', jsonb_build_object('objectName', v_path));
end $$;

create function public.formation_inbox_list(p_limit integer default 100)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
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
        v_actor, i.destination_kind, i.destination_id)
    order by i.created_at desc, i.event_id
    limit v_limit
  ) i
  join reel_private.outbox o on o.id = i.event_id;
  return jsonb_build_object('data', jsonb_build_object('events', v_events));
end $$;

create function public.formation_inbox_mark_read(p_event_id uuid)
returns jsonb language plpgsql volatile security definer set search_path = '' as $$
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
  if not reel_private.formation_inbox_relation(v_actor, v_kind, v_destination) then
    update reel_private.local_inbox
    set revoked_at = clock_timestamp() where event_id = p_event_id;
    return reel_private.formation_error_envelope('RESOURCE_NOT_FOUND', 404);
  end if;
  update reel_private.local_inbox
  set read_at = coalesce(read_at, clock_timestamp())
  where event_id = p_event_id;
  return jsonb_build_object('data', jsonb_build_object('read', true));
end $$;

revoke all on all tables in schema reel_private
  from public, anon, authenticated, service_role;
revoke execute on all functions in schema reel_private
  from public, anon, authenticated, service_role;
revoke execute on function
  public.invite_link_create(uuid, text),
  public.invite_send_phones(jsonb, uuid, text),
  public.invite_preview(text),
  public.invite_respond(text, text, uuid),
  public.invite_respond_member(uuid, text, uuid),
  public.invite_withdraw(uuid, uuid),
  public.invite_batches(uuid, integer),
  public.invite_manage(text, uuid, uuid, bigint, uuid, text),
  public.invite_acceptances(uuid),
  public.invite_wait_status(uuid),
  public.formation_photo_access(uuid),
  public.formation_inbox_list(integer),
  public.formation_inbox_mark_read(uuid)
  from public, anon, authenticated, service_role;
grant execute on function public.invite_preview(text) to anon, authenticated;
grant execute on function
  public.invite_link_create(uuid, text),
  public.invite_send_phones(jsonb, uuid, text),
  public.invite_respond(text, text, uuid),
  public.invite_respond_member(uuid, text, uuid),
  public.invite_withdraw(uuid, uuid),
  public.invite_batches(uuid, integer),
  public.invite_manage(text, uuid, uuid, bigint, uuid, text),
  public.invite_acceptances(uuid),
  public.invite_wait_status(uuid),
  public.formation_photo_access(uuid),
  public.formation_inbox_list(integer),
  public.formation_inbox_mark_read(uuid)
  to authenticated;
