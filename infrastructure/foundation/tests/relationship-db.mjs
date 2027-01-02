// Sprint 3 S3-B Relationship query/block DB tests (.027):
// friendship_list/detail projections (nickname + slot only,
// never accountId), ended-friendship history, outsider/
// teammate existence hiding, friendship_block and
// meeting_block_counterpart (safety cascade + Friendship
// end + contact-consent withdrawal, replay never re-blocks,
// unblock never revives). Interest/After/Friendship
// creation itself is the .025 contract (meeting-db.mjs);
// here it is only the fixture path to a Friendship.
// P7 W1 (.047): Q27 C contact consent disabled (constant
// false/false projection, legacy rows inert), Q29/Q30
// interest-withdraw terminates pending after / accept
// revalidates, Q31/Q40 90-day inactivity expiry, OD-A12
// every block entry point ends the Friendship. Red Team
// P1 regressions: expire_due limit starvation, restricted/
// revoked requester accept revalidation, active re-accept
// period reset.
// Synthetic accounts only. Runs after meeting-db in
// local.sh.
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
  console.log('PASS relationship: ' + name);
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

// --- .027 relationship query/block ----------------------------------

const rename = (account, nickname) => sql(
  `update reel_private.profile set nickname = '${nickname}'
   where account_id = ${uuid(account.id)}`);
const attended = (appId, ...accounts) => sql(
  `update reel_private.meeting_participant
   set attended_at = clock_timestamp() - interval '31 minutes'
   where meeting_id = (select id from reel_private.meeting
                       where application_id = ${uuid(appId)})
     and account_id in (${accounts.map(a => uuid(a.id)).join(', ')})`);
// Mutual interest -> After request -> explicit accept (.025).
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

const A = confirmedMeeting();
rename(A.home.a, '홈에이');
rename(A.away.b, '어웨이에이');
rename(A.home.b, '홈비');
rename(A.away.a, '어웨이비');
const outsider = makeAccount({gender: 'male'});

check('.027 grants are authenticated-only', () => {
  for (const fn of [
    'public.friendship_list(integer)',
    'public.friendship_detail(uuid)',
    'public.friendship_block(uuid,uuid)',
    'public.meeting_block_counterpart(uuid,text,uuid)',
  ]) {
    assert.equal(bool(
      `select has_function_privilege('authenticated', '${fn}', 'EXECUTE')`), true, fn);
    assert.equal(bool(
      `select has_function_privilege('anon', '${fn}', 'EXECUTE')`), false, fn);
    assert.equal(bool(
      `select has_function_privilege('service_role', '${fn}', 'EXECUTE')`), false, fn);
  }
  assert.equal(bool(`select has_function_privilege(
    'authenticated',
    'reel_private.friendship_dto(reel_private.friendship,uuid)',
    'EXECUTE')`), false);
  assert.match(callError(A.home.a,
    'public.friendship_list(0)'), /PT422:VALIDATION_FAILED/);
  assert.match(callError(A.home.a,
    'public.friendship_list(101)'), /PT422:VALIDATION_FAILED/);
});

let friendshipId;
check('friendship list/detail projection, pair-private', () => {
  attended(A.appId, A.home.a, A.away.b, A.home.b, A.away.a);
  friendshipId = makeFriendship(
    A.appId, A.home.a, 'b', A.away.b, 'a');
  mCall(A.home.a, 'friendship_chat_send',
    `${uuid(friendshipId)}, '오늘 즐거웠어요', ${uuid(randomUUID())}`);
  // Q27 C (.047): consent creation is refused server-side and
  // writes neither a consent row nor a receipt, so a same-key
  // retry keeps refusing. (Was: first consent succeeded and
  // projected myConsent=true.)
  const consentKey = randomUUID();
  assert.match(callError(A.home.a,
    `public.friendship_contact_consent(${uuid(friendshipId)}, ${uuid(consentKey)})`),
    /PT409:INVALID_STATE/);
  assert.match(callError(A.home.a,
    `public.friendship_contact_consent(${uuid(friendshipId)}, ${uuid(consentKey)})`),
    /PT409:INVALID_STATE/);
  assert.equal(scalar(`select count(*) from
    reel_private.contact_exchange_consent
    where friendship_id = ${uuid(friendshipId)}`), '0');
  assert.equal(scalar(`select count(*) from reel_private.receipt
    where principal_id = ${uuid(A.home.a.id)}
      and action = 'friendship_contact_consent'`), '0');
  // Outsider stays existence-hidden, not PT409.
  assert.match(callError(outsider,
    `public.friendship_contact_consent(${uuid(friendshipId)}, ${uuid(randomUUID())})`),
    /PT404:RESOURCE_NOT_FOUND/);
  // A pre-.047 legacy consent row is preserved inert: it is
  // never projected (constant false/false below) and is only
  // removed by the existing termination paths.
  sql(`insert into reel_private.contact_exchange_consent(
         friendship_id, account_id)
       values (${uuid(friendshipId)}, ${uuid(A.home.a.id)}),
              (${uuid(friendshipId)}, ${uuid(A.away.b.id)})`);

  const list = mCall(A.home.a, 'friendship_list', '50');
  assert.equal(list.friendships.length, 1);
  const row = list.friendships[0];
  assert.equal(row.friendshipId, friendshipId);
  assert.equal(row.counterpartNickname, '어웨이에이');
  assert.equal(row.counterpartSlot, 'b');
  assert.equal(row.status, 'active');
  assert.equal(row.sourceApplicationId, A.appId);
  assert.equal(row.endedAt, null);
  // Q27 C: constant projection even with legacy rows present.
  assert.equal(row.contactExchange.myConsent, false);
  assert.equal(row.contactExchange.mutualConsent, false);
  assert.equal(row.lastMessage.body, '오늘 즐거웠어요');
  assert.equal(row.lastMessage.senderRef, 'me');
  // Counterpart accountId never leaves the server.
  assert.ok(!JSON.stringify(list).includes(A.away.b.id));
  assert.ok(!JSON.stringify(list).includes(A.home.a.id));

  const detail = mCall(A.away.b, 'friendship_detail',
    uuid(friendshipId)).friendship;
  assert.equal(detail.counterpartNickname, '홈에이');
  assert.equal(detail.counterpartSlot, 'a');
  assert.equal(detail.contactExchange.myConsent, false);
  assert.equal(detail.contactExchange.mutualConsent, false);
  assert.equal(detail.lastMessage.senderRef, 'friend');
  const chatList = mCall(A.home.a, 'friendship_chat_list',
    `${uuid(friendshipId)}, 10`);
  assert.deepEqual(chatList.contactExchange,
    {myConsent: false, mutualConsent: false});
  assert.equal(chatList.messages.length, 1);

  // Teammates and outsiders see nothing of the pair.
  assert.equal(mCall(A.home.b, 'friendship_list', '50')
    .friendships.length, 0);
  assert.equal(mCall(outsider, 'friendship_list', '50')
    .friendships.length, 0);
  assert.match(callError(A.home.b,
    `public.friendship_detail(${uuid(friendshipId)})`),
    /PT404:RESOURCE_NOT_FOUND/);
  assert.match(callError(outsider,
    `public.friendship_detail(${uuid(friendshipId)})`),
    /PT404:RESOURCE_NOT_FOUND/);
  assert.match(callError(A.home.a,
    `public.friendship_detail(${uuid(randomUUID())})`),
    /PT404:RESOURCE_NOT_FOUND/);
});

check('ended friendship stays listed, chat closes', () => {
  const ended = mCall(A.away.b, 'friendship_end',
    `${uuid(friendshipId)}, ${uuid(randomUUID())}`);
  assert.equal(ended.status, 'ended');
  const list = mCall(A.home.a, 'friendship_list', '50');
  assert.equal(list.friendships.length, 1);
  assert.equal(list.friendships[0].status, 'ended');
  assert.ok(list.friendships[0].endedAt);
  // Ending withdrew contact-consent visibility (.025) and
  // still deletes the inert legacy consent rows (Q27 C/Q31).
  assert.equal(list.friendships[0].contactExchange.myConsent,
               false);
  assert.equal(scalar(`select count(*) from
    reel_private.contact_exchange_consent
    where friendship_id = ${uuid(friendshipId)}`), '0');
  assert.equal(scalar(`select ended_reason from
    reel_private.friendship where id = ${uuid(friendshipId)}`),
    'manual');
  assert.match(callError(A.home.a,
    `public.friendship_chat_send(${uuid(friendshipId)}, '아직 계세요?', ${uuid(randomUUID())})`),
    /PT409:CHAT_NOT_OPEN/);
});

