// Unit tests for the reservation worker driver
// (../reservation-worker.ts) with a mock port. The server lease /
// advisory protocol itself is covered against a real database by
// reservation-db.mjs and hardening-db.mjs; here the mock
// reproduces its observable contract (claim exclusion, skipped
// on a foreign live lease, reclaim after lease expiry) to pin
// the driver's behavior: idle, batch processing, duplicate-lease
// refusal, restart reclaim, per-application error isolation,
// deadline scheduling, full-batch drain with its time cap and
// no-progress guard, and claim chunk / lease validation
// (AUD-S1-03), plus the AUD2-04 execution budget: deadline
// checks inside a chunk, remaining-budget claim sizing,
// per-RPC timeout, and deferred-row reclaim/restart.
import {test} from 'node:test';
import assert from 'node:assert/strict';
import {
  createReservationWorkerId,
  runReservationWorkerLoop,
  runReservationWorkerOnce,
} from '../reservation-worker.ts';

// In-memory model of the .021 lease contract: candidates claims
// due rows whose lease is absent, expired, or already owned by
// the caller; process refuses ('skipped') a row under another
// worker's live lease and clears the lease when it runs.
function fakeServer(rows) {
  const state = new Map(rows.map(row => [row.id, {
    action: row.action ?? 'expired',
    leaseOwner: null,
    leaseUntil: 0,
    processedBy: [],
  }]));
  let now = 1_000_000;
  const calls = [];
  return {
    calls,
    advance(ms) { now += ms; },
    row(id) { return state.get(id); },
    port: {
      async candidates(limit, workerId, leaseSeconds) {
        calls.push(['candidates', limit, workerId, leaseSeconds]);
        const claimed = [];
        for (const [id, row] of state) {
          if (claimed.length >= limit) break;
          if (row.processedBy.length > 0) continue;
          if (row.leaseOwner !== null && row.leaseUntil > now &&
              row.leaseOwner !== workerId) continue;
          row.leaseOwner = workerId;
          row.leaseUntil = now + leaseSeconds * 1000;
          claimed.push(id);
        }
        return claimed;
      },
      async process(applicationId, workerId) {
        calls.push(['process', applicationId, workerId]);
        const row = state.get(applicationId);
        if (row.leaseOwner !== null && row.leaseOwner !== workerId &&
            row.leaseUntil > now) {
          return {applicationId, action: 'skipped', status: 'consent_complete'};
        }
        row.leaseOwner = null;
        row.leaseUntil = 0;
        row.processedBy.push(workerId);
        return {applicationId, action: row.action};
      },
    },
  };
}

test('idle when no candidates are due', async () => {
  const server = fakeServer([]);
  const summary = await runReservationWorkerOnce(server.port,
    {workerId: 'w-idle'});
  assert.equal(summary.idle, true);
  assert.equal(summary.claimed, 0);
  assert.deepEqual(server.calls.map(call => call[0]), ['candidates']);
});

test('processes each claimed application once and counts actions',
  async () => {
    const server = fakeServer([
      {id: 'app-1', action: 'expired'},
      {id: 'app-2', action: 'acquired'},
      {id: 'app-3', action: 'waiting'},
      {id: 'app-4', action: 'noop'},
    ]);
    const summary = await runReservationWorkerOnce(server.port,
      {workerId: 'w-batch', limit: 10, leaseSeconds: 30});
    assert.deepEqual(
      [summary.claimed, summary.expired, summary.acquired,
       summary.waiting, summary.noop, summary.skipped,
       summary.failed, summary.idle],
      [4, 1, 1, 1, 1, 0, 0, false]);
    // candidates first, then one process call per application,
    // always under the same lease-owner id.
    assert.deepEqual(server.calls[0], ['candidates', 10, 'w-batch', 30]);
    assert.ok(server.calls.slice(1).every(
      call => call[0] === 'process' && call[2] === 'w-batch'));
    for (const id of ['app-1', 'app-2', 'app-3', 'app-4']) {
      assert.deepEqual(server.row(id).processedBy, ['w-batch']);
    }
    // A second run finds nothing left due.
    const again = await runReservationWorkerOnce(server.port,
      {workerId: 'w-batch'});
    assert.equal(again.idle, true);
  });

