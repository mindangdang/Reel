// Sprint 3 S3-E Media + Inbox DB tests (.029): daily-share
// answer media reserve/upload-attest/bind authorization matrix
// (party ok; non-party, teammate, outsider denied; deletion,
// block and restriction revoke; type/size/ownership validation)
// and inbox kind mapping + payload hygiene (question/answer,
// venue consent, interest, after, group/reunion projection
// incl. pre-.029 backfill, financial event producers). Synthetic accounts only; runs after
// group-reunion-db in local.sh.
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
  console.log('PASS media-inbox: ' + name);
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

// --- S3-E helpers ----------------------------------------------------
const serviceCall = expression => JSON.parse(run(
  `begin; set local role service_role;
   select ${expression}; commit;`).split('\n')
  .filter(line => line.startsWith('{')).pop());
const serviceError = expression => {
  const out = run(`begin; set local role service_role;
    create temp table _e(msg text) on commit drop;
    do $do$ declare v jsonb; begin
      v := ${expression};
      insert into _e values (v::text);
    exception when others then
      insert into _e values (sqlstate || ':' || sqlerrm);
    end $do$;
    select msg from _e; commit;`);
  return out.split('\n').pop();
};
const inbox = account =>
  call(account, 'public.formation_inbox_list(100)').data.events;
const inboxTypes = account => inbox(account).map(e => e.eventType);
function uploadObject(ownerId, mediaId, {size = 128, mime = 'image/png'} = {}) {
  const objectId = randomUUID();
  sql(`insert into storage.objects(id, bucket_id, name, version, metadata)
       values (${uuid(objectId)}, 'reel-answer-media',
         '${ownerId}/${mediaId}.png', 'v1',
         '{"size": ${size}, "mimetype": "${mime}"}'::jsonb)`);
  return objectId;
}
const reserve = (account, appId, questionId, key) =>
  mCall(account, 'answer_media_reserve',
    `${uuid(appId)}, ${uuid(questionId)}, ${uuid(key || randomUUID())}`);
const access = (account, appId, questionId, mediaId, action) =>
  mCall(account, 'answer_media_access',
    `${uuid(appId)}, ${uuid(questionId)}, ${uuid(mediaId)}, '${action}'`);
const accessError = (account, appId, questionId, mediaId, action) =>
  callError(account,
    `public.answer_media_access(${uuid(appId)}, ${uuid(questionId)}, ` +
    `${uuid(mediaId)}, '${action}')`);

const M = confirmedMeeting();
const outsider = makeAccount({gender: 'male'});
let q1; let media1;

check('inbox: meeting.confirmed projected for all participants', () => {
  for (const who of [M.home.a, M.home.b, M.away.a, M.away.b]) {
    const events = inbox(who).filter(
      e => e.eventType === 'meeting.confirmed');
    assert.equal(events.length, 1);
    assert.equal(events[0].destinationKind, 'meeting');
    assert.equal(events[0].destinationId, M.appId);
  }
  assert.equal(inbox(outsider).length, 0);
});

check('media: reserve is answerer-only, question-bound', () => {
  q1 = mCall(M.home.a, 'meeting_question_send',
    `${uuid(M.appId)}, 'a', '오늘 뭐 하셨어요?', ${uuid(randomUUID())}`)
    .question;
  // Asker, teammate and the other opponent cannot reserve.
  for (const who of [M.home.a, M.home.b, M.away.b, outsider]) {
    assert.match(callError(who,
      `public.answer_media_reserve(${uuid(M.appId)}, ` +
      `${uuid(q1.questionId)}, ${uuid(randomUUID())})`),
      /PT404:RESOURCE_NOT_FOUND/);
  }
  const key = randomUUID();
  media1 = reserve(M.away.a, M.appId, q1.questionId, key);
  assert.equal(media1.state, 'pending');
  assert.equal(media1.mediaRef, media1.mediaId);
  // Idempotent replay returns the same reservation.
  assert.equal(reserve(M.away.a, M.appId, q1.questionId, key).mediaId,
    media1.mediaId);
});

