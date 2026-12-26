// Sprint 1 hardening DB tests (.022 + .023 AUD2): AUD-S1-03
// worker phase quota + promote-attempt rotation with the FIFO
// invariant intact, AUD-S1-05 rate-limit envelope conversion
// (failed attempts durably consume the bucket, body
// subtransaction rolls back, retryAfterSeconds preserved,
// pre-consumption errors still raise uncharged), P2-1 counter
// lock order under concurrent cascades, P2-2 result-only
// ended/blocked DTO with replay re-authorization, AUD2-02
// rate-limit boundary before opponent locks (a limited
// attempt never queues on opponent guards/Team/Plan rows,
// concurrent same-key replay stays free), and AUD2-03 fair
// rotating phase quota (no phase excluded at any limit
// 1..500 under a sustained backlog). Synthetic accounts only;
// direct SQL fixtures stand in for provider-verified state and
// clock movement, exactly like the other *-db suites. Runs
// after reservation-db and before sprint1-journey-db in
// local.sh; rate config changes are restored before returning.
import assert from 'node:assert/strict';
import {randomUUID} from 'node:crypto';
import {execFile, execFileSync} from 'node:child_process';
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
  console.log('PASS hardening: ' + name);
};

function addPhoto(accountId, {kind = 'REAL', sort = 0} = {}) {
  const photoId = randomUUID();
  const objectId = randomUUID();
  sql(`insert into storage.objects(id, bucket_id, name, version, metadata)
       values (${uuid(objectId)}, 'reel-profile-photos',
         '${accountId}/${photoId}.png', 'v1',
         '{"size": 128, "mimetype": "image/png"}'::jsonb)`);
  sql(`insert into reel_private.media_asset(
         id, account_id, state, photo_kind, sort_order,
         attested_object_id, attested_version, attested_size)
       values (${uuid(photoId)}, ${uuid(accountId)}, 'active',
         '${kind}', ${sort}, ${uuid(objectId)}, 'v1', 128)`);
  return photoId;
}

