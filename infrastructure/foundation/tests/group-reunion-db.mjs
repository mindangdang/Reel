// Sprint 3 S3-C Group retention & reunion DB tests (.028):
// OD-B6 retention vote (all-consent retain, decline dissolve,
// deadline expiry, held-meeting eligibility), non-member
// denial, block cascade, reunion proposal/consent/waiver (no
// fake payment rows), deposit-required obligations +
// all-paid confirmation via group_worker_run, EXCLUDE
// conflict wait, payment-deadline failure, round-2 retention
// after a reunion meeting. Synthetic accounts only; direct
// SQL fixtures move clocks like the other *-db suites.
// Runs after meeting-db in local.sh.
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
  console.log('PASS group-reunion: ' + name);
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

// --- Retention --------------------------------------------------------
const outsider = makeAccount({gender: 'male'});
check('retention all-consent retains; outsider hidden', () => {
  const {M, group} = retainedGroup();
  assert.equal(group.members.length, 4);
  assert.deepEqual(group.members.map(m => m.ref).sort(),
    ['me', 'opponent_a', 'opponent_b', 'teammate']);
  assert.equal(group.myVote, 'retain');
  assert.ok(!('dissolvedReason' in group));
  assert.match(callError(outsider,
    `public.group_get(${uuid(group.groupId)})`),
    /PT404:RESOURCE_NOT_FOUND/);
  const listed = call(M.away.b, `public.group_list()`).data;
  assert.ok(listed.groups.some(g => g.groupId === group.groupId));
  assert.equal(scalar(`select count(*) from reel_private.outbox
    where event_type = 'group.retention_opened'
      and aggregate_id = ${uuid(group.groupId)}`), '4');
  assert.equal(scalar(`select count(*) from reel_private.outbox
    where event_type = 'group.retained'
      and aggregate_id = ${uuid(group.groupId)}`), '4');
});
check('decline dissolves immediately; records preserved', () => {
  const M = endedMeeting();
  let group = groupFor(M.home.a, M.appId);
  group = vote(M.home.a, group, 'retain');
  group = vote(M.away.a, group, 'decline');
  assert.equal(group.status, 'dissolved');
  // Result only: no reason/decliner projection.
  assert.ok(!JSON.stringify(groupGet(M.home.b, group.groupId))
    .includes('decline'));
  assert.equal(scalar(`select count(*) from reel_private.meeting
    where application_id = ${uuid(M.appId)}`), '1');
  assert.equal(scalar(
    `select count(*) from reel_private.payment_obligation
     where application_id = ${uuid(M.appId)}`), '4');
  assert.match(callError(M.home.b,
    `public.group_retention_vote(${uuid(group.groupId)},
      ${uuid(group.retentionMeetingId)}, 'retain',
      ${uuid(randomUUID())})`),
    /PT409:GROUP_RETENTION_CLOSED/);
});
check('deadline expiry dissolves on non-response', () => {
  const M = endedMeeting();
  shiftMeeting(M.appId, -28 * hour, -25 * hour);
  const group = groupFor(M.home.a, M.appId);
  assert.equal(group.status, 'dissolved');
  assert.equal(scalar(
    `select dissolved_reason from reel_private.meeting_group
     where id = ${uuid(group.groupId)}`), 'retention_expired');
});
check('not-held meeting never retains (eligibility)', () => {
  const M = endedMeeting({attended: false});
  let group = groupFor(M.home.a, M.appId);
  for (const account of members(M)) {
    group = vote(account, group, 'retain');
  }
  // All retain but no attendance evidence: waits, not retained.
  assert.equal(group.status, 'retention_voting');
  sql(`update reel_private.meeting_group
       set retention_deadline = clock_timestamp()
             - interval '1 minute'
       where id = ${uuid(group.groupId)}`);
  group = groupGet(M.home.a, group.groupId);
  assert.equal(group.status, 'dissolved');
  assert.equal(scalar(
    `select dissolved_reason from reel_private.meeting_group
     where id = ${uuid(group.groupId)}`), 'meeting_not_held');
});
check('vote is final; restricted account cannot vote', () => {
  const M = endedMeeting();
  const group = groupFor(M.home.a, M.appId);
  vote(M.home.a, group, 'retain');
  assert.match(callError(M.home.a,
    `public.group_retention_vote(${uuid(group.groupId)},
      ${uuid(group.retentionMeetingId)}, 'decline',
      ${uuid(randomUUID())})`),
    /PT409:INVALID_STATE/);
  sql(`update reel_private.user_account
       set account_state = 'restricted'
       where id = ${uuid(M.home.b.id)}`);
  assert.match(callError(M.home.b,
    `public.group_retention_vote(${uuid(group.groupId)},
      ${uuid(group.retentionMeetingId)}, 'retain',
      ${uuid(randomUUID())})`),
    /PT403:ACCOUNT_RESTRICTED/);
  sql(`update reel_private.user_account
       set account_state = 'normal'
       where id = ${uuid(M.home.b.id)}`);
});