test('duplicate worker is refused by the live lease, never double-processes',
  async () => {
    const server = fakeServer([{id: 'app-1', action: 'expired'}]);
    // Worker A claims but has not processed yet (batch in flight).
    const claimed = await server.port.candidates(10, 'w-a', 60);
    assert.deepEqual(claimed, ['app-1']);
    // Worker B's run sees no claimable row while A's lease lives.
    const summaryB = await runReservationWorkerOnce(server.port,
      {workerId: 'w-b'});
    assert.equal(summaryB.idle, true);
    // Even a direct process call from B is refused as skipped.
    const refused = await server.port.process('app-1', 'w-b');
    assert.equal(refused.action, 'skipped');
    assert.deepEqual(server.row('app-1').processedBy, []);
    // The lease owner finishes the row exactly once.
    const done = await server.port.process('app-1', 'w-a');
    assert.equal(done.action, 'expired');
    assert.deepEqual(server.row('app-1').processedBy, ['w-a']);
  });

test('skipped process results are counted, not treated as errors',
  async () => {
    const port = {
      async candidates() { return ['app-1', 'app-2']; },
      async process(applicationId) {
        return {applicationId,
          action: applicationId === 'app-1' ? 'skipped' : 'acquired'};
      },
    };
    const summary = await runReservationWorkerOnce(port,
      {workerId: 'w-skip'});
    assert.equal(summary.skipped, 1);
    assert.equal(summary.acquired, 1);
    assert.equal(summary.failed, 0);
  });

test('restart recovers claimed rows after lease expiry', async () => {
  const server = fakeServer([
    {id: 'app-1', action: 'expired'},
    {id: 'app-2', action: 'acquired'},
  ]);
  // Driver instance 1 claims, then dies before processing
  // (simulated by claiming directly and never calling process).
  const claimed = await server.port.candidates(10, 'w-crashed', 30);
  assert.deepEqual(claimed, ['app-1', 'app-2']);
  // A restarted driver (fresh worker id) cannot take the rows
  // while the dead driver's lease is still live...
  const early = await runReservationWorkerOnce(server.port,
    {workerId: 'w-restarted'});
  assert.equal(early.idle, true);
  // ...but reclaims and processes them once the lease expires.
  server.advance(31_000);
  const recovered = await runReservationWorkerOnce(server.port,
    {workerId: 'w-restarted'});
  assert.equal(recovered.claimed, 2);
  assert.equal(recovered.expired, 1);
  assert.equal(recovered.acquired, 1);
  assert.deepEqual(server.row('app-1').processedBy, ['w-restarted']);
  assert.deepEqual(server.row('app-2').processedBy, ['w-restarted']);
});

test('one failing application does not starve the batch', async () => {
  const processed = [];
  const port = {
    async candidates() { return ['app-1', 'app-2', 'app-3']; },
    async process(applicationId) {
      if (applicationId === 'app-2') throw new Error('boom');
      processed.push(applicationId);
      return {applicationId, action: 'expired'};
    },
  };
  const summary = await runReservationWorkerOnce(port,
    {workerId: 'w-errors'});
  assert.deepEqual(processed, ['app-1', 'app-3']);
  assert.equal(summary.expired, 2);
  assert.equal(summary.failed, 1);
});

test('unknown server action counts as failed, not idle', async () => {
  const port = {
    async candidates() { return ['app-1']; },
    async process(applicationId) {
      return {applicationId, action: 'teleported'};
    },
  };
  const summary = await runReservationWorkerOnce(port,
    {workerId: 'w-unknown'});
  assert.equal(summary.failed, 1);
  assert.equal(summary.idle, false);
});

test('candidates failure propagates from a single run', async () => {
  const port = {
    async candidates() { throw new Error('transport down'); },
    async process() { throw new Error('unreachable'); },
  };
  await assert.rejects(
    runReservationWorkerOnce(port, {workerId: 'w-down'}),
    /transport down/);
});

