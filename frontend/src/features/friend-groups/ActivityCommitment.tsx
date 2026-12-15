import { useMutation, useQuery } from '@tanstack/react-query';
import { useState, type ReactNode } from 'react';
import { z } from 'zod';
import { Badge, Busy, Button, Card, Choice, ErrorText, Field, Row, T } from '@/components/ui';
import { money, sessionTime } from '@/features/experience-programs/contract';
import { rpcOutput } from '@/infrastructure/supabase/rpc';
import { queryClient, useApp } from '@/lib/api';
import { paymentAvailable, paymentStateLabel, pilotPaymentBrowser } from '@/lib/pilot-payment';
import { useFriendGroup, useActivityAgreement, useActivityAgreementWrite, useFriendAction, type FriendActivity } from './api';
import { useFriendCommitment, useFriendCommitmentWrite, useFriendVenues, type FriendCommitment } from './commitment-api';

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
  const [agreed, setAgreed] = useState(false);
  const [verify, setVerify] = useState<'cancel' | 'withdraw'>();
  const [dispute, setDispute] = useState(false);
  const [reason, setReason] = useState('');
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
    {!direct && <>
      <Badge tone={item.status === 'CONFIRMED' ? 'success' : 'neutral'}>{statusLabels[item.status]}</Badge>
      <T>{sessionTime(item.startsAt)}{!receiptOnly && item.venue ? ' · ' + item.venue : ''}</T>
      {!receiptOnly && item.address && <T type="small">{item.address}</T>}
    </>}
    {!receiptOnly && !archived && !direct && <ActivityAgreement id={id} prepaid={item.prepaid} experienceFlow={item.experienceFlow} />}
    {!receiptOnly && item.experienceFlow && item.mock && !item.creditMode && <ActivityCredit id={id} version={version} />}
    {item.prepaid && <T type="small">매칭에서 예치한 노쇼 방지금을 이 약속에 사용해요.</T>}
    {showCount && <T type="small">예치 완료 {item.funded}/{item.minimum}명</T>}
    {!receiptOnly && !archived && item.creditMode && item.status === 'CONSENT_PENDING' && !item.canDeposit &&
      <T type="small">{sessionTime(item.deadline)}까지 네 명이 약속 조건에 동의하고 예치를 마쳐야 해요.</T>}
    {!receiptOnly && canPay && <>
      <T type="small">{sessionTime(item.deadline)}까지 {item.experienceFlow ? '네 명 모두 예치하면 약속이 확정돼요.' : '보증금을 예치하면 내 참가가 확정돼요.'} 체크인하면 {depositName} 전액이 반환돼요.</T>
      {!item.mock && !item.creditMode && <T type="small">활동이 취소되거나 시작 전에 참가를 철회하면 전액 반환돼요. 체크인하지 못한 경우 검토를 요청할 수 있어요.</T>}
      {item.creditMode && <T type="small">사용 가능 {item.balance}C · 예치 {amountLabel}</T>}
      {!canAfford && <T type="small">참가에 필요한 크레딧이 부족해요.</T>}
      <Choice label={amountLabel + (item.creditMode ? ' 크레딧 예치에 동의' : item.mock ? ' 모의 예치에 동의' : ' 카드 예치 및 반환 조건에 동의')}
        active={agreed} onPress={() => setAgreed(!agreed)} />
      <Button label={item.creditMode ? '크레딧 예치' : item.mock ? '내 참가 확정 및 모의 예치' : '카드로 보증금 예치'}
        busy={write.isPending} disabled={!agreed || !canAfford}
        onPress={() => write.mutate({ action: 'deposit', version, agreed, amount: item.amount, mock: item.mock, creditMode: item.creditMode })} />
    </>}
    {!receiptOnly && item.canDeposit && !item.creditMode && !item.mock && paymentEnabled.isFetching && <Busy />}
    {!receiptOnly && item.canDeposit && !item.creditMode && !item.mock && !canPay && !paymentEnabled.isFetching &&
      <T type="small">현재 보증금 결제를 이용할 수 없어요. 파일럿 웹 주소를 브라우저에서 열고 다시 확인해 주세요.</T>}
    {item.deposit && <T type="small">{item.mock && !item.creditMode && !['PAYMENT_FAILED', 'PAYMENT_PENDING', 'UNDER_REVIEW'].includes(item.deposit) ? '모의 ' : ''}
      {paymentStateLabel[item.deposit]} · {amountLabel}</T>}
    {item.creditForfeited && <T type="small">확인된 무단 불참 · {amountLabel} 차감</T>}
    {item.moderationNote && <T type="small">{item.moderationNote}</T>}
    {typeof item.pointsEarned === 'number' && <T type="small">참석 보상 +{item.pointsEarned}{item.creditMode ? 'C' : 'P'}</T>}
    {item.attendance && <T type="small">{item.attendance === 'GPS' ? 'GPS 참석 확인 완료' : '운영자 참석 확인 완료'}</T>}
    {!receiptOnly && item.status === 'CONFIRMED' && item.deposit === 'HELD' && <T type="small">
      체크인 가능 시간 · {sessionTime(item.checkInOpens)}부터 {sessionTime(item.checkInCloses)}까지
    </T>}
    {!receiptOnly && item.canCheckIn && <>
      <T type="small">체크인할 때만 현재 위치를 한 번 확인해요.</T>
      <Button label="GPS 체크인" icon="map-pin" busy={write.isPending}
        onPress={() => write.mutate({ action: 'checkin', version })} />
    </>}
    {item.review === 'OPEN' && <T type="small">이의제기 접수 완료</T>}
    {item.review === 'REFUND' && <T type="small">운영자가 {depositName} 반환을 승인했어요.</T>}
    {item.review === 'REJECTED' && !item.creditMode && <T type="small">운영자 검토 결과 · 반환 사유를 확인하지 못했어요.</T>}
    {item.canDispute && <>
      <Button label={dispute ? '이의제기 닫기' : '체크인 또는 반환 이의제기'} variant="ghost" compact
        onPress={() => setDispute(!dispute)} />
      {dispute && <>
        <Field label="이의제기 사유" value={reason} onChangeText={setReason} multiline maxLength={500} />
        <Button label="이의제기 제출" variant="secondary" disabled={!reason.trim()} busy={write.isPending}
          onPress={() => write.mutate({ action: 'dispute', version, reason: reason.trim() }, { onSuccess: () => setDispute(false) })} />
      </>}
    </>}
    {!receiptOnly && !direct && item.canWithdraw && <Button label={verify === 'withdraw' ? '내 참여 철회 확인' : '내 참여 철회'}
      variant="secondary" busy={write.isPending} onPress={() => verify === 'withdraw'
        ? write.mutate({ action: 'withdraw', version }) : setVerify('withdraw')} />}
    {!receiptOnly && !direct && item.creditMode && item.canCancel && <>
      {item.cancelCount > 0 && <T type="small">약속 취소에 동의한 그룹원 {item.cancelCount}/{item.minimum}명</T>}
      <Button label={item.cancelAgreed ? '약속 취소 동의 철회' : item.cancelCount ? '약속 취소에 동의' : '그룹에 약속 취소 요청'}
        variant="ghost" busy={write.isPending}
        onPress={() => write.mutate({ action: 'cancel', version, agreed: !item.cancelAgreed })} />
    </>}
    {!receiptOnly && !direct && !item.creditMode && item.canCancel && <Button label={verify === 'cancel' ? '약속 취소 확인' : '약속 취소'}
      variant={verify === 'cancel' ? 'danger' : 'ghost'} busy={write.isPending} onPress={() => verify === 'cancel'
        ? write.mutate({ action: 'cancel', version }) : setVerify('cancel')} />}
    <ErrorText error={write.error} />
  </>;
}

