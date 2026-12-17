import { describe, expect, it } from '@jest/globals';
import {
  isCommunicationEligible, parsePushData, shouldSuppressForeground, tapDedupeKey,
  pendingPushTap, validatedDestination,
} from '@/lib/push-contract';

const eventId = '11111111-1111-4111-8111-111111111111';
const messageId = '22222222-2222-4222-8222-222222222222';
const senderId = '33333333-3333-4333-8333-333333333333';
const groupId = '44444444-4444-4444-8444-444444444444';
const otherId = '55555555-5555-4555-8555-555555555555';

const groupComm = {
  v: 1, kind: 'group_message', eventId, messageId,
  sender: { id: senderId, name: '민준', avatarUrl: 'https://example.supabase.co/storage/v1/object/sign/x?t=1', avatarExpiresAt: '2026-12-17T07:00:00+00:00' },
  conversation: { id: groupId, type: 'group', groupName: '주말 모임', others: [{ id: otherId, name: '서연' }] },
  path: `/group/${groupId}`,
};

describe('push payload contract', () => {
  it('accepts a valid group communication payload', () => {
    const data = parsePushData({ v: 1, eventId, kind: 'group_message', path: `/group/${groupId}`, conversationId: groupId, reelComm: groupComm });
    expect(data?.reelComm?.sender.name).toBe('민준');
  });

  it('rejects reelComm on ordinary events (never fake system events as people)', () => {
    for (const kind of ['invite', 'matching', 'appointment', 'deposit', 'checkin', 'system', 'digest', 'reaction', 'moment_post'] as const) {
      expect(isCommunicationEligible(kind)).toBe(false);
      expect(parsePushData({ v: 1, eventId, kind, reelComm: { ...groupComm, kind: 'group_message' } })).toBeNull();
    }
  });

  it('accepts direct and moment-reply kinds, rejects mismatched conversation type', () => {
    expect(isCommunicationEligible('direct_message')).toBe(true);
    expect(isCommunicationEligible('moment_reply')).toBe(true);
    expect(parsePushData({
      v: 1, eventId, kind: 'direct_message',
      reelComm: { ...groupComm, kind: 'direct_message' },
    })).toBeNull();
  });

  it('rejects extra profile data, non-https avatar, avatar without expiry, sender repeated in others', () => {
    const base = { v: 1, eventId, kind: 'group_message' };
    expect(parsePushData({ ...base, reelComm: { ...groupComm, sender: { ...groupComm.sender, phone: '010' } } })).toBeNull();
    expect(parsePushData({ ...base, reelComm: { ...groupComm, sender: { ...groupComm.sender, avatarUrl: 'http://x.example/a.jpg' } } })).toBeNull();
    const { avatarExpiresAt: _dropped, ...noExpiry } = groupComm.sender;
    expect(parsePushData({ ...base, reelComm: { ...groupComm, sender: noExpiry } })).toBeNull();
    expect(parsePushData({
      ...base,
      reelComm: { ...groupComm, conversation: { ...groupComm.conversation, others: [{ id: senderId, name: '민준' }] } },
    })).toBeNull();
  });

  it('rejects unknown versions and oversized previews', () => {
    expect(parsePushData({ v: 2, eventId, kind: 'system' })).toBeNull();
    expect(parsePushData({
      v: 1, eventId, kind: 'group_message',
      reelComm: { ...groupComm, preview: '가'.repeat(161) },
    })).toBeNull();
  });
});

describe('tap destination validation', () => {
  it('allows known routes with uuid ids', () => {
    expect(validatedDestination(`/group/${groupId}`)).toBe(`/group/${groupId}`);
    expect(validatedDestination('/notifications')).toBe('/notifications');
  });
  it('falls back to inbox for external, unknown, or malformed destinations', () => {
    expect(validatedDestination('https://evil.example/phish')).toBe('/notifications');
    expect(validatedDestination('//evil.example')).toBe('/notifications');
    expect(validatedDestination('/group/not-a-uuid')).toBe('/notifications');
    expect(validatedDestination('/admin/secrets')).toBe('/notifications');
    expect(validatedDestination(null)).toBe('/notifications');
    expect(validatedDestination(undefined)).toBe('/notifications');
  });
});

describe('foreground suppression', () => {
  const data = parsePushData({ v: 1, eventId, kind: 'group_message', path: `/group/${groupId}`, reelComm: groupComm });
  it('suppresses only while viewing the same conversation', () => {
    expect(shouldSuppressForeground(data, `/group/${groupId}`)).toBe(true);
    expect(shouldSuppressForeground(data, '/groups')).toBe(false);
    expect(shouldSuppressForeground(data, null)).toBe(false);
    expect(shouldSuppressForeground(null, `/group/${groupId}`)).toBe(false);
  });
  it('never suppresses based on the inbox fallback', () => {
    const ordinary = parsePushData({ v: 1, eventId, kind: 'system', path: '/notifications' });
    expect(shouldSuppressForeground(ordinary, '/notifications')).toBe(false);
  });
});

it('binds a pending tap to its recipient and only allows private conversation scope', () => {
  expect(pendingPushTap.safeParse({ accountId: senderId, eventId }).data).toEqual({ accountId: senderId, eventId });
  expect(pendingPushTap.safeParse({ path: '/notifications', eventId }).success).toBe(false);
  expect(validatedDestination(`/activity-conversation/${groupId}?scope=private`)).toBe(`/activity-conversation/${groupId}?scope=private`);
  expect(validatedDestination(`/activity-conversation/${groupId}?scope=private&redirect=elsewhere`)).toBe('/notifications');
});

it('suppresses the foreground banner while the same private conversation is open', () => {
  const path = `/activity-conversation/${groupId}?scope=private`;
  const data = parsePushData({ v: 1, eventId, accountId: otherId, kind: 'direct_message', path });
  expect(shouldSuppressForeground(data, `/activity-conversation/${groupId}`)).toBe(true);
  expect(shouldSuppressForeground(data, `/activity-conversation/${otherId}`)).toBe(false);
});

describe('tap dedupe', () => {
  it('keys on notification id plus event id', () => {
    const data = parsePushData({ v: 1, eventId, kind: 'system' });
    expect(tapDedupeKey('n1', data)).toBe(`n1:${eventId}`);
    expect(tapDedupeKey('n1', null)).toBe('n1:unknown');
  });
});
