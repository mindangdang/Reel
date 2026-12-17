import { router } from 'expo-router';
import { useEffect, useMemo, type ReactNode } from 'react';
import { View } from 'react-native';
import { Badge, Button, Empty, ErrorText, Heading, Icon, NavRow, Row, Screen, T, useColors } from '@/components/ui';
import { CommunityActivity, DiscoveryPreview } from '@/features/people-discovery/DiscoveryPreview';
import { peopleHref } from '@/features/people-discovery/api';
import { GroupObligations } from '@/features/experiences/LegacyObligations';
import { ChatGroupSettings, type useChatGroupSettings } from '@/features/groups/ChatGroupSettings';
import { SocialingMissions } from '@/features/friend-groups/SocialingMissions';
import { GroupChatActions } from '@/features/friend-groups/GroupChatActions';
import { useGroupActivities } from '@/features/friend-groups/api';
import { ChatMemberIntroductions } from '@/features/friend-groups/GroupChatIntro';
import type { useCommand, useData } from '@/lib/api';
import { dateLabel, groupLabels } from '@/lib/format';
import type { Message } from '@/lib/types';
import { readReactions, setMomentReaction } from './moment-api';
import { createMomentReactionState } from './moment-reaction-state';

export function useReactionStores(uid: string | null, id: string, privacyEpoch: number) {
  const reactionStores = useMemo(() => {
    const entries = new Map<string, ReturnType<typeof createMomentReactionState>>();
    let listeners = 0;
    function remove(key: string) {
      entries.get(key)?.dispose();
      entries.delete(key);
    }
    return {
      forMoment(message: Message) {
        if (!uid || !message.moment) return undefined;
        const access = { uid, room: id, id: message.moment.id };
        let entry = entries.get(message.id);
        if (!entry) {
          entry = createMomentReactionState(uid,
            async () => (await readReactions(access)).reactions,
            async (emoji) => (await setMomentReaction(access, emoji)).reactions);
          entries.set(message.id, entry);
        }
        return entry;
      },
      remove,
      retain() {
        listeners++;
        return () => {
          listeners--;
          queueMicrotask(() => {
            if (!listeners) for (const key of entries.keys()) remove(key);
          });
        };
      },
      privacyEpoch,
    };
  }, [uid, id, privacyEpoch]);
  useEffect(() => reactionStores.retain(), [reactionStores]);
  return reactionStores;
}

export function ChatListHeader({ summary, item, id, now, showStarters, onStarter, onAnswer, end,
  combinedCount, fetchingOlder, canLoadEarlier, earlier, olderError }: {
  summary: ReactNode; item: GroupItem; id: string; now: number; showStarters: boolean;
  onStarter: (value: string) => void; onAnswer: (prompt: string) => void; end: boolean;
  combinedCount: number; fetchingOlder: boolean; canLoadEarlier: boolean;
  earlier: () => Promise<void>; olderError: unknown;
}) {
  const colors = useColors();
  return <View style={{ gap: 8, paddingBottom: 14 }}>
        {summary}
        {!item.friendGroup && <Row><Icon name="message-circle" /><T type="h3" accessibilityRole="header">단체 채팅</T></Row>}
        {item.friendGroup && <AppointmentLink room={id} now={now} />}
        {item.friendGroup && item.canChat && <GroupChatActions room={id}
          showStarters={showStarters} draft={onStarter} answer={onAnswer} />}
        {!item.canChat && <T color={colors.textSecondary}>
          지금은 채팅 기록을 읽을 수 있어요. 메시지를 보내려면 활동 중인 구성원 {item.friendGroup ? 2 : 3}명이 필요해요.
        </T>}
        {!end && combinedCount >= 60 && <Button label="이전 메시지" variant="ghost" busy={fetchingOlder} disabled={!canLoadEarlier} onPress={() => void earlier()} />}
        <ErrorText error={olderError} />
      </View>;
}

type GroupItem = NonNullable<ReturnType<typeof useData<'group'>>['data']>;
type NextMeeting = NonNullable<ReturnType<typeof useData<'meetings'>>['data']>[number];

