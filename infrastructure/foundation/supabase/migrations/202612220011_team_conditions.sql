-- R2-C team profile and matching-condition backend. Gate 2a isolated local
-- implementation only. TEAM-11 (team profile) and the COND family owned by
-- R2-C: COND-01 save a new condition version, COND-02 read the current
-- draft, and the peer approve/reject decision on the current version.
-- R2-D owns the public block writer/cascade, R2-E owns SwiftUI, R3 owns
-- the Credit Ledger and R4 owns Matching Rounds; none of those are
-- implemented here. No real SMS/APNs/PASS/provider integration and no
-- official B6/R2/Gate promotion.
--
-- Revision model (separate revisions, per the canonical contracts):
--   * Team lifecycle revision (reel_private.team.revision) is unchanged
--     and is not touched by profile/condition writes.
--   * Team profile has its own revision with expected-revision CAS.
--   * Matching conditions are immutable versions. Every save creates a
--     new version (expected base version CAS), the author auto-approves
--     that exact version, and the peer decision is recorded against that
--     exact version. A peer approval of an older version never applies
--     to a newer version. Only when both members have approved the same
--     current version is the condition state 'approved'. The version row
--     plus its two approval rows are the immutable snapshot source a
--     future R4 Matching Round copies; R4 must re-verify under the
--     canonical locks (see TEAM_CONDITION_HANDOFF.md, Phase 3).
--
-- Technical limits that are NOT product policy (fail-closed input bounds
-- only, to be replaced by the canonical region/schedule contract when it
-- is frozen in R2-E/B4): schedule dates at most 31, total hour slots at
-- most 744, dates within today (Asia/Seoul) .. today+366 days, and the
-- region-code shape ^[가-힣]{1,12}[구시군]$ with the profile region
-- rule's broad-region exclusion (특별시/광역시 and 서울시 etc. are too
-- broad, .003/.004) or anywhere. Exact GPS and personal conditions are
-- not condition inputs; unknown JSON fields are rejected so they cannot
-- be smuggled in. No canonical minimum exists for schedule days or
-- activities, so an empty day list and zero activities are storable
-- drafts; R4 re-validates usability at matching start.

-- ---------------------------------------------------------------------
-- TEAM-R2B-07 hardening (forward replacement, signatures and ACL kept).
-- Internal primitives fail closed on NULL arguments before R2-C consumes
-- them. The anonymous TEAM-03 preview path (NULL viewer, 'preview'
-- stage, nickname only) is preserved.
-- ---------------------------------------------------------------------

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

create or replace function reel_private.team_profile_summary(
  p_viewer uuid, p_subject uuid
) returns jsonb language plpgsql stable set search_path = '' as $$
declare v_base jsonb;
declare v_intro text;
declare v_region text;
declare v_interests jsonb;
begin
  -- A NULL viewer never receives Team-stage disclosure.
  if p_viewer is null or p_subject is null
     or not reel_private.formation_allowed(p_subject)
     or (p_viewer <> p_subject
         and reel_private.formation_pair_blocked(p_viewer, p_subject)) then
    return jsonb_build_object(
      'nickname', null, 'photoRef', null,
      'intro', null, 'region', null, 'interestIds', '[]'::jsonb);
  end if;
  v_base := reel_private.formation_profile_summary(p_viewer, p_subject, 'waiting');
  select p.intro, p.region into v_intro, v_region
  from reel_private.profile p where p.account_id = p_subject;
  select coalesce(jsonb_agg(u.interest_id order by u.interest_id), '[]'::jsonb)
    into v_interests
  from reel_private.user_interest u where u.account_id = p_subject;
  return v_base || jsonb_build_object(
    'intro', v_intro, 'region', v_region, 'interestIds', v_interests);
end $$;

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
  perform reel_private.formation_notify(
    v_partner, 'formation.team.disbanded', p_team, v_revision,
    'team', p_team);
  return jsonb_build_object(
    'team', reel_private.team_minimal_projection(p_team),
    'alreadyDisbanded', false,
    'partner', v_partner);
end $$;

-- ---------------------------------------------------------------------
-- R2-C schema. Team membership, lifecycle and the active-pair registry
-- are reused from R2-B and are not duplicated here.
-- ---------------------------------------------------------------------

create table reel_private.team_profile (
  team_id uuid primary key references reel_private.team(id),
  name text not null,
  intro text,
  revision bigint not null check (revision > 0),
  updated_by uuid not null references reel_private.user_account(id),
  created_at timestamptz not null default clock_timestamp(),
  updated_at timestamptz not null default clock_timestamp(),
  check (name = normalize(name, NFC) and name !~ '[[:cntrl:]]'
         and length(name) between 1 and 1024),
  check (intro is null or (intro = normalize(intro, NFC)
         and intro !~ '[[:cntrl:]]' and length(intro) between 1 and 2048))
);

create table reel_private.team_condition_version (
  id uuid primary key default gen_random_uuid(),
  team_id uuid not null references reel_private.team(id),
  version bigint not null check (version > 0),
  author uuid not null references reel_private.user_account(id),
  schedule jsonb not null check (jsonb_typeof(schedule) = 'object'),
  activities jsonb not null check (jsonb_typeof(activities) = 'array'),
  region_code text,
  anywhere boolean not null,
  timezone text not null default 'Asia/Seoul' check (timezone = 'Asia/Seoul'),
  created_at timestamptz not null default clock_timestamp(),
  unique (team_id, version),
  unique (id, team_id),
  check ((anywhere and region_code is null)
         or (not anywhere and region_code is not null)),
  check (region_code is null
         or (region_code ~ '^[가-힣]{1,12}[구시군]$'
             and region_code !~ '(특별시|광역시)$'
             and region_code not in
               ('서울시', '부산시', '대구시', '인천시', '대전시', '울산시'))),
  check (jsonb_array_length(activities) <= 5)
);

