import Constants from 'expo-constants';
import { randomUUID } from 'expo-crypto';
import * as SecureStore from 'expo-secure-store';
import { Platform } from 'react-native';
import { create } from 'zustand';
import { z } from 'zod';
import { rpcCall } from '@/infrastructure/supabase/rpc';
import { command, isCurrentAccount, useApp } from './api';
import { projectId } from './config';
import { notificationsModule } from './push-native';

const installationKey = 'reel.push.installation';
const installation = z.object({ secret: z.string().regex(/^[a-f0-9]{64}$/), revision: z.int(), account: z.string().nullable() });
type Installation = z.infer<typeof installation>;
const binding = z.object({ registered: z.boolean(), validUntil: z.string().nullable() });
export const usePushRegistration = create<{ uid: string | null; validUntil: string | null }>(() => ({ uid: null, validUntil: null }));
let request = Promise.resolve(false);
let generation = 0;

async function ensureAndroidChannels() {
  if (Platform.OS !== 'android') return;
  const notifications = await notificationsModule();
  await notifications.setNotificationChannelAsync('messages', {
    name: '메시지', importance: notifications.AndroidImportance.HIGH, vibrationPattern: [0, 200],
  });
  await notifications.setNotificationChannelAsync('default', {
    name: '그룹과 약속', importance: notifications.AndroidImportance.DEFAULT,
  });
}

async function readInstallation(): Promise<Installation | null> {
  const raw = await SecureStore.getItemAsync(installationKey);
  return raw ? installation.parse(JSON.parse(raw)) : null;
}

async function configureDevice(device: Installation, uid?: string, token?: string) {
  // Persist the next fence before the network request so a restart or delayed
  // completion cannot reuse a generation after the binding has been revoked.
  device.revision += 1;
  if (token && uid) device.account = uid;
  await SecureStore.setItemAsync(installationKey, JSON.stringify(device));
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), 8000);
  const result = await rpcCall('reconcile_push_installation', {
    secret: device.secret, revision: device.revision, account: uid, expo_token: token,
    device_platform: Platform.OS === 'ios' ? 'ios' : 'android', version: Constants.expoConfig?.version ?? 'unknown',
  }, binding, { serverMessage: true, signal: controller.signal }).finally(() => clearTimeout(timer));
  if (!token) {
    device.account = null;
    await SecureStore.setItemAsync(installationKey, JSON.stringify(device));
  }
  return result;
}

async function currentExpoToken() {
  const notifications = await notificationsModule();
  const permission = await notifications.getPermissionsAsync();
  if (!permission.granted) return undefined;
  await ensureAndroidChannels();
  return (await notifications.getExpoPushTokenAsync({ projectId })).data;
}

async function resolveToken(enabled: boolean | undefined) {
  if (!enabled) return undefined;
  let timer: ReturnType<typeof setTimeout> | undefined;
  try {
    return await Promise.race([currentExpoToken(), new Promise<never>((_, reject) => {
      timer = setTimeout(() => reject(new Error('기기 토큰 확인 시간이 지났어요.')), 7000);
    })]);
  } finally { clearTimeout(timer); }
}

async function pendingInstallation(uid: string | null) {
  const device = await readInstallation();
  if (device?.account && device.account !== uid) await configureDevice(device);
  return device;
}

async function reconcile(uid: string | null, enabled: boolean | undefined, attempt: number) {
  const current = () => attempt === generation && useApp.getState().uid === uid;
  if (!current()) return false;
  const previous = await pendingInstallation(uid);
  if (!current() || enabled === undefined) return false;
  const token = await resolveToken(Boolean(uid) && enabled);
  if (!current() || (!token && !previous?.account)) return false;
  if (!token) usePushRegistration.setState({ uid: null, validUntil: null });
  const device = previous ?? { secret: (randomUUID() + randomUUID()).replaceAll('-', ''), revision: 0, account: null };
  const result = await configureDevice(device, token ? uid ?? undefined : undefined, token);
  if (current()) usePushRegistration.setState({ uid: result.registered ? uid : null, validUntil: result.validUntil });
  return current() && result.registered;
}

/** The root runs this on sign-in, logout, token rotation and foreground retry. */
export function syncPushRegistration(uid: string | null, enabled: boolean | undefined) {
  if (Platform.OS === 'web' || !projectId || useApp.getState().uid !== uid) return Promise.resolve(false);
  const attempt = ++generation;
  const registration = usePushRegistration.getState();
  if (!enabled || registration.uid !== uid || !registration.validUntil || Date.parse(registration.validUntil) <= Date.now()) {
    usePushRegistration.setState({ uid: null, validUntil: null });
  }
  request = request.catch(() => false).then(() => reconcile(uid, enabled, attempt));
  return request;
}

export async function enablePush(uid: string) {
  if (Platform.OS === 'web' || !projectId) throw new Error('푸시 알림을 사용하려면 EAS 프로젝트가 연결된 모바일 빌드가 필요해요.');
  const notifications = await notificationsModule();
  await ensureAndroidChannels();
  let permission = await notifications.getPermissionsAsync();
  if (!permission.granted) permission = await notifications.requestPermissionsAsync({
    ios: { allowAlert: true, allowBadge: true, allowSound: true },
  });
  if (!permission.granted) throw new Error('기기 설정에서 알림 권한을 허용해 주세요.');
  if (!isCurrentAccount(uid)) throw new Error('로그인 계정이 바뀌었어요.');
  await command({ action: 'notifications_settings', body: { enabled: true } });
  if (!await syncPushRegistration(uid, true)) throw new Error('기기 등록을 확인하지 못했어요. 다시 시도해 주세요.');
}

export function setPushBadge(count: number, account: string | null) {
  if (Platform.OS === 'web') return;
  void notificationsModule().then((notifications) => {
    if (useApp.getState().uid === account) return notifications.setBadgeCountAsync(Math.max(0, Math.floor(count)));
  }).catch(() => undefined);
}