// --- Reunion ----------------------------------------------------------
check('waiver reunion confirms; no fake payment rows', () => {
  const {M, group} = retainedGroup();
  const proposal = propose(M.home.a, group.groupId);
  assert.equal(proposal.status, 'proposed');
  assert.equal(proposal.consentedCount, 1);
  assert.equal(proposal.waiverConsentedCount, 1);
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
  assert.equal(scalar(
    `select count(*) from reel_private.participant_reservation
     where reunion_proposal_id = ${uuid(proposal.proposalId)}
       and status = 'confirmed'`), '4');
  assert.equal(scalar(`select count(*) from reel_private.outbox
    where event_type = 'reunion.proposed'
      and aggregate_id = ${uuid(proposal.proposalId)}`), '4');
  assert.equal(scalar(`select count(*) from reel_private.outbox
    where event_type = 'reunion.confirmed'
      and aggregate_id = ${uuid(proposal.proposalId)}`), '4');
  assert.match(callError(outsider,
    `public.reunion_get(${uuid(proposal.proposalId)})`),
    /PT404:RESOURCE_NOT_FOUND/);
});
check('meeting consent without waiver consent ends proposal', () => {
  const {M, group} = retainedGroup();
  const proposal = propose(M.home.a, group.groupId);
  assert.match(callError(M.home.b,
    `public.reunion_consent_decide(${uuid(proposal.proposalId)},
      'consent', true, '${'0'.repeat(64)}',
      ${uuid(randomUUID())})`),
    /PT409:TERMS_CHANGED/);
  const done = consent(M.home.b, proposal, {waiver: false});
  assert.equal(done.status, 'declined');
});
check('deposit reunion: due obligations, all-paid confirms', () => {
  const {M, group} = retainedGroup();
  const proposal = propose(M.home.a, group.groupId,
    {waiver: false});
  const done = consentAllReunion(M, proposal, {waiver: false});
  assert.equal(done.status, 'payment_pending');
  assert.equal(done.myObligation.status, 'due');
  assert.equal(done.myObligation.amountKrw, 10000);
  assert.equal(scalar(
    `select count(*) from reel_private.payment_obligation
     where reunion_proposal_id = ${uuid(proposal.proposalId)}
       and status = 'due'`), '4');
  // Payment intent/status RPCs are application-keyed (Codex
  // boundary); fixture marks obligations paid directly, then
  // the group worker must confirm the reunion meeting.
  sql(`update reel_private.payment_obligation
       set status = 'paid', paid_at = clock_timestamp()
       where reunion_proposal_id = ${uuid(proposal.proposalId)}`);
  groupWorker();
  const after = call(M.home.a,
    `public.reunion_get(${uuid(proposal.proposalId)})`).data;
  assert.equal(after.status, 'confirmed');
  assert.ok(after.meetingId);
});
const reunionIntent = (actor, id, key = randomUUID()) =>
  mCall(actor, 'reunion_payment_intent_create', `${uuid(id)}, ${uuid(key)}`);
const reunionStatus = (actor, id) => mCall(actor, 'reunion_payment_status', uuid(id));
const reunionCancel = (actor, id, key = randomUUID()) =>
  mCall(actor, 'reunion_payment_cancel', `${uuid(id)}, ${uuid(key)}`);
const reunionRefunds = id => scalar(`select count(*) from reel_private.payment_refund r
  join reel_private.payment_obligation o on o.id = r.obligation_id
  where o.reunion_proposal_id = ${uuid(id)}`);
const charge = (intent, overrides = {}) => ingest('payment.approved', {
  intentId: intent.intentId, providerPaymentRef: 'fake-pay-' + randomUUID(),
  amountKrw: 10000, currency: 'KRW', approvedAt: new Date().toISOString(), ...overrides,
});
function paidReunion() {
  const {M, group} = retainedGroup();
  const proposal = propose(M.home.a, group.groupId, {waiver: false});
  consentAllReunion(M, proposal, {waiver: false});
  for (const account of members(M)) charge(reunionIntent(account, proposal.proposalId));
  return {M, group, id: proposal.proposalId};
}

check('lost payment response after departure requires the original authorized receipt', () => {
  const {M, group} = retainedGroup();
  const proposal = propose(M.home.a, group.groupId, {waiver: false});
  const id = proposal.proposalId;
  consentAllReunion(M, proposal, {waiver: false});
  const key = randomUUID();
  const original = reunionIntent(M.home.a, id, key);
  charge(original);
  for (const actor of members(M).filter(a => a !== M.home.a)) charge(reunionIntent(actor, id));
  assert.equal(reunionStatus(M.home.a, id).status, 'confirmed');
  assert.equal(mCall(M.home.a, 'group_leave', `${uuid(group.groupId)}, ${uuid(randomUUID())}`).status, 'dissolved');
  assert.match(callError(M.home.a, `public.reunion_consent_decide(
    ${uuid(id)}, 'consent', false, '${proposal.termsDigest}', ${uuid(randomUUID())})`),
    /PT404:RESOURCE_NOT_FOUND/);
  assert.match(callError(M.away.a, `public.reunion_consent_decide(
    ${uuid(id)}, 'consent', false, '${proposal.termsDigest}', ${uuid(randomUUID())})`),
    /PT409:INVALID_STATE/);
  const history = mCall(M.home.a, 'reunion_list', uuid(group.groupId)).proposals;
  assert.equal(history.find(p => p.proposalId === id).meetingId, meetingStatus(M.home.a, id).meetingId);
  assert.equal(reunionStatus(M.home.a, id).myObligation.status, 'paid');
  const retry = `public.reunion_payment_intent_create(${uuid(id)}, ${uuid(key)})`;
  assert.match(callError(outsider, retry), /PT404:RESOURCE_NOT_FOUND/);
  assert.match(callError(M.home.b, retry), /PT409:INVALID_STATE/);
  assert.match(callError(M.home.a, `public.reunion_payment_intent_create(${uuid(id)},
    ${uuid(randomUUID())})`), /PT409:INVALID_STATE/);
  sql(`update reel_private.user_account set account_state = 'restricted' where id = ${uuid(M.home.a.id)}`);
  assert.match(callError(M.home.a, retry), /PT403:ACCOUNT_RESTRICTED/);
  sql(`update reel_private.user_account set account_state = 'normal' where id = ${uuid(M.home.a.id)}`);
  assert.deepEqual(reunionIntent(M.home.a, id, key), original);
  assert.deepEqual(reunionIntent(M.home.a, id, key), original);
  assert.equal(scalar(`select count(*) from reel_private.payment_intent i
    join reel_private.payment_obligation o on o.id = i.obligation_id
    where o.reunion_proposal_id = ${uuid(id)}`), '4');
  assert.equal(reunionRefunds(id), '0');
  assert.equal(reunionCancel(M.home.a, id).status, 'cancelled');
  assert.equal(reunionRefunds(id), '4');
});

