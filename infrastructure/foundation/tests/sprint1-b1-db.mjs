// Sprint 1 B-1 Foundation adapter DB tests (.017): safety fence,
// discovery eligibility projection, multi-photo media slots, inbox
// destination kinds, fail-closed relation extension points and the
// PT -> PP-C error taxonomy mapping. Synthetic accounts only; direct
// SQL fixtures stand in for provider-verified state, exactly like the
// other *-db suites. Runs last in local.sh so its fixtures cannot
// disturb earlier suites' row-count assertions.
import assert from 'node:assert/strict';
import {randomUUID} from 'node:crypto';
import {execFileSync} from 'node:child_process';
import {pgDiagnostic} from './pg-diagnostic.mjs';

const psql = process.env.REEL_TEST_PSQL || 'psql';
const port = process.env.REEL_TEST_PGPORT || '55322';
const database = process.env.REEL_TEST_PGDATABASE || 'postgres';
assert.match(port, /^[0-9]{2,5}$/);
assert.match(database, /^[a-zA-Z0-9_]+$/);
const args = ['-X', '-h', '127.0.0.1', '-p', port, '-U', 'postgres',
  '-d', database, '-v', 'ON_ERROR_STOP=1', '-v', 'VERBOSITY=verbose', '-qAt'];
const env = {
  PATH: process.env.PATH,
  PGPASSWORD: 'postgres',
  PGCONNECT_TIMEOUT: '5', PGSSLMODE: 'disable',
  PGOPTIONS: '-c statement_timeout=15000',
};
function run(input, stage = 'statement') {
  try {
    return execFileSync(psql, args, {
      env, input, encoding: 'utf8',
      stdio: ['pipe', 'pipe', 'pipe'], timeout: 20000,
    }).trim();
  } catch (error) {
    throw new Error(pgDiagnostic(stage, error.stderr, error.code));
  }
}
const sql = statement => run(statement + ';\n');
const scalar = sql;
const bool = statement => scalar(statement) === 't';
const json = statement => JSON.parse(scalar(statement));
const uuid = value => {
  assert.match(value, /^[0-9a-f-]{36}$/);
  return `'${value}'::uuid`;
};
let passed = 0;
const check = (name, action) => {
  action();
  passed += 1;
  console.log('PASS sprint1-b1: ' + name);
};

// Fixture account with provider-verified state written directly, the
// same boundary the other DB suites use. Photos get attested storage
// objects so media_photo_valid exercises the real predicate.
function makeAccount({
  age = 25, gender = 'female', pass = 'verified', face = 'verified',
  disclosure = true, state = 'normal', registered = true,
  photos = [{kind: 'REAL', sort: 0, state: 'active'}],
} = {}) {
  const id = randomUUID();
  sql(`insert into reel_private.account_guard(principal_id)
       values (${uuid(id)})`);
  sql(`insert into reel_private.user_account(
         id, registration_complete, pass_status, face_status,
         account_state, verified_age, verified_gender)
       values (${uuid(id)}, ${registered}, '${pass}', '${face}',
         '${state}', ${age === null ? 'null' : age},
         ${gender === null ? 'null' : `'${gender}'`})`);
  sql(`insert into reel_private.profile(
         account_id, nickname, candidate_photo_disclosure)
       values (${uuid(id)}, 'b1-fixture', ${disclosure})`);
  sql(`insert into reel_private.consent_record(
         account_id, policy_id, version, granted)
       select ${uuid(id)}, policy_id, version, true
       from reel_private.policy_version where active and required`);
  const photoIds = photos.map(photo => addPhoto(id, photo));
  return {id, photoIds};
}
function addPhoto(accountId, {kind = 'REAL', sort = 0, state = 'active'} = {}) {
  const photoId = randomUUID();
  const objectId = randomUUID();
  const objectName = `${accountId}/${photoId}.png`;
  sql(`insert into storage.objects(id, bucket_id, name, version, metadata)
       values (${uuid(objectId)}, 'reel-profile-photos', '${objectName}',
         'v1', '{"size": 128, "mimetype": "image/png"}'::jsonb)`);
  sql(`insert into reel_private.media_asset(
         id, account_id, state, photo_kind, sort_order,
         attested_object_id, attested_version, attested_size)
       values (${uuid(photoId)}, ${uuid(accountId)}, '${state}',
         '${kind}', ${sort}, ${uuid(objectId)}, 'v1', 128)`);
  return photoId;
}
const fence = id => Number(scalar(
  `select coalesce((select fence_version from reel_private.account_fence
   where principal_id = ${uuid(id)}), 0)`));