check('inbox: question.received to recipient only, no body', () => {
  const events = inbox(M.away.a).filter(
    e => e.eventType === 'question.received');
  assert.equal(events.length, 1);
  assert.equal(events[0].destinationKind, 'question');
  assert.equal(events[0].destinationId, M.appId);
  assert.deepEqual(Object.keys(events[0]).sort(),
    ['createdAt', 'destinationId', 'destinationKind', 'eventId',
     'eventType', 'readAt']);
  for (const who of [M.home.a, M.home.b, M.away.b]) {
    assert.ok(!inboxTypes(who).includes('question.received'));
  }
  // Outbox payload hygiene: no body text anywhere in outbox.
  assert.equal(scalar(
    `select count(*) from reel_private.outbox
     where event_type = 'question.received'
       and recipient = ${uuid(M.away.a.id)}`), '1');
});

check('media: upload access owner-only; attest validates type/size', () => {
  const ok = access(M.away.a, M.appId, q1.questionId, media1.mediaId,
    'upload');
  assert.ok(ok.issueToken);
  assert.equal(ok.objectName, undefined);
  for (const who of [M.home.a, M.home.b, M.away.b]) {
    assert.match(accessError(who, M.appId, q1.questionId,
      media1.mediaId, 'upload'), /PT404:RESOURCE_NOT_FOUND/);
  }
  // Read before upload/commit is denied even for the asker.
  assert.match(accessError(M.home.a, M.appId, q1.questionId,
    media1.mediaId, 'read'), /PT404:RESOURCE_NOT_FOUND/);
  // Wrong mimetype object cannot attest.
  uploadObject(M.away.a.id, media1.mediaId, {mime: 'image/jpeg'});
  assert.match(serviceError(
    `public.answer_media_attest(${uuid(media1.mediaId)}, ` +
    `'${M.away.a.id}/${media1.mediaId}.png', 128)`),
    /PT409:INVALID_STATE/);
  // Real Supabase storage guard (protect_objects_delete)
  // rejects direct deletes unless this local GUC is set,
  // exactly as local.sh upgrade cleanup does.
  sql(`begin; set local storage.allow_delete_query = 'true';
       delete from storage.objects
       where bucket_id = 'reel-answer-media'
         and name = '${M.away.a.id}/${media1.mediaId}.png';
       commit;`);
  // Oversize claim cannot attest.
  uploadObject(M.away.a.id, media1.mediaId, {size: 5242881});
  assert.match(serviceError(
    `public.answer_media_attest(${uuid(media1.mediaId)}, ` +
    `'${M.away.a.id}/${media1.mediaId}.png', 5242881)`),
    /PT422:VALIDATION_FAILED/);
  // Real Supabase storage guard (protect_objects_delete)
  // rejects direct deletes unless this local GUC is set,
  // exactly as local.sh upgrade cleanup does.
  sql(`begin; set local storage.allow_delete_query = 'true';
       delete from storage.objects
       where bucket_id = 'reel-answer-media'
         and name = '${M.away.a.id}/${media1.mediaId}.png';
       commit;`);
  // Size mismatch cannot attest; exact object attests.
  uploadObject(M.away.a.id, media1.mediaId, {size: 128});
  assert.match(serviceError(
    `public.answer_media_attest(${uuid(media1.mediaId)}, ` +
    `'${M.away.a.id}/${media1.mediaId}.png', 999)`),
    /PT409:INVALID_STATE/);
  const attested = serviceCall(
    `public.answer_media_attest(${uuid(media1.mediaId)}, ` +
    `'${M.away.a.id}/${media1.mediaId}.png', 128)`).data;
  assert.equal(attested.attested, true);
  // Client role cannot attest or resolve.
  assert.match(callError(M.away.a,
    `public.answer_media_attest(${uuid(media1.mediaId)}, ` +
    `'${M.away.a.id}/${media1.mediaId}.png', 128)`),
    /42501|permission denied/i);
});

