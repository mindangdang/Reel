-- Sprint 1 B-2 Plan backend (forward-only, .001~.017 unmodified).
--
-- Approved inputs (2026-12-25): Sprint 1 Owner Decision 1 (Plan
-- publication requires both teammates' explicit approval; a condition
-- change hides exposure until re-approval), Decision 3 (gender
-- condition = allowed composition set, unset = no restriction, both
-- sides must match; the matching predicate itself is B-3), Decision 5
-- (catalog activity codes only; Plan interval minimum 60 minutes),
-- PP-OD-12-S1 (max 3 concurrently published Plans per team) and
-- PP-OD-16 (activity/time/region required, partial sharing only).
-- Contract: docs/migration/product-policy-delta/p0-b/
-- 13-sprint1-api-handoff.md section 2 (PP-C-01/02).
--
-- Scope: activity catalog, plan / plan_version / plan_version_approval
-- and the plan_* RPCs. Discovery (B-3, .019) and the application
-- reconsent cascade body (D-1, .020) are not here; B-2 exposes the
-- plan_version_superseded hook those slices plug into. Photo
-- disclosure OFF is a discovery exclusion, never a publication block
-- (PP-C-02). No provider, PG or remote change.

-- ---------------------------------------------------------------------
-- 1. Activity catalog. No server activity catalog existed before .018
--    (reel_private.interest is the taste catalog and Decision 10 keeps
--    taste out of Plan inputs), while docs/DEVELOPMENT.md requires
--    meeting activities to be operator-managed. This table is that
--    catalog: plan_create/update accept only active codes. The seed
--    aligns with the SwiftUI mock code system; adding or retiring a
--    code is an operator migration, never a client decision.
-- ---------------------------------------------------------------------
create table reel_private.activity_catalog (
  code text primary key check (code ~ '^[a-z][a-z0-9_]{1,31}$'),
  label_ko text not null check (
    label_ko = normalize(label_ko, NFC)
    and label_ko !~ '[[:cntrl:]]' and length(label_ko) between 1 and 32),
  active boolean not null default true,
  sort_order integer not null default 0 check (sort_order >= 0)
);
alter table reel_private.activity_catalog enable row level security;

insert into reel_private.activity_catalog(code, label_ko, sort_order) values
  ('meal', '식사', 10),
  ('coffee', '카페', 20),
  ('drinks', '술자리', 30),
  ('culture', '문화생활', 40),
  ('walk', '산책', 50),
  ('running', '러닝', 60),
  ('picnic', '피크닉', 70),
  ('boardgame', '보드게임', 80),
  ('photo', '사진', 90),
  ('performance', '공연', 100),
  ('exercise', '운동', 110),
  ('exhibition', '전시', 120);

-- ---------------------------------------------------------------------
-- 2. Plan aggregate. plan holds mutable lifecycle state; every
--    condition set is an immutable plan_version row; approval is a
--    per-member row bound to one version, so a condition change (new
--    version) structurally invalidates prior approvals instead of
--    needing a reset flag. publish_requested_by is the publication
--    intent: both approvals without intent never publish, and intent
--    without both approvals stays awaiting_teammate_approval.
-- ---------------------------------------------------------------------
create table reel_private.plan (
  id uuid primary key default gen_random_uuid(),
  team_id uuid not null references reel_private.team(id),
  status text not null default 'draft'
    check (status in ('draft', 'published', 'paused', 'expired', 'closed')),
  current_version_id uuid,
  revision bigint not null default 1 check (revision > 0),
  publish_requested_by uuid references reel_private.user_account(id),
  approval_round bigint not null default 1 check (approval_round > 0),
  published_at timestamptz,
  expires_at timestamptz,
  created_by uuid not null references reel_private.user_account(id),
  created_at timestamptz not null default clock_timestamp(),
  updated_at timestamptz not null default clock_timestamp(),
  closed_at timestamptz,
  unique (id, team_id),
  check (status <> 'published'
         or (published_at is not null and expires_at is not null)),
  check ((status = 'closed') = (closed_at is not null))
);
create index plan_team_status_idx
  on reel_private.plan(team_id, status, created_at desc, id desc);

create table reel_private.plan_version (
  id uuid primary key default gen_random_uuid(),
  plan_id uuid not null,
  team_id uuid not null,
  version_no bigint not null check (version_no > 0),
  author uuid not null references reel_private.user_account(id),
  activity_codes text[] not null
    check (cardinality(activity_codes) between 1 and 5),
  starts_at timestamptz not null,
  ends_at timestamptz not null,
  region_code text,
  anywhere boolean not null,
  gender_condition jsonb
    check (gender_condition is null
           or jsonb_typeof(gender_condition) = 'object'),
  digest bytea not null check (octet_length(digest) = 32),
  created_at timestamptz not null default clock_timestamp(),
  unique (plan_id, version_no),
  unique (id, plan_id),
  foreign key (plan_id, team_id)
    references reel_private.plan(id, team_id),
  check (ends_at - starts_at >= interval '60 minutes'),
  -- Region rule inherited from .011: a district/city/county code,
  -- never a metropolis-wide code, mutually exclusive with anywhere.
  check ((anywhere and region_code is null)
         or (not anywhere and region_code is not null)),
  check (region_code is null
         or (region_code ~ '^[가-힣]{1,12}[구시군]$'
             and region_code !~ '(특별시|광역시)$'
             and region_code not in
               ('서울시', '부산시', '대구시', '인천시', '대전시', '울산시')))
);
create index plan_version_plan_idx
  on reel_private.plan_version(plan_id, version_no desc);

