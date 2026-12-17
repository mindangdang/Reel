import AsyncStorage from '@react-native-async-storage/async-storage';
import { router, usePathname, type Href } from 'expo-router';
import { useEffect, useRef } from 'react';
import { AppState, Platform } from 'react-native';
import { z } from 'zod';
import { isCurrentAccount, useData } from '@/lib/api';
import { supportsPush } from '@/lib/config';
import { setPushBadge, syncPushRegistration } from '@/lib/push';
import { notificationsModule } from '@/lib/push-native';
import { parsePushData, pendingPushTap, shouldSuppressForeground, tapDedupeKey, validatedDestination, type PendingPushTap } from '@/lib/push-contract';
import { rpcCall } from '@/infrastructure/supabase/rpc';

const pendingKey = 'reel.push.pending';
const legacyKey = 'dongne-push-pending-destination';

async function openPush(tap: PendingPushTap | null, uid: string) {
  const destination = tap?.accountId === uid
    ? await rpcCall('push_destination', { event: tap.eventId }, z.string().nullable()).catch(() => null)
    : null;
  if (isCurrentAccount(uid)) router.push(validatedDestination(destination) as Href);
}

function useDeviceBinding(uid: string | null, enabled: boolean | undefined, ready: boolean) {
  useEffect(() => {
    if (!supportsPush || !ready) return;
    const sync = () => { void syncPushRegistration(uid, enabled).catch(() => undefined); };
    sync();
    const state = AppState.addEventListener('change', (phase) => { if (phase === 'active') sync(); });
    const interval = setInterval(() => { if (AppState.currentState === 'active') sync(); }, 60_000);
    let closed = false;
    let token: { remove: () => void } | undefined;
    void notificationsModule().then((notifications) => {
      if (!closed) token = notifications.addPushTokenListener(sync);
    }).catch(() => undefined);
    return () => { closed = true; state.remove(); token?.remove(); clearInterval(interval); };
  }, [uid, enabled, ready]);
}

function usePendingTap(uid: string | null, active: boolean | undefined) {
  useEffect(() => {
    if (Platform.OS === 'web' || !uid || !active) return;
    let cancelled = false;
    void AsyncStorage.getItem(pendingKey).then(async (raw) => {
      if (!raw || cancelled || !isCurrentAccount(uid)) return;
      await AsyncStorage.removeItem(pendingKey);
      const tap = pendingPushTap.safeParse(JSON.parse(raw));
      await openPush(tap.data ?? null, uid);
    }).catch(() => undefined);
    return () => { cancelled = true; };
  }, [uid, active]);
}

function useClearDelivered(uid: string | null) {
  const previous = useRef(uid);
  useEffect(() => {
    const changed = previous.current !== uid;
    previous.current = uid;
    if (Platform.OS === 'web' || !changed) return;
    void notificationsModule().then((notifications) => notifications.dismissAllNotificationsAsync()).catch(() => undefined);
  }, [uid]);
}

export function usePushRuntime(uid: string | null, active: boolean | undefined, enabled: boolean, ready: boolean) {
  const path = usePathname();
  const screen = useRef({ path, account: active ? uid : null });
  useEffect(() => { screen.current = { path, account: active ? uid : null }; }, [path, active, uid]);
  useDeviceBinding(uid, active === undefined && uid ? undefined : Boolean(active && enabled), ready);
  usePendingTap(uid, active);
  useClearDelivered(uid);
  const notices = useData('notifications', {}, Boolean(uid && active) && Platform.OS !== 'web', 60_000);
  const unread = notices.data?.filter((item) => !item.read_at).length ?? 0;
  useEffect(() => { setPushBadge(active && enabled ? unread : 0, uid); }, [uid, active, enabled, unread]);

  useEffect(() => {
    if (Platform.OS === 'web') return;
    let closed = false;
    const handled = new Set<string>();
    let subscription: { remove: () => void } | undefined;
    const handleTap = (identifier: string, raw: unknown) => {
      const data = parsePushData(raw);
      const key = tapDedupeKey(identifier, data);
      if (handled.has(key)) return;
      if (handled.size >= 64) handled.clear();
      handled.add(key);
      const tap = pendingPushTap.safeParse(data).data ?? null;
      const uid = screen.current.account;
      if (uid) void openPush(tap, uid);
      else if (tap) void AsyncStorage.setItem(pendingKey, JSON.stringify(tap)).catch(() => undefined);
    };
    void AsyncStorage.removeItem(legacyKey).catch(() => undefined);
    void notificationsModule().then(async (notifications) => {
      if (closed) return;
      notifications.setNotificationHandler({
        handleNotification: async (notification) => {
          const data = parsePushData(notification.request.content.data);
          const authorized = Boolean(data?.accountId && data.accountId === screen.current.account && isCurrentAccount(data.accountId));
          const show = authorized && !shouldSuppressForeground(data, screen.current.path);
          return { shouldShowBanner: show, shouldShowList: authorized, shouldPlaySound: show, shouldSetBadge: false };
        },
      });
      subscription = notifications.addNotificationResponseReceivedListener((response) => {
        handleTap(response.notification.request.identifier, response.notification.request.content.data);
      });
      const last = await notifications.getLastNotificationResponseAsync();
      if (!closed && last) {
        handleTap(last.notification.request.identifier, last.notification.request.content.data);
        await notifications.clearLastNotificationResponseAsync();
      }
    }).catch(() => undefined);
    return () => { closed = true; subscription?.remove(); };
  }, []);
}
