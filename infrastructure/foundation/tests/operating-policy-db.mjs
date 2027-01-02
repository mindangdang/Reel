// P7 W2 (.048) operating policy DB contract: report taxonomy and
// SLA, sanction levels/reasons, two-person approval, restriction
// appeals, fault re-determination, and payment failure
// normalization. Disposable Foundation DB only; synthetic
// operators/accounts, each call on a new connection including both
// sides of the races. Permissions are synthetic test rows, removed
// in finally; production stays unseeded. Direct SQL fixtures stand
// in for clock movement and completed money movement, exactly like
// the other *-db suites.
import assert from 'node:assert/strict';
import {execFile, execFileSync} from 'node:child_process';
import {randomUUID} from 'node:crypto';
import {promisify} from 'node:util';
import {pgDiagnostic} from './pg-diagnostic.mjs';

const port = process.env.REEL_TEST_PGPORT || '55322';
const args = ['-X', '-h', '127.0.0.1', '-p', port, '-U', 'postgres',
  '-d', 'postgres', '-v', 'ON_ERROR_STOP=1', '-v', 'VERBOSITY=verbose', '-qAt'];
const options = {
  env: {PATH: process.env.PATH, PGPASSWORD: 'postgres', PGSSLMODE: 'disable',
    PGCONNECT_TIMEOUT: '5', PGOPTIONS: '-c statement_timeout=15000'},
  encoding: 'utf8', stdio: ['pipe', 'pipe', 'pipe'], timeout: 20000,
};
const sql = statement => {
  try {
    return execFileSync('psql', args, {...options, input: statement + ';'}).trim();
  } catch (error) {
    throw new Error(pgDiagnostic('statement', error.stderr, error.code));
  }
};
async function concurrent(statement) {
  const child = promisify(execFile)('psql', args, options);
  child.child.stdin.end(statement + ';');
  try {
    return (await child).stdout.trim();
  } catch (error) {
    return pgDiagnostic('transaction', error.stderr, error.code);
  }
}
const code = (statement, state) =>
  assert.throws(() => sql(statement), new RegExp('SQLSTATE=' + state));
const id = () => randomUUID();
const q = value => `'${String(value).replaceAll("'", "''")}'`;

function operator(admin = false) {
  const user = id(), session = id(), factor = id();
  const actor = sql(`insert into auth.users(id) values ('${user}');
    insert into auth.mfa_factors(id,user_id,factor_type,status,created_at,updated_at)
      values ('${factor}','${user}','totp','verified',now(),now());
    insert into auth.sessions(id,user_id,factor_id,aal)
      values ('${session}','${user}','${factor}','aal2');
    select reel_private.operator_enroll('${user}',${admin},gen_random_uuid())`);
  return {actor, user, session, factor};
}
function account() {
  const user = id(), session = id(), acct = id();
  sql(`insert into auth.users(id) values ('${user}');
    insert into auth.sessions(id,user_id) values ('${session}','${user}');
    insert into reel_private.account_guard(principal_id) values ('${acct}');
    insert into reel_private.user_account(id,registration_complete)
      values ('${acct}',true);
    insert into reel_private.auth_identity(auth_user_id,account_id)
      values ('${user}','${acct}')`);
  return {acct, user, session};
}
function issue(body, user) {
  const claims = {sub: user.user, session_id: user.session,
    role: 'authenticated', aal: 'aal2',
    exp: Math.floor(Date.now() / 1000) + 120};
  return sql(`begin; set local role authenticated;
    set local request.jwt.claims = '${JSON.stringify(claims)}';
    select public.operator_session_proof('${JSON.stringify(body)}'); commit`);
}
const runAs = (endpoint, user, body, proof = issue(body, user)) =>
  `begin; set local role service_role;
   select public.${endpoint}('${proof}', '${JSON.stringify(body)}'); commit`;
const call = (endpoint, user, body) => JSON.parse(sql(runAs(endpoint, user, body)));
const safety = (user, body) => call('ops_safety', user, body);
const accountOp = (user, body) => call('ops_account', user, body);
const finance = (user, body) => call('ops_finance', user, body);
// Ordinary authenticated account surface (notice, payment intent).
const asAccount = (user, expression) => {
  const claims = {sub: user.user, session_id: user.session,
    role: 'authenticated', aal: 'aal1',
    exp: Math.floor(Date.now() / 1000) + 120};
  return `begin; set local role authenticated;
    set local request.jwt.claims = '${JSON.stringify(claims)}';
    select ${expression}; commit`;
};
const accountState = acct => sql(
  `select account_state from reel_private.user_account where id='${acct}'`);
const backlog = () => JSON.parse(
  sql(`select reel_private.worker_backlog_areas()`));

// ACL: the new W2 tables stay off every API role, the notice surface
// is authenticated-only, and no permission is seeded by migration.
for (const role of ['anon', 'authenticated', 'service_role']) {
  assert.equal(sql(`select not exists (
      select from pg_class c join pg_namespace n on n.oid=c.relnamespace
      where n.nspname='reel_private'
        and c.relname in ('account_action_policy',
          'account_action_proposal', 'account_restriction_appeal')
        and (not c.relrowsecurity
          or has_table_privilege('${role}', c.oid,
               'select,insert,update,delete,truncate')))`), 't');
  assert.equal(sql(`select has_function_privilege('${role}',
      'public.account_restriction_notice()', 'execute')`),
    role === 'authenticated' ? 't' : 'f');
  assert.equal(sql(`select has_function_privilege('${role}',
      'public.ops_finance(uuid,jsonb)', 'execute')`),
    role === 'service_role' ? 't' : 'f');
}
assert.equal(sql(`select count(*) from reel_private.operator_permission
  where (role_name, action) in (
    ('safety_reviewer','report.view'), ('safety_reviewer','report.review'),
    ('account_admin','account.restrict'), ('account_admin','account.lift'),
    ('account_admin','account.appeal'),
    ('settlement_reviewer','settlement.view'),
    ('settlement_reviewer','settlement.review'))`), '0');
console.log('PASS W2 DB: ACL and unseeded permissions');

const manager = operator(true);
const reviewer = operator();
const admin = operator();
const admin2 = operator();
const admin3 = operator();
const settler = operator();
const settler2 = operator();
const settler3 = operator();
const reporter = account();

function grant(user, role, revision = 0) {
  return call('ops_operator_change', manager, {
    action: 'registry.grant', role, expectedRevision: revision,
    targetId: user.actor, idempotencyKey: id(),
    reasonCode: 'access_granted'});
}
function revoke(user, role, revision) {
  return call('ops_operator_change', manager, {
    action: 'registry.revoke', role, expectedRevision: revision,
    targetId: user.actor, idempotencyKey: id(),
    reasonCode: 'access_revoked'});
}
function makeReport(target, reasonCode, statement = 'synthetic statement') {
  const rid = id();
  sql(`insert into reel_private.safety_report(
      id, reporter, target, reason_code, statement)
    values ('${rid}','${reporter.acct}','${target}',
      '${reasonCode}', ${statement === null ? 'null' : q(statement)})`);
  return rid;
}
const restrict = (user, target, level, reasonCode = 'service_abuse',
    reasonDetail = null, relatedReportId = null) =>
  accountOp(user, {action: 'account.restrict', operation: 'restrict',
    targetId: target, relatedReportId, level, idempotencyKey: id(),
    reasonCode, reasonDetail});

sql(`insert into reel_private.operator_permission values
  ('safety_reviewer','report.view'), ('safety_reviewer','report.review'),
  ('account_admin','account.restrict'), ('account_admin','account.lift'),
  ('account_admin','account.appeal'),
  ('settlement_reviewer','settlement.view'),
  ('settlement_reviewer','settlement.review')`);