alter table reel_private.plan
  add constraint plan_current_version_fk
  foreign key (current_version_id, id)
  references reel_private.plan_version(id, plan_id);

create table reel_private.plan_version_approval (
  plan_version_id uuid not null,
  plan_id uuid not null,
  member uuid not null references reel_private.user_account(id),
  approval_round bigint not null check (approval_round > 0),
  approved_at timestamptz not null default clock_timestamp(),
  primary key (plan_version_id, member, approval_round),
  foreign key (plan_version_id, plan_id)
    references reel_private.plan_version(id, plan_id)
);
create index plan_version_approval_plan_idx
  on reel_private.plan_version_approval(plan_id, plan_version_id);

alter table reel_private.plan enable row level security;
alter table reel_private.plan_version enable row level security;
alter table reel_private.plan_version_approval enable row level security;

-- Version and approval rows are immutable evidence of what each
-- teammate approved. Deletes are possible only after the Team is
-- disbanded (retention purge in one transaction), mirroring the
-- .011 condition-version rule; an active Team's history cannot be
-- removed and no writer restores a disbanded Team's records.
create function reel_private.plan_record_immutable() returns trigger
language plpgsql volatile security definer set search_path = '' as $$
declare v_team_state text;
begin
  if tg_op = 'UPDATE' then
    raise sqlstate '23514' using message = 'PLAN_RECORD_IMMUTABLE';
  end if;
  select t.state into v_team_state
  from reel_private.plan p
  join reel_private.team t on t.id = p.team_id
  where p.id = old.plan_id;
  if v_team_state is distinct from 'disbanded' then
    raise sqlstate '23514' using message = 'PLAN_RECORD_IMMUTABLE';
  end if;
  return old;
end $$;

create trigger plan_version_immutable
  before update or delete on reel_private.plan_version
  for each row execute function reel_private.plan_record_immutable();
create trigger plan_version_approval_immutable
  before update or delete on reel_private.plan_version_approval
  for each row execute function reel_private.plan_record_immutable();

-- ---------------------------------------------------------------------
-- 3. Canonicalization and validation. Every writer canonicalizes
--    before receipt lookup so the idempotency payload is the
--    normalized condition set, not raw client spelling.
-- ---------------------------------------------------------------------

-- Active catalog codes only, deduplicated and sorted. Unknown,
-- retired, duplicated or oversized input is a validation error, so a
-- free-text activity can never reach a version row (Decision 5).
create function reel_private.plan_activity_canonical(p_codes text[])
returns text[] language plpgsql stable set search_path = '' as $$
declare v_codes text[];
begin
  if p_codes is null or cardinality(p_codes) < 1
     or cardinality(p_codes) > 5
     or exists (select 1 from unnest(p_codes) c where c is null) then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  select array_agg(distinct c order by c) into v_codes
  from unnest(p_codes) c;
  if cardinality(v_codes) <> cardinality(p_codes) then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  return v_codes;
end $$;

-- Catalog membership is judged after receipt lookup: retiring a code
-- must not break journal recovery of an already-applied write.
create function reel_private.plan_activity_assert_catalog(p_codes text[])
returns void language plpgsql stable set search_path = '' as $$
begin
  if exists (
      select 1 from unnest(p_codes) c
      where not exists (
        select 1 from reel_private.activity_catalog a
        where a.code = c and a.active)) then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
end $$;