let blockedFriendshipId;
check('friendship_block ends, hides, replay/unblock safe', () => {
  blockedFriendshipId = makeFriendship(
    A.appId, A.home.b, 'a', A.away.a, 'b');
  // Q27 C: consent can no longer be created; seed pre-.047
  // legacy rows directly to prove block still deletes them
  // and the DTO never projects them.
  sql(`insert into reel_private.contact_exchange_consent(
         friendship_id, account_id)
       values (${uuid(blockedFriendshipId)}, ${uuid(A.home.b.id)}),
              (${uuid(blockedFriendshipId)}, ${uuid(A.away.a.id)})`);
  assert.deepEqual(mCall(A.home.b, 'friendship_detail',
    uuid(blockedFriendshipId)).friendship.contactExchange,
    {myConsent: false, mutualConsent: false});

  const key = randomUUID();
  const blocked = mCall(A.home.b, 'friendship_block',
    `${uuid(blockedFriendshipId)}, ${uuid(key)}`);
  assert.equal(blocked.status, 'ended');
  assert.equal(blocked.blocked, true);
  assert.ok(!JSON.stringify(blocked).includes(A.away.a.id));

  // Existence-hidden both ways while blocked.
  assert.equal(mCall(A.home.b, 'friendship_list', '50')
    .friendships.length, 0);
  assert.equal(mCall(A.away.a, 'friendship_list', '50')
    .friendships.length, 0);
  assert.match(callError(A.away.a,
    `public.friendship_detail(${uuid(blockedFriendshipId)})`),
    /PT404:RESOURCE_NOT_FOUND/);
  assert.equal(mCall(A.home.b, 'meeting_interest_list',
    uuid(A.appId)).interests.length, 0);
  const chat = mCall(A.away.a, 'friendship_chat_list',
    `${uuid(blockedFriendshipId)}, 10`);
  assert.equal(chat.messages.length, 0);
  assert.equal(chat.status, 'ended');
  // Contact consent rows are gone, not just hidden.
  assert.equal(scalar(`select count(*) from
    reel_private.contact_exchange_consent
    where friendship_id = ${uuid(blockedFriendshipId)}`), '0');
  assert.equal(scalar(`select ended_reason from
    reel_private.friendship
    where id = ${uuid(blockedFriendshipId)}`), 'blocked');

  // Same-key replay: still blocked, no error, no revival.
  const replay = mCall(A.home.b, 'friendship_block',
    `${uuid(blockedFriendshipId)}, ${uuid(key)}`);
  assert.equal(replay.blocked, true);
  assert.equal(replay.status, 'ended');

  // Unblock (existing safety surface) never revives the
  // Friendship: it reappears as ended history only.
  mCall(A.home.b, 'safety_unblock',
    `${uuid(A.away.a.id)}, ${uuid(randomUUID())}`);
  const after = mCall(A.home.b, 'friendship_list', '50');
  assert.equal(after.friendships.length, 1);
  assert.equal(after.friendships[0].status, 'ended');
  assert.match(callError(A.home.b,
    `public.friendship_chat_send(${uuid(blockedFriendshipId)}, '다시 시작해요', ${uuid(randomUUID())})`),
    /PT409:CHAT_NOT_OPEN/);
  // Replay after unblock must not re-block.
  const replay2 = mCall(A.home.b, 'friendship_block',
    `${uuid(blockedFriendshipId)}, ${uuid(key)}`);
  assert.equal(replay2.blocked, false);
  assert.equal(replay2.status, 'ended');
});

check('meeting_block_counterpart by slot, no friendship yet', () => {
  const B = confirmedMeeting();
  attended(B.appId, B.home.a, B.away.a);
  const key = randomUUID();
  const blocked = mCall(B.home.a, 'meeting_block_counterpart',
    `${uuid(B.appId)}, 'a', ${uuid(key)}`);
  assert.equal(blocked.counterpartRef, 'opponent_a');
  assert.equal(blocked.blocked, true);
  assert.ok(!JSON.stringify(blocked).includes(B.away.a.id));
  // Interest to the blocked counterpart is closed (.025).
  assert.match(callError(B.home.a,
    `public.meeting_interest_send(${uuid(B.appId)}, 'a', ${uuid(randomUUID())})`),
    /PT409:INTEREST_NOT_OPEN/);
  assert.match(callError(B.away.a,
    `public.meeting_interest_send(${uuid(B.appId)}, 'a', ${uuid(randomUUID())})`),
    /PT409:INTEREST_NOT_OPEN/);
  const replay = mCall(B.home.a, 'meeting_block_counterpart',
    `${uuid(B.appId)}, 'a', ${uuid(key)}`);
  assert.equal(replay.blocked, true);
  // Outsider and bad slot stay existence-hidden/validation.
  assert.match(callError(outsider,
    `public.meeting_block_counterpart(${uuid(B.appId)}, 'a', ${uuid(randomUUID())})`),
    /PT404:RESOURCE_NOT_FOUND/);
  assert.match(callError(B.home.a,
    `public.meeting_block_counterpart(${uuid(B.appId)}, 'c', ${uuid(randomUUID())})`),
    /PT422:VALIDATION_FAILED/);
});

// --- OD-A12 (.047): every block entry point ends Friendship ---
// friendship_block is covered above; safety_block (teammate
// entry) and meeting_block_counterpart with an existing
// Friendship must apply the identical policy: Friendship
// ended, chat access/send blocked, consent rows deleted, no
// auto-restore on unblock, confirmed Meeting and paid
// obligations untouched.
const friendshipRow = fid => scalar(
  `select status || '|' || coalesce(ended_reason, '-')
   from reel_private.friendship where id = ${uuid(fid)}`);
const consentRows = fid => scalar(
  `select count(*) from reel_private.contact_exchange_consent
   where friendship_id = ${uuid(fid)}`);
const seedConsent = (fid, x, y) => sql(
  `insert into reel_private.contact_exchange_consent(
     friendship_id, account_id)
   values (${uuid(fid)}, ${uuid(x.id)}),
          (${uuid(fid)}, ${uuid(y.id)})`);

check('OD-A12 safety_block ends friendship, unblock never revives', () => {
  const S = confirmedMeeting();
  attended(S.appId, S.home.a, S.away.b);
  const fid = makeFriendship(S.appId, S.home.a, 'b', S.away.b, 'a');
  mCall(S.home.a, 'friendship_chat_send',
    `${uuid(fid)}, '차단 전 메시지', ${uuid(randomUUID())}`);
  seedConsent(fid, S.home.a, S.away.b);
  // safety_block is relation-authorized for an active Team
  // pair; the Friendship pair later forming a Team is the
  // reachable shape (fixture team, as makeTeam seeds).
  makeTeam(S.home.a, S.away.b);
  const blocked = mCall(S.home.a, 'safety_block',
    `${uuid(S.away.b.id)}, ${uuid(randomUUID())}`);
  assert.equal(blocked.block.state, 'blocked');
  assert.equal(friendshipRow(fid), 'ended|blocked');
  assert.equal(consentRows(fid), '0');
  // Chat access/send blocked both ways while blocked.
  assert.equal(mCall(S.away.b, 'friendship_chat_list',
    `${uuid(fid)}, 10`).messages.length, 0);
  assert.match(callError(S.away.b,
    `public.friendship_chat_send(${uuid(fid)}, '보이나요?', ${uuid(randomUUID())})`),
    /PT409:CHAT_NOT_OPEN/);
  assert.match(callError(S.home.a,
    `public.friendship_detail(${uuid(fid)})`),
    /PT404:RESOURCE_NOT_FOUND/);
  // Confirmed appointment and payment duties are independent.
  assert.equal(internalStatus(S.appId), 'confirmed');
  assert.equal(obligationState(S.appId, S.home.a.id), 'paid');
  assert.equal(refundCount(S.appId), '0');
  // Unblock never auto-restores Friendship, chat or consent.
  mCall(S.home.a, 'safety_unblock',
    `${uuid(S.away.b.id)}, ${uuid(randomUUID())}`);
  assert.equal(friendshipRow(fid), 'ended|blocked');
  assert.equal(consentRows(fid), '0');
  const after = mCall(S.home.a, 'friendship_list', '50');
  assert.equal(after.friendships.length, 1);
  assert.equal(after.friendships[0].status, 'ended');
  assert.match(callError(S.home.a,
    `public.friendship_chat_send(${uuid(fid)}, '다시 시작해요', ${uuid(randomUUID())})`),
    /PT409:CHAT_NOT_OPEN/);
  assert.equal(internalStatus(S.appId), 'confirmed');
});

