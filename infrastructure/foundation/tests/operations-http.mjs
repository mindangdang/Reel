// Local GoTrue + PostgREST. All credentials and the TOTP seed stay in memory.
import assert from 'node:assert/strict';
import {execFileSync} from 'node:child_process';
import {createHmac, randomUUID} from 'node:crypto';
import {changeOperator, consoleRead, financeOperation} from '../operations.ts';
import {FakePaymentProvider} from '../payment-provider.ts';
import {runRefundWorkerOnce} from '../payment-refund-worker.ts';
import {workerTransport} from '../worker-transport.mjs';

const url = 'http://127.0.0.1:55321';
const config = JSON.parse(execFileSync('npm', [
  'exec', '--offline', '--package=supabase@3.5.0', '--', 'supabase',
  '--workdir', process.cwd(), 'status', '-o', 'json',
], {encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore']}));
assert.equal(config.API_URL, url);
const publicKey = config.PUBLISHABLE_KEY ?? config.ANON_KEY;
const serviceKey = config.SERVICE_ROLE_KEY;
assert.ok(publicKey && serviceKey);

async function post(path, token, body, key = publicKey) {
  return fetch(url + path, {
    method: 'POST', redirect: 'error', signal: AbortSignal.timeout(10000),
    headers: {apikey: key, authorization: 'Bearer ' + token, 'content-type': 'application/json'},
    body: JSON.stringify(body),
  });
}

async function auth(path, token, body, key) {
  const response = await post('/auth/v1/' + path, token, body, key);
  if (!response.ok) {
    const code = (await response.json()).error_code;
    throw new Error('Auth HTTP ' + response.status + ' ' + (/^[a-z_]+$/.test(code) ? code : 'unknown'));
  }
  if (path !== 'logout') return response.json();
}

async function signIn() {
  const credentials = {email: 'synthetic-' + randomUUID() + '@example.invalid', password: randomUUID()};
  await auth('admin/users', serviceKey, {...credentials, email_confirm: true}, serviceKey);
  const session = await auth('token?grant_type=password', publicKey, credentials);
  return {id: session.user.id, token: session.access_token};
}

function totp(seed) {
  const alphabet = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';
  const bits = Array.from(seed, c => alphabet.indexOf(c).toString(2).padStart(5, '0')).join('');
  const secret = Buffer.from(bits.match(/.{8}/g).map(byte => parseInt(byte, 2)));
  const counter = Buffer.alloc(8);
  counter.writeBigUInt64BE(BigInt(Math.floor(Date.now() / 30000)));
  const hash = createHmac('sha1', secret).update(counter).digest();
  const number = hash.readUInt32BE(hash[19] & 15) & 0x7fffffff;
  return String(number % 1000000).padStart(6, '0');
}

async function elevate(user) {
  const factor = await auth('factors', user.token, {factor_type: 'totp'});
  const path = 'factors/' + factor.id;
  const challenge = await auth(path + '/challenge', user.token, {});
  const verified = await auth(path + '/verify', user.token, {
    challenge_id: challenge.id, code: totp(factor.totp.secret),
  });
  return verified.access_token;
}

function sql(statement) {
  return execFileSync('psql', ['-X', '-h', '127.0.0.1', '-p', '55322', '-U', 'postgres',
    '-d', 'postgres', '-v', 'ON_ERROR_STOP=1', '-qAt'], {
    env: {PATH: process.env.PATH, PGPASSWORD: 'postgres', PGSSLMODE: 'disable'},
    input: statement, encoding: 'utf8', stdio: ['pipe', 'pipe', 'ignore'],
  }).trim();
}

const manager = await signIn();
const ordinary = await signIn();
const target = await signIn();
const enroll = (user, admin) => sql(
  "select reel_private.operator_enroll('" + user.id + "', " + admin + ", gen_random_uuid());");
enroll(manager, true);
const request = {
  action: 'registry.suspend', targetId: enroll(target, false), expectedRevision: 0,
  role: null, reasonCode: 'access_suspended', idempotencyKey: randomUUID(),
};
const change = token => changeOperator({url, publicKey, serviceKey}, token, request);
await assert.rejects(change(manager.token), /FORBIDDEN/);
const token = await elevate(manager);
await assert.rejects(change(manager.token), /FORBIDDEN/);
const ordinaryToken = await elevate(ordinary);
const targetToken = await elevate(target);
await assert.rejects(change(ordinaryToken), /FORBIDDEN/);
await assert.rejects(change(targetToken), /FORBIDDEN/);
const proofPath = '/rest/v1/rpc/operator_session_proof';
const mutationPath = '/rest/v1/rpc/ops_operator_change';
for (const action of ['settlement.view', 'settlement.review', 'reconciliation.view',
  'reconciliation.resolve', 'refund.record']) {
  for (const bearer of [token, ordinaryToken, targetToken]) {
    const denied = await post(proofPath, bearer, {p_request: {action, targetId: randomUUID()}});
    assert.equal(denied.status, 403);
  }
}
const proofRequest = {p_request: request};
const mutation = {p_proof: randomUUID(), p_request: request};
assert.equal((await post(proofPath, serviceKey, proofRequest, serviceKey)).status, 403);
assert.equal((await post(mutationPath, token, mutation)).status, 403);
assert.equal((await post(mutationPath, serviceKey, mutation, serviceKey)).status, 403);
const claims = JSON.parse(Buffer.from(token.split('.')[1], 'base64url'));
const forged = token.split('.');
forged[1] = Buffer.from(JSON.stringify({...claims, sub: ordinary.id})).toString('base64url');
assert.equal((await post(proofPath, forged.join('.'), proofRequest)).status, 401);
const result = {result: 'applied', revision: 1};
assert.deepEqual(await change(token), result);
assert.deepEqual(await change(token), result);
await assert.rejects(changeOperator({url, publicKey, serviceKey}, token,
  {...request, expectedRevision: 1}), /IDEMPOTENCY_CONFLICT/);
await assert.rejects(changeOperator({url, publicKey, serviceKey}, token,
  {...request, idempotencyKey: randomUUID()}), /STATE_CONFLICT/);
assert.equal(sql("select count(*) from reel_private.audit_log where target_id='" +
  request.targetId + "' and action='registry.suspend';"), '1');
assert.equal((await post('/rest/v1/rpc/meeting_settlement_review', serviceKey, {
  p_application_id: randomUUID(), p_account_id: randomUUID(), p_verdict: 'attended',
}, serviceKey)).status, 404);
assert.equal((await post('/rest/v1/rpc/payment_reconciliation_open', serviceKey,
  {p_limit: 1}, serviceKey)).status, 404);
const financePath = '/rest/v1/rpc/ops_finance';
const transport = {url, publicKey, serviceKey};
const run = (actor, body) => financeOperation(transport, actor.jwt, body);
const list = action => ({action, operation: 'list', afterId: null});
const financeList = list('reconciliation.view');
const reviewList = list('settlement.view');
const view = (action, targetId, expectedRevision) => ({
  action, operation: 'detail', targetId, expectedRevision, participantId: null,
  reasonCode: 'case_viewed', idempotencyKey: randomUUID(),
});
const decision = (detail, operation, reasonCode, participantId = null) => ({
  action: operation === 'resolve' ? 'reconciliation.resolve' : 'settlement.review',
  operation, reasonCode, participantId, targetId: detail.targetId,
  expectedRevision: detail.revision, idempotencyKey: randomUUID(),
});
const grant = (targetId, role, expectedRevision = 0) => ({
  action: 'registry.grant', targetId, role, expectedRevision,
  reasonCode: 'access_granted', idempotencyKey: randomUUID(),
});
async function operator(role) {
  const user = await signIn();
  const id = enroll(user, false);
  const jwt = await elevate(user);
  await changeOperator(transport, token, grant(id, role));
  return {id, jwt, user};
}
const revision = (table, where) => {
  const row = sql(`select id,revision from reel_private.${table} where ${where} order by created_at desc limit 1`);
  assert.ok(row, 'missing synthetic ' + table + ' fixture');
  const [id, rev] = row.split('|');
  return [id, Number(rev)];
};
const issue = async (actor, body) => {
  const response = await post(proofPath, actor.jwt, {p_request: body});
  assert.equal(response.status, 200);
  return response.json();
};
const execute = (proof, body) => post(financePath, serviceKey,
  {p_proof: proof, p_request: body}, serviceKey);
const auditCount = body => sql(`select count(*) from reel_private.audit_log
  where idempotency_key='${body.idempotencyKey}'`);
const permissions = "role_name in ('settlement_reviewer','finance_reconciler')";
assert.equal(sql('select count(*) from reel_private.operator_permission'), '0');
sql(`insert into reel_private.operator_permission values
  ('settlement_reviewer','settlement.view'),('settlement_reviewer','settlement.review'),
  ('finance_reconciler','reconciliation.view'),('finance_reconciler','reconciliation.resolve')`);
try {
  const finance = await operator('finance_reconciler');
  const first = await operator('settlement_reviewer');
  const second = await operator('settlement_reviewer');
  for (const actor of [{jwt: ordinaryToken}, {jwt: token}, {jwt: finance.user.token}, first]) {
    await assert.rejects(run(actor, financeList), /FORBIDDEN/);
  }
  await assert.rejects(run(finance, reviewList), /FORBIDDEN/);
  await assert.rejects(changeOperator(transport, token,
    grant(finance.id, 'settlement_reviewer', 1)), /STATE_CONFLICT/);
  assert.equal((await post(financePath, finance.jwt, {p_request: financeList, p_proof: randomUUID()})).status, 403);
  assert.equal((await execute(randomUUID(), financeList)).status, 403);
  const proof = await issue(finance, financeList);
  assert.equal((await execute(proof, reviewList)).status, 403);
  assert.equal((await execute(proof, financeList)).status, 200);
  assert.equal((await execute(proof, financeList)).status, 403);
  const queue = await run(finance, financeList);
  assert.ok(queue.items.length > 0 && queue.items.length <= 50);
  for (const item of queue.items) {
    assert.deepEqual(Object.keys(item).sort(),
      ['actions','ageSeconds','cause','createdAt','revision','status','targetId']);
  }
  const refund = view(financeList.action, ...revision('reconciliation_case',
    "kind='refund_unknown_escalation' and status='open' and reel_private.reconciliation_verified(reconciliation_case)"));
  const detail = await run(finance, refund);
  assert.deepEqual(detail.actions, ['resolve']);
  assert.equal(auditCount(refund), '1');
  await assert.rejects(run(finance, refund), /IDEMPOTENCY_CONFLICT/);
  const resolve = decision(detail, 'resolve', 'pg_match');
  const resolved = await run(finance, resolve);
  assert.deepEqual(await run(finance, resolve), resolved);
  assert.equal(auditCount(resolve), '1');
  const history = {action: 'reconciliation.view', operation: 'reconciliation_history', afterId: null};
  const page = await consoleRead(transport, finance.jwt, history);
  assert.ok(page.items.some(item => item.targetId === detail.targetId && item.status === 'resolved'));
  assert.ok(page.items.every(item => !('actions' in item)));
  await assert.rejects(run(finance, {...resolve, reasonCode: 'overdue_acknowledged'}), /IDEMPOTENCY_CONFLICT/);
  await assert.rejects(run(finance, {...resolve, idempotencyKey: randomUUID()}), /STATE_CONFLICT/);
  for (const where of ["kind='amount_mismatch'", "dedupe_key like 'refund-permanent:%'"]) {
    const pending = await run(finance, view(financeList.action, ...revision('reconciliation_case', where)));
    assert.deepEqual(pending.actions, []);
    await assert.rejects(run(finance, decision(pending, 'resolve', 'pg_match')), /STATE_CONFLICT/);
  }
  await assert.rejects(run(finance, {...resolve, paid: true}), /VALIDATION_FAILED/);
  console.log('PASS S4-B2 HTTP: proof binding, least privilege, verified resolution, replay and manual holds');

  const [caseId, rev] = revision('settlement_case',
    "status='held_external_review' and application_id is not null" +
    " and review_deadline_at < now() and review_deadline_at >= now() - interval '36 hours'" +
    ' and overdue_acknowledged_at is null');
  const read = (actor, version) => run(actor, view(reviewList.action, caseId, version));
  const overdue = await read(first, rev);
  assert.equal(overdue.status, 'overdue');
  assert.ok(overdue.actions.includes('acknowledge_overdue'));
  assert.ok(overdue.participants.some(p => p.adjudications.some(a => a.status === 'disputed')));
  assert.doesNotMatch(JSON.stringify([detail, overdue]),
    /synthetic-dispute|providerPaymentRef|providerRefundRef|accountId|latitude|longitude|statement|payload|secret/i);
  const [fault, excused, attended] = overdue.participants.filter(p => p.canReview);
  assert.ok(attended);
  const ack = await run(first, decision(overdue, 'acknowledge_overdue', 'overdue_acknowledged'));
  const current = await read(first, ack.revision);
  assert.equal(current.status, 'overdue_acknowledged');
  const propose = decision(current, 'review', 'fault_evidence', fault.participantId);
  const proposed = await run(first, propose);
  assert.equal(proposed.result, 'proposed');
  const confirmation = {...propose, expectedRevision: proposed.revision, idempotencyKey: randomUUID()};
  await assert.rejects(run(first, confirmation), /FORBIDDEN/);
  await assert.rejects(run(second, propose), /STATE_CONFLICT/);
  const pending = await read(second, proposed.revision);
  assert.ok(pending.participants.find(p => p.participantId === fault.participantId).canConfirmFault);
  const confirmed = await run(second, confirmation);
  assert.equal(confirmed.result, 'applied');
  assert.deepEqual(await run(second, confirmation), confirmed);
  await assert.rejects(run(first, {...confirmation, idempotencyKey: randomUUID(),
    expectedRevision: confirmed.revision, reasonCode: 'attendance_confirmed'}), /STATE_CONFLICT/);

  const review = {...confirmation, expectedRevision: confirmed.revision, idempotencyKey: randomUUID(),
    participantId: excused.participantId, reasonCode: 'excusing_evidence'};
  const state = () => sql(`select s.revision, count(r.id) from reel_private.settlement_case s
    join reel_private.payment_obligation o on o.application_reservation_id=s.application_reservation_id
    left join reel_private.payment_refund r on r.obligation_id=o.id where s.id='${caseId}' group by s.id`);
  const before = state();
  const rollbackProof = await issue(first, review);
  sql(`create function reel_private.test_finance_failure() returns trigger language plpgsql
    as $$begin raise sqlstate 'P0001'; end$$;
    create trigger test_finance_failure before insert on reel_private.audit_log
    for each row execute function reel_private.test_finance_failure()`);
  try {
    assert.equal((await execute(rollbackProof, review)).ok, false);
    assert.equal(state(), before);
    assert.equal(auditCount(review), '0');
  } finally {
    sql('drop trigger test_finance_failure on reel_private.audit_log; drop function reel_private.test_finance_failure()');
  }
  const race = await Promise.allSettled([execute(rollbackProof, review).then(async response => {
    if (response.ok) return response.json();
    throw new Error((await response.json()).message);
  }), run(second, {...review, idempotencyKey: randomUUID()})]);
  assert.equal(race.filter(r => r.status === 'fulfilled').length, 1);
  assert.match(race.find(r => r.status === 'rejected').reason.message, /STATE_CONFLICT/);
  const winner = race.find(r => r.status === 'fulfilled').value;
  assert.equal(state(), winner.revision + '|1');
  const next = {...review, participantId: attended.participantId, reasonCode: 'attendance_confirmed',
    idempotencyKey: randomUUID(), expectedRevision: winner.revision};
  const {rpc} = workerTransport(url, serviceKey);
  const claim = async () => (await rpc('payment_refund_claim',
    {p_limit: 500, p_worker_id: 'synthetic-b2', p_lease_seconds: 60})).refunds;
  const firstClaim = await claim();
  await assert.rejects(run(first, next), /STATE_CONFLICT/);
  const refundId = sql(`select r.id from reel_private.payment_refund r
    join reel_private.payment_obligation o on o.id=r.obligation_id
    join reel_private.settlement_case s on s.application_reservation_id=o.application_reservation_id
    where s.id='${caseId}'`);
  const lost = firstClaim.find(r => r.refundId === refundId);
  assert.ok(lost);
  const provider = new FakePaymentProvider();
  await provider.refund(lost);
  provider.refund = async () => { throw new Error('duplicate submission'); };
  sql(`update reel_private.payment_refund set claimed_until=now()-interval '1 second' where id='${refundId}'`);
  const recovered = await runRefundWorkerOnce({
    claim: async () => (await claim()).filter(r => r.refundId === refundId),
    ingest: event => rpc('payment_provider_event_ingest', {p_provider: event.provider,
      p_event_id: event.eventId, p_event_type: event.eventType, p_payload: event.payload}),
  }, provider, {workerId: 'synthetic-reclaim'});
  assert.equal(recovered.succeeded, 1);
  assert.equal(recovered.errors, 0);
  assert.equal(sql(`select status from reel_private.payment_refund where id='${refundId}'`), 'succeeded');
  const latest = Number(state().split('|')[0]);
  const finalReview = {...next, expectedRevision: latest};
  const applied = await run(first, finalReview);
  assert.equal(applied.result, 'applied');
  assert.equal(state(), applied.revision + '|2');

  // Paid reunion held settlement: detail, two-person fault review,
  // overdue acknowledge and verified resolution over the reunion anchor.
  // The proposal must not revive after the settlement.review permission
  // is revoked and re-granted, nor after the proposer is suspended.
  const [reunionCaseId, reunionRev] = revision('settlement_case',
    "status='held_external_review' and reunion_proposal_id is not null" +
    ' and review_deadline_at < now() and overdue_acknowledged_at is null');
  const readCase = (actor, id, version) => run(actor, view(reviewList.action, id, version));
  const reunion = await readCase(first, reunionCaseId, reunionRev);
  assert.equal(reunion.status, 'overdue');
  const reunionReviewable = reunion.participants.filter(p => p.canReview);
  assert.equal(reunionReviewable.length, 4);
  const faultProposal = decision(reunion, 'review', 'fault_evidence',
    reunionReviewable[0].participantId);
  const reunionProposed = await run(first, faultProposal);
  assert.equal(reunionProposed.result, 'proposed');
  const reunionPending = await readCase(second, reunionCaseId, reunionProposed.revision);
  const reunionFault = reunionPending.participants
    .find(p => p.participantId === reunionReviewable[0].participantId);
  assert.equal(reunionFault.faultPending, true);
  assert.equal(reunionFault.canConfirmFault, true);
  sql("delete from reel_private.operator_permission where role_name='settlement_reviewer'" +
    " and action='settlement.review'");
  const revokedDetail = await readCase(first, reunionCaseId, reunionProposed.revision);
  assert.equal(revokedDetail.participants
    .find(p => p.participantId === reunionReviewable[0].participantId).faultPending, false);
  sql("insert into reel_private.operator_permission values ('settlement_reviewer','settlement.review')");
  const confirmFault = (version) => ({
    ...faultProposal, expectedRevision: version, idempotencyKey: randomUUID(),
  });
  const reproposed = await run(second, confirmFault(reunionProposed.revision));
  assert.equal(reproposed.result, 'proposed');
  await changeOperator(transport, token, {...grant(second.id, 'settlement_reviewer', 1),
    action: 'registry.suspend', role: null, reasonCode: 'access_suspended'});
  const reproposedAgain = await run(first, confirmFault(reproposed.revision));
  assert.equal(reproposedAgain.result, 'proposed');
  await changeOperator(transport, token, {...grant(second.id, 'settlement_reviewer', 2),
    action: 'registry.activate', role: null, reasonCode: 'access_restored'});
  const reunionConfirmed = await run(second, confirmFault(reproposedAgain.revision));
  assert.equal(reunionConfirmed.result, 'applied');
  let reunionRevision = reunionConfirmed.revision;
  for (const participant of reunionReviewable.slice(1)) {
    const reviewed = await run(first, {
      ...faultProposal, participantId: participant.participantId,
      reasonCode: 'attendance_confirmed', expectedRevision: reunionRevision,
      idempotencyKey: randomUUID(),
    });
    assert.equal(reviewed.result, 'applied');
    reunionRevision = reviewed.revision;
  }
  const reunionAck = await run(first, {
    ...decision(reunion, 'acknowledge_overdue', 'overdue_acknowledged'),
    expectedRevision: reunionRevision,
  });
  assert.equal(reunionAck.result, 'applied');
  const [reunionAlertId, reunionAlertRev] = revision('reconciliation_case',
    "dedupe_key='settlement-review-overdue:" + reunionCaseId + "'");
  const reunionAlert = await run(finance,
    view(financeList.action, reunionAlertId, reunionAlertRev));
  assert.deepEqual(reunionAlert.actions, ['resolve']);
  assert.equal((await run(finance,
    decision(reunionAlert, 'resolve', 'overdue_acknowledged'))).result, 'applied');
  assert.equal(sql(`select count(*) from reel_private.settlement_line
    where settlement_case_id='${reunionCaseId}' and kind='forfeit_record'`), '1');
  assert.equal(sql(`select count(*) from reel_private.settlement_line
    where settlement_case_id='${reunionCaseId}'
      and (kind like '%payout%' or kind like '%victim%')`), '0');
  console.log('PASS S4-B2 HTTP: reunion two-person review, permission/suspension invalidation, overdue resolution');

  // Review-before-acknowledge: every participant is reviewed while the
  // overdue alert is still unacknowledged, closing the settlement case.
  // The alert must stay acknowledgeable and resolvable afterwards (D1).
  const [lateCaseId, lateRev] = revision('settlement_case',
    "status='held_external_review' and application_id is not null" +
    " and review_deadline_at < now() - interval '36 hours' and overdue_acknowledged_at is null");
  const late = await readCase(first, lateCaseId, lateRev);
  assert.equal(late.status, 'overdue');
  assert.equal(late.participants.filter(p => p.canReview).length, 4);
  let lateRevision = late.revision;
  for (const participant of late.participants.filter(p => p.canReview)) {
    const reviewed = await run(first, {
      ...decision(late, 'review', 'attendance_confirmed', participant.participantId),
      expectedRevision: lateRevision, idempotencyKey: randomUUID(),
    });
    assert.equal(reviewed.result, 'applied');
    lateRevision = reviewed.revision;
  }
  assert.equal(sql(`select status from reel_private.settlement_case where id='${lateCaseId}'`),
    'closed');
  const lateClosed = await readCase(first, lateCaseId, lateRevision);
  assert.equal(lateClosed.status, 'overdue');
  assert.ok(lateClosed.actions.includes('acknowledge_overdue'));
  assert.ok(lateClosed.participants.every(p => !p.canConfirmFault && !p.canReview));
  let listed = null;
  let afterId = null;
  for (let page = 0; page < 10 && !listed; page++) {
    const queuePage = await run(first, {...reviewList, afterId});
    listed = queuePage.items.find(item => item.targetId === lateCaseId) ?? null;
    afterId = queuePage.nextAfterId;
    if (!afterId) break;
  }
  assert.ok(listed && listed.actions.includes('acknowledge_overdue'));
  const lateAck = await run(first, {
    ...decision(late, 'acknowledge_overdue', 'overdue_acknowledged'),
    expectedRevision: lateRevision,
  });
  assert.equal(lateAck.result, 'applied');
  const lateAcked = await readCase(first, lateCaseId, lateAck.revision);
  assert.equal(lateAcked.status, 'closed');
  // P7 W2 (.048) Q25: every participant holds exactly one operator
  // verdict, so the closed case offers the one-time re-determination
  // instead of no action. The initial-review flow above is unchanged.
  assert.deepEqual(lateAcked.actions, ['redetermine']);
  assert.ok(lateAcked.participants.every(p => p.canRedetermine
    && p.operatorVerdictCount === 1));
  const [lateAlertId, lateAlertRev] = revision('reconciliation_case',
    "dedupe_key='settlement-review-overdue:" + lateCaseId + "'");
  const lateAlert = await run(finance, view(financeList.action, lateAlertId, lateAlertRev));
  assert.deepEqual(lateAlert.actions, ['resolve']);
  assert.equal((await run(finance,
    decision(lateAlert, 'resolve', 'overdue_acknowledged'))).result, 'applied');
  console.log('PASS S4-B2 HTTP: closed overdue case stays acknowledgeable and resolvable');

  // Unlinked unknown-refund escalations have no verified disposition:
  // they stay open for manual review and cannot be resolved (D6 hold).
  const unknownEvent = 'synthetic-unknown-' + randomUUID();
  sql(`insert into reel_private.reconciliation_case(kind, provider, event_id, dedupe_key)
    values ('refund_unknown_escalation', 'fake', '${unknownEvent}',
      'unknown-refund:fake:${unknownEvent}')`);
  const [unknownId, unknownRev] = revision('reconciliation_case',
    "dedupe_key='unknown-refund:fake:" + unknownEvent + "'");
  const unknown = await run(finance, view(financeList.action, unknownId, unknownRev));
  assert.deepEqual(unknown.actions, []);
  await assert.rejects(run(finance, decision(unknown, 'resolve', 'pg_match')),
    /STATE_CONFLICT/);
  const staleProof = await issue(first, finalReview);
  await changeOperator(transport, token, {...grant(first.id, 'settlement_reviewer', 1),
    action: 'registry.revoke', reasonCode: 'access_revoked'});
  assert.equal((await execute(staleProof, finalReview)).status, 403);
  await assert.rejects(run(first, finalReview), /FORBIDDEN/);
  await auth('logout', second.jwt, {});
  await assert.rejects(run(second, reviewList), /FORBIDDEN/);
  console.log('PASS S4-B2 HTTP: overdue, two reviewers, audit rollback, race, Worker CAS, revocation and logout');
} finally {
  sql('delete from reel_private.operator_permission where ' + permissions);
}

// A still-valid JWT and proof cannot replay a receipt after the real
// Auth session expires between proof issuance and the service call.
const issued = await post(proofPath, token, proofRequest);
assert.equal(issued.status, 200);
const proof = await issued.json();
assert.match(claims.session_id, /^[0-9a-f-]{36}$/);
sql("update auth.sessions set not_after = clock_timestamp() - interval '1 second' " +
  "where id = '" + claims.session_id + "'");
assert.equal((await post(mutationPath, serviceKey,
  {p_proof: proof, p_request: request}, serviceKey)).status, 403);
await assert.rejects(change(token), /FORBIDDEN/);
sql("update auth.sessions set not_after = null where id = '" + claims.session_id + "'");
await auth('logout', token, {});
await assert.rejects(change(token), /FORBIDDEN/);
console.log('PASS S4-B1 HTTP: real MFA, forged JWT, role isolation, replay, expiry and logout');
