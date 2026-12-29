// Local GoTrue + PostgREST. All credentials and the TOTP seed stay in memory.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {createHmac, randomUUID} from 'node:crypto';
import {changeOperator} from '../operations.ts';

const url = 'http://127.0.0.1:55321';
const config = JSON.parse(execFileSync('npm', [
  'exec', '--offline', '--package=supabase@3.5.0', '--', 'supabase',
  '--workdir', process.cwd(), 'status', '-o', 'json',
], {encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore']}));
assert.equal(config.API_URL, url);
const publicKey = config.PUBLISHABLE_KEY ?? config.ANON_KEY;
const serviceKey = config.SERVICE_ROLE_KEY;
assert.ok(publicKey && serviceKey);

async function post(path, token, body, key = publicKey) {
  return fetch(url + path, {
    method: 'POST', redirect: 'error', signal: AbortSignal.timeout(10000),
    headers: {apikey: key, authorization: 'Bearer ' + token, 'content-type': 'application/json'},
    body: JSON.stringify(body),
  });
}

async function auth(path, token, body, key) {
  const response = await post('/auth/v1/' + path, token, body, key);
  if (!response.ok) {
    const code = (await response.json()).error_code;
    throw new Error('Auth HTTP ' + response.status + ' ' + (/^[a-z_]+$/.test(code) ? code : 'unknown'));
  }
  if (path !== 'logout') return response.json();
}

async function signIn() {
  const credentials = {email: 'synthetic-' + randomUUID() + '@example.invalid', password: randomUUID()};
  await auth('admin/users', serviceKey, {...credentials, email_confirm: true}, serviceKey);
  const session = await auth('token?grant_type=password', publicKey, credentials);
  return {id: session.user.id, token: session.access_token};
}

function totp(seed) {
  const alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';
  const bits = Array.from(seed, c => alphabet.indexOf(c).toString(2).padStart(5, '0')).join('');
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
  return execFileSync('psql', ['-X', '-h', '127.0.0.1', '-p', '55322', '-U', 'postgres',
    '-d', 'postgres', '-v', 'ON_ERROR_STOP=1', '-qAt'], {
    env: {PATH: process.env.PATH, PGPASSWORD: 'postgres', PGSSLMODE: 'disable'},
    input: statement, encoding: 'utf8', stdio: ['pipe', 'pipe', 'ignore'],
  }).trim();
}

const manager = await signIn();
const ordinary = await signIn();
const target = await signIn();
const enroll = (user, admin) => sql(
  "select reel_private.operator_enroll('" + user.id + "', " + admin + ", gen_random_uuid());");
enroll(manager, true);
const request = {
  action: 'registry.suspend', targetId: enroll(target, false), expectedRevision: 0,
  role: null, reasonCode: 'access_suspended', idempotencyKey: randomUUID(),
};
const change = token => changeOperator({url, publicKey, serviceKey}, token, request);
await assert.rejects(change(manager.token), /FORBIDDEN/);
const token = await elevate(manager);
await assert.rejects(change(manager.token), /FORBIDDEN/);
const ordinaryToken = await elevate(ordinary);
const targetToken = await elevate(target);
await assert.rejects(change(ordinaryToken), /FORBIDDEN/);
await assert.rejects(change(targetToken), /FORBIDDEN/);
const proofPath = '/rest/v1/rpc/operator_session_proof';
const mutationPath = '/rest/v1/rpc/ops_operator_change';
for (const action of ['settlement.view', 'settlement.review', 'reconciliation.view',
  'reconciliation.resolve', 'refund.record']) {
  for (const bearer of [token, ordinaryToken, targetToken]) {
    const denied = await post(proofPath, bearer, {p_request: {action, targetId: randomUUID()}});
    assert.equal(denied.status, 403);
  }
}
const proofRequest = {p_request: request};
const mutation = {p_proof: randomUUID(), p_request: request};
assert.equal((await post(proofPath, serviceKey, proofRequest, serviceKey)).status, 403);
assert.equal((await post(mutationPath, token, mutation)).status, 403);
assert.equal((await post(mutationPath, serviceKey, mutation, serviceKey)).status, 403);
const claims = JSON.parse(Buffer.from(token.split('.')[1], 'base64url'));
const forged = token.split('.');
forged[1] = Buffer.from(JSON.stringify({...claims, sub: ordinary.id})).toString('base64url');
assert.equal((await post(proofPath, forged.join('.'), proofRequest)).status, 401);
const result = {result: 'applied', revision: 1};
assert.deepEqual(await change(token), result);
assert.deepEqual(await change(token), result);
await assert.rejects(changeOperator({url, publicKey, serviceKey}, token,
  {...request, expectedRevision: 1}), /IDEMPOTENCY_CONFLICT/);
await assert.rejects(changeOperator({url, publicKey, serviceKey}, token,
  {...request, idempotencyKey: randomUUID()}), /STATE_CONFLICT/);
assert.equal(sql("select count(*) from reel_private.audit_log where target_id='" +
  request.targetId + "' and action='registry.suspend';"), '1');
assert.equal((await post('/rest/v1/rpc/meeting_settlement_review', serviceKey, {
  p_application_id: randomUUID(), p_account_id: randomUUID(), p_verdict: 'attended',
}, serviceKey)).status, 404);
assert.equal((await post('/rest/v1/rpc/payment_reconciliation_open', serviceKey,
  {p_limit: 1}, serviceKey)).status, 404);
// A still-valid JWT and proof cannot replay a receipt after the real
// Auth session expires between proof issuance and the service call.
const issued = await post(proofPath, token, proofRequest);
assert.equal(issued.status, 200);
const proof = await issued.json();
assert.match(claims.session_id, /^[0-9a-f-]{36}$/);
sql("update auth.sessions set not_after = clock_timestamp() - interval '1 second' " +
  "where id = '" + claims.session_id + "'");
assert.equal((await post(mutationPath, serviceKey,
  {p_proof: proof, p_request: request}, serviceKey)).status, 403);
await assert.rejects(change(token), /FORBIDDEN/);
sql("update auth.sessions set not_after = null where id = '" + claims.session_id + "'");
await auth('logout', token, {});
await assert.rejects(change(token), /FORBIDDEN/);
console.log('PASS S4-B1 HTTP: real MFA, forged JWT, role isolation, replay, expiry and logout');
