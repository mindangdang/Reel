import { useMutation } from '@tanstack/react-query';
import { useState } from 'react';
import { Button, Choice, ErrorText, T } from '@/components/ui';
import { useApp } from '@/lib/api';
import { choosePrivatePhoto, photoRequest } from '@/lib/private-photo';
import { MomentDialog } from './MomentDialog';

export function LegacyPhotoComposer({ uid, room, available, close, published }: {
  uid: string; room: string; available: boolean; close: () => void; published: () => void;
}) {
  const [consent, setConsent] = useState(false);
  const upload = useMutation({
    mutationFn: async () => {
      const bytes = await choosePrivatePhoto();
      if (!bytes || useApp.getState().uid !== uid) return false;
      await photoRequest({ action: 'upload', scope: 'socialing', meeting: room, consent: '1' }, bytes, uid);
      return true;
    },
    onSuccess: (saved) => { if (saved && useApp.getState().uid === uid) published(); },
  });
  return <MomentDialog title="그룹 사진 공유" onClose={() => { if (!upload.isPending) close(); }}>
    <T type="small">{available
      ? 'Moment가 열리기 전까지 사진은 그룹의 일상 공유 기록에서 볼 수 있어요. 함께 찍힌 사람의 동의를 확인해 주세요.'
      : '새 사진은 이제 채팅의 Moment에서 공유할 수 있어요.'}</T>
    {available && <>
      <Choice label="이 그룹에 사진을 공유하는 데 동의해요" active={consent}
        onPress={() => { if (!upload.isPending) setConsent(!consent); }} />
      <Button label="앨범에서 선택해 공유" icon="image" disabled={!consent} busy={upload.isPending}
        onPress={() => upload.mutate()} />
    </>}
    <ErrorText error={upload.error} />
  </MomentDialog>;
}