check('OD-A12 meeting_block_counterpart ends existing friendship', () => {
  const T = confirmedMeeting();
  attended(T.appId, T.home.a, T.away.b);
  const fid = makeFriendship(T.appId, T.home.a, 'b', T.away.b, 'a');
  seedConsent(fid, T.home.a, T.away.b);
  const blocked = mCall(T.home.a, 'meeting_block_counterpart',
    `${uuid(T.appId)}, 'b', ${uuid(randomUUID())}`);
  assert.equal(blocked.blocked, true);
  assert.equal(friendshipRow(fid), 'ended|blocked');
  assert.equal(consentRows(fid), '0');
  assert.match(callError(T.away.b,
    `public.friendship_chat_send(${uuid(fid)}, '보이나요?', ${uuid(randomUUID())})`),
    /PT409:CHAT_NOT_OPEN/);
  assert.equal(internalStatus(T.appId), 'confirmed');
  assert.equal(obligationState(T.appId, T.away.b.id), 'paid');
  assert.equal(refundCount(T.appId), '0');
  mCall(T.home.a, 'safety_unblock',
    `${uuid(T.away.b.id)}, ${uuid(randomUUID())}`);
  assert.equal(friendshipRow(fid), 'ended|blocked');
  assert.match(callError(T.home.a,
    `public.friendship_chat_send(${uuid(fid)}, '다시 시작해요', ${uuid(randomUUID())})`),
    /PT409:CHAT_NOT_OPEN/);
});

check('OD-A12 formation_block insert cascades (shared core)', () => {
  // The cascade hangs off the block row itself, so an entry
  // point that only inserts the row cannot skip Friendship
  // termination (direct-insert fixture boundary).
  const U = confirmedMeeting();
  attended(U.appId, U.home.a, U.away.b);
  const fid = makeFriendship(U.appId, U.home.a, 'b', U.away.b, 'a');
  seedConsent(fid, U.home.a, U.away.b);
  sql(`insert into reel_private.formation_block(blocker, blocked)
       values (${uuid(U.away.b.id)}, ${uuid(U.home.a.id)})`);
  assert.equal(friendshipRow(fid), 'ended|blocked');
  assert.equal(consentRows(fid), '0');
  assert.equal(internalStatus(U.appId), 'confirmed');
});

// --- .030 receipt-replay reauthorization --------------------
// A same-key retry must obey CURRENT authorization: after a
// block, account restriction or Friendship termination the
// stored success DTO (mutual state, friendshipId, consent
// state, message) must not be returned again. The error is
// exactly the one a new key gets in that state; the receipt
// row itself is preserved, so a retry succeeds again once
// authorization is restored (unblock / restriction lifted)
// with no duplicate side effects. Safety exits (withdraw,
// friendship_end, report, block) stay available to a
// restricted account, mirroring block/report/leave.
const receiptCount = (account, action, key) => scalar(
  `select count(*) from reel_private.receipt
   where principal_id = ${uuid(account.id)}
     and action = '${action}'
     and idempotency_key = ${uuid(key)}`);
const restrict = (account, state) => sql(
  `update reel_private.user_account
   set account_state = '${state}'
   where id = ${uuid(account.id)}`);

check('.030 interest/after replay reauthorized after block', () => {
  const C = confirmedMeeting();
  attended(C.appId, C.home.a, C.away.b, C.home.b, C.away.a);
  const sendKey = randomUUID();
  const sent = mCall(C.home.a, 'meeting_interest_send',
    `${uuid(C.appId)}, 'b', ${uuid(sendKey)}`);
  assert.equal(sent.mutual, false);
  mCall(C.away.b, 'meeting_interest_send',
    `${uuid(C.appId)}, 'a', ${uuid(randomUUID())}`);
  // Still authorized: replay returns the stored receipt,
  // no duplicate interest row.
  const replay = mCall(C.home.a, 'meeting_interest_send',
    `${uuid(C.appId)}, 'b', ${uuid(sendKey)}`);
  assert.equal(replay.interestId, sent.interestId);
  assert.equal(scalar(`select count(*) from
    reel_private.meeting_interest i
    join reel_private.meeting m on m.id = i.meeting_id
    where m.application_id = ${uuid(C.appId)}
      and i.sender_id = ${uuid(C.home.a.id)}`), '1');

  // Counterpart blocks: replay must not leak the DTO (the
  // stored mutual flag is counterpart state), and must fail
  // exactly like a new key.
  mCall(C.away.b, 'meeting_block_counterpart',
    `${uuid(C.appId)}, 'a', ${uuid(randomUUID())}`);
  assert.match(callError(C.home.a,
    `public.meeting_interest_send(${uuid(C.appId)}, 'b', ${uuid(sendKey)})`),
    /PT409:INTEREST_NOT_OPEN/);
  assert.match(callError(C.home.a,
    `public.meeting_interest_send(${uuid(C.appId)}, 'b', ${uuid(randomUUID())})`),
    /PT409:INTEREST_NOT_OPEN/);
  // Receipt preserved internally; unblock restores replay.
  assert.equal(receiptCount(C.home.a,
    'meeting_interest_send', sendKey), '1');
  mCall(C.away.b, 'safety_unblock',
    `${uuid(C.home.a.id)}, ${uuid(randomUUID())}`);
  assert.equal(mCall(C.home.a, 'meeting_interest_send',
    `${uuid(C.appId)}, 'b', ${uuid(sendKey)}`).interestId,
    sent.interestId);

  // Interest withdraw replay after block: same rule.
  const withdrawKey = randomUUID();
  mCall(C.home.a, 'meeting_interest_withdraw',
    `${uuid(C.appId)}, 'b', ${uuid(withdrawKey)}`);
  mCall(C.away.b, 'meeting_block_counterpart',
    `${uuid(C.appId)}, 'a', ${uuid(randomUUID())}`);
  assert.match(callError(C.home.a,
    `public.meeting_interest_withdraw(${uuid(C.appId)}, 'b', ${uuid(withdrawKey)})`),
    /PT409:INTEREST_NOT_OPEN/);
  assert.match(callError(C.home.a,
    `public.meeting_interest_withdraw(${uuid(C.appId)}, 'b', ${uuid(randomUUID())})`),
    /PT409:INTEREST_NOT_OPEN/);
  mCall(C.away.b, 'safety_unblock',
    `${uuid(C.home.a.id)}, ${uuid(randomUUID())}`);
  assert.equal(mCall(C.home.a, 'meeting_interest_withdraw',
    `${uuid(C.appId)}, 'b', ${uuid(withdrawKey)}`).status,
    'withdrawn');

  // After request replay after block.
  mCall(C.home.a, 'meeting_interest_send',
    `${uuid(C.appId)}, 'b', ${uuid(randomUUID())}`);
  const afterKey = randomUUID();
  const requested = mCall(C.home.a, 'meeting_after_request',
    `${uuid(C.appId)}, 'b', ${uuid(afterKey)}`);
  assert.equal(mCall(C.home.a, 'meeting_after_request',
    `${uuid(C.appId)}, 'b', ${uuid(afterKey)}`).afterRequestId,
    requested.afterRequestId);
  mCall(C.away.b, 'meeting_block_counterpart',
    `${uuid(C.appId)}, 'a', ${uuid(randomUUID())}`);
  assert.match(callError(C.home.a,
    `public.meeting_after_request(${uuid(C.appId)}, 'b', ${uuid(afterKey)})`),
    /PT409:AFTER_NOT_ELIGIBLE/);
  assert.match(callError(C.home.a,
    `public.meeting_after_request(${uuid(C.appId)}, 'b', ${uuid(randomUUID())})`),
    /PT409:AFTER_NOT_ELIGIBLE/);
  assert.equal(receiptCount(C.home.a,
    'meeting_after_request', afterKey), '1');
  mCall(C.away.b, 'safety_unblock',
    `${uuid(C.home.a.id)}, ${uuid(randomUUID())}`);
  assert.equal(mCall(C.home.a, 'meeting_after_request',
    `${uuid(C.appId)}, 'b', ${uuid(afterKey)}`).afterRequestId,
    requested.afterRequestId);
  assert.equal(scalar(`select count(*) from
    reel_private.after_request r
    join reel_private.meeting m on m.id = r.meeting_id
    where m.application_id = ${uuid(C.appId)}`), '1');

  // After accept replay after block must not return the
  // friendshipId again; unblock restores the receipt (the
  // ended Friendship itself stays ended history).
  const decideKey = randomUUID();
  const accepted = mCall(C.away.b, 'meeting_after_decide',
    `${uuid(C.appId)}, ${uuid(requested.afterRequestId)}, 'accept', ${uuid(decideKey)}`);
  assert.ok(accepted.friendshipId);
  assert.equal(mCall(C.away.b, 'meeting_after_decide',
    `${uuid(C.appId)}, ${uuid(requested.afterRequestId)}, 'accept', ${uuid(decideKey)}`)
    .friendshipId, accepted.friendshipId);
  mCall(C.home.a, 'friendship_block',
    `${uuid(accepted.friendshipId)}, ${uuid(randomUUID())}`);
  assert.match(callError(C.away.b,
    `public.meeting_after_decide(${uuid(C.appId)}, ${uuid(requested.afterRequestId)}, 'accept', ${uuid(decideKey)})`),
    /PT409:INVALID_STATE/);
  assert.equal(receiptCount(C.away.b,
    'meeting_after_decide', decideKey), '1');
  mCall(C.home.a, 'safety_unblock',
    `${uuid(C.away.b.id)}, ${uuid(randomUUID())}`);
  assert.equal(mCall(C.away.b, 'meeting_after_decide',
    `${uuid(C.appId)}, ${uuid(requested.afterRequestId)}, 'accept', ${uuid(decideKey)}`)
    .friendshipId, accepted.friendshipId);
  assert.equal(scalar(`select status from
    reel_private.friendship
    where id = ${uuid(accepted.friendshipId)}`), 'ended');

  // After withdraw replay after block (second pair).
  mCall(C.home.b, 'meeting_interest_send',
    `${uuid(C.appId)}, 'a', ${uuid(randomUUID())}`);
  mCall(C.away.a, 'meeting_interest_send',
    `${uuid(C.appId)}, 'b', ${uuid(randomUUID())}`);
  const req2 = mCall(C.home.b, 'meeting_after_request',
    `${uuid(C.appId)}, 'a', ${uuid(randomUUID())}`);
  const withdrawAfterKey = randomUUID();
  mCall(C.home.b, 'meeting_after_decide',
    `${uuid(C.appId)}, ${uuid(req2.afterRequestId)}, 'withdraw', ${uuid(withdrawAfterKey)}`);
  mCall(C.away.a, 'meeting_block_counterpart',
    `${uuid(C.appId)}, 'b', ${uuid(randomUUID())}`);
  assert.match(callError(C.home.b,
    `public.meeting_after_decide(${uuid(C.appId)}, ${uuid(req2.afterRequestId)}, 'withdraw', ${uuid(withdrawAfterKey)})`),
    /PT409:INVALID_STATE/);
});