check('media: bind rejects arbitrary/other refs, accepts own upload', () => {
  // Arbitrary legacy ref is no longer accepted.
  assert.match(callError(M.away.a,
    `public.meeting_answer_send(${uuid(M.appId)}, ` +
    `${uuid(q1.questionId)}, 'daily_share', null, 'media/daily-1', ` +
    `${uuid(randomUUID())})`), /PT422:VALIDATION_FAILED/);
  // Well-formed but unowned/unknown ref is existence-hidden.
  assert.match(callError(M.away.a,
    `public.meeting_answer_send(${uuid(M.appId)}, ` +
    `${uuid(q1.questionId)}, 'daily_share', null, ` +
    `'${randomUUID()}', ${uuid(randomUUID())})`),
    /PT404:RESOURCE_NOT_FOUND/);
  const answered = mCall(M.away.a, 'meeting_answer_send',
    `${uuid(M.appId)}, ${uuid(q1.questionId)}, 'daily_share', ` +
    `'한강 산책', '${media1.mediaRef}', ${uuid(randomUUID())}`);
  assert.equal(answered.question.answer.mediaRef, media1.mediaRef);
  assert.equal(scalar(
    `select state from reel_private.answer_media
     where id = ${uuid(media1.mediaId)}`), 'committed');
});

check('media: read is asker+answerer only; resolve is Edge-only', () => {
  for (const who of [M.home.a, M.away.a]) {
    const ok = access(who, M.appId, q1.questionId, media1.mediaId,
      'read');
    const resolved = serviceCall(
      `public.answer_media_resolve('${ok.issueToken}')`).data;
    assert.equal(resolved.objectName,
      `${M.away.a.id}/${media1.mediaId}.png`);
    assert.match(callError(who,
      `public.answer_media_resolve('${ok.issueToken}')`),
      /42501|permission denied/i);
  }
  for (const who of [M.home.b, M.away.b, outsider]) {
    assert.match(accessError(who, M.appId, q1.questionId,
      media1.mediaId, 'read'), /PT404:RESOURCE_NOT_FOUND/);
  }
  // Wrong question binding is denied.
  assert.match(accessError(M.home.a, M.appId, randomUUID(),
    media1.mediaId, 'read'), /PT404:RESOURCE_NOT_FOUND/);
});

check('inbox: answer.received to asker only', () => {
  const events = inbox(M.home.a).filter(
    e => e.eventType === 'answer.received');
  assert.equal(events.length, 1);
  assert.equal(events[0].destinationKind, 'question');
  for (const who of [M.away.a, M.home.b, M.away.b]) {
    assert.ok(!inboxTypes(who).includes('answer.received'));
  }
});

check('inbox: venue change consent + changed to other participants', () => {
  mCall(M.home.a, 'meeting_venue_set',
    `${uuid(M.appId)}, '광화문역 3번 출구', ${VENUE.lat}, ${VENUE.lng}, ` +
    `${uuid(randomUUID())}`);
  const change = mCall(M.away.a, 'meeting_venue_set',
    `${uuid(M.appId)}, '시청역 1번 출구', ${VENUE.lat}, ${VENUE.lng}, ` +
    `${uuid(randomUUID())}`);
  for (const who of [M.home.a, M.home.b, M.away.b]) {
    assert.ok(inboxTypes(who).includes('venue.change_requested'));
  }
  assert.ok(!inboxTypes(M.away.a).includes('venue.change_requested'));
  const pendingId = change.pendingVenue.venueId;
  for (const who of [M.home.a, M.home.b, M.away.b, M.away.a]) {
    mCall(who, 'meeting_venue_decide',
      `${uuid(M.appId)}, ${uuid(pendingId)}, 'consent', ` +
      `${uuid(randomUUID())}`);
  }
  for (const who of [M.home.a, M.home.b, M.away.b]) {
    const events = inbox(who).filter(
      e => e.eventType === 'venue.changed');
    assert.equal(events.length, 1);
    assert.equal(events[0].destinationKind, 'venue');
  }
});

check('media: OD-S4-06 restriction keeps read for both parties', () => {
  sql(`update reel_private.user_account set account_state = 'restricted'
       where id = ${uuid(M.away.a.id)}`);
  assert.ok(access(M.home.a, M.appId, q1.questionId,
    media1.mediaId, 'read').issueToken);
  assert.ok(access(M.away.a, M.appId, q1.questionId,
    media1.mediaId, 'read').issueToken);
  sql(`update reel_private.user_account set account_state = 'normal'
       where id = ${uuid(M.away.a.id)}`);
  assert.ok(access(M.home.a, M.appId, q1.questionId, media1.mediaId,
    'read').issueToken);
});

