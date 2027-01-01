// Sprint 2 S2-A provider-neutral payment port + local fake
// (P0-B 04 section 8). No real PG is selected or called: the
// schema (.024) accepts only provider 'fake', and this fake is
// the only adapter. A real adapter is a later slice behind
// legal/PG review (P8 gate); it implements this same port and
// the domain transitions stay in SQL
// (payment_provider_event_ingest), never in the adapter.
//
// The fake is deterministic and fault-injectable: tests queue
// outcomes (approve / decline / unknown / delayed approval /
// duplicate webhook / out-of-order delivery) and then deliver
// the produced events through the ingest RPC exactly as a
// webhook handler or a return-lookup would. Amounts are always
// the server-derived KRW 10,000 unless a test explicitly
// corrupts one to prove reconciliation routing.

import {createHash} from 'node:crypto';

// A fresh process must generate the same fake operation reference on reclaim.
function fakeReference(kind: string, key: string): string {
  return `fake-${kind}-${createHash('sha256').update(key).digest('hex')}`;
}

export const PAYMENT_AMOUNT_KRW = 10000;
export const PAYMENT_CURRENCY = 'KRW';
export const FAKE_PROVIDER_CODE = 'fake';

export type ProviderPaymentStatus =
  | 'approved' | 'failed' | 'unknown' | 'refunded';
export type ProviderRefundStatus =
  | 'succeeded' | 'failed' | 'unknown';

// Q26/OD-A11 (.048): a confirmed payment failure carries only
// one of these six meanings; the raw provider error never
// reaches ingest or the user. Anything unrecognized or missing
// on a confirmed failure becomes 'unknown_failure'. The
// 'unknown' outcome status stays separate (failureCode null,
// no re-payment prompt). Refund failures keep their separate
// internal vocabulary (account_closed / permanent_failure /
// provider_refund_failed) and are not folded into this union.
export type PaymentFailureCode =
  | 'provider_declined' | 'insufficient_funds'
  | 'payment_expired' | 'authentication_failed'
  | 'provider_unavailable' | 'unknown_failure';

const PAYMENT_FAILURE_CODES: ReadonlySet<string> = new Set([
  'provider_declined', 'insufficient_funds', 'payment_expired',
  'authentication_failed', 'provider_unavailable',
  'unknown_failure',
]);

export function normalizePaymentFailureCode(
  code: string | null | undefined,
): PaymentFailureCode {
  return code != null && PAYMENT_FAILURE_CODES.has(code)
    ? code as PaymentFailureCode
    : 'unknown_failure';
}

export interface ProviderIntentResult {
  providerRef: string;
  status: 'created';
}
export interface ProviderPaymentResult {
  providerPaymentRef: string;
  status: ProviderPaymentStatus;
  amountKrw: number;
  currency: string;
  approvedAt: string | null;
  failureCode: PaymentFailureCode | null;
}
export interface ProviderRefundResult {
  providerRefundRef: string;
  status: ProviderRefundStatus;
  failureCode: string | null;
}
export interface ProviderRefundRequest {
  providerPaymentRef: string;
  amountKrw: number;
  currency: string;
  idempotencyKey: string;
}
export interface ProviderEvent {
  provider: string;
  eventId: string;
  eventType: string;
  payload: Record<string, unknown>;
}
export interface ProviderTransaction {
  providerPaymentRef: string;
  idempotencyKey: string;
  amountKrw: number;
  currency: string;
  status: ProviderPaymentStatus;
  approvedAt: string | null;
}

