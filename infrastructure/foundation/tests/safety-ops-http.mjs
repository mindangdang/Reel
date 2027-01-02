// S4-B3 HTTP transport contract, adapted to the P7 W2 (.048)
// operating policy: report taxonomy (rude/fake/unsafe/spam/other),
// sanction level + reasonCode/reasonDetail, and two-person approval
// for indefinite restriction and manual lift. Real GoTrue aal2
// sessions through operations.ts safetyOperation/accountOperation.
// Synthetic data only; permissions are temporary test rows removed
// in finally.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {createHmac, randomUUID} from 'node:crypto';
import {accountOperation, changeOperator, safetyOperation} from '../operations.ts';

const url = 'http://127.0.0.1:55321';
const config = JSON.parse(execFileSync('npm', [
  'exec', '--offline', '--package=supabase@3.5.0', '--', 'supabase',
  '--workdir', process.cwd(), 'status', '-o', 'json',
], {encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore']}));
assert.equal(config.API_URL, url);
const publicKey = config.PUBLISHABLE_KEY ?? config.ANON_KEY;
const serviceKey = config.SERVICE_ROLE_KEY;
assert.ok(publicKey && serviceKey);
const transport = {url, publicKey, serviceKey};

async function post(path, token, body, key = publicKey) {
  return fetch(url + path, {
    method: 'POST', redirect: 'error', signal: AbortSignal.timeout(10000),
    headers: {apikey: key, authorization: 'Bearer ' + token,
      'content-type': 'application/json'},
    body: JSON.stringify(body),
  });
}
async function auth(path, token, body, key) {
  const response = await post('/auth/v1/' + path, token, body, key);
  if (!response.ok) throw new Error('Auth HTTP ' + response.status);
  if (path !== 'logout') return response.json();
}
async function signIn() {
  const credentials = {email: 'synthetic-' + randomUUID() + '@example.invalid',
    password: randomUUID()};
  await auth('admin/users', serviceKey,
    {...credentials, email_confirm: true}, serviceKey);
  const session = await auth('token?grant_type=password', publicKey, credentials);
  return {id: session.user.id, token: session.access_token};
}
function totp(seed) {
  const alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';
  const bits = Array.from(seed, c => alphabet.indexOf(c).toString(2)
    .padStart(5, '0')).join('');
  const secret = Buffer.from(bits.match(/.{8}/g).map(byte => parseInt(byte, 2)));
  const counter = Buffer.alloc(8);
  counter.writeBigUInt64BE(BigInt(Math.floor(Date.now() / 30000)));
  const hash = createHmac('sha1', secret).update(counter).digest();
  const number = hash.readUInt32BE(hash[19] & 15) & 0x7fffffff;
  return String(number % 1000000).padStart(6, '0');
}
async function elevate(user) {
  const factor = await auth('factors', user.token, {factor_type: 'totp'});
  const path = 'factors/' + factor.id;
  const challenge = await auth(path + '/challenge', user.token, {});
  const verified = await auth(path + '/verify', user.token, {
    challenge_id: challenge.id, code: totp(factor.totp.secret),
  });
  return verified.access_token;
}
function sql(statement) {
  return execFileSync('psql', ['-X', '-h', '127.0.0.1', '-p', '55322',
    '-U', 'postgres', '-d', 'postgres', '-v', 'ON_ERROR_STOP=1', '-qAt'], {
    env: {PATH: process.env.PATH, PGPASSWORD: 'postgres', PGSSLMODE: 'disable'},
    input: statement, encoding: 'utf8', stdio: ['pipe', 'pipe', 'ignore'],
  }).trim();
}

const managerUser = await signIn();
const managerId = sql(
  `select reel_private.operator_enroll('${managerUser.id}', true, gen_random_uuid())`);
assert.ok(managerId);
const managerJwt = await elevate(managerUser);

async function operator(role) {
  const user = await signIn();
  const id = sql(
    `select reel_private.operator_enroll('${user.id}', false, gen_random_uuid())`);
  const jwt = await elevate(user);
  await changeOperator(transport, managerJwt, {
    action: 'registry.grant', targetId: id, role, expectedRevision: 0,
    reasonCode: 'access_granted', idempotencyKey: randomUUID()});
  return {id, jwt, user};
}
function account() {
  const acct = randomUUID();
  sql(`insert into reel_private.account_guard(principal_id) values ('${acct}');
    insert into reel_private.user_account(id,registration_complete)
      values ('${acct}',true)`);
  return acct;
}

assert.equal(sql('select count(*) from reel_private.operator_permission'), '0');
sql(`insert into reel_private.operator_permission values
  ('safety_reviewer','report.view'), ('safety_reviewer','report.review'),
  ('account_admin','account.restrict'), ('account_admin','account.lift')`);
try {
  const reviewer = await operator('safety_reviewer');
  const admin = await operator('account_admin');
  const confirmer = await operator('account_admin');
  const reporter = account();
  const target = account();
  const report = randomUUID();
  sql(`insert into reel_private.safety_report(id,reporter,target,reason_code,statement)
    values ('${report}','${reporter}','${target}','rude','synthetic')`);

  const listBody = {action: 'report.view', operation: 'list',
    state: 'submitted', afterId: null};
  await assert.rejects(safetyOperation(transport, admin.jwt, listBody),
    /FORBIDDEN/);
  await assert.rejects(safetyOperation(transport, reviewer.user.token, listBody),
    /FORBIDDEN/); // aal1 session cannot issue a proof
  let afterId = null;
  let found = null;
  for (let page = 0; page < 40 && !found; page++) {
    const list = await safetyOperation(transport, reviewer.jwt,
      {...listBody, afterId});
    found = list.items.find(item => item.targetId === report) ?? null;
    afterId = list.nextAfterId;
    assert.ok(found || afterId);
  }
  assert.ok(found && !('statement' in found));

  const detail = await safetyOperation(transport, reviewer.jwt, {
    action: 'report.view', operation: 'detail', targetId: report,
    expectedRevision: 1, idempotencyKey: randomUUID(),
    reasonCode: 'report_viewed'});
  assert.equal(detail.statement, 'synthetic');
  assert.deepEqual(await safetyOperation(transport, reviewer.jwt, {
    action: 'report.review', operation: 'assign', targetId: report,
    expectedRevision: 1, idempotencyKey: randomUUID(),
    assigneeId: reviewer.id, reasonCode: 'report_assignment'}),
    {result: 'applied', revision: 2});
  assert.deepEqual(await safetyOperation(transport, reviewer.jwt, {
    action: 'report.review', operation: 'decide', targetId: report,
    expectedRevision: 2, idempotencyKey: randomUUID(),
    decision: 'resolved', reasonCode: 'evidence_confirmed'}),
    {result: 'applied', revision: 3});

  // Indefinite restriction is a two-person action (Q13/OD-A5): the
  // first account_admin proposes, a different account_admin confirms
  // by repeating the exact terms under a new idempotency key.
  const restrictBody = {action: 'account.restrict', operation: 'restrict',
    targetId: target, relatedReportId: report, level: 'indefinite',
    idempotencyKey: randomUUID(), reasonCode: 'harassment',
    reasonDetail: null};
  await assert.rejects(accountOperation(transport, reviewer.jwt, restrictBody),
    /FORBIDDEN/);
  const proposed = await accountOperation(transport, admin.jwt, restrictBody);
  assert.equal(proposed.result, 'proposed');
  assert.equal(proposed.revision, 0);
  assert.equal(proposed.proposal.kind, 'restrict_indefinite');
  assert.equal(proposed.proposal.proposerId, admin.id);
  assert.equal(proposed.proposal.reasonCode, 'harassment');
  assert.equal(proposed.proposal.reasonDetail, null);
  assert.deepEqual(await accountOperation(transport, admin.jwt, restrictBody),
    {result: 'proposed', revision: 0});
  await assert.rejects(accountOperation(transport, admin.jwt,
    {...restrictBody, idempotencyKey: randomUUID()}), /FORBIDDEN/);
  const confirmBody = {...restrictBody, idempotencyKey: randomUUID()};
  const restricted = await accountOperation(transport, confirmer.jwt,
    confirmBody);
  assert.equal(restricted.result, 'applied');
  assert.equal(restricted.revision, 1);
  assert.equal(restricted.restriction.state, 'active');
  assert.equal(restricted.restriction.level, 'indefinite');
  assert.equal(restricted.restriction.expiresAt, null);
  assert.equal(restricted.restriction.reasonCode, 'harassment');
  assert.equal(restricted.restriction.restrictedById, admin.id);
  assert.equal(restricted.restriction.confirmedById, confirmer.id);
  assert.deepEqual(await accountOperation(transport, confirmer.jwt,
    confirmBody), {result: 'applied', revision: 1});
  const status = await accountOperation(transport, admin.jwt, {
    action: 'account.lift', operation: 'status', targetId: target,
    idempotencyKey: randomUUID(), reasonCode: 'account_viewed'});
  assert.equal(status.accountState, 'restricted');
  assert.equal(status.pendingProposal, null);
  // Manual lift is likewise two-person: propose, then confirm.
  const liftBody = {action: 'account.lift', operation: 'lift',
    targetId: target,
    restrictionId: restricted.restriction.restrictionId,
    expectedRevision: 1, idempotencyKey: randomUUID(),
    reasonCode: 'appeal_accepted', reasonDetail: null};
  const liftProposed = await accountOperation(transport, admin.jwt, liftBody);
  assert.equal(liftProposed.result, 'proposed');
  assert.equal(liftProposed.revision, 1);
  assert.equal(liftProposed.proposal.kind, 'lift');
  assert.equal(liftProposed.proposal.proposerId, admin.id);
  assert.deepEqual(await accountOperation(transport, admin.jwt, liftBody),
    {result: 'proposed', revision: 1});
  await assert.rejects(accountOperation(transport, admin.jwt,
    {...liftBody, idempotencyKey: randomUUID()}), /FORBIDDEN/);
  const liftConfirmBody = {...liftBody, idempotencyKey: randomUUID()};
  const lifted = await accountOperation(transport, confirmer.jwt,
    liftConfirmBody);
  assert.equal(lifted.result, 'applied');
  assert.equal(lifted.revision, 2);
  assert.equal(lifted.restriction.state, 'lifted');
  assert.deepEqual(await accountOperation(transport, confirmer.jwt,
    liftConfirmBody), {result: 'applied', revision: 2});
  assert.equal(sql(`select account_state from reel_private.user_account
    where id='${target}'`), 'normal');
  console.log('PASS S4-B3 HTTP: aal2 proof, role isolation, review, two-person indefinite restrict, status, two-person lift, replay');
} finally {
  sql(`delete from reel_private.operator_permission
    where role_name in ('safety_reviewer','account_admin')`);
}