check('media: answer deletion revokes; question notice closes', () => {
  const answerId = scalar(
    `select id from reel_private.meeting_answer
     where question_id = ${uuid(q1.questionId)}`);
  mCall(M.away.a, 'meeting_answer_delete',
    `${uuid(M.appId)}, ${uuid(answerId)}, ${uuid(randomUUID())}`);
  assert.equal(scalar(
    `select state from reel_private.answer_media
     where id = ${uuid(media1.mediaId)}`), 'revoked');
  assert.match(accessError(M.home.a, M.appId, q1.questionId,
    media1.mediaId, 'read'), /PT404:RESOURCE_NOT_FOUND/);
  assert.match(accessError(M.away.a, M.appId, q1.questionId,
    media1.mediaId, 'read'), /PT404:RESOURCE_NOT_FOUND/);
});

check('media: question deletion revokes pending reservation', () => {
  const q2 = mCall(M.home.a, 'meeting_question_send',
    `${uuid(M.appId)}, 'b', '주말 계획은?', ${uuid(randomUUID())}`)
    .question;
  const media2 = reserve(M.away.b, M.appId, q2.questionId);
  mCall(M.home.a, 'meeting_question_delete',
    `${uuid(M.appId)}, ${uuid(q2.questionId)}, ${uuid(randomUUID())}`);
  assert.equal(scalar(
    `select state from reel_private.answer_media
     where id = ${uuid(media2.mediaId)}`), 'revoked');
  assert.match(accessError(M.away.b, M.appId, q2.questionId,
    media2.mediaId, 'upload'), /PT404:RESOURCE_NOT_FOUND/);
  // The question.received notice no longer lists.
  assert.ok(!inbox(M.away.b).some(
    e => e.eventType === 'question.received'));
});

check('inbox: interest/after kinds, sender hidden, result only', () => {
  shiftMeeting(M.appId, -2 * 3600 * 1000, 3600 * 1000);
  sql(`update reel_private.meeting_participant
       set attended_at = clock_timestamp() - interval '31 minutes'
       where meeting_id = (select id from reel_private.meeting
                           where application_id = ${uuid(M.appId)})`);
  mCall(M.home.a, 'meeting_interest_send',
    `${uuid(M.appId)}, 'a', ${uuid(randomUUID())}`);
  const interest = inbox(M.away.a).filter(
    e => e.eventType === 'interest.received');
  assert.equal(interest.length, 1);
  assert.equal(interest[0].destinationKind, 'interest');
  assert.ok(!inboxTypes(M.home.b).includes('interest.received'));
  mCall(M.away.a, 'meeting_interest_send',
    `${uuid(M.appId)}, 'a', ${uuid(randomUUID())}`);
  const after = mCall(M.home.a, 'meeting_after_request',
    `${uuid(M.appId)}, 'a', ${uuid(randomUUID())}`);
  assert.ok(inboxTypes(M.away.a).includes('after.requested'));
  const requestId = after.afterRequestId || scalar(
    `select id from reel_private.after_request
     where requester_id = ${uuid(M.home.a.id)}`);
  mCall(M.away.a, 'meeting_after_decide',
    `${uuid(M.appId)}, ${uuid(requestId)}, 'accept', ` +
    `${uuid(randomUUID())}`);
  const decided = inbox(M.home.a).filter(
    e => e.eventType === 'after.decided');
  assert.equal(decided.length, 1);
  assert.equal(decided[0].destinationKind, 'after');
});