// The port a real PG adapter must implement (P0-B 04 section 8,
// including getByIdempotencyKey for crash reclaim and
// listTransactions for reconciliation). Adapters perform
// external calls only; they never write domain state.
export interface PaymentProviderPort {
  readonly providerCode: string;
  createIntent(input: {
    obligationId: string;
    idempotencyKey: string;
    amountKrw: number;
    currency: string;
  }): Promise<ProviderIntentResult>;
  getPayment(providerRef: string): Promise<ProviderPaymentResult>;
  refund(input: ProviderRefundRequest): Promise<ProviderRefundResult>;
  // Return null only for confirmed absence. A lookup failure or a key
  // bound to different terms must throw, leaving the lease for recovery.
  getRefundByIdempotencyKey(input: ProviderRefundRequest): Promise<ProviderRefundResult | null>;
  getRefund(providerRefundRef: string): Promise<ProviderRefundResult>;
  getByIdempotencyKey(
    idempotencyKey: string,
  ): Promise<ProviderPaymentResult | null>;
  verifyWebhook(
    headers: Record<string, string>,
    body: string,
  ): Promise<ProviderEvent>;
  listTransactions(range: {
    fromIso: string;
    toIso: string;
  }): Promise<ProviderTransaction[]>;
}

// The server passes the persisted intent ID, which is also the provider
// idempotency key. This lookup never creates a charge or retries a payment.
export async function lookupPaymentEvent(
  provider: PaymentProviderPort, intentId: string,
): Promise<ProviderEvent> {
  const charge = await provider.getByIdempotencyKey(intentId);
  const event = {provider: provider.providerCode, eventId: `lookup:${intentId}`};
  const unknown = {...event, eventType: 'payment.unknown', payload: {intentId}};
  if (!charge?.providerPaymentRef || charge.status === 'unknown') return unknown;
  const confirmed = await provider.getPayment(charge.providerPaymentRef);
  if (confirmed.providerPaymentRef !== charge.providerPaymentRef ||
      confirmed.status !== charge.status || confirmed.approvedAt !== charge.approvedAt ||
      confirmed.currency !== charge.currency || confirmed.amountKrw !== charge.amountKrw ||
      confirmed.failureCode !== charge.failureCode) return unknown;
  if (charge.status === 'failed') {
    return {...event, eventId: event.eventId + ':failed', eventType: 'payment.failed',
      payload: {intentId,
        failureCode: normalizePaymentFailureCode(charge.failureCode)}};
  }
  if (charge.status !== 'approved' || !charge.approvedAt ||
      !Number.isFinite(Date.parse(charge.approvedAt))) return unknown;
  // Keep the actual amount. The existing ingest quarantines mismatches.
  return {...event, eventId: event.eventId + ':approved', eventType: 'payment.approved',
    payload: {intentId, providerPaymentRef: charge.providerPaymentRef,
      amountKrw: charge.amountKrw, currency: charge.currency, approvedAt: charge.approvedAt}};
}

export type FakePaymentOutcome =
  | {kind: 'approve'; approvedAt?: string; amountKrw?: number;
     currency?: string}
  // failureCode is the raw provider code as injected; every
  // emitted result/event carries it normalized (Q26/OD-A11).
  | {kind: 'decline'; failureCode?: string}
  | {kind: 'unknown'};
export type FakeRefundOutcome =
  | {kind: 'succeed'}
  | {kind: 'fail'; failureCode?: string}
  | {kind: 'unknown'};

interface FakeCharge {
  obligationId: string;
  intentId: string;
  idempotencyKey: string;
  providerPaymentRef: string;
  outcome: FakePaymentOutcome;
  approvedAt: string | null;
  amountKrw: number;
  currency: string;
}
interface FakeRefund {
  providerPaymentRef: string;
  refundId: string;
  idempotencyKey: string;
  providerRefundRef: string;
  outcome: FakeRefundOutcome;
}

// Local workers may restart after a provider response but before ingest.
// The optional store retains only the outcome and digests of the terms.
export interface FakeRefundStore {
  read(key: string, terms: string): FakeRefundOutcome | undefined;
  record(key: string, terms: string, outcome: FakeRefundOutcome): FakeRefundOutcome;
}

function refundTerms(input: ProviderRefundRequest): string {
  return createHash('sha256').update(JSON.stringify([
    input.providerPaymentRef, input.amountKrw, input.currency,
  ])).digest('hex');
}

