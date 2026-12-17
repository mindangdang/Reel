import { Avatar } from '@/components/photos';
import { Busy, Card, ErrorText, Heading, NavRow, Row, T } from '@/components/ui';
import { useFriendGroup } from '@/features/friend-groups/api';
import { useApp, useData } from '@/lib/api';
import { seoulTime, type SocialingRound } from './contract';

export function AssignedGroup({ assignment }: { assignment: SocialingRound['assignment'] }) {
  const uid = useApp((state) => state.uid);
  const self = useData('self').data;
  const group = useFriendGroup(Boolean(assignment));
  if (!assignment) return <NavRow title="채팅 목록에서 그룹 찾기" href="/social" icon="message-circle" />;
  if (group.isPending) return <Busy />;
  if (group.error) return <ErrorText error={group.error} retry={() => void group.refetch()} />;
  const data = group.data;
  if (data?.state !== 'ACTIVE' || !data.room || data.socialing?.match !== assignment.match || data.introRequired) {
    return <NavRow title="채팅 목록에서 그룹 찾기" href="/social" icon="message-circle" />;
  }
  const teammate = data.members.find(({ id }) => id === assignment.teammate);
  const others = data.members.filter(({ id }) => id !== assignment.teammate);
  return <>
    <Heading title="매칭 성공" />
    {uid && self?.nickname && teammate && <AssignedTeam title="우리 팀"
      members={[{ id: uid, name: self.nickname }, teammate]}
      intro={[{ id: uid, photo: self?.photo ?? null }, ...data.intro]} uid={uid} />}
    {others.length > 0 && <AssignedTeam title="함께 만날 팀" members={others} intro={data.intro} uid={uid} />}
    <T type="small">공통 희망 활동 · {data.socialing.activity}</T>
    {data.socialing.windows.length > 0 && <T type="small">공통 가능 일정 · {data.socialing.windows.map((window) =>
      seoulTime(window.start) + '–' + seoulTime(window.end, false)).join(' · ')}</T>}
    <NavRow title="그룹 채팅 시작" href={{ pathname: '/group/[id]', params: { id: data.room } }} icon="message-circle" push />
  </>;
}

function AssignedTeam({ title, members, intro, uid }: {
  title: string; members: { id: string; name: string }[]; intro: { id: string; photo: string | null }[]; uid: string | null;
}) {
  return <Card>
    <T type="h3" accessibilityRole="header">{title}</T>
    <Row style={{ flexWrap: 'wrap', gap: 12 }}>
      {members.map(({ id, name }) => <Row key={id} style={{ gap: 6 }}>
        <Avatar path={intro.find((profile) => profile.id === id)?.photo} name={name} size={38} />
        <T type="small">{name}{id === uid ? ' (나)' : ''}</T>
      </Row>)}
    </Row>
  </Card>;
}
