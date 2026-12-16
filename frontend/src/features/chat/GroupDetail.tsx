import { CommunityActivity, DiscoveryPreview } from '@/features/people-discovery/DiscoveryPreview';
import { peopleHref } from '@/features/people-discovery/api';
import { randomUUID } from 'expo-crypto';
import { router, useLocalSearchParams } from 'expo-router';
import { type ComponentProps, type ComponentRef, useCallback, useEffect, useMemo, useRef, useState, useSyncExternalStore } from 'react';
import { FlatList, TextInput, View } from 'react-native';
import { useSafeAreaInsets } from 'react-native-safe-area-context';
import { Badge, Busy, Button, useColors, Empty, ErrorText, Heading, Icon, NavRow, Row, Screen, T } from '@/components/ui';
import { useExperienceFlags } from '@/features/activities/api';
import { ChatGroupSettings, useChatGroupSettings } from '@/features/groups/ChatGroupSettings';
import { SocialingMissions } from '@/features/friend-groups/SocialingMissions';
import { GroupChatActions } from '@/features/friend-groups/GroupChatActions';
import { useGroupActivities } from '@/features/friend-groups/api';
import { ChatMemberIntroductions, RequiredChatIntro } from '@/features/friend-groups/GroupChatIntro';
import { layout } from '@/design/tokens';
import { useApp, useCommand, useData } from '@/lib/api';
import type { ChatReward } from '@/lib/app-contract';
import { dateLabel, daysLeft, groupLabels } from '@/lib/format';
import type { Message } from '@/lib/types';
import { useGroupChat } from './useGroupChat';
import { ChatComposer, createChatDraft } from './ChatComposer';
import { ChatMessageItem } from './ChatMessageItem';
import { FriendChatHeader } from './FriendChatHeader';
import { LegacyPhotoComposer } from './LegacyPhotoComposer';
import { MomentComposer } from './MomentComposer';
import { readReactions, setMomentReaction, useMomentConfig } from './moment-api';
import { createMomentReactionState } from './moment-reaction-state';
import { useMomentDraft } from './useMomentDraft';

const rewardLabel: Record<ChatReward['reason'], string> = {
  first: '첫 대화를 시작했어요',
  restart: '다시 대화를 시작했어요',
  reply: '답장으로 이야기를 이어갔어요',
  exchange: '서로 이야기를 주고받았어요',
};
const viewabilityConfig = { viewAreaCoveragePercentThreshold: 0 };
export default function GroupDetail() {
  const { id, section } = useLocalSearchParams<{ id: string; section?: string }>();
  const uid = useApp((state) => state.uid);
  return <GroupContent key={`${uid}:${id}:${section ?? ''}`} id={id} uid={uid} initialSettings={section === 'settings'} />;
}

