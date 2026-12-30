// Sprint 2 S2-A Payment Foundation DB tests (.024): obligation
// creation on reservation acquisition, server-derived KRW
// 10,000, one active intent, provider-event inbox dedupe,
// all-paid confirmation, duplicate-approval refund, delayed
// approval refunded in full without revival (Sprint 2
// decision 1, .025), amount mismatch, payment-window expiry
// refunds, full-refund cancellation (6h rule and 30m grace),
// outside-window personal cancellation cancelling the whole
// meeting with only the canceller held (decision 2), refund
// worker claim/retry and
// grants. Synthetic accounts only; direct SQL fixtures stand
// in for provider state and clock movement, exactly like the
// other *-db suites. Runs after hardening-db in local.sh.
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
const settleRefund = (refund, outcome = 'succeeded', failureCode = 'account_closed') => ingest(
  'refund.' + outcome, {
    refundId: refund.refundId,
    providerRefundRef: 'fake-refund-' + randomUUID(),
    failureCode,
  });
function payAll(home, away, applicationId) {
  approve(home.a, applicationId);
  approve(home.b, applicationId);
  approve(away.a, applicationId);
  return approve(away.b, applicationId);
}

// --- Obligations on acquisition --------------------------------------
const home = makePairPlan();
const away = makePairPlan();
const {app: app1} = applyAndConsent(
  home, away, home.plan.planId, away.plan.planId);
check('acquisition creates 4 due KRW 10000 obligations', () => {
  assert.equal(internalStatus(app1.applicationId),
               'payment_pending');
  assert.equal(scalar(`select count(*) from
    reel_private.payment_obligation
    where application_id = ${uuid(app1.applicationId)}
      and status = 'due' and amount_krw = 10000
      and currency = 'KRW'`), '4');
  const status = payStatus(home.a, app1.applicationId);
  assert.equal(status.amountKrw, 10000);
  assert.equal(status.myObligation.status, 'due');
  assert.equal(status.paidCount, 0);
  assert.equal(status.totalCount, 4);
  assert.ok(status.paymentDeadline);
  // Opponent sees aggregate counts, never my obligation id.
  const opponent = payStatus(away.a, app1.applicationId);
  assert.notEqual(opponent.myObligation.obligationId,
                  status.myObligation.obligationId);
  const outsider = makeAccount({gender: 'male'});
  assert.match(callError(outsider,
    `public.payment_status(${uuid(app1.applicationId)})`),
    /PT404:RESOURCE_NOT_FOUND/);
});

check('intent idempotency and one active intent', () => {
  const key = randomUUID();
  const first = intentCreate(home.a, app1.applicationId, key);
  const replay = intentCreate(home.a, app1.applicationId, key);
  assert.equal(replay.intentId, first.intentId);
  assert.equal(first.amountKrw, 10000);
  assert.match(callError(home.a,
    `public.payment_intent_create(${uuid(app1.applicationId)},
       ${uuid(randomUUID())})`),
    /PT409:PAYMENT_INTENT_ACTIVE/);
  // A teammate's intent is independent.
  const other = intentCreate(home.b, app1.applicationId);
  assert.notEqual(other.intentId, first.intentId);
  // Fail home.a's intent: a fresh intent becomes possible.
  const failed = ingest('payment.failed', {
    intentId: first.intentId, failureCode: 'card_declined',
  });
  assert.equal(failed.resultCode, 'intent_failed');
  const retry = intentCreate(home.a, app1.applicationId);
  assert.notEqual(retry.intentId, first.intentId);
  // Unknown blocks new intents until lookup resolves it.
  const unknown = ingest('payment.unknown', {
    intentId: retry.intentId,
  });
  assert.equal(unknown.resultCode, 'intent_unknown');
  assert.equal(payStatus(home.a, app1.applicationId).myIntent.status, 'unknown');
  assert.match(callError(home.a,
    `public.payment_intent_create(${uuid(app1.applicationId)},
       ${uuid(randomUUID())})`),
    /PT409:PAYMENT_INTENT_ACTIVE/);
  // Resolve the unknown intent with an in-time approval.
  const approved = ingest('payment.approved', {
    intentId: retry.intentId,
    providerPaymentRef: 'fake-pay-' + randomUUID(),
    amountKrw: 10000, currency: 'KRW',
    approvedAt: new Date().toISOString(),
  });
  assert.equal(approved.resultCode, 'obligation_paid');
  assert.equal(obligationState(app1.applicationId, home.a.id),
               'paid');
  assert.match(callError(home.a,
    `public.payment_intent_create(${uuid(app1.applicationId)},
       ${uuid(randomUUID())})`),
    /PT409:PAYMENT_ALREADY_PAID/);
});

