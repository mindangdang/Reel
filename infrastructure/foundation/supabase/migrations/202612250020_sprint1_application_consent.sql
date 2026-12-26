-- Sprint 1 D-1 Application / Consent backend (forward-only,
-- .001~.019 unmodified).
--
-- Approved inputs (2026-12-25): Sprint 1 Owner Decision 2 (one
-- teammate may apply; the application act is the applicant's explicit
-- consent only when the displayed conditions match the final
-- terms_digest, a change requires re-consent, and consent withdrawal
-- is allowed until payment-pending entry), Decision 6 (consent
-- deadline min(application_created_at + 24h, starts_at), the deadline
-- instant itself is valid, rejection/expiry are shown to the opponent
-- team as a result only), Decision 7 (at most 10 active outgoing
-- applications per Team, incoming and terminal excluded, guaranteed
-- under concurrency, with a separate rate limit), Decision 8 (a Plan
-- change moves in-flight applications to reconsent_required and they
-- survive only on all-member re-consent within the original
-- deadline; any applicant-team member may withdraw; a symmetric
-- duplicate application rejects the later request), Decision 9 as
-- clarified 2026-12-25 (photo-disclosure consent governs profile
-- photos shown to meeting opponents: Discovery/Application access is
-- revoked immediately on OFF and in-flight applications are kept,
-- while existing Formation relations -- a valid invite or a current
-- teammate -- keep their photo authorization; overlapping relations
-- allow access through a valid independent authorization with
-- block/account-safety restrictions taking precedence; verification
-- originals stay private; a prior authorization is never reused for
-- a new request or from a server-managed cache after withdrawal),
-- Decision 11 (venue is outside Sprint 1 consent) and PP-OD-15
-- (formation requires every member's explicit consent).
-- Contract: docs/migration/product-policy-delta/p0-b/
-- 13-sprint1-api-handoff.md section 4 (PP-C-05~08).
--
-- Scope: application / application_consent, the application_* RPCs,
-- the plan_version_superseded reconsent cascade body, block and
-- Team-disband invalidation, application/consent inbox relations,
-- application-relation photo issuance, and the two D-2 hooks
-- (consent-completed reservation attempt, reservation release).
-- Temporary reservation itself is D-2 (.021): consent_complete here
-- is never presented as a final Meeting or a payment window. No
-- provider, PG or remote change.

-- ---------------------------------------------------------------------
-- 1. Error taxonomy: TERMS_CHANGED was fixed in the handoff contract
--    but had no .017 mapping row yet.
-- ---------------------------------------------------------------------
insert into reel_private.error_taxonomy values
  ('PT409', 'TERMS_CHANGED', 'STATE_CONFLICT', 409, true)
on conflict (sqlstate, message_code) do nothing;

-- ---------------------------------------------------------------------
-- 2. Application aggregate. The meeting-terms snapshot is stored
--    exactly as reel_private.meeting_terms (.019) derived it -- the
--    same derivation the discovery card displayed -- so Decision 2's
--    displayed-conditions-equals-terms_digest rule is structural.
--    Both Plan/version pairs are snapshotted; a later Plan change
--    re-derives terms in the cascade (section 6) instead of mutating
--    history silently. Venue is deliberately absent (Decision 11).
-- ---------------------------------------------------------------------
create table reel_private.application (
  id uuid primary key default gen_random_uuid(),
  applicant_team_id uuid not null references reel_private.team(id),
  applicant_plan_id uuid not null,
  applicant_plan_version_id uuid not null,
  target_team_id uuid not null references reel_private.team(id),
  target_plan_id uuid not null,
  target_plan_version_id uuid not null,
  pair_low_plan_id uuid generated always as
    (least(applicant_plan_id, target_plan_id)) stored,
  pair_high_plan_id uuid generated always as
    (greatest(applicant_plan_id, target_plan_id)) stored,
  applicant_account_id uuid not null
    references reel_private.user_account(id),
  meeting_starts_at timestamptz not null,
  meeting_ends_at timestamptz not null,
  meeting_region_code text,
  meeting_activity_codes text[] not null
    check (cardinality(meeting_activity_codes) between 1 and 5),
  terms_digest text not null check (terms_digest ~ '^[0-9a-f]{64}$'),
  status text not null default 'applied'
    check (status in (
      'applied', 'consenting', 'reconsent_required',
      'consent_complete', 'payment_pending',
      'declined', 'withdrawn', 'expired', 'invalidated')),
  consent_deadline timestamptz not null,
  -- Bumped by every Plan-change cascade. Consent validity requires
  -- the current generation as well as the current digest, so a
  -- change that returns to identical terms (same digest) still
  -- requires every member to re-consent (Decision 8).
  consent_generation bigint not null default 1
    check (consent_generation > 0),
  consent_complete_at timestamptz,
  decided_at timestamptz,
  revision bigint not null default 1 check (revision > 0),
  created_at timestamptz not null default clock_timestamp(),
  updated_at timestamptz not null default clock_timestamp(),
  foreign key (applicant_plan_id, applicant_team_id)
    references reel_private.plan(id, team_id),
  foreign key (applicant_plan_version_id, applicant_plan_id)
    references reel_private.plan_version(id, plan_id),
  foreign key (target_plan_id, target_team_id)
    references reel_private.plan(id, team_id),
  foreign key (target_plan_version_id, target_plan_id)
    references reel_private.plan_version(id, plan_id),
  check (applicant_team_id <> target_team_id),
  check (applicant_plan_id <> target_plan_id),
  check (meeting_ends_at - meeting_starts_at
         >= interval '60 minutes'),
  check (consent_deadline <= meeting_starts_at),
  check (status not in ('consent_complete', 'payment_pending')
         or consent_complete_at is not null),
  check ((status in ('declined', 'withdrawn', 'expired', 'invalidated'))
         = (decided_at is not null))
);

-- Symmetric dedupe (Decision 8): at most one active application per
-- unordered Plan pair, whichever direction applied first. The later
-- request is rejected by the RPC; this index is the DB backstop.
create unique index application_active_pair_key
  on reel_private.application(pair_low_plan_id, pair_high_plan_id)
  where status in (
    'applied', 'consenting', 'reconsent_required',
    'consent_complete', 'payment_pending');
create index application_applicant_team_idx
  on reel_private.application(applicant_team_id, status, created_at desc, id desc);
create index application_target_team_idx
  on reel_private.application(target_team_id, status, created_at desc, id desc);
create index application_deadline_idx
  on reel_private.application(consent_deadline)
  where status in ('applied', 'consenting', 'reconsent_required');
create index application_applicant_plan_idx
  on reel_private.application(applicant_plan_id)
  where status in (
    'applied', 'consenting', 'reconsent_required',
    'consent_complete', 'payment_pending');
create index application_target_plan_idx
  on reel_private.application(target_plan_id)
  where status in (
    'applied', 'consenting', 'reconsent_required',
    'consent_complete', 'payment_pending');

-- One row per person per consent generation: a consent is valid
-- only for the digest and generation it was given on (INV-PP-05),
-- so a Plan change makes every prior row inert without deleting
-- the evidence, even when the new terms digest equals the old
-- one. The decision column moves consent -> decline/withdraw only
-- inside the terminal transition that ends the application.
create table reel_private.application_consent (
  application_id uuid not null
    references reel_private.application(id),
  account_id uuid not null references reel_private.user_account(id),
  team_id uuid not null references reel_private.team(id),
  decision text not null check (decision in ('consent', 'decline', 'withdraw')),
  terms_digest text not null check (terms_digest ~ '^[0-9a-f]{64}$'),
  consent_generation bigint not null check (consent_generation > 0),
  decided_at timestamptz not null default clock_timestamp(),
  primary key (application_id, account_id, consent_generation)
);
create index application_consent_account_idx
  on reel_private.application_consent(account_id, application_id);

alter table reel_private.application enable row level security;
alter table reel_private.application_consent enable row level security;

-- Active-outgoing counter per applicant Team (Decision 7). The
-- trigger below is the only writer, so every status transition
-- path (RPC, cascade, worker) keeps it exact. application_create
-- reads it FOR UPDATE under the Team row lock: the cap then holds
-- even if a caller runs above READ COMMITTED, where a plain count
-- could read a pre-wait snapshot.
create table reel_private.application_outgoing_counter (
  applicant_team_id uuid primary key
    references reel_private.team(id),
  active_count integer not null default 0 check (active_count >= 0)
);
alter table reel_private.application_outgoing_counter
  enable row level security;

create function reel_private.application_counter_sync()
returns trigger language plpgsql volatile set search_path = '' as $$
begin
  if tg_op = 'INSERT' then
    if reel_private.application_is_active(new.status) then
      insert into reel_private.application_outgoing_counter(
          applicant_team_id, active_count)
        values (new.applicant_team_id, 1)
        on conflict (applicant_team_id) do update
          set active_count =
            reel_private.application_outgoing_counter.active_count + 1;
    end if;
    return new;
  end if;
  if reel_private.application_is_active(old.status)
     and not reel_private.application_is_active(new.status) then
    update reel_private.application_outgoing_counter
      set active_count = active_count - 1
      where applicant_team_id = new.applicant_team_id;
  elsif not reel_private.application_is_active(old.status)
     and reel_private.application_is_active(new.status) then
    insert into reel_private.application_outgoing_counter(
        applicant_team_id, active_count)
      values (new.applicant_team_id, 1)
      on conflict (applicant_team_id) do update
        set active_count =
          reel_private.application_outgoing_counter.active_count + 1;
  end if;
  return new;
end $$;

-- Deferred cascade notices. A cascade (Plan change, block,
-- disband) holds the application row but not the opponent guards;
-- inserting into outbox/local_inbox there would take an FK KEY
-- SHARE lock on a guard that a consent transaction may hold
-- exclusively while waiting on this application row (deadlock).
-- The cascade therefore try-locks the recipient guard and queues
-- here when it is busy; the recipient's next application RPC
-- promotes the queue under its own guard lock. No FK to
-- account_guard by design: the queue insert must never lock it.
create table reel_private.application_notice_queue (
  id uuid primary key default gen_random_uuid(),
  recipient uuid not null,
  event_type text not null,
  application_id uuid not null
    references reel_private.application(id),
  revision bigint not null check (revision >= 0),
  destination_kind text not null
    check (destination_kind in ('application', 'consent')),
  created_at timestamptz not null default clock_timestamp(),
  unique (event_type, application_id, revision, recipient)
);
alter table reel_private.application_notice_queue
  enable row level security;
create index application_notice_queue_recipient_idx
  on reel_private.application_notice_queue(recipient, created_at, id);

-- Application write rate limits (Decision 7: separate from the
-- active-outgoing cap). Seed values are local provisional numbers,
-- not approved policy.
insert into reel_private.formation_rate_config(
    scope, window_seconds, max_attempts) values
  ('application_create_actor', 3600, 60),
  ('application_consent_actor', 3600, 240),
  ('application_photo_actor', 60, 600)
on conflict (scope) do nothing;

-- ---------------------------------------------------------------------
-- 3. Shared helpers. Canonical lock order (03 section 7.1): the four
--    party guards sorted, then Team rows sorted, then Plan rows
--    sorted, then the application row, then receipt/outbox/inbox.
-- ---------------------------------------------------------------------
create function reel_private.application_is_active(p_status text)
returns boolean language sql immutable set search_path = '' as $$
  select p_status in (
    'applied', 'consenting', 'reconsent_required',
    'consent_complete', 'payment_pending');
$$;

create function reel_private.application_is_terminal(p_status text)
returns boolean language sql immutable set search_path = '' as $$
  select p_status in ('declined', 'withdrawn', 'expired', 'invalidated');
$$;

create trigger application_counter_sync
  after insert or update of status on reel_private.application
  for each row execute function
    reel_private.application_counter_sync();

-- Due for consent expiry: still collecting consent and the server
-- clock is past the deadline. The deadline instant itself is valid
-- (Decision 6), hence strict greater-than. consent_complete is not
-- governed by this deadline; its wait cap is D-2's worker.
create function reel_private.application_consent_due(
  p_app reel_private.application
) returns boolean language sql stable set search_path = '' as $$
  select p_app.status in ('applied', 'consenting', 'reconsent_required')
    and clock_timestamp() > p_app.consent_deadline;
$$;

create function reel_private.application_parties(
  p_app reel_private.application
) returns uuid[] language plpgsql stable set search_path = '' as $$
declare v_at reel_private.team%rowtype;
declare v_tt reel_private.team%rowtype;
begin
  select * into v_at from reel_private.team
    where id = p_app.applicant_team_id;
  select * into v_tt from reel_private.team
    where id = p_app.target_team_id;
  return array[v_at.inviter, v_at.accepter, v_tt.inviter, v_tt.accepter];
end $$;

create function reel_private.application_viewer_team(
  p_app reel_private.application, p_actor uuid
) returns uuid language plpgsql stable set search_path = '' as $$
declare v_at reel_private.team%rowtype;
declare v_tt reel_private.team%rowtype;
begin
  select * into v_at from reel_private.team
    where id = p_app.applicant_team_id;
  select * into v_tt from reel_private.team
    where id = p_app.target_team_id;
  if p_actor in (v_at.inviter, v_at.accepter) then
    return p_app.applicant_team_id;
  end if;
  if p_actor in (v_tt.inviter, v_tt.accepter) then
    return p_app.target_team_id;
  end if;
  return null;
end $$;

-- Notice writer for paths that already hold every recipient's guard
-- lock (create/decide/withdraw): the shared formation_notify share
-- lock is then a no-op re-entry.
create function reel_private.application_notify(
  p_app reel_private.application, p_event_type text,
  p_recipients uuid[], p_kind text
) returns void language plpgsql volatile set search_path = '' as $$
declare v_recipient uuid;
begin
  foreach v_recipient in array p_recipients loop
    perform reel_private.formation_notify(
      v_recipient, p_event_type, p_app.id, p_app.revision,
      p_kind, p_app.id);
  end loop;
end $$;

-- Notice writer for cascade paths (Plan change, block, disband)
-- that do NOT hold the opponent guards. Waiting on a recipient
-- guard there would invert the canonical order against a consent
-- transaction holding those guards and waiting on this
-- application row, and even an unlocked outbox insert takes an
-- FK KEY SHARE lock on the guard. So the recipient guard is
-- try-locked: when free (or already held by this transaction)
-- the notice is written immediately through the normal locked
-- path; when busy it is queued without touching the guard and
-- promoted by the recipient's next application RPC.
create function reel_private.application_notify_unlocked(
  p_app reel_private.application, p_event_type text,
  p_recipients uuid[], p_kind text
) returns void language plpgsql volatile set search_path = '' as $$
declare v_recipient uuid;
declare v_locked boolean;
begin
  foreach v_recipient in array p_recipients loop
    v_locked := false;
    begin
      perform 1 from reel_private.account_guard
        where principal_id = v_recipient for share nowait;
      v_locked := found;
    exception when lock_not_available then
      v_locked := false;
    end;
    if v_locked then
      perform reel_private.formation_notify(
        v_recipient, p_event_type, p_app.id, p_app.revision,
        p_kind, p_app.id);
    else
      insert into reel_private.application_notice_queue(
          recipient, event_type, application_id, revision,
          destination_kind)
        values (v_recipient, p_event_type, p_app.id,
          p_app.revision, p_kind)
        on conflict (event_type, application_id, revision, recipient)
        do nothing;
    end if;
  end loop;
end $$;

-- Promotes the actor's queued cascade notices. Callers hold the
-- actor's guard lock (exclusive in application_lock/create, share
-- in list), so formation_notify's share lock is a re-entry and
-- its epoch/profileAllowed checks apply exactly as on the locked
-- path. A revoked recipient's queue is dropped, never delivered.
create function reel_private.application_notice_promote(p_actor uuid)
returns void language plpgsql volatile set search_path = '' as $$
declare v_row reel_private.application_notice_queue%rowtype;
begin
  for v_row in
    select * from reel_private.application_notice_queue
    where recipient = p_actor
    order by created_at, id
    for update skip locked
  loop
    perform reel_private.formation_notify(
      p_actor, v_row.event_type, v_row.application_id,
      v_row.revision, v_row.destination_kind, v_row.application_id);
    delete from reel_private.application_notice_queue
      where id = v_row.id;
  end loop;
