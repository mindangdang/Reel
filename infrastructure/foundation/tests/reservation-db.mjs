// Sprint 1 D-2 Reservation / worker / cascade backend DB tests
// (.021): atomic tentative acquisition on all-member consent,
// payment_deadline and the 15-minute lead boundary, strict FIFO
// among resource-conflicting waiters with independent
// reservations unblocked, wait-cap and payment-deadline expiry
// with FIFO promotion, the [start, end) EXCLUDE boundary,
// withdraw/block versus acquisition races, duplicate-worker and
// lease safety, confirmed-only discovery exclusion, idempotency
// and grants. Synthetic accounts only; direct SQL fixtures stand
// in for provider-verified state and for clock movement (the
// same deadline-fixture pattern as application-db), exactly like
// the other *-db suites. Runs after application-db in local.sh.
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
  console.log('PASS reservation: ' + name);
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

// --- Atomic acquisition and payment_deadline -----------------------
const home = makePairPlan();
const away = makePairPlan();
let app1;
check('all-member consent acquires tentative reservation atomically', () => {
  const digest = termsDigest(home.plan.planId, away.plan.planId);
  app1 = createApp(home.a, home.plan.planId, away.plan.planId, digest);
  assert.equal(app1.reservation, null);
  const done = consentAll(home, away, app1.applicationId, digest);
  assert.equal(internalStatus(app1.applicationId), 'payment_pending');
  assert.equal(done.status, 'payment_pending');
  assert.equal(done.projectionStatus, 'payment_pending');
  assert.equal(done.reservation.state, 'tentative');
  // Meeting is 3 days out, so acquired + 1h is the deadline.
  const acquired = Date.parse(done.reservation.acquiredAt);
  const deadline = Date.parse(done.reservation.paymentDeadline);
  assert.ok(Math.abs(deadline - acquired - hour) < 5000,
    done.reservation.paymentDeadline);
  assert.equal(activeReservation(app1.applicationId), '1');
  assert.equal(activeParticipants(app1.applicationId), '4');
  assert.equal(scalar(`select count(distinct account_id)
    from reel_private.participant_reservation
    where application_id = ${uuid(app1.applicationId)}
      and status = 'tentative'`), '4');
  // The opponent sees the same tentative projection, no more.
  const opponent = getApp(away.a, app1.applicationId);
  assert.equal(opponent.reservation.state, 'tentative');
  assert.equal(opponent.reservation.paymentDeadline,
    done.reservation.paymentDeadline);
  assert.ok(!JSON.stringify(opponent).includes(home.a.id));
  // Reservation notice is listable for parties only.
  const inbox = JSON.stringify(
    call(home.a, 'public.formation_inbox_list(100)').data);
  assert.ok(inbox.includes('reservation.acquired'));
  const outsider = makeAccount({gender: 'male'});
  const outsiderInbox = JSON.stringify(
    call(outsider, 'public.formation_inbox_list(100)').data);
  assert.ok(!outsiderInbox.includes('reservation.acquired'));
  // Consent withdrawal ends at payment-pending entry (Decision 2).
  callEnvelope(away.a,
    `public.application_consent_decide(${uuid(app1.applicationId)},
      'withdraw', '${digest}', ${uuid(randomUUID())})`,
    'INVALID_STATE');
  assert.match(callError(home.a,
    `public.application_withdraw(${uuid(app1.applicationId)},
      ${uuid(randomUUID())})`), /PT409/);
  assert.equal(internalStatus(app1.applicationId), 'payment_pending');
});

check('payment_deadline is capped at meeting start', () => {
  const soon = {
    starts: iso(50 * 60 * 1000), ends: iso(50 * 60 * 1000 + 3 * hour),
  };
  const homeSoon = makePairPlan(soon);
  const awaySoon = makePairPlan(soon);
  const {app, done} = applyAndConsent(
    homeSoon, awaySoon, homeSoon.plan.planId, awaySoon.plan.planId);
  assert.equal(internalStatus(app.applicationId), 'payment_pending');
  assert.equal(Date.parse(done.reservation.paymentDeadline),
    Date.parse(done.terms.meetingStartsAt));
});

