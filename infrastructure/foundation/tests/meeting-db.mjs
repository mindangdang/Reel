// Sprint 2 S2-C/D Meeting Lifecycle DB tests (.025):
// Owner decisions 1-7 (2026-12-26) -- delayed-approval
// refund without revival, personal cancellation fault,
// venue first-set/change-consent, questions (quota 3,
// parties-only, tombstone, daily-share answer), group chat
// window + 7d read + 90d purge with report preservation,
// attendance check-in (200m/100m/window, no raw GPS),
// settlement (attendee refund, fault held, 48h dispute,
// operator review, equal-split record, no payout line),
// interest/after/friendship, block/restricted/non-participant
// gates, concurrency (quota race, duplicate webhook,
// chat-close race). Synthetic accounts only; direct SQL
// fixtures move clocks exactly like the other *-db suites.
// Runs after payment-db in local.sh.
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
  console.log('PASS payment: ' + name);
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

// --- Payment helpers -------------------------------------------------
let eventSeq = 0;
const ingest = (eventType, payload, eventId) => JSON.parse(scalar(
  `select public.payment_provider_event_ingest('fake',
     '${eventId || 'evt-' + (++eventSeq) + '-' + randomUUID()}',
     '${eventType}', '${JSON.stringify(payload)}'::jsonb)`)).data;
const intentCreate = (account, applicationId, key) =>
  call(account, `public.payment_intent_create(
    ${uuid(applicationId)}, ${uuid(key || randomUUID())})`).data;
const payStatus = (account, applicationId) =>
  call(account, `public.payment_status(${uuid(applicationId)})`).data;
const payCancel = (account, applicationId, key) =>
  call(account, `public.payment_cancel(
    ${uuid(applicationId)}, ${uuid(key || randomUUID())})`).data;
function approve(account, applicationId, overrides = {}) {
  const intent = intentCreate(account, applicationId);
  const result = ingest('payment.approved', {
    intentId: intent.intentId,
    providerPaymentRef: overrides.ref || 'fake-pay-' + randomUUID(),
    amountKrw: overrides.amountKrw ?? 10000,
    currency: overrides.currency ?? 'KRW',
    approvedAt: overrides.approvedAt || new Date().toISOString(),
  }, overrides.eventId);
  return {intent, result};
}
const obligationState = (applicationId, accountId) => scalar(
  `select status from reel_private.payment_obligation
   where application_id = ${uuid(applicationId)}
     and account_id = ${uuid(accountId)}
   order by created_at desc limit 1`);
const refundCount = (applicationId, status) => scalar(
  `select count(*) from reel_private.payment_refund r
   join reel_private.payment_obligation o on o.id = r.obligation_id
   where o.application_id = ${uuid(applicationId)}
     ${status ? `and r.status = '${status}'` : ''}`);
const claimRefunds = (limit = 100, worker = 'pay-worker') =>
  JSON.parse(scalar(
    `select public.payment_refund_claim(${limit}, '${worker}', 60)`)
  ).data.refunds;
const settleRefund = (refund, outcome = 'succeeded') => ingest(
  'refund.' + outcome, {
    refundId: refund.refundId,
    providerRefundRef: 'fake-refund-' + randomUUID(),
    failureCode: 'account_closed',
  });
function payAll(home, away, applicationId) {
  approve(home.a, applicationId);
  approve(home.b, applicationId);
  approve(away.a, applicationId);
  return approve(away.b, applicationId);
}

// --- Meeting helpers -------------------------------------------------
const mCall = (account, fn, args) =>
  call(account, `public.${fn}(${args})`).data;
const meetingStatus = (account, appId) =>
  mCall(account, 'meeting_status', uuid(appId));
function confirmedMeeting(overrides) {
  const home = makePairPlan(overrides);
  const away = makePairPlan(overrides);
  const {app} = applyAndConsent(
    home, away, home.plan.planId, away.plan.planId);
  const last = payAll(home, away, app.applicationId);
  assert.equal(last.result.resultCode, 'confirmed');
  return {home, away, appId: app.applicationId};
}
// Fixture clock movement: shift the whole meeting window.
function shiftMeeting(appId, startsOffsetMs, endsOffsetMs) {
  const s = iso(startsOffsetMs);
  const e = iso(endsOffsetMs);
  sql(`update reel_private.application
       set meeting_starts_at = '${s}', meeting_ends_at = '${e}',
           consent_deadline = least(consent_deadline,
                                    '${s}'::timestamptz)
       where id = ${uuid(appId)}`);
  sql(`update reel_private.application_reservation
       set starts_at = '${s}', ends_at = '${e}',
           acquired_at = '${s}'::timestamptz
             - interval '2 days',
           payment_deadline = '${s}'::timestamptz
             - interval '2 days' + interval '1 hour'
       where application_id = ${uuid(appId)}
         and status in ('tentative', 'confirmed')`);
  sql(`update reel_private.participant_reservation
       set starts_at = '${s}', ends_at = '${e}'
       where application_id = ${uuid(appId)}
         and status in ('tentative', 'confirmed')`);
  sql(`update reel_private.meeting
       set starts_at = '${s}', ends_at = '${e}',
           chat_opens_at = greatest(confirmed_at,
             '${s}'::timestamptz - interval '6 hours'),
           chat_closes_at = '${e}'
       where application_id = ${uuid(appId)}`);
}
const workerRunMeeting = () => JSON.parse(scalar(
  `select public.meeting_worker_run(50)`)).data;
const VENUE = {lat: 37.5665, lng: 126.9780};

// --- Main lifecycle --------------------------------------------------
const A = confirmedMeeting();
const outsider = makeAccount({gender: 'male'});
check('meeting projection, chat scheduled, outsider hidden', () => {
  const status = meetingStatus(A.home.a, A.appId);
  assert.equal(status.status, 'confirmed');
  assert.equal(status.chatState, 'scheduled');
  assert.equal(status.venue, null);
  assert.equal(status.participants.length, 4);
  assert.deepEqual(
    status.participants.map(p => p.ref).sort(),
    ['me', 'opponent_a', 'opponent_b', 'teammate']);
  assert.match(callError(outsider,
    `public.meeting_status(${uuid(A.appId)})`),
    /PT404:RESOURCE_NOT_FOUND/);
  assert.match(callError(outsider,
    `public.meeting_question_list(${uuid(A.appId)})`),
    /PT404:RESOURCE_NOT_FOUND/);
  assert.match(callError(outsider,
    `public.meeting_chat_list(${uuid(A.appId)}, 10)`),
    /PT404:RESOURCE_NOT_FOUND/);
});

