import { useAuthTransition } from './oauth-flow';
import { router } from 'expo-router';
import { useEffect, useState } from 'react';
import { useColors } from '@/components/ui';
import { useApp, useCommand, useData } from '@/lib/api';
import { deploymentEnvironment } from '@/lib/config';
import { parseAuthMode, parseAuthProvider, type AuthMode, type AuthProvider } from './auth-intent';
import { readAuthIntent } from './oauth';
import {
  onboardingDestination, switchModeParams, type OnboardingParams,
} from './onboarding-destination';
import { SignedOutScreen } from './onboarding-auth-sections';
import {
  ActiveMemberGate, SignupSteps, SupportButton, earlyOnboardingScreen, intentGateScreen,
  type LoadedAuthIntent,
} from './onboarding-sections';
import { usePilotAccess } from './pilot-api';
import { useOnboardingAuth } from './useOnboardingAuth';
import { useTeamOnboarding } from './api';

export type { OnboardingParams } from './onboarding-destination';

/**
 * Onboarding orchestrator: destination/gate decisions live here, while the
 * signed-out auth cards (onboarding-auth-sections), gate/step screens
 * (onboarding-sections), and destination rules (onboarding-destination)
 * are separate same-feature modules. Consent, loaded intent, and auth
 * state stay in this parent so section switches never reset them.
 */
export function OnboardingScreen(params: OnboardingParams) {
  const colors = useColors();
  const uid = useApp((state) => state.uid);
  const mode = parseAuthMode(params.mode);
  const provider = parseAuthProvider(params.provider);
  const { signupDestination, experience, invite, teamDestination, socialing, destination } =
    onboardingDestination(params, uid);
  const ready = useApp((state) => state.ready);
  const self = useData('self');
  const team = useTeamOnboarding(self.data?.active ? uid : null);
  const pilot = usePilotAccess(uid);
  const external = deploymentEnvironment !== 'local';
  const support = <SupportButton external={external} />;
  const request = useCommand();
  const [consent, setConsent] = useState(false);
  const intentPending = useAuthTransition((state) => state.pending);
  const attempt = useAuthTransition((state) => state.revision);
  const session = useApp((state) => state.sessionRevision);
  const sessionId = useApp((state) => state.sessionId);
  const intentKey = session + ':' + attempt;
  const [loadedIntent, setLoadedIntent] = useState<LoadedAuthIntent>(null);
  useEffect(() => {
    if (!uid || intentPending) return;
    let mounted = true;
    void readAuthIntent(uid, sessionId).then((intent) => {
      if (mounted) setLoadedIntent({ key: intentKey, intent });
    });
    return () => { mounted = false; };
  }, [uid, intentPending, intentKey, sessionId]);
  const authIntent = loadedIntent?.key === intentKey ? loadedIntent.intent : null;
  const intentLoaded = !intentPending && loadedIntent?.key === intentKey;
  const auth = useOnboardingAuth(mode, () => setConsent(false));
  const { busy, error, signOut } = auth;
  const switchMode = (next: AuthMode, nextProvider?: AuthProvider) => router.replace({
    pathname: '/onboarding',
    params: switchModeParams(signupDestination, next, nextProvider),
  });

  const early = earlyOnboardingScreen({ ready, uid, self, colors });
  if (early) return early;
  if (self.data?.active && uid && (!external || pilot.data?.consented)) {
    return <ActiveMemberGate destination={destination} teamDestination={teamDestination}
      socialing={socialing} invite={invite} team={team} uid={uid} support={support} signOut={signOut} />;
  }
  const limited = ['RESTRICTED', 'DELETION_REQUESTED'].includes(self.data?.status ?? '');
  const intentGate = intentGateScreen({ uid, self, limited, intentKey, intentLoaded, authIntent,
    busy, error, colors, signOut, setLoadedIntent });
  if (intentGate) return intentGate;
  if (!uid) {
    return <SignedOutScreen mode={mode} provider={provider} experience={experience}
      signupDestination={signupDestination} external={external} auth={auth}
      switchMode={switchMode} oauthError={params.oauthError} support={support} />;
  }
  return <SignupSteps uid={uid} self={self} external={external} limited={limited} pilot={pilot}
    consent={consent} setConsent={setConsent} request={request} error={error} signOut={signOut}
    support={support} identityVerificationId={params.identityVerificationId} />;
}
