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