check('.030 friendship chat/consent replay after block/end', () => {
  const D = confirmedMeeting();
  attended(D.appId, D.home.a, D.away.b);
  const fid = makeFriendship(D.appId, D.home.a, 'b', D.away.b, 'a');
  const chatKey = randomUUID();
  const sent = mCall(D.home.a, 'friendship_chat_send',
    `${uuid(fid)}, '반가웠어요', ${uuid(chatKey)}`);
  // Q27 C (.047): consent creation is refused even while the
  // Friendship is active and authorized, and stores no
  // receipt to replay. (Was: consent succeeded and its
  // receipt replayed the mutualConsent snapshot.)
  const consentKey = randomUUID();
  assert.match(callError(D.home.a,
    `public.friendship_contact_consent(${uuid(fid)}, ${uuid(consentKey)})`),
    /PT409:INVALID_STATE/);
  assert.equal(receiptCount(D.home.a,
    'friendship_contact_consent', consentKey), '0');
  // Still authorized replay: stored receipt, no duplicate
  // message.
  assert.equal(mCall(D.home.a, 'friendship_chat_send',
    `${uuid(fid)}, '반가웠어요', ${uuid(chatKey)}`)
    .message.messageId, sent.message.messageId);
  assert.equal(scalar(`select count(*) from
    reel_private.direct_chat_message
    where friendship_id = ${uuid(fid)}`), '1');

  // Block: neither DTO (message body / mutual consent state)
  // is returned again; errors match new keys.
  mCall(D.away.b, 'friendship_block',
    `${uuid(fid)}, ${uuid(randomUUID())}`);
  assert.match(callError(D.home.a,
    `public.friendship_chat_send(${uuid(fid)}, '반가웠어요', ${uuid(chatKey)})`),
    /PT409:CHAT_NOT_OPEN/);
  assert.match(callError(D.home.a,
    `public.friendship_chat_send(${uuid(fid)}, '반가웠어요', ${uuid(randomUUID())})`),
    /PT409:CHAT_NOT_OPEN/);
  assert.match(callError(D.home.a,
    `public.friendship_contact_consent(${uuid(fid)}, ${uuid(consentKey)})`),
    /PT409:INVALID_STATE/);
  assert.match(callError(D.home.a,
    `public.friendship_contact_consent(${uuid(fid)}, ${uuid(randomUUID())})`),
    /PT409:INVALID_STATE/);
  assert.equal(receiptCount(D.home.a,
    'friendship_chat_send', chatKey), '1');
  // Q27 C: no consent receipt was ever stored.
  assert.equal(receiptCount(D.home.a,
    'friendship_contact_consent', consentKey), '0');
  assert.equal(scalar(`select count(*) from
    reel_private.direct_chat_message
    where friendship_id = ${uuid(fid)}`), '1');

  // Unblock does not revive the ended Friendship, so replay
  // stays closed (termination), receipts still preserved.
  mCall(D.away.b, 'safety_unblock',
    `${uuid(D.home.a.id)}, ${uuid(randomUUID())}`);
  assert.match(callError(D.home.a,
    `public.friendship_chat_send(${uuid(fid)}, '반가웠어요', ${uuid(chatKey)})`),
    /PT409:CHAT_NOT_OPEN/);
  assert.match(callError(D.home.a,
    `public.friendship_contact_consent(${uuid(fid)}, ${uuid(consentKey)})`),
    /PT409:INVALID_STATE/);
  assert.equal(receiptCount(D.home.a,
    'friendship_chat_send', chatKey), '1');
});