test('loop keeps cadence, survives a failed run, keeps worker id',
  async () => {
    const events = [];
    const sleeps = [];
    let attempt = 0;
    let clock = 0;
    const workerIds = [];
    const port = {
      async candidates(limit, workerId) {
        workerIds.push(workerId);
        attempt += 1;
        clock += 250;
        if (attempt === 2) throw new Error('transport down');
        return attempt === 1 ? ['app-1'] : [];
      },
      async process(applicationId) {
        return {applicationId, action: 'acquired'};
      },
    };
    const {iterations, summaries} = await runReservationWorkerLoop(port, {
      intervalMs: 1000,
      maxIterations: 3,
      now: () => clock,
      sleep: async ms => { sleeps.push(ms); clock += ms; },
      onEvent: event => events.push(event.type),
    });
    assert.equal(iterations, 3);
    assert.equal(summaries.length, 2);
    assert.equal(summaries[0].acquired, 1);
    assert.equal(summaries[1].idle, true);
    // Deadline scheduling: each run consumed 250ms of its
    // 1000ms start-to-start slot, so only the remainder sleeps.
    // Stacking a full interval would stretch cadence to 1250ms.
    assert.deepEqual(sleeps, [750, 750]);
    assert.deepEqual(events,
      ['run_complete', 'run_error', 'run_complete']);
    // One lease-owner identity for the loop's whole lifetime.
    assert.equal(new Set(workerIds).size, 1);
  });

test('loop stops on abort signal without another run', async () => {
  const controller = new AbortController();
  let runs = 0;
  const port = {
    async candidates() { runs += 1; return []; },
    async process() { throw new Error('unreachable'); },
  };
  const {iterations} = await runReservationWorkerLoop(port, {
    intervalMs: 1000,
    signal: controller.signal,
    sleep: async () => { controller.abort(); },
  });
  assert.equal(iterations, 1);
  assert.equal(runs, 1);
});

test('option validation enforces server bounds and 60s cadence',
  async () => {
    const port = {
      async candidates() { return []; },
      async process() { throw new Error('unreachable'); },
    };
    await assert.rejects(runReservationWorkerOnce(port, {limit: 0}),
      /VALIDATION_FAILED/);
    await assert.rejects(runReservationWorkerOnce(port, {limit: 501}),
      /VALIDATION_FAILED/);
    await assert.rejects(
      runReservationWorkerOnce(port, {leaseSeconds: 3601}),
      /VALIDATION_FAILED/);
    await assert.rejects(
      runReservationWorkerOnce(port, {workerId: 'x'.repeat(129)}),
      /VALIDATION_FAILED/);
    await assert.rejects(
      runReservationWorkerLoop(port, {intervalMs: 60_001}),
      /VALIDATION_FAILED/);
    // Claim chunk / lease combination: 500 applications at the
    // default 250ms budget need a 125s lease; 60s would expire
    // mid-chunk. A longer lease or a smaller budget fits.
    await assert.rejects(
      runReservationWorkerOnce(port, {limit: 500, leaseSeconds: 60}),
      /VALIDATION_FAILED/);
    await assert.rejects(
      runReservationWorkerOnce(port, {limit: 100, leaseSeconds: 10}),
      /VALIDATION_FAILED/);
    const fitted = await runReservationWorkerOnce(port,
      {limit: 500, leaseSeconds: 125});
    assert.equal(fitted.idle, true);
    const budgeted = await runReservationWorkerOnce(port,
      {limit: 500, leaseSeconds: 60, perApplicationBudgetMs: 100});
    assert.equal(budgeted.idle, true);
    await assert.rejects(
      runReservationWorkerOnce(port, {maxDrainMs: 0}),
      /VALIDATION_FAILED/);
    await assert.rejects(
      runReservationWorkerOnce(port, {maxDrainMs: 300_001}),
      /VALIDATION_FAILED/);
    await assert.rejects(
      runReservationWorkerOnce(port, {rpcTimeoutMs: 0}),
      /VALIDATION_FAILED/);
    await assert.rejects(
      runReservationWorkerOnce(port, {rpcTimeoutMs: 60_001}),
      /VALIDATION_FAILED/);
    // Exactly 60 seconds is the documented premise bound.
    const {iterations} = await runReservationWorkerLoop(port, {
      intervalMs: 60_000, maxIterations: 1,
      sleep: async () => {},
    });
    assert.equal(iterations, 1);
  });

test('default worker ids are unique per driver instance', () => {
  const ids = new Set(Array.from({length: 100},
    () => createReservationWorkerId()));
  assert.equal(ids.size, 100);
  for (const id of ids) assert.ok(id.length <= 128);
});

test('loop sleeps zero when a run overruns its cadence slot',
  async () => {
    const sleeps = [];
    let clock = 0;
    const port = {
      async candidates() { clock += 1500; return []; },
      async process() { throw new Error('unreachable'); },
    };
    const {iterations} = await runReservationWorkerLoop(port, {
      intervalMs: 1000,
      maxIterations: 3,
      now: () => clock,
      sleep: async ms => { sleeps.push(ms); },
    });
    assert.equal(iterations, 3);
    // max(0, interval - elapsed): an overrun starts the next
    // run immediately instead of adding a full interval.
    assert.deepEqual(sleeps, [0, 0]);
  });

