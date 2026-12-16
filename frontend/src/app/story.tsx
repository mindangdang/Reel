import { useLocalSearchParams } from 'expo-router';
import { useState } from 'react';
import { Button, Card, Empty, ErrorText, Heading, NavRow, Screen, Skeleton, T, useColors } from '@/components/ui';
import { useOwnStory } from '@/features/social-stories/api';
import type { StoryScope } from '@/features/social-stories/contract';
import { StoryDetails } from '@/features/social-stories/StoryPreview';
import { dateLabel } from '@/lib/format';
import { useApp } from '@/lib/api';

const audienceLabels: Record<StoryScope, string> = { new: '새로운 친구', met: '만났던 친구', all: '모두' };

export default function StoryScreen() {
  const { v7 } = useLocalSearchParams<{ v7?: string }>();
  const uid = useApp((state) => state.uid);
  return <OwnStory key={`${uid}:${v7 ?? ''}`} uid={uid ?? ''} v7={v7 === '1'} />;
}

function OwnStory({ uid, v7 }: { uid: string; v7: boolean }) {
  const colors = useColors();
  const { result, clear } = useOwnStory(true, v7);
  const [confirming, setConfirming] = useState(false);
  const story = result.data?.story;
  return <Screen back pageWidth={620}>
    <Heading title="내 스토리" />
    {result.isPending ? <Skeleton /> : result.error
      ? <ErrorText error={result.error} retry={() => void result.refetch()} />
      : story ? <Card>
        <T type="h3">현재 스토리</T>
        <StoryDetails story={story} target={uid} />
        <T type="small" color={colors.textSecondary}>{audienceLabels[story.scope]} · {dateLabel(story.expiresAt)}까지</T>
        <Button label={confirming ? '이 스토리 삭제 확인' : '스토리 삭제'} variant="danger" compact busy={clear.isPending}
          onPress={() => {
            if (!confirming) setConfirming(true);
            else clear.mutate({ expectedStoryId: story.id, expectedVersion: story.version }, {
              onSuccess: () => setConfirming(false), onError: () => { void result.refetch(); },
            });
          }} />
      </Card> : <Empty title="현재 공개 중인 스토리가 없어요" icon="message-circle" />}
    {!v7 && result.data?.v7Active && <NavRow href={{ pathname: '/story', params: { v7: '1' } }}
      title="발견에서 공개 중인 스토리 관리" icon="message-circle" />}
    {clear.isSuccess && <T accessibilityLiveRegion="polite">스토리를 삭제했어요.</T>}
    <ErrorText error={clear.error} />
  </Screen>;
}