check('.030 replay under account restriction', () => {
  const E = confirmedMeeting();
  attended(E.appId, E.home.a, E.away.b, E.home.b, E.away.a);
  const sendKey = randomUUID();
  mCall(E.home.a, 'meeting_interest_send',
    `${uuid(E.appId)}, 'b', ${uuid(sendKey)}`);
  const fid = makeFriendship(E.appId, E.home.b, 'a', E.away.a, 'b');
  const chatKey = randomUUID();
  mCall(E.home.b, 'friendship_chat_send',
    `${uuid(fid)}, '안녕하세요', ${uuid(chatKey)}`);
  const consentKey = randomUUID();
  // Q27 C (.047): refused while authorized; the restricted
  // asserts below prove the sender gate still runs first.
  assert.match(callError(E.home.b,
    `public.friendship_contact_consent(${uuid(fid)}, ${uuid(consentKey)})`),
    /PT409:INVALID_STATE/);
  const withdrawKey = randomUUID();
  mCall(E.home.a, 'meeting_interest_withdraw',
    `${uuid(E.appId)}, 'b', ${uuid(withdrawKey)}`);
  const endKey = randomUUID();
  mCall(E.home.b, 'friendship_end',
    `${uuid(fid)}, ${uuid(endKey)}`);

  restrict(E.home.a, 'restricted');
  restrict(E.home.b, 'restricted');
  // Affirmative mutations: replay fails like a new key.
  assert.match(callError(E.home.a,
    `public.meeting_interest_send(${uuid(E.appId)}, 'b', ${uuid(sendKey)})`),
    /PT403:ACCOUNT_RESTRICTED/);
  assert.match(callError(E.home.b,
    `public.friendship_chat_send(${uuid(fid)}, '안녕하세요', ${uuid(chatKey)})`),
    /PT403:ACCOUNT_RESTRICTED/);
  assert.match(callError(E.home.b,
    `public.friendship_contact_consent(${uuid(fid)}, ${uuid(consentKey)})`),
    /PT403:ACCOUNT_RESTRICTED/);
  assert.match(callError(E.home.b,
    `public.friendship_contact_consent(${uuid(fid)}, ${uuid(randomUUID())})`),
    /PT403:ACCOUNT_RESTRICTED/);
  // Safety exits stay available while restricted.
  assert.equal(mCall(E.home.a, 'meeting_interest_withdraw',
    `${uuid(E.appId)}, 'b', ${uuid(withdrawKey)}`).status,
    'withdrawn');
  assert.equal(mCall(E.home.b, 'friendship_end',
    `${uuid(fid)}, ${uuid(endKey)}`).status, 'ended');
  // Restriction lifted: chat/consent receipts are preserved
  // but the Friendship ended, so replay stays closed;
  // interest replay succeeds again.
  restrict(E.home.a, 'normal');
  restrict(E.home.b, 'normal');
  assert.equal(mCall(E.home.a, 'meeting_interest_send',
    `${uuid(E.appId)}, 'b', ${uuid(sendKey)}`).status, 'sent');
  assert.match(callError(E.home.b,
    `public.friendship_chat_send(${uuid(fid)}, '안녕하세요', ${uuid(chatKey)})`),
    /PT409:CHAT_NOT_OPEN/);
});

// Concurrency: block / unblock / termination / restriction
// racing a same-key replay. Either serialization is valid,
// but the replay may only succeed while authorization held,
// side effects never duplicate, and the settled state is
// enforced immediately after.
async function checkAsync(name, action) {
  await action();
  passed += 1;
  console.log('PASS relationship: ' + name);
}
await checkAsync('.030 replay races block/unblock/end/restrict',
  async () => {
  const F = confirmedMeeting();
  attended(F.appId, F.home.a, F.away.b, F.home.b, F.away.a);
  const sendKey = randomUUID();
  const sent = mCall(F.home.a, 'meeting_interest_send',
    `${uuid(F.appId)}, 'b', ${uuid(sendKey)}`);
  const [blockRace, replayRace] = await Promise.all([
    callAsync(F.away.b,
      `public.meeting_block_counterpart(${uuid(F.appId)}, 'a', ${uuid(randomUUID())})`),
    callAsync(F.home.a,
      `public.meeting_interest_send(${uuid(F.appId)}, 'b', ${uuid(sendKey)})`),
  ]);
  assert.equal(blockRace.ok, true, JSON.stringify(blockRace));
  if (replayRace.ok) {
    assert.equal(replayRace.data.interestId, sent.interestId);
  } else {
    assert.match(replayRace.message, /PT409:INTEREST_NOT_OPEN/);
  }
  assert.match(callError(F.home.a,
    `public.meeting_interest_send(${uuid(F.appId)}, 'b', ${uuid(sendKey)})`),
    /PT409:INTEREST_NOT_OPEN/);
  assert.equal(scalar(`select count(*) from
    reel_private.meeting_interest i
    join reel_private.meeting m on m.id = i.meeting_id
    where m.application_id = ${uuid(F.appId)}
      and i.sender_id = ${uuid(F.home.a.id)}`), '1');
  assert.equal(receiptCount(F.home.a,
    'meeting_interest_send', sendKey), '1');

  const [unblockRace, replayRace2] = await Promise.all([
    callAsync(F.away.b,
      `public.safety_unblock(${uuid(F.home.a.id)}, ${uuid(randomUUID())})`),
    callAsync(F.home.a,
      `public.meeting_interest_send(${uuid(F.appId)}, 'b', ${uuid(sendKey)})`),
  ]);
  assert.equal(unblockRace.ok, true, JSON.stringify(unblockRace));
  if (!replayRace2.ok) {
    assert.match(replayRace2.message, /PT409:INTEREST_NOT_OPEN/);
  }
  assert.equal(mCall(F.home.a, 'meeting_interest_send',
    `${uuid(F.appId)}, 'b', ${uuid(sendKey)}`).interestId,
    sent.interestId);

  // Termination racing chat replay.
  const fid = makeFriendship(F.appId, F.home.b, 'a', F.away.a, 'b');
  const chatKey = randomUUID();
  const chat = mCall(F.home.b, 'friendship_chat_send',
    `${uuid(fid)}, '즐거웠어요', ${uuid(chatKey)}`);
  const [endRace, chatRace] = await Promise.all([
    callAsync(F.away.a,
      `public.friendship_end(${uuid(fid)}, ${uuid(randomUUID())})`),
    callAsync(F.home.b,
      `public.friendship_chat_send(${uuid(fid)}, '즐거웠어요', ${uuid(chatKey)})`),
  ]);
  assert.equal(endRace.ok, true, JSON.stringify(endRace));
  if (chatRace.ok) {
    assert.equal(chatRace.data.message.messageId,
      chat.message.messageId);
  } else {
    assert.match(chatRace.message, /PT409:CHAT_NOT_OPEN/);
  }
  assert.match(callError(F.home.b,
    `public.friendship_chat_send(${uuid(fid)}, '즐거웠어요', ${uuid(chatKey)})`),
    /PT409:CHAT_NOT_OPEN/);
  assert.equal(scalar(`select count(*) from
    reel_private.direct_chat_message
    where friendship_id = ${uuid(fid)}`), '1');

  // Restriction racing interest replay.
  const [restrictRace, replayRace3] = await Promise.all([
    sqlAsync(`update reel_private.user_account
      set account_state = 'restricted'
      where id = ${uuid(F.home.a.id)}`),
    callAsync(F.home.a,
      `public.meeting_interest_send(${uuid(F.appId)}, 'b', ${uuid(sendKey)})`),
  ]);
  assert.equal(restrictRace.ok, true, JSON.stringify(restrictRace));
  if (!replayRace3.ok) {
    assert.match(replayRace3.message,
      /PT403:ACCOUNT_RESTRICTED/);
  }
  assert.match(callError(F.home.a,
    `public.meeting_interest_send(${uuid(F.appId)}, 'b', ${uuid(sendKey)})`),
    /PT403:ACCOUNT_RESTRICTED/);
  restrict(F.home.a, 'normal');
  assert.equal(mCall(F.home.a, 'meeting_interest_send',
    `${uuid(F.appId)}, 'b', ${uuid(sendKey)}`).interestId,
    sent.interestId);
});


// --- P7 W1 (.047): Q29/Q30 interest-withdraw / after accept ---
const afterStatus = requestId => scalar(
  `select status from reel_private.after_request
   where id = ${uuid(requestId)}`);
const friendshipState = fid => scalar(
  `select status || '|' || coalesce(ended_reason, '-')
   from reel_private.friendship where id = ${uuid(fid)}`);
const pairFriendshipCount = (x, y) => scalar(
  `select count(*) from reel_private.friendship
   where account_low = least(${uuid(x.id)}, ${uuid(y.id)})
     and account_high = greatest(${uuid(x.id)}, ${uuid(y.id)})`);
function mutualPair(appId, sender, senderSlot, recipient, recipientSlot) {
  mCall(sender, 'meeting_interest_send',
    `${uuid(appId)}, '${senderSlot}', ${uuid(randomUUID())}`);
  const back = mCall(recipient, 'meeting_interest_send',
    `${uuid(appId)}, '${recipientSlot}', ${uuid(randomUUID())}`);
  assert.equal(back.mutual, true);
}

