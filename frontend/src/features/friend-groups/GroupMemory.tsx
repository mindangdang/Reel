import { useState } from 'react';
import { useMutation, useQuery } from '@tanstack/react-query';
import { Image } from 'expo-image';
import { z } from 'zod';
import { Button, Card, Choice, ErrorText, Field, Heading, Skeleton, T } from '@/components/ui';
import { rpcOutput } from '@/infrastructure/supabase/rpc';
import { queryClient, useApp } from '@/lib/api';
import { choosePrivatePhoto, photoDataUrl, photoRequest } from '@/lib/private-photo';

const memory = z.object({
  room: z.uuid(),
  canWrite: z.boolean(),
  canRemove: z.boolean(),
  canUpload: z.boolean(),
  photoAgreed: z.boolean(),
  credit: z.number(),
  note: z.string().nullable(),
  photos: z.array(z.object({ id: z.uuid(), mine: z.boolean() })),
}).nullable();

type MemoryChange =
  | { action: 'memory_note' | 'memory_remove' }
  | { action: 'memory_photo_consent'; agreed: boolean }
  | { action: 'upload' }
  | { action: 'delete' | 'report'; photo: string };

export function GroupMemory({ id }: { id: string }) {
  const uid = useApp((state) => state.uid);
  const [note, setNote] = useState('');
  const [picturedPeopleAgree, setPicturedPeopleAgree] = useState(false);
  const [open, setOpen] = useState<string>();
  const [confirmReport, setConfirmReport] = useState<string>();
  const key = [uid, 'friend_commitment', 'memory_status', id];
  const read = useQuery({
    queryKey: key, enabled: Boolean(uid),
    refetchInterval: (query) => query.state.data ? 15_000 : false,
    queryFn: () => rpcOutput('friend_commitment', 'memory_status', { id }, memory),
  });
  const activePhoto = read.data?.photos.find((item) => item.id === open)?.id;
  const preview = useQuery({
    queryKey: [...key, 'photo', activePhoto], enabled: Boolean(activePhoto), gcTime: 0, retry: false,
    queryFn: () => photoDataUrl(activePhoto!, 'socialing'),
  });
  const write = useMutation({
    mutationFn: async (command: MemoryChange) => {
      const { action } = command;
      if (action === 'upload') {
        const room = read.data?.room;
        if (!room || !picturedPeopleAgree) return read.data;
        const bytes = await choosePrivatePhoto();
        if (!bytes) return read.data;
        await photoRequest({ action, scope: 'socialing', meeting: room, appointment: id, consent: '1' }, bytes);
        return rpcOutput('friend_commitment', 'memory_status', { id }, memory);
      }
      if (action === 'delete') {
        await photoRequest({ action, scope: 'socialing', photo: command.photo });
        return rpcOutput('friend_commitment', 'memory_status', { id }, memory);
      }
      if (action === 'report') {
        const room = read.data?.room;
        if (!room) return read.data;
        await rpcOutput('socialing_shares', action, { room, id: command.photo }, z.boolean());
        return rpcOutput('friend_commitment', 'memory_status', { id }, memory);
      }
      return rpcOutput('friend_commitment', action, {
        id, note: note.trim(), agreed: action === 'memory_photo_consent' ? command.agreed : undefined,
      }, memory);
    },
    onSuccess: (result, command) => {
      if (uid !== useApp.getState().uid) return;
      queryClient.setQueryData(key, result);
      if (command.action === 'memory_note') setNote('');
      if (command.action === 'report') setConfirmReport(undefined);
      if (command.action === 'upload' || command.action === 'memory_photo_consent') setPicturedPeopleAgree(false);
      return queryClient.invalidateQueries({ queryKey: [uid, 'friend_points'] });
    },
  });

  if (!read.data) return null;
  const item = read.data;
  return <Card>
    <Heading title="함께한 추억" />
    {item.note ? <T>{item.note}</T> : null}
    {item.canWrite && <>
      <Field label="확인된 참석자에게 남길 한 줄" value={note} onChangeText={setNote} multiline maxLength={240} />
      <Button label={`추억 남기기 · +${item.credit}C`} onPress={() => write.mutate({ action: 'memory_note' })}
        busy={write.isPending} disabled={!note.trim()} />
    </>}
    {item.canRemove && <Button label="내 추억 삭제" onPress={() => write.mutate({ action: 'memory_remove' })}
      variant="secondary" busy={write.isPending} />}
    <T type="small">참석이 확인된 그룹원 모두가 동의하면 사진을 공유할 수 있어요. 동의를 철회하면 공유 사진을 숨겨요.</T>
    <Button label={item.photoAgreed ? '사진 공유 동의 철회' : '이 만남의 사진 공유에 동의'} variant="secondary"
      busy={write.isPending} onPress={() => write.mutate({ action: 'memory_photo_consent', agreed: !item.photoAgreed })} />
    {item.photoAgreed && !item.canUpload && <T type="small">다른 참석자의 사진 공유 동의를 기다리고 있어요.</T>}
    {item.canUpload && <>
      <Choice label="이 사진 속 모든 사람이 공개 범위에 동의했어요" active={picturedPeopleAgree}
        onPress={() => setPicturedPeopleAgree(!picturedPeopleAgree)} />
      <Button label={item.canWrite ? `추억 사진 공유 · +${item.credit}C` : '추억 사진 공유'} variant="secondary"
        busy={write.isPending} disabled={!picturedPeopleAgree} onPress={() => write.mutate({ action: 'upload' })} />
    </>}
    {item.photos.map((photo, index) => <Button key={photo.id}
      label={photo.id === activePhoto ? '사진 닫기' : `추억 사진 ${index + 1} 보기`}
      variant="ghost" onPress={() => setOpen(photo.id === activePhoto ? undefined : photo.id)} />)}
    {activePhoto ? <>
      {preview.isPending && <Skeleton count={1} />}
      {preview.data ? <Image source={preview.data} cachePolicy="none" contentFit="contain"
        accessibilityLabel="함께한 만남의 추억 사진" style={{ width: '100%', height: 230 }} /> : null}
      <ErrorText error={preview.error} />
      {item.photos.some((photo) => photo.id === activePhoto && photo.mine) ?
        <Button label="내 사진 삭제" variant="ghost" busy={write.isPending}
          onPress={() => write.mutate({ action: 'delete', photo: activePhoto })} /> :
        <Button label={confirmReport === activePhoto ? '사진 신고 확인' : '사진 신고'} variant="ghost" busy={write.isPending}
          onPress={() => confirmReport === activePhoto ? write.mutate({ action: 'report', photo: activePhoto }) : setConfirmReport(activePhoto)} />}
    </> : null}
    <ErrorText error={write.error} />
  </Card>;
}
