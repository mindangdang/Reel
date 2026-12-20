import assert from 'node:assert/strict';
import { test } from 'node:test';
import { actor, canonical, failure, safeLog, uuid } from '../shared.ts';

test('authenticated actor comes only from verifier', async () => {
  const id = '00000000-0000-4000-8000-000000000001';
  assert.deepEqual(await actor('Bearer synthetic', async () => ({ id, role: 'authenticated', isAnonymous: false })), { id, role: 'authenticated', isAnonymous: false });
  await assert.rejects(actor(null, async () => { throw new Error('must not call'); }), /UNAUTHENTICATED/);
  await assert.rejects(actor('Bearer forged', async () => null), /UNAUTHENTICATED/);
  await assert.rejects(actor('Bearer invalid', async () => ({ id: 'invalid', role: 'authenticated', isAnonymous: false })), /UNAUTHENTICATED/);
  assert.throws(() => uuid('not uuid'), /VALIDATION_FAILED/);
  await assert.rejects(actor('Bearer anonymous', async () => ({ id, role: 'authenticated', isAnonymous: true } as never)), /UNAUTHENTICATED/);
  await assert.rejects(actor('Bearer data', async () => { throw new Error('sensitive token'); }), /PROVIDER_UNAVAILABLE/);
});
test('canonical deterministic typed fields, null distinct from absent', () => {
  assert.equal(canonical({ b: 'e\u0301', a: 1 }), canonical({ a: 1, b: 'é' }));
  assert.notEqual(canonical({ a: null }), canonical({}));
  assert.notEqual(canonical([1, 2]), canonical([2, 1]));
  assert.throws(() => canonical({ é: 1, é: 2 }), /VALIDATION_FAILED/);
  assert.throws(() => canonical(1.5), /VALIDATION_FAILED/);
});
test('fixed error and log contain no request body or token', () => {
  const result = JSON.stringify(failure('INTERNAL'));
  assert.equal(result, '{"error":{"code":"INTERNAL","message":"Internal error"}}');
  assert.equal(safeLog('request_failed', 503), '{"event":"request_failed","status":503}');
  assert.deepEqual(failure('secret' as never), failure('INTERNAL'));
  assert.equal(safeLog('secret' as never, NaN), '{"event":"request_failed","status":500}');
});
