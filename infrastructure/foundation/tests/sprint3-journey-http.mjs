// Local Auth, Edge, PostgREST and the fake ledger. Only the synthetic
// meeting clock and read-only financial assertions use SQL.
import assert from 'node:assert/strict';
import {key, ok, rawRequest, request, rpc, sql} from './sprint1-http.mjs';
import {runMeetingJourney} from './sprint2-journey-http.mjs';
import {fixturePNG} from './png-fixture.mjs';

const hour = 3600000;
const call = async (actor, name, body = {}) => ok(await rpc(actor, name, body), name);
const write = (actor, name, body) => call(actor, name, {...body, p_idempotency_key: key()});
const inbox = async actor => (await call(actor, 'formation_inbox_list', {p_limit: 100})).events;

async function restart(actor) {
  const login = await rawRequest('/auth/v1/token?grant_type=password', null, actor.credentials);
  assert.equal(login.status, 200);
  const session = await login.json();
  return {token: session.access_token, refresh: session.refresh_token};
}

async function retain(actors, group) {
  assert.equal(group.status, 'retention_voting');
  for (const actor of actors) {
    group = await write(actor, 'group_retention_vote', {
      p_group_id: group.groupId, p_meeting_id: group.retentionMeetingId, p_decision: 'retain',
    });
  }
  assert.equal(group.status, 'retained');
  return group;
}

async function propose(actors, group, waiver) {
  // Leave the previous round's reservation window intact when advancing
  // the synthetic meeting clock. The next round must not overlap it.
  const starts = Date.now() + (waiver ? 48 : 96) * hour;
  const proposal = await write(actors[0], 'reunion_propose', {
    p_group_id: group.groupId, p_starts_at: new Date(starts).toISOString(),
    p_ends_at: new Date(starts + 2 * hour).toISOString(), p_region_code: '마포구',
    p_anywhere: false, p_activity_codes: ['coffee'], p_waiver_requested: waiver,
  });
  const anchor = {p_proposal_id: proposal.proposalId};
  for (const actor of actors.slice(1)) {
    await write(actor, 'reunion_consent_decide', {
      ...anchor, p_decision: 'consent', p_consent_waiver: waiver, p_terms_digest: proposal.termsDigest,
    });
  }
  return anchor;
}

async function pay({actors, anchor, group, outsider, provider, service}) {
  const status = actor => call(actor, 'reunion_payment_status', anchor);
  assert.equal((await status(actors[0])).status, 'payment_pending');
  const needed = (await inbox(actors[0])).find(e =>
    e.eventType === 'payment.needed' && e.destinationId === anchor.p_proposal_id);
  assert.equal(needed?.destinationKind, 'reunion');
  // The original .035 stored kind remains usable for authorization and mark-read.
  assert.equal(sql('select destination_kind from reel_private.local_inbox where event_id=$1::uuid',
    [needed.eventId]), 'payment');
  assert.equal((await call(actors[0], 'formation_inbox_mark_read', {p_event_id: needed.eventId})).read, true);
  assert.ok((await inbox(actors[0])).find(e => e.eventId === needed.eventId)?.readAt);
  const retry = {...anchor, p_idempotency_key: key()};
  const lost = await rpc(actors[0], 'reunion_payment_intent_create', retry);
  assert.equal(lost.status, 200);
  await lost.body?.cancel();
  // The fake provider can confirm a committed intent while its client is offline.
  const committed = await status(actors[0]);
  const first = {...committed.myIntent, obligationId: committed.myObligation.obligationId,
    amountKrw: committed.amountKrw, currency: committed.currency};
  assert.equal((await status(actors[1])).myIntent, null);
  for (const actor of actors) {
    const intent = actor === actors[0] ? first : await write(actor, 'reunion_payment_intent_create', anchor);
    assert.equal(intent.amountKrw, 10000);
    const {providerRef} = await provider.createIntent({
      obligationId: intent.obligationId, idempotencyKey: intent.intentId,
      amountKrw: intent.amountKrw, currency: intent.currency,
    });
    provider.bindIntent(providerRef, intent.intentId);
    const event = provider.paymentEvent(providerRef);
    const body = {p_provider: event.provider, p_event_id: event.eventId,
      p_event_type: event.eventType, p_payload: event.payload};
    for (const duplicate of [false, true]) {
      const result = await ok(await service('payment_provider_event_ingest', body), 'approval');
      assert.equal(result.duplicate, duplicate);
    }
  }
  assert.equal((await status(actors[0])).paidCount, 4);
  const groupAnchor = {p_group_id: group.groupId};
  assert.equal((await write(actors[0], 'group_leave', groupAnchor)).status, 'dissolved');
  for (const actor of actors) {
    const history = await call(actor, 'reunion_list', groupAnchor);
    const confirmed = history.proposals.find(p => p.proposalId === anchor.p_proposal_id);
    assert.equal(confirmed.status, 'confirmed');
    assert.ok(confirmed.meetingId);
    assert.equal((await call(actor, 'reunion_get', anchor)).meetingId, confirmed.meetingId);
    assert.equal((await call(actor, 'meeting_status', {p_application_id: anchor.p_proposal_id})).status, 'confirmed');
    assert.equal((await status(actor)).myObligation.status, 'paid');
  }
  if (process.env.REEL_SPRINT3_SIMULATORS === '1') {
    const {relaunch} = await import('./sprint3-simulator.mjs');
    await relaunch();
  }
  const switched = await restart(outsider);
  const forbidden = await rpc(switched, 'reunion_payment_intent_create', retry);
  const missing = await rpc(switched, 'reunion_payment_intent_create', {...retry, p_proposal_id: key()});
  assert.equal(forbidden.status, 404);
  assert.deepEqual(await forbidden.json(), await missing.json());
  assert.ok(!(await inbox(switched)).some(e => e.destinationId === anchor.p_proposal_id));
  // Subsequent actions, including Swift cancellation, must use the
  // relaunched session, not the pre-reboot token on the original actor.
  const reopened = actors[0];
  Object.assign(reopened, await restart(reopened));
  const restored = await call(reopened, 'reunion_payment_intent_create', retry);
  assert.equal(restored.intentId, (await status(reopened)).myIntent.intentId);
  assert.equal(restored.intentId, first.intentId);
  assert.equal(restored.obligationId, first.obligationId);
  assert.equal((await rpc(reopened, 'reunion_payment_intent_create', {
    ...anchor, p_idempotency_key: key(),
  })).status, 409);
  assert.equal((await status(reopened)).status, 'confirmed');
  console.log('PASS sprint3-http lost response, four approvals, leave, relaunch, account isolation and exact replay');
}