test('run drains full chunks until a partial claim', async () => {
  const chunks = [['a1', 'a2'], ['a3', 'a4'], ['a5']];
  const processed = [];
  const port = {
    async candidates() { return chunks.shift() ?? []; },
    async process(applicationId) {
      processed.push(applicationId);
      return {applicationId, action: 'expired'};
    },
  };
  const summary = await runReservationWorkerOnce(port,
    {workerId: 'w-drain', limit: 2, leaseSeconds: 30});
  assert.deepEqual(processed, ['a1', 'a2', 'a3', 'a4', 'a5']);
  assert.equal(summary.chunks, 3);
  assert.equal(summary.claimed, 5);
  assert.equal(summary.expired, 5);
  assert.equal(summary.drainStopped, 'partial');
  assert.equal(summary.idle, false);
});

test('drain deadline stops inside a slow chunk, deferring the rest',
  async () => {
  let clock = 0;
  let claims = 0;
  const port = {
    async candidates() {
      claims += 1;
      return ['app-' + claims + 'a', 'app-' + claims + 'b'];
    },
    async process(applicationId) {
      clock += 400;
      return {applicationId, action: 'waiting'};
    },
  };
  const summary = await runReservationWorkerOnce(port, {
    workerId: 'w-cap', limit: 2, leaseSeconds: 30,
    maxDrainMs: 1000, now: () => clock,
  });
  // Chunk 1 ends at 800ms (< cap, drain continues). In chunk
  // 2 the first process starts at 800ms and ends at 1200ms;
  // the deadline is then spent, so the second claimed row is
  // deferred under this driver's lease instead of finishing
  // the chunk whole past the cap (AUD2-04: .022 ended at
  // 1600ms). Overshoot is one in-flight RPC.
  assert.equal(summary.chunks, 2);
  assert.equal(summary.claimed, 4);
  assert.equal(summary.waiting, 3);
  assert.equal(summary.deferred, 1);
  assert.equal(summary.drainStopped, 'time_cap');
  assert.equal(summary.durationMs, 1200);
});

test('claim chunk is sized to the remaining drain budget', async () => {
  let clock = 0;
  let next = 0;
  const claimLimits = [];
  const port = {
    async candidates(limit) {
      claimLimits.push(limit);
      return Array.from({length: limit},
        () => 'app-' + (next += 1));
    },
    async process(applicationId) {
      clock += 100;
      return {applicationId, action: 'expired'};
    },
  };
  const summary = await runReservationWorkerOnce(port, {
    workerId: 'w-sizing', limit: 100, leaseSeconds: 60,
    maxDrainMs: 1000, perApplicationBudgetMs: 250,
    now: () => clock,
  });
  // Remaining budget 1000/600/300/100ms at 250ms per
  // application sizes claims 4/3/2/1; the run stops at the
  // deadline with no deferred rows and no overshoot.
  assert.deepEqual(claimLimits, [4, 3, 2, 1]);
  assert.equal(summary.claimed, 10);
  assert.equal(summary.expired, 10);
  assert.equal(summary.deferred, 0);
  assert.equal(summary.drainStopped, 'time_cap');
  assert.equal(summary.durationMs, 1000);
});

test('slow RPCs stop at the deadline instead of finishing the chunk',
  async () => {
    let clock = 0;
    const port = {
      async candidates(limit) {
        return Array.from({length: limit},
          (_unused, index) => 'app-' + index);
      },
      async process(applicationId) {
        clock += 400;
        return {applicationId, action: 'expired'};
      },
    };
    const summary = await runReservationWorkerOnce(port, {
      workerId: 'w-slow', limit: 10, leaseSeconds: 30,
      maxDrainMs: 1000, perApplicationBudgetMs: 250,
      now: () => clock,
    });
    // Claim sized to 4; processes start at 0/400/800ms and
    // the fourth is deferred at 1200ms. .022 claimed and
    // processed all 10 (4000ms against a 1000ms cap).
    assert.equal(summary.chunks, 1);
    assert.equal(summary.claimed, 4);
    assert.equal(summary.expired, 3);
    assert.equal(summary.deferred, 1);
    assert.equal(summary.drainStopped, 'time_cap');
    assert.equal(summary.durationMs, 1200);
  });

