// Sprint 3 S3-F integration journey (.025 + .027 + .028
// + .029 on one stack): confirmed meeting -> venue ->
// question/daily-share media -> attendance -> Interest
// (window enforced) -> mutual -> After -> Friendship ->
// direct chat -> contact consent (values hidden; disabled
// by Q27 C in .047, still live in the .031 upgrade seed) -> Group
// retention all-consent -> reunion waiver confirmed with
// zero fake payment rows; plus Friendship/Group
// independence and block/restriction safety cascades.
// Synthetic accounts only; direct SQL fixtures move clocks
// like the other *-db suites. Runs last in local.sh.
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
// The runner selects the contract explicitly. Verify the fixture schema
// before writing anything so a misplaced upgrade flag cannot mask a regression.
const mode = process.argv[2];
assert.ok(process.argv.length <= 3 && (mode === undefined || mode === '--upgrade-from-031'));
const historical = mode === '--upgrade-from-031';
if (historical) {
  assert.equal(scalar('select max(version) from supabase_migrations.schema_migrations'),
    '202612270031');
} else {
  assert.ok(bool(`select exists (select from supabase_migrations.schema_migrations
    where version = '202612300043')`), 'OD-S4-06 requires migration .043');
}
const uuid = value => {
  assert.match(value, /^[0-9a-f-]{36}$/);
  return `'${value}'::uuid`;
};
let passed = 0;
const check = (name, action) => {
  action();
  passed += 1;
  console.log('PASS sprint3-journey: ' + name);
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

// --- Group/reunion helpers -------------------------------------------
const members = M => [M.home.a, M.home.b, M.away.a, M.away.b];
const groupFor = (account, appId) =>
  call(account, `public.group_for_application(${uuid(appId)})`).data;
const groupGet = (account, groupId) =>
  call(account, `public.group_get(${uuid(groupId)})`).data;
const vote = (account, group, decision, key) =>
  call(account, `public.group_retention_vote(
    ${uuid(group.groupId)}, ${uuid(group.retentionMeetingId)},
    '${decision}', ${uuid(key || randomUUID())})`).data;
const groupWorker = () => JSON.parse(scalar(
  `select public.group_worker_run(50)`)).data;
function endedMeeting({attended = true} = {}) {
  const M = confirmedMeeting();
  shiftMeeting(M.appId, -3 * hour, -1 * hour);
  if (attended) {
    sql(`update reel_private.meeting_participant
         set attended_at = clock_timestamp() - interval '2 hours'
         where meeting_id = (select id from reel_private.meeting
           where application_id = ${uuid(M.appId)})`);
  }
  return M;
}
function retainedGroup() {
  const M = endedMeeting();
  let group = groupFor(M.home.a, M.appId);
  assert.equal(group.status, 'retention_voting');
  for (const account of members(M)) group = vote(account, group, 'retain');
  assert.equal(group.status, 'retained');
  return {M, group};
}
const propose = (account, groupId, {
  startsAt = iso(2 * day), endsAt = iso(2 * day + 2 * hour),
  waiver = true, key,
} = {}) => call(account, `public.reunion_propose(
  ${uuid(groupId)}, '${startsAt}'::timestamptz,
  '${endsAt}'::timestamptz, '마포구', false,
  array['coffee'], ${waiver}, ${uuid(key || randomUUID())})`).data;
const consent = (account, proposal, {
  decision = 'consent', waiver = true, digest, key,
} = {}) => call(account, `public.reunion_consent_decide(
  ${uuid(proposal.proposalId)}, '${decision}', ${waiver},
  '${digest || proposal.termsDigest}',
  ${uuid(key || randomUUID())})`).data;
function consentAllReunion(M, proposal, opts = {}) {
  let current = proposal;
  for (const account of members(M)) {
    if (account === M.home.a) continue; // proposer pre-consented
    current = consent(account, current, opts);
  }
  return current;
}

// --- S3-F helpers ------------------------------------------------------
const serviceCall = expression => JSON.parse(run(
  `begin; set local role service_role;
   select ${expression}; commit;`).split('\n')
  .filter(line => line.startsWith('{')).pop());
const inbox = account =>
  call(account, 'public.formation_inbox_list(100)').data.events;
const reserve = (account, appId, questionId) =>
  mCall(account, 'answer_media_reserve',
    `${uuid(appId)}, ${uuid(questionId)}, ${uuid(randomUUID())}`);
const access = (account, appId, questionId, mediaId, action) =>
  mCall(account, 'answer_media_access',
    `${uuid(appId)}, ${uuid(questionId)}, ${uuid(mediaId)}, '${action}'`);
const accessError = (account, appId, questionId, mediaId, action) =>
  callError(account,
    `public.answer_media_access(${uuid(appId)}, ${uuid(questionId)}, ` +
    `${uuid(mediaId)}, '${action}')`);
function bindDailyShare(M, asker, answerer, slot) {
  const q = mCall(asker, 'meeting_question_send',
    `${uuid(M.appId)}, '${slot}', '오늘 뭐 하셨어요?', ${uuid(randomUUID())}`)
    .question;
  const media = reserve(answerer, M.appId, q.questionId);
  sql(`insert into storage.objects(id, bucket_id, name, version, metadata)
       values (${uuid(randomUUID())}, 'reel-answer-media',
         '${answerer.id}/${media.mediaId}.png', 'v1',
         '{"size": 128, "mimetype": "image/png"}'::jsonb)`);
  const attested = serviceCall(
    `public.answer_media_attest(${uuid(media.mediaId)}, ` +
    `'${answerer.id}/${media.mediaId}.png', 128)`).data;
  assert.equal(attested.attested, true);
  const answered = mCall(answerer, 'meeting_answer_send',
    `${uuid(M.appId)}, ${uuid(q.questionId)}, 'daily_share', ` +
    `'한강 산책', '${media.mediaRef}', ${uuid(randomUUID())}`);
  assert.equal(answered.question.answer.mediaRef, media.mediaRef);
  return {q, media};
}
const attendedAll = (appId, minutesAgo = 31) => sql(
  `update reel_private.meeting_participant
   set attended_at = clock_timestamp() - interval '${minutesAgo} minutes'
   where meeting_id = (select id from reel_private.meeting
                       where application_id = ${uuid(appId)})`);
function makeFriendship(appId, sender, senderSlot,
                        recipient, recipientSlot) {
  mCall(sender, 'meeting_interest_send',
    `${uuid(appId)}, '${senderSlot}', ${uuid(randomUUID())}`);
  const back = mCall(recipient, 'meeting_interest_send',
    `${uuid(appId)}, '${recipientSlot}', ${uuid(randomUUID())}`);
  assert.equal(back.mutual, true);
  const request = mCall(sender, 'meeting_after_request',
    `${uuid(appId)}, '${senderSlot}', ${uuid(randomUUID())}`);
  const accepted = mCall(recipient, 'meeting_after_decide',
    `${uuid(appId)}, ${uuid(request.afterRequestId)}, 'accept', ${uuid(randomUUID())}`);
  assert.equal(accepted.status, 'accepted');
  assert.ok(accepted.friendshipId);
  return accepted.friendshipId;
}

// --- Journey -----------------------------------------------------------
const M = confirmedMeeting();
let daily; let friendshipId; let group; let proposal;

check('journey: confirmed meeting, venue, daily-share media, inbox', () => {
  assert.equal(meetingStatus(M.home.a, M.appId).status, 'confirmed');
  const set = mCall(M.home.a, 'meeting_venue_set',
    `${uuid(M.appId)}, '광화문역 3번 출구', ${VENUE.lat}, ${VENUE.lng}, ${uuid(randomUUID())}`);
  assert.equal(set.venue.label, '광화문역 3번 출구');
  daily = bindDailyShare(M, M.home.a, M.away.b, 'b');
  // Parties-only read; teammate/other opponent denied.
  assert.ok(access(M.home.a, M.appId, daily.q.questionId,
    daily.media.mediaId, 'read').issueToken);
  assert.ok(access(M.away.b, M.appId, daily.q.questionId,
    daily.media.mediaId, 'read').issueToken);
  for (const who of [M.home.b, M.away.a]) {
    assert.match(accessError(who, M.appId, daily.q.questionId,
      daily.media.mediaId, 'read'), /PT404:RESOURCE_NOT_FOUND/);
  }
  const kinds = inbox(M.away.b).map(e => e.destinationKind);
  assert.ok(kinds.includes('question'));
  assert.ok(inbox(M.home.a).some(
    e => e.eventType === 'answer.received'
      && e.destinationKind === 'question'));
  // Inbox payloads carry no body/PII fields.
  for (const e of inbox(M.home.a)) {
    assert.deepEqual(Object.keys(e).sort(),
      ['createdAt', 'destinationId', 'destinationKind',
       'eventId', 'eventType', 'readAt']);
  }
});

check('journey: attendance check-in and counterpart confirm', () => {
  shiftMeeting(M.appId, -10 * 60 * 1000, 170 * 60 * 1000);
  for (const who of members(M)) {
    const r = mCall(who, 'meeting_checkin',
      `${uuid(M.appId)}, ${VENUE.lat}, ${VENUE.lng}, 10, ${uuid(randomUUID())}`);
    assert.equal(r.checkinResult, 'within_radius');
  }
  mCall(M.home.a, 'meeting_attendance_confirm',
    `${uuid(M.appId)}, 'b', 'attended', ${uuid(randomUUID())}`);
  mCall(M.away.b, 'meeting_attendance_confirm',
    `${uuid(M.appId)}, 'a', 'attended', ${uuid(randomUUID())}`);
  const status = mCall(M.home.a, 'meeting_attendance_status',
    uuid(M.appId));
  const byRef = Object.fromEntries(
    status.participants.map(p => [p.ref, p]));
  assert.equal(byRef.me.adjudication.status, 'attended');
  assert.equal(byRef.opponent_b.adjudication.status, 'attended');
});

check('journey: interest window enforced, mutual, after, friendship', () => {
  // attended_at is now: the +30m window has not opened.
  sql(`update reel_private.meeting_participant
       set attended_at = clock_timestamp()
       where meeting_id = (select id from reel_private.meeting
                           where application_id = ${uuid(M.appId)})`);
  assert.match(callError(M.home.a,
    `public.meeting_interest_send(${uuid(M.appId)}, 'b', ${uuid(randomUUID())})`),
    /PT409:INTEREST_NOT_OPEN/);
  attendedAll(M.appId, 31);
  const sent = mCall(M.home.a, 'meeting_interest_send',
    `${uuid(M.appId)}, 'b', ${uuid(randomUUID())}`);
  assert.equal(sent.mutual, false);
  // Recipient sees the sender immediately; teammate sees none.
  const received = mCall(M.away.b, 'meeting_interest_list',
    uuid(M.appId));
  assert.equal(received.interests.length, 1);
  assert.equal(received.interests[0].direction, 'received');
  assert.equal(mCall(M.home.b, 'meeting_interest_list',
    uuid(M.appId)).interests.length, 0);
  // After requires mutual interest.
  assert.match(callError(M.home.a,
    `public.meeting_after_request(${uuid(M.appId)}, 'b', ${uuid(randomUUID())})`),
    /PT409:AFTER_NOT_ELIGIBLE/);
  const back = mCall(M.away.b, 'meeting_interest_send',
    `${uuid(M.appId)}, 'a', ${uuid(randomUUID())}`);
  assert.equal(back.mutual, true);
  assert.ok(inbox(M.away.b).some(
    e => e.eventType === 'interest.received'
      && e.destinationKind === 'interest'));
  const request = mCall(M.home.a, 'meeting_after_request',
    `${uuid(M.appId)}, 'b', ${uuid(randomUUID())}`);
  assert.ok(inbox(M.away.b).some(
    e => e.eventType === 'after.requested'
      && e.destinationKind === 'after'));
  const accepted = mCall(M.away.b, 'meeting_after_decide',
    `${uuid(M.appId)}, ${uuid(request.afterRequestId)}, 'accept', ${uuid(randomUUID())}`);
  assert.equal(accepted.status, 'accepted');
  friendshipId = accepted.friendshipId;
  assert.ok(friendshipId);
  assert.ok(inbox(M.home.a).some(
    e => e.eventType === 'after.decided'
      && e.destinationKind === 'after'));
});

check(historical
  ? 'journey: direct chat and contact consent, values hidden (.031 seed)'
  : 'journey: direct chat; contact consent disabled (Q27 C)', () => {
  mCall(M.home.a, 'friendship_chat_send',
    `${uuid(friendshipId)}, '오늘 즐거웠어요', ${uuid(randomUUID())}`);
  const chat = mCall(M.away.b, 'friendship_chat_list',
    `${uuid(friendshipId)}, 10`);
  assert.equal(chat.messages.length, 1);
  assert.deepEqual(chat.contactExchange,
    {myConsent: false, mutualConsent: false});
  if (historical) {
    // The upgrade-sprint35 seed runs this journey on the .031
    // schema before migrating up, where contact consent is
    // still the live contract: two consents flip mutualConsent
    // to true and the rows carry across the upgrade as legacy
    // inert rows. Asserting the .047 refusal here would test
    // a schema that does not exist yet.
    const c1 = mCall(M.home.a, 'friendship_contact_consent',
      `${uuid(friendshipId)}, ${uuid(randomUUID())}`);
    assert.equal(c1.mutualConsent, false);
    const c2 = mCall(M.away.b, 'friendship_contact_consent',
      `${uuid(friendshipId)}, ${uuid(randomUUID())}`);
    assert.equal(c2.mutualConsent, true);
  } else {
    // Q27 C (.047): consent creation is refused for both
    // parties; the projection stays constant false/false.
    // (Was: two consents flipped mutualConsent to true.)
    assert.match(callError(M.home.a,
      `public.friendship_contact_consent(${uuid(friendshipId)}, ${uuid(randomUUID())})`),
      /PT409:INVALID_STATE/);
    assert.match(callError(M.away.b,
      `public.friendship_contact_consent(${uuid(friendshipId)}, ${uuid(randomUUID())})`),
      /PT409:INVALID_STATE/);
  }
  // No contact value anywhere in DTOs.
  const detail = mCall(M.home.a, 'friendship_detail',
    uuid(friendshipId));
  assert.deepEqual(detail.friendship.contactExchange, historical
    ? {myConsent: true, mutualConsent: true}
    : {myConsent: false, mutualConsent: false});
  const blob = JSON.stringify([chat, detail]);
  assert.ok(!/phone|kakao|instagram|email|contactValue/i.test(blob),
    'contact values must stay hidden');
  assert.ok(!blob.includes(M.away.b.id));
});

check('journey: group retention all-consent after meeting ends', () => {
  shiftMeeting(M.appId, -3 * hour, -1 * hour);
  attendedAll(M.appId, 120);
  workerRunMeeting();
  group = groupFor(M.home.a, M.appId);
  assert.equal(group.status, 'retention_voting');
  assert.equal(group.members.length, 4);
  for (const who of members(M)) group = vote(who, group, 'retain');
  assert.equal(group.status, 'retained');
  assert.ok(inbox(M.home.a).some(
    e => e.destinationKind === 'group'));
});

check('journey: reunion waiver confirmed, zero fake payment rows', () => {
  proposal = propose(M.home.a, group.groupId);
  assert.equal(proposal.status, 'proposed');
  const done = consentAllReunion(M, proposal);
  assert.equal(done.status, 'confirmed');
  assert.ok(done.meetingId);
  assert.equal(done.myObligation.status, 'waived');
  assert.equal(scalar(
    `select count(*) from reel_private.payment_obligation
     where reunion_proposal_id = ${uuid(proposal.proposalId)}
       and status = 'waived' and paid_at is null`), '4');
  assert.equal(scalar(
    `select count(*) from reel_private.provider_payment pp
     join reel_private.payment_obligation o
       on o.id = pp.obligation_id
     where o.reunion_proposal_id = ${uuid(proposal.proposalId)}`),
    '0');
  assert.equal(scalar(
    `select count(*) from reel_private.payment_refund r
     join reel_private.payment_obligation o
       on o.id = r.obligation_id
     where o.reunion_proposal_id = ${uuid(proposal.proposalId)}`),
    '0');
  assert.ok(inbox(M.home.b).some(
    e => e.destinationKind === 'reunion'));
});

check('independence: friendship end does not dissolve group', () => {
  const ended = mCall(M.away.b, 'friendship_end',
    `${uuid(friendshipId)}, ${uuid(randomUUID())}`);
  assert.equal(ended.status, 'ended');
  assert.equal(groupGet(M.home.a, group.groupId).status, 'retained');
  // Reunion meeting record stands.
  assert.equal(scalar(
    `select count(*) from reel_private.meeting
     where group_id = ${uuid(group.groupId)}
       and reunion_proposal_id = ${uuid(proposal.proposalId)}`), '1');
});

check('independence: group dissolution does not end friendship', () => {
  const N = endedMeeting();
  attendedAll(N.appId, 120);
  const fid = makeFriendship(N.appId, N.home.a, 'b', N.away.b, 'a');
  let g = groupFor(N.home.a, N.appId);
  assert.equal(g.status, 'retention_voting');
  g = vote(N.home.b, g, 'decline');
  assert.equal(g.status, 'dissolved');
  const detail = mCall(N.home.a, 'friendship_detail', uuid(fid));
  assert.equal(detail.friendship.status, 'active');
  mCall(N.home.a, 'friendship_chat_send',
    `${uuid(fid)}, '그룹은 끝났지만 우리는 계속 봐요', ${uuid(randomUUID())}`);
  const chat = mCall(N.away.b, 'friendship_chat_list',
    `${uuid(fid)}, 10`);
  assert.equal(chat.messages.length, 1);
});

check('safety: block ends friendship, dissolves group, revokes media', () => {
  const N = confirmedMeeting();
  const d = bindDailyShare(N, N.home.a, N.away.b, 'b');
  shiftMeeting(N.appId, -3 * hour, -1 * hour);
  attendedAll(N.appId, 120);
  const fid = makeFriendship(N.appId, N.home.a, 'b', N.away.b, 'a');
  let g = groupFor(N.home.a, N.appId);
  for (const who of members(N)) g = vote(who, g, 'retain');
  assert.equal(g.status, 'retained');
  const blocked = mCall(N.home.a, 'friendship_block',
    `${uuid(fid)}, ${uuid(randomUUID())}`);
  assert.equal(blocked.status, 'ended');
  assert.equal(blocked.blocked, true);
  // Friendship existence-hidden both ways.
  assert.match(callError(N.away.b,
    `public.friendship_detail(${uuid(fid)})`),
    /PT404:RESOURCE_NOT_FOUND/);
  // Group dissolves on next read; reunion actions blocked.
  assert.equal(groupGet(N.home.b, g.groupId).status, 'dissolved');
  assert.match(callError(N.home.b,
    `public.reunion_propose(${uuid(g.groupId)},
      '${iso(3 * day)}'::timestamptz,
      '${iso(3 * day + 2 * hour)}'::timestamptz,
      '마포구', false, array['coffee'], true,
      ${uuid(randomUUID())})`),
    /PT409:REUNION_NOT_ELIGIBLE/);
  // Media access revoked for both parties.
  for (const who of [N.home.a, N.away.b]) {
    assert.match(accessError(who, N.appId, d.q.questionId,
      d.media.mediaId, 'read'), /PT404:RESOURCE_NOT_FOUND/);
  }
});

function restrictedMeetingFixture() {
  const N = confirmedMeeting();
  const d = bindDailyShare(N, N.home.a, N.away.b, 'b');
  sql(`update reel_private.user_account
       set account_state = 'restricted'
       where id = ${uuid(N.away.b.id)}`);
  return {N, d};
}

function assertPreUpgradeRestriction(N, d) {
  for (const who of [N.home.a, N.away.b]) {
    assert.match(accessError(who, N.appId, d.q.questionId,
      d.media.mediaId, 'read'), /PT404:RESOURCE_NOT_FOUND/);
  }
  assert.equal(callError(N.away.b,
    `public.meeting_question_send(${uuid(N.appId)}, 'a', '질문', ${uuid(randomUUID())})`),
    'PT403:ACCOUNT_RESTRICTED');
}

function assertExistingAppointmentAccess(N, d) {
  for (const who of [N.home.a, N.away.b]) {
    assert.ok(access(who, N.appId, d.q.questionId,
      d.media.mediaId, 'read').issueToken);
  }
  assert.ok(mCall(N.away.b, 'meeting_question_send',
    `${uuid(N.appId)}, 'a', '질문', ${uuid(randomUUID())}`)
    .question.questionId);
}

check(historical
  ? 'safety: .031 restriction denies media and questions, blocks interest'
  : 'safety: OD-S4-06 restriction keeps meeting/media, blocks interest', () => {
  const {N, d} = restrictedMeetingFixture();
  if (historical) {
    assertPreUpgradeRestriction(N, d);
  } else {
    assertExistingAppointmentAccess(N, d);
  }
  assert.match(callError(N.away.b,
    `public.meeting_interest_send(${uuid(N.appId)}, 'a', ${uuid(randomUUID())})`),
    /PT403:ACCOUNT_RESTRICTED|PT409:INTEREST_NOT_OPEN|PT404:RESOURCE_NOT_FOUND/);
  sql(`update reel_private.user_account
       set account_state = 'normal'
       where id = ${uuid(N.away.b.id)}`);
  assert.ok(access(N.home.a, N.appId, d.q.questionId,
    d.media.mediaId, 'read').issueToken);
});

console.log(`sprint3-journey-db: ${passed} checks passed`);
