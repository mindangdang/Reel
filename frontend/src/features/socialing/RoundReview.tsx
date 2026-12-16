import { useState } from 'react';
import { Avatar } from '@/components/photos';
import { Button, Card, Choice, ErrorText, Heading, Row, T } from '@/components/ui';
import { useRoundResponse } from './api';
import { purposes, seoulTime, type SocialingRound } from './contract';

export function RoundReview({ data, now }: { data: SocialingRound; now: number }) {
  if (data.outcome === 'MATCHED' || !data.unit) return null;
  if (data.outcome === 'NO_RESPONSE') return <Card>
    <Heading title="응답 기한이 지났어요" subtitle="이번 신청은 종료됐어요. 친구와 일정을 확인한 뒤 다시 신청할 수 있어요." />
  </Card>;
  if (data.outcome === 'REVIEW_REQUIRED' && data.round) return <RematchReview data={data} />;
  if (waitingForCandidates(data, now)) return <WaitingReview data={data} now={now} />;
  return <CandidateSelection data={data} />;
}

function waitingForCandidates(data: SocialingRound, now: number) {
  return !data.round || Boolean(data.outcome) || !data.deadline || Date.parse(data.deadline) <= now || !data.candidates.length;
}

function RematchReview({ data }: { data: SocialingRound }) {
  const response = useRoundResponse();
  const { available, cost, waitHours } = data.rematch;
  return <Card>
    <Heading title="이번 추천 검토가 끝났어요" subtitle="새 추천을 요청하거나 이번 참여를 종료할 수 있어요." />
    {available ? <>
      <T>두 사람이 동의하면 각자 {cost}C를 사용하고 {waitHours}시간 뒤 다음 추천을 기다려요.</T>
      {data.partnerRematch && <T type="small" accessibilityLiveRegion="polite">친구가 새 추천에 동의했어요.</T>}
      {data.myRematch && <T type="small" accessibilityLiveRegion="polite">친구의 동의를 기다리고 있어요.</T>}
      <Button label={data.myRematch ? '재탐색 동의 철회' : '새 추천에 동의'} busy={response.isPending}
        variant="secondary" onPress={() => response.mutate({ action: 'round_rematch', body: {
          id: data.unit, round: data.round, agree: !data.myRematch, cost, waitHours,
        } })} />
    </> : <T>지금은 새 추천을 요청할 수 없어요.</T>}
    <ErrorText error={response.error} />
  </Card>;
}

function WaitingReview({ data, now }: { data: SocialingRound; now: number }) {
  const cooling = Boolean(data.availableAt && Date.parse(data.availableAt) > now);
  return <Card>
    <T type="h3">{cooling ? '새 후보를 기다리는 중이에요' : '다음 추천을 기다리고 있어요'}</T>
    <T>{cooling ? seoulTime(data.availableAt!) + '부터 다음 라운드에 참여해요.'
      : data.outcome === 'UNASSIGNED' ? '이번 라운드에서는 그룹이 배정되지 않았어요. 다음 라운드에 자동으로 참여해요.'
        : '조건이 맞는 팀을 모아 다음 라운드에서 보여드려요.'}</T>
  </Card>;
}

function CandidateSelection({ data }: { data: SocialingRound }) {
  const [draft, setDraft] = useState<string[]>();
  const response = useRoundResponse();
  const selected = (draft ?? data.selected).filter((id) => data.candidates.some((candidate) => candidate.id === id));
  return <Card>
    <Heading title="친구와 함께 상대 팀을 골라 보세요" subtitle={seoulTime(data.deadline!) + '까지 제출할 수 있어요.'} />
    <T type="small">최대 세 팀까지 고를 수 있어요. 양쪽 팀의 네 사람이 모두 같은 팀을 선택해야 만날 수 있어요.</T>
    {data.candidates.map((candidate, index) => <CandidateCard key={candidate.id} candidate={candidate} index={index}
      selected={selected.includes(candidate.id)} partnerSelected={data.partnerSelected.includes(candidate.id)}
      onToggle={() => setDraft(selected.includes(candidate.id)
        ? selected.filter((id) => id !== candidate.id) : [...selected, candidate.id])} />)}
    <T type="small" accessibilityLiveRegion="polite">{data.submitted ? '내 선택 제출 완료 · ' : ''}
      {data.partnerSubmitted ? '친구의 선택 제출 완료' : '친구가 선택을 제출하면 알려드려요.'}</T>
    <Button label={selected.length ? '내 선택 제출' : '이번 후보 모두 거절'} busy={response.isPending}
      onPress={() => response.mutate({ action: 'round_choices', body: { id: data.unit, round: data.round, choices: selected } },
        { onSuccess: () => setDraft(undefined) })} />
    <ErrorText error={response.error} />
  </Card>;
}

function CandidateCard({ candidate, index, selected, partnerSelected, onToggle }: {
  candidate: SocialingRound['candidates'][number]; index: number; selected: boolean; partnerSelected: boolean; onToggle: () => void;
}) {
  const [expanded, setExpanded] = useState(false);
  return <Card>
    <T type="h3">{candidate.activity} 팀</T>
    {candidate.profiles.map((profile, person) => <Row key={person} style={{ gap: 10 }}>
      <Avatar path={null} name={profile.name} size={44} />
      <T>{profile.name} · {profile.age}세 · {profile.region}</T>
    </Row>)}
    {candidate.intro.length > 0 && <T>{candidate.intro}</T>}
    {candidate.commonActivities.length > 0 && <T type="small">공통 희망 활동 · {candidate.commonActivities.join(', ')}</T>}
    <T type="small">서울 {candidate.district} · 1인 최대 {candidate.budget.toLocaleString('ko-KR')}원</T>
    {candidate.windows.slice(0, 1).map((slot) => <T type="small" key={slot.start}>
      함께 가능한 일정 · {seoulTime(slot.start)}–{seoulTime(slot.end, false)}
    </T>)}
    {candidate.windows.length > 1 && <Button label={expanded ? '상세 조건 접기' : '상세 조건 보기'}
      compact variant="ghost" onPress={() => setExpanded(!expanded)} />}
    {expanded && <>
      <T type="small">{purposes[candidate.purpose]} · 희망 활동 {candidate.activities.join(', ') || '없음'}</T>
      {candidate.windows.slice(1).map((slot) => <T type="small" key={slot.start}>{seoulTime(slot.start)}–{seoulTime(slot.end, false)}</T>)}
    </>}
    {candidate.otherTeams && <T type="small">이번 라운드에서 다른 팀도 이 팀을 검토할 수 있어요.</T>}
    <Row style={{ flexWrap: 'wrap' }}>
      <Choice label={selected ? '선택됨' : '이 팀 선택'}
        accessibilityLabel={`후보 ${index + 1} ${candidate.profiles.map((profile) => profile.name).join(', ')} 선택`}
        active={selected} onPress={onToggle} />
      {partnerSelected && <T type="small">친구도 선택했어요</T>}
    </Row>
  </Card>;
}