end $$;

-- D-2 hooks. consent_completed is called inside the deciding
-- transaction after the consent_complete transition; D-2 replaces
-- the body with the atomic temporary-reservation attempt (success
-- moves the application to payment_pending, conflict leaves the
-- consent_complete wait). reservation_release is called on every
-- transition out of consent_complete/payment_pending that is not a
-- confirmation; D-2 replaces it with the tentative release. Until
-- .021 both are no-ops and no reservation can exist.
create function reel_private.application_consent_completed(
  p_application uuid
) returns void language sql volatile set search_path = '' as $$
  select null::void;
$$;

create function reel_private.application_reservation_release(
  p_application uuid, p_reason text
) returns void language sql volatile set search_path = '' as $$
  select null::void;
$$;

-- Terminal transition shared by every ending path. The caller holds
-- the application row lock (or is a cascade trigger that just took
-- it). Notification is result-only: the event type never encodes
-- who declined, withdrew or blocked, or why (Decision 6).
create function reel_private.application_terminate(
  p_app reel_private.application, p_status text, p_notify_locked boolean
) returns reel_private.application
language plpgsql volatile set search_path = '' as $$
declare v_app reel_private.application%rowtype;
begin
  if reel_private.application_is_terminal(p_app.status) then
    return p_app;
  end if;
  if p_app.status in ('consent_complete', 'payment_pending') then
    perform reel_private.application_reservation_release(
      p_app.id, p_status);
  end if;
  update reel_private.application set
    status = p_status,
    decided_at = clock_timestamp(),
    revision = revision + 1,
    updated_at = clock_timestamp()
  where id = p_app.id
  returning * into v_app;
  if p_notify_locked then
    perform reel_private.application_notify(
      v_app, 'application.decided',
      reel_private.application_parties(v_app), 'application');
  else
    perform reel_private.application_notify_unlocked(
      v_app, 'application.decided',
      reel_private.application_parties(v_app), 'application');
  end if;
  return v_app;