check('Q29 withdraw terminates pending after, either direction', () => {
  const G = confirmedMeeting();
  attended(G.appId, G.home.a, G.away.b, G.home.b, G.away.a);
  // Requester withdraws interest: pending after ends withdrawn,
  // accept is refused and no Friendship is created.
  mutualPair(G.appId, G.home.a, 'b', G.away.b, 'a');
  const req1 = mCall(G.home.a, 'meeting_after_request',
    `${uuid(G.appId)}, 'b', ${uuid(randomUUID())}`);
  const withdrawn = mCall(G.home.a, 'meeting_interest_withdraw',
    `${uuid(G.appId)}, 'b', ${uuid(randomUUID())}`);
  assert.equal(withdrawn.status, 'withdrawn');
  assert.equal(withdrawn.mutual, false);
  assert.equal(afterStatus(req1.afterRequestId), 'withdrawn');
  assert.match(callError(G.away.b,
    `public.meeting_after_decide(${uuid(G.appId)}, ${uuid(req1.afterRequestId)}, 'accept', ${uuid(randomUUID())})`),
    /PT409:INVALID_STATE/);
  assert.equal(pairFriendshipCount(G.home.a, G.away.b), '0');
  // Interest may be re-sent inside the window and mutuality is
  // restored, but the same Meeting never allows a second after
  // request for the pair (Q30, unchanged).
  const resent = mCall(G.home.a, 'meeting_interest_send',
    `${uuid(G.appId)}, 'b', ${uuid(randomUUID())}`);
  assert.equal(resent.mutual, true);
  assert.match(callError(G.home.a,
    `public.meeting_after_request(${uuid(G.appId)}, 'b', ${uuid(randomUUID())})`),
    /PT409:AFTER_NOT_ELIGIBLE/);
  assert.match(callError(G.away.b,
    `public.meeting_after_request(${uuid(G.appId)}, 'a', ${uuid(randomUUID())})`),
    /PT409:AFTER_NOT_ELIGIBLE/);
  // Recipient withdraws interest: same termination.
  mutualPair(G.appId, G.home.b, 'a', G.away.a, 'b');
  const req2 = mCall(G.home.b, 'meeting_after_request',
    `${uuid(G.appId)}, 'a', ${uuid(randomUUID())}`);
  mCall(G.away.a, 'meeting_interest_withdraw',
    `${uuid(G.appId)}, 'b', ${uuid(randomUUID())}`);
  assert.equal(afterStatus(req2.afterRequestId), 'withdrawn');
  assert.match(callError(G.away.a,
    `public.meeting_after_decide(${uuid(G.appId)}, ${uuid(req2.afterRequestId)}, 'accept', ${uuid(randomUUID())})`),
    /PT409:INVALID_STATE/);
  assert.equal(pairFriendshipCount(G.home.b, G.away.a), '0');
});

check('Q30 accepted friendship survives withdraw; invalidated interest stays dead', () => {
  const H = confirmedMeeting();
  attended(H.appId, H.home.a, H.away.b, H.home.b, H.away.a);
  const fid = makeFriendship(H.appId, H.home.a, 'b', H.away.b, 'a');
  // Interest withdrawal after acceptance never ends the
  // Friendship (Q30); chat stays open.
  mCall(H.home.a, 'meeting_interest_withdraw',
    `${uuid(H.appId)}, 'b', ${uuid(randomUUID())}`);
  mCall(H.away.b, 'meeting_interest_withdraw',
    `${uuid(H.appId)}, 'a', ${uuid(randomUUID())}`);
  assert.equal(friendshipState(fid), 'active|-');
  assert.ok(mCall(H.home.a, 'friendship_chat_send',
    `${uuid(fid)}, '여전히 친구예요', ${uuid(randomUUID())}`)
    .message.messageId);
  // Invalidated (absence-confirmed) interest cannot be revived
  // by re-sending (Q29). Fixture: direct status write, as the
  // adjudication path that sets it is meeting-db's contract.
  mCall(H.home.b, 'meeting_interest_send',
    `${uuid(H.appId)}, 'a', ${uuid(randomUUID())}`);
  sql(`update reel_private.meeting_interest i
       set status = 'invalidated'
       from reel_private.meeting m
       where m.id = i.meeting_id
         and m.application_id = ${uuid(H.appId)}
         and i.sender_id = ${uuid(H.home.b.id)}
         and i.recipient_id = ${uuid(H.away.a.id)}`);
  assert.match(callError(H.home.b,
    `public.meeting_interest_send(${uuid(H.appId)}, 'a', ${uuid(randomUUID())})`),
    /PT409:INTEREST_NOT_OPEN/);
  const back = mCall(H.away.a, 'meeting_interest_send',
    `${uuid(H.appId)}, 'b', ${uuid(randomUUID())}`);
  assert.equal(back.mutual, false);
  assert.match(callError(H.away.a,
    `public.meeting_after_request(${uuid(H.appId)}, 'b', ${uuid(randomUUID())})`),
    /PT409:AFTER_NOT_ELIGIBLE/);
});

check('Q30 accept revalidates meeting cancellation; decline stays open', () => {
  const I = confirmedMeeting();
  attended(I.appId, I.home.a, I.away.b);
  mutualPair(I.appId, I.home.a, 'b', I.away.b, 'a');
  const req = mCall(I.home.a, 'meeting_after_request',
    `${uuid(I.appId)}, 'b', ${uuid(randomUUID())}`);
  payCancel(I.home.a, I.appId);
  assert.equal(internalStatus(I.appId), 'cancelled');
  assert.match(callError(I.away.b,
    `public.meeting_after_decide(${uuid(I.appId)}, ${uuid(req.afterRequestId)}, 'accept', ${uuid(randomUUID())})`),
    /PT409:INVALID_STATE/);
  assert.equal(pairFriendshipCount(I.home.a, I.away.b), '0');
  const declined = mCall(I.away.b, 'meeting_after_decide',
    `${uuid(I.appId)}, ${uuid(req.afterRequestId)}, 'decline', ${uuid(randomUUID())}`);
  assert.equal(declined.status, 'declined');
});

await checkAsync('Q29/Q30 withdraw vs accept race: one outcome only',
  async () => {
  const J = confirmedMeeting();
  attended(J.appId, J.home.a, J.away.b);
  mutualPair(J.appId, J.home.a, 'b', J.away.b, 'a');
  const req = mCall(J.home.a, 'meeting_after_request',
    `${uuid(J.appId)}, 'b', ${uuid(randomUUID())}`);
  const [withdraw, accept] = await Promise.all([
    callAsync(J.home.a,
      `public.meeting_interest_withdraw(${uuid(J.appId)}, 'b', ${uuid(randomUUID())})`),
    callAsync(J.away.b,
      `public.meeting_after_decide(${uuid(J.appId)}, ${uuid(req.afterRequestId)}, 'accept', ${uuid(randomUUID())})`),
  ]);
  assert.equal(withdraw.ok, true, JSON.stringify(withdraw));
  if (accept.ok) {
    // Accept serialized first: Friendship stands and the later
    // withdraw cannot end it.
    assert.equal(accept.data.status, 'accepted');
    assert.equal(afterStatus(req.afterRequestId), 'accepted');
    assert.equal(friendshipState(accept.data.friendshipId),
      'active|-');
  } else {
    // Withdraw serialized first: pending after terminated, so
    // accept is refused and no Friendship exists.
    assert.match(accept.message, /PT409:INVALID_STATE/);
    assert.equal(afterStatus(req.afterRequestId), 'withdrawn');
    assert.equal(pairFriendshipCount(J.home.a, J.away.b), '0');
  }
});

// --- P7 W1 (.047): Q31/Q40 90-day inactivity expiry ---
const expireDue = limit => JSON.parse(scalar(
  `begin; set local role service_role;
   select public.friendship_expire_due(${limit}); commit`)
).data.expired;
const friendshipExpiryArea = () => JSON.parse(scalar(
  `begin; set local role service_role;
   select public.lifecycle_worker_backlog(); commit`)
).data.areas.friendshipExpiry;