async function finish(actors, anchor, worker, waiver, beforeAttendance) {
  const [A, B, C, D] = actors;
  const id = anchor.p_proposal_id;
  const meeting = {p_application_id: id};
  const send = (actor, name, args) => write(actor, name, {...meeting, ...args});
  const venue = {p_latitude: 37.5665, p_longitude: 126.978};
  assert.equal((await call(A, 'meeting_status', meeting)).reunionProposalId, id);
  await send(A, 'meeting_venue_set', {...venue, p_label: '광화문역'});
  const sent = await send(A, 'meeting_question_send', {p_recipient_slot: 'a', p_body: '주말에는 뭐 하세요?'});
  assert.ok((await inbox(C)).some(e => e.eventType === 'question.received' && e.destinationId === id));
  await send(C, 'meeting_answer_send', {p_question_id: sent.question.questionId,
    p_answer_kind: 'text', p_body: '등산이요', p_media_ref: null});
  const photo = await send(A, 'meeting_question_send', {p_recipient_slot: 'b', p_body: '오늘은 어디였어요?'});
  const questionId = photo.question.questionId;
  const media = await send(D, 'answer_media_reserve', {p_question_id: questionId});
  const path = '/functions/v1/answer-media?' + new URLSearchParams({
    applicationId: id, questionId, mediaId: media.mediaId,
  });
  const read = actor => request(actor, path, undefined, 'GET');
  assert.equal((await request(D, path, fixturePNG(), 'POST', 'image/png')).status, 200);
  await send(D, 'meeting_answer_send', {p_question_id: questionId,
    p_answer_kind: 'daily_share', p_body: '한강 산책', p_media_ref: media.mediaRef});
  const visible = await read(A);
  assert.equal(visible.headers.get('cache-control'), 'private, no-store');
  assert.ok(Buffer.from(await visible.arrayBuffer()).equals(fixturePNG()));
  assert.equal((await read(B)).status, 404);
  sql(`update reel_private.meeting set starts_at = now() - interval '10 minutes',
    chat_opens_at = now() - interval '1 hour' where reunion_proposal_id = $1::uuid`, [id]);
  await send(A, 'meeting_chat_send', {p_body: '광화문에서 봐요'});
  assert.equal((await call(C, 'meeting_chat_list', {...meeting, p_limit: 10})).messages.length, 1);
  if (beforeAttendance) {
    await beforeAttendance();
    for (const actor of [A, D]) assert.equal((await read(actor)).status, 404);
  }
  for (const actor of actors) {
    const result = await send(actor, 'meeting_checkin', {...venue, p_accuracy_m: 10});
    assert.equal(result.checkinResult, 'within_radius');
  }
  sql(`update reel_private.meeting set starts_at = now() - interval '3 hours',
    ends_at = now() - interval '1 hour', chat_opens_at = now() - interval '9 hours',
    chat_closes_at = now() - interval '1 hour' where reunion_proposal_id = $1::uuid`, [id]);
  const runs = await Promise.all([worker(), worker()]);
  assert.equal(runs.reduce((sum, run) => sum + run.group.reunionCompleted, 0), 1);
  assert.equal(runs.reduce((sum, run) => sum + run.refund.succeeded, 0), waiver ? 0 : 4);
  const again = await worker();
  assert.equal(again.group.reunionCompleted, 0);
  assert.equal(again.backlog.reunionMeetings, 0);
  for (const actor of actors) {
    const payment = await call(actor, 'reunion_payment_status', anchor);
    assert.equal(payment.myObligation.status, waiver ? 'waived' : 'refunded');
    const events = (await inbox(actor)).filter(e => e.destinationId === id);
    assert.equal(events.filter(e => e.eventType === 'refund.completed').length, waiver ? 0 : 1);
    assert.ok(!events.some(e => e.eventType === 'payment.needed'));
    for (const event of events.filter(e => /^(refund|settlement|question|answer|venue)\./.test(e.eventType))) {
      assert.equal(event.destinationKind, 'reunion');
    }
  }
  for (const table of ['payment_intent', 'provider_payment', 'payment_refund']) {
    assert.equal(sql(`select count(*) from reel_private.${table} t
      join reel_private.payment_obligation o on o.id = t.obligation_id
      where o.reunion_proposal_id = $1::uuid`, [id]), waiver ? '0' : '4');
  }
  console.log('PASS sprint3-http ' + (waiver ? 'waived' : 'paid') + ' reunion, attendance and settlement');
}

