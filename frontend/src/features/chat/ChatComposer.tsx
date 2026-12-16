import { useSyncExternalStore, type RefObject, type ComponentRef } from 'react';
import { ActivityIndicator, Pressable, ScrollView, StyleSheet, TextInput, View } from 'react-native';
import { Button, Icon, Row, T, useColors } from '@/components/ui';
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

export function ChatComposer({ draft, input, reply, promptSelected, clearPrompt, clearReply, onSend, busy, friendGroup, feedback, onResize, onMoment, pendingMoment }: {
  draft: ReturnType<typeof createChatDraft>; input: RefObject<ComponentRef<typeof TextInput> | null>; reply?: Message;
  promptSelected: boolean; clearPrompt: () => void; clearReply: () => void; onSend: (text: string) => void; busy: boolean;
  friendGroup?: boolean; feedback?: string; onResize: (height: number) => void; onMoment?: () => void; pendingMoment?: boolean;
}) {
  const colors = useColors();
  const text = useSyncExternalStore(draft.subscribe, draft.read, draft.read);
  const ready = Boolean(text.trim());
  return <View style={{ gap: 4 }} onLayout={(event) => onResize(event.nativeEvent.layout.height)}>
    {feedback ? <T type="caption" accessibilityLiveRegion="polite">{feedback}</T> : null}
    {reply && <Row style={{ paddingLeft: 9 }}>
      <T numberOfLines={1} style={{ flex: 1 }} type="caption">{reply.name ? reply.name + '님에게 답장' : '답장'} · {reply.moment?.caption || reply.text || '공유한 사진'}</T>
      <Button label="취소" compact variant="ghost" onPress={clearReply} />
    </Row>}
    {friendGroup && reply && !ready && <ScrollView horizontal keyboardShouldPersistTaps="handled"
      contentContainerStyle={{ gap: 4 }}>
      {(reply.moment ? momentQuestions(reply.moment) : followups).map((copy) =>
        <Pressable key={copy} accessibilityRole="button" style={[styles.question, { borderColor: colors.borderStrong }]}
          onPress={() => { draft.write(copy); input.current?.focus(); }}>
          <T type="small" style={{ fontWeight: '500' }}>{copy}</T>
        </Pressable>)}
    </ScrollView>}
    {promptSelected && <Row style={{ paddingLeft: 9 }}>
      <T style={{ flex: 1 }} type="caption">대화 주제에 답하기</T>
      <Button label="취소" compact variant="ghost" onPress={clearPrompt} />
    </Row>}
    {onMoment && pendingMoment && <Button label="사진 전송 확인" compact variant="secondary" onPress={onMoment} />}
    <Row style={{ alignItems: 'flex-end', gap: 4 }}>
      {onMoment && <Pressable accessibilityRole="button" accessibilityLabel="사진 공유" style={styles.control} onPress={onMoment}>
        <View style={[styles.photo, { backgroundColor: colors.surfaceSubtle }]}><Icon name="image" size={19} /></View>
      </Pressable>}
      <TextInput ref={input} accessibilityLabel="그룹 메시지" placeholder="그룹에 메시지 보내기" placeholderTextColor={colors.textPrimary}
        selectionColor={colors.selection} cursorColor={colors.textPrimary}
        value={text} onChangeText={draft.write} maxLength={1500} multiline style={{
          flex: 1, minHeight: 44, maxHeight: 105, paddingHorizontal: 9, paddingVertical: 9,
          fontSize: 16, color: colors.textPrimary,
        }} />
      <SendButton ready={ready} busy={busy} onPress={() => onSend(text)} />
    </Row>
  </View>;
}

function SendButton({ ready, busy, onPress }: { ready: boolean; busy: boolean; onPress: () => void }) {
  const colors = useColors();
  const disabled = !ready || busy;
  return <Pressable accessibilityRole="button" accessibilityLabel="보내기" accessibilityState={{ disabled, busy }}
    disabled={disabled} style={[styles.control, { backgroundColor: ready ? colors.actionPrimary : colors.surfaceSubtle }]}
    onPress={onPress}>
    {busy ? <ActivityIndicator color={colors.actionForeground} /> :
      <Icon name="arrow-up" size={20} color={ready ? colors.actionForeground : colors.textMuted} />}
  </Pressable>;
}

const styles = StyleSheet.create({
  control: { width: 44, height: 44, borderRadius: 22, justifyContent: 'center', alignItems: 'center' },
  photo: { width: 40, height: 40, borderRadius: 20, justifyContent: 'center', alignItems: 'center' },
  question: { minHeight: 44, justifyContent: 'center', paddingHorizontal: 10, borderRadius: 22, borderWidth: 1 },
});
