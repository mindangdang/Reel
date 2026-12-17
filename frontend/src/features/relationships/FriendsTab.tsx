import { useState } from 'react';
import { Avatar } from '@/components/photos';
import { Card, Empty, ErrorText, Field, Heading, NavRow, Row, Screen, Skeleton, T } from '@/components/ui';
import { conversationHref, matchedActivityHref, useMatchedFriends } from '@/features/activity-connections/api';

function normalizeName(value: string) {
  return value.trim().normalize('NFKC').toLocaleLowerCase('ko');
}

export default function FriendsTab() {
  const friends = useMatchedFriends();
  const [query, setQuery] = useState('');
  const name = normalizeName(query);
  const matches = friends.isError ? undefined : friends.data?.filter((friend) => normalizeName(friend.nickname).includes(name));

  return <Screen back pageWidth={700}>
    <Heading title="실제 만난 친구" subtitle="함께한 경험으로 연결된 관계를 확인해요." />
    <Field label="친구 검색" value={query} onChangeText={setQuery} maxLength={80} />
    {friends.isPending && <Skeleton />}
    <ErrorText error={friends.error} retry={() => void friends.refetch()} />
    {matches?.length === 0 && <Empty title={name ? '검색어와 맞는 친구가 없어요' : '아직 1대1 매칭된 친구가 없어요'} icon="users">
      {!name && <NavRow href={{ pathname: '/social', params: { section: 'requests', request: 'interest' } }}
        title="호감 메시지 확인" icon="message-circle" />}
    </Empty>}
    {matches?.map((friend) => <Card key={friend.id}>
      <Row>
        <Avatar path={friend.photo} name={friend.nickname} size={48} />
        <T type="h3" accessibilityRole="header">{friend.nickname}</T>
      </Row>
      {friend.chatId ? <NavRow href={conversationHref('private', friend.chatId)} title="대화하기" icon="message-circle" />
        : <T type="small">개인 대화 종료</T>}
      {friend.jointAllowed && <NavRow href={matchedActivityHref(friend.id, friend.introductionId, 'friend_list')} title="공동 참여할 활동 찾기" icon="calendar" />}
    </Card>)}
  </Screen>;
}
