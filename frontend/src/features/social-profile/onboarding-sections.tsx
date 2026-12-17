import { useApp } from '@/lib/api';
import { Redirect } from 'expo-router';
import type { Dispatch, ReactNode, SetStateAction } from 'react';
import { Linking, View } from 'react-native';
import {
  Brand, Busy, Button, Card, Choice, Empty, ErrorText, Heading, NavRow, Screen, T, useColors,
} from '@/components/ui';
import { LocationForm } from '@/features/social-profile/ActivityRegion';
import { DemoFaceForm, ProfileForm } from '@/features/social-profile/ProfileForms';
import type { useCommand, useData } from '@/lib/api';
import { appName, configErrors, configured, mockMode } from '@/lib/config';
import { intentGate, type RecordedAuthIntent } from './auth-intent';
import { confirmRegistrationIntent } from './oauth';
import type { OnboardingDestination } from './onboarding-destination';
import type { usePilotAccess } from './pilot-api';
import { PilotFaceForm, PilotIdentity, PilotPolicies } from './PilotSignup';
import type { useTeamOnboarding } from './api';
import { FriendTeam } from './FriendTeam';

type SelfQuery = ReturnType<typeof useData<'self'>>;
type SelfState = NonNullable<SelfQuery['data']>;
type Pilot = ReturnType<typeof usePilotAccess>;
type Team = ReturnType<typeof useTeamOnboarding>;
type Request = ReturnType<typeof useCommand>;
type Colors = ReturnType<typeof useColors>;
export type LoadedAuthIntent = { key: string; intent: RecordedAuthIntent | null } | null;

/** Pilot support contact, shown on external deployments when configured. */
export function SupportButton({ external }: { external: boolean }) {
  const supportUrl = process.env.EXPO_PUBLIC_PILOT_SUPPORT_URL;
  return external && supportUrl?.startsWith('https://')
    ? <Button label="가입·신고·개인정보 문의" variant="ghost" onPress={() => void Linking.openURL(supportUrl)} />
    : null;
}

/** Loading / misconfiguration / self-query error screens, or null to proceed. */
export function earlyOnboardingScreen({ ready, uid, self, colors }: {
  ready: boolean; uid: string | null; self: SelfQuery; colors: Colors;
}): ReactNode | null {
  if (!ready || (uid && self.isPending)) return <Screen header={false}><Busy /></Screen>;
  if (!configured) return <Screen header={false}><Empty title="서버 연결 설정이 필요해요" icon="wifi-off">
    <T color={colors.textSecondary}>앱 환경 설정을 확인한 뒤 다시 실행해 주세요.{configErrors.length ? ` (${configErrors.join(', ')})` : ''}</T>
  </Empty></Screen>;
  if (self.error) return <Screen header={false}><ErrorText error={self.error} retry={() => void self.refetch()} /></Screen>;
  return null;
}

/** Active member: redirect to the destination, or finish friend-team setup. */
export function ActiveMemberGate({ destination, teamDestination, socialing, invite,
  team, uid, support, signOut }: {
  destination: OnboardingDestination['destination'];
  teamDestination: OnboardingDestination['teamDestination'];
  socialing: OnboardingDestination['socialing'];
  invite: OnboardingDestination['invite'];
  team: Team; uid: string; support: ReactNode; signOut: () => void;
}) {
  if (teamDestination || (socialing && typeof invite === 'string')) return <Redirect href={destination} />;
  if (team.isPending) return <Screen header={false}><Busy /></Screen>;
  if (team.error) return <Screen header={false}><ErrorText error={team.error} retry={() => void team.refetch()} /></Screen>;
  if (team.data?.enabled && !team.data.complete && !team.data.setupFinished) return <Screen header={false} pageWidth={565}>
    <Brand />
    <FriendTeam key={uid} uid={uid} />
    <NavRow title="친구를 기다리는 동안 관심 활동 준비" href="/profile-edit" icon="edit-3" push />
    <NavRow title="개인정보 및 안전" href="/settings?section=privacy" icon="shield" push />
    <NavRow title="고객지원" href="/settings?section=support" icon="help-circle" push />
    <NavRow title="탈퇴 및 개인정보 삭제" href="/settings?section=delete" icon="trash-2" push />
    {support}
    <Button label="로그아웃" variant="ghost" onPress={signOut} />
  </Screen>;
  return <Redirect href={destination} />;
}

/**
 * Login-intent first-time OAuth identity: membership must not start
 * silently. Wait for the recorded intent, then require an explicit
 * registration confirmation before any onboarding step. Null to proceed.
 */
