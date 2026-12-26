// Sprint 1 reservation worker driver (G package). The driver is a
// thin scheduler-facing shell around the .021 service-role RPCs:
//
//   ids := reservation_worker_candidates(limit, workerId, lease)
//   for id in ids: reservation_worker_process(id, workerId)
//
// Each process call is its own server transaction and re-judges
// every precondition under the canonical lock set plus a
// per-application advisory lock, so duplicate drivers, a stale
// lease, or a replayed process call are no-ops ('skipped' /
// 'noop') rather than double transitions. Duplicate-run safety is
// therefore delegated to the server lease/advisory protocol; this
// driver never invents its own locking.
//
// Restart recovery: if a driver dies after claiming candidates but
// before processing them, the rows stay leased until the lease
// expires and are then reclaimable by any later run (candidates
// only returns rows whose lease is absent, expired, or already
// owned by the same workerId). No local state is kept, so a fresh
// process with a fresh workerId recovers exactly the same way.
//
// Operating premise (handoff 13 section 4, .021 worker comment):
// the worker runs on a short cadence, at most 60 seconds between
// runs. Until it runs, a due application keeps its last projection
// and an unreleased expired tentative keeps blocking conflicting
// acquisition, so a longer cadence directly delays expiry and
// FIFO promotion. The loop therefore refuses intervals above
// 60 seconds instead of silently violating the premise. Cadence
// is start-to-start (deadline scheduling): the sleep after a run
// is max(0, interval - elapsed), never a full interval stacked on
// top of the run duration (AUD-S1-03).
//
// One run drains full claim chunks: while a chunk comes back
// full (claimed == limit) more due work may exist, so the run
// claims the next chunk immediately instead of waiting for the
// next cadence tick. The drain is bounded by a total time cap
// (checked between chunks; a claimed chunk is always finished,
// because abandoning claimed rows would strand them under this
// driver's lease) and by a no-progress guard: ids already
// attempted in this run are never re-processed, so a chunk of
// only waiting/failed rows (whose leases this driver still owns
// or whose promote attempt the server just recorded) cannot
// spin the drain until the cap. Server-side, .022 rotates
// waiting promote attempts behind unattempted ones
// (last_worker_attempt_at ordering) and reserves a per-phase
// quota in every claim, so neither a waiting head nor an expiry
// flood can starve the other phases.
//
// This file registers no scheduler. Wiring it to cron, pg_cron, a
// hosted scheduler, or a long-running service is an operations
// decision documented in README.md ("Reservation worker"); the
// executable entry point is reservation-worker-run.mjs.

export type ReservationWorkerAction =
  | "expired"
  | "acquired"
  | "waiting"
  | "noop"
  | "skipped";

export type ReservationWorkerProcessResult = {
  applicationId: string;
  action: ReservationWorkerAction;
  status?: string;
};

// Port implemented by the transport (PostgREST service-role RPC in
// reservation-worker-run.mjs, direct SQL in local harnesses, mocks
// in unit tests). Each method MUST be its own committed server
// transaction; candidates claims leases, process handles exactly
// one application.
export interface ReservationWorkerPort {
  candidates(
    limit: number,
    workerId: string,
    leaseSeconds: number,
  ): Promise<string[]>;
  process(
    applicationId: string,
    workerId: string,
  ): Promise<ReservationWorkerProcessResult>;
}

export type ReservationWorkerDrainStop =
  // A claim returned no due rows.
  | "idle"
  // A claim returned fewer than the chunk limit: the eligible
  // due set was exhausted at that instant.
  | "partial"
  // The total drain time cap was reached between chunks; due
  // work may remain and the next run (immediately, under
  // deadline scheduling) continues it.
  | "time_cap"
  // A full chunk contained only ids already attempted in this
  // run (waiting/failed rows re-claimed under this driver's own
  // lease): re-processing them cannot progress.
  | "no_progress";

export type ReservationWorkerSummary = {
  workerId: string;
  // Claim chunks processed in this run (drain iterations).
  chunks: number;
  drainStopped: ReservationWorkerDrainStop;
  durationMs: number;
  claimed: number;
  expired: number;
  acquired: number;
  waiting: number;
  noop: number;
  // Process calls the server refused because another worker holds
  // a live lease (or the advisory lock): duplicate-run overlap,
  // not an error. The owner (or lease expiry) resolves the row.
  skipped: number;
  // Process calls that threw. Isolated per application: the rest
  // of the batch still runs and the next run retries the row from
  // the same preconditions.
  failed: number;
  idle: boolean;
};

export type ReservationWorkerEvent =
  | { type: "run_complete"; summary: ReservationWorkerSummary }
  | { type: "run_error"; workerId: string; error: unknown };

