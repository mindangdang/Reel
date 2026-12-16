import { useLocalSearchParams } from 'expo-router';
import { Button, Card, Empty, ErrorText, Heading, Screen, Skeleton, T } from '@/components/ui';
import { useExperienceFlags, useExperienceWrite } from '@/features/activities/api';
import { useGroupExperience } from '@/features/experiences/api';
import { dateLabel } from '@/lib/format';

export default function Availability() {
  const { groupId } = useLocalSearchParams<{ groupId?: string }>();
  const flags = useExperienceFlags();
  const current = useGroupExperience('availability', { groupId }, Boolean(flags.data?.availability));
  const write = useExperienceWrite('group_experience_write');
  const window = current.data;
  return <Screen back pageWidth={570}>
    <Heading title="만날 수 있는 시간" />
    {flags.error || current.error ? <ErrorText error={flags.error ?? current.error}
      retry={() => void (flags.error ? flags.refetch() : current.refetch())} />
      : flags.isPending || (flags.data?.availability && current.isPending) ? <Skeleton />
        : window?.startsAt ? <Card>
          <T>공유 중 · {dateLabel(window.startsAt)} ~ {dateLabel(window.endsAt)}</T>
          {window.budget != null && <T type="small">1인 예산 상한 {window.budget.toLocaleString('ko-KR')}원</T>}
          <Button label="가능 시간 공유 끄기" variant="ghost" busy={write.isPending}
            onPress={() => write.mutate({ action: 'availability_clear', body: { groupId } })} />
        </Card> : <Empty title="공유 중인 가능 시간이 없어요" icon="clock" />}
    {write.isSuccess && <T accessibilityLiveRegion="polite">가능 시간 공유를 껐어요.</T>}
    <ErrorText error={write.error} />
  </Screen>;
}
