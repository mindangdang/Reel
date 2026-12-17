import { beforeEach, expect, jest, test } from '@jest/globals';
import { syncPushRegistration, usePushRegistration } from '@/lib/push';

let mockUid: string | null;
let mockSaved: string | null;
const mockRPC = jest.fn<(name: string, body: { account?: string; expo_token?: string; revision: number }) => Promise<{ registered: boolean; validUntil: string | null }>>();
const mockToken = jest.fn<() => Promise<{ data: string }>>();
const token = 'ExpoPushToken[local-push-test]';

jest.mock('react-native', () => ({ Platform: { OS: 'ios' } }));
jest.mock('expo-constants', () => ({ expoConfig: { version: '1.0.0' } }));
jest.mock('expo-crypto', () => ({ randomUUID: () => '5d01bb85-6662-40bf-acf5-1f728d72843a' }));
jest.mock('expo-secure-store', () => ({
  getItemAsync: async () => mockSaved,
  setItemAsync: async (_key: string, value: string) => { mockSaved = value; },
}));
jest.mock('@/lib/config', () => ({ projectId: 'mock-project' }));
jest.mock('@/lib/api', () => ({ useApp: { getState: () => ({ uid: mockUid }) } }));
jest.mock('@/infrastructure/supabase/rpc', () => ({
  rpcCall: (name: string, body: Parameters<typeof mockRPC>[1]) => mockRPC(name, body),
}));
jest.mock('@/lib/push-native', () => ({
  notificationsModule: async () => ({
    getPermissionsAsync: async () => ({ granted: true }),
    getExpoPushTokenAsync: () => mockToken(),
  }),
}));

beforeEach(() => {
  mockUid = 'account-a';
  mockSaved = null;
  mockToken.mockReset().mockResolvedValue({ data: token });
  mockRPC.mockReset().mockImplementation(async (_name, body) => ({
    registered: Boolean(body.expo_token), validUntil: body.expo_token ? '2100-01-01T00:00:00.000Z' : null,
  }));
});

test('an offline sign-out preserves the pending installation cleanup for a disabled next account', async () => {
  await expect(syncPushRegistration(mockUid, true)).resolves.toBe(true);
  mockUid = null;
  mockRPC.mockRejectedValueOnce(new Error('offline'));
  await expect(syncPushRegistration(null, false)).rejects.toThrow('offline');
  expect(JSON.parse(mockSaved ?? '{}').account).toBe('account-a');
  expect(usePushRegistration.getState().uid).toBeNull();
  mockUid = 'account-b';
  await expect(syncPushRegistration(mockUid, false)).resolves.toBe(false);
  expect(mockRPC).toHaveBeenLastCalledWith('reconcile_push_installation', expect.objectContaining({ revision: 3, account: undefined, expo_token: undefined }));
  expect(JSON.parse(mockSaved ?? '{}').account).toBeNull();
});

test('an account change during token discovery cannot register the old account', async () => {
  let started = () => {};
  let complete = (_value: { data: string }) => {};
  const discovering = new Promise<void>((resolve) => { started = resolve; });
  mockToken.mockImplementationOnce(() => new Promise((resolve) => { complete = resolve; started(); }));
  const stale = syncPushRegistration(mockUid, true);
  await discovering;
  mockUid = 'account-b';
  const current = syncPushRegistration(mockUid, true);
  complete({ data: 'ExpoPushToken[stale-token]' });
  await expect(stale).resolves.toBe(false);
  await expect(current).resolves.toBe(true);
  expect(mockRPC).toHaveBeenCalledTimes(1);
  expect(mockRPC).toHaveBeenCalledWith('reconcile_push_installation', expect.objectContaining({ account: 'account-b', expo_token: token }));
});
