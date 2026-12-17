import { router } from 'expo-router';
import { useState, type ReactNode } from 'react';
import { Badge, Button, Card, Field, NavRow, Row, T } from '@/components/ui';
import { sessionTime } from '@/features/experience-programs/contract';
import { conversationScope, matchedActivityHref, useActivityConnectionWrite, useActivityConversation } from './api';
import { SafetyForm } from './SafetyForm';

const wrap = { flexWrap: 'wrap', gap: 8 } as const;

type ConversationData = NonNullable<ReturnType<typeof useActivityConversation>['data']>;
type MatchContext = NonNullable<ConversationData['context']>;
type ConversationWrite = ReturnType<typeof useActivityConnectionWrite>;
type Scope = ReturnType<typeof conversationScope.safeParse>['data'];

export function MatchCard({ match, pairForm, pairOpen, setPairOpen, write }: {
  match: MatchContext;
  pairForm?: (room: string, peer: string, close: () => void) => ReactNode;
  pairOpen: boolean; setPairOpen: (open: boolean) => void; write: ConversationWrite;
}) {
  const [safetyOpen, setSafetyOpen] = useState(false);
  const [confirmation, setConfirmation] = useState<'block' | 'withdraw'>();
  const confirmAction = (action: 'block' | 'withdraw') => confirmation === action
    ? write.mutate({ action, body: { id: match.id } }, { onSuccess: () => router.dismissTo('/social?section=chats') })
    : setConfirmation(action);
  return <Card>
    {match.jointAllowed && <NavRow href={matchedActivityHref(match.peer, match.id, 'private_chat')} title="공동 참여할 활동 찾기" icon="calendar" />}
    {match.pairAllowed && pairForm && <Button label={pairOpen ? '2인 활동 작성 접기' : '2인 활동 제안'} variant="secondary" compact
      onPress={() => setPairOpen(!pairOpen)} />}
    <Button label={safetyOpen ? '대화 옵션 닫기' : '대화 옵션'} variant="ghost" compact
      onPress={() => { setSafetyOpen(!safetyOpen); setConfirmation(undefined); }} />
    {safetyOpen && <>
      <NavRow href={{ pathname: '/report', params: { userId: match.peer } }} title="상대 신고" icon="shield" />
      <Row style={wrap}>
        <Button label={confirmation === 'block' ? '상대 차단 확인' : '상대 차단'} compact
          variant={confirmation === 'block' ? 'danger' : 'ghost'} busy={write.isPending}
          onPress={() => confirmAction('block')} />
        <Button label={confirmation === 'withdraw' ? '대화 종료 확인' : '대화 종료'} compact
          variant={confirmation === 'withdraw' ? 'danger' : 'ghost'} busy={write.isPending}
          onPress={() => confirmAction('withdraw')} />
      </Row>
    </>}
  </Card>;
}

export function PostCard({ message, scope, context, write, report, setReport, reason, setReason }: {
  message: ConversationData['posts'][number]; scope: Scope;
  context: { scope: Scope; context?: string }; write: ConversationWrite;
  report?: string; setReport: (report: string | undefined) => void;
  reason: string; setReason: (reason: string) => void;
}) {
  return <Card>
    <Row style={wrap}>
      <T type="h3">{message.mine ? '나' : message.nickname}</T>
      {message.role ? <Badge>{message.role}</Badge> : null}
      <T type="small">{sessionTime(message.createdAt)}</T>
    </Row>
    <T selectable>{message.text}</T>
    {!message.mine && <Row style={wrap}>
      <Button label="이 글 신고" compact variant="ghost" onPress={() => { setReason(''); setReport(message.id); }} />
      <Button label="작성자 차단" compact variant="ghost" busy={write.isPending}
        onPress={() => write.mutate({ action: 'block_post', body: { ...context, id: message.id } })} />
    </Row>}
    {report === message.id && (scope === 'pod'
      ? <SafetyForm busy={write.isPending} allowMove allowBlock cancel={() => setReport(undefined)}
        submit={(details) => write.mutate({ action: 'report_post', body: { ...context, id: message.id, ...details } },
          { onSuccess: () => setReport(undefined) })} />
      : <ReportForm reason={reason} setReason={setReason} busy={write.isPending}
        cancel={() => setReport(undefined)} submit={() => write.mutate({
          action: 'report_post', body: { ...context, id: message.id, text: reason },
        }, { onSuccess: () => setReport(undefined) })} />)}
  </Card>;
}

export function ReportForm({ reason, setReason, busy, cancel, submit }: {
  reason: string; setReason: (value: string) => void; busy: boolean; cancel: () => void; submit: () => void;
}) {
  return <>
    <Field label="신고 사유" value={reason} onChangeText={setReason} maxLength={400} multiline />
    <Row style={wrap}>
      <Button label="신고 접수" variant="danger" compact busy={busy} disabled={!reason.trim()} onPress={submit} />
      <Button label="취소" variant="ghost" compact onPress={cancel} />
    </Row>
  </>;
}
