import { router } from 'expo-router';
import type { ReactNode } from 'react';
import { View } from 'react-native';
import { Brand, Button, Card, ErrorText, Field, Heading, Screen, T, useColors } from '@/components/ui';
import { mockMode } from '@/lib/config';
import {
  authActionLabel, authHeading, authProviderLabels, authProviders,
  mockAccountLabel, selectMockLogin, type AuthMode, type AuthProvider,
} from './auth-intent';
import { externalBrowserNeeded, oauthAvailable, oauthProviders } from './oauth';
import type { OnboardingDestination } from './onboarding-destination';
import type { useOnboardingAuth } from './useOnboardingAuth';

type Auth = ReturnType<typeof useOnboardingAuth>;
type SwitchMode = (next: AuthMode, nextProvider?: AuthProvider) => void;

/** Signed-out login/register screen; state stays in OnboardingScreen. */
export function SignedOutScreen({ mode, provider, experience, signupDestination, external,
  auth, switchMode, oauthError, support }: {
  mode: AuthMode; provider: AuthProvider | undefined;
  experience: OnboardingDestination['experience'];
  signupDestination: OnboardingDestination['signupDestination'];
  external: boolean; auth: Auth; switchMode: SwitchMode;
  oauthError?: string; support: ReactNode;
}) {
  const heading = authHeading(mode);
  const publicBrowse = experience ?? '/reel-preview';
  return <Screen header={false} tabbed={false} pageWidth={565}>
    <View style={{ gap: 14, paddingTop: 2 }}>
      <Brand />
      {(experience || mode === 'register') &&
        <Heading title={experience ? '활동을 신청하려면 로그인해 주세요' : heading.title} />}
      {mockMode ? <MockAuthCard mode={mode} provider={provider} auth={auth} switchMode={switchMode} />
        : external ? <ExternalAuthCard mode={mode} signupDestination={signupDestination} auth={auth} />
        : <EmailAuthCard mode={mode} auth={auth} />}
      <ErrorText error={auth.error} />
      {mode === 'login'
        ? <Button label="처음이라면? 회원가입" variant="ghost" onPress={() => switchMode('register', provider)} />
        : <Button label="이미 가입했어요? 로그인" variant="ghost" onPress={() => switchMode('login', provider)} />}
      {experience
        ? <Button label="활동 상세로 돌아가기" variant="ghost" onPress={() => router.replace(experience)} />
        : <Button label="가입 전 앱 둘러보기" variant="ghost" icon="compass"
            onPress={() => router.push(publicBrowse)} />}
      {oauthError === '1' ? <T accessibilityLiveRegion="polite">로그인을 완료하지 못했어요. 같은 브라우저에서 다시 시작해 주세요.</T> : null}
      {support}
    </View>
  </Screen>;
}

function MockAuthCard({ mode, provider, auth, switchMode }: {
  mode: AuthMode; provider: AuthProvider | undefined; auth: Auth; switchMode: SwitchMode;
}) {
  const colors = useColors();
  const { busy, mockAccounts, mockAccountsLoaded, mockRegister, mockLogin } = auth;
  const mockSelection = provider ? selectMockLogin(mockAccounts, provider) : null;
  const pressMockLogin = (target: AuthProvider) => {
    const selection = selectMockLogin(mockAccounts, target);
    if (selection.kind === 'single') mockLogin(selection.account);
    else switchMode('login', target);
  };
  return <Card>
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
  </Card>;
}

function ExternalAuthCard({ mode, signupDestination, auth }: {
  mode: AuthMode; signupDestination: OnboardingDestination['signupDestination']; auth: Auth;
}) {
  const { busy, oauthLogin } = auth;
  return <Card>
    {externalBrowserNeeded() ? <T>Safari 또는 Chrome에서 이 주소를 열어 {mode === 'register' ? '가입' : '로그인'}해 주세요.</T>
      : oauthAvailable() ? oauthProviders.map((target) =>
        <Button key={target} label={authActionLabel(mode, target)} variant="secondary" busy={busy}
          onPress={() => oauthLogin(target, { ...signupDestination, mode })} />)
      : <T>이 주소에서는 아직 파일럿 {mode === 'register' ? '가입' : '로그인'}을 시작할 수 없어요.</T>}
    {mode === 'register' &&
      <T type="small">가입 과정에서 PASS 본인인증을 진행해요.</T>}
  </Card>;
}

function EmailAuthCard({ mode, auth }: { mode: AuthMode; auth: Auth }) {
  const { busy, email, setEmail, code, setCode, codeSent, setCodeSent, emailCode } = auth;
  return <Card>
    <T type="h3">{mode === 'register' ? '이메일로 가입하기' : '이메일로 로그인'}</T>
    <Field label="이메일" value={email} autoCapitalize="none" keyboardType="email-address" autoComplete="email" onChangeText={setEmail} />
    {codeSent && <Field label="이메일 인증 코드" value={code} keyboardType="number-pad" onChangeText={setCode} />}
    <Button label={codeSent ? (mode === 'register' ? '가입하기' : '로그인') : '이메일 코드 받기'} icon="arrow-right" busy={busy} disabled={!email.includes('@') || (codeSent && code.length < 6)} onPress={emailCode} />
    {codeSent && <Button label="다른 이메일 사용" variant="ghost" onPress={() => { setCodeSent(false); setCode(''); }} />}
  </Card>;
}