check('all-paid confirms; partial payment never does', () => {
  // home.b intent is still created from the previous check.
  const homeBIntent = scalar(`select i.id from
    reel_private.payment_intent i
    join reel_private.payment_obligation o
      on o.id = i.obligation_id
    where o.application_id = ${uuid(app1.applicationId)}
      and o.account_id = ${uuid(home.b.id)}
      and i.status = 'created'`);
  const second = ingest('payment.approved', {
    intentId: homeBIntent,
    providerPaymentRef: 'fake-pay-' + randomUUID(),
    amountKrw: 10000, currency: 'KRW',
    approvedAt: new Date().toISOString(),
  });
  assert.equal(second.resultCode, 'obligation_paid');
  assert.equal(internalStatus(app1.applicationId),
               'payment_pending');
  approve(away.a, app1.applicationId);
  assert.equal(internalStatus(app1.applicationId),
               'payment_pending');
  const last = approve(away.b, app1.applicationId);
  assert.equal(last.result.resultCode, 'confirmed');
  assert.equal(internalStatus(app1.applicationId), 'confirmed');
  const dto = getApp(home.a, app1.applicationId);
  assert.equal(dto.status, 'confirmed');
  assert.equal(dto.reservation.state, 'confirmed');
  assert.ok(dto.reservation.confirmedAt);
  const status = payStatus(home.a, app1.applicationId);
  assert.equal(status.paidCount, 4);
  assert.ok(status.graceUntil);
  assert.ok(status.fullRefundUntil);
  const inbox = JSON.stringify(
    call(home.a, 'public.formation_inbox_list(100)').data);
  assert.ok(inbox.includes('meeting.confirmed'));
});

check('duplicate webhook and duplicate approval refund', () => {
  const intentId = scalar(`select i.id from
    reel_private.payment_intent i
    join reel_private.payment_obligation o
      on o.id = i.obligation_id
    where o.application_id = ${uuid(app1.applicationId)}
      and o.account_id = ${uuid(home.a.id)}
      and i.status = 'succeeded'`);
  const eventId = 'dup-' + randomUUID();
  const payload = {
    intentId,
    providerPaymentRef: 'fake-pay-dup-' + randomUUID(),
    amountKrw: 10000, currency: 'KRW',
    approvedAt: new Date().toISOString(),
  };
  const first = ingest('payment.approved', payload, eventId);
  assert.equal(first.resultCode,
               'duplicate_approval_refund_created');
  const redelivered = ingest('payment.approved', payload, eventId);
  assert.equal(redelivered.duplicate, true);
  assert.equal(refundCount(app1.applicationId, 'requested'), '1');
  // The original refund is now pending when the duplicate settles.
  const claimed = claimRefunds(1);
  const cancelled = payCancel(away.b, app1.applicationId);
  assert.equal(cancelled.outcome, 'cancelled_full_refund');
  assert.equal(cancelled.payment.myObligation.status, 'refund_pending');
  const duplicate = claimed.find(r => r.reasonCode === 'duplicate_approval');
  assert.ok(duplicate);
  assert.equal(settleRefund(duplicate).resultCode, 'refund_succeeded');
  assert.equal(obligationState(app1.applicationId, home.a.id),
               'refund_pending');
  assert.equal(internalStatus(app1.applicationId), 'cancelled');
});

check('confirmed cancel >6h before start refunds everyone', () => {
  assert.equal(internalStatus(app1.applicationId), 'cancelled');
  assert.equal(refundCount(app1.applicationId, 'requested'), '4');
  const claimed = claimRefunds();
  assert.equal(claimed.length, 4);
  for (const refund of claimed) settleRefund(refund);
  assert.equal(payStatus(home.a, app1.applicationId).myObligation.status, 'refunded');
  assert.equal(scalar(`select count(*) from
    reel_private.payment_obligation
    where application_id = ${uuid(app1.applicationId)}
      and status = 'refunded'`), '4');
  assert.equal(getApp(home.a, app1.applicationId).status, 'ended');
});

