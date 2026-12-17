import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { useQuery } from '@tanstack/react-query';
import { command, queryClient, supabase } from '@/lib/api';
import type { Message } from '@/lib/types';
import { loadMessages, useChat } from './api';

export function useGroupChat(id: string, uid: string | null, member: boolean, activated: boolean) {
  const [realtimeHealthy, setRealtimeHealthy] = useState(false);
  const chat = useChat(id, activated, realtimeHealthy);
  const [reply, setReply] = useState<Message>();
  const [privacyEpoch, setPrivacyEpoch] = useState(0);
  const [momentUpdates, setMomentUpdates] = useState<Record<string, number>>({});
  const [older, setOlder] = useState<Message[]>([]);
  const [olderError, setOlderError] = useState<unknown>();
  const [end, setEnd] = useState(false);
  const [fetchingOlder, setFetchingOlder] = useState(false);
  const historyGeneration = useRef(0);
  const revisionSeen = useRef<number | undefined>(undefined);
  const revision = useQuery({
    queryKey: [uid, 'chatPolicy'],
    enabled: Boolean(uid && activated),
    refetchInterval: realtimeHealthy ? 30000 : 10000,
    queryFn: async () => {
      const { data, error } = await supabase.from('chat_policy_revisions').select('revision').maybeSingle();
      if (error) throw error;
      return Number(data?.revision ?? 0);
    },
  });
  const latestMessageId = chat.data?.at(-1)?.id;
  const combined = useMemo(() => [...new Map([...older, ...(chat.data ?? [])].map((message) => [message.id, message])).values()], [older, chat.data]);

  const resetHistory = useCallback(() => {
    historyGeneration.current++;
    setReply(undefined);
    setOlder([]);
    setOlderError(undefined);
    setEnd(false);
    setFetchingOlder(false);
  }, []);

  const refreshPrivacy = useCallback(() => {
    resetHistory();
    setPrivacyEpoch((value) => value + 1);
    setMomentUpdates({});
    const key = [uid, 'chat', { id }];
    void queryClient.cancelQueries({ queryKey: key });
    queryClient.setQueryData(key, []);
    void Promise.all(['chat', 'groups', 'notifications'].map((kind) =>
      queryClient.invalidateQueries({ queryKey: [uid, kind] })));
  }, [resetHistory, uid, id]);

  useEffect(() => {
    if (revision.data === undefined) return;
    if (revisionSeen.current !== undefined && revisionSeen.current !== revision.data) refreshPrivacy();
    revisionSeen.current = revision.data;
  }, [revision.data, refreshPrivacy]);

  useEffect(() => {
    if (!member || !uid) return;
    let refreshTimer: ReturnType<typeof setTimeout> | undefined;
    const refreshChat = () => {
      // Coalesce bursts of realtime events into one targeted refetch.
      if (refreshTimer) return;
      refreshTimer = setTimeout(() => {
        refreshTimer = undefined;
        void queryClient.invalidateQueries({ queryKey: [uid, 'chat', { id }] });
        void queryClient.invalidateQueries({ queryKey: [uid, 'friend_group_conversation', id] });
        if (!activated) void queryClient.invalidateQueries({ queryKey: [uid, 'group', { id }] });
      }, 250);
    };
    const channel = supabase.channel(`group:${id}:${uid}`)
      .on('postgres_changes', { event: 'INSERT', schema: 'public', table: 'messages', filter: `group_id=eq.${id}` }, refreshChat)
      .on('postgres_changes', { event: 'UPDATE', schema: 'public', table: 'messages', filter: `group_id=eq.${id}` }, ({ new: row }) => {
        if (typeof row.id !== 'string') return;
        const messageId = row.id;
        setMomentUpdates((updates) => Object.fromEntries([
          ...Object.entries(updates).filter(([key]) => key !== messageId).slice(-99),
          [messageId, (updates[messageId] ?? 0) + 1],
        ]));
      })
      .on('postgres_changes', { event: '*', schema: 'public', table: 'chat_policy_revisions', filter: `viewer=eq.${uid}` }, (payload) => {
        const next = payload.new as { revision?: number; private_revision?: number };
        const prev = payload.old as { revision?: number; private_revision?: number };
        if (next.revision !== undefined && next.revision === prev.revision
          && next.private_revision !== prev.private_revision) return;
        refreshPrivacy();
        void queryClient.invalidateQueries({ queryKey: [uid, 'chatPolicy'] });
      })
      .on('system', {}, ({ extension, status }) => {
        if (extension === 'postgres_changes' && status === 'ok') refreshChat();
      })
      .subscribe((status) => {
        setRealtimeHealthy(status === 'SUBSCRIBED');
        if (status === 'SUBSCRIBED') refreshChat();
      });
    return () => {
      if (refreshTimer) clearTimeout(refreshTimer);
      setRealtimeHealthy(false);
      void supabase.removeChannel(channel);
    };
  }, [uid, id, member, activated, refreshPrivacy]);

  useEffect(() => {
    if (!latestMessageId || !uid) return;
    void command({ action: 'mark_read', body: { groupId: id } }).then(() => {
      void queryClient.invalidateQueries({ queryKey: [uid, 'groups'] });
    }).catch(() => undefined);
  }, [latestMessageId, uid, id]);
  const oldest = combined[0];
  async function earlier() {
    if (!oldest || revision.data === undefined) return;
    const generation = historyGeneration.current;
    setFetchingOlder(true);
    setOlderError(undefined);
    try {
      const messages = await loadMessages(id, oldest);
      if (generation !== historyGeneration.current) return;
      setOlder((previous) => [...messages, ...previous]);
      setEnd(messages.length < 60);
    } catch (error) { if (generation === historyGeneration.current) setOlderError(error); }
    finally { if (generation === historyGeneration.current) setFetchingOlder(false); }
  }

  return { chat, combined, end, earlier, fetchingOlder, olderError, refreshPrivacy, reply, setReply,
    canLoadEarlier: revision.data !== undefined, privacyEpoch, momentUpdates };
}
