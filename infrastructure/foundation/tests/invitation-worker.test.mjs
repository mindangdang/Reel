import {test} from 'node:test';
import assert from 'node:assert/strict';
import {LocalWorkerPort} from '../local-worker.ts';
import {runInvitationWorkerOnce} from '../invitation-worker.ts';

const key = 'a'.repeat(64);
const token = 'b'.repeat(64);

function fakePort() {
  const calls = [];
  const db = {
    async claim() {
      calls.push(['claim']);
      return {
        intent: {id: 'event', aggregateId: 'invitation', recipientEpoch: 0n},
        fence: 'fence',
        committed: false,
      };
    },
    async reauthorize(id, fence) {
      calls.push(['reauthorize', id, fence]);
      return true;
    },
    async commitLocal(id, fence, result, retry) {
      calls.push(['commit', id, fence, result, retry]);
      return true;
    },
    async ack(id, fence) {
      calls.push(['ack', id, fence]);
      return true;
    },
  };
  return {port: new LocalWorkerPort(db, 60, 0), calls};
}

test('sms fake delivery requires resolvable protected secret', async () => {
  const {port, calls} = fakePort();
  const result = await runInvitationWorkerOnce(port, {
    async describe() {
      return {
        eventId: 'event', eventType: 'formation.delivery.sms',
        channel: 'sms', invitationId: 'invitation', issuerId: 'issuer',
        generation: 1n, attempt: 1n,
      };
    },
    async secret(invitationId, issuerId, secretKey) {
      assert.equal(invitationId, 'invitation');
      assert.equal(issuerId, 'issuer');
      assert.equal(secretKey, key);
      return {token, phone: '+821012345678'};
    },
  }, 'accepted', key);
  assert.equal(result, 'acked');
  assert.deepEqual(calls.map(call => call[0]),
    ['claim', 'reauthorize', 'commit', 'ack']);
  assert.equal(calls[2][3], 'accepted');
});

test('unresolvable secret becomes rejected, never accepted', async () => {
  const {port, calls} = fakePort();
  const result = await runInvitationWorkerOnce(port, {
    async describe() {
      return {
        eventId: 'event', eventType: 'formation.delivery.link_share',
        channel: 'link_share', invitationId: 'invitation',
        issuerId: 'issuer', generation: 2n, attempt: 1n,
      };
    },
    async secret() { return null; },
  }, 'accepted', key);
  assert.equal(result, 'acked');
  assert.equal(calls[2][3], 'rejected');
});

test('member push and notifications do not need a delivery secret', async () => {
  const {port, calls} = fakePort();
  const result = await runInvitationWorkerOnce(port, {
    async describe() {
      return {
        eventId: 'event', eventType: 'formation.delivery.member_push',
        channel: 'member_push', invitationId: 'invitation',
        issuerId: 'issuer', generation: 1n, attempt: 1n,
      };
    },
    async secret() { throw new Error('secret must not be resolved'); },
  }, 'accepted', key);
  assert.equal(result, 'acked');
  assert.equal(calls[2][3], 'accepted');
});