check('venue: first set immediate, change needs unanimous consent', () => {
  const set = mCall(A.home.a, 'meeting_venue_set',
    `${uuid(A.appId)}, '광화문역 3번 출구', ${VENUE.lat}, ${VENUE.lng}, ${uuid(randomUUID())}`);
  assert.equal(set.venue.label, '광화문역 3번 출구');
  assert.equal(set.venue.version, 1);
  const change = mCall(A.away.a, 'meeting_venue_set',
    `${uuid(A.appId)}, '시청역 1번 출구', ${VENUE.lat}, ${VENUE.lng}, ${uuid(randomUUID())}`);
  assert.equal(change.venue.version, 1);
  assert.equal(change.pendingVenue.version, 2);
  assert.equal(change.pendingVenue.proposedByMe, true);
  const pendingId = change.pendingVenue.venueId;
  // A second change while one is pending is rejected.
  assert.match(callError(A.home.b,
    `public.meeting_venue_set(${uuid(A.appId)}, '다른곳', ${VENUE.lat}, ${VENUE.lng}, ${uuid(randomUUID())})`),
    /PT409:VENUE_CHANGE_CONSENT_REQUIRED/);
  for (const who of [A.home.a, A.home.b, A.away.b]) {
    const decided = mCall(who, 'meeting_venue_decide',
      `${uuid(A.appId)}, ${uuid(pendingId)}, 'consent', ${uuid(randomUUID())}`);
    assert.equal(decided.venue.version, 1);
  }
  const done = mCall(A.away.a, 'meeting_venue_decide',
    `${uuid(A.appId)}, ${uuid(pendingId)}, 'consent', ${uuid(randomUUID())}`);
  assert.equal(done.venue.version, 2);
  assert.equal(done.pendingVenue, null);
  // Rejected change leaves the active venue untouched.
  const change2 = mCall(A.home.b, 'meeting_venue_set',
    `${uuid(A.appId)}, '종각역', ${VENUE.lat}, ${VENUE.lng}, ${uuid(randomUUID())}`);
  const rejected = mCall(A.away.b, 'meeting_venue_decide',
    `${uuid(A.appId)}, ${uuid(change2.pendingVenue.venueId)}, 'reject', ${uuid(randomUUID())}`);
  assert.equal(rejected.venue.version, 2);
  assert.equal(rejected.pendingVenue, null);
});

let question1;
check('questions: quota, parties-only, answer once, daily-share', () => {
  const sent = mCall(A.home.a, 'meeting_question_send',
    `${uuid(A.appId)}, 'a', '주말에는 주로 뭐 하세요?', ${uuid(randomUUID())}`);
  question1 = sent.question;
  assert.equal(sent.quotaUsed, 1);
  assert.equal(question1.recipientRef, 'opponent_a');
  // Contact inducement is rejected and consumes no quota.
  assert.match(callError(A.home.a,
    `public.meeting_question_send(${uuid(A.appId)}, 'a', '카톡 아이디 알려주세요', ${uuid(randomUUID())})`),
    /PT422:VALIDATION_FAILED/);
  // Teammate and the other opponent see nothing of the pair.
  assert.equal(mCall(A.home.b, 'meeting_question_list',
    uuid(A.appId)).questions.length, 0);
  assert.equal(mCall(A.away.b, 'meeting_question_list',
    uuid(A.appId)).questions.length, 0);
  const received = mCall(A.away.a, 'meeting_question_list',
    uuid(A.appId));
  assert.equal(received.questions.length, 1);
  assert.equal(received.questions[0].askerRef, 'opponent_a');
  const answered = mCall(A.away.a, 'meeting_answer_send',
    `${uuid(A.appId)}, ${uuid(question1.questionId)}, 'text', '등산이요', null, ${uuid(randomUUID())}`);
  assert.equal(answered.question.status, 'answered');
  assert.equal(answered.question.answer.body, '등산이요');
  assert.match(callError(A.away.a,
    `public.meeting_answer_send(${uuid(A.appId)}, ${uuid(question1.questionId)}, 'text', '수정', null, ${uuid(randomUUID())})`),
    /PT409:ANSWER_ALREADY_EXISTS/);
  // The asker cannot answer their own question (existence-hidden).
  assert.match(callError(A.home.a,
    `public.meeting_answer_send(${uuid(A.appId)}, ${uuid(question1.questionId)}, 'text', '셀프', null, ${uuid(randomUUID())})`),
    /PT404:RESOURCE_NOT_FOUND/);
  // Daily-share answer kind (.029: reserve -> attest -> bind;
  // arbitrary media_ref values are rejected).
  const q2 = mCall(A.home.a, 'meeting_question_send',
    `${uuid(A.appId)}, 'b', '오늘 뭐 하셨어요?', ${uuid(randomUUID())}`).question;
  const reserved = mCall(A.away.b, 'answer_media_reserve',
    `${uuid(A.appId)}, ${uuid(q2.questionId)}, ${uuid(randomUUID())}`);
  sql(`insert into storage.objects(id, bucket_id, name, version, metadata)
       values (${uuid(randomUUID())}, 'reel-answer-media',
         '${A.away.b.id}/${reserved.mediaId}.png', 'v1',
         '{"size": 128, "mimetype": "image/png"}'::jsonb)`);
  run(`begin; set local role service_role;
       select public.answer_media_attest(${uuid(reserved.mediaId)},
         '${A.away.b.id}/${reserved.mediaId}.png', 128); commit;`);
  const daily = mCall(A.away.b, 'meeting_answer_send',
    `${uuid(A.appId)}, ${uuid(q2.questionId)}, 'daily_share', '한강 산책', '${reserved.mediaRef}', ${uuid(randomUUID())}`);
  assert.equal(daily.question.answer.answerKind, 'daily_share');
  assert.equal(daily.question.answer.mediaRef, reserved.mediaRef);
  // Third question fills the quota; the fourth is rejected.
  const q3 = mCall(A.home.a, 'meeting_question_send',
    `${uuid(A.appId)}, 'a', '좋아하는 음식은?', ${uuid(randomUUID())}`).question;
  assert.match(callError(A.home.a,
    `public.meeting_question_send(${uuid(A.appId)}, 'a', '네번째', ${uuid(randomUUID())})`),
    /PT409:QUESTION_QUOTA_EXCEEDED/);
  // Deleting tombstones the body and never restores quota.
  const deleted = mCall(A.home.a, 'meeting_question_delete',
    `${uuid(A.appId)}, ${uuid(q3.questionId)}, ${uuid(randomUUID())}`);
  assert.equal(deleted.question.status, 'deleted');
  assert.equal(deleted.question.body, null);
  assert.match(callError(A.home.a,
    `public.meeting_question_send(${uuid(A.appId)}, 'a', '다시', ${uuid(randomUUID())})`),
    /PT409:QUESTION_QUOTA_EXCEEDED/);
  assert.equal(mCall(A.home.a, 'meeting_question_list',
    uuid(A.appId)).quotaUsed, 3);
});

check('chat opens 6h before start; contact gate; read window', () => {
  assert.match(callError(A.home.a,
    `public.meeting_chat_send(${uuid(A.appId)}, '안녕하세요', ${uuid(randomUUID())})`),
    /PT409:CHAT_NOT_OPEN/);
  shiftMeeting(A.appId, 2 * hour, 5 * hour);
  assert.equal(meetingStatus(A.home.a, A.appId).chatState, 'open');
  const sent = mCall(A.home.a, 'meeting_chat_send',
    `${uuid(A.appId)}, '안녕하세요, 광화문에서 봐요', ${uuid(randomUUID())}`);
  assert.equal(sent.message.senderRef, 'me');
  mCall(A.away.a, 'meeting_chat_send',
    `${uuid(A.appId)}, '네 좋아요', ${uuid(randomUUID())}`);
  assert.match(callError(A.away.b,
    `public.meeting_chat_send(${uuid(A.appId)}, '010-1234-5678 로 연락해요', ${uuid(randomUUID())})`),
    /PT422:VALIDATION_FAILED/);
  const list = mCall(A.home.b, 'meeting_chat_list',
    `${uuid(A.appId)}, 10`);
  assert.equal(list.messages.length, 2);
  assert.deepEqual(list.messages.map(m => m.senderRef),
    ['teammate', 'opponent_a']);
});

