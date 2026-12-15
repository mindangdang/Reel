import { router } from 'expo-router';
import { Pressable, StyleSheet, View } from 'react-native';
import { Badge, Button, Card, Row, T, useColors } from '@/components/ui';
import { useActivity } from '@/features/activities/api';
import { timeLabel } from '@/lib/format';
import type { Message } from '@/lib/types';
import type { ComponentProps } from 'react';
import { MomentMessage } from './MomentMessage';

export function ChatMessageItem({ message, uid, groupId, canChat, showActivities, canPropose, onReply, onProfile, onReport, momentControls }: {
  message: Message; uid: string | null; groupId: string; canChat: boolean; showActivities?: boolean; canPropose: boolean;
  onReply: (message: Message) => void; onProfile?: (id: string) => void; onReport: (id: string) => void;
  momentControls?: Pick<ComponentProps<typeof MomentMessage>, 'visible' | 'reactions' | 'revision' | 'onRemove'>;
}) {
  const colors = useColors();
  if (message.kind === 'SYSTEM') return <View style={[styles.system, { backgroundColor: colors.surfaceSubtle }]}>
    <T type="caption" color={colors.textSecondary} style={styles.systemText}>{message.text}</T>
  </View>;
  if (message.activityId && showActivities) return <ActivityMessage id={message.activityId} title={message.text} groupId={groupId}
    canPropose={canPropose} />;
  const author = message.author;
  const own = author === uid;
  const moment = message.kind === 'MOMENT';
  if (moment && (!message.moment || !momentControls || !uid)) return null;
  const meta = <>
    {!own && onProfile && author && message.name
      ? <Pressable accessibilityRole="button" accessibilityLabel={message.name + ' 프로필'} hitSlop={8}
          onPress={() => onProfile(author)} style={({ pressed }) => [styles.metaName, pressed && { opacity: 0.6 }]}>
          <T type="small" style={styles.metaNameText}>{message.name}</T>
        </Pressable>
      : <T type="small" style={styles.metaNameText}>{own ? '나' : (message.name ?? '이전 구성원')}</T>}
    <T type="caption" color={colors.textMuted} style={styles.tabular}>{timeLabel(message.createdAt)}</T>
  </>;
  return <View style={{ gap: 3, marginBottom: 10, alignSelf: own ? 'flex-end' : 'flex-start', maxWidth: moment ? 320 : '88%', width: moment ? '86%' : undefined }}>
    <Row style={[styles.meta, own && styles.metaOwn]}>{meta}</Row>
    {message.moment && momentControls && uid ? <MomentMessage {...momentControls} moment={message.moment} uid={uid} room={groupId}
      own={own} canChat={canChat} onReply={() => onReply(message)} onReport={() => onReport(message.id)} /> : <>
    <View style={[styles.bubble, own ? styles.bubbleOwn : styles.bubbleOther, {
      backgroundColor: own ? colors.actionPrimary : colors.surface,
      borderColor: own ? 'transparent' : colors.border,
    }]}>
      {(message.replyText || message.replyMomentId) ? <View style={[styles.replyQuote, {
        borderLeftColor: own ? colors.actionForeground : colors.actionPrimary,
        backgroundColor: own ? colors.glassInput : colors.surfaceSubtle,
      }]}>
        <T numberOfLines={1} type="caption" color={own ? colors.actionForeground : colors.textSecondary}>
          {message.replyName ? message.replyName + ' · ' : ''}{message.replyText || '공유한 사진'}
        </T>
      </View> : null}
      <T color={own ? colors.actionForeground : colors.textPrimary}>{message.text}</T>
    </View>
    <Row style={[styles.actions, own && styles.metaOwn]}>
      {canChat && author ? <Button label="답장" compact variant="ghost" onPress={() => onReply(message)} /> : null}
      {!own && <Button label="신고" compact variant="ghost" onPress={() => onReport(message.id)} />}
    </Row>
    </>}
  </View>;
}

function ActivityMessage({ id, title, groupId, canPropose }: { id: string; title: string; groupId: string; canPropose: boolean }) {
  const activity = useActivity(id);
  const colors = useColors();
  return <Card style={{ marginBottom: 10, padding: 14, borderRadius: 20 }}>
    <Badge icon="compass">공유한 놀거리</Badge>
    <T type="h3">{title}</T>
    {activity.data ? <Row style={{ flexWrap: 'wrap' }}>
      <Button label="활동 자세히" variant="ghost" compact onPress={() => router.push({ pathname: '/activity/[id]', params: { id } })} />
      {canPropose && activity.data.hasPublicPlace && <Button label="이 활동으로 약속 제안" variant="secondary" compact icon="calendar"
        onPress={() => router.push({ pathname: '/propose', params: { groupId, activity: id } })} />}
    </Row> : activity.isPending ? null : <T type="small" color={colors.textSecondary}>지금은 세부 정보를 열 수 없어요.</T>}
  </Card>;
}

const styles = StyleSheet.create({
  system: { alignSelf: 'center', borderRadius: 100, paddingHorizontal: 12, paddingVertical: 5, marginBottom: 12, maxWidth: '92%' },
  systemText: { textAlign: 'center' },
  meta: { gap: 6, paddingHorizontal: 4, minHeight: 20 },
  metaOwn: { alignSelf: 'flex-end', flexDirection: 'row-reverse' },
  metaName: { minHeight: 44, justifyContent: 'center', marginVertical: -12 },
  metaNameText: { fontWeight: '700' },
  tabular: { fontVariant: ['tabular-nums'] },
  // Asymmetric tail corner points at the speaker; the rest stays generously round.
  bubble: { paddingHorizontal: 13, paddingVertical: 10, borderRadius: 19, borderWidth: StyleSheet.hairlineWidth, gap: 5 },
  bubbleOwn: { borderBottomRightRadius: 6 },
  bubbleOther: { borderBottomLeftRadius: 6 },
  replyQuote: { borderLeftWidth: 3, borderRadius: 8, paddingHorizontal: 8, paddingVertical: 5 },
  actions: { flexWrap: 'wrap', gap: 4 },
});
