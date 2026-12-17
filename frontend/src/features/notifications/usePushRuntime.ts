import AsyncStorage from '@react-native-async-storage/async-storage';
import { router, usePathname, type Href } from 'expo-router';
import { useEffect, useRef } from 'react';
import { Platform } from 'react-native';
import { useData } from '@/lib/api';
import { parsePushData, shouldSuppressForeground, tapDedupeKey, validatedDestination } from '@/lib/push-contract';
import { setPushBadge, syncPushRegistration, watchPushToken } from '@/lib/push';

/**
 * Push runtime: foreground presentation, tap routing (fg/bg/terminated),
 * badge sync, and registration reconciliation (V17.3 Workstream C).
 *
 * - Foreground: banner/sound/badge are suppressed only when the user is
 *   already viewing the conversation the push belongs to.
 * - Tap: destination is allowlist-validated; when signed out or onboarding is
 *   incomplete the destination is stashed and applied after sign-in, so an
 *   expired/unauthorized session never lands on a broken screen. Unknown or
 *   malformed destinations fall back to the notification inbox, where the
 *   server rechecks visibility.
 * - Terminated: the last notification response is consumed once on launch.
 */

const pendingDestinationKey = 'dongne-push-pending-destination';
const handledTaps = new Set<string>();

export function usePushRuntime(uid: string | null, active: boolean | undefined) {
  const pathname = usePathname();
  const pathnameRef = useRef(pathname);
  const readyRef = useRef(false);
  useEffect(() => { pathnameRef.current = pathname; }, [pathname]);
  useEffect(() => { readyRef.current = Boolean(uid && active); }, [uid, active]);
  const notices = useData('notifications', {}, Boolean(uid && active) && Platform.OS !== 'web', 60000);
  const unread = notices.data?.filter((item) => !item.read_at).length;

  // Registration reconciliation + token rotation.
  useEffect(() => {
    if (!uid || !active) return;
    void syncPushRegistration(uid);
    return watchPushToken(uid);
  }, [uid, active]);

  // Badge mirrors the unread inbox count while the app is in use; push
  // payloads carry the same count for background delivery.
  useEffect(() => {
    if (unread !== undefined) void setPushBadge(unread);
  }, [unread]);

  // Apply a destination stashed before sign-in.
  useEffect(() => {
    if (!uid || !active) return;
    void AsyncStorage.getItem(pendingDestinationKey).then(async (pending) => {
      if (!pending) return;
      await AsyncStorage.removeItem(pendingDestinationKey);
      router.push(validatedDestination(pending) as Href);
    }).catch(() => undefined);
  }, [uid, active]);

  useEffect(() => {
    if (Platform.OS === 'web') return;
    let cancelled = false;
    let responseSubscription: { remove: () => void } | undefined;

    const handleTap = (notificationId: string, rawData: unknown) => {
      const data = parsePushData(rawData);
      const key = tapDedupeKey(notificationId, data);
      if (handledTaps.has(key)) return;
      handledTaps.add(key);
      const destination = validatedDestination(data?.reelComm?.path ?? data?.path);
      if (readyRef.current) router.push(destination as Href);
      else void AsyncStorage.setItem(pendingDestinationKey, destination).catch(() => undefined);
    };

    void import('expo-notifications').then(async (notifications) => {
      if (cancelled) return;
      notifications.setNotificationHandler({
        handleNotification: async (notification) => {
          const data = parsePushData(notification.request.content.data);
          const suppressed = shouldSuppressForeground(data, pathnameRef.current);
          return {
            shouldShowBanner: !suppressed,
            shouldShowList: true,
            shouldPlaySound: !suppressed,
            shouldSetBadge: !suppressed,
          };
        },
      });
      responseSubscription = notifications.addNotificationResponseReceivedListener((response) => {
        handleTap(response.notification.request.identifier, response.notification.request.content.data);
      });
      // Terminated-state tap: delivered once here instead of the listener.
      const last = await notifications.getLastNotificationResponseAsync().catch(() => null);
      if (!cancelled && last) {
        handleTap(last.notification.request.identifier, last.notification.request.content.data);
        await notifications.clearLastNotificationResponseAsync().catch(() => undefined);
      }
    }).catch(() => undefined);

    return () => { cancelled = true; responseSubscription?.remove(); };
  }, []);
}