check('15-minute lead boundary: inside acquires, under waits', () => {
  const inside = {
    starts: iso(16 * 60 * 1000), ends: iso(16 * 60 * 1000 + 3 * hour),
  };
  const homeIn = makePairPlan(inside);
  const awayIn = makePairPlan(inside);
  const acquired = applyAndConsent(
    homeIn, awayIn, homeIn.plan.planId, awayIn.plan.planId);
  assert.equal(internalStatus(acquired.app.applicationId),
    'payment_pending');
  const under = {
    starts: iso(14 * 60 * 1000), ends: iso(14 * 60 * 1000 + 3 * hour),
  };
  const homeUnder = makePairPlan(under);
  const awayUnder = makePairPlan(under);
  const waited = applyAndConsent(
    homeUnder, awayUnder, homeUnder.plan.planId,
    awayUnder.plan.planId);
  // No acquisition under 15 minutes; the wait projects as
  // consent in progress with no reservation and no conflict
  // disclosure, and the wait cap (starts - 15m) is already past,
  // so the worker expires it with a result-only notice.
  assert.equal(internalStatus(waited.app.applicationId),
    'consent_complete');
  assert.equal(waited.done.projectionStatus, 'consent_in_progress');
  assert.equal(waited.done.reservation, null);
  assert.equal(activeParticipants(waited.app.applicationId), '0');
  const processed = workerProcess(waited.app.applicationId);
  assert.equal(processed.action, 'expired');
  assert.equal(internalStatus(waited.app.applicationId), 'expired');
  assert.equal(getApp(homeUnder.a, waited.app.applicationId).status,
    'ended');
});

// --- FIFO among conflicting waiters, independent unblocked ---------
const teamA = makePairPlan();
const teamB = makePairPlan();
const teamC = makePairPlan();
const teamD = makePairPlan();
const teamE = makePairPlan();
const teamF = makePairPlan();
let fifoFirst; let fifoSecond; let fifoThird;
check('conflict waits, FIFO order, independent reservation passes', () => {
  fifoFirst = applyAndConsent(
    teamA, teamB, teamA.plan.planId, teamB.plan.planId);
  assert.equal(internalStatus(fifoFirst.app.applicationId),
    'payment_pending');
  const planA2 = publishPlan(teamA.teamId, teamA.a, teamA.b);
  fifoSecond = applyAndConsent(
    teamA, teamC, planA2.planId, teamC.plan.planId);
  assert.equal(internalStatus(fifoSecond.app.applicationId),
    'consent_complete');
  assert.equal(fifoSecond.done.projectionStatus,
    'consent_in_progress');
  assert.equal(fifoSecond.done.reservation, null);
  const planA3 = publishPlan(teamA.teamId, teamA.a, teamA.b);
  fifoThird = applyAndConsent(
    teamA, teamD, planA3.planId, teamD.plan.planId);
  assert.equal(internalStatus(fifoThird.app.applicationId),
    'consent_complete');
  // Independent parties acquire immediately despite two waiters:
  // no global FIFO (Decision 11).
  const independent = applyAndConsent(
    teamE, teamF, teamE.plan.planId, teamF.plan.planId);
  assert.equal(internalStatus(independent.app.applicationId),
    'payment_pending');
  // A worker pass promotes nobody while the holder stands, and
  // the earlier waiter keeps priority over the later one.
  workerRun();
  assert.equal(internalStatus(fifoSecond.app.applicationId),
    'consent_complete');
  assert.equal(internalStatus(fifoThird.app.applicationId),
    'consent_complete');
});

