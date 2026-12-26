-- Sprint 1 B-1 Foundation adapter (forward-only, .001~.016 unmodified).
--
-- Approved inputs (2026-12-25): Sprint 1 Owner Decisions 1~11, SD-01
-- (superseded condition journey is SUPERSEDED, never PASS; reusable
-- invariants stay verified) and SD-02 (parallel entry; auth bypass /
-- privacy exposure / integrity / safety cascade / reusable-contract
-- P0-P1 / directly-affecting unapproved policy block only the affected
-- feature). Registry: docs/migration/product-policy-delta/
-- 04-owner-technical-decisions.md section 0.3.
--
-- Scope is the adapter layer only: safety fence, discovery eligibility
-- projection, multi-photo media schema, inbox destination kinds, error
-- taxonomy mapping and fail-closed relation extension points. Plan,
-- Discovery, Application, Consent and Reservation tables/RPCs are
-- B-2/B-3/D-1/D-2 (.018~.021). No provider, PG or remote change.

-- ---------------------------------------------------------------------
-- 1. Safety fence. epoch remains the inbox/outbox invalidation counter
--    and is NOT reused: fence_version advances on safety/eligibility
--    events so Sprint 1 writers can detect that a snapshot taken before
--    a block, unblock, photo-disclosure change or account-state change
--    is stale and must be revalidated under guard locks (03 section
--    7.1 lock order unchanged: guards first, sorted).
-- ---------------------------------------------------------------------
-- The fence counter lives in its own row, NOT on account_guard:
-- profile writers hold the guard row FOR SHARE and then serialize on
-- the profile advisory lock, so a trigger UPDATE of the guard row
-- deadlocks against the queued writers' share locks (reproduced with
-- concurrent duplicate consent). A separate fence row is only ever
-- written by bump_safety_fence, in sorted account order.
create table reel_private.account_fence (
  principal_id uuid primary key
    references reel_private.account_guard(principal_id)
    on delete cascade,
  fence_version bigint not null default 0
    check (fence_version >= 0)
);
alter table reel_private.account_fence enable row level security;
insert into reel_private.account_fence(principal_id)
  select principal_id from reel_private.account_guard;

-- Advances the fence for each account in sorted order so concurrent
-- bumpers take guard row locks in the canonical order. Callers that
-- already hold the guard UPDATE locks (block/unblock writers) update
-- their own rows; trigger callers rely on this ordering. Missing guard
-- rows are skipped: FK-backed relations guarantee presence, and a
-- fence bump must never abort a safety cascade.
create function reel_private.bump_safety_fence(p_accounts uuid[])
returns void language plpgsql volatile set search_path = '' as $$
declare v_account uuid;
begin
  if p_accounts is null then return; end if;
  for v_account in
    select distinct a from unnest(p_accounts) as a
    where a is not null order by a
  loop
    insert into reel_private.account_fence(principal_id, fence_version)
      select v_account, 1
      where exists (select 1 from reel_private.account_guard
        where principal_id = v_account)
      on conflict (principal_id) do update
        set fence_version = reel_private.account_fence.fence_version + 1;
  end loop;
end $$;

create function reel_private.safety_fence_version(p_account uuid)
returns bigint language sql stable set search_path = '' as $$
  select case when exists (select 1 from reel_private.account_guard
      where principal_id = p_account)
    then coalesce((select fence_version from reel_private.account_fence
      where principal_id = p_account), 0) end;
$$;

-- True only when the account exists, is not access-revoked and its
-- fence still equals the snapshot version. A null snapshot never
-- matches: callers without a snapshot must revalidate unconditionally.
create function reel_private.safety_fence_current(
  p_account uuid, p_version bigint
) returns boolean language sql stable set search_path = '' as $$
  select p_version is not null and exists (
    select 1 from reel_private.account_guard g
    where g.principal_id = p_account
      and not g.access_revoked
      and coalesce((select f.fence_version
        from reel_private.account_fence f
        where f.principal_id = p_account), 0) = p_version);
$$;

