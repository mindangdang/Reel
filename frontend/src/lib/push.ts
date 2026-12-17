import AsyncStorage from '@react-native-async-storage/async-storage';
import Constants from 'expo-constants';
import { Platform } from 'react-native';
import { command } from './api';
import { projectId } from './config';
import { tokenSyncAction } from './push-contract';

/**
 * Device push registration (V17.3 Workstream C).
 *
 * The stored record binds the Expo token to the account that registered it.
 * On every authenticated launch `syncPushRegistration` re-registers when the
 * account or token changed, which reassigns the token server-side — that is
 * what stops account A's private messages reaching this device after account
 * B signs in. Logout detaches first (best effort); if detach fails offline,
 * the next account's registration still reassigns the token, and dispatch
 * rechecks token ownership before every send.
 */

const tokenKey = 'dongne-push-device-v2';
const legacyTokenKey = 'dongne-push-device';

type StoredDevice = { token: string; uid: string };

async function readStored(): Promise<StoredDevice | null> {
  try {
    const raw = await AsyncStorage.getItem(tokenKey);
    if (!raw) return null;
    const parsed = JSON.parse(raw) as Partial<StoredDevice>;
    return typeof parsed.token === 'string' && typeof parsed.uid === 'string'
      ? { token: parsed.token, uid: parsed.uid } : null;
  } catch { return null; }
}

async function notificationsModule() {
  return import('expo-notifications');
}

async function ensureAndroidChannels() {
  if (Platform.OS !== 'android') return;
  const notifications = await notificationsModule();
  await notifications.setNotificationChannelAsync('messages', {
    name: '메시지', importance: notifications.AndroidImportance.HIGH,
    vibrationPattern: [0, 200], lightColor: '#111111',
  });
  await notifications.setNotificationChannelAsync('default', {
    name: '그룹과 약속', importance: notifications.AndroidImportance.DEFAULT,
  });
}

async function currentExpoToken(): Promise<string | null> {
  if (Platform.OS === 'web' || !projectId) return null;
  const notifications = await notificationsModule();
  const permissions = await notifications.getPermissionsAsync();
  if (permissions.status !== 'granted') return null;
  try {
    return (await notifications.getExpoPushTokenAsync({ projectId })).data;
  } catch { return null; }
}

async function registerToken(token: string, uid: string) {
  await command({
    action: 'register_push_device',
    body: {
      token,
      platform: Platform.OS === 'ios' ? 'ios' : 'android',
      appVersion: Constants.expoConfig?.version ?? 'unknown',
    },
  });
  await AsyncStorage.setItem(tokenKey, JSON.stringify({ token, uid } satisfies StoredDevice));
  await AsyncStorage.removeItem(legacyTokenKey);
}

/** Explicit opt-in from settings: permission prompt, then registration. */
export async function enablePush(uid: string) {
  if (Platform.OS === 'web' || !projectId) throw new Error('푸시 알림을 사용하려면 EAS 프로젝트가 연결된 모바일 빌드가 필요해요.');
  const notifications = await notificationsModule();
  await ensureAndroidChannels();
  let permissions = await notifications.getPermissionsAsync();
  if (permissions.status !== 'granted') {
    permissions = await notifications.requestPermissionsAsync({
      ios: { allowAlert: true, allowBadge: true, allowSound: true },
    });
  }
  if (permissions.status !== 'granted') throw new Error('기기 설정에서 알림 권한을 허용해 주세요.');
  const token = (await notifications.getExpoPushTokenAsync({ projectId })).data;
  await command({ action: 'notifications_settings', body: { enabled: true } });
  await registerToken(token, uid);
}

/**
 * Silent reconciliation on launch / account switch / token refresh.
 * Never prompts for permission; only registers when already granted and the
 * account opted in server-side (the RPC rejects otherwise).
 */
export async function syncPushRegistration(uid: string | null) {
  if (Platform.OS === 'web' || !projectId) return;
  const stored = await readStored();
  if (!uid) {
    // Signed out: we cannot call the server without a session. The record is
    // kept so the next sign-in knows a reassignment is required; dispatch
    // ownership rechecks cover the window before that.
    return;
  }
  await ensureAndroidChannels().catch(() => undefined);
  const fresh = await currentExpoToken();
  if (tokenSyncAction(stored, uid, fresh) === 'register' && fresh) {
    await registerToken(fresh, uid).catch(() => undefined);
  }
}

/** Token rotation (reinstall, APNs/FCM refresh) while signed in. */
export function watchPushToken(uid: string | null): () => void {
  if (Platform.OS === 'web' || !projectId || !uid) return () => undefined;
  let subscription: { remove: () => void } | undefined;
  let cancelled = false;
  void notificationsModule().then((notifications) => {
    if (cancelled) return;
    subscription = notifications.addPushTokenListener(() => {
      void syncPushRegistration(uid);
    });
  }).catch(() => undefined);
  return () => { cancelled = true; subscription?.remove(); };
}

/** Logout / disable: detach this device from the current account. */
export async function detachPush() {
  if (Platform.OS === 'web') return;
  const stored = await readStored();
  const legacy = stored ? null : await AsyncStorage.getItem(legacyTokenKey);
  const token = stored?.token ?? legacy;
  if (token) await command({ action: 'unregister_push', body: { token } });
  await AsyncStorage.removeItem(tokenKey);
  await AsyncStorage.removeItem(legacyTokenKey);
}

export async function setPushBadge(count: number) {
  if (Platform.OS === 'web') return;
  const notifications = await notificationsModule().catch(() => null);
  await notifications?.setBadgeCountAsync(Math.max(0, Math.floor(count))).catch(() => undefined);
}
