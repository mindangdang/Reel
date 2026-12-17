import { expect, test } from '@jest/globals';
import {
  attemptFromIdentityVerificationId, parsePassAttempt, passPhaseAfterServerStatus,
  passResumeDecision, startPassAttempt,
} from '@/features/social-profile/pass-attempt';

const attemptId = '60000000-0000-4000-8000-000000000001';
const now = Date.UTC(2026, 11, 17);

test('pass attempt persists for resume and expires after 15 minutes', () => {
  const attempt = startPassAttempt('u1', attemptId, false, now);
  expect(attempt?.expiresAt).toBe(now + 15 * 60_000);
  const raw = JSON.stringify(attempt);
  expect(parsePassAttempt(raw, 'u1', false, now + 60_000)).toEqual(attempt);
  expect(parsePassAttempt(raw, 'u1', false, now + 15 * 60_000)).toBeNull();
  expect(passResumeDecision(attempt, now + 60_000)).toBe('check-server');
  expect(passResumeDecision(attempt, now + 16 * 60_000)).toBe('expired');
  expect(passResumeDecision(null, now)).toBe('none');
});

test('persisted attempt is bound to account and purpose', () => {
  const raw = JSON.stringify(startPassAttempt('u1', attemptId, false, now));
  expect(parsePassAttempt(raw, 'u2', false, now)).toBeNull();
  expect(parsePassAttempt(raw, 'u1', true, now)).toBeNull();
  expect(parsePassAttempt('not json', 'u1', false, now)).toBeNull();
  expect(startPassAttempt('u1', 'not-a-uuid', false, now)).toBeNull();
});

test('only server status decides the phase; terminal states clear persistence', () => {
  expect(passPhaseAfterServerStatus('verified')).toEqual({ phase: 'verified', keepAttempt: false });
  expect(passPhaseAfterServerStatus('failed')).toEqual({ phase: 'failed', keepAttempt: false });
  expect(passPhaseAfterServerStatus('pending')).toEqual({ phase: 'pending', keepAttempt: true });
});

test('return values must carry the expected server attempt', () => {
  expect(attemptFromIdentityVerificationId('pass-' + attemptId)).toBe(attemptId);
  expect(attemptFromIdentityVerificationId('pass-' + attemptId, attemptId)).toBe(attemptId);
  expect(attemptFromIdentityVerificationId('pass-60000000-0000-4000-8000-000000000002', attemptId)).toBeUndefined();
  expect(attemptFromIdentityVerificationId(attemptId)).toBeUndefined();
  expect(attemptFromIdentityVerificationId(undefined)).toBeUndefined();
});
