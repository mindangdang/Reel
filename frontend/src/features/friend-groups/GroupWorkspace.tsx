import { router } from 'expo-router';
import { useState } from 'react';
import { Avatar } from '@/components/photos';
import { Button, Card, Choice, ErrorText, Heading, NavRow, Row, T } from '@/components/ui';
import { InterestMessageComposer } from '@/features/activity-connections/InterestMessageComposer';
import { conversationHref, useMatchedFriends } from '@/features/activity-connections/api';
import { useData } from '@/lib/api';
import { BlockMember } from './BlockMember';
import { ActivityForm } from './ActivityForm';
import { occupations, useFriendGroupWrite, type FriendGroup } from './api';
import { GroupPrograms } from './FriendGroupActivities';
import { GroupEngagementNotice } from './GroupEngagementNotice';
import { IntroSafety } from './IntroSafety';
import { PrivacyChoices } from './PrivacyChoices';

export function GroupWorkspace({ group, room, initialMember, section, leaving, leaveError, onLeave }: {
  group: FriendGroup; room: string; initialMember?: string; section?: string;
  leaving: boolean; leaveError: unknown; onLeave: (rematch: boolean) => void;
}) {
  const [peer, setPeer] = useState<string>();
  const member = initialMember;
  const [compose, setCompose] = useState(false);
  const clock = useData('self').data?.now;
  const groupSize = group.members.length + 1;
  const selected = group.members.find((person) => person.id === member);
  const personalActions = selected?.receive && selected.relationshipAllowed;
  const selectedIntro = group.intro.find((person) => person.id === member);
  const matched = useMatchedFriends(selected?.connected === true);
  const friend = matched.data?.find((item) => item.id === member);
  const appointment = { pathname: '/group-appointment/[id]' as const, params: { id: room } };
  if (section === 'engagement') return <Card>
    <Heading title="그룹 소셜링" />
    {group.engagement && <GroupEngagementNotice engagement={group.engagement} controls />}
    <NavRow href={appointment} title="첫 활동 확인" icon="calendar" push />
  </Card>;
  if (section === 'activity') return <NavRow href={appointment} title="그룹 약속 보기" icon="calendar" push />;
  if (section === 'programs') return <GroupPrograms room={room} />;
  if (section === 'privacy') return <PrivacySection group={group} room={room}
    leaving={leaving} leaveError={leaveError} onLeave={onLeave} />;
  return <>
    <MemberProfileCard group={group} room={room} initialMember={initialMember} selected={selected}
      selectedIntro={selectedIntro} friend={friend} personalActions={personalActions}
      peer={peer} setPeer={setPeer} compose={compose} setCompose={setCompose} />
    {selected && personalActions && !selected.connected && compose && <InterestMessageComposer key={selected.id} peer={selected.id}
      nickname={selected.name} photo={selectedIntro?.photo} scope="friend_group" context={room} source="group_member" onCancel={() => setCompose(false)} />}
    {peer && selected?.id === peer && selected.connected && personalActions &&
      <ActivityForm key={peer} room={room} peer={peer} now={clock} groupSize={groupSize} close={() => setPeer(undefined)} />}
    {!initialMember && <NavRow href={{ pathname: '/my-group', params: { section: 'programs', room } }}
      title="함께 신청한 활동" icon="calendar" push />}
  </>;
}

type Member = FriendGroup['members'][number];
type MemberIntro = FriendGroup['intro'][number];
type MatchedFriend = NonNullable<ReturnType<typeof useMatchedFriends>['data']>[number];

