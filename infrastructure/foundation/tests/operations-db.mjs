// The disposable Foundation DB is the only target. Each call uses a new
// connection, including both sides of the races. Never print SQL or proofs.
import assert from 'node:assert/strict';
import {execFile, execFileSync} from 'node:child_process';
import {randomUUID} from 'node:crypto';
import {promisify} from 'node:util';
import {pgDiagnostic} from './pg-diagnostic.mjs';

const args = ['-X', '-h', '127.0.0.1', '-p', '55322', '-U', 'postgres',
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
const code = (statement, state) => assert.throws(() => sql(statement), new RegExp('SQLSTATE=' + state));
const id = () => randomUUID();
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
const manager = operator(true);
const target = operator();
const other = operator();
const request = (action, revision, role, targetId = target.actor) => ({
  action: 'registry.' + action, role, expectedRevision: revision, targetId,
  idempotencyKey: id(), reasonCode: {
    grant: 'access_granted', revoke: 'access_revoked', suspend: 'access_suspended',
    activate: 'access_restored',
  }[action],
});
function issue(body, user = manager, overrides = {}) {
  const claims = {sub: user.user, session_id: user.session, role: 'authenticated',
    aal: 'aal2', exp: Math.floor(Date.now() / 1000) + 120, ...overrides};
  return sql(`begin; set local role authenticated;
    set local request.jwt.claims = '${JSON.stringify(claims)}';
    select public.operator_session_proof('${JSON.stringify(body)}'); commit`);
}
const run = (body, proof = issue(body)) => `begin; set local role service_role;
  select public.ops_operator_change('${proof}', '${JSON.stringify(body)}'); commit`;
const change = body => JSON.parse(sql(run(body)));
const state = () => sql(`select a.status, a.revision, count(r.role_name),
  (select count(*) from reel_private.audit_log where target_id = a.id)
  from reel_private.operator_account a left join reel_private.operator_role r on r.operator_id = a.id
  where a.id='${target.actor}' group by a.id`);

for (const role of ['anon', 'authenticated', 'service_role']) {
  assert.equal(sql(`select not has_schema_privilege('${role}', 'reel_private','usage')
    and not exists (select from pg_class c join pg_namespace n on n.oid=c.relnamespace
      where n.nspname='reel_private' and c.relname in ('operator_account','operator_permission',
        'operator_proof','operator_role','audit_log','fault_proposal',
        'settlement_review_policy')
      and (not c.relrowsecurity or has_table_privilege('${role}', c.oid,'select,insert,update,delete,truncate')))
    and not exists (select from pg_proc p join pg_namespace n on n.oid=p.pronamespace
      where n.nspname='reel_private' and (p.proname like 'operator_%'
        or p.proname in ('meeting_settlement_review','payment_reconciliation_open',
          'advance_financial_case_revision','touch_financial_cases','touch_overdue_review',
          'prevent_duplicate_review','review_financial_case','reconciliation_verified',
          'finance_queue','settlement_detail','reconciliation_detail',
          'overdue_acknowledgeable','fault_proposal_valid',
          'settlement_review_policy_changed'))
      and has_function_privilege('${role}', p.oid, 'execute'))`), 't');
  assert.equal(sql(`select has_function_privilege('${role}', 'public.ops_finance(uuid,jsonb)', 'execute')`),
    role === 'service_role' ? 't' : 'f');
}
code("insert into reel_private.operator_permission values ('finance_reconciler','refund.record')", '23514');
const grant = request('grant', 0, 'safety_reviewer');
code(run(grant), 'PT403'); // No approved policy.
code(run({...grant, role: 'registry_admin'}), 'PT403');
code(run({...grant, targetId: manager.actor}), 'PT403');
code(run({...grant, targetId: id()}), 'PT403');
assert.throws(() => issue(grant, other), /SQLSTATE=PT403/);
code(run(grant, id()), 'PT403');
code(run(grant, issue({...grant, expectedRevision: 1})), 'PT403');
code(run({...grant, reasonCode: 'untrusted_text'}), 'PT422');
code(run({...grant, note: 'untrusted_text'}), 'PT422');
code("select public.operator_session_proof('{}')", 'PT403');
for (const claims of [{aal: 'aal1'}, {aal: null}, {sub: other.user}, {session_id: id()},
  {exp: 0}, {is_anonymous: true}]) {
  assert.throws(() => issue(grant, manager, claims), /SQLSTATE=PT403/);
}
const stale = issue(grant);
sql(`update auth.sessions set aal='aal1' where id='${manager.session}'`);
code(run(grant, stale), 'PT403');
sql(`update auth.sessions set aal='aal2' where id='${manager.session}'`);
sql(`update auth.mfa_factors set status='unverified' where id='${manager.factor}'`);
code(run(grant, stale), 'PT403');
sql(`update auth.mfa_factors set status='verified' where id='${manager.factor}'`);
sql(`update auth.users set banned_until=now()+interval '1 hour' where id='${manager.user}'`);
code(run(grant, stale), 'PT403');
sql(`update auth.users set banned_until=null where id='${manager.user}'`);
sql(`insert into reel_private.revoked_session values ('${manager.session}')`);
code(run(grant, stale), 'PT403');
sql(`delete from reel_private.revoked_session where session_id='${manager.session}'`);
const expired = issue(grant);
sql(`update reel_private.operator_proof set expires_at=now()-interval '1 second'
  where operator_id='${manager.actor}'`);
code(run(grant, expired), 'PT403');
assert.equal(state(), 'active|0|0|1');
console.log('PASS S4-B1 DB: ACL, unapproved roles, escalation, request binding, MFA and expiry');

// Synthetic policy only. Cross-domain pairs are rejected at the table boundary.
code("insert into reel_private.operator_permission values ('safety_reviewer','settlement.review')", '23514');
code("insert into reel_private.operator_permission values ('finance_reconciler','worker.run')", '23514');
sql(`insert into reel_private.operator_permission values
  ('safety_reviewer','report.review'), ('finance_reconciler','reconciliation.resolve')`);
try {
  // Fail at the audit insert, after the domain write and proof consumption.
  sql(`create function reel_private.test_audit_failure() returns trigger
    language plpgsql as $$begin raise sqlstate 'P0001' using message='TEST_FAILURE'; end$$;
    create trigger test_audit_failure before insert on reel_private.audit_log
      for each row execute function reel_private.test_audit_failure()`);
  const attempt = run(grant);
  try {
    code(attempt, 'P0001');
    assert.equal(state(), 'active|0|0|1');
  } finally {
    sql('drop trigger test_audit_failure on reel_private.audit_log; drop function reel_private.test_audit_failure()');
  }
  assert.deepEqual(JSON.parse(sql(attempt)), {result: 'applied', revision: 1});
  code(attempt, 'PT403');
  assert.deepEqual(change(grant), {result: 'applied', revision: 1});
  code(run({...grant, role: 'finance_reconciler'}), 'PT409');
  code(run({...grant, idempotencyKey: id()}), 'PT409');
  assert.equal(state(), 'active|1|1|2');
  assert.equal(sql(`select role_at_action,action,target_kind,reason_code,before_revision,
    after_revision,affected_role,result,operator_id='${manager.actor}',idempotency_key='${grant.idempotencyKey}'
    from reel_private.audit_log where target_id='${target.actor}' and action='registry.grant'`),
    'registry_admin|registry.grant|operator|access_granted|0|1|safety_reviewer|applied|t|t');
  for (const command of ['update reel_private.audit_log set result=\'viewed\'',
    'delete from reel_private.audit_log', 'truncate reel_private.audit_log']) code(command, 'PT403');
  console.log('PASS S4-B1 DB: atomic rollback, append-only log, replay and conflicts');

  const report = {action: 'report.review', targetId: id()};
  const access = proof => `select (reel_private.operator_authorize('${proof}',
    '${JSON.stringify(report)}', '${report.action}')).role_name`;
  const proof = () => issue(report, target);
  assert.equal(sql(access(proof())), 'safety_reviewer');
  assert.throws(() => issue(report, other), /SQLSTATE=PT403/);
  assert.throws(() => issue({...report, action: 'settlement.review'}, target), /SQLSTATE=PT403/);
  const beforePolicyRemoval = proof();
  sql("delete from reel_private.operator_permission where action='report.review'");
  code(access(beforePolicyRemoval), 'PT403');
  sql("insert into reel_private.operator_permission values ('safety_reviewer','report.review')");
  assert.throws(() => issue(grant, target), /SQLSTATE=PT403/);
  const beforeRevoke = proof();
  const revoke = request('revoke', 1, 'safety_reviewer');
  const duplicates = await Promise.all([concurrent(run(revoke)), concurrent(run(revoke))]);
  assert.deepEqual(duplicates.map(value => JSON.parse(value)),
    [{result: 'applied', revision: 2}, {result: 'applied', revision: 2}]);
  code(access(beforeRevoke), 'PT403');
  assert.throws(proof, /SQLSTATE=PT403/);
  assert.equal(state(), 'active|2|0|3');
  const oneProof = run(revoke);
  const attempts = await Promise.all([concurrent(oneProof), concurrent(oneProof)]);
  assert.equal(attempts.filter(value => value.includes('SQLSTATE=PT403')).length, 1);
  assert.equal(attempts.filter(value => value.includes('"revision": 2')).length, 1);
  const race = ['safety_reviewer', 'finance_reconciler'].map(role => request('grant', 2, role));
  const results = await Promise.all(race.map(body => concurrent(run(body))));
  assert.equal(results.filter(value => value.includes('SQLSTATE=PT409')).length, 1);
  assert.equal(results.filter(value => value.includes('"revision": 3')).length, 1);
  assert.equal(state(), 'active|3|1|4');
  const winningRole = race[results.findIndex(value => value.includes('"revision": 3'))].role;
  if (winningRole === 'finance_reconciler') report.action = 'reconciliation.resolve';
  const beforeSuspend = proof();
  change(request('suspend', 3, null));
  assert.throws(proof, /SQLSTATE=PT403/);
  change(request('activate', 4, null));
  code(access(beforeSuspend), 'PT403');
  const replay = run(revoke);
  sql(`select reel_private.operator_revoke_admin('${manager.actor}',gen_random_uuid())`);
  code(replay, 'PT403');
  assert.throws(() => issue(revoke), /SQLSTATE=PT403/);
  assert.equal(state(), 'active|5|1|6');
  console.log('PASS S4-B1 DB: RBAC, revocation, suspension, stale proofs and concurrent CAS');
} finally {
  sql("delete from reel_private.operator_permission where role_name in ('safety_reviewer','finance_reconciler')");
}