check('attendance: window, radius, accuracy, counterpart', () => {
  // Starts in 2h: check-in window not open yet.
  assert.match(callError(A.home.a,
    `public.meeting_checkin(${uuid(A.appId)}, ${VENUE.lat}, ${VENUE.lng}, 10, ${uuid(randomUUID())})`),
    /PT409:CHECKIN_WINDOW_CLOSED/);
  shiftMeeting(A.appId, -10 * 60 * 1000, 170 * 60 * 1000);
  const checkin = (who, lat, lng, acc) => mCall(who,
    'meeting_checkin',
    `${uuid(A.appId)}, ${lat}, ${lng}, ${acc}, ${uuid(randomUUID())}`);
  assert.equal(checkin(A.home.a, VENUE.lat, VENUE.lng, 10)
    .checkinResult, 'within_radius');
  // Accuracy worse than 100m is inconclusive, never absence.
  assert.equal(checkin(A.home.b, VENUE.lat, VENUE.lng, 150)
    .checkinResult, 'inconclusive');
  assert.equal(checkin(A.away.a, 37.6000, 127.0500, 10)
    .checkinResult, 'outside_radius');
  assert.equal(checkin(A.away.b, VENUE.lat, VENUE.lng, 20)
    .checkinResult, 'within_radius');
  // Raw coordinates are stored nowhere in evidence.
  assert.equal(scalar(`select count(*) from
    information_schema.columns
    where table_schema = 'reel_private'
      and table_name = 'attendance_evidence'
      and column_name in ('latitude', 'longitude')`), '0');
  mCall(A.away.a, 'meeting_attendance_confirm',
    `${uuid(A.appId)}, 'a', 'attended', ${uuid(randomUUID())}`);
  mCall(A.home.a, 'meeting_attendance_confirm',
    `${uuid(A.appId)}, 'b', 'attended', ${uuid(randomUUID())}`);
  mCall(A.home.a, 'meeting_attendance_confirm',
    `${uuid(A.appId)}, 'a', 'absent', ${uuid(randomUUID())}`);
  const status = mCall(A.home.a, 'meeting_attendance_status',
    uuid(A.appId));
  const byRef = Object.fromEntries(
    status.participants.map(p => [p.ref, p]));
  assert.equal(byRef.me.adjudication.status, 'attended');
  assert.equal(byRef.me.adjudication.basis,
               'gps_and_counterpart');
  assert.ok(byRef.me.attendedAt);
  assert.equal(byRef.opponent_b.adjudication.status, 'attended');
  assert.equal(byRef.teammate.adjudication.status, 'pending');
  assert.equal(byRef.opponent_a.adjudication.status, 'pending');
  assert.equal(byRef.opponent_a.adjudication.basis,
               'counterpart_absent');
});

let friendshipId;
check('interest window, mutual, after accept, friendship', () => {
  // attended_at + 30m has not passed yet.
  assert.match(callError(A.home.a,
    `public.meeting_interest_send(${uuid(A.appId)}, 'b', ${uuid(randomUUID())})`),
    /PT409:INTEREST_NOT_OPEN/);
  sql(`update reel_private.meeting_participant
       set attended_at = clock_timestamp() - interval '31 minutes'
       where account_id in (${uuid(A.home.a.id)},
                            ${uuid(A.away.b.id)})`);
  const sent = mCall(A.home.a, 'meeting_interest_send',
    `${uuid(A.appId)}, 'b', ${uuid(randomUUID())}`);
  assert.equal(sent.mutual, false);
  // Recipient sees the sender immediately; teammate sees none.
  const received = mCall(A.away.b, 'meeting_interest_list',
    uuid(A.appId));
  assert.equal(received.interests.length, 1);
  assert.equal(received.interests[0].direction, 'received');
  assert.equal(received.interests[0].counterpartRef,
               'opponent_a');
  assert.equal(mCall(A.home.b, 'meeting_interest_list',
    uuid(A.appId)).interests.length, 0);
  // After requires mutual interest.
  assert.match(callError(A.home.a,
    `public.meeting_after_request(${uuid(A.appId)}, 'b', ${uuid(randomUUID())})`),
    /PT409:AFTER_NOT_ELIGIBLE/);
  const back = mCall(A.away.b, 'meeting_interest_send',
    `${uuid(A.appId)}, 'a', ${uuid(randomUUID())}`);
  assert.equal(back.mutual, true);
  const request = mCall(A.home.a, 'meeting_after_request',
    `${uuid(A.appId)}, 'b', ${uuid(randomUUID())}`);
  assert.equal(request.status, 'requested');
  const accepted = mCall(A.away.b, 'meeting_after_decide',
    `${uuid(A.appId)}, ${uuid(request.afterRequestId)}, 'accept', ${uuid(randomUUID())}`);
  assert.equal(accepted.status, 'accepted');
  friendshipId = accepted.friendshipId;
  assert.ok(friendshipId);
  mCall(A.home.a, 'friendship_chat_send',
    `${uuid(friendshipId)}, '오늘 즐거웠어요', ${uuid(randomUUID())}`);
  const chat = mCall(A.away.b, 'friendship_chat_list',
    `${uuid(friendshipId)}, 10`);
  assert.equal(chat.messages.length, 1);
  assert.equal(chat.messages[0].senderRef, 'friend');
  assert.deepEqual(chat.contactExchange,
    {myConsent: false, mutualConsent: false});
  // Q27 C (.047): contact-exchange consent creation is
  // refused for both parties and stores no row. (Was: two
  // consents flipped mutualConsent to true.)
  assert.match(callError(A.home.a,
    `public.friendship_contact_consent(${uuid(friendshipId)}, ${uuid(randomUUID())})`),
    /PT409:INVALID_STATE/);
  assert.match(callError(A.away.b,
    `public.friendship_contact_consent(${uuid(friendshipId)}, ${uuid(randomUUID())})`),
    /PT409:INVALID_STATE/);
  assert.equal(scalar(`select count(*) from
    reel_private.contact_exchange_consent
    where friendship_id = ${uuid(friendshipId)}`), '0');
  assert.deepEqual(mCall(A.home.a, 'friendship_chat_list',
    `${uuid(friendshipId)}, 10`).contactExchange,
    {myConsent: false, mutualConsent: false});
  assert.match(callError(A.away.b,
    `public.meeting_after_request(${uuid(A.appId)}, 'a', ${uuid(randomUUID())})`),
    /PT409:AFTER_NOT_ELIGIBLE/);
});

const caseRevision = appId => BigInt(scalar(`select revision from reel_private.settlement_case
  where application_id = ${uuid(appId)}`));