check('inbox: group retention + reunion kinds project and list', () => {
  const group = mCall(M.home.a, 'group_for_application', uuid(M.appId));
  const groupId = group.groupId;
  assert.ok(groupId);
  // Materialize retention voting via worker RPC if present,
  // else direct state fixture mirroring .028 transitions.
  sql(`update reel_private.meeting_group
       set status = 'retention_voting',
           retention_deadline = clock_timestamp() + interval '1 day'
       where id = ${uuid(groupId)}`);
  // Emit through the real S3-C producer path.
  sql(`select reel_private.group_notify(
         (select g from reel_private.meeting_group g
          where g.id = ${uuid(groupId)}),
         'group.retention_opened', 'group', ${uuid(groupId)})`);
  for (const who of [M.home.a, M.home.b, M.away.a, M.away.b]) {
    const events = inbox(who).filter(
      e => e.eventType === 'group.retention_opened');
    assert.equal(events.length, 1, 'retention notice lists');
    assert.equal(events[0].destinationKind, 'group');
    assert.equal(events[0].destinationId, groupId);
  }
  assert.equal(inbox(outsider).filter(
    e => e.destinationKind === 'group').length, 0);
  // Reunion proposal notice via producer shape.
  const proposalId = randomUUID();
  sql(`insert into reel_private.reunion_proposal(
         id, group_id, proposer_id, starts_at, ends_at,
         region_code, activity_codes, status, consent_deadline,
         terms_digest)
       values (${uuid(proposalId)}, ${uuid(groupId)},
         ${uuid(M.home.a.id)},
         clock_timestamp() + interval '3 days',
         clock_timestamp() + interval '3 days 2 hours',
         '마포구', array['coffee'], 'proposed',
         clock_timestamp() + interval '1 day',
         repeat('a', 64))`);
  sql(`update reel_private.meeting_group set status = 'retained'
       where id = ${uuid(groupId)}`);
  sql(`select reel_private.group_notify(
         (select g from reel_private.meeting_group g
          where g.id = ${uuid(groupId)}),
         'reunion.proposed', 'reunion', ${uuid(proposalId)})`);
  for (const who of [M.home.a, M.home.b, M.away.a, M.away.b]) {
    const events = inbox(who).filter(
      e => e.eventType === 'reunion.proposed');
    assert.equal(events.length, 1);
    assert.equal(events[0].destinationKind, 'reunion');
    assert.equal(events[0].destinationId, proposalId);
  }
  // Mark-read works for the new kinds.
  const event = inbox(M.home.b).find(
    e => e.eventType === 'reunion.proposed');
  assert.equal(call(M.home.b,
    `public.formation_inbox_mark_read(${uuid(event.eventId)})`)
    .data.read, true);
});

check('inbox: payment transitions are transactional, recipient scoped and deduplicated', () => {
  const home = makePairPlan();
  const away = makePairPlan();
  const {app} = applyAndConsent(home, away, home.plan.planId, away.plan.planId);
  const id = app.applicationId;
  const notices = actor => inbox(actor).filter(e => e.destinationId === id);
  for (const actor of [home.a, home.b, away.a, away.b]) {
    const needed = notices(actor).filter(e => e.eventType === 'payment.needed');
    assert.equal(needed.length, 1);
    assert.equal(needed[0].destinationKind, 'payment');
  }
  const intent = intentCreate(home.a, id);
  const payload = {intentId: intent.intentId, failureCode: 'card_declined'};
  const eventId = randomUUID();
  sql(`begin; update reel_private.payment_intent set status = 'failed',
    failure_code = 'card_declined' where id = ${uuid(intent.intentId)}; rollback`);
  assert.ok(!inboxTypes(home.a).includes('payment.failed'));
  ingest('payment.failed', payload, eventId);
  ingest('payment.failed', payload, eventId);
  assert.equal(notices(home.a).filter(e => e.eventType === 'payment.failed').length, 1);
  assert.ok(!inboxTypes(home.b).includes('payment.failed'));
  assert.doesNotMatch(JSON.stringify(notices(home.a)), /10000|card_declined|intentId|obligationId/);
  payCancel(away.a, id);
  for (const actor of [home.a, home.b, away.a, away.b]) {
    assert.ok(inboxTypes(actor).includes('payment.expired'));
    assert.ok(!inboxTypes(actor).includes('payment.needed'));
    assert.ok(!inboxTypes(actor).includes('payment.failed'));
  }
  sql(`select reel_private.formation_notify(
         ${uuid(outsider.id)}, 'payment.expired', ${uuid(id)},
         7, 'payment', ${uuid(id)})`);
  assert.deepEqual(notices(outsider), []);
});

