import { router } from 'expo-router';
import { useState } from 'react';
import { Image } from 'react-native';
import { Button, Card, Heading, Screen, T, useColors } from '@/components/ui';

const preview = [
  { title: '친구와 함께 시작해요', sample: '예시 친구 · 수민', detail: '친구에게 링크를 보내고, 각자 가능한 날짜와 함께하고 싶은 활동을 골라요.' },
  { title: '만나고 싶은 팀을 확인해요', sample: '예시 상대 팀 · 하늘과 지우', detail: '두 팀이 공통으로 고른 카페와 토요일 오후 일정을 보고, 만나고 싶은 팀에 응답해요.' },
  { title: '그룹에서 첫 대화를 나눠요', sample: '수민 · 다 같이 조용한 카페에서 만날까요?', detail: '양쪽 팀이 모두 수락하면 네 사람의 그룹이 열려요.' },
  { title: '함께할 약속을 정해요', sample: '토요일 오후 3시 · 마포구 카페', detail: '갈 수 있는 시간과 장소를 고르고, 그룹원이 확인하면 약속이 확정돼요.' },
] as const;

export default function ReelPreview() {
  const [index, setIndex] = useState(0);
  const colors = useColors();
  const step = preview[index];
  const last = index === preview.length - 1;
  return <Screen back notifications={false} pageWidth={565}>
    <Heading title="가입 전 앱 둘러보기" subtitle="예시로 보는 Reel의 2:2 소셜링" />
    <T type="small" color={colors.textSecondary}>{index + 1} / {preview.length}</T>
    {last && <Image accessible accessibilityLabel="예시 약속 장소인 카페"
      source={require('../../assets/reel/meeting.jpeg')}
      style={{ width: '100%', height: 190, borderRadius: 26 }} />}
    <Card>
      <Heading title={step.title} />
      <T style={{ fontWeight: '700' }}>{step.sample}</T>
      <T color={colors.textSecondary}>{step.detail}</T>
    </Card>
    {last ? <Button label="로그인하고 친구와 시작" onPress={() => router.push('/socialing-welcome')} />
      : <Button label="다음 단계 보기" onPress={() => setIndex(index + 1)} />}
    {index > 0 && <Button label="이전 단계 보기" variant="ghost" onPress={() => setIndex(index - 1)} />}
  </Screen>;
}