create table reel_private.team_condition_approval (
  condition_version_id uuid not null,
  team_id uuid not null,
  member uuid not null references reel_private.user_account(id),
  decision text not null check (decision in ('approved', 'rejected')),
  decided_at timestamptz not null default clock_timestamp(),
  primary key (condition_version_id, member),
  foreign key (condition_version_id, team_id)
    references reel_private.team_condition_version(id, team_id)
);
create index team_condition_approval_team_idx
  on reel_private.team_condition_approval(team_id, condition_version_id);

create table reel_private.team_condition_state (
  team_id uuid primary key references reel_private.team(id),
  current_version_id uuid not null,
  current_version bigint not null check (current_version > 0),
  state text not null
    check (state in ('awaiting_peer', 'approved', 'rejected')),
  updated_at timestamptz not null default clock_timestamp(),
  foreign key (current_version_id, team_id)
    references reel_private.team_condition_version(id, team_id)
);

alter table reel_private.team_profile enable row level security;
alter table reel_private.team_condition_version enable row level security;
alter table reel_private.team_condition_approval enable row level security;
alter table reel_private.team_condition_state enable row level security;

-- Immutability: a condition version's content and an approval row can
-- never be updated. Deletes are only possible after the Team is
-- disbanded (retention purge of a terminated Team, in one transaction
-- with the state row); an active Team's history cannot be removed and
-- a disbanded Team's records are never restored by any writer.
create function reel_private.team_condition_immutable() returns trigger
language plpgsql volatile security definer set search_path = '' as $$
declare v_team_state text;
begin
  if tg_op = 'UPDATE' then
    raise sqlstate '23514' using message = 'TEAM_CONDITION_IMMUTABLE';
  end if;
  select state into v_team_state from reel_private.team
  where id = old.team_id;
  if v_team_state is distinct from 'disbanded' then
    raise sqlstate '23514' using message = 'TEAM_CONDITION_IMMUTABLE';
  end if;
  return old;
end $$;
create trigger team_condition_version_immutable
  before update or delete on reel_private.team_condition_version
  for each row execute function reel_private.team_condition_immutable();
create trigger team_condition_approval_immutable
  before update or delete on reel_private.team_condition_approval
  for each row execute function reel_private.team_condition_immutable();

-- Profile revision is monotonic by exactly one and the row cannot move
-- to another Team. Writes require an active Team (a disbanded Team's
-- profile is audit-only); deletion follows the disbanded-only purge
-- rule. The deferred trigger below also rejects a write that is
-- followed by dissolution inside the same transaction, so dissolution
-- is always its own transaction after writes commit.
create function reel_private.team_profile_guard() returns trigger
language plpgsql volatile security definer set search_path = '' as $$
declare v_team_state text;
begin
  if tg_op in ('INSERT', 'UPDATE') then
    select state into v_team_state from reel_private.team
    where id = new.team_id;
    if v_team_state is distinct from 'active' then
      raise sqlstate '23514' using message = 'TEAM_PROFILE_REVISION_DRIFT';
    end if;
  end if;
  if tg_op = 'INSERT' then
    if new.revision <> 1 then
      raise sqlstate '23514' using message = 'TEAM_PROFILE_REVISION_DRIFT';
    end if;
    return new;
  elsif tg_op = 'UPDATE' then
    if new.team_id is distinct from old.team_id
       or new.revision <> old.revision + 1 then
      raise sqlstate '23514' using message = 'TEAM_PROFILE_REVISION_DRIFT';
    end if;
    return new;
  end if;
  select state into v_team_state from reel_private.team
  where id = old.team_id;
  if v_team_state is distinct from 'disbanded' then
    raise sqlstate '23514' using message = 'TEAM_PROFILE_REVISION_DRIFT';
  end if;
  return old;
end $$;
create trigger team_profile_revision_guard
  before insert or update or delete on reel_private.team_profile
  for each row execute function reel_private.team_profile_guard();
create function reel_private.team_profile_consistent() returns trigger
language plpgsql volatile security definer set search_path = '' as $$
begin
  if exists (select 1 from reel_private.team
             where id = new.team_id and state = 'disbanded') then
    raise sqlstate '23514' using message = 'TEAM_PROFILE_REVISION_DRIFT';
  end if;
  return null;
end $$;
create constraint trigger team_profile_consistency
  after insert or update on reel_private.team_profile
  deferrable initially deferred
  for each row execute function reel_private.team_profile_consistent();

