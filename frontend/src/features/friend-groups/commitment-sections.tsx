import { useMutation, useQuery } from '@tanstack/react-query';
import { z } from 'zod';
import { useState } from 'react';
import { Busy, Button, Choice, ErrorText, Field, T } from '@/components/ui';
import { money, sessionTime } from '@/features/experience-programs/contract';
import { paymentStateLabel } from '@/lib/pilot-payment';
import type { FriendCommitment, useFriendCommitmentWrite } from './commitment-api';
import { rpcOutput } from '@/infrastructure/supabase/rpc';
import { queryClient, useApp } from '@/lib/api';
import { useActivityAgreement, useActivityAgreementWrite } from './api';

type CommitmentWrite = ReturnType<typeof useFriendCommitmentWrite>;

const credit = z.object({ canUse: z.boolean(), used: z.boolean(), returned: z.boolean(),
  balance: z.number(), cost: z.number(), finalPrice: z.number(), normalPrice: z.number() }).nullable();

export function ActivityCredit({ id, version }: { id: string; version: number }) {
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

export function ActivityAgreement({ id, prepaid, experienceFlow }: { id: string; prepaid?: boolean; experienceFlow?: boolean }) {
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

export function DepositSection({ item, receiptOnly, canPay, canAfford, depositName, amountLabel, version, write, paymentFetching }: {
  item: FriendCommitment; receiptOnly: boolean; canPay: boolean; canAfford: boolean;
  depositName: string; amountLabel: string; version: number; write: CommitmentWrite; paymentFetching: boolean;
}) {
  const [agreed, setAgreed] = useState(false);
  const cardDeposit = !receiptOnly && item.canDeposit && !item.creditMode && !item.mock;
  const labels = depositLabels(item);
  return <>
    {!receiptOnly && canPay && <>
      <T type="small">{sessionTime(item.deadline)}까지 {item.experienceFlow ? '네 명 모두 예치하면 약속이 확정돼요.' : '보증금을 예치하면 내 참가가 확정돼요.'} 체크인하면 {depositName} 전액이 반환돼요.</T>
      {!item.mock && !item.creditMode && <T type="small">활동이 취소되거나 시작 전에 참가를 철회하면 전액 반환돼요. 체크인하지 못한 경우 검토를 요청할 수 있어요.</T>}
      {item.creditMode && <T type="small">사용 가능 {item.balance}C · 예치 {amountLabel}</T>}
      {!canAfford && <T type="small">참가에 필요한 크레딧이 부족해요.</T>}
      <Choice label={amountLabel + labels.consent} active={agreed} onPress={() => setAgreed(!agreed)} />
      <Button label={labels.button}
        busy={write.isPending} disabled={!agreed || !canAfford}
        onPress={() => write.mutate({ action: 'deposit', version, agreed, amount: item.amount, mock: item.mock, creditMode: item.creditMode })} />
    </>}
    {cardDeposit && paymentFetching && <Busy />}
    {cardDeposit && !canPay && !paymentFetching &&
      <T type="small">현재 보증금 결제를 이용할 수 없어요. 파일럿 웹 주소를 브라우저에서 열고 다시 확인해 주세요.</T>}
  </>;
}

function depositLabels(item: FriendCommitment) {
  if (item.creditMode) return { consent: ' 크레딧 예치에 동의', button: '크레딧 예치' };
  if (item.mock) return { consent: ' 모의 예치에 동의', button: '내 참가 확정 및 모의 예치' };
  return { consent: ' 카드 예치 및 반환 조건에 동의', button: '카드로 보증금 예치' };
}

export function ReceiptLines({ item, receiptOnly, amountLabel, depositName, version, write }: {
  item: FriendCommitment; receiptOnly: boolean; amountLabel: string; depositName: string;
  version: number; write: CommitmentWrite;
}) {
  return <>
    <ReceiptStatus item={item} amountLabel={amountLabel} />
    <CheckinAndReview item={item} receiptOnly={receiptOnly} depositName={depositName}
      version={version} write={write} />
  </>;
}

function ReceiptStatus({ item, amountLabel }: { item: FriendCommitment; amountLabel: string }) {
  const mockPrefix = item.mock && !item.creditMode && item.deposit
    && !['PAYMENT_FAILED', 'PAYMENT_PENDING', 'UNDER_REVIEW'].includes(item.deposit);
  return <>
    {item.deposit && <T type="small">{mockPrefix ? '모의 ' : ''}
      {paymentStateLabel[item.deposit]} · {amountLabel}</T>}
    {item.creditForfeited && <T type="small">확인된 무단 불참 · {amountLabel} 차감</T>}
    {item.moderationNote && <T type="small">{item.moderationNote}</T>}
    {typeof item.pointsEarned === 'number' && <T type="small">참석 보상 +{item.pointsEarned}C</T>}
    {item.attendance && <T type="small">{item.attendance === 'GPS' ? 'GPS 참석 확인 완료' : '운영자 참석 확인 완료'}</T>}
  </>;
}

function CheckinAndReview({ item, receiptOnly, depositName, version, write }: {
  item: FriendCommitment; receiptOnly: boolean; depositName: string;
  version: number; write: CommitmentWrite;
}) {
  return <>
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
  </>;
}

export function DisputeSection({ item, version, write }: {
  item: FriendCommitment; version: number; write: CommitmentWrite;
}) {
  const [dispute, setDispute] = useState(false);
  const [reason, setReason] = useState('');
  return <>
    {item.canDispute && <>
      <Button label={dispute ? '이의제기 닫기' : '체크인 또는 반환 이의제기'} variant="ghost" compact
        onPress={() => setDispute(!dispute)} />
      {dispute && <>
        <Field label="이의제기 사유" value={reason} onChangeText={setReason} multiline maxLength={500} />
        <Button label="이의제기 제출" variant="secondary" disabled={!reason.trim()} busy={write.isPending}
          onPress={() => write.mutate({ action: 'dispute', version, reason: reason.trim() }, { onSuccess: () => setDispute(false) })} />
      </>}
    </>}
  </>;
}

export function ExitActions({ item, receiptOnly, direct, version, write }: {
  item: FriendCommitment; receiptOnly: boolean; direct: boolean; version: number; write: CommitmentWrite;
}) {
  const [verify, setVerify] = useState<'cancel' | 'withdraw'>();
  const canExit = !receiptOnly && !direct;
  return <>
    {canExit && item.canWithdraw && <Button label={verify === 'withdraw' ? '내 참여 철회 확인' : '내 참여 철회'}
      variant="secondary" busy={write.isPending} onPress={() => verify === 'withdraw'
        ? write.mutate({ action: 'withdraw', version }) : setVerify('withdraw')} />}
    {canExit && item.creditMode && item.canCancel &&
      <CreditCancel item={item} version={version} write={write} />}
    {canExit && !item.creditMode && item.canCancel && <Button label={verify === 'cancel' ? '약속 취소 확인' : '약속 취소'}
      variant={verify === 'cancel' ? 'danger' : 'ghost'} busy={write.isPending} onPress={() => verify === 'cancel'
        ? write.mutate({ action: 'cancel', version }) : setVerify('cancel')} />}
  </>;
}

function CreditCancel({ item, version, write }: {
  item: FriendCommitment; version: number; write: CommitmentWrite;
}) {
  const label = item.cancelAgreed ? '약속 취소 동의 철회'
    : item.cancelCount ? '약속 취소에 동의' : '그룹에 약속 취소 요청';
  return <>
    {item.cancelCount > 0 && <T type="small">약속 취소에 동의한 그룹원 {item.cancelCount}/{item.minimum}명</T>}
    <Button label={label} variant="ghost" busy={write.isPending}
      onPress={() => write.mutate({ action: 'cancel', version, agreed: !item.cancelAgreed })} />
  </>;
}