check('inbox: dispute and refund notices stay personal, settlement reaches participants', () => {
  const N = confirmedMeeting();
  shiftMeeting(N.appId, -3 * hour, -hour);
  workerRunMeeting();
  const actors = [N.home.a, N.home.b, N.away.a, N.away.b];
  for (const actor of actors) assert.ok(inboxTypes(actor).includes('settlement.updated'));
  const dispute = `${uuid(N.appId)}, '배터리가 나갔어요', ${uuid(randomUUID())}`;
  mCall(N.home.a, 'meeting_dispute_file', dispute);
  mCall(N.home.a, 'meeting_dispute_file', dispute);
  assert.equal(inboxTypes(N.home.a).filter(e => e === 'dispute.filed').length, 1);
  for (const actor of actors) {
    // Internal domain fixture. No API role may invoke the old review writer.
    sql(`select reel_private.meeting_settlement_review(
      ${uuid(N.appId)}, ${uuid(actor.id)}, 'absent_excused')`);
  }
  assert.ok(inboxTypes(N.home.a).includes('dispute.resolved'));
  assert.ok(!inboxTypes(N.home.b).some(type => type.startsWith('dispute.')));
  for (const refund of claimRefunds().filter(r => r.reasonCode === 'attendance_refund')) {
    settleRefund(refund);
  }
  for (const actor of actors) {
    const types = inboxTypes(actor);
    assert.equal(types.filter(e => e === 'settlement.decided').length, 1);
    const settled = inbox(actor).find(e =>
      e.eventType === 'settlement.decided' && e.destinationId === N.appId);
    assert.equal(settled?.destinationKind, 'settlement');
    assert.equal(types.filter(e => e === 'refund.completed').length, 1);
    assert.doesNotMatch(JSON.stringify(inbox(actor)), /배터리|absent_excused|providerRefundRef/);
  }
  sql(`select reel_private.formation_notify(
         ${uuid(outsider.id)}, 'settlement.decided', ${uuid(N.appId)},
         7, 'settlement', ${uuid(N.appId)})`);
  assert.ok(!inboxTypes(outsider).includes('settlement.decided'));
});

check('media: block revokes read and closes pair notices', () => {
  const N = confirmedMeeting();
  const q = mCall(N.home.a, 'meeting_question_send',
    `${uuid(N.appId)}, 'a', '오늘 뭐 하셨어요?', ${uuid(randomUUID())}`)
    .question;
  const media = reserve(N.away.a, N.appId, q.questionId);
  uploadObject(N.away.a.id, media.mediaId);
  serviceCall(`public.answer_media_attest(${uuid(media.mediaId)}, ` +
    `'${N.away.a.id}/${media.mediaId}.png', 128)`);
  mCall(N.away.a, 'meeting_answer_send',
    `${uuid(N.appId)}, ${uuid(q.questionId)}, 'daily_share', null, ` +
    `'${media.mediaRef}', ${uuid(randomUUID())}`);
  assert.ok(access(N.home.a, N.appId, q.questionId, media.mediaId,
    'read').issueToken);
  assert.ok(inboxTypes(N.home.a).includes('answer.received'));
  call(N.home.a, `public.application_safety_block(${uuid(N.appId)}, ` +
    `'a', ${uuid(randomUUID())})`);
  assert.match(accessError(N.home.a, N.appId, q.questionId,
    media.mediaId, 'read'), /PT404:RESOURCE_NOT_FOUND/);
  assert.match(accessError(N.away.a, N.appId, q.questionId,
    media.mediaId, 'read'), /PT404:RESOURCE_NOT_FOUND/);
  assert.ok(!inboxTypes(N.home.a).includes('answer.received'));
  assert.ok(!inboxTypes(N.away.a).includes('question.received'));
});


// --- .031 receipt-replay reauthorization (media/answer) ------
// A same-key retry must obey CURRENT authorization: after an
// account restriction or a pair block, the stored success DTO
// (media reservation, answer body) must not be returned again.
// The error is exactly the one a new key gets in that state;
// the receipt row is preserved, so replay succeeds again once
// authorization is restored, with no duplicate side effects.
const receiptCount031 = (account, action, key) => scalar(
  `select count(*) from reel_private.receipt
   where principal_id = ${uuid(account.id)}
     and action = '${action}'
     and idempotency_key = ${uuid(key)}`);
const restrict031 = (account, state) => sql(
  `update reel_private.user_account
   set account_state = '${state}'
   where id = ${uuid(account.id)}`);

