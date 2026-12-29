// Run on the disposable local stack. Reuse Sprint 1 Auth/Edge fixtures and
// Sprint 2's synthetic clock. All lifecycle mutations use PostgREST.
import assert from 'node:assert/strict';
import {execFile} from 'node:child_process';
import {promisify} from 'node:util';
import {lookupPaymentEvent} from '../payment-provider.ts';
import {localFakeProvider} from '../local-fake-provider.mjs';
import {admin, base, key, makeAccount, ok, rawRequest, rpc, runJourney, sql}
  from './sprint1-http.mjs';
import {assertRefundLines, shiftMeeting} from './sprint2-fixtures.mjs';

const hour = 3600000;
const provider = localFakeProvider();
const service = (name, body) => rawRequest('/rest/v1/rpc/' + name, admin,
  body, 'POST', 'application/json', admin);
async function error(response, status, message) {
  assert.equal(response.status, status, message);
  const body = await response.json();
  assert.equal(body.code, 'PT' + status);
  assert.equal(body.message, message);
  return body;
}

async function worker() {
  const {stdout} = await promisify(execFile)(process.execPath,
    ['lifecycle-worker-run.mjs', '--once'], {
      env: {PATH: process.env.PATH, SUPABASE_URL: base,
        SUPABASE_SERVICE_ROLE_KEY: admin},
      timeout: 35000,
    });
  const beat = JSON.parse(stdout.trim());
  assert.equal(beat.event, 'lifecycle_heartbeat');
  assert.deepEqual(beat.failures, []);
  assert.equal(beat.meeting.failed, 0);
  assert.equal(beat.group.failed, 0);
  assert.equal(typeof beat.group.busy, 'boolean');
  assert.ok(beat.group.refreshed <= 20 && beat.group.reunionCompleted <= 20);
  assert.ok(Number.isInteger(beat.backlog.groups));
  assert.ok(Number.isInteger(beat.backlog.reunionMeetings));
  assert.equal(beat.refund.errors, 0);
  assert.ok(beat.refund.claimed <= 20);
  assert.ok(Number.isInteger(beat.backlog.overdueReviews));
  return beat;
}

