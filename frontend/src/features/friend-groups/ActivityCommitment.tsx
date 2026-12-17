import { useQuery } from '@tanstack/react-query';
import { useState, type ReactNode } from 'react';
import { Badge, Busy, Button, Card, Choice, ErrorText, Field, Row, T } from '@/components/ui';
import { money, sessionTime } from '@/features/experience-programs/contract';
import { paymentAvailable, pilotPaymentBrowser } from '@/lib/pilot-payment';
import { useFriendGroup, useFriendAction, type FriendActivity } from './api';
import { useFriendCommitment, useFriendCommitmentWrite, useFriendVenues, type FriendCommitment } from './commitment-api';
import { ActivityAgreement, ActivityCredit, DepositSection, DisputeSection, ExitActions, ReceiptLines } from './commitment-sections';

const statusLabels = {
  CONSENT_PENDING: '개인 참가 확정 대기', CONFIRMED: '약속 확정', CANCELLED: '약속 취소',
  COMPLETED: '활동 종료', EXPIRED: '참가 확정 마감', INVALIDATED: '약속 참가 조건 변경', PROPOSED: '제안 응답 대기',
};

export function ActivityVenueSelection({ activity, room, time }: { activity: FriendActivity; room: string; time: number }) {
  const write = useFriendAction();
  const group = useFriendGroup();
  const [option, setOption] = useState<number>();
  const [venueId, setVenueId] = useState('');
  const [activityFee, setActivityFee] = useState('0');
  const socialing = group.data?.socialing;
  const budget = activity.id === socialing?.review?.match ? socialing.budget : undefined;
  const feeValid = budget === undefined || (/^\d{1,6}$/.test(activityFee) && Number(activityFee) <= budget);
  const eligible = activity.options.flatMap((slot, index) => {
    const choice = index + 1;
    const count = activity.votes[index] ?? 0;
    const twoPerson = !group.data?.socialing && activity.system && count === 2;
    return Date.parse(slot) >= time + 15 * 60_000 && activity.choices.includes(choice)
      && (activity.system || activity.mine) && (count >= activity.minimum || twoPerson) ? [{ slot, choice, twoPerson }] : [];
  });
  const selected = eligible.find((item) => item.choice === option);
  const venues = useFriendVenues(room, Boolean(selected));
  if (!eligible.length) return null;
  const place = venues.data?.find((item) => item.id === venueId);

  return <>
    <T type="h3" accessibilityRole="header">최종 시간과 장소 선택</T>
    <Row style={{ flexWrap: 'wrap' }}>
      {eligible.map((item) => <Choice key={item.choice} active={option === item.choice}
        label={sessionTime(item.slot) + (item.twoPerson ? ' · 2인으로 진행' : '')} onPress={() => setOption(item.choice)} />)}
    </Row>
    {selected && <>
      {selected.twoPerson && <T type="small">가능하다고 답한 두 사람 모두 예치해야 약속이 확정돼요. 다른 그룹원은 채팅을 계속 이용할 수 있어요.</T>}
      <T type="small">체크인할 수 있는 공개 장소</T>
      {venues.isPending && <Busy />}
      <ErrorText error={venues.error} retry={() => void venues.refetch()} />
      {venues.data?.length === 0 && <T type="small">지금 선택할 수 있는 공개 장소가 없어요.</T>}
      <Row style={{ flexWrap: 'wrap' }}>
        {venues.data?.map((item) => <Choice key={item.id} active={venueId === item.id}
          label={item.label + ' · ' + item.area} onPress={() => setVenueId(item.id)} />)}
      </Row>
      {place && <T type="small">{place.address}</T>}
      {budget !== undefined && <>
        <Field label="1인 활동비 (원)" keyboardType="number-pad" value={activityFee}
          maxLength={6} onChangeText={setActivityFee} />
        <T type="small">공통 예산은 {money(budget)}까지예요. 활동비는 이미 예치한 노쇼 방지금과 별도예요.</T>
      </>}
      <Button label="이 시간과 장소로 참가 모집" busy={write.isPending} disabled={!place || !feeValid}
        onPress={() => place && write.mutate({ rpc: 'friend_activity', action: 'confirm',
          body: { room, id: activity.id, option: selected.choice, venueId: place.id, twoPerson: selected.twoPerson,
            ...(budget !== undefined ? { activityFee: Number(activityFee) } : {}) } })} />
      <ErrorText error={write.error} />
    </>}
  </>;
}