test('hanging process RPC times out and the batch continues',
  async () => {
    const port = {
      async candidates() { return ['app-hang', 'app-ok']; },
      async process(applicationId) {
        if (applicationId === 'app-hang') {
          return new Promise(() => {});
        }
        return {applicationId, action: 'expired'};
      },
    };
    const started = Date.now();
    const summary = await runReservationWorkerOnce(port, {
      workerId: 'w-hang', limit: 2, leaseSeconds: 30,
      rpcTimeoutMs: 50,
    });
    assert.equal(summary.failed, 1);
    assert.equal(summary.timedOut, 1);
    assert.equal(summary.expired, 1);
    assert.ok(Date.now() - started < 2000,
      'run must not wait on the hanging RPC');
  });

test('hanging candidates RPC times out as a run error', async () => {
  const port = {
    async candidates() { return new Promise(() => {}); },
    async process() { throw new Error('unreachable'); },
  };
  await assert.rejects(
    runReservationWorkerOnce(port,
      {workerId: 'w-hang-claim', rpcTimeoutMs: 50}),
    /RPC_TIMEOUT/);
});

test('deferred rows are reclaimed next run and after restart',
  async () => {
    const server = fakeServer([
      {id: 'app-1'}, {id: 'app-2'}, {id: 'app-3'}, {id: 'app-4'},
    ]);
    let clock = 0;
    const slowPort = {
      candidates: server.port.candidates,
      async process(applicationId, workerId) {
        clock += 400;
        return server.port.process(applicationId, workerId);
      },
    };
    const options = {
      limit: 4, leaseSeconds: 30, maxDrainMs: 1000,
      perApplicationBudgetMs: 250, now: () => clock,
    };
    const first = await runReservationWorkerOnce(slowPort,
      {...options, workerId: 'w-defer'});
    assert.equal(first.expired, 3);
    assert.equal(first.deferred, 1);
    // A restarted driver (fresh id) cannot take the deferred
    // row while the first driver's lease lives...
    const blocked = await runReservationWorkerOnce(slowPort,
      {...options, workerId: 'w-restarted-defer'});
    assert.equal(blocked.idle, true);
    assert.deepEqual(server.row('app-4').processedBy, []);
    // ...the same driver reclaims its own lease immediately
    // on the next run (the loop case)...
    const second = await runReservationWorkerOnce(slowPort,
      {...options, workerId: 'w-defer'});
    assert.equal(second.expired, 1);
    assert.deepEqual(server.row('app-4').processedBy, ['w-defer']);
    for (const id of ['app-1', 'app-2', 'app-3', 'app-4']) {
      assert.equal(server.row(id).processedBy.length, 1);
    }
  });

test('drain does not re-process waiting or failed ids', async () => {
  // A waiting row keeps its lease cleared server-side and a
  // failed row stays leased to this driver, so the next claim
  // can return the same full chunk. The drain must stop
  // instead of spinning on it until the time cap.
  let claims = 0;
  const processed = [];
  const port = {
    async candidates() {
      claims += 1;
      return ['app-1', 'app-2'];
    },
    async process(applicationId) {
      processed.push(applicationId);
      if (applicationId === 'app-2') throw new Error('boom');
      return {applicationId, action: 'waiting'};
    },
  };
  const summary = await runReservationWorkerOnce(port,
    {workerId: 'w-spin', limit: 2, leaseSeconds: 30});
  assert.deepEqual(processed, ['app-1', 'app-2']);
  assert.equal(claims, 2);
  assert.equal(summary.chunks, 2);
  assert.equal(summary.claimed, 2);
  assert.equal(summary.waiting, 1);
  assert.equal(summary.failed, 1);
  assert.equal(summary.drainStopped, 'no_progress');
});

test('drain continues past repeated ids to fresh work', async () => {
  const chunks = [['app-1', 'app-2'], ['app-1', 'app-3'], []];
  const processed = [];
  const port = {
    async candidates() { return chunks.shift() ?? []; },
    async process(applicationId) {
      processed.push(applicationId);
      return {applicationId, action: 'waiting'};
    },
  };
  const summary = await runReservationWorkerOnce(port,
    {workerId: 'w-mixed', limit: 2, leaseSeconds: 30});
  assert.deepEqual(processed, ['app-1', 'app-2', 'app-3']);
  assert.equal(summary.claimed, 3);
  assert.equal(summary.drainStopped, 'partial');
});
