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
 * OAuth intent enforcement. Supabase creates an auth user for a first-time
 * OAuth identity even on the login path, so membership must be gated after
 * authentication: a login-intent identity that is not yet an active member
 * stops at an explicit "continue as registration" confirmation instead of
 * silently flowing into signup. Register intent, active members, restored
 * and already-confirmed conversions proceed. Missing intent requires explicit confirmation. Membership itself still requires the full onboarding contract
 * (policy consent, PASS identity, face, region, profile).
 */
type IntentGate = 'proceed' | 'confirm-registration';

export function intentGate(input: {
  intentMode: AuthMode | null;
  isMember: boolean;
  registrationConfirmed: boolean;
}): IntentGate {
  if (input.isMember || input.registrationConfirmed) return 'proceed';
  return input.intentMode === 'register' ? 'proceed' : 'confirm-registration';
}

export type RecordedAuthIntent = {
  uid: string;
  mode: AuthMode;
  provider: AuthProvider | 'email';
  expiresAt: number;
  sessionId?: string | null;
  registrationConfirmed?: boolean;
};

/** Corrupt, expired or foreign-account intent records degrade to "no intent". */
export function parseAuthIntent(raw: string | null, uid: string | null, now: number, sessionId: string | null): RecordedAuthIntent | null {
  if (!raw || !uid) return null;
  try {
    const value: unknown = JSON.parse(raw);
    if (!value || typeof value !== 'object') return null;
    const record = value as Record<string, unknown>;
    const provider = record.provider === 'email' ? 'email' : parseAuthProvider(record.provider);
    if (record.uid !== uid || !provider || !sessionId || record.sessionId !== sessionId) return null;
    if (record.mode !== 'login' && record.mode !== 'register') return null;
    if (typeof record.expiresAt !== 'number' || record.expiresAt <= now) return null;
    return {
      uid, sessionId, provider, mode: record.mode, expiresAt: record.expiresAt,
      registrationConfirmed: record.registrationConfirmed === true,
    };
  } catch {
    return null;
  }
}

/**
 * Apple nonce pair: the SHA-256 hash goes to Apple, the raw nonce goes to
 * Supabase, which hashes and compares it with the ID-token claim. Sending
 * the same value to both sides, or only one side, fails verification.
 */
export function noncePair(rawNonce: string, hashedNonce: string): { raw: string; hashed: string } {
  if (!/^[A-Za-z0-9-]{16,128}$/.test(rawNonce)) throw new Error('Invalid auth nonce');
  if (!/^[0-9a-f]{64}$/.test(hashedNonce) || hashedNonce === rawNonce) throw new Error('Invalid auth nonce hash');
  return { raw: rawNonce, hashed: hashedNonce };
}

type AppleFullName = {
  givenName?: string | null;
  familyName?: string | null;
  middleName?: string | null;
  nickname?: string | null;
};

/**
 * Apple returns the name only on the first authorization. Capture it then;
 * a later sign-in without a name must never overwrite the captured value,
 * and Private Relay email is never used as an account-linking key.
 */
export function appleNameMetadata(name: AppleFullName | null | undefined): Record<string, string> | null {
  if (!name) return null;
  const given = name.givenName?.trim();
  const family = name.familyName?.trim();
  const full = [family, given].filter(Boolean).join('').trim()
    || [given, name.middleName?.trim(), family].filter(Boolean).join(' ').trim();
  if (!full) return null;
  return {
    full_name: full,
    ...(given ? { given_name: given } : {}),
    ...(family ? { family_name: family } : {}),
  };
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
