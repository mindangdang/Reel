import AsyncStorage from '@react-native-async-storage/async-storage';
import { Platform } from 'react-native';
import { AUTH_INTENT_STORAGE_KEY } from '@/lib/session-state';
import { parseAuthIntent, type AuthMode, type AuthProvider, type RecordedAuthIntent } from './auth-intent';

/**
 * Persisted OAuth flow/intent state shared by the web and native adapters
 * in oauth.ts / oauth-native.ts. Contents are non-secret (mode/provider/
 * return params, uid-bound, expiring): sessionStorage on web, AsyncStorage
 * on native.
 */

export const oauthFlowKey = 'find-friend.oauth-flow';
const intentKey = AUTH_INTENT_STORAGE_KEY;
const returnFields = ['experience', 'source', 'socialingInvite', 'socialingStart', 'mode'] as const;
export type ReturnParams = Partial<Record<typeof returnFields[number], string>>;
export type OAuthResult = { params: ReturnParams; failed?: boolean };

export function safeDestination(params: ReturnParams): ReturnParams {
  return Object.fromEntries(returnFields.flatMap((field) => {
    const value = params[field];
    return typeof value === 'string' && value.length > 0 && value.length <= 100 && !/[\x00-\x1f\x7f]/.test(value)
      ? [[field, value]] : [];
  })) as ReturnParams;
}

export async function storageGet(key: string): Promise<string | null> {
  if (Platform.OS === 'web') {
    try { return window.sessionStorage.getItem(key); } catch { return null; }
  }
  return AsyncStorage.getItem(key).catch(() => null);
}
export async function storageSet(key: string, value: string): Promise<void> {
  if (Platform.OS === 'web') {
    try { window.sessionStorage.setItem(key, value); } catch { /* Intent gate degrades to session resume. */ }
    return;
  }
  await AsyncStorage.setItem(key, value).catch(() => undefined);
}
export async function storageRemove(key: string): Promise<void> {
  if (Platform.OS === 'web') {
    try { window.sessionStorage.removeItem(key); } catch { /* Already gone. */ }
    return;
  }
  await AsyncStorage.removeItem(key).catch(() => undefined);
}

export async function recordIntent(uid: string, mode: AuthMode, provider: AuthProvider): Promise<void> {
  const record: RecordedAuthIntent = { uid, mode, provider, expiresAt: Date.now() + 24 * 60 * 60_000 };
  await storageSet(intentKey, JSON.stringify(record));
}

export async function readAuthIntent(uid: string | null): Promise<RecordedAuthIntent | null> {
  return parseAuthIntent(await storageGet(intentKey), uid, Date.now());
}

export async function confirmRegistrationIntent(uid: string): Promise<void> {
  const current = await readAuthIntent(uid);
  if (!current) return;
  await storageSet(intentKey, JSON.stringify({ ...current, registrationConfirmed: true }));
}

export async function clearAuthIntent(): Promise<void> {
  await storageRemove(intentKey);
}
