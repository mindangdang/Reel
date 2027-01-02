#!/usr/bin/env node
// Hosted and local. Each tick uses a fresh lease owner and a shared transport deadline.
// A killed process leaves its claims for the next lease, with the same refund keys.
// Heartbeat begin/finish (.044) is fail-open observability: it never
// changes stage outcomes or the exit code. Set
// REEL_WORKER_INSTANCE_ID to a stable id per hosted process so the
// operator view tracks one row per instance across restarts.
import {createServer} from 'node:http';
import {pathToFileURL} from 'node:url';
import {retireMedia, failureKind, runDelivery} from './worker-delivery.mjs';
import {setTimeout as sleep} from 'node:timers/promises';
import {workerTransport} from './worker-transport.mjs';
import {runReservationWorkerOnce} from './reservation-worker.ts';
import {runRefundWorkerOnce} from './payment-refund-worker.ts';
import {localFakeProvider} from './local-fake-provider.mjs';
import {createHeartbeatReporter, stageResult} from './worker-heartbeat.mjs';

// Provider adapters are injected by the approved deployment entry point.
export async function runWorker(adapters = {}) {
  const mode = process.argv[2] ?? '--once';
  const base = process.env.SUPABASE_URL?.replace(/\/$/, '');
  const key = process.env.SUPABASE_SERVICE_ROLE_KEY;
  const local = /^http:\/\/127\.0\.0\.1:\d{1,5}$/.test(base);
  const kind = process.env.REEL_WORKER_KIND ?? 'lifecycle';
  const hosted = ['staging', 'production'].includes(process.env.REEL_ENV) &&
    /^https:\/\/[a-z0-9]+\.supabase\.co$/.test(base) &&
    process.env.REEL_EXPECTED_PROJECT_URL === base &&
    process.env.REEL_WORKER_INSTANCE_ID && mode === '--loop';
  const instanceId = process.env.REEL_WORKER_INSTANCE_ID
    ?? 'lifecycle-' + crypto.randomUUID();
  if (!['--once', '--loop'].includes(mode) || process.argv.length > 3 ||
      (!local && !hosted) || !['reservation', 'lifecycle'].includes(kind) || !key ||
      !/^[A-Za-z0-9][A-Za-z0-9._:-]{0,127}$/.test(instanceId)) {
    console.error('WORKER_CONFIG_REQUIRED');
    process.exit(1);
  }

  const intervalMs = 30000;
  const limit = 20;
  const leaseSeconds = 60;
  const provider = local ? localFakeProvider() : null;
  const controller = new AbortController();
  for (const signal of ['SIGTERM', 'SIGINT']) {
    process.once(signal, () => controller.abort());
  }

  async function tick() {
    const start = performance.now();
    const deadlineMs = start + intervalMs;
    const workerId = kind + '-' + crypto.randomUUID();
    const {rpc, reservation, remove} = workerTransport(base, key, deadlineMs);
    // Heartbeat gets its own short deadline so a hung report cannot
    // eat the stage budget; failures are recorded, never propagated.
    const heartbeat = createHeartbeatReporter({
      rpc: (name, body) =>
        workerTransport(base, key, performance.now() + 2000).rpc(name, body),
      kind,
      instanceId,
    });
    await heartbeat.begin();
    const result = {event: kind + '_heartbeat', ts: new Date().toISOString(),
      workerId, instanceId, failures: []};
    const stages = {};
    async function stage(name, action) {
      try {
        result[name] = await action();
        stages[name] = stageResult(result[name],
          {busy: result[name]?.busy === true});
      } catch (error) {
        // Transport errors can contain request data. Only publish the stage.
        result.failures.push(name);
        const failure = failureKind(error);
        stages[name] = stageResult({failed: 1, [failure]: 1,
          timedOut: Number(failure === 'timeout')});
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
      ['retention', async () => {
        const {processed, failed, heartbeats, busy} = await rpc('worker_retention',
          {p_limit: limit, p_dry_run: false});
        return {processed, failed, heartbeats, busy};
      }],
      ['media', () => retireMedia(rpc, remove)],
      ['alerts', () => rpc('worker_alerts')],
      ['notices', () => runDelivery(rpc, adapters)],
      ['backlog', async () => {
        const {reservations, meetings, groups, reunionMeetings, refunds,
          unknownRefunds, failedRefunds, overdueReviews}
          = await rpc('lifecycle_worker_backlog');
        return {reservations, meetings, groups, reunionMeetings, refunds,
          unknownRefunds, failedRefunds, overdueReviews};
      }],
    ];
    for (const [name, action] of registry) {
      if (controller.signal.aborted) break;
      if (kind === 'reservation' && name !== 'reservation') continue;
      if (!local && ['reservation', 'refund'].includes(name) && kind === 'lifecycle') continue;
      await stage(name, action);
    }
    result.durationMs = Math.round(performance.now() - start);
    result.heartbeatRecorded = await heartbeat.finish(stages, result.durationMs);
    console.log(JSON.stringify(result));
    return result.failures.length > 0 || result.retention?.failed > 0 || result.media?.failed > 0 ||
      result.notices?.failed > 0 || result.reservation?.failed > 0 ||
      result.meeting?.failed > 0 || result.group?.failed > 0 || result.refund?.errors > 0 ||
      result.refund?.failed > 0 || result.refund?.unknown > 0;
  }

  let lastTick = 0;
  const health = createServer((request, response) => {
    const healthy = lastTick > 0 && performance.now() - lastTick < 60000 && !controller.signal.aborted;
    response.writeHead(request.url === '/healthz' ? (healthy ? 200 : 503) : 404).end();
  });
  if (mode === '--loop') health.listen(Number(process.env.PORT ?? 8080));
  while (!controller.signal.aborted) {
    const started = performance.now();
    const failed = await tick();
    lastTick = performance.now();
    if (mode === '--once') {
      process.exitCode = failed ? 1 : 0;
      break;
    }
    await sleep(Math.max(0, intervalMs - (performance.now() - started)), undefined,
      {signal: controller.signal}).catch(error => {
      if (error.name !== 'AbortError') throw error;
    });
  }

  health.close();
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  await runWorker();
}
