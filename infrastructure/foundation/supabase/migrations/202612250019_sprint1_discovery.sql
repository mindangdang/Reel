-- Sprint 1 B-3 Discovery / photo backend (forward-only,
-- .001~.018 unmodified).
--
-- Approved inputs (2026-12-25): Sprint 1 Owner Decision 3 (gender
-- condition = allowed composition set, unset = no restriction, both
-- sides must match as a hard filter), Decision 5 (catalog activity
-- codes only; Plan and Meeting intersection minimum 60 minutes),
-- Decision 9 (photo-disclosure withdrawal excludes from discovery,
-- blocks new applications and immediately revokes existing access to
-- the withdrawn photos; in-flight applications are kept), Decision
-- 10 (taste is the existing interests projection only, never a
-- ranking input; a Plan overlapping a confirmed reservation is
-- excluded from discovery) and OD-B3 A (at least one real photo,
-- labelled AI photos additional only, no AI-only discovery).
-- Contract: docs/migration/product-policy-delta/p0-b/
-- 13-sprint1-api-handoff.md section 3 (PP-C-03/04).
--
-- Scope: discovery_list (hard filters, deterministic rule ranking,
-- signed keyset cursor, card DTO, own-eligibility reason projection)
-- and discovery_photo_access (issue-time full hard-filter
-- re-evaluation for the profile-photo Edge relay). Application
-- creation revalidates everything again in D-1 (.020); a discovery
-- card never guarantees applicability. No ML ranking, no exact-GPS
-- input, no signed storage URL, no provider/PG/remote change.

-- ---------------------------------------------------------------------
-- 1. Cursor signing key. The HMAC key lives in a private-schema
--    config row that only SECURITY DEFINER RPCs can read: clients and
--    the Edge relay never see it, and it is generated per environment
--    at migration time so a cursor minted elsewhere never verifies.
--    This is the locally implementable custody point; it touches
--    INV-R2A-01 (key custody / rotation policy), which stays a
--    Gate 2 decision. Rotating the key invalidates outstanding
--    cursors, which is safe by contract: the client restarts the
--    query epoch from the first page. A cursor carries no authority
--    by itself -- every page re-evaluates the full hard filter, so
--    even a forged-but-validly-signed cursor could only skip within
--    results the caller is already eligible to see.
-- ---------------------------------------------------------------------
create table reel_private.discovery_config (
  singleton boolean primary key default true check (singleton),
  cursor_hmac_key bytea not null
    check (octet_length(cursor_hmac_key) = 32),
  created_at timestamptz not null default clock_timestamp()
);
alter table reel_private.discovery_config enable row level security;
insert into reel_private.discovery_config(cursor_hmac_key)
values (extensions.gen_random_bytes(32));

create function reel_private.discovery_b64url_encode(p_bytes bytea)
returns text language sql immutable set search_path = '' as $$
  -- encode('base64') wraps at 76 columns; a cursor is one token.
  select translate(
    replace(encode(p_bytes, 'base64'), E'\n', ''), '+/=', '-_');
$$;

create function reel_private.discovery_b64url_decode(p_text text)
returns bytea language plpgsql immutable set search_path = '' as $$
begin
  if p_text is null or p_text !~ '^[A-Za-z0-9_-]+$' then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  return decode(
    translate(p_text, '-_', '+/')
      || repeat('=', (4 - length(p_text) % 4) % 4),
    'base64');
exception when others then
  raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
end $$;

-- Opaque signed token: base64url(encrypted payload) '.'
-- base64url(hmac). The payload is encrypted with the same private
-- key so ranking scores and account ids inside it are not readable
-- by the client, and the HMAC is verified before decryption. A
-- cursor payload binds the basis Plan, its current version and the
-- canonical filter hash, so it cannot be replayed against a
-- different basis, a superseded basis version or a changed filter.
create function reel_private.discovery_cursor_sign(p_payload jsonb)
returns text language plpgsql stable set search_path = '' as $$
declare v_key bytea;
declare v_body text;
begin
  select cursor_hmac_key into v_key
  from reel_private.discovery_config where singleton;
  v_body := reel_private.discovery_b64url_encode(
    extensions.pgp_sym_encrypt(
      p_payload::text, encode(v_key, 'hex')));
  return v_body || '.' || reel_private.discovery_b64url_encode(
    extensions.hmac(convert_to(v_body, 'UTF8'), v_key, 'sha256'));
end $$;

