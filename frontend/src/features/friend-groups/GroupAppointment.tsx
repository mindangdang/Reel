import { useLocalSearchParams } from 'expo-router';
import { useState } from 'react';
import { Button, Empty, ErrorText, Heading, NavRow, Screen, Skeleton } from '@/components/ui';
import { sessionTime } from '@/features/experience-programs/contract';
import { Benefits } from '@/features/socialing/Benefits';
import { idSchema } from '@/infrastructure/supabase/contracts';
import { useApp, useData } from '@/lib/api';
import { useFriendGroup, useFriendChatVisit, useGroupActivities, type FriendGroup } from './api';
import { ExperiencePlan } from './ExperiencePlan';
import { FriendActivities } from './FriendGroupActivities';
import { firstActivityPoll } from './group-engagement';

export function GroupAppointment() {
  const { id } = useLocalSearchParams<{ id: string }>();
  const room = idSchema.safeParse(id).data ?? '';
  const group = useData('group', { id: room }, Boolean(room));
  const current = useFriendGroup(Boolean(room));
  const details = group.data;
  return <Screen back pageWidth={720}>
    <Heading title="그룹 약속" subtitle={group.data?.name} />
    {!room ? <Empty title="약속 주소를 확인해 주세요" />
      : group.isPending || current.isPending ? <Skeleton />
      : group.error || current.error ? <ErrorText error={group.error ?? current.error}
        retry={() => void (group.error ? group.refetch() : current.refetch())} />
      : !details?.friendGroup || details.introRequired || !details.activatedAt ? <Empty title="이 그룹의 약속을 열 수 없어요" />
      : <AppointmentContent room={room} groupSize={details.memberCount}
        current={current.data?.room === room && current.data.state === 'ACTIVE' ? current.data : undefined} />}
  </Screen>;
}

function AppointmentContent({ room, groupSize, current }: {
  room: string; groupSize: number; current?: FriendGroup;
}) {
  const match = current?.socialing?.experienceFlow ? current.socialing.match : undefined;
  const [benefits, setBenefits] = useState(false);
  const uid = useApp((state) => state.uid);
  const clock = useData('self').data?.now;
  const appointments = useGroupActivities(room);
  const canOrganize = Boolean(current && current.engagement?.state !== 'EXPIRED' && current.engagement?.state !== 'CLOSED');
  const hasPoll = Boolean(clock && firstActivityPoll(appointments.data, Date.parse(clock)).length);
  useFriendChatVisit(room, canOrganize && current?.v113 === true, hasPoll);

  if (canOrganize && !match) return <FriendActivities room={room} groupSize={groupSize} />;
  return <>
    {canOrganize && match && <>
      <ExperiencePlan match={match} />
      {uid && <>
        <Button label={benefits ? '장소 혜택 접기' : '장소 혜택 보기'} variant="ghost" onPress={() => setBenefits(!benefits)} />
        {benefits && <Benefits room={room} uid={uid} />}
      </>}
    </>}
    {appointments.isPending && <Skeleton />}
    <ErrorText error={appointments.error} retry={() => void appointments.refetch()} />
    {appointments.data?.filter((item) => !item.private).map((item) => <NavRow key={item.id} push icon="calendar"
      href={{ pathname: '/group-activity/[id]', params: { id: item.id } }} title={item.title}
      subtitle={item.state === 'CANCELLED' ? '취소된 약속' : item.chosen ? sessionTime(item.options[item.chosen - 1]) : '약속 조건 확인'} />)}
  </>;
}