end $$;

-- Materializes a due consent expiry. Callers hold the application
-- row lock. Reads that must not mutate use the logical projection in
-- the DTO instead; the D-2 worker materializes the rest.
create function reel_private.application_expire_if_due(
  p_app reel_private.application, p_notify_locked boolean
) returns reel_private.application
language plpgsql volatile set search_path = '' as $$
begin
  if reel_private.application_consent_due(p_app) then
    return reel_private.application_terminate(
      p_app, 'expired', p_notify_locked);
  end if;
  return p_app;
end $$;

-- Full lock context for one application: party check is existence-
-- hidden, guards/Teams/Plans lock in canonical sorted order, then
-- the application row. Membership is immutable, so the preamble
-- party check cannot be invalidated by the wait.
create function reel_private.application_lock(
  p_actor uuid, p_application uuid
) returns reel_private.application
language plpgsql volatile set search_path = '' as $$
declare v_app reel_private.application%rowtype;
declare v_parties uuid[];
begin
  select * into v_app from reel_private.application
    where id = p_application;
  if not found
     or reel_private.application_viewer_team(v_app, p_actor) is null then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  v_parties := reel_private.application_parties(v_app);
  perform reel_private.formation_lock_guards(v_parties, true);
  perform reel_private.application_notice_promote(p_actor);
  perform 1 from reel_private.team
    where id in (v_app.applicant_team_id, v_app.target_team_id)
    order by id for update;
  perform 1 from reel_private.plan
    where id in (v_app.applicant_plan_id, v_app.target_plan_id)
    order by id for update;
  select * into v_app from reel_private.application
    where id = p_application for update;
  return v_app;
end $$;

-- Valid consents on the CURRENT terms_digest and consent
-- generation only. A consent given before a Plan change never
-- counts, even if the change returned to identical terms
-- (Decisions 2 and 8, INV-PP-05).
create function reel_private.application_valid_consents(
  p_app reel_private.application
) returns uuid[] language sql stable set search_path = '' as $$
  select coalesce(array_agg(c.account_id), '{}')
  from reel_private.application_consent c
  where c.application_id = p_app.id
    and c.terms_digest = p_app.terms_digest
    and c.consent_generation = p_app.consent_generation
    and c.decision = 'consent';
$$;

-- DTO projection (handoff section 4). The internal status is masked
-- so no response distinguishes applied from consenting, a
-- consent_complete reservation wait from consent in progress, or
-- declined from expired/withdrawn/invalidated: the opponent team
-- sees consent_in_progress / payment_pending / ended and an
-- aggregate opponentConsent only. The viewer's own team consent
-- progress is exact; opponent account ids never appear. Revision
-- increments only on publicly visible transitions (create,
-- reconsent cascade, terminal, D-2 payment_pending), never on an
-- individual consent, so it cannot leak consent timing.
create function reel_private.application_dto(
  p_application uuid, p_viewer uuid
) returns jsonb language plpgsql stable set search_path = '' as $$
declare v_app reel_private.application%rowtype;
declare v_my_team uuid;
declare v_my_team_row reel_private.team%rowtype;
declare v_opp_team_row reel_private.team%rowtype;
declare v_status text;
declare v_projection text;
declare v_my_consent jsonb;
declare v_opponent_members jsonb;
declare v_valid uuid[];
declare v_opponent_complete boolean;
begin
  select * into v_app from reel_private.application
    where id = p_application;
  if not found then return null; end if;
  v_my_team := reel_private.application_viewer_team(v_app, p_viewer);
  if v_my_team is null then return null; end if;
  select * into v_my_team_row from reel_private.team
    where id = v_my_team;
  select * into v_opp_team_row from reel_private.team
    where id = case when v_my_team = v_app.applicant_team_id
      then v_app.target_team_id else v_app.applicant_team_id end;
  if reel_private.application_is_terminal(v_app.status)
     or reel_private.application_consent_due(v_app) then
    v_status := 'ended';
    v_projection := 'ended';
  elsif v_app.status = 'payment_pending' then
    v_status := 'payment_pending';
    v_projection := 'payment_pending';
  elsif v_app.status = 'reconsent_required' then
    v_status := 'reconsent_required';
    v_projection := 'consent_in_progress';
  else
    v_status := 'consenting';
    v_projection := 'consent_in_progress';
  end if;
  select coalesce(jsonb_agg(jsonb_build_object(
      'accountId', m.account_id,
      'isMe', m.account_id = p_viewer,
      'decision', c.decision) order by m.ord), '[]'::jsonb)
    into v_my_consent
  from (values (1, v_my_team_row.inviter),
               (2, v_my_team_row.accepter)) m(ord, account_id)
  left join reel_private.application_consent c
    on c.application_id = v_app.id
   and c.account_id = m.account_id
   and c.terms_digest = v_app.terms_digest
   and c.consent_generation = v_app.consent_generation;
  -- Opponent members carry an opaque slot (never the account id)
  -- so block/report can address a person through
  -- application_safety_*; photo references disappear the moment
  -- disclosure is withdrawn (Decision 9 clarified).
  select coalesce(jsonb_agg(member order by ord), '[]'::jsonb)
    into v_opponent_members
  from (
    select m.ord, jsonb_build_object(
      'slot', case m.ord when 1 then 'a' else 'b' end,
      'nickname', p.nickname,
      'verifiedAge', u.verified_age,
      'verifiedGender', u.verified_gender,
      'photos', case
        when reel_private.candidate_photo_on(m.account_id) then
          coalesce((
            select jsonb_agg(jsonb_build_object(
                'photoId', a.id, 'photoKind', a.photo_kind,
                'sortOrder', a.sort_order)
              order by a.sort_order, a.id)
            from reel_private.media_asset a
            where a.account_id = m.account_id
              and a.state = 'active'
              and reel_private.media_photo_valid(a.id)), '[]'::jsonb)
        else '[]'::jsonb end
    ) as member
    from (values (1, v_opp_team_row.inviter),
                 (2, v_opp_team_row.accepter)) m(ord, account_id)
    join reel_private.user_account u on u.id = m.account_id
    left join reel_private.profile p on p.account_id = m.account_id
  ) s;
  v_valid := reel_private.application_valid_consents(v_app);
  v_opponent_complete :=
    v_opp_team_row.inviter = any (v_valid)
    and v_opp_team_row.accepter = any (v_valid);
  return jsonb_build_object(
    'applicationId', v_app.id,
    'direction', case when v_my_team = v_app.applicant_team_id
      then 'outgoing' else 'incoming' end,
    'status', v_status,
    'projectionStatus', v_projection,
    'myPlanId', case when v_my_team = v_app.applicant_team_id
      then v_app.applicant_plan_id else v_app.target_plan_id end,
    'opponentPlanId', case when v_my_team = v_app.applicant_team_id
      then v_app.target_plan_id else v_app.applicant_plan_id end,
    'terms', jsonb_build_object(
      'meetingStartsAt', v_app.meeting_starts_at,
      'meetingEndsAt', v_app.meeting_ends_at,
      'regionCode', v_app.meeting_region_code,
      'activityCodes', to_jsonb(v_app.meeting_activity_codes),
      'termsDigest', v_app.terms_digest),
    'consentDeadline', v_app.consent_deadline,
    'myTeamConsent', v_my_consent,
    'opponentMembers', v_opponent_members,
    'opponentConsent', case when v_opponent_complete
      then 'complete' else 'pending' end,
    'reservation', null,
    'revision', v_app.revision,
    'createdAt', v_app.created_at);
