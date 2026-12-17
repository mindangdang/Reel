import AsyncStorage from '@react-native-async-storage/async-storage';
import { create } from 'zustand';
import { Platform } from 'react-native';
import { AUTH_INTENT_STORAGE_KEY, authSessionId } from '@/lib/session-state';
import { parseAuthIntent, type AuthMode, type RecordedAuthIntent } from './auth-intent';

/**
 * Persisted OAuth flow/intent state shared by the web and native adapters
 * in oauth.ts / oauth-native.ts. Contents are non-secret (mode/provider/
 * return params, uid-bound, expiring): sessionStorage on web, AsyncStorage
 * on native.
 */

export const oauthFlowKey = 'find-friend.oauth-flow';
const intentKey = AUTH_INTENT_STORAGE_KEY;
export const useAuthTransition = create<{ pending: boolean; revision: number }>(() => ({ pending: false, revision: 0 }));

export async function exchangeWithIntent<T extends {
  data: { user: { id: string } | null; session: { access_token: string } | null }; error: unknown;
}>(
  mode: AuthMode, provider: RecordedAuthIntent['provider'], exchange: () => Promise<T>,
): Promise<T> {
  if (useAuthTransition.getState().pending) throw new Error('로그인이 진행 중이에요.');
  useAuthTransition.setState((state) => ({ pending: true, revision: state.revision + 1 }));
  try {
    const result = await exchange();
    if (!result.error && result.data.user && result.data.session) {
      await recordIntent(result.data.user.id, mode, provider, authSessionId(result.data.session.access_token));
    }
    return result;
  } finally {
    useAuthTransition.setState({ pending: false });
  }
}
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
    window.sessionStorage.setItem(key, value);
    return;
  }
  await AsyncStorage.setItem(key, value);
}
export async function storageRemove(key: string): Promise<void> {
  if (Platform.OS === 'web') {
    try { window.sessionStorage.removeItem(key); } catch { /* Already gone. */ }
    return;
  }
  await AsyncStorage.removeItem(key).catch(() => undefined);
}

async function recordIntent(uid: string, mode: AuthMode, provider: RecordedAuthIntent['provider'], sessionId: string | null): Promise<void> {
  const record: RecordedAuthIntent = { uid, sessionId, mode, provider, expiresAt: Date.now() + 24 * 60 * 60_000 };
  await storageSet(intentKey, JSON.stringify(record)).catch(() => undefined);
}

export async function readAuthIntent(uid: string | null, sessionId: string | null): Promise<RecordedAuthIntent | null> {
  return parseAuthIntent(await storageGet(intentKey), uid, Date.now(), sessionId);
}

export async function confirmRegistrationIntent(uid: string, sessionId: string | null): Promise<RecordedAuthIntent> {
  const current = await readAuthIntent(uid, sessionId);
  const intent: RecordedAuthIntent = { uid, sessionId, mode: 'register', provider: current?.provider ?? 'email',
    expiresAt: Date.now() + 24 * 60 * 60_000 };
  await storageSet(intentKey, JSON.stringify(intent)).catch(() => undefined);
  return intent;
}

export async function clearAuthIntent(): Promise<void> {
  await storageRemove(intentKey);
}
