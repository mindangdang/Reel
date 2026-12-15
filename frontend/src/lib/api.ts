import { useMutation, useQuery, QueryClient } from '@tanstack/react-query';
import { create } from 'zustand';
import { supabase } from '@/infrastructure/supabase/client';
import { rpcOutput } from '@/infrastructure/supabase/rpc';
import { commandResponse, queryResponse, type AppCommand, type AppQuery, type AppQueryBody } from './app-contract';
import type { IntentSearch } from '@/features/meeting-intents/contract';
import { configured, mockMode } from './config';
import { accountQueryPredicate } from './account-queries';

export { supabase };

let searchSequence = 0;

type AppStateData = { uid: string | null; ready: boolean; intentDraft?: IntentSearch; searches: Record<string, IntentSearch>; saveSearch: (criteria: IntentSearch) => string; clear: () => void };
export const useApp = create<AppStateData>((set) => ({
  uid: null, ready: false, searches: {},
  saveSearch: (criteria) => {
    const id = (searchSequence += 1).toString();
    set(({ searches }) => ({ searches: { ...Object.fromEntries(Object.entries(searches).slice(-39)), [id]: criteria } }));
    return id;
  },
  clear: () => set({ intentDraft: undefined, searches: {} }),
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
  const { data: { subscription } } = supabase.auth.onAuthStateChange((_event, session) => {
    const uid = session?.user.id ?? null;
    if (uid !== useApp.getState().uid) {
      queryClient.clear();
      useApp.getState().clear();
    }
    useApp.setState({ uid, ready: true });
  });
  return () => subscription.unsubscribe();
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

export async function createMockAccount() {
  if (!mockMode) throw new Error('개발 환경 전용 기능이에요.');
  const { data, error } = await supabase.auth.signInAnonymously();
  if (error || !data.user) throw new Error('가입을 시작하지 못했어요. 잠시 후 다시 시도해 주세요.');
  return data.user.id;
}