export type ReservationWorkerOptions = {
  // Lease owner identity. Must be unique per concurrent driver
  // instance; defaults to a fresh random id per run/loop.
  workerId?: string;
  // Candidates claimed per run (server accepts 1..500).
  limit?: number;
  // Candidate lease length in seconds (server accepts 1..3600).
  // Short leases recover faster after a crash; a lease expiring
  // mid-batch is safe because process re-judges ownership and a
  // competing claim turns this driver's call into 'skipped'.
  leaseSeconds?: number;
  // Total drain time cap for one run, in milliseconds. Checked
  // between chunks only: the first chunk always runs and a
  // claimed chunk is always finished. Defaults to 45s for a
  // single run; the loop defaults it to the interval so one
  // iteration cannot overrun its own cadence slot by design.
  maxDrainMs?: number;
  // Assumed per-application processing budget used only to
  // validate the claim chunk / lease combination: a chunk whose
  // budgeted processing time exceeds its lease would predictably
  // expire mid-chunk and turn the tail into 'skipped' churn, so
  // limit * perApplicationBudgetMs must fit inside the lease.
  perApplicationBudgetMs?: number;
  // Clock injection for tests; defaults to Date.now.
  now?: () => number;
  onEvent?: (event: ReservationWorkerEvent) => void;
};

export type ReservationWorkerLoopOptions = ReservationWorkerOptions & {
  // Start-to-start cadence between runs. Must be <= 60_000
  // (operating premise); the actual sleep is the remainder of
  // the slot after the run's elapsed time.
  intervalMs?: number;
  signal?: AbortSignal;
  // Test/ops bound; omit for an unbounded loop.
  maxIterations?: number;
  sleep?: (ms: number, signal?: AbortSignal) => Promise<void>;
};

export const RESERVATION_WORKER_DEFAULT_LIMIT = 100;
export const RESERVATION_WORKER_DEFAULT_LEASE_SECONDS = 60;
export const RESERVATION_WORKER_DEFAULT_INTERVAL_MS = 30_000;
export const RESERVATION_WORKER_MAX_INTERVAL_MS = 60_000;
export const RESERVATION_WORKER_DEFAULT_MAX_DRAIN_MS = 45_000;
export const RESERVATION_WORKER_MAX_DRAIN_MS = 300_000;
export const RESERVATION_WORKER_DEFAULT_PER_APPLICATION_BUDGET_MS = 250;

export function createReservationWorkerId(): string {
  return "reservation-" + globalThis.crypto.randomUUID();
}

function validated(options: ReservationWorkerOptions) {
  const workerId = options.workerId ?? createReservationWorkerId();
  const limit = options.limit ?? RESERVATION_WORKER_DEFAULT_LIMIT;
  const leaseSeconds =
    options.leaseSeconds ?? RESERVATION_WORKER_DEFAULT_LEASE_SECONDS;
  if (
    typeof workerId !== "string" ||
    workerId.length < 1 ||
    workerId.length > 128
  ) {
    throw new Error("VALIDATION_FAILED");
  }
  if (!Number.isSafeInteger(limit) || limit < 1 || limit > 500) {
    throw new Error("VALIDATION_FAILED");
  }
  if (
    !Number.isSafeInteger(leaseSeconds) ||
    leaseSeconds < 1 ||
    leaseSeconds > 3600
  ) {
    throw new Error("VALIDATION_FAILED");
  }
  const maxDrainMs = options.maxDrainMs ??
    RESERVATION_WORKER_DEFAULT_MAX_DRAIN_MS;
  if (
    !Number.isSafeInteger(maxDrainMs) ||
    maxDrainMs < 1 ||
    maxDrainMs > RESERVATION_WORKER_MAX_DRAIN_MS
  ) {
    throw new Error("VALIDATION_FAILED");
  }
  const perApplicationBudgetMs = options.perApplicationBudgetMs ??
    RESERVATION_WORKER_DEFAULT_PER_APPLICATION_BUDGET_MS;
  if (
    !Number.isSafeInteger(perApplicationBudgetMs) ||
    perApplicationBudgetMs < 1 ||
    perApplicationBudgetMs > 15_000
  ) {
    throw new Error("VALIDATION_FAILED");
  }
  // Claim chunk / lease combination: the whole chunk is claimed
  // under one lease and processed sequentially, so the budgeted
  // chunk duration must fit inside the lease. The server still
  // accepts each bound independently (1..500 / 1..3600); this
  // driver refuses combinations that predictably strand the
  // chunk tail behind an expired lease.
  if (limit * perApplicationBudgetMs > leaseSeconds * 1000) {
    throw new Error("VALIDATION_FAILED");
  }
  return { workerId, limit, leaseSeconds, maxDrainMs, perApplicationBudgetMs };
}

