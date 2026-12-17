import { Platform } from 'react-native';
import { PENDING_FRIEND_INVITE_KEY, storedFriendInvite } from './auth-intent';

/** Coarse invite states reported by v15_team_invite_preview to the token holder. */
export type FriendInviteState = 'valid' | 'expired' | 'consumed' | 'cancelled' | 'self' | 'unavailable';

type FriendInviteCopy = { title: string; body: string };

/** State → user-facing copy. `valid` is rendered as the actionable card instead. */
export const friendInviteCopy: Record<Exclude<FriendInviteState, 'valid'>, FriendInviteCopy> = {
  expired: {
    title: '응답 기한이 지난 초대장이에요',
    body: '이 링크로는 더 이상 응답할 수 없어요. 친구에게 새 초대 링크를 요청해 주세요.',
  },
  consumed: {
    title: '이미 응답이 끝난 초대장이에요',
    body: '이 초대장은 이미 수락되거나 거절됐어요. 친구에게 새 초대 링크를 요청해 주세요.',
  },
  cancelled: {
    title: '취소된 초대장이에요',
    body: '보낸 사람이 이 초대를 취소했어요. 친구에게 새 초대 링크를 요청해 주세요.',
  },
  self: {
    title: '내가 보낸 초대장이에요',
    body: '내 초대장은 내가 수락할 수 없어요. 이 링크를 함께 가입할 친구에게 보내 주세요.',
  },
  unavailable: {
    title: '사용할 수 없는 친구 초대장이에요',
    body: '링크가 올바른지 확인하거나, 친구에게 새 초대 링크를 요청해 주세요.',
  },
};

export const friendInviteCheckFailedCopy: FriendInviteCopy = {
  title: '초대장을 확인하지 못했어요',
  body: '연결 상태를 확인한 뒤 다시 시도해 주세요.',
};

/** Terminal states after which a stored pending invite must not be resumed. */
export function isTerminalInviteState(state: FriendInviteState): boolean {
  return state !== 'valid';
}

export function readPendingFriendInvite(uid: string | null) {
  if (Platform.OS !== 'web') return null;
  try { return storedFriendInvite(globalThis.sessionStorage?.getItem(PENDING_FRIEND_INVITE_KEY) ?? null, uid); }
  catch { return null; }
}

/** The destination URL carries native continuation. Web also survives refreshes in the same tab. */
export function rememberPendingFriendInvite(token: string, uid: string | null): void {
  if (Platform.OS !== 'web') return;
  try { globalThis.sessionStorage?.setItem(PENDING_FRIEND_INVITE_KEY, JSON.stringify({ friendTeamInvite: token, owner: uid })); }
  catch { /* The explicit URL remains available. */ }
}

export function clearPendingFriendInvite(token?: string, uid: string | null = null): void {
  if (Platform.OS !== 'web') return;
  try {
    if (!token || readPendingFriendInvite(uid)?.friendTeamInvite === token) {
      globalThis.sessionStorage?.removeItem(PENDING_FRIEND_INVITE_KEY);
    }
  } catch { /* Storage unavailable. */ }
}
