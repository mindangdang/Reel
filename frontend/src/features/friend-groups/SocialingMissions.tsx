import { useMutation, useQuery } from '@tanstack/react-query';
import { useState } from 'react';
import { View } from 'react-native';
import { z } from 'zod';
import { Button, Card, ErrorText, Field, Heading, T } from '@/components/ui';
import { useFriendGroup } from './api';
import { seoulTime } from '@/features/socialing/contract';
import { rpcOutput } from '@/infrastructure/supabase/rpc';
import { queryClient, useApp } from '@/lib/api';

const missions = z.array(z.object({
  id: z.string(), title: z.string(), hint: z.string(), reward: z.number(),
  expiresAt: z.string(), expired: z.boolean(), completed: z.boolean(),
}));

export function SocialingMissions({ room }: { room: string }) {
  const uid = useApp((state) => state.uid);
  const group = useFriendGroup();
  const current = group.data?.room === room && group.data.state === 'ACTIVE' ? group.data.socialing : undefined;
  const [open, setOpen] = useState(false);
  const [selected, setSelected] = useState('');
  const [message, setMessage] = useState('');
  const key = [uid, 'socialing_missions', room];
  const list = useQuery({
    queryKey: key, enabled: Boolean(uid && open),
    queryFn: () => rpcOutput('socialing_missions', 'list', { room }, missions),
  });
  const complete = useMutation({
    mutationFn: () => rpcOutput('socialing_missions', 'complete', { room, mission: selected, message }, missions),
    onSuccess: (data) => {
      if (uid !== useApp.getState().uid) return;
      queryClient.setQueryData(key, data);
      setMessage('');
      setSelected('');
      for (const group of ['chat', 'friend_points']) void queryClient.invalidateQueries({ queryKey: [uid, group] });
    },
  });

  if (!current?.experienceFlow && !current?.review) return null;
  return <View style={{ alignItems: 'flex-start', gap: 6 }}>
    <Button label={open ? '소개 미션 닫기' : '소개 미션 보기'} variant="ghost" compact onPress={() => setOpen(!open)} />
    {open && <>
      <T type="small">메시지는 네 사람의 채팅에 공유돼요. 미션 참여는 자유예요.</T>
      {list.isSuccess && list.data.length === 0 && <T type="small">현재 참여할 수 있는 미션이 없어요.</T>}
      {list.data?.map((item) => <Card key={item.id}>
        <Heading title={item.title} subtitle={item.completed ? '크레딧 지급 완료' : item.expired ? '기간 종료'
          : item.reward + ' 크레딧 · ' + seoulTime(item.expiresAt) + '까지'} />
        {!item.completed && !item.expired && (selected === item.id ? <>
          <T type="small">{item.hint}</T>
          <Field label="미션 메시지" value={message} onChangeText={setMessage} maxLength={300} multiline />
          <Button label="채팅에 공유하고 완료" busy={complete.isPending} disabled={message.trim().length < 12}
            onPress={() => complete.mutate()} />
          <ErrorText error={complete.error} />
        </> : <Button label={item.title + ' 작성'} variant="ghost" disabled={complete.isPending} onPress={() => {
          complete.reset();
          setSelected(item.id);
          setMessage('');
        }} />)}
      </Card>)}
      <ErrorText error={list.error} retry={() => void list.refetch()} />
    </>}
  </View>;
}
