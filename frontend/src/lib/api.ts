import { useMutation, useQuery, QueryClient } from '@tanstack/react-query';
import { Image } from 'expo-image';
import { create } from 'zustand';
import { supabase } from '@/infrastructure/supabase/client';
import { rpcOutput } from '@/infrastructure/supabase/rpc';
import { commandResponse, queryResponse, type AppCommand, type AppQuery, type AppQueryBody } from './app-contract';
import { configured } from './config';
import { syncPendingFriendInviteAccount } from './pending-friend-invite';
import { accountQueryPredicate } from './account-queries';
import { clearOutboxAccount } from './messaging/storage';
import { mediaCoordinator } from './media/coordinator';
import { clearMomentDrafts } from './moment-storage';
import { AUTH_INTENT_STORAGE_KEY, authSessionId, sessionTransition } from './session-state';
import AsyncStorage from '@react-native-async-storage/async-storage';
import { Platform } from 'react-native';

export { supabase };

type AppStateData = { uid: string | null; ready: boolean; sessionId: string | null; sessionRevision: number; clear: () => void };
export const useApp = create<AppStateData>(() => ({
  uid: null, ready: false, sessionId: null, sessionRevision: 0,
  clear: () => undefined,
}));
export const queryClient = new QueryClient({ defaultOptions: { queries: { retry: 1, staleTime: 15000 } } });

/** True while uid is still the signed-in account; guards async completions after account switches. */
export function isCurrentAccount(uid: string | null | undefined) {
  return Boolean(uid) && uid === useApp.getState().uid;
}

/** Invalidate every cached query for one account, or only the named query scopes. */
export function invalidateAccountQueries(uid: string | null | undefined, scopes?: readonly string[]) {
  if (!uid) return Promise.resolve();
  return queryClient.invalidateQueries({ predicate: accountQueryPredicate(uid, scopes) });
}

/**
 * Reset all account-scoped queries after a privacy revision (block/report/withdrawal).
 * Derived from the uid key prefix instead of a hand-maintained scope list, so new
 * features cannot leak stale personal data by forgetting to register a scope.
 */
export async function resetAccountQueries(uid: string | null | undefined) {
  if (!uid) return;
  // Privacy revision: cached private media must not survive it.
  mediaCoordinator.clearAccount(uid);
  // Cancel first: resetQueries alone waits for in-flight fetches to settle,
  // which would let a stale personal response land (and block the caller)
  // after a privacy revision.
  await queryClient.cancelQueries({ predicate: accountQueryPredicate(uid) });
  await queryClient.resetQueries({ predicate: accountQueryPredicate(uid) });
}

export function observeSession() {
  if (!configured) {
    useApp.setState({ uid: null, ready: true });
    return () => undefined;
  }
  const { data: { subscription } } = supabase.auth.onAuthStateChange((event, session) => {
    const transition = sessionTransition(event, session?.user.id ?? null, useApp.getState().uid);
    syncPendingFriendInviteAccount(transition.uid, transition.signedOut);
    if (transition.signedOut) {
      // A recorded login/register intent must not carry into the next
      // account session on this device.
      if (Platform.OS === 'web') {
        try { window.sessionStorage.removeItem(AUTH_INTENT_STORAGE_KEY); } catch { /* Already gone. */ }
      } else {
        void AsyncStorage.removeItem(AUTH_INTENT_STORAGE_KEY).catch(() => undefined);
      }
    }
    if (transition.clearAccountCaches) {
      const previousUid = useApp.getState().uid;
      if (previousUid) mediaCoordinator.clearAccount(previousUid);
      queryClient.clear();
      useApp.getState().clear();
      // Media isolation: private photos are rendered with cachePolicy
      // "none", but any cached image bytes must still not survive an
      // account switch or logout on a shared device.
      void Image.clearMemoryCache().catch(() => undefined);
      void Image.clearDiskCache().catch(() => undefined);
    }
    const sessionId = authSessionId(session?.access_token);
    useApp.setState((state) => ({ uid: transition.uid, ready: true, sessionId,
      sessionRevision: state.sessionRevision + Number(transition.accountChanged || sessionId !== state.sessionId) }));
  });
  return () => subscription.unsubscribe();
}

export async function signOutCurrentSession() {
  const uid = useApp.getState().uid;
  // Explicit logout removes this account's pending private messages from
  // the device; they must not remain accessible on a shared device.
  if (uid) {
    await clearOutboxAccount(uid);
    // Explicit logout also removes sensitive Moment draft files.
    await clearMomentDrafts(uid).catch(() => undefined);
    mediaCoordinator.clearAccount(uid);
  }
  const { error } = await supabase.auth.signOut({ scope: 'local' });
  // Supabase clears the local session before attempting remote revocation.
  if (error && isCurrentAccount(uid)) throw new Error('로그아웃을 완료하지 못했어요.');
}

export function useData<Action extends AppQuery>(action: Action, body?: AppQueryBody<NoInfer<Action>>, enabled = true, interval?: number) {
  const uid = useApp((state) => state.uid);
  return useQuery({
    queryKey: [uid, action, body ?? {}], queryFn: () => rpcOutput('app_query', action, body ?? {}, queryResponse[action]),
    enabled: Boolean(uid) && enabled, refetchInterval: interval,
  });
}

export function command({ action, body = {} }: AppCommand) {
  return rpcOutput('app_command', action, body, commandResponse);
}

export function useCommand() {
  return useMutation({
    mutationFn: command,
    onMutate: () => useApp.getState().uid,
    onSuccess: async (_result, { action }, uid) => {
      if (!isCurrentAccount(uid)) return;
      if (action === 'block' || action === 'unblock') useApp.getState().clear();
      if (action === 'send_message') {
        await invalidateAccountQueries(uid, ['chat', 'groups', 'group', 'friend_points', 'friend_group', 'friend_group_conversation']);
        return;
      }
      await invalidateAccountQueries(uid);
    },
  });
}