check('reunion cancellation, unknown and late approvals do not revive a reservation', () => {
  const {M, group} = retainedGroup();
  const proposal = propose(M.home.a, group.groupId, {waiver: false});
  const id = proposal.proposalId;
  assert.equal(reunionStatus(M.home.a, id).totalCount, 0);
  consentAllReunion(M, proposal, {waiver: false});
  const key = randomUUID();
  const first = reunionIntent(M.home.a, id, key);
  assert.deepEqual(reunionIntent(M.home.a, id, key), first);
  assert.equal(ingest('payment.unknown', {intentId: first.intentId}).resultCode, 'intent_unknown');
  assert.equal(reunionStatus(M.home.a, id).myIntent.status, 'unknown');
  assert.match(callError(M.home.a, `public.reunion_payment_intent_create(${uuid(id)},
    ${uuid(randomUUID())})`), /PT409:PAYMENT_INTENT_ACTIVE/);
  assert.match(callError(outsider, `public.reunion_payment_status(${uuid(id)})`),
    /PT404:RESOURCE_NOT_FOUND/);
  sql(`update reel_private.user_account set account_state = 'restricted'
    where id = ${uuid(M.home.a.id)}`);
  assert.match(callError(M.home.a, `public.reunion_payment_intent_create(${uuid(id)},
    ${uuid(key)})`), /PT403:ACCOUNT_RESTRICTED/);
  sql(`update reel_private.user_account set account_state = 'normal'
    where id = ${uuid(M.home.a.id)}`);
  const second = reunionIntent(M.home.b, id);
  const ref = 'fake-pay-' + randomUUID();
  charge(first, {providerPaymentRef: ref});
  assert.equal(charge(first, {providerPaymentRef: ref}).resultCode, 'provider_payment_duplicate');
  assert.equal(charge(first).resultCode, 'duplicate_approval_refund_created');
  const cancelKey = randomUUID();
  const cancel = reunionCancel(M.away.a, id, cancelKey);
  assert.equal(cancel.status, 'withdrawn');
  assert.deepEqual(reunionCancel(M.away.a, id, cancelKey), cancel);
  assert.equal(charge(second).resultCode, 'late_approval_refund_created');
  assert.equal(reunionRefunds(id), '3');
  assert.equal(reunionStatus(M.home.a, id).status, 'withdrawn');
});

check('reunion full-refund cancellation replays without duplicate refunds', () => {
  const {M, id} = paidReunion();
  const key = randomUUID();
  const result = reunionCancel(M.home.a, id, key);
  assert.equal(result.outcome, 'cancelled_full_refund');
  assert.deepEqual(reunionCancel(M.home.a, id, key), result);
  assert.equal(reunionRefunds(id), '4');
});

check('reunion failed intent can retry and approval after deadline is refunded', () => {
  const {M, group} = retainedGroup();
  const proposal = propose(M.home.a, group.groupId, {waiver: false});
  consentAllReunion(M, proposal, {waiver: false});
  const id = proposal.proposalId;
  const first = reunionIntent(M.home.a, id);
  ingest('payment.failed', {intentId: first.intentId, failureCode: 'card_declined'});
  const retry = reunionIntent(M.home.a, id);
  assert.notEqual(first.intentId, retry.intentId);
  const approvedAt = new Date(Date.parse(retry.paymentDeadline) + 1000).toISOString();
  assert.equal(charge(retry, {approvedAt}).resultCode, 'late_approval_refund_created');
  assert.equal(reunionStatus(M.home.a, id).paidCount, 0);
  assert.equal(reunionRefunds(id), '1');
});

check('reunion cancellation after full-refund window holds only the canceller', () => {
  const {M, id} = paidReunion();
  sql(`update reel_private.application_reservation set starts_at = now() + interval '2 hours',
    confirmed_at = now() - interval '1 hour' where reunion_proposal_id = ${uuid(id)}`);
  const cancellation = reunionCancel(M.home.a, id);
  assert.equal(cancellation.status, 'cancelled');
  assert.equal(cancellation.outcome, 'cancelled_held_for_review');
  assert.equal(cancellation.payment.myObligation.status, 'held');
  assert.equal(reunionRefunds(id), '3');
  assert.equal(scalar(`select count(*) from reel_private.settlement_case
    where reunion_proposal_id = ${uuid(id)} and application_id is null`), '1');
  assert.equal(meetingStatus(M.home.a, id).status, 'cancelled');
});

check('waiver rejects payment intent and cancels without money movement', () => {
  const {M, group} = retainedGroup();
  const proposal = propose(M.home.a, group.groupId);
  consentAllReunion(M, proposal);
  const id = proposal.proposalId;
  assert.equal(reunionStatus(M.home.a, id).amountKrw, 0);
  assert.match(callError(M.home.a, `public.reunion_payment_intent_create(${uuid(id)},
    ${uuid(randomUUID())})`), /PT409:INVALID_STATE/);
  assert.equal(reunionCancel(M.home.a, id).status, 'cancelled');
  assert.equal(reunionRefunds(id), '0');
});

