import { useState } from 'react';
import { Button, Card, Field, T } from '@/components/ui';
import { supabase } from '@/infrastructure/supabase/client';
import { getLocalAiOrigin } from '@/features/ai/config';
import { appliedDraft, interpretedIntent, type IntentSearch } from './contract';

export function InterpretDraft({ value, onChange, initialText }: { value: IntentSearch; onChange: (next: IntentSearch) => void; initialText?: string }) {
  const origin = getLocalAiOrigin();
  const [open, setOpen] = useState(Boolean(initialText));
  const [text, setText] = useState(initialText ?? '');
  const [message, setMessage] = useState('');
  const [busy, setBusy] = useState(false);
  if (!origin) return null;
  const interpret = async () => {
    setBusy(true);
    setMessage('');
    const controller = new AbortController();
    const timeout = setTimeout(() => controller.abort(), 30000);
    try {
      const { data } = await supabase.auth.getSession();
      if (!data.session) throw new Error('다시 로그인해 주세요.');
      const response = await fetch(`${origin}/api/v1/ai/intents/interpret`, {
        method: 'POST', cache: 'no-store', credentials: 'omit', redirect: 'error', signal: controller.signal,
        headers: { Authorization: `Bearer ${data.session.access_token}`, 'Content-Type': 'application/json' },
        body: JSON.stringify({ text: text.trim(), timezone: value.timezone }),
      });
      if (!response.ok) throw new Error('AI로 조건을 가져오지 못했어요. 활동과 시간을 직접 고를 수 있어요.');
      const result = interpretedIntent.parse(await response.json());
      onChange(appliedDraft(value, result.draft));
      setMessage(result.draft.clarification ?? '아래에 채워진 조건을 확인하고 필요하면 고쳐 주세요.');
    } catch {
      setMessage('AI로 조건을 가져오지 못했어요. 활동과 시간을 직접 고를 수 있어요.');
    } finally {
      clearTimeout(timeout);
      setBusy(false);
    }
  };
  return <Card>
    <Button label={open ? '문장 입력 닫기' : '문장으로 입력하기'} variant="ghost" compact onPress={() => setOpen(!open)} />
    {open && <>
      <Field label="언제 무엇을 하고 싶어요?" value={text} onChangeText={setText} maxLength={500} multiline
        placeholder="예: 이번 주말 성수에서 카공하고 저녁 먹을 친구" />
      <Button label="조건 미리 채우기" variant="secondary" busy={busy} disabled={text.trim().length < 3} onPress={() => void interpret()} />
      {Boolean(message) && <T accessibilityLiveRegion="polite">{message}</T>}
    </>}
  </Card>;
}
