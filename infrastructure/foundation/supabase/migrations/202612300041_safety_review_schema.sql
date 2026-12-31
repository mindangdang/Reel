-- S4-B3 (.041): report review + account restriction schema.
--
-- Owner Decisions confirmed 2026-12-30:
--   OD-S4-04 report review and account restriction are performed by
--     separate operators (enforced in .042, not only by role split);
--   OD-S4-05 fixed-term and indefinite restrictions are both supported;
--   OD-S4-06 restriction blocks new matching while existing
--     appointments and refunds are preserved (the existing restricted
--     capability contract is reused unchanged);
--   OD-S4-07 expiry auto-release and operator release are supported;
--   OD-S4-08 appeals are received through the customer-support channel
--     initially; there is no in-app appeal surface;
--   OD-S4-09 report assignee designation and reassignment are supported.
-- Single role per operator and the B1/B2 contracts stand. No operator,
-- role or business permission is seeded here: operator_permission stays
-- empty until a separate activation decision registers approved pairs.
--
-- Undecided and deliberately not invented here: report/restriction
-- reason taxonomy (codes are format-checked only, as in .013),
-- restriction duration cap, review SLA, extra approval for release,
-- detailed new-matching capability scope (existing restricted contract
-- applies as-is), evidence/history retention period, and the support
-- appeal procedure.

-- ---------------------------------------------------------------------
-- Report review state. Existing rows keep their state; open reports
-- hold evidence, closed reports have released it (the .025 chat purge
-- exemption already ends at resolved/rejected). Statement retention
-- itself is undecided, so nothing is deleted here.
-- ---------------------------------------------------------------------
-- No writer produced under_review before B3. A manually staged row in
-- that state has no assignee to preserve; refuse explicitly instead of
-- failing on the shape constraint below without guidance.
do $$
begin
  if exists (select from reel_private.safety_report
      where state = 'under_review') then
    raise exception 'S4-B3 upgrade preflight: safety_report rows in under_review exist before the review writer. Resolve or reset them to submitted, then rerun migration .041.';
  end if;
end;
$$;

alter table reel_private.safety_report
  add column assignee_operator_id uuid
    references reel_private.operator_account(id),
  add column decided_by_operator_id uuid
    references reel_private.operator_account(id),
  add column decided_at timestamptz,
  add column decision_reason_code text check (
    decision_reason_code is null
    or (char_length(decision_reason_code) between 1 and 64
        and decision_reason_code ~ '^[a-z]'
        and decision_reason_code !~ '[^a-z0-9_]')),
  add column evidence_state text not null default 'held'
    check (evidence_state in ('held', 'released')),
  add column revision bigint not null default 1 check (revision > 0);

update reel_private.safety_report
  set evidence_state = 'released'
  where state in ('resolved', 'rejected');

alter table reel_private.safety_report
  add constraint safety_report_review_shape check (
    (state = 'submitted' and assignee_operator_id is null
       and decided_by_operator_id is null and decided_at is null
       and decision_reason_code is null and evidence_state = 'held')
    or (state = 'under_review' and assignee_operator_id is not null
       and decided_by_operator_id is null and decided_at is null
       and decision_reason_code is null and evidence_state = 'held')
    -- Legacy closed rows predate the review writer and carry no
    -- decision attribution; new decisions always record all fields.
    or (state in ('resolved', 'rejected') and evidence_state = 'released'
       and (num_nonnulls(decided_by_operator_id, decided_at,
              decision_reason_code) in (0, 3))));

create index safety_report_queue_idx
  on reel_private.safety_report(created_at, id)
  where state in ('submitted', 'under_review');
create index safety_report_assignee_idx
  on reel_private.safety_report(assignee_operator_id, created_at, id)
  where state = 'under_review';

-- Assignee change history (OD-S4-09). Append-only: the audit log
-- records who acted, this table records who held the case.
create table reel_private.safety_report_assignment (
  id uuid primary key default gen_random_uuid(),
  report_id uuid not null references reel_private.safety_report(id),
  report_revision bigint not null check (report_revision > 0),
  from_operator_id uuid references reel_private.operator_account(id),
  to_operator_id uuid not null references reel_private.operator_account(id),
  assigned_by_operator_id uuid not null
    references reel_private.operator_account(id),
  assigned_at timestamptz not null default clock_timestamp(),
  unique (report_id, report_revision)
);
create index safety_report_assignment_report_idx
  on reel_private.safety_report_assignment(report_id, assigned_at, id);
