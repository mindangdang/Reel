import { ActivityIndicator, View } from 'react-native';
import { Button, Row, T, useColors } from '@/components/ui';
import type { PendingMessage } from '@/lib/messaging/pending';

const labels = {
  QUEUED: '보내는 중',
  SENDING: '보내는 중',
  FAILED: '보내지 못했어요',
  REJECTED: '보낼 수 없어요',
} as const;

/** Optimistic own-message bubble with delivery state and recovery actions. */
export function PendingBubble({ op, onRetry, onDiscard }: {
  op: PendingMessage;
  onRetry: (op: PendingMessage) => void;
  onDiscard: (op: PendingMessage) => void;
}) {
  const colors = useColors();
  const failed = op.state === 'FAILED' || op.state === 'REJECTED';
  return <View style={{ gap: 4, marginBottom: 8, alignSelf: 'flex-end', maxWidth: '72%' }}>
    <View style={{
      backgroundColor: colors.actionPrimary, paddingHorizontal: 12, paddingVertical: 9,
      borderRadius: 20, borderBottomRightRadius: 6, opacity: failed ? 0.72 : 0.88,
    }}>
      <T color={colors.actionForeground} style={{ fontSize: 15, lineHeight: 22 }}>{op.text}</T>
    </View>
    <Row style={{ alignSelf: 'flex-end', alignItems: 'center' }}>
      {!failed && <ActivityIndicator size="small" color={colors.textMuted} />}
      <T type="caption" color={failed ? colors.dangerForeground : colors.textSecondary} accessibilityLiveRegion="polite">
        {op.state === 'REJECTED' && op.error ? op.error : labels[op.state]}
      </T>
      {op.state === 'FAILED' && <Button label="다시 보내기" compact variant="ghost" onPress={() => onRetry(op)} />}
      {failed && <Button label="삭제" compact variant="ghost" onPress={() => onDiscard(op)} />}
    </Row>
  </View>;
}
