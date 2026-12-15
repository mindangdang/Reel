import { Redirect, router } from 'expo-router';
import { useState } from 'react';
import { Image } from 'expo-image';
import { Linking, View } from 'react-native';
import { cafePhoto } from '@/components/photos';
import { Badge, Brand, Busy, Button, Card, Choice, Empty, ErrorText, Field, Heading, NavRow, Screen, T, useColors } from '@/components/ui';
import { experienceReturnHref } from '@/features/experience-programs/contract';
import { marketReturnHref } from '@/features/market-experiments/contract';
import { LocationForm } from '@/features/social-profile/ActivityRegion';
import { DemoFaceForm, ProfileForm } from '@/features/social-profile/ProfileForms';
import { useApp, useCommand, useData } from '@/lib/api';
import { appName, brandCopy, configured, deploymentEnvironment, mockMode } from '@/lib/config';
import { externalBrowserNeeded, oauthAvailable, oauthLabels, oauthProviders, resumeDestination } from './oauth';
import { usePilotAccess } from './pilot-api';
import { PilotFaceForm, PilotIdentity, PilotPolicies } from './PilotSignup';
import { useOnboardingAuth } from './useOnboardingAuth';
import { useTeamOnboarding } from './api';
import { FriendTeam } from './FriendTeam';
import { SignupSource } from './SignupSource';

export type OnboardingParams = { market?: string; experience?: string; source?: string; region?: string;
  activity?: string; slot?: string; socialingInvite?: string; socialingStart?: string; friendTeamInvite?: string;
  identityVerificationId?: string; oauthError?: string };

