import { expect, jest, test } from '@jest/globals';
import { chunkedStorage, migratingStorage, type KeyValueBackend } from '@/infrastructure/supabase/session-storage';
import { sessionTransition } from '@/lib/session-state';

const digest = async (value: string) => {
  const checksum = Array.from(value).reduce((sum, character) => Math.imul(sum, 31) + character.charCodeAt(0), 0);
  return (checksum >>> 0).toString(16).padStart(64, '0');
};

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
  const storage = chunkedStorage(backend, digest);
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
  const storage = chunkedStorage(backend, digest);
  await storage.setItem('key', 'x'.repeat(4000));
  const chunk = [...backend.store.keys()].find((key) => key.includes('chunk.1'));
  backend.store.delete(chunk as string);
  expect(await storage.getItem('key')).toBeNull();
  backend.store.set('key', 'not-json');
  expect(await storage.getItem('key')).toBeNull();
});

test('an interrupted replacement of the same length cannot mix sessions', async () => {
  const backend = memoryBackend();
  const storage = chunkedStorage(backend, digest);
  await storage.setItem('key', 'a'.repeat(3000));
  const write = backend.setItem;
  jest.spyOn(backend, 'setItem').mockImplementation((key, value) => {
    if (key.endsWith('.chunk.1')) return Promise.reject(new Error('interrupted'));
    return write(key, value);
  });
  await expect(storage.setItem('key', 'b'.repeat(3000))).rejects.toThrow('interrupted');
  expect(await storage.getItem('key')).toBeNull();
});

test('legacy secure chunks are readable and a torn first upgrade fails closed', async () => {
  const backend = memoryBackend();
  backend.store.set('key', JSON.stringify({ chunks: 2, length: 3000 }));
  backend.store.set('key.chunk.0', 'a'.repeat(1800));
  backend.store.set('key.chunk.1', 'a'.repeat(1200));
  const storage = chunkedStorage(backend, digest);
  expect(await storage.getItem('key')).toBe('a'.repeat(3000));
  jest.spyOn(backend, 'setItem').mockRejectedValueOnce(new Error('interrupted'));
  await expect(storage.setItem('key', 'b'.repeat(3000))).rejects.toThrow('interrupted');
  expect(await storage.getItem('key')).toBeNull();
});

test('legacy AsyncStorage session migrates into secure storage exactly once', async () => {
  const secure = memoryBackend();
  const legacy = memoryBackend(100_000);
  legacy.store.set('sb-example-auth-token', '{"refresh_token":"legacy"}');
  const storage = migratingStorage(chunkedStorage(secure, digest), legacy);
  expect(await storage.getItem('sb-example-auth-token')).toBe('{"refresh_token":"legacy"}');
  expect(legacy.store.size).toBe(0);
  expect(await storage.getItem('sb-example-auth-token')).toBe('{"refresh_token":"legacy"}');
  await storage.setItem('sb-example-auth-token', '{"refresh_token":"new"}');
  expect(legacy.store.size).toBe(0);
  await storage.removeItem('sb-example-auth-token');
  expect(await storage.getItem('sb-example-auth-token')).toBeNull();
});

test('a failed replacement cannot restore the previous plaintext account', async () => {
  const secure = memoryBackend();
  const legacy = memoryBackend();
  legacy.store.set('key', 'old account');
  jest.spyOn(secure, 'setItem').mockRejectedValueOnce(new Error('interrupted'));
  const storage = migratingStorage(chunkedStorage(secure, digest), legacy);
  await expect(storage.setItem('key', 'new account')).rejects.toThrow('interrupted');
  expect(await storage.getItem('key')).toBeNull();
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
