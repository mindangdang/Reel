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
// full (claimed == chunk limit) more due work may exist, so
// the run claims the next chunk immediately instead of waiting
// for the next cadence tick. Execution budget (AUD2-04): the
// drain cap maxDrainMs is a deadline checked before every
// claim and before every process call, not only between
// chunks, and each claim is sized to the remaining budget at
// perApplicationBudgetMs so a chunk normally fits both the
// deadline and its lease. A single RPC is bounded by
// rpcTimeoutMs (default 15s, matching the transport abort in
// reservation-worker-run.mjs), so one run's wall time is at
// most maxDrainMs + rpcTimeoutMs -- the one in-flight call
// that crosses the deadline -- instead of chunk-size times a
// slow RPC. At the per-application budget a run therefore
// processes about maxDrainMs / perApplicationBudgetMs
// applications (default 45s / 250ms = 180) before the cap;
// slower RPCs process fewer and stop at the cap rather than
// overrunning the cadence slot. Rows claimed but not attempted
// when the deadline hits are counted deferred: they stay
// leased to this workerId, so the loop's next iteration
// reclaims them immediately and a restarted driver recovers
// them at lease expiry, exactly like a crash. A process call
// that times out is counted failed/timedOut and isolated; the
// server transaction may still commit, which the lease/
// advisory protocol makes a no-op for the retry. The drain
// also keeps its no-progress guard: ids already attempted in
// this run are never re-processed, so a chunk of only
// waiting/failed rows cannot spin the drain until the cap.
// Server-side, .023 reserves a fair rotating per-phase quota
// in every claim and rotates waiting promote attempts behind
// unattempted ones, so neither a waiting head nor an expiry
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
  // The drain deadline was reached before a claim or before
  // a process call inside a chunk; due work may remain (and
  // claimed-but-unattempted rows are deferred under this
  // driver's lease) and the next run continues it.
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
  // Subset of failed: process calls abandoned at rpcTimeoutMs.
  // The server transaction may still have committed; the retry
  // re-judges preconditions and no-ops if it did.
  timedOut: number;
  // Claimed rows not attempted because the drain deadline hit
  // mid-chunk. They remain leased to this workerId (loop
  // reclaims immediately; restart recovers at lease expiry).
  deferred: number;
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
  // Total drain deadline for one run, in milliseconds. Checked
  // before every claim and every process call; the first claim
  // always runs. One in-flight RPC may cross it by at most
  // rpcTimeoutMs. Defaults to 45s for a single run; the loop
  // defaults it to the interval so one iteration cannot
  // overrun its own cadence slot by design.
  maxDrainMs?: number;
  // Per-RPC timeout for candidates/process, in milliseconds.
  // Bounds the deadline overshoot of a single slow or hanging
  // call. Keep it at or below the lease so one call cannot
  // outlive the chunk's lease. Defaults to 15s.
  rpcTimeoutMs?: number;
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
  // Observability hook fired before each iteration's run (S4-B4
  // heartbeat begin). Additive: onEvent semantics are unchanged.
  onRunStart?: (workerId: string) => void;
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
export const RESERVATION_WORKER_DEFAULT_RPC_TIMEOUT_MS = 15_000;
export const RESERVATION_WORKER_MAX_RPC_TIMEOUT_MS = 60_000;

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
  const rpcTimeoutMs = options.rpcTimeoutMs ??
    RESERVATION_WORKER_DEFAULT_RPC_TIMEOUT_MS;
  if (
    !Number.isSafeInteger(rpcTimeoutMs) ||
    rpcTimeoutMs < 1 ||
    rpcTimeoutMs > RESERVATION_WORKER_MAX_RPC_TIMEOUT_MS
  ) {
    throw new Error("VALIDATION_FAILED");
  }
  return {
    workerId, limit, leaseSeconds, maxDrainMs,
    perApplicationBudgetMs, rpcTimeoutMs,
  };
}

// Bounds one port call. Abandoning the await does not cancel
// the server transaction; callers treat a timeout as a failed
// attempt and rely on the lease/advisory protocol (process)
// or lease expiry (candidates) for the row's recovery.
async function withRpcTimeout<T>(
  call: Promise<T>,
  rpcTimeoutMs: number,
): Promise<T> {
  let timer: ReturnType<typeof setTimeout> | undefined;
  try {
    return await Promise.race([
      call,
      new Promise<never>((_resolve, reject) => {
        timer = setTimeout(
          () => reject(new Error("RPC_TIMEOUT")), rpcTimeoutMs);
      }),
    ]);
  } finally {
    if (timer !== undefined) clearTimeout(timer);
  }
}

// One run: claim+process chunks until the due set is exhausted
// (idle/partial claim), the drain deadline is reached, or a
// full chunk repeats only already-attempted ids. A candidates
// failure (including its timeout) propagates; a per-application
// process failure is counted and isolated so one poisoned or
// hanging row cannot starve the rest.
export async function runReservationWorkerOnce(
  port: ReservationWorkerPort,
  options: ReservationWorkerOptions = {},
): Promise<ReservationWorkerSummary> {
  const {
    workerId, limit, leaseSeconds, maxDrainMs,
    perApplicationBudgetMs, rpcTimeoutMs,
  } = validated(options);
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
    timedOut: 0,
    deferred: 0,
    idle: true,
  };
  const attempted = new Set<string>();
  const elapsedMs = () => Math.max(0, now() - startedAt);
  for (;;) {
    // Deadline before claiming: never take a fresh lease the
    // budget cannot service. The first claim always runs.
    if (summary.chunks > 0 && elapsedMs() >= maxDrainMs) {
      summary.drainStopped = "time_cap";
      break;
    }
    // Size the claim to the remaining budget at the
    // per-application budget (at least one row, so a slow
    // start still makes progress), so the chunk normally
    // finishes inside both the deadline and its lease even
    // when earlier chunks ran slower than budgeted.
    const remainingMs = Math.max(0, maxDrainMs - elapsedMs());
    const chunkLimit = Math.min(
      limit,
      Math.max(1, Math.ceil(remainingMs / perApplicationBudgetMs)),
    );
    const ids = await withRpcTimeout(
      port.candidates(chunkLimit, workerId, leaseSeconds),
      rpcTimeoutMs,
    );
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
    let deadlineHit = false;
    for (const applicationId of fresh) {
      // Deadline inside the chunk (AUD2-04): stop starting
      // new process calls once the budget is spent instead
      // of finishing a slow chunk whole. Unattempted rows
      // stay leased to this workerId and are deferred to the
      // next run, not abandoned to lease expiry in the loop
      // case (same workerId reclaims its own lease).
      if (elapsedMs() >= maxDrainMs) {
        deadlineHit = true;
        summary.deferred += 1;
        continue;
      }
      attempted.add(applicationId);
      try {
        const result = await withRpcTimeout(
          port.process(applicationId, workerId),
          rpcTimeoutMs,
        );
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
      } catch (error) {
        summary.failed += 1;
        if (error instanceof Error && error.message === "RPC_TIMEOUT") {
          summary.timedOut += 1;
        }
      }
    }
    if (deadlineHit) {
      summary.drainStopped = "time_cap";
      break;
    }
    if (ids.length < chunkLimit) {
      summary.drainStopped = "partial";
      break;
    }
    // Full chunk: more due work may exist. Drain it now; the
    // loop-top deadline check stops the run at the cap and
    // the next loop iteration then starts immediately
    // (deadline scheduling sleeps max(0, interval - elapsed)).
  }
  summary.idle = summary.claimed === 0;
  summary.durationMs = elapsedMs();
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
    options.onRunStart?.(workerId);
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