// Deterministic in-memory provider. Idempotency is honored the
// way P0-B 04 section 9 requires of a real PG: the same
// idempotency key always returns the same charge/refund, so a
// worker reclaim after a crash cannot double-charge.
export class FakePaymentProvider implements PaymentProviderPort {
  readonly providerCode = FAKE_PROVIDER_CODE;
  #chargesByKey = new Map<string, FakeCharge>();
  #chargesByRef = new Map<string, FakeCharge>();
  #refundsByKey = new Map<string, FakeRefund>();
  #refundsByRef = new Map<string, FakeRefund>();
  #paymentOutcomes: FakePaymentOutcome[] = [];
  #refundOutcomes: FakeRefundOutcome[] = [];
  #now: () => Date;

  constructor(now: () => Date = () => new Date(), privateStore?: FakeRefundStore) {
    this.#now = now;
    this.#refundStore = privateStore;
  }

  #refundStore?: FakeRefundStore;

  // Fault injection: the next createIntent/refund consumes the
  // queued outcome; without one, payments approve and refunds
  // succeed.
  queuePaymentOutcome(outcome: FakePaymentOutcome): void {
    this.#paymentOutcomes.push(outcome);
  }
  queueRefundOutcome(outcome: FakeRefundOutcome): void {
    this.#refundOutcomes.push(outcome);
  }

  async createIntent(input: {
    obligationId: string;
    idempotencyKey: string;
    amountKrw: number;
    currency: string;
  }): Promise<ProviderIntentResult> {
    if (input.amountKrw !== PAYMENT_AMOUNT_KRW
        || input.currency !== PAYMENT_CURRENCY) {
      throw new Error('fake provider: amount must be server-derived');
    }
    const existing = this.#chargesByKey.get(input.idempotencyKey);
    if (existing) {
      if (existing.obligationId !== input.obligationId) {
        throw new Error('IDEMPOTENCY_CONFLICT');
      }
      return {providerRef: existing.providerPaymentRef,
              status: 'created'};
    }
    const outcome = this.#paymentOutcomes.shift()
      ?? {kind: 'approve' as const};
    const charge: FakeCharge = {
      obligationId: input.obligationId,
      intentId: '',
      idempotencyKey: input.idempotencyKey,
      providerPaymentRef: fakeReference('pay', input.idempotencyKey),
      outcome,
      approvedAt: outcome.kind === 'approve'
        ? (outcome.approvedAt ?? this.#now().toISOString())
        : null,
      amountKrw: outcome.kind === 'approve'
        ? (outcome.amountKrw ?? PAYMENT_AMOUNT_KRW)
        : PAYMENT_AMOUNT_KRW,
      currency: outcome.kind === 'approve'
        ? (outcome.currency ?? PAYMENT_CURRENCY)
        : PAYMENT_CURRENCY,
    };
    this.#chargesByKey.set(input.idempotencyKey, charge);
    this.#chargesByRef.set(charge.providerPaymentRef, charge);
    return {providerRef: charge.providerPaymentRef,
            status: 'created'};
  }

  // The domain intent id is bound after createIntent by the
  // caller (the SQL intent row exists first, P0-B 04 section 9
  // two-step); events carry it so ingest can find the intent.
  bindIntent(providerPaymentRef: string, intentId: string): void {
    const charge = this.#chargesByRef.get(providerPaymentRef);
    if (!charge) throw new Error('fake provider: unknown ref');
    if (charge.intentId && charge.intentId !== intentId) {
      throw new Error('IDEMPOTENCY_CONFLICT');
    }
    charge.intentId = intentId;
  }

  #paymentResult(charge: FakeCharge): ProviderPaymentResult {
    if (charge.outcome.kind === 'approve') {
      return {
        providerPaymentRef: charge.providerPaymentRef,
        status: 'approved',
        amountKrw: charge.amountKrw,
        currency: charge.currency,
        approvedAt: charge.approvedAt,
        failureCode: null,
      };
    }
    if (charge.outcome.kind === 'decline') {
      return {
        providerPaymentRef: charge.providerPaymentRef,
        status: 'failed',
        amountKrw: charge.amountKrw,
        currency: charge.currency,
        approvedAt: null,
        failureCode: normalizePaymentFailureCode(
          charge.outcome.failureCode),
      };
    }
    return {
      providerPaymentRef: charge.providerPaymentRef,
      status: 'unknown',
      amountKrw: charge.amountKrw,
      currency: charge.currency,
      approvedAt: null,
      failureCode: null,
    };
  }

