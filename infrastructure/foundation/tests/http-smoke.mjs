// Local-only real JWT + identity smoke; never print tokens or credentials.
import { execFileSync } from 'node:child_process';
import { randomUUID } from 'node:crypto';
import assert from 'node:assert/strict';
import {fixturePNG} from './png-fixture.mjs';
import { setTimeout as sleep } from 'node:timers/promises';
const config = JSON.parse(execFileSync('npm', ['exec', '--offline', '--package=supabase@3.5.0', '--', 'supabase', '--workdir', process.cwd(), 'status', '-o', 'json'], { encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'] }));
const base = 'http://127.0.0.1:55321';
const anon = config.PUBLISHABLE_KEY ?? config.ANON_KEY;
if (config.API_URL !== base) throw new Error('Unexpected foundation API endpoint');
const privileged = config.SERVICE_ROLE_KEY;
if (!anon || !privileged) throw new Error('Local test keys unavailable');
const call = (path, key, token, body, method = 'POST', headers = {}) => fetch(base + path, {
  method, redirect: 'error',
  headers: { apikey: key, ...(token ? { authorization: 'Bearer ' + token } : {}), 'content-type': 'application/json', ...headers },
  ...(body === undefined ? {} : { body: JSON.stringify(body) }),
});
const rpc = (name, token, body = {}) => call('/rest/v1/rpc/' + name, anon, token, body);
const success = async (res, label) => {
  assert.ok(res.ok, label + ' HTTP ' + res.status);
  return res.json();
};
const reject = async (res, label, status, code) => {
  assert.equal(res.ok, false, label);
  if (status) assert.equal(res.status, status, label);
  if (code) assert.equal((await res.json()).message, code, label);
};
async function createSynthetic() {
  const email = `synthetic-${randomUUID()}@example.invalid`;
  const password = randomUUID();
  const created = await call('/auth/v1/admin/users', privileged, privileged, { email, password, email_confirm: true });
  assert.ok(created.ok, 'synthetic admin fixture creation failed');
  return success(await call('/auth/v1/token?grant_type=password', anon, null, { email, password }), 'real password sign-in');
}
const a = await createSynthetic();
const b = await createSynthetic();
for (const token of [null, privileged, 'not-a-jwt', a.access_token.slice(0,-8) + 'invalidx']) {
  await reject(await rpc('foundation_context', token), 'forbidden token accepted');
  await reject(await rpc('identity_ensure_account', token), 'forbidden account creation');
}
assert.deepEqual(await success(await rpc('foundation_context', a.access_token), 'legacy diagnostic'), { data: { authenticated: true } });
await reject(await rpc('identity_context', a.access_token), 'missing account', 404, 'RESOURCE_NOT_FOUND');
const duplicates = await Promise.all(Array.from({ length: 5 }, async () =>
  (await success(await rpc('identity_ensure_account', a.access_token), 'ensure account')).data));
const aa = duplicates[0];
assert.ok(duplicates.every(c => c.accountId === aa.accountId), 'concurrent ensure duplicated account');
assert.notEqual(aa.accountId, a.user.id, 'Auth ID conflated with domain ID');
assert.equal(aa.authTier, 'authenticated');
assert.equal(aa.profileAllowed, true);
assert.equal(aa.formationAllowed, false);
assert.equal(aa.matchingEligible, false);
const bb = (await success(await rpc('identity_ensure_account', b.access_token), 'B create')).data;
assert.notEqual(aa.accountId, bb.accountId);
const read = async token => (await success(await rpc('identity_context', token), 'self context')).data;
assert.deepEqual(await read(a.access_token), aa);
assert.deepEqual(await read(b.access_token), bb);
await reject(await rpc('identity_context', a.access_token, { account_id: bb.accountId }), 'IDOR RPC input accepted');
await reject(await rpc('identity_ensure_account', a.access_token, { user_id: b.user.id }), 'spoofed actor accepted');
await reject(await call('/rest/v1/user_account?id=eq.' + bb.accountId, anon, a.access_token, undefined, 'GET', { 'Accept-Profile': 'reel_private' }), 'private account read accepted');
await reject(await call('/rest/v1/user_account?id=eq.' + aa.accountId, anon, a.access_token, { pass_status: 'verified' }, 'PATCH', { 'Content-Profile': 'reel_private' }), 'direct verification update accepted');
await reject(await rpc('change_account_guard', a.access_token, { p_account: bb.accountId, p_revoke: false }), 'guard mutation surfaced');
assert.deepEqual(await read(a.access_token), aa);
// Only the disposable local postgres owner can simulate registration or
// verification. No fixture endpoint/function is installed in a migration.
function fixture(account, values, revoked = false) {
  assert.match(account, /^[0-9a-f-]{36}$/);
  assert.ok(['registration_complete=true','pass_status=\'verified\'','face_status=\'verified\'','account_state=\'restricted\'','account_state=\'normal\''].includes(values));
  execFileSync('psql', ['-X','-h','127.0.0.1','-p','55322','-U','postgres','-d','postgres','-v','ON_ERROR_STOP=1','-q'], {
    env: { PATH: process.env.PATH, PGPASSWORD:'postgres', PGCONNECT_TIMEOUT:'5', PGSSLMODE:'disable' },
    input: `begin; select reel_private.change_account_guard('${account}',${revoked}); update reel_private.user_account set ${values} where id='${account}'; commit;`,
    stdio: ['pipe','ignore','ignore'],
  });
}
// Owner decisions add current required consent and real committed photo to
// matching gate; retain the existing independent PASS/face assertions.
for(const policy of ['terms','privacy','location','disclosure']){
 await success(await rpc('policy_consent_record',a.access_token,{p_policy_id:policy,p_version:'local-v1',p_granted:true,p_idempotency_key:randomUUID()}),'consent fixture');
}
const photoId=(await success(await rpc('profile_photo_reserve',a.access_token,{p_idempotency_key:randomUUID()}),'reserve fixture')).data.photoId;
const uploaded=await fetch(base+'/functions/v1/profile-photo?photoId='+photoId,{method:'POST',headers:{apikey:anon,authorization:'Bearer '+a.access_token,'content-type':'image/png'},body:fixturePNG()});
assert.ok(uploaded.ok,'upload fixture HTTP '+uploaded.status);
await success(await rpc('profile_photo_commit',a.access_token,{p_photo_id:photoId,p_idempotency_key:randomUUID()}),'commit fixture');
fixture(aa.accountId, 'registration_complete=true');
let c = await read(a.access_token);
assert.equal(c.authTier, 'user');
assert.equal(c.formationAllowed, true);
assert.equal(c.matchingEligible, false);
assert.deepEqual(c.missingItems, ['PASS_REQUIRED','FACE_VERIFICATION_REQUIRED']);
fixture(aa.accountId, "pass_status='verified'");
c = await read(a.access_token);
assert.equal(c.matchingEligible, false);
assert.deepEqual(c.missingItems, ['FACE_VERIFICATION_REQUIRED']);
fixture(aa.accountId, "face_status='verified'");
assert.equal((await read(a.access_token)).matchingEligible, true);
fixture(aa.accountId, "account_state='restricted'");
assert.equal((await read(a.access_token)).matchingEligible, false);
assert.equal((await read(a.access_token)).formationAllowed, false);
fixture(bb.accountId, "account_state='restricted'", true);
await reject(await rpc('identity_context', b.access_token), 'revoked account accepted', 404, 'RESOURCE_NOT_FOUND');
await reject(await rpc('identity_ensure_account', b.access_token), 'revoked account recreated', 404, 'RESOURCE_NOT_FOUND');
fixture(aa.accountId, "account_state='normal'");
assert.equal((await read(a.access_token)).matchingEligible, true);
const rotated = await success(await call('/auth/v1/token?grant_type=refresh_token', anon, null, { refresh_token: a.refresh_token }), 'real token refresh');
assert.equal((await read(rotated.access_token)).accountId, aa.accountId);
assert.equal(rotated.user.id, a.user.id);
assert.deepEqual(await success(await rpc('identity_end_session', rotated.access_token), 'explicit session revocation'), { data: { revoked: true } });
await reject(await rpc('identity_context', rotated.access_token), 'still-valid but revoked JWT accepted', 401, 'UNAUTHENTICATED');
await reject(await rpc('identity_context', a.access_token), 'old JWT accepted after revoke', 401, 'UNAUTHENTICATED');
assert.ok((await call('/auth/v1/logout?scope=local', anon, rotated.access_token, {})).ok, 'Auth logout failed');
await reject(await call('/auth/v1/token?grant_type=refresh_token', anon, null, { refresh_token: rotated.refresh_token }), 'refresh after logout accepted');

// Wait for an actual provider-issued token to expire, including PostgREST's
// clock tolerance. Short lifetime is in this isolated CLI config only.
const expiring = await createSynthetic();
const ep = (await success(await rpc('identity_ensure_account', expiring.access_token), 'expiring account')).data;
const claims = JSON.parse(Buffer.from(expiring.access_token.split('.')[1], 'base64url'));
const waitMs = Math.max(0, claims.exp * 1000 - Date.now() + 35000);
assert.ok(waitMs < 120000, 'local fixture expiry unexpectedly long');
await sleep(waitMs);
await reject(await rpc('identity_context', expiring.access_token), 'expired JWT accepted', 401);
await reject(await rpc('registration_intent_get', expiring.access_token), 'expired profile JWT accepted', 401);
const renewed = await success(await call('/auth/v1/token?grant_type=refresh_token', anon, null, { refresh_token: expiring.refresh_token }), 'refresh expired JWT');
assert.equal((await read(renewed.access_token)).accountId, ep.accountId);
console.log('Local real JWT, identity isolation, capability, expiry, refresh and logout PASS');