check('block releases reservation; worker promotes FIFO head only', () => {
  call(teamA.a, `public.application_safety_block(
    ${uuid(fifoFirst.app.applicationId)}, 'a', ${uuid(randomUUID())})`);
  assert.equal(internalStatus(fifoFirst.app.applicationId),
    'invalidated');
  assert.equal(activeReservation(fifoFirst.app.applicationId), '0');
  assert.equal(activeParticipants(fifoFirst.app.applicationId), '0');
  assert.equal(scalar(`select status
    from reel_private.application_reservation
    where application_id = ${uuid(fifoFirst.app.applicationId)}`),
    'released');
  // The acquired notice is revoked at termination; the decided
  // result stays listable without a reason.
  const inbox = JSON.stringify(
    call(teamB.a, 'public.formation_inbox_list(100)').data);
  assert.ok(!inbox.includes('reservation.acquired'));
  assert.ok(inbox.includes('application.decided'));
  const counts = workerRun();
  assert.ok(counts.acquired >= 1, JSON.stringify(counts));
  assert.equal(internalStatus(fifoSecond.app.applicationId),
    'payment_pending');
  assert.equal(activeParticipants(fifoSecond.app.applicationId), '4');
  // The later waiter still waits behind the promoted head.
  assert.equal(internalStatus(fifoThird.app.applicationId),
    'consent_complete');
});

check('payment-deadline expiry releases and promotes in one run', () => {
  // Deadline instant itself is still valid.
  sql(`update reel_private.application_reservation
       set payment_deadline = clock_timestamp() + interval '30 seconds'
       where application_id = ${uuid(fifoSecond.app.applicationId)}
         and status = 'tentative'`);
  assert.equal(workerProcess(fifoSecond.app.applicationId).action,
    'noop');
  assert.equal(internalStatus(fifoSecond.app.applicationId),
    'payment_pending');
  sql(`update reel_private.application_reservation
       set payment_deadline = clock_timestamp() - interval '1 second'
       where application_id = ${uuid(fifoSecond.app.applicationId)}
         and status = 'tentative'`);
  workerRun();
  assert.equal(internalStatus(fifoSecond.app.applicationId), 'expired');
  assert.equal(scalar(`select status
    from reel_private.application_reservation
    where application_id = ${uuid(fifoSecond.app.applicationId)}`),
    'expired');
  assert.equal(activeParticipants(fifoSecond.app.applicationId), '0');
  assert.equal(getApp(teamA.a, fifoSecond.app.applicationId).status,
    'ended');
  // The next FIFO waiter was promoted by the same run.
  assert.equal(internalStatus(fifoThird.app.applicationId),
    'payment_pending');
  assert.equal(activeParticipants(fifoThird.app.applicationId), '4');
  // Replaying the expiry is a no-op.
  assert.equal(workerProcess(fifoSecond.app.applicationId).action,
    'noop');
});

check('wait-cap expiry ends a long-waiting consent_complete', () => {
  const holderHome = makePairPlan();
  const holderAway = makePairPlan();
  const holder = applyAndConsent(holderHome, holderAway,
    holderHome.plan.planId, holderAway.plan.planId);
  assert.equal(internalStatus(holder.app.applicationId),
    'payment_pending');
  const plan2 = publishPlan(holderHome.teamId, holderHome.a,
    holderHome.b);
  const waiterAway = makePairPlan();
  const waiter = applyAndConsent(holderHome, waiterAway,
    plan2.planId, waiterAway.plan.planId);
  assert.equal(internalStatus(waiter.app.applicationId),
    'consent_complete');
  // Just inside min(consent_complete + 24h, starts - 15m): the
  // worker attempts promotion and keeps waiting on the conflict.
  sql(`update reel_private.application
       set consent_complete_at =
         clock_timestamp() - interval '24 hours'
         + interval '30 seconds'
       where id = ${uuid(waiter.app.applicationId)}`);
  assert.equal(workerProcess(waiter.app.applicationId).action,
    'waiting');
  assert.equal(internalStatus(waiter.app.applicationId),
    'consent_complete');
  sql(`update reel_private.application
       set consent_complete_at =
         clock_timestamp() - interval '24 hours'
         - interval '1 second'
       where id = ${uuid(waiter.app.applicationId)}`);
  assert.equal(workerProcess(waiter.app.applicationId).action,
    'expired');
  assert.equal(internalStatus(waiter.app.applicationId), 'expired');
  assert.equal(activeParticipants(waiter.app.applicationId), '0');
  const view = getApp(waiterAway.a, waiter.app.applicationId);
  assert.equal(view.status, 'ended');
  assert.ok(!JSON.stringify(view).includes('expired'));
});

