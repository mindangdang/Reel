import { Redirect, router } from 'expo-router';
import { useEffect, useState } from 'react';
import { Linking, Platform, View } from 'react-native';
import { Badge, Brand, Busy, Button, Card, Choice, Empty, ErrorText, Field, Heading, NavRow, Screen, T, useColors } from '@/components/ui';
import { experienceReturnHref } from '@/features/experience-programs/contract';
import { LocationForm } from '@/features/social-profile/ActivityRegion';
import { DemoFaceForm, ProfileForm } from '@/features/social-profile/ProfileForms';
import { useApp, useCommand, useData } from '@/lib/api';
import { appName, configured, deploymentEnvironment, mockMode } from '@/lib/config';
import {
  PENDING_FRIEND_INVITE_KEY, authActionLabel, authHeading, authProviderLabels, authProviders,
  mockAccountLabel, parseAuthMode, parseAuthProvider, pendingFriendInviteToken,
  selectMockLogin, storedFriendInvite, type AuthMode, type AuthProvider,
} from './auth-intent';
import { externalBrowserNeeded, oauthAvailable, oauthProviders, resumeDestination } from './oauth';
import { usePilotAccess } from './pilot-api';
import { PilotFaceForm, PilotIdentity, PilotPolicies } from './PilotSignup';
import { useOnboardingAuth } from './useOnboardingAuth';
import { useTeamOnboarding } from './api';
import { FriendTeam } from './FriendTeam';

export type OnboardingParams = { experience?: string; source?: string;
  socialingInvite?: string; socialingStart?: string; friendTeamInvite?: string;
  mode?: 'login' | 'register'; provider?: AuthProvider;
  identityVerificationId?: string; oauthError?: string };

function readPendingInvite() {
  if (Platform.OS !== 'web' || typeof window === 'undefined') return null;
  try {
    return storedFriendInvite(window.sessionStorage.getItem(PENDING_FRIEND_INVITE_KEY));
  } catch {
    return null;
  }
}

