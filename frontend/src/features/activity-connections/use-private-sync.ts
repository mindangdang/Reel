import { useFocusEffect } from 'expo-router';
import { useCallback, useEffect, useRef, useState } from 'react';
import { AppState } from 'react-native';
import { supabase } from '@/lib/api';

type Refetch = () => Promise<{ isError?: boolean }>;

/**
 * Private-chat synchronization (V17.4 Phase 3): the authorized,
 * content-free private_revision signal is primary; bounded fallback
 * polling with backoff runs only while realtime is unhealthy, the screen
 * is focused, and the app is active. Every signal triggers an authorized
 * re-read — the signal itself never proves continued access.
 */
export function usePrivateSync(uid: string | null, refetch: Refetch) {
  const [channelHealthy, setChannelHealthy] = useState(false);
  const [focused, setFocused] = useState(true);
  const [active, setActive] = useState(AppState.currentState === 'active');
  const refetchRef = useRef(refetch);
  useEffect(() => { refetchRef.current = refetch; });
  const pollDelay = useRef(12_000);
  const healthy = channelHealthy && focused && active;

  useFocusEffect(useCallback(() => {
    setFocused(true);
    void refetchRef.current();
    return () => setFocused(false);
  }, []));
  useEffect(() => {
    const subscription = AppState.addEventListener('change', (state) => {
      setActive(state === 'active');
      if (state === 'active') void refetchRef.current();
    });
    return () => subscription.remove();
  }, []);

  useEffect(() => {
    if (!uid || !focused || !active) return;
    let timer: ReturnType<typeof setTimeout> | undefined;
    const channel = supabase.channel(`private-revision:${uid}`)
      .on('postgres_changes', { event: '*', schema: 'public', table: 'chat_policy_revisions', filter: `viewer=eq.${uid}` },
        (payload) => {
          const next = payload.new as { private_revision?: number };
          const prev = payload.old as { private_revision?: number };
          if (next.private_revision === prev.private_revision || timer) return;
          timer = setTimeout(() => { timer = undefined; void refetchRef.current(); }, 250);
        })
      .subscribe((status) => {
        setChannelHealthy(status === 'SUBSCRIBED');
        if (status === 'SUBSCRIBED') void refetchRef.current();
      });
    return () => {
      if (timer) clearTimeout(timer);
      setChannelHealthy(false);
      void supabase.removeChannel(channel);
    };
  }, [uid, focused, active]);

  useEffect(() => {
    if (healthy || !focused || !active) return;
    let cancelled = false;
    let timer: ReturnType<typeof setTimeout>;
    const tick = async () => {
      const result = await refetchRef.current().catch(() => ({ isError: true }));
      if (cancelled) return;
      pollDelay.current = result.isError ? Math.min(60_000, pollDelay.current * 2) : 12_000;
      timer = setTimeout(() => void tick(), pollDelay.current);
    };
    timer = setTimeout(() => void tick(), pollDelay.current);
    return () => { cancelled = true; clearTimeout(timer); };
  }, [healthy, focused, active]);

  return { healthy };
}