check('worker completes, settles attendees, holds fault candidates', () => {
  // Unanswered question expires at completion.
  mCall(A.away.a, 'meeting_question_send',
    `${uuid(A.appId)}, 'a', '다음에 또 봐요?', ${uuid(randomUUID())}`);
  shiftMeeting(A.appId, -3 * hour, -60 * 1000);
  const ran = workerRunMeeting();
  assert.ok(ran.completed >= 1);
  assert.equal(internalStatus(A.appId), 'completed');
  assert.equal(meetingStatus(A.home.a, A.appId).status,
               'completed');
  assert.equal(scalar(`select count(*) from
    reel_private.meeting_question q
    join reel_private.meeting m on m.id = q.meeting_id
    where m.application_id = ${uuid(A.appId)}
      and q.status = 'expired'`), '1');
  // Attendees refund immediately; pending verdicts held.
  assert.equal(obligationState(A.appId, A.home.a.id),
               'refund_pending');
  assert.equal(obligationState(A.appId, A.away.b.id),
               'refund_pending');
  assert.equal(obligationState(A.appId, A.home.b.id), 'held');
  assert.equal(obligationState(A.appId, A.away.a.id), 'held');
  const status = mCall(A.home.a, 'meeting_attendance_status',
    uuid(A.appId));
  assert.equal(status.settlement.status,
               'held_external_review');
  assert.equal(status.settlement.victimDistribution,
               'equal_split_victim_team');
  assert.ok(status.settlement.disputeDeadlineAt);
  assert.ok(status.settlement.reviewDeadlineAt);
  const beforeClaim = caseRevision(A.appId);
  for (const refund of claimRefunds()
      .filter(r => r.reasonCode === 'attendance_refund')) {
    const beforeIngest = caseRevision(A.appId);
    assert.ok(beforeIngest > beforeClaim);
    settleRefund(refund);
    assert.ok(caseRevision(A.appId) > beforeIngest);
  }
  assert.equal(obligationState(A.appId, A.home.a.id), 'refunded');
  // Chat stays readable for 7 days after close.
  const chat = mCall(A.home.a, 'meeting_chat_list',
    `${uuid(A.appId)}, 10`);
  assert.equal(chat.chatState, 'read_only');
  assert.equal(chat.messages.length, 2);
});

check('dispute 48h, operator review, no payout line', () => {
  const beforeDispute = caseRevision(A.appId);
  const disputed = mCall(A.home.b, 'meeting_dispute_file',
    `${uuid(A.appId)}, '배터리가 나갔어요', ${uuid(randomUUID())}`);
  const mine = disputed.attendance.participants
    .find(p => p.ref === 'me');
  assert.equal(mine.adjudication.status, 'disputed');
  assert.ok(caseRevision(A.appId) > beforeDispute);
  // A second statement adds evidence without changing the disputed verdict.
  const beforeEvidence = caseRevision(A.appId);
  mCall(A.home.b, 'meeting_dispute_file',
    `${uuid(A.appId)}, '추가 진술', ${uuid(randomUUID())}`);
  assert.ok(caseRevision(A.appId) > beforeEvidence);
  // Past the 48h deadline a dispute is closed.
  sql(`update reel_private.settlement_case
       set dispute_deadline_at = clock_timestamp()
             - interval '1 minute'
       where application_id = ${uuid(A.appId)}`);
  assert.match(callError(A.away.a,
    `public.meeting_dispute_file(${uuid(A.appId)}, '늦은 이의', ${uuid(randomUUID())})`),
    /PT409:DISPUTE_WINDOW_CLOSED/);
  // Operator review: excused refunds, fault stays held with a
  // forfeit record only -- no payout line can exist.
  const review = (accountId, verdict) => JSON.parse(scalar(
    `select reel_private.meeting_settlement_review(
       ${uuid(A.appId)}, ${uuid(accountId)}, '${verdict}')`)).data;
  assert.equal(review(A.home.b.id, 'absent_excused')
    .settlementStatus, 'held_external_review');
  for (const refund of claimRefunds()
      .filter(r => r.reasonCode === 'attendance_refund')) {
    settleRefund(refund);
  }
  assert.equal(obligationState(A.appId, A.home.b.id), 'refunded');
  assert.throws(() => review(A.home.b.id, 'absent_fault'));
  const fault = review(A.away.a.id, 'absent_fault');
  assert.equal(fault.settlementStatus, 'held_external_review');
  assert.equal(fault.victimDistribution,
               'equal_split_victim_team');
  assert.equal(obligationState(A.appId, A.away.a.id), 'held');
  const afterFault = caseRevision(A.appId);
  assert.throws(() => review(A.away.a.id, 'absent_fault'), /SQLSTATE=PT409/);
  assert.throws(() => review(A.away.a.id, 'attended'), /SQLSTATE=PT409/);
  assert.equal(caseRevision(A.appId), afterFault);
  assert.equal(scalar(`select count(*) from
    reel_private.settlement_line l
    join reel_private.settlement_case c
      on c.id = l.settlement_case_id
    where c.application_id = ${uuid(A.appId)}
      and l.kind = 'forfeit_record'`), '1');
  assert.equal(bool(`select exists (
    select 1 from pg_constraint
    where conname = 'settlement_line_kind_check'
      and pg_get_constraintdef(oid) like '%victim%')`), false);
});

function ageMeeting(appId) {
  const closedAt = iso(-91 * day);
  sql(`update reel_private.meeting
       set chat_closes_at = '${closedAt}',
           ends_at = '${closedAt}',
           starts_at = '${closedAt}'::timestamptz
             - interval '3 hours',
           chat_opens_at = '${closedAt}'::timestamptz
             - interval '9 hours'
       where application_id = ${uuid(appId)}`);
}

check('open settlement prevents chat purge even after 90d', () => {
  ageMeeting(A.appId);
  assert.equal(scalar(`begin;
    update reel_private.retention_policy set purge_enabled=true;
    select public.meeting_worker_run(50)->'data'->>'chatPurged';
    rollback`), '0');
  assert.equal(scalar(`select count(*) from reel_private.meeting_chat_message c
    join reel_private.meeting m on m.id=c.meeting_id
    where m.application_id=${uuid(A.appId)} and c.body is not null`), '2');
});

check('chat purge after 90d preserves reported evidence', () => {
  const R = confirmedMeeting();
  mCall(R.home.a, 'meeting_venue_set',
    `${uuid(R.appId)}, '시청', ${VENUE.lat}, ${VENUE.lng}, ${uuid(randomUUID())}`);
  shiftMeeting(R.appId, -10 * 60 * 1000, 170 * 60 * 1000);
  for (const team of [R.home, R.away]) {
    for (const who of [team.a, team.b]) {
      mCall(who, 'meeting_checkin',
        `${uuid(R.appId)}, ${VENUE.lat}, ${VENUE.lng}, 10, ${uuid(randomUUID())}`);
    }
    for (const slot of ['a', 'b']) {
      mCall(team.a, 'meeting_attendance_confirm',
        `${uuid(R.appId)}, '${slot}', 'attended', ${uuid(randomUUID())}`);
    }
    mCall(team.a, 'meeting_chat_send',
      `${uuid(R.appId)}, '안녕하세요', ${uuid(randomUUID())}`);
  }
  shiftMeeting(R.appId, -3 * hour, -60 * 1000);
  workerRunMeeting();
  for (const refund of claimRefunds()) settleRefund(refund);
  const messages = mCall(R.home.a, 'meeting_chat_list',
    `${uuid(R.appId)}, 10`).messages;
  const target = messages.find(m => m.senderRef === 'opponent_a');
  const reported = mCall(R.home.a, 'meeting_report',
    `${uuid(R.appId)}, 'a', 'rude', 'chat_message', ${uuid(target.messageId)}, '신고합니다', ${uuid(randomUUID())}`);
  assert.ok(reported.report.reportId);
  const unreported = messages.find(m => m.messageId !== target.messageId);
  const receipt = `from reel_private.receipt where action='meeting_chat_send'
    and envelope#>>'{data,message,messageId}'='${unreported.messageId}'`;
  assert.equal(scalar(`select envelope#>>'{data,message,body}' ${receipt}`), '안녕하세요');
  ageMeeting(R.appId);
  assert.equal(workerRunMeeting().chatPurged, 0);
  const ran = JSON.parse(scalar(`begin;
    update reel_private.retention_policy set purge_enabled=true;
    select public.meeting_worker_run(50);
    update reel_private.retention_policy set purge_enabled=false;
    commit`)).data;
  assert.ok(ran.chatPurged >= 1);
  assert.equal(scalar(`select count(*) ${receipt} and envelope#>>'{data,message,body}' is null`), '1');
  assert.equal(scalar(`select body is not null from
    reel_private.meeting_chat_message
    where id = ${uuid(target.messageId)}`), 't');
  assert.equal(scalar(`select count(*) from
    reel_private.meeting_chat_message m
    join reel_private.meeting mt on mt.id = m.meeting_id
    where mt.application_id = ${uuid(R.appId)}
      and m.status = 'purged' and m.body is null`), '1');
  // Past the 7-day read window participants see nothing.
  assert.equal(mCall(R.home.a, 'meeting_chat_list',
    `${uuid(R.appId)}, 10`).messages.length, 0);
});