alter table reel_private.safety_report_assignment
  enable row level security;

create function reel_private.reject_assignment_change() returns trigger
language plpgsql set search_path = '' as $$
begin
  raise sqlstate 'PT403' using message = 'ASSIGNMENT_APPEND_ONLY';
end;
$$;
create trigger safety_assignment_append_only
  before update or delete or truncate
  on reel_private.safety_report_assignment
  for each statement execute function reel_private.reject_assignment_change();

-- ---------------------------------------------------------------------
-- Account restriction history. user_account.account_state stays the
-- current-state authority; this table is the why/who/when record.
-- expires_at null is an indefinite restriction (OD-S4-05); no duration
-- cap is imposed because the cap is undecided.
-- ---------------------------------------------------------------------
create table reel_private.account_restriction (
  id uuid primary key default gen_random_uuid(),
  account_id uuid not null references reel_private.user_account(id),
  related_report_id uuid references reel_private.safety_report(id),
  reason_code text not null
    check (char_length(reason_code) between 1 and 64
      and reason_code ~ '^[a-z]' and reason_code !~ '[^a-z0-9_]'),
  restricted_by_operator_id uuid not null
    references reel_private.operator_account(id),
  restricted_at timestamptz not null default clock_timestamp(),
  expires_at timestamptz,
  state text not null default 'active'
    check (state in ('active', 'lifted')),
  lifted_at timestamptz,
  lifted_by_operator_id uuid references reel_private.operator_account(id),
  lift_kind text check (lift_kind in ('operator', 'expiry')),
  lift_reason_code text check (
    lift_reason_code is null
    or (char_length(lift_reason_code) between 1 and 64
        and lift_reason_code ~ '^[a-z]'
        and lift_reason_code !~ '[^a-z0-9_]')),
  revision bigint not null default 1 check (revision > 0),
  check (expires_at is null or expires_at > restricted_at),
  check ((state = 'active' and lifted_at is null
            and lifted_by_operator_id is null and lift_kind is null
            and lift_reason_code is null)
      or (state = 'lifted' and lifted_at is not null
            and lift_kind is not null and lift_reason_code is not null
            and (lift_kind = 'expiry') = (lifted_by_operator_id is null)))
);
-- At most one active restriction per account; extending a restriction
-- is lift + restrict until a separate contract says otherwise.
create unique index account_restriction_active_idx
  on reel_private.account_restriction(account_id) where state = 'active';
create index account_restriction_expiry_idx
  on reel_private.account_restriction(expires_at, id)
  where state = 'active' and expires_at is not null;
create index account_restriction_report_idx
  on reel_private.account_restriction(related_report_id)
  where related_report_id is not null;
alter table reel_private.account_restriction enable row level security;

-- ---------------------------------------------------------------------
-- Audit vocabulary for B3. Domain reason codes (decision/restriction
-- taxonomy, undecided) live on the domain rows; the audit log keeps
-- fixed event codes only, as in B1/B2. Expiry release is a machine
-- action with no operator, recorded under database_actor.
-- ---------------------------------------------------------------------
alter table reel_private.audit_log
  drop constraint audit_log_reason_code_check,
  add constraint audit_log_reason_code_check check (reason_code in (
    'manual_enrollment', 'access_granted', 'access_revoked',
    'access_suspended', 'access_restored', 'case_viewed', 'pg_match',
    'overdue_acknowledged', 'attendance_confirmed', 'excusing_evidence',
    'fault_evidence', 'report_viewed', 'report_assigned',
    'report_reassigned', 'report_resolved', 'report_rejected',
    'account_viewed', 'account_restricted', 'account_lifted',
    'restriction_expired')),
  drop constraint audit_log_role_at_action_check,
  add constraint audit_log_role_at_action_check check (
    role_at_action in ('database_owner', 'registry_admin', 'ops_readonly',
      'safety_reviewer', 'account_admin', 'settlement_reviewer',
      'finance_reconciler', 'system_worker'));

revoke all on reel_private.safety_report_assignment,
  reel_private.account_restriction
  from public, anon, authenticated, service_role;
revoke execute on function reel_private.reject_assignment_change()
  from public, anon, authenticated, service_role;
