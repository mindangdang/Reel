// Sprint 2 S2-F integration journey (.017-.025): one
// continuous 4-person journey signup -> profile -> invite ->
// Team -> Plan -> Discovery -> Application -> all-member
// consent -> tentative reservation -> all-member payment ->
// confirmed Meeting -> venue -> question/answer -> group
// chat -> attendance check-in/confirmation -> interest/after
// -> worker completion -> attendance refund settlement,
// plus the negative journeys (partial-payment expiry with
// late-approval refund and no revival, duplicate webhook,
// non-participant existence hiding, participant-pair block
// closing group surfaces). Every product step is a public
// RPC as the authenticated actor; provider events enter
// through payment_provider_event_ingest (fake provider only,
// no real PG). Fixture boundary matches sprint1-journey-db
// (auth rows, invitation secret digest, uploaded storage
// object, PASS/face state) plus meeting-db clock movement.
// Runs last in local.sh, after sprint1-journey-db: it
// replaces the invitation secret digest and runs the global
// meeting/reservation workers. Plan window +9 days isolates
// discovery from earlier suites' fixtures.
import assert from 'node:assert/strict';
import {randomUUID, randomBytes, createHash} from 'node:crypto';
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
const q = (statement, params = []) => {
  assert.ok(params.every(p => typeof p === 'string' &&
    /^[a-zA-Z0-9_+.#:/=-]+$/.test(p)), 'unsafe fixture parameter');
  return params.length
    ? statement + '\n\\bind ' + params.join(' ') + '\n\\g\n'
    : statement + ';\n';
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
const sql = (statement, params = []) => run(q(statement, params));
const scalar = sql;
const uuid = value => {
  assert.match(value, /^[0-9a-f-]{36}$/);
  return `'${value}'::uuid`;
};
let passed = 0;
const check = (name, action) => {
  action();
  passed += 1;
  console.log('PASS sprint2-journey: ' + name);
};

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
    .filter(line => line.startsWith('{')).pop()).data;
// Parameter-bound variant for invite token / secret arguments.
function callBound(account, expression, params) {
  const prefix = actorSql(account, '1').replace('select 1; commit;', '');
  const out = run(prefix + q(`select ${expression}`, params) + 'commit;\n');
  return JSON.parse(out.split('\n')
    .filter(line => line.startsWith('{')).pop()).data;
}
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
  const message = run(errorSql(account, expression)).split('\n').pop();
  const result = JSON.parse(message);
  assert.equal(result.error?.code, code, message);
  return result.error;
}

// Ops fixture: invitation secret digest (the Edge secret itself is
// only ever passed as an RPC argument, like the client relay does).
const secretKey = randomBytes(32).toString('hex');
sql(`update reel_private.formation_invitation_config
     set secret_key_digest = decode($1, 'hex'),
         updated_at = clock_timestamp()
     where singleton`,
  [createHash('sha256').update(secretKey).digest('hex')]);

let userSeq = 0;
// Signup journey over RPCs. Direct SQL is limited to the auth
// provider rows, the uploaded storage object, and the
// provider-verified PASS/face/age/gender state.
function makeUser(gender, age = 25) {
  userSeq += 1;
  const account = {
    authId: randomUUID(), sessionId: randomUUID(),
    nickname: 'journey' + userSeq, gender, age,
  };
  sql(`insert into auth.users(id) values (${uuid(account.authId)});
       insert into auth.sessions(id, user_id)
         values (${uuid(account.sessionId)}, ${uuid(account.authId)})`);
  account.id = call(account, 'public.identity_ensure_account()').accountId;
  assert.match(account.id, /^[0-9a-f-]{36}$/);
  for (const policy of ['terms', 'privacy', 'location', 'disclosure']) {
    call(account, `public.policy_consent_record('${policy}', 'local-v1',
      true, ${uuid(randomUUID())})`);
  }
  call(account, `public.profile_save(jsonb_build_object(
      'nickname', '${account.nickname}', 'intro', 'synthetic journey',
      'region', '마포구',
      'interestIds', jsonb_build_array('coffee', 'run', 'book'),
      'age', ${age}, 'gender', '${gender}'),
    0, ${uuid(randomUUID())})`);
  const photoId = call(account,
    `public.profile_photo_reserve(${uuid(randomUUID())})`).photoId;
  const objectName = call(account,
    `public.profile_photo_access(${uuid(photoId)}, 'upload')`).objectName;
  // Uploaded bytes land in storage (Edge/HTTP in production).
  sql(`insert into storage.objects(id, bucket_id, name, version, metadata)
       values (${uuid(randomUUID())}, 'reel-profile-photos',
         '${objectName}', 'v1',
         '{"size": 128, "mimetype": "image/png"}'::jsonb)`);
  // Attestation is the service-role RPC the Edge relay calls.
  scalar(`begin; set local role service_role;
    select public.profile_photo_attest(${uuid(photoId)},
      '${objectName}', 128); commit`);
  call(account, `public.profile_photo_commit(${uuid(photoId)},
    ${uuid(randomUUID())})`);
  account.photoId = photoId;
  const capability = call(account,
    `public.registration_complete(${uuid(randomUUID())})`);
  assert.equal(capability.registrationComplete, true);
  // Provider fixture: PASS identity + face verification results.
  sql(`update reel_private.user_account
       set pass_status = 'verified', face_status = 'verified',
           verified_age = ${age}, verified_gender = '${gender}'
       where id = ${uuid(account.id)}`);
  return account;
}

// Invite -> accept -> choose teammate -> Team, all over RPCs.
function makeTeam(a, b, label) {
  const link = callBound(a, 'public.invite_link_create($1::uuid, $2)',
    [randomUUID(), secretKey]);
  const token = link.linkUrl.split('#invite_token=')[1];
  assert.ok(token, 'invite link carries fragment token');
  const preview = JSON.parse(run(
    `begin; set local role anon;
     select set_config('request.jwt.claim.role', 'anon', true);
     select set_config('request.jwt.claims',
       '{"role":"anon","is_anonymous":true}', true);
` + q('select public.invite_preview($1)', [token]) + 'commit;\n')
    .split('\n').filter(line => line.startsWith('{')).pop()).data;
  assert.ok(preview, 'invite preview');
  const accepted = callBound(b,
    'public.invite_respond($1, $2, $3::uuid)',
    [token, 'accept', randomUUID()]);
  assert.equal(accepted.state, 'waiting');
  const chosen = call(a, `public.team_choose_teammate(
    ${uuid(link.inviteBatchId)}, ${uuid(accepted.acceptanceId)},
    ${uuid(randomUUID())})`);
  const teamId = chosen.team.teamId;
  call(a, `public.team_profile_save(${uuid(teamId)},
    '${label.slice(0, 12)}',
    'synthetic journey team', 0, ${uuid(randomUUID())})`);
  for (const member of [a, b]) {
    const teams = call(member, 'public.my_teams()');
    assert.ok(teams.teams.some(team => team.teamId === teamId
      && team.stage === 'active'), 'active team listed for member');
  }
  return teamId;
}

const day = 24 * 3600 * 1000;
const hour = 3600 * 1000;
const iso = offsetMs => new Date(Date.now() + offsetMs).toISOString();
const starts = iso(9 * day);
const ends = iso(9 * day + 3 * hour);

function publishPlan(teamId, a, b, overrides = {}) {
  const o = {
    codes: `array['coffee','walk']`, starts, ends,
    region: `'마포구'`, anywhere: 'false', gender: 'null', ...overrides,
  };
  const draft = call(a, `public.plan_create(${uuid(teamId)}, ${o.codes},
    '${o.starts}'::timestamptz, '${o.ends}'::timestamptz,
    ${o.region}, ${o.anywhere}, ${o.gender}::jsonb,
    ${uuid(randomUUID())})`);
  assert.equal(draft.publicationState, 'draft');
  const awaiting = call(a, `public.plan_publish(${uuid(draft.planId)},
    ${uuid(draft.version.versionId)}, ${uuid(randomUUID())})`);
  // One-sided approval never publishes (Decision 1).
  assert.equal(awaiting.publicationState, 'awaiting_teammate_approval');
  assert.notEqual(awaiting.status, 'published');
  const live = call(b, `public.plan_approve(${uuid(draft.planId)},
    ${uuid(draft.version.versionId)}, ${uuid(randomUUID())})`);
  assert.equal(live.status, 'published');
  assert.equal(live.publicationState, 'published');
  return live;
}

function makeJourneyTeam(genderA, genderB, label, planOverrides = {}) {
  const a = makeUser(genderA);
  const b = makeUser(genderB);
  const teamId = makeTeam(a, b, label);
  const plan = publishPlan(teamId, a, b, planOverrides);
  return {a, b, teamId, plan};
}

const list = (account, basisPlanId) => call(account,
  `public.discovery_list(${uuid(basisPlanId)}, null, 50, null)`);
const cardFor = (data, planId) =>
  data.cards.find(card => card.planId === planId);
const decide = (account, applicationId, decision, digest, key) =>
  call(account, `public.application_consent_decide(
    ${uuid(applicationId)}, '${decision}', '${digest}',
    ${uuid(key || randomUUID())})`);
const getApp = (account, applicationId) =>
  call(account, `public.application_get(${uuid(applicationId)})`);
const internalStatus = applicationId => scalar(
  `select status from reel_private.application
   where id = ${uuid(applicationId)}`);
// Contract: no opponent account id anywhere in DTOs or notices,
// for either opponent member.
const assertNoOpponentIds = (payload, opponentTeam) => {
  const text = JSON.stringify(payload);
  for (const member of [opponentTeam.a, opponentTeam.b]) {
    assert.ok(!text.includes(member.id),
      'opponent account id leaked');
  }
};
const workerRun = () => JSON.parse(scalar(
  `begin; set local role service_role;
   select public.reservation_worker_run(500, 'journey-worker');
   commit`).split('\n').filter(line => line.startsWith('{')).pop()).data;

// Apply using the digest the discovery card previewed (Decision 2),
// then consent with the remaining three members.
function applyFromCard(home, away) {
  const card = cardFor(list(home.a, home.plan.planId), away.plan.planId);
  assert.ok(card, 'opponent card visible before applying');
  const digest = card.termsPreview.termsDigest;
  const app = call(home.a, `public.application_create(
    ${uuid(home.plan.planId)}, ${uuid(away.plan.planId)}, '${digest}',
    ${uuid(randomUUID())})`);
  return {app, digest, card};
}
function consentRest(home, away, applicationId, digest) {
  decide(home.b, applicationId, 'consent', digest);
  decide(away.a, applicationId, 'consent', digest);
  return decide(away.b, applicationId, 'consent', digest);
}

// --- Payment helpers -------------------------------------------------
let eventSeq = 0;
const ingest = (eventType, payload, eventId) => JSON.parse(scalar(
  `select public.payment_provider_event_ingest('fake',
     '${eventId || 'evt-' + (++eventSeq) + '-' + randomUUID()}',
     '${eventType}', '${JSON.stringify(payload)}'::jsonb)`)).data;
const intentCreate = (account, applicationId, key) =>
  call(account, `public.payment_intent_create(
    ${uuid(applicationId)}, ${uuid(key || randomUUID())})`);
const payStatus = (account, applicationId) =>
  call(account, `public.payment_status(${uuid(applicationId)})`);
const payCancel = (account, applicationId, key) =>
  call(account, `public.payment_cancel(
    ${uuid(applicationId)}, ${uuid(key || randomUUID())})`);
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
  call(account, `public.${fn}(${args})`);
const meetingStatus = (account, appId) =>
  mCall(account, 'meeting_status', uuid(appId));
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

const workerProcess = applicationId => JSON.parse(scalar(
  `select public.reservation_worker_process(
     ${uuid(applicationId)}, 'sprint2-journey-worker')`)).data;
// --- Main journey: 4 users -> confirmed -> settled -----------
const home = makeJourneyTeam('female', 'male', 's2-home');
const away = makeJourneyTeam('female', 'female', 's2-away');
const outsider = makeUser('male');
let appId;

check('signup to tentative reservation with obligations', () => {
  const {app, digest} = applyFromCard(home, away);
  appId = app.applicationId;
  const done = consentRest(home, away, appId, digest);
  assert.equal(done.status, 'payment_pending');
  const status = payStatus(home.a, appId);
  assert.equal(status.applicationStatus, 'payment_pending');
  assert.equal(status.amountKrw, 10000);
  assert.equal(status.paidCount, 0);
  assert.equal(status.totalCount, 4);
  assert.equal(status.myObligation.status, 'due');
  assert.ok(status.paymentDeadline);
  assertNoOpponentIds(status, away);
});

check('non-participant sees nothing (existence hidden)', () => {
  for (const expr of [
    `public.payment_status(${uuid(appId)})`,
    `public.application_get(${uuid(appId)})`,
  ]) {
    assert.match(callError(outsider, expr),
      /PT404:RESOURCE_NOT_FOUND/);
  }
});

check('partial payment never confirms; duplicate webhook pays once', () => {
  const eventId = 's2-journey-dup-' + randomUUID();
  const approvedAt = new Date().toISOString();
  const first = approve(home.a, appId, {eventId, approvedAt, ref: 'fake-pay-dup'});
  assert.notEqual(first.result.resultCode, 'confirmed');
  // Same provider event redelivered: deduped, no double pay.
  const dup = ingest('payment.approved', {
    intentId: first.intent.intentId,
    providerPaymentRef: 'fake-pay-dup',
    amountKrw: 10000, currency: 'KRW',
    approvedAt,
  }, eventId);
  assert.equal(dup.duplicate, true);
  approve(home.b, appId);
  approve(away.a, appId);
  const status = payStatus(away.b, appId);
  assert.equal(status.applicationStatus, 'payment_pending');
  assert.equal(status.paidCount, 3);
  assert.equal(status.totalCount, 4);
  assert.equal(scalar(`select count(*) from
    reel_private.provider_payment pp
    join reel_private.payment_obligation o
      on o.id = pp.obligation_id
    where o.application_id = ${uuid(appId)}
      and o.account_id = ${uuid(home.a.id)}`), '1');
});

check('fourth payment confirms the meeting', () => {
  const last = approve(away.b, appId);
  assert.equal(last.result.resultCode, 'confirmed');
  const status = payStatus(home.a, appId);
  assert.equal(status.applicationStatus, 'confirmed');
  assert.equal(status.paidCount, 4);
  assert.ok(status.confirmedAt);
  const meeting = meetingStatus(home.a, appId);
  assert.equal(meeting.status, 'confirmed');
  assert.equal(meeting.chatState, 'scheduled');
  assert.equal(meeting.participants.length, 4);
  assertNoOpponentIds(meeting, away);
  assert.match(callError(outsider,
    `public.meeting_status(${uuid(appId)})`),
    /PT404:RESOURCE_NOT_FOUND/);
});

check('venue, question and answer before the meeting', () => {
  const set = mCall(home.a, 'meeting_venue_set',
    `${uuid(appId)}, '광화문역 3번 출구', ${VENUE.lat}, ${VENUE.lng}, ${uuid(randomUUID())}`);
  assert.equal(set.venue.version, 1);
  const sent = mCall(home.a, 'meeting_question_send',
    `${uuid(appId)}, 'a', '주말에는 주로 뭐 하세요?', ${uuid(randomUUID())}`);
  assert.equal(sent.quotaUsed, 1);
  const answered = mCall(away.a, 'meeting_answer_send',
    `${uuid(appId)}, ${uuid(sent.question.questionId)}, 'text', '등산이요', null, ${uuid(randomUUID())}`);
  assert.equal(answered.question.status, 'answered');
  assert.equal(mCall(home.b, 'meeting_question_list',
    uuid(appId)).questions.length, 0);
});

check('group chat opens 6h before start', () => {
  assert.match(callError(home.a,
    `public.meeting_chat_send(${uuid(appId)}, '안녕하세요', ${uuid(randomUUID())})`),
    /PT409:CHAT_NOT_OPEN/);
  shiftMeeting(appId, 2 * hour, 5 * hour);
  assert.equal(meetingStatus(home.a, appId).chatState, 'open');
  mCall(home.a, 'meeting_chat_send',
    `${uuid(appId)}, '안녕하세요, 광화문에서 봐요', ${uuid(randomUUID())}`);
  mCall(away.a, 'meeting_chat_send',
    `${uuid(appId)}, '네 좋아요', ${uuid(randomUUID())}`);
  const list = mCall(home.b, 'meeting_chat_list',
    `${uuid(appId)}, 10`);
  assert.equal(list.messages.length, 2);
  assert.match(callError(outsider,
    `public.meeting_chat_list(${uuid(appId)}, 10)`),
    /PT404:RESOURCE_NOT_FOUND/);
});

check('attendance check-in and counterpart confirmation', () => {
  shiftMeeting(appId, -10 * 60 * 1000, 170 * 60 * 1000);
  for (const who of [home.a, home.b, away.a, away.b]) {
    const result = mCall(who, 'meeting_checkin',
      `${uuid(appId)}, ${VENUE.lat}, ${VENUE.lng}, 10, ${uuid(randomUUID())}`);
    assert.equal(result.checkinResult, 'within_radius');
  }
  mCall(away.a, 'meeting_attendance_confirm',
    `${uuid(appId)}, 'a', 'attended', ${uuid(randomUUID())}`);
  mCall(home.a, 'meeting_attendance_confirm',
    `${uuid(appId)}, 'a', 'attended', ${uuid(randomUUID())}`);
  const status = mCall(home.a, 'meeting_attendance_status',
    uuid(appId));
  const byRef = Object.fromEntries(
    status.participants.map(p => [p.ref, p]));
  assert.equal(byRef.me.adjudication.status, 'attended');
  assert.ok(byRef.me.attendedAt);
  assert.equal(byRef.opponent_a.adjudication.status, 'attended');
});

check('mutual interest and after form a friendship', () => {
  sql(`update reel_private.meeting_participant
       set attended_at = clock_timestamp() - interval '31 minutes'
       where account_id in (${uuid(home.a.id)},
                            ${uuid(away.a.id)})`);
  const sent = mCall(home.a, 'meeting_interest_send',
    `${uuid(appId)}, 'a', ${uuid(randomUUID())}`);
  assert.equal(sent.mutual, false);
  const received = mCall(away.a, 'meeting_interest_list',
    uuid(appId));
  assert.equal(received.interests[0].direction, 'received');
  const back = mCall(away.a, 'meeting_interest_send',
    `${uuid(appId)}, 'a', ${uuid(randomUUID())}`);
  assert.equal(back.mutual, true);
  const request = mCall(home.a, 'meeting_after_request',
    `${uuid(appId)}, 'a', ${uuid(randomUUID())}`);
  const accepted = mCall(away.a, 'meeting_after_decide',
    `${uuid(appId)}, ${uuid(request.afterRequestId)}, 'accept', ${uuid(randomUUID())}`);
  assert.equal(accepted.status, 'accepted');
  assert.ok(accepted.friendshipId);
});

check('worker completes and attendance refunds settle', () => {
  shiftMeeting(appId, -3 * hour, -60 * 1000);
  const ran = workerRunMeeting();
  assert.ok(ran.completed >= 1);
  assert.equal(internalStatus(appId), 'completed');
  for (const who of [home.a, home.b, away.a, away.b]) {
    assert.equal(obligationState(appId, who.id),
      'refund_pending');
  }
  for (const refund of claimRefunds()
      .filter(r => r.reasonCode === 'attendance_refund')) {
    settleRefund(refund);
  }
  for (const who of [home.a, home.b, away.a, away.b]) {
    assert.equal(obligationState(appId, who.id), 'refunded');
  }
  assert.equal(scalar(`select count(*) from reel_private.settlement_line l
    join reel_private.settlement_case c on c.id = l.settlement_case_id
    join reel_private.payment_obligation o on o.id = l.obligation_id
    where c.application_id = ${uuid(appId)} and l.kind = 'refund'
      and o.status = 'refunded' and l.amount_krw = 10000`), '4');
  const chat = mCall(home.a, 'meeting_chat_list',
    `${uuid(appId)}, 10`);
  assert.equal(chat.chatState, 'read_only');
  assert.equal(chat.messages.length, 2);
});

// --- Negative: partial-payment expiry -------------------------
const exHome = makeJourneyTeam('male', 'female', 's2-ex-home');
const exAway = makeJourneyTeam('male', 'male', 's2-ex-away');
check('partial payment expires; late approval refunds, no revival', () => {
  const {app, digest} = applyFromCard(exHome, exAway);
  const exAppId = app.applicationId;
  consentRest(exHome, exAway, exAppId, digest);
  approve(exHome.a, exAppId);
  approve(exHome.b, exAppId);
  const lateIntent = intentCreate(exAway.a, exAppId);
  const deadline = scalar(`select payment_deadline from
    reel_private.payment_obligation
    where application_id = ${uuid(exAppId)}
      and account_id = ${uuid(exAway.a.id)}`);
  sql(`update reel_private.application_reservation
       set payment_deadline = clock_timestamp()
             - interval '2 minutes',
           acquired_at = clock_timestamp()
             - interval '61 minutes'
       where application_id = ${uuid(exAppId)}`);
  sql(`update reel_private.payment_obligation
       set payment_deadline = clock_timestamp()
             - interval '2 minutes'
       where application_id = ${uuid(exAppId)}`);
  assert.equal(workerProcess(exAppId).action, 'expired');
  assert.equal(internalStatus(exAppId), 'expired');
  const late = ingest('payment.approved', {
    intentId: lateIntent.intentId,
    providerPaymentRef: 'fake-pay-' + randomUUID(),
    amountKrw: 10000, currency: 'KRW',
    approvedAt: new Date(Date.parse(deadline) + 60000)
      .toISOString(),
  });
  assert.equal(late.resultCode, 'late_approval_refund_created');
  assert.equal(internalStatus(exAppId), 'expired');
  assert.equal(scalar(`select count(*) from
    reel_private.payment_refund r
    join reel_private.payment_obligation o
      on o.id = r.obligation_id
    where o.application_id = ${uuid(exAppId)}
      and r.reason_code = 'late_approval'`), '1');
  // Paid members of the expired reservation refund in full.
  for (const refund of claimRefunds()) settleRefund(refund);
  assert.equal(obligationState(exAppId, exHome.a.id), 'refunded');
});

// --- Negative: participant-pair block -------------------------
const blHome = makeJourneyTeam('female', 'female', 's2-bl-home');
const blAway = makeJourneyTeam('male', 'female', 's2-bl-away');
check('block closes group surfaces, meeting stays confirmed', () => {
  const {app, digest} = applyFromCard(blHome, blAway);
  const blAppId = app.applicationId;
  consentRest(blHome, blAway, blAppId, digest);
  const last = payAll(blHome, blAway, blAppId);
  assert.equal(last.result.resultCode, 'confirmed');
  shiftMeeting(blAppId, 2 * hour, 5 * hour);
  mCall(blHome.a, 'meeting_chat_send',
    `${uuid(blAppId)}, '안녕하세요', ${uuid(randomUUID())}`);
  call(blHome.a, `public.application_safety_block(
    ${uuid(blAppId)}, 'a', ${uuid(randomUUID())})`);
  assert.equal(internalStatus(blAppId), 'confirmed');
  assert.match(callError(blHome.b,
    `public.meeting_chat_send(${uuid(blAppId)}, '계속해요', ${uuid(randomUUID())})`),
    /PT409:CHAT_NOT_OPEN/);
  assert.equal(mCall(blHome.b, 'meeting_chat_list',
    `${uuid(blAppId)}, 10`).messages.length, 0);
  assert.match(callError(blHome.a,
    `public.meeting_question_send(${uuid(blAppId)}, 'a', '질문', ${uuid(randomUUID())})`),
    /PT409:INVALID_STATE/);
});

console.log(`sprint2-journey-db PASS (${passed} checks)`);