export function intentGateScreen({ uid, self, limited, intentKey, intentLoaded, authIntent,
  busy, error, colors, signOut, setLoadedIntent }: {
  uid: string | null; self: SelfQuery; limited: boolean;
  intentKey: string; intentLoaded: boolean; authIntent: RecordedAuthIntent | null;
  busy: boolean; error: unknown; colors: Colors; signOut: () => void;
  setLoadedIntent: Dispatch<SetStateAction<LoadedAuthIntent>>;
}): ReactNode | null {
  if (uid && self.data && !self.data.active && !self.data.terms && !limited && !mockMode) {
    if (!intentLoaded) return <Screen header={false}><Busy /></Screen>;
    if (intentGate({
      intentMode: authIntent?.mode ?? null,
      isMember: false,
      registrationConfirmed: authIntent?.registrationConfirmed === true,
    }) === 'confirm-registration') {
      return <Screen header={false} pageWidth={565}>
        <Brand />
        <Card>
          <T type="h3">가입된 계정이 없어요</T>
          <T color={colors.textSecondary}>이 로그인 수단으로 가입된 Reel 계정이 없어요. 회원가입으로 계속하면 본인인증부터 진행해요.</T>
          <Button label="회원가입으로 계속" busy={busy} onPress={() => {
            const { sessionId, sessionRevision } = useApp.getState();
            void confirmRegistrationIntent(uid, sessionId).then((intent) => {
              if (useApp.getState().sessionRevision === sessionRevision) setLoadedIntent({ key: intentKey, intent });
            });
          }} />
          <Button label="로그아웃" variant="ghost" busy={busy} onPress={signOut} />
        </Card>
        <ErrorText error={error} />
      </Screen>;
    }
  }
  return null;
}

function signupStep(state: SelfState, external: boolean, pilotConsented: boolean | undefined) {
  return !state.terms || external && !pilotConsented ? 1 : !state.identity ? 2 : !state.face ? 3 : !state.region ? 4 : 5;
}

/** Signed-in signup steps (terms/identity/face/region/profile). */
export function SignupSteps({ uid, self, external, limited, pilot, consent, setConsent,
  request, error, signOut, support, identityVerificationId }: {
  uid: string; self: SelfQuery; external: boolean; limited: boolean; pilot: Pilot;
  consent: boolean; setConsent: Dispatch<SetStateAction<boolean>>;
  request: Request; error: unknown; signOut: () => void; support: ReactNode;
  identityVerificationId?: string;
}) {
  const state = self.data;
  if (!state) return <Screen header={false}><Busy /></Screen>;
  if (external && !limited && !pilot.data) return <Screen header={false} pageWidth={565}>
    {pilot.isFetching ? <Busy /> : pilot.error ? <ErrorText error={pilot.error} retry={() => void pilot.refetch()} />
      : <Empty title="파일럿 접속 주소를 확인해 주세요" icon="lock" />}
    {support}
    <Button label="로그아웃" variant="ghost" onPress={signOut} />
  </Screen>;
  const totalSteps = 5;
  const step = signupStep(state, external, pilot.data?.consented);
  return <Screen header={false} pageWidth={565}>
    <View style={{ paddingTop: 18, gap: 16 }}>
      <Brand />
      <Heading title={limited ? '계정 상태' : `${appName} 가입`} subtitle={limited ? undefined : `가입 단계 ${step} / ${totalSteps}`} />
      <SignupStepBody state={state} limited={limited} external={external} pilot={pilot} uid={uid}
        consent={consent} setConsent={setConsent} request={request}
        identityVerificationId={identityVerificationId} />
      <ErrorText error={error ?? request.error} />
      {support}
      <Button label="로그아웃" variant="ghost" onPress={signOut} />
    </View>
  </Screen>;
}

function SignupStepBody({ state, limited, external, pilot, uid, consent, setConsent,
  request, identityVerificationId }: {
  state: SelfState; limited: boolean; external: boolean; pilot: Pilot; uid: string;
  consent: boolean; setConsent: Dispatch<SetStateAction<boolean>>;
  request: Request; identityVerificationId?: string;
}) {
  const colors = useColors();
  return limited ? <Empty title={state.status === 'RESTRICTED' ? '이용이 제한된 계정이에요' : '개인정보 삭제 요청을 접수했어요'} icon="lock" /> :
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
    </Card> : <PilotIdentity uid={uid} enabled={Boolean(pilot.data?.identity)} returned={identityVerificationId} /> : !state.face ? mockMode ? <DemoFaceForm /> : <PilotFaceForm uid={uid} /> : !state.region ? <>
      <Heading title="활동지역 설정" />
      <LocationForm key={state.id} saving={request.isPending}
        onChoose={(position) => request.mutate({ action: 'set_location', body: position })} />
    </> : <ProfileForm key={state.id} self={state} compactSignup />;
}