-- Block and unblock both advance both parties' fences inside the same
-- transaction as the formation_block write, whichever writer performs
-- it (RPC or cascade heal). A duplicate block that inserts no row
-- bumps nothing: the pair was already excluded by the existing row.
create function reel_private.safety_fence_on_block_change()
returns trigger language plpgsql volatile set search_path = '' as $$
begin
  if tg_op = 'INSERT' then
    perform reel_private.bump_safety_fence(array[new.blocker, new.blocked]);
    return new;
  elsif tg_op = 'UPDATE' then
    perform reel_private.bump_safety_fence(
      array[old.blocker, old.blocked, new.blocker, new.blocked]);
    return new;
  end if;
  perform reel_private.bump_safety_fence(array[old.blocker, old.blocked]);
  return old;
end $$;

create trigger formation_block_safety_fence
  after insert or delete on reel_private.formation_block
  for each row execute function reel_private.safety_fence_on_block_change();

-- Photo-disclosure withdrawal must revoke existing photo access
-- immediately (Sprint 1 Owner Decision 9): the fence advance makes
-- every pre-withdrawal discovery/photo snapshot stale, and the B-3
-- photo-issue predicate re-evaluates disclosure at issue time.
create function reel_private.safety_fence_on_disclosure_change()
returns trigger language plpgsql volatile set search_path = '' as $$
begin
  perform reel_private.bump_safety_fence(array[new.account_id]);
  return new;
end $$;

create trigger profile_disclosure_safety_fence
  after update of candidate_photo_disclosure on reel_private.profile
  for each row
  when (old.candidate_photo_disclosure
        is distinct from new.candidate_photo_disclosure)
  execute function reel_private.safety_fence_on_disclosure_change();

-- Eligibility-bearing account transitions (restriction, PASS/face
-- status, verified demographics, registration) advance the fence so a
-- discovery snapshot cannot outlive the state it was taken under.
create function reel_private.safety_fence_on_account_change()
returns trigger language plpgsql volatile set search_path = '' as $$
begin
  perform reel_private.bump_safety_fence(array[new.id]);
  return new;
end $$;

create trigger user_account_safety_fence
  after update of registration_complete, pass_status, face_status,
    account_state, verified_age, verified_gender
  on reel_private.user_account
  for each row
  when (old.registration_complete is distinct from new.registration_complete
     or old.pass_status is distinct from new.pass_status
     or old.face_status is distinct from new.face_status
     or old.account_state is distinct from new.account_state
     or old.verified_age is distinct from new.verified_age
     or old.verified_gender is distinct from new.verified_gender)
  execute function reel_private.safety_fence_on_account_change();

-- ---------------------------------------------------------------------
-- 2. Multi-photo media schema. Existing rows become REAL sort_order 0
--    by default, which is exactly the pre-.017 single active photo.
--    One active and one pending asset per (account, sort_order) slot;
--    a pending replacement may target a slot that still has an active
--    asset. The existing single-photo commit RPC still retires every
--    other active asset, so multi-photo writes arrive with B-3; this
--    migration only removes the schema ceiling and keeps every
--    existing read path correct under multiple active rows.
-- ---------------------------------------------------------------------
alter table reel_private.media_asset
  add column photo_kind text not null default 'REAL'
    check (photo_kind in ('REAL', 'AI_GENERATED')),
  add column sort_order integer not null default 0
    check (sort_order >= 0);

drop index reel_private.media_one_pending;
drop index reel_private.media_one_active;
create unique index media_active_slot
  on reel_private.media_asset(account_id, sort_order)
  where state = 'active';
create unique index media_pending_slot
  on reel_private.media_asset(account_id, sort_order)
  where state = 'pending';

-- Per-asset attested-object validity (the .004 rule, per row instead
-- of per account): the stored object must still be the attested one.
create function reel_private.media_photo_valid(p_photo_id uuid)
returns boolean language sql stable set search_path = '' as $$
  select exists (
    select 1 from reel_private.media_asset m
    join storage.objects o
      on o.id = m.attested_object_id
     and o.version is not distinct from m.attested_version
    where m.id = p_photo_id
      and o.bucket_id = 'reel-profile-photos'
      and o.name = m.object_name
      and (o.metadata->>'size')::bigint = m.attested_size
      and o.metadata->>'mimetype' = 'image/png');
$$;

