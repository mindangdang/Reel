import { useLocalSearchParams } from 'expo-router';
import { useEffect, useState, type ComponentType } from 'react';
import { Badge, Button, Card, Choice, Empty, ErrorText, Field, Heading, NavRow, Row, Screen, Skeleton, T } from '@/components/ui';
import { directLabel, directPurpose } from '@/features/people-discovery/api';
import { MeetingGroup } from '@/features/relationships/MeetingGroup';
import { trackMarketEvent } from '@/features/market-experiments/api';
import { idSchema } from '@/infrastructure/supabase/contracts';
import { dateLabel, timeLabel } from '@/lib/format';
import { captureLocation, ensureLocationAccess } from '@/lib/location';
import { checkInToProposal, purposeLabel, statusLabels, useProposal, useProposalChat, useProposalOptions, useProposalWrite, type Proposal, type ProposalAction } from './api';
import { ProposalTerms } from './ProposalTerms';

type DepositView = ComponentType<{ id: string; direct: boolean }>;

export default function ProposalDetail({ Deposit }: { Deposit: DepositView }) {
  const { id } = useLocalSearchParams<{ id: string }>();
  const detail = useProposal(id);
  const valid = idSchema.safeParse(id).success;
  const groupProposal = detail.data?.direct === false;
  useEffect(() => { if (groupProposal) trackMarketEvent('proposal_viewed'); }, [id, groupProposal]);
  return <Screen back pageWidth={610}>
    {!valid || (!detail.isPending && !detail.error && !detail.data)
      ? <Empty title="열 수 없는 약속이에요" icon="calendar" /> : null}
    {valid && detail.isPending && <Skeleton count={2} />}
    <ErrorText error={detail.error} retry={() => void detail.refetch()} />
    {detail.data && <ProposalContent key={detail.data.id + ':' + detail.data.version} item={detail.data} Deposit={Deposit} />}
  </Screen>;
}

function ProposalContent({ item, Deposit }: { item: Proposal; Deposit: DepositView }) {
  const write = useProposalWrite();
  const [edit, setEdit] = useState(false);
  const active = ['PROPOSED', 'CONSENT_PENDING', 'CONFIRMED'].includes(item.status);
  const directPurposeKey = directPurpose.safeParse(item.purpose).data;
  const future = Date.parse(item.startsAt) > Date.parse(item.now);
  const choices = useProposalOptions({}, edit);
  const change = (action: ProposalAction, agreed?: boolean) => write.mutate({
    action, body: { id: item.id, version: item.version, agreed },
  });
  return <>
    <Heading title={item.activityLabel}
      subtitle={item.direct && directPurposeKey ? directLabel[directPurposeKey] : purposeLabel(item.purpose)} />
    <Row style={{ flexWrap: 'wrap' }}>
      <Badge icon="calendar">{statusLabels[item.status]}</Badge>
      {item.direct && <Badge icon="users">1:1 약속</Badge>}
      {item.verified && <Badge icon="check-circle" tone="success">실제 만남 인증</Badge>}
    </Row>
    <ProposalSummaryCard item={item} />
    <ProposalJoinActions item={item} busy={write.isPending} change={change} />
    <ProposalEditSection item={item} future={future} edit={edit} setEdit={setEdit}
      choices={choices} write={write} />
    {item.pilotDeposit && item.status !== 'PROPOSED' && <Card><Deposit id={item.id} direct /></Card>}
    {item.canCheckIn && <ProposalCheckin item={item} />}
    {item.checkedIn && <T accessibilityLiveRegion="polite">내 체크인이 기록됐어요.</T>}
    {item.verified && item.status === 'COMPLETED' && (item.direct
      ? <NavRow href="/connections" title="만난 친구와 다시 활동하기" icon="repeat" /> : <MeetingGroup id={item.id} />)}
    {item.canChat && <Coordination item={item} />}
    <ProposalExitActions item={item} active={active} future={future} busy={write.isPending} change={change} />
    <ErrorText error={write.error} />
    <NavRow href="/meetings?section=proposals" title="내 약속 제안" icon="arrow-left" />
  </>;
}

