// Local-only real JWT smoke. CLI status is captured, never printed.
import { execFileSync } from 'node:child_process';
import { randomUUID } from 'node:crypto';
import assert from 'node:assert/strict';
const config = JSON.parse(execFileSync('npm', ['exec', '--offline', '--package=supabase@3.5.0', '--', 'supabase', 'status', '-o', 'json'], { encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'] }));
const base = 'http://127.0.0.1:55321';
const anon = config.ANON_KEY;
const privileged = config.SERVICE_ROLE_KEY;
if (!anon || !privileged) throw new Error('Local test keys unavailable');
const email = `synthetic-${randomUUID()}@example.invalid`;
const password = randomUUID();
const call = (path, key, token, body) => fetch(base + path, {
  method: 'POST', redirect: 'error',
  headers: { apikey: key, authorization: 'Bearer ' + token, 'content-type': 'application/json' },
  body: JSON.stringify(body),
});
const rpc = '/rest/v1/rpc/foundation_context';
for (const token of [anon, privileged, 'not-a-jwt']) {
  assert.equal((await call(rpc, anon, token, {})).ok, false, 'forbidden token accepted');
}
const created = await call('/auth/v1/admin/users', privileged, privileged, { email, password, email_confirm: true });
assert.ok(created.ok, 'synthetic admin fixture creation failed');
const signed = await call('/auth/v1/token?grant_type=password', anon, anon, { email, password });
assert.ok(signed.ok, 'synthetic sign-in failed');
const session = await signed.json();
const response = await call(rpc, anon, session.access_token, {});
assert.ok(response.ok, 'valid user token refused');
assert.deepEqual(await response.json(), { data: { authenticated: true } });
console.log('Local JWT role isolation smoke PASS');