export function OnboardingScreen(params: OnboardingParams) {
  const colors = useColors();
  const uid = useApp((state) => state.uid);
  const signupDestination = { ...resumeDestination(uid), ...params };
  const experience = experienceReturnHref(signupDestination);
  const market = marketReturnHref(signupDestination);
  const invite = signupDestination.socialingInvite;
  const teamInvite = signupDestination.friendTeamInvite;
  const teamDestination = typeof teamInvite === 'string' && /^[a-f0-9]{64}$/.test(teamInvite)
    ? { pathname: '/friend-team-invite/[token]' as const, params: { token: teamInvite } } : undefined;
  const socialing = typeof invite === 'string' && /^[a-f0-9]{64}$/.test(invite)
    ? { pathname: '/socialing-invite/[token]' as const, params: { token: invite } }
    : signupDestination.socialingStart === '1' ? '/socialing' as const : undefined;
  const destination = teamDestination ?? experience ?? market ?? socialing ?? '/';
  const ready = useApp((state) => state.ready);
  const self = useData('self');
  const team = useTeamOnboarding(self.data?.active ? uid : null);
  const pilot = usePilotAccess(uid);
  const external = deploymentEnvironment !== 'local';
  const supportUrl = process.env.EXPO_PUBLIC_PILOT_SUPPORT_URL;
  const support = external && supportUrl?.startsWith('https://')
    ? <Button label="가입·신고·개인정보 문의" variant="ghost" onPress={() => void Linking.openURL(supportUrl)} />
    : null;
  const request = useCommand();
  const [started, setStarted] = useState(Boolean(experience || socialing || teamDestination || params.oauthError === '1'));
  const [consent, setConsent] = useState(false);
  const auth = useOnboardingAuth(() => setConsent(false));
  const { busy, error, email, setEmail, code, setCode, codeSent, setCodeSent,
    openNew, emailCode, oauthLogin, signOut } = auth;
  const publicBrowse = experience ?? market ?? '/experiences';

  if (!ready || (uid && self.isPending)) return <Screen header={false}><Busy /></Screen>;
  if (!configured) return <Screen header={false}><Empty title="서버 연결 설정이 필요해요" icon="wifi-off">
    <T color={colors.textSecondary}>로컬 Supabase와 앱 환경 설정을 확인한 뒤 앱을 다시 실행해 주세요.</T>
  </Empty></Screen>;
  if (self.error) return <Screen header={false}><ErrorText error={self.error} retry={() => void self.refetch()} /></Screen>;
  if (self.data?.active && uid && (!external || pilot.data?.consented)) {
    if (teamDestination || (socialing && typeof invite === 'string')) return <Redirect href={destination} />;
    if (team.isPending) return <Screen header={false}><Busy /></Screen>;
    if (team.error) return <Screen header={false}><ErrorText error={team.error} retry={() => void team.refetch()} /></Screen>;
    if (team.data?.enabled && !team.data.complete) return <Screen header={false} pageWidth={565}>
      <Brand />
      <FriendTeam key={uid} uid={uid} />
      <NavRow title="친구를 기다리는 동안 관심 활동 준비" href="/profile-edit" icon="edit-3" push />
      <NavRow title="개인정보 및 안전" href="/settings?section=privacy" icon="shield" push />
      <NavRow title="고객지원" href="/settings?section=support" icon="help-circle" push />
      <NavRow title="탈퇴 및 개인정보 삭제" href="/settings?section=delete" icon="trash-2" push />
      {support}
      <Button label="로그아웃" variant="ghost" onPress={signOut} />
    </Screen>;
    return <Redirect href={team.data?.enabled && destination === '/' ? '/socialing' : destination} />;
  }
  const limited = ['RESTRICTED', 'DELETION_REQUESTED'].includes(self.data?.status ?? '');

  if (!uid) return <Screen header={false} tabbed={false} pageWidth={565}
    dock={!started ? <Button label="계속하기" icon="arrow-right" onPress={() => setStarted(true)} /> : undefined}>
    <View style={{ gap: 14, paddingTop: 2 }}>
      <Brand />
      {!started ? <>
        <Image source={cafePhoto} contentFit="cover" contentPosition="center" style={{ height: 126, width: '100%', borderRadius: 15 }}
          accessibilityLabel="카페에서 모인 동네 친구들" />
        <Heading title={brandCopy.welcomeTitle} subtitle={brandCopy.welcomeDescription} />
        <NavRow title="친구와 함께하는 소셜링" href="/socialing-welcome" icon="users" push />
        <Button label="가입 전 동네 활동 둘러보기" variant="secondary" icon="compass"
          onPress={() => router.push(publicBrowse)} />
        <ErrorText error={error} />
      </> : <>
      <Heading title={experience ? '활동을 신청하려면 로그인해 주세요' : `${appName} 시작하기`}
        subtitle={experience ? '로그인하거나 가입하면 보던 활동으로 돌아와요.' : undefined} />
      {mockMode ? <Card>
        <Badge tone="attention" icon="tool">개발 환경</Badge>
        <Button label="새 테스트 계정 가입" variant="secondary" icon="user-plus" disabled={busy} onPress={openNew} />
      </Card> : external ? <Card>
        <T type="h3">로그인 수단 선택</T>
        {externalBrowserNeeded() ? <T>Safari 또는 Chrome에서 이 주소를 열어 로그인해 주세요.</T>
          : oauthAvailable() ? oauthProviders.map((provider) =>
            <Button key={provider} label={oauthLabels[provider] + '로 계속'} variant="secondary" busy={busy}
              onPress={() => oauthLogin(provider, params)} />)
          : <T>이 주소에서는 아직 파일럿 로그인을 시작할 수 없어요.</T>}
        <T type="small">로그인 후 가입 과정에서 PASS 본인인증을 진행해요.</T>
      </Card> : <Card>
        <T type="h3">이메일로 시작하기</T>
        <Field label="이메일" value={email} autoCapitalize="none" keyboardType="email-address" autoComplete="email" onChangeText={setEmail} />
        {codeSent && <Field label="이메일 인증 코드" value={code} keyboardType="number-pad" onChangeText={setCode} />}
        <Button label={codeSent ? '로그인' : '이메일 코드 받기'} icon="arrow-right" busy={busy} disabled={!email.includes('@') || (codeSent && code.length < 6)} onPress={emailCode} />
        {codeSent && <Button label="다른 이메일 사용" variant="ghost" onPress={() => { setCodeSent(false); setCode(''); }} />}
      </Card>}
      <ErrorText error={error} />
      {(experience && !mockMode
        ? <Button label="활동 상세로 돌아가기" variant="ghost" onPress={() => router.replace(experience)} />
        : <Button label="시작 화면으로 돌아가기" variant="ghost" onPress={() => setStarted(false)} />)}
      </>}
      {params.oauthError === '1' ? <T accessibilityLiveRegion="polite">로그인을 완료하지 못했어요. 같은 브라우저에서 다시 시작해 주세요.</T> : null}
      {support}
    </View>
  </Screen>;

  const state = self.data;
  if (!state) return <Screen header={false}><Busy /></Screen>;
  if (external && !limited && !pilot.data) return <Screen header={false} pageWidth={565}>
    {pilot.isFetching ? <Busy /> : pilot.error ? <ErrorText error={pilot.error} retry={() => void pilot.refetch()} />
      : <Empty title="파일럿 접속 주소를 확인해 주세요" icon="lock" />}
    {support}
    <Button label="로그아웃" variant="ghost" onPress={signOut} />
  </Screen>;
  const totalSteps = 5;
  const step = !state.terms || external && !pilot.data?.consented ? 1 : !state.identity ? 2 : !state.face ? 3 : !state.region ? 4 : 5;
  return <Screen header={false} pageWidth={565}>
    <View style={{ paddingTop: 18, gap: 16 }}>
      <Brand />
      <Heading title={limited ? '계정 상태' : `${appName} 가입`} subtitle={limited ? undefined : `가입 단계 ${step} / ${totalSteps}`} />
      {limited ? <Empty title={state.status === 'RESTRICTED' ? '이용이 제한된 계정이에요' : '개인정보 삭제 요청을 접수했어요'} icon="lock" /> :
        external && pilot.data && !pilot.data.consented ? <PilotPolicies uid={uid} status={pilot.data} /> :
        !state.terms ? <Card>
          <T type="h3">이용 조건 및 개인정보 안내</T>
          <T color={colors.textSecondary}>만 19세 이상부터 이용할 수 있어요. 본인 및 얼굴 인증이 필요하며 집 주소와 정확한 위치는 상대방에게 공개되지 않아요.</T>
          <Choice label="이용 조건과 개인정보 안내에 동의" active={consent} icon="check" onPress={() => setConsent(!consent)} />
          <Button label="동의하고 계속" disabled={!consent} busy={request.isPending} onPress={() => request.mutate({ action: 'terms' })} />
        </Card> : !state.identity ? mockMode ? <Card>
          <T type="h3">PASS 휴대폰 본인인증</T>
          <T color={colors.textSecondary}>인증된 생년월일을 사용하며 직접 수정할 수 없어요.</T>
          <Button label="테스트 PASS 인증" icon="shield" busy={request.isPending}
            onPress={() => request.mutate({ action: 'mock_identity' })} />
        </Card> : <PilotIdentity uid={uid} enabled={Boolean(pilot.data?.identity)} returned={params.identityVerificationId} /> : !state.face ? mockMode ? <DemoFaceForm /> : <PilotFaceForm uid={uid} /> : !state.region ? <>
          <Heading title="활동지역 설정" />
          <LocationForm key={state.id} saving={request.isPending}
            onChoose={(position) => request.mutate({ action: 'set_location', body: position })} />
        </> : <ProfileForm key={state.id} self={state} compactSignup />}
      {!limited && <SignupSource key={'signup-source:' + uid} invited={Boolean(teamDestination || invite)} />}
      <ErrorText error={error ?? request.error} />
      {support}
      <Button label="로그아웃" variant="ghost" onPress={signOut} />
    </View>
  </Screen>;
}
