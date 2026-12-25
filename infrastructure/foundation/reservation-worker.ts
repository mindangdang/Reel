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
// 60 seconds instead of silently violating the premise.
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

export type ReservationWorkerSummary = {
  workerId: string;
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
  onEvent?: (event: ReservationWorkerEvent) => void;
};

export type ReservationWorkerLoopOptions = ReservationWorkerOptions & {
  // Delay between runs. Must be <= 60_000 (operating premise).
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
  return { workerId, limit, leaseSeconds };
}

// One claim+process batch. A candidates failure propagates (the
// caller decides whether to retry); a per-application process
// failure is counted and isolated so one poisoned row cannot
// starve the rest of the batch.
export async function runReservationWorkerOnce(
  port: ReservationWorkerPort,
  options: ReservationWorkerOptions = {},
): Promise<ReservationWorkerSummary> {
  const { workerId, limit, leaseSeconds } = validated(options);
  const ids = await port.candidates(limit, workerId, leaseSeconds);
  const summary: ReservationWorkerSummary = {
    workerId,
    claimed: ids.length,
    expired: 0,
    acquired: 0,
    waiting: 0,
    noop: 0,
    skipped: 0,
    failed: 0,
    idle: ids.length === 0,
  };
  for (const applicationId of ids) {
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
  const { workerId } = validated(options);
  const sleep = options.sleep ?? defaultSleep;
  // Bounded retention: a long-lived loop must not accumulate one
  // summary per run forever. Only the most recent summaries are
  // returned; per-run reporting goes through onEvent.
  const summaries: ReservationWorkerSummary[] = [];
  let iterations = 0;
  while (iterations < maxIterations && !options.signal?.aborted) {
    iterations += 1;
    try {
      summaries.push(
        await runReservationWorkerOnce(port, { ...options, workerId }),
      );
      if (summaries.length > 100) summaries.shift();
    } catch (error) {
      options.onEvent?.({ type: "run_error", workerId, error });
    }
    if (iterations >= maxIterations || options.signal?.aborted) break;
    await sleep(intervalMs, options.signal);
  }
  return { iterations, summaries };
}
