#!/usr/bin/env node
// Reservation worker entry point: drives the .021 service-role
// RPCs over PostgREST using ./reservation-worker.ts.
//
//   SUPABASE_URL=http://127.0.0.1:55321 \
//   SUPABASE_SERVICE_ROLE_KEY=<local service role key> \
//   node reservation-worker-run.mjs --once
//   node reservation-worker-run.mjs --loop [--interval-ms 30000]
//   [--limit N] [--lease-seconds N] [--max-drain-ms N]
//   [--per-application-budget-ms N] [--rpc-timeout-ms N]
//   [--worker-id ID]
//
// One run drains claim chunks up to the drain deadline
// (default 45s for --once, the interval for --loop), checked
// before every claim and process call; chunks are sized to
// the remaining budget and one RPC is bounded by
// --rpc-timeout-ms (default 15s, the transport abort below),
// so a run's wall time is at most max-drain + rpc-timeout
// (AUD2-04). The loop cadence is start-to-start (sleep =
// max(0, interval - elapsed)). The claim chunk must fit its
// lease at the per-application budget (default 250ms):
// combinations that would expire mid-chunk are refused as
// VALIDATION_FAILED.
//
// Environment (never printed, never accepted on the command line):
//   REEL_RESERVATION_WORKER_SUPABASE_URL / SUPABASE_URL
//   REEL_RESERVATION_WORKER_SERVICE_ROLE_KEY /
//     SUPABASE_SERVICE_ROLE_KEY
//   REEL_RESERVATION_WORKER_ALLOW_REMOTE=1
//     Required to point at a non-loopback URL. The default
//     loopback-only guard keeps a stray production key in the
//     environment from turning a local run into a remote one;
//     hosted operation must opt in explicitly (see README.md,
//     "Reservation worker", for the scheduler connection point).
//
// Output is one structured JSON object per line (run summary or
// sanitized error). Application ids, keys, and response bodies
// are never logged. Exit code: 0 when the run(s) completed with
// no failed application, 1 on configuration/transport failure or
// (in --once mode) any failed application, so a scheduler can
// alert and the next run retries from the same preconditions.
import {
  createReservationWorkerId,
  runReservationWorkerLoop,
  runReservationWorkerOnce,
} from './reservation-worker.ts';

function fail(code) {
  console.log(JSON.stringify({
    ts: new Date().toISOString(),
    event: 'reservation_worker_error',
    code,
  }));
  process.exit(1);
}

const args = process.argv.slice(2);
let mode = null;
const options = {};
for (let i = 0; i < args.length; i++) {
  const arg = args[i];
  const value = () => {
    const next = args[++i];
    if (next === undefined) fail('VALIDATION_FAILED');
    return next;
  };
  if (arg === '--once' || arg === '--loop') {
    if (mode !== null) fail('VALIDATION_FAILED');
    mode = arg.slice(2);
  } else if (arg === '--limit') {
    options.limit = Number(value());
  } else if (arg === '--lease-seconds') {
    options.leaseSeconds = Number(value());
  } else if (arg === '--interval-ms') {
    options.intervalMs = Number(value());
  } else if (arg === '--max-drain-ms') {
    options.maxDrainMs = Number(value());
  } else if (arg === '--per-application-budget-ms') {
    options.perApplicationBudgetMs = Number(value());
  } else if (arg === '--rpc-timeout-ms') {
    options.rpcTimeoutMs = Number(value());
  } else if (arg === '--worker-id') {
    options.workerId = value();
  } else {
    fail('VALIDATION_FAILED');
  }
}
mode ??= 'once';
if (mode === 'once' && options.intervalMs !== undefined) {
  fail('VALIDATION_FAILED');
}

const baseUrl = (process.env.REEL_RESERVATION_WORKER_SUPABASE_URL
  ?? process.env.SUPABASE_URL ?? '').replace(/\/+$/, '');
const serviceKey = process.env.REEL_RESERVATION_WORKER_SERVICE_ROLE_KEY
  ?? process.env.SUPABASE_SERVICE_ROLE_KEY ?? '';
if (!baseUrl || !serviceKey) fail('CONFIG_REQUIRED');
let parsedUrl;
try {
  parsedUrl = new URL(baseUrl);
} catch {
  fail('CONFIG_REQUIRED');
}
const loopback = ['127.0.0.1', 'localhost', '::1', '[::1]']
  .includes(parsedUrl.hostname);
