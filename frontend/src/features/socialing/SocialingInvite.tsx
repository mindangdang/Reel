import { Redirect, router, useLocalSearchParams } from 'expo-router';
import { Brand, Busy, Button, Card, Empty, ErrorText, Heading, NavRow, Screen, T } from '@/components/ui';
import { useApp, useData } from '@/lib/api';
import { useInvitePreview, useSocialingWrite } from './api';
import { inviteToken, seoulTime } from './contract';

export function SocialingWelcome() {
  return <Screen header={false} pageWidth={565}>
    <Brand />
    <Heading title={'친구와 함께,\n새 친구를 만나세요'} subtitle="보드게임, 운동, 전시처럼 하고 싶은 활동을 고르고, 인증한 친구와 팀을 이뤄 새로운 친구를 만나요." />
    <Card>
      <T>친구 연결이 팀 소셜링의 시작이에요. 두 사람의 희망 활동과 일정을 확인한 뒤 서로 맞는 팀을 추천받아요.</T>
      <Button label="친구와 소셜링 시작" onPress={() => router.push({ pathname: '/onboarding', params: { socialingStart: '1' } })} />
      <NavRow title="공개 활동 둘러보기" href="/experiences" icon="compass" push />
      <NavRow title="기존 회원 로그인" href={{ pathname: '/onboarding', params: { socialingStart: '1' } }} icon="log-in" push />
    </Card>
  </Screen>;
}

export function SocialingInvite() {
  const raw = useLocalSearchParams<{ token: string }>().token;
  const parsed = inviteToken.safeParse(raw);
  const token = parsed.success ? parsed.data : undefined;
  const preview = useInvitePreview(token);
  const write = useSocialingWrite();
  const ready = useApp((state) => state.ready);
  const self = useData('self');
  if (write.isSuccess) return <Redirect href="/socialing" />;
  return <Screen header={false} pageWidth={565}>
    <Brand />
    {!ready || (token && preview.isPending) ? <Busy /> : preview.error
      ? <ErrorText error={preview.error} retry={() => void preview.refetch()} />
      : preview.data && token ? <Card>
        <Heading title={preview.data.activity + ' 같이 할래요?'} subtitle="친구가 두 사람과 함께할 소셜링 팀을 찾고 있어요." />
        <T type="small">활동 약 {preview.data.minutes}분 · {seoulTime(preview.data.expiresAt)}까지 수락</T>
        <T>초대를 수락하고 나면 각자 일정과 조건을 선택해요.</T>
        <Button label={self.data?.active ? '초대 수락' : '로그인하고 초대 확인'} busy={write.isPending}
          onPress={() => self.data?.active
            ? write.mutate({ action: 'accept_link', body: { token } })
            : router.push({ pathname: '/onboarding', params: { socialingInvite: token } })} />
        <ErrorText error={write.error} />
      </Card> : <Empty title="사용할 수 없는 초대장이에요" icon="clock">
        <T>친구에게 새 초대 링크를 요청하거나 직접 시작할 수 있어요.</T>
      </Empty>}
    <NavRow href="/socialing-welcome" title="소셜링 알아보기" icon="users" push />
  </Screen>;
}
