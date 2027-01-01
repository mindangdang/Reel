// S4-B3 report review + account restriction DB contract, adapted to
// the P7 W2 operating policy (.048): sanction levels/reasons,
// two-person indefinite restriction and manual lift.
// Disposable Foundation DB only; synthetic operators/accounts, each call
// on a new connection including both sides of the races. Permissions are
// synthetic test rows, removed in finally; production stays unseeded.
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
// P7 W2 two-person contract: indefinite restriction and manual lift
// propose first; a different account_admin confirms the exact terms.
const restrictIndefinite = (proposer, confirmer, body) => {
  const proposed = accountOp(proposer, body);
  assert.equal(proposed.result, 'proposed');
  return accountOp(confirmer, {...body, idempotencyKey: id()});
};
const liftTwoPerson = (proposer, confirmer, body) => {
  const proposed = accountOp(proposer, body);
  assert.equal(proposed.result, 'proposed');
  return accountOp(confirmer, {...body, idempotencyKey: id()});
};

// ACL: new tables/functions stay off every API role except the
// service-role RPC surface, and no permission is seeded by migration.
for (const role of ['anon', 'authenticated', 'service_role']) {
  assert.equal(sql(`select not exists (
      select from pg_class c join pg_namespace n on n.oid=c.relnamespace
      where n.nspname='reel_private'
        and c.relname in ('safety_report_assignment','account_restriction',
          'account_action_proposal','account_restriction_appeal')
        and (not c.relrowsecurity
          or has_table_privilege('${role}', c.oid,
               'select,insert,update,delete,truncate')))
    and not exists (
      select from pg_proc p join pg_namespace n on n.oid=p.pronamespace
      where n.nspname='reel_private'
        and p.proname in ('safety_report_summary','safety_report_detail',
          'safety_report_queue','account_restriction_summary',
          'operator_own_account','operator_reviewed_account',
          'operator_enforced_account',
          'safety_report_notice_project','reject_assignment_change')
        and has_function_privilege('${role}', p.oid, 'execute'))`), 't');
  for (const fn of ['public.ops_safety(uuid,jsonb)',
                    'public.ops_account(uuid,jsonb)',
                    'public.account_restriction_expire_due(integer)']) {
    assert.equal(sql(
      `select has_function_privilege('${role}', '${fn}', 'execute')`),
      role === 'service_role' ? 't' : 'f');
  }
}
assert.equal(sql(`select count(*) from reel_private.operator_permission
  where action in ('report.view','report.review',
                   'account.restrict','account.lift','account.appeal')`), '0');
console.log('PASS S4-B3 DB: ACL and unseeded permissions');

const manager = operator(true);
const reviewer = operator();
const reviewer2 = operator();
const admin = operator();
const admin2 = operator();
const reporter = account();
const target = account();
const bystander = account();

function grant(user, role, revision = 0) {
  return call('ops_operator_change', manager, {
    action: 'registry.grant', role, expectedRevision: revision,
    targetId: user.actor, idempotencyKey: id(),
    reasonCode: 'access_granted'});
}

sql(`insert into reel_private.operator_permission values
  ('safety_reviewer','report.view'), ('safety_reviewer','report.review'),
  ('account_admin','account.restrict'), ('account_admin','account.lift')`);