const credit = z.object({ canUse: z.boolean(), used: z.boolean(), returned: z.boolean(),
  balance: z.number(), cost: z.number(), finalPrice: z.number(), normalPrice: z.number() }).nullable();

function ActivityCredit({ id, version }: { id: string; version: number }) {
  const uid = useApp((state) => state.uid);
  const queryKey = [uid, 'socialing_activity_credit', id, version];
  const read = useQuery({ queryKey, enabled: Boolean(uid), refetchInterval: 10_000,
    queryFn: () => rpcOutput('socialing_activity_credit', 'status', { id }, credit) });
  const write = useMutation({
    mutationFn: () => rpcOutput('socialing_activity_credit', 'use', { id, version }, credit),
    onSuccess: (item) => {
      queryClient.setQueryData(queryKey, item);
      return queryClient.invalidateQueries({ queryKey: [uid, 'friend_points'] });
    },
  });
  const item = read.data;
  if (!item) return null;
  return <>
    <T type="small">가상 활동 혜택 · {item.cost} 크레딧 적용 시 1인 {money(item.finalPrice)} · 정상가 {money(item.normalPrice)}</T>
    {item.canUse && <Button label={item.cost + ' 크레딧 적용'} variant="secondary"
      disabled={item.balance < item.cost} busy={write.isPending} onPress={() => write.mutate()} />}
    {item.used && <T type="small">{item.returned ? '활동 크레딧 반환 완료' : '활동 크레딧 적용 완료'}</T>}
    <ErrorText error={write.error} />
  </>;
}

function ActivityAgreement({ id, prepaid, experienceFlow }: { id: string; prepaid?: boolean; experienceFlow?: boolean }) {
  const agreement = useActivityAgreement(id);
  const write = useActivityAgreementWrite(id);
  const item = agreement.data;
  if (agreement.error) return <ErrorText error={agreement.error} retry={() => void agreement.refetch()} />;
  if (!item) return null;
  return <>
    <T type="small">활동 참여 의사 {item.count}/{item.required}명{item.count >= item.required ? ' · 의사 확인 완료' : ''}</T>
    {item.canAgree && <>
      <T type="small">{prepaid ? '네 명이 이 약속에 동의하면 확정돼요. 예치금은 이미 준비됐어요.'
        : experienceFlow ? '네 명이 최신 시간과 장소에 동의하면 개인 예치를 시작해요.'
          : '이 시간과 장소로 함께할 의사를 표시해요. 보증금 예치는 아래에서 진행해요.'}</T>
      <Button label={item.agreed ? '활동 참여 의사 철회' : '이 조건으로 참여할게요'}
        variant={item.agreed ? 'ghost' : 'secondary'} busy={write.isPending}
        onPress={() => write.mutate({ version: item.version, agree: !item.agreed })} />
    </>}
    <ErrorText error={write.error} />
  </>;
}