-- Gender condition canonical form: null (no restriction) or
-- {"allowedCompositions": [[g, g], ...]} where each composition is a
-- sorted pair of PASS-verified gender values, deduplicated and
-- sorted. Anything else is rejected so B-3's hard filter only ever
-- reads the canonical shape (Decision 3).
create function reel_private.plan_gender_condition_canonical(
  p_condition jsonb
) returns jsonb language plpgsql stable set search_path = '' as $$
declare v_compositions jsonb;
declare v_item jsonb;
declare v_pair text[];
declare v_seen text[] := '{}';
declare v_result jsonb := '[]'::jsonb;
begin
  if p_condition is null then return null; end if;
  if jsonb_typeof(p_condition) <> 'object'
     or (select count(*) from jsonb_object_keys(p_condition)) <> 1
     or not (p_condition ? 'allowedCompositions') then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_compositions := p_condition->'allowedCompositions';
  if jsonb_typeof(v_compositions) <> 'array'
     or jsonb_array_length(v_compositions) < 1
     or jsonb_array_length(v_compositions) > 6 then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  for v_item in select value from jsonb_array_elements(v_compositions)
  loop
    if jsonb_typeof(v_item) <> 'array'
       or jsonb_array_length(v_item) <> 2
       or exists (
         select 1 from jsonb_array_elements(v_item) g
         where jsonb_typeof(g) <> 'string'
            or (g #>> '{}') not in ('male', 'female', 'other')) then
      raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
    end if;
    select array_agg(g order by g) into v_pair
    from (select e #>> '{}' as g from jsonb_array_elements(v_item) e) s;
    if array_to_string(v_pair, '+') = any (v_seen) then
      raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
    end if;
    v_seen := v_seen || array_to_string(v_pair, '+');
    v_result := v_result || jsonb_build_array(to_jsonb(v_pair));
  end loop;
  select jsonb_agg(c order by c::text) into v_result
  from jsonb_array_elements(v_result) c;
  return jsonb_build_object('allowedCompositions', v_result);
end $$;

-- Interval structure (Decision 5, PP-C-01): at least 60 minutes.
-- Futurity is asserted separately after receipt lookup so journal
-- recovery of an applied write still replays after the start passes;
-- publication re-checks futurity because approval can complete late.
create function reel_private.plan_interval_assert(
  p_starts_at timestamptz, p_ends_at timestamptz
) returns void language plpgsql stable set search_path = '' as $$
begin
  if p_starts_at is null or p_ends_at is null
     or p_ends_at - p_starts_at < interval '60 minutes' then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
end $$;

create function reel_private.plan_interval_assert_future(
  p_starts_at timestamptz
) returns void language plpgsql stable set search_path = '' as $$
begin
  if p_starts_at <= clock_timestamp() then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
end $$;

-- Version digest over the canonical condition set. D-1 binds consent
-- to terms derived from this snapshot; the digest must therefore be
-- a pure function of the stored canonical fields.
create function reel_private.plan_version_digest(
  p_activity_codes text[], p_starts_at timestamptz, p_ends_at timestamptz,
  p_region_code text, p_anywhere boolean, p_gender_condition jsonb
) returns bytea language sql immutable set search_path = '' as $$
  select extensions.digest(convert_to(normalize(jsonb_build_array(
    p_activity_codes,
    to_char(p_starts_at at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"'),
    to_char(p_ends_at at time zone 'UTC', 'YYYY-MM-DD"T"HH24:MI:SS.US"Z"'),
    p_region_code, p_anywhere, p_gender_condition)::text, NFC), 'UTF8'),
    'sha256');
$$;

-- ---------------------------------------------------------------------
-- 4. Projection. Effective status folds a lapsed interval into
--    'expired' without a worker: quota and discovery judge by time,
--    so a delayed expiry worker can neither block nor free a slot.
-- ---------------------------------------------------------------------
create function reel_private.plan_effective_status(
  p_status text, p_ends_at timestamptz
) returns text language sql stable set search_path = '' as $$
  select case
    when p_status = 'closed' then 'closed'
    when p_ends_at <= clock_timestamp() then 'expired'
    else p_status end;
$$;

create function reel_private.plan_dto(p_plan uuid, p_viewer uuid)
returns jsonb language plpgsql stable set search_path = '' as $$
declare v_p reel_private.plan%rowtype;
declare v_v reel_private.plan_version%rowtype;
declare v_t reel_private.team%rowtype;
declare v_status text;
declare v_approvals jsonb;
declare v_both_approved boolean;
begin
  select * into v_p from reel_private.plan where id = p_plan;
  if not found then return null; end if;
  select * into v_t from reel_private.team where id = v_p.team_id;
  if p_viewer is distinct from v_t.inviter
     and p_viewer is distinct from v_t.accepter then
    return null;
  end if;
  select * into v_v from reel_private.plan_version
  where id = v_p.current_version_id;
  v_status := reel_private.plan_effective_status(v_p.status, v_v.ends_at);
  select coalesce(jsonb_agg(jsonb_build_object(
      'accountId', m.member,
      'approved', exists (
        select 1 from reel_private.plan_version_approval a
        where a.plan_version_id = v_v.id and a.member = m.member
          and a.approval_round = v_p.approval_round),
      'isMe', m.member = p_viewer) order by m.member), '[]'::jsonb),
    bool_and(exists (
        select 1 from reel_private.plan_version_approval a
        where a.plan_version_id = v_v.id and a.member = m.member
          and a.approval_round = v_p.approval_round))
  into v_approvals, v_both_approved
  from (values (v_t.inviter), (v_t.accepter)) m(member);
  return jsonb_build_object(
    'planId', v_p.id,
    'teamId', v_p.team_id,
    'status', v_status,
    'publicationState', case
      when v_status = 'published' then 'published'
      when v_status in ('expired', 'closed') then v_status
      when v_p.publish_requested_by is not null
           and not coalesce(v_both_approved, false)
        then 'awaiting_teammate_approval'
      when v_status = 'paused' then 'paused'
      when v_p.publish_requested_by is not null
        then 'awaiting_teammate_approval'
      else 'draft' end,
    'revision', v_p.revision,
    'publishRequestedBy', v_p.publish_requested_by,
    'version', jsonb_build_object(
      'versionId', v_v.id,
      'versionNo', v_v.version_no,
      'activityCodes', to_jsonb(v_v.activity_codes),
      'startsAt', v_v.starts_at,
      'endsAt', v_v.ends_at,
      'regionCode', v_v.region_code,
      'anywhere', v_v.anywhere,
      'genderCondition', v_v.gender_condition,
      'digest', encode(v_v.digest, 'hex')),
    'approvals', v_approvals,
    'publishedAt', v_p.published_at,
    'expiresAt', v_p.expires_at);
end $$;

-- ---------------------------------------------------------------------
-- 5. Shared writer preamble. Canonical lock order (03 section 7.1):
--    live session -> inviter advisory -> sorted exclusive guards ->
--    capability revalidation -> team row -> plan row -> receipt.
--    Membership is judged before validation detail so a non-member
--    learns nothing about the Plan or Team (PT404, existence hiding).
-- ---------------------------------------------------------------------
create function reel_private.plan_lock_team(
  p_actor uuid, p_team uuid
) returns reel_private.team language plpgsql volatile
set search_path = '' as $$
declare v_t reel_private.team%rowtype;
begin
  select * into v_t from reel_private.team where id = p_team;
  if not found
     or (p_actor is distinct from v_t.inviter
         and p_actor is distinct from v_t.accepter) then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  perform reel_private.formation_advisory_inviter(v_t.inviter);
  perform reel_private.formation_lock_guards(
    array[v_t.inviter, v_t.accepter], true);
  perform reel_private.formation_require_formation(p_actor);
  select * into v_t from reel_private.team where id = p_team for update;
  if v_t.state <> 'active'
     or reel_private.formation_pair_blocked(v_t.inviter, v_t.accepter) then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  return v_t;
end $$;

-- Resolves a Plan to its Team for the preamble. A Plan the actor does
-- not belong to is indistinguishable from a nonexistent Plan.
create function reel_private.plan_team_of(p_actor uuid, p_plan uuid)
returns uuid language plpgsql stable set search_path = '' as $$
declare v_team uuid;
begin
  select p.team_id into v_team
  from reel_private.plan p
  join reel_private.team t on t.id = p.team_id
  where p.id = p_plan
    and (p_actor = t.inviter or p_actor = t.accepter);
  if not found then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  return v_team;
end $$;

-- D-1 cascade hook: called inside the writer transaction whenever the
-- current version is superseded (p_new_version set) or exposure ends
-- (pause/close, p_new_version null), so in-flight applications move
-- to reconsent_required atomically with the Plan change (Decision 8).
-- Until .020 exists there are no applications and this is a no-op;
-- D-1 replaces the body, never the call sites.
create function reel_private.plan_version_superseded(
  p_plan uuid, p_old_version uuid, p_new_version uuid
) returns void language sql volatile set search_path = '' as $$
  select null::void;
$$;

-- Publication attempt shared by plan_publish and plan_approve. The
-- caller holds the team row lock, which serializes every publish of
-- the team, so the quota count below cannot race (INV-PP-02): at
-- most 3 Plans count as concurrently published, judged by interval
-- time so worker delay neither blocks nor frees a slot.
create function reel_private.plan_try_publish(p_plan uuid)
returns boolean language plpgsql volatile set search_path = '' as $$
declare v_p reel_private.plan%rowtype;
declare v_v reel_private.plan_version%rowtype;
declare v_t reel_private.team%rowtype;
declare v_count bigint;
begin
  select * into v_p from reel_private.plan where id = p_plan for update;
  select * into v_t from reel_private.team where id = v_p.team_id;
  select * into v_v from reel_private.plan_version
  where id = v_p.current_version_id;
  if v_p.publish_requested_by is null
     or not exists (select 1 from reel_private.plan_version_approval a
       where a.plan_version_id = v_v.id and a.member = v_t.inviter
         and a.approval_round = v_p.approval_round)
     or not exists (select 1 from reel_private.plan_version_approval a
       where a.plan_version_id = v_v.id and a.member = v_t.accepter
         and a.approval_round = v_p.approval_round) then
    return false;
  end if;
  if v_v.starts_at <= clock_timestamp() then
    raise sqlstate 'PT409' using message = 'INVALID_STATE';
  end if;
  if not reel_private.formation_allowed(v_t.inviter)
     or not reel_private.formation_allowed(v_t.accepter) then
    raise sqlstate 'PT409' using message = 'INVALID_STATE';
  end if;
  -- Publication is an exposure decision: a code retired after the
  -- draft was written must not reach discovery (Decision 5).
  if exists (select 1 from unnest(v_v.activity_codes) c
      where not exists (
        select 1 from reel_private.activity_catalog a
        where a.code = c and a.active)) then
    raise sqlstate 'PT409' using message = 'INVALID_STATE';
  end if;
  select count(*) into v_count
  from reel_private.plan p
  join reel_private.plan_version v on v.id = p.current_version_id
  where p.team_id = v_p.team_id and p.id <> v_p.id
    and p.status = 'published'
    and p.expires_at > clock_timestamp()
    and v.ends_at > clock_timestamp();
  if v_count >= 3 then
    raise sqlstate 'PT409' using message = 'QUOTA_EXCEEDED';
  end if;
  update reel_private.plan set
    status = 'published',
    published_at = clock_timestamp(),
    expires_at = v_v.ends_at,
    revision = revision + 1,
    updated_at = clock_timestamp()
  where id = v_p.id;
  return true;
end $$;

-- Teammate notice for Plan lifecycle events. Revision is the Plan
-- revision after the write, keeping the outbox unique key monotone.
create function reel_private.plan_notify_peer(
  p_plan uuid, p_actor uuid, p_event_type text
) returns void language plpgsql volatile set search_path = '' as $$
declare v_p reel_private.plan%rowtype;
declare v_t reel_private.team%rowtype;
declare v_peer uuid;
begin
  select * into v_p from reel_private.plan where id = p_plan;
  select * into v_t from reel_private.team where id = v_p.team_id;
  v_peer := case when p_actor = v_t.inviter
    then v_t.accepter else v_t.inviter end;
  perform reel_private.formation_notify(
    v_peer, p_event_type, v_p.id, v_p.revision, 'plan', v_p.id);
end $$;

-- ---------------------------------------------------------------------
-- 6. RPCs (PP-C-01/02). All writes take p_idempotency_key; receipt
--    scope is (actor, action, target, key) with target = team for
--    create and plan otherwise. Replay re-runs the full preamble, so
--    a replay after restriction, block or disband fails exactly like
--    a fresh call, and returns the current DTO.
-- ---------------------------------------------------------------------
create function public.plan_create(
  p_team_id uuid, p_activity_codes text[],
  p_starts_at timestamptz, p_ends_at timestamptz,
  p_region_code text, p_anywhere boolean,
  p_gender_condition jsonb, p_idempotency_key uuid
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_t reel_private.team%rowtype;
declare v_codes text[];
declare v_region text;
declare v_gender jsonb;
declare v_canonical text;
declare v_replay jsonb;
declare v_plan_id uuid;
declare v_version_id uuid;
begin
  if p_team_id is null or p_idempotency_key is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  v_t := reel_private.plan_lock_team(v_actor, p_team_id);
  v_codes := reel_private.plan_activity_canonical(p_activity_codes);
  perform reel_private.plan_interval_assert(p_starts_at, p_ends_at);
  v_region := reel_private.team_condition_region_canonical(
    p_region_code, p_anywhere);
  v_gender := reel_private.plan_gender_condition_canonical(
    p_gender_condition);
  v_canonical := normalize(jsonb_build_array(
    p_team_id, v_codes,
    to_char(p_starts_at at time zone 'UTC',
      'YYYY-MM-DD"T"HH24:MI:SS.US"Z"'),
    to_char(p_ends_at at time zone 'UTC',
      'YYYY-MM-DD"T"HH24:MI:SS.US"Z"'),
    v_region, p_anywhere, v_gender)::text, NFC);
  v_replay := reel_private.receipt_lookup(
    v_actor, 'plan_create', p_team_id, p_idempotency_key, v_canonical);
  if v_replay is not null then
    return jsonb_build_object('data', reel_private.plan_dto(
      (v_replay->>'planId')::uuid, v_actor));
  end if;
  perform reel_private.plan_activity_assert_catalog(v_codes);
  perform reel_private.plan_interval_assert_future(p_starts_at);
  insert into reel_private.plan(team_id, created_by)
  values (p_team_id, v_actor) returning id into v_plan_id;
  insert into reel_private.plan_version(
    plan_id, team_id, version_no, author, activity_codes,
    starts_at, ends_at, region_code, anywhere, gender_condition, digest)
  values (v_plan_id, p_team_id, 1, v_actor, v_codes,
    p_starts_at, p_ends_at, v_region, p_anywhere, v_gender,
    reel_private.plan_version_digest(
      v_codes, p_starts_at, p_ends_at, v_region, p_anywhere, v_gender))
  returning id into v_version_id;
  update reel_private.plan set current_version_id = v_version_id
  where id = v_plan_id;
  perform reel_private.receipt_store(
    v_actor, 'plan_create', p_team_id, p_idempotency_key, v_canonical,
    jsonb_build_object('planId', v_plan_id));
  perform reel_private.formation_operation_record(
    'plan_create', v_plan_id, p_idempotency_key);
  perform reel_private.plan_notify_peer(
    v_plan_id, v_actor, 'plan.created');
  return jsonb_build_object('data',
    reel_private.plan_dto(v_plan_id, v_actor));
end $$;

create function public.plan_update(
  p_plan_id uuid, p_expected_revision bigint, p_activity_codes text[],
  p_starts_at timestamptz, p_ends_at timestamptz,
  p_region_code text, p_anywhere boolean,
  p_gender_condition jsonb, p_idempotency_key uuid
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_team uuid;
declare v_t reel_private.team%rowtype;
declare v_p reel_private.plan%rowtype;
declare v_codes text[];
declare v_region text;
declare v_gender jsonb;
declare v_canonical text;
declare v_replay jsonb;
declare v_old_version uuid;
declare v_version_id uuid;
declare v_version_no bigint;
begin
  if p_plan_id is null or p_expected_revision is null
     or p_expected_revision < 1 or p_idempotency_key is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  v_team := reel_private.plan_team_of(v_actor, p_plan_id);
  v_t := reel_private.plan_lock_team(v_actor, v_team);
  select * into v_p from reel_private.plan
  where id = p_plan_id for update;
  v_codes := reel_private.plan_activity_canonical(p_activity_codes);
  perform reel_private.plan_interval_assert(p_starts_at, p_ends_at);
  v_region := reel_private.team_condition_region_canonical(
    p_region_code, p_anywhere);
  v_gender := reel_private.plan_gender_condition_canonical(
    p_gender_condition);
  v_canonical := normalize(jsonb_build_array(
    p_plan_id, p_expected_revision, v_codes,
    to_char(p_starts_at at time zone 'UTC',
      'YYYY-MM-DD"T"HH24:MI:SS.US"Z"'),
    to_char(p_ends_at at time zone 'UTC',
      'YYYY-MM-DD"T"HH24:MI:SS.US"Z"'),
    v_region, p_anywhere, v_gender)::text, NFC);
  v_replay := reel_private.receipt_lookup(
    v_actor, 'plan_update', p_plan_id, p_idempotency_key, v_canonical);
  if v_replay is not null then
    return jsonb_build_object('data',
      reel_private.plan_dto(p_plan_id, v_actor));
  end if;
  perform reel_private.plan_activity_assert_catalog(v_codes);
  perform reel_private.plan_interval_assert_future(p_starts_at);
  if v_p.revision <> p_expected_revision then
    raise sqlstate 'PT409' using message = 'VERSION_CONFLICT';
  end if;
  if v_p.status = 'closed' then
    raise sqlstate 'PT409' using message = 'INVALID_STATE';
  end if;
  v_old_version := v_p.current_version_id;
  select coalesce(max(version_no), 0) + 1 into v_version_no
  from reel_private.plan_version where plan_id = p_plan_id;
  insert into reel_private.plan_version(
    plan_id, team_id, version_no, author, activity_codes,
    starts_at, ends_at, region_code, anywhere, gender_condition, digest)
  values (p_plan_id, v_team, v_version_no, v_actor, v_codes,
    p_starts_at, p_ends_at, v_region, p_anywhere, v_gender,
    reel_private.plan_version_digest(
      v_codes, p_starts_at, p_ends_at, v_region, p_anywhere, v_gender))
  returning id into v_version_id;
  -- Condition change: exposure stops immediately and approvals reset
  -- structurally (the new version has none) until both teammates
  -- re-approve and publication is requested again (Decision 1).
  update reel_private.plan set
    current_version_id = v_version_id,
    status = case
      when status = 'expired' then 'draft'
      when exists (select 1 from reel_private.plan_version ov
        where ov.id = v_old_version
          and ov.ends_at <= clock_timestamp()) then 'draft'
      when status = 'published' then 'paused'
      else status end,
    approval_round = approval_round + 1,
    publish_requested_by = null,
    published_at = null,
    expires_at = null,
    revision = revision + 1,
    updated_at = clock_timestamp()
  where id = p_plan_id;
  perform reel_private.plan_version_superseded(
    p_plan_id, v_old_version, v_version_id);
  perform reel_private.receipt_store(
    v_actor, 'plan_update', p_plan_id, p_idempotency_key, v_canonical,
    jsonb_build_object('planId', p_plan_id, 'versionId', v_version_id));
  perform reel_private.formation_operation_record(
    'plan_update', p_plan_id, p_idempotency_key);
  perform reel_private.plan_notify_peer(
    p_plan_id, v_actor, 'plan.updated');
  return jsonb_build_object('data',
    reel_private.plan_dto(p_plan_id, v_actor));
end $$;

create function public.plan_publish(
  p_plan_id uuid, p_version_id uuid, p_idempotency_key uuid
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_team uuid;
declare v_t reel_private.team%rowtype;
declare v_p reel_private.plan%rowtype;
declare v_canonical text;
declare v_replay jsonb;
declare v_published boolean;
declare v_inserted boolean;
begin
  if p_plan_id is null or p_version_id is null
     or p_idempotency_key is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  v_team := reel_private.plan_team_of(v_actor, p_plan_id);
  v_t := reel_private.plan_lock_team(v_actor, v_team);
  select * into v_p from reel_private.plan
  where id = p_plan_id for update;
  v_canonical := normalize(jsonb_build_array(
    p_plan_id, p_version_id)::text, NFC);
  v_replay := reel_private.receipt_lookup(
    v_actor, 'plan_publish', p_plan_id, p_idempotency_key, v_canonical);
  if v_replay is not null then
    return jsonb_build_object('data',
      reel_private.plan_dto(p_plan_id, v_actor));
  end if;
  if v_p.current_version_id is distinct from p_version_id
     or v_p.status in ('closed', 'expired') then
    raise sqlstate 'PT409' using message = 'INVALID_STATE';
  end if;
  if v_p.status = 'published'
     or exists (select 1 from reel_private.plan_version v
       where v.id = p_version_id
         and v.ends_at <= clock_timestamp()) then
    raise sqlstate 'PT409' using message = 'INVALID_STATE';
  end if;
  insert into reel_private.plan_version_approval(
    plan_version_id, plan_id, member, approval_round)
  values (p_version_id, p_plan_id, v_actor, v_p.approval_round)
  on conflict do nothing
  returning true into v_inserted;
  if coalesce(v_inserted, false)
     or v_p.publish_requested_by is distinct from v_actor then
    update reel_private.plan set
      publish_requested_by = v_actor,
      revision = revision + 1,
      updated_at = clock_timestamp()
    where id = p_plan_id;
    v_published := reel_private.plan_try_publish(p_plan_id);
    perform reel_private.plan_notify_peer(
      p_plan_id, v_actor,
      case when v_published then 'plan.published'
           else 'plan.publish_requested' end);
  else
    v_published := false;
  end if;
  perform reel_private.receipt_store(
    v_actor, 'plan_publish', p_plan_id, p_idempotency_key, v_canonical,
    jsonb_build_object('planId', p_plan_id, 'published', v_published));
  perform reel_private.formation_operation_record(
    'plan_publish', p_plan_id, p_idempotency_key);
  return jsonb_build_object('data',
    reel_private.plan_dto(p_plan_id, v_actor));
end $$;

create function public.plan_approve(
  p_plan_id uuid, p_version_id uuid, p_idempotency_key uuid
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_team uuid;
declare v_t reel_private.team%rowtype;
declare v_p reel_private.plan%rowtype;
declare v_canonical text;
declare v_replay jsonb;
declare v_published boolean;
declare v_inserted boolean;
begin
  if p_plan_id is null or p_version_id is null
     or p_idempotency_key is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  v_team := reel_private.plan_team_of(v_actor, p_plan_id);
  v_t := reel_private.plan_lock_team(v_actor, v_team);
  select * into v_p from reel_private.plan
  where id = p_plan_id for update;
  v_canonical := normalize(jsonb_build_array(
    p_plan_id, p_version_id)::text, NFC);
  v_replay := reel_private.receipt_lookup(
    v_actor, 'plan_approve', p_plan_id, p_idempotency_key, v_canonical);
  if v_replay is not null then
    return jsonb_build_object('data',
      reel_private.plan_dto(p_plan_id, v_actor));
  end if;
  if v_p.current_version_id is distinct from p_version_id
     or v_p.status in ('closed', 'expired', 'published')
     or exists (select 1 from reel_private.plan_version v
       where v.id = p_version_id
         and v.ends_at <= clock_timestamp()) then
    raise sqlstate 'PT409' using message = 'INVALID_STATE';
  end if;
  insert into reel_private.plan_version_approval(
    plan_version_id, plan_id, member, approval_round)
  values (p_version_id, p_plan_id, v_actor, v_p.approval_round)
  on conflict do nothing
  returning true into v_inserted;
  if coalesce(v_inserted, false) then
    update reel_private.plan set
      revision = revision + 1,
      updated_at = clock_timestamp()
    where id = p_plan_id;
    v_published := reel_private.plan_try_publish(p_plan_id);
    perform reel_private.plan_notify_peer(
      p_plan_id, v_actor,
      case when v_published then 'plan.published'
           else 'plan.approved' end);
  else
    v_published := false;
  end if;
  perform reel_private.receipt_store(
    v_actor, 'plan_approve', p_plan_id, p_idempotency_key, v_canonical,
    jsonb_build_object('planId', p_plan_id, 'published', v_published));
  perform reel_private.formation_operation_record(
    'plan_approve', p_plan_id, p_idempotency_key);
  return jsonb_build_object('data',
    reel_private.plan_dto(p_plan_id, v_actor));
end $$;

create function public.plan_pause(
  p_plan_id uuid, p_idempotency_key uuid
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_team uuid;
declare v_t reel_private.team%rowtype;
declare v_p reel_private.plan%rowtype;
declare v_canonical text;
declare v_replay jsonb;
begin
  if p_plan_id is null or p_idempotency_key is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  v_team := reel_private.plan_team_of(v_actor, p_plan_id);
  v_t := reel_private.plan_lock_team(v_actor, v_team);
  select * into v_p from reel_private.plan
  where id = p_plan_id for update;
  v_canonical := normalize(jsonb_build_array(p_plan_id)::text, NFC);
  v_replay := reel_private.receipt_lookup(
    v_actor, 'plan_pause', p_plan_id, p_idempotency_key, v_canonical);
  if v_replay is not null then
    return jsonb_build_object('data',
      reel_private.plan_dto(p_plan_id, v_actor));
  end if;
  if v_p.status = 'closed'
     or (v_p.status <> 'published'
         and v_p.publish_requested_by is null) then
    raise sqlstate 'PT409' using message = 'INVALID_STATE';
  end if;
  update reel_private.plan set
    status = case when status = 'published' then 'paused' else status end,
    approval_round = approval_round + 1,
    publish_requested_by = null,
    published_at = null,
    expires_at = null,
    revision = revision + 1,
    updated_at = clock_timestamp()
  where id = p_plan_id;
  perform reel_private.plan_version_superseded(
    p_plan_id, v_p.current_version_id, null);
  perform reel_private.receipt_store(
    v_actor, 'plan_pause', p_plan_id, p_idempotency_key, v_canonical,
    jsonb_build_object('planId', p_plan_id));
  perform reel_private.formation_operation_record(
    'plan_pause', p_plan_id, p_idempotency_key);
  perform reel_private.plan_notify_peer(
    p_plan_id, v_actor, 'plan.paused');
  return jsonb_build_object('data',
    reel_private.plan_dto(p_plan_id, v_actor));
end $$;

create function public.plan_close(
  p_plan_id uuid, p_idempotency_key uuid
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_team uuid;
declare v_t reel_private.team%rowtype;
declare v_p reel_private.plan%rowtype;
declare v_canonical text;
declare v_replay jsonb;
begin
  if p_plan_id is null or p_idempotency_key is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  v_team := reel_private.plan_team_of(v_actor, p_plan_id);
  v_t := reel_private.plan_lock_team(v_actor, v_team);
  select * into v_p from reel_private.plan
  where id = p_plan_id for update;
  v_canonical := normalize(jsonb_build_array(p_plan_id)::text, NFC);
  v_replay := reel_private.receipt_lookup(
    v_actor, 'plan_close', p_plan_id, p_idempotency_key, v_canonical);
  if v_replay is not null then
    return jsonb_build_object('data',
      reel_private.plan_dto(p_plan_id, v_actor));
  end if;
  if v_p.status = 'closed' then
    raise sqlstate 'PT409' using message = 'INVALID_STATE';
  end if;
  update reel_private.plan set
    status = 'closed',
    publish_requested_by = null,
    published_at = null,
    expires_at = null,
    closed_at = clock_timestamp(),
    revision = revision + 1,
    updated_at = clock_timestamp()
  where id = p_plan_id;
  perform reel_private.plan_version_superseded(
    p_plan_id, v_p.current_version_id, null);
  perform reel_private.receipt_store(
    v_actor, 'plan_close', p_plan_id, p_idempotency_key, v_canonical,
    jsonb_build_object('planId', p_plan_id));
  perform reel_private.formation_operation_record(
    'plan_close', p_plan_id, p_idempotency_key);
  perform reel_private.plan_notify_peer(
    p_plan_id, v_actor, 'plan.closed');
  return jsonb_build_object('data',
    reel_private.plan_dto(p_plan_id, v_actor));
end $$;

create function public.plan_get(p_plan_id uuid)
returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_team uuid;
declare v_t reel_private.team%rowtype;
declare v_dto jsonb;
begin
  if p_plan_id is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  v_team := reel_private.plan_team_of(v_actor, p_plan_id);
  v_t := reel_private.plan_lock_team(v_actor, v_team);
  v_dto := reel_private.plan_dto(p_plan_id, v_actor);
  if v_dto is null then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  return jsonb_build_object('data', v_dto);
end $$;

create function public.plan_list_mine(p_team_id uuid)
returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_t reel_private.team%rowtype;
declare v_plans jsonb;
begin
  if p_team_id is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  v_t := reel_private.plan_lock_team(v_actor, p_team_id);
  select coalesce(jsonb_agg(
      reel_private.plan_dto(p.id, v_actor)
      order by p.created_at desc, p.id desc), '[]'::jsonb)
  into v_plans
  from reel_private.plan p where p.team_id = p_team_id;
  return jsonb_build_object('data',
    jsonb_build_object('plans', v_plans));
end $$;

-- ---------------------------------------------------------------------
-- 7. Inbox relation for kind='plan' (B-1 extension point). A Plan
--    notice is listable only for a current teammate of the owning
--    active Team, for an event this slice emitted about that Plan.
--    Other Sprint 1 kinds stay fail-closed until their slices wire
--    them. Block between teammates disbands the Team, so the active
--    check also covers the block cascade.
-- ---------------------------------------------------------------------
create or replace function reel_private.sprint1_inbox_relation(
  p_actor uuid, p_kind text, p_destination uuid, p_event uuid
) returns boolean language plpgsql stable set search_path = '' as $$
declare v_event_type text;
declare v_aggregate uuid;
begin
  if p_actor is null or p_kind is distinct from 'plan'
     or p_destination is null then
    return false;
  end if;
  select o.event_type, o.aggregate_id into v_event_type, v_aggregate
  from reel_private.outbox o
  where o.id = p_event and o.recipient = p_actor;
  if not found or v_aggregate is distinct from p_destination
     or v_event_type not in (
       'plan.created', 'plan.updated', 'plan.publish_requested',
       'plan.approved', 'plan.published', 'plan.paused', 'plan.closed') then
    return false;
  end if;
  return exists (
    select 1 from reel_private.plan p
    join reel_private.team t on t.id = p.team_id
    where p.id = p_destination and t.state = 'active'
      and (p_actor = t.inviter or p_actor = t.accepter)
      and not reel_private.formation_pair_blocked(t.inviter, t.accepter));
end $$;

revoke all on all tables in schema reel_private
  from public, anon, authenticated, service_role;
revoke execute on all functions in schema reel_private
  from public, anon, authenticated, service_role;
revoke execute on function
  public.plan_create(uuid, text[], timestamptz, timestamptz, text,
    boolean, jsonb, uuid),
  public.plan_update(uuid, bigint, text[], timestamptz, timestamptz,
    text, boolean, jsonb, uuid),
  public.plan_publish(uuid, uuid, uuid),
  public.plan_approve(uuid, uuid, uuid),
  public.plan_pause(uuid, uuid),
  public.plan_close(uuid, uuid),
  public.plan_get(uuid),
  public.plan_list_mine(uuid)
  from public, anon, service_role;
grant execute on function
  public.plan_create(uuid, text[], timestamptz, timestamptz, text,
    boolean, jsonb, uuid),
  public.plan_update(uuid, bigint, text[], timestamptz, timestamptz,
    text, boolean, jsonb, uuid),
  public.plan_publish(uuid, uuid, uuid),
  public.plan_approve(uuid, uuid, uuid),
  public.plan_pause(uuid, uuid),
  public.plan_close(uuid, uuid),
  public.plan_get(uuid),
  public.plan_list_mine(uuid)
  to authenticated;