function checkAnchors(application, proposal) {
  for (const table of ['application_reservation', 'participant_reservation',
    'payment_obligation', 'meeting', 'settlement_case']) {
    const rows = 'reel_private.' + table + ' where reunion_proposal_id = $1::uuid';
    assert.ok(Number(sql('select count(*) from ' + rows, [proposal])) > 0, table);
    for (const [change, params] of [
      ['reunion_proposal_id = null', [proposal]],
      ['application_id = $2::uuid', [proposal, application]],
    ]) {
      const update = 'update reel_private.' + table + ' set ' + change +
        ' where reunion_proposal_id = $1::uuid';
      assert.throws(() => sql('begin; ' + update, params), /SQLSTATE=23514/, table);
    }
  }
  console.log('PASS sprint3-http both and neither anchor rejected on five tables');
}

await runMeetingJourney(async ({A, B, C, D, appId, worker, provider, service, outsider}) => {
  const actors = [A, B, C, D];
  const app = {p_application_id: appId};
  // Advance the synthetic attendance evidence past the 30-minute interest gate.
  sql(`update reel_private.meeting_participant set attended_at = now() - interval '31 minutes'
    where meeting_id = (select id from reel_private.meeting where application_id = $1::uuid)`, [appId]);
  const interest = (actor, slot) => write(actor, 'meeting_interest_send', {...app, p_recipient_slot: slot});
  await interest(A, 'b');
  assert.equal((await interest(D, 'a')).mutual, true);
  const after = await write(A, 'meeting_after_request', {...app, p_recipient_slot: 'b'});
  const accepted = await write(D, 'meeting_after_decide', {
    ...app, p_after_request_id: after.afterRequestId, p_decision: 'accept',
  });
  const friend = {p_friendship_id: accepted.friendshipId};
  assert.equal((await call(A, 'friendship_detail', friend)).friendship.status, 'active');
  console.log('PASS sprint3-http mutual interest, after and friendship');

  let group = await retain(actors, await call(A, 'group_for_application', app));
  const waived = await propose(actors, group, true);
  assert.equal((await call(A, 'reunion_payment_status', waived)).status, 'confirmed');
  await finish(actors, waived, worker, true);
  group = await retain(actors, await call(A, 'group_get', {p_group_id: group.groupId}));
  const paid = await propose(actors, group, false);
  await pay({actors, anchor: paid, group, outsider, provider, service});
  if (process.env.REEL_SPRINT3_CANCEL === '1') {
    const result = await write(A, 'reunion_payment_cancel', paid);
    assert.equal(result.payment.status, 'cancelled');
    const run = await worker();
    assert.equal(run.refund.succeeded, 4);
    assert.equal((await worker()).refund.succeeded, 0);
    for (const actor of actors) {
      assert.equal((await call(actor, 'reunion_payment_status', paid)).myObligation.status, 'refunded');
      assert.equal((await call(actor, 'meeting_status', {p_application_id: paid.p_proposal_id})).status, 'cancelled');
      const events = (await inbox(actor)).filter(e =>
        e.destinationId === paid.p_proposal_id && e.eventType === 'refund.completed');
      assert.equal(events.length, 1);
      assert.equal(events[0].destinationKind, 'reunion');
    }
    console.log('PASS sprint3-http cancel after recovery, four refunds and retained history');
    return;
  }
  await finish(actors, paid, worker, false, async () => {
    assert.equal((await write(A, 'friendship_block', friend)).blocked, true);
    assert.equal((await rpc(D, 'friendship_detail', friend)).status, 404);
    assert.equal((await call(C, 'group_get', {p_group_id: group.groupId})).status, 'dissolved');
    const meeting = {p_application_id: paid.p_proposal_id};
    assert.equal((await call(B, 'meeting_status', meeting)).status, 'confirmed');
    assert.equal((await rpc(A, 'meeting_chat_send', {
      ...meeting, p_body: '차단 후 발신', p_idempotency_key: key(),
    })).status, 409);
  });
  console.log('PASS sprint3-http group dissolved, confirmed meeting and settlement preserved');
  checkAnchors(appId, paid.p_proposal_id);
});
console.log('Sprint 3 HTTP Auth/PostgREST/Edge/Fake/Worker PASS');