check('paid reunion venue, questions, chat, attendance and four refunds', () => {
  const {M, id} = paidReunion();
  const meeting = meetingStatus(M.home.a, id);
  assert.equal(meeting.reunionProposalId, id);
  assert.equal(meeting.applicationId, null);
  assert.equal(meeting.status, 'confirmed');
  const write = (actor, name, args) =>
    mCall(actor, name, `${uuid(id)}, ${args}, ${uuid(randomUUID())}`);
  const coordinates = `${VENUE.lat}, ${VENUE.lng}`;
  write(M.home.a, 'meeting_venue_set', `'광화문역', ${coordinates}`);
  const sent = write(M.home.a, 'meeting_question_send', "'a', '주말에는 뭐 하세요?'");
  write(M.away.a, 'meeting_answer_send', `${uuid(sent.question.questionId)}, 'text', '등산이요', null`);
  sql(`update reel_private.meeting set starts_at = now() - interval '10 minutes',
    chat_opens_at = now() - interval '1 hour' where reunion_proposal_id = ${uuid(id)}`);
  write(M.home.a, 'meeting_chat_send', "'광화문에서 봐요'");
  for (const actor of members(M)) {
    assert.equal(write(actor, 'meeting_checkin', `${coordinates}, 10`).checkinResult, 'within_radius');
  }
  sql(`update reel_private.meeting set starts_at = now() - interval '3 hours',
    ends_at = now() - interval '1 hour', chat_opens_at = now() - interval '9 hours',
    chat_closes_at = now() - interval '1 hour' where reunion_proposal_id = ${uuid(id)}`);
  assert.equal(groupWorker().reunionCompleted, 1);
  assert.equal(groupWorker().reunionCompleted, 0);
  assert.equal(reunionRefunds(id), '4');
  for (const refund of claimRefunds()) settleRefund(refund);
  for (const actor of members(M)) {
    const status = mCall(actor, 'meeting_attendance_status', uuid(id));
    assert.equal(status.reunionProposalId, id);
    assert.equal(status.settlement.myObligationStatus, 'refunded');
  }
});

check('payment deadline failure releases reservation', () => {
  const {M, group} = retainedGroup();
  const proposal = propose(M.home.a, group.groupId,
    {waiver: false});
  consentAllReunion(M, proposal, {waiver: false});
  sql(`update reel_private.application_reservation
       set payment_deadline = clock_timestamp()
             - interval '61 minutes',
           acquired_at = clock_timestamp() - interval '2 hours'
       where reunion_proposal_id = ${uuid(proposal.proposalId)}`);
  groupWorker();
  const after = call(M.home.a,
    `public.reunion_get(${uuid(proposal.proposalId)})`).data;
  assert.equal(after.status, 'payment_failed');
  assert.equal(scalar(
    `select count(*) from reel_private.payment_obligation
     where reunion_proposal_id = ${uuid(proposal.proposalId)}
       and status = 'expired'`), '4');
  assert.equal(scalar(
    `select count(*) from reel_private.participant_reservation
     where reunion_proposal_id = ${uuid(proposal.proposalId)}
       and status in ('tentative', 'confirmed')`), '0');
});
check('EXCLUDE conflict waits in consent_complete', () => {
  const {M, group} = retainedGroup();
  const first = propose(M.home.a, group.groupId);
  assert.equal(consentAllReunion(M, first).status, 'confirmed');
  const second = propose(M.home.b, group.groupId);
  let current = second;
  for (const account of [M.home.a, M.away.a, M.away.b]) {
    current = consent(account, current);
  }
  assert.equal(current.status, 'consent_complete');
  assert.equal(scalar(
    `select count(*) from reel_private.participant_reservation
     where reunion_proposal_id = ${uuid(second.proposalId)}`),
    '0');
  const withdrawn = call(M.home.b,
    `public.reunion_withdraw(${uuid(second.proposalId)},
      ${uuid(randomUUID())})`).data;
  assert.equal(withdrawn.status, 'withdrawn');
});
check('block cascade dissolves and invalidates proposal', () => {
  const {M, group} = retainedGroup();
  const proposal = propose(M.home.a, group.groupId);
  sql(`insert into reel_private.formation_block(blocker, blocked)
       values (${uuid(M.home.a.id)}, ${uuid(M.away.a.id)})`);
  const after = groupGet(M.home.b, group.groupId);
  assert.equal(after.status, 'dissolved');
  assert.ok(!JSON.stringify(after).includes('blocked'));
  assert.equal(scalar(
    `select status from reel_private.reunion_proposal
     where id = ${uuid(proposal.proposalId)}`), 'invalidated');
  assert.match(callError(M.home.b,
    `public.reunion_propose(${uuid(group.groupId)},
      '${iso(3 * day)}'::timestamptz,
      '${iso(3 * day + 2 * hour)}'::timestamptz,
      '마포구', false, array['coffee'], true,
      ${uuid(randomUUID())})`),
    /PT409:REUNION_NOT_ELIGIBLE/);
});
const restrict031 = (account, state) => sql(
  `update reel_private.user_account
   set account_state = '${state}'
   where id = ${uuid(account.id)}`);

