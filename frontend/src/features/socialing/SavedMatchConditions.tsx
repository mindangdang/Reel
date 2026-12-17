import { useState } from 'react';
import { Button, Card, T } from '@/components/ui';
import { activities, formats, relationshipIntentLabels, seoulTime, type SocialingUnit } from './contract';

export function SavedMatchConditions({ conditions }: { conditions: NonNullable<SocialingUnit['myConditions']> }) {
  const [open, setOpen] = useState(false);
  return <Card>
    <Button label={open ? '내가 제출한 조건 접기' : '내가 제출한 조건 보기'} variant="secondary" onPress={() => setOpen(!open)} />
    {open && <>
      <T>희망 활동 · {conditions.activities.map((item) => activities[item as keyof typeof activities] ?? item).join(', ')}</T>
      {conditions.openToNew && <T>새로운 활동도 해 보고 싶어요</T>}
      <T>1인 최대 활동비 · {conditions.budget.toLocaleString('ko-KR')}원</T>
      {conditions.relationshipIntent && <T>{relationshipIntentLabels[conditions.relationshipIntent]}</T>}
      <T>팀 구성 · {conditions.formats.map((format) => formats[format]).join(', ')}</T>
      <T>만날 구성원 · {conditions.genders.join(', ')}</T>
      <T>기본 정보와 인증 사진 공개 · {conditions.consent ? '동의' : '동의하지 않음'}</T>
      {conditions.windows.map(({ start, end }) => <T key={start + end}>{seoulTime(start)}–{seoulTime(end, false)}</T>)}
    </>}
  </Card>;
}
