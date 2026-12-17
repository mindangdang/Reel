import { beforeEach, expect, jest, test } from '@jest/globals';
import AsyncStorage from '@react-native-async-storage/async-storage';
import { intentGate } from '@/features/social-profile/auth-intent';
import { confirmRegistrationIntent, exchangeWithIntent, readAuthIntent, useAuthTransition } from '@/features/social-profile/oauth-flow';

const mockStorage = new Map<string, string>();
jest.mock('@react-native-async-storage/async-storage', () => ({
  getItem: jest.fn(async (key: string) => mockStorage.get(key) ?? null),
  setItem: jest.fn(async (key: string, value: string) => { mockStorage.set(key, value); }),
  removeItem: jest.fn(async (key: string) => { mockStorage.delete(key); }),
}));

beforeEach(() => { mockStorage.clear(); jest.clearAllMocks(); });

test('the session may appear before intent persistence, but onboarding keeps waiting', async () => {
  const save = jest.spyOn(AsyncStorage, 'setItem');
  let complete = () => {};
  let started = () => {};
  const writing = new Promise<void>((resolve) => { started = resolve; });
  save.mockImplementationOnce(() => new Promise<void>((resolve) => { complete = resolve; started(); }));
  const pending = exchangeWithIntent('login', 'google', async () => {
    expect(useAuthTransition.getState().pending).toBe(true);
    return { data: { user: { id: 'account-a' } }, error: null };
  });
  await writing;
  expect(useAuthTransition.getState().pending).toBe(true);
  expect(await readAuthIntent('account-a')).toBeNull();
  complete();
  await pending;
  expect(useAuthTransition.getState().pending).toBe(false);
  expect(intentGate({ intentMode: null, isMember: false, registrationConfirmed: false })).toBe('confirm-registration');
});

test('register is bound to the authenticated account and a failed write requires confirmation again after restart', async () => {
  const success = async () => ({ data: { user: { id: 'account-b' } }, error: null });
  await exchangeWithIntent('register', 'apple', success);
  expect((await readAuthIntent('account-b'))?.mode).toBe('register');
  expect(await readAuthIntent('account-a')).toBeNull();
  mockStorage.clear();
  jest.spyOn(AsyncStorage, 'setItem').mockRejectedValueOnce(new Error('storage unavailable'));
  await exchangeWithIntent('login', 'apple', success);
  expect(await readAuthIntent('account-b')).toBeNull();
  expect((await confirmRegistrationIntent('account-b')).mode).toBe('register');
  expect(await readAuthIntent('account-a')).toBeNull();
});
