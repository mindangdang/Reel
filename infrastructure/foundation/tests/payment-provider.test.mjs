// Unit tests for the S2-A fake provider + refund worker driver
// (../payment-provider.ts, ../payment-refund-worker.ts). The
// domain transitions themselves are covered against a real
// database by payment-db.mjs; here the port contract is pinned:
// idempotent createIntent/refund, fault injection, event
// payloads, and worker outcome accounting.
import {test} from 'node:test';
import assert from 'node:assert/strict';
import {mkdtempSync, rmSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {localFakeProvider} from '../local-fake-provider.mjs';
import {
  FakePaymentProvider, PAYMENT_AMOUNT_KRW, lookupPaymentEvent,
  normalizePaymentFailureCode,
} from '../payment-provider.ts';
import {runRefundWorkerOnce} from '../payment-refund-worker.ts';

test('fake approve: idempotent intent, event payload', async () => {
  const provider = new FakePaymentProvider(
    () => new Date('2026-12-26T00:00:00.000Z'));
  const first = await provider.createIntent({
    obligationId: 'obl-1', idempotencyKey: 'key-1',
    amountKrw: PAYMENT_AMOUNT_KRW, currency: 'KRW',
  });
  const replay = await provider.createIntent({
    obligationId: 'obl-1', idempotencyKey: 'key-1',
    amountKrw: PAYMENT_AMOUNT_KRW, currency: 'KRW',
  });
  assert.equal(replay.providerRef, first.providerRef);
  provider.bindIntent(first.providerRef, 'intent-1');
  const event = provider.paymentEvent(first.providerRef);
  assert.equal(event.provider, 'fake');
  assert.equal(event.eventType, 'payment.approved');
  assert.equal(event.payload.intentId, 'intent-1');
  assert.equal(event.payload.amountKrw, 10000);
  assert.equal(event.payload.approvedAt,
               '2026-12-26T00:00:00.000Z');
  const lookup = await provider.getByIdempotencyKey('key-1');
  assert.equal(lookup.status, 'approved');
  assert.equal(await provider.getByIdempotencyKey('nope'), null);
});

test('payment recovery requires a consistent lookup and never submits another charge', async () => {
  const provider = new FakePaymentProvider();
  const lookup = () => lookupPaymentEvent(provider, 'intent-1');
  assert.equal((await lookup()).eventType, 'payment.unknown');
  await provider.createIntent({obligationId: 'obl-1', idempotencyKey: 'intent-1',
    amountKrw: PAYMENT_AMOUNT_KRW, currency: 'KRW'});
  const approved = await lookup();
  assert.equal(approved.eventType, 'payment.approved');
  assert.deepEqual(await lookup(), approved);
  const get = provider.getPayment.bind(provider);
  provider.getPayment = async ref => ({...await get(ref), amountKrw: 1});
  assert.equal((await lookup()).eventType, 'payment.unknown');
  provider.getPayment = async () => { throw new Error('unavailable'); };
  await assert.rejects(lookup(), /unavailable/);
});

test('fake rejects non-server amount', async () => {
  const provider = new FakePaymentProvider();
  await assert.rejects(provider.createIntent({
    obligationId: 'obl-1', idempotencyKey: 'key-x',
    amountKrw: 9000, currency: 'KRW',
  }), /server-derived/);
});

test('a lost response cannot rebind a charge or refund to a different transaction', async () => {
  const provider = new FakePaymentProvider();
  const request = {obligationId: 'obl-1', idempotencyKey: 'intent-1',
    amountKrw: PAYMENT_AMOUNT_KRW, currency: 'KRW'};
  await provider.createIntent(request);
  const charge = await provider.getByIdempotencyKey(request.idempotencyKey);
  const ref = charge.providerPaymentRef;
  assert.throws(() => provider.paymentEvent(ref), /unbound/);
  provider.bindIntent(ref, 'intent-1');
  const approved = provider.paymentEvent(ref);
  await assert.rejects(provider.createIntent({...request, obligationId: 'obl-2'}), /IDEMPOTENCY_CONFLICT/);
  await assert.rejects(provider.createIntent({...request, amountKrw: 1}), /server-derived/);
  assert.throws(() => provider.bindIntent(ref, 'intent-2'), /IDEMPOTENCY_CONFLICT/);
  assert.deepEqual(provider.paymentEvent(ref), approved);

  const refund = {providerPaymentRef: ref, idempotencyKey: 'refund-key',
    amountKrw: PAYMENT_AMOUNT_KRW, currency: 'KRW'};
  const {providerRefundRef} = await provider.refund(refund);
  assert.throws(() => provider.refundEvent(providerRefundRef), /unbound/);
  provider.bindRefund(providerRefundRef, 'refund-1');
  const succeeded = provider.refundEvent(providerRefundRef);
  await assert.rejects(provider.refund({...refund, providerPaymentRef: 'other'}), /IDEMPOTENCY_CONFLICT/);
  await assert.rejects(provider.refund({...refund, currency: 'USD'}), /server-derived/);
  assert.throws(() => provider.bindRefund(providerRefundRef, 'refund-2'), /IDEMPOTENCY_CONFLICT/);
  assert.deepEqual(provider.refundEvent(providerRefundRef), succeeded);
});

test('fake decline and unknown outcomes', async () => {
  const provider = new FakePaymentProvider();
  provider.queuePaymentOutcome(
    {kind: 'decline', failureCode: 'card_declined'});
  provider.queuePaymentOutcome({kind: 'unknown'});
  const declined = await provider.createIntent({
    obligationId: 'obl-1', idempotencyKey: 'key-d',
    amountKrw: PAYMENT_AMOUNT_KRW, currency: 'KRW',
  });
  provider.bindIntent(declined.providerRef, 'intent-d');
  const declinedEvent = provider.paymentEvent(declined.providerRef);
  assert.equal(declinedEvent.eventType, 'payment.failed');
  // Raw provider code card_declined is not one of the six
  // Q26/OD-A11 meanings: only the normalized code is emitted.
  assert.equal(declinedEvent.payload.failureCode, 'unknown_failure');
  assert.equal((await provider.getPayment(declined.providerRef))
    .failureCode, 'unknown_failure');
  assert.equal((await provider.getByIdempotencyKey('key-d'))
    .failureCode, 'unknown_failure');
  const unknown = await provider.createIntent({
    obligationId: 'obl-2', idempotencyKey: 'key-u',
    amountKrw: PAYMENT_AMOUNT_KRW, currency: 'KRW',
  });
  provider.bindIntent(unknown.providerRef, 'intent-u');
  assert.equal(provider.paymentEvent(unknown.providerRef)
    .eventType, 'payment.unknown');
  assert.equal((await provider.getPayment(unknown.providerRef))
    .status, 'unknown');
});

test('payment failure codes: six preserved, unrecognized/missing normalized', async () => {
  const codes = [
    'provider_declined', 'insufficient_funds', 'payment_expired',
    'authentication_failed', 'provider_unavailable',
    'unknown_failure',
  ];
  for (const code of codes) {
    assert.equal(normalizePaymentFailureCode(code), code);
  }
  assert.equal(normalizePaymentFailureCode('card_declined'),
               'unknown_failure');
  assert.equal(normalizePaymentFailureCode(undefined),
               'unknown_failure');
  assert.equal(normalizePaymentFailureCode(null), 'unknown_failure');
  assert.equal(normalizePaymentFailureCode(''), 'unknown_failure');

  // The fake emits each approved code unchanged through both
  // the result and the event paths.
  const provider = new FakePaymentProvider();
  for (const [index, code] of codes.entries()) {
    provider.queuePaymentOutcome({kind: 'decline', failureCode: code});
    const intent = await provider.createIntent({
      obligationId: `obl-${index}`, idempotencyKey: `key-${index}`,
      amountKrw: PAYMENT_AMOUNT_KRW, currency: 'KRW',
    });
    provider.bindIntent(intent.providerRef, `intent-${index}`);
    assert.equal((await provider.getPayment(intent.providerRef))
      .failureCode, code);
    assert.equal(provider.paymentEvent(intent.providerRef)
      .payload.failureCode, code);
    // Lookup recovery emits the same normalized code.
    const lookup = await lookupPaymentEvent(provider, `key-${index}`);
    assert.equal(lookup.eventType, 'payment.failed');
    assert.equal(lookup.payload.failureCode, code);
  }

  // A decline with no code at all is a confirmed failure with
  // a missing code: unknown_failure, never provider_declined
  // and never the separate unknown outcome.
  provider.queuePaymentOutcome({kind: 'decline'});
  const missing = await provider.createIntent({
    obligationId: 'obl-missing', idempotencyKey: 'key-missing',
    amountKrw: PAYMENT_AMOUNT_KRW, currency: 'KRW',
  });
  provider.bindIntent(missing.providerRef, 'intent-missing');
  assert.equal((await provider.getPayment(missing.providerRef))
    .failureCode, 'unknown_failure');
  assert.equal(provider.paymentEvent(missing.providerRef)
    .payload.failureCode, 'unknown_failure');
  const missingLookup = await lookupPaymentEvent(provider, 'key-missing');
  assert.equal(missingLookup.eventType, 'payment.failed');
  assert.equal(missingLookup.payload.failureCode, 'unknown_failure');

  // Lookup also normalizes a raw code from any adapter, while
  // the unknown outcome stays code-less (no re-payment prompt).
  const raw = {
    providerCode: 'fake',
    async getByIdempotencyKey() {
      return {providerPaymentRef: 'pay-raw', status: 'failed',
        amountKrw: PAYMENT_AMOUNT_KRW, currency: 'KRW',
        approvedAt: null, failureCode: 'card_declined'};
    },
    async getPayment() { return this.getByIdempotencyKey(); },
  };
  const rawLookup = await lookupPaymentEvent(raw, 'intent-raw');
  assert.equal(rawLookup.payload.failureCode, 'unknown_failure');
});

test('fake delayed approval carries provider approvedAt',
  async () => {
    const provider = new FakePaymentProvider();
    provider.queuePaymentOutcome({
      kind: 'approve',
      approvedAt: '2026-12-26T02:00:00.000Z',
    });
    const intent = await provider.createIntent({
      obligationId: 'obl-1', idempotencyKey: 'key-late',
      amountKrw: PAYMENT_AMOUNT_KRW, currency: 'KRW',
    });
    provider.bindIntent(intent.providerRef, 'intent-late');
    assert.equal(provider.paymentEvent(intent.providerRef)
      .payload.approvedAt, '2026-12-26T02:00:00.000Z');
  });

test('refund worker: outcomes ingested once, errors isolated',
  async () => {
    const provider = new FakePaymentProvider();
    provider.queueRefundOutcome({kind: 'succeed'});
    provider.queueRefundOutcome(
      {kind: 'fail', failureCode: 'account_closed'});
    provider.queueRefundOutcome({kind: 'unknown'});
    const ingested = [];
    const refunds = [1, 2, 3].map(n => ({
      refundId: `refund-${n}`,
      obligationId: `obl-${n}`,
      providerPaymentId: `pp-${n}`,
      accountId: `acct-${n}`,
      amountKrw: PAYMENT_AMOUNT_KRW,
      currency: 'KRW',
      reasonCode: 'payment_window_expired',
      idempotencyKey: `refund-key-${n}`,
      providerPaymentRef: `fake-pay-${n}`,
    }));
    const port = {
      async claim() { return refunds; },
      async ingest(event) {
        ingested.push(event);
        return {resultCode: event.eventType.replace('.', '_')};
      },
    };
    const summary = await runRefundWorkerOnce(
      port, provider, {workerId: 'test-worker'});
    assert.deepEqual(summary, {
      claimed: 3, succeeded: 1, failed: 1, unknown: 1,
      errors: 0,
    });
    assert.deepEqual(ingested.map(e => e.eventType), [
      'refund.succeeded', 'refund.failed', 'refund.unknown',
    ]);
    assert.equal(ingested[0].payload.refundId, 'refund-1');
    // Re-running the same refund key returns the same provider
    // refund instead of paying twice.
    const again = await provider.refund({
      providerPaymentRef: 'fake-pay-1',
      amountKrw: PAYMENT_AMOUNT_KRW, currency: 'KRW',
      idempotencyKey: 'refund-key-1',
    });
    assert.equal(again.providerRefundRef,
                 ingested[0].payload.providerRefundRef);
  });

test('refund worker validates limit and worker id', async () => {
  const provider = new FakePaymentProvider();
  const port = {
    async claim() { return []; },
    async ingest() { return {resultCode: 'ok'}; },
  };
  await assert.rejects(runRefundWorkerOnce(
    port, provider, {workerId: 'w', limit: 0}), /1\.\.500/);
  await assert.rejects(runRefundWorkerOnce(
    port, provider, {workerId: ''}), /1\.\.128/);
});

test('refund reclaim looks up a lost response and stops on unavailable or mismatched evidence', async () => {
  const provider = new FakePaymentProvider();
  const refund = {refundId: 'refund-1', providerPaymentRef: 'charge-1',
    amountKrw: 10000, currency: 'KRW', idempotencyKey: 'key-1'};
  const result = await provider.refund(refund);
  const events = [];
  const port = {
    async claim() { return [refund]; },
    async ingest(event) {
      events.push(event);
      return {resultCode: 'refund_succeeded'};
    },
  };
  let calls = 0;
  provider.refund = async () => {
    calls++;
    throw new Error('duplicate request');
  };
  const run = () => runRefundWorkerOnce(port, provider, {workerId: 'reclaim'});
  assert.equal((await run()).succeeded, 1);
  assert.equal(events[0].payload.providerRefundRef, result.providerRefundRef);
  refund.providerPaymentRef = 'charge-2';
  assert.equal((await run()).errors, 1);
  provider.getRefundByIdempotencyKey = async () => { throw new Error('offline'); };
  assert.equal((await run()).errors, 1);
  assert.equal(events.length, 1);
  assert.equal(calls, 0);
});

test('local provider restart preserves unknown and permanent outcomes without resubmission', async t => {
  const directory = mkdtempSync(join(tmpdir(), 'reel-refund-test-'));
  t.after(() => rmSync(directory, {recursive: true, force: true}));
  for (const outcome of [{kind: 'unknown'}, {kind: 'fail', failureCode: 'account_closed'}]) {
    const refund = {refundId: 'refund-' + outcome.kind, providerPaymentRef: 'charge-1',
      amountKrw: 10000, currency: 'KRW', idempotencyKey: 'key-' + outcome.kind};
    const provider = localFakeProvider(directory);
    provider.queueRefundOutcome(outcome);
    const lost = await provider.refund(refund);
    const restarted = localFakeProvider(directory);
    assert.deepEqual(await restarted.getRefundByIdempotencyKey(refund), lost);
    await assert.rejects(localFakeProvider(directory).getRefundByIdempotencyKey(
      {...refund, providerPaymentRef: 'other'}), /IDEMPOTENCY_CONFLICT/);
    let submitted = 0;
    restarted.refund = async () => { submitted++; throw new Error('duplicate'); };
    const result = await runRefundWorkerOnce({
      async claim() { return [refund]; },
      async ingest(event) {
        assert.equal(event.eventType, 'refund.' + lost.status);
        assert.equal(event.payload.failureCode ?? null, lost.failureCode);
        return {resultCode: 'refund_' + lost.status};
      },
    }, restarted, {workerId: 'restart'});
    assert.equal(result[lost.status], 1);
    assert.equal(submitted, 0);
  }
});

test('refund reclaim after restart uses stable references and distinct event IDs', async () => {
  const refund = async key => {
    const provider = new FakePaymentProvider();
    const result = await provider.refund({
      providerPaymentRef: 'charge', amountKrw: 10000, currency: 'KRW',
      idempotencyKey: key,
    });
    provider.bindRefund(result.providerRefundRef, key);
    return provider.refundEvent(result.providerRefundRef);
  };
  const first = await refund('one');
  assert.deepEqual(await refund('one'), first);
  assert.notEqual((await refund('two')).eventId, first.eventId);
});
