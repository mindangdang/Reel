// Contract tests for the 4-person screen-journey barrier. These run
// in CI without a stack; the live journey itself is Owner-Mac only
// (run-screen-journey.sh) and stays NOT_RUN until executed there.
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import test from 'node:test';
import {JourneyBarrier, ROLES, STAGES} from './screen-journey-barrier.mjs';

test('stage opens only after all four roles arrive and hook passes', async () => {
  let hooked = 0;
  const barrier = new JourneyBarrier({registered: () => { hooked++; }});
  for (const role of ROLES.slice(0, 3)) {
    assert.equal(await barrier.arrive('registered', role), false);
  }
  assert.equal(barrier.isOpen('registered'), false);
  assert.equal(await barrier.arrive('registered', 'D'), true);
  assert.equal(hooked, 1);
  // Duplicate arrival never re-runs the fixture hook.
  await barrier.arrive('registered', 'D');
  assert.equal(hooked, 1);
});

test('hook failure keeps the stage closed and records the failure', async () => {
  const barrier = new JourneyBarrier({
    registered: () => { throw new Error('payment_pending 아님'); },
  });
  for (const role of ROLES) await barrier.arrive('registered', role);
  assert.equal(barrier.isOpen('registered'), false);
  assert.match(barrier.failure('registered'), /payment_pending/);
});

function deferred() {
  let resolve, reject;
  const promise = new Promise((res, rej) => { resolve = res; reject = rej; });
  return {promise, resolve, reject};
}

test('concurrent duplicate arrivals from the last role run the hook once', async () => {
  const gate = deferred();
  let hooked = 0;
  const barrier = new JourneyBarrier({
    registered: async () => { hooked++; await gate.promise; },
  });
  for (const role of ROLES.slice(0, 3)) await barrier.arrive('registered', role);
  const pending = [
    barrier.arrive('registered', 'D'),
    barrier.arrive('registered', 'D'),
    barrier.arrive('registered', 'D'),
  ];
  gate.resolve();
  assert.deepEqual(await Promise.all(pending), [true, true, true]);
  assert.equal(hooked, 1);
});

test('re-request from another role during hook execution shares the result', async () => {
  const gate = deferred();
  let hooked = 0;
  const barrier = new JourneyBarrier({
    registered: async () => { hooked++; await gate.promise; },
  });
  for (const role of ROLES.slice(0, 3)) await barrier.arrive('registered', role);
  const last = barrier.arrive('registered', 'D');
  const again = barrier.arrive('registered', 'A');
  assert.equal(barrier.isOpen('registered'), false);
  gate.resolve();
  assert.deepEqual(await Promise.all([last, again]), [true, true]);
  assert.equal(hooked, 1);
});

test('duplicate arrivals during hook failure share one failure', async () => {
  const gate = deferred();
  let hooked = 0;
  const barrier = new JourneyBarrier({
    registered: async () => { hooked++; await gate.promise; throw new Error('checkpoint boom'); },
  });
  for (const role of ROLES.slice(0, 3)) await barrier.arrive('registered', role);
  const pending = [
    barrier.arrive('registered', 'D'),
    barrier.arrive('registered', 'D'),
    barrier.arrive('registered', 'A'),
  ];
  gate.resolve();
  assert.deepEqual(await Promise.all(pending), [false, false, false]);
  assert.equal(hooked, 1);
  assert.match(barrier.failure('registered'), /checkpoint boom/);
});

test('sync-throwing hook under concurrent duplicates still runs once', async () => {
  let hooked = 0;
  const barrier = new JourneyBarrier({
    registered: () => { hooked++; throw new Error('sync boom'); },
  });
  for (const role of ROLES.slice(0, 3)) await barrier.arrive('registered', role);
  const results = await Promise.all([
    barrier.arrive('registered', 'D'),
    barrier.arrive('registered', 'D'),
  ]);
  assert.deepEqual(results, [false, false]);
  assert.equal(hooked, 1);
});

test('after failure, re-arrival never re-runs the hook or opens the stage', async () => {
  let hooked = 0;
  const barrier = new JourneyBarrier({
    registered: () => { hooked++; throw new Error('permanent'); },
  });
  for (const role of ROLES) await barrier.arrive('registered', role);
  for (const role of ROLES) {
    assert.equal(await barrier.arrive('registered', role), false);
  }
  assert.equal(hooked, 1);
  assert.equal(barrier.isOpen('registered'), false);
  assert.match(barrier.failure('registered'), /permanent/);
});

test('next stage entry is blocked until the previous stage opens', async () => {
  const gate = deferred();
  const barrier = new JourneyBarrier({
    registered: async () => { await gate.promise; },
  });
  await assert.rejects(() => barrier.arrive('invite-links', 'A'),
    /previous stage/);
  for (const role of ROLES.slice(0, 3)) await barrier.arrive('registered', role);
  const last = barrier.arrive('registered', 'D');
  // Previous hook still in flight: next stage still blocked.
  await assert.rejects(() => barrier.arrive('invite-links', 'A'),
    /previous stage/);
  gate.resolve();
  assert.equal(await last, true);
  assert.equal(await barrier.arrive('invite-links', 'A'), false);
});

test('unknown stage or role is rejected, never silently opened', async () => {
  const barrier = new JourneyBarrier();
  await assert.rejects(() => barrier.arrive('nope', 'A'));
  await assert.rejects(() => barrier.arrive('registered', 'E'));
});

test('Swift journey syncs exactly the barrier stages, in order', () => {
  const swift = readFileSync(new URL(
    '../../../ios/ReelUITests/ScreenJourneyTests.swift', import.meta.url), 'utf8');
  const synced = [...swift.matchAll(/sync\("([a-z-]+)"\)/g)].map(m => m[1]);
  assert.deepEqual([...new Set(synced)], STAGES,
    'every barrier stage must be synced from the screen test, no extras');
});

test('harness requires live execution and preserves evidence', () => {
  const script = readFileSync(new URL(
    '../run-screen-journey.sh', import.meta.url), 'utf8');
  assert.match(script, /REEL_LOCAL_LIVE_REQUIRED/);
  assert.match(script, /xcresult/);
  assert.match(script, /passedTests/);
  assert.doesNotMatch(script, /supabase.*link|db push|--linked/);
});
