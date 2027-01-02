// S4-B4 Worker observability DB contract: heartbeat fencing,
// backlog areas and the ops_readonly status read. Runs against the
// disposable Foundation DB after operations-db; shared queues are
// asserted by delta, heartbeat instances use unique ids.
import assert from 'node:assert/strict';
import {execFile, execFileSync} from 'node:child_process';
import {randomUUID} from 'node:crypto';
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
const code = (statement, state) =>
  assert.throws(() => sql(statement), new RegExp('SQLSTATE=' + state));
const id = () => randomUUID();
const asService = statement =>
  `begin; set local role service_role; ${statement}; commit`;
const json = statement => JSON.parse(sql(statement));

// ACL: heartbeat/backlog/ops surfaces are machine or operator only.
for (const role of ['anon', 'authenticated', 'service_role']) {
  assert.equal(sql(`select has_function_privilege('${role}',
      'public.worker_heartbeat_begin(text,text,uuid)', 'execute')
    and has_function_privilege('${role}',
      'public.worker_heartbeat_finish(text,text,uuid,text,jsonb,integer)',
      'execute')
    and has_function_privilege('${role}',
      'public.ops_worker_status(uuid,jsonb)', 'execute')
    and has_function_privilege('${role}',
      'public.lifecycle_worker_backlog()', 'execute')`),
    role === 'service_role' ? 't' : 'f', role);
  assert.equal(sql(`select not has_table_privilege('${role}',
      'reel_private.worker_heartbeat', 'select,insert,update,delete')
    and not has_function_privilege('${role}',
      'reel_private.worker_backlog_areas()', 'execute')
    and not has_function_privilege('${role}',
      'reel_private.worker_stages_valid(jsonb)', 'execute')`), 't', role);
}

// Heartbeat lifecycle, fencing and validation.
const instance = 'lifecycle-test-' + id().slice(0, 8);
const run1 = id();
const run2 = id();
const begin = run => json(asService(
  `select public.worker_heartbeat_begin('lifecycle','${instance}','${run}')`));
const finish = (run, outcome, stages) => json(asService(
  `select public.worker_heartbeat_finish('lifecycle','${instance}','${run}',
     '${outcome}', '${JSON.stringify(stages)}'::jsonb, 1500)`));
assert.equal(begin(run1).data.recorded, true);
assert.equal(finish(run1, 'succeeded', {
  meeting: {status: 'succeeded', counts: {completed: 2, failed: 0}},
  group: {status: 'busy', counts: {ensured: 0, failed: 0}},
}).data.recorded, true);
// Idempotent finish replay keeps the first finish.
assert.equal(finish(run1, 'failed', {
  meeting: {status: 'failed', counts: {failed: 9}},
}).data.recorded, true);
assert.equal(sql(`select last_outcome from reel_private.worker_heartbeat
  where instance_id='${instance}'`), 'succeeded');
const successAt = sql(`select last_success_at is not null
  from reel_private.worker_heartbeat where instance_id='${instance}'`);
assert.equal(successAt, 't');
// A newer run supersedes; the late finish of the old run is fenced
// and cannot overwrite the newer state or the success stamp.
assert.equal(begin(run2).data.recorded, true);
assert.equal(finish(run1, 'failed', {
  meeting: {status: 'failed', counts: {failed: 9}},
}).data.recorded, false);
assert.equal(finish(run2, 'partial_failure', {
  meeting: {status: 'failed', counts: {completed: 1, failed: 1}},
  reservation: {status: 'timed_out', counts: {failed: 2, timedOut: 2}},
  refund: {status: 'deferred', counts: {deferred: 3}},
}).data.recorded, true);
assert.equal(sql(`select last_outcome || '|' || failures::text
  from reel_private.worker_heartbeat where instance_id='${instance}'`),
  'partial_failure|["meeting", "reservation"]');
assert.equal(sql(`select last_success_at is not null
  from reel_private.worker_heartbeat where instance_id='${instance}'`), 't');
// Outcome is derived server-side from stage statuses: a caller
// claiming success over a failed stage cannot advance last_success.
const run3 = id();
const successBefore = sql(`select last_success_at from reel_private.worker_heartbeat
  where instance_id='${instance}'`);
assert.equal(begin(run3).data.recorded, true);
assert.equal(finish(run3, 'succeeded', {
  meeting: {status: 'failed', counts: {failed: 1}},
  group: {status: 'succeeded', counts: {refreshed: 1}},
}).data.recorded, true);
assert.equal(sql(`select last_outcome from reel_private.worker_heartbeat
  where instance_id='${instance}'`), 'partial_failure');
