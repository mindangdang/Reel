import { useState } from 'react';
import { View } from 'react-native';
import { Avatar } from '@/components/photos';
import { Button, Card, Choice, ErrorText, Heading, NavRow, Row, T, useColors } from '@/components/ui';
import { useFriendWallet } from '@/features/friend-groups/api';
import { useRoundResponse } from './api';
import { purposes, seoulTime, type SocialingRound } from './contract';

export function RoundReview({ data, now }: { data: SocialingRound; now: number }) {
  if (data.outcome === 'MATCHED' || !data.unit) return null;
  if (data.outcome === 'NO_RESPONSE') return <Card>
    <Heading title="응답 기한이 지났어요" subtitle="이번 신청은 종료됐어요. 친구와 일정을 확인한 뒤 다시 신청할 수 있어요." />
  </Card>;
  if (!data.enabled) return <Card>
    <Heading title="지금은 새로운 팀을 추천할 수 없어요" subtitle="잠시 후 소셜링 화면에서 다시 확인해 주세요." />
  </Card>;
  if (!data.eligible || data.outcome === 'UNAVAILABLE') return <Card>
    <Heading title="현재 이 팀으로 추천을 받을 수 없어요" subtitle="함께 신청한 친구와 연결 상태를 확인해 주세요." />
    <NavRow title="친구 연결 확인" href="/settings?section=team" icon="users" push />
  </Card>;
  if (data.outcome === 'REVIEW_REQUIRED' && data.round) return <RematchReview data={data} />;
  if (data.outcome || !data.round || !data.deadline || !data.candidates.length || Date.parse(data.deadline) <= now) {
    return <WaitingReview data={data} now={now} />;
  }
  return <CandidateSelection data={data} />;
}

function RematchReview({ data }: { data: SocialingRound }) {
  const response = useRoundResponse();
  const { available, cost, waitHours, limitUntil } = data.rematch;
  const wallet = useFriendWallet(available);
  const balance = wallet.data?.balance;
  return <Card>
    <Heading title="이번 추천 검토가 끝났어요" subtitle="새 추천을 요청하거나 이번 참여를 종료할 수 있어요." />
    {available ? <>
      <T>두 사람이 동의하면 각자 {cost}C를 사용하고 {waitHours}시간 뒤 다음 추천을 기다려요.</T>
      {balance !== undefined && <T type="small">내 사용 가능 크레딧 · {balance}C</T>}
      {data.partnerRematch && <T type="small" accessibilityLiveRegion="polite">친구가 새 추천에 동의했어요.</T>}
      {data.myRematch && <T type="small" accessibilityLiveRegion="polite">친구의 동의를 기다리고 있어요.</T>}
      <Button label={data.myRematch ? '재탐색 동의 철회' : '새 추천에 동의'} busy={response.isPending}
        disabled={!data.myRematch && balance !== undefined && balance < cost}
        variant="secondary" onPress={() => response.mutate({ action: 'round_rematch', body: {
          id: data.unit, round: data.round, agree: !data.myRematch, cost, waitHours,
        } })} />
    </> : <T>{limitUntil ? seoulTime(limitUntil) + ' 이후 다시 요청할 수 있어요.' : '지금은 새 추천을 요청할 수 없어요.'}</T>}
    <ErrorText error={response.error} />
  </Card>;
}

function WaitingReview({ data, now }: { data: SocialingRound; now: number }) {
  if (data.availableAt && Date.parse(data.availableAt) > now) return <Card>
    <Heading title="새 후보를 기다리는 중이에요" subtitle={seoulTime(data.availableAt) + '부터 다음 라운드에 참여해요.'} />
  </Card>;
  if (!data.outcome && data.deadline && Date.parse(data.deadline) <= now) return <Card>
    <Heading title="추천 결과를 확인하고 있어요" subtitle="응답 기한이 끝났어요. 결과가 준비되면 알려드려요." />
  </Card>;
  return <Card><Heading title="다음 추천을 기다리고 있어요" subtitle={data.outcome === 'UNASSIGNED'
    ? '이번 라운드에서는 그룹이 배정되지 않았어요. 다음 라운드에 자동으로 참여해요.'
    : '조건이 맞는 팀을 모아 다음 라운드에서 보여드려요.'} /></Card>;
}