end $$;

-- ---------------------------------------------------------------------
-- 4. application_create (PP-C-05). Revalidates the full discovery
--    hard filter at application time; a discovery card never
--    guarantees applicability. Every eligibility failure is the
--    identical PT404 (stale card, block, disclosure withdrawal,
--    gender mismatch are indistinguishable), while a digest
--    mismatch on an otherwise eligible pair is TERMS_CHANGED: the
--    displayed conditions no longer match the final terms, so the
--    act cannot count as the applicant's explicit consent
--    (Decision 2) and the client must re-display and re-apply.
-- ---------------------------------------------------------------------
create function public.application_create(
  p_my_plan_id uuid, p_opponent_plan_id uuid,
  p_terms_digest text, p_idempotency_key uuid
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_my_team uuid;
declare v_my_team_row reel_private.team%rowtype;
declare v_opp_plan reel_private.plan%rowtype;
declare v_opp_team_row reel_private.team%rowtype;
declare v_canonical text;
declare v_replay jsonb;
declare v_rate jsonb;
declare v_existing reel_private.application%rowtype;
declare v_due reel_private.application%rowtype;
declare v_terms jsonb;
declare v_now timestamptz;
declare v_count integer;
declare v_state text;
declare v_app reel_private.application%rowtype;
begin
  if p_my_plan_id is null or p_opponent_plan_id is null
     or p_terms_digest is null
     or p_terms_digest !~ '^[0-9a-f]{64}$'
     or p_idempotency_key is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  v_my_team := reel_private.plan_team_of(v_actor, p_my_plan_id);
  select * into v_opp_plan from reel_private.plan
    where id = p_opponent_plan_id;
  if not found or v_opp_plan.team_id = v_my_team then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  select * into v_my_team_row from reel_private.team
    where id = v_my_team;
  select * into v_opp_team_row from reel_private.team
    where id = v_opp_plan.team_id;
  v_canonical := normalize(jsonb_build_array(
    p_my_plan_id, p_opponent_plan_id, p_terms_digest)::text, NFC);
  v_replay := reel_private.receipt_lookup(
    v_actor, 'application_create', p_opponent_plan_id,
    p_idempotency_key, v_canonical);
  if v_replay is not null then
    -- Replay still requires current authorization to read.
    select account_state into v_state from reel_private.user_account
      where id = v_actor;
    if v_state = 'deletion_pending' then
      raise sqlstate 'PT403' using message = 'ACCOUNT_RESTRICTED';
    end if;
    return jsonb_build_object('data', reel_private.application_dto(
      (v_replay->>'applicationId')::uuid, v_actor));
  end if;
  -- Preliminary unlocked eligibility/digest check: an ineligible
  -- or stale-digest attempt is rejected before it can occupy the
  -- opponent team's guard/Team/Plan locks. Everything is
  -- re-judged under the locks below; this only sheds load.
  if not reel_private.discovery_pair_eligible(
       p_my_plan_id, p_opponent_plan_id) then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  v_terms := reel_private.meeting_terms(
    (select current_version_id from reel_private.plan
     where id = p_my_plan_id),
    (select current_version_id from reel_private.plan
     where id = p_opponent_plan_id));
  if v_terms is null then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  if v_terms->>'termsDigest' is distinct from p_terms_digest then
    raise sqlstate 'PT409' using message = 'TERMS_CHANGED';
  end if;
  perform reel_private.formation_lock_guards(
    array[v_my_team_row.inviter, v_my_team_row.accepter,
          v_opp_team_row.inviter, v_opp_team_row.accepter], true);
  perform reel_private.application_notice_promote(v_actor);
  -- Team rows serialize the outgoing cap and the symmetric dedupe:
  -- both teammates and the symmetric applicant contend on these.
  perform 1 from reel_private.team
    where id in (v_my_team, v_opp_plan.team_id)
    order by id for update;
  perform 1 from reel_private.plan
    where id in (p_my_plan_id, p_opponent_plan_id)
    order by id for update;
  v_rate := reel_private.formation_rate_consume(
    'application_create_actor',
    reel_private.formation_rate_subject(v_actor::text));
  if not coalesce((v_rate->>'allowed')::boolean, false) then
    raise sqlstate 'PT429' using message = 'RATE_LIMITED';
  end if;
  -- A due-but-unmaterialized application on this pair expires first
  -- so it neither dedupes nor consumes quota.
  select * into v_existing from reel_private.application
    where pair_low_plan_id = least(p_my_plan_id, p_opponent_plan_id)
      and pair_high_plan_id = greatest(p_my_plan_id, p_opponent_plan_id)
      and reel_private.application_is_active(status)
    for update;
  if found then
    v_existing := reel_private.application_expire_if_due(
      v_existing, true);
    if reel_private.application_is_active(v_existing.status) then
      raise sqlstate 'PT409' using message = 'INVALID_STATE';
    end if;
  end if;
  if not reel_private.discovery_pair_eligible(
       p_my_plan_id, p_opponent_plan_id) then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  v_terms := reel_private.meeting_terms(
    (select current_version_id from reel_private.plan
     where id = p_my_plan_id),
    (select current_version_id from reel_private.plan
     where id = p_opponent_plan_id));
  if v_terms is null then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  if v_terms->>'termsDigest' is distinct from p_terms_digest then
    raise sqlstate 'PT409' using message = 'TERMS_CHANGED';
  end if;
  -- Active outgoing cap (Decision 7): incoming and terminal are
  -- excluded. Due-but-unmaterialized outgoing rows expire first
  -- (their opponent guards are not held here, so their notices go
  -- through the try-lock/queue path), then the trigger-maintained
  -- counter is read FOR UPDATE under the Team row lock, which
  -- keeps the cap exact under concurrency at any isolation level
  -- at or above READ COMMITTED.
  for v_due in
    select * from reel_private.application a
    where a.applicant_team_id = v_my_team
      and reel_private.application_consent_due(a)
    order by a.id
    for update
  loop
    perform reel_private.application_expire_if_due(v_due, false);
  end loop;
  select active_count into v_count
  from reel_private.application_outgoing_counter
  where applicant_team_id = v_my_team
  for update;
  if coalesce(v_count, 0) >= 10 then
    raise sqlstate 'PT409' using message = 'QUOTA_EXCEEDED';
  end if;
  v_now := clock_timestamp();
  begin
    insert into reel_private.application(
        applicant_team_id, applicant_plan_id,
        applicant_plan_version_id, target_team_id, target_plan_id,
        target_plan_version_id, applicant_account_id,
        meeting_starts_at, meeting_ends_at, meeting_region_code,
        meeting_activity_codes, terms_digest, status,
        consent_deadline, created_at, updated_at)
      values (
        v_my_team, p_my_plan_id,
        (select current_version_id from reel_private.plan
         where id = p_my_plan_id),
        v_opp_plan.team_id, p_opponent_plan_id,
        (select current_version_id from reel_private.plan
         where id = p_opponent_plan_id),
        v_actor,
        (v_terms->>'meetingStartsAt')::timestamptz,
        (v_terms->>'meetingEndsAt')::timestamptz,
        v_terms->>'regionCode',
        array(select e #>> '{}'
              from jsonb_array_elements(v_terms->'activityCodes') e),
        p_terms_digest, 'applied',
        least(v_now + interval '24 hours',
              (v_terms->>'meetingStartsAt')::timestamptz),
        v_now, v_now)
      returning * into v_app;
  exception when unique_violation then
    raise sqlstate 'PT409' using message = 'INVALID_STATE';
  end;
  -- The application act is the applicant's explicit consent on
  -- exactly the displayed digest (Decision 2).
  insert into reel_private.application_consent(
      application_id, account_id, team_id, decision, terms_digest,
      consent_generation)
    values (v_app.id, v_actor, v_my_team, 'consent', p_terms_digest,
      v_app.consent_generation);
  perform reel_private.application_notify(
    v_app, 'application.received',
    array[v_opp_team_row.inviter, v_opp_team_row.accepter],
    'application');
  perform reel_private.application_notify(
    v_app, 'application.created',
    array[case when v_actor = v_my_team_row.inviter
      then v_my_team_row.accepter else v_my_team_row.inviter end],
    'application');
  perform reel_private.receipt_store(
    v_actor, 'application_create', p_opponent_plan_id,
    p_idempotency_key, v_canonical,
    jsonb_build_object('applicationId', v_app.id));
  perform reel_private.formation_operation_record(
    'application_create', v_app.id, p_idempotency_key);
  return jsonb_build_object('data',
    reel_private.application_dto(v_app.id, v_actor));
end $$;

-- Consent-time hard-filter re-judgment for the parts a Plan change
-- can move: both Plans must be published on the snapshot versions
-- (a condition change pauses publication until both teammates
-- re-approve, Decision 1), both gender conditions must still
-- allow the opponent composition (Decision 3), and the meeting
-- activity codes must still be active catalog codes. Failing this
-- blocks consent without ending the application: re-publication
-- or a further Plan change within the deadline can cure it.
create function reel_private.application_consent_eligible(
  p_app reel_private.application
) returns boolean language plpgsql stable set search_path = '' as $$
declare v_ap reel_private.plan%rowtype;
declare v_tp reel_private.plan%rowtype;
declare v_av reel_private.plan_version%rowtype;
declare v_tv reel_private.plan_version%rowtype;
begin
  select * into v_ap from reel_private.plan
    where id = p_app.applicant_plan_id;
  select * into v_tp from reel_private.plan
    where id = p_app.target_plan_id;
  select * into v_av from reel_private.plan_version
    where id = p_app.applicant_plan_version_id;
  select * into v_tv from reel_private.plan_version
    where id = p_app.target_plan_version_id;
  return v_ap.current_version_id = p_app.applicant_plan_version_id
    and v_tp.current_version_id = p_app.target_plan_version_id
    and reel_private.plan_effective_status(v_ap.status, v_av.ends_at)
      = 'published'
    and reel_private.plan_effective_status(v_tp.status, v_tv.ends_at)
      = 'published'
    and reel_private.gender_condition_allows(
      v_av.gender_condition,
      reel_private.team_gender_composition(p_app.target_team_id))
    and reel_private.gender_condition_allows(
      v_tv.gender_condition,
      reel_private.team_gender_composition(p_app.applicant_team_id))
    and not exists (
      select 1 from unnest(p_app.meeting_activity_codes) code
      where not exists (
        select 1 from reel_private.activity_catalog c
        where c.code = code and c.active));
end $$;

-- ---------------------------------------------------------------------
-- 5. application_consent_decide (PP-C-06/07) and
--    application_withdraw (PP-C-07). Consent requires the current
--    digest and the deadline; decline/withdraw end the application
--    from any pre-payment-pending state, including consent_complete
--    (02 section 6), and are allowed for a restricted account
--    (PP-C-07) while a fresh consent is not. Photo-disclosure OFF
--    does not block consent: the in-flight application is kept and
--    only photo access is revoked (Decision 9 clarified).
-- ---------------------------------------------------------------------
create function public.application_consent_decide(
  p_application_id uuid, p_decision text, p_terms_digest text,
  p_idempotency_key uuid
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_app reel_private.application%rowtype;
declare v_my_team uuid;
declare v_canonical text;
declare v_replay jsonb;
declare v_rate jsonb;
declare v_valid uuid[];
declare v_state text;
begin
  if p_application_id is null or p_idempotency_key is null
     or p_decision is null
     or p_decision not in ('consent', 'decline', 'withdraw')
     or p_terms_digest is null
     or p_terms_digest !~ '^[0-9a-f]{64}$' then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  v_app := reel_private.application_lock(v_actor, p_application_id);
  v_my_team := reel_private.application_viewer_team(v_app, v_actor);
  v_canonical := normalize(jsonb_build_array(
    p_application_id, p_decision, p_terms_digest)::text, NFC);
  v_replay := reel_private.receipt_lookup(
    v_actor, 'application_consent_decide', p_application_id,
    p_idempotency_key, v_canonical);
  if v_replay is not null then
    select account_state into v_state from reel_private.user_account
      where id = v_actor;
    if v_state = 'deletion_pending' then
      raise sqlstate 'PT403' using message = 'ACCOUNT_RESTRICTED';
    end if;
    return jsonb_build_object('data',
      reel_private.application_dto(p_application_id, v_actor));
  end if;
  v_rate := reel_private.formation_rate_consume(
    'application_consent_actor',
    reel_private.formation_rate_subject(v_actor::text));
  if not coalesce((v_rate->>'allowed')::boolean, false) then
    raise sqlstate 'PT429' using message = 'RATE_LIMITED';
  end if;
  select account_state into v_state from reel_private.user_account
    where id = v_actor;
  if v_state = 'deletion_pending' then
    raise sqlstate 'PT403' using message = 'ACCOUNT_RESTRICTED';
  end if;
  if reel_private.application_is_terminal(v_app.status) then
    raise sqlstate 'PT409' using message = 'INVALID_STATE';
  end if;
  -- A decision arriving after the consent deadline materializes the
  -- expiry and returns the ended result instead of recording a
  -- late consent (Decision 6).
  if reel_private.application_consent_due(v_app) then
    v_app := reel_private.application_expire_if_due(v_app, true);
    perform reel_private.receipt_store(
      v_actor, 'application_consent_decide', p_application_id,
      p_idempotency_key, v_canonical,
      jsonb_build_object('applicationId', v_app.id));
    perform reel_private.formation_operation_record(
      'application_consent_decide', v_app.id, p_idempotency_key);
    return jsonb_build_object('data',
      reel_private.application_dto(v_app.id, v_actor));
  end if;
  if v_app.status = 'payment_pending' then
    -- Consent withdrawal is allowed only until payment-pending
    -- entry (Decision 2); later cancellation is Sprint 2.
    raise sqlstate 'PT409' using message = 'INVALID_STATE';
  end if;
  -- Safety state that bypassed a cascade (fixture/direct-write
  -- boundary) still cannot collect consent: a block anywhere among
  -- the parties or a disbanded Team invalidates first.
  if exists (select 1 from reel_private.team t
      where t.id in (v_app.applicant_team_id, v_app.target_team_id)
        and t.state <> 'active')
     or exists (
       select 1
       from unnest(reel_private.application_parties(v_app)) x
       join unnest(reel_private.application_parties(v_app)) y
         on x < y
       where reel_private.formation_pair_blocked(x, y)) then
    v_app := reel_private.application_terminate(
      v_app, 'invalidated', true);
    perform reel_private.receipt_store(
      v_actor, 'application_consent_decide', p_application_id,
      p_idempotency_key, v_canonical,
      jsonb_build_object('applicationId', v_app.id));
    perform reel_private.formation_operation_record(
      'application_consent_decide', v_app.id, p_idempotency_key);
    return jsonb_build_object('data',
      reel_private.application_dto(v_app.id, v_actor));
  end if;
  if p_decision = 'consent' then
    if v_state <> 'normal' then
      raise sqlstate 'PT403' using message = 'ACCOUNT_RESTRICTED';
    end if;
    if p_terms_digest is distinct from v_app.terms_digest then
      raise sqlstate 'PT409' using message = 'TERMS_CHANGED';
    end if;
    if not reel_private.application_consent_eligible(v_app) then
      raise sqlstate 'PT409' using message = 'INVALID_STATE';
    end if;
    insert into reel_private.application_consent(
        application_id, account_id, team_id, decision, terms_digest,
        consent_generation)
      values (v_app.id, v_actor, v_my_team, 'consent',
        p_terms_digest, v_app.consent_generation)
      on conflict (application_id, account_id, consent_generation)
      do nothing;
    v_valid := reel_private.application_valid_consents(v_app);
    if v_app.status = 'consent_complete' then
      -- Duplicate consent after completion is a no-op: the
      -- completion timestamp and notice are not re-emitted.
      null;
    elsif cardinality(v_valid) >= 4 then
      update reel_private.application set
        status = 'consent_complete',
        consent_complete_at = clock_timestamp(),
        updated_at = clock_timestamp()
      where id = v_app.id
      returning * into v_app;
      perform reel_private.application_notify(
        v_app, 'application.consent_complete',
        reel_private.application_parties(v_app), 'consent');
      -- D-2: atomic temporary-reservation attempt. Until .021 this
      -- is a no-op and consent_complete is the Sprint 1 wait state,
      -- never a payment window or a final Meeting.
      perform reel_private.application_consent_completed(v_app.id);
      select * into v_app from reel_private.application
        where id = v_app.id;
    elsif v_app.status = 'applied' then
      update reel_private.application set
        status = 'consenting',
        updated_at = clock_timestamp()
      where id = v_app.id
      returning * into v_app;
    end if;
  else
    insert into reel_private.application_consent(
        application_id, account_id, team_id, decision, terms_digest,
        consent_generation)
      values (v_app.id, v_actor, v_my_team, p_decision,
        v_app.terms_digest, v_app.consent_generation)
      on conflict (application_id, account_id, consent_generation)
      do update set decision = excluded.decision,
        terms_digest = excluded.terms_digest,
        decided_at = clock_timestamp();
    v_app := reel_private.application_terminate(
      v_app,
      case when p_decision = 'decline'
        then 'declined' else 'withdrawn' end,
      true);
  end if;
  perform reel_private.receipt_store(
    v_actor, 'application_consent_decide', p_application_id,
    p_idempotency_key, v_canonical,
    jsonb_build_object('applicationId', v_app.id));
  perform reel_private.formation_operation_record(
    'application_consent_decide', v_app.id, p_idempotency_key);
  return jsonb_build_object('data',
    reel_private.application_dto(v_app.id, v_actor));
end $$;

create function public.application_withdraw(
  p_application_id uuid, p_idempotency_key uuid
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_app reel_private.application%rowtype;
declare v_canonical text;
declare v_replay jsonb;
declare v_state text;
begin
  if p_application_id is null or p_idempotency_key is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  v_app := reel_private.application_lock(v_actor, p_application_id);
  v_canonical := normalize(
    jsonb_build_array(p_application_id)::text, NFC);
  v_replay := reel_private.receipt_lookup(
    v_actor, 'application_withdraw', p_application_id,
    p_idempotency_key, v_canonical);
  select account_state into v_state from reel_private.user_account
    where id = v_actor;
  if v_state = 'deletion_pending' then
    raise sqlstate 'PT403' using message = 'ACCOUNT_RESTRICTED';
  end if;
  if v_replay is not null then
    return jsonb_build_object('data',
      reel_private.application_dto(p_application_id, v_actor));
  end if;
  -- Any applicant-team member may withdraw (Decision 8); the target
  -- team ends an application by declining, not by withdrawing it.
  if reel_private.application_viewer_team(v_app, v_actor)
       is distinct from v_app.applicant_team_id then
    raise sqlstate 'PT403' using message = 'FORBIDDEN';
  end if;
  if v_app.status = 'withdrawn' then
    perform reel_private.receipt_store(
      v_actor, 'application_withdraw', p_application_id,
      p_idempotency_key, v_canonical,
      jsonb_build_object('applicationId', v_app.id));
    return jsonb_build_object('data',
      reel_private.application_dto(v_app.id, v_actor));
  end if;
  if reel_private.application_is_terminal(v_app.status)
     or v_app.status = 'payment_pending' then
    raise sqlstate 'PT409' using message = 'INVALID_STATE';
  end if;
  v_app := reel_private.application_expire_if_due(v_app, true);
  if not reel_private.application_is_terminal(v_app.status) then
    v_app := reel_private.application_terminate(
      v_app, 'withdrawn', true);
  end if;
  perform reel_private.receipt_store(
    v_actor, 'application_withdraw', p_application_id,
    p_idempotency_key, v_canonical,
    jsonb_build_object('applicationId', v_app.id));
  perform reel_private.formation_operation_record(
    'application_withdraw', v_app.id, p_idempotency_key);
  return jsonb_build_object('data',
    reel_private.application_dto(v_app.id, v_actor));
end $$;

-- ---------------------------------------------------------------------
-- 6. Reads (PP-C-08). application_get materializes a due expiry so
--    the decided notice is emitted even before the D-2 worker
--    exists; the list is a logical projection and never mutates.
-- ---------------------------------------------------------------------
create function public.application_get(p_application_id uuid)
returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_app reel_private.application%rowtype;
declare v_state text;
begin
  if p_application_id is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  v_app := reel_private.application_lock(v_actor, p_application_id);
  select account_state into v_state from reel_private.user_account
    where id = v_actor;
  if v_state = 'deletion_pending' then
    raise sqlstate 'PT403' using message = 'ACCOUNT_RESTRICTED';
  end if;
  v_app := reel_private.application_expire_if_due(v_app, true);
  return jsonb_build_object('data',
    reel_private.application_dto(v_app.id, v_actor));
end $$;

create function public.application_list_mine(p_direction text)
returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_state text;
declare v_applications jsonb;
begin
  if p_direction is null
     or p_direction not in ('outgoing', 'incoming') then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  perform reel_private.formation_lock_guards(array[v_actor], false);
  select account_state into v_state from reel_private.user_account
    where id = v_actor;
  if v_state = 'deletion_pending' then
    raise sqlstate 'PT403' using message = 'ACCOUNT_RESTRICTED';
  end if;
  perform reel_private.application_notice_promote(v_actor);
  select coalesce(jsonb_agg(
      reel_private.application_dto(a.id, v_actor)
      order by a.created_at desc, a.id desc), '[]'::jsonb)
    into v_applications
  from (
    select a.id, a.created_at
    from reel_private.application a
    join reel_private.team t
      on t.id = case when p_direction = 'outgoing'
        then a.applicant_team_id else a.target_team_id end
    where v_actor in (t.inviter, t.accepter)
    order by a.created_at desc, a.id desc
    limit 100
  ) a;
  return jsonb_build_object('data',
    jsonb_build_object('applications', v_applications));
end $$;

-- ---------------------------------------------------------------------
-- 7. Application-relation photo issuance (Decision 9 clarified).
--    The disclosure consent governs meeting-opponent photos, so an
--    OFF owner revokes this path immediately while the application
--    itself is kept; the Formation path is a separate authorization
--    and is not touched. Every failure is the identical PT404, the
--    caller receives a short-lived issue token (never the storage
--    path with the owner's account id), and re-disclosure
--    re-evaluates from current rows -- no prior authorization is
--    reused.
-- ---------------------------------------------------------------------
create function public.application_photo_access(
  p_application_id uuid, p_photo_id uuid
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_app reel_private.application%rowtype;
declare v_my_team uuid;
declare v_opp_team_row reel_private.team%rowtype;
declare v_photo reel_private.media_asset%rowtype;
declare v_rate jsonb;
begin
  if p_application_id is null or p_photo_id is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  v_app := reel_private.application_lock(v_actor, p_application_id);
  v_my_team := reel_private.application_viewer_team(v_app, v_actor);
  select * into v_opp_team_row from reel_private.team
    where id = case when v_my_team = v_app.applicant_team_id
      then v_app.target_team_id else v_app.applicant_team_id end;
  select * into v_photo from reel_private.media_asset
    where id = p_photo_id;
  if not found
     or v_photo.account_id not in
       (v_opp_team_row.inviter, v_opp_team_row.accepter)
     or not reel_private.application_is_active(v_app.status)
     or reel_private.application_consent_due(v_app)
     or exists (select 1 from reel_private.team t
         where t.id in (v_app.applicant_team_id, v_app.target_team_id)
           and t.state <> 'active')
     or exists (
       select 1
       from unnest(reel_private.application_parties(v_app)) x
       join unnest(reel_private.application_parties(v_app)) y
         on x < y
       where reel_private.formation_pair_blocked(x, y))
     or not reel_private.candidate_photo_on(v_photo.account_id)
     or not reel_private.formation_allowed(v_photo.account_id)
     or not reel_private.formation_allowed(v_actor) then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  select * into v_photo from reel_private.media_asset
    where id = p_photo_id and state = 'active'
      and reel_private.media_photo_valid(p_photo_id)
    for share;
  if not found then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  v_rate := reel_private.formation_rate_consume(
    'application_photo_actor',
    reel_private.formation_rate_subject(v_actor::text));
  if not coalesce((v_rate->>'allowed')::boolean, false) then
    raise sqlstate 'PT429' using message = 'RATE_LIMITED';
  end if;
  return jsonb_build_object('data', jsonb_build_object(
    'photoId', v_photo.id,
    'photoKind', v_photo.photo_kind,
    'issueToken', reel_private.discovery_cursor_sign(
      jsonb_build_object(
        'v', '1',
        'kind', 'application-photo-issue',
        'photoId', v_photo.id,
        'actor', v_actor,
        'exp', extract(epoch from
          clock_timestamp() + interval '60 seconds')::bigint))));
end $$;

-- The Edge-only resolver now also accepts application-relation
-- tokens; expiry and signature failures stay the identical PT404.
create or replace function public.discovery_photo_resolve(
  p_issue_token text
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_payload jsonb;
declare v_photo reel_private.media_asset%rowtype;
begin
  begin
    v_payload := reel_private.discovery_cursor_parse(p_issue_token);
  exception when sqlstate 'PT422' then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end;
  if coalesce(v_payload->>'kind', '') not in
       ('discovery-photo-issue', 'application-photo-issue')
     or v_payload->>'photoId' is null
     or coalesce((v_payload->>'exp')::bigint, 0)
          <= extract(epoch from clock_timestamp())::bigint then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  select * into v_photo from reel_private.media_asset
  where id = (v_payload->>'photoId')::uuid and state = 'active'
    and reel_private.media_photo_valid(id);
  if not found then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  return jsonb_build_object('data', jsonb_build_object(
    'objectName', v_photo.object_name,
    'photoKind', v_photo.photo_kind));
end $$;

-- ---------------------------------------------------------------------
-- 8. Plan-change cascade body (Decision 8). Called inside the Plan
--    writer transaction: a new version re-derives terms from the
--    current versions on both sides and moves every in-flight
--    application to reconsent_required under the original deadline
--    (capped at the new meeting start); terms that can no longer
--    form, and pause/close exposure ends, invalidate. Application
--    rows lock in id order so concurrent cascades serialize.
-- ---------------------------------------------------------------------
create or replace function reel_private.plan_version_superseded(
  p_plan uuid, p_old_version uuid, p_new_version uuid
) returns void language plpgsql volatile set search_path = '' as $$
declare v_app reel_private.application%rowtype;
declare v_terms jsonb;
begin
  for v_app in
    select * from reel_private.application
    where (applicant_plan_id = p_plan or target_plan_id = p_plan)
      and reel_private.application_is_active(status)
    order by id
    for update
  loop
    if reel_private.application_consent_due(v_app) then
      perform reel_private.application_terminate(
        v_app, 'expired', false);
      continue;
    end if;
    if p_new_version is null then
      perform reel_private.application_terminate(
        v_app, 'invalidated', false);
      continue;
    end if;
    v_terms := reel_private.meeting_terms(
      case when v_app.applicant_plan_id = p_plan then p_new_version
        else (select current_version_id from reel_private.plan
              where id = v_app.applicant_plan_id) end,
      case when v_app.target_plan_id = p_plan then p_new_version
        else (select current_version_id from reel_private.plan
              where id = v_app.target_plan_id) end);
    if v_terms is null
       or (v_terms->>'meetingStartsAt')::timestamptz
            <= clock_timestamp() then
      perform reel_private.application_terminate(
        v_app, 'invalidated', false);
      continue;
    end if;
    if v_app.status in ('consent_complete', 'payment_pending') then
      perform reel_private.application_reservation_release(
        v_app.id, 'reconsent_required');
    end if;
    update reel_private.application set
      applicant_plan_version_id = case
        when applicant_plan_id = p_plan then p_new_version
        else (select current_version_id from reel_private.plan
              where id = applicant_plan_id) end,
      target_plan_version_id = case
        when target_plan_id = p_plan then p_new_version
        else (select current_version_id from reel_private.plan
              where id = target_plan_id) end,
      meeting_starts_at =
        (v_terms->>'meetingStartsAt')::timestamptz,
      meeting_ends_at = (v_terms->>'meetingEndsAt')::timestamptz,
      meeting_region_code = v_terms->>'regionCode',
      meeting_activity_codes = array(
        select e #>> '{}'
        from jsonb_array_elements(v_terms->'activityCodes') e),
      terms_digest = v_terms->>'termsDigest',
      consent_generation = consent_generation + 1,
      status = 'reconsent_required',
      consent_complete_at = null,
      consent_deadline = least(consent_deadline,
        (v_terms->>'meetingStartsAt')::timestamptz),
      revision = revision + 1,
      updated_at = clock_timestamp()
    where id = v_app.id
    returning * into v_app;
    perform reel_private.application_notify_unlocked(
      v_app, 'application.reconsent_required',
      reel_private.application_parties(v_app), 'consent');
  end loop;
end $$;

-- ---------------------------------------------------------------------
-- 9. Block and Team-disband cascades. A block between any two
--    parties (cross-Team opponents or teammates) invalidates every
--    in-flight application containing both; a disbanded Team
--    invalidates its in-flight applications. Unblock never restores
--    a terminated application.
-- ---------------------------------------------------------------------
create function reel_private.application_block_cascade()
returns trigger language plpgsql volatile set search_path = '' as $$
declare v_app reel_private.application%rowtype;
begin
  for v_app in
    select a.* from reel_private.application a
    where reel_private.application_is_active(a.status)
      and new.blocker = any (reel_private.application_parties(a))
      and new.blocked = any (reel_private.application_parties(a))
    order by a.id
    for update of a
  loop
    perform reel_private.application_terminate(
      v_app, 'invalidated', false);
  end loop;
  return new;
end $$;

create trigger formation_block_application_cascade
  after insert on reel_private.formation_block
  for each row execute function reel_private.application_block_cascade();

create function reel_private.application_team_disband_cascade()
returns trigger language plpgsql volatile set search_path = '' as $$
declare v_app reel_private.application%rowtype;
begin
  for v_app in
    select * from reel_private.application
    where (applicant_team_id = new.id or target_team_id = new.id)
      and reel_private.application_is_active(status)
    order by id
    for update
  loop
    perform reel_private.application_terminate(
      v_app, 'invalidated', false);
  end loop;
  return new;
end $$;

create trigger team_disband_application_cascade
  after update of state on reel_private.team
  for each row
  when (old.state = 'active' and new.state = 'disbanded')
  execute function reel_private.application_team_disband_cascade();

-- ---------------------------------------------------------------------
-- 10. Safety relation wiring: an active application counterpart is
--     a block-authorized relation (FK-backed, so nonexistent,
--     unrelated and reverse-only targets stay indistinguishable),
--     and the application context plugs into the B-1 extension
--     point. The Plan branch stays fail-closed: no opponent
--     account id is exposed before an application exists.
-- ---------------------------------------------------------------------
create or replace function reel_private.safety_block_authorized(
  p_actor uuid, p_target uuid
) returns boolean language sql stable set search_path = '' as $$
  select p_actor is not null and p_target is not null
    and p_actor <> p_target
    and (
      exists (
        select 1 from reel_private.team t
        where t.state = 'active'
          and t.account_low = least(p_actor, p_target)
          and t.account_high = greatest(p_actor, p_target))
      or exists (
        select 1 from reel_private.formation_block b
        where b.blocker = p_actor and b.blocked = p_target)
      or exists (
        select 1 from reel_private.application a
        join reel_private.team at on at.id = a.applicant_team_id
        join reel_private.team tt on tt.id = a.target_team_id
        where reel_private.application_is_active(a.status)
          and ((p_actor in (at.inviter, at.accepter)
                and p_target in (tt.inviter, tt.accepter))
            or (p_actor in (tt.inviter, tt.accepter)
                and p_target in (at.inviter, at.accepter))))
    );
$$;

create or replace function reel_private.safety_context_authorized(
  p_actor uuid, p_target uuid, p_context_kind text, p_context_id uuid
) returns boolean language plpgsql stable set search_path = '' as $$
declare v_app reel_private.application%rowtype;
begin
  if p_actor is null or p_target is null or p_actor = p_target then
    return false;
  end if;
  if p_context_kind = 'team' then
    return reel_private.safety_block_authorized(p_actor, p_target);
  end if;
  if p_context_kind = 'application' and p_context_id is not null then
    select * into v_app from reel_private.application
      where id = p_context_id;
    if not found
       or not reel_private.application_is_active(v_app.status) then
      return false;
    end if;
    return reel_private.application_viewer_team(v_app, p_actor)
             is not null
      and reel_private.application_viewer_team(v_app, p_target)
             is not null
      and reel_private.application_viewer_team(v_app, p_actor)
            <> reel_private.application_viewer_team(v_app, p_target);
  end if;
  return false;
end $$;

-- Client entry points for blocking/reporting an application
-- counterpart. The DTO exposes only an opaque slot ('a' =
-- opponent inviter, 'b' = opponent accepter); the account id is
-- resolved server-side and never reaches the client. Both
-- delegate to the existing safety RPCs, so receipt idempotency,
-- rate limits and the block cascade stay single-sourced.
create function reel_private.application_opponent_slot(
  p_actor uuid, p_application uuid, p_slot text
) returns uuid language plpgsql stable set search_path = '' as $$
declare v_app reel_private.application%rowtype;
declare v_my_team uuid;
declare v_opp reel_private.team%rowtype;
begin
  if p_slot is null or p_slot not in ('a', 'b') then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  select * into v_app from reel_private.application
    where id = p_application;
  if not found then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  v_my_team := reel_private.application_viewer_team(v_app, p_actor);
  if v_my_team is null then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  select * into v_opp from reel_private.team
    where id = case when v_my_team = v_app.applicant_team_id
      then v_app.target_team_id else v_app.applicant_team_id end;
  return case p_slot when 'a' then v_opp.inviter
    else v_opp.accepter end;
end $$;

create function public.application_safety_block(
  p_application_id uuid, p_slot text, p_idempotency_key uuid
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_target uuid;
begin
  if p_application_id is null or p_idempotency_key is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  v_target := reel_private.application_opponent_slot(
    v_actor, p_application_id, p_slot);
  return public.safety_block(v_target, p_idempotency_key);
end $$;

create function public.application_safety_report(
  p_application_id uuid, p_slot text, p_reason_code text,
  p_statement text, p_idempotency_key uuid
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_target uuid;
begin
  if p_application_id is null or p_idempotency_key is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  v_target := reel_private.application_opponent_slot(
    v_actor, p_application_id, p_slot);
  return public.safety_report_submit(
    v_target, p_reason_code, null, p_statement, p_idempotency_key);
end $$;

-- ---------------------------------------------------------------------
-- 11. Inbox relations for kind='application'/'consent' (the Plan
--     branch from .018 is preserved verbatim). A notice is listable
--     only for a party of that application and only for an event
--     this slice emitted about it; the decided result stays listable
--     after a block or disband because the party already knows the
--     application existed and the payload carries no reason.
-- ---------------------------------------------------------------------
create or replace function reel_private.sprint1_inbox_relation(
  p_actor uuid, p_kind text, p_destination uuid, p_event uuid
) returns boolean language plpgsql stable set search_path = '' as $$
declare v_event_type text;
declare v_aggregate uuid;
declare v_app reel_private.application%rowtype;
begin
  if p_actor is null or p_destination is null then
    return false;
  end if;
  if p_kind = 'plan' then
    select o.event_type, o.aggregate_id into v_event_type, v_aggregate
    from reel_private.outbox o
    where o.id = p_event and o.recipient = p_actor;
    if not found or v_aggregate is distinct from p_destination
       or v_event_type not in (
         'plan.created', 'plan.updated', 'plan.publish_requested',
         'plan.approved', 'plan.published', 'plan.paused',
         'plan.closed') then
      return false;
    end if;
    return exists (
      select 1 from reel_private.plan p
      join reel_private.team t on t.id = p.team_id
      where p.id = p_destination and t.state = 'active'
        and (p_actor = t.inviter or p_actor = t.accepter)
        and not reel_private.formation_pair_blocked(
          t.inviter, t.accepter));
  end if;
  if p_kind not in ('application', 'consent') then
    return false;
  end if;
  select o.event_type, o.aggregate_id into v_event_type, v_aggregate
  from reel_private.outbox o
  where o.id = p_event and o.recipient = p_actor;
  if not found or v_aggregate is distinct from p_destination then
    return false;
  end if;
  if p_kind = 'application' and v_event_type not in (
       'application.received', 'application.created',
       'application.decided') then
    return false;
  end if;
  if p_kind = 'consent' and v_event_type not in (
       'application.consent_complete',
       'application.reconsent_required') then
    return false;
  end if;
  select * into v_app from reel_private.application
    where id = p_destination;
  if not found
     or reel_private.application_viewer_team(v_app, p_actor)
          is null then
    return false;
  end if;
  -- The decided result stays listable after termination, block or
  -- disband (result only, no reason). Relation notices
  -- (received/created/consent_complete/reconsent_required) are
  -- revoked once the application ends or a party block exists.
  if v_event_type = 'application.decided' then
    return true;
  end if;
  return reel_private.application_is_active(v_app.status)
    and not exists (select 1 from reel_private.team t
      where t.id in (v_app.applicant_team_id, v_app.target_team_id)
        and t.state <> 'active')
    and not exists (
      select 1
      from unnest(reel_private.application_parties(v_app)) x
      join unnest(reel_private.application_parties(v_app)) y
        on x < y
      where reel_private.formation_pair_blocked(x, y));
end $$;

revoke all on all tables in schema reel_private
  from public, anon, authenticated, service_role;
revoke execute on all functions in schema reel_private
  from public, anon, authenticated, service_role;
revoke execute on function
  public.application_create(uuid, uuid, text, uuid),
  public.application_consent_decide(uuid, text, text, uuid),
  public.application_withdraw(uuid, uuid),
  public.application_get(uuid),
  public.application_list_mine(text),
  public.application_photo_access(uuid, uuid),
  public.application_safety_block(uuid, text, uuid),
  public.application_safety_report(uuid, text, text, text, uuid)
  from public, anon, service_role;
grant execute on function
  public.application_create(uuid, uuid, text, uuid),
  public.application_consent_decide(uuid, text, text, uuid),
  public.application_withdraw(uuid, uuid),
  public.application_get(uuid),
  public.application_list_mine(text),
  public.application_photo_access(uuid, uuid),
  public.application_safety_block(uuid, text, uuid),
  public.application_safety_report(uuid, text, text, text, uuid)
  to authenticated;
revoke execute on function public.discovery_photo_resolve(text)
  from public, anon, authenticated;
grant execute on function public.discovery_photo_resolve(text)
  to service_role;