// --- Expiry, delayed approval, mismatch ------------------------------
const home2 = makePairPlan();
const away2 = makePairPlan();
const {app: app2} = applyAndConsent(
  home2, away2, home2.plan.planId, away2.plan.planId);
check('amount mismatch is reconciled, never applied', () => {
  const {result} = approve(home2.a, app2.applicationId,
                           {amountKrw: 9000});
  assert.equal(result.resultCode, 'amount_mismatch');
  assert.equal(result.status, 'reconciliation_required');
  assert.equal(obligationState(app2.applicationId, home2.a.id),
               'due');
  assert.equal(scalar(`select count(*) from
    reel_private.reconciliation_case c
    join reel_private.payment_obligation o
      on o.id = c.obligation_id
    where c.kind = 'amount_mismatch' and c.status = 'open'
      and o.application_id = ${uuid(app2.applicationId)}`), '1');
});

check('delayed approval refunded in full, no revival (decision 1)', () => {
  const deadline = scalar(`select payment_deadline from
    reel_private.payment_obligation
    where application_id = ${uuid(app2.applicationId)}
      and account_id = ${uuid(home2.b.id)}`);
  const lateAt = new Date(Date.parse(deadline) + 60_000)
    .toISOString();
  const {result} = approve(home2.b, app2.applicationId,
                           {approvedAt: lateAt});
  assert.equal(result.resultCode,
               'late_approval_refund_created');
  // The obligation never becomes paid and confirmation is
  // never revived; the charge refunds in full instead.
  assert.equal(obligationState(app2.applicationId, home2.b.id),
               'due');
  assert.equal(internalStatus(app2.applicationId),
               'payment_pending');
  assert.equal(refundCount(app2.applicationId, 'requested'), '1');
  assert.equal(scalar(`select count(*) from
    reel_private.reconciliation_case c
    join reel_private.payment_obligation o
      on o.id = c.obligation_id
    where c.kind = 'late_approval_disposition_pending'
      and o.application_id = ${uuid(app2.applicationId)}`), '0');
  const lateRefund = claimRefunds()
    .filter(r => r.reasonCode === 'late_approval');
  assert.equal(lateRefund.length, 1);
  assert.equal(settleRefund(lateRefund[0], 'unknown').resultCode, 'refund_unknown');
  const revision = () => BigInt(scalar(`select revision from reel_private.reconciliation_case
    where dedupe_key = 'refund-unknown:' || ${uuid(lateRefund[0].refundId)}::text`));
  const before = revision();
  assert.equal(settleRefund(lateRefund[0], 'failed').resultCode, 'refund_unknown');
  assert.equal(revision(), before);
  assert.equal(claimRefunds().some(r =>
    r.providerPaymentId === lateRefund[0].providerPaymentId), false);
  assert.equal(settleRefund(lateRefund[0]).resultCode,
               'refund_succeeded');
  assert.ok(revision() > before);
  assert.equal(obligationState(app2.applicationId, home2.b.id),
               'due');
});

check('window expiry refunds paid and expires due',
  () => {
    approve(away2.a, app2.applicationId);
    assert.equal(obligationState(app2.applicationId, away2.a.id),
                 'paid');
    // Move the window into the past (deadline fixture pattern).
    sql(`update reel_private.application_reservation
         set payment_deadline = clock_timestamp()
               - interval '2 minutes',
             acquired_at = clock_timestamp()
               - interval '61 minutes'
         where application_id = ${uuid(app2.applicationId)}`);
    sql(`update reel_private.payment_obligation
         set payment_deadline = clock_timestamp()
               - interval '2 minutes'
         where application_id = ${uuid(app2.applicationId)}`);
    const processed = workerProcess(app2.applicationId);
    assert.equal(processed.action, 'expired');
    assert.equal(internalStatus(app2.applicationId), 'expired');
    assert.equal(obligationState(app2.applicationId, away2.a.id),
                 'refund_pending');
    assert.equal(obligationState(app2.applicationId, away2.b.id),
                 'expired');
    const claimed = claimRefunds()
      .filter(r => r.reasonCode === 'payment_window_expired');
    assert.equal(claimed.length, 1);
    // Refund failure reopens as a fresh row on the next claim.
    assert.equal(settleRefund(claimed[0], 'failed', 'temporary_unavailable').resultCode,
                 'refund_failed');
    const reclaimed = claimRefunds()
      .filter(r => r.reasonCode === 'payment_window_expired');
    assert.equal(reclaimed.length, 1);
    assert.notEqual(reclaimed[0].refundId, claimed[0].refundId);
    settleRefund(reclaimed[0]);
    assert.equal(obligationState(app2.applicationId, away2.a.id),
                 'refunded');
    // Approval arriving after termination: held, no revival.
    const intent = scalar(`select i.id from
      reel_private.payment_intent i
      join reel_private.payment_obligation o
        on o.id = i.obligation_id
      where o.application_id = ${uuid(app2.applicationId)}
        and o.account_id = ${uuid(away2.b.id)}`);
    assert.equal(intent, '');
    const late = ingest('payment.approved', {
      intentId: randomUUID(),
      providerPaymentRef: 'fake-pay-' + randomUUID(),
      amountKrw: 10000, currency: 'KRW',
      approvedAt: new Date().toISOString(),
    });
    assert.equal(late.resultCode, 'unknown_intent');
    assert.equal(internalStatus(app2.applicationId), 'expired');
  });

