import { useState } from 'react';
import { Button, ErrorText, T } from '@/components/ui';
import { useCommand } from '@/lib/api';

export function BlockMember({ id }: { id: string }) {
  const [confirm, setConfirm] = useState(false);
  const block = useCommand();
  if (block.isSuccess) return <T accessibilityLiveRegion="polite">그룹원을 차단했어요.</T>;
  if (!confirm) return <Button label="그룹원 차단" variant="ghost" onPress={() => setConfirm(true)} />;
  return <>
    <T>차단하면 서로의 소개와 개인 요청이 제한돼요. 차단 목록에서 해제할 수 있어요.</T>
    <Button label="그룹원 차단 확인" variant="danger" busy={block.isPending}
      onPress={() => block.mutate({ action: 'block', body: { userId: id } })} />
    <Button label="차단 취소" variant="ghost" disabled={block.isPending}
      onPress={() => { block.reset(); setConfirm(false); }} />
    <ErrorText error={block.error} />
  </>;
}
