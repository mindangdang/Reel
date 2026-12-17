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
  if (message.kind === 'SYSTEM') return <T type="caption" color={colors.textSecondary} style={{
    textAlign: 'center', borderWidth: StyleSheet.hairlineWidth, borderColor: colors.border, padding: 9, borderRadius: 11, marginBottom: 9,
  }}>{message.text}</T>;
  if (message.activityId && showActivities) return <ActivityMessage id={message.activityId} title={message.text} groupId={groupId}
    canPropose={canPropose} />;
  const author = message.author;
  const own = author === uid;
  const moment = message.kind === 'MOMENT';
  if (moment && (!message.moment || !momentControls || !uid)) return null;
  return <View style={{ gap: 4, marginBottom: 8, alignSelf: own ? 'flex-end' : 'flex-start', maxWidth: moment ? 320 : '72%', width: moment ? '86%' : undefined }}>
    <MessageHeader message={message} own={own} author={author} onProfile={onProfile} />
    {message.moment && momentControls && uid ? <MomentMessage {...momentControls} moment={message.moment} uid={uid} room={groupId}
      own={own} canChat={canChat} onReply={() => onReply(message)} onReport={() => onReport(message.id)} />
      : <TextBubble message={message} own={own} canChat={canChat} author={author}
          onReply={onReply} onReport={onReport} />}
  </View>;
}

function MessageHeader({ message, own, author, onProfile }: {
  message: Message; own: boolean; author?: string | null; onProfile?: (id: string) => void;
}) {
  const colors = useColors();
  if (!own && onProfile && author && message.name) {
    return <Row>
      <Pressable accessibilityRole="button" accessibilityLabel={message.name} onPress={() => onProfile(author)} style={{ minHeight: 44, justifyContent: 'center', flexShrink: 1 }}>
        <T type="caption" style={{ fontWeight: '700' }}>{message.name}</T>
      </Pressable>
      <T type="caption" color={colors.textSecondary} style={styles.time}>{timeLabel(message.createdAt)}</T>
    </Row>;
  }
  return <T type="caption" color={colors.textSecondary} style={styles.time}>
    {own ? '나' : (message.name ?? '이전 구성원')} · {timeLabel(message.createdAt)}
  </T>;
}

function TextBubble({ message, own, canChat, author, onReply, onReport }: {
  message: Message; own: boolean; canChat: boolean; author?: string | null;
  onReply: (message: Message) => void; onReport: (id: string) => void;
}) {
  const colors = useColors();
  const reply = message.replyText || message.replyMomentId;
  return <>
    <View style={{
      backgroundColor: own ? colors.actionPrimary : colors.surfaceSubtle, paddingHorizontal: 12, paddingVertical: 9, borderRadius: 20, gap: 4,
      borderBottomRightRadius: own ? 6 : 20, borderBottomLeftRadius: own ? 20 : 6,
    }}>
      {reply ? <T numberOfLines={1} type="caption" color={own ? colors.actionForeground : colors.textSecondary}
        style={{ borderLeftWidth: 2, borderColor: own ? colors.actionForeground : colors.borderStrong, paddingLeft: 7 }}>
        ↳ {message.replyName ? message.replyName + ' · ' : ''}{message.replyText || '공유한 사진'}
      </T> : null}
      <T color={own ? colors.actionForeground : colors.textPrimary} style={{ fontSize: 15, lineHeight: 22 }}>{message.text}</T>
    </View>
    <Row style={{ flexWrap: 'wrap' }}>
      {canChat && author ? <Button label="답장" compact variant="ghost" onPress={() => onReply(message)} /> : null}
      {!own && <Button label="신고" compact variant="ghost" onPress={() => onReport(message.id)} />}
    </Row>
  </>;
}

const styles = StyleSheet.create({ time: { fontVariant: ['tabular-nums'] } });

function ActivityMessage({ id, title, groupId, canPropose }: { id: string; title: string; groupId: string; canPropose: boolean }) {
  const activity = useActivity(id);
  const colors = useColors();
  return <Card style={{ marginBottom: 9, padding: 12 }}>
    <Badge icon="compass">공유한 놀거리</Badge>
    <T type="h3">{title}</T>
    {activity.data ? <Row style={{ flexWrap: 'wrap' }}>
      <Button label="활동 자세히" variant="ghost" compact onPress={() => router.push({ pathname: '/activity/[id]', params: { id } })} />
      {canPropose && activity.data.hasPublicPlace && <Button label="이 활동으로 약속 제안" variant="secondary" compact icon="calendar"
        onPress={() => router.push({ pathname: '/propose', params: { groupId, activity: id } })} />}
    </Row> : activity.isPending ? null : <T type="small" color={colors.textSecondary}>지금은 세부 정보를 열 수 없어요.</T>}
  </Card>;
}