// --- Grace window and fault-review hold -------------------------------
const soon = {
  starts: iso(3 * hour), ends: iso(6 * hour),
};
const home3 = makePairPlan(soon);
const away3 = makePairPlan(soon);
const {app: app3} = applyAndConsent(
  home3, away3, home3.plan.planId, away3.plan.planId);
check('grace: confirmed <6h out, cancel within 30m refunds',
  () => {
    const last = payAll(home3, away3, app3.applicationId);
    assert.equal(last.result.resultCode, 'confirmed');
    const cancelled = payCancel(home3.a, app3.applicationId);
    assert.equal(cancelled.outcome, 'cancelled_full_refund');
    assert.equal(refundCount(app3.applicationId, 'requested'),
                 '4');
    for (const refund of claimRefunds()) settleRefund(refund);
    assert.equal(scalar(`select count(*) from
      reel_private.payment_obligation
      where application_id = ${uuid(app3.applicationId)}
        and status = 'refunded'`), '4');
  });

const home4 = makePairPlan(soon);
const away4 = makePairPlan(soon);
const {app: app4} = applyAndConsent(
  home4, away4, home4.plan.planId, away4.plan.planId);
check('outside window: personal cancel, only canceller held (decision 2)',
  () => {
    payAll(home4, away4, app4.applicationId);
    assert.equal(internalStatus(app4.applicationId), 'confirmed');
    // Age the confirmation past the 30-minute grace (fixture).
    sql(`update reel_private.application_reservation
         set confirmed_at = clock_timestamp()
               - interval '31 minutes'
         where application_id = ${uuid(app4.applicationId)}`);
    const held = payCancel(home4.b, app4.applicationId);
    assert.equal(held.outcome, 'cancelled_fault_held');
    // The whole meeting cancels; only the canceller is held
    // as the fault candidate, everyone else refunds in full.
    // Three refund dispositions and no payout kind.
    assert.equal(internalStatus(app4.applicationId), 'cancelled');
    assert.equal(refundCount(app4.applicationId, 'requested'),
                 '3');
    assert.equal(scalar(`select count(*) from
      reel_private.payment_obligation
      where application_id = ${uuid(app4.applicationId)}
        and status = 'held'`), '1');
    assert.equal(obligationState(app4.applicationId, home4.b.id),
                 'held');
    assert.equal(scalar(`select status || ':' || reason_code
      || ':' || victim_distribution
      from reel_private.settlement_case
      where application_id = ${uuid(app4.applicationId)}`),
      'held_external_review:personal_cancellation'
      + ':equal_split_victim_team');
    assert.equal(scalar(`select fault_account_id from
      reel_private.settlement_case
      where application_id = ${uuid(app4.applicationId)}`),
      home4.b.id);
    assert.equal(scalar(`select status from
      reel_private.meeting
      where application_id = ${uuid(app4.applicationId)}`),
      'cancelled');
    for (const refund of claimRefunds()) settleRefund(refund);
    assert.equal(scalar(`select count(*) from
      reel_private.payment_obligation
      where application_id = ${uuid(app4.applicationId)}
        and status = 'refunded'`), '3');
    assert.equal(obligationState(app4.applicationId, home4.b.id),
                 'held');
    assert.equal(scalar(`select count(*) from
      reel_private.settlement_line l
      join reel_private.settlement_case c
        on c.id = l.settlement_case_id
      where c.application_id = ${uuid(app4.applicationId)}
        and l.kind = 'refund' and l.amount_krw = 10000`), '3');
    assert.equal(scalar(`select victim_team_id from reel_private.settlement_case
      where application_id = ${uuid(app4.applicationId)}`), away4.teamId);
    assert.equal(bool(`select exists (
      select 1 from pg_constraint
      where conname = 'settlement_line_kind_check'
        and pg_get_constraintdef(oid) like '%victim%')`), false);
  });

