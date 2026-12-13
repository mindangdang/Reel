import { useQueryClient } from '@tanstack/react-query';
import { useEffect } from 'react';
import { supabase } from '@/infrastructure/supabase/client';

let subscriptionNumber = 0;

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
