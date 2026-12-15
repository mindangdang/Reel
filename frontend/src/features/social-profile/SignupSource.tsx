import { useState } from 'react';
import { Button, Card, Choice, ErrorText, T } from '@/components/ui';
import { useCommand } from '@/lib/api';

const sources = [
  ['friend', '친구 초대'], ['community', '학교 또는 커뮤니티'], ['social', 'SNS'],
  ['search', '검색'], ['advertising', '광고'], ['other', '기타'],
] as const;

export function SignupSource({ invited }: { invited: boolean }) {
  const [open, setOpen] = useState(false);
  const [saved, setSaved] = useState(false);
  const [source, setSource] = useState<string | undefined>(invited ? 'friend' : undefined);
  const update = useCommand();
  if (saved) return <T type="small" accessibilityLiveRegion="polite">가입 경로를 기록했어요.</T>;
  if (!open) return <Button label="어디서 알게 되었나요? (선택)" variant="ghost" onPress={() => setOpen(true)} />;
  return <Card>
    {sources.map(([id, label]) => <Choice key={id} label={label} active={source === id} onPress={() => setSource(id)} />)}
    <Button label="가입 경로 저장" disabled={!source} busy={update.isPending}
      onPress={() => { if (source) update.mutate({ action: 'v16_signup_source', body: { source } }, { onSuccess: () => setSaved(true) }); }} />
    <Button label="건너뛰기" variant="ghost" onPress={() => setOpen(false)} />
    <ErrorText error={update.error} />
  </Card>;
}