assert.equal(sql(`select last_success_at from reel_private.worker_heartbeat
  where instance_id='${instance}'`), successBefore);
// Unknown instance finish is fenced, not an error.
assert.equal(json(asService(
  `select public.worker_heartbeat_finish('lifecycle','never-begun-${id().slice(0, 8)}',
     '${id()}', 'succeeded', '{}'::jsonb, 1)`)).data.recorded, false);
// Stage payloads are allowlisted aggregates only.
for (const stages of [
  {meeting: {status: 'succeeded', counts: {note: 'free text'}}},
  {meeting: {status: 'succeeded', counts: {completed: -1}}},
  {meeting: {status: 'succeeded', counts: {completed: 1000001}}},
  {unknown_stage: {status: 'succeeded', counts: {}}},
  {meeting: {status: 'ok', counts: {}}},
  {meeting: {status: 'succeeded', counts: {}, payload: {accountId: id()}}},
]) {
  code(asService(
    `select public.worker_heartbeat_finish('lifecycle','${instance}',
       '${run2}', 'succeeded', '${JSON.stringify(stages)}'::jsonb, 1)`),
    'PT422');
}
code(asService(
  `select public.worker_heartbeat_begin('unknown','${instance}','${id()}')`),
  'PT422');
code(asService(
  `select public.worker_heartbeat_begin('lifecycle','bad instance','${id()}')`),
  'PT422');
console.log('PASS S4-B4 heartbeat: fencing, replay, success stamp, allowlist');

// Backlog: legacy keys preserved, areas additive, deltas exact for
// the queues this suite can seed directly.
const backlog = () => json(asService(
  'select public.lifecycle_worker_backlog()')).data;
const before = backlog();
for (const key of ['groups', 'reunionMeetings', 'reservations', 'meetings',
    'refunds', 'unknownRefunds', 'failedRefunds', 'overdueReviews']) {
  assert.equal(typeof before[key], 'number', key);
}
for (const area of ['reservation', 'payment', 'meeting', 'groupRetention',
    'reunion', 'refund', 'reconciliation', 'settlementReview',
    'reportReview', 'restrictionAppeal', 'providerEvents',
    'accountRestrictionExpiry',
    // Q31 (.047): friendship inactivity expiry area.
    'friendshipExpiry']) {
  assert.ok(area in before.areas, area);
}
assert.equal(before.areas.accountRestrictionExpiry.available, true);
assert.equal(typeof before.areas.accountRestrictionExpiry.waiting, 'number');
assert.equal(typeof before.areas.accountRestrictionExpiry.overdue, 'number');
assert.equal(before.areas.friendshipExpiry.available, true);
assert.equal(typeof before.areas.friendshipExpiry.waiting, 'number');
assert.equal(typeof before.areas.friendshipExpiry.overdue, 'number');
// Q14/OD-A6 (.048): report SLA breach is a real overdue count now.
assert.equal(typeof before.areas.reportReview.overdue, 'number');
assert.equal(typeof before.areas.reportReview.firstReviewOverdue, 'number');
assert.equal(typeof before.areas.reportReview.finalOverdue, 'number');
assert.equal(typeof before.areas.restrictionAppeal.waiting, 'number');
assert.equal(typeof before.areas.restrictionAppeal.overdue, 'number');
assert.equal(before.areas.reconciliation.overdue, null);

const reporter = id();
const target = id();
sql(`insert into reel_private.account_guard(principal_id)
       values ('${reporter}'), ('${target}');
  insert into reel_private.user_account(id) values ('${reporter}'), ('${target}');
  insert into reel_private.safety_report(reporter, target, reason_code, created_at)
    values ('${reporter}', '${target}', 'spam', now() - interval '2 hours');
  insert into reel_private.reconciliation_case(kind, dedupe_key, created_at)
    values ('unknown_approval', 'b4-test-${id()}', now() - interval '3 hours');
  insert into reel_private.provider_event_inbox(
      provider, event_id, event_type, payload, payload_digest, received_at)
    values ('fake', 'b4-test-${id()}', 'payment.approved', '{}'::jsonb,
      extensions.digest('b4-test', 'sha256'), now() - interval '30 minutes')`);