check('all four vote with one attendee per team and the earlier deadline wins', () => {
  const M = endedMeeting({attended: false});
  sql(`update reel_private.meeting_participant set attended_at = clock_timestamp()
    where meeting_id = (select id from reel_private.meeting where application_id = ${uuid(M.appId)})
      and account_id in (${uuid(M.home.a.id)}, ${uuid(M.away.a.id)})`);
  let group = groupFor(M.home.a, M.appId);
  for (const actor of members(M)) group = vote(actor, group, 'retain');
  assert.equal(group.status, 'retained');
  const proposal = propose(M.home.a, group.groupId, {
    startsAt: iso(4 * hour), endsAt: iso(6 * hour),
  });
  assert.ok(bool(`select consent_deadline = starts_at - interval '15 minutes'
    from reel_private.reunion_proposal where id = ${uuid(proposal.proposalId)}`));
  restrict031(M.away.b, 'deletion_pending');
  assert.equal(scalar(`select status from reel_private.meeting_group
    where id = ${uuid(group.groupId)}`), 'dissolved');
  assert.equal(scalar(`select status from reel_private.reunion_proposal
    where id = ${uuid(proposal.proposalId)}`), 'invalidated');
});
check('block and immediate unblock cannot resurrect a proposal or receipt', () => {
  const {M, group} = retainedGroup();
  const key = randomUUID();
  const startsAt = iso(2 * day);
  const endsAt = iso(2 * day + 2 * hour);
  const proposal = propose(M.home.a, group.groupId, {key, startsAt, endsAt});
  assert.ok(bool(`select consent_deadline = created_at + interval '24 hours'
    from reel_private.reunion_proposal where id = ${uuid(proposal.proposalId)}`));
  const target = uuid(M.away.a.id);
  call(M.home.a, `public.safety_block(${target}, ${uuid(randomUUID())})`);
  call(M.home.a, `public.safety_unblock(${target}, ${uuid(randomUUID())})`);
  assert.equal(groupGet(M.home.b, group.groupId).status, 'dissolved');
  assert.equal(scalar(`select status from reel_private.reunion_proposal
    where id = ${uuid(proposal.proposalId)}`), 'invalidated');
  assert.match(callError(M.home.a, `public.reunion_propose(
    ${uuid(group.groupId)}, '${startsAt}', '${endsAt}', '마포구', false,
    array['coffee'], true, ${uuid(key)})`), /PT409:REUNION_NOT_ELIGIBLE/);
});
check('restricted member prevents paid reunion confirmation', () => {
  const {M, group} = retainedGroup();
  const proposal = propose(M.home.a, group.groupId, {waiver: false});
  consentAllReunion(M, proposal, {waiver: false});
  restrict031(M.home.b, 'restricted');
  sql(`with paid as (
    update reel_private.payment_obligation set status = 'paid', paid_at = clock_timestamp()
    where reunion_proposal_id = ${uuid(proposal.proposalId)} returning id, account_id
  ), intents as (
    insert into reel_private.payment_intent(
      obligation_id, account_id, provider, idempotency_key, status, expires_at)
    select id, account_id, 'fake', gen_random_uuid(), 'succeeded',
      clock_timestamp() + interval '1 hour' from paid returning id, obligation_id
  )
  insert into reel_private.provider_payment(
    intent_id, obligation_id, provider, provider_payment_ref,
    amount_krw, currency, status, approved_at)
  select id, obligation_id, 'fake', id::text, 10000, 'KRW', 'approved', clock_timestamp()
  from intents`);
  groupWorker();
  assert.equal(scalar(`select count(*) from reel_private.meeting
    where reunion_proposal_id = ${uuid(proposal.proposalId)}`), '0');
  assert.equal(scalar(`select count(*) from reel_private.payment_refund r
    join reel_private.payment_obligation o on o.id = r.obligation_id
    where o.reunion_proposal_id = ${uuid(proposal.proposalId)}`), '4');
});
// OD-S4-06: a confirmed reunion (waived or paid) stays fulfillable
// while a member is restricted, including cancellation; creating
// or consenting to a new reunion stays blocked, declining is an
// exit.
check('OD-S4-06 restricted fulfills confirmed waived and paid reunion', () => {
  const waived = retainedGroup();
  const waivedProposal = propose(waived.M.home.a, waived.group.groupId);
  consentAllReunion(waived.M, waivedProposal);
  restrict031(waived.M.away.b, 'restricted');
  assert.equal(call(waived.M.away.b,
    `public.reunion_get(${uuid(waivedProposal.proposalId)})`).data.status,
    'confirmed');
  assert.equal(meetingStatus(waived.M.away.b,
    waivedProposal.proposalId).status, 'confirmed');
  const q = mCall(waived.M.away.b, 'meeting_question_send',
    `${uuid(waivedProposal.proposalId)}, 'a', '질문', ${uuid(randomUUID())}`);
  assert.ok(q.question.questionId);
  assert.equal(reunionCancel(waived.M.away.b,
    waivedProposal.proposalId).status, 'cancelled');
  assert.equal(reunionRefunds(waivedProposal.proposalId), '0');

  const {M, id} = paidReunion();
  restrict031(M.away.b, 'restricted');
  assert.equal(meetingStatus(M.away.b, id).status, 'confirmed');
  const venue = mCall(M.away.b, 'meeting_venue_set',
    `${uuid(id)}, '광화문역', ${VENUE.lat}, ${VENUE.lng}, ${uuid(randomUUID())}`);
  assert.ok(venue.venue.venueId);
  assert.equal(reunionStatus(M.away.b, id).myObligation.status, 'paid');
  assert.equal(reunionCancel(M.away.b, id).status, 'cancelled');
  assert.notEqual(reunionRefunds(id), '0');

  // New reunion formation stays closed; decline is an exit.
  const fresh = retainedGroup();
  const proposal = propose(fresh.M.home.a, fresh.group.groupId);
  restrict031(fresh.M.away.b, 'restricted');
  assert.match(callError(fresh.M.away.b,
    `public.reunion_consent_decide(${uuid(proposal.proposalId)}, ` +
    `'consent', true, '${proposal.termsDigest}', ${uuid(randomUUID())})`),
    /PT403:ACCOUNT_RESTRICTED/);
  assert.match(callError(fresh.M.away.b,
    `public.reunion_propose(${uuid(fresh.group.groupId)}, ` +
    `'${iso(3 * day)}'::timestamptz, '${iso(3 * day + 2 * hour)}'::timestamptz, ` +
    `'마포구', false, array['coffee'], true, ${uuid(randomUUID())})`),
    /PT403:ACCOUNT_RESTRICTED/);
});