-- At least one real photo is a discovery requirement (OD-B3 A);
-- AI_GENERATED photos are additional, labelled, and never satisfy it.
create function reel_private.has_valid_real_profile_photo(p_account uuid)
returns boolean language sql stable set search_path = '' as $$
  select exists (
    select 1 from reel_private.media_asset m
    where m.account_id = p_account
      and m.state = 'active'
      and m.photo_kind = 'REAL'
      and reel_private.media_photo_valid(m.id));
$$;

-- ---------------------------------------------------------------------
-- 3. Discovery eligibility projection, separated from the legacy
--    matchingEligible meaning. Reason codes are stable client-facing
--    identifiers for the account's OWN projection only; opponent-side
--    discovery responses must never carry another account's reasons.
-- ---------------------------------------------------------------------
create function reel_private.discovery_eligibility(p_account uuid)
returns jsonb language plpgsql stable set search_path = '' as $$
declare
  v_account reel_private.user_account%rowtype;
  v_revoked boolean;
  v_reasons text[] := '{}';
begin
  select * into v_account from reel_private.user_account
    where id = p_account;
  if not found then
    return jsonb_build_object('eligible', false,
      'reasons', jsonb_build_array('ACCOUNT_NOT_FOUND'));
  end if;
  select access_revoked into v_revoked from reel_private.account_guard
    where principal_id = p_account;
  if coalesce(v_revoked, true) then
    v_reasons := array_append(v_reasons, 'ACCESS_REVOKED');
  end if;
  if v_account.account_state <> 'normal' then
    v_reasons := array_append(v_reasons, 'ACCOUNT_RESTRICTED');
  end if;
  if not v_account.registration_complete then
    v_reasons := array_append(v_reasons, 'REGISTRATION_INCOMPLETE');
  end if;
  if v_account.pass_status <> 'verified' then
    v_reasons := array_append(v_reasons, 'PASS_REQUIRED');
  elsif v_account.verified_age is null then
    v_reasons := array_append(v_reasons, 'AGE_UNVERIFIED');
  elsif v_account.verified_age < 19 then
    v_reasons := array_append(v_reasons, 'UNDERAGE');
  end if;
  if v_account.face_status <> 'verified' then
    v_reasons := array_append(v_reasons, 'FACE_VERIFICATION_REQUIRED');
  end if;
  if v_account.pass_status = 'verified'
     and v_account.verified_gender is null then
    v_reasons := array_append(v_reasons, 'GENDER_UNVERIFIED');
  end if;
  if not exists (select 1 from reel_private.profile p
      where p.account_id = p_account and p.nickname is not null) then
    v_reasons := array_append(v_reasons, 'PROFILE_INCOMPLETE');
  end if;
  if not reel_private.candidate_photo_on(p_account) then
    v_reasons := array_append(v_reasons, 'PHOTO_DISCLOSURE_OFF');
  end if;
  if not reel_private.has_valid_real_profile_photo(p_account) then
    v_reasons := array_append(v_reasons, 'REAL_PHOTO_REQUIRED');
  end if;
  if v_account.registration_complete
     and not reel_private.required_consents_current(p_account) then
    v_reasons := array_append(v_reasons, 'CONSENT_REQUIRED');
  end if;
  return jsonb_build_object(
    'eligible', cardinality(v_reasons) = 0,
    'reasons', to_jsonb(v_reasons));
end $$;

create function reel_private.discovery_eligible(p_account uuid)
returns boolean language sql stable set search_path = '' as $$
  select coalesce(
    (reel_private.discovery_eligibility(p_account)->>'eligible')::boolean,
    false);
$$;

-- Capability projection gains discoveryEligible/discoveryMissingItems.
-- matchingEligible is retained for existing clients but deprecated:
-- its photo term now requires a REAL photo (an AI-only profile must
-- not read as eligible under OD-B3 A), and new Sprint 1 surfaces must
-- consume discoveryEligible instead. Age>=19 is enforced by the
-- discovery projection, not retrofitted into the legacy field.
create or replace function reel_private.account_capability(p_account uuid)
returns jsonb language plpgsql stable set search_path = '' as $$
declare
  v_eligibility jsonb := reel_private.discovery_eligibility(p_account);
  v_result jsonb;
