import assert from 'node:assert/strict';
import { test } from 'node:test';
import {
  buildExpoMessage, chunk, classifyReceipt, classifyTicket, ordinaryKindForPath,
  retryDelaySeconds, validateReelComm,
} from './push-delivery.ts';

const groupId = '44444444-4444-4444-8444-444444444444';
const comm = {
  v: 1 as const, kind: 'group_message' as const,
  eventId: '11111111-1111-4111-8111-111111111111',
  messageId: '22222222-2222-4222-8222-222222222222',
  sender: { id: '33333333-3333-4333-8333-333333333333', name: '민준', avatarPath: 'u/photo.jpg' },
  conversation: { id: groupId, type: 'group' as const, groupName: '주말 모임', others: [] },
  path: `/group/${groupId}`,
};

test('validateReelComm accepts eligible kinds and rejects fakes', () => {
  assert.ok(validateReelComm(comm));
  assert.ok(validateReelComm({ ...comm, kind: 'moment_reply' }));
  assert.equal(validateReelComm({ ...comm, kind: 'system' }), null);
  assert.equal(validateReelComm({ ...comm, kind: 'direct_message' }), null);
  assert.equal(validateReelComm({ ...comm, v: 2 }), null);
  assert.equal(validateReelComm(null), null);
});

test('buildExpoMessage marks comm payloads mutable with thread/collapse ids', () => {
  const built = buildExpoMessage({
    to: 'ExponentPushToken[x]', title: '새 그룹 활동', body: '그룹에 새로운 소식이 있어요.',
    data: { v: 1, eventId: comm.eventId, kind: 'group_message', path: comm.path, reelComm: comm },
  }, 3);
  assert.equal(built.mutableContent, true);
  assert.equal(built.channelId, 'messages');
  assert.equal(built.badge, 3);
  assert.equal(built.threadId, `conv-${groupId}`);
  assert.equal(built.collapseId, `conv-${groupId}`);
});

test('guard-rechecked comm without claim envelope keeps comm and derives envelope', () => {
  const built = buildExpoMessage({
    to: 'ExponentPushToken[x]', title: '새 그룹 활동', body: '그룹에 새로운 소식이 있어요.',
    // guard_v16_group_push shape: path/conversationId/reelComm, no v/eventId/kind.
    data: { path: comm.path, conversationId: groupId, reelComm: comm } as never,
  }, 1);
  assert.equal(built.mutableContent, true);
  assert.equal(built.data.kind, 'group_message');
  assert.equal(built.data.eventId, comm.eventId);
  assert.ok(built.data.reelComm);
});

test('ordinary events never carry reelComm and use the default channel', () => {
  const built = buildExpoMessage({
    to: 'ExponentPushToken[x]', title: '초대', body: '초대가 도착했어요.',
    data: { v: 1, eventId: comm.eventId, kind: 'invite', path: '/groups', reelComm: comm },
  }, undefined);
  assert.equal(built.data.reelComm, undefined);
  assert.equal(built.mutableContent, undefined);
  assert.equal(built.channelId, 'default');
});

test('oversized payloads degrade instead of exceeding the provider cap', () => {
  const built = buildExpoMessage({
    to: 'ExponentPushToken[x]', title: 't', body: 'b'.repeat(3000),
    data: {
      v: 1, eventId: comm.eventId, kind: 'group_message', path: comm.path,
      reelComm: { ...comm, preview: '가'.repeat(160) },
    },
  }, undefined);
  assert.ok(new TextEncoder().encode(JSON.stringify(built)).length <= 4096);
});

test('ordinaryKindForPath classifies legacy destinations', () => {
  assert.equal(ordinaryKindForPath('/deposit/abc'), 'deposit');
  assert.equal(ordinaryKindForPath('/checkin/abc'), 'checkin');
  assert.equal(ordinaryKindForPath('/meeting/abc'), 'appointment');
  assert.equal(ordinaryKindForPath('/groups'), 'invite');
  assert.equal(ordinaryKindForPath(undefined), 'system');
});

test('ticket classification', () => {
  assert.deepEqual(classifyTicket({ status: 'ok', id: 't1' }), { state: 'ticketed', ticketId: 't1' });
  assert.equal(classifyTicket({ status: 'error', details: { error: 'DeviceNotRegistered' } }).state, 'invalid_token');
  assert.equal(classifyTicket({ status: 'error', details: { error: 'MessageTooBig' } }).state, 'failed');
  assert.equal(classifyTicket(undefined).state, 'retry');
});

test('receipt classification', () => {
  assert.equal(classifyReceipt({ status: 'ok' })?.state, 'receipt_ok');
  assert.equal(classifyReceipt({ status: 'error', details: { error: 'DeviceNotRegistered' } })?.state, 'invalid_token');
  assert.equal(classifyReceipt({ status: 'error', details: { error: 'MessageRateExceeded' } })?.state, 'retry');
  assert.equal(classifyReceipt({ status: 'error', details: { error: 'InvalidCredentials' } })?.state, 'config_error');
  assert.equal(classifyReceipt({ status: 'error', details: { error: 'MismatchSenderId' } })?.state, 'config_error');
  assert.equal(classifyReceipt(undefined), null);
});

test('retry backoff is bounded and grows', () => {
  const first = retryDelaySeconds(1, 'delivery-a');
  const later = retryDelaySeconds(4, 'delivery-a');
  assert.ok(first >= 30 && first < 60);
  assert.ok(later > first && later <= 3630);
  assert.equal(retryDelaySeconds(1, 'delivery-a'), first); // deterministic
});

test('chunk respects provider batch limits', () => {
  assert.deepEqual(chunk([1, 2, 3, 4, 5], 2).map((batch) => batch.length), [2, 2, 1]);
  assert.deepEqual(chunk([], 100), []);
});