type ProposalChange = (action: ProposalAction, agreed?: boolean) => void;

function ProposalSummaryCard({ item }: { item: Proposal }) {
  const depositText = item.depositAmount
    ? `${item.pilotDeposit ? '보증금' : '모의 보증금'} ${item.depositAmount.toLocaleString('ko-KR')}원`
    : '보증금 없음';
  return <Card>
    <T type="h3" accessibilityRole="header">약속 조건</T>
    <T>{dateLabel(item.startsAt)}~{timeLabel(item.endsAt)}</T>
    <T>{item.venue ?? item.area}</T>
    {item.address ? <T type="small">{item.address}</T> : null}
    <T>1인 예상 {item.budget.toLocaleString('ko-KR')}원 · {depositText}</T>
    {item.myDeposit ? <T accessibilityLiveRegion="polite">모의 보증금 { { HELD: '예치', REFUNDED: '환불', UNDER_REVIEW: '검토 중' }[item.myDeposit]}</T> : null}
    {item.direct ? <T>두 사람의 약속{item.peerName ? ' · ' + item.peerName : ''}</T> : <T>참여 {item.joined}명 · {item.minPeople}~{item.maxPeople}명</T>}
    {item.people.length ? <T>{item.people.map((person) => person.nickname).join(' · ')}</T> : null}
    {['PROPOSED', 'CONSENT_PENDING'].includes(item.status) && <T type="small">응답 기한 · {dateLabel(item.expiresAt)}</T>}
  </Card>;
}

function ProposalJoinActions({ item, busy, change }: {
  item: Proposal; busy: boolean; change: ProposalChange;
}) {
  const invited = item.myStatus === 'INVITED' && item.status === 'PROPOSED';
  const acceptLabel = item.pilotDeposit ? '조건 확인 후 제안 수락'
    : item.direct ? '조건에 동의하고 약속 확정' : '참여할래요';
  return <>
    {item.canJoin && <Button label="이 약속에 참여할래요" icon="user-plus" busy={busy} onPress={() => change('join')} />}
    {invited && <Button label={acceptLabel} icon="user-plus"
      busy={busy} onPress={() => change('accept', item.direct ? true : undefined)} />}
    {!item.direct && item.host && item.status === 'PROPOSED' &&
      <Button label="최종 조건 확인 요청" icon="check" disabled={item.joined < item.minPeople}
        busy={busy} onPress={() => change('freeze')} />}
    <ProposalConsentActions item={item} busy={busy} change={change} />
  </>;
}

function ProposalConsentActions({ item, busy, change }: {
  item: Proposal; busy: boolean; change: ProposalChange;
}) {
  const joined = !item.pilotDeposit && item.myStatus === 'JOINED' && item.status === 'CONSENT_PENDING';
  const mockDeposit = joined && item.depositAmount > 0 && !item.myDeposit;
  const consent = joined && (!item.depositAmount || item.myDeposit === 'HELD');
  return <>
    {mockDeposit &&
      <Button label="모의 보증금에 동의하고 예치" icon="check-circle" busy={busy} onPress={() => change('mock_deposit', true)} />}
    {consent && (item.myConsent
      ? <T accessibilityLiveRegion="polite">동의했어요. 다른 참여자의 확인을 기다리고 있어요.</T>
      : <Button label="이 명단과 약속 조건에 동의" icon="check-circle" busy={busy} onPress={() => change('consent', true)} />)}
  </>;
}