try {
  grant(reviewer, 'safety_reviewer');
  grant(reviewer2, 'safety_reviewer');
  grant(admin, 'account_admin');
  grant(admin2, 'account_admin');

  const report = id();
  sql(`insert into reel_private.safety_report(
      id, reporter, target, reason_code, statement)
    values ('${report}','${reporter.acct}','${target.acct}',
      'rude','synthetic statement')`);
  const report2 = id();
  sql(`insert into reel_private.safety_report(
      id, reporter, target, reason_code, statement)
    values ('${report2}','${reporter.acct}','${bystander.acct}',
      'spam','second synthetic statement')`);

  // Role isolation: account_admin cannot review, reviewer cannot restrict.
  assert.throws(() => issue(
    {action: 'report.view', operation: 'list', state: null, afterId: null},
    admin), /SQLSTATE=PT403/);
  assert.throws(() => issue(
    {action: 'account.restrict', operation: 'restrict',
     targetId: target.acct, relatedReportId: null, level: 'indefinite',
     idempotencyKey: id(), reasonCode: 'service_abuse',
     reasonDetail: null}, reviewer),
    /SQLSTATE=PT403/);

  // Masked list: no statement, no party IDs; pagination cursor works.
  // Page through the queue: earlier suites may leave older reports.
  const collected = [];
  let afterId = null;
  for (let pageNo = 0; pageNo < 40; pageNo++) {
    const list = safety(reviewer,
      {action: 'report.view', operation: 'list', state: null, afterId});
    collected.push(...list.items);
    if (collected.filter(item =>
        [report, report2].includes(item.targetId)).length === 2) break;
    afterId = list.nextAfterId;
    assert.ok(afterId, 'queue ended before synthetic reports appeared');
  }
  const mine = collected.filter(item =>
    [report, report2].includes(item.targetId));
  assert.equal(mine.length, 2);
  for (const item of mine) {
    assert.equal(item.state, 'submitted');
    assert.equal(item.revision, 1);
    assert.deepEqual(item.actions, ['assign', 'triage']);
    assert.ok(!('statement' in item) && !('reporterId' in item) &&
              !('targetAccountId' in item));
  }
  const page = safety(reviewer, {action: 'report.view', operation: 'list',
    state: 'submitted', afterId: mine[0].targetId});
  assert.ok(page.items.some(item => item.targetId === mine[1].targetId));
  assert.ok(!page.items.some(item => item.targetId === mine[0].targetId));

  // Detail is audited per read; the same key cannot be reused.
  const detailBody = {action: 'report.view', operation: 'detail',
    targetId: report, expectedRevision: 1, idempotencyKey: id(),
    reasonCode: 'report_viewed'};
  const detail = safety(reviewer, detailBody);
  assert.equal(detail.statement, 'synthetic statement');
  assert.equal(detail.reporterId, reporter.acct);
  assert.equal(detail.targetAccountId, target.acct);
  code(runAs('ops_safety', reviewer, detailBody), 'PT409');
  assert.equal(sql(`select count(*) from reel_private.audit_log
    where action='report.view' and target_id='${report}'
      and result='viewed'`), '1');

  // Assign -> reassign -> decide, with history and CAS.
  const assignBody = {action: 'report.review', operation: 'assign',
    targetId: report, expectedRevision: 1, idempotencyKey: id(),
    assigneeId: reviewer.actor, reasonCode: 'report_assignment'};
  assert.deepEqual(safety(reviewer, assignBody),
    {result: 'applied', revision: 2});
  assert.deepEqual(safety(reviewer, assignBody),
    {result: 'applied', revision: 2}); // replay, no second transition
  code(runAs('ops_safety', reviewer,
    {...assignBody, assigneeId: reviewer2.actor}), 'PT409');
  // Only the assignee decides.
  code(runAs('ops_safety', reviewer2,
    {action: 'report.review', operation: 'decide', targetId: report,
     expectedRevision: 2, idempotencyKey: id(), decision: 'resolved',
     reasonCode: 'evidence_confirmed'}), 'PT403');
  assert.deepEqual(safety(reviewer,
    {action: 'report.review', operation: 'assign', targetId: report,
     expectedRevision: 2, idempotencyKey: id(),
     assigneeId: reviewer2.actor, reasonCode: 'report_assignment'}),
    {result: 'applied', revision: 3});
  assert.equal(sql(`select count(*) from reel_private.safety_report_assignment
    where report_id='${report}'`), '2');
  code(`update reel_private.safety_report_assignment
    set to_operator_id='${reviewer.actor}' where report_id='${report}'`,
    'PT403');
  const decideBody = {action: 'report.review', operation: 'decide',
    targetId: report, expectedRevision: 3, idempotencyKey: id(),
    decision: 'resolved', reasonCode: 'evidence_confirmed'};
  assert.deepEqual(safety(reviewer2, decideBody),
    {result: 'applied', revision: 4});
  assert.deepEqual(safety(reviewer2, decideBody),
    {result: 'applied', revision: 4});
  assert.equal(sql(`select state, evidence_state,
      decided_by_operator_id='${reviewer2.actor}',
      decision_reason_code, decided_at is not null
    from reel_private.safety_report where id='${report}'`),
    'resolved|released|t|evidence_confirmed|t');
  // Closed cases never reopen.
  code(runAs('ops_safety', reviewer2,
    {action: 'report.review', operation: 'assign', targetId: report,
     expectedRevision: 4, idempotencyKey: id(),
     assigneeId: reviewer.actor, reasonCode: 'report_assignment'}),
    'PT409');
  // Reporter notice: result only, exactly once despite replay.
  assert.equal(sql(`select count(*) from reel_private.outbox
    where event_type='safety.report.decided' and aggregate_id='${report}'
      and recipient='${reporter.acct}'`), '1');
  assert.equal(sql(`select count(*) from reel_private.local_inbox
    where destination_kind='report' and destination_id='${report}'
      and recipient='${reporter.acct}' and revoked_at is null`), '1');
  assert.equal(sql(`select reel_private.sprint1_inbox_relation(
      '${reporter.acct}','report','${report}',
      (select id from reel_private.outbox
        where event_type='safety.report.decided'
          and aggregate_id='${report}'))`), 't');
  assert.equal(sql(`select reel_private.sprint1_inbox_relation(
      '${target.acct}','report','${report}',
      (select id from reel_private.outbox
        where event_type='safety.report.decided'
          and aggregate_id='${report}'))`), 'f');
  // The reporter inbox lists the result event and nothing about the
  // target or any restriction.
  const reporterClaims = {sub: reporter.user, session_id: reporter.session,
    role: 'authenticated', aal: 'aal1',
    exp: Math.floor(Date.now() / 1000) + 120};
  const inbox = JSON.parse(sql(`begin; set local role authenticated;
    set local request.jwt.claims = '${JSON.stringify(reporterClaims)}';
    select public.formation_inbox_list(100); commit`));
  const notice = inbox.data.events.filter(e => e.destinationId === report);
  assert.equal(notice.length, 1);
  assert.equal(notice[0].eventType, 'safety.report.decided');
  assert.equal(notice[0].destinationKind, 'report');
  console.log('PASS S4-B3 DB: masked queue, audited detail, assign/reassign/decide, reporter result notice');

  // OD-S4-04: the decider/assignee cannot enforce for the same case,
  // even after a role change; a separate account_admin can.
  const restrictBody = {action: 'account.restrict', operation: 'restrict',
    targetId: target.acct, relatedReportId: report, level: 'indefinite',
    idempotencyKey: id(), reasonCode: 'service_abuse', reasonDetail: null};
  const restricted = restrictIndefinite(admin, admin2, restrictBody);
  assert.equal(restricted.result, 'applied');
  assert.equal(restricted.restriction.state, 'active');
  assert.equal(restricted.restriction.expiresAt, null); // indefinite
  const restrictionId = restricted.restriction.restrictionId;
  assert.deepEqual(accountOp(admin, restrictBody),
    {result: 'proposed', revision: 0}); // proposer replay receipt
  assert.equal(sql(`select account_state from reel_private.user_account
    where id='${target.acct}'`), 'restricted');
  // Existing restricted capability contract: matching/formation off,
  // safety surfaces still available.
  const capability = JSON.parse(sql(
    `select reel_private.account_capability('${target.acct}')`));
  assert.equal(capability.accountState, 'restricted');
  assert.equal(capability.formationAllowed, false);
  assert.equal(capability.matchingEligible, false);
  assert.equal(capability.profileAllowed, false);
  // OD-S4-06: existing-appointment and inbox access stay allowed.
  assert.equal(capability.existingAppointmentAllowed, true);
  assert.equal(capability.inboxAllowed, true);
  const claims = {sub: target.user, session_id: target.session,
    role: 'authenticated', aal: 'aal1',
    exp: Math.floor(Date.now() / 1000) + 120};
  const safetyList = JSON.parse(sql(`begin; set local role authenticated;
    set local request.jwt.claims = '${JSON.stringify(claims)}';
    select public.safety_blocks_reports(); commit`));
  assert.ok(safetyList.data);
  // No stacking, no restriction of a non-normal account.
  code(runAs('ops_account', admin2,
    {...restrictBody, idempotencyKey: id()}), 'PT409');
  // Status is audited and exposes the active restriction for lift CAS.
  const status = accountOp(admin2,
    {action: 'account.lift', operation: 'status', targetId: target.acct,
     idempotencyKey: id(), reasonCode: 'account_viewed'});
  assert.equal(status.accountState, 'restricted');
  assert.equal(status.restriction.restrictionId, restrictionId);
  // Lift restores normal; replay returns the receipt; second lift fails.
  const liftBody = {action: 'account.lift', operation: 'lift',
    targetId: target.acct, restrictionId, expectedRevision: 1,
    idempotencyKey: id(), reasonCode: 'appeal_accepted',
    reasonDetail: null};
  const lifted = liftTwoPerson(admin2, admin, liftBody);
  assert.equal(lifted.restriction.state, 'lifted');
  assert.equal(lifted.restriction.liftKind, 'operator');
  assert.deepEqual(accountOp(admin2, liftBody),
    {result: 'proposed', revision: 1}); // proposer replay receipt
  code(runAs('ops_account', admin2,
    {...liftBody, idempotencyKey: id(), expectedRevision: 2}), 'PT409');
  assert.equal(sql(`select account_state from reel_private.user_account
    where id='${target.acct}'`), 'normal');
  console.log('PASS S4-B3 DB: indefinite restriction, capability contract, status, operator lift');

  // Fixed-term restriction + expiry auto-release (B4 machine contract).
  const timed = accountOp(admin, {action: 'account.restrict',
    operation: 'restrict', targetId: bystander.acct,
    relatedReportId: null, level: 'hours_24',
    idempotencyKey: id(), reasonCode: 'spam_abuse', reasonDetail: null});
  assert.ok(timed.restriction.expiresAt);
  assert.equal(JSON.parse(sql(
    `select public.account_restriction_expire_due(10)`)).data.expired, 0);
  sql(`update reel_private.account_restriction x
    set restricted_at = t.at, notified_at = t.at,
        expires_at = t.at + interval '24 hours'
    from (select clock_timestamp() - interval '24 hours 1 second'
            as at) t
    where x.id='${timed.restriction.restrictionId}'`);
  const races = await Promise.all([
    concurrent(`begin; set local role service_role;
      select public.account_restriction_expire_due(10); commit`),
    concurrent(`begin; set local role service_role;
      select public.account_restriction_expire_due(10); commit`),
  ]);
  const expiredTotal = races.reduce((sum, value) =>
    sum + JSON.parse(value).data.expired, 0);
  assert.equal(expiredTotal, 1); // exactly once under concurrency
  assert.equal(JSON.parse(sql(
    `select public.account_restriction_expire_due(10)`)).data.expired, 0);
  assert.equal(sql(`select state, lift_kind, lifted_by_operator_id is null
    from reel_private.account_restriction
    where id='${timed.restriction.restrictionId}'`), 'lifted|expiry|t');
  assert.equal(sql(`select account_state from reel_private.user_account
    where id='${bystander.acct}'`), 'normal');
  assert.equal(sql(`select count(*) from reel_private.audit_log
    where action='account.lift' and reason_code='restriction_expired'
      and target_id='${bystander.acct}' and operator_id is null`), '1');
  code(`select public.account_restriction_expire_due(0)`, 'PT422');
  console.log('PASS S4-B3 DB: fixed-term expiry exactly once with machine audit');

  // Concurrent assign race: one winner, one STATE_CONFLICT.
  const raceAssign = [reviewer, reviewer2].map(user => ({
    action: 'report.review', operation: 'assign', targetId: report2,
    expectedRevision: 1, idempotencyKey: id(), assigneeId: user.actor,
    reasonCode: 'report_assignment'}));
  const assignResults = await Promise.all(raceAssign.map((body, i) =>
    concurrent(runAs('ops_safety', [reviewer, reviewer2][i], body))));
  assert.equal(assignResults.filter(v => v.includes('SQLSTATE=PT409')).length, 1);
  assert.equal(assignResults.filter(v => v.includes('"revision": 2')).length, 1);
  assert.equal(sql(`select count(*) from reel_private.safety_report_assignment
    where report_id='${report2}'`), '1');

  // Audit atomicity: failing the audit insert rolls the transition back.
  const winner = sql(`select assignee_operator_id
    from reel_private.safety_report where id='${report2}'`);
  const winnerUser = winner === reviewer.actor ? reviewer : reviewer2;
  sql(`create function reel_private.test_audit_failure() returns trigger
      language plpgsql as $$begin
        raise sqlstate 'P0001' using message='TEST_FAILURE'; end$$;
    create trigger test_audit_failure before insert on reel_private.audit_log
      for each row execute function reel_private.test_audit_failure()`);
  try {
    code(runAs('ops_safety', winnerUser,
      {action: 'report.review', operation: 'decide', targetId: report2,
       expectedRevision: 2, idempotencyKey: id(), decision: 'rejected',
       reasonCode: 'insufficient_evidence'}), 'P0001');
  } finally {
    sql(`drop trigger test_audit_failure on reel_private.audit_log;
      drop function reel_private.test_audit_failure()`);
  }
  assert.equal(sql(`select state, revision from reel_private.safety_report
    where id='${report2}'`), 'under_review|2');
  assert.equal(sql(`select count(*) from reel_private.outbox
    where event_type='safety.report.decided' and aggregate_id='${report2}'`),
    '0');
  console.log('PASS S4-B3 DB: concurrent assign CAS and audit atomicity');

  // Separation across role change: reviewer2 decided `report`; after
  // moving to account_admin they still cannot restrict for that case.
  call('ops_operator_change', manager, {action: 'registry.revoke',
    role: 'safety_reviewer', expectedRevision: 1,
    targetId: reviewer2.actor, idempotencyKey: id(),
    reasonCode: 'access_revoked'});
  grant(reviewer2, 'account_admin', 2);
  // Re-restrict the target first via an unrelated admin so the account
  // is normal again only after lift; then the decider attempt must be
  // FORBIDDEN (separation), not merely STATE_CONFLICT.
  code(runAs('ops_account', reviewer2,
    {action: 'account.restrict', operation: 'restrict',
     targetId: target.acct, relatedReportId: report, level: 'indefinite',
     idempotencyKey: id(), reasonCode: 'service_abuse',
     reasonDetail: null}), 'PT403');
  console.log('PASS S4-B3 DB: OD-S4-04 separation survives role change');
  // Former assignee and unlinked restriction stay separated (OD-S4-04
  // at account level), and a restrictor cannot take the review.
  const revA = operator(); const revB = operator(); const admB = operator();
  grant(revA, 'safety_reviewer'); grant(revB, 'safety_reviewer');
  grant(admB, 'account_admin');
  const target2 = account();
  const report3 = id();
  sql(`insert into reel_private.safety_report(id,reporter,target,reason_code,statement)
    values ('${report3}','${reporter.acct}','${target2.acct}','rude','third')`);
  safety(revA, {action: 'report.review', operation: 'assign',
    targetId: report3, expectedRevision: 1, idempotencyKey: id(),
    assigneeId: revA.actor, reasonCode: 'report_assignment'});
  safety(revA, {action: 'report.review', operation: 'assign',
    targetId: report3, expectedRevision: 2, idempotencyKey: id(),
    assigneeId: revB.actor, reasonCode: 'report_assignment'});
  safety(revB, {action: 'report.review', operation: 'decide',
    targetId: report3, expectedRevision: 3, idempotencyKey: id(),
    decision: 'resolved', reasonCode: 'evidence_confirmed'});
  call('ops_operator_change', manager, {action: 'registry.revoke',
    role: 'safety_reviewer', expectedRevision: 1, targetId: revA.actor,
    idempotencyKey: id(), reasonCode: 'access_revoked'});
  grant(revA, 'account_admin', 2);
  for (const relatedReportId of [report3, null]) {
    code(runAs('ops_account', revA, {action: 'account.restrict',
      operation: 'restrict', targetId: target2.acct, relatedReportId,
      level: 'indefinite', idempotencyKey: id(), reasonCode: 'service_abuse', reasonDetail: null}),
      'PT403');
  }
  const target3 = account();
  restrictIndefinite(admB, admin, {action: 'account.restrict',
    operation: 'restrict', targetId: target3.acct,
    relatedReportId: null, level: 'indefinite',
    idempotencyKey: id(), reasonCode: 'service_abuse',
    reasonDetail: null});
  call('ops_operator_change', manager, {action: 'registry.revoke',
    role: 'account_admin', expectedRevision: 1, targetId: admB.actor,
    idempotencyKey: id(), reasonCode: 'access_revoked'});
  grant(admB, 'safety_reviewer', 2);
  const report4 = id();
  sql(`insert into reel_private.safety_report(id,reporter,target,reason_code,statement)
    values ('${report4}','${reporter.acct}','${target3.acct}','spam','fourth')`);
  code(runAs('ops_safety', admB, {action: 'report.review',
    operation: 'assign', targetId: report4, expectedRevision: 1,
    idempotencyKey: id(), assigneeId: admB.actor,
    reasonCode: 'report_assignment'}), 'PT403');

  // A rejected case cannot anchor a restriction; underage accounts
  // keep their own state; lift never resurrects a superseded state.
  const target4 = account();
  const report5 = id();
  sql(`insert into reel_private.safety_report(id,reporter,target,reason_code,statement)
    values ('${report5}','${reporter.acct}','${target4.acct}','spam','fifth')`);
  safety(revB, {action: 'report.review', operation: 'assign',
    targetId: report5, expectedRevision: 1, idempotencyKey: id(),
    assigneeId: revB.actor, reasonCode: 'report_assignment'});
  safety(revB, {action: 'report.review', operation: 'decide',
    targetId: report5, expectedRevision: 2, idempotencyKey: id(),
    decision: 'rejected', reasonCode: 'insufficient_evidence'});
  code(runAs('ops_account', admin, {action: 'account.restrict',
    operation: 'restrict', targetId: target4.acct,
    relatedReportId: report5, level: 'indefinite',
    idempotencyKey: id(), reasonCode: 'service_abuse',
    reasonDetail: null}), 'PT409');
  sql(`update reel_private.user_account set account_state='underage'
    where id='${target4.acct}'`);
  code(runAs('ops_account', admin, {action: 'account.restrict',
    operation: 'restrict', targetId: target4.acct, relatedReportId: null,
    level: 'indefinite', idempotencyKey: id(), reasonCode: 'service_abuse', reasonDetail: null}),
    'PT409');
  sql(`update reel_private.user_account set account_state='normal'
    where id='${target4.acct}'`);
  const superseded = restrictIndefinite(admin, admin2,
    {action: 'account.restrict', operation: 'restrict',
     targetId: target4.acct, relatedReportId: null,
     level: 'indefinite', idempotencyKey: id(),
     reasonCode: 'service_abuse', reasonDetail: null});
  sql(`update reel_private.account_guard set access_revoked=true
      where principal_id='${target4.acct}';
    update reel_private.user_account set account_state='deletion_pending'
      where id='${target4.acct}'`);
  liftTwoPerson(admin2, admin, {action: 'account.lift',
    operation: 'lift', targetId: target4.acct,
    restrictionId: superseded.restriction.restrictionId,
    expectedRevision: 1, idempotencyKey: id(),
    reasonCode: 'appeal_accepted', reasonDetail: null});
  assert.equal(sql(`select account_state from reel_private.user_account
    where id='${target4.acct}'`), 'deletion_pending');

  // Replay of a fixed-term restriction returns its receipt even after
  // the expiry instant; assignment requires the review permission.
  const target5 = account();
  const timedBody = {action: 'account.restrict', operation: 'restrict',
    targetId: target5.acct, relatedReportId: null, level: 'hours_24',
    idempotencyKey: id(), reasonCode: 'spam_abuse', reasonDetail: null};
  accountOp(admin, timedBody);
  // Server-derived expiry (Q12): replay returns the original receipt.
  assert.deepEqual(accountOp(admin, timedBody),
    {result: 'applied', revision: 1});
  sql(`delete from reel_private.operator_permission
    where role_name='safety_reviewer' and action='report.review'`);
  try {
    assert.throws(() => runAs('ops_safety', revB,
      {action: 'report.review', operation: 'assign', targetId: report4,
       expectedRevision: 1, idempotencyKey: id(), assigneeId: revB.actor,
       reasonCode: 'report_assignment'}), /SQLSTATE=PT403/);
  } finally {
    sql(`insert into reel_private.operator_permission
      values ('safety_reviewer','report.review')`);
  }
  console.log('PASS S4-B3 DB: account-level separation, rejected anchor, superseded lift, expiry replay');
  // OD-S4-04 counterexamples: party detail/assign, detail-then-
  // restrict, enforcer assign/detail intervention, decider lift and
  // status, reporter enforcement, infinity expiry.
  function linkedOperator() {
    const op = operator(); const acct = id();
    sql(`insert into reel_private.account_guard(principal_id)
           values ('${acct}');
      insert into reel_private.user_account(id,registration_complete)
        values ('${acct}',true);
      insert into reel_private.auth_identity(auth_user_id,account_id)
        values ('${op.user}','${acct}')`);
    return {...op, acct};
  }
  function reportAgainst(reporterAcct, targetAcct) {
    const rid = id();
    sql(`insert into reel_private.safety_report(
        id,reporter,target,reason_code,statement)
      values ('${rid}','${reporterAcct}','${targetAcct}',
        'rude','counterexample')`);
    return rid;
  }
  function switchRole(user, from, to) {
    call('ops_operator_change', manager, {action: 'registry.revoke',
      role: from, expectedRevision: 1, targetId: user.actor,
      idempotencyKey: id(), reasonCode: 'access_revoked'});
    grant(user, to, 2);
  }
  const partyOp = linkedOperator(); grant(partyOp, 'safety_reviewer');
  const partyReport = reportAgainst(reporter.acct, partyOp.acct);
  code(runAs('ops_safety', partyOp, {action: 'report.view',
    operation: 'detail', targetId: partyReport, expectedRevision: 1,
    idempotencyKey: id(), reasonCode: 'report_viewed'}), 'PT403');
  code(runAs('ops_safety', partyOp, {action: 'report.review',
    operation: 'assign', targetId: partyReport, expectedRevision: 1,
    idempotencyKey: id(), assigneeId: revB.actor,
    reasonCode: 'report_assignment'}), 'PT403');

  const viewerOp = operator(); grant(viewerOp, 'safety_reviewer');
  const viewedTarget = account();
  const viewedReport = reportAgainst(reporter.acct, viewedTarget.acct);
  safety(viewerOp, {action: 'report.view', operation: 'detail',
    targetId: viewedReport, expectedRevision: 1, idempotencyKey: id(),
    reasonCode: 'report_viewed'});
  switchRole(viewerOp, 'safety_reviewer', 'account_admin');
  code(runAs('ops_account', viewerOp, {action: 'account.restrict',
    operation: 'restrict', targetId: viewedTarget.acct,
    relatedReportId: null, level: 'indefinite', idempotencyKey: id(),
    reasonCode: 'service_abuse', reasonDetail: null}), 'PT403');

  const enforcerOp = operator(); grant(enforcerOp, 'account_admin');
  const enforcedTarget = account();
  restrictIndefinite(enforcerOp, admin, {action: 'account.restrict',
    operation: 'restrict', targetId: enforcedTarget.acct,
    relatedReportId: null, level: 'indefinite', idempotencyKey: id(),
    reasonCode: 'service_abuse', reasonDetail: null});
  switchRole(enforcerOp, 'account_admin', 'safety_reviewer');
  const enforcedReport = reportAgainst(reporter.acct, enforcedTarget.acct);
  code(runAs('ops_safety', enforcerOp, {action: 'report.view',
    operation: 'detail', targetId: enforcedReport, expectedRevision: 1,
    idempotencyKey: id(), reasonCode: 'report_viewed'}), 'PT403');
  code(runAs('ops_safety', enforcerOp, {action: 'report.review',
    operation: 'assign', targetId: enforcedReport, expectedRevision: 1,
    idempotencyKey: id(), assigneeId: revB.actor,
    reasonCode: 'report_assignment'}), 'PT403');

  const deciderOp = operator(); grant(deciderOp, 'safety_reviewer');
  const decidedTarget = account();
  const decidedReport = reportAgainst(reporter.acct, decidedTarget.acct);
  safety(deciderOp, {action: 'report.review', operation: 'assign',
    targetId: decidedReport, expectedRevision: 1, idempotencyKey: id(),
    assigneeId: deciderOp.actor, reasonCode: 'report_assignment'});
  safety(deciderOp, {action: 'report.review', operation: 'decide',
    targetId: decidedReport, expectedRevision: 2, idempotencyKey: id(),
    decision: 'resolved', reasonCode: 'evidence_confirmed'});
  const decidedRestriction = restrictIndefinite(admin, admin2,
    {action: 'account.restrict', operation: 'restrict',
     targetId: decidedTarget.acct, relatedReportId: decidedReport,
     level: 'indefinite', idempotencyKey: id(),
     reasonCode: 'service_abuse', reasonDetail: null});
  switchRole(deciderOp, 'safety_reviewer', 'account_admin');
  code(runAs('ops_account', deciderOp, {action: 'account.lift',
    operation: 'status', targetId: decidedTarget.acct,
    idempotencyKey: id(), reasonCode: 'account_viewed'}), 'PT403');
  code(runAs('ops_account', deciderOp, {action: 'account.lift',
    operation: 'lift', targetId: decidedTarget.acct,
    restrictionId: decidedRestriction.restriction.restrictionId,
    expectedRevision: 1, idempotencyKey: id(),
    reasonCode: 'appeal_accepted', reasonDetail: null}), 'PT403');

  const reporterOp = linkedOperator(); grant(reporterOp, 'account_admin');
  const reportedTarget = account();
  reportAgainst(reporterOp.acct, reportedTarget.acct);
  code(runAs('ops_account', reporterOp, {action: 'account.restrict',
    operation: 'restrict', targetId: reportedTarget.acct,
    relatedReportId: null, level: 'indefinite', idempotencyKey: id(),
    reasonCode: 'service_abuse', reasonDetail: null}), 'PT403');
  const infinityTarget = account();
  // Client-supplied expiry is no longer part of the contract (Q12:
  // the server derives expires_at from the level).
  code(runAs('ops_account', admin, {action: 'account.restrict',
    operation: 'restrict', targetId: infinityTarget.acct,
    relatedReportId: null, level: 'indefinite', expiresAt: 'infinity',
    idempotencyKey: id(), reasonCode: 'service_abuse',
    reasonDetail: null}), 'PT422');
  console.log('PASS S4-B3 DB: OD-S4-04 party/view/enforcer/decider/reporter counterexamples');

  // OD-S4-06 inbox: restrict/lift re-anchor existing-appointment
  // notices across the guard-epoch advance, new-formation notices
  // keep the invalidation, and projection while restricted admits
  // existing-appointment kinds only.
  const inboxUser = account();
  const meetingEvent = id(), inviteEvent = id(), destination = id();
  const epoch0 = sql(`select epoch from reel_private.account_guard
    where principal_id='${inboxUser.acct}'`);
  sql(`insert into reel_private.outbox
      (id,event_type,aggregate_id,revision,recipient,recipient_epoch)
    values ('${meetingEvent}','meeting.confirmed','${destination}',1,
      '${inboxUser.acct}',${epoch0}),
      ('${inviteEvent}','formation.invitation.accepted','${destination}',1,
      '${inboxUser.acct}',${epoch0});
    insert into reel_private.local_inbox
      (event_id,recipient,recipient_epoch,destination_kind,destination_id)
    values ('${meetingEvent}','${inboxUser.acct}',${epoch0},
      'meeting','${destination}'),
      ('${inviteEvent}','${inboxUser.acct}',${epoch0},
      'invitation','${destination}')`);
  const inboxRestriction = restrictIndefinite(admin, admin2,
    {action: 'account.restrict', operation: 'restrict',
     targetId: inboxUser.acct, relatedReportId: null,
     level: 'indefinite', idempotencyKey: id(),
     reasonCode: 'service_abuse', reasonDetail: null});
  const epoch1 = sql(`select epoch from reel_private.account_guard
    where principal_id='${inboxUser.acct}'`);
  assert.notEqual(epoch1, epoch0);
  assert.equal(sql(`select recipient_epoch from reel_private.local_inbox
    where event_id='${meetingEvent}'`), epoch1);
  assert.equal(sql(`select recipient_epoch from reel_private.local_inbox
    where event_id='${inviteEvent}'`), epoch0);
  // Restricted inbox list/mark-read surface is admitted (relation
  // revalidation still filters the synthetic destination out).
  const inboxClaims = {sub: inboxUser.user,
    session_id: inboxUser.session, role: 'authenticated', aal: 'aal1',
    exp: Math.floor(Date.now() / 1000) + 120};
  const restrictedInbox = JSON.parse(sql(
    `begin; set local role authenticated;
     set local request.jwt.claims = '${JSON.stringify(inboxClaims)}';
     select public.formation_inbox_list(100); commit`));
  assert.ok(Array.isArray(restrictedInbox.data.events));
  // Projection while restricted: payment kind admitted, plan kind not.
  const paymentEvent = id(), planEvent = id();
  sql(`insert into reel_private.outbox
      (id,event_type,aggregate_id,revision,recipient,recipient_epoch)
    values ('${paymentEvent}','payment.refunded','${destination}',1,
      '${inboxUser.acct}',${epoch1}),
      ('${planEvent}','plan.published','${destination}',1,
      '${inboxUser.acct}',${epoch1})`);
  assert.equal(sql(`select reel_private.inbox_project(
    '${paymentEvent}','${inboxUser.acct}','payment','${destination}')`), 't');
  assert.equal(sql(`select reel_private.inbox_project(
    '${planEvent}','${inboxUser.acct}','plan','${destination}')`), 'f');
  // Lift re-anchors again; nothing is auto-restored beyond notices.
  liftTwoPerson(admin2, admin, {action: 'account.lift',
    operation: 'lift', targetId: inboxUser.acct,
    restrictionId: inboxRestriction.restriction.restrictionId,
    expectedRevision: 1, idempotencyKey: id(),
    reasonCode: 'appeal_accepted', reasonDetail: null});
  const epoch2 = sql(`select epoch from reel_private.account_guard
    where principal_id='${inboxUser.acct}'`);
  assert.equal(sql(`select recipient_epoch from reel_private.local_inbox
    where event_id='${meetingEvent}'`), epoch2);
  assert.equal(sql(`select recipient_epoch from reel_private.local_inbox
    where event_id='${inviteEvent}'`), epoch0);
  // Underage keeps the existing denial on the inbox surface.
  const underage = account();
  sql(`update reel_private.user_account set account_state='underage'
    where id='${underage.acct}'`);
  const underageClaims = {sub: underage.user,
    session_id: underage.session, role: 'authenticated', aal: 'aal1',
    exp: Math.floor(Date.now() / 1000) + 120};
  code(`begin; set local role authenticated;
    set local request.jwt.claims = '${JSON.stringify(underageClaims)}';
    select public.formation_inbox_list(100); commit`, 'PT403');
  console.log('PASS S4-B3 DB: OD-S4-06 inbox preservation and projection');

} finally {
  sql(`delete from reel_private.operator_permission
    where (role_name, action) in (
      ('safety_reviewer','report.view'), ('safety_reviewer','report.review'),
      ('account_admin','account.restrict'), ('account_admin','account.lift'))`);
}
console.log('PASS S4-B3 DB: report review and account restriction contract');