check('leave dissolves; friendship-independent records stand', () => {
  const {M, group} = retainedGroup();
  const after = call(M.away.b,
    `public.group_leave(${uuid(group.groupId)},
      ${uuid(randomUUID())})`).data;
  assert.equal(after.status, 'dissolved');
  assert.equal(scalar(`select count(*) from reel_private.meeting
    where application_id = ${uuid(M.appId)}`), '1');
});
check('round-2 retention after reunion meeting ends', () => {
  const {M, group} = retainedGroup();
  const proposal = propose(M.home.a, group.groupId);
  const done = consentAllReunion(M, proposal);
  assert.equal(done.status, 'confirmed');
  // statement_timestamp: ends_at and chat_closes_at must be
  // exactly equal (meeting_check1); separate clock_timestamp()
  // calls can differ by microseconds and flake the fixture.
  sql(`update reel_private.meeting
       set starts_at = statement_timestamp() - interval '3 hours',
           ends_at = statement_timestamp() - interval '1 hour',
           chat_opens_at = statement_timestamp() - interval '9 hours',
           chat_closes_at = statement_timestamp() - interval '1 hour'
       where id = ${uuid(done.meetingId)}`);
  sql(`update reel_private.meeting_participant
       set attended_at = clock_timestamp() - interval '2 hours'
       where meeting_id = ${uuid(done.meetingId)}`);
  groupWorker();
  assert.equal(scalar(
    `select status from reel_private.meeting
     where id = ${uuid(done.meetingId)}`), 'completed');
  // Waived settlement closes with no refund rows.
  assert.equal(scalar(
    `select count(*) from reel_private.payment_refund r
     join reel_private.payment_obligation o
       on o.id = r.obligation_id
     where o.reunion_proposal_id = ${uuid(proposal.proposalId)}`),
    '0');
  let round2 = groupGet(M.home.a, group.groupId);
  assert.equal(round2.status, 'retention_voting');
  assert.equal(round2.retentionMeetingId, done.meetingId);
  for (const account of members(M)) {
    round2 = vote(account, round2, 'retain');
  }
  assert.equal(round2.status, 'retained');
});

// --- .031 receipt-replay reauthorization (group/reunion) -----
// A same-key retry must obey CURRENT authorization: after an
// account restriction or leaving the Group, the stored success
// DTO (group members/myVote, proposal consent state) must not
// be returned again. The error is exactly the one a new key
// gets in that state; the receipt row is preserved, so replay
// succeeds again once authorization is restored, with no
// duplicate side effects. Safety exits (group_leave,
// reunion_withdraw) stay available while restricted.
const receiptCount031 = (account, action, key) => scalar(
  `select count(*) from reel_private.receipt
   where principal_id = ${uuid(account.id)}
     and action = '${action}'
     and idempotency_key = ${uuid(key)}`);
check('.031 retention vote replay reauthorized', () => {
  const M = endedMeeting();
  const group = groupFor(M.home.a, M.appId);
  const key = randomUUID();
  const voted = vote(M.home.a, group, 'retain', key);
  assert.equal(voted.myVote, 'retain');
  // Still authorized: stored receipt, no duplicate vote row.
  assert.equal(vote(M.home.a, group, 'retain', key).myVote,
    'retain');
  restrict031(M.home.a, 'restricted');
  assert.match(callError(M.home.a,
    `public.group_retention_vote(${uuid(group.groupId)},
      ${uuid(group.retentionMeetingId)}, 'retain', ${uuid(key)})`),
    /PT403:ACCOUNT_RESTRICTED/);
  assert.match(callError(M.home.a,
    `public.group_retention_vote(${uuid(group.groupId)},
      ${uuid(group.retentionMeetingId)}, 'retain',
      ${uuid(randomUUID())})`),
    /PT403:ACCOUNT_RESTRICTED/);
  assert.equal(receiptCount031(M.home.a,
    'group_retention_vote', key), '1');
  restrict031(M.home.a, 'normal');
  assert.equal(vote(M.home.a, group, 'retain', key).myVote,
    'retain');
  assert.equal(scalar(`select count(*) from
    reel_private.group_retention_vote
    where group_id = ${uuid(group.groupId)}
      and account_id = ${uuid(M.home.a.id)}`), '1');
  // Left member: replay is existence-hidden like a new key.
  const leftKey = randomUUID();
  vote(M.home.b, group, 'retain', leftKey);
  sql(`update reel_private.meeting_group_member
       set left_at = clock_timestamp()
       where group_id = ${uuid(group.groupId)}
         and account_id = ${uuid(M.home.b.id)}`);
  assert.match(callError(M.home.b,
    `public.group_retention_vote(${uuid(group.groupId)},
      ${uuid(group.retentionMeetingId)}, 'retain',
      ${uuid(leftKey)})`),
    /PT404:RESOURCE_NOT_FOUND/);
  assert.match(callError(M.home.b,
    `public.group_retention_vote(${uuid(group.groupId)},
      ${uuid(group.retentionMeetingId)}, 'retain',
      ${uuid(randomUUID())})`),
    /PT404:RESOURCE_NOT_FOUND/);
  assert.equal(receiptCount031(M.home.b,
    'group_retention_vote', leftKey), '1');
});