async function meetingJourney({A, B, C, D, appId}, extend) {
  const accounts = [A, B, C, D];
  const app = {p_application_id: appId};
  const call = async (actor, name, body = {}) =>
    ok(await rpc(actor, name, {...app, ...body}), name);
  const write = (actor, name, body) =>
    call(actor, name, {...body, p_idempotency_key: key()});
  const outsider = await makeAccount('Out' + key().slice(0, 6), 'male');
  for (const name of ['payment_status', 'meeting_status']) {
    const missing = await error(await rpc(outsider, name,
      {p_application_id: key()}), 404, 'RESOURCE_NOT_FOUND');
    assert.deepEqual(await error(await rpc(outsider, name, app),
      404, 'RESOURCE_NOT_FOUND'), missing);
  }
  assert.equal((await rawRequest('/rest/v1/rpc/payment_status',
    A.token + 'invalid', app)).status, 401);
  assert.equal((await rpc(A, 'lifecycle_worker_backlog')).status, 403);
  console.log('PASS sprint2-http JWT, existence hiding, business error envelope');

  let firstIntent;
  let count = 0;
  for (const actor of accounts) {
    const input = {p_idempotency_key: key()};
    if (actor === A) {
      // The first request committed, but the client discarded its body.
      const lost = await rpc(A, 'payment_intent_create', {...app, ...input});
      assert.equal(lost.status, 200);
      await lost.body.cancel();
      await error(await rpc(A, 'payment_intent_create',
        {...app, p_idempotency_key: key()}), 409, 'PAYMENT_INTENT_ACTIVE');
    }
    const intent = await call(actor, 'payment_intent_create', input);
    if (actor === A) {
      firstIntent = intent.intentId;
      assert.equal((await call(A, 'payment_status')).myIntent.status, 'created');
      const unknown = await ok(await service('payment_provider_event_ingest', {
        p_provider: 'fake', p_event_id: key(), p_event_type: 'payment.unknown',
        p_payload: {intentId: firstIntent},
      }), 'unknown approval');
      assert.equal(unknown.resultCode, 'intent_unknown');
      assert.equal((await call(A, 'payment_status')).myIntent.status, 'unknown');
      await error(await rpc(A, 'payment_intent_create',
        {...app, p_idempotency_key: key()}), 409, 'PAYMENT_INTENT_ACTIVE');
    }
    assert.equal(intent.amountKrw, 10000);
    assert.equal(intent.currency, 'KRW');
    assert.equal(intent.provider, 'fake');
    await provider.createIntent({
      obligationId: intent.obligationId, idempotencyKey: intent.intentId,
      amountKrw: intent.amountKrw, currency: intent.currency,
    });
    // The provider committed but its response was lost. Recover by the
    // original key without creating a second charge.
    const event = await lookupPaymentEvent(provider, intent.intentId);
    assert.equal(event.eventType, 'payment.approved');
    const providerRef = event.payload.providerPaymentRef;
    provider.bindIntent(providerRef, intent.intentId);
    const body = {p_provider: event.provider, p_event_id: event.eventId,
      p_event_type: event.eventType, p_payload: event.payload};
    const ingest = async () => ok(await service('payment_provider_event_ingest',
      body), 'provider ingest');
    if (actor === A) {
      assert.equal((await rpc(A, 'payment_provider_event_ingest', body)).status, 403);
      const lost = await service('payment_provider_event_ingest', body);
      assert.equal(lost.status, 200);
      await lost.body.cancel();
      assert.equal((await ingest()).duplicate, true);
      const webhook = provider.paymentEvent(providerRef);
      const redelivered = await ok(await service('payment_provider_event_ingest',
        {...body, p_event_id: webhook.eventId, p_payload: webhook.payload}), 'new event for the same charge');
      assert.equal(redelivered.resultCode, 'provider_payment_duplicate');
      for (const outcome of ['failed', 'unknown']) {
        const stale = await ok(await service('payment_provider_event_ingest', {
          p_provider: 'fake', p_event_id: key(), p_event_type: 'payment.' + outcome,
          p_payload: {intentId: firstIntent},
        }), 'stale payment outcome');
        assert.equal(stale.resultCode, 'intent_already_terminal');
      }
      assert.equal((await call(A, 'payment_status')).myIntent.status, 'succeeded');
      await error(await service('payment_provider_event_ingest', {
        ...body, p_payload: {...event.payload, amountKrw: 1},
      }), 422, 'IDEMPOTENCY_KEY_CONFLICT');
    } else {
      assert.equal((await ingest()).duplicate, false);
    }
    count += 1;
    const status = await call(A, 'payment_status');
    assert.equal(status.paidCount, count);
    assert.equal(status.totalCount, 4);
    assert.equal(status.applicationStatus, count === 4 ? 'confirmed' : 'payment_pending');
  }
  for (const actor of accounts) {
    const meeting = await call(actor, 'meeting_status');
    assert.equal(meeting.status, 'confirmed');
    assert.equal(meeting.participants.length, 4);
  }
  await error(await rpc(outsider, 'meeting_status', app), 404, 'RESOURCE_NOT_FOUND');
  console.log('PASS sprint2-http lost responses, duplicate events, four approvals');

  const venue = {p_latitude: 37.5665, p_longitude: 126.978};
  await write(A, 'meeting_venue_set', {...venue, p_label: '광화문역'});
  const sent = await write(A, 'meeting_question_send',
    {p_recipient_slot: 'a', p_body: '주말에는 뭐 하세요?'});
  const answer = await write(C, 'meeting_answer_send', {
    p_question_id: sent.question.questionId, p_answer_kind: 'text',
    p_body: '등산이요', p_media_ref: null,
  });
  assert.equal(answer.question.status, 'answered');
  shiftMeeting(sql, appId, 2 * hour, 5 * hour);
  await write(A, 'meeting_chat_send', {p_body: '광화문에서 봐요'});
  assert.equal((await call(C, 'meeting_chat_list', {p_limit: 10})).messages.length, 1);
  shiftMeeting(sql, appId, -600000, 170 * 60000);
  for (const actor of accounts) {
    const result = await write(actor, 'meeting_checkin', {...venue, p_accuracy_m: 10});
    assert.equal(result.checkinResult, 'within_radius');
  }
  for (const actor of [A, C]) {
    await write(actor, 'meeting_attendance_confirm',
      {p_target_slot: 'a', p_result: 'attended'});
  }
  console.log('PASS sprint2-http venue, question, chat, attendance');

  shiftMeeting(sql, appId, -3 * hour, -60000);
  const runs = await Promise.all([worker(), worker()]);
  assert.equal(runs.reduce((sum, run) => sum + run.meeting.completed, 0), 1);
  assert.equal(runs.reduce((sum, run) => sum + run.refund.succeeded, 0), 4);
  assert.equal((await worker()).refund.claimed, 0);
  for (const actor of accounts) {
    const status = await call(actor, 'meeting_attendance_status');
    assert.equal(status.settlement.myObligationStatus, 'refunded');
    assert.equal((await call(actor, 'payment_status')).myObligation.status, 'refunded');
  }
  assertRefundLines(sql, appId);
  console.log('PASS sprint2-http concurrent workers, replay, four settled refunds');

  // Simulate a second provider charge delivered after completion. A process
  // dies after the fake refund returns but before it can submit the event.
  const late = await ok(await service('payment_provider_event_ingest', {
    p_provider: 'fake', p_event_id: key(), p_event_type: 'payment.approved',
    p_payload: {intentId: firstIntent, providerPaymentRef: 'fake-late-' + key(),
      amountKrw: 10000, currency: 'KRW', approvedAt: new Date().toISOString()},
  }), 'late charge');
  assert.equal(late.resultCode, 'late_approval_refund_created');
  const claim = await ok(await service('payment_refund_claim',
    {p_limit: 1, p_worker_id: 'interrupted', p_lease_seconds: 60}), 'claim');
  const [refund] = claim.refunds;
  assert.equal(refund.reasonCode, 'late_approval');
  const {providerRefundRef} = await provider.refund(refund);
  assert.equal((await provider.getRefund(providerRefundRef)).status, 'succeeded');
  assert.equal((await worker()).refund.claimed, 0);
  // A worker process can take more than a second to start on a loaded
  // host. Advance only the interrupted lease after verifying exclusion.
  assert.equal(sql(`update reel_private.payment_refund
    set claimed_until = clock_timestamp() - interval '1 second'
    where id = $1::uuid and status = 'processing' and claimed_by = 'interrupted'
      and claimed_until > clock_timestamp() returning id`, [refund.refundId]), refund.refundId);
  assert.equal((await worker()).refund.succeeded, 1);
  for (const outcome of ['succeeded', 'unknown', 'failed']) {
    const stale = await ok(await service('payment_provider_event_ingest', {
      p_provider: 'fake', p_event_id: key(), p_event_type: 'refund.' + outcome,
      p_payload: {refundId: refund.refundId, providerRefundRef},
    }), 'redelivered refund outcome');
    assert.equal(stale.resultCode, 'refund_already_succeeded');
  }
  assert.equal(sql(`select count(*) from reel_private.payment_refund
    where id = $1::uuid and status = 'succeeded' and attempts = 2
      and provider_refund_ref = $2`, [refund.refundId, providerRefundRef]), '1');
  assert.equal((await call(A, 'meeting_status')).status, 'completed');
  assert.equal((await call(A, 'payment_status')).myObligation.status, 'refunded');
  assertRefundLines(sql, appId);
  console.log('PASS sprint2-http lease recovery and stable refund reference');
  if (extend) await extend({A, B, C, D, appId, worker, provider, service, outsider});
}

export async function runMeetingJourney(extend) {
  await runJourney(fixture => meetingJourney(fixture, extend));
}

if (import.meta.main) {
  await runMeetingJourney();
  console.log('Sprint 2 HTTP Auth/PostgREST/Edge/Worker PASS');
}