if (!loopback &&
    process.env.REEL_RESERVATION_WORKER_ALLOW_REMOTE !== '1') {
  fail('REMOTE_NOT_ALLOWED');
}
if (parsedUrl.protocol !== 'http:' && parsedUrl.protocol !== 'https:') {
  fail('CONFIG_REQUIRED');
}
if (!loopback && parsedUrl.protocol !== 'https:') {
  fail('REMOTE_NOT_ALLOWED');
}

async function rpc(name, body) {
  let response;
  try {
    response = await fetch(baseUrl + '/rest/v1/rpc/' + name, {
      method: 'POST',
      redirect: 'error',
      signal: AbortSignal.timeout(15000),
      headers: {
        apikey: serviceKey,
        authorization: 'Bearer ' + serviceKey,
        'content-type': 'application/json',
      },
      body: JSON.stringify(body),
    });
  } catch {
    // Network/timeout detail can embed the URL; log a code only.
    throw new Error('TRANSPORT_FAILED');
  }
  if (!response.ok) {
    // Drain without logging the body (it may echo input).
    await response.text().catch(() => '');
    throw new Error('RPC_HTTP_' + response.status);
  }
  const payload = await response.json().catch(() => null);
  if (!payload || typeof payload !== 'object' || !('data' in payload)) {
    throw new Error('RPC_MALFORMED_RESPONSE');
  }
  return payload.data;
}

const port = {
  async candidates(limit, workerId, leaseSeconds) {
    const data = await rpc('reservation_worker_candidates', {
      p_limit: limit,
      p_worker_id: workerId,
      p_lease_seconds: leaseSeconds,
    });
    if (!Array.isArray(data?.applicationIds) ||
        !data.applicationIds.every(id => typeof id === 'string')) {
      throw new Error('RPC_MALFORMED_RESPONSE');
    }
    return data.applicationIds;
  },
  async process(applicationId, workerId) {
    const data = await rpc('reservation_worker_process', {
      p_application_id: applicationId,
      p_worker_id: workerId,
    });
    if (typeof data?.action !== 'string') {
      throw new Error('RPC_MALFORMED_RESPONSE');
    }
    return {applicationId, action: data.action, status: data.status};
  },
};

const workerId = options.workerId ?? createReservationWorkerId();
const logSummary = summary => console.log(JSON.stringify({
  ts: new Date().toISOString(),
  event: 'reservation_worker_run',
  workerId: summary.workerId,
  chunks: summary.chunks,
  drainStopped: summary.drainStopped,
  durationMs: summary.durationMs,
  claimed: summary.claimed,
  expired: summary.expired,
  acquired: summary.acquired,
  waiting: summary.waiting,
  noop: summary.noop,
  skipped: summary.skipped,
  failed: summary.failed,
  timedOut: summary.timedOut,
  deferred: summary.deferred,
  idle: summary.idle,
}));
const logError = error => console.log(JSON.stringify({
  ts: new Date().toISOString(),
  event: 'reservation_worker_error',
  workerId,
  code: /^[A-Z0-9_]+$/.test(error?.message ?? '')
    ? error.message : 'WORKER_FAILED',
}));

if (mode === 'once') {
  try {
    const summary = await runReservationWorkerOnce(port, {
      workerId,
      limit: options.limit,
      leaseSeconds: options.leaseSeconds,
      maxDrainMs: options.maxDrainMs,
      perApplicationBudgetMs: options.perApplicationBudgetMs,
      rpcTimeoutMs: options.rpcTimeoutMs,
    });
    logSummary(summary);
    process.exit(summary.failed > 0 ? 1 : 0);
  } catch (error) {
    logError(error);
    process.exit(1);
  }
}

const controller = new AbortController();
for (const signal of ['SIGINT', 'SIGTERM']) {
  process.once(signal, () => controller.abort());
}
try {
  await runReservationWorkerLoop(port, {
    workerId,
    limit: options.limit,
    leaseSeconds: options.leaseSeconds,
    maxDrainMs: options.maxDrainMs,
    perApplicationBudgetMs: options.perApplicationBudgetMs,
    rpcTimeoutMs: options.rpcTimeoutMs,
    intervalMs: options.intervalMs,
    signal: controller.signal,
    onEvent(event) {
      if (event.type === 'run_complete') {
        logSummary(event.summary);
      } else {
        logError(event.error);
      }
    },
  });
} catch (error) {
  logError(error);
  process.exit(1);
}
// Graceful signal stop is success even if individual runs failed
// (they were logged per run); only --once maps failures to the
// exit code for scheduler alerting.
process.exit(0);