function makeAccount({gender = 'female', disclosure = true} = {}) {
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
       values (${uuid(id)}, true, 'verified', 'verified',
         'normal', 25, '${gender}')`);
  sql(`insert into reel_private.auth_identity(auth_user_id, account_id)
       values (${uuid(authId)}, ${uuid(id)})`);
  sql(`insert into reel_private.profile(
         account_id, nickname, candidate_photo_disclosure)
       values (${uuid(id)}, 'app-fixture', ${disclosure})`);
  sql(`insert into reel_private.consent_record(
         account_id, policy_id, version, granted)
       select ${uuid(id)}, policy_id, version, true
       from reel_private.policy_version where active and required`);
  const photoIds = [addPhoto(id)];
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
// pg-diagnostic deliberately strips server messages, so expected
// errors are captured in SQL to assert the exact error code name
// (TERMS_CHANGED vs QUOTA_EXCEEDED share SQLSTATE PT409).
function errorSql(account, expression) {
  return actorSql(account, '1').replace('select 1; commit;',
    `create temp table _rpc_error(msg text) on commit drop;
     do $do$ declare v jsonb; begin
       v := ${expression};
       insert into _rpc_error values (v::text);
     exception when others then
       insert into _rpc_error values (sqlstate || ':' || sqlerrm);
     end $do$;
     select msg from _rpc_error; commit;`);
}
function callError(account, expression) {
  const message = run(errorSql(account, expression)).split('\n').pop();
  assert.ok(!message.startsWith('{'),
    'expected RPC error: ' + expression);
  return message;
}
// .022 AUD-S1-05 envelope errors (see application-db.mjs).
function callEnvelope(account, expression, code) {
  const result = call(account, expression);
  assert.equal(result.error?.code, code, JSON.stringify(result));
  return result.error;
}
const callAsync = (account, expression) => new Promise(resolve => {
  execFile(psql, args, {env, timeout: 20000},
    (error, stdout, stderr) => {
      if (error) {
        resolve({ok: false, message: pgDiagnostic('async', stderr, error.code)});
        return;
      }
      // The last line is the captured result or error; earlier
      // lines include the JWT claims JSON from set_config.
      const last = stdout.trim().split('\n').pop();
      if (last.startsWith('{')) {
        resolve({ok: true, data: JSON.parse(last).data});
      } else {
        resolve({ok: false, message: last});
      }
    }).stdin.end(errorSql(account, expression));
});

const day = 24 * 3600 * 1000;
const hour = 3600 * 1000;
const iso = offsetMs => new Date(Date.now() + offsetMs).toISOString();
const starts = iso(3 * day);
const ends = iso(3 * day + 3 * hour);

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

function republishPlan(a, b, planId) {
  const current = call(a, `public.plan_get(${uuid(planId)})`).data;
  call(a, `public.plan_publish(${uuid(planId)},
    ${uuid(current.version.versionId)}, ${uuid(randomUUID())})`);
  const live = call(b, `public.plan_approve(${uuid(planId)},
    ${uuid(current.version.versionId)}, ${uuid(randomUUID())})`).data;
  assert.equal(live.status, 'published');
  return live;
}

function makePairPlan(overrides = {}) {
  const a = makeAccount({gender: 'female'});
  const b = makeAccount({gender: 'male'});
  const teamId = makeTeam(a, b);
  const plan = publishPlan(teamId, a, b, overrides);
  return {a, b, teamId, plan};
}

const termsDigest = (myPlanId, opponentPlanId) => scalar(
  `select reel_private.meeting_terms(
     (select current_version_id from reel_private.plan
      where id = ${uuid(myPlanId)}),
     (select current_version_id from reel_private.plan
      where id = ${uuid(opponentPlanId)}))->>'termsDigest'`);
const createApp = (account, myPlanId, opponentPlanId, digest, key) =>
  call(account, `public.application_create(${uuid(myPlanId)},
    ${uuid(opponentPlanId)}, '${digest}',
    ${uuid(key || randomUUID())})`).data;
const decide = (account, applicationId, decision, digest, key) =>
  call(account, `public.application_consent_decide(
    ${uuid(applicationId)}, '${decision}', '${digest}',
    ${uuid(key || randomUUID())})`).data;
const getApp = (account, applicationId) =>
  call(account, `public.application_get(${uuid(applicationId)})`).data;
const internalStatus = applicationId => scalar(
  `select status from reel_private.application
   where id = ${uuid(applicationId)}`);
const activeParticipants = applicationId => scalar(
  `select count(*) from reel_private.participant_reservation
   where application_id = ${uuid(applicationId)}
     and status in ('tentative', 'confirmed')`);
const activeReservation = applicationId => scalar(
  `select count(*) from reel_private.application_reservation
   where application_id = ${uuid(applicationId)}
     and status in ('tentative', 'confirmed')`);
// Applicant consented at creation; the other three decide here.
function consentAll(home, away, applicationId, digest) {
  decide(home.b, applicationId, 'consent', digest);
  decide(away.a, applicationId, 'consent', digest);
  return decide(away.b, applicationId, 'consent', digest);
}
function applyAndConsent(home, away, homePlanId, awayPlanId) {
  const digest = termsDigest(homePlanId, awayPlanId);
  const app = createApp(home.a, homePlanId, awayPlanId, digest);
  const done = consentAll(home, away, app.applicationId, digest);
  return {app, digest, done};
}
const workerRun = (limit = 100, worker = 'test-worker') => JSON.parse(
  scalar(`select public.reservation_worker_run(${limit}, '${worker}')`)
).data;
const workerProcess = (applicationId, worker = 'test-worker') =>
  JSON.parse(scalar(
    `select public.reservation_worker_process(
       ${uuid(applicationId)}, '${worker}')`)).data;
const workerCandidates = (limit, worker, leaseSeconds) => JSON.parse(
  scalar(`select public.reservation_worker_candidates(
    ${limit}, '${worker}', ${leaseSeconds})`)).data.applicationIds;
const sqlAsync = statement => new Promise(resolve => {
  execFile(psql, args, {env, timeout: 20000},
    (error, stdout, stderr) => {
      if (error) {
        resolve({ok: false,
          message: pgDiagnostic('async', stderr, error.code),
          out: stdout.trim()});
        return;
      }
      resolve({ok: true, out: stdout.trim()});
    }).stdin.end(statement + ';\n');
});

// --- AUD-S1-05: envelope conversion, durable bucket ---------------
const bucketAttempts = (scope, accountId) => Number(scalar(
  `select coalesce((select attempts
     from reel_private.formation_rate_bucket
     where bucket_key = extensions.digest(convert_to(
       '${scope}:' || encode(extensions.digest(
         convert_to('${accountId}', 'UTF8'), 'sha256'), 'hex'),
       'UTF8'), 'sha256')), 0)`));
const setRateMax = (scope, max) => sql(
  `update reel_private.formation_rate_config
   set max_attempts = ${max} where scope = '${scope}'`);

const rateHome = makePairPlan();
const rateAway = makePairPlan();
const rateDigest = termsDigest(
  rateHome.plan.planId, rateAway.plan.planId);
let rateApp;
let rateCreateKey;
check('create failure envelope commits bucket, rolls back body', () => {
  // Pre-consumption shed: stale digest raises and charges 0.
  assert.match(callError(rateHome.a,
    `public.application_create(${uuid(rateHome.plan.planId)},
      ${uuid(rateAway.plan.planId)}, '${'0'.repeat(64)}',
      ${uuid(randomUUID())})`), /TERMS_CHANGED/);
  assert.equal(
    bucketAttempts('application_create_actor', rateHome.a.id), 0);
  rateCreateKey = randomUUID();
  rateApp = createApp(rateHome.a, rateHome.plan.planId,
    rateAway.plan.planId, rateDigest, rateCreateKey);
  assert.equal(
    bucketAttempts('application_create_actor', rateHome.a.id), 1);
  // Post-consumption duplicate: envelope, bucket durably
  // charged, and the rolled-back body left no second
  // application or receipt behind.
  callEnvelope(rateHome.a,
    `public.application_create(${uuid(rateHome.plan.planId)},
      ${uuid(rateAway.plan.planId)}, '${rateDigest}',
      ${uuid(randomUUID())})`, 'INVALID_STATE');
  assert.equal(
    bucketAttempts('application_create_actor', rateHome.a.id), 2);
  assert.equal(scalar(
    `select count(*) from reel_private.application
     where applicant_plan_id = ${uuid(rateHome.plan.planId)}
       and target_plan_id = ${uuid(rateAway.plan.planId)}`), '1');
  // At the cap the next attempt is RATE_LIMITED with
  // retryAfterSeconds preserved, and that attempt is charged
  // too (bucket saturates at max + 1).
  setRateMax('application_create_actor', 2);
  try {
    const limited = callEnvelope(rateHome.a,
      `public.application_create(${uuid(rateHome.plan.planId)},
        ${uuid(rateAway.plan.planId)}, '${rateDigest}',
        ${uuid(randomUUID())})`, 'RATE_LIMITED');
    assert.ok(limited.retryAfterSeconds >= 1,
      JSON.stringify(limited));
    assert.equal(
      bucketAttempts('application_create_actor', rateHome.a.id), 3);
  } finally {
    setRateMax('application_create_actor', 60);
  }
});

check('decide failure envelope commits bucket, replay is free', () => {
  const before = bucketAttempts(
    'application_consent_actor', rateAway.a.id);
  callEnvelope(rateAway.a,
    `public.application_consent_decide(${uuid(rateApp.applicationId)},
      'consent', '${'1'.repeat(64)}', ${uuid(randomUUID())})`,
    'TERMS_CHANGED');
  assert.equal(bucketAttempts(
    'application_consent_actor', rateAway.a.id), before + 1);
  // The failed consent was rolled back with the body.
  assert.equal(scalar(
    `select count(*) from reel_private.application_consent
     where application_id = ${uuid(rateApp.applicationId)}
       and account_id = ${uuid(rateAway.a.id)}`), '0');
  // A non-party decide raises pre-consumption and charges 0.
  const outsider = makeAccount({gender: 'male'});
  assert.match(callError(outsider,
    `public.application_consent_decide(${uuid(rateApp.applicationId)},
      'consent', '${rateDigest}', ${uuid(randomUUID())})`), /PT404/);
  assert.equal(bucketAttempts(
    'application_consent_actor', outsider.id), 0);
  setRateMax('application_consent_actor', before + 1);
  try {
    const limited = callEnvelope(rateAway.a,
      `public.application_consent_decide(
        ${uuid(rateApp.applicationId)}, 'consent', '${rateDigest}',
        ${uuid(randomUUID())})`, 'RATE_LIMITED');
    assert.ok(limited.retryAfterSeconds >= 1,
      JSON.stringify(limited));
  } finally {
    setRateMax('application_consent_actor', 240);
  }
  // Success and its same-key replay: replay consumes nothing.
  const key = randomUUID();
  decide(rateAway.a, rateApp.applicationId, 'consent',
    rateDigest, key);
  const afterSuccess = bucketAttempts(
    'application_consent_actor', rateAway.a.id);
  decide(rateAway.a, rateApp.applicationId, 'consent',
    rateDigest, key);
  assert.equal(bucketAttempts(
    'application_consent_actor', rateAway.a.id), afterSuccess);
});

// --- AUD2-02: rate-limit boundary before opponent locks ----------
// A limited attempt must return RATE_LIMITED without queueing
// on the opponent lock set. Hold the opponent Plan row (create)
// / a party guard (decide) for 3s in another transaction: .022
// blocked ~2.6s on those locks before refusing; .023 consumes
// first and returns immediately. Concurrent same-key attempts
// still replay free (receipt advisory serialization).
await (async () => {
  const home = makePairPlan();
  const away = makePairPlan();
  const digest = termsDigest(home.plan.planId, away.plan.planId);
  const app = createApp(home.a, home.plan.planId,
    away.plan.planId, digest);
  setRateMax('application_create_actor', 1);
  try {
    const holder = sqlAsync(
      `begin; select 1 from reel_private.plan
       where id = ${uuid(away.plan.planId)} for update;
       select pg_sleep(3); commit`);
    await new Promise(resolve => setTimeout(resolve, 400));
    const started = Date.now();
    callEnvelope(home.a,
      `public.application_create(${uuid(home.plan.planId)},
        ${uuid(away.plan.planId)}, '${digest}',
        ${uuid(randomUUID())})`, 'RATE_LIMITED');
    assert.ok(Date.now() - started < 1500,
      'limited create queued on the opponent Plan lock');
    await holder;
  } finally {
    setRateMax('application_create_actor', 60);
  }
  decide(away.a, app.applicationId, 'consent', digest);
  setRateMax('application_consent_actor', 1);
  try {
    const holder = sqlAsync(
      `begin; select 1 from reel_private.account_guard
       where principal_id = ${uuid(away.b.id)} for update;
       select pg_sleep(3); commit`);
    await new Promise(resolve => setTimeout(resolve, 400));
    const started = Date.now();
    callEnvelope(away.a,
      `public.application_consent_decide(
        ${uuid(app.applicationId)}, 'consent', '${digest}',
        ${uuid(randomUUID())})`, 'RATE_LIMITED');
    assert.ok(Date.now() - started < 1500,
      'limited decide queued on a party guard lock');
    await holder;
  } finally {
    setRateMax('application_consent_actor', 240);
  }
  // The allowed path still takes the canonical locks and
  // succeeds after the holders release.
  decide(away.b, app.applicationId, 'consent', digest);
  // Concurrent same-key create/decide: one attempt consumes,
  // the duplicate replays the committed receipt for free.
  const home2 = makePairPlan();
  const away2 = makePairPlan();
  const digest2 = termsDigest(home2.plan.planId, away2.plan.planId);
  const createKey = randomUUID();
  const creates = await Promise.all([
    callAsync(home2.a,
      `public.application_create(${uuid(home2.plan.planId)},
        ${uuid(away2.plan.planId)}, '${digest2}',
        ${uuid(createKey)})`),
    callAsync(home2.a,
      `public.application_create(${uuid(home2.plan.planId)},
        ${uuid(away2.plan.planId)}, '${digest2}',
        ${uuid(createKey)})`),
  ]);
  assert.ok(creates.every(entry => entry.ok),
    JSON.stringify(creates));
  assert.equal(creates[0].data.applicationId,
    creates[1].data.applicationId);
  assert.equal(
    bucketAttempts('application_create_actor', home2.a.id), 1);
  const decideKey = randomUUID();
  const decides = await Promise.all([
    callAsync(away2.a,
      `public.application_consent_decide(
        ${uuid(creates[0].data.applicationId)}, 'consent',
        '${digest2}', ${uuid(decideKey)})`),
    callAsync(away2.a,
      `public.application_consent_decide(
        ${uuid(creates[0].data.applicationId)}, 'consent',
        '${digest2}', ${uuid(decideKey)})`),
  ]);
  assert.ok(decides.every(entry => entry.ok),
    JSON.stringify(decides));
  assert.equal(
    bucketAttempts('application_consent_actor', away2.a.id), 1);
  passed += 1;
  console.log(
    'PASS hardening: rate-limited attempts skip opponent locks');
})();

// --- P2-2: result-only DTO and replay re-authorization ------------
check('ended DTO is result-only and replay re-authorizes', () => {
  const active = getApp(rateHome.a, rateApp.applicationId);
  assert.equal(active.opponentMembers.length, 2);
  assert.ok(active.terms.termsDigest);
  const declineKey = randomUUID();
  const ended = decide(rateAway.b, rateApp.applicationId,
    'decline', rateDigest, declineKey);
  assert.equal(ended.status, 'ended');
  for (const view of [ended,
      getApp(rateHome.a, rateApp.applicationId),
      getApp(rateAway.a, rateApp.applicationId)]) {
    assert.equal(view.projectionStatus, 'ended');
    assert.deepEqual(view.opponentMembers, []);
    assert.deepEqual(view.myTeamConsent, []);
    assert.equal(view.terms, null);
    assert.equal(view.opponentPlanId, null);
    assert.equal(view.opponentConsent, null);
    assert.equal(view.consentDeadline, null);
    const raw = JSON.stringify(view);
    assert.ok(!raw.includes('app-fixture'), raw);
    assert.ok(!raw.includes(rateAway.a.photoIds[0]), raw);
    assert.ok(!raw.includes('declined'), raw);
  }
  // Replay of the original create/decide keys returns the
  // shrunk current projection, never the stored full DTO.
  const createReplay = createApp(rateHome.a,
    rateHome.plan.planId, rateAway.plan.planId,
    rateDigest, rateCreateKey);
  assert.equal(createReplay.applicationId, rateApp.applicationId);
  assert.deepEqual(createReplay.opponentMembers, []);
  assert.equal(createReplay.terms, null);
  const decideReplay = decide(rateAway.b, rateApp.applicationId,
    'decline', rateDigest, declineKey);
  assert.deepEqual(decideReplay.opponentMembers, []);
  // Replay still requires current read authorization.
  sql(`update reel_private.user_account
       set account_state = 'deletion_pending'
       where id = ${uuid(rateHome.a.id)}`);
  try {
    assert.match(callError(rateHome.a,
      `public.application_create(${uuid(rateHome.plan.planId)},
        ${uuid(rateAway.plan.planId)}, '${rateDigest}',
        ${uuid(rateCreateKey)})`), /ACCOUNT_RESTRICTED/);
  } finally {
    sql(`update reel_private.user_account
         set account_state = 'normal'
         where id = ${uuid(rateHome.a.id)}`);
  }
});

check('blocked DTO is result-only on both sides', () => {
  const home = makePairPlan();
  const away = makePairPlan();
  const digest = termsDigest(home.plan.planId, away.plan.planId);
  const app = createApp(home.a, home.plan.planId,
    away.plan.planId, digest);
  assert.equal(
    getApp(home.a, app.applicationId).opponentMembers.length, 2);
  call(home.a, `public.application_safety_block(
    ${uuid(app.applicationId)}, 'a', ${uuid(randomUUID())})`);
  assert.equal(internalStatus(app.applicationId), 'invalidated');
  for (const account of [home.a, away.a]) {
    const view = getApp(account, app.applicationId);
    assert.equal(view.status, 'ended');
    assert.deepEqual(view.opponentMembers, []);
    assert.equal(view.terms, null);
    assert.ok(!JSON.stringify(view).includes('app-fixture'));
  }
  const listed = call(home.a,
    `public.application_list_mine('outgoing')`).data.applications
    .find(entry => entry.applicationId === app.applicationId);
  assert.deepEqual(listed.opponentMembers, []);
  assert.equal(listed.terms, null);
});

// --- AUD-S1-03: phase quota, rotation, FIFO invariant -------------
// Direct fixture: a published plan pair + application in a
// chosen worker phase, bypassing RPC publish caps the way the
// other suites bypass provider state.
function directPlan(team) {
  const planId = randomUUID();
  const versionId = randomUUID();
  sql(`insert into reel_private.plan(
         id, team_id, status, created_by)
       values (${uuid(planId)}, ${uuid(team.teamId)}, 'draft',
         ${uuid(team.a.id)})`);
  sql(`insert into reel_private.plan_version(
         id, plan_id, team_id, version_no, author, activity_codes,
         starts_at, ends_at, region_code, anywhere,
         gender_condition, digest)
       values (${uuid(versionId)}, ${uuid(planId)},
         ${uuid(team.teamId)}, 1, ${uuid(team.a.id)},
         array['coffee'], '${starts}'::timestamptz,
         '${ends}'::timestamptz, '마포구', false, null,
         decode(repeat('ab', 32), 'hex'))`);
  sql(`update reel_private.plan set
         status = 'published', current_version_id = ${uuid(versionId)},
         published_at = clock_timestamp(),
         expires_at = clock_timestamp() + interval '7 days'
       where id = ${uuid(planId)}`);
  return {planId, versionId};
}
function directApplication(home, away, {
  status = 'consent_complete',
  consentCompleteAgoSeconds = 3600,
  consentDeadlinePast = false,
  lastAttemptAgoSeconds = null,
} = {}) {
  const homePlan = directPlan(home);
  const awayPlan = directPlan(away);
  const id = randomUUID();
  sql(`insert into reel_private.application(
         id, applicant_team_id, applicant_plan_id,
         applicant_plan_version_id, target_team_id, target_plan_id,
         target_plan_version_id, applicant_account_id,
         meeting_starts_at, meeting_ends_at, meeting_region_code,
         meeting_activity_codes, terms_digest, status,
         consent_deadline, consent_complete_at,
         last_worker_attempt_at)
       values (${uuid(id)}, ${uuid(home.teamId)},
         ${uuid(homePlan.planId)}, ${uuid(homePlan.versionId)},
         ${uuid(away.teamId)}, ${uuid(awayPlan.planId)},
         ${uuid(awayPlan.versionId)}, ${uuid(home.a.id)},
         '${starts}'::timestamptz, '${ends}'::timestamptz, '마포구',
         array['coffee'], repeat('cd', 32), '${status}',
         ${consentDeadlinePast
           ? "clock_timestamp() - interval '1 second'"
           : `'${starts}'::timestamptz`},
         ${status === 'consent_complete'
             || status === 'payment_pending'
           ? `clock_timestamp()
              - make_interval(secs => ${consentCompleteAgoSeconds})`
           : 'null'},
         ${lastAttemptAgoSeconds === null ? 'null'
           : `clock_timestamp()
              - make_interval(secs => ${lastAttemptAgoSeconds})`})`);
  return id;
}

check('worker claim reserves phase quota and rotates attempts', () => {
  // Drain pre-existing expiry phases from earlier suites so the
  // fixture phases are the ones competing; leftover waiting
  // promotes keep an attempt timestamp and rotate behind the
  // unattempted fixtures below.
  workerRun(500, 'hardening-drain');
  workerRun(500, 'hardening-drain');
  const home = makePairPlan();
  const away = makePairPlan();
  const expiryIds = [];
  const promoteIds = [];
  for (let i = 0; i < 8; i += 1) {
    expiryIds.push(directApplication(home, away, {
      status: 'applied', consentDeadlinePast: true,
    }));
  }
  for (let i = 0; i < 8; i += 1) {
    promoteIds.push(directApplication(home, away, {
      consentCompleteAgoSeconds: 3600 - i * 60,
    }));
  }
  const claimed = workerCandidates(8, 'hardening-worker', 300);
  assert.equal(claimed.length, 8);
  const claimedPromote = claimed.filter(
    id => promoteIds.includes(id));
  const claimedExpiry = claimed.filter(
    id => expiryIds.includes(id));
  // Quota: ceil(8/4) = 2 slots are reserved for promote even
  // though consent expiry outranks it in backfill order; the
  // remaining slots backfill with expiry. Without the quota
  // the eight expiries would occupy the whole claim.
  assert.ok(claimedPromote.length >= 2, JSON.stringify(claimed));
  assert.ok(claimedExpiry.length >= 2, JSON.stringify(claimed));
  // Earliest consent-complete waiters are attempted first.
  assert.deepEqual(claimedPromote,
    promoteIds.slice(0, claimedPromote.length));
  for (const id of claimedPromote) {
    workerProcess(id, 'hardening-worker');
    assert.notEqual(scalar(
      `select coalesce(last_worker_attempt_at::text, '')
       from reel_private.application where id = ${uuid(id)}`), '');
  }
  // Rotation: the next claim attempts unattempted waiters
  // before re-attempting the still-waiting first batch, so a
  // waiting head cannot starve independent later waiters.
  const next = workerCandidates(8, 'hardening-worker', 300);
  const nextPromote = next.filter(id => promoteIds.includes(id));
  assert.ok(nextPromote.length >= 2, JSON.stringify(next));
  assert.ok(nextPromote.every(
    id => !claimedPromote.includes(id)), JSON.stringify(next));
});

check('attempt rotation never breaks strict FIFO acquisition', () => {
  const home = makePairPlan();
  const away = makePairPlan();
  const other = makePairPlan();
  // Holder occupies home's interval tentatively.
  const holder = applyAndConsent(home, away,
    home.plan.planId, away.plan.planId);
  assert.equal(internalStatus(holder.app.applicationId),
    'payment_pending');
  const plan2 = publishPlan(home.teamId, home.a, home.b);
  const waiter1 = applyAndConsent(home, other,
    plan2.planId, other.plan.planId);
  assert.equal(internalStatus(waiter1.app.applicationId),
    'consent_complete');
  const third = makePairPlan();
  const plan3 = publishPlan(home.teamId, home.a, home.b);
  const waiter2 = applyAndConsent(home, third,
    plan3.planId, third.plan.planId);
  assert.equal(internalStatus(waiter2.app.applicationId),
    'consent_complete');
  // Simulate rotation attempting the later waiter first: FIFO
  // still refuses it while the earlier conflicting waiter
  // stands, and the attempt is recorded for rotation.
  assert.equal(
    workerProcess(waiter2.app.applicationId, 'hardening-fifo')
      .action, 'waiting');
  assert.equal(internalStatus(waiter2.app.applicationId),
    'consent_complete');
  assert.equal(activeReservation(waiter2.app.applicationId), '0');
  // Holder expiry promotes the earlier waiter, not the
  // more recently attempted later one.
  sql(`update reel_private.application_reservation
       set payment_deadline = clock_timestamp() - interval '1 second'
       where application_id = ${uuid(holder.app.applicationId)}
         and status = 'tentative'`);
  assert.equal(
    workerProcess(holder.app.applicationId, 'hardening-fifo')
      .action, 'expired');
  assert.equal(
    workerProcess(waiter1.app.applicationId, 'hardening-fifo')
      .action, 'acquired');
  assert.equal(
    workerProcess(waiter2.app.applicationId, 'hardening-fifo')
      .action, 'waiting');
});

// --- AUD2-03: fair rotating quota, no phase excluded --------------
// Seed a sustained backlog in all four phases and select at
// the batch sizes .022 starved (1/2/3 excluded whole expiry
// phases; 5/6/9 gave consent expiry no slot at all). Every
// claim must give each phase floor(limit/4) or ceil(limit/4)
// slots, and four consecutive claims -- one full rotation --
// must total exactly limit slots per phase. Selection is the
// non-claiming variant so the backlog stays sustained.
function seedWorkerPhase(home, away, phase) {
  if (phase === 0) {
    const id = directApplication(home, away, {
      status: 'payment_pending', consentCompleteAgoSeconds: 3600,
    });
    sql(`insert into reel_private.application_reservation(
           application_id, consent_generation, status, starts_at,
           ends_at, acquired_at, payment_deadline)
         values (${uuid(id)}, 1, 'tentative',
           '${starts}'::timestamptz, '${ends}'::timestamptz,
           clock_timestamp() - interval '2 hours',
           clock_timestamp() - interval '61 minutes')`);
    return id;
  }
  if (phase === 1) {
    return directApplication(home, away, {
      consentCompleteAgoSeconds: 25 * 3600,
    });
  }
  if (phase === 2) {
    return directApplication(home, away, {
      status: 'applied', consentDeadlinePast: true,
    });
  }
  return directApplication(home, away, {
    consentCompleteAgoSeconds: 3600,
  });
}
check('worker quota is fair at every limit under sustained backlog',
  () => {
    // Drain as the earlier quota check's worker first: its
    // claimed-but-unprocessed expiry rows are still leased to
    // it and would otherwise occupy quota slots in the
    // non-claiming selection below.
    workerRun(500, 'hardening-worker');
    workerRun(500, 'aud2-drain');
    workerRun(500, 'aud2-drain');
    const home = makePairPlan();
    const away = makePairPlan();
    const byPhase = [[], [], [], []];
    for (let phase = 0; phase < 4; phase += 1) {
      for (let i = 0; i < 12; i += 1) {
        byPhase[phase].push(seedWorkerPhase(home, away, phase));
      }
    }
    const selectCounts = limit => {
      const ids = JSON.parse(scalar(
        `select to_jsonb(reel_private.reservation_worker_select(
           ${limit}, null, false))`));
      const counts = [0, 0, 0, 0];
      for (const id of ids) {
        const phase = byPhase.findIndex(list => list.includes(id));
        if (phase >= 0) counts[phase] += 1;
      }
      return {total: ids.length, counts};
    };
    try {
      for (const limit of [1, 2, 3, 4, 5, 6, 9]) {
        const totals = [0, 0, 0, 0];
        for (let callNo = 0; callNo < 4; callNo += 1) {
          const {total, counts} = selectCounts(limit);
          assert.equal(total, limit,
            `limit=${limit} claim not full under backlog`);
          for (let phase = 0; phase < 4; phase += 1) {
            assert.ok(
              counts[phase] === Math.floor(limit / 4)
                || counts[phase] === Math.ceil(limit / 4),
              `limit=${limit} phase=${phase} counts=${counts}`);
            totals[phase] += counts[phase];
          }
          if (limit >= 4) {
            assert.ok(counts.every(count => count >= 1),
              `limit=${limit} excluded a phase: ${counts}`);
          }
        }
        assert.deepEqual(totals, [limit, limit, limit, limit],
          `limit=${limit} rotation totals`);
      }
      // Limit 500: quota 125/phase, the whole seeded backlog
      // is selected (leftover waiting promotes from earlier
      // checks may add to the claim, never displace seeds).
      const wide = selectCounts(500);
      assert.deepEqual(wide.counts, [12, 12, 12, 12]);
    } finally {
      const seeded = byPhase.flat();
      sql(`update reel_private.application_reservation
           set status = 'expired',
             released_at = clock_timestamp(),
             release_reason = 'expired'
           where application_id = any (array[${seeded.map(
             id => uuid(id)).join(',')}])`);
      sql(`update reel_private.application
           set status = 'expired',
             decided_at = clock_timestamp()
           where id = any (array[${seeded.map(
             id => uuid(id)).join(',')}])`);
    }
  });

// --- P2-1: counter lock order under concurrent cascades -----------
await (async () => {
  const t1 = makePairPlan();
  const t2 = makePairPlan();
  const u1 = makePairPlan();
  const u2 = makePairPlan();
  const t1Plan2 = publishPlan(t1.teamId, t1.a, t1.b);
  const t2Plan2 = publishPlan(t2.teamId, t2.a, t2.b);
  const apps = [
    createApp(t1.a, t1.plan.planId, u1.plan.planId,
      termsDigest(t1.plan.planId, u1.plan.planId)),
    createApp(t2.a, t2.plan.planId, u1.plan.planId,
      termsDigest(t2.plan.planId, u1.plan.planId)),
    createApp(t1.a, t1Plan2.planId, u2.plan.planId,
      termsDigest(t1Plan2.planId, u2.plan.planId)),
    createApp(t2.a, t2Plan2.planId, u2.plan.planId,
      termsDigest(t2Plan2.planId, u2.plan.planId)),
  ];
  // Pausing u1 and u2 concurrently runs two cascades over the
  // same applicant counter rows (t1, t2) through disjoint
  // application subsets. Sorted counter pre-locking serializes
  // them; application-id order alone could take the counters
  // in opposite team order and deadlock.
  const pauses = await Promise.all([
    callAsync(u1.a, `public.plan_pause(${uuid(u1.plan.planId)},
      ${uuid(randomUUID())})`),
    callAsync(u2.a, `public.plan_pause(${uuid(u2.plan.planId)},
      ${uuid(randomUUID())})`),
  ]);
  assert.ok(pauses.every(entry => entry.ok),
    JSON.stringify(pauses));
  for (const app of apps) {
    assert.equal(internalStatus(app.applicationId), 'invalidated');
  }
  for (const team of [t1, t2]) {
    assert.equal(scalar(
      `select active_count
       from reel_private.application_outgoing_counter
       where applicant_team_id = ${uuid(team.teamId)}`), '0');
    assert.equal(scalar(
      `select count(*) from reel_private.application
       where applicant_team_id = ${uuid(team.teamId)}
         and reel_private.application_is_active(status)`), '0');
  }
  passed += 1;
  console.log(
    'PASS hardening: concurrent cascades keep counter order');
})();

check('hardening grants stay locked down', () => {
  assert.equal(bool(
    `select not has_function_privilege('authenticated',
       'reel_private.application_create_impl(uuid,uuid,uuid,uuid,uuid,text,uuid,text)',
       'execute')
     and not has_function_privilege('service_role',
       'reel_private.application_consent_decide_impl(uuid,uuid,text,text,uuid,text,uuid)',
       'execute')
     and not has_function_privilege('authenticated',
       'reel_private.reservation_worker_select(integer,text,boolean)',
       'execute')
     and not has_function_privilege('authenticated',
       'reel_private.application_counter_prelock(uuid[])',
       'execute')
     and has_function_privilege('service_role',
       'public.reservation_worker_candidates(integer,text,integer)',
       'execute')
     and not has_function_privilege('authenticated',
       'public.reservation_worker_candidates(integer,text,integer)',
       'execute')
     and not has_sequence_privilege('authenticated',
       'reel_private.reservation_worker_rotation_seq', 'usage')
     and not has_sequence_privilege('service_role',
       'reel_private.reservation_worker_rotation_seq', 'usage')`),
    true);
});

console.log(`hardening-db PASS (${passed} checks)`);
