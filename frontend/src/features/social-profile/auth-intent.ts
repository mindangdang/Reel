/**
 * Pure login/register intent and demo mock-account registry logic.
 * Storage (AsyncStorage/sessionStorage) and Supabase calls live elsewhere so
 * every decision here can be unit-tested without a device or a server.
 */

export type AuthMode = 'login' | 'register';
export type AuthProvider = 'google' | 'kakao' | 'apple';

export const authProviders: readonly AuthProvider[] = ['google', 'kakao', 'apple'];
export const authProviderLabels: Record<AuthProvider, string> = {
  google: 'Google', kakao: '카카오', apple: 'Apple',
};

/** Unknown or missing mode means an existing member returning (protected actions, invites). */
export function parseAuthMode(value: unknown): AuthMode {
  return value === 'register' ? 'register' : 'login';
}

export function parseAuthProvider(value: unknown): AuthProvider | undefined {
  return authProviders.find((provider) => provider === value);
}

/** Email OTP must never silently create an account on the login path. */
export function shouldCreateUserForMode(mode: AuthMode): boolean {
  return mode === 'register';
}

export function authActionLabel(mode: AuthMode, provider: AuthProvider): string {
  const label = authProviderLabels[provider];
  return mode === 'register' ? `${label}로 가입하기` : `${label} 간편 로그인`;
}

/** First screen has no tagline; only the register step keeps a heading. */
export function authHeading(mode: AuthMode): { title: string } {
  return { title: mode === 'register' ? 'Reel 회원가입' : 'Reel 로그인' };
}

/**
 * Demo-only mock account. The password is a generated throwaway credential for
 * a local Supabase stack; it is only ever stored by the mock registry, which
 * is unreachable outside mock mode.
 */
export type MockAccount = {
  provider: AuthProvider;
  email: string;
  password: string;
  uid: string;
  createdAt: number;
};

function isMockAccount(value: unknown): value is MockAccount {
  if (!value || typeof value !== 'object') return false;
  const account = value as Record<string, unknown>;
  return parseAuthProvider(account.provider) !== undefined
    && typeof account.email === 'string' && account.email.includes('@')
    && typeof account.password === 'string' && account.password.length > 0
    && typeof account.uid === 'string' && account.uid.length > 0
    && typeof account.createdAt === 'number' && Number.isFinite(account.createdAt);
}

/** Corrupt or foreign registry contents degrade to "no saved accounts", never a crash. */
export function parseMockRegistry(raw: string | null): MockAccount[] {
  if (!raw) return [];
  try {
    const parsed: unknown = JSON.parse(raw);
    if (!Array.isArray(parsed)) return [];
    const seen = new Set<string>();
    return parsed.filter(isMockAccount).filter((account) => {
      if (seen.has(account.uid)) return false;
      seen.add(account.uid);
      return true;
    });
  } catch {
    return [];
  }
}

export function accountsForProvider(registry: readonly MockAccount[], provider: AuthProvider): MockAccount[] {
  return registry
    .filter((account) => account.provider === provider)
    .sort((a, b) => a.createdAt - b.createdAt);
}

type MockLoginSelection =
  | { kind: 'none' }
  | { kind: 'single'; account: MockAccount }
  | { kind: 'multiple'; accounts: MockAccount[] };

/** Login never invents an account: none saved means the UI offers registration instead. */
export function selectMockLogin(registry: readonly MockAccount[], provider: AuthProvider): MockLoginSelection {
  const accounts = accountsForProvider(registry, provider);
  if (accounts.length === 0) return { kind: 'none' };
  if (accounts.length === 1) return { kind: 'single', account: accounts[0] };
  return { kind: 'multiple', accounts };
}

export function upsertMockAccount(registry: readonly MockAccount[], account: MockAccount): MockAccount[] {
  return [...registry.filter((entry) => entry.uid !== account.uid && entry.email !== account.email), account];
}

/** Picker label that distinguishes saved demo accounts without showing the password. */
export function mockAccountLabel(account: MockAccount, index: number): string {
  const created = new Date(account.createdAt);
  const date = `${created.getFullYear()}.${created.getMonth() + 1}.${created.getDate()}`;
  return `${authProviderLabels[account.provider]} 계정 ${index + 1} · ${date} 가입`;
}

/**
 * Pending friend-invite token survives a refresh during signup/login. The
 * invite track owns acceptance/rejection and clears this key; auth only
 * stores it. The storage record is bound to the first authenticated account.
 */
export const PENDING_FRIEND_INVITE_KEY = 'reel.pendingFriendInvite';

const inviteTokenPattern = /^[a-f0-9]{64}$/;

export function pendingFriendInviteToken(params: { friendTeamInvite?: string }): string | null {
  return typeof params.friendTeamInvite === 'string' && inviteTokenPattern.test(params.friendTeamInvite)
    ? params.friendTeamInvite
    : null;
}

export function storedFriendInvite(raw: string | null, uid: string | null): { friendTeamInvite: string } | null {
  try {
    const saved = JSON.parse(raw ?? 'null');
    if (!saved || (saved.owner !== null && saved.owner !== uid)) return null;
    const token = pendingFriendInviteToken(saved);
    return token ? { friendTeamInvite: token } : null;
  } catch {
    return null;
  }
}
