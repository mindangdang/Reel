import { useMutation, useQuery } from '@tanstack/react-query';
import { Image } from 'expo-image';
import { useLocalSearchParams } from 'expo-router';
import { useState } from 'react';
import { z } from 'zod';
import { Button, Card, Empty, ErrorText, Heading, NavRow, Screen, Skeleton, T } from '@/components/ui';
import { queryClient, useApp } from '@/lib/api';
import { photoDataUrl } from '@/lib/private-photo';
import { rpcOutput } from '@/infrastructure/supabase/rpc';
import { seoulTime } from './contract';

const shares = z.object({
  activity: z.string(),
  items: z.array(z.object({
    id: z.uuid(), note: z.string().nullable(), mission: z.string().nullable(), photo: z.boolean(),
    mine: z.boolean(), author: z.string().nullable(), createdAt: z.string(),
  })),
});
export function SocialingGroup() {
  const { id } = useLocalSearchParams<{ id: string }>();
  const uid = useApp((state) => state.uid);
  const room = z.uuid().safeParse(id);
  return <Screen back pageWidth={565}>
    <Heading title="지난 일상 공유" />
    {uid && room.success ? <GroupContent key={uid + room.data} room={room.data} uid={uid} /> : <T>그룹 주소를 확인해 주세요.</T>}
  </Screen>;
}

function GroupContent({ room, uid }: { room: string; uid: string }) {
  const key = [uid, 'socialing-shares', room];
  const list = useQuery({
    queryKey: key, gcTime: 0, retry: false, refetchInterval: 15_000,
    queryFn: () => rpcOutput('socialing_shares', 'list', { room }, shares),
  });
  const [selected, setSelected] = useState<string>();
  const [confirm, setConfirm] = useState<string>();
  const [feedback, setFeedback] = useState('');
  const openPhoto = list.data?.items.find((item) => item.id === selected && item.photo);
  const photo = useQuery({
    queryKey: [...key, openPhoto?.id], enabled: Boolean(openPhoto), gcTime: 0, retry: false,
    queryFn: () => photoDataUrl(openPhoto!.id, 'socialing'),
  });
  const change = useMutation({
    mutationFn: ({ action, id }: { action: 'remove' | 'report'; id: string }) =>
      rpcOutput('socialing_shares', action, { room, id }, z.boolean()),
    onSuccess: async (changed, { action, id }) => {
      if (!changed) return;
      if (action === 'remove' && selected === id) setSelected(undefined);
      setConfirm(undefined);
      setFeedback(action === 'report' ? '공유 신고를 접수했어요.' : '공유를 삭제했어요.');
      await queryClient.invalidateQueries({ queryKey: key });
    },
  });
  if (list.isPending) return <Skeleton />;
  if (list.error) return <ErrorText error={list.error} retry={() => void list.refetch()} />;
  return <>
    <NavRow href={{ pathname: '/group/[id]', params: { id: room } }} title="그룹 채팅 열기" icon="message-circle" />
    {feedback ? <T accessibilityLiveRegion="polite">{feedback}</T> : null}
    <ErrorText error={change.error} />
    {!list.data.items.length && <Empty title="남아 있는 일상 공유가 없어요" />}
    {list.data.items.map((item) => <Card key={item.id}>
      <T type="h3">{item.author || '그룹 친구'}</T>
      <T type="small">{seoulTime(item.createdAt)}{item.mission ? ' · 선택 미션' : ''}</T>
      {Boolean(item.note) && <T>{item.note}</T>}
      {item.photo && <Button label={selected === item.id ? '사진 닫기' : '그룹 사진 보기'} variant="secondary"
        onPress={() => setSelected(selected === item.id ? undefined : item.id)} />}
      {openPhoto?.id === item.id && <>
        {photo.isPending && <Skeleton count={1} />}
        {photo.data ? <Image source={photo.data} contentFit="contain" cachePolicy="none" accessibilityLabel="그룹에 공유한 사진"
          style={{ width: '100%', height: 190 }} /> : null}
        <ErrorText error={photo.error} />
      </>}
      <Button label={(item.mine ? '공유 삭제' : '공유 신고') + (confirm === item.id ? ' 확인' : '')}
        variant="ghost" busy={change.isPending}
        onPress={() => confirm === item.id ? change.mutate({ action: item.mine ? 'remove' : 'report', id: item.id }) : setConfirm(item.id)} />
    </Card>)}
  </>;
}
