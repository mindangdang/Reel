// Heartbeat reporting for worker drivers (S4-B4).
//
// Reporting is observability only: every call is fail-open so a
// heartbeat outage can never change a reservation, meeting, group
// or refund outcome, suppress a later stage, or alter the driver's
// exit code. The stdout structured log stays the local record; the
// server row (.044) is what operators read through .046.
//
// Fencing lives server-side: begin supersedes the instance's
// previous run and finish only lands for the current run_id, so a
// late finish from a superseded run returns recorded=false.

export function stageResult(counts, {failed = false, busy = false} = {}) {
  const timedOut = counts?.timedOut ?? 0;
  // Refund unknown outcomes need reconciliation, so they count as
  // stage failure for outcome purposes (matching the driver exit
  // predicate), even though no call threw.
  const failedCount = (counts?.failed ?? 0) + (counts?.errors ?? 0)
    + (counts?.unknown ?? 0);
  let status = 'succeeded';
  if (failed || failedCount > 0) {
    // A stage whose only failures are RPC timeouts is reported as
    // timed_out so operators can tell a hang from a hard failure.
    status = !failed && timedOut > 0 && failedCount === timedOut
      ? 'timed_out' : 'failed';
  } else if (busy) {
    status = 'busy';
  } else if ((counts?.deferred ?? 0) > 0) {
    status = 'deferred';
  }
  const clean = {};
  for (const [key, value] of Object.entries(counts ?? {})) {
    if (/^[a-z][a-zA-Z]{0,31}$/.test(key)
        && Number.isInteger(value) && value >= 0 && value <= 1000000) {
      clean[key] = value;
    }
  }
  return {status, counts: clean};
}

export function runOutcome(stages) {
  const statuses = Object.values(stages).map(stage => stage.status);
  const failed = statuses.filter(
    status => status === 'failed' || status === 'timed_out').length;
  if (failed === 0) return 'succeeded';
  return failed === statuses.length ? 'failed' : 'partial_failure';
}

// rpc: (name, body) => Promise<data>, already deadline-bounded by
// the caller's transport. Returns a reporter whose begin/finish
// resolve to booleans and never reject.
export function createHeartbeatReporter({rpc, kind, instanceId}) {
  let runId = null;
  let begun = null;
  return {
    begin() {
      runId = crypto.randomUUID();
      const id = runId;
      begun = (async () => {
        try {
          const data = await rpc('worker_heartbeat_begin', {
            p_worker_kind: kind,
            p_instance_id: instanceId,
            p_run_id: id,
          });
          return data?.recorded === true;
        } catch {
          return false;
        }
      })();
      return begun;
    },
    async finish(stages, durationMs) {
      if (runId === null) return false;
      // A fire-and-forget begin (loop drivers) must land before the
      // finish CAS, or the finish would fence against itself.
      await begun;
      try {
        const data = await rpc('worker_heartbeat_finish', {
          p_worker_kind: kind,
          p_instance_id: instanceId,
          p_run_id: runId,
          p_outcome: runOutcome(stages),
          p_stages: stages,
          p_duration_ms: Math.max(0, Math.min(3600000, Math.round(durationMs))),
        });
        return data?.recorded === true;
      } catch {
        return false;
      }
    },
  };
}
