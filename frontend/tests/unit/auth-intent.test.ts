import { expect, test } from '@jest/globals';
import {
  PENDING_FRIEND_INVITE_KEY, accountsForProvider, authActionLabel, authHeading,
  mockAccountLabel, parseAuthMode, parseAuthProvider, parseMockRegistry,
  pendingFriendInviteToken, selectMockLogin, storedFriendInvite,
  shouldCreateUserForMode, upsertMockAccount, type MockAccount,
} from '@/features/social-profile/auth-intent';

const googleA: MockAccount = {
  provider: 'google', email: 'reel-mock-google-a@example.com', password: 'pw-a',
  uid: 'uid-a', createdAt: Date.UTC(2026, 11, 1),
};
const googleB: MockAccount = {
  provider: 'google', email: 'reel-mock-google-b@example.com', password: 'pw-b',
  uid: 'uid-b', createdAt: Date.UTC(2026, 11, 2),
};
const kakao: MockAccount = {
  provider: 'kakao', email: 'reel-mock-kakao@example.com', password: 'pw-k',
  uid: 'uid-k', createdAt: Date.UTC(2026, 11, 3),
};

test('auth intent defaults to login and only register creates email users', () => {
  expect(parseAuthMode('register')).toBe('register');
  expect(parseAuthMode('login')).toBe('login');
  expect(parseAuthMode(undefined)).toBe('login');
  expect(parseAuthMode('signup')).toBe('login');
  expect(shouldCreateUserForMode('login')).toBe(false);
  expect(shouldCreateUserForMode('register')).toBe(true);
  expect(parseAuthProvider('kakao')).toBe('kakao');
  expect(parseAuthProvider('naver')).toBeUndefined();
  expect(parseAuthProvider(undefined)).toBeUndefined();
});

test('login and register copy are distinct per provider', () => {
  expect(authActionLabel('login', 'google')).toBe('Google 간편 로그인');
  expect(authActionLabel('register', 'google')).toBe('Google로 가입하기');
  expect(authActionLabel('login', 'kakao')).toBe('카카오 간편 로그인');
  expect(authActionLabel('register', 'apple')).toBe('Apple로 가입하기');
  expect(authHeading('login').title).not.toBe(authHeading('register').title);
  expect(authHeading('login')).toEqual({ title: 'Reel 로그인' });
  expect(authHeading('register')).toEqual({ title: 'Reel 회원가입' });
});

test('mock login selection never invents an account', () => {
  expect(selectMockLogin([], 'google')).toEqual({ kind: 'none' });
  expect(selectMockLogin([kakao], 'google')).toEqual({ kind: 'none' });
  expect(selectMockLogin([googleA, kakao], 'google')).toEqual({ kind: 'single', account: googleA });
  const multiple = selectMockLogin([googleB, googleA, kakao], 'google');
  expect(multiple.kind).toBe('multiple');
  if (multiple.kind === 'multiple') {
    expect(multiple.accounts.map((account) => account.uid)).toEqual(['uid-a', 'uid-b']);
  }
  expect(accountsForProvider([googleB, googleA], 'google').map((account) => account.uid))
    .toEqual(['uid-a', 'uid-b']);
});

test('mock registry parsing drops corrupt entries and duplicates', () => {
  expect(parseMockRegistry(null)).toEqual([]);
  expect(parseMockRegistry('not json')).toEqual([]);
  expect(parseMockRegistry('{"provider":"google"}')).toEqual([]);
  const raw = JSON.stringify([
    googleA, googleA,
    { provider: 'naver', email: 'x@example.com', password: 'pw', uid: 'uid-x', createdAt: 1 },
    { provider: 'apple', email: 'no-at-sign', password: 'pw', uid: 'uid-y', createdAt: 1 },
    { provider: 'apple', email: 'a@example.com', password: '', uid: 'uid-z', createdAt: 1 },
    kakao,
  ]);
  expect(parseMockRegistry(raw).map((account) => account.uid)).toEqual(['uid-a', 'uid-k']);
});

test('upsert replaces the same uid or email instead of duplicating', () => {
  const renamed = { ...googleA, provider: 'apple' as const };
  expect(upsertMockAccount([googleA, kakao], renamed).map((account) => account.uid))
    .toEqual(['uid-k', 'uid-a']);
  const sameEmail = { ...googleB, email: googleA.email };
  expect(upsertMockAccount([googleA], sameEmail)).toEqual([sameEmail]);
  expect(mockAccountLabel(googleA, 0)).toContain('Google 계정 1');
  expect(mockAccountLabel(googleA, 0)).not.toContain(googleA.password);
});

test('pending friend invite is resumable only by the bound account', () => {
  const token = 'a'.repeat(64);
  expect(PENDING_FRIEND_INVITE_KEY).toBe('reel.pendingFriendInvite');
  expect(pendingFriendInviteToken({ friendTeamInvite: token })).toBe(token);
  expect(pendingFriendInviteToken({ friendTeamInvite: 'short' })).toBeNull();
  expect(pendingFriendInviteToken({ friendTeamInvite: 'Z'.repeat(64) })).toBeNull();
  expect(pendingFriendInviteToken({})).toBeNull();
  const pending = JSON.stringify({ friendTeamInvite: token, owner: null });
  const claimed = JSON.stringify({ friendTeamInvite: token, owner: 'account-a' });
  expect(storedFriendInvite(pending, null)).toEqual({ friendTeamInvite: token });
  expect(storedFriendInvite(pending, 'account-a')).toEqual({ friendTeamInvite: token });
  expect(storedFriendInvite(claimed, 'account-a')).toEqual({ friendTeamInvite: token });
  expect(storedFriendInvite(claimed, 'account-b')).toBeNull();
  expect(storedFriendInvite(claimed, null)).toBeNull();
  expect(storedFriendInvite(token, null)).toBeNull();
  expect(storedFriendInvite(null, null)).toBeNull();
});
