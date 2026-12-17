import { useCallback, useMemo, useRef, useState, type ReactNode } from 'react';
import { FlatList, Pressable, TextInput, View } from 'react-native';
import { useSafeAreaInsets } from 'react-native-safe-area-context';
import { PendingBubble } from '@/components/pending-message';
import { Busy, Button, Empty, ErrorText, Heading, Icon, Row, Screen, Skeleton, T, useColors } from '@/components/ui';
import { layout } from '@/design/tokens';
import { queryClient, useApp } from '@/lib/api';
import { timeLabel } from '@/lib/format';
import { visiblePending, type PendingMessage } from '@/lib/messaging/pending';
import { usePendingMessages } from '@/lib/messaging/use-outbox';
import {
  loadPrivatePage, sendPrivatePost, useActivityConnectionWrite, useActivityConversation,
  type ConversationPost,
} from './api';
import { MatchCard, ReportForm } from './ConversationCards';
import { usePrivateSync } from './use-private-sync';

type Row_ = ConversationPost | PendingMessage;

/**
 * Dedicated private-chat presentation (V17.4 Phase 2–3): virtualized
 * bubbles, optimistic pending rows, cursor history, and synchronization
 * via the authorized private_revision signal with bounded fallback polling
 * only while realtime is unhealthy. Message content always comes through
 * the authorized RPC; the signal carries no content.
 */