function GroupContent({ id, uid, initialSettings }: { id: string; uid: string | null; initialSettings: boolean }) {
  const colors = useColors();
  const insets = useSafeAreaInsets();
  const self = useData('self');
  const flags = useExperienceFlags();
  const group = useData('group', { id }, Boolean(id), 15000);
  const meetings = useData('meetings', {}, Boolean(group.data?.id), 15000);
  const update = useCommand();
  const [draft] = useState(createChatDraft);
  const hasDraft = useSyncExternalStore(draft.subscribe, draft.hasText, draft.hasText);
  const [loadedAt] = useState(Date.now);
  const input = useRef<ComponentRef<typeof TextInput>>(null);
  const attempt = useRef<{ token: string; text: string; replyId?: string; promptId?: string }>(undefined);
  const [promptId, setPromptId] = useState<string>();
  const [feedback, setFeedback] = useState<string>();
  const [composerHeight, setComposerHeight] = useState(48);
  const [settings, setSettings] = useState(initialSettings);
  const list = useRef<FlatList<Message>>(null);
  const activated = Boolean(group.data?.activatedAt);
  const controls = useChatGroupSettings(id, settings, group.data);
  const { chat, combined, end, earlier, fetchingOlder, olderError, refreshPrivacy, reply, setReply, canLoadEarlier, privacyEpoch, momentUpdates } =
    useGroupChat(id, uid, Boolean(group.data?.id) && !group.data?.introRequired, activated && !group.data?.introRequired);
  const momentConfig = useMomentConfig(uid, id, Boolean(group.data?.friendGroup && activated && !group.data.introRequired));
  const composingMoment = Boolean(group.data?.canChat && momentConfig.data?.enabled);
  const legacyPhoto = Boolean(group.data?.canChat && momentConfig.data?.legacyPhoto);
  const [legacyComposer, setLegacyComposer] = useState(false);
  const [momentComposer, setMomentComposer] = useState(false);
  const publishedMessage = useRef<string | undefined>(undefined);
  const [visibleMoments, setVisibleMoments] = useState<Set<string>>(() => new Set());
  const onViewableItemsChanged = useCallback<NonNullable<ComponentProps<typeof FlatList<Message>>['onViewableItemsChanged']>>(({ viewableItems }) => {
    const next = new Set(viewableItems.filter(({ item }) => item.kind === 'MOMENT').map(({ key }) => key));
    setVisibleMoments((current) => current.size === next.size && [...next].every((key) => current.has(key)) ? current : next);
  }, []);
  const upload = useMomentDraft(uid, id, composingMoment, (messageId) => {
    setMomentComposer(false);
    setFeedback('그룹에 사진을 공유했어요.');
    publishedMessage.current = messageId;
    list.current?.scrollToEnd({ animated: false });
  });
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

  if (group.isPending) return <Screen back><Busy /></Screen>;
  if (group.error) return <Screen back><ErrorText error={group.error} retry={() => void group.refetch()} /></Screen>;
  if (!group.data) return <Screen back><Empty title="열 수 없는 그룹이에요" /></Screen>;
  const item = group.data;
  if (item.introRequired) return <RequiredChatIntro room={id} />;
  const remaining = daysLeft(item.deadline, self.data?.now);
  const next = meetings.data?.find((m) => m.groupId === id && ['VOTING', 'FUNDING', 'CONFIRMED'].includes(m.status));
  const friendHeader = item.friendGroup && <FriendChatHeader item={item} self={self.data} settings={settings} toggle={() => setSettings(!settings)} />;
  const summary = item.friendGroup ? null : <View style={{ gap: 11, paddingBottom: 8 }}>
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
    {next && <NavRow href={{ pathname: '/meeting/[id]', params: { id: next.id } }} title={next.title} subtitle={dateLabel(next.startsAt)} icon="calendar" />}
    <Row style={{ flexWrap: 'wrap' }}>
      {activated && flags.data?.activities && <Button label="그룹 소개와 기록" variant="ghost" compact icon="map"
        onPress={() => router.push({ pathname: '/group-experience', params: { groupId: id } })} />}
      {item.canChat && <Button label="약속 제안하기" variant="secondary" compact icon="calendar" onPress={() => router.push({ pathname: '/propose', params: { groupId: id } })} />}
      {item.status === 'VERIFIED' && <Button label="이 그룹에서 번개약속 제안" variant="ghost" compact
        icon="zap" onPress={() => router.push({ pathname: '/lightning-new', params: { groupId: id } })} /> }
      <Button variant="ghost" label={settings ? '채팅 보기' : '그룹 설정'} icon={settings ? 'message-circle' : 'settings'}
        compact onPress={() => setSettings(!settings)} />
    </Row>
    <ErrorText error={update.error} />
  </View>;

  if (settings || !activated) return <Screen back header={!item.friendGroup}>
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

  const composer = item.canChat && <ChatComposer draft={draft} input={input} reply={reply} promptSelected={Boolean(promptId)}
    clearPrompt={() => setPromptId(undefined)} clearReply={() => setReply(undefined)} busy={update.isPending}
    friendGroup={item.friendGroup} feedback={feedback} onResize={setComposerHeight}
    onMoment={composingMoment && upload.ready ? () => setMomentComposer(true) : legacyPhoto ? () => setLegacyComposer(true) : undefined}
    pendingMoment={composingMoment && Boolean(upload.draft)}
    onSend={(text) => {
      if (update.isPending) return;
      const replyId = reply?.id;
      if (item.friendGroup && (attempt.current?.text !== text || attempt.current.replyId !== replyId
        || attempt.current.promptId !== promptId)) {
        attempt.current = { token: randomUUID(), text, replyId, promptId };
      }
      setFeedback(undefined);
      update.mutate({ action: 'send_message', body: { groupId: id, text, replyId, clientId: attempt.current?.token, promptId } }, {
        onSuccess: (result) => {
          attempt.current = undefined;
          if (draft.read() === text) draft.write('');
          setReply((current) => current?.id === replyId ? undefined : current);
          setPromptId((current) => current === promptId ? undefined : current);
          if ('rewards' in result && result.rewards?.length) {
            setFeedback(result.rewards.map(({ reason, delta }) => rewardLabel[reason] + ' +' + delta + 'P').join(' · '));
          }
          list.current?.scrollToEnd({ animated: false });
        },
      });
    }} />;
  return <Screen back header={!item.friendGroup} scroll={false} dock={composer}>
    {legacyComposer && uid ? <LegacyPhotoComposer uid={uid} room={id} available={legacyPhoto} close={() => setLegacyComposer(false)}
      published={() => { setLegacyComposer(false); setFeedback('사진을 공유했어요. 지난 일상 공유에서 볼 수 있어요.'); }} /> : null}
    {composingMoment && momentComposer && <MomentComposer upload={upload}
      close={() => setMomentComposer(false)} />}
    <FlatList ref={list}
      onViewableItemsChanged={onViewableItemsChanged} viewabilityConfig={viewabilityConfig}
      onContentSizeChange={() => {
        if (publishedMessage.current && combined.some((message) => message.id === publishedMessage.current)) {
          publishedMessage.current = undefined;
          list.current?.scrollToEnd({ animated: false });
        }
      }} data={combined} keyExtractor={(message) => message.id} keyboardShouldPersistTaps="handled" initialNumToRender={10}
      contentContainerStyle={{
        width: '100%', maxWidth: layout.maxWidth, alignSelf: 'center', paddingHorizontal: layout.gutter,
        paddingTop: item.friendGroup ? insets.top + 84 : 12, paddingBottom: Math.max(insets.bottom, 12) + (composer ? composerHeight + 28 : 22),
      }}
      ListHeaderComponent={<View style={{ gap: 8, paddingBottom: 14 }}>
        {summary}
        {!item.friendGroup && <Row><Icon name="message-circle" /><T type="h3" accessibilityRole="header">단체 채팅</T></Row>}
        {item.friendGroup && <AppointmentLink room={id} now={self.data ? Date.parse(self.data.now) : loadedAt} />}
        {item.friendGroup && item.canChat && <GroupChatActions room={id}
          showStarters={chat.isSuccess && !combined.some((message) => message.kind !== 'SYSTEM') && !hasDraft}
          draft={(value) => { if (!draft.hasText()) draft.write(value); input.current?.focus(); }}
          answer={(prompt) => { setReply(undefined); setPromptId(prompt); input.current?.focus(); }} />}
        {!item.canChat && <T color={colors.textSecondary}>
          지금은 채팅 기록을 읽을 수 있어요. 메시지를 보내려면 활동 중인 구성원 {item.friendGroup ? 2 : 3}명이 필요해요.
        </T>}
        {!end && combined.length >= 60 && <Button label="이전 메시지" variant="ghost" busy={fetchingOlder} disabled={!canLoadEarlier} onPress={() => void earlier()} />}
        <ErrorText error={olderError} />
      </View>}
      ListEmptyComponent={chat.isPending ? <Busy /> : chat.error ? <ErrorText error={chat.error} retry={() => void chat.refetch()} /> :
        <Empty title="아직 메시지가 없어요" icon="message-circle" />}
      renderItem={({ item: message }) => {
        const reactions = reactionStores.forMoment(message);
        return <ChatMessageItem key={message.id + ':' + reactionStores.privacyEpoch} message={message} uid={uid} groupId={id}
        momentControls={reactions ? { reactions, visible: visibleMoments.has(message.id), revision: momentUpdates[message.id] ?? 0,
          onRemove: refreshPrivacy } : undefined}
        canChat={item.canChat} showActivities={flags.data?.activities} canPropose={!item.friendGroup && item.canChat}
        onReply={(target) => { setPromptId(undefined); setReply(target); input.current?.focus(); }}
        onProfile={item.friendGroup && item.canChat && item.members.some((member) => member.id === message.author)
          ? (member) => router.push({ pathname: '/my-group', params: { member, room: id } }) : undefined}
        onReport={(messageId) => router.push({ pathname: '/report', params: { messageId } })} />; }} />
    {friendHeader}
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
