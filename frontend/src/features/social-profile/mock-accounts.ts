import AsyncStorage from '@react-native-async-storage/async-storage';
import { randomUUID } from 'expo-crypto';
import { supabase } from '@/lib/api';
import { mockMode } from '@/lib/config';
import {
  parseMockRegistry, upsertMockAccount, type AuthProvider, type MockAccount,
} from './auth-intent';

/**
 * Demo-only mock account registry, isolated from real auth: every entry point
 * refuses to run outside mock mode (local build + local Supabase URL), and the
 * generated credentials only ever authenticate against that local stack.
 */
const registryKey = 'reel.mockAccounts.v1';

function requireMockMode() {
  if (!mockMode) throw new Error('개발 환경 전용 기능이에요.');
}

export async function loadMockAccounts(): Promise<MockAccount[]> {
  if (!mockMode) return [];
  try {
    return parseMockRegistry(await AsyncStorage.getItem(registryKey));
  } catch {
    return [];
  }
}

async function saveMockAccount(account: MockAccount) {
  const registry = upsertMockAccount(await loadMockAccounts(), account);
  await AsyncStorage.setItem(registryKey, JSON.stringify(registry));
}

/**
 * Register intent: create a real local Supabase account with generated
 * credentials (email confirmation is off locally, so signUp returns a
 * session) and remember it under the chosen provider for later logins.
 */
export async function registerMockAccount(provider: AuthProvider): Promise<MockAccount> {
  requireMockMode();
  const email = `reel-mock-${provider}-${randomUUID()}@example.com`;
  const password = randomUUID() + randomUUID();
  const { data, error } = await supabase.auth.signUp({ email, password });
  if (error || !data.user) throw new Error('가입을 시작하지 못했어요. 잠시 후 다시 시도해 주세요.');
  if (!data.session) {
    const { error: signInError } = await supabase.auth.signInWithPassword({ email, password });
    if (signInError) throw new Error('가입을 시작하지 못했어요. 잠시 후 다시 시도해 주세요.');
  }
  const account: MockAccount = { provider, email, password, uid: data.user.id, createdAt: Date.now() };
  await saveMockAccount(account);
  return account;
}

/** Login intent: return to a previously registered demo account; never creates one. */
export async function loginMockAccount(account: MockAccount): Promise<void> {
  requireMockMode();
  const { data, error } = await supabase.auth.signInWithPassword({
    email: account.email, password: account.password,
  });
  if (error?.code === 'invalid_credentials') {
    const remaining = (await loadMockAccounts()).filter((saved) => saved.uid !== account.uid);
    await AsyncStorage.setItem(registryKey, JSON.stringify(remaining));
    throw new Error('이 데모 계정을 찾을 수 없어요. 다른 계정을 선택하거나 새로 가입해 주세요.');
  }
  if (error || !data.user) throw new Error('로그인하지 못했어요. 연결 상태를 확인한 뒤 다시 시도해 주세요.');
  if (data.user.id !== account.uid) {
    await supabase.auth.signOut({ scope: 'local' });
    throw new Error('저장된 계정 정보가 일치하지 않아요. 다른 계정으로 로그인해 주세요.');
  }
}
