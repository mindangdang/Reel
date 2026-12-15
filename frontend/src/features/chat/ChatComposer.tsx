import { useState, useSyncExternalStore, type RefObject, type ComponentRef } from 'react';
import { ActivityIndicator, Animated, Pressable, ScrollView, StyleSheet, TextInput, View } from 'react-native';
import { Button, Choice, Icon, IconButton, Row, T, useColors, usePressScale } from '@/components/ui';
import type { Message } from '@/lib/types';
import { momentQuestions } from './moment-contract';

export function createChatDraft() {
  let text = '';
  const listeners = new Set<() => void>();
  return {
    read: () => text,
    hasText: () => Boolean(text.trim()),
    write(next: string) {
      if (next === text) return;
      text = next;
      listeners.forEach((listener) => listener());
    },
    subscribe(listener: () => void) {
      listeners.add(listener);
      return () => { listeners.delete(listener); };
    },
  };
}

const followups = ['언제부터 시작하셨어요?', '어떤 점이 가장 재미있나요?', '초보자도 하기 괜찮나요?', '다음에 같이 해보는 건 어때요?'];

const AnimatedPressable = Animated.createAnimatedComponent(Pressable);

/** Circular send control: the composer's single accent, springing under the finger. */
function SendButton({ disabled, busy, onPress }: { disabled: boolean; busy: boolean; onPress: () => void }) {
  const colors = useColors();
  const press = usePressScale();
  const inactive = disabled || busy;
  return <AnimatedPressable accessibilityRole="button" accessibilityLabel="보내기"
    accessibilityState={{ disabled: inactive, busy }} disabled={inactive} onPress={onPress}
    onPressIn={press.onPressIn} onPressOut={press.onPressOut}
    style={({ pressed }) => [styles.send, {
      backgroundColor: disabled ? colors.surfaceSubtle : colors.actionPrimary,
      transform: [{ scale: press.scale }],
    }, pressed && !inactive && { opacity: 0.9 }]}>
    {busy ? <ActivityIndicator size="small" color={colors.actionForeground} />
      : <View style={styles.sendIcon}><Icon name="send" size={19}
        color={disabled ? colors.textMuted : colors.actionForeground} /></View>}
  </AnimatedPressable>;
}


function QuoteRow({ label, onClear }: { label: string; onClear: () => void }) {
  const colors = useColors();
  return <Row style={[styles.quote, { borderLeftColor: colors.actionPrimary }]}>
    <T numberOfLines={1} style={{ flex: 1 }} type="caption" color={colors.textSecondary}>{label}</T>
    <Button label="취소" compact variant="ghost" onPress={onClear} />
  </Row>;
}

function FollowupChips({ labels, onPick }: { labels: string[]; onPick: (copy: string) => void }) {
  return <ScrollView horizontal keyboardShouldPersistTaps="handled" showsHorizontalScrollIndicator={false}
    contentContainerStyle={{ gap: 6, paddingHorizontal: 2 }}>
    {labels.map((copy) => <Choice key={copy} label={copy} compact active={false} onPress={() => onPick(copy)} />)}
  </ScrollView>;
}


function ComposerInput({ draft, input, text, busy, onSend, onMoment }: {
  draft: ReturnType<typeof createChatDraft>; input: RefObject<ComponentRef<typeof TextInput> | null>;
  text: string; busy: boolean; onSend: (text: string) => void; onMoment?: () => void;
}) {
  const colors = useColors();
  const [focused, setFocused] = useState(false);
  return <Row style={{ alignItems: 'flex-end', gap: 6 }}>
    {onMoment && <IconButton name="image" label="사진 공유" surface onPress={onMoment} />}
    <TextInput ref={input} accessibilityLabel="그룹 메시지" placeholder="그룹에 메시지 보내기" placeholderTextColor={colors.textMuted}
      selectionColor={colors.selection} cursorColor={colors.textPrimary}
      value={text} onChangeText={draft.write} maxLength={1500} multiline
      onFocus={() => setFocused(true)} onBlur={() => setFocused(false)}
      style={[styles.input, {
        color: colors.textPrimary,
        backgroundColor: focused ? colors.surface : colors.glassInput,
        borderColor: focused ? colors.focus : colors.glassBorder,
      }]} />
    <SendButton disabled={!text.trim()} busy={busy} onPress={() => onSend(text)} />
  </Row>;
}

export function ChatComposer({ draft, input, reply, promptSelected, clearPrompt, clearReply, onSend, busy, friendGroup, feedback, onResize, onMoment, pendingMoment }: {
  draft: ReturnType<typeof createChatDraft>; input: RefObject<ComponentRef<typeof TextInput> | null>; reply?: Message;
  promptSelected: boolean; clearPrompt: () => void; clearReply: () => void; onSend: (text: string) => void; busy: boolean;
  friendGroup?: boolean; feedback?: string; onResize: (height: number) => void; onMoment?: () => void; pendingMoment?: boolean;
}) {
  const colors = useColors();
  const text = useSyncExternalStore(draft.subscribe, draft.read, draft.read);
  return <View style={{ gap: 6 }} onLayout={(event) => onResize(event.nativeEvent.layout.height)}>
    {feedback ? <Row style={styles.feedback} accessibilityLiveRegion="polite">
      <Icon name="check-circle" size={15} color={colors.successForeground} />
      <T type="caption" color={colors.successForeground} style={styles.tabular}>{feedback}</T>
    </Row> : null}
    {reply && <QuoteRow onClear={clearReply}
      label={(reply.name ? reply.name + '님에게 답장' : '답장') + ' · ' + (reply.moment?.caption || reply.text || '공유한 사진')} />}
    {friendGroup && reply && !text.trim() && <FollowupChips
      labels={reply.moment ? momentQuestions(reply.moment) : followups}
      onPick={(copy) => { draft.write(copy); input.current?.focus(); }} />}
    {promptSelected && <QuoteRow label="대화 주제에 답하기" onClear={clearPrompt} />}
    {onMoment && pendingMoment && <Button label="사진 전송 확인" compact variant="secondary" onPress={onMoment} />}
    <ComposerInput draft={draft} input={input} text={text} busy={busy} onSend={onSend} onMoment={onMoment} />
  </View>;
}

const styles = StyleSheet.create({
  // Concentric with the glass dock: dock radius 28 - dock padding 7 = 21.
  input: {
    flex: 1, borderRadius: 21, borderWidth: 1, fontSize: 16, lineHeight: 22,
    minHeight: 48, maxHeight: 105, paddingHorizontal: 14, paddingVertical: 12,
  },
  send: { width: 48, height: 48, borderRadius: 24, alignItems: 'center', justifyContent: 'center' },
  // Feather's send glyph leans right; nudge toward optical center.
  sendIcon: { marginLeft: -2, marginTop: 1 },
  quote: { borderLeftWidth: 3, paddingLeft: 10, marginLeft: 4, minHeight: 44 },
  feedback: { paddingLeft: 6, gap: 5 },
  tabular: { fontVariant: ['tabular-nums'] },
});