// --- Block / restricted ----------------------------------------------
const B = confirmedMeeting();
check('block closes group surfaces; restricted keeps existing meeting', () => {
  shiftMeeting(B.appId, 2 * hour, 5 * hour);
  const message = `public.meeting_chat_send(
    ${uuid(B.appId)}, '안녕하세요', ${uuid(randomUUID())})`;
  const venue = `public.meeting_venue_set(
    ${uuid(B.appId)}, '시청', 37.5, 127, ${uuid(randomUUID())})`;
  call(B.home.a, venue);
  call(B.home.a, message);
  call(B.home.a, `public.application_safety_block(
    ${uuid(B.appId)}, 'a', ${uuid(randomUUID())})`);
  assert.match(callError(B.home.a, venue), /PT409:INVALID_STATE/);
  assert.match(callError(B.home.a, message), /PT409:CHAT_NOT_OPEN/);
  assert.equal(internalStatus(B.appId), 'confirmed');
  assert.match(callError(B.home.b,
    `public.meeting_chat_send(${uuid(B.appId)}, '계속해요', ${uuid(randomUUID())})`),
    /PT409:CHAT_NOT_OPEN/);
  assert.equal(mCall(B.home.b, 'meeting_chat_list',
    `${uuid(B.appId)}, 10`).messages.length, 0);
  assert.match(callError(B.home.a,
    `public.meeting_question_send(${uuid(B.appId)}, 'a', '질문', ${uuid(randomUUID())})`),
    /PT409:INVALID_STATE/);
  sql(`update reel_private.user_account
       set account_state = 'restricted'
       where id = ${uuid(B.away.b.id)}`);
  // OD-S4-06: the block closes only the blocked pair; a restricted
  // participant in an unblocked pair keeps existing-Meeting
  // fulfillment (asserted fully in the dedicated check below).
  assert.ok(mCall(B.away.b, 'meeting_question_send',
    `${uuid(B.appId)}, 'a', '질문', ${uuid(randomUUID())}`)
    .question.questionId);
  sql(`update reel_private.user_account
       set account_state = 'normal'
       where id = ${uuid(B.away.b.id)}`);
});

// OD-S4-06: restriction blocks new matching formation but keeps a
// confirmed Meeting fulfillable: venue/question/chat, inbox,
// application/plan reads, opponent photo, payment status and
// cancellation with refunds. Interest (new relationship) and
// terminating the confirmed application row stay blocked.
check('OD-S4-06 restricted fulfills confirmed meeting, cannot form new', () => {
  const R = confirmedMeeting();
  shiftMeeting(R.appId, 2 * hour, 5 * hour);
  sql(`update reel_private.user_account
       set account_state = 'restricted'
       where id = ${uuid(R.away.b.id)}`);
  const venue = mCall(R.away.b, 'meeting_venue_set',
    `${uuid(R.appId)}, '시청', 37.5, 127, ${uuid(randomUUID())}`);
  assert.ok(venue.venue.venueId);
  const question = mCall(R.away.b, 'meeting_question_send',
    `${uuid(R.appId)}, 'a', '질문 있어요', ${uuid(randomUUID())}`);
  assert.ok(question.question.questionId);
  const answer = mCall(R.home.a, 'meeting_answer_send',
    `${uuid(R.appId)}, ${uuid(question.question.questionId)}, ` +
    `'text', '답변이에요', null, ${uuid(randomUUID())}`);
  assert.ok(answer.question.answer.answerId);
  const chat = mCall(R.away.b, 'meeting_chat_send',
    `${uuid(R.appId)}, '내일 봐요', ${uuid(randomUUID())}`);
  assert.equal(chat.message.senderRef, 'me');
  assert.equal(meetingStatus(R.away.b, R.appId).status, 'confirmed');
  const inbox = call(R.away.b,
    'public.formation_inbox_list(100)').data;
  assert.ok(Array.isArray(inbox.events));
  assert.equal(getApp(R.away.b, R.appId).status, 'confirmed');
  assert.ok(call(R.away.b,
    `public.application_list_mine('incoming')`).data
    .applications.some(a => a.applicationId === R.appId));
  assert.ok(call(R.away.b,
    `public.plan_get(${uuid(R.away.plan.planId)})`).data.planId);
  assert.ok(call(R.away.b,
    `public.plan_list_mine(${uuid(R.away.teamId)})`).data.plans.length);
  // Q10 (.047): pause/close are exit-only and now allowed for
  // a restricted account (plan_lock_team_existing gate); the
  // cascade invalidates unconfirmed applications but never a
  // confirmed Meeting. (Was: PT403 pending a decision.)
  const paused = call(R.away.b,
    `public.plan_pause(${uuid(R.away.plan.planId)}, ${uuid(randomUUID())})`).data;
  assert.equal(paused.status, 'paused');
  assert.equal(internalStatus(R.appId), 'confirmed');
  assert.equal(meetingStatus(R.away.b, R.appId).status,
    'confirmed');
  // Opponent photo of the confirmed Meeting stays accessible to
  // the restricted participant (disclosure still governs).
  const photoId = scalar(`select id from reel_private.media_asset
    where account_id = ${uuid(R.home.a.id)} and state = 'active'
    order by sort_order, id limit 1`);
  assert.ok(call(R.away.b,
    `public.application_photo_access(${uuid(R.appId)}, ${uuid(photoId)})`)
    .data.issueToken);
  assert.ok(call(R.home.a,
    `public.application_photo_access(${uuid(R.appId)}, ` +
    `${uuid(scalar(`select id from reel_private.media_asset
      where account_id = ${uuid(R.away.b.id)} and state = 'active'
      order by sort_order, id limit 1`))})`).data.issueToken);
  // New formation stays closed while restricted.
  assert.match(callError(R.away.b,
    `public.plan_create(${uuid(R.away.teamId)}, array['coffee'], ` +
    `'${iso(4 * day)}'::timestamptz, '${iso(4 * day + 3 * hour)}'::timestamptz, ` +
    `'마포구', false, null::jsonb, ${uuid(randomUUID())})`),
    /PT403:ACCOUNT_RESTRICTED/);
  assert.match(callError(R.away.b,
    `public.meeting_interest_send(${uuid(R.appId)}, 'a', ${uuid(randomUUID())})`),
    /PT403:ACCOUNT_RESTRICTED/);
  // The confirmed application cannot be terminated outside the
  // payment_cancel refund path, by withdraw or decline.
  assert.match(callError(R.home.a,
    `public.application_withdraw(${uuid(R.appId)}, ${uuid(randomUUID())})`),
    /PT409:INVALID_STATE/);
  const digest = termsDigest(R.home.plan.planId, R.away.plan.planId);
  callEnvelope(R.away.b,
    `public.application_consent_decide(${uuid(R.appId)}, 'decline', ` +
    `'${digest}', ${uuid(randomUUID())})`, 'INVALID_STATE');
  assert.equal(internalStatus(R.appId), 'confirmed');
  // Payment read + cancellation (with refund rows) stay available.
  assert.ok(payStatus(R.away.b, R.appId));
  const cancelled = payCancel(R.away.b, R.appId);
  assert.match(cancelled.outcome, /^cancelled/);
  assert.equal(internalStatus(R.appId), 'cancelled');
  assert.notEqual(refundCount(R.appId), '0');
});