check('.031 reunion propose/consent replay reauthorized', () => {
  const {M, group} = retainedGroup();
  const startsAt = iso(2 * day);
  const endsAt = iso(2 * day + 2 * hour);
  const proposeKey = randomUUID();
  const proposal = propose(M.home.a, group.groupId,
    {startsAt, endsAt, key: proposeKey});
  assert.equal(propose(M.home.a, group.groupId,
    {startsAt, endsAt, key: proposeKey}).proposalId,
    proposal.proposalId);
  restrict031(M.home.a, 'restricted');
  assert.match(callError(M.home.a,
    `public.reunion_propose(${uuid(group.groupId)},
      '${startsAt}'::timestamptz, '${endsAt}'::timestamptz,
      '마포구', false, array['coffee'], true,
      ${uuid(proposeKey)})`),
    /PT403:ACCOUNT_RESTRICTED/);
  assert.match(callError(M.home.a,
    `public.reunion_propose(${uuid(group.groupId)},
      '${startsAt}'::timestamptz, '${endsAt}'::timestamptz,
      '마포구', false, array['coffee'], true,
      ${uuid(randomUUID())})`),
    /PT403:ACCOUNT_RESTRICTED/);
  assert.equal(receiptCount031(M.home.a,
    'reunion_propose', proposeKey), '1');
  restrict031(M.home.a, 'normal');
  assert.equal(propose(M.home.a, group.groupId,
    {startsAt, endsAt, key: proposeKey}).proposalId,
    proposal.proposalId);
  assert.equal(scalar(`select count(*) from
    reel_private.reunion_proposal
    where group_id = ${uuid(group.groupId)}`), '1');

  const consentKey = randomUUID();
  const consented = consent(M.home.b, proposal,
    {key: consentKey});
  assert.equal(consent(M.home.b, proposal,
    {key: consentKey}).proposalId, proposal.proposalId);
  restrict031(M.home.b, 'restricted');
  assert.match(callError(M.home.b,
    `public.reunion_consent_decide(${uuid(proposal.proposalId)},
      'consent', true, '${proposal.termsDigest}',
      ${uuid(consentKey)})`),
    /PT403:ACCOUNT_RESTRICTED/);
  assert.match(callError(M.home.b,
    `public.reunion_consent_decide(${uuid(proposal.proposalId)},
      'consent', true, '${proposal.termsDigest}',
      ${uuid(randomUUID())})`),
    /PT403:ACCOUNT_RESTRICTED/);
  assert.equal(receiptCount031(M.home.b,
    'reunion_consent_decide', consentKey), '1');
  restrict031(M.home.b, 'normal');
  assert.equal(consent(M.home.b, proposal,
    {key: consentKey}).proposalId, proposal.proposalId);
  assert.equal(scalar(`select count(*) from
    reel_private.reunion_consent
    where proposal_id = ${uuid(proposal.proposalId)}
      and account_id = ${uuid(M.home.b.id)}`), '1');
  assert.ok(consented.consentedCount >= 2);

  // Left member consent replay is existence-hidden.
  const leftKey = randomUUID();
  consent(M.away.a, proposal, {key: leftKey});
  sql(`update reel_private.meeting_group_member
       set left_at = clock_timestamp()
       where group_id = ${uuid(group.groupId)}
         and account_id = ${uuid(M.away.a.id)}`);
  assert.match(callError(M.away.a,
    `public.reunion_consent_decide(${uuid(proposal.proposalId)},
      'consent', true, '${proposal.termsDigest}',
      ${uuid(leftKey)})`),
    /PT404:RESOURCE_NOT_FOUND/);
  assert.match(callError(M.away.a,
    `public.reunion_consent_decide(${uuid(proposal.proposalId)},
      'consent', true, '${proposal.termsDigest}',
      ${uuid(randomUUID())})`),
    /PT404:RESOURCE_NOT_FOUND/);
});

check('.031 safety exits replay while restricted', () => {
  const first = retainedGroup();
  const proposal = propose(first.M.home.a, first.group.groupId);
  const withdrawKey = randomUUID();
  const withdrawn = call(first.M.home.a,
    `public.reunion_withdraw(${uuid(proposal.proposalId)},
      ${uuid(withdrawKey)})`).data;
  assert.equal(withdrawn.status, 'withdrawn');
  restrict031(first.M.home.a, 'restricted');
  assert.equal(call(first.M.home.a,
    `public.reunion_withdraw(${uuid(proposal.proposalId)},
      ${uuid(withdrawKey)})`).data.status, 'withdrawn');
  restrict031(first.M.home.a, 'normal');

  const second = retainedGroup();
  const leaveKey = randomUUID();
  restrict031(second.M.away.b, 'restricted');
  const left = call(second.M.away.b,
    `public.group_leave(${uuid(second.group.groupId)},
      ${uuid(leaveKey)})`).data;
  assert.equal(left.status, 'dissolved');
  assert.equal(call(second.M.away.b,
    `public.group_leave(${uuid(second.group.groupId)},
      ${uuid(leaveKey)})`).data.status, 'dissolved');
  restrict031(second.M.away.b, 'normal');
});

async function checkAsync031(name, action) {
  await action();
  passed += 1;
  console.log('PASS group-reunion: ' + name);
}
await checkAsync031('concurrent lists with overlapping Groups', async () => {
  const first = retainedGroup();
  const second = retainedGroup();
  const shared = retainedGroup();
  const a = first.M.home.a;
  const b = second.M.away.b;
  // Two existing Groups with disjoint members, then a Group shared by
  // one member from each. Only the membership snapshot matters here.
  const groupId = uuid(shared.group.groupId);
  sql(`update reel_private.meeting_group_member
       set account_id = case account_id
         when ${uuid(shared.M.home.a.id)} then ${uuid(a.id)}
         when ${uuid(shared.M.away.b.id)} then ${uuid(b.id)} else account_id end
       where group_id = ${groupId};
       update reel_private.meeting_group set status = 'formed'
       where id in (${uuid(first.group.groupId)}, ${uuid(second.group.groupId)});
       delete from reel_private.group_retention_vote
       where group_id in (${uuid(first.group.groupId)}, ${uuid(second.group.groupId)});
       create function reel_private.test_list_pause() returns trigger language plpgsql
       as $$ begin perform pg_sleep(0.35); return new; end $$;
       create trigger test_list_pause before update on reel_private.meeting_group
       for each row when (old.id in (${uuid(first.group.groupId)}, ${uuid(second.group.groupId)}))
       execute function reel_private.test_list_pause()`);
  try {
    const results = await Promise.all([a, b].map(actor => callAsync(actor, 'public.group_list()')));
    for (const result of results) {
      assert.ok(result.ok, result.message);
      assert.equal(result.data.groups.length, 2);
    }
  } finally {
    sql(`drop trigger test_list_pause on reel_private.meeting_group;
      drop function reel_private.test_list_pause()`);
  }
});