function ProposalEditSection({ item, future, edit, setEdit, choices, write }: {
  item: Proposal; future: boolean; edit: boolean; setEdit: (edit: boolean) => void;
  choices: ReturnType<typeof useProposalOptions>; write: ReturnType<typeof useProposalWrite>;
}) {
  const canEdit = item.host && future && (!item.pilotDeposit || item.status === 'PROPOSED')
    && (['PROPOSED', 'CONSENT_PENDING'].includes(item.status) || item.direct && item.status === 'CONFIRMED');
  return <>
    {canEdit &&
      <Button label={edit ? '수정 닫기' : '시간·장소·비용 수정'} icon="edit-2" variant="secondary" onPress={() => setEdit(!edit)} />}
    {edit && choices.data && item.venueId && <ProposalTerms venues={choices.data.venues} depositAmount={item.depositAmount} pilotDeposit={item.pilotDeposit}
      initial={{ startsAt: item.startsAt, endsAt: item.endsAt, venueId: item.venueId, budget: item.budget }}
      label="변경 저장 · 다시 동의 받기" busy={write.isPending}
      submit={(terms) => write.mutate({ action: 'edit', body: { ...terms, id: item.id, version: item.version, agreed: item.direct ? true : undefined } },
        { onSuccess: () => setEdit(false) })} />}
    {edit && choices.isPending && <Skeleton />}
    {edit && <ErrorText error={choices.error} />}
  </>;
}

function ProposalExitActions({ item, active, future, busy, change }: {
  item: Proposal; active: boolean; future: boolean; busy: boolean; change: ProposalChange;
}) {
  const [cancel, setCancel] = useState(false);
  const [withdraw, setWithdraw] = useState(false);
  const canWithdraw = !item.host && active && future
    && (item.myStatus === 'INVITED' || item.myStatus === 'JOINED');
  return <>
    {item.host && active && future && <Button label={cancel ? '약속 취소 확인' : '약속 취소'} icon="x-circle" variant="ghost"
      busy={busy} onPress={() => cancel ? change('cancel') : setCancel(true)} />}
    {canWithdraw &&
      <Button label={withdraw ? '불참 확인' : item.myStatus === 'INVITED' ? '이번에는 불참' : '참여 철회'}
        icon="x-circle" variant="ghost" busy={busy} onPress={() => withdraw ? change('withdraw') : setWithdraw(true)} />}
  </>;
}

function ProposalCheckin({ item }: { item: Proposal }) {
  const [consent, setConsent] = useState(false);
  const [error, setError] = useState<unknown>();
  const [busy, setBusy] = useState(false);
  async function checkIn() {
    setBusy(true);
    setError(undefined);
    try {
      await ensureLocationAccess();
      await checkInToProposal(item, captureLocation);
    } catch (problem) { setError(problem); }
    finally { setBusy(false); }
  }
  return <Card>
    <T type="h3">GPS 체크인</T>
    <T type="small">공개 장소 도착을 확인할 때 현재 위치를 한 번 사용해요.</T>
    <Choice label="체크인 위치 확인에 동의해요" active={consent} onPress={() => setConsent(!consent)} />
    <Button label="현재 위치로 체크인" icon="map-pin" disabled={!consent} busy={busy} onPress={() => void checkIn()} />
    <ErrorText error={error} />
  </Card>;
}

function Coordination({ item }: { item: Proposal }) {
  const [message, setMessage] = useState('');
  const chat = useProposalChat(item);
  const write = useProposalWrite();
  return <Card>
    <T type="h3" accessibilityRole="header">약속 조율</T>
    {chat.data?.map((entry) => <T key={entry.id}>{entry.name} · {entry.text}</T>)}
    <Field label="참여자에게 전할 내용" value={message} onChangeText={setMessage} maxLength={300} multiline />
    <Button label="참여자에게 보내기" variant="secondary" icon="send" disabled={!message.trim()} busy={write.isPending}
      onPress={() => write.mutate({ action: 'send', body: { id: item.id, version: item.version, text: message } },
        { onSuccess: () => setMessage('') })} />
    <ErrorText error={chat.error ?? write.error} />
  </Card>;
}
