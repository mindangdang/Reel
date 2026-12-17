/**
 * Pure PASS identity-verification attempt state machine (client side).
 *
 * The server owns the truth: it creates the attempt, binds it to the
 * account, expires it after 15 minutes, resolves it only by looking the
 * result up at PortOne, and rejects duplicate phones. The client never
 * trusts a provider-SDK success callback; every completion path ends in a
 * server `identity-verify` check. This module only decides what the
 * client persists (so termination/return can resume the check) and which
 * message a server status maps to.
 */

export type PassAttempt = {
  uid: string;
  attempt: string;
  phoneChange: boolean;
  startedAt: number;
  expiresAt: number;
};

type PassServerStatus = 'verified' | 'pending' | 'failed';
type PassPhase = 'idle' | 'started' | 'pending' | 'verified' | 'failed' | 'expired';

/** Server attempt lifetime (pilot_identity RPC); client mirrors it for resume. */
const PASS_ATTEMPT_TTL_MS = 15 * 60_000;

const attemptPattern = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/;

export function startPassAttempt(uid: string, attempt: string, phoneChange: boolean, now: number): PassAttempt | null {
  if (!uid || !attemptPattern.test(attempt)) return null;
  return { uid, attempt, phoneChange, startedAt: now, expiresAt: now + PASS_ATTEMPT_TTL_MS };
}

/** Corrupt, foreign-account or expired persisted attempts degrade to none. */
export function parsePassAttempt(raw: string | null, uid: string, phoneChange: boolean, now: number): PassAttempt | null {
  if (!raw) return null;
  try {
    const value: unknown = JSON.parse(raw);
    if (!value || typeof value !== 'object') return null;
    const record = value as Record<string, unknown>;
    if (record.uid !== uid || record.phoneChange !== phoneChange) return null;
    if (typeof record.attempt !== 'string' || !attemptPattern.test(record.attempt)) return null;
    if (typeof record.startedAt !== 'number' || typeof record.expiresAt !== 'number') return null;
    if (record.expiresAt <= now || record.expiresAt - record.startedAt > PASS_ATTEMPT_TTL_MS) return null;
    return { uid, attempt: record.attempt, phoneChange, startedAt: record.startedAt, expiresAt: record.expiresAt };
  } catch {
    return null;
  }
}

/**
 * Whether a persisted attempt should be re-checked with the server on
 * return (app termination, browser redirect, PASS app round-trip).
 * Verified/failed are terminal and clear persistence; pending keeps it.
 */
export function passPhaseAfterServerStatus(status: PassServerStatus): { phase: PassPhase; keepAttempt: boolean } {
  if (status === 'verified') return { phase: 'verified', keepAttempt: false };
  if (status === 'failed') return { phase: 'failed', keepAttempt: false };
  return { phase: 'pending', keepAttempt: true };
}

export function passResumeDecision(attempt: PassAttempt | null, now: number): 'check-server' | 'expired' | 'none' {
  if (!attempt) return 'none';
  return attempt.expiresAt > now ? 'check-server' : 'expired';
}

/** Extract the server attempt id from a PortOne return value, if it matches. */
export function attemptFromIdentityVerificationId(value: unknown, expectedAttempt?: string): string | undefined {
  if (typeof value !== 'string' || !value.startsWith('pass-')) return undefined;
  const attempt = value.slice(5);
  if (!attemptPattern.test(attempt)) return undefined;
  if (expectedAttempt && attempt !== expectedAttempt) return undefined;
  return attempt;
}