await checkAsync031(
  '.031 propose replay races restriction', async () => {
  const {M, group} = retainedGroup();
  const startsAt = iso(2 * day);
  const endsAt = iso(2 * day + 2 * hour);
  const key = randomUUID();
  const proposal = propose(M.home.a, group.groupId,
    {startsAt, endsAt, key});
  const expression =
    `public.reunion_propose(${uuid(group.groupId)},
      '${startsAt}'::timestamptz, '${endsAt}'::timestamptz,
      '마포구', false, array['coffee'], true, ${uuid(key)})`;
  const [restrictRace, replayRace] = await Promise.all([
    sqlAsync(`update reel_private.user_account
      set account_state = 'restricted'
      where id = ${uuid(M.home.a.id)}`),
    callAsync(M.home.a, expression),
  ]);
  assert.equal(restrictRace.ok, true, JSON.stringify(restrictRace));
  if (replayRace.ok) {
    assert.equal(replayRace.data.proposalId, proposal.proposalId);
  } else {
    assert.match(replayRace.message, /PT403:ACCOUNT_RESTRICTED/);
  }
  assert.match(callError(M.home.a, expression),
    /PT403:ACCOUNT_RESTRICTED/);
  assert.equal(scalar(`select count(*) from
    reel_private.reunion_proposal
    where group_id = ${uuid(group.groupId)}`), '1');
  assert.equal(receiptCount031(M.home.a,
    'reunion_propose', key), '1');
  restrict031(M.home.a, 'normal');
  assert.equal(propose(M.home.a, group.groupId,
    {startsAt, endsAt, key}).proposalId, proposal.proposalId);
});

check('grants: authenticated RPCs only, worker service-only', () => {
  assert.equal(bool(`select
    has_function_privilege('authenticated',
      'public.group_retention_vote(uuid,uuid,text,uuid)',
      'EXECUTE')
    and has_function_privilege('authenticated',
      'public.reunion_propose(uuid,timestamptz,timestamptz,'
      || 'text,boolean,text[],boolean,uuid)', 'EXECUTE')
    and not has_function_privilege('anon',
      'public.group_get(uuid)', 'EXECUTE')
    and not has_function_privilege('authenticated',
      'public.group_worker_run(integer)', 'EXECUTE')
    and has_function_privilege('service_role',
      'public.group_worker_run(integer)', 'EXECUTE')
    and not has_table_privilege('authenticated',
      'reel_private.meeting_group', 'SELECT')`), true);
});

await checkAsync031('concurrent Group workers, rollback and bounded retry', async () => {
  // Earlier fixtures can leave an unobserved departure for the next tick.
  groupWorker();
  assert.equal(groupWorker().refreshed, 0);
  const {M, group} = retainedGroup();
  const proposal = propose(M.home.a, group.groupId);
  sql(`update reel_private.reunion_proposal set consent_deadline = now() - interval '1 minute'
    where id = ${uuid(proposal.proposalId)}`);
  const run = 'select public.group_worker_run(1)';
  // Fail one outbox insert inside the item's savepoint. The worker must
  // report failure, retain the proposal in backlog and retry after recovery.
  const failed = JSON.parse(sql(`begin;
    create function pg_temp.reject_group_notice() returns trigger language plpgsql
    as $$ begin raise exception 'simulated notification failure'; end $$;
    create trigger test_reject_group_notice before insert on reel_private.outbox
      for each row when (new.aggregate_id = ${uuid(proposal.proposalId)})
      execute function pg_temp.reject_group_notice();
    ${run};
    drop trigger test_reject_group_notice on reel_private.outbox;
    commit`)).data;
  assert.equal(failed.failed, 1);
  assert.equal(failed.refreshed, 0);
  assert.equal(JSON.parse(scalar('select public.lifecycle_worker_backlog()')).data.groups, 1);
  assert.equal(scalar(`select status from reel_private.reunion_proposal
    where id = ${uuid(proposal.proposalId)}`), 'proposed');
  const rolledBack = JSON.parse(sql(`begin; ${run}; rollback`)).data;
  assert.equal(rolledBack.refreshed, 1);
  assert.equal(JSON.parse(scalar('select public.lifecycle_worker_backlog()')).data.groups, 1);
  const runs = await Promise.all([sqlAsync(run), sqlAsync(run)]);
  for (const result of runs) assert.ok(result.ok, result.message);
  const counts = runs.map(result => JSON.parse(result.out).data);
  assert.equal(counts.reduce((total, row) => total + row.refreshed, 0), 1);
  assert.equal(groupWorker().refreshed, 0);
  assert.equal(scalar(`select status from reel_private.reunion_proposal
    where id = ${uuid(proposal.proposalId)}`), 'expired');
  assert.equal(scalar(`select count(*) from reel_private.outbox
    where aggregate_id = ${uuid(proposal.proposalId)} and event_type = 'reunion.decided'`), '4');
});

// Leave a paid reunion held settlement for the operator HTTP suite:
// no check-in evidence, so completion holds every obligation and the
// overdue alert is escalated before the suite reviews it.
check('paid reunion overdue held fixture for operator review', () => {
  const {id} = paidReunion();
  sql(`update reel_private.meeting set starts_at = now() - interval '3 hours',
    ends_at = now() - interval '1 hour', chat_opens_at = now() - interval '9 hours',
    chat_closes_at = now() - interval '1 hour' where reunion_proposal_id = ${uuid(id)}`);
  groupWorker();
  assert.equal(scalar(`select count(*) from reel_private.payment_obligation
    where reunion_proposal_id = ${uuid(id)} and status = 'held'`), '4');
  sql(`update reel_private.settlement_case set
    dispute_deadline_at = clock_timestamp() - interval '6 days',
    review_deadline_at = clock_timestamp() - interval '1 day'
    where reunion_proposal_id = ${uuid(id)}`);
  workerRunMeeting();
  assert.equal(scalar(`select count(*) from reel_private.reconciliation_case r
    join reel_private.settlement_case c
      on r.dedupe_key = 'settlement-review-overdue:' || c.id::text
    where c.reunion_proposal_id = ${uuid(id)} and r.status = 'open'`), '1');
});

console.log(`group-reunion-db: ${passed} checks passed`);