-- Deferred cross-row consistency, judged on the final state at commit
-- (creation inserts version, author approval and state in one
-- transaction). SECURITY DEFINER because the deferred trigger fires at
-- commit after the calling RPC restored the client role.
--   * No state row means no version rows (unwritten is distinct from
--     awaiting_peer).
--   * The state pointer names the maximum version of the Team.
--   * Every version carries its author's 'approved' row; the only other
--     possible approval row is the peer's, so approvals always belong
--     to Team members and never mix across versions.
--   * awaiting_peer = author approval only; approved = both members
--     approved the current version; rejected = author approved and the
--     peer rejected the current version.
create function reel_private.team_condition_consistent() returns trigger
language plpgsql volatile security definer set search_path = '' as $$
declare v_team_id uuid;
declare v_t reel_private.team%rowtype;
declare v_s reel_private.team_condition_state%rowtype;
declare v_has_state boolean;
declare v_max bigint;
declare v_current reel_private.team_condition_version%rowtype;
declare v_peer uuid;
declare v_author_decision text;
declare v_peer_decision text;
declare v_bad boolean;
begin
  v_team_id := case when tg_op = 'DELETE' then old.team_id else new.team_id end;
  select * into v_t from reel_private.team where id = v_team_id;
  if not found then
    if exists (select 1 from reel_private.team_condition_state s
               where s.team_id = v_team_id)
       or exists (select 1 from reel_private.team_condition_version v
                  where v.team_id = v_team_id) then
      raise sqlstate '23514' using message = 'TEAM_CONDITION_DRIFT';
    end if;
    return null;
  end if;
  -- A write followed by dissolution in the same transaction cannot
  -- commit; only the retention purge (deletes) may touch a disbanded
  -- Team's rows. Dissolution is its own transaction after writes commit.
  if v_t.state = 'disbanded' and tg_op in ('INSERT', 'UPDATE') then
    raise sqlstate '23514' using message = 'TEAM_CONDITION_DRIFT';
  end if;
  select * into v_s from reel_private.team_condition_state
  where team_id = v_team_id;
  if not found then
    if exists (select 1 from reel_private.team_condition_version v
               where v.team_id = v_team_id) then
      raise sqlstate '23514' using message = 'TEAM_CONDITION_DRIFT';
    end if;
    return null;
  end if;
  select max(version) into v_max from reel_private.team_condition_version
  where team_id = v_team_id;
  select * into v_current from reel_private.team_condition_version
  where id = v_s.current_version_id and team_id = v_team_id;
  if not found or v_s.current_version <> v_max
     or v_current.version <> v_s.current_version then
    raise sqlstate '23514' using message = 'TEAM_CONDITION_DRIFT';
  end if;
  -- Every version: author is a member with an 'approved' row, and no
  -- approval row belongs to a non-member or duplicates a member.
  select exists (
    select 1 from reel_private.team_condition_version v
    where v.team_id = v_team_id
      and (v.author not in (v_t.inviter, v_t.accepter)
           or not exists (
             select 1 from reel_private.team_condition_approval a
             where a.condition_version_id = v.id
               and a.member = v.author and a.decision = 'approved')
           or exists (
             select 1 from reel_private.team_condition_approval a
             where a.condition_version_id = v.id
               and a.member not in (v_t.inviter, v_t.accepter)))
  ) into v_bad;
  if v_bad then
    raise sqlstate '23514' using message = 'TEAM_CONDITION_DRIFT';
  end if;
  v_peer := case when v_current.author = v_t.inviter
    then v_t.accepter else v_t.inviter end;
  select decision into v_author_decision
  from reel_private.team_condition_approval
  where condition_version_id = v_current.id and member = v_current.author;
  select decision into v_peer_decision
  from reel_private.team_condition_approval
  where condition_version_id = v_current.id and member = v_peer;
  if v_author_decision is distinct from 'approved'
     or (v_s.state = 'awaiting_peer' and v_peer_decision is not null)
     or (v_s.state = 'approved' and v_peer_decision is distinct from 'approved')
     or (v_s.state = 'rejected' and v_peer_decision is distinct from 'rejected') then
    raise sqlstate '23514' using message = 'TEAM_CONDITION_DRIFT';
  end if;
  return null;
end $$;
create constraint trigger team_condition_state_consistency
  after insert or update or delete on reel_private.team_condition_state
  deferrable initially deferred
  for each row execute function reel_private.team_condition_consistent();
create constraint trigger team_condition_version_consistency
  after insert or update or delete on reel_private.team_condition_version
  deferrable initially deferred
  for each row execute function reel_private.team_condition_consistent();
create constraint trigger team_condition_approval_consistency
  after insert or update or delete on reel_private.team_condition_approval
  deferrable initially deferred
  for each row execute function reel_private.team_condition_consistent();

-- Write guards, enforced at statement time for every writer (RPC or
-- direct SQL), not only the public RPCs:
--   * No version, approval or state write on a disbanded Team; retained
--     rows are audit-only and are never restored or extended.
--   * Version numbers are sequential (max+1); no gap versions.
--   * An approval row can only be created for the Team's latest
--     version, so a peer decision cannot be attached to a superseded
--     version after a newer version exists. The author auto-approval
--     (new version is latest) and the peer decision (current version is
--     latest by the deferred pointer check) both satisfy this.
-- The deferred consistency trigger additionally rejects an
-- insert/update followed by dissolution in the same transaction.
create function reel_private.team_condition_write_guard() returns trigger
language plpgsql volatile security definer set search_path = '' as $$
declare v_team_state text;
declare v_max bigint;
begin
  select state into v_team_state from reel_private.team
  where id = new.team_id;
  if v_team_state is distinct from 'active' then
    raise sqlstate '23514' using message = 'TEAM_CONDITION_DRIFT';
  end if;
  if tg_table_name = 'team_condition_version' then
    select coalesce(max(version), 0) into v_max
    from reel_private.team_condition_version where team_id = new.team_id;
    if new.version <> v_max + 1 then
      raise sqlstate '23514' using message = 'TEAM_CONDITION_DRIFT';
    end if;
  elsif tg_table_name = 'team_condition_approval' then
    select max(version) into v_max
    from reel_private.team_condition_version where team_id = new.team_id;
    if not exists (
      select 1 from reel_private.team_condition_version v
      where v.id = new.condition_version_id and v.version = v_max
    ) then
      raise sqlstate '23514' using message = 'TEAM_CONDITION_DRIFT';
    end if;
  end if;
  return new;
end $$;
create trigger team_condition_version_write_guard
  before insert on reel_private.team_condition_version
  for each row execute function reel_private.team_condition_write_guard();
create trigger team_condition_approval_write_guard
  before insert on reel_private.team_condition_approval
  for each row execute function reel_private.team_condition_write_guard();
create trigger team_condition_state_write_guard
  before insert or update on reel_private.team_condition_state
  for each row execute function reel_private.team_condition_write_guard();

