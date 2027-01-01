#!/usr/bin/env node
// Local only. Each tick uses a fresh lease owner and a shared transport deadline.
// A killed process leaves its claims for the next lease, with the same refund keys.
// Heartbeat begin/finish (.044) is fail-open observability: it never
// changes stage outcomes or the exit code. Set
// REEL_WORKER_INSTANCE_ID to a stable id per hosted process so the
// operator view tracks one row per instance across restarts.
import {setTimeout as sleep} from 'node:timers/promises';
import {workerTransport} from './worker-transport.mjs';
import {runReservationWorkerOnce} from './reservation-worker.ts';
import {runRefundWorkerOnce} from './payment-refund-worker.ts';
import {localFakeProvider} from './local-fake-provider.mjs';
import {createHeartbeatReporter, stageResult} from './worker-heartbeat.mjs';

const mode = process.argv[2] ?? '--once';
const base = process.env.SUPABASE_URL?.replace(/\/$/, '');
const key = process.env.SUPABASE_SERVICE_ROLE_KEY;
const instanceId = process.env.REEL_WORKER_INSTANCE_ID
  ?? 'lifecycle-' + crypto.randomUUID();
if (!['--once', '--loop'].includes(mode) || process.argv.length > 3 ||
    !/^http:\/\/127\.0\.0\.1:\d{1,5}$/.test(base) || !key ||
    !/^[A-Za-z0-9][A-Za-z0-9._:-]{0,127}$/.test(instanceId)) {
  console.error('LOCAL_CONFIG_REQUIRED');
  process.exit(1);
}

const intervalMs = 30000;
const limit = 20;
const leaseSeconds = 60;
const provider = localFakeProvider();
const controller = new AbortController();
for (const signal of ['SIGTERM', 'SIGINT']) {
  process.once(signal, () => controller.abort());
}

async function tick() {
  const start = performance.now();
  const deadlineMs = start + intervalMs;
  const workerId = 'lifecycle-' + crypto.randomUUID();
  const {rpc, reservation} = workerTransport(base, key, deadlineMs);
  // Heartbeat gets its own short deadline so a hung report cannot
  // eat the stage budget; failures are recorded, never propagated.
  const heartbeat = createHeartbeatReporter({
    rpc: (name, body) =>
      workerTransport(base, key, performance.now() + 2000).rpc(name, body),
    kind: 'lifecycle',
    instanceId,
  });
  await heartbeat.begin();
  const result = {event: 'lifecycle_heartbeat', ts: new Date().toISOString(),
    workerId, instanceId, failures: []};
  const stages = {};
  async function stage(name, action) {
    try {
      result[name] = await action();
      stages[name] = stageResult(result[name],
        {busy: result[name]?.busy === true});
    } catch {
      // Transport errors can contain request data. Only publish the stage.
      result.failures.push(name);
      stages[name] = stageResult({}, {failed: true});
    }
  }
  // Stage registry, executed sequentially with per-stage failure
  // isolation. The account-restriction expiry stage (OD-S4-07)
  // runs before backlog so the reported areas reflect this tick's
  // lifts; the RPC is idempotent and exactly-once under concurrent
  // ticks, and indefinite restrictions are never due.
  const registry = [
    ['reservation', async () => {
      const run = await runReservationWorkerOnce(reservation, {
        limit, leaseSeconds, workerId, maxDrainMs: 8000, rpcTimeoutMs: 5000,
      });
      return {claimed: run.claimed, expired: run.expired, acquired: run.acquired,
        failed: run.failed, deferred: run.deferred, timedOut: run.timedOut};
    }],
    ['meeting', async () => {
      const run = await rpc('meeting_worker_run', {p_limit: limit});
      const {completed, failed, skipped, chatPurged, reviewEscalated} = run;
      return {completed, failed, skipped, chatPurged, reviewEscalated};
    }],
    ['group', async () => {
      const {ensured, reunionCompleted, refreshed, failed, busy}
        = await rpc('group_worker_run', {p_limit: limit});
      return {ensured, reunionCompleted, refreshed, failed, busy};
    }],
    ['refund', async () => {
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
    }],
    ['account_restriction_expiry', async () => {
      const {expired} = await rpc('account_restriction_expire_due',
        {p_limit: limit});
      if (!Number.isInteger(expired) || expired < 0 || expired > limit) {
        throw new Error('INVALID_EXPIRY_RESULT');
      }
      return {expired};
    }],
    // Friendship inactivity expiry (Q31/Q40, .047): same shape as
    // the restriction expiry stage; runs before backlog so the
    // reported areas reflect this tick's expirations.
    ['friendship_expiry', async () => {
      const {expired} = await rpc('friendship_expire_due',
        {p_limit: limit});
      if (!Number.isInteger(expired) || expired < 0 || expired > limit) {
        throw new Error('INVALID_EXPIRY_RESULT');
      }
      return {expired};
    }],
    ['backlog', async () => {
      const {reservations, meetings, groups, reunionMeetings, refunds,
        unknownRefunds, failedRefunds, overdueReviews}
        = await rpc('lifecycle_worker_backlog');
      return {reservations, meetings, groups, reunionMeetings, refunds,
        unknownRefunds, failedRefunds, overdueReviews};
    }],
  ];
  for (const [name, action] of registry) {
    await stage(name, action);
  }
  result.durationMs = Math.round(performance.now() - start);
  result.heartbeatRecorded = await heartbeat.finish(stages, result.durationMs);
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
