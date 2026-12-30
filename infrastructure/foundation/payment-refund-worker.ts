// Sprint 2 S2-A refund worker driver. Thin shell around the
// .024 service-role RPCs and the provider port:
//
//   refunds := payment_refund_claim(limit, workerId, lease)
//   for refund in refunds:
//     result := provider.refund(idempotencyKey = refund key)
//     payment_provider_event_ingest(refund.<outcome> event)
//
// Crash safety comes from the server lease plus provider
// idempotency. Look up the original result before submitting
// the same key on confirmed absence (P0-B 04 F10/F12). An
// 'unknown' outcome is ingested as refund.unknown and never
// retried by this driver; reconciliation owns it.

import type {
  PaymentProviderPort, ProviderEvent,
} from './payment-provider.ts';

export interface ClaimedRefund {
  refundId: string;
  obligationId: string;
  providerPaymentId: string;
  accountId: string;
  amountKrw: number;
  currency: string;
  reasonCode: string;
  idempotencyKey: string;
  // Resolved by the caller from provider_payment; the claim RPC
  // returns the internal id, the port needs the provider ref.
  providerPaymentRef: string;
}

export interface RefundWorkerPort {
  claim(
    limit: number, workerId: string, leaseSeconds: number,
  ): Promise<ClaimedRefund[]>;
  ingest(event: ProviderEvent): Promise<{resultCode: string}>;
}

export interface RefundWorkerSummary {
  claimed: number;
  succeeded: number;
  failed: number;
  unknown: number;
  errors: number;
}

export const REFUND_WORKER_DEFAULT_LIMIT = 100;
export const REFUND_WORKER_DEFAULT_LEASE_SECONDS = 60;

export async function runRefundWorkerOnce(
  port: RefundWorkerPort,
  provider: PaymentProviderPort & {
    bindRefund?: (providerRefundRef: string, refundId: string) => void;
    refundEvent?: (providerRefundRef: string) => ProviderEvent;
  },
  options: {
    limit?: number;
    workerId: string;
    leaseSeconds?: number;
    deadlineMs?: number;
  },
): Promise<RefundWorkerSummary> {
  const limit = options.limit ?? REFUND_WORKER_DEFAULT_LIMIT;
  const leaseSeconds = options.leaseSeconds
    ?? REFUND_WORKER_DEFAULT_LEASE_SECONDS;
  if (!Number.isInteger(limit) || limit < 1 || limit > 500) {
    throw new Error('refund worker limit must be 1..500');
  }
  if (!options.workerId
      || options.workerId.length > 128) {
    throw new Error('refund worker id must be 1..128 chars');
  }
  const refunds = await port.claim(limit, options.workerId,
                                   leaseSeconds);
  const summary: RefundWorkerSummary = {
    claimed: refunds.length, succeeded: 0, failed: 0,
    unknown: 0, errors: 0,
  };
  for (const refund of refunds) {
    if (options.deadlineMs !== undefined && performance.now() >= options.deadlineMs) break;
    try {
      const request = {
        providerPaymentRef: refund.providerPaymentRef,
        amountKrw: refund.amountKrw,
        currency: refund.currency,
        idempotencyKey: refund.idempotencyKey,
      };
      const result = await provider.getRefundByIdempotencyKey(request)
        ?? await provider.refund(request);
      provider.bindRefund?.(result.providerRefundRef,
                            refund.refundId);
      const event = provider.refundEvent
        ? provider.refundEvent(result.providerRefundRef)
        : {
            provider: provider.providerCode,
            eventId: `refund:${refund.idempotencyKey}`,
            eventType: `refund.${result.status}`,
            payload: {
              refundId: refund.refundId,
              providerRefundRef: result.providerRefundRef,
              ...(result.failureCode
                ? {failureCode: result.failureCode} : {}),
            },
          };
      const {resultCode} = await port.ingest(event);
      if (resultCode !== `refund_${result.status}` &&
          !(result.status === 'succeeded' && resultCode === 'refund_already_succeeded')) {
        summary.errors += 1;
        continue;
      }
      if (result.status === 'succeeded') summary.succeeded += 1;
      else if (result.status === 'failed') summary.failed += 1;
      else summary.unknown += 1;
    } catch {
      // One refund's transport failure must not stop the batch;
      // its lease expires and a later run reclaims it with the
      // same idempotency key.
      summary.errors += 1;
    }
  }
  return summary;
}