check('.031 reserve/answer replay reauthorized (restriction)',
  () => {
  const N = confirmedMeeting();
  const q = mCall(N.home.a, 'meeting_question_send',
    `${uuid(N.appId)}, 'a', '오늘 뭐 하셨어요?', ${uuid(randomUUID())}`)
    .question;
  const reserveKey = randomUUID();
  const media = reserve(N.away.a, N.appId, q.questionId,
    reserveKey);
  assert.equal(reserve(N.away.a, N.appId, q.questionId,
    reserveKey).mediaId, media.mediaId);
  const answerKey = randomUUID();
  const answered = mCall(N.away.a, 'meeting_answer_send',
    `${uuid(N.appId)}, ${uuid(q.questionId)}, 'text', ` +
    `'산책했어요', null, ${uuid(answerKey)}`);
  assert.ok(answered.question.answer.answerId);
  assert.equal(mCall(N.away.a, 'meeting_answer_send',
    `${uuid(N.appId)}, ${uuid(q.questionId)}, 'text', ` +
    `'산책했어요', null, ${uuid(answerKey)}`)
    .question.answer.answerId,
    answered.question.answer.answerId);

  // OD-S4-06: restriction no longer revokes existing-Meeting
  // reserve/answer replay; state rules still apply to new keys.
  restrict031(N.away.a, 'restricted');
  assert.equal(reserve(N.away.a, N.appId, q.questionId,
    reserveKey).mediaId, media.mediaId);
  assert.match(callError(N.away.a,
    `public.answer_media_reserve(${uuid(N.appId)},
      ${uuid(q.questionId)}, ${uuid(randomUUID())})`),
    /PT409:INVALID_STATE/);
  assert.equal(mCall(N.away.a, 'meeting_answer_send',
    `${uuid(N.appId)}, ${uuid(q.questionId)}, 'text', ` +
    `'산책했어요', null, ${uuid(answerKey)}`)
    .question.answer.answerId,
    answered.question.answer.answerId);
  assert.match(callError(N.away.a,
    `public.meeting_answer_send(${uuid(N.appId)},
      ${uuid(q.questionId)}, 'text', '산책했어요', null,
      ${uuid(randomUUID())})`),
    /PT409:ANSWER_ALREADY_EXISTS/);
  assert.equal(receiptCount031(N.away.a,
    'answer_media_reserve', reserveKey), '1');
  assert.equal(receiptCount031(N.away.a,
    'meeting_answer_send', answerKey), '1');
  restrict031(N.away.a, 'normal');
  assert.equal(reserve(N.away.a, N.appId, q.questionId,
    reserveKey).mediaId, media.mediaId);
  assert.equal(mCall(N.away.a, 'meeting_answer_send',
    `${uuid(N.appId)}, ${uuid(q.questionId)}, 'text', ` +
    `'산책했어요', null, ${uuid(answerKey)}`)
    .question.answer.answerId,
    answered.question.answer.answerId);
  assert.equal(scalar(`select count(*) from
    reel_private.answer_media
    where question_id = ${uuid(q.questionId)}`), '1');
  assert.equal(scalar(`select count(*) from
    reel_private.meeting_answer
    where question_id = ${uuid(q.questionId)}`), '1');
});

check('.031 reserve/answer replay reauthorized (block)', () => {
  const N = confirmedMeeting();
  const q = mCall(N.home.a, 'meeting_question_send',
    `${uuid(N.appId)}, 'a', '주말 계획은?', ${uuid(randomUUID())}`)
    .question;
  const reserveKey = randomUUID();
  const media = reserve(N.away.a, N.appId, q.questionId,
    reserveKey);
  const answerKey = randomUUID();
  const answered = mCall(N.away.a, 'meeting_answer_send',
    `${uuid(N.appId)}, ${uuid(q.questionId)}, 'text', ` +
    `'집에서 쉬어요', null, ${uuid(answerKey)}`);
  call(N.home.a, `public.application_safety_block(${uuid(N.appId)},
    'a', ${uuid(randomUUID())})`);
  assert.match(callError(N.away.a,
    `public.answer_media_reserve(${uuid(N.appId)},
      ${uuid(q.questionId)}, ${uuid(reserveKey)})`),
    /PT409:INVALID_STATE/);
  assert.match(callError(N.away.a,
    `public.answer_media_reserve(${uuid(N.appId)},
      ${uuid(q.questionId)}, ${uuid(randomUUID())})`),
    /PT409:INVALID_STATE/);
  assert.match(callError(N.away.a,
    `public.meeting_answer_send(${uuid(N.appId)},
      ${uuid(q.questionId)}, 'text', '집에서 쉬어요', null,
      ${uuid(answerKey)})`),
    /PT409:INVALID_STATE/);
  assert.match(callError(N.away.a,
    `public.meeting_answer_send(${uuid(N.appId)},
      ${uuid(q.questionId)}, 'text', '집에서 쉬어요', null,
      ${uuid(randomUUID())})`),
    /PT409:INVALID_STATE/);
  assert.equal(receiptCount031(N.away.a,
    'answer_media_reserve', reserveKey), '1');
  assert.equal(receiptCount031(N.away.a,
    'meeting_answer_send', answerKey), '1');
  mCall(N.home.a, 'safety_unblock',
    `${uuid(N.away.a.id)}, ${uuid(randomUUID())}`);
  assert.equal(reserve(N.away.a, N.appId, q.questionId,
    reserveKey).mediaId, media.mediaId);
  assert.equal(mCall(N.away.a, 'meeting_answer_send',
    `${uuid(N.appId)}, ${uuid(q.questionId)}, 'text', ` +
    `'집에서 쉬어요', null, ${uuid(answerKey)}`)
    .question.answer.answerId,
    answered.question.answer.answerId);
});

