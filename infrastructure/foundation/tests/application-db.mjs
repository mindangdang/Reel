// Sprint 1 D-1 Application / Consent backend DB tests (.020):
// application creation with displayed-terms digest binding, the
// all-member explicit-consent gate, deadline boundary, the
// 10-active-outgoing cap under concurrency, symmetric dedupe,
// withdraw/decline projection privacy, Plan-change reconsent,
// block invalidation, idempotency, IDOR, and the Decision 9
// clarified photo authorization (Formation maintained,
// Discovery/Application revoked, overlap, block precedence).
// Synthetic accounts only; direct SQL fixtures stand in for
// provider-verified state, exactly like the other *-db suites.
// Runs after discovery-db in local.sh.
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
  console.log('PASS application: ' + name);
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
// .022 AUD-S1-05: business errors after the rate bucket is
// consumed return a formation_error_envelope instead of
// raising, so the bucket increment commits. Pre-consumption
// errors (validation, replay, preliminary shed, party lock)
// still raise and go through callError above.
function callEnvelope(account, expression, code) {
  const result = call(account, expression);
  assert.equal(result.error?.code, code, JSON.stringify(result));
  assert.equal(result.data, undefined);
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
        const parsed = JSON.parse(last);
        if (parsed.error) {
          resolve({ok: false, message: parsed.error.code,
            error: parsed.error});
        } else {
          resolve({ok: true, data: parsed.data});
        }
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

// --- Consent gate -------------------------------------------------
const home = makePairPlan();
const away = makePairPlan();
const digest1 = termsDigest(home.plan.planId, away.plan.planId);
let app1;
check('create binds displayed digest and records applicant consent', () => {
  assert.match(callError(home.a,
    `public.application_create(${uuid(home.plan.planId)},
      ${uuid(away.plan.planId)}, '${'0'.repeat(64)}',
      ${uuid(randomUUID())})`), /TERMS_CHANGED/);
  app1 = createApp(home.a, home.plan.planId, away.plan.planId, digest1);
  assert.equal(app1.direction, 'outgoing');
  assert.equal(app1.status, 'consenting');
  assert.equal(app1.projectionStatus, 'consent_in_progress');
  assert.equal(app1.terms.termsDigest, digest1);
  assert.equal(app1.opponentConsent, 'pending');
  assert.equal(app1.reservation, null);
  assert.deepEqual(app1.myTeamConsent.map(entry => entry.decision),
    ['consent', null]);
  assert.equal(internalStatus(app1.applicationId), 'applied');
  // Deadline is min(created + 24h, meeting start): here +24h wins.
  const gapHours = (Date.parse(app1.consentDeadline) - Date.now()) / hour;
  assert.ok(gapHours > 23 && gapHours <= 24, String(gapHours));
  // Opponent view: incoming, aggregate only, no applicant account id.
  const incoming = getApp(away.a, app1.applicationId);
  assert.equal(incoming.direction, 'incoming');
  assert.equal(incoming.opponentConsent, 'pending');
  assert.ok(!JSON.stringify(incoming).includes(home.a.id));
  assert.ok(!JSON.stringify(incoming).includes(home.b.id));
  // Received notice is listable for the target team only.
  const inbox = call(away.a, 'public.formation_inbox_list(100)').data;
  assert.ok(JSON.stringify(inbox).includes('application.received'));
  const homeInbox = call(home.a, 'public.formation_inbox_list(100)').data;
  assert.ok(!JSON.stringify(homeInbox).includes('application.received'));
});

check('all-member explicit consent gate', () => {
  // Stale digest consent is rejected, never counted.
  callEnvelope(away.a,
    `public.application_consent_decide(${uuid(app1.applicationId)},
      'consent', '${'1'.repeat(64)}', ${uuid(randomUUID())})`,
    'TERMS_CHANGED');
  const revisionBefore = getApp(home.a, app1.applicationId).revision;
  decide(home.b, app1.applicationId, 'consent', digest1);
  let view = getApp(home.a, app1.applicationId);
  assert.equal(view.opponentConsent, 'pending');
  assert.equal(internalStatus(app1.applicationId), 'consenting');
  decide(away.a, app1.applicationId, 'consent', digest1);
  // One opponent consent is not distinguishable from none, and
  // individual consents never move the public revision.
  view = getApp(home.a, app1.applicationId);
  assert.equal(view.revision, revisionBefore);
  assert.deepEqual(view.opponentMembers.map(member => member.slot),
    ['a', 'b']);
  assert.ok(view.opponentMembers.every(
    member => member.photos.length === 1));
  assert.equal(view.opponentConsent, 'pending');
  assert.equal(view.projectionStatus, 'consent_in_progress');
  assert.ok(!JSON.stringify(view).includes(away.a.id));
  const done = decide(away.b, app1.applicationId, 'consent', digest1);
  // D-2 (.021): consent completion atomically acquires the
  // tentative reservation, so an uncontended application lands in
  // payment_pending instead of resting in consent_complete.
  assert.equal(internalStatus(app1.applicationId), 'payment_pending');
  assert.equal(done.opponentConsent, 'complete');
  assert.equal(done.projectionStatus, 'payment_pending');
  assert.equal(done.reservation.state, 'tentative');
  const revision = done.revision;
  callEnvelope(away.b,
    `public.application_consent_decide(${uuid(app1.applicationId)},
      'consent', '${digest1}', ${uuid(randomUUID())})`,
    'INVALID_STATE');
  assert.equal(getApp(home.a, app1.applicationId).revision, revision);
  const inbox = call(home.a, 'public.formation_inbox_list(100)').data;
  assert.ok(JSON.stringify(inbox)
    .includes('application.consent_complete'));
});

check('consent withdrawal after payment-pending is rejected', () => {
  // Withdrawal before payment-pending (including the D-2
  // consent_complete wait) is covered in reservation-db; here the
  // reservation is already held, so withdrawal is closed
  // (Decision 2) until a cascade or the worker ends it.
  callEnvelope(away.a,
    `public.application_consent_decide(${uuid(app1.applicationId)},
      'withdraw', '${digest1}', ${uuid(randomUUID())})`,
    'INVALID_STATE');
  assert.equal(internalStatus(app1.applicationId), 'payment_pending');
  call(away.a, `public.plan_pause(${uuid(away.plan.planId)},
    ${uuid(randomUUID())})`);
  assert.equal(internalStatus(app1.applicationId), 'invalidated');
  assert.equal(getApp(home.a, app1.applicationId).status, 'ended');
});

// --- Symmetric dedupe, withdraw actors, decline projection --------
const home2 = makePairPlan();
const away2 = makePairPlan();
const digest2 = termsDigest(home2.plan.planId, away2.plan.planId);
const app2 = createApp(home2.a, home2.plan.planId, away2.plan.planId,
  digest2);
check('symmetric and same-direction duplicates reject the later request', () => {
  const reverseDigest = termsDigest(away2.plan.planId, home2.plan.planId);
  callEnvelope(away2.a,
    `public.application_create(${uuid(away2.plan.planId)},
      ${uuid(home2.plan.planId)}, '${reverseDigest}',
      ${uuid(randomUUID())})`, 'INVALID_STATE');
  callEnvelope(home2.b,
    `public.application_create(${uuid(home2.plan.planId)},
      ${uuid(away2.plan.planId)}, '${digest2}',
      ${uuid(randomUUID())})`, 'INVALID_STATE');
});

check('any applicant teammate withdraws; target cannot withdraw', () => {
  assert.match(callError(away2.a,
    `public.application_withdraw(${uuid(app2.applicationId)},
      ${uuid(randomUUID())})`), /PT403/);
  const ended = call(home2.b,
    `public.application_withdraw(${uuid(app2.applicationId)},
      ${uuid(randomUUID())})`).data;
  assert.equal(ended.status, 'ended');
  assert.equal(internalStatus(app2.applicationId), 'withdrawn');
  // Duplicate withdraw with a fresh key is an idempotent success.
  const again = call(home2.a,
    `public.application_withdraw(${uuid(app2.applicationId)},
      ${uuid(randomUUID())})`).data;
  assert.equal(again.status, 'ended');
});

check('decline exposes result only, never the person or a reason', () => {
  const app = createApp(home2.a, home2.plan.planId, away2.plan.planId,
    digest2);
  const ended = decide(away2.b, app.applicationId, 'decline', digest2);
  assert.equal(ended.status, 'ended');
  const view = getApp(home2.a, app.applicationId);
  assert.equal(view.status, 'ended');
  assert.equal(view.projectionStatus, 'ended');
  // .022 P2-2: the ended DTO is result-only -- no opponent
  // members, terms or consent detail on either side.
  assert.equal(view.opponentConsent, null);
  assert.deepEqual(view.opponentMembers, []);
  assert.deepEqual(view.myTeamConsent, []);
  assert.equal(view.terms, null);
  assert.equal(view.opponentPlanId, null);
  const raw = JSON.stringify(view);
  assert.ok(!raw.includes(away2.b.id));
  assert.ok(!raw.includes('declined'));
  const inbox = call(home2.a, 'public.formation_inbox_list(100)').data;
  const decided = JSON.stringify(inbox);
  assert.ok(decided.includes('application.decided'));
  assert.ok(!decided.includes(away2.b.id));
  // Relation notices are revoked at termination; only the decided
  // result stays listable for the target team.
  const awayInbox = JSON.stringify(
    call(away2.a, 'public.formation_inbox_list(100)').data);
  assert.ok(!awayInbox.includes('application.received'));
  assert.ok(awayInbox.includes('application.decided'));
});

// --- Deadline boundary and expiry ---------------------------------
check('consent deadline boundary and expiry materialization', () => {
  const home3 = makePairPlan();
  const away3 = makePairPlan();
  const digest = termsDigest(home3.plan.planId, away3.plan.planId);
  const app = createApp(home3.a, home3.plan.planId, away3.plan.planId,
    digest);
  // Just inside the deadline a consent still counts (the deadline
  // instant itself is valid by the strict-greater-than rule).
  sql(`update reel_private.application
       set consent_deadline = clock_timestamp() + interval '10 seconds'
       where id = ${uuid(app.applicationId)}`);
  decide(away3.a, app.applicationId, 'consent', digest);
  assert.equal(internalStatus(app.applicationId), 'consenting');
  // Past the deadline the next decision materializes expiry and
  // returns the ended result; no late consent is recorded.
  sql(`update reel_private.application
       set consent_deadline = clock_timestamp() - interval '1 second'
       where id = ${uuid(app.applicationId)}`);
  const ended = decide(away3.b, app.applicationId, 'consent', digest);
  assert.equal(ended.status, 'ended');
  assert.equal(internalStatus(app.applicationId), 'expired');
  assert.equal(scalar(`select count(*) from
    reel_private.application_consent
    where application_id = ${uuid(app.applicationId)}
      and account_id = ${uuid(away3.b.id)}`), '0');
  // The pair is free again after expiry.
  const fresh = createApp(home3.a, home3.plan.planId, away3.plan.planId,
    digest);
  assert.equal(fresh.projectionStatus, 'consent_in_progress');
  // A due application also reads as ended through application_get.
  sql(`update reel_private.application
       set consent_deadline = clock_timestamp() - interval '1 second'
       where id = ${uuid(fresh.applicationId)}`);
  assert.equal(getApp(home3.a, fresh.applicationId).status, 'ended');
  assert.equal(internalStatus(fresh.applicationId), 'expired');
});

// --- Plan change reconsent and pause invalidation -----------------
check('plan change requires re-consent on the new digest', () => {
  const home4 = makePairPlan();
  const away4 = makePairPlan();
  const digest = termsDigest(home4.plan.planId, away4.plan.planId);
  const app = createApp(home4.a, home4.plan.planId, away4.plan.planId,
    digest);
  decide(home4.b, app.applicationId, 'consent', digest);
  decide(away4.a, app.applicationId, 'consent', digest);
  const deadlineBefore = scalar(`select consent_deadline
    from reel_private.application where id = ${uuid(app.applicationId)}`);
  const current = call(home4.a,
    `public.plan_get(${uuid(home4.plan.planId)})`).data;
  call(home4.a, `public.plan_update(${uuid(home4.plan.planId)},
    ${current.revision}, array['coffee','walk'],
    '${iso(3 * day + hour)}'::timestamptz,
    '${iso(3 * day + 4 * hour)}'::timestamptz,
    '마포구', false, null::jsonb, ${uuid(randomUUID())})`);
  assert.equal(internalStatus(app.applicationId), 'reconsent_required');
  const view = getApp(away4.a, app.applicationId);
  assert.equal(view.status, 'reconsent_required');
  assert.notEqual(view.terms.termsDigest, digest);
  // Prior consents no longer count on the new digest.
  assert.equal(view.opponentConsent, 'pending');
  assert.deepEqual(view.myTeamConsent.map(entry => entry.decision),
    [null, null]);
  // The original deadline is kept (capped at the new start).
  assert.equal(scalar(`select consent_deadline
    from reel_private.application
    where id = ${uuid(app.applicationId)}`), deadlineBefore);
  const inbox = call(away4.a, 'public.formation_inbox_list(100)').data;
  assert.ok(JSON.stringify(inbox)
    .includes('application.reconsent_required'));
  // Old-digest consent is rejected. Consent is also blocked
  // while the changed Plan is unpublished (condition change
  // pauses exposure until both teammates re-approve).
  callEnvelope(home4.a,
    `public.application_consent_decide(${uuid(app.applicationId)},
      'consent', '${digest}', ${uuid(randomUUID())})`,
    'TERMS_CHANGED');
  const next = view.terms.termsDigest;
  callEnvelope(home4.a,
    `public.application_consent_decide(${uuid(app.applicationId)},
      'consent', '${next}', ${uuid(randomUUID())})`,
    'INVALID_STATE');
  republishPlan(home4.a, home4.b, home4.plan.planId);
  decide(home4.a, app.applicationId, 'consent', next);
  decide(home4.b, app.applicationId, 'consent', next);
  decide(away4.a, app.applicationId, 'consent', next);
  decide(away4.b, app.applicationId, 'consent', next);
  assert.equal(internalStatus(app.applicationId), 'payment_pending');
});

check('identical-terms plan change still requires full re-consent', () => {
  const home4b = makePairPlan();
  const away4b = makePairPlan();
  const digest = termsDigest(home4b.plan.planId, away4b.plan.planId);
  const app = createApp(home4b.a, home4b.plan.planId,
    away4b.plan.planId, digest);
  decide(home4b.b, app.applicationId, 'consent', digest);
  decide(away4b.a, app.applicationId, 'consent', digest);
  decide(away4b.b, app.applicationId, 'consent', digest);
  assert.equal(internalStatus(app.applicationId), 'payment_pending');
  // Rewriting the identical conditions yields the identical
  // digest, but the consent generation moves: prior consents are
  // inert and everyone must re-consent (Decision 8).
  const current = call(home4b.a,
    `public.plan_get(${uuid(home4b.plan.planId)})`).data;
  call(home4b.a, `public.plan_update(${uuid(home4b.plan.planId)},
    ${current.revision}, array['coffee'],
    '${starts}'::timestamptz, '${ends}'::timestamptz,
    '마포구', false, null::jsonb, ${uuid(randomUUID())})`);
  assert.equal(internalStatus(app.applicationId), 'reconsent_required');
  const view = getApp(home4b.a, app.applicationId);
  assert.equal(view.terms.termsDigest, digest);
  assert.deepEqual(view.myTeamConsent.map(entry => entry.decision),
    [null, null]);
  assert.equal(view.opponentConsent, 'pending');
  republishPlan(home4b.a, home4b.b, home4b.plan.planId);
  decide(home4b.a, app.applicationId, 'consent', digest);
  assert.notEqual(internalStatus(app.applicationId), 'payment_pending');
  decide(home4b.b, app.applicationId, 'consent', digest);
  decide(away4b.a, app.applicationId, 'consent', digest);
  decide(away4b.b, app.applicationId, 'consent', digest);
  assert.equal(internalStatus(app.applicationId), 'payment_pending');
});

check('gender condition change blocks consent until cured', () => {
  const home4c = makePairPlan();
  const away4c = makePairPlan();
  const digest = termsDigest(home4c.plan.planId, away4c.plan.planId);
  const app = createApp(home4c.a, home4c.plan.planId,
    away4c.plan.planId, digest);
  const current = call(home4c.a,
    `public.plan_get(${uuid(home4c.plan.planId)})`).data;
  call(home4c.a, `public.plan_update(${uuid(home4c.plan.planId)},
    ${current.revision}, array['coffee'],
    '${starts}'::timestamptz, '${ends}'::timestamptz,
    '마포구', false,
    '{"allowedCompositions":[["female","female"]]}'::jsonb,
    ${uuid(randomUUID())})`);
  assert.equal(internalStatus(app.applicationId), 'reconsent_required');
  republishPlan(home4c.a, home4c.b, home4c.plan.planId);
  const view = getApp(away4c.a, app.applicationId);
  // The opponent composition (female+male) no longer satisfies
  // the hard filter, so consent cannot complete on these terms.
  callEnvelope(away4c.a,
    `public.application_consent_decide(${uuid(app.applicationId)},
      'consent', '${view.terms.termsDigest}',
      ${uuid(randomUUID())})`, 'INVALID_STATE');
  assert.equal(internalStatus(app.applicationId), 'reconsent_required');
});

check('plan pause invalidates in-flight applications', () => {
  const home5 = makePairPlan();
  const away5 = makePairPlan();
  const digest = termsDigest(home5.plan.planId, away5.plan.planId);
  const app = createApp(home5.a, home5.plan.planId, away5.plan.planId,
    digest);
  call(away5.a, `public.plan_pause(${uuid(away5.plan.planId)},
    ${uuid(randomUUID())})`);
  assert.equal(internalStatus(app.applicationId), 'invalidated');
  assert.equal(getApp(home5.a, app.applicationId).status, 'ended');
});

// --- Block cascade -------------------------------------------------
check('block invalidates and unblock never restores', () => {
  const home6 = makePairPlan();
  const away6 = makePairPlan();
  const digest = termsDigest(home6.plan.planId, away6.plan.planId);
  const app = createApp(home6.a, home6.plan.planId, away6.plan.planId,
    digest);
  // The client blocks through the opaque opponent slot; the
  // account id is resolved server-side only.
  call(home6.a, `public.application_safety_block(
    ${uuid(app.applicationId)}, 'a', ${uuid(randomUUID())})`);
  assert.equal(internalStatus(app.applicationId), 'invalidated');
  assert.equal(getApp(away6.a, app.applicationId).status, 'ended');
  call(home6.a, `public.safety_unblock(${uuid(away6.a.id)},
    ${uuid(randomUUID())})`);
  assert.equal(internalStatus(app.applicationId), 'invalidated');
  // A fresh application after unblock is a new explicit act.
  const fresh = createApp(home6.a, home6.plan.planId, away6.plan.planId,
    digest);
  assert.equal(fresh.projectionStatus, 'consent_in_progress');
});

check('report through the opaque opponent slot', () => {
  const home6b = makePairPlan();
  const away6b = makePairPlan();
  const digest = termsDigest(home6b.plan.planId, away6b.plan.planId);
  const app = createApp(home6b.a, home6b.plan.planId,
    away6b.plan.planId, digest);
  const reported = call(home6b.a, `public.application_safety_report(
    ${uuid(app.applicationId)}, 'b', 'rude', 'fixture statement',
    ${uuid(randomUUID())})`).data;
  assert.ok(reported.report.reportId);
  assert.equal(scalar(`select target from reel_private.safety_report
    where id = ${uuid(reported.report.reportId)}`), away6b.b.id);
  assert.match(callError(home6b.a,
    `public.application_safety_block(${uuid(app.applicationId)},
      'c', ${uuid(randomUUID())})`), /PT422/);
  // A report does not end the application.
  assert.equal(internalStatus(app.applicationId), 'applied');
});

// --- Idempotency and IDOR ------------------------------------------
check('idempotency replay and payload conflict', () => {
  const home7 = makePairPlan();
  const away7 = makePairPlan();
  const digest = termsDigest(home7.plan.planId, away7.plan.planId);
  const key = randomUUID();
  const first = createApp(home7.a, home7.plan.planId, away7.plan.planId,
    digest, key);
  const replay = createApp(home7.a, home7.plan.planId, away7.plan.planId,
    digest, key);
  assert.equal(replay.applicationId, first.applicationId);
  assert.equal(scalar(`select count(*) from reel_private.application
    where applicant_team_id = ${uuid(home7.teamId)}`), '1');
  assert.match(callError(home7.a,
    `public.application_create(${uuid(home7.plan.planId)},
      ${uuid(away7.plan.planId)}, '${'2'.repeat(64)}',
      ${uuid(key)})`), /IDEMPOTENCY_KEY_CONFLICT/);
  const decideKey = randomUUID();
  const decided = decide(away7.a, first.applicationId, 'consent',
    digest, decideKey);
  const decidedReplay = decide(away7.a, first.applicationId, 'consent',
    digest, decideKey);
  assert.equal(decidedReplay.revision, decided.revision);
  assert.match(callError(away7.a,
    `public.application_consent_decide(${uuid(first.applicationId)},
      'decline', '${digest}', ${uuid(decideKey)})`),
    /IDEMPOTENCY_KEY_CONFLICT/);
});

check('IDOR and list direction isolation', () => {
  const outsider = makeAccount({gender: 'male'});
  const home8 = makePairPlan();
  const away8 = makePairPlan();
  const digest = termsDigest(home8.plan.planId, away8.plan.planId);
  const app = createApp(home8.a, home8.plan.planId, away8.plan.planId,
    digest);
  for (const expression of [
    `public.application_get(${uuid(app.applicationId)})`,
    `public.application_consent_decide(${uuid(app.applicationId)},
      'consent', '${digest}', ${uuid(randomUUID())})`,
    `public.application_withdraw(${uuid(app.applicationId)},
      ${uuid(randomUUID())})`,
    `public.application_photo_access(${uuid(app.applicationId)},
      ${uuid(away8.a.photoIds[0])})`,
    `public.application_get(${uuid(randomUUID())})`,
  ]) {
    assert.match(callError(outsider, expression), /PT404/);
  }
  const outgoing = call(home8.a,
    `public.application_list_mine('outgoing')`).data.applications;
  assert.ok(outgoing.some(entry =>
    entry.applicationId === app.applicationId));
  const incoming = call(home8.a,
    `public.application_list_mine('incoming')`).data.applications;
  assert.ok(!incoming.some(entry =>
    entry.applicationId === app.applicationId));
  const awayIncoming = call(away8.b,
    `public.application_list_mine('incoming')`).data.applications;
  assert.ok(awayIncoming.some(entry =>
    entry.applicationId === app.applicationId
    && entry.direction === 'incoming'));
  assert.match(callError(home8.a,
    `public.application_list_mine('sideways')`), /PT422/);
  // Stale card: a paused opponent Plan is existence-hidden.
  call(away8.a, `public.plan_pause(${uuid(away8.plan.planId)},
    ${uuid(randomUUID())})`);
  assert.match(callError(home8.a,
    `public.application_create(${uuid(home8.plan.planId)},
      ${uuid(away8.plan.planId)}, '${digest}',
      ${uuid(randomUUID())})`), /PT404/);
});

// --- Decision 9 clarified photo authorization ----------------------
check('photo disclosure OFF: formation kept, discovery/application revoked', () => {
  const home9 = makePairPlan();
  const away9 = makePairPlan();
  const digest = termsDigest(home9.plan.planId, away9.plan.planId);
  const app = createApp(home9.a, home9.plan.planId, away9.plan.planId,
    digest);
  // Application relation issues a token while disclosure is ON.
  const issued = call(home9.a, `public.application_photo_access(
    ${uuid(app.applicationId)}, ${uuid(away9.a.photoIds[0])})`).data;
  assert.equal(issued.photoKind, 'REAL');
  assert.ok(!JSON.stringify(issued).includes(away9.a.id));
  const resolved = JSON.parse(scalar(
    `select public.discovery_photo_resolve('${issued.issueToken}')`));
  assert.equal(resolved.data.objectName,
    `${away9.a.id}/${away9.a.photoIds[0]}.png`);
  // Withdrawal revokes Discovery and Application issuance at once,
  // keeps the in-flight application, and consent may still proceed.
  sql(`update reel_private.profile
       set candidate_photo_disclosure = false
       where account_id = ${uuid(away9.a.id)}`);
  assert.match(callError(home9.a, `public.application_photo_access(
    ${uuid(app.applicationId)}, ${uuid(away9.a.photoIds[0])})`),
    /PT404/);
  assert.match(callError(home9.a, `public.discovery_photo_access(
    ${uuid(home9.plan.planId)}, ${uuid(away9.plan.planId)},
    ${uuid(away9.a.photoIds[0])})`), /PT404/);
  assert.equal(internalStatus(app.applicationId), 'applied');
  // The DTO drops the withdrawn member's photo references too.
  const offView = getApp(home9.a, app.applicationId);
  assert.deepEqual(
    offView.opponentMembers.find(member => member.slot === 'a')
      .photos, []);
  assert.equal(
    offView.opponentMembers.find(member => member.slot === 'b')
      .photos.length, 1);
  decide(away9.a, app.applicationId, 'consent', digest);
  // A new application to that team is blocked by the hard filter.
  const home9b = publishPlan(home9.teamId, home9.a, home9.b, {
    codes: `array['walk']`,
  });
  assert.match(callError(home9.a,
    `public.application_create(${uuid(home9b.planId)},
      ${uuid(away9.plan.planId)},
      '${termsDigest(home9b.planId, away9.plan.planId)}',
      ${uuid(randomUUID())})`), /PT404/);
  // The Formation relation (current teammate) is untouched by OFF.
  sql(`update reel_private.profile
       set candidate_photo_disclosure = false
       where account_id = ${uuid(home9.b.id)}`);
  const formation = call(home9.a,
    `public.formation_photo_access(${uuid(home9.b.photoIds[0])})`).data;
  assert.equal(formation.photoKind, 'REAL');
  sql(`update reel_private.profile
       set candidate_photo_disclosure = true
       where account_id in (${uuid(away9.a.id)}, ${uuid(home9.b.id)})`);
  // Re-disclosure re-evaluates and restores application issuance.
  assert.equal(call(home9.a, `public.application_photo_access(
    ${uuid(app.applicationId)}, ${uuid(away9.a.photoIds[0])})`)
    .data.photoKind, 'REAL');
});

check('photo overlap: independent formation authorization, block wins', () => {
  // home10.a and away10.a are also teammates in a second Team, so a
  // Formation authorization overlaps the Application relation.
  const home10 = makePairPlan();
  const away10 = makePairPlan();
  const overlapTeam = makeTeam(home10.a, away10.a);
  assert.ok(overlapTeam);
  const digest = termsDigest(home10.plan.planId, away10.plan.planId);
  const app = createApp(home10.a, home10.plan.planId, away10.plan.planId,
    digest);
  sql(`update reel_private.profile
       set candidate_photo_disclosure = false
       where account_id = ${uuid(away10.a.id)}`);
  // Application issuance is revoked, Formation issuance still works
  // through its independent authorization.
  assert.match(callError(home10.a, `public.application_photo_access(
    ${uuid(app.applicationId)}, ${uuid(away10.a.photoIds[0])})`),
    /PT404/);
  assert.equal(call(home10.a,
    `public.formation_photo_access(${uuid(away10.a.photoIds[0])})`)
    .data.photoKind, 'REAL');
  // A block takes precedence over every relation.
  sql(`insert into reel_private.formation_block(blocker, blocked)
       values (${uuid(home10.a.id)}, ${uuid(away10.a.id)})`);
  assert.match(callError(home10.a,
    `public.formation_photo_access(${uuid(away10.a.photoIds[0])})`),
    /PT404/);
  assert.match(callError(home10.a, `public.application_photo_access(
    ${uuid(app.applicationId)}, ${uuid(away10.a.photoIds[0])})`),
    /PT404/);
  assert.equal(internalStatus(app.applicationId), 'invalidated');
});

// --- Quota: incoming excluded, cap under concurrency ---------------
const quotaHome = makePairPlan();
const quotaTargets = [];
for (let i = 0; i < 12; i += 1) quotaTargets.push(makePairPlan());
check('incoming applications do not consume the outgoing cap', () => {
  // Ten incoming applications to quotaHome, then quotaHome can
  // still send its own first outgoing application.
  for (let i = 0; i < 10; i += 1) {
    const target = quotaTargets[i];
    createApp(target.a, target.plan.planId, quotaHome.plan.planId,
      termsDigest(target.plan.planId, quotaHome.plan.planId));
  }
  const outgoing = createApp(quotaHome.a, quotaHome.plan.planId,
    quotaTargets[10].plan.planId,
    termsDigest(quotaHome.plan.planId, quotaTargets[10].plan.planId));
  assert.equal(outgoing.direction, 'outgoing');
});

check('active outgoing cap is 10 and terminal rows are excluded', () => {
  const capHome = makePairPlan();
  const sent = [];
  for (let i = 0; i < 10; i += 1) {
    const target = quotaTargets[i];
    sent.push(createApp(capHome.a, capHome.plan.planId,
      target.plan.planId,
      termsDigest(capHome.plan.planId, target.plan.planId)));
  }
  const extra = quotaTargets[10];
  callEnvelope(capHome.b,
    `public.application_create(${uuid(capHome.plan.planId)},
      ${uuid(extra.plan.planId)},
      '${termsDigest(capHome.plan.planId, extra.plan.planId)}',
      ${uuid(randomUUID())})`, 'QUOTA_EXCEEDED');
  // Ending one frees exactly one slot.
  call(capHome.b, `public.application_withdraw(
    ${uuid(sent[0].applicationId)}, ${uuid(randomUUID())})`);
  const freed = createApp(capHome.b, capHome.plan.planId,
    extra.plan.planId,
    termsDigest(capHome.plan.planId, extra.plan.planId));
  assert.equal(freed.direction, 'outgoing');
});

await (async () => {
  const raceHome = makePairPlan();
  for (let i = 0; i < 9; i += 1) {
    const target = quotaTargets[i];
    createApp(raceHome.a, raceHome.plan.planId, target.plan.planId,
      termsDigest(raceHome.plan.planId, target.plan.planId));
  }
  assert.equal(scalar(`select count(*) from reel_private.application
    where applicant_team_id = ${uuid(raceHome.teamId)}
      and reel_private.application_is_active(status)`), '9');
  const attempts = await Promise.all([9, 10].map(index => {
    const target = quotaTargets[index];
    return callAsync(raceHome.b,
      `public.application_create(${uuid(raceHome.plan.planId)},
        ${uuid(target.plan.planId)},
        '${termsDigest(raceHome.plan.planId, target.plan.planId)}',
        ${uuid(randomUUID())})`);
  }));
  assert.equal(attempts.filter(entry => entry.ok).length, 1);
  assert.match(attempts.find(entry => !entry.ok).message,
    /QUOTA_EXCEEDED/);
  assert.equal(scalar(`select count(*) from reel_private.application
    where applicant_team_id = ${uuid(raceHome.teamId)}
      and reel_private.application_is_active(status)`), '10');
  passed += 1;
  console.log('PASS application: outgoing cap holds under concurrency');
})();

check('grants, RLS and taxonomy', () => {
  assert.equal(bool(`select relrowsecurity from pg_class
    where oid = 'reel_private.application'::regclass`), true);
  assert.equal(scalar(`select count(*) from pg_policies
    where schemaname = 'reel_private'
      and tablename in ('application', 'application_consent')`), '0');
  assert.equal(bool(
    `select not has_table_privilege('authenticated',
       'reel_private.application', 'select')
     and not has_table_privilege('service_role',
       'reel_private.application_consent', 'select')
     and has_function_privilege('authenticated',
       'public.application_create(uuid,uuid,text,uuid)', 'execute')
     and has_function_privilege('authenticated',
       'public.application_consent_decide(uuid,text,text,uuid)',
       'execute')
     and has_function_privilege('authenticated',
       'public.application_withdraw(uuid,uuid)', 'execute')
     and has_function_privilege('authenticated',
       'public.application_get(uuid)', 'execute')
     and has_function_privilege('authenticated',
       'public.application_list_mine(text)', 'execute')
     and has_function_privilege('authenticated',
       'public.application_photo_access(uuid,uuid)', 'execute')
     and has_function_privilege('authenticated',
       'public.application_safety_block(uuid,text,uuid)', 'execute')
     and has_function_privilege('authenticated',
       'public.application_safety_report(uuid,text,text,text,uuid)',
       'execute')
     and not has_table_privilege('authenticated',
       'reel_private.application_outgoing_counter', 'select')
     and not has_table_privilege('service_role',
       'reel_private.application_notice_queue', 'select')
     and not has_function_privilege('anon',
       'public.application_create(uuid,uuid,text,uuid)', 'execute')
     and not has_function_privilege('service_role',
       'public.application_create(uuid,uuid,text,uuid)', 'execute')
     and reel_private.pp_c_error_code('PT409', 'TERMS_CHANGED')
       = 'STATE_CONFLICT'`), true);
});

console.log(`application-db PASS (${passed} checks)`);