export function OnboardingScreen(params: OnboardingParams) {
  const colors = useColors();
  const uid = useApp((state) => state.uid);
  const mode = parseAuthMode(params.mode);
  const provider = parseAuthProvider(params.provider);
  // Invite tokens are stored so a refresh mid-signup can resume; the invite
  // track clears PENDING_FRIEND_INVITE_KEY when the invite is accepted/rejected.
  const [storedInvite] = useState(readPendingInvite);
  const { friendTeamInvite: paramTeamInvite } = params;
  useEffect(() => {
    const pending = pendingFriendInviteToken({ friendTeamInvite: paramTeamInvite });
    if (!pending || Platform.OS !== 'web' || typeof window === 'undefined') return;
    try {
      window.sessionStorage.setItem(PENDING_FRIEND_INVITE_KEY, pending);
    } catch { /* The URL params still carry the invite for this session. */ }
  }, [paramTeamInvite]);
  const definedParams = Object.fromEntries(
    Object.entries(params).filter(([, value]) => value !== undefined),
  ) as OnboardingParams;
  const signupDestination = { ...resumeDestination(uid), ...(storedInvite ?? {}), ...definedParams };
  const experience = experienceReturnHref(signupDestination);
  const invite = signupDestination.socialingInvite;
  const teamInvite = signupDestination.friendTeamInvite;
  const teamDestination = typeof teamInvite === 'string' && /^[a-f0-9]{64}$/.test(teamInvite)
    ? { pathname: '/friend-team-invite/[token]' as const, params: { token: teamInvite } } : undefined;
  const socialing = typeof invite === 'string' && /^[a-f0-9]{64}$/.test(invite)
    ? { pathname: '/socialing-invite/[token]' as const, params: { token: invite } }
    : signupDestination.socialingStart === '1' ? '/socialing' as const : undefined;
  const destination = teamDestination ?? experience ?? socialing ?? '/';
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
  const [consent, setConsent] = useState(false);
  const auth = useOnboardingAuth(mode, () => setConsent(false));
  const { busy, error, email, setEmail, code, setCode, codeSent, setCodeSent,
    mockAccounts, mockAccountsLoaded, mockRegister, mockLogin, emailCode, oauthLogin, signOut } = auth;
  const publicBrowse = experience ?? '/experiences';
  const switchMode = (next: AuthMode, nextProvider?: AuthProvider) => router.replace({
    pathname: '/onboarding',
    params: {
      ...(signupDestination.experience ? { experience: signupDestination.experience } : {}),
      ...(signupDestination.source ? { source: signupDestination.source } : {}),
      ...(signupDestination.socialingInvite ? { socialingInvite: signupDestination.socialingInvite } : {}),
      ...(signupDestination.socialingStart ? { socialingStart: signupDestination.socialingStart } : {}),
      ...(signupDestination.friendTeamInvite ? { friendTeamInvite: signupDestination.friendTeamInvite } : {}),
      mode: next,
      ...(nextProvider ? { provider: nextProvider } : {}),
    },
  });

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

  if (!uid) {
    const heading = authHeading(mode);
    const mockSelection = provider ? selectMockLogin(mockAccounts, provider) : null;
    const pressMockLogin = (target: AuthProvider) => {
      const selection = selectMockLogin(mockAccounts, target);
      if (selection.kind === 'single') mockLogin(selection.account);
      else switchMode('login', target);
    };
    return <Screen header={false} tabbed={false} pageWidth={565}>
    <View style={{ gap: 14, paddingTop: 2 }}>
      <Brand />
      <Heading title={experience ? '활동을 신청하려면 로그인해 주세요' : heading.title}
        subtitle={experience ? '로그인하거나 가입하면 보던 활동으로 돌아와요.' : heading.subtitle} />
      {mockMode ? <Card>
        <Badge tone="attention" icon="tool">개발 환경</Badge>
        {mode === 'register' ? <>
          <T type="small" color={colors.textSecondary}>가입할 계정을 선택해 주세요. 선택한 수단으로 다음에 다시 로그인할 수 있어요.</T>
          {authProviders.map((target) => <Button key={target} label={authActionLabel('register', target)}
            variant={target === provider ? 'primary' : 'secondary'} busy={busy} disabled={busy}
            onPress={() => mockRegister(target)} />)}
        </> : !mockAccountsLoaded ? <T>저장된 계정을 확인하고 있어요…</T>
          : provider && mockSelection?.kind === 'none' ? <>
            <T type="h3">가입된 계정이 없어요</T>
            <T type="small" color={colors.textSecondary}>
              {authProviderLabels[provider]}로 가입한 계정이 이 기기에 없어요. 회원가입부터 진행해 주세요.
            </T>
            <Button label={`${authProviderLabels[provider]}로 회원가입`} busy={busy} disabled={busy}
              onPress={() => switchMode('register', provider)} />
            {authProviders.filter((target) => target !== provider).map((target) =>
              <Button key={target} label={authActionLabel('login', target)} variant="secondary"
                busy={busy} disabled={busy} onPress={() => pressMockLogin(target)} />)}
          </> : provider && mockSelection?.kind === 'multiple' ? <>
            <T type="h3">로그인할 계정을 선택해 주세요</T>
            {mockSelection.accounts.map((account, index) => <Button key={account.uid}
              label={mockAccountLabel(account, index)} variant="secondary" busy={busy} disabled={busy}
              onPress={() => mockLogin(account)} />)}
          </> : <>
            {authProviders.map((target) => <Button key={target} label={authActionLabel('login', target)}
              variant={target === provider ? 'primary' : 'secondary'} busy={busy} disabled={busy}
              onPress={() => pressMockLogin(target)} />)}
          </>}
      </Card> : external ? <Card>
        <T type="h3">{mode === 'register' ? '가입 수단 선택' : '로그인 수단 선택'}</T>
        {externalBrowserNeeded() ? <T>Safari 또는 Chrome에서 이 주소를 열어 {mode === 'register' ? '가입' : '로그인'}해 주세요.</T>
          : oauthAvailable() ? oauthProviders.map((target) =>
            <Button key={target} label={authActionLabel(mode, target)} variant="secondary" busy={busy}
              onPress={() => oauthLogin(target, { ...signupDestination, mode })} />)
          : <T>이 주소에서는 아직 파일럿 {mode === 'register' ? '가입' : '로그인'}을 시작할 수 없어요.</T>}
        <T type="small">{mode === 'register'
          ? '가입 과정에서 PASS 본인인증을 진행해요.'
          : '가입할 때 사용한 계정으로 로그인해 주세요.'}</T>
      </Card> : <Card>
        <T type="h3">{mode === 'register' ? '이메일로 가입하기' : '이메일로 로그인'}</T>
        <Field label="이메일" value={email} autoCapitalize="none" keyboardType="email-address" autoComplete="email" onChangeText={setEmail} />
        {codeSent && <Field label="이메일 인증 코드" value={code} keyboardType="number-pad" onChangeText={setCode} />}
        <Button label={codeSent ? (mode === 'register' ? '가입하기' : '로그인') : '이메일 코드 받기'} icon="arrow-right" busy={busy} disabled={!email.includes('@') || (codeSent && code.length < 6)} onPress={emailCode} />
        {codeSent && <Button label="다른 이메일 사용" variant="ghost" onPress={() => { setCodeSent(false); setCode(''); }} />}
      </Card>}
      <ErrorText error={error} />
      {mode === 'login'
        ? <Button label="처음이라면? 회원가입" variant="ghost" onPress={() => switchMode('register', provider)} />
        : <Button label="이미 가입했어요? 로그인" variant="ghost" onPress={() => switchMode('login', provider)} />}
      {experience
        ? <Button label="활동 상세로 돌아가기" variant="ghost" onPress={() => router.replace(experience)} />
        : <Button label="가입 전 앱 둘러보기" variant="ghost" icon="compass"
            onPress={() => router.push(publicBrowse)} />}
      {params.oauthError === '1' ? <T accessibilityLiveRegion="polite">로그인을 완료하지 못했어요. 같은 브라우저에서 다시 시작해 주세요.</T> : null}
      {support}
    </View>
  </Screen>;
  }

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
      <ErrorText error={error ?? request.error} />
      {support}
      <Button label="로그아웃" variant="ghost" onPress={signOut} />
    </View>
  </Screen>;
}
