import { router, useLocalSearchParams } from 'expo-router';
import { type ComponentProps, type ComponentRef, useCallback, useRef, useState, useSyncExternalStore } from 'react';
import { FlatList, Pressable, TextInput } from 'react-native';
import { useSafeAreaInsets } from 'react-native-safe-area-context';
import { Busy, Empty, ErrorText, Screen, T } from '@/components/ui';
import { PendingBubble } from '@/components/pending-message';
import { useExperienceFlags } from '@/features/activities/api';
import { useChatGroupSettings } from '@/features/groups/ChatGroupSettings';
import { RequiredChatIntro } from '@/features/friend-groups/GroupChatIntro';
import { layout } from '@/design/tokens';
import { command, invalidateAccountQueries, useApp, useCommand, useData } from '@/lib/api';
import { visiblePending, type PendingMessage } from '@/lib/messaging/pending';
import { usePendingMessages } from '@/lib/messaging/use-outbox';
import type { ChatReward } from '@/lib/app-contract';
import { daysLeft } from '@/lib/format';
import type { Message } from '@/lib/types';
import { useGroupChat } from './useGroupChat';
import { ChatComposer, createChatDraft } from './ChatComposer';
import { ChatMessageItem } from './ChatMessageItem';
import { FriendChatHeader } from './FriendChatHeader';
import { LegacyPhotoComposer } from './LegacyPhotoComposer';
import { MomentComposer } from './MomentComposer';
import { useMomentConfig } from './moment-api';
import { useMomentDraft } from './useMomentDraft';
import { ChatListHeader, GroupSettingsScreen, GroupSummary, useReactionStores } from './GroupDetailSections';

const rewardLabel: Record<ChatReward['reason'], string> = {
  first: '첫 대화를 시작했어요',
  restart: '다시 대화를 시작했어요',
  reply: '답장으로 이야기를 이어갔어요',
  exchange: '서로 이야기를 주고받았어요',
  v15_chat: '서로 이야기를 주고받았어요',
};
const viewabilityConfig = { viewAreaCoveragePercentThreshold: 0 };
export default function GroupDetail() {
  const { id, section } = useLocalSearchParams<{ id: string; section?: string }>();
  const uid = useApp((state) => state.uid);
  return <GroupContent key={`${uid}:${id}:${section ?? ''}`} id={id} uid={uid} initialSettings={section === 'settings'} />;
}

