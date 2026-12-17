import { expect, test } from '@jest/globals';
import {
  PENDING_FRIEND_INVITE_KEY, clearPendingFriendInvite, pendingFriendInviteToken,
  readPendingFriendInvite, rememberPendingFriendInvite, syncPendingFriendInviteAccount,
} from '@/lib/pending-friend-invite';

import {
  friendInviteCheckFailedCopy, friendInviteCopy, isTerminalInviteState,
  type FriendInviteState,
} from '@/features/social-profile/friend-invite';

test('초대 상태마다 서로 다른 안내 문구를 보여준다', () => {
  const states: Exclude<FriendInviteState, 'valid'>[] = ['expired', 'consumed', 'cancelled', 'self', 'unavailable'];
  const titles = states.map((state) => friendInviteCopy[state].title);
  expect(new Set(titles).size).toBe(states.length);
  for (const state of states) {
    expect(friendInviteCopy[state].body.length).toBeGreaterThan(0);
  }
  expect(friendInviteCopy.expired.title).toContain('기한');
  expect(friendInviteCopy.consumed.title).toContain('응답이 끝난');
  expect(friendInviteCopy.cancelled.title).toContain('취소');
  expect(friendInviteCopy.self.title).toContain('내가 보낸');
  // Blocked pairs collapse into unavailable, so its copy must not hint at a block.
  expect(friendInviteCopy.unavailable.title + friendInviteCopy.unavailable.body).not.toContain('차단');
});

test('확인 실패 안내는 상태 안내와 구분되고 재시도를 안내한다', () => {
  expect(friendInviteCheckFailedCopy.title).toContain('확인하지 못했어요');
  expect(friendInviteCheckFailedCopy.body).toContain('다시 시도');
});

test('유효한 초대만 보관 대상이고 나머지는 정리 대상이다', () => {
  expect(isTerminalInviteState('valid')).toBe(false);
  for (const state of ['expired', 'consumed', 'cancelled', 'self', 'unavailable'] as const) {
    expect(isTerminalInviteState(state)).toBe(true);
  }
  expect(PENDING_FRIEND_INVITE_KEY).toBe('reel.pendingFriendInvite');
});

test('claims an anonymous handoff once and clears it for another account or logout', () => {
  const token = 'a'.repeat(64);
  expect(pendingFriendInviteToken(token)).toBe(token);
  expect(pendingFriendInviteToken('short')).toBeNull();
  expect(pendingFriendInviteToken('Z'.repeat(64))).toBeNull();
  rememberPendingFriendInvite(token, null);
  expect(readPendingFriendInvite('account-a')).toBeUndefined();
  syncPendingFriendInviteAccount('account-a', false);
  expect(readPendingFriendInvite('account-a')).toBe(token);
  expect(readPendingFriendInvite('account-b')).toBeUndefined();
  clearPendingFriendInvite(token, 'account-b');
  expect(readPendingFriendInvite('account-a')).toBe(token);
  syncPendingFriendInviteAccount('account-b', false);
  expect(readPendingFriendInvite('account-a')).toBeUndefined();
  expect(readPendingFriendInvite('account-b')).toBeUndefined();
  rememberPendingFriendInvite(token, 'account-b');
  syncPendingFriendInviteAccount(null, true);
  expect(readPendingFriendInvite('account-b')).toBeUndefined();
  expect(readPendingFriendInvite(null)).toBeUndefined();
});