  async getPayment(
    providerRef: string,
  ): Promise<ProviderPaymentResult> {
    const charge = this.#chargesByRef.get(providerRef);
    if (!charge) throw new Error('fake provider: unknown ref');
    return this.#paymentResult(charge);
  }

  async getByIdempotencyKey(
    idempotencyKey: string,
  ): Promise<ProviderPaymentResult | null> {
    const charge = this.#chargesByKey.get(idempotencyKey);
    return charge ? this.#paymentResult(charge) : null;
  }

  #findRefund(input: ProviderRefundRequest): FakeRefund | undefined {
    if (input.amountKrw !== PAYMENT_AMOUNT_KRW
        || input.currency !== PAYMENT_CURRENCY) {
      throw new Error('fake provider: amount must be server-derived');
    }
    const existing = this.#refundsByKey.get(input.idempotencyKey);
    if (existing && existing.providerPaymentRef !== input.providerPaymentRef) {
      throw new Error('IDEMPOTENCY_CONFLICT');
    }
    if (existing || !this.#refundStore) return existing;
    const ref = fakeReference('refund', input.idempotencyKey);
    const outcome = this.#refundStore.read(ref, refundTerms(input));
    return outcome ? this.#rememberRefund(input, outcome) : undefined;
  }

  async getRefundByIdempotencyKey(input: ProviderRefundRequest): Promise<ProviderRefundResult | null> {
    const existing = this.#findRefund(input);
    return existing ? this.#refundResult(existing) : null;
  }