function CandidateSelection({ data }: { data: SocialingRound }) {
  const [draft, setDraft] = useState<string[]>();
  const response = useRoundResponse();
  const valid = data.candidates.map(({ id }) => id);
  const saved = data.selected.filter((id) => valid.includes(id));
  const selected = (draft ?? saved).filter((id) => valid.includes(id));
  const changed = selected.length !== saved.length || selected.some((id) => !saved.includes(id));
  return <>
    <Heading title="친구와 함께 상대 팀을 골라 보세요" subtitle={seoulTime(data.deadline!) + '까지 제출할 수 있어요.'} />
    <T type="small">최대 세 팀을 고를 수 있어요. 네 사람 모두 서로의 팀을 골라야 만날 수 있어요. 인증 사진은 그룹이 열린 뒤 볼 수 있어요.</T>
    {data.candidates.some((candidate) => candidate.otherTeams) &&
      <T type="small">이번 라운드에서 다른 팀도 이 팀을 검토할 수 있어요.</T>}
    {data.candidates.map((candidate, index) => <CandidateCard key={candidate.id} candidate={candidate} index={index}
      selected={selected.includes(candidate.id)} partnerSelected={data.partnerSelected.includes(candidate.id)}
      onToggle={() => setDraft(selected.includes(candidate.id)
        ? selected.filter((id) => id !== candidate.id) : [...selected, candidate.id])} />)}
    <T type="small" accessibilityLiveRegion="polite">{data.submitted ? changed ? '내 선택에 제출하지 않은 변경이 있어요 · ' : '내 선택 제출 완료 · ' : ''}
      {data.partnerSubmitted ? '친구의 선택 제출 완료' : '친구가 선택을 제출하면 알려드려요.'}</T>
    <Button label={selected.length ? '내 선택 제출' : '이번 후보 모두 거절'} busy={response.isPending}
      disabled={data.submitted && !changed}
      onPress={() => response.mutate({ action: 'round_choices', body: { id: data.unit, round: data.round, choices: selected } },
        { onSuccess: () => setDraft(undefined) })} />
    <ErrorText error={response.error} />
  </>;
}

function CandidateCard({ candidate, index, selected, partnerSelected, onToggle }: {
  candidate: SocialingRound['candidates'][number]; index: number; selected: boolean; partnerSelected: boolean; onToggle: () => void;
}) {
  const [expanded, setExpanded] = useState(false);
  const colors = useColors();
  const [first, ...later] = candidate.windows;
  const common = candidate.commonActivities.length ? candidate.commonActivities : [candidate.activity];
  return <Card>
    <Row style={{ alignItems: 'flex-start', gap: 12 }}>
      {candidate.profiles.map((profile, person) => <View key={person} style={{ flex: 1, minWidth: 0, gap: 5 }}>
        <Avatar path={null} name={profile.name} size={54} />
        <T type="h3">{profile.name}</T>
      </View>)}
    </Row>
    <T>공통 희망 활동 · {common.join(', ')}</T>
    {first && <T type="small">함께 가능한 일정 · {seoulTime(first.start)}–{seoulTime(first.end, false)}</T>}
    <Row style={{ flexWrap: 'wrap' }}>
      <Choice label={selected ? '선택됨' : '이 팀 선택'}
        accessibilityLabel={`후보 ${index + 1} ${candidate.profiles.map((profile) => profile.name).join(', ')} 선택`}
        active={selected} onPress={onToggle} />
      {partnerSelected && <T type="small">친구도 선택했어요</T>}
    </Row>
    <Button label={expanded ? '상세 조건 접기' : '상세 조건 보기'} compact variant="ghost" onPress={() => setExpanded(!expanded)} />
    {expanded && <>
      {candidate.profiles.map((profile, person) => <T key={person} type="small" color={colors.textSecondary}>
        {profile.name} · {profile.age}세 · {profile.region}
      </T>)}
      <T type="small">서울 {candidate.district} · 1인 최대 {candidate.budget.toLocaleString('ko-KR')}원</T>
      {candidate.intro !== '' && <T>{candidate.intro}</T>}
      <T type="small">만남 목적 · {purposes[candidate.purpose]}</T>
      {candidate.activities.length > 0 && <T type="small">상대 팀의 희망 활동 · {candidate.activities.join(', ')}</T>}
      {later.map((slot) => <T type="small" key={slot.start}>{seoulTime(slot.start)}–{seoulTime(slot.end, false)}</T>)}
    </>}
  </Card>;
}
