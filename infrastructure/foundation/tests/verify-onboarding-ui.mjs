// Only read the two disposable UI fixture accounts via real Auth/PostgREST.
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
const base = 'http://127.0.0.1:55321';
assert.equal(process.argv.length, 4);
const fixtures = process.argv.slice(2).map(path => JSON.parse(readFileSync(path, 'utf8')));
assert.notEqual(fixtures[0].email, fixtures[1].email);
async function inspect({email,password,publicKey}) {
  assert.match(email, /^synthetic-[0-9a-f-]+@example\.invalid$/);
  assert.ok(publicKey && password);
  async function request(path, body, token) {
    const res = await fetch(base + path, {
      method: body === undefined ? 'GET' : 'POST', redirect: 'error',
      headers: {apikey:publicKey, ...(token ? {authorization:'Bearer '+token} : {}), 'content-type':'application/json'},
      ...(body === undefined ? {} : {body:JSON.stringify(body)})
    });
    assert.ok(res.ok, path.split('?')[0] + ' HTTP ' + res.status);
    return res;
  }
  const {access_token:token} = await (await request('/auth/v1/token?grant_type=password',{email,password})).json();
  const {data:intent} = await (await request('/rest/v1/rpc/registration_intent_get',{},token)).json();
  if (intent.profile.photoId) {
    const photo = await request('/functions/v1/profile-photo?photoId='+intent.profile.photoId,undefined,token);
    assert.equal(photo.headers.get('content-type')?.split(';')[0], 'image/png');
    assert.ok((await photo.arrayBuffer()).byteLength > 8);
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
assert.equal(b.profile.nickname,null);
assert.equal(b.profile.photoId,null);
console.log('Independent real Auth/PostgREST/Storage UI fixture checkpoints passed');