check('worker materializes due consent expiry', () => {
  const homeW = makePairPlan();
  const awayW = makePairPlan();
  const digest = termsDigest(homeW.plan.planId, awayW.plan.planId);
  const app = createApp(homeW.a, homeW.plan.planId, awayW.plan.planId,
    digest);
  sql(`update reel_private.application
       set consent_deadline = clock_timestamp() - interval '1 second'
       where id = ${uuid(app.applicationId)}`);
  assert.equal(workerProcess(app.applicationId).action, 'expired');
  assert.equal(internalStatus(app.applicationId), 'expired');
});

// --- Eligibility re-judgment at acquisition ------------------------
check('restricted party blocks acquisition until restored', () => {
  const homeR = makePairPlan();
  const awayR = makePairPlan();
  const digest = termsDigest(homeR.plan.planId, awayR.plan.planId);
  const app = createApp(homeR.a, homeR.plan.planId, awayR.plan.planId,
    digest);
  decide(homeR.b, app.applicationId, 'consent', digest);
  decide(awayR.a, app.applicationId, 'consent', digest);
  // Restriction lands after awayR.b's consent is the only one
  // missing is impossible (restricted cannot consent), so the
  // restricted party is homeR.b, who already consented.
  sql(`update reel_private.user_account
       set account_state = 'restricted'
       where id = ${uuid(homeR.b.id)}`);
  const done = decide(awayR.b, app.applicationId, 'consent', digest);
  assert.equal(internalStatus(app.applicationId), 'consent_complete');
  assert.equal(done.projectionStatus, 'consent_in_progress');
  assert.equal(done.reservation, null);
  assert.equal(activeParticipants(app.applicationId), '0');
  sql(`update reel_private.user_account
       set account_state = 'normal'
       where id = ${uuid(homeR.b.id)}`);
  assert.equal(workerProcess(app.applicationId).action, 'acquired');
  assert.equal(internalStatus(app.applicationId), 'payment_pending');
});

check('photo-disclosure OFF does not block in-flight acquisition', () => {
  const homeP = makePairPlan();
  const awayP = makePairPlan();
  const digest = termsDigest(homeP.plan.planId, awayP.plan.planId);
  const app = createApp(homeP.a, homeP.plan.planId, awayP.plan.planId,
    digest);
  decide(homeP.b, app.applicationId, 'consent', digest);
  decide(awayP.a, app.applicationId, 'consent', digest);
  sql(`update reel_private.profile
       set candidate_photo_disclosure = false
       where account_id = ${uuid(awayP.b.id)}`);
  const done = decide(awayP.b, app.applicationId, 'consent', digest);
  assert.equal(internalStatus(app.applicationId), 'payment_pending');
  assert.equal(done.reservation.state, 'tentative');
  // Photo access is still revoked for the OFF member.
  assert.deepEqual(
    getApp(homeP.a, app.applicationId).opponentMembers
      .find(member => member.slot === 'b').photos, []);
});