check('payment_pending cancel refunds paid in full', () => {
  const home5 = makePairPlan();
  const away5 = makePairPlan();
  const {app: app5} = applyAndConsent(
    home5, away5, home5.plan.planId, away5.plan.planId);
  approve(home5.a, app5.applicationId);
  const cancelled = payCancel(away5.a, app5.applicationId);
  assert.equal(cancelled.outcome, 'cancelled_full_refund');
  assert.equal(internalStatus(app5.applicationId), 'withdrawn');
  assert.equal(obligationState(app5.applicationId, home5.a.id),
               'refund_pending');
  assert.equal(obligationState(app5.applicationId, home5.b.id),
               'expired');
  for (const refund of claimRefunds()) settleRefund(refund);
  assert.equal(obligationState(app5.applicationId, home5.a.id),
               'refunded');
});

check('late success of failed attempt and approval of unknown retry', () => {
  const left = makePairPlan();
  const right = makePairPlan();
  const {app} = applyAndConsent(left, right, left.plan.planId, right.plan.planId);
  const first = intentCreate(left.a, app.applicationId);
  ingest('payment.failed', {intentId: first.intentId, failureCode: 'card_declined'});
  const retry = intentCreate(left.a, app.applicationId);
  ingest('payment.unknown', {intentId: retry.intentId});
  const approveAttempt = intent => ingest('payment.approved', {
    intentId: intent.intentId, providerPaymentRef: 'fake-pay-' + randomUUID(),
    amountKrw: 10000, currency: 'KRW', approvedAt: new Date().toISOString(),
  });
  assert.equal(approveAttempt(first).resultCode, 'obligation_paid');
  assert.equal(payStatus(left.a, app.applicationId).myIntent.status, 'unknown');
  assert.equal(approveAttempt(retry).resultCode, 'duplicate_approval_refund_created');
  const status = payStatus(left.a, app.applicationId);
  assert.equal(status.myObligation.status, 'paid');
  assert.equal(status.myIntent.status, 'succeeded');
  assert.equal(status.myIntent.failureCode, null);
  assert.equal(refundCount(app.applicationId, 'requested'), '1');
  const duplicate = claimRefunds(1)[0];
  assert.equal(duplicate.reasonCode, 'duplicate_approval');
  assert.equal(settleRefund(duplicate).resultCode, 'refund_succeeded');
  assert.equal(obligationState(app.applicationId, left.a.id), 'paid');
  assert.equal(approveAttempt(retry).resultCode, 'duplicate_approval_refund_created');
  const permanent = claimRefunds(1)[0];
  assert.equal(settleRefund(permanent, 'failed').resultCode, 'refund_failed');
  assert.equal(scalar(`select count(*) from reel_private.reconciliation_case
    where status = 'open' and dedupe_key = 'refund-permanent:' || ${uuid(permanent.refundId)}::text`), '1');
  assert.equal(claimRefunds().some(r => r.providerPaymentId === permanent.providerPaymentId), false);
});

check('grants: ingest/claim service-only, intent auth-only', () => {
  const priv = (role, fn) => bool(
    `select has_function_privilege('${role}', '${fn}', 'EXECUTE')`);
  assert.equal(priv('authenticated',
    'public.payment_intent_create(uuid,uuid)'), true);
  assert.equal(priv('authenticated',
    'public.payment_provider_event_ingest(text,text,text,jsonb)'),
    false);
  assert.equal(priv('authenticated',
    'public.payment_refund_claim(integer,text,integer)'), false);
  assert.equal(priv('service_role',
    'public.payment_provider_event_ingest(text,text,text,jsonb)'),
    true);
  assert.equal(priv('service_role',
    'public.payment_intent_create(uuid,uuid)'), false);
  assert.equal(priv('anon', 'public.payment_status(uuid)'), false);
  assert.equal(bool(`select has_table_privilege(
    'authenticated', 'reel_private.payment_obligation',
    'SELECT')`), false);
});

console.log(`payment-db PASS (${passed} checks)`);
