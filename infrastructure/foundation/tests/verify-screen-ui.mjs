// Independent HTTP checkpoints for run-screen-e2e.sh: after the
// protagonist screen journey, registration must be complete and
// the invite link created on screen must exist as a server batch.
// Synthetic local account only; never prints credentials.
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';

const base = 'http://127.0.0.1:55321';
assert.equal(process.argv.length, 3, 'usage: verify-screen-ui.mjs <accounts.json>');
const {email, password, publicKey} = JSON.parse(readFileSync(process.argv[2], 'utf8'));
assert.match(email, /^synthetic-[0-9a-f-]+@example\.invalid$/);
assert.ok(publicKey && password);

async function request(path, body, token) {
  const res = await fetch(base + path, {
    method: 'POST', redirect: 'error',
    headers: {
      apikey: publicKey, 'content-type': 'application/json',
      ...(token ? {authorization: 'Bearer ' + token} : {}),
    },
    body: JSON.stringify(body),
  });
  assert.ok(res.ok, path.split('?')[0] + ' HTTP ' + res.status);
  return res.json();
}

const {access_token: token} = await request(
  '/auth/v1/token?grant_type=password', {email, password});
assert.ok(token);
try {
  const {data: intent} = await request(
    '/rest/v1/rpc/registration_intent_get', {}, token);
  assert.equal(intent.capability.registrationComplete, true,
    'screen journey must complete registration');
  assert.equal(intent.profile.nickname, 'Synthetic Screen');
  const {data: batches} = await request(
    '/rest/v1/rpc/invite_batches',
    {p_invite_batch_id: null, p_limit: 50}, token);
  assert.ok(Array.isArray(batches.batches) && batches.batches.length >= 1,
    'invite link created on screen must exist as a server batch');
  console.log('Screen journey HTTP checkpoints passed: registration complete, invite batch present');
} finally {
  await request('/rest/v1/rpc/identity_end_session', {}, token)
    .catch(() => {});
}