export function PrivateChat({ id, pairForm }: {
  id: string;
  pairForm?: (room: string, peer: string, close: () => void) => ReactNode;
}) {
  const uid = useApp((state) => state.uid);
  const insets = useSafeAreaInsets();
  const read = useActivityConversation('private', id, true);
  const write = useActivityConnectionWrite();
  const [older, setOlder] = useState<ConversationPost[]>([]);
  const [cursor, setCursor] = useState<{ beforeAt: string; beforeId: string } | null | undefined>(undefined);
  const [loadingOlder, setLoadingOlder] = useState(false);
  const [olderError, setOlderError] = useState<unknown>();
  const [text, setText] = useState('');
  const [feedback, setFeedback] = useState<string>();
  const [pairOpen, setPairOpen] = useState(false);
  const [report, setReport] = useState<string>();
  const [reason, setReason] = useState('');
  const list = useRef<FlatList<Row_>>(null);
  const nearBottom = useRef(true);
  const [showLatest, setShowLatest] = useState(false);
  const initialScrollDone = useRef(false);
  const lastRowCount = useRef(0);

  const data = read.error ? undefined : read.data;
  const match = data?.context ?? undefined;
  const posts = useMemo(() => [...new Map([...older, ...(data?.posts ?? [])]
    .map((post) => [post.id, post])).values()], [older, data?.posts]);
  const effectiveCursor = cursor === undefined ? data?.nextCursor : cursor;

  const pendingMessages = usePendingMessages(uid, 'private', id,
    (op) => sendPrivatePost(id, op.text, op.clientId),
    () => { void read.refetch(); void queryClient.invalidateQueries({ queryKey: [uid, 'activity_connections'] }); });
  const rows: Row_[] = [...posts, ...visiblePending(posts, pendingMessages.pending)];

  usePrivateSync(uid, useCallback(() => read.refetch(), [read]));

  async function earlier() {
    if (!effectiveCursor || loadingOlder) return;
    setLoadingOlder(true);
    setOlderError(undefined);
    try {
      const page = await loadPrivatePage(id, effectiveCursor);
      setOlder((previous) => [...page.posts, ...previous]);
      setCursor(page.nextCursor ?? null);
    } catch (error) { setOlderError(error); }
    finally { setLoadingOlder(false); }
  }

  const composer = <PrivateComposer text={text} setText={setText} feedback={feedback}
    onSubmit={(submitted) => {
      setFeedback(undefined);
      list.current?.scrollToEnd({ animated: true });
      void pendingMessages.submit(submitted).catch((error: unknown) => {
        setFeedback(error instanceof Error ? error.message : '메시지를 보내지 못했어요.');
        setText((current) => current || submitted);
      });
    }} />;

  return <Screen back pageWidth={700} scroll={false} dock={composer}>
    <FlatList ref={list} data={rows}
      keyExtractor={(row) => 'state' in row ? 'pending:' + row.clientId : row.id}
      keyboardShouldPersistTaps="handled" initialNumToRender={12}
      maintainVisibleContentPosition={{ minIndexForVisible: 0 }}
      onScroll={(event) => {
        const { contentOffset, contentSize, layoutMeasurement } = event.nativeEvent;
        nearBottom.current = contentSize.height - contentOffset.y - layoutMeasurement.height < 160;
        if (nearBottom.current) setShowLatest(false);
      }} scrollEventThrottle={64}
      onContentSizeChange={() => {
        if (!initialScrollDone.current && rows.length > 0) {
          initialScrollDone.current = true;
          lastRowCount.current = rows.length;
          list.current?.scrollToEnd({ animated: false });
          return;
        }
        if (rows.length > lastRowCount.current) {
          if (nearBottom.current) list.current?.scrollToEnd({ animated: true });
          else setShowLatest(true);
        }
        lastRowCount.current = rows.length;
      }}
      contentContainerStyle={{
        width: '100%', maxWidth: layout.maxWidth, alignSelf: 'center',
        paddingHorizontal: layout.gutter, paddingBottom: Math.max(insets.bottom, 12) + 96,
      }}
      ListHeaderComponent={<PrivateHeader match={match} pairForm={pairForm} pairOpen={pairOpen}
        setPairOpen={setPairOpen} write={write} read={read} hasOlder={Boolean(effectiveCursor)}
        loadingOlder={loadingOlder} earlier={() => void earlier()} olderError={olderError} />}
      ListEmptyComponent={data && rows.length === 0
        ? <Empty title="아직 대화가 없어요" icon="message-circle" />
        : read.isPending ? <Busy /> : <View />}
      renderItem={({ item: row }) => 'state' in row
        ? <PendingBubble op={row} onRetry={(op) => void pendingMessages.retry(op)}
            onDiscard={(op) => void pendingMessages.discard(op)} />
        : <PrivateBubble post={row} report={report} setReport={setReport} reason={reason}
            setReason={setReason} write={write} contextId={id} />} />
    {showLatest && <Pressable accessibilityRole="button" accessibilityLabel="최신 메시지로 이동"
      onPress={() => { setShowLatest(false); list.current?.scrollToEnd({ animated: true }); }}
      style={{ position: 'absolute', alignSelf: 'center', bottom: 116, backgroundColor: '#1a1a18',
        borderRadius: 999, paddingHorizontal: 14, paddingVertical: 9 }}>
      <T color="#ffffff" type="small" style={{ fontWeight: '700' }}>최신 메시지로 ↓</T>
    </Pressable>}
  </Screen>;
}

function SendControl({ ready, onPress }: { ready: boolean; onPress: () => void }) {
  const colors = useColors();
  return <Pressable accessibilityRole="button" accessibilityLabel="보내기" disabled={!ready}
    accessibilityState={{ disabled: !ready }} onPress={onPress}
    style={{ width: 44, height: 44, borderRadius: 22, justifyContent: 'center', alignItems: 'center',
      backgroundColor: ready ? colors.actionPrimary : colors.surfaceSubtle }}>
    <Icon name="arrow-up" size={20} color={ready ? colors.actionForeground : colors.textMuted} />
  </Pressable>;
}

