import { expect, test } from '@jest/globals';
import {
  accountsForProvider, appleNameMetadata, authActionLabel, authHeading, intentGate,
  mockAccountLabel, noncePair, parseAuthIntent, parseAuthMode, parseAuthProvider, parseMockRegistry,
  selectMockLogin,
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

test('login-intent first-time identity is gated until registration is confirmed', () => {
  expect(intentGate({ intentMode: 'login', isMember: false, registrationConfirmed: false }))
    .toBe('confirm-registration');
  expect(intentGate({ intentMode: 'login', isMember: false, registrationConfirmed: true })).toBe('proceed');
  expect(intentGate({ intentMode: 'login', isMember: true, registrationConfirmed: false })).toBe('proceed');
  expect(intentGate({ intentMode: 'register', isMember: false, registrationConfirmed: false })).toBe('proceed');
  expect(intentGate({ intentMode: null, isMember: false, registrationConfirmed: false })).toBe('confirm-registration');
});

test('recorded intent is bound to the UID and auth session, and expires', () => {
  const raw = JSON.stringify({ uid: 'u1', sessionId: 's1', mode: 'login', provider: 'kakao', expiresAt: 2000 });
  expect(parseAuthIntent(raw, 'u1', 1000, 's1')?.mode).toBe('login');
  expect(parseAuthIntent(raw, 'u1', 1000, 's2')).toBeNull();
  expect(parseAuthIntent(raw, 'u1', 1000, null)).toBeNull();
  expect(parseAuthIntent(raw, 'u2', 1000, 's1')).toBeNull();
  expect(parseAuthIntent(raw, 'u1', 2000, 's1')).toBeNull();
  expect(parseAuthIntent(raw.replace('"login"', '"admin"'), 'u1', 1000, 's1')).toBeNull();
  expect(parseAuthIntent('not json', 'u1', 1000, 's1')).toBeNull();
});

test('apple nonce pair sends the hash to Apple and the raw value to Supabase', () => {
  const raw = '123e4567-e89b-12d3-a456-426614174000';
  const hashed = '986c0dc956dc822b5d8f698661b9eb1ef880786ff9043c16744d2a420e99e9bb'; // SHA-256 of the raw nonce above
  expect(noncePair(raw, hashed)).toEqual({ raw, hashed });
  expect(() => noncePair(raw, raw)).toThrow();
  expect(() => noncePair('short', hashed)).toThrow();
  expect(() => noncePair(raw, 'not-a-hash')).toThrow();
});

test('apple first-auth name is captured and absent names never overwrite', () => {
  expect(appleNameMetadata({ givenName: '민준', familyName: '김' }))
    .toEqual({ full_name: '김민준', given_name: '민준', family_name: '김' });
  expect(appleNameMetadata(null)).toBeNull();
  expect(appleNameMetadata({ givenName: null, familyName: null })).toBeNull();
  expect(appleNameMetadata({ givenName: '  ', familyName: '' })).toBeNull();
});