begin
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
      and a.face_status = 'verified' and reel_private.candidate_photo_on(a.id)
      and reel_private.has_valid_real_profile_photo(a.id) and reel_private.required_consents_current(a.id) and a.account_state = 'normal' and not g.access_revoked,
    'discoveryEligible', (v_eligibility->>'eligible')::boolean,
    'discoveryMissingItems', v_eligibility->'reasons',
    'missingItems', to_jsonb(array_remove(array[
      case when not a.registration_complete then 'REGISTRATION_INCOMPLETE' end,
      case when a.pass_status <> 'verified' then 'PASS_REQUIRED' end,
      case when a.face_status <> 'verified' then 'FACE_VERIFICATION_REQUIRED' end,
      case when not reel_private.candidate_photo_on(a.id) then 'CANDIDATE_PHOTO_DISCLOSURE_REQUIRED' end,
      case when a.registration_complete and not reel_private.has_valid_real_profile_photo(a.id) then 'PHOTO_REQUIRED' end,
      case when a.registration_complete and not reel_private.required_consents_current(a.id) then 'CONSENT_REQUIRED' end,
      case when a.account_state <> 'normal' or g.access_revoked then 'ACCOUNT_RESTRICTED' end
    ], null))
  ) into v_result
  from reel_private.user_account a
    join reel_private.account_guard g on g.principal_id = a.id
    where a.id = p_account;
  return v_result;
end $$;

-- Profile projection stays correct with several active photos:
-- photoId is the first valid REAL photo by slot (legacy clients),
-- photos lists every valid active photo with its kind for B-3.
create or replace function reel_private.profile_data(a uuid)
returns jsonb language sql stable set search_path = '' as $$
 select jsonb_build_object('nickname',p.nickname,'intro',p.intro,'region',p.region,'optional','{}'::jsonb,'age',p.declared_age,'gender',p.declared_gender,
 'verifiedAge',u.verified_age,'verifiedGender',u.verified_gender,'candidatePhotoDisclosure',coalesce(p.candidate_photo_disclosure,true),
 'revision',coalesce(p.revision,0),'interestIds',coalesce((select jsonb_agg(interest_id order by interest_id)
 from reel_private.user_interest where account_id=a),'[]'::jsonb),
 'photoId',(select m.id from reel_private.media_asset m
   where m.account_id=a and m.state='active' and m.photo_kind='REAL'
     and reel_private.media_photo_valid(m.id)
   order by m.sort_order, m.id limit 1),
 'photos',coalesce((select jsonb_agg(jsonb_build_object(
     'photoId',m.id,'photoKind',m.photo_kind,'sortOrder',m.sort_order)
     order by m.sort_order, m.id)
   from reel_private.media_asset m
   where m.account_id=a and m.state='active'
     and reel_private.media_photo_valid(m.id)),'[]'::jsonb),
 'pendingPhotoId',(select m.id from reel_private.media_asset m
   where m.account_id=a and m.state='pending'
   order by m.sort_order, m.id limit 1))
 from (select a account_id) x left join reel_private.profile p using(account_id) join reel_private.user_account u on u.id=x.account_id
$$;

-- ---------------------------------------------------------------------
-- 4. Inbox destination kinds for Sprint 1 aggregates. Projection is
--    accepted for the new kinds, but listing stays fail-closed until
--    the owning slice (B-2/D-1/D-2) wires its relation branch into
--    sprint1_inbox_relation: an unrecognized or unwired kind is never
--    listable, so no notice can leak ahead of its authorization rule.
-- ---------------------------------------------------------------------
alter table reel_private.local_inbox
  drop constraint local_inbox_destination_kind_check,
  add constraint local_inbox_destination_kind_check
    check (destination_kind in (
      'invitation', 'invitation_batch', 'team',
      'plan', 'application', 'consent', 'reservation', 'meeting'));