check('OD-S4-06 restricted checkin and attendance confirm', () => {
  const R = confirmedMeeting();
  mCall(R.home.a, 'meeting_venue_set',
    `${uuid(R.appId)}, '시청', ${VENUE.lat}, ${VENUE.lng}, ${uuid(randomUUID())}`);
  shiftMeeting(R.appId, -10 * 60 * 1000, 170 * 60 * 1000);
  sql(`update reel_private.user_account
       set account_state = 'restricted'
       where id = ${uuid(R.away.b.id)}`);
  const checked = mCall(R.away.b, 'meeting_checkin',
    `${uuid(R.appId)}, ${VENUE.lat}, ${VENUE.lng}, 10, ${uuid(randomUUID())}`);
  assert.equal(checked.checkinResult, 'within_radius');
  mCall(R.away.b, 'meeting_attendance_confirm',
    `${uuid(R.appId)}, 'a', 'attended', ${uuid(randomUUID())}`);
  const status = mCall(R.away.b, 'meeting_attendance_status',
    uuid(R.appId));
  assert.ok(status.participants.length);
});


// --- P7 W1 (.047) Q10: restricted exit-only plan pause/close ---
const setAccountState = (account, state) => sql(
  `update reel_private.user_account set account_state = '${state}'
   where id = ${uuid(account.id)}`);

check('Q10 restricted pause/close cascade; confirmed meeting untouched', () => {
  // Unconfirmed application: restricted applicant pauses its
  // published Plan; the cascade invalidates the application.
  const x = makePairPlan();
  const y = makePairPlan();
  const pending = createApp(x.a, x.plan.planId, y.plan.planId,
    termsDigest(x.plan.planId, y.plan.planId));
  setAccountState(x.a, 'restricted');
  const paused = call(x.a,
    `public.plan_pause(${uuid(x.plan.planId)}, ${uuid(randomUUID())})`).data;
  assert.equal(paused.status, 'paused');
  assert.equal(internalStatus(pending.applicationId), 'invalidated');

  // Payment-pending application with one paid obligation:
  // restricted target member closes its Plan; the application
  // invalidates and the paid obligation gets a refund row.
  const p = makePairPlan();
  const q = makePairPlan();
  const {app} = applyAndConsent(p, q, p.plan.planId, q.plan.planId);
  approve(p.a, app.applicationId);
  assert.equal(obligationState(app.applicationId, p.a.id), 'paid');
  setAccountState(q.b, 'restricted');
  const closed = call(q.b,
    `public.plan_close(${uuid(q.plan.planId)}, ${uuid(randomUUID())})`).data;
  assert.equal(closed.status, 'closed');
  assert.equal(internalStatus(app.applicationId), 'invalidated');
  assert.equal(refundCount(app.applicationId, 'requested'), '1');
  assert.equal(obligationState(app.applicationId, p.a.id),
    'refund_pending');

  // Confirmed Meeting: pause then close leave it confirmed.
  const R = confirmedMeeting();
  setAccountState(R.away.b, 'restricted');
  assert.equal(call(R.away.b,
    `public.plan_pause(${uuid(R.away.plan.planId)}, ${uuid(randomUUID())})`)
    .data.status, 'paused');
  assert.equal(call(R.away.b,
    `public.plan_close(${uuid(R.away.plan.planId)}, ${uuid(randomUUID())})`)
    .data.status, 'closed');
  assert.equal(internalStatus(R.appId), 'confirmed');
  assert.equal(meetingStatus(R.away.b, R.appId).status, 'confirmed');
  assert.equal(refundCount(R.appId), '0');
});

check('Q10 restricted create/update/publish/approve stay PT403', () => {
  const a = makeAccount({gender: 'female'});
  const b = makeAccount({gender: 'male'});
  const teamId = makeTeam(a, b);
  const draft = call(a, `public.plan_create(${uuid(teamId)},
    array['coffee'], '${iso(4 * day)}'::timestamptz,
    '${iso(4 * day + 3 * hour)}'::timestamptz, '마포구', false,
    null::jsonb, ${uuid(randomUUID())})`).data;
  call(a, `public.plan_publish(${uuid(draft.planId)},
    ${uuid(draft.version.versionId)}, ${uuid(randomUUID())})`);
  setAccountState(a, 'restricted');
  setAccountState(b, 'restricted');
  assert.match(callError(a,
    `public.plan_create(${uuid(teamId)}, array['coffee'], ` +
    `'${iso(5 * day)}'::timestamptz, ` +
    `'${iso(5 * day + 3 * hour)}'::timestamptz, ` +
    `'마포구', false, null::jsonb, ${uuid(randomUUID())})`),
    /PT403:ACCOUNT_RESTRICTED/);
  assert.match(callError(a,
    `public.plan_update(${uuid(draft.planId)}, ${draft.revision}, ` +
    `array['meal'], '${iso(5 * day)}'::timestamptz, ` +
    `'${iso(5 * day + 3 * hour)}'::timestamptz, ` +
    `'강남구', false, null::jsonb, ${uuid(randomUUID())})`),
    /PT403:ACCOUNT_RESTRICTED/);
  assert.match(callError(a,
    `public.plan_publish(${uuid(draft.planId)}, ` +
    `${uuid(draft.version.versionId)}, ${uuid(randomUUID())})`),
    /PT403:ACCOUNT_RESTRICTED/);
  assert.match(callError(b,
    `public.plan_approve(${uuid(draft.planId)}, ` +
    `${uuid(draft.version.versionId)}, ${uuid(randomUUID())})`),
    /PT403:ACCOUNT_RESTRICTED/);
  // ...while the same restricted members may still exit.
  assert.equal(call(b,
    `public.plan_pause(${uuid(draft.planId)}, ${uuid(randomUUID())})`)
    .data.publishRequestedBy, null);
  assert.equal(call(a,
    `public.plan_close(${uuid(draft.planId)}, ${uuid(randomUUID())})`)
    .data.status, 'closed');
});

