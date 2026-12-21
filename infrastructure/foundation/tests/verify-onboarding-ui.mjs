// Verify the disposable UI fixtures via real Auth/PostgREST/Storage.
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
const base = 'http://127.0.0.1:55321';
assert.equal(process.argv.length, 5);
const fixtures = process.argv.slice(2).map(path => JSON.parse(readFileSync(path, 'utf8')));
assert.equal(new Set(fixtures.map(fixture => fixture.email)).size, fixtures.length);
async function inspect({email,password,publicKey}, withdrawn = false) {
  assert.match(email, /^synthetic-[0-9a-f-]+@example\.invalid$/);
  assert.ok(publicKey && password);
  async function request(path, body, token, expected = 200) {
    const res = await fetch(base + path, {
      method: body === undefined ? 'GET' : 'POST', redirect: 'error',
      headers: {apikey:publicKey, ...(token ? {authorization:'Bearer '+token} : {}), 'content-type':'application/json'},
      ...(body === undefined ? {} : {body:JSON.stringify(body)})
    });
    assert.equal(res.status, expected, path.split('?')[0] + ' HTTP ' + res.status);
    return res;
  }
  const {access_token:token} = await (await request('/auth/v1/token?grant_type=password',{email,password})).json();
  if (withdrawn) {
    const {data:status} = await (await request('/rest/v1/rpc/account_status_get', {}, token)).json();
    assert.equal(status.accountState, 'deletion_pending');
    assert.equal(status.deletionRequested, true);
    assert.ok(status.deletionRequestId);
    await request('/rest/v1/rpc/registration_intent_get', {}, token, 404);
    await request('/rest/v1/rpc/identity_end_session', {}, token);
    return;
  }
  const {data:intent} = await (await request('/rest/v1/rpc/registration_intent_get',{},token)).json();
  if (intent.profile.photoId) {
    const photo = await request('/functions/v1/profile-photo?photoId='+intent.profile.photoId,undefined,token);
    assert.equal(photo.headers.get('content-type')?.split(';')[0], 'image/png');
    const png = Buffer.from(await photo.arrayBuffer());
    assert.ok(png.length >= 33 && png.subarray(0, 8).equals(Buffer.from('89504e470d0a1a0a', 'hex')));
    // The runner imports a 2×2 fixture. Reject bundled Simulator photos.
    assert.equal(png.readUInt32BE(16), 2);
    assert.equal(png.readUInt32BE(20), 2);
  }
  await request('/rest/v1/rpc/identity_end_session',{},token);
  return intent;
}
const a = await inspect(fixtures[0]);
assert.equal(a.capability.registrationComplete,true);
assert.equal(a.capability.formationAllowed,true);
assert.equal(a.capability.matchingEligible,false);
assert.equal(a.capability.passStatus,'not_started');
assert.equal(a.capability.faceStatus,'not_started');
assert.deepEqual(a.missingItems,[]);
assert.ok(a.consents.filter(p=>p.required).every(p=>p.granted));
assert.equal(a.profile.nickname,'Synthetic A');
assert.equal(a.profile.intro,'Synthetic local profile');
assert.equal(a.profile.region,'마포구');
assert.deepEqual([...a.profile.interestIds].sort(),['coffee','dessert','food']);
assert.ok(a.profile.photoId);
assert.equal(a.profile.pendingPhotoId,null);
assert.equal(a.profile.age,null);
assert.equal(a.profile.gender,null);
const b = await inspect(fixtures[1]);
assert.notEqual(b.capability.accountId,a.capability.accountId);
assert.equal(b.capability.registrationComplete,false);
assert.ok(b.missingItems.includes('CONSENT_REQUIRED'));
assert.deepEqual(b.consents.filter(policy => policy.granted).map(policy => policy.policyId), ['terms']);
assert.equal(b.profile.nickname,null);
assert.equal(b.profile.photoId,null);
await inspect(fixtures[2], true);
console.log('Independent real Auth/PostgREST/Storage UI fixture checkpoints passed');
