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
    consented: () => { throw new Error('payment_pending 아님'); },
  });
  for (const role of ROLES) await barrier.arrive('consented', role);
  assert.equal(barrier.isOpen('consented'), false);
  assert.match(barrier.failure('consented'), /payment_pending/);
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
