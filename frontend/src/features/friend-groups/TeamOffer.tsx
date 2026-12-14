import { useState, type ReactNode } from 'react';
import { useMutation } from '@tanstack/react-query';
import { Badge, Button, Card, Choice, ErrorText, Heading, NavRow, Row, T } from '@/components/ui';
import { money } from '@/features/experience-programs/contract';
import { PartnerChat } from '@/features/socialing/PartnerChat';
import { relationshipIntentLabels, seoulTime, type matchReview, type RelationshipIntent } from '@/features/socialing/contract';
import { rpcOutput } from '@/infrastructure/supabase/rpc';
import { queryClient, useApp } from '@/lib/api';
import { z } from 'zod';
import { ExperiencePlan } from './ExperiencePlan';
import { IntroCard } from './IntroCard';
import { useFriendGroupWrite, type FriendGroup } from './api';

const choices = { ACCEPT: '이번 제안에 동의', REMATCH: '새 팀을 만나고 싶어요' } as const;
type Review = z.infer<typeof matchReview>;

export function TeamOffer({ group, offer, review, context }: {
  group: FriendGroup; offer: string; review: Review; context: ReactNode;
}) {
  const write = useFriendGroupWrite();
  const [showProfiles, setShowProfiles] = useState(false);
  const accepted = group.state === 'ACCEPTED';
  const paid = review.deposit;
  const profiles = review.profiles;
  return <>
    <Card>
      <Badge tone="success" icon="users">2:2 소셜링</Badge>
      <Heading title={paid ? '두 팀이 모두 수락했어요' : accepted ? '상대 팀의 응답을 기다려요' : '넷이서 어떤 활동을 할까요?'}
        subtitle={group.expiresAt && !paid ? seoulTime(group.expiresAt) + ' 응답 마감 · ' + review.teamsAccepted + '/2팀 수락' : undefined} />
      {group.socialing?.match && !paid ? <ExperiencePlan match={group.socialing.match} preview /> : context}
      {profiles.length > 0 && <Button label={showProfiles ? '상대 팀 소개 닫기' : '상대 팀 소개 보기'} variant="secondary"
        onPress={() => setShowProfiles(!showProfiles)} />}
      {showProfiles && profiles.map((person) => <Card key={person.id}>
        <Heading title={person.name} subtitle={person.intent ? relationshipIntentLabels[person.intent as RelationshipIntent] : undefined} />
        <IntroCard person={{ ...person, occupation: null }} />
      </Card>)}
      {paid ? <OfferDeposit offer={offer} info={paid} /> : <>
        <T type="small">두 파트너가 같은 선택을 하면 팀으로 수락하거나 새 팀을 요청할 수 있어요.</T>
        {!accepted && <>
          <Row style={{ flexWrap: 'wrap' }}>
            {(['ACCEPT', 'REMATCH'] as const).map((choice) => <Choice key={choice} label={choices[choice]}
              active={review.choice === choice} onPress={() => {
                if (!write.isPending) write.mutate({ action: 'team_vote', body: { id: offer, choice: review.choice === choice ? null : choice } });
              }} />)}
          </Row>
          <T type="small">파트너 선택 · {review.partnerChoice ? choices[review.partnerChoice] : '응답 대기'}</T>
          <Button label="팀으로 수락" busy={write.isPending} disabled={!review.canAccept}
            onPress={() => write.mutate({ action: 'team_accept', body: { id: offer } })} />
          <Button label="새 상대 팀 요청" variant="secondary" disabled={write.isPending || !review.canRematch}
            onPress={() => write.mutate({ action: 'rematch', body: { id: offer } })} />
          {!review.rematchAvailable && <T type="small">파트너 한 사람이라도 최근 7일 내 재매칭을 요청했다면 새 팀을 다시 요청할 수 없어요.</T>}
        </>}
      </>}
      <Button label={paid ? '참가 취소 및 예치금 반환' : accepted ? '팀 수락 철회' : '이번 제안 종료'}
        variant="ghost" disabled={write.isPending} onPress={() => write.mutate({ action: 'decline', body: { id: offer } })} />
      <ErrorText error={write.error} />
    </Card>
    <PartnerChat unit={review.unit} />
    <NavRow href="/socialing" title="파트너와 매칭 상태 보기" icon="clock" push />
  </>;
}

function OfferDeposit({ offer, info }: { offer: string; info: NonNullable<Review['deposit']> }) {
  const uid = useApp((state) => state.uid);
  const [agreed, setAgreed] = useState(false);
  const hold = useMutation({
    mutationFn: () => rpcOutput('socialing_hold', 'hold', { id: offer, amount: info.amount, agreed }, z.unknown()),
    onSuccess: () => queryClient.invalidateQueries({ queryKey: [uid, 'friend_group', 'status'] }),
  });
  return <>
    <T>예치 완료 {info.funded}/4명 · 내 예치 {info.mine === 'HELD' ? '완료' : '대기'}</T>
    <T type="small">{seoulTime(info.deadline)}까지 한 사람당 {money(info.amount)}을 각각 예치해요. 전원 예치 후 그룹 채팅이 열려요.</T>
    <T type="small">미입금, 약속 합의 실패, 취소 시 전액 반환돼요. 약속 후 GPS 참석을 확인하면 전액 반환돼요.</T>
    {!info.mock ? <T>현재 노쇼 방지금 결제를 이용할 수 없어요.</T> : info.mine === 'UNPAID' && <>
      <Choice label="모의 예치와 반환 조건에 동의" active={agreed} onPress={() => setAgreed(!agreed)} />
      <Button label={money(info.amount) + ' 모의 예치'} disabled={!agreed} busy={hold.isPending} onPress={() => hold.mutate()} />
    </>}
    <ErrorText error={hold.error} />
  </>;
}