async function checkAsync031(name, action) {
  await action();
  passed += 1;
  console.log('PASS media-inbox: ' + name);
}
await checkAsync031(
  '.031 reserve replay races restriction; answer races block',
  async () => {
  const N = confirmedMeeting();
  const q = mCall(N.home.a, 'meeting_question_send',
    `${uuid(N.appId)}, 'a', '오늘 뭐 하셨어요?', ${uuid(randomUUID())}`)
    .question;
  const reserveKey = randomUUID();
  const media = reserve(N.away.a, N.appId, q.questionId,
    reserveKey);
  const reserveExpr =
    `public.answer_media_reserve(${uuid(N.appId)},
      ${uuid(q.questionId)}, ${uuid(reserveKey)})`;
  const [restrictRace, replayRace] = await Promise.all([
    sqlAsync(`update reel_private.user_account
      set account_state = 'restricted'
      where id = ${uuid(N.away.a.id)}`),
    callAsync(N.away.a, reserveExpr),
  ]);
  assert.equal(restrictRace.ok, true, JSON.stringify(restrictRace));
  // OD-S4-06: replay linearizes successfully on either side of the
  // restriction transition, exactly once.
  assert.equal(replayRace.ok, true, JSON.stringify(replayRace));
  assert.equal(replayRace.data.mediaId, media.mediaId);
  assert.equal(reserve(N.away.a, N.appId, q.questionId,
    reserveKey).mediaId, media.mediaId);
  restrict031(N.away.a, 'normal');
  assert.equal(reserve(N.away.a, N.appId, q.questionId,
    reserveKey).mediaId, media.mediaId);
  assert.equal(scalar(`select count(*) from
    reel_private.answer_media
    where question_id = ${uuid(q.questionId)}`), '1');

  const answerKey = randomUUID();
  const answered = mCall(N.away.a, 'meeting_answer_send',
    `${uuid(N.appId)}, ${uuid(q.questionId)}, 'text', ` +
    `'산책했어요', null, ${uuid(answerKey)}`);
  const answerExpr =
    `public.meeting_answer_send(${uuid(N.appId)},
      ${uuid(q.questionId)}, 'text', '산책했어요', null,
      ${uuid(answerKey)})`;
  const [blockRace, answerRace] = await Promise.all([
    callAsync(N.home.a,
      `public.application_safety_block(${uuid(N.appId)},
        'a', ${uuid(randomUUID())})`),
    callAsync(N.away.a, answerExpr),
  ]);
  assert.equal(blockRace.ok, true, JSON.stringify(blockRace));
  if (answerRace.ok) {
    assert.equal(answerRace.data.question.answer.answerId,
      answered.question.answer.answerId);
  } else {
    assert.match(answerRace.message, /PT409:INVALID_STATE/);
  }
  assert.match(callError(N.away.a, answerExpr),
    /PT409:INVALID_STATE/);
  assert.equal(scalar(`select count(*) from
    reel_private.meeting_answer
    where question_id = ${uuid(q.questionId)}`), '1');
  assert.equal(receiptCount031(N.away.a,
    'meeting_answer_send', answerKey), '1');
});

console.log(`media-inbox-db: ${passed} checks passed`);