create or replace function reel_private.inbox_project(
  p_event uuid, p_recipient uuid, p_kind text, p_destination uuid
) returns boolean language plpgsql volatile set search_path = '' as $$
declare ep bigint;
begin
  if p_kind is null or p_kind not in (
      'invitation','invitation_batch','team',
      'plan','application','consent','reservation','meeting')
     or p_destination is null then return false; end if;
  select epoch into ep from reel_private.account_guard
    where principal_id = p_recipient and not access_revoked for share;
  if not found or not coalesce(
      reel_private.account_capability(p_recipient)->>'profileAllowed'
        = 'true', false) then return false; end if;
  if not exists (select 1 from reel_private.outbox
      where id = p_event and recipient = p_recipient
        and recipient_epoch = ep
        and event_type not in (
          'formation.delivery.sms','formation.delivery.link_share'))
  then return false; end if;
  insert into reel_private.local_inbox(
      event_id, recipient, recipient_epoch, destination_kind, destination_id)
    values (p_event, p_recipient, ep, p_kind, p_destination)
    on conflict do nothing;
  return exists (select 1 from reel_private.local_inbox
    where event_id = p_event and recipient = p_recipient
      and recipient_epoch = ep and destination_kind = p_kind
      and destination_id = p_destination and revoked_at is null);
end $$;

-- Extension point for Sprint 1 inbox relations. B-2/D-1/D-2 replace
-- this body with per-kind authorization (membership, block state,
-- terminal-notice rules) in their own migrations. Until then every
-- Sprint 1 kind fails closed, indistinguishable from a nonexistent
-- destination: no existence oracle.
create function reel_private.sprint1_inbox_relation(
  p_actor uuid, p_kind text, p_destination uuid, p_event uuid
) returns boolean language sql stable set search_path = '' as $$
  select false;
$$;

-- ---------------------------------------------------------------------
-- 5. Safety relation extension point. safety_block_authorized (.015)
--    remains the authority for Team/block relations. Sprint 1
--    contexts (application counterpart, plan counterpart, meeting
--    participant) plug in here in D-1/B-2 so block/report entry can
--    accept those relations without widening disclosure: every
--    unwired context returns the same false for nonexistent,
--    unrelated and reverse-only targets.
-- ---------------------------------------------------------------------
create function reel_private.safety_context_authorized(
  p_actor uuid, p_target uuid, p_context_kind text, p_context_id uuid
) returns boolean language plpgsql stable set search_path = '' as $$
begin
  if p_actor is null or p_target is null or p_actor = p_target then
    return false;
  end if;
  if p_context_kind = 'team' then
    return reel_private.safety_block_authorized(p_actor, p_target);
  end if;
  -- 'application' / 'plan' / 'meeting': wired by B-2/D-1 when those
  -- tables exist. Fail closed until then.
  return false;
end $$;

-- Pair exclusion shared by Discovery (B-3) and Application (D-1):
-- self or a block in either direction. Shared-team and schedule
-- exclusions are added by the owning slices.
create function reel_private.discovery_pair_excluded(p_a uuid, p_b uuid)
returns boolean language sql stable set search_path = '' as $$
  select p_a is null or p_b is null or p_a = p_b
    or reel_private.formation_pair_blocked(p_a, p_b);
$$;

-- ---------------------------------------------------------------------
-- 6. Error taxonomy mapping: existing PT sqlstate/message pairs and
--    envelope codes fixed against the PP-C taxonomy (p0-b 08 section
--    1). Sprint 1 RPCs raise the PT pair and clients map through this
--    table; detail codes (PASS_REQUIRED etc.) stay in the envelope
--    message so coarse PP-C codes never erase client guidance.
-- ---------------------------------------------------------------------
create table reel_private.error_taxonomy (
  sqlstate text not null,
  message_code text not null,
  pp_c_code text not null check (pp_c_code in (
    'UNAUTHENTICATED','FORBIDDEN','NOT_FOUND','VALIDATION',
    'STATE_CONFLICT','RESERVATION_CONFLICT','QUOTA_EXCEEDED',
    'RATE_LIMITED','IDEMPOTENCY_CONFLICT','POLICY_NOT_DECIDED',
    'PROVIDER_UNKNOWN')),
  http_status integer not null check (http_status between 400 and 599),
  retryable boolean not null default false,
  primary key (sqlstate, message_code)
);
alter table reel_private.error_taxonomy enable row level security;