check('plan change releases reservation and re-acquires on re-consent', () => {
  const homeC = makePairPlan();
  const awayC = makePairPlan();
  const first = applyAndConsent(homeC, awayC,
    homeC.plan.planId, awayC.plan.planId);
  assert.equal(internalStatus(first.app.applicationId),
    'payment_pending');
  const current = call(homeC.a,
    `public.plan_get(${uuid(homeC.plan.planId)})`).data;
  call(homeC.a, `public.plan_update(${uuid(homeC.plan.planId)},
    ${current.revision}, array['coffee'],
    '${starts}'::timestamptz, '${ends}'::timestamptz,
    '마포구', false, null::jsonb, ${uuid(randomUUID())})`);
  assert.equal(internalStatus(first.app.applicationId),
    'reconsent_required');
  assert.equal(activeReservation(first.app.applicationId), '0');
  // The released reservation's acquired notice is revoked too.
  assert.ok(!JSON.stringify(
    call(homeC.a, 'public.formation_inbox_list(100)').data)
    .includes('reservation.acquired'));
  assert.equal(activeParticipants(first.app.applicationId), '0');
  republishPlan(homeC.a, homeC.b, homeC.plan.planId);
  const digest = getApp(homeC.a, first.app.applicationId)
    .terms.termsDigest;
  decide(homeC.a, first.app.applicationId, 'consent', digest);
  decide(homeC.b, first.app.applicationId, 'consent', digest);
  decide(awayC.a, first.app.applicationId, 'consent', digest);
  const done = decide(awayC.b, first.app.applicationId, 'consent',
    digest);
  assert.equal(internalStatus(first.app.applicationId),
    'payment_pending');
  assert.equal(done.reservation.state, 'tentative');
  // History kept: one released row, one active row, generation 2.
  assert.equal(scalar(`select count(*)
    from reel_private.application_reservation
    where application_id = ${uuid(first.app.applicationId)}`), '2');
  assert.equal(scalar(`select consent_generation
    from reel_private.application_reservation
    where application_id = ${uuid(first.app.applicationId)}
      and status = 'tentative'`), '2');
  assert.equal(activeParticipants(first.app.applicationId), '4');
});

// --- [start, end) boundary -----------------------------------------
check('adjacent interval acquires; EXCLUDE rejects true overlap', () => {
  const homeJ = makePairPlan();
  const awayJ = makePairPlan();
  const first = applyAndConsent(homeJ, awayJ,
    homeJ.plan.planId, awayJ.plan.planId);
  assert.equal(internalStatus(first.app.applicationId),
    'payment_pending');
  // Adjacent meeting [ends, ends + 2h) for the same people.
  const adjacent = {starts: ends, ends: iso(3 * day + 5 * hour)};
  const planJ2 = publishPlan(homeJ.teamId, homeJ.a, homeJ.b, adjacent);
  const awayJ2 = makePairPlan(adjacent);
  const second = applyAndConsent(homeJ, awayJ2,
    planJ2.planId, awayJ2.plan.planId);
  assert.equal(internalStatus(second.app.applicationId),
    'payment_pending');
  assert.equal(scalar(`select count(*)
    from reel_private.participant_reservation
    where account_id = ${uuid(homeJ.a.id)}
      and status = 'tentative'`), '2');
  // Direct EXCLUDE probe: an overlapping tentative row for the
  // same account is rejected by the constraint itself, while an
  // exactly-adjacent one is accepted (then removed).
  const reservationId = scalar(`select id
    from reel_private.application_reservation
    where application_id = ${uuid(second.app.applicationId)}
      and status = 'tentative'`);
  let overlapError = '';
  try {
    sql(`insert into reel_private.participant_reservation(
           application_reservation_id, application_id, account_id,
           starts_at, ends_at, status)
         values (${uuid(reservationId)},
           ${uuid(second.app.applicationId)}, ${uuid(awayJ.a.id)},
           '${iso(3 * day + hour)}'::timestamptz,
           '${iso(3 * day + 2 * hour)}'::timestamptz, 'tentative')`);
  } catch (error) {
    overlapError = error.message;
  }
  assert.match(overlapError, /SQLSTATE=23P01/);
  sql(`insert into reel_private.participant_reservation(
         application_reservation_id, application_id, account_id,
         starts_at, ends_at, status)
       values (${uuid(reservationId)},
         ${uuid(second.app.applicationId)}, ${uuid(awayJ.a.id)},
         '${iso(3 * day - 2 * hour)}'::timestamptz,
         '${starts}'::timestamptz, 'tentative')`);
  sql(`delete from reel_private.participant_reservation
       where application_reservation_id = ${uuid(reservationId)}
         and account_id = ${uuid(awayJ.a.id)}`);
});

