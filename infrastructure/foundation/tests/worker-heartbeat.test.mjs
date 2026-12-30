// S4-B4 heartbeat reporter: stage status derivation, outcome
// mapping and fail-open reporting. The server fencing contract is
// covered in worker-ops-db.mjs.
import assert from 'node:assert/strict';
import test from 'node:test';
import {
  createHeartbeatReporter, runOutcome, stageResult,
} from '../worker-heartbeat.mjs';

test('stage status distinguishes failure, timeout, busy and deferred', () => {
  assert.equal(stageResult({completed: 3, failed: 0}).status, 'succeeded');
  assert.equal(stageResult({completed: 3, failed: 1}).status, 'failed');
  assert.equal(
    stageResult({claimed: 2, failed: 2, timedOut: 2}).status, 'timed_out');
  assert.equal(
    stageResult({claimed: 2, failed: 3, timedOut: 2}).status, 'failed');
  assert.equal(stageResult({failed: 0}, {busy: true}).status, 'busy');
  assert.equal(
    stageResult({failed: 0, deferred: 4}).status, 'deferred');
  assert.equal(stageResult({}, {failed: true}).status, 'failed');
  // Refund unknown outcomes require reconciliation: stage failure
  // even though no call threw, matching the driver exit predicate.
  assert.equal(
    stageResult({claimed: 1, succeeded: 0, failed: 0, unknown: 1,
      errors: 0}).status, 'failed');
  assert.equal(
    stageResult({claimed: 1, succeeded: 0, failed: 0, unknown: 0,
      errors: 1}).status, 'failed');
});

test('stage counts drop non-aggregate values', () => {
  const result = stageResult({
    completed: 2, busy: true, note: 'text', negative: -1,
    fractional: 1.5, huge: 1000001, 'bad key': 1,
  }, {busy: true});
  assert.deepEqual(result.counts, {completed: 2});
});

test('run outcome maps stage failures', () => {
  assert.equal(runOutcome({
    reservation: stageResult({failed: 0}),
    group: stageResult({failed: 0}, {busy: true}),
  }), 'succeeded');
  assert.equal(runOutcome({
    reservation: stageResult({failed: 1}),
    meeting: stageResult({failed: 0}),
  }), 'partial_failure');
  assert.equal(runOutcome({
    reservation: stageResult({}, {failed: true}),
  }), 'failed');
  assert.equal(runOutcome({
    reservation: stageResult({failed: 1, timedOut: 1}),
    meeting: stageResult({failed: 0}),
  }), 'partial_failure');
});

test('reporter is fail-open and fences through the server result', async () => {
  const calls = [];
  const reporter = createHeartbeatReporter({
    kind: 'lifecycle',
    instanceId: 'lifecycle-test',
    rpc: async (name, body) => {
      calls.push([name, body]);
      if (name === 'worker_heartbeat_begin') return {recorded: true};
      return {recorded: false}; // superseded run: fenced server-side
    },
  });
  assert.equal(await reporter.begin(), true);
  assert.equal(await reporter.finish(
    {meeting: stageResult({completed: 1, failed: 0})}, 1234), false);
  assert.equal(calls[1][1].p_outcome, 'succeeded');
  assert.equal(calls[1][1].p_duration_ms, 1234);
  assert.equal(calls[0][1].p_run_id, calls[1][1].p_run_id);
});

test('reporter never rejects when the transport fails', async () => {
  const reporter = createHeartbeatReporter({
    kind: 'reservation',
    instanceId: 'reservation-test',
    rpc: async () => { throw new Error('TRANSPORT_FAILED'); },
  });
  assert.equal(await reporter.begin(), false);
  assert.equal(await reporter.finish(
    {reservation: stageResult({failed: 0})}, 10), false);
});

test('finish waits for a fire-and-forget begin', async () => {
  const order = [];
  const reporter = createHeartbeatReporter({
    kind: 'reservation',
    instanceId: 'reservation-loop',
    rpc: async name => {
      await new Promise(resolve => setTimeout(resolve, 5));
      order.push(name);
      return {recorded: true};
    },
  });
  void reporter.begin();
  assert.equal(await reporter.finish(
    {reservation: stageResult({failed: 0})}, 10), true);
  assert.deepEqual(order,
    ['worker_heartbeat_begin', 'worker_heartbeat_finish']);
});