check('Q10 underage/deletion_pending pause/close PT403; non-member PT404', () => {
  const t = makePairPlan();
  const outsider = makeAccount({gender: 'male'});
  assert.match(callError(outsider,
    `public.plan_pause(${uuid(t.plan.planId)}, ${uuid(randomUUID())})`),
    /PT404:RESOURCE_NOT_FOUND/);
  assert.match(callError(outsider,
    `public.plan_close(${uuid(t.plan.planId)}, ${uuid(randomUUID())})`),
    /PT404:RESOURCE_NOT_FOUND/);
  for (const state of ['underage', 'deletion_pending']) {
    setAccountState(t.a, state);
    assert.match(callError(t.a,
      `public.plan_pause(${uuid(t.plan.planId)}, ${uuid(randomUUID())})`),
      /PT403:ACCOUNT_RESTRICTED/, state);
    assert.match(callError(t.a,
      `public.plan_close(${uuid(t.plan.planId)}, ${uuid(randomUUID())})`),
      /PT403:ACCOUNT_RESTRICTED/, state);
  }
  setAccountState(t.a, 'normal');
  assert.equal(call(t.a,
    `public.plan_pause(${uuid(t.plan.planId)}, ${uuid(randomUUID())})`)
    .data.status, 'paused');
});

// --- Concurrency ------------------------------------------------------
const C = confirmedMeeting();
const quotaRace = await Promise.all([0, 1, 2, 3].map(i =>
  callAsync(C.home.a,
    `public.meeting_question_send(${uuid(C.appId)}, 'a', '동시 질문 ${i}', ${uuid(randomUUID())})`)));
check('quota race result', () => {
  assert.equal(quotaRace.filter(r => r.ok).length, 3);
  assert.equal(quotaRace.filter(r =>
    !r.ok && /QUESTION_QUOTA_EXCEEDED/.test(r.message)).length, 1);
  assert.equal(scalar(`select used_count from
    reel_private.meeting_question_quota q
    join reel_private.meeting m on m.id = q.meeting_id
    where m.application_id = ${uuid(C.appId)}
      and q.asker_id = ${uuid(C.home.a.id)}`), '3');
});

// A broken meeting must not roll back a healthy neighbor or consume
// the next batch. Roll back all synthetic changes before later races.
check('worker isolates a broken meeting and escalates overdue review once', () => {
  // The meeting constraint requires chat_closes_at to equal ends_at exactly.
  const result = sql(`begin;
    update reel_private.meeting
      set starts_at = statement_timestamp() - interval '3 hours',
          ends_at = statement_timestamp() - interval '1 hour',
          chat_opens_at = statement_timestamp() - interval '9 hours',
          chat_closes_at = statement_timestamp() - interval '1 hour'
      where application_id in (${uuid(B.appId)}, ${uuid(C.appId)});
    update reel_private.application set status = 'completed'
      where id = ${uuid(B.appId)};
    select public.meeting_worker_run(50)->'data';
    select status from reel_private.meeting
      where application_id = ${uuid(C.appId)};
    update reel_private.settlement_case set
      dispute_deadline_at = statement_timestamp() - interval '6 days',
      review_deadline_at = statement_timestamp() - interval '1 day'
      where application_id = ${uuid(C.appId)};
    select public.lifecycle_worker_backlog()->'data'->>'overdueReviews';
    select public.meeting_worker_run(50)->'data'->>'reviewEscalated';
    select public.meeting_worker_run(50)->'data'->>'reviewEscalated';
    select r.revision from reel_private.reconciliation_case r
      join reel_private.settlement_case c on r.dedupe_key = 'settlement-review-overdue:' || c.id::text
      where c.application_id = ${uuid(C.appId)};
    update reel_private.settlement_case set updated_at = clock_timestamp()
      where application_id = ${uuid(C.appId)};
    select r.revision from reel_private.reconciliation_case r
      join reel_private.settlement_case c on r.dedupe_key = 'settlement-review-overdue:' || c.id::text
      where c.application_id = ${uuid(C.appId)};
    rollback`).split('\n');
  const [run, status, overdue, escalated, again, before, after] = result;
  assert.equal(BigInt(after), BigInt(before) + 1n);
  assert.equal(JSON.parse(run).failed, 1);
  assert.equal(status, 'completed');
  assert.ok(Number(overdue) >= 1);
  assert.ok(Number(escalated) >= 1);
  assert.equal(again, '0');
});

const D = (() => {
  const home = makePairPlan();
  const away = makePairPlan();
  const {app} = applyAndConsent(
    home, away, home.plan.planId, away.plan.planId);
  return {home, away, appId: app.applicationId};
})();
const dupIntent = intentCreate(D.home.a, D.appId);
const dupEvent = 'dup-race-' + randomUUID();
const dupPayload = JSON.stringify({
  intentId: dupIntent.intentId,
  providerPaymentRef: 'fake-pay-' + randomUUID(),
  amountKrw: 10000, currency: 'KRW',
  approvedAt: new Date().toISOString(),
});
const dupRace = await Promise.all([0, 1].map(() => sqlAsync(
  `select public.payment_provider_event_ingest('fake',
     '${dupEvent}', 'payment.approved',
     '${dupPayload}'::jsonb)`)));
check('duplicate webhook race pays exactly once', () => {
  assert.ok(dupRace.every(r => r.ok));
  const results = dupRace.map(r =>
    JSON.parse(r.out.split('\n').pop()).data);
  assert.equal(results.filter(r => r.duplicate).length, 1);
  assert.equal(obligationState(D.appId, D.home.a.id), 'paid');
  assert.equal(scalar(`select count(*) from
    reel_private.provider_payment pp
    join reel_private.payment_obligation o
      on o.id = pp.obligation_id
    where o.application_id = ${uuid(D.appId)}`), '1');
});

check('expiry race: late approvals refund, never revive', () => {
  const intentAwayA = intentCreate(D.away.a, D.appId);
  const intentAwayB = intentCreate(D.away.b, D.appId);
  const deadline = scalar(`select payment_deadline from
    reel_private.payment_obligation
    where application_id = ${uuid(D.appId)}
      and account_id = ${uuid(D.away.a.id)}`);
  sql(`update reel_private.application_reservation
       set payment_deadline = clock_timestamp()
             - interval '2 minutes',
           acquired_at = clock_timestamp()
             - interval '61 minutes'
       where application_id = ${uuid(D.appId)}`);
  sql(`update reel_private.payment_obligation
       set payment_deadline = clock_timestamp()
             - interval '2 minutes'
       where application_id = ${uuid(D.appId)}`);
  assert.equal(workerProcess(D.appId).action, 'expired');
  assert.equal(internalStatus(D.appId), 'expired');
  // Approved after the deadline: full refund (decision 1).
  const late = ingest('payment.approved', {
    intentId: intentAwayA.intentId,
    providerPaymentRef: 'fake-pay-' + randomUUID(),
    amountKrw: 10000, currency: 'KRW',
    approvedAt: new Date(Date.parse(deadline) + 60000)
      .toISOString(),
  });
  assert.equal(late.resultCode, 'late_approval_refund_created');
  // Approved inside the deadline but delivered after expiry:
  // still refunded, confirmation never revives.
  const inTime = ingest('payment.approved', {
    intentId: intentAwayB.intentId,
    providerPaymentRef: 'fake-pay-' + randomUUID(),
    amountKrw: 10000, currency: 'KRW',
    approvedAt: new Date(Date.parse(deadline) - 60000)
      .toISOString(),
  });
  assert.equal(inTime.resultCode, 'late_approval_refund_created');
  assert.equal(internalStatus(D.appId), 'expired');
  assert.equal(scalar(`select count(*) from
    reel_private.payment_refund r
    join reel_private.payment_obligation o
      on o.id = r.obligation_id
    where o.application_id = ${uuid(D.appId)}
      and r.reason_code = 'late_approval'
      and r.status = 'requested'`), '2');
});