const eligibility = id => json(
  `select reel_private.discovery_eligibility(${uuid(id)})`);

const eligible = makeAccount();
const peer = makeAccount({gender: 'male'});

check('bump advances sorted set once each from fixture baseline', () => {
  // Fixture writes (profile/consent/media inserts) already advanced
  // the fence; assertions are relative to that baseline.
  const base = [fence(eligible.id), fence(peer.id)];
  sql(`select reel_private.bump_safety_fence(
         array[${uuid(peer.id)}, ${uuid(eligible.id)}, ${uuid(peer.id)}])`);
  assert.equal(fence(eligible.id), base[0] + 1);
  assert.equal(fence(peer.id), base[1] + 1);
  assert.equal(bool(`select reel_private.safety_fence_current(
    ${uuid(eligible.id)}, ${base[0] + 1})`), true);
  assert.equal(bool(`select reel_private.safety_fence_current(
    ${uuid(eligible.id)}, ${base[0]})`), false);
  assert.equal(bool(`select reel_private.safety_fence_current(
    ${uuid(eligible.id)}, null)`), false);
  assert.equal(bool(`select reel_private.safety_fence_current(
    ${uuid(randomUUID())}, 0)`), false);
});

check('block insert and delete bump both parties in the same TX', () => {
  const before = [fence(eligible.id), fence(peer.id)];
  sql(`insert into reel_private.formation_block(blocker, blocked)
       values (${uuid(eligible.id)}, ${uuid(peer.id)})`);
  assert.equal(fence(eligible.id), before[0] + 1);
  assert.equal(fence(peer.id), before[1] + 1);
  // Duplicate block inserts no row and bumps nothing.
  sql(`insert into reel_private.formation_block(blocker, blocked)
       values (${uuid(eligible.id)}, ${uuid(peer.id)})
       on conflict do nothing`);
  assert.equal(fence(eligible.id), before[0] + 1);
  assert.equal(bool(`select reel_private.discovery_pair_excluded(
    ${uuid(eligible.id)}, ${uuid(peer.id)})`), true);
  assert.equal(bool(`select reel_private.discovery_pair_excluded(
    ${uuid(peer.id)}, ${uuid(eligible.id)})`), true);
  sql(`delete from reel_private.formation_block
       where blocker = ${uuid(eligible.id)}
         and blocked = ${uuid(peer.id)}`);
  assert.equal(fence(eligible.id), before[0] + 2);
  assert.equal(fence(peer.id), before[1] + 2);
  assert.equal(bool(`select reel_private.discovery_pair_excluded(
    ${uuid(eligible.id)}, ${uuid(peer.id)})`), false);
  assert.equal(bool(`select reel_private.discovery_pair_excluded(
    ${uuid(eligible.id)}, ${uuid(eligible.id)})`), true);
});

check('photo disclosure change bumps fence, same value does not', () => {
  const before = fence(eligible.id);
  sql(`update reel_private.profile set candidate_photo_disclosure = true
       where account_id = ${uuid(eligible.id)}`);
  assert.equal(fence(eligible.id), before);
  sql(`update reel_private.profile set candidate_photo_disclosure = false
       where account_id = ${uuid(eligible.id)}`);
  assert.equal(fence(eligible.id), before + 1);
  assert.deepEqual(eligibility(eligible.id).reasons,
    ['PHOTO_DISCLOSURE_OFF']);
  sql(`update reel_private.profile set candidate_photo_disclosure = true
       where account_id = ${uuid(eligible.id)}`);
  assert.equal(fence(eligible.id), before + 2);
});

check('account eligibility transitions bump fence', () => {
  const before = fence(peer.id);
  sql(`update reel_private.user_account set account_state = 'restricted'
       where id = ${uuid(peer.id)}`);
  assert.equal(fence(peer.id), before + 1);
  assert.deepEqual(eligibility(peer.id).reasons, ['ACCOUNT_RESTRICTED']);
  sql(`update reel_private.user_account set account_state = 'normal'
       where id = ${uuid(peer.id)}`);
  assert.equal(fence(peer.id), before + 2);
});

check('fully verified adult with real photo is discovery eligible', () => {
  assert.deepEqual(eligibility(eligible.id),
    {eligible: true, reasons: []});
  const capability = json(
    `select reel_private.account_capability(${uuid(eligible.id)})`);
  assert.equal(capability.discoveryEligible, true);
  assert.deepEqual(capability.discoveryMissingItems, []);
  assert.equal(capability.matchingEligible, true);
});