// --- Discovery: confirmed excludes, tentative does not -------------
check('discovery excludes confirmed overlap only', () => {
  // Unique region so the card list cannot be crowded out by
  // earlier suites' plans when run after them in local.sh.
  const region = {region: `'강남구'`};
  const basis = makePairPlan(region);
  const candidate = makePairPlan(region);
  const partner = makePairPlan(region);
  const held = applyAndConsent(candidate, partner,
    candidate.plan.planId, partner.plan.planId);
  assert.equal(internalStatus(held.app.applicationId),
    'payment_pending');
  const eligible = () => bool(
    `select reel_private.discovery_pair_eligible(
       ${uuid(basis.plan.planId)}, ${uuid(candidate.plan.planId)})`);
  const listed = () => JSON.stringify(call(basis.a,
    `public.discovery_list(${uuid(basis.plan.planId)}, null, 50, null)`)
    .data).includes(candidate.plan.planId);
  // Tentative reservation on the candidate members: still listed.
  assert.equal(eligible(), true);
  assert.equal(listed(), true);
  // Fixture-promote to confirmed (Sprint 2's writer): excluded.
  sql(`update reel_private.application_reservation
       set status = 'confirmed', confirmed_at = clock_timestamp()
       where application_id = ${uuid(held.app.applicationId)}`);
  sql(`update reel_private.participant_reservation
       set status = 'confirmed'
       where application_id = ${uuid(held.app.applicationId)}`);
  assert.equal(eligible(), false);
  assert.equal(listed(), false);
  assert.match(callError(basis.a,
    `public.application_create(${uuid(basis.plan.planId)},
      ${uuid(candidate.plan.planId)},
      '${termsDigest(basis.plan.planId, candidate.plan.planId)}',
      ${uuid(randomUUID())})`), /PT404/);
});

// --- Concurrency -----------------------------------------------------
await (async () => {
  const raceA = makePairPlan();
  const raceB = makePairPlan();
  const raceC = makePairPlan();
  const planA2 = publishPlan(raceA.teamId, raceA.a, raceA.b);
  const digestX = termsDigest(raceA.plan.planId, raceB.plan.planId);
  const appX = createApp(raceA.a, raceA.plan.planId, raceB.plan.planId,
    digestX);
  decide(raceA.b, appX.applicationId, 'consent', digestX);
  decide(raceB.a, appX.applicationId, 'consent', digestX);
  const digestY = termsDigest(planA2.planId, raceC.plan.planId);
  const appY = createApp(raceA.a, planA2.planId, raceC.plan.planId,
    digestY);
  decide(raceA.b, appY.applicationId, 'consent', digestY);
  decide(raceC.a, appY.applicationId, 'consent', digestY);
  // Both final consents race on real concurrent connections;
  // exactly one acquires, the other waits in consent_complete.
  const results = await Promise.all([
    callAsync(raceB.b,
      `public.application_consent_decide(${uuid(appX.applicationId)},
        'consent', '${digestX}', ${uuid(randomUUID())})`),
    callAsync(raceC.b,
      `public.application_consent_decide(${uuid(appY.applicationId)},
        'consent', '${digestY}', ${uuid(randomUUID())})`),
  ]);
  assert.ok(results.every(entry => entry.ok),
    JSON.stringify(results));
  const statuses = [internalStatus(appX.applicationId),
    internalStatus(appY.applicationId)].sort();
  assert.deepEqual(statuses, ['consent_complete', 'payment_pending']);
  assert.equal(scalar(`select count(*)
    from reel_private.participant_reservation
    where account_id = ${uuid(raceA.a.id)}
      and status = 'tentative'`), '1');
  passed += 1;
  console.log('PASS reservation: concurrent acquisition exactly one');
})();

