#!/usr/bin/env node
// Local only. Each tick uses a fresh lease owner and a shared transport deadline.
// A killed process leaves its claims for the next lease, with the same refund keys.
import {setTimeout as sleep} from 'node:timers/promises';
import {workerTransport} from './worker-transport.mjs';
import {runReservationWorkerOnce} from './reservation-worker.ts';
import {runRefundWorkerOnce} from './payment-refund-worker.ts';
import {FakePaymentProvider} from './payment-provider.ts';

const mode = process.argv[2] ?? '--once';
const base = process.env.SUPABASE_URL?.replace(/\/$/, '');
const key = process.env.SUPABASE_SERVICE_ROLE_KEY;
if (!['--once', '--loop'].includes(mode) || process.argv.length > 3 ||
    !/^http:\/\/127\.0\.0\.1:\d{1,5}$/.test(base) || !key) {
  console.error('LOCAL_CONFIG_REQUIRED');
  process.exit(1);
}

const intervalMs = 30000;
const limit = 20;
const leaseSeconds = 60;
const provider = new FakePaymentProvider();
const controller = new AbortController();
for (const signal of ['SIGTERM', 'SIGINT']) {
  process.once(signal, () => controller.abort());
}

async function tick() {
  const start = performance.now();
  const deadlineMs = start + intervalMs;
  const workerId = 'lifecycle-' + crypto.randomUUID();
  const {rpc, reservation} = workerTransport(base, key, deadlineMs);
  const result = {event: 'lifecycle_heartbeat', ts: new Date().toISOString(),
    workerId, failures: []};
  async function stage(name, action) {
    try {
      result[name] = await action();
    } catch {
      // Transport errors can contain request data. Only publish the stage.
      result.failures.push(name);
    }
  }
  await stage('reservation', async () => {
    const run = await runReservationWorkerOnce(reservation, {
      limit, leaseSeconds, workerId, maxDrainMs: 8000, rpcTimeoutMs: 5000,
    });
    return {claimed: run.claimed, expired: run.expired, acquired: run.acquired,
      failed: run.failed, deferred: run.deferred, timedOut: run.timedOut};
  });
  await stage('meeting', async () => {
    const run = await rpc('meeting_worker_run', {p_limit: limit});
    const {completed, failed, skipped, chatPurged, reviewEscalated} = run;
    return {completed, failed, skipped, chatPurged, reviewEscalated};
  });
  await stage('group', async () => {
    const {ensured, reunionCompleted, refreshed, failed, busy}
      = await rpc('group_worker_run', {p_limit: limit});
    return {ensured, reunionCompleted, refreshed, failed, busy};
  });
  await stage('refund', async () => {
    const port = {
      async claim(count, owner, lease) {
        const data = await rpc('payment_refund_claim', {
          p_limit: count, p_worker_id: owner, p_lease_seconds: lease,
        });
        if (!Array.isArray(data?.refunds) || data.refunds.length > count ||
            !data.refunds.every(row => row.providerPaymentRef &&
              row.idempotencyKey && row.refundId)) throw new Error('INVALID_CLAIM');
        return data.refunds;
      },
      ingest(event) {
        return rpc('payment_provider_event_ingest', {
          p_provider: event.provider, p_event_id: event.eventId,
          p_event_type: event.eventType, p_payload: event.payload,
        });
      },
    };
    return runRefundWorkerOnce(port, provider, {limit, leaseSeconds, workerId, deadlineMs});
  });
  await stage('backlog', async () => {
    const {reservations, meetings, groups, reunionMeetings, refunds,
      unknownRefunds, failedRefunds, overdueReviews}
      = await rpc('lifecycle_worker_backlog');
    return {reservations, meetings, groups, reunionMeetings, refunds,
      unknownRefunds, failedRefunds, overdueReviews};
  });
  result.durationMs = Math.round(performance.now() - start);
  console.log(JSON.stringify(result));
  return result.failures.length > 0 || result.reservation?.failed > 0 ||
    result.meeting?.failed > 0 || result.group?.failed > 0 || result.refund?.errors > 0 ||
    result.refund?.failed > 0 || result.refund?.unknown > 0;
}

while (!controller.signal.aborted) {
  const started = performance.now();
  const failed = await tick();
  if (mode === '--once') {
    process.exitCode = failed ? 1 : 0;
    break;
  }
  await sleep(Math.max(0, intervalMs - (performance.now() - started)), undefined,
    {signal: controller.signal}).catch(error => {
    if (error.name !== 'AbortError') throw error;
  });
}