check('eligibility reason codes separate each failing gate', () => {
  const underage = makeAccount({age: 18});
  assert.deepEqual(eligibility(underage.id).reasons, ['UNDERAGE']);
  const ageUnknown = makeAccount({age: null, gender: null});
  assert.deepEqual(eligibility(ageUnknown.id).reasons,
    ['AGE_UNVERIFIED', 'GENDER_UNVERIFIED']);
  const genderUnknown = makeAccount({gender: null});
  assert.deepEqual(eligibility(genderUnknown.id).reasons,
    ['GENDER_UNVERIFIED']);
  const exactly19 = makeAccount({age: 19});
  assert.deepEqual(eligibility(exactly19.id),
    {eligible: true, reasons: []});
  const noConsent = makeAccount();
  sql(`delete from reel_private.consent_record
       where account_id = ${uuid(noConsent.id)}`);
  assert.deepEqual(eligibility(noConsent.id).reasons, ['CONSENT_REQUIRED']);
  const noPass = makeAccount({pass: 'pending', age: null, gender: null});
  assert.deepEqual(eligibility(noPass.id).reasons, ['PASS_REQUIRED']);
  const noFace = makeAccount({face: 'pending'});
  assert.deepEqual(eligibility(noFace.id).reasons,
    ['FACE_VERIFICATION_REQUIRED']);
  const missing = eligibility(randomUUID());
  assert.deepEqual(missing, {eligible: false,
    reasons: ['ACCOUNT_NOT_FOUND']});
});

check('AI-only photo never satisfies real-photo eligibility', () => {
  const aiOnly = makeAccount({
    photos: [{kind: 'AI_GENERATED', sort: 0, state: 'active'}]});
  assert.deepEqual(eligibility(aiOnly.id).reasons, ['REAL_PHOTO_REQUIRED']);
  const capability = json(
    `select reel_private.account_capability(${uuid(aiOnly.id)})`);
  assert.equal(capability.discoveryEligible, false);
  assert.equal(capability.matchingEligible, false);
  // Adding a real photo in another slot restores eligibility while
  // the labelled AI photo stays as an additional photo.
  addPhoto(aiOnly.id, {kind: 'REAL', sort: 1, state: 'active'});
  assert.deepEqual(eligibility(aiOnly.id), {eligible: true, reasons: []});
  const profile = json(
    `select reel_private.profile_data(${uuid(aiOnly.id)})`);
  assert.equal(profile.photos.length, 2);
  assert.deepEqual(profile.photos.map(p => p.photoKind),
    ['AI_GENERATED', 'REAL']);
  assert.equal(profile.photoId, profile.photos[1].photoId);
});

check('media slots allow multi-photo and reject slot collisions', () => {
  const multi = makeAccount({photos: [
    {kind: 'REAL', sort: 0, state: 'active'},
    {kind: 'REAL', sort: 1, state: 'active'},
    {kind: 'AI_GENERATED', sort: 2, state: 'active'},
  ]});
  assert.equal(Number(scalar(
    `select count(*) from reel_private.media_asset
     where account_id = ${uuid(multi.id)} and state = 'active'`)), 3);
  // A pending replacement may target an occupied active slot.
  addPhoto(multi.id, {kind: 'REAL', sort: 0, state: 'pending'});
  assert.throws(() => addPhoto(multi.id,
    {kind: 'REAL', sort: 0, state: 'pending'}), /SQLSTATE=23505/);
  assert.throws(() => addPhoto(multi.id,
    {kind: 'REAL', sort: 1, state: 'active'}), /SQLSTATE=23505/);
  assert.throws(() => sql(
    `insert into reel_private.media_asset(account_id, photo_kind)
     values (${uuid(multi.id)}, 'FILTERED')`), /SQLSTATE=23514/);
  const profile = json(
    `select reel_private.profile_data(${uuid(multi.id)})`);
  assert.equal(profile.photos.length, 3);
  assert.ok(profile.pendingPhotoId);
});