await (async () => {
  // Withdraw racing the final consent: exactly one outcome, and
  // reservation rows always match the outcome.
  for (let round = 0; round < 3; round += 1) {
    const homeW = makePairPlan();
    const awayW = makePairPlan();
    const digest = termsDigest(homeW.plan.planId, awayW.plan.planId);
    const app = createApp(homeW.a, homeW.plan.planId,
      awayW.plan.planId, digest);
    decide(homeW.b, app.applicationId, 'consent', digest);
    decide(awayW.a, app.applicationId, 'consent', digest);
    await Promise.all([
      callAsync(homeW.b,
        `public.application_withdraw(${uuid(app.applicationId)},
          ${uuid(randomUUID())})`),
      callAsync(awayW.b,
        `public.application_consent_decide(${uuid(app.applicationId)},
          'consent', '${digest}', ${uuid(randomUUID())})`),
    ]);
    const status = internalStatus(app.applicationId);
    assert.ok(['withdrawn', 'payment_pending'].includes(status),
      status);
    assert.equal(activeParticipants(app.applicationId),
      status === 'payment_pending' ? '4' : '0');
  }
  passed += 1;
  console.log('PASS reservation: withdraw versus acquisition race');
})();

await (async () => {
  // Block racing the final consent: the application always ends
  // invalidated with no active reservation, whichever wins.
  for (let round = 0; round < 3; round += 1) {
    const homeB = makePairPlan();
    const awayB = makePairPlan();
    const digest = termsDigest(homeB.plan.planId, awayB.plan.planId);
    const app = createApp(homeB.a, homeB.plan.planId,
      awayB.plan.planId, digest);
    decide(homeB.b, app.applicationId, 'consent', digest);
    decide(awayB.a, app.applicationId, 'consent', digest);
    await Promise.all([
      callAsync(homeB.a,
        `public.application_safety_block(${uuid(app.applicationId)},
          'a', ${uuid(randomUUID())})`),
      callAsync(awayB.b,
        `public.application_consent_decide(${uuid(app.applicationId)},
          'consent', '${digest}', ${uuid(randomUUID())})`),
    ]);
    assert.equal(internalStatus(app.applicationId), 'invalidated');
    assert.equal(activeParticipants(app.applicationId), '0');
    assert.equal(activeReservation(app.applicationId), '0');
  }
  passed += 1;
  console.log('PASS reservation: block versus acquisition race');
})();

await (async () => {
  // Duplicate workers: concurrent runs over the same due set
  // expire/promote each application at most once.
  const homeD = makePairPlan();
  const awayD = makePairPlan();
  const held = applyAndConsent(homeD, awayD,
    homeD.plan.planId, awayD.plan.planId);
  sql(`update reel_private.application_reservation
       set payment_deadline = clock_timestamp() - interval '1 second'
       where application_id = ${uuid(held.app.applicationId)}
         and status = 'tentative'`);
  const runs = await Promise.all([0, 1, 2, 3].map(index =>
    sqlAsync(`select public.reservation_worker_run(
      100, 'dup-worker-${index}')`)));
  assert.ok(runs.every(entry => entry.ok), JSON.stringify(runs));
  assert.equal(internalStatus(held.app.applicationId), 'expired');
  assert.equal(scalar(`select count(*)
    from reel_private.application_reservation
    where application_id = ${uuid(held.app.applicationId)}
      and status = 'expired'`), '1');
  assert.equal(scalar(`select count(*) from reel_private.outbox
    where event_type = 'application.decided'
      and aggregate_id = ${uuid(held.app.applicationId)}`), '4');
  passed += 1;
  console.log('PASS reservation: duplicate worker runs are safe');
})();

