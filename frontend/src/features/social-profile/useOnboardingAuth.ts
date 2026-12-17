import { exchangeWithIntent } from './oauth-flow';
import { useEffect, useRef, useState } from 'react';
import { signOutCurrentSession, supabase } from '@/lib/api';
import { mockMode } from '@/lib/config';
import { shouldCreateUserForMode, type AuthMode, type AuthProvider, type MockAccount } from './auth-intent';
import { loadMockAccounts, loginMockAccount, registerMockAccount } from './mock-accounts';
import { clearAuthIntent, isAuthCancelled, startOAuth } from './oauth';

export function useOnboardingAuth(mode: AuthMode, resetRegistration: () => void) {
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<unknown>();
  const [email, setEmail] = useState('');
  const [code, setCode] = useState('');
  const [codeSent, setCodeSent] = useState(false);
  const [mockAccounts, setMockAccounts] = useState<MockAccount[]>([]);
  const [mockAccountsLoaded, setMockAccountsLoaded] = useState(!mockMode);
  const pendingAction = useRef(false);

  useEffect(() => {
    if (!mockMode) return;
    let mounted = true;
    void loadMockAccounts().then((accounts) => {
      if (!mounted) return;
      setMockAccounts(accounts);
      setMockAccountsLoaded(true);
    });
    return () => { mounted = false; };
  }, []);

  async function run(work: () => Promise<void>) {
    if (pendingAction.current) return;
    pendingAction.current = true;
    setBusy(true);
    setError(undefined);
    try { await work(); }
    catch (reason) { if (!isAuthCancelled(reason)) setError(reason); }
    finally { pendingAction.current = false; setBusy(false); }
  }
  async function signOut() {
    await signOutCurrentSession();
    await clearAuthIntent();
  }
  /** Register intent in mock mode: create + remember a demo account under this provider. */
  function mockRegister(provider: AuthProvider) {
    void run(async () => {
      await registerMockAccount(provider);
      resetRegistration();
      setMockAccounts(await loadMockAccounts());
    });
  }
  /** Login intent in mock mode: return to the saved demo account; never creates one. */
  function mockLogin(account: MockAccount) {
    void run(async () => {
      try { await loginMockAccount(account); }
      finally { setMockAccounts(await loadMockAccounts()); }
      resetRegistration();
    });
  }
  function emailCode() {
    void run(async () => {
      const { error: issue } = codeSent ? await exchangeWithIntent(mode, 'email',
        () => supabase.auth.verifyOtp({ email: email.trim(), token: code.trim(), type: 'email' }))
        : await supabase.auth.signInWithOtp({
          email: email.trim(),
          options: { shouldCreateUser: shouldCreateUserForMode(mode) },
        });
      if (issue) throw new Error(mode === 'login' && !codeSent
        ? '가입된 이메일이 아니에요. 회원가입부터 진행해 주세요.'
        : '이메일 주소와 로그인 코드를 확인해 주세요.');
      setCodeSent(true);
    });
  }

  return { busy, error, email, setEmail, code, setCode, codeSent, setCodeSent,
    mockAccounts, mockAccountsLoaded, mockRegister, mockLogin, emailCode,
    oauthLogin: (...args: Parameters<typeof startOAuth>) => void run(() => startOAuth(...args)),
    signOut: () => void run(signOut) };
}
