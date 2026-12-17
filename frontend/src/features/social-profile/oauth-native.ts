import { GoogleSignin, isCancelledResponse } from '@react-native-google-signin/google-signin';
import * as AppleAuthentication from 'expo-apple-authentication';
import * as Crypto from 'expo-crypto';
import * as WebBrowser from 'expo-web-browser';
import { Platform } from 'react-native';
import { supabase } from '@/lib/api';
import { authConfig } from '@/lib/config';
import {
  appleNameMetadata, noncePair, parseAuthMode, type AuthMode, type AuthProvider,
} from './auth-intent';
import {
  exchangeWithIntent, oauthFlowKey, safeDestination, storageGet, storageRemove, storageSet,
  type OAuthResult, type ReturnParams,
} from './oauth-flow';

/**
 * Native OAuth adapters (see oauth.ts for the provider contract):
 * Google/Apple via the native SDK ID token, Kakao (and Apple on Android)
 * via the system browser with PKCE. Every successful flow records the
 * login/register intent bound to the resulting uid.
 */

const nativeCallback = 'dongnefriend://auth-callback';

class AuthCancelledError extends Error {
  constructor() {
    super('로그인이 취소됐어요.');
    this.name = 'AuthCancelledError';
  }
}

export function isAuthCancelled(error: unknown): boolean {
  return error instanceof AuthCancelledError;
}

export async function startNativeGoogle(mode: AuthMode): Promise<void> {
  const { googleWebClientId, googleIosClientId } = authConfig;
  if (!googleWebClientId || (Platform.OS === 'ios' && !googleIosClientId)) {
    throw new Error('이 로그인 수단을 사용할 수 없어요.');
  }
  GoogleSignin.configure({
    webClientId: googleWebClientId,
    ...(Platform.OS === 'ios' && googleIosClientId ? { iosClientId: googleIosClientId } : {}),
    offlineAccess: false,
  });
  if (Platform.OS === 'android') await GoogleSignin.hasPlayServices({ showPlayServicesUpdateDialog: true });
  // Force the account picker so switching accounts is always possible.
  await GoogleSignin.signOut().catch(() => undefined);
  const response = await GoogleSignin.signIn();
  if (isCancelledResponse(response)) throw new AuthCancelledError();
  const idToken = response.data?.idToken;
  if (!idToken) throw new Error('로그인을 완료하지 못했어요. 다시 시도해 주세요.');
  const { data, error } = await exchangeWithIntent(mode, 'google', () => supabase.auth.signInWithIdToken({ provider: 'google', token: idToken }));
  if (error || !data.user) throw new Error('로그인을 완료하지 못했어요. 다시 시도해 주세요.');
}

export async function startNativeApple(mode: AuthMode): Promise<void> {
  if (!(await AppleAuthentication.isAvailableAsync())) throw new Error('이 로그인 수단을 사용할 수 없어요.');
  const rawNonce = Crypto.randomUUID();
  const hashedNonce = await Crypto.digestStringAsync(Crypto.CryptoDigestAlgorithm.SHA256, rawNonce);
  const nonce = noncePair(rawNonce, hashedNonce);
  let credential: AppleAuthentication.AppleAuthenticationCredential;
  try {
    credential = await AppleAuthentication.signInAsync({
      requestedScopes: [
        AppleAuthentication.AppleAuthenticationScope.FULL_NAME,
        AppleAuthentication.AppleAuthenticationScope.EMAIL,
      ],
      nonce: nonce.hashed,
    });
  } catch (error) {
    if ((error as { code?: string })?.code === 'ERR_REQUEST_CANCELED') throw new AuthCancelledError();
    throw new Error('로그인을 완료하지 못했어요. 다시 시도해 주세요.');
  }
  const idToken = credential.identityToken;
  if (!idToken) throw new Error('로그인을 완료하지 못했어요. 다시 시도해 주세요.');
  const { data, error } = await exchangeWithIntent(mode, 'apple', () => supabase.auth.signInWithIdToken({
    provider: 'apple', token: idToken, nonce: nonce.raw,
  }));
  if (error || !data.user) throw new Error('로그인을 완료하지 못했어요. 다시 시도해 주세요.');
  // Apple sends the name only on first authorization; capture it into user
  // metadata and never overwrite it with an absent name on later sign-ins.
  const name = appleNameMetadata(credential.fullName);
  if (name && !data.user.user_metadata?.full_name) {
    await supabase.auth.updateUser({ data: name }).catch(() => undefined);
  }
}

type SavedFlow = { params: ReturnParams; mode: AuthMode; provider: AuthProvider; expiresAt: number };

export async function startNativeBrowserOAuth(provider: AuthProvider, params: ReturnParams, mode: AuthMode): Promise<void> {
  const flow: SavedFlow = { params: safeDestination(params), mode, provider, expiresAt: Date.now() + 15 * 60_000 };
  await storageSet(oauthFlowKey, JSON.stringify(flow));
  const { data, error } = await supabase.auth.signInWithOAuth({
    provider,
    options: { redirectTo: nativeCallback, skipBrowserRedirect: true },
  });
  if (error || !data.url) {
    await storageRemove(oauthFlowKey);
    throw new Error('로그인을 시작하지 못했어요.');
  }
  const result = await WebBrowser.openAuthSessionAsync(data.url, nativeCallback);
  if (result.type === 'cancel' || result.type === 'dismiss') {
    await storageRemove(oauthFlowKey);
    throw new AuthCancelledError();
  }
  if (result.type !== 'success') {
    await storageRemove(oauthFlowKey);
    throw new Error('로그인을 완료하지 못했어요. 다시 시도해 주세요.');
  }
  const callback = new URL(result.url);
  if (callback.protocol !== 'dongnefriend:' || callback.hostname !== 'auth-callback'
      || callback.pathname || callback.port || callback.username || callback.password || callback.hash || callback.searchParams.has('error')) {
    await storageRemove(oauthFlowKey);
    throw new Error('로그인 주소를 확인해 주세요.');
  }
  const code = callback.searchParams.get('code');
  const finished = await finishNativeOAuth(code);
  if (finished.failed) throw new Error('로그인을 완료하지 못했어요. 같은 기기에서 다시 시작해 주세요.');
}

let nativeCompletion: { code: string | null; result: Promise<OAuthResult> } | undefined;
export function finishNativeOAuth(code: string | null): Promise<OAuthResult> {
  if (nativeCompletion?.code === code) return nativeCompletion.result;
  const result = completeNativeOAuth(code);
  nativeCompletion = { code, result };
  return result;
}

async function completeNativeOAuth(code: string | null): Promise<OAuthResult> {
  const saved = await storageGet(oauthFlowKey);
  await storageRemove(oauthFlowKey);
  let flow: SavedFlow | null = null;
  try { flow = JSON.parse(saved ?? 'null') as SavedFlow | null; } catch { flow = null; }
  const params = safeDestination(flow?.params ?? {});
  if (!code || code.length > 256 || !flow || flow.expiresAt <= Date.now()) return { params, failed: true };
  const { data, error } = await exchangeWithIntent(parseAuthMode(flow.mode), flow.provider, () => supabase.auth.exchangeCodeForSession(code));
  if (error || !data.user) return { params, failed: true };
  return { params };
}