insert into reel_private.error_taxonomy values
  ('PT401','UNAUTHENTICATED','UNAUTHENTICATED',401,false),
  ('PT403','FORBIDDEN','FORBIDDEN',403,false),
  ('PT403','ACCOUNT_RESTRICTED','FORBIDDEN',403,false),
  ('PT403','REGISTRATION_INCOMPLETE','FORBIDDEN',403,false),
  ('PT403','PASS_REQUIRED','FORBIDDEN',403,false),
  ('PT403','FACE_VERIFICATION_REQUIRED','FORBIDDEN',403,false),
  ('PT403','CANDIDATE_PHOTO_DISCLOSURE_REQUIRED','FORBIDDEN',403,false),
  ('PT403','CONSENT_REQUIRED','FORBIDDEN',403,false),
  ('PT403','PHOTO_REQUIRED','FORBIDDEN',403,false),
  ('PT403','POLICY_NOT_DECIDED','POLICY_NOT_DECIDED',403,false),
  ('PT404','RESOURCE_NOT_FOUND','NOT_FOUND',404,false),
  ('PT404','INVITE_INVALID','NOT_FOUND',404,false),
  ('PT409','INVALID_STATE','STATE_CONFLICT',409,true),
  ('PT409','VERSION_CONFLICT','STATE_CONFLICT',409,true),
  ('PT409','DUPLICATE_TEAM','STATE_CONFLICT',409,true),
  ('PT409','DUPLICATE_REQUEST','STATE_CONFLICT',409,true),
  ('PT409','ALREADY_SELECTED','STATE_CONFLICT',409,true),
  ('PT409','TEAM_LIMIT_REACHED','QUOTA_EXCEEDED',409,false),
  ('PT409','INVITE_ALREADY_RESPONDED','STATE_CONFLICT',409,true),
  ('PT409','RESERVATION_CONFLICT','RESERVATION_CONFLICT',409,true),
  ('PT409','QUOTA_EXCEEDED','QUOTA_EXCEEDED',409,false),
  ('PT410','INVITE_EXPIRED','STATE_CONFLICT',410,false),
  ('PT422','VALIDATION_FAILED','VALIDATION',422,false),
  ('PT422','IDEMPOTENCY_KEY_CONFLICT','IDEMPOTENCY_CONFLICT',422,false),
  ('PT429','RATE_LIMITED','RATE_LIMITED',429,true),
  ('PT503','PROVIDER_UNAVAILABLE','PROVIDER_UNKNOWN',503,true);

create function reel_private.pp_c_error_code(
  p_sqlstate text, p_message_code text
) returns text language sql stable set search_path = '' as $$
  select pp_c_code from reel_private.error_taxonomy
  where sqlstate = p_sqlstate and message_code = p_message_code;
$$;


-- ---------------------------------------------------------------------
-- 7. Independent-review hardening of the adapter surface.
-- ---------------------------------------------------------------------

-- has_valid_profile_photo now means a valid REAL photo, so every
-- legacy consumer (profile_missing, require_capability, photo
-- commit/read gates) agrees with discovery eligibility instead of
-- accepting an AI-only profile.
create or replace function reel_private.has_valid_profile_photo(a uuid)
returns boolean language sql stable set search_path = '' as $$
  select reel_private.has_valid_real_profile_photo(a);
$$;

create or replace function reel_private.formation_profile_summary(
  p_viewer uuid, p_subject uuid, p_stage text
) returns jsonb language plpgsql stable set search_path = '' as $$
declare v_nickname text;
declare v_photo uuid;
declare v_pass text;
declare v_age integer;
declare v_gender text;
declare v_result jsonb;
begin
  -- NULL viewer is only the anonymous preview; every other stage and
  -- every unknown/NULL stage discloses nothing.
  if p_stage is null or p_stage not in ('preview', 'waiting', 'terminal')
     or (p_viewer is null and p_stage <> 'preview') then
    if p_stage = 'preview' then return null; end if;
    return jsonb_build_object('nickname', null, 'photoRef', null);
  end if;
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
  -- Deterministic first valid REAL photo; AI_GENERATED never
  -- appears unlabelled in a candidate summary (OD-B3 A).
  select m.id into v_photo
  from reel_private.media_asset m
  where m.account_id = p_subject and m.state = 'active'
    and m.photo_kind = 'REAL'
    and reel_private.media_photo_valid(m.id)
  order by m.sort_order, m.id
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

