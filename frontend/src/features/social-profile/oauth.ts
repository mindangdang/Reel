import { Platform } from 'react-native';
import { supabase } from '@/lib/api';
import { availableOAuthProviders, type AuthPlatform } from '@/lib/auth-config';
import { authConfig, pilotOrigin } from '@/lib/config';
import { reportBrowserFailure } from '@/lib/monitoring';
import { parseAuthMode, type AuthMode, type AuthProvider } from './auth-intent';
import {
  exchangeWithIntent, oauthFlowKey, safeDestination, type OAuthResult, type ReturnParams,
} from './oauth-flow';
import {
  finishNativeOAuth, startNativeApple, startNativeBrowserOAuth, startNativeGoogle,
} from './oauth-native';

export { clearAuthIntent, confirmRegistrationIntent, readAuthIntent } from './oauth-flow';
export { isAuthCancelled } from './oauth-native';

/**
 * Production OAuth adapters behind the existing onboarding screen.
 *
 * - Web: hosted pilot-origin redirect flow (unchanged contract).
 * - Google iOS/Android: native SDK ID token -> Supabase signInWithIdToken.
 *   The token audience is the web client ID (plus the iOS client ID on
 *   iOS); both must be registered in the Supabase Google provider. The
 *   native SDK does not expose a nonce, so iOS may require Supabase's
 *   documented "skip nonce check" toggle (owner decision, see
 *   docs/PROVIDER_SETUP.md).
 * - Apple iOS: native sheet with a hashed nonce -> signInWithIdToken.
 * - Kakao (and Apple on Android): Supabase built-in provider in the system
 *   browser with PKCE and a dongnefriend://auth-callback return. Kakao
 *   email is optional and is never used as an account-linking key.
 *
 * Native adapters live in oauth-native.ts; persisted flow/intent state in
 * oauth-flow.ts. Every successful flow records the login/register intent
 * bound to the resulting uid so a first-time identity on the login path is
 * gated by an explicit registration confirmation (auth-intent.ts intentGate).
 */

type OAuthProvider = AuthProvider;
export const oauthLabels: Record<OAuthProvider, string> = { kakao: '카카오', google: 'Google', apple: 'Apple' };

const platform: AuthPlatform = Platform.OS === 'web' ? 'web' : Platform.OS === 'ios' ? 'ios' : 'android';
export const oauthProviders: OAuthProvider[] = availableOAuthProviders(authConfig, platform);

const destinationKey = 'find-friend.signup-destination';

function allowlistedWindow() {
  return Platform.OS === 'web' && typeof window !== 'undefined' && pilotOrigin !== null && window.location.origin === pilotOrigin;
}

export function oauthAvailable() {
  if (Platform.OS === 'web') return allowlistedWindow() && oauthProviders.length > 0;
  return oauthProviders.length > 0;
}

export function resumeDestination(uid: string | null): ReturnParams {
  if (!uid || !allowlistedWindow()) return {};
  try {
    const data = JSON.parse(window.sessionStorage.getItem(destinationKey) ?? 'null');
    if (data?.uid === uid && data.expiresAt > Date.now()) return safeDestination(data.params);
  } catch { /* A new signup can continue without a previous activity. */ }
  return {};
}

export function externalBrowserNeeded() {
  return allowlistedWindow() && /KAKAOTALK|Instagram|FB_IAB|FBAN|FBAV|NAVER\(/i.test(window.navigator.userAgent);
}

async function startWebOAuth(provider: OAuthProvider, params: ReturnParams, mode: AuthMode): Promise<void> {
  if (!allowlistedWindow()) throw new Error('이 로그인 수단을 사용할 수 없어요.');
  if (externalBrowserNeeded()) throw new Error('Safari 또는 Chrome에서 이 주소를 열고 다시 시도해 주세요.');
  const redirectTo = pilotOrigin + '/auth-callback';
  window.sessionStorage.setItem(oauthFlowKey, JSON.stringify({
    params: safeDestination(params), mode, provider, expiresAt: Date.now() + 15 * 60_000,
  }));
  const { data, error } = await supabase.auth.signInWithOAuth({
    provider,
    options: { redirectTo, skipBrowserRedirect: true, ...(provider === 'google'
      ? { queryParams: { prompt: 'select_account' } } : {}) },
  });
  if (error || !data.url) {
    if (!error?.status || error.status >= 500) reportBrowserFailure('oauth_gateway');
    window.sessionStorage.removeItem(oauthFlowKey);
    throw new Error('로그인을 시작하지 못했어요.');
  }
  window.location.assign(data.url);
}

export async function startOAuth(provider: OAuthProvider, params: ReturnParams = {}): Promise<void> {
  if (!oauthAvailable() || !oauthProviders.includes(provider)) throw new Error('이 로그인 수단을 사용할 수 없어요.');
  const mode = parseAuthMode(params.mode);
  if (Platform.OS === 'web') return startWebOAuth(provider, params, mode);
  if (provider === 'google') return startNativeGoogle(mode);
  if (provider === 'apple' && Platform.OS === 'ios') return startNativeApple(mode);
  return startNativeBrowserOAuth(provider, params, mode);
}

function webFlowCode(query: URLSearchParams, flow: { account?: unknown; expiresAt?: number } | null): string | null {
  const code = query.get('code');
  const valid = !query.has('error') && Boolean(code) && (code?.length ?? 0) <= 256
    && Boolean(flow) && !flow?.account && (flow?.expiresAt ?? 0) > Date.now();
  return valid ? code : null;
}

async function finishWebOAuth(): Promise<OAuthResult> {
  if (!allowlistedWindow() || window.location.pathname !== '/auth-callback') throw new Error('로그인 주소를 확인해 주세요.');
  const query = new URLSearchParams(window.location.search);
  window.history.replaceState(window.history.state, '', '/auth-callback');
  const saved = window.sessionStorage.getItem(oauthFlowKey);
  window.sessionStorage.removeItem(oauthFlowKey);
  let flow = null;
  try { flow = JSON.parse(saved ?? 'null'); } catch { /* Consume invalid local state. */ }
  const failure = { params: safeDestination(flow?.params ?? {}), failed: true };
  const code = webFlowCode(query, flow);
  if (!code) return failure;
  const { data, error } = await exchangeWithIntent(parseAuthMode(flow.mode), flow.provider, () => supabase.auth.exchangeCodeForSession(code));
  if (error || !data.user) {
    if (!error?.status || error.status >= 500) reportBrowserFailure('oauth_gateway');
    return failure;
  }
  const params = safeDestination(flow.params);
  window.sessionStorage.setItem(destinationKey, JSON.stringify({ uid: data.user.id, params, expiresAt: Date.now() + 24 * 60 * 60_000 }));
  return { params };
}

/**
 * Completes the callback route. On web the code arrives in the URL query;
 * on native it arrives as the dongnefriend://auth-callback deep-link param
 * (including after the app was terminated during the browser flow).
 */
let webCompletion: Promise<OAuthResult> | undefined;
export function finishOAuth(nativeCode?: string): Promise<OAuthResult> {
  if (Platform.OS !== 'web') return finishNativeOAuth(nativeCode ?? null);
  if (!webCompletion || window.location.search) webCompletion = finishWebOAuth();
  return webCompletion;
}