export function ActivityCommitment({ id, receiptOnly = false, archived = false, direct = false, empty = null }: {
  id: string; receiptOnly?: boolean; archived?: boolean; direct?: boolean; empty?: ReactNode;
}) {
  const info = useFriendCommitment(id, true);
  if (info.isPending) return <Busy />;
  if (info.error) return <ErrorText error={info.error} retry={() => void info.refetch()} />;
  if (!info.data || (receiptOnly && !info.data.deposit && !info.data.creditForfeited)) return empty;

  const detail = <CommitmentDetail id={id} item={info.data} receiptOnly={receiptOnly} archived={archived} direct={direct} />;
  return receiptOnly || archived ? <Card><T type="h3" accessibilityRole="header">내 참가 기록</T>{detail}</Card> : detail;
}

function CommitmentDetail({ id, item, receiptOnly, archived, direct }: {
  id: string; item: FriendCommitment; receiptOnly: boolean; archived: boolean; direct: boolean;
}) {
  const write = useFriendCommitmentWrite(id);
  const version = item.version;
  const paymentEnabled = useQuery({ queryKey: ['pilot-payment-available'],
    enabled: !receiptOnly && !item.creditMode && !item.mock && item.canDeposit && pilotPaymentBrowser(),
    staleTime: 60_000, queryFn: paymentAvailable });
  const canPay = item.canDeposit && (item.creditMode || item.mock || paymentEnabled.data === true);
  const depositName = item.creditMode ? '예치 크레딧' : item.mock ? '모의 보증금' : '보증금';
  const amountLabel = item.creditMode ? item.amount + 'C' : money(item.amount);
  const canAfford = !item.creditMode || (item.balance ?? 0) >= item.amount;
  const showCount = !item.prepaid && !receiptOnly && !['CANCELLED', 'EXPIRED'].includes(item.status);
  return <>
    <CommitmentHeader id={id} item={item} receiptOnly={receiptOnly} archived={archived} direct={direct}
      version={version} showCount={showCount} />
    <DepositSection item={item} receiptOnly={receiptOnly} canPay={canPay} canAfford={canAfford}
      depositName={depositName} amountLabel={amountLabel} version={version} write={write}
      paymentFetching={paymentEnabled.isFetching} />
    <ReceiptLines item={item} receiptOnly={receiptOnly} amountLabel={amountLabel}
      depositName={depositName} version={version} write={write} />
    <DisputeSection item={item} version={version} write={write} />
    <ExitActions item={item} receiptOnly={receiptOnly} direct={direct} version={version} write={write} />
    <ErrorText error={write.error} />
  </>;
}

function CommitmentHeader({ id, item, receiptOnly, archived, direct, version, showCount }: {
  id: string; item: FriendCommitment; receiptOnly: boolean; archived: boolean; direct: boolean;
  version: number; showCount: boolean;
}) {
  return <>
    {!direct && <CommitmentTitle item={item} receiptOnly={receiptOnly} />}
    <CommitmentNotices id={id} item={item} receiptOnly={receiptOnly} archived={archived} direct={direct}
      version={version} showCount={showCount} />
  </>;
}

function CommitmentTitle({ item, receiptOnly }: { item: FriendCommitment; receiptOnly: boolean }) {
  return <>
    <Badge tone={item.status === 'CONFIRMED' ? 'success' : 'neutral'}>{statusLabels[item.status]}</Badge>
    <T>{sessionTime(item.startsAt)}{!receiptOnly && item.venue ? ' · ' + item.venue : ''}</T>
    {!receiptOnly && item.address && <T type="small">{item.address}</T>}
  </>;
}

function CommitmentNotices({ id, item, receiptOnly, archived, direct, version, showCount }: {
  id: string; item: FriendCommitment; receiptOnly: boolean; archived: boolean; direct: boolean;
  version: number; showCount: boolean;
}) {
  const showAgreement = !receiptOnly && !archived && !direct;
  const showCredit = !receiptOnly && item.experienceFlow && item.mock && !item.creditMode;
  const showDeadline = !receiptOnly && !archived && item.creditMode
    && item.status === 'CONSENT_PENDING' && !item.canDeposit;
  return <>
    {showAgreement && <ActivityAgreement id={id} prepaid={item.prepaid} experienceFlow={item.experienceFlow} />}
    {showCredit && <ActivityCredit id={id} version={version} />}
    {item.prepaid && <T type="small">매칭에서 예치한 노쇼 방지금을 이 약속에 사용해요.</T>}
    {showCount && <T type="small">예치 완료 {item.funded}/{item.minimum}명</T>}
    {showDeadline &&
      <T type="small">{sessionTime(item.deadline)}까지 네 명이 약속 조건에 동의하고 예치를 마쳐야 해요.</T>}
  </>;
}

