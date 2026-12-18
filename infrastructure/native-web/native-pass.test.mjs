import assert from 'node:assert/strict';
import { test } from 'node:test';
import { passBridgeInput } from './native-pass.mjs';

test('PASS bridge keeps one attempt and an app-owned callback', () => {
  const id = '10000000-0000-4000-8000-000000000001';
  const search = 'identityVerificationId=pass-' + id;
  assert.deepEqual(passBridgeInput(search+'&redirect=https%3A%2F%2Fexample.invalid'), {
    callback: 'reel://pass-callback?attempt='+id,
  });
  assert.equal(passBridgeInput(search+'&storeId=store-123&channelKey=channel-456').identityVerificationId,'pass-'+id);
  assert.equal(passBridgeInput(search+'&'+search),null);
  assert.equal(passBridgeInput(search+'&storeId=store-123'),null);
  assert.equal(passBridgeInput('identityVerificationId=pass-invalid'),null);
});