check('Q31 expiry: period/message basis, send gate, backlog delta', () => {
  expireDue(500); // drain anything earlier suites left due
  const K = confirmedMeeting();
  attended(K.appId, K.home.a, K.away.b, K.home.b, K.away.a);
  const fid1 = makeFriendship(K.appId, K.home.a, 'b', K.away.b, 'a');
  const fid2 = makeFriendship(K.appId, K.home.b, 'a', K.away.a, 'b');
  mCall(K.home.b, 'friendship_chat_send',
    `${uuid(fid2)}, '기준 메시지', ${uuid(randomUUID())}`);
  // Legacy consent row: expiry must delete it like end/block.
  sql(`insert into reel_private.contact_exchange_consent(
         friendship_id, account_id)
       values (${uuid(fid1)}, ${uuid(K.home.a.id)})`);
  // fid1: no message, period started 90d-1h ago (deadline +1h).
  // fid2: period 100d ago but last message 10d ago (deadline
  // +80d) -- the message, not the period start, is the basis.
  sql(`update reel_private.friendship
       set current_period_started_at =
         clock_timestamp() - interval '90 days' + interval '1 hour'
       where id = ${uuid(fid1)}`);
  sql(`update reel_private.friendship
       set current_period_started_at =
         clock_timestamp() - interval '100 days'
       where id = ${uuid(fid2)}`);
  sql(`update reel_private.direct_chat_message
       set created_at = clock_timestamp() - interval '10 days'
       where friendship_id = ${uuid(fid2)}`);
  const areaBefore = friendshipExpiryArea();
  assert.equal(areaBefore.available, true);
  assert.equal(expireDue(500), 0);
  assert.equal(friendshipState(fid1), 'active|-');
  assert.equal(friendshipState(fid2), 'active|-');
  // fid1 crosses the deadline; the Worker has not run yet.
  sql(`update reel_private.friendship
       set current_period_started_at =
         clock_timestamp() - interval '90 days' - interval '1 hour'
       where id = ${uuid(fid1)}`);
  const areaDue = friendshipExpiryArea();
  assert.equal(areaDue.overdue, areaBefore.overdue + 1);
  assert.equal(areaDue.waiting, areaBefore.waiting - 1);
  assert.ok(areaDue.oldestOverdueAgeSeconds >= 0);
  // Chat send refuses past the deadline even before expiry.
  assert.match(callError(K.home.a,
    `public.friendship_chat_send(${uuid(fid1)}, '늦었나요?', ${uuid(randomUUID())})`),
    /PT409:CHAT_NOT_OPEN/);
  assert.equal(friendshipState(fid1), 'active|-');
  assert.equal(expireDue(500), 1);
  assert.equal(friendshipState(fid1), 'ended|inactivity');
  assert.equal(bool(`select ended_by is null and ended_at is not null
    from reel_private.friendship where id = ${uuid(fid1)}`), true);
  assert.equal(scalar(`select count(*) from
    reel_private.contact_exchange_consent
    where friendship_id = ${uuid(fid1)}`), '0');
  assert.match(callError(K.home.a,
    `public.friendship_chat_send(${uuid(fid1)}, '아직 계세요?', ${uuid(randomUUID())})`),
    /PT409:CHAT_NOT_OPEN/);
  const detail = mCall(K.home.a, 'friendship_detail',
    uuid(fid1)).friendship;
  assert.equal(detail.status, 'ended');
  assert.deepEqual(detail.contactExchange,
    {myConsent: false, mutualConsent: false});
  // Idempotent: a second tick expires nothing new.
  assert.equal(expireDue(500), 0);
  const areaAfter = friendshipExpiryArea();
  assert.equal(areaAfter.overdue, areaBefore.overdue);
  // fid2 expires only once its last in-period message is also
  // 90 days old.
  sql(`update reel_private.direct_chat_message
       set created_at = clock_timestamp() - interval '91 days'
       where friendship_id = ${uuid(fid2)}`);
  assert.equal(expireDue(500), 1);
  assert.equal(friendshipState(fid2), 'ended|inactivity');
  assert.deepEqual(mCall(K.home.b, 'friendship_chat_list', `${uuid(fid2)}, 10`).messages, []);
  assert.equal(bool(`select period_ended_at is not null from reel_private.direct_chat_message
    where friendship_id=${uuid(fid2)}`), true);
  sql(`begin;
    update reel_private.direct_chat_message set period_ended_at=statement_timestamp()-interval '90 days'
      where friendship_id=${uuid(fid2)};
    insert into reel_private.contact_exchange_consent(friendship_id,account_id)
      values (${uuid(fid2)},${uuid(K.home.b.id)});
    update reel_private.retention_policy set purge_enabled=true;
    select public.worker_retention(500,false);
    update reel_private.retention_policy set purge_enabled=false;
    commit`);
  assert.equal(scalar(`select count(*) from reel_private.direct_chat_message where friendship_id=${uuid(fid2)}`), '0');
  assert.equal(scalar(`select count(*) from reel_private.contact_exchange_consent where friendship_id=${uuid(fid2)}`), '0');
});

check('Q31 reconnection resets period; past-period messages isolated', () => {
  const home = makePairPlan();
  const away = makePairPlan();
  const first = applyAndConsent(
    home, away, home.plan.planId, away.plan.planId);
  payAll(home, away, first.app.applicationId);
  attended(first.app.applicationId, home.a, away.b);
  const fid = makeFriendship(
    first.app.applicationId, home.a, 'b', away.b, 'a');
  mCall(home.a, 'friendship_chat_send',
    `${uuid(fid)}, '과거 기간 메시지', ${uuid(randomUUID())}`);
  mCall(away.b, 'friendship_end',
    `${uuid(fid)}, ${uuid(randomUUID())}`);
  assert.equal(friendshipState(fid), 'ended|manual');
  // Age the ended period far past 90 days; none of it may leak
  // into the reconnected period.
  sql(`update reel_private.friendship
       set current_period_started_at =
         clock_timestamp() - interval '200 days'
       where id = ${uuid(fid)}`);
  sql(`update reel_private.direct_chat_message
       set created_at = clock_timestamp() - interval '199 days'
       where friendship_id = ${uuid(fid)}`);
  const homePlan2 = publishPlan(home.teamId, home.a, home.b, {
    starts: iso(6 * day), ends: iso(6 * day + 3 * hour),
  });
  const awayPlan2 = publishPlan(away.teamId, away.a, away.b, {
    starts: iso(6 * day), ends: iso(6 * day + 3 * hour),
  });
  const second = applyAndConsent(
    home, away, homePlan2.planId, awayPlan2.planId);
  const last = payAll(home, away, second.app.applicationId);
  assert.equal(last.result.resultCode, 'confirmed');
  attended(second.app.applicationId, home.a, away.b);
  const reconnected = makeFriendship(
    second.app.applicationId, home.a, 'b', away.b, 'a');
  assert.equal(reconnected, fid);
  assert.equal(friendshipState(fid), 'active|-');
  assert.equal(bool(`select current_period_started_at >
      clock_timestamp() - interval '1 day'
    from reel_private.friendship where id = ${uuid(fid)}`), true);
  assert.equal(expireDue(500), 0);
  assert.ok(mCall(home.a, 'friendship_chat_send',
    `${uuid(fid)}, '다시 만나서 반가워요', ${uuid(randomUUID())}`)
    .message.messageId);
});

await checkAsync('Q31 expire_due ACL, limit, concurrent exactly-once',
  async () => {
  assert.equal(bool(`select has_function_privilege('service_role',
      'public.friendship_expire_due(integer)', 'execute')
    and not has_function_privilege('authenticated',
      'public.friendship_expire_due(integer)', 'execute')
    and not has_function_privilege('anon',
      'public.friendship_expire_due(integer)', 'execute')`), true);
  assert.match(callError(outsider,
    'public.friendship_expire_due(10)'), /42501/);
  assert.throws(() => expireDue(0), /SQLSTATE=PT422/);
  assert.throws(() => expireDue(501), /SQLSTATE=PT422/);
  expireDue(500); // drain before seeding exact counts
  const L = confirmedMeeting();
  attended(L.appId, L.home.a, L.away.b, L.home.b, L.away.a);
  const fid1 = makeFriendship(L.appId, L.home.a, 'b', L.away.b, 'a');
  const fid2 = makeFriendship(L.appId, L.home.b, 'a', L.away.a, 'b');
  sql(`update reel_private.friendship
       set current_period_started_at =
         clock_timestamp() - interval '91 days'
       where id in (${uuid(fid1)}, ${uuid(fid2)})`);
  const runExpire = () => sqlAsync(
    `begin; set local role service_role;
     select public.friendship_expire_due(500); commit`);
  const [r1, r2] = await Promise.all([runExpire(), runExpire()]);
  assert.ok(r1.ok && r2.ok, JSON.stringify([r1, r2]));
  const expiredOf = r => JSON.parse(
    r.out.split('\n').filter(line => line.startsWith('{')).pop()
  ).data.expired;
  assert.equal(expiredOf(r1) + expiredOf(r2), 2);
  assert.equal(friendshipState(fid1), 'ended|inactivity');
  assert.equal(friendshipState(fid2), 'ended|inactivity');
  assert.equal(expireDue(500), 0);
});