create or replace function public.formation_photo_access(p_photo_id uuid)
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
declare v_kind text;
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
  -- Per-asset validity and kind: an AI_GENERATED or attestation-
  -- broken asset must never ride on another photo's validity, and
  -- the caller always learns the kind for labelling (OD-B3 A).
  select object_name, photo_kind into v_path, v_kind
  from reel_private.media_asset
  where id = p_photo_id and account_id = v_owner and state = 'active'
    and reel_private.media_photo_valid(p_photo_id)
  for share;
  if not found then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  return jsonb_build_object('data', jsonb_build_object(
    'objectName', v_path, 'photoKind', v_kind));
end $$;

-- Inbox dispatch is wired now (fail-closed body) so B-2/D-1/D-2 only
-- replace sprint1_inbox_relation, never the list/mark-read RPCs.
create or replace function reel_private.formation_inbox_relation(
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
  -- Sprint 1 kinds dispatch to the owning slice's relation branch
  -- (B-2/D-1/D-2 replace sprint1_inbox_relation). Fail-closed until
  -- then, so list/mark-read can never surface an unwired notice.
  if p_kind in ('plan','application','consent','reservation','meeting') then
    return reel_private.sprint1_inbox_relation(
      p_actor, p_kind, p_destination, p_event);
  end if;
  return false;
end $$;

-- Fence coverage for the remaining eligibility events: photo
-- commit/retire/relabel, consent changes, first profile row,
-- access revocation toggles and block-row updates. Writers must
-- still revalidate eligibility under guard locks; the fence is the
-- stale-snapshot signal, not a substitute for revalidation.
create function reel_private.safety_fence_on_media_change()
returns trigger language plpgsql volatile set search_path = '' as $$
begin
  perform reel_private.bump_safety_fence(
    array[coalesce(new.account_id, old.account_id)]);
  return coalesce(new, old);
end $$;

create trigger media_asset_safety_fence
  after insert or delete or update of state, photo_kind
  on reel_private.media_asset
  for each row execute function reel_private.safety_fence_on_media_change();

create function reel_private.safety_fence_on_consent_change()
returns trigger language plpgsql volatile set search_path = '' as $$
begin
  perform reel_private.bump_safety_fence(array[new.account_id]);
  return new;
end $$;

create trigger consent_record_safety_fence
  after insert on reel_private.consent_record
  for each row execute function reel_private.safety_fence_on_consent_change();

create function reel_private.safety_fence_on_profile_insert()
returns trigger language plpgsql volatile set search_path = '' as $$
begin
  perform reel_private.bump_safety_fence(array[new.account_id]);
  return new;
end $$;

create trigger profile_insert_safety_fence
  after insert on reel_private.profile
  for each row execute function reel_private.safety_fence_on_profile_insert();

create function reel_private.safety_fence_on_revoke_change()
returns trigger language plpgsql volatile set search_path = '' as $$
begin
  perform reel_private.bump_safety_fence(array[new.principal_id]);
  return new;
end $$;

create trigger account_guard_revoke_safety_fence
  after update of access_revoked on reel_private.account_guard
  for each row
  when (old.access_revoked is distinct from new.access_revoked)
  execute function reel_private.safety_fence_on_revoke_change();

create trigger formation_block_update_safety_fence
  after update on reel_private.formation_block
  for each row execute function reel_private.safety_fence_on_block_change();

-- Taxonomy completeness: every PT pair raised by .001~.016 plus the
-- Sprint 1 TERMS_CHANGED detail code maps to a PP-C code.
insert into reel_private.error_taxonomy values
  ('PT403','PHOTO_REAUTH_REQUIRED','FORBIDDEN',403,false),
  ('PT403','REAUTHENTICATION_REQUIRED','FORBIDDEN',403,false),
  ('PT409','CONSENT_VERSION_STALE','STATE_CONFLICT',409,true),
  ('PT409','DEMOGRAPHICS_CHANGE_PENDING','STATE_CONFLICT',409,true),
  ('PT409','TERMS_CHANGED','STATE_CONFLICT',409,true);

revoke all on all tables in schema reel_private
  from public, anon, authenticated, service_role;
revoke execute on all functions in schema reel_private
  from public, anon, authenticated, service_role;