-- ---------------------------------------------------------------------
-- Input validation. All checks are server-side; lengths are grapheme
-- counts (UAX #29 helper from .004) after trim and NFC normalization.
-- ---------------------------------------------------------------------

create function reel_private.team_text_normalize(
  p_value text, p_max integer, p_required boolean
) returns text language plpgsql stable set search_path = '' as $$
declare v_text text;
begin
  if p_value is null then
    if p_required then
      raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
    end if;
    return null;
  end if;
  v_text := normalize(
    regexp_replace(p_value, '^[[:space:]]+|[[:space:]]+$', '', 'g'), NFC);
  if v_text = '' then
    if p_required then
      raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
    end if;
    return null;
  end if;
  if v_text ~ '[[:cntrl:]]'
     or reel_private.grapheme_count(v_text) > p_max then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  return v_text;
end $$;

-- Structural schedule validation and canonicalization. Input shape:
--   {"timezone":"Asia/Seoul",
--    "days":[{"date":"2026-12-25","hourSlots":[18,19]}]}
-- Unknown fields at either level are rejected (exact GPS, personal
-- conditions and any other smuggled input). The canonical form sorts
-- days by date and hour slots ascending; duplicate dates/hours are
-- rejected. Time-dependent bounds (past slots, +366 days) are checked
-- separately after idempotency replay so a retry after a slot passes
-- still replays instead of failing validation.
create function reel_private.team_condition_schedule_canonical(
  p_schedule jsonb
) returns jsonb language plpgsql immutable set search_path = '' as $$
declare v_day jsonb;
declare v_date_text text;
declare v_date date;
declare v_hours jsonb;
declare v_hour jsonb;
declare v_hour_int integer;
declare v_seen_dates date[] := '{}';
declare v_seen_hours integer[];
declare v_total_slots integer := 0;
declare v_days jsonb := '[]'::jsonb;
begin
  if p_schedule is null or jsonb_typeof(p_schedule) <> 'object'
     or (select count(*) from jsonb_object_keys(p_schedule)) <> 2
     or not (p_schedule ? 'timezone') or not (p_schedule ? 'days')
     or p_schedule->>'timezone' is distinct from 'Asia/Seoul'
     or jsonb_typeof(p_schedule->'days') <> 'array'
     or jsonb_array_length(p_schedule->'days') > 31 then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  for v_day in select value from jsonb_array_elements(p_schedule->'days') loop
    if jsonb_typeof(v_day) <> 'object'
       or (select count(*) from jsonb_object_keys(v_day)) <> 2
       or not (v_day ? 'date') or not (v_day ? 'hourSlots')
       or jsonb_typeof(v_day->'date') <> 'string'
       or jsonb_typeof(v_day->'hourSlots') <> 'array' then
      raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
    end if;
    v_date_text := v_day->>'date';
    if v_date_text !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then
      raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
    end if;
    begin
      v_date := v_date_text::date;
    exception when others then
      raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
    end;
    if v_date = any (v_seen_dates) then
      raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
    end if;
    v_seen_dates := v_seen_dates || v_date;
    v_hours := v_day->'hourSlots';
    if jsonb_array_length(v_hours) < 1 or jsonb_array_length(v_hours) > 24 then
      raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
    end if;
    v_seen_hours := '{}';
    for v_hour in select value from jsonb_array_elements(v_hours) loop
      if jsonb_typeof(v_hour) <> 'number'
         or (v_hour #>> '{}') !~ '^(0|[1-9][0-9]*)$' then
        raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
      end if;
      v_hour_int := (v_hour #>> '{}')::integer;
      if v_hour_int > 23 or v_hour_int = any (v_seen_hours) then
        raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
      end if;
      v_seen_hours := v_seen_hours || v_hour_int;
    end loop;
    v_total_slots := v_total_slots + jsonb_array_length(v_hours);
    if v_total_slots > 744 then
      raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
    end if;
    v_days := v_days || jsonb_build_object(
      'date', v_date_text,
      'hourSlots', (select jsonb_agg(h order by h)
                    from unnest(v_seen_hours) h));
  end loop;
  return jsonb_build_object(
    'timezone', 'Asia/Seoul',
    'days', coalesce(
      (select jsonb_agg(d order by d->>'date')
       from jsonb_array_elements(v_days) d), '[]'::jsonb));
end $$;

-- Time-dependent schedule bounds for a new write (Asia/Seoul): no past
-- slot (a slot whose start hour has begun is past) and no date beyond
-- today+366 days. The +366 bound is a technical limit, not policy.
create function reel_private.team_condition_schedule_assert_current(
  p_canonical jsonb
) returns void language plpgsql stable set search_path = '' as $$
declare v_now timestamp := clock_timestamp() at time zone 'Asia/Seoul';
declare v_day jsonb;
declare v_date date;
declare v_hour integer;
begin
  for v_day in select value from jsonb_array_elements(p_canonical->'days') loop
    v_date := (v_day->>'date')::date;
    if v_date < v_now::date or v_date > v_now::date + 366 then
      raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
    end if;
    if v_date = v_now::date then
      for v_hour in
        select (value #>> '{}')::integer
        from jsonb_array_elements(v_day->'hourSlots')
      loop
        if v_hour <= extract(hour from v_now)::integer then
          raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
        end if;
      end loop;
    end if;
  end loop;
end $$;

create function reel_private.team_condition_activities_canonical(
  p_activities jsonb
) returns jsonb language plpgsql stable set search_path = '' as $$
declare v_item jsonb;
declare v_text text;
declare v_seen text[] := '{}';
declare v_result jsonb := '[]'::jsonb;
begin
  if p_activities is null or jsonb_typeof(p_activities) <> 'array'
     or jsonb_array_length(p_activities) > 5 then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  for v_item in select value from jsonb_array_elements(p_activities) loop
    if jsonb_typeof(v_item) <> 'string' then
      raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
    end if;
    v_text := reel_private.team_text_normalize(v_item #>> '{}', 20, true);
    if v_text = any (v_seen) then
      raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
    end if;
    v_seen := v_seen || v_text;
    v_result := v_result || to_jsonb(v_text);
  end loop;
  return v_result;
end $$;

-- Region is an allowed region code or anywhere, mutually exclusive.
-- Returns the normalized region code (null when anywhere).
create function reel_private.team_condition_region_canonical(
  p_region_code text, p_anywhere boolean
) returns text language plpgsql stable set search_path = '' as $$
declare v_region text;
begin
  if p_anywhere is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  if p_anywhere then
    if p_region_code is not null then
      raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
    end if;
    return null;
  end if;
  v_region := reel_private.team_text_normalize(p_region_code, 13, true);
  -- Same broad-region exclusion as the profile region rule (.003/.004):
  -- a metropolis-wide code is too broad for a matching region.
  if v_region !~ '^[가-힣]{1,12}[구시군]$'
     or v_region ~ '(특별시|광역시)$'
     or v_region in ('서울시', '부산시', '대구시', '인천시', '대전시', '울산시') then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  return v_region;
end $$;

-- ---------------------------------------------------------------------
-- Projections. teamProfile/teamCondition are null until first written,
-- which keeps unwritten distinct from awaiting_peer.
-- ---------------------------------------------------------------------

create function reel_private.team_profile_projection(p_team uuid)
returns jsonb language plpgsql stable set search_path = '' as $$
declare v_p reel_private.team_profile%rowtype;
begin
  select * into v_p from reel_private.team_profile where team_id = p_team;
  if not found then return null; end if;
  return jsonb_build_object(
    'name', v_p.name,
    'intro', v_p.intro,
    'revision', v_p.revision,
    'updatedBy', v_p.updated_by,
    'updatedAt', v_p.updated_at);
end $$;

create function reel_private.team_condition_summary(
  p_team uuid, p_viewer uuid
) returns jsonb language plpgsql stable set search_path = '' as $$
declare v_t reel_private.team%rowtype;
declare v_s reel_private.team_condition_state%rowtype;
declare v_has_state boolean;
declare v_v reel_private.team_condition_version%rowtype;
declare v_peer uuid;
begin
  if p_team is null or p_viewer is null then return null; end if;
  select * into v_t from reel_private.team where id = p_team;
  if not found
     or (p_viewer is distinct from v_t.inviter
         and p_viewer is distinct from v_t.accepter) then
    return null;
  end if;
  select * into v_s from reel_private.team_condition_state
  where team_id = p_team;
  if not found then return null; end if;
  select * into v_v from reel_private.team_condition_version
  where id = v_s.current_version_id;
  v_peer := case when p_viewer = v_t.inviter
    then v_t.accepter else v_t.inviter end;
  return jsonb_build_object(
    'state', v_s.state,
    'version', v_s.current_version,
    'conditionVersionId', v_s.current_version_id,
    'authorRef', v_v.author,
    'myDecision', (select a.decision
                   from reel_private.team_condition_approval a
                   where a.condition_version_id = v_s.current_version_id
                     and a.member = p_viewer),
    'peerDecision', (select a.decision
                     from reel_private.team_condition_approval a
                     where a.condition_version_id = v_s.current_version_id
                       and a.member = v_peer));
end $$;

-- COND-02 draft projection: the current version with past slots filtered
-- out of the returned copy only; the stored version never changes.
create function reel_private.team_condition_draft(
  p_team uuid, p_viewer uuid
) returns jsonb language plpgsql stable set search_path = '' as $$
declare v_summary jsonb;
declare v_v reel_private.team_condition_version%rowtype;
declare v_now timestamp := clock_timestamp() at time zone 'Asia/Seoul';
declare v_days jsonb;
begin
  v_summary := reel_private.team_condition_summary(p_team, p_viewer);
  if v_summary is null then return null; end if;
  select * into v_v from reel_private.team_condition_version
  where id = (v_summary->>'conditionVersionId')::uuid;
  select coalesce(jsonb_agg(day order by day->>'date'), '[]'::jsonb)
    into v_days
  from (
    select jsonb_build_object(
      'date', d->>'date',
      'hourSlots', (select jsonb_agg(h order by h)
                    from jsonb_array_elements(d->'hourSlots') h
                    where (d->>'date')::date > v_now::date
                       or (h #>> '{}')::integer
                          > extract(hour from v_now)::integer)) as day
    from jsonb_array_elements(v_v.schedule->'days') d
    where (d->>'date')::date >= v_now::date
  ) kept
  where jsonb_array_length(day->'hourSlots') > 0;
  return v_summary || jsonb_build_object(
    'schedule', jsonb_build_object(
      'timezone', v_v.timezone, 'days', v_days),
    'activities', v_v.activities,
    'regionCode', v_v.region_code,
    'anywhere', v_v.anywhere,
    'createdAt', v_v.created_at);
end $$;

-- Active-member projection with the R2-C slots filled. A NULL viewer or
-- a non-member receives null (TEAM-R2B-07); existence is not disclosed.
create or replace function reel_private.team_projection(
  p_team uuid, p_viewer uuid
) returns jsonb language plpgsql stable set search_path = '' as $$
declare v_t reel_private.team%rowtype;
declare v_partner uuid;
begin
  if p_team is null or p_viewer is null then return null; end if;
  select * into v_t from reel_private.team where id = p_team;
  if not found or v_t.state <> 'active'
     or (p_viewer is distinct from v_t.inviter
         and p_viewer is distinct from v_t.accepter) then
    return null;
  end if;
  v_partner := case when p_viewer = v_t.inviter
    then v_t.accepter else v_t.inviter end;
  return jsonb_build_object(
    'teamId', v_t.id,
    'state', v_t.state,
    'revision', v_t.revision,
    'createdAt', v_t.created_at,
    'sourceBatchId', v_t.source_batch_id,
    'sourceAcceptanceId', v_t.source_acceptance_id,
    'members', jsonb_build_array(
      jsonb_build_object(
        'userRef', v_t.inviter,
        'isMe', p_viewer = v_t.inviter,
        'role', 'inviter',
        'profileSummary',
          reel_private.team_profile_summary(p_viewer, v_t.inviter)),
      jsonb_build_object(
        'userRef', v_t.accepter,
        'isMe', p_viewer = v_t.accepter,
        'role', 'accepter',
        'profileSummary',
          reel_private.team_profile_summary(p_viewer, v_t.accepter))),
    'partnerProfileSummary',
      reel_private.team_profile_summary(p_viewer, v_partner),
    'teamProfile', reel_private.team_profile_projection(p_team),
    'teamCondition', reel_private.team_condition_summary(p_team, p_viewer));
end $$;

-- TEAM-09 with the condition state/version added per Team (null until a
-- condition is first written). Behavior is otherwise unchanged.
create or replace function public.my_teams()
returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_accounts uuid[];
declare v_teams jsonb;
begin
  v_actor := reel_private.formation_actor_account();
  select array_agg(distinct x) into v_accounts from (
    select v_actor as x
    union select case when t.inviter = v_actor then t.accepter
                      else t.inviter end
      from reel_private.team t
      where t.state = 'active' and v_actor in (t.inviter, t.accepter)
  ) s;
  perform reel_private.formation_lock_guards(v_accounts, false);
  perform reel_private.formation_require_formation(v_actor);
  select coalesce(jsonb_agg(
      jsonb_build_object(
        'teamId', t.id,
        'state', 'active',
        'stage', 'active',
        'revision', t.revision,
        'createdAt', t.created_at,
        'partnerUserRef', t.partner,
        'partnerSummary',
          reel_private.team_profile_summary(v_actor, t.partner),
        'conditionState', t.condition_state,
        'conditionVersion', t.condition_version)
      order by t.created_at desc, t.id desc), '[]'::jsonb)
    into v_teams
  from (
    select team.*,
      case when team.inviter = v_actor then team.accepter
           else team.inviter end as partner,
      cs.state as condition_state,
      cs.current_version as condition_version
    from reel_private.team team
    left join reel_private.team_condition_state cs
      on cs.team_id = team.id
    where team.state = 'active' and v_actor in (team.inviter, team.accepter)
  ) t;
  return jsonb_build_object('data', jsonb_build_object(
    'teams', v_teams,
    'activeCount', reel_private.formation_active_team_count(v_actor),
    'limit', 4,
    'waitingChoiceCount', (
      select count(*) from reel_private.invite_acceptance a
      where a.inviter = v_actor and a.state = 'waiting'
        and a.wait_expires_at > clock_timestamp()),
    'waitingSelectionCount', (
      select count(*) from reel_private.invite_acceptance a
      where a.accepter = v_actor and a.state = 'waiting'
        and a.wait_expires_at > clock_timestamp())));
end $$;

-- ---------------------------------------------------------------------
-- Public RPCs. Canonical lock order for writers: routing read, inviter
-- advisory lock, complete sorted account guards UPDATE, actor capability
-- revalidation, Team row FOR UPDATE, membership/active/block and
-- expected-revision revalidation, domain rows, receipt, operation,
-- notification intent. One RPC is one transaction; any failure rolls
-- back the whole mutation. Receipt replay revalidates current
-- authorization first and returns the current projection, so a replay
-- after dissolution, block or revocation never resurrects data.
-- Non-members, disbanded Teams and blocked pairs are indistinguishable
-- from nonexistent Teams (PT404 RESOURCE_NOT_FOUND).
-- ---------------------------------------------------------------------

-- TEAM-11. Save the Team profile (name up to 12 graphemes, intro up to
-- 30 graphemes, optional) with expected-revision CAS. Either member may
-- edit; the partner is notified once per revision.
create function public.team_profile_save(
  p_team_id uuid, p_name text, p_intro text,
  p_expected_revision bigint, p_idempotency_key uuid
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_inviter uuid;
declare v_accepter uuid;
declare v_partner uuid;
declare v_state text;
declare v_name text;
declare v_intro text;
declare v_canonical text;
declare v_replay jsonb;
declare v_current bigint;
declare v_revision bigint;
begin
  if p_team_id is null or p_expected_revision is null
     or p_expected_revision < 0 or p_idempotency_key is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  select inviter, accepter into v_inviter, v_accepter
  from reel_private.team where id = p_team_id;
  if not found
     or (v_actor is distinct from v_inviter
         and v_actor is distinct from v_accepter) then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  v_name := reel_private.team_text_normalize(p_name, 12, true);
  v_intro := reel_private.team_text_normalize(p_intro, 30, false);
  v_partner := case when v_actor = v_inviter then v_accepter else v_inviter end;
  perform reel_private.formation_advisory_inviter(v_inviter);
  perform reel_private.formation_lock_guards(
    array[v_inviter, v_accepter], true);
  perform reel_private.formation_require_formation(v_actor);
  select state into v_state from reel_private.team
  where id = p_team_id for update;
  if v_state <> 'active'
     or reel_private.formation_pair_blocked(v_inviter, v_accepter) then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  select revision into v_current from reel_private.team_profile
  where team_id = p_team_id for update;
  v_canonical := normalize(jsonb_build_array(
    p_team_id, p_expected_revision, v_name, v_intro)::text, NFC);
  v_replay := reel_private.receipt_lookup(
    v_actor, 'team_profile_save', v_actor, p_idempotency_key, v_canonical);
  if v_replay is not null then
    return jsonb_build_object('data', jsonb_build_object(
      'team', reel_private.team_projection(p_team_id, v_actor)));
  end if;
  if coalesce(v_current, 0) <> p_expected_revision then
    raise sqlstate 'PT409' using message = 'VERSION_CONFLICT';
  end if;
  insert into reel_private.team_profile(
    team_id, name, intro, revision, updated_by)
  values (p_team_id, v_name, v_intro, 1, v_actor)
  on conflict (team_id) do update set
    name = excluded.name,
    intro = excluded.intro,
    revision = reel_private.team_profile.revision + 1,
    updated_by = excluded.updated_by,
    updated_at = clock_timestamp()
  returning revision into v_revision;
  perform reel_private.receipt_store(
    v_actor, 'team_profile_save', v_actor, p_idempotency_key, v_canonical,
    jsonb_build_object('teamId', p_team_id, 'revision', v_revision));
  perform reel_private.formation_operation_record(
    'team_profile_save', p_team_id, p_idempotency_key);
  perform reel_private.formation_notify(
    v_partner, 'formation.team.profile_updated', p_team_id, v_revision,
    'team', p_team_id);
  return jsonb_build_object('data', jsonb_build_object(
    'team', reel_private.team_projection(p_team_id, v_actor)));
end $$;

-- COND-01. Save a new immutable condition version. The author
-- auto-approves the new version; any prior peer approval stays bound to
-- its own version and does not carry over. Allowed from every state
-- (unwritten, awaiting_peer, approved, rejected) with expected base
-- version CAS (0 when unwritten).
create function public.team_condition_save(
  p_team_id uuid, p_expected_base_version bigint,
  p_schedule jsonb, p_activities jsonb,
  p_region_code text, p_anywhere boolean, p_idempotency_key uuid
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_inviter uuid;
declare v_accepter uuid;
declare v_partner uuid;
declare v_state text;
declare v_schedule jsonb;
declare v_activities jsonb;
declare v_region text;
declare v_canonical text;
declare v_replay jsonb;
declare v_current bigint;
declare v_version bigint;
declare v_version_id uuid;
begin
  if p_team_id is null or p_expected_base_version is null
     or p_expected_base_version < 0 or p_idempotency_key is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  select inviter, accepter into v_inviter, v_accepter
  from reel_private.team where id = p_team_id;
  if not found
     or (v_actor is distinct from v_inviter
         and v_actor is distinct from v_accepter) then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  v_schedule := reel_private.team_condition_schedule_canonical(p_schedule);
  v_activities := reel_private.team_condition_activities_canonical(p_activities);
  v_region := reel_private.team_condition_region_canonical(
    p_region_code, p_anywhere);
  v_partner := case when v_actor = v_inviter then v_accepter else v_inviter end;
  perform reel_private.formation_advisory_inviter(v_inviter);
  perform reel_private.formation_lock_guards(
    array[v_inviter, v_accepter], true);
  perform reel_private.formation_require_formation(v_actor);
  select state into v_state from reel_private.team
  where id = p_team_id for update;
  if v_state <> 'active'
     or reel_private.formation_pair_blocked(v_inviter, v_accepter) then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  select current_version into v_current
  from reel_private.team_condition_state
  where team_id = p_team_id for update;
  v_canonical := normalize(jsonb_build_array(
    p_team_id, p_expected_base_version, v_schedule, v_activities,
    v_region, p_anywhere)::text, NFC);
  v_replay := reel_private.receipt_lookup(
    v_actor, 'team_condition_save', v_actor, p_idempotency_key, v_canonical);
  if v_replay is not null then
    return jsonb_build_object('data', jsonb_build_object(
      'team', reel_private.team_projection(p_team_id, v_actor),
      'condition', reel_private.team_condition_draft(p_team_id, v_actor),
      'applied', null));
  end if;
  if coalesce(v_current, 0) <> p_expected_base_version then
    raise sqlstate 'PT409' using message = 'VERSION_CONFLICT';
  end if;
  perform reel_private.team_condition_schedule_assert_current(v_schedule);
  v_version := coalesce(v_current, 0) + 1;
  insert into reel_private.team_condition_version(
    team_id, version, author, schedule, activities, region_code, anywhere)
  values (p_team_id, v_version, v_actor, v_schedule, v_activities,
          v_region, p_anywhere)
  returning id into v_version_id;
  insert into reel_private.team_condition_approval(
    condition_version_id, team_id, member, decision)
  values (v_version_id, p_team_id, v_actor, 'approved');
  insert into reel_private.team_condition_state(
    team_id, current_version_id, current_version, state)
  values (p_team_id, v_version_id, v_version, 'awaiting_peer')
  on conflict (team_id) do update set
    current_version_id = excluded.current_version_id,
    current_version = excluded.current_version,
    state = 'awaiting_peer',
    updated_at = clock_timestamp();
  perform reel_private.receipt_store(
    v_actor, 'team_condition_save', v_actor, p_idempotency_key, v_canonical,
    jsonb_build_object(
      'teamId', p_team_id, 'version', v_version,
      'conditionVersionId', v_version_id));
  perform reel_private.formation_operation_record(
    'team_condition_save', p_team_id, p_idempotency_key);
  perform reel_private.formation_notify(
    v_partner, 'formation.team.condition_saved', p_team_id, v_version,
    'team', p_team_id);
  return jsonb_build_object('data', jsonb_build_object(
    'team', reel_private.team_projection(p_team_id, v_actor),
    'condition', reel_private.team_condition_draft(p_team_id, v_actor),
    'applied', null));
end $$;

-- COND-02. Read the current condition draft (past slots filtered from
-- the returned copy) for an active member. 'applied' is always null in
-- R2-C: no Matching Round consumes the approved snapshot yet (R4).
create function public.team_condition_get(p_team_id uuid)
returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_inviter uuid;
declare v_accepter uuid;
declare v_state text;
begin
  if p_team_id is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  select inviter, accepter, state into v_inviter, v_accepter, v_state
  from reel_private.team where id = p_team_id;
  if not found
     or (v_actor is distinct from v_inviter
         and v_actor is distinct from v_accepter)
     or v_state <> 'active' then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  perform reel_private.formation_lock_guards(
    array[v_inviter, v_accepter], false);
  perform reel_private.formation_require_formation(v_actor);
  select state into v_state from reel_private.team
  where id = p_team_id for share;
  if v_state <> 'active'
     or reel_private.formation_pair_blocked(v_inviter, v_accepter) then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  return jsonb_build_object('data', jsonb_build_object(
    'teamId', p_team_id,
    'draft', reel_private.team_condition_draft(p_team_id, v_actor),
    'applied', null));
end $$;

-- Peer decision on the current condition version. The decision binds to
-- the exact version id and number; a stale version is a
-- VERSION_CONFLICT and never changes the current state. The author
-- already auto-approved: author 'approve' is an idempotent success and
-- author 'reject' is INVALID_STATE (the author saves a new version
-- instead). Repeating the peer's recorded decision with a new key is a
-- side-effect-free success; deciding against a terminal state is
-- INVALID_STATE. Approval completion requires both members' approval
-- of the same current version.
create function public.team_condition_decide(
  p_team_id uuid, p_condition_version_id uuid, p_version bigint,
  p_decision text, p_idempotency_key uuid
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_inviter uuid;
declare v_accepter uuid;
declare v_partner uuid;
declare v_state text;
declare v_canonical text;
declare v_replay jsonb;
declare v_s reel_private.team_condition_state%rowtype;
declare v_has_state boolean;
declare v_author uuid;
declare v_new_state text;
begin
  if p_team_id is null or p_condition_version_id is null
     or p_version is null or p_version < 1
     or p_decision is null or p_decision not in ('approve', 'reject')
     or p_idempotency_key is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  select inviter, accepter into v_inviter, v_accepter
  from reel_private.team where id = p_team_id;
  if not found
     or (v_actor is distinct from v_inviter
         and v_actor is distinct from v_accepter) then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  v_partner := case when v_actor = v_inviter then v_accepter else v_inviter end;
  perform reel_private.formation_advisory_inviter(v_inviter);
  perform reel_private.formation_lock_guards(
    array[v_inviter, v_accepter], true);
  perform reel_private.formation_require_formation(v_actor);
  select state into v_state from reel_private.team
  where id = p_team_id for update;
  if v_state <> 'active'
     or reel_private.formation_pair_blocked(v_inviter, v_accepter) then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  select * into v_s from reel_private.team_condition_state
  where team_id = p_team_id for update;
  v_has_state := found;
  v_canonical := normalize(jsonb_build_array(
    p_team_id, p_condition_version_id, p_version, p_decision)::text, NFC);
  v_replay := reel_private.receipt_lookup(
    v_actor, 'team_condition_decide', v_actor, p_idempotency_key, v_canonical);
  if v_replay is not null then
    return jsonb_build_object('data', jsonb_build_object(
      'team', reel_private.team_projection(p_team_id, v_actor),
      'condition', reel_private.team_condition_draft(p_team_id, v_actor),
      'applied', null));
  end if;
  if not v_has_state or v_s.current_version_id is distinct from p_condition_version_id
     or v_s.current_version <> p_version then
    raise sqlstate 'PT409' using message = 'VERSION_CONFLICT';
  end if;
  select author into v_author from reel_private.team_condition_version
  where id = v_s.current_version_id;
  if v_actor = v_author then
    if p_decision = 'reject' then
      raise sqlstate 'PT409' using message = 'INVALID_STATE';
    end if;
    -- Author auto-approval already recorded: idempotent success.
    v_new_state := v_s.state;
  elsif v_s.state = 'awaiting_peer' then
    v_new_state := case when p_decision = 'approve'
      then 'approved' else 'rejected' end;
    insert into reel_private.team_condition_approval(
      condition_version_id, team_id, member, decision)
    values (v_s.current_version_id, p_team_id, v_actor, v_new_state);
    update reel_private.team_condition_state
    set state = v_new_state, updated_at = clock_timestamp()
    where team_id = p_team_id;
  elsif (v_s.state = 'approved' and p_decision = 'approve')
     or (v_s.state = 'rejected' and p_decision = 'reject') then
    -- Duplicate decision with a new key: no side effect.
    v_new_state := v_s.state;
  else
    raise sqlstate 'PT409' using message = 'INVALID_STATE';
  end if;
  perform reel_private.receipt_store(
    v_actor, 'team_condition_decide', v_actor, p_idempotency_key, v_canonical,
    jsonb_build_object(
      'teamId', p_team_id, 'version', v_s.current_version,
      'conditionVersionId', v_s.current_version_id,
      'decision', p_decision, 'state', v_new_state));
  perform reel_private.formation_operation_record(
    'team_condition_decide', p_team_id, p_idempotency_key);
  if v_actor <> v_author and v_s.state = 'awaiting_peer' then
    perform reel_private.formation_notify(
      v_author,
      case when v_new_state = 'approved'
        then 'formation.team.condition_approved'
        else 'formation.team.condition_rejected' end,
      p_team_id, v_s.current_version, 'team', p_team_id);
  end if;
  return jsonb_build_object('data', jsonb_build_object(
    'team', reel_private.team_projection(p_team_id, v_actor),
    'condition', reel_private.team_condition_draft(p_team_id, v_actor),
    'applied', null));
end $$;

revoke all on all tables in schema reel_private
  from public, anon, authenticated, service_role;
revoke execute on all functions in schema reel_private
  from public, anon, authenticated, service_role;
revoke execute on function
  public.team_profile_save(uuid, text, text, bigint, uuid),
  public.team_condition_save(uuid, bigint, jsonb, jsonb, text, boolean, uuid),
  public.team_condition_get(uuid),
  public.team_condition_decide(uuid, uuid, bigint, text, uuid),
  public.my_teams()
  from public, anon, authenticated, service_role;
grant execute on function
  public.team_profile_save(uuid, text, text, bigint, uuid),
  public.team_condition_save(uuid, bigint, jsonb, jsonb, text, boolean, uuid),
  public.team_condition_get(uuid),
  public.team_condition_decide(uuid, uuid, bigint, text, uuid),
  public.my_teams()
  to authenticated;