const after = backlog();
assert.equal(after.areas.reportReview.waiting,
  before.areas.reportReview.waiting + 1);
assert.equal(after.areas.reportReview.submitted,
  before.areas.reportReview.submitted + 1);
assert.ok(after.areas.reportReview.oldestWaitingAgeSeconds >= 7200);
assert.equal(after.areas.reconciliation.waiting,
  before.areas.reconciliation.waiting + 1);
assert.equal(after.areas.reconciliation.byKind.unknown_approval,
  (before.areas.reconciliation.byKind.unknown_approval ?? 0) + 1);
assert.ok(after.areas.reconciliation.oldestWaitingAgeSeconds >= 10800);
assert.equal(after.areas.providerEvents.waiting,
  before.areas.providerEvents.waiting + 1);
assert.ok(after.areas.providerEvents.oldestWaitingAgeSeconds >= 1800);
// Aggregates only: no seeded identifiers anywhere in the DTO.
const serialized = JSON.stringify(after);
assert.ok(!serialized.includes(reporter) && !serialized.includes(target));
console.log('PASS S4-B4 backlog: legacy keys, areas, ages, aggregate only');

// Operator read: B1 proof flow, ops_readonly only, no audit row for
// the masked list read, permission not seeded by default.
function operator() {
  const user = id(), session = id(), factor = id();
  const actor = sql(`insert into auth.users(id) values ('${user}');
    insert into auth.mfa_factors(id,user_id,factor_type,status,created_at,updated_at)
      values ('${factor}','${user}','totp','verified',now(),now());
    insert into auth.sessions(id,user_id,factor_id,aal)
      values ('${session}','${user}','${factor}','aal2');
    select reel_private.operator_enroll('${user}',false,gen_random_uuid())`);
  return {actor, user, session};
}
const reader = operator();
const request = {action: 'worker.backlog', operation: 'status'};
function issue(body, who = reader) {
  const claims = {sub: who.user, session_id: who.session,
    role: 'authenticated', aal: 'aal2',
    exp: Math.floor(Date.now() / 1000) + 120};
  return sql(`begin; set local role authenticated;
    set local request.jwt.claims = '${JSON.stringify(claims)}';
    select public.operator_session_proof('${JSON.stringify(body)}'); commit`);
}
const status = (body = request, proof = issue(body)) => json(asService(
  `select public.ops_worker_status('${proof}', '${JSON.stringify(body)}')`));
// No role and no permission row: forbidden at proof issuance.
assert.throws(() => issue(request), /SQLSTATE=PT403/);
sql(`insert into reel_private.operator_role values
  ('${reader.actor}', 'ops_readonly')`);
// Role alone is not activation: the permission row is the Owner gate.
assert.throws(() => issue(request), /SQLSTATE=PT403/);
sql(`insert into reel_private.operator_permission values
  ('ops_readonly', 'worker.backlog'),
  ('ops_readonly', 'queue.list'), ('ops_readonly', 'audit.list')`);
