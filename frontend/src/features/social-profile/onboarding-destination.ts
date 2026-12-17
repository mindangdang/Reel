import { experienceReturnHref } from '@/features/experience-programs/contract';
import { readPendingFriendInvite } from '@/lib/pending-friend-invite';
import type { AuthMode, AuthProvider } from './auth-intent';
import { resumeDestination } from './oauth';

export type OnboardingParams = { experience?: string; source?: string;
  socialingInvite?: string; socialingStart?: string;
  mode?: 'login' | 'register'; provider?: AuthProvider;
  identityVerificationId?: string; oauthError?: string };

/**
 * Where an active member lands after onboarding: a pending friend-team
 * invite wins, then the experience return href, then a socialing invite /
 * start, then home. Explicit route params override the resumed signup
 * destination saved before the OAuth redirect.
 */
export function onboardingDestination(params: OnboardingParams, uid: string | null) {
  const definedParams = Object.fromEntries(
    Object.entries(params).filter(([, value]) => value !== undefined),
  ) as OnboardingParams;
  const signupDestination = { ...resumeDestination(uid), ...definedParams };
  const experience = experienceReturnHref(signupDestination);
  const invite = signupDestination.socialingInvite;
  const teamInvite = readPendingFriendInvite(uid);
  const teamDestination = teamInvite
    ? { pathname: '/friend-team-invite/[token]' as const, params: { token: teamInvite } } : undefined;
  const socialing = typeof invite === 'string' && /^[a-f0-9]{64}$/.test(invite)
    ? { pathname: '/socialing-invite/[token]' as const, params: { token: invite } }
    : signupDestination.socialingStart === '1' ? '/socialing' as const : undefined;
  const destination = teamDestination ?? experience ?? socialing ?? ('/' as const);
  return { signupDestination, experience, invite, teamDestination, socialing, destination };
}

export type OnboardingDestination = ReturnType<typeof onboardingDestination>;

/** Params for switching login/register mode without losing the destination. */
export function switchModeParams(
  signupDestination: OnboardingDestination['signupDestination'],
  next: AuthMode,
  nextProvider?: AuthProvider,
) {
  return {
    ...(signupDestination.experience ? { experience: signupDestination.experience } : {}),
    ...(signupDestination.source ? { source: signupDestination.source } : {}),
    ...(signupDestination.socialingInvite ? { socialingInvite: signupDestination.socialingInvite } : {}),
    ...(signupDestination.socialingStart ? { socialingStart: signupDestination.socialingStart } : {}),
    mode: next,
    ...(nextProvider ? { provider: nextProvider } : {}),
  };
}