// The fourth approval was made exactly at the deadline. Only the transaction
// that wins the application lock can choose the disposition.
const raceHome = makePairPlan();
const raceAway = makePairPlan();
const raceId = applyAndConsent(raceHome, raceAway,
  raceHome.plan.planId, raceAway.plan.planId).app.applicationId;
for (const account of [raceHome.a, raceHome.b, raceAway.a]) approve(account, raceId);
const lastIntent = intentCreate(raceAway.b, raceId);
sql(`update reel_private.application_reservation
  set acquired_at = statement_timestamp() - interval '62 minutes',
      payment_deadline = statement_timestamp() - interval '2 minutes'
  where application_id = ${uuid(raceId)}`);
sql(`update reel_private.payment_obligation o
  set payment_deadline = r.payment_deadline
  from reel_private.application_reservation r
  where o.application_id = ${uuid(raceId)} and r.id = o.application_reservation_id`);
const lastPayload = JSON.stringify({
  intentId: lastIntent.intentId, providerPaymentRef: 'fake-pay-' + randomUUID(),
  amountKrw: 10000, currency: 'KRW',
  approvedAt: scalar(`select payment_deadline from reel_private.application_reservation
    where application_id = ${uuid(raceId)}`),
});
const race = await Promise.all([
  sqlAsync(`select public.reservation_worker_process(${uuid(raceId)}, 'expiry-race')`),
  sqlAsync(`select public.payment_provider_event_ingest('fake', '${randomUUID()}',
    'payment.approved', '${lastPayload}'::jsonb)`),
]);
check('last approval vs expiry serializes to exactly one disposition', () => {
  assert.ok(race.every(r => r.ok), JSON.stringify(race));
  const state = internalStatus(raceId);
  assert.ok(['confirmed', 'expired'].includes(state));
  const confirmed = state === 'confirmed';
  assert.equal(scalar(`select count(*) from reel_private.meeting
    where application_id = ${uuid(raceId)}`), confirmed ? '1' : '0');
  assert.equal(refundCount(raceId, 'requested'), confirmed ? '0' : '4');
  assert.equal(scalar(`select count(*) from reel_private.payment_obligation
    where application_id = ${uuid(raceId)} and status = 'paid'`), confirmed ? '4' : '0');
});

const E = confirmedMeeting();
shiftMeeting(E.appId, -2 * hour, 800);
const chatRace = await Promise.all(
  [E.home.a, E.home.b, E.away.a, E.away.b].map(who =>
    callAsync(who,
      `public.meeting_chat_send(${uuid(E.appId)}, '마감 직전', ${uuid(randomUUID())})`)));
check('chat close race: no message commits at/after close', () => {
  for (const r of chatRace) {
    assert.ok(r.ok || /CHAT_NOT_OPEN/.test(r.message),
      JSON.stringify(r));
  }
  assert.equal(scalar(`select count(*) from
    reel_private.meeting_chat_message m
    join reel_private.meeting mt on mt.id = m.meeting_id
    where mt.application_id = ${uuid(E.appId)}
      and m.created_at >= mt.chat_closes_at`), '0');
});

check('grants: meeting auth-only, settlement review internal only', () => {
  const priv = (role, fn) => bool(
    `select has_function_privilege('${role}', '${fn}', 'EXECUTE')`);
  assert.equal(priv('authenticated',
    'public.meeting_question_send(uuid,text,text,uuid)'), true);
  assert.equal(priv('authenticated',
    'public.meeting_worker_run(integer)'), false);
  assert.equal(bool("select to_regprocedure('public.meeting_settlement_review(uuid,uuid,text)') is null"), true);
  assert.equal(priv('service_role',
    'public.meeting_worker_run(integer)'), true);
  for (const role of ['anon', 'authenticated', 'service_role']) {
    assert.equal(priv(role, 'reel_private.meeting_settlement_review(uuid,uuid,text)'), false);
    assert.equal(priv(role, 'public.lifecycle_worker_backlog()'), role === 'service_role');
    assert.equal(priv(role, 'reel_private.record_settlement_refunds(uuid)'), false);
  }
  assert.equal(priv('anon', 'public.meeting_status(uuid)'), false);
  assert.equal(bool(`select has_table_privilege(
    'authenticated', 'reel_private.meeting_question',
    'SELECT')`), false);
  assert.equal(bool(`select has_table_privilege(
    'authenticated', 'reel_private.attendance_evidence',
    'SELECT')`), false);
});

// Leave a real disputed case for the authenticated operator HTTP suite.
check('overdue review fixture retains attendance evidence and held obligations', () => {
  const fixture = confirmedMeeting();
  shiftMeeting(fixture.appId, -3 * hour, -hour);
  workerRunMeeting();
  mCall(fixture.home.a, 'meeting_dispute_file',
    `${uuid(fixture.appId)}, 'synthetic-dispute', ${uuid(randomUUID())}`);
  sql(`update reel_private.settlement_case set
    dispute_deadline_at=clock_timestamp()-interval '6 days',
    review_deadline_at=clock_timestamp()-interval '1 day'
    where application_id=${uuid(fixture.appId)}`);
  workerRunMeeting();
  assert.equal(scalar(`select count(*) from reel_private.payment_obligation
    where application_id=${uuid(fixture.appId)} and status='held'`), '4');
});

// Second overdue case, distinguished by an older review deadline: the
// operator suite reviews everyone before acknowledging the overdue
// alert, so the case closes first (D1 regression fixture).
check('overdue review fixture for review-before-acknowledge ordering', () => {
  const fixture = confirmedMeeting();
  shiftMeeting(fixture.appId, -3 * hour, -hour);
  workerRunMeeting();
  mCall(fixture.home.a, 'meeting_dispute_file',
    `${uuid(fixture.appId)}, 'synthetic-dispute-late-ack', ${uuid(randomUUID())}`);
  sql(`update reel_private.settlement_case set
    dispute_deadline_at=clock_timestamp()-interval '6 days',
    review_deadline_at=clock_timestamp()-interval '2 days'
    where application_id=${uuid(fixture.appId)}`);
  workerRunMeeting();
  assert.equal(scalar(`select count(*) from reel_private.payment_obligation
    where application_id=${uuid(fixture.appId)} and status='held'`), '4');
  assert.equal(scalar(`select count(*) from reel_private.reconciliation_case r
    join reel_private.settlement_case c
      on r.dedupe_key = 'settlement-review-overdue:' || c.id::text
    where c.application_id=${uuid(fixture.appId)} and r.status='open'`), '1');
});

console.log(`meeting-db PASS (${passed} checks)`);
