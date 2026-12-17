import { Redirect, router, useLocalSearchParams } from 'expo-router';
import { Image, Pressable, View } from 'react-native';
import { Brand, Busy, Button, Card, Empty, ErrorText, Heading, NavRow, Screen, T, useColors } from '@/components/ui';
import { useApp, useData } from '@/lib/api';
import { useInvitePreview, useSocialingWrite } from './api';
import { inviteToken, seoulTime } from './contract';

const loginProviders = [
  { provider: 'google', label: 'Google 간편 로그인' },
  { provider: 'kakao', label: '카카오 간편 로그인' },
  { provider: 'apple', label: 'Apple 간편 로그인' },
] as const;

export function SocialingWelcome() {
  const colors = useColors();
  return <Screen header={false} pageWidth={565}>
    <View style={{ gap: 14, paddingTop: 48, alignItems: 'center' }}>
      <View accessible accessibilityRole="header" accessibilityLabel="Reel">
        <Image source={require('../../../assets/reel/reel.png')} style={{ width: 112, height: 112, borderRadius: 26 }} />
      </View>
      <T color={colors.textSecondary} style={{ textAlign: 'center' }}>
        친구와 함께 가입하고, 새로운 친구를 만나요.
      </T>
    </View>
    <View style={{ gap: 10 }}>
      {loginProviders.map(({ provider, label }) => <Button key={provider} label={label} variant={provider}
        onPress={() => router.push({ pathname: '/onboarding', params: { mode: 'login', provider } })} />)}
    </View>
    <View style={{ gap: 6, alignItems: 'center' }}>
      <Pressable accessibilityRole="link" accessibilityLabel="처음이라면? 회원가입" style={{ minHeight: 44, justifyContent: 'center' }}
        onPress={() => router.push({ pathname: '/onboarding', params: { mode: 'register' } })}>
        <T type="small" color={colors.textSecondary} style={{ textDecorationLine: 'underline' }}>처음이라면? 회원가입</T>
      </Pressable>
      <Pressable accessibilityRole="link" accessibilityLabel="가입 전 앱 둘러보기" style={{ minHeight: 44, justifyContent: 'center' }}
        onPress={() => router.push('/reel-preview')}>
        <T type="small" color={colors.textSecondary} style={{ textDecorationLine: 'underline' }}>가입 전 앱 둘러보기</T>
      </Pressable>
    </View>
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