export function GroupSummary({ item, id, remaining, next, settings, toggleSettings, updateError }: {
  item: GroupItem; id: string; remaining: number | null; next?: NextMeeting;
  settings: boolean; toggleSettings: () => void; updateError: unknown;
}) {
  const colors = useColors();
  return <View style={{ gap: 11, paddingBottom: 8 }}>
    <Heading title={item.name} subtitle={item.description} />
    {Boolean(item.intentTitle) && <Badge icon="calendar">{item.intentTitle}</Badge>}
    <Row style={{ flexWrap: 'wrap', gap: 5 }}>
      <Badge icon="users">{groupLabels[item.status]} · {item.memberCount}명</Badge>
      {remaining !== null && !['VERIFIED', 'EXPIRED', 'DISBANDED'].includes(item.status) &&
        <Badge tone="attention" icon="clock">첫 만남까지 {remaining}일</Badge>}
    </Row>
    <T type="small" color={colors.textSecondary}>구성원 · {item.members.map((member) => member.nickname).join(', ')}</T>
    <NavRow href={peopleHref('community', id)} title="이 모임에서 사람 찾기" icon="users" />
    <CommunityActivity id={id} />
    <DiscoveryPreview id={id} scope="community" />
    <GroupObligations groupId={id} />
    <NavRow href={{ pathname: '/availability', params: { groupId: id } }} title="공유 중인 가능 시간 확인" icon="clock" />
    {next && <NavRow href={{ pathname: '/meeting/[id]', params: { id: next.id } }} title={next.title} subtitle={dateLabel(next.startsAt)} icon="calendar" />}
    <Row style={{ flexWrap: 'wrap' }}>
      {item.canChat && <Button label="약속 제안하기" variant="secondary" compact icon="calendar" onPress={() => router.push({ pathname: '/propose', params: { groupId: id } })} />}
      <Button variant="ghost" label={settings ? '채팅 보기' : '그룹 설정'} icon={settings ? 'message-circle' : 'settings'}
        compact onPress={toggleSettings} />
    </Row>
    <ErrorText error={updateError} />
  </View>;
}

export function GroupSettingsScreen({ item, id, uid, friendHeader, summary, settings, controls, update, refreshPrivacy }: {
  item: GroupItem; id: string; uid: string | null; friendHeader: ReactNode;
  summary: ReactNode; settings: boolean;
  controls: ReturnType<typeof useChatGroupSettings>; update: ReturnType<typeof useCommand>;
  refreshPrivacy: () => void;
}) {
  const colors = useColors();
  return <Screen back header={!item.friendGroup}>
    {friendHeader}
    {item.friendGroup && <View style={{ height: 64 }} />}
    {summary}
    {settings ? <>
      {item.friendGroup && <>
        <ChatMemberIntroductions room={id} />
        {item.canChat && <SocialingMissions key={id} room={id} />}
        <NavRow href={{ pathname: '/my-group', params: { section: 'privacy', room: id } }}
          title="개인 요청과 그룹 공개 설정" icon="shield" push />
        <NavRow href={{ pathname: '/socialing-group/[id]', params: { id } }} title="지난 일상 공유" icon="image" push />
      </>}
      <ChatGroupSettings item={item} uid={uid} controls={controls} update={update} onBlock={refreshPrivacy} />
    </>
      : <Empty title={item.status === 'FORMING' ? '친구의 응답을 기다리고 있어요' : '모집이 종료됐어요'} icon="users">
      <T color={colors.textSecondary}>참여 {item.memberCount}명 · 응답 대기 {item.pendingCount}명 · 거절 {item.declinedCount}명</T>
      {item.status === 'FORMING' && <T color={colors.textSecondary}>3명이 모이면 단체 채팅이 열려요.</T>}
    </Empty>}
  </Screen>;
}

function AppointmentLink({ room, now }: { room: string; now: number }) {
  const read = useGroupActivities(room);
  const current = read.data?.filter((item) => item.commitmentStarted && !item.private && item.state !== 'CANCELLED'
    && item.chosen != null && Date.parse(item.options[item.chosen - 1]) + item.minutes * 60_000 >= now);
  const next = current?.length === 1 ? current[0] : undefined;
  return next ? <NavRow href={{ pathname: '/group-activity/[id]', params: { id: next.id } }}
    title={next.title} subtitle="약속 상세" icon="calendar" push />
    : <NavRow href={{ pathname: '/group-appointment/[id]', params: { id: room } }}
      title="약속·활동 조율" icon="calendar" push />;
}