try {
  const auditBefore = Number(sql(
    'select count(*) from reel_private.audit_log'));
  const read = body => json(asService(
    `select public.ops_console('${issue(body)}', '${JSON.stringify(body)}')`));
  const metrics = read({action: 'queue.list', operation: 'metrics', afterId: null});
  assert.ok(metrics.fullyPaid <= metrics.paid);
  assert.ok(metrics.afterAccepted <= metrics.afterRequests);
  assert.ok(!JSON.stringify(metrics).includes(reporter));
  const audit = read({action: 'audit.list', operation: 'audit', afterId: null});
  assert.ok(audit.items.length > 0);
  assert.ok(!JSON.stringify(audit).includes('request_digest'));
  assert.throws(() => read({action: 'account.lift', operation: 'accounts', afterId: null}), /SQLSTATE=PT403/);
  assert.throws(() => read({action: 'audit.list', operation: 'accounts', afterId: null}), /SQLSTATE=PT403/);
  const dto = status();
  assert.ok(Array.isArray(dto.alerts));
  assert.equal(typeof dto.retention.mediaPending, 'number');
  assert.equal(typeof dto.generatedAt, 'string');
  assert.deepEqual(dto.workers.map(worker => worker.kind),
    ['lifecycle', 'reservation']);
  const lifecycle = dto.workers[0];
  assert.equal(lifecycle.cadenceSeconds, 30);
  const mine = lifecycle.instances.find(
    entry => entry.instanceId === instance);
  assert.ok(mine, 'heartbeat instance visible to ops_readonly');
  assert.equal(mine.state, 'finished');
  assert.equal(mine.lastOutcome, 'partial_failure');
  assert.deepEqual(mine.failures, ['meeting']);
  assert.ok(mine.successAgeSeconds >= 0);
  assert.equal(dto.backlog.areas.accountRestrictionExpiry.available, true);
  assert.equal(dto.backlog.areas.friendshipExpiry.available, true);
  // A second instance that began but never finished (hung or killed
  // mid-tick) shows as running beside the finished instance, and
  // the kind state reflects it.
  const hung = 'lifecycle-hung-' + id().slice(0, 8);
  json(asService(
    `select public.worker_heartbeat_begin('lifecycle','${hung}','${id()}')`));
  sql(`update reel_private.worker_heartbeat
    set last_started_at = now() - interval '2 hours'
    where instance_id='${hung}'`);
  const dto2 = status();
  const lifecycle2 = dto2.workers[0];
  assert.equal(lifecycle2.state, 'running');
  const hungRow = lifecycle2.instances.find(
    entry => entry.instanceId === hung);
  assert.equal(hungRow.state, 'running');
  assert.equal(hungRow.lastOutcome, null);
  assert.ok(hungRow.startedAgeSeconds >= 7200);
  assert.equal(hungRow.successAgeSeconds, null);
  assert.equal(Number(sql('select count(*) from reel_private.audit_log')),
    auditBefore);
  // Shape and action binding.
  code(asService(
    `select public.ops_worker_status('${issue({...request, extra: 1})}',
       '${JSON.stringify({...request, extra: 1})}')`), 'PT422');
  code(asService(
    `select public.ops_worker_status('${id()}',
       '${JSON.stringify(request)}')`), 'PT403');
  code(asService(
    `select public.ops_worker_status('${issue(request)}',
       '${JSON.stringify({action: 'queue.list', operation: 'status'})}')`),
    'PT403');
} finally {
  sql(`delete from reel_private.operator_permission
    where role_name='ops_readonly' and action in ('worker.backlog','queue.list','audit.list')`);
}
console.log('PASS S4-B4 ops status: proof, ops_readonly gate, DTO, no audit');

// B3-B4 integration (OD-S4-07): the lifecycle expiry stage calls
// account_restriction_expire_due as service_role. Drain any due
// restrictions left by earlier suites so counts below are exact.
json(asService('select public.account_restriction_expire_due(500)'));
const expiryBefore = backlog().areas.accountRestrictionExpiry;
const dueAccount = id(), futureAccount = id(), indefiniteAccount = id();
const dueRestriction = id(), futureRestriction = id(),
  indefiniteRestriction = id();
sql(`insert into reel_private.account_guard(principal_id)
       values ('${dueAccount}'), ('${futureAccount}'),
              ('${indefiniteAccount}');
  insert into reel_private.user_account(id, registration_complete,
      account_state)
    values ('${dueAccount}', true, 'restricted'),
           ('${futureAccount}', true, 'restricted'),
           ('${indefiniteAccount}', true, 'restricted');
  insert into reel_private.account_restriction(id, account_id,
      reason_code, restricted_by_operator_id, restricted_at, expires_at)
    values ('${dueRestriction}', '${dueAccount}', 'spam_abuse',
            '${reader.actor}', now() - interval '2 hours',
            now() - interval '1 hour'),
           ('${futureRestriction}', '${futureAccount}', 'spam_abuse',
            '${reader.actor}', now() - interval '2 hours',
            now() + interval '1 day'),
           ('${indefiniteRestriction}', '${indefiniteAccount}', 'spam_abuse',
            '${reader.actor}', now() - interval '2 hours', null)`);
const expirySeeded = backlog().areas.accountRestrictionExpiry;
assert.equal(expirySeeded.waiting, expiryBefore.waiting + 1);
assert.equal(expirySeeded.overdue, expiryBefore.overdue + 1);
assert.ok(expirySeeded.oldestOverdueAgeSeconds >= 3600);
// Batch limit contract and machine-only ACL.
code(asService('select public.account_restriction_expire_due(0)'), 'PT422');
code(asService('select public.account_restriction_expire_due(501)'), 'PT422');
assert.equal(sql(`select has_function_privilege('service_role',
    'public.account_restriction_expire_due(integer)', 'execute')
  and not has_function_privilege('authenticated',
    'public.account_restriction_expire_due(integer)', 'execute')
  and not has_function_privilege('anon',
    'public.account_restriction_expire_due(integer)', 'execute')`), 't');
