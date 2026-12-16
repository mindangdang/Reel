import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { useEffect } from 'react';
import { supabase } from '@/infrastructure/supabase/client';
import { rpcOutput } from '@/infrastructure/supabase/rpc';
import { queryClient, useApp } from '@/lib/api';
import { configured } from '@/lib/config';
import { discoveryPreferences } from './route-contract';

let subscriptionNumber = 0;

export function useDiscoveryPreferences(enabled: boolean) {
  const uid = useApp((state) => state.uid);
  const ready = useApp((state) => state.ready);
  return useQuery({
    queryKey: [uid, 'discovery_preferences'],
    enabled: ready && configured && Boolean(uid && enabled),
    queryFn: () => rpcOutput('discovery_preferences', 'get', {}, discoveryPreferences),
  });
}

export function useSaveDiscoveryPreferences() {
  const uid = useApp((state) => state.uid);
  return useMutation({
    mutationFn: (body: { ageTolerance: number; maxTravelMinutes: number }) =>
      rpcOutput('discovery_preferences', 'set', body, discoveryPreferences),
    onSuccess: (preferences) => {
      if (uid && uid === useApp.getState().uid) {
        queryClient.setQueryData([uid, 'discovery_preferences'], preferences);
      }
    },
  });
}

export function useDiscoveryRevisions(uid: string | null, active: boolean | undefined) {
  const cache = useQueryClient();
  useEffect(() => {
    if (!uid || !active) return;
    const refresh = () => {
      for (const action of ['profile', 'social_profile', 'social_wishlist', 'story_peer', 'invites']) {
        void cache.invalidateQueries({ queryKey: [uid, action] });
      }
      for (const action of ['v7_discovery', 'v7_proposal', 'v7_relationship']) {
        void cache.resetQueries({ queryKey: [uid, action] });
      }
    };
    // A previous channel can still be disconnecting after an account change.
    const channel = supabase.channel(`discovery:${uid}:${++subscriptionNumber}`)
      .on('postgres_changes', { event: '*', schema: 'public', table: 'discovery_revisions', filter: `viewer=eq.${uid}` }, refresh)
      .on('system', {}, ({ extension, status }) => {
        // Changes written before the database subscription is ready are not replayed.
        if (extension === 'postgres_changes' && status === 'ok') refresh();
      })
      .subscribe();
    return () => { void supabase.removeChannel(channel); };
  }, [active, cache, uid]);
}