function PrivateBubble({ post, report, setReport, reason, setReason, write, contextId }: {
  post: ConversationPost;
  report?: string; setReport: (report: string | undefined) => void;
  reason: string; setReason: (reason: string) => void;
  write: ReturnType<typeof useActivityConnectionWrite>;
  contextId: string;
}) {
  const colors = useColors();
  return <View style={{ gap: 4, marginBottom: 8, alignSelf: post.mine ? 'flex-end' : 'flex-start', maxWidth: '72%' }}>
    <T type="caption" color={colors.textSecondary}>
      {post.mine ? '나' : post.nickname} · {timeLabel(post.createdAt)}
    </T>
    <View style={{
      backgroundColor: post.mine ? colors.actionPrimary : colors.surfaceSubtle,
      paddingHorizontal: 12, paddingVertical: 9, borderRadius: 20,
      borderBottomRightRadius: post.mine ? 6 : 20, borderBottomLeftRadius: post.mine ? 20 : 6,
    }}>
      <T selectable color={post.mine ? colors.actionForeground : colors.textPrimary}
        style={{ fontSize: 15, lineHeight: 22 }}>{post.text}</T>
    </View>
    {!post.mine && <Row>
      <Button label="이 글 신고" compact variant="ghost"
        onPress={() => { setReason(''); setReport(post.id); }} />
      <Button label="작성자 차단" compact variant="ghost" busy={write.isPending}
        onPress={() => write.mutate({ action: 'block_post', body: { scope: 'private', context: contextId, id: post.id } })} />
    </Row>}
    {report === post.id && <ReportForm reason={reason} setReason={setReason} busy={write.isPending}
      cancel={() => setReport(undefined)}
      submit={() => write.mutate(
        { action: 'report_post', body: { scope: 'private', context: contextId, id: post.id, text: reason } },
        { onSuccess: () => setReport(undefined) })} />}
  </View>;
}

function PrivateComposer({ text, setText, feedback, onSubmit }: {
  text: string; setText: (text: string) => void;
  feedback?: string; onSubmit: (text: string) => void;
}) {
  return <View style={{ gap: 4 }}>
    {feedback ? <T type="caption" accessibilityLiveRegion="polite">{feedback}</T> : null}
    <Row style={{ alignItems: 'flex-end', gap: 4 }}>
      <TextInput accessibilityLabel="개인 메시지" placeholder="메시지 보내기" value={text}
        onChangeText={setText} maxLength={400} multiline
        style={{ flex: 1, minHeight: 44, maxHeight: 105, paddingHorizontal: 9, paddingVertical: 9, fontSize: 16 }} />
      <SendControl ready={Boolean(text.trim())} onPress={() => {
        const submitted = text;
        setText('');
        onSubmit(submitted);
      }} />
    </Row>
  </View>;
}

function PrivateHeader({ match, pairForm, pairOpen, setPairOpen, write, read, hasOlder, loadingOlder, earlier, olderError }: {
  match?: NonNullable<ReturnType<typeof useActivityConversation>['data']>['context'];
  pairForm?: (room: string, peer: string, close: () => void) => ReactNode;
  pairOpen: boolean; setPairOpen: (open: boolean) => void;
  write: ReturnType<typeof useActivityConnectionWrite>;
  read: ReturnType<typeof useActivityConversation>;
  hasOlder: boolean; loadingOlder: boolean; earlier: () => void; olderError: unknown;
}) {
  return <View style={{ gap: 10, marginBottom: 12 }}>
    <Heading title={match?.nickname ?? '개인 대화'} subtitle={match?.activity ?? undefined} />
    {match && <MatchCard match={match} pairForm={pairForm} pairOpen={pairOpen}
      setPairOpen={setPairOpen} write={write} />}
    {match?.pairAllowed && pairOpen && pairForm?.(match.context, match.peer, () => setPairOpen(false))}
    {read.isPending && <Skeleton />}
    <ErrorText error={read.error} retry={() => void read.refetch()} />
    {hasOlder ? <Button label={loadingOlder ? '불러오는 중' : '이전 메시지 보기'} compact variant="ghost"
      busy={loadingOlder} onPress={earlier} /> : null}
    <ErrorText error={olderError} retry={earlier} />
  </View>;
}