// --- Lease, idempotency, grants --------------------------------------
check('worker lease claim excludes other workers until processed', () => {
  const homeL = makePairPlan();
  const awayL = makePairPlan();
  const digest = termsDigest(homeL.plan.planId, awayL.plan.planId);
  const app = createApp(homeL.a, homeL.plan.planId, awayL.plan.planId,
    digest);
  sql(`update reel_private.application
       set consent_deadline = clock_timestamp() - interval '1 second'
       where id = ${uuid(app.applicationId)}`);
  const claimed = workerCandidates(100, 'lease-owner', 300);
  assert.ok(claimed.includes(app.applicationId));
  assert.equal(workerProcess(app.applicationId, 'other-worker').action,
    'skipped');
  assert.equal(internalStatus(app.applicationId), 'applied');
  assert.equal(workerProcess(app.applicationId, 'lease-owner').action,
    'expired');
  assert.equal(scalar(`select reservation_worker_lease_owner
    from reel_private.application
    where id = ${uuid(app.applicationId)}`), '');
  assert.match(callError(homeL.a,
    `public.reservation_worker_run(10, 'nope')`), /PT404|permission/);
});

check('idempotency replay and release idempotence', () => {
  const homeI = makePairPlan();
  const awayI = makePairPlan();
  const digest = termsDigest(homeI.plan.planId, awayI.plan.planId);
  const app = createApp(homeI.a, homeI.plan.planId, awayI.plan.planId,
    digest);
  decide(homeI.b, app.applicationId, 'consent', digest);
  decide(awayI.a, app.applicationId, 'consent', digest);
  const key = randomUUID();
  const done = decide(awayI.b, app.applicationId, 'consent', digest,
    key);
  assert.equal(done.status, 'payment_pending');
  const replay = decide(awayI.b, app.applicationId, 'consent',
    digest, key);
  assert.equal(replay.status, 'payment_pending');
  assert.equal(replay.reservation.paymentDeadline,
    done.reservation.paymentDeadline);
  assert.equal(scalar(`select count(*)
    from reel_private.application_reservation
    where application_id = ${uuid(app.applicationId)}`), '1');
  assert.equal(activeParticipants(app.applicationId), '4');
  // Release hook is idempotent, including with no reservation.
  sql(`select reel_private.application_reservation_release(
    ${uuid(app.applicationId)}, 'invalidated')`);
  sql(`select reel_private.application_reservation_release(
    ${uuid(app.applicationId)}, 'invalidated')`);
  assert.equal(activeParticipants(app.applicationId), '0');
  assert.equal(scalar(`select count(*)
    from reel_private.participant_reservation
    where application_id = ${uuid(app.applicationId)}
      and status = 'released'`), '4');
});

check('grants, RLS, extension and taxonomy', () => {
  assert.equal(bool(`select relrowsecurity from pg_class
    where oid = 'reel_private.participant_reservation'::regclass`),
    true);
  assert.equal(bool(`select relrowsecurity from pg_class
    where oid = 'reel_private.application_reservation'::regclass`),
    true);
  assert.equal(scalar(`select count(*) from pg_policies
    where schemaname = 'reel_private'
      and tablename in ('participant_reservation',
                        'application_reservation')`), '0');
  assert.equal(bool(
    `select exists (select 1 from pg_extension
       where extname = 'btree_gist')
     and exists (select 1 from pg_constraint
       where conrelid =
         'reel_private.participant_reservation'::regclass
         and contype = 'x')
     and not has_table_privilege('authenticated',
       'reel_private.participant_reservation', 'select')
     and not has_table_privilege('service_role',
       'reel_private.application_reservation', 'select')
     and has_function_privilege('service_role',
       'public.reservation_worker_run(integer,text)', 'execute')
     and has_function_privilege('service_role',
       'public.reservation_worker_process(uuid,text)', 'execute')
     and has_function_privilege('service_role',
       'public.reservation_worker_candidates(integer,text,integer)',
       'execute')
     and not has_function_privilege('authenticated',
       'public.reservation_worker_run(integer,text)', 'execute')
     and not has_function_privilege('anon',
       'public.reservation_worker_process(uuid,text)', 'execute')
     and reel_private.pp_c_error_code(
       'PT409', 'RESERVATION_CONFLICT') = 'RESERVATION_CONFLICT'`),
    true);
});

console.log(`reservation-db PASS (${passed} checks)`);