function GroupContent({ id, uid, initialSettings }: { id: string; uid: string | null; initialSettings: boolean }) {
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
  const [promptId, setPromptId] = useState<string>();
  const [feedback, setFeedback] = useState<string>();
  const [composerHeight, setComposerHeight] = useState(48);
  const [settings, setSettings] = useState(initialSettings);
  const list = useRef<FlatList<Message | PendingMessage>>(null);
  const chatFlags = groupChatFlags(group.data);
  const activated = chatFlags.activated;
  const controls = useChatGroupSettings(id, settings, group.data);
  const { chat, combined, end, earlier, fetchingOlder, olderError, refreshPrivacy, reply, setReply, canLoadEarlier, privacyEpoch, momentUpdates } =
    useGroupChat(id, uid, chatFlags.chatEnabled, chatFlags.momentsEnabled);
  const momentConfig = useMomentConfig(uid, id, chatFlags.momentConfigEnabled);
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
  const reactionStores = useReactionStores(uid, id, privacyEpoch);
  const pendingMessages = usePendingMessages(uid, 'group', id, async (op) => {
    const result = await command({ action: 'send_message', body: {
      groupId: id, text: op.text, replyId: op.replyId, clientId: op.clientId, promptId: op.promptId } });
    if ('rewards' in result && result.rewards?.length) {
      setFeedback(result.rewards.map(({ reason, delta }) => rewardLabel[reason] + ' +' + delta + 'P').join(' · '));
    }
    if (!('id' in result) || !result.id) throw new Error('메시지 전송 결과를 확인하지 못했어요.');
    return { id: result.id,
      clientId: 'clientId' in result ? result.clientId : op.clientId,
      createdAt: 'createdAt' in result ? result.createdAt : undefined,
      duplicate: 'duplicate' in result ? result.duplicate : undefined };
  }, () => { void invalidateAccountQueries(uid, ['chat', 'groups', 'group', 'friend_points', 'friend_group', 'friend_group_conversation']); });
  const rows: (Message | PendingMessage)[] = [...combined, ...visiblePending(combined, pendingMessages.pending)];
  const nearBottom = useRef(true);
  const [showLatest, setShowLatest] = useState(false);
  const initialScrollDone = useRef(false);
  const lastRowCount = useRef(0);

  if (group.isPending) return <Screen back><Busy /></Screen>;
  if (group.error) return <Screen back><ErrorText error={group.error} retry={() => void group.refetch()} /></Screen>;
  if (!group.data) return <Screen back><Empty title="열 수 없는 그룹이에요" /></Screen>;
  const item = group.data;
  if (item.introRequired) return <RequiredChatIntro room={id} />;
  const remaining = daysLeft(item.deadline, self.data?.now);
  const next = meetings.data?.find((m) => m.groupId === id && ['VOTING', 'FUNDING', 'CONFIRMED'].includes(m.status));
  const friendHeader = item.friendGroup && <FriendChatHeader item={item} self={self.data} settings={settings} toggle={() => setSettings(!settings)} />;
  const summary = item.friendGroup ? null : <GroupSummary item={item} id={id} remaining={remaining}
    next={next} settings={settings} toggleSettings={() => setSettings(!settings)} updateError={update.error} />;

  if (settings || !activated) return <GroupSettingsScreen item={item} id={id} uid={uid}
    friendHeader={friendHeader} summary={summary} settings={settings} controls={controls}
    update={update} refreshPrivacy={refreshPrivacy} />;

  const composer = item.canChat ? <GroupComposer item={item} id={id} draft={draft} input={input}
    reply={reply} setReply={setReply} promptId={promptId} setPromptId={setPromptId}
    feedback={feedback} setFeedback={setFeedback} pendingMessages={pendingMessages} list={list}
    composingMoment={composingMoment} legacyPhoto={legacyPhoto} upload={upload}
    openMoment={() => setMomentComposer(true)} openLegacy={() => setLegacyComposer(true)}
    onResize={setComposerHeight} /> : undefined;
  return <Screen back header={!item.friendGroup} scroll={false} dock={composer}>
    {legacyComposer && uid ? <LegacyPhotoComposer uid={uid} room={id} available={legacyPhoto} close={() => setLegacyComposer(false)}
      published={() => { setLegacyComposer(false); setFeedback('사진을 공유했어요. 지난 일상 공유에서 볼 수 있어요.'); }} /> : null}
    {composingMoment && momentComposer && <MomentComposer upload={upload}
      close={() => setMomentComposer(false)} />}
    <FlatList ref={list}
      onViewableItemsChanged={onViewableItemsChanged} viewabilityConfig={viewabilityConfig}
      onScroll={(event) => {
        const { contentOffset, contentSize, layoutMeasurement } = event.nativeEvent;
        nearBottom.current = contentSize.height - contentOffset.y - layoutMeasurement.height < 160;
        if (nearBottom.current) setShowLatest(false);
      }} scrollEventThrottle={64}
      maintainVisibleContentPosition={{ minIndexForVisible: 0 }}
      onContentSizeChange={() => {
        if (!initialScrollDone.current && rows.length > 0) {
          initialScrollDone.current = true;
          lastRowCount.current = rows.length;
          list.current?.scrollToEnd({ animated: false });
          return;
        }
        if (publishedMessage.current && combined.some((message) => message.id === publishedMessage.current)) {
          publishedMessage.current = undefined;
          list.current?.scrollToEnd({ animated: false });
        } else if (rows.length > lastRowCount.current) {
          if (nearBottom.current) list.current?.scrollToEnd({ animated: true });
          else setShowLatest(true);
        }
        lastRowCount.current = rows.length;
      }} data={rows} keyExtractor={(row) => 'clientId' in row && 'state' in row ? 'pending:' + row.clientId : row.id}
      keyboardShouldPersistTaps="handled" initialNumToRender={10}
      contentContainerStyle={{
        width: '100%', maxWidth: layout.maxWidth, alignSelf: 'center', paddingHorizontal: layout.gutter,
        paddingTop: item.friendGroup ? insets.top + 84 : 12, paddingBottom: Math.max(insets.bottom, 12) + (composer ? composerHeight + 28 : 22),
      }}
      ListHeaderComponent={<ChatListHeader summary={summary} item={item} id={id}
        now={self.data ? Date.parse(self.data.now) : loadedAt}
        showStarters={chat.isSuccess && rows.length === 0 && !hasDraft}
        onStarter={(value) => { if (!draft.hasText()) draft.write(value); input.current?.focus(); }}
        onAnswer={(prompt) => { setReply(undefined); setPromptId(prompt); input.current?.focus(); }}
        end={end} combinedCount={rows.length} fetchingOlder={fetchingOlder}
        canLoadEarlier={canLoadEarlier} earlier={earlier} olderError={olderError} />}
      ListEmptyComponent={chat.isPending ? <Busy /> : chat.error ? <ErrorText error={chat.error} retry={() => void chat.refetch()} /> :
        <Empty title="아직 메시지가 없어요" icon="message-circle" />}
      renderItem={({ item: row }) => {
        if ('state' in row) return <PendingBubble op={row}
          onRetry={(op) => void pendingMessages.retry(op)}
          onDiscard={(op) => void pendingMessages.discard(op)} />;
        const message = row;
        const reactions = reactionStores.forMoment(message);
        return <ChatMessageItem key={message.id + ':' + reactionStores.privacyEpoch} message={message} uid={uid} groupId={id}
        momentControls={reactions ? { reactions, visible: visibleMoments.has(message.id), revision: momentUpdates[message.id] ?? 0,
          onRemove: refreshPrivacy } : undefined}
        canChat={item.canChat} showActivities={flags.data?.activities} canPropose={!item.friendGroup && item.canChat}
        onReply={(target) => { setPromptId(undefined); setReply(target); input.current?.focus(); }}
        onProfile={profileHandler(item, message, id)}
        onReport={(messageId) => router.push({ pathname: '/report', params: { messageId } })} />; }} />
    {showLatest && <Pressable accessibilityRole="button" accessibilityLabel="최신 메시지로 이동"
      onPress={() => { setShowLatest(false); list.current?.scrollToEnd({ animated: true }); }}
      style={{ position: 'absolute', alignSelf: 'center', bottom: (composer ? composerHeight + 44 : 40),
        backgroundColor: '#1a1a18', borderRadius: 999, paddingHorizontal: 14, paddingVertical: 9 }}>
      <T color="#ffffff" type="small" style={{ fontWeight: '700' }}>최신 메시지로 ↓</T>
    </Pressable>}
    {friendHeader}
  </Screen>;
}