function PrivacySection({ group, room, leaving, leaveError, onLeave }: {
  group: FriendGroup; room: string; leaving: boolean; leaveError: unknown;
  onLeave: (rematch: boolean) => void;
}) {
  const [leave, setLeave] = useState<'leave' | 'rematch'>();
  const groupWrite = useFriendGroupWrite();
  const prefs = group.prefs;
  return <Card>
    <Heading title="개인 요청과 그룹 공개 설정" />
    {prefs && (group.v113 ? <Choice label="그룹원의 개인 요청 받기" active={prefs.receive}
      onPress={() => {
        if (!groupWrite.isPending) groupWrite.mutate({ action: 'privacy', body: {
          shareBasics: prefs.shareBasics, sharePhoto: prefs.sharePhoto, receive: !prefs.receive,
        } });
      }} /> : <PrivacyChoices current={prefs} change={(changes) => groupWrite.mutate({ action: 'privacy', body: changes })} />)}
    {group.v113 && <IntroSafety group={group} room={room} allowLeave={false} />}
    {leave ? <>
      <T>그룹 소개와 채팅은 닫혀요. 이미 수락된 개인 관계와 내 결제·반환 기록은 보존돼요. 예정 약속과 보증금은 기존 약속의 참가·반환 조건에 따라 처리돼요.</T>
      <Button label={leave === 'rematch' ? '그룹을 나가고 매칭 조건 열기' : '친구 그룹 나가기 확인'}
        variant="danger" busy={leaving} onPress={() => onLeave(leave === 'rematch')} />
      <Button label="취소" variant="secondary" disabled={leaving} onPress={() => setLeave(undefined)} />
    </> : <>
      <Button label="그룹 다시 매칭받기" variant="secondary" onPress={() => setLeave('rematch')} />
      <Button label="친구 그룹 나가기" variant="ghost" onPress={() => setLeave('leave')} />
    </>}
    <ErrorText error={leaveError ?? groupWrite.error} />
  </Card>;
}

function MemberProfileCard({ group, room, initialMember, selected, selectedIntro, friend,
  personalActions, peer, setPeer, compose, setCompose }: {
  group: FriendGroup; room: string; initialMember?: string; selected?: Member;
  selectedIntro?: MemberIntro; friend?: MatchedFriend; personalActions?: boolean;
  peer?: string; setPeer: (peer: string) => void; compose: boolean; setCompose: (compose: boolean) => void;
}) {
  return <Card>
    <Heading title={initialMember && selected ? selected.name + ' 프로필' : '그룹원과 이어가기'} />
    {!initialMember && <Row style={{ flexWrap: 'wrap' }}>
      {group.members.map((person) => <Row key={person.id}>
        <Avatar path={group.intro.find((intro) => intro.id === person.id)?.photo} name={person.name} size={28} />
        <Button label={person.name} compact variant="ghost" onPress={() =>
          router.push({ pathname: '/my-group', params: { member: person.id, room } })} />
      </Row>)}
    </Row>}
    {selected && <MemberActions group={group} room={room} selected={selected}
      selectedIntro={selectedIntro} friend={friend} personalActions={personalActions}
      peer={peer} setPeer={setPeer} compose={compose} setCompose={setCompose} />}
    {initialMember && !selected ? <T>이 그룹원의 소개를 열 수 없어요.</T> : null}
  </Card>;
}

function MemberActions({ group, room, selected, selectedIntro, friend, personalActions,
  peer, setPeer, compose, setCompose }: {
  group: FriendGroup; room: string; selected: Member; selectedIntro?: MemberIntro;
  friend?: MatchedFriend; personalActions?: boolean; peer?: string;
  setPeer: (peer: string) => void; compose: boolean; setCompose: (compose: boolean) => void;
}) {
  const summary = [selectedIntro?.age ? selectedIntro.age + '세' : undefined, selectedIntro?.gender,
    selectedIntro?.region,
    selectedIntro?.occupation ? occupations[selectedIntro.occupation] : undefined].filter(Boolean).join(' · ');
  return <>
    <Row>
      <Avatar path={selectedIntro?.photo} name={selected.name} size={48} />
      <T>{summary}</T>
    </Row>
    {selected.connected ? <>
      {friend?.chatId ? <NavRow href={conversationHref('private', friend.chatId)} title="개인 대화 열기" icon="message-circle" /> : null}
      {personalActions && <>
        {peer !== selected.id && <Button label="2인 일정 제안 작성" variant="secondary" onPress={() => setPeer(selected.id)} />}
        <T type="small">서로 관심을 확인했어요. 2인 활동을 무료로 제안할 수 있어요.</T>
      </>}
    </> : personalActions && !compose && <Button label="호감 메시지 쓰기" variant="secondary" onPress={() => setCompose(true)} />}
    {!selected.relationshipAllowed && <T type="small">함께한 활동의 참석이 확인되면 개인 요청을 보낼 수 있어요.</T>}
    {personalActions && <NavRow href={{ pathname: '/activities', params: { peer: selected.id, scope: 'friend_group', scopeId: room, source: 'group_member' } }}
      title="공동 참여할 활동 찾기" icon="calendar" push />}
    <Button label="그룹원 신고" variant="ghost" onPress={() => router.push({
      pathname: '/report', params: { userId: selected.id, ...(group.socialing?.review ? { context: 'socialing' } : {}) },
    })} />
    <BlockMember key={selected.id} id={selected.id} />
  </>;
}
