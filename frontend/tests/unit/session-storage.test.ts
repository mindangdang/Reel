import { expect, test } from '@jest/globals';
import { chunkedStorage, migratingStorage, type KeyValueBackend } from '@/infrastructure/supabase/session-storage';
import { sessionTransition } from '@/lib/session-state';

function memoryBackend(limit = 2048): KeyValueBackend & { store: Map<string, string> } {
  const store = new Map<string, string>();
  return {
    store,
    getItem: async (key) => store.get(key) ?? null,
    setItem: async (key, value) => {
      if (value.length > limit) throw new Error('value too large');
      store.set(key, value);
    },
    removeItem: async (key) => { store.delete(key); },
  };
}

test('chunked storage round-trips a session larger than the secure-store limit', async () => {
  const backend = memoryBackend();
  const storage = chunkedStorage(backend);
  const session = JSON.stringify({ access_token: 'a'.repeat(3000), refresh_token: 'r'.repeat(2000) });
  await storage.setItem('sb-example-auth-token', session);
  expect(await storage.getItem('sb-example-auth-token')).toBe(session);
  for (const value of backend.store.values()) expect(value.length).toBeLessThanOrEqual(2048);
  // Shrinking removes stale chunks; removal deletes everything.
  await storage.setItem('sb-example-auth-token', '{"small":true}');
  expect(await storage.getItem('sb-example-auth-token')).toBe('{"small":true}');
  expect([...backend.store.keys()].filter((key) => key.includes('chunk'))).toHaveLength(1);
  await storage.removeItem('sb-example-auth-token');
  expect(backend.store.size).toBe(0);
  expect(await storage.getItem('sb-example-auth-token')).toBeNull();
});

test('torn or corrupt chunked values read as no session', async () => {
  const backend = memoryBackend();
  const storage = chunkedStorage(backend);
  await storage.setItem('key', 'x'.repeat(4000));
  const chunk = [...backend.store.keys()].find((key) => key.includes('chunk.1'));
  backend.store.delete(chunk as string);
  expect(await storage.getItem('key')).toBeNull();
  backend.store.set('key', 'not-json');
  expect(await storage.getItem('key')).toBeNull();
});

test('legacy AsyncStorage session migrates into secure storage exactly once', async () => {
  const secure = memoryBackend();
  const legacy = memoryBackend(100_000);
  legacy.store.set('sb-example-auth-token', '{"refresh_token":"legacy"}');
  const storage = migratingStorage(chunkedStorage(secure), legacy);
  expect(await storage.getItem('sb-example-auth-token')).toBe('{"refresh_token":"legacy"}');
  expect(legacy.store.size).toBe(0);
  expect(await storage.getItem('sb-example-auth-token')).toBe('{"refresh_token":"legacy"}');
  await storage.setItem('sb-example-auth-token', '{"refresh_token":"new"}');
  expect(legacy.store.size).toBe(0);
  await storage.removeItem('sb-example-auth-token');
  expect(await storage.getItem('sb-example-auth-token')).toBeNull();
});

test('account transitions clear caches only when the uid changes', () => {
  expect(sessionTransition('INITIAL_SESSION', 'u1', null))
    .toEqual({ uid: 'u1', accountChanged: true, clearAccountCaches: true, signedOut: false });
  expect(sessionTransition('TOKEN_REFRESHED', 'u1', 'u1'))
    .toEqual({ uid: 'u1', accountChanged: false, clearAccountCaches: false, signedOut: false });
  expect(sessionTransition('SIGNED_IN', 'u2', 'u1').clearAccountCaches).toBe(true);
  expect(sessionTransition('SIGNED_OUT', 'u1', 'u1'))
    .toEqual({ uid: null, accountChanged: true, clearAccountCaches: true, signedOut: true });
  expect(sessionTransition('SIGNED_OUT', null, null).clearAccountCaches).toBe(false);
});