create function reel_private.discovery_cursor_parse(p_cursor text)
returns jsonb language plpgsql stable set search_path = '' as $$
declare v_key bytea;
declare v_parts text[];
declare v_expected bytea;
declare v_payload jsonb;
begin
  if p_cursor is null or length(p_cursor) > 2048 then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_parts := string_to_array(p_cursor, '.');
  if cardinality(v_parts) <> 2 then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  select cursor_hmac_key into v_key
  from reel_private.discovery_config where singleton;
  v_expected := extensions.hmac(
    convert_to(v_parts[1], 'UTF8'), v_key, 'sha256');
  if reel_private.discovery_b64url_decode(v_parts[2])
       is distinct from v_expected then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  begin
    v_payload := extensions.pgp_sym_decrypt(
      reel_private.discovery_b64url_decode(v_parts[1]),
      encode(v_key, 'hex'))::jsonb;
  exception when others then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end;
  if jsonb_typeof(v_payload) <> 'object'
     or v_payload->>'v' is distinct from '1' then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  return v_payload;
end $$;

-- ---------------------------------------------------------------------
-- 2. Filter canonicalization. p_filter narrows only: activityCodes
--    requires a non-empty activity intersection, regionCodes requires
--    the candidate region to be listed or the candidate to be
--    anywhere (it can meet in a listed region). Unknown keys, unknown
--    or retired activity codes and malformed region codes are
--    validation errors, never silently widened.
-- ---------------------------------------------------------------------
create function reel_private.discovery_filter_canonical(p_filter jsonb)
returns jsonb language plpgsql stable set search_path = '' as $$
declare v_activities text[] := '{}';
declare v_regions text[] := '{}';
declare v_item jsonb;
begin
  if p_filter is null then
    return jsonb_build_object(
      'activityCodes', '[]'::jsonb, 'regionCodes', '[]'::jsonb);
  end if;
  if jsonb_typeof(p_filter) <> 'object'
     or exists (select 1 from jsonb_object_keys(p_filter) k
       where k not in ('activityCodes', 'regionCodes')) then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  if p_filter ? 'activityCodes' then
    if jsonb_typeof(p_filter->'activityCodes') <> 'array'
       or jsonb_array_length(p_filter->'activityCodes') > 12 then
      raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
    end if;
    for v_item in
      select value from jsonb_array_elements(p_filter->'activityCodes')
    loop
      if jsonb_typeof(v_item) <> 'string'
         or not exists (select 1 from reel_private.activity_catalog a
           where a.code = (v_item #>> '{}') and a.active) then
        raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
      end if;
      v_activities := v_activities || (v_item #>> '{}');
    end loop;
  end if;
  if p_filter ? 'regionCodes' then
    if jsonb_typeof(p_filter->'regionCodes') <> 'array'
       or jsonb_array_length(p_filter->'regionCodes') > 25 then
      raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
    end if;
    for v_item in
      select value from jsonb_array_elements(p_filter->'regionCodes')
    loop
      if jsonb_typeof(v_item) <> 'string'
         or (v_item #>> '{}') !~ '^[가-힣]{1,12}[구시군]$'
         or (v_item #>> '{}') ~ '(특별시|광역시)$'
         or (v_item #>> '{}') in
           ('서울시', '부산시', '대구시', '인천시', '대전시', '울산시') then
        raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
      end if;
      v_regions := v_regions || (v_item #>> '{}');
    end loop;
  end if;
  select coalesce(array_agg(distinct c order by c), '{}')
    into v_activities from unnest(v_activities) c;
  select coalesce(array_agg(distinct c order by c), '{}')
    into v_regions from unnest(v_regions) c;
  return jsonb_build_object(
    'activityCodes', to_jsonb(v_activities),
    'regionCodes', to_jsonb(v_regions));
end $$;

create function reel_private.discovery_filter_hash(p_filter jsonb)
returns text language sql immutable set search_path = '' as $$
  select encode(extensions.digest(
    convert_to(normalize(p_filter::text, NFC), 'UTF8'), 'sha256'), 'hex');
$$;

-- ---------------------------------------------------------------------
-- 3. Hard-filter predicates. discovery_pair_eligible is the single
--    authority shared by discovery_list, discovery_photo_access and
--    (in D-1) application creation revalidation, so the three can
--    never drift apart. It judges the CURRENT rows only; callers
--    that need a stable decision hold guard locks first.
-- ---------------------------------------------------------------------

-- Sorted PASS-verified gender composition of a Team, or null when
-- any member has no verified gender (eligibility already excludes
-- that, but the predicate must fail closed on its own).
create function reel_private.team_gender_composition(p_team uuid)
returns text[] language plpgsql stable set search_path = '' as $$
declare v_t reel_private.team%rowtype;
declare v_genders text[];
begin
  select * into v_t from reel_private.team where id = p_team;
  if not found then return null; end if;
  select array_agg(u.verified_gender order by u.verified_gender)
    into v_genders
  from reel_private.user_account u
  where u.id in (v_t.inviter, v_t.accepter)
    and u.pass_status = 'verified'
    and u.verified_gender is not null;
  if cardinality(v_genders) is distinct from 2 then return null; end if;
  return v_genders;
end $$;

-- Decision 3: null condition = no restriction; otherwise the
-- opponent composition must be one of the allowed compositions.
create function reel_private.gender_condition_allows(
  p_condition jsonb, p_composition text[]
) returns boolean language plpgsql stable set search_path = '' as $$
begin
  if p_condition is null then return true; end if;
  if p_composition is null then return false; end if;
  return exists (
    select 1
    from jsonb_array_elements(p_condition->'allowedCompositions') c
    where (select array_agg(g order by g)
           from (select e #>> '{}' as g
                 from jsonb_array_elements(c) e) s) = p_composition);
end $$;

-- Decision 10 hook: a Plan overlapping a CONFIRMED reservation is
-- excluded from discovery (a tentative reservation is not an
-- exclusion). participant_reservation arrives with D-2 (.021);
-- until then no confirmed reservation can exist, so this returns
-- false and D-2 replaces the body -- never the call site -- with
-- the confirmed-overlap predicate over both Teams' members.
create function reel_private.discovery_reservation_conflict(
  p_basis_team uuid, p_candidate_team uuid,
  p_starts_at timestamptz, p_ends_at timestamptz
) returns boolean language sql stable set search_path = '' as $$
  select false;
$$;

create function reel_private.discovery_pair_eligible(
  p_basis_plan uuid, p_candidate_plan uuid
) returns boolean language plpgsql stable set search_path = '' as $$
declare v_basis reel_private.plan%rowtype;
declare v_candidate reel_private.plan%rowtype;
declare v_bv reel_private.plan_version%rowtype;
declare v_cv reel_private.plan_version%rowtype;
declare v_bt reel_private.team%rowtype;
declare v_ct reel_private.team%rowtype;
declare v_meeting_start timestamptz;
declare v_meeting_end timestamptz;
begin
  if p_basis_plan is null or p_candidate_plan is null
     or p_basis_plan = p_candidate_plan then
    return false;
  end if;
  select * into v_basis from reel_private.plan where id = p_basis_plan;
  select * into v_candidate from reel_private.plan
    where id = p_candidate_plan;
  if v_basis.id is null or v_candidate.id is null
     or v_basis.team_id = v_candidate.team_id then
    return false;
  end if;
  select * into v_bv from reel_private.plan_version
    where id = v_basis.current_version_id;
  select * into v_cv from reel_private.plan_version
    where id = v_candidate.current_version_id;
  select * into v_bt from reel_private.team where id = v_basis.team_id;
  select * into v_ct from reel_private.team
    where id = v_candidate.team_id;
  -- Fail closed on any missing aggregate row (a published Plan
  -- without a current version must never read as eligible; D-1
  -- reuses this predicate for application revalidation).
  if v_bv.id is null or v_cv.id is null
     or v_bt.id is null or v_ct.id is null then
    return false;
  end if;
  -- Published and still in the future on both sides, judged by time
  -- so a delayed expiry worker neither exposes nor hides a Plan.
  if v_basis.status <> 'published'
     or v_candidate.status <> 'published'
     or v_basis.expires_at <= clock_timestamp()
     or v_candidate.expires_at <= clock_timestamp()
     or v_bv.ends_at <= clock_timestamp()
     or v_cv.ends_at <= clock_timestamp()
     or v_bt.state <> 'active' or v_ct.state <> 'active' then
    return false;
  end if;
  -- No shared member between the two Teams.
  if v_bt.inviter in (v_ct.inviter, v_ct.accepter)
     or v_bt.accepter in (v_ct.inviter, v_ct.accepter) then
    return false;
  end if;
  -- Both Teams fully discovery-eligible: registration, PASS + face,
  -- 19+, photo disclosure ON, at least one valid REAL photo (an
  -- AI-only profile never qualifies), consents, not restricted or
  -- revoked (B-1 projection is the authority).
  if not reel_private.discovery_eligible(v_bt.inviter)
     or not reel_private.discovery_eligible(v_bt.accepter)
     or not reel_private.discovery_eligible(v_ct.inviter)
     or not reel_private.discovery_eligible(v_ct.accepter) then
    return false;
  end if;
  -- No block in either direction across any cross-Team pair, and
  -- none inside either Team (a teammate block disbands the Team in
  -- the cascade; this keeps the predicate fail-closed on its own).
  if reel_private.formation_pair_blocked(v_bt.inviter, v_bt.accepter)
     or reel_private.formation_pair_blocked(v_ct.inviter, v_ct.accepter)
     or reel_private.discovery_pair_excluded(v_bt.inviter, v_ct.inviter)
     or reel_private.discovery_pair_excluded(v_bt.inviter, v_ct.accepter)
     or reel_private.discovery_pair_excluded(v_bt.accepter, v_ct.inviter)
     or reel_private.discovery_pair_excluded(v_bt.accepter, v_ct.accepter)
  then
    return false;
  end if;
  -- Gender hard filter, both directions (Decision 3).
  if not reel_private.gender_condition_allows(
       v_bv.gender_condition,
       reel_private.team_gender_composition(v_ct.id))
     or not reel_private.gender_condition_allows(
       v_cv.gender_condition,
       reel_private.team_gender_composition(v_bt.id)) then
    return false;
  end if;
  -- Region compatibility (02 section 5): equal regions, or either
  -- side anywhere. Different fixed regions can never form a Meeting.
  if not v_bv.anywhere and not v_cv.anywhere
     and v_bv.region_code is distinct from v_cv.region_code then
    return false;
  end if;
  -- Meeting intersection: future and at least 60 minutes
  -- (Decision 5). Application creation re-judges the same rule.
  v_meeting_start := greatest(v_bv.starts_at, v_cv.starts_at);
  v_meeting_end := least(v_bv.ends_at, v_cv.ends_at);
  if v_meeting_start <= clock_timestamp()
     or v_meeting_end - v_meeting_start < interval '60 minutes' then
    return false;
  end if;
  -- A code retired after publication must not stay exposed
  -- (Decision 5, mirroring the B-2 publish-time recheck).
  if exists (select 1 from unnest(v_bv.activity_codes) c
      where not exists (select 1 from reel_private.activity_catalog a
        where a.code = c and a.active))
     or exists (select 1 from unnest(v_cv.activity_codes) c
      where not exists (select 1 from reel_private.activity_catalog a
        where a.code = c and a.active)) then
    return false;
  end if;
  -- Confirmed-reservation overlap (Decision 10; D-2 body).
  if reel_private.discovery_reservation_conflict(
       v_bt.id, v_ct.id, v_meeting_start, v_meeting_end) then
    return false;
  end if;
  return true;
end $$;

-- ---------------------------------------------------------------------
-- 4. Meeting terms derivation (02 section 5). The card's
--    termsPreview and D-1's application snapshot MUST be the same
--    derivation, because Decision 2 recognises the application act
--    as the applicant's explicit consent only when the displayed
--    conditions match the final terms_digest. D-1 therefore calls
--    this function with (applicant version, opponent version) and
--    stores the result; it must not re-derive terms on its own.
--    Returns null when the pair cannot form terms (region mismatch
--    or intersection under 60 minutes).
-- ---------------------------------------------------------------------
create function reel_private.meeting_terms(
  p_applicant_version uuid, p_opponent_version uuid
) returns jsonb language plpgsql stable set search_path = '' as $$
declare v_av reel_private.plan_version%rowtype;
declare v_ov reel_private.plan_version%rowtype;
declare v_start timestamptz;
declare v_end timestamptz;
declare v_region text;
declare v_activities text[];
declare v_digest text;
begin
  select * into v_av from reel_private.plan_version
    where id = p_applicant_version;
  select * into v_ov from reel_private.plan_version
    where id = p_opponent_version;
  if v_av.id is null or v_ov.id is null then return null; end if;
  v_start := greatest(v_av.starts_at, v_ov.starts_at);
  v_end := least(v_av.ends_at, v_ov.ends_at);
  if v_end - v_start < interval '60 minutes' then return null; end if;
  if not v_av.anywhere and not v_ov.anywhere
     and v_av.region_code is distinct from v_ov.region_code then
    return null;
  end if;
  v_region := case
    when not v_av.anywhere then v_av.region_code
    when not v_ov.anywhere then v_ov.region_code
    else null end;
  select coalesce(array_agg(c order by c), '{}') into v_activities
  from unnest(v_av.activity_codes) c
  where c = any (v_ov.activity_codes);
  if cardinality(v_activities) = 0 then
    -- Empty intersection: the applicant Plan's activities are the
    -- snapshot the opponent confirms on the consent screen.
    v_activities := v_av.activity_codes;
  end if;
  v_digest := encode(extensions.digest(convert_to(normalize(
    jsonb_build_array(
      'meeting-terms-v1',
      encode(v_av.digest, 'hex'), encode(v_ov.digest, 'hex'),
      to_char(v_start at time zone 'UTC',
        'YYYY-MM-DD"T"HH24:MI:SS.US"Z"'),
      to_char(v_end at time zone 'UTC',
        'YYYY-MM-DD"T"HH24:MI:SS.US"Z"'),
      v_region, v_activities,
      10000, 'refund-v1')::text, NFC), 'UTF8'), 'sha256'), 'hex');
  return jsonb_build_object(
    'meetingStartsAt', v_start,
    'meetingEndsAt', v_end,
    'regionCode', v_region,
    'activityCodes', to_jsonb(v_activities),
    'termsDigest', v_digest);
end $$;

-- ---------------------------------------------------------------------
-- 5. Deterministic rule ranking (02 section 3.3): time-overlap,
--    region tier and activity overlap only. Taste/interests are
--    never an input (Decision 10) and no exact GPS exists to use.
--    Same inputs always produce the same score; ties break on
--    (starts_at, plan_id) in the list query.
-- ---------------------------------------------------------------------
create function reel_private.discovery_score(
  p_basis_version uuid, p_candidate_version uuid
) returns numeric language plpgsql stable set search_path = '' as $$
declare v_bv reel_private.plan_version%rowtype;
declare v_cv reel_private.plan_version%rowtype;
declare v_overlap_minutes numeric;
declare v_region_score numeric;
declare v_activity_count bigint;
begin
  select * into v_bv from reel_private.plan_version
    where id = p_basis_version;
  select * into v_cv from reel_private.plan_version
    where id = p_candidate_version;
  v_overlap_minutes := greatest(0, extract(epoch from
    least(v_bv.ends_at, v_cv.ends_at)
      - greatest(v_bv.starts_at, v_cv.starts_at)) / 60);
  v_region_score := case
    when not v_bv.anywhere and not v_cv.anywhere then 30
    when v_bv.anywhere and v_cv.anywhere then 5
    else 10 end;
  select count(*) into v_activity_count
  from unnest(v_bv.activity_codes) c
  where c = any (v_cv.activity_codes);
  return least(v_overlap_minutes, 360) / 6
    + v_region_score
    + least(v_activity_count, 3) * 10;
end $$;

-- Card DTO (handoff section 3). No opponent accountId, no consent
-- or block state, no score. AI photos always carry photoKind so the
-- client badge cannot be omitted (OD-B3 A). Only valid active
-- photos are referenced; issuance re-authorizes per photo.
create function reel_private.discovery_card(
  p_basis_plan uuid, p_candidate_plan uuid
) returns jsonb language plpgsql stable set search_path = '' as $$
declare v_basis reel_private.plan%rowtype;
declare v_candidate reel_private.plan%rowtype;
declare v_cv reel_private.plan_version%rowtype;
declare v_ct reel_private.team%rowtype;
declare v_members jsonb;
begin
  select * into v_basis from reel_private.plan where id = p_basis_plan;
  select * into v_candidate from reel_private.plan
    where id = p_candidate_plan;
  select * into v_cv from reel_private.plan_version
    where id = v_candidate.current_version_id;
  select * into v_ct from reel_private.team
    where id = v_candidate.team_id;
  select coalesce(jsonb_agg(member order by ord), '[]'::jsonb)
    into v_members
  from (
    select m.ord, jsonb_build_object(
      'nickname', p.nickname,
      'verifiedAge', u.verified_age,
      'verifiedGender', u.verified_gender,
      'interestIds', coalesce((
        select jsonb_agg(i.interest_id order by i.interest_id)
        from reel_private.user_interest i
        where i.account_id = m.account_id), '[]'::jsonb),
      'photos', coalesce((
        select jsonb_agg(jsonb_build_object(
            'photoId', a.id, 'photoKind', a.photo_kind,
            'sortOrder', a.sort_order)
          order by a.sort_order, a.id)
        from reel_private.media_asset a
        where a.account_id = m.account_id and a.state = 'active'
          and reel_private.media_photo_valid(a.id)), '[]'::jsonb)
    ) as member
    from (values (1, v_ct.inviter), (2, v_ct.accepter))
      m(ord, account_id)
    join reel_private.user_account u on u.id = m.account_id
    left join reel_private.profile p on p.account_id = m.account_id
  ) s;
  return jsonb_build_object(
    'planId', v_candidate.id,
    'planVersionId', v_cv.id,
    'teamId', v_candidate.team_id,
    'activityCodes', to_jsonb(v_cv.activity_codes),
    'startsAt', v_cv.starts_at,
    'endsAt', v_cv.ends_at,
    'regionCode', v_cv.region_code,
    'anywhere', v_cv.anywhere,
    'teamIntro', (select tp.intro from reel_private.team_profile tp
      where tp.team_id = v_candidate.team_id),
    'members', v_members,
    'termsPreview', reel_private.meeting_terms(
      v_basis.current_version_id, v_cv.id));
end $$;

create index plan_discovery_idx
  on reel_private.plan(status, expires_at, team_id);
create index plan_version_interval_idx
  on reel_private.plan_version(starts_at, ends_at);

-- Discovery read rate limits (08 section 6). Seed values are local
-- provisional numbers, not approved policy; tuning them is an
-- operator config change, never a client decision.
insert into reel_private.formation_rate_config(
    scope, window_seconds, max_attempts) values
  ('discovery_list_actor', 60, 120),
  ('discovery_photo_actor', 60, 600)
on conflict (scope) do nothing;

-- ---------------------------------------------------------------------
-- 6. discovery_list (PP-C-03). Basis Plan ownership is existence-
--    hidden (PT404). Own-side ineligibility is projected with reason
--    codes for the caller only (handoff section 1); the teammate is
--    projected as a boolean so their PASS/photo state is not
--    disclosed in detail. Every page re-evaluates the full hard
--    filter against current rows: a cursor never resurrects a
--    blocked, withdrawn or unpublished candidate.
-- ---------------------------------------------------------------------
create function public.discovery_list(
  p_basis_plan_id uuid, p_cursor text, p_limit integer,
  p_filter jsonb
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_basis_team uuid;
declare v_bt reel_private.team%rowtype;
declare v_basis reel_private.plan%rowtype;
declare v_bv reel_private.plan_version%rowtype;
declare v_limit integer;
declare v_filter jsonb;
declare v_filter_hash text;
declare v_cursor jsonb;
declare v_my_reasons jsonb;
declare v_teammate uuid;
declare v_teammate_eligible boolean;
declare v_basis_reasons text[] := '{}';
declare v_rate jsonb;
declare v_rows jsonb;
declare v_cards jsonb;
declare v_next_cursor text;
declare v_last jsonb;
begin
  if p_basis_plan_id is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_limit := coalesce(p_limit, 20);
  if v_limit < 1 then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_limit := least(v_limit, 50);
  v_actor := reel_private.formation_actor_account();
  v_basis_team := reel_private.plan_team_of(v_actor, p_basis_plan_id);
  select * into v_bt from reel_private.team where id = v_basis_team;
  -- Share locks on the basis Team guards serialize against
  -- disclosure/block writers (which take them exclusively) for the
  -- duration of this read.
  perform reel_private.formation_lock_guards(
    array[v_bt.inviter, v_bt.accepter], false);
  v_filter := reel_private.discovery_filter_canonical(p_filter);
  v_filter_hash := reel_private.discovery_filter_hash(v_filter);
  select * into v_basis from reel_private.plan
    where id = p_basis_plan_id;
  select * into v_bv from reel_private.plan_version
    where id = v_basis.current_version_id;
  if p_cursor is not null then
    v_cursor := reel_private.discovery_cursor_parse(p_cursor);
    if v_cursor->>'basis' is distinct from p_basis_plan_id::text
       or v_cursor->>'basisVersion'
            is distinct from v_basis.current_version_id::text
       or v_cursor->>'filter' is distinct from v_filter_hash
       or v_cursor->>'score' is null
       or v_cursor->>'startsAt' is null
       or v_cursor->>'planId' is null then
      raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
    end if;
  end if;
  v_rate := reel_private.formation_rate_consume(
    'discovery_list_actor',
    reel_private.formation_rate_subject(v_actor::text));
  if not coalesce((v_rate->>'allowed')::boolean, false) then
    raise sqlstate 'PT429' using message = 'RATE_LIMITED';
  end if;
  v_my_reasons := reel_private.discovery_eligibility(v_actor)->'reasons';
  v_teammate := case when v_actor = v_bt.inviter
    then v_bt.accepter else v_bt.inviter end;
  v_teammate_eligible := reel_private.discovery_eligible(v_teammate);
  if v_bt.state <> 'active'
     or reel_private.formation_pair_blocked(v_bt.inviter, v_bt.accepter)
  then
    v_basis_reasons := array_append(v_basis_reasons, 'TEAM_NOT_ACTIVE');
  end if;
  if v_basis.status <> 'published' then
    v_basis_reasons := array_append(
      v_basis_reasons, 'BASIS_PLAN_NOT_PUBLISHED');
  elsif v_basis.expires_at <= clock_timestamp()
     or v_bv.ends_at <= clock_timestamp() then
    v_basis_reasons := array_append(
      v_basis_reasons, 'BASIS_PLAN_EXPIRED');
  end if;
  if cardinality(v_basis_reasons) > 0
     or jsonb_array_length(v_my_reasons) > 0
     or not v_teammate_eligible then
    return jsonb_build_object('data', jsonb_build_object(
      'cards', '[]'::jsonb,
      'nextCursor', null,
      'eligibility', jsonb_build_object(
        'eligible', false,
        'myReasons', v_my_reasons,
        'teammateEligible', v_teammate_eligible,
        'basisReasons', to_jsonb(v_basis_reasons))));
  end if;
  -- Ranking and card construction run in ONE statement, so both
  -- read the same snapshot: a withdrawal, block, pause or version
  -- change committed after ranking cannot leak a stale card, and
  -- the card stage additionally pins the ranked candidate version
  -- and re-checks the hard filter before projecting.
  with ranked as (
    select p.id, p.current_version_id as version_id, v.starts_at,
      reel_private.discovery_score(
        v_basis.current_version_id, v.id) as score
    from reel_private.plan p
    join reel_private.plan_version v on v.id = p.current_version_id
    where p.status = 'published'
      and p.team_id <> v_basis.team_id
      and p.expires_at > clock_timestamp()
      and v.ends_at > clock_timestamp() + interval '60 minutes'
      and v.starts_at <= v_bv.ends_at - interval '60 minutes'
      and (v_bv.anywhere or v.anywhere
        or v.region_code = v_bv.region_code)
      and reel_private.discovery_pair_eligible(
        p_basis_plan_id, p.id)
      and (jsonb_array_length(v_filter->'activityCodes') = 0
        or v.activity_codes && array(
          select e #>> '{}'
          from jsonb_array_elements(v_filter->'activityCodes') e))
      and (jsonb_array_length(v_filter->'regionCodes') = 0
        or v.anywhere
        or v.region_code = any (array(
          select e #>> '{}'
          from jsonb_array_elements(v_filter->'regionCodes') e)))
  ), page as (
    select ranked.id, ranked.version_id, ranked.starts_at,
      ranked.score
    from ranked
    where v_cursor is null
       or ranked.score < (v_cursor->>'score')::numeric
       or (ranked.score = (v_cursor->>'score')::numeric
         and (ranked.starts_at
                > (v_cursor->>'startsAt')::timestamptz
           or (ranked.starts_at
                 = (v_cursor->>'startsAt')::timestamptz
             and ranked.id > (v_cursor->>'planId')::uuid)))
    order by ranked.score desc, ranked.starts_at asc, ranked.id asc
    limit v_limit + 1
  ), numbered as (
    select page.*,
      row_number() over (
        order by page.score desc, page.starts_at asc, page.id asc)
        as ord
    from page
  )
  select
    coalesce(jsonb_agg(jsonb_build_object(
        'planId', numbered.id,
        'score', numbered.score::text,
        'startsAt', numbered.starts_at)
      order by numbered.ord), '[]'::jsonb),
    coalesce(jsonb_agg(
        reel_private.discovery_card(p_basis_plan_id, numbered.id)
        order by numbered.ord)
      filter (where numbered.ord <= v_limit
        and exists (select 1 from reel_private.plan cp
          where cp.id = numbered.id
            and cp.current_version_id = numbered.version_id)
        and reel_private.discovery_pair_eligible(
          p_basis_plan_id, numbered.id)), '[]'::jsonb)
  into v_rows, v_cards
  from numbered;
  if jsonb_array_length(v_rows) > v_limit then
    v_last := v_rows->(v_limit - 1);
    v_next_cursor := reel_private.discovery_cursor_sign(
      jsonb_build_object(
        'v', '1',
        'basis', p_basis_plan_id,
        'basisVersion', v_basis.current_version_id,
        'filter', v_filter_hash,
        'score', v_last->>'score',
        'startsAt', v_last->>'startsAt',
        'planId', v_last->>'planId'));
  end if;
  return jsonb_build_object('data', jsonb_build_object(
    'cards', v_cards,
    'nextCursor', v_next_cursor,
    'eligibility', jsonb_build_object(
      'eligible', true,
      'myReasons', '[]'::jsonb,
      'teammateEligible', true,
      'basisReasons', '[]'::jsonb)));
end $$;

-- ---------------------------------------------------------------------
-- 7. discovery_photo_access (PP-C-04). Issue-time authorization for
--    the profile-photo Edge relay: the full hard filter is
--    re-evaluated against current rows under share locks on all
--    four guards, so a photo-disclosure withdrawal, block, pause or
--    eligibility loss committed before this call stops issuance
--    immediately (Decision 9), and one racing this call is
--    serialized by the guard locks. Every authorization failure is
--    the identical PT404: nonexistent, unrelated, blocked, withdrawn
--    and ineligible are indistinguishable. The rate limit is
--    consumed only after authorization succeeds, so quota state can
--    never become an existence oracle.
-- ---------------------------------------------------------------------
create function public.discovery_photo_access(
  p_basis_plan_id uuid, p_opponent_plan_id uuid, p_photo_id uuid
) returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_actor uuid;
declare v_basis_team uuid;
declare v_bt reel_private.team%rowtype;
declare v_candidate reel_private.plan%rowtype;
declare v_ct reel_private.team%rowtype;
declare v_photo reel_private.media_asset%rowtype;
declare v_rate jsonb;
begin
  if p_basis_plan_id is null or p_opponent_plan_id is null
     or p_photo_id is null then
    raise sqlstate 'PT422' using message = 'VALIDATION_FAILED';
  end if;
  v_actor := reel_private.formation_actor_account();
  v_basis_team := reel_private.plan_team_of(v_actor, p_basis_plan_id);
  select * into v_bt from reel_private.team where id = v_basis_team;
  select * into v_candidate from reel_private.plan
    where id = p_opponent_plan_id;
  if not found then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  select * into v_ct from reel_private.team
    where id = v_candidate.team_id;
  select * into v_photo from reel_private.media_asset
    where id = p_photo_id;
  if not found
     or v_photo.account_id not in (v_ct.inviter, v_ct.accepter) then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end if;
  perform reel_private.formation_lock_guards(
    array[v_bt.inviter, v_bt.accepter, v_ct.inviter, v_ct.accepter],
    false);
  if not reel_private.discovery_pair_eligible(
       p_basis_plan_id, p_opponent_plan_id) then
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
    'discovery_photo_actor',
    reel_private.formation_rate_subject(v_actor::text));
  if not coalesce((v_rate->>'allowed')::boolean, false) then
    raise sqlstate 'PT429' using message = 'RATE_LIMITED';
  end if;
  -- The caller never learns the storage object name: it embeds the
  -- owner's account id (account_id/photo_id.png), and the card
  -- contract carries no opponent accountId. Instead the caller
  -- receives a short-lived encrypted issue token that only the
  -- Edge relay can resolve (service-role RPC below). The Edge
  -- re-calls this function after downloading bytes, so a
  -- withdrawal committed mid-download still stops the response;
  -- the token alone grants nothing to a direct RPC caller.
  return jsonb_build_object('data', jsonb_build_object(
    'photoId', v_photo.id,
    'photoKind', v_photo.photo_kind,
    'issueToken', reel_private.discovery_cursor_sign(
      jsonb_build_object(
        'v', '1',
        'kind', 'discovery-photo-issue',
        'photoId', v_photo.id,
        'actor', v_actor,
        'exp', extract(epoch from
          clock_timestamp() + interval '60 seconds')::bigint))));
end $$;

-- Edge-only token resolution. service_role is the sole grantee, so
-- a client holding an issue token cannot turn it into a storage
-- path. Expiry and signature failures are the identical PT404.
create function public.discovery_photo_resolve(p_issue_token text)
returns jsonb language plpgsql volatile security definer
set search_path = '' as $$
declare v_payload jsonb;
declare v_photo reel_private.media_asset%rowtype;
begin
  begin
    v_payload := reel_private.discovery_cursor_parse(p_issue_token);
  exception when sqlstate 'PT422' then
    raise sqlstate 'PT404' using message = 'RESOURCE_NOT_FOUND';
  end;
  if v_payload->>'kind' is distinct from 'discovery-photo-issue'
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

revoke all on all tables in schema reel_private
  from public, anon, authenticated, service_role;
revoke execute on all functions in schema reel_private
  from public, anon, authenticated, service_role;
revoke execute on function
  public.discovery_list(uuid, text, integer, jsonb),
  public.discovery_photo_access(uuid, uuid, uuid)
  from public, anon, service_role;
grant execute on function
  public.discovery_list(uuid, text, integer, jsonb),
  public.discovery_photo_access(uuid, uuid, uuid)
  to authenticated;
revoke execute on function public.discovery_photo_resolve(text)
  from public, anon, authenticated;
grant execute on function public.discovery_photo_resolve(text)
  to service_role;
