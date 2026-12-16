import { useMutation, useQuery } from '@tanstack/react-query';
import { useLocalSearchParams } from 'expo-router';
import { z } from 'zod';
import { Card, Choice, Empty, ErrorText, Heading, NavRow, Row, Screen, Skeleton, T } from '@/components/ui';
import { idSchema } from '@/infrastructure/supabase/contracts';
import { rpcOutput } from '@/infrastructure/supabase/rpc';
import { queryClient, useApp, useData } from '@/lib/api';
import { ExperiencePlan } from './ExperiencePlan';
import { ActivityCard } from './ActivityCard';
import { ActivityCommitment } from './ActivityCommitment';
import { useFriendGroup, useGroupActivities } from './api';
import { GroupMemory } from './GroupMemory';
import { PostActivityActions } from './PostActivityActions';

export function GroupActivityDetail() {
  const { id: input } = useLocalSearchParams<{ id?: string }>();
  return <Screen back pageWidth={720}>
    <Heading title="그룹 약속" />
    <GroupActivity id={idSchema.safeParse(input).data} />
  </Screen>;
}

function GroupActivity({ id }: { id?: string }) {
  const group = useFriendGroup(Boolean(id));
  const room = group.data?.state === 'ACTIVE' && !group.data.introRequired ? group.data.room ?? '' : '';
  const activities = useGroupActivities(room);
  const now = useData('self').data?.now;
  const activity = activities.data?.find((item) => item.id === id);

  if (!id) return <Unavailable />;
  if (group.isPending || (room && activities.isPending)) return <Skeleton count={2} />;
  if (group.error || activities.error) return <ErrorText error={group.error ?? activities.error}
    retry={() => void (group.error ? group.refetch() : activities.refetch())} />;
  if (!activity) return <>
    <ActivityCommitment id={id} archived empty={<Unavailable />} />
    <GroupMemory id={id} />
  </>;
  const starts = activity.chosen ? activity.options[activity.chosen - 1] : undefined;
  const time = now ? Date.parse(now) : new Date().getTime();
  const ended = Boolean(starts && time >= Date.parse(starts) + activity.minutes * 60_000);
  const finished = group.data?.engagement?.establishedActivity === id && ended;
  return <>
    <ActivityCard key={activity.id + ':' + activity.choices.join(',')} activity={activity} room={room} now={now} />
    {activity.experienceFlow && group.data?.socialing?.match &&
      <ExperiencePlan match={group.data.socialing.match} appointment={id} />}
    {activity.experienceFlow && <ExperienceFeedback id={id} phase={ended ? 'satisfaction' : 'expectation'} />}
    {ended && activity.experienceFlow && <GroupMemory id={id} />}
    <PostActivityActions key={id} id={id} room={room} finished={finished} />
  </>;
}

function Unavailable() {
  return <Empty title="이 약속을 열 수 없어요" icon="calendar">
    <NavRow href="/" title="홈에서 내 그룹 보기" icon="home" />
  </Empty>;
}

const feedback = z.object({ version: z.number(), rating: z.number().nullable() }).nullable();

function ExperienceFeedback({ id, phase }: { id: string; phase: 'expectation' | 'satisfaction' }) {
  const uid = useApp((state) => state.uid);
  const queryKey = [uid, 'socialing_feedback', id, phase];
  const read = useQuery({
    queryKey, enabled: Boolean(uid),
    queryFn: () => rpcOutput('socialing_feedback', 'read', { id, phase }, feedback),
  });
  const save = useMutation({
    mutationFn: (rating: number) => rpcOutput('socialing_feedback', 'save', {
      id, phase, rating, version: read.data?.version,
    }, feedback),
    onSuccess: (result) => queryClient.setQueryData(queryKey, result),
  });
  if (!read.data) return null;
  const title = phase === 'expectation' ? '이번 활동이 얼마나 기대되나요?' : '이번 활동은 얼마나 만족스러웠나요?';
  return <Card>
    <Heading title={title} subtitle="선택 응답 · 그룹원에게 공개되지 않아요." />
    <Row style={{ flexWrap: 'wrap' }}>
      {[1, 2, 3, 4, 5].map((rating) => <Choice key={rating} label={rating + '점'} active={read.data?.rating === rating}
        onPress={() => { if (!save.isPending) save.mutate(rating); }} />)}
    </Row>
    <T type="small">1점은 가장 낮고 5점은 가장 높아요.</T>
    <ErrorText error={save.error} />
  </Card>;
}