// Concurrent ticks lift the due restriction exactly once in total.
const expireOnce = () => new Promise((resolve, reject) => {
  const child = execFile('psql', args, options,
    (error, stdout) => error
      ? reject(new Error(pgDiagnostic('transaction', error.stderr, error.code)))
      : resolve(JSON.parse(stdout.trim()).data.expired));
  child.stdin.end(
    asService('select public.account_restriction_expire_due(20)') + ';');
});
const concurrent = await Promise.all([expireOnce(), expireOnce()]);
assert.equal(concurrent[0] + concurrent[1], 1);
assert.equal(sql(`select state || '|' || lift_kind || '|' ||
    lift_reason_code || '|' || (lifted_by_operator_id is null)
  from reel_private.account_restriction where id='${dueRestriction}'`),
  'lifted|expiry|restriction_expired|true');
assert.equal(sql(`select account_state from reel_private.user_account
  where id='${dueAccount}'`), 'normal');
assert.equal(sql(`select count(*) from reel_private.audit_log
  where action='account.lift' and target_id='${dueAccount}'
    and reason_code='restriction_expired'
    and role_at_action='system_worker'`), '1');
// Future fixed-term and indefinite restrictions stay restricted.
assert.equal(sql(`select count(*) from reel_private.account_restriction
  where id in ('${futureRestriction}', '${indefiniteRestriction}')
    and state='active'`), '2');
assert.equal(sql(`select count(*) from reel_private.user_account
  where id in ('${futureAccount}', '${indefiniteAccount}')
    and account_state='restricted'`), '2');
// Idempotent replay: nothing left due, no second audit row.
assert.equal(json(asService(
  'select public.account_restriction_expire_due(20)')).data.expired, 0);
assert.equal(sql(`select count(*) from reel_private.audit_log
  where action='account.lift' and target_id='${dueAccount}'
    and reason_code='restriction_expired'`), '1');
const expiryAfter = backlog().areas.accountRestrictionExpiry;
assert.equal(expiryAfter.overdue, expiryBefore.overdue);
assert.equal(expiryAfter.waiting, expiryBefore.waiting + 1);
// Heartbeat accepts the wired stage name with aggregate counts only.
const expiryInstance = 'lifecycle-expiry-' + id().slice(0, 8);
const expiryRun = id();
json(asService(`select public.worker_heartbeat_begin(
  'lifecycle','${expiryInstance}','${expiryRun}')`));
assert.equal(json(asService(
  `select public.worker_heartbeat_finish('lifecycle',
     '${expiryInstance}', '${expiryRun}', 'succeeded',
     '{"account_restriction_expiry":{"status":"succeeded","counts":{"expired":1}}}'::jsonb,
     1200)`)).data.recorded, true);
console.log('PASS S4-B4 B3 integration: expiry exactly-once, backlog, heartbeat stage');

// P7 W1 Q31 (.047): friendship_expire_due is service-role only
// with the same 1..500 limit contract, and the heartbeat
// allowlist accepts the friendship_expiry stage. Due-row
// expiry itself is relationship-db's fixture contract.
code(asService('select public.friendship_expire_due(0)'), 'PT422');
code(asService('select public.friendship_expire_due(501)'), 'PT422');
assert.equal(sql(`select has_function_privilege('service_role',
    'public.friendship_expire_due(integer)', 'execute')
  and not has_function_privilege('authenticated',
    'public.friendship_expire_due(integer)', 'execute')
  and not has_function_privilege('anon',
    'public.friendship_expire_due(integer)', 'execute')`), 't');
const friendshipExpiryInstance = 'lifecycle-friendship-' + id().slice(0, 8);
const friendshipExpiryRun = id();
json(asService(`select public.worker_heartbeat_begin(
  'lifecycle','${friendshipExpiryInstance}','${friendshipExpiryRun}')`));
assert.equal(json(asService(
  `select public.worker_heartbeat_finish('lifecycle',
     '${friendshipExpiryInstance}', '${friendshipExpiryRun}', 'succeeded',
     '{"friendship_expiry":{"status":"succeeded","counts":{"expired":2}}}'::jsonb,
     900)`)).data.recorded, true);
console.log('PASS P7 W1 Q31: friendship expire ACL/limit, heartbeat stage');
