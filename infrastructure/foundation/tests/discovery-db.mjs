// Sprint 1 B-3 Discovery / photo backend DB tests (.019): hard
// filters, mutual gender filter, AI-only exclusion, withdrawal
// revocation, signed keyset cursor, p_filter narrowing, ranking
// determinism and existence hiding. Synthetic accounts only; direct
// SQL fixtures stand in for provider-verified state, exactly like
// the other *-db suites. Runs after plan-db in local.sh.
import assert from 'node:assert/strict';
import {randomUUID} from 'node:crypto';
import {execFileSync} from 'node:child_process';
import {pgDiagnostic} from './pg-diagnostic.mjs';

const psql = process.env.REEL_TEST_PSQL || 'psql';
const host = process.env.REEL_TEST_PGHOST || '127.0.0.1';
const port = process.env.REEL_TEST_PGPORT || '55322';
const database = process.env.REEL_TEST_PGDATABASE || 'postgres';
assert.match(port, /^[0-9]{2,5}$/);
assert.match(database, /^[a-zA-Z0-9_]+$/);
const args = ['-X', '-h', host, '-p', port, '-U', 'postgres',
  '-d', database, '-v', 'ON_ERROR_STOP=1', '-v', 'VERBOSITY=verbose', '-qAt'];
const env = {
  PATH: process.env.PATH,
  PGPASSWORD: process.env.REEL_TEST_PGPASSWORD || 'postgres',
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
const uuid = value => {
  assert.match(value, /^[0-9a-f-]{36}$/);
  return `'${value}'::uuid`;
};
let passed = 0;
const check = (name, action) => {
  action();
  passed += 1;
  console.log('PASS discovery: ' + name);
};

function addPhoto(accountId, {kind = 'REAL', sort = 0, state = 'active'} = {}) {
  const photoId = randomUUID();
  const objectId = randomUUID();
  sql(`insert into storage.objects(id, bucket_id, name, version, metadata)
       values (${uuid(objectId)}, 'reel-profile-photos',
         '${accountId}/${photoId}.png', 'v1',
         '{"size": 128, "mimetype": "image/png"}'::jsonb)`);
  sql(`insert into reel_private.media_asset(
         id, account_id, state, photo_kind, sort_order,
         attested_object_id, attested_version, attested_size)
       values (${uuid(photoId)}, ${uuid(accountId)}, '${state}',
         '${kind}', ${sort}, ${uuid(objectId)}, 'v1', 128)`);
  return photoId;
}

function makeAccount({
  gender = 'female', age = 25, pass = 'verified', face = 'verified',
  disclosure = true, state = 'normal', registered = true,
  photos = [{kind: 'REAL', sort: 0}],
} = {}) {
  const id = randomUUID();
  const authId = randomUUID();
  const sessionId = randomUUID();
  sql(`insert into auth.users(id) values (${uuid(authId)})`);
  sql(`insert into auth.sessions(id, user_id)
       values (${uuid(sessionId)}, ${uuid(authId)})`);
  sql(`insert into reel_private.account_guard(principal_id)
       values (${uuid(id)})`);
  sql(`insert into reel_private.user_account(
         id, registration_complete, pass_status, face_status,
         account_state, verified_age, verified_gender)
       values (${uuid(id)}, ${registered}, '${pass}', '${face}',
         '${state}', ${age === null ? 'null' : age},
         ${gender === null ? 'null' : `'${gender}'`})`);
  sql(`insert into reel_private.auth_identity(auth_user_id, account_id)
       values (${uuid(authId)}, ${uuid(id)})`);
  sql(`insert into reel_private.profile(
         account_id, nickname, candidate_photo_disclosure)
       values (${uuid(id)}, 'disc-fixture', ${disclosure})`);
  sql(`insert into reel_private.consent_record(
         account_id, policy_id, version, granted)
       select ${uuid(id)}, policy_id, version, true
       from reel_private.policy_version where active and required`);
  const photoIds = photos.map(photo => addPhoto(id, photo));
  return {id, authId, sessionId, photoIds};
}

function makeTeam(a, b) {
  const teamId = randomUUID();
  const batchId = randomUUID();
  const invitationId = randomUUID();
  const acceptanceId = randomUUID();
  const [low, high] = [a.id, b.id].sort();
  sql(`begin;
    insert into reel_private.invite_batch(id, inviter, kind)
      values (${uuid(batchId)}, ${uuid(a.id)}, 'link');
    insert into reel_private.invitation_token(
        invitation_id, issuer, digest, expires_at)
      values (${uuid(invitationId)}, ${uuid(a.id)},
        extensions.digest(convert_to('${invitationId}', 'UTF8'), 'sha256'),
        clock_timestamp() + interval '1 day');
    insert into reel_private.invitation(
        id, batch_id, inviter, kind, channel, state, expires_at)
      values (${uuid(invitationId)}, ${uuid(batchId)}, ${uuid(a.id)},
        'link', 'link_share', 'open',
        clock_timestamp() + interval '1 day');
    insert into reel_private.invite_acceptance(
        id, batch_id, invitation_id, inviter, accepter, state,
        wait_expires_at)
      values (${uuid(acceptanceId)}, ${uuid(batchId)},
        ${uuid(invitationId)}, ${uuid(a.id)}, ${uuid(b.id)}, 'waiting',
        clock_timestamp() + interval '7 days');
    update reel_private.invitation
      set state = 'accepted', acceptance_id = ${uuid(acceptanceId)}
      where id = ${uuid(invitationId)};
    insert into reel_private.team(
        id, inviter, accepter, account_low, account_high,
        source_batch_id, source_acceptance_id)
      values (${uuid(teamId)}, ${uuid(a.id)}, ${uuid(b.id)},
        ${uuid(low)}, ${uuid(high)}, ${uuid(batchId)},
        ${uuid(acceptanceId)});
    update reel_private.invite_acceptance
      set state = 'selected', selected_team_id = ${uuid(teamId)}
      where id = ${uuid(acceptanceId)};
    insert into reel_private.formation_active_team_pair(
        account_low, account_high, team_id)
      values (${uuid(low)}, ${uuid(high)}, ${uuid(teamId)});
    commit`);
  return teamId;
}

function actorSql(account, expression) {
  return `begin; set local role authenticated;
    select set_config('request.jwt.claim.sub', '${account.authId}', true);
    select set_config('request.jwt.claim.role', 'authenticated', true);
    select set_config('request.jwt.claims', jsonb_build_object(
      'sub', '${account.authId}', 'session_id', '${account.sessionId}',
      'role', 'authenticated', 'is_anonymous', false)::text, true);
    select ${expression}; commit;`;
}
const call = (account, expression) =>
  JSON.parse(run(actorSql(account, expression)).split('\n')
    .filter(line => line.startsWith('{')).pop());
function callError(account, expression) {
  try {
    run(actorSql(account, expression));
  } catch (error) {
    return error.message;
  }
  assert.fail('expected RPC error: ' + expression);
}

const day = 24 * 3600 * 1000;
const hour = 3600 * 1000;
const iso = offsetMs => new Date(Date.now() + offsetMs).toISOString();
const starts = iso(2 * day);
const ends = iso(2 * day + 3 * hour);

function publishPlan(teamId, a, b, overrides = {}) {
  const o = {
    codes: `array['coffee']`, starts, ends,
    region: `'마포구'`, anywhere: 'false', gender: 'null', ...overrides,
  };
  const draft = call(a, `public.plan_create(${uuid(teamId)}, ${o.codes},
    '${o.starts}'::timestamptz, '${o.ends}'::timestamptz,
    ${o.region}, ${o.anywhere}, ${o.gender}::jsonb,
    ${uuid(randomUUID())})`).data;
  call(a, `public.plan_publish(${uuid(draft.planId)},
    ${uuid(draft.version.versionId)}, ${uuid(randomUUID())})`);
  const live = call(b, `public.plan_approve(${uuid(draft.planId)},
    ${uuid(draft.version.versionId)}, ${uuid(randomUUID())})`).data;
  assert.equal(live.status, 'published');
  return live;
}
const list = (account, basisPlanId, {cursor = null, limit = 20,
  filter = null} = {}) => call(account,
  `public.discovery_list(${uuid(basisPlanId)},
    ${cursor === null ? 'null' : `'${cursor}'`}, ${limit},
    ${filter === null ? 'null' : `'${JSON.stringify(filter)}'`}::jsonb)`).data;
const cardIds = data => data.cards.map(card => card.planId);

// Basis team: female + male, no gender restriction.
const a = makeAccount({gender: 'female'});
const b = makeAccount({gender: 'male'});
const basisTeam = makeTeam(a, b);
const basis = publishPlan(basisTeam, a, b, {
  codes: `array['coffee','walk','picnic']`,
});
const ownOther = publishPlan(basisTeam, a, b, {
  codes: `array['meal']`,
});

// Candidate 1: female + female, same region/time, REAL + AI photos.
const c1 = makeAccount({gender: 'female', photos: [
  {kind: 'REAL', sort: 0}, {kind: 'AI_GENERATED', sort: 1}]});
const c2 = makeAccount({gender: 'female', age: 27});
const candTeam1 = makeTeam(c1, c2);
sql(`insert into reel_private.team_profile(
       team_id, name, intro, revision, updated_by)
     values (${uuid(candTeam1)}, '후보팀', '커피 좋아해요', 1,
       ${uuid(c1.id)})`);
sql(`insert into reel_private.user_interest(account_id, interest_id)
     values (${uuid(c1.id)}, 'film'), (${uuid(c1.id)}, 'coffee')`);
const cand1 = publishPlan(candTeam1, c1, c2);

// Candidate 2: male + male, anywhere, shorter overlap, walk only.
const d1 = makeAccount({gender: 'male'});
const d2 = makeAccount({gender: 'male'});
const candTeam2 = makeTeam(d1, d2);
const cand2 = publishPlan(candTeam2, d1, d2, {
  codes: `array['walk']`, region: 'null', anywhere: 'true',
  starts: iso(2 * day + hour), ends: iso(2 * day + 3 * hour),
});

// Candidate 3: gender condition rejects the basis composition.
const e1 = makeAccount({gender: 'female'});
const e2 = makeAccount({gender: 'female'});
const candTeam3 = makeTeam(e1, e2);
const cand3 = publishPlan(candTeam3, e1, e2, {
  gender: `'{"allowedCompositions":[["female","female"]]}'`,
});

check('card DTO, ranking order and terms preview', () => {
  const data = list(a, basis.planId);
  assert.equal(data.eligibility.eligible, true);
  assert.deepEqual(cardIds(data), [cand1.planId, cand2.planId]);
  assert.equal(data.nextCursor, null);
  const card = data.cards[0];
  assert.equal(card.teamId, candTeam1);
  assert.equal(card.regionCode, '마포구');
  assert.equal(card.teamIntro, '커피 좋아해요');
  assert.equal(card.members.length, 2);
  assert.deepEqual(card.members[0].interestIds, ['coffee', 'film']);
  assert.deepEqual(card.members[0].photos.map(p => p.photoKind),
    ['REAL', 'AI_GENERATED']);
  assert.equal(card.members[0].verifiedGender, 'female');
  assert.equal(card.termsPreview.regionCode, '마포구');
  assert.deepEqual(card.termsPreview.activityCodes, ['coffee']);
  assert.match(card.termsPreview.termsDigest, /^[0-9a-f]{64}$/);
  const direct = JSON.parse(scalar(
    `select reel_private.meeting_terms(
       (select current_version_id from reel_private.plan
        where id = ${uuid(basis.planId)}),
       (select current_version_id from reel_private.plan
        where id = ${uuid(cand1.planId)}))`));
  assert.equal(card.termsPreview.termsDigest, direct.termsDigest);
  // No opponent accountId and no score anywhere in the payload.
  const raw = JSON.stringify(data);
  assert.ok(!raw.includes(c1.id) && !raw.includes(c2.id));
  assert.ok(!raw.includes('score'));
  // Deterministic: identical repeat call, identical order.
  assert.deepEqual(cardIds(list(a, basis.planId)), cardIds(data));
  // Own team's other published Plan and the gender-rejecting
  // candidate never appear.
  assert.ok(!cardIds(data).includes(ownOther.planId));
  assert.ok(!cardIds(data).includes(cand3.planId));
});

check('basis gender condition is a mutual hard filter', () => {
  const restricted = publishPlan(basisTeam, a, b, {
    gender: `'{"allowedCompositions":[["female","female"]]}'`,
  });
  assert.deepEqual(cardIds(list(a, restricted.planId)), [cand1.planId]);
  call(a, `public.plan_close(${uuid(restricted.planId)},
    ${uuid(randomUUID())})`);
});

check('empty activity intersection falls back to applicant codes', () => {
  const f1 = makeAccount({gender: 'female'});
  const f2 = makeAccount({gender: 'male'});
  const team = makeTeam(f1, f2);
  const plan = publishPlan(team, f1, f2, {codes: `array['meal']`});
  const card = list(a, basis.planId).cards
    .find(entry => entry.planId === plan.planId);
  assert.ok(card);
  assert.deepEqual(card.termsPreview.activityCodes,
    ['coffee', 'picnic', 'walk']);
  call(f1, `public.plan_close(${uuid(plan.planId)},
    ${uuid(randomUUID())})`);
});

check('hard filter: eligibility of every candidate member', () => {
  const cases = [
    [`update reel_private.user_account
      set pass_status = 'pending', verified_age = null,
          verified_gender = null
      where id = ${uuid(c2.id)}`,
     `update reel_private.user_account
      set pass_status = 'verified', verified_age = 27,
          verified_gender = 'female'
      where id = ${uuid(c2.id)}`],
    [`update reel_private.user_account set face_status = 'pending'
      where id = ${uuid(c2.id)}`,
     `update reel_private.user_account set face_status = 'verified'
      where id = ${uuid(c2.id)}`],
    [`update reel_private.user_account set verified_age = 18
      where id = ${uuid(c2.id)}`,
     `update reel_private.user_account set verified_age = 27
      where id = ${uuid(c2.id)}`],
    [`update reel_private.profile
      set candidate_photo_disclosure = false
      where account_id = ${uuid(c2.id)}`,
     `update reel_private.profile
      set candidate_photo_disclosure = true
      where account_id = ${uuid(c2.id)}`],
    [`update reel_private.user_account set account_state = 'restricted'
      where id = ${uuid(c2.id)}`,
     `update reel_private.user_account set account_state = 'normal'
      where id = ${uuid(c2.id)}`],
    // AI-only: retire the only REAL photo, keep an AI one.
    [`update reel_private.media_asset set state = 'retired'
      where account_id = ${uuid(c1.id)} and photo_kind = 'REAL'`,
     `update reel_private.media_asset set state = 'active'
      where account_id = ${uuid(c1.id)} and photo_kind = 'REAL'`],
  ];
  for (const [apply, revert] of cases) {
    sql(apply);
    try {
      assert.ok(!cardIds(list(a, basis.planId)).includes(cand1.planId),
        apply);
    } finally {
      sql(revert);
    }
  }
  assert.ok(cardIds(list(a, basis.planId)).includes(cand1.planId));
});

check('hard filter: block, shared member, region, overlap, state', () => {
  sql(`insert into reel_private.formation_block(blocker, blocked)
       values (${uuid(b.id)}, ${uuid(c1.id)})`);
  assert.ok(!cardIds(list(a, basis.planId)).includes(cand1.planId));
  sql(`delete from reel_private.formation_block
       where blocker = ${uuid(b.id)} and blocked = ${uuid(c1.id)}`);
  assert.ok(cardIds(list(a, basis.planId)).includes(cand1.planId));

  // A block inside the candidate Team also excludes it.
  sql(`insert into reel_private.formation_block(blocker, blocked)
       values (${uuid(c1.id)}, ${uuid(c2.id)})`);
  assert.ok(!cardIds(list(a, basis.planId)).includes(cand1.planId));
  sql(`delete from reel_private.formation_block
       where blocker = ${uuid(c1.id)} and blocked = ${uuid(c2.id)}`);

  // Shared member: a second Team containing basis member a.
  const x = makeAccount({gender: 'female'});
  const sharedTeam = makeTeam(a, x);
  const shared = publishPlan(sharedTeam, a, x);
  assert.ok(!cardIds(list(b, basis.planId)).includes(shared.planId));
  call(a, `public.plan_close(${uuid(shared.planId)},
    ${uuid(randomUUID())})`);

  // Different fixed region and under-60-minute intersection.
  const g1 = makeAccount({gender: 'female'});
  const g2 = makeAccount({gender: 'female'});
  const gTeam = makeTeam(g1, g2);
  const wrongRegion = publishPlan(gTeam, g1, g2, {region: `'강남구'`});
  assert.ok(!cardIds(list(a, basis.planId)).includes(wrongRegion.planId));
  const shortOverlap = publishPlan(gTeam, g1, g2, {
    starts: iso(2 * day + 2 * hour + 30 * 60 * 1000),
    ends: iso(2 * day + 4 * hour),
  });
  assert.ok(!cardIds(list(a, basis.planId)).includes(shortOverlap.planId));

  // Paused and draft candidates are invisible; expired too.
  call(c1, `public.plan_pause(${uuid(cand1.planId)},
    ${uuid(randomUUID())})`);
  assert.ok(!cardIds(list(a, basis.planId)).includes(cand1.planId));
  call(c1, `public.plan_publish(${uuid(cand1.planId)},
    ${uuid(cand1.version.versionId)}, ${uuid(randomUUID())})`);
  const relive = call(c2, `public.plan_approve(${uuid(cand1.planId)},
    ${uuid(cand1.version.versionId)}, ${uuid(randomUUID())})`).data;
  assert.equal(relive.status, 'published');
  assert.ok(cardIds(list(a, basis.planId)).includes(cand1.planId));
});

check('retired activity code hides a published candidate', () => {
  const h1 = makeAccount({gender: 'female'});
  const h2 = makeAccount({gender: 'female'});
  const team = makeTeam(h1, h2);
  const plan = publishPlan(team, h1, h2, {codes: `array['photo']`});
  assert.ok(cardIds(list(a, basis.planId)).includes(plan.planId));
  sql(`update reel_private.activity_catalog set active = false
       where code = 'photo'`);
  try {
    assert.ok(!cardIds(list(a, basis.planId)).includes(plan.planId));
  } finally {
    sql(`update reel_private.activity_catalog set active = true
         where code = 'photo'`);
  }
  call(h1, `public.plan_close(${uuid(plan.planId)},
    ${uuid(randomUUID())})`);
});

check('own eligibility projection with reason codes', () => {
  const draft = call(a, `public.plan_create(${uuid(basisTeam)},
    array['coffee'], '${starts}'::timestamptz,
    '${ends}'::timestamptz, '마포구', false, null::jsonb,
    ${uuid(randomUUID())})`).data;
  const draftList = list(a, draft.planId);
  assert.deepEqual(draftList.cards, []);
  assert.deepEqual(draftList.eligibility.basisReasons,
    ['BASIS_PLAN_NOT_PUBLISHED']);

  sql(`update reel_private.profile
       set candidate_photo_disclosure = false
       where account_id = ${uuid(a.id)}`);
  try {
    const off = list(a, basis.planId);
    assert.deepEqual(off.cards, []);
    assert.ok(off.eligibility.myReasons
      .includes('PHOTO_DISCLOSURE_OFF'));
  } finally {
    sql(`update reel_private.profile
         set candidate_photo_disclosure = true
         where account_id = ${uuid(a.id)}`);
  }
  sql(`update reel_private.profile
       set candidate_photo_disclosure = false
       where account_id = ${uuid(b.id)}`);
  try {
    const peerOff = list(a, basis.planId);
    assert.deepEqual(peerOff.cards, []);
    assert.equal(peerOff.eligibility.teammateEligible, false);
    assert.deepEqual(peerOff.eligibility.myReasons, []);
  } finally {
    sql(`update reel_private.profile
         set candidate_photo_disclosure = true
         where account_id = ${uuid(b.id)}`);
  }
});

check('p_filter narrowing and validation', () => {
  assert.deepEqual(
    cardIds(list(a, basis.planId, {filter: {activityCodes: ['walk']}})),
    [cand2.planId]);
  assert.deepEqual(
    cardIds(list(a, basis.planId, {filter: {regionCodes: ['마포구']}})),
    [cand1.planId, cand2.planId]);
  assert.deepEqual(
    cardIds(list(a, basis.planId, {filter: {regionCodes: ['강남구']}})),
    [cand2.planId]);
  for (const filter of [
    {activityCodes: ['free-text']},
    {regionCodes: ['서울시']},
    {unknown: []},
    {activityCodes: 'coffee'},
  ]) {
    assert.match(callError(a,
      `public.discovery_list(${uuid(basis.planId)}, null, 20,
        '${JSON.stringify(filter)}'::jsonb)`), /PT422/);
  }
  assert.match(callError(a,
    `public.discovery_list(${uuid(basis.planId)}, null, 0, null)`),
    /PT422/);
});

check('signed cursor pagination without duplicates or gaps', () => {
  const pagePlans = [];
  for (let i = 0; i < 5; i += 1) {
    const m1 = makeAccount({gender: 'female'});
    const m2 = makeAccount({gender: 'female'});
    const team = makeTeam(m1, m2);
    pagePlans.push(publishPlan(team, m1, m2, {
      codes: `array['picnic']`,
    }).planId);
  }
  const filter = {activityCodes: ['picnic']};
  const seen = [];
  let cursor = null;
  for (let page = 0; page < 5; page += 1) {
    const data = list(a, basis.planId, {cursor, limit: 2, filter});
    seen.push(...cardIds(data));
    cursor = data.nextCursor;
    if (cursor === null) break;
  }
  assert.equal(cursor, null);
  assert.deepEqual([...seen].sort(), [...pagePlans].sort());
  assert.equal(new Set(seen).size, seen.length);
  // Equal score and start: planId ascending is the tie-break.
  assert.deepEqual(seen, [...pagePlans].sort());

  const first = list(a, basis.planId, {limit: 2, filter});
  assert.ok(first.nextCursor);
  // Tampered cursor, changed filter and changed basis all reject.
  const tampered = first.nextCursor.slice(0, -2) + 'xx';
  assert.match(callError(a,
    `public.discovery_list(${uuid(basis.planId)}, '${tampered}', 2,
      '${JSON.stringify(filter)}'::jsonb)`), /PT422/);
  assert.match(callError(a,
    `public.discovery_list(${uuid(basis.planId)},
      '${first.nextCursor}', 2,
      '{"activityCodes":["coffee"]}'::jsonb)`), /PT422/);
  assert.match(callError(a,
    `public.discovery_list(${uuid(ownOther.planId)},
      '${first.nextCursor}', 2,
      '${JSON.stringify(filter)}'::jsonb)`), /PT422/);
  for (const planId of pagePlans) {
    sql(`update reel_private.plan set status = 'closed',
           closed_at = clock_timestamp() where id = ${uuid(planId)}`);
  }
});

check('stale page re-evaluates hard filter', () => {
  const first = list(a, basis.planId, {limit: 1});
  assert.deepEqual(cardIds(first), [cand1.planId]);
  assert.ok(first.nextCursor);
  // Withdraw candidate 2 disclosure after page 1 was issued.
  sql(`update reel_private.profile
       set candidate_photo_disclosure = false
       where account_id = ${uuid(d1.id)}`);
  try {
    const second = list(a, basis.planId,
      {cursor: first.nextCursor, limit: 5});
    assert.ok(!cardIds(second).includes(cand2.planId));
  } finally {
    sql(`update reel_private.profile
         set candidate_photo_disclosure = true
         where account_id = ${uuid(d1.id)}`);
  }
});

check('photo issue re-authorizes and labels AI photos', () => {
  const real = call(a, `public.discovery_photo_access(
    ${uuid(basis.planId)}, ${uuid(cand1.planId)},
    ${uuid(c1.photoIds[0])})`).data;
  assert.equal(real.photoKind, 'REAL');
  assert.equal(real.photoId, c1.photoIds[0]);
  // Direct RPC callers never learn the storage path or the owner's
  // account id; only the Edge relay can resolve the issue token.
  assert.ok(!JSON.stringify(real).includes(c1.id));
  assert.ok(!('objectName' in real));
  const resolved = JSON.parse(scalar(
    `select public.discovery_photo_resolve('${real.issueToken}')`));
  assert.equal(resolved.data.objectName,
    `${c1.id}/${c1.photoIds[0]}.png`);
  assert.equal(resolved.data.photoKind, 'REAL');
  assert.match(callError(a,
    `public.discovery_photo_resolve('${real.issueToken}')`), /42501/);
  const expired = scalar(`select reel_private.discovery_cursor_sign(
    jsonb_build_object('v', '1', 'kind', 'discovery-photo-issue',
      'photoId', ${uuid(c1.photoIds[0])},
      'actor', ${uuid(a.id)}, 'exp', 1))`);
  assert.throws(() => sql(
    `select public.discovery_photo_resolve('${expired}')`), /PT404/);
  const ai = call(a, `public.discovery_photo_access(
    ${uuid(basis.planId)}, ${uuid(cand1.planId)},
    ${uuid(c1.photoIds[1])})`).data;
  assert.equal(ai.photoKind, 'AI_GENERATED');

  // Withdrawal revokes existing access immediately; re-disclosure
  // re-evaluates and restores it (Decision 9).
  sql(`update reel_private.profile
       set candidate_photo_disclosure = false
       where account_id = ${uuid(c1.id)}`);
  assert.match(callError(a, `public.discovery_photo_access(
    ${uuid(basis.planId)}, ${uuid(cand1.planId)},
    ${uuid(c1.photoIds[0])})`), /PT404/);
  assert.ok(!cardIds(list(a, basis.planId)).includes(cand1.planId));
  sql(`update reel_private.profile
       set candidate_photo_disclosure = true
       where account_id = ${uuid(c1.id)}`);
  assert.equal(call(a, `public.discovery_photo_access(
    ${uuid(basis.planId)}, ${uuid(cand1.planId)},
    ${uuid(c1.photoIds[0])})`).data.photoKind, 'REAL');

  // Block stops issuance with the identical PT404.
  sql(`insert into reel_private.formation_block(blocker, blocked)
       values (${uuid(c2.id)}, ${uuid(a.id)})`);
  assert.match(callError(a, `public.discovery_photo_access(
    ${uuid(basis.planId)}, ${uuid(cand1.planId)},
    ${uuid(c1.photoIds[0])})`), /PT404/);
  sql(`delete from reel_private.formation_block
       where blocker = ${uuid(c2.id)} and blocked = ${uuid(a.id)}`);
});

check('photo issue existence hiding and IDOR', () => {
  const outsider = makeAccount({gender: 'male'});
  for (const [account, basisId, opponentId, photoId] of [
    [outsider, basis.planId, cand1.planId, c1.photoIds[0]],
    [a, basis.planId, randomUUID(), c1.photoIds[0]],
    [a, basis.planId, cand1.planId, randomUUID()],
    // Basis teammate's photo through the opponent Plan.
    [a, basis.planId, cand1.planId, b.photoIds[0]],
    // Candidate photo through a different opponent Plan.
    [a, basis.planId, cand2.planId, c1.photoIds[0]],
    [a, randomUUID(), cand1.planId, c1.photoIds[0]],
  ]) {
    assert.match(callError(account, `public.discovery_photo_access(
      ${uuid(basisId)}, ${uuid(opponentId)}, ${uuid(photoId)})`),
      /PT404/);
  }
  assert.match(callError(outsider,
    `public.discovery_list(${uuid(basis.planId)}, null, 20, null)`),
    /PT404/);
  assert.match(callError(a,
    `public.discovery_list(${uuid(randomUUID())}, null, 20, null)`),
    /PT404/);
});

check('grants, RLS and cursor key custody', () => {
  assert.equal(bool(`select relrowsecurity from pg_class
    where oid = 'reel_private.discovery_config'::regclass`), true);
  assert.equal(scalar(`select count(*) from pg_policies
    where schemaname = 'reel_private'
      and tablename = 'discovery_config'`), '0');
  assert.equal(bool(
    `select not has_table_privilege('authenticated',
       'reel_private.discovery_config', 'select')
     and not has_table_privilege('service_role',
       'reel_private.discovery_config', 'select')
     and has_function_privilege('authenticated',
       'public.discovery_list(uuid,text,integer,jsonb)', 'execute')
     and has_function_privilege('authenticated',
       'public.discovery_photo_access(uuid,uuid,uuid)', 'execute')
     and not has_function_privilege('anon',
       'public.discovery_list(uuid,text,integer,jsonb)', 'execute')
     and not has_function_privilege('service_role',
       'public.discovery_photo_access(uuid,uuid,uuid)', 'execute')
     and has_function_privilege('service_role',
       'public.discovery_photo_resolve(text)', 'execute')
     and not has_function_privilege('authenticated',
       'public.discovery_photo_resolve(text)', 'execute')
     and not has_function_privilege('anon',
       'public.discovery_photo_resolve(text)', 'execute')`),
    true);
});

check('boundary: exactly 60m, other gender, both anywhere, opaque cursor', () => {
  const o1 = makeAccount({gender: 'other'});
  const o2 = makeAccount({gender: 'other'});
  const oTeam = makeTeam(o1, o2);
  const exact = publishPlan(oTeam, o1, o2, {
    codes: `array['coffee']`, region: 'null', anywhere: 'true',
    starts: new Date(Date.parse(ends) - hour).toISOString(),
    ends: new Date(Date.parse(ends) + hour).toISOString(),
  });
  const card = list(a, basis.planId).cards
    .find(entry => entry.planId === exact.planId);
  assert.ok(card, 'exactly 60 minute intersection is eligible');
  assert.equal(card.members[0].verifiedGender, 'other');
  assert.equal(card.termsPreview.regionCode, '마포구');
  const bothAnywhere = JSON.parse(scalar(
    `select reel_private.meeting_terms(
       (select current_version_id from reel_private.plan
        where id = ${uuid(exact.planId)}),
       (select current_version_id from reel_private.plan
        where id = ${uuid(cand2.planId)}))`));
  assert.equal(bothAnywhere.regionCode, null);
  const first = list(a, basis.planId, {limit: 1});
  assert.ok(first.nextCursor);
  assert.ok(!first.nextCursor.includes('score'));
  assert.ok(!Buffer.from(
    first.nextCursor.split('.')[0], 'base64url')
    .toString('utf8').includes('score'));
  call(o1, `public.plan_close(${uuid(exact.planId)},
    ${uuid(randomUUID())})`);
});

console.log(`discovery-db PASS (${passed} checks)`);
