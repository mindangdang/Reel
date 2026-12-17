/**
 * Pure account-isolation decisions for Supabase auth events.
 *
 * Any change of the signed-in uid (login, logout, account switch, refresh
 * failure ending in SIGNED_OUT) must drop every account-scoped cache:
 * React Query data, in-memory app state and the image/media cache, so one
 * account's private photos can never render under another account on the
 * same device. Token refreshes for the same uid clear nothing.
 */

type SessionTransition = {
  uid: string | null;
  accountChanged: boolean;
  clearAccountCaches: boolean;
  signedOut: boolean;
};

export function sessionTransition(
  event: string,
  sessionUid: string | null,
  previousUid: string | null,
): SessionTransition {
  const signedOut = event === 'SIGNED_OUT';
  const uid = signedOut ? null : sessionUid;
  const accountChanged = uid !== previousUid;
  return { uid, accountChanged, clearAccountCaches: accountChanged, signedOut };
}

/** Storage key for the uid-bound login/register intent record (oauth.ts). */
export const AUTH_INTENT_STORAGE_KEY = 'find-friend.auth-intent';

/** Read the ID from the session supplied by Supabase for local UI scoping. */
export function authSessionId(token?: string): string | null {
  const payload = token?.split('.')[1];
  if (!payload) return null;
  try {
    const base64 = payload.replaceAll('-', '+').replaceAll('_', '/');
    const claims: { session_id?: unknown } = JSON.parse(atob(base64.padEnd(Math.ceil(base64.length / 4) * 4, '=')));
    return typeof claims.session_id === 'string' ? claims.session_id : null;
  } catch {
    return null;
  }
}