// One run: claim+process chunks until the due set is exhausted
// (idle/partial claim), the drain time cap is reached between
// chunks, or a full chunk repeats only already-attempted ids.
// A candidates failure propagates (the caller decides whether to
// retry); a per-application process failure is counted and
// isolated so one poisoned row cannot starve the rest.
export async function runReservationWorkerOnce(
  port: ReservationWorkerPort,
  options: ReservationWorkerOptions = {},
): Promise<ReservationWorkerSummary> {
  const { workerId, limit, leaseSeconds, maxDrainMs } = validated(options);
  const now = options.now ?? Date.now;
  const startedAt = now();
  const summary: ReservationWorkerSummary = {
    workerId,
    chunks: 0,
    drainStopped: "idle",
    durationMs: 0,
    claimed: 0,
    expired: 0,
    acquired: 0,
    waiting: 0,
    noop: 0,
    skipped: 0,
    failed: 0,
    idle: true,
  };
  const attempted = new Set<string>();
  for (;;) {
    const ids = await port.candidates(limit, workerId, leaseSeconds);
    summary.chunks += 1;
    if (ids.length === 0) {
      summary.drainStopped = summary.claimed === 0 ? "idle" : "partial";
      break;
    }
    const fresh = ids.filter((id) => !attempted.has(id));
    if (fresh.length === 0) {
      summary.drainStopped = "no_progress";
      break;
    }
    summary.claimed += fresh.length;
    for (const applicationId of fresh) {
      attempted.add(applicationId);
      try {
        const result = await port.process(applicationId, workerId);
        if (
          result.action === "expired" || result.action === "acquired" ||
          result.action === "waiting" || result.action === "noop" ||
          result.action === "skipped"
        ) {
          summary[result.action] += 1;
        } else {
          // Unknown action from a newer server: count as failed so
          // the run is visibly unhealthy instead of silently idle.
          summary.failed += 1;
        }
      } catch {
        summary.failed += 1;
      }
    }
    if (ids.length < limit) {
      summary.drainStopped = "partial";
      break;
    }
    // Full chunk: more due work may exist. Drain it now unless
    // the total time cap is already spent; the next loop
    // iteration then starts immediately (deadline scheduling
    // sleeps max(0, interval - elapsed)).
    if (now() - startedAt >= maxDrainMs) {
      summary.drainStopped = "time_cap";
      break;
    }
  }
  summary.idle = summary.claimed === 0;
  summary.durationMs = Math.max(0, now() - startedAt);
  options.onEvent?.({ type: "run_complete", summary });
  return summary;
}

function defaultSleep(ms: number, signal?: AbortSignal): Promise<void> {
  return new Promise((resolve) => {
    if (signal?.aborted) {
      resolve();
      return;
    }
    const timer = setTimeout(() => {
      signal?.removeEventListener("abort", onAbort);
      resolve();
    }, ms);
    const onAbort = () => {
      clearTimeout(timer);
      resolve();
    };
    signal?.addEventListener("abort", onAbort, { once: true });
  });
}

// Repeated runs on the <= 60s cadence. A failed run (candidates
// unreachable, transport error) is reported through onEvent and
// the loop continues after the interval: expiry materialization
// must not depend on a human restarting the driver. The same
// workerId is kept for the loop's lifetime so rows this driver
// claimed but did not finish are reclaimable by itself before
// lease expiry; a restarted process gets a fresh id and recovers
// through lease expiry instead.
export async function runReservationWorkerLoop(
  port: ReservationWorkerPort,
  options: ReservationWorkerLoopOptions = {},
): Promise<{ iterations: number; summaries: ReservationWorkerSummary[] }> {
  const intervalMs =
    options.intervalMs ?? RESERVATION_WORKER_DEFAULT_INTERVAL_MS;
  if (
    !Number.isSafeInteger(intervalMs) ||
    intervalMs < 1 ||
    intervalMs > RESERVATION_WORKER_MAX_INTERVAL_MS
  ) {
    throw new Error("VALIDATION_FAILED");
  }
  const maxIterations = options.maxIterations ?? Number.POSITIVE_INFINITY;
  if (
    maxIterations !== Number.POSITIVE_INFINITY &&
    (!Number.isSafeInteger(maxIterations) || maxIterations < 1)
  ) {
    throw new Error("VALIDATION_FAILED");
  }
  // One iteration's drain cap defaults to the interval: a
  // backlog drains across back-to-back iterations (deadline
  // scheduling sleeps 0 while a run overruns its slot) instead
  // of one iteration silently stretching the cadence.
  const { workerId } = validated({
    ...options,
    maxDrainMs: options.maxDrainMs ?? intervalMs,
  });
  const sleep = options.sleep ?? defaultSleep;
  const now = options.now ?? Date.now;
  // Bounded retention: a long-lived loop must not accumulate one
  // summary per run forever. Only the most recent summaries are
  // returned; per-run reporting goes through onEvent.
  const summaries: ReservationWorkerSummary[] = [];
  let iterations = 0;
  while (iterations < maxIterations && !options.signal?.aborted) {
    iterations += 1;
    const startedAt = now();
    try {
      summaries.push(
        await runReservationWorkerOnce(port, {
          ...options,
          workerId,
          maxDrainMs: options.maxDrainMs ?? intervalMs,
        }),
      );
      if (summaries.length > 100) summaries.shift();
    } catch (error) {
      options.onEvent?.({ type: "run_error", workerId, error });
    }
    if (iterations >= maxIterations || options.signal?.aborted) break;
    // Deadline scheduling: cadence is start-to-start, so a run
    // that consumed part (or all) of its slot sleeps only the
    // remainder. Stacking a full interval after the run would
    // stretch the effective cadence past the 60s premise
    // whenever processing takes measurable time.
    const elapsedMs = Math.max(0, now() - startedAt);
    await sleep(Math.max(0, intervalMs - elapsedMs), options.signal);
  }
  return { iterations, summaries };
}