check('inbox accepts Sprint 1 kinds but listing fails closed', () => {
  const eventId = randomUUID();
  const destinationId = randomUUID();
  sql(`insert into reel_private.outbox(
         id, event_type, aggregate_id, revision, recipient, recipient_epoch)
       values (${uuid(eventId)}, 'sprint1.application.received',
         ${uuid(destinationId)}, 0, ${uuid(eligible.id)},
         (select epoch from reel_private.account_guard
          where principal_id = ${uuid(eligible.id)}))`);
  assert.equal(bool(`select reel_private.inbox_project(
    ${uuid(eventId)}, ${uuid(eligible.id)}, 'application',
    ${uuid(destinationId)})`), true);
  // Unwired Sprint 1 relation: never listable, no existence oracle.
  assert.equal(bool(`select reel_private.formation_inbox_relation(
    ${uuid(eligible.id)}, 'application', ${uuid(destinationId)},
    ${uuid(eventId)})`), false);
  assert.equal(bool(`select reel_private.sprint1_inbox_relation(
    ${uuid(eligible.id)}, 'application', ${uuid(destinationId)},
    ${uuid(eventId)})`), false);
  assert.throws(() => sql(
    `insert into reel_private.local_inbox(
       event_id, recipient, recipient_epoch, destination_kind,
       destination_id)
     values (${uuid(randomUUID())}, ${uuid(eligible.id)}, 0,
       'bogus', ${uuid(destinationId)})`), /SQLSTATE=235(03|14)/);
  assert.equal(bool(`select reel_private.inbox_project(
    ${uuid(eventId)}, ${uuid(eligible.id)}, 'bogus',
    ${uuid(destinationId)})`), false);
});

check('safety context extension fails closed for unwired contexts', () => {
  for (const kind of ['application', 'plan', 'meeting', 'bogus']) {
    assert.equal(bool(`select reel_private.safety_context_authorized(
      ${uuid(eligible.id)}, ${uuid(peer.id)}, '${kind}',
      ${uuid(randomUUID())})`), false);
  }
  assert.equal(bool(`select reel_private.safety_context_authorized(
    ${uuid(eligible.id)}, ${uuid(eligible.id)}, 'team', null)`), false);
  assert.equal(bool(`select reel_private.safety_context_authorized(
    ${uuid(eligible.id)}, ${uuid(randomUUID())}, 'team', null)`), false);
});

check('error taxonomy maps PT pairs to PP-C codes', () => {
  const cases = [
    ['PT401', 'UNAUTHENTICATED', 'UNAUTHENTICATED'],
    ['PT403', 'PASS_REQUIRED', 'FORBIDDEN'],
    ['PT404', 'RESOURCE_NOT_FOUND', 'NOT_FOUND'],
    ['PT409', 'VERSION_CONFLICT', 'STATE_CONFLICT'],
    ['PT409', 'RESERVATION_CONFLICT', 'RESERVATION_CONFLICT'],
    ['PT409', 'TEAM_LIMIT_REACHED', 'QUOTA_EXCEEDED'],
    ['PT422', 'VALIDATION_FAILED', 'VALIDATION'],
    ['PT422', 'IDEMPOTENCY_KEY_CONFLICT', 'IDEMPOTENCY_CONFLICT'],
    ['PT429', 'RATE_LIMITED', 'RATE_LIMITED'],
    ['PT503', 'PROVIDER_UNAVAILABLE', 'PROVIDER_UNKNOWN'],
    ['PT403', 'PHOTO_REAUTH_REQUIRED', 'FORBIDDEN'],
    ['PT403', 'REAUTHENTICATION_REQUIRED', 'FORBIDDEN'],
    ['PT409', 'CONSENT_VERSION_STALE', 'STATE_CONFLICT'],
    ['PT409', 'DEMOGRAPHICS_CHANGE_PENDING', 'STATE_CONFLICT'],
    ['PT409', 'TERMS_CHANGED', 'STATE_CONFLICT'],
  ];
  for (const [state, message, expected] of cases) {
    assert.equal(scalar(`select reel_private.pp_c_error_code(
      '${state}', '${message}')`), expected);
  }
  assert.equal(scalar(`select coalesce(
    reel_private.pp_c_error_code('PT499', 'NOPE'), 'null')`), 'null');
});

