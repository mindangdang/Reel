import { useEffect, useState } from 'react';
import { Avatar } from '@/components/photos';
import { Button, Card, Choice, ErrorText, Field, Heading, NavRow, Row, T } from '@/components/ui';
import { useFriendAction, useFriendWallet } from '@/features/friend-groups/api';
import { observeSocialEngagement, type SocialSource } from '@/lib/product-observation';
import { conversationHref, useActivityConnectionWrite, useIntroductions, useMatchedFriends, type ActivityScope } from './api';

const examples = [
  '취미가 비슷해서 더 친해지고 싶어요!',
  '이야기 나눠 보니 잘 맞는 것 같아요.',
  '다음에도 같이 활동하고 싶어요.',
];

export function InterestMessageComposer({ peer, nickname, photo, scope, context, source, onCancel }: {
  peer: string; nickname: string; photo?: string | null; scope: ActivityScope | 'friend_group' | 'recall';
  context: string; source: SocialSource; onCancel?: () => void;
}) {
  const [draft, setDraft] = useState('');
  const [showExamples, setShowExamples] = useState(false);
  const charged = scope === 'friend_group' || scope === 'recall';
  const wallet = useFriendWallet(charged);
  const inbox = useIntroductions();
  const friends = useMatchedFriends();
  const existing = inbox.data?.find((item) => item.peer === peer && item.state === 'PENDING');
  const matched = friends.data?.find((item) => item.id === peer);
  const groupWrite = useFriendAction();
  const activityWrite = useActivityConnectionWrite();
  const pending = groupWrite.isPending || activityWrite.isPending;
  const sent = groupWrite.isSuccess || activityWrite.isSuccess;
  const cost = charged ? wallet.data?.cost[scope === 'recall' ? 'recall' : 'interest'] : 0;
  const unavailable = inbox.isError || friends.isError || wallet.isError && charged;
  const balance = wallet.data?.balance ?? 0;
  const blocked = sendBlocked({ pending, draft, sent, existing: Boolean(existing),
    matched: Boolean(matched), unavailable, cost, charged, balance });
  const sendDisabled = !draft.trim() || unavailable || inbox.isPending || friends.isPending
    || cost == null || charged && balance < cost;

  useEffect(() => { observeSocialEngagement('interest_composer_opened', source); }, [source]);

  function send() {
    if (blocked) return;
    const text = draft.trim();
    if (charged) {
      groupWrite.mutate({ rpc: 'friend_points', action: 'interest', body: { scope, id: context, peer, message: text, source } });
    } else {
      activityWrite.mutate({ action: 'introduce', body: { scope, context, peer, text, source } });
    }
  }

  return <Card>
    <Row>
      <Avatar path={photo} name={nickname} size={48} />
      <Heading title={nickname + '님에게 호감 메시지'} />
    </Row>
    <ComposerBody sent={sent} matched={matched} existing={Boolean(existing)} draft={draft}
      setDraft={setDraft} showExamples={showExamples} setShowExamples={setShowExamples}
      cost={cost} balance={balance} pending={pending} sendDisabled={sendDisabled} send={send} />
    {onCancel && <Button label={sent ? '돌아가기' : '작성 취소'} variant="ghost" disabled={pending} onPress={onCancel} />}
    <ErrorText error={groupWrite.error ?? activityWrite.error ?? inbox.error ?? friends.error ?? (charged ? wallet.error : undefined)} />
  </Card>;
}

function sendBlocked({ pending, draft, sent, existing, matched, unavailable, cost, charged, balance }: {
  pending: boolean; draft: string; sent: boolean; existing: boolean; matched: boolean;
  unavailable: boolean; cost?: number; charged: boolean; balance: number;
}) {
  return pending || !draft.trim() || sent || existing || matched || unavailable
    || cost == null || (charged && balance < cost);
}

const requestsHref = { pathname: '/social' as const, params: { section: 'requests', request: 'interest' } };

function ComposerBody({ sent, matched, existing, draft, setDraft, showExamples, setShowExamples,
  cost, balance, pending, sendDisabled, send }: {
  sent: boolean; matched?: { chatId?: string | null }; existing: boolean; draft: string;
  setDraft: (draft: string) => void; showExamples: boolean;
  setShowExamples: (show: boolean) => void; cost?: number; balance: number;
  pending: boolean; sendDisabled: boolean; send: () => void;
}) {
  if (sent) return <>
    <T accessibilityLiveRegion="polite">호감 메시지를 보냈어요. 상대방이 수락하면 개인 대화가 열려요.</T>
    <NavRow href={requestsHref} title="보낸 호감 메시지 확인" icon="mail" />
  </>;
  if (matched) return <>
    <T>이미 1대1로 연결된 친구예요.</T>
    {matched.chatId ? <NavRow href={conversationHref('private', matched.chatId)} title="개인 대화 열기" icon="message-circle" /> : null}
  </>;
  if (existing) return <>
    <T>이 상대와 응답을 기다리는 호감 메시지가 있어요.</T>
    <NavRow href={requestsHref} title="호감 메시지 요청 확인" icon="mail" />
  </>;
  return <>
    <Field label="조금 더 친해지고 싶은 이유" value={draft} onChangeText={setDraft} maxLength={160} multiline />
    <Button label={showExamples ? '작성 예시 접기' : '작성 예시 보기'} variant="ghost" compact onPress={() => setShowExamples(!showExamples)} />
    {showExamples && examples.map((example) => <Choice key={example} label={example} active={draft === example} onPress={() => setDraft(example)} />)}
    {cost != null && <T type="small">{cost > 0 ? `필요 ${cost}C · 보유 ${balance}C` : '무료로 보낼 수 있어요.'}</T>}
    <Button label="호감 메시지 보내기" icon="send" busy={pending} disabled={sendDisabled} onPress={send} />
  </>;
}
