// Pure stage barrier for the 4-person screen journey; no stack
// access, unit-tested in screen-journey-barrier.test.mjs.
import assert from 'node:assert/strict';

export const ROLES = ['A', 'B', 'C', 'D'];
export const STAGES = [
  'registered', 'invite-links', 'team-formed', 'plan-published',
  'applied', 'consented', 'pay-intents', 'meeting-confirmed',
  'venue-set', 'question-sent', 'question-answered', 'chat-open', 'chat-sent',
  'attendance-window', 'checked-in', 'attended', 'interest-seeded', 'after-requested', 'after-accepted',
  'retention-open', 'group-retained', 'waiver-confirmed',
  'paid-consented', 'reunion-pay-intents', 'reunion-confirmed',
  'group-left', 'reentered',
];

/// Pure barrier state machine, unit-tested without a stack.
export class JourneyBarrier {
  constructor(hooks = {}) {
    this.hooks = hooks;
    this.arrived = new Map(STAGES.map(s => [s, new Set()]));
    this.open = new Set();
    this.values = new Map();
    this.failures = new Map();
    this.inFlight = new Map();
  }
  async arrive(stage, role) {
    assert.ok(this.arrived.has(stage), 'unknown stage ' + stage);
    assert.ok(ROLES.includes(role), 'unknown role ' + role);
    const index = STAGES.indexOf(stage);
    assert.ok(index === 0 || this.open.has(STAGES[index - 1]),
      'previous stage not open: ' + STAGES[index - 1]);
    this.arrived.get(stage).add(role);
    if (this.arrived.get(stage).size === ROLES.length
        && !this.open.has(stage) && !this.failures.has(stage)) {
      // Atomic guard: check-and-set with no await between, so
      // concurrent duplicate arrivals share one hook execution
      // and one result. The settled promise is kept, so the hook
      // runs at most once per stage even after failure.
      if (!this.inFlight.has(stage)) {
        this.inFlight.set(stage, (async () => {
          try {
            await this.hooks[stage]?.(this);
            this.open.add(stage);
          } catch (error) {
            this.failures.set(stage, String(error?.message ?? error));
            console.error('CHECKPOINT FAIL', stage, this.failures.get(stage));
          }
        })());
      }
      await this.inFlight.get(stage);
    }
    return this.isOpen(stage);
  }
  isOpen(stage) { return this.open.has(stage); }
  failure(stage) { return this.failures.get(stage) ?? null; }
}