try {
  grant(reviewer, 'safety_reviewer');
  grant(admin, 'account_admin');
  grant(admin2, 'account_admin');
  grant(admin3, 'account_admin');
  grant(settler, 'settlement_reviewer');
  grant(settler2, 'settlement_reviewer');
  grant(settler3, 'settlement_reviewer');

  // -----------------------------------------------------------------
  // 1. Report taxonomy (Q11/OD-A3): the five codes are accepted,
  // other needs a statement, anything else is refused, and a report
  // alone never sanctions the target.
  // -----------------------------------------------------------------
  const taxonomyTarget = account();
  for (const reasonCode of ['rude', 'fake', 'unsafe', 'spam', 'other']) {
    makeReport(taxonomyTarget.acct, reasonCode,
      reasonCode === 'other' ? 'explained in words' : 'synthetic');
  }
  assert.equal(sql(`select count(*) from reel_private.safety_report
    where target='${taxonomyTarget.acct}'`), '5');
  code(`insert into reel_private.safety_report(reporter,target,reason_code,statement)
    values ('${reporter.acct}','${taxonomyTarget.acct}','other',null)`, 'PT422');
  code(`insert into reel_private.safety_report(reporter,target,reason_code,statement)
    values ('${reporter.acct}','${taxonomyTarget.acct}','other','   ')`, 'PT422');
  // Sanction vocabulary and free codes are not report codes.
  for (const bad of ['harassment', 'rudeness', 'abuse']) {
    code(`insert into reel_private.safety_report(reporter,target,reason_code,statement)
      values ('${reporter.acct}','${taxonomyTarget.acct}','${bad}','x')`, 'PT422');
  }
  // No report-count auto-sanction: state untouched, no restriction.
  assert.equal(accountState(taxonomyTarget.acct), 'normal');
  assert.equal(sql(`select count(*) from reel_private.account_restriction
    where account_id='${taxonomyTarget.acct}'`), '0');
  console.log('PASS W2 DB: 1 report taxonomy, other needs statement, no auto-sanction');

  // -----------------------------------------------------------------
  // 2. Report SLA (Q14/OD-A6): triage, first-review recording,
  // exact deadline boundaries, backlog counts, breach changes no
  // state by itself.
  // -----------------------------------------------------------------
  const slaTarget = account();
  const triageReport = makeReport(slaTarget.acct, 'unsafe');
  const triaged = safety(reviewer, {action: 'report.review',
    operation: 'triage', targetId: triageReport, expectedRevision: 1,
    idempotencyKey: id(), urgency: 'urgent', reasonCode: 'report_triaged'});
  assert.deepEqual(triaged, {result: 'applied', revision: 2});
  assert.equal(sql(`select urgency, urgency_set_by_operator_id='${reviewer.actor}',
      urgency_set_at is not null
    from reel_private.safety_report where id='${triageReport}'`),
    'urgent|t|t');
  // Same urgency again is a state conflict, not a silent no-op.
  code(runAs('ops_safety', reviewer, {action: 'report.review',
    operation: 'triage', targetId: triageReport, expectedRevision: 2,
    idempotencyKey: id(), urgency: 'urgent',
    reasonCode: 'report_triaged'}), 'PT409');
  // De-escalation clears the attribution (shape constraint).
  assert.deepEqual(safety(reviewer, {action: 'report.review',
    operation: 'triage', targetId: triageReport, expectedRevision: 2,
    idempotencyKey: id(), urgency: 'normal',
    reasonCode: 'report_triaged'}), {result: 'applied', revision: 3});
  assert.equal(sql(`select urgency, urgency_set_by_operator_id is null,
      urgency_set_at is null
    from reel_private.safety_report where id='${triageReport}'`),
    'normal|t|t');
  safety(reviewer, {action: 'report.review', operation: 'triage',
    targetId: triageReport, expectedRevision: 3, idempotencyKey: id(),
    urgency: 'urgent', reasonCode: 'report_triaged'});
  // Urgent first-review deadline is receipt + 24h exactly.
  assert.equal(sql(`select (reel_private.safety_report_sla(r, clock_timestamp())
        ->>'firstReviewDeadlineAt')::timestamptz
        = r.created_at + interval '24 hours',
      (reel_private.safety_report_sla(r, clock_timestamp())
        ->>'finalDeadlineAt')::timestamptz
        = r.created_at + interval '7 days'
    from reel_private.safety_report r where r.id='${triageReport}'`), 't|t');

  // First review is recorded by the first audited detail view, once,
  // without a revision bump.
  const detailReport = makeReport(slaTarget.acct, 'rude');
  const detail = safety(reviewer, {action: 'report.view',
    operation: 'detail', targetId: detailReport, expectedRevision: 1,
    idempotencyKey: id(), reasonCode: 'report_viewed'});
  assert.equal(detail.revision, 1);
  assert.equal(detail.sla.firstReviewState, 'met');
  const firstReviewedAt = sql(`select first_reviewed_at
    from reel_private.safety_report where id='${detailReport}'`);
  assert.ok(firstReviewedAt);
  safety(reviewer, {action: 'report.view', operation: 'detail',
    targetId: detailReport, expectedRevision: 1, idempotencyKey: id(),
    reasonCode: 'report_viewed'});
  assert.equal(sql(`select first_reviewed_at
    from reel_private.safety_report where id='${detailReport}'`),
    firstReviewedAt);
  // ... or by the first assignment, whichever comes first.
  const assignReport = makeReport(slaTarget.acct, 'spam');
  safety(reviewer, {action: 'report.review', operation: 'assign',
    targetId: assignReport, expectedRevision: 1, idempotencyKey: id(),
    assigneeId: reviewer.actor, reasonCode: 'report_assignment'});
  assert.equal(sql(`select first_reviewed_at is not null
    from reel_private.safety_report where id='${assignReport}'`), 't');

  // Exact boundaries against an explicit clock: at the deadline is
  // still pending/met, one second past it is overdue/met_late.
  const boundary = makeReport(slaTarget.acct, 'fake');
  const slaAt = (setClause, nowExpr) => JSON.parse(sql(
    `update reel_private.safety_report set ${setClause}
      where id='${boundary}';
     select reel_private.safety_report_sla(r, ${nowExpr})
       from reel_private.safety_report r where r.id='${boundary}'`));
  const t0 = `'2027-01-01T00:00:00Z'::timestamptz`;
  // Urgent 24h.
  let sla = slaAt(`created_at=${t0}, urgency='urgent',
      urgency_set_by_operator_id='${reviewer.actor}',
      urgency_set_at=${t0}, first_reviewed_at=null`,
    `${t0} + interval '24 hours'`);
  assert.equal(sla.firstReviewState, 'pending');
  sla = slaAt(`first_reviewed_at=null`,
    `${t0} + interval '24 hours 1 second'`);
  assert.equal(sla.firstReviewState, 'overdue');
  sla = slaAt(`first_reviewed_at=${t0} + interval '24 hours'`,
    `${t0} + interval '3 days'`);
  assert.equal(sla.firstReviewState, 'met');
  sla = slaAt(`first_reviewed_at=${t0} + interval '24 hours 1 second'`,
    `${t0} + interval '3 days'`);
  assert.equal(sla.firstReviewState, 'met_late');
  // Normal 72h.
  sla = slaAt(`urgency='normal', urgency_set_by_operator_id=null,
      urgency_set_at=null, first_reviewed_at=null`,
    `${t0} + interval '72 hours'`);
  assert.equal(sla.firstReviewState, 'pending');
  sla = slaAt(`first_reviewed_at=null`,
    `${t0} + interval '72 hours 1 second'`);
  assert.equal(sla.firstReviewState, 'overdue');
  sla = slaAt(`first_reviewed_at=${t0} + interval '72 hours'`,
    `${t0} + interval '5 days'`);
  assert.equal(sla.firstReviewState, 'met');
  sla = slaAt(`first_reviewed_at=${t0} + interval '72 hours 1 second'`,
    `${t0} + interval '5 days'`);
  assert.equal(sla.firstReviewState, 'met_late');
  // Final decision 7d.
  sla = slaAt(`first_reviewed_at=${t0} + interval '1 hour'`,
    `${t0} + interval '7 days'`);
  assert.equal(sla.finalState, 'pending');
  sla = slaAt(`first_reviewed_at=${t0} + interval '1 hour'`,
    `${t0} + interval '7 days 1 second'`);
  assert.equal(sla.finalState, 'overdue');
  sla = slaAt(`state='resolved', evidence_state='released',
      decided_by_operator_id='${reviewer.actor}',
      decision_reason_code='evidence_confirmed',
      decided_at=${t0} + interval '7 days'`,
    `${t0} + interval '9 days'`);
  assert.equal(sla.finalState, 'met');
  sla = slaAt(`decided_at=${t0} + interval '7 days 1 second'`,
    `${t0} + interval '9 days'`);
  assert.equal(sla.finalState, 'met_late');

  // Backlog counts move by exactly the breaching fixtures, and a
  // breach alone never transitions a report.
  const before = backlog().reportReview;
  const urgentLate = makeReport(slaTarget.acct, 'unsafe');
  sql(`update reel_private.safety_report
    set created_at=clock_timestamp() - interval '25 hours',
        urgency='urgent',
        urgency_set_by_operator_id='${reviewer.actor}',
        urgency_set_at=clock_timestamp() - interval '25 hours'
    where id='${urgentLate}'`);
  const finalLate = makeReport(slaTarget.acct, 'rude');
  sql(`update reel_private.safety_report
    set created_at=clock_timestamp() - interval '8 days',
        first_reviewed_at=clock_timestamp() - interval '7 days'
    where id='${finalLate}'`);
  const fresh = makeReport(slaTarget.acct, 'spam');
  const after = backlog().reportReview;
  assert.equal(after.waiting - before.waiting, 3);
  assert.equal(after.overdue - before.overdue, 2);
  assert.equal(after.firstReviewOverdue - before.firstReviewOverdue, 1);
  assert.equal(after.finalOverdue - before.finalOverdue, 1);
  assert.equal(after.urgentWaiting - before.urgentWaiting, 1);
  assert.equal(sql(`select count(*) from reel_private.safety_report
    where id in ('${urgentLate}','${finalLate}','${fresh}')
      and state='submitted' and decided_at is null`), '3');
  console.log('PASS W2 DB: 2 SLA triage, first review, boundaries, backlog, no auto-transition');

  // -----------------------------------------------------------------
  // 3. Sanction levels and reasons (Q12/OD-A3/A4).
  // -----------------------------------------------------------------
  const warned = account();
  const epochBefore = sql(`select epoch from reel_private.account_guard
    where principal_id='${warned.acct}'`);
  const warning = restrict(admin, warned.acct, 'warning', 'harassment');
  assert.equal(warning.result, 'applied');
  assert.equal(warning.restriction.state, 'recorded');
  assert.equal(warning.restriction.level, 'warning');
  assert.equal(warning.restriction.expiresAt, null);
  assert.ok(warning.restriction.notifiedAt);
  assert.equal(accountState(warned.acct), 'normal');
  assert.equal(sql(`select epoch from reel_private.account_guard
    where principal_id='${warned.acct}'`), epochBefore);
  assert.equal(sql(`select count(*) from reel_private.outbox
    where event_type='safety.restriction.noticed'
      and aggregate_id='${warning.restriction.restrictionId}'
      and recipient='${warned.acct}'`), '1');
  // No two-person proposal is created for a one-person sanction.
  assert.equal(sql(`select count(*) from reel_private.account_action_proposal
    where account_id='${warned.acct}'`), '0');
  // A warning neither blocks nor is blocked by a later restriction,
  // and status exposes the recorded history.
  const afterWarning = restrict(admin, warned.acct, 'hours_24', 'spam_abuse');
  assert.equal(afterWarning.restriction.state, 'active');
  assert.equal(accountState(warned.acct), 'restricted');
  const warnedStatus = accountOp(admin, {action: 'account.lift',
    operation: 'status', targetId: warned.acct, idempotencyKey: id(),
    reasonCode: 'account_viewed'});
  assert.equal(warnedStatus.warnings.length, 1);
  assert.equal(warnedStatus.warnings[0].level, 'warning');

  // Fixed levels derive expires_at from restricted_at exactly, by
  // one account_admin.
  for (const [level, interval] of [['hours_24', '24 hours'],
      ['days_7', '7 days'], ['days_30', '30 days']]) {
    const acct = account();
    const applied = restrict(admin, acct.acct, level, 'meeting_abuse');
    assert.equal(applied.result, 'applied');
    assert.equal(sql(`select expires_at = restricted_at + interval '${interval}',
        notified_at = restricted_at, confirmed_by_operator_id is null
      from reel_private.account_restriction
      where id='${applied.restriction.restrictionId}'`), 't|t|t');
    assert.equal(accountState(acct.acct), 'restricted');
    assert.equal(sql(`select count(*) from reel_private.account_action_proposal
      where account_id='${acct.acct}'`), '0');
  }
  // Reason taxonomy: other needs detail, report codes are not
  // sanction reasons, at the RPC and at the table alike.
  const reasonTarget = account();
  code(runAs('ops_account', admin, {action: 'account.restrict',
    operation: 'restrict', targetId: reasonTarget.acct,
    relatedReportId: null, level: 'warning', idempotencyKey: id(),
    reasonCode: 'other', reasonDetail: null}), 'PT422');
  code(runAs('ops_account', admin, {action: 'account.restrict',
    operation: 'restrict', targetId: reasonTarget.acct,
    relatedReportId: null, level: 'warning', idempotencyKey: id(),
    reasonCode: 'rude', reasonDetail: null}), 'PT422');
  const otherWarning = restrict(admin, reasonTarget.acct, 'warning',
    'other', 'documented detail');
  assert.equal(otherWarning.restriction.reasonDetail, 'documented detail');
  code(`insert into reel_private.account_restriction(
      account_id, reason_code, restricted_by_operator_id)
    values ('${reasonTarget.acct}','rude','${admin.actor}')`, 'PT422');
  code(`insert into reel_private.account_restriction(
      account_id, reason_code, restricted_by_operator_id)
    values ('${reasonTarget.acct}','other','${admin.actor}')`, 'PT422');
  // The 30-day cap binds direct writes too; exactly 30 days is legal.
  // statement_timestamp: restricted_at and expires_at must derive
  // from one instant, or separate clock_timestamp() calls can put
  // expires_at microseconds past the exact cap and flake the insert.
  code(`insert into reel_private.account_restriction(
      account_id, reason_code, restricted_by_operator_id,
      restricted_at, expires_at)
    values ('${reasonTarget.acct}','service_abuse','${admin.actor}',
      statement_timestamp(),
      statement_timestamp() + interval '30 days 1 second')`,
    'PT422');
  assert.equal(sql(`begin;
    insert into reel_private.account_restriction(
      account_id, reason_code, restricted_by_operator_id,
      restricted_at, expires_at)
    values ('${reasonTarget.acct}','service_abuse','${admin.actor}',
      statement_timestamp(),
      statement_timestamp() + interval '30 days');
    select 'inserted'; rollback`), 'inserted');
  console.log('PASS W2 DB: 3 warning recorded, fixed-term derivation, reason taxonomy, 30d cap');

  // -----------------------------------------------------------------
  // 4. Two-person approval (Q13/OD-A5): indefinite restrict, manual
  // lift and shorten propose first; a different account_admin
  // confirms the exact terms; stale proposals are superseded.
  // -----------------------------------------------------------------
  const twoTarget = account();
  const anchorReport = makeReport(twoTarget.acct, 'unsafe');
  const indefiniteBody = {action: 'account.restrict',
    operation: 'restrict', targetId: twoTarget.acct,
    relatedReportId: anchorReport, level: 'indefinite',
    idempotencyKey: id(), reasonCode: 'safety_violation',
    reasonDetail: null};
  const proposed = accountOp(admin, indefiniteBody);
  assert.equal(proposed.result, 'proposed');
  assert.equal(proposed.proposal.kind, 'restrict_indefinite');
  assert.equal(proposed.proposal.proposerId, admin.actor);
  // Nothing is applied yet.
  assert.equal(accountState(twoTarget.acct), 'normal');
  assert.equal(sql(`select count(*) from reel_private.account_restriction
    where account_id='${twoTarget.acct}'`), '0');
  // The proposer cannot confirm their own proposal.
  code(runAs('ops_account', admin,
    {...indefiniteBody, idempotencyKey: id()}), 'PT403');
  // A confirmer repeating different terms is refused, both on the
  // reason and on the related report.
  code(runAs('ops_account', admin2,
    {...indefiniteBody, idempotencyKey: id(), reasonCode: 'service_abuse'}),
    'PT409');
  code(runAs('ops_account', admin2,
    {...indefiniteBody, idempotencyKey: id(), relatedReportId: null}),
    'PT409');
  assert.equal(accountState(twoTarget.acct), 'normal');
  const confirmBody = {...indefiniteBody, idempotencyKey: id()};
  const confirmed = accountOp(admin2, confirmBody);
  assert.equal(confirmed.result, 'applied');
  assert.equal(confirmed.restriction.state, 'active');
  assert.equal(confirmed.restriction.level, 'indefinite');
  assert.equal(confirmed.restriction.expiresAt, null);
  assert.equal(confirmed.restriction.restrictedById, admin.actor);
  assert.equal(confirmed.restriction.confirmedById, admin2.actor);
  assert.equal(accountState(twoTarget.acct), 'restricted');
  assert.equal(sql(`select state, confirmed_by_operator_id='${admin2.actor}'
    from reel_private.account_action_proposal
    where id='${proposed.proposal.proposalId}'`), 'applied|t');
  // Idempotent replay returns each side's own receipt, no re-apply.
  assert.deepEqual(accountOp(admin, indefiniteBody),
    {result: 'proposed', revision: 0});
  assert.deepEqual(accountOp(admin2, confirmBody),
    {result: 'applied', revision: 1});
  assert.equal(sql(`select count(*) from reel_private.account_restriction
    where account_id='${twoTarget.acct}'`), '1');

  // Manual lift is two-person as well.
  const liftBody = {action: 'account.lift', operation: 'lift',
    targetId: twoTarget.acct,
    restrictionId: confirmed.restriction.restrictionId,
    expectedRevision: 1, idempotencyKey: id(),
    reasonCode: 'appeal_accepted', reasonDetail: null};
  assert.equal(accountOp(admin2, liftBody).result, 'proposed');
  assert.equal(accountState(twoTarget.acct), 'restricted');
  code(runAs('ops_account', admin2, {...liftBody, idempotencyKey: id()}),
    'PT403');
  code(runAs('ops_account', admin,
    {...liftBody, idempotencyKey: id(), reasonCode: 'mistake'}), 'PT409');
  const liftConfirm = {...liftBody, idempotencyKey: id()};
  const lifted = accountOp(admin, liftConfirm);
  assert.equal(lifted.result, 'applied');
  assert.equal(lifted.restriction.state, 'lifted');
  assert.equal(lifted.restriction.liftKind, 'operator');
  assert.equal(accountState(twoTarget.acct), 'normal');
  assert.deepEqual(accountOp(admin2, liftBody),
    {result: 'proposed', revision: 1});
  assert.deepEqual(accountOp(admin, liftConfirm),
    {result: 'applied', revision: 2});
  assert.equal(sql(`select count(*) from reel_private.outbox
    where event_type='safety.restriction.lifted'
      and aggregate_id='${confirmed.restriction.restrictionId}'
      and recipient='${twoTarget.acct}'`), '1');

  // Shorten: proposed terms execute on confirmation; an expiry
  // already in the past is then released by the Worker exactly once.
  const shortenTarget = account();
  const longRestriction = restrict(admin, shortenTarget.acct, 'days_30',
    'service_abuse').restriction;
  sql(`update reel_private.account_restriction x
    set restricted_at=t.at - interval '2 days',
        notified_at=t.at - interval '2 days',
        expires_at=t.at + interval '28 days'
    from (select clock_timestamp() as at) t
    where x.id='${longRestriction.restrictionId}'`);
  const shortenBody = {action: 'account.lift', operation: 'shorten',
    targetId: shortenTarget.acct,
    restrictionId: longRestriction.restrictionId, expectedRevision: 1,
    newLevel: 'hours_24', idempotencyKey: id(),
    reasonCode: 'appeal_accepted', reasonDetail: null};
  assert.equal(accountOp(admin, shortenBody).result, 'proposed');
  code(runAs('ops_account', admin, {...shortenBody, idempotencyKey: id()}),
    'PT403');
  code(runAs('ops_account', admin2,
    {...shortenBody, idempotencyKey: id(), newLevel: 'days_7'}), 'PT409');
  const shortened = accountOp(admin2, {...shortenBody, idempotencyKey: id()});
  assert.equal(shortened.result, 'applied');
  assert.equal(shortened.restriction.level, 'hours_24');
  assert.equal(sql(`select expires_at = restricted_at + interval '24 hours',
      expires_at < clock_timestamp(), state
    from reel_private.account_restriction
    where id='${longRestriction.restrictionId}'`), 't|t|active');
  // Shortening alone does not release; the Worker expiry path does.
  assert.equal(accountState(shortenTarget.acct), 'restricted');
  const expired = JSON.parse(sql(
    `begin; set local role service_role;
     select public.account_restriction_expire_due(10); commit`));
  assert.ok(expired.data.expired >= 1);
  assert.equal(sql(`select state, lift_kind
    from reel_private.account_restriction
    where id='${longRestriction.restrictionId}'`), 'lifted|expiry');
  assert.equal(accountState(shortenTarget.acct), 'normal');
  // A shorten that would not shorten is refused before proposing.
  const weekTarget = account();
  const weekRestriction = restrict(admin, weekTarget.acct, 'days_7',
    'spam_abuse').restriction;
  code(runAs('ops_account', admin, {action: 'account.lift',
    operation: 'shorten', targetId: weekTarget.acct,
    restrictionId: weekRestriction.restrictionId, expectedRevision: 1,
    newLevel: 'days_30', idempotencyKey: id(),
    reasonCode: 'appeal_accepted', reasonDetail: null}), 'PT409');
  assert.equal(sql(`select count(*) from reel_private.account_action_proposal
    where account_id='${weekTarget.acct}' and state='pending'`), '0');

  // Concurrent confirmation: exactly one confirmer applies.
  const raceTarget = account();
  const raceBody = {action: 'account.restrict', operation: 'restrict',
    targetId: raceTarget.acct, relatedReportId: null,
    level: 'indefinite', idempotencyKey: id(),
    reasonCode: 'service_abuse', reasonDetail: null};
  accountOp(admin, raceBody);
  const confirmRace = await Promise.all([admin2, admin3].map(user =>
    concurrent(runAs('ops_account', user,
      {...raceBody, idempotencyKey: id()}))));
  assert.equal(confirmRace.filter(v => v.includes('"result": "applied"')).length, 1);
  assert.equal(confirmRace.filter(v => v.includes('SQLSTATE=PT409')).length, 1);
  assert.equal(sql(`select count(*) from reel_private.account_restriction
    where account_id='${raceTarget.acct}' and state='active'`), '1');
  // Concurrent identical proposals serialize into propose + confirm.
  const raceTarget2 = account();
  const raceBody2 = {...raceBody, targetId: raceTarget2.acct};
  const proposeRace = await Promise.all([admin, admin2].map(user =>
    concurrent(runAs('ops_account', user,
      {...raceBody2, idempotencyKey: id()}))));
  assert.equal(proposeRace.filter(v => v.includes('"result": "proposed"')).length, 1);
  assert.equal(proposeRace.filter(v => v.includes('"result": "applied"')).length, 1);
  assert.equal(sql(`select count(*) from reel_private.account_restriction
    where account_id='${raceTarget2.acct}' and state='active'`), '1');

  // Role change invalidates the proposal; the next caller becomes
  // the new proposer instead of confirming a stale approval.
  const roleAdmin = operator();
  grant(roleAdmin, 'account_admin');
  const roleTarget = account();
  const roleBody = {action: 'account.restrict', operation: 'restrict',
    targetId: roleTarget.acct, relatedReportId: null,
    level: 'indefinite', idempotencyKey: id(),
    reasonCode: 'impersonation', reasonDetail: null};
  const staleProposal = accountOp(roleAdmin, roleBody).proposal;
  revoke(roleAdmin, 'account_admin', 1);
  grant(roleAdmin, 'account_admin', 2);
  const reproposed = accountOp(admin2, {...roleBody, idempotencyKey: id()});
  assert.equal(reproposed.result, 'proposed');
  assert.equal(reproposed.proposal.proposerId, admin2.actor);
  assert.equal(sql(`select state from reel_private.account_action_proposal
    where id='${staleProposal.proposalId}'`), 'superseded');
  assert.equal(accountState(roleTarget.acct), 'normal');
  assert.equal(accountOp(roleAdmin,
    {...roleBody, idempotencyKey: id()}).result, 'applied');
  // Permission revoke/re-grant cycles invalidate via the policy
  // epoch even though the permission row exists again.
  const epochTarget = account();
  const epochBody = {...roleBody, targetId: epochTarget.acct};
  const epochProposal = accountOp(admin, epochBody).proposal;
  sql(`delete from reel_private.operator_permission
        where role_name='account_admin' and action='account.restrict';
       insert into reel_private.operator_permission
        values ('account_admin','account.restrict')`);
  const epochReproposed = accountOp(admin2,
    {...epochBody, idempotencyKey: id()});
  assert.equal(epochReproposed.result, 'proposed');
  assert.equal(sql(`select state from reel_private.account_action_proposal
    where id='${epochProposal.proposalId}'`), 'superseded');
  assert.equal(accountOp(admin,
    {...epochBody, idempotencyKey: id()}).result, 'applied');
  console.log('PASS W2 DB: 4 two-person restrict/lift/shorten, races, stale proposal supersede, replay');

  // -----------------------------------------------------------------
  // 5. Restriction appeal (Q16): support-channel registration with
  // identity check and grounds, 30-day deadline with exception,
  // independent review, execution still two-person, no automatic
  // release, notice without reporter identity.
  // -----------------------------------------------------------------
  const appealRegister = (user, target, restrictionId, overrides = {}) =>
    accountOp(user, {action: 'account.appeal',
      operation: 'appeal_register', targetId: target, restrictionId,
      receivedAt: new Date().toISOString(), identityVerified: true,
      groundsCode: 'new_evidence', groundsDetail: 'synthetic grounds',
      exceptionReasonCode: null, idempotencyKey: id(), ...overrides});
  const appealDecide = (user, target, appealId, decision,
      newLevel = null, reasonCode = 'appeal_accepted') =>
    accountOp(user, {action: 'account.appeal',
      operation: 'appeal_decide', targetId: target, appealId,
      expectedRevision: 1, decision, newLevel, idempotencyKey: id(),
      reasonCode, reasonDetail: null});

  // Deadline boundary: notice 31 days ago, receipt exactly at
  // notice+30d is inside; one second later needs an exception.
  const lateTarget = account();
  const lateRestriction = restrict(admin, lateTarget.acct, 'days_30',
    'service_abuse').restriction;
  sql(`update reel_private.account_restriction x
    set restricted_at=t.at - interval '31 days',
        notified_at=t.at - interval '31 days',
        expires_at=t.at - interval '1 day'
    from (select clock_timestamp() as at) t
    where x.id='${lateRestriction.restrictionId}'`);
  const notifiedAt = sql(`select notified_at
    from reel_private.account_restriction
    where id='${lateRestriction.restrictionId}'`);
  const atDeadline = sql(
    `select ('${notifiedAt}'::timestamptz + interval '30 days')::text`);
  const pastDeadline = sql(
    `select ('${notifiedAt}'::timestamptz
      + interval '30 days 1 second')::text`);
  // Registration validation: identity check and grounds are required,
  // receipt cannot precede the restriction or lie in the future.
  for (const overrides of [{identityVerified: false},
      {groundsDetail: '   '}, {groundsCode: 'Bad Code'},
      {exceptionReasonCode: 'sympathy'},
      {receivedAt: sql(`select (clock_timestamp()
        - interval '32 days')::text`)},
      {receivedAt: sql(`select (clock_timestamp()
        + interval '1 day')::text`)}]) {
    code(runAs('ops_account', admin2, {action: 'account.appeal',
      operation: 'appeal_register', targetId: lateTarget.acct,
      restrictionId: lateRestriction.restrictionId,
      receivedAt: atDeadline, identityVerified: true,
      groundsCode: 'new_evidence', groundsDetail: 'synthetic grounds',
      exceptionReasonCode: null, idempotencyKey: id(), ...overrides}),
      'PT422');
  }
  code(runAs('ops_account', admin2, {action: 'account.appeal',
    operation: 'appeal_register', targetId: lateTarget.acct,
    restrictionId: lateRestriction.restrictionId,
    receivedAt: pastDeadline, identityVerified: true,
    groundsCode: 'new_evidence', groundsDetail: 'synthetic grounds',
    exceptionReasonCode: null, idempotencyKey: id()}), 'PT422');
  const boundaryAppeal = appealRegister(admin2, lateTarget.acct,
    lateRestriction.restrictionId, {receivedAt: atDeadline});
  assert.equal(boundaryAppeal.result, 'applied');
  assert.equal(boundaryAppeal.appeal.state, 'received');
  // One pending appeal per restriction.
  code(runAs('ops_account', admin2, {action: 'account.appeal',
    operation: 'appeal_register', targetId: lateTarget.acct,
    restrictionId: lateRestriction.restrictionId,
    receivedAt: atDeadline, identityVerified: true,
    groundsCode: 'new_evidence', groundsDetail: 'again',
    exceptionReasonCode: null, idempotencyKey: id()}), 'PT409');
  // The restrictor never reviews their own sanction.
  code(runAs('ops_account', admin, {action: 'account.appeal',
    operation: 'appeal_decide', targetId: lateTarget.acct,
    appealId: boundaryAppeal.appeal.appealId, expectedRevision: 1,
    decision: 'upheld', newLevel: null, idempotencyKey: id(),
    reasonCode: 'appeal_reviewed', reasonDetail: null}), 'PT403');
  // Upheld: decided and noticed, restriction untouched.
  const upheldBody = {action: 'account.appeal',
    operation: 'appeal_decide', targetId: lateTarget.acct,
    appealId: boundaryAppeal.appeal.appealId, expectedRevision: 1,
    decision: 'upheld', newLevel: null, idempotencyKey: id(),
    reasonCode: 'appeal_reviewed', reasonDetail: null};
  const upheld = accountOp(admin2, upheldBody);
  assert.equal(upheld.result, 'applied');
  assert.equal(upheld.appeal.decision, 'upheld');
  assert.equal(upheld.proposal, null);
  assert.deepEqual(accountOp(admin2, upheldBody),
    {result: 'applied', revision: 2});
  assert.equal(sql(`select state from reel_private.account_restriction
    where id='${lateRestriction.restrictionId}'`), 'active');
  assert.equal(accountState(lateTarget.acct), 'restricted');
  assert.equal(sql(`select count(*) from reel_private.outbox
    where event_type='safety.appeal.decided'
      and aggregate_id='${lateRestriction.restrictionId}'
      and recipient='${lateTarget.acct}'`), '1');

  // Past the deadline with a material-error exception: accepted,
  // and a lifted outcome still needs a second admin to execute.
  const exceptionTarget = account();
  const exceptionRestriction = restrict(admin, exceptionTarget.acct,
    'days_30', 'harassment').restriction;
  sql(`update reel_private.account_restriction x
    set restricted_at=t.at - interval '40 days',
        notified_at=t.at - interval '40 days',
        expires_at=t.at - interval '10 days'
    from (select clock_timestamp() as at) t
    where x.id='${exceptionRestriction.restrictionId}'`);
  const exceptionAppeal = appealRegister(admin2, exceptionTarget.acct,
    exceptionRestriction.restrictionId,
    {receivedAt: sql(`select (clock_timestamp()
        - interval '1 hour')::text`),
     exceptionReasonCode: 'material_error',
     groundsCode: 'material_error'});
  assert.equal(exceptionAppeal.appeal.exceptionReasonCode, 'material_error');
  const liftedAppeal = appealDecide(admin2, exceptionTarget.acct,
    exceptionAppeal.appeal.appealId, 'lifted');
  assert.equal(liftedAppeal.result, 'proposed');
  assert.equal(liftedAppeal.proposal.kind, 'lift');
  assert.equal(liftedAppeal.proposal.appealId,
    exceptionAppeal.appeal.appealId);
  const appealState = () => JSON.parse(sql(asAccount(exceptionTarget,
    'public.account_restriction_notice()'))).data.appeals[0].approvalState;
  const appealEvents = () => JSON.parse(sql(asAccount(exceptionTarget,
    'public.formation_inbox_list(50)'))).data.events.filter(event =>
      event.destinationKind === 'restriction').map(event => event.eventType);
  assert.equal(appealState(), 'pending');
  assert.deepEqual(appealEvents(), ['safety.appeal.pending', 'safety.appeal.received',
    'safety.restriction.noticed']);
  // No automatic release on the appeal decision itself.
  assert.equal(accountState(exceptionTarget.acct), 'restricted');
  const appealLiftBody = {action: 'account.lift', operation: 'lift',
    targetId: exceptionTarget.acct,
    restrictionId: exceptionRestriction.restrictionId,
    expectedRevision: 1, idempotencyKey: id(),
    reasonCode: 'appeal_accepted', reasonDetail: null};
  code(runAs('ops_account', admin2, appealLiftBody), 'PT403');
  assert.equal(accountOp(admin3, appealLiftBody).result, 'applied');
  assert.equal(accountState(exceptionTarget.acct), 'normal');
  assert.equal(appealState(), 'applied');
  assert.equal(appealEvents().filter(type => type === 'safety.appeal.decided').length, 1);
  assert.ok(appealEvents().includes('safety.restriction.lifted'));

  // Shortened outcome: proposal carries the new level, confirmation
  // executes it, the account stays restricted until the new expiry.
  const shortenAppealTarget = account();
  const shortenAppealRestriction = restrict(admin,
    shortenAppealTarget.acct, 'days_30', 'meeting_abuse').restriction;
  const shortenAppeal = appealRegister(admin2, shortenAppealTarget.acct,
    shortenAppealRestriction.restrictionId);
  const shortenedAppeal = appealDecide(admin2, shortenAppealTarget.acct,
    shortenAppeal.appeal.appealId, 'shortened', 'days_7');
  assert.equal(shortenedAppeal.result, 'proposed');
  assert.equal(shortenedAppeal.proposal.kind, 'shorten');
  assert.equal(shortenedAppeal.proposal.newLevel, 'days_7');
  assert.equal(sql(`select level from reel_private.account_restriction
    where id='${shortenAppealRestriction.restrictionId}'`), 'days_30');
  const appealShortenBody = {action: 'account.lift',
    operation: 'shorten', targetId: shortenAppealTarget.acct,
    restrictionId: shortenAppealRestriction.restrictionId,
    expectedRevision: 1, newLevel: 'days_7', idempotencyKey: id(),
    reasonCode: 'appeal_accepted', reasonDetail: null};
  code(runAs('ops_account', admin2, appealShortenBody), 'PT403');
  assert.equal(accountOp(admin3, appealShortenBody).result, 'applied');
  assert.equal(sql(`select level,
      expires_at = restricted_at + interval '7 days', state
    from reel_private.account_restriction
    where id='${shortenAppealRestriction.restrictionId}'`),
    'days_7|t|active');
  assert.equal(accountState(shortenAppealTarget.acct), 'restricted');

  // Independence covers the confirmer of an indefinite restriction
  // too, not only the proposer/restrictor.
  const indepTarget = account();
  const indepBody = {action: 'account.restrict', operation: 'restrict',
    targetId: indepTarget.acct, relatedReportId: null,
    level: 'indefinite', idempotencyKey: id(),
    reasonCode: 'safety_violation', reasonDetail: null};
  accountOp(admin, indepBody);
  const indepRestriction = accountOp(admin2,
    {...indepBody, idempotencyKey: id()}).restriction;
  const indepAppeal = appealRegister(admin3, indepTarget.acct,
    indepRestriction.restrictionId);
  for (const decider of [admin, admin2]) {
    code(runAs('ops_account', decider, {action: 'account.appeal',
      operation: 'appeal_decide', targetId: indepTarget.acct,
      appealId: indepAppeal.appeal.appealId, expectedRevision: 1,
      decision: 'upheld', newLevel: null, idempotencyKey: id(),
      reasonCode: 'appeal_reviewed', reasonDetail: null}), 'PT403');
  }
  assert.equal(appealDecide(admin3, indepTarget.acct,
    indepAppeal.appeal.appealId, 'upheld', null,
    'appeal_reviewed').result, 'applied');

  // The account-facing notice carries reason/period/method only:
  // no reporter, no related report, no internal detail.
  const noticeTarget = account();
  const noticeReport = makeReport(noticeTarget.acct, 'unsafe',
    'reporter words');
  const noticeRestriction = restrict(admin, noticeTarget.acct, 'days_7',
    'other', 'internal-secret-detail', noticeReport).restriction;
  const notice = JSON.parse(sql(asAccount(noticeTarget,
    'public.account_restriction_notice()'))).data;
  const events = JSON.parse(sql(asAccount(noticeTarget,
    'public.formation_inbox_list(50)'))).data.events;
  const item = events.find(event => event.eventType === 'safety.restriction.noticed');
  assert.equal(item.destinationId, noticeRestriction.restrictionId);
  assert.equal(item.destinationKind, 'restriction');
  assert.equal(sql(`select count(*) from reel_private.delivery_attempt
    where channel='notice' and id='${item.eventId}'`), '1');
  const noticeJson = JSON.stringify([notice, item]);
  assert.ok(!noticeJson.includes(reporter.acct));
  assert.ok(!noticeJson.includes(noticeReport));
  assert.ok(!noticeJson.includes('internal-secret-detail'));
  assert.ok(!noticeJson.includes('reporter'));
  assert.equal(notice.accountState, 'restricted');
  assert.equal(notice.restrictions[0].restrictionId,
    noticeRestriction.restrictionId);
  assert.equal(notice.restrictions[0].reasonCode, 'other');
  assert.equal(notice.restrictions[0].level, 'days_7');
  assert.ok(notice.restrictions[0].appealDeadlineAt);
  assert.deepEqual(Object.keys(notice.restrictions[0]).sort(),
    ['appealDeadlineAt', 'expiresAt', 'level', 'liftedAt', 'notifiedAt',
     'reasonCode', 'restrictedAt', 'restrictionId', 'state']);
  assert.ok(notice.appealMethod.includes('30일'));
  console.log('PASS W2 DB: 5 appeal deadline/exception, independence, two-person execution, notice privacy');

  // -----------------------------------------------------------------
  // Direct application/meeting fixtures for the finance and payment
  // groups. Times are SQL expressions so clock placement is exact.
  // -----------------------------------------------------------------
  function makeTeam(a, b) {
    const teamId = id(), batchId = id(), invitationId = id(),
      acceptanceId = id();
    const [low, high] = [a.acct, b.acct].sort();
    sql(`begin;
      insert into reel_private.invite_batch(id, inviter, kind)
        values ('${batchId}','${a.acct}','link');
      insert into reel_private.invitation_token(
          invitation_id, issuer, digest, expires_at)
        values ('${invitationId}','${a.acct}',
          extensions.digest(convert_to('${invitationId}','UTF8'),'sha256'),
          clock_timestamp() + interval '1 day');
      insert into reel_private.invitation(
          id, batch_id, inviter, kind, channel, state, expires_at)
        values ('${invitationId}','${batchId}','${a.acct}',
          'link','link_share','open',
          clock_timestamp() + interval '1 day');
      insert into reel_private.invite_acceptance(
          id, batch_id, invitation_id, inviter, accepter, state,
          wait_expires_at)
        values ('${acceptanceId}','${batchId}','${invitationId}',
          '${a.acct}','${b.acct}','waiting',
          clock_timestamp() + interval '7 days');
      update reel_private.invitation
        set state='accepted', acceptance_id='${acceptanceId}'
        where id='${invitationId}';
      insert into reel_private.team(
          id, inviter, accepter, account_low, account_high,
          source_batch_id, source_acceptance_id)
        values ('${teamId}','${a.acct}','${b.acct}','${low}','${high}',
          '${batchId}','${acceptanceId}');
      update reel_private.invite_acceptance
        set state='selected', selected_team_id='${teamId}'
        where id='${acceptanceId}';
      insert into reel_private.formation_active_team_pair(
          account_low, account_high, team_id)
        values ('${low}','${high}','${teamId}');
      commit`);
    return teamId;
  }
  function makePlan(teamId, author, starts, ends) {
    const planId = id(), versionId = id();
    sql(`insert into reel_private.plan(id, team_id, created_by)
        values ('${planId}','${teamId}','${author.acct}');
      insert into reel_private.plan_version(
          id, plan_id, team_id, version_no, author, activity_codes,
          starts_at, ends_at, region_code, anywhere, digest)
        values ('${versionId}','${planId}','${teamId}',1,'${author.acct}',
          array['coffee'], ${starts}, ${ends}, '마포구', false,
          decode(repeat('ab',32),'hex'));
      update reel_private.plan set current_version_id='${versionId}'
        where id='${planId}'`);
    return {planId, versionId};
  }
  // Four members, two teams, one application + reservation +
  // obligations. obligationStatuses aligns with members order.
  function makeApplication({status, starts, ends, acquired, deadline,
      reservationStatus, confirmedAt = null, obligationStatuses}) {
    const members = [account(), account(), account(), account()];
    const teamA = makeTeam(members[0], members[1]);
    const teamB = makeTeam(members[2], members[3]);
    const planA = makePlan(teamA, members[0], starts, ends);
    const planB = makePlan(teamB, members[2], starts, ends);
    const appId = id(), reservationId = id();
    sql(`insert into reel_private.application(
          id, applicant_team_id, applicant_plan_id,
          applicant_plan_version_id, target_team_id, target_plan_id,
          target_plan_version_id, applicant_account_id,
          meeting_starts_at, meeting_ends_at, meeting_region_code,
          meeting_activity_codes, terms_digest, status,
          consent_deadline, consent_complete_at)
        values ('${appId}','${teamA}','${planA.planId}',
          '${planA.versionId}','${teamB}','${planB.planId}',
          '${planB.versionId}','${members[0].acct}',
          ${starts}, ${ends}, '마포구', array['coffee'],
          repeat('a',64), '${status}',
          (${starts}) - interval '1 day',
          ${status === 'payment_pending' ? 'clock_timestamp()' : 'null'});
      insert into reel_private.application_reservation(
          id, application_id, consent_generation, status, starts_at,
          ends_at, acquired_at, payment_deadline, confirmed_at)
        values ('${reservationId}','${appId}',1,'${reservationStatus}',
          ${starts}, ${ends}, ${acquired}, ${deadline},
          ${confirmedAt || 'null'})`);
    const obligations = members.map((member, i) => {
      const obligationId = id();
      const obligationStatus = obligationStatuses[i];
      sql(`insert into reel_private.payment_obligation(
            id, application_id, application_reservation_id, account_id,
            status, payment_deadline, paid_at, refunded_at, held_reason)
          values ('${obligationId}','${appId}','${reservationId}',
            '${member.acct}','${obligationStatus}', ${deadline},
            ${obligationStatus === 'due' ? 'null' : acquired},
            ${obligationStatus === 'refunded'
              ? `(${acquired}) + interval '2 days'` : 'null'},
            ${obligationStatus === 'held'
              ? `'attendance_adjudication'` : 'null'})`);
      return obligationId;
    });
    return {members, teams: [teamA, teamB], appId, reservationId,
      obligations, confirmedAt};
  }
  // Completed meeting with a held settlement case; member 0 is the
  // participant under review, with an approved provider payment so
  // a refund can be created against it.
  function makeSettlement() {
    // One JS instant per fixture: equality checks (chat_closes_at =
    // ends_at, deadline <= acquired + 1h) must hold exactly.
    const hourMs = 3600 * 1000, dayMs = 24 * hourMs;
    const iso = ms => `'${new Date(ms).toISOString()}'::timestamptz`;
    const startsMs = Date.now() - 2 * dayMs;
    const acquiredMs = Date.now() - 3 * dayMs;
    const starts = iso(startsMs), ends = iso(startsMs + 2 * hourMs);
    const acquired = iso(acquiredMs);
    const fixture = makeApplication({
      status: 'completed', starts, ends, acquired,
      deadline: iso(acquiredMs + hourMs),
      reservationStatus: 'confirmed',
      confirmedAt: iso(acquiredMs + 30 * 60 * 1000),
      obligationStatuses: ['held', 'paid', 'paid', 'paid']});
    const meetingId = id(), caseId = id(), paymentId = id();
    sql(`insert into reel_private.meeting(
          id, application_id, application_reservation_id, status,
          starts_at, ends_at, confirmed_at, chat_opens_at, chat_closes_at)
        values ('${meetingId}','${fixture.appId}',
          '${fixture.reservationId}','completed', ${starts}, ${ends},
          ${fixture.confirmedAt},
          (${starts}) - interval '6 hours', ${ends});
      insert into reel_private.meeting_participant(
          meeting_id, account_id, team_id)
        values ('${meetingId}','${fixture.members[0].acct}','${fixture.teams[0]}'),
          ('${meetingId}','${fixture.members[1].acct}','${fixture.teams[0]}'),
          ('${meetingId}','${fixture.members[2].acct}','${fixture.teams[1]}'),
          ('${meetingId}','${fixture.members[3].acct}','${fixture.teams[1]}');
      insert into reel_private.provider_payment(
          id, obligation_id, provider, provider_payment_ref,
          amount_krw, currency, status, approved_at)
        values ('${paymentId}','${fixture.obligations[0]}','fake',
          'fake-pay-${paymentId}',10000,'KRW','approved', ${acquired});
      insert into reel_private.settlement_case(
          id, application_id, application_reservation_id, status,
          reason_code, dispute_deadline_at, review_deadline_at)
        values ('${caseId}','${fixture.appId}',
          '${fixture.reservationId}','held_external_review',
          'attendance_adjudication',
          clock_timestamp() - interval '1 day',
          clock_timestamp() + interval '5 days')`);
    return {...fixture, meetingId, caseId, paymentId,
      target: fixture.members[0]};
  }
  const caseRevision = caseId => Number(sql(
    `select revision from reel_private.settlement_case where id='${caseId}'`));
  const redetermineBody = (fixture, verdict, grounds,
      expectedRevision = caseRevision(fixture.caseId)) => ({
    action: 'settlement.review', operation: 'redetermine',
    targetId: fixture.caseId, expectedRevision, idempotencyKey: id(),
    participantId: sql(`select reel_private.case_participant(
      '${fixture.caseId}','${fixture.target.acct}')`),
    verdict, grounds, reasonCode: 'redetermination_' + grounds});
  const initialVerdict = (fixture, verdict) => JSON.parse(sql(
    `select reel_private.meeting_settlement_review(
      '${fixture.appId}','${fixture.target.acct}','${verdict}')`)).data;

  // -----------------------------------------------------------------
  // 6. Fault re-determination (Q25): at most once after the initial
  // operator verdict, new evidence or clear error only, two-person
  // confirmation, completed money movement never directly changed.
  // -----------------------------------------------------------------
  const fin = makeSettlement();
  assert.equal(initialVerdict(fin, 'absent_fault').settlementStatus,
    'held_external_review');
  assert.equal(sql(`select status, fault_account_id='${fin.target.acct}',
      victim_distribution
    from reel_private.settlement_case where id='${fin.caseId}'`),
    'held_external_review|t|equal_split_victim_team');
  // Invalid requests are refused before any proposal exists.
  code(runAs('ops_finance', settler,
    redetermineBody(fin, 'absent_fault', 'new_evidence')), 'PT409');
  code(runAs('ops_finance', settler,
    redetermineBody(fin, 'absent_excused', 'sympathy')), 'PT422');
  code(runAs('ops_finance', settler,
    {...redetermineBody(fin, 'absent_excused', 'new_evidence'),
     reasonCode: 'redetermination_clear_error'}), 'PT422');
  const missingGrounds = redetermineBody(fin, 'absent_excused',
    'new_evidence');
  delete missingGrounds.grounds;
  code(runAs('ops_finance', settler, missingGrounds), 'PT422');
  code(runAs('ops_finance', settler,
    redetermineBody(fin, 'guilty', 'new_evidence')), 'PT422');
  assert.equal(sql(`select count(*) from reel_private.fault_proposal
    where case_id='${fin.caseId}'`), '0');
  // Propose, self-confirm refused, mismatched terms refused, exact
  // confirmation by a second reviewer applies.
  const redeterminePropose = redetermineBody(fin, 'absent_excused',
    'new_evidence');
  const redetermineProposed = finance(settler, redeterminePropose);
  assert.equal(redetermineProposed.result, 'proposed');
  const confirmAt = (verdict, grounds) => redetermineBody(fin, verdict,
    grounds, redetermineProposed.revision);
  code(runAs('ops_finance', settler,
    confirmAt('absent_excused', 'new_evidence')), 'PT403');
  code(runAs('ops_finance', settler2,
    confirmAt('attended', 'new_evidence')), 'PT409');
  code(runAs('ops_finance', settler2,
    confirmAt('absent_excused', 'clear_error')), 'PT409');
  const redetermineConfirm = confirmAt('absent_excused', 'new_evidence');
  const redetermineApplied = finance(settler2, redetermineConfirm);
  assert.equal(redetermineApplied.result, 'applied');
  assert.deepEqual(finance(settler, redeterminePropose),
    {result: 'proposed', revision: redetermineProposed.revision});
  assert.deepEqual(finance(settler2, redetermineConfirm),
    redetermineApplied);
  // The exemption creates the refund through the existing path and
  // closes the case with fault/victim cleared.
  assert.equal(sql(`select status from reel_private.payment_obligation
    where id='${fin.obligations[0]}'`), 'refund_pending');
  assert.equal(sql(`select count(*) from reel_private.payment_refund
    where obligation_id='${fin.obligations[0]}'
      and reason_code='attendance_refund' and status='requested'`), '1');
  assert.equal(sql(`select status, fault_account_id is null,
      victim_distribution is null, victim_team_id is null
    from reel_private.settlement_case where id='${fin.caseId}'`),
    'closed|t|t|t');
  assert.equal(sql(`select count(*) from reel_private.attendance_adjudication
      where meeting_id='${fin.meetingId}'
        and account_id='${fin.target.acct}'
        and basis='operator_review'`), '2');
  assert.equal(sql(`select status from reel_private.attendance_adjudication
      where meeting_id='${fin.meetingId}'
        and account_id='${fin.target.acct}'
      order by version desc limit 1`), 'absent_excused');
  // A second re-determination is refused in every direction, and
  // adjudication/settlement lines are append-only at the DB level.
  code(runAs('ops_finance', settler,
    redetermineBody(fin, 'absent_fault', 'clear_error')), 'PT409');
  code(`insert into reel_private.attendance_adjudication(
      meeting_id, account_id, version, status, basis, provisional)
    values ('${fin.meetingId}','${fin.target.acct}',3,'absent_fault',
      'operator_review',false)`, 'PT409');
  code(`update reel_private.attendance_adjudication
    set status='attended' where meeting_id='${fin.meetingId}'`, 'PT403');
  code(`delete from reel_private.settlement_line
    where settlement_case_id='${fin.caseId}'`, 'PT403');

  // Completed refund, then fault on re-determination: the money
  // does not move back; a clawback review case opens instead.
  const claw = makeSettlement();
  initialVerdict(claw, 'absent_excused');
  assert.equal(sql(`select status from reel_private.settlement_case
    where id='${claw.caseId}'`), 'closed');
  sql(`update reel_private.payment_refund
        set status='succeeded',
            provider_refund_ref='fake-refund-${claw.paymentId}'
        where obligation_id='${claw.obligations[0]}';
      update reel_private.provider_payment set status='refunded'
        where id='${claw.paymentId}';
      update reel_private.payment_obligation
        set status='refunded', refunded_at=clock_timestamp()
        where id='${claw.obligations[0]}'`);
  const clawProposed = finance(settler,
    redetermineBody(claw, 'absent_fault', 'clear_error'));
  assert.equal(clawProposed.result, 'proposed');
  assert.equal(finance(settler2, redetermineBody(claw, 'absent_fault',
    'clear_error', clawProposed.revision)).result, 'applied');
  assert.equal(sql(`select status, refunded_at is not null
    from reel_private.payment_obligation
    where id='${claw.obligations[0]}'`), 'refunded|t');
  assert.equal(sql(`select count(*) from reel_private.payment_refund
    where obligation_id='${claw.obligations[0]}'
      and status='succeeded'`), '1');
  assert.equal(sql(`select count(*) from reel_private.payment_refund
    where obligation_id='${claw.obligations[0]}'`), '1');
  assert.equal(sql(`select status from reel_private.provider_payment
    where id='${claw.paymentId}'`), 'refunded');
  assert.equal(sql(`select count(*) from reel_private.reconciliation_case
    where kind='redetermination_clawback'
      and obligation_id='${claw.obligations[0]}' and status='open'`), '1');
  assert.equal(sql(`select status, fault_account_id='${claw.target.acct}'
    from reel_private.settlement_case where id='${claw.caseId}'`),
    'held_external_review|t');
  assert.equal(sql(`select count(*) from reel_private.settlement_line
    where settlement_case_id='${claw.caseId}'
      and kind='forfeit_record'`), '1');

  // Concurrent confirmation of a re-determination applies once.
  const raceFin = makeSettlement();
  initialVerdict(raceFin, 'absent_fault');
  const raceFinProposed = finance(settler,
    redetermineBody(raceFin, 'attended', 'new_evidence'));
  const finRace = await Promise.all([settler2, settler3].map(user =>
    concurrent(runAs('ops_finance', user, redetermineBody(raceFin,
      'attended', 'new_evidence', raceFinProposed.revision)))));
  assert.equal(finRace.filter(v => v.includes('"result": "applied"')).length, 1);
  assert.equal(finRace.filter(v => v.includes('SQLSTATE=PT409')).length, 1);
  assert.equal(sql(`select count(*) from reel_private.attendance_adjudication
    where meeting_id='${raceFin.meetingId}'
      and account_id='${raceFin.target.acct}'
      and basis='operator_review'`), '2');
  console.log('PASS W2 DB: 6 re-determination once, two-person, refund created, clawback case, append-only');

  // -----------------------------------------------------------------
  // 7. Payment failure normalization (Q26/OD-A11): raw provider
  // codes never surface, the six approved codes are preserved with
  // fixed guidance, and the unknown outcome stays a separate state
  // that blocks new intents.
  // -----------------------------------------------------------------
  const payHourMs = 3600 * 1000, payDayMs = 24 * payHourMs;
  const payIso = ms => `'${new Date(ms).toISOString()}'::timestamptz`;
  const payNowMs = Date.now();
  const payStartsMs = payNowMs + 3 * payDayMs;
  const pay = makeApplication({
    status: 'payment_pending',
    starts: payIso(payStartsMs), ends: payIso(payStartsMs + 2 * payHourMs),
    acquired: payIso(payNowMs),
    deadline: payIso(payNowMs + payHourMs),
    reservationStatus: 'tentative',
    obligationStatuses: ['due', 'due', 'due', 'due']});
  const payer = pay.members[0];
  let eventSeq = 0;
  const ingest = (eventType, payload) => JSON.parse(sql(
    `select public.payment_provider_event_ingest('fake',
      'w2-evt-${++eventSeq}-${id()}', '${eventType}',
      '${JSON.stringify(payload)}'::jsonb)`)).data;
  const intentCreate = () => JSON.parse(sql(asAccount(payer,
    `public.payment_intent_create('${pay.appId}','${id()}')`))).data;
  const paymentDto = () => JSON.parse(sql(
    `select reel_private.payment_dto(a, '${payer.acct}')
       from reel_private.application a where a.id='${pay.appId}'`));
  const guidance = {
    provider_declined: '결제 수단을 확인해 주세요.',
    insufficient_funds: '결제 수단의 잔액을 확인해 주세요.',
    payment_expired: '결제 가능 시간이 지났어요.',
    authentication_failed: '결제 인증을 다시 확인해 주세요.',
    provider_unavailable: '잠시 후 결제 상태를 다시 확인해 주세요.',
    unknown_failure: '결제를 완료하지 못했어요.',
  };
  // A raw provider code is normalized to unknown_failure end to end.
  const rawIntent = intentCreate();
  assert.equal(ingest('payment.failed',
    {intentId: rawIntent.intentId, failureCode: 'card_declined'}).resultCode,
    'intent_failed');
  assert.equal(sql(`select status, failure_code
    from reel_private.payment_intent where id='${rawIntent.intentId}'`),
    'failed|unknown_failure');
  let dto = paymentDto();
  assert.equal(dto.myIntent.status, 'failed');
  assert.equal(dto.myIntent.failureCode, 'unknown_failure');
  assert.equal(dto.myIntent.failureGuidance, guidance.unknown_failure);
  assert.ok(!JSON.stringify(dto).includes('card_declined'));
  // Each approved code is preserved with its fixed guidance.
  for (const [failureCode, text] of Object.entries(guidance)) {
    const intent = intentCreate();
    ingest('payment.failed', {intentId: intent.intentId, failureCode});
    assert.equal(sql(`select failure_code from reel_private.payment_intent
      where id='${intent.intentId}'`), failureCode);
    dto = paymentDto();
    assert.equal(dto.myIntent.failureCode, failureCode);
    assert.equal(dto.myIntent.failureGuidance, text);
  }
  // A confirmed failure without a code keeps the ingest default.
  const uncodedIntent = intentCreate();
  ingest('payment.failed', {intentId: uncodedIntent.intentId});
  assert.equal(paymentDto().myIntent.failureCode, 'provider_declined');
  // Unknown outcome: no failure code or guidance, and no new intent
  // may be created until the outcome resolves.
  const unknownIntent = intentCreate();
  assert.equal(ingest('payment.unknown',
    {intentId: unknownIntent.intentId}).resultCode, 'intent_unknown');
  dto = paymentDto();
  assert.equal(dto.myIntent.status, 'unknown');
  assert.equal(dto.myIntent.failureCode, null);
  assert.equal(dto.myIntent.failureGuidance, null);
  code(asAccount(payer,
    `public.payment_intent_create('${pay.appId}','${id()}')`), 'PT409');
  assert.equal(sql(`select count(*) from reel_private.payment_intent
    where obligation_id='${pay.obligations[0]}'
      and status in ('created','processing','unknown')`), '1');

  // The paid-reunion DTO shares the contract, and direct writes
  // normalize on insert and update alike.
  const proposalId = id(), reunionReservationId = id(),
    reunionObligationId = id(), reunionIntentId = id();
  // The meeting insert already materialized its Group.
  const groupId = sql(`select id from reel_private.meeting_group
    where origin_meeting_id='${fin.meetingId}'`);
  assert.ok(groupId);
  // One JS instant for the whole fixture (payNowMs above):
  // payment_deadline = acquired_at + 1h is an exact CHECK boundary
  // (application_reservation_check2), and separate clock_timestamp()
  // calls can exceed it by microseconds and flake the insert.
  sql(`update reel_private.meeting_group set status='retained'
        where id='${groupId}';
    insert into reel_private.reunion_proposal(
        id, group_id, proposer_id, starts_at, ends_at, region_code,
        activity_codes, status, consent_deadline, terms_digest)
      values ('${proposalId}','${groupId}','${payer.acct}',
        ${payIso(payStartsMs)}, ${payIso(payStartsMs + 2 * payHourMs)},
        '마포구', array['coffee'], 'payment_pending',
        ${payIso(payNowMs + payDayMs)}, repeat('b',64));
    insert into reel_private.application_reservation(
        id, reunion_proposal_id, status, starts_at, ends_at,
        acquired_at, payment_deadline)
      values ('${reunionReservationId}','${proposalId}','tentative',
        ${payIso(payStartsMs)}, ${payIso(payStartsMs + 2 * payHourMs)},
        ${payIso(payNowMs)}, ${payIso(payNowMs + payHourMs)});
    update reel_private.reunion_proposal
      set reservation_id='${reunionReservationId}' where id='${proposalId}';
    insert into reel_private.payment_obligation(
        id, reunion_proposal_id, application_reservation_id,
        account_id, status, payment_deadline)
      values ('${reunionObligationId}','${proposalId}',
        '${reunionReservationId}','${payer.acct}','due',
        ${payIso(payNowMs + payHourMs)});
    insert into reel_private.payment_intent(
        id, obligation_id, account_id, provider, idempotency_key,
        status, failure_code, expires_at)
      values ('${reunionIntentId}','${reunionObligationId}',
        '${payer.acct}','fake','${id()}','failed','insufficient_funds',
        ${payIso(payNowMs + payHourMs)})`);
  const reunionDto = () => JSON.parse(sql(
    `select reel_private.reunion_payment_dto(p, '${payer.acct}')
       from reel_private.reunion_proposal p where p.id='${proposalId}'`));
  assert.equal(reunionDto().myIntent.failureCode, 'insufficient_funds');
  assert.equal(reunionDto().myIntent.failureGuidance,
    guidance.insufficient_funds);
  // A raw code written directly is normalized by the trigger...
  sql(`update reel_private.payment_intent
    set failure_code='do_not_honor' where id='${reunionIntentId}'`);
  assert.equal(sql(`select failure_code from reel_private.payment_intent
    where id='${reunionIntentId}'`), 'unknown_failure');
  assert.equal(reunionDto().myIntent.failureGuidance,
    guidance.unknown_failure);
  // ...and the unknown state projects no code even if one is stored.
  sql(`update reel_private.payment_intent
    set status='unknown' where id='${reunionIntentId}'`);
  assert.equal(reunionDto().myIntent.status, 'unknown');
  assert.equal(reunionDto().myIntent.failureCode, null);
  assert.equal(reunionDto().myIntent.failureGuidance, null);
  console.log('PASS W2 DB: 7 payment failure normalization, guidance, unknown blocks new intent');
} finally {
  sql(`delete from reel_private.operator_permission
    where (role_name, action) in (
      ('safety_reviewer','report.view'), ('safety_reviewer','report.review'),
      ('account_admin','account.restrict'), ('account_admin','account.lift'),
      ('account_admin','account.appeal'),
      ('settlement_reviewer','settlement.view'),
      ('settlement_reviewer','settlement.review'))`);
}
console.log('PASS W2 DB: operating policy contract');