// --- P7 W1 Red Team P1 regressions (.047 fixes) ---

check('Q30 accept revalidates requester restriction/revocation; decline stays open', () => {
  const M = confirmedMeeting();
  attended(M.appId, M.home.a, M.away.b, M.home.b, M.away.a);
  // Requester restricted after requesting: accept is refused
  // with the generic INVALID_STATE (the account state is not
  // disclosed), the request stays pending, no Friendship is
  // created, and decline remains available.
  mutualPair(M.appId, M.home.a, 'b', M.away.b, 'a');
  const req1 = mCall(M.home.a, 'meeting_after_request',
    `${uuid(M.appId)}, 'b', ${uuid(randomUUID())}`);
  restrict(M.home.a, 'restricted');
  assert.equal(callError(M.away.b,
    `public.meeting_after_decide(${uuid(M.appId)}, ${uuid(req1.afterRequestId)}, 'accept', ${uuid(randomUUID())})`),
    'PT409:INVALID_STATE');
  assert.equal(afterStatus(req1.afterRequestId), 'requested');
  assert.equal(pairFriendshipCount(M.home.a, M.away.b), '0');
  const declined1 = mCall(M.away.b, 'meeting_after_decide',
    `${uuid(M.appId)}, ${uuid(req1.afterRequestId)}, 'decline', ${uuid(randomUUID())}`);
  assert.equal(declined1.status, 'declined');
  assert.equal(pairFriendshipCount(M.home.a, M.away.b), '0');
  // Same for an access-revoked (but otherwise normal)
  // requester.
  mutualPair(M.appId, M.home.b, 'a', M.away.a, 'b');
  const req2 = mCall(M.home.b, 'meeting_after_request',
    `${uuid(M.appId)}, 'a', ${uuid(randomUUID())}`);
  sql(`update reel_private.account_guard
       set access_revoked = true
       where principal_id = ${uuid(M.home.b.id)}`);
  assert.equal(callError(M.away.a,
    `public.meeting_after_decide(${uuid(M.appId)}, ${uuid(req2.afterRequestId)}, 'accept', ${uuid(randomUUID())})`),
    'PT409:INVALID_STATE');
  assert.equal(afterStatus(req2.afterRequestId), 'requested');
  assert.equal(pairFriendshipCount(M.home.b, M.away.a), '0');
  const declined2 = mCall(M.away.a, 'meeting_after_decide',
    `${uuid(M.appId)}, ${uuid(req2.afterRequestId)}, 'decline', ${uuid(randomUUID())}`);
  assert.equal(declined2.status, 'declined');
  assert.equal(pairFriendshipCount(M.home.b, M.away.a), '0');
});

check('Q31 expire_due limit is not starved by recently-messaged rows', () => {
  expireDue(500); // drain anything earlier checks left due
  // Six active Friendships, all with a period started over
  // 90 days ago and one message each. Five messaged recently
  // (deadline still ahead); one is actually due. The due row
  // is whichever sorts LAST in the candidate order
  // (account_low, account_high, id), so every blocker sits
  // ahead of it: a candidate query that applies LIMIT before
  // the deadline filter would spend limit=1 on a blocker and
  // expire nothing.
  const seeded = [];
  for (let i = 0; i < 3; i += 1) {
    const N = confirmedMeeting();
    attended(N.appId, N.home.a, N.away.b, N.home.b, N.away.a);
    seeded.push({
      fid: makeFriendship(N.appId, N.home.a, 'b', N.away.b, 'a'),
      sender: N.home.a,
    });
    seeded.push({
      fid: makeFriendship(N.appId, N.home.b, 'a', N.away.a, 'b'),
      sender: N.home.b,
    });
  }
  for (const {fid, sender} of seeded) {
    mCall(sender, 'friendship_chat_send',
      `${uuid(fid)}, '기준 메시지', ${uuid(randomUUID())}`);
  }
  const ordered = scalar(
    `select id from reel_private.friendship
     where id in (${seeded.map(s => uuid(s.fid)).join(', ')})
     order by account_low, account_high, id`).split('\n');
  assert.equal(ordered.length, 6);
  const dueId = ordered[ordered.length - 1];
  const blockerIds = ordered.slice(0, -1);
  sql(`update reel_private.friendship
       set current_period_started_at =
         clock_timestamp() - interval '100 days'
       where id in (${ordered.map(id => uuid(id)).join(', ')})`);
  sql(`update reel_private.direct_chat_message
       set created_at = clock_timestamp() - interval '10 days'
       where friendship_id in
         (${blockerIds.map(id => uuid(id)).join(', ')})`);
  sql(`update reel_private.direct_chat_message
       set created_at = clock_timestamp() - interval '91 days'
       where friendship_id = ${uuid(dueId)}`);
  // Fixture validity: exactly the last-sorting row is due.
  assert.equal(bool(
    `select reel_private.friendship_inactivity_deadline(f)
            <= clock_timestamp()
     from reel_private.friendship f where f.id = ${uuid(dueId)}`),
    true);
  assert.equal(scalar(
    `select count(*) from reel_private.friendship f
     where f.id in (${blockerIds.map(id => uuid(id)).join(', ')})
       and reel_private.friendship_inactivity_deadline(f)
           > clock_timestamp()`), '5');
  assert.equal(expireDue(1), 1);
  assert.equal(friendshipState(dueId), 'ended|inactivity');
  for (const blockerId of blockerIds) {
    assert.equal(friendshipState(blockerId), 'active|-');
  }
  // Blockers are never consumed by later ticks either.
  assert.equal(expireDue(1), 0);
  for (const blockerId of blockerIds) {
    assert.equal(friendshipState(blockerId), 'active|-');
  }
});

check('Q31 re-accept while active resets the current period', () => {
  const home = makePairPlan();
  const away = makePairPlan();
  const first = applyAndConsent(
    home, away, home.plan.planId, away.plan.planId);
  payAll(home, away, first.app.applicationId);
  attended(first.app.applicationId, home.a, away.b);
  const fid = makeFriendship(
    first.app.applicationId, home.a, 'b', away.b, 'a');
  // The Friendship stays active; only its period ages (80 of
  // 90 days, no message), so a re-accept that kept the old
  // period start would leave it 10 days from expiry.
  sql(`update reel_private.friendship
       set current_period_started_at =
         clock_timestamp() - interval '80 days'
       where id = ${uuid(fid)}`);
  assert.equal(friendshipState(fid), 'active|-');
  const homePlan2 = publishPlan(home.teamId, home.a, home.b, {
    starts: iso(6 * day), ends: iso(6 * day + 3 * hour),
  });
  const awayPlan2 = publishPlan(away.teamId, away.a, away.b, {
    starts: iso(6 * day), ends: iso(6 * day + 3 * hour),
  });
  const second = applyAndConsent(
    home, away, homePlan2.planId, awayPlan2.planId);
  const last = payAll(home, away, second.app.applicationId);
  assert.equal(last.result.resultCode, 'confirmed');
  attended(second.app.applicationId, home.a, away.b);
  const reaccepted = makeFriendship(
    second.app.applicationId, home.a, 'b', away.b, 'a');
  assert.equal(reaccepted, fid);
  assert.equal(friendshipState(fid), 'active|-');
  assert.equal(bool(`select current_period_started_at >
      clock_timestamp() - interval '1 day'
    from reel_private.friendship where id = ${uuid(fid)}`), true);
});

console.log(`relationship-db PASS (${passed} checks)`);
