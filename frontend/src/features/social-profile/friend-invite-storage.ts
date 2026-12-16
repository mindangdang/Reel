import AsyncStorage from '@react-native-async-storage/async-storage';
import { Platform } from 'react-native';

export type IssuedFriendInvite = { token: string; inviteId: string };

const issuedKey = (uid: string) => 'reel.friendInviteToken.' + uid;

/**
 * The issued token only ever comes back from the invite RPC once, so keep it
 * on this device (keyed by uid) to re-show the same link after a refresh
 * instead of forcing a reissue that kills the already-shared link.
 */
export async function loadIssuedFriendInvite(uid: string): Promise<IssuedFriendInvite | null> {
  try {
    const raw = Platform.OS === 'web'
      ? globalThis.localStorage?.getItem(issuedKey(uid))
      : await AsyncStorage.getItem(issuedKey(uid));
    if (!raw) return null;
    const parsed: unknown = JSON.parse(raw);
    if (parsed && typeof parsed === 'object'
      && typeof (parsed as IssuedFriendInvite).token === 'string'
      && /^[a-f0-9]{64}$/.test((parsed as IssuedFriendInvite).token)
      && typeof (parsed as IssuedFriendInvite).inviteId === 'string') {
      return parsed as IssuedFriendInvite;
    }
  } catch { /* storage unavailable or corrupt */ }
  return null;
}

export async function saveIssuedFriendInvite(uid: string, issued: IssuedFriendInvite): Promise<void> {
  try {
    if (Platform.OS === 'web') globalThis.localStorage?.setItem(issuedKey(uid), JSON.stringify(issued));
    else await AsyncStorage.setItem(issuedKey(uid), JSON.stringify(issued));
  } catch { /* storage unavailable */ }
}

export async function clearIssuedFriendInvite(uid: string): Promise<void> {
  try {
    if (Platform.OS === 'web') globalThis.localStorage?.removeItem(issuedKey(uid));
    else await AsyncStorage.removeItem(issuedKey(uid));
  } catch { /* storage unavailable */ }
}
