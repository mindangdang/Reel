import { router, useLocalSearchParams } from 'expo-router';
import { useState } from 'react';
import { Button, Card, Choice, ErrorText, Heading, NavRow, Row, Skeleton, T } from '@/components/ui';
import { WishForm } from '@/features/experience-programs/ActivityDemand';
import { experienceHref, money, sessionTime } from '@/features/experience-programs/contract';
import { useData } from '@/lib/api';
import { schedules, useFriendAction, useGroupActivities, useGroupActivitySignals, useGroupPrograms, useGroupRecommendations, type FriendActivity } from './api';

import { ActivityCard } from './ActivityCard';
import { ActivityForm } from './ActivityForm';
import { firstActivities } from './activity-planning';

export function FriendActivities({ room, groupSize, experienceFlow }: { room: string; groupSize: number; experienceFlow?: boolean }) {
  const read = useGroupActivities(room);
  const { activity: selectedActivity } = useLocalSearchParams<{ activity?: string }>();
  const clock = useData('self').data?.now;
  const [form, setForm] = useState<string | FriendActivity>();
  const [past, setPast] = useState(false);
  const [openedAt] = useState(Date.now);
  const now = clock ? Date.parse(clock) : openedAt;
  const systemChosen = read.data?.some((item) => item.system && item.commitmentStarted && item.state !== 'CANCELLED');
  const pastActivity = (item: FriendActivity) => item.state === 'CANCELLED' ||
    (item.state === 'VOTING' && item.options.every((slot) => Date.parse(slot) <= now)) ||
    (item.state === 'CONFIRMED' && item.chosen != null &&
      Date.parse(item.options[item.chosen - 1]) + item.minutes * 60_000 + 7 * 86_400_000 < now);
  const activities = read.data?.filter((item) => past ? pastActivity(item)
    : !(systemChosen && item.system && !item.commitmentStarted) && (item.id === selectedActivity || !pastActivity(item)));
  const ordered = activities?.slice().sort((a, b) => Number(b.id === selectedActivity) - Number(a.id === selectedActivity));
  const signals = useGroupActivitySignals(room, !read.isPending && !read.data?.some((activity) => !activity.private) || Boolean(form));
  const commonSchedule = signals.data?.schedule.map((slot) => schedules[slot as keyof typeof schedules]).filter(Boolean).join(' · ');
  return <>
    <Heading title={experienceFlow ? "우리 그룹 약속" : "우리끼리 소규모 활동"} />
    {!experienceFlow && <LegacyPlanning read={read} form={form} setForm={setForm}
      room={room} groupSize={groupSize} clock={clock} now={now} signals={signals.data} commonSchedule={commonSchedule} />}
    {read.isPending && <Skeleton />}
    <ErrorText error={read.error} retry={() => void read.refetch()} />
    {read.data?.some(pastActivity) && <Row>
      <Choice label="진행 중" active={!past} onPress={() => setPast(false)} />
      <Choice label="지난 활동" active={past} onPress={() => setPast(true)} />
    </Row>}
    {ordered?.map((activity) => <ActivityCard key={activity.id + ':' + activity.choices.join(',')} activity={activity} room={room} now={clock} />)}
  </>;
}

function LegacyPlanning({ read, form, setForm, room, groupSize, clock, now, signals, commonSchedule }: {
  read: ReturnType<typeof useGroupActivities>; form?: string | FriendActivity; setForm: (value?: string | FriendActivity) => void;
  room: string; groupSize: number; clock?: string; now: number;
  signals?: ReturnType<typeof useGroupActivitySignals>['data']; commonSchedule?: string;
}) {
  const [alternates, setAlternates] = useState(false);
  if (form) return <ActivityForm room={room} now={clock} close={() => setForm()} groupSize={groupSize}
    template={typeof form === 'string' ? form : undefined} reschedule={typeof form === 'object' ? form : undefined}
    schedules={signals?.schedule} />;
  const basis = read.data?.find((activity) => !activity.private && !activity.commitmentStarted &&
    activity.state === 'VOTING' && (!activity.system || activity.options.every((slot) => Date.parse(slot) <= now)));
  const suggestions = read.isSuccess && !read.data.some((activity) => !activity.private) ? firstActivities(signals) : [];
  return <>
    {suggestions.slice(0, alternates ? suggestions.length : 1).map((item) => <Card key={item.id}>
      <T type="h3">{item.title}</T>
      <T>{item.minutes}분 · {item.cost || '무료'}</T>
      <T type="small">{item.reason}{commonSchedule ? ' · 공통 가능 시간 ' + commonSchedule : ''}</T>
      <Button label={item.title + ' 투표 준비'} compact variant="secondary" onPress={() => setForm(item.id)} />
    </Card>)}
    {suggestions.length > 1 && <Button label={alternates ? '대안 접기' : '대안 보기'} variant="ghost" onPress={() => setAlternates(!alternates)} />}
    {basis && <Button label="다른 시간 제안하기" compact variant="secondary" onPress={() => setForm(basis)} />}
    <Button label="소규모 활동 제안하기" variant="secondary" icon="calendar" onPress={() => setForm('custom')} />
  </>;
}

export function GroupPrograms({ room }: { room: string }) {
  const region = useData('self').data?.region ?? '';
  const read = useGroupPrograms(room);
  const suggested = useGroupRecommendations(room);
  const write = useFriendAction();
  const open = (id: string) => router.push({ pathname: '/experiences/[id]', params: { id, friendRoom: room } });
  const shared = new Set(read.data?.map((program) => program.id));
  return <>
    <Heading title="다른 그룹도 만나는 프로그램" subtitle="그룹에 공유하고, 함께 갈 사람은 각자 신청 조건을 확인해요." />
    <ErrorText error={read.error ?? suggested.error ?? write.error} />
    {(read.isPending || suggested.isPending) && <Skeleton />}
    {read.data?.map((program) => <Card key={program.id}>
      <Heading title={program.title} subtitle={'그룹에 공유됨 · 1인 ' + money(program.price)} />
      <Button label="개별 참가 조건 보기" variant="secondary" onPress={() => open(program.id)} />
    </Card>)}
    {suggested.data?.filter((program) => !shared.has(program.id)).map((program) => <Card key={program.id}>
      <Heading title={program.title} subtitle={program.venue + ' · ' + sessionTime(program.starts)} />
      <T>{program.minutes}분 · 1인 {money(program.price)} · 신청 가능 {program.seats}명</T>
      <T type="small">{program.reason}</T>
      <NavRow href={experienceHref(program.id)} title="일정과 참가 조건 보기" icon="calendar" />
      <Button label="그룹에 프로그램 공유" variant="secondary" busy={write.isPending}
        onPress={() => write.mutate({ rpc: 'friend_program', action: 'share', body: { room, id: program.id } })} />
    </Card>)}
    <WishForm region={region} groupRoom={room} />
  </>;
}