check('adapter objects stay private to client roles', () => {
  for (const fn of [
    'reel_private.bump_safety_fence(uuid[])',
    'reel_private.discovery_eligibility(uuid)',
    'reel_private.discovery_eligible(uuid)',
    'reel_private.safety_context_authorized(uuid,uuid,text,uuid)',
    'reel_private.sprint1_inbox_relation(uuid,text,uuid,uuid)',
    'reel_private.pp_c_error_code(text,text)',
    'reel_private.safety_fence_version(uuid)',
    'reel_private.safety_fence_current(uuid,bigint)',
    'reel_private.media_photo_valid(uuid)',
    'reel_private.has_valid_real_profile_photo(uuid)',
    'reel_private.discovery_pair_excluded(uuid,uuid)',
  ]) {
    assert.equal(bool(`select has_function_privilege(
      'authenticated', '${fn}', 'EXECUTE')`), false, fn);
    assert.equal(bool(`select has_function_privilege(
      'anon', '${fn}', 'EXECUTE')`), false, fn);
    assert.equal(bool(`select has_function_privilege(
      'service_role', '${fn}', 'EXECUTE')`), false, fn);
  }
  assert.equal(bool(`select has_table_privilege(
    'authenticated', 'reel_private.error_taxonomy', 'SELECT')`), false);
  assert.equal(bool(`select relrowsecurity from pg_class
    where oid = 'reel_private.error_taxonomy'::regclass`), true);
  assert.equal(bool(`select has_table_privilege(
    'authenticated', 'reel_private.account_fence', 'SELECT')`), false);
  assert.equal(bool(`select relrowsecurity from pg_class
    where oid = 'reel_private.account_fence'::regclass`), true);
});


check('media and consent changes bump fence', () => {
  const account = makeAccount();
  const before = fence(account.id);
  sql(`update reel_private.media_asset set state = 'retired'
       where id = ${uuid(account.photoIds[0])}`);
  assert.equal(fence(account.id), before + 1);
  assert.deepEqual(eligibility(account.id).reasons, ['REAL_PHOTO_REQUIRED']);
  sql(`insert into reel_private.consent_record(
         account_id, policy_id, version, granted)
       select ${uuid(account.id)}, policy_id, version, true
       from reel_private.policy_version
       where active and required limit 1`);
  assert.equal(fence(account.id), before + 2);
});

check('candidate summary shows first valid REAL photo only', () => {
  const account = makeAccount({photos: [
    {kind: 'AI_GENERATED', sort: 0, state: 'active'},
    {kind: 'REAL', sort: 1, state: 'active'},
  ]});
  const summary = json(`select reel_private.formation_profile_summary(
    ${uuid(peer.id)}, ${uuid(account.id)}, 'waiting')`);
  assert.equal(summary.photoRef, account.photoIds[1]);
  const aiOnly = makeAccount({
    photos: [{kind: 'AI_GENERATED', sort: 0, state: 'active'}]});
  const aiSummary = json(`select reel_private.formation_profile_summary(
    ${uuid(peer.id)}, ${uuid(aiOnly.id)}, 'waiting')`);
  assert.equal(aiSummary.photoRef, null);
  assert.equal(bool(`select reel_private.has_valid_profile_photo(
    ${uuid(aiOnly.id)})`), false);
});

// Regression (foundation CI deadlock): profile writers hold the guard
// row FOR SHARE, then serialize on the profile advisory lock, then a
// consent insert bumps the fence. The bump must not UPDATE the guard
// row, or it deadlocks against the queued writer's share lock.
{
  const {spawn} = await import('node:child_process');
  const account = makeAccount();
  const session = (body) => new Promise((resolve) => {
    const child = spawn(psql, args, {env});
    let out = '';
    child.stdout.on('data', (d) => { out += d; });
    child.stderr.on('data', (d) => { out += d; });
    child.on('close', (code) => resolve({code, out}));
    child.stdin.end(body);
  });
  const writer = (sleep) => `
    begin;
    select 1 from reel_private.account_guard
      where principal_id = ${uuid(account.id)} for share;
    select pg_advisory_xact_lock(
      hashtextextended('profile:${account.id}', 0));
    select pg_sleep(${sleep});
    insert into reel_private.consent_record(
        account_id, policy_id, version, granted)
      select ${uuid(account.id)}, policy_id, version, true
      from reel_private.policy_version
      where active and required limit 1;
    commit;`;
  const first = session(writer(2));
  await new Promise((r) => setTimeout(r, 500));
  const second = session(writer(0));
  const [a, b] = await Promise.all([first, second]);
  assert.equal(a.code, 0, a.out);
  assert.equal(b.code, 0, b.out);
  passed += 1;
  console.log('PASS sprint1-b1: concurrent profile writers do not deadlock on fence bump');
}

console.log(`Sprint 1 B-1 foundation adapter DB PASS (${passed} checks)`);
