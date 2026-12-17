import { router } from 'expo-router';
import { useState } from 'react';
import { Avatar } from '@/components/photos';
import { Button, Card, ErrorText, Heading, NavRow, Row, Skeleton, T } from '@/components/ui';
import { InterestMessageComposer } from '@/features/activity-connections/InterestMessageComposer';
import { conversationHref, matchedActivityHref, useAppointmentPeers } from '@/features/activity-connections/api';
import { observeSocialEngagement } from '@/lib/product-observation';
import { useFriendCommitment } from './commitment-api';

export function PostActivityActions({ id, room }: { id: string; room?: string }) {
  const receipt = useFriendCommitment(id, true);
  if (receipt.isError || !receipt.data?.attendance) return null;
  return <>
    <Heading title="함께한 활동을 이어가 볼까요?" />
    {room && <Button label="우리 그룹과 다음 활동 정하기" icon="calendar" onPress={() => {
      observeSocialEngagement('post_activity_action_selected', 'activity_completed', 'next', undefined, id);
      router.push({ pathname: '/group-appointment/[id]', params: { id: room } });
    }} />}
    <AttendedPeers id={id} />
  </>;
}

function AttendedPeers({ id }: { id: string }) {
  const peers = useAppointmentPeers(id);
  const [expanded, setExpanded] = useState(false);
  const [compose, setCompose] = useState<string>();
  if (peers.isPending) return <Skeleton count={1} />;
  if (peers.error) return <ErrorText error={peers.error} retry={() => void peers.refetch()} />;
  if (!peers.data?.length) return null;
  return <>
    <Button label={expanded ? '함께 만난 그룹원 접기' : '함께 만난 그룹원'} icon="users" variant="secondary"
      onPress={() => setExpanded(!expanded)} />
    {expanded && peers.data.map((person) => <Card key={person.id}>
      {compose === person.id ? <InterestMessageComposer peer={person.id} nickname={person.nickname} photo={person.photo}
        scope="friend_group" context={person.room} source="activity_completed" onCancel={() => setCompose(undefined)} /> : <>
        <Row><Avatar path={person.photo} name={person.nickname} size={36} /><Heading title={person.nickname} /></Row>
        {person.chatId ? <>
          <NavRow href={conversationHref('private', person.chatId)} title="개인 대화 열기" icon="message-circle" />
          {person.jointAllowed && <NavRow
            href={matchedActivityHref(person.id, person.chatId, 'group_member')} title="공동 참여할 활동 찾기" icon="calendar" />}
        </> : null}
        {person.canRequest && <Button label="호감 메시지 쓰기" variant="ghost" onPress={() => setCompose(person.id)} />}
        {!person.chatId && !person.canRequest && <T type="small">지금은 새 개인 요청을 보낼 수 없어요.</T>}
      </>}
    </Card>)}
  </>;
}