  async refund(input: ProviderRefundRequest): Promise<ProviderRefundResult> {
    const existing = this.#findRefund(input);
    if (existing) return this.#refundResult(existing);
    const requested = this.#refundOutcomes.shift()
      ?? {kind: 'succeed' as const};
    const outcome = this.#refundStore?.record(fakeReference('refund', input.idempotencyKey),
      refundTerms(input), requested) ?? requested;
    return this.#refundResult(this.#rememberRefund(input, outcome));
  }

  #rememberRefund(input: ProviderRefundRequest, outcome: FakeRefundOutcome): FakeRefund {
    const refund: FakeRefund = {
      providerPaymentRef: input.providerPaymentRef,
      refundId: '',
      idempotencyKey: input.idempotencyKey,
      providerRefundRef: fakeReference('refund', input.idempotencyKey),
      outcome,
    };
    this.#refundsByKey.set(input.idempotencyKey, refund);
    this.#refundsByRef.set(refund.providerRefundRef, refund);
    return refund;
  }

  bindRefund(providerRefundRef: string, refundId: string): void {
    const refund = this.#refundsByRef.get(providerRefundRef);
    if (!refund) throw new Error('fake provider: unknown refund');
    if (refund.refundId && refund.refundId !== refundId) {
      throw new Error('IDEMPOTENCY_CONFLICT');
    }
    refund.refundId = refundId;
  }

  #refundResult(refund: FakeRefund): ProviderRefundResult {
    if (refund.outcome.kind === 'succeed') {
      return {providerRefundRef: refund.providerRefundRef,
              status: 'succeeded', failureCode: null};
    }
    if (refund.outcome.kind === 'fail') {
      return {providerRefundRef: refund.providerRefundRef,
              status: 'failed',
              failureCode: refund.outcome.failureCode
                ?? 'provider_refund_failed'};
    }
    return {providerRefundRef: refund.providerRefundRef,
            status: 'unknown', failureCode: null};
  }

  async getRefund(
    providerRefundRef: string,
  ): Promise<ProviderRefundResult> {
    const refund = this.#refundsByRef.get(providerRefundRef);
    if (!refund) throw new Error('fake provider: unknown refund');
    return this.#refundResult(refund);
  }

  // The fake has no signing secret; a real adapter verifies the
  // signature and timestamp here and rejects before ingest.
  // The body is the JSON event the test harness produced.
  async verifyWebhook(
    _headers: Record<string, string>,
    body: string,
  ): Promise<ProviderEvent> {
    const parsed = JSON.parse(body) as ProviderEvent;
    if (parsed.provider !== this.providerCode
        || typeof parsed.eventId !== 'string'
        || typeof parsed.eventType !== 'string') {
      throw new Error('fake provider: malformed webhook');
    }
    return parsed;
  }

  async listTransactions(range: {
    fromIso: string;
    toIso: string;
  }): Promise<ProviderTransaction[]> {
    return [...this.#chargesByRef.values()]
      .filter(charge => charge.approvedAt === null
        || (charge.approvedAt >= range.fromIso
            && charge.approvedAt <= range.toIso))
      .map(charge => ({
        providerPaymentRef: charge.providerPaymentRef,
        idempotencyKey: charge.idempotencyKey,
        amountKrw: charge.amountKrw,
        currency: charge.currency,
        status: this.#paymentResult(charge).status,
        approvedAt: charge.approvedAt,
      }));
  }

  // Event builders: the exact payloads payment_provider_event_
  // ingest consumes. Tests deliver them (possibly duplicated or
  // reordered) to prove inbox dedupe and state-machine guards.
  paymentEvent(providerPaymentRef: string): ProviderEvent {
    const charge = this.#chargesByRef.get(providerPaymentRef);
    if (!charge) throw new Error('fake provider: unknown ref');
    if (!charge.intentId) throw new Error('fake provider: unbound intent');
    const eventId = `event:${providerPaymentRef}`;
    if (charge.outcome.kind === 'approve') {
      return {
        provider: this.providerCode, eventId,
        eventType: 'payment.approved',
        payload: {
          intentId: charge.intentId,
          providerPaymentRef: charge.providerPaymentRef,
          amountKrw: charge.amountKrw,
          currency: charge.currency,
          approvedAt: charge.approvedAt,
        },
      };
    }
    if (charge.outcome.kind === 'decline') {
      return {
        provider: this.providerCode, eventId,
        eventType: 'payment.failed',
        payload: {
          intentId: charge.intentId,
          failureCode: normalizePaymentFailureCode(
            charge.outcome.failureCode),
        },
      };
    }
    return {
      provider: this.providerCode, eventId,
      eventType: 'payment.unknown',
      payload: {intentId: charge.intentId},
    };
  }

  refundEvent(providerRefundRef: string): ProviderEvent {
    const refund = this.#refundsByRef.get(providerRefundRef);
    if (!refund) throw new Error('fake provider: unknown refund');
    if (!refund.refundId) throw new Error('fake provider: unbound refund');
    const eventId = `event:${providerRefundRef}`;
    if (refund.outcome.kind === 'succeed') {
      return {
        provider: this.providerCode, eventId,
        eventType: 'refund.succeeded',
        payload: {refundId: refund.refundId,
                  providerRefundRef: refund.providerRefundRef},
      };
    }
    if (refund.outcome.kind === 'fail') {
      return {
        provider: this.providerCode, eventId,
        eventType: 'refund.failed',
        payload: {refundId: refund.refundId,
                  failureCode: refund.outcome.failureCode
                    ?? 'provider_refund_failed'},
      };
    }
    return {
      provider: this.providerCode, eventId,
      eventType: 'refund.unknown',
      payload: {refundId: refund.refundId},
    };
  }
}
