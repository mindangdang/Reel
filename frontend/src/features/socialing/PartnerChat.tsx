import { useIsFocused } from 'expo-router';
import { useState } from 'react';
import { useMutation, useQuery } from '@tanstack/react-query';
import { z } from 'zod';
import { Button, Card, ErrorText, Field, T } from '@/components/ui';
import { rpcOutput } from '@/infrastructure/supabase/rpc';
import { queryClient, useApp } from '@/lib/api';
import { seoulTime } from './contract';

const messages = z.array(z.object({ id: z.uuid(), mine: z.boolean(), message: z.string(), sentAt: z.string() }));
type Message = z.infer<typeof messages>[number];

export function PartnerChat({ unit }: { unit: string }) {
  const uid = useApp((state) => state.uid);
  const focused = useIsFocused();
  const [open, setOpen] = useState(false);
  const [draft, setDraft] = useState('');
  const [history, setHistory] = useState<Message[]>([]);
  const [hasOlder, setHasOlder] = useState(true);
  const key = [uid, 'socialing-partner-chat', unit];
  const timeline = useQuery({
    queryKey: key, enabled: Boolean(uid && focused && open), refetchInterval: focused && open ? 5_000 : false,
    queryFn: () => rpcOutput('socialing_partner_chat', 'list', { unit }, messages),
  });
  const send = useMutation({
    mutationFn: (message: string) => rpcOutput('socialing_partner_chat', 'send', { unit, message }, messages),
    onSuccess: (data) => {
      if (uid !== useApp.getState().uid) return;
      queryClient.setQueryData(key, data);
      setDraft('');
    },
  });
  const older = useMutation({
    mutationFn: (first: Message) => rpcOutput('socialing_partner_chat', 'list', {
      unit, beforeAt: first.sentAt, beforeId: first.id,
    }, messages),
    onSuccess: (data) => {
      setHistory((current) => [...data, ...current]);
      setHasOlder(data.length === 30);
    },
  });
  const latest = timeline.data ?? [];
  const first = history[0] ?? latest[0];
  return <Card>
    <Button label={open ? '파트너 1대1 채팅 닫기' : '파트너 1대1 채팅'} variant="secondary" onPress={() => {
      if (open) { setHistory([]); setHasOlder(true); }
      setOpen(!open);
    }} />
    {open && <>
      <T type="small">초대를 서로 수락한 두 사람만 읽을 수 있어요.</T>
      {first && latest.length === 30 && hasOlder && <Button label="이전 메시지" variant="ghost"
        busy={older.isPending} onPress={() => older.mutate(first)} />}
      {!timeline.isError && [...history, ...latest].map((item) => <T key={item.id}>
        {item.mine ? '나' : '파트너'} · {seoulTime(item.sentAt, false)} · {item.message}
      </T>)}
      {!timeline.isError && <Field label="파트너 메시지" value={draft} onChangeText={setDraft} maxLength={500} multiline />}
      {!timeline.isError && <Button label="파트너에게 보내기" busy={send.isPending} disabled={!draft.trim()}
        onPress={() => send.mutate(draft.trim())} />}
      <ErrorText error={timeline.error ?? send.error ?? older.error} retry={() => void timeline.refetch()} />
    </>}
  </Card>;
}