type GroupItem = NonNullable<ReturnType<typeof useData<'group'>>['data']>;

function GroupComposer({ item, draft, input, reply, setReply, promptId, setPromptId, feedback,
  setFeedback, pendingMessages, list, composingMoment, legacyPhoto, upload, openMoment, openLegacy,
  onResize }: {
  item: GroupItem; id: string; draft: ReturnType<typeof createChatDraft>;
  input: React.RefObject<ComponentRef<typeof TextInput> | null>;
  reply: ReturnType<typeof useGroupChat>['reply'];
  setReply: ReturnType<typeof useGroupChat>['setReply'];
  promptId?: string; setPromptId: React.Dispatch<React.SetStateAction<string | undefined>>;
  feedback?: string; setFeedback: (feedback: string | undefined) => void;
  pendingMessages: ReturnType<typeof usePendingMessages>;
  list: React.RefObject<FlatList<Message | PendingMessage> | null>;
  composingMoment: boolean; legacyPhoto: boolean; upload: ReturnType<typeof useMomentDraft>;
  openMoment: () => void; openLegacy: () => void; onResize: (height: number) => void;
}) {
  return <ChatComposer draft={draft} input={input} reply={reply} promptSelected={Boolean(promptId)}
    clearPrompt={() => setPromptId(undefined)} clearReply={() => setReply(undefined)} busy={false}
    friendGroup={item.friendGroup} feedback={feedback} onResize={onResize}
    onMoment={composingMoment && upload.ready ? openMoment : legacyPhoto ? openLegacy : undefined}
    pendingMoment={composingMoment && Boolean(upload.draft)}
    onSend={(text) => {
      const replyId = reply?.id;
      const prompt = promptId;
      setFeedback(undefined);
      // Clear only the submitted text; anything typed meanwhile survives.
      if (draft.read() === text) draft.write('');
      setReply((current) => current?.id === replyId ? undefined : current);
      setPromptId((current) => current === prompt ? undefined : current);
      list.current?.scrollToEnd({ animated: true });
      void pendingMessages.submit(text, { replyId, promptId: prompt }).catch((error: unknown) => {
        setFeedback(error instanceof Error ? error.message : '메시지를 보내지 못했어요.');
        if (!draft.hasText()) draft.write(text);
      });
    }} />;
}


function groupChatFlags(group: GroupItem | null | undefined) {
  const activated = Boolean(group?.activatedAt);
  return {
    activated,
    chatEnabled: Boolean(group?.id) && !group?.introRequired,
    momentsEnabled: activated && !group?.introRequired,
    momentConfigEnabled: Boolean(group?.friendGroup && activated && !group.introRequired),
  };
}

function profileHandler(item: GroupItem, message: Message, room: string) {
  if (!item.friendGroup || !item.canChat) return undefined;
  if (!item.members.some((member) => member.id === message.author)) return undefined;
  return (member: string) => router.push({ pathname: '/my-group', params: { member, room } });
}
