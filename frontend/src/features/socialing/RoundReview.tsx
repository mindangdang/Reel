import { useState } from 'react';
import { Button, Card, Choice, ErrorText, Heading, Row, T } from '@/components/ui';
import { useRoundResponse } from './api';
import { purposes, seoulTime, type SocialingRound } from './contract';

export function RoundReview({ data, now }: { data: SocialingRound; now: number }) {
  const [draft, setDraft] = useState<string[]>();
  const response = useRoundResponse();
  if (data.outcome === 'MATCHED' || !data.unit) return null;
  if (data.outcome === 'NO_RESPONSE') {
    return <Card>
      <Heading title="응답 기한이 지났어요" subtitle="이번 신청은 종료됐어요. 친구와 일정을 확인한 뒤 다시 신청할 수 있어요." />
    </Card>;
  }
  if (data.outcome === 'REVIEW_REQUIRED' && data.round) {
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
  if (!data.round || data.outcome || !data.deadline || Date.parse(data.deadline) <= now || !data.candidates.length) {
    const cooling = data.availableAt && Date.parse(data.availableAt) > now;
    return <Card>
      <T type="h3">{cooling ? '새 후보를 기다리는 중이에요' : '다음 추천을 기다리고 있어요'}</T>
      <T>{cooling ? seoulTime(data.availableAt!) + '부터 다음 라운드에 참여해요.'
        : data.outcome === 'UNASSIGNED' ? '이번 라운드에서는 그룹이 배정되지 않았어요. 다음 라운드에 자동으로 참여해요.'
          : '조건이 맞는 팀을 모아 다음 라운드에서 보여드려요.'}</T>
    </Card>;
  }
  const selected = (draft ?? data.selected).filter((id) => data.candidates.some((candidate) => candidate.id === id));
  const body = { id: data.unit, round: data.round };
  return <Card>
    <Heading title="친구와 함께 상대 팀을 골라 보세요" subtitle={seoulTime(data.deadline) + '까지 제출할 수 있어요.'} />
    <T type="small">여러 팀을 고를 수 있어요. 양쪽 팀의 모든 친구가 선택해야 함께 만날 수 있어요.</T>
    {data.candidates.map((candidate, index) => <Card key={candidate.id}>
      <T type="h3">{candidate.activity} · {candidate.profiles.map((profile) => profile.name).join(', ')}</T>
      <T>서울 {candidate.district} · {purposes[candidate.purpose]} · 1인 최대 {candidate.budget.toLocaleString('ko-KR')}원</T>
      {candidate.intro.length > 0 && <T>{candidate.intro}</T>}
      {candidate.profiles.map((profile, person) => <T key={person} type="small">{profile.name} · {profile.age}세 · {profile.region}</T>)}
      {candidate.commonActivities.length > 0 && <T type="small">공통 희망 활동 · {candidate.commonActivities.join(', ')}</T>}
      {candidate.activities.length > 0 && <T type="small">상대 팀의 희망 활동 · {candidate.activities.join(', ')}</T>}
      {candidate.windows.map((slot) => <T type="small" key={slot.start}>{seoulTime(slot.start)}–{seoulTime(slot.end, false)}</T>)}
      {candidate.otherTeams && <T type="small">이번 라운드에서 다른 팀도 이 팀을 검토할 수 있어요.</T>}
      <Row style={{ flexWrap: 'wrap' }}>
        <Choice label={selected.includes(candidate.id) ? '선택됨' : '이 팀 선택'}
          accessibilityLabel={`후보 ${index + 1} ${candidate.profiles.map((profile) => profile.name).join(', ')} 선택`}
          active={selected.includes(candidate.id)} onPress={() => setDraft(selected.includes(candidate.id)
            ? selected.filter((id) => id !== candidate.id) : [...selected, candidate.id])} />
        {data.partnerSelected.includes(candidate.id) && <T type="small">친구도 선택했어요</T>}
      </Row>
    </Card>)}
    <T type="small" accessibilityLiveRegion="polite">{data.submitted ? '내 선택 제출 완료 · ' : ''}
      {data.partnerSubmitted ? '친구의 선택 제출 완료' : '친구가 선택을 제출하면 알려드려요.'}</T>
    <Button label={selected.length ? '내 선택 제출' : '이번 후보 모두 거절'} busy={response.isPending}
      onPress={() => response.mutate({ action: 'round_choices', body: { ...body, choices: selected } },
        { onSuccess: () => setDraft(undefined) })} />
    <ErrorText error={response.error} />
  </Card>;
}
