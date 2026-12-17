import { Platform } from 'react-native';

export const PENDING_FRIEND_INVITE_KEY = 'reel.pendingFriendInvite';
const inviteTokenPattern = /^[a-f0-9]{64}$/;

type PendingInvite = { friendTeamInvite: string; owner: string | null };
let nativePending: PendingInvite | null = null;

export function pendingFriendInviteToken(token: unknown): string | null {
  return typeof token === 'string' && inviteTokenPattern.test(token) ? token : null;
}

function readPending(): PendingInvite | null {
  if (Platform.OS !== 'web') return nativePending;
  try {
    const saved = JSON.parse(globalThis.sessionStorage?.getItem(PENDING_FRIEND_INVITE_KEY) ?? 'null');
    const token = pendingFriendInviteToken(saved?.friendTeamInvite);
    return token && (saved.owner === null || typeof saved.owner === 'string')
      ? { friendTeamInvite: token, owner: saved.owner } : null;
  } catch {
    return null;
  }
}

export function readPendingFriendInvite(uid: string | null): string | undefined {
  const saved = readPending();
  return saved && saved.owner === uid ? saved.friendTeamInvite : undefined;
}

// Only the explicit continuation action on the issued link starts a new flow.
export function rememberPendingFriendInvite(token: string, uid: string | null) {
  const pending = { friendTeamInvite: token, owner: uid };
  if (Platform.OS !== 'web') { nativePending = pending; return; }
  try { globalThis.sessionStorage?.setItem(PENDING_FRIEND_INVITE_KEY, JSON.stringify(pending)); }
  catch { /* The invite can be reopened after authentication. */ }
}

export function clearPendingFriendInvite(token?: string, uid: string | null = null) {
  if (token && readPendingFriendInvite(uid) !== token) return;
  if (Platform.OS !== 'web') { nativePending = null; return; }
  try { globalThis.sessionStorage?.removeItem(PENDING_FRIEND_INVITE_KEY); }
  catch { /* Storage unavailable. */ }
}

export function syncPendingFriendInviteAccount(uid: string | null, signedOut: boolean) {
  const saved = readPending();
  if (signedOut || (saved?.owner && saved.owner !== uid)) clearPendingFriendInvite();
  else if (uid && saved && saved.owner === null) rememberPendingFriendInvite(saved.friendTeamInvite, uid);
}
